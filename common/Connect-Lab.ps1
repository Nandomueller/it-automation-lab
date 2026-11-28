<#
.SYNOPSIS
    Verbindet mit Microsoft Graph für den Test-Tenant.
.DESCRIPTION
    Meldet mich mit delegierten Rechten an. Standardmässig nur mit Leserechten.
    Mit -Write kommen die Schreibrechte dazu, die das Onboarding in Projekt 2 braucht.
    Eine bestehende Verbindung wird wiederverwendet, wenn Konto und Rechte passen.
.EXAMPLE
    . .\common\Connect-Lab.ps1
    Connect-Lab
#>
function Connect-Lab {
    [CmdletBinding()]
    param(
        [string]$Tenant = "nandolab.onmicrosoft.com",
        [switch]$Write
    )

    $scopes = @("User.Read.All", "Group.Read.All")
    if ($Write) {
        $scopes = @("User.ReadWrite.All", "Group.ReadWrite.All")
    }

    # Bestehende Verbindung wiederverwenden, wenn Konto und Rechte passen
    $context = Get-MgContext
    if ($context) {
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
