#!/usr/bin/env bash
# Runs server-watch.sh against a pretend server in a temp folder. Touches nothing else: bash server-watch.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export WATCH_ROOT="$T/root" WATCH_SETTLE=0 T
mkdir -p "$T/bin" "$WATCH_ROOT"/{etc/systemd/system,root/.ssh,proc,usr/local/bin}
export PATH="$T/bin:$PATH"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub curl '[ ! -f "$T/offline" ] || exit 7; printf "%s\n" "$*" >>"$T/sent"'
stub ss 'cat "$T/ports"'
stub df 'echo header; echo "/dev/vda1 100 50 50 $(cat "$T/disk")% /"'
stub systemctl :
stub docker :
stub nproc 'echo 2'
stub hostname 'echo testhost'
stub journalctl 'cat "$T/journal"'

echo 50 >"$T/disk"
echo "0.1 0.1 0.1 1/1 1" >"$WATCH_ROOT/proc/loadavg"
echo "root:x:0:0::/root:/bin/bash" >"$WATCH_ROOT/etc/passwd"
echo "ssh-ed25519 AAAA me" >"$WATCH_ROOT/root/.ssh/authorized_keys"
echo 'LISTEN 0 1 0.0.0.0:443 0.0.0.0:* users:(("caddy",pid=1,fd=4))' >"$T/ports"
cat >"$WATCH_ROOT/etc/server-watch.env" <<'CONF'
WATCH_PUSH_URL="https://push.test/topic"
WATCH_PING_URL="https://ping.test/id"
WATCH_IGNORE_KEYS="SHA256:deploy"
CONF

run() { : >"$T/sent"; bash "$HERE/server-watch.sh" "$1" >/dev/null; }
sent() { grep -qF -- "$1" "$T/sent" || { echo "FAIL: expected '$1' in:"; cat "$T/sent"; exit 1; }; }
quiet() { ! grep -qF -- "$1" "$T/sent" || { echo "FAIL: did not expect '$1' in:"; cat "$T/sent"; exit 1; }; }

run check; quiet push.test; sent "ok https://ping.test/id"          # first run: this is normal
run check; quiet push.test                                          # nothing changed

echo "ssh-ed25519 BBBB intruder" >>"$WATCH_ROOT/root/.ssh/authorized_keys"
echo "eve:x:0:0::/root:/bin/bash" >>"$WATCH_ROOT/etc/passwd"
echo x >"$WATCH_ROOT/etc/systemd/system/miner.service"
echo 'LISTEN 0 1 [::]:4444 [::]:* users:(("nc",pid=9,fd=3))' >>"$T/ports"
echo 'LISTEN 0 1 127.0.0.1:9999 0.0.0.0:* users:(("local",pid=8,fd=3))' >>"$T/ports"
touch "$T/offline"; run check; rm "$T/offline"                      # a push that fails is sent again
run check
sent "changed: file /root/.ssh/authorized_keys"; sent "new: user eve"
sent "new: file /etc/systemd/system/miner.service"; sent "new: port 4444 (nc)"
quiet 9999; quiet intruder                                          # no loopback, no file contents
run check; quiet push.test                                          # reported once

rm "$WATCH_ROOT/etc/systemd/system/miner.service"; run check; sent "gone: file /etc/systemd/system/miner.service"

echo 91 >"$T/disk"; echo "1 1 3.5 1/1 1" >"$WATCH_ROOT/proc/loadavg"
run check; sent "disk / is 91% full"; sent "load 3.5 on 2 CPUs"; sent "https://ping.test/id/fail"

cat >"$T/journal" <<'LOG'
Connection closed by 9.9.9.9 port 22 [preauth]
Failed password for root from 9.9.9.9 port 1 ssh2
Accepted publickey for root from 5.5.5.5 port 1 ssh2: ED25519 SHA256:deploy
Accepted publickey for root from 1.2.3.4 port 1 ssh2: ED25519 SHA256:mine
Accepted publickey for root from 1.2.3.4 port 2 ssh2: ED25519 SHA256:mine
Accepted password for deploy from 6.6.6.6 port 3 ssh2
LOG
run logins
sent "root from 1.2.3.4, publickey"; sent "deploy from 6.6.6.6, password"; quiet 5.5.5.5; quiet 9.9.9.9
[ "$(grep -c "SSH login" "$T/sent")" = 2 ] || { echo "FAIL: same login pushed twice"; exit 1; }
echo "ok"
