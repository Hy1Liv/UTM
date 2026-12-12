#!/usr/bin/env bash
# Compiles and runs the original ePhone ARMv6 + Thumb engine tests on the host.
# Needs a C11 compiler (gcc or clang). The iOS build compiles the same C files.
# Sanitizers are on by default; use SANITIZE=0 on a host without their runtime.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CC=${CC:-cc}
CFLAGS=(-std=c11 -Wall -Wextra -Werror)
if [[ ${SANITIZE:-1} == 1 ]]; then
    CFLAGS+=(-fsanitize=address,undefined)
fi

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

"$CC" "${CFLAGS[@]}" -I"$ROOT/Engine/src" \
    "$ROOT/Engine/src/ep_cpu.c" \
    "$ROOT/Engine/tests/test_cpu.c" \
    -o "$OUT/test_cpu"
"$OUT/test_cpu"

"$CC" "${CFLAGS[@]}" -I"$ROOT/Engine/src" \
    "$ROOT/Engine/src/ep_bus.c" \
    "$ROOT/Engine/tests/test_bus.c" \
    -o "$OUT/test_bus"
"$OUT/test_bus"

"$CC" "${CFLAGS[@]}" -I"$ROOT/Engine/src" -I"$ROOT/Engine/include" \
    "$ROOT/Engine/src/ep_bus.c" \
    "$ROOT/Engine/src/ep_cpu.c" \
    "$ROOT/Engine/src/ep_rom.c" \
    "$ROOT/Engine/src/ep_ios_boot.c" \
    "$ROOT/Engine/src/ep_engine.c" \
    "$ROOT/Engine/tests/test_engine.c" \
    -o "$OUT/test_engine"
"$OUT/test_engine"

"$CC" "${CFLAGS[@]}" -I"$ROOT/Engine/src" -I"$ROOT/Engine/include" \
    "$ROOT/Engine/src/ep_bus.c" \
    "$ROOT/Engine/src/ep_cpu.c" \
    "$ROOT/Engine/src/ep_rom.c" \
    "$ROOT/Engine/src/ep_ios_boot.c" \
    "$ROOT/Engine/src/ep_engine.c" \
    "$ROOT/Engine/tests/test_ios_boot.c" \
    -o "$OUT/test_ios_boot"
"$OUT/test_ios_boot"
