[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$Assets = @(
    @{
        Destination = Join-Path $ProjectRoot "ai-service\yolo11n.pt"
        Url = "https://github.com/ultralytics/assets/releases/download/v8.3.0/yolo11n.pt"
        Sha256 = "0EBBC80D4A7680D14987A577CD21342B65ECFD94632BD9A8DA63AE6417644EE1"
    },
    @{
        Destination = Join-Path $ProjectRoot "ai-service\yolo26n.pt"
        Url = "https://github.com/ultralytics/assets/releases/download/v8.4.0/yolo26n.pt"
        Sha256 = "9B09CC8BF347F0FC8A5F7657480587F25DB09B34BF33B0652110FB03A8AD4FEF"
    },
    @{
        Destination = Join-Path $ProjectRoot "datasets\coco8.zip"
        Url = "https://github.com/ultralytics/assets/releases/download/v0.0.0/coco8.zip"
        Sha256 = "54C67FE9EF88313E021EC0E92B73C200167BB0A86633E8DF8658D832CCA828C9"
    },
    @{
        Destination = Join-Path $ProjectRoot "datasets\coco128.zip"
        Url = "https://github.com/ultralytics/assets/releases/download/v0.0.0/coco128.zip"
        Sha256 = "61E5E3028863D8FFC3B81D6A514603954889F0EDD5E4B44C4CE60B2DA99AEB8E"
    },
    @{
        Destination = Join-Path $ProjectRoot "datasets\vtest.avi"
        Url = "https://raw.githubusercontent.com/opencv/opencv/4.x/samples/data/vtest.avi"
        Sha256 = "45CDDC9490BE69345CBDAB64CA583BE65987E864CA408038E648DB99E10516CF"
    }
)

foreach ($Asset in $Assets) {
    $Parent = Split-Path -Parent $Asset.Destination
    New-Item -ItemType Directory -Force -Path $Parent | Out-Null
    if (Test-Path -LiteralPath $Asset.Destination) {
        $ExistingHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Asset.Destination).Hash
        if ($ExistingHash -eq $Asset.Sha256) {
            Write-Host "Verified existing $(Split-Path -Leaf $Asset.Destination)"
            continue
        }
        throw "Refusing to overwrite $($Asset.Destination); unexpected SHA-256: $ExistingHash"
    }

    $Temporary = "$($Asset.Destination).download"
    try {
        & curl.exe --location --fail --show-error --retry 10 --retry-all-errors `
            --connect-timeout 30 --output $Temporary $Asset.Url
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed with exit code $LASTEXITCODE"
        }
        $DownloadedHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Temporary).Hash
        if ($DownloadedHash -ne $Asset.Sha256) {
            throw "SHA-256 mismatch for $($Asset.Destination): $DownloadedHash"
        }
        Move-Item -LiteralPath $Temporary -Destination $Asset.Destination
        Write-Host "Downloaded and verified $(Split-Path -Leaf $Asset.Destination)"
    }
    finally {
        if (Test-Path -LiteralPath $Temporary) {
            Remove-Item -LiteralPath $Temporary -Force
        }
    }
}

foreach ($Dataset in @("coco8", "coco128")) {
    $Archive = Join-Path $ProjectRoot "datasets\$Dataset.zip"
    $Expanded = Join-Path $ProjectRoot "datasets\$Dataset"
    if (-not (Test-Path -LiteralPath $Expanded -PathType Container)) {
        Expand-Archive -LiteralPath $Archive -DestinationPath (Split-Path -Parent $Expanded)
        Write-Host "Expanded $Dataset"
    }
}

Write-Host "YOLO checkpoints and benchmark assets are ready."
