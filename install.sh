#!/usr/bin/env bash
# sketchup-linux: install SketchUp 2027 or newer (SketchUp + LayOut) on Linux with Wine,
# straight from the official Windows installer the user downloaded from Trimble.
#
#   ./install.sh SketchUp-YYYY-x-xxx-xx.exe [options]
#   ./install.sh --uninstall
#
# Options:
#   --add-version   add 2024, 2025 or 2026 to an idle 2027 prefix (requires --prefix).
#   --lang CODE     extra UI language pack (pt-br, de, es, fr, it, ja, ko, pl, ru, sv,
#                   zh-cn, zh-tw, cs). Default: taken from $LANG; "none" skips it.
#   --studio        also install the Studio add-ons (Scan Essentials, Revit Importer).
#   --prefix DIR    New Wine prefix (default: ~/.local/share/sketchupYYYY).
#   --no-dx12       do not look for or download vkd3d-proton (2027).
#   --no-dxvk       keep Wine's own D3D (wined3d) instead of DXVK.
#   --vkd3d DIR     use DXVK and vkd3d-proton from a local Proton files/lib/wine directory.
#   --msftedit PATH use a local 64-bit Windows msftedit.dll for LayOut (skips download).
#   --no-layout-fix skip installing native 64-bit msftedit.dll for LayOut.
#   --no-cef-patch  skip building the private Wine overlay (CEF user32.dll, ntdll.so file-stat cache).
#   --no-dark-mode  skip the bundled 2027 dark theme and its startup settings.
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

ADD=0
EXE="" LANG_PACK="auto" STUDIO=0 DXVK=1 KEEP_BUILD=0 UNINSTALL=0
MSFTEDIT_PATH="" LAYOUT_FIX=1 CEF_PATCH=1
VKD3D_ROOT="" DARK_MODE=1 DX12=1

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --lang) [[ ${2:-} && $2 != -* ]] || die "--lang needs a value"; LANG_PACK="$2"; shift ;;
        --add-version) ADD=1 ;;
        --studio) STUDIO=1 ;;
        --prefix) [[ ${2:-} && $2 != -* ]] || die "--prefix needs a value"; PREFIX="$2"; shift ;;
        --no-dxvk) DXVK=0 ;;
        --vkd3d) [[ ${2:-} && $2 != -* ]] || die "--vkd3d needs a directory"; VKD3D_ROOT="$2"; shift ;;
        --msftedit) [[ ${2:-} && $2 != -* ]] || die "--msftedit needs a file path"; MSFTEDIT_PATH="$2"; shift ;;
        --no-layout-fix) LAYOUT_FIX=0 ;;
        --no-cef-patch) CEF_PATCH=0 ;;
        --no-dark-mode) DARK_MODE=0 ;;
        --no-dx12) DX12=0 ;;
        --keep-build) KEEP_BUILD=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
# Prefixes made before the version record existed are 2026.
if [ -z "$VERSION" ] && [ -n "$PREFIX" ] && [ -f "$PREFIX/.sketchup-linux/owner" ]; then VERSION=2026; fi
VERSION="${VERSION:-2027}"
[[ $VERSION =~ ^20[0-9][0-9]$ ]] || die "invalid SketchUp version: $VERSION (set SU_VERSION=YYYY)"
if (( ADD )); then
    [[ $PREFIX && $VERSION =~ ^202[456]$ && $UNINSTALL == 0 ]] || die "--add-version requires a 2024–2026 installer and explicit 2027 prefix"
fi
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
    [[ ! -d $STATE/versions ]] || die "Shared prefix: restore its backup instead of removing a single version"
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
# The 2027 graphics engine needs DX12: use a local Proton, else download pinned releases.
if [[ -z $VKD3D_ROOT && $VERSION == 2027 && $DXVK == 1 && $DX12 == 1 ]] && (( ! ADD )); then
    source "$LIB/fetch_graphics.sh"
    say "Looking for DXVK and vkd3d-proton"
    VKD3D_ROOT="$(find_graphics)" || { VKD3D_ROOT=""; warn "DXVK/vkd3d-proton unavailable; SketchUp keeps the classic engine"; }
fi
if [ -n "$VKD3D_ROOT" ]; then
    [ "$DXVK" = 1 ] || die "--vkd3d requires DXVK"
    VKD3D_ROOT="$(realpath -- "$VKD3D_ROOT")"
    SU_DXVK_DIR="$VKD3D_ROOT/dxvk"
    for dll in "$SU_DXVK_DIR"/x86_64-windows/{d3d9,d3d10core,d3d11,dxgi}.dll \
               "$VKD3D_ROOT"/vkd3d-proton/x86_64-windows/{d3d12,d3d12core}.dll; do
        [ -f "$dll" ] || die "missing Proton library: $dll"
    done
