<#
.SYNOPSIS
    Legt einen neuen Mitarbeiter im Test-Tenant an (Onboarding).
.DESCRIPTION
    Liest die Angaben aus einer JSON-Datei, bildet den Benutzernamen, legt den Benutzer
    mit einem zufälligen Startpasswort an, weist die Gruppen und die Lizenz zu und gibt
    eine Zusammenfassung zurück.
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

# Module ohne Testmodus laden, sonst meldet -WhatIf auch interne Vorgänge der Module
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups, Microsoft.Graph.Identity.DirectoryManagement, Microsoft.Graph.Users.Actions
$WhatIfPreference = $whatIf

# Einstellungen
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

# 2. Verbinden und Ausgangslage prüfen
Connect-Lab -App lifecycle

try {
    $existing = Get-MgUser -Filter "userPrincipalName eq '$upn'"
    if ($existing) { throw "Der Benutzer $upn existiert bereits. Es wurde nichts angelegt." }

    $groups = foreach ($name in @($departmentGroup, $AllGroup)) {
        $group = Get-MgGroup -Filter "displayName eq '$name'"
        if (-not $group) { throw "Die Gruppe $name wurde im Tenant nicht gefunden." }
        $group
    }

    $sku = Get-MgSubscribedSku -All | Where-Object SkuPartNumber -eq $LicenseSku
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
        $user = New-MgUser @params
        Write-Host "Benutzer angelegt." -ForegroundColor Green
    }

    # 4. Gruppen zuweisen
    foreach ($group in $groups) {
        if ($PSCmdlet.ShouldProcess($group.DisplayName, "$upn als Mitglied hinzufügen")) {
            New-MgGroupMember -GroupId $group.Id -DirectoryObjectId $user.Id
            Write-Host "Zur Gruppe $($group.DisplayName) hinzugefügt." -ForegroundColor Green
        }
    }

    # 5. Lizenz zuweisen
    $licenseStatus = "zugewiesen"
    if (-not $sku) {
        $licenseStatus = "nicht zugewiesen, Lizenz $LicenseSku nicht gefunden"
        Write-Warning "Die Lizenz $LicenseSku ist im Tenant nicht vorhanden."
    } elseif ($freeLicenses -lt 1) {
        $licenseStatus = "nicht zugewiesen, keine freie Lizenz"
        Write-Warning "Keine freie Lizenz $LicenseSku. Der Benutzer wurde ohne Lizenz angelegt."
    } elseif ($PSCmdlet.ShouldProcess($upn, "Lizenz $LicenseSku zuweisen")) {
        Set-MgUserLicense -UserId $user.Id -AddLicenses @(@{ SkuId = $sku.SkuId }) -RemoveLicenses @() | Out-Null
        Write-Host "Lizenz zugewiesen." -ForegroundColor Green
    }

    # 6. Zusammenfassung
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
finally {
    Disconnect-MgGraph | Out-Null
}
