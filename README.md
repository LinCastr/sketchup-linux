<img src="docs/icon.svg" width="96" alt="sketchup-linux icon">

# sketchup-linux

Install **SketchUp 2027** (SketchUp + LayOut) on Linux with Wine, from the official Windows
installer you download from Trimble. Nothing from Trimble is bundled here: the scripts only
unpack the installer you provide. This is an unofficial, experimental project and Trimble
does not support SketchUp on Linux.

> **Tested only on CachyOS with Hyprland** (Wine 11.23). No other distro or desktop
> environment has been tested.
>
> **Only SketchUp 2027 has been tested for real use** (build 27.0.300.211). The 2024, 2025 and 2026 options can install those versions, but
> modeling in them has not been verified, and 2026.2 closes when a model opens.

![SketchUp 2027 with the experimental dark mode on Hyprland](docs/screenshot.png)

## Install

1. Download the SketchUp 2027 Windows installer from
   [sketchup.com/download](https://www.sketchup.com/download) (Trimble login required)
   and leave it in your Downloads folder.
2. Run:

```bash
curl -fsSL https://raw.githubusercontent.com/LinCastr/sketchup-linux/main/get.sh | bash
```

`get.sh` installs missing packages with `pacman`, `apt`, `dnf` or `zypper` (it asks for your
sudo password), downloads this repository to `~/.local/share/sketchup-linux/src` and runs
`install.sh` with the newest `SketchUp-*.exe` found in Downloads. To pass a path or options:

```bash
curl -fsSL https://raw.githubusercontent.com/LinCastr/sketchup-linux/main/get.sh | bash -s -- ~/Downloads/SketchUp-2027-0-300-211.exe --lang de
```

Only CachyOS has been tested. The `apt`, `dnf` and `zypper` paths have never been run.
To run from a clone instead:

```bash
./install.sh ~/Downloads/SketchUp-2027-0-300-211.exe
```

The version (`2027` here) comes from the installer's file name. If you renamed the file,
set it yourself: `SU_VERSION=2027 ./install.sh setup.exe`.

Open SketchUp or LayOut from the app menu, or run `~/.local/bin/sketchup2027` or
`~/.local/bin/layout2027`. The menu entries register `.skp` and `.layout` files.

The first install downloads about 1 GB besides Trimble's installer, mostly the Windows 7
SP1 archive from Microsoft that contains LayOut's `msftedit.dll`. Using that file is subject
to Microsoft's license terms; `--no-layout-fix` skips it.

## What it does

1. Unpacks the InstallShield suite inside the `.exe` (`lib/isx.py`).
2. Creates a 64-bit Wine prefix and installs the bundled Visual C++ runtime.
3. Turns the SketchUp MSI into an uncompressed source image (`lib/admin_image.py`)
   and installs it with `msiexec`. Wine and MSI logs are saved in the prefix's
   `.sketchup-linux/` directory.
4. Fetches optional language and Studio packages over HTTPS and checks each download
   against the checksum in the official installer's manifest. If an optional package
   fails, the script reports it and finishes setting up the base applications.
5. Installs DXVK and, for 2027, vkd3d-proton (from a local Proton build, else pinned and
   checksummed upstream releases), enables grayscale
   font smoothing and high-contrast Wine captions, sets Wine's X11 driver to GLX (`UseEGL=N`) for NVIDIA/hybrid stability,
   and creates the `Tcpip\Parameters\Interfaces` registry key required by Ruby `net/http`
   extensions. For SketchUp 2027 it also installs `sketchup_linux_uri.rb` in the
   Wine user's Plugins directory. The helper activates the default Ruby `uri`
   gem only if SketchUp has already loaded the matching bundled version. This
   avoids repeated RubyGems filesystem probes during catalog loading. Set
   `SU_ACTIVATE_URI=0` at install time to skip it or at launch to disable it.
6. Installs a verified 64-bit `msftedit.dll` (RichEdit 4.1) into `LayOut/` and configures
   `msftedit=n,b;riched20=d` only for the LayOut launcher, fixing LayOut's startup crash
   without affecting SketchUp.
7. Builds a private Wine overlay with a patched `user32.dll` to avoid ANGLE's
   `WGL_NV_DX_interop2` requirement. On upstream Wine, a patched `kernelbase.dll`
   lets SketchUp's Chromium GPU helper start in software mode without repeated EGL
   initialization failures. The overlay also rebuilds upstream `ntdll.so` with
   `wine/ntdll-mountmgr-cache.patch`. It reuses the drive lookup for files in the same
   directory and caches volume replies for two seconds, including missing devices
   on overlay filesystems. On upstream Wine 11.23, `wine/kernelbase-file-stat.patch`
   avoids fetching the file name and position when only metadata is needed.
   File contents, sizes and timestamps are never cached by these patches.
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
| `--no-dx12` | Do not look for or download vkd3d-proton. SketchUp keeps the classic engine. |
| `--no-dxvk` | Keep Wine's own D3D. |
| `--vkd3d DIR` | Use DXVK and vkd3d-proton from this Proton `files/lib/wine` directory. |
| `--no-dark-mode` | Omit the bundled SketchUp 2027 dark theme and its settings. |
| `--msftedit PATH` | Copy a local 64-bit Windows `msftedit.dll` for LayOut instead of downloading the Win7 SP1 archive. |
| `--no-layout-fix` | Skip installing native 64-bit `msftedit.dll` for LayOut. |
| `--no-cef-patch` | Skip building the private Wine `user32.dll` overlay for CEF web panels. |
| `--keep-build` | Keep this run's files under `$SU_BUILD_DIR` or the default cache directory. |
| `--uninstall` | Remove the selected prefix, including any settings and files stored inside it, and its own menu entries and launchers. Only prefixes created by this version can be removed this way. |

The installer requires a new prefix and unused shortcut names. To test alongside
another installation, use distinct values for `SU_BIN_DIR` and `XDG_DATA_HOME` and
select a new `--prefix`. If installation fails after creating the prefix, consult
the logs and then uninstall that test prefix before retrying with the same path.

## Side-by-side installation (2024 through 2027, untested apart from 2027)

This is for extension developers. Use the four official Windows installers listed in [the checksum file](lib/installers.sha256).
The digests identify the exact local builds tested here. Verify the source independently.
Use a new prefix and unused shortcut directories. A graphical Wine session is required.
The matrix script verifies all four files before installing 2027, then adds 2026, 2025
and 2024 with the existing Visual C++ runtime. It leaves the 2027 file associations in place.

```bash
SU_BIN_DIR="$HOME/.local/share/su-matrix/bin" XDG_DATA_HOME="$HOME/.local/share/su-matrix/integration" \\
  ./install-matrix.sh "$HOME/.local/share/su-matrix/prefix" "$PWD" \\
  --lang pt-br --vkd3d "$PROTON/files/lib/wine"
```

The matrix requires DX12. Specify a Proton Wine directory with `--vkd3d` or
install exactly one compatible system Proton tree under
`/usr/share/steam/compatibilitytools.d`. The older versions reuse the local
DXVK and vkd3d-proton libraries from 2027. Each gets its own DLLs next to
SketchUp.exe, native Wine overrides, and the new graphics engine with 4× MSAA.
This also applies to `--add-version` on a managed 2027 DX12 installation.
Other setup options configure 2027. Older versions use English resources.

For existing side-by-side installs created before this change, close Wine,
back up the prefix and run this once per additional year (2024–2026).
Append `--restore` to undo that year's changes. The helper preserves unrelated
preferences and refuses to overwrite different DLLs. The per-year backup is
`.sketchup-linux/versions/YYYY/dx12-backup.json`.

```bash
python3 -I lib/version_dx12.py "$PREFIX" 2024
```

Check the launch log for `Graphics API: DX12` and `New Graphics Engine`.
A sign-in or trial restriction can appear after graphics initialization.

No account, login or license is transferred. Each version can require a separate
activation. See [Managing Activations](https://help.sketchup.com/en/admin/deauthorizing-devices).

For an existing managed 2027 installation, close all Wine processes for that prefix,
back up its entire directory and shortcuts, and add one year at a time.

```bash
./install.sh --add-version --prefix "$PREFIX" --lang none SketchUp-2024-0-594-241.exe
```

The new launchers are next to `sketchup2027`. Each added year has logs under
`.sketchup-linux/versions/YYYY`. Run one version at a time. Shared prefixes block
`--uninstall` because removing one year would otherwise delete all four. Restore
the backup as a unit, preserving more recent models separately. The installer
does not roll back a failed MSI automatically. Verification of installation
alone does not establish modeling, plugin or licensing compatibility.


## SketchUp 2027 profile

The default theme is dark; see [dark-mode/](dark-mode/README.md), a fork of
[jakubix30/sketchup-dark-mode](https://github.com/jakubix30/sketchup-dark-mode) (MIT).
The profile sets 96 DPI, large icons, four scroll lines and an Open Sans SemiBold
substitution. On systems with `/usr/share/fonts/TTF/OpenSans-SemiBold.ttf`, the launcher
uses a private Fontconfig list that excludes condensed Open Sans faces. The installer
needs a graphical session.

Both 2027 launchers resolve their prefix from the launcher file, including
when opened through a symlink. The Wine overlay is private to the installation.
The normal SketchUp launcher enables the mount manager cache with a matching
patched Wine build.

For SketchUp 2027 with Brazilian Portuguese resources and a Brazilian
`LANG`, the launcher selects `pt_BR.UTF-8` when an automation environment
forces the C or POSIX locale and the Brazilian locale is installed.
Use `SU_KEEP_LOCALE=1` to preserve the inherited locale. Wine can update
the shared prefix's regional settings at startup. This affects native
measurement parsing. Extensions can parse their own text fields differently.

Set `SU_QUICK_REOPEN=0` to skip the 60-second Wine server keepalive,
`SU_FAST_HOME=0` to disable the NVIDIA startup filter, or `SU_FAST_RUBY=0`
to skip default gem activation on direct model launches. With `--no-dx12`,
setup leaves renderer selection to SketchUp. To remove a test installation,
use `--uninstall` with the same prefix and version after saving any new files.

## Graphics

- The classic viewport uses **OpenGL**. The new SketchUp engine uses **DirectX 12**
  on Windows. [SketchUp graphics requirements](https://help.sketchup.com/en/sketchup/system-requirements)
- [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton)
  translates Direct3D 12 to Vulkan using DXVK's DXGI. Select **New Graphics Engine**
  in **Window → Preferences → Graphics**, restart SketchUp and check **Graphics Engine
  Details** for DX12 and the GPU name. To revert, select **Classic Graphics Engine**
  and restart. The matrix installer explicitly selects the new engine.
- For DX12, the launcher requests `IMMEDIATE` presentation to reduce camera lag.
  This can cause tearing or increase power use. Run `SU_VSYNC=1 sketchup2027`
  to restore the default presentation behavior. An explicit
  `VKD3D_SWAPCHAIN_PRESENT_MODE` takes precedence.
- The software fallback applies only to the SketchUp Chromium GPU helper. The
  modeling viewport keeps its selected GPU. Use `SU_CEF_SOFTWARE=0 sketchup2027`
  to compare Chromium's default behavior, especially for WebGL extensions.
- The window manager controls title bars (`Decorated=Y`). On Hyprland, use the
  compositor's window shortcuts to move or close a borderless plugin dialog.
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
  Refresh the private Wine overlay for the new version with:
  ```bash
  ./lib/build_wine_user32.sh ~/.local/share/sketchup2027/.sketchup-linux/wine
  ```

## Requirements

`get.sh` installs these. From a clone you need `wine` (9 or newer), `python3`, `cabextract`,
`flock` (util-linux), `curl`, `sha256sum`, `tar`, `zstd`, and, for the private Wine overlay,
`x86_64-w64-mingw32-gcc`, `gcc`, `make`, `patch`, `bison`, `flex` and `xz`. A Vulkan driver is
required for DX12. About 8 GiB free.

## Status

Tested with Wine 11.23 on CachyOS (Intel UHD and NVIDIA RTX 3050, classic OpenGL engine):

- **SketchUp 2027.0 (27.0.300.211):** installs with the pt-BR package, signs in, and opens
  models cleanly. Verified with Ruby 3.4.9 geometry creation, save/reload, PNG export,
  CEF 149 `UI::HtmlDialog`, and third-party
  Ruby extensions using `net/http` (via `Tcpip\Parameters\Interfaces`).
  The DX12 viewport and software CEF panels were also tested together on the
  RTX 3050 in a headless labwc session. An initial blank frame can still occur.
- **LayOut 2027.0:** opens the welcome screen and creates/renders documents (A3 landscape)
  in pt-BR once native 64-bit `msftedit.dll` is placed in `LayOut/` with
  `WINEDLLOVERRIDES="msftedit=n,b;riched20=d"`.
- **SketchUp 2026.2 (26.2.243.76):** installs and signs in, but closes as soon as a
  template or model opens. The same clean exit is reported on native Windows with this
  build, so use 2027 or newer.

This project uses Wine to run the Windows installer and apps. Trimble lists Linux
as an unsupported environment. [SketchUp compatibility](https://help.sketchup.com/en/sketchup-requirements-compatibility-considerations)

## License

Copyright (C) 2026 Valcones47. [GPL-3.0-or-later](LICENSE), with these exceptions:

- `wine/*.patch` modify Wine and keep Wine's license, LGPL-2.1-or-later.
- `dark-mode/` is a fork under the [MIT license](dark-mode/LICENSE).

None of this covers SketchUp, LayOut or the Microsoft files the installer downloads.
