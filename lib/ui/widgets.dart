import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/session.dart';
import 'collection_screen.dart';
import 'item_screen.dart';
import 'series_screen.dart';

/// Ouvre la bonne page pour un élément (fiche, série, collection).
void openItem(BuildContext context, VItem item) {
  final Widget page;
  if (item.isSeries) {
    page = SeriesScreen(seriesId: item.id, title: item.name);
  } else if (item.isSeason && item.seriesId != null) {
    page = SeriesScreen(
      seriesId: item.seriesId!,
      title: item.seriesName ?? item.name,
      seasonId: item.id,
    );
  } else if (item.isCollection) {
    page = CollectionScreen(collection: item);
  } else {
    page = ItemScreen(itemId: item.id, title: item.name);
  }
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// Image du serveur avec un fond et une icône de secours.
class NetImage extends StatelessWidget {
  final String? itemId;
  final String type;
  final int maxWidth;
  final IconData fallback;
  final BoxFit fit;

  const NetImage({
    super.key,
    required this.itemId,
    this.type = 'Primary',
    this.maxWidth = 400,
    this.fallback = Icons.movie,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client;
    final url = client?.imageUrl(itemId, type: type, maxWidth: maxWidth);
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(fallback, size: 40, color: scheme.onSurfaceVariant),
      ),
    );
    if (url == null) return placeholder;
    return Image.network(
      url,
      fit: fit,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => placeholder,
      frameBuilder: (_, child, frame, sync) =>
          frame == null && !sync ? placeholder : child,
    );
  }
}

