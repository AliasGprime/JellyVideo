import '../platform/platform.dart';

/// Application Windows ou Linux : mpv lit presque tous les fichiers tels quels (MKV,
/// HEVC, AV1, DTS, TrueHD…), avec leurs pistes audio et leurs sous-titres
/// (texte et image). Le serveur ne convertit que si un débit maximal plus
/// faible que celui du fichier est choisi.
Map<String, dynamic> browserProfile({
  required int maxBitrate,
  bool burnSubtitles = false,
}) {
  const embedded = [
    'srt',
    'subrip',
    'ass',
    'ssa',
    'vtt',
    'webvtt',
    'mov_text',
    'pgssub',
    'dvdsub',
    'dvbsub',
    'dvb_subtitle',
  ];
  // Le serveur les convertit en WebVTT, comme pour la version web.
  const externalText = ['vtt'];
  return {
    'Name': 'JellyVideo $platformSystem',
    'MaxStreamingBitrate': maxBitrate,
    'MaxStaticBitrate': maxBitrate,
    'MusicStreamingTranscodingBitrate': 384000,
    'DirectPlayProfiles': [
      // Aucun format imposé : tout conteneur, tout codec.
      {'Type': 'Video'},
      {'Type': 'Audio'},
    ],
    'TranscodingProfiles': [
      {
        'Container': 'ts',
        'Type': 'Video',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'VideoCodec': 'h264,hevc',
        'AudioCodec': 'aac,ac3,eac3,mp3,opus,flac',
        'MaxAudioChannels': '8',
        'MinSegments': '1',
        'BreakOnNonKeyFrames': true,
      },
    ],
    'ContainerProfiles': <Object>[],
    'CodecProfiles': <Object>[],
    // Sous-titres du fichier : affichés par mpv. Fichiers à part (.srt…) :
    // téléchargés et affichés par l'application.
    'SubtitleProfiles': [
      for (final f in embedded) {'Format': f, 'Method': 'Embed'},
      for (final f in externalText) {'Format': f, 'Method': 'External'},
      if (burnSubtitles)
        for (final f in embedded) {'Format': f, 'Method': 'Encode'},
    ],
  };
}
