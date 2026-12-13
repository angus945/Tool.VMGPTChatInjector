#!/usr/bin/env bash
set -euo pipefail

packages=(
  firefox-esr
  xvfb
  x11vnc
  xdotool
  xclip
  fonts-noto-cjk
)

echo "[VMGPTChatInjector] Updating Debian package indexes."
sudo apt-get update

echo "[VMGPTChatInjector] Installing required packages."
sudo apt-get install -y "${packages[@]}"

mkdir -p "$HOME/.vnc"
mkdir -p "$HOME/.cache/vmgptchatinjector"
mkdir -p "$HOME/.local/share/chatgpt-firefox"

if [[ ! -s "$HOME/.vnc/passwd" ]]; then
  echo
  echo "Create a VNC password. It will be stored in your Debian home directory."
  x11vnc -storepasswd
fi

if [[ ! -s "$HOME/.vnc/passwd" ]]; then
  echo "[ERROR] VNC password file was not created."
  exit 1
fi

chmod 700 "$HOME/.vnc"
chmod 600 "$HOME/.vnc/passwd"

if command -v fc-cache >/dev/null 2>&1; then
  fc-cache -f >/dev/null
fi

echo
echo "[VMGPTChatInjector] Setup complete."
echo "Firefox profile: $HOME/.local/share/chatgpt-firefox"
echo "VNC password:    $HOME/.vnc/passwd"
echo "VNC endpoint:    127.0.0.1:5900"
