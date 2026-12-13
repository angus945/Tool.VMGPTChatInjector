[CmdletBinding()]
param(
    [ValidateSet("Run")]
    [string]$Mode = "Run"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Port = 17841
$Utf8 = [System.Text.UTF8Encoding]::new($false)
$LocalRoot = Join-Path $env:LOCALAPPDATA "VMGPTChatInjector"
$TokenPath = Join-Path $LocalRoot "server.token"
$PidPath = Join-Path $LocalRoot "server.pid"
$LogPath = Join-Path $LocalRoot "server.log"
$RepoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$GuestScriptWindows = Join-Path $RepoRoot "guest\inject-prompt.sh"
$script:StopRequested = $false

function Write-ServerLog {
    param([string]$Message)
    $line = "[{0}] {1}{2}" -f [DateTime]::Now.ToString("o"), $Message, [Environment]::NewLine
    [System.IO.File]::AppendAllText($LogPath, $line, $Utf8)
}

function Get-ServerToken {
    if (-not (Test-Path -LiteralPath $TokenPath -PathType Leaf)) {
        $bytes = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try {
            $rng.GetBytes($bytes)
        }
        finally {
            $rng.Dispose()
        }

        $token = ([BitConverter]::ToString($bytes)).Replace("-", "").ToLowerInvariant()
        [System.IO.File]::WriteAllText($TokenPath, $token, $Utf8)
    }

    $value = [System.IO.File]::ReadAllText($TokenPath, $Utf8).Trim()
    if ($value -notmatch '^[0-9a-f]{64}$') {
        throw "The local server token file is invalid. Remove it and restart the server."
    }
    return $value
}

function Test-Token {
    param(
        [string]$Expected,
        [string]$Actual
    )

    if ([string]::IsNullOrEmpty($Expected) -or [string]::IsNullOrEmpty($Actual)) {
        return $false
    }

    $left = $Utf8.GetBytes($Expected)
    $right = $Utf8.GetBytes($Actual)
    if ($left.Length -ne $right.Length) {
        return $false
    }

    $difference = 0
    for ($index = 0; $index -lt $left.Length; $index++) {
        $difference = $difference -bor ($left[$index] -bxor $right[$index])
    }
    return ($difference -eq 0)
}

function Read-BoundedUtf8Line {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$MaximumBytes = 2000000
    )

    $memory = New-Object System.IO.MemoryStream
    $buffer = New-Object byte[] 8192
    try {
        while ($true) {
            $read = $Stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) {
                break
            }

            $newlineIndex = -1
            for ($index = 0; $index -lt $read; $index++) {
                if ($buffer[$index] -eq 10) {
                    $newlineIndex = $index
                    break
                }
            }

            if ($newlineIndex -ge 0) {
                $writeCount = $newlineIndex
                if ($writeCount -gt 0 -and $buffer[$writeCount - 1] -eq 13) {
                    $writeCount--
                }
                if (($memory.Length + $writeCount) -gt $MaximumBytes) {
                    throw "Request exceeds the $MaximumBytes byte protocol limit."
                }
                if ($writeCount -gt 0) {
                    $memory.Write($buffer, 0, $writeCount)
                }

                $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
                return $strictUtf8.GetString($memory.ToArray())
            }

            $memory.Write($buffer, 0, $read)
            if ($memory.Length -gt $MaximumBytes) {
                throw "Request exceeds the $MaximumBytes byte protocol limit."
            }
        }

        if ($memory.Length -eq 0) {
            return $null
        }
        throw "Client closed the connection before completing the JSON line."
    }
    finally {
        $memory.Dispose()
    }
}

function Write-JsonResponse {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [object]$Response
    )

    $json = ConvertTo-Json -InputObject $Response -Depth 8 -Compress
    $bytes = $Utf8.GetBytes($json + [Environment]::NewLine)
    $Stream.Write($bytes, 0, $bytes.Length)
    $Stream.Flush()
}

function Quote-ProcessArgument {
    param([string]$Value)

    if ($Value -notmatch '[\s"]') {
        return $Value
    }
    return '"' + $Value.Replace('"', '\"') + '"'
}

