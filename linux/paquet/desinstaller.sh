#!/usr/bin/env bash
# Enlève JellyVideo installé par installer-linux.sh. mpv et GTK restent.
set -euo pipefail
main() {
  local app=org.jellyvideo.jellyvideo
  local data="${XDG_DATA_HOME:-$HOME/.local/share}"
  rm -rf "$data/JellyVideo" "$data/JellyVideo.old" "$data/JellyVideo.new"
  rm -f "$data/applications/$app.desktop" \
    "$data/icons/hicolor/512x512/apps/$app.png" "$HOME/.local/bin/jellyvideo"
  update-desktop-database "$data/applications" 2>/dev/null || true
  echo "JellyVideo est enlevé. Vos réglages sont encore dans $data/$app"
  echo "(effacez ce dossier pour tout oublier, connexion comprise)."
}
main
