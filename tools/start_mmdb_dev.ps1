[CmdletBinding()]
param(
    [string]$DeviceId,

    [ValidateRange(300, 86400)]
    [int]$TokenLifetimeSeconds = 28800,

    [switch]$EnableDatabase,

    [switch]$ValidateOnly,

    [switch]$HostOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:MMDBChildProcesses = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()
$script:MMDBReverseCreated = $false
$script:MMDBTempDirectory = $null
$script:MMDBAdbPath = $null
$script:MMDBSelectedDevice = $null

$environmentNames = @(
    "AI_SERVICE_TOKEN",
    "MMDB_JWT_SECRET",
    "MMDB_JWT_ISSUER",
    "MMDB_JWT_AUDIENCE",
    "MMDB_DEVELOPMENT_MODE",
    "MMDB_LISTEN_ADDR",
    "MMDB_DEV_USER_ID",
    "AI_DETECT_URL",
    "AI_OCR_URL",
    "AI_SCENE_URL",
    "AI_QUESTION_URL",
    "AI_OBJECT_SEARCH_URL",
    "AI_EMBEDDING_URL",
    "AI_HEALTH_URL",
    "AI_METRICS_URL",
    "AI_PRIVACY_URL",
    "AI_SPEECH_URL",
    "GEMINI_API_KEY",
    "MMDB_EMBEDDINGS_ENABLED",
    "MMDB_EMBEDDING_PROVIDER",
    "MMDB_LOCAL_EMBEDDING_MODEL_PATH",
    "MMDB_MEMORY_MEDIA_ENABLED",
    "MMDB_FACE_MODEL_PATH",
    "MMDB_FACE_MODEL_SHA256",
    "MMDB_LOCAL_MEMORY_PATH",
    "FFMPEG_PATH",
    "DATABASE_URL",
    "PGHOST",
    "PGPORT",
    "PGDATABASE",
    "PGUSER",
    "PGPASSWORD",
    "PGSSLMODE"
)

$savedEnvironment = @{}
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable(
        $name,
        [EnvironmentVariableTarget]::Process
    )
}

function Restore-MMDBEnvironment {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable(
            $name,
            $savedEnvironment[$name],
            [EnvironmentVariableTarget]::Process
        )
    }
}

function Get-MMDBCommandPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [string[]]$FallbackPaths = @()
    )

    $command = Get-Command $Name -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -ne $command -and -not [string]::IsNullOrWhiteSpace($command.Source)) {
        return $command.Source
    }

    foreach ($path in $FallbackPaths) {
        if (-not [string]::IsNullOrWhiteSpace($path) -and
            (Test-Path -LiteralPath $path -PathType Leaf)) {
            return [IO.Path]::GetFullPath($path)
        }
    }

    throw "$Name was not found. Install it or add it to PATH."
}

function Invoke-MMDBCheck {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Action
    )

    Write-Host "Checking $Name..." -ForegroundColor Cyan
    & $Action
    if ($LASTEXITCODE -ne 0) {
        throw "$Name check failed with exit code $LASTEXITCODE."
    }
}

function New-MMDBRandomSecret {
    $bytes = New-Object byte[] 48
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    }
    finally {
        $generator.Dispose()
    }

    $encoded = [Convert]::ToBase64String($bytes)
    return $encoded.TrimEnd("=").Replace("+", "-").Replace("/", "_")
}

function Get-MMDBDevelopmentUserId {
    $configured = [Environment]::GetEnvironmentVariable(
        "MMDB_DEV_USER_ID",
        [EnvironmentVariableTarget]::Process
    )
    if (-not [string]::IsNullOrWhiteSpace($configured)) {
        $parsed = [Guid]::Empty
        if (-not [Guid]::TryParse($configured, [ref]$parsed)) {
            throw "MMDB_DEV_USER_ID must be a UUID."
        }
        return $parsed.ToString()
    }

    $identityDirectory = Join-Path (
        [Environment]::GetFolderPath("LocalApplicationData")
    ) "MMDBVision"
    $identityPath = Join-Path $identityDirectory "development-user-id.txt"

    if (Test-Path -LiteralPath $identityPath -PathType Leaf) {
        $stored = (Get-Content -LiteralPath $identityPath -Raw).Trim()
        $parsed = [Guid]::Empty
        if (-not [Guid]::TryParse($stored, [ref]$parsed)) {
            throw "The stored MMDB development user ID is invalid: $identityPath"
        }
        return $parsed.ToString()
    }

    New-Item -ItemType Directory -Path $identityDirectory -Force | Out-Null
    $created = [Guid]::NewGuid().ToString()
    [IO.File]::WriteAllText($identityPath, $created)
    return $created
}

