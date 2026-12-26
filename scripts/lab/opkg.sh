#!/bin/sh
set -eu
fp=
for key in /etc/opkg/keys/*; do
 if [ "$(sha256sum "$key" | cut -d' ' -f1)" = __KEYSHA__ ]; then
    fp=$(usign -F -p "$key")
 fi
done
test -n "$fp"
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1;; esac
test -z "$(grep -E '^[[:blank:]]*src' /etc/opkg/distfeeds.conf || true)"
test "$(grep -hE '^[[:blank:]]*src' /etc/opkg/*.conf /etc/opkg.conf)" = "src/gz istore_compat https://istore.istoreos.com/repo/all/compat"
grep -x 'option check_signature' /etc/opkg.conf
test "$(usign -F -p /etc/opkg/keys/$fp)" = "$fp"
echo "empty distfeeds, istore_compat only, signing key $fp"
kern=$(opkg status kernel | sed -n 's/^Version: //p')
echo "$kern"
test -n "$kern"
for k in kmod-bonding kmod-wireguard kmod-tun kmod-mlx5-core kmod-ixgbe; do
 opkg status "$k" | grep -F "kernel (= $kern)" >/dev/null && echo "$k exact match" || exit 1
done
if [ "__RUN__" != 51899627694 ] && [ "$stage" = reboot ]; then
 opkg status kmod-dummy | grep -F "kernel (= $kern)"
 modprobe dummy
 lsmod | grep '^dummy '
 iperf3 --version | head -1
 opkg list-installed libiperf3 | grep '^libiperf3 - '
fi
[ "$stage" = upgrade ] || exit 0

base=http://198.51.100.1/ci/packages
cd "$(mktemp -d)"
mkdir wrongkeys
for k in /etc/opkg/keys/*; do
 if [ "$k" != /etc/opkg/keys/$fp ]; then cp "$k" wrongkeys/; break; fi
done
test -n "$(ls wrongkeys)"
cp /etc/opkg.conf fixture.conf
echo "src/gz fixture $base" >>fixture.conf
mount -o bind /dev/null /etc/opkg/compatfeeds.conf
trap 'umount /etc/opkg/compatfeeds.conf' EXIT
test -z "$(grep -h '^src' /etc/opkg/*.conf || true)"
mount -o bind "$PWD/wrongkeys" /etc/opkg/keys
trap 'umount /etc/opkg/keys; umount /etc/opkg/compatfeeds.conf' EXIT
test ! -e /etc/opkg/keys/$fp
opkg -f "$PWD/fixture.conf" update >bad.log 2>&1 || true
grep 'Signature check failed' bad.log
test ! -s /var/opkg-lists/fixture
umount /etc/opkg/keys
trap 'umount /etc/opkg/compatfeeds.conf' EXIT
opkg -f "$PWD/fixture.conf" update >good.log 2>&1 || { tail -8 good.log; exit 1; }
grep 'Signature check passed' good.log
gzip -dc /var/opkg-lists/fixture >Packages
echo '__INDEX__  Packages' | sha256sum -c -
grep -c '^Package:' Packages
opkg list-installed |wc -l

# The earlier control build has no uninstalled kmod. The current candidate must.
if [ "__RUN__" != 51899627694 ]; then
 for pkg in iperf3 libiperf3 kmod-dummy; do
   test -z "$(opkg list-installed "$pkg")"
   grep -Fx "Package: $pkg" Packages
 done
 opkg -f "$PWD/fixture.conf" install iperf3 kmod-dummy >install.log 2>&1 || { tail -12 install.log; exit 1; }
 for pkg in iperf3 libiperf3 kmod-dummy; do
   grep -F "Downloading $base/${pkg}_" install.log
   opkg list-installed "$pkg" | grep "^$pkg - "
 done
 opkg status kmod-dummy | grep -F "kernel (= $kern)"
 modprobe dummy
 lsmod | grep '^dummy '
 iperf3 --version | head -1
fi
