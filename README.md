# Tool.VMGPTChatInjector

Windows-hosted launcher for a dedicated Debian WSL2 Firefox session displayed through Xvfb and TigerVNC.

## Single entrypoint

Run **`VMGPTChatInjector.cmd`** from the root of a Git clone. The menu is keyboard-navigated:

- **Up / Down**: move the selection.
- **Enter**: confirm the selected action.
- **Esc**: exit the menu.

| Menu option | Action |
|---|---|
| Pull latest main | Fast-forward local `main` from `origin/main` |
| Setup / Repair environment | Install/check Debian packages and create the VNC password if missing |
| Start (View Only) | Start Xvfb, authenticated localhost-only read-only VNC, Firefox, and TigerVNC Viewer |
| Start (Interactive) | Same startup, but allow mouse/keyboard input inside the guest display |
| Status | Show a short guest process and display status |
| Diagnostics | Show host/WSL details, guest OS, packages, processes, display geometry, VNC listener, font match, and recent logs |
| Stop | Stop this tool's Firefox, VNC, and Xvfb processes |
| Exit | Close the menu |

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

1. Resolves the Windows script path to an absolute Linux path using `wslpath -u -a` after normalizing Windows separators to forward slashes.
2. Starts or reuses the Debian WSL distribution.
3. Starts Xvfb at `:99` with a 1366x768x24 display if it is not already running.
4. Starts x11vnc with its native `-bg` daemonization so it survives the WSL command session; it binds to localhost port `5900`, uses password authentication, and is view-only by default.
5. Starts Firefox ESR with the persistent profile if it is not already running.
6. Resolves the existing Debian `~/.vnc/passwd` file through the WSL filesystem and passes its path to TigerVNC Viewer with `-passwd`, so the VNC password is not prompted on every launch.
7. Opens TigerVNC Viewer at `127.0.0.1:5900`.

TigerVNC Viewer reuses the existing Debian VNC password file, so it normally connects without another password prompt. If the WSL password file cannot be resolved from Windows, the launcher falls back to the normal interactive password prompt. The Firefox profile preserves the ChatGPT login between restarts.

Choose **Start (Interactive)** only when manual mouse/keyboard input inside the guest is required, such as initial login or account recovery. It does not control other Windows applications.

## Diagnostics

Choose **Diagnostics** from the menu to inspect:

- Windows PowerShell and WSL distribution state.
- Debian release and kernel.
- Required commands and installed package versions.
- Xvfb process and display geometry.
- x11vnc PID, parent/session/process-group IDs, access mode, readiness flag, and listening port.
- Firefox process and persistent profile.
- Traditional Chinese font resolution.
- Recent Xvfb, x11vnc, and Firefox logs.

When an action fails, the launcher prints the Windows-side exception, script paths, WSL status, registered distributions, and attempts to run the guest diagnostics script automatically. If path conversion itself fails, host-side details are still printed.

Diagnostic output includes process command lines and recent application logs. Review it before sharing externally.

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
- The VNC password file and browser profile are kept outside the repository.
- The Viewer reads the existing VNC password file through the WSL UNC filesystem; no plaintext password is passed as a command-line argument or copied into the repository.
- TigerVNC's VNC password file is obfuscated, not securely encrypted. Anyone who can read the file can recover the password, so keep its Debian permissions restricted and treat access to the Windows account/WSL filesystem as trusted.

This is operational isolation, not a security boundary against a compromised WSL guest. WSL2 retains its normal integration with the Windows host.

## Troubleshooting

### Viewer cannot connect

Choose **Diagnostics** in `VMGPTChatInjector.cmd`. Confirm that Xvfb is running and x11vnc is listening on localhost port 5900.

### x11vnc exits with a Wayland detection message

The launcher starts x11vnc with `WAYLAND_DISPLAY` removed from that process environment only. It uses x11vnc's native `-bg` daemonization rather than a shell-backgrounded `nohup` process, and waits for the `-flag` readiness file plus the listener before returning to Windows. This avoids the observed SIGHUP when the WSL command session ends. The `-no6` option keeps this localhost-only endpoint on IPv4, which is the address used by the Windows launcher.

### Chinese text appears as boxes or mojibake

Choose **Setup / Repair environment**, then in Debian run:

```bash
fc-cache -f
fc-match ':lang=zh-tw'
```

### Firefox is already running

The launcher reuses the existing process when its command line contains the dedicated profile path. It does not start a second Firefox instance against the same profile.
