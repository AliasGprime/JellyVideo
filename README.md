# JellyVideo

Films et séries de votre serveur [Jellyfin](https://jellyfin.org), dans le navigateur.
Application Flutter web, cousine de JellyMusic.

- Accueil : Continuer à regarder, À suivre, derniers ajouts
- Films, Séries (saisons et épisodes) et Collections, avec barre A-Z, tri et filtre « non vus »
- Recherche
- Lecteur : reprise, sous-titres, pistes audio, qualité, épisode suivant automatique, plein écran
- `serveur.txt` à côté de la page pour imposer l'adresse du serveur (voir `web/serveur.exemple.txt`)

Compilation : `flutter build web --release --no-web-resources-cdn`, puis copier `build/web`
sur le serveur web (voir `web/LISEZMOI-INSTALLATION.txt`).

Applications Windows (`flutter build windows --release`) et Linux, pour CachyOS et Arch
(`bash linux/compiler.sh`), proposées par le site dans `App/`. Sur Linux, le bouton
« Téléchargement » donne la commande qui installe tout (`web/App/installer-linux.sh`).

Lecture HLS : [hls.js](https://github.com/video-dev/hls.js) (licence Apache 2.0, `web/hls/`).
