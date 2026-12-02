# Projekt 2: Employee Lifecycle Automation

Ein Tool, das Ein- und Austritte in Microsoft Entra ID automatisiert. Eine Anfrage in normaler Sprache wie «Neue Mitarbeiterin Sara Keller, startet am 1. März im Verkauf» erzeugt einen fertig eingerichteten Benutzer mit Gruppen und Lizenz. Beim Austritt läuft der Prozess rückwärts.

> Lern- und Demo-Projekt in einem eigenen Test-Tenant. Alle Personen sind erfunden.

## Zwei Varianten

| | Terminal-Tool | Claude Desktop mit MCP |
|---|---|---|
| Eingabe | `python lifecycle\lifecycle_request.py "…"` | Chat in Claude Desktop |
| Claude | Über die Claude-API | Ruft die MCP-Werkzeuge `onboard_user` und `offboard_user` auf |
| Bestätigung | j/n im Terminal | Rückfrage im Chat und Erlaubnis vor jedem Werkzeugaufruf |

Beide Varianten verwenden dieselben PowerShell-Skripte.

## Ablauf

```mermaid
flowchart LR
    A[Anfrage in normaler Sprache] --> B{Claude}
    B -->|Terminal| C[lifecycle_request.py]
    B -->|Claude Desktop| D[MCP-Server]
    C --> E[Prüfung: Abteilung, Datum, fehlende Angaben]
    D --> E
    E --> F[Testmodus und Bestätigung]
    F --> G[Start-Onboarding.ps1 / Start-Offboarding.ps1]
    G --> H[(Test-Tenant)]
```

Claude schlägt vor, mein Code prüft, und erst nach meiner Bestätigung wird etwas geändert.

## Was die Skripte machen

**Onboarding** (`Start-Onboarding.ps1`)
1. Eingabe prüfen: Pflichtfelder, bekannte Abteilung, gültiges Startdatum
2. Benutzername bilden: `vorname.nachname@domain`, Umlaute werden umgewandelt
3. Prüfen, ob der Benutzer schon existiert, ob die Gruppen vorhanden sind und ob eine Lizenz frei ist
4. Benutzer mit zufälligem Startpasswort anlegen, Passwortänderung bei der ersten Anmeldung
5. Abteilungsgruppe und `GRP-Alle-Mitarbeitenden` zuweisen
6. Lizenz zuweisen, ohne freie Lizenz mit Warnung

**Offboarding** (`Start-Offboarding.ps1`)
1. Benutzer über den Namen suchen, bei mehreren Treffern abbrechen
2. Sicherheitsprüfung: nur Mitglieder von `GRP-Alle-Mitarbeitenden`
3. Anmeldung sperren
4. Alle Sitzungen beenden
5. Aus allen Gruppen entfernen
6. Lizenzen freigeben

## Voraussetzungen

Zusätzlich zu den Voraussetzungen von Projekt 1:

- Eigene App-Registrierung in Entra ID mit den Anwendungsberechtigungen:

| Berechtigung | Zweck |
|---|---|
| `User.ReadWrite.All` | Benutzer anlegen, Lizenz zuweisen, sperren, Sitzungen beenden |
| `GroupMember.ReadWrite.All` | Mitglieder in Gruppen aufnehmen und entfernen |
| `Organization.Read.All` | Lizenzen und freie Plätze lesen |

- PowerShell-Module:

```powershell
Install-Module Microsoft.Graph.Identity.DirectoryManagement, Microsoft.Graph.Users.Actions -Scope CurrentUser
```

- Werte in der `.env`:

```
LIFECYCLE_CLIENT_ID=deine-lifecycle-client-id
LIFECYCLE_CLIENT_SECRET=dein-lifecycle-client-secret
```

- Sicherheitsgruppen `GRP-Marketing`, `GRP-Verkauf`, `GRP-IT` und `GRP-Alle-Mitarbeitenden`

## Verwendung

**Skripte direkt**

```powershell
.\lifecycle\Start-Onboarding.ps1 -InputFile .\lifecycle\beispiele\lea-meier.json -WhatIf
.\lifecycle\Start-Offboarding.ps1 -InputFile .\lifecycle\beispiele\austritt-lea-meier.json
```

