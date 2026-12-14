#!/usr/bin/env bash
# sketchup-linux: install SketchUp 2026 or newer (SketchUp + LayOut) on Linux with Wine,
# straight from the official Windows installer the user downloaded from Trimble.
#
#   ./install.sh SketchUp-YYYY-x-xxx-xx.exe [options]
#   ./install.sh --uninstall
#
# Options:
#   --lang CODE     extra UI language pack (pt-br, de, es, fr, it, ja, ko, pl, ru, sv,
#                   zh-cn, zh-tw, cs). Default: taken from $LANG; "none" skips it.
#   --studio        also install the Studio add-ons (Scan Essentials, Revit Importer).
#   --prefix DIR    New Wine prefix (default: ~/.local/share/sketchupYYYY).
#   --no-dxvk       keep Wine's own D3D (wined3d) instead of DXVK.
#   --msftedit PATH use a local 64-bit Windows msftedit.dll for LayOut (skips download).
#   --no-layout-fix skip installing native 64-bit msftedit.dll for LayOut.
#   --no-cef-patch  skip building the private Wine overlay (CEF user32.dll, ntdll.so file-stat cache).
#   --keep-build    keep this run's extracted files and print their location.
#   --uninstall     remove a prefix created by this script and its own shortcuts.
#
# Why not run the official setup.exe? Under Wine its InstallShield suite fails while
# staging the KB2999226 prerequisite ("invalid handle", 0x80070006), and Wine's msi
# cannot extract the MSI's spanned cabinets (Data1.cab -> Data11.cab). So this script
# unpacks the suite itself, turns the MSI into an uncompressed source image and runs
# msiexec on that.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/lib"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
PREFIX="${SU_PREFIX:-}"
BIN_DIR="${SU_BIN_DIR:-$HOME/.local/bin}"
APPS_DIR="$DATA_HOME/applications"
MIME_DIR="$DATA_HOME/mime"
BUILD_ROOT="${SU_BUILD_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/sketchup-linux-build}"
CACHE_DIR="${SU_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/sketchup-linux}"

EXE="" LANG_PACK="auto" STUDIO=0 DXVK=1 KEEP_BUILD=0 UNINSTALL=0
MSFTEDIT_PATH="" LAYOUT_FIX=1 CEF_PATCH=1

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --lang) [[ ${2:-} && $2 != -* ]] || die "--lang needs a value"; LANG_PACK="$2"; shift ;;
        --studio) STUDIO=1 ;;
        --prefix) [[ ${2:-} && $2 != -* ]] || die "--prefix needs a value"; PREFIX="$2"; shift ;;
        --no-dxvk) DXVK=0 ;;
        --msftedit) [[ ${2:-} && $2 != -* ]] || die "--msftedit needs a file path"; MSFTEDIT_PATH="$2"; shift ;;
        --no-layout-fix) LAYOUT_FIX=0 ;;
        --no-cef-patch) CEF_PATCH=0 ;;
        --keep-build) KEEP_BUILD=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) [ -z "$EXE" ] || die "pass only one installer"; EXE="$1" ;;
    esac
    shift
done

# SketchUp version (YYYY): SU_VERSION, else the installer's file name, else the record of an
# existing prefix (--uninstall). Prefixes made before the record existed are 2026.
VERSION="${SU_VERSION:-}"
if [ -z "$VERSION" ] && [[ $(basename -- "$EXE") =~ ^SketchUp-(20[0-9][0-9])- ]]; then
    VERSION="${BASH_REMATCH[1]}"
fi
if [ -z "$VERSION" ] && [ -n "$PREFIX" ] && [ -f "$PREFIX/.sketchup-linux/version" ]; then
    VERSION="$(cat -- "$PREFIX/.sketchup-linux/version")"
fi
VERSION="${VERSION:-2026}"
[[ $VERSION =~ ^20[0-9][0-9]$ ]] || die "invalid SketchUp version: $VERSION (set SU_VERSION=YYYY)"
PREFIX="${PREFIX:-$DATA_HOME/sketchup$VERSION}"
APPDIR="C:\\Program Files\\SketchUp\\SketchUp $VERSION"
APPDIR_UNIX="drive_c/Program Files/SketchUp/SketchUp $VERSION"

