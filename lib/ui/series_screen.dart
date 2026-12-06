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
                      const SizedBox(height: 16),
                      _SeriesTracks(seriesId: s.id),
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

/// Langue audio et sous-titres pour toute la série : appliqués à chaque
/// épisode (les mêmes réglages que ceux choisis dans le lecteur).
class _SeriesTracks extends StatefulWidget {
  final String seriesId;
  const _SeriesTracks({required this.seriesId});

  @override
  State<_SeriesTracks> createState() => _SeriesTracksState();
}

class _SeriesTracksState extends State<_SeriesTracks> {
  late final Future<List<MediaStream>> _streams = context
      .read<Session>()
      .client!
      .seriesStreams(widget.seriesId);

  static const _names = {
    'fra': 'Français',
    'fre': 'Français',
    'eng': 'Anglais',
    'spa': 'Espagnol',
    'deu': 'Allemand',
    'ger': 'Allemand',
    'ita': 'Italien',
    'jpn': 'Japonais',
    'por': 'Portugais',
    'rus': 'Russe',
    'nld': 'Néerlandais',
    'dut': 'Néerlandais',
    'chi': 'Chinois',
    'zho': 'Chinois',
    'kor': 'Coréen',
    'ara': 'Arabe',
    'pol': 'Polonais',
    'swe': 'Suédois',
    'dan': 'Danois',
    'nor': 'Norvégien',
    'fin': 'Finnois',
    'tur': 'Turc',
    'heb': 'Hébreu',
    'hin': 'Hindi',
  };

  /// Nom affiché d'une piste : la langue, sinon son titre.
  static String _name(MediaStream st) {
    final l = st.language;
    if (l != null && l != 'und') return _names[l] ?? l;
    return st.displayTitle ?? st.title ?? 'Inconnue';
  }

  /// Clé d'une piste : la langue, sinon son titre.
  static String _id(MediaStream st) {
    final l = st.language;
    return l != null && l != 'und' ? 'l:$l' : 't:${st.displayTitle ?? ''}';
  }

  Future<void> _save(Map<String, dynamic> Function(Map<String, dynamic>) f) {
    final s = context.read<Session>();
    final pref = Map<String, dynamic>.of(
      s.trackPref(widget.seriesId) ?? const {},
    );
    final out = f(pref);
    setState(() {});
    return s.setTrackPref(widget.seriesId, out);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final theme = Theme.of(context);
    return FutureBuilder<List<MediaStream>>(
      future: _streams,
      builder: (context, snap) {
        final streams = snap.data;
        if (streams == null) return const SizedBox.shrink();
        // Une entrée par langue (et sous-titres forcés à part).
        final audio = <String, String>{};
        final subs = <String, String>{};
        for (final st in streams) {
          if (st.type == 'Audio') {
            audio.putIfAbsent(_id(st), () => _name(st));
          } else if (st.type == 'Subtitle') {
            final key = '${_id(st)}|${st.isForced ? 1 : 0}';
            subs.putIfAbsent(
              key,
              () => st.isForced ? '${_name(st)} (forcés)' : _name(st),
            );
          }
        }
        if (audio.length < 2 && subs.isEmpty) return const SizedBox.shrink();

        final pref = s.trackPref(widget.seriesId) ?? const {};
        String? keyOf(String? lang, String? title) => lang != null
            ? 'l:$lang'
            : title != null
            ? 't:$title'
            : null;
        var audioValue = keyOf(pref['a'] as String?, pref['at'] as String?);
        if (!audio.containsKey(audioValue)) audioValue = null;
        String? subValue;
        if (pref['s'] == 'off') {
          subValue = 'off';
        } else {
          final k = keyOf(pref['s'] as String?, pref['st'] as String?);
          if (k != null) {
            final forced = pref['sf'] == true ? 1 : 0;
            subValue = subs.containsKey('$k|$forced')
                ? '$k|$forced'
                : subs.keys.where((x) => x.startsWith('$k|')).firstOrNull;
          }
        }

        Widget menu<T>({
          required IconData icon,
          required String label,
          required T? value,
          required List<DropdownMenuItem<T?>> items,
          required ValueChanged<T?> onChanged,
        }) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 8),
            Text('$label : ', style: theme.textTheme.bodyMedium),
            DropdownButton<T?>(
              value: value,
              items: items,
              onChanged: onChanged,
            ),
          ],
        );

        return Wrap(
          spacing: 24,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (audio.length > 1)
              menu<String>(
                icon: Icons.music_note,
                label: 'Audio',
                value: audioValue,
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Automatique'),
                  ),
                  for (final e in audio.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => _save((p) {
                  p.remove('a');
                  p.remove('at');
                  if (v != null) {
                    v.startsWith('l:')
                        ? p['a'] = v.substring(2)
                        : p['at'] = v.substring(2);
                  }
                  return p;
                }),
              ),
            menu<String>(
              icon: Icons.subtitles,
              label: 'Sous-titres',
              value: subValue,
              items: [
                const DropdownMenuItem(value: null, child: Text('Automatique')),
                const DropdownMenuItem(value: 'off', child: Text('Aucun')),
                for (final e in subs.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => _save((p) {
                p.remove('s');
                p.remove('st');
                p.remove('sf');
                if (v == 'off') {
                  p['s'] = 'off';
                } else if (v != null) {
                  final parts = v.split('|');
                  final k = parts.first;
                  k.startsWith('l:')
                      ? p['s'] = k.substring(2)
                      : p['st'] = k.substring(2);
                  p['sf'] = parts.last == '1';
                }
                return p;
              }),
            ),
          ],
        );
      },
    );
  }
}
