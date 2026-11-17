[CmdletBinding()]
param(
    [string]$Destination
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $ProjectRoot "ai-service\models\depth-anything-v2-small"
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$BaseUrl = "https://huggingface.co/depth-anything/Depth-Anything-V2-Small-hf/resolve/main"
$Artifacts = @(
    @{
        Name = "model.safetensors"
        Sha256 = "3152477CE0D8D6978D76B995120DE97CB5B928701FD0F817769F59E249A16B70"
    },
    @{
        Name = "config.json"
        Sha256 = "C56698D3643DDE1F83EA2212759E6B31A22B8F827246A36DD007EE8A22B3FF75"
    },
    @{
        Name = "preprocessor_config.json"
        Sha256 = "D41175C0D889477CA8FC67191E540FAEF14BAF6275157B3FDECF78469E6BBF84"
    },
    @{
        Name = "README.md"
        Sha256 = "319566441DAAAC0C5ED83E75A8FD19BAE0863F3275E23F147C06FE0906EDF6FB"
    }
)

foreach ($Artifact in $Artifacts) {
    $Target = Join-Path $Destination $Artifact.Name
    if (Test-Path -LiteralPath $Target) {
        $ExistingHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Target).Hash
        if ($ExistingHash -eq $Artifact.Sha256) {
            Write-Host "Verified existing $($Artifact.Name)"
            continue
        }
        throw "Refusing to overwrite $Target because its SHA-256 is unexpected: $ExistingHash"
    }

    $Temporary = "$Target.download"
    try {
        & curl.exe --location --fail --show-error --retry 10 --retry-all-errors `
            --connect-timeout 30 --output $Temporary "$BaseUrl/$($Artifact.Name)?download=true"
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed with exit code $LASTEXITCODE"
        }
        $DownloadedHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Temporary).Hash
        if ($DownloadedHash -ne $Artifact.Sha256) {
            throw "SHA-256 mismatch for $($Artifact.Name): $DownloadedHash"
        }
        Move-Item -LiteralPath $Temporary -Destination $Target
        Write-Host "Downloaded and verified $($Artifact.Name)"
    }
    finally {
        if (Test-Path -LiteralPath $Temporary) {
            Remove-Item -LiteralPath $Temporary -Force
        }
    }
}

Write-Host "Depth Anything V2 Small is ready at $Destination"