[[ $PREFIX != *$'\n'* && $PREFIX != *$'\r'* ]] || die "invalid prefix"
PREFIX_LEAF="$(basename -- "$PREFIX")"
[[ $PREFIX_LEAF != / && $PREFIX_LEAF != . && $PREFIX_LEAF != .. ]] || die "invalid prefix: $PREFIX"
PREFIX_PARENT="$(realpath -m -- "$(dirname -- "$PREFIX")")"
PREFIX="${PREFIX_PARENT%/}/$PREFIX_LEAF"
[[ $PREFIX != *$'\n'* && $PREFIX != *$'\r'* && ! -L $PREFIX ]] || die "invalid prefix: $PREFIX"
STATE="$PREFIX/.sketchup-linux"
export WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG="${WINEDEBUG:--all}"
# No Mono/Gecko prompts: SketchUp and LayOut need neither (web panels use their own CEF).
export WINEDLLOVERRIDES="mscoree,mshtml=;winemenubuilder.exe=d"

w() { wine "$@" >> "$STATE/install.log" 2>&1; }
winpath() { printf 'Z:%s' "${1//\//\\}"; }

integration_paths() {
    integration_sources=("sketchup$VERSION" "layout$VERSION" "sketchup$VERSION.desktop" "layout$VERSION.desktop" sketchup-linux.xml)
    integration_targets=(
        "$BIN_DIR/sketchup$VERSION" "$BIN_DIR/layout$VERSION"
        "$APPS_DIR/sketchup$VERSION.desktop" "$APPS_DIR/layout$VERSION.desktop"
        "$MIME_DIR/packages/sketchup-linux.xml"
    )
}

refresh_desktop() {
    command -v update-mime-database >/dev/null && update-mime-database "$MIME_DIR" >/dev/null 2>&1 || true
    command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
}

lock_prefix() {
    command -v flock >/dev/null || die "missing dependency: flock"
    exec {prefix_lock}< "$STATE"
    flock -xn "$prefix_lock" || die "another installer is using $PREFIX"
}

# ---------------------------------------------------------------- uninstall
if [ "$UNINSTALL" = 1 ]; then
    [ -z "$EXE" ] || die "--uninstall does not take an installer"
    [ -d "$STATE" ] && [ ! -L "$STATE" ] && [ -f "$STATE/owner" ] &&
        [ "$(cat -- "$STATE/owner")" = "$PREFIX" ] ||
        die "this prefix was not created by this version of the installer: $PREFIX"
    lock_prefix
    locations=()
    mapfile -t locations < "$STATE/locations"
    [ "${#locations[@]}" = 3 ] || die "invalid integration record in $STATE"
    BIN_DIR="${locations[0]}" APPS_DIR="${locations[1]}" MIME_DIR="${locations[2]}"
    integration_paths
    say "Removing SketchUp $VERSION (prefix: $PREFIX)"
    if command -v wineserver >/dev/null; then
        wineserver -k 2>/dev/null || true
        wineserver -w 2>/dev/null || true
    fi
    for i in "${!integration_targets[@]}"; do
        target="${integration_targets[i]}"
        if [ "$(readlink -- "$target" || true)" = "$STATE/${integration_sources[i]}" ]; then
            rm -- "$target"
        fi
    done
    rm -rf --one-file-system -- "$PREFIX"
    refresh_desktop
    say "Done."
    exit 0
fi

# ---------------------------------------------------------------- checks
[ -n "$EXE" ] || die "usage: $0 SketchUp-YYYY-*.exe [options]  (see --help)"
[ -f "$EXE" ] || die "installer not found: $EXE"
EXE="$(realpath -- "$EXE")"
for c in wine wineserver python3 cabextract flock; do
    command -v "$c" >/dev/null || die "missing dependency: $c"
done
wine_version="$(wine --version)"
if [[ $wine_version =~ ^wine-([0-9]+) ]] && (( BASH_REMATCH[1] < 9 )); then
    warn "Wine 9 or newer is recommended (found $wine_version)"
