# Tool.VMGPTChatInjector

Windows-hosted launcher for a dedicated Debian WSL2 Firefox session displayed through Xvfb and TigerVNC. It also provides a one-way local Prompt Injector for Windows agents that can execute a CLI command.

## Single interactive entrypoint

Run **VMGPTChatInjector.cmd** from the root of a Git clone. The menu is keyboard-navigated:

- **Up / Down**: move the selection.
- **Enter**: confirm the selected action.
- **Esc**: exit the menu.

| Menu option | Action |
|---|---|
| Pull latest main | Fast-forward local main from origin/main |
| Setup / Repair environment | Install/check Debian packages and create the VNC password if missing |
| Start (View Only) | Start Xvfb, authenticated localhost-only read-only VNC, Firefox, and TigerVNC Viewer |
| Start (Interactive) | Same startup, but allow mouse/keyboard input inside the guest display |
| Status | Show guest process and display status |
| Diagnostics | Show host/WSL details, guest OS, packages, processes, display geometry, VNC listener, font match, and recent logs |
| Stop Guest | Stop this tool's Firefox, VNC, and Xvfb processes |
| Configure Prompt Target | Calibrate the Guest ChatGPT composer coordinate |
| Start Local Injector Server | Start the Windows loopback server in the background |
| Stop Local Injector Server | Gracefully stop the local server |
| Local Injector Status | Query local server and target configuration status |
| Exit | Close the menu |

## Agent CLI: one-way Prompt injection

The Agent runs a local command on Windows. No ChatGPT MCP connection, Secure MCP Tunnel, Node.js, or additional runtime is required. The CLI and server use Windows PowerShell 5.1 and .NET Framework components already present on Windows.

### Start the local server

1. Start the Guest environment using **Start (View Only)**.
2. Calibrate the composer once using **Start (Interactive)** and then **Configure Prompt Target**.
3. Select **Start Local Injector Server**.

The server runs in the background and listens only on IPv4 loopback:

- Bind: 127.0.0.1
- Port: 17841
- Protocol: one JSON request per TCP connection
- Authentication: random local token stored under LocalAppData
- Prompt files/logs: none; the last Prompt remains temporarily in the Guest X11 clipboard until replaced

The local server can also be controlled from a terminal:

~~~powershell
.\vmgpt.cmd server start
.\vmgpt.cmd status
.\vmgpt.cmd server stop
~~~

### Agent invocation

The Agent should execute the repository's CLI and write the complete UTF-8 Prompt to standard input:

~~~text
W:\Tool.VMGPTChatInjector\vmgpt.cmd inject --stdin
~~~

The Agent must launch this process with redirected stdin and write UTF-8 bytes to that stream. Do not put Prompt text in command-line arguments.

For a manual PowerShell test, set the native pipeline encoding before piping Chinese text:

~~~powershell
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$prompt = @'
請分析這個 Unity 架構問題。
保留中文與多行格式。
'@
$prompt | .\vmgpt.cmd inject --stdin
~~~

Expected response:

~~~json
{
  "ok": true,
  "status": "paste_dispatched",
  "input_bytes": 68,
  "clipboard_written": true,
  "paste_key_sent": true,
  "submitted": false,
  "visually_verified": false
}
~~~

The exact byte count depends on the Prompt.

### CLI commands

| Command | Purpose |
|---|---|
| vmgpt.cmd server start | Start the hidden local server |
| vmgpt.cmd server stop | Gracefully stop the server |
| vmgpt.cmd status | Return server and target configuration status |
| vmgpt.cmd inject --stdin | Read one UTF-8 Prompt from stdin and paste it into the Guest composer |
| vmgpt.cmd help | Show CLI usage |

### Input contract

The single input operation:

