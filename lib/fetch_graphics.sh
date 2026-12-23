# Sourced by install.sh: find or download DXVK + vkd3d-proton in Proton's directory layout.
DXVK_VER=3.2.1
DXVK_SHA256=18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c
VKD3D_VER=3.2
VKD3D_SHA256=48c7bec7ce0846d045d97998a66a9d1a34bc7643ef6dae75a3cb81e810d08d9b

has_graphics() {  # has_graphics ROOT
    local dll
    for dll in dxvk/x86_64-windows/{d3d9,d3d10core,d3d11,dxgi} vkd3d-proton/x86_64-windows/{d3d12,d3d12core}; do
        [ -f "$1/$dll.dll" ] || return 1
    done
}

fetch_release() {  # fetch_release URL SHA256 OUTPUT
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --output "$3" -- "$1" &&
        printf '%s  %s\n' "$2" "$3" | sha256sum -c --quiet -
}

# Prints a directory holding dxvk/ and vkd3d-proton/.
find_graphics() {
    local d out="$CACHE_DIR/graphics-$DXVK_VER-$VKD3D_VER" tmp
    for d in /usr/share/steam/compatibilitytools.d/*/files/lib{,64}/wine \
             "$HOME"/.steam/root/compatibilitytools.d/*/files/lib{,64}/wine \
             "$HOME"/.local/share/Steam/compatibilitytools.d/*/files/lib{,64}/wine \
             "$out"; do
        if has_graphics "$d"; then printf '%s\n' "$d"; return 0; fi
    done
    command -v curl >/dev/null && command -v zstd >/dev/null || return 1
    mkdir -p -- "$CACHE_DIR" && tmp="$(mktemp -d -- "$CACHE_DIR/graphics.XXXXXXXX")" || return 1
    if fetch_release "https://github.com/doitsujin/dxvk/releases/download/v$DXVK_VER/dxvk-$DXVK_VER.tar.gz" \
           "$DXVK_SHA256" "$tmp/dxvk.tar.gz" &&
       fetch_release "https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v$VKD3D_VER/vkd3d-proton-$VKD3D_VER.tar.zst" \
           "$VKD3D_SHA256" "$tmp/vkd3d.tar.zst" &&
       mkdir -p "$tmp/out/dxvk" "$tmp/out/vkd3d-proton" "$tmp/x" &&
       tar -C "$tmp/x" -xzf "$tmp/dxvk.tar.gz" &&
       zstd -dqc "$tmp/vkd3d.tar.zst" | tar -C "$tmp/x" -xf - &&
       mv "$tmp/x/dxvk-$DXVK_VER/x64" "$tmp/out/dxvk/x86_64-windows" &&
       mv "$tmp/x/dxvk-$DXVK_VER/x32" "$tmp/out/dxvk/i386-windows" &&
       mv "$tmp/x/vkd3d-proton-$VKD3D_VER/x64" "$tmp/out/vkd3d-proton/x86_64-windows" &&
       has_graphics "$tmp/out" && rm -rf -- "$out" && mv -- "$tmp/out" "$out"; then
        rm -rf -- "$tmp"
        printf '%s\n' "$out"
    else
        rm -rf -- "$tmp"
        return 1
    fi
}
