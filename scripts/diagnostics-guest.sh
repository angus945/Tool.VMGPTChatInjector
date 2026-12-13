#!/usr/bin/env bash
set -u

CACHE_DIR="$HOME/.cache/vmgptchatinjector"
PROFILE="$HOME/.local/share/chatgpt-firefox"
VNC_PASSWORD="$HOME/.vnc/passwd"

section() {
  printf '\n========== %s ==========\n' "$1"
}


section "SYSTEM"
date -Is 2>&1 || true
hostname 2>&1 || true
uname -a 2>&1 || true
cat /etc/os-release 2>&1 || true
printf 'USER=%s\nHOME=%s\nDISPLAY=%s\nWAYLAND_DISPLAY=%s\n' \
  "$(id -un)" "$HOME" "${DISPLAY:-<unset>}" "${WAYLAND_DISPLAY:-<unset>}"

section "WSL"
if grep -qi microsoft /proc/version 2>/dev/null; then
  echo "WSL kernel detected."
else
  echo "WSL kernel marker not detected."
fi
if command -v wsl.exe >/dev/null 2>&1; then
  wsl.exe --status 2>&1 || true
else
  echo "wsl.exe is not available inside this guest context."
fi

section "REQUIRED COMMANDS"
for command_name in Xvfb x11vnc firefox-esr xdotool xclip ss pgrep fc-match; do
  if command -v "$command_name" >/dev/null 2>&1; then
    printf '%-14s %s\n' "$command_name" "$(command -v "$command_name")"
  else
    printf '%-14s MISSING\n' "$command_name"
  fi
done

section "INSTALLED PACKAGES"
if command -v dpkg-query >/dev/null 2>&1; then
  dpkg-query -W -f='${binary:Package}\t${Version}\n' \
    firefox-esr xvfb x11vnc xdotool xclip fonts-noto-cjk 2>&1 || true
fi

section "DISPLAY"
pgrep -af 'Xvfb :99' || true
if command -v xdotool >/dev/null 2>&1; then
  DISPLAY=:99 xdotool getdisplaygeometry 2>&1 || true
fi

section "VNC"
vnc_pid=""
while read -r candidate_pid; do
  [[ -r "/proc/$candidate_pid/cmdline" ]] || continue
  command_line="$(tr '\0' ' ' < "/proc/$candidate_pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"-display :99"* ]]; then
    vnc_pid="$candidate_pid"
    break
  fi
done < <(pgrep -x x11vnc || true)

if [[ -n "$vnc_pid" ]]; then
  ps -o pid,ppid,sid,pgid,tty,stat,args -p "$vnc_pid" 2>&1 || true
  grep -E '^(Name|State|Pid|PPid|NSpid):' "/proc/$vnc_pid/status" 2>&1 || true
else
  echo "x11vnc process for display :99: NOT RUNNING"
fi
if command -v ss >/dev/null 2>&1; then
  ss -ltnp 2>&1 | grep -E '(:5900|State)' || true
fi
if [[ -s "$CACHE_DIR/x11vnc.ready" ]]; then
  printf 'VNC readiness flag: '
  cat "$CACHE_DIR/x11vnc.ready"
else
  echo "VNC readiness flag: MISSING"
fi
if [[ -s "$VNC_PASSWORD" ]]; then
  stat -c 'VNC password file: %A %U:%G %n' "$VNC_PASSWORD" 2>&1 || true
else
  echo "VNC password file: MISSING"
fi

section "FIREFOX"
pgrep -af 'firefox.*chatgpt-firefox' || true
if command -v firefox-esr >/dev/null 2>&1; then
  firefox-esr --version 2>&1 || true
fi
if [[ -d "$PROFILE" ]]; then
  stat -c 'Firefox profile: %A %U:%G %n' "$PROFILE" 2>&1 || true
else
  echo "Firefox profile: MISSING"
fi

section "TRADITIONAL CHINESE FONT"
if command -v fc-match >/dev/null 2>&1; then
  fc-match ':lang=zh-tw' 2>&1 || true
fi

section "RUNTIME FILES"
find "$CACHE_DIR" -maxdepth 1 -type f -printf '%f (%s bytes)\n' 2>/dev/null | sort || true

for log_file in "$CACHE_DIR/xvfb.log" "$CACHE_DIR/x11vnc.log" "$CACHE_DIR/firefox.log"; do
  if [[ -f "$log_file" ]]; then
    section "LOG: $(basename "$log_file") (last 40 lines)"
    tail -40 "$log_file" 2>&1 || true
  fi
done

section "DIAGNOSTICS COMPLETE"
