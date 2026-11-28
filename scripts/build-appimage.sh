#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_ID="io.github.pulkitmundra.crunchyroll_ubuntu_desktop"
VERSION="$(node -p "require('${ROOT_DIR}/package.json').version")"
OUT_DIR="${ROOT_DIR}/dist"
WORK_DIR="${APPIMAGE_WORK_DIR:-/tmp/crunchyroll-appimage-build}"
APPDIR="${WORK_DIR}/AppDir"
TOOLS_DIR="${APPIMAGE_TOOLS_DIR:-/tmp/crunchyroll-appimage-tools}"

BASE_APPIMAGE_URL="https://github.com/pulkitmundra/crunchyroll-ubuntu-desktop/releases/download/v2.1.0/Crunchyroll-Linux-1.1.6.AppImage"
BASE_APPIMAGE_SHA256="ba06670fb21c8e5afa1d4241a4bf911fdbfd9b47bc1ed4d449e6d05645cccdfa"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64"

OUT_NAME="Crunchyroll_Ubuntu_Desktop-${VERSION}-x86_64.AppImage"
OUT_PATH="${OUT_DIR}/${OUT_NAME}"
UPDATE_INFO="gh-releases-zsync|pulkitmundra|crunchyroll-ubuntu-desktop|latest|Crunchyroll_Ubuntu_Desktop-*x86_64.AppImage.zsync"

rm -rf "$WORK_DIR"
mkdir -p "$APPDIR" "$OUT_DIR" "$TOOLS_DIR"

echo "==> Preparing Castlabs Electron runtime for v${VERSION}..."
if [ -n "${LOCAL_RUNTIME_DIR:-}" ] && [ -x "${LOCAL_RUNTIME_DIR}/crunchyroll-linux" ]; then
  echo "    Using local runtime directory: ${LOCAL_RUNTIME_DIR}"
  cp -a "${LOCAL_RUNTIME_DIR}/." "$APPDIR/"
else
  BASE_FILE="${TOOLS_DIR}/crunchyroll-base.AppImage"
  if [ ! -f "$BASE_FILE" ] || ! echo "${BASE_APPIMAGE_SHA256}  ${BASE_FILE}" | sha256sum -c - >/dev/null 2>&1; then
    echo "    Downloading pinned Castlabs Electron runtime..."
    curl -fsSL "$BASE_APPIMAGE_URL" -o "$BASE_FILE"
    echo "${BASE_APPIMAGE_SHA256}  ${BASE_FILE}" | sha256sum -c -
  fi
  chmod +x "$BASE_FILE"
  (cd "$WORK_DIR" && "$BASE_FILE" --appimage-extract >/dev/null)
  cp -a "${WORK_DIR}/squashfs-root/." "$APPDIR/"
fi

# Remove legacy AppImage files, old bundled app.asar, and unused SUID sandbox binary
rm -rf \
  "${APPDIR}/resources/app.asar" \
  "${APPDIR}/resources/app" \
  "${APPDIR}/AppRun" \
  "${APPDIR}/.DirIcon" \
  "${APPDIR}/crunchyroll-linux.desktop" \
  "${APPDIR}/crunchyroll-linux.png" \
  "${APPDIR}/chrome-sandbox"

# Install current application source cleanly (dereferencing any symlinks)
mkdir -p "${APPDIR}/resources/app"
cp -rL \
  "${ROOT_DIR}/index.js" \
  "${ROOT_DIR}/preload.js" \
  "${ROOT_DIR}/index.html" \
  "${ROOT_DIR}/package.json" \
  "${ROOT_DIR}/css" \
  "${ROOT_DIR}/js" \
  "${ROOT_DIR}/server" \
  "${APPDIR}/resources/app/"

# Install icons matching the AppStream component ID
ICON_SRC="${APPDIR}/usr/share/icons/hicolor/256x256/apps/crunchyroll-linux.png"
if [ ! -f "$ICON_SRC" ]; then
  echo "ERROR: Expected 256x256 PNG icon at ${ICON_SRC}" >&2
  exit 1
