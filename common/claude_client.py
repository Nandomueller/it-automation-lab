"""Gemeinsames Claude-Modul für alle Projekte."""
import json
import logging
import os

from anthropic import Anthropic, APIError
from dotenv import load_dotenv

load_dotenv()

MODEL = "claude-haiku-5-5"
log = logging.getLogger(__name__)


class ClaudeError(Exception):
    """Fehler beim Aufruf von Claude oder bei der Antwort."""


def _client() -> Anthropic:
    key = os.getenv("ANTHROPIC_API_KEY")
    if not key:
        raise ClaudeError("ANTHROPIC_API_KEY fehlt in der .env-Datei.")
    return Anthropic(api_key=key)


def _clean(text: str) -> str:
    """Entfernt einen Markdown-Codeblock, falls Claude das JSON darin verpackt."""
    text = text.strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1].rsplit("```", 1)[0]
    return text.strip()


def ask_json(prompt: str, required: list[str], system: str = "", retries: int = 1) -> dict:
    """Schickt einen Prompt an Claude und erwartet ein JSON-Objekt mit allen Pflichtfeldern."""
    client = _client()
    instruction = (system + "\n\n" if system else "") + \
        "Antworte ausschliesslich mit einem gültigen JSON-Objekt, ohne weiteren Text."

    for attempt in range(1, retries + 2):
        try:
            response = client.messages.create(
                model=MODEL,
                max_tokens=1024,
                system=instruction,
                messages=[{"role": "user", "content": prompt}],
            )
        except APIError as e:
            raise ClaudeError(f"Anfrage an Claude fehlgeschlagen: {e}") from e

        log.info("Tokens: %s Eingabe, %s Ausgabe",
                 response.usage.input_tokens, response.usage.output_tokens)

        try:
            text = "".join(block.text for block in response.content if block.type == "text")
            data = json.loads(_clean(text))
        except json.JSONDecodeError:
            log.warning("Ungültiges JSON erhalten (Versuch %s)", attempt)
            continue

        missing = [field for field in required if field not in data]
        if not missing:
            return data
        log.warning("Pflichtfelder fehlen: %s (Versuch %s)", missing, attempt)

    raise ClaudeError("Claude hat keine gültige Antwort mit allen Pflichtfeldern geliefert.")