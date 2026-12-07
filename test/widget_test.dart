// Programmer: Mark Antonov
// Date: 12/03/2026
// description: checks the shuffle bag weighting and account input parsing

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tiktok_wall_art/config.dart';
import 'package:tiktok_wall_art/motion.dart';
import 'package:tiktok_wall_art/photos.dart';
import 'package:tiktok_wall_art/sleep_guard.dart';
import 'package:tiktok_wall_art/telegram.dart';
import 'package:tiktok_wall_art/pool.dart';

void main() {
  test('every video plays once per round', () {
    final bag = ShuffleBag(Random(1))
      ..setAll([for (var i = 0; i < 10; i++) VideoRef('a', '$i')]);
    final seen = {for (var i = 0; i < 10; i++) bag.next()!.id};
    expect(seen.length, 10);
  });

  test('accounts with more videos come up proportionally more', () {
    final bag = ShuffleBag(Random(2))
      ..setAll([
        for (var i = 0; i < 30; i++) VideoRef('big', 'b$i'),
        for (var i = 0; i < 10; i++) VideoRef('small', 's$i'),
      ]);
    final counts = <String, int>{};
    for (var i = 0; i < 400; i++) {
      final v = bag.next()!;
      counts[v.account] = (counts[v.account] ?? 0) + 1;
    }
    expect(counts['big'], 300);
    expect(counts['small'], 100);
  });

  test('no back-to-back repeat across rounds', () {
    final bag = ShuffleBag(Random(3))
      ..setAll([for (var i = 0; i < 3; i++) VideoRef('a', '$i')]);
    String? prev;
    for (var i = 0; i < 300; i++) {
      final id = bag.next()!.id;
      expect(id, isNot(prev));
      prev = id;
    }
  });

  test('new and removed videos update the current round', () {
    final bag = ShuffleBag(Random(4))
      ..setAll([VideoRef('a', '1'), VideoRef('a', '2')]);
    bag.setAll([VideoRef('a', '2'), VideoRef('b', '3')]);
    final ids = {bag.next()!.id, bag.next()!.id};
    expect(ids, {'2', '3'});
  });

  test('history goes back, then forward through the same videos', () {
    final h = PlayHistory();
    for (final id in ['a', 'b', 'c']) {
      h.push(VideoRef('x', id));
    }
    expect(h.back()?.id, 'b');
    expect(h.back()?.id, 'a');
    expect(h.back(), isNull);
    expect(h.forward()?.id, 'b');
    expect(h.forward()?.id, 'c');
    expect(h.forward(), isNull);
  });

  test('history is capped', () {
    final h = PlayHistory(cap: 3);
    for (var i = 0; i < 10; i++) {
      h.push(VideoRef('x', '$i'));
    }
    expect(h.back()?.id, '8');
    expect(h.back()?.id, '7');
    expect(h.canGoBack, isFalse);
  });

  test('motion score ignores the whole room getting brighter or darker', () {
    final a = Uint8List(768)..fillRange(0, 768, 100);
    final b = Uint8List(768)..fillRange(0, 768, 150);
    expect(motionScore(a, b), 0);
  });

  test('motion score is the percent of the frame that changed', () {
    final a = Uint8List(768)..fillRange(0, 768, 100);
    final b = Uint8List.fromList(a)..fillRange(0, 77, 200);
    expect(motionScore(a, b), closeTo(10.0, 0.1));
  });

  test('small sensor noise does not count as motion', () {
    final rng = Random(5);
    final a = Uint8List.fromList(List.generate(768, (_) => 120 + rng.nextInt(10)));
    final b = Uint8List.fromList(List.generate(768, (_) => 120 + rng.nextInt(10)));
    expect(motionScore(a, b), 0);
  });

  test('luma sampling reads a 320x240 frame', () {
    final y = Uint8List(320 * 240)..fillRange(0, 320 * 240, 80);
    final grid = sampleLuma(y, 320, 320, 240);
    expect(grid.length, 768);
    expect(grid.every((v) => v == 80), isTrue);
  });

  test('telegram photo message picks the largest size', () {
    final m = parseUpdate({
      'update_id': 10,
      'message': {
        'from': {'id': 42, 'first_name': 'Mark', 'last_name': 'A'},
        'chat': {'id': 42},
        'message_id': 99,
        'caption': 'beach day',
        'photo': [
          {'file_id': 'small', 'file_unique_id': 'u1'},
          {'file_id': 'big', 'file_unique_id': 'u2'},
        ],
      },
    })!;
    expect(m.updateId, 10);
    expect(m.messageId, 99);
    expect(m.fromId, 42);
    expect(m.fromName, 'Mark A');
    expect(m.fileId, 'big');
    expect(m.fileUniqueId, 'u2');
    expect(m.caption, 'beach day');
  });

  test('telegram image sent as a file counts, other files do not', () {
    Map<String, dynamic> doc(String mime) => {
          'update_id': 1,
          'message': {
            'from': {'id': 7, 'username': 'pal'},
            'chat': {'id': 7},
            'document': {'file_id': 'f', 'file_unique_id': 'd1', 'mime_type': mime},
          },
        };
    expect(parseUpdate(doc('image/png'))!.fileId, 'f');
    expect(parseUpdate(doc('application/pdf'))!.fileId, isNull);
    expect(parseUpdate(doc('image/svg+xml'))!.fileId, isNull);
    expect(parseUpdate(doc('image/png'))!.fromName, 'pal');
  });

  test('telegram updates without a message are skipped', () {
    expect(parseUpdate({'update_id': 3, 'edited_message': {}}), isNull);
  });

  test('photo items survive a save and load', () {
    final p = PhotoItem(
        id: 'u2', file: 'u2.jpg', fromId: 42, fromName: 'Mark', addedAt: 5, hidden: true, chatId: 42, messageId: 99);
    final back = PhotoItem.fromJson(p.toJson());
    expect(back.messageId, 99);
    expect(back.chatId, 42);
    expect(back.id, 'u2');
    expect(back.hidden, isTrue);
    expect(back.fromName, 'Mark');
  });

  test('quiet hours wrap past midnight', () {
    DateTime at(int h, int m) => DateTime(2026, 12, 6, h, m);
    const start = 23 * 60, end = 7 * 60;
    expect(inQuietHours(at(23, 0), start, end), isTrue);
    expect(inQuietHours(at(2, 30), start, end), isTrue);
    expect(inQuietHours(at(6, 59), start, end), isTrue);
    expect(inQuietHours(at(7, 0), start, end), isFalse);
    expect(inQuietHours(at(12, 0), start, end), isFalse);
    expect(inQuietHours(at(22, 59), start, end), isFalse);
  });

  test('quiet hours inside one day, and an empty window', () {
    DateTime at(int h, int m) => DateTime(2026, 12, 6, h, m);
    expect(inQuietHours(at(13, 0), 12 * 60, 14 * 60), isTrue);
    expect(inQuietHours(at(14, 0), 12 * 60, 14 * 60), isFalse);
    expect(inQuietHours(at(3, 0), 600, 600), isFalse);
  });

  test('account input parsing', () {
    expect(normalizeAccount('@Committee.Of.Affairs'), 'committee.of.affairs');
    expect(normalizeAccount('https://www.tiktok.com/@committee.of.affairs?lang=en'),
        'committee.of.affairs');
    expect(normalizeAccount('not a name!'), isNull);
  });
}
