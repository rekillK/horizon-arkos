#!/bin/bash
# ==============================================================================
# Horizon (Minecraft Rust Edition) - PortMaster Launcher for R36S (dArkOSRE)
# Target: Rockchip RK3326 (4x Cortex-A35 @ 1.3-1.5GHz, Mali-G31 MP2, 1GB DDR3L)
# OS    : dArkOSRE-R36 (Debian Trixie aarch64)
# ==============================================================================

PORT_DIR="$(cd "$(dirname "$0")" && pwd)"
GAMEDIR="${PORT_DIR}/horizon"
BIN_DIR="${GAMEDIR}/bin"
LIBS_DIR="${GAMEDIR}/libs"
LOG_FILE="${GAMEDIR}/log.txt"

# Start logging IMMEDIATELY before PortMaster control.txt so nothing can fail silently
mkdir -p "${GAMEDIR}/logs" "${GAMEDIR}/saves" "${GAMEDIR}/resourcepacks" 2>/dev/null || true
if ! exec > "${LOG_FILE}" 2>&1; then
  LOG_FILE="/tmp/horizon_launch.log"
  exec > "${LOG_FILE}" 2>&1 || true
fi

show_screen_msg() {
  echo "$*"
  if [ -w /dev/tty0 ]; then
    printf "\n%s\n" "$*" > /dev/tty0 2>/dev/null || true
  elif [ -w /dev/tty1 ]; then
    printf "\n%s\n" "$*" > /dev/tty1 2>/dev/null || true
  fi
}

echo "========================================================"
echo "Starting Horizon (Minecraft Rust Edition) on dArkOSRE-R36"
echo "Launch time    : $(date)"
echo "Port dir       : ${PORT_DIR}"
echo "Game directory : ${GAMEDIR}"
echo "========================================================"
sync 2>/dev/null || true

# 1. Discover PortMaster control environment
XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}

if [ -d "/opt/system/Tools/PortMaster/" ]; then
  controlfolder="/opt/system/Tools/PortMaster"
elif [ -d "/opt/tools/PortMaster/" ]; then
  controlfolder="/opt/tools/PortMaster"
elif [ -d "$XDG_DATA_HOME/PortMaster/" ]; then
  controlfolder="$XDG_DATA_HOME/PortMaster"
elif [ -d "/roms/ports/PortMaster" ]; then
  controlfolder="/roms/ports/PortMaster"
elif [ -d "/roms2/ports/PortMaster" ]; then
  controlfolder="/roms2/ports/PortMaster"
elif [ -d "/mnt/sdcard/ROMS/ports/PortMaster" ]; then
  controlfolder="/mnt/sdcard/ROMS/ports/PortMaster"
else
  controlfolder="/roms/ports/PortMaster"
fi

echo "Control folder : ${controlfolder}"
if [ -f "${controlfolder}/control.txt" ]; then
  source "${controlfolder}/control.txt"
  [ -f "${controlfolder}/device_info.txt" ] && source "${controlfolder}/device_info.txt"
  [ -f "${controlfolder}/mod_${CFW_NAME}.txt" ] && source "${controlfolder}/mod_${CFW_NAME}.txt"
  if [ -n "$(type -t get_controls)" ]; then
    get_controls
  fi
else
  echo "WARNING: control.txt not found in ${controlfolder}"
fi

