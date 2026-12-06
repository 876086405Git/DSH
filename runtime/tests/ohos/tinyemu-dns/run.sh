#!/bin/sh
# Build the pinned slirp resolver with real SDK declarations and controlled network properties.
set -eu
archive=${1:?provide the locked TinyEMU archive}
headers=${2:?provide the SDK directory containing net_connection.h}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
native="$here/../../../ohos/linux/native"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
digest=$(sha256sum "$archive" | cut -d ' ' -f1)
test "$digest" = be8351f2121819b3172fcedce5cb1826fa12c87da1b7ed98f269d3e802a05555
mkdir -p "$work/include/network"
ln -s "$(cd "$headers" && pwd)" "$work/include/network/netmanager"
tar xzf "$archive" -C "$work"
source_dir="$work/tinyemu-2019-12-21"
for patch_file in "$native"/patches/*.patch; do
    patch -s -d "$source_dir" -p1 -i "$patch_file"
done
cc=${CC:-cc}
"$cc" -D_GNU_SOURCE -DCONFIG_SLIRP -DTEMU_EMBED -DDSH_OHOS_NETWORK -ffunction-sections -fdata-sections \
    -I "$work/include" -I "$native" -I "$source_dir" \
    "$source_dir/slirp/slirp.c" "$here/resolver-test.c" -Wl,--gc-sections -o "$work/resolver-test"
"$work/resolver-test"
