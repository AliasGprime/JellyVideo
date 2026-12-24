import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../player/player_screen.dart';
import '../state/channel.dart';
import '../state/session.dart';
import 'widgets.dart';

/// Lance le Mode Télé : reprend ce qui est en cours, sinon choisit un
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
        const SnackBar(content: Text('Plus rien à regarder en Mode Télé.')),
      );
      return;
    }
    await nav.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PlayerScreen(
          item: item,
          start: Channel.startOf(session, item),
          channel: true,
        ),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
  session.watchChanged();
}

/// Onglet Mode Télé : lecture au hasard, façon chaîne de télé, qui respecte
/// l'ordre des épisodes et des sagas et reprend là où elle s'est arrêtée.
class ChannelTab extends StatefulWidget {
  const ChannelTab({super.key});

  @override
  State<ChannelTab> createState() => _ChannelTabState();
}

class _ChannelTabState extends State<ChannelTab> {
  bool _busy = false;

  /// Liste des programmes affichée (cachée au départ).
  bool _showList = false;

  /// Listes Séries et Films (fermées au départ).
  bool _openSeries = false;
  bool _openFilms = false;
  String _query = '';

  /// Liste des programmes, rechargée quand Films / Séries change.
  Future<List<ChannelProgram>>? _programs;
  String _programsKey = '';

