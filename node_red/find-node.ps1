# Tim node.exe phien ban 22.13 tro len tren may, ke ca khi Node.js khong nam trong PATH.
# Dung chung cho install.ps1 va start.ps1. Dat bien moi truong IOT_NODE_EXE de chi dinh tay.
function Find-NodeExe {
    $candidates = New-Object System.Collections.Generic.List[string]

    if ($env:IOT_NODE_EXE) { $candidates.Add($env:IOT_NODE_EXE) }

    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if ($cmd) { $candidates.Add($cmd.Source) }

    $fixed = @()
    if ($env:ProgramFiles) { $fixed += (Join-Path $env:ProgramFiles 'nodejs\node.exe') }
    if (${env:ProgramFiles(x86)}) { $fixed += (Join-Path ${env:ProgramFiles(x86)} 'nodejs\node.exe') }
    if ($env:LOCALAPPDATA) { $fixed += (Join-Path $env:LOCALAPPDATA 'Programs\nodejs\node.exe') }
    if ($env:USERPROFILE) {
        $fixed += (Join-Path $env:USERPROFILE 'scoop\apps\nodejs\current\node.exe')
        $fixed += (Join-Path $env:USERPROFILE '.volta\bin\node.exe')
        $fixed += (Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe')
    }
    foreach ($f in $fixed) { $candidates.Add($f) }

    # nvm-windows va ban Node di kem Laragon/XAMPP tren cac o dia thong dung
    $patterns = @()
    if ($env:ProgramData) { $patterns += (Join-Path $env:ProgramData 'nvm\v*\node.exe') }
    if ($env:APPDATA) { $patterns += (Join-Path $env:APPDATA 'nvm\v*\node.exe') }
    foreach ($drive in @('C', 'D', 'E')) {
        $patterns += "${drive}:\laragon\bin\nodejs\node-v*\node.exe"
        $patterns += "${drive}:\*\laragon\bin\nodejs\node-v*\node.exe"
    }
    foreach ($pattern in $patterns) {
        foreach ($hit in (Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue)) {
            $candidates.Add($hit.FullName)
        }
    }

    foreach ($path in $candidates) {
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $raw = $null
        try { $raw = & $path --version } catch { continue }
        if (-not $raw) { continue }
        $parts = ([string]$raw).Trim().TrimStart('v').Split('.')
        $major = 0
        $minor = 0
        [void][int]::TryParse($parts[0], [ref]$major)
        if ($parts.Length -gt 1) { [void][int]::TryParse($parts[1], [ref]$minor) }
        # node:sqlite co tu ban 22.13
        if ($major -gt 22 -or ($major -eq 22 -and $minor -ge 13)) { return $path }
    }
    return $null
}

function Get-NodeNotFoundMessage {
    return @'
Khong tim thay Node.js phien ban 22.13 tro len tren may.
Cach xu ly:
  1. Cai Node.js LTS tai https://nodejs.org (chon ban 22 tro len), mo lai cua so roi chay lai.
  2. Hoac neu may da co san node.exe (vi du ban di kem Laragon), dat bien moi truong:
     setx IOT_NODE_EXE "D:\duong\dan\toi\node.exe"
     roi mo lai cua so Command Prompt va chay lai.
'@
}
