# elearn-infra

Environnement local de la plateforme eLearn.

## Démarrer
    docker compose up -d
    ./scripts/smoke.sh

Ajouter les services de séance sur une infra déjà lancée : `docker compose up -d livekit garage garage-init` (n'affecte pas les autres services). Clés de dev : `.env.example`.

| Service    | URL                                  | Identifiants              |
|------------|--------------------------------------|---------------------------|
| Keycloak   | http://localhost:8180 (console admin)| admin / admin             |
| Realm      | http://localhost:8180/realms/elearn  | admin / Admin123! (PLATFORM_ADMIN) |
| PostgreSQL | localhost:5433, base `elearn`        | elearn / elearn           |
| Mailpit    | http://localhost:8025                | —                         |
| LiveKit    | ws://localhost:7880 (API http://localhost:7880) | clé `devkey` / secret dans `livekit/livekit.yaml` |
| Garage (interface) | http://localhost:3909 | admin / admin |
| Garage     | http://localhost:9000 (API S3 seulement, pas de console) | clé `GK5cf62b20cb6dff32e5a3f3e6` (secret dans `docker-compose.yml`), bucket `elearn` |

**Stockage (Garage).** Les fichiers de dev stockés dans l'ancien MinIO ne sont pas migrés. Pour passer au nouveau stockage : `docker compose up -d --remove-orphans garage garage-init` (supprime le conteneur `minio` orphelin), puis relancer le backend. Le volume `miniodata` peut ensuite être supprimé : `docker volume rm elearn_miniodata`.

Réinitialiser complètement (realm réimporté) : `docker compose down -v && docker compose up -d`.

## Thème de connexion « elearn »
Les pages Keycloak (connexion, inscription avec choix du rôle, mot de passe oublié, vérification d'e-mail, OTP, erreurs)
sont dans `keycloak/themes/elearn/login/` : gabarits FreeMarker dérivés du thème `base`, `resources/css/elearn.css`
(jetons repris de `elearn-frontend/src/styles.css`), textes FR/AR dans `messages/`. Le dossier est monté dans le
conteneur (`/opt/keycloak/themes`) ; en dev, `start-dev` désactive le cache : recharger la page suffit.

Le realm (`keycloak/realm/elearn-realm.json`) déclare `loginTheme: elearn`, le profil utilisateur (attribut `role` :
TEACHER, STUDENT ou PARENT, demandé à l'inscription, jamais aux comptes créés par l'API admin) et le mapper
`desired_role` du client `elearn-frontend` (claim de l'ID token et du jeton d'accès, simple pré-sélection : le rôle réel
est attribué par le backend à l'onboarding).

**Instance déjà lancée** (le realm n'est importé qu'à la création de la base) — au choix :
1. *Réinitialisation* (efface les comptes de dev ; demander l'accord avant) : `docker compose down -v && docker compose up -d`.
2. *Réglages à la main* :
   - monter le thème : `docker compose up -d keycloak` recrée le conteneur avec le nouveau volume (accord nécessaire :
     Keycloak redémarre) ;
   - console http://localhost:8180/admin → realm **elearn** → *Realm settings* → *Themes* → *Login theme* : `elearn` ;
   - *Realm settings* → *User profile* → *Create attribute* : *Attribute [Name]* `role`, *Display name*
     `${profile.attributes.role}`, *Required field* activé avec *Required for* = *Only users* et *Required when* =
     *Always*, *Who can edit* et *Who can view* : *User* et *Admin*, validateur `options` (`TEACHER`, `STUDENT`,
     `PARENT`), annotations `inputType` = `select-radiobuttons` et `inputOptionLabelsI18nPrefix` = `elearnRole` ;
   - *Clients* → `elearn-frontend` → *Settings* → *Home URL* : `http://localhost:4200/` ;
   - *Clients* → `elearn-frontend` → *Client scopes* → `elearn-frontend-dedicated` → *Configure a new mapper* →
     *User Attribute* : nom `desired_role`, *User Attribute* `role`, *Token Claim Name* `desired_role`, type `String`,
     ID token, access token et userinfo activés.

Les comptes existants n'ont pas d'attribut `role` : ils ne sont pas bloqués (l'action « Verify Profile » est désactivée)
et l'application leur propose l'écran de choix du rôle.

Les specs et plans sont dans `docs/superpowers/`.

## Lancer toute la plateforme
1. `docker compose up -d && ./scripts/smoke.sh` (ce dépôt)
2. `cd ../elearn-backend && ./mvnw spring-boot:run` → http://localhost:8080
3. `cd ../elearn-frontend && npx ng serve` → http://localhost:4200
4. E2E : `cd ../elearn-frontend && npx playwright test`

Compte administrateur plateforme : `admin` / `Admin123!`. E-mails envoyés visibles sur http://localhost:8025.
