#!/usr/bin/env bash
# Tells you when someone logs in to this server, when something on it changes that an intruder would
# change, and when it is unwell. Runs as root. Reads only; it never blocks or repairs anything.
#
#   bash server-watch.sh install   copies itself to /usr/local/sbin and adds the systemd units
#   server-watch setup             asks for the alert addresses, sends a test, starts watching
#   server-watch logins            (service) a push for each SSH login, once an hour per user, IP and key
#   server-watch check             (timer, every 10 minutes) changes, then disk, services, containers, load
#
# Logins and changes go to WATCH_PUSH_URL (an ntfy topic). Health goes to WATCH_PING_URL
# (healthchecks.io), which also alerts when the pings stop. Both are in /etc/server-watch.env.
# shortcut: someone with root can stop this. The login push has left by then, and the missing ping
# alerts too. Move the logs to another machine if that is ever not enough.
set -uo pipefail

ROOT="${WATCH_ROOT:-}" # tests only: a folder that stands in for /
CONF="$ROOT/etc/server-watch.env"
STATE="$ROOT/var/lib/server-watch"
HOST="$(hostname)"
WATCH_PUSH_URL="" WATCH_PING_URL="" WATCH_IGNORE_KEYS=""
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"

push() { # $1 title, $2 text
  [ -n "$WATCH_PUSH_URL" ] || return 1
  curl -fsS --max-time 10 --retry 3 -o /dev/null -H "Title: $HOST: $1" -H "Priority: high" \
    --data-raw "$2" "$WATCH_PUSH_URL"
}

ping() { # $1 "" or /fail, $2 text
  [ -n "$WATCH_PING_URL" ] || return 0
  curl -fsS --max-time 10 --retry 3 -o /dev/null --data-raw "$2" "$WATCH_PING_URL$1" ||
    echo "server-watch: ping failed"
}

# ---------------------------------------------------------------- logins

login() { # $1 a line from sshd: "Accepted publickey for root from 1.2.3.4 port 5 ssh2: ED25519 SHA256:..."
  local line="$1" key method user ip stamp k
  read -r _ method _ user _ ip _ <<<"$line"
  key="${line##* }"
  for k in $WATCH_IGNORE_KEYS; do [ "$key" = "$k" ] && return 0; done
  # a deploy or backup opens several connections in a row
  [ "$method" = publickey ] || key="$method"
  stamp="$STATE/login-$(printf '%s %s %s' "$user" "$ip" "$key" | sha256sum | cut -c1-16)"
  [ -z "$(find "$stamp" -mmin -60 2>/dev/null)" ] || return 0
  if push "SSH login as $user" "$user from $ip, $method
$key
Not you? Shut the server down in the netcup panel, then change your keys."; then
    touch "$stamp"
  else
    echo "server-watch: login push failed: $user from $ip"
  fi
}

logins() {
  mkdir -p "$STATE"
  journalctl -f -n 0 -o cat -t sshd -t sshd-session | while read -r line; do
    case "$line" in "Accepted "*) login "$line" ;; esac
  done
}

# ---------------------------------------------------------------- changes

# One line per thing: kind, name, fingerprint. No file contents, so nothing secret can end up in a push.
snapshot() {
  awk -F: '{ print "user\t" $1 "\t" $3 ":" $7 }' "$ROOT/etc/passwd"
  find "$ROOT"/etc/{shadow,group,sudoers,sudoers.d,crontab,ld.so.preload,rc.local,pam.d,systemd/system} \
    "$ROOT"/etc/cron.* "$ROOT"/etc/ssh/sshd_config* "$ROOT/var/spool/cron" "$ROOT"/usr/local/{bin,sbin} \
    "$ROOT"/{root,home/*}/.ssh/authorized_keys* \( -type f -o -type l \) 2>/dev/null |
    while IFS= read -r f; do
      if [ -L "$f" ]; then printf 'file\t%s\t%s\n' "${f#"$ROOT"}" "$(readlink "$f")"
      else printf 'file\t%s\t%s\n' "${f#"$ROOT"}" "$(sha256sum <"$f" | cut -d' ' -f1)"; fi
    done
  # ports the network can reach; loopback ones come and go
  ss -Htlnp | awk '$4 !~ /^(127\.|\[::1\])/ {
    port = $4; sub(/.*:/, "", port); name = $0
    if (!sub(/.*users:\(\("/, "", name)) name = "?"; sub(/".*/, "", name)
    print "port\t" port " (" name ")\t-" }'
}

