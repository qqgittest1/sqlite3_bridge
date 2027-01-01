#!/usr/bin/env bash

set -euo pipefail

readonly TARGET_OS=macos
readonly LIBRARY_EXTENSION=dylib

source "$(dirname "${BASH_SOURCE[0]}")/_config.sh"

step "Build options"
echo "PROJECT_ROOT: $PROJECT_ROOT"
echo ""
echo "SRC_DIR: $SRC_DIR"
echo "PREBUILT_DIR: $PREBUILT_DIR"
echo ""
echo "OUTPUT_LIBRARY_NAME: $OUTPUT_LIBRARY_NAME"
echo "VENDOR_LIBRARY_NAME: $VENDOR_LIBRARY_NAME"
echo "LIBRARY_EXTENSION: $LIBRARY_EXTENSION"
echo ""
echo "TARGET_OS: $TARGET_OS"
echo ""
echo "OPTIMIZATION_FLAG: $OPTIMIZATION_FLAG"
echo "MACOS_MIN_VERSION: $MACOS_MIN_VERSION"
echo ""
echo "DEFINES:"
printf '  %s\n' "${LIBRARY_DEFINES[@]}"

step "Detecting target architecture..."
HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  x86_64|amd64)
    TARGET_ARCH="x64"
    ;;
  aarch64|arm64)
    TARGET_ARCH="arm64"
    ;;
  *)
    echo "Error: unsupported architecture '$HOST_ARCH'." >&2
    exit 1
    ;;
esac
readonly TARGET_ARCH
echo "TARGET_ARCH: $TARGET_ARCH"

step "Prepare temporary directory..."
TMP_DIR="$(mktemp -d -t "${OUTPUT_LIBRARY_NAME}_XXXXXX")"
readonly TMP_DIR
trap 'rm -rf "$TMP_DIR"' EXIT

step "Changing directory to $TMP_DIR..."
cd "$TMP_DIR"

step "Configuring library..."

CFLAGS=(
  "$OPTIMIZATION_FLAG"
  "${SECURITY_CFLAGS[@]}"
  "${LIBRARY_DEFINES[@]}"
  "-mmacosx-version-min=${MACOS_MIN_VERSION}"
)
echo "CFLAGS: ${CFLAGS[*]}"

LDFLAGS=(
  "${MACHO_LDFLAGS[@]}"
  "-mmacosx-version-min=${MACOS_MIN_VERSION}"
)
echo "LDFLAGS: ${LDFLAGS[*]}"

CC=clang
echo "CC: $CC"

CC="$CC" \
CFLAGS="${CFLAGS[*]}" \
LDFLAGS="${LDFLAGS[*]}" \
  "$SRC_DIR/configure" \
  --disable-tcl \
  > /dev/null

step "Building library..."
make -j"$(sysctl -n hw.logicalcpu)" libsqlite3.dylib > /dev/null

step "Creating output directory..."
readonly OUT_DIR="$PREBUILT_DIR/$TARGET_OS/$TARGET_ARCH"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

step "Copying files to output directory..."
readonly OUT_LIBRARY_FILE=lib$OUTPUT_LIBRARY_NAME.$LIBRARY_EXTENSION
readonly OUT_LIBRARY_PATH="$OUT_DIR/$OUT_LIBRARY_FILE"
cp -L "$TMP_DIR/lib$VENDOR_LIBRARY_NAME.$LIBRARY_EXTENSION" "$OUT_LIBRARY_PATH"
mkdir -p "$OUT_DIR/include"
cp "$TMP_DIR/sqlite3.h" "$OUT_DIR/include/"

# Фиксируем собственные @rpath/@loader_path, чтобы dylib была переносимой
# и находила зависимости рядом с собой.
readonly INSTALL_NAME="@rpath/lib${OUTPUT_LIBRARY_NAME}.${LIBRARY_EXTENSION}"
install_name_tool \
  -id "$INSTALL_NAME" \
  "$OUT_LIBRARY_PATH"

# Проверка install name
ACTUAL_INSTALL_NAME="$(otool -D "$OUT_LIBRARY_PATH" | sed -n '2p')"
if [ "$ACTUAL_INSTALL_NAME" != "$INSTALL_NAME" ]; then
  echo "Error: unexpected install name '$ACTUAL_INSTALL_NAME', expected '$INSTALL_NAME'." >&2
  exit 1
fi

# Команда может завершиться ошибкой, если указанный путь уже существует.
install_name_tool \
  -add_rpath "@loader_path" \
  "$OUT_LIBRARY_PATH" 2>/dev/null || true

# После применения install_name_tool требуется обновить подпись файла.
codesign --force --sign - "$OUT_LIBRARY_PATH"

step "$OUTPUT_LIBRARY_NAME build completed."
echo "Output: $OUT_LIBRARY_PATH"
