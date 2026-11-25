[CmdletBinding()]
param(
    [string]$DeviceId,

    [ValidateRange(60, 86400)]
    [int]$TokenLifetimeSeconds = 3600,

    [ValidateRange(15, 3600)]
    [int]$RenewBeforeExpirySeconds = 300,

    [string]$PythonExecutable = "python",

    [switch]$SkipBuildInstall,

    # profile: AOT-compiled local device-testing build (smooth camera preview;
    # measured 28-29 FPS on the TECNO KF8 versus 22 FPS with long stalls in
    # debug). debug: JIT build for hot-reload development only.
    [ValidateSet("profile", "debug")]
    [string]$BuildMode = "profile",

    [ValidateRange(0, 100)]
    [int]$MaximumRenewals = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($RenewBeforeExpirySeconds -ge $TokenLifetimeSeconds) {
    throw "RenewBeforeExpirySeconds must be less than TokenLifetimeSeconds."
}
if (-not [string]::IsNullOrWhiteSpace($DeviceId) -and
    $DeviceId -notmatch '^[A-Za-z0-9._:-]+$') {
    throw "DeviceId contains unsupported characters."
}

$repoRoot = [IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
$composeFile = Join-Path $repoRoot "compose.yml"
$environmentFile = Join-Path $repoRoot ".env"
$mobilePath = Join-Path $repoRoot "mobile"
$tokenScript = Join-Path $PSScriptRoot "generate_dev_token.py"
$packageName = "com.mmdbvision.mobile"
$deviceConfigName = "mmdb_development_config.json"
$signalingUrl = "http://127.0.0.1:8080/webrtc/offer"
$composeProject = "mmdb-vision"
$requiredServices = @("ai-service", "database", "backend")

foreach ($requiredFile in @(
    $composeFile,
    $environmentFile,
    $tokenScript,
    (Join-Path $mobilePath "pubspec.yaml")
)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Required development file is missing: $requiredFile"
    }
}

$dockerCommand = Get-Command docker -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($null -eq $dockerCommand) {
    throw "Docker was not found. Install or repair Docker Desktop."
}
$docker = $dockerCommand.Source

$flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($null -eq $flutterCommand) {
    throw "Flutter was not found."
}
$flutter = $flutterCommand.Source

$pythonCommand = Get-Command $PythonExecutable -ErrorAction SilentlyContinue |
    Select-Object -First 1
if ($null -eq $pythonCommand) {
    throw "Python was not found: $PythonExecutable"
}
$python = $pythonCommand.Source

$adbCommand = Get-Command adb -ErrorAction SilentlyContinue |
    Select-Object -First 1
$adb = if ($null -ne $adbCommand) {
    $adbCommand.Source
}
else {
    Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
}
if (-not (Test-Path -LiteralPath $adb -PathType Leaf)) {
    throw "ADB was not found. Install Android platform tools."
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

function Get-MMDBServiceContainer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Service
    )

    $lines = @(& $docker ps -a `
        --filter "label=com.docker.compose.project=$composeProject" `
        --filter "label=com.docker.compose.service=$Service" `
        --format '{{json .}}')
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect the Docker Compose service '$Service'."
    }
    $containers = @($lines |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        ForEach-Object { $_ | ConvertFrom-Json })
    if ($containers.Count -gt 1) {
        throw "More than one container exists for Compose service '$Service'."
    }
    if ($containers.Count -eq 0) {
        return $null
    }
    return $containers[0]
}

function Get-MMDBContainerDetails {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ContainerId
    )

    $raw = @(& $docker inspect $ContainerId)
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect a required Docker container."
    }
    $parsed = ($raw -join "`n") | ConvertFrom-Json
    return $parsed[0]
}

function Assert-MMDBLoopbackBinding {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Details,

        [Parameter(Mandatory = $true)]
        [string]$ContainerPort
    )

    $bindings = $Details.NetworkSettings.Ports.$ContainerPort
    if ($null -eq $bindings -or @($bindings).Count -eq 0) {
        throw "Required container port $ContainerPort is not published."
    }
    foreach ($binding in @($bindings)) {
        if ($binding.HostIp -notin @("127.0.0.1", "::1")) {
            throw "Refusing to continue because $ContainerPort is not loopback-only."
        }
    }
}

