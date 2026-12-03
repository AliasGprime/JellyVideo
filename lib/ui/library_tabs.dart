import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Onglet Accueil : Continuer à regarder, À suivre, derniers ajouts.
class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    return Loader<List<List<VItem>>>(
      load: () => Future.wait([
        client.resume(),
        client.nextUp(),
        client.latest('Movie'),
        client.latest('Series'),
      ]),
      builder: (context, rows, reload) {
        final [resume, nextUp, movies, series] = rows;
        // Un épisode déjà dans « Continuer à regarder » n'est pas répété.
        final resumeIds = {for (final r in resume) r.id};
        final next = nextUp.where((e) => !resumeIds.contains(e.id)).toList();
        if (resume.isEmpty &&
            next.isEmpty &&
            movies.isEmpty &&
            series.isEmpty) {
          return const Center(
            child: Text('Aucun film ni série sur le serveur.'),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => reload(),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (resume.isNotEmpty)
                MediaRow(
                  title: 'Continuer à regarder',
                  items: resume,
                  wide: true,
                ),
              if (next.isNotEmpty)
                MediaRow(title: 'À suivre', items: next, wide: true),
              if (movies.isNotEmpty)
                MediaRow(title: 'Films ajoutés récemment', items: movies),
              if (series.isNotEmpty)
                MediaRow(title: 'Séries ajoutées récemment', items: series),
            ],
          ),
        );
      },
    );
  }
}

const _sorts = {
  'name': 'Titre',
  'added': 'Date d\'ajout',
  'year': 'Année de sortie',
  'rating': 'Note',
};

/// Onglet Films ou Séries : grille d'affiches, tri, filtre « non vus » et
/// barre A-Z.
class LibraryGrid extends StatefulWidget {
  /// Movie ou Series.
  final String type;
  const LibraryGrid({super.key, required this.type});

  @override
  State<LibraryGrid> createState() => _LibraryGridState();
}

class _LibraryGridState extends State<LibraryGrid> {
  String _sort = 'name';
  bool _unplayed = false;

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    final rev = context.select<Session, int>((s) => s.watchRevision);
    final movies = widget.type == 'Movie';
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          MenuAnchor(
            builder: (context, ctl, _) => ActionChip(
              avatar: const Icon(Icons.sort, size: 18),
              label: Text('Tri : ${_sorts[_sort]}'),
              onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
            ),
            menuChildren: [
              for (final e in _sorts.entries)
                MenuItemButton(
                  leadingIcon: Icon(
                    e.key == _sort
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 18,
                  ),
                  onPressed: () => setState(() => _sort = e.key),
                  child: Text(e.value),
                ),
            ],
          ),
          FilterChip(
            label: Text(movies ? 'Non vus seulement' : 'À voir seulement'),
            selected: _unplayed,
            onSelected: (v) => setState(() => _unplayed = v),
          ),
        ],
      ),
    );
    return PagedGrid(
      // Nouveau tri ou filtre, ou lecture terminée : liste rechargée.
      key: ValueKey('$_sort$_unplayed$rev'),
      header: header,
      fetch: (s, l, letter) => movies
          ? client.movies(
              start: s,
              limit: l,
              letter: letter,
              sort: _sort,
              unplayedOnly: _unplayed,
            )
          : client.series(
              start: s,
              limit: l,
              letter: letter,
              sort: _sort,
              unplayedOnly: _unplayed,
            ),
      emptyText: movies ? 'Aucun film.' : 'Aucune série.',
    );
  }
}

/// Onglet Collections.
class CollectionsTab extends StatelessWidget {
  const CollectionsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    return PagedGrid(
      fetch: (s, l, letter) =>
          client.collections(start: s, limit: l, letter: letter),
      emptyText:
          'Aucune collection. Elles se créent dans Jellyfin '
          '(ex. : tous les films d\'une saga).',
    );
  }
}