fi
for c in wine wineserver python3 cabextract flock; do
    command -v "$c" >/dev/null || die "missing dependency: $c"
done
wine_version="$(wine --version)"
if [[ $wine_version =~ ^wine-([0-9]+) ]] && (( BASH_REMATCH[1] < 9 )); then
    warn "Wine 9 or newer is recommended (found $wine_version)"
fi
if (( ADD )); then
    [[ ! -L $STATE && ! -L $STATE/versions && $(cat "$STATE/owner") == "$PREFIX" &&
       $(cat "$STATE/version") == 2027 && -f "$PREFIX/drive_c/Program Files/SketchUp/SketchUp 2027/SketchUp/SketchUp.exe" ]] ||
        die "Expected a managed 2027 prefix"
    lock_prefix
    [[ $DXVK == 1 ]] || die "Side-by-side versions require DX12"
    for dll in d3d12 d3d12core dxgi d3d11; do
        [[ -f "$PREFIX/drive_c/Program Files/SketchUp/SketchUp 2027/SketchUp/$dll.dll" ]] ||
            die "Install the 2027 DX12 profile with --vkd3d first"
    done
    [[ ! -e "$PREFIX/$APPDIR_UNIX" && ! -e "$STATE/versions/$VERSION" ]] || die "Version already present"
    [[ ! -e "$PREFIX/drive_c/sketchup-linux-msi.log" ]] || die "Move the previous MSI log first"
    timeout 2 wineserver -w || die "Close Wine before adding a version"
    mapfile -t locations < "$STATE/locations"
    BIN_DIR=${locations[0]}
    APPS_DIR=${locations[1]}
    MIME_DIR=${locations[2]}
    CEF_PATCH=0
    STATE="$STATE/versions/$VERSION"
    export FONTCONFIG_FILE="${FONTCONFIG_FILE:-$PREFIX/.sketchup-linux/fonts.conf}"
    if [[ ! -r $FONTCONFIG_FILE ]]; then unset FONTCONFIG_FILE; fi
else
    [[ ! -e $PREFIX && ! -L $PREFIX ]] || die "prefix already exists; choose a new directory: $PREFIX"
fi
BIN_DIR="$(realpath -m -- "$BIN_DIR")"
APPS_DIR="$(realpath -m -- "$APPS_DIR")"
MIME_DIR="$(realpath -m -- "$MIME_DIR")"
for dir in "$BIN_DIR" "$APPS_DIR" "$MIME_DIR"; do
    [[ $dir != *$'\n'* && $dir != *$'\r'* ]] || die "invalid integration directory: $dir"
done
integration_paths
if (( ADD )); then unset 'integration_targets[4]'; fi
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
    'Setup.xml' '.msi' '.mst' 'SketchUp\' 'VC_redist.x64.exe' 'App-Logo.png' >/dev/null
MSI="$BUILD/suite/SketchUp/SketchUp $VERSION.msi"
if (( ADD )) && [[ $VERSION == 2024 ]]; then
    MSI=$(find "$BUILD/suite" -name "SketchUp 2024.msi" -print -quit)
fi
VCREDIST="$(find "$BUILD/suite" -type f -name 'VC_redist.x64.exe' -print -quit)"
[[ -f "$MSI" && ( $ADD == 1 || -n "$VCREDIST" ) ]] || die "this does not look like a SketchUp $VERSION installer (set SU_VERSION=YYYY if the file was renamed)"

# ---------------------------------------------------------------- 2. Wine prefix
if (( ADD )); then
    mkdir -p "$STATE"
    printf '%s\n' "$VERSION" > "$STATE/version"
else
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
fi

# ---------------------------------------------------------------- 3. uncompressed MSI image
say "Preparing the MSI (this takes a minute)"
mkdir -p "$BUILD/cab" "$BUILD/idt/in" "$BUILD/image"
cp --reflink=auto "$MSI" "$BUILD/image/SketchUp $VERSION.msi"
if [[ $VERSION != 2024 ]]; then
IMG_MSI="$(winpath "$BUILD/image/SketchUp $VERSION.msi")"
(cd "$BUILD/cab" && w msidb -d "$IMG_MSI" -x Data1.cab) || die "could not read Data1.cab from the MSI"
(cd "$BUILD/cab" && w msidb -d "$IMG_MSI" -x Data11.cab) || die "could not read Data11.cab from the MSI"
(cd "$BUILD/cab" && cabextract -q -d "$BUILD/files" Data1.cab) || die "cabextract failed"
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in")" -e Media File Directory Component
python3 -I "$LIB/admin_image.py" "$BUILD/idt/in" "$BUILD/files" "$BUILD/image" >/dev/null
w msidb -d "$IMG_MSI" -f "$(winpath "$BUILD/idt/in/out")" -i File.idt Media.idt
fi
if [ -n "$lcid" ]; then
    if [ -f "${MSI%/*}/$lcid.mst" ]; then
        cp -- "${MSI%/*}/$lcid.mst" "$BUILD/image/"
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
sketchup_exe=SketchUp/SketchUp.exe
if [[ -f "$PREFIX/$APPDIR_UNIX/SketchUp.exe" ]]; then sketchup_exe=SketchUp.exe; fi
[ -f "$PREFIX/$APPDIR_UNIX/$sketchup_exe" ] && [ -f "$PREFIX/$APPDIR_UNIX/LayOut/LayOut.exe" ] ||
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
if (( ADD )); then
    source "$LIB/add-version.sh"
    exit 0
