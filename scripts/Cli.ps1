[CmdletBinding()]
param(
    [string]$Distro = "Debian"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Port = 17841
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$LocalRoot = Join-Path $env:LOCALAPPDATA "VMGPTChatInjector"
$TokenPath = Join-Path $LocalRoot "server.token"
$ServerScript = Join-Path $PSScriptRoot "Server.ps1"
$LauncherScript = Join-Path $PSScriptRoot "Launcher.ps1"
$ConfigureScript = Join-Path $PSScriptRoot "Configure-InputTarget.ps1"
$PowerShellExe = Join-Path $PSHOME "powershell.exe"

function Write-JsonLine {
    param([object]$Value)
    $json = ConvertTo-Json -InputObject $Value -Depth 8 -Compress
    [Console]::Out.WriteLine($json)
}

function Get-Token {
    if (-not (Test-Path -LiteralPath $TokenPath -PathType Leaf)) {
        throw "Local server token is missing. Start the server first."
    }
    $token = [System.IO.File]::ReadAllText($TokenPath, $Utf8).Trim()
    if ($token -notmatch '^[0-9a-f]{64}$') {
        throw "Local server token file is invalid. Remove %LOCALAPPDATA%\VMGPTChatInjector\server.token and restart the local server."
    }
    return $token
}

function Invoke-ServerRequest {
    param([object]$Request)

    $Request["token"] = Get-Token
    $json = ConvertTo-Json -InputObject $Request -Depth 8 -Compress
    $bytes = $Utf8.GetBytes($json + [Environment]::NewLine)
    $client = New-Object System.Net.Sockets.TcpClient

    try {
        $client.ReceiveTimeout = 45000
        $client.SendTimeout = 15000
        $client.Connect("127.0.0.1", $Port)
        $stream = $client.GetStream()
        $stream.ReadTimeout = 45000
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()

        $reader = New-Object System.IO.StreamReader($stream, $Utf8, $false, 4096, $true)
        try { $line = $reader.ReadLine() } finally { $reader.Dispose() }

        if ([string]::IsNullOrWhiteSpace($line)) {
            throw "Local server closed the connection without a response."
        }
        return ($line | ConvertFrom-Json)
    }
    finally {
        $client.Close()
    }
}

function Test-ServerPort {
    if (-not (Test-Path -LiteralPath $TokenPath -PathType Leaf)) {
        return $false
    }

    try {
        $response = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
        return ($response.ok -eq $true -and $response.server -eq "running")
    }
    catch {
        return $false
    }
}

function Start-LocalServer {
    param([switch]$Quiet)

    [void][System.IO.Directory]::CreateDirectory($LocalRoot)

    if (Test-ServerPort) {
        $existing = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
        if (-not $Quiet) { Write-JsonLine $existing }
        return $true
    }

    if (-not (Test-Path -LiteralPath $ServerScript -PathType Leaf)) {
        throw "Server script is missing: $ServerScript"
    }

    $arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $ServerScript + '" -Mode Run'
    $process = Start-Process -FilePath $PowerShellExe -ArgumentList $arguments -WindowStyle Hidden -PassThru

    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        Start-Sleep -Milliseconds 250
        if (Test-ServerPort) {
            $status = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
            if (-not $Quiet) { Write-JsonLine $status }
            return $true
        }
        if ($process.HasExited) { break }
    }

    $logPath = Join-Path $LocalRoot "server.log"
    $logTail = ""
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        $logTail = (Get-Content -LiteralPath $logPath -Tail 20 -ErrorAction SilentlyContinue) -join [Environment]::NewLine
    }
    throw "Local server did not start. $logTail"
}

function Stop-LocalServer {
    param([switch]$Quiet)

    if (-not (Test-ServerPort)) {
        $stalePidPath = Join-Path $LocalRoot "server.pid"
        if (Test-Path -LiteralPath $stalePidPath -PathType Leaf) {
            $stalePid = 0
            [void][int]::TryParse([System.IO.File]::ReadAllText($stalePidPath, $Utf8).Trim(), [ref]$stalePid)
            $staleProcess = $null
            if ($stalePid -gt 0) {
                $staleProcess = Get-Process -Id $stalePid -ErrorAction SilentlyContinue
            }
            if ($null -eq $staleProcess) {
                Remove-Item -LiteralPath $stalePidPath -Force
            }
        }

        if (-not $Quiet) {
            Write-JsonLine ([ordered]@{ ok = $true; server = "stopped"; status = "already_stopped" })
        }
        return $true
    }

    $response = Invoke-ServerRequest -Request ([ordered]@{ command = "shutdown" })
    if (-not $Quiet) { Write-JsonLine $response }

    $pidPath = Join-Path $LocalRoot "server.pid"
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        Start-Sleep -Milliseconds 250
        if (-not (Test-Path -LiteralPath $pidPath -PathType Leaf)) {
            return $true
        }
    }

    throw "Shutdown was requested, but the server process did not remove its PID file."
}

