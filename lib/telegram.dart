// Programmer: Mark Antonov
// Date: 12/03/2026
// description: pulls photos sent to the telegram bot and keeps only the ones from approved senders

import 'dart:convert';
import 'dart:io';

import 'photos.dart';
import 'store.dart';

class TelegramError implements Exception {
  TelegramError(this.message);
  final String message;
  @override
  String toString() => message;
}

class TelegramClient {
  TelegramClient(this.token);
  final String token;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  Future<Map<String, dynamic>> call(String method, [Map<String, String>? query]) async {
    final req = await _http.getUrl(Uri.https('api.telegram.org', '/bot$token/$method', query));
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    Map<String, dynamic> j;
    try {
      j = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      throw TelegramError('bad response (http ${res.statusCode})');
    }
    if (j['ok'] != true) throw TelegramError('${j['description'] ?? 'http ${res.statusCode}'}');
    return j;
  }

  Future<List<int>> download(String filePath) async {
    final req = await _http.getUrl(Uri.https('api.telegram.org', '/file/bot$token/$filePath'));
    final res = await req.close().timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw TelegramError('download failed (http ${res.statusCode})');
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  Future<String> username() async {
    final j = await call('getMe');
    return '${(j['result'] as Map)['username']}';
  }

  // replyTo threads the message under the original photo when it still exists
  Future<void> send(int chatId, String text, {int replyTo = 0}) async {
    await call('sendMessage', {
      'chat_id': '$chatId',
      'text': text,
      if (replyTo > 0)
        'reply_parameters': jsonEncode({'message_id': replyTo, 'allow_sending_without_reply': true}),
    });
  }

  Future<void> reply(int chatId, String text) async {
    try {
      await send(chatId, text);
    } catch (_) {}
  }
}

class IncomingMsg {
  IncomingMsg({
    required this.updateId,
    required this.chatId,
    this.messageId = 0,
    required this.fromId,
    required this.fromName,
    this.fileId,
    this.fileUniqueId,
    this.caption = '',
    this.text = '',
  });
  final int updateId;
  final int chatId;
  final int messageId;
  final int fromId;
  final String fromName;
  final String? fileId;
  final String? fileUniqueId;
  final String caption;
  final String text;
}

// photos come in several sizes (take the largest); images sent "as a file" come as documents
IncomingMsg? parseUpdate(Map<String, dynamic> u) {
  final m = u['message'];
  if (m is! Map) return null;
  final from = m['from'];
  final chat = m['chat'];
  if (from is! Map || chat is! Map) return null;
  final name = [from['first_name'], from['last_name']]
      .where((e) => e != null && '$e'.isNotEmpty)
      .join(' ');
  String? fileId;
  String? uniqueId;
  final photo = m['photo'];
  final doc = m['document'];
  if (photo is List && photo.isNotEmpty) {
    final big = photo.last as Map;
    fileId = '${big['file_id']}';
    uniqueId = '${big['file_unique_id']}';
  } else if (doc is Map && '${doc['mime_type']}'.startsWith('image/')) {
    fileId = '${doc['file_id']}';
    uniqueId = '${doc['file_unique_id']}';
  }
  return IncomingMsg(
    updateId: (u['update_id'] as num).toInt(),
    chatId: (chat['id'] as num).toInt(),
    messageId: (m['message_id'] as num?)?.toInt() ?? 0,
    fromId: (from['id'] as num).toInt(),
    fromName: name.isEmpty ? '${from['username'] ?? 'someone'}' : name,
    fileId: fileId,
    fileUniqueId: uniqueId,
    caption: '${m['caption'] ?? ''}',
    text: '${m['text'] ?? ''}',
  );
}

class PhotoInbox {
  PhotoInbox(this.store, this.library, {required this.log});
  final Store store;
  final PhotoLibrary library;
  final void Function(String) log;

  // settings and the frame both poll; only one may run at a time or messages get handled twice
  static bool _busy = false;

  // returns the ids of photos that were added
  Future<List<String>> poll() async {
    final token = store.botToken.trim();
    if (token.isEmpty || _busy) return const [];
    _busy = true;
    try {
      return await _poll(TelegramClient(token));
    } finally {
      _busy = false;
    }
  }

  Future<List<String>> _poll(TelegramClient tg) async {
    final j = await tg.call('getUpdates', {
      'offset': '${store.tgOffset}',
      'timeout': '0',
      'allowed_updates': '["message"]',
    });
    final added = <String>[];
    for (final raw in j['result'] as List) {
      final u = raw as Map<String, dynamic>;
      final m = parseUpdate(u);
      // a failure below leaves the offset here, so the same message is retried next poll
      if (m != null) await _handle(tg, m, added);
      store.tgOffset = (u['update_id'] as num).toInt() + 1;
    }
    return added;
  }

  Future<void> _handle(TelegramClient tg, IncomingMsg m, List<String> added) async {
    final status = store.senderStatus(m.fromId);
    if (status == 'blocked') return;
    if (status != 'approved') {
      if (status == 'unknown') {
        await store.setSender(m.fromId, m.fromName, 'pending');
        log('new sender ${m.fromName} is waiting for approval');
      }
      await tg.reply(m.chatId,
          'Hi! The owner has to approve you before your photos show up. Send them again once you are approved.');
      return;
    }
    if (m.fileId == null) {
      await tg.reply(m.chatId, 'Send me a photo and it will show up on the wall.');
      return;
    }
    if (library.has(m.fileUniqueId!)) return;
    final f = await tg.call('getFile', {'file_id': m.fileId!});
    final path = '${(f['result'] as Map)['file_path']}';
    final dot = path.lastIndexOf('.');
    final ext = dot == -1 ? 'jpg' : path.substring(dot + 1).toLowerCase();
    final bytes = await tg.download(path);
    await library.add(
      PhotoItem(
        id: m.fileUniqueId!,
        file: '${m.fileUniqueId}.$ext',
        fromId: m.fromId,
        fromName: m.fromName,
        caption: m.caption,
        addedAt: DateTime.now().millisecondsSinceEpoch,
        chatId: m.chatId,
        messageId: m.messageId,
      ),
      bytes,
    );
    added.add(m.fileUniqueId!);
    log('new photo from ${m.fromName}');
    await tg.reply(m.chatId, 'Added to the wall.');
  }
}
