import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/platform.dart';
import '../platform/updater.dart';
import '../state/session.dart';
import '../version.dart';

/// Cherche une version plus récente de l'application Windows sur le site
/// JellyVideo et propose de l'installer. [quiet] : au lancement, ne rien
/// dire s'il n'y a pas de mise à jour ou si le site ne répond pas.
Future<void> checkForUpdate(BuildContext context, {bool quiet = false}) async {
  if (!canSelfUpdate) return;
  final site = context.read<Session>().updateSite;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String t) => messenger?.showSnackBar(SnackBar(content: Text(t)));
  if (site.isEmpty) {
    if (!quiet) say('Indiquez d\'abord l\'adresse du site JellyVideo.');
    return;
  }
  final d = await fetchUpdate(site);
  if (!context.mounted) return;
  if (d == null) {
    if (!quiet) {
      say('Le site des mises à jour ne répond pas ou ne propose rien.');
    }
    return;
  }
  if (!d.isNewerThan(appVersion)) {
    if (!quiet) say('JellyVideo est à jour (version $appVersion).');
    return;
  }
  final writable = await appFolderWritable();
  if (!context.mounted) return;
  if (!writable) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Version ${d.version} disponible'),
        content: Text(
          'Le dossier de JellyVideo ne peut pas être modifié, la mise à '
          'jour automatique est impossible. Téléchargez la nouvelle version '
          'depuis le site JellyVideo (bouton « Téléchargement »).\n\n'
          'Version actuelle : $appVersion',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Mise à jour disponible'),
      content: Text(
        'La version ${d.details} de JellyVideo est disponible '
        '(version actuelle : $appVersion).\n\n'
        'JellyVideo va se fermer pendant la mise à jour, puis se relancer '
        'tout seul. Vos réglages et votre connexion sont gardés.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Plus tard'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Mettre à jour'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _InstallDialog(download: d),
  );
}

class _InstallDialog extends StatefulWidget {
  final AppDownload download;
  const _InstallDialog({required this.download});

  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  double? _progress;
  String _label = 'Téléchargement…';
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      await installUpdate(widget.download, (received, total) {
        if (!mounted) return;
        setState(() {
          _progress = total == null || total == 0 ? null : received / total;
          _label = total == null
              ? 'Téléchargement… ${(received / 1048576).round()} Mo'
              : 'Téléchargement… ${(received / 1048576).round()} sur '
                    '${(total / 1048576).round()} Mo';
          if (total != null && received >= total) {
            _progress = null;
            _label = 'Installation…';
          }
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return AlertDialog(
      title: Text('Mise à jour vers ${widget.download.version}'),
      content: SizedBox(
        width: 360,
        child: error != null
            ? Text('La mise à jour a échoué : $error')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_label),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: _progress),
                ],
              ),
      ),
      actions: [
        if (error != null)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fermer'),
          ),
      ],
    );
  }
}

/// Fenêtre pour changer l'adresse du site des mises à jour.
Future<void> editUpdateSite(BuildContext context) async {
  final s = context.read<Session>();
  final ctrl = TextEditingController(text: s.updateSite);
  final v = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Site des mises à jour'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'L\'adresse de la page JellyVideo, telle que vous la tapez '
              'dans le navigateur.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'http://mon-serveur/video/',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (t) => Navigator.pop(c, t),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctrl.text),
          child: const Text('Enregistrer'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (v != null) await s.setUpdateSite(v);
}

/// Les réglages « Application » (Windows seulement), pour les Paramètres.
List<Widget> updateSettingsTiles(BuildContext context) {
  if (!isNativeApp || !canSelfUpdate) return const [];
  final s = context.watch<Session>();
  return [
    ListTile(
      leading: const Icon(Icons.info_outline),
      title: const Text('Version'),
      subtitle: Text('JellyVideo $appVersion pour Windows'),
    ),
    ListTile(
      leading: const Icon(Icons.public),
      title: const Text('Site des mises à jour'),
      subtitle: Text(s.updateSite.isEmpty ? 'Non défini' : s.updateSite),
      trailing: const Icon(Icons.edit),
      onTap: () => editUpdateSite(context),
    ),
    ListTile(
      leading: const Icon(Icons.system_update),
      title: const Text('Rechercher une mise à jour'),
      subtitle: const Text('C\'est aussi vérifié à chaque lancement.'),
      onTap: () => checkForUpdate(context),
    ),
  ];
}
