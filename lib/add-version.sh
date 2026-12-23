# Sourced by install.sh after the additional MSI has registered its own product.
# Leave the shared Wine registry, runtime, MIME associations and 2027 profile alone.
for program in sketchup layout; do
    relative="$sketchup_exe"
    if [[ $program == layout ]]; then relative=LayOut/LayOut.exe; fi
    launcher="$STATE/$program$VERSION"
    {
        printf '#!/usr/bin/env bash\nexport WINEPREFIX=%q\nexe=%q\n' "$PREFIX" "$PREFIX/$APPDIR_UNIX/$relative"
        cat <<'LAUNCH'
set -eu
state="$WINEPREFIX/.sketchup-linux"
for overlay in "$state/wine" "$WINEPREFIX/../wine"; do
    if [[ -x $overlay/bin/wine && $("$overlay/bin/wine" --version) == "$(wine --version)" ]]; then
        export PATH="$overlay/bin:$PATH" WINE_MOUNTMGR_CACHE=1 WINE_HIDE_DESKTOP_DC_WINDOW=1
        break
    fi
done
export WINEARCH=win64 WINEDEBUG="${WINEDEBUG:--all}"
export WINEDLLOVERRIDES="mscoree,mshtml=;winemenubuilder.exe=d"
source "$state/sketchup2027-env.sh"
if [[ $exe == */SketchUp.exe ]]; then
    export WINE_SKETCHUP_CEF_SOFTWARE="${SU_CEF_SOFTWARE:-1}"
fi
args=()
for arg in "$@"; do
    if [[ -e $arg ]]; then arg=$(winepath -w "$(realpath "$arg")"); fi
    args+=("$arg")
done
exec wine "$exe" "${args[@]}"
LAUNCH
    } > "$launcher"
    chmod +x "$launcher"
    if [[ $program == sketchup ]]; then
        USER="$(id -un)" python3 -I "$LIB/version_dx12.py" "$PREFIX" "$VERSION"
    fi
    ln -sT "$launcher" "$BIN_DIR/$program$VERSION"
    title=SketchUp
    if [[ $program == layout ]]; then title=LayOut; fi
    escaped=${BIN_DIR//\\/\\\\}
    escaped=${escaped//\"/\\\"}
    printf '[Desktop Entry]\nType=Application\nName=%s %s\nExec="%s/%s%s" %%F\nIcon=%s/icons/%s.png\nCategories=Graphics;\n' \
        "$title" "$VERSION" "${escaped//%/%%}" "$program" "$VERSION" "$PREFIX" "$program" > "$launcher.desktop"
    ln -sT "$launcher.desktop" "$APPS_DIR/$program$VERSION.desktop"
done
sha256sum "$EXE" | cut -d' ' -f1 > "$STATE/installer.sha256"
say "Installed SketchUp $VERSION alongside 2027: $BIN_DIR/sketchup$VERSION"
