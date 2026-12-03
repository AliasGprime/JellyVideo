import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../player/player_screen.dart';
import '../state/channel.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Lance la chaîne : reprend ce qui est en cours, sinon choisit un
/// programme au hasard. [another] : passe tout de suite à autre chose.
Future<void> watchChannel(BuildContext context, {bool another = false}) async {
  final session = context.read<Session>();
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context, rootNavigator: true);
  final channel = Channel(session);
  try {
    final item = another ? await channel.pickNext() : await channel.now();
    if (item == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Plus rien à regarder sur la chaîne.')),
      );
      return;
    }
    await nav.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            PlayerScreen(item: item, start: item.resumePosition, channel: true),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
  session.watchChanged();
}

/// Onglet Chaîne : lecture au hasard, façon chaîne de télé, qui respecte
/// l'ordre des épisodes et des sagas et reprend là où elle s'est arrêtée.
class ChannelTab extends StatefulWidget {
  const ChannelTab({super.key});

  @override
  State<ChannelTab> createState() => _ChannelTabState();
}

class _ChannelTabState extends State<ChannelTab> {
  bool _busy = false;

  Future<void> _run({bool another = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    await watchChannel(context, another: another);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = context.watch<Session>();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Row(
              children: [
                Icon(Icons.live_tv, size: 48, color: theme.colorScheme.primary),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Votre chaîne choisit au hasard une série ou un film. Les '
                    'séries reprennent à l\'épisode où vous en êtes, les sagas '
                    'suivent l\'ordre des films. Si vous arrêtez en cours de '
                    'route, la chaîne reprend au même endroit la prochaine '
                    'fois, puis continue au hasard.',
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Loader<VItem?>(
              key: ValueKey(s.channelCurrent),
              load: () => Channel(s).current(),
              builder: (context, cur, _) => cur == null
                  ? const SizedBox.shrink()
                  : _NowPlaying(item: cur),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 18,
                    ),
                  ),
                  onPressed: _busy ? null : _run,
                  icon: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text(
                    s.channelCurrent == null
                        ? 'Regarder la chaîne'
                        : 'Reprendre la chaîne',
                  ),
                ),
                if (s.channelCurrent != null)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
                    ),
                    onPressed: _busy ? null : () => _run(another: true),
                    icon: const Icon(Icons.shuffle),
                    label: const Text('Autre programme'),
                  ),
              ],
            ),
            const SizedBox(height: 32),
            Text('Au programme', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  avatar: const Icon(Icons.movie, size: 18),
                  label: const Text('Films'),
                  selected: s.channelMovies,
                  // Au moins un des deux reste coché.
                  onSelected: (v) => (v || s.channelSeries)
                      ? s.setChannelKinds(movies: v)
                      : null,
                ),
                FilterChip(
                  avatar: const Icon(Icons.tv, size: 18),
                  label: const Text('Séries'),
                  selected: s.channelSeries,
                  onSelected: (v) => (v || s.channelMovies)
                      ? s.setChannelKinds(series: v)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Seuls les films et les séries qui ne sont pas entièrement vus '
              'passent sur la chaîne.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// « En ce moment sur la chaîne » : le programme commencé.
class _NowPlaying extends StatelessWidget {
  final VItem item;
  const _NowPlaying({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = item.isEpisode ? (item.seriesName ?? item.name) : item.name;
    final sub = item.isEpisode
        ? '${item.episodeCode} — ${item.name}'
        : item.subtitleLine;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => watchChannel(context),
        child: Row(
          children: [
            SizedBox(width: 240, child: _Thumb(item: item)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'En ce moment sur la chaîne',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(title, style: theme.textTheme.titleLarge),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (item.canResume)
                    Text(
                      'Reprise à ${formatClock(item.resumePosition)}',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  final VItem item;
  const _Thumb({required this.item});

  @override
  Widget build(BuildContext context) {
    final (id, type) = WideCard.imageFor(item);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetImage(itemId: id, type: type, maxWidth: 500),
          if (item.progress != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: LinearProgressIndicator(
                value: item.progress,
                minHeight: 4,
                backgroundColor: Colors.black54,
              ),
            ),
          const Center(
            child: Icon(Icons.play_circle, size: 56, color: Colors.white),
          ),
        ],
      ),
    );
  }
}
