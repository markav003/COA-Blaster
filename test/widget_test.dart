// Programmer: Mark Antonov
// Date: 12/03/2026
// description: checks the shuffle bag weighting and account input parsing

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tiktok_wall_art/config.dart';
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

  test('account input parsing', () {
    expect(normalizeAccount('@Committee.Of.Affairs'), 'committee.of.affairs');
    expect(normalizeAccount('https://www.tiktok.com/@committee.of.affairs?lang=en'),
        'committee.of.affairs');
    expect(normalizeAccount('not a name!'), isNull);
  });
}
