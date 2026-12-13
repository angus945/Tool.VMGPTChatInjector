#!/usr/bin/env bash
set -euo pipefail

DISPLAY_ID=":99"
SCREEN="1366x768x24"
PROFILE="$HOME/.local/share/chatgpt-firefox"
CACHE_DIR="$HOME/.cache/vmgptchatinjector"
VNC_PASSWORD="$HOME/.vnc/passwd"
XVFB_PID_FILE="$CACHE_DIR/xvfb.pid"
VNC_PID_FILE="$CACHE_DIR/x11vnc.pid"
VNC_READY_FILE="$CACHE_DIR/x11vnc.ready"
FIREFOX_PID_FILE="$CACHE_DIR/firefox.pid"
XVFB_LOG="$CACHE_DIR/xvfb.log"
VNC_LOG="$CACHE_DIR/x11vnc.log"
FIREFOX_LOG="$CACHE_DIR/firefox.log"
INTERACTIVE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --interactive)
      INTERACTIVE=1
      shift
      ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

for command_name in Xvfb xdotool x11vnc firefox-esr xclip pgrep ss; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "[ERROR] Missing command '$command_name'. Run VMGPTChatInjector.cmd and choose Setup." >&2
    exit 2
  fi
done

if [[ ! -s "$VNC_PASSWORD" ]]; then
  echo "[ERROR] VNC password is missing. Run VMGPTChatInjector.cmd and choose Setup." >&2
  exit 2
fi

mkdir -p "$CACHE_DIR" "$PROFILE"

find_xvfb() {
  local pid command_line
  while read -r pid; do
    [[ -r "/proc/$pid/cmdline" ]] || continue
    command_line="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
    if [[ "$command_line" == *"Xvfb :99 "* || "$command_line" == *"Xvfb :99" ]]; then
      echo "$pid"
      return 0
    fi
  done < <(pgrep -x Xvfb || true)
  return 1
}

xvfb_pid="$(find_xvfb || true)"
if [[ -z "$xvfb_pid" ]]; then
  echo "[VMGPTChatInjector] Starting Xvfb on display $DISPLAY_ID."
  nohup Xvfb "$DISPLAY_ID" -screen 0 "$SCREEN" -nolisten tcp >"$XVFB_LOG" 2>&1 &
  xvfb_pid=$!
else
  echo "[VMGPTChatInjector] Reusing Xvfb process $xvfb_pid."
fi
echo "$xvfb_pid" > "$XVFB_PID_FILE"

display_ready=0
for _ in $(seq 1 50); do
  if DISPLAY="$DISPLAY_ID" xdotool getdisplaygeometry >/dev/null 2>&1; then
    display_ready=1
    break
  fi
  sleep 0.2
done

if [[ "$display_ready" -ne 1 ]]; then
  echo "[ERROR] Xvfb did not become ready. Log: $XVFB_LOG" >&2
  tail -40 "$XVFB_LOG" 2>/dev/null || true
  exit 1
fi

echo "[VMGPTChatInjector] Display geometry: $(DISPLAY="$DISPLAY_ID" xdotool getdisplaygeometry | tr '\n' ' ')"

find_vnc() {
  local pid command_line
  while read -r pid; do
    [[ -r "/proc/$pid/cmdline" ]] || continue
    command_line="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
    if [[ "$command_line" == *"-display :99"* ]]; then
      echo "$pid"
      return 0
    fi
  done < <(pgrep -x x11vnc || true)
  return 1
}

vnc_pid="$(find_vnc || true)"
vnc_started=0
if [[ -n "$vnc_pid" ]]; then
  command_line="$(tr '\0' ' ' < "/proc/$vnc_pid/cmdline" 2>/dev/null || true)"
  has_viewonly=0
  has_localhost=0
  has_password_auth=0
  has_port=0
  has_listener=0
  if [[ "$command_line" == *"-viewonly"* ]]; then
    has_viewonly=1
  fi
  if [[ "$command_line" == *"-localhost"* ]]; then
    has_localhost=1
  fi
  if [[ "$command_line" == *"-rfbauth $VNC_PASSWORD"* ]]; then
    has_password_auth=1
  fi
  if [[ "$command_line" == *"-rfbport 5900"* ]]; then
    has_port=1
  fi
  if ss -ltn 2>/dev/null | grep -q ':5900'; then
    has_listener=1
  fi

  restart_vnc=0
  if [[ "$INTERACTIVE" -eq 1 && "$has_viewonly" -eq 1 ]] || [[ "$INTERACTIVE" -eq 0 && "$has_viewonly" -eq 0 ]]; then
    restart_vnc=1
  fi
  if [[ "$has_localhost" -ne 1 || "$has_password_auth" -ne 1 || "$has_port" -ne 1 || "$has_listener" -ne 1 ]]; then
    restart_vnc=1
  fi

  if [[ "$restart_vnc" -eq 1 ]]; then
    echo "[VMGPTChatInjector] Restarting x11vnc to apply the required settings."
    kill -TERM "$vnc_pid" 2>/dev/null || true
    for _ in $(seq 1 30); do
      kill -0 "$vnc_pid" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$vnc_pid" 2>/dev/null; then
      echo "[ERROR] Existing x11vnc process $vnc_pid did not stop; refusing to start a second server." >&2
      ps -o pid,ppid,sid,pgid,tty,stat,args -p "$vnc_pid" >&2 || true
      exit 1
    fi
    vnc_pid=""
  else
    echo "[VMGPTChatInjector] Reusing x11vnc process $vnc_pid."
  fi