function Read-StandardInputText {
    $inputStream = [Console]::OpenStandardInput()
    $memory = New-Object System.IO.MemoryStream
    $buffer = New-Object byte[] 8192
    $maxBytes = 262144
    try {
        while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if (($memory.Length + $read) -gt $maxBytes) {
                throw "Prompt exceeds the 256 KiB UTF-8 input limit."
            }
            $memory.Write($buffer, 0, $read)
        }

        $bytes = $memory.ToArray()
        $offset = 0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
            $offset = 3
        }

        $encoding = [System.Text.UTF8Encoding]::new($false, $true)
        return $encoding.GetString($bytes, $offset, $bytes.Length - $offset)
    }
    finally {
        $memory.Dispose()
        $inputStream.Dispose()
    }
}

function Invoke-ChildPowerShell {
    param(
        [string]$ScriptPath,
        [string[]]$Arguments
    )

    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        throw "Required script is missing: $ScriptPath"
    }

    $childArguments = @(
        "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", $ScriptPath
    ) + $Arguments

    & $PowerShellExe @childArguments | Out-Host
    return [int]$LASTEXITCODE
}

function Invoke-LauncherAction {
    param(
        [ValidateSet("Setup", "Start", "Stop", "Status", "Diagnostics")]
        [string]$Action,
        [switch]$Interactive
    )

    $childArguments = @("-Action", $Action, "-Distro", $Distro)
    if ($Interactive) { $childArguments += "-Interactive" }
    return (Invoke-ChildPowerShell -ScriptPath $LauncherScript -Arguments $childArguments)
}

function Invoke-ConfigureTarget {
    param([ValidateSet("Begin", "Capture")][string]$Stage)

    return (Invoke-ChildPowerShell -ScriptPath $ConfigureScript -Arguments @(
        "-Distro", $Distro, "-Stage", $Stage
    ))
}

function Invoke-GuestSetup {
    $guestScriptWindows = Join-Path $PSScriptRoot "install-guest.sh"
    if (-not (Test-Path -LiteralPath $guestScriptWindows -PathType Leaf)) {
        throw "Guest setup script is missing: $guestScriptWindows"
    }

    $wslCommand = Get-Command "wsl.exe" -ErrorAction Stop
    $forwardPath = ([System.IO.Path]::GetFullPath($guestScriptWindows)).Replace([char]92, [char]47)
    $pathOutput = @(& $wslCommand.Source -d $Distro -- wslpath -u -a $forwardPath 2>&1)
    $pathExitCode = $LASTEXITCODE
    if ($pathExitCode -ne 0) {
        throw "Unable to resolve Guest setup script path: $($pathOutput -join ' ')"
    }

    $linuxPath = ($pathOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    $linuxPath = $linuxPath.Trim()
    if (-not $linuxPath.StartsWith("/")) {
        throw "wslpath returned an invalid Guest setup script path: $linuxPath"
    }

    Write-Host "[VMGPTChatInjector] Running Debian setup. sudo may request your Debian password."
    & $wslCommand.Source -d $Distro -- bash $linuxPath
    return [int]$LASTEXITCODE
}

function Get-InputTargetConfiguration {
    $configPath = Join-Path $LocalRoot "input-target.json"
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw "Prompt target is not configured. Run configure calibrate --begin, place the Guest pointer over the composer, then run configure calibrate --capture."
    }

    try {
        $raw = [System.IO.File]::ReadAllText($configPath, $Utf8)
        $config = $raw | ConvertFrom-Json
    }
    catch {
        throw "Unable to read Prompt target configuration: $($_.Exception.Message)"
    }

    if ($null -eq $config -or $config.schemaVersion -ne 1 -or $config.configured -ne $true) {
        throw "Prompt target configuration is incomplete or unsupported."
    }

    $distribution = [string]$config.distribution
    if ([string]::IsNullOrWhiteSpace($distribution) -or $distribution -notmatch '^[A-Za-z0-9._-]{1,64}$') {
        throw "Prompt target distribution name is invalid."
    }
    if ($distribution -ne $Distro -or [string]$config.display -ne ":99") {
        throw "Prompt target distribution or display does not match this CLI instance."
    }
    if ([int]$config.resolution.width -ne 1366 -or [int]$config.resolution.height -ne 768) {
        throw "Prompt target resolution must match the managed 1366x768 display."
    }
    if ($null -eq $config.composer) {
        throw "Composer target is not configured."
    }

    $xText = [string]$config.composer.x
    $yText = [string]$config.composer.y
    if ($xText -notmatch '^[0-9]+$' -or $yText -notmatch '^[0-9]+$') {
        throw "Composer X/Y coordinates are not configured."
    }

    $x = [int]$xText
    $y = [int]$yText
    if ($x -lt 0 -or $x -ge 1366 -or $y -lt 0 -or $y -ge 768) {
        throw "Composer coordinates are outside the managed 1366x768 display."
    }

    $maxBytes = [int]$config.maxPromptBytes
    if ($maxBytes -lt 1 -or $maxBytes -gt 262144) {
        throw "Configured Prompt size limit is invalid."
    }

    return [pscustomobject]@{
        Path = $configPath
        Distribution = $distribution
        Display = ":99"
        X = $x
        Y = $y
        MaxPromptBytes = $maxBytes
    }
}