  Future<void> _run({bool another = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    await watchChannel(context, another: another);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reset() async {
    final session = context.read<Session>();
    final name =
        session.channelPresets
            .where((p) => p.id == session.channelPreset)
            .firstOrNull
            ?.name ??
        _Presets._global;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remettre le Mode Télé à zéro ?'),
        content: Text(
          'Dans le préréglage « $name », le Mode Télé oublie ce qu\'il vous a '
          'déjà montré : tous ses programmes repartent du début. Vos choix, '
          'les autres préréglages et votre compte ne changent pas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remettre à zéro'),
          ),
        ],
      ),
    );
    if (ok == true) await session.resetChannel();
  }

  static String _fold(String t) {
    var s = t.toLowerCase();
    const from = 'àâäáãéèêëíìîïóòôöõúùûüçñ';
    const to = 'aaaaaeeeeiiiiooooouuuucn';
    for (var i = 0; i < from.length; i++) {
      s = s.replaceAll(from[i], to[i]);
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final key = '${s.client?.userId}/${s.channelMovies}/${s.channelSeries}';
    if (_programs == null || key != _programsKey) {
      _programsKey = key;
      _programs = Channel(s).programs();
    }
    // La liste prend toute la largeur (la molette fonctionne partout) ;
    // seul son contenu reste centré, sur 760 pixels au plus.
    return LayoutBuilder(
      builder: (context, box) => FutureBuilder<List<ChannelProgram>>(
        future: _programs,
        builder: (context, snap) {
          final all = snap.data;
          final q = _fold(_query.trim());
          final shown = all == null
              ? const <ChannelProgram>[]
              : [
                  for (final p in all)
                    if (q.isEmpty || _fold(p.title).contains(q)) p,
                ];
          Widget tail;
          if (snap.hasError) {
            tail = ErrorRetry(
              error: snap.error!,
              onRetry: () => setState(() => _programs = null),
            );
          } else if (all == null) {
            tail = const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            );
          } else if (shown.isEmpty) {
            tail = Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                all.isEmpty
                    ? 'Aucun programme : tout a déjà été vu.'
                    : 'Aucun programme ne correspond à « $_query ».',
              ),
            );
          } else {
            tail = const SizedBox.shrink();
          }
          // Deux listes : les séries, puis les films (sagas et
          // collections comprises), chacune par ordre alphabétique.
          final series = shown.where((p) => p.isSeries).toList();
          final films = shown.where((p) => !p.isSeries).toList();
          // Chaque liste s'ouvre d'un clic (ouvertes pendant une
          // recherche).
          final searching = q.isNotEmpty;
          final rows = <Object>[
            if (series.isNotEmpty) ...[
              _Section(
                'Séries',
                series,
                Icons.tv,
                _openSeries,
                () => setState(() => _openSeries = !_openSeries),
              ),
              if (_openSeries || searching) ...series,
            ],
            if (films.isNotEmpty) ...[
              _Section(
                'Films',
                films,
                Icons.movie,
                _openFilms,
                () => setState(() => _openFilms = !_openFilms),
              ),
              if (_openFilms || searching) ...films,
            ],
          ];
          final side = max(24.0, (box.maxWidth - 760) / 2);
          return ListView.builder(
            padding: EdgeInsets.fromLTRB(side, 24, side, 24),
            itemCount: _showList ? 2 + rows.length : 1,
            itemBuilder: (context, i) {
              if (i == 0) return _header(context, s, all, shown);
              if (i == 1 + rows.length) return tail;
              final row = rows[i - 1];
              if (row is ChannelProgram) return _ProgramTile(program: row);
              final sec = row as _Section;
              final keys = sec.programs.map((p) => p.key).toList();
              final excluded = s.channelExcluded;
              final on = keys.where((k) => !excluded.contains(k)).length;
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(sec.icon),
                    title: Text('${sec.title} (${keys.length})'),
                    subtitle: Text(
                      on == keys.length
                          ? 'Tous cochés'
                          : on == 0
                          ? 'Aucun coché'
                          : '$on cochés sur ${keys.length}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Seulement cette liste (et ce qui correspond à
                        // la recherche).
                        TextButton(
                          onPressed: on == keys.length
                              ? null
                              : () => s.setChannelIncluded(keys, true),
                          child: const Text('Tout cocher'),
                        ),
                        TextButton(
                          onPressed: on == 0
                              ? null
                              : () => s.setChannelIncluded(keys, false),
                          child: const Text('Tout décocher'),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          sec.open || searching
                              ? Icons.expand_less
                              : Icons.expand_more,
                        ),
                      ],
                    ),
                    onTap: sec.onTap,
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// « 7 séries sur 10 » pour 70 %.
  static String _shareLabel(int seriesPercent) {
    final n = (seriesPercent / 10).round();
    return n == 5
        ? 'Autant de séries que de films'
        : '${_count(n, 'série')} sur 10 programmes';
  }

  static String _count(int n, String word) => '$n $word${n > 1 ? 's' : ''}';

  Widget _header(
    BuildContext context,
    Session s,
    List<ChannelProgram>? all,
    List<ChannelProgram> shown,
  ) {
    final theme = Theme.of(context);
    final excluded = s.channelExcluded;
    final checked = all?.where((p) => !excluded.contains(p.key)).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.live_tv, size: 48, color: theme.colorScheme.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                'Le Mode Télé choisit au hasard une série ou un film. Les '
                "séries passent dans l'ordre des épisodes, les sagas "
                "suivent l'ordre des films. Si vous arrêtez en cours de "
                'route, le Mode Télé reprend au même endroit la prochaine '
                'fois, puis continue au hasard.\n\nLe Mode Télé ne change '
                "rien à votre compte : ce que vous y regardez n'est pas "
                'marqué comme vu et ne modifie ni « À suivre » ni '
                '« Continuer à regarder ».',
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const _Presets(),
        const SizedBox(height: 16),
        Loader<VItem?>(
          key: ValueKey(
            '${s.channelCurrent}/${s.channelExcluded.contains(s.channelProgram)}/'
            '${s.channelPreset}/${s.channelMovies}/${s.channelSeries}/'
            '${s.channelProgram == null ? '' : s.channelSlotsOf(s.channelProgram!).join()}',
          ),
          load: () => Channel(s).current(),
          builder: (context, cur, _) =>
              cur == null ? const SizedBox.shrink() : _NowPlaying(item: cur),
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
                    ? 'Regarder le Mode Télé'
                    : 'Reprendre le Mode Télé',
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
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _busy ? null : _reset,
          icon: const Icon(Icons.restart_alt),
          label: const Text('Remettre le Mode Télé à zéro'),
        ),
        const SizedBox(height: 24),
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
              onSelected: (v) =>
                  (v || s.channelSeries) ? s.setChannelKinds(movies: v) : null,
            ),
            FilterChip(
              avatar: const Icon(Icons.tv, size: 18),
              label: const Text('Séries'),
              selected: s.channelSeries,
              onSelected: (v) =>
                  (v || s.channelMovies) ? s.setChannelKinds(series: v) : null,
            ),
            // Pauses de 2 ou 3 pubs (bibliothèque « Publicités » du serveur)
            // entre les programmes ; rien n'est ajouté à la liste.
            Tooltip(
              message:
                  'Entre deux programmes, 2 ou 3 pubs au hasard de la '
                  'bibliothèque « Publicités »',
              child: FilterChip(
                avatar: const Icon(Icons.campaign, size: 18),
                label: const Text('Publicités'),
                selected: s.channelAds,
                onSelected: s.setChannelAds,
              ),
            ),
            if (s.channelAds && s.channelSeries)
              Tooltip(
                message:
                    '2 ou 3 pauses par épisode, quand l\'image passe au noir. '
                    'Un épisode sans écran noir n\'est pas coupé.',
                child: FilterChip(
                  avatar: const Icon(Icons.content_cut, size: 18),
                  label: const Text('Pubs pendant les épisodes'),
                  selected: s.channelMidAds,
                  onSelected: s.setChannelMidAds,
                ),
              ),
          ],
        ),
        if (s.channelMovies && s.channelSeries) ...[
          const SizedBox(height: 16),
          Text('Séries ou films ?', style: theme.textTheme.titleSmall),
          Row(
            children: [
              const Icon(Icons.tv, size: 20),
              const SizedBox(width: 4),
              const Text('Plus de séries'),
              Expanded(
                // À gauche : plus de séries ; à droite : plus de films.
                child: Slider(
                  value: (100 - s.channelSeriesShare).toDouble(),
                  min: 10,
                  max: 90,
                  divisions: 8,
                  label: _shareLabel(s.channelSeriesShare),
                  onChanged: (v) => s.setChannelSeriesShare(100 - v.round()),
                ),
              ),
              const Text('Plus de films'),
              const SizedBox(width: 4),
              const Icon(Icons.movie, size: 20),
            ],
          ),
          Text(
            "${_shareLabel(s.channelSeriesShare)}, en moyenne. C'est tiré "
            'au sort à chaque programme : il peut quand même arriver deux '
            'films de suite, ou plusieurs séries.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 8),
        Text(
          'Tous les films et toutes les séries du serveur peuvent passer, '
          'même ceux déjà vus sur votre compte : le Mode Télé garde sa '
          'propre progression. Décochez ceux que vous ne voulez pas voir '
          'passer. Les sagas et les collections comptent pour un seul '
          'programme.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.checklist),
            title: const Text('Choisir les programmes'),
            subtitle: Text(
              checked == null
                  ? 'Chargement des programmes…'
                  : '$checked sur ${all!.length} programmes cochés '
                        '(${_count(all.where((p) => p.isSeries).length, 'série')}, '
                        '${_count(all.fold(0, (n, p) => n + p.films), 'film')})',
            ),
            trailing: Icon(_showList ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() {
              _showList = !_showList;
              _query = '';
            }),
          ),
        ),
        if (_showList) ...[
          const SizedBox(height: 12),
          Text(
            'Sous chaque programme, choisissez l\'épisode (ou le film) qui '
            'passera la prochaine fois. « Vu » : le programme a été vu en '
            'entier et ne passe plus ; appuyez dessus pour le remettre au '
            'programme depuis le début. Cochez aussi les moments de la '
            'journée où il peut passer : ${[for (var i = 0; i < 4; i++) '${Channel.slotNames[i]} (${Channel.slotHours[i]})'].join(', ')}. '
            'En ce moment : ${Channel.slotNames[Channel.slotOf(DateTime.now())]}. '
            "Si aucun programme coché n'est prévu pour ce moment, le Mode Télé "
            'choisit quand même parmi tous les programmes cochés.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Chercher un programme',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: shown.isEmpty
                    ? null
                    : () => s.setChannelIncluded(shown.map((p) => p.key), true),
                child: const Text('Tout cocher'),
              ),
              TextButton(
                onPressed: shown.isEmpty
                    ? null
                    : () =>
                          s.setChannelIncluded(shown.map((p) => p.key), false),
                child: const Text('Tout décocher'),
              ),
            ],
          ),
          const Divider(),
        ],
      ],
    );
  }
}

