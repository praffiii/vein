#!/bin/bash
# Runs Spotify Soloist, the player behind vein, until vein closes stdin by quitting or crashing.
# Spotify doesn't let apps ship Soloist, so it is downloaded from them, and again when a build expires.
#
# player.sh run|setup VOLUME. `setup` first saves the Soloist API key on the first line of stdin.
# Exits with 3 when there is no key yet, 4 when the download fails, or Soloist's own code.
set -euo pipefail
home="$HOME/Library/Application Support/vein"
soloist="$home/soloist-bin"
data="$home/soloist"
url=https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz
spotify='anchor apple generic and certificate leaf[subject.OU] = "2FNC3A47ZF"'

download() {
    new=$(mktemp -d "$home/new.XXXXXX")
    curl -fsS --proto =https --max-time 600 "$url" | tar -xz -C "$new" \
        && codesign --verify -R="$spotify" "$new/soloist" \
        && mv -f "$new/soloist" "$soloist" || { rm -rf "$new"; exit 4; }
    rm -rf "$new"
}

mkdir -p "$home"
chmod 700 "$home"
key=
if [ "$1" = setup ]; then read -r key; fi
exec 3<&0 </dev/null
# Soloist can hang while it stops, so it is killed after 5 seconds.
{ cat <&3 >/dev/null; pkill -P $$; sleep 5; pkill -KILL -P $$; } &
exec 3<&-

if [ -z "$key" ] && [ ! -f "$data/credentials/api_key" ]; then exit 3; fi
[ -x "$soloist" ] || download
if [ -n "$key" ]; then "$soloist" setup-api-key --data-dir "$data" <<<"$key" >/dev/null; fi
unset key

run() {
    "$soloist" --device-name vein --integrator-name vein --initial-volume "$1" --volume-normalization normal \
        --ws 127.0.0.1:0 --data-dir "$data" --cache-dir "$HOME/Library/Caches/vein-soloist" --cache-size 500
}
code=0
run "$2" || code=$?
if [ $code = 10 ]; then
    download
    code=0
    run "$2" || code=$?
fi
exit $code
