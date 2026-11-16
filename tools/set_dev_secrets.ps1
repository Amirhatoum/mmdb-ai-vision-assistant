[CmdletBinding()]
param(
    [switch]$AIServiceToken,
    [switch]$JwtSecret
)

$ErrorActionPreference = "Stop"

function Read-MMDBSecret {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt
    )

    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        if ([string]::IsNullOrWhiteSpace($plain) -or $plain.Length -lt 32) {
            throw "$Prompt must contain at least 32 characters."
        }
        return $plain
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        $secure.Dispose()
    }
}

if (-not $AIServiceToken -and -not $JwtSecret) {
    throw "Specify -AIServiceToken, -JwtSecret, or both."
}

if ($AIServiceToken) {
    $env:AI_SERVICE_TOKEN = Read-MMDBSecret `
        -Prompt "AI service token (paste the same value in Python and Go terminals)"
}

if ($JwtSecret) {
    $env:MMDB_JWT_SECRET = Read-MMDBSecret `
        -Prompt "JWT signing secret (backend process only; never pass this to Flutter or Gradle)"
}

Write-Host "Requested MMDB development secrets are set for this PowerShell process."
