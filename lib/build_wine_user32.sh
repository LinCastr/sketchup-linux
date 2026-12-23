#!/usr/bin/env bash
# Build or refresh a private Wine overlay tree containing a patched x86_64 user32.dll
# (WindowFromDC fix for Chromium/CEF ANGLE under Wine, avoiding WGL_NV_DX_interop2)
# and, on vanilla Wine, a patched ntdll.so that caches mountmgr volume replies
# (WINE_MOUNTMGR_CACHE=1; file stats were ~220 us each, see wine/ntdll-mountmgr-cache.patch).
#
# Usage:
#   lib/build_wine_user32.sh TARGET_DIR [--from-dll PATH] [--cache-dir DIR]
#
# The overlay symlinks everything from the system Wine installation except:
#   - bin/wine
#   - lib/wine/x86_64-unix/{ntdll.so,wine,wine-preloader}
#   - lib/wine/x86_64-windows/user32.dll  (patched build for the exact Wine version)
#   - lib/wine/x86_64-windows/kernelbase.dll (optional SketchUp CEF software fallback)
#   - lib/wine/x86_64-unix/ntdll.so       (patched build; system copy on Staging/forks)
#
# Run this script again against "$PREFIX/.sketchup-linux/wine" after upgrading Wine.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH_FILE="$HERE/../wine/user32-windowfromdc.patch"
NTDLL_PATCH="$HERE/../wine/ntdll-mountmgr-cache.patch"
CEF_PATCH="$HERE/../wine/kernelbase-sketchup-cef.patch"
STAT_PATCH="$HERE/../wine/kernelbase-file-stat.patch"

TARGET=""
FROM_DLL=""
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/sketchup-linux"

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --from-dll) [[ ${2:-} && $2 != -* ]] || die "--from-dll needs a path"; FROM_DLL="$2"; shift ;;
        --cache-dir) [[ ${2:-} && $2 != -* ]] || die "--cache-dir needs a path"; CACHE_DIR="$2"; shift ;;
        -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) [ -z "$TARGET" ] || die "pass only one target directory"; TARGET="$1" ;;
    esac
    shift
done

[ -n "$TARGET" ] || die "usage: $0 TARGET_DIR [--from-dll PATH] [--cache-dir DIR]"
[ -f "$PATCH_FILE" ] || die "patch not found: $PATCH_FILE"

SYS_WINE="$(command -v wine || true)"
[ -n "$SYS_WINE" ] || die "wine not found in PATH"
SYS_WINE="$(realpath -- "$SYS_WINE")"
SYS_BIN="$(dirname -- "$SYS_WINE")"
SYS_PREFIX="$(dirname -- "$SYS_BIN")"

# Locate system Wine lib directory (/usr/lib/wine or /usr/lib64/wine).
SYS_WINE_LIB=""
for candidate in "$SYS_PREFIX/lib/wine" "$SYS_PREFIX/lib64/wine" /usr/lib/wine /usr/lib64/wine; do
    if [ -d "$candidate/x86_64-windows" ] && [ -d "$candidate/x86_64-unix" ]; then
        SYS_WINE_LIB="$candidate"
        break
    fi
done
[ -n "$SYS_WINE_LIB" ] || die "could not locate Wine x86_64-windows/x86_64-unix directories"
[ -f "$SYS_WINE_LIB/x86_64-unix/ntdll.so" ] || die "missing $SYS_WINE_LIB/x86_64-unix/ntdll.so"

WINE_VER_STR="$("$SYS_WINE" --version)"
# Extract upstream numeric version (e.g. "wine-11.23" or "wine-11.23 (Staging)" -> "11.23").
if [[ $WINE_VER_STR =~ ^wine-([0-9]+\.[0-9]+(\.[0-9]+)?) ]]; then
    WINE_NUM="${BASH_REMATCH[1]}"
    WINE_MAJOR="${WINE_NUM%%.*}"
else
    die "could not parse Wine version from: $WINE_VER_STR"
fi

