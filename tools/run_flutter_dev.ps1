[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$DeviceId,

    [Parameter(Mandatory = $true)]
    [string]$SignalingUrl,

    [string]$UserId = $env:MMDB_DEV_USER_ID,

    [ValidateRange(300, 86400)]
    [int]$TokenLifetimeSeconds = 28800,

    [string]$PythonExecutable = "python"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($DeviceId -notmatch '^[A-Za-z0-9._:-]+$') {
    throw "DeviceId contains unsupported characters."
}
if ([string]::IsNullOrWhiteSpace($env:MMDB_JWT_SECRET) -or
    $env:MMDB_JWT_SECRET.Length -lt 32) {
    throw "MMDB_JWT_SECRET must contain at least 32 characters."
}

$signalingUri = $null
if (-not [Uri]::TryCreate($SignalingUrl, [UriKind]::Absolute, [ref]$signalingUri) -or
    $signalingUri.Scheme -notin @("http", "https")) {
    throw "SignalingUrl must be an absolute HTTP or HTTPS URL."
}

if ([string]::IsNullOrWhiteSpace($UserId)) {
    throw "UserId is required. tools/start_mmdb_dev.ps1 provisions a stable development identity."
}
$parsedUser = [Guid]::Empty
if (-not [Guid]::TryParse($UserId, [ref]$parsedUser)) {
    throw "UserId must be a UUID."
}
$UserId = $parsedUser.ToString()

$repoRoot = [IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
$mobilePath = Join-Path $repoRoot "mobile"
$tokenScript = Join-Path $PSScriptRoot "generate_dev_token.py"
$packageName = "com.mmdbvision.mobile"
$deviceConfigName = "mmdb_development_config.json"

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

function Write-MMDBDeviceDevelopmentConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Json
    )

    & $adb `
        -s $DeviceId `
        shell run-as $packageName `
        mkdir -p files | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Could not prepare the app-private development directory."
    }

    # The token is written over stdin. It is never a process argument, a Dart
    # define, a Gradle property, or console output.
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $adb
    $startInfo.Arguments = (
        '-s "{0}" shell run-as {1} dd of=files/{2}' -f
        $DeviceId,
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
            throw "Could not start ADB credential provisioning."
        }
        $process.StandardInput.Write($Json)
        $process.StandardInput.Close()
        $standardOutput = $process.StandardOutput.ReadToEnd()
        $standardError = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            $detail = ($standardError + " " + $standardOutput).Trim()
            if ($detail.Length -gt 500) {
                $detail = $detail.Substring(0, 500)
            }
            throw "Could not provision app-private development authentication: $detail"
        }

        & $adb `
            -s $DeviceId `
            shell run-as $packageName `
            chmod 600 "files/$deviceConfigName" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Could not restrict app-private development authentication permissions."
        }
    }
    finally {
        $process.Dispose()
    }
}

