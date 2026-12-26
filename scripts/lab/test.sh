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
if [ "__RUN__" != 51899627694 ]; then
 test -z "$(pidof vlmcsd || true)"
 test ! -x /usr/bin/vlmcsd
 opkg list-installed luci-app-argon-config | grep -Fx 'luci-app-argon-config - 3.2.3-r20261222'
fi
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

qemu-img create -f qcow2 -F raw -b "$PWD/old-a.raw" a-old.qcow2 468M
qemu-img create -f qcow2 -F raw -b "$PWD/old-b.raw" b-old.qcow2 1060M
start old
guest a <<'END'
test "$(cat /sys/block/sda/size)" = 958464 || exit 1
set -e
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-a
uci set network.lan.ipaddr=10.61.10.1
uci add_list network.@device[0].ports=eth2
uci add_list network.@device[0].ports=eth3
uci set network.wan.proto=pppoe
uci set network.wan.username=fixture
uci set network.wan.password=fixture
uci set network.wan.ipv6=0
uci set network.wan.peerdns=0
uci set network.wan.dns=198.51.100.1
uci commit network
END
guest b <<'END'
test "$(cat /sys/block/sda/size)" = 2170880 || exit 1
set -e
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
uci set network.lan.ipaddr=10.62.20.1
uci -q delete network.lan.device
uci -q delete network.@device[0]
uci set network.lan.type=bridge
uci set network.lan.ifname='bond-bond0 eth0'
uci set network.bond0=interface
uci set network.bond0.proto=bonding
uci set network.bond0.bonding_policy=802.3ad
uci add_list network.bond0.slaves=eth2
uci add_list network.bond0.slaves=eth3
uci set network.bond0.lacp_rate=slow
uci set network.bond0.link_monitoring=mii
uci set network.bond0.miimon=100
uci set network.bond0.ipaddr=10.62.20.9
uci set network.bond0.netmask=255.255.255.0
uci -q delete network.wan.device
uci set network.wan.ifname=eth1
uci set network.wan.proto=static
uci set network.wan.ipaddr=198.51.100.2
uci set network.wan.netmask=255.255.255.0
uci set network.wan.gateway=198.51.100.1
uci set network.wan.dns=198.51.100.1
uci commit network
END
both <<'END'
set -eu
uci set luci.main.mediaurlbase=/luci-static/design
uci commit luci
sync
END
cycle poweroff
cp vars.fd old.fd
sha256sum {a,b}-old.qcow2 old.fd >golden.sha256
for n in a b; do
  qemu-img create -f qcow2 -F qcow2 -b "$PWD/$n-old.qcow2" "$n-up.qcow2"
done
qemu-img resize a-up.qcow2 2G
start up upgrade
geometry
guest a <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-a
test ! -d /sys/firmware/efi
test "$(cat /sys/block/sda/size)" = 4194304
test "$(cat /sys/block/vda/ro)" = 1
test "$(uci get luci.main.mediaurlbase)" = /luci-static/design
test "$(uci get network.wan.proto)" = pppoe
test "$(uci get network.lan.ipaddr)" = 10.61.10.1
tar -C / -czf /tmp/fixture.tgz etc/config/network
test "$(tar -tzf /tmp/fixture.tgz)" = etc/config/network
head -c __SIZE__ /dev/vda >/tmp/upgrade.img.gz
echo '__SHA__  /tmp/upgrade.img.gz' | sha256sum -c -
sysupgrade -T /tmp/upgrade.img.gz
echo test-ok
END
guest b <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
test -d /sys/firmware/efi
test "$(cat /sys/block/sda/size)" = 2170880
test "$(cat /sys/block/vda/ro)" = 1
test "$(uci get luci.main.mediaurlbase)" = /luci-static/design
test "$(uci get network.wan.proto)" = static
test "$(uci get network.lan.ipaddr)" = 10.62.20.1
__MIGRATE__
cp "$work/test.tgz" /tmp/fixture.tgz
test "$(tar -tzf /tmp/fixture.tgz)" = etc/config/network
head -c __SIZE__ /dev/vda >/tmp/upgrade.img.gz
echo '__SHA__  /tmp/upgrade.img.gz' | sha256sum -c -
sysupgrade -T /tmp/upgrade.img.gz
echo test-ok
END
guest a <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-a
test ! -d /sys/firmware/efi
test "$(cat /sys/block/sda/size)" = 4194304
test "$(tar -tzf /tmp/fixture.tgz)" = etc/config/network
echo '__SHA__  /tmp/upgrade.img.gz' | sha256sum -c -
sysupgrade -T /tmp/upgrade.img.gz
(sync; sleep 2; sysupgrade -f /tmp/fixture.tgz /tmp/upgrade.img.gz) </dev/null >/dev/ttyS0 2>&1 &
echo upgrade-start
END
guest b <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
test -d /sys/firmware/efi
test "$(cat /sys/block/sda/size)" = 2170880
test "$(tar -tzf /tmp/fixture.tgz)" = etc/config/network
echo '__SHA__  /tmp/upgrade.img.gz' | sha256sum -c -
sysupgrade -T /tmp/upgrade.img.gz
(sync; sleep 2; sysupgrade -f /tmp/fixture.tgz /tmp/upgrade.img.gz) </dev/null >/dev/ttyS0 2>&1 &
echo upgrade-start
END
sleep 85
for n in a b; do
  grep -a 'upgrade:' "$n.boot" | tail -7
  grep -ai 'Upgrade completed' "$n.boot" >/dev/null