CACHED_DLL="$CACHE_DIR/wine-$WINE_NUM/user32.dll"
CACHED_NTDLL="$CACHE_DIR/wine-$WINE_NUM/ntdll.so"
CACHED_KERNELBASE="$CACHE_DIR/wine-$WINE_NUM/kernelbase.dll"
# A rebuilt ntdll.so must match the rest of the installed Wine, so only plain upstream releases.
NTDLL_OK=0
[ "$WINE_VER_STR" = "wine-$WINE_NUM" ] && [ -f "$NTDLL_PATCH" ] && command -v gcc >/dev/null && NTDLL_OK=1

# This fast path depends on Wine's FileStatInformation implementation.
STAT_OK=0
[ "$WINE_VER_STR" = wine-11.23 ] && [ -f "$STAT_PATCH" ] && STAT_OK=1

kernelbase_current() {
    [ -f "$CACHED_KERNELBASE" ] && cmp -s "$CEF_PATCH" "$CACHED_KERNELBASE.patch" &&
        { [ "$STAT_OK" = 0 ] || cmp -s "$STAT_PATCH" "$CACHED_KERNELBASE.stat.patch"; }
}

build_user32() {
    local out_dll="$1"
    for tool in curl tar patch make x86_64-w64-mingw32-gcc bison flex; do
        command -v "$tool" >/dev/null || die "missing build dependency for CEF user32 patch: $tool"
    done

    local work
    work="$(mktemp -d)"
    trap 'rm -rf -- "$work"' RETURN

    local minor="${WINE_NUM#*.}"
    minor="${minor%%.*}"
    local series="${WINE_MAJOR}.x"
    [ "$minor" = "0" ] && series="${WINE_MAJOR}.0"

    local tarball="$work/wine-$WINE_NUM.tar.xz"
    local url1="https://dl.winehq.org/wine/source/${series}/wine-${WINE_NUM}.tar.xz"
    local url2="https://gitlab.winehq.org/wine/wine/-/archive/wine-${WINE_NUM}/wine-wine-${WINE_NUM}.tar.bz2"

    say "Fetching Wine $WINE_NUM source to build patched user32.dll"
    if curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 300 \
        --retry 2 -o "$tarball" "$url1"; then
        tar -xf "$tarball" -C "$work"
    else
        tarball="$work/wine-$WINE_NUM.tar.bz2"
        curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 300 \
            --retry 2 -o "$tarball" "$url2" || die "could not download Wine $WINE_NUM source"
        tar -xf "$tarball" -C "$work"
    fi

    local src_dir
    src_dir="$(find "$work" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -d "$src_dir/dlls/user32" ] || die "unexpected Wine source layout"

    say "Applying user32 WindowFromDC patch"
    patch -d "$src_dir" -p1 --forward < "$PATCH_FILE" >/dev/null ||
        die "user32-windowfromdc.patch failed to apply cleanly to Wine $WINE_NUM"
    local ntdll_patched=0 cef_patched=0
    if [ "$WINE_VER_STR" = "wine-$WINE_NUM" ] && [ -f "$CEF_PATCH" ]; then
        if patch -d "$src_dir" -p1 --forward < "$CEF_PATCH" >/dev/null; then
            cef_patched=1
            if [ "$STAT_OK" = 1 ]; then
                patch -d "$src_dir" -p1 --forward < "$STAT_PATCH" >/dev/null ||
                    die "kernelbase-file-stat.patch failed to apply to Wine $WINE_NUM"
            fi
        else
            warn "CEF software fallback patch unavailable for Wine $WINE_NUM"
        fi
    fi
    if [ "$NTDLL_OK" = 1 ]; then
        if patch -d "$src_dir" -p1 --forward < "$NTDLL_PATCH" >/dev/null; then
            ntdll_patched=1
        else
            warn "ntdll-mountmgr-cache.patch did not apply to Wine $WINE_NUM; keeping system ntdll.so"
        fi
    fi

    local bdir="$work/build"
    mkdir -p "$bdir"
    local jobs
    jobs="$(nproc 2>/dev/null || echo 4)"

    say "Configuring minimal Wine build for x86_64 user32.dll"
    (
        cd "$bdir"
        "$src_dir/configure" --enable-win64 --with-mingw --without-x --without-freetype --without-wayland \
            --without-vulkan --without-opengl --without-alsa --without-pulse --without-dbus \
            --without-gstreamer --without-ffmpeg --without-cups --without-sane --without-gphoto \
            --without-pcsclite --without-krb5 --without-gssapi --without-netapi --without-pcap \
            --without-usb --without-udev --without-sdl --without-v4l2 --without-osmesa \
            --without-fontconfig --without-gettext --without-gnutls \
            >/dev/null 2>&1 ||
        "$src_dir/configure" --enable-win64 --with-mingw --without-x --without-freetype --without-wayland \
            >/dev/null 2>&1
        say "Building tools and x86_64-windows/user32.dll (using $jobs jobs)"
        make -j"$jobs" dlls/user32/x86_64-windows/user32.dll >/dev/null 2>&1 || {
            # Fallback: build winebuild/wrc/widl/makedep dependencies explicitly first.
            make -j"$jobs" tools/makedep tools/winebuild/winebuild tools/wrc/wrc tools/widl/widl >/dev/null 2>&1
            make -j"$jobs" dlls/user32/x86_64-windows/user32.dll >/dev/null
        }
    )

    local built="$bdir/dlls/user32/x86_64-windows/user32.dll"
    [ -f "$built" ] || die "build did not produce $built"
    mkdir -p "$(dirname -- "$out_dll")"
    cp -f -- "$built" "$out_dll"

    if [ "$cef_patched" = 1 ]; then
        say "Building kernelbase.dll for the SketchUp web helper"
        if make -C "$bdir" -j"$jobs" dlls/kernelbase/x86_64-windows/kernelbase.dll >/dev/null 2>&1; then
            cp -- "$bdir/dlls/kernelbase/x86_64-windows/kernelbase.dll" "$CACHED_KERNELBASE"
            cp -- "$CEF_PATCH" "$CACHED_KERNELBASE.patch"
            if [ "$STAT_OK" = 1 ]; then
                cp -- "$STAT_PATCH" "$CACHED_KERNELBASE.stat.patch"
            else
                rm -f -- "$CACHED_KERNELBASE.stat.patch"
            fi
        else
            warn "could not build kernelbase.dll; keeping system Wine's CEF behavior"
        fi
    fi

    if [ "$ntdll_patched" = 1 ]; then
        say "Building x86_64-unix/ntdll.so with the mountmgr cache"
        if make -C "$bdir" -j"$jobs" dlls/ntdll/ntdll.so >/dev/null 2>&1 &&
            strip -o "$CACHED_NTDLL" "$bdir/dlls/ntdll/ntdll.so" 2>/dev/null; then
            cp -- "$NTDLL_PATCH" "$CACHED_NTDLL.patch"
        else
            rm -f -- "$CACHED_NTDLL"
            warn "could not build patched ntdll.so; keeping system ntdll.so"
        fi
    fi
}

