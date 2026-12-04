/// Lecteur vidéo : élément <video> du navigateur (web) ou mpv (Windows).
library;

export 'video_web.dart' if (dart.library.io) 'video_native.dart';
