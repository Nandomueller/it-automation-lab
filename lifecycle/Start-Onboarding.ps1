<#
.SYNOPSIS
    Legt einen neuen Mitarbeiter im Test-Tenant an (Onboarding).
.DESCRIPTION
    Liest die Angaben aus einer JSON-Datei, bildet den Benutzernamen, legt den Benutzer
    mit einem zufälligen Startpasswort an, weist die Gruppen und die Lizenz zu und gibt
    eine Zusammenfassung zurück. Jeder Schritt wird unter logs/ protokolliert, das Passwort nie.
    Mit -WhatIf werden alle Schritte nur angezeigt, im Tenant ändert sich nichts.
.EXAMPLE
    .\lifecycle\Start-Onboarding.ps1 -InputFile .\lifecycle\beispiele\lea-meier.json -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$InputFile,

    [string]$LicenseSku = "Office_365_w/o_Teams_Bundle_Business_Premium"
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "..\common\Connect-Lab.ps1")
. (Join-Path $PSScriptRoot "..\common\LabHelpers.ps1")

# Module ohne Testmodus laden, sonst meldet -WhatIf auch interne Vorgänge der Module
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups, Microsoft.Graph.Identity.DirectoryManagement, Microsoft.Graph.Users.Actions
$WhatIfPreference = $whatIf

# Einstellungen
$LogName       = "onboarding"
$Domain        = "nandolab.onmicrosoft.com"
$UsageLocation = "CH"
$AllGroup      = "GRP-Alle-Mitarbeitenden"
$DepartmentGroups = @{
    "Marketing" = "GRP-Marketing"
    "Verkauf"   = "GRP-Verkauf"
    "IT"        = "GRP-IT"
}

function ConvertTo-UserNamePart {
    # Macht aus einem Namen einen gültigen Teil des Benutzernamens: klein, ohne Umlaute und Sonderzeichen
    param([string]$Text)
    $result = $Text.Trim().ToLower()
    $map = @{ "ä" = "ae"; "ö" = "oe"; "ü" = "ue"; "é" = "e"; "è" = "e"; "à" = "a"; "ç" = "c" }
    foreach ($key in $map.Keys) { $result = $result.Replace($key, $map[$key]) }
    return ($result -replace "[^a-z0-9-]", "")
}