DLL_SRC=""
if [ -n "$FROM_DLL" ]; then
    [ -f "$FROM_DLL" ] || die "DLL not found: $FROM_DLL"
    DLL_SRC="$FROM_DLL"
elif [ -f "$CACHED_DLL" ] && { [ "$NTDLL_OK" = 0 ] ||
     { [ -f "$CACHED_NTDLL" ] && cmp -s "$NTDLL_PATCH" "$CACHED_NTDLL.patch"; }; } &&
     { [ "$WINE_VER_STR" != "wine-$WINE_NUM" ] || [ ! -f "$CEF_PATCH" ] ||
       kernelbase_current; }; then
    say "Using cached patched user32.dll for $WINE_VER_STR"
    DLL_SRC="$CACHED_DLL"
else
    build_user32 "$CACHED_DLL"
    DLL_SRC="$CACHED_DLL"
fi

say "Assembling private Wine overlay in $TARGET ($WINE_VER_STR)"
rm -rf -- "$TARGET"
mkdir -p "$TARGET/bin" "$TARGET/lib/wine/x86_64-unix" "$TARGET/lib/wine/x86_64-windows" "$TARGET/share"

# Real copy of bin/wine so /proc/self/exe resolves inside TARGET.
cp -f -- "$SYS_WINE" "$TARGET/bin/wine"
for tool in wineserver wineboot winepath winecfg wineconsole winedbg; do
    [ -e "$SYS_BIN/$tool" ] && ln -sT -- "$SYS_BIN/$tool" "$TARGET/bin/$tool"