function Invoke-ExternalProcess {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [byte[]]$InputBytes = $null,
        [int]$TimeoutMilliseconds = 30000
    )

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = (($Arguments | ForEach-Object {
        Quote-ProcessArgument -Value ([string]$_)
    }) -join " ")
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo

    try {
        if (-not $process.Start()) {
            throw "Unable to start process: $FilePath"
        }

        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()

        if ($null -ne $InputBytes -and $InputBytes.Length -gt 0) {
            $process.StandardInput.BaseStream.Write($InputBytes, 0, $InputBytes.Length)
            $process.StandardInput.BaseStream.Flush()
        }
        $process.StandardInput.Close()

        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            try {
                $process.Kill()
            }
            catch {}
            throw "Process timed out after $TimeoutMilliseconds ms: $FilePath"
        }

        $process.WaitForExit()
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            StdOut = $stdoutTask.Result
            StdErr = $stderrTask.Result
        }
    }
    finally {
        $process.Dispose()
    }
}

function Get-WslExecutable {
    $command = Get-Command "wsl.exe" -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($command.Source)) {
        throw "Unable to resolve wsl.exe."
    }
    return $command.Source
}

function Resolve-GuestScriptPath {
    param(
        [string]$WslExecutable,
        [string]$Distribution,
        [string]$WindowsPath
    )

    $forwardPath = ([System.IO.Path]::GetFullPath($WindowsPath)).Replace([char]92, [char]47)
    $result = Invoke-ExternalProcess -FilePath $WslExecutable -Arguments @(
        "-d", $Distribution, "--", "wslpath", "-u", "-a", $forwardPath
    ) -TimeoutMilliseconds 15000

    if ($result.ExitCode -ne 0) {
        throw "WSL path conversion failed: $($result.StdErr.Trim()) $($result.StdOut.Trim())"
    }

    $linuxPath = $result.StdOut.Trim()
    if (-not $linuxPath.StartsWith("/")) {
        throw "WSL returned an invalid guest script path: $linuxPath"
    }
    return $linuxPath
}

function Get-InputTargetConfig {
    $configPath = Join-Path $LocalRoot "input-target.json"
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw "Prompt target is not configured. Run VMGPTChatInjector.cmd and choose Configure Prompt Target."
    }

    try {
        $raw = [System.IO.File]::ReadAllText($configPath, $Utf8)
        $config = $raw | ConvertFrom-Json
    }
    catch {
        throw "Unable to read prompt target configuration: $($_.Exception.Message)"
    }

    if ($null -eq $config -or $config.schemaVersion -ne 1 -or $config.configured -ne $true) {
        throw "Prompt target configuration is incomplete or unsupported."
    }

    $distribution = [string]$config.distribution
    if ([string]::IsNullOrWhiteSpace($distribution) -or $distribution -notmatch '^[A-Za-z0-9._-]{1,64}$') {
        throw "Prompt target distribution name is invalid."
    }
    if ([string]$config.display -ne ":99") {
        throw "Only the managed Xvfb display :99 is supported."
    }
    if ([int]$config.resolution.width -ne 1366 -or [int]$config.resolution.height -ne 768) {
        throw "Prompt target resolution must match the managed 1366x768 display."
    }

    if ($null -eq $config.composer) {
        throw "Composer target is not configured."
    }
    $rawX = [string]$config.composer.x
    $rawY = [string]$config.composer.y
    if ([string]::IsNullOrWhiteSpace($rawX) -or $rawX -notmatch '^[0-9]+$' -or
        [string]::IsNullOrWhiteSpace($rawY) -or $rawY -notmatch '^[0-9]+$') {
        throw "Composer X/Y coordinates are not configured."
    }

    $x = [int]$rawX
    $y = [int]$rawY
    if ($x -lt 0 -or $x -ge 1366 -or $y -lt 0 -or $y -ge 768) {
        throw "Configured composer coordinates are outside the managed display."
    }

    $maxBytes = [int]$config.maxPromptBytes
    if ($maxBytes -lt 1 -or $maxBytes -gt 262144) {
        throw "maxPromptBytes must be between 1 and 262144."
    }

    return [pscustomobject]@{
        Distribution = $distribution
        Display = [string]$config.display
        X = $x
        Y = $y
        MaxPromptBytes = $maxBytes
    }
}

