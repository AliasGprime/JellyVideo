import 'package:web/web.dart' as web;

/// Ce que le navigateur sait lire, testé une fois sur un élément <video>.
class BrowserCaps {
  BrowserCaps._();

  static final web.HTMLVideoElement _v =
      web.document.createElement('video') as web.HTMLVideoElement;

  static bool _can(String type) => _v.canPlayType(type).isNotEmpty;

  static final bool hevc =
      _can('video/mp4; codecs="hvc1.1.6.L120.90"') ||
      _can('video/mp4; codecs="hev1.1.6.L120.90"');
  static final bool av1 = _can('video/mp4; codecs="av01.0.08M.08"');
  static final bool vp9 = _can('video/webm; codecs="vp9"');
  static final bool ac3 = _can('audio/mp4; codecs="ac-3"');
  static final bool eac3 = _can('audio/mp4; codecs="ec-3"');
  static final bool flac = _can('audio/mp4; codecs="flac"');
  static final bool opus = _can('audio/webm; codecs="opus"');

  // MKV lu directement (Chrome et Edge récents ; pas Firefox).
  static bool _mkv(String codecs) =>
      _can('video/x-matroska; codecs="$codecs"');
  static final bool mkv = _mkv('avc1.640028, mp4a.40.2');
  static List<String> get mkvVideo => [
    if (_mkv('avc1.640028')) 'h264',
    if (_mkv('hvc1.1.6.L120.90') || _mkv('hev1.1.6.L120.90')) 'hevc',
    if (_mkv('av01.0.08M.08')) 'av1',
    if (_mkv('vp09.00.10.08')) 'vp9',
    if (_mkv('vp8')) 'vp8',
  ];
  static List<String> get mkvAudio => [
    if (_mkv('avc1.640028, mp4a.40.2')) 'aac',
    if (_mkv('avc1.640028, mp3')) 'mp3',
    if (_mkv('avc1.640028, opus')) 'opus',
    if (_mkv('avc1.640028, flac')) 'flac',
    if (_mkv('avc1.640028, vorbis')) 'vorbis',
    if (_mkv('avc1.640028, ac-3')) 'ac3',
    if (_mkv('avc1.640028, ec-3')) 'eac3',
  ];
}

/// Profil d'appareil envoyé à Jellyfin : il décide d'après lui si la vidéo
/// est lue telle quelle ou convertie (HLS en MP4 fragmenté).
Map<String, dynamic> browserProfile({
  required int maxBitrate,
  bool burnSubtitles = false,
}) {
  final videoMp4 = [
    'h264',
    if (BrowserCaps.hevc) 'hevc',
    if (BrowserCaps.av1) 'av1',
  ];
  final audioMp4 = [
    'aac',
    'mp3',
    if (BrowserCaps.opus) 'opus',
    if (BrowserCaps.flac) 'flac',
    if (BrowserCaps.ac3) 'ac3',
    if (BrowserCaps.eac3) 'eac3',
  ];
  final hlsVideo = ['h264', if (BrowserCaps.hevc) 'hevc'];
  final hlsAudio = [
    'aac',
    'mp3',
    if (BrowserCaps.ac3) 'ac3',
    if (BrowserCaps.eac3) 'eac3',
  ];
  return {
    'Name': 'JellyVideo',
    'MaxStreamingBitrate': maxBitrate,
    'MaxStaticBitrate': 200000000,
    'MusicStreamingTranscodingBitrate': 384000,
    'DirectPlayProfiles': [
      {
        'Container': 'mp4,m4v',
        'Type': 'Video',
        'VideoCodec': videoMp4.join(','),
        'AudioCodec': audioMp4.join(','),
      },
      {
        'Container': 'webm',
        'Type': 'Video',
        'VideoCodec': [
          'vp8',
          if (BrowserCaps.vp9) 'vp9',
          if (BrowserCaps.av1) 'av1',
        ].join(','),
        'AudioCodec': 'vorbis,opus',
      },
      if (BrowserCaps.mkv)
        {
          'Container': 'mkv',
          'Type': 'Video',
          'VideoCodec': BrowserCaps.mkvVideo.join(','),
          'AudioCodec': BrowserCaps.mkvAudio.join(','),
        },
    ],
    'TranscodingProfiles': [
      {
        'Container': 'mp4',
        'Type': 'Video',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'VideoCodec': hlsVideo.join(','),
        'AudioCodec': hlsAudio.join(','),
        'MaxAudioChannels': '6',
        'MinSegments': '1',
        'BreakOnNonKeyFrames': true,
        'CopyTimestamps': false,
      },
    ],
    'ContainerProfiles': <Object>[],
    'CodecProfiles': [
      {
        'Type': 'Video',
        'Codec': 'h264',
        'Conditions': [
          {
            'Condition': 'NotEquals',
            'Property': 'IsAnamorphic',
            'Value': 'true',
            'IsRequired': false,
          },
          {
            'Condition': 'LessThanEqual',
            'Property': 'VideoBitDepth',
            'Value': '8',
            'IsRequired': false,
          },
        ],
      },
    ],
    // Sous-titres texte : fichier WebVTT affiché par l'application. Images
    // (PGS, VobSub) ou choix « incrustés » : gravés dans l'image par le serveur.
    'SubtitleProfiles': burnSubtitles
        ? [
            {'Format': 'vtt', 'Method': 'Encode'},
            {'Format': 'subrip', 'Method': 'Encode'},
            {'Format': 'srt', 'Method': 'Encode'},
            {'Format': 'ass', 'Method': 'Encode'},
            {'Format': 'ssa', 'Method': 'Encode'},
            {'Format': 'pgssub', 'Method': 'Encode'},
            {'Format': 'dvdsub', 'Method': 'Encode'},
          ]
        : [
            {'Format': 'vtt', 'Method': 'External'},
            {'Format': 'pgssub', 'Method': 'Encode'},
            {'Format': 'dvdsub', 'Method': 'Encode'},
            {'Format': 'dvbsub', 'Method': 'Encode'},
          ],
  };
}
