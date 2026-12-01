"""Zentrale Konfiguration aus der .env-Datei."""
import os
from pathlib import Path

from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
load_dotenv(ROOT / ".env", override=True)


def get(name: str, required: bool = True, default: str | None = None) -> str | None:
    """Liest einen Wert aus der .env. Fehlt ein Pflichtwert, kommt eine klare Meldung."""
    value = os.getenv(name, default)
    if required and not value:
        raise RuntimeError(f"{name} fehlt in der .env-Datei. Siehe .env.example.")
    return value