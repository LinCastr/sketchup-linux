#!/usr/bin/env bash
# sketchup-linux: install SketchUp 2026 (SketchUp + LayOut) on Linux with Wine,
# straight from the official Windows installer the user downloaded from Trimble.
#
#   ./install.sh SketchUp-2026-x-xxx-xx.exe [options]
#   ./install.sh --uninstall
#
# Options:
#   --lang CODE     extra UI language pack (pt-br, de, es, fr, it, ja, ko, pl, ru, sv,
#                   zh-cn, zh-tw, cs). Default: taken from $LANG; "none" skips it.
#   --studio        also install the Studio add-ons (Scan Essentials, Revit Importer).
#   --prefix DIR    Wine prefix (default: ~/.local/share/sketchup2026).
#   --no-dxvk       keep Wine's own D3D (wined3d) instead of DXVK.
#   --keep-build    keep the extracted files in the build dir.
#   --uninstall     remove the prefix, launchers, menu entries and file associations.
#
# Why not run the official setup.exe? Under Wine its InstallShield suite fails while
# staging the KB2999226 prerequisite ("invalid handle", 0x80070006), and Wine's msi
# cannot extract the MSI's spanned cabinets (Data1.cab -> Data11.cab). So this script
# unpacks the suite itself, turns the MSI into an uncompressed source image and runs
# msiexec on that. The result is the same files and registry as a Windows install.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/lib"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
PREFIX="${SU_PREFIX:-$DATA_HOME/sketchup2026}"
BIN_DIR="${SU_BIN_DIR:-$HOME/.local/bin}"
APPS_DIR="$DATA_HOME/applications"
MIME_DIR="$DATA_HOME/mime"
BUILD="${SU_BUILD_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/sketchup-linux-build}"
APPDIR='C:\Program Files\SketchUp\SketchUp 2026'

EXE="" LANG_PACK="auto" STUDIO=0 DXVK=1 KEEP_BUILD=0 UNINSTALL=0

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --lang) LANG_PACK="${2:?--lang needs a value}"; shift ;;
        --studio) STUDIO=1 ;;
        --prefix) PREFIX="${2:?--prefix needs a value}"; shift ;;
        --no-dxvk) DXVK=0 ;;
        --keep-build) KEEP_BUILD=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) EXE="$1" ;;
    esac
    shift
done

export WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG="${WINEDEBUG:--all}"
# No Mono/Gecko prompts: SketchUp and LayOut need neither (web panels use their own CEF).
export WINEDLLOVERRIDES="mscoree,mshtml=;winemenubuilder.exe=d"

w() { wine "$@" 2>/dev/null; }
winpath() { printf 'Z:%s' "${1//\//\\}"; }

# ---------------------------------------------------------------- uninstall
if [ "$UNINSTALL" = 1 ]; then
    say "Removing SketchUp 2026 (prefix: $PREFIX)"
    [ -d "$PREFIX" ] && { wineserver -k 2>/dev/null || true; rm -rf "$PREFIX"; }
    rm -f "$BIN_DIR/sketchup2026" "$BIN_DIR/layout2026" \
          "$APPS_DIR/sketchup2026.desktop" "$APPS_DIR/layout2026.desktop" \
          "$MIME_DIR/packages/sketchup-linux.xml"
    command -v update-mime-database >/dev/null && update-mime-database "$MIME_DIR" >/dev/null 2>&1 || true
    command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    say "Done."
    exit 0
fi

# ---------------------------------------------------------------- checks
[ -n "$EXE" ] || die "usage: $0 SketchUp-2026-*.exe [options]  (see --help)"
[ -f "$EXE" ] || die "installer not found: $EXE"
EXE="$(realpath "$EXE")"
for c in wine wineserver python3 cabextract; do
    command -v "$c" >/dev/null || die "missing dependency: $c"
done
wine_major="$(wine --version | sed -E 's/^wine-([0-9]+).*/\1/')"
[ "${wine_major:-0}" -ge 9 ] 2>/dev/null || warn "Wine $(wine --version) is old; Wine 9 or newer is recommended"
[ -e "$PREFIX/drive_c/Program Files/SketchUp/SketchUp 2026/SketchUp/SketchUp.exe" ] &&
    die "SketchUp 2026 is already installed in $PREFIX (run --uninstall first)"

