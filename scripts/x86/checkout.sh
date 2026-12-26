#!/usr/bin/env bash
# Run in a dedicated build directory. Never reset a local checkout.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)

checkout() {
    local path=$1 url=$2 sha=$3
    [[ $sha =~ ^[0-9a-f]{40}$ ]]
    if [[ ! -e $path/.git/HEAD ]] || ! git -C "$path" rev-parse --verify HEAD >/dev/null 2>&1; then
        git init -q "$path"
        git -C "$path" fetch --depth=1 "$url" "$sha"
        git -C "$path" checkout --detach FETCH_HEAD
    fi
    [[ $(git -C "$path" rev-parse HEAD) == "$sha" ]] || {
        echo "Revision mismatch in $path. Use a fresh build directory." >&2
        exit 1
    }
}

checkout . https://github.com/coolsnowwolf/lede.git "$(<"$repo/configs/x86.revision")"
cp "$repo/configs/x86.feeds" feeds.conf
while read -r type name source; do
    [[ $type == src-git && $name =~ ^[a-z]+$ ]]
    checkout "feeds/$name" "${source%^*}" "${source##*^}"
done < feeds.conf
