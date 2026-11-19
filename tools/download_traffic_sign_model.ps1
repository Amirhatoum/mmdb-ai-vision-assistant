param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "ai-service\models\traffic-signs"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$name = "streetsignsense-yolo12n.pt"
$revision = "01ea831ba91825bbc8c725ef7bb730e15de34fe4"
$url = "https://huggingface.co/AlessandroFerrante/StreetSignSenseY12n/resolve/$revision/$name"
$path = Join-Path $Destination $name
$bytes = 5583123
$sha256 = "04EF39E2BEFA4E566CC99C394F58A9FF6B32C457869F5641E73E9AE8E41690C5"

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
Write-Host "CC-BY-4.0 63-class traffic-sign checkpoint ready at $Destination"
