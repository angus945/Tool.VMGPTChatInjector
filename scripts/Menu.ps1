[CmdletBinding()]
param(
    [string]$Distro = "Debian"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$launcherPath = Join-Path $PSScriptRoot "Launcher.ps1"
$powerShellExe = Join-Path $PSHOME "powershell.exe"
$localRoot = Join-Path $env:LOCALAPPDATA "VMGPTChatInjector"
$inputTargetPath = Join-Path $localRoot "input-target.json"

$menuItems = @(
    [pscustomobject]@{ Key = "1"; Label = "Start" },
    [pscustomobject]@{ Key = "2"; Label = "Stop" },
    [pscustomobject]@{ Key = "3"; Label = "Configure" },
    [pscustomobject]@{ Key = "4"; Label = "Diagnostics" },
    [pscustomobject]@{ Key = "5"; Label = "Update" },
    [pscustomobject]@{ Key = "0"; Label = "Exit" }
)

function Get-ExecutablePath {
    param($CommandInfo)

    if ($null -eq $CommandInfo) { return $null }

    foreach ($propertyName in @("Source", "Path", "Definition")) {
        $property = $CommandInfo.PSObject.Properties[$propertyName]
        if ($null -ne $property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            return [string]$property.Value
        }
    }
    return $null
}

function Show-Menu {
    param([int]$SelectedIndex)

    Clear-Host
    Write-Host "==============================================="
    Write-Host "             VM GPT Chat Injector"
    Write-Host "==============================================="
    Write-Host ""

    for ($index = 0; $index -lt $menuItems.Count; $index++) {
        $item = $menuItems[$index]
        $line = "  {0}. {1}" -f $item.Key, $item.Label
        if ($index -eq $SelectedIndex) {
            Write-Host ("> " + $line) -ForegroundColor Black -BackgroundColor Cyan
        }
        else {
            Write-Host ("  " + $line)
        }
    }

    Write-Host ""
    Write-Host "-----------------------------------------------"
    Write-Host "  Up/Down: Move    Enter: Confirm    Esc: Exit" -ForegroundColor DarkGray
}

function Wait-ForKey {
    Write-Host ""
    Write-Host "Press any key to return to menu..." -NoNewline
    [void][Console]::ReadKey($true)
}

function Invoke-LauncherAction {
    param(
        [ValidateSet("Setup", "Start", "Stop", "Status", "Diagnostics")]
        [string]$Action,
        [switch]$Interactive
    )

    if (-not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) {
        Write-Host "[ERROR] Missing launcher: $launcherPath" -ForegroundColor Red
        return $false
    }

    $arguments = @(
        "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", $launcherPath, "-Action", $Action, "-Distro", $Distro
    )
    if ($Interactive) { $arguments += "-Interactive" }

    Write-Host ""
    & $powerShellExe @arguments | Out-Host
    $actionExitCode = $LASTEXITCODE

    if ($actionExitCode -eq 0) {
        Write-Host ""
        Write-Host "[OK] $Action completed." -ForegroundColor Green
        return $true
    }

    Write-Host ""
    Write-Host "[ERROR] $Action failed with exit code $actionExitCode." -ForegroundColor Red
    return $false
}

function Invoke-RepoScript {
    param(
        [string]$ScriptName,
        [string[]]$Arguments = @()
    )

    $scriptPath = Join-Path $PSScriptRoot $ScriptName
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        Write-Host "[ERROR] Missing script: $scriptPath" -ForegroundColor Red
        return $false
    }

    $processArguments = @(
        "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", $scriptPath
    ) + $Arguments

    Write-Host ""
    & $powerShellExe @processArguments | Out-Host
    $scriptExitCode = $LASTEXITCODE

    if ($scriptExitCode -eq 0) {
        return $true
    }

    Write-Host "[ERROR] $ScriptName failed with exit code $scriptExitCode." -ForegroundColor Red
    return $false
}

