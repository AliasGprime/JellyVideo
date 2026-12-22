import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart';

import 'app_download.dart';
import 'updater_native.dart';

export 'app_download.dart';

/// Le bouton de téléchargement n'existe que sur le site web.
Future<AppDownload?> fetchAppDownload() async => null;
void startDownload(String url) {}
String? get linuxInstallCommand => null;
bool copyText(String text) => false;

/// Application Windows ou Linux : la vidéo est lue par mpv (media_kit), qui lit
/// presque tout tel quel (MKV, DTS, TrueHD, sous-titres PGS…).
const bool isNativeApp = true;

/// Nom de l'appareil montré dans Jellyfin.
final String platformDeviceName = 'Application $platformSystem';

/// Système de l'ordinateur (« Windows » ou « Linux »).
final String platformSystem = Platform.isLinux ? 'Linux' : 'Windows';

Future<void> platformInit() async {
  MediaKit.ensureInitialized();
  // Anciens fichiers d'une mise à jour (sans attendre).
  unawaited(cleanUpOldFiles());
}

/// Texte de « serveur.txt » placé à côté du programme (null : absent).
Future<String?> readServerFileText() async {
  try {
    final dir = File(Platform.resolvedExecutable).parent.path;
    final f = File('$dir${Platform.pathSeparator}serveur.txt');
    if (!await f.exists()) return null;
    return await f.readAsString();
  } catch (_) {
    return null;
  }
}
