#!/usr/bin/env bash
set -euo pipefail

PROFILE="$HOME/.local/share/chatgpt-firefox"
CACHE_DIR="$HOME/.cache/vmgptchatinjector"

echo "[VMGPTChatInjector] Stopping Firefox processes using the dedicated profile."
while read -r pid; do
  [[ -r "/proc/$pid/cmdline" ]] || continue
  command_line="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"firefox"* && "$command_line" == *"$PROFILE"* ]]; then
    kill -TERM "$pid" 2>/dev/null || true
  fi
done < <(pgrep -f 'firefox' || true)

sleep 1

echo "[VMGPTChatInjector] Stopping x11vnc for display :99."
while read -r pid; do
  [[ -r "/proc/$pid/cmdline" ]] || continue
  command_line="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"-display :99"* ]]; then
    kill -TERM "$pid" 2>/dev/null || true
  fi
done < <(pgrep -x x11vnc || true)

sleep 0.3

echo "[VMGPTChatInjector] Stopping Xvfb display :99."
while read -r pid; do
  [[ -r "/proc/$pid/cmdline" ]] || continue
  command_line="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"Xvfb :99 "* || "$command_line" == *"Xvfb :99" ]]; then
    kill -TERM "$pid" 2>/dev/null || true
  fi
done < <(pgrep -x Xvfb || true)

rm -f \
  "$CACHE_DIR/xvfb.pid" \
  "$CACHE_DIR/x11vnc.pid" \
  "$CACHE_DIR/x11vnc.ready" \
  "$CACHE_DIR/firefox.pid"

echo "[VMGPTChatInjector] Stopped. The Debian WSL distribution remains running."
