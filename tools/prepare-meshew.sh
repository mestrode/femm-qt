#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 mestrode
#
# prepare-meshew.sh - build the pinned meshew-capi staticlib for the default
# mesher and write the initial CMake cache that consumes it.
#
# The single source of truth for which meshew commit femm-qt builds against
# is meshew.pin in the repository root: one full 40-hex commit SHA, read by
# CI, this script and CMake alike. This script:
#
#   1. locates the meshew checkout: $MESHEW_DIR if set, otherwise
#      $RUNNER_TEMP/meshew on a GitHub runner, otherwise ../meshew beside
#      the femm-qt checkout. A missing DEFAULT checkout is cloned at the
#      pin; a missing explicitly-set MESHEW_DIR is an error.
#   2. verifies an existing checkout READ-ONLY: canonical remote and exact
#      pinned SHA. No fetch, no reset, no checkout -- a mismatch is an
#      error; the pin moves only by pull request.
#   3. installs the toolchain channel from the PINNED rust-toolchain.toml
#      (femm-qt carries no Rust version of its own) and runs
#      `cargo build -p meshew-capi --release`.
#   4. parses rustc's `--print native-static-libs` note into
#      MESHEW_NATIVE_LIBS and writes build/meshew-cache.cmake holding
#      MESHEW_DIR and MESHEW_NATIVE_LIBS. Configure with
#      `cmake -C build/meshew-cache.cmake`.
#
# The vendored tangle fallback (FEMM_TANGLE=ON) never runs this script and
# needs neither Rust nor a meshew checkout.

set -euo pipefail

# Work from the femm-qt source root (this script lives in tools/).
cd "$(dirname "$(readlink -f "$0")")/.."
FEMM_ROOT="$(pwd)"

PIN_FILE="meshew.pin"
MESHEW_REMOTE="https://github.com/mestrode/meshew.git"
STATICLIB_REL="target/release/libmeshew_capi.a"

die() { echo "ERROR: $*" >&2; exit 1; }

# ---- The pin -----------------------------------------------------------
[ -f "$PIN_FILE" ] || die "$PIN_FILE not found in the repository root."
PIN="$(tr -d '[:space:]' < "$PIN_FILE")"
if [ ${#PIN} -ne 40 ] || [ -n "$(printf '%s' "$PIN" | tr -d '0-9a-f')" ]; then
    die "$PIN_FILE must hold exactly one full 40-character lowercase hex commit SHA (got '$PIN')."
fi

# ---- Where the checkout lives -------------------------------------------
if [ -n "${MESHEW_DIR:-}" ]; then
    MESHEW_DIR_EXPLICIT=1
elif [ -n "${RUNNER_TEMP:-}" ]; then
    MESHEW_DIR="$RUNNER_TEMP/meshew"
    MESHEW_DIR_EXPLICIT=0
else
    MESHEW_DIR="$FEMM_ROOT/../meshew"
    MESHEW_DIR_EXPLICIT=0
fi

command -v git >/dev/null 2>&1 || die "git is required."

if [ -e "$MESHEW_DIR" ]; then
    # Existing checkouts are read-only here: verify, never mutate.
    [ -d "$MESHEW_DIR/.git" ] || die "$MESHEW_DIR exists but is not a git checkout."
    remote="$(git -C "$MESHEW_DIR" remote get-url origin 2>/dev/null || true)"
    [ "$remote" = "$MESHEW_REMOTE" ] \
        || die "origin of $MESHEW_DIR is '$remote', expected '$MESHEW_REMOTE'."
    head_sha="$(git -C "$MESHEW_DIR" rev-parse HEAD 2>/dev/null)" \
        || die "$MESHEW_DIR has no HEAD to verify (empty repository?)."
    [ "$head_sha" = "$PIN" ] \
        || die "$MESHEW_DIR is at $head_sha, but meshew.pin says $PIN. Update the pin by pull request, or point MESHEW_DIR at the pinned checkout."
else
    [ "$MESHEW_DIR_EXPLICIT" = 0 ] \
        || die "MESHEW_DIR=$MESHEW_DIR does not exist. Set it to an existing checkout, or unset it to use the default."
    git clone "$MESHEW_REMOTE" "$MESHEW_DIR"
    git -C "$MESHEW_DIR" checkout "$PIN"
fi
MESHEW_DIR="$(cd "$MESHEW_DIR" && pwd)"
echo "meshew checkout: $MESHEW_DIR (pin $PIN)"

# ---- Toolchain channel from the pinned rust-toolchain.toml ---------------
cd "$MESHEW_DIR"
[ -f rust-toolchain.toml ] || die "the pinned checkout has no rust-toolchain.toml."
CHANNEL="$(sed -n 's/^channel[[:space:]]*=[[:space:]]*"\(.*\)"/\1/p' rust-toolchain.toml | head -1)"
[ -n "$CHANNEL" ] || die "could not read the toolchain channel from rust-toolchain.toml."
command -v rustup >/dev/null 2>&1 || die "rustup is required (channel $CHANNEL comes from meshew's rust-toolchain.toml)."
rustup toolchain install "$CHANNEL" --profile minimal
command -v cargo >/dev/null 2>&1 || die "cargo not found on PATH after rustup."

# ---- Build the staticlib, capture the native libraries ------------------
mkdir -p target
BUILD_LOG="$MESHEW_DIR/target/prepare-meshew-cargo.log"
echo "Building meshew-capi with cargo (channel $CHANNEL)..."
RUSTFLAGS="--print native-static-libs" cargo build -p meshew-capi --release 2>&1 | tee "$BUILD_LOG"

STATICLIB="$MESHEW_DIR/$STATICLIB_REL"
[ -f "$STATICLIB" ] || die "cargo build succeeded but $STATICLIB is missing."

# One native-static-libs note per crate type; union them, keep order, strip
# a leading -l so CMake links plain library names.
NATIVE_LIBS="$(sed -n 's/.*native-static-libs: //p' "$BUILD_LOG" \
    | tr ' ' '\n' | sed '/^$/d' | awk '!seen[$0]++' | sed 's/^-l//' \
    | paste -sd';' -)"

# ---- Write the initial CMake cache into the femm-qt build tree -----------
mkdir -p "$FEMM_ROOT/build"
CACHE="$FEMM_ROOT/build/meshew-cache.cmake"
cat > "$CACHE" <<EOF
# Generated by tools/prepare-meshew.sh -- do not edit; re-run the script.
# Consume with: cmake -C build/meshew-cache.cmake
set(MESHEW_DIR "$MESHEW_DIR" CACHE PATH "meshew checkout (pin $PIN)")
set(MESHEW_NATIVE_LIBS "$NATIVE_LIBS" CACHE STRING "native libraries reported by rustc for the meshew-capi staticlib")
EOF

echo "Wrote $CACHE"
echo "MESHEW_DIR=$MESHEW_DIR"
echo "MESHEW_NATIVE_LIBS=$NATIVE_LIBS"
