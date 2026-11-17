[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ModelRoot = Join-Path $ProjectRoot "ai-service\models\paddleocr"
New-Item -ItemType Directory -Force -Path $ModelRoot | Out-Null
$BaseUrl = "https://paddle-model-ecology.bj.bcebos.com/paddlex/official_inference_model/paddle3.0.0"
$Models = @(
    @{
        Archive = "PP-OCRv5_mobile_det_infer.tar"
        Directory = "PP-OCRv5_mobile_det_infer"
        Sha256 = "50446E5D01AC2A73D5319C89513281F6578414C888C602F9AF13F93FEEFFFC58"
    },
    @{
        Archive = "arabic_PP-OCRv5_mobile_rec_infer.tar"
        Directory = "arabic_PP-OCRv5_mobile_rec_infer"
        Sha256 = "A25C1F96CD0CDA485B942851B5AFB4A95BC4041A56C295BB4439190D53EE0A14"
    },
    @{
        Archive = "en_PP-OCRv5_mobile_rec_infer.tar"
        Directory = "en_PP-OCRv5_mobile_rec_infer"
        Sha256 = "E595B4CF2FFAD19FBB5A61BA345D63939577A3AB8717B6E5995642590C9101B4"
    }
)

foreach ($Model in $Models) {
    $ArchivePath = Join-Path $ModelRoot $Model.Archive
    if (Test-Path -LiteralPath $ArchivePath) {
        $ExistingHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $ArchivePath).Hash
        if ($ExistingHash -ne $Model.Sha256) {
            throw "Unexpected SHA-256 for ${ArchivePath}: $ExistingHash"
        }
        Write-Host "Verified existing $($Model.Archive)"
    }
    else {
        $Temporary = "$ArchivePath.download"
        try {
            & curl.exe --location --fail --show-error --retry 10 --retry-all-errors `
                --connect-timeout 30 --continue-at - --output $Temporary `
                "$BaseUrl/$($Model.Archive)"
            if ($LASTEXITCODE -ne 0) {
                throw "curl failed with exit code $LASTEXITCODE"
            }
            $DownloadedHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Temporary).Hash
            if ($DownloadedHash -ne $Model.Sha256) {
                throw "SHA-256 mismatch for $($Model.Archive): $DownloadedHash"
            }
            Move-Item -LiteralPath $Temporary -Destination $ArchivePath
            Write-Host "Downloaded and verified $($Model.Archive)"
        }
        finally {
            if (Test-Path -LiteralPath $Temporary) {
                Remove-Item -LiteralPath $Temporary -Force
            }
        }
    }

    $DirectoryPath = Join-Path $ModelRoot $Model.Directory
    if (-not (Test-Path -LiteralPath $DirectoryPath -PathType Container)) {
        & tar.exe -xf $ArchivePath -C $ModelRoot
        if ($LASTEXITCODE -ne 0) {
            throw "tar failed with exit code $LASTEXITCODE"
        }
        Write-Host "Extracted $($Model.Directory)"
    }
}

Write-Host "PaddleOCR PP-OCRv5 mobile models are ready at $ModelRoot"
