# sketchup-linux

Install **SketchUp 2026** (SketchUp + LayOut) on Linux with Wine, from the official
Windows installer you download from Trimble. Nothing from Trimble is bundled here:
the script only unpacks the installer you provide.

```bash
./install.sh ~/Downloads/SketchUp-2026-2-243-76.exe
```

Then run `sketchup2026` or `layout2026`, or open them from the app menu.
`.skp` and `.layout` files open with them.

## What it does

1. Unpacks the InstallShield suite inside the `.exe` (`lib/isx.py`).
2. Creates a 64-bit Wine prefix and installs the bundled Visual C++ runtime.
3. Turns the SketchUp MSI into an uncompressed source image (`lib/admin_image.py`)
   and installs it with `msiexec`, so the files and registry match a Windows install.
4. Downloads and installs the UI language pack from SketchUp's own server, just as the
   official installer does. The MD5 comes from the installer's manifest.
5. Installs DXVK (from a local Proton build, or `winetricks dxvk`) and turns on smooth
   font rendering.
6. Creates launchers, menu entries, icons and file associations.

Why not just run the `.exe` in Wine? Two Wine problems stop it:

- The suite fails while staging the KB2999226 prerequisite
  (`error 80070006 while staging parcels`, shown as "invalid handle").
- Wine's msi cannot extract the MSI's spanned cabinets (`Data1.cab` → `Data11.cab`).

## Options

| Option | Effect |
|---|---|
| `--lang CODE` | UI language pack (`pt-br`, `de`, `es`, `fr`, `it`, `ja`, `ko`, `pl`, `ru`, `sv`, `zh-cn`, `zh-tw`, `cs`). Default comes from `$LANG`. `none` skips it. |
| `--studio` | Also install the Studio add-ons (Scan Essentials, Revit Importer). |
| `--prefix DIR` | Wine prefix. Default: `~/.local/share/sketchup2026`. |
| `--no-dxvk` | Keep Wine's own D3D. |
| `--uninstall` | Remove everything the script created. |

## Graphics

- The 3D viewport is **OpenGL**. Wine passes it straight to your driver.
- The web panels (welcome screen, sign-in, 3D Warehouse, Extension Warehouse) run on
  Chromium (CEF) with Direct3D 11. DXVK turns that into **Vulkan**.
- `SU_RENDERER=zink sketchup2026` also runs the OpenGL viewport on Vulkan, through
  Mesa's Zink. Try it if the viewport has glitches or stutters with your driver.
- On laptops with a second NVIDIA GPU, the launcher uses it automatically.
  `SU_GPU=default` keeps the integrated GPU and `SU_GPU=nvidia` forces the NVIDIA one.

## Requirements

`wine` (9 or newer), `python3`, `cabextract`, `curl`. Optionally `winetricks`, used
when no DXVK copy is found locally. You need about 8 GB free during the install.

## Status

Tested with SketchUp 2026.2 (26.2.243) and Wine 11.22. Install, launch and the
Trimble terms screen work for both SketchUp and LayOut. Signing in, licensing and
day-to-day modeling still need wider testing.
