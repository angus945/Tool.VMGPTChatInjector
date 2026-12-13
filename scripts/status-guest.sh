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
ss -ltnp 2>&1 | grep ':5900' || true

echo
echo "===== x11vnc process details ====="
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
  ps -o pid,ppid,sid,pgid,tty,stat,args -p "$vnc_pid" || true
  if [[ -r "/proc/$vnc_pid/status" ]]; then
    grep -E '^(Name|State|Pid|PPid|NSpid):' "/proc/$vnc_pid/status" || true
  fi
  command_line="$(tr '\0' ' ' < "/proc/$vnc_pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"-viewonly"* ]]; then
    echo "Access mode: view-only"
  else
    echo "Access mode: interactive"
  fi
else
  echo "x11vnc process for display :99: NOT RUNNING"
fi

echo
echo "===== VNC readiness flag ====="
if [[ -s "$HOME/.cache/vmgptchatinjector/x11vnc.ready" ]]; then
  cat "$HOME/.cache/vmgptchatinjector/x11vnc.ready"
else
  echo "Missing"
fi
