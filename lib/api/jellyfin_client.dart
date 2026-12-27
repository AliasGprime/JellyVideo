import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import '../platform/platform.dart';
import '../version.dart';
import 'device_profile.dart';

class JellyfinException implements Exception {
  final String message;
  JellyfinException(this.message);

  static final unreachable = JellyfinException(
    'Impossible de joindre le serveur. Vérifiez votre connexion.',
  );
  @override
  String toString() => message;
}

/// Client de l'API REST de Jellyfin, limité aux films et séries.
class JellyfinClient {
  static const clientName = 'JellyVideo';

  /// Version de l'application, visible dans le tableau de bord Jellyfin
  /// (Appareils, Activité).
  static const clientVersion = appVersion;
  static final deviceName = platformDeviceName;

  /// Champs supplémentaires demandés pour les listes.
  static const _fields =
      'Overview,Genres,ProductionYear,OfficialRating,CommunityRating,'
      'ChildCount,RecursiveItemCount,Status,EndDate';

  final String baseUrl;
  final String deviceId;
  final String? token;
  final String? userId;
  final http.Client _http;

  JellyfinClient({
    required String baseUrl,
    required this.deviceId,
    this.token,
    this.userId,
    http.Client? httpClient,
  }) : baseUrl = normalizeUrl(baseUrl),
       _http = httpClient ?? http.Client();

