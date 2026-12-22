import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'black.dart';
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
  bool _muted = false;
  double _volume = 1;

  /// Pistes voulues (numéro mpv, 1 pour la première ; 0 : aucune).
  int? _wantAudio;
  int _wantSub = 0;

  VideoElement() {
    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) onEnded?.call();
      }),
    );
    _subs.add(
      _player.stream.error.listen((e) {
        if (_errorSent || _opening == null) return;
        _errorSent = true;
        onError?.call('Lecture impossible : $e');
      }),
    );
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
    try {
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
    if (!_muted) _player.setVolume(_volume * 100);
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
    _player.setVolume(m ? 0 : _volume * 100);
  }

  void dispose() {
    onError = null;
    onEnded = null;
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
