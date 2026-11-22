[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("start", "stop", "restart", "status", "logs", "test")]
    [string]$Command,

    [string]$DeviceId,

    [switch]$NoPhone,

    [switch]$SkipBuildInstall,

    [switch]$RecreateApplication,

    [switch]$Follow,

    [ValidateRange(1, 10000)]
    [int]$Tail = 100,

    [ValidateSet(
        "ai-service",
        "database",
        "database-migrate",
        "backend",
        "dashboard"
    )]
    [string[]]$Service,

    [switch]$SkipIntegration
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$composeFile = Join-Path $repoRoot "compose.yml"
$environmentFile = Join-Path $repoRoot ".env"
$environmentExample = Join-Path $repoRoot ".env.example"
$androidLauncher = Join-Path $repoRoot "tools\run_docker_flutter_dev.ps1"
$hostValidator = Join-Path $repoRoot "tools\start_mmdb_dev.ps1"
$fallbackAudit = Join-Path $repoRoot "tools\test_core_fallback.ps1"
$packageName = "com.mmdbvision.mobile"
$deviceConfigName = "mmdb_development_config.json"
$composeProject = "mmdb-vision"
$requiredServices = @("database", "ai-service", "backend", "dashboard")

foreach ($requiredPath in @(
    $composeFile,
    $environmentExample,
    $androidLauncher,
    $hostValidator,
    $fallbackAudit
)) {
    if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
        throw "The MMDB repository is incomplete: $requiredPath is missing."
    }
}

function Get-MMDBCommandPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [string[]]$FallbackPaths = @()
    )

    $commandInfo = Get-Command $Name -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -ne $commandInfo -and
        -not [string]::IsNullOrWhiteSpace($commandInfo.Source)) {
        return $commandInfo.Source
    }
    foreach ($candidate in $FallbackPaths) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }
    throw "Required command '$Name' was not found."
}

function New-MMDBRandomSecret {
    $bytes = New-Object byte[] 48
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
        return [Convert]::ToBase64String($bytes).TrimEnd('=')
            .Replace('+', '-')
            .Replace('/', '_')
    }
    finally {
        $generator.Dispose()
    }
}

function Get-MMDBDevelopmentUserId {
    $identityDirectory = Join-Path (
        [Environment]::GetFolderPath("LocalApplicationData")
    ) "MMDBVision"
    $identityPath = Join-Path $identityDirectory "development-user-id.txt"
    if (Test-Path -LiteralPath $identityPath -PathType Leaf) {
        $stored = (Get-Content -LiteralPath $identityPath -Raw).Trim()
        $parsed = [Guid]::Empty
        if (-not [Guid]::TryParse($stored, [ref]$parsed)) {
            throw "The stored MMDB development user ID is invalid."
        }
        return $parsed.ToString()
    }

    New-Item -ItemType Directory -Path $identityDirectory -Force | Out-Null
    $created = [Guid]::NewGuid().ToString()
    [IO.File]::WriteAllText($identityPath, $created)
    return $created
}

function Read-MMDBEnvironmentValues {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
            $values[$Matches[1]] = $Matches[2].Trim()
        }
    }
    return $values
}

function Assert-MMDBEnvironment {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $values = Read-MMDBEnvironmentValues -Path $Path
    foreach ($name in @(
        "POSTGRES_PASSWORD",
        "POSTGRES_APP_PASSWORD",
        "AI_SERVICE_TOKEN",
        "MMDB_JWT_SECRET"
    )) {
        $value = [string]$values[$name]
        if ($value.Length -lt 32 -or $value -like "REPLACE_*") {
            throw "$name in .env must be a unique value of at least 32 characters."
        }
    }

    if ([string]$values["MMDB_DEVELOPMENT_MODE"] -eq "true") {
        $userId = [Guid]::Empty
        if (-not [Guid]::TryParse(
                [string]$values["MMDB_DEV_USER_ID"],
                [ref]$userId
            )) {
            throw "MMDB_DEV_USER_ID in .env must be a UUID in development mode."
        }
    }
    else {
        Write-Warning (
            "MMDB_DEVELOPMENT_MODE is not true in the existing .env. " +
            "The loopback dashboard session is disabled; only the Advanced " +
            "bearer-token workflow will authenticate until this is configured."
        )
    }
}