fi
[[ ! -e $PREFIX && ! -L $PREFIX ]] || die "prefix already exists; choose a new directory: $PREFIX"
BIN_DIR="$(realpath -m -- "$BIN_DIR")"
APPS_DIR="$(realpath -m -- "$APPS_DIR")"
MIME_DIR="$(realpath -m -- "$MIME_DIR")"
for dir in "$BIN_DIR" "$APPS_DIR" "$MIME_DIR"; do
    [[ $dir != *$'\n'* && $dir != *$'\r'* ]] || die "invalid integration directory: $dir"
done
integration_paths
for target in "${integration_targets[@]}"; do
    [[ ! -e $target && ! -L $target ]] || die "shortcut or MIME entry already exists: $target"
done

LANG_PACK="${LANG_PACK,,}"; LANG_PACK="${LANG_PACK/_/-}"
if [ "$LANG_PACK" = auto ]; then
    l="${LC_ALL:-${LC_MESSAGES:-${LANG:-en_US}}}"
    l="${l%%.*}"; l="${l%%@*}"; l="${l,,}"; l="${l/_/-}"
    case "$l" in
        pt-br|zh-cn|zh-tw) LANG_PACK="$l" ;;
        cs*|de*|es*|fr*|it*|ja*|ko*|pl*|ru*|sv*) LANG_PACK="${l%%-*}" ;;
        *) LANG_PACK=none ;;
    esac
fi
lcid=""
case "$LANG_PACK" in
    none|en|en-*) LANG_PACK=none ;;
    pt-br) lcid=1046 ;; de) lcid=1031 ;; es) lcid=1034 ;; fr) lcid=1036 ;; it) lcid=1040 ;;
    ja) lcid=1041 ;; ko) lcid=1042 ;; pl) lcid=1045 ;; ru) lcid=1049 ;; sv) lcid=1053 ;;
    zh-cn) lcid=2052 ;; zh-tw) lcid=1028 ;; cs) lcid=1029 ;;
    *) die "unsupported language: $LANG_PACK (see --help)" ;;
esac
if [ "$LANG_PACK" != none ] || [ "$STUDIO" = 1 ]; then
    command -v curl >/dev/null || die "missing dependency: curl (needed to download add-on packages)"
fi

# Free space: extracted MSI + cabinets + image + installed copy.
need_gb=8
BUILD_ROOT="$(realpath -m -- "$BUILD_ROOT")"
# Creating the cache directory must not pre-create the Wine prefix.
[[ $BUILD_ROOT != "$PREFIX" && $BUILD_ROOT != "$PREFIX/"* ]] || die "choose a build directory outside the prefix"
mkdir -p -- "$BUILD_ROOT"
avail_kb="$(df -Pk -- "$BUILD_ROOT" | awk 'NR==2{print $4}')"
[[ $avail_kb =~ ^[0-9]+$ ]] || die "could not check free space in $BUILD_ROOT"
avail_gb=$((avail_kb / 1048576))
[ "$avail_gb" -ge "$need_gb" ] || die "need about ${need_gb} GiB free in $BUILD_ROOT, have ${avail_gb} GiB"

