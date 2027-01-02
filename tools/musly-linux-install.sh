#!/usr/bin/env bash
# Baut Musly für Linux und trägt es ins Startmenü ein. Kein root nötig.
# Aufruf im Projektordner:  bash tools/musly-linux-install.sh
# Entfernen:                bash tools/musly-linux-install.sh --remove
set -euo pipefail

id=com.devid.musly
# Nicht ~/.local/share/musly: Dort würde Musly seine Daten ablegen.
app="$HOME/.local/opt/musly"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
desktop="$data/applications/$id.desktop"
icon="$data/icons/hicolor/512x512/apps/$id.png"

if [[ "${1:-}" == "--remove" ]]; then
  rm -rf "$app" "$desktop" "$icon"
  echo "Musly ist entfernt. Einstellungen und Downloads liegen noch in $data/$id"
  exit 0
fi

cd "$(dirname "$0")/.."
# Ältere Plugins verlangen eine CMake-Version, die CMake 4 sonst ablehnt.
export CMAKE_POLICY_VERSION_MINIMUM=3.5
flutter pub get
flutter build linux --release

bundle=$(ls -d build/linux/*/release/bundle | head -n 1)
# Erst fertig kopieren, dann tauschen
rm -rf "$app.neu"
mkdir -p "$(dirname "$app")" "$(dirname "$desktop")" "$(dirname "$icon")"
cp -r "$bundle" "$app.neu"
rm -rf "$app"
mv "$app.neu" "$app"
cp tools/musly-linux.png "$icon"

cat > "$desktop" <<EOD
[Desktop Entry]
Type=Application
Name=Musly
Comment=Musik von Navidrome
Exec="$app/musly"
Icon=$id
Terminal=false
Categories=AudioVideo;Audio;Player;
StartupWMClass=$id
EOD

if command -v kbuildsycoca6 >/dev/null; then kbuildsycoca6 >/dev/null 2>&1 || true; fi
echo "Fertig. Musly steht jetzt im Startmenü."
