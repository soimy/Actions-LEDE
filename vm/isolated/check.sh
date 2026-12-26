#!/bin/bash
# Inside the isolated Linux test peer. Each iperf3 server runs in a LAN namespace.
set -euo pipefail
test "$(cat /sys/class/dmi/id/product_name)" = IsolatedLab-peer
test -z "$(ip route show default)"
for ns in a b; do
    if [[ $ns == a ]]; then src=10.61.10.100; dst=10.62.20.100
    else src=10.62.20.100; dst=10.61.10.100; fi
    gw=${src%.*}.1
    client() { ip netns exec "$ns" "$@"; }
    client ip -4 route show default | grep -F "via $gw "
    client busybox nslookup lab.example "$gw" | grep -F 'Address: 198.18.1.1'
    client curl -fsS --max-time 5 http://198.18.1.1/ | grep -x TEST-HTTP-OK
    client curl -sSL --max-time 5 "http://$gw/cgi-bin/luci/" | grep 'name="luci_password"' >/dev/null
    client ssh-keyscan -T 5 -t ed25519 "$gw" 2>/dev/null | grep 'ssh-ed25519' >/dev/null
    client ping -c 10 -i .15 -W 2 -q "$dst" | tee /tmp/lab-rtt
    grep -q ' 0% packet loss' /tmp/lab-rtt
    client iperf3 -c "$dst" --connect-timeout 4000 -t 3 -J --get-server-output |
        jq -Mer --arg src "$src" --arg dst "$dst" '
            select(.start.connected[0].local_host == $src and .end.sum_received.bits_per_second > 0)
            | select(.server_output_text | contains("Accepted connection from " + $src + ","))
            | [$src, $dst, .end.sum_received.bits_per_second] | @tsv'
done
