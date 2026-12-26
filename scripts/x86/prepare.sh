#!/usr/bin/env bash
# Run from the dedicated LEDE tree, before the first build.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
"$repo/scripts/x86/checkout.sh"

# Prefer packages' stable sing-box and the maintained procd Tailscale package.
rm -rf feeds/smpackage/{sing-box,tailscale}
# The integrated theme ships its own config package under compat/.
rm -rf feeds/smpackage/luci-app-argon-config feeds/luci/applications/luci-app-argon-config
ts=feeds/packages/net/tailscale
sed -i -e 's/^PKG_VERSION:=1\.106\.5$/PKG_VERSION:=1.106.6/' \
    -e 's/^PKG_HASH:=.*/PKG_HASH:=cf9175a76c7167d0bd11d95b084cd896925ed04c48536df7031004345362e18d/' "$ts/Makefile"
grep -qx 'PKG_VERSION:=1\.106\.6' "$ts/Makefile"
# Explicit opt-in, even if the init script gets enabled during installation.
if ! grep -q 'settings.enabled' "$ts/files/tailscale.init"; then
    sed -i '/^start_service() {/a\  [ "$(uci -q get tailscale.settings.enabled)" = 1 ] || return 0' "$ts/files/tailscale.init"
    sed -i "/^config settings/a\\  option enabled '0'" "$ts/files/tailscale.conf"
fi

# packages.sh rebuilds the feeds index after removing conflicting recipes.
"$repo/scripts/packages.sh"
./scripts/feeds install -a
test package/feeds/smpackage/luci-app-argon-config -ef feeds/smpackage/luci-theme-argon/compat/luci-app-argon-config
mkdir -p files
cp -a "$repo/files/." files/
# A private checkout can otherwise make / inaccessible to the ubus user.
chmod 0755 files files/etc files/etc/config
bash -e "$repo/scripts/init-settings.sh"
# Preserve opkg verification and require initial password setup on the console.
sed -i '/check_signature/d; /\/etc\/shadow/d' package/lean/default-settings/files/zzz-default-settings
sed -i 's/^root::/root:!:/' package/base-files/files/etc/shadow
grep -q '^root:!:' package/base-files/files/etc/shadow
cp "$repo/configs/packages-x86.txt" .config

# ptgen needs the disk size to write the second GPT. Keep the GRUB stub.
sed -i 's/${GUID:+-g} /${GUID:+-g -d 1060m} /' scripts/gen_image_generic.sh
sed -i '/gen_image_generic.sh/s/,GUID=/,KERNELPARTTYPE=ef GUID=/' target/linux/x86/image/Makefile
# grub-efi.cfg uses "search -l kernel" to locate the FAT partition.
sed -i 's/part_gpt reboot serial test efi_gop/part_gpt reboot search search_label serial test efi_gop/' package/boot/grub2/Makefile
grep -Fq 'GUID:+-g -d 1060m' scripts/gen_image_generic.sh
grep -Fq 'KERNELPARTTYPE=ef GUID=' target/linux/x86/image/Makefile
grep -Fq 'search search_label serial test efi_gop' package/boot/grub2/Makefile

# Ubuntu 24.04 host binutils and fakeroot must agree on the LFS flags.
if ! grep -q '^HOST_CFLAGS:=-O2 -U_FORTIFY_SOURCE' rules.mk; then
    sed -i 's/^HOST_CFLAGS:=-O2/HOST_CFLAGS:=-O2 -U_FORTIFY_SOURCE -U_FILE_OFFSET_BITS/' rules.mk
fi
if ! grep -q '^define Host/Prepare' tools/fakeroot/Makefile; then
    sed -i '/^include $(INCLUDE_DIR)\/host-build.mk$/r /dev/stdin' tools/fakeroot/Makefile <<'MAKE'
define Host/Prepare
	$(call Host/Prepare/Default)
	sed -i 's/^libfakeroot_time64_la_CPPFLAGS = -D_FILE_OFFSET_BITS=64 -D_TIME_BITS=64/libfakeroot_time64_la_CPPFLAGS =/' $(HOST_BUILD_DIR)/Makefile.am $(HOST_BUILD_DIR)/Makefile.in
endef
MAKE
fi
grep '^HOST_CFLAGS:=-O2 -U_FORTIFY_SOURCE' rules.mk
grep '^define Host/Prepare' tools/fakeroot/Makefile
make defconfig
for setting in 'BINUTILS_VERSION="2.43.1"' 'VERSION_REPO=""' GRUB_IMAGES=y GRUB_EFI_IMAGES=y \
    TARGET_KERNEL_PARTSIZE=64 TARGET_ROOTFS_PARTSIZE=896 TARGET_ROOTFS_SQUASHFS=y \
    SIGNED_PACKAGES=y SIGNATURE_CHECK=y JSON_OVERVIEW_IMAGE_INFO=y PACKAGE_opkg=y \
    PACKAGE_iperf3=m PACKAGE_libiperf3=m PACKAGE_kmod-dummy=m \
    PACKAGE_luci-app-passwall_Nftables_Transparent_Proxy=y; do
    grep -Fx "CONFIG_$setting" .config || { echo "Missing $setting" >&2; exit 1; }
done
if grep -E '^CONFIG_(USE_APK|PER_FEED_REPO|PACKAGE_luci-theme-design|PACKAGE_(luci-app-)?vlmcsd|PACKAGE_luci-app-passwall_Iptables_Transparent_Proxy)=y' .config; then
    exit 1
fi
