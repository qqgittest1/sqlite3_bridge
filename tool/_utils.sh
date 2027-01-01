#!/usr/bin/env bash

set -euo pipefail

step() {
  echo "==> $*"
}

# Читает константы компиляции из файла defines.txt.
# Пустые строки и комментарии игнорируются.
# Если файл отсутствует, то переменная LIBRARY_DEFINES будет пустой.
load_library_defines() {
  local tool_dir
  local defines_file
  local line

  LIBRARY_DEFINES=""

  tool_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  defines_file="$tool_dir/defines.txt"

  if [[ ! -f "$defines_file" ]]; then
    return 0
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    if [[ -n "$line" ]]; then
      LIBRARY_DEFINES="$LIBRARY_DEFINES $line"
    fi
  done < "$defines_file"

  readonly LIBRARY_DEFINES
}

load_library_defines

# Выводит список констант компиляции.
print_library_defines() {
  local define

  for define in $LIBRARY_DEFINES; do
    printf '  %s\n' "$define"
  done
}

# Поиск toolchain внутри android ndk каталогов со следующими приоритетами:
#
# - ANDROID_NDK_HOME
# - ANDROID_NDK_PATH
# - ANDROID_NDK_ROOT
# - ANDROID_NDK
# - $ANDROID_HOME/ndk/* по убыванию версий
# - $ANDROID_SDK_ROOT/ndk/* по убыванию версий
find_android_ndk_toolchain() {
  local host_os
  local host_arch
  local host_tag
  local candidate
  local candidate_toolchain
  local sdk_dir
  local ndk_dir
  local -a ndk_candidates=()

  for candidate in \
      "${ANDROID_NDK_HOME:-}" \
      "${ANDROID_NDK_PATH:-}" \
      "${ANDROID_NDK_ROOT:-}" \
      "${ANDROID_NDK:-}"; do
    if [[ -n "$candidate" ]]; then
      ndk_candidates+=("$candidate")
    fi
  done

  for sdk_dir in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
    if [[ -n "$sdk_dir" && -d "$sdk_dir/ndk" ]]; then
      while IFS= read -r ndk_dir; do
        ndk_candidates+=("$ndk_dir")
      done < <(find "$sdk_dir/ndk" -mindepth 1 -maxdepth 1 -type d | sort -Vr)
    fi
  done

  # Android toolchain хранит каталоги с компилятором внутри папок, в пути
  # к которым есть секция HOST_TAG, обозначающая платформу, на которой
  # запускается компилятор. Значение HOST_TAG зависит от ОС и от архитектуры
  # процессора.
  host_os="$(uname -s)"
  host_arch="$(uname -m)"

  # В текущий момент используется сборка только на linux, при необходимости
  # могут быть добавлены другие платформы сборки.
  case "$host_os" in
    Linux)
      case "$host_arch" in
        x86_64)  host_tag="linux-x86_64" ;;
        aarch64) host_tag="linux-aarch64" ;;
        *)
          echo "Error: Unsupported Linux architecture: $host_arch. Supported: x86_64, aarch64." >&2
          return 1
          ;;
      esac
      ;;
    *)
      echo "Error: Unsupported host OS: $host_os" >&2
      return 1
      ;;
  esac

  for candidate in ${ndk_candidates[@]+"${ndk_candidates[@]}"}; do
    candidate_toolchain="$candidate/toolchains/llvm/prebuilt/$host_tag"
    if [[ -d "$candidate_toolchain" ]]; then
      printf '%s\n' "$candidate_toolchain"
      return 0
    fi
  done

  echo "Error: NDK toolchain not found for host $host_os/$host_arch." >&2
  echo "Checked: ${ndk_candidates[*]:-none}" >&2
  return 1
}

# Поиск пути к компилятору для указанной архитектуры и API level:
# CC="$(get_android_compiler "$TARGET_ARCH" "$ANDROID_MIN_API_LEVEL")"
get_android_compiler() {
  local target_arch="$1"
  local min_api_level="$2"
  local toolchain compiler

  toolchain="$(find_android_ndk_toolchain)" || return 1

  case "$target_arch" in
    arm64)
      compiler="$toolchain/bin/aarch64-linux-android${min_api_level}-clang"
      ;;
    arm32)
      compiler="$toolchain/bin/armv7a-linux-androideabi${min_api_level}-clang"
      ;;
    x64)
      compiler="$toolchain/bin/x86_64-linux-android${min_api_level}-clang"
      ;;
    *)
      echo "Error: Unsupported Android architecture: $target_arch" >&2
      return 1
      ;;
  esac

  if [[ ! -x "$compiler" ]]; then
    echo "Error: Clang not found in the NDK toolchain: $compiler" >&2
    return 1
  fi

  printf '%s\n' "$compiler"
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
