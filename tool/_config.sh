#!/usr/bin/env bash

# shellcheck disable=SC2034

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
readonly PROJECT_ROOT

readonly SRC_DIR="$PROJECT_ROOT/external"
readonly PREBUILT_DIR="$PROJECT_ROOT/prebuilt"

readonly OUTPUT_LIBRARY_NAME=sqlite3_bridge
readonly VENDOR_LIBRARY_NAME=sqlite3

readonly OPTIMIZATION_FLAG="-O3"

readonly MACOS_MIN_VERSION=12.0
readonly ANDROID_MIN_API_LEVEL=21
readonly IOS_MIN_VERSION=15.0

# Утилиты и LIBRARY_DEFINES
_TOOL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_TOOL_DIR/_utils.sh"
load_library_defines

# Флаги компилятора для защиты исполняемого кода.
SECURITY_CFLAGS=(
  -fstack-protector-strong
  -D_FORTIFY_SOURCE=2 # Флаг требует включенной оптимизации
  -Wformat
  -Wformat-security
)
readonly SECURITY_CFLAGS

# Флаги линковщика для ELF-платформ (linux, android).
ELF_LDFLAGS=(
  "-Wl,-z,relro"
  "-Wl,-z,now"
  "-Wl,-z,noexecstack"
  "-Wl,--build-id=sha1"
)
readonly ELF_LDFLAGS

# Флаги линковщика для Mach-O платформ (macos, ios).
MACHO_LDFLAGS=(
  "-Wl,-headerpad_max_install_names"
)
readonly MACHO_LDFLAGS
