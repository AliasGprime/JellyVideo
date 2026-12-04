import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// hls.js (web/hls/hls.min.js) : lit les vidéos converties par Jellyfin
/// (HLS) dans les navigateurs qui ne le font pas d'eux-mêmes.
@JS('Hls')
extension type _Hls._(JSObject _) implements JSObject {
  external _Hls([JSObject? config]);
  external static bool isSupported();
  external void loadSource(String url);
  external void attachMedia(web.HTMLMediaElement el);
  external void destroy();
  external void on(String event, JSFunction cb);
  external void startLoad([num startPosition]);
  external void recoverMediaError();
}

extension type _HlsError._(JSObject _) implements JSObject {
  external bool get fatal;
  external String get type;
  external String get details;
}

bool get _hlsAvailable => globalContext.has('Hls') && _Hls.isSupported();

/// Un élément <video> du navigateur affiché dans Flutter. Les commandes
/// (lecture, barre de temps…) sont dessinées par Flutter par-dessus.
class VideoElement {
  static int _count = 0;

  final web.HTMLVideoElement el;
  final String viewType;
  _Hls? _hls;

  /// Erreur de lecture (message lisible) ; appelé une seule fois par source.
  void Function(String message)? onError;
  void Function()? onEnded;

  VideoElement._(this.el, this.viewType);

  factory VideoElement() {
    final el = web.document.createElement('video') as web.HTMLVideoElement;
    el.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'contain'
      ..backgroundColor = 'black'
      // Les clics vont aux commandes Flutter, pas à la vidéo.
      ..pointerEvents = 'none';
    el.playsInline = true;
    el.preload = 'auto';
    final type = 'jellyvideo-video-${_count++}';
    ui_web.platformViewRegistry.registerViewFactory(type, (int _) => el);
    final v = VideoElement._(el, type);
    el.addEventListener('ended', ((web.Event _) => v.onEnded?.call()).toJS);
    el.addEventListener(
      'error',
      ((web.Event _) {
        final e = el.error;
        if (e == null || el.src.isEmpty && v._hls == null) return;
        v.onError?.call(switch (e.code) {
          2 => 'Erreur réseau pendant la lecture.',
          3 => 'La vidéo n\'a pas pu être décodée.',
          4 => 'Format vidéo non pris en charge par ce navigateur.',
          _ => 'Lecture interrompue.',
        });
      }).toJS,
    );
    return v;
  }

  Widget get view => HtmlElementView(viewType: viewType);

  /// Le navigateur ne sait pas changer de piste dans un fichier : c'est le
  /// serveur qui s'en charge.
  bool get handlesTracks => false;
  Future<void> selectAudio(int nth) async {}
  Future<void> selectSubtitle(int nth) async {}

  /// Charge une source. [hls] : flux converti (playlist .m3u8).
  void load(String url, {required bool hls, Duration start = Duration.zero}) {
    _detach();
    final startSec = start.inMilliseconds / 1000;
    if (hls && _hlsAvailable) {
      final h = _Hls(
        {
              'startPosition': startSec,
              'maxBufferLength': 30,
              'maxMaxBufferLength': 120,
              // Jellyfin peut mettre du temps à préparer les premiers segments.
              'manifestLoadingTimeOut': 30000,
              'fragLoadingTimeOut': 60000,
              'levelLoadingTimeOut': 30000,
            }.jsify()
            as JSObject,
      );
      var mediaRetries = 0;
      h.on(
        'hlsError',
        ((JSAny _, _HlsError data) {
          if (!data.fatal) return;
          if (data.type == 'networkError') {
            h.startLoad();
          } else if (data.type == 'mediaError' && mediaRetries++ < 2) {
            h.recoverMediaError();
          } else {
            onError?.call('Lecture impossible (${data.details}).');
          }
        }).toJS,
      );
      h.loadSource(url);
      h.attachMedia(el);
      _hls = h;
    } else {
      el.src = url;
      if (startSec > 0) {
        void seekOnce(web.Event _) => el.currentTime = startSec;
        el.addEventListener(
          'loadedmetadata',
          seekOnce.toJS,
          web.AddEventListenerOptions(once: true),
        );
      }
      el.load();
    }
  }

  void _detach() {
    _hls?.destroy();
    _hls = null;
    if (el.src.isNotEmpty) {
      el.removeAttribute('src');
      el.load();
    }
  }

  Future<bool> play() async {
    try {
      await el.play().toDart;
      return true;
    } catch (_) {
      // Lecture automatique refusée par le navigateur : l'utilisateur
      // appuiera sur Lecture.
      return false;
    }
  }

  void pause() => el.pause();
  bool get paused => el.paused;
  bool get ended => el.ended;

  Duration get position =>
      Duration(milliseconds: (el.currentTime * 1000).round());
  set position(Duration d) => el.currentTime = d.inMilliseconds / 1000;

  Duration? get duration {
    final d = el.duration;
    if (d.isNaN || d.isInfinite || d <= 0) return null;
    return Duration(milliseconds: (d * 1000).round());
  }

  /// Fin de la partie déjà chargée autour de la position actuelle.
  Duration get bufferedEnd {
    final b = el.buffered;
    final t = el.currentTime;
    for (var i = 0; i < b.length; i++) {
      if (b.start(i) <= t + 0.5 && b.end(i) >= t) {
        return Duration(milliseconds: (b.end(i) * 1000).round());
      }
    }
    return position;
  }

  /// En attente de données (le serveur prépare la suite).
  bool get waiting => !el.paused && el.readyState < 3;

  double get volume => el.volume;
  set volume(double v) => el.volume = v.clamp(0, 1);
  bool get muted => el.muted;
  set muted(bool m) => el.muted = m;

  void dispose() {
    onError = null;
    onEnded = null;
    el.pause();
    _detach();
  }
}

/// Plein écran de toute la page (les commandes Flutter restent visibles).
bool get isFullscreen => web.document.fullscreenElement != null;

Future<void> toggleFullscreen() async {
  try {
    if (isFullscreen) {
      await web.document.exitFullscreen().toDart;
    } else {
      await web.document.documentElement!.requestFullscreen().toDart;
    }
  } catch (_) {}
}

Future<void> exitFullscreen() async {
  if (!isFullscreen) return;
  try {
    await web.document.exitFullscreen().toDart;
  } catch (_) {}
}