function Get-MMDBAndroidDevice {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FlutterPath,

        [string]$RequestedId
    )

    $raw = & $FlutterPath devices --machine
    if ($LASTEXITCODE -ne 0) {
        throw "flutter devices failed with exit code $LASTEXITCODE."
    }

    try {
        $parsedDevices = ConvertFrom-Json -InputObject (
            $raw -join [Environment]::NewLine
        )
        $devices = @($parsedDevices)
    }
    catch {
        throw "Could not parse the Flutter device list."
    }

    $android = @(
        $devices | Where-Object {
            $_.isSupported -eq $true -and
            $_.emulator -ne $true -and
            $_.targetPlatform -like "android-*"
        }
    )

    if (-not [string]::IsNullOrWhiteSpace($RequestedId)) {
        $match = @($android | Where-Object { $_.id -eq $RequestedId })
        if ($match.Count -ne 1) {
            $available = ($android | ForEach-Object { $_.id }) -join ", "
            throw "Android device '$RequestedId' is not available. Detected: $available"
        }
        return $match[0]
    }

    if ($android.Count -eq 0) {
        throw "No physical Android device is connected. Connect the TECNO device or pass -DeviceId."
    }
    if ($android.Count -eq 1) {
        return $android[0]
    }

    # Wireless debugging may expose the same phone through an IP:port ID and
    # an mDNS ID. Treat that as one unambiguous physical device and prefer the
    # explicit IP route because it is easier to diagnose.
    $groups = @($android | Group-Object { "$($_.name)|$($_.sdk)" })
    if ($groups.Count -eq 1) {
        $ipRoute = @(
            $android | Where-Object {
                $_.id -match '^\d{1,3}(\.\d{1,3}){3}:\d+$'
            }
        )
        if ($ipRoute.Count -eq 1) {
            return $ipRoute[0]
        }
    }

    $descriptions = ($android | ForEach-Object {
        "  $($_.id) ($($_.name), $($_.sdk))"
    }) -join [Environment]::NewLine
    throw "Multiple physical Android devices are available. Pass -DeviceId:`n$descriptions"
}

function Assert-MMDBPortAvailable {
    param(
        [Parameter(Mandatory = $true)]
        [int]$Port
    )

    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port)
    try {
        $listener.Start()
    }
    catch {
        throw "TCP port $Port is already in use. Stop the existing service or choose a clean development session."
    }
    finally {
        $listener.Stop()
    }
}

function Start-MMDBProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [string[]]$ArgumentList = @(),

        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory,

        [Parameter(Mandatory = $true)]
        [string]$LogPrefix
    )

    $stdout = Join-Path $script:MMDBTempDirectory "$LogPrefix.stdout.log"
    $stderr = Join-Path $script:MMDBTempDirectory "$LogPrefix.stderr.log"
    $parameters = @{
        FilePath = $FilePath
        WorkingDirectory = $WorkingDirectory
        RedirectStandardOutput = $stdout
        RedirectStandardError = $stderr
        WindowStyle = "Hidden"
        PassThru = $true
    }
    if ($ArgumentList.Count -gt 0) {
        $parameters.ArgumentList = $ArgumentList
    }
    $process = Start-Process @parameters
    $script:MMDBChildProcesses.Add($process)
    return $process
}

function Get-MMDBHttpResult {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url
    )

    try {
        $response = Invoke-WebRequest `
            -UseBasicParsing `
            -Uri $Url `
            -TimeoutSec 3 `
            -ErrorAction Stop
        return [PSCustomObject]@{
            StatusCode = [int]$response.StatusCode
            Body = $response.Content
        }
    }
    catch {
        if ($null -ne $_.Exception.Response) {
            $response = $_.Exception.Response
            $body = ""
            try {
                $stream = $response.GetResponseStream()
                if ($null -ne $stream) {
                    $reader = [IO.StreamReader]::new($stream)
                    try {
                        $body = $reader.ReadToEnd()
                    }
                    finally {
                        $reader.Dispose()
                    }
                }
            }
            catch {
                $body = ""
            }
            return [PSCustomObject]@{
                StatusCode = [int]$response.StatusCode
                Body = $body
            }
        }
        return $null
    }
}

