<#
.SYNOPSIS
    Baut einen austretenden Mitarbeiter im Test-Tenant ab (Offboarding).
.DESCRIPTION
    Sucht den Benutzer anhand von Vor- und Nachname aus einer JSON-Datei, sperrt die Anmeldung,
    beendet alle Sitzungen, entfernt ihn aus allen Gruppen und gibt seine Lizenzen frei.
    Die Schritte werden sofort ausgeführt. Das Austrittsdatum wird nur dokumentiert.
    Aus Sicherheitsgründen werden nur Mitarbeiterkonten bearbeitet, also Mitglieder von GRP-Alle-Mitarbeitenden.
    Jeder Schritt wird unter logs/ protokolliert.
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
. (Join-Path $PSScriptRoot "..\common\LabHelpers.ps1")

# Module ohne Testmodus laden, sonst meldet -WhatIf auch interne Vorgänge der Module
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups, Microsoft.Graph.Users.Actions
$WhatIfPreference = $whatIf

$LogName       = "offboarding"
$EmployeeGroup = "GRP-Alle-Mitarbeitenden"

try {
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
    Write-LabLog "Start für $displayName, Austritt $($leaveDate.ToString('dd.MM.yyyy')), Testmodus: $([bool]$WhatIfPreference)" -Name $LogName

    # 2. Verbinden und Benutzer suchen
    Connect-Lab -App lifecycle

    $name = $displayName.Replace("'", "''")
    $users = @(Get-MgUser -Filter "displayName eq '$name'" -Property Id, DisplayName, UserPrincipalName, Department, AccountEnabled, AssignedLicenses -ErrorAction Stop)

    if ($users.Count -eq 0) { throw "Es gibt keinen Benutzer mit dem Namen $displayName. Es wurde nichts geändert." }
    if ($users.Count -gt 1) {
        throw "Es gibt mehrere Benutzer mit dem Namen ${displayName}: $($users.UserPrincipalName -join ', '). Bitte eindeutig angeben."
    }
    $user = $users[0]
    $upn = $user.UserPrincipalName

    # Gruppenmitgliedschaften lesen
    $groups = @(Get-MgUserMemberOf -UserId $user.Id -All -ErrorAction Stop |
        Where-Object { $_.AdditionalProperties["@odata.type"] -eq "#microsoft.graph.group" } |
        ForEach-Object { [pscustomobject]@{ Id = $_.Id; DisplayName = $_.AdditionalProperties["displayName"] } })

    # Sicherheitsprüfung: nur Mitarbeiterkonten
    if ($groups.DisplayName -notcontains $EmployeeGroup) {
        if (-not $user.AccountEnabled) {
            throw "$upn ist bereits gesperrt und nicht mehr in $EmployeeGroup. Vermutlich wurde das Konto schon offboardet. Es wurde nichts geändert."
        }
        throw "$upn ist nicht in $EmployeeGroup und gilt deshalb nicht als Mitarbeiterkonto. Aus Sicherheitsgründen wurde nichts geändert."
    }

    $licenses = @($user.AssignedLicenses.SkuId | Where-Object { $_ })

    Write-Host ""
    Write-Host "Geplantes Offboarding" -ForegroundColor Cyan
    Write-Host "  Name:          $($user.DisplayName)"
    Write-Host "  Benutzer:      $upn"
    Write-Host "  Abteilung:     $(if ($user.Department) { $user.Department } else { '-' })"
    Write-Host "  Austritt:      $($leaveDate.ToString('dd.MM.yyyy'))"
    Write-Host "  Ausführung:    sofort, das Austrittsdatum wird nur dokumentiert"
    Write-Host "  Anmeldung:     $(if ($user.AccountEnabled) { 'aktiv, wird gesperrt' } else { 'bereits gesperrt' })"
    Write-Host "  Gruppen:       $($groups.DisplayName -join ', ')"
    Write-Host "  Lizenzen:      $($licenses.Count)"
    Write-Host ""

    # 3. Anmeldung sperren
    if ($PSCmdlet.ShouldProcess($upn, "Anmeldung sperren")) {
        Invoke-LabRetry -Description "Anmeldung sperren" -Action {
            Update-MgUser -UserId $user.Id -AccountEnabled:$false -ErrorAction Stop
        }
        Write-Host "Anmeldung gesperrt." -ForegroundColor Green
        Write-LabLog "Anmeldung von $upn gesperrt" -Name $LogName
    }

    # 4. Alle Sitzungen beenden
    if ($PSCmdlet.ShouldProcess($upn, "Alle Sitzungen beenden")) {
        Invoke-LabRetry -Description "Sitzungen beenden" -Action {
            Revoke-MgUserSignInSession -UserId $user.Id -ErrorAction Stop | Out-Null
        }
        Write-Host "Alle Sitzungen beendet." -ForegroundColor Green
        Write-LabLog "Sitzungen von $upn beendet" -Name $LogName
    }

    # 5. Aus allen Gruppen entfernen, ein bereits entferntes Mitglied gilt als Erfolg
    $removed = @()
    foreach ($group in $groups) {
        if ($PSCmdlet.ShouldProcess($group.DisplayName, "$upn entfernen")) {
            try {
                Invoke-LabRetry -Description "Gruppe $($group.DisplayName)" -Action {
                    try {
                        Remove-MgGroupMemberByRef -GroupId $group.Id -DirectoryObjectId $user.Id -ErrorAction Stop
                    } catch {
                        if ($_.Exception.Message -notmatch "does not exist|not found|NotFound") { throw }
                    }
                }
                $removed += $group.DisplayName
                Write-Host "Aus Gruppe $($group.DisplayName) entfernt." -ForegroundColor Green
                Write-LabLog "$upn aus Gruppe $($group.DisplayName) entfernt" -Name $LogName
            } catch {
                $reason = ($_.Exception.Message -split "`n")[0].Trim()
                Write-Warning "Konnte nicht aus $($group.DisplayName) entfernt werden: $reason"
                Write-LabLog "$upn konnte nicht aus $($group.DisplayName) entfernt werden: $reason" -Level WARNING -Name $LogName
            }
        }
    }

    # 6. Lizenzen freigeben, vor jedem Versuch den aktuellen Stand prüfen
    if ($licenses.Count -gt 0 -and $PSCmdlet.ShouldProcess($upn, "$($licenses.Count) Lizenz(en) freigeben")) {
        Invoke-LabRetry -Description "Lizenzen freigeben" -Action {
            $current = @((Get-MgUser -UserId $user.Id -Property AssignedLicenses -ErrorAction Stop).AssignedLicenses.SkuId | Where-Object { $_ })
            $toRemove = @($licenses | Where-Object { $current -contains $_ })
            if ($toRemove.Count -gt 0) {
                Set-MgUserLicense -UserId $user.Id -AddLicenses @() -RemoveLicenses $toRemove -ErrorAction Stop | Out-Null
            }
        }
        Write-Host "Lizenzen freigegeben." -ForegroundColor Green
        Write-LabLog "$($licenses.Count) Lizenz(en) von $upn freigegeben" -Name $LogName
    }

    # 7. Zusammenfassung
    Write-LabLog "Offboarding für $upn abgeschlossen" -Name $LogName
    [pscustomobject]@{
        Testmodus    = [bool]$WhatIfPreference
        Benutzername = $upn
        Anzeigename  = $user.DisplayName
        Austritt     = $leaveDate.ToString("dd.MM.yyyy")
        Ausführung   = "sofort"
        Gruppen      = if ($WhatIfPreference) { "nicht entfernt (Testmodus)" } else { "entfernt: $($removed -join ', ')" }
        Lizenzen     = if ($WhatIfPreference -or $licenses.Count -eq 0) { "keine freigegeben" } else { "$($licenses.Count) freigegeben" }
    }
}
catch {
    # Verständliche Meldung statt technischer Fehlerausgabe, Fehlercode 1 für Python und MCP
    $message = ($_.Exception.Message -split "`n")[0].Trim()
    Write-Host "Fehler: $message" -ForegroundColor Red
    Write-LabLog "Abgebrochen: $message" -Level ERROR -Name $LogName
    exit 1
}
finally {
    if (Get-MgContext) { Disconnect-MgGraph | Out-Null }
}
