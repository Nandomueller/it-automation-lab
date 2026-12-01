"""MCP-Server für das IT-Automation-Lab.

Stellt Claude Desktop Werkzeuge für den Test-Tenant zur Verfügung.
Projekt 2 und 3 ergänzen hier später ihre eigenen Werkzeuge.
"""
from mcp.server import MCPServer

from graph_client import get_all
from logger import get_logger

log = get_logger("mcp")
mcp = MCPServer("it-automation-lab")


@mcp.tool()
def list_lab_users() -> list[dict]:
    """Listet alle Benutzer im Test-Tenant mit Name, Benutzername, Abteilung und Kontostatus auf."""
    log.info("Werkzeug list_lab_users aufgerufen")
    users = get_all(
        "/users",
        {"$select": "displayName,userPrincipalName,department,accountEnabled"},
    )
    return [
        {
            "name": user["displayName"],
            "benutzername": user["userPrincipalName"],
            "abteilung": user.get("department") or "keine",
            "aktiv": user.get("accountEnabled"),
        }
        for user in users
    ]


if __name__ == "__main__":
    mcp.run()
