#!/bin/bash
set -euo pipefail

# Cross-compile Horizon (Minecraft Rust Edition) for R36S / RK3326 (Cortex-A35, dArkOSRE Debian Trixie aarch64)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST_BIN="${SCRIPT_DIR}/../dist_r36s/horizon/bin"

if [ -f "$HOME/.cargo/env" ]; then
    # shellcheck disable=SC1091
    source "$HOME/.cargo/env"
fi

export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-/usr/lib/aarch64-linux-gnu/pkgconfig}"
export CC_aarch64_unknown_linux_gnu="${CC_aarch64_unknown_linux_gnu:-aarch64-linux-gnu-gcc}"
export CXX_aarch64_unknown_linux_gnu="${CXX_aarch64_unknown_linux_gnu:-aarch64-linux-gnu-g++}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${SCRIPT_DIR}/target}"

# Explicitly enforce Cortex-A35 pipeline scheduling + NEON/FP-ARMv8
export RUSTFLAGS="-C target-cpu=cortex-a35 -C target-feature=+neon,+fp-armv8 -C link-arg=-Wl,--as-needed"

cd "${SCRIPT_DIR}"

echo "=== Building horizon-client for R36S (aarch64 Cortex-A35) ==="
cargo build --release -p horizon-client --bin horizon-client --target aarch64-unknown-linux-gnu

echo "=== Building horizon-ctl for R36S (aarch64 Cortex-A35) ==="
cargo build --release -p horizon-client-lib --bin horizon-ctl --target aarch64-unknown-linux-gnu

echo "=== Building horizon-prepare for R36S (aarch64 Cortex-A35) ==="
cargo build --release -p horizon-prepare --bin horizon-prepare --target aarch64-unknown-linux-gnu

mkdir -p "${DIST_BIN}"
RELEASE_DIR="${CARGO_TARGET_DIR}/aarch64-unknown-linux-gnu/release"
cp "${RELEASE_DIR}/horizon-client" "${DIST_BIN}/"
cp "${RELEASE_DIR}/horizon-ctl" "${DIST_BIN}/"
cp "${RELEASE_DIR}/horizon-prepare" "${DIST_BIN}/"
chmod +x "${DIST_BIN}"/*

echo "=== Build finished! Staging binaries in ${DIST_BIN} ==="
ls -lh "${DIST_BIN}"
file "${DIST_BIN}/horizon-client"