function Initialize-MMDBEnvironment {
    if (Test-Path -LiteralPath $environmentFile -PathType Leaf) {
        Assert-MMDBEnvironment -Path $environmentFile
        return
    }

    $content = Get-Content -LiteralPath $environmentExample -Raw
    $content = $content.Replace(
        "REPLACE_WITH_A_LONG_RANDOM_PASSWORD",
        (New-MMDBRandomSecret)
    )
    $content = $content.Replace(
        "REPLACE_WITH_ANOTHER_LONG_RANDOM_PASSWORD",
        (New-MMDBRandomSecret)
    )
    $content = $content.Replace(
        "REPLACE_WITH_A_RANDOM_TOKEN_AT_LEAST_32_CHARACTERS",
        (New-MMDBRandomSecret)
    )
    $content = $content.Replace(
        "REPLACE_WITH_A_RANDOM_HMAC_SECRET_AT_LEAST_32_CHARACTERS",
        (New-MMDBRandomSecret)
    )
    $content = $content -replace (
        '(?m)^MMDB_DEVELOPMENT_MODE=false\s*$'
    ), 'MMDB_DEVELOPMENT_MODE=true'
    $content = $content -replace (
        '(?m)^MMDB_DEV_USER_ID=.*$'
    ), ("MMDB_DEV_USER_ID={0}" -f (Get-MMDBDevelopmentUserId))
    [IO.File]::WriteAllText(
        $environmentFile,
        $content,
        [Text.UTF8Encoding]::new($false)
    )
    Write-Host "Created a Git-ignored local .env with random development secrets."
    Assert-MMDBEnvironment -Path $environmentFile
}

function Get-MMDBComposeEnvironmentFile {
    if (Test-Path -LiteralPath $environmentFile -PathType Leaf) {
        return $environmentFile
    }
    return $environmentExample
}

function Get-MMDBDashboardPort {
    $path = Get-MMDBComposeEnvironmentFile
    $values = Read-MMDBEnvironmentValues -Path $path
    $configured = 0
    if ([int]::TryParse(
            [string]$values["MMDB_DASHBOARD_PORT"],
            [ref]$configured
        ) -and $configured -ge 1024 -and $configured -le 65535) {
        return $configured
    }
    return 5173
}

$docker = Get-MMDBCommandPath -Name "docker"

function Get-MMDBComposeBaseArguments {
    param([string]$EnvironmentPath = (Get-MMDBComposeEnvironmentFile))

    return @(
        "compose",
        "--project-directory", $repoRoot,
        "--env-file", $EnvironmentPath,
        "-f", $composeFile
    )
}

