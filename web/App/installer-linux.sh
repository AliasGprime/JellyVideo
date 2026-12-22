#!/usr/bin/env bash
# Installe (ou met à jour) JellyVideo sur CachyOS, Arch Linux et dérivés.
#
# Depuis GitHub :
#   curl -fsSL https://github.com/AliasGprime/JellyVideo/releases/latest/download/installer-linux.sh | bash
#
# Depuis un site JellyVideo (l'adresse du serveur Jellyfin est reprise du site) :
#   curl -fsSL 'http://mon-serveur/video/App/installer-linux.sh' | bash -s -- 'http://mon-serveur/video/'
#
# Tout va dans le dossier personnel (~/.local) ; le mot de passe n'est
# demandé que s'il manque le lecteur mpv ou GTK 3.
set -euo pipefail

main() {
  local app=org.jellyvideo.jellyvideo
  local data="${XDG_DATA_HOME:-$HOME/.local/share}"
  local dir="$data/JellyVideo"
  local site="${1:-}"

  dire() { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
  arret() { printf '\n\033[1;31m%s\033[0m\n' "$*" >&2; exit 1; }

  # Où prendre les fichiers : le site donné, sinon GitHub.
  local source=https://github.com/AliasGprime/JellyVideo/releases/latest/download/
  if [ -n "$site" ]; then
    site="${site%/}/"
    source="${site}App/"
  fi
  [ "$(id -u)" -ne 0 ] || arret "Lancez cette commande sans sudo, avec votre compte habituel."
  [ "$(uname -m)" = x86_64 ] || arret "JellyVideo demande un ordinateur 64 bits (x86_64)."
  command -v pacman >/dev/null || arret "Cet installateur est prévu pour CachyOS et Arch Linux (pacman introuvable)."

  # 1. Le lecteur mpv et GTK 3, s'ils manquent.
  local manque=()
  local p
  for p in mpv gtk3; do
    # -T accepte aussi un paquet qui en remplace un autre (mpv-git…).
    pacman -T "$p" >/dev/null || manque+=("$p")
  done
  if [ "${#manque[@]}" -gt 0 ]; then
    dire "Installation de : ${manque[*]} (votre mot de passe peut être demandé)"
    sudo pacman -S --needed --noconfirm "${manque[@]}" ||
      arret "Échec. Mettez d'abord le système à jour (sudo pacman -Syu), puis relancez la commande."
  fi

  # 2. Téléchargement et vérification.
  local tmp
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  local infos file sum
  infos="$(curl -fsSL "${source}version.json" | tr -d '\n')" ||
    arret "Impossible de lire ${source}version.json."
  infos="$(sed -n 's/.*"linux"[^{]*{\([^}]*\)}.*/\1/p' <<<"$infos")"
  file="$(sed -n 's/.*"file": *"\([A-Za-z0-9._-]*\)".*/\1/p' <<<"$infos")"
  sum="$(sed -n 's/.*"sha256": *"\([0-9a-f]*\)".*/\1/p' <<<"$infos")"
  [ -n "$file" ] && [ -n "$sum" ] || arret "Cette adresse ne propose pas JellyVideo pour Linux."
  dire "Téléchargement de $file"
  curl -fL --progress-bar -o "$tmp/paquet.tar.gz" "${source}$file" || arret "Téléchargement impossible."
  echo "$sum  $tmp/paquet.tar.gz" | sha256sum -c --quiet - || arret "Le fichier téléchargé est abîmé. Relancez la commande."

  # 3. La nouvelle version est préparée à côté, puis prend la place de
  # l'ancienne.
  mkdir -p "$data"
  rm -rf "$dir.new" "$dir.old"
  mkdir "$dir.new"
  tar -xzf "$tmp/paquet.tar.gz" -C "$dir.new" --strip-components=1
  [ -x "$dir.new/jellyvideo" ] || arret "Le fichier téléchargé ne contient pas JellyVideo."
  # Adresse du serveur Jellyfin : celle déjà choisie, sinon celle du site.
  if [ -f "$dir/serveur.txt" ]; then
    cp "$dir/serveur.txt" "$dir.new/"
  elif [ -n "$site" ]; then
    curl -fsSL -o "$dir.new/serveur.txt" "${site}serveur.txt" 2>/dev/null || rm -f "$dir.new/serveur.txt"
  fi
  if [ -d "$dir" ]; then mv "$dir" "$dir.old"; fi
  mv "$dir.new" "$dir"
  rm -rf "$dir.old"

  # 4. Menu des applications, icône et commande « jellyvideo ».
  mkdir -p "$data/applications" "$data/icons/hicolor/512x512/apps" "$HOME/.local/bin"
  cp "$dir/jellyvideo.png" "$data/icons/hicolor/512x512/apps/$app.png"
  cat >"$data/applications/$app.desktop" <<FIN
[Desktop Entry]
Type=Application
Name=JellyVideo
Comment=Films et séries de votre serveur Jellyfin
Exec="$dir/jellyvideo"
Icon=$app
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=$app
FIN
  ln -sfn "$dir/jellyvideo" "$HOME/.local/bin/jellyvideo"
  update-desktop-database "$data/applications" 2>/dev/null || true
  gtk-update-icon-cache -qtf "$data/icons/hicolor" 2>/dev/null || true

  # 5. Vérification : toutes les bibliothèques sont-elles là ?
  local absents
  absents="$(ldd "$dir/jellyvideo" 2>/dev/null | grep 'not found' | sort -u || true)"
  if [ -n "$absents" ]; then
    echo "$absents" >&2
    arret "JellyVideo est installé, mais il manque des éléments du système. Faites « sudo pacman -Syu », puis relancez la commande."
  fi

  dire "JellyVideo est installé. Il est dans le menu des applications."
  echo "Pour l'enlever : bash '$dir/desinstaller.sh'"
}

# Tout est dans une fonction : rien ne se lance si le téléchargement du
# script est coupé en route.
main "$@"
