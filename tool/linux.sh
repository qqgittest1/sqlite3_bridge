#!/usr/bin/env bash

set -euo pipefail

readonly TARGET_OS=linux
readonly LIBRARY_EXTENSION=so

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
)
echo "CFLAGS: ${CFLAGS[*]}"

# SONAME - внутреннее имя разделяемой библиотеки: линкер записывает это имя
# в динамический раздел ELF. Это имя записывается в DT_NEEDED при линковке
# других программ и библиотек с текущей библиотекой. По этому имени загрузчик
# ищет библиотеку при запуске, фактическое имя файла при этом не имеет значения.
LDFLAGS=(
  "${ELF_LDFLAGS[@]}"
  "-Wl,-soname,lib${OUTPUT_LIBRARY_NAME}.${LIBRARY_EXTENSION}"
)
echo "LDFLAGS: ${LDFLAGS[*]}"

CC=gcc
echo "CC: $CC"

CC="$CC" \
CFLAGS="${CFLAGS[*]}" \
LDFLAGS="${LDFLAGS[*]}" \
  "$SRC_DIR/configure" \
  --disable-tcl \
  > /dev/null

step "Building library..."
make -j"$(nproc)" libsqlite3.so > /dev/null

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

# Настройка поиска зависимых библиотек в том же каталоге, в котором
# находится текущая библиотека.
patchelf --set-rpath "\$ORIGIN" "$OUT_LIBRARY_PATH"

# Проверка SONAME
ACTUAL_SONAME="$(patchelf --print-soname "$OUT_LIBRARY_PATH")"
if [ "$ACTUAL_SONAME" != "$OUT_LIBRARY_FILE" ]; then
  echo "Error: unexpected SONAME '$ACTUAL_SONAME', expected '$OUT_LIBRARY_FILE'." >&2
  exit 1
fi

step "$OUTPUT_LIBRARY_NAME build completed."
echo "Output: $OUT_LIBRARY_PATH"
