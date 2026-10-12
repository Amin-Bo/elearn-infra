#!/usr/bin/env bash
# Vérifie que l'infra locale est prête : Postgres, realm Keycloak, compte de service backend, Mailpit.
set -euo pipefail

KC=http://localhost:8180
echo "→ Attente du realm Keycloak..."
for i in $(seq 1 60); do
  if curl -sf "$KC/realms/elearn/.well-known/openid-configuration" > /dev/null; then break; fi
  sleep 2
  if [ "$i" = 60 ]; then echo "✗ Keycloak indisponible"; exit 1; fi
done
echo "✓ Realm elearn disponible"

TOKEN=$(curl -sf -X POST "$KC/realms/elearn/protocol/openid-connect/token" \
  -d grant_type=client_credentials -d client_id=elearn-backend -d client_secret=dev-backend-secret \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')
[ -n "$TOKEN" ] || { echo "✗ Pas de jeton pour elearn-backend"; exit 1; }
echo "✓ Compte de service elearn-backend OK"

ROLES=$(curl -sf -H "Authorization: Bearer $TOKEN" "$KC/admin/realms/elearn/roles" \
  | python3 -c 'import sys,json; print(",".join(sorted(r["name"] for r in json.load(sys.stdin))))')
for r in PARENT PLATFORM_ADMIN STUDENT TEACHER; do
  [[ ",$ROLES," == *",$r,"* ]] || { echo "✗ Rôle manquant : $r"; exit 1; }
done
echo "✓ Rôles de realm présents"

docker compose exec -T postgres pg_isready -U elearn -d elearn > /dev/null && echo "✓ PostgreSQL OK"
curl -sf http://localhost:8025/api/v1/messages > /dev/null && echo "✓ Mailpit OK"
echo "→ Attente de LiveKit..."
for i in $(seq 1 30); do
  if curl -sf http://localhost:7880 > /dev/null; then break; fi
  sleep 2
  if [ "$i" = 30 ]; then echo "✗ LiveKit indisponible"; exit 1; fi
done
echo "✓ LiveKit OK"

STORAGE=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9000/)
[ "$STORAGE" = "403" ] || { echo "✗ Garage indisponible (HTTP $STORAGE ; 403 attendu)"; exit 1; }
echo "✓ Garage OK"

BUCKET=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9000/elearn/)
[ "$BUCKET" = "403" ] || { echo "✗ Bucket elearn absent ou public (HTTP $BUCKET)"; exit 1; }
echo "✓ Bucket elearn privé"

CORS=$(curl -s -i -X OPTIONS http://localhost:9000/elearn/probe -H 'Origin: http://localhost:4200' \
  -H 'Access-Control-Request-Method: PUT' | tr -d '\r' | grep -i '^access-control-allow-origin:' || true)
[[ "$CORS" == *"http://localhost:4200"* ]] || { echo "✗ CORS Garage absent pour localhost:4200"; exit 1; }
echo "✓ CORS Garage OK"
echo "Infra prête."
