param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "ai-service\models\yoloe-26"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$assets = @(
    @{
        Name = "yoloe-26n-seg.pt"
        Url = "https://github.com/ultralytics/assets/releases/download/v8.4.0/yoloe-26n-seg.pt"
        Bytes = 11710443
        Sha256 = "1741C1F8DA3CEA47E2C01829C334A50DC0B9BBD05E685B90A3CE84FAE32C8C1B"
    },
    @{
        Name = "mobileclip2_b.ts"
        Url = "https://github.com/ultralytics/assets/releases/download/v8.4.0/mobileclip2_b.ts"
        Bytes = 253794476
        Sha256 = "35D7F213E4D75F38514E4656AD3CB91158BD33E3805D8AC349F23B186F66982F"
    }
)

foreach ($asset in $assets) {
    $path = Join-Path $Destination $asset.Name
    if (-not (Test-Path -LiteralPath $path)) {
        & curl.exe --fail --location --retry 5 --retry-delay 3 --continue-at - --output $path $asset.Url
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to download $($asset.Url)"
        }
    }
    $item = Get-Item -LiteralPath $path
    if ($item.Length -ne $asset.Bytes) {
        throw "Size mismatch for $path. Expected $($asset.Bytes), received $($item.Length)."
    }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    if ($actual -ne $asset.Sha256) {
        throw "Checksum mismatch for $path. Expected $($asset.Sha256), received $actual."
    }
    Write-Host "$($asset.Name) $($item.Length) bytes SHA256=$actual"
}

Write-Host "YOLOE-26n text-prompt assets ready at $Destination"
