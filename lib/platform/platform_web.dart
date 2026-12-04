import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'app_download.dart';

export 'app_download.dart';

/// Application Windows à télécharger, décrite par « App/version.json »
/// (null : pas d'application publiée sur ce site).
Future<AppDownload?> fetchAppDownload() async {
  try {
    final uri = Uri.base
        .resolve('App/version.json')
        .replace(
          queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
        );
    final res = await http.get(uri).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) return null;
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final file = j['file'] as String?;
    final version = j['version'] as String?;
    if (file == null || version == null) return null;
    return AppDownload(
      version: version,
      url: Uri.base.resolve('App/${Uri.encodeComponent(file)}').toString(),
      size: (j['size'] as num?)?.toInt(),
    );
  } catch (_) {
    return null;
  }
}

/// Lance le téléchargement dans le navigateur.
void startDownload(String url) {
  final a = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = Uri.parse(url).pathSegments.last;
  web.document.body?.append(a);
  a.click();
  a.remove();
}

/// Version web : la page tourne dans un navigateur.
const bool isNativeApp = false;

/// Nom de l'appareil montré dans Jellyfin.
const String platformDeviceName = 'Navigateur web';

Future<void> platformInit() async {}

/// Texte de « serveur.txt » placé à côté de la page (null : absent).
Future<String?> readServerFileText() async {
  try {
    final uri = Uri.base
        .resolve('serveur.txt')
        .replace(
          queryParameters: {
            't': '${DateTime.now().millisecondsSinceEpoch}', // pas de cache
          },
        );
    final res = await http.get(uri).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) return null;
    return res.body;
  } catch (_) {
    return null;
  }
}