/// Choix du préréglage : « Global », ceux qui ont été créés, et de quoi en
/// ajouter, renommer ou supprimer.
class _Presets extends StatelessWidget {
  const _Presets();

  static const _global = 'Global';

  /// Demande un nom (null : annulé).
  static Future<String?> _askName(
    BuildContext context, {
    required String title,
    required String action,
    String? help,
    String initial = '',
  }) {
    final s = context.read<Session>();
    final taken = {
      _global.toLowerCase(),
      for (final p in s.channelPresets) p.name.toLowerCase(),
    }..remove(initial.toLowerCase());
    return showDialog<String>(
      context: context,
      builder: (_) => _PresetNameDialog(
        title: title,
        action: action,
        help: help,
        initial: initial,
        taken: taken,
      ),
    );
  }

  Future<void> _add(BuildContext context, String from) async {
    final s = context.read<Session>();
    final name = await _askName(
      context,
      title: 'Nouveau préréglage',
      action: 'Créer',
      help:
          'Il part des choix et de la progression de « $from ». Ensuite, ce '
          'que vous y changez ou regardez ne touche que ce préréglage.',
    );
    if (name != null) await s.addChannelPreset(name);
  }

  Future<void> _rename(BuildContext context, ChannelPreset p) async {
    final s = context.read<Session>();
    final name = await _askName(
      context,
      title: 'Renommer le préréglage',
      action: 'Renommer',
      initial: p.name,
    );
    if (name != null) await s.renameChannelPreset(p.id, name);
  }

