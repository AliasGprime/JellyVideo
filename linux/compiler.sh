#!/usr/bin/env bash
# Compile JellyVideo pour Linux et prépare le paquet .tar.gz.
#
#   bash linux/compiler.sh DOSSIER_DE_TRAVAIL DOSSIER_DU_PAQUET
#
# À lancer sur Arch Linux ou CachyOS (ou dans WSL), avec Flutter et :
#   pacman -S --needed clang cmake ninja pkgconf gtk3 mpv patch
# Les sources sont copiées dans le dossier de travail : celles-ci ne sont
# pas modifiées.
set -euo pipefail
src="$(cd "$(dirname "$0")/.." && pwd)"
work="$1"
out="$2"
export PUB_CACHE="$work/pub-cache"
mkdir -p "$work/src" "$out"
rm -rf "$work/src/lib" "$work/src/linux"
tar -C "$src" --exclude=linux/flutter/ephemeral -cf - \
  lib linux pubspec.yaml pubspec.lock analysis_options.yaml .metadata |
  tar -C "$work/src" -xf -
cd "$work/src"
flutter pub get --enforce-lockfile | tail -1

# Correction du module vidéo (voir media_kit_video.patch).
plugin="$PUB_CACHE/hosted/pub.dev/media_kit_video-2.0.1"
if [ ! -f "$plugin/linux/isolated_egl.cc" ]; then
  patch -d "$plugin" -p1 <linux/media_kit_video.patch
fi

flutter build linux --release 2>&1 | tail -15
version="$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)"
rm -rf "$work/paquet"
mkdir -p "$work/paquet/JellyVideo"
cp -r build/linux/x64/release/bundle/. linux/paquet/. "$work/paquet/JellyVideo/"
cp "$src/web/icons/Icon-512.png" "$work/paquet/JellyVideo/jellyvideo.png"
rm -f "$work/paquet/JellyVideo/serveur.txt" # jamais d'adresse dans le paquet
find "$work/paquet" -type f -exec chmod 644 {} +
chmod 755 "$work/paquet/JellyVideo/"{jellyvideo,desinstaller.sh}
tar -C "$work/paquet" --sort=name --owner=0 --group=0 --numeric-owner \
  -czf "$out/JellyVideo-Linux-$version.tar.gz" JellyVideo
ls -l "$out/JellyVideo-Linux-$version.tar.gz"
