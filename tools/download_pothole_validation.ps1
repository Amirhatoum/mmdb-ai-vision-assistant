param(
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $repositoryRoot "datasets\pothole-validation"
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null

$revision = "7191ceeb92bbf46359794d7ba23a884043da96e1"
$root = "https://huggingface.co/datasets/Ryukijano/Pothole-detection-Yolov8/resolve/$revision/test"
$samples = @(
    @{ Stem = "0004_jpg.rf.f92ab952cd8544f887caf35fcccbcd10"; ImageBytes = 58508; ImageHash = "9EE2B6A63C30BE888A60AE94ADFBB998A9CCE32EABEC19F80D0D6061E8836742"; LabelBytes = 74; LabelHash = "C95772F0641737243CA84556878D039136D230EF81CA23856F2AA4039DF49CC3" },
    @{ Stem = "0040_jpg.rf.ce9dde51c6f4e3fdfb4ad43b0ab1a623"; ImageBytes = 70483; ImageHash = "DFA8C906C7D2C308CA11E86EFC0AD1DA328792440D7C92AC48BB7E588CFEBF53"; LabelBytes = 39; LabelHash = "28FF6405A41196AC50A46B39DF4D730784860BF5873DB66A037956B12760BFD0" },
    @{ Stem = "0041_jpg.rf.1f8a699096c7118149354819e27b8018"; ImageBytes = 87443; ImageHash = "115B215CD85CAF77E73919247215D24DBF1B7F85AD2A65127565DBCE39769A24"; LabelBytes = 119; LabelHash = "9F64E223BBB954B2DC4D27EBEDCF42FD1A103B2CD495A48E5252BAC4553716B9" },
    @{ Stem = "0081_jpg.rf.d1735a9bb243cb526d9e3e094531c94b"; ImageBytes = 59028; ImageHash = "FB232F1FBBA5CCEE431DA3C41EBDB433A875369E1D36521993BCD168CAA37FB6"; LabelBytes = 41; LabelHash = "98E4212C042B24EC59A0DD60674F7C61C546B7E2AEB0752229EAA3D9B42D9E6F" },
    @{ Stem = "0096_jpg.rf.de125945c49ee744d62c17da76d4d68c"; ImageBytes = 73216; ImageHash = "FF0AEAEE2E4D25A8B63BCF71DA14C88551F7CF694040DA9AECE68136535410CB"; LabelBytes = 245; LabelHash = "F3F6B45313338ABFE96158153BF09AA7361A34B379BCEA5F7BC9AE778910A9A5" },
    @{ Stem = "0107_jpg.rf.b36504f4b2e1ec9ff8cebacf8ab4c255"; ImageBytes = 105220; ImageHash = "0A9841DF3D4D084BF0B0F61813BD599DB4F5EBF991008DB3DA14090728E34919"; LabelBytes = 37; LabelHash = "5E7117E9D8DB463E669D422676F73F4D998F62C4330C95E32B26A279F52F6FB2" },
    @{ Stem = "0118_jpg.rf.fe3852eb5521e8919a668ba3a9207f8d"; ImageBytes = 80199; ImageHash = "BE224061FCFE818663D750FD9345A4439D0884040FBD92F1B701D5BACC495D95"; LabelBytes = 79; LabelHash = "DB906342238D9B3838039666C4B217A6D8E9639E0171E0DC1D3F5F4DA461F17D" },
    @{ Stem = "0129_jpg.rf.ba3c9ced9c7139a017f2b8a136c641f7"; ImageBytes = 62297; ImageHash = "2A4AC1C3E9BD4950BD04A0BF54C7CEF9B6E7EE2B0EADC6C01BC17729BB8864D3"; LabelBytes = 78; LabelHash = "D9C537B576B64441DACC9045CA45D979A2746504F36153D28070216269C42812" },
    @{ Stem = "0148_jpg.rf.878d22109d19b7062b708cdf0301d3ce"; ImageBytes = 55592; ImageHash = "9995E7C6BE7BCE33A9C53F142124895185861BE7292E5A1C588FFBCFDBE1FFF8"; LabelBytes = 41; LabelHash = "4DA4209542AB007A63D65EFF623317124B01F5BA000AABA42B05C83EB8202BD6" },
    @{ Stem = "0151_jpg.rf.8530ac502a1dbc4c2b732e222c2a1d9b"; ImageBytes = 57239; ImageHash = "F2DA3A7977D3F1D290F5ABE2554D20957B5138F23354DF5BBE79C658EEB4BD11"; LabelBytes = 159; LabelHash = "2AAC4FA0BEBA2C1550D9229FFE732E477C6377E2D5FC12E71EE5DA018EAE7172" }
)

foreach ($sample in $samples) {
    foreach ($asset in @(
        @{ Directory = "images"; Extension = "jpg"; Bytes = $sample.ImageBytes; Hash = $sample.ImageHash },
        @{ Directory = "labels"; Extension = "txt"; Bytes = $sample.LabelBytes; Hash = $sample.LabelHash }
    )) {
        $name = "$($sample.Stem).$($asset.Extension)"
        $path = Join-Path $Destination $name
        if (-not (Test-Path -LiteralPath $path)) {
            $url = "$root/$($asset.Directory)/$name"
            & curl.exe --fail --location --retry 5 --retry-delay 2 --output $path $url
            if ($LASTEXITCODE -ne 0) {
                throw "Failed to download $url"
            }
        }
        $item = Get-Item -LiteralPath $path
        if ($item.Length -ne $asset.Bytes) {
            throw "Size mismatch for $path. Expected $($asset.Bytes), received $($item.Length)."
        }
        $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
        if ($actual -ne $asset.Hash) {
            throw "Checksum mismatch for $path. Expected $($asset.Hash), received $actual."
        }
    }
}
Write-Host "Ten pinned pothole validation image/label pairs ready at $Destination"
Write-Host "Source dataset declares the OpenRAIL license on its Hugging Face card."
