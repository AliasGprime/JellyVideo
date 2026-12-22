import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/platform.dart';
import '../state/session.dart';
import 'layout.dart';
import 'channel_tab.dart';
import 'library_tabs.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'update_dialog.dart';

/// Écran principal : barre latérale sur ordinateur, onglets en bas sur
/// petit écran (comme JellyMusic).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  static const _titles = [
    'Accueil',
    'Films',
    'Séries',
    'Collections',
    'Mode Télé',
  ];
  static const _icons = [
    Icons.home_outlined,
    Icons.movie_outlined,
    Icons.tv,
    Icons.video_library_outlined,
    Icons.live_tv_outlined,
  ];
  static const _selectedIcons = [
    Icons.home,
    Icons.movie,
    Icons.tv,
    Icons.video_library,
    Icons.live_tv,
  ];

  /// Un navigateur par onglet : les fiches s'ouvrent dans la zone centrale
  /// et chaque onglet garde sa page.
  final _navKeys = List.generate(_count, (_) => GlobalKey<NavigatorState>());

  static const _pages = <Widget>[
    HomeTab(),
    LibraryGrid(type: 'Movie'),
    LibraryGrid(type: 'Series'),
    CollectionsTab(),
    ChannelTab(),
  ];

  static const _count = 5;

  /// Application (Windows ou Linux) proposée sur le site (web seulement).
  AppDownload? _download;

  @override
  void initState() {
    super.initState();
    fetchAppDownload().then((d) {
      if (mounted && d != null) setState(() => _download = d);
    });
    // Application : une version plus récente sur le site ?
    if (isNativeApp) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) checkForUpdate(context, quiet: true);
      });
    }
  }

  String get _downloadSystem =>
      linuxInstallCommand == null ? 'Windows' : 'Linux';

  String get _downloadTip =>
      'Télécharger JellyVideo pour $_downloadSystem (${_download!.details})';

  /// Windows : le .zip. Linux : la commande qui installe tout.
  void _startDownload() {
    final command = linuxInstallCommand;
    if (command == null) return startDownload(_download!.url);
    showDialog<void>(
      context: context,
      builder: (_) => _LinuxInstallDialog(command: command),
    );
  }

  void _selectTab(int i) {
    if (i == _tab) {
      // Re-cliquer l'onglet courant revient à sa page de départ.
      _navKeys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _tab = i);
    }
  }

  void _push(Widget page) => _navKeys[_tab].currentState?.push(
    MaterialPageRoute(builder: (_) => page),
  );

  void _openSearch() => _push(const SearchScreen());
  void _openSettings() => _push(SettingsScreen(onLogout: _logout));

  Future<void> _logout() => context.read<Session>().logout();

  Widget _menuButton() => PopupMenuButton<String>(
    tooltip: 'Plus d\'options',
    onSelected: (v) {
      if (v == 'settings') _openSettings();
      if (v == 'logout') _logout();
      if (v == 'download') _startDownload();
    },
    itemBuilder: (_) => [
      if (_download != null && !isWide(context))
        PopupMenuItem(
          value: 'download',
          child: Text(
            'Téléchargement ($_downloadSystem ${_download!.version})',
          ),
        ),
      const PopupMenuItem(value: 'settings', child: Text('Paramètres')),
      const PopupMenuItem(value: 'logout', child: Text('Se déconnecter')),
    ],
  );

  Widget _tabNavigator(int i) => Navigator(
    key: _navKeys[i],
    onGenerateRoute: (_) => MaterialPageRoute(
      builder: (context) => Scaffold(
        appBar: AppBar(
          title: Text(_titles[i]),
          // Sur ordinateur, la recherche et le menu sont dans la barre
          // latérale.
          actions: isWide(context)
              ? null
              : [
                  IconButton(
                    tooltip: 'Rechercher',
                    icon: const Icon(Icons.search),
                    onPressed: _openSearch,
                  ),
                  _menuButton(),
                ],
        ),
        body: _pages[i],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    // Le bouton « retour » du navigateur ferme d'abord la page ouverte
    // dans l'onglet.
    final stack = IndexedStack(
      index: _tab,
      children: [for (var i = 0; i < _count; i++) _tabNavigator(i)],
    );
    final body = NavigatorPopHandler(
      onPopWithResult: (_) => _navKeys[_tab].currentState?.maybePop(),
      child: stack,
    );
    if (!wide) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _selectTab,
          destinations: [
            for (var i = 0; i < _count; i++)
              NavigationDestination(
                icon: Icon(_icons[i]),
                selectedIcon: Icon(_selectedIcons[i]),
                label: _titles[i],
              ),
          ],
        ),
      );
    }
    final theme = Theme.of(context);
    final extended = MediaQuery.sizeOf(context).width >= 1200;
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: extended,
            minExtendedWidth: 220,
            selectedIndex: _tab,
            onDestinationSelected: _selectTab,
            labelType: extended
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: extended
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.movie_filter,
                        color: theme.colorScheme.primary,
                        size: 32,
                      ),
                      if (extended) ...[
                        const SizedBox(width: 12),
                        Text('JellyVideo', style: theme.textTheme.titleLarge),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                  extended
                      ? SizedBox(
                          width: 188,
                          child: FilledButton.tonalIcon(
                            onPressed: _openSearch,
                            icon: const Icon(Icons.search),
                            label: const Text('Rechercher'),
                          ),
                        )
                      : IconButton.filledTonal(
                          tooltip: 'Rechercher',
                          onPressed: _openSearch,
                          icon: const Icon(Icons.search),
                        ),
                ],
              ),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_download != null) ...[
                        extended
                            ? Tooltip(
                                message: _downloadTip,
                                child: SizedBox(
                                  width: 188,
                                  child: OutlinedButton.icon(
                                    onPressed: _startDownload,
                                    icon: const Icon(Icons.download),
                                    label: const Text('Téléchargement'),
                                  ),
                                ),
                              )
                            : IconButton.outlined(
                                tooltip: _downloadTip,
                                onPressed: _startDownload,
                                icon: const Icon(Icons.download),
                              ),
                        const SizedBox(height: 8),
                      ],
                      _menuButton(),
                    ],
                  ),
                ),
              ),
            ),
            destinations: [
              for (var i = 0; i < _count; i++)
                NavigationRailDestination(
                  icon: Icon(_icons[i]),
                  selectedIcon: Icon(_selectedIcons[i]),
                  label: Text(_titles[i]),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Installation sur Linux : une commande à coller dans un terminal.
class _LinuxInstallDialog extends StatefulWidget {
  final String command;
  const _LinuxInstallDialog({required this.command});

  @override
  State<_LinuxInstallDialog> createState() => _LinuxInstallDialogState();
}

class _LinuxInstallDialogState extends State<_LinuxInstallDialog> {
  String _copyLabel = 'Copier la commande';

  void _copy() {
    final ok = copyText(widget.command);
    setState(() => _copyLabel = ok ? 'Copié' : 'Sélectionnez le texte');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Installer JellyVideo sur Linux'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pour CachyOS et Arch Linux. Copiez cette commande, collez-la '
            'dans un terminal (Ctrl+Maj+V) et appuyez sur Entrée :',
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              widget.command,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'JellyVideo sera ensuite dans le menu des applications et se '
            'mettra à jour tout seul.',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
      FilledButton.icon(
        onPressed: _copy,
        icon: const Icon(Icons.copy),
        label: Text(_copyLabel),
      ),
    ],
  );
}