BUILD="$(mktemp -d -- "${BUILD_ROOT%/}/run.XXXXXXXX")"
cleanup() {
    local status=$?
    if [ "$KEEP_BUILD" = 1 ]; then
        say "Build files: $BUILD"
    else
        rm -rf -- "$BUILD"
    fi
    if [ "$status" != 0 ] && [ -f "$STATE/install.log" ]; then
        warn "Installation failed. See $STATE/install.log and any MSI logs in $STATE."
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---------------------------------------------------------------- 1. unpack the suite
say "Unpacking the official installer"
python3 -I "$LIB/isx.py" "$EXE" "$BUILD/suite" \
    'Setup.xml' '.msi' 'SketchUp\' 'VC_redist.x64.exe' 'App-Logo.png' >/dev/null
MSI="$BUILD/suite/SketchUp/SketchUp $VERSION.msi"
VCREDIST="$(find "$BUILD/suite" -type f -name 'VC_redist.x64.exe' -print -quit)"
[ -f "$MSI" ] && [ -n "$VCREDIST" ] || die "this does not look like a SketchUp $VERSION installer (set SU_VERSION=YYYY if the file was renamed)"

# ---------------------------------------------------------------- 2. Wine prefix
say "Creating the Wine prefix in $PREFIX"
mkdir -p -- "$(dirname -- "$PREFIX")"
mkdir -- "$PREFIX" || die "could not create a new prefix: $PREFIX"
mkdir -- "$STATE"
lock_prefix
printf '%s\n' "$BIN_DIR" "$APPS_DIR" "$MIME_DIR" > "$STATE/locations"
printf '%s\n' "$PREFIX" > "$STATE/owner"
printf '%s\n' "$VERSION" > "$STATE/version"
w wineboot -i; wineserver -w
w "$VCREDIST" /quiet /norestart; wineserver -w

# ---------------------------------------------------------------- 3. uncompressed MSI image
say "Preparing the MSI (this takes a minute)"
mkdir -p "$BUILD/cab" "$BUILD/idt/in" "$BUILD/image"
cp --reflink=auto "$MSI" "$BUILD/image/SketchUp $VERSION.msi"
IMG_MSI="$(winpath "$BUILD/image/SketchUp $VERSION.msi")"
(cd "$BUILD/cab" && w msidb -d "$IMG_MSI" -x Data1.cab) || die "could not read Data1.cab from the MSI"
(cd "$BUILD/cab" && w msidb -d "$IMG_MSI" -x Data11.cab) || die "could not read Data11.cab from the MSI"
(cd "$BUILD/cab" && cabextract -q -d "$BUILD/files" Data1.cab) || die "cabextract failed"
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in")" -e Media File Directory Component
python3 -I "$LIB/admin_image.py" "$BUILD/idt/in" "$BUILD/files" "$BUILD/image" >/dev/null
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in/out")" -i File.idt Media.idt
if [ -n "$lcid" ]; then
    if [ -f "$BUILD/suite/SketchUp/$lcid.mst" ]; then
        cp -- "$BUILD/suite/SketchUp/$lcid.mst" "$BUILD/image/"
    else
        warn "missing MSI transform for $LANG_PACK"
    fi
fi

# Wine's msiexec re-quotes arguments with spaces, so properties go through a .bat file.
run_msi() {  # run_msi DIR MSI_NAME [EXTRA_PROPERTIES]
    local rc=0 msi_log="$PREFIX/drive_c/sketchup-linux-msi.log"
    rm -f -- "$msi_log" || return
    printf '@echo off\r\nmsiexec /i "%s" /qn /l*v C:\\sketchup-linux-msi.log %s\r\nexit /b %%ERRORLEVEL%%\r\n' \
        "$2" "${3:-}" > "$1/run-msi.bat" || return
    (cd "$1" && w cmd /c run-msi.bat) || rc=$?
    wineserver -w || return
    if [ -f "$msi_log" ]; then
        mv -- "$msi_log" "$STATE/${2%.msi}.log" || return
    fi
    return "$rc"
}

# ---------------------------------------------------------------- 4. install
say "Installing SketchUp $VERSION and LayOut $VERSION"
props="INSTALLDIR=\"$APPDIR\""
[ -n "$lcid" ] && [ -f "$BUILD/image/$lcid.mst" ] && props="$props TRANSFORMS=$lcid.mst"
run_msi "$BUILD/image" "SketchUp $VERSION.msi" "$props" || die "msiexec failed for SketchUp $VERSION.msi (exit $?)"
[ -f "$PREFIX/$APPDIR_UNIX/SketchUp/SketchUp.exe" ] && [ -f "$PREFIX/$APPDIR_UNIX/LayOut/LayOut.exe" ] ||
    die "MSI did not install both SketchUp.exe and LayOut.exe"

fetch() {  # fetch FOLDER_NAME -> prints the local path of the verified download
    local url md5 file
    read -r url md5 file < <(python3 -I "$LIB/manifest.py" "$BUILD/suite/Setup.xml" "$1") || return 1
    mkdir -p "$BUILD/dl" || return
    curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 \
        --max-time 900 --retry 3 --output "$BUILD/dl/$file" -- "$url" >&2 || return 1
    (cd "$BUILD/dl" && printf '%s  %s\n' "$md5" "$file" | md5sum -c --quiet -) >&2 ||
        { warn "checksum mismatch: $file"; return 1; }
    printf '%s\n' "$BUILD/dl/$file"
}
package_failures=()
add_package() {  # add_package FOLDER_NAME
    local f
    say "Adding: $1"
    if ! f="$(fetch "$1")"; then
        warn "skipped $1 (download failed)"
        package_failures+=("$1")
    elif ! run_msi "$(dirname "$f")" "$(basename "$f")" "INSTALLDIR=\"$APPDIR\""; then
        warn "msiexec failed for $1"
        package_failures+=("$1")
    fi
}
[ "$LANG_PACK" != none ] && add_package "$LANG_PACK"
if [ "$STUDIO" = 1 ]; then
    add_package "Scan Essentials for SketchUp"
    add_package "Scan Essentials for LayOut"
    add_package "Revit Importer"
fi

# ---------------------------------------------------------------- 5. tuning
say "Applying graphics and font settings"
dxvk_dlls=(d3d9 d3d10core d3d11 dxgi)
has_dxvk() {
    local dll
    for dll in "${dxvk_dlls[@]}"; do
        [ -f "$1/x86_64-windows/$dll.dll" ] || return 1
    done
}
find_dxvk() {
    local d
    if [ -n "${SU_DXVK_DIR:-}" ]; then
        if has_dxvk "$SU_DXVK_DIR"; then
            printf '%s\n' "$SU_DXVK_DIR"
            return 0
        fi
        warn "incomplete DXVK installation in $SU_DXVK_DIR"
        return 1
    fi
    for d in /usr/share/steam/compatibilitytools.d/*/files/lib{,64}/wine/dxvk \
             "$HOME"/.steam/root/compatibilitytools.d/*/files/lib{,64}/wine/dxvk \
             "$HOME"/.local/share/Steam/compatibilitytools.d/*/files/lib{,64}/wine/dxvk \
             /usr/share/dxvk /usr/lib/dxvk; do
        if has_dxvk "$d"; then
            printf '%s\n' "$d"
            return 0
        fi
    done
    return 1
}
dxvk_ok=0
if [ "$DXVK" = 1 ]; then
    if d="$(find_dxvk)"; then
        say "Using DXVK from $d"
        for dll in "${dxvk_dlls[@]}"; do
            cp --remove-destination -- "$d/x86_64-windows/$dll.dll" "$PREFIX/drive_c/windows/system32/"
            if [ -f "$d/i386-windows/$dll.dll" ] && [ -d "$PREFIX/drive_c/windows/syswow64" ]; then
                cp --remove-destination -- "$d/i386-windows/$dll.dll" "$PREFIX/drive_c/windows/syswow64/"
            fi
        done
        dxvk_ok=1
    elif [ -z "${SU_DXVK_DIR:-}" ] && command -v winetricks >/dev/null; then
        winetricks -q dxvk >> "$STATE/install.log" 2>&1 && dxvk_ok=1
    fi
    [ "$dxvk_ok" = 1 ] || warn "DXVK unavailable; using WineD3D"
fi
{
    printf 'Windows Registry Editor Version 5.00\r\n\r\n'
    printf '[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r\n'
    # Explicit builtin overrides also cover an interrupted winetricks fallback.
    d3d_override=builtin
    [ "$dxvk_ok" = 0 ] || d3d_override=native,builtin
    for dll in "${dxvk_dlls[@]}"; do printf '"%s"="%s"\r\n' "$dll" "$d3d_override"; done
    for dll in concrt140 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids vcomp140 vcruntime140 vcruntime140_1; do
        printf '"*%s"="native,builtin"\r\n' "$dll"
    done
    # Smooth (subpixel) font rendering instead of Wine's default grayscale/none.
    printf '\r\n[HKEY_CURRENT_USER\\Control Panel\\Desktop]\r\n'
    printf '"FontSmoothing"="2"\r\n"FontSmoothingType"=dword:00000002\r\n"FontSmoothingGamma"=dword:00000578\r\n"FontSmoothingOrientation"=dword:00000001\r\n'
    # Prefer GLX over Wine's X11 EGL backend: fixes NVIDIA/hybrid rendering and blank CEF dialogs.
    printf '\r\n[HKEY_CURRENT_USER\\Software\\Wine\\X11 Driver]\r\n'
    printf '"UseEGL"="N"\r\n'
    # Ruby's win32/resolv.rb (loaded by net/http) opens this key; Wine does not create it,
    # so any extension that requires net/http fails to load without it.
    printf '\r\n[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Services\\Tcpip\\Parameters\\Interfaces]\r\n'
} > "$BUILD/tuning.reg"
w regedit /S "$(winpath "$BUILD/tuning.reg")"; wineserver -w

# ---------------------------------------------------------------- 5b. LayOut 64-bit msftedit.dll
# LayOutRTF.dll loads msftedit.dll (RichEdit 4.1). Wine's builtin forwards to riched20.dll,
# which crashes LayOut on startup. Placing native 64-bit msftedit.dll inside LayOut/ and
# overriding msftedit=n,b;riched20=d only in the LayOut launcher fixes LayOut without touching SketchUp.
is_pe64_dll() {
    python3 -I -c '
import struct, sys
data = open(sys.argv[1], "rb").read(4096)
if len(data) < 64 or data[:2] != b"MZ":
    sys.exit(1)
pe = struct.unpack_from("<I", data, 0x3C)[0]
if pe + 6 > len(data) or data[pe:pe+4] != b"PE\x00\x00":
    sys.exit(1)
machine = struct.unpack_from("<H", data, pe + 4)[0]
sys.exit(0 if machine == 0x8664 else 1)
' "$1" 2>/dev/null
}

layout_fix_ok=0
if [ "$LAYOUT_FIX" = 1 ]; then
    layout_dst="$PREFIX/$APPDIR_UNIX/LayOut/msftedit.dll"
    cached_msftedit="$CACHE_DIR/msftedit.dll"
    if [ -n "$MSFTEDIT_PATH" ]; then
        [ -f "$MSFTEDIT_PATH" ] || die "msftedit.dll not found: $MSFTEDIT_PATH"
        is_pe64_dll "$MSFTEDIT_PATH" || die "not a 64-bit Windows PE DLL: $MSFTEDIT_PATH"
        cp -f -- "$MSFTEDIT_PATH" "$layout_dst"
        mkdir -p -- "$CACHE_DIR"
        cp -f -- "$MSFTEDIT_PATH" "$cached_msftedit"
        layout_fix_ok=1
        say "Installed 64-bit msftedit.dll for LayOut from $MSFTEDIT_PATH"
    elif [ -f "$cached_msftedit" ] && is_pe64_dll "$cached_msftedit"; then
        cp -f -- "$cached_msftedit" "$layout_dst"
        layout_fix_ok=1
        say "Installed cached 64-bit msftedit.dll for LayOut"
    elif command -v curl >/dev/null && command -v sha256sum >/dev/null; then
        say "Fetching 64-bit msftedit.dll for LayOut (Win7 SP1 archive, ~903 MiB; cached afterwards)"
        sp1_url="http://download.windowsupdate.com/msdownload/update/software/svpk/2011/02/windows6.1-kb976932-x64_74865ef2562006e51d7f9333b4a8d45b7a749dab.exe"
        sp1_sha256="f4d1d418d91b1619688a482680ee032ffd2b65e420c6d2eaecf8aa3762aa64c8"
        sp1_member="amd64_microsoft-windows-msftedit_31bf3856ad364e35_6.1.7601.17514_none_33f6fe754dd11735/msftedit.dll"
        sp1_exe="$BUILD/win7sp1-x64.exe"
        if curl -fL --connect-timeout 15 --max-time 900 --retry 2 -o "$sp1_exe" "$sp1_url" &&
           printf '%s  %s\n' "$sp1_sha256" "$sp1_exe" | sha256sum -c --quiet - &&
           mkdir -p "$BUILD/msftedit" &&
           cabextract -q -d "$BUILD/msftedit" -L -F "$sp1_member" "$sp1_exe" &&
           [ -f "$BUILD/msftedit/$sp1_member" ] && is_pe64_dll "$BUILD/msftedit/$sp1_member"; then
            mkdir -p -- "$CACHE_DIR"
            cp -f -- "$BUILD/msftedit/$sp1_member" "$cached_msftedit"
            cp -f -- "$cached_msftedit" "$layout_dst"
            layout_fix_ok=1
            say "Installed 64-bit msftedit.dll for LayOut"
        else
            warn "could not fetch 64-bit msftedit.dll; LayOut may crash until msftedit.dll is added (see README)"
        fi
        rm -rf -- "$sp1_exe" "$BUILD/msftedit"
    else
        warn "curl or sha256sum unavailable; skipping LayOut msftedit.dll fix"
    fi
fi

# ---------------------------------------------------------------- 5c. CEF user32.dll Wine overlay
# ANGLE in SketchUp's embedded CEF fails with WGL_NV_DX_interop2 when WindowFromDC(GetDC(NULL))
# returns explorer.exe's desktop window. Building a private Wine overlay with a patched user32.dll
# fixes blank HTML dialogs (Welcome, Sign-In, Extension Manager, plugin HtmlDialogs).
cef_patch_ok=0
if [ "$CEF_PATCH" = 1 ] && [ -x "$LIB/build_wine_user32.sh" ]; then
    say "Setting up private Wine user32.dll overlay for CEF web panels"
    if "$LIB/build_wine_user32.sh" "$STATE/wine" --cache-dir "$CACHE_DIR" >> "$STATE/install.log" 2>&1; then
        cef_patch_ok=1
        say "CEF user32.dll Wine overlay ready"
    else
        warn "could not build CEF user32.dll overlay (see $STATE/install.log); HTML panels may need SU_CEF_DISABLE_GPU=1"
    fi
fi

# ---------------------------------------------------------------- 6. launchers and menu
say "Creating launchers and menu entries"
mkdir -p "$BIN_DIR" "$APPS_DIR" "$MIME_DIR/packages" "$PREFIX/icons"
cp "$BUILD/suite/SU-App-Logo.png" "$PREFIX/icons/sketchup.png" 2>/dev/null || true
cp "$BUILD/suite/LO-App-Logo.png" "$PREFIX/icons/layout.png" 2>/dev/null || true

make_launcher() {  # make_launcher NAME EXE_RELATIVE [IS_LAYOUT]
    local out="$STATE/$1" is_layout="${3:-0}"
    {
        printf '#!/usr/bin/env bash\nexport WINEPREFIX=%q\nexe=%q\nstate_dir=%q\nis_layout=%q\n' \
            "$PREFIX" "$PREFIX/$APPDIR_UNIX/$2" "$STATE" "$is_layout"
        cat <<'EOF'
# generated by sketchup-linux. Settings (environment variables):
#   SU_GPU=auto|nvidia|default   which GPU renders (auto: NVIDIA when it is the second GPU)
#   SU_RENDERER=native|zink      zink runs the OpenGL viewport on top of Vulkan (Mesa)
#   SU_DXVK=0                    use WineD3D for this launch
#   SU_WINE_OVERLAY=0            bypass the private CEF user32.dll Wine overlay
#   QSG_RHI_BACKEND=opengl       Qt Quick renderer (opengl avoids black Extension Manager on NVIDIA)
export WINEARCH=win64 WINEDEBUG="${WINEDEBUG:--all}"
export QSG_RHI_BACKEND="${QSG_RHI_BACKEND:-opengl}"

# Activate private Wine overlay (patched user32.dll for CEF) if it matches the installed Wine version.
wine_overlay="$state_dir/wine"
if [ "${SU_WINE_OVERLAY:-1}" != 0 ] && [ -x "$wine_overlay/bin/wine" ] && [ -f "$wine_overlay/version" ]; then
    sys_wine_ver="$(wine --version 2>/dev/null || true)"
    ov_wine_ver="$(cat -- "$wine_overlay/version")"
    if [ -n "$sys_wine_ver" ] && [ "$sys_wine_ver" = "$ov_wine_ver" ]; then
        export PATH="$wine_overlay/bin:$PATH"
        export WINE_HIDE_DESKTOP_DC_WINDOW=1
        # Only read by the overlay's patched ntdll.so: reuse mountmgr volume replies for 2 s.
        export WINE_MOUNTMGR_CACHE=1
    else
        printf 'sketchup-linux: system Wine changed (%s -> %s); skipping CEF user32 overlay. Refresh with lib/build_wine_user32.sh %q\n' \
            "$ov_wine_ver" "$sys_wine_ver" "$wine_overlay" >&2
    fi
fi

export WINEDLLOVERRIDES="mscoree,mshtml=;winemenubuilder.exe=d"
if [ "$is_layout" = 1 ] && [ -f "$(dirname -- "$exe")/msftedit.dll" ]; then
    # Wine's builtin riched20 registers RichEdit50W before msftedit.dll loads, causing
    # native msftedit.dll DllMain to fail unless riched20 is disabled for LayOut.
    WINEDLLOVERRIDES="msftedit=n,b;riched20=d;$WINEDLLOVERRIDES"
fi
if [ "${SU_DXVK:-1}" = 0 ]; then
    WINEDLLOVERRIDES+=";d3d9,d3d10core,d3d11,dxgi=b"
fi
gpu="${SU_GPU:-auto}"
if [ "$gpu" = auto ]; then
    gpu=default
    shopt -s nullglob
    cards=(/sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9])
    if [ -e /proc/driver/nvidia/version ] && [ "${#cards[@]}" -gt 1 ]; then gpu=nvidia; fi
fi
if [ "${SU_RENDERER:-native}" = zink ]; then
    export __GLX_VENDOR_LIBRARY_NAME=mesa MESA_LOADER_DRIVER_OVERRIDE=zink
    [ "$gpu" = nvidia ] && export VK_LOADER_DRIVERS_SELECT='nvidia*' __VK_LAYER_NV_optimus=NVIDIA_only
elif [ "$gpu" = nvidia ]; then
    export __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only
fi
export __GL_THREADED_OPTIMIZATIONS=1 __GL_SHADER_DISK_CACHE=1 __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1
args=()
for a in "$@"; do
    if [ -e "$a" ]; then
        path=$(realpath -- "$a") && path=$(winepath -w "$path") && [ -n "$path" ] || {
            printf 'Cannot convert file path for Wine: %s\n' "$a" >&2
            exit 1
        }
        args+=("$path")
    else
        args+=("$a")
    fi
done
exec wine "$exe" "${args[@]}"
EOF
    } > "$out"
    chmod +x "$out"
}
make_launcher "sketchup$VERSION" 'SketchUp/SketchUp.exe' 0
make_launcher "layout$VERSION" 'LayOut/LayOut.exe' 1

cat > "$STATE/sketchup-linux.xml" <<'EOF'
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
desktop_string() {
    printf '%s' "${1//\\/\\\\}"
}

desktop_exec_arg() {
    local arg="$1" backtick=$'\x60'
    arg="${arg//\\/\\\\}"
    arg="${arg//\"/\\\"}"
    arg="${arg//\$/\\\$}"
    arg="${arg//"$backtick"/\\$backtick}"
    arg="${arg//%/%%}"
    desktop_string "\"$arg\""
}

desktop() {  # desktop ID NAME COMMENT ICON MIME [WITH_RECOVERY]
    local with_recovery="${6:-0}"
    {
        cat <<EOF
[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$(desktop_exec_arg "$BIN_DIR/$1") %F
Icon=$(desktop_string "$PREFIX/icons/$4.png")
MimeType=$5;
Categories=Graphics;3DGraphics;Engineering;
PrefersNonDefaultGPU=false
StartupWMClass=$4.exe
Terminal=false
EOF
        if [ "$with_recovery" = 1 ]; then
            cat <<EOF
Actions=recovery;

[Desktop Action recovery]
Name=Recovery mode (CEF DevTools on port 9222)
Exec=env SU_CEF_DBG_PORT=9222 $(desktop_exec_arg "$BIN_DIR/$1") %F
EOF
        fi
    } > "$STATE/$1.desktop"
}
desktop "sketchup$VERSION" "SketchUp $VERSION" "3D modeling" sketchup application/vnd.sketchup.skp 1
desktop "layout$VERSION" "LayOut $VERSION" "2D documents from SketchUp models" layout application/x-sketchup-layout 0
for i in "${!integration_targets[@]}"; do
    ln -sT -- "$STATE/${integration_sources[i]}" "${integration_targets[i]}"
done
refresh_desktop

if [ "${#package_failures[@]}" -gt 0 ]; then
    warn "Installed the base applications. Requested packages failed: ${package_failures[*]}"
else
    say "Installation complete."
fi
say "Launch: $BIN_DIR/sketchup$VERSION (or $BIN_DIR/layout$VERSION), or use the app menu."
