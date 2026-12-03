import 'dart:math';

import '../api/jellyfin_client.dart';
import '../models.dart';
import 'saga.dart';
import 'session.dart';

/// Une émission possible de la chaîne : une série, une collection (saga de
/// films, vue dans l'ordre de sortie) ou un film seul.
class _Program {
  /// « series:ID », « collection:ID » ou « movie:ID ».
  final String key;
  final Future<VItem?> Function() nextItem;
  const _Program(this.key, this.nextItem);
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
    try {
      final it = await _c.item(id);
      if (it.played) {
        await session.setChannelCurrent(null);
        return null;
      }
      return it;
    } catch (_) {
      return null;
    }
  }

  /// À regarder maintenant : ce qui est en cours, sinon un nouveau
  /// programme au hasard.
  Future<VItem?> now() async => await current() ?? await pickNext();

  /// Choisit un nouveau programme au hasard (différent du précédent si
  /// possible) et le mémorise comme « en cours ».
  Future<VItem?> pickNext() async {
    final programs = await _programs();
    if (programs.isEmpty) return null;
    final last = session.channelProgram;
    final pool = programs.length > 1
        ? programs.where((p) => p.key != last).toList()
        : programs;
    pool.shuffle(_rand);
    // Quelques essais : un programme peut ne plus rien avoir à montrer.
    for (final p in pool.take(8)) {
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
  static List<_Program>? _cache;
  static String _cacheKey = '';
  static DateTime _cacheTime = DateTime(2000);

  Future<List<_Program>> _programs() async {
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

  Future<List<_Program>> _buildPrograms() async {
    final wantMovies = session.channelMovies;
    final wantSeries = session.channelSeries || !wantMovies;
    final out = <_Program>[];

    if (wantSeries) {
      for (final s in await _c.unplayedSeries()) {
        out.add(_Program('series:${s.id}', () => _nextEpisode(s.id)));
      }
    }

    if (wantMovies) {
      final unplayed = await _c.unplayedMovies();
      final unplayedIds = {for (final m in unplayed) m.id};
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
          _Program(
            'collection:${collections[i].id}',
            () async =>
                _firstUnwatched(await _c.collectionMovies(collections[i].id)),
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
          final id = films.first.id;
          out.add(_Program('movie:$id', () async => _c.item(id)));
        } else {
          final ids = (films..sort(_byRelease)).map((m) => m.id).toList();
          out.add(
            _Program('saga:${e.key}', () async {
              // État « vu » à jour, dans l'ordre de sortie.
              for (final id in ids) {
                final m = await _c.item(id);
                if (!m.played) return m;
              }
              return null;
            }),
          );
        }
      }
    }
    return out;
  }

  static int _byRelease(VItem a, VItem b) {
    final y = (a.productionYear ?? 9999).compareTo(b.productionYear ?? 9999);
    return y != 0 ? y : a.name.compareTo(b.name);
  }

  /// Premier film non vu d'une saga (dans l'ordre de sortie).
  static VItem? _firstUnwatched(List<VItem> movies) {
    for (final m in movies) {
      if (!m.played) return m;
    }
    return null;
  }

  /// Épisode où vous en êtes dans une série : celui commencé, sinon le
  /// suivant du dernier vu, sinon le premier épisode non vu (hors
  /// épisodes spéciaux).
  Future<VItem?> _nextEpisode(String seriesId) async {
    final next = await _c.nextUp(seriesId: seriesId, limit: 1);
    if (next.isNotEmpty) return next.first;
    final eps = await _c.episodes(seriesId);
    for (final e in eps) {
      if ((e.parentIndexNumber ?? 1) == 0) continue;
      if (!e.played) return e;
    }
    return null;
  }
}
