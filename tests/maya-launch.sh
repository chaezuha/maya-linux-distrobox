#!/bin/sh
# Runs maya-launch against fake X and systemd tools: no display, container or Maya needed.
# Usage: tests/maya-launch.sh [shell to run maya-launch with, default sh]
sh=${1:-sh}
root=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1
trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/home" "$T/my home"

# The real script, with only Maya's install path redirected
sed "s|/usr/autodesk/|$T/|" "$root/maya-launch" >"$T/maya-launch"
grep -qF "exec \"$T/maya" "$T/maya-launch" || { echo "could not redirect Maya's path"; exit 1; }

fake() { mkdir -p "${1%/*}"; { echo '#!/bin/sh'; cat; } >"$1"; chmod +x "$1"; }
for v in 2026 2027; do
  fake "$T/maya$v/bin/maya" <<'END'
echo "maya=$0 args=$#:$1"
echo "wayland=${WAYLAND_DISPLAY-unset} qpa=$QT_QPA_PLATFORM session=$XDG_SESSION_TYPE auth=$XAUTHORITY"
END
done
fake "$T/bin/xauth" <<'END'
[ "$1" = -i ] && shift
case $3 in list) cat "$2" ;; add) echo "host $5 $6" >"$2" ;; esac
END
fake "$T/bin/xhost" <<'END'
grep -q GOOD "$XAUTHORITY" 2>/dev/null
END
fake "$T/bin/systemctl" <<'END'
case "$1:$LICENSING" in is-enabled:running | is-enabled:stopped | is-active:running) exit 0 ;; esac
exit 1
END
fake "$T/bin/sleep" </dev/null

printf 'a/unix:0 COOKIE BAD\nb/unix:0 COOKIE GOOD\n' >"$T/good"
echo 'a/unix:0 COOKIE BAD' >"$T/bad"
: >"$T/empty"

fails=0
report() { # <ok?> <name>
  if [ "$1" -eq 0 ]; then echo "ok    $2"; return; fi
  echo "FAIL  $2 (exit code $got)"; sed 's/^/      /' "$T/out"; fails=$((fails + 1))
}
# run <name> <expected exit code> <expected text> [VAR=value...]
run() {
  name=$1 want=$2 text=$3; shift 3
  rm -f "$T/home/.maya-launch.log" "$T/my home/.maya-launch.log"
  env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/home" DISPLAY=:0 WAYLAND_DISPLAY=wayland-0 "$@" \
    "$sh" "$T/maya-launch" "my scene.ma" </dev/null >"$T/out" 2>&1
  got=$?
  # Without a terminal, maya-launch writes to its log instead
  cat "$T/home/.maya-launch.log" "$T/my home/.maya-launch.log" >>"$T/out" 2>/dev/null
  [ "$got" -eq "$want" ] && grep -qF -- "$text" "$T/out"
  report $? "$name"
}
forget() { rm -f "$T/home/.maya-xauthority"; }

no_cookie="no X cookie found that opens :0"
run "no DISPLAY"                      2 "DISPLAY is not set" DISPLAY=
run "bad cookie"                      1 "$no_cookie" XAUTHORITY="$T/bad"
run "empty cookie file"               1 "$no_cookie" XAUTHORITY="$T/empty"
run "no cookie file"                  1 "$no_cookie"
run "second record works"             0 "maya=$T/maya2027/bin/maya args=1:my scene.ma" XAUTHORITY="$T/good"
run "saved cookie reused"             0 "maya=$T/maya2027" XAUTHORITY="$T/bad"
run "Wayland hidden, X11 forced"      0 "wayland=unset qpa=xcb session=x11 auth=$T/home/.maya-xauthority" XAUTHORITY="$T/good"
run "MAYA_VERSION"                    0 "maya=$T/maya2026" XAUTHORITY="$T/good" MAYA_VERSION=2026
run "space in home path"              0 "auth=$T/my home/.maya-xauthority" XAUTHORITY="$T/good" HOME="$T/my home"
forget; cp "$T/good" "$T/home/.Xauthority"
run "host's ~/.Xauthority"            0 "maya=$T/maya2027" DISTROBOX_HOST_HOME="$T/home"
run "licensing stopped: warns"        0 "licensing service isn't running" XAUTHORITY="$T/good" LICENSING=stopped
run "licensing stopped: still starts" 0 "maya=$T/maya2027" XAUTHORITY="$T/good" LICENSING=stopped
run "licensing running"               0 "maya=$T/maya2027" XAUTHORITY="$T/good" LICENSING=running
! grep -q warning "$T/out"; report $? "licensing running: no warning"

if [ "$(id -u)" -ne 0 ]; then  # root can write anywhere
  forget; rm -f "$T/home/.maya-launch.log"; chmod 500 "$T/home"
  run "read-only home"                2 "cannot create a temp file" XAUTHORITY="$T/good"
fi

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
