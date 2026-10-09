# elearn-infra

Environnement local de la plateforme eLearn.

## Démarrer
    docker compose up -d
    ./scripts/smoke.sh

Ajouter les services de séance sur une infra déjà lancée : `docker compose up -d livekit minio minio-init` (n'affecte pas les autres services). Clés de dev : `.env.example`.

| Service    | URL                                  | Identifiants              |
|------------|--------------------------------------|---------------------------|
| Keycloak   | http://localhost:8180 (console admin)| admin / admin             |
| Realm      | http://localhost:8180/realms/elearn  | admin / Admin123! (PLATFORM_ADMIN) |
| PostgreSQL | localhost:5433, base `elearn`        | elearn / elearn           |
| Mailpit    | http://localhost:8025                | —                         |
| LiveKit    | ws://localhost:7880 (API http://localhost:7880) | clé `devkey` / secret dans `livekit/livekit.yaml` |
| MinIO      | http://localhost:9000 (API), http://localhost:9001 (console) | elearn / elearn-dev-secret, bucket `elearn` |

Réinitialiser complètement (realm réimporté) : `docker compose down -v && docker compose up -d`.

Les specs et plans sont dans `docs/superpowers/`.

## Lancer toute la plateforme
1. `docker compose up -d && ./scripts/smoke.sh` (ce dépôt)
2. `cd ../elearn-backend && ./mvnw spring-boot:run` → http://localhost:8080
3. `cd ../elearn-frontend && npx ng serve` → http://localhost:4200
4. E2E : `cd ../elearn-frontend && npx playwright test`

Compte administrateur plateforme : `admin` / `Admin123!`. E-mails envoyés visibles sur http://localhost:8025.
