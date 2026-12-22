/// Ce qui change entre la version web et l'application (Windows, Linux).
library;

export 'platform_web.dart' if (dart.library.io) 'platform_native.dart';
