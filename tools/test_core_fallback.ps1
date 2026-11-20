[CmdletBinding()]
param(
    [ValidateRange(1024, 65535)]
    [int]$AIPort = 8000,

    [ValidateRange(1024, 65535)]
    [int]$BackendPort = 8080
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$auditDirectory = [IO.Path]::GetFullPath((
    Join-Path $tempRoot ("mmdb-core-audit-{0}" -f [Guid]::NewGuid())
))
$auditLeaf = Split-Path $auditDirectory -Leaf
if (-not $auditDirectory.StartsWith(
        $tempRoot,
        [StringComparison]::OrdinalIgnoreCase
    ) -or $auditLeaf -notlike "mmdb-core-audit-*") {
    throw "Refusing an unexpected audit directory."
}

$environmentNames = @(
    "AI_SERVICE_TOKEN",
    "MMDB_JWT_SECRET",
    "MMDB_JWT_ISSUER",
    "MMDB_JWT_AUDIENCE",
    "MMDB_LISTEN_ADDR",
    "MMDB_LOCAL_MEMORY_PATH",
    "YOLO_MODEL_PATH",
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
    "MMDB_SCENE_ANALYSIS_ENABLED",
    "MMDB_VLM_ENABLED",
    "MMDB_EMBEDDINGS_ENABLED",
    "GEMINI_API_KEY",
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

function New-MMDBAuditSecret {
    $bytes = New-Object byte[] 48
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
        return [Convert]::ToBase64String($bytes)
    }
    finally {
        $generator.Dispose()
    }
}

function Assert-MMDBAuditPortAvailable {
    param([Parameter(Mandatory = $true)][int]$Port)

    $listener = [Net.Sockets.TcpListener]::new(
        [Net.IPAddress]::Loopback,
        $Port
    )
    try {
        $listener.Start()
    }
    catch {
        throw "TCP port $Port is already in use; the isolated fallback audit did not run."
    }
    finally {
        $listener.Stop()
    }
}

function Wait-MMDBAuditHealth {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][Diagnostics.Process]$Process,
        [Parameter(Mandatory = $true)][int]$TimeoutSeconds
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $Process.Refresh()
        if ($Process.HasExited) {
            throw "A fallback-audit service exited with code $($Process.ExitCode)."
        }
        try {
            return Invoke-RestMethod -Uri $Url -TimeoutSec 3
        }
        catch {
            Start-Sleep -Milliseconds 500
        }
    }
    throw "Timed out waiting for $Url."
}

$backendExecutable = Join-Path $auditDirectory "mmdb-backend.exe"
$aiStdout = Join-Path $auditDirectory "ai.stdout.log"
$aiStderr = Join-Path $auditDirectory "ai.stderr.log"
$backendStdout = Join-Path $auditDirectory "backend.stdout.log"
$backendStderr = Join-Path $auditDirectory "backend.stderr.log"
$memoryPath = Join-Path $auditDirectory "visual-observations.json"
$artifacts = @(
    $backendExecutable,
    $aiStdout,
    $aiStderr,
    $backendStdout,
    $backendStderr,
    $memoryPath
)
$aiProcess = $null
$backendProcess = $null

