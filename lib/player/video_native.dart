import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'black.dart';
import 'loudness.dart';
import 'video_effects.dart';

/// Lecteur de l'application Windows : mpv (media_kit). Il lit les fichiers
/// tels quels (MKV, HEVC, DTS, TrueHD…) et affiche lui-même les pistes
/// audio et les sous-titres du fichier, texte ou image : le serveur n'a
/// rien à convertir.
class VideoElement {
  final Player _player = Player(
    configuration: const PlayerConfiguration(
      title: 'JellyVideo',
      // Sous-titres dessinés par mpv (styles ASS, sous-titres image PGS).
      libass: true,
      bufferSize: 64 * 1024 * 1024,
    ),
  );
  late final VideoController _controller = VideoController(_player);
  final _subs = <StreamSubscription<Object?>>[];

  /// Erreur de lecture (message lisible) ; appelé une seule fois par source.
  void Function(String message)? onError;
  void Function()? onEnded;

  Future<void>? _opening;
  bool _errorSent = false;
  final _badParts = <DateTime>[];
  bool _muted = false;
  double _volume = 1;

  /// Pistes voulues (numéro mpv, 1 pour la première ; 0 : aucune).
  int? _wantAudio;
  int _wantSub = 0;

  /// 150 pour mpv : +10,5 dB (130 par défaut).
  static const _maxVolume = 150.0;