if [ "$LANG_PACK" = auto ]; then
    l="${LANG:-en_US}"; l="${l%%.*}"; l="${l,,}"; l="${l/_/-}"
    case "$l" in
        pt-br|zh-cn|zh-tw) LANG_PACK="$l" ;;
        cs*|de*|es*|fr*|it*|ja*|ko*|pl*|ru*|sv*) LANG_PACK="${l%%-*}" ;;
        *) LANG_PACK=none ;;
    esac
fi
case "$LANG_PACK" in none|en|en-*) LANG_PACK=none ;; esac
if [ "$LANG_PACK" != none ] || [ "$STUDIO" = 1 ]; then
    command -v curl >/dev/null || die "missing dependency: curl (needed to download add-on packages)"
fi

# Free space: extracted MSI + cabinets + image + installed copy.
need_gb=8
avail_gb=$(( $(df -Pk "$(dirname "$BUILD")" | awk 'NR==2{print $4}') / 1048576 ))
[ "$avail_gb" -ge "$need_gb" ] || die "need about ${need_gb} GB free in $(dirname "$BUILD"), have ${avail_gb} GB"

rm -rf "$BUILD"; mkdir -p "$BUILD"
cleanup() { [ "$KEEP_BUILD" = 1 ] || rm -rf "$BUILD"; }
trap cleanup EXIT

# ---------------------------------------------------------------- 1. unpack the suite
say "Unpacking the official installer"
python3 -I "$LIB/isx.py" "$EXE" "$BUILD/suite" \
    'Setup.xml' '.msi' 'SketchUp\' 'VC_redist.x64.exe' 'App-Logo.png' >/dev/null
MSI="$(find "$BUILD/suite/SketchUp" -maxdepth 1 -name '*.msi' | head -1)"
VCREDIST="$(find "$BUILD/suite" -name 'VC_redist.x64.exe' | head -1)"
[ -n "$MSI" ] && [ -n "$VCREDIST" ] || die "this does not look like a SketchUp 2026 installer"

# ---------------------------------------------------------------- 2. Wine prefix
say "Creating the Wine prefix in $PREFIX"
mkdir -p "$(dirname "$PREFIX")"
w wineboot -i; wineserver -w
w "$VCREDIST" /quiet /norestart; wineserver -w

# ---------------------------------------------------------------- 3. uncompressed MSI image
say "Preparing the MSI (this takes a minute)"
mkdir -p "$BUILD/cab" "$BUILD/idt/in" "$BUILD/image"
cp --reflink=auto "$MSI" "$BUILD/image/SketchUp 2026.msi"
IMG_MSI="$(winpath "$BUILD/image/SketchUp 2026.msi")"
(cd "$BUILD/cab" && for cab in Data1.cab Data11.cab; do w msidb -d "$IMG_MSI" -x "$cab" || true; done)
[ -f "$BUILD/cab/Data1.cab" ] || die "could not read the cabinets from the MSI"
(cd "$BUILD/cab" && cabextract -q -d "$BUILD/files" Data1.cab) || die "cabextract failed"
rm -rf "$BUILD/cab"
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in")" -e Media File Directory Component
python3 -I "$LIB/admin_image.py" "$BUILD/idt/in" "$BUILD/files" "$BUILD/image" >/dev/null
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in/out")" -i File.idt Media.idt
for mst in "$BUILD/suite/SketchUp/"*.mst; do cp "$mst" "$BUILD/image/"; done

# Wine's msiexec re-quotes arguments with spaces, so properties go through a .bat file.
run_msi() {  # run_msi DIR MSI_NAME [EXTRA_PROPERTIES]
    printf '@echo off\r\nmsiexec /i "%s" /qn %s\r\nexit /b %%ERRORLEVEL%%\r\n' "$2" "${3:-}" > "$1/run-msi.bat"
    (cd "$1" && w cmd /c run-msi.bat); local rc=$?
    wineserver -w
    return $rc
}

