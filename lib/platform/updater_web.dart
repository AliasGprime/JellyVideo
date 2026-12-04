import 'app_download.dart';

/// Le site web est toujours à jour : rien à faire.
const bool canSelfUpdate = false;

Future<AppDownload?> fetchUpdate(String site) async => null;

Future<bool> appFolderWritable() async => false;

Future<void> installUpdate(
  AppDownload d,
  void Function(int received, int? total) onProgress,
) async {}

Future<void> cleanUpOldFiles() async {}
