#!/usr/bin/env bash

set -euo pipefail

step() {
  echo "==> $*"
}

# Читает константы компиляции из файла defines.txt.
# Пустые строки и комментарии игнорируются.
load_library_defines() {
  local tool_dir defines_file line

  tool_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  defines_file="$tool_dir/defines.txt"

  if [[ ! -f "$defines_file" ]]; then
    echo "Error: defines file not found: $defines_file" >&2
    return 1
  fi

  LIBRARY_DEFINES=()

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    if [[ -n "$line" ]]; then
      LIBRARY_DEFINES+=("$line")
    fi
  done < "$defines_file"

  readonly LIBRARY_DEFINES
}

# Читает package name из pubspec.yaml
get_dart_package_name() {
  local tool_dir project_root pubspec_file package_name

  tool_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  project_root="$(dirname "$tool_dir")"
  pubspec_file="$project_root/pubspec.yaml"

  if [[ ! -f "$pubspec_file" ]]; then
    echo "Error: pubspec.yaml not found: $pubspec_file" >&2
    return 1
  fi

  package_name="$(awk '/^name:/ { print $2; exit }' "$pubspec_file")"

  if [[ -z "$package_name" ]]; then
    echo "Error: package name not found in $pubspec_file" >&2
    return 1
  fi

  printf '%s\n' "$package_name"
}