# ---------------------------------------------------------------- 4. install
say "Installing SketchUp 2026 and LayOut 2026"
lcid=""
case "$LANG_PACK" in
    pt-br) lcid=1046 ;; de) lcid=1031 ;; es) lcid=1034 ;; fr) lcid=1036 ;; it) lcid=1040 ;;
    ja) lcid=1041 ;; ko) lcid=1042 ;; pl) lcid=1045 ;; ru) lcid=1049 ;; sv) lcid=1053 ;;
    zh-cn) lcid=2052 ;; zh-tw) lcid=1028 ;; cs) lcid=1029 ;;
esac
props="INSTALLDIR=\"$APPDIR\""
[ -n "$lcid" ] && [ -f "$BUILD/image/$lcid.mst" ] && props="$props TRANSFORMS=$lcid.mst"
run_msi "$BUILD/image" "SketchUp 2026.msi" "$props" || die "msiexec failed for SketchUp 2026.msi (exit $?)"
rm -rf "$BUILD/image" "$BUILD/files"

fetch() {  # fetch FOLDER_NAME -> prints the local path of the verified download
    local url md5 file
    read -r url md5 file < <(python3 -I "$LIB/manifest.py" "$BUILD/suite/Setup.xml" "$1") || return 1
    mkdir -p "$BUILD/dl"
    curl -fsSL --retry 3 -o "$BUILD/dl/$file" "$url" >&2 || return 1
    echo "$md5  $BUILD/dl/$file" | md5sum -c --quiet - >&2 || { warn "checksum mismatch: $file"; return 1; }
    echo "$BUILD/dl/$file"
}
add_package() {  # add_package FOLDER_NAME
    local f
    say "Adding: $1"
    f="$(fetch "$1")" || { warn "skipped $1 (download failed)"; return 0; }
    run_msi "$(dirname "$f")" "$(basename "$f")" "INSTALLDIR=\"$APPDIR\"" || warn "msiexec failed for $1"
}
[ "$LANG_PACK" != none ] && add_package "$LANG_PACK"
if [ "$STUDIO" = 1 ]; then
    add_package "Scan Essentials for SketchUp"
    add_package "Scan Essentials for LayOut"
    add_package "Revit Importer"
fi