if [ -z "${ESUDO:-}" ] && [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
  ESUDO="sudo"
fi

cd "${GAMEDIR}" || {
  show_screen_msg "ERROR: Cannot cd to ${GAMEDIR} (SD card read-only or corrupted?)"
  sleep 5
  exit 1
}

echo "CFW Name       : ${CFW_NAME:-dArkOSRE}"
echo "Device         : ${DEVICE_NAME:-R36S}"
echo "ESUDO          : ${ESUDO:-<none>}"
echo "GPTOKEYB       : ${GPTOKEYB:-${GPTOKEYB2:-<none>}}"
echo "Target Display : 640x480 (native 4:3)"

# ------------------------------------------------------------------------------
# CPU (4x Cortex-A35) and GPU (Mali-G31 MP2 / ff400000.gpu) frequency locking
# Save original governors and restore them cleanly before pm_finish.
# ------------------------------------------------------------------------------
SAVED_CPU_GOVS=""
SAVED_DEVFREQ_GOVS=""
RES_MOUNT="/tmp/horizon_resources"
RES_MOUNTED=0
WESTON_DIR="/tmp/weston"
WESTON_MOUNTED=0
CLEANED_UP=0

set_sysfs() {
  local path="$1"
  local val="$2"
  if [ -w "$path" ]; then
    echo "$val" > "$path" 2>/dev/null || true
  elif [ -n "${ESUDO:-}" ]; then
    echo "$val" | $ESUDO tee "$path" >/dev/null 2>&1 || true
  fi
}

lock_performance_clocks() {
  for gov in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    if [ -r "$gov" ]; then
      local orig
      orig=$(cat "$gov" 2>/dev/null || true)
      if [ -n "$orig" ]; then
        SAVED_CPU_GOVS="${SAVED_CPU_GOVS}${gov}=${orig}"$'\n'
      fi
      set_sysfs "$gov" "performance"
    fi
  done

  for devgov in /sys/class/devfreq/ff400000.gpu/governor /sys/class/devfreq/*gpu*/governor /sys/devices/platform/ff400000.gpu/devfreq/*/governor; do
    if [ -r "$devgov" ]; then
      case "$SAVED_DEVFREQ_GOVS" in
        *"${devgov}="*) continue ;;
      esac
      local orig
      orig=$(cat "$devgov" 2>/dev/null || true)
      if [ -n "$orig" ]; then
        SAVED_DEVFREQ_GOVS="${SAVED_DEVFREQ_GOVS}${devgov}=${orig}"$'\n'
      fi
      set_sysfs "$devgov" "performance"
    fi
  done
}

restore_clocks() {
  if [ -n "$SAVED_CPU_GOVS" ]; then
    while IFS='=' read -r path orig; do
      [ -n "$path" ] && [ -n "$orig" ] && set_sysfs "$path" "$orig"
    done <<< "$SAVED_CPU_GOVS"
  fi
  if [ -n "$SAVED_DEVFREQ_GOVS" ]; then
    while IFS='=' read -r path orig; do
      [ -n "$path" ] && [ -n "$orig" ] && set_sysfs "$path" "$orig"
    done <<< "$SAVED_DEVFREQ_GOVS"
  fi
}

cleanup() {
  if [ "$CLEANED_UP" -eq 1 ]; then
    return
  fi
  CLEANED_UP=1

  echo "Cleaning up gptokeyb, mounts, and restoring CPU/GPU governors..."
  $ESUDO kill -9 $(pidof gptokeyb) 2>/dev/null || true
  $ESUDO kill -9 $(pidof gptokeyb2) 2>/dev/null || true

  if [ "$WESTON_MOUNTED" -eq 1 ]; then
    if [ -f "${WESTON_DIR}/westonwrap.sh" ]; then
      $ESUDO "${WESTON_DIR}/westonwrap.sh" cleanup 2>/dev/null || true
    fi
    $ESUDO umount "${WESTON_DIR}" 2>/dev/null || true
    if ! pgrep -x Xwayland >/dev/null 2>&1 && ! pgrep -x Xorg >/dev/null 2>&1; then
      $ESUDO rm -f /tmp/.X11-unix/X0 2>/dev/null || true
    fi
  fi

  if [ "$RES_MOUNTED" -eq 1 ]; then
    $ESUDO umount "${RES_MOUNT}" 2>/dev/null || true
  fi

  restore_clocks
  sync 2>/dev/null || true
}

trap cleanup EXIT INT TERM

lock_performance_clocks

# Verify binary
if [ ! -f "${BIN_DIR}/horizon-client" ]; then
  show_screen_msg "ERROR: ${BIN_DIR}/horizon-client not found!"
  sleep 5
  exit 1
fi

chmod +x "${BIN_DIR}/horizon-client" 2>/dev/null || true
chmod +x "${BIN_DIR}/horizon-ctl" 2>/dev/null || true
chmod +x "${BIN_DIR}/horizon-prepare" 2>/dev/null || true
chmod +x "${GAMEDIR}/Install_Assets.sh" 2>/dev/null || true
chmod +x "${GAMEDIR}/check_deps.sh" 2>/dev/null || true

# Locate resources: prefer single resources.squashfs (fast & FAT32-safe), fallback to unpacked resources/
RES_DIR=""
if [ -f "${GAMEDIR}/resources/horizon-resources.json" ] && [ -d "${GAMEDIR}/resources/assets" ]; then
  RES_DIR="${GAMEDIR}/resources"
elif [ -f "${GAMEDIR}/resources.squashfs" ]; then
  echo "Mounting ${GAMEDIR}/resources.squashfs at ${RES_MOUNT}..."
  $ESUDO mkdir -p "${RES_MOUNT}" 2>/dev/null || mkdir -p "${RES_MOUNT}"
  $ESUDO umount "${RES_MOUNT}" 2>/dev/null || true
  if $ESUDO mount -o loop,ro "${GAMEDIR}/resources.squashfs" "${RES_MOUNT}"; then
    RES_MOUNTED=1
    RES_DIR="${RES_MOUNT}"
  else
    show_screen_msg "ERROR: Failed to mount resources.squashfs!"
    sleep 5
    exit 1
  fi
else
  show_screen_msg "ERROR: Neither horizon/resources.squashfs nor horizon/resources/horizon-resources.json found!"
  sleep 5
  exit 1
fi
echo "Resources path : ${RES_DIR}"
sync 2>/dev/null || true

# ------------------------------------------------------------------------------
# Library paths & Mesa / Panfrost OpenGL ES optimizations (Mali-G31 MP2)
# ------------------------------------------------------------------------------
export LD_LIBRARY_PATH="${LIBS_DIR}:${LD_LIBRARY_PATH:-/usr/lib/aarch64-linux-gnu:/usr/lib:/lib}"
export WRAPPED_LIBRARY_PATH="${LIBS_DIR}"

export MESA_NO_ERROR=1

# Force native OpenGL ES backend via wgpu GL (avoid slow Vulkan/translator overhead)
export WGPU_BACKEND=gl
export WGPU_POWER_PREF=low
export HORIZON_GRAPHICS_API=opengl
export HORIZON_SUBMIT_THREAD=0
export HORIZON_NO_AUDIO=1
export HORIZON_NO_DISCORD=1

# Engine optimizations tuned for RK3326 (4x A35, Mali-G31, 1GB DDR3L)
export HORIZON_GREEDY_MESH=off
export HORIZON_JOB_THREADS=2
export HORIZON_WORKER_THREADS=2
export HORIZON_SMOOTH_FOG=1
export HORIZON_GPU_CULL=0
export HORIZON_FLAT_DRAWS=0
export HORIZON_PACKED_QUADS=0

# Native 640x480 resolution (no supersampling)
WIDTH=640
HEIGHT=480

# PortMaster gptokeyb is off by default so Fake Keyboard does not compete with
# Horizon's native evdev/gilrs gamepad input (Select+Start cleanly saves & exits).
if [ "${HORIZON_USE_GPTOKEYB:-0}" = "1" ] && [ -f "./horizon.gptk" ]; then
  if [ -n "${GPTOKEYB:-}" ]; then
    echo "Starting gptokeyb with ./horizon.gptk..."
    $GPTOKEYB "horizon-client" -c "./horizon.gptk" &
  elif [ -n "${GPTOKEYB2:-}" ]; then
    echo "Starting gptokeyb2 with ./horizon.gptk..."
    $GPTOKEYB2 "horizon-client" -c "./horizon.gptk" &
  fi
fi

if [ -n "$(type -t pm_platform_helper)" ]; then
  pm_platform_helper "${BIN_DIR}/horizon-client"
fi

# Detect active display server (X11/Wayland) vs DRM/KMS console (needs Weston).
# Never trust a bare /tmp/.X11-unix/X0 socket left behind by an earlier crash.
if [ -z "${DISPLAY:-}" ] && [ -S /tmp/.X11-unix/X0 ]; then
  if pgrep -x Xwayland >/dev/null 2>&1 || pgrep -x Xorg >/dev/null 2>&1; then
    export DISPLAY=:0
  else
    echo "Removing stale X11 socket /tmp/.X11-unix/X0 left from a previous session..."
    $ESUDO rm -f /tmp/.X11-unix/X* 2>/dev/null || true
    $ESUDO rm -rf /tmp/weston_runtime 2>/dev/null || true
  fi
fi

weston_squashfs=""
for candidate in \
  "${LIBS_DIR}/weston_pkg_0.2.squashfs" \
  "${controlfolder}/libs/weston_pkg_0.2.squashfs" \
  "${LIBS_DIR}"/weston*.squashfs \
  "${controlfolder}/libs"/weston*.squashfs; do
  if [ -f "$candidate" ]; then
    weston_squashfs="$candidate"
    break
  fi
done

USE_WESTON=0
if [ "${HORIZON_FORCE_WESTON:-0}" = "1" ]; then
  USE_WESTON=1
elif [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
  USE_WESTON=1
fi

STATUS=0
if [ "$USE_WESTON" -eq 1 ] && [ -n "${weston_squashfs}" ]; then
  if ! pgrep -x weston >/dev/null 2>&1 && ! pgrep -x Xwayland >/dev/null 2>&1; then
    $ESUDO rm -f /tmp/.X11-unix/X* 2>/dev/null || true
  fi
  echo "No active X11/Wayland display; mounting Weston runtime: ${weston_squashfs}"
  $ESUDO mkdir -p "${WESTON_DIR}"
  if [ "${PM_CAN_MOUNT:-Y}" != "N" ]; then
    $ESUDO umount "${WESTON_DIR}" 2>/dev/null || true
  fi
  if $ESUDO mount -o loop "${weston_squashfs}" "${WESTON_DIR}" && [ -f "${WESTON_DIR}/westonwrap.sh" ]; then
    WESTON_MOUNTED=1
    chmod +x "${WESTON_DIR}/westonwrap.sh" 2>/dev/null || true
    mkdir -p /tmp/weston_runtime
    chmod 700 /tmp/weston_runtime 2>/dev/null || true
    GFX_MODE="${HORIZON_GFX_MODE:-crusty_x11egl}"

    echo "Launching inside westonwrap (${GFX_MODE}, keeping westonwrap LD_LIBRARY_PATH/LD_PRELOAD)..."
    sync 2>/dev/null || true

    # Note: westonwrap.sh executes its command arguments via unquoted word splitting,
    # so pass only single-token flags/KEY=VAL args (no multi-line sh -c) and do NOT
    # override LD_LIBRARY_PATH (westonwrap already sets graphics/crusty_x11egl + WRAPPED_LIBRARY_PATH).
    $ESUDO env \
      WRAPPED_LIBRARY_PATH="${LIBS_DIR}" \
      CRUSTY_SHOW_CURSOR=0 \
      "${WESTON_DIR}/westonwrap.sh" drm gl kiosk "${GFX_MODE}" \
      env \
        -u WAYLAND_DISPLAY \
        XDG_SESSION_TYPE=x11 \
        CRUSTY_SHOW_CURSOR=0 \
        WGPU_BACKEND=gl \
        WGPU_POWER_PREF=low \
        HORIZON_GRAPHICS_API=opengl \
        HORIZON_SUBMIT_THREAD=0 \
        HORIZON_NO_AUDIO=1 \
        HORIZON_NO_DISCORD=1 \
        HORIZON_GREEDY_MESH=off \
        HORIZON_JOB_THREADS=2 \
        HORIZON_WORKER_THREADS=2 \
        HORIZON_SMOOTH_FOG=1 \
        HORIZON_GPU_CULL=0 \
        HORIZON_FLAT_DRAWS=0 \
        HORIZON_PACKED_QUADS=0 \
        MESA_NO_ERROR=1 \
        RUST_LOG=info \
        "${BIN_DIR}/horizon-client" \
          --game-dir "${GAMEDIR}" \
          --home "${GAMEDIR}" \
          --resources "${RES_DIR}" \
          --width "${WIDTH}" \
          --height "${HEIGHT}" || STATUS=$?
    sync 2>/dev/null || true
  else
    show_screen_msg "ERROR: Failed to mount Weston runtime (${weston_squashfs})!"
    sleep 5
    STATUS=1
  fi
else
  if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
    show_screen_msg "WARNING: No DISPLAY/WAYLAND_DISPLAY and no weston_pkg_0.2.squashfs found in PortMaster/libs! Attempting direct launch..."
  fi
  echo "Launching directly (DISPLAY=${DISPLAY:-<unset>} WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-<unset>})..."
  "${BIN_DIR}/horizon-client" \
    --game-dir "${GAMEDIR}" \
    --home "${GAMEDIR}" \
    --resources "${RES_DIR}" \
    --width "${WIDTH}" \
    --height "${HEIGHT}" \
    --fullscreen || STATUS=$?
fi

echo "Horizon exited with code: ${STATUS}"
if [ "${STATUS}" -ne 0 ]; then
  show_screen_msg "Horizon exited with code ${STATUS}. Check ${LOG_FILE}"
  sleep 4
fi

cleanup
[ -n "$(type -t pm_finish)" ] && pm_finish
printf "\033c" > /dev/tty0 2>/dev/null || true
exit "${STATUS}"
