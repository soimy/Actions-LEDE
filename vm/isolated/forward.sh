#!/bin/sh
# Inside two isolated OpenWrt guests only. Both WAN paths stay synthetic.
set -eu
case "$(cat /sys/class/dmi/id/product_name)" in
  IsolatedLab-a) local_ip=10.61.10.100; remote=10.62.20; gw=203.0.113.1; peer=198.51.100.2 ;;
  IsolatedLab-b) local_ip=10.62.20.100; remote=10.61.10; gw=198.51.100.1; peer=203.0.113.2 ;;
  *) exit 1 ;;
esac
test "$(uci get firewall.@zone[1].name)" = wan
test "$(uci get network.lan.ipaddr | cut -d. -f1-3)" = "${local_ip%.*}"
uci set network.labfallback=route
uci set network.labfallback.interface=wan
uci set network.labfallback.target="$remote.0/24"
uci set network.labfallback.gateway="$gw"
uci commit network
/etc/init.d/network reload
uci set firewall.@defaults[0].fullcone=0
uci -q delete firewall.@zone[1].masq_dest || true
uci add_list firewall.@zone[1].masq_dest="!$remote.0/24"
uci set firewall.tslab=zone
uci set firewall.tslab.name=tslab
uci set firewall.tslab.input=REJECT
uci set firewall.tslab.output=ACCEPT
uci set firewall.tslab.forward=REJECT
uci set firewall.tslab.mtu_fix=1
uci set firewall.tslab.device=tailscale0
allow() {
 local rule="firewall.$1"
 uci set "$rule=rule"
 uci set "$rule.name=$1"
 uci set "$rule.family=ipv4"
 uci set "$rule.src=$2"
 uci set "$rule.dest=$3"
 uci set "$rule.src_ip=$4"
 uci set "$rule.dest_ip=$5"
 uci set "$rule.proto=all"
 uci set "$rule.target=ACCEPT"
}
allow LabFallback wan lan "$remote.100" "$local_ip"
allow LabReceive tslab lan "$remote.100" "$local_ip"
allow LabSend lan tslab "$local_ip" "$remote.100"
uci set firewall.LabDirect=rule
uci set firewall.LabDirect.src=wan
uci set firewall.LabDirect.src_ip="$peer"
uci set firewall.LabDirect.proto=udp
uci set firewall.LabDirect.dest_port=41641
uci set firewall.LabDirect.target=ACCEPT
uci commit firewall
fw4 check >/tmp/fwcheck 2>&1 || { tail /tmp/fwcheck; exit 1; }
/etc/init.d/firewall restart >/tmp/fwrestart 2>&1
nft list chain inet fw4 forward | grep -E 'jump (forward|upnp|handle_reject)'
ip -4 route get "$remote.100" from "$local_ip" iif br-lan
sha256sum /tmp/resolv.conf.d/resolv.conf.auto
