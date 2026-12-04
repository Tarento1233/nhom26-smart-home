param([int]$Port = 1880)
$ErrorActionPreference = 'Stop'

$nodeRedDir = $PSScriptRoot
$repoRoot = Split-Path -Parent $nodeRedDir
$dataDir = Join-Path $nodeRedDir 'data'
$tlsDir = if ($env:IOT_MQTT_TLS_DIR) { $env:IOT_MQTT_TLS_DIR } else { Join-Path $dataDir 'tls' }
$caFile = Join-Path $tlsDir 'ca-cert.cer'
$caHeader = Join-Path $repoRoot 'wokwi\mqtt_root_ca.h'

# 1. Kiem tra thu vien Node-RED
if (-not (Test-Path -LiteralPath (Join-Path $nodeRedDir 'node_modules\aedes'))) {
    Write-Host '[Chuan bi 1/4] Cai dat thu vien Node-RED...'
    & (Join-Path $nodeRedDir 'install.ps1')
    # $LASTEXITCODE chi duoc dat boi chuong trinh native; bo qua khi no chua co gia tri.
    if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw 'Cai dat Node-RED that bai.' }
}

# 2. Kiem tra chung chi TLS & header CA cho ESP32
$pemFiles = @('ca-key.pem', 'ca-cert.pem', 'broker-key.pem', 'broker-cert.pem')
$missingPem = @($pemFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $tlsDir $_)) })
if ($missingPem.Count -gt 0 -or -not (Test-Path -LiteralPath $caFile) -or -not (Test-Path -LiteralPath $caHeader)) {
    Write-Host '[Chuan bi 2/4] Khoi tao chung chi TLS cuc bo va header CA...'
    & (Join-Path $nodeRedDir 'setup-mqtt-tls.ps1')
    if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw 'setup-mqtt-tls.ps1 that bai.' }
}

# 3. Kiem tra Windows da tin cay CA cuc bo chua
$ca = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $caFile
$certStorePath = 'Cert:\CurrentUser\Root\' + $ca.Thumbprint
if (-not (Test-Path -LiteralPath $certStorePath)) {
    Write-Host ''
    Write-Host '================================================================'
    Write-Host 'Chung chi CA cuc bo (Nhom26 Lab Root CA) chua duoc Windows tin cay.'
    Write-Host ('Subject   : ' + $ca.Subject)
    Write-Host ('Thumbprint: ' + $ca.Thumbprint)
    Write-Host 'Windows se hien hop thoai xac nhan -> Bam YES (Co) de tin cay CA.'
    Write-Host '================================================================'
    Import-Certificate -FilePath $caFile -CertStoreLocation 'Cert:\CurrentUser\Root' | Out-Null
    if (-not (Test-Path -LiteralPath $certStorePath)) {
        throw 'Chua tin cay duoc CA trong Cert:\CurrentUser\Root. Hay chay lai va chon Yes.'
    }
    Write-Host 'Da tin cay CA thanh cong. (Neu Chrome/Edge dang mo san, hay tat mo lai neu con bao TLS.)'
}

# 4. Kiem tra firmware ESP32 TLS co khop voi sketch.ino & mqtt_root_ca.h khong
function Get-Sha256Hex([string]$filePath) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = $null
    try {
        $stream = [System.IO.File]::OpenRead($filePath)
        return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
    } finally {
        if ($null -ne $stream) { $stream.Dispose() }
        $sha.Dispose()
    }
}

$wokwiDir = Join-Path $repoRoot 'wokwi'
$tlsBuildDir = Join-Path $wokwiDir 'build\tls'
$mergedBin = Join-Path $tlsBuildDir 'sketch.ino.merged.bin'
$elfFile = Join-Path $tlsBuildDir 'sketch.ino.elf'
$buildInfoPath = Join-Path $tlsBuildDir 'build-info.json'
$needBuild = (-not (Test-Path -LiteralPath $mergedBin)) -or (-not (Test-Path -LiteralPath $elfFile)) -or (-not (Test-Path -LiteralPath $buildInfoPath))
if (-not $needBuild) {
    try {
        $info = Get-Content -LiteralPath $buildInfoPath -Raw | ConvertFrom-Json
        $curSketch = Get-Sha256Hex (Join-Path $wokwiDir 'sketch.ino')
        $curCa = Get-Sha256Hex $caHeader
        if ($info.sourceSha256 -ne $curSketch -or $info.caHeaderSha256 -ne $curCa) {
            $needBuild = $true
        }
    } catch {
        $needBuild = $true
    }
}
if ($needBuild) {
    Write-Host '[Chuan bi 3/4] Build firmware ESP32 TLS...'
    & (Join-Path $wokwiDir 'build.ps1')
    if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw 'Build firmware ESP32 that bai.' }
}

# 5. Kiem tra xung dot cong voi ban Node-RED cu (neu co)
$statusUrl = 'https://127.0.0.1:' + $Port + '/healthz'
$existing = $null
try { $existing = Invoke-RestMethod -Uri $statusUrl -TimeoutSec 2 } catch {}
if ($null -eq $existing) {
    $busy = Get-NetTCPConnection -LocalPort @($Port, 1883, 1884, 8883) -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $busy) {
        $owner = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $busy.OwningProcess) -ErrorAction SilentlyContinue
        $cmdLine = if ($owner) { $owner.CommandLine } else { '' }
        Write-Host ''
        Write-Host ('CANH BAO: Cong ' + $busy.LocalPort + ' dang bi chiem boi PID ' + $busy.OwningProcess)
        if ($cmdLine) { Write-Host ('Lenh: ' + $cmdLine) }
        $oldStopScript = 'D:\IOT\node_red\stop.ps1'
        if ($cmdLine -and ($cmdLine -like '*\IOT\node_red*') -and ($cmdLine -notlike '*DA_Final*') -and (Test-Path -LiteralPath $oldStopScript)) {
            $ans = Read-Host 'Day la Node-RED ban cu o D:\IOT. Ban co muon tat ban cu de chay ban DA_Final khong? [Y/N]'
            if ($ans -match '^[Yy]') {
                & $oldStopScript
                Start-Sleep -Seconds 2
            } else {
                throw 'Hay tat Node-RED ban cu (D:\IOT\tat_node_red.bat) truoc khi chay ban DA_Final.'
            }
        } else {
            throw ('Cong ' + $busy.LocalPort + ' dang duoc su dung boi tien trinh khac. Hay dong tien trinh do truoc.')
        }
    }
}
Write-Host '[Chuan bi 4/4] Moi thu san sang!'
