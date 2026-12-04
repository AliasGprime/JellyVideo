import 'dart:math';

import '../api/jellyfin_client.dart';
import '../models.dart';
import 'saga.dart';
import 'session.dart';

/// Une émission possible du Mode Télé : une série, une collection ou une
/// saga (films vus dans l'ordre de sortie) ou un film seul.
class ChannelProgram {
  /// « series:ID », « collection:ID », « saga:titre » ou « movie:ID ».
  final String key;

  /// Nom affiché et genre (« Série », « Saga · 3 films »…).
  final String title;
  final String kind;

  /// Série, collection ou premier film : pour l'image.
  final VItem item;

  /// Nombre de films (0 pour une série).
  final int films;
  final Future<VItem?> Function() nextItem;
  const ChannelProgram(
    this.key,
    this.nextItem, {
    required this.title,
    required this.kind,
    required this.item,
    this.films = 0,
  });

  bool get isSeries => key.startsWith('series:');
}

/// Chaîne de télévision personnelle : choisit au hasard une série ou un
/// film, mais respecte l'ordre chronologique (épisode où vous en étiez,
/// film suivant d'une saga) et reprend là où la lecture s'est arrêtée.
class Channel {
  final Session session;
  Channel(this.session);

  JellyfinClient get _c => session.client!;
  static final _rand = Random();

  /// Ce qui passe en ce moment : le film ou l'épisode commencé sur la
  /// chaîne et pas encore terminé (null : rien en cours).
  Future<VItem?> current() async {
    final id = session.channelCurrent;
    if (id == null) return null;
    // Programme décoché depuis, ou pas prévu à ce moment de la journée :
    // on passe à autre chose (il garde sa position pour plus tard).
    final prog = session.channelProgram;
    if (prog != null &&
        (session.channelExcluded.contains(prog) ||
            !session.channelSlotsOf(prog).contains(slotOf(DateTime.now())))) {
      await session.setChannelCurrent(null);
      return null;
    }
    try {
      final it = await _c.item(id);
      if (_done(it)) {
        await session.setChannelCurrent(null);
        return null;
      }
      return it;
    } catch (_) {
      return null;
    }
  }

  /// Moments de la journée : matinée (6 h à 12 h), après-midi (12 h à
  /// 18 h), soirée (18 h à 23 h) et nuit (23 h à 6 h).
  static const slotNames = ['Matinée', 'Après-midi', 'Soirée', 'Nuit'];
  static const slotHours = [
    '6 h à 12 h',
    '12 h à 18 h',
    '18 h à 23 h',
    '23 h à 6 h',
  ];

  static int slotOf(DateTime t) {
    final h = t.hour;
    if (h >= 6 && h < 12) return 0;
    if (h >= 12 && h < 18) return 1;
    if (h >= 18 && h < 23) return 2;
    return 3;
  }

  /// Déjà vu, sur le compte ou sur la chaîne.
  bool _done(VItem m) => m.played || _seen.contains(m.id);
  // Relu à chaque fois : les programmes en cache gardent cet objet.
  Set<String> get _seen => session.channelSeen;

  /// Où commencer [item] : là où la chaîne s'est arrêtée, sinon là où
  /// vous en étiez sur le compte.
  static Duration startOf(Session session, VItem item) =>
      session.channelPosition(item.id) ?? item.resumePosition;

  /// À regarder maintenant : ce qui est en cours, sinon un nouveau
  /// programme au hasard.
  Future<VItem?> now() async => await current() ?? await pickNext();

  /// Choisit un nouveau programme au hasard (différent du précédent si
  /// possible) et le mémorise comme « en cours ».
  Future<VItem?> pickNext() async {
    final excluded = session.channelExcluded;
    final checked = [
      for (final p in await this.programs())
        if (!excluded.contains(p.key)) p,
    ];
    if (checked.isEmpty) return null;
    // Programmes prévus à ce moment de la journée. S'il n'y en a aucun, la
    // télé continue quand même avec tous les programmes cochés.
    final slot = slotOf(DateTime.now());
    final now = [
      for (final p in checked)
        if (session.channelSlotsOf(p.key).contains(slot)) p,
    ];
    final programs = now.isEmpty ? checked : now;
    final last = session.channelProgram;
    final pool = programs.length > 1
        ? programs.where((p) => p.key != last).toList()
        : programs;
    pool.shuffle(_rand);
    // Part des séries : à chaque programme, série ou film est tiré au sort
    // selon la barre (70 % : 7 chances sur 10 d'avoir une série). Les films
    // sont bien plus nombreux : sans ce tirage, ils passeraient presque
    // tout le temps.
    final share = session.channelSeriesShare;
    final series = pool.where((p) => p.isSeries).toList();
    final films = pool.where((p) => !p.isSeries).toList();
    final List<ChannelProgram> tries;
    if (series.isNotEmpty && films.isNotEmpty) {
      final seriesFirst = _rand.nextInt(100) < share;
      tries = seriesFirst
          ? [...series.take(8), ...films.take(4)]
          : [...films.take(8), ...series.take(4)];
    } else {
      tries = pool.take(8).toList();
    }
    // Quelques essais : un programme peut ne plus rien avoir à montrer.
    for (final p in tries) {
      final item = await p.nextItem();
      if (item != null) {
        await session.setChannelCurrent(item.id, program: p.key);
        return item;
      }
    }
    return null;
  }

