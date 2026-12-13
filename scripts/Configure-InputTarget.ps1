[CmdletBinding()]
param(
    [string]$Distro = "Debian"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Invoke-WslCapture {
    param([string[]]$Arguments)

    $wslCommand = Get-Command "wsl.exe" -ErrorAction Stop
    $output = @(& $wslCommand.Source @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "WSL command failed with exit code $exitCode. $($output -join ' ')"
    }
    return @($output | ForEach-Object { [string]$_ })
}

Write-Host "[VMGPTChatInjector] Checking the managed Xvfb display and interactive VNC mode."
$geometryOutput = Invoke-WslCapture -Arguments @(
    "-d", $Distro, "--", "env", "DISPLAY=:99", "xdotool", "getdisplaygeometry"
)
$geometry = (($geometryOutput -join " ").Trim() -split '\s+')
if ($geometry.Count -ne 2 -or $geometry[0] -ne "1366" -or $geometry[1] -ne "768") {
    throw "Expected Xvfb display :99 at 1366x768. Actual: $($geometryOutput -join ' ')"
}

$vncOutput = Invoke-WslCapture -Arguments @(
    "-d", $Distro, "--", "pgrep", "-af", "x11vnc.*-display :99"
)
$vncCommandLine = $vncOutput -join " "
if ([string]::IsNullOrWhiteSpace($vncCommandLine)) {
    throw "x11vnc for display :99 is not running. Start the environment first."
}
if ($vncCommandLine.Contains("-viewonly")) {
    throw "VNC is view-only. Start the environment using Start (Interactive) before calibrating."
}

Write-Host ""
Write-Host "Calibration instructions:" -ForegroundColor Cyan
Write-Host "  1. Switch to TigerVNC Viewer (Alt+Tab)."
Write-Host "  2. Move the pointer to the center of the ChatGPT message composer."
Write-Host "  3. Click once inside the composer."
Write-Host "  4. Switch back to this console without moving the pointer."
Write-Host "  5. Press Enter below to capture the Guest X11 pointer coordinates."
[void](Read-Host "Press Enter when the pointer is positioned over the composer")

$locationOutput = Invoke-WslCapture -Arguments @(
    "-d", $Distro, "--", "env", "DISPLAY=:99", "xdotool", "getmouselocation", "--shell"
)
$locationText = $locationOutput -join [Environment]::NewLine
$xMatch = [regex]::Match($locationText, '(?m)^X=(\d+)$')
$yMatch = [regex]::Match($locationText, '(?m)^Y=(\d+)$')
if (-not $xMatch.Success -or -not $yMatch.Success) {
    throw "Could not parse Guest pointer coordinates. Output: $locationText"
}

$x = [int]$xMatch.Groups[1].Value
$y = [int]$yMatch.Groups[1].Value
if ($x -lt 0 -or $x -ge 1366 -or $y -lt 0 -or $y -ge 768) {
    throw "Captured coordinates ($x,$y) are outside the 1366x768 display."
}

$localRoot = Join-Path $env:LOCALAPPDATA "VMGPTChatInjector"
[void][System.IO.Directory]::CreateDirectory($localRoot)
$configPath = Join-Path $localRoot "input-target.json"

$config = [ordered]@{
    schemaVersion = 1
    configured = $true
    distribution = $Distro
    display = ":99"
    resolution = [ordered]@{
        width = 1366
        height = 768
    }
    composer = [ordered]@{
        x = $x
        y = $y
    }
    maxPromptBytes = 262144
    configuredAt = [DateTime]::UtcNow.ToString("o")
}

$json = ConvertTo-Json -InputObject $config -Depth 6
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($configPath, $json + [Environment]::NewLine, $utf8NoBom)

Write-Host ""
Write-Host "[OK] Prompt target configured." -ForegroundColor Green
Write-Host "Display       : :99 (1366x768)"
Write-Host "Composer X/Y  : $x / $y"
Write-Host "Configuration : $configPath"
Write-Host ""
Write-Host "The coordinate is stored locally and is not written into the repository."
