param(
    [string]$KeycloakUrl = 'http://localhost:8090',
    [string]$Realm = 'retail',
    [string]$AdminUsername = '',
    [switch]$SkipInstall
)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
Push-Location $projectRoot
try {
    if (-not $SkipInstall) {
        & npm --prefix backend ci
        if ($LASTEXITCODE -ne 0) { throw 'Backend dependency install failed' }
        & npm --prefix auth_service ci
        if ($LASTEXITCODE -ne 0) { throw 'Auth dependency install failed' }
    }
    # Passwords are prompted securely by Python or read from environment variables.
    $provisionArgs = @('scripts/dev/provision_retail_keycloak.py', '--url', $KeycloakUrl, '--realm', $Realm)
    if ($AdminUsername) { $provisionArgs += @('--admin-user', $AdminUsername) }
    & python @provisionArgs
    if ($LASTEXITCODE -ne 0) { throw 'Keycloak provisioning failed' }
    & python scripts/dev/configure_retail_services.py
    if ($LASTEXITCODE -ne 0) { throw 'Local configuration failed' }
    & npm --prefix backend run dev:provision-user
    if ($LASTEXITCODE -ne 0) { throw 'Database provisioning failed. Configure .local/db-owner.env with a table-owner connection.' }
    Write-Host 'Retail demo provisioning complete. Run scripts/dev/start-retail.ps1.'
} finally { Pop-Location }
