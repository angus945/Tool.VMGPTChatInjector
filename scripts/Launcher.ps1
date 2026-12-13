[CmdletBinding()]
param(
    [ValidateSet("Setup", "Start", "Stop", "Status", "Diagnostics")]
    [string]$Action = "Start",

    [string]$Distro = "Debian",

    [switch]$Interactive,

    [switch]$NoViewer
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$guestScriptWindows = $null
$guestScriptWslInput = $null
$guestScriptLinux = $null
$wslExe = $null

function Write-Info {
    param([string]$Message)
    Write-Host "[VMGPTChatInjector] $Message"
}

function Write-OutputLines {
    param(
        [object[]]$Lines,
        [string]$Prefix = "  "
    )

    foreach ($line in $Lines) {
        Write-Host ($Prefix + [string]$line)
    }
}

function Get-ApplicationPath {
    param($CommandInfo)

    if ($null -eq $CommandInfo) {
        return $null
    }

    foreach ($propertyName in @("Source", "Path", "Definition")) {
        $property = $CommandInfo.PSObject.Properties[$propertyName]
        if ($null -ne $property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            return [string]$property.Value
        }
    }

    return $null
}

function Invoke-NativeCommand {
    param(
        [string]$FilePath,
        [string[]]$Arguments
    )

    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = @(& $FilePath @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }

    return [pscustomobject]@{
        Output   = $output
        ExitCode = $exitCode
    }
}

function Resolve-GuestScriptPath {
    param(
        [string]$WindowsPath,
        [string]$Distribution
    )

    $fullWindowsPath = [System.IO.Path]::GetFullPath($WindowsPath)
    $forwardSlashPath = $fullWindowsPath.Replace([char]92, [char]47)

    Write-Info "Windows script path : $fullWindowsPath"
    Write-Info "WSL conversion input: $forwardSlashPath"
    Write-Info "Conversion command  : wsl.exe -d $Distribution -- wslpath -u -a <path>"

    $conversion = Invoke-NativeCommand -FilePath $wslExe -Arguments @(
        "-d", $Distribution, "--", "wslpath", "-u", "-a", $forwardSlashPath
    )

    if ($conversion.ExitCode -ne 0) {
        Write-Host "[DIAGNOSTIC] wslpath output (exit code $($conversion.ExitCode)):" -ForegroundColor Yellow
        Write-OutputLines -Lines $conversion.Output
        throw "Windows-to-WSL path conversion failed."
    }

    $linuxPath = (($conversion.Output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine).Trim()
    if ([string]::IsNullOrWhiteSpace($linuxPath) -or -not $linuxPath.StartsWith("/")) {
        Write-Host "[DIAGNOSTIC] Unexpected wslpath result: '$linuxPath'" -ForegroundColor Yellow
        throw "wslpath did not return an absolute Linux path."
    }

    Write-Info "Resolved Linux path : $linuxPath"

    $fileCheck = Invoke-NativeCommand -FilePath $wslExe -Arguments @(
        "-d", $Distribution, "--", "test", "-f", $linuxPath
    )

    if ($fileCheck.ExitCode -ne 0) {
        Write-Host "[DIAGNOSTIC] Guest file check output (exit code $($fileCheck.ExitCode)):" -ForegroundColor Yellow
        Write-OutputLines -Lines $fileCheck.Output
        throw "The resolved script path does not exist inside Debian: $linuxPath"
    }

    return $linuxPath
}

function Resolve-GuestVncPasswordFile {
    param([string]$Distribution)

    Write-Info "Resolving the existing Debian VNC password file for TigerVNC Viewer."

    $conversion = Invoke-NativeCommand -FilePath $wslExe -Arguments @(
        "-d", $Distribution, "--", "bash", "-c", 'wslpath -w "$HOME/.vnc/passwd"'
    )

    if ($conversion.ExitCode -ne 0) {
        Write-Host "[WARNING] Could not resolve the Debian VNC password file (exit code $($conversion.ExitCode))." -ForegroundColor Yellow
        Write-OutputLines -Lines $conversion.Output
        return $null
    }

    $windowsPath = (($conversion.Output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine).Trim()
    if ([string]::IsNullOrWhiteSpace($windowsPath)) {
        Write-Host "[WARNING] wslpath returned an empty VNC password file path." -ForegroundColor Yellow
        return $null
    }

    if (-not (Test-Path -LiteralPath $windowsPath -PathType Leaf)) {
        Write-Host "[WARNING] VNC password file is not accessible from Windows: $windowsPath" -ForegroundColor Yellow
        return $null
    }

    Write-Info "Using the existing Debian VNC password file through the WSL filesystem."
    return $windowsPath
}

function Test-LocalTcpPort {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutMilliseconds = 500
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $asyncResult = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $asyncResult.AsyncWaitHandle.WaitOne($TimeoutMilliseconds)) {
            return $false
        }

        $client.EndConnect($asyncResult)
        return $true
    }
    catch {
        return $false
    }
    finally {
        $client.Close()
    }
}

function Find-TigerVncViewer {
    $candidates = @()

    $command = Get-Command "vncviewer.exe" -ErrorAction SilentlyContinue
    $commandPath = Get-ApplicationPath -CommandInfo $command
    if (-not [string]::IsNullOrWhiteSpace($commandPath)) {
        $candidates += $commandPath
    }

    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $candidates += (Join-Path (Join-Path $env:ProgramFiles "TigerVNC") "vncviewer.exe")
    }

    $programFilesX86 = [Environment]::GetEnvironmentVariable("ProgramFiles(x86)")
    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $candidates += (Join-Path (Join-Path $programFilesX86 "TigerVNC") "vncviewer.exe")
    }

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Write-HostDiagnostics {
    param([string]$FailureMessage)

    Write-Host ""
    Write-Host "========== HOST / WSL DIAGNOSTICS ==========" -ForegroundColor Yellow
    Write-Host "Failure            : $FailureMessage"
    Write-Host "Action             : $Action"
    Write-Host "Distribution       : $Distro"
    Write-Host "PowerShell         : $($PSVersionTable.PSVersion)"
    Write-Host "Launcher directory : $PSScriptRoot"

    if ($null -ne $guestScriptWindows) {
        Write-Host "Windows script     : $guestScriptWindows"
        if (Test-Path -LiteralPath $guestScriptWindows -PathType Leaf) {
            $item = Get-Item -LiteralPath $guestScriptWindows
            Write-Host "Windows file size  : $($item.Length) bytes"
            Write-Host "Windows file time  : $($item.LastWriteTime.ToString('o'))"
        }
    }
    if ($null -ne $guestScriptWslInput) {
        Write-Host "WSL path input     : $guestScriptWslInput"
    }
    if ($null -ne $guestScriptLinux) {
        Write-Host "Linux script       : $guestScriptLinux"
    }

    if (-not [string]::IsNullOrWhiteSpace($wslExe)) {
        Write-Host ""
        Write-Host "--- wsl.exe --list --verbose ---"
        $listResult = Invoke-NativeCommand -FilePath $wslExe -Arguments @("--list", "--verbose")
        Write-OutputLines -Lines $listResult.Output
        Write-Host "Exit code: $($listResult.ExitCode)"
    }

    Write-Host "============================================"
}