function New-StartPassword {
    # Erzeugt ein zufälliges Passwort mit Gross- und Kleinbuchstaben, Ziffern und Sonderzeichen
    $chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!?#%+".ToCharArray()
    do {
        $bytes = [byte[]]::new(16)
        [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
        $password = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
    } until ($password -cmatch "[A-Z]" -and $password -cmatch "[a-z]" -and $password -match "[0-9]" -and $password -match "[!?#%+]")
    return $password
}

try {
    # 1. Eingabe lesen und prüfen
    if (-not (Test-Path $InputFile)) { throw "Eingabedatei nicht gefunden: $InputFile" }
    $data = Get-Content $InputFile -Raw -Encoding UTF8 | ConvertFrom-Json

    foreach ($field in "vorname", "nachname", "abteilung", "startdatum") {
        if (-not $data.$field) { throw "Pflichtfeld '$field' fehlt in $InputFile." }
    }

    $departmentGroup = $DepartmentGroups[$data.abteilung]
    if (-not $departmentGroup) {
        throw "Unbekannte Abteilung '$($data.abteilung)'. Erlaubt sind: $($DepartmentGroups.Keys -join ', ')."
    }

    try {
        $startDate = [datetime]::ParseExact($data.startdatum, "yyyy-MM-dd", $null)
    } catch {
        throw "Startdatum '$($data.startdatum)' ist ungültig. Erwartet wird das Format JJJJ-MM-TT."
    }

    $displayName = "$($data.vorname.Trim()) $($data.nachname.Trim())"
    $mailNickname = "$(ConvertTo-UserNamePart $data.vorname).$(ConvertTo-UserNamePart $data.nachname)"
    $upn = "$mailNickname@$Domain"
    Write-LabLog "Start für $displayName ($upn), Testmodus: $([bool]$WhatIfPreference)" -Name $LogName

    # 2. Verbinden und Ausgangslage prüfen
    Connect-Lab -App lifecycle

    $existing = Get-MgUser -Filter "userPrincipalName eq '$upn'" -ErrorAction Stop
    if ($existing) { throw "Der Benutzer $upn existiert bereits. Es wurde nichts angelegt." }

    $groups = foreach ($name in @($departmentGroup, $AllGroup)) {
        $group = Get-MgGroup -Filter "displayName eq '$name'" -ErrorAction Stop
        if (-not $group) { throw "Die Gruppe $name wurde im Tenant nicht gefunden." }
        $group
    }

    $sku = Get-MgSubscribedSku -All -ErrorAction Stop | Where-Object SkuPartNumber -eq $LicenseSku
    $freeLicenses = if ($sku) { $sku.PrepaidUnits.Enabled - $sku.ConsumedUnits } else { 0 }

    Write-Host ""
    Write-Host "Geplantes Onboarding" -ForegroundColor Cyan
    Write-Host "  Name:        $displayName"
    Write-Host "  Benutzer:    $upn"
    Write-Host "  Abteilung:   $($data.abteilung)"
    Write-Host "  Funktion:    $(if ($data.funktion) { $data.funktion } else { '-' })"
    Write-Host "  Startdatum:  $($startDate.ToString('dd.MM.yyyy'))"
    Write-Host "  Gruppen:     $($groups.DisplayName -join ', ')"
    Write-Host "  Lizenz:      $LicenseSku ($freeLicenses frei)"
    Write-Host ""

    # 3. Benutzer anlegen
    $password = $null
    $user = $null
    if ($PSCmdlet.ShouldProcess($upn, "Benutzer anlegen")) {
        $password = New-StartPassword
        $params = @{
            DisplayName       = $displayName
            GivenName         = $data.vorname.Trim()
            Surname           = $data.nachname.Trim()
            UserPrincipalName = $upn
            MailNickname      = $mailNickname
            AccountEnabled    = $true
            Department        = $data.abteilung
            UsageLocation     = $UsageLocation
            PasswordProfile   = @{ Password = $password; ForceChangePasswordNextSignIn = $true }
        }
        if ($data.funktion) { $params.JobTitle = $data.funktion }
        $user = New-MgUser @params -ErrorAction Stop
        Write-Host "Benutzer angelegt." -ForegroundColor Green
        Write-LabLog "Benutzer $upn angelegt" -Name $LogName
    }

    # 4. Gruppen zuweisen, ein bereits vorhandenes Mitglied gilt als Erfolg
    foreach ($group in $groups) {
        if ($PSCmdlet.ShouldProcess($group.DisplayName, "$upn als Mitglied hinzufügen")) {
            Invoke-LabRetry -Description "Gruppe $($group.DisplayName)" -Action {
                try {
                    New-MgGroupMember -GroupId $group.Id -DirectoryObjectId $user.Id -ErrorAction Stop
                } catch {
                    if ($_.Exception.Message -notmatch "already exist") { throw }
                }
            }
            Write-Host "Zur Gruppe $($group.DisplayName) hinzugefügt." -ForegroundColor Green
            Write-LabLog "$upn zur Gruppe $($group.DisplayName) hinzugefügt" -Name $LogName
        }
    }

    # 5. Lizenz zuweisen, vor jedem Versuch den aktuellen Stand prüfen
    $licenseStatus = "zugewiesen"
    if (-not $sku) {
        $licenseStatus = "nicht zugewiesen, Lizenz $LicenseSku nicht gefunden"
        Write-Warning "Die Lizenz $LicenseSku ist im Tenant nicht vorhanden."
        Write-LabLog "Lizenz $LicenseSku nicht vorhanden, $upn ohne Lizenz" -Level WARNING -Name $LogName
    } elseif ($freeLicenses -lt 1) {
        $licenseStatus = "nicht zugewiesen, keine freie Lizenz"
        Write-Warning "Keine freie Lizenz $LicenseSku. Der Benutzer wurde ohne Lizenz angelegt."
        Write-LabLog "Keine freie Lizenz, $upn ohne Lizenz" -Level WARNING -Name $LogName
    } elseif ($PSCmdlet.ShouldProcess($upn, "Lizenz $LicenseSku zuweisen")) {
        Invoke-LabRetry -Description "Lizenz" -Action {
            $current = @((Get-MgUser -UserId $user.Id -Property AssignedLicenses -ErrorAction Stop).AssignedLicenses.SkuId | Where-Object { $_ })
            if ($current -notcontains $sku.SkuId) {
                Set-MgUserLicense -UserId $user.Id -AddLicenses @(@{ SkuId = $sku.SkuId }) -RemoveLicenses @() -ErrorAction Stop | Out-Null
            }
        }
        Write-Host "Lizenz zugewiesen." -ForegroundColor Green
        Write-LabLog "Lizenz $LicenseSku an $upn zugewiesen" -Name $LogName
    }

    # 6. Zusammenfassung, das Passwort erscheint nur hier und nie im Protokoll
    Write-LabLog "Onboarding für $upn abgeschlossen" -Name $LogName
    [pscustomobject]@{
        Testmodus     = [bool]$WhatIfPreference
        Benutzername  = $upn
        Anzeigename   = $displayName
        Abteilung     = $data.abteilung
        Gruppen       = $groups.DisplayName -join ", "
        Lizenz        = if ($WhatIfPreference) { "nicht zugewiesen (Testmodus)" } else { $licenseStatus }
        Startpasswort = if ($password) { $password } else { "-" }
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