function Wait-MMDBReadiness {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [string]$Url,

        [Parameter(Mandatory = $true)]
        [System.Diagnostics.Process]$Process,

        [Parameter(Mandatory = $true)]
        [int]$TimeoutSeconds,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Accept
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $Process.Refresh()
        if ($Process.HasExited) {
            throw "$Name exited during startup with code $($Process.ExitCode)."
        }

        $result = Get-MMDBHttpResult -Url $Url
        if ($null -ne $result -and -not [string]::IsNullOrWhiteSpace($result.Body)) {
            $payload = $null
            try {
                $payload = $result.Body | ConvertFrom-Json
            }
            catch {
                # A service may briefly return a non-JSON proxy/startup response.
            }

            if ($null -ne $payload) {
                if (& $Accept $result.StatusCode $payload) {
                    return $payload
                }

                if ($result.StatusCode -ge 400 -and
                    $payload.PSObject.Properties.Name -contains "status" -and
                    $payload.status -eq "unavailable") {
                    throw "$Name reported that a required component is unavailable."
                }
            }
        }

        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)

    throw "$Name did not become ready within $TimeoutSeconds seconds."
}

function Show-MMDBLogTail {
    param([string]$Prefix)

    foreach ($suffix in @("stdout", "stderr")) {
        $path = Join-Path $script:MMDBTempDirectory "$Prefix.$suffix.log"
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $lines = @(Get-Content -LiteralPath $path -Tail 40)
            if ($lines.Count -gt 0) {
                Write-Warning "$Prefix $suffix log tail:"
                $lines | ForEach-Object { Write-Warning $_ }
            }
        }
    }
}

function Stop-MMDBChildren {
    for ($index = $script:MMDBChildProcesses.Count - 1; $index -ge 0; $index--) {
        $process = $script:MMDBChildProcesses[$index]
        try {
            $process.Refresh()
            if (-not $process.HasExited) {
                Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                $process.WaitForExit(5000) | Out-Null
            }
        }
        catch {
            Write-Warning "Could not stop development process $($process.Id): $($_.Exception.Message)"
        }
        finally {
            $process.Dispose()
        }
    }
    $script:MMDBChildProcesses.Clear()
}

function Remove-MMDBTempDirectory {
    if ([string]::IsNullOrWhiteSpace($script:MMDBTempDirectory) -or
        -not (Test-Path -LiteralPath $script:MMDBTempDirectory)) {
        return
    }

    $resolved = [IO.Path]::GetFullPath($script:MMDBTempDirectory)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $leaf = Split-Path $resolved -Leaf
    if (-not $resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -or
        $leaf -notlike "mmdb-dev-*") {
        Write-Warning "Refusing to remove unexpected temporary path: $resolved"
        return
    }

    Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
}

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$aiDirectory = Join-Path $repoRoot "ai-service"
$backendDirectory = Join-Path $repoRoot "backend"
$mobileDirectory = Join-Path $repoRoot "mobile"

foreach ($requiredDirectory in @($aiDirectory, $backendDirectory, $mobileDirectory)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "Repository structure is incomplete: $requiredDirectory is missing."
    }
}