done
geometry
safety
guest b <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
cat /proc/net/bonding/bond-bond0 | grep -E 'mode|MII Status|Slave Interface|Number of ports|Aggregator ID|LACP rate'
ip -4 addr show dev br-lan | grep inet
ls -1 /sys/class/net/br-lan/brif
lsmod | grep bonding
uci get network.lag.policy
uci get network.lag.monitor_interval
uci get network.lag.lacp_rate
grep -F 'Number of ports: 2' /proc/net/bonding/bond-bond0
END
cp /tmp/fixture.pass /www/bootstrap
provision
both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in
 IsolatedLab-a) addr=10.61.10.100; mac=02:cc:5b:00:00:00 ;;
 IsolatedLab-b) addr=10.62.20.100; mac=02:cc:5b:00:00:06 ;;
 *) exit 1 ;;
esac
uci set dhcp.client=host
uci set dhcp.client.mac="$mac"
uci set dhcp.client.ip="$addr"
uci commit dhcp
/etc/init.d/dnsmasq restart >/tmp/lease-start 2>&1
echo dhcp-reserved
END
renew() {
ip -n a -4 addr flush dev eth0
ip -n b -4 addr flush dev lag
ip -n spare link set eth4 down
/client a eth0 10.61.10.1
/client b lag 10.62.20.1
ip -n a -4 addr show eth0 | grep 10.61.10.100/
ip -n b -4 addr show lag | grep 10.62.20.100/
ip route show | grep 10.6
}
sleep 3
renew
login b