function Test-InputTargetConfigured {
    if (-not (Test-Path -LiteralPath $inputTargetPath -PathType Leaf)) {
        return $false
    }

    try {
        $config = [System.IO.File]::ReadAllText($inputTargetPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($null -eq $config -or $config.schemaVersion -ne 1 -or $config.configured -ne $true) {
            return $false
        }
        if ([string]$config.distribution -ne $Distro -or [string]$config.display -ne ":99") {
            return $false
        }
        if ([int]$config.resolution.width -ne 1366 -or [int]$config.resolution.height -ne 768) {
            return $false
        }

        $xText = [string]$config.composer.x
        $yText = [string]$config.composer.y
        if ($xText -notmatch '^[0-9]+$' -or $yText -notmatch '^[0-9]+$') {
            return $false
        }

        $x = [int]$xText
        $y = [int]$yText
        return ($x -ge 0 -and $x -lt 1366 -and $y -ge 0 -and $y -lt 768)
    }
    catch {
        return $false
    }
}

function Invoke-Start {
    if (-not (Test-InputTargetConfigured)) {
        Write-Host "[BLOCKED] Prompt target is not configured." -ForegroundColor Yellow
        Write-Host "Choose Configure first. It installs/repairs the Guest and calibrates the ChatGPT composer."
        return $false
    }

    Write-Host "[VMGPTChatInjector] Starting the Guest in View Only mode."
    if (-not (Invoke-LauncherAction -Action "Start")) {
        Write-Host "[ERROR] Local Injector Server was not started because the Guest did not become ready." -ForegroundColor Red
        return $false
    }

    Write-Host "[VMGPTChatInjector] Starting the Local Injector Server."
    if (-not (Invoke-RepoScript -ScriptName "Cli.ps1" -Arguments @("server", "start"))) {
        Write-Host "[ERROR] Guest is running, but the Local Injector Server did not start." -ForegroundColor Red
        return $false
    }

    Write-Host ""
    Write-Host "[OK] Guest and Local Injector Server are ready." -ForegroundColor Green
    return $true
}

function Invoke-Stop {
    Write-Host "[VMGPTChatInjector] Stopping the Local Injector Server."
    $serverStopped = Invoke-RepoScript -ScriptName "Cli.ps1" -Arguments @("server", "stop")

    Write-Host "[VMGPTChatInjector] Stopping the Guest."
    $guestStopped = Invoke-LauncherAction -Action "Stop"

    if ($serverStopped -and $guestStopped) {
        Write-Host ""
        Write-Host "[OK] Local Injector Server and Guest stopped." -ForegroundColor Green
        return $true
    }

    Write-Host "[ERROR] One or more components did not stop cleanly. Run Diagnostics for details." -ForegroundColor Red
    return $false
}

function Invoke-Configure {
    Clear-Host
    Write-Host "==============================================="
    Write-Host "             Configure"
    Write-Host "==============================================="
    Write-Host ""
    Write-Host "  1. First-time setup / Repair + calibration"
    Write-Host "  2. Recalibrate composer only"
    Write-Host "  0. Cancel"
    Write-Host ""

    $choice = (Read-Host "Select").Trim()
    if ($choice -eq "0") {
        return $true
    }
    if ($choice -notin @("1", "2")) {
        Write-Host "[ERROR] Invalid selection." -ForegroundColor Red
        return $false
    }

    if ($choice -eq "1") {
        Write-Host ""
        Write-Host "[VMGPTChatInjector] Installing or repairing Guest dependencies."
        if (-not (Invoke-LauncherAction -Action "Setup")) {
            Write-Host "[ERROR] Setup / Repair failed. Calibration was not started." -ForegroundColor Red
            return $false
        }
    }

    Write-Host ""
    Write-Host "[VMGPTChatInjector] Starting the Guest in Interactive mode for calibration."
    if (-not (Invoke-LauncherAction -Action "Start" -Interactive)) {
        Write-Host "[ERROR] Interactive Guest startup failed. Calibration was not started." -ForegroundColor Red
        return $false
    }

    Write-Host ""
    Write-Host "[VMGPTChatInjector] Calibrating the ChatGPT composer."
    if (-not (Invoke-RepoScript -ScriptName "Configure-InputTarget.ps1" -Arguments @("-Distro", $Distro))) {
        Write-Host "[ERROR] Calibration did not complete. The Guest remains in Interactive mode so you can retry." -ForegroundColor Red
        return $false
    }

    Write-Host ""
    Write-Host "[OK] Configuration saved." -ForegroundColor Green
    Write-Host "Choose Start from the main menu to switch VNC back to View Only and start the Local Injector Server."
    return $true
}

function Invoke-Diagnostics {
    Write-Host "[VMGPTChatInjector] Guest diagnostics."
    $guestResult = Invoke-LauncherAction -Action "Diagnostics"

    Write-Host ""
    Write-Host "[VMGPTChatInjector] Local Injector Server status."
    $cliPath = Join-Path $PSScriptRoot "Cli.ps1"
    if (Test-Path -LiteralPath $cliPath -PathType Leaf) {
        & $powerShellExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $cliPath status | Out-Host
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[INFO] Local Injector Server is stopped or unavailable." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "[ERROR] Missing CLI script: $cliPath" -ForegroundColor Red
    }

    return $guestResult
}

function Invoke-Pull {
    try {
        $gitCommand = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($null -eq $gitCommand) { $gitCommand = Get-Command "git" -ErrorAction SilentlyContinue }

        $gitExe = Get-ExecutablePath -CommandInfo $gitCommand
        if ([string]::IsNullOrWhiteSpace($gitExe)) {
            throw "Git for Windows was not found. Install Git for Windows before using Update."
        }

        $gitRoot = (& $gitExe -C $repoRoot rev-parse --show-toplevel 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($gitRoot)) {
            throw "This folder is not a Git checkout. Clone angus945/Tool.VMGPTChatInjector to use Update."
        }

        $expectedRoot = [System.IO.Path]::GetFullPath($repoRoot).TrimEnd([char[]]@("\", "/"))
        $actualRoot = [System.IO.Path]::GetFullPath($gitRoot).TrimEnd([char[]]@("\", "/"))
        if (-not [string]::Equals($expectedRoot, $actualRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "The launcher is not running from the Git repository root."
        }

        $branch = (& $gitExe -C $repoRoot branch --show-current 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $branch -ne "main") {
            throw "Update is restricted to the local main branch. Current branch: '$branch'."
        }

        $remote = (& $gitExe -C $repoRoot remote get-url origin 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($remote)) {
            throw "Git remote 'origin' is missing."
        }

        $normalizedRemote = $remote -replace "\.git$", ""
        $allowedRemotes = @(
            "https://github.com/angus945/Tool.VMGPTChatInjector",
            "http://github.com/angus945/Tool.VMGPTChatInjector",
            "git@github.com:angus945/Tool.VMGPTChatInjector",
            "ssh://git@github.com/angus945/Tool.VMGPTChatInjector"
        )
        if ($allowedRemotes -notcontains $normalizedRemote) {
            throw "Remote origin does not point to angus945/Tool.VMGPTChatInjector: $remote"
        }

        $workingTree = @(& $gitExe -C $repoRoot status --porcelain --untracked-files=all)
        if ($LASTEXITCODE -ne 0) { throw "Unable to inspect the Git working tree." }
        if ($workingTree.Count -gt 0) {
            Write-Host "[BLOCKED] Local changes detected. Update was not started." -ForegroundColor Yellow
            $workingTree | ForEach-Object { Write-Host "  $_" }
            Write-Host "Commit or safely move these changes before updating."
            return $false
        }

        Write-Host ""
        Write-Host "[VMGPTChatInjector] Updating local main with fast-forward only."
        & $gitExe -C $repoRoot pull --ff-only origin main | Out-Host
        $pullExitCode = $LASTEXITCODE
        if ($pullExitCode -ne 0) {
            throw "git pull failed with exit code $pullExitCode. Local files were not force-overwritten."
        }

        Write-Host ""
        Write-Host "[OK] Update completed. Reloading the menu from the updated repository." -ForegroundColor Green
        Start-Sleep -Milliseconds 700
        & $powerShellExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Distro $Distro
        exit $LASTEXITCODE
    }
    catch {
        Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

$selectedIndex = 0
$previousCursorVisible = [Console]::CursorVisible

try {
    [Console]::CursorVisible = $false
    while ($true) {
        Show-Menu -SelectedIndex $selectedIndex
        $keyInfo = [Console]::ReadKey($true)

        switch ($keyInfo.Key) {
            "UpArrow" {
                $selectedIndex = ($selectedIndex - 1 + $menuItems.Count) % $menuItems.Count
            }
            "DownArrow" {
                $selectedIndex = ($selectedIndex + 1) % $menuItems.Count
            }
            "Escape" {
                exit 0
            }
            "Enter" {
                $selectedItem = $menuItems[$selectedIndex]
                switch ($selectedItem.Key) {
                    "1" { Invoke-Start; Wait-ForKey }
                    "2" { Invoke-Stop; Wait-ForKey }
                    "3" { Invoke-Configure; Wait-ForKey }
                    "4" { Invoke-Diagnostics; Wait-ForKey }
                    "5" {
                        $updateResult = Invoke-Pull
                        if (-not $updateResult) { Wait-ForKey }
                    }
                    "0" { exit 0 }
                }
            }
        }
    }
}
finally {
    [Console]::CursorVisible = $previousCursorVisible
}