  Future<void> _remove(BuildContext context, ChannelPreset p) async {
    final s = context.read<Session>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer « ${p.name} » ?'),
        content: const Text(
          'Ses choix et sa progression seront perdus. Le Mode '
          'Télé revient au préréglage « $_global ».',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) await s.removeChannelPreset(p.id);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final theme = Theme.of(context);
    final presets = s.channelPresets;
    final used = s.channelPreset;
    final current = presets.where((p) => p.id == used).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Préréglage', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: const Text(_global),
              selected: current == null,
              onSelected: (_) => s.setChannelPreset(null),
            ),
            for (final p in presets)
              ChoiceChip(
                label: Text(p.name),
                selected: p.id == used,
                onSelected: (_) => s.setChannelPreset(p.id),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('Nouveau'),
              onPressed: () => _add(context, current?.name ?? _global),
            ),
            if (current != null)
              PopupMenuButton<String>(
                tooltip: 'Modifier « ${current.name} »',
                onSelected: (v) => v == 'rename'
                    ? _rename(context, current)
                    : _remove(context, current),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Renommer')),
                  PopupMenuItem(value: 'remove', child: Text('Supprimer')),
                ],
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Chaque préréglage garde ses programmes cochés, leurs moments de la '
          'journée, ses publicités et sa propre progression dans les séries.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _PresetNameDialog extends StatefulWidget {
  final String title;
  final String action;
  final String? help;
  final String initial;

  /// Noms déjà pris (en minuscules).
  final Set<String> taken;
  const _PresetNameDialog({
    required this.title,
    required this.action,
    required this.help,
    required this.initial,
    required this.taken,
  });

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String get _name => _ctrl.text.trim();
  bool get _taken => widget.taken.contains(_name.toLowerCase());
  bool get _ok => _name.isNotEmpty && !_taken;

  void _submit() {
    if (_ok) Navigator.pop(context, _name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.help != null) ...[
            Text(widget.help!),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: _ctrl,
            autofocus: true,
            maxLength: 30,
            decoration: InputDecoration(
              labelText: 'Nom',
              hintText: 'Télé soir',
              errorText: _taken ? 'Ce nom est déjà pris.' : null,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _ok ? _submit : null, child: Text(widget.action)),
    ],
  );
}

/// Titre d'une des deux listes (Séries, Films), à cliquer pour l'ouvrir.
class _Section {
  final String title;
  final List<ChannelProgram> programs;
  final IconData icon;
  final bool open;
  final VoidCallback onTap;
  const _Section(this.title, this.programs, this.icon, this.open, this.onTap);
}