function Start-MMDBComposeServices {
    $missing = [Collections.Generic.List[string]]::new()
    $stopped = [Collections.Generic.List[string]]::new()

    foreach ($service in $requiredServices) {
        $container = Get-MMDBServiceContainer -Service $service
        if ($null -eq $container) {
            $missing.Add($service)
        }
        elseif ($container.State -ne "running") {
            $stopped.Add($service)
        }
    }

    $composeArguments = @(
        "compose",
        "--project-directory", $repoRoot,
        "--env-file", $environmentFile,
        "-f", $composeFile
    )

    if ($missing.Count -gt 0) {
        Write-Host "Starting existing Docker Compose services without building images..."
        & $docker @composeArguments up -d --no-build --no-recreate @requiredServices
        if ($LASTEXITCODE -ne 0) {
            throw "Docker Compose could not start the required services."
        }
    }
    elseif ($stopped.Count -gt 0) {
        Write-Host "Restarting stopped Docker Compose services without recreating them..."
        & $docker @composeArguments start @stopped
        if ($LASTEXITCODE -ne 0) {
            throw "Docker Compose could not restart the stopped services."
        }
    }
    else {
        Write-Host "Reusing the healthy Docker Compose project."
    }
}

function Wait-MMDBContainerReady {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Service,

        [int]$TimeoutSeconds = 180
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        $container = Get-MMDBServiceContainer -Service $Service
        if ($null -ne $container) {
            $details = Get-MMDBContainerDetails -ContainerId $container.ID
            if ($details.State.Status -eq "running" -and
                $null -ne $details.State.Health -and
                $details.State.Health.Status -eq "healthy") {
                return $details
            }
            if ($details.State.Status -eq "exited" -or
                $details.State.Status -eq "dead") {
                throw "Docker Compose service '$Service' stopped before becoming ready."
            }
        }
        Start-Sleep -Seconds 2
    }
    throw "Docker Compose service '$Service' did not become healthy in time."
}

function Get-MMDBBackendReadiness {
    try {
        $response = Invoke-WebRequest `
            -UseBasicParsing `
            -Uri "http://127.0.0.1:8080/health" `
            -Method Get `
            -TimeoutSec 5
        $payload = $response.Content | ConvertFrom-Json
        if ($response.StatusCode -ne 200) {
            throw "The backend health response is not ready."
        }
        return $payload
    }
    catch {
        throw "The Docker Go backend readiness endpoint failed."
    }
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
            throw "The stored MMDB development user ID is invalid."
        }
        return $parsed.ToString()
    }

    New-Item -ItemType Directory -Path $identityDirectory -Force | Out-Null
    $created = [Guid]::NewGuid().ToString()
    [IO.File]::WriteAllText($identityPath, $created)
    return $created
}

function Get-MMDBAndroidDevice {
    $output = @(& $adb devices -l)
    if ($LASTEXITCODE -ne 0) {
        throw "ADB could not enumerate Android devices."
    }

    $devices = [Collections.Generic.List[object]]::new()
    foreach ($line in $output) {
        if ($line -match '^(\S+)\s+device\s+(.+)$') {
            $id = $Matches[1]
            $properties = $Matches[2]
            $model = if ($properties -match '(?:^|\s)model:([^\s]+)') {
                $Matches[1]
            }
            else {
                ""
            }
            if ($id -notmatch '^emulator-' -and
                $properties -notmatch '(?:^|\s)(?:product|model|device):(?:sdk|generic)') {
                $devices.Add([pscustomobject]@{ Id = $id; Model = $model })
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
        $selected = @($devices | Where-Object { $_.Id -eq $DeviceId })
        if ($selected.Count -ne 1) {
            throw "The requested authorized physical Android device is not connected."
        }
        return $selected[0]
    }
    if ($devices.Count -eq 0) {
        throw "No authorized connected physical Android device was found."
    }
    if ($devices.Count -gt 1) {
        throw "Multiple authorized physical Android devices are connected; pass -DeviceId."
    }
    return $devices[0]
}

function Test-MMDBReversePresent {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId
    )

    $output = @(& $adb -s $SelectedDeviceId reverse --list)
    if ($LASTEXITCODE -ne 0) {
        return $false
    }
    return [bool]($output | Where-Object {
        $_ -match '(?:^|\s)tcp:8080\s+tcp:8080\s*$'
    })
}

function Set-MMDBAdbReverse {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId
    )

    & $adb -s $SelectedDeviceId reverse tcp:8080 tcp:8080 | Out-Null
    if ($LASTEXITCODE -ne 0 -or
        -not (Test-MMDBReversePresent -SelectedDeviceId $SelectedDeviceId)) {
        throw "ADB reverse for TCP 8080 could not be established and verified."
    }
}

