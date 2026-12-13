# Tool.VMGPTChatInjector

Windows-hosted launcher for a dedicated Debian WSL2 Firefox session displayed through Xvfb and TigerVNC.

## Single entrypoint

Run **`VMGPTChatInjector.cmd`** from the root of a Git clone. It opens one menu for all operations:

| Menu option | Action |
|---|---|
| Pull latest main | Fast-forward local `main` from `origin/main` |
| Setup / Repair environment | Install/check Debian packages and create the VNC password if missing |
| Start (View Only) | Start Xvfb, authenticated localhost-only read-only VNC, Firefox, and TigerVNC Viewer |
| Start (Interactive) | Same startup, but allow mouse/keyboard input inside the guest display |
| Status | Show guest process and display status |
| Stop | Stop this tool's Firefox, VNC, and Xvfb processes |
| Exit | Close the menu |

The previous individual Setup/Start/Status/Stop CMD files have been consolidated into this single entrypoint.

## Pull safety

The Pull option:

- Requires Git for Windows and a Git clone of this repository.
- Requires the current local branch to be `main`.
- Verifies that `origin` points to `angus945/Tool.VMGPTChatInjector`.
- Refuses to pull when tracked changes or untracked files are present.
- Runs `git pull --ff-only origin main`; it never creates a merge commit or force-overwrites local work.
- Reloads the menu from the updated files after a successful pull.

If Pull is blocked, inspect and commit or safely move local changes before retrying. Do not use a force pull to bypass the check.

## Requirements

- Windows 11 with WSL2.
- A WSL distribution registered as `Debian`.
- Git for Windows (for Pull).
- TigerVNC Viewer installed on Windows.
- A Debian user account with `sudo` access.

Install Debian if needed (run in PowerShell):

```powershell
wsl --install --web-download -d Debian
```

## First-time setup

1. Clone the repository:

   ```powershell
   git clone https://github.com/angus945/Tool.VMGPTChatInjector.git
   cd Tool.VMGPTChatInjector
   ```

2. Run `VMGPTChatInjector.cmd`.
3. Choose **Setup / Repair environment**.

Setup installs:

- `firefox-esr`
- `xvfb`
- `x11vnc`
- `xdotool`
- `xclip`
- `fonts-noto-cjk`

If no VNC password file exists, setup prompts once to create `~/.vnc/passwd`. The password remains inside the Debian home directory and is not stored in this repository.

## Starting the environment

Choose **Start (View Only)** in the menu.

The launcher:

1. Starts or reuses the Debian WSL distribution.
2. Starts Xvfb at `:99` with a 1366x768x24 display if it is not already running.
3. Ensures x11vnc is bound to localhost port `5900`, authenticated, and view-only.
4. Starts Firefox ESR with the persistent profile if it is not already running.
5. Opens TigerVNC Viewer at `127.0.0.1:5900`.

TigerVNC Viewer prompts for the VNC password when it connects. The Firefox profile preserves the ChatGPT login between restarts.

Choose **Start (Interactive)** only when manual mouse/keyboard input inside the guest is required, such as initial login or account recovery. It does not control other Windows applications.

## Runtime locations in Debian

| Item | Location |
|---|---|
| Firefox profile | `~/.local/share/chatgpt-firefox` |
| VNC password | `~/.vnc/passwd` |
| PID files and logs | `~/.cache/vmgptchatinjector/` |
| X display | `:99` |
| VNC endpoint | `127.0.0.1:5900` |

Existing profile data is preserved. Do not delete the Firefox profile if you want to retain the ChatGPT login.

## Security and behavior boundaries

- x11vnc binds to localhost only.
- VNC authentication is enabled.
- View-only mode is the default.
- The Xvfb display is separate from the Windows desktop and clipboard.
- The launcher does not access browser DOM or accessibility APIs.
- No OCR, response extraction, network interception, or automatic prompt submission is implemented.
- The VNC password and browser profile are kept outside the repository.

This is operational isolation, not a security boundary against a compromised WSL guest. WSL2 retains its normal integration with the Windows host.

## Troubleshooting

### Viewer cannot connect

Choose **Status** in `VMGPTChatInjector.cmd`. Confirm that Xvfb is running and x11vnc is listening on localhost port 5900.

### x11vnc exits with a Wayland detection message

The launcher starts x11vnc with `WAYLAND_DISPLAY` removed from that process environment only. This is required because WSLg may export a Wayland variable even when x11vnc is serving the independent Xvfb display.

### Chinese text appears as boxes or mojibake

Choose **Setup / Repair environment**, then in Debian run:

```bash
fc-cache -f
fc-match ':lang=zh-tw'
```

### Firefox is already running

The launcher reuses the existing process when its command line contains the dedicated profile path. It does not start a second Firefox instance against the same profile.
