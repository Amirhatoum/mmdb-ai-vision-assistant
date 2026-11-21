[CmdletBinding()]
param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $ProjectRoot "ai-service\face_detection_yunet_2026may.onnx"
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
$Parent = Split-Path -Parent $Destination
New-Item -ItemType Directory -Force -Path $Parent | Out-Null

$Revision = "26cc381e4d2594bb9f47a26eb8fd96c94a13660d"
$Url = "https://raw.githubusercontent.com/opencv/opencv_zoo/$Revision/models/face_detection_yunet/face_detection_yunet_2026may.onnx"
$ExpectedBytes = 229738
$ExpectedSha256 = "EBAFCE4E3C118D6554634BE5C27AB333B4C047A9A8C3FAF1D7CF93101C22F0F0"

function Assert-YuNetModel {
    param([Parameter(Mandatory = $true)][string]$Path)
    $Item = Get-Item -LiteralPath $Path
    if ($Item.Length -ne $ExpectedBytes) {
        throw "YuNet size mismatch. Expected $ExpectedBytes, received $($Item.Length)."
    }
    $ActualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
    if ($ActualHash -ne $ExpectedSha256) {
        throw "YuNet SHA-256 mismatch. Expected $ExpectedSha256, received $ActualHash."
    }
}

if (Test-Path -LiteralPath $Destination) {
    Assert-YuNetModel -Path $Destination
    Write-Host "Verified existing face_detection_yunet_2026may.onnx"
}
else {
    $Temporary = "$Destination.download"
    try {
        & curl.exe --fail --location --show-error --retry 8 --retry-all-errors `
            --retry-delay 3 --connect-timeout 30 --output $Temporary $Url
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to download the pinned YuNet model"
        }
        Assert-YuNetModel -Path $Temporary
        Move-Item -LiteralPath $Temporary -Destination $Destination
        Write-Host "Downloaded and verified face_detection_yunet_2026may.onnx"
    }
    finally {
        if (Test-Path -LiteralPath $Temporary) {
            Remove-Item -LiteralPath $Temporary -Force
        }
    }
}

Write-Host "OpenCV Zoo YuNet $Revision (MIT) is ready at $Destination"