try {
    if ($HostOnly -and -not $ValidateOnly) {
        throw "-HostOnly is valid only together with -ValidateOnly."
    }

    $pythonPath = Join-Path $aiDirectory ".venv\Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
        throw "The existing Python virtual environment is missing at $pythonPath. Create it deliberately before launching; this script will not download large AI dependencies."
    }

    $goPath = Get-MMDBCommandPath -Name "go"
    $flutterPath = Get-MMDBCommandPath -Name "flutter"
    $ffmpegPath = Get-MMDBCommandPath -Name "ffmpeg" -FallbackPaths @(
        (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\ffmpeg.exe")
    )
    $script:MMDBAdbPath = Get-MMDBCommandPath -Name "adb" -FallbackPaths @(
        (Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe")
    )

    Invoke-MMDBCheck -Name "Python AI environment" -Action {
        & $pythonPath -c "import cv2, fastapi, ultralytics, uvicorn"
    }
    Invoke-MMDBCheck -Name "Go" -Action { & $goPath version }
    Invoke-MMDBCheck -Name "Flutter" -Action { & $flutterPath --version }
    Invoke-MMDBCheck -Name "FFmpeg" -Action {
        $ffmpegVersion = & $ffmpegPath -version 2>&1
        $ffmpegVersion | Select-Object -First 1
    }

    $modelPath = if ([string]::IsNullOrWhiteSpace($env:YOLO_MODEL_PATH)) {
        Join-Path $aiDirectory "yolo11n.pt"
    }
    elseif ([IO.Path]::IsPathRooted($env:YOLO_MODEL_PATH)) {
        $env:YOLO_MODEL_PATH
    }
    else {
        Join-Path $aiDirectory $env:YOLO_MODEL_PATH
    }
    if (-not (Test-Path -LiteralPath $modelPath -PathType Leaf)) {
        throw "YOLO model weights are missing at $modelPath. The launcher will not download them automatically."
    }

    if (-not $HostOnly) {
        $script:MMDBSelectedDevice = Get-MMDBAndroidDevice `
            -FlutterPath $flutterPath `
            -RequestedId $DeviceId
        & $script:MMDBAdbPath -s $script:MMDBSelectedDevice.id get-state | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "ADB cannot communicate with device $($script:MMDBSelectedDevice.id)."
        }
    }

    $developmentUserId = if ($HostOnly) {
        $null
    }
    else {
        Get-MMDBDevelopmentUserId
    }
    $repoDrive = Get-PSDrive -Name ([IO.Path]::GetPathRoot($repoRoot).Substring(0, 1))
    $freeGigabytes = [Math]::Round($repoDrive.Free / 1GB, 2)
    if ($freeGigabytes -lt 2) {
        throw "Only $freeGigabytes GB is free on the repository drive. Free space before building or running MMDB Vision."
    }
    Write-Host "Repository: $repoRoot"
    Write-Host "Free disk space: $freeGigabytes GB (no Docker images or models will be downloaded)"
    if ($HostOnly) {
        Write-Host "Android device: skipped by explicit host-only validation"
    }
    else {
        Write-Host "Android device: $($script:MMDBSelectedDevice.name) [$($script:MMDBSelectedDevice.id)]"
        Write-Host "Development identity: stable LocalAppData UUID"
    }
    Write-Host "YOLO weights: local file present ($((Get-Item -LiteralPath $modelPath).Length) bytes)"

    $whisperRoot = Join-Path $aiDirectory "models\whisper.cpp"
    $whisperModel = Join-Path $whisperRoot "ggml-small-q8_0.bin"
    $whisperBinary = Join-Path $whisperRoot "runtime\Release\whisper-cli.exe"
    if (-not (Test-Path -LiteralPath $whisperModel -PathType Leaf) -or
        -not (Test-Path -LiteralPath $whisperBinary -PathType Leaf)) {
        throw "Whisper Small Q8_0 or its runtime is missing. Run .\tools\download_whisper_cpp.ps1 before starting bilingual voice control."
    }
    Write-Host "Whisper speech: Small Q8_0 and local runtime present"

    $embeddingModel = Join-Path $aiDirectory "models\multilingual-e5-small"
    foreach ($embeddingFile in @(
        "config.json",
        "model.safetensors",
        "tokenizer.json",
        "tokenizer_config.json"
    )) {
        if (-not (Test-Path -LiteralPath (Join-Path $embeddingModel $embeddingFile) -PathType Leaf)) {
            throw "Local multilingual semantic-memory model is incomplete. Run .\tools\download_embedding_model.ps1 before starting."
        }
    }
    Write-Host "Semantic memory: local multilingual E5 model present"

    $faceModel = Join-Path $aiDirectory "face_detection_yunet_2026may.onnx"
    $faceModelSha256 = "EBAFCE4E3C118D6554634BE5C27AB333B4C047A9A8C3FAF1D7CF93101C22F0F0"
    if (-not (Test-Path -LiteralPath $faceModel -PathType Leaf)) {
        throw "YuNet privacy model is missing. Run .\tools\download_yunet_model.ps1 before enabling protected snapshots."
    }
    $actualFaceModelSha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $faceModel).Hash
    if ($actualFaceModelSha256 -ne $faceModelSha256) {
        throw "YuNet privacy model checksum mismatch at $faceModel."
    }
    Write-Host "Protected snapshots: checksum-pinned YuNet model present"

    $ocrModelDirectory = Join-Path $env:USERPROFILE ".EasyOCR\model"
    $ocrReady = (Test-Path -LiteralPath (Join-Path $ocrModelDirectory "craft_mlt_25k.pth")) -and
        (Test-Path -LiteralPath (Join-Path $ocrModelDirectory "arabic.pth"))
    if ($ocrReady) {
        Write-Host "OCR assets: local English/Arabic models present"
    }
    else {
        Write-Warning "OCR assets are incomplete. Camera and YOLO can start, but Read Text will report unavailable."
    }

    if ($ValidateOnly) {
        $scope = if ($HostOnly) { "host" } else { "host and Android device" }
        Write-Host "MMDB $scope prerequisites are valid." -ForegroundColor Green
        return
    }

    Assert-MMDBPortAvailable -Port 8000
    Assert-MMDBPortAvailable -Port 8080

    $script:MMDBTempDirectory = Join-Path (
        [IO.Path]::GetTempPath()
    ) ("mmdb-dev-{0}" -f [Guid]::NewGuid())
    New-Item -ItemType Directory -Path $script:MMDBTempDirectory | Out-Null

    $env:AI_SERVICE_TOKEN = New-MMDBRandomSecret
    $env:MMDB_JWT_SECRET = New-MMDBRandomSecret
    $env:MMDB_JWT_ISSUER = "mmdb-vision-dev"
    $env:MMDB_JWT_AUDIENCE = "mmdb-mobile-dev"
    $env:MMDB_DEVELOPMENT_MODE = "true"
    $env:MMDB_LISTEN_ADDR = "127.0.0.1:8080"
    $env:MMDB_DEV_USER_ID = $developmentUserId
    $env:AI_DETECT_URL = "http://127.0.0.1:8000/detect"
    $env:AI_OCR_URL = "http://127.0.0.1:8000/vision/ocr"
    $env:AI_SCENE_URL = "http://127.0.0.1:8000/vision/scene"
    $env:AI_QUESTION_URL = "http://127.0.0.1:8000/vision/question"
    $env:AI_OBJECT_SEARCH_URL = "http://127.0.0.1:8000/vision/search"
    $env:AI_EMBEDDING_URL = "http://127.0.0.1:8000/embeddings/text"
    $env:AI_HEALTH_URL = "http://127.0.0.1:8000/health"
    $env:AI_METRICS_URL = "http://127.0.0.1:8000/metrics/perception"
    $env:AI_PRIVACY_URL = "http://127.0.0.1:8000/privacy/redact"
    $env:AI_SPEECH_URL = "http://127.0.0.1:8000/speech/transcribe"
    $env:MMDB_EMBEDDINGS_ENABLED = "true"
    $env:MMDB_EMBEDDING_PROVIDER = "local"
    $env:MMDB_LOCAL_EMBEDDING_MODEL_PATH = $embeddingModel
    $env:MMDB_MEMORY_MEDIA_ENABLED = "true"
    $env:MMDB_FACE_MODEL_PATH = $faceModel
    $env:MMDB_FACE_MODEL_SHA256 = $faceModelSha256
    $memoryDirectory = Join-Path ([Environment]::GetFolderPath("LocalApplicationData")) "MMDBVision"
    New-Item -ItemType Directory -Path $memoryDirectory -Force | Out-Null
    $env:MMDB_LOCAL_MEMORY_PATH = Join-Path $memoryDirectory "visual-observations.json"
    $env:FFMPEG_PATH = $ffmpegPath

    if (-not $EnableDatabase) {
        foreach ($name in @(
            "DATABASE_URL",
            "PGHOST",
            "PGPORT",
            "PGDATABASE",
            "PGUSER",
            "PGPASSWORD",
            "PGSSLMODE"
        )) {
            Remove-Item "Env:$name" -ErrorAction SilentlyContinue
        }
        Write-Host "Database: disabled for this launch (use -EnableDatabase to retain configured PostgreSQL variables)"
    }

    $geminiSceneEnabled = $env:MMDB_SCENE_ANALYSIS_ENABLED -eq "true"
    $geminiQuestionsEnabled = $env:MMDB_VLM_ENABLED -eq "true"
    $geminiEmbeddingsEnabled = $env:MMDB_EMBEDDINGS_ENABLED -eq "true" -and
        $env:MMDB_EMBEDDING_PROVIDER -eq "gemini"
    if ($geminiSceneEnabled -or $geminiQuestionsEnabled -or $geminiEmbeddingsEnabled) {
        if ([string]::IsNullOrWhiteSpace($env:GEMINI_API_KEY)) {
            Write-Warning "Gemini was enabled but GEMINI_API_KEY is not configured. Local YOLO and OCR will continue."
        }
        else {
            Write-Host "Gemini: explicitly enabled with externally supplied credentials (scene=$geminiSceneEnabled, questions=$geminiQuestionsEnabled, embeddings=$geminiEmbeddingsEnabled)"
        }
    }
    else {
        Write-Host "Gemini: disabled (local camera, YOLO, OCR and grounded local answers remain available)"
    }

    $backendExecutable = Join-Path $script:MMDBTempDirectory "mmdb-backend.exe"
    Push-Location $backendDirectory
    try {
        Write-Host "Building the local Go backend..." -ForegroundColor Cyan
        & $goPath build -trimpath -o $backendExecutable .
        if ($LASTEXITCODE -ne 0 -or
            -not (Test-Path -LiteralPath $backendExecutable -PathType Leaf)) {
            throw "Go backend build failed."
        }
    }
    finally {
        Pop-Location
    }

    Write-Host "Starting Python AI service..." -ForegroundColor Cyan
    $aiProcess = Start-MMDBProcess `
        -FilePath $pythonPath `
        -ArgumentList @(
            "-m", "uvicorn", "api_app:app",
            "--host", "127.0.0.1",
            "--port", "8000",
            "--no-server-header"
        ) `
        -WorkingDirectory $aiDirectory `
        -LogPrefix "ai"

    try {
        $aiHealth = Wait-MMDBReadiness `
            -Name "Python AI service" `
            -Url "http://127.0.0.1:8000/health" `
            -Process $aiProcess `
            -TimeoutSeconds 120 `
            -Accept {
                param($statusCode, $payload)
                return $statusCode -eq 200 -and
                    $payload.components.detection.status -eq "ready"
            }
    }
    catch {
        Show-MMDBLogTail -Prefix "ai"
        throw
    }
    Write-Host "Python ready: detection=$($aiHealth.components.detection.status), OCR=$($aiHealth.components.ocr.status)" -ForegroundColor Green

    # The provider key is needed only by the already-started Python process.
    # Do not let Go, Gradle, ADB or Flutter inherit it.
    Remove-Item Env:GEMINI_API_KEY -ErrorAction SilentlyContinue

    Write-Host "Starting Go coordination service..." -ForegroundColor Cyan
    $backendProcess = Start-MMDBProcess `
        -FilePath $backendExecutable `
        -ArgumentList @() `
        -WorkingDirectory $backendDirectory `
        -LogPrefix "backend"

    try {
        $backendHealth = Wait-MMDBReadiness `
            -Name "Go backend" `
            -Url "http://127.0.0.1:8080/health" `
            -Process $backendProcess `
            -TimeoutSeconds 30 `
            -Accept {
                param($statusCode, $payload)
                return $statusCode -eq 200 -and
                    $payload.status -in @("ok", "degraded")
            }
    }
    catch {
        Show-MMDBLogTail -Prefix "backend"
        throw
    }
    Write-Host "Backend ready: database=$($backendHealth.database), memory=$($backendHealth.memory)" -ForegroundColor Green

    & $script:MMDBAdbPath `
        -s $script:MMDBSelectedDevice.id `
        reverse tcp:8080 tcp:8080 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not create adb reverse tcp:8080 for $($script:MMDBSelectedDevice.id)."
    }
    $script:MMDBReverseCreated = $true

    Write-Host "Launching Flutter. Press q in Flutter to stop the app and all development services." -ForegroundColor Green
    $flutterRunner = Join-Path $PSScriptRoot "run_flutter_dev.ps1"
    & $flutterRunner `
        -DeviceId $script:MMDBSelectedDevice.id `
        -SignalingUrl "http://127.0.0.1:8080/webrtc/offer" `
        -UserId $developmentUserId `
        -TokenLifetimeSeconds $TokenLifetimeSeconds `
        -PythonExecutable $pythonPath
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter exited with code $LASTEXITCODE."
    }
}
catch {
    Write-Error $_
}
finally {
    Write-Host "Stopping MMDB development services..."
    Stop-MMDBChildren

    if ($script:MMDBReverseCreated -and
        $null -ne $script:MMDBAdbPath -and
        $null -ne $script:MMDBSelectedDevice) {
        & $script:MMDBAdbPath `
            -s $script:MMDBSelectedDevice.id `
            reverse --remove tcp:8080 2>$null | Out-Null
    }

    Remove-MMDBTempDirectory
    Restore-MMDBEnvironment
}
