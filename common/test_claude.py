"""Test T3 und T4: Claude-Modul mit einer einfachen Frage."""
from claude_client import ClaudeError, ask_json

try:
    antwort = ask_json(
        "Welche Stadt ist die Hauptstadt der Schweiz, und wie viele Einwohner hat sie ungefähr?",
        required=["stadt", "einwohner"],
        system="Gib die Felder stadt und einwohner zurück.",
    )
    print(antwort)
except ClaudeError as e:
    print(f"Fehler: {e}")