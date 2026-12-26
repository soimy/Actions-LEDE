#!/bin/bash
# Runs only in a throwaway GitHub runner inside unshare --net --mount --uts --pid.
set -euo pipefail
umask 077
test "$(ip -o link show | cut -d: -f2)" = ' lo'
test -z "$(ip route show default)"
test -c /dev/kvm
test -c /dev/ppp
hostname IsolatedLab-peer
repo=$PWD
lab=$repo/scripts/lab
fixtures=$repo/vm/isolated
cd /tmp/isolated
export PATH=$PWD:$PATH
trap 'echo "failure at line $LINENO"; for f in a.boot b.boot; do if test -e "$f"; then grep -aE "(procd: - init|reboot:|Kernel panic|upgrade: |login failed)" "$f" | tail -8; fi; done' ERR
bash "$lab/peer.sh"
sed -e 's@Path("/sys/class/dmi/id/product_name").read_text().strip()@__import__("socket").gethostname()@' \
    -e 's@launch(args=@launch(executable_path="/usr/bin/google-chrome", args=@' "$fixtures/login.py" >login.py
sed 's@cat /sys/class/dmi/id/product_name@hostname@' "$fixtures/check.sh" >check.sh
cat >/ui <<'EOS'
#!/bin/bash
set -eu
test "$(hostname)" = IsolatedLab-peer
echo "browser LAN $1"
ip netns exec "$1" /tmp/browser/bin/python login.py "$2" "$3" 2>browser.log || {
  grep -E '^(AssertionError|playwright.*Error:|.* line [0-9]+, in )' browser.log | cut -c1-110
  exit 1
}
EOS
chmod +x /ui

start() {
  echo "booting $1"
  for n in a b; do
    python3 "$lab/vm.py" start "$n" "$n-$1.qcow2" ${2:+"$n.disk"}
  done
  sleep 40
}
guest() { echo "serial $1"; python3 "$lab/vm.py" "$1" 90; }
both() {
  local body
  body=$(cat)
  guest a <<<"$body"
  guest b <<<"$body"
}
cycle() {
  echo "$1"
  for n in a b; do
    guest "$n" <<EOF
set -eu
test "\$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-$n
sync
(sleep 1; $1) </dev/null >/dev/ttyS0 2>&1 &
EOF
  done
  if [[ $1 == reboot ]]; then
    sleep 55
  else
    for n in a b; do
      for _ in {1..40}; do
        grep -aq 'reboot: Power down' "$n.boot" && break
        sleep 1
      done
      grep -a 'reboot: Power down' "$n.boot" | tail -1
    done
    sleep 3
  fi
}
geometry() {
  both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a) test ! -d /sys/firmware/efi; n=4194304;; IsolatedLab-b) test -d /sys/firmware/efi; n=2170880;; *) exit 1;; esac
s=$(cat /sys/class/block/sda/queue/logical_block_size)
count=$(cat /sys/class/block/sda/size)
test "$s" = 512 && test "$count" = "$n" || exit 1
printf 'sectors=%s logical=%s bytes=%s\n' "$count" "$s" "$((count * 512))"
for p in sda1 sda2; do printf '%s offset=%s size=%s\n' "$p" "$(cat /sys/class/block/$p/start)" "$(cat /sys/class/block/$p/size)"; done
set -eu
cat /sys/class/dmi/id/product_name
uname -r
if test -d /sys/firmware/efi; then echo EFI; else echo BIOS; fi
cat /sys/block/sda/size
uci get network.lan.ipaddr
uci get network.wan.proto
uci -q get luci.main.mediaurlbase || true
ip -4 route
df -m /overlay
END
}
safety() {
  both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1 ;; esac
test "$(uname -r)" = 6.18.71
! pidof tailscaled >/dev/null || exit 1
! pidof zerotier-one >/dev/null || exit 1
test "$(uci get tailscale.settings.enabled)" = 0
test "$(grep -hE '^[[:blank:]]*src' /etc/opkg/*.conf)" = "src/gz istore_compat https://istore.istoreos.com/repo/all/compat"
grep ^option.*check_signature /etc/opkg.conf
test "$(uci get luci.main.mediaurlbase)" != /luci-static/design
test ! -e /www/luci-static/design
awk -F: '$1=="root" && $2=="!" {locked=1} END {exit !locked}' /etc/shadow
test -c /dev/net/tun
opkg list-installed | grep -E '^(tailscale|sing-box|luci-app-passwall|zerotier|kmod-bonding|uhttpd|kernel) -'
echo disabled-offline-locked
END
}
provision() {
  both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1;; esac
umask 077
server=198.51.100.1
if [ "$(uci get network.lan.ipaddr)" = 192.168.0.1 ]; then server=192.168.0.100:8081; fi
p=$(wget -qO- http://$server/bootstrap)
test ${#p} -eq 36
printf '%s\n%s\n' "$p" "$p" | passwd root >/tmp/pwlog 2>&1
wget -q -O /etc/dropbear/authorized_keys http://$server/labssh.pub
chmod 600 /etc/dropbear/authorized_keys
echo provisioned
END
  unlink /www/bootstrap
}
login() {
  test -z "$(ip route show default)"
  local ns gw
  for ns in a "$1"; do
    if [[ $1 == spare ]]; then gw=192.168.0.1
    elif [[ $ns == a ]]; then gw=10.61.10.1
    else gw=10.62.20.1; fi
    ip netns exec "$ns" ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
        -o UserKnownHostsFile="/tmp/kh-$1-$ns" -o LogLevel=ERROR -i /tmp/labssh root@"$gw" uname -r | grep -Fx 6.18.71
    /ui "$ns" "$gw" 6.18.71
  done
}

test -z "$(ip -4 route show default)"
ip -n a -4 addr flush dev eth0
ip -n spare -4 addr flush dev eth4
ip -n spare link set eth4 up
ip -n a addr add 192.168.0.100/24 dev eth0
ip -n spare addr add 192.168.0.100/24 dev eth4
ip -n b -4 addr flush dev lag
cp /tmp/fixture.pass /www/bootstrap
qemu-img create -f qcow2 -F raw -b "$PWD/a.raw" a-clean.qcow2 2G
qemu-img create -f qcow2 -F raw -b "$PWD/b.raw" b-clean.qcow2 1060M
start clean
geometry
safety
provision
login spare
cycle reboot
geometry
login spare
cycle poweroff
mv vars.fd clean.fd
ip -n a -4 addr flush dev eth0
ip -n spare -4 addr flush dev eth4
ip -n spare link set eth4 down
