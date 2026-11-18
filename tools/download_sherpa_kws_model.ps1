param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "mobile\assets\models"
}

$archiveName = "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2"
$directoryName = "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
$expectedSha256 = "F170013B4716E41B62B9BFD809687C207CEF798EF9BC6534D524E17AF9B6561A"
$downloadUrl = "https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/$archiveName"
$archivePath = Join-Path $Destination $archiveName
$modelPath = Join-Path $Destination $directoryName

New-Item -ItemType Directory -Force -Path $Destination | Out-Null

if (-not (Test-Path -LiteralPath $archivePath) -and -not (Test-Path -LiteralPath $modelPath)) {
    & curl.exe --fail --location --retry 4 --retry-delay 2 --output $archivePath $downloadUrl
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to download $downloadUrl"
    }
}

if (Test-Path -LiteralPath $archivePath) {
    $actualSha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $archivePath).Hash
    if ($actualSha256 -ne $expectedSha256) {
        throw "Checksum mismatch for $archivePath. Expected $expectedSha256, received $actualSha256."
    }

    if (-not (Test-Path -LiteralPath $modelPath)) {
        & tar -xjf $archivePath -C $Destination
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to extract $archivePath"
        }
    }
}

$requiredFiles = @(
    "tokens.txt",
    "encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
    "decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
    "joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"
)
foreach ($file in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $modelPath $file))) {
        throw "Extracted model is missing $file"
    }
}

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$wordBoundary = [char]0x2581
$keywords = "${wordBoundary}START ${wordBoundary}AS S IST ANT`n${wordBoundary}ST O P ${wordBoundary}AS S IST ANT`n"
[System.IO.File]::WriteAllText(
    (Join-Path $modelPath "keywords-mmdb.txt"),
    $keywords,
    $utf8NoBom
)

# Only the quantized mobile files are used. These exact extracted/downloaded
# artifacts are recoverable by rerunning this script.
@(
    "encoder-epoch-12-avg-2-chunk-16-left-64.onnx",
    "decoder-epoch-12-avg-2-chunk-16-left-64.onnx",
    "joiner-epoch-12-avg-2-chunk-16-left-64.onnx"
) | ForEach-Object {
    $unusedPath = Join-Path $modelPath $_
    if (Test-Path -LiteralPath $unusedPath) {
        Remove-Item -LiteralPath $unusedPath -Force
    }
}
if (Test-Path -LiteralPath $archivePath) {
    Remove-Item -LiteralPath $archivePath -Force
}

Write-Host "Sherpa-onnx KWS model ready at $modelPath"
Get-ChildItem -LiteralPath $modelPath -File |
    Where-Object { $_.Name -in ($requiredFiles + "keywords-mmdb.txt") } |
    ForEach-Object {
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $_.FullName).Hash
        Write-Host "$($_.Name) $($_.Length) bytes SHA256=$hash"
    }