function Get-MMDBSigningConfiguration {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BackendContainerId
    )

    $details = Get-MMDBContainerDetails -ContainerId $BackendContainerId
    $values = @{}
    foreach ($entry in @($details.Config.Env)) {
        $parts = $entry -split '=', 2
        if ($parts.Count -eq 2) {
            $values[$parts[0]] = $parts[1]
        }
    }

    $secret = [string]$values["MMDB_JWT_SECRET"]
    $issuer = [string]$values["MMDB_JWT_ISSUER"]
    $audience = [string]$values["MMDB_JWT_AUDIENCE"]
    if ($secret.Length -lt 32 -or
        [string]::IsNullOrWhiteSpace($issuer) -or
        [string]::IsNullOrWhiteSpace($audience)) {
        throw "The running Docker backend has incomplete JWT signing configuration."
    }

    return [pscustomobject]@{
        Secret = $secret
        Issuer = $issuer
        Audience = $audience
    }
}

function New-MMDBDevelopmentToken {
    param(
        [Parameter(Mandatory = $true)]
        [string]$UserId,

        [Parameter(Mandatory = $true)]
        [object]$SigningConfiguration
    )

    $savedSecret = $env:MMDB_JWT_SECRET
    $savedIssuer = $env:MMDB_JWT_ISSUER
    $savedAudience = $env:MMDB_JWT_AUDIENCE
    try {
        $env:MMDB_JWT_SECRET = $SigningConfiguration.Secret
        $env:MMDB_JWT_ISSUER = $SigningConfiguration.Issuer
        $env:MMDB_JWT_AUDIENCE = $SigningConfiguration.Audience
        $output = @(& $python $tokenScript `
            --user-id $UserId `
            --lifetime-seconds $TokenLifetimeSeconds)
        if ($LASTEXITCODE -ne 0) {
            throw "Development token generation failed."
        }
        $token = ($output -join "").Trim()
        if ($token.Length -gt 8192 -or
            $token -notmatch '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$') {
            throw "Development token generation returned invalid output."
        }
        return $token
    }
    finally {
        if ($null -eq $savedSecret) {
            Remove-Item Env:MMDB_JWT_SECRET -ErrorAction SilentlyContinue
        }
        else {
            $env:MMDB_JWT_SECRET = $savedSecret
        }
        if ($null -eq $savedIssuer) {
            Remove-Item Env:MMDB_JWT_ISSUER -ErrorAction SilentlyContinue
        }
        else {
            $env:MMDB_JWT_ISSUER = $savedIssuer
        }
        if ($null -eq $savedAudience) {
            Remove-Item Env:MMDB_JWT_AUDIENCE -ErrorAction SilentlyContinue
        }
        else {
            $env:MMDB_JWT_AUDIENCE = $savedAudience
        }
    }
}

function Test-MMDBDevelopmentToken {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Token
    )

    try {
        $response = Invoke-WebRequest `
            -UseBasicParsing `
            -Uri $signalingUrl `
            -Headers @{ Authorization = "Bearer $Token" } `
            -Method Get `
            -TimeoutSec 5
        if ($response.StatusCode -ne 405) {
            throw "Unexpected authenticated probe response."
        }
    }
    catch {
        $response = $_.Exception.Response
        if ($null -eq $response -or [int]$response.StatusCode -ne 405) {
            throw "The Docker backend rejected the generated development credential."
        }
    }
}

function Write-MMDBDeviceDevelopmentConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId,

        [Parameter(Mandatory = $true)]
        [string]$Json
    )

    & $adb -s $SelectedDeviceId shell run-as $packageName `
        mkdir -p files | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "The installed app is not an authorized debuggable MMDB build."
    }

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $adb
    $startInfo.Arguments = (
        '-s "{0}" shell run-as {1} dd of=files/{2}' -f
        $SelectedDeviceId,
        $packageName,
        $deviceConfigName
    )
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw "Could not start secure ADB provisioning."
        }
        $process.StandardInput.Write($Json)
        $process.StandardInput.Close()
        $standardOutput = $process.StandardOutput.ReadToEnd()
        $standardError = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            $detail = ($standardError + " " + $standardOutput).Trim()
            if ($detail.Length -gt 300) {
                $detail = $detail.Substring(0, 300)
            }
            throw "App-private credential provisioning failed: $detail"
        }
    }
    finally {
        $process.Dispose()
    }

    & $adb -s $SelectedDeviceId shell run-as $packageName `
        chmod 600 "files/$deviceConfigName" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not restrict the app-private credential permissions."
    }
}

function Remove-MMDBDeviceDevelopmentConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId
    )

    $savedPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        & $adb -s $SelectedDeviceId shell run-as $packageName `
            rm -f "files/$deviceConfigName" 2>$null | Out-Null
    }
    finally {
        $ErrorActionPreference = $savedPreference
    }
}