function Invoke-MMDBCompose {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [string]$EnvironmentPath = (Get-MMDBComposeEnvironmentFile)
    )

    $baseArguments = Get-MMDBComposeBaseArguments `
        -EnvironmentPath $EnvironmentPath
    & $docker @baseArguments @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Docker Compose failed: $($Arguments -join ' ')"
    }
}

function Test-MMDBDockerEngine {
    $savedPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        & $docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
        return $LASTEXITCODE -eq 0
    }
    finally {
        $ErrorActionPreference = $savedPreference
    }
}

function Start-MMDBDockerDesktop {
    if (Test-MMDBDockerEngine) {
        return
    }

    $candidates = @(
        (Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\DockerDesktop\Docker Desktop.exe"),
        (Join-Path $env:LOCALAPPDATA "Docker\Docker Desktop.exe")
    )
    $desktop = $candidates |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        Select-Object -First 1
    if ($null -eq $desktop) {
        throw "Docker Desktop is not running and its launcher was not found."
    }
    if (-not (Get-Process -Name "Docker Desktop" -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $desktop -WindowStyle Hidden
    }

    Write-Host "Waiting for Docker Desktop..."
    $deadline = [DateTime]::UtcNow.AddMinutes(2)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-MMDBDockerEngine) {
            return
        }
        Start-Sleep -Seconds 2
    }
    throw "Docker Desktop did not become ready within two minutes."
}

function Get-MMDBComposeContainerId {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServiceName
    )

    $ids = @(& $docker ps -aq `
        --filter "label=com.docker.compose.project=$composeProject" `
        --filter "label=com.docker.compose.service=$ServiceName")
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect Compose service '$ServiceName'."
    }
    $ids = @($ids | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($ids.Count -gt 1) {
        throw "Multiple containers exist for MMDB service '$ServiceName'."
    }
    if ($ids.Count -eq 0) {
        return $null
    }
    return $ids[0].Trim()
}

function Wait-MMDBServiceHealthy {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServiceName,

        [ValidateRange(10, 600)]
        [int]$TimeoutSeconds = 300
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $containerId = Get-MMDBComposeContainerId -ServiceName $ServiceName
        if ($null -ne $containerId) {
            $stateJson = (& $docker inspect --format '{{json .State}}' $containerId) -join ""
            if ($LASTEXITCODE -ne 0) {
                throw "Could not inspect MMDB service '$ServiceName'."
            }
            $state = $stateJson | ConvertFrom-Json
            if ($state.Status -in @("exited", "dead")) {
                throw "MMDB service '$ServiceName' stopped before becoming healthy."
            }
            if ($state.Status -eq "running" -and
                $null -ne $state.Health -and
                $state.Health.Status -eq "healthy") {
                return
            }
        }
        Start-Sleep -Seconds 2
    }
    throw "MMDB service '$ServiceName' did not become healthy in time."
}

function Get-MMDBHttpStatus {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url
    )

    try {
        $response = Invoke-WebRequest `
            -UseBasicParsing `
            -Uri $Url `
            -TimeoutSec 10
        return [int]$response.StatusCode
    }
    catch {
        if ($null -ne $_.Exception.Response) {
            return [int]$_.Exception.Response.StatusCode
        }
        return 0
    }
}

function Assert-MMDBApplicationCompatibility {
    $dashboardPort = Get-MMDBDashboardPort
    $backendStatus = Get-MMDBHttpStatus `
        -Url "http://127.0.0.1:8080/api/v1/system"
    $dashboardStatus = Get-MMDBHttpStatus `
        -Url "http://127.0.0.1:$dashboardPort/"
    $proxyStatus = Get-MMDBHttpStatus `
        -Url "http://127.0.0.1:$dashboardPort/api/v1/system"

    if ($dashboardStatus -ne 200) {
        throw "The dashboard root did not return HTTP 200."
    }
    if ($backendStatus -ne 401 -or $proxyStatus -ne 401) {
        throw (
            "The preserved backend container predates the authenticated " +
            "dashboard API (backend HTTP $backendStatus, proxy HTTP " +
            "$proxyStatus). Review the controlled migration, then run " +
            ".\mmdb.ps1 start -RecreateApplication to rebuild only the " +
            "backend and dashboard while preserving AI, PostgreSQL, and " +
            "named volumes."
        )
    }
}

function Start-MMDBHostStack {
    Start-MMDBDockerDesktop
    Initialize-MMDBEnvironment
    Write-Host "Starting the fixed '$composeProject' Compose project without recreating existing containers..."
    Invoke-MMDBCompose -Arguments @("up", "-d", "--no-recreate") `
        -EnvironmentPath $environmentFile

    if ($RecreateApplication) {
        Write-Host "Rebuilding only backend and dashboard; database and AI containers remain intact..."
        Invoke-MMDBCompose -Arguments @(
            "up", "-d", "--build", "--force-recreate", "--no-deps",
            "backend", "dashboard"
        ) -EnvironmentPath $environmentFile
    }

    foreach ($serviceName in $requiredServices) {
        Write-Host "Waiting for $serviceName..."
        Wait-MMDBServiceHealthy -ServiceName $serviceName
    }
    Assert-MMDBApplicationCompatibility
    Write-Host "MMDB host services are healthy." -ForegroundColor Green
    Write-Host "Dashboard: http://127.0.0.1:$(Get-MMDBDashboardPort)"
    Write-Host "Backend:   http://127.0.0.1:8080/health"
}

