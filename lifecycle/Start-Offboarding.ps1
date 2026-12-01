<#
.SYNOPSIS
    Baut einen austretenden Mitarbeiter im Test-Tenant ab (Offboarding).
.DESCRIPTION
    Sucht den Benutzer anhand von Vor- und Nachname aus einer JSON-Datei, sperrt die Anmeldung,
    beendet alle Sitzungen, entfernt ihn aus allen Gruppen und gibt seine Lizenzen frei.
    Aus Sicherheitsgründen werden nur Mitarbeiterkonten bearbeitet, also Mitglieder von GRP-Alle-Mitarbeitenden.
    Mit -WhatIf werden alle Schritte nur angezeigt, im Tenant ändert sich nichts.
.EXAMPLE
    .\lifecycle\Start-Offboarding.ps1 -InputFile .\lifecycle\beispiele\austritt-nora-test.json -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$InputFile
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "..\common\Connect-Lab.ps1")

# Module ohne Testmodus laden, sonst meldet -WhatIf auch interne Vorgänge der Module
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups, Microsoft.Graph.Users.Actions
$WhatIfPreference = $whatIf

$EmployeeGroup = "GRP-Alle-Mitarbeitenden"

# 1. Eingabe lesen und prüfen
if (-not (Test-Path $InputFile)) { throw "Eingabedatei nicht gefunden: $InputFile" }
$data = Get-Content $InputFile -Raw -Encoding UTF8 | ConvertFrom-Json

foreach ($field in "vorname", "nachname", "austrittsdatum") {
    if (-not $data.$field) { throw "Pflichtfeld '$field' fehlt in $InputFile." }
}

try {
    $leaveDate = [datetime]::ParseExact($data.austrittsdatum, "yyyy-MM-dd", $null)
} catch {
    throw "Austrittsdatum '$($data.austrittsdatum)' ist ungültig. Erwartet wird das Format JJJJ-MM-TT."
}

$displayName = "$($data.vorname.Trim()) $($data.nachname.Trim())"

# 2. Verbinden und Benutzer suchen
Connect-Lab -App lifecycle

try {
    $name = $displayName.Replace("'", "''")
    $users = @(Get-MgUser -Filter "displayName eq '$name'" -Property Id, DisplayName, UserPrincipalName, Department, AccountEnabled, AssignedLicenses)

    if ($users.Count -eq 0) { throw "Es gibt keinen Benutzer mit dem Namen $displayName. Es wurde nichts geändert." }
    if ($users.Count -gt 1) {
        throw "Es gibt mehrere Benutzer mit dem Namen ${displayName}: $($users.UserPrincipalName -join ', '). Bitte eindeutig angeben."
    }
    $user = $users[0]

    # Gruppenmitgliedschaften lesen
    $groups = @(Get-MgUserMemberOf -UserId $user.Id -All |
        Where-Object { $_.AdditionalProperties["@odata.type"] -eq "#microsoft.graph.group" } |
        ForEach-Object { [pscustomobject]@{ Id = $_.Id; DisplayName = $_.AdditionalProperties["displayName"] } })

    # Sicherheitsprüfung: nur Mitarbeiterkonten
    if ($groups.DisplayName -notcontains $EmployeeGroup) {
        throw "$($user.UserPrincipalName) ist nicht in $EmployeeGroup und gilt deshalb nicht als Mitarbeiterkonto. Aus Sicherheitsgründen wurde nichts geändert."
    }

    $licenses = @($user.AssignedLicenses.SkuId | Where-Object { $_ })

    Write-Host ""
    Write-Host "Geplantes Offboarding" -ForegroundColor Cyan
    Write-Host "  Name:          $($user.DisplayName)"
    Write-Host "  Benutzer:      $($user.UserPrincipalName)"
    Write-Host "  Abteilung:     $(if ($user.Department) { $user.Department } else { '-' })"
    Write-Host "  Austritt:      $($leaveDate.ToString('dd.MM.yyyy'))"
    Write-Host "  Anmeldung:     $(if ($user.AccountEnabled) { 'aktiv, wird gesperrt' } else { 'bereits gesperrt' })"
    Write-Host "  Gruppen:       $($groups.DisplayName -join ', ')"
    Write-Host "  Lizenzen:      $($licenses.Count)"
    Write-Host ""

    # 3. Anmeldung sperren
    if ($PSCmdlet.ShouldProcess($user.UserPrincipalName, "Anmeldung sperren")) {
        Update-MgUser -UserId $user.Id -AccountEnabled:$false
        Write-Host "Anmeldung gesperrt." -ForegroundColor Green
    }

    # 4. Alle Sitzungen beenden
    if ($PSCmdlet.ShouldProcess($user.UserPrincipalName, "Alle Sitzungen beenden")) {
        Revoke-MgUserSignInSession -UserId $user.Id | Out-Null
        Write-Host "Alle Sitzungen beendet." -ForegroundColor Green
    }

    # 5. Aus allen Gruppen entfernen
    $removed = @()
    foreach ($group in $groups) {
        if ($PSCmdlet.ShouldProcess($group.DisplayName, "$($user.UserPrincipalName) entfernen")) {
            try {
                Remove-MgGroupMemberByRef -GroupId $group.Id -DirectoryObjectId $user.Id
                $removed += $group.DisplayName
                Write-Host "Aus Gruppe $($group.DisplayName) entfernt." -ForegroundColor Green
            } catch {
                Write-Warning "Konnte nicht aus $($group.DisplayName) entfernt werden: $($_.Exception.Message)"
            }
        }
    }

    # 6. Lizenzen freigeben, bei gleichzeitigen Änderungen bis zu dreimal versuchen
    if ($licenses.Count -gt 0 -and $PSCmdlet.ShouldProcess($user.UserPrincipalName, "$($licenses.Count) Lizenz(en) freigeben")) {
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Set-MgUserLicense -UserId $user.Id -AddLicenses @() -RemoveLicenses $licenses | Out-Null
                Write-Host "Lizenzen freigegeben." -ForegroundColor Green
                break
            } catch {
                if ($attempt -eq 3 -or $_.Exception.Message -notmatch "ConcurrencyViolation|409") { throw }
                Write-Warning "Microsoft verarbeitet noch andere Änderungen. Neuer Versuch in 5 Sekunden ($attempt von 3)."
                Start-Sleep -Seconds 5
            }
        }
    }

    # 7. Zusammenfassung
    [pscustomobject]@{
        Testmodus       = [bool]$WhatIfPreference
        Benutzername    = $user.UserPrincipalName
        Anzeigename     = $user.DisplayName
        Austritt        = $leaveDate.ToString("dd.MM.yyyy")
        Gruppen         = if ($WhatIfPreference) { "nicht entfernt (Testmodus)" } else { "entfernt: $($removed -join ', ')" }
        Lizenzen        = if ($WhatIfPreference -or $licenses.Count -eq 0) { "keine freigegeben" } else { "$($licenses.Count) freigegeben" }
    }
}
finally {
    Disconnect-MgGraph | Out-Null
}
