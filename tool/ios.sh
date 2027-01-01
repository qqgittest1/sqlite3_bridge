#!/usr/bin/env bash

set -euo pipefail

readonly TARGET_OS=ios
readonly LIBRARY_EXTENSION=dylib

readonly TARGET_ARCH="arm64"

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
echo "TARGET_ARCH: $TARGET_ARCH"
echo ""
echo "OPTIMIZATION_FLAG: $OPTIMIZATION_FLAG"
echo "IOS_MIN_VERSION: $IOS_MIN_VERSION"
echo ""
echo "DEFINES:"
printf '  %s\n' "${LIBRARY_DEFINES[@]}"

if [[ $# -ne 1 ]]; then
  echo "Error: platform is required. Use: <device|simulator>." >&2
  exit 1
fi
readonly TARGET_PLATFORM="$1"
echo "TARGET_PLATFORM: $TARGET_PLATFORM"

case "$TARGET_PLATFORM" in
  device)
    SDK_NAME="iphoneos"
    MIN_VERSION_FLAG="-miphoneos-version-min=${IOS_MIN_VERSION}"
    ;;
  simulator)
    SDK_NAME="iphonesimulator"
    MIN_VERSION_FLAG="-mios-simulator-version-min=${IOS_MIN_VERSION}"
    ;;
  *)
    echo "Error: unsupported platform '$TARGET_PLATFORM'. Use: device or simulator." >&2
    exit 1
    ;;
esac

case "$TARGET_ARCH" in
  arm64)
    IOS_ARCH="arm64"
    ;;
  *)
    echo "Error: unsupported architecture '$TARGET_ARCH'. Use: arm64." >&2
    exit 1
    ;;
esac

HOST_TRIPLET="${IOS_ARCH}-apple-darwin"

SDK_PATH="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
if [[ -z "$SDK_PATH" || ! -d "$SDK_PATH" ]]; then
  echo "Error: SDK not found for $SDK_NAME." >&2
  exit 1
fi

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
  "-arch $IOS_ARCH"
  "-isysroot $SDK_PATH"
  "$MIN_VERSION_FLAG"
)
echo "CFLAGS: ${CFLAGS[*]}"

LDFLAGS=(
  "${MACHO_LDFLAGS[@]}"
  "-arch $IOS_ARCH"
  "-isysroot $SDK_PATH"
  "$MIN_VERSION_FLAG"
)
echo "LDFLAGS: ${LDFLAGS[*]}"

CC=clang
echo "CC: $CC"

CC="$CC" \
CFLAGS="${CFLAGS[*]}" \
LDFLAGS="${LDFLAGS[*]}" \
  "$SRC_DIR/configure" \
  --host="$HOST_TRIPLET" \
  --disable-tcl \
  > /dev/null

step "Building library..."
make -j"$(sysctl -n hw.logicalcpu)" libsqlite3.dylib > /dev/null

step "Creating output directory..."
readonly OUT_DIR="$PREBUILT_DIR/$TARGET_OS/$TARGET_PLATFORM/$TARGET_ARCH"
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