function Invoke-ConfigureSetup {
    $exitCode = Invoke-GuestSetup
    if ($exitCode -ne 0) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "setup_failed"
            exit_code = $exitCode
        })
        exit 1
    }

    Write-JsonLine ([ordered]@{
        ok = $true
        status = "setup_complete"
        distribution = $Distro
    })
    exit 0
}

function Invoke-ConfigureCalibrationBegin {
    $null = Stop-LocalServer -Quiet
    $exitCode = Invoke-LauncherAction -Action "Start" -Interactive
    if ($exitCode -ne 0) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "calibration_begin_failed"
            stage = "guest_start"
            exit_code = $exitCode
        })
        exit 1
    }

    $exitCode = Invoke-ConfigureTarget -Stage "Begin"
    if ($exitCode -ne 0) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "calibration_begin_failed"
            stage = "target_check"
            exit_code = $exitCode
        })
        exit 1
    }

    Write-JsonLine ([ordered]@{
        ok = $true
        status = "awaiting_manual_calibration"
        next_step = "Move the Guest pointer to the center of the ChatGPT composer, click once, return to this terminal without moving the Guest pointer, then run configure calibrate --capture."
        display = ":99"
        resolution = "1366x768"
    })
    exit 0
}

function Invoke-ConfigureCalibrationCapture {
    $exitCode = Invoke-ConfigureTarget -Stage "Capture"
    if ($exitCode -ne 0) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "calibration_capture_failed"
            exit_code = $exitCode
        })
        exit 1
    }

    $config = Get-InputTargetConfiguration
    Write-JsonLine ([ordered]@{
        ok = $true
        status = "configured"
        distribution = $config.Distribution
        display = $config.Display
        resolution = "1366x768"
        composer = [ordered]@{ x = $config.X; y = $config.Y }
        config_path = $config.Path
    })
    exit 0
}

function Invoke-Start {
    try {
        $config = Get-InputTargetConfiguration
    }
    catch {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "needs_configuration"
            error = $_.Exception.Message
            next_commands = @(
                "vmgpt.cmd configure setup",
                "vmgpt.cmd configure calibrate --begin",
                "vmgpt.cmd configure calibrate --capture"
            )
        })
        exit 1
    }

    $guestExitCode = Invoke-LauncherAction -Action "Start"
    if ($guestExitCode -ne 0) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "guest_start_failed"
            exit_code = $guestExitCode
        })
        exit 1
    }

    try {
        $null = Start-LocalServer -Quiet
    }
    catch {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "server_start_failed"
            guest = "running"
            error = $_.Exception.Message
        })
        exit 1
    }

    Write-JsonLine ([ordered]@{
        ok = $true
        status = "ready"
        guest = "running"
        vnc_mode = "view-only"
        server = "running"
        bind = "127.0.0.1"
        port = $Port
        composer = [ordered]@{ x = $config.X; y = $config.Y }
    })
    exit 0
}

function Invoke-Stop {
    $serverStopped = $true
    $serverError = $null
    try {
        $null = Stop-LocalServer -Quiet
    }
    catch {
        $serverStopped = $false
        $serverError = $_.Exception.Message
    }

    $guestExitCode = Invoke-LauncherAction -Action "Stop"
    if ($guestExitCode -ne 0 -or -not $serverStopped) {
        Write-JsonLine ([ordered]@{
            ok = $false
            status = "stop_failed"
            server_stopped = $serverStopped
            guest_exit_code = $guestExitCode
            server_error = $serverError
        })
        exit 1
    }

    Write-JsonLine ([ordered]@{
        ok = $true
        status = "stopped"
        server = "stopped"
        guest = "stopped"
    })
    exit 0
}

