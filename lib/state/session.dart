import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/jellyfin_client.dart';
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

  // ------------------------------------------------------------- Chaîne

  /// Film ou épisode en cours sur la chaîne (repris au prochain lancement).
  String? get channelCurrent => _prefs.getString(_k('channel.current'));

  /// Programme (série, collection ou film) en cours, pour ne pas le
  /// reprendre deux fois de suite.
  String? get channelProgram => _prefs.getString(_k('channel.program'));

  Future<void> setChannelCurrent(String? itemId, {String? program}) async {
    if (itemId == null) {
      await _prefs.remove(_k('channel.current'));
    } else {
      await _prefs.setString(_k('channel.current'), itemId);
    }
    if (program != null) await _prefs.setString(_k('channel.program'), program);
    notifyListeners();
  }

  // La chaîne ne touche pas au compte Jellyfin : ce qu'elle a montré et
  // où elle s'est arrêtée est gardé ici, dans le navigateur.

  /// Films et épisodes vus en entier sur la chaîne.
  Set<String> get channelSeen =>
      (_prefs.getStringList(_k('channel.seen')) ?? const []).toSet();

  /// Position où la chaîne s'est arrêtée, par film ou épisode (secondes).
  Map<String, int> get _channelPos {
    final raw = _prefs.getString(_k('channel.pos'));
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
    await _prefs.setString(_k('channel.pos'), jsonEncode(m));
  }

  /// Fin d'un film ou d'un épisode sur la chaîne.
  Future<void> markChannelSeen(String itemId) async {
    final m = _channelPos..remove(itemId);
    await _prefs.setString(_k('channel.pos'), jsonEncode(m));
    await _prefs.setStringList(
      _k('channel.seen'),
      (channelSeen..add(itemId)).toList(),
    );
  }

  /// Oublie tout ce que la chaîne a montré.
  Future<void> resetChannel() async {
    for (final n in ['seen', 'pos', 'current', 'program']) {
      await _prefs.remove(_k('channel.$n'));
    }
    notifyListeners();
  }

  /// Programmes décochés : ils ne passent pas en Mode Télé.
  Set<String> get channelExcluded =>
      (_prefs.getStringList(_k('channel.excluded')) ?? const []).toSet();

  Future<void> setChannelIncluded(Iterable<String> keys, bool included) async {
    final set = channelExcluded;
    included ? set.removeAll(keys) : set.addAll(keys);
    await _prefs.setStringList(_k('channel.excluded'), set.toList());
    notifyListeners();
  }

  /// Moments de la journée où un programme peut passer (0 matinée,
  /// 1 après-midi, 2 soirée, 3 nuit). Rien de gardé : tous les moments.
  Map<String, List<int>> get _channelSlots {
    final raw = _prefs.getString(_k('channel.slots'));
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
    await _prefs.setString(_k('channel.slots'), jsonEncode(m));
    notifyListeners();
  }

  /// Part des séries en Mode Télé, en % (10 à 90) : chance qu'un programme
  /// tiré au sort soit une série plutôt qu'un film.
  int get channelSeriesShare =>
      _prefs.getInt(_k('channel.seriesShare'))?.clamp(10, 90) ?? 70;

  Future<void> setChannelSeriesShare(int percent) async {
    await _prefs.setInt(_k('channel.seriesShare'), percent);
    notifyListeners();
  }

  /// Ce que la chaîne diffuse : films et/ou séries.
  bool get channelMovies => _prefs.getBool(_k('channel.movies')) ?? true;
  bool get channelSeries => _prefs.getBool(_k('channel.series')) ?? true;

  Future<void> setChannelKinds({bool? movies, bool? series}) async {
    if (movies != null) await _prefs.setBool(_k('channel.movies'), movies);
    if (series != null) await _prefs.setBool(_k('channel.series'), series);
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