function Invoke-GuestDiagnostics {
    if ([string]::IsNullOrWhiteSpace($wslExe)) {
        return
    }

    $diagnosticScript = Join-Path $PSScriptRoot "diagnostics-guest.sh"
    if (-not (Test-Path -LiteralPath $diagnosticScript -PathType Leaf)) {
        Write-Host "[DIAGNOSTIC] Guest diagnostics script is missing: $diagnosticScript" -ForegroundColor Yellow
        return
    }

    try {
        Write-Host ""
        Write-Host "========== GUEST DIAGNOSTICS ==========" -ForegroundColor Yellow
        $linuxDiagnosticPath = Resolve-GuestScriptPath -WindowsPath $diagnosticScript -Distribution $Distro
        $diagnosticResult = Invoke-NativeCommand -FilePath $wslExe -Arguments @(
            "-d", $Distro, "--", "bash", $linuxDiagnosticPath
        )
        Write-OutputLines -Lines $diagnosticResult.Output -Prefix ""
        Write-Host "Guest diagnostics exit code: $($diagnosticResult.ExitCode)"
        Write-Host "======================================="
    }
    catch {
        Write-Host "[DIAGNOSTIC] Unable to run guest diagnostics: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

try {
    $wslCommand = Get-Command "wsl.exe" -ErrorAction Stop
    $wslExe = Get-ApplicationPath -CommandInfo $wslCommand
    if ([string]::IsNullOrWhiteSpace($wslExe)) {
        throw "Unable to resolve the path to wsl.exe."
    }

    $scriptNames = @{
        Setup       = "install-guest.sh"
        Start       = "start-guest.sh"
        Stop        = "stop-guest.sh"
        Status      = "status-guest.sh"
        Diagnostics = "diagnostics-guest.sh"
    }

    $guestScriptWindows = Join-Path $PSScriptRoot $scriptNames[$Action]
    if (-not (Test-Path -LiteralPath $guestScriptWindows -PathType Leaf)) {
        throw "Guest script not found on Windows: $guestScriptWindows"
    }

    $guestScriptWslInput = ([System.IO.Path]::GetFullPath($guestScriptWindows)).Replace([char]92, [char]47)
    $guestScriptLinux = Resolve-GuestScriptPath -WindowsPath $guestScriptWindows -Distribution $Distro

    $wslArguments = @("-d", $Distro, "--", "bash", $guestScriptLinux)
    if ($Action -eq "Start" -and $Interactive) {
        $wslArguments += "--interactive"
    }

    Write-Info "Distribution : $Distro"
    Write-Info "Action       : $Action"
    Write-Info "Command      : wsl.exe $($wslArguments -join ' ')"

    $guestResult = Invoke-NativeCommand -FilePath $wslExe -Arguments $wslArguments
    Write-OutputLines -Lines $guestResult.Output -Prefix ""

    if ($guestResult.ExitCode -ne 0) {
        throw "Guest action '$Action' failed with exit code $($guestResult.ExitCode)."
    }

    if ($Action -eq "Start" -and -not $NoViewer) {
        Write-Info "Waiting for localhost port 5900."
        $deadline = (Get-Date).AddSeconds(20)
        $connected = $false

        while ((Get-Date) -lt $deadline) {
            if (Test-LocalTcpPort -HostName "127.0.0.1" -Port 5900) {
                $connected = $true
                break
            }
            Start-Sleep -Milliseconds 300
        }

        if (-not $connected) {
            throw "x11vnc did not become reachable at 127.0.0.1:5900."
        }

        $viewer = Find-TigerVncViewer
        if ($null -eq $viewer) {
            Write-Warning "TigerVNC Viewer was not found. Open it manually and connect to 127.0.0.1:5900."
        }
        else {
            Write-Info "Opening TigerVNC Viewer at 127.0.0.1:5900."
            $passwordFile = Resolve-GuestVncPasswordFile -Distribution $Distro

            if ([string]::IsNullOrWhiteSpace($passwordFile)) {
                Write-Warning "Viewer will ask for the VNC password because the existing password file is not accessible."
                Start-Process -FilePath $viewer -ArgumentList "127.0.0.1:5900"
            }
            else {
                $quotedPasswordFile = '"' + $passwordFile + '"'
                $viewerArguments = "-passwd $quotedPasswordFile 127.0.0.1:5900"
                Write-Info "TigerVNC Viewer will authenticate using the existing password file (password value is not passed on the command line)."
                Start-Process -FilePath $viewer -ArgumentList $viewerArguments
            }
        }
    }

    exit 0
}
catch {
    $failureMessage = $_.Exception.Message
    Write-Host "[ERROR] $failureMessage" -ForegroundColor Red
    Write-Host "[ERROR] Exception type: $($_.Exception.GetType().FullName)" -ForegroundColor Red
    Write-Host "[ERROR] Script stack: $($_.ScriptStackTrace)" -ForegroundColor DarkYellow

    Write-HostDiagnostics -FailureMessage $failureMessage

    if ($Action -ne "Diagnostics") {
        Invoke-GuestDiagnostics
    }

    exit 1
}