# ---------------------------------------------------------------- 5. tuning
say "Applying graphics and font settings"
find_dxvk() {
    local d
    [ -n "${SU_DXVK_DIR:-}" ] && { echo "$SU_DXVK_DIR"; return; }
    for d in /usr/share/steam/compatibilitytools.d/*/files/lib/wine/dxvk \
             "$HOME"/.steam/root/compatibilitytools.d/*/files/lib/wine/dxvk \
             "$HOME"/.local/share/Steam/compatibilitytools.d/*/files/lib/wine/dxvk \
             /usr/share/dxvk /usr/lib/dxvk; do
        [ -f "$d/x86_64-windows/d3d11.dll" ] && { echo "$d"; return; }
    done
}
dxvk_ok=0
if [ "$DXVK" = 1 ]; then
    if d="$(find_dxvk)" && [ -n "$d" ]; then
        for dll in d3d9 d3d10core d3d11 dxgi; do
            cp -f "$d/x86_64-windows/$dll.dll" "$PREFIX/drive_c/windows/system32/"
            [ -f "$d/i386-windows/$dll.dll" ] && cp -f "$d/i386-windows/$dll.dll" "$PREFIX/drive_c/windows/syswow64/"
        done
        dxvk_ok=1
    elif command -v winetricks >/dev/null; then
        winetricks -q dxvk >/dev/null 2>&1 && dxvk_ok=1
    fi
    [ "$dxvk_ok" = 1 ] || warn "DXVK not found and winetricks unavailable: web panels will use wined3d"
fi
{
    printf 'Windows Registry Editor Version 5.00\r\n\r\n'
    printf '[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r\n'
    if [ "$dxvk_ok" = 1 ]; then
        for dll in d3d9 d3d10core d3d11 dxgi; do printf '"%s"="native"\r\n' "$dll"; done
    fi
    for dll in concrt140 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids vcomp140 vcruntime140 vcruntime140_1; do
        printf '"*%s"="native,builtin"\r\n' "$dll"
    done
    # Smooth (subpixel) font rendering instead of Wine's default grayscale/none.
    printf '\r\n[HKEY_CURRENT_USER\\Control Panel\\Desktop]\r\n'
    printf '"FontSmoothing"="2"\r\n"FontSmoothingType"=dword:00000002\r\n"FontSmoothingGamma"=dword:00000578\r\n"FontSmoothingOrientation"=dword:00000001\r\n'
} > "$BUILD/tuning.reg"
w regedit /S "$(winpath "$BUILD/tuning.reg")"; wineserver -w

# ---------------------------------------------------------------- 6. launchers and menu
say "Creating launchers and menu entries"
mkdir -p "$BIN_DIR" "$APPS_DIR" "$MIME_DIR/packages" "$PREFIX/icons"
cp "$BUILD/suite/SU-App-Logo.png" "$PREFIX/icons/sketchup.png" 2>/dev/null || true
cp "$BUILD/suite/LO-App-Logo.png" "$PREFIX/icons/layout.png" 2>/dev/null || true

make_launcher() {  # make_launcher NAME EXE_RELATIVE
    local out="$BIN_DIR/$1"
    [ -e "$out" ] && ! grep -q 'generated by sketchup-linux' "$out" && cp "$out" "$out.bak"
    cat > "$out" <<EOF
#!/usr/bin/env bash
# generated by sketchup-linux. Settings (environment variables):
#   SU_GPU=auto|nvidia|default   which GPU renders (auto: NVIDIA when it is the second GPU)
#   SU_RENDERER=native|zink      zink runs the OpenGL viewport on top of Vulkan (Mesa)
export WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG="\${WINEDEBUG:--all}"
export WINEDLLOVERRIDES="mscoree,mshtml=;winemenubuilder.exe=d"
gpu="\${SU_GPU:-auto}"
if [ "\$gpu" = auto ]; then
    gpu=default
    if [ -e /proc/driver/nvidia/version ] && [ "\$(ls -d /sys/class/drm/card[0-9] 2>/dev/null | wc -l)" -gt 1 ]; then gpu=nvidia; fi
fi
if [ "\${SU_RENDERER:-native}" = zink ]; then
    export __GLX_VENDOR_LIBRARY_NAME=mesa MESA_LOADER_DRIVER_OVERRIDE=zink
    [ "\$gpu" = nvidia ] && export VK_LOADER_DRIVERS_SELECT='nvidia*' __VK_LAYER_NV_optimus=NVIDIA_only
elif [ "\$gpu" = nvidia ]; then
    export __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only
fi
export __GL_THREADED_OPTIMIZATIONS=1 __GL_SHADER_DISK_CACHE=1 __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1
args=()
for a in "\$@"; do
    if [ -e "\$a" ]; then args+=("\$(winepath -w "\$a" 2>/dev/null)"); else args+=("\$a"); fi
done
exec wine "$APPDIR\\\\$2" "\${args[@]}"
EOF
    chmod +x "$out"
}
make_launcher sketchup2026 'SketchUp\SketchUp.exe'
make_launcher layout2026 'LayOut\LayOut.exe'

cat > "$MIME_DIR/packages/sketchup-linux.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">
  <mime-type type="application/vnd.sketchup.skp">
    <comment>SketchUp model</comment>
    <glob pattern="*.skp"/>
  </mime-type>
  <mime-type type="application/x-sketchup-layout">
    <comment>LayOut document</comment>
    <glob pattern="*.layout"/>
  </mime-type>
</mime-info>
EOF
desktop() {  # desktop ID NAME COMMENT ICON MIME
    cat > "$APPS_DIR/$1.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$BIN_DIR/$1 %F
Icon=$PREFIX/icons/$4.png
MimeType=$5;
Categories=Graphics;3DGraphics;Engineering;
StartupWMClass=$4.exe
Terminal=false
EOF
}
desktop sketchup2026 "SketchUp 2026" "3D modeling" sketchup application/vnd.sketchup.skp
desktop layout2026 "LayOut 2026" "2D documents from SketchUp models" layout application/x-sketchup-layout
command -v update-mime-database >/dev/null && update-mime-database "$MIME_DIR" >/dev/null 2>&1 || true
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true

say "Installed. Run: sketchup2026  (or layout2026), or open it from the app menu."
