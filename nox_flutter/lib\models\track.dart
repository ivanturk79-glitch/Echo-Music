class Track {
  final String id;
  final String title;
  final String artist;
  final int duration;
  final String cover;
  final String src;
  final String vid;
  final String mp3Url;
  final String scUrl;
  final String rawUrl;

  const Track({
    required this.id,
    required this.title,
    required this.artist,
    this.duration = 0,
    this.cover = '',
    this.src = 'MP3',
    this.vid = '',
    this.mp3Url = '',
    this.scUrl = '',
    this.rawUrl = '',
  });

  String get stableKey =>
      '${artist.trim().toLowerCase()}|${title.trim().toLowerCase()}';

  factory Track.fromJson(Map<String, dynamic> j) {
    final title = (j['n'] ?? j['title'] ?? 'Без названия').toString().trim();
    final artist = (j['a'] ?? j['artist'] ?? 'Исполнитель').toString().trim();
    final vid = (j['vid'] ?? '').toString().trim();
    final mp3Url = (j['mp3_url'] ?? '').toString().trim();
    final scUrl = (j['sc_url'] ?? '').toString().trim();
    final rawUrl = (j['url'] ?? '').toString().trim();
    final id = (j['id'] ??
            (vid.isNotEmpty
                ? 'yt:$vid'
                : (mp3Url.isNotEmpty
                    ? 'mp3:${mp3Url.hashCode}'
                    : '${artist.toLowerCase()}_${title.toLowerCase()}')))
        .toString();
    final rawDur = j['d'] ?? j['duration'] ?? 0;
    final dur = rawDur is num ? rawDur.round() : int.tryParse('$rawDur') ?? 0;
    return Track(
      id: id,
      title: title.isEmpty ? 'Без названия' : title,
      artist: artist.isEmpty ? 'Исполнитель' : artist,
      duration: dur,
      cover: (j['cover'] ?? j['artwork'] ?? '').toString().trim(),
      src: (j['src'] ?? (mp3Url.isNotEmpty ? 'MP3' : 'YTMusic')).toString(),
      vid: vid,
      mp3Url: mp3Url,
      scUrl: scUrl,
      rawUrl: rawUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': title,
        'a': artist,
        'd': duration,
        'cover': cover,
        'src': src,
        'vid': vid,
        'mp3_url': mp3Url,
        'sc_url': scUrl,
        'url': rawUrl,
      };

  Track copyWith({
    String? cover,
    String? src,
    String? vid,
    String? mp3Url,
    String? scUrl,
    String? rawUrl,
    int? duration,
  }) {
    return Track(
      id: id,
      title: title,
      artist: artist,
      duration: duration ?? this.duration,
      cover: cover ?? this.cover,
      src: src ?? this.src,
      vid: vid ?? this.vid,
      mp3Url: mp3Url ?? this.mp3Url,
      scUrl: scUrl ?? this.scUrl,
      rawUrl: rawUrl ?? this.rawUrl,
    );
  }
}
