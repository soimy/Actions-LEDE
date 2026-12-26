#!/bin/bash
set -euo pipefail
test "$(hostname)" = IsolatedLab-peer
test -z "$(ip route show default)"
test "$(ip -o link show |cut -d: -f2)" = ' lo'
mount -t tmpfs tmpfs /run
mount -t sysfs sysfs /sys
ip link set lo up
echo 1 >/proc/sys/net/ipv4/ip_forward
for i in {0..7}; do
  ip tuntap add eth"$i" mode tap
  ip link set eth"$i" address "02:cc:5b:00:00:0$i"
done
mkdir /www /etc/headscale /var/lib/headscale /run/headscale /www/ci
ln -s "$PWD/packages" /www/ci/packages
echo TEST-HTTP-OK >/www/index.html
openssl rand -hex 18 >/tmp/fixture.pass
ssh-keygen -q -t ed25519 -f /tmp/labssh -N ''
cp /tmp/labssh.pub /www/
printf 'noauth\nlocal\nmtu 1492\nmru 1492\nms-dns 198.51.100.1\n' >/etc/ppp/lab
touch options
mount --bind options /etc/ppp/options
sed -E -e 's@http://127.0.0.1:8080@http://198.51.100.1:8080@g' -e 's/^listen_addr:.*/listen_addr: 0.0.0.0:8080/' -e '/^derp:/,/^disable_check_updates:/ {s/enabled: false/enabled: true/;s/^  urls:.*/  urls: []/;/controlplane.tailscale.com/d;s/auto_update_enabled: true/auto_update_enabled: false/; /ipv6: 2001:/d;}' -e 's/^disable_check_updates: false/disable_check_updates: true/' -e 's/magic_dns: true/magic_dns: false/;s/override_local_dns: true/override_local_dns: false/;s/^    global:$/    global: []/;/^      - (1\.|2606:)/d' example.yaml >/etc/headscale/config.yaml
ip addr add 198.51.100.1/24 dev eth5
ip addr add 198.18.1.1/32 dev lo
ip addr add 192.0.2.55/32 dev lo
for x in eth1 eth5; do ip link set "$x" up; done
for ns in a b spare; do ip netns add $ns; ip -n $ns link set lo up; done
ip link set eth0 netns a
ip link set eth4 netns spare
ip link set eth6 netns b
ip link set eth7 netns b
ip -n b link add lag type bond mode 802.3ad miimon 100 lacp_rate slow
for n in eth6 eth7; do ip -n b link set "$n" master lag; ip -n b link set "$n" up; done
ip -n b link set lag address 02:cc:5b:00:00:06
ip -n b link set lag up
ip -n a link set eth0 up
ip -n spare link set eth4 up
printf 'lcp-echo-interval 2\nlcp-echo-failure 3\n' >>/etc/ppp/lab
cat >/etc/ppp/ip-up.d/05-lab <<'EOF'
#!/bin/sh
ip route replace 10.61.10.100/32 via 203.0.113.2
EOF
chmod 755 /etc/ppp/ip-up.d/05-lab
ip route replace 10.62.20.100/32 via 198.51.100.2
pppoe-server -I eth1 -L 203.0.113.1 -R 203.0.113.2 -N 1 -O /etc/ppp/lab
dnsmasq --conf-file=/dev/null --no-hosts --bind-interfaces --listen-address=198.51.100.1,192.0.2.55 --no-resolv --local=/#/ --address=/#/198.18.1.1 --log-queries --log-facility=/tmp/dns.log
python3 -m http.server 80 --directory /www >http.log 2>&1 &
for ns in a spare; do
  ip netns exec "$ns" python3 -m http.server 8081 --directory /www >"http-$ns.log" 2>&1 &
done
microsocks -i 198.51.100.1 -p 1080 >/tmp/proxy.log 2>&1 &
umask 077
openssl req -config /dev/null -new -x509 -newkey rsa:2048 -nodes -days 2 -keyout /tmp/lab.key -out /www/lab.crt -subj /CN=lab-peer -addext 'subjectAltName=IP:198.51.100.1,DNS:lab-peer' -addext 'basicConstraints=critical,CA:TRUE' >/tmp/cert.log 2>&1 || { tail -2 /tmp/cert.log; exit 1; }
sed -i -e 's|http://198.51.100.1:8080|https://198.51.100.1|' -e 's/^listen_addr:.*/listen_addr: 0.0.0.0:443/' -e 's|^tls_cert_path:.*|tls_cert_path: /www/lab.crt|' -e 's|^tls_key_path:.*|tls_key_path: /tmp/lab.key|' /etc/headscale/config.yaml
headscale serve >/tmp/headtls.log 2>&1 &
sleep 3
curl -sfS --max-time 4 --cacert /www/lab.crt https://198.51.100.1/health
ss -tuln | grep -E '(:443 |:3478 )'
true
sleep 2
ip -br addr
ip netns list
headscale users create lab -o json 2>/dev/null | jq -M .id
ss -tuln | grep -E '53 |:80 |8080 |1080 |3478 '
cat >/udhcpc <<'EOS'
#!/bin/sh
case "$1" in
 bound|renew)
   ip addr replace "$ip"/24 dev "$interface"
   ip route replace default via "$router"
   echo "DHCP $ip via $router DNS $dns"
   ;;
esac
EOS
chmod +x /udhcpc
cat >/client <<'EOS'
#!/bin/bash
set -eu
ns=$1
dev=$2
gw=$3
ip netns exec "$ns" busybox udhcpc -n -q -t 4 -T 2 -i "$dev" -s /udhcpc
ip netns exec "$ns" busybox nslookup lab.example "$gw" | tail -4
ip netns exec "$ns" curl -fsS --max-time 6 http://198.18.1.1/
ip netns exec "$ns" curl -sS --max-time 6 -w 'LuCI HTTP %{http_code}\n' -o /dev/null "http://$gw/cgi-bin/luci/"
ip netns exec "$ns" ssh-keyscan -T 4 -t ed25519 "$gw" 2>/dev/null | wc -l
EOS
chmod +x /client
busybox --list | grep -x udhcpc
test -z "$(ip route show default)"
