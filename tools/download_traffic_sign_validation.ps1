param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "datasets\traffic-sign-validation"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$assets = @(
    @{
        Name = "roadwork-sign.png"
        Url = "https://thumb.wikimedia.org/wikipedia/commons/thumb/5/5b/Zeichen_123_HOF01275.png/960px-Zeichen_123_HOF01275.png"
        Bytes = 1304309
        Sha256 = "BDC70CEE5E9FF1CB9FF5073FE7DD8D34C697EA3385DD4CC757D0A7FF5E3002F9"
    },
    @{
        Name = "pedestrian-crossing.png"
        Url = "https://thumb.wikimedia.org/wikipedia/commons/thumb/1/12/Ped._Crossing.png/960px-Ped._Crossing.png"
        Bytes = 72683
        Sha256 = "13FB422A44F45AAA17EE4EAE7F2D81F433EE4A859934E9778B709AA76267A541"
    },
    @{
        Name = "training-results.csv"
        Url = "https://huggingface.co/AlessandroFerrante/StreetSignSenseY12n/resolve/01ea831ba91825bbc8c725ef7bb730e15de34fe4/metrics/results.csv"
        Bytes = 43093
        Sha256 = "0984DF3D1F385AEBA3D7E63394DFBF1213A2B8CBCFAF301EA132EA6D895A7A7B"
    },
    @{
        Name = "warn_construction-149~mand_pass_left-159.png"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/images/warn_construction-149~mand_pass_left-159.png"
        Bytes = 852705
        Sha256 = "DCC47DA14EE34909CFD7AB6ED5E4E797B012D6BCDE39E8CF190F7EC2CFD3AC76"
    },
    @{
        Name = "warn_construction-149~mand_pass_left-159.txt"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/labels/warn_construction-149~mand_pass_left-159.txt"
        Bytes = 78
        Sha256 = "3394914E192659ACBABDEAE959334C96FA0169146C5E150048630D096E2EA07C"
    },
    @{
        Name = "info_crosswalk-531.jpg"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/images/info_crosswalk-531.jpg"
        Bytes = 439278
        Sha256 = "B65BD5157501DA9E96BC6F409E1DB46320E53116D91F8FF9869ED036F6695BE6"
    },
    @{
        Name = "info_crosswalk-531.txt"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/labels/info_crosswalk-531.txt"
        Bytes = 39
        Sha256 = "0A5D2623AA2E18CF85A18050F0DB8D7A8916B7E46A058524E58EA4BBF4F39EC2"
    },
    @{
        Name = "warn_crosswalk-200~warn_right_curve-400.png"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/images/warn_crosswalk-200~warn_right_curve-400.png"
        Bytes = 992114
        Sha256 = "0C52B67F7DC870E6D899B03E3BB2F4E2DDF3BEE459E892B3F81D25AE80D552D5"
    },
    @{
        Name = "warn_crosswalk-200~warn_right_curve-400.txt"
        Url = "https://huggingface.co/datasets/AlessandroFerrante/StreetSignSet/resolve/115002208d380ea5a9f9116b31e2132f4c687593/test/labels/warn_crosswalk-200~warn_right_curve-400.txt"
        Bytes = 78
        Sha256 = "1B01D4B02BBF3A4372A17A0EA8B48A70C716DD8ABD6B5A7E6839A7FC8A616DE4"
    }
)

foreach ($asset in $assets) {
    $path = Join-Path $Destination $asset.Name
    if (-not (Test-Path -LiteralPath $path)) {
        & curl.exe --fail --location --retry 5 --retry-delay 3 --output $path $asset.Url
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
Write-Host "Traffic-sign validation evidence ready at $Destination"
Write-Host "Roadwork photo: PantheraLeo1359531, CC BY 4.0, Wikimedia Commons File:Zeichen 123 HOF01275.png"
Write-Host "Crossing diagram: DarisTheRoadSign, CC0 1.0, Wikimedia Commons File:Ped. Crossing.png"
