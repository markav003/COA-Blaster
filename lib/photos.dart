// Programmer: Mark Antonov
// Date: 12/03/2026
// description: the photo library kept on the tablet (files plus an index in shared preferences)

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PhotoItem {
  PhotoItem({
    required this.id,
    required this.file,
    required this.fromId,
    required this.fromName,
    this.caption = '',
    required this.addedAt,
    this.hidden = false,
    this.chatId = 0,
    this.messageId = 0,
  });

  // telegram's file_unique_id, also used to skip duplicates
  final String id;
  final String file;
  final int fromId;
  final String fromName;
  final String caption;
  final int addedAt;
  bool hidden;
  // where the photo came from, so reactions can reply to it
  final int chatId;
  final int messageId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'file': file,
        'fromId': fromId,
        'fromName': fromName,
        'caption': caption,
        'addedAt': addedAt,
        'hidden': hidden,
        'chatId': chatId,
        'messageId': messageId,
      };

  factory PhotoItem.fromJson(Map<String, dynamic> j) => PhotoItem(
        id: '${j['id']}',
        file: '${j['file']}',
        fromId: (j['fromId'] as num?)?.toInt() ?? 0,
        fromName: '${j['fromName'] ?? ''}',
        caption: '${j['caption'] ?? ''}',
        addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
        hidden: j['hidden'] == true,
        chatId: (j['chatId'] as num?)?.toInt() ?? 0,
        messageId: (j['messageId'] as num?)?.toInt() ?? 0,
      );
}

class PhotoLibrary {
  PhotoLibrary(this._p, this.dir) {
    _load();
  }

  final SharedPreferences _p;
  final Directory dir;
  final List<PhotoItem> items = [];

  static Future<PhotoLibrary> open(SharedPreferences p) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/photos');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return PhotoLibrary(p, dir);
  }

  void _load() {
    items.clear();
    final raw = _p.getString('photos');
    if (raw == null) return;
    try {
      for (final j in jsonDecode(raw) as List) {
        items.add(PhotoItem.fromJson(j as Map<String, dynamic>));
      }
    } catch (_) {}
  }

  Future<void> _save() =>
      _p.setString('photos', jsonEncode(items.map((p) => p.toJson()).toList()));

  File fileFor(PhotoItem p) => File('${dir.path}/${p.file}');

  bool has(String id) => items.any((p) => p.id == id);

  PhotoItem? byId(String id) {
    for (final p in items) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<PhotoItem> get visible => items.where((p) => !p.hidden && fileFor(p).existsSync()).toList();

  Future<void> add(PhotoItem p, List<int> bytes) async {
    await fileFor(p).writeAsBytes(bytes, flush: true);
    items.add(p);
    await _save();
  }

  Future<void> setHidden(Iterable<String> ids, bool hidden) async {
    final set = ids.toSet();
    for (final p in items) {
      if (set.contains(p.id)) p.hidden = hidden;
    }
    await _save();
  }

  Future<void> delete(Iterable<String> ids) async {
    final set = ids.toSet();
    for (final p in items.where((p) => set.contains(p.id))) {
      try {
        fileFor(p).deleteSync();
      } catch (_) {}
    }
    items.removeWhere((p) => set.contains(p.id));
    await _save();
  }
}
