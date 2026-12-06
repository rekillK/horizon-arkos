# Horizon for R36S (dArkOSRE / ArkOS)

<p align="center">
  <b>An unofficial, high-performance PortMaster port of the Horizon Rust Minecraft: Java Edition 26.3 client for the R36S handheld running dArkOSRE (Debian Trixie aarch64).</b>
</p>

---

## Credits & Upstream

This project is a community fork/port built on top of:

- **Upstream Engine**: [Horizon — The game you know, rebuilt in Rust](https://github.com/horizon-rust/horizon) by [Ludovic Marie (@ludovic111)](https://github.com/ludovic111)
- **Handheld Base**: `horizon-muos` (Allwinner H700 / muOS community port)
- **License**: [MIT License](LICENSE)

### Contributors
- **rekillK** — R36S / dArkOSRE port, hardware testing, config tuning, and release packaging
- **Antigravity** — AI pair-programmer (ARM64/GLES debugging, DRM/vsync & controller fixes, shader/meshing tuning)

> [!IMPORTANT]
> **Legal Notice & Disclaimer**
>
> This is an independent, unofficial community port. It is **NOT AN OFFICIAL MINECRAFT PRODUCT** and is **NOT APPROVED BY OR ASSOCIATED WITH MOJANG OR MICROSOFT**.
> Minecraft is a trademark of Mojang Synergies AB. This repository and its release archives contain **NO proprietary Minecraft code, jars, textures, sounds, or assets**. Users must download official assets directly from Mojang's CDN onto their own SD card using the included `Install_Assets.bat` / `Install_Assets.sh` script.

---

## Tested Hardware & Performance

- **Device**: R36S (Rockchip RK3326 — 4× ARM Cortex-A35, Mali-G31 MP2 / OpenGL ES 3.2 `r13p0`, 895 MiB usable RAM, 640×480 4:3 display)
- **OS**: dArkOSRE-R36 (Debian Trixie `aarch64`) via PortMaster
- **Performance**: **40–50 FPS** in-game (tested on R36S / dArkOSRE with the default Potato preset)

---

## What Was Done for R36S / dArkOSRE

- **Display & VSync Stability**: Switched default swapchain to `PresentMode::Fifo` (`enableVsync:true`) to eliminate Weston/DRM async page-flipping screen flicker.
- **Controller & Menu Fixes**:
  - Restored Horizon's native Focus/Crosshair gamepad menu navigation and fixed `gilrs` reading `SDL_GAMECONTROLLERCONFIG_FILE`.
  - Disabled `gptokeyb` by default (`HORIZON_USE_GPTOKEYB=0`) and skipped redundant hardware cursor updates while in gamepad mode so the cursor doesn't fight Weston.
  - Configured `glyphs:nintendo` (`nintendoLetters:false`) so on-screen prompts match the R36S physical **BAXY** face-button layout without remapping positions.
  - Added `Select + Start` clean save & exit chord on `aarch64`.
- **Graphics & Potato Defaults**:
  - Defaulted `aarch64` Potato preset to 50% internal resolution (`320×240` scaled to `640×480`), 2-chunk render/simulation distance, 1 chunk update/frame, 16 MiB texture budget, and disabled animated textures/clouds/AO/weather.
  - Disabled greedy meshing (`HORIZON_GREEDY_MESH=off`) and enabled `mipmapLevels:4` to eliminate ground UV seams and shimmering when moving the camera on Mali-G31 GLES.
- **Audio CPU Spin Fix**: Enabled `HORIZON_NO_AUDIO=1` by default in `Horizon.sh` to prevent an ALSA `POLLERR` spin loop on R36S.
- **Clean Boot Screen**: Removed background console log overlay on startup and added `port by rekillK` attribution on the splash screen.

---

## Installation (R36S / dArkOSRE)

1. Download the latest release `.zip` from the [Releases](../../releases) page and extract it so `Horizon.sh` and the `horizon/` folder sit inside your PortMaster ports directory (e.g. `/roms/ports/`).
2. **Install Minecraft 26.3 Assets (Required, 1-time)**:
   - **On Windows**: Double-click `horizon/Install_Assets.bat` before copying to your SD card (or directly on the SD card).
   - **On Linux / macOS / R36S**: Run `bash horizon/Install_Assets.sh`.
   - This downloads the official `client.jar` and asset index directly from Mojang's CDN and extracts `assets/` and `data/` into `horizon/resources/`.
3. Insert the SD card into your R36S and launch **Horizon** from **EmulationStation → Ports**.
4. Use **Select + Start** in-game to cleanly save and exit.

---

## Building from Source

Cross-compilation for `aarch64-unknown-linux-gnu` is configured via WSL/Linux using `horizon-muos-main/build_r36s_aarch64.sh`:

```bash
cd horizon-muos-main
./build_r36s_aarch64.sh
```

Built binaries (`horizon-client`, `horizon-ctl`, `horizon-prepare`) are staged into `dist_r36s/horizon/bin/`.
