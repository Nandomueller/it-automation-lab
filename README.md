# IT Automation Lab

Ein privates Lernprojekt, in dem ich typische Aufgaben aus dem IT-Support mit Microsoft Graph, der Claude-API und dem Model Context Protocol (MCP) automatisiere. Alles läuft in einem eigenen Test-Tenant mit erfundenen Benutzern.

> Dies ist ein Lern- und Demo-Projekt. Es enthält keine echten Firmen- oder Kundendaten.

## Projekte

| Projekt | Inhalt | Stand |
|---|---|---|
| **1 Grundlagen** | Test-Tenant, Graph-Anbindung für PowerShell und Python, Claude-Modul, erster MCP-Server | Abgeschlossen |
| **2 Employee Lifecycle** | Onboarding und Offboarding von Benutzern in Entra ID, als Terminal-Tool und über Claude Desktop | Abgeschlossen, siehe [lifecycle/README.md](lifecycle/README.md) |
| **3 E-Mail-Assistent** | Support-Mails analysieren und Antwortentwürfe erstellen | Geplant |

Projekt 2 und 3 verwenden die gemeinsamen Bausteine aus Projekt 1 und enthalten nur ihre eigene Logik.

## Architektur

```mermaid
flowchart LR
    CD[Claude Desktop] -->|MCP über stdio| MCP[MCP-Server]
    MCP --> GC[graph_client.py]
    PS[PowerShell-Skripte] -->|Connect-Lab| G[Microsoft Graph]
    GC -->|App-Anmeldung| G
    CC[claude_client.py] --> API[Claude-API]
    G --> T[(Test-Tenant)]
```

## Aufbau des Repositorys

```
it-automation-lab/
├── common/                 Gemeinsame Bausteine für alle Projekte
│   ├── config.py           Liest die Einstellungen aus der .env
│   ├── logger.py           Einheitliches Protokoll unter logs/
│   ├── claude_client.py    Claude-API mit JSON-Prüfung und Token-Protokoll
│   ├── graph_client.py     Microsoft Graph aus Python (App-Anmeldung)
│   ├── Connect-Lab.ps1     Microsoft Graph aus PowerShell (delegiert oder als App)
│   ├── LabHelpers.ps1      Protokoll und Wiederholung für PowerShell
│   ├── mcp_server.py       MCP-Server mit dem Werkzeug list_lab_users
│   ├── test_claude.py      Tests T3 und T4
│   └── test_graph.py       Test T2
├── lifecycle/              Projekt 2: Onboarding und Offboarding
├── mail-assistant/         Projekt 3
├── docs/                   Dokumentation
├── .env.example            Vorlage für die Konfiguration
└── requirements.txt        Python-Pakete
```

## Voraussetzungen

- Windows mit PowerShell 7
- Python 3.13
- Microsoft-365-Testtenant mit Entra ID
- App-Registrierung in Entra ID mit den Anwendungsberechtigungen `User.Read.All` und `GroupMember.Read.All`
- API-Schlüssel aus der Claude Console
- Claude Desktop für den MCP-Server

## Installation

```powershell
git clone https://github.com/Nandomueller/it-automation-lab.git
cd it-automation-lab
python -m venv venv
.\venv\Scripts\Activate.ps1
pip install -r requirements.txt
Install-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups -Scope CurrentUser
```

## Konfiguration

Die Vorlage kopieren und die eigenen Werte eintragen:

```powershell
Copy-Item .env.example .env
```

| Wert | Herkunft |
|---|---|
| `ANTHROPIC_API_KEY` | Claude Console |
| `GRAPH_TENANT_ID` | Entra ID, App-Registrierung, Verzeichnis-ID (Mandant) |
| `GRAPH_CLIENT_ID` | Entra ID, App-Registrierung, Anwendungs-ID (Client) |
| `GRAPH_CLIENT_SECRET` | Entra ID, App-Registrierung, Wert des geheimen Clientschlüssels |

Die `.env` steht in der `.gitignore` und wird nie hochgeladen.

## Verwendung

**Graph aus PowerShell**

```powershell
. .\common\Connect-Lab.ps1
Connect-Lab              # nur Leserechte
Connect-Lab -Write       # zusätzlich Schreibrechte
Disconnect-MgGraph
```

**Graph und Claude aus Python**

```powershell
python common\test_graph.py
python common\test_claude.py
```

**MCP-Server in Claude Desktop**

In Claude Desktop unter Einstellungen, Desktop-App, Erweiterungen, Konfiguration bearbeiten eintragen:

```json
"mcpServers": {
  "it-automation-lab": {
    "command": "C:\\Pfad\\zu\\it-automation-lab\\venv\\Scripts\\python.exe",
    "args": ["C:\\Pfad\\zu\\it-automation-lab\\common\\mcp_server.py"]
  }
}
```

Nach einem Neustart von Claude Desktop beantwortet Claude zum Beispiel die Frage «Welche Benutzer gibt es in meinem Test-Tenant?» mit dem Werkzeug `list_lab_users`.

## Sicherheit

- **Minimale Rechte:** PowerShell verbindet standardmässig nur mit Leserechten. Die App-Registrierung hat nur Leserechte, und statt `Group.Read.All` verwende ich die kleinere Berechtigung `GroupMember.Read.All`.
- **Geheimnisse:** Schlüssel stehen nur in der `.env`. Das Client-Secret ist 90 Tage gültig.
- **Richtiger Tenant:** `Connect-Lab` meldet sich nur im festgelegten Tenant an und bricht bei einem falschen Konto ab.
- **Mensch entscheidet:** Claude Desktop fragt vor jedem Werkzeugaufruf um Erlaubnis.
- **Nur Testdaten:** Alle Benutzer und Mails sind erfunden.

## Tests Projekt 1

| Nr. | Testfall | Ergebnis |
|---|---|---|
| T1 | Verbindung zu Graph aus PowerShell | Bestanden |
| T2 | Verbindung zu Graph aus Python | Bestanden |
| T3 | Claude-Modul mit einer einfachen Frage | Bestanden |
| T4 | Claude-Modul mit ungültigem API-Schlüssel | Bestanden |
| T5 | Claude Desktop ruft das MCP-Werkzeug auf | Bestanden |

## Autor

Nando Müller
