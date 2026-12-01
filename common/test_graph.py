"""Test T2: Verbindung zu Graph aus Python."""
from graph_client import get_all

print("Benutzer:")
users = get_all("/users", {"$select": "displayName,userPrincipalName,department"})
for user in users:
    print(f"  {user['displayName']:<16} {user['userPrincipalName']:<42} {user.get('department') or '-'}")

print("\nGruppen:")
groups = get_all("/groups", {"$filter": "startswith(displayName,'GRP-')", "$select": "id,displayName"})
for group in groups:
    members = get_all(f"/groups/{group['id']}/members", {"$select": "displayName"})
    names = ", ".join(m["displayName"] for m in members) or "keine Mitglieder"
    print(f"  {group['displayName']:<26} {names}")