fi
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
if [ -n "$VKD3D_ROOT" ]; then
    [ "$dxvk_ok" = 1 ] || die "vkd3d-proton requires DXVK's DXGI"
    for dll in d3d12 d3d12core; do
        dest="$PREFIX/$APPDIR_UNIX/SketchUp/$dll.dll"
        [[ ! -e $dest && ! -L $dest ]] || die "refusing to replace $dest"
        cp -- "$VKD3D_ROOT/vkd3d-proton/x86_64-windows/$dll.dll" "$dest"
    done
    if [ "$VERSION" = 2027 ]; then
        for dll in dxgi d3d11; do
            dest="$PREFIX/$APPDIR_UNIX/SketchUp/$dll.dll"
            [[ ! -e $dest && ! -L $dest ]] || die "refusing to replace $dest"
            cp -- "$SU_DXVK_DIR/x86_64-windows/$dll.dll" "$dest"
        done
    fi
    touch "$STATE/vkd3d"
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
    # Grayscale smoothing keeps small GDI text legible on composited displays.
    printf '\r\n[HKEY_CURRENT_USER\\Control Panel\\Desktop]\r\n'
    printf '"FontSmoothing"="2"\r\n"FontSmoothingType"=dword:00000001\r\n'
    # Wine draws its own captions when the compositor does not provide them.
    printf '\r\n[HKEY_CURRENT_USER\\Control Panel\\Colors]\r\n'
    printf '"ActiveTitle"="38 45 56"\r\n"GradientActiveTitle"="38 45 56"\r\n"TitleText"="255 255 255"\r\n'
    printf '"InactiveTitle"="65 73 86"\r\n"GradientInactiveTitle"="65 73 86"\r\n"InactiveTitleText"="234 237 241"\r\n'
    # Prefer GLX over Wine's X11 EGL backend: fixes NVIDIA/hybrid rendering and blank CEF dialogs.
    printf '\r\n[HKEY_CURRENT_USER\\Software\\Wine\\X11 Driver]\r\n'
    printf '"UseEGL"="N"\r\n'
    # Delegate title bars to the compositor, including on Hyprland.
    printf '"Decorated"="Y"\r\n'
    # Ruby's win32/resolv.rb (loaded by net/http) opens this key; Wine does not create it,
    # so any extension that requires net/http fails to load without it.
    printf '\r\n[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Services\\Tcpip\\Parameters\\Interfaces]\r\n'
} > "$BUILD/tuning.reg"
w regedit /S "$(winpath "$BUILD/tuning.reg")"; wineserver -w

# SketchUp 2027 loads its bundled URI before RubyGems records it as active.
# Avoid repeated load-path scans without modifying SketchUp or other plugins.
if [ "$VERSION" = 2027 ] && [ "${SU_ACTIVATE_URI:-1}" != 0 ]; then
    roaming="$PREFIX/drive_c/users/$(id -un)/AppData/Roaming"
    plugins="$roaming/SketchUp/SketchUp $VERSION/SketchUp/Plugins"
    if [[ -d $roaming && $(realpath -m -- "$plugins") == "$PREFIX"/drive_c/users/* ]]; then
        mkdir -p -- "$plugins"
        if [[ ! -e $plugins/sketchup_linux_uri.rb && ! -L $plugins/sketchup_linux_uri.rb ]]; then
            cp -- "$LIB/sketchup_linux_uri.rb" "$plugins/"
        fi
    else
        warn "No local Wine roaming profile found; skipping the Ruby URI startup helper"
    fi
fi

if [ "$VERSION" = 2027 ]; then
    say "Installing the SketchUp 2027 profile"
    profile_args=(--fresh)
    if [ "$DARK_MODE" = 0 ]; then profile_args+=(--no-dark-mode); fi
    USER="$(id -un)" python3 -I "$LIB/profile2027.py" "$PREFIX" "$STATE/profile-backup" "${profile_args[@]}"
    cp -- "$LIB/sketchup2027-env.sh" "$STATE/"
fi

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

source "$LIB/make-launchers.sh"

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
source "$LIB/make-desktop.sh"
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
