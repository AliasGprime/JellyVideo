import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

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
  bool get waiting => _player.state.buffering;

  double get volume => _volume;
  set volume(double v) {
    _volume = v.clamp(0, 1);
    if (!_muted) _player.setVolume(_volume * 100);
  }

  bool get muted => _muted;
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