function Get-MMDBAdbPath {
    return Get-MMDBCommandPath -Name "adb" -FallbackPaths @(
        (Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe")
    )
}

function Get-MMDBPhysicalAndroidDevices {
    param([switch]$Optional)

    $adb = $null
    try {
        $adb = Get-MMDBAdbPath
    }
    catch {
        if ($Optional) {
            return @()
        }
        throw
    }

    $output = @(& $adb devices -l)
    if ($LASTEXITCODE -ne 0) {
        if ($Optional) {
            return @()
        }
        throw "ADB could not enumerate Android devices."
    }

    $devices = [Collections.Generic.List[object]]::new()
    foreach ($line in $output) {
        if ($line -notmatch '^(\S+)\s+device\s+(.+)$') {
            continue
        }
        $id = $Matches[1]
        $properties = $Matches[2]
        if ($id -match '^emulator-' -or
            $properties -match '(?:^|\s)(?:product|model|device):(?:sdk|generic)') {
            continue
        }
        $model = if ($properties -match '(?:^|\s)model:([^\s]+)') {
            $Matches[1]
        }
        else {
            "Android"
        }
        $devices.Add([pscustomobject]@{ Id = $id; Model = $model })
    }
    return @($devices)
}

function Start-MMDBPhoneIfAvailable {
    if ($NoPhone) {
        Write-Host "Android launch skipped by -NoPhone."
        return
    }

    $devices = @(Get-MMDBPhysicalAndroidDevices -Optional)
    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
        $devices = @($devices | Where-Object { $_.Id -eq $DeviceId })
        if ($devices.Count -ne 1) {
            throw "The requested authorized physical Android device is not connected."
        }
    }
    elseif ($devices.Count -eq 0) {
        Write-Host "No authorized physical Android device is connected; host services remain running."
        return
    }
    elseif ($devices.Count -gt 1) {
        Write-Warning "Multiple physical Android devices are connected. Host services are running; pass -DeviceId to launch one."
        return
    }

    $selected = $devices[0]
    Write-Host "Launching MMDB Vision on $($selected.Model) [$($selected.Id)]..."
    $arguments = @{ DeviceId = $selected.Id }
    if ($SkipBuildInstall) {
        $arguments.SkipBuildInstall = $true
    }
    & $androidLauncher @arguments
    if (-not $?) {
        throw "The secure Android launcher failed."
    }
}

function Stop-MMDBPhoneSessions {
    $devices = @(Get-MMDBPhysicalAndroidDevices -Optional)
    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
        $devices = @($devices | Where-Object { $_.Id -eq $DeviceId })
    }
    if ($devices.Count -eq 0) {
        return
    }

    $adb = Get-MMDBAdbPath
    $savedPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        foreach ($device in $devices) {
            & $adb -s $device.Id shell am force-stop $packageName 2>$null |
                Out-Null
            & $adb -s $device.Id shell run-as $packageName `
                rm -f "files/$deviceConfigName" 2>$null | Out-Null
            & $adb -s $device.Id reverse --remove tcp:8080 2>$null | Out-Null
        }
    }
    finally {
        $ErrorActionPreference = $savedPreference
    }
}

function Stop-MMDBHostStack {
    if (-not (Test-MMDBDockerEngine)) {
        Write-Host "Docker is not running; no MMDB host service was stopped."
        return
    }
    Stop-MMDBPhoneSessions
    Invoke-MMDBCompose -Arguments @("stop", "--timeout", "30")
    Write-Host "MMDB containers are stopped. Named volumes and images were preserved." -ForegroundColor Green
}

function Show-MMDBStatus {
    if (-not (Test-MMDBDockerEngine)) {
        Write-Warning "Docker is not running."
        return
    }

    $rows = [Collections.Generic.List[object]]::new()
    foreach ($serviceName in @(
        "database",
        "database-migrate",
        "ai-service",
        "backend",
        "dashboard"
    )) {
        $containerId = Get-MMDBComposeContainerId -ServiceName $serviceName
        if ($null -eq $containerId) {
            $rows.Add([pscustomobject]@{
                Service = $serviceName
                State = "missing"
                Health = "-"
                Container = "-"
            })
            continue
        }
        $details = ((& $docker inspect $containerId) -join "`n") |
            ConvertFrom-Json
        $hasHealth = $details[0].State.PSObject.Properties.Name -contains "Health"
        $health = if ($hasHealth -and $null -ne $details[0].State.Health) {
            $details[0].State.Health.Status
        }
        elseif ($serviceName -eq "database-migrate" -and
            $details[0].State.ExitCode -eq 0) {
            "completed"
        }
        else {
            "-"
        }
        $rows.Add([pscustomobject]@{
            Service = $serviceName
            State = $details[0].State.Status
            Health = $health
            Container = $details[0].Name.TrimStart('/')
        })
    }
    $rows | Format-Table -AutoSize

    try {
        $health = Invoke-RestMethod `
            -Uri "http://127.0.0.1:8080/health" `
            -TimeoutSec 5
        Write-Host "Backend aggregate status: $($health.status)"
    }
    catch {
        Write-Warning "Backend health endpoint is not reachable."
    }

    $backendAPIStatus = Get-MMDBHttpStatus `
        -Url "http://127.0.0.1:8080/api/v1/system"
    $dashboardPort = Get-MMDBDashboardPort
    $dashboardAPIStatus = Get-MMDBHttpStatus `
        -Url "http://127.0.0.1:$dashboardPort/api/v1/system"
    if ($backendAPIStatus -eq 401 -and $dashboardAPIStatus -eq 401) {
        Write-Host "Authenticated dashboard API: ready"
    }
    else {
        Write-Warning (
            "Authenticated dashboard API: incompatible " +
            "(backend HTTP $backendAPIStatus, proxy HTTP $dashboardAPIStatus)"
        )
    }

    $devices = @(Get-MMDBPhysicalAndroidDevices -Optional)
    if ($devices.Count -eq 0) {
        Write-Host "Physical Android devices: none"
    }
    else {
        Write-Host "Physical Android devices:"
        $devices | ForEach-Object { Write-Host "  $($_.Id) ($($_.Model))" }
    }
}

