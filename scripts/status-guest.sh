#!/usr/bin/env bash
set -u

echo "===== Xvfb ====="
pgrep -af 'Xvfb :99' || true

echo
echo "===== x11vnc ====="
pgrep -af 'x11vnc.*-display :99' || true

echo
echo "===== Firefox profile process ====="
pgrep -af 'firefox.*chatgpt-firefox' || true

echo
echo "===== Display geometry ====="
DISPLAY=:99 xdotool getdisplaygeometry 2>&1 || true

echo
echo "===== VNC listener ====="
ss -ltn 2>/dev/null | grep ':5900' || true

echo
echo "===== x11vnc access mode ====="
vnc_pid="$(pgrep -x x11vnc | head -n 1 || true)"
if [[ -n "$vnc_pid" && -r "/proc/$vnc_pid/cmdline" ]]; then
  command_line="$(tr '\0' ' ' < "/proc/$vnc_pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"-viewonly"* ]]; then
    echo "view-only"
  else
    echo "interactive"
  fi
else
  echo "not running"
fi
