# Sourced by SketchUp only. Keep Qt away from the condensed Open Sans faces.
export QSG_RHI_BACKEND="${QSG_RHI_BACKEND:-opengl}"
if [[ -z ${FONTCONFIG_FILE+x} ]]; then
    if [[ -r $WINEPREFIX/.sketchup-linux/fonts.conf ]]; then
        export FONTCONFIG_FILE="$WINEPREFIX/.sketchup-linux/fonts.conf"
    fi
fi

# Automation can inherit LC_ALL=C.UTF-8 even on a Brazilian desktop.
# Select the installed 2027 language only for that case, before winepath starts Wine.
if [[ ${exe:-} == */SketchUp\ 2027/SketchUp/SketchUp.exe &&
      -d ${exe%/*}/Resources/pt-br && ${LANG:-} == pt_BR* &&
      ${LC_ALL:-} =~ ^(C|POSIX)(\..*)?$ && ${SU_KEEP_LOCALE:-0} != 1 ]] &&
   [[ $(LC_ALL=pt_BR.UTF-8 locale charmap 2>/dev/null) == UTF-8 ]]; then
    export LC_ALL=pt_BR.UTF-8
fi
