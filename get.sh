#!/usr/bin/env bash
# One-line installer for sketchup-linux:
#   curl -fsSL https://raw.githubusercontent.com/LinCastr/sketchup-linux/main/get.sh | bash
#   curl -fsSL .../get.sh | bash -s -- /path/to/SketchUp-2027-....exe [install.sh options]
# Installs missing packages (asks for sudo), downloads this repository and runs install.sh.
# Without a path it takes the newest SketchUp-*.exe in your Downloads folder.
# SU_SKIP_DEPS=1 leaves system packages alone.
set -euo pipefail

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

install_deps() {
    local c missing=() sudo=sudo
    for c in wine wineserver python3 cabextract flock curl zstd tar xz make patch bison flex gcc x86_64-w64-mingw32-gcc; do
        command -v "$c" >/dev/null || missing+=("$c")
    done
    [ "${#missing[@]}" != 0 ] || return 0
    say "Missing: ${missing[*]}"
    [ "$(id -u)" != 0 ] || sudo=""
    # sudo and the package managers prompt on the terminal, not on the curl pipe.
    if command -v pacman >/dev/null; then
        $sudo pacman -S --needed wine python cabextract util-linux curl zstd tar xz make patch bison flex gcc mingw-w64-gcc </dev/tty
    elif command -v apt-get >/dev/null; then
        $sudo apt-get install wine wine64 python3 cabextract util-linux curl zstd tar xz-utils make patch bison flex gcc gcc-mingw-w64-x86-64 </dev/tty
    elif command -v dnf >/dev/null; then
        $sudo dnf install wine python3 cabextract util-linux curl zstd tar xz make patch bison flex gcc mingw64-gcc </dev/tty
    elif command -v zypper >/dev/null; then
        $sudo zypper install wine python3 cabextract util-linux curl zstd tar xz make patch bison flex gcc mingw64-cross-gcc </dev/tty
    else
        die "unsupported package manager; install these yourself and run again: ${missing[*]}"
    fi
}

main() {
    local exe="" src dir tmp repo="${SU_REPO:-LinCastr/sketchup-linux}" ref="${SU_REF:-main}"
    if [[ ${1:-} == *.exe ]]; then exe="$1"; shift; fi
    if [[ " $* " != *" --uninstall "* && -z $exe ]]; then
        dir="$(command -v xdg-user-dir >/dev/null && xdg-user-dir DOWNLOAD || true)"
        exe="$(ls -t -- "${dir:-$HOME/Downloads}"/SketchUp-20*.exe "$HOME"/{Downloads,downloads}/SketchUp-20*.exe 2>/dev/null | head -n1 || true)"
        [ -n "$exe" ] || die "download the SketchUp installer from https://www.sketchup.com/download (Trimble login required) into ~/Downloads or ~/downloads, then run this again"
        say "Using $exe"
    fi
    [ "${SU_SKIP_DEPS:-0}" = 1 ] || install_deps

    src="${SU_SRC_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/sketchup-linux/src}"
    say "Downloading $repo ($ref)"
    mkdir -p -- "$(dirname -- "$src")"
    tmp="$(mktemp -d -- "$src.XXXXXXXX")"
    curl -fsSL --proto '=https' --proto-redir '=https' "https://github.com/$repo/archive/$ref.tar.gz" |
        tar -xzf - --strip-components=1 -C "$tmp" || { rm -rf -- "$tmp"; die "download failed"; }
    [ -f "$tmp/install.sh" ] || { rm -rf -- "$tmp"; die "unexpected archive"; }
    # Only replace a directory this script created.
    if [ -e "$src" ]; then
        [ -f "$src/.get-sh" ] || { rm -rf -- "$tmp"; die "$src exists and was not created by get.sh"; }
        rm -rf -- "$src"
    fi
    touch "$tmp/.get-sh"
    mv -- "$tmp" "$src"
    exec bash "$src/install.sh" ${exe:+"$exe"} "$@"
}
# Keep the call on the last line: a truncated download must not run half a script.
main "$@"
