param([string]$AdminUser = 'postgres')
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$psqlCommand = Get-Command psql -ErrorAction SilentlyContinue
$psqlPath = if ($psqlCommand) { $psqlCommand.Source } else { 'C:\Program Files\PostgreSQL\15\bin\psql.exe' }
if (-not (Test-Path -LiteralPath $psqlPath)) { throw 'Install the PostgreSQL client or put psql on PATH.' }
# Prompt for the one-time administrator password; never save it or alter app URLs.
& $psqlPath -X -h localhost -p 5432 -U $AdminUser -d retail_store -W `
    -v ON_ERROR_STOP=1 -f (Join-Path $projectRoot 'backend/scripts/repair-retail-ownership.sql')
if ($LASTEXITCODE -ne 0) { throw 'Ownership repair failed; check the PostgreSQL error above.' }
Write-Host 'Retail ownership repaired. App connection remains shop_admin.'
