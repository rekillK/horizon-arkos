#!/bin/bash
# ==============================================================================
# Dependency & Mesa/Panfrost Checker for Horizon on dArkOSRE-R36 (Debian Trixie aarch64)
# ==============================================================================
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR="${SCRIPT_DIR}/bin"
LIBS_DIR="${SCRIPT_DIR}/libs"

export LD_LIBRARY_PATH="${LIBS_DIR}:${LD_LIBRARY_PATH:-/usr/lib/aarch64-linux-gnu:/usr/lib:/lib}"

echo "=== System Info ==="
uname -a
if [ -f /etc/os-release ]; then
  grep -E '^(PRETTY_NAME|VERSION_CODENAME)=' /etc/os-release || true
fi

echo ""
echo "=== Checking Mesa / Panfrost DRI & GLES ==="
DRI_FOUND=0
for p in \
  /usr/lib/aarch64-linux-gnu/dri/panfrost_dri.so \
  /usr/lib/aarch64-linux-gnu/dri/rockchip_dri.so \
  /usr/lib/dri/panfrost_dri.so; do
  if [ -e "$p" ]; then
    echo "  [OK] DRI driver: $p"
    DRI_FOUND=1
  fi
done
[ "$DRI_FOUND" -eq 0 ] && echo "  [WARN] panfrost_dri.so / rockchip_dri.so not found in standard DRI paths"

echo ""
echo "=== Checking Shared Libraries (Debian Trixie aarch64) ==="
REQUIRED_LIBS=(
  "libc.so.6"
  "libm.so.6"
  "libpthread.so.6"
  "libdl.so.2"
  "libasound.so.2"
  "libudev.so.1"
  "libEGL.so.1"
  "libGLESv2.so.2"
  "libdrm.so.2"
  "libgbm.so.1"
  "libwayland-client.so.0"
  "libxkbcommon.so.0"
  "libX11.so.6"
)

MISSING_LIBS=0
for lib in "${REQUIRED_LIBS[@]}"; do
  if ldconfig -p 2>/dev/null | grep -qF "$lib" || \
     [ -e "/usr/lib/aarch64-linux-gnu/$lib" ] || \
     [ -e "${LIBS_DIR}/$lib" ]; then
    echo "  [OK] $lib"
  else
    echo "  [MISSING] $lib"
    MISSING_LIBS=1
  fi
done

echo ""
echo "=== Checking Horizon ELF Binaries ==="
MISSING_ELF_DEPS=0
for bin in horizon-client horizon-ctl horizon-prepare; do
  path="${BIN_DIR}/${bin}"
  if [ -f "$path" ]; then
    echo "Checking ldd for ${bin}:"
    if ldd "$path" | grep -i "not found"; then
      MISSING_ELF_DEPS=1
    else
      echo "  [OK] All dynamic symbols resolved for ${bin}"
    fi
  else
    echo "  [INFO] ${path} not present yet (cross-compile with build_r36s_aarch64.sh)"
  fi
done

echo ""
echo "=== Checking RK3326 CPU/GPU Sysfs Nodes ==="
for node in \
  /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor \
  /sys/class/devfreq/ff400000.gpu/governor; do
  if [ -e "$node" ]; then
    echo "  [OK] $node (current: $(cat "$node" 2>/dev/null || echo 'unreadable'))"
  else
    echo "  [INFO] $node not found"
  fi
done

if [ "$MISSING_LIBS" -ne 0 ] || [ "$MISSING_ELF_DEPS" -ne 0 ]; then
  echo ""
  echo "To install missing runtime packages on Debian Trixie aarch64:"
  echo "  sudo apt-get update && sudo apt-get install -y \\"
  echo "    libasound2t64 libudev1 libegl1 libgles2 libdrm2 libgbm1 \\"
  echo "    libwayland-client0 libxkbcommon0 libx11-6 libgl1-mesa-dri"
  exit 1
fi

echo ""
echo "All R36S / dArkOSRE dependencies look good!"
