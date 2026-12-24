import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'black.dart';
import 'loudness.dart';
import 'video_effects.dart';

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

  /// À demander avant [load] : le navigateur ne laisse lire l'image (ou
  /// amplifier le son) d'un autre serveur que si la vidéo est chargée de cette façon.
  void watchPicture() => el.crossOrigin = 'anonymous';

  static web.CanvasRenderingContext2D? _probe;

  /// L'image affichée est toute noire (null : impossible à savoir).
  Future<bool?> isBlack() async {
    const w = 32, h = 18;
    if (el.readyState < 2) return null;
    try {
      final ctx = _probe ??=
          (web.document.createElement('canvas') as web.HTMLCanvasElement
                    ..width = w
                    ..height = h)
                  .getContext('2d', {'willReadFrequently': true}.jsify())
              as web.CanvasRenderingContext2D;
      ctx.drawImage(el, 0, 0, w, h);
      final px = ctx.getImageData(0, 0, w, h).data.toDart;
      return isBlackPicture(w * h, (p, c) => px[p * 4 + c]);
    } catch (_) {
      _probe = null;
      return null;
    }
  }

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
  /// Proportions de l'image (largeur / hauteur), une fois connues.
  double? get aspect {
    final w = el.videoWidth, h = el.videoHeight;
    return w > 0 && h > 0 ? w / h : null;
  }

  bool get waiting => !el.paused && el.readyState < 3;

  double _volume = 1;
  double get volume => _volume;
  set volume(double v) {
    _volume = v.clamp(0, 1);
    _applyVolume();
  }

  double _correction = 0;

  /// Correction du son de cette vidéo (dB), en plus du volume choisi.
  set correction(double db) {
    _correction = db;
    _applyVolume();
    if (_volume * dbToFactor(db) > 1) _openAmplifier();
  }

  VolumeRange _range = VolumeRange.off;
  double _lufs = usualLufs;

  double _boost = 0;
  bool _clean = false;

  /// Baisse en direct les scènes fortes d'une vidéo de force [lufs], après
  /// l'avoir montée de [boost] dB sans jamais dépasser le maximum.
  /// [clean] : retire un éventuel décalage du son.
  void setRange(
    VolumeRange range,
    double lufs, {
    double boost = 0,
    bool clean = false,
  }) {
    _clean = clean;
    _range = range;
    _lufs = lufs + boost;
    _boost = boost;
    _applyRange();
    if (range != VolumeRange.off || boost > 0) _openAmplifier();
  }

  web.DynamicsCompressorNode? _compressor;
  web.GainNode? _makeup, _raise;

  void _applyRange() {
    _raise?.gain.value = dbToFactor(_boost);
    final c = _compressor, m = _makeup;
    if (c == null || m == null) return;
    final t = _range.threshold(_lufs);
    c.threshold.value = t;
    c.ratio.value = _range.ratio;
    // Le navigateur ajoute de lui-même 60 % de la baisse maximale : on
    // l'enlève pour avoir la même hausse que dans l'application Windows.
    final added = -0.6 * t * (1 - 1 / _range.ratio);
    m.gain.value = dbToFactor(_range.makeup - added);
  }

  void _applyVolume() {
    final f = dbToFactor(_correction);
    final amp = _amplifier;
    if (amp != null) {
      amp.gain.value = f;
      el.volume = _volume;
    } else {
      el.volume = min(_volume * f, 1);
    }
  }

  /// Le navigateur ne monte pas une vidéo au-delà de 100 % : pour les plus
  /// faibles, le son passe par un amplificateur. Seulement s'il peut
  /// démarrer, sinon la vidéo deviendrait muette.
  static web.AudioContext? _audio;
  web.MediaElementAudioSourceNode? _source;
  web.GainNode? _amplifier;
  bool _disposed = false;

  Future<void> _openAmplifier() async {
    if (_amplifier != null || el.crossOrigin != 'anonymous') return;
    try {
      final ctx = _audio ??= web.AudioContext();
      if (ctx.state != 'running') {
        await ctx.resume().toDart.timeout(const Duration(seconds: 2));
      }
      if (_disposed || _amplifier != null || ctx.state != 'running') return;
      final amp = ctx.createGain();
      amp.gain.value = dbToFactor(_correction);
      amp.connect(ctx.destination);
      final source = ctx.createMediaElementSource(el);
      if (_range == VolumeRange.off && _boost <= 0) {
        source.connect(amp);
      } else {
        final up = _raise = ctx.createGain();
        if (_clean) {
          final high = ctx.createBiquadFilter();
          high.type = 'highpass';
          high.frequency.value = inaudibleBelow;
          source.connect(high);
          high.connect(up);
        } else {
          source.connect(up);
        }
        // Garde-fou : rien ne dépasse le maximum.
        final limit = ctx.createDynamicsCompressor();
        limit.threshold.value = -2;
        limit.knee.value = 0;
        limit.ratio.value = 20;
        limit.attack.value = 0.002;
        limit.release.value = 0.1;
        if (_range == VolumeRange.off) {
          up.connect(limit);
        } else {
          final c = ctx.createDynamicsCompressor();
          c.knee.value = 0;
          c.attack.value = 0.015;
          c.release.value = 0.5;
          final m = ctx.createGain();
          up.connect(c);
          c.connect(m);
          m.connect(limit);
          _compressor = c;
          _makeup = m;
        }
        limit.connect(amp);
        _applyRange();
      }
      _source = source;
      _amplifier = amp;
      _applyVolume();
    } catch (_) {}
  }

  /// Filtre de couleurs des effets visuels (CSS ; vide : aucun).
  /// Effet visuel : filtre de couleurs et, pour le mode CRT, image bombée
  /// comme sur un vieux téléviseur (filtre SVG de déformation).
  void setEffect(VideoEffect e) {
    var css = e.cssFilter;
    if (e == VideoEffect.crt) {
      _addBulgeFilter();
      css = 'url(#$_bulgeId) $css';
    }
    el.style.filter = css;
  }

  static const _bulgeId = 'jellyvideo-crt-bulge';
  static bool _bulgeAdded = false;

  /// Ajoute une fois à la page le filtre qui bombe l'image : une carte de
  /// déplacement où chaque point va chercher l'image un peu plus loin du
  /// centre, d'autant plus qu'il est près des coins.
  static void _addBulgeFilter() {
    if (_bulgeAdded) return;
    _bulgeAdded = true;
    const n = 256, curve = crtCurve, scale = 0.26;
    final px = Uint8ClampedList(n * n * 4);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final u = (x + 0.5) / n * 2 - 1, v = (y + 0.5) / n * 2 - 1;
        final r2 = u * u + v * v;
        final i = (y * n + x) * 4;
        px[i] = ((0.5 + u * curve * r2 / 2 / scale) * 255).round();
        px[i + 1] = ((0.5 + v * curve * r2 / 2 / scale) * 255).round();
        px[i + 2] = 128;
        px[i + 3] = 255;
      }
    }
    final canvas = web.document.createElement('canvas') as web.HTMLCanvasElement
      ..width = n
      ..height = n;
    (canvas.getContext('2d') as web.CanvasRenderingContext2D).putImageData(
      web.ImageData(px.toJS, n, n.toJS),
      0,
      0,
    );
    final map = canvas.toDataURL();
    final box = web.document.createElement('div') as web.HTMLElement;
    box.style
      ..position = 'absolute'
      ..width = '0'
      ..height = '0'
      ..overflow = 'hidden';
    box.innerHTML =
        '<svg width="0" height="0"><filter id="$_bulgeId" x="0" y="0" '
                'width="1" height="1" primitiveUnits="objectBoundingBox" '
                'color-interpolation-filters="sRGB">'
                '<feImage href="$map" x="0" y="0" width="1" height="1" '
                'preserveAspectRatio="none" result="map"/>'
                '<feDisplacementMap in="SourceGraphic" in2="map" '
                'scale="$scale" xChannelSelector="R" yChannelSelector="G"/>'
                '</filter></svg>'
            .toJS;
    web.document.body?.append(box);
  }

  bool get muted => el.muted;
  set muted(bool m) => el.muted = m;

  void dispose() {
    onError = null;
    onEnded = null;
    _disposed = true;
    _source?.disconnect();
    _amplifier?.disconnect();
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
