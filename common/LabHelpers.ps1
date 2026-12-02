<#
.SYNOPSIS
    Gemeinsame Hilfsfunktionen für die PowerShell-Skripte aller Projekte.
.DESCRIPTION
    Write-LabLog schreibt ins selbe Protokoll wie common/logger.py (logs/JJJJ-MM-TT.log).
    Invoke-LabRetry wiederholt Graph-Befehle bei vorübergehenden Fehlern.
#>

function Write-LabLog {
    # Schreibt eine Zeile im gleichen Format wie das Python-Protokoll, auch im Testmodus
    param(
        [Parameter(Mandatory)]
        [string]$Message,
        [ValidateSet("INFO", "WARNING", "ERROR")]
        [string]$Level = "INFO",
        [string]$Name = "powershell"
    )
    try {
        $dir = Join-Path $PSScriptRoot "..\logs"
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -WhatIf:$false | Out-Null }
        $file = Join-Path $dir "$(Get-Date -Format 'yyyy-MM-dd').log"
        $line = "{0} | {1} | {2} | {3}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Name, $Message
        Add-Content -Path $file -Value $line -Encoding utf8 -WhatIf:$false
    } catch {
        # Ein Fehler beim Protokollieren soll nie das eigentliche Skript abbrechen
    }
}

function Invoke-LabRetry {
    # Führt einen Befehl aus und wiederholt ihn bei vorübergehenden Fehlern von Microsoft Graph
    param(
        [Parameter(Mandatory)]
        [scriptblock]$Action,
        [string]$Description = "Vorgang",
        [int]$Attempts = 3,
        [int]$DelaySeconds = 5
    )
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            return & $Action
        } catch {
            $message = $_.Exception.Message
            $temporary = $message -match "ConcurrencyViolation|409|429|TooManyRequests|503|ServiceUnavailable"
            if ($attempt -eq $Attempts -or -not $temporary) { throw }
            Write-Warning "${Description}: Microsoft verarbeitet noch andere Änderungen. Neuer Versuch in $DelaySeconds Sekunden ($attempt von $Attempts)."
            Write-LabLog "${Description}: vorübergehender Fehler, Versuch $attempt von $Attempts" -Level WARNING
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}
