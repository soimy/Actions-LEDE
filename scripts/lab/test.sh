#!/bin/bash
set -euo pipefail
umask 077
test "$(ip -o link show |cut -d: -f2)" = ' lo'
test -z "$(ip route show default)"
hostname IsolatedLab-peer
ip link set lo up
cd /tmp/isolated
test -c /dev/kvm
test -c /dev/ppp
ip netns add a
ip -n a link add lag type bond mode 802.3ad miimon 100 lacp_rate slow
ip tuntap add eth1 mode tap
ip -br a
./headscale version
python3 -c 'import os; assert hasattr(os, "setns")'
ls /usr/share/OVMF/*4M.fd
date
