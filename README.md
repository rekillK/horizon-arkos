# Horizon for R36S (dArkOSRE / ArkOS)

<p align="center">
  <b>An unofficial, high-performance PortMaster port of the Horizon Rust Minecraft: Java Edition 26.3 client for the R36S handheld running dArkOSRE (Debian Trixie aarch64).</b>
</p>

---

## Credits & Upstream

This project is a community fork/port built on top of:

- **Upstream Engine**: [Horizon — The game you know, rebuilt in Rust](https://github.com/horizon-rust/horizon) by [Ludovic Marie (@ludovic111)](https://github.com/ludovic111)
- **Handheld Base**: [horizon-muos](https://github.com/gamecorner-033/horizon-muos) (Allwinner H700 / muOS community port)
- **License**: [MIT License](LICENSE)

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

- **ArkOS / dArkOSRE PortMaster Integration**: Adapted launch scripts (`Horizon.sh`), `aarch64` Cortex-A35 build flags, and `libEGL`/`libGLESv2` environment for Rockchip RK3326 + Mali-G31 (`r13p0`).
- **Display & VSync Stability**: Switched default swapchain to `PresentMode::Fifo` (`enableVsync:true`) to eliminate Weston/DRM screen flicker.
- **Controller & Menu Fixes**: Fixed `gilrs` reading `SDL_GAMECONTROLLERCONFIG_FILE`, disabled `gptokeyb` by default, set `glyphs:nintendo` (`nintendoLetters:false`) for the R36S **BAXY** layout, and added `Select + Start` clean save & exit.
- **Potato Graphics & Shimmer Fix**: Tuned `aarch64` Potato defaults (50% resolution scale, 2-chunk render/simulation distance, 16 MiB texture budget), disabled greedy meshing (`HORIZON_GREEDY_MESH=off`), and enabled `mipmapLevels:4` to fix ground shimmering on Mali-G31.
- **Audio Spin Fix**: Enabled `HORIZON_NO_AUDIO=1` by default to prevent an ALSA `POLLERR` CPU spin loop on R36S.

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
