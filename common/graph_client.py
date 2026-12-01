"""Gemeinsames Graph-Modul für alle Projekte (Anmeldung als App)."""
import msal
import requests

from config import get
from logger import get_logger

GRAPH_URL = "https://graph.microsoft.com/v1.0"
SCOPE = ["https://graph.microsoft.com/.default"]

log = get_logger("graph")

_app = None


class GraphError(Exception):
    """Fehler bei der Anmeldung oder bei einer Graph-Anfrage."""


def _get_app() -> msal.ConfidentialClientApplication:
    """Erstellt die App-Anmeldung einmal und verwendet sie danach weiter."""
    global _app
    if _app is None:
        tenant = get("GRAPH_TENANT_ID")
        try:
            _app = msal.ConfidentialClientApplication(
                client_id=get("GRAPH_CLIENT_ID"),
                client_credential=get("GRAPH_CLIENT_SECRET"),
                authority=f"https://login.microsoftonline.com/{tenant}",
            )
        except ValueError as e:
            raise GraphError(
                f"Tenant {tenant} wurde nicht gefunden. GRAPH_TENANT_ID in der .env prüfen."
            ) from e
    return _app


def _token() -> str:
    """Holt ein Zugriffstoken. MSAL nimmt ein gültiges Token aus dem Zwischenspeicher."""
    result = _get_app().acquire_token_for_client(scopes=SCOPE)
    if "access_token" not in result:
        reason = result.get("error_description") or result.get("error")
        raise GraphError(f"Anmeldung bei Microsoft fehlgeschlagen: {reason}")
    return result["access_token"]


def get_all(path: str, params: dict | None = None) -> list[dict]:
    """Liest alle Einträge einer Liste aus Graph, auch wenn sie über mehrere Seiten verteilt sind."""
    headers = {"Authorization": f"Bearer {_token()}"}
    url = f"{GRAPH_URL}{path}"
    items = []
    while url:
        response = requests.get(url, headers=headers, params=params, timeout=30)
        if not response.ok:
            raise GraphError(f"Anfrage {path} fehlgeschlagen: {response.status_code} {response.text[:200]}")
        data = response.json()
        items.extend(data.get("value", []))
        url = data.get("@odata.nextLink")
        params = None  # Die nächste Seite enthält die Parameter bereits in der URL
    log.info("GET %s: %s Einträge", path, len(items))
    return items