function Remove-MMDBDeviceDevelopmentConfig {
    try {
        & $adb `
            -s $DeviceId `
            shell run-as $packageName `
            rm -f "files/$deviceConfigName" 2>$null | Out-Null
    }
    catch {
        # Cleanup is best-effort when a device disconnects. Preserve the
        # primary launch/build/preflight failure for the operator.
    }
}

$token = $null
$configurationJson = $null
$savedJwtSecret = $env:MMDB_JWT_SECRET
$savedAIServiceToken = $env:AI_SERVICE_TOKEN
$savedGeminiApiKey = $env:GEMINI_API_KEY

try {
    $tokenOutput = & $PythonExecutable $tokenScript `
        --user-id $UserId `
        --lifetime-seconds $TokenLifetimeSeconds
    if ($LASTEXITCODE -ne 0) {
        throw "Could not provision a development access token."
    }
    $token = ($tokenOutput -join "").Trim()
    if ([string]::IsNullOrWhiteSpace($token) -or $token.Length -gt 8192) {
        throw "The generated development access token is invalid."
    }

    $configurationJson = @{
        accessToken = $token
        signalingUrl = $SignalingUrl
    } | ConvertTo-Json -Compress

    $preflightUri = [Uri]::new($signalingUri, "/api/v1/mobile/preflight")
    try {
        $preflight = Invoke-RestMethod `
            -Uri $preflightUri `
            -Headers @{ Authorization = "Bearer $token" } `
            -TimeoutSec 5
    }
    catch {
        throw "Authenticated mobile preflight failed. Confirm that the current Go backend and development JWT settings match before installing the app."
    }
    if ($preflight.status -ne "ready" -or
        $preflight.service -ne "mmdb-backend" -or
        $preflight.signalingProtocol -ne 1 -or
        $preflight.dataChannelProtocol -ne 1) {
        throw "The running Go backend is incompatible with this mobile build. Restart both from the same project version."
    }
    Write-Host "Authenticated mobile protocol preflight passed."

    # Flutter and Gradle do not need either backend secret. Removing them from
    # the parent environment prevents unnecessary inheritance by build tools.
    Remove-Item Env:MMDB_JWT_SECRET -ErrorAction SilentlyContinue
    Remove-Item Env:AI_SERVICE_TOKEN -ErrorAction SilentlyContinue
    Remove-Item Env:GEMINI_API_KEY -ErrorAction SilentlyContinue

    Push-Location $mobilePath
    try {
        & flutter build apk --debug
        if ($LASTEXITCODE -ne 0) {
            throw "Flutter debug APK build failed with exit code $LASTEXITCODE."
        }

        $apkPath = Join-Path $mobilePath (
            "build\app\outputs\flutter-apk\app-debug.apk"
        )
        if (-not (Test-Path -LiteralPath $apkPath -PathType Leaf)) {
            throw "Flutter did not produce the expected debug APK."
        }

        # Preserve app-private state and previously granted permissions across
        # development runs. `flutter install` uninstalls the old package first.
        & $adb -s $DeviceId install -r -d $apkPath
        if ($LASTEXITCODE -ne 0) {
            throw "ADB APK installation failed with exit code $LASTEXITCODE."
        }

        Write-MMDBDeviceDevelopmentConfig -Json $configurationJson

        & $adb -s $DeviceId shell am force-stop $packageName | Out-Null
        & $adb `
            -s $DeviceId `
            shell am start `
            -n "$packageName/.MainActivity" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Could not launch MMDB Vision on the Android device."
        }

        Write-Host "MMDB Vision is installed with app-private, debug-only authentication."
        Write-Host "Attaching Flutter for logs and hot reload..."
        & flutter attach -d $DeviceId --app-id $packageName
        if ($LASTEXITCODE -ne 0) {
            throw "flutter attach failed with exit code $LASTEXITCODE."
        }
    }
    finally {
        Pop-Location
    }
}
finally {
    try {
        & $adb -s $DeviceId shell am force-stop $packageName 2>$null | Out-Null
    }
    catch {
        # A disconnected device must not hide the primary failure.
    }
    Remove-MMDBDeviceDevelopmentConfig

    $token = $null
    $configurationJson = $null
    if ($null -eq $savedJwtSecret) {
        Remove-Item Env:MMDB_JWT_SECRET -ErrorAction SilentlyContinue
    }
    else {
        $env:MMDB_JWT_SECRET = $savedJwtSecret
    }
    if ($null -eq $savedAIServiceToken) {
        Remove-Item Env:AI_SERVICE_TOKEN -ErrorAction SilentlyContinue
    }
    else {
        $env:AI_SERVICE_TOKEN = $savedAIServiceToken
    }
    if ($null -eq $savedGeminiApiKey) {
        Remove-Item Env:GEMINI_API_KEY -ErrorAction SilentlyContinue
    }
    else {
        $env:GEMINI_API_KEY = $savedGeminiApiKey
    }
}