/// Petits repères sur une image : « vu » (coche) ou nombre d'épisodes non
/// vus, et barre de progression en bas.
class _Badges extends StatelessWidget {
  final VItem item;
  const _Badges({required this.item});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final unplayed = item.unplayedItemCount;
    final progress = item.progress;
    return Stack(
      children: [
        if (item.played || (unplayed != null && unplayed > 0))
          Positioned(
            top: 6,
            right: 6,
            child: Container(
              constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: item.played
                  ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
                  : Text(
                      '$unplayed',
                      style: TextStyle(
                        color: scheme.onPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        if (progress != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: Colors.black54,
            ),
          ),
      ],
    );
  }
}

/// Au survol de la souris : bouton Lecture au centre de l'image, qui lance
/// la vidéo directement (reprise s'il y a lieu), sans passer par la fiche.
class _HoverPlay extends StatefulWidget {
  final VItem item;
  const _HoverPlay({required this.item});

  @override
  State<_HoverPlay> createState() => _HoverPlayState();
}

class _HoverPlayState extends State<_HoverPlay> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    return Positioned.fill(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: AnimatedOpacity(
          opacity: _hover ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: IgnorePointer(
            ignoring: !_hover,
            child: ColoredBox(
              color: Colors.black26,
              child: Center(
                child: IconButton.filled(
                  tooltip: i.canResume
                      ? 'Reprendre à ${formatClock(i.resumePosition)}'
                      : 'Lire',
                  iconSize: 32,
                  onPressed: () => playItem(context, i),
                  icon: const Icon(Icons.play_arrow),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Carte « affiche » (verticale 2:3) pour les grilles de films et séries.
class PosterCard extends StatelessWidget {
  final VItem item;
  const PosterCard({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sub = item.isEpisode ? item.episodeCode : item.subtitleLine;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => openItem(context, item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NetImage(
                    itemId: item.posterId,
                    fallback: item.isSeries
                        ? Icons.tv
                        : item.isCollection
                        ? Icons.video_library
                        : Icons.movie,
                  ),
                  _Badges(item: item),
                  if (item.playable) _HoverPlay(item: item),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.isEpisode ? (item.seriesName ?? item.name) : item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Carte large (16:9) : « Continuer à regarder », « À suivre », épisodes.
class WideCard extends StatelessWidget {
  final VItem item;
  final VoidCallback? onTap;
  const WideCard({super.key, required this.item, this.onTap});

  /// Image horizontale : vignette de l'épisode, sinon image de fond.
  static (String?, String) imageFor(VItem i) {
    if (i.isEpisode && i.hasPrimary) return (i.id, 'Primary');
    if (i.hasThumb) return (i.id, 'Thumb');
    if (i.parentThumbItemId != null) return (i.parentThumbItemId, 'Thumb');
    if (i.hasBackdrop) return (i.id, 'Backdrop');
    if (i.parentBackdropItemId != null) {
      return (i.parentBackdropItemId, 'Backdrop');
    }
    return (i.posterId, 'Primary');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (id, type) = imageFor(item);
    final title = item.isEpisode ? (item.seriesName ?? item.name) : item.name;
    final sub = item.isEpisode
        ? [item.episodeCode, item.name].where((s) => s.isNotEmpty).join(' — ')
        : item.subtitleLine;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap ?? () => openItem(context, item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NetImage(itemId: id, type: type, maxWidth: 500),
                  _Badges(item: item),
                  if (item.playable) _HoverPlay(item: item),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          if (item.isEpisode && item.seriesId != null)
            // Le nom de la série ouvre la série ; le reste, l'épisode.
            _SeriesLink(item: item, style: theme.textTheme.titleSmall)
          else
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Nom de la série sous une carte d'épisode : ouvre la page de la série.
class _SeriesLink extends StatefulWidget {
  final VItem item;
  final TextStyle? style;
  const _SeriesLink({required this.item, this.style});

  @override
  State<_SeriesLink> createState() => _SeriesLinkState();
}

class _SeriesLinkState extends State<_SeriesLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    final name = i.seriesName ?? i.name;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openItem(
          context,
          VItem(id: i.seriesId!, name: name, type: 'Series'),
        ),
        child: Tooltip(
          message: 'Voir la série',
          waitDuration: const Duration(milliseconds: 600),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: widget.style?.copyWith(
              decoration: _hover ? TextDecoration.underline : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Liste qui charge la bibliothèque par pages au fil du défilement, en
/// grille d'affiches, avec la barre A-Z à droite.
class PagedGrid extends StatefulWidget {
  final Future<ItemsPage> Function(int start, int limit, String? letter) fetch;
  final Widget? header;
  final String emptyText;
  final bool alphabet;

  const PagedGrid({
    super.key,
    required this.fetch,
    this.header,
    this.emptyText = 'Rien ici pour l\'instant.',
    this.alphabet = true,
  });

  @override
  State<PagedGrid> createState() => _PagedGridState();
}

class _PagedGridState extends State<PagedGrid>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 100;
  final List<VItem> _items = [];
  int _total = -1;
  bool _loading = false;
  Object? _error;
  String? _letter;
  int _generation = 0;
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get _hasMore => _total < 0 || _items.length < _total;

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    final gen = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.fetch(_items.length, _pageSize, _letter);
      if (!mounted || gen != _generation) return;
      setState(() {
        _items.addAll(page.items);
        _total = page.items.isEmpty ? _items.length : page.total;
      });
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _error = e);
    } finally {
      if (mounted && gen == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _generation++;
      _loading = false;
      _items.clear();
      _total = -1;
    });
    await _loadMore();
  }

  void _pickLetter(String letter) {
    _letter = _letter == letter ? null : letter;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final list = _buildList(context);
    if (!widget.alphabet) return list;
    return Row(
      children: [
        Expanded(child: list),
        LetterBar(selected: _letter, onPick: _pickLetter),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    if (_items.isEmpty) {
      Widget body;
      if (_error != null) {
        body = ErrorRetry(error: _error!, onRetry: _refresh);
      } else if (_loading) {
        body = const Center(child: CircularProgressIndicator());
      } else {
        body = Center(
          child: Text(
            _letter == null
                ? widget.emptyText
                : _letter == '#'
                ? 'Rien qui commence par un chiffre ou un symbole.'
                : 'Rien qui commence par « $_letter ».',
          ),
        );
      }
      return Column(
        children: [
          ?widget.header,
          Expanded(child: body),
        ],
      );
    }
    final footer = _hasMore
        ? const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        : const SizedBox(height: 16);

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 800) _loadMore();
        return false;
      },
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.header != null) SliverToBoxAdapter(child: widget.header),
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverGrid(
                gridDelegate: posterGridDelegate,
                delegate: SliverChildBuilderDelegate(
                  (c, i) => PosterCard(item: _items[i]),
                  childCount: _items.length,
                ),
              ),
            ),
            SliverToBoxAdapter(child: footer),
          ],
        ),
      ),
    );
  }
}

/// Grille d'affiches : environ 170 px de large, affiche 2:3 et deux lignes
/// de texte.
const posterGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 180,
  mainAxisSpacing: 16,
  crossAxisSpacing: 12,
  childAspectRatio: 0.54,
);

const _letters = [
  '#',
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
];

/// Barre verticale # A … Z : un clic filtre la liste sur cette lettre, un
/// 2e clic sur la même lettre réaffiche tout.
class LetterBar extends StatelessWidget {
  final String? selected;
  final ValueChanged<String> onPick;
  const LetterBar({super.key, required this.selected, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 30,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            for (final l in _letters)
              Expanded(
                child: Tooltip(
                  message: l == selected
                      ? 'Tout afficher'
                      : l == '#'
                      ? 'Chiffres et symboles'
                      : 'Commence par $l',
                  waitDuration: const Duration(milliseconds: 600),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onPick(l),
                    child: Center(
                      child: Container(
                        width: 24,
                        constraints: const BoxConstraints(maxHeight: 24),
                        decoration: l == selected
                            ? BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              )
                            : null,
                        alignment: Alignment.center,
                        child: FittedBox(
                          child: Text(
                            l,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: l == selected
                                  ? scheme.onPrimary
                                  : selected == null
                                  ? scheme.onSurfaceVariant
                                  : scheme.onSurfaceVariant.withValues(
                                      alpha: 0.6,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Plusieurs listes dans un même onglet, choisies par des boutons en haut.
class SegmentedPages extends StatefulWidget {
  final List<String> labels;
  final List<IconData> icons;
  final List<Widget> children;
  const SegmentedPages({
    super.key,
    required this.labels,
    required this.icons,
    required this.children,
  });

  @override
  State<SegmentedPages> createState() => _SegmentedPagesState();
}

class _SegmentedPagesState extends State<SegmentedPages> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                for (var i = 0; i < widget.labels.length; i++)
                  ButtonSegment(
                    value: i,
                    icon: Icon(widget.icons[i]),
                    label: Text(widget.labels[i]),
                  ),
              ],
              selected: {_i},
              onSelectionChanged: (s) => setState(() => _i = s.first),
            ),
          ),
        ),
        Expanded(
          child: IndexedStack(index: _i, children: widget.children),
        ),
      ],
    );
  }
}

class ErrorRetry extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  const ErrorRetry({super.key, required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Réessayer')),
          ],
        ),
      ),
    );
  }
}

/// Charge une donnée une fois et l'affiche ; se recharge quand l'état
/// « vu / en cours » change (après une lecture).
class Loader<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload)
  builder;
  const Loader({super.key, required this.load, required this.builder});

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();
  T? _last;
  bool _hasLast = false;
  late int _rev = context.read<Session>().watchRevision;

  void _reload() => setState(() => _future = widget.load());

  @override
  Widget build(BuildContext context) {
    final rev = context.select<Session, int>((s) => s.watchRevision);
    if (rev != _rev) {
      _rev = rev;
      _future = widget.load();
    }
    return FutureBuilder<T>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError && !_hasLast) {
          return ErrorRetry(error: snap.error!, onRetry: _reload);
        }
        // Une réponse « null » est une vraie réponse (ex. : rien en cours).
        if (snap.connectionState == ConnectionState.done && !snap.hasError) {
          _last = snap.data;
          _hasLast = true;
        }
        if (!_hasLast) {
          return const Center(child: CircularProgressIndicator());
        }
        return widget.builder(context, _last as T, _reload);
      },
    );
  }
}

/// Rangée horizontale de cartes (page d'accueil), avec flèches sur
/// ordinateur.
class MediaRow extends StatefulWidget {
  final String title;
  final List<VItem> items;
  final bool wide;
  const MediaRow({
    super.key,
    required this.title,
    required this.items,
    this.wide = false,
  });

  @override
  State<MediaRow> createState() => _MediaRowState();
}

class _MediaRowState extends State<MediaRow> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _page(int dir) {
    if (!_scroll.hasClients) return;
    final w = _scroll.position.viewportDimension * 0.8;
    _scroll.animateTo(
      (_scroll.offset + dir * w).clamp(0, _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wide ? 280.0 : 150.0;
    final h = widget.wide ? w * 9 / 16 + 48 : w * 1.5 + 48;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Précédents',
                onPressed: () => _page(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Suivants',
                onPressed: () => _page(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        SizedBox(
          height: h,
          child: ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (c, i) => SizedBox(
              width: w,
              child: widget.wide
                  ? WideCard(item: widget.items[i])
                  : PosterCard(item: widget.items[i]),
            ),
          ),
        ),
      ],
    );
  }
}
