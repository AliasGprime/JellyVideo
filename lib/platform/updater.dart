/// Mise à jour automatique de l'application Windows (rien sur le web).
library;

export 'updater_web.dart' if (dart.library.io) 'updater_native.dart';
