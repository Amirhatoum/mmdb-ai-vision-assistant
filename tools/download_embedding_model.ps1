[CmdletBinding()]
param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $ProjectRoot "ai-service\models\multilingual-e5-small"
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

# Pin the exact MIT-licensed model revision. Only safetensors are downloaded;
# the pickle-based PyTorch checkpoint is deliberately excluded.
$Revision = "fd1525a9fd15316a2d503bf26ab031a61d056e98"
$BaseUrl = "https://huggingface.co/intfloat/multilingual-e5-small/resolve/$Revision"
$Artifacts = @(
    @{ Name = "config.json"; Bytes = 655; Sha256 = "69137736CAB8B8903A07FE8AFAAFDDA25AAC55415A12A55D1BFFA9F581ABF959" },
    @{ Name = "model.safetensors"; Bytes = 470641600; Sha256 = "1A55775F53449DAC10A2BCBC312469FAC40B96D53198C407081A831F81C98477" },
    @{ Name = "sentencepiece.bpe.model"; Bytes = 5069051; Sha256 = "CFC8146ABE2A0488E9E2A0C56DE7952F7C11AB059ECA145A0A727AFCE0DB2865" },
    @{ Name = "special_tokens_map.json"; Bytes = 167; Sha256 = "D05497F1DA52C5E09554C0CD874037A083E1DC1B9CFD48034D1C717F1AFC07A7" },
    @{ Name = "tokenizer.json"; Bytes = 17082730; Sha256 = "0B44A9D7B51C3C62626640CDA0E2C2F70FDACDC25BBBD68038369D14EBDF4C39" },
    @{ Name = "tokenizer_config.json"; Bytes = 443; Sha256 = "A1D6BC8734A6F635DC158508BEF000F8E2E5A759C7D92F984B2C86E5FF53425B" },
    @{ Name = "README.md"; Bytes = 497538; Sha256 = "0038DE97AEE16258CECBAD7FFDA4B4FEBD6953E747A00E0DDBC8E6ED241E9C1C" }
)

function Assert-Artifact {
    param(
        [string]$Path,
        [long]$ExpectedBytes,
        [string]$ExpectedSha256
    )
    $Item = Get-Item -LiteralPath $Path
    if ($Item.Length -ne $ExpectedBytes) {
        throw "Size mismatch for $Path. Expected $ExpectedBytes, received $($Item.Length)."
    }
    $ActualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
    if ($ActualHash -ne $ExpectedSha256) {
        throw "SHA-256 mismatch for $Path. Expected $ExpectedSha256, received $ActualHash."
    }
}

foreach ($Artifact in $Artifacts) {
    $Target = Join-Path $Destination $Artifact.Name
    if (Test-Path -LiteralPath $Target) {
        Assert-Artifact -Path $Target -ExpectedBytes $Artifact.Bytes -ExpectedSha256 $Artifact.Sha256
        Write-Host "Verified existing $($Artifact.Name)"
        continue
    }

    $Temporary = "$Target.download"
    try {
        & curl.exe --fail --location --show-error --retry 10 --retry-all-errors `
            --retry-delay 5 --connect-timeout 30 --continue-at - --output $Temporary `
            "$BaseUrl/$($Artifact.Name)?download=true"
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to download $($Artifact.Name) from pinned revision $Revision"
        }
        Assert-Artifact -Path $Temporary -ExpectedBytes $Artifact.Bytes -ExpectedSha256 $Artifact.Sha256
        Move-Item -LiteralPath $Temporary -Destination $Target
        Write-Host "Downloaded and verified $($Artifact.Name)"
    }
    finally {
        if (Test-Path -LiteralPath $Temporary) {
            Remove-Item -LiteralPath $Temporary -Force
        }
    }
}

Write-Host "multilingual-e5-small $Revision is ready at $Destination"
Write-Host "Runtime uses normalized 384-dimensional vectors padded with zeros to PostgreSQL vector(768)."