changes() { # $1 before, $2 after
  diff "$1" "$2" | awk -F'\t' '
    /^</ { was[substr($1, 3) " " $2] = 1 }
    /^>/ { is[substr($1, 3) " " $2] = 1 }
    END {
      for (k in is) print (k in was ? "changed: " : "new: ") k
      for (k in was) if (!(k in is)) print "gone: " k
    }' | sort
}

# ---------------------------------------------------------------- health

problems() {
  df -P / | awk 'NR > 1 && $5 + 0 >= 85 { print "disk " $6 " is " $5 " full" }'
  systemctl --failed --plain --no-legend | awk '{ print "failed service: " $1 }'
  if command -v docker >/dev/null; then
    docker ps --filter health=unhealthy --format 'unhealthy container: {{.Names}}'
    docker ps -a --filter status=restarting --format 'container keeps restarting: {{.Names}}'
  fi
  awk -v cpus="$(nproc)" '$3 > cpus { print "busy for 15 minutes: load " $3 " on " cpus " CPUs (a miner?)" }' "$ROOT/proc/loadavg"
}

check() {
  mkdir -p "$STATE"
  local old="$STATE/snapshot" new="$STATE/snapshot.new" bad what
  find "$STATE" -name 'login-*' -mmin +1440 -delete
  snapshot | sort -u >"$new"
  bad="$(problems)"
  if [ ! -f "$old" ]; then
    mv "$new" "$old"
  elif ! cmp -s "$old" "$new"; then
    # a restarting service closes its port for a moment; only report what is still different
    sleep "${WATCH_SETTLE:-30}"
    snapshot | sort -u >"$new"
    what="$(changes "$old" "$new")"
    # the old snapshot stays until the push is out, so a failed push is sent again next time
    if [ -z "$what" ] || push "something changed" "$what"; then mv "$new" "$old"
    else bad="$bad
changes found, but the push failed: see journalctl -u server-watch-check"; echo "$what"; fi
  fi
  if [ -z "$bad" ]; then ping "" ok; else echo "$bad"; ping /fail "$HOST: $bad"; fi
}

# ---------------------------------------------------------------- setting up

install_units() {
  # beside the target, then renamed: bash may be running the old copy
  install -m 755 "${BASH_SOURCE[0]}" /usr/local/sbin/server-watch.new
  mv /usr/local/sbin/server-watch.new /usr/local/sbin/server-watch
  cat >/etc/systemd/system/server-watch-logins.service <<'UNIT'
[Unit]
Description=Push a message for each SSH login
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/sbin/server-watch logins
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
  cat >/etc/systemd/system/server-watch-check.service <<'UNIT'
[Unit]
Description=Report changes and problems on this server

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/server-watch check
UNIT
  cat >/etc/systemd/system/server-watch-check.timer <<'UNIT'
[Unit]
Description=Check this server every 10 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min

[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  if [ -f "$CONF" ]; then start; else echo "Not watching yet. Run: server-watch setup"; fi
}

start() {
  systemctl enable --quiet server-watch-logins.service server-watch-check.timer
  systemctl restart server-watch-logins.service server-watch-check.timer
  systemctl start server-watch-check.service
}

setup() {
  local url='^https://[A-Za-z0-9./_-]+$' p h k
  read -rp "ntfy topic URL (https://ntfy.sh/...): " p
  read -rp "healthchecks.io ping URL: " h
  [[ "$p" =~ $url && "$h" =~ $url ]] || { echo "Both have to be https URLs. Nothing stored." >&2; exit 1; }
  echo "Keys that can log in as root:"
  ssh-keygen -lf /root/.ssh/authorized_keys
  echo "A key that only runs the automatic deploy can be left out of the alerts."
  read -rp "Its fingerprint (SHA256:...), or Enter for none: " k
  [[ -z "$k" || "$k" =~ ^SHA256:[A-Za-z0-9+/]+$ ]] || { echo "That is not a fingerprint. Nothing stored." >&2; exit 1; }
  install -m 600 /dev/null "$CONF"
  printf 'WATCH_PUSH_URL="%s"\nWATCH_PING_URL="%s"\nWATCH_IGNORE_KEYS="%s"\n' "$p" "$h" "$k" >"$CONF"
  WATCH_PUSH_URL="$p" WATCH_PING_URL="$h"
  push "watching" "Alerts from this server arrive here." || { echo "The test push failed. Check the ntfy URL and run setup again." >&2; exit 1; }
  rm -f "$STATE/snapshot" # what is there now counts as normal
  start
  echo "Done. A test push is on your phone; the check on healthchecks.io turns green."
}

case "${1:-}" in
  install) install_units ;;
  setup) setup ;;
  logins) logins ;;
  check) check ;;
  *) echo "Usage: server-watch install | setup | logins | check" >&2; exit 1 ;;
esac
