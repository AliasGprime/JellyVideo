# JellyVideo

Films et séries de votre serveur [Jellyfin](https://jellyfin.org), dans le navigateur,
sur Windows et sur Linux. Application Flutter, cousine de
[JellyMusic](https://github.com/AliasGprime/JellyMusic).

## Installation

**CachyOS, Arch Linux** : une seule commande dans un terminal, sans `sudo`.

```sh
curl -fsSL https://github.com/AliasGprime/JellyVideo/releases/latest/download/installer-linux.sh | bash
```

JellyVideo est ensuite dans le menu des applications. Au premier lancement, il demande
l'adresse de votre serveur Jellyfin. Pour mettre à jour, relancez la commande ; pour
l'enlever : `bash ~/.local/share/JellyVideo/desinstaller.sh`

**Windows** : téléchargez `JellyVideo-Windows-….zip` dans les
[versions publiées](https://github.com/AliasGprime/JellyVideo/releases/latest),
décompressez-le et lancez `JellyVideo.exe`.

**Site web** : copiez le contenu de `JellyVideo-Web-….zip` sur votre serveur web
(voir `LISEZMOI-INSTALLATION.txt`).

## Fonctions

- Accueil : Continuer à regarder, À suivre, derniers ajouts
- Films, Séries (saisons et épisodes) et Collections, avec barre A-Z, tri et filtre « non vus »
- Recherche
- Lecteur : reprise, sous-titres, pistes audio, qualité, épisode suivant automatique, plein écran
- `serveur.txt` à côté de la page pour imposer l'adresse du serveur (voir `web/serveur.exemple.txt`)

## Compilation

Site : `flutter build web --release --no-web-resources-cdn`, puis copier `build/web`
sur le serveur web (voir `web/LISEZMOI-INSTALLATION.txt`).

Applications Windows (`flutter build windows --release`) et Linux, pour CachyOS et Arch
(`bash linux/compiler.sh`), proposées par le site dans `App/`. Sur Linux, le bouton
« Téléchargement » donne la commande qui installe tout (`web/App/installer-linux.sh`).

Lecture HLS : [hls.js](https://github.com/video-dev/hls.js) (licence Apache 2.0, `web/hls/`).