  /// Liste des programmes gardée quelques minutes (la construire demande
  /// plusieurs requêtes au serveur).
  static List<ChannelProgram>? _cache;
  static String _cacheKey = '';
  static DateTime _cacheTime = DateTime(2000);

  /// Tous les programmes possibles (cochés ou non), par ordre alphabétique.
  Future<List<ChannelProgram>> programs() async {
    final key =
        '${_c.userId}/${session.channelMovies}/${session.channelSeries}';
    final fresh =
        DateTime.now().difference(_cacheTime) < const Duration(minutes: 5);
    if (_cache != null && fresh && key == _cacheKey) return _cache!;
    final list = await _buildPrograms();
    _cache = list;
    _cacheKey = key;
    _cacheTime = DateTime.now();
    return list;
  }

  Future<List<ChannelProgram>> _buildPrograms() async {
    final wantMovies = session.channelMovies;
    final wantSeries = session.channelSeries || !wantMovies;
    final out = <ChannelProgram>[];

    if (wantSeries) {
      for (final s in await _c.unplayedSeries()) {
        out.add(
          ChannelProgram(
            'series:${s.id}',
            () => _nextEpisode(s.id),
            title: s.name,
            kind: s.productionYear == null
                ? 'Série'
                : 'Série · ${s.productionYear}',
            item: s,
          ),
        );
      }
    }

    if (wantMovies) {
      final unplayed = await _c.unplayedMovies();
      final unplayedIds = {
        for (final m in unplayed)
          if (!_seen.contains(m.id)) m.id,
      };
      // Films rangés dans une collection : la collection devient un seul
      // programme, vue dans l'ordre de sortie.
      final inCollection = <String>{};
      final collections = await _c.allCollections();
      final contents = await Future.wait(
        collections.map((c) async {
          try {
            return await _c.collectionMovies(c.id);
          } catch (_) {
            return <VItem>[];
          }
        }),
      );
      for (var i = 0; i < collections.length; i++) {
        final movies = contents[i];
        if (movies.isEmpty) continue;
        inCollection.addAll(movies.map((m) => m.id));
        if (!movies.any((m) => unplayedIds.contains(m.id))) continue;
        out.add(
          ChannelProgram(
            'collection:${collections[i].id}',
            () async =>
                (await _c.collectionMovies(collections[i].id))
                    .where((m) => !_done(m))
                    .firstOrNull,
            title: collections[i].name,
            kind: movies.length == 1
                ? 'Collection · 1 film'
                : 'Collection · ${movies.length} films',
            item: collections[i],
            films: movies.length,
          ),
        );
      }
      // Films hors collection : les suites (« Toy Story », « Toy Story 2 »…)
      // sont reconnues au titre et passent dans l'ordre de sortie.
      final sagas = <String, List<VItem>>{};
      for (final m in await _c.allMovies()) {
        if (inCollection.contains(m.id)) continue;
        sagas.putIfAbsent(sagaKey(m.name), () => []).add(m);
      }
      for (final e in sagas.entries) {
        final films = e.value;
        if (!films.any((m) => unplayedIds.contains(m.id))) continue;
        if (films.length == 1) {
          final film = films.first;
          final id = film.id;
          out.add(
            ChannelProgram(
              'movie:$id',
              () async {
                final m = await _c.item(id);
                return _done(m) ? null : m;
              },
              title: film.name,
              kind: film.productionYear == null
                  ? 'Film'
                  : 'Film · ${film.productionYear}',
              item: film,
              films: 1,
            ),
          );
        } else {
          films.sort(_byRelease);
          final ids = films.map((m) => m.id).toList();
          out.add(
            ChannelProgram(
              'saga:${e.key}',
              () async {
                // État « vu » à jour, dans l'ordre de sortie.
                for (final id in ids) {
                  final m = await _c.item(id);
                  if (!_done(m)) return m;
                }
                return null;
              },
              title: films.first.name,
              kind: 'Saga · ${films.length} films',
              item: films.first,
              films: films.length,
            ),
          );
        }
      }
    }
    out.sort((a, b) => _sortable(a.title).compareTo(_sortable(b.title)));
    return out;
  }

  /// Tri alphabétique sans tenir compte des articles ni des accents.
  static String _sortable(String t) {
    var s = t.toLowerCase();
    const from = 'àâäáãéèêëíìîïóòôöõúùûüçñ';
    const to = 'aaaaaeeeeiiiiooooouuuucn';
    for (var i = 0; i < from.length; i++) {
      s = s.replaceAll(from[i], to[i]);
    }
    return s.replaceFirst(RegExp(r"^(the |le |la |les |l'|un |une )"), '');
  }

  static int _byRelease(VItem a, VItem b) {
    final y = (a.productionYear ?? 9999).compareTo(b.productionYear ?? 9999);
    return y != 0 ? y : a.name.compareTo(b.name);
  }

  /// Épisode où vous en êtes dans une série : celui qui suit le dernier
  /// vu, sur le compte ou sur la chaîne (hors épisodes spéciaux).
  Future<VItem?> _nextEpisode(String seriesId) async {
    final eps = [
      for (final e in await _c.episodes(seriesId))
        if ((e.parentIndexNumber ?? 1) != 0) e,
    ];
    final last = eps.lastIndexWhere(_done);
    for (final e in eps.skip(last + 1)) {
      if (!_done(e)) return e;
    }
    return null;
  }
}
