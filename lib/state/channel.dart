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

  /// Épisodes (sans les spéciaux) ou films, dans l'ordre où ils passent.
  final Future<List<VItem>> Function() _load;
  const ChannelProgram(
    this.key,
    this._load, {
    required this.title,
    required this.kind,
    required this.item,
    this.films = 0,
  });

  bool get isSeries => key.startsWith('series:');

  /// Liste gardée quelques minutes (une requête au serveur par série).
  static final _items = <String, (DateTime, Future<List<VItem>>)>{};

  Future<List<VItem>> items() {
    final c = _items[key];
    if (c != null && DateTime.now().difference(c.$1).inMinutes < 5) {
      return c.$2;
    }
    final f = _load();
    _items[key] = (DateTime.now(), f);
    f.catchError((_) {
      _items.remove(key);
      return <VItem>[];
    });
    return f;
  }
}

/// Où en est un programme sur la chaîne : [items] dans l'ordre et la place
/// de celui qui passera ([index] = items.length : vu en entier).
class ChannelPlace {
  final List<VItem> items;
  final int index;
  const ChannelPlace(this.items, this.index);
  bool get finished => index >= items.length;
  VItem? get next => finished ? null : items[index];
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
    // Programme décoché depuis (ou par un autre préréglage), ou pas prévu à ce moment de la journée :
    // on passe à autre chose (il garde sa position pour plus tard).
    final prog = session.channelProgram;
    if (prog != null &&
        (session.channelExcluded.contains(prog) ||
            !(prog.startsWith('series:')
                ? session.channelSeries
                : session.channelMovies) ||
            !session.channelSlotsOf(prog).contains(slotOf(DateTime.now())))) {
      await session.setChannelCurrent(null);
      return null;
    }
    if (prog != null && session.channelDone.contains(prog)) {
      await session.setChannelCurrent(null);
      return null;
    }
    try {
      return await _c.item(id);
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

  /// Où commencer [item] : là où la chaîne s'est arrêtée (le compte n'est
  /// pas consulté : le Mode Télé a sa propre progression).
  static Duration startOf(Session session, VItem item) =>
      session.channelPosition(item.id) ?? Duration.zero;

  /// Où en est [p] sur la chaîne.
  Future<ChannelPlace> placeOf(ChannelProgram p) async {
    final items = await p.items();
    if (session.channelDone.contains(p.key)) {
      return ChannelPlace(items, items.length);
    }
    final ptr = session.channelNext[p.key];
    if (ptr != null) {
      final i = items.indexWhere((m) => m.id == ptr);
      if (i >= 0) return ChannelPlace(items, i);
    }
    // Versions précédentes : après le dernier vu sur la chaîne.
    final seen = session.channelSeen;
    return ChannelPlace(
      items,
      items.lastIndexWhere((m) => seen.contains(m.id)) + 1,
    );
  }

  /// [item] du programme [programKey] vient de finir : le programme passera
  /// au suivant, ou devient « Vu » si c'était le dernier.
  Future<void> finished(String? programKey, VItem item) async {
    await session.markChannelSeen(item.id);
    if (programKey == null) return;
    final p = (await programs()).where((p) => p.key == programKey).firstOrNull;
    if (p == null) return;
    final items = await p.items();
    final i = items.indexWhere((m) => m.id == item.id);
    if (i < 0) return;
    if (i + 1 < items.length) {
      await session.setChannelNext(p.key, items[i + 1].id);
    } else {
      await session.setChannelDone(p.key, true);
    }
  }

  /// Épisode qui suit [episode] sur la chaîne, donc sans les spéciaux
  /// (null : c'était le dernier).
  Future<VItem?> episodeAfter(VItem episode) async {
    final sid = episode.seriesId;
    if (sid == null) return null;
    final list = [
      for (final e in await _c.episodes(sid))
        if ((e.parentIndexNumber ?? 1) != 0) e,
    ];
    final i = list.indexWhere((e) => e.id == episode.id);
    return i < 0 || i + 1 >= list.length ? null : list[i + 1];
  }

  /// Reste sur la même série : [episode] est terminé et [next] passe tout
  /// de suite, sans tirage au sort.
  Future<void> continueSeries(VItem episode, VItem next) async {
    final key = 'series:${episode.seriesId}';
    await session.markChannelSeen(episode.id);
    await session.setChannelNext(key, next.id);
    await session.setChannelCurrent(next.id, program: key);
  }

  /// À regarder maintenant : ce qui est en cours, sinon un nouveau
  /// programme au hasard.
  Future<VItem?> now() async => await current() ?? await pickNext();

  /// Choisit un nouveau programme au hasard (différent du précédent si
  /// possible) et le mémorise comme « en cours ».
  Future<VItem?> pickNext() async {
    final excluded = session.channelExcluded;
    final done = session.channelDone;
    final checked = [
      for (final p in await this.programs())
        if (!excluded.contains(p.key) && !done.contains(p.key)) p,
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
      final item = (await placeOf(p)).next;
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

    // Tout ce qui est sur le serveur, même déjà vu sur le compte : le Mode
    // Télé a sa propre progression.
    if (wantSeries) {
      for (final s in await _c.allSeries()) {
        out.add(
          ChannelProgram(
            'series:${s.id}',
            () async => [
              for (final e in await _c.episodes(s.id))
                if ((e.parentIndexNumber ?? 1) != 0) e,
            ],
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
        final id = collections[i].id;
        out.add(
          ChannelProgram(
            'collection:$id',
            () => _c.collectionMovies(id),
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
        final films = e.value..sort(_byRelease);
        final single = films.length == 1;
        final film = films.first;
        out.add(
          ChannelProgram(
            single ? 'movie:${film.id}' : 'saga:${e.key}',
            () async => films,
            title: film.name,
            kind: single
                ? (film.productionYear == null
                      ? 'Film'
                      : 'Film · ${film.productionYear}')
                : 'Saga · ${films.length} films',
            item: film,
            films: films.length,
          ),
        );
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
}
