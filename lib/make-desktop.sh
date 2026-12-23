# Shared desktop entry generator.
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
