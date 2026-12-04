param([string]$OpenSsl = '')
$ErrorActionPreference = 'Stop'
if (-not $OpenSsl) {
    $cmd = Get-Command openssl.exe -ErrorAction SilentlyContinue
    if ($cmd) { $OpenSsl = $cmd.Source }
    else {
        $candidates = @(
            (Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Git\usr\bin\openssl.exe')
        )
        $gitCmd = Get-Command git.exe -ErrorAction SilentlyContinue
        if ($gitCmd) {
            $gitRoot = Split-Path -Parent (Split-Path -Parent $gitCmd.Source)
            $candidates = @((Join-Path $gitRoot 'usr\bin\openssl.exe')) + $candidates
        }
        $found = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
        $OpenSsl = if ($found) { $found } else { Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe' }
    }
}
if (-not (Test-Path -LiteralPath $OpenSsl -PathType Leaf)) {
    throw 'OpenSSL not found. Install Git for Windows or pass -OpenSsl <full-path-to-openssl.exe>.'
}
function Invoke-OpenSsl {
    & $OpenSsl @args
    if ($LASTEXITCODE -ne 0) { throw ('OpenSSL failed: ' + ($args -join ' ')) }
}
$dir = Join-Path $PSScriptRoot 'data\tls'
$root = Split-Path -Parent $PSScriptRoot
$header = Join-Path $root 'wokwi\mqtt_root_ca.h'
$names = @('ca-key.pem','ca-cert.pem','broker-key.pem','broker-cert.pem')
$existing = @($names | Where-Object { Test-Path -LiteralPath (Join-Path $dir $_) })
if ($existing.Count -gt 0 -and $existing.Count -ne $names.Count) {
    throw 'Partial TLS certificate set. Back up the TLS folder, inspect it, and do not silently regenerate trust.'
}
if ($existing.Count -eq 0) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Push-Location $dir
    try {
        # Use a private CA dedicated to this isolated lab. Keep its key local.
        Invoke-OpenSsl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out ca-key.pem
        Invoke-OpenSsl req -new -x509 -key ca-key.pem -sha256 -days 1825 -subj '/CN=Nhom26 Lab Root CA' -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' -addext 'keyUsage=critical,keyCertSign,cRLSign' -out ca-cert.pem
        Invoke-OpenSsl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out broker-key.pem
        Invoke-OpenSsl req -new -key broker-key.pem -subj '/CN=host.wokwi.internal' -out broker.csr
        @'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:host.wokwi.internal,DNS:localhost,IP:127.0.0.1
'@ | Set-Content -LiteralPath 'broker.ext' -Encoding ASCII
        Invoke-OpenSsl x509 -req -in broker.csr -CA ca-cert.pem -CAkey ca-key.pem -CAcreateserial -out broker-cert.pem -days 365 -sha256 -extfile broker.ext
    } finally { Pop-Location }
} else { Write-Host 'Using existing local CA and broker certificates.' }
Push-Location $dir
try {
    Invoke-OpenSsl verify -CAfile ca-cert.pem -purpose sslserver -verify_hostname host.wokwi.internal broker-cert.pem
    Invoke-OpenSsl verify -CAfile ca-cert.pem -purpose sslserver -verify_ip 127.0.0.1 broker-cert.pem
    Invoke-OpenSsl verify -CAfile ca-cert.pem -purpose sslserver -verify_hostname localhost broker-cert.pem
    # DER public CA for Windows CurrentUser trust. Never import private keys.
    Invoke-OpenSsl x509 -in ca-cert.pem -outform DER -out ca-cert.cer
    $pem = (Get-Content -LiteralPath 'ca-cert.pem' -Raw).Trim()
    if (-not $pem.StartsWith('-----BEGIN CERTIFICATE-----')) { throw 'Invalid CA PEM' }
    $cpp = "#pragma once`n// Local public CA certificate, not a private key.`nstatic const char MQTT_ROOT_CA[] = R`"N26CA(`n$pem`n)N26CA`";`n"
    [System.IO.File]::WriteAllText($header,$cpp,[System.Text.Encoding]::ASCII)
} finally { Pop-Location }
Write-Host ('TLS certificates: ' + $dir)
Write-Host ('ESP32 CA header: ' + $header)
Write-Host 'Keep ca-key.pem and broker-key.pem private. Do not share the TLS directory.'
Write-Host 'Next: trust ca-cert.cer in CurrentUser Root, rebuild firmware, start Node-RED and Wokwi.'
