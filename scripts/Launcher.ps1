[CmdletBinding()]
param(
    [ValidateSet("Setup", "Start", "Stop", "Status")]
    [string]$Action = "Start",

    [string]$Distro = "Debian",

    [switch]$Interactive,

    [switch]$NoViewer
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[VMGPTChatInjector] $Message"
}

function Get-ApplicationPath {
    param($CommandInfo)

    if ($null -eq $CommandInfo) {
        return $null
    }

    $pathProperty = $CommandInfo.PSObject.Properties["Path"]
    if ($null -ne $pathProperty -and -not [string]::IsNullOrWhiteSpace([string]$pathProperty.Value)) {
        return [string]$pathProperty.Value
    }

    $definitionProperty = $CommandInfo.PSObject.Properties["Definition"]
    if ($null -ne $definitionProperty -and -not [string]::IsNullOrWhiteSpace([string]$definitionProperty.Value)) {
        return [string]$definitionProperty.Value
    }

    return $null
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
        $candidates += (Join-Path $env:ProgramFiles "TigerVNC\vncviewer.exe")
    }

    $programFilesX86 = [Environment]::GetEnvironmentVariable("ProgramFiles(x86)")
    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $candidates += (Join-Path $programFilesX86 "TigerVNC\vncviewer.exe")
    }

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

try {
    $wslCommand = Get-Command "wsl.exe" -ErrorAction Stop
    $wslExe = Get-ApplicationPath -CommandInfo $wslCommand
    if ([string]::IsNullOrWhiteSpace($wslExe)) {
        throw "Unable to resolve the path to wsl.exe."
    }

    $scriptNames = @{
        Setup  = "install-guest.sh"
        Start  = "start-guest.sh"
        Stop   = "stop-guest.sh"
        Status = "status-guest.sh"
    }

    $guestScript = Join-Path $PSScriptRoot $scriptNames[$Action]
    if (-not (Test-Path -LiteralPath $guestScript -PathType Leaf)) {
        throw "Guest script not found: $guestScript"
    }

    Write-Info "Resolving script path for WSL distribution '$Distro'."
    $pathOutput = & $wslExe -d $Distro -- wslpath -a $guestScript 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Unable to access WSL distribution '$Distro'. Install/register Debian first. Details: $($pathOutput -join ' ')"
    }

    $linuxScript = (($pathOutput | Out-String).Trim())
    if ([string]::IsNullOrWhiteSpace($linuxScript)) {
        throw "wslpath returned an empty guest script path."
    }

    $wslArguments = @("-d", $Distro, "--", "bash", $linuxScript)
    if ($Action -eq "Start" -and $Interactive) {
        $wslArguments += "--interactive"
    }

    Write-Info "Running guest action '$Action'."
    & $wslExe @wslArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Guest action '$Action' failed with exit code $LASTEXITCODE."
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
            throw "x11vnc did not become reachable at 127.0.0.1:5900. Run VMGPTChatInjector.cmd and choose Status for diagnostics."
        }

        $viewer = Find-TigerVncViewer
        if ($null -eq $viewer) {
            Write-Warning "TigerVNC Viewer was not found. Open it manually and connect to 127.0.0.1:5900."
        }
        else {
            Write-Info "Opening TigerVNC Viewer at 127.0.0.1:5900."
            Start-Process -FilePath $viewer -ArgumentList "127.0.0.1:5900"
        }
    }

    exit 0
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