function Start-MMDBAndroidApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId
    )

    & $adb -s $SelectedDeviceId shell am force-stop $packageName | Out-Null
    & $adb -s $SelectedDeviceId shell am start `
        -n "$packageName/.MainActivity" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not launch MMDB Vision on the TECNO."
    }

    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    while ([DateTime]::UtcNow -lt $deadline) {
        $pidValue = @(& $adb -s $SelectedDeviceId shell pidof $packageName)
        if ($LASTEXITCODE -eq 0 -and
            -not [string]::IsNullOrWhiteSpace(($pidValue -join ""))) {
            return
        }
        Start-Sleep -Milliseconds 500
    }
    throw "MMDB Vision did not remain running after launch."
}

function Install-MMDBDebugApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId
    )

    if ($SkipBuildInstall) {
        & $adb -s $SelectedDeviceId shell run-as $packageName true | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "-SkipBuildInstall requires an installed debuggable MMDB app."
        }
        return
    }

    Push-Location $mobilePath
    try {
        Write-Host "Resolving locked Flutter packages..."
        & $flutter pub get
        if ($LASTEXITCODE -ne 0) {
            throw "Flutter package resolution failed."
        }
        Write-Host "Building the arm64 Flutter $BuildMode app..."
        $buildArguments = @(
            "build", "apk", "--$BuildMode",
            "--target-platform", "android-arm64", "--no-pub"
        )
        if ($BuildMode -eq "profile") {
            # Enables the debug-only token bridge and loopback HTTP in this
            # local testing variant; release builds can never enable them.
            $buildArguments += "--dart-define=MMDB_LOCAL_DEVICE_TESTING=true"
        }
        & $flutter @buildArguments
        if ($LASTEXITCODE -ne 0) {
            throw "Flutter $BuildMode APK build failed."
        }
    }
    finally {
        Pop-Location
    }

    $apkPath = Join-Path $mobilePath (
        "build\app\outputs\flutter-apk\app-$BuildMode.apk"
    )
    if (-not (Test-Path -LiteralPath $apkPath -PathType Leaf)) {
        throw "Flutter did not produce the expected $BuildMode APK."
    }
    & $adb -s $SelectedDeviceId install -r -d $apkPath
    if ($LASTEXITCODE -ne 0) {
        throw "ADB could not install the Flutter $BuildMode APK."
    }
}

function New-MMDBProvisionedSession {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SelectedDeviceId,

        [Parameter(Mandatory = $true)]
        [string]$UserId,

        [Parameter(Mandatory = $true)]
        [string]$BackendContainerId
    )

    $signing = $null
    $token = $null
    $json = $null
    try {
        $signing = Get-MMDBSigningConfiguration `
            -BackendContainerId $BackendContainerId
        $token = New-MMDBDevelopmentToken `
            -UserId $UserId `
            -SigningConfiguration $signing
        Test-MMDBDevelopmentToken -Token $token
        $json = @{
            accessToken = $token
            signalingUrl = $signalingUrl
        } | ConvertTo-Json -Compress
        Write-MMDBDeviceDevelopmentConfig `
            -SelectedDeviceId $SelectedDeviceId `
            -Json $json
        return [DateTime]::UtcNow.AddSeconds(
            $TokenLifetimeSeconds - $RenewBeforeExpirySeconds
        )
    }
    finally {
        $signing = $null
        $token = $null
        $json = $null
    }
}

$selectedDevice = $null
$reverseWasPresent = $false
$reverseCreated = $false
$sessionProvisioned = $false

