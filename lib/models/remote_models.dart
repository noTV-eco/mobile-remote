const String kMediaOrigin = 'https://media.noemt.dev';
const String kAccountOrigin = 'https://account.noemt.dev';
const String kLauncherPackage = 'dev.noemt.tv.launcher';

/// Server limit for the `text` remote action (`tv_remote_live.clean_input`).
const int kMaxTextLength = 200;

Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};
List<dynamic> _list(Object? v) => v is List ? v : const [];
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
double _double(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// One TV of the household (`GET /api/tv-launcher/mine`).
class TvDevice {
  const TvDevice({required this.device, required this.name, required this.online, this.seen = 0});

  final String device;
  final String name;
  final bool online;
  final double seen;

  factory TvDevice.fromJson(Map<String, dynamic> j) {
    return TvDevice(
      device: (j['device'] ?? '').toString(),
      name: (j['name'] ?? 'TV').toString(),
      online: j['online'] == true,
      seen: _double(j['seen']),
    );
  }
}

/// An installed app as the TV reported it (`GET /api/tv-launcher/config` → `apps`).
class TvAppItem {
  const TvAppItem({required this.packageName, required this.label, this.bannerTag = '', this.iconDataUrl});

  final String packageName;
  final String label;
  final String bannerTag;

  /// `data:image/…;base64,…` icon (only sent to phones), used when there is no banner.
  final String? iconDataUrl;

  String bannerUrl(String deviceId) =>
      '$kMediaOrigin/api/tv-launcher/art/${Uri.encodeComponent(deviceId)}/${Uri.encodeComponent(packageName)}.webp${bannerTag.isNotEmpty ? '?v=$bannerTag' : ''}';

  factory TvAppItem.fromJson(
    Map<String, dynamic> j,
    Map<String, dynamic> artMap, [
    Map<String, dynamic> labels = const {},
  ]) {
    final pkg = (j['package'] ?? j['packageName'] ?? '').toString();
    final icon = j['icon'];
    return TvAppItem(
      packageName: pkg,
      label: (labels[pkg] ?? j['label'] ?? j['name'] ?? pkg).toString(),
      bannerTag: (artMap['$pkg.banner'] ?? '').toString(),
      iconDataUrl: icon is String && icon.startsWith('data:image/') ? icon : null,
    );
  }
}

/// An HDMI/AV input of the TV (`config.inputs`).
class TvInput {
  const TvInput({required this.id, required this.label, this.connected = false});

  final String id;
  final String label;
  final bool connected;

  factory TvInput.fromJson(Object? raw) {
    if (raw is Map) {
      final id = (raw['id'] ?? '').toString();
      final label = (raw['label'] ?? '').toString();
      return TvInput(id: id, label: label.isNotEmpty ? label : id, connected: raw['connected'] == true);
    }
    final s = '${raw ?? ''}';
    return TvInput(id: s, label: s);
  }
}

/// Launcher config of one TV as the phone sees it: visible apps (with custom labels, hidden apps
/// removed), inputs and the banner art tags.
class TvLauncherConfig {
  const TvLauncherConfig({this.apps = const [], this.inputs = const []});

  final List<TvAppItem> apps;
  final List<TvInput> inputs;

  factory TvLauncherConfig.fromJson(Map<String, dynamic> j) {
    final cfg = _map(j['config']);
    final art = _map(j['art']);
    final labels = _map(cfg['customLabels']);
    final hidden = _list(cfg['hiddenPackages']).map((e) => '$e').toSet();
    final showSideloaded = cfg['showSideloadedApps'] != false;
    final dock = _list(cfg['dockPackages']).map((e) => '$e').toList();
    final apps = _list(j['apps'])
        .whereType<Map>()
        .map((a) => a.cast<String, dynamic>())
        .where((a) {
          final pkg = '${a['package'] ?? ''}';
          if (pkg.isEmpty || pkg == kLauncherPackage || hidden.contains(pkg)) return false;
          return showSideloaded || a['sideloaded'] != true;
        })
        .map((a) => TvAppItem.fromJson(a, art, labels))
        .toList();
    // Dock apps first (as on the TV), then alphabetically.
    int rank(TvAppItem a) {
      final i = dock.indexOf(a.packageName);
      return i < 0 ? 1000 : i;
    }

    apps.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    final inputs = _list(j['inputs']).map(TvInput.fromJson).where((i) => i.id.isNotEmpty).toList();
    return TvLauncherConfig(apps: apps, inputs: inputs);
  }
}

/// The media session the TV reports (`state.media`).
class TvMedia {
  const TvMedia({
    this.packageName = '',
    this.title = '',
    this.artist = '',
    this.album = '',
    this.artwork = '',
    this.durationMs = 0,
    this.positionMs = 0,
    this.positionAt = 0,
    this.speed = 1,
    this.playing = false,
    this.canSeek = false,
  });

  final String packageName;
  final String title;
  final String artist;
  final String album;
  final String artwork;
  final int durationMs;
  final int positionMs;

  /// Server clock (ms since epoch) at which [positionMs] was measured.
  final int positionAt;
  final double speed;
  final bool playing;
  final bool canSeek;

  bool get hasContent => title.isNotEmpty || artist.isNotEmpty;

  /// Current position, extrapolated while playing. [serverNowMs] is the server clock now.
  int positionAtServerTime(int serverNowMs) {
    var p = positionMs;
    if (playing && positionAt > 0 && serverNowMs > positionAt) {
      p += ((serverNowMs - positionAt) * (speed <= 0 ? 1 : speed)).round();
    }
    if (durationMs > 0 && p > durationMs) p = durationMs;
    return p < 0 ? 0 : p;
  }

  factory TvMedia.fromJson(Map<String, dynamic> j) {
    final art = (j['artwork'] ?? '').toString();
    return TvMedia(
      packageName: (j['package'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      artist: (j['artist'] ?? '').toString(),
      album: (j['album'] ?? '').toString(),
      artwork: art.startsWith('https://') ? art : '',
      durationMs: _int(j['durationMs']),
      positionMs: _int(j['positionMs']),
      positionAt: _int(j['positionAt']),
      speed: j['speed'] is num ? (j['speed'] as num).toDouble() : 1,
      playing: j['playing'] == true,
      canSeek: j['canSeek'] == true,
    );
  }
}

/// One `state` event of `GET /api/tv-launcher/remote/live`.
class TvLiveSnapshot {
  const TvLiveSnapshot({
    this.device = '',
    this.name = 'TV',
    this.online = false,
    this.home = false,
    this.foregroundPackage = '',
    this.foregroundLabel = '',
    this.media,
    this.serverNowMs = 0,
  });

  final String device;
  final String name;
  final bool online;
  final bool home;
  final String foregroundPackage;
  final String foregroundLabel;
  final TvMedia? media;

  /// Server clock in ms when the event was produced (for position extrapolation).
  final int serverNowMs;

  String get nowTitle => media?.title ?? '';
  String get nowArtist => media?.artist ?? '';
  bool get nowPlaying => media?.playing ?? false;

  TvLiveSnapshot copyWith({bool? online, int? serverNowMs}) => TvLiveSnapshot(
    device: device,
    name: name,
    online: online ?? this.online,
    home: home,
    foregroundPackage: foregroundPackage,
    foregroundLabel: foregroundLabel,
    media: media,
    serverNowMs: serverNowMs ?? this.serverNowMs,
  );

  factory TvLiveSnapshot.fromJson(Map<String, dynamic> j) {
    final st = _map(j['state']);
    final fgRaw = st['foreground'];
    final fg = _map(fgRaw);
    final fgPkg = fgRaw is String ? fgRaw : (fg['package'] ?? '').toString();
    final media = st['media'] is Map ? TvMedia.fromJson(_map(st['media'])) : null;
    return TvLiveSnapshot(
      device: (j['device'] ?? '').toString(),
      name: (j['name'] ?? 'TV').toString(),
      online: j['online'] == true,
      home: st['home'] == true,
      foregroundPackage: fgPkg,
      foregroundLabel: (fg['label'] ?? fgPkg).toString(),
      media: media != null && media.hasContent ? media : null,
      serverNowMs: (_double(j['serverNow']) * 1000).round(),
    );
  }
}

/// A queued guest request in Pass the Aux.
class AuxQueueItem {
  const AuxQueueItem({
    required this.id,
    required this.title,
    this.artist = '',
    this.artwork = '',
    this.addedByName = '',
    this.votes = 0,
  });

  final String id;
  final String title;
  final String artist;
  final String artwork;
  final String addedByName;
  final int votes;

  factory AuxQueueItem.fromJson(Map<String, dynamic> j) {
    final art = (j['artwork'] ?? '').toString().replaceAll('{w}x{h}', '120x120');
    return AuxQueueItem(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      artist: (j['artist'] ?? '').toString(),
      artwork: art.startsWith('https://') ? art : '',
      addedByName: (j['addedByName'] ?? '').toString(),
      votes: _int(j['votes']),
    );
  }
}

class AuxGuest {
  const AuxGuest({required this.guestId, required this.nickname});
  final String guestId;
  final String nickname;
}

/// Host view of the Pass the Aux party (`/app/api/aux/session`).
class AuxSession {
  const AuxSession({
    required this.pin,
    required this.status,
    this.displayUrl = '',
    this.expiresAt = 0,
    this.guestsCount = 0,
    this.queue = const [],
    this.guests = const [],
  });

  final String pin;

  /// active | paused | closed
  final String status;
  final String displayUrl;
  final double expiresAt;
  final int guestsCount;
  final List<AuxQueueItem> queue;
  final List<AuxGuest> guests;

  bool get paused => status == 'paused';
  bool get closed => status == 'closed';

  /// Parses `{active, session}`; null when there is no running party.
  static AuxSession? fromResponse(Map<String, dynamic> j) {
    if (j['active'] != true || j['session'] is! Map) return null;
    final s = _map(j['session']);
    final session = AuxSession(
      pin: (s['pin'] ?? '').toString(),
      status: (s['status'] ?? 'active').toString(),
      displayUrl: (s['displayUrl'] ?? s['shortUrl'] ?? s['joinUrl'] ?? '').toString(),
      expiresAt: _double(s['expiresAt']),
      guestsCount: _int(s['guestsCount']),
      queue: _list(s['queue']).whereType<Map>().map((e) => AuxQueueItem.fromJson(e.cast<String, dynamic>())).toList(),
      guests: _list(s['guests'])
          .whereType<Map>()
          .where((g) => g['kicked'] != true)
          .map((g) => AuxGuest(guestId: '${g['guestId'] ?? ''}', nickname: '${g['nickname'] ?? ''}'))
          .where((g) => g.guestId.isNotEmpty)
          .toList(),
    );
    return session.closed ? null : session;
  }
}

/// What a pasted string should do on the TV.
enum LinkKind { youtube, stream, mediaLink, text }

final RegExp _ytId = RegExp(r'^[A-Za-z0-9_-]{11}$');

String? extractYouTubeId(String raw) {
  final s = raw.trim();
  if (_ytId.hasMatch(s)) return s;
  final uri = Uri.tryParse(s);
  if (uri == null || !uri.hasScheme) return null;
  final host = uri.host.toLowerCase();
  final isYt =
      host == 'youtu.be' || host == 'youtube.com' || host.endsWith('.youtube.com') || host == 'youtube-nocookie.com';
  if (!isYt) return null;
  final v = uri.queryParameters['v'];
  if (v != null && _ytId.hasMatch(v)) return v;
  for (final seg in uri.pathSegments.reversed) {
    if (_ytId.hasMatch(seg)) return seg;
  }
  return null;
}

/// Plain words are typed on the TV; YouTube goes to noTV Video; .m3u8/.mp4 is cast as a stream;
/// any other https link (Apple Music, noTV …) goes through the server's link resolver.
LinkKind classifyInput(String raw) {
  final s = raw.trim();
  final uri = Uri.tryParse(s);
  final isUrl =
      uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty && !s.contains(' ');
  if (!isUrl) return LinkKind.text;
  if (extractYouTubeId(s) != null) return LinkKind.youtube;
  final path = uri.path.toLowerCase();
  if (path.endsWith('.m3u8') || path.endsWith('.mp4') || path.endsWith('.mpd') || path.endsWith('.webm')) {
    return LinkKind.stream;
  }
  return LinkKind.mediaLink;
}

/// Server limit: one line, at most [kMaxTextLength] characters.
String cleanRemoteText(String raw) => raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
