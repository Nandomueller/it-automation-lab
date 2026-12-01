<#
.SYNOPSIS
    Verbindet mit Microsoft Graph für den Test-Tenant.
.DESCRIPTION
    Ohne -App: Anmeldung als Person mit delegierten Rechten, standardmässig nur Leserechte.
    Mit -Write kommen Schreibrechte dazu.
    Mit -App: Anmeldung als App mit Client-ID und Secret aus der .env,
    zum Beispiel -App lifecycle für LIFECYCLE_CLIENT_ID und LIFECYCLE_CLIENT_SECRET.
.EXAMPLE
    . .\common\Connect-Lab.ps1
    Connect-Lab
    Connect-Lab -App lifecycle
#>

function Read-LabEnv {
    # Liest die .env im Hauptordner des Repositorys als Name-Wert-Paare
    $path = Join-Path $PSScriptRoot "..\.env"
    if (-not (Test-Path $path)) { throw ".env nicht gefunden: $path" }
    $values = @{}
    foreach ($line in Get-Content $path) {
        if ($line -match '^\s*([A-Z_]+)\s*=\s*(.*)$') {
            $values[$Matches[1]] = $Matches[2].Trim()
        }
    }
    return $values
}

function Connect-Lab {
    [CmdletBinding()]
    param(
        [string]$Tenant = "nandolab.onmicrosoft.com",
        [switch]$Write,
        [string]$App
    )

    # Anmeldung als App
    if ($App) {
        $config = Read-LabEnv
        $prefix = $App.ToUpper()
        $clientId = $config["${prefix}_CLIENT_ID"]
        $secret = $config["${prefix}_CLIENT_SECRET"]
        $tenantId = $config["GRAPH_TENANT_ID"]
        if (-not $clientId -or -not $secret -or -not $tenantId) {
            throw "${prefix}_CLIENT_ID, ${prefix}_CLIENT_SECRET oder GRAPH_TENANT_ID fehlt in der .env."
        }

        $context = Get-MgContext
        if ($context -and $context.AuthType -eq "AppOnly" -and $context.ClientId -eq $clientId) {
            Write-Host "Bereits verbunden als App $($context.AppName)" -ForegroundColor Green
            return
        }

        $credential = [pscredential]::new($clientId, (ConvertTo-SecureString $secret -AsPlainText -Force))
        Connect-MgGraph -TenantId $tenantId -ClientSecretCredential $credential -NoWelcome

        $context = Get-MgContext
        Write-Host "Verbunden als App $($context.AppName)" -ForegroundColor Green
        Write-Host "Rechte: $($context.Scopes -join ', ')"
        return
    }

    # Anmeldung als Person
    $scopes = @("User.Read.All", "Group.Read.All")
    if ($Write) {
        $scopes = @("User.ReadWrite.All", "Group.ReadWrite.All")
    }

    $context = Get-MgContext
    if ($context -and $context.AuthType -ne "AppOnly") {
        $missing = $scopes | Where-Object { $_ -notin $context.Scopes }
        if ($context.Account -like "*@$Tenant" -and -not $missing) {
            Write-Host "Bereits verbunden als $($context.Account)" -ForegroundColor Green
            return
        }
    }

    Connect-MgGraph -TenantId $Tenant -Scopes $scopes -NoWelcome

    $context = Get-MgContext
    if ($context.Account -notlike "*@$Tenant") {
        Disconnect-MgGraph | Out-Null
        throw "Falsches Konto: $($context.Account). Bitte mit einem Konto aus $Tenant anmelden."
    }

    Write-Host "Verbunden als $($context.Account)" -ForegroundColor Green
    Write-Host "Rechte: $($context.Scopes -join ', ')"
}