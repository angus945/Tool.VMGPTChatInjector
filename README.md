# Tool.VMGPTChatInjector

Windows-hosted launcher for a dedicated Debian WSL2 Firefox session displayed through Xvfb and TigerVNC.

## Current scope

This initial version automates environment setup and startup:

- Starts an Xvfb display at `:99` (1366x768x24).
- Starts `x11vnc` on localhost port `5900`.
- Uses VNC password authentication and **view-only mode by default**.
- Launches Firefox ESR with the persistent profile at `~/.local/share/chatgpt-firefox`.
- Opens TigerVNC Viewer on Windows at `127.0.0.1:5900`.

It does not inspect the ChatGPT page, DOM, accessibility tree, browser traffic, or response text. It does not OCR the screen or automatically submit prompts.

Prompt-file transport and paste automation are intentionally not included in this bootstrap commit. They should be added after the isolated browser session has been verified.

## Requirements

- Windows 11 with WSL2.
- A WSL distribution registered as `Debian`.
- TigerVNC Viewer installed on Windows.
- A Debian user account with `sudo` access.

Install Debian if needed (run in PowerShell):

```powershell
wsl --install --web-download -d Debian
```

## First-time setup

Run:

```text
Setup-VMGPTChatInjector.cmd
```

The setup command installs the required Debian packages:

- `firefox-esr`
- `xvfb`
- `x11vnc`
- `xdotool`
- `xclip`
- `fonts-noto-cjk`

If no VNC password file exists, setup prompts once to create `~/.vnc/passwd`. The password remains inside the Debian home directory and is not stored in this repository.

## Start with one click

Run:

```text
Start-VMGPTChatInjector.cmd
```

The launcher:

1. Starts or reuses the Debian WSL distribution.
2. Starts Xvfb if it is not already running.
3. Ensures x11vnc is running in view-only mode.
4. Starts Firefox ESR with the persistent profile if it is not already running.
5. Waits for localhost port 5900.
6. Opens TigerVNC Viewer and connects to `127.0.0.1:5900`.

TigerVNC Viewer prompts for the VNC password when it connects. The Firefox profile preserves the ChatGPT login between restarts.

### Interactive VNC mode

The default VNC session is view-only. To temporarily allow mouse and keyboard input inside the guest display (for login recovery or manual browser interaction), run:

```powershell
Start-VMGPTChatInjector.cmd -Interactive
```

This only enables interaction with the guest X display through TigerVNC. It does not control other Windows applications.

## Other commands

| Command | Purpose |
|---|---|
| `Setup-VMGPTChatInjector.cmd` | Install/check Debian dependencies and create the VNC password if missing |
| `Start-VMGPTChatInjector.cmd` | Start the guest display and browser, then open TigerVNC |
| `Start-VMGPTChatInjector.cmd -Interactive` | Start with interactive VNC control |
| `Status-VMGPTChatInjector.cmd` | Show guest process and display status |
| `Stop-VMGPTChatInjector.cmd` | Stop this tool's Firefox, VNC, and Xvfb processes |

Stopping this tool does not run `wsl --shutdown` and does not stop other WSL distributions.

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

Run:

```powershell
Status-VMGPTChatInjector.cmd
```

Confirm that Xvfb is running and x11vnc is listening on localhost port 5900.

### x11vnc exits with a Wayland detection message

The launcher starts x11vnc with `WAYLAND_DISPLAY` removed from that process environment only. This is required because WSLg may export a Wayland variable even when x11vnc is serving the independent Xvfb display.

### Chinese text appears as boxes or mojibake

Run setup again, then in Debian:

```bash
fc-cache -f
fc-match ':lang=zh-tw'
```

### Firefox is already running

The launcher reuses the existing process when its command line contains the dedicated profile path. It does not start a second Firefox instance against the same profile.
