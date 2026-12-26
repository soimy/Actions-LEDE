#!/bin/bash
# Host-only OpenWrt tools pinned to the same commits as the LEDE recipes.
set -euo pipefail
umask 077
cd /tmp/isolated
prefix=$PWD/tools
while read -r tool rev; do
  git init -q "$tool"
  git -C "$tool" fetch -q --depth=1 "https://github.com/openwrt/$tool.git" "$rev"
  git -C "$tool" checkout -q --detach FETCH_HEAD
  test "$(git -C "$tool" rev-parse HEAD)" = "$rev"
  options=()
  case $tool in
    libubox) options=(-DBUILD_LUA=OFF -DBUILD_EXAMPLES=OFF) ;;
    ucert) options=(-DUCERT_HOST_BUILD=ON -DUCERT_FULL=ON) ;;
  esac
  cmake -S "$tool" -B "$tool/build" -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_PREFIX_PATH="$prefix" "${options[@]}" >/dev/null
  cmake --build "$tool/build" -j2 >/dev/null
  cmake --install "$tool/build" >/dev/null
done <<'PINS'
libubox e7608b69283d919d031d13cc8e21692503f5dbea
fwtool 04cd252e4e9394ffacd51f56f1f124abc534f715
usign c4c72b1b07945ee192361dc751291a7c98d6adcd
ucert 57270b247c91f003db6e3ba1a71d6d1fa5710fef
PINS
export PATH="$prefix/bin:$PATH" LD_LIBRARY_PATH="$prefix/lib"
mkdir keys
fp=$(usign -F -p key-build.pub)
cp key-build.pub "keys/$fp"
echo "firmware key $fp"
usign -V -m packages/Packages -p key-build.pub
for n in a b; do
  fwtool -q -s "$n.ucert" "$n.gz"
  fwtool -q -T -s /dev/null "$n.gz" | ucert -V -m - -c "$n.ucert" -P keys
  echo "$n firmware signature valid"
done
