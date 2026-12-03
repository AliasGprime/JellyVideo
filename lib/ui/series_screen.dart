import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/session.dart';
import 'item_screen.dart';
import 'widgets.dart';

/// Page d'une série : fiche, bouton « Lire la suite », saisons et épisodes.
class SeriesScreen extends StatelessWidget {
  final String seriesId;
  final String title;

  /// Saison à ouvrir (sinon : celle de l'épisode à suivre, ou la première).
  final String? seasonId;
  const SeriesScreen({
    super.key,
    required this.seriesId,
    required this.title,
    this.seasonId,
  });

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Loader<(VItem, List<VItem>, VItem?)>(
        load: () async {
          final r = await Future.wait([
            client.item(seriesId),
            client.seasons(seriesId),
            client.nextUp(seriesId: seriesId, limit: 1),
          ]);
          final next = r[2] as List<VItem>;
          return (
            r[0] as VItem,
            r[1] as List<VItem>,
            next.isEmpty ? null : next.first,
          );
        },
        builder: (context, d, reload) => _SeriesBody(
          series: d.$1,
          seasons: d.$2,
          next: d.$3,
          initialSeason: seasonId,
          onChanged: reload,
        ),
      ),
    );
  }
}

class _SeriesBody extends StatefulWidget {
  final VItem series;
  final List<VItem> seasons;
  final VItem? next;
  final String? initialSeason;
  final VoidCallback onChanged;
  const _SeriesBody({
    required this.series,
    required this.seasons,
    required this.next,
    required this.initialSeason,
    required this.onChanged,
  });

  @override
  State<_SeriesBody> createState() => _SeriesBodyState();
}

class _SeriesBodyState extends State<_SeriesBody> {
  late String? _season =
      widget.initialSeason ??
      widget.next?.seasonId ??
      (widget.seasons.isEmpty ? null : widget.seasons.first.id);

  Future<void> _togglePlayed() async {
    final messenger = ScaffoldMessenger.of(context);
    final session = context.read<Session>();
    try {
      await session.client!.setPlayed(widget.series.id, !widget.series.played);
      widget.onChanged();
      session.watchChanged();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.series;
    final next = widget.next;
    final client = context.read<Session>().client!;
    final facts = [
      s.subtitleLine,
      ?s.officialRating,
      if (s.communityRating != null)
        '★ ${s.communityRating!.toStringAsFixed(1)}',
      if (widget.seasons.isNotEmpty)
        widget.seasons.length == 1
            ? '1 saison'
            : '${widget.seasons.length} saisons',
    ].where((x) => x.isNotEmpty).toList();
    return CustomScrollView(
      slivers: [
        // Fond et fiche dans le même bloc : la fiche se dessine par-dessus.
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Backdrop(
                itemId: s.hasBackdrop ? s.id : s.posterId,
                type: s.hasBackdrop ? 'Backdrop' : 'Primary',
              ),
              Transform.translate(
                offset: const Offset(0, -40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final f in facts)
                            Chip(
                              label: Text(f),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                      if (s.genres.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(s.genres.join(' · ')),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          if (next != null)
                            FilledButton.icon(
                              onPressed: () => playItem(context, next),
                              icon: const Icon(Icons.play_arrow),
                              label: Text(
                                '${next.canResume ? 'Reprendre' : 'Lire'} '
                                '${next.episodeCode}',
                              ),
                            ),
                          IconButton.outlined(
                            tooltip: s.played
                                ? 'Marquer la série comme non vue'
                                : 'Marquer toute la série comme vue',
                            isSelected: s.played,
                            onPressed: _togglePlayed,
                            icon: const Icon(Icons.check),
                          ),
                        ],
                      ),
                      if ((s.overview ?? '').isNotEmpty) ...[
                        const SizedBox(height: 16),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 800),
                          child: Text(
                            s.overview!,
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      if (widget.seasons.length > 1)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final season in widget.seasons)
                              ChoiceChip(
                                label: Text(season.name),
                                selected: season.id == _season,
                                avatar: season.played
                                    ? const Icon(Icons.check, size: 18)
                                    : null,
                                onSelected: (_) =>
                                    setState(() => _season = season.id),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_season != null)
          _EpisodeList(
            key: ValueKey(_season),
            load: () => client.episodes(s.id, seasonId: _season),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}

/// Épisodes d'une saison : vignette, titre, durée, résumé.
class _EpisodeList extends StatelessWidget {
  final Future<List<VItem>> Function() load;
  const _EpisodeList({super.key, required this.load});

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Loader<List<VItem>>(
        load: load,
        builder: (context, eps, _) {
          if (eps.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Aucun épisode.'),
            );
          }
          return Column(
            children: [for (final e in eps) EpisodeTile(episode: e)],
          );
        },
      ),
    );
  }
}

class EpisodeTile extends StatelessWidget {
  final VItem episode;
  const EpisodeTile({super.key, required this.episode});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = episode;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return InkWell(
      onTap: () => openItem(context, e),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: narrow ? 140 : 220,
              child: Stack(
                children: [
                  WideCardImage(item: e),
                  Positioned.fill(
                    child: Center(
                      child: IconButton.filled(
                        tooltip: 'Lire',
                        onPressed: () => playItem(context, e),
                        icon: const Icon(Icons.play_arrow),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${e.indexNumber ?? ''}. ${e.name}',
                          style: theme.textTheme.titleMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (e.played)
                        Icon(
                          Icons.check_circle,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                    ],
                  ),
                  if (e.runTime != null)
                    Text(
                      formatRuntime(e.runTime!),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (!narrow && (e.overview ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      e.overview!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vignette 16:9 seule (sans texte), avec la barre de progression.
class WideCardImage extends StatelessWidget {
  final VItem item;
  const WideCardImage({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final (id, type) = WideCard.imageFor(item);
    final p = item.progress;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            NetImage(itemId: id, type: type, maxWidth: 500),
            if (p != null)
              Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  value: p,
                  minHeight: 4,
                  backgroundColor: Colors.black54,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
