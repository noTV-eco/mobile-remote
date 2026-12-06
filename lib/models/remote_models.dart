const String kMediaOrigin = 'https://media.noemt.dev';
const String kAccountOrigin = 'https://account.noemt.dev';

class TvDevice {
  const TvDevice({required this.device, required this.name, required this.online});

  final String device;
  final String name;
  final bool online;

  factory TvDevice.fromJson(Map<String, dynamic> j) {
    return TvDevice(
      device: (j['device'] ?? '').toString(),
      name: (j['name'] ?? 'TV').toString(),
      online: j['online'] == true,
    );
  }
}

class TvAppItem {
  const TvAppItem({required this.packageName, required this.label, this.bannerTag = ''});

  final String packageName;
  final String label;
  final String bannerTag;

  String bannerUrl(String deviceId) =>
      '$kMediaOrigin/api/tv-launcher/art/${Uri.encodeComponent(deviceId)}/${Uri.encodeComponent(packageName)}.webp${bannerTag.isNotEmpty ? '?v=$bannerTag' : ''}';

  factory TvAppItem.fromJson(Map<String, dynamic> j, Map<String, dynamic> artMap) {
    final pkg = (j['package'] ?? j['packageName'] ?? '').toString();
    return TvAppItem(
      packageName: pkg,
      label: (j['label'] ?? j['name'] ?? pkg).toString(),
      bannerTag: (artMap['$pkg.banner'] ?? '').toString(),
    );
  }
}

class TvLiveSnapshot {
  const TvLiveSnapshot({
    this.device = '',
    this.name = 'TV',
    this.online = false,
    this.foregroundPackage = '',
    this.nowTitle = '',
    this.nowArtist = '',
    this.nowPlaying = false,
    this.volume = 0,
    this.muted = false,
    this.apps = const [],
    this.inputs = const [],
  });

  final String device;
  final String name;
  final bool online;
  final String foregroundPackage;
  final String nowTitle;
  final String nowArtist;
  final bool nowPlaying;
  final int volume;
  final bool muted;
  final List<TvAppItem> apps;
  final List<String> inputs;

  factory TvLiveSnapshot.fromJson(Map<String, dynamic> j) {
    final st = (j['state'] is Map<String, dynamic>) ? j['state'] as Map<String, dynamic> : const <String, dynamic>{};
    final art = (st['art'] is Map<String, dynamic>) ? st['art'] as Map<String, dynamic> : const <String, dynamic>{};
    final np = (st['nowPlaying'] is Map<String, dynamic>) ? st['nowPlaying'] as Map<String, dynamic> : st;
    final rawApps = (st['apps'] as List?) ?? const [];
    final rawInputs = (st['inputs'] as List?) ?? const [];
    return TvLiveSnapshot(
      device: (j['device'] ?? '').toString(),
      name: (j['name'] ?? 'TV').toString(),
      online: j['online'] == true,
      foregroundPackage: (st['foreground'] ?? st['foregroundApp'] ?? '').toString(),
      nowTitle: (np['title'] ?? st['mediaTitle'] ?? '').toString(),
      nowArtist: (np['artist'] ?? st['mediaArtist'] ?? '').toString(),
      nowPlaying: np['playing'] == true || st['playing'] == true,
      volume: (st['volume'] as num?)?.toInt() ?? 0,
      muted: st['muted'] == true,
      apps: rawApps.whereType<Map<String, dynamic>>().map((a) => TvAppItem.fromJson(a, art)).toList(),
      inputs: rawInputs.map((e) => e is Map ? (e['id'] ?? e['label'] ?? '').toString() : e.toString()).where((s) => s.isNotEmpty).toList(),
    );
  }
}

String? extractYouTubeId(String raw) {
  final s = raw.trim();
  if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(s)) return s;
  final uri = Uri.tryParse(s);
  if (uri == null) return null;
  final v = uri.queryParameters['v'];
  if (v != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v)) return v;
  if (uri.pathSegments.isNotEmpty) {
    for (final seg in uri.pathSegments.reversed) {
      if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(seg)) return seg;
    }
  }
  return null;
}
