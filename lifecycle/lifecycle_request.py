"""Versteht Lifecycle-Anfragen in normaler Sprache und startet das passende Skript.

Beispiel:
    python lifecycle\\lifecycle_request.py "Neue Mitarbeiterin Sara Keller, startet am 1. März im Verkauf" --dry-run
"""
import argparse
import json
import subprocess
import sys
from datetime import date, datetime, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "common"))

from claude_client import ClaudeError, ask_json  # noqa: E402
from logger import get_logger  # noqa: E402

ABTEILUNGEN = ["Marketing", "Verkauf", "IT"]
ANFRAGEN = HERE / "anfragen"
ONBOARDING = HERE / "Start-Onboarding.ps1"
OFFBOARDING = HERE / "Start-Offboarding.ps1"
PFLICHTFELDER = ["aktion", "vorname", "nachname", "abteilung", "datum", "funktion", "fehlend"]

log = get_logger("lifecycle")

SYSTEM = """Du bist ein Assistent der IT-Abteilung. Du liest Anfragen von HR zu Ein- und Austritten und gibst die Angaben strukturiert zurück.

Heute ist der {heute}. Bekannte Abteilungen: {abteilungen}.

Gib genau diese Felder zurück:
- aktion: "onboarding" bei einem Eintritt, "offboarding" bei einem Austritt, sonst "unbekannt"
- vorname, nachname: wie in der Anfrage genannt, sonst null
- abteilung: bei einer bekannten Abteilung genau die Schreibweise aus der Liste. Nennt die Anfrage eine andere Abteilung, gib sie unverändert zurück. Fehlt sie, null.
- datum: Eintritts- oder Austrittsdatum im Format JJJJ-MM-TT. Ohne Jahresangabe nimm das nächste passende Datum ab heute. Fehlt es, null.
- funktion: die Funktion oder Stelle, falls genannt, sonst null
- fehlend: Liste der Felder, die für die Aktion fehlen. Beim Onboarding sind vorname, nachname, abteilung und datum nötig, beim Offboarding vorname, nachname und datum.

Erfinde keine Angaben. Was nicht in der Anfrage steht, ist null."""


def verstehen(anfrage: str) -> dict:
    """Lässt Claude die Anfrage in strukturierte Daten übersetzen."""
    system = SYSTEM.format(heute=date.today().isoformat(), abteilungen=", ".join(ABTEILUNGEN))
    return ask_json(anfrage, required=PFLICHTFELDER, system=system)


def pruefen(daten: dict) -> list[str]:
    """Prüft die Antwort von Claude fachlich und gibt eine Liste mit Problemen zurück."""
    probleme = []
    if daten["aktion"] not in ("onboarding", "offboarding"):
        probleme.append("Ich konnte nicht erkennen, ob es um einen Eintritt oder einen Austritt geht.")
        return probleme

    if daten["fehlend"]:
        probleme.append(f"Es fehlen Angaben: {', '.join(daten['fehlend'])}.")

    if daten["aktion"] == "onboarding" and daten["abteilung"]:
        bekannt = {a.lower(): a for a in ABTEILUNGEN}
        if daten["abteilung"].lower() not in bekannt:
            probleme.append(f"Die Abteilung «{daten['abteilung']}» ist unbekannt. Erlaubt sind: {', '.join(ABTEILUNGEN)}.")
        else:
            daten["abteilung"] = bekannt[daten["abteilung"].lower()]

    if daten["datum"]:
        try:
            tag = datetime.strptime(daten["datum"], "%Y-%m-%d").date()
            heute = date.today()
            if not heute - timedelta(days=30) <= tag <= heute + timedelta(days=365):
                probleme.append(f"Das Datum {tag:%d.%m.%Y} ist unplausibel. Erlaubt ist höchstens 30 Tage zurück und ein Jahr voraus.")
        except ValueError:
            probleme.append(f"Das Datum «{daten['datum']}» konnte nicht gelesen werden.")

    return probleme


