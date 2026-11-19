param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "ai-service\models\yolo26-semantic"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$name = "yolo26n-sem.pt"
$path = Join-Path $Destination $name
$url = "https://github.com/ultralytics/assets/releases/download/v8.4.0/$name"
$bytes = 3487283
$sha256 = "F3F293CCA764DE1F93044030D8D5612DE9C5FFBF37C9C8EA1B69418B73038999"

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
Write-Host "Cityscapes road/sidewalk semantic checkpoint ready at $Destination"