both <<'END'
set -eu
fp=
for key in /etc/opkg/keys/*; do
 if [ "$(sha256sum "$key" | cut -d' ' -f1)" = __KEYSHA__ ]; then
    fp=$(usign -F -p "$key")
 fi
done
test -n "$fp"
set -eu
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
END

# A netifd reload can restart dnsmasq asynchronously. Measure convergence
# before starting the steady-state tests. Never retry a failed traffic sample.
ready() {
  local start=$SECONDS ns gw consecutive=0 misses=0
  while (( SECONDS - start < 45 )); do
    for ns in a b; do
      gw=10.61.10.1
      [[ $ns == a ]] || gw=10.62.20.1
      if ! ip netns exec "$ns" timeout 4 busybox nslookup "ready-$RANDOM.lab.example" "$gw" 2>/dev/null | grep -F 'Address: 198.18.1.1' >/dev/null; then
        echo "$ns DNS unavailable +$((SECONDS - start))s"
        consecutive=-1
        misses=$((misses + 1))
        break
      fi
    done
    if (( consecutive >= 6 )); then
      echo "DNS stable +$((SECONDS - start))s, misses=$misses"
      return 0
    fi
    sleep 2
    consecutive=$((consecutive + 1))
  done
  both <<'END'
pidof dnsmasq
netstat -nlup | grep ':53 '
ip -color=never -4 route
END
  return 1
}
both <"$fixtures/forward.sh"
ready
both <<'END'
set -eu
sha256sum /tmp/resolv.conf.d/resolv.conf.auto >/etc/lab.dns
ip -color=never -4 route show default >/etc/lab.default
test -s /etc/lab.default
END
test -z "$(ip route show default)"
for ns in a b; do ip netns exec "$ns" iperf3 -s -D; done
ip netns exec b ping -c3 -q -w3 10.62.20.9 | tail -2
date
echo "LAN clients via simulated WAN"
bash check.sh
umask 077
for vm in a b; do headscale preauthkeys create --user 1 --expiration 10m -o json 2>/dev/null | jq -Mer '.key' >"/www/enroll-$vm"; test -s "/www/enroll-$vm"; done
both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1;; esac
test -z "$(ip route show default | grep -E 'tailscale|wg' || true)"
wget -q -O /tmp/offline.crt http://198.51.100.1/lab.crt
cat /tmp/offline.crt >> /etc/ssl/certs/ca-certificates.crt
test -x /usr/sbin/tailscale
uci set tailscale.settings.enabled=1
uci commit tailscale
/etc/init.d/tailscale enable
/etc/init.d/tailscale start >/tmp/ts-start 2>&1
sleep 2
pidof tailscaled
/usr/sbin/tailscale version | head -1
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in
  IsolatedLab-a) site=a; local_ip=10.61.10.100 ;;
  IsolatedLab-b) site=b; local_ip=10.62.20.100 ;;
  *) exit 1 ;;
esac
umask 077
wget -q -O /tmp/lab.enroll http://198.51.100.1/enroll-$site
/usr/sbin/tailscale up --login-server=https://198.51.100.1 --hostname="secure-$site" --auth-key=file:/tmp/lab.enroll --accept-dns=false --accept-routes --advertise-routes="$local_ip/32" --snat-subnet-routes=false --netfilter-mode=off --advertise-exit-node=false --exit-node= --timeout=20s > /tmp/tsup.log 2>&1 || { grep -Eo 'unknown flag|invalid|failed|timeout|context deadline exceeded|internal error|unsupported|refused|error|invalid key|unexpected' /tmp/tsup.log | head -4; exit 1; }
rm /tmp/lab.enroll
/usr/sbin/tailscale status --json | jsonfilter -e @.BackendState
/usr/sbin/tailscale ip -4
ip -4 route show default
sha256sum /tmp/resolv.conf.d/resolv.conf.auto
END
unlink /www/enroll-a
unlink /www/enroll-b
set -e
test "$(hostname)" = IsolatedLab-peer
headscale nodes approve-routes -i 1 -r 10.61.10.100/32 >/tmp/approved-a 2>&1
headscale nodes approve-routes -i 2 -r 10.62.20.100/32 >/tmp/approved-b 2>&1
sleep 2
headscale nodes list-routes 2>/dev/null | sed -r 's/\x1B\[[0-9;]*[mK]//g'
routes() {
  { echo "expected=$1 stage=$2"; cat <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in
 IsolatedLab-a) me=10.61.10.100; other=10.62.20.100;;
 IsolatedLab-b) me=10.62.20.100; other=10.61.10.100;;
 *) exit 1 ;;
esac
ip -color=never -4 route get "$other" from "$me" iif br-lan
ip -color=never -4 route get "${other%.*}.101" from "$me" iif br-lan
ip -color=never -4 route show default
ip -color=never -4 route show table 52 | grep -E 'default|10\.6[12]' || true
test -z "$(ip -4 route show table 52 | grep '^default' || true)"
sha256sum /tmp/resolv.conf.d/resolv.conf.auto
route=$(ip -color=never -4 route get "$other" from "$me" iif br-lan)
otherroute=$(ip -color=never -4 route get "${other%.*}.101" from "$me" iif br-lan)
case "$otherroute" in *tailscale0*) exit 1;; esac
case "$route" in *tailscale0*) actual=tunnel;; *) actual=wan;; esac
test "$expected" = "$actual"
test "$(sha256sum /tmp/resolv.conf.d/resolv.conf.auto)" = "$(cat /etc/lab.dns)"
test "$(ip -color=never -4 route show default)" = "$(cat /etc/lab.default)"
tailscale status |grep 'secure-' |head -2
nft list chain inet fw4 forward_tslab | grep Lab
nft list chain inet fw4 forward_lan | grep Lab
nft list chain inet fw4 forward_wan | grep Lab
count() {
 nft list chain inet fw4 "forward_$1" |
  awk -v label="$2" 'index($0,label) {for(i=1;i<=NF;i++) if($i=="packets") print $(i+1)}'
}
ts=$(count tslab LabReceive)
wan=$(count wan LabFallback)
test -n "$ts" && test -n "$wan" || exit 1
if [ "$stage" = before ]; then
 echo "$ts $wan" >/tmp/before
else
 read -r old_ts old_wan </tmp/before
 if [ "$expected" = tunnel ]; then
   test "$ts" -gt "$old_ts"
   test "$wan" = "$old_wan"
 else
   test "$ts" = "$old_ts"
   test "$wan" -gt "$old_wan"
 fi
 echo "confirmed $expected ts=$old_ts->$ts wan=$old_wan->$wan"
fi
END
  } | both
}
direct() {
  guest a <<'END'
set -e
tailscale ping --c=8 --timeout=2s 100.64.0.2 >/tmp/probe
tail -3 /tmp/probe
grep -F 'via 198.51.100.2:' /tmp/probe >/dev/null
END
}
check_path() {
  echo "$1"
  routes "$2" before
  bash check.sh
  routes "$2" after
}
direct
check_path "direct" tunnel
both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in
 IsolatedLab-a) engine=sing-box; dns=sing-box;;
 IsolatedLab-b) engine=Xray; dns=xray;;
 *) exit 1;;
esac
uci batch <<CONFIG
set passwall.lab=nodes
set passwall.lab.remarks=Lab
set passwall.lab.type=$engine
set passwall.lab.protocol=socks
set passwall.lab.address=198.51.100.1
set passwall.lab.port=1080
set passwall.@global[0].enabled=1
set passwall.@global[0].node=lab
set passwall.@global[0].dns_mode=$dns
set passwall.@global[0].remote_dns=192.0.2.55
set passwall.@global[0].dns_shunt=dnsmasq
set passwall.@global[0].use_default_dns=remote
set passwall.@global[0].tcp_proxy_mode=proxy
set passwall.@global[0].udp_proxy_mode=disable
set passwall.@global[0].chn_list=0
set passwall.@global[0].use_gfw_list=0
set passwall.@global[0].use_block_list=0
set passwall.@global[0].use_proxy_list=0
set passwall.@global[0].use_direct_list=1
set passwall.@global[0].client_proxy=1
set passwall.@global[0].localhost_proxy=1
set passwall.@global_delay[0].start_delay=0
set passwall.@global_forwarding[0].prefer_nft=1
set passwall.@global_forwarding[0].tcp_proxy_way=tproxy
commit passwall
CONFIG
/etc/init.d/passwall enable
/etc/init.d/passwall restart >/tmp/pass-start 2>&1
sleep 5
pidof "$dns"
nft list tables | head
ip rule | grep -E 'lookup (100|52)' || true
END
guest a <<'END'
set -e
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1;; esac
uci set smartdns.@smartdns[0].enabled=1
uci set smartdns.@smartdns[0].auto_set_dnsmasq=0
uci set smartdns.@smartdns[0].seconddns_enabled=0
uci set smartdns.@smartdns[0].bind_device=0
uci set smartdns.@smartdns[0].port=1053
while uci -q delete smartdns.@server[0]; do :; done
uci set smartdns.lab=server
uci set smartdns.lab.name=lab
uci set smartdns.lab.enabled=1
uci set smartdns.lab.type=udp
uci set smartdns.lab.ip=198.51.100.1
uci set smartdns.lab.port=53
uci commit smartdns
/etc/init.d/smartdns restart >/tmp/smart.log 2>&1
sleep 3
pidof smartdns
netstat -nul | grep 1053
nslookup smart.lab.example 127.0.0.1:1053 | grep 198.18.1.1
ip rule | grep -E 'lookup (52|999)'
sha256sum /tmp/resolv.conf.d/resolv.conf.auto
END
apps() {
  local ns gw host query from
  from=$(wc -l </tmp/proxy.log)
  for ns in a b; do
    if [[ $ns == a ]]; then gw=10.61.10.1; host=203.0.113.2
    else gw=10.62.20.1; host=198.51.100.2; fi
    query=unique-$ns-$RANDOM.lab.example
    ip netns exec "$ns" busybox nslookup "$query" "$gw" | grep -F 'Address: 198.18.1.1'
    ip netns exec "$ns" curl -fsS --max-time 6 http://198.18.1.1/ | grep -Fx TEST-HTTP-OK
    grep -F "$query" /tmp/dns.log
    grep -F "$host:" /tmp/proxy.log | tail -5
    # A proxy connection can be reused. Check a fresh DNS query at the peer too.
    grep -F "$query from 192.0.2.55" /tmp/dns.log >/dev/null
    grep -F "$host:" /tmp/proxy.log | grep -F 'connected to 192.0.2.55:53' >/dev/null
    tail -n "+$((from + 1))" /tmp/proxy.log | grep -F "$host:" | grep -F 'connected to 198.18.1.1:80' >/dev/null
  done
}
ready
apps
both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1 ;; esac
mkdir -p /tmp/labshare
echo "lan-only-$(cat /sys/class/dmi/id/product_name)" >/tmp/labshare/probe.txt
chmod 755 /tmp/labshare
chmod 644 /tmp/labshare/probe.txt
uci set samba4.@samba[0].interface=lan
uci set samba4.lab=sambashare
uci set samba4.lab.name=lab
uci set samba4.lab.path=/tmp/labshare
uci set samba4.lab.guest_ok=yes
uci set samba4.lab.read_only=yes
uci commit samba4
/etc/init.d/samba4 restart >/tmp/smbstart 2>&1
sleep 3
pidof smbd
netstat -tlpn | grep -F ':445 ' | head -4
END
for n in a b; do
 gw=10.61.10.1; test "$n" = a || gw=10.62.20.1
 ip netns exec "$n" smbclient "//$gw/lab" -m SMB3 -U guest -N -I "$gw" -c 'get probe.txt /tmp/probe' >/tmp/smbtest 2>&1 || { tail -5 /tmp/smbtest; exit 1; }
 grep -Fx "lan-only-IsolatedLab-$n" /tmp/probe
done
guest b <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
uci set upnpd.config.enabled=1
uci set upnpd.config.secure_mode=1
uci set upnpd.config.external_iface=wan
uci set upnpd.config.ext_allow_private_ipv4=1
uci commit upnpd
/etc/init.d/miniupnpd enable
/etc/init.d/miniupnpd restart
sleep 2
logread -e miniupnpd | tail -5
END
ip netns exec b upnpc -u http://10.62.20.1:5000/rootDesc.xml -a 10.62.20.100 5201 15201 TCP 600 | tail -6
iperf3 -c 198.51.100.2 -p 15201 --connect-timeout 2500 -t 1 -b 8M 2>&1 | grep -E 'receiver'
both <<'END'
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in IsolatedLab-a|IsolatedLab-b) ;; *) exit 1;; esac
fw4 check >/tmp/fwr 2>&1 || { tail -6 /tmp/fwr; exit 1; }
/etc/init.d/firewall reload >/tmp/fwreload 2>&1
sleep 4
nft list chain inet fw4 forward | awk '/jump forward_tslab/ {ts=NR} /jump upnp/ {up=NR} /jump handle_reject/ {reject=NR} END {exit !(ts && ts<up && up<reject)}'
nft list chain inet fw4 forward |grep -E 'jump (forward_(lan|tslab|wan)|upnp|handle_reject)'
ip -color=never rule |grep -E '(999|52|100)' || true
END
iperf3 -c 198.51.100.2 -p 15201 --connect-timeout 2500 -t 1 -b 8M 2>&1 | grep -E 'receiver'
ip netns exec b upnpc -u http://10.62.20.1:5000/rootDesc.xml -d 15201 TCP | tail -4
if iperf3 -c 198.51.100.2 -p 15201 --connect-timeout 2000 -t 1 >/dev/null 2>&1; then exit 1; fi
echo 'mapping-removed'
check_path "fw4 reload, Passwall, direct" tunnel
guest a <<'END'
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-a
nft add table inet lab_derp
nft 'add chain inet lab_derp out { type filter hook output priority -10; policy accept; }'
nft 'add chain inet lab_derp in { type filter hook input priority -10; policy accept; }'
nft add rule inet lab_derp out udp dport 41641 counter drop
nft add rule inet lab_derp in udp dport 41641 counter drop
sleep 8
/usr/sbin/tailscale ping --until-direct=false --c=3 --timeout=2s 100.64.0.2 | tail -3
nft list table inet lab_derp | grep 'counter'
END
check_path "DERP" tunnel
guest a <<'END'
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-a && nft delete table inet lab_derp
/usr/sbin/tailscale ping --c=4 --timeout=2s 100.64.0.2 | tail -4
END
direct
cycle reboot
geometry
renew
login b
both <<'END'
set -eu
fp=
for key in /etc/opkg/keys/*; do
 if [ "$(sha256sum "$key" | cut -d' ' -f1)" = __KEYSHA__ ]; then
    fp=$(usign -F -p "$key")
 fi
done
test -n "$fp"
set -eu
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

uname -r
uci get luci.main.mediaurlbase
ip -color=never -4 route show default
pidof tailscaled
tailscale status --json | jsonfilter -e @.BackendState
uci get tailscale.settings.enabled
pidof sing-box || pidof xray
nft list chain inet fw4 forward | grep -E 'jump (forward_tslab|upnp|handle_reject)'
ip -color=never rule |grep -E '(999|5270)'
sha256sum /tmp/resolv.conf.d/resolv.conf.auto
test -z "$(pidof zerotier-one || true)"
df -m /overlay|tail -1
if [ "__RUN__" != 51899627694 ]; then
 opkg status kmod-dummy | grep -F "kernel (= $kern)"
 lsmod | grep '^dummy '
 iperf3 --version | head -1
 opkg list-installed libiperf3 | grep '^libiperf3 - '
fi
END
apps
direct
check_path "reboot" tunnel
set -e
test "$(hostname)" = IsolatedLab-peer
headscale nodes approve-routes -i 1 --routes="" >/tmp/withdraw-a 2>&1
headscale nodes approve-routes -i 2 --routes="" >/tmp/withdraw-b 2>&1
sleep 3
headscale nodes list-routes 2>/dev/null | sed -r 's/\x1B\[[0-9;]*[mK]//g'
check_path "withdrawal" wan
cycle poweroff
qemu-img convert -O raw b-up.qcow2 readback.raw
stat -c '%n %s' readback.raw
gzip -1nc readback.raw | python3 -I "$repo/scripts/x86/check_gpt.py"
echo "GPT primary + backup LBA 2170879 + EOF verified"
sha256sum -c golden.sha256
test -z "$(ip route show default)"

cp old.fd vars.fd
for n in a b; do
  qemu-img create -f qcow2 -F qcow2 -b "$PWD/$n-old.qcow2" "$n-recovery.qcow2"
done
start recovery
both <<'END'
set -eu
. /etc/openwrt_release
case "$(cat /sys/class/dmi/id/product_name)" in
 IsolatedLab-a)
    test ! -d /sys/firmware/efi
    test "$(cat /sys/block/sda/size)" = 958464
    test "$DISTRIB_RELEASE" = 24.10.0
    test "$(uci get network.wan.proto)" = pppoe ;;
 IsolatedLab-b)
    test -d /sys/firmware/efi
    test "$(cat /sys/block/sda/size)" = 2170880
    test "$DISTRIB_RELEASE" = 23.05.5
    test "$(uci get network.lan.ifname)" = "bond-bond0 eth0" ;;
 *) exit 1 ;;
esac
test "$(uci get luci.main.mediaurlbase)" = /luci-static/design
echo "restored old system $DISTRIB_RELEASE"
END
cycle poweroff
sha256sum -c golden.sha256
test -z "$(ip route show default)"
