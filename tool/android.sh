#!/usr/bin/env bash

set -euo pipefail

readonly TARGET_OS=android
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
echo "ANDROID_MIN_API_LEVEL: $ANDROID_MIN_API_LEVEL"
echo ""
echo "DEFINES:"
printf '  %s\n' "${LIBRARY_DEFINES[@]}"

if [[ $# -ne 1 ]]; then
  echo "Error: architecture is required. Use: arm64, arm32, x64." >&2
  exit 1
fi
TARGET_ARCH="$1"
case "$TARGET_ARCH" in
  arm64)
    TRIPLET="aarch64-linux-android"
    MAX_PAGE_SIZE=$((16 * 1024))
    ;;
  arm32)
    TRIPLET="armv7a-linux-androideabi"
    MAX_PAGE_SIZE=$((4 * 1024))
    ;;
  x64)
    TRIPLET="x86_64-linux-android"
    MAX_PAGE_SIZE=$((16 * 1024))
    ;;
  *)
    echo "Unsupported architecture: $TARGET_ARCH" >&2
    exit 1
    ;;
esac
readonly TARGET_ARCH
readonly MAX_PAGE_SIZE
echo "TARGET_ARCH: $TARGET_ARCH"
echo "MAX_PAGE_SIZE: $MAX_PAGE_SIZE"

# Поиск каталога NDK со следующими приоритетами:
# - ANDROID_NDK_HOME
# - ANDROID_NDK_PATH
# - ANDROID_NDK_ROOT
# - ANDROID_NDK
# - $ANDROID_HOME/ndk/* по убыванию версий
# - $ANDROID_SDK_ROOT/ndk/* по убыванию версий
NDK_CANDIDATES=()
for candidate in \
    "${ANDROID_NDK_HOME:-}" \
    "${ANDROID_NDK_PATH:-}" \
    "${ANDROID_NDK_ROOT:-}" \
    "${ANDROID_NDK:-}"; do
  if [[ -n "$candidate" ]]; then
    NDK_CANDIDATES+=("$candidate")
  fi
done
for sdk_dir in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
  if [[ -n "$sdk_dir" && -d "$sdk_dir/ndk" ]]; then
    while IFS= read -r ndk_dir; do
      NDK_CANDIDATES+=("$ndk_dir")
    done < <(find "$sdk_dir/ndk" -mindepth 1 -maxdepth 1 -type d | sort -Vr)
  fi
done

# Android toolchain хранит каталоги с компилятором внутри папок,
# в пути к которым есть секция HOST_TAG, обозначающая платформу,
# на которой запускается компилятор. Значение HOST_TAG зависит
# от ОС и от архитектуры процессора.
HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"

echo "HOST_OS: $HOST_OS"
echo "HOST_ARCH: $HOST_ARCH"

# В текущий момент используется сборка только на linux, при необходимости
# могут быть добавлены другие платформы сборки.
case "$HOST_OS" in
  Linux)
    case "$HOST_ARCH" in
      x86_64)  HOST_TAG="linux-x86_64" ;;
      aarch64) HOST_TAG="linux-aarch64" ;;
      *)
        echo "Error: Unsupported Linux architecture: $HOST_ARCH. Supported: x86_64, aarch64." >&2
        exit 1
        ;;
    esac
    ;;
  *)
    echo "Unsupported host OS: $HOST_OS" >&2
    exit 1
    ;;
esac
echo "HOST_TAG: $HOST_TAG"

NDK_DIR=""
TOOLCHAIN=""
for candidate in ${NDK_CANDIDATES[@]+"${NDK_CANDIDATES[@]}"}; do
  candidate_toolchain="$candidate/toolchains/llvm/prebuilt/$HOST_TAG"
  if [ -d "$candidate_toolchain" ]; then
    NDK_DIR="$candidate"
    TOOLCHAIN="$candidate_toolchain"
    break
  fi
done
if [ -z "$TOOLCHAIN" ]; then
  echo "Error: NDK toolchain not found for host $HOST_OS/$HOST_ARCH." >&2
  echo "Checked: ${NDK_CANDIDATES[*]:-none}" >&2
  exit 1
fi
echo "NDK: $NDK_DIR"
echo "TOOLCHAIN: $TOOLCHAIN"

case "$TARGET_ARCH" in
  arm64)
    CC="$TOOLCHAIN/bin/aarch64-linux-android${ANDROID_MIN_API_LEVEL}-clang"
    ;;
  arm32)
    CC="$TOOLCHAIN/bin/armv7a-linux-androideabi${ANDROID_MIN_API_LEVEL}-clang"
    ;;
  x64)
    CC="$TOOLCHAIN/bin/x86_64-linux-android${ANDROID_MIN_API_LEVEL}-clang"
    ;;
esac

if [ ! -x "$CC" ]; then
  echo "Error: Clang not found in the NDK toolchain: $CC" >&2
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
  "--target=${TRIPLET}${ANDROID_MIN_API_LEVEL}"
)
echo "CFLAGS: ${CFLAGS[*]}"

# Android 15+ требует от 64-битных библиотек поддержки страниц 16 KB.
# Для 32-битного arm32 достаточно 4 KiB. Для настройки поддержки
# страниц применяется параметр max-page-size.
LDFLAGS=(
  -llog
  "${ELF_LDFLAGS[@]}"
  "-Wl,-z,max-page-size=$MAX_PAGE_SIZE"
  "-Wl,-soname,lib${OUTPUT_LIBRARY_NAME}.${LIBRARY_EXTENSION}"
)
echo "LDFLAGS: ${LDFLAGS[*]}"

echo "CC: $CC"

CC="$CC" \
CFLAGS="${CFLAGS[*]}" \
LDFLAGS="${LDFLAGS[*]}" \
  "$SRC_DIR/configure" \
  --host="$TRIPLET" \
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

patchelf --set-rpath "\$ORIGIN" "$OUT_LIBRARY_PATH"

# Проверка SONAME
ACTUAL_SONAME="$(patchelf --print-soname "$OUT_LIBRARY_PATH")"
if [ "$ACTUAL_SONAME" != "$OUT_LIBRARY_FILE" ]; then
  echo "Error: unexpected SONAME '$ACTUAL_SONAME', expected '$OUT_LIBRARY_FILE'." >&2
  exit 1
fi

# Проверка выравнивания, используемого в библиотеке. Настраивается
# при компиляции через параметр max-page-size. Для android 15+ требуется
# поддержка страниц 16 KB.
LOAD_ALIGNS="$(readelf -lW "$OUT_LIBRARY_PATH" | awk '/LOAD/ { print $NF }')"
while IFS= read -r segment_align; do
  if (( 16#${segment_align#0x} < MAX_PAGE_SIZE )); then
    echo "Error: segment alignment '$segment_align' is less than $MAX_PAGE_SIZE." >&2
    exit 1
  fi
done <<< "$LOAD_ALIGNS"

step "$OUTPUT_LIBRARY_NAME build completed."
echo "Output: $OUT_LIBRARY_PATH"
