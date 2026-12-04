import 'package:http/http.dart' as http;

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
