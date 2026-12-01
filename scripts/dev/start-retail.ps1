param([switch]$SkipBuild)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$localDir = Join-Path $projectRoot '.local'
if (-not (Test-Path -LiteralPath (Join-Path $localDir 'retail-dev.json'))) {
    throw 'Run scripts/dev/setup-retail.ps1 first.'
}
if (-not $SkipBuild) {
    & npm --prefix (Join-Path $projectRoot 'backend') run build
    if ($LASTEXITCODE -ne 0) { throw 'Backend build failed' }
    & npm --prefix (Join-Path $projectRoot 'auth_service') run build
    if ($LASTEXITCODE -ne 0) { throw 'Auth build failed' }
}
$nodePath = (Get-Command node -ErrorAction Stop).Source
$started = @()
foreach ($service in @(
    @{ Name = 'backend'; Port = 18080; Work = 'backend'; Script = 'dist/server.js' },
    @{ Name = 'auth'; Port = 18082; Work = 'auth_service'; Script = 'dist/server.js' },
    @{ Name = 'proxy'; Port = 18088; Work = 'backend'; Script = 'scripts/dev-proxy.cjs' }
)) {
    $listener = Get-NetTCPConnection -State Listen -LocalPort $service.Port -ErrorAction SilentlyContinue
    if ($listener) {
        Write-Host "Port $($service.Port) already has a listener; no process replaced."
        continue
    }
    $proc = Start-Process -FilePath $nodePath -ArgumentList @($service.Script) `
        -WorkingDirectory (Join-Path $projectRoot $service.Work) -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $localDir "$($service.Name).stdout.log") `
        -RedirectStandardError (Join-Path $localDir "$($service.Name).stderr.log") -PassThru
    $started += @{ Name = $service.Name; Pid = $proc.Id; Port = $service.Port }
}
$started | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $localDir 'started-processes.json') -Encoding UTF8
$started | Format-Table
Write-Host 'Local server URL: http://localhost:18088; Android emulator: http://10.0.2.2:18088'
