#!/bin/bash
set -euo pipefail
umask 077
read -r run sha <scripts/lab/candidate
[[ $run =~ ^[0-9]+$ && $sha =~ ^[a-f0-9]{40}$ ]]
api="repos/soimy/Actions-LEDE/actions"
gh api "$api/runs/$run" | jq -e --arg sha "$sha" '
  .head_sha==$sha and .head_branch=="lab/x86-pve-upgrade" and
  .path==".github/workflows/build-x86.yml" and .event=="workflow_dispatch" and
  .conclusion=="success" and .head_repository.full_name=="soimy/Actions-LEDE"'
mkdir -m 700 /tmp/isolated
cd /tmp/isolated
read -r id digest < <(gh api "$api/runs/$run/artifacts" | jq -er --arg sha "$sha" '
 .artifacts[]|select(.name==("x86-"+$sha+"-1") and .expired==false)|[.id,.digest]|@tsv')
[[ $id =~ ^[0-9]+$ && $digest =~ ^sha256:[a-f0-9]{64}$ ]]
gh api "$api/artifacts/$id/zip" >artifact.zip
echo "${digest#*:}  artifact.zip" | sha256sum -c -
echo "run=$run git=$sha artifact=$id $digest"
unzip -q artifact.zip
sha256sum -c sha256sums
cat sha256sums
test "$(cat lede.revision)" = "$(cat "$GITHUB_WORKSPACE/configs/x86.revision")"
grep -E '^(iptables|kernel|kmod-bonding|tailscale|zerotier|sing-box|luci-app-passwall|xray-core|dnsmasq-full|luci-app-argon-config|vlmcsd) -' ./*.manifest
fetch() {
  curl --retry 3 --max-time 180 -fsSL "$1" -o "$2"
  echo "$3  $2" | sha256sum -c -
}
owrt=https://downloads.openwrt.org/releases
fetch "$owrt/24.10.0/targets/x86/64/openwrt-24.10.0-x86-64-generic-squashfs-combined.img.gz" old-a.gz 099e62e393dee1cc19123808dea3eaf2f0ffa6e8efaa12ba54bbfa1193812186
fetch "$owrt/23.05.5/targets/x86/64/openwrt-23.05.5-x86-64-generic-squashfs-combined-efi.img.gz" old-b.gz e5300e3cb4c32029c3eec5cf8e85ac99222233a231b35e2175608badb10a7638
fetch https://github.com/juanfont/headscale/releases/download/v0.29.9/headscale_0.29.9_linux_amd64 headscale b40becb5d94675a05fa7ec11a5ccd0c5c92ecaf03aee80afd3b0c05ef1cfe746
fetch https://raw.githubusercontent.com/juanfont/headscale/v0.29.9/config-example.yaml example.yaml 4b58f20fe9b14324bb79b6cbdb23022d3b7ff6ffbbb2280c23104c2752b1f85b
chmod 700 headscale
tar xf packages.tar packages
sha256sum packages/Packages{,.gz,.sig}
gzip -dc packages/Packages.gz | cmp - packages/Packages
for n in a b; do
  suffix=""; test "$n" = a || suffix="-efi"
  cp *-squashfs-combined"$suffix".img.gz "$n.gz"
  cp "$n.gz" "$n.disk"
  truncate -s %512 "$n.disk"
  for f in "$n" old-"$n"; do gzip -dc "$f.gz" >"$f.raw" || test $? = 2; done
  stat -c '%n %s' "$n.raw"
done
test "$(stat -c %s b.raw)" = 1111490560
gzip -1nc b.raw | python3 -I "$GITHUB_WORKSPACE/scripts/x86/check_gpt.py"