function Invoke-PromptInjection {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        throw "Prompt must not be empty or whitespace-only."
    }
    if ($Text.IndexOf([char]0) -ge 0) {
        throw "Prompt must not contain NUL characters."
    }

    $config = Get-InputTargetConfig
    $promptBytes = $Utf8.GetBytes($Text)
    if ($promptBytes.Length -gt $config.MaxPromptBytes) {
        throw "Prompt is $($promptBytes.Length) UTF-8 bytes; configured maximum is $($config.MaxPromptBytes)."
    }
    if (-not (Test-Path -LiteralPath $GuestScriptWindows -PathType Leaf)) {
        throw "Guest input script is missing: $GuestScriptWindows"
    }

    $wslExecutable = Get-WslExecutable
    $guestScriptLinux = Resolve-GuestScriptPath -WslExecutable $wslExecutable -Distribution $config.Distribution -WindowsPath $GuestScriptWindows
    $processArguments = @(
        "-d", $config.Distribution, "--", "bash", $guestScriptLinux,
        $config.Display, [string]$config.X, [string]$config.Y
    )

    Write-ServerLog ("Inject request started; UTF-8 bytes={0}; target={1},{2}." -f $promptBytes.Length, $config.X, $config.Y)
    $guestResult = Invoke-ExternalProcess -FilePath $wslExecutable -Arguments $processArguments -InputBytes $promptBytes -TimeoutMilliseconds 30000

    if ($guestResult.ExitCode -ne 0) {
        $detail = $guestResult.StdErr.Trim()
        if ([string]::IsNullOrWhiteSpace($detail)) {
            $detail = $guestResult.StdOut.Trim()
        }
        throw "Guest input failed with exit code $($guestResult.ExitCode): $detail"
    }

    try {
        $ack = $guestResult.StdOut.Trim() | ConvertFrom-Json
    }
    catch {
        throw "Guest input returned an invalid acknowledgement."
    }

    if ($ack.clipboard_written -ne $true -or $ack.paste_key_sent -ne $true -or $ack.submitted -ne $false) {
        throw "Guest input acknowledgement did not match the one-way paste contract."
    }

    $requestId = [Guid]::NewGuid().ToString("N")
    Write-ServerLog ("Inject request completed; request_id={0}; status=paste_dispatched." -f $requestId)

    return [ordered]@{
        ok = $true
        request_id = $requestId
        status = "paste_dispatched"
        input_bytes = $promptBytes.Length
        clipboard_written = $true
        paste_key_sent = $true
        submitted = $false
        visually_verified = $false
    }
}

function Get-ServerStatus {
    $targetStatus = "needs_configuration"
    try {
        $null = Get-InputTargetConfig
        $targetStatus = "ready"
    }
    catch {
        $targetStatus = "needs_configuration"
    }

    return [ordered]@{
        ok = $true
        server = "running"
        bind = "127.0.0.1"
        port = $Port
        input_target_configured = ($targetStatus -eq "ready")
        input_target_status = $targetStatus
        display = ":99"
        submission_enabled = $false
        response_capture_enabled = $false
    }
}