fi

if [[ -z "$vnc_pid" ]]; then
  rm -f "$VNC_READY_FILE"
  vnc_args=(
    -display "$DISPLAY_ID"
    -localhost
    -no6
    -rfbport 5900
    -rfbauth "$VNC_PASSWORD"
    -forever
    -shared
    -noxdamage
    -flag "$VNC_READY_FILE"
    -o "$VNC_LOG"
  )

  if [[ "$INTERACTIVE" -eq 0 ]]; then
    vnc_args+=(-viewonly)
  fi

  echo "[VMGPTChatInjector] Starting x11vnc as a self-daemonizing process (view-only=$((1 - INTERACTIVE)))."
  if ! env -u WAYLAND_DISPLAY x11vnc "${vnc_args[@]}" -bg >/dev/null 2>&1; then
    echo "[ERROR] x11vnc failed to daemonize. Log: $VNC_LOG" >&2
    tail -60 "$VNC_LOG" 2>/dev/null || true
    exit 1
  fi
  vnc_started=1
fi

vnc_ready=0
for _ in $(seq 1 100); do
  current_vnc_pid="$(find_vnc || true)"
  if [[ -n "$current_vnc_pid" ]] && kill -0 "$current_vnc_pid" 2>/dev/null &&
     ss -ltn 2>/dev/null | grep -q ':5900'; then
    if [[ "$vnc_started" -eq 0 ]] || grep -qx 'PORT=5900' "$VNC_READY_FILE" 2>/dev/null; then
      vnc_pid="$current_vnc_pid"
      vnc_ready=1
      break
    fi
  fi
  sleep 0.2
done

if [[ "$vnc_ready" -ne 1 ]]; then
  echo "[ERROR] x11vnc did not remain alive and listen on port 5900. Log: $VNC_LOG" >&2
  echo "--- x11vnc processes ---" >&2
  pgrep -af 'x11vnc.*-display :99' >&2 || true
  echo "--- VNC listener ---" >&2
  ss -ltnp 2>&1 | grep ':5900' >&2 || true
  echo "--- x11vnc log ---" >&2
  tail -60 "$VNC_LOG" 2>/dev/null || true
  exit 1
fi

echo "$vnc_pid" > "$VNC_PID_FILE"

firefox_pid=""
while read -r candidate_pid; do
  [[ -r "/proc/$candidate_pid/cmdline" ]] || continue
  command_line="$(tr '\0' ' ' < "/proc/$candidate_pid/cmdline" 2>/dev/null || true)"
  if [[ "$command_line" == *"firefox"* && "$command_line" == *"$PROFILE"* ]]; then
    firefox_pid="$candidate_pid"
    break
  fi
done < <(pgrep -f 'firefox' || true)

if [[ -n "$firefox_pid" ]]; then
  echo "[VMGPTChatInjector] Reusing Firefox process $firefox_pid and its existing profile."
else
  echo "[VMGPTChatInjector] Starting Firefox ESR."
  nohup env -u WAYLAND_DISPLAY DISPLAY="$DISPLAY_ID" firefox-esr \
    --no-remote \
    --profile "$PROFILE" \
    "https://chatgpt.com/" >"$FIREFOX_LOG" 2>&1 &
  firefox_pid=$!
fi
echo "$firefox_pid" > "$FIREFOX_PID_FILE"

echo
echo "[VMGPTChatInjector] Guest is ready."
echo "Display:       $DISPLAY_ID ($SCREEN)"
echo "VNC:           127.0.0.1:5900"
echo "VNC mode:      $([[ "$INTERACTIVE" -eq 1 ]] && echo interactive || echo view-only)"
echo "Firefox PID:   $firefox_pid"
