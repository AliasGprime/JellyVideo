import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../player/loudness.dart';
import '../platform/platform.dart';
import '../state/session.dart';
import 'update_dialog.dart';

/// Paramètres : qualité, sous-titres, épisode suivant, compte.
class SettingsScreen extends StatelessWidget {
  final Future<void> Function() onLogout;
  const SettingsScreen({super.key, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final theme = Theme.of(context);
    Widget section(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        t,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Paramètres')),
      // Toute la largeur (molette partout), contenu centré sur 720 pixels.
      body: LayoutBuilder(
        builder: (context, box) => ListView(
          padding: EdgeInsets.symmetric(
            horizontal: max(0.0, (box.maxWidth - 720) / 2),
          ),
          children: [
            section('Lecture'),
            ListTile(
              leading: const Icon(Icons.high_quality),
              title: const Text('Qualité de lecture'),
              subtitle: const Text(
                'Originale : le fichier est lu tel quel quand le navigateur '
                'le permet. Une qualité plus basse demande au serveur de '
                'convertir la vidéo (utile hors de la maison).',
              ),
              trailing: DropdownButton<int?>(
                value: s.maxBitrate,
                onChanged: (v) => s.setMaxBitrate(v),
                items: [
                  for (final q in qualityChoices)
                    DropdownMenuItem(value: q, child: Text(qualityLabel(q))),
                ],
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.skip_next),
              title: const Text('Épisode suivant automatique'),
              subtitle: const Text(
                'À la fin d\'un épisode, le suivant démarre tout de suite.',
              ),
              value: s.autoNext,
              onChanged: s.setAutoNext,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.fast_forward),
              title: const Text('Passer le générique de fin'),
              subtitle: const Text(
                '10 secondes après le début du générique, l\'épisode suivant '
                '(ou le programme suivant en Mode Télé) démarre tout seul. '
                'Seulement si le serveur a repéré le générique.',
              ),
              value: s.autoSkipCredits,
              onChanged: s.setAutoSkipCredits,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.graphic_eq),
              title: const Text('Égaliser le volume'),
              subtitle: const Text(
                'Baisse les vidéos trop fortes (les publicités, par exemple) '
                'et monte celles qui sont trop faibles. Le son peut s\'ajuster '
                'pendant les premières secondes.',
              ),
              value: s.evenVolume,
              onChanged: s.setEvenVolume,
            ),
            ListTile(
              leading: const Icon(Icons.nights_stay_outlined),
              title: const Text('Réduire les écarts de volume'),
              subtitle: const Text(
                'Baisse en direct les scènes trop fortes (explosions, '
                'musique…) pour les rapprocher des dialogues.',
              ),
              trailing: DropdownButton<VolumeRange>(
                value: s.volumeRange,
                onChanged: (v) => s.setVolumeRange(v ?? VolumeRange.off),
                items: [
                  for (final v in VolumeRange.values)
                    DropdownMenuItem(value: v, child: Text(v.label)),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.replay),
              title: const Text('Reculer de'),
              subtitle: const Text(
                'Bouton du lecteur et flèche gauche du clavier.',
              ),
              trailing: DropdownButton<int>(
                value: s.seekBack,
                onChanged: (v) => s.setSeek(back: v),
                items: [
                  for (final n in Session.seekChoices)
                    DropdownMenuItem(value: n, child: Text('$n s')),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.fast_forward),
              title: const Text('Avancer de'),
              subtitle: const Text(
                'Bouton du lecteur et flèche droite du clavier.',
              ),
              trailing: DropdownButton<int>(
                value: s.seekForward,
                onChanged: (v) => s.setSeek(forward: v),
                items: [
                  for (final n in Session.seekChoices)
                    DropdownMenuItem(value: n, child: Text('$n s')),
                ],
              ),
            ),
            section('Sous-titres'),
            ListTile(
              leading: const Icon(Icons.subtitles),
              title: const Text('Au démarrage d\'une vidéo'),
              subtitle: const Text(
                'Automatique : selon les préférences de langue de votre '
                'compte Jellyfin (sous-titres forcés, langue préférée…).',
              ),
              trailing: DropdownButton<String>(
                value: s.subtitleMode,
                onChanged: (v) => s.setSubtitleMode(v ?? 'auto'),
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Automatique')),
                  DropdownMenuItem(value: 'off', child: Text('Désactivés')),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.format_size),
              title: const Text('Taille des sous-titres'),
              subtitle: Slider(
                value: s.subtitleScale,
                min: 0.6,
                max: 2.0,
                divisions: 14,
                label: '${(s.subtitleScale * 100).round()} %',
                onChanged: s.setSubtitleScale,
              ),
              trailing: Text('${(s.subtitleScale * 100).round()} %'),
            ),
            if (isNativeApp) ...[
              section('Application'),
              ...updateSettingsTiles(context),
            ],
            section('Compte'),
            ListTile(
              leading: const Icon(Icons.person),
              title: Text(s.username.isEmpty ? 'Connecté' : s.username),
              subtitle: Text(
                s.serverLocked
                    ? 'Serveur défini par l\'administrateur du site'
                    : s.serverUrl,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Se déconnecter'),
              onTap: onLogout,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
