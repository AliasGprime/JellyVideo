import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin_client.dart';
import '../player/loudness.dart';
import '../platform/platform.dart';

/// Débits proposés pour la qualité de lecture (bits/s). null : original
/// (le fichier est lu tel quel si le navigateur le permet).
const qualityChoices = <int?>[
  null,
  40000000,
  20000000,
  10000000,
  8000000,
  4000000,
  2000000,
  1000000,
];

String qualityLabel(int? bps) {
  if (bps == null) return 'Originale (maximum)';
  final m = bps / 1000000;
  return '${m == m.roundToDouble() ? m.round() : m} Mb/s';
}

/// Préréglage du Mode Télé.
typedef ChannelPreset = ({String id, String name});

/// Garde la connexion au serveur et les préférences, entre les visites.
class Session extends ChangeNotifier {
  static const _kServer = 'server';
  static const _kToken = 'token';
  static const _kUser = 'userId';
  static const _kUsername = 'username';
  static const _kDevice = 'deviceId';

  late SharedPreferences _prefs;
  late String deviceId;
  JellyfinClient? client;
  String serverUrl = '';
  String username = '';

  /// Adresse imposée par le fichier « serveur.txt » placé à côté de la page.
  /// Quand elle existe, l'écran de connexion ne la demande plus.
  String? fixedServerUrl;
  bool get serverLocked => fixedServerUrl != null;

  bool get isLoggedIn => client?.token != null;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    deviceId = _prefs.getString(_kDevice) ?? _newDeviceId();
    await _prefs.setString(_kDevice, deviceId);
    serverUrl = _prefs.getString(_kServer) ?? _guessServerUrl();
    username = _prefs.getString(_kUsername) ?? '';
    var token = _prefs.getString(_kToken);
    final userId = _prefs.getString(_kUser);

    fixedServerUrl = await readServerFile();
    final fixed = fixedServerUrl;
    if (fixed != null) {
      // L'adresse du fichier a changé : l'ancienne connexion ne vaut plus.
      if (JellyfinClient.normalizeUrl(serverUrl) != fixed) {
        token = null;
        await _prefs.remove(_kToken);
        await _prefs.remove(_kUser);
      }
      serverUrl = fixed;
    }

