#!/bin/bash
# Follows README steps 2 and 3 for real, then runs maya-launch in the container on a virtual
# display, with a stand-in for Maya. Needs distrobox, podman, Xvfb and xauth on the host.
# Meant for CI: it creates a container named "maya" and refuses to run if one exists.
set -euo pipefail
cd "$(dirname "$0")/.."

step() { echo; echo "== $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
# Time limits, so a hang fails with the container's log instead of blocking the job
limit() { timeout -k 10 "$@" </dev/null || { local s=$?; [ "$s" -lt 124 ] || echo "TIMED OUT: $*" >&2; return "$s"; }; }
# --no-tty as for the app icon: distrobox 2.0 otherwise fakes a terminal for --init containers
box() { limit 300 distrobox enter --no-tty maya -- "$@"; }

# Print the README code block that follows <!-- ci:NAME -->
readme_block() {
  local block
  block=$(awk -v m="<!-- ci:$1 -->" '$0 == m {f=1; next} f==1 && /^```bash/ {f=2; next} f==2 && /^```/ {exit} f==2' README.md)
  [ -n "$block" ] || fail "no README block marked ci:$1"
  printf '%s\n' "$block"
}

export DBX_CONTAINER_MANAGER=podman DBX_NON_INTERACTIVE=1
maya_home=$HOME/distrobox/maya-home
log=$maya_home/.maya-launch.log
podman container exists maya && fail 'a container named "maya" already exists'
[ ! -e "$maya_home" ] || fail "$maya_home already exists"

T=$(mktemp -d /tmp/maya-ci.XXXXXX)  # /tmp is shared with the container
cookie=/run/user/$(id -u)/xauth_ci
xvfb=
cleanup() {
  local status=$?
  if [ "$status" -ne 0 ]; then
    echo; echo "== Failed (exit code $status). Container state, processes and log:"
    timeout -k 5 20 podman ps -a || true
    timeout -k 5 20 podman top maya || true
    timeout -k 5 20 podman logs --tail 80 maya || true
  fi
  [ -z "$xvfb" ] || kill "$xvfb" || true
  rm -rf "$T" "$cookie"
}
trap cleanup EXIT

step "README step 2: create the container"
# Leave out the block's last line: it opens a shell, which waits for input forever on 2.0
readme_block create | grep -vx 'distrobox enter maya' >"$T/create.sh"
readme_block deps >"$T/deps.sh"
limit 300 bash -e "$T/create.sh"
state=$(box systemctl is-system-running | tr -d '\r' || true)
echo "systemd: $state"
case $state in *running* | *degraded* | *starting*) ;; *) fail "systemd isn't running in the container" ;; esac

step "README step 3: dependencies"
box bash -e "$T/deps.sh"

step "Install maya-launch and a stand-in Maya"
cat >"$T/maya" <<'END'
#!/bin/sh
echo "wayland=${WAYLAND_DISPLAY-unset} qpa=$QT_QPA_PLATFORM session=$XDG_SESSION_TYPE"
glxinfo -B
END
cp maya-launch "$T/maya-launch"
box sudo install -D -m 755 "$T/maya" /usr/autodesk/maya2027/bin/maya
box sudo install -m 755 "$T/maya-launch" /usr/local/bin/maya-launch

step "Start a virtual display"
export DISPLAY=:99 WAYLAND_DISPLAY=wayland-0
xauth -f "$T/good" add "$(uname -n)/unix:99" MIT-MAGIC-COOKIE-1 "$(openssl rand -hex 16)"
xauth -f "$T/bad" add "$(uname -n)/unix:99" MIT-MAGIC-COOKIE-1 "$(openssl rand -hex 16)"
Xvfb :99 -auth "$T/good" -nolisten tcp >"$T/xvfb.log" 2>&1 &
xvfb=$!
for _ in $(seq 20); do [ -S /tmp/.X11-unix/X99 ] && break; sleep 0.5; done
[ -S /tmp/.X11-unix/X99 ] || { cat "$T/xvfb.log"; fail "Xvfb didn't start"; }

# First, because the xhost grant from a successful launch lets any later cookie pass
step "A wrong cookie is refused"
status=0
XAUTHORITY=$T/bad box maya-launch || status=$?
cat "$log"
[ "$status" -eq 1 ] || fail "expected exit code 1, got $status"
grep -q "no X cookie found" "$log" || fail "expected the no-cookie message"

step "The desktop's cookie is found and Maya starts on X11"
[ -d "${cookie%/*}" ] || sudo install -d -m 700 -o "$(id -u)" "${cookie%/*}"
install -m 600 "$T/good" "$cookie"
status=0
XAUTHORITY=$cookie box maya-launch || status=$?
cat "$log"
[ "$status" -eq 0 ] || fail "maya-launch exited with $status"
grep -q "wayland=unset qpa=xcb session=x11" "$log" || fail "wrong environment for Maya"
grep -qi "renderer string" "$log" || fail "OpenGL couldn't open the display"

echo; echo "All container checks passed"
