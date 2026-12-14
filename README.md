# sketchup-linux

Install **SketchUp 2026 or newer** (SketchUp + LayOut) on Linux with Wine, from the official
Windows installer you download from Trimble. Nothing from Trimble is bundled here:
the script only unpacks the installer you provide.

```bash
./install.sh ~/Downloads/SketchUp-2027-0-300-211.exe
```

The version (`2027` here) comes from the installer's file name. If you renamed the
file, set it yourself: `SU_VERSION=2027 ./install.sh setup.exe`.

Open SketchUp or LayOut from the app menu, or run `~/.local/bin/sketchup2027`
or `~/.local/bin/layout2027` (the number is the SketchUp version). The menu entries register support for `.skp` and
`.layout` files so the desktop can offer these apps under **Open With**.

## What it does

1. Unpacks the InstallShield suite inside the `.exe` (`lib/isx.py`).
2. Creates a 64-bit Wine prefix and installs the bundled Visual C++ runtime.
3. Turns the SketchUp MSI into an uncompressed source image (`lib/admin_image.py`)
   and installs it with `msiexec`. Wine and MSI logs are saved in the prefix's
   `.sketchup-linux/` directory.
4. Fetches optional language and Studio packages over HTTPS and checks each download
   against the checksum in the official installer's manifest. If an optional package
   fails, the script reports it and finishes setting up the base applications.
5. Installs DXVK (from a local Proton build, or `winetricks dxvk`), enables ClearType
   font smoothing, sets Wine's X11 driver to GLX (`UseEGL=N`) for NVIDIA/hybrid stability,
   and creates the `Tcpip\Parameters\Interfaces` registry key required by Ruby `net/http`
   extensions.
6. Installs a verified 64-bit `msftedit.dll` (RichEdit 4.1) into `LayOut/` and configures
   `msftedit=n,b;riched20=d` only for the LayOut launcher, fixing LayOut's startup crash
   without affecting SketchUp.
7. Builds a private Wine overlay with a patched `user32.dll` (`wine/user32-windowfromdc.patch`)
   so SketchUp's Chromium (CEF) web dialogs render with GPU acceleration instead of hitting
   `WGL_NV_DX_interop2` errors. On upstream (non-Staging) Wine it also rebuilds `ntdll.so` with
   `wine/ntdll-mountmgr-cache.patch`: file stats stop asking `mountmgr` for the volume serial
   every time (~220 µs each), which makes Ruby directory scans about 3× faster.
8. Creates launchers (`QSG_RHI_BACKEND=opengl` for Qt Quick dialogs), menu entries (with
   a CEF DevTools recovery action), icons and file associations.

Why not just run the `.exe` in Wine? Two Wine problems stop it:

- The suite fails while staging the KB2999226 prerequisite
  (`error 80070006 while staging parcels`, shown as "invalid handle").
- Wine's msi cannot extract the MSI's spanned cabinets (`Data1.cab` → `Data11.cab`).

## Options

| Option | Effect |
|---|---|
| `--lang CODE` | UI language pack (`pt-br`, `de`, `es`, `fr`, `it`, `ja`, `ko`, `pl`, `ru`, `sv`, `zh-cn`, `zh-tw`, `cs`). Default comes from the locale. `none` skips it. |
| `--studio` | Also install the Studio add-ons (Scan Essentials, Revit Importer). |
| `--prefix DIR` | Path to a new Wine prefix. The default is `$XDG_DATA_HOME/sketchupYYYY`, normally `~/.local/share/sketchup2027` for SketchUp 2027. |
| `--no-dxvk` | Keep Wine's own D3D. |
| `--msftedit PATH` | Copy a local 64-bit Windows `msftedit.dll` for LayOut instead of downloading the Win7 SP1 archive. |
| `--no-layout-fix` | Skip installing native 64-bit `msftedit.dll` for LayOut. |
| `--no-cef-patch` | Skip building the private Wine `user32.dll` overlay for CEF web panels. |
| `--keep-build` | Keep this run's files under `$SU_BUILD_DIR` or the default cache directory. |
| `--uninstall` | Remove the selected prefix, including any settings and files stored inside it, and its own menu entries and launchers. Only prefixes created by this version can be removed this way. |

The installer requires a new prefix and unused shortcut names. To test alongside
another installation, use distinct values for `SU_BIN_DIR` and `XDG_DATA_HOME` and
select a new `--prefix`. If installation fails after creating the prefix, consult
the logs and then uninstall that test prefix before retrying with the same path.

## Graphics

- The classic viewport uses **OpenGL**. The new SketchUp engine uses **DirectX 12**
  on Windows. [SketchUp graphics requirements](https://help.sketchup.com/en/sketchup/system-requirements)
- The web panels (welcome screen, sign-in, 3D Warehouse, Extension Warehouse) run on
  Chromium (CEF) with Direct3D 11. DXVK turns that into **Vulkan**.
- `SU_DXVK=0 sketchup2027` uses WineD3D for one launch. Use it to check whether
  an interface issue depends on DXVK, including in a software-only headless session.
- `SU_RENDERER=zink sketchup2027` also runs the classic OpenGL viewport on Vulkan, through
  Mesa's Zink. Try it if the viewport has glitches or stutters with your driver.
- On laptops with a second NVIDIA GPU, the launcher uses it automatically.
  `SU_GPU=default` keeps the integrated GPU and `SU_GPU=nvidia` forces the NVIDIA one.
- `QSG_RHI_BACKEND=opengl` is set by default in the launchers to avoid black Qt Quick
  windows (such as Extension Manager) on NVIDIA.
- **After upgrading system Wine:** the launcher detects a version mismatch in
  `$PREFIX/.sketchup-linux/wine/version` and falls back to system Wine with a warning.
  Refresh the private `user32.dll` overlay for the new Wine version with:
  ```bash
  ./lib/build_wine_user32.sh ~/.local/share/sketchup2027/.sketchup-linux/wine
  ```

## Requirements

`wine` (9 or newer), `python3`, `cabextract`, `flock` (util-linux), and `curl` / `sha256sum`
for optional language packs, Studio add-ons, and the LayOut `msftedit.dll` fix. Optionally
`winetricks` (used when no local DXVK copy is found) and `x86_64-w64-mingw32-gcc`, `make`,
`patch`, `bison`, `flex`, `tar` (plus `gcc` for `ntdll.so`) to build the optional Wine overlay. The build
directory needs about 8 GiB free.

## Status

Tested with Wine 11.23 on CachyOS (Intel UHD and NVIDIA RTX 3050, classic OpenGL engine):

- **SketchUp 2027.0 (27.0.300.211):** installs with the pt-BR package, signs in, and opens
  models cleanly. Verified with Ruby 3.4.9 geometry creation, save/reload, PNG export,
  accelerated CEF 149 `UI::HtmlDialog` (via `user32-windowfromdc.patch`), and third-party
  Ruby extensions using `net/http` (via `Tcpip\Parameters\Interfaces`).
- **LayOut 2027.0:** opens the welcome screen and creates/renders documents (A3 landscape)
  in pt-BR once native 64-bit `msftedit.dll` is placed in `LayOut/` with
  `WINEDLLOVERRIDES="msftedit=n,b;riched20=d"`.
- **SketchUp 2026.2 (26.2.243.76):** installs and signs in, but closes as soon as a
  template or model opens. The same clean exit is reported on native Windows with this
  build, so use 2027 or newer.

This project uses Wine to run the Windows installer and apps. Trimble lists Linux
as an unsupported environment. [SketchUp compatibility](https://help.sketchup.com/en/sketchup-requirements-compatibility-considerations)