fi

mkdir -p \
  "${APPDIR}/usr/share/icons/hicolor/256x256/apps" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/metainfo"

cp "$ICON_SRC" "${APPDIR}/usr/share/icons/hicolor/256x256/apps/${APP_ID}.png"
ln -sf "usr/share/icons/hicolor/256x256/apps/${APP_ID}.png" "${APPDIR}/${APP_ID}.png"
ln -sf "usr/share/icons/hicolor/256x256/apps/${APP_ID}.png" "${APPDIR}/.DirIcon"

# Install validated .desktop entry (root + usr/share/applications)
cp "${ROOT_DIR}/packaging/${APP_ID}.desktop" "${APPDIR}/${APP_ID}.desktop"
cp "${ROOT_DIR}/packaging/${APP_ID}.desktop" "${APPDIR}/usr/share/applications/${APP_ID}.desktop"

# Install AppStream metainfo XML (naming as *appdata.xml satisfies both appdir-lint.sh and appstreamcli)
cp "${ROOT_DIR}/packaging/${APP_ID}.appdata.xml" "${APPDIR}/usr/share/metainfo/${APP_ID}.appdata.xml"

# Write clean AppRun with sandbox fallback + X11/XWayland ozone support
cat << 'EOF' > "${APPDIR}/AppRun"
#!/bin/sh
set -eu

SELF="$(readlink -f "$0")"
HERE="$(dirname "$SELF")"

export PATH="${HERE}:${HERE}/usr/bin:${PATH}"
export LD_LIBRARY_PATH="${HERE}/usr/lib:${LD_LIBRARY_PATH:-}"
export XDG_DATA_DIRS="${HERE}/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
export ELECTRON_FORCE_IS_PACKAGED=true
export TMPDIR="${XDG_RUNTIME_DIR:-/tmp}"

exec "${HERE}/crunchyroll-linux" \
  --no-sandbox \
  --no-zygote \
  --disable-gpu-sandbox \
  --ozone-platform=x11 \
  "$@"
EOF
chmod 0755 "${APPDIR}/AppRun"
chmod -R a+rX "$APPDIR"

echo "==> Validating desktop entry & AppStream metadata..."
if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "${APPDIR}/${APP_ID}.desktop"
fi
if command -v appstreamcli >/dev/null 2>&1; then
  appstreamcli validate-tree "${APPDIR}"
fi

# Fetch modern appimagetool + static type2-runtime (no legacy libfuse2/glibc runtime dependency)
APPIMAGETOOL="${TOOLS_DIR}/appimagetool-x86_64.AppImage"
RUNTIME_FILE="${TOOLS_DIR}/runtime-x86_64"

if [ ! -x "$APPIMAGETOOL" ]; then
  echo "==> Downloading appimagetool..."
  curl -fsSL "$APPIMAGETOOL_URL" -o "$APPIMAGETOOL"
  chmod +x "$APPIMAGETOOL"
fi
if [ ! -f "$RUNTIME_FILE" ]; then
  echo "==> Downloading static type2-runtime (x86_64)..."
  curl -fsSL "$RUNTIME_URL" -o "$RUNTIME_FILE"
  chmod +x "$RUNTIME_FILE"
fi

echo "==> Packaging ${OUT_NAME}..."
rm -f "${OUT_PATH}" "${OUT_PATH}.zsync"
(
  cd "$OUT_DIR"
  ARCH=x86_64 "$APPIMAGETOOL" --appimage-extract-and-run \
    --runtime-file "$RUNTIME_FILE" \
    -u "$UPDATE_INFO" \
    "$APPDIR" \
    "$OUT_NAME"
)

chmod +x "$OUT_PATH"
ls -lh "$OUT_PATH" "${OUT_PATH}.zsync" 2>/dev/null || ls -lh "$OUT_PATH"
echo "==> Done: ${OUT_PATH}"