function Invoke-MMDBNative {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [string[]]$Arguments = @(),

        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory
    )

    Push-Location $WorkingDirectory
    try {
        & $FilePath @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "Command failed ($FilePath $($Arguments -join ' '))."
        }
    }
    finally {
        Pop-Location
    }
}

function Get-MMDBFreeTcpPort {
    $listener = [Net.Sockets.TcpListener]::new(
        [Net.IPAddress]::Loopback,
        0
    )
    try {
        $listener.Start()
        return ([Net.IPEndPoint]$listener.LocalEndpoint).Port
    }
    finally {
        $listener.Stop()
    }
}

function Invoke-MMDBTests {
    $powershell = Join-Path $PSHOME "powershell.exe"
    if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) {
        $powershell = Get-MMDBCommandPath -Name "powershell"
    }
    $go = Get-MMDBCommandPath -Name "go"
    $flutter = Get-MMDBCommandPath -Name "flutter"
    $npm = Get-MMDBCommandPath -Name "npm"
    $python = Join-Path $repoRoot "ai-service\.venv\Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
        throw "The AI test environment is missing at $python."
    }

    Write-Host "[1/6] Validating Compose and host prerequisites..." -ForegroundColor Cyan
    Invoke-MMDBCompose -Arguments @("config", "--quiet") `
        -EnvironmentPath $environmentExample
    Invoke-MMDBNative -FilePath $powershell -WorkingDirectory $repoRoot `
        -Arguments @(
            "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
            $hostValidator, "-ValidateOnly", "-HostOnly"
        )

    Write-Host "[2/6] Testing Go backend..." -ForegroundColor Cyan
    Invoke-MMDBNative -FilePath $go -WorkingDirectory (Join-Path $repoRoot "backend") `
        -Arguments @("test", "./...")
    Invoke-MMDBNative -FilePath $go -WorkingDirectory (Join-Path $repoRoot "backend") `
        -Arguments @("vet", "./...")
    Invoke-MMDBNative -FilePath $go -WorkingDirectory (Join-Path $repoRoot "backend") `
        -Arguments @("build", "./...")

    Write-Host "[3/6] Testing Python AI service..." -ForegroundColor Cyan
    $aiDirectory = Join-Path $repoRoot "ai-service"
    Invoke-MMDBNative -FilePath $python -WorkingDirectory $aiDirectory `
        -Arguments @("-m", "ruff", "check", ".")
    $pythonFiles = @(Get-ChildItem -LiteralPath $aiDirectory -File -Filter "*.py" |
        ForEach-Object { $_.FullName })
    Invoke-MMDBNative -FilePath $python -WorkingDirectory $aiDirectory `
        -Arguments (@("-m", "py_compile") + $pythonFiles)
    Invoke-MMDBNative -FilePath $python -WorkingDirectory $aiDirectory `
        -Arguments @("-m", "unittest", "discover", "-p", "test_*.py")

    Write-Host "[4/6] Testing Flutter mobile app..." -ForegroundColor Cyan
    $mobileDirectory = Join-Path $repoRoot "mobile"
    Invoke-MMDBNative -FilePath $flutter -WorkingDirectory $mobileDirectory `
        -Arguments @("pub", "get")
    Invoke-MMDBNative -FilePath $flutter -WorkingDirectory $mobileDirectory `
        -Arguments @("analyze")
    Invoke-MMDBNative -FilePath $flutter -WorkingDirectory $mobileDirectory `
        -Arguments @("test")

    Write-Host "[5/6] Testing dashboard..." -ForegroundColor Cyan
    $dashboardDirectory = Join-Path $repoRoot "dashboard"
    Invoke-MMDBNative -FilePath $npm -WorkingDirectory $dashboardDirectory `
        -Arguments @("ci", "--ignore-scripts")
    Invoke-MMDBNative -FilePath $npm -WorkingDirectory $dashboardDirectory `
        -Arguments @("run", "typecheck")
    Invoke-MMDBNative -FilePath $npm -WorkingDirectory $dashboardDirectory `
        -Arguments @("test")
    Invoke-MMDBNative -FilePath $npm -WorkingDirectory $dashboardDirectory `
        -Arguments @("run", "build")
    Invoke-MMDBNative -FilePath $npm -WorkingDirectory $dashboardDirectory `
        -Arguments @("audit", "--omit=dev", "--audit-level=high")

    Write-Host "[6/6] Running isolated host integration..." -ForegroundColor Cyan
    if ($SkipIntegration) {
        Write-Host "Isolated integration skipped by -SkipIntegration."
    }
    else {
        $aiPort = Get-MMDBFreeTcpPort
        $backendPort = Get-MMDBFreeTcpPort
        while ($backendPort -eq $aiPort) {
            $backendPort = Get-MMDBFreeTcpPort
        }
        Invoke-MMDBNative -FilePath $powershell -WorkingDirectory $repoRoot `
            -Arguments @(
                "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                $fallbackAudit, "-AIPort", [string]$aiPort,
                "-BackendPort", [string]$backendPort
            )
    }

    Write-Host "All requested MMDB test gates passed." -ForegroundColor Green
}

switch ($Command.ToLowerInvariant()) {
    "start" {
        if ($PSCmdlet.ShouldProcess(
                "MMDB Compose project and optional Android device",
                "Start"
            )) {
            Start-MMDBHostStack
            Start-MMDBPhoneIfAvailable
        }
    }
    "stop" {
        if ($PSCmdlet.ShouldProcess(
                "MMDB Compose project and provisioned Android app",
                "Stop without deleting volumes"
            )) {
            Stop-MMDBHostStack
        }
    }
    "restart" {
        if ($PSCmdlet.ShouldProcess(
                "MMDB Compose project and optional Android device",
                "Restart without recreating containers"
            )) {
            Stop-MMDBHostStack
            Start-MMDBHostStack
            Start-MMDBPhoneIfAvailable
        }
    }
    "status" {
        Show-MMDBStatus
    }
    "logs" {
        if (-not (Test-MMDBDockerEngine)) {
            throw "Docker is not running."
        }
        $arguments = @("logs", "--tail", [string]$Tail)
        if ($Follow) {
            $arguments += "--follow"
        }
        if ($null -ne $Service -and $Service.Count -gt 0) {
            $arguments += $Service
        }
        Invoke-MMDBCompose -Arguments $arguments
    }
    "test" {
        Invoke-MMDBTests
    }
}