function Handle-Request {
    param([object]$Request)

    $tokenProperty = $Request.PSObject.Properties["token"]
    $actualToken = ""
    if ($null -ne $tokenProperty) {
        $actualToken = [string]$tokenProperty.Value
    }
    if (-not (Test-Token -Expected $script:ServerToken -Actual $actualToken)) {
        return [pscustomobject]@{
            Response = [ordered]@{
                ok = $false
                status = "unauthorized"
                error = "Invalid local client token."
            }
            Stop = $false
        }
    }

    $commandProperty = $Request.PSObject.Properties["command"]
    $command = ""
    if ($null -ne $commandProperty) {
        $command = [string]$commandProperty.Value
    }

    switch ($command) {
        "status" {
            return [pscustomobject]@{
                Response = (Get-ServerStatus)
                Stop = $false
            }
        }
        "inject" {
            try {
                $textProperty = $Request.PSObject.Properties["text"]
                if ($null -eq $textProperty -or $textProperty.Value -isnot [string]) {
                    throw "Request text must be a string."
                }
                $result = Invoke-PromptInjection -Text $textProperty.Value
                return [pscustomobject]@{
                    Response = $result
                    Stop = $false
                }
            }
            catch {
                Write-ServerLog ("Inject request failed; stage=dispatch; error={0}" -f $_.Exception.Message)
                return [pscustomobject]@{
                    Response = [ordered]@{
                        ok = $false
                        status = "failed"
                        stage = "dispatch"
                        error = $_.Exception.Message
                    }
                    Stop = $false
                }
            }
        }
        "shutdown" {
            return [pscustomobject]@{
                Response = [ordered]@{ ok = $true; status = "stopping" }
                Stop = $true
            }
        }
        default {
            return [pscustomobject]@{
                Response = [ordered]@{
                    ok = $false
                    status = "unknown_command"
                    error = "Unsupported command."
                }
                Stop = $false
            }
        }
    }
}

[void][System.IO.Directory]::CreateDirectory($LocalRoot)
$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
$serverMutex = [System.Threading.Mutex]::new($false, "Local\VMGPTChatInjector.Server.17841")
$ownsServerMutex = $false

try {
    try {
        $ownsServerMutex = $serverMutex.WaitOne(0)
    }
    catch [System.Threading.AbandonedMutexException] {
        $ownsServerMutex = $true
    }

    if (-not $ownsServerMutex) {
        throw "Another VMGPTChatInjector server instance is already running."
    }

    # Acquire the singleton mutex before creating or reading the token. A
    # duplicate start must never rotate credentials used by the live server.
    $script:ServerToken = Get-ServerToken
    $listener.Start(16)
    [System.IO.File]::WriteAllText($PidPath, [string]$PID, $Utf8)
    Write-ServerLog ("Server started; pid={0}; bind=127.0.0.1:{1}." -f $PID, $Port)

    while (-not $script:StopRequested) {
        $client = $listener.AcceptTcpClient()
        $client.ReceiveTimeout = 15000
        $client.SendTimeout = 15000

        try {
            $stream = $client.GetStream()
            $stream.ReadTimeout = 15000
            $line = Read-BoundedUtf8Line -Stream $stream -MaximumBytes 2000000

            if ([string]::IsNullOrWhiteSpace($line)) {
                Write-JsonResponse -Stream $stream -Response ([ordered]@{
                    ok = $false
                    status = "invalid_request"
                    error = "Request is empty."
                })
                continue
            }

            try {
                $request = $line | ConvertFrom-Json
                if ($null -eq $request -or $request -isnot [pscustomobject]) {
                    throw "Request JSON root must be an object."
                }
                $handled = Handle-Request -Request $request
            }
            catch {
                $handled = [pscustomobject]@{
                    Response = [ordered]@{
                        ok = $false
                        status = "invalid_request"
                        error = $_.Exception.Message
                    }
                    Stop = $false
                }
            }

            Write-JsonResponse -Stream $stream -Response $handled.Response
            if ($handled.Stop) {
                $script:StopRequested = $true
            }
        }
        catch {
            Write-ServerLog ("Client request failed; error={0}" -f $_.Exception.Message)
        }
        finally {
            $client.Close()
        }
    }
}
catch {
    Write-ServerLog ("Server terminated; error={0}" -f $_.Exception.Message)
    throw
}
finally {
    try {
        $listener.Stop()
    }
    catch {}

    if (Test-Path -LiteralPath $PidPath -PathType Leaf) {
        $pidValue = [System.IO.File]::ReadAllText($PidPath, $Utf8).Trim()
        if ($pidValue -eq [string]$PID) {
            Remove-Item -LiteralPath $PidPath -Force
        }
    }

    if ($ownsServerMutex) {
        try { $serverMutex.ReleaseMutex() } catch {}
    }
    $serverMutex.Dispose()
    Write-ServerLog "Server stopped."
}
