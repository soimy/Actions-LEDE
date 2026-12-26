#!/bin/sh
# Run only on the disposable UEFI fixture. Leave live UCI and credentials alone.
set -eu
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-b
test "$(uci get network.lan.ipaddr)" = 10.62.20.1
test "$(uci get network.wan.ipaddr)" = 198.51.100.2
test "$(uci get network.lan.ifname)" = 'bond-bond0 eth0'
test "$(uci get network.wan.ifname)" = eth1
test "$(uci get network.bond0.proto)" = bonding
test "$(uci get network.bond0.slaves)" = 'eth2 eth3'
test "$(uci get network.bond0.bonding_policy)" = 802.3ad
test "$(uci get network.bond0.lacp_rate)" = slow
test "$(uci get network.bond0.miimon)" = 100
test "$(uci get network.bond0.ipaddr)" = 10.62.20.9
work=$(mktemp -d)
mkdir -p "$work/etc/config" "$work/delta"
cp /etc/config/network "$work"
u() { uci -c "$work" -P "$work/delta" "$@"; }
u batch <<'UCI'
delete network.lan.type
delete network.lan.ifname
delete network.lan.ipaddr
delete network.lan.netmask
add_list network.lan.ipaddr=10.62.20.1/24
add_list network.lan.ipaddr=10.62.20.9/24
set network.lan.device=br-lan
set network.bridge=device
set network.bridge.name=br-lan
set network.bridge.type=bridge
add_list network.bridge.ports=eth0
add_list network.bridge.ports=bond-bond0
delete network.wan.ifname
set network.wan.device=eth1
delete network.bond0
set network.lag=device
set network.lag.type=bonding
set network.lag.name=bond-bond0
set network.lag.policy=802.3ad
set network.lag.lacp_rate=slow
set network.lag.xmit_hash_policy=layer2
set network.lag.monitor_mode=mii
set network.lag.monitor_interval=100
add_list network.lag.ports=eth2
add_list network.lag.ports=eth3
UCI
# -P stages changes separately. Check the actual archived bytes without that path.
u export network | sed '1d' > "$work/etc/config/network"
tar -C "$work" -czf "$work/test.tgz" etc/config/network
test "$(tar -tzf "$work/test.tgz")" = etc/config/network
mkdir "$work/readback"
tar -xzOf "$work/test.tgz" etc/config/network > "$work/readback/network"
readback() { uci -c "$work/readback" get "network.$1"; }
test "$(readback lag.ports)" = 'eth2 eth3'
test "$(readback bridge.ports)" = 'eth0 bond-bond0'
test "$(readback lan.ipaddr)" = '10.62.20.1/24 10.62.20.9/24'
test "$(readback wan.device)" = eth1
test "$(uci get network.lan.ifname)" = 'bond-bond0 eth0'
echo "$work/test.tgz"
