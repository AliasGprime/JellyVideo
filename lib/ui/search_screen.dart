import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Recherche de films, séries, épisodes et collections.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();
  Timer? _debounce;
  List<VItem>? _results;
  Object? _error;
  bool _loading = false;
  int _gen = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(v));
  }

  Future<void> _search(String term) async {
    final t = term.trim();
    final gen = ++_gen;
    if (t.isEmpty) {
      setState(() {
        _results = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await context.read<Session>().client!.search(t);
      if (!mounted || gen != _gen) return;
      setState(() {
        _results = r;
        _error = null;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _text,
          autofocus: true,
          onChanged: _onChanged,
          onSubmitted: _search,
          decoration: const InputDecoration(
            hintText: 'Film, série, épisode…',
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (_text.text.isNotEmpty)
            IconButton(
              tooltip: 'Effacer',
              icon: const Icon(Icons.clear),
              onPressed: () {
                _text.clear();
                _search('');
              },
            ),
        ],
        bottom: _loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_error != null) {
      return ErrorRetry(error: _error!, onRetry: () => _search(_text.text));
    }
    final r = _results;
    if (r == null) {
      return const Center(child: Text('Tapez un titre pour chercher.'));
    }
    if (r.isEmpty) return const Center(child: Text('Aucun résultat.'));
    final groups = <String, List<VItem>>{
      'Films': r.where((i) => i.isMovie).toList(),
      'Séries': r.where((i) => i.isSeries).toList(),
      'Collections': r.where((i) => i.isCollection).toList(),
      'Épisodes': r.where((i) => i.isEpisode).toList(),
    };
    return CustomScrollView(
      slivers: [
        for (final g in groups.entries)
          if (g.value.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  g.key,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: SliverGrid(
                gridDelegate: g.key == 'Épisodes'
                    ? const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 300,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: 1.35,
                      )
                    : posterGridDelegate,
                delegate: SliverChildBuilderDelegate(
                  (c, i) => g.key == 'Épisodes'
                      ? WideCard(item: g.value[i])
                      : PosterCard(item: g.value[i]),
                  childCount: g.value.length,
                ),
              ),
            ),
          ],
      ],
    );
  }
}
