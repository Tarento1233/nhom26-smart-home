param([int]$Port = 1880, [switch]$NoBrowser)
$ErrorActionPreference = 'Stop'
$nodeCommand = Get-Command node -ErrorAction SilentlyContinue
$nodeExe = if ($nodeCommand) { $nodeCommand.Source } else { Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe' }
if (-not (Test-Path -LiteralPath $nodeExe)) { throw 'Node.js not found. Install Node.js 22 or newer.' }
$entry = Join-Path $PSScriptRoot 'node-red-service.cjs'
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'node_modules\aedes'))) { throw 'Run cai_dat_node_red.bat first.' }
$dataDir = Join-Path $PSScriptRoot 'data'
New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
$baseTopic = if ($env:IOT_MQTT_BASE) { $env:IOT_MQTT_BASE } else { 'nhom26/room1' }
$tlsDir = if ($env:IOT_MQTT_TLS_DIR) { $env:IOT_MQTT_TLS_DIR } else { Join-Path $dataDir 'tls' }
$caFile = Join-Path $tlsDir 'ca-cert.cer'
if (-not (Test-Path -LiteralPath $caFile)) { throw 'Run node_red/setup-mqtt-tls.ps1 first.' }
$ca = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $caFile
if (-not (Test-Path -LiteralPath ('Cert:\CurrentUser\Root\' + $ca.Thumbprint))) {
    throw 'Trust the locally generated lab CA in CurrentUser Root first. See docs/HUONG_DAN_MQTT_TLS.md.'
}
$statusUrl = 'https://127.0.0.1:' + $Port + '/healthz'
$existing = $null
try { $existing = Invoke-RestMethod -Uri $statusUrl -TimeoutSec 2 } catch {}
if ($null -ne $existing) {
    if ($existing.baseTopic -ne $baseTopic) { throw 'Port is already used by another Node-RED instance.' }
    Write-Host ('Node-RED is already running: https://localhost:' + $Port + '/dashboard/room')
    if (-not $NoBrowser) { Start-Process ('https://localhost:' + $Port + '/dashboard/room') }
    exit 0
}

$env:PORT = [string]$Port
$nodeArgs = @('--max-old-space-size=384', ('"{0}"' -f $entry))
$service = Start-Process -FilePath $nodeExe -ArgumentList $nodeArgs -WorkingDirectory $PSScriptRoot -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput (Join-Path $dataDir 'node-red.log') -RedirectStandardError (Join-Path $dataDir 'node-red-error.log')
@{ pid = $service.Id; port = $Port; baseTopic = $baseTopic; userDir = $PSScriptRoot; startedAt = $service.StartTime.ToString('o') } |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dataDir 'service.json') -Encoding UTF8
Write-Host 'Starting Node-RED. Please wait...'
$ready = $false
for ($attempt = 0; $attempt -lt 45; $attempt++) {
    if ($service.HasExited) { throw ('Node-RED exited. See ' + (Join-Path $dataDir 'node-red-error.log')) }
    try {
        $status = Invoke-RestMethod -Uri $statusUrl -TimeoutSec 1
        $runtimeUrl = 'https://127.0.0.1:' + $Port + '/flows/state'
        $securityPath = if ($env:IOT_SECURITY_FILE) { $env:IOT_SECURITY_FILE } else { Join-Path $dataDir 'security.json' }
        $security = Get-Content -LiteralPath $securityPath -Raw | ConvertFrom-Json
        $authHeaders = @{ Authorization = 'Bearer ' + $security.serviceToken }
        $runtime = Invoke-RestMethod -Uri $runtimeUrl -Headers $authHeaders -TimeoutSec 1
        if ($runtime.state -ne 'start') {
            Invoke-RestMethod -Uri $runtimeUrl -Headers $authHeaders -Method Post -ContentType 'application/json' -Body '{"state":"start"}' -TimeoutSec 3 | Out-Null
        }
        if ($status.baseTopic -eq $baseTopic) { $ready = $true; break }
    } catch {}
    Start-Sleep -Seconds 1
}
if (-not $ready) { throw ('Node-RED is not ready yet. See ' + (Join-Path $dataDir 'node-red.log')) }
Write-Host ('Dashboard: https://localhost:' + $Port + '/dashboard/room')
Write-Host ('Flow editor: https://localhost:' + $Port)
Write-Host ('Login credentials: ' + (Join-Path $dataDir 'TAI_KHOAN_DEMO.txt'))
Write-Host 'Node-RED is running in the background. Use tat_node_red.bat to stop it.'
if (-not $NoBrowser) { Start-Process ('https://localhost:' + $Port + '/dashboard/room') }
