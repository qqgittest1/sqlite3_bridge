#!/usr/bin/env bash

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/_config.sh"

readonly API_FILE="$PROJECT_ROOT/lib/api.g.dart"

step "Prepare temporary directory..."
TMP_DIR="$(mktemp -d -t "${OUTPUT_LIBRARY_NAME}_XXXXXX")"
readonly TMP_DIR
trap 'rm -rf "$TMP_DIR"' EXIT

step "Changing directory to $TMP_DIR..."
cd "$TMP_DIR"

step "Configuring library..."
echo "DEFINES:"
printf '  %s\n' "${LIBRARY_DEFINES[@]}"

CFLAGS="${LIBRARY_DEFINES[*]}" "$SRC_DIR/configure" > /dev/null

step "Generating amalgamation files..."
make sqlite3.c > /dev/null
if [ ! -f "$TMP_DIR/sqlite3.c" ] || [ ! -f "$TMP_DIR/sqlite3.h" ]; then
  echo "Amalgamation generation failed" >&2
  exit 1
fi

step "Changing directory to $PROJECT_ROOT..."
cd "$PROJECT_ROOT"

ARGS=()

for define in "${LIBRARY_DEFINES[@]}"; do
  ARGS+=(--cflag "$define")
done

ARGS+=(--header "$TMP_DIR/sqlite3.h")

step "Generating bindings..."
PACKAGE_NAME="$(get_dart_package_name)"
dart run libffigen:make \
  "${ARGS[@]}" \
  --asset-package "$PACKAGE_NAME" \
  --asset-id "$OUTPUT_LIBRARY_NAME" \
  --output "$API_FILE"
