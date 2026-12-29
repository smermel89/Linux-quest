#!/usr/bin/env bash
# Tests the web access safety of the newest build: room codes, the wrong-code
# limit, the separate tunnel account and the home network block.
#   sudo bash tests/web-access-test.sh
# Run it on a throwaway machine or container, never on the real game server: it
# adds the "quest" and "quest-tunnel" accounts. Needs nftables, iproute2 and python3.
# Network tests happen in a private pretend network; nothing goes outside.
set -u
if [[ ${1:-} != inside ]]; then
  (( EUID == 0 )) || { echo "Run as root."; exit 1; }
  [[ -e /usr/local/lib/linux-quest ]] && { echo "Linux Quest is installed here. Use a throwaway machine."; exit 1; }
  exec unshare -n -m bash "$0" inside
fi
cd "$(dirname "$0")/.." || exit 1
GAME=$PWD/$(ls linux-quest-[0-9]*.sh | sort -V | tail -1)
P=$(mktemp -d); trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$P"' EXIT
pass=0; fail=0
ok()  { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }

# Pretend tools: record systemctl calls, install nothing.
mkdir -p "$P/stub" "$P/usr/local/bin"; chmod 755 "$P"
printf '#!/bin/sh\necho "$@" >> %s/systemctl.log\n[ "$1" != is-active ]\n' "$P" > "$P/stub/systemctl"
printf '#!/bin/sh\necho cloudflared version 2099.1.1\n' > "$P/stub/cloudflared"
printf '#!/bin/sh\nexit 0\n' | tee "$P/stub/apt-get" "$P/stub/dpkg" "$P/stub/systemd-run" > "$P/usr/local/bin/ttyd"
chmod 755 "$P"/stub/* "$P/usr/local/bin/ttyd"
export PATH="$P/stub:$PATH" LQ_PREFIX=$P LQ_OPEN_WAIT=0
E=$P/etc/linux-quest U=$P/etc/systemd/system
mkdir -p "$P/home"; id quest >/dev/null 2>&1 && install -d -o quest -g quest "$P/home/quest"

echo "--- setup"
mkdir -p "$E"; echo happy-otter-42 > "$E/roomcode"
bash "$GAME" setup > "$P/out" 2>&1; rc=$?
ok "setup finishes" '(( rc == 0 )) || { cat "$P/out"; false; }'
ok "old easy code replaced by a long one" 'grep -qxE "[a-z]+-[a-z]+-[a-z]+-[0-9]{4}" "$E/roomcode"'
code=$(cat "$E/roomcode"); bash "$GAME" setup >/dev/null 2>&1
ok "running setup again keeps the code" '[[ $(cat "$E/roomcode") == "$code" ]]'
ok "200 new codes are all different" '[[ $(for i in $(seq 200); do bash "$GAME" roomcode; done | sort -u | wc -l) == 200 ]]'
ok "tunnel service has its own account" 'grep -qx User=quest-tunnel "$U/quest-tunnel.service"'
ok "both services need the firewall" '[[ $(grep -lx Requires=quest-firewall.service "$U"/quest-{web,tunnel}.service | wc -l) == 2 ]]'
( umask 077; echo "TUNNEL_TOKEN='x'" > "$E/tunnel.env" )
ok "neither account can read the tunnel token" '! runuser -u quest -- cat "$E/tunnel.env" 2>/dev/null && ! runuser -u quest-tunnel -- cat "$E/tunnel.env" 2>/dev/null'
ok "the tunnel account can't read the room code" '! runuser -u quest-tunnel -- cat "$E/roomcode" 2>/dev/null'

echo "--- wrong-code limit"
code=$(cat "$E/roomcode"); G=$P/home/quest/.linux-quest-gate
visit() { printf '%s\n' "$@" | runuser -u quest -- env HOME="$P/home/quest" LQ_PREFIX="$P" PATH="$P/fast:$PATH" timeout 20 bash "$GAME" --web 2>&1; }
mkdir -p "$P/fast"; printf '#!/bin/sh\n' > "$P/fast/sleep"; chmod 755 "$P/fast" "$P/fast/sleep"
in_game() { local d=$P/home/quest/.linux-quest/bob; rm -rf "$d"; visit "$1" bob >/dev/null; [[ -d $d ]]; }   # a player folder appears
ok "the right code gets in (capitals and spaces are fine)" 'in_game " ${code^^} "'
visit a b c > "$P/v"; ok "3 wrong tries end the visit" 'grep -q "3 tries" "$P/v"'
ok "wrong tries are remembered after a reload" '[[ $(grep -c . "$G") == 3 ]]'
for i in $(seq 40); do visit a b c >/dev/null & done; wait
ok "40 visitors at once can't pass the limit of 60" '[[ $(grep -c . "$G") == 60 ]]'
ok "a wrong code doesn't get in" '! in_game nope-nope-nope-1234'
ok "while paused even the right code is refused" '! in_game "$code" && visit "$code" | grep -q "new players have to wait"'
ok "status says new players are paused" 'bash "$GAME" status 2>/dev/null | grep -q "NEW PLAYERS ARE PAUSED"'
old=$(( $(date +%s) - 601 )); yes "$old" | head -60 > "$G"
ok "the pause ends after 10 minutes" 'in_game "$code" && [[ $(grep -c . "$G") == 0 ]]'
yes "$(date +%s)" | head -60 > "$G"; bash "$GAME" roomcode >/dev/null
ok "a new room code ends the pause" '[[ ! -e $G ]] && in_game "$(cat "$E/roomcode")"'
rm -rf "$G"; mkdir "$G"
ok "if tries can't be counted, nobody gets in" 'visit "$(cat "$E/roomcode")" | grep -q "new players have to wait"'
rm -rf "$G"

echo "--- home network block (pretend network)"
ip link set lo up
# Devices at home, and one "internet" address, all answered by this machine.
for a in 192.168.8.1 10.0.0.5 172.16.4.4 100.64.0.9 198.51.100.7; do ip addr add $a/32 dev lo; done
ip -6 addr add 2001:db8::5/128 dev lo nodad 2>/dev/null
python3 - <<'PY' &
import socket,selectors
s=selectors.DefaultSelector()
for f,h in ((socket.AF_INET,'0.0.0.0'),(socket.AF_INET6,'::')):
    for p in (22,53,80,443,7682,7844):
        try:
            k=socket.socket(f); k.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
            if f==socket.AF_INET6: k.setsockopt(41,26,1)
            k.bind((h,p)); k.listen(50); s.register(k,1)
        except OSError: pass
while True:
    for k,_ in s.select(): c,_=k.fileobj.accept(); c.send(b'hi'); c.close()
PY
sleep 1
can() { runuser -u "$1" -- python3 -c 'import socket,sys; s=socket.create_connection((sys.argv[1],int(sys.argv[2])),3); sys.exit(s.recv(2)!=b"hi")' "$2" "$3" 2>/dev/null; }
nft delete table inet linux_quest
ok "without the block, the tunnel account reaches home (test works)" 'can quest-tunnel 192.168.8.1 80'
bash "$GAME" open 5 >/dev/null 2>&1
ok "opening puts the block back" 'nft list table inet linux_quest >/dev/null 2>&1'
for u in quest quest-tunnel; do
  for a in 192.168.8.1 10.0.0.5 172.16.4.4 100.64.0.9; do ok "$u can't reach home device $a" '! can $u $a 80 && ! can $u $a 443 && ! can $u $a 22'; done
  ok "$u can't reach this machine's SSH" '! can $u 127.0.0.1 22'
  if can root 2001:db8::5 443; then ok "$u can't reach IPv6 devices" '! can $u 2001:db8::5 443'
  else echo "SKIP  $u can't reach IPv6 devices (no IPv6 on this machine)"; fi
done
ok "tunnel reaches Cloudflare's ports" 'can quest-tunnel 198.51.100.7 443 && can quest-tunnel 198.51.100.7 7844'
ok "tunnel can look up names" 'can quest-tunnel 192.168.8.1 53'
ok "tunnel reaches the game" 'can quest-tunnel 127.0.0.1 7682'
ok "the game can't reach the internet" '! can quest 198.51.100.7 443'
ok "other accounts are not affected" 'can root 192.168.8.1 80 && can nobody 192.168.8.1 80'

echo "--- refuses to open without the block"
printf '#!/bin/sh\nexit 1\n' > "$P/stub/nft"; chmod 755 "$P/stub/nft"; : > "$P/systemctl.log"
bash "$GAME" open 5 >"$P/out" 2>&1; rc=$?
ok "open fails and starts nothing" '(( rc != 0 )) && ! grep -qE "^(re)?start" "$P/systemctl.log"'

echo; echo "$pass passed, $fail failed"; (( fail == 0 ))
