import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'app_download.dart';

/// L'application se met à jour depuis le site JellyVideo
/// (« App/version.json » et le .zip ou, sur Linux, le .tar.gz à côté).
const bool canSelfUpdate = true;

/// Lu une seule fois : sur Linux, le dossier est renommé pendant une mise à
/// jour.
final String _appDir = File(Platform.resolvedExecutable).parent.path;

/// Dernière version publiée sur le site [site] (adresse de la page
/// JellyVideo). null : site injoignable ou rien de publié.
Future<AppDownload?> fetchUpdate(String site) async {
  try {
    final base = Uri.parse(site.endsWith('/') ? site : '$site/');
    if (!base.hasScheme || base.host.isEmpty) return null;
    final uri = base
        .resolve('App/version.json')
        .replace(
          queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
        );
    final res = await http.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    return AppDownload.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
      base,
      linux: Platform.isLinux,
    );
  } catch (_) {
    return null;
  }
}

/// Le dossier de JellyVideo.exe peut-il être modifié (pas dans
/// « Program Files », pas sur un disque protégé) ?
Future<bool> appFolderWritable() async {
  final f = File('$_appDir${Platform.pathSeparator}.jellyvideo-test');
  try {
    await f.writeAsString('ok');
    await f.delete();
    return true;
  } catch (_) {
    return false;
  }
}

/// Télécharge la nouvelle version, remplace les fichiers du dossier
/// (serveur.txt et les fichiers ajoutés sont gardés) et relance
/// JellyVideo. En cas de problème, lance une exception (l'application
/// continue alors normalement).
Future<void> installUpdate(
  AppDownload d,
  void Function(int received, int? total) onProgress,
) async {
  final sep = Platform.pathSeparator;
  final work = Directory('${Directory.systemTemp.path}${sep}JellyVideo-maj');
  if (await work.exists()) await work.delete(recursive: true);
  await work.create(recursive: true);

  // 1. Téléchargement.
  final zip = File(
    '${work.path}${sep}JellyVideo.${Platform.isLinux ? 'tar.gz' : 'zip'}',
  );
  final client = http.Client();
  try {
    final res = await client.send(http.Request('GET', Uri.parse(d.url)));
    if (res.statusCode != 200) {
      throw Exception('Téléchargement refusé (code ${res.statusCode}).');
    }
    final total = res.contentLength ?? d.size;
    final sink = zip.openWrite();
    var received = 0;
    await for (final chunk in res.stream) {
      sink.add(chunk);
      received += chunk.length;
      onProgress(received, total);
    }
    await sink.close();
    if (d.size != null && received != d.size) {
      throw Exception('Le fichier téléchargé est incomplet.');
    }
  } finally {
    client.close();
  }

  if (Platform.isLinux) return _replaceOnLinux(zip, d, work);

  // 2. Remplacement des fichiers. Windows interdit d'effacer un fichier en
  // cours d'utilisation (JellyVideo.exe, les .dll) mais permet de le
  // renommer : l'ancien devient « .old » (effacé au prochain lancement) et
  // le nouveau prend sa place. Aucun script n'est lancé.
  final dst = _appDir;
  final archive = ZipDecoder().decodeStream(InputFileStream(zip.path));
  const prefix = 'JellyVideo/';
  final files = [
    for (final f in archive.files)
      if (f.isFile &&
          f.name.startsWith(prefix) &&
          f.name.length > prefix.length)
        f,
  ];
  if (!files.any((f) => f.name == '${prefix}JellyVideo.exe')) {
    throw Exception('Le fichier téléchargé ne contient pas JellyVideo.');
  }
  for (final f in files) {
    final rel = f.name.substring(prefix.length);
    if (rel.split('/').contains('..')) continue;
    final target = File([dst, ...rel.split('/')].join(sep));
    await target.parent.create(recursive: true);
    if (await target.exists()) {
      try {
        await target.delete();
      } on FileSystemException {
        await _moveAside(target);
      }
    }
    final out = OutputFileStream(target.path);
    f.writeContent(out);
    await out.close();
  }
  await archive.clear();
  try {
    await work.delete(recursive: true);
  } catch (_) {}

  // 3. Relance de la nouvelle version.
  await Process.start(
    '$dst${sep}JellyVideo.exe',
    const [],
    workingDirectory: dst,
    mode: ProcessStartMode.detached,
  );
  exit(0);
}

/// Linux : la nouvelle version est préparée au complet dans « ….new », puis
/// prend la place du dossier. En cas d'échec, l'ancienne version reste là.
Future<void> _replaceOnLinux(File pack, AppDownload d, Directory work) async {
  if (d.sha256 != null) {
    final sum = await sha256.bind(pack.openRead()).first;
    if ('$sum' != d.sha256) {
      throw Exception('Le fichier téléchargé est abîmé.');
    }
  }
  final fresh = Directory('$_appDir.new');
  final old = Directory('$_appDir.old');
  for (final x in [fresh, old]) {
    if (await x.exists()) await x.delete(recursive: true);
  }
  await fresh.create();
  final r = await Process.run('tar', [
    '-xzf',
    pack.path,
    '-C',
    fresh.path,
    '--strip-components=1',
    '--no-same-owner',
  ]);
  if (r.exitCode != 0 || !await File('${fresh.path}/jellyvideo').exists()) {
    await fresh.delete(recursive: true);
    throw Exception('Le fichier téléchargé ne contient pas JellyVideo.');
  }
  final address = File('$_appDir/serveur.txt');
  if (await address.exists()) await address.copy('${fresh.path}/serveur.txt');
  await Directory(_appDir).rename(old.path);
  try {
    await fresh.rename(_appDir);
  } catch (_) {
    await old.rename(_appDir);
    rethrow;
  }
  try {
    await work.delete(recursive: true);
  } catch (_) {}
  await Process.start(
    '$_appDir/jellyvideo',
    const [],
    workingDirectory: _appDir,
    mode: ProcessStartMode.detached,
  );
  exit(0);
}

/// Renomme un fichier en cours d'utilisation en « nom.old » (ou
/// « nom.1.old »… si un ancien est encore bloqué).
Future<void> _moveAside(File f) async {
  for (var i = 0; i < 20; i++) {
    final old = File(i == 0 ? '${f.path}.old' : '${f.path}.$i.old');
    try {
      if (await old.exists()) await old.delete();
      await f.rename(old.path);
      return;
    } on FileSystemException {
      continue;
    }
  }
  throw Exception('Impossible de remplacer ${f.uri.pathSegments.last}.');
}

/// Au lancement : efface les anciens fichiers laissés par une mise à jour.
Future<void> cleanUpOldFiles() async {
  try {
    if (Platform.isLinux) {
      final old = Directory('$_appDir.old');
      if (await old.exists()) await old.delete(recursive: true);
      return;
    }
    await for (final e in Directory(_appDir).list(recursive: true)) {
      if (e is File && e.path.endsWith('.old')) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  } catch (_) {}
}
