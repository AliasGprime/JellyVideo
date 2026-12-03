import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../player/player_screen.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Lance la lecture d'un film ou d'un épisode (plein écran de l'onglet).
/// [fromStart] : ignore la position de reprise.
Future<void> playItem(
  BuildContext context,
  VItem item, {
  bool fromStart = false,
}) async {
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PlayerScreen(
        item: item,
        start: fromStart ? Duration.zero : item.resumePosition,
      ),
    ),
  );
  if (context.mounted) context.read<Session>().watchChanged();
}

/// Fiche d'un film ou d'un épisode : image, résumé, boutons de lecture.
class ItemScreen extends StatelessWidget {
  final String itemId;
  final String title;
  const ItemScreen({super.key, required this.itemId, required this.title});

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client!;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Loader<VItem>(
        load: () => client.item(itemId),
        builder: (context, item, reload) =>
            ItemDetails(item: item, onChanged: reload),
      ),
    );
  }
}

class ItemDetails extends StatelessWidget {
  final VItem item;
  final VoidCallback onChanged;
  const ItemDetails({super.key, required this.item, required this.onChanged});

  Future<void> _toggle(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      onChanged();
      if (context.mounted) context.read<Session>().watchChanged();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final client = context.read<Session>().client!;
    final (bgId, bgType) = item.hasBackdrop
        ? (item.id, 'Backdrop')
        : WideCard.imageFor(item);
    final facts = [
      if (item.isEpisode && item.seriesName != null) item.seriesName!,
      if (item.isEpisode) item.episodeCode,
      if (item.productionYear != null) '${item.productionYear}',
      if (item.runTime != null) formatRuntime(item.runTime!),
      ?item.officialRating,
      if (item.communityRating != null)
        '★ ${item.communityRating!.toStringAsFixed(1)}',
    ].where((s) => s.isNotEmpty).toList();

    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 700;
        final poster = SizedBox(
          width: wide ? 220 : 140,
          child: AspectRatio(
            aspectRatio: item.isEpisode ? 16 / 9 : 2 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: NetImage(
                itemId: item.isEpisode ? item.id : item.posterId,
                maxWidth: 500,
              ),
            ),
          ),
        );
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.name, style: theme.textTheme.headlineMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in facts)
                  Chip(label: Text(f), visualDensity: VisualDensity.compact),
              ],
            ),
            if (item.genres.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(item.genres.join(' · '), style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () => playItem(context, item),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    item.canResume
                        ? 'Reprendre à ${formatClock(item.resumePosition)}'
                        : 'Lire',
                  ),
                ),
                if (item.canResume)
                  FilledButton.tonalIcon(
                    onPressed: () => playItem(context, item, fromStart: true),
                    icon: const Icon(Icons.replay),
                    label: const Text('Depuis le début'),
                  ),
                IconButton.outlined(
                  tooltip: item.played ? 'Marquer comme non vu' : 'Marquer comme vu',
                  isSelected: item.played,
                  onPressed: () => _toggle(
                    context,
                    () => client.setPlayed(item.id, !item.played),
                  ),
                  icon: const Icon(Icons.check),
                ),
                IconButton.outlined(
                  tooltip: item.isFavorite
                      ? 'Retirer des favoris'
                      : 'Ajouter aux favoris',
                  isSelected: item.isFavorite,
                  onPressed: () => _toggle(
                    context,
                    () => client.setFavorite(item.id, !item.isFavorite),
                  ),
                  icon: Icon(
                    item.isFavorite ? Icons.favorite : Icons.favorite_border,
                  ),
                ),
                if (item.isEpisode && item.seriesId != null)
                  TextButton.icon(
                    onPressed: () => openItem(
                      context,
                      VItem(
                        id: item.seriesId!,
                        name: item.seriesName ?? '',
                        type: 'Series',
                      ),
                    ),
                    icon: const Icon(Icons.tv),
                    label: const Text('Voir la série'),
                  ),
              ],
            ),
            if (item.progress != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: 320,
                child: LinearProgressIndicator(
                  value: item.progress,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
            if ((item.overview ?? '').isNotEmpty) ...[
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: Text(
                  item.overview!,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ],
          ],
        );
        return ListView(
          children: [
            Backdrop(itemId: bgId, type: bgType),
            Transform.translate(
              offset: const Offset(0, -60),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          poster,
                          const SizedBox(width: 24),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 70),
                              child: info,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [poster, const SizedBox(height: 16), info],
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Image de fond en haut d'une fiche, fondue vers la couleur de la page.
class Backdrop extends StatelessWidget {
  final String? itemId;
  final String type;
  const Backdrop({super.key, required this.itemId, this.type = 'Backdrop'});

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).colorScheme.surface;
    return SizedBox(
      height: 300,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetImage(itemId: itemId, type: type, maxWidth: 1600),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [bg.withValues(alpha: 0.1), bg],
                stops: const [0.4, 1],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