try {
    if ($AIPort -eq $BackendPort) {
        throw "AI and backend audit ports must be different."
    }
    Assert-MMDBAuditPortAvailable -Port $AIPort
    Assert-MMDBAuditPortAvailable -Port $BackendPort
    New-Item -ItemType Directory -Path $auditDirectory | Out-Null

    $env:AI_SERVICE_TOKEN = New-MMDBAuditSecret
    $env:MMDB_JWT_SECRET = New-MMDBAuditSecret
    $env:MMDB_JWT_ISSUER = "mmdb-core-audit"
    $env:MMDB_JWT_AUDIENCE = "mmdb-core-audit-mobile"
    $env:MMDB_LISTEN_ADDR = "127.0.0.1:$BackendPort"
    $env:MMDB_LOCAL_MEMORY_PATH = $memoryPath
    $env:YOLO_MODEL_PATH = Join-Path $repoRoot "ai-service\yolo11n.pt"
    $env:AI_DETECT_URL = "http://127.0.0.1:$AIPort/detect"
    $env:AI_OCR_URL = "http://127.0.0.1:$AIPort/vision/ocr"
    $env:AI_SCENE_URL = "http://127.0.0.1:$AIPort/vision/scene"
    $env:AI_QUESTION_URL = "http://127.0.0.1:$AIPort/vision/question"
    $env:AI_OBJECT_SEARCH_URL = "http://127.0.0.1:$AIPort/vision/search"
    $env:AI_EMBEDDING_URL = "http://127.0.0.1:$AIPort/embeddings/text"
    $env:AI_HEALTH_URL = "http://127.0.0.1:$AIPort/health"
    $env:AI_METRICS_URL = "http://127.0.0.1:$AIPort/metrics/perception"
    $env:AI_PRIVACY_URL = "http://127.0.0.1:$AIPort/privacy/redact"
    $env:AI_SPEECH_URL = "http://127.0.0.1:$AIPort/speech/transcribe"
    $env:MMDB_SCENE_ANALYSIS_ENABLED = "false"
    $env:MMDB_VLM_ENABLED = "false"
    $env:MMDB_EMBEDDINGS_ENABLED = "false"
    foreach ($name in @(
        "GEMINI_API_KEY",
        "DATABASE_URL",
        "PGHOST",
        "PGPORT",
        "PGDATABASE",
        "PGUSER",
        "PGPASSWORD",
        "PGSSLMODE"
    )) {
        [Environment]::SetEnvironmentVariable(
            $name,
            $null,
            [EnvironmentVariableTarget]::Process
        )
    }

    Push-Location (Join-Path $repoRoot "backend")
    try {
        & go build -trimpath -o $backendExecutable .
        if ($LASTEXITCODE -ne 0) {
            throw "The fallback-audit backend build failed."
        }
    }
    finally {
        Pop-Location
    }

    $python = Join-Path $repoRoot "ai-service\.venv\Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
        throw "The AI virtual environment is missing at $python. Create it and install requirements.txt before running the fallback audit."
    }
    $aiProcess = Start-Process `
        -FilePath $python `
        -ArgumentList @(
            "-m", "uvicorn", "api_app:app",
            "--host", "127.0.0.1", "--port", $AIPort,
            "--no-server-header"
        ) `
        -WorkingDirectory (Join-Path $repoRoot "ai-service") `
        -RedirectStandardOutput $aiStdout `
        -RedirectStandardError $aiStderr `
        -WindowStyle Hidden `
        -PassThru

    $aiHealth = Wait-MMDBAuditHealth `
        -Url "http://127.0.0.1:$AIPort/health" `
        -Process $aiProcess `
        -TimeoutSeconds 120
    if ($aiHealth.status -ne "ok") {
        throw "Local YOLO did not become ready."
    }

    $backendProcess = Start-Process `
        -FilePath $backendExecutable `
        -WorkingDirectory (Join-Path $repoRoot "backend") `
        -RedirectStandardOutput $backendStdout `
        -RedirectStandardError $backendStderr `
        -WindowStyle Hidden `
        -PassThru

    $backendHealth = Wait-MMDBAuditHealth `
        -Url "http://127.0.0.1:$BackendPort/health" `
        -Process $backendProcess `
        -TimeoutSeconds 30
    if ($backendHealth.status -ne "ok" -or
        $backendHealth.database -ne "disabled" -or
        $backendHealth.memory -ne "local-text") {
        throw "Core fallback health is incorrect."
    }
    if ($aiHealth.components.questionAnswering.status -ne "disabled" -or
        $aiHealth.components.embeddings.status -ne "disabled") {
        throw "Optional provider components were not disabled."
    }

    $mobileToken = (& $python `
        (Join-Path $repoRoot "tools\generate_dev_token.py") `
        --user-id "11111111-1111-4111-8111-111111111111" `
        --lifetime-seconds 300) -join ""
    $mobilePreflight = Invoke-RestMethod `
        -Uri "http://127.0.0.1:$BackendPort/api/v1/mobile/preflight" `
        -Headers @{ Authorization = "Bearer $mobileToken" } `
        -TimeoutSec 5
    if ($mobilePreflight.status -ne "ready" -or
        $mobilePreflight.service -ne "mmdb-backend" -or
        $mobilePreflight.signalingProtocol -ne 1 -or
        $mobilePreflight.dataChannelProtocol -ne 1) {
        throw "Authenticated mobile preflight is incompatible."
    }

    $logs = (
        Get-Content `
            -LiteralPath $aiStdout, $aiStderr, $backendStdout, $backendStderr `
            -Raw
    ) -join [Environment]::NewLine
    if ($logs.Contains($env:AI_SERVICE_TOKEN) -or
        $logs.Contains($env:MMDB_JWT_SECRET) -or
        $logs.Contains($mobileToken)) {
        throw "A generated credential appeared in service logs."
    }
    $mobileToken = $null

    Write-Host "Local core fallback audit passed." -ForegroundColor Green
    Write-Host "AI detection: $($aiHealth.components.detection.status)"
    Write-Host "AI questions: $($aiHealth.components.questionAnswering.status)"
    Write-Host "AI embeddings: $($aiHealth.components.embeddings.status)"
    Write-Host "Backend database: $($backendHealth.database)"
    Write-Host "Backend memory: $($backendHealth.memory)"
    Write-Host "Authenticated mobile preflight: compatible"
    Write-Host "Generated credentials in service logs: absent"
}
catch {
    foreach ($logPath in @(
        $aiStdout,
        $aiStderr,
        $backendStdout,
        $backendStderr
    )) {
        if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            $lines = @(Get-Content -LiteralPath $logPath -Tail 40)
            if ($lines.Count -gt 0) {
                Write-Warning "$(Split-Path $logPath -Leaf) tail:"
                $lines | ForEach-Object { Write-Warning $_ }
            }
        }
    }
    throw
}
finally {
    foreach ($process in @($backendProcess, $aiProcess)) {
        if ($null -eq $process) {
            continue
        }
        try {
            $process.Refresh()
            if (-not $process.HasExited) {
                Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                $process.WaitForExit(5000) | Out-Null
            }
        }
        finally {
            $process.Dispose()
        }
    }

    foreach ($path in $artifacts) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Remove-Item -LiteralPath $path -Force
        }
    }
    if (Test-Path -LiteralPath $auditDirectory -PathType Container) {
        $remaining = @(Get-ChildItem -LiteralPath $auditDirectory -Force)
        if ($remaining.Count -eq 0) {
            Remove-Item -LiteralPath $auditDirectory -Force
        }
        else {
            Write-Warning "Audit directory was not empty and was retained: $auditDirectory"
        }
    }

    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable(
            $name,
            $savedEnvironment[$name],
            [EnvironmentVariableTarget]::Process
        )
    }
}