try {
    Start-MMDBDockerDesktop
    Start-MMDBComposeServices

    Write-Host "Checking Python, PostgreSQL, and Go container readiness..."
    $aiDetails = Wait-MMDBContainerReady -Service "ai-service"
    $databaseDetails = Wait-MMDBContainerReady -Service "database"
    $backendDetails = Wait-MMDBContainerReady -Service "backend"
    Assert-MMDBLoopbackBinding -Details $aiDetails -ContainerPort "8000/tcp"
    Assert-MMDBLoopbackBinding -Details $backendDetails -ContainerPort "8080/tcp"
    $backendReadiness = Get-MMDBBackendReadiness
    if ($backendReadiness.database -eq "unavailable") {
        # Docker Desktop can auto-start all containers simultaneously, outside
        # Compose dependency ordering. The backend opens its database pool only
        # at process startup, so restart this existing container after the
        # database healthcheck succeeds. This does not recreate the container.
        Write-Host "Restarting the existing degraded backend after PostgreSQL became ready..."
        & $docker restart $backendDetails.Id | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "The existing Docker backend could not be restarted."
        }
        $backendDetails = Wait-MMDBContainerReady -Service "backend"
        $backendReadiness = Get-MMDBBackendReadiness
    }
    if ($backendReadiness.status -ne "ok" -or
        $backendReadiness.database -ne "ready") {
        throw "The Docker Go backend or PostgreSQL readiness check failed."
    }
    Write-Host "Docker readiness checks passed."

    $selectedDevice = Get-MMDBAndroidDevice
    Write-Host "Using the authorized connected Android device: $($selectedDevice.Model)"
    $reverseWasPresent = Test-MMDBReversePresent `
        -SelectedDeviceId $selectedDevice.Id
    Set-MMDBAdbReverse -SelectedDeviceId $selectedDevice.Id
    $reverseCreated = -not $reverseWasPresent
    Write-Host "ADB reverse for loopback TCP 8080 is verified."

    $developmentUserId = Get-MMDBDevelopmentUserId
    Install-MMDBDebugApp -SelectedDeviceId $selectedDevice.Id
    Set-MMDBAdbReverse -SelectedDeviceId $selectedDevice.Id

    $nextRenewal = New-MMDBProvisionedSession `
        -SelectedDeviceId $selectedDevice.Id `
        -UserId $developmentUserId `
        -BackendContainerId $backendDetails.Id
    $sessionProvisioned = $true
    Start-MMDBAndroidApp -SelectedDeviceId $selectedDevice.Id

    Write-Host "MMDB Vision is running with app-private Docker authentication."
    Write-Host "Credentials will renew before expiration; renewal briefly restarts the app."
    Write-Host "Press Q or Ctrl+C to stop the supervised development session."

    $renewalCount = 0
    while ($true) {
        $keyAvailable = $false
        try {
            $keyAvailable = [Console]::KeyAvailable
        }
        catch {
            $keyAvailable = $false
        }
        if ($keyAvailable) {
            $key = [Console]::ReadKey($true)
            if ($key.Key -eq [ConsoleKey]::Q) {
                break
            }
        }

        if ([DateTime]::UtcNow -ge $nextRenewal) {
            $backend = Get-MMDBServiceContainer -Service "backend"
            if ($null -eq $backend -or $backend.State -ne "running") {
                throw "The Docker backend stopped before credential renewal."
            }
            $nextRenewal = New-MMDBProvisionedSession `
                -SelectedDeviceId $selectedDevice.Id `
                -UserId $developmentUserId `
                -BackendContainerId $backend.ID
            Start-MMDBAndroidApp -SelectedDeviceId $selectedDevice.Id
            $renewalCount++
            Write-Host "Development credential renewed; the debug app was restarted to reload it."
            if ($MaximumRenewals -gt 0 -and
                $renewalCount -ge $MaximumRenewals) {
                break
            }
        }

        Start-Sleep -Seconds 1
    }
}
finally {
    if ($null -ne $selectedDevice) {
        $savedPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            & $adb -s $selectedDevice.Id shell am force-stop $packageName `
                2>$null | Out-Null
            if ($sessionProvisioned) {
                Remove-MMDBDeviceDevelopmentConfig `
                    -SelectedDeviceId $selectedDevice.Id
            }
            if ($reverseCreated) {
                & $adb -s $selectedDevice.Id reverse --remove tcp:8080 `
                    2>$null | Out-Null
            }
        }
        finally {
            $ErrorActionPreference = $savedPreference
        }
    }
    Write-Host "Docker services were left running; credential renewal has stopped."
}