/// Une ligne de la liste : image, nom, genre et case à cocher.
class _ProgramTile extends StatelessWidget {
  final ChannelProgram program;
  const _ProgramTile({required this.program});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final on = !s.channelExcluded.contains(program.key);
    final slots = s.channelSlotsOf(program.key);
    return CheckboxListTile(
      value: on,
      onChanged: (v) => s.setChannelIncluded([program.key], v ?? true),
      secondary: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: 40,
          height: 60,
          child: NetImage(itemId: program.item.id, maxWidth: 120),
        ),
      ),
      title: Text(program.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(program.kind),
          const SizedBox(height: 4),
          _Place(program: program),
          const SizedBox(height: 4),
          // Moments de la journée où il peut passer.
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (var i = 0; i < Channel.slotNames.length; i++)
                FilterChip(
                  label: Text(Channel.slotNames[i]),
                  tooltip: Channel.slotHours[i],
                  selected: slots.contains(i),
                  showCheckmark: true,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelStyle: Theme.of(context).textTheme.labelSmall,
                  padding: EdgeInsets.zero,
                  onSelected: on
                      ? (v) => s.setChannelSlot(program.key, i, v)
                      : null,
                ),
            ],
          ),
        ],
      ),
      isThreeLine: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    );
  }
}

/// Où en est le programme : bouton « Vu » et liste pour choisir l'épisode
/// (ou le film d'une saga) qui passera la prochaine fois.
class _Place extends StatelessWidget {
  final ChannelProgram program;
  const _Place({required this.program});

  static String _label(VItem m, int i, bool series) {
    if (series) {
      final code = m.episodeCode;
      return code.isEmpty ? m.name : '$code — ${m.name}';
    }
    final y = m.productionYear;
    return '${i + 1}. ${m.name}${y == null ? '' : ' ($y)'}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final key = program.key;
    final done = s.channelDone.contains(key);
    final theme = Theme.of(context);
    final vu = FilterChip(
      avatar: done ? null : const Icon(Icons.visibility_outlined, size: 16),
      label: const Text('Vu'),
      selected: done,
      showCheckmark: true,
      tooltip: done
          ? 'Vu en entier. Appuyez pour le remettre au programme (depuis '
                'le début).'
          : 'Marquer comme vu en entier : il ne passera plus.',
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelStyle: theme.textTheme.labelSmall,
      padding: EdgeInsets.zero,
      onSelected: (v) => s.setChannelDone(key, v),
    );
    // La liste des épisodes est gardée en mémoire : relire la place à
    // chaque changement ne coûte rien.
    return FutureBuilder<ChannelPlace>(
      future: Channel(s).placeOf(program),
      builder: (context, snap) {
        final place = snap.data;
        if (place == null) {
          return Row(
            children: [
              vu,
              const SizedBox(width: 8),
              Text(
                snap.hasError ? 'Liste indisponible' : '…',
                style: theme.textTheme.bodySmall,
              ),
            ],
          );
        }
        final items = place.items;
        Widget where;
        if (items.length <= 1) {
          // Film seul : rien à choisir.
          where = Text(
            done ? 'Vu en entier' : 'Pas encore vu',
            style: theme.textTheme.bodySmall,
          );
        } else {
          where = DropdownButton<int>(
            value: place.finished ? null : place.index,
            hint: Text('Vu en entier', style: theme.textTheme.bodySmall),
            isExpanded: true,
            isDense: true,
            style: theme.textTheme.bodySmall,
            menuMaxHeight: 420,
            items: [
              for (var i = 0; i < items.length; i++)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    _label(items[i], i, program.isSeries),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (i) {
              if (i != null) s.setChannelNext(key, items[i].id);
            },
          );
        }
        return Row(
          children: [
            vu,
            const SizedBox(width: 8),
            if (items.length > 1)
              Text('Prochain : ', style: theme.textTheme.bodySmall),
            Flexible(child: where),
          ],
        );
      },
    );
  }
}

/// « En ce moment en Mode Télé » : le programme commencé.
class _NowPlaying extends StatelessWidget {
  final VItem item;
  const _NowPlaying({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = Channel.startOf(context.read<Session>(), item);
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
            SizedBox(
              width: 240,
              child: _Thumb(item: item, start: start),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'En ce moment en Mode Télé',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(title, style: theme.textTheme.titleLarge),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (start > const Duration(seconds: 5))
                    Text(
                      'Reprise à ${formatClock(start)}',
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
  final Duration start;
  const _Thumb({required this.item, required this.start});

  @override
  Widget build(BuildContext context) {
    final (id, type) = WideCard.imageFor(item);
    final total = item.runTime?.inSeconds ?? 0;
    final progress = total > 0 && start.inSeconds > 5
        ? (start.inSeconds / total).clamp(0.0, 1.0)
        : null;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          NetImage(itemId: id, type: type, maxWidth: 500),
          if (progress != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: LinearProgressIndicator(
                value: progress,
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
