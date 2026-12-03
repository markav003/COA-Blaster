// Programmer: Mark Antonov
// Date: 12/03/2026
// description: defaults, user agents, and the html/url builders for the tiktok embed player

const defaultAccounts = ['committee.of.affairs'];

// known-good ids so the wall has something to play before the first harvest finishes
const seedIds = <String, List<String>>{
  'committee.of.affairs': [
    '7506545642395815190',
    '7534423453852536086',
    '7393393754591268129',
  ],
};

// fallback if the profile page doesn't expose the account's secUid
const knownSecUids = <String, String>{
  'committee.of.affairs':
      'MS4wLjABAAAA6x1tDffZUdYCw1meCBwxbJwVAUKkUHOD30nJbsAIvbdo0-ez0LGrXJl3O-LXm7CY',
};

// the host page needs some origin; tiktok rate limits embeds per domain
const hostBaseUrl = 'https://wallart.local/';

const desktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const mobileUa =
    'Mozilla/5.0 (Linux; Android 12; SM-T500) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

String playerUrl(String id, {required bool muted}) {
  final q = <String, String>{
    'autoplay': '1',
    'controls': '0',
    'progress_bar': '0',
    'play_button': '0',
    'volume_control': '0',
    'fullscreen_button': '0',
    'timestamp': '0',
    'loop': '0',
    'music_info': '0',
    'description': '0',
    'rel': '0',
    'native_context_menu': '0',
    'closed_caption': '0',
    if (muted) 'force_muted': '1',
  };
  return Uri.https('www.tiktok.com', '/player/v1/$id', q).toString();
}

// accepts "name", "@name", or a full profile link
String? normalizeAccount(String raw) {
  var s = raw.trim();
  final link = RegExp(r'tiktok\.com/@([^/?#\s]+)').firstMatch(s);
  if (link != null) s = link.group(1)!;
  s = s.replaceFirst(RegExp(r'^@'), '').toLowerCase();
  if (!RegExp(r'^[a-z0-9._]{2,24}$').hasMatch(s)) return null;
  return s;
}

// iframe host: forwards player events to flutter through the Wall channel
const playerHostHtml = '''
<!doctype html>
<html>
<head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
  html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
  iframe { position: fixed; inset: 0; border: 0; width: 100%; height: 100%; }
</style>
</head>
<body>
<iframe id="p" allow="autoplay; fullscreen; encrypted-media; picture-in-picture"></iframe>
<script>
  var frame = document.getElementById('p');
  function setSrc(u) { frame.src = u; }
  function send(type, value) {
    try {
      frame.contentWindow.postMessage({ type: type, value: value, 'x-tiktok-player': true }, '*');
    } catch (e) {}
  }
  window.addEventListener('message', function (e) {
    var d = e.data;
    if (typeof d === 'string') { try { d = JSON.parse(d); } catch (err) { return; } }
    if (!d || !d['x-tiktok-player']) return;
    Wall.postMessage(JSON.stringify({ type: d.type, value: d.value }));
  });
</script>
</body>
</html>
''';
