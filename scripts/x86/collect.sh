#!/usr/bin/env bash
# Run after target/install. Only the allowlisted files go to GitHub.
set -euo pipefail
out=bin/targets/x86/64
make package/index
make buildinfo
make json_overview_image_info

for option in VIRTIO_NET VIRTIO_BLK SCSI_VIRTIO SATA_AHCI; do
    grep -x "CONFIG_$option=y" build_dir/target-*/linux-x86_64/linux-*/.config
done
for root in build_dir/target-*/root-x86; do
    for dir in "$root" "$root/etc" "$root/etc/config"; do
        [[ $(stat -c %a "$dir") == 755 ]] || { echo "Bad permissions: $dir" >&2; exit 1; }
    done
    [[ -f $root/etc/opkg/distfeeds.conf ]] && ! grep -qE '^[[:space:]]*src' "$root/etc/opkg/distfeeds.conf" || exit 1
    grep -qx 'option check_signature' "$root/etc/opkg.conf"
    cmp key-build.pub "$root/etc/opkg/keys/$(staging_dir/host/bin/usign -F -p key-build.pub)"
done
python3 "$(dirname "$0")/check_gpt.py" "$out"/*-squashfs-combined-efi.img.gz
for pkg in kmod-mlx5-core kmod-ixgbe kmod-bonding proto-bonding kmod-tun kmod-wireguard \
    wireguard-tools ppp-mod-pppoe firewall4 dnsmasq-full miniupnpd-nftables smartdns \
    luci-app-passwall xray-core hysteria zerotier tailscale sing-box uhttpd-mod-ubus dropbear; do
    grep -h "^$pkg - " "$out"/*.manifest || { echo "Missing $pkg" >&2; exit 1; }
done
grep -h '^tailscale - 1\.106\.6-' "$out"/*.manifest
grep -h '^sing-box - 1\.14\.11-' "$out"/*.manifest
staging_dir/host/bin/usign -V -m "$out/packages/Packages" -p key-build.pub
mkdir candidate
cp "$out"/*-squashfs-combined{,-efi}.img.gz "$out"/*.manifest "$out"/{config,feeds,version}.buildinfo \
    "$out"/profiles.json key-build.pub candidate/
git rev-parse HEAD > candidate/lede.revision
tar -C "$out" -cf candidate/packages.tar packages
cd candidate
sha256sum -b * > sha256sums
sha256sum -c sha256sums