function Show-Help {
    @"
VMGPTChatInjector CLI

  vmgpt.cmd configure setup
  vmgpt.cmd configure calibrate --begin
  vmgpt.cmd configure calibrate --capture
  vmgpt.cmd configure status
  vmgpt.cmd start
  vmgpt.cmd stop
  vmgpt.cmd server start
  vmgpt.cmd server stop
  vmgpt.cmd status
  vmgpt.cmd inject --stdin

Calibration is split into begin/capture so an Agent can start the Guest,
wait for the user to position the Guest pointer, then capture coordinates.
Inject reads UTF-8 Prompt text from stdin, never accepts Prompt text as an
argument, never presses Enter, and never reads replies.
"@ | Write-Host
}

try {
    $cliArguments = @($args)
    if ($cliArguments.Count -eq 0 -or $cliArguments[0] -in @("help", "--help", "-h")) {
        Show-Help
        exit 0
    }

    $command = [string]$cliArguments[0]
    switch ($command) {
        "configure" {
            if ($cliArguments.Count -lt 2) {
                throw "Usage: vmgpt.cmd configure setup|calibrate --begin|--capture|status"
            }

            switch ([string]$cliArguments[1]) {
                "setup" {
                    if ($cliArguments.Count -ne 2) { throw "Usage: vmgpt.cmd configure setup" }
                    Invoke-ConfigureSetup
                }
                "calibrate" {
                    if ($cliArguments.Count -ne 3) {
                        throw "Usage: vmgpt.cmd configure calibrate --begin|--capture"
                    }
                    switch ([string]$cliArguments[2]) {
                        "--begin" { Invoke-ConfigureCalibrationBegin }
                        "--capture" { Invoke-ConfigureCalibrationCapture }
                        default { throw "Unknown calibration stage: $($cliArguments[2])" }
                    }
                }
                "status" {
                    if ($cliArguments.Count -ne 2) { throw "Usage: vmgpt.cmd configure status" }
                    try {
                        $config = Get-InputTargetConfiguration
                        Write-JsonLine ([ordered]@{
                            ok = $true
                            status = "configured"
                            distribution = $config.Distribution
                            display = $config.Display
                            resolution = "1366x768"
                            composer = [ordered]@{ x = $config.X; y = $config.Y }
                            config_path = $config.Path
                        })
                        exit 0
                    }
                    catch {
                        Write-JsonLine ([ordered]@{
                            ok = $false
                            status = "needs_configuration"
                            error = $_.Exception.Message
                        })
                        exit 1
                    }
                }
                default {
                    throw "Unknown configure action: $($cliArguments[1])"
                }
            }
        }
        "start" {
            if ($cliArguments.Count -ne 1) { throw "Usage: vmgpt.cmd start" }
            Invoke-Start
        }
        "stop" {
            if ($cliArguments.Count -ne 1) { throw "Usage: vmgpt.cmd stop" }
            Invoke-Stop
        }
        "server" {
            if ($cliArguments.Count -ne 2) { throw "Usage: vmgpt.cmd server start|stop" }
            switch ([string]$cliArguments[1]) {
                "start" {
                    $null = Start-LocalServer
                    exit 0
                }
                "stop" {
                    $null = Stop-LocalServer
                    exit 0
                }
                default {
                    throw "Unknown server action: $($cliArguments[1])"
                }
            }
        }
        "status" {
            if (-not (Test-ServerPort)) {
                Write-JsonLine ([ordered]@{
                    ok = $false
                    server = "stopped"
                    status = "unavailable"
                })
                exit 1
            }

            $response = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
            Write-JsonLine $response
            if ($response.ok -ne $true) { exit 1 }
            exit 0
        }
        "inject" {
            if ($cliArguments.Count -ne 2 -or $cliArguments[1] -ne "--stdin") {
                throw "Usage: vmgpt.cmd inject --stdin"
            }
            $promptText = Read-StandardInputText
            $response = Invoke-ServerRequest -Request ([ordered]@{
                command = "inject"
                text = $promptText
            })
            Write-JsonLine $response
            if ($response.ok -ne $true) { exit 1 }
            exit 0
        }
        default {
            throw "Unknown command: $command. Run vmgpt.cmd help."
        }
    }
}
catch {
    Write-JsonLine ([ordered]@{
        ok = $false
        status = "cli_error"
        error = $_.Exception.Message
    })
    [Console]::Error.WriteLine("[VMGPTChatInjector] " + $_.Exception.Message)
    exit 1
}