  static String normalizeUrl(String url) {
    var u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  String get _authHeader {
    var s =
        'MediaBrowser Client="$clientName", Device="$deviceName", '
        'DeviceId="$deviceId", Version="$clientVersion"';
    if (token != null) s += ', Token="$token"';
    return s;
  }

  Map<String, String> get _headers => {
    'Authorization': _authHeader,
    'X-Emby-Authorization': _authHeader,
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Uri _uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('$baseUrl$path');
    return (query == null || query.isEmpty)
        ? u
        : u.replace(queryParameters: query);
  }

  Future<dynamic> _get(String path, [Map<String, String>? query]) async {
    final http.Response res;
    try {
      res = await _http
          .get(_uri(path, query), headers: _headers)
          .timeout(const Duration(seconds: 20));
    } on http.ClientException {
      throw JellyfinException.unreachable;
    } on TimeoutException {
      throw JellyfinException.unreachable;
    }
    if (res.statusCode == 401) {
      throw JellyfinException('Session expirée, reconnectez-vous.');
    }
    if (res.statusCode >= 400) {
      throw JellyfinException('Erreur du serveur (${res.statusCode}).');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  /// Requête qui envoie des données ; lève une exception en cas d'échec.
  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    final req = http.Request(method, _uri(path, query))
      ..headers.addAll(_headers);
    if (body != null) req.body = jsonEncode(body);
    final http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(seconds: 20)),
      );
    } on http.ClientException {
      throw JellyfinException.unreachable;
    } on TimeoutException {
      throw JellyfinException.unreachable;
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw JellyfinException(
        'Action refusée par le serveur (${res.statusCode}).',
      );
    }
    if (res.statusCode >= 400) {
      throw JellyfinException('Erreur du serveur (${res.statusCode}).');
    }
    if (res.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  /// Rapports de lecture : ne bloquent jamais la vidéo.
  Future<void> _report(String path, Map<String, dynamic> body) async {
    try {
      await _http
          .post(_uri(path), headers: _headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Vérifie que l'adresse pointe bien vers un serveur Jellyfin.
  Future<String> publicServerName() async {
    try {
      final j = await _get('/System/Info/Public') as Map<String, dynamic>;
      return (j['ServerName'] as String?) ?? 'Jellyfin';
    } on JellyfinException {
      rethrow;
    } catch (_) {
      throw JellyfinException(
        'Impossible de joindre le serveur à $baseUrl. Vérifiez l\'adresse.',
      );
    }
  }

  Future<JellyfinClient> login(String username, String password) async {
    await publicServerName();
    final http.Response res;
    try {
      res = await _http
          .post(
            _uri('/Users/AuthenticateByName'),
            headers: _headers,
            body: jsonEncode({'Username': username, 'Pw': password}),
          )
          .timeout(const Duration(seconds: 20));
    } on http.ClientException {
      throw JellyfinException.unreachable;
    } on TimeoutException {
      throw JellyfinException.unreachable;
    }
    if (res.statusCode == 401 || res.statusCode == 400) {
      throw JellyfinException('Nom d\'utilisateur ou mot de passe incorrect.');
    }
    if (res.statusCode >= 400) {
      throw JellyfinException('Échec de la connexion (${res.statusCode}).');
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    return JellyfinClient(
      baseUrl: baseUrl,
      deviceId: deviceId,
      token: j['AccessToken'] as String,
      userId: (j['User'] as Map<String, dynamic>)['Id'] as String,
      httpClient: _http,
    );
  }

  Future<void> logout() => _report('/Sessions/Logout', {});

  ItemsPage _page(dynamic j) {
    final List raw;
    int? total;
    if (j is List) {
      raw = j;
    } else {
      final m = j as Map<String, dynamic>;
      raw = (m['Items'] as List?) ?? const [];
      total = m['TotalRecordCount'] as int?;
    }
    final items = raw
        .map((e) => VItem.fromJson(e as Map<String, dynamic>))
        .toList();
    return ItemsPage(items, total ?? items.length);
  }

  Map<String, String> _paging(int start, int? limit) => {
    'StartIndex': '$start',
    if (limit != null) 'Limit': '$limit',
  };

  /// Filtre par première lettre : « A » à « Z », ou « # » pour ce qui
  /// commence par un chiffre ou un symbole.
  static Map<String, String> _letterFilter(String? letter) => switch (letter) {
    null => const {},
    '#' => const {'NameLessThan': 'A'},
    _ => {'NameStartsWith': letter},
  };

  /// Ordre de tri des listes de films et séries.
  static Map<String, String> sortQuery(String sort) => switch (sort) {
    'added' => const {
      'SortBy': 'DateCreated,SortName',
      'SortOrder': 'Descending',
    },
    'year' => const {
      'SortBy': 'ProductionYear,PremiereDate,SortName',
      'SortOrder': 'Descending',
    },
    'rating' => const {
      'SortBy': 'CommunityRating,SortName',
      'SortOrder': 'Descending',
    },
    _ => const {'SortBy': 'SortName', 'SortOrder': 'Ascending'},
  };

  Future<ItemsPage> items({
    required String types,
    int start = 0,
    int? limit,
    String? letter,
    String sort = 'name',
    String? parentId,
    bool unplayedOnly = false,
  }) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'IncludeItemTypes': types,
      'Recursive': 'true',
      'Fields': _fields,
      'ImageTypeLimit': '1',
      'EnableImageTypes': 'Primary,Backdrop,Thumb',
      'ParentId': ?parentId,
      if (unplayedOnly) 'Filters': 'IsUnplayed',
      ...sortQuery(sort),
      ..._letterFilter(letter),
      ..._paging(start, limit),
      'EnableTotalRecordCount': 'true',
    }),
  );

  Future<ItemsPage> movies({
    int start = 0,
    int? limit,
    String? letter,
    String sort = 'name',
    bool unplayedOnly = false,
  }) => items(
    types: 'Movie',
    start: start,
    limit: limit,
    letter: letter,
    sort: sort,
    unplayedOnly: unplayedOnly,
  );

  Future<ItemsPage> series({
    int start = 0,
    int? limit,
    String? letter,
    String sort = 'name',
    bool unplayedOnly = false,
  }) => items(
    types: 'Series',
    start: start,
    limit: limit,
    letter: letter,
    sort: sort,
    unplayedOnly: unplayedOnly,
  );

  Future<ItemsPage> collections({int start = 0, int? limit, String? letter}) =>
      items(types: 'BoxSet', start: start, limit: limit, letter: letter);

  // ------------------------------------------------------------- Chaîne

  /// Liste complète (sans pagination) pour la chaîne. Les films ne sont
  /// jamais regroupés en collections ici (réglage du compte ignoré).
  Future<List<VItem>> _allItems(Map<String, String> q) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'Recursive': 'true',
      'CollapseBoxSetItems': 'false',
      'Fields': 'ProductionYear,PremiereDate',
      'EnableImageTypes': 'Primary,Backdrop,Thumb',
      'Limit': '5000',
      ...q,
    }),
  ).items;

  /// Séries qui ont encore des épisodes non vus.
  Future<List<VItem>> unplayedSeries() =>
      _allItems({'IncludeItemTypes': 'Series', 'Filters': 'IsUnplayed'});

  /// Toutes les séries, vues ou non.
  Future<List<VItem>> allSeries() => _allItems({'IncludeItemTypes': 'Series'});

  /// Films pas encore vus (ou commencés).
  Future<List<VItem>> unplayedMovies() =>
      _allItems({'IncludeItemTypes': 'Movie', 'Filters': 'IsUnplayed'});

  Future<List<VItem>> allMovies() => _allItems({'IncludeItemTypes': 'Movie'});

  Future<List<VItem>> allCollections() =>
      _allItems({'IncludeItemTypes': 'BoxSet'});

  /// Pause publicitaire : [count] vidéos au hasard de la bibliothèque
  /// « Publicités » du serveur (liste vide s'il n'y en a pas).
  Future<List<VItem>> randomAds(int count) async {
    final views = await _get('/UserViews', {'userId': userId!});
    final ads = ((views as Map<String, dynamic>)['Items'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .where(
          (v) => RegExp(
            r'^publicit[ée]s?$',
            caseSensitive: false,
          ).hasMatch(((v['Name'] as String?) ?? '').trim()),
        )
        .firstOrNull;
    if (ads == null) return const [];
    return _page(
      await _get('/Items', {
        'userId': userId!,
        'ParentId': ads['Id'] as String,
        'Recursive': 'true',
        'IsFolder': 'false',
        'MediaTypes': 'Video',
        'Fields': _fields,
        'SortBy': 'Random',
        'Limit': '$count',
      }),
    ).items;
  }

  /// Films d'une collection, dans l'ordre de sortie.
  Future<List<VItem>> collectionMovies(String collectionId) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'ParentId': collectionId,
      'IncludeItemTypes': 'Movie',
      'Fields': _fields,
      'SortBy': 'PremiereDate,ProductionYear,SortName',
      'SortOrder': 'Ascending',
    }),
  ).items;

  /// Contenu d'une collection (films, séries…), par année.
  Future<ItemsPage> collectionItems(
    String collectionId, {
    int start = 0,
    int? limit,
  }) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'ParentId': collectionId,
      'Fields': _fields,
      'SortBy': 'ProductionYear,SortName',
      'SortOrder': 'Ascending',
      ..._paging(start, limit),
    }),
  );

  /// Un élément complet (fiche d'un film, d'une série, d'un épisode).
  Future<VItem> item(String id) async => VItem.fromJson(
    await _get('/Items/$id', {'userId': userId!}) as Map<String, dynamic>,
  );

  /// Pistes audio et sous-titres des épisodes d'une série (les 40 premiers
  /// suffisent à connaître les langues proposées).
  Future<List<MediaStream>> seriesStreams(String seriesId) async {
    final j = await _get('/Items', {
      'userId': userId!,
      'ParentId': seriesId,
      'IncludeItemTypes': 'Episode',
      'Recursive': 'true',
      'Fields': 'MediaStreams',
      'Limit': '40',
    }) as Map<String, dynamic>;
    return [
      for (final it in (j['Items'] as List?) ?? const [])
        for (final st in ((it as Map)['MediaStreams'] as List?) ?? const [])
          MediaStream.fromJson(st as Map<String, dynamic>),
    ];
  }

  /// « Continuer à regarder » : vidéos commencées.
  Future<List<VItem>> resume({int limit = 24}) async => _page(
    await _get('/UserItems/Resume', {
      'userId': userId!,
      'MediaTypes': 'Video',
      'Fields': _fields,
      'EnableImageTypes': 'Primary,Backdrop,Thumb',
      'Limit': '$limit',
    }),
  ).items;

  /// « À suivre » : prochain épisode de chaque série en cours.
  Future<List<VItem>> nextUp({int limit = 24, String? seriesId}) async => _page(
    await _get('/Shows/NextUp', {
      'userId': userId!,
      'Fields': _fields,
      'EnableImageTypes': 'Primary,Backdrop,Thumb',
      'Limit': '$limit',
      'SeriesId': ?seriesId,
      // Accueil : les épisodes commencés sont déjà dans « Continuer à
      // regarder ». Page d'une série : on reprend l'épisode commencé.
      'EnableResumable': seriesId != null ? 'true' : 'false',
    }),
  ).items;

  /// Derniers ajouts d'un type (Movie, Episode…).
  Future<List<VItem>> latest(String types, {int limit = 24}) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'IncludeItemTypes': types,
      'Recursive': 'true',
      'Fields': _fields,
      'SortBy': 'DateCreated',
      'SortOrder': 'Descending',
      'Limit': '$limit',
    }),
  ).items;

  Future<List<VItem>> seasons(String seriesId) async => _page(
    await _get('/Shows/$seriesId/Seasons', {
      'userId': userId!,
      'Fields': 'ChildCount',
    }),
  ).items;

  Future<List<VItem>> episodes(String seriesId, {String? seasonId}) async =>
      _page(
        await _get('/Shows/$seriesId/Episodes', {
          'userId': userId!,
          'Fields': 'Overview',
          'SeasonId': ?seasonId,
        }),
      ).items;

  /// Épisode qui suit [episode] dans la série (null : dernier).
  Future<VItem?> nextEpisode(VItem episode) async {
    final sid = episode.seriesId;
    if (sid == null) return null;
    final list = _page(
      await _get('/Shows/$sid/Episodes', {
        'userId': userId!,
        'StartItemId': episode.id,
        'Limit': '2',
        'Fields': 'Overview',
      }),
    ).items;
    final i = list.indexWhere((e) => e.id == episode.id);
    if (i < 0 || i + 1 >= list.length) return null;
    return list[i + 1];
  }

  /// Épisodes juste avant et juste après [episode] dans sa série (toutes
  /// saisons confondues, dans l'ordre du serveur).
  Future<(VItem?, VItem?)> neighbourEpisodes(VItem episode) async {
    final sid = episode.seriesId;
    if (sid == null) return (null, null);
    final list = _page(
      await _get('/Shows/$sid/Episodes', {
        'userId': userId!,
        'Fields': 'Overview',
      }),
    ).items;
    final i = list.indexWhere((e) => e.id == episode.id);
    if (i < 0) return (null, null);
    return (
      i > 0 ? list[i - 1] : null,
      i + 1 < list.length ? list[i + 1] : null,
    );
  }

  /// Génériques de fin repérés par le serveur (début, fin), s'il a un
  /// plugin qui les détecte.
  Future<List<(Duration, Duration)>> outros(String itemId) async {
    final r = await _get('/MediaSegments/$itemId', {
      'includeSegmentTypes': 'Outro',
    });
    Duration at(Object? ticks) =>
        Duration(microseconds: ((ticks as num?) ?? 0) ~/ 10);
    return [
      for (final s
          in ((r as Map<String, dynamic>)['Items'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
        if (s['Type'] == 'Outro') (at(s['StartTicks']), at(s['EndTicks'])),
    ];
  }

  /// Force du son d'une vidéo, mesurée par le site JellyVideo [site]
  /// (« analyse/volume.php ») : moyenne ressentie (LUFS) et son le plus fort
  /// (dB, 0 : maximum).
  Future<({double lufs, double peak})> loudness(
    String site,
    String itemId,
  ) async {
    final uri = Uri.parse(site)
        .resolve('analyse/volume.php')
        .replace(queryParameters: {'id': itemId});
    final res = await http
        .get(uri, headers: {'X-Jellyfin-Token': token!})
        .timeout(const Duration(minutes: 3));
    if (res.statusCode != 200) throw Exception('Volume : ${res.statusCode}');
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      lufs: (j['lufs'] as num).toDouble(),
      peak: (j['crete'] as num).toDouble(),
    );
  }

  /// Écrans noirs d'un épisode, cherchés par le site JellyVideo [site]
  /// (« analyse/noirs.php »). La première fois, cela prend de quelques
  /// secondes à quelques minutes ; ensuite le résultat est gardé.
  /// [sure] : aucun n'a pu échapper à l'analyse.
  Future<({List<Duration> times, bool sure})> blackMoments(
    String site,
    String itemId,
  ) async {
    final uri = Uri.parse(site)
        .resolve('analyse/noirs.php')
        .replace(queryParameters: {'id': itemId});
    final res = await http
        .get(uri, headers: {'X-Jellyfin-Token': token!})
        .timeout(const Duration(minutes: 6));
    if (res.statusCode != 200) throw Exception('Analyse : ${res.statusCode}');
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      times: [
        for (final s in j['noirs'] as List)
          Duration(milliseconds: ((s as num) * 1000).round()),
      ],
      sure: j['sur'] == true,
    );
  }

  Future<List<VItem>> search(String term) async => _page(
    await _get('/Items', {
      'userId': userId!,
      'searchTerm': term,
      'IncludeItemTypes': 'Movie,Series,Episode,BoxSet',
      'Recursive': 'true',
      'Fields': _fields,
      'Limit': '80',
    }),
  ).items;

  /// Marque comme vu / non vu.
  Future<void> setPlayed(String itemId, bool played) => _send(
    played ? 'POST' : 'DELETE',
    '/UserPlayedItems/$itemId',
    query: {'userId': userId!},
  );

  Future<void> setFavorite(String itemId, bool fav) => _send(
    fav ? 'POST' : 'DELETE',
    '/UserFavoriteItems/$itemId',
    query: {'userId': userId!},
  );

  /// Adresse d'une image. [type] : Primary (affiche), Backdrop (fond),
  /// Thumb (vignette 16:9).
  String? imageUrl(
    String? itemId, {
    String type = 'Primary',
    int maxWidth = 400,
  }) {
    if (itemId == null) return null;
    return _uri('/Items/$itemId/Images/$type', {
      'maxWidth': '$maxWidth',
      'quality': '90',
    }).toString();
  }

  // ----------------------------------------------------------------- Lecture

  /// Demande au serveur comment lire la vidéo dans ce navigateur. Si le
  /// fichier est lisible tel quel : lecture directe ; sinon le serveur le
  /// convertit (HLS) selon le débit maximal et les pistes choisies.
  /// Le serveur renvoie parfois l'adresse de conversion avec les pistes de
  /// la demande précédente : les pistes demandées y sont remises.
  static String? _withTracks(String? url, int? audio, int? subtitle) {
    if (url == null || (audio == null && subtitle == null)) return url;
    final u = Uri.parse(url);
    final q = Map<String, String>.of(u.queryParameters);
    if (audio != null) q['AudioStreamIndex'] = '$audio';
    if (subtitle != null) {
      if (subtitle >= 0) {
        q['SubtitleStreamIndex'] = '$subtitle';
      } else if (q['SubtitleMethod'] == 'Encode') {
        // Aucun sous-titre : rien à incruster.
        q.remove('SubtitleStreamIndex');
        q.remove('SubtitleMethod');
      }
    }
    return u.replace(queryParameters: q).toString();
  }

  Future<PlaybackInfo> playbackInfo(
    String itemId, {
    int? maxBitrate,
    int? audioIndex,
    int? subtitleIndex,
    bool burnSubtitles = false,
    bool allowDirectPlay = true,
  }) async {
    final bitrate = maxBitrate ?? 200000000;
    final j = await _send(
      'POST',
      '/Items/$itemId/PlaybackInfo',
      query: {'userId': userId!},
      body: {
        'UserId': userId,
        'DeviceProfile': browserProfile(
          maxBitrate: bitrate,
          burnSubtitles: burnSubtitles,
        ),
        'MaxStreamingBitrate': bitrate,
        'AudioStreamIndex': ?audioIndex,
        'SubtitleStreamIndex': ?subtitleIndex,
        'EnableDirectPlay': allowDirectPlay,
        'EnableDirectStream': allowDirectPlay,
        'EnableTranscoding': true,
        'AllowVideoStreamCopy': true,
        'AllowAudioStreamCopy': true,
        'AutoOpenLiveStream': true,
      },
    ) as Map<String, dynamic>;
    final sources = (j['MediaSources'] as List?) ?? const [];
    if (sources.isEmpty) {
      throw JellyfinException('Aucune source vidéo pour cet élément.');
    }
    if (j['ErrorCode'] != null) {
      throw JellyfinException(
        'Le serveur ne peut pas lire cette vidéo (${j['ErrorCode']}).',
      );
    }
    final src = sources.first as Map<String, dynamic>;
    final streams = ((src['MediaStreams'] as List?) ?? const [])
        .map((e) => MediaStream.fromJson(e as Map<String, dynamic>))
        .toList();
    final transcoding = _withTracks(
      src['TranscodingUrl'] as String?,
      audioIndex,
      subtitleIndex,
    );
    final direct =
        transcoding == null &&
        (src['SupportsDirectPlay'] == true ||
            src['SupportsDirectStream'] == true);
    final ticks = src['RunTimeTicks'];
    return PlaybackInfo(
      playSessionId: (j['PlaySessionId'] as String?) ?? '',
      mediaSourceId: (src['Id'] as String?) ?? itemId,
      streams: streams,
      directPlay: direct,
      transcodingUrl: transcoding,
      defaultAudioIndex: src['DefaultAudioStreamIndex'] as int?,
      defaultSubtitleIndex: src['DefaultSubtitleStreamIndex'] as int?,
      runTime: ticks is int ? Duration(microseconds: ticks ~/ 10) : null,
      bitrate: src['Bitrate'] as int?,
    );
  }

  /// Adresse à donner au lecteur vidéo. Le navigateur ne peut pas ajouter
  /// d'en-tête au flux : le jeton passe dans l'adresse (ApiKey).
  String videoUrl(String itemId, PlaybackInfo info) {
    final t = info.transcodingUrl;
    if (t != null) {
      var u = '$baseUrl$t';
      if (!RegExp('[?&](api_?key)=', caseSensitive: false).hasMatch(u)) {
        u += '${u.contains('?') ? '&' : '?'}ApiKey=$token';
      }
      return u;
    }
    return _uri('/Videos/$itemId/stream', {
      'Static': 'true',
      'MediaSourceId': info.mediaSourceId,
      'DeviceId': deviceId,
      'PlaySessionId': info.playSessionId,
      'ApiKey': token!,
    }).toString();
  }

  /// Texte d'une piste de sous-titres au format WebVTT.
  Future<String> subtitleText(
    MediaStream s,
    String itemId,
    String sourceId,
  ) async {
    final path =
        s.deliveryUrl ??
        '/Videos/$itemId/$sourceId/Subtitles/${s.index}/0/Stream.vtt';
    final u = path.startsWith('http')
        ? Uri.parse(path)
        : Uri.parse('$baseUrl$path');
    final res = await _http
        .get(u, headers: _headers)
        .timeout(const Duration(minutes: 5));
    if (res.statusCode >= 400) {
      throw JellyfinException('Sous-titres indisponibles (${res.statusCode}).');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  static int _ticks(Duration d) => d.inMicroseconds * 10;

  Map<String, dynamic> _playState(
    String itemId,
    PlaybackInfo info,
    Duration position, {
    bool paused = false,
    int? audioIndex,
    int? subtitleIndex,
  }) => {
    'ItemId': itemId,
    'MediaSourceId': info.mediaSourceId,
    'PlaySessionId': info.playSessionId,
    'PositionTicks': _ticks(position),
    'IsPaused': paused,
    'CanSeek': true,
    'PlayMethod': info.directPlay ? 'DirectPlay' : 'Transcode',
    'AudioStreamIndex': ?audioIndex,
    'SubtitleStreamIndex': subtitleIndex ?? -1,
  };

  Future<void> reportPlaying(
    String itemId,
    PlaybackInfo info,
    Duration position, {
    int? audioIndex,
    int? subtitleIndex,
  }) => _report(
    '/Sessions/Playing',
    _playState(
      itemId,
      info,
      position,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
    ),
  );

  Future<void> reportProgress(
    String itemId,
    PlaybackInfo info,
    Duration position, {
    required bool paused,
    int? audioIndex,
    int? subtitleIndex,
  }) => _report(
    '/Sessions/Playing/Progress',
    _playState(
      itemId,
      info,
      position,
      paused: paused,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
    ),
  );

  Future<void> reportStopped(
    String itemId,
    PlaybackInfo info,
    Duration position,
  ) => _report('/Sessions/Playing/Stopped', _playState(itemId, info, position));

  /// Arrête la conversion en cours sur le serveur (changement de piste ou
  /// fin de lecture).
  Future<void> stopEncoding(String playSessionId) async {
    try {
      await _send(
        'DELETE',
        '/Videos/ActiveEncodings',
        query: {'deviceId': deviceId, 'playSessionId': playSessionId},
      );
    } catch (_) {}
  }
}
