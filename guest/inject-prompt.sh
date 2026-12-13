#!/usr/bin/env bash
set -euo pipefail

DISPLAY_ID="$1"
TARGET_X="$2"
TARGET_Y="$3"

fail() {
  printf '[guest-input] %s\n' "$1" >&2
  exit 1
}

[[ "$DISPLAY_ID" == ":99" ]] || fail "Only the managed Xvfb display :99 is supported."
[[ "$TARGET_X" =~ ^[0-9]+$ ]] || fail "Invalid composer X coordinate."
[[ "$TARGET_Y" =~ ^[0-9]+$ ]] || fail "Invalid composer Y coordinate."

for command_name in xclip xdotool pgrep; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command is missing: $command_name"
done

geometry="$(DISPLAY="$DISPLAY_ID" xdotool getdisplaygeometry 2>/dev/null)" || fail "Cannot connect to X display $DISPLAY_ID."
read -r screen_width screen_height <<< "$geometry"
[[ "$screen_width" == "1366" && "$screen_height" == "768" ]] || fail "Unexpected X display geometry: $geometry."
(( TARGET_X < screen_width && TARGET_Y < screen_height )) || fail "Composer coordinate is outside the X display."

pgrep -af 'firefox-esr.*chatgpt-firefox' >/dev/null 2>&1 || fail "The dedicated Firefox profile is not running. Start the VMGPTChatInjector environment first."

# Prompt bytes are consumed directly from stdin. No prompt file, command-line
# argument, Windows clipboard, or persistent log is created. xclip remains the
# clipboard owner until another Guest application replaces the selection, so
# multi-target paste negotiation is not cut short by a one-request limit.
DISPLAY="$DISPLAY_ID" xclip -selection clipboard -i || fail "Unable to write the Guest X11 clipboard."

DISPLAY="$DISPLAY_ID" xdotool mousemove --sync "$TARGET_X" "$TARGET_Y" || fail "Unable to move the Guest pointer to the configured composer."
DISPLAY="$DISPLAY_ID" xdotool click --clearmodifiers 1 || fail "Unable to focus the configured composer."
sleep 0.15
DISPLAY="$DISPLAY_ID" xdotool key --clearmodifiers ctrl+v || fail "Unable to dispatch Ctrl+V to the Guest display."

printf '{"clipboard_written":true,"paste_key_sent":true,"submitted":false,"visually_verified":false}\n'
