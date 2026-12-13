#!/bin/bash
# Install/update the ARM64 AppImage, desktop entry and OneClick link handlers.
# Adapted from DaVarga/bs-manager's Steam Frame installer (GPL-3.0).
# Use --appimage FILE to install a local AppImage, or --uninstall to remove it.
set -euo pipefail

REPO=${BSM_REPO:-grzesjam/bs-manager}
APP_DIR=$HOME/Applications
APPIMAGE=$APP_DIR/BSManager.AppImage
DATA_DIR=${XDG_DATA_HOME:-$HOME/.local/share}
DESKTOP_DIR=$DATA_DIR/applications
ICON_DIR=$DATA_DIR/icons/hicolor/256x256/apps
DESKTOP_FILE=$DESKTOP_DIR/bs-manager.desktop
SCHEMES=(bsmanager beatsaver bsplaylist modelsaber web+bsmap)

die() { echo "error: $*" >&2; exit 1; }

if [[ ${1:-} == --uninstall && $# == 1 ]]; then
    rm -f "$APPIMAGE" "$DESKTOP_FILE" "$ICON_DIR/bs-manager.png"
    if [[ -d $DESKTOP_DIR ]] && command -v update-desktop-database >/dev/null; then
        update-desktop-database "$DESKTOP_DIR"
    fi
    echo "BSManager removed; application data was kept."
    exit 0
fi

local_appimage=
case ${1:-} in
    "") ;;
    --appimage)
        [[ $# == 2 && -f $2 ]] || die "usage: $0 --appimage FILE"
        local_appimage=$(realpath "$2")
        ;;
    *) die "usage: $0 [--appimage FILE | --uninstall]" ;;
esac
[[ $(uname -m) == aarch64 ]] || die "this AppImage requires ARM64 Linux"

TMP=$(mktemp -d)
trap 'rm -rf -- "$TMP"' EXIT

if [[ -n $local_appimage ]]; then
    source_appimage=$local_appimage
else
    release=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest") || die "could not fetch latest release"
    mapfile -t assets < <(printf '%s' "$release" | python3 -c '
import json, sys
assets = json.load(sys.stdin)["assets"]
apps = [a for a in assets if a["name"].endswith("-arm64.AppImage")]
sums = [a for a in assets if a["name"] == "SHA256SUMS"]
if len(apps) != 1 or len(sums) != 1:
    sys.exit("release must contain one ARM64 AppImage and SHA256SUMS")
print(apps[0]["name"])
print(apps[0]["browser_download_url"])
print(sums[0]["browser_download_url"])
')
    [[ ${#assets[@]} == 3 && ${assets[0]} != */* ]] || die "invalid release assets"
    curl -fL -o "$TMP/${assets[0]}" "${assets[1]}"
    curl -fsSL -o "$TMP/SHA256SUMS" "${assets[2]}"
    (cd "$TMP" && grep -Fx -- "$(sha256sum -- "${assets[0]}")" SHA256SUMS >/dev/null) ||
        die "checksum verification failed"
    source_appimage=$TMP/${assets[0]}
fi

mkdir -p "$APP_DIR" "$DESKTOP_DIR" "$ICON_DIR"
cp "$source_appimage" "$APPIMAGE.new"
chmod +x "$APPIMAGE.new"
(
    cd "$TMP"
    "$APPIMAGE.new" --appimage-extract bs-manager.desktop >/dev/null
    "$APPIMAGE.new" --appimage-extract usr/share/icons/hicolor/256x256/apps/bs-manager.png >/dev/null
) || die "could not extract desktop entry and icon"
sed -e "s|^Exec=AppRun|Exec=\"$APPIMAGE\"|" -e "s|^TryExec=.*||" \
    -e "s|^Icon=.*|Icon=$ICON_DIR/bs-manager.png|" \
    "$TMP/squashfs-root/bs-manager.desktop" > "$TMP/bs-manager.desktop"
grep -q '^Exec="' "$TMP/bs-manager.desktop" || die "unexpected AppImage desktop entry"
mv -f "$APPIMAGE.new" "$APPIMAGE"
cp "$TMP/bs-manager.desktop" "$DESKTOP_FILE"
cp "$TMP/squashfs-root/usr/share/icons/hicolor/256x256/apps/bs-manager.png" "$ICON_DIR/bs-manager.png"
if command -v update-desktop-database >/dev/null; then
    update-desktop-database "$DESKTOP_DIR"
fi
if command -v xdg-mime >/dev/null; then
    for scheme in "${SCHEMES[@]}"; do
        xdg-mime default bs-manager.desktop "x-scheme-handler/$scheme"
    done
fi
echo "Installed $APPIMAGE"
