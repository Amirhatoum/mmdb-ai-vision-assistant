param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "ai-service\models\whisper.cpp"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

function Get-VerifiedAsset {
    param(
        [string]$Url,
        [string]$Path,
        [string]$Sha256
    )
    $needsDownload = -not (Test-Path -LiteralPath $Path)
    if (-not $needsDownload) {
        $needsDownload = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash -ne $Sha256
    }
    if ($needsDownload) {
        & curl.exe --fail --location --retry 8 --retry-all-errors --retry-delay 5 --continue-at - --output $Path $Url
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to download $Url"
        }
    }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
    if ($actual -ne $Sha256) {
        throw "Checksum mismatch for $Path. Expected $Sha256, received $actual."
    }
}

$modelPath = Join-Path $Destination "ggml-base.bin"
Get-VerifiedAsset `
    -Url "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin" `
    -Path $modelPath `
    -Sha256 "60ED5BC3DD14EEA856493D334349B405782DDCAF0028D4B5DF4088345FBA2EFE"
$modelSha1 = (Get-FileHash -Algorithm SHA1 -LiteralPath $modelPath).Hash
if ($modelSha1 -ne "465707469FF3A37A2B9B8D8F89F2F99DE7299DAC") {
    throw "Official whisper.cpp SHA1 mismatch for $modelPath"
}

# Small Q8_0 materially improves the qualified Arabic sample while remaining
# within the bounded CPU/RAM envelope. Base is retained as a rollback asset.
$smallModelPath = Join-Path $Destination "ggml-small-q8_0.bin"
Get-VerifiedAsset `
    -Url "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q8_0.bin" `
    -Path $smallModelPath `
    -Sha256 "49C8FB02B65E6049D5FA6C04F81F53B867B5EC9540406812C643F177317F779F"

$windowsArchive = Join-Path $Destination "whisper-bin-x64-b5454.zip"
$windowsRuntime = Join-Path $Destination "runtime\Release"
if (-not (Test-Path -LiteralPath (Join-Path $windowsRuntime "whisper-cli.exe"))) {
    Get-VerifiedAsset `
        -Url "https://github.com/ggml-org/whisper.cpp/releases/download/b5454/whisper-bin-x64.zip" `
        -Path $windowsArchive `
        -Sha256 "6BA69E3482D7826214F90A6A9C84CA07782AEC1E1D0C6A7C30C994FD5D816CCB"
    Expand-Archive -LiteralPath $windowsArchive -DestinationPath (Join-Path $Destination "runtime") -Force
}

$linuxArchive = Join-Path $Destination "whisper-bin-ubuntu-x64-b5454.tar.gz"
$linuxRuntime = Join-Path $Destination "runtime-linux"
if (-not (Test-Path -LiteralPath (Join-Path $linuxRuntime "whisper-cli"))) {
    Get-VerifiedAsset `
        -Url "https://github.com/ggml-org/whisper.cpp/releases/download/b5454/whisper-bin-ubuntu-x64.tar.gz" `
        -Path $linuxArchive `
        -Sha256 "A72BECF15D7917F990F6313867A52638B82B7F9EF237FB0C980DAC56A135781C"
    New-Item -ItemType Directory -Force -Path $linuxRuntime | Out-Null
    $root = "whisper-bin-ubuntu-x64"
    & tar -xzf $linuxArchive -C $linuxRuntime --strip-components=1 `
        --exclude="$root/libwhisper.so" `
        --exclude="$root/libwhisper.so.1" `
        --exclude="$root/libggml.so" `
        --exclude="$root/libggml.so.0" `
        --exclude="$root/libggml-base.so" `
        --exclude="$root/libggml-base.so.0" `
        --exclude="$root/libparakeet.so" `
        --exclude="$root/libparakeet.so.1"
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to extract $linuxArchive"
    }
}

$linuxCopies = @{
    "libwhisper.so.1.9.5" = @("libwhisper.so.1", "libwhisper.so")
    "libggml.so.0.26.0" = @("libggml.so.0", "libggml.so")
    "libggml-base.so.0.26.0" = @("libggml-base.so.0", "libggml-base.so")
    "libparakeet.so.1.9.5" = @("libparakeet.so.1", "libparakeet.so")
}
foreach ($source in $linuxCopies.Keys) {
    $sourcePath = Join-Path $linuxRuntime $source
    if (-not (Test-Path -LiteralPath $sourcePath)) {
        throw "Linux runtime is missing $source"
    }
    foreach ($target in $linuxCopies[$source]) {
        Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $linuxRuntime $target) -Force
    }
}

foreach ($required in @(
    (Join-Path $windowsRuntime "whisper-cli.exe"),
    (Join-Path $linuxRuntime "whisper-cli"),
    $modelPath,
    $smallModelPath
)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Whisper asset is missing: $required"
    }
}

# Archives are fully recoverable and not needed for inference.
foreach ($archive in @($windowsArchive, $linuxArchive)) {
    if (Test-Path -LiteralPath $archive) {
        Remove-Item -LiteralPath $archive -Force
    }
}

Write-Host "whisper.cpp b5454 / v1.9.5 with multilingual Small Q8_0 default and Base rollback is ready at $Destination"
Write-Host "ggml-base.bin $((Get-Item $modelPath).Length) bytes SHA256=$((Get-FileHash -Algorithm SHA256 $modelPath).Hash)"
Write-Host "ggml-small-q8_0.bin $((Get-Item $smallModelPath).Length) bytes SHA256=$((Get-FileHash -Algorithm SHA256 $smallModelPath).Hash)"