    if (token != null && userId != null) {
      client = JellyfinClient(
        baseUrl: serverUrl,
        deviceId: deviceId,
        token: token,
        userId: userId,
      );
    }
    await _splitProgress();
  }

  /// Jellyfin est souvent sur la même machine que le site : on propose la
  /// même adresse avec le port 8096. Rien n'est écrit en dur.
  static String _guessServerUrl() {
    final base = Uri.base;
    if (base.host.isEmpty) return '';
    return '${base.scheme}://${base.host}:8096';
  }

  /// Lit « serveur.txt » à côté de la page (ou de JellyVideo.exe). Les
  /// lignes vides et celles qui commencent par # sont ignorées ; la première
  /// autre ligne doit être une adresse http:// ou https://. Absent, vide ou
  /// invalide → null.
  static Future<String?> readServerFile() async {
    final text = await readServerFileText();
    return text == null ? null : parseServerFile(text);
  }

  static String? parseServerFile(String text) {
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (!RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(line)) {
        return null;
      }
      return JellyfinClient.normalizeUrl(line);
    }
    return null;
  }

  static String _newDeviceId() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> login(String server, String user, String password) async {
    final anon = JellyfinClient(
      baseUrl: fixedServerUrl ?? server,
      deviceId: deviceId,
    );
    final c = await anon.login(user, password);
    client = c;
    serverUrl = c.baseUrl;
    username = user;
    await _prefs.setString(_kServer, c.baseUrl);
    await _prefs.setString(_kUsername, user);
    await _prefs.setString(_kToken, c.token!);
    await _prefs.setString(_kUser, c.userId!);
    await _splitProgress();
    notifyListeners();
  }

  Future<void> logout() async {
    final c = client;
    client = null;
    await _prefs.remove(_kToken);
    await _prefs.remove(_kUser);
    notifyListeners();
    if (c != null) await c.logout();
  }

  // ------------------------------------------------- Préférences du compte

  String _k(String name) => '${client?.userId ?? '-'}.$name';

  /// Débit maximal de lecture (null : qualité originale).
  int? get maxBitrate {
    final v = _prefs.getInt(_k('quality'));
    return v == null || v <= 0 ? null : v;
  }

  Future<void> setMaxBitrate(int? bps) async {
    await _prefs.setInt(_k('quality'), bps ?? 0);
    notifyListeners();
  }

  /// Sous-titres au démarrage : « auto » (choix du serveur, selon les
  /// réglages de langue du compte Jellyfin) ou « off ».
  String get subtitleMode => _prefs.getString(_k('subs')) ?? 'auto';

  Future<void> setSubtitleMode(String mode) async {
    await _prefs.setString(_k('subs'), mode);
    notifyListeners();
  }

  /// Adresse du site JellyVideo d'où l'application Windows prend ses mises
  /// à jour. Par défaut : le même serveur que Jellyfin, dossier « video ».
  String get updateSite {
    final saved = _prefs.getString('updateSite');
    if (saved != null && saved.isNotEmpty) return saved;
    final u = Uri.tryParse(serverUrl);
    if (u == null || u.host.isEmpty) return '';
    final host = u.host.contains(':') ? '[${u.host}]' : u.host;
    return '${u.scheme}://$host/video/';
  }

  Future<void> setUpdateSite(String url) async {
    var v = url.trim();
    if (v.isNotEmpty && !v.contains('://')) v = 'http://$v';
    if (v.isNotEmpty && !v.endsWith('/')) v = '$v/';
    await _prefs.setString('updateSite', v);
    notifyListeners();
  }

  /// Langues audio et sous-titres choisies, par série (ou par film) :
  /// {a: langue audio, at: nom de la piste, s: langue des sous-titres ou
  /// « off », st: nom, sf: sous-titres forcés}.
  Map<String, dynamic>? trackPref(String key) {
    final raw = _prefs.getString(_k('tracks'));
    if (raw == null) return null;
    try {
      return ((jsonDecode(raw) as Map)[key] as Map?)?.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> setTrackPref(String key, Map<String, dynamic> pref) async {
    Map<String, dynamic> all;
    try {
      all = (jsonDecode(_prefs.getString(_k('tracks')) ?? '{}') as Map)
          .cast<String, dynamic>();
    } catch (_) {
      all = {};
    }
    all[key] = pref;
    await _prefs.setString(_k('tracks'), jsonEncode(all));
  }

  /// Volume du lecteur (0 à 1) et son coupé, gardés d'une vidéo à l'autre.
  double get playerVolume =>
      (_prefs.getDouble('playerVolume') ?? 1.0).clamp(0.0, 1.0);
  bool get playerMuted => _prefs.getBool('playerMuted') ?? false;

  /// Sauts du lecteur, en secondes (reculer et avancer).
  static const seekChoices = [5, 10, 15, 20, 30, 45, 60];
  int get seekBack => _prefs.getInt('seekBack') ?? 10;
  int get seekForward => _prefs.getInt('seekForward') ?? 30;

  Future<void> setSeek({int? back, int? forward}) async {
    if (back != null) await _prefs.setInt('seekBack', back);
    if (forward != null) await _prefs.setInt('seekForward', forward);
    notifyListeners();
  }

  Future<void> setPlayerVolume(double volume, bool muted) async {
    await _prefs.setDouble('playerVolume', volume);
    await _prefs.setBool('playerMuted', muted);
  }

  /// Effet visuel du lecteur (« none », « crt », « vhs »), gardé jusqu'à
  /// ce qu'on remette « Aucun ».
  String get videoEffect => _prefs.getString('videoEffect') ?? 'none';

  Future<void> setVideoEffect(String id) => _prefs.setString('videoEffect', id);

  /// Taille des sous-titres (1 = normale).
  double get subtitleScale => _prefs.getDouble(_k('subsScale')) ?? 1.0;

  Future<void> setSubtitleScale(double v) async {
    await _prefs.setDouble(_k('subsScale'), v);
    notifyListeners();
  }

  /// Lance automatiquement l'épisode suivant à la fin d'un épisode.
  bool get autoNext => _prefs.getBool(_k('autoNext')) ?? true;

  Future<void> setAutoNext(bool on) async {
    await _prefs.setBool(_k('autoNext'), on);
    notifyListeners();
  }

  /// Passe tout seul à la suite 10 secondes après le début du générique
  /// de fin.
  bool get autoSkipCredits => _prefs.getBool(_k('autoSkipCredits')) ?? true;

  Future<void> setAutoSkipCredits(bool on) async {
    await _prefs.setBool(_k('autoSkipCredits'), on);
    notifyListeners();
  }

  /// Même force de son pour toutes les vidéos.
  bool get evenVolume => _prefs.getBool(_k('evenVolume')) ?? false;

  Future<void> setEvenVolume(bool on) async {
    await _prefs.setBool(_k('evenVolume'), on);
    notifyListeners();
  }

  /// Scènes fortes baissées en direct.
  VolumeRange get volumeRange =>
      VolumeRange.of(_prefs.getString(_k('volumeRange')));

  Future<void> setVolumeRange(VolumeRange v) async {
    await _prefs.setString(_k('volumeRange'), v.name);
    notifyListeners();
  }

  // ------------------------------------------------------------- Chaîne

  /// Film ou épisode en cours sur la chaîne (repris au prochain lancement).
  String? get channelCurrent => _prefs.getString(_p('current'));

  /// Programme (série, collection ou film) en cours, pour ne pas le
  /// reprendre deux fois de suite.
  String? get channelProgram => _prefs.getString(_p('program'));

  Future<void> setChannelCurrent(String? itemId, {String? program}) async {
    if (itemId == null) {
      await _prefs.remove(_p('current'));
    } else {
      await _prefs.setString(_p('current'), itemId);
    }
    if (program != null) await _prefs.setString(_p('program'), program);
    notifyListeners();
  }

  // La chaîne ne touche pas au compte Jellyfin : ce qu'elle a montré et
  // où elle s'est arrêtée est gardé ici, dans le navigateur.

  /// Films et épisodes vus en entier sur la chaîne (versions avant 1.6,
  /// sert seulement à retrouver où en était chaque programme).
  Set<String> get channelSeen =>
      (_prefs.getStringList(_p('seen')) ?? const []).toSet();

  /// Position où la chaîne s'est arrêtée, par film ou épisode (secondes).
  Map<String, int> get _channelPos {
    final raw = _prefs.getString(_p('pos'));
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry(k as String, (v as num).toInt()),
      );
    } catch (_) {
      return {};
    }
  }

  Duration? channelPosition(String itemId) {
    final s = _channelPos[itemId];
    return s == null ? null : Duration(seconds: s);
  }

  Future<void> setChannelPosition(String itemId, Duration pos) async {
    final m = _channelPos..[itemId] = pos.inSeconds;
    await _prefs.setString(_p('pos'), jsonEncode(m));
  }

  /// Fin d'un film ou d'un épisode sur la chaîne : sa position est oubliée.
  Future<void> markChannelSeen(String itemId) async {
    final m = _channelPos..remove(itemId);
    await _prefs.setString(_p('pos'), jsonEncode(m));
  }

  /// Épisode ou film suivant de chaque programme (clé du programme → id).
  /// Absent : le programme commence au début.
  Map<String, String> get channelNext {
    final raw = _prefs.getString(_p('next'));
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry(k as String, v as String),
      );
    } catch (_) {
      return {};
    }
  }

  /// Programmes vus en entier sur la chaîne (« Vu »).
  Set<String> get channelDone =>
      (_prefs.getStringList(_p('done')) ?? const []).toSet();

  /// Le programme [key] reprendra à [itemId] (choix dans la liste, ou
  /// épisode suivant après la fin d'un épisode).
  Future<void> setChannelNext(String key, String itemId) async {
    final m = channelNext..[key] = itemId;
    await _prefs.setString(_p('next'), jsonEncode(m));
    await _prefs.setStringList(_p('done'), (channelDone..remove(key)).toList());
    await _forgetCurrentOf(key, keep: itemId);
    notifyListeners();
  }

  /// Marque le programme [key] comme vu en entier, ou le remet au
  /// programme depuis le début.
  Future<void> setChannelDone(String key, bool done) async {
    final m = channelNext..remove(key);
    await _prefs.setString(_p('next'), jsonEncode(m));
    final set = channelDone;
    done ? set.add(key) : set.remove(key);
    await _prefs.setStringList(_p('done'), set.toList());
    await _forgetCurrentOf(key);
    notifyListeners();
  }

  /// Le programme en cours a changé de place : il ne reprend plus
  /// l'ancien épisode.
  Future<void> _forgetCurrentOf(String key, {String? keep}) async {
    final cur = channelCurrent;
    if (channelProgram == key && cur != null && cur != keep) {
      await _prefs.remove(_p('current'));
    }
  }

  /// Oublie tout ce que la chaîne a montré, dans le préréglage choisi.
  Future<void> resetChannel() async {
    for (final n in _presetProgress) {
      await _prefs.remove(_p(n));
    }
    notifyListeners();
  }

  // Préréglages : chacun garde ses propres choix (programmes cochés,
  // moments de la journée, films et séries, pubs). « Global » est celui de
  // départ. Chacun a aussi sa propre progression (épisodes vus, reprise).

  static const _presetSettings = [
    'excluded',
    'slots',
    'seriesShare',
    'movies',
    'series',
    'ads',
    'midAds',
  ];

  static const _presetProgress = [
    'current',
    'program',
    'seen',
    'pos',
    'next',
    'done',
  ];

  String _presetKey(String? id, String name) =>
      _k(id == null ? 'channel.$name' : 'channel.preset.$id.$name');

  /// Clé d'un réglage du préréglage choisi.
  String _p(String name) => _presetKey(channelPreset, name);

  /// Préréglages créés, sans « Global ».
  List<ChannelPreset> get channelPresets {
    final raw = _prefs.getString(_k('channel.presets'));
    if (raw == null) return const [];
    try {
      return [
        for (final p in jsonDecode(raw) as List)
          (id: p['id'] as String, name: p['name'] as String),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _savePresets(List<ChannelPreset> list) => _prefs.setString(
    _k('channel.presets'),
    jsonEncode([
      for (final p in list) {'id': p.id, 'name': p.name},
    ]),
  );

  /// Préréglage choisi (null : « Global »).
  String? get channelPreset {
    final id = _prefs.getString(_k('channel.presetUsed'));
    return channelPresets.any((p) => p.id == id) ? id : null;
  }

  Future<void> setChannelPreset(String? id) async {
    id == null
        ? await _prefs.remove(_k('channel.presetUsed'))
        : await _prefs.setString(_k('channel.presetUsed'), id);
    notifyListeners();
  }

  Future<void> _copyPreset(String? from, String id, List<String> names) async {
    for (final n in names) {
      final to = _presetKey(id, n);
      switch (_prefs.get(_presetKey(from, n))) {
        case final bool v:
          await _prefs.setBool(to, v);
        case final int v:
          await _prefs.setInt(to, v);
        case final String v:
          await _prefs.setString(to, v);
        case final List v:
          await _prefs.setStringList(to, v.cast<String>());
      }
    }
  }

  /// Version 1.20 : la progression était commune à tous les préréglages.
  /// Chacun reçoit une fois celle d'alors, puis avance de son côté.
  Future<void> _splitProgress() async {
    final flag = _k('channel.ownProgress');
    if (client == null || (_prefs.getBool(flag) ?? false)) return;
    for (final p in channelPresets) {
      await _copyPreset(null, p.id, _presetProgress);
    }
    await _prefs.setBool(flag, true);
  }

  /// Crée un préréglage à partir des choix et de la progression affichés, et
  /// le choisit.
  Future<void> addChannelPreset(String name) async {
    final list = channelPresets;
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    await _copyPreset(channelPreset, id, [
      ..._presetSettings,
      ..._presetProgress,
    ]);
    await _savePresets([...list, (id: id, name: name)]);
    await setChannelPreset(id);
  }

  Future<void> renameChannelPreset(String id, String name) async {
    await _savePresets([
      for (final p in channelPresets) p.id == id ? (id: id, name: name) : p,
    ]);
    notifyListeners();
  }

  /// Supprime un préréglage ; s'il était choisi, « Global » reprend.
  Future<void> removeChannelPreset(String id) async {
    await _savePresets(channelPresets.where((p) => p.id != id).toList());
    for (final n in [..._presetSettings, ..._presetProgress]) {
      await _prefs.remove(_presetKey(id, n));
    }
    notifyListeners();
  }

  /// Programmes décochés : ils ne passent pas en Mode Télé.
  Set<String> get channelExcluded =>
      (_prefs.getStringList(_p('excluded')) ?? const []).toSet();

  Future<void> setChannelIncluded(Iterable<String> keys, bool included) async {
    final set = channelExcluded;
    included ? set.removeAll(keys) : set.addAll(keys);
    await _prefs.setStringList(_p('excluded'), set.toList());
    notifyListeners();
  }

  /// Moments de la journée où un programme peut passer (0 matinée,
  /// 1 après-midi, 2 soirée, 3 nuit). Rien de gardé : tous les moments.
  Map<String, List<int>> get _channelSlots {
    final raw = _prefs.getString(_p('slots'));
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry(k as String, (v as List).cast<int>()),
      );
    } catch (_) {
      return {};
    }
  }

  static const allSlots = {0, 1, 2, 3};

  Set<int> channelSlotsOf(String programKey) =>
      _channelSlots[programKey]?.toSet() ?? allSlots;

  Future<void> setChannelSlot(String programKey, int slot, bool on) async {
    final m = _channelSlots;
    final set = m[programKey]?.toSet() ?? {...allSlots};
    on ? set.add(slot) : set.remove(slot);
    if (set.isEmpty) return; // au moins un moment reste coché
    if (set.length == allSlots.length) {
      m.remove(programKey);
    } else {
      m[programKey] = set.toList()..sort();
    }
    await _prefs.setString(_p('slots'), jsonEncode(m));
    notifyListeners();
  }

  /// Part des séries en Mode Télé, en % (10 à 90) : chance qu'un programme
  /// tiré au sort soit une série plutôt qu'un film.
  int get channelSeriesShare =>
      _prefs.getInt(_p('seriesShare'))?.clamp(10, 90) ?? 70;

  Future<void> setChannelSeriesShare(int percent) async {
    await _prefs.setInt(_p('seriesShare'), percent);
    notifyListeners();
  }

  /// Ce que la chaîne diffuse : films et/ou séries.
  bool get channelMovies => _prefs.getBool(_p('movies')) ?? true;
  bool get channelSeries => _prefs.getBool(_p('series')) ?? true;

  /// Fausses pauses publicitaires entre les programmes (décoché au départ).
  bool get channelAds => _prefs.getBool(_p('ads')) ?? false;

  /// Pubs aussi au milieu des épisodes, quand l'image passe au noir.
  bool get channelMidAds => _prefs.getBool(_p('midAds')) ?? true;

  Future<void> setChannelMidAds(bool v) async {
    await _prefs.setBool(_p('midAds'), v);
    notifyListeners();
  }

  Future<void> setChannelAds(bool v) async {
    await _prefs.setBool(_p('ads'), v);
    notifyListeners();
  }

  Future<void> setChannelKinds({bool? movies, bool? series}) async {
    if (movies != null) await _prefs.setBool(_p('movies'), movies);
    if (series != null) await _prefs.setBool(_p('series'), series);
    notifyListeners();
  }

  /// Signale aux pages que l'état « vu / en cours » a changé (après une
  /// lecture) pour qu'elles se rechargent.
  int watchRevision = 0;
  void watchChanged() {
    watchRevision++;
    notifyListeners();
  }
}