1. Reads UTF-8 Prompt bytes from CLI stdin.
2. Sends one JSON request over the authenticated loopback TCP connection.
3. The server validates the target configuration and the 256 KiB maximum Prompt size.
4. The server forwards Prompt bytes to the Debian guest process through WSL stdin.
5. The guest writes those bytes to its X11 clipboard with xclip.
6. xdotool clicks the locally configured composer coordinate and sends Ctrl+V.
7. The CLI returns a dispatch acknowledgement.

Requests are handled sequentially by the local server. No parallel paste operations are started.

The acknowledgement confirms only that the clipboard write and paste-key dispatch completed. It does not verify the rendered text in the composer.

## Composer calibration

The target coordinate is machine-specific and is stored outside the repository at:

~~~text
%LOCALAPPDATA%\VMGPTChatInjector\input-target.json
~~~

To configure it:

1. Start the Guest using **Start (Interactive)**.
2. Choose **Configure Prompt Target**.
3. Switch to TigerVNC Viewer.
4. Move the pointer to the center of the ChatGPT message composer and click once.
5. Switch back to the console without moving the pointer.
6. Press Enter to save the Guest X11 coordinates.
7. Return to the menu and start **Start (View Only)** to restore read-only VNC access.

The configuration is fixed to the managed Xvfb display at 1366x768. The Agent cannot choose arbitrary click coordinates. xdotool can still send input to the Guest X display while the VNC viewer is view-only.

## Security and behavior boundaries

- The local server binds only to 127.0.0.1; it does not listen on LAN interfaces.
- A random token is required for local CLI requests. The token is stored under LocalAppData and is not committed.
- Prompt text is held in memory and streamed through stdin. It is not written to a file or log.
- The Guest X11 clipboard retains the last injected Prompt until another Guest application replaces the clipboard selection.
- The Guest X11 clipboard retains the last injected Prompt until another Guest application replaces the clipboard selection.
- The Windows clipboard is not used.
- Only the Guest X11 clipboard is used.
- The injector clicks only the configured composer coordinate.
- It sends Ctrl+V but never presses Enter or submits the Prompt.
- It does not create or switch conversations.
- It does not access browser DOM, accessibility APIs, screenshots, OCR, network traffic, or ChatGPT responses.
- Server logs contain lifecycle events and Prompt byte counts, not Prompt content.

This is operational isolation, not a security boundary against a compromised Windows user account or WSL guest. Any process running as the same Windows user that can read the local token can call the loopback server.

## Existing Guest environment

Requirements:

- Windows 11 with WSL2.
- A WSL distribution registered as Debian.
- TigerVNC Viewer installed on Windows.
- A Debian user account with sudo access.

First-time setup:

1. Clone this repository.
2. Run VMGPTChatInjector.cmd.
3. Choose Setup / Repair environment.

Setup installs:

- firefox-esr
- xvfb
- x11vnc
- xdotool
- xclip
- fonts-noto-cjk

If no VNC password file exists, setup prompts once to create ~/.vnc/passwd. The password remains inside the Debian home directory and is not stored in this repository.

## Guest runtime locations

| Item | Location |
|---|---|
| Firefox profile | ~/.local/share/chatgpt-firefox |
| VNC password | ~/.vnc/passwd |
| Guest PID files and logs | ~/.cache/vmgptchatinjector/ |
| X display | :99 |
| VNC endpoint | 127.0.0.1:5900 |

Existing Firefox profile data is preserved. Do not delete the profile if you want to retain the ChatGPT login.

## Troubleshooting

### Server does not start

Inspect:

~~~text
%LOCALAPPDATA%\VMGPTChatInjector\server.log
~~~

Confirm that port 17841 is not already occupied.

### Prompt target is not configured

Run the Guest in Interactive VNC mode and choose Configure Prompt Target.

### Guest input reports Firefox is not running

Start the Guest environment first and confirm the dedicated Firefox profile is open.

### Chinese text is corrupted

For a manual PowerShell pipeline test, set OutputEncoding to UTF-8 without BOM before piping into vmgpt.cmd.