  VideoElement() {
    _mpv.setProperty('volume-max', '$_maxVolume').ignore();
    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) onEnded?.call();
      }),
    );
    _subs.add(_player.stream.error.listen(_onMpvError));
  }

  void _onMpvError(String e) {
    if (_errorSent || _opening == null) return;
    // Seule la vérification de l'image a échoué (voir [isBlack]) : la vidéo
    // joue normalement.
    if (isPictureCheckError(e)) {
      _pictureFailed();
      return;
    }
    // Un petit morceau abîmé (fréquent dans les vieux AVI) n'empêche pas
    // de lire la suite ; beaucoup d'affilée, oui.
    if (e.startsWith('Error decoding')) {
      final now = DateTime.now();
      _badParts
        ..removeWhere((t) => now.difference(t).inSeconds >= 5)
        ..add(now);
      if (_badParts.length < 20) return;
    } else if (!paused && position > Duration.zero) {
      // La vidéo jouait : si elle avance encore dans 3 secondes, l'erreur
      // était sans conséquence.
      final before = position;
      _doubt ??= Timer(const Duration(seconds: 3), () {
        _doubt = null;
        if (paused && !ended) return;
        if (position - before < const Duration(seconds: 1)) _sendError(e);
      });
      return;
    }
    _sendError(e);
  }

  Timer? _doubt;

  void _sendError(String e) {
    if (_errorSent) return;
    _errorSent = true;
    onError?.call('Lecture impossible : $e');
  }

  /// Avec certaines cartes graphiques (Linux), l'image décodée par la carte
  /// ne peut pas être relue. Retenu pour les vidéos suivantes.
  static bool _cardUnreadable = false;

  /// Depuis quand le processeur décode cette vidéo, pour relire l'image.
  DateTime? _softwareSince;
  bool _pictureUnreadable = false;

  void _pictureFailed() {
    _cardUnreadable = true;
    final since = _softwareSince;
    // Même avec le processeur (les dernières images de la carte sont alors
    // passées) : on renonce.
    if (since != null && DateTime.now().difference(since).inSeconds >= 3) {
      _pictureUnreadable = true;
    }
  }

  /// Le lecteur choisit lui-même les pistes audio et sous-titres du
  /// fichier (sans repasser par le serveur).
  bool get handlesTracks => true;

  Widget get view => Video(
    controller: _controller,
    controls: NoVideoControls,
    fill: const Color(0xFF000000),
    subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
  );

  NativePlayer get _mpv => _player.platform as NativePlayer;

  Future<void> _applyTracks() async {
    try {
      final a = _wantAudio;
      if (a != null) await _mpv.setProperty('aid', '$a');
      await _mpv.setProperty('sid', _wantSub > 0 ? '$_wantSub' : 'no');
    } catch (_) {}
  }

  void watchPicture() {}

  /// L'image affichée est toute noire (null : impossible à savoir).
  Future<bool?> isBlack() async {
    if (_pictureUnreadable) return null;
    try {
      if (_cardUnreadable && _softwareSince == null) {
        // Plus grand que la haute définition : trop lourd pour le processeur.
        if ((_player.state.height ?? 0) > 1088) {
          _pictureUnreadable = true;
          return null;
        }
        _softwareSince = DateTime.now();
        await _mpv.setProperty('hwdec', 'no');
        return null;
      }
      final px = await _player.screenshot(format: null);
      if (px == null || px.length < 4) return null;
      // Quelques milliers de points répartis dans l'image suffisent (pas
      // impair : ils ne tombent pas tous dans les mêmes colonnes).
      final total = px.length ~/ 4;
      final step = (total ~/ 3000) | 1;
      return isBlackPicture(total ~/ step, (p, c) => px[p * step * 4 + c]);
    } catch (_) {
      return null;
    }
  }

  /// Charge une source. [hls] : flux converti par le serveur.
  void load(String url, {required bool hls, Duration start = Duration.zero}) {
    _errorSent = false;
    _doubt?.cancel();
    _doubt = null;
    _badParts.clear();
    _opening = () async {
      await _player.open(
        Media(url, start: start > Duration.zero ? start : null),
        play: false,
      );
      await _applyTracks();
    }();
  }

  /// [nth] : rang de la piste audio dans le fichier (1 pour la première).
  Future<void> selectAudio(int nth) async {
    _wantAudio = nth;
    await _applyTracks();
  }

  /// [nth] : rang de la piste de sous-titres du fichier (0 : aucune).
  Future<void> selectSubtitle(int nth) async {
    _wantSub = nth;
    await _applyTracks();
  }

  Future<bool> play() async {
    try {
      await _opening;
      await _player.play();
      return true;
    } catch (_) {
      return false;
    }
  }

  void pause() => _player.pause();
  bool get paused => !_player.state.playing;
  bool get ended => _player.state.completed;

  Duration get position => _player.state.position;
  set position(Duration d) => _player.seek(d);

  Duration? get duration {
    final d = _player.state.duration;
    return d > Duration.zero ? d : null;
  }

  /// Fin de la partie déjà chargée.
  Duration get bufferedEnd {
    final b = _player.state.buffer;
    return b > position ? b : position;
  }

  /// En attente de données.
  /// Proportions de l'image (largeur / hauteur), une fois connues.
  double? get aspect {
    final w = _player.state.width, h = _player.state.height;
    return w != null && h != null && w > 0 && h > 0 ? w / h : null;
  }

  bool get waiting => _player.state.buffering;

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
  }

  String _filters = '';

  /// Baisse en direct les scènes fortes d'une vidéo de force [lufs], après
  /// l'avoir montée de [boost] dB sans jamais dépasser le maximum.
  /// [clean] : retire un éventuel décalage du son.
  void setRange(
    VolumeRange range,
    double lufs, {
    double boost = 0,
    bool clean = false,
  }) {
    final f = audioFilter(range, lufs, boost, clean: clean);
    if (f == _filters) return;
    _filters = f;
    _mpv.setProperty('af', f).ignore();
  }

  void _applyVolume() {
    // mpv élève son volume au cube : on prend la racine cubique.
    final v = _volume * 100 * pow(dbToFactor(_correction), 1 / 3);
    _player.setVolume(_muted ? 0 : min(v.toDouble(), _maxVolume));
  }

  bool get muted => _muted;

  /// Effet visuel. Les couleurs sont changées par le lecteur
  /// (ColorFiltered) ; pour le mode CRT, mpv bombe l'image avec un petit
  /// programme de carte graphique.
  Future<void> setEffect(VideoEffect e) async {
    try {
      final shader = e == VideoEffect.crt ? await _bulgeShader() : '';
      await _mpv.setProperty('glsl-shaders', shader);
    } catch (_) {}
  }

  static String? _bulgePath;

  static Future<String> _bulgeShader() async {
    final known = _bulgePath;
    if (known != null) return known;
    final f = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'jellyvideo-crt.glsl',
    );
    await f.writeAsString(_bulgeGlsl);
    return _bulgePath = f.path;
  }

  /// Chaque point va chercher l'image un peu plus loin du centre, d'autant
  /// plus qu'il est près des coins (même courbe que dans le navigateur).
  static const _bulgeGlsl =
      '''//!HOOK MAIN
//!BIND HOOKED
//!DESC JellyVideo CRT
vec4 hook() {
    vec2 c = HOOKED_pos * 2.0 - 1.0;
    c *= 1.0 + $crtCurve * dot(c, c);
    vec2 p = c * 0.5 + 0.5;
    if (p.x < 0.0 || p.x > 1.0 || p.y < 0.0 || p.y > 1.0)
        return vec4(0.0, 0.0, 0.0, 1.0);
    return HOOKED_tex(p);
}
''';

  set muted(bool m) {
    _muted = m;
    _applyVolume();
  }

  void dispose() {
    onError = null;
    onEnded = null;
    _doubt?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
  }
}

// Plein écran de la fenêtre (les commandes restent visibles).
bool _fullscreen = false;
bool get isFullscreen => _fullscreen;

Future<void> toggleFullscreen() async {
  _fullscreen = !_fullscreen;
  try {
    _fullscreen
        ? await defaultEnterNativeFullscreen()
        : await defaultExitNativeFullscreen();
  } catch (_) {}
}

Future<void> exitFullscreen() async {
  if (!_fullscreen) return;
  _fullscreen = false;
  try {
    await defaultExitNativeFullscreen();
  } catch (_) {}
}
