Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Port = 17841
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$LocalRoot = Join-Path $env:LOCALAPPDATA "VMGPTChatInjector"
$TokenPath = Join-Path $LocalRoot "server.token"
$RepoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$ServerScript = Join-Path $PSScriptRoot "Server.ps1"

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

function Start-LocalServer {
    [void][System.IO.Directory]::CreateDirectory($LocalRoot)

    if (Test-ServerPort) {
        $existing = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
        Write-JsonLine $existing
        return
    }

    if (-not (Test-Path -LiteralPath $ServerScript -PathType Leaf)) {
        throw "Server script is missing: $ServerScript"
    }

    $powershellExe = Join-Path $PSHOME "powershell.exe"
    $arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $ServerScript + '" -Mode Run'
    $process = Start-Process -FilePath $powershellExe -ArgumentList $arguments -WindowStyle Hidden -PassThru

    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        Start-Sleep -Milliseconds 250
        if (Test-ServerPort) {
            $status = Invoke-ServerRequest -Request ([ordered]@{ command = "status" })
            Write-JsonLine $status
            return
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

        Write-JsonLine ([ordered]@{ ok = $true; server = "stopped"; status = "already_stopped" })
        return
    }

    $response = Invoke-ServerRequest -Request ([ordered]@{ command = "shutdown" })
    Write-JsonLine $response

    $pidPath = Join-Path $LocalRoot "server.pid"
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        Start-Sleep -Milliseconds 250
        if (-not (Test-Path -LiteralPath $pidPath -PathType Leaf)) {
            return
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

function Show-Help {
    @"
VMGPTChatInjector CLI

  vmgpt.cmd server start
  vmgpt.cmd server stop
  vmgpt.cmd status
  vmgpt.cmd inject --stdin

Inject reads one UTF-8 prompt from standard input. It never accepts prompt
text as a command-line argument, never presses Enter, and never reads replies.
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
        "server" {
            if ($cliArguments.Count -lt 2) { throw "Usage: vmgpt.cmd server start|stop" }
            switch ([string]$cliArguments[1]) {
                "start" { Start-LocalServer; exit 0 }
                "stop" { Stop-LocalServer; exit 0 }
                default { throw "Unknown server action: $($cliArguments[1])" }
            }
        }
        "status" {
            if (-not (Test-ServerPort)) {
                Write-JsonLine ([ordered]@{ ok = $false; server = "stopped"; status = "unavailable" })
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