done

# Symlink all x86_64-unix files, then replace ntdll.so, wine, wine-preloader with real copies.
for entry in "$SYS_WINE_LIB/x86_64-unix"/*; do
    [ -e "$entry" ] || continue
    ln -sT -- "$entry" "$TARGET/lib/wine/x86_64-unix/$(basename -- "$entry")"
done
for real_bin in ntdll.so wine wine-preloader; do
    if [ -f "$SYS_WINE_LIB/x86_64-unix/$real_bin" ]; then
        rm -f -- "$TARGET/lib/wine/x86_64-unix/$real_bin"
        cp -f -- "$SYS_WINE_LIB/x86_64-unix/$real_bin" "$TARGET/lib/wine/x86_64-unix/$real_bin"
    fi
done

# Symlink all x86_64-windows files, then install patched user32.dll.
for entry in "$SYS_WINE_LIB/x86_64-windows"/*; do
    [ -e "$entry" ] || continue
    ln -sT -- "$entry" "$TARGET/lib/wine/x86_64-windows/$(basename -- "$entry")"
done
rm -f -- "$TARGET/lib/wine/x86_64-windows/user32.dll"
cp -f -- "$DLL_SRC" "$TARGET/lib/wine/x86_64-windows/user32.dll"
if [ -z "$FROM_DLL" ] && [ "$WINE_VER_STR" = "wine-$WINE_NUM" ] &&
   kernelbase_current; then
    cp --remove-destination -- "$CACHED_KERNELBASE" "$TARGET/lib/wine/x86_64-windows/kernelbase.dll"
    cp -- "$CEF_PATCH" "$TARGET/kernelbase-sketchup-cef.patch"
fi

# Patched ntdll.so only if it exports exactly what the system one does.
if [ "$NTDLL_OK" = 1 ] && [ -f "$CACHED_NTDLL" ] && cmp -s "$NTDLL_PATCH" "$CACHED_NTDLL.patch"; then
    syms() { nm -D --defined-only "$1" 2>/dev/null | awk '{print $NF}' | sort; }
    if command -v nm >/dev/null && [ "$(syms "$CACHED_NTDLL")" = "$(syms "$SYS_WINE_LIB/x86_64-unix/ntdll.so")" ]; then
        cp -f -- "$CACHED_NTDLL" "$TARGET/lib/wine/x86_64-unix/ntdll.so"
        cp -f -- "$NTDLL_PATCH" "$TARGET/ntdll-mountmgr-cache.patch"
        say "Installed patched ntdll.so (mountmgr cache)"
    else
        warn "patched ntdll.so exports differ from the system one; keeping system ntdll.so"
    fi
fi

[ -d "$SYS_WINE_LIB/i386-windows" ] && ln -sT -- "$SYS_WINE_LIB/i386-windows" "$TARGET/lib/wine/i386-windows"
[ -d "$SYS_PREFIX/share/wine" ] && ln -sT -- "$SYS_PREFIX/share/wine" "$TARGET/share/wine"
cp -f -- "$PATCH_FILE" "$TARGET/user32-windowfromdc.patch"
printf '%s\n' "$WINE_VER_STR" > "$TARGET/version"

# Quick sanity check: overlay wine must execute and report the same version.
OV_VER="$("$TARGET/bin/wine" --version)"
[ "$OV_VER" = "$WINE_VER_STR" ] || die "overlay wine version mismatch: $OV_VER != $WINE_VER_STR"
say "Private Wine overlay ready ($OV_VER)."
