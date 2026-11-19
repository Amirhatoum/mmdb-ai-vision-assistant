param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "ai-service\models\hazards"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$name = "pothole-yolo11n.pt"
$revision = "d27578943968889c970a0c08d5c96e852c8dde98"
$url = "https://huggingface.co/SPatel02/pothole-detection-yolo11/resolve/$revision/best.pt"
$path = Join-Path $Destination $name
$bytes = 5445722
$sha256 = "96452CE9BBB16EB84723E755321AA23B23955744C9DE3260F331FEB55F106D1E"

if (-not (Test-Path -LiteralPath $path)) {
    & curl.exe --fail --location --retry 5 --retry-delay 3 --continue-at - --output $path $url
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to download $url"
    }
}
$item = Get-Item -LiteralPath $path
if ($item.Length -ne $bytes) {
    throw "Size mismatch for $path. Expected $bytes, received $($item.Length)."
}
$actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
if ($actual -ne $sha256) {
    throw "Checksum mismatch for $path. Expected $sha256, received $actual."
}
Write-Host "$name $($item.Length) bytes SHA256=$actual"
Write-Host "AGPL-3.0 single-class pothole checkpoint ready at $Destination"