def anzeigen(daten: dict) -> None:
    """Zeigt die verstandene Anfrage zur Kontrolle an."""
    tag = datetime.strptime(daten["datum"], "%Y-%m-%d").date()
    print()
    print("Verstandene Anfrage")
    print(f"  Aktion:     {'Eintritt' if daten['aktion'] == 'onboarding' else 'Austritt'}")
    print(f"  Name:       {daten['vorname']} {daten['nachname']}")
    if daten["aktion"] == "onboarding":
        print(f"  Abteilung:  {daten['abteilung']}")
        print(f"  Funktion:   {daten['funktion'] or '-'}")
    print(f"  Datum:      {tag:%d.%m.%Y}")
    print()


def skript_starten(daten: dict, dry_run: bool) -> int:
    """Speichert die Eingabe als JSON-Datei und startet das passende PowerShell-Skript."""
    ANFRAGEN.mkdir(exist_ok=True)
    zeit = datetime.now().strftime("%Y%m%d-%H%M%S")
    aktion = daten["aktion"]
    datei = ANFRAGEN / f"{zeit}-{aktion}-{daten['vorname']}-{daten['nachname']}.json".lower()

    if aktion == "onboarding":
        skript = ONBOARDING
        eingabe = {
            "vorname": daten["vorname"],
            "nachname": daten["nachname"],
            "abteilung": daten["abteilung"],
            "startdatum": daten["datum"],
            "funktion": daten["funktion"],
        }
    else:
        skript = OFFBOARDING
        eingabe = {
            "vorname": daten["vorname"],
            "nachname": daten["nachname"],
            "austrittsdatum": daten["datum"],
        }
    datei.write_text(json.dumps(eingabe, ensure_ascii=False, indent=2), encoding="utf-8")

    befehl = ["pwsh", "-NoProfile", "-File", str(skript), "-InputFile", str(datei)]
    if dry_run:
        befehl.append("-WhatIf")
    log.info("Starte %s für %s %s (Testmodus: %s)", aktion, daten["vorname"], daten["nachname"], dry_run)
    ergebnis = subprocess.run(befehl)
    if ergebnis.returncode == 0:
        log.info("%s abgeschlossen", aktion)
    else:
        log.error("%s mit Fehlercode %s beendet", aktion, ergebnis.returncode)
    return ergebnis.returncode


def main() -> int:
    parser = argparse.ArgumentParser(description="Lifecycle-Anfrage in normaler Sprache ausführen.")
    parser.add_argument("anfrage", help="Die Anfrage, zum Beispiel «Neuer Mitarbeiter Max Muster, startet am 1. Februar im Marketing»")
    parser.add_argument("--dry-run", action="store_true", help="Nur anzeigen, im Tenant nichts ändern")
    args = parser.parse_args()

    try:
        daten = verstehen(args.anfrage)
    except ClaudeError as e:
        print(f"Fehler: {e}")
        return 1

    probleme = pruefen(daten)
    if probleme:
        print("Die Anfrage kann so nicht ausgeführt werden:")
        for problem in probleme:
            print(f"  - {problem}")
        print("Bitte die Anfrage mit den fehlenden oder korrigierten Angaben nochmals stellen.")
        log.warning("Anfrage abgelehnt: %s", " ".join(probleme))
        return 2

    anzeigen(daten)

    if not args.dry_run:
        if daten["aktion"] == "onboarding":
            frage = f"Benutzer {daten['vorname']} {daten['nachname']} im {daten['abteilung']} anlegen? (j/n) "
        else:
            frage = f"Benutzer {daten['vorname']} {daten['nachname']} sperren und alle Zugriffe entfernen? (j/n) "
        antwort = input(frage)
        if antwort.strip().lower() != "j":
            print("Abgebrochen, es wurde nichts geändert.")
            log.info("%s für %s %s abgebrochen", daten["aktion"], daten["vorname"], daten["nachname"])
            return 0

    return skript_starten(daten, args.dry_run)


if __name__ == "__main__":
    sys.exit(main())
