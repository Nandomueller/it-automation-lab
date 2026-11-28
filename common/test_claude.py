import logging

from claude_client import ask_json

logging.basicConfig(level=logging.INFO)

antwort = ask_json(
    "Welche Stadt ist die Hauptstadt der Schweiz, und wie viele Einwohner hat sie ungefähr?",
    required=["stadt", "einwohner"],
    system="Gib die Felder stadt und einwohner zurück.",
)
print(antwort)