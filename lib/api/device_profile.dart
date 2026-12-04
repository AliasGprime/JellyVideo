/// Profil d'appareil envoyé à Jellyfin : ce que le lecteur sait lire tel
/// quel. Navigateur : selon ses capacités ; application Windows : presque
/// tout (mpv).
library;

export 'device_profile_web.dart'
    if (dart.library.io) 'device_profile_native.dart';