**Terminal-Tool mit Claude**

```powershell
python lifecycle\lifecycle_request.py "Neue Mitarbeiterin Sara Keller, startet am 1. März im Verkauf" --dry-run
python lifecycle\lifecycle_request.py "Sara Keller verlässt uns per 31. März"
```

Englische Anfragen funktionieren ebenfalls, zum Beispiel «New employee Emma Brown starts on April 1st in Sales».

**Claude Desktop**

In der Konfiguration von Claude Desktop unter `mcpServers` ergänzen:

```json
"it-automation-lifecycle": {
  "command": "C:\\Pfad\\zu\\it-automation-lab\\venv\\Scripts\\python.exe",
  "args": ["C:\\Pfad\\zu\\it-automation-lab\\lifecycle\\mcp_server.py"]
}
```

Danach zum Beispiel: «Lege Lara Kunz im Marketing an, sie startet am 1. März.»

## Sicherheit

- **Eigene App mit minimalen Rechten:** Die App aus Projekt 1 bleibt bei reinen Leserechten. Statt `Group.ReadWrite.All` verwende ich `GroupMember.ReadWrite.All`.
- **Testmodus:** Mit `-WhatIf` beziehungsweise `--dry-run` werden alle Schritte nur angezeigt. Die MCP-Werkzeuge laufen standardmässig im Testmodus.
- **Bestätigung vor jeder Änderung:** Im Terminal mit j/n, in Claude Desktop im Chat und zusätzlich bei jedem Werkzeugaufruf.
- **Schutz des Admin-Kontos:** Das Offboarding bearbeitet nur Mitglieder von `GRP-Alle-Mitarbeitenden`. Admin-Konto und freigegebene Postfächer sind dadurch geschützt.
- **Startpasswort:** Kryptografisch zufällig, nur einmal angezeigt, nie protokolliert. Über MCP wird es nicht an Claude übermittelt, sondern nur lokal gespeichert.
- **Personaldaten:** Erzeugte Anfragen in `lifecycle/anfragen/` sind von Git ausgeschlossen.
- **Robustheit:** Vorübergehende Fehler von Microsoft Graph (409, 429, 503) werden bis zu dreimal wiederholt. Die Schritte prüfen vorher den aktuellen Stand, damit eine Wiederholung keinen neuen Fehler erzeugt.
- **Protokoll:** Jeder Schritt wird in `logs/` festgehalten, im selben Format wie die Python-Module.

## Tests

| Nr. | Testfall | Ergebnis |
|---|---|---|
| T1 | Vollständige Anfrage in normaler Sprache | Bestanden |
| T2 | Anfrage ohne Abteilung | Bestanden |
| T3 | Unbekannte Abteilung | Bestanden |
| T4 | Benutzer existiert schon | Bestanden |
| T5 | Keine freie Lizenz | Bestanden |
| T6 | Austritt mit Gruppen und Lizenz | Bestanden |
| T7 | Austritt für unbekannten Namen | Bestanden |
| T8 | Dry Run | Bestanden |
| T9 | Bestätigung abgelehnt | Bestanden |
| T10 | Ungültiger API-Schlüssel | Bestanden |
| T11 | Onboarding über Claude Desktop | Bestanden |
| T12 | MCP-Server nicht gestartet | Bestanden |

## Grenzen

- Das Offboarding wird **sofort** ausgeführt. Das Austrittsdatum wird nur dokumentiert.
- Der Benutzer wird beim Offboarding über den Anzeigenamen gesucht. Bei gleichen Namen bricht das Skript ab.
- Postfächer werden beim Offboarding nicht umgewandelt.
- Der Fall «Lizenz vorhanden, aber vollständig vergeben» wurde nur über eine nicht vorhandene Lizenz getestet.

## Erweiterungsideen

- Geplantes Offboarding am Austrittsdatum
- Webformular für HR
- Anfragen aus Microsoft Teams oder Slack
- Gerätezuweisung über Intune


## Autor

Nando Müller