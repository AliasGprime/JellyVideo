import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/jellyfin_client.dart';
import '../models.dart';
import '../platform/platform.dart';
import '../state/session.dart';
import '../state/channel.dart';
import 'subtitles.dart';
import 'video.dart';
import 'loudness.dart';
import 'timeline_marks.dart';
import 'video_effects.dart';

/// Lecteur vidéo plein écran : reprise, sous-titres, pistes audio, qualité,
/// épisode suivant.
class PlayerScreen extends StatefulWidget {
  final VItem item;
  final Duration start;

  /// Lecture lancée par la chaîne : à la fin, un autre programme est
  /// choisi au hasard et démarre tout seul.
  final bool channel;

  /// Mode Télé, pause publicitaire : ce qui passe après cette pub (les
  /// autres pubs, puis le programme). Vide : ce n'est pas une pub.
  final List<VItem> then;

  /// Suite d'une autre vidéo : si l'on vient de bouger la souris, les
  /// commandes restent visibles d'une vidéo à l'autre.
  final bool follows;
  const PlayerScreen({
    super.key,
    required this.item,
    this.start = Duration.zero,
    this.channel = false,
    this.then = const [],
    this.follows = false,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

typedef _Loudness = ({double lufs, double peak});

class _PlayerScreenState extends State<PlayerScreen> {
  late final Session _session = context.read<Session>();
  late final JellyfinClient _client = _session.client!;
  final VideoElement _video = VideoElement();
  final _focus = FocusNode();

  VItem get _item => widget.item;

  PlaybackInfo? _info;
  String? _error;
  bool _loading = true;

  /// Choix de l'utilisateur pour cette lecture.
  late int? _maxBitrate = _session.maxBitrate;
  int? _audioIndex;

  /// -1 : aucun sous-titre.
  int _subtitleIndex = -1;
  List<Cue> _cues = const [];

  /// La lecture directe a échoué : on demande une conversion au serveur.
  bool _forceTranscode = false;

  // État lu sur l'élément <video> (rafraîchi 4 fois par seconde).
  Timer? _tick;
  Duration _pos = Duration.zero;
  Duration _buffered = Duration.zero;
  bool _paused = true;
  bool _waiting = true;
  bool _fullscreen = false;

  /// Position pendant que l'on fait glisser la barre de temps.
  double? _dragMs;

  /// Commandes visibles : seulement quand la souris bouge (ou qu'on touche
  /// l'écran), puis 3 secondes.
  late bool _controls = widget.follows && _justUsed;
  Timer? _hideTimer;

  /// Dernière fois que l'on s'est servi des commandes et dernier endroit de
  /// la souris, gardés d'une vidéo à l'autre.
  static DateTime _lastUse = DateTime(0);
  static Offset? _mouse;
  static bool get _justUsed =>
      DateTime.now().difference(_lastUse) < const Duration(seconds: 3);

  /// Entre deux vidéos, le rond de chargement n'apparaît que si l'attente
  /// dure.
  late bool _showWait = !widget.follows || _controls;
  Timer? _waitTimer;

  Timer? _reportTimer;
  bool _reportedStart = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _video.onEnded = _onEnded;
    _video.onError = _onVideoError;
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => _poll());
    _reportTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _reportProgress(),
    );
    if (_midAds) {
      _video.watchPicture();
      _loadBlacks();
      _blackTimer = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _watchBlack(),
      );
    }
    _video.setEffect(_effect);
    _video.volume = _session.playerVolume;
    _video.muted = _session.playerMuted;
    if (_measures) {
      _video.watchPicture();
      _evenVolume();
      // Pendant une pub : la suivante, puis le programme.
      _measureAhead(widget.then);
    }
    _startMeasured();
    if (!widget.follows) _mouse = null;
    _showControls();
    _waitTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _showWait = true);
    });
    _loadNeighbours();
    _loadOutros();
  }

  /// Corrections du son déjà connues (dB), par vidéo.
  static final _measured = <String, Future<_Loudness>>{};

  /// Un des deux paramètres de volume est activé.
  bool get _measures =>
      _session.evenVolume || _session.volumeRange != VolumeRange.off;

  Future<_Loudness> _loudnessOf(VItem item) => _measured[item.id] ??= () async {
    try {
      final site = isNativeApp ? _session.updateSite : '${Uri.base}';
      return _known[item.id] = await _client.loudness(site, item.id);
    } catch (_) {
      // Mesure impossible : on réessaiera la prochaine fois.
      _measured.remove(item.id);
      rethrow;
    }
  }();
  static final _known = <String, _Loudness>{};

  Timer? _fade;

  /// Correction du son (dB) pour « Égaliser le volume ».
  double _correction(_Loudness l) {
    if (!_session.evenVolume) return 0;
    final c = volumeCorrection(l.lufs, l.peak);
    // Une pub trop faible est montée par [_setRange].
    return _isAd ? min(c, 0) : c;
  }

  void _setRange(_Loudness l) => _video.setRange(
    _session.volumeRange,
    l.lufs,
    boost: _isAd && _session.evenVolume ? adBoost(l.lufs) : 0,
    clean: _isAd,
  );

  /// Paramètres « Égaliser le volume » et « Réduire les écarts de volume ».
  Future<void> _evenVolume() async {
    final known = _known[_item.id];
    final first = known ?? (lufs: _isAd ? usualAdLufs : usualLufs, peak: 0.0);
    var now = _correction(first);
    _setRange(first);
    _video.correction = now;
    if (known != null) return;
    final double wanted;
    try {
      final l = await _loudnessOf(_item);
      if (!mounted) return;
      _setRange(l);
      wanted = _correction(l);
    } catch (_) {
      return;
    }
    // Doucement (2 secondes) : la vidéo joue peut-être déjà.
    final step = (wanted - now) / 20;
    var left = 20;
    _fade = Timer.periodic(const Duration(milliseconds: 100), (t) {
      now = --left == 0 ? wanted : now + step;
      _video.correction = now;
      if (left == 0) t.cancel();
    });
  }

  /// Démarre la vidéo. Une pub choisie à la dernière seconde attend un
  /// instant sa mesure, pour commencer au bon volume.
  Future<void> _startMeasured() async {
    if (_isAd && _measures && !_known.containsKey(_item.id)) {
      try {
        await _loudnessOf(_item).timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (!mounted) return;
    }
    await _start(widget.start, initial: true);
  }

  /// Mesure d'avance les vidéos qui vont suivre.
  void _measureAhead(Iterable<VItem> items) {
    if (!_measures) return;
    for (final i in items) {
      _loudnessOf(i).ignore();
    }
  }

  /// Génériques de fin repérés par le serveur (vide : aucun).
  List<(Duration, Duration)> _outros = const [];

  Future<void> _loadOutros() async {
    if (_isAd || !(widget.channel || _item.isEpisode)) return;
    try {
      final outros = await _client.outros(_item.id);
      if (mounted) setState(() => _outros = outros);
    } catch (_) {
      // Serveur sans détection : la fenêtre s'affiche 30 s avant la fin.
    }
  }

  /// Début du générique, seulement s'il va jusqu'à la fin de la vidéo :
  /// une scène placée après un générique n'est jamais sautée.
  Duration? get _creditsStart {
    final d = _duration;
    for (final (start, end) in _outros) {
      if (start > d * 0.5 &&
          start < d &&
          end >= d - const Duration(seconds: 30)) {
        return start;
      }
    }
    return null;
  }

  /// Le générique joue et il y a une suite à proposer.
  bool get _inCredits {
    final start = _creditsStart;
    return start != null &&
        _pos >= start &&
        (widget.channel || _nextEpisode != null);
  }

  static const _creditsDelay = Duration(seconds: 10);

  /// Position où le compte à rebours a commencé (null : pas en cours).
  Duration? _countdownFrom;

  /// Temps restant avant de passer tout seul à la suite. Suit la lecture :
  /// il s'arrête pendant une pause.
  Duration? get _countdown {
    final from = _countdownFrom;
    return from == null ? null : _creditsDelay - (_pos - from);
  }

  void _checkCredits() {
    if (!_session.autoSkipCredits ||
        !_showSkipEnd ||
        !_inCredits ||
        _dragMs != null ||
        _jumping ||
        _skipping) {
      _countdownFrom = null;
      return;
    }
    _countdownFrom ??= _pos;
    if (_countdown! <= Duration.zero) _onEnded();
  }

  /// Épisodes précédent et suivant de la série (en Mode Télé : le suivant
  /// seulement).
  VItem? _prevEpisode;
  VItem? _nextEpisode;
  bool _jumping = false;

  bool get _episodeButtons => !widget.channel && _item.isEpisode;

  Future<void> _loadNeighbours() async {
    if (!_item.isEpisode || _isAd) return;
    try {
      if (widget.channel) {
        final next = await Channel(_session).episodeAfter(_item);
        if (mounted) setState(() => _nextEpisode = next);
        if (next != null) _measureAhead([next]);
        return;
      }
      final (prev, next) = await _client.neighbourEpisodes(_item);
      if (!mounted) return;
      setState(() {
        _prevEpisode = prev;
        _nextEpisode = next;
      });
      if (next != null) _measureAhead([next]);
    } catch (_) {}
  }

  /// Saute à un autre épisode : celui-ci garde sa position.
  void _jumpTo(VItem? episode) {
    if (episode == null || _jumping || _finished) return;
    _jumping = true;
    _replaceWith(episode);
  }

  void _previousEpisode() => _jumpTo(_prevEpisode);
  void _followingEpisode() =>
      widget.channel ? _continueSeries() : _jumpTo(_nextEpisode);

  /// Mode Télé (« à suivre… ») : enchaîne avec l'épisode suivant de la même
  /// série au lieu d'un programme au hasard. Celui-ci compte comme terminé.
  Future<void> _continueSeries() async {
    final next = _nextEpisode;
    if (next == null || _jumping || _finished || _skipping) return;
    _jumping = true;
    // Sa position ne doit plus être enregistrée.
    _finished = true;
    _forgetBreaks();
    _video.pause();
    await Channel(_session).continueSeries(_item, next);
    if (mounted) _replaceWith(next);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _blackTimer?.cancel();
    _fade?.cancel();
    _hideTimer?.cancel();
    _waitTimer?.cancel();
    _reportTimer?.cancel();
    final info = _info;
    if (info != null && !_finished) {
      if (_isAd) {
        // Une pub ne garde pas sa position.
      } else if (widget.channel) {
        _saveChannelPosition();
      } else {
        _client.reportStopped(_item.id, info, _video.position);
      }
    }
    if (info != null && !info.directPlay) {
      _client.stopEncoding(info.playSessionId);
    }
    _video.dispose();
    _focus.dispose();
    // Vers l'épisode (ou le programme) suivant : on reste en plein écran.
    if (!_keepFullscreen) exitFullscreen();
    super.dispose();
  }

  Duration get _duration =>
      _info?.runTime ?? _item.runTime ?? _video.duration ?? Duration.zero;

  /// Demande au serveur comment lire la vidéo, puis la charge à [at].
  Future<void> _start(Duration at, {bool initial = false}) async {
    final old = _info;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subsOff = initial && _session.subtitleMode == 'off';
      final sub = initial ? (subsOff ? -1 : null) : _subtitleIndex;
      final info = await _client.playbackInfo(
        _item.id,
        maxBitrate: _maxBitrate,
        audioIndex: _audioIndex,
        subtitleIndex: sub,
        // Le navigateur ne sait pas changer de piste audio dans un fichier :
        // une autre piste que celle par défaut passe par le serveur.
        allowDirectPlay:
            !_forceTranscode && (_video.handlesTracks || !_audioChanged(old)),
      );
      if (!mounted) return;
      if (old != null && !old.directPlay) {
        _client.stopEncoding(old.playSessionId);
      }
      _info = info;
      _audioIndex ??= info.defaultAudioIndex;
      if (initial) {
        _subtitleIndex = subsOff ? -1 : (info.defaultSubtitleIndex ?? -1);
        // Langues choisies pour cette série (ou ce film) : appliquées à
        // chaque épisode. Hors application Windows en lecture directe, le
        // serveur doit préparer la vidéo avec ces pistes.
        if (_applySavedTracks(info) &&
            !(_video.handlesTracks && info.directPlay)) {
          return await _start(at);
        }
        // Sans piste demandée, le serveur peut annoncer une piste audio
        // « par défaut » mais en convertir une autre : on redemande alors
        // la bonne piste, pour entendre celle qui est cochée.
        final sent = _sentAudioIndex(info);
        final browserWrong =
            info.directPlay && !_video.handlesTracks && _audioChanged(info);
        if (browserWrong ||
            (sent != null && _audioIndex != null && sent != _audioIndex)) {
          return await _start(at);
        }
      }
      final url = _client.videoUrl(_item.id, info);
      _video.load(url, hls: !info.directPlay, start: at);
      if (_tracksInPlayer) _applyTracksToPlayer();
      _pos = at;
      final ok = await _video.play();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _paused = !ok;
      });
      _loadSubtitles();
      _reportedStart = false;
      _reportStart();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  /// Piste audio que le serveur convertit vraiment (null : lecture
  /// directe ou inconnue).
  static int? _sentAudioIndex(PlaybackInfo info) {
    final url = info.transcodingUrl;
    if (info.directPlay || url == null) return null;
    final m = RegExp(r'[?&]AudioStreamIndex=(\d+)').firstMatch(url);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Clé des langues gardées : la série pour un épisode, sinon la vidéo.
  String get _tracksKey => _item.seriesId ?? _item.id;

  /// Choisit les pistes selon les langues gardées pour cette série. Vrai
  /// si quelque chose a changé.
  bool _applySavedTracks(PlaybackInfo info) {
    final pref = _session.trackPref(_tracksKey);
    if (pref == null) return false;
    final before = (_audioIndex, _subtitleIndex);
    bool same(MediaStream st, String? lang, String? title) => lang != null
        ? st.language == lang
        : title != null && st.displayTitle == title;
    List<MediaStream> of(String type) => [
      for (final st in info.streams)
        if (st.type == type) st,
    ];
    final a = pref['a'] as String?, at = pref['at'] as String?;
    if (a != null || at != null) {
      final m = of('Audio').where((st) => same(st, a, at)).toList();
      if (m.isNotEmpty) {
        _audioIndex =
            (m.where((st) => st.isDefault).firstOrNull ?? m.first).index;
      }
    }
    if (pref['s'] == 'off') {
      _subtitleIndex = -1;
    } else {
      final sl = pref['s'] as String?, stt = pref['st'] as String?;
      final forced = pref['sf'] == true;
      if (sl != null || stt != null) {
        final m = of('Subtitle').where((st) => same(st, sl, stt)).toList();
        final pick =
            m.where((st) => st.isForced == forced).firstOrNull ?? m.firstOrNull;
        if (pick != null) _subtitleIndex = pick.index;
      }
    }
    return before != (_audioIndex, _subtitleIndex);
  }

  /// Garde la langue choisie pour toute la série.
  void _saveTracks() {
    final a = _audioIndex == null ? null : _streamAt(_audioIndex!);
    final sub = _subtitleIndex >= 0 ? _streamAt(_subtitleIndex) : null;
    _session.setTrackPref(_tracksKey, {
      if (a != null) ...{'a': a.language, 'at': a.displayTitle},
      if (_subtitleIndex < 0)
        's': 'off'
      else if (sub != null) ...{
        's': sub.language,
        'st': sub.displayTitle,
        'sf': sub.isForced,
      },
    });
  }

  /// Application Windows en lecture directe : les pistes du fichier sont
  /// choisies dans le lecteur, sans repasser par le serveur.
  bool get _tracksInPlayer =>
      _video.handlesTracks && (_info?.directPlay ?? false);

  /// Rang (1 pour la première) d'une piste parmi celles du fichier.
  int _nth(String type, int index) {
    var n = 0;
    for (final s in _info?.streams ?? const <MediaStream>[]) {
      if (s.type != type || s.isExternal) continue;
      n++;
      if (s.index == index) return n;
    }
    return 0;
  }

  void _applyTracksToPlayer() {
    final a = _audioIndex;
    if (a != null && _nth('Audio', a) > 0) _video.selectAudio(_nth('Audio', a));
    final s = _subtitleIndex >= 0 ? _streamAt(_subtitleIndex) : null;
    _video.selectSubtitle(
      s != null && !s.isExternal ? _nth('Subtitle', s.index) : 0,
    );
  }

  /// Vrai si la piste voulue n'est pas celle que le navigateur jouerait
  /// lui-même : la première piste audio du fichier marquée « par défaut »
  /// (le navigateur ne sait pas en changer).
  bool _audioChanged(PlaybackInfo? info) {
    final a = _audioIndex;
    final i = info ?? _info;
    if (a == null || i == null) return false;
    final audio = [
      for (final st in i.streams)
        if (st.type == 'Audio' && !st.isExternal) st,
    ];
    if (audio.isEmpty) return false;
    final played = audio.where((st) => st.isDefault).firstOrNull ?? audio.first;
    return a != played.index;
  }

  MediaStream? _streamAt(int index) {
    for (final s in _info?.streams ?? const <MediaStream>[]) {
      if (s.index == index) return s;
    }
    return null;
  }

  /// Sous-titres texte : téléchargés et affichés par l'application.
  /// Sous-titres image : déjà incrustés dans la vidéo par le serveur.
  Future<void> _loadSubtitles() async {
    final idx = _subtitleIndex;
    final info = _info;
    setState(() {
      _cues = _cueCache[idx] ?? const [];
      _subsLoading = false;
    });
    if (idx < 0 || info == null || _cueCache.containsKey(idx)) return;
    final s = _streamAt(idx);
    if (s == null || s.deliveryMethod == 'Encode') return;
    // Sous-titres du fichier affichés par le lecteur (application Windows).
    if (_tracksInPlayer && !s.isExternal) return;
    // La première fois, Jellyfin extrait les sous-titres du fichier (MKV) :
    // cela peut prendre une minute ou plus.
    setState(() => _subsLoading = true);
    try {
      final text = await _client.subtitleText(s, _item.id, info.mediaSourceId);
      final cues = parseVtt(text);
      _cueCache[idx] = cues;
      if (!mounted || _subtitleIndex != idx) return;
      setState(() {
        _cues = cues;
        _subsLoading = false;
      });
    } catch (e) {
      if (!mounted || _subtitleIndex != idx) return;
      setState(() => _subsLoading = false);
      _toast('Sous-titres indisponibles : $e');
    }
  }

  /// Sous-titres déjà téléchargés pour cette vidéo (par index de piste).
  final _cueCache = <int, List<Cue>>{};
  bool _subsLoading = false;

  void _onVideoError(String message) {
    if (!mounted) return;
    final info = _info;
    // Lecture directe refusée par le navigateur : nouvel essai converti.
    if (info != null && info.directPlay && !_forceTranscode) {
      _forceTranscode = true;
      _start(_pos);
      return;
    }
    setState(() => _error = message);
  }

  void _poll() {
    if (!mounted || _info == null) return;
    final pos = _video.position;
    final paused = _video.paused;
    final waiting = _video.waiting;
    final fs = isFullscreen;
    final buffered = _video.bufferedEnd;
    _checkStuckAtEnd(pos, paused);
    _maybePrepareNext(pos);
    if (pos != _pos ||
        paused != _paused ||
        waiting != _waiting ||
        fs != _fullscreen ||
        buffered != _buffered) {
      final pauseChanged = paused != _paused;
      setState(() {
        _pos = pos;
        _paused = paused;
        _waiting = waiting;
        _fullscreen = fs;
        _buffered = buffered;
      });
      if (pauseChanged) _reportProgress();
    }
    _checkCredits();
  }

  /// Certaines vidéos converties s'arrêtent une fraction de seconde avant
  /// la fin sans jamais dire « terminé » : bloquée à la toute fin pendant
  /// 1 seconde, la vidéo est considérée comme finie.
  DateTime? _stuckSince;
  void _checkStuckAtEnd(Duration pos, bool paused) {
    final d = _duration;
    final atEnd =
        !paused &&
        !_finished &&
        d > Duration.zero &&
        pos >= d - const Duration(seconds: 1) &&
        pos == _pos;
    if (!atEnd) {
      _stuckSince = null;
      return;
    }
    final since = _stuckSince ??= DateTime.now();
    if (DateTime.now().difference(since) >= const Duration(seconds: 1)) {
      _stuckSince = null;
      _onEnded();
    }
  }

  /// Chaîne : rien n'est signalé au serveur (le compte ne bouge pas), la
  /// position est gardée dans le navigateur.
  void _saveChannelPosition() {
    if (_isAd) return;
    final pos = _video.position;
    if (_loading || pos < const Duration(seconds: 1)) return;
    _session.setChannelPosition(_item.id, pos);
  }

  void _reportStart() {
    final info = _info;
    if (info == null || _reportedStart || widget.channel) return;
    _reportedStart = true;
    _client.reportPlaying(
      _item.id,
      info,
      _video.position,
      audioIndex: _audioIndex,
      subtitleIndex: _subtitleIndex,
    );
  }

  void _reportProgress() {
    final info = _info;
    if (info == null || _finished || _loading) return;
    if (widget.channel) return _saveChannelPosition();
    _client.reportProgress(
      _item.id,
      info,
      _video.position,
      paused: _video.paused,
      audioIndex: _audioIndex,
      subtitleIndex: _subtitleIndex,
    );
  }

  Future<void> _onEnded() async {
    final info = _info;
    if (info == null || _finished || _jumping) return;
    _finished = true;
    if (_isAd) {
      // Pub suivante, ou le programme une fois la pause finie.
      _replaceWith(widget.then.first, then: widget.then.sublist(1));
      return;
    }
    _forgetBreaks();
    if (widget.channel) {
      // Vu sur la chaîne seulement : le compte n'est pas marqué. Le
      // programme passera à l'épisode (ou au film) suivant.
      try {
        await Channel(_session).finished(_session.channelProgram, _item);
      } catch (_) {}
    } else {
      // Fin atteinte : Jellyfin marque la vidéo comme vue.
      await _client.reportStopped(_item.id, info, _duration);
    }
    if (!mounted) return;
    if (widget.channel) {
      // Chaîne : programme terminé, le suivant est choisi au hasard.
      await _session.setChannelCurrent(null);
      try {
        final next = await Channel(_session).pickNext();
        if (!mounted) return;
        if (next == null) return _close();
        // Comme à la télé : le programme suivant démarre tout de suite,
        // après une petite pause publicitaire si elle est cochée.
        final ads = await (_adsReady ?? _adBreak());
        if (!mounted) return;
        if (ads.isEmpty) return _replaceWith(next);
        _replaceWith(ads.first, then: [...ads.skip(1), next]);
      } catch (_) {
        if (mounted) _close();
      }
      return;
    }
    if (_item.isEpisode && _session.autoNext) {
      try {
        final next = await _client.nextEpisode(_item);
        if (!mounted || next == null) {
          if (mounted) _close();
          return;
        }
        // L'épisode suivant démarre tout de suite.
        _replaceWith(next);
      } catch (_) {
        if (mounted) _close();
      }
    } else {
      _close();
    }
  }

  /// Générique de fin, ou 30 dernières secondes si le serveur ne l'a pas
  /// repéré, d'un épisode (ou d'un programme en Mode Télé) : petite fenêtre pour passer tout de suite à la suite, sans
  /// attendre la fin du générique.
  bool _skipEndClosed = false;
  bool get _showSkipEnd {
    if (_finished || _loading || _error != null || _skipEndClosed) {
      return false;
    }
    if (_isAd) return false;
    if (!widget.channel && !(_item.isEpisode && _session.autoNext)) {
      return false;
    }
    final d = _duration;
    if (d < const Duration(minutes: 2)) return false;
    final left = d - _pos;
    if (left <= Duration.zero) return false;
    return _inCredits || left <= const Duration(seconds: 30);
  }

  Widget _skipEndCard(BuildContext context) {
    final auto = _countdown;
    final left = auto != null
        ? (auto.inMilliseconds / 1000).ceil().clamp(0, 10)
        : (_duration - _pos).inSeconds;
    final theme = Theme.of(context);
    return Positioned(
      right: 24,
      bottom: 110,
      child: Card(
        color: Colors.black.withValues(alpha: 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    auto != null
                        ? 'La suite démarre dans $left s'
                        : widget.channel
                        ? 'Passer au programme suivant ?'
                        : "Passer à l'épisode suivant ?",
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: auto != null
                        ? 'Rester sur le générique'
                        : 'Fermer',
                    iconSize: 18,
                    color: Colors.white70,
                    onPressed: () => setState(() => _skipEndClosed = true),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton.icon(
                  // Comme si la vidéo était finie : vue, puis la suite.
                  onPressed: () => _onEnded(),
                  icon: const Icon(Icons.skip_next),
                  label: Text(
                    '${widget.channel ? 'Programme' : 'Épisode'} suivant'
                    '${auto != null ? '' : ' ($left s)'}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Remplacé par la vidéo suivante : le plein écran est gardé.
  bool _keepFullscreen = false;

  void _replaceWith(VItem n, {List<VItem> then = const []}) {
    _keepFullscreen = true;
    Navigator.of(context).pushReplacement(
      // Sans animation : la vidéo suivante prend la place tout de suite.
      PageRouteBuilder<void>(
        fullscreenDialog: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => PlayerScreen(
          item: n,
          // La chaîne reprend chaque programme là où il en était (une pub
          // part toujours du début).
          start: widget.channel && then.isEmpty
              ? Channel.startOf(_session, n)
              : Duration.zero,
          channel: widget.channel,
          then: then,
          follows: true,
        ),
      ),
    );
  }

  /// Mode Télé : la suite est préparée pendant les dernières secondes
  /// (liste des programmes et pubs demandées au serveur à l'avance), pour
  /// que le programme suivant démarre sans attendre.
  bool _preparing = false;
  Future<List<VItem>>? _adsReady;

  void _maybePrepareNext(Duration pos) {
    if (!widget.channel || _isAd || _preparing || _finished) return;
    final d = _duration;
    final end = _creditsStart ?? d;
    if (d <= Duration.zero || end - pos > const Duration(seconds: 45)) return;
    _preparing = true;
    _adsReady = _adBreak();
    Channel(_session).programs().catchError((_) => <ChannelProgram>[]);
  }

  /// Cette vidéo est une pub de la pause publicitaire.
  bool get _isAd => widget.then.isNotEmpty;

  static final _rand = Random();

  /// 2 ou 3 pubs au hasard, si « Publicités » est coché en Mode Télé.
  Future<List<VItem>> _adBreak() async {
    if (!_session.channelAds) return const [];
    try {
      final ads = await _client.randomAds(2 + _rand.nextInt(2));
      _measureAhead(ads);
      return ads;
    } catch (_) {
      return const [];
    }
  }

  /// Mode Télé : pauses publicitaires au milieu de cet épisode, là où
  /// l'image passe au noir comme pour les vraies coupures.
  late final bool _midAds =
      widget.channel &&
      !_isAd &&
      _item.isEpisode &&
      _session.channelAds &&
      _session.channelMidAds;

  /// Pauses déjà faites, par épisode : le lecteur est recréé après chaque
  /// pause.
  static final _breaksDone = <String, int>{};

  /// Écrans noirs trouvés d'avance par le site, par épisode (le lecteur est
  /// recréé après chaque pause).
  static final _blacksFound = <String, List<Duration>>{};

  /// Épisodes bien analysés : inutile de surveiller leur image en plus.
  static final _blacksSure = <String>{};

  /// Pauses déjà passées, parmi les pauses prévues.
  static final _marksDone = <String, Set<Duration>>{};

  Future<void> _loadBlacks() async {
    if (_blacksFound.containsKey(_item.id)) return;
    try {
      final site = isNativeApp ? _session.updateSite : '${Uri.base}';
      final found = await _client.blackMoments(site, _item.id);
      _blacksFound[_item.id] = found.times;
      if (found.sure) _blacksSure.add(_item.id);
      if (mounted) setState(() {});
    } catch (_) {
      // Pas d'analyse sur ce site : le lecteur surveille l'image lui-même.
    }
  }

  static int _maxBreaks(Duration d) => d < const Duration(minutes: 35) ? 2 : 3;

  /// Pauses prévues dans l'épisode : elles sont montrées sur la barre de
  /// temps. Vide : analyse pas (encore) faite ou aucun écran noir.
  List<Duration> get _plannedBreaks {
    final d = _duration;
    if (!_midAds || d < const Duration(minutes: 15)) return const [];
    final end = (_creditsStart ?? d) - d * 0.12;
    final out = <Duration>[];
    for (final t in _blacksFound[_item.id] ?? const <Duration>[]) {
      if (out.length >= _maxBreaks(d) || t > end) break;
      if (t - (out.lastOrNull ?? Duration.zero) >= d * 0.2) out.add(t);
    }
    return out;
  }

  /// La lecture vient de passer sur une pause prévue. Sauter par-dessus
  /// (barre de temps) ne la déclenche pas.
  Duration? _lastWatched;
  bool _crossedMark(List<Duration> marks, Duration pos) {
    final last = _lastWatched;
    _lastWatched = pos;
    if (last == null || pos <= last) return false;
    if (pos - last > const Duration(seconds: 2)) return false;
    final done = _marksDone[_item.id] ??= {};
    for (final m in marks) {
      if (last < m && m <= pos && done.add(m)) {
        // Reprise juste avant la pause : ne pas la refaire tout de suite.
        return m - _partStart > const Duration(seconds: 30);
      }
    }
    return false;
  }

  Timer? _blackTimer;
  bool _probing = false;

  /// Depuis quand l'image est noire (position dans la vidéo).
  Duration? _blackSince;

  /// Départ de cette partie (début ou reprise) : la prochaine pause attend
  /// un bon moment après.
  late final Duration _partStart = widget.start;

  /// Après un saut dans la barre de temps, pas de pause avant ce moment.
  Duration _noBreakBefore = Duration.zero;
  Future<List<VItem>>? _midAdsReady;

  /// Une pause peut commencer à [pos].
  bool _breakAllowed(Duration pos) {
    final d = _duration;
    if (d < const Duration(minutes: 15)) return false;
    if ((_breaksDone[_item.id] ?? 0) >= _maxBreaks(d)) return false;
    // Pas trop près de la fin : une pause suit déjà l'épisode.
    final end = _creditsStart ?? d;
    if (pos > end - d * 0.12) return false;
    return pos >= d * 0.2 &&
        pos - _partStart >= d * 0.2 &&
        pos >= _noBreakBefore;
  }

  Future<void> _watchBlack() async {
    if (_probing || _loading || _finished || _jumping || _skipping) return;
    final pos = _video.position;
    if (_video.paused || _video.waiting || _dragMs != null) {
      _blackSince = null;
      return;
    }
    final marks = _plannedBreaks;
    if (marks.isNotEmpty) {
      // Pauses connues d'avance : plus besoin de surveiller l'image.
      if (marks.any((m) => m > pos && m - pos < const Duration(minutes: 1))) {
        _midAdsReady ??= _adBreak();
      }
      if (_crossedMark(marks, pos)) await _startBreak();
      return;
    }
    if (_blacksSure.contains(_item.id) || !_breakAllowed(pos)) return;
    // Pubs demandées d'avance : la pause commence sans attendre.
    _midAdsReady ??= _adBreak();
    _probing = true;
    final black = await _video.isBlack();
    _probing = false;
    if (!mounted) return;
    if (black != true) {
      _blackSince = null;
      return;
    }
    final since = _blackSince ??= pos;
    if (pos - since >= const Duration(milliseconds: 600)) {
      _blackSince = null;
      await _startBreak();
    }
  }

  /// Lance la pause ; l'épisode reprendra ensuite au même endroit.
  Future<void> _startBreak() async {
    _blackTimer?.cancel();
    _fade?.cancel();
    final ads = await (_midAdsReady ?? _adBreak());
    if (!mounted || _finished || _jumping || _skipping) return;
    // Aucune pub disponible : l'épisode continue sans être coupé.
    if (ads.isEmpty) return;
    _breaksDone[_item.id] = (_breaksDone[_item.id] ?? 0) + 1;
    _video.pause();
    await _session.setChannelPosition(_item.id, _video.position);
    if (!mounted) return;
    _finished = true;
    _replaceWith(ads.first, then: [...ads.skip(1), _item]);
  }

  /// Épisode fini : ses pauses reviendront à la prochaine diffusion.
  void _forgetBreaks() {
    _breaksDone.remove(_item.id);
    _marksDone.remove(_item.id);
  }

  /// Passe les pubs qui restent : le programme démarre tout de suite.
  void _skipAds() {
    if (_finished) return;
    _finished = true;
    _replaceWith(widget.then.last);
  }

  /// Chaîne : passe à un autre programme tout de suite. Celui-ci garde sa
  /// position (la chaîne le reprendra là où il en était).
  /// [exclude] : décoche aussi ce programme, qui ne repassera plus.
  bool _skipping = false;
  bool _excluding = false;
  Future<void> _skipProgram({bool exclude = false}) async {
    if (_skipping) return;
    setState(() {
      _skipping = true;
      _excluding = exclude;
    });
    _video.pause();
    try {
      final program = _session.channelProgram;
      if (exclude && program != null) {
        await _session.setChannelIncluded([program], false);
      }
      final next = await Channel(_session).pickNext();
      if (!mounted) return;
      if (next == null) {
        _toast("Rien d'autre à regarder en Mode Télé.");
        if (exclude) {
          await _session.setChannelCurrent(null);
          _close();
        } else {
          _video.play();
        }
      } else {
        _replaceWith(next);
      }
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _skipping = false);
    }
  }

  void _close() {
    exitFullscreen();
    Navigator.of(context).maybePop();
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  // ----------------------------------------------------------- Commandes

  /// Garde les commandes visibles encore 3 secondes ([sticky] : jusqu'au
  /// prochain appel). Cachées, elles ne reviennent que si la souris a bougé
  /// ou que l'écran est touché ([appear]).
  void _showControls({bool sticky = false, bool appear = false}) {
    if (!_controls && !appear) return;
    _lastUse = DateTime.now();
    _hideTimer?.cancel();
    if (!_controls) setState(() => _controls = true);
    if (sticky) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _dragMs == null) setState(() => _controls = false);
    });
  }

  void _togglePlay() {
    if (_info == null) return;
    if (_video.paused) {
      _video.play();
      _showControls();
    } else {
      _video.pause();
      _showControls();
    }
  }

  void _seekBy(Duration d) => _seekTo(_video.position + d);

  /// Sauts choisis dans les paramètres (10 s et 30 s au départ).
  void _seekBack() => _seekBy(Duration(seconds: -_session.seekBack));
  void _seekForward() => _seekBy(Duration(seconds: _session.seekForward));

  IconData get _backIcon => switch (_session.seekBack) {
    5 => Icons.replay_5,
    10 => Icons.replay_10,
    30 => Icons.replay_30,
    _ => Icons.replay,
  };

  IconData get _forwardIcon => switch (_session.seekForward) {
    5 => Icons.forward_5,
    10 => Icons.forward_10,
    30 => Icons.forward_30,
    _ => Icons.fast_forward,
  };

  void _seekTo(Duration t) {
    final max = _duration;
    var target = t < Duration.zero ? Duration.zero : t;
    if (max > Duration.zero && target > max) target = max;
    _video.position = target;
    _countdownFrom = null;
    _blackSince = null;
    _noBreakBefore = target + const Duration(seconds: 5);
    setState(() => _pos = target);
    _showControls();
  }

  void _setVolume(double v) {
    _video.volume = v;
    if (v > 0 && _video.muted) _video.muted = false;
    _saveVolume();
    setState(() {});
  }

  /// Effet visuel choisi (gardé d'une vidéo à l'autre).
  late VideoEffect _effect = VideoEffect.fromId(_session.videoEffect);

  void _pickEffect(VideoEffect e) {
    setState(() => _effect = e);
    _video.setEffect(e);
    _session.setVideoEffect(e.id);
  }

  /// La vidéo, avec le filtre de couleurs de l'effet (application Windows ;
  /// dans le navigateur, le filtre est posé sur la vidéo elle-même).
  Widget _effectView() {
    final m = isNativeApp ? _effect.colorMatrix : null;
    return _fitPicture(
      m == null
          ? _video.view
          : ColorFiltered(
              colorFilter: ColorFilter.matrix(m),
              child: _video.view,
            ),
    );
  }

  /// Mode CRT : l'effet ne couvre que l'image, pas les bandes noires
  /// autour (une série en 4:3 sur un écran large, par exemple).
  Widget _fitPicture(Widget child) {
    final a = _video.aspect;
    if (_effect != VideoEffect.crt || a == null) return child;
    return Center(
      child: AspectRatio(aspectRatio: a, child: child),
    );
  }

  void _toggleMute() {
    setState(() => _video.muted = !_video.muted);
    _saveVolume();
  }

  /// Volume gardé d'une vidéo à l'autre (et entre les visites).
  void _saveVolume() =>
      _session.setPlayerVolume(_video.volume.clamp(0.0, 1.0), _video.muted);

  /// Molette vers le haut : plus fort ; vers le bas : moins fort (5 %).
  void _onVolumeWheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    // Empêche la page de défiler en même temps.
    GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
      final dy = (ev as PointerScrollEvent).scrollDelta.dy;
      if (dy == 0) return;
      final base = _video.muted ? 0.0 : _video.volume;
      _setVolume(base + (dy < 0 ? 0.05 : -0.05));
      _showControls();
    });
  }

  Future<void> _pickAudio(int index) async {
    if (index == _audioIndex) return;
    _audioIndex = index;
    _saveTracks();
    if (_tracksInPlayer) {
      _applyTracksToPlayer();
      setState(() {});
      _reportProgress();
      return;
    }
    await _start(_video.position);
  }

  Future<void> _pickSubtitle(int index) async {
    if (index == _subtitleIndex) return;
    final old = _subtitleIndex >= 0 ? _streamAt(_subtitleIndex) : null;
    final s = index >= 0 ? _streamAt(index) : null;
    _subtitleIndex = index;
    _saveTracks();
    if (_tracksInPlayer) {
      _applyTracksToPlayer();
      setState(() {});
      await _loadSubtitles();
      _reportProgress();
      return;
    }
    // Les sous-titres image (et l'abandon de sous-titres incrustés)
    // demandent une nouvelle conversion au serveur.
    final burnNow = s != null && !s.isTextSubtitle;
    final burnedBefore = old != null && !old.isTextSubtitle;
    if (burnNow || burnedBefore) {
      await _start(_video.position);
    } else {
      setState(() {});
      await _loadSubtitles();
      _reportProgress();
    }
  }

  Future<void> _pickQuality(int? bps) async {
    if (bps == _maxBitrate) return;
    _maxBitrate = bps;
    await _start(_video.position);
  }

  /// Maj enfoncée (ou la lettre arrive déjà en majuscule).
  static bool _shifted(KeyEvent e, String upper) =>
      HardwareKeyboard.instance.isShiftPressed || e.character == upper;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK) {
      if (e is KeyDownEvent) _togglePlay();
    } else if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.keyJ) {
      _seekBack();
    } else if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.keyL) {
      _seekForward();
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _setVolume(_video.volume + 0.1);
      _showControls();
    } else if (k == LogicalKeyboardKey.arrowDown) {
      _setVolume(_video.volume - 0.1);
      _showControls();
    } else if (k == LogicalKeyboardKey.keyN && _shifted(e, 'N')) {
      if (e is KeyDownEvent) _followingEpisode();
    } else if (k == LogicalKeyboardKey.keyP && _shifted(e, 'P')) {
      if (e is KeyDownEvent) _previousEpisode();
    } else if (k == LogicalKeyboardKey.keyF) {
      if (e is KeyDownEvent) toggleFullscreen();
    } else if (k == LogicalKeyboardKey.keyM) {
      if (e is KeyDownEvent) _toggleMute();
    } else if (k == LogicalKeyboardKey.escape) {
      _fullscreen ? exitFullscreen() : _close();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // -------------------------------------------------------------- Affichage

  String get _title {
    if (_item.isEpisode) {
      return [
        _item.seriesName ?? '',
        _item.episodeCode,
      ].where((s) => s.isNotEmpty).join(' — ');
    }
    return _item.name;
  }

  String? get _subtitle => _isAd
      ? 'Publicité'
      : _item.isEpisode
      ? _item.name
      : null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: _controls || _error != null
              ? MouseCursor.defer
              : SystemMouseCursors.none,
          onHover: (e) {
            // Une nouvelle vidéo sous une souris immobile n'est pas un
            // mouvement.
            final before = _mouse;
            _mouse = e.position;
            if (before == null || before == e.position) return;
            _showControls(appear: true);
          },
          // Plein écran : la molette règle le volume partout sur l'image.
          child: Listener(
            onPointerSignal: (e) {
              if (_fullscreen) _onVolumeWheel(e);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                _effectView(),
                _fitPicture(
                  VideoEffectLayer(
                    // Nouvel effet : nouvelle animation (« PLAY ► » réaffiché).
                    key: ValueKey(_effect),
                    effect: _effect,
                    position: () => _pos,
                    paused: _paused,
                  ),
                ),
                // Capte les clics (la vidéo elle-même ne les reçoit pas).
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    _focus.requestFocus();
                    if (d.kind == PointerDeviceKind.mouse) {
                      _togglePlay();
                    } else if (_controls) {
                      setState(() => _controls = false);
                    } else {
                      _showControls(appear: true);
                    }
                  },
                  onDoubleTap: toggleFullscreen,
                ),
                _subtitleLayer(context),
                if (_subsLoading)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 130,
                    child: IgnorePointer(
                      child: Center(
                        child: Chip(
                          avatar: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          label: Text('Sous-titres en préparation…'),
                        ),
                      ),
                    ),
                  ),
                if ((_loading || _waiting) && _showWait && _error == null)
                  const Center(
                    child: IgnorePointer(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
                _controlsLayer(context),
                if (_showSkipEnd) _skipEndCard(context),
                if (_error != null) _errorLayer(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Heure à laquelle la vidéo finira si on la laisse jouer.
  String _endsAt(Duration remaining) {
    final t = DateTime.now().add(remaining);
    return 'Fin à ${t.hour}:${t.minute.toString().padLeft(2, '0')}';
  }

  Widget _subtitleLayer(BuildContext context) {
    final text = cuesAt(_cues, _pos);
    if (text.isEmpty) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    final fontSize =
        (size.height / 22).clamp(16.0, 44.0) * _session.subtitleScale;
    return IgnorePointer(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 200),
        padding: EdgeInsets.only(
          bottom: _controls ? 120 : size.height * 0.06,
          left: 32,
          right: 32,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              height: 1.25,
              shadows: const [
                Shadow(blurRadius: 4, color: Colors.black),
                Shadow(
                  offset: Offset(1.5, 1.5),
                  blurRadius: 2,
                  color: Colors.black,
                ),
                Shadow(
                  offset: Offset(-1, -1),
                  blurRadius: 2,
                  color: Colors.black,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _controlsLayer(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    final total = _duration;
    final totalMs = total.inMilliseconds.toDouble();
    final posMs = (_dragMs ?? _pos.inMilliseconds.toDouble()).clamp(
      0.0,
      totalMs > 0 ? totalMs : 1.0,
    );
    final remaining = total - Duration(milliseconds: posMs.round());
    const white = Colors.white;
    return IgnorePointer(
      ignoring: !_controls,
      child: AnimatedOpacity(
        opacity: _controls ? 1 : 0,
        duration: const Duration(milliseconds: 250),
        child: Column(
          children: [
            // Haut : retour et titre.
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 32),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Retour',
                        color: white,
                        onPressed: _close,
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: white,
                              ),
                            ),
                            if (_subtitle != null)
                              Text(
                                _subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: Colors.white70,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_isAd)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilledButton.tonalIcon(
                            onPressed: _skipAds,
                            icon: const Icon(Icons.skip_next),
                            label: const Text('Passer la pub'),
                          ),
                        ),
                      if (widget.channel && _nextEpisode != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: IconButton.filledTonal(
                            tooltip:
                                'Épisode suivant de cette série : '
                                '${_nextEpisode!.episodeCode} (Maj+N)',
                            onPressed: _skipping ? null : _continueSeries,
                            icon: const Icon(Icons.skip_next),
                          ),
                        ),
                      if (widget.channel && !_isAd)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilledButton.tonalIcon(
                            onPressed: _skipping ? null : _skipProgram,
                            icon: _skipping && !_excluding
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.shuffle),
                            label: Text(
                              _skipping && !_excluding
                                  ? 'Choix en cours…'
                                  : 'Autre programme',
                            ),
                          ),
                        ),
                      if (widget.channel && !_isAd)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Tooltip(
                            message:
                                'Décoche ce programme : il ne passera plus '
                                'en Mode Télé',
                            child: FilledButton.tonalIcon(
                              onPressed: _skipping
                                  ? null
                                  : () => _skipProgram(exclude: true),
                              icon: _skipping && _excluding
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.block),
                              label: Text(
                                _skipping && _excluding
                                    ? 'Exclusion…'
                                    : 'Exclure',
                              ),
                            ),
                          ),
                        ),
                      if (info != null)
                        Tooltip(
                          message: info.directPlay
                              ? 'Le fichier original est lu tel quel'
                              : 'Le serveur convertit la vidéo pour ce navigateur',
                          child: Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              info.directPlay
                                  ? 'Lecture directe'
                                  : 'Conversion',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // Milieu : grands boutons (écran tactile).
            Expanded(
              child: Center(
                child: _loading || _error != null
                    ? const SizedBox.shrink()
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_episodeButtons) ...[
                            _roundButton(
                              Icons.skip_previous,
                              'Épisode précédent',
                              _prevEpisode == null ? null : _previousEpisode,
                              40,
                            ),
                            const SizedBox(width: 32),
                          ],
                          _roundButton(
                            _backIcon,
                            'Reculer de ${_session.seekBack} s',
                            _seekBack,
                            48,
                          ),
                          const SizedBox(width: 32),
                          _roundButton(
                            _paused ? Icons.play_arrow : Icons.pause,
                            _paused ? 'Lecture' : 'Pause',
                            _togglePlay,
                            72,
                          ),
                          const SizedBox(width: 32),
                          _roundButton(
                            _forwardIcon,
                            'Avancer de ${_session.seekForward} s',
                            _seekForward,
                            48,
                          ),
                          if (_episodeButtons) ...[
                            const SizedBox(width: 32),
                            _roundButton(
                              Icons.skip_next,
                              'Épisode suivant',
                              _nextEpisode == null ? null : _followingEpisode,
                              40,
                            ),
                          ],
                        ],
                      ),
              ),
            ),
            // Bas : barre de temps et réglages.
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 32, 16, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            formatClock(Duration(milliseconds: posMs.round())),
                            style: const TextStyle(color: white),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 4,
                                secondaryActiveTrackColor: Colors.white38,
                                inactiveTrackColor: Colors.white24,
                                trackShape: MarkedTrackShape([
                                  if (totalMs > 0)
                                    for (final m in _plannedBreaks)
                                      m.inMilliseconds / totalMs,
                                ]),
                              ),
                              child: Slider(
                                value: posMs,
                                max: totalMs > 0 ? totalMs : 1,
                                secondaryTrackValue: _buffered.inMilliseconds
                                    .toDouble()
                                    .clamp(0, totalMs > 0 ? totalMs : 1),
                                label: formatClock(
                                  Duration(milliseconds: posMs.round()),
                                ),
                                onChangeStart: (v) {
                                  _hideTimer?.cancel();
                                  setState(() => _dragMs = v);
                                },
                                onChanged: (v) => setState(() => _dragMs = v),
                                onChangeEnd: (v) {
                                  setState(() => _dragMs = null);
                                  _seekTo(Duration(milliseconds: v.round()));
                                },
                              ),
                            ),
                          ),
                          Text(
                            '-${formatClock(remaining)}',
                            style: const TextStyle(color: white),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: _paused
                                ? 'Lecture (espace)'
                                : 'Pause (espace)',
                            color: white,
                            onPressed: _togglePlay,
                            icon: Icon(
                              _paused ? Icons.play_arrow : Icons.pause,
                            ),
                          ),
                          if (_episodeButtons)
                            IconButton(
                              tooltip: 'Épisode précédent (Maj+P)',
                              color: white,
                              disabledColor: Colors.white30,
                              onPressed: _prevEpisode == null
                                  ? null
                                  : _previousEpisode,
                              icon: const Icon(Icons.skip_previous),
                            ),
                          IconButton(
                            tooltip: 'Reculer de ${_session.seekBack} s (←)',
                            color: white,
                            onPressed: _seekBack,
                            icon: Icon(_backIcon),
                          ),
                          IconButton(
                            tooltip: 'Avancer de ${_session.seekForward} s (→)',
                            color: white,
                            onPressed: _seekForward,
                            icon: Icon(_forwardIcon),
                          ),
                          if (_episodeButtons)
                            IconButton(
                              tooltip: 'Épisode suivant (Maj+N)',
                              color: white,
                              disabledColor: Colors.white30,
                              onPressed: _nextEpisode == null
                                  ? null
                                  : _followingEpisode,
                              icon: const Icon(Icons.skip_next),
                            ),
                          IconButton(
                            tooltip: _video.muted
                                ? 'Activer le son (M)'
                                : 'Couper le son (M)',
                            color: white,
                            onPressed: () => _toggleMute(),
                            icon: Icon(
                              _video.muted || _video.volume == 0
                                  ? Icons.volume_off
                                  : Icons.volume_up,
                            ),
                          ),
                          if (MediaQuery.sizeOf(context).width >= 600)
                            // Molette de la souris sur la barre : volume.
                            Listener(
                              onPointerSignal: _onVolumeWheel,
                              child: SizedBox(
                                width: 120,
                                child: Slider(
                                  value: _video.muted ? 0 : _video.volume,
                                  label: '${(_video.volume * 100).round()} %',
                                  onChanged: _setVolume,
                                ),
                              ),
                            ),
                          if (total > Duration.zero &&
                              MediaQuery.sizeOf(context).width >= 480)
                            Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Text(
                                _endsAt(remaining),
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ),
                          const Spacer(),
                          if (info != null) ..._trackMenus(info),
                          IconButton(
                            tooltip: _fullscreen
                                ? 'Quitter le plein écran (F)'
                                : 'Plein écran (F)',
                            color: white,
                            onPressed: toggleFullscreen,
                            icon: Icon(
                              _fullscreen
                                  ? Icons.fullscreen_exit
                                  : Icons.fullscreen,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roundButton(
    IconData icon,
    String tip,
    VoidCallback? onTap,
    double size,
  ) => IconButton(
    tooltip: tip,
    iconSize: size,
    color: Colors.white,
    disabledColor: Colors.white30,
    style: IconButton.styleFrom(
      backgroundColor: Colors.black38,
      disabledBackgroundColor: Colors.black26,
    ),
    onPressed: onTap,
    icon: Icon(icon),
  );

  /// Menus Sous-titres, Audio et Qualité.
  List<Widget> _trackMenus(PlaybackInfo info) {
    Widget check(bool on) => SizedBox(
      width: 24,
      child: on ? const Icon(Icons.check, size: 18) : null,
    );
    PopupMenuItem<T> entry<T>(T value, String label, bool on, {String? sub}) =>
        PopupMenuItem<T>(
          value: value,
          child: Row(
            children: [
              check(on),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label),
                    if (sub != null)
                      Text(sub, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        );
    final subs = info.subtitles;
    final audio = info.audio;
    return [
      PopupMenuButton<VideoEffect>(
        tooltip: 'Effets visuels',
        icon: Icon(
          _effect == VideoEffect.none
              ? Icons.auto_awesome_outlined
              : Icons.auto_awesome,
          color: Colors.white,
        ),
        onOpened: () => _showControls(sticky: true),
        onCanceled: _showControls,
        onSelected: (e) {
          _showControls();
          _pickEffect(e);
        },
        itemBuilder: (_) => [
          for (final e in VideoEffect.values) entry(e, e.label, e == _effect),
        ],
      ),
      PopupMenuButton<int>(
        tooltip: 'Sous-titres',
        icon: Icon(
          _subtitleIndex >= 0 ? Icons.subtitles : Icons.subtitles_off,
          color: Colors.white,
        ),
        onOpened: () => _showControls(sticky: true),
        onCanceled: _showControls,
        onSelected: (i) {
          _showControls();
          _pickSubtitle(i);
        },
        itemBuilder: (_) => [
          entry(-1, 'Aucun', _subtitleIndex < 0),
          for (final s in subs)
            entry(
              s.index,
              s.label,
              s.index == _subtitleIndex,
              sub: s.isTextSubtitle || _video.handlesTracks
                  ? null
                  : 'Image : incrustés par le serveur',
            ),
        ],
      ),
      if (audio.length > 1)
        PopupMenuButton<int>(
          tooltip: 'Piste audio',
          icon: const Icon(Icons.audiotrack, color: Colors.white),
          onOpened: () => _showControls(sticky: true),
          onCanceled: _showControls,
          onSelected: (i) {
            _showControls();
            _pickAudio(i);
          },
          itemBuilder: (_) => [
            for (final a in audio)
              entry(a.index, a.label, a.index == _audioIndex),
          ],
        ),
      PopupMenuButton<int>(
        tooltip: 'Qualité',
        icon: const Icon(Icons.high_quality, color: Colors.white),
        onOpened: () => _showControls(sticky: true),
        onCanceled: _showControls,
        onSelected: (i) {
          _showControls();
          _pickQuality(i == 0 ? null : i);
        },
        itemBuilder: (_) => [
          for (final q in qualityChoices)
            entry(q ?? 0, qualityLabel(q), q == _maxBitrate),
        ],
      ),
    ];
  }

  Widget _errorLayer(BuildContext context) => ColoredBox(
    color: Colors.black87,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.white),
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(
                  onPressed: () {
                    _forceTranscode = true;
                    _start(_pos);
                  },
                  child: const Text('Réessayer'),
                ),
                OutlinedButton(onPressed: _close, child: const Text('Fermer')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
