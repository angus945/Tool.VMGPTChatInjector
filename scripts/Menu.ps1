[CmdletBinding()]
param(
    [string]$Distro = "Debian"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$launcherPath = Join-Path $PSScriptRoot "Launcher.ps1"
$powerShellExe = Join-Path $PSHOME "powershell.exe"

function Get-ExecutablePath {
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

function Show-Menu {
    Clear-Host
    Write-Host "==============================================="
    Write-Host "             VM GPT Chat Injector"
    Write-Host "==============================================="
    Write-Host ""
    Write-Host "  1. Pull latest main"
    Write-Host "  2. Setup / Repair environment"
    Write-Host "  3. Start (View Only)"
    Write-Host "  4. Start (Interactive)"
    Write-Host "  5. Status"
    Write-Host "  6. Stop"
    Write-Host ""
    Write-Host "  0. Exit"
    Write-Host ""
    Write-Host "-----------------------------------------------"
}

function Wait-ForMenu {
    [void](Read-Host "Press Enter to return to menu")
}

function Invoke-LauncherAction {
    param(
        [ValidateSet("Setup", "Start", "Stop", "Status")]
        [string]$Action,

        [switch]$Interactive
    )

    if (-not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) {
        Write-Host "[ERROR] Missing launcher: $launcherPath" -ForegroundColor Red
        return
    }

    $arguments = @(
        "-NoLogo",
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", $launcherPath,
        "-Action", $Action,
        "-Distro", $Distro
    )

    if ($Interactive) {
        $arguments += "-Interactive"
    }

    Write-Host ""
    & $powerShellExe @arguments
    $actionExitCode = $LASTEXITCODE

    if ($actionExitCode -eq 0) {
        Write-Host ""
        Write-Host "[OK] $Action completed." -ForegroundColor Green
    }
    else {
        Write-Host ""
        Write-Host "[ERROR] $Action failed with exit code $actionExitCode." -ForegroundColor Red
    }
}

function Invoke-Pull {
    try {
        $gitCommand = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($null -eq $gitCommand) {
            $gitCommand = Get-Command "git" -ErrorAction SilentlyContinue
        }

        $gitExe = Get-ExecutablePath -CommandInfo $gitCommand
        if ([string]::IsNullOrWhiteSpace($gitExe)) {
            throw "Git for Windows was not found. Install Git for Windows before using Pull."
        }

        $gitRoot = (& $gitExe -C $repoRoot rev-parse --show-toplevel 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($gitRoot)) {
            throw "This folder is not a Git checkout. Clone angus945/Tool.VMGPTChatInjector to use Pull."
        }

        $expectedRoot = [System.IO.Path]::GetFullPath($repoRoot).TrimEnd([char[]]@("\", "/"))
        $actualRoot = [System.IO.Path]::GetFullPath($gitRoot).TrimEnd([char[]]@("\", "/"))
        if (-not [string]::Equals($expectedRoot, $actualRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "The launcher is not running from the Git repository root."
        }

        $branch = (& $gitExe -C $repoRoot branch --show-current 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $branch -ne "main") {
            throw "Pull is restricted to the local main branch. Current branch: '$branch'."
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
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to inspect the Git working tree."
        }
        if ($workingTree.Count -gt 0) {
            Write-Host "[BLOCKED] Local changes detected. Pull was not started." -ForegroundColor Yellow
            $workingTree | ForEach-Object { Write-Host "  $_" }
            Write-Host "Commit or safely move these changes before pulling."
            return
        }

        Write-Host ""
        Write-Host "[VMGPTChatInjector] Pulling origin/main (fast-forward only)..."
        & $gitExe -C $repoRoot pull --ff-only origin main
        $pullExitCode = $LASTEXITCODE
        if ($pullExitCode -ne 0) {
            throw "git pull failed with exit code $pullExitCode. Local files were not force-overwritten."
        }

        Write-Host ""
        Write-Host "[OK] Pull completed. Reloading the menu from the updated repository." -ForegroundColor Green
        & $powerShellExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Distro $Distro
        exit $LASTEXITCODE
    }
    catch {
        Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    }
}

while ($true) {
    Show-Menu
    $choice = (Read-Host "Select").Trim()

    switch ($choice) {
        "1" {
            Invoke-Pull
            Wait-ForMenu
        }
        "2" {
            Invoke-LauncherAction -Action "Setup"
            Wait-ForMenu
        }
        "3" {
            Invoke-LauncherAction -Action "Start"
            Wait-ForMenu
        }
        "4" {
            Invoke-LauncherAction -Action "Start" -Interactive
            Wait-ForMenu
        }
        "5" {
            Invoke-LauncherAction -Action "Status"
            Wait-ForMenu
        }
        "6" {
            Invoke-LauncherAction -Action "Stop"
            Wait-ForMenu
        }
        "0" {
            exit 0
        }
        default {
            Write-Host "Invalid selection." -ForegroundColor Yellow
            Wait-ForMenu
        }
    }
}
