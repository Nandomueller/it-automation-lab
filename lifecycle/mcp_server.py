"""MCP-Server für Projekt 2: Onboarding und Offboarding im Test-Tenant.

Claude Desktop ruft die Werkzeuge auf, die PowerShell-Skripte führen die Änderungen aus.
Standardmässig läuft jedes Werkzeug im Testmodus. Erst mit testmodus=False wird etwas geändert.
"""
import json
import re
import subprocess
import sys
from datetime import date, datetime, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "common"))

from mcp.server import MCPServer  # noqa: E402

from logger import get_logger  # noqa: E402

ABTEILUNGEN = ["Marketing", "Verkauf", "IT"]
ANFRAGEN = HERE / "anfragen"
ONBOARDING = HERE / "Start-Onboarding.ps1"
OFFBOARDING = HERE / "Start-Offboarding.ps1"

log = get_logger("mcp-lifecycle")
mcp = MCPServer("it-automation-lifecycle")


def _datum_pruefen(wert: str) -> str | None:
    """Gibt eine Fehlermeldung zurück, wenn das Datum ungültig oder unplausibel ist."""
    try:
        tag = datetime.strptime(wert, "%Y-%m-%d").date()
    except ValueError:
        return f"Das Datum «{wert}» hat nicht das Format JJJJ-MM-TT."
    heute = date.today()
    if not heute - timedelta(days=30) <= tag <= heute + timedelta(days=365):
        return f"Das Datum {tag:%d.%m.%Y} ist unplausibel. Erlaubt ist höchstens 30 Tage zurück und ein Jahr voraus."
    return None


def _ausfuehren(skript: Path, eingabe: dict, art: str, name: str, testmodus: bool) -> str:
    """Speichert die Eingabe als JSON, startet das PowerShell-Skript und gibt die Ausgabe zurück."""
    ANFRAGEN.mkdir(exist_ok=True)
    zeit = datetime.now().strftime("%Y%m%d-%H%M%S")
    kurzname = name.lower().replace(" ", "-")
    datei = ANFRAGEN / f"{zeit}-{art}-{kurzname}.json"
    datei.write_text(json.dumps(eingabe, ensure_ascii=False, indent=2), encoding="utf-8")

    # UTF-8 erzwingen, damit Umlaute korrekt bei Python ankommen
    befehl_ps = f"[Console]::OutputEncoding = [Text.Encoding]::UTF8; & '{skript}' -InputFile '{datei}'"
    if testmodus:
        befehl_ps += " -WhatIf"
    befehl = ["pwsh", "-NoProfile", "-NonInteractive", "-Command", befehl_ps]

    log.info("MCP: %s für %s gestartet (Testmodus: %s)", art, name, testmodus)
    # Ausgabe abfangen, sonst würde sie die Kommunikation mit Claude Desktop stören
    ergebnis = subprocess.run(befehl, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=300)
    ausgabe = re.sub(r"\x1b\[[0-9;]*m", "", f"{ergebnis.stdout}\n{ergebnis.stderr}").strip()

    # Startpasswort nie an Claude weitergeben, sondern nur lokal speichern
    treffer = re.search(r"Startpasswort\s*:\s*(\S+)", ausgabe)
    if treffer and treffer.group(1) != "-":
        pw_datei = ANFRAGEN / f"{zeit}-startpasswort-{kurzname}.txt"
        pw_datei.write_text(treffer.group(1), encoding="utf-8")
        ausgabe = ausgabe.replace(treffer.group(1), f"(nicht übermittelt, lokal gespeichert in lifecycle/anfragen/{pw_datei.name})")

    status = "erfolgreich abgeschlossen" if ergebnis.returncode == 0 else f"mit Fehler beendet (Code {ergebnis.returncode})"
    log.info("MCP: %s für %s %s", art, name, status)
    kopf = "TESTMODUS: Es wurde nichts geändert.\n\n" if testmodus else ""
    return f"{kopf}{art.capitalize()} {status}.\n\n{ausgabe}"


@mcp.tool()
def onboard_user(vorname: str, nachname: str, abteilung: str, startdatum: str,
                 funktion: str | None = None, testmodus: bool = True) -> str:
    """Legt einen neuen Mitarbeiter im Test-Tenant an: Benutzer, Gruppen der Abteilung und Lizenz.

    abteilung: Marketing, Verkauf oder IT.
    startdatum: Eintrittsdatum im Format JJJJ-MM-TT.
    testmodus: Standardmässig True, dann wird nur angezeigt, was passieren würde.
    Führe immer zuerst den Testmodus aus und zeige das Ergebnis. Rufe das Werkzeug erst
    mit testmodus=False auf, wenn der Benutzer ausdrücklich bestätigt hat.
    """
    gefunden = next((a for a in ABTEILUNGEN if a.lower() == abteilung.strip().lower()), None)
    if not gefunden:
        return f"Unbekannte Abteilung «{abteilung}». Erlaubt sind: {', '.join(ABTEILUNGEN)}. Es wurde nichts geändert."
    fehler = _datum_pruefen(startdatum)
    if fehler:
        return f"{fehler} Es wurde nichts geändert."

    eingabe = {
        "vorname": vorname.strip(),
        "nachname": nachname.strip(),
        "abteilung": gefunden,
        "startdatum": startdatum,
        "funktion": funktion,
    }
    return _ausfuehren(ONBOARDING, eingabe, "onboarding", f"{vorname.strip()} {nachname.strip()}", testmodus)


@mcp.tool()
def offboard_user(vorname: str, nachname: str, austrittsdatum: str, testmodus: bool = True) -> str:
    """Baut einen austretenden Mitarbeiter im Test-Tenant ab: Anmeldung sperren, Sitzungen beenden,
    aus allen Gruppen entfernen und Lizenzen freigeben.

    Wichtig: Die Schritte werden sofort ausgeführt, nicht erst am Austrittsdatum.
    Das Datum wird nur dokumentiert. Liegt es in der Zukunft, weise den Benutzer
    darauf hin und frage, ob das Offboarding trotzdem jetzt laufen soll.

    austrittsdatum: Austrittsdatum im Format JJJJ-MM-TT.
    testmodus: Standardmässig True, dann wird nur angezeigt, was passieren würde.
    Führe immer zuerst den Testmodus aus und zeige das Ergebnis. Rufe das Werkzeug erst
    mit testmodus=False auf, wenn der Benutzer ausdrücklich bestätigt hat.
    """
    fehler = _datum_pruefen(austrittsdatum)
    if fehler:
        return f"{fehler} Es wurde nichts geändert."

    eingabe = {
        "vorname": vorname.strip(),
        "nachname": nachname.strip(),
        "austrittsdatum": austrittsdatum,
    }
    return _ausfuehren(OFFBOARDING, eingabe, "offboarding", f"{vorname.strip()} {nachname.strip()}", testmodus)


if __name__ == "__main__":
    mcp.run()
