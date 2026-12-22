import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'app_download.dart';

export 'app_download.dart';

/// Copie [text]. Les navigateurs réservent leur presse-papiers aux sites
/// https ; l'ancienne méthode marche partout, pendant un clic.
bool copyText(String text) {
  final area = web.document.createElement('textarea') as web.HTMLTextAreaElement
    ..value = text
    ..readOnly = true;
  area.style
    ..position = 'fixed'
    ..opacity = '0';
  web.document.body?.append(area);
  area.select();
  try {
    return web.document.execCommand('copy');
  } catch (_) {
    return false;
  } finally {
    area.remove();
  }
}

/// Le navigateur tourne sur un ordinateur Linux (Android dit aussi « Linux »).
final bool _onLinux = () {
  final ua = web.window.navigator.userAgent;
  return ua.contains('Linux') && !ua.contains('Android');
}();

/// Commande qui installe l'application sur cet ordinateur Linux (null : le
/// navigateur n'est pas sur Linux).
String? get linuxInstallCommand {
  if (!_onLinux) return null;
  final site = Uri.base.resolve('.').toString().replaceAll("'", '%27');
  return "curl -fsSL '${site}App/installer-linux.sh' | bash -s -- '$site'";
}

/// Application à télécharger pour ce système, décrite par « App/version.json »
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
    return AppDownload.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
      Uri.base,
      linux: _onLinux,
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
const String platformSystem = 'le web';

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
