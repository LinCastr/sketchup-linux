#!/usr/bin/env bash
# Install all four releases into a new managed prefix, newest runtime first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[[ $# -ge 2 ]] || { echo "Usage: $0 NEW_PREFIX INSTALLER_DIRECTORY [2027 setup options]" >&2; exit 2; }
prefix=$(realpath -m "$1")
dir=$(realpath "$2")
shift 2
[[ ! -e $prefix && ! -L $prefix ]] || { echo "Choose an unused prefix" >&2; exit 1; }
for arg in "$@"; do
    case $arg in --prefix|--add-version|--uninstall) echo "Unexpected option $arg" >&2; exit 2;; esac
done
if [[ " $* " != *" --vkd3d "* ]]; then
    roots=(/usr/share/steam/compatibilitytools.d/*/files/lib/wine/vkd3d-proton/x86_64-windows/d3d12.dll)
    [[ ${#roots[@]} == 1 && -f ${roots[0]} ]] || { echo "Specify --vkd3d DIR for all versions" >&2; exit 2; }
    set -- "$@" --vkd3d "${roots[0]%/vkd3d-proton/*}"
fi
unset SU_VERSION
(cd "$dir" && sha256sum --check --strict "$here/lib/installers.sha256")
while read -r digest name; do
    year=${name:9:4}
    if [[ $year == 2027 ]]; then
        bash "$here/install.sh" --prefix "$prefix" "$@" "$dir/$name"
    else
        bash "$here/install.sh" --add-version --lang none --prefix "$prefix" "$dir/$name"
    fi
done < "$here/lib/installers.sha256"

