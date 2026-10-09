# Sous-projet 4 — Séances live et agenda : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Livrer les séances en direct de la plateforme : planification ponctuelle ou récurrente, agenda par rôle (prof, élève, parent, primaire), salle LiveKit avec salle d'attente, chat, main levée, réactions et actions du prof, présence automatique corrigeable, résumé avec support PDF (MinIO), et rappels Web Push.

**Architecture:** Nouveau module Spring Modulith `live` (`tn.elearn.live`, sous-paquets `internal` et `web`) qui s'appuie sur les API publiques de `groups` (nouvelle `GroupDirectory`), `identity`, `billing`, et sur deux nouvelles briques réutilisables : le module `files` (port `FileStorage`, MinIO, table `stored_file`) et le paquet `notifications.push` (port `PushSender`, VAPID, table `push_subscription`). Tout le temps réel passe par LiveKit : le backend crée les jetons et appelle l'API serveur LiveKit derrière le port `LiveKitGateway` ; les webhooks LiveKit signés alimentent la présence. Côté Angular, les écrans de séance sont chargés à la demande et partagent un service `LiveRoomService` (signals) construit sur `livekit-client`.

**Tech Stack:** Java 21, Spring Boot 3.5.6, Spring Modulith 1.4.3, PostgreSQL 16, Flyway (V10 à V13), springdoc 2.8.13 (OpenAPI 3.0), Testcontainers 1.21.3 (`postgresql`, `minio`), `io.livekit:livekit-server` 0.16.0, `com.interaso:webpush` 1.3.0, `io.minio:minio` 9.0.3, Kotlin stdlib 2.3.0 (imposée par les deux SDK), OkHttp 5.3.2 ; Angular 21 zoneless + signals, Vitest, Transloco FR/AR, Tailwind 4, `@angular/service-worker` (`SwPush`), `livekit-client` 2.22.3, Playwright ; images Docker `livekit/livekit-server:v1.13.8`, `minio/minio:latest`, `minio/mc:latest`.

**Spec:** `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-seances-live-design.md` (autorité). Textes et mise en page : `/Users/amine/Desktop/elearn/elearn-infra/docs/design/maquettes/seance-inventaire.md`. Règles frontend : §0 et §1.4 de `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-refonte-ux-design.md`.

## Global Constraints

- **Git : AUCUNE commande git.** Ni `git init`, ni `git add`, ni commit. Chaque tâche se termine par un « Point de contrôle » qui liste les fichiers créés ou modifiés.
- **Docker :** seule commande autorisée : `docker compose up -d <nouveaux services>` dans `/Users/amine/Desktop/elearn/elearn-infra`. Jamais `stop`, `kill`, `rm`, `restart`, `down` ni `prune`. Les services existants (`postgres`, `keycloak`, `mailpit`) ne sont ni modifiés ni redémarrés : le `docker-compose.yml` ne reçoit que des **ajouts**.
- **npm :** toujours `npx -y npm@11.21.0 …` (install, run). Les binaires du projet se lancent avec `npx ng …` et `npx playwright …` comme dans le socle.
- **Ports :** PostgreSQL 5433, Keycloak 8180, backend 8080, frontend 4200, LiveKit 7880 (+ 7881/tcp, 7882/udp), MinIO 9000 (API) / 9001 (console), Mailpit 1025/8025.
- **Versions figées :** `io.livekit:livekit-server` **0.16.0**, `com.interaso:webpush` **1.3.0**, `io.minio:minio` **9.0.3**, `org.testcontainers:minio` (version du BOM Boot, 1.21.3), `kotlin.version` **2.3.0**, `okhttp-bom` **5.3.2**, `livekit-client` **2.22.3** (`--save-exact`), image `livekit/livekit-server:v1.13.8`. MinIO n'est plus publié sur Docker Hub : on utilise les images `minio/minio:latest` (étiquette `RELEASE.2025-09-07T16-13-09Z`) et `minio/mc:latest` **déjà présentes localement** (vérifié par la tâche 1).
- Dépôts : `/Users/amine/Desktop/elearn/elearn-infra`, `/Users/amine/Desktop/elearn/elearn-backend`, `/Users/amine/Desktop/elearn/elearn-frontend`.
- **Modulith :** package racine `tn.elearn` ; un module = un package de premier niveau ; sous-packages `internal` et `web` privés au module. Nouveaux modules `live` et `files`. Le paquet `tn.elearn.notifications.push` est exposé comme interface nommée `push`. `ModularityTests` doit rester vert à chaque tâche backend.
- Pas de clé étrangère SQL entre tables de modules différents (`live_session.group_id`, `live_session.material_file_id` n'ont pas de FK).
- **Fuseau :** stockage `timestamptz` (UTC) ; saisie, affichage et règles « jour / heure » en `Africa/Tunis` (côté backend : `clock.getZone()` du bean `Clock` ; côté frontend : `Intl` avec `timeZone: 'Africa/Tunis'`).
- **Erreurs :** `ProblemDetail` avec `code` = nom de `tn.elearn.shared.ErrorCode`. Nouveaux codes : `SESSION_NOT_OPEN_YET`, `SESSION_ENDED`, `SESSION_CANCELLED`, `SESSION_NOT_LIVE`, `NOT_GROUP_MEMBER`, `IN_PERSON_SESSION`, `RECURRENCE_TOO_LONG`, `FILE_TOO_LARGE`, `FILE_TYPE_NOT_ALLOWED`, `FILE_NOT_READY`, `ABSENCE_NOTICE_CLOSED`, traduits en FR et AR (`errors.<CODE>`).
- **Contrat OpenAPI :** toutes les propriétés `required` ; un champ pouvant valoir `null` porte `@Schema(nullable = true)`. Après chaque changement d'API : `./mvnw -q test -Dtest=OpenApiExportTest` (backend) puis `npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types` (frontend).
- **Droits (spec §4) :** prof du groupe = tout ; membre actif = agenda, détail, jeton ; parent lié = agenda et détail des séances de ses enfants + absence prévenue ; admin = lecture seule ; toute autre personne = **404 `NOT_FOUND`**. Une personne qui voit la séance mais n'a pas le droit d'agir reçoit **403 `FORBIDDEN`**.
- **Règles de durée :** 15 à 240 min ; FREE : salle fermée à 40 min (`elearn.plans.free.max-live-minutes`) avec avertissement 5 min avant ; récurrence ≤ 1 an et ≤ 200 occurrences ; fichier PDF ≤ 20 Mo.
- **Frontend (§0 refonte) :** conserver tous les `data-testid` et clés i18n existants ; aucun texte en dur (tout dans `public/i18n/fr.json` ET `ar.json`, sous `live.*`) ; utilitaires logiques uniquement (`ps/pe/ms/me/start/end`), icônes directionnelles `rtl:-scale-x-100` ; heures, dates, codes et nombres dans `<bdi dir="ltr">` ; chiffres occidentaux (`ar-TN-u-nu-latn`) ; cibles ≥ 44 px ; `role="status"` sur toasts et bandeaux ; une seule action noire par écran ; composants `shared/ui` (`appBtn`, `app-form-field`, `app-segmented`, `app-radio-card`, `app-badge`, `app-avatar`, `app-top-bar`, `app-empty-state`, `app-state-screen`, `app-skeleton`, `SheetService`, `ToastService`, `[appPop]`).
- Les écrans de séance sont chargés à la demande ; le budget initial (`angular.json`, 600 kB en avertissement) ne doit pas augmenter (`livekit-client` n'est importé que depuis `src/app/features/live/`).
- Les données d'exemple de la maquette (Sami, Yasmine, « 7 élèves », « 1 h 28 », « 14 messages »…) ne sont **jamais** affichées : uniquement des données réelles.
- Tests backend : Docker doit tourner (Testcontainers). Les doubles `FakeLiveKitGateway`, `FakeFileStorage`, `RecordingPushSender` et l'horloge `MutableClock` remplacent les implémentations réelles dans le profil `test`.

## Review Focus

1. **Webhook LiveKit rejoué ou désordonné** (même `participant_joined` reçu deux fois, `participant_left` sans `joined`, `room_finished` après la fin manuelle) : un seul span ouvert par élève, aucune seconde fin, aucun 500. → test `webhooksAreIdempotent` et `roomFinishedAfterManualEndIsIgnored` dans la tâche 10.
2. **Édition « cette séance et les suivantes » d'une série dont une date a été annulée pour les vacances** : la date annulée ne réapparaît pas, les séances `LIVE`/`ENDED` ne bougent pas. → test `followingEditKeepsCancelledHolidayAndPastSessions` dans la tâche 3.
3. **Élève sorti du groupe (ou parent délié) entre la planification et la séance** : plus de jeton, la séance disparaît de son agenda, le détail répond 404 (rien n'est révélé). → test `formerMemberLosesAccess` dans la tâche 4 et `formerMemberCannotGetToken` dans la tâche 9.
4. **Deux fins concurrentes** (le prof clique « Terminer » pendant que le planificateur ferme la séance FREE, puis `room_finished` arrive) : une seule transition `ENDED`, une seule présence calculée, la seconde demande reçoit l'état courant. → test `endIsIdempotentAcrossTeacherSchedulerAndWebhook` dans la tâche 11 et `attendanceComputedOnceOnDoubleEnd` dans la tâche 16.
5. **Fuseau horaire autour de minuit** (séance à 23:30 heure de Tunis, soit 22:30 UTC) : elle apparaît dans l'agenda du bon jour tunisien, côté API comme côté écran. → test `agendaUsesTunisDayBoundaries` dans la tâche 4 et `places a 23:30 Tunis session on its Tunis day` dans la tâche 5.

---

## Structure des fichiers

```
elearn-infra/
  docker-compose.yml                    + services livekit, minio, minio-init ; + volume miniodata
  livekit/livekit.yaml                  clés de dev, ports RTC, webhook vers le backend
  .env.example                          clés de dev LiveKit, MinIO, VAPID
  scripts/smoke.sh                      + contrôles LiveKit, MinIO (bucket, CORS)
  README.md                             + tableau des nouveaux services

elearn-backend/
  pom.xml                               + livekit-server, webpush, minio, testcontainers-minio, kotlin 2.3.0, okhttp-bom 5.3.2
  src/main/resources/application.yml    + elearn.livekit, elearn.storage, elearn.push.vapid, elearn.live.scheduler
  src/main/resources/db/migration/
    V10__live_sessions.sql              live_series, live_session
    V11__live_attendance.sql            absence_notice, attendance, attendance_span, live_webhook_event
    V12__files.sql                      stored_file
    V13__push_subscriptions.sql         push_subscription
  src/main/java/tn/elearn/
    shared/ErrorCode.java               + 11 codes ; SecurityConfig.java : webhook public, jeton bearer ignoré
    identity/ParentLinks.java           + activeParentsOf(studentId)
    identity/internal/ParentChildLinkRepository.java  + findByStudentIdAndStatus
    groups/GroupDirectory.java, GroupSummary.java     API publique : groupe, membres actifs, groupes d'un élève
    files/                              FileStatus, FileStorage, ObjectStat, FileAccessRule, StoredFileInfo, FileService
      internal/                         StorageProperties, StoredFileEntity, StoredFileRepository, MinioFileStorage
      web/                              FilesController, CreateUploadRequest, UploadTicket, StoredFileView, DownloadLink
    notifications/push/                 package-info (@NamedInterface "push"), PushSender, PushEndpoint, PushResult,
                                        PushKind, PushMessage, PushNotifier
    notifications/internal/             PushProperties, PushSubscriptionEntity, PushSubscriptionRepository,
                                        VapidPushSender, PushTexts
    notifications/web/                  PushController, VapidKeyView, PushSubscriptionRequest
    live/                               SessionMode, SessionStatus, AttendanceStatus, ViewerRole, ParticipantRole, UpdateScope
      internal/                         entités + dépôts ; Weekdays, OccurrenceGenerator, SchoolYear, SessionWindows,
                                        LiveLimits, AttendanceRules (règles pures) ; SessionAccess, SessionViews,
                                        PlanningService, AgendaService, AbsenceNoticeService ; LiveKitProperties,
                                        LiveKitGateway, LiveKitTokens, LiveKitWebhooks, TokenRequest, RoomParticipant,
                                        LiveKitWebhookEvent, LiveKitSdkGateway ; RoomControlService, SessionLifecycle,
                                        WebhookEventLog, WebhookService, LiveScheduler, LiveSchedulingConfig ;
                                        AttendanceService, SummaryService, LiveFileAccess, AfterCommit, LiveNotifications
      web/                              AgendaController, PlanningController, RoomController, LiveKitWebhookController,
                                        AttendanceController, SummaryController, AbsenceNoticeController + DTO
  src/test/java/tn/elearn/
    MutableClock.java, TestSupportConfig.java (+ doubles), LiveDependenciesSmokeTest.java
    groups/GroupDirectoryTest.java ; identity/ParentLinksTest.java
    live/TestLive.java, PlanningTest, AgendaTest, AbsenceNoticeTest, TokenTest, RoomControlTest, WebhookTest,
         SchedulerTest, AttendanceTest, SummaryTest, LiveNotificationsTest
    live/internal/FakeLiveKitGateway, OccurrenceGeneratorTest, SessionWindowsTest, LiveLimitsTest,
                  AttendanceRulesTest, LiveKitTokensTest
    files/FakeFileStorage, FilesTest ; files/internal/MinioFileStorageIT
    notifications/push/RecordingPushSender, TestPush, PushSubscriptionTest, PushNotifierTest

elearn-frontend/
  package.json                          + livekit-client 2.22.3
  public/i18n/fr.json, ar.json          + live.*, errors.<11 nouveaux codes>
  src/app/core/api/api.types.ts         + types des séances, fichiers, push
  src/app/core/push/push.service.ts, push-toggle.component.ts   abonnement Web Push (SwPush), « Activer les rappels »
  src/app/core/layout/shell-layout.ts   + données de route `immersive`
  src/app/app.ts, app.html, app.routes.ts   lien Agenda, routes de séance, mode immersif
  src/app/shared/ui/icon.component.ts   + icônes vidéo, micro, réseau…
  src/app/features/student/student-bottom-nav.component.ts  + onglet Agenda
  src/app/features/live/
    live.api.ts, files.api.ts, live-time.ts, session-labels.ts
    agenda.page.ts, week-strip.component.ts, week-grid.component.ts, session-row.component.ts
    plan.page.ts, scope-sheet.component.ts
    session-detail.page.ts, absence-sheet.component.ts, next-session.component.ts
    live-room.service.ts, media-check.ts, live-tile.component.ts
    lobby.page.ts, teacher-lobby.component.ts, prejoin.component.ts
    room.page.ts, waiting.component.ts, chat-sheet.component.ts, people-panel.component.ts
    attendance.page.ts, summary.page.ts, ended.page.ts
  e2e/live.spec.ts, e2e/live-helpers.ts, e2e/screenshots.spec.ts (+ écrans de séance)
```

---

# Livraison L1 — Infra, planification, agenda, détail, absence prévenue

## Task 1: Infra — LiveKit et MinIO (`elearn-infra`)

**Files:**
- Modify: `/Users/amine/Desktop/elearn/elearn-infra/docker-compose.yml` (ajouts uniquement)
- Create: `/Users/amine/Desktop/elearn/elearn-infra/livekit/livekit.yaml`
- Create: `/Users/amine/Desktop/elearn/elearn-infra/.env.example`
- Modify: `/Users/amine/Desktop/elearn/elearn-infra/scripts/smoke.sh`
- Modify: `/Users/amine/Desktop/elearn/elearn-infra/README.md`

**Interfaces:**
- Consumes: rien.
- Produces: LiveKit sur `ws://localhost:7880` (API `http://localhost:7880`), clé `devkey` / secret `elearn-dev-livekit-secret-0123456789abcdef`, webhook vers `http://host.docker.internal:8080/api/live/webhooks/livekit` ; MinIO API `http://localhost:9000`, console `http://localhost:9001`, identifiants `elearn` / `elearn-dev-secret`, bucket `elearn` privé, CORS autorisant `http://localhost:4200` ; clés VAPID de dev (publique `BNps-IE8KIKsBY_qNYrX7ICgXEzVvKtHHtxhR5Wr_P51tz52PDM6atbt9beCunB-ouOFZC-ygEaT6BYAqyXvTuM`, privée `J8Qh5cY7wMgyAqZNsmBMP4fleHRxp4PIaOu4fG9yoDQ`).

- [ ] **Step 1: Vérifier que les images MinIO sont présentes localement**

Run: `docker image inspect minio/minio:latest minio/mc:latest --format '{{.RepoTags}} {{index .Config.Labels "release"}}'`
Expected: deux lignes, la première contient `RELEASE.2025-09-07T16-13-09Z`. Si une image manque, s'arrêter et le signaler (Docker Hub ne publie plus MinIO : ne pas inventer d'autre étiquette).

- [ ] **Step 2: Étendre le test de fumée (il échouera tant que les services n'existent pas)**

Ajouter à la fin de `scripts/smoke.sh`, **avant** la ligne `echo "Infra prête."` :
```bash
echo "→ Attente de LiveKit..."
for i in $(seq 1 30); do
  if curl -sf http://localhost:7880 > /dev/null; then break; fi
  sleep 2
  if [ "$i" = 30 ]; then echo "✗ LiveKit indisponible"; exit 1; fi
done
echo "✓ LiveKit OK"

curl -sf http://localhost:9000/minio/health/live > /dev/null || { echo "✗ MinIO indisponible"; exit 1; }
echo "✓ MinIO OK"

BUCKET=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9000/elearn/)
[ "$BUCKET" = "403" ] || { echo "✗ Bucket elearn absent ou public (HTTP $BUCKET)"; exit 1; }
echo "✓ Bucket elearn privé"

CORS=$(curl -s -o /dev/null -D - -X OPTIONS -H 'Origin: http://localhost:4200' \
  -H 'Access-Control-Request-Method: PUT' http://localhost:9000/elearn/probe | tr -d '\r' | grep -i '^access-control-allow-origin:' || true)
[[ "$CORS" == *"http://localhost:4200"* || "$CORS" == *"*"* ]] || { echo "✗ CORS MinIO absent pour localhost:4200"; exit 1; }
echo "✓ CORS MinIO OK"
```

- [ ] **Step 3: Lancer le test de fumée pour constater l'échec**

Run: `cd /Users/amine/Desktop/elearn/elearn-infra && ./scripts/smoke.sh`
Expected: les contrôles existants passent, puis `✗ LiveKit indisponible` (sortie 1, après environ 60 s).

- [ ] **Step 4: Écrire la configuration LiveKit**

`livekit/livekit.yaml` :
```yaml
# LiveKit de développement (ne pas utiliser en production).
port: 7880
bind_addresses:
  - "0.0.0.0"
rtc:
  tcp_port: 7881
  udp_port: 7882
  use_external_ip: false
  # le navigateur tourne sur la machine hôte : candidats ICE en 127.0.0.1
  node_ip: 127.0.0.1
keys:
  devkey: elearn-dev-livekit-secret-0123456789abcdef
webhook:
  api_key: devkey
  urls:
    - http://host.docker.internal:8080/api/live/webhooks/livekit
room:
  empty_timeout: 300
  departure_timeout: 20
logging:
  level: info
```

- [ ] **Step 5: Ajouter les services au `docker-compose.yml`**

Insérer ces trois services **après** le service `mailpit` (sans toucher aux services existants) :
```yaml
  livekit:
    image: livekit/livekit-server:v1.13.8
    command: ["--config", "/etc/livekit.yaml"]
    ports:
      - "7880:7880"
      - "7881:7881"
      - "7882:7882/udp"
    volumes:
      - ./livekit/livekit.yaml:/etc/livekit.yaml:ro
    extra_hosts:
      - "host.docker.internal:host-gateway"

  minio:
    image: minio/minio:latest
    command: ["server", "/data", "--console-address", ":9001"]
    environment:
      MINIO_ROOT_USER: elearn
      MINIO_ROOT_PASSWORD: elearn-dev-secret
      MINIO_API_CORS_ALLOW_ORIGIN: http://localhost:4200
    ports:
      - "9000:9000"
      - "9001:9001"
    volumes:
      - miniodata:/data
    healthcheck:
      test: ["CMD", "mc", "ready", "local"]
      interval: 5s
      timeout: 3s
      retries: 20

  minio-init:
    image: minio/mc:latest
    depends_on:
      minio:
        condition: service_healthy
    entrypoint: ["/bin/sh", "-c"]
    command:
      - mc alias set local http://minio:9000 elearn elearn-dev-secret && mc mb --ignore-existing local/elearn && mc anonymous set none local/elearn
    restart: "no"
```
Et compléter la section racine `volumes:` (ajout d'une ligne) :
```yaml
volumes:
  pgdata:
  miniodata:
```

- [ ] **Step 6: Écrire `.env.example`**

```dotenv
# Clés de DÉVELOPPEMENT uniquement (valeurs par défaut du backend, voir application.yml).
LIVEKIT_URL=ws://localhost:7880
LIVEKIT_API_KEY=devkey
LIVEKIT_API_SECRET=elearn-dev-livekit-secret-0123456789abcdef

STORAGE_ENDPOINT=http://localhost:9000
STORAGE_BUCKET=elearn
STORAGE_ACCESS_KEY=elearn
STORAGE_SECRET_KEY=elearn-dev-secret

# Paire VAPID (P-256), clé publique non compressée et clé privée brute, en base64url.
VAPID_PUBLIC_KEY=BNps-IE8KIKsBY_qNYrX7ICgXEzVvKtHHtxhR5Wr_P51tz52PDM6atbt9beCunB-ouOFZC-ygEaT6BYAqyXvTuM
VAPID_PRIVATE_KEY=J8Qh5cY7wMgyAqZNsmBMP4fleHRxp4PIaOu4fG9yoDQ
VAPID_SUBJECT=mailto:dev@elearn.local
```

- [ ] **Step 7: Démarrer uniquement les nouveaux services**

Run: `cd /Users/amine/Desktop/elearn/elearn-infra && docker compose up -d livekit minio minio-init`
Expected: `livekit`, `minio` démarrés, `minio-init` terminé avec le code 0 ; `postgres`, `keycloak`, `mailpit` restent `Running` sans recréation (vérifier avec `docker compose ps` : leur colonne `CREATED` n'a pas changé).

- [ ] **Step 8: Relancer le test de fumée**

Run: `cd /Users/amine/Desktop/elearn/elearn-infra && ./scripts/smoke.sh`
Expected: tous les `✓`, dont `✓ LiveKit OK`, `✓ MinIO OK`, `✓ Bucket elearn privé`, `✓ CORS MinIO OK`, puis `Infra prête.`

- [ ] **Step 9: Documenter dans le README**

Ajouter au tableau des services de `README.md` :
```markdown
| LiveKit    | ws://localhost:7880 (API http://localhost:7880) | clé `devkey` / secret dans `livekit/livekit.yaml` |
| MinIO      | http://localhost:9000 (API), http://localhost:9001 (console) | elearn / elearn-dev-secret, bucket `elearn` |
```
et sous « Démarrer » : « Ajouter les services de séance sur une infra déjà lancée : `docker compose up -d livekit minio minio-init` (n'affecte pas les autres services). Clés de dev : `.env.example`. »

- [ ] **Step 10: Point de contrôle (pas de commit)**

Fichiers : `docker-compose.yml` (modifié), `livekit/livekit.yaml` (créé), `.env.example` (créé), `scripts/smoke.sh` (modifié), `README.md` (modifié).

---

## Task 2: Backend — dépendances, configuration, codes d'erreur, API publiques `groups` et `identity`

**Files:**
- Modify: `elearn-backend/pom.xml`
- Modify: `elearn-backend/src/main/resources/application.yml`
- Modify: `elearn-backend/src/test/resources/application-test.yml`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/ErrorCode.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/ParentLinks.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/internal/ParentChildLinkRepository.java`
- Create: `elearn-backend/src/main/java/tn/elearn/groups/GroupDirectory.java`, `GroupSummary.java`
- Create: `elearn-backend/src/test/java/tn/elearn/MutableClock.java`
- Modify: `elearn-backend/src/test/java/tn/elearn/TestSupportConfig.java`
- Test: `elearn-backend/src/test/java/tn/elearn/LiveDependenciesSmokeTest.java`, `groups/GroupDirectoryTest.java`, `identity/ParentLinksTest.java`

**Interfaces:**
- Consumes: `MembershipRepository.findByGroupIdAndStatusInOrderByJoinedAt`, `MembershipRepository.findByStudentIdAndStatusIn`, `GroupRepository`, `ParentChildLinkRepository`.
- Produces:
  - `tn.elearn.groups.GroupDirectory` : `Optional<GroupSummary> find(UUID groupId)`, `Map<UUID, GroupSummary> findAll(Collection<UUID> ids)`, `List<String> activeMemberIds(UUID groupId)`, `List<UUID> activeGroupIdsOf(String studentId)`.
  - `tn.elearn.groups.GroupSummary(UUID id, String name, String teacherId, @Nullable String subject, @Nullable String color, boolean archived)`.
  - `tn.elearn.identity.ParentLinks.activeParentsOf(String studentId) : List<String>`.
  - `ErrorCode` : `RECURRENCE_TOO_LONG` (400), `NOT_GROUP_MEMBER` (403), `SESSION_NOT_OPEN_YET` (409), `SESSION_NOT_LIVE` (409), `IN_PERSON_SESSION` (409), `FILE_NOT_READY` (409), `ABSENCE_NOTICE_CLOSED` (409), `SESSION_ENDED` (410), `SESSION_CANCELLED` (410), `FILE_TOO_LARGE` (413), `FILE_TYPE_NOT_ALLOWED` (415).
  - Test : `tn.elearn.MutableClock` (bean `@Primary` de type `Clock`, zone `Africa/Tunis`) : `set(Instant)`, `advance(Duration)`, `reset()`.
  - Propriétés : `elearn.livekit.url|api-key|api-secret`, `elearn.storage.endpoint|bucket|access-key|secret-key`, `elearn.push.vapid.public-key|private-key|subject`, `elearn.live.scheduler.enabled|delay-ms`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/LiveDependenciesSmokeTest.java` (vérifie que les trois SDK se chargent avec les versions de Kotlin, OkHttp et Jackson imposées par Spring Boot) :
```java
package tn.elearn;

import com.interaso.webpush.VapidKeys;
import io.livekit.server.AccessToken;
import io.livekit.server.RoomJoin;
import io.livekit.server.RoomName;
import io.minio.GetPresignedObjectUrlArgs;
import io.minio.Http;
import io.minio.MinioClient;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

class LiveDependenciesSmokeTest {

    static final String VAPID_PUBLIC = "BNps-IE8KIKsBY_qNYrX7ICgXEzVvKtHHtxhR5Wr_P51tz52PDM6atbt9beCunB-ouOFZC-ygEaT6BYAqyXvTuM";
    static final String VAPID_PRIVATE = "J8Qh5cY7wMgyAqZNsmBMP4fleHRxp4PIaOu4fG9yoDQ";

    @Test
    void livekitSignsAJwt() {
        AccessToken token = new AccessToken("devkey", "elearn-dev-livekit-secret-0123456789abcdef");
        token.setIdentity("user-1");
        token.addGrants(new RoomJoin(true), new RoomName("s-test"));
        assertThat(token.toJwt().split("\\.")).hasSize(3);
    }

    @Test
    void vapidKeysLoadFromBase64Url() {
        VapidKeys keys = VapidKeys.fromUncompressedBytes(VAPID_PUBLIC, VAPID_PRIVATE);
        assertThat(keys.getApplicationServerKey()).hasSize(65);
    }

    @Test
    void minioPresignsWithoutNetwork() throws Exception {
        MinioClient client = MinioClient.builder().endpoint("http://localhost:9000").region("us-east-1")
                .credentials("elearn", "elearn-dev-secret").build();
        String url = client.getPresignedObjectUrl(GetPresignedObjectUrlArgs.builder().method(Http.Method.PUT)
                .bucket("elearn").object("files/x").expiry(10, TimeUnit.MINUTES).build());
        assertThat(url).startsWith("http://localhost:9000/elearn/files/x?");
    }
}
```

`src/test/java/tn/elearn/groups/GroupDirectoryTest.java` :
```java
package tn.elearn.groups;

import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import tn.elearn.IntegrationTest;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

class GroupDirectoryTest extends IntegrationTest {

    @Autowired
    GroupDirectory directory;

    @Test
    void exposesGroupSummaryActiveMembersAndStudentGroups() throws Exception {
        String teacher = TestUsers.teacher(mvc);
        UUID group = UUID.fromString(TestGroups.create(mvc, json, teacher,
                "{\"name\":\"Maths 9e\",\"type\":\"GROUP\",\"subject\":\"Maths\",\"color\":\"#19779E\",\"requireApproval\":true}"));
        String code = TestGroups.shortCode(mvc, json, teacher, group.toString());
        String active = TestUsers.student(mvc);
        String pending = TestUsers.student(mvc);
        TestGroups.join(mvc, active, code, null);
        mvc.perform(post("/api/groups/" + group + "/members/" + active + "/approve").with(TestJwt.user(teacher, "T")));
        TestGroups.join(mvc, pending, code, null);

        GroupSummary summary = directory.find(group).orElseThrow();
        assertThat(summary.name()).isEqualTo("Maths 9e");
        assertThat(summary.teacherId()).isEqualTo(teacher);
        assertThat(summary.color()).isEqualTo("#19779E");
        assertThat(summary.archived()).isFalse();
        assertThat(directory.activeMemberIds(group)).containsExactly(active);
        assertThat(directory.activeGroupIdsOf(active)).containsExactly(group);
        assertThat(directory.activeGroupIdsOf(pending)).isEmpty();
        assertThat(directory.findAll(List.of(group))).containsOnlyKeys(group);
        assertThat(directory.find(UUID.randomUUID())).isEmpty();
    }
}
```

`src/test/java/tn/elearn/identity/ParentLinksTest.java` :
```java
package tn.elearn.identity;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import tn.elearn.IntegrationTest;
import tn.elearn.TestUsers;

import static org.assertj.core.api.Assertions.assertThat;

class ParentLinksTest extends IntegrationTest {

    @Autowired
    ParentLinks parentLinks;

    @Test
    void listsActiveParentsOfAStudent() throws Exception {
        String student = TestUsers.student(mvc);
        String mother = TestUsers.parent(mvc);
        String father = TestUsers.parent(mvc);
        parentLinks.link(mother, student, ConsentChannel.CODE);
        parentLinks.link(father, student, ConsentChannel.CODE);

        assertThat(parentLinks.activeParentsOf(student)).containsExactlyInAnyOrder(mother, father);
        assertThat(parentLinks.activeParentsOf(TestUsers.student(mvc))).isEmpty();
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest='LiveDependenciesSmokeTest,GroupDirectoryTest,ParentLinksTest'`
Expected: échec de compilation (`package io.livekit.server does not exist`, `cannot find symbol GroupDirectory`, `activeParentsOf`).

- [ ] **Step 3: Ajouter les dépendances**

Dans `pom.xml`, section `<properties>`, ajouter :
```xml
    <!-- livekit-server et webpush sont compilés avec Kotlin 2.3 : Boot 3.5 imposerait 1.9.25 -->
    <kotlin.version>2.3.0</kotlin.version>
    <livekit-server.version>0.16.0</livekit-server.version>
    <webpush.version>1.3.0</webpush.version>
    <minio.version>9.0.3</minio.version>
```
Dans `<dependencyManagement><dependencies>`, après le BOM Modulith :
```xml
      <!-- livekit-server et minio exigent OkHttp 5 ; retrofit tirerait OkHttp 4 -->
      <dependency>
        <groupId>com.squareup.okhttp3</groupId>
        <artifactId>okhttp-bom</artifactId>
        <version>5.3.2</version>
        <type>pom</type>
        <scope>import</scope>
      </dependency>
```
Dans `<dependencies>`, après `keycloak-admin-client` :
```xml
    <dependency><groupId>io.livekit</groupId><artifactId>livekit-server</artifactId><version>${livekit-server.version}</version></dependency>
    <dependency><groupId>com.interaso</groupId><artifactId>webpush</artifactId><version>${webpush.version}</version></dependency>
    <dependency><groupId>io.minio</groupId><artifactId>minio</artifactId><version>${minio.version}</version></dependency>
```
et dans les dépendances de test, après `testcontainers postgresql` :
```xml
    <dependency><groupId>org.testcontainers</groupId><artifactId>minio</artifactId><scope>test</scope></dependency>
```

- [ ] **Step 4: Ajouter la configuration**

Dans `src/main/resources/application.yml`, sous la clé `elearn:` existante (au même niveau que `keycloak:` et `plans:`) :
```yaml
  livekit:
    url: ${LIVEKIT_URL:ws://localhost:7880}
    api-key: ${LIVEKIT_API_KEY:devkey}
    api-secret: ${LIVEKIT_API_SECRET:elearn-dev-livekit-secret-0123456789abcdef}
  storage:
    endpoint: ${STORAGE_ENDPOINT:http://localhost:9000}
    bucket: ${STORAGE_BUCKET:elearn}
    access-key: ${STORAGE_ACCESS_KEY:elearn}
    secret-key: ${STORAGE_SECRET_KEY:elearn-dev-secret}
  push:
    vapid:
      public-key: ${VAPID_PUBLIC_KEY:BNps-IE8KIKsBY_qNYrX7ICgXEzVvKtHHtxhR5Wr_P51tz52PDM6atbt9beCunB-ouOFZC-ygEaT6BYAqyXvTuM}
      private-key: ${VAPID_PRIVATE_KEY:J8Qh5cY7wMgyAqZNsmBMP4fleHRxp4PIaOu4fG9yoDQ}
      subject: ${VAPID_SUBJECT:mailto:dev@elearn.local}
  live:
    scheduler:
      enabled: true
      delay-ms: 60000
```
Dans `src/test/resources/application-test.yml`, ajouter :
```yaml
elearn:
  live:
    scheduler:
      # les tests appellent LiveScheduler.tick() eux-mêmes, avec MutableClock
      enabled: false
```

- [ ] **Step 5: Ajouter les codes d'erreur**

Dans `ErrorCode.java`, remplacer la ligne `    INTERNAL_ERROR(HttpStatus.INTERNAL_SERVER_ERROR);` par :
```java
    RECURRENCE_TOO_LONG(HttpStatus.BAD_REQUEST),
    NOT_GROUP_MEMBER(HttpStatus.FORBIDDEN),
    SESSION_NOT_OPEN_YET(HttpStatus.CONFLICT),
    SESSION_NOT_LIVE(HttpStatus.CONFLICT),
    IN_PERSON_SESSION(HttpStatus.CONFLICT),
    FILE_NOT_READY(HttpStatus.CONFLICT),
    ABSENCE_NOTICE_CLOSED(HttpStatus.CONFLICT),
    SESSION_ENDED(HttpStatus.GONE),
    SESSION_CANCELLED(HttpStatus.GONE),
    FILE_TOO_LARGE(HttpStatus.PAYLOAD_TOO_LARGE),
    FILE_TYPE_NOT_ALLOWED(HttpStatus.UNSUPPORTED_MEDIA_TYPE),
    INTERNAL_ERROR(HttpStatus.INTERNAL_SERVER_ERROR);
```

- [ ] **Step 6: Exposer les parents d'un élève (`identity`)**

Dans `ParentChildLinkRepository.java`, ajouter :
```java
    List<ParentChildLink> findByStudentIdAndStatus(String studentId, LinkStatus status);
```
Dans `ParentLinks.java`, ajouter après `activeChildrenOf` :
```java
    public List<String> activeParentsOf(String studentId) {
        return links.findByStudentIdAndStatus(studentId, LinkStatus.ACTIVE).stream()
                .map(ParentChildLink::getParentId).toList();
    }
```

- [ ] **Step 7: Créer l'API publique `GroupDirectory` (`groups`)**

`src/main/java/tn/elearn/groups/GroupSummary.java` :
```java
package tn.elearn.groups;

import java.util.UUID;
import org.springframework.lang.Nullable;

/** Vue minimale d'un groupe pour les autres modules (live, cours, activités). */
public record GroupSummary(UUID id, String name, String teacherId, @Nullable String subject, @Nullable String color, boolean archived) {}
```
`src/main/java/tn/elearn/groups/GroupDirectory.java` :
```java
package tn.elearn.groups;

import java.util.Collection;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.internal.GroupEntity;
import tn.elearn.groups.internal.GroupRepository;
import tn.elearn.groups.internal.MembershipEntity;
import tn.elearn.groups.internal.MembershipRepository;

/** Lecture des groupes et de leurs membres actifs, pour les autres modules. */
@Service
@Transactional(readOnly = true)
public class GroupDirectory {

    private static final List<MembershipStatus> ACTIVE = List.of(MembershipStatus.ACTIVE);

    private final GroupRepository groups;
    private final MembershipRepository memberships;

    GroupDirectory(GroupRepository groups, MembershipRepository memberships) {
        this.groups = groups;
        this.memberships = memberships;
    }

    public Optional<GroupSummary> find(UUID groupId) {
        return groups.findById(groupId).map(GroupDirectory::summary);
    }

    public Map<UUID, GroupSummary> findAll(Collection<UUID> ids) {
        return groups.findAllById(ids).stream().collect(Collectors.toMap(GroupEntity::getId, GroupDirectory::summary));
    }

    /** Élèves membres actifs, dans l'ordre d'arrivée. */
    public List<String> activeMemberIds(UUID groupId) {
        return memberships.findByGroupIdAndStatusInOrderByJoinedAt(groupId, ACTIVE).stream()
                .map(MembershipEntity::getStudentId).toList();
    }

    public List<UUID> activeGroupIdsOf(String studentId) {
        return memberships.findByStudentIdAndStatusIn(studentId, ACTIVE).stream()
                .map(MembershipEntity::getGroupId).toList();
    }

    private static GroupSummary summary(GroupEntity g) {
        return new GroupSummary(g.getId(), g.getName(), g.getTeacherId(), g.getSubject(), g.getColor(), g.isArchived());
    }
}
```

- [ ] **Step 8: Horloge de test pilotable**

`src/test/java/tn/elearn/MutableClock.java` :
```java
package tn.elearn;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;

/** Horloge de test : temps réel par défaut, figée par set()/advance(), remise à zéro par reset() (à appeler en @AfterEach). */
public class MutableClock extends Clock {

    private static final ZoneId ZONE = ZoneId.of("Africa/Tunis");
    private volatile Instant fixed;

    public void set(Instant instant) {
        fixed = instant;
    }

    public void advance(Duration duration) {
        fixed = instant().plus(duration);
    }

    public void reset() {
        fixed = null;
    }

    @Override
    public ZoneId getZone() {
        return ZONE;
    }

    @Override
    public Clock withZone(ZoneId zone) {
        return this;
    }

    @Override
    public Instant instant() {
        Instant f = fixed;
        return f != null ? f : Instant.now();
    }
}
```
Dans `TestSupportConfig.java`, ajouter le bean :
```java
    @Bean
    @Primary
    MutableClock mutableClock() {
        return new MutableClock();
    }
```

- [ ] **Step 9: Lancer les tests**

Run: `./mvnw -q test -Dtest='LiveDependenciesSmokeTest,GroupDirectoryTest,ParentLinksTest,ModularityTests,ProblemDetailsTest'`
Expected: PASS. Si `LiveDependenciesSmokeTest.minioPresignsWithoutNetwork` échoue avec `NoSuchMethodError`/`NoClassDefFoundError` dans `com.fasterxml.jackson`, ajouter `<jackson-bom.version>2.21.2</jackson-bom.version>` dans `<properties>` et relancer toute la suite (`./mvnw -q test`) pour vérifier qu'aucun test existant ne régresse.

- [ ] **Step 10: Lancer toute la suite backend**

Run: `./mvnw -q test`
Expected: PASS (la `MutableClock` non figée se comporte comme l'horloge système).

- [ ] **Step 11: Point de contrôle (pas de commit)**

Fichiers : `pom.xml`, `application.yml`, `application-test.yml`, `shared/ErrorCode.java`, `identity/ParentLinks.java`, `identity/internal/ParentChildLinkRepository.java` (modifiés) ; `groups/GroupDirectory.java`, `groups/GroupSummary.java`, `test/.../MutableClock.java`, `LiveDependenciesSmokeTest.java`, `groups/GroupDirectoryTest.java`, `identity/ParentLinksTest.java` (créés) ; `TestSupportConfig.java` (modifié).

---
## Task 3: Backend — module `live`, migrations V10, planification ponctuelle et récurrente

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V10__live_sessions.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/live/{SessionMode,SessionStatus,AttendanceStatus,ViewerRole,ParticipantRole,UpdateScope}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{SessionFields,LiveSeriesEntity,LiveSeriesRepository,LiveSessionEntity,LiveSessionRepository,Weekdays,OccurrenceGenerator,SchoolYear,SessionAccess,SessionViews,PlanningService}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/{PlanningController,CreateSessionRequest,UpdateSessionRequest,SessionCard}.java`
- Test: `elearn-backend/src/test/java/tn/elearn/live/internal/OccurrenceGeneratorTest.java`, `src/test/java/tn/elearn/live/{TestLive,PlanningTest}.java`

**Interfaces:**
- Consumes: `GroupDirectory.find`, `GroupDirectory.findAll`, `AccessPolicy.isActiveMember`, `ParentLinks.activeChildrenOf`, `UserDirectory.displayNames`, `CurrentUserProvider.get()`, `CurrentUser.requireRole/hasRole`, `MutableClock` (tests), `TestUsers`, `TestGroups`, `TestJwt`.
- Produces:
  - Enums `tn.elearn.live.SessionMode {ONLINE, IN_PERSON}`, `SessionStatus {SCHEDULED, LIVE, ENDED, CANCELLED}`, `AttendanceStatus {PRESENT, LATE, ABSENT, EXCUSED}`, `ViewerRole {TEACHER, STUDENT, PARENT, ADMIN}`, `ParticipantRole {TEACHER, STUDENT}`, `UpdateScope {ONE, FOLLOWING}`.
  - `internal.SessionFields(String title, SessionMode mode, @Nullable String location, int durationMin, boolean remindersEnabled)`.
  - `internal.LiveSessionEntity` : getters + `endsAt()`, `apply(SessionFields)`, `reschedule(Instant)`, `cancel()`, `start(Instant)`, `closeInPerson(Instant)`, `validateAttendance(Instant)`, `setSummary(String, UUID)`, `markSummarySent(Instant)`.
  - `internal.LiveSessionRepository` : `findBySeriesIdOrderByStartsAt`, `findByTeacherIdAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt`, `findByGroupIdInAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt`, `findFirstByGroupIdAndStatusAndStartsAtAfterOrderByStartsAt` (enrichi par les tâches 10, 11, 16, 19).
  - `internal.OccurrenceGenerator.generate(Set<DayOfWeek>, LocalTime, LocalDate from, LocalDate to, ZoneId) : List<Instant>` (`RECURRENCE_TOO_LONG`, `VALIDATION_FAILED`) ; `MAX_OCCURRENCES = 200`.
  - `internal.SchoolYear.defaultEnd(LocalDate) : LocalDate` (30 juin de l'année scolaire).
  - `internal.Weekdays.encode(Collection<DayOfWeek>) : String` (`"TUE,THU"`), `decode(String) : List<DayOfWeek>`.
  - `internal.SessionAccess` : `LiveSessionEntity require(UUID)` (404), `Optional<ViewerRole> roleOf(CurrentUser, LiveSessionEntity)`, `ViewerRole viewerRole(CurrentUser, LiveSessionEntity)` (404), `LiveSessionEntity requireTeacher(CurrentUser, UUID)` (404 / 403), `List<String> childrenInGroup(String parentId, UUID groupId)`.
  - `internal.SessionViews` : `SessionCard card(LiveSessionEntity, GroupSummary, String teacherName, ViewerRole, AttendanceStatus)`, `List<SessionCard> cards(List<LiveSessionEntity>, Function<LiveSessionEntity, ViewerRole>, Function<LiveSessionEntity, AttendanceStatus>)`.
  - `internal.PlanningService` : `create(CurrentUser, CreateSessionRequest)`, `update(CurrentUser, UUID, UpdateScope, UpdateSessionRequest)`, `cancel(CurrentUser, UUID, UpdateScope)` → `List<SessionCard>`.
  - Endpoints : `POST /api/live/sessions` (`createSession`, 201), `PATCH /api/live/sessions/{sessionId}?scope=ONE|FOLLOWING` (`updateSession`), `POST /api/live/sessions/{sessionId}/cancel?scope=` (`cancelSession`).
  - `web.SessionCard(UUID id, @Nullable UUID seriesId, UUID groupId, String groupName, @Nullable String groupColor, String title, SessionMode mode, @Nullable String location, Instant startsAt, Instant endsAt, int durationMin, SessionStatus status, String teacherName, ViewerRole viewerRole, @Nullable AttendanceStatus attendance)`.
  - Test : `TestLive.groupWithStudent(MockMvc, ObjectMapper) : Fixture(teacher, groupId, student)`, `TestLive.oneOffBody(String groupId, Instant startsAt)`, `TestLive.weeklyBody(String groupId, String weekdaysJson, String startTime, String startsOn, String endsOn)`, `TestLive.create(MockMvc, ObjectMapper, String teacher, String body) : JsonNode`, `TestLive.createOneOff(MockMvc, ObjectMapper, String teacher, String groupId, Instant startsAt) : String`.

- [ ] **Step 1: Écrire les tests unitaires de la récurrence (ils échouent)**

`src/test/java/tn/elearn/live/internal/OccurrenceGeneratorTest.java` :
```java
package tn.elearn.live.internal;

import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZoneId;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class OccurrenceGeneratorTest {

    static final ZoneId TUNIS = ZoneId.of("Africa/Tunis");

    @Test
    void generatesEachChosenWeekdayWithinInclusiveBounds() {
        List<Instant> out = OccurrenceGenerator.generate(Set.of(DayOfWeek.TUESDAY, DayOfWeek.THURSDAY), LocalTime.of(18, 0),
                LocalDate.of(2026, 10, 6), LocalDate.of(2026, 10, 15), TUNIS);
        assertThat(out).containsExactly(
                Instant.parse("2026-10-06T17:00:00Z"), Instant.parse("2026-10-08T17:00:00Z"),
                Instant.parse("2026-10-13T17:00:00Z"), Instant.parse("2026-10-15T17:00:00Z"));
    }

    @Test
    void keepsLocalTimeAcrossDaylightSavingChange() {
        ZoneId paris = ZoneId.of("Europe/Paris");
        List<Instant> out = OccurrenceGenerator.generate(Set.of(DayOfWeek.SATURDAY), LocalTime.of(10, 0),
                LocalDate.of(2026, 10, 24), LocalDate.of(2026, 10, 31), paris);
        assertThat(out).containsExactly(Instant.parse("2026-10-24T08:00:00Z"), Instant.parse("2026-10-31T09:00:00Z"));
    }

    @Test
    void rejectsMoreThan200Occurrences() {
        assertThatThrownBy(() -> OccurrenceGenerator.generate(Set.of(DayOfWeek.values()), LocalTime.NOON,
                LocalDate.of(2026, 9, 1), LocalDate.of(2027, 6, 30), TUNIS))
                .isInstanceOf(BusinessException.class)
                .extracting(e -> ((BusinessException) e).code()).isEqualTo(ErrorCode.RECURRENCE_TOO_LONG);
    }

    @Test
    void rejectsMoreThanOneYear() {
        assertThatThrownBy(() -> OccurrenceGenerator.generate(Set.of(DayOfWeek.MONDAY), LocalTime.NOON,
                LocalDate.of(2026, 9, 1), LocalDate.of(2027, 9, 2), TUNIS))
                .extracting(e -> ((BusinessException) e).code()).isEqualTo(ErrorCode.RECURRENCE_TOO_LONG);
    }

    @Test
    void rejectsEmptyWeekdaysAndReversedBounds() {
        assertThatThrownBy(() -> OccurrenceGenerator.generate(Set.of(), LocalTime.NOON, LocalDate.of(2026, 9, 1), LocalDate.of(2026, 9, 30), TUNIS))
                .extracting(e -> ((BusinessException) e).code()).isEqualTo(ErrorCode.VALIDATION_FAILED);
        assertThatThrownBy(() -> OccurrenceGenerator.generate(Set.of(DayOfWeek.MONDAY), LocalTime.NOON, LocalDate.of(2026, 9, 30), LocalDate.of(2026, 9, 1), TUNIS))
                .extracting(e -> ((BusinessException) e).code()).isEqualTo(ErrorCode.VALIDATION_FAILED);
    }

    @Test
    void schoolYearEndsOnJune30() {
        assertThat(SchoolYear.defaultEnd(LocalDate.of(2026, 10, 5))).isEqualTo(LocalDate.of(2027, 6, 30));
        assertThat(SchoolYear.defaultEnd(LocalDate.of(2027, 3, 1))).isEqualTo(LocalDate.of(2027, 6, 30));
        assertThat(SchoolYear.defaultEnd(LocalDate.of(2027, 7, 2))).isEqualTo(LocalDate.of(2028, 6, 30));
    }

    @Test
    void weekdaysRoundTrip() {
        assertThat(Weekdays.encode(List.of(DayOfWeek.THURSDAY, DayOfWeek.TUESDAY, DayOfWeek.TUESDAY))).isEqualTo("TUE,THU");
        assertThat(Weekdays.decode("TUE,THU")).containsExactly(DayOfWeek.TUESDAY, DayOfWeek.THURSDAY);
        assertThat(Weekdays.decode("")).isEmpty();
    }
}
```

- [ ] **Step 2: Écrire les tests d'intégration de la planification (ils échouent)**

`src/test/java/tn/elearn/live/TestLive.java` :
```java
package tn.elearn.live;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Instant;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.groups.TestGroups;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

public final class TestLive {

    /** Lundi 5 octobre 2026, 08:00 à Tunis. */
    public static final Instant MONDAY_8H = Instant.parse("2026-10-05T07:00:00Z");

    public record Fixture(String teacher, String groupId, String student) {}

    private TestLive() {}

    /** Un prof, un groupe sans validation manuelle et un élève membre actif. */
    public static Fixture groupWithStudent(MockMvc mvc, ObjectMapper json) throws Exception {
        String teacher = TestUsers.teacher(mvc);
        String group = TestGroups.create(mvc, json, teacher);
        String student = TestUsers.student(mvc);
        TestGroups.join(mvc, student, TestGroups.shortCode(mvc, json, teacher, group), null).andExpect(status().isOk());
        return new Fixture(teacher, group, student);
    }

    public static String oneOffBody(String groupId, Instant startsAt) {
        return "{\"groupId\":\"" + groupId + "\",\"title\":\"Maths\",\"mode\":\"ONLINE\",\"location\":null,"
                + "\"durationMin\":90,\"remindersEnabled\":true,\"startsAt\":\"" + startsAt + "\","
                + "\"weekdays\":null,\"startTime\":null,\"startsOn\":null,\"endsOn\":null}";
    }

    public static String weeklyBody(String groupId, String weekdaysJson, String startTime, String startsOn, String endsOn) {
        return "{\"groupId\":\"" + groupId + "\",\"title\":\"Maths\",\"mode\":\"ONLINE\",\"location\":null,"
                + "\"durationMin\":90,\"remindersEnabled\":true,\"startsAt\":null,"
                + "\"weekdays\":" + weekdaysJson + ",\"startTime\":\"" + startTime + "\",\"startsOn\":\"" + startsOn + "\","
                + "\"endsOn\":" + (endsOn == null ? "null" : "\"" + endsOn + "\"") + "}";
    }

    public static JsonNode create(MockMvc mvc, ObjectMapper json, String teacher, String body) throws Exception {
        String response = mvc.perform(post("/api/live/sessions").with(TestJwt.user(teacher, "Teacher"))
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString();
        return json.readTree(response);
    }

    public static String createOneOff(MockMvc mvc, ObjectMapper json, String teacher, String groupId, Instant startsAt) throws Exception {
        return create(mvc, json, teacher, oneOffBody(groupId, startsAt)).get(0).get("id").asText();
    }
}
```

`src/test/java/tn/elearn/live/PlanningTest.java` :
```java
package tn.elearn.live;

import com.fasterxml.jackson.databind.JsonNode;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.live.internal.LiveSessionEntity;
import tn.elearn.live.internal.LiveSessionRepository;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class PlanningTest extends IntegrationTest {

    static final ZoneId TUNIS = ZoneId.of("Africa/Tunis");

    @Autowired MutableClock clock;
    @Autowired LiveSessionRepository sessions;

    @BeforeEach
    void freeze() {
        clock.set(TestLive.MONDAY_8H);
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void teacherCreatesOneOffSession() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(), TestLive.oneOffBody(f.groupId(), Instant.parse("2026-10-06T17:00:00Z")));
        assertThat(created).hasSize(1);
        assertThat(created.get(0).get("status").asText()).isEqualTo("SCHEDULED");
        assertThat(created.get(0).get("viewerRole").asText()).isEqualTo("TEACHER");
        assertThat(created.get(0).get("endsAt").asText()).isEqualTo("2026-10-06T18:30:00Z");
        assertThat(created.get(0).get("seriesId").isNull()).isTrue();
        assertThat(created.get(0).get("groupName").asText()).isEqualTo("Maths 2e");
    }

    @Test
    void teacherCreatesWeeklySeriesInTunisTime() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(),
                TestLive.weeklyBody(f.groupId(), "[\"TUESDAY\",\"THURSDAY\"]", "18:00", "2026-10-05", "2026-10-18"));
        assertThat(created).hasSize(4);
        assertThat(created.get(0).get("startsAt").asText()).isEqualTo("2026-10-06T17:00:00Z");
        assertThat(created.get(3).get("startsAt").asText()).isEqualTo("2026-10-15T17:00:00Z");
        assertThat(created.get(0).get("seriesId").asText()).isEqualTo(created.get(3).get("seriesId").asText());
    }

    @Test
    void recurrenceDefaultsToJune30() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(),
                TestLive.weeklyBody(f.groupId(), "[\"WEDNESDAY\"]", "18:00", "2026-10-05", null));
        assertThat(created).hasSize(39);
        Instant last = Instant.parse(created.get(38).get("startsAt").asText());
        assertThat(LocalDate.ofInstant(last, TUNIS)).isEqualTo(LocalDate.of(2027, 6, 30));
    }

    @Test
    void rejectsTooLongRecurrence() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        mvc.perform(post("/api/live/sessions").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                        .content(TestLive.weeklyBody(f.groupId(),
                                "[\"MONDAY\",\"TUESDAY\",\"WEDNESDAY\",\"THURSDAY\",\"FRIDAY\",\"SATURDAY\"]", "18:00", "2026-10-05", "2027-06-30")))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("RECURRENCE_TOO_LONG"));
    }

    @Test
    void rejectsInvalidInput() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String tooShort = TestLive.oneOffBody(f.groupId(), Instant.parse("2026-10-06T17:00:00Z")).replace("\"durationMin\":90", "\"durationMin\":10");
        String noAddress = TestLive.oneOffBody(f.groupId(), Instant.parse("2026-10-06T17:00:00Z")).replace("\"ONLINE\"", "\"IN_PERSON\"");
        String past = TestLive.oneOffBody(f.groupId(), Instant.parse("2026-10-04T17:00:00Z"));
        for (String body : List.of(tooShort, noAddress, past)) {
            mvc.perform(post("/api/live/sessions").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isBadRequest())
                    .andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
        }
    }

    @Test
    void onlyTheGroupOwnerCanPlan() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String body = TestLive.oneOffBody(f.groupId(), Instant.parse("2026-10-06T17:00:00Z"));
        for (String intruder : List.of(TestUsers.teacher(mvc), f.student())) {
            mvc.perform(post("/api/live/sessions").with(TestJwt.user(intruder, "X")).contentType(MediaType.APPLICATION_JSON).content(body))
                    .andExpect(status().isForbidden());
        }
    }

    @Test
    void scopeOneChangesOnlyTheTarget() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(),
                TestLive.weeklyBody(f.groupId(), "[\"TUESDAY\",\"THURSDAY\"]", "18:00", "2026-10-05", "2026-10-18"));
        String second = created.get(1).get("id").asText();
        mvc.perform(patch("/api/live/sessions/" + second).param("scope", "ONE").with(TestJwt.user(f.teacher(), "T"))
                        .contentType(MediaType.APPLICATION_JSON).content(updateBody("Révision", "\"2026-10-08T16:00:00Z\"", "null", "null", "null")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].title").value("Révision"))
                .andExpect(jsonPath("$[0].startsAt").value("2026-10-08T16:00:00Z"));
        List<LiveSessionEntity> all = sessions.findBySeriesIdOrderByStartsAt(UUID.fromString(created.get(0).get("seriesId").asText()));
        assertThat(all).extracting(LiveSessionEntity::getTitle).containsExactly("Maths", "Révision", "Maths", "Maths");
    }

    @Test
    void followingEditKeepsCancelledHolidayAndPastSessions() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(),
                TestLive.weeklyBody(f.groupId(), "[\"TUESDAY\",\"THURSDAY\"]", "18:00", "2026-10-05", "2026-10-30"));
        assertThat(created).hasSize(8); // 6, 8, 13, 15, 20, 22, 27, 29
        UUID series = UUID.fromString(created.get(0).get("seriesId").asText());
        // 15 octobre : vacances, annulée
        mvc.perform(post("/api/live/sessions/" + created.get(3).get("id").asText() + "/cancel").param("scope", "ONE")
                .with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        // 6 octobre : déjà en direct
        LiveSessionEntity first = sessions.findById(UUID.fromString(created.get(0).get("id").asText())).orElseThrow();
        first.start(Instant.parse("2026-10-06T17:00:00Z"));
        sessions.saveAndFlush(first);

        mvc.perform(patch("/api/live/sessions/" + created.get(2).get("id").asText()).param("scope", "FOLLOWING")
                        .with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                        .content(updateBody("Maths", "null", "null", "\"19:00\"", "null")))
                .andExpect(status().isOk());

        List<LiveSessionEntity> all = sessions.findBySeriesIdOrderByStartsAt(series);
        assertThat(all).extracting(s -> s.getStartsAt().toString() + " " + s.getStatus()).containsExactly(
                "2026-10-06T17:00:00Z LIVE",
                "2026-10-08T17:00:00Z SCHEDULED",
                "2026-10-13T18:00:00Z SCHEDULED",
                "2026-10-15T17:00:00Z CANCELLED",
                "2026-10-20T18:00:00Z SCHEDULED",
                "2026-10-22T18:00:00Z SCHEDULED",
                "2026-10-27T18:00:00Z SCHEDULED",
                "2026-10-29T18:00:00Z SCHEDULED");
    }

    @Test
    void cancelFollowingCancelsOnlyLaterScheduledOccurrences() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        JsonNode created = TestLive.create(mvc, json, f.teacher(),
                TestLive.weeklyBody(f.groupId(), "[\"TUESDAY\",\"THURSDAY\"]", "18:00", "2026-10-05", "2026-10-18"));
        mvc.perform(post("/api/live/sessions/" + created.get(2).get("id").asText() + "/cancel").param("scope", "FOLLOWING")
                        .with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.length()").value(2))
                .andExpect(jsonPath("$[0].status").value("CANCELLED"));
        List<LiveSessionEntity> all = sessions.findBySeriesIdOrderByStartsAt(UUID.fromString(created.get(0).get("seriesId").asText()));
        assertThat(all).extracting(s -> s.getStatus().name()).containsExactly("SCHEDULED", "SCHEDULED", "CANCELLED", "CANCELLED");
        mvc.perform(post("/api/live/sessions/" + created.get(2).get("id").asText() + "/cancel").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isGone())
                .andExpect(jsonPath("$.code").value("SESSION_CANCELLED"));
    }

    static String updateBody(String title, String startsAt, String weekdays, String startTime, String endsOn) {
        return "{\"title\":\"" + title + "\",\"mode\":\"ONLINE\",\"location\":null,\"durationMin\":90,\"remindersEnabled\":true,"
                + "\"startsAt\":" + startsAt + ",\"weekdays\":" + weekdays + ",\"startTime\":" + startTime + ",\"endsOn\":" + endsOn + "}";
    }
}
```
- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='OccurrenceGeneratorTest,PlanningTest'`
Expected: échec de compilation (`package tn.elearn.live.internal does not exist`).

- [ ] **Step 4: Écrire la migration V10**

`src/main/resources/db/migration/V10__live_sessions.sql` :
```sql
create table live_series (
    id                uuid         primary key,
    group_id          uuid         not null,
    teacher_id        varchar(64)  not null,
    title             varchar(120) not null,
    mode              varchar(16)  not null,
    location          varchar(200),
    weekdays          varchar(40)  not null,
    start_time        time         not null,
    duration_min      int          not null,
    starts_on         date         not null,
    ends_on           date         not null,
    reminders_enabled boolean      not null,
    created_at        timestamptz  not null default now()
);

create table live_session (
    id                      uuid          primary key,
    series_id               uuid          references live_series (id),
    group_id                uuid          not null,
    teacher_id              varchar(64)   not null,
    title                   varchar(120)  not null,
    mode                    varchar(16)   not null,
    location                varchar(200),
    starts_at               timestamptz   not null,
    duration_min            int           not null check (duration_min between 15 and 240),
    status                  varchar(16)   not null,
    livekit_room            varchar(64)   not null unique,
    started_at              timestamptz,
    ended_at                timestamptz,
    homework                varchar(1000),
    material_file_id        uuid,
    reminders_enabled       boolean       not null,
    reminder_30_sent_at     timestamptz,
    reminder_start_sent_at  timestamptz,
    free_warn_sent_at       timestamptz,
    summary_sent_at         timestamptz,
    attendance_validated_at timestamptz,
    version                 bigint        not null default 0,
    created_at              timestamptz   not null default now()
);

create index idx_live_session_group_starts on live_session (group_id, starts_at);
create index idx_live_session_status_starts on live_session (status, starts_at);
create index idx_live_session_teacher_starts on live_session (teacher_id, starts_at);
create index idx_live_session_series on live_session (series_id);
```

- [ ] **Step 5: Écrire les enums publics**

`src/main/java/tn/elearn/live/SessionMode.java` :
```java
package tn.elearn.live;

public enum SessionMode { ONLINE, IN_PERSON }
```
`SessionStatus.java` :
```java
package tn.elearn.live;

public enum SessionStatus { SCHEDULED, LIVE, ENDED, CANCELLED }
```
`AttendanceStatus.java` :
```java
package tn.elearn.live;

public enum AttendanceStatus { PRESENT, LATE, ABSENT, EXCUSED }
```
`ViewerRole.java` :
```java
package tn.elearn.live;

/** Rôle de l'utilisateur courant vis-à-vis d'une séance. */
public enum ViewerRole { TEACHER, STUDENT, PARENT, ADMIN }
```
`ParticipantRole.java` :
```java
package tn.elearn.live;

/** Rôle dans la salle LiveKit (jeton). */
public enum ParticipantRole { TEACHER, STUDENT }
```
`UpdateScope.java` :
```java
package tn.elearn.live;

public enum UpdateScope { ONE, FOLLOWING }
```

- [ ] **Step 6: Écrire les règles pures**

`src/main/java/tn/elearn/live/internal/Weekdays.java` :
```java
package tn.elearn.live.internal;

import java.time.DayOfWeek;
import java.util.Arrays;
import java.util.Collection;
import java.util.List;
import java.util.stream.Collectors;

/** Jours de semaine stockés en texte : "TUE,THU". */
final class Weekdays {

    private Weekdays() {}

    static String encode(Collection<DayOfWeek> days) {
        return days.stream().distinct().sorted().map(d -> d.name().substring(0, 3)).collect(Collectors.joining(","));
    }

    static List<DayOfWeek> decode(String value) {
        if (value == null || value.isBlank()) return List.of();
        return Arrays.stream(value.split(","))
                .map(code -> Arrays.stream(DayOfWeek.values()).filter(d -> d.name().startsWith(code)).findFirst().orElseThrow())
                .toList();
    }
}
```
`OccurrenceGenerator.java` :
```java
package tn.elearn.live.internal;

import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Occurrences matérialisées d'une séance hebdomadaire (heure locale conservée, y compris aux changements d'heure). */
final class OccurrenceGenerator {

    static final int MAX_OCCURRENCES = 200;

    private OccurrenceGenerator() {}

    static List<Instant> generate(Set<DayOfWeek> weekdays, LocalTime startTime, LocalDate from, LocalDate to, ZoneId zone) {
        if (weekdays.isEmpty()) throw new BusinessException(ErrorCode.VALIDATION_FAILED, "weekdays must not be empty");
        if (to.isBefore(from)) throw new BusinessException(ErrorCode.VALIDATION_FAILED, "endsOn must not be before startsOn");
        if (to.isAfter(from.plusYears(1))) throw new BusinessException(ErrorCode.RECURRENCE_TOO_LONG, "Recurrence longer than one year");
        List<Instant> out = new ArrayList<>();
        for (LocalDate day = from; !day.isAfter(to); day = day.plusDays(1)) {
            if (!weekdays.contains(day.getDayOfWeek())) continue;
            out.add(ZonedDateTime.of(day, startTime, zone).toInstant());
            if (out.size() > MAX_OCCURRENCES) {
                throw new BusinessException(ErrorCode.RECURRENCE_TOO_LONG, "More than " + MAX_OCCURRENCES + " occurrences");
            }
        }
        return out;
    }
}
```
`SchoolYear.java` :
```java
package tn.elearn.live.internal;

import java.time.LocalDate;

/** Fin d'année scolaire tunisienne par défaut : 30 juin (juillet et août appartiennent à l'année suivante). */
final class SchoolYear {

    private SchoolYear() {}

    static LocalDate defaultEnd(LocalDate day) {
        int year = day.getMonthValue() >= 7 ? day.getYear() + 1 : day.getYear();
        return LocalDate.of(year, 6, 30);
    }
}
```

- [ ] **Step 7: Écrire les entités et dépôts**

`src/main/java/tn/elearn/live/internal/SessionFields.java` :
```java
package tn.elearn.live.internal;

import org.springframework.lang.Nullable;
import tn.elearn.live.SessionMode;

/** Champs communs à une séance et à sa série. */
public record SessionFields(String title, SessionMode mode, @Nullable String location, int durationMin, boolean remindersEnabled) {}
```
`LiveSeriesEntity.java` :
```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.util.UUID;
import tn.elearn.live.SessionMode;

@Entity
@Table(name = "live_series")
public class LiveSeriesEntity {

    @Id
    private UUID id;

    @Column(name = "group_id", nullable = false)
    private UUID groupId;

    @Column(name = "teacher_id", nullable = false)
    private String teacherId;

    @Column(nullable = false)
    private String title;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private SessionMode mode;

    private String location;

    @Column(nullable = false)
    private String weekdays;

    @Column(name = "start_time", nullable = false)
    private LocalTime startTime;

    @Column(name = "duration_min", nullable = false)
    private int durationMin;

    @Column(name = "starts_on", nullable = false)
    private LocalDate startsOn;

    @Column(name = "ends_on", nullable = false)
    private LocalDate endsOn;

    @Column(name = "reminders_enabled", nullable = false)
    private boolean remindersEnabled;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected LiveSeriesEntity() {}

    public LiveSeriesEntity(UUID groupId, String teacherId, SessionFields fields, String weekdays, LocalTime startTime,
                            LocalDate startsOn, LocalDate endsOn, Instant now) {
        this.id = UUID.randomUUID();
        this.groupId = groupId;
        this.teacherId = teacherId;
        this.weekdays = weekdays;
        this.startTime = startTime;
        this.startsOn = startsOn;
        this.endsOn = endsOn;
        this.createdAt = now;
        applyFields(fields);
    }

    public void update(SessionFields fields, String weekdays, LocalTime startTime, LocalDate endsOn) {
        applyFields(fields);
        this.weekdays = weekdays;
        this.startTime = startTime;
        this.endsOn = endsOn;
    }

    private void applyFields(SessionFields fields) {
        this.title = fields.title();
        this.mode = fields.mode();
        this.location = fields.location();
        this.durationMin = fields.durationMin();
        this.remindersEnabled = fields.remindersEnabled();
    }

    public UUID getId() { return id; }
    public UUID getGroupId() { return groupId; }
    public String getTeacherId() { return teacherId; }
    public String getWeekdays() { return weekdays; }
    public LocalTime getStartTime() { return startTime; }
    public LocalDate getStartsOn() { return startsOn; }
    public LocalDate getEndsOn() { return endsOn; }
}
```
`LiveSeriesRepository.java` :
```java
package tn.elearn.live.internal;

import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface LiveSeriesRepository extends JpaRepository<LiveSeriesEntity, UUID> {}
```
`LiveSessionEntity.java` :
```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Duration;
import java.time.Instant;
import java.util.UUID;
import org.hibernate.annotations.DynamicUpdate;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;

/**
 * Une occurrence de séance. @DynamicUpdate : une sauvegarde ne réécrit que les colonnes modifiées,
 * pour ne jamais effacer un marqueur *_sent_at posé par le planificateur entre-temps.
 */
@Entity
@Table(name = "live_session")
@DynamicUpdate
public class LiveSessionEntity {

    @Id
    private UUID id;

    @Column(name = "series_id")
    private UUID seriesId;

    @Column(name = "group_id", nullable = false)
    private UUID groupId;

    @Column(name = "teacher_id", nullable = false)
    private String teacherId;

    @Column(nullable = false)
    private String title;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private SessionMode mode;

    private String location;

    @Column(name = "starts_at", nullable = false)
    private Instant startsAt;

    @Column(name = "duration_min", nullable = false)
    private int durationMin;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private SessionStatus status;

    @Column(name = "livekit_room", nullable = false)
    private String livekitRoom;

    @Column(name = "started_at")
    private Instant startedAt;

    @Column(name = "ended_at")
    private Instant endedAt;

    private String homework;

    @Column(name = "material_file_id")
    private UUID materialFileId;

    @Column(name = "reminders_enabled", nullable = false)
    private boolean remindersEnabled;

    @Column(name = "reminder_30_sent_at")
    private Instant reminder30SentAt;

    @Column(name = "reminder_start_sent_at")
    private Instant reminderStartSentAt;

    @Column(name = "free_warn_sent_at")
    private Instant freeWarnSentAt;

    @Column(name = "summary_sent_at")
    private Instant summarySentAt;

    @Column(name = "attendance_validated_at")
    private Instant attendanceValidatedAt;

    @Version
    private long version;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected LiveSessionEntity() {}

    public LiveSessionEntity(UUID seriesId, UUID groupId, String teacherId, SessionFields fields, Instant startsAt, Instant now) {
        this.id = UUID.randomUUID();
        this.seriesId = seriesId;
        this.groupId = groupId;
        this.teacherId = teacherId;
        this.startsAt = startsAt;
        this.status = SessionStatus.SCHEDULED;
        this.livekitRoom = "s-" + id;
        this.createdAt = now;
        apply(fields);
    }

    public Instant endsAt() {
        return startsAt.plus(Duration.ofMinutes(durationMin));
    }

    public void apply(SessionFields fields) {
        this.title = fields.title();
        this.mode = fields.mode();
        this.location = fields.location();
        this.durationMin = fields.durationMin();
        this.remindersEnabled = fields.remindersEnabled();
    }

    public void reschedule(Instant startsAt) {
        this.startsAt = startsAt;
        this.reminder30SentAt = null;
        this.reminderStartSentAt = null;
    }

    public void cancel() {
        this.status = SessionStatus.CANCELLED;
    }

    public void start(Instant now) {
        this.status = SessionStatus.LIVE;
        this.startedAt = now;
    }

    /** Une séance en présentiel est close quand le prof valide la présence. */
    public void closeInPerson(Instant now) {
        this.status = SessionStatus.ENDED;
        this.endedAt = now;
    }

    public void validateAttendance(Instant now) {
        this.attendanceValidatedAt = now;
    }

    public void setSummary(String homework, UUID materialFileId) {
        this.homework = homework;
        this.materialFileId = materialFileId;
    }

    public void markSummarySent(Instant now) {
        this.summarySentAt = now;
    }

    public UUID getId() { return id; }
    public UUID getSeriesId() { return seriesId; }
    public UUID getGroupId() { return groupId; }
    public String getTeacherId() { return teacherId; }
    public String getTitle() { return title; }
    public SessionMode getMode() { return mode; }
    public String getLocation() { return location; }
    public Instant getStartsAt() { return startsAt; }
    public int getDurationMin() { return durationMin; }
    public SessionStatus getStatus() { return status; }
    public String getLivekitRoom() { return livekitRoom; }
    public Instant getStartedAt() { return startedAt; }
    public Instant getEndedAt() { return endedAt; }
    public String getHomework() { return homework; }
    public UUID getMaterialFileId() { return materialFileId; }
    public boolean isRemindersEnabled() { return remindersEnabled; }
    public Instant getFreeWarnSentAt() { return freeWarnSentAt; }
    public Instant getReminder30SentAt() { return reminder30SentAt; }
    public Instant getReminderStartSentAt() { return reminderStartSentAt; }
    public Instant getSummarySentAt() { return summarySentAt; }
    public Instant getAttendanceValidatedAt() { return attendanceValidatedAt; }
}
```
`LiveSessionRepository.java` :
```java
package tn.elearn.live.internal;

import java.time.Instant;
import java.util.Collection;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;
import tn.elearn.live.SessionStatus;

public interface LiveSessionRepository extends JpaRepository<LiveSessionEntity, UUID> {

    List<LiveSessionEntity> findBySeriesIdOrderByStartsAt(UUID seriesId);

    List<LiveSessionEntity> findByTeacherIdAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt(String teacherId, Instant from, Instant to);

    List<LiveSessionEntity> findByGroupIdInAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt(Collection<UUID> groupIds, Instant from, Instant to);

    Optional<LiveSessionEntity> findFirstByGroupIdAndStatusAndStartsAtAfterOrderByStartsAt(UUID groupId, SessionStatus status, Instant after);
}
```

- [ ] **Step 8: Écrire l'accès, les vues et le DTO de carte**

`src/main/java/tn/elearn/live/web/SessionCard.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.UUID;
import tn.elearn.live.AttendanceStatus;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.ViewerRole;

public record SessionCard(
        UUID id,
        @Schema(nullable = true) UUID seriesId,
        UUID groupId,
        String groupName,
        @Schema(nullable = true) String groupColor,
        String title,
        SessionMode mode,
        @Schema(nullable = true) String location,
        Instant startsAt,
        Instant endsAt,
        int durationMin,
        SessionStatus status,
        String teacherName,
        ViewerRole viewerRole,
        @Schema(nullable = true) AttendanceStatus attendance) {}
```
`src/main/java/tn/elearn/live/internal/SessionAccess.java` :
```java
package tn.elearn.live.internal;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.AccessPolicy;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.Role;
import tn.elearn.live.ViewerRole;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Matrice d'accès aux séances (spec §4). Une personne sans lien avec la séance reçoit 404. */
@Component
@Transactional(readOnly = true)
public class SessionAccess {

    private final LiveSessionRepository sessions;
    private final AccessPolicy groupsAccess;
    private final ParentLinks parentLinks;

    SessionAccess(LiveSessionRepository sessions, AccessPolicy groupsAccess, ParentLinks parentLinks) {
        this.sessions = sessions;
        this.groupsAccess = groupsAccess;
        this.parentLinks = parentLinks;
    }

    public LiveSessionEntity require(UUID sessionId) {
        return sessions.findById(sessionId).orElseThrow(SessionAccess::notFound);
    }

    public Optional<ViewerRole> roleOf(CurrentUser user, LiveSessionEntity session) {
        if (session.getTeacherId().equals(user.id())) return Optional.of(ViewerRole.TEACHER);
        if (groupsAccess.isActiveMember(user.id(), session.getGroupId())) return Optional.of(ViewerRole.STUDENT);
        if (user.hasRole(Role.PARENT) && !childrenInGroup(user.id(), session.getGroupId()).isEmpty()) return Optional.of(ViewerRole.PARENT);
        if (user.hasRole(Role.PLATFORM_ADMIN)) return Optional.of(ViewerRole.ADMIN);
        return Optional.empty();
    }

    public ViewerRole viewerRole(CurrentUser user, LiveSessionEntity session) {
        return roleOf(user, session).orElseThrow(SessionAccess::notFound);
    }

    public LiveSessionEntity requireTeacher(CurrentUser user, UUID sessionId) {
        LiveSessionEntity session = require(sessionId);
        if (viewerRole(user, session) != ViewerRole.TEACHER) {
            throw new BusinessException(ErrorCode.FORBIDDEN, "Only the teacher of the group can do this");
        }
        return session;
    }

    public List<String> childrenInGroup(String parentId, UUID groupId) {
        return parentLinks.activeChildrenOf(parentId).stream().filter(child -> groupsAccess.isActiveMember(child, groupId)).toList();
    }

    private static BusinessException notFound() {
        return new BusinessException(ErrorCode.NOT_FOUND, "Session not found");
    }
}
```
`src/main/java/tn/elearn/live/internal/SessionViews.java` :
```java
package tn.elearn.live.internal;

import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.function.Function;
import org.springframework.stereotype.Component;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.identity.UserDirectory;
import tn.elearn.live.AttendanceStatus;
import tn.elearn.live.ViewerRole;
import tn.elearn.live.web.SessionCard;

@Component
public class SessionViews {

    private final GroupDirectory groups;
    private final UserDirectory directory;

    SessionViews(GroupDirectory groups, UserDirectory directory) {
        this.groups = groups;
        this.directory = directory;
    }

    public List<SessionCard> cards(List<LiveSessionEntity> sessions, Function<LiveSessionEntity, ViewerRole> roles,
                                   Function<LiveSessionEntity, AttendanceStatus> attendance) {
        Map<UUID, GroupSummary> groupsById = groups.findAll(sessions.stream().map(LiveSessionEntity::getGroupId).distinct().toList());
        Map<String, String> names = directory.displayNames(sessions.stream().map(LiveSessionEntity::getTeacherId).distinct().toList());
        return sessions.stream()
                .map(s -> card(s, groupsById.get(s.getGroupId()), names.getOrDefault(s.getTeacherId(), ""), roles.apply(s), attendance.apply(s)))
                .toList();
    }

    public SessionCard card(LiveSessionEntity s, GroupSummary group, String teacherName, ViewerRole role, AttendanceStatus attendance) {
        return new SessionCard(s.getId(), s.getSeriesId(), s.getGroupId(), group == null ? "" : group.name(),
                group == null ? null : group.color(), s.getTitle(), s.getMode(), s.getLocation(), s.getStartsAt(), s.endsAt(),
                s.getDurationMin(), s.getStatus(), teacherName, role, attendance);
    }
}
```

- [ ] **Step 9: Écrire le service de planification**

`src/main/java/tn/elearn/live/internal/PlanningService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZoneId;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.Role;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.UpdateScope;
import tn.elearn.live.ViewerRole;
import tn.elearn.live.web.CreateSessionRequest;
import tn.elearn.live.web.SessionCard;
import tn.elearn.live.web.UpdateSessionRequest;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional
public class PlanningService {

    private final LiveSessionRepository sessions;
    private final LiveSeriesRepository series;
    private final GroupDirectory groups;
    private final SessionAccess access;
    private final SessionViews views;
    private final Clock clock;

    PlanningService(LiveSessionRepository sessions, LiveSeriesRepository series, GroupDirectory groups, SessionAccess access,
                    SessionViews views, Clock clock) {
        this.sessions = sessions;
        this.series = series;
        this.groups = groups;
        this.access = access;
        this.views = views;
        this.clock = clock;
    }

    public List<SessionCard> create(CurrentUser user, CreateSessionRequest r) {
        user.requireRole(Role.TEACHER);
        GroupSummary group = groups.find(r.groupId()).orElseThrow(() -> new BusinessException(ErrorCode.GROUP_NOT_FOUND));
        if (!group.teacherId().equals(user.id())) throw new BusinessException(ErrorCode.FORBIDDEN, "Not the owner of this group");
        if (group.archived()) throw new BusinessException(ErrorCode.GROUP_ARCHIVED);
        SessionFields fields = fields(r.title(), r.mode(), r.location(), r.durationMin(), r.remindersEnabled());
        Instant now = clock.instant();
        List<LiveSessionEntity> created;
        if (r.startsAt() != null) {
            if (r.weekdays() != null) throw validation("Give either startsAt or a weekly recurrence");
            requireFuture(r.startsAt(), now);
            created = List.of(sessions.save(new LiveSessionEntity(null, group.id(), user.id(), fields, r.startsAt(), now)));
        } else {
            if (r.weekdays() == null || r.startTime() == null || r.startsOn() == null) {
                throw validation("startsAt, or weekdays + startTime + startsOn, is required");
            }
            LocalTime time = LocalTime.parse(r.startTime());
            LocalDate endsOn = r.endsOn() != null ? r.endsOn() : SchoolYear.defaultEnd(r.startsOn());
            List<Instant> occurrences = future(OccurrenceGenerator.generate(Set.copyOf(r.weekdays()), time, r.startsOn(), endsOn,
                    clock.getZone()), now);
            if (occurrences.isEmpty()) throw validation("No future occurrence in this period");
            LiveSeriesEntity s = series.save(new LiveSeriesEntity(group.id(), user.id(), fields, Weekdays.encode(r.weekdays()), time,
                    r.startsOn(), endsOn, now));
            created = sessions.saveAll(occurrences.stream()
                    .map(at -> new LiveSessionEntity(s.getId(), group.id(), user.id(), fields, at, now)).toList());
        }
        return asTeacher(created);
    }

    public List<SessionCard> update(CurrentUser user, UUID sessionId, UpdateScope scope, UpdateSessionRequest r) {
        LiveSessionEntity target = access.requireTeacher(user, sessionId);
        ensureEditable(target);
        SessionFields fields = fields(r.title(), r.mode(), r.location(), r.durationMin(), r.remindersEnabled());
        Instant now = clock.instant();
        if (scope == UpdateScope.ONE || target.getSeriesId() == null) {
            target.apply(fields);
            if (r.startsAt() != null && !r.startsAt().equals(target.getStartsAt())) {
                requireFuture(r.startsAt(), now);
                target.reschedule(r.startsAt());
            }
            return asTeacher(List.of(target));
        }
        LiveSeriesEntity s = series.findById(target.getSeriesId()).orElseThrow();
        ZoneId zone = clock.getZone();
        List<DayOfWeek> weekdays = r.weekdays() != null ? r.weekdays() : Weekdays.decode(s.getWeekdays());
        LocalTime time = r.startTime() != null ? LocalTime.parse(r.startTime()) : s.getStartTime();
        LocalDate endsOn = r.endsOn() != null ? r.endsOn() : s.getEndsOn();
        LocalDate fromDate = LocalDate.ofInstant(target.getStartsAt(), zone);
        List<Instant> occurrences = future(OccurrenceGenerator.generate(Set.copyOf(weekdays), time, fromDate, endsOn, zone), now);
        s.update(fields, Weekdays.encode(weekdays), time, endsOn);

        List<LiveSessionEntity> existing = sessions.findBySeriesIdOrderByStartsAt(s.getId());
        // dates déjà occupées par une séance en direct, terminée ou annulée (vacances) : jamais régénérées
        Set<LocalDate> kept = existing.stream()
                .filter(x -> x.getStatus() != SessionStatus.SCHEDULED)
                .map(x -> LocalDate.ofInstant(x.getStartsAt(), zone))
                .collect(Collectors.toSet());
        List<LiveSessionEntity> replaced = existing.stream()
                .filter(x -> x.getStatus() == SessionStatus.SCHEDULED && !x.getStartsAt().isBefore(target.getStartsAt()))
                .toList();
        sessions.deleteAll(replaced);
        sessions.flush();
        List<LiveSessionEntity> regenerated = sessions.saveAll(occurrences.stream()
                .filter(at -> !kept.contains(LocalDate.ofInstant(at, zone)))
                .map(at -> new LiveSessionEntity(s.getId(), target.getGroupId(), target.getTeacherId(), fields, at, now))
                .toList());
        return asTeacher(regenerated);
    }

    public List<SessionCard> cancel(CurrentUser user, UUID sessionId, UpdateScope scope) {
        LiveSessionEntity target = access.requireTeacher(user, sessionId);
        ensureEditable(target);
        List<LiveSessionEntity> cancelled = scope == UpdateScope.FOLLOWING && target.getSeriesId() != null
                ? sessions.findBySeriesIdOrderByStartsAt(target.getSeriesId()).stream()
                        .filter(x -> x.getStatus() == SessionStatus.SCHEDULED && !x.getStartsAt().isBefore(target.getStartsAt()))
                        .toList()
                : List.of(target);
        cancelled.forEach(LiveSessionEntity::cancel);
        return asTeacher(cancelled);
    }

    static void ensureEditable(LiveSessionEntity s) {
        switch (s.getStatus()) {
            case ENDED -> throw new BusinessException(ErrorCode.SESSION_ENDED);
            case CANCELLED -> throw new BusinessException(ErrorCode.SESSION_CANCELLED);
            case LIVE -> throw new BusinessException(ErrorCode.VALIDATION_FAILED, "A live session cannot be edited");
            default -> { }
        }
    }

    private List<SessionCard> asTeacher(List<LiveSessionEntity> list) {
        return views.cards(list, s -> ViewerRole.TEACHER, s -> null);
    }

    private static SessionFields fields(String title, SessionMode mode, String location, int durationMin, boolean reminders) {
        String place = mode == SessionMode.IN_PERSON && location != null && !location.isBlank() ? location.trim() : null;
        if (mode == SessionMode.IN_PERSON && place == null) throw validation("location is required for an in-person session");
        return new SessionFields(title.trim(), mode, place, durationMin, reminders);
    }

    private static List<Instant> future(List<Instant> occurrences, Instant now) {
        return occurrences.stream().filter(at -> at.isAfter(now)).toList();
    }

    private static void requireFuture(Instant startsAt, Instant now) {
        if (!startsAt.isAfter(now)) throw validation("startsAt must be in the future");
    }

    private static BusinessException validation(String detail) {
        return new BusinessException(ErrorCode.VALIDATION_FAILED, detail);
    }
}
```

- [ ] **Step 10: Écrire les DTO et le contrôleur**

`src/main/java/tn/elearn/live/web/CreateSessionRequest.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.*;
import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import tn.elearn.live.SessionMode;

/** Ponctuelle : startsAt. Récurrente : weekdays + startTime ("HH:mm", heure de Tunis) + startsOn [+ endsOn, défaut 30 juin]. */
public record CreateSessionRequest(
        @NotNull UUID groupId,
        @NotBlank @Size(max = 120) String title,
        @NotNull SessionMode mode,
        @Schema(nullable = true) @Size(max = 200) String location,
        @Min(15) @Max(240) int durationMin,
        boolean remindersEnabled,
        @Schema(nullable = true) Instant startsAt,
        @Schema(nullable = true) @Size(min = 1, max = 7) List<DayOfWeek> weekdays,
        @Schema(nullable = true) @Pattern(regexp = "^([01]\\d|2[0-3]):[0-5]\\d$") String startTime,
        @Schema(nullable = true) LocalDate startsOn,
        @Schema(nullable = true) LocalDate endsOn) {}
```
`UpdateSessionRequest.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.*;
import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.util.List;
import tn.elearn.live.SessionMode;

/** scope=ONE : startsAt (null = inchangé). scope=FOLLOWING : weekdays, startTime, endsOn (null = valeur de la série). */
public record UpdateSessionRequest(
        @NotBlank @Size(max = 120) String title,
        @NotNull SessionMode mode,
        @Schema(nullable = true) @Size(max = 200) String location,
        @Min(15) @Max(240) int durationMin,
        boolean remindersEnabled,
        @Schema(nullable = true) Instant startsAt,
        @Schema(nullable = true) @Size(min = 1, max = 7) List<DayOfWeek> weekdays,
        @Schema(nullable = true) @Pattern(regexp = "^([01]\\d|2[0-3]):[0-5]\\d$") String startTime,
        @Schema(nullable = true) LocalDate endsOn) {}
```
`PlanningController.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.Valid;
import java.util.List;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.UpdateScope;
import tn.elearn.live.internal.PlanningService;

@RestController
@RequestMapping("/api/live/sessions")
class PlanningController {

    private final CurrentUserProvider currentUser;
    private final PlanningService planning;

    PlanningController(CurrentUserProvider currentUser, PlanningService planning) {
        this.currentUser = currentUser;
        this.planning = planning;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    List<SessionCard> createSession(@Valid @RequestBody CreateSessionRequest request) {
        return planning.create(currentUser.get(), request);
    }

    @PatchMapping("/{sessionId}")
    List<SessionCard> updateSession(@PathVariable UUID sessionId, @RequestParam(defaultValue = "ONE") UpdateScope scope,
                                    @Valid @RequestBody UpdateSessionRequest request) {
        return planning.update(currentUser.get(), sessionId, scope, request);
    }

    @PostMapping("/{sessionId}/cancel")
    List<SessionCard> cancelSession(@PathVariable UUID sessionId, @RequestParam(defaultValue = "ONE") UpdateScope scope) {
        return planning.cancel(currentUser.get(), sessionId, scope);
    }
}
```

- [ ] **Step 11: Lancer les tests**

Run: `./mvnw -q test -Dtest='OccurrenceGeneratorTest,PlanningTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 12: Point de contrôle (pas de commit)**

Fichiers créés : `V10__live_sessions.sql`, `live/{SessionMode,SessionStatus,AttendanceStatus,ViewerRole,ParticipantRole,UpdateScope}.java`, `live/internal/{SessionFields,LiveSeriesEntity,LiveSeriesRepository,LiveSessionEntity,LiveSessionRepository,Weekdays,OccurrenceGenerator,SchoolYear,SessionAccess,SessionViews,PlanningService}.java`, `live/web/{PlanningController,CreateSessionRequest,UpdateSessionRequest,SessionCard}.java`, tests `OccurrenceGeneratorTest`, `TestLive`, `PlanningTest`.

---

## Task 4: Backend — agenda, détail, absence prévenue (migration V11)

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V11__live_attendance.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{SessionStudentKey,AbsenceNoticeEntity,AbsenceNoticeRepository,AttendanceEntity,AttendanceRepository,AttendanceSpanEntity,AttendanceSpanRepository,AgendaService,AbsenceNoticeService}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/{AgendaController,AbsenceNoticeController,SessionDetail,SeriesView,MaterialView,ChildSessionStatus,AbsenceNoticeRequest}.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/SessionViews.java` (ajout `series`)
- Test: `elearn-backend/src/test/java/tn/elearn/live/{AgendaTest,AbsenceNoticeTest}.java`

**Interfaces:**
- Consumes: tâche 3 (`SessionAccess`, `SessionViews`, `LiveSessionRepository`, `LiveSeriesRepository`, `TestLive`), `GroupDirectory.activeGroupIdsOf`, `ParentLinks.isActiveParentOf/activeChildrenOf/link`, `AccessPolicy.isActiveMember`, `UserDirectory.displayNames`.
- Produces:
  - Tables `absence_notice`, `attendance`, `attendance_span`, `live_webhook_event` et entités : `SessionStudentKey(UUID sessionId, String studentId)` ; `AbsenceNoticeEntity(sessionId, studentId, parentId, reason, createdAt)` + `getReason()`, `changeReason(String)` ; `AttendanceEntity(UUID sessionId, String studentId, Instant firstJoinAt, int totalSeconds, AttendanceStatus autoStatus)` + `getFinalStatus()`, `correct(AttendanceStatus, String by)` ; `AttendanceSpanEntity(UUID sessionId, String studentId, Instant joinedAt)` + `close(Instant)`.
  - Dépôts : `AbsenceNoticeRepository.findBySessionId(UUID)`, `AttendanceRepository.findBySessionIdInAndStudentId(Collection<UUID>, String)`, `findBySessionId(UUID)`, `existsBySessionId(UUID)`, `AttendanceSpanRepository.findBySessionId(UUID)`, `findFirstBySessionIdAndStudentIdAndLeftAtIsNull(UUID, String)`.
  - `AgendaService` : `List<SessionCard> agenda(CurrentUser, LocalDate from, LocalDate to, @Nullable String childId)` (≤ 62 jours, bornes en jours tunisiens), `SessionDetail detail(CurrentUser, UUID)`.
  - `AbsenceNoticeService` : `SessionDetail notify(CurrentUser, UUID, AbsenceNoticeRequest)`, `SessionDetail withdraw(CurrentUser, UUID, String childId)`.
  - `SessionViews.series(LiveSeriesEntity) : SeriesView`.
  - Endpoints : `GET /api/live/agenda?from&to[&childId]` (`listAgenda`), `GET /api/live/sessions/{sessionId}` (`getSession`), `POST /api/live/sessions/{sessionId}/absence-notice` (`createAbsenceNotice`), `DELETE /api/live/sessions/{sessionId}/absence-notice?childId=` (`deleteAbsenceNotice`).
  - DTO : `SessionDetail(SessionCard session, String teacherId, boolean remindersEnabled, @Nullable Instant startedAt, @Nullable Instant endedAt, @Nullable String homework, @Nullable MaterialView material, @Nullable Instant summarySentAt, @Nullable Instant attendanceValidatedAt, @Nullable Instant nextStartsAt, @Nullable SeriesView series, List<ChildSessionStatus> children)` ; `SeriesView(UUID id, List<DayOfWeek> weekdays, String startTime, LocalDate startsOn, LocalDate endsOn)` ; `MaterialView(UUID fileId, String filename, long sizeBytes)` ; `ChildSessionStatus(String studentId, String displayName, boolean absenceNoticed, @Nullable String reason, @Nullable AttendanceStatus attendance)` ; `AbsenceNoticeRequest(@NotBlank String childId, @Nullable @Size(max=300) String reason)`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/live/AgendaTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class AgendaTest extends IntegrationTest {

    @Autowired MutableClock clock;
    @Autowired ParentLinks parentLinks;

    @BeforeEach
    void freeze() {
        clock.set(TestLive.MONDAY_8H);
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void eachRoleSeesTheSessionWithItsViewerRole() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), Instant.parse("2026-10-06T17:00:00Z"));

        agenda(f.teacher(), null).andExpect(jsonPath("$[0].id").value(id)).andExpect(jsonPath("$[0].viewerRole").value("TEACHER"));
        agenda(f.student(), null).andExpect(jsonPath("$[0].id").value(id)).andExpect(jsonPath("$[0].viewerRole").value("STUDENT"));
        agenda(parent, f.student()).andExpect(jsonPath("$[0].id").value(id)).andExpect(jsonPath("$[0].viewerRole").value("PARENT"));
        agenda(parent, null).andExpect(jsonPath("$[0].viewerRole").value("PARENT"));
        agenda(TestUsers.student(mvc), null).andExpect(jsonPath("$.length()").value(0));
    }

    @Test
    void rejectsInvalidRangeAndUnlinkedChild() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        mvc.perform(get("/api/live/agenda").param("from", "2026-10-10").param("to", "2026-10-05").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
        mvc.perform(get("/api/live/agenda").param("from", "2026-10-01").param("to", "2026-12-02").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isBadRequest());
        mvc.perform(get("/api/live/agenda").param("from", "2026-10-05").param("to", "2026-10-11").param("childId", f.student())
                        .with(TestJwt.user(TestUsers.parent(mvc), "P")))
                .andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("NOT_FOUND"));
    }

    @Test
    void agendaUsesTunisDayBoundaries() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        // mercredi 7 octobre, 23:30 à Tunis = 22:30 UTC
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), Instant.parse("2026-10-07T22:30:00Z"));
        day(f.student(), "2026-10-07").andExpect(jsonPath("$.length()").value(1)).andExpect(jsonPath("$[0].id").value(id));
        day(f.student(), "2026-10-08").andExpect(jsonPath("$.length()").value(0));
    }

    @Test
    void detailAccessMatrix() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), Instant.parse("2026-10-06T17:00:00Z"));
        String admin = TestUsers.newSub("admin");

        detail(f.teacher(), id).andExpect(status().isOk()).andExpect(jsonPath("$.session.viewerRole").value("TEACHER"));
        detail(f.student(), id).andExpect(status().isOk()).andExpect(jsonPath("$.session.viewerRole").value("STUDENT"))
                .andExpect(jsonPath("$.children.length()").value(0));
        detail(parent, id).andExpect(status().isOk()).andExpect(jsonPath("$.session.viewerRole").value("PARENT"))
                .andExpect(jsonPath("$.children[0].studentId").value(f.student()))
                .andExpect(jsonPath("$.children[0].absenceNoticed").value(false));
        mvc.perform(get("/api/live/sessions/" + id).with(TestJwt.user(admin, "Admin", "PLATFORM_ADMIN")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.session.viewerRole").value("ADMIN"));
        for (String stranger : List.of(TestUsers.teacher(mvc), TestUsers.student(mvc), TestUsers.parent(mvc))) {
            detail(stranger, id).andExpect(status().isNotFound()).andExpect(jsonPath("$.code").value("NOT_FOUND"));
        }
    }

    @Test
    void formerMemberLosesAccess() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), Instant.parse("2026-10-06T17:00:00Z"));
        mvc.perform(post("/api/groups/" + f.groupId() + "/leave").with(TestJwt.user(f.student(), "S"))).andExpect(status().isNoContent());
        agenda(f.student(), null).andExpect(jsonPath("$.length()").value(0));
        detail(f.student(), id).andExpect(status().isNotFound());
    }

    @Test
    void detailGivesTheNextSessionOfTheGroup() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        Instant first = Instant.parse("2026-10-06T17:00:00Z");
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), first);
        TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), first.plus(Duration.ofDays(2)));
        detail(f.student(), id).andExpect(jsonPath("$.nextStartsAt").value("2026-10-08T17:00:00Z"));
    }

    private org.springframework.test.web.servlet.ResultActions agenda(String user, String childId) throws Exception {
        var request = get("/api/live/agenda").param("from", "2026-10-05").param("to", "2026-10-11").with(TestJwt.user(user, "U"));
        if (childId != null) request = request.param("childId", childId);
        return mvc.perform(request).andExpect(status().isOk());
    }

    private org.springframework.test.web.servlet.ResultActions day(String user, String day) throws Exception {
        return mvc.perform(get("/api/live/agenda").param("from", day).param("to", day).with(TestJwt.user(user, "U")))
                .andExpect(status().isOk());
    }

    private org.springframework.test.web.servlet.ResultActions detail(String user, String id) throws Exception {
        return mvc.perform(get("/api/live/sessions/" + id).with(TestJwt.user(user, "U")));
    }
}
```
`src/test/java/tn/elearn/live/AbsenceNoticeTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class AbsenceNoticeTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired ParentLinks parentLinks;

    @BeforeEach
    void freeze() {
        clock.set(TestLive.MONDAY_8H);
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void parentNotifiesThenWithdraws() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);

        notice(parent, id, f.student(), "Malade").andExpect(status().isOk())
                .andExpect(jsonPath("$.children[0].absenceNoticed").value(true))
                .andExpect(jsonPath("$.children[0].reason").value("Malade"));
        notice(parent, id, f.student(), null).andExpect(status().isOk())
                .andExpect(jsonPath("$.children[0].reason").doesNotExist());
        mvc.perform(delete("/api/live/sessions/" + id + "/absence-notice").param("childId", f.student()).with(TestJwt.user(parent, "P")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.children[0].absenceNoticed").value(false));
    }

    @Test
    void closedOnceTheSessionHasStarted() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
        clock.set(STARTS.plus(Duration.ofMinutes(1)));
        notice(parent, id, f.student(), null).andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("ABSENCE_NOTICE_CLOSED"));
    }

    @Test
    void onlyALinkedParentOfAMemberCanNotify() throws Exception {
        TestLive.Fixture f = TestLive.groupWithStudent(mvc, json);
        String id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
        // parent d'un autre enfant du groupe : voit la séance mais n'est pas le parent de f.student()
        String otherChild = TestUsers.student(mvc);
        tn.elearn.groups.TestGroups.join(mvc, otherChild, tn.elearn.groups.TestGroups.shortCode(mvc, json, f.teacher(), f.groupId()), null);
        String otherParent = TestUsers.parent(mvc);
        parentLinks.link(otherParent, otherChild, ConsentChannel.CODE);
        notice(otherParent, id, f.student(), null).andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("NOT_PARENT_OF_STUDENT"));
        // enfant lié mais pas membre du groupe
        String outsiderChild = TestUsers.student(mvc);
        parentLinks.link(otherParent, outsiderChild, ConsentChannel.CODE);
        notice(otherParent, id, outsiderChild, null).andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("NOT_GROUP_MEMBER"));
        // élève membre lui-même
        notice(f.student(), id, f.student(), null).andExpect(status().isForbidden());
        // inconnu : 404
        notice(TestUsers.parent(mvc), id, f.student(), null).andExpect(status().isNotFound());
    }

    private org.springframework.test.web.servlet.ResultActions notice(String user, String id, String childId, String reason) throws Exception {
        String body = "{\"childId\":\"" + childId + "\",\"reason\":" + (reason == null ? "null" : "\"" + reason + "\"") + "}";
        return mvc.perform(post("/api/live/sessions/" + id + "/absence-notice").with(TestJwt.user(user, "U"))
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='AgendaTest,AbsenceNoticeTest'`
Expected: FAIL (404 sur `/api/live/agenda` : endpoint absent).

- [ ] **Step 3: Écrire la migration V11**

`src/main/resources/db/migration/V11__live_attendance.sql` :
```sql
create table absence_notice (
    session_id uuid         not null references live_session (id) on delete cascade,
    student_id varchar(64)  not null,
    parent_id  varchar(64)  not null,
    reason     varchar(300),
    created_at timestamptz  not null default now(),
    primary key (session_id, student_id)
);

create table attendance (
    session_id    uuid        not null references live_session (id) on delete cascade,
    student_id    varchar(64) not null,
    first_join_at timestamptz,
    total_seconds int         not null default 0,
    auto_status   varchar(16) not null,
    final_status  varchar(16) not null,
    corrected_by  varchar(64),
    primary key (session_id, student_id)
);

create table attendance_span (
    id         uuid        primary key,
    session_id uuid        not null references live_session (id) on delete cascade,
    student_id varchar(64) not null,
    joined_at  timestamptz not null,
    left_at    timestamptz
);

create index idx_attendance_span_session_student on attendance_span (session_id, student_id);

-- identifiants des webhooks LiveKit déjà traités (idempotence)
create table live_webhook_event (
    id          varchar(100) primary key,
    received_at timestamptz  not null default now()
);
```

- [ ] **Step 4: Écrire les entités et dépôts**

`src/main/java/tn/elearn/live/internal/SessionStudentKey.java` :
```java
package tn.elearn.live.internal;

import java.io.Serializable;
import java.util.Objects;
import java.util.UUID;

/** Clé composée (session_id, student_id) de absence_notice et attendance. */
public class SessionStudentKey implements Serializable {

    private UUID sessionId;
    private String studentId;

    protected SessionStudentKey() {}

    public SessionStudentKey(UUID sessionId, String studentId) {
        this.sessionId = sessionId;
        this.studentId = studentId;
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof SessionStudentKey k && Objects.equals(sessionId, k.sessionId) && Objects.equals(studentId, k.studentId);
    }

    @Override
    public int hashCode() {
        return Objects.hash(sessionId, studentId);
    }
}
```
`AbsenceNoticeEntity.java` :
```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "absence_notice")
@IdClass(SessionStudentKey.class)
public class AbsenceNoticeEntity {

    @Id
    @Column(name = "session_id")
    private UUID sessionId;

    @Id
    @Column(name = "student_id")
    private String studentId;

    @Column(name = "parent_id", nullable = false)
    private String parentId;

    private String reason;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected AbsenceNoticeEntity() {}

    public AbsenceNoticeEntity(UUID sessionId, String studentId, String parentId, String reason, Instant createdAt) {
        this.sessionId = sessionId;
        this.studentId = studentId;
        this.parentId = parentId;
        this.reason = reason;
        this.createdAt = createdAt;
    }

    public void changeReason(String reason) { this.reason = reason; }

    public UUID getSessionId() { return sessionId; }
    public String getStudentId() { return studentId; }
    public String getParentId() { return parentId; }
    public String getReason() { return reason; }
}
```
`AbsenceNoticeRepository.java` :
```java
package tn.elearn.live.internal;

import java.util.List;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface AbsenceNoticeRepository extends JpaRepository<AbsenceNoticeEntity, SessionStudentKey> {

    List<AbsenceNoticeEntity> findBySessionId(UUID sessionId);
}
```
`AttendanceEntity.java` :
```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;
import tn.elearn.live.AttendanceStatus;

@Entity
@Table(name = "attendance")
@IdClass(SessionStudentKey.class)
public class AttendanceEntity {

    @Id
    @Column(name = "session_id")
    private UUID sessionId;

    @Id
    @Column(name = "student_id")
    private String studentId;

    @Column(name = "first_join_at")
    private Instant firstJoinAt;

    @Column(name = "total_seconds", nullable = false)
    private int totalSeconds;

    @Enumerated(EnumType.STRING)
    @Column(name = "auto_status", nullable = false)
    private AttendanceStatus autoStatus;

    @Enumerated(EnumType.STRING)
    @Column(name = "final_status", nullable = false)
    private AttendanceStatus finalStatus;

    @Column(name = "corrected_by")
    private String correctedBy;

    protected AttendanceEntity() {}

    public AttendanceEntity(UUID sessionId, String studentId, Instant firstJoinAt, int totalSeconds, AttendanceStatus autoStatus) {
        this.sessionId = sessionId;
        this.studentId = studentId;
        this.firstJoinAt = firstJoinAt;
        this.totalSeconds = totalSeconds;
        this.autoStatus = autoStatus;
        this.finalStatus = autoStatus;
    }

    /** Correction du prof ; corrected_by n'est renseigné que si le statut diffère du calcul automatique. */
    public void correct(AttendanceStatus status, String teacherId) {
        this.finalStatus = status;
        this.correctedBy = status == autoStatus ? null : teacherId;
    }

    public UUID getSessionId() { return sessionId; }
    public String getStudentId() { return studentId; }
    public Instant getFirstJoinAt() { return firstJoinAt; }
    public int getTotalSeconds() { return totalSeconds; }
    public AttendanceStatus getAutoStatus() { return autoStatus; }
    public AttendanceStatus getFinalStatus() { return finalStatus; }
    public String getCorrectedBy() { return correctedBy; }
}
```
`AttendanceRepository.java` :
```java
package tn.elearn.live.internal;

import java.util.Collection;
import java.util.List;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface AttendanceRepository extends JpaRepository<AttendanceEntity, SessionStudentKey> {

    List<AttendanceEntity> findBySessionIdInAndStudentId(Collection<UUID> sessionIds, String studentId);

    List<AttendanceEntity> findBySessionId(UUID sessionId);

    boolean existsBySessionId(UUID sessionId);
}
```
`AttendanceSpanEntity.java` :
```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

/** Une période de connexion d'un élève à la salle (webhooks participant_joined / participant_left). */
@Entity
@Table(name = "attendance_span")
public class AttendanceSpanEntity {

    @Id
    private UUID id;

    @Column(name = "session_id", nullable = false)
    private UUID sessionId;

    @Column(name = "student_id", nullable = false)
    private String studentId;

    @Column(name = "joined_at", nullable = false)
    private Instant joinedAt;

    @Column(name = "left_at")
    private Instant leftAt;

    protected AttendanceSpanEntity() {}

    public AttendanceSpanEntity(UUID sessionId, String studentId, Instant joinedAt) {
        this.id = UUID.randomUUID();
        this.sessionId = sessionId;
        this.studentId = studentId;
        this.joinedAt = joinedAt;
    }

    public void close(Instant at) {
        this.leftAt = at.isBefore(joinedAt) ? joinedAt : at;
    }

    public UUID getSessionId() { return sessionId; }
    public String getStudentId() { return studentId; }
    public Instant getJoinedAt() { return joinedAt; }
    public Instant getLeftAt() { return leftAt; }
}
```
`AttendanceSpanRepository.java` :
```java
package tn.elearn.live.internal;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface AttendanceSpanRepository extends JpaRepository<AttendanceSpanEntity, UUID> {

    List<AttendanceSpanEntity> findBySessionId(UUID sessionId);

    Optional<AttendanceSpanEntity> findFirstBySessionIdAndStudentIdAndLeftAtIsNull(UUID sessionId, String studentId);
}
```

- [ ] **Step 5: Écrire les DTO**

`src/main/java/tn/elearn/live/web/SeriesView.java` :
```java
package tn.elearn.live.web;

import java.time.DayOfWeek;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;

public record SeriesView(UUID id, List<DayOfWeek> weekdays, String startTime, LocalDate startsOn, LocalDate endsOn) {}
```
`MaterialView.java` :
```java
package tn.elearn.live.web;

import java.util.UUID;

public record MaterialView(UUID fileId, String filename, long sizeBytes) {}
```
`ChildSessionStatus.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import tn.elearn.live.AttendanceStatus;

public record ChildSessionStatus(
        String studentId,
        String displayName,
        boolean absenceNoticed,
        @Schema(nullable = true) String reason,
        @Schema(nullable = true) AttendanceStatus attendance) {}
```
`SessionDetail.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.List;

public record SessionDetail(
        SessionCard session,
        String teacherId,
        boolean remindersEnabled,
        @Schema(nullable = true) Instant startedAt,
        @Schema(nullable = true) Instant endedAt,
        @Schema(nullable = true) String homework,
        @Schema(nullable = true) MaterialView material,
        @Schema(nullable = true) Instant summarySentAt,
        @Schema(nullable = true) Instant attendanceValidatedAt,
        @Schema(nullable = true) Instant nextStartsAt,
        @Schema(nullable = true) SeriesView series,
        List<ChildSessionStatus> children) {}
```
`AbsenceNoticeRequest.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record AbsenceNoticeRequest(@NotBlank String childId, @Schema(nullable = true) @Size(max = 300) String reason) {}
```
Dans `SessionViews.java`, ajouter (avec l'import `tn.elearn.live.web.SeriesView`) :
```java
    public static SeriesView series(LiveSeriesEntity s) {
        return new SeriesView(s.getId(), Weekdays.decode(s.getWeekdays()), s.getStartTime().toString(), s.getStartsOn(), s.getEndsOn());
    }
```

- [ ] **Step 6: Écrire le service d'agenda et de détail**

`src/main/java/tn/elearn/live/internal/AgendaService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.*;
import org.springframework.lang.Nullable;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.Role;
import tn.elearn.identity.UserDirectory;
import tn.elearn.live.AttendanceStatus;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.ViewerRole;
import tn.elearn.live.web.ChildSessionStatus;
import tn.elearn.live.web.SeriesView;
import tn.elearn.live.web.SessionCard;
import tn.elearn.live.web.SessionDetail;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional(readOnly = true)
public class AgendaService {

    static final int MAX_DAYS = 62;

    private final LiveSessionRepository sessions;
    private final LiveSeriesRepository series;
    private final AttendanceRepository attendance;
    private final AbsenceNoticeRepository notices;
    private final GroupDirectory groups;
    private final ParentLinks parentLinks;
    private final UserDirectory directory;
    private final SessionAccess access;
    private final SessionViews views;
    private final Clock clock;

    AgendaService(LiveSessionRepository sessions, LiveSeriesRepository series, AttendanceRepository attendance,
                  AbsenceNoticeRepository notices, GroupDirectory groups, ParentLinks parentLinks, UserDirectory directory,
                  SessionAccess access, SessionViews views, Clock clock) {
        this.sessions = sessions;
        this.series = series;
        this.attendance = attendance;
        this.notices = notices;
        this.groups = groups;
        this.parentLinks = parentLinks;
        this.directory = directory;
        this.access = access;
        this.views = views;
        this.clock = clock;
    }

    /** Séances du [from, to] (jours tunisiens, bornes incluses). Avec childId : l'agenda de cet enfant, pour son parent. */
    public List<SessionCard> agenda(CurrentUser user, LocalDate from, LocalDate to, @Nullable String childId) {
        if (to.isBefore(from) || ChronoUnit.DAYS.between(from, to) >= MAX_DAYS) {
            throw new BusinessException(ErrorCode.VALIDATION_FAILED, "Range must cover 1 to " + MAX_DAYS + " days");
        }
        ZoneId zone = clock.getZone();
        Instant start = from.atStartOfDay(zone).toInstant();
        Instant end = to.plusDays(1).atStartOfDay(zone).toInstant();
        Map<UUID, LiveSessionEntity> found = new LinkedHashMap<>();
        Map<UUID, ViewerRole> roles = new HashMap<>();
        Map<UUID, AttendanceStatus> marks = new HashMap<>();
        if (childId != null) {
            if (!parentLinks.isActiveParentOf(user.id(), childId)) throw new BusinessException(ErrorCode.NOT_FOUND, "Child not found");
            List<LiveSessionEntity> ofChild = ofGroups(groups.activeGroupIdsOf(childId), start, end);
            add(found, roles, ofChild, ViewerRole.PARENT);
            marks.putAll(attendanceOf(childId, ofChild));
        } else {
            add(found, roles, sessions.findByTeacherIdAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt(user.id(), start, end),
                    ViewerRole.TEACHER);
            List<LiveSessionEntity> mine = ofGroups(groups.activeGroupIdsOf(user.id()), start, end);
            add(found, roles, mine, ViewerRole.STUDENT);
            marks.putAll(attendanceOf(user.id(), mine));
            if (user.hasRole(Role.PARENT)) {
                for (String child : parentLinks.activeChildrenOf(user.id())) {
                    add(found, roles, ofGroups(groups.activeGroupIdsOf(child), start, end), ViewerRole.PARENT);
                }
            }
        }
        List<LiveSessionEntity> ordered = found.values().stream().sorted(Comparator.comparing(LiveSessionEntity::getStartsAt)).toList();
        return views.cards(ordered, s -> roles.get(s.getId()), s -> marks.get(s.getId()));
    }

    public SessionDetail detail(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.require(sessionId);
        ViewerRole role = access.viewerRole(user, s);
        AttendanceStatus mine = role == ViewerRole.STUDENT
                ? attendance.findById(new SessionStudentKey(s.getId(), user.id())).map(AttendanceEntity::getFinalStatus).orElse(null)
                : null;
        GroupSummary group = groups.find(s.getGroupId()).orElse(null);
        String teacherName = directory.displayNames(List.of(s.getTeacherId())).getOrDefault(s.getTeacherId(), "");
        SessionCard card = views.card(s, group, teacherName, role, mine);
        List<ChildSessionStatus> children = role == ViewerRole.PARENT ? children(user.id(), s) : List.of();
        Instant next = sessions.findFirstByGroupIdAndStatusAndStartsAtAfterOrderByStartsAt(s.getGroupId(), SessionStatus.SCHEDULED, s.getStartsAt())
                .map(LiveSessionEntity::getStartsAt).orElse(null);
        SeriesView seriesView = role == ViewerRole.TEACHER && s.getSeriesId() != null
                ? series.findById(s.getSeriesId()).map(SessionViews::series).orElse(null)
                : null;
        // le support (material) est renseigné à partir de la tâche 16 (module files)
        return new SessionDetail(card, s.getTeacherId(), s.isRemindersEnabled(), s.getStartedAt(), s.getEndedAt(), s.getHomework(),
                null, s.getSummarySentAt(), s.getAttendanceValidatedAt(), next, seriesView, children);
    }

    private List<ChildSessionStatus> children(String parentId, LiveSessionEntity s) {
        List<String> kids = access.childrenInGroup(parentId, s.getGroupId());
        Map<String, String> names = directory.displayNames(kids);
        return kids.stream().map(kid -> {
            SessionStudentKey key = new SessionStudentKey(s.getId(), kid);
            Optional<AbsenceNoticeEntity> notice = notices.findById(key);
            AttendanceStatus status = attendance.findById(key).map(AttendanceEntity::getFinalStatus).orElse(null);
            return new ChildSessionStatus(kid, names.getOrDefault(kid, ""), notice.isPresent(),
                    notice.map(AbsenceNoticeEntity::getReason).orElse(null), status);
        }).toList();
    }

    private List<LiveSessionEntity> ofGroups(List<UUID> groupIds, Instant start, Instant end) {
        if (groupIds.isEmpty()) return List.of();
        return sessions.findByGroupIdInAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt(groupIds, start, end);
    }

    private Map<UUID, AttendanceStatus> attendanceOf(String studentId, List<LiveSessionEntity> list) {
        if (list.isEmpty()) return Map.of();
        Map<UUID, AttendanceStatus> out = new HashMap<>();
        attendance.findBySessionIdInAndStudentId(list.stream().map(LiveSessionEntity::getId).toList(), studentId)
                .forEach(a -> out.put(a.getSessionId(), a.getFinalStatus()));
        return out;
    }

    /** Le premier rôle trouvé l'emporte (ordre d'appel : prof, élève, parent). */
    private static void add(Map<UUID, LiveSessionEntity> found, Map<UUID, ViewerRole> roles, List<LiveSessionEntity> list, ViewerRole role) {
        for (LiveSessionEntity s : list) {
            if (found.putIfAbsent(s.getId(), s) == null) roles.put(s.getId(), role);
        }
    }
}
```

- [ ] **Step 7: Écrire le service d'absence prévenue**

`src/main/java/tn/elearn/live/internal/AbsenceNoticeService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.AccessPolicy;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.ParentLinks;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.web.AbsenceNoticeRequest;
import tn.elearn.live.web.SessionDetail;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional
public class AbsenceNoticeService {

    private final AbsenceNoticeRepository notices;
    private final SessionAccess access;
    private final AccessPolicy groupsAccess;
    private final ParentLinks parentLinks;
    private final AgendaService agenda;
    private final Clock clock;

    AbsenceNoticeService(AbsenceNoticeRepository notices, SessionAccess access, AccessPolicy groupsAccess, ParentLinks parentLinks,
                         AgendaService agenda, Clock clock) {
        this.notices = notices;
        this.access = access;
        this.groupsAccess = groupsAccess;
        this.parentLinks = parentLinks;
        this.agenda = agenda;
        this.clock = clock;
    }

    public SessionDetail notify(CurrentUser user, UUID sessionId, AbsenceNoticeRequest request) {
        LiveSessionEntity s = checked(user, sessionId, request.childId());
        String reason = request.reason() == null || request.reason().isBlank() ? null : request.reason().trim();
        SessionStudentKey key = new SessionStudentKey(s.getId(), request.childId());
        notices.findById(key).ifPresentOrElse(n -> n.changeReason(reason),
                () -> notices.save(new AbsenceNoticeEntity(s.getId(), request.childId(), user.id(), reason, clock.instant())));
        notices.flush();
        return agenda.detail(user, sessionId);
    }

    public SessionDetail withdraw(CurrentUser user, UUID sessionId, String childId) {
        LiveSessionEntity s = checked(user, sessionId, childId);
        notices.findById(new SessionStudentKey(s.getId(), childId)).ifPresent(notices::delete);
        notices.flush();
        return agenda.detail(user, sessionId);
    }

    private LiveSessionEntity checked(CurrentUser user, UUID sessionId, String childId) {
        LiveSessionEntity s = access.require(sessionId);
        access.viewerRole(user, s); // 404 pour une personne sans lien avec la séance
        if (!parentLinks.isActiveParentOf(user.id(), childId)) throw new BusinessException(ErrorCode.NOT_PARENT_OF_STUDENT);
        if (!groupsAccess.isActiveMember(childId, s.getGroupId())) throw new BusinessException(ErrorCode.NOT_GROUP_MEMBER);
        if (s.getStatus() != SessionStatus.SCHEDULED || !clock.instant().isBefore(s.getStartsAt())) {
            throw new BusinessException(ErrorCode.ABSENCE_NOTICE_CLOSED);
        }
        return s;
    }
}
```

- [ ] **Step 8: Écrire les contrôleurs**

`src/main/java/tn/elearn/live/web/AgendaController.java` :
```java
package tn.elearn.live.web;

import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.AgendaService;

@RestController
class AgendaController {

    private final CurrentUserProvider currentUser;
    private final AgendaService agenda;

    AgendaController(CurrentUserProvider currentUser, AgendaService agenda) {
        this.currentUser = currentUser;
        this.agenda = agenda;
    }

    @GetMapping("/api/live/agenda")
    List<SessionCard> listAgenda(@RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate from,
                                 @RequestParam @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate to,
                                 @RequestParam(required = false) String childId) {
        return agenda.agenda(currentUser.get(), from, to, childId);
    }

    @GetMapping("/api/live/sessions/{sessionId}")
    SessionDetail getSession(@PathVariable UUID sessionId) {
        return agenda.detail(currentUser.get(), sessionId);
    }
}
```
`AbsenceNoticeController.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.Valid;
import java.util.UUID;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.AbsenceNoticeService;

@RestController
@RequestMapping("/api/live/sessions/{sessionId}/absence-notice")
class AbsenceNoticeController {

    private final CurrentUserProvider currentUser;
    private final AbsenceNoticeService notices;

    AbsenceNoticeController(CurrentUserProvider currentUser, AbsenceNoticeService notices) {
        this.currentUser = currentUser;
        this.notices = notices;
    }

    @PostMapping
    SessionDetail createAbsenceNotice(@PathVariable UUID sessionId, @Valid @RequestBody AbsenceNoticeRequest request) {
        return notices.notify(currentUser.get(), sessionId, request);
    }

    @DeleteMapping
    SessionDetail deleteAbsenceNotice(@PathVariable UUID sessionId, @RequestParam String childId) {
        return notices.withdraw(currentUser.get(), sessionId, childId);
    }
}
```

- [ ] **Step 9: Lancer les tests**

Run: `./mvnw -q test -Dtest='AgendaTest,AbsenceNoticeTest,PlanningTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 10: Exporter le contrat OpenAPI**

Run: `./mvnw -q test -Dtest=OpenApiExportTest`
Expected: PASS ; `openapi/openapi.json` contient `/api/live/agenda`, `/api/live/sessions/{sessionId}`, les schémas `SessionCard`, `SessionDetail` (avec `nullable: true` sur `material`, `homework`…).

- [ ] **Step 11: Point de contrôle (pas de commit)**

Fichiers créés : `V11__live_attendance.sql`, `live/internal/{SessionStudentKey,AbsenceNoticeEntity,AbsenceNoticeRepository,AttendanceEntity,AttendanceRepository,AttendanceSpanEntity,AttendanceSpanRepository,AgendaService,AbsenceNoticeService}.java`, `live/web/{AgendaController,AbsenceNoticeController,SessionDetail,SeriesView,MaterialView,ChildSessionStatus,AbsenceNoticeRequest}.java`, tests `AgendaTest`, `AbsenceNoticeTest`. Modifiés : `SessionViews.java`, `openapi/openapi.json`.

---
## Task 5: Frontend — contrat d'API, `LiveApi`, temps de Tunis, traductions et icônes

**Files:**
- Modify: `elearn-frontend/api/openapi.json`, `src/app/core/api/schema.d.ts` (régénérés)
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`
- Create: `elearn-frontend/src/app/features/live/live.api.ts`, `live.api.spec.ts`
- Create: `elearn-frontend/src/app/features/live/live-time.ts`, `live-time.spec.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `public/i18n/ar.json`
- Modify: `elearn-frontend/src/app/shared/ui/icon.component.ts`, `icon.component.spec.ts`

**Interfaces:**
- Consumes: contrat OpenAPI de la tâche 4 (`/api/live/agenda`, `/api/live/sessions/**`).
- Produces:
  - Types (`api.types.ts`) : `SessionCard`, `SessionDetail`, `SeriesView`, `MaterialView`, `ChildSessionStatus`, `CreateSessionRequest`, `UpdateSessionRequest`, `AbsenceNoticeRequest`, `SessionStatus`, `SessionMode`, `ViewerRole`, `AttendanceStatus`, `UpdateScope`.
  - `LiveApi` (`providedIn: 'root'`) : `agenda(from: string, to: string, childId?: string | null)`, `session(id)`, `create(body)`, `update(id, scope, body)`, `cancel(id, scope)`, `notifyAbsence(id, body)`, `withdrawAbsence(id, childId)` (complété par les tâches 12 et 17).
  - `live-time.ts` : `TUNIS`, `IsoDate`, `WEEKDAYS`, `Weekday`, `isoDateOf(instant)`, `timeOf(instant)`, `todayIso(now?)`, `addDays(date, n)`, `weekdayOf(date)`, `mondayOf(date)`, `weekOf(date) : IsoDate[7]`, `dayNumber(date)`, `instantFromTunis(date, time) : string`, `minutesUntil(instant, now?)`, `schoolYearEnd(date)`, `intlLocale(lang)`, `formatDate(value, lang, options)`, `longDay(value, lang)`, `formatSize(bytes, lang)`.
  - Clés i18n `live.*` (liste complète ci-dessous) et `errors.<11 codes>`.
  - Icônes : `video`, `video-off`, `mic`, `mic-off`, `map-pin`, `bell-ring`, `wifi`, `wifi-low`, `screen-share`, `screen-share-off`, `smile-plus`, `phone-off`, `message-square`, `notebook`, `notebook-pen`, `headphones`, `clipboard-check`, `file-text`, `calendar-check`, `calendar-x`, `upload`, `pencil`.

- [ ] **Step 1: Régénérer le contrat et les types**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types
```
Expected: `src/app/core/api/schema.d.ts` contient `SessionCard`, `SessionDetail`, `CreateSessionRequest`.

- [ ] **Step 2: Écrire les tests qui échouent**

`src/app/features/live/live-time.spec.ts` :
```ts
import {
  addDays, formatSize, instantFromTunis, isoDateOf, longDay, minutesUntil, mondayOf, schoolYearEnd, timeOf, weekdayOf, weekOf,
} from './live-time';

describe('live-time', () => {
  it('places a 23:30 Tunis session on its Tunis day', () => {
    expect(isoDateOf('2026-10-07T22:30:00Z')).toBe('2026-10-07');
    expect(timeOf('2026-10-07T22:30:00Z')).toBe('23:30');
    expect(isoDateOf('2026-10-07T23:30:00Z')).toBe('2026-10-08');
  });

  it('converts a Tunis date and time to an instant', () => {
    expect(instantFromTunis('2026-10-07', '23:30')).toBe('2026-10-07T22:30:00.000Z');
    expect(instantFromTunis('2026-01-15', '08:05')).toBe('2026-01-15T07:05:00.000Z');
  });

  it('computes Monday-based weeks', () => {
    expect(weekdayOf('2026-10-06')).toBe('TUESDAY');
    expect(mondayOf('2026-10-11')).toBe('2026-10-05');
    expect(weekOf('2026-10-07')).toEqual([
      '2026-10-05', '2026-10-06', '2026-10-07', '2026-10-08', '2026-10-09', '2026-10-10', '2026-10-11',
    ]);
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
  });

  it('defaults the recurrence end to June 30 of the school year', () => {
    expect(schoolYearEnd('2026-10-05')).toBe('2027-06-30');
    expect(schoolYearEnd('2027-03-01')).toBe('2027-06-30');
    expect(schoolYearEnd('2027-07-02')).toBe('2028-06-30');
  });

  it('counts minutes until an instant', () => {
    expect(minutesUntil('2026-10-06T17:00:00Z', new Date('2026-10-06T16:48:30Z'))).toBe(12);
  });

  it('formats with western digits in Arabic', () => {
    expect(longDay('2026-10-06', 'ar')).toMatch(/6/);
    expect(longDay('2026-10-06', 'fr')).toBe('mardi 6 octobre');
    expect(formatSize(2_400_000, 'fr')).toMatch(/2,4\s?Mo/);
    expect(formatSize(2_400_000, 'ar')).toMatch(/2\.4/);
  });
});
```
`src/app/features/live/live.api.spec.ts` :
```ts
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { LiveApi } from './live.api';

describe('LiveApi', () => {
  let http: HttpTestingController;
  let api: LiveApi;
  const base = 'http://localhost:8080/api/live';

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    http = TestBed.inject(HttpTestingController);
    api = TestBed.inject(LiveApi);
  });

  afterEach(() => http.verify());

  it('loads the agenda of a child', () => {
    api.agenda('2026-10-05', '2026-10-11', 'c1').subscribe();
    http.expectOne(`${base}/agenda?from=2026-10-05&to=2026-10-11&childId=c1`).flush([]);
  });

  it('loads the agenda without child', () => {
    api.agenda('2026-10-05', '2026-10-11').subscribe();
    http.expectOne(`${base}/agenda?from=2026-10-05&to=2026-10-11`).flush([]);
  });

  it('updates with a scope', () => {
    api.update('s1', 'FOLLOWING', {
      title: 'Maths', mode: 'ONLINE', location: null, durationMin: 90, remindersEnabled: true,
      startsAt: null, weekdays: null, startTime: '19:00', endsOn: null,
    }).subscribe();
    const req = http.expectOne(`${base}/sessions/s1?scope=FOLLOWING`);
    expect(req.request.method).toBe('PATCH');
    req.flush([]);
  });

  it('cancels and withdraws an absence notice', () => {
    api.cancel('s1', 'ONE').subscribe();
    expect(http.expectOne(`${base}/sessions/s1/cancel?scope=ONE`).request.method).toBe('POST');
    api.withdrawAbsence('s1', 'c1').subscribe();
    expect(http.expectOne(`${base}/sessions/s1/absence-notice?childId=c1`).request.method).toBe('DELETE');
  });
});
```
Ajouter dans `src/app/shared/ui/icon.component.spec.ts` (dans le `describe` existant, en réutilisant son mode de création du composant) :
```ts
  it('renders the live session icons', async () => {
    for (const name of ['video', 'mic-off', 'screen-share', 'phone-off', 'wifi-low'] as const) {
      const fixture = TestBed.createComponent(IconComponent);
      fixture.componentRef.setInput('name', name);
      fixture.detectChanges();
      expect((fixture.nativeElement as HTMLElement).querySelector('svg')).not.toBeNull();
    }
  });
```

- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng test --watch=false`
Expected: FAIL (`Cannot find module './live-time'`, `./live.api`, type `'video'` non assignable à `IconName`).

- [ ] **Step 4: Écrire les types**

Ajouter à la fin de `src/app/core/api/api.types.ts` :
```ts
export type SessionCard = Schemas['SessionCard'];
export type SessionDetail = Schemas['SessionDetail'];
export type SeriesView = Schemas['SeriesView'];
export type MaterialView = Schemas['MaterialView'];
export type ChildSessionStatus = Schemas['ChildSessionStatus'];
export type CreateSessionRequest = Schemas['CreateSessionRequest'];
export type UpdateSessionRequest = Schemas['UpdateSessionRequest'];
export type AbsenceNoticeRequest = Schemas['AbsenceNoticeRequest'];
export type SessionStatus = SessionCard['status'];
export type SessionMode = SessionCard['mode'];
export type ViewerRole = SessionCard['viewerRole'];
export type AttendanceStatus = NonNullable<SessionCard['attendance']>;
export type UpdateScope = 'ONE' | 'FOLLOWING';
```

- [ ] **Step 5: Écrire `live-time.ts`**

```ts
/** Dates et heures métier : toujours en Africa/Tunis, chiffres occidentaux. */
export const TUNIS = 'Africa/Tunis';
export type IsoDate = string;
export const WEEKDAYS = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'] as const;
export type Weekday = (typeof WEEKDAYS)[number];

const PARTS = new Intl.DateTimeFormat('en-GB', {
  timeZone: TUNIS, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
});

interface TunisParts {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
}

function tunisParts(instant: Date): TunisParts {
  const p = Object.fromEntries(PARTS.formatToParts(instant).map((x) => [x.type, x.value]));
  return { year: +p['year'], month: +p['month'], day: +p['day'], hour: +p['hour'] % 24, minute: +p['minute'] };
}

const pad = (n: number) => String(n).padStart(2, '0');

export function isoDateOf(instant: string | Date): IsoDate {
  const p = tunisParts(new Date(instant));
  return `${p.year}-${pad(p.month)}-${pad(p.day)}`;
}

export function timeOf(instant: string | Date): string {
  const p = tunisParts(new Date(instant));
  return `${pad(p.hour)}:${pad(p.minute)}`;
}

export function todayIso(now: Date = new Date()): IsoDate {
  return isoDateOf(now);
}

function utcNoon(date: IsoDate): Date {
  const [y, m, d] = date.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d, 12));
}

export function addDays(date: IsoDate, n: number): IsoDate {
  const t = utcNoon(date);
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
}

export function weekdayOf(date: IsoDate): Weekday {
  return WEEKDAYS[(utcNoon(date).getUTCDay() + 6) % 7];
}

export function mondayOf(date: IsoDate): IsoDate {
  return addDays(date, -WEEKDAYS.indexOf(weekdayOf(date)));
}

/** Les 7 jours (lundi → dimanche) de la semaine de `date`. */
export function weekOf(date: IsoDate): IsoDate[] {
  const monday = mondayOf(date);
  return WEEKDAYS.map((_, i) => addDays(monday, i));
}

export function dayNumber(date: IsoDate): number {
  return Number(date.slice(8, 10));
}

/** Instant ISO correspondant à une date et une heure locales de Tunis. */
export function instantFromTunis(date: IsoDate, time: string): string {
  const [y, m, d] = date.split('-').map(Number);
  const [hh, mm] = time.split(':').map(Number);
  const guess = Date.UTC(y, m - 1, d, hh, mm);
  const offset = (at: number) => {
    const p = tunisParts(new Date(at));
    return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute) - at;
  };
  const first = guess - offset(guess);
  return new Date(guess - offset(first)).toISOString();
}

export function minutesUntil(instant: string, now: Date = new Date()): number {
  return Math.ceil((new Date(instant).getTime() - now.getTime()) / 60_000);
}

/** 30 juin de l'année scolaire (juillet et août : année suivante). */
export function schoolYearEnd(date: IsoDate): IsoDate {
  const [y, m] = date.split('-').map(Number);
  return `${m >= 7 ? y + 1 : y}-06-30`;
}

export function intlLocale(lang: string): string {
  return lang === 'ar' ? 'ar-TN-u-nu-latn' : 'fr-FR';
}

/** `value` : date ISO (YYYY-MM-DD) ou instant ISO. */
export function formatDate(value: string, lang: string, options: Intl.DateTimeFormatOptions): string {
  const dateOnly = value.length === 10;
  return new Intl.DateTimeFormat(intlLocale(lang), { timeZone: dateOnly ? 'UTC' : TUNIS, ...options })
    .format(dateOnly ? utcNoon(value) : new Date(value));
}

export function longDay(value: string, lang: string): string {
  return formatDate(value, lang, { weekday: 'long', day: 'numeric', month: 'long' });
}

export function formatSize(bytes: number, lang: string): string {
  const mega = bytes >= 1_000_000;
  return new Intl.NumberFormat(intlLocale(lang), { style: 'unit', unit: mega ? 'megabyte' : 'kilobyte', maximumFractionDigits: 1 })
    .format(mega ? bytes / 1_000_000 : Math.max(1, Math.round(bytes / 1_000)));
}
```

- [ ] **Step 6: Écrire `live.api.ts`**

```ts
import { HttpClient } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';
import { environment } from '../../../environments/environment';
import {
  AbsenceNoticeRequest, CreateSessionRequest, SessionCard, SessionDetail, UpdateScope, UpdateSessionRequest,
} from '../../core/api/api.types';

@Injectable({ providedIn: 'root' })
export class LiveApi {
  private readonly http = inject(HttpClient);
  private readonly base = `${environment.apiUrl}/api/live`;

  agenda(from: string, to: string, childId?: string | null) {
    const params: Record<string, string> = { from, to };
    if (childId) params['childId'] = childId;
    return this.http.get<SessionCard[]>(`${this.base}/agenda`, { params });
  }

  session(id: string) {
    return this.http.get<SessionDetail>(`${this.base}/sessions/${id}`);
  }

  create(body: CreateSessionRequest) {
    return this.http.post<SessionCard[]>(`${this.base}/sessions`, body);
  }

  update(id: string, scope: UpdateScope, body: UpdateSessionRequest) {
    return this.http.patch<SessionCard[]>(`${this.base}/sessions/${id}`, body, { params: { scope } });
  }

  cancel(id: string, scope: UpdateScope) {
    return this.http.post<SessionCard[]>(`${this.base}/sessions/${id}/cancel`, {}, { params: { scope } });
  }

  notifyAbsence(id: string, body: AbsenceNoticeRequest) {
    return this.http.post<SessionDetail>(`${this.base}/sessions/${id}/absence-notice`, body);
  }

  withdrawAbsence(id: string, childId: string) {
    return this.http.delete<SessionDetail>(`${this.base}/sessions/${id}/absence-notice`, { params: { childId } });
  }
}
```

- [ ] **Step 7: Ajouter les icônes**

Dans `icon.component.ts`, ajouter à l'import depuis `lucide-angular` : `BellRing, CalendarCheck, CalendarX, ClipboardCheck, FileText, Headphones, MapPin, MessageSquare, Mic, MicOff, Notebook, NotebookPen, Pencil, PhoneOff, ScreenShare, ScreenShareOff, SmilePlus, Upload, Video, VideoOff, Wifi, WifiLow`, et à l'objet `ICONS` :
```ts
  video: Video, 'video-off': VideoOff, mic: Mic, 'mic-off': MicOff, 'map-pin': MapPin, 'bell-ring': BellRing, wifi: Wifi,
  'wifi-low': WifiLow, 'screen-share': ScreenShare, 'screen-share-off': ScreenShareOff, 'smile-plus': SmilePlus,
  'phone-off': PhoneOff, 'message-square': MessageSquare, notebook: Notebook, 'notebook-pen': NotebookPen,
  headphones: Headphones, 'clipboard-check': ClipboardCheck, 'file-text': FileText, 'calendar-check': CalendarCheck,
  'calendar-x': CalendarX, upload: Upload, pencil: Pencil,
```
Mettre à jour la liste d'icônes du tableau `src/app/shared/ui/README.md` (ligne « Icône ») en citant ces noms.

- [ ] **Step 8: Ajouter les traductions**

Dans `public/i18n/fr.json`, ajouter la clé racine `live` :
```json
"live": {
  "nav": { "agenda": "Agenda" },
  "days": { "MONDAY": "Lun", "TUESDAY": "Mar", "WEDNESDAY": "Mer", "THURSDAY": "Jeu", "FRIDAY": "Ven", "SATURDAY": "Sam", "SUNDAY": "Dim" },
  "daysLong": { "MONDAY": "Lundi", "TUESDAY": "Mardi", "WEDNESDAY": "Mercredi", "THURSDAY": "Jeudi", "FRIDAY": "Vendredi", "SATURDAY": "Samedi", "SUNDAY": "Dimanche" },
  "status": { "SCHEDULED": "À venir", "LIVE": "En direct", "ENDED": "Terminée", "CANCELLED": "Annulée", "now": "Maintenant", "liveNow": "Ça commence !", "soon": "Commence dans {{m}} min" },
  "mode": { "ONLINE": "En ligne", "IN_PERSON": "En présentiel", "onlineHint": "Lien eLearn automatique", "inPersonHint": "Adresse envoyée aux parents" },
  "attendance": { "label": "Statut", "PRESENT": "À l’heure", "LATE": "En retard", "ABSENT": "Absence", "EXCUSED": "Excusé" },
  "actions": { "start": "Démarrer la séance", "join": "Rejoindre", "rollCall": "Faire l’appel", "edit": "Modifier", "cancel": "Annuler la séance", "open": "Voir la séance" },
  "agenda": {
    "title": "Agenda", "hello": "Bonjour {{name}}", "helloKid": "Salut {{name}} !", "planShort": "Séance", "planLong": "Planifier une séance",
    "weekOf": "Semaine du {{date}}", "prevWeek": "Semaine précédente", "nextWeek": "Semaine suivante", "today": "Aujourd’hui", "dayList": "Séances du {{date}}",
    "emptyTitle": "Aucune séance ce jour-là", "emptyTeacher": "Planifiez une séance : vos élèves la verront dans leur agenda.", "emptyOther": "Rien de prévu ce jour-là.",
    "childTabs": "Enfant suivi", "noChildren": "Ajoutez ou liez un enfant pour voir son agenda.",
    "presenceMonth": "Présence de {{name}} ce mois-ci", "presenceNone": "Pas encore de séance terminée ce mois-ci.",
    "kidJoin": "Entrer dans la classe", "kidWith": "avec {{name}}", "kidNext": "Prochaine séance", "kidNone": "Pas de séance prévue cette semaine.", "kidWhen": "{{day}} à {{time}}",
    "pushEnable": "Activer les rappels", "pushOn": "Rappels activés sur cet appareil",
    "pushUnsupported": "Les rappels ne sont pas disponibles sur cet appareil (sur iPhone, installez d’abord l’application sur l’écran d’accueil). Le bandeau « En direct » vous prévient quand eLearn est ouvert.",
    "pushDenied": "Les notifications sont bloquées pour eLearn dans votre navigateur. Le bandeau « En direct » vous prévient quand eLearn est ouvert.",
    "pushError": "Impossible d’activer les rappels. Réessayez."
  },
  "plan": {
    "titleNew": "Planifier une séance", "titleEdit": "Modifier la séance", "group": "Groupe", "noGroups": "Créez d’abord un groupe pour planifier une séance.",
    "sessionTitle": "Titre", "sessionTitleHint": "Ex. Chapitre 4 · Second degré", "date": "Date", "from": "Début", "duration": "Durée", "durationValue": "{{n}} min",
    "freeHint": "Offre gratuite : la salle se ferme après {{max}} min.", "repeat": "Répétition", "once": "Une fois", "weekly": "Chaque semaine", "days": "Jours",
    "until": "Répéter jusqu’au", "weeklyHint": "Chaque semaine jusqu’au {{date}}. Pendant les vacances, annulez les séances concernées.",
    "where": "Lieu", "address": "Adresse", "remind": "Rappel aux élèves et parents", "remindHint": "Notification 30 min avant, et au début",
    "submit": "Planifier", "save": "Enregistrer", "planned": "Séance planifiée", "saved": "Séance modifiée",
    "scopeTitle": "Séance récurrente", "scopeText": "Appliquer ce changement à :", "scopeOne": "Cette séance seulement", "scopeFollowing": "Cette séance et les suivantes", "scopeConfirm": "Continuer",
    "cancelTitle": "Annuler la séance ?", "cancelText": "Les élèves la verront comme annulée dans leur agenda.", "cancelConfirm": "Annuler la séance", "cancelKeep": "Garder", "cancelled": "Séance annulée"
  },
  "detail": {
    "with": "Avec {{name}}", "myAttendance": "Ma présence", "childAttendance": "Présence de {{name}}", "homework": "Devoir", "material": "Support", "download": "Télécharger", "pdfSize": "PDF · {{size}}",
    "excuse": "Prévenir d’une absence", "excuseTitle": "Prévenir d’une absence de {{name}}", "excuseReason": "Motif (facultatif)", "excuseSend": "Envoyer au prof",
    "excused": "Absence signalée", "excuseWithdraw": "Annuler le signalement", "excuseSent": "Le prof est prévenu", "excuseWithdrawn": "Signalement annulé",
    "cancelledText": "Cette séance a été annulée.", "next": "Prochaine séance : {{date}}", "attendancePending": "Présence pas encore relevée", "summary": "Résumé", "attendance": "Présence"
  },
  "lobby": {
    "title": "Démarrer la séance", "today": "Aujourd’hui", "waiting_one": "{{count}} élève attend déjà", "waiting_other": "{{count}} élèves attendent déjà",
    "waitingNone": "Aucun élève en salle d’attente pour l’instant", "checklist": "Vérifications", "mic": "Micro", "cam": "Caméra", "network": "Connexion", "waitingRoom": "Salle d’attente",
    "ok": "OK", "good": "Bonne", "weak": "Faible", "enabled": "Activée", "blocked": "Bloqué", "checking": "Vérification…",
    "support": "Support à partager", "noSupport": "Aucun support : vous pourrez en ajouter un dans le résumé.",
    "startNow": "Démarrer maintenant", "startHint": "Les élèves en attente entrent automatiquement.", "notOpen": "La salle ouvre 15 min avant le début.",
    "inPerson": "Séance en présentiel : pas de salle en ligne.", "rejoin": "Revenir dans la séance"
  },
  "prejoin": {
    "title": "Prêt(e) à rejoindre ?", "titleKid": "Tu es prêt ?", "camPreview": "aperçu caméra", "mic": "Micro", "cam": "Caméra", "saver": "Économie de données",
    "saverHint": "Vidéos des autres coupées, son et écran du prof gardés. Environ 4 fois moins de 4G.", "joinNow": "Rejoindre la séance", "waitingRoom": "Entrer en salle d’attente",
    "deniedTitle": "Caméra ou micro bloqué", "deniedText": "Autorisez l’accès dans les réglages du navigateur puis réessayez. Vous pouvez aussi entrer sans caméra ni micro.", "retry": "Réessayer"
  },
  "waiting": {
    "title": "Le prof va bientôt commencer", "text": "Tu es dans la salle d’attente. Tu entreras dès que {{name}} démarre.", "startsAt": "Début prévu à {{time}}",
    "meanwhile": "En attendant", "tipNotebook": "Prépare ton cahier et un stylo", "tipHeadphones": "Mets des écouteurs si tu peux", "tipMic": "Ton micro sera coupé en entrant",
    "leave": "Quitter la salle d’attente"
  },
  "room": {
    "network": "Réseau", "netGood": "Bon", "netWeak": "Faible", "weakMsg": "Connexion faible : les vidéos sont coupées pour garder le son et l’écran du prof.",
    "reconnecting": "Reconnexion…", "freeWarn": "Offre gratuite : la séance se termine dans 5 min.", "youShare": "Vous partagez votre écran", "shares": "{{name}} partage son écran",
    "stopShare": "Arrêter", "mic": "Micro", "cam": "Caméra", "share": "Partager", "people": "Élèves", "hand": "Main", "react": "Réagir", "chat": "Chat", "end": "Terminer", "leave": "Quitter",
    "participants": "Participants ({{count}})", "muteAll": "Tout couper", "mute": "Couper le micro de {{name}}", "remove": "Retirer {{name}}",
    "removeTitle": "Retirer {{name}} de la séance ?", "removeText": "Sa connexion à la salle sera coupée.", "removeConfirm": "Retirer", "me": "Moi", "handRaised": "Main levée",
    "chatTitle": "Messages de la séance", "chatPlaceholder": "Écrire un message…", "send": "Envoyer", "close": "Fermer", "chatEmpty": "Aucun message pour l’instant.",
    "endTitle": "Terminer la séance pour tous ?",
    "endText_one": "{{count}} élève sera déconnecté. Vous pourrez vérifier la présence juste après.",
    "endText_other": "Les {{count}} élèves seront déconnectés. Vous pourrez vérifier la présence juste après.",
    "cancel": "Annuler", "toastShare": "Partage d’écran lancé", "toastHand": "Main levée, le prof est prévenu", "toastHandDown": "Main baissée",
    "toastMuted": "Tous les micros sont coupés", "toastRemoved": "Participant retiré", "removedMsg": "Le prof vous a retiré de la séance.", "reaction": "Réaction {{e}}",
    "connecting": "Connexion à la salle…", "error": "Impossible de rejoindre la salle."
  },
  "attendanceSheet": {
    "title": "Présence", "subtitle": "{{title}} · {{date}}",
    "auto": "Pré-remplie automatiquement : à l’heure si connecté 10 min ou plus, en retard après {{time}}. Vous pouvez corriger.",
    "autoInPerson": "Séance en présentiel : indiquez qui était là.",
    "short": { "PRESENT": "P", "LATE": "R", "ABSENT": "A" },
    "counters": { "PRESENT": "À l’heure", "LATE": "Retards", "ABSENT": "Absences", "EXCUSED": "Excusés" },
    "joinedAt": "Connexion à {{time}}", "never": "Pas de connexion", "excusedBy": "Absence signalée par le parent",
    "notify": "Prévenir les parents des absents", "notifyDetail_one": "{{count}} parent recevra une notification", "notifyDetail_other": "{{count}} parents recevront une notification",
    "save": "Enregistrer la présence", "saved": "Présence enregistrée", "validatedOn": "Présence enregistrée le {{date}}", "empty": "Aucun élève dans ce groupe."
  },
  "summary": {
    "title": "Séance terminée", "duration": "Durée", "durationValue": "{{h}} h {{m}}", "durationMinutes": "{{m}} min", "present": "Présents",
    "attCheck": "Présence à vérifier", "attCheckText": "Pré-remplie : {{present}} à l’heure, {{late}} en retard, {{absent}} absents. Un coup d’œil avant d’enregistrer.",
    "attDone": "Présence enregistrée", "check": "Vérifier", "material": "Support partagé", "upload": "Ajouter un PDF", "uploading": "Envoi… {{p}} %", "replace": "Remplacer",
    "pdfOnly": "PDF uniquement, 20 Mo maximum", "homework": "Devoir", "homeworkPlaceholder": "Ex. Exercices 4 à 7 page 52, pour jeudi.",
    "next": "Prochaine séance : {{date}}", "noNext": "Aucune autre séance planifiée", "sendClose": "Envoyer le résumé et fermer", "sent": "Résumé envoyé au groupe", "sentToGroup": "Envoyé au groupe"
  },
  "ended": { "title": "Séance terminée", "fromProf": "Partagé par {{name}}", "noSummary": "Le prof n’a pas encore envoyé le résumé.", "backAgenda": "Retour à l’agenda" },
  "banner": { "live": "En direct · {{title}}", "join": "Rejoindre", "start": "Démarrer", "next": "Prochaine séance", "nextAt": "{{date}} à {{time}}" },
  "loadError": "Impossible de charger la séance."
}
```
et, dans l'objet `errors` existant :
```json
"SESSION_NOT_OPEN_YET": "La salle n’est pas encore ouverte.",
"SESSION_ENDED": "La séance est terminée.",
"SESSION_CANCELLED": "La séance a été annulée.",
"SESSION_NOT_LIVE": "La séance n’est pas en cours.",
"NOT_GROUP_MEMBER": "Cet élève n’est pas membre actif du groupe.",
"IN_PERSON_SESSION": "Séance en présentiel : pas de salle en ligne.",
"RECURRENCE_TOO_LONG": "Répétition trop longue : 1 an et 200 séances au maximum.",
"FILE_TOO_LARGE": "Fichier trop lourd : 20 Mo au maximum.",
"FILE_TYPE_NOT_ALLOWED": "Seuls les fichiers PDF sont acceptés.",
"FILE_NOT_READY": "Le fichier n’est pas encore prêt. Réessayez.",
"ABSENCE_NOTICE_CLOSED": "Il est trop tard pour prévenir d’une absence."
```
Dans `public/i18n/ar.json`, la même structure :
```json
"live": {
  "nav": { "agenda": "الجدول" },
  "days": { "MONDAY": "إث", "TUESDAY": "ثل", "WEDNESDAY": "أر", "THURSDAY": "خم", "FRIDAY": "جم", "SATURDAY": "سب", "SUNDAY": "أح" },
  "daysLong": { "MONDAY": "الإثنين", "TUESDAY": "الثلاثاء", "WEDNESDAY": "الأربعاء", "THURSDAY": "الخميس", "FRIDAY": "الجمعة", "SATURDAY": "السبت", "SUNDAY": "الأحد" },
  "status": { "SCHEDULED": "قادمة", "LIVE": "مباشر", "ENDED": "انتهت", "CANCELLED": "أُلغيت", "now": "الآن", "liveNow": "بدأت الحصّة!", "soon": "تبدأ بعد {{m}} دقيقة" },
  "mode": { "ONLINE": "عن بعد", "IN_PERSON": "حضوري", "onlineHint": "رابط eLearn تلقائي", "inPersonHint": "يُرسل العنوان إلى الأولياء" },
  "attendance": { "label": "الحالة", "PRESENT": "في الموعد", "LATE": "تأخّر", "ABSENT": "غياب", "EXCUSED": "غياب مبرَّر" },
  "actions": { "start": "بدء الحصّة", "join": "انضمام", "rollCall": "تسجيل الحضور", "edit": "تعديل", "cancel": "إلغاء الحصّة", "open": "عرض الحصّة" },
  "agenda": {
    "title": "الجدول", "hello": "مرحبًا {{name}}", "helloKid": "أهلًا {{name}}!", "planShort": "حصّة", "planLong": "برمجة حصّة",
    "weekOf": "أسبوع {{date}}", "prevWeek": "الأسبوع السابق", "nextWeek": "الأسبوع التالي", "today": "اليوم", "dayList": "حصص {{date}}",
    "emptyTitle": "لا توجد حصص في هذا اليوم", "emptyTeacher": "برمج حصّة: سيراها تلاميذك في جدولهم.", "emptyOther": "لا شيء مبرمج في هذا اليوم.",
    "childTabs": "الطفل المتابَع", "noChildren": "أضف طفلًا أو اربط حسابه لرؤية جدوله.",
    "presenceMonth": "حضور {{name}} هذا الشهر", "presenceNone": "لا توجد حصّة منتهية هذا الشهر بعد.",
    "kidJoin": "ادخل إلى القسم", "kidWith": "مع {{name}}", "kidNext": "الحصّة القادمة", "kidNone": "لا توجد حصّة مبرمجة هذا الأسبوع.", "kidWhen": "{{day}} على الساعة {{time}}",
    "pushEnable": "تفعيل التذكيرات", "pushOn": "التذكيرات مفعّلة على هذا الجهاز",
    "pushUnsupported": "التذكيرات غير متاحة على هذا الجهاز (على آيفون، ثبّت التطبيق أوّلًا على الشاشة الرئيسية). يُعلمك شريط «مباشر» عندما يكون eLearn مفتوحًا.",
    "pushDenied": "الإشعارات محظورة لـ eLearn في متصفّحك. يُعلمك شريط «مباشر» عندما يكون eLearn مفتوحًا.",
    "pushError": "تعذّر تفعيل التذكيرات. أعد المحاولة."
  },
  "plan": {
    "titleNew": "برمجة حصّة", "titleEdit": "تعديل الحصّة", "group": "المجموعة", "noGroups": "أنشئ مجموعة أوّلًا لبرمجة حصّة.",
    "sessionTitle": "العنوان", "sessionTitleHint": "مثال: الفصل 4 · الدرجة الثانية", "date": "التاريخ", "from": "البداية", "duration": "المدّة", "durationValue": "{{n}} دقيقة",
    "freeHint": "العرض المجاني: تُغلق القاعة بعد {{max}} دقيقة.", "repeat": "التكرار", "once": "مرّة واحدة", "weekly": "كلّ أسبوع", "days": "الأيام",
    "until": "التكرار حتى", "weeklyHint": "كلّ أسبوع حتى {{date}}. خلال العطل، ألغِ الحصص المعنيّة.",
    "where": "المكان", "address": "العنوان", "remind": "تذكير للتلاميذ والأولياء", "remindHint": "إشعار قبل 30 دقيقة، وعند البداية",
    "submit": "برمجة", "save": "حفظ", "planned": "تمّت برمجة الحصّة", "saved": "تمّ تعديل الحصّة",
    "scopeTitle": "حصّة متكرّرة", "scopeText": "تطبيق هذا التغيير على:", "scopeOne": "هذه الحصّة فقط", "scopeFollowing": "هذه الحصّة والحصص التالية", "scopeConfirm": "متابعة",
    "cancelTitle": "إلغاء الحصّة؟", "cancelText": "سيراها التلاميذ ملغاة في جدولهم.", "cancelConfirm": "إلغاء الحصّة", "cancelKeep": "إبقاء", "cancelled": "تمّ إلغاء الحصّة"
  },
  "detail": {
    "with": "مع {{name}}", "myAttendance": "حضوري", "childAttendance": "حضور {{name}}", "homework": "الواجب", "material": "المحتوى", "download": "تحميل", "pdfSize": "PDF · {{size}}",
    "excuse": "الإعلام بغياب", "excuseTitle": "الإعلام بغياب {{name}}", "excuseReason": "السبب (اختياري)", "excuseSend": "إرسال إلى الأستاذ",
    "excused": "تمّ الإعلام بالغياب", "excuseWithdraw": "إلغاء الإعلام", "excuseSent": "تمّ إعلام الأستاذ", "excuseWithdrawn": "تمّ إلغاء الإعلام",
    "cancelledText": "أُلغيت هذه الحصّة.", "next": "الحصّة القادمة: {{date}}", "attendancePending": "لم يُسجَّل الحضور بعد", "summary": "الملخّص", "attendance": "الحضور"
  },
  "lobby": {
    "title": "بدء الحصّة", "today": "اليوم",
    "waiting_one": "تلميذ واحد في الانتظار", "waiting_two": "تلميذان في الانتظار", "waiting_few": "{{count}} تلاميذ في الانتظار",
    "waiting_many": "{{count}} تلميذًا في الانتظار", "waiting_other": "{{count}} تلميذ في الانتظار",
    "waitingNone": "لا يوجد تلاميذ في قاعة الانتظار حاليًا", "checklist": "التحقّقات", "mic": "الميكروفون", "cam": "الكاميرا", "network": "الاتّصال", "waitingRoom": "قاعة الانتظار",
    "ok": "جيّد", "good": "جيّد", "weak": "ضعيف", "enabled": "مفعّلة", "blocked": "محظور", "checking": "جارٍ التحقّق…",
    "support": "محتوى للمشاركة", "noSupport": "لا يوجد محتوى: يمكنك إضافته في الملخّص.",
    "startNow": "البدء الآن", "startHint": "يدخل التلاميذ المنتظرون تلقائيًا.", "notOpen": "تُفتح القاعة قبل 15 دقيقة من البداية.",
    "inPerson": "حصّة حضورية: لا توجد قاعة عن بعد.", "rejoin": "العودة إلى الحصّة"
  },
  "prejoin": {
    "title": "مستعدّ(ة) للانضمام؟", "titleKid": "هل أنت مستعدّ؟", "camPreview": "معاينة الكاميرا", "mic": "الميكروفون", "cam": "الكاميرا", "saver": "توفير البيانات",
    "saverHint": "تُقطع فيديوهات الآخرين ويبقى الصوت وشاشة الأستاذ. استهلاك 4G أقلّ بأربع مرّات تقريبًا.", "joinNow": "الانضمام إلى الحصّة", "waitingRoom": "الدخول إلى قاعة الانتظار",
    "deniedTitle": "الكاميرا أو الميكروفون محظور", "deniedText": "اسمح بالوصول من إعدادات المتصفّح ثمّ أعد المحاولة. يمكنك أيضًا الدخول دون كاميرا ولا ميكروفون.", "retry": "إعادة المحاولة"
  },
  "waiting": {
    "title": "سيبدأ الأستاذ قريبًا", "text": "أنت في قاعة الانتظار. ستدخل بمجرّد أن يبدأ {{name}}.", "startsAt": "البداية المتوقّعة على الساعة {{time}}",
    "meanwhile": "في الأثناء", "tipNotebook": "حضّر كرّاسك وقلمًا", "tipHeadphones": "ضع سمّاعات إن أمكن", "tipMic": "سيكون ميكروفونك مغلقًا عند الدخول",
    "leave": "مغادرة قاعة الانتظار"
  },
  "room": {
    "network": "الشبكة", "netGood": "جيّدة", "netWeak": "ضعيفة", "weakMsg": "اتّصال ضعيف: أُوقفت الفيديوهات للحفاظ على الصوت وشاشة الأستاذ.",
    "reconnecting": "جارٍ إعادة الاتّصال…", "freeWarn": "العرض المجاني: تنتهي الحصّة بعد 5 دقائق.", "youShare": "أنت تشارك شاشتك", "shares": "شاشة {{name}} معروضة الآن",
    "stopShare": "إيقاف", "mic": "ميكروفون", "cam": "كاميرا", "share": "مشاركة", "people": "التلاميذ", "hand": "يد", "react": "تفاعل", "chat": "دردشة", "end": "إنهاء", "leave": "مغادرة",
    "participants": "المشاركون ({{count}})", "muteAll": "كتم الجميع", "mute": "كتم ميكروفون {{name}}", "remove": "إخراج {{name}}",
    "removeTitle": "إخراج {{name}} من الحصّة؟", "removeText": "سيُقطع الاتّصال بالقاعة.", "removeConfirm": "إخراج", "me": "أنا", "handRaised": "يد مرفوعة",
    "chatTitle": "رسائل الحصّة", "chatPlaceholder": "اكتب رسالة…", "send": "إرسال", "close": "إغلاق", "chatEmpty": "لا توجد رسائل بعد.",
    "endTitle": "إنهاء الحصّة للجميع؟",
    "endText_one": "سيُفصل تلميذ واحد. يمكنك التحقّق من الحضور مباشرة بعد ذلك.",
    "endText_two": "سيُفصل التلميذان. يمكنك التحقّق من الحضور مباشرة بعد ذلك.",
    "endText_few": "سيُفصل {{count}} تلاميذ. يمكنك التحقّق من الحضور مباشرة بعد ذلك.",
    "endText_many": "سيُفصل {{count}} تلميذًا. يمكنك التحقّق من الحضور مباشرة بعد ذلك.",
    "endText_other": "سيُفصل {{count}} تلميذ. يمكنك التحقّق من الحضور مباشرة بعد ذلك.",
    "cancel": "إلغاء", "toastShare": "بدأت مشاركة الشاشة", "toastHand": "رفعت يدك، الأستاذ على علم", "toastHandDown": "أنزلت يدك",
    "toastMuted": "تمّ إغلاق كلّ الميكروفونات", "toastRemoved": "تمّ إخراج المشارك", "removedMsg": "أخرجك الأستاذ من الحصّة.", "reaction": "تفاعل {{e}}",
    "connecting": "جارٍ الاتّصال بالقاعة…", "error": "تعذّر الانضمام إلى القاعة."
  },
  "attendanceSheet": {
    "title": "الحضور", "subtitle": "{{title}} · {{date}}",
    "auto": "معبّأ تلقائيًا: في الموعد إن اتّصل 10 دقائق أو أكثر، ومتأخّر بعد {{time}}. يمكنك التصحيح.",
    "autoInPerson": "حصّة حضورية: حدّد من كان حاضرًا.",
    "short": { "PRESENT": "ح", "LATE": "ت", "ABSENT": "غ" },
    "counters": { "PRESENT": "في الموعد", "LATE": "متأخّرون", "ABSENT": "غائبون", "EXCUSED": "مبرَّر" },
    "joinedAt": "اتّصال على {{time}}", "never": "لا اتّصال", "excusedBy": "غياب أعلم به الوليّ",
    "notify": "إعلام أولياء الغائبين",
    "notifyDetail_one": "سيتلقّى وليّ واحد إشعارًا", "notifyDetail_two": "سيتلقّى وليّان إشعارًا", "notifyDetail_few": "سيتلقّى {{count}} أولياء إشعارًا",
    "notifyDetail_many": "سيتلقّى {{count}} وليًّا إشعارًا", "notifyDetail_other": "سيتلقّى {{count}} وليّ إشعارًا",
    "save": "حفظ الحضور", "saved": "تمّ حفظ الحضور", "validatedOn": "تمّ حفظ الحضور يوم {{date}}", "empty": "لا يوجد تلاميذ في هذه المجموعة."
  },
  "summary": {
    "title": "انتهت الحصّة", "duration": "المدّة", "durationValue": "{{h}} س {{m}} د", "durationMinutes": "{{m}} دقيقة", "present": "حاضرون",
    "attCheck": "الحضور للتحقّق", "attCheckText": "معبّأ مسبقًا: {{present}} في الموعد، {{late}} متأخّر، {{absent}} غائب. نظرة سريعة قبل الحفظ.",
    "attDone": "تمّ حفظ الحضور", "check": "تحقّق", "material": "المحتوى المشارَك", "upload": "إضافة ملف PDF", "uploading": "جارٍ الإرسال… {{p}} %", "replace": "تغيير",
    "pdfOnly": "ملفات PDF فقط، 20 ميغابايت كحدّ أقصى", "homework": "الواجب", "homeworkPlaceholder": "مثال: التمارين من 4 إلى 7 صفحة 52، ليوم الخميس.",
    "next": "الحصّة القادمة: {{date}}", "noNext": "لا توجد حصّة أخرى مبرمجة", "sendClose": "إرسال الملخّص والإغلاق", "sent": "تمّ إرسال الملخّص إلى المجموعة", "sentToGroup": "أُرسل إلى المجموعة"
  },
  "ended": { "title": "انتهت الحصّة", "fromProf": "شاركه {{name}}", "noSummary": "لم يرسل الأستاذ الملخّص بعد.", "backAgenda": "العودة إلى الجدول" },
  "banner": { "live": "مباشر · {{title}}", "join": "انضمام", "start": "بدء", "next": "الحصّة القادمة", "nextAt": "{{date}} على الساعة {{time}}" },
  "loadError": "تعذّر تحميل الحصّة."
}
```
et dans `errors` :
```json
"SESSION_NOT_OPEN_YET": "القاعة لم تُفتح بعد.",
"SESSION_ENDED": "انتهت الحصّة.",
"SESSION_CANCELLED": "أُلغيت الحصّة.",
"SESSION_NOT_LIVE": "الحصّة ليست جارية.",
"NOT_GROUP_MEMBER": "هذا التلميذ ليس عضوًا نشطًا في المجموعة.",
"IN_PERSON_SESSION": "حصّة حضورية: لا توجد قاعة عن بعد.",
"RECURRENCE_TOO_LONG": "تكرار طويل جدًا: سنة واحدة و200 حصّة كحدّ أقصى.",
"FILE_TOO_LARGE": "الملف كبير جدًا: 20 ميغابايت كحدّ أقصى.",
"FILE_TYPE_NOT_ALLOWED": "تُقبل ملفات PDF فقط.",
"FILE_NOT_READY": "الملف ليس جاهزًا بعد. أعد المحاولة.",
"ABSENCE_NOTICE_CLOSED": "فات الأوان للإعلام بالغياب."
```

- [ ] **Step 9: Vérifier la parité des clés FR/AR**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && node -e '
const fr=require("./public/i18n/fr.json"), ar=require("./public/i18n/ar.json");
const keys=(o,p="")=>Object.entries(o).flatMap(([k,v])=>typeof v==="object"?keys(v,p+k+"."):[p+k]);
const base=k=>k.replace(/_(one|two|few|many|other)$/,"");
const f=new Set(keys(fr.live).map(base)), a=new Set(keys(ar.live).map(base));
const miss=[...f].filter(k=>!a.has(k)).concat([...a].filter(k=>!f.has(k)));
const codes=["SESSION_NOT_OPEN_YET","SESSION_ENDED","SESSION_CANCELLED","SESSION_NOT_LIVE","NOT_GROUP_MEMBER","IN_PERSON_SESSION","RECURRENCE_TOO_LONG","FILE_TOO_LARGE","FILE_TYPE_NOT_ALLOWED","FILE_NOT_READY","ABSENCE_NOTICE_CLOSED"];
const err=codes.filter(c=>!fr.errors[c]||!ar.errors[c]);
if(miss.length||err.length){console.error(miss,err);process.exit(1)} console.log("i18n OK");'
```
Expected: `i18n OK`.

- [ ] **Step 10: Lancer les tests**

Run: `npx ng test --watch=false`
Expected: PASS (dont `live-time.spec.ts`, `live.api.spec.ts`, `icon.component.spec.ts`).

- [ ] **Step 11: Point de contrôle (pas de commit)**

Fichiers : `api/openapi.json`, `src/app/core/api/schema.d.ts`, `api.types.ts`, `public/i18n/fr.json`, `public/i18n/ar.json`, `shared/ui/icon.component.ts`, `icon.component.spec.ts`, `shared/ui/README.md` (modifiés) ; `features/live/{live.api.ts,live.api.spec.ts,live-time.ts,live-time.spec.ts}` (créés).

---
## Task 6: Frontend — agenda (mobile, grille desktop du prof, parent, primaire) et navigation

**Files:**
- Create: `elearn-frontend/src/app/features/live/session-labels.ts`, `session-labels.spec.ts`, `live-fixtures.ts`
- Create: `elearn-frontend/src/app/features/live/week-strip.component.ts`, `week-grid.component.ts`, `session-row.component.ts`
- Create: `elearn-frontend/src/app/features/live/agenda.page.ts`, `agenda.page.spec.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`, `src/app/app.ts`
- Modify: `elearn-frontend/src/app/features/student/student-bottom-nav.component.ts`, `student-bottom-nav.component.spec.ts`

**Interfaces:**
- Consumes: `LiveApi.agenda`, `live-time.ts`, types `SessionCard`, `ChildSummary` ; `ParentApi.children()` ; `SessionStore.me()/roles()` ; `ShellLayout.desktop()` ; `LanguageService.lang()` ; `toneOf`, `subjectStyle` (`features/student/student-tone.ts`) ; `errorCode` ; composants `shared/ui`.
- Produces:
  - `session-labels.ts` : `TEACHER_EARLY_MIN = 15`, `STUDENT_EARLY_MIN = 10`, `DEFAULT_COLOR = '#19779E'`, `type CtaKind = 'start' | 'join' | 'rollCall'`, `ctaFor(s: SessionCard, now: Date): CtaKind | null`, `ctaLink(s: SessionCard, kind: CtaKind): string[]`, `soonMinutes(s, now): number | null`, `attendanceTone(status: AttendanceStatus): BadgeTone`.
  - `<app-week-strip [days] [selected] [marked] (picked)>` (testids `week-strip`, `week-day-<YYYY-MM-DD>`).
  - `<app-session-row [session] [now]>` (testids `agenda-row` avec `data-session-id`, `agenda-open`, `agenda-cta`, `agenda-live`, `agenda-attendance`).
  - `<app-week-grid [days] [sessions] [today]>` (testids `week-grid`, `grid-block`).
  - `AgendaPage` sur `/agenda?date=YYYY-MM-DD` (testids `agenda-plan`, `agenda-prev`, `agenda-next`, `agenda-child-<id>`, `agenda-kid`, `agenda-kid-join`, `agenda-presence`, `agenda-error`) ; la tâche 20 y ajoute `<app-push-toggle>` (`push-enable`).
  - Lien de navigation « Agenda » (`/agenda`, icône `calendar`) pour TEACHER, STUDENT, PARENT ; 4ᵉ onglet de la navigation du bas élève.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/app/features/live/live-fixtures.ts` (données de test partagées ; fichier ordinaire, **pas** un `.spec.ts`, pour ne pas ré-enregistrer les tests d'un autre fichier en l'important) :
```ts
import { SessionCard } from '../../core/api/api.types';

export function card(over: Partial<SessionCard> = {}): SessionCard {
  return {
    id: 's1', seriesId: null, groupId: 'g1', groupName: 'Maths 9e · Groupe A', groupColor: '#19779E', title: 'Maths',
    mode: 'ONLINE', location: null, startsAt: '2026-10-06T17:00:00Z', endsAt: '2026-10-06T18:30:00Z', durationMin: 90,
    status: 'SCHEDULED', teacherName: 'Sami Ben Ali', viewerRole: 'TEACHER', attendance: null, ...over,
  };
}
```

`src/app/features/live/session-labels.spec.ts` :
```ts
import { attendanceTone, ctaFor, ctaLink, soonMinutes } from './session-labels';
import { card } from './live-fixtures';

describe('session-labels', () => {
  const at = (iso: string) => new Date(iso);

  it('lets the teacher start from 15 minutes before', () => {
    expect(ctaFor(card(), at('2026-10-06T16:44:00Z'))).toBeNull();
    expect(ctaFor(card(), at('2026-10-06T16:46:00Z'))).toBe('start');
    expect(ctaFor(card({ status: 'LIVE' }), at('2026-10-06T17:20:00Z'))).toBe('join');
    expect(ctaFor(card(), at('2026-10-06T18:31:00Z'))).toBeNull();
  });

  it('lets the student join from 10 minutes before', () => {
    const s = card({ viewerRole: 'STUDENT' });
    expect(ctaFor(s, at('2026-10-06T16:49:00Z'))).toBeNull();
    expect(ctaFor(s, at('2026-10-06T16:51:00Z'))).toBe('join');
    expect(ctaLink(s, 'join')).toEqual(['/sessions', 's1', 'lobby']);
  });

  it('offers roll call for an in-person session that started', () => {
    const s = card({ mode: 'IN_PERSON', location: 'Sfax' });
    expect(ctaFor(s, at('2026-10-06T16:59:00Z'))).toBeNull();
    expect(ctaFor(s, at('2026-10-06T17:01:00Z'))).toBe('rollCall');
    expect(ctaLink(s, 'rollCall')).toEqual(['/sessions', 's1', 'attendance']);
  });

  it('never offers an action to parents or on cancelled sessions', () => {
    expect(ctaFor(card({ viewerRole: 'PARENT', status: 'LIVE' }), at('2026-10-06T17:10:00Z'))).toBeNull();
    expect(ctaFor(card({ status: 'CANCELLED' }), at('2026-10-06T16:55:00Z'))).toBeNull();
  });

  it('shows "starts in" within the hour and maps attendance tones', () => {
    expect(soonMinutes(card(), at('2026-10-06T16:48:00Z'))).toBe(12);
    expect(soonMinutes(card(), at('2026-10-06T15:00:00Z'))).toBeNull();
    expect(attendanceTone('PRESENT')).toBe('member');
    expect(attendanceTone('ABSENT')).toBe('expired');
  });
});
```

`src/app/features/live/agenda.page.spec.ts` :
```ts
import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of } from 'rxjs';
import { all, click, el, settle, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { ShellLayout } from '../../core/layout/shell-layout';
import { SessionStore } from '../../core/session/session.store';
import { ParentApi } from '../parent/parent.api';
import { AgendaPage } from './agenda.page';
import { LiveApi } from './live.api';
import { card } from './live-fixtures';

describe('AgendaPage', () => {
  const me = signal<{ displayName: string; studentSchoolLevel: string | null }>({ displayName: 'Sami Ben Ali', studentSchoolLevel: null });
  const roles = signal<string[]>(['TEACHER']);
  const desktop = signal(false);
  let api: { agenda: ReturnType<typeof vi.fn> };
  let parentApi: { children: ReturnType<typeof vi.fn> };

  const today = card({ id: 's1', startsAt: '2026-10-06T17:00:00Z', endsAt: '2026-10-06T18:30:00Z' });
  const thursday = card({ id: 's2', title: 'Physique', startsAt: '2026-10-08T17:00:00Z', endsAt: '2026-10-08T18:30:00Z' });

  async function render() {
    const fixture = TestBed.createComponent(AgendaPage);
    await settle(fixture);
    return fixture;
  }

  beforeEach(async () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-10-06T16:50:00Z')); // mardi 17:50 à Tunis
    me.set({ displayName: 'Sami Ben Ali', studentSchoolLevel: null });
    roles.set(['TEACHER']);
    desktop.set(false);
    api = { agenda: vi.fn().mockReturnValue(of([today, thursday])) };
    parentApi = { children: vi.fn().mockReturnValue(of([])) };
    await TestBed.configureTestingModule({
      imports: [AgendaPage, translocoTesting()],
      providers: [
        provideRouter([]),
        { provide: LiveApi, useValue: api },
        { provide: ParentApi, useValue: parentApi },
        { provide: SessionStore, useValue: { me, roles } },
        { provide: ShellLayout, useValue: { desktop } },
      ],
    }).compileComponents();
    vi.spyOn(TestBed.inject(Router), 'navigate').mockResolvedValue(true);
  });

  afterEach(() => vi.useRealTimers());

  it('lists the day of a teacher with the start action and the plan link', async () => {
    const fixture = await render();
    expect(api.agenda).toHaveBeenCalledWith('2026-10-05', '2026-10-11', null);
    const rows = all(fixture, '[data-testid=agenda-row]');
    expect(rows).toHaveLength(1);
    expect(rows[0].getAttribute('data-session-id')).toBe('s1');
    expect(el(fixture, '[data-testid=agenda-cta]').textContent).toContain('live.actions.start');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=agenda-plan]').getAttribute('href')).toBe('/agenda/new');
  });

  it('switches day from the week strip, which stays left-to-right', async () => {
    const fixture = await render();
    expect(el(fixture, '[data-testid=week-strip]').getAttribute('dir')).toBe('ltr');
    click(fixture, '[data-testid=week-day-2026-10-08]');
    await settle(fixture);
    expect(all(fixture, '[data-testid=agenda-row]')[0].getAttribute('data-session-id')).toBe('s2');
    expect(TestBed.inject(Router).navigate).toHaveBeenCalledWith([], expect.objectContaining({ queryParams: { date: '2026-10-08' } }));
  });

  it('shows the week grid to a teacher on desktop', async () => {
    desktop.set(true);
    const fixture = await render();
    expect(all(fixture, '[data-testid=grid-block]')).toHaveLength(2);
    click(fixture, '[data-testid=agenda-next]');
    await settle(fixture);
    expect(api.agenda).toHaveBeenLastCalledWith('2026-10-12', '2026-10-18', null);
  });

  it('gives parents one tab per child and the monthly presence', async () => {
    roles.set(['PARENT']);
    me.set({ displayName: 'Salma', studentSchoolLevel: null });
    parentApi.children.mockReturnValue(of([
      { studentId: 'c1', displayName: 'Yasmine', schoolLevel: 'BASIC_7', birthYear: 2014, managedByParent: true, username: null },
      { studentId: 'c2', displayName: 'Adam', schoolLevel: 'PRIMARY_4', birthYear: 2017, managedByParent: true, username: null },
    ]));
    api.agenda.mockReturnValue(of([
      card({ id: 'p1', viewerRole: 'PARENT', status: 'ENDED', attendance: 'PRESENT', startsAt: '2026-10-02T17:00:00Z' }),
      card({ id: 'p2', viewerRole: 'PARENT', status: 'ENDED', attendance: 'ABSENT', startsAt: '2026-10-05T17:00:00Z' }),
    ]));
    const fixture = await render();
    expect(api.agenda).toHaveBeenCalledWith('2026-10-05', '2026-10-11', 'c1');
    expect(api.agenda).toHaveBeenCalledWith('2026-10-01', '2026-10-31', 'c1');
    expect(el(fixture, '[data-testid=agenda-presence]').textContent).toContain('1/2');
    click(fixture, '[data-testid=agenda-child-c2]');
    await settle(fixture);
    expect(api.agenda).toHaveBeenCalledWith('2026-10-05', '2026-10-11', 'c2');
  });

  it('shows the big primary card to a young student', async () => {
    roles.set(['STUDENT']);
    me.set({ displayName: 'Adam', studentSchoolLevel: 'PRIMARY_4' });
    api.agenda.mockReturnValue(of([card({ viewerRole: 'STUDENT', status: 'LIVE' })]));
    const fixture = await render();
    expect(el(fixture, '[data-testid=agenda-kid]').textContent).toContain('live.status.liveNow');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=agenda-kid-join]').getAttribute('href')).toBe('/sessions/s1/lobby');
  });

  it('shows the empty state', async () => {
    roles.set(['STUDENT']);
    me.set({ displayName: 'Rania', studentSchoolLevel: 'SECONDARY_2' });
    api.agenda.mockReturnValue(of([]));
    const fixture = await render();
    expect(text(fixture)).toContain('live.agenda.emptyTitle');
    expect(text(fixture)).toContain('live.agenda.emptyOther');
  });
});
```
Dans `student-bottom-nav.component.spec.ts`, remplacer le premier test par :
```ts
  it('has four tabs with emojis in the primary tone', async () => {
    me.set({ displayName: 'Adam', studentSchoolLevel: 'PRIMARY_2' });
    const fixture = TestBed.createComponent(StudentBottomNavComponent);
    await settle(fixture);
    const links = all(fixture, 'a');
    expect(links.map((a) => a.getAttribute('href'))).toEqual(['/student', '/agenda', '/student/code', '/profile']);
    expect(text(fixture)).toContain('🏠');
    expect(text(fixture)).toContain('📅');
    expect(all(fixture, 'svg, app-icon')).toHaveLength(0);
  });
```
et, dans le second test, `toHaveLength(3)` par `toHaveLength(4)`.

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./session-labels`, `./agenda.page` introuvables ; 3 onglets au lieu de 4).

- [ ] **Step 3: Écrire `session-labels.ts`**

```ts
import { AttendanceStatus, SessionCard } from '../../core/api/api.types';
import { BadgeTone } from '../../shared/ui/badge.component';
import { minutesUntil } from './live-time';

/** Fenêtres d'ouverture (spec §4) : identiques à celles du backend. */
export const TEACHER_EARLY_MIN = 15;
export const STUDENT_EARLY_MIN = 10;
export const DEFAULT_COLOR = '#19779E';

export type CtaKind = 'start' | 'join' | 'rollCall';

export function ctaFor(s: SessionCard, now: Date): CtaKind | null {
  const toStart = minutesUntil(s.startsAt, now);
  const over = new Date(s.endsAt).getTime() <= now.getTime();
  if (s.viewerRole === 'TEACHER') {
    if (s.mode === 'IN_PERSON') return s.status === 'SCHEDULED' && toStart <= 0 ? 'rollCall' : null;
    if (s.status === 'LIVE') return 'join';
    return s.status === 'SCHEDULED' && toStart <= TEACHER_EARLY_MIN && !over ? 'start' : null;
  }
  if (s.viewerRole === 'STUDENT' && s.mode === 'ONLINE') {
    if (s.status === 'LIVE') return 'join';
    return s.status === 'SCHEDULED' && toStart <= STUDENT_EARLY_MIN && !over ? 'join' : null;
  }
  return null;
}

export function ctaLink(s: SessionCard, kind: CtaKind): string[] {
  if (kind === 'rollCall') return ['/sessions', s.id, 'attendance'];
  if (kind === 'join' && s.viewerRole === 'TEACHER') return ['/sessions', s.id, 'live'];
  return ['/sessions', s.id, 'lobby'];
}

export function soonMinutes(s: SessionCard, now: Date): number | null {
  if (s.status !== 'SCHEDULED') return null;
  const m = minutesUntil(s.startsAt, now);
  return m > 0 && m <= 60 ? m : null;
}

export function attendanceTone(status: AttendanceStatus): BadgeTone {
  switch (status) {
    case 'PRESENT': return 'member';
    case 'LATE': return 'pending';
    case 'ABSENT': return 'expired';
    default: return 'neutral';
  }
}
```

- [ ] **Step 4: Écrire la bande semaine, la ligne de séance et la grille**

`src/app/features/live/week-strip.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, inject, input, output } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { LanguageService } from '../../core/i18n/language.service';
import { dayNumber, longDay, weekdayOf } from './live-time';

/** Bande des 7 jours (toujours de gauche à droite, comme la maquette). Point : jour avec séance. */
@Component({
  selector: 'app-week-strip',
  imports: [TranslocoPipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div dir="ltr" class="grid grid-cols-7 gap-1" data-testid="week-strip">
      @for (day of days(); track day) {
        <button
          type="button"
          class="flex min-h-16 flex-col items-center justify-center gap-0.5 rounded-2xl font-semibold"
          [class]="day === selected() ? 'bg-ink text-white' : 'bg-surface text-ink shadow-line'"
          [attr.aria-pressed]="day === selected()"
          [attr.aria-label]="label(day)"
          [attr.data-testid]="'week-day-' + day"
          (click)="picked.emit(day)"
        >
          <span class="text-caption">{{ 'live.days.' + weekday(day) | transloco }}</span>
          <span class="font-display text-[17px] font-bold">{{ number(day) }}</span>
          <span
            class="size-1.5 rounded-full"
            aria-hidden="true"
            [class]="marked().has(day) ? (day === selected() ? 'bg-warning-line' : 'bg-primary') : 'bg-transparent'"
          ></span>
        </button>
      }
    </div>
  `,
})
export class WeekStripComponent {
  readonly days = input.required<string[]>();
  readonly selected = input.required<string>();
  readonly marked = input<ReadonlySet<string>>(new Set());
  readonly picked = output<string>();

  private readonly language = inject(LanguageService);
  protected readonly weekday = weekdayOf;
  protected readonly number = dayNumber;

  protected label(day: string): string {
    return longDay(day, this.language.lang());
  }
}
```
`src/app/features/live/session-row.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
import { RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { AttendanceStatus, SessionCard } from '../../core/api/api.types';
import { BadgeComponent } from '../../shared/ui/badge.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { timeOf } from './live-time';
import { attendanceTone, CtaKind, ctaFor, ctaLink, DEFAULT_COLOR, soonMinutes } from './session-labels';

/** Ligne d'agenda : heures à gauche, carte avec barre de couleur du groupe, badges et action du moment. */
@Component({
  selector: 'app-session-row',
  imports: [RouterLink, TranslocoPipe, BadgeComponent, ButtonComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <article class="grid grid-cols-[56px_minmax(0,1fr)] gap-3" data-testid="agenda-row" [attr.data-session-id]="s().id">
      <div class="pt-3 text-end">
        <bdi dir="ltr" class="block font-display font-bold">{{ start() }}</bdi>
        <bdi dir="ltr" class="block text-caption text-ink-3">{{ end() }}</bdi>
      </div>
      <div
        class="relative overflow-hidden rounded-[18px] bg-surface p-4 ps-5 shadow-card"
        [class]="s().status === 'LIVE' ? 'ring-2 ring-danger' : ''"
      >
        <span class="absolute inset-y-0 start-0 w-1.5" aria-hidden="true" [style.background]="s().groupColor ?? defaultColor"></span>
        <a [routerLink]="['/sessions', s().id]" class="block rounded-lg" data-testid="agenda-open">
          <h3 dir="auto" class="font-display text-[17px] font-bold" [class.line-through]="s().status === 'CANCELLED'">{{ s().title }}</h3>
          <p dir="auto" class="text-small text-ink-3">{{ s().groupName }}</p>
          <p class="mt-1 flex items-center gap-1.5 text-small text-ink-2">
            <app-icon [name]="s().mode === 'ONLINE' ? 'video' : 'map-pin'" [size]="16" />
            @if (s().mode === 'ONLINE') {
              {{ 'live.mode.ONLINE' | transloco }}
            } @else {
              <span dir="auto">{{ s().location }}</span>
            }
          </p>
        </a>
        <div class="mt-2 flex flex-wrap items-center gap-2">
          @switch (s().status) {
            @case ('LIVE') {
              <app-badge tone="expired" data-testid="agenda-live">● {{ (s().viewerRole === 'TEACHER' ? 'live.status.now' : 'live.status.LIVE') | transloco }}</app-badge>
            }
            @case ('ENDED') {
              <app-badge tone="neutral">{{ 'live.status.ENDED' | transloco }}</app-badge>
            }
            @case ('CANCELLED') {
              <app-badge tone="revoked">{{ 'live.status.CANCELLED' | transloco }}</app-badge>
            }
          }
          @if (s().attendance; as a) {
            <app-badge [tone]="tone(a)" data-testid="agenda-attendance">{{ 'live.attendance.' + a | transloco }}</app-badge>
          }
          @if (soon(); as m) {
            <span class="inline-flex items-center gap-1 text-small font-semibold text-warning-ink">
              <app-icon name="clock" [size]="16" /> {{ 'live.status.soon' | transloco: { m } }}
            </span>
          }
        </div>
        @if (cta(); as kind) {
          <a
            appBtn
            size="sm"
            class="mt-3"
            data-testid="agenda-cta"
            [variant]="kind === 'start' ? 'danger' : 'primary'"
            [block]="true"
            [routerLink]="link(kind)"
          >
            <app-icon [name]="kind === 'rollCall' ? 'clipboard-check' : 'video'" [size]="18" />
            {{ 'live.actions.' + kind | transloco }}
          </a>
        }
      </div>
    </article>
  `,
})
export class SessionRowComponent {
  readonly s = input.required<SessionCard>({ alias: 'session' });
  readonly now = input.required<Date>();

  protected readonly defaultColor = DEFAULT_COLOR;
  protected readonly start = computed(() => timeOf(this.s().startsAt));
  protected readonly end = computed(() => timeOf(this.s().endsAt));
  protected readonly cta = computed(() => ctaFor(this.s(), this.now()));
  protected readonly soon = computed(() => soonMinutes(this.s(), this.now()));

  protected link(kind: CtaKind): string[] {
    return ctaLink(this.s(), kind);
  }

  protected tone(status: AttendanceStatus) {
    return attendanceTone(status);
  }
}
```
`src/app/features/live/week-grid.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
import { RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionCard } from '../../core/api/api.types';
import { dayNumber, isoDateOf, timeOf, weekdayOf } from './live-time';

const HOUR_PX = 64;

function hourOf(instant: string): number {
  const [h, m] = timeOf(instant).split(':').map(Number);
  return h + m / 60;
}

/** Vue semaine du prof (≥ 1024 px) : lundi → samedi (+ dimanche s'il a des séances), 64 px par heure. */
@Component({
  selector: 'app-week-grid',
  imports: [RouterLink, TranslocoPipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="overflow-x-auto rounded-[18px] bg-surface p-3 shadow-card" data-testid="week-grid">
      <div class="grid min-w-[720px]" [style.grid-template-columns]="'56px repeat(' + columns().length + ', minmax(0, 1fr))'">
        <div></div>
        @for (day of columns(); track day) {
          <div class="pb-2 text-center text-small font-semibold" [class]="day === today() ? 'rounded-xl bg-primary-tint text-primary' : 'text-ink-2'">
            {{ 'live.days.' + weekday(day) | transloco }} <bdi dir="ltr">{{ number(day) }}</bdi>
          </div>
        }
        <div class="relative" [style.height.px]="height()">
          @for (h of hours(); track h) {
            <bdi dir="ltr" class="absolute end-2 text-caption text-ink-3" [style.top.px]="(h - startHour()) * hourPx">{{ label(h) }}</bdi>
          }
        </div>
        @for (day of columns(); track day) {
          <div class="relative border-s border-line-faint" [style.height.px]="height()">
            @for (s of byDay().get(day) ?? []; track s.id) {
              <a
                data-testid="grid-block"
                class="absolute inset-x-1 overflow-hidden rounded-xl p-2 text-start text-caption font-semibold"
                [routerLink]="['/sessions', s.id]"
                [style.top.px]="top(s)"
                [style.height.px]="blockHeight(s)"
                [class]="s.status === 'LIVE' ? 'bg-danger text-white' : s.status === 'CANCELLED' ? 'bg-canvas text-ink-3 line-through' : 'bg-primary-tint text-primary-strong'"
              >
                <span dir="auto" class="block truncate">{{ s.title }}</span>
                <bdi dir="ltr" class="block">{{ time(s.startsAt) }}–{{ time(s.endsAt) }}</bdi>
                @if (s.status === 'LIVE') {
                  <span class="block">● {{ 'live.status.LIVE' | transloco }}</span>
                }
              </a>
            }
          </div>
        }
      </div>
    </div>
  `,
})
export class WeekGridComponent {
  readonly days = input.required<string[]>();
  readonly sessions = input.required<SessionCard[]>();
  readonly today = input.required<string>();

  protected readonly hourPx = HOUR_PX;
  protected readonly weekday = weekdayOf;
  protected readonly number = dayNumber;
  protected readonly time = timeOf;

  protected readonly byDay = computed(() => {
    const map = new Map<string, SessionCard[]>();
    for (const s of this.sessions()) {
      const day = isoDateOf(s.startsAt);
      map.set(day, [...(map.get(day) ?? []), s]);
    }
    return map;
  });
  protected readonly columns = computed(() => this.days().filter((d, i) => i < 6 || this.byDay().has(d)));
  protected readonly startHour = computed(() => Math.floor(Math.min(15, ...this.sessions().map((s) => hourOf(s.startsAt)))));
  protected readonly endHour = computed(() =>
    Math.ceil(Math.max(21, ...this.sessions().map((s) => (isoDateOf(s.endsAt) === isoDateOf(s.startsAt) ? hourOf(s.endsAt) : 24)))),
  );
  protected readonly hours = computed(() => Array.from({ length: this.endHour() - this.startHour() }, (_, i) => this.startHour() + i));
  protected readonly height = computed(() => (this.endHour() - this.startHour()) * HOUR_PX);

  protected top(s: SessionCard): number {
    return (hourOf(s.startsAt) - this.startHour()) * HOUR_PX + 2;
  }

  protected blockHeight(s: SessionCard): number {
    return Math.max(28, (s.durationMin / 60) * HOUR_PX - 4);
  }

  protected label(h: number): string {
    return `${String(h).padStart(2, '0')}:00`;
  }
}
```

- [ ] **Step 5: Écrire la page d'agenda**

`src/app/features/live/agenda.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, effect, inject, input, linkedSignal, signal } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AttendanceStatus, ChildSummary, SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { ShellLayout } from '../../core/layout/shell-layout';
import { SessionStore } from '../../core/session/session.store';
import { BadgeComponent } from '../../shared/ui/badge.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ParentApi } from '../parent/parent.api';
import { subjectStyle, toneOf } from '../student/student-tone';
import { LiveApi } from './live.api';
import { addDays, formatDate, isoDateOf, longDay, timeOf, todayIso, weekOf } from './live-time';
import { attendanceTone, ctaFor } from './session-labels';
import { SessionRowComponent } from './session-row.component';
import { WeekGridComponent } from './week-grid.component';
import { WeekStripComponent } from './week-strip.component';

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

@Component({
  selector: 'app-agenda-page',
  imports: [
    RouterLink, TranslocoPipe, BadgeComponent, ButtonComponent, EmptyStateComponent, IconComponent, SkeletonComponent,
    SessionRowComponent, WeekGridComponent, WeekStripComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="flex flex-col gap-5">
      <header class="flex items-start gap-3">
        <div class="min-w-0 flex-1">
          <p dir="auto" class="text-[15px] text-ink-3">{{ (kid() ? 'live.agenda.helloKid' : 'live.agenda.hello') | transloco: { name: firstName() } }}</p>
          <h1 class="font-display text-h1 font-bold">{{ 'live.agenda.title' | transloco }}</h1>
          @if (gridMode()) {
            <p class="text-small text-ink-3">{{ 'live.agenda.weekOf' | transloco: { date: weekLabel() } }}</p>
          }
        </div>
        @if (isTeacher()) {
          <a appBtn size="sm" routerLink="/agenda/new" data-testid="agenda-plan">
            <app-icon name="plus" [size]="18" /> {{ (gridMode() ? 'live.agenda.planLong' : 'live.agenda.planShort') | transloco }}
          </a>
        }
      </header>

      @if (parentView()) {
        @if (childrenLoaded() && children().length === 0) {
          <app-empty-state icon="users" [title]="'live.agenda.noChildren' | transloco" />
        } @else {
          <div role="tablist" class="flex flex-wrap gap-2" [attr.aria-label]="'live.agenda.childTabs' | transloco">
            @for (c of children(); track c.studentId) {
              <button
                type="button"
                role="tab"
                class="inline-flex min-h-11 items-center gap-2 rounded-full px-4 font-semibold"
                [class]="childId() === c.studentId ? 'bg-surface shadow-[inset_0_0_0_2px_#19779E]' : 'bg-canvas text-ink-2'"
                [attr.aria-selected]="childId() === c.studentId"
                [attr.data-testid]="'agenda-child-' + c.studentId"
                (click)="childId.set(c.studentId)"
              >
                <span aria-hidden="true">🧒</span><span dir="auto">{{ c.displayName }}</span>
              </button>
            }
          </div>
        }
      }

      <div class="flex items-center gap-2">
        <button type="button" class="flex size-11 items-center justify-center rounded-full bg-surface shadow-line" data-testid="agenda-prev"
                [attr.aria-label]="'live.agenda.prevWeek' | transloco" (click)="shift(-7)">
          <app-icon name="back" />
        </button>
        <button type="button" class="flex size-11 items-center justify-center rounded-full bg-surface shadow-line" data-testid="agenda-next"
                [attr.aria-label]="'live.agenda.nextWeek' | transloco" (click)="shift(7)">
          <app-icon name="fwd" />
        </button>
        <button type="button" appBtn variant="secondary" size="sm" (click)="pick(today())">{{ 'live.agenda.today' | transloco }}</button>
      </div>

      @if (error(); as code) {
        <p role="alert" class="font-semibold text-danger" data-testid="agenda-error">{{ 'errors.' + code | transloco }}</p>
      }

      @if (gridMode()) {
        @if (sessions(); as list) {
          <app-week-grid [days]="week()" [sessions]="list" [today]="today()" />
        } @else {
          <app-skeleton [h]="384" [r]="18" />
        }
      } @else if (kid()) {
        <div class="flex flex-col gap-4" data-testid="agenda-kid">
          @if (featured(); as f) {
            <article
              class="rounded-[22px] p-5"
              [class]="f.status === 'LIVE' ? 'bg-kid-coral text-kid-coral-ink shadow-[0_4px_0_#F2BDBE]' : 'bg-kid-mint text-kid-mint-ink shadow-[0_4px_0_#98D4A6]'"
            >
              @if (f.status === 'LIVE') {
                <span class="inline-flex rounded-full bg-white px-3 py-1 text-small font-bold text-danger">● {{ 'live.status.liveNow' | transloco }}</span>
              } @else {
                <p class="text-small font-bold">{{ 'live.agenda.kidNext' | transloco }}</p>
              }
              <p class="mt-2 text-[44px] leading-none" aria-hidden="true">{{ emoji(f) }}</p>
              <h2 dir="auto" class="mt-2 font-display text-kid-h1 font-bold">{{ f.title }}</h2>
              <p dir="auto" class="text-kid-body">{{ 'live.agenda.kidWith' | transloco: { name: f.teacherName } }}</p>
              @if (joinable(f)) {
                <a appBtn variant="kid" class="mt-4" data-testid="agenda-kid-join" [block]="true" [routerLink]="['/sessions', f.id, 'lobby']">
                  🎥 {{ 'live.agenda.kidJoin' | transloco }}
                </a>
              } @else {
                <p class="mt-3 text-kid-body font-semibold">{{ 'live.agenda.kidWhen' | transloco: { day: dayName(f.startsAt), time: time(f.startsAt) } }}</p>
              }
            </article>
          } @else if (sessions() !== null) {
            <app-empty-state emoji="📅" [title]="'live.agenda.kidNone' | transloco" />
          }
        </div>
      } @else {
        <app-week-strip [days]="week()" [selected]="selected()" [marked]="marked()" (picked)="pick($event)" />
        <h2 class="font-display text-h2 font-bold">{{ 'live.agenda.dayList' | transloco: { date: dayLabel() } }}</h2>
        @if (sessions() === null) {
          <app-skeleton [h]="112" [r]="18" />
          <app-skeleton [h]="112" [r]="18" />
        } @else if (dayCards().length === 0) {
          <app-empty-state
            icon="calendar"
            [notebook]="true"
            [title]="'live.agenda.emptyTitle' | transloco"
            [text]="(isTeacher() ? 'live.agenda.emptyTeacher' : 'live.agenda.emptyOther') | transloco"
          />
        } @else {
          <div class="flex flex-col gap-3">
            @for (s of dayCards(); track s.id) {
              <app-session-row [session]="s" [now]="now()" />
            }
          </div>
        }
      }

      @if (parentView() && childId(); as id) {
        <section class="rounded-[18px] bg-surface p-4 shadow-card" data-testid="agenda-presence">
          <h2 dir="auto" class="font-display text-[17px] font-bold">{{ 'live.agenda.presenceMonth' | transloco: { name: childName() } }}</h2>
          @if (presence().total === 0) {
            <p class="text-small text-ink-3">{{ 'live.agenda.presenceNone' | transloco }}</p>
          } @else {
            <p class="font-display text-[28px] font-bold text-success-ink"><bdi dir="ltr">{{ presence().attended }}/{{ presence().total }}</bdi></p>
            <div class="flex gap-1" aria-hidden="true">
              @for (s of presence().items; track s.id) {
                <span class="h-2 flex-1 rounded-full" [class]="segment(s.attendance)"></span>
              }
            </div>
            <ul class="mt-3 flex flex-col gap-2">
              @for (s of presence().latest; track s.id) {
                <li class="flex items-center gap-2">
                  <span dir="auto" class="min-w-0 flex-1 truncate">{{ s.title }}</span>
                  <span class="text-caption text-ink-3">{{ shortDay(s.startsAt) }}</span>
                  @if (s.attendance; as a) {
                    <app-badge [tone]="tone(a)">{{ 'live.attendance.' + a | transloco }}</app-badge>
                  }
                </li>
              }
            </ul>
          }
        </section>
      }
    </section>
  `,
})
export class AgendaPage {
  /** Paramètre de requête `?date=YYYY-MM-DD` (liaison des entrées du routeur). */
  readonly date = input<string>();

  private readonly api = inject(LiveApi);
  private readonly parentApi = inject(ParentApi);
  private readonly session = inject(SessionStore);
  private readonly layout = inject(ShellLayout);
  private readonly language = inject(LanguageService);
  private readonly router = inject(Router);

  protected readonly now = signal(new Date());
  protected readonly today = computed(() => todayIso(this.now()));
  protected readonly selected = linkedSignal(() => {
    const d = this.date();
    return d && ISO_DATE.test(d) ? d : todayIso();
  });
  protected readonly week = computed(() => weekOf(this.selected()));

  private readonly roles = computed(() => this.session.roles());
  protected readonly isTeacher = computed(() => this.roles().includes('TEACHER'));
  private readonly isStudent = computed(() => this.roles().includes('STUDENT'));
  protected readonly parentView = computed(() => this.roles().includes('PARENT') && !this.isTeacher() && !this.isStudent());
  protected readonly kid = computed(() => this.isStudent() && !this.isTeacher() && toneOf(this.session.me()?.studentSchoolLevel) === 'kid');
  protected readonly gridMode = computed(() => this.layout.desktop() && this.isTeacher());
  protected readonly firstName = computed(() => (this.session.me()?.displayName ?? '').trim().split(/\s+/)[0]);

  protected readonly children = signal<ChildSummary[]>([]);
  protected readonly childrenLoaded = signal(false);
  protected readonly childId = signal<string | null>(null);
  protected readonly childName = computed(() => this.children().find((c) => c.studentId === this.childId())?.displayName ?? '');

  protected readonly sessions = signal<SessionCard[] | null>(null);
  private readonly monthSessions = signal<SessionCard[]>([]);
  protected readonly error = signal<string | null>(null);

  protected readonly dayCards = computed(() => (this.sessions() ?? []).filter((s) => isoDateOf(s.startsAt) === this.selected()));
  protected readonly marked = computed(
    () => new Set((this.sessions() ?? []).filter((s) => s.status !== 'CANCELLED').map((s) => isoDateOf(s.startsAt))),
  );
  protected readonly featured = computed(() => {
    const list = (this.sessions() ?? []).filter((s) => s.status === 'LIVE' || (s.status === 'SCHEDULED' && new Date(s.endsAt) > this.now()));
    return list.find((s) => s.status === 'LIVE') ?? list[0] ?? null;
  });
  protected readonly presence = computed(() => {
    const items = this.monthSessions()
      .filter((s) => s.status === 'ENDED' && s.attendance)
      .sort((a, b) => a.startsAt.localeCompare(b.startsAt));
    const attended = items.filter((s) => s.attendance === 'PRESENT' || s.attendance === 'LATE').length;
    return { items, attended, total: items.length, latest: items.slice(-3).reverse() };
  });
  protected readonly dayLabel = computed(() => longDay(this.selected(), this.language.lang()));
  protected readonly weekLabel = computed(() => formatDate(this.week()[0], this.language.lang(), { day: 'numeric', month: 'long' }));

  protected readonly time = timeOf;

  constructor() {
    const timer = setInterval(() => this.now.set(new Date()), 30_000);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));

    effect((onCleanup) => {
      if (!this.parentView()) return;
      const sub = this.parentApi.children().subscribe({
        next: (list) => {
          this.children.set(list);
          this.childId.set(list[0]?.studentId ?? null);
          this.childrenLoaded.set(true);
        },
        error: (e) => {
          this.childrenLoaded.set(true);
          this.error.set(errorCode(e));
        },
      });
      onCleanup(() => sub.unsubscribe());
    });

    effect((onCleanup) => {
      const [from, , , , , , to] = this.week();
      const child = this.childId();
      if (this.parentView() && !this.childrenLoaded()) return;
      this.sessions.set(null);
      const sub = this.api.agenda(from, to, child).subscribe({
        next: (list) => {
          this.error.set(null);
          this.sessions.set(list);
        },
        error: (e) => {
          this.sessions.set([]);
          this.error.set(errorCode(e));
        },
      });
      onCleanup(() => sub.unsubscribe());
    });

    effect((onCleanup) => {
      const child = this.childId();
      if (!this.parentView() || !child) return;
      const first = this.today().slice(0, 8) + '01';
      const last = addDays(addDays(first, 32).slice(0, 8) + '01', -1);
      const sub = this.api.agenda(first, last, child).subscribe({ next: (list) => this.monthSessions.set(list), error: () => this.monthSessions.set([]) });
      onCleanup(() => sub.unsubscribe());
    });
  }

  protected pick(day: string): void {
    this.selected.set(day);
    void this.router.navigate([], { queryParams: { date: day }, queryParamsHandling: 'merge', replaceUrl: true });
  }

  protected shift(days: number): void {
    this.pick(addDays(this.selected(), days));
  }

  protected joinable(s: SessionCard): boolean {
    return ctaFor(s, this.now()) !== null;
  }

  protected emoji(s: SessionCard): string {
    return subjectStyle(`${s.groupName} ${s.title}`).emoji;
  }

  protected dayName(instant: string): string {
    return formatDate(instant, this.language.lang(), { weekday: 'long' });
  }

  protected shortDay(instant: string): string {
    return formatDate(instant, this.language.lang(), { weekday: 'short', day: 'numeric', month: 'short' });
  }

  protected segment(status: AttendanceStatus | null): string {
    return status === 'PRESENT' || status === 'LATE' ? 'bg-success' : status === 'EXCUSED' ? 'bg-line-strong' : 'bg-danger';
  }

  protected tone(status: AttendanceStatus) {
    return attendanceTone(status);
  }
}
```

- [ ] **Step 6: Brancher la route, le lien de navigation et l'onglet élève**

Dans `src/app/app.routes.ts`, ajouter avant la route `''` :
```ts
  {
    path: 'agenda',
    canActivate: [authGuard, onboardedGuard],
    loadComponent: () => import('./features/live/agenda.page').then((m) => m.AgendaPage),
  },
```
Dans `src/app/app.ts` :
- remplacer `role: string | null;` par `roles: string[] | null;` dans `NavLink` ;
- remplacer le tableau `NAV` par :
```ts
const NAV: NavLink[] = [
  { roles: ['TEACHER'], path: '/teacher', label: 'nav.teacher', icon: 'users' },
  { roles: ['PARENT'], path: '/parent', label: 'nav.parent', icon: 'users' },
  { roles: ['STUDENT'], path: '/student', label: 'nav.student', icon: 'backpack' },
  { roles: ['TEACHER', 'STUDENT', 'PARENT'], path: '/agenda', label: 'live.nav.agenda', icon: 'calendar' },
  { roles: ['PLATFORM_ADMIN'], path: '/admin', label: 'nav.admin', icon: 'presentation' },
  { roles: null, path: '/profile', label: 'app.profile', icon: 'user' },
];
```
- remplacer `navLinks` par :
```ts
  readonly navLinks = computed(() =>
    NAV.filter((link) => link.roles === null || link.roles.some((role) => this.session.roles().includes(role))),
  );
```
- dans `showBottomNav`, remplacer `this.layout.url().startsWith('/profile')` par `(this.layout.url().startsWith('/profile') || this.layout.url().startsWith('/agenda'))`.

Dans `student-bottom-nav.component.ts`, remplacer `TABS` par :
```ts
const TABS: Tab[] = [
  { path: '/student', label: 'student.nav.groups', icon: 'house', emoji: '🏠', exact: true },
  { path: '/agenda', label: 'live.nav.agenda', icon: 'calendar', emoji: '📅', exact: false },
  { path: '/student/code', label: 'student.nav.code', icon: 'key-round', emoji: '🔑', exact: true },
  { path: '/profile', label: 'student.nav.me', icon: 'user', emoji: '🙂', exact: true },
];
```
et `grid-cols-3` par `grid-cols-4` dans le template.

- [ ] **Step 7: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: tests PASS ; build OK sans dépasser le budget initial.

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `features/live/{live-fixtures.ts,session-labels.ts,session-labels.spec.ts,week-strip.component.ts,week-grid.component.ts,session-row.component.ts,agenda.page.ts,agenda.page.spec.ts}`. Modifiés : `app.routes.ts`, `app.ts`, `features/student/student-bottom-nav.component.ts`, `student-bottom-nav.component.spec.ts`.

---
## Task 7: Frontend — formulaire de planification (création, édition avec portée, annulation)

**Files:**
- Create: `elearn-frontend/src/app/features/live/scope-sheet.component.ts`
- Create: `elearn-frontend/src/app/features/live/plan.page.ts`, `plan.page.spec.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`

**Interfaces:**
- Consumes: `LiveApi.create/update/cancel/session`, `TeacherApi.listGroups()` (`GroupView[]`), `TeacherApi.plan()` (`PlanInfo`, `limits.maxLiveMinutes`), `live-time.ts`, `SheetService.open/confirm`, `ToastService.success`, `errorCode`, `TranslocoService.translate`.
- Produces:
  - `ScopeSheetComponent` + `askScope(sheets: SheetService, confirmLabel: string): Promise<UpdateScope | undefined>` (testids `scope-ONE`, `scope-FOLLOWING`, `scope-confirm`).
  - `PlanPage` sur `/agenda/new` et `/sessions/:sessionId/edit` (testids `plan-group-<groupId>`, `plan-title`, `plan-repeat-once`, `plan-repeat-weekly`, `plan-date`, `plan-weekday-<MONDAY…SUNDAY>`, `plan-until`, `plan-time`, `plan-duration`, `plan-free-hint`, `plan-mode-ONLINE`, `plan-mode-IN_PERSON`, `plan-location`, `plan-reminders`, `plan-error`, `plan-submit`, `plan-cancel-session`).

- [ ] **Step 1: Écrire les tests qui échouent**

`src/app/features/live/plan.page.spec.ts` :
```ts
import { Dialog } from '@angular/cdk/dialog';
import { HttpErrorResponse } from '@angular/common/http';
import { ApplicationRef } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of, throwError } from 'rxjs';
import { click, el, settle, setInput, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { TeacherApi } from '../teacher/teacher.api';
import { LiveApi } from './live.api';
import { PlanPage } from './plan.page';
import { card } from './live-fixtures';

const GROUP = {
  id: 'g1', name: 'Maths 9e · Groupe A', type: 'GROUP', subject: 'Maths', level: null, color: '#19779E', emoji: null, scheduleText: null,
  requireApproval: false, leaderboardVisible: true, archived: false, teacherId: 't1', teacherName: 'Sami', activeMemberCount: 3, pendingMemberCount: 0,
};
const FREE = { plan: 'FREE', expiresAt: null, limits: { maxGroups: 2, maxStudents: 15, maxLiveMinutes: 40, storageMb: 1024 } };

describe('PlanPage', () => {
  let live: Record<string, ReturnType<typeof vi.fn>>;
  let router: Router;

  async function render(sessionId?: string) {
    const fixture = TestBed.createComponent(PlanPage);
    if (sessionId) fixture.componentRef.setInput('sessionId', sessionId);
    await settle(fixture);
    return fixture;
  }

  beforeEach(async () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-10-06T08:00:00Z')); // mardi
    live = {
      create: vi.fn().mockReturnValue(of([card({ startsAt: '2026-10-08T17:00:00Z' })])),
      update: vi.fn().mockReturnValue(of([card()])),
      cancel: vi.fn().mockReturnValue(of([card({ status: 'CANCELLED' })])),
      session: vi.fn(),
    };
    await TestBed.configureTestingModule({
      imports: [PlanPage, translocoTesting()],
      providers: [
        provideRouter([]),
        { provide: LiveApi, useValue: live },
        { provide: TeacherApi, useValue: { listGroups: vi.fn().mockReturnValue(of([GROUP])), plan: vi.fn().mockReturnValue(of(FREE)) } },
      ],
    }).compileComponents();
    router = TestBed.inject(Router);
    vi.spyOn(router, 'navigate').mockResolvedValue(true);
  });

  afterEach(() => {
    TestBed.inject(Dialog).closeAll();
    vi.useRealTimers();
  });

  it('creates a weekly series until June 30 by default', async () => {
    const fixture = await render();
    expect(el(fixture, '[data-testid=plan-free-hint]').textContent).toContain('live.plan.freeHint');
    click(fixture, '[data-testid=plan-group-g1]');
    setInput(fixture, '[data-testid=plan-title]', 'Chapitre 4');
    click(fixture, '[data-testid=plan-weekday-THURSDAY]');
    setInput(fixture, '[data-testid=plan-time]', '18:00');
    click(fixture, '[data-testid=plan-submit]');
    await settle(fixture);
    expect(live['create']).toHaveBeenCalledWith(expect.objectContaining({
      groupId: 'g1', title: 'Chapitre 4', mode: 'ONLINE', location: null, durationMin: 90, remindersEnabled: true,
      startsAt: null, weekdays: ['TUESDAY', 'THURSDAY'], startTime: '18:00', startsOn: '2026-10-06', endsOn: '2027-06-30',
    }));
    expect(router.navigate).toHaveBeenCalledWith(['/agenda'], { queryParams: { date: '2026-10-08' } });
  });

  it('creates a one-off session in Tunis time', async () => {
    const fixture = await render();
    click(fixture, '[data-testid=plan-group-g1]');
    setInput(fixture, '[data-testid=plan-title]', 'Révision');
    click(fixture, '[data-testid=plan-repeat-once]');
    await settle(fixture);
    setInput(fixture, '[data-testid=plan-date]', '2026-10-07');
    setInput(fixture, '[data-testid=plan-time]', '18:00');
    click(fixture, '[data-testid=plan-submit]');
    expect(live['create']).toHaveBeenCalledWith(expect.objectContaining({
      startsAt: '2026-10-07T17:00:00.000Z', weekdays: null, startTime: null, startsOn: null, endsOn: null,
    }));
  });

  it('requires an address for an in-person session', async () => {
    const fixture = await render();
    click(fixture, '[data-testid=plan-group-g1]');
    setInput(fixture, '[data-testid=plan-title]', 'Arabe');
    click(fixture, '[data-testid=plan-mode-IN_PERSON]');
    await settle(fixture);
    expect(el<HTMLButtonElement>(fixture, '[data-testid=plan-submit]').disabled).toBe(true);
    setInput(fixture, '[data-testid=plan-location]', 'Sfax, rue Habib Thameur');
    expect(el<HTMLButtonElement>(fixture, '[data-testid=plan-submit]').disabled).toBe(false);
  });

  it('shows a typed server error', async () => {
    live['create'].mockReturnValue(throwError(() => new HttpErrorResponse({ status: 400, error: { code: 'RECURRENCE_TOO_LONG' } })));
    const fixture = await render();
    click(fixture, '[data-testid=plan-group-g1]');
    setInput(fixture, '[data-testid=plan-title]', 'Maths');
    click(fixture, '[data-testid=plan-submit]');
    await settle(fixture);
    expect(el(fixture, '[data-testid=plan-error]').textContent).toContain('errors.RECURRENCE_TOO_LONG');
  });

  it('asks the scope when editing a recurring session', async () => {
    live['session'].mockReturnValue(of({
      session: card({ seriesId: 'r1' }), teacherId: 't1', remindersEnabled: true, startedAt: null, endedAt: null, homework: null,
      material: null, summarySentAt: null, attendanceValidatedAt: null, nextStartsAt: null, children: [],
      series: { id: 'r1', weekdays: ['TUESDAY'], startTime: '18:00', startsOn: '2026-10-05', endsOn: '2027-06-30' },
    }));
    const fixture = await render('s1');
    expect(text(fixture)).toContain('live.plan.titleEdit');
    setInput(fixture, '[data-testid=plan-time]', '19:00');
    click(fixture, '[data-testid=plan-submit]');
    await TestBed.inject(ApplicationRef).whenStable();
    (document.querySelector('[data-testid=scope-FOLLOWING]') as HTMLElement).click();
    (document.querySelector('[data-testid=scope-confirm]') as HTMLElement).click();
    await settle(fixture);
    expect(live['update']).toHaveBeenCalledWith('s1', 'FOLLOWING', expect.objectContaining({
      startsAt: null, weekdays: ['TUESDAY'], startTime: '19:00', endsOn: '2027-06-30',
    }));
  });
});
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./plan.page` introuvable).

- [ ] **Step 3: Écrire la feuille de choix de portée**

`src/app/features/live/scope-sheet.component.ts` :
```ts
import { DIALOG_DATA, DialogRef } from '@angular/cdk/dialog';
import { ChangeDetectionStrategy, Component, inject, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { firstValueFrom } from 'rxjs';
import { UpdateScope } from '../../core/api/api.types';
import { ButtonComponent } from '../../shared/ui/button.component';
import { RadioCardComponent, RadioGroupDirective } from '../../shared/ui/radio-card.component';
import { SheetService } from '../../shared/ui/sheet.service';

export interface ScopeSheetData {
  titleId: string;
  confirmLabel: string;
}

/** « Cette séance seulement » / « Cette séance et les suivantes ». */
@Component({
  selector: 'app-scope-sheet',
  imports: [TranslocoPipe, ButtonComponent, RadioCardComponent, RadioGroupDirective],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex flex-col gap-4' },
  template: `
    <h2 [id]="data.titleId" class="font-display text-[20px] font-bold">{{ 'live.plan.scopeTitle' | transloco }}</h2>
    <p class="text-[15px] text-ink-2">{{ 'live.plan.scopeText' | transloco }}</p>
    <div appRadioGroup class="flex flex-col gap-2">
      <app-radio-card data-testid="scope-ONE" [checked]="scope() === 'ONE'" (picked)="scope.set('ONE')">{{ 'live.plan.scopeOne' | transloco }}</app-radio-card>
      <app-radio-card data-testid="scope-FOLLOWING" [checked]="scope() === 'FOLLOWING'" (picked)="scope.set('FOLLOWING')">{{ 'live.plan.scopeFollowing' | transloco }}</app-radio-card>
    </div>
    <div class="grid grid-cols-2 gap-2">
      <button type="button" appBtn variant="soft" (click)="ref.close()">{{ 'common.cancel' | transloco }}</button>
      <button type="button" appBtn data-testid="scope-confirm" (click)="ref.close(scope())">{{ data.confirmLabel }}</button>
    </div>
  `,
})
export class ScopeSheetComponent {
  protected readonly data = inject<ScopeSheetData>(DIALOG_DATA);
  protected readonly ref = inject<DialogRef<UpdateScope>>(DialogRef);
  protected readonly scope = signal<UpdateScope>('ONE');
}

export function askScope(sheets: SheetService, confirmLabel: string): Promise<UpdateScope | undefined> {
  const titleId = 'scope-sheet-title';
  const ref = sheets.open<UpdateScope, ScopeSheetData>(ScopeSheetComponent, { data: { titleId, confirmLabel }, ariaLabelledBy: titleId });
  return firstValueFrom(ref.closed);
}
```

- [ ] **Step 4: Écrire la page de planification**

`src/app/features/live/plan.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { finalize, Observable } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { GroupView, PlanInfo, SessionCard, SessionMode, SeriesView, UpdateScope } from '../../core/api/api.types';
import { ButtonComponent } from '../../shared/ui/button.component';
import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { RadioCardComponent, RadioGroupDirective } from '../../shared/ui/radio-card.component';
import { SegmentedComponent, SegmentedOption } from '../../shared/ui/segmented.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { TeacherApi } from '../teacher/teacher.api';
import { LiveApi } from './live.api';
import { instantFromTunis, isoDateOf, longDay, schoolYearEnd, timeOf, todayIso, Weekday, WEEKDAYS, weekdayOf } from './live-time';
import { askScope } from './scope-sheet.component';

type Repeat = 'once' | 'weekly';
const ISO = /^\d{4}-\d{2}-\d{2}$/;
const DURATIONS = [15, 30, 45, 60, 75, 90, 105, 120, 150, 180, 210, 240];

@Component({
  selector: 'app-plan-page',
  imports: [
    TranslocoPipe, ButtonComponent, EmptyStateComponent, FieldDirective, FormFieldComponent, IconComponent, RadioCardComponent,
    RadioGroupDirective, SegmentedComponent, SkeletonComponent, TopBarComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[560px] flex-col gap-5">
      <app-top-bar class="-mx-3" [title]="(sessionId() ? 'live.plan.titleEdit' : 'live.plan.titleNew') | transloco" [focusTitle]="true" (back)="back()" />
      @if (!ready()) {
        <app-skeleton [h]="56" [r]="14" />
        <app-skeleton [h]="220" [r]="18" />
      } @else if (!sessionId() && groups().length === 0) {
        <app-empty-state icon="users" [title]="'live.plan.noGroups' | transloco" />
      } @else {
        <form class="flex flex-col gap-5" novalidate (submit)="$event.preventDefault(); submit()">
          <fieldset class="flex flex-col gap-2">
            <legend class="mb-2 text-[15px] font-semibold">{{ 'live.plan.group' | transloco }}</legend>
            <div class="flex flex-wrap gap-2">
              @for (g of groups(); track g.id) {
                <button
                  type="button"
                  class="min-h-11 rounded-full px-4 font-semibold"
                  [class]="groupId() === g.id ? 'bg-primary-strong text-white' : 'bg-surface text-ink shadow-field'"
                  [attr.aria-pressed]="groupId() === g.id"
                  [attr.data-testid]="'plan-group-' + g.id"
                  [disabled]="!!sessionId()"
                  (click)="pickGroup(g)"
                ><span dir="auto">{{ g.name }}</span></button>
              }
            </div>
          </fieldset>

          <app-form-field [label]="'live.plan.sessionTitle' | transloco" [hint]="'live.plan.sessionTitleHint' | transloco">
            <input appField data-testid="plan-title" maxlength="120" dir="auto" [value]="title()" (input)="title.set(value($event))" />
          </app-form-field>

          @if (!sessionId()) {
            <div class="flex flex-col gap-2">
              <span class="text-[15px] font-semibold">{{ 'live.plan.repeat' | transloco }}</span>
              <app-segmented [options]="repeatOptions()" [(value)]="repeat" [label]="'live.plan.repeat' | transloco" />
            </div>
          }

          @if (repeat() === 'once' || sessionId()) {
            <app-form-field [label]="'live.plan.date' | transloco">
              <input appField type="date" dir="ltr" data-testid="plan-date" [value]="date()" (input)="date.set(value($event))" />
            </app-form-field>
          }

          @if (repeat() === 'weekly') {
            <fieldset class="flex flex-col gap-2">
              <legend class="mb-2 text-[15px] font-semibold">{{ 'live.plan.days' | transloco }}</legend>
              <div dir="ltr" class="grid grid-cols-7 gap-1">
                @for (d of weekdayList; track d) {
                  <button
                    type="button"
                    class="min-h-11 rounded-xl text-small font-semibold"
                    [class]="weekdays().includes(d) ? 'bg-primary-strong text-white' : 'bg-surface text-ink shadow-field'"
                    [attr.aria-pressed]="weekdays().includes(d)"
                    [attr.aria-label]="'live.daysLong.' + d | transloco"
                    [attr.data-testid]="'plan-weekday-' + d"
                    (click)="toggleDay(d)"
                  >{{ 'live.days.' + d | transloco }}</button>
                }
              </div>
            </fieldset>
            <app-form-field [label]="'live.plan.until' | transloco" [hint]="'live.plan.weeklyHint' | transloco: { date: untilLabel() }">
              <input appField type="date" dir="ltr" data-testid="plan-until" [value]="until()" (input)="until.set(value($event))" />
            </app-form-field>
          }

          <div class="grid grid-cols-2 gap-3">
            <app-form-field [label]="'live.plan.from' | transloco">
              <input appField type="time" dir="ltr" data-testid="plan-time" [value]="startTime()" (input)="startTime.set(value($event))" />
            </app-form-field>
            <app-form-field [label]="'live.plan.duration' | transloco">
              <select appField data-testid="plan-duration" [value]="durationMin()" (change)="durationMin.set(+value($event))">
                @for (d of durations; track d) {
                  <option [value]="d" [selected]="d === durationMin()">{{ 'live.plan.durationValue' | transloco: { n: d } }}</option>
                }
              </select>
            </app-form-field>
          </div>
          @if (freeMax(); as max) {
            <p class="flex items-center gap-2 text-caption text-warning-ink" data-testid="plan-free-hint">
              <app-icon name="gauge" [size]="16" /> {{ 'live.plan.freeHint' | transloco: { max } }}
            </p>
          }

          <fieldset class="flex flex-col gap-2">
            <legend class="mb-2 text-[15px] font-semibold">{{ 'live.plan.where' | transloco }}</legend>
            <div appRadioGroup class="grid grid-cols-1 gap-2 sm:grid-cols-2">
              <app-radio-card data-testid="plan-mode-ONLINE" [checked]="mode() === 'ONLINE'" (picked)="mode.set('ONLINE')">
                <span class="flex items-center gap-2 font-semibold"><app-icon name="video" [size]="18" />{{ 'live.mode.ONLINE' | transloco }}</span>
                <span class="text-caption text-ink-3">{{ 'live.mode.onlineHint' | transloco }}</span>
              </app-radio-card>
              <app-radio-card data-testid="plan-mode-IN_PERSON" [checked]="mode() === 'IN_PERSON'" (picked)="mode.set('IN_PERSON')">
                <span class="flex items-center gap-2 font-semibold"><app-icon name="map-pin" [size]="18" />{{ 'live.mode.IN_PERSON' | transloco }}</span>
                <span class="text-caption text-ink-3">{{ 'live.mode.inPersonHint' | transloco }}</span>
              </app-radio-card>
            </div>
            @if (mode() === 'IN_PERSON') {
              <app-form-field [label]="'live.plan.address' | transloco">
                <input appField data-testid="plan-location" maxlength="200" dir="auto" [value]="location()" (input)="location.set(value($event))" />
              </app-form-field>
            }
          </fieldset>

          <div class="flex items-center gap-3 rounded-2xl bg-surface p-4 shadow-line">
            <app-icon name="bell-ring" [size]="20" />
            <div class="min-w-0 flex-1">
              <p class="font-semibold" id="plan-reminders-label">{{ 'live.plan.remind' | transloco }}</p>
              <p class="text-caption text-ink-3">{{ 'live.plan.remindHint' | transloco }}</p>
            </div>
            <button
              type="button"
              role="switch"
              class="relative h-7 w-12 shrink-0 rounded-full transition"
              data-testid="plan-reminders"
              aria-labelledby="plan-reminders-label"
              [class]="reminders() ? 'bg-success' : 'bg-line-strong'"
              [attr.aria-checked]="reminders()"
              (click)="reminders.set(!reminders())"
            >
              <span class="absolute top-1 size-5 rounded-full bg-white transition-all" [style.inset-inline-start.px]="reminders() ? 24 : 4"></span>
            </button>
          </div>

          @if (error(); as code) {
            <p role="alert" class="font-semibold text-danger" data-testid="plan-error">{{ 'errors.' + code | transloco }}</p>
          }

          <button type="submit" appBtn size="lg" data-testid="plan-submit" [block]="true" [disabled]="!valid()" [loading]="saving()">
            {{ (sessionId() ? 'live.plan.save' : 'live.plan.submit') | transloco }}
          </button>
          @if (sessionId()) {
            <button type="button" appBtn variant="link" class="text-danger" data-testid="plan-cancel-session" (click)="cancelSession()">
              {{ 'live.actions.cancel' | transloco }}
            </button>
          }
        </form>
      }
    </section>
  `,
})
export class PlanPage {
  /** Présent en édition (`/sessions/:sessionId/edit`). */
  readonly sessionId = input<string>();

  private readonly api = inject(LiveApi);
  private readonly teacherApi = inject(TeacherApi);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly router = inject(Router);

  protected readonly weekdayList = WEEKDAYS;
  protected readonly durations = DURATIONS;

  protected readonly groups = signal<GroupView[]>([]);
  private readonly plan = signal<PlanInfo | null>(null);
  private readonly series = signal<SeriesView | null>(null);
  private readonly groupsLoaded = signal(false);
  private readonly sessionLoaded = signal(false);
  protected readonly ready = computed(() => this.groupsLoaded() && (!this.sessionId() || this.sessionLoaded()));

  protected readonly groupId = signal<string | null>(null);
  protected readonly title = signal('');
  protected readonly repeat = signal<Repeat>('weekly');
  protected readonly date = signal(todayIso());
  protected readonly weekdays = signal<Weekday[]>([weekdayOf(todayIso())]);
  protected readonly until = signal(schoolYearEnd(todayIso()));
  protected readonly startTime = signal('18:00');
  protected readonly durationMin = signal(90);
  protected readonly mode = signal<SessionMode>('ONLINE');
  protected readonly location = signal('');
  protected readonly reminders = signal(true);
  protected readonly saving = signal(false);
  protected readonly error = signal<string | null>(null);

  protected readonly freeMax = computed(() => {
    const max = this.plan()?.limits.maxLiveMinutes ?? -1;
    return max > 0 ? max : null;
  });
  protected readonly untilLabel = computed(() => longDay(this.until(), this.transloco.getActiveLang()));
  protected readonly repeatOptions = computed<SegmentedOption<Repeat>[]>(() => [
    { value: 'once', label: this.transloco.translate('live.plan.once'), testId: 'plan-repeat-once' },
    { value: 'weekly', label: this.transloco.translate('live.plan.weekly'), testId: 'plan-repeat-weekly' },
  ]);
  protected readonly valid = computed(
    () =>
      !!this.groupId() &&
      this.title().trim().length > 0 &&
      /^\d{2}:\d{2}$/.test(this.startTime()) &&
      (this.mode() === 'ONLINE' || this.location().trim().length > 0) &&
      (this.repeat() === 'once' || this.sessionId() ? ISO.test(this.date()) : true) &&
      (this.repeat() === 'weekly' ? this.weekdays().length > 0 && ISO.test(this.until()) : true),
  );

  constructor() {
    this.teacherApi.listGroups().subscribe({
      next: (list) => {
        this.groups.set(list);
        this.groupsLoaded.set(true);
      },
      error: (e) => {
        this.error.set(errorCode(e));
        this.groupsLoaded.set(true);
      },
    });
    this.teacherApi.plan().subscribe({ next: (p) => this.plan.set(p), error: () => this.plan.set(null) });
    effect((onCleanup) => {
      const id = this.sessionId();
      if (!id) return;
      const sub = this.api.session(id).subscribe({
        next: (d) => {
          const s = d.session;
          this.groupId.set(s.groupId);
          this.title.set(s.title);
          this.mode.set(s.mode);
          this.location.set(s.location ?? '');
          this.durationMin.set(s.durationMin);
          this.reminders.set(d.remindersEnabled);
          this.date.set(isoDateOf(s.startsAt));
          this.startTime.set(timeOf(s.startsAt));
          this.series.set(d.series);
          this.repeat.set(d.series ? 'weekly' : 'once');
          if (d.series) {
            this.weekdays.set(d.series.weekdays as Weekday[]);
            this.until.set(d.series.endsOn);
          }
          this.sessionLoaded.set(true);
        },
        error: (e) => {
          this.error.set(errorCode(e));
          this.sessionLoaded.set(true);
        },
      });
      onCleanup(() => sub.unsubscribe());
    });
  }

  protected value(event: Event): string {
    return (event.target as HTMLInputElement | HTMLSelectElement).value;
  }

  protected pickGroup(g: GroupView): void {
    this.groupId.set(g.id);
    if (!this.title().trim()) this.title.set(g.name);
  }

  protected toggleDay(d: Weekday): void {
    this.weekdays.update((list) => (list.includes(d) ? list.filter((x) => x !== d) : WEEKDAYS.filter((x) => x === d || list.includes(x))));
  }

  protected back(): void {
    const id = this.sessionId();
    void this.router.navigate(id ? ['/sessions', id] : ['/agenda']);
  }

  async submit(): Promise<void> {
    if (!this.valid() || this.saving()) return;
    const id = this.sessionId();
    let request$: Observable<SessionCard[]>;
    if (!id) {
      request$ = this.api.create(this.createBody());
    } else {
      let scope: UpdateScope = 'ONE';
      if (this.series()) {
        const chosen = await askScope(this.sheets, this.t('live.plan.scopeConfirm'));
        if (!chosen) return;
        scope = chosen;
      }
      request$ = this.api.update(id, scope, this.updateBody(scope));
    }
    this.saving.set(true);
    this.error.set(null);
    request$.pipe(finalize(() => this.saving.set(false))).subscribe({
      next: (cards) => {
        this.toasts.success(this.t(id ? 'live.plan.saved' : 'live.plan.planned'));
        void this.router.navigate(['/agenda'], { queryParams: cards[0] ? { date: isoDateOf(cards[0].startsAt) } : {} });
      },
      error: (e) => this.error.set(errorCode(e)),
    });
  }

  async cancelSession(): Promise<void> {
    const id = this.sessionId();
    if (!id) return;
    let scope: UpdateScope = 'ONE';
    if (this.series()) {
      const chosen = await askScope(this.sheets, this.t('live.plan.cancelConfirm'));
      if (!chosen) return;
      scope = chosen;
    } else {
      const ok = await this.sheets.confirm({
        title: this.t('live.plan.cancelTitle'), message: this.t('live.plan.cancelText'), confirmLabel: this.t('live.plan.cancelConfirm'),
        cancelLabel: this.t('live.plan.cancelKeep'), icon: 'calendar-x',
      });
      if (!ok) return;
    }
    this.api.cancel(id, scope).subscribe({
      next: () => {
        this.toasts.success(this.t('live.plan.cancelled'));
        void this.router.navigate(['/agenda']);
      },
      error: (e) => this.error.set(errorCode(e)),
    });
  }

  private createBody() {
    const once = this.repeat() === 'once';
    return {
      groupId: this.groupId()!, title: this.title().trim(), mode: this.mode(), location: this.place(), durationMin: this.durationMin(),
      remindersEnabled: this.reminders(),
      startsAt: once ? instantFromTunis(this.date(), this.startTime()) : null,
      weekdays: once ? null : [...this.weekdays()],
      startTime: once ? null : this.startTime(),
      startsOn: once ? null : todayIso(),
      endsOn: once ? null : this.until(),
    };
  }

  private updateBody(scope: UpdateScope) {
    const following = scope === 'FOLLOWING';
    return {
      title: this.title().trim(), mode: this.mode(), location: this.place(), durationMin: this.durationMin(), remindersEnabled: this.reminders(),
      startsAt: following ? null : instantFromTunis(this.date(), this.startTime()),
      weekdays: following ? [...this.weekdays()] : null,
      startTime: following ? this.startTime() : null,
      endsOn: following ? this.until() : null,
    };
  }

  private place(): string | null {
    return this.mode() === 'IN_PERSON' ? this.location().trim() : null;
  }

  private t(key: string): string {
    return this.transloco.translate(key);
  }
}
```

- [ ] **Step 5: Ajouter les routes**

Dans `app.routes.ts`, **avant** la route `agenda` :
```ts
  {
    path: 'agenda/new',
    canActivate: [authGuard, onboardedGuard, roleGuard('TEACHER')],
    loadComponent: () => import('./features/live/plan.page').then((m) => m.PlanPage),
  },
  {
    path: 'sessions/:sessionId/edit',
    canActivate: [authGuard, onboardedGuard, roleGuard('TEACHER')],
    loadComponent: () => import('./features/live/plan.page').then((m) => m.PlanPage),
  },
```

- [ ] **Step 6: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS.

- [ ] **Step 7: Point de contrôle (pas de commit)**

Fichiers créés : `features/live/{scope-sheet.component.ts,plan.page.ts,plan.page.spec.ts}`. Modifié : `app.routes.ts`.

---

## Task 8: Frontend — détail de séance, absence prévenue, points d'entrée (« Prochaine séance », bandeau « En direct »)

**Files:**
- Create: `elearn-frontend/src/app/features/live/absence-sheet.component.ts`
- Create: `elearn-frontend/src/app/features/live/session-detail.page.ts`, `session-detail.page.spec.ts`
- Modify: `elearn-frontend/src/app/features/live/live-fixtures.ts` (ajout de `detail()`)
- Create: `elearn-frontend/src/app/features/live/next-session.component.ts`, `next-session.component.spec.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`
- Modify: `elearn-frontend/src/app/features/teacher/groups-list.page.ts`, `groups-list.page.spec.ts`
- Modify: `elearn-frontend/src/app/features/student/my-groups.page.ts`, `my-groups.page.spec.ts`

**Interfaces:**
- Consumes: `LiveApi.session/notifyAbsence/withdrawAbsence/agenda`, `session-labels.ts` (`ctaFor`, `ctaLink`, `attendanceTone`), `live-time.ts`, `SheetService.open`, `ToastService`.
- Produces:
  - `AbsenceSheetComponent` + `askAbsenceReason(sheets, name): Promise<{ reason: string | null } | undefined>` (testids `excuse-reason`, `excuse-submit`).
  - `SessionDetailPage` sur `/sessions/:sessionId` (testids `detail-title`, `detail-status`, `detail-when`, `detail-cta`, `detail-edit`, `detail-attendance`, `detail-homework`, `detail-child` (+ `data-student-id`), `detail-child-status`, `detail-excuse`, `detail-excused`, `detail-excuse-withdraw`, `detail-cancelled`, `detail-next`, `detail-links`, `detail-error`). Le bloc support (`detail-material`, `detail-download`) est ajouté par la tâche 17, quand le module `files` existe.
  - `<app-next-session>` (testids `next-session`, `live-banner`, `live-banner-cta`), rafraîchi toutes les 60 s.

- [ ] **Step 1: Écrire les tests qui échouent**

Ajouter à `src/app/features/live/live-fixtures.ts` (import `SessionDetail` depuis `../../core/api/api.types`) :
```ts
export function detail(over: Partial<SessionDetail> = {}): SessionDetail {
  return {
    session: card(), teacherId: 't1', remindersEnabled: true, startedAt: null, endedAt: null, homework: null, material: null,
    summarySentAt: null, attendanceValidatedAt: null, nextStartsAt: null, series: null, children: [], ...over,
  };
}
```

`src/app/features/live/session-detail.page.spec.ts` :
```ts
import { Dialog } from '@angular/cdk/dialog';
import { HttpErrorResponse } from '@angular/common/http';
import { ApplicationRef } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { of, throwError } from 'rxjs';
import { all, click, el, settle, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { LiveApi } from './live.api';
import { SessionDetailPage } from './session-detail.page';
import { card, detail } from './live-fixtures';

describe('SessionDetailPage', () => {
  let api: Record<string, ReturnType<typeof vi.fn>>;

  async function render() {
    const fixture = TestBed.createComponent(SessionDetailPage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    return fixture;
  }

  beforeEach(async () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-10-06T16:50:00Z'));
    api = { session: vi.fn(), notifyAbsence: vi.fn(), withdrawAbsence: vi.fn() };
    await TestBed.configureTestingModule({
      imports: [SessionDetailPage, translocoTesting()],
      providers: [provideRouter([]), { provide: LiveApi, useValue: api }],
    }).compileComponents();
  });

  afterEach(() => {
    TestBed.inject(Dialog).closeAll();
    vi.useRealTimers();
  });

  it('gives the teacher edit and start actions', async () => {
    api['session'].mockReturnValue(of(detail()));
    const fixture = await render();
    expect(el(fixture, '[data-testid=detail-title]').textContent).toContain('Maths');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=detail-edit]').getAttribute('href')).toBe('/sessions/s1/edit');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=detail-cta]').getAttribute('href')).toBe('/sessions/s1/lobby');
  });

  it('shows the student attendance and homework of an ended session', async () => {
    api['session'].mockReturnValue(of(detail({
      session: card({ viewerRole: 'STUDENT', status: 'ENDED', attendance: 'LATE' }), homework: 'Exercices 4 à 7', nextStartsAt: '2026-10-08T17:00:00Z',
    })));
    const fixture = await render();
    expect(el(fixture, '[data-testid=detail-attendance]').textContent).toContain('live.attendance.LATE');
    expect(el(fixture, '[data-testid=detail-homework]').textContent).toContain('Exercices 4 à 7');
    expect(el(fixture, '[data-testid=detail-next]').textContent).toContain('live.detail.next');
    expect(all(fixture, '[data-testid=detail-cta]')).toHaveLength(0);
  });

  it('lets a parent notify then withdraw an absence', async () => {
    const child = { studentId: 'c1', displayName: 'Yasmine', absenceNoticed: false, reason: null, attendance: null };
    api['session'].mockReturnValue(of(detail({ session: card({ viewerRole: 'PARENT' }), children: [child] })));
    api['notifyAbsence'].mockReturnValue(of(detail({ session: card({ viewerRole: 'PARENT' }), children: [{ ...child, absenceNoticed: true, reason: 'Malade' }] })));
    api['withdrawAbsence'].mockReturnValue(of(detail({ session: card({ viewerRole: 'PARENT' }), children: [child] })));
    const fixture = await render();
    click(fixture, '[data-testid=detail-excuse]');
    await TestBed.inject(ApplicationRef).whenStable();
    const textarea = document.querySelector('[data-testid=excuse-reason]') as HTMLTextAreaElement;
    textarea.value = 'Malade';
    textarea.dispatchEvent(new Event('input'));
    (document.querySelector('[data-testid=excuse-submit]') as HTMLElement).click();
    await settle(fixture);
    expect(api['notifyAbsence']).toHaveBeenCalledWith('s1', { childId: 'c1', reason: 'Malade' });
    expect(el(fixture, '[data-testid=detail-excused]').textContent).toContain('live.detail.excused');
    click(fixture, '[data-testid=detail-excuse-withdraw]');
    await settle(fixture);
    expect(api['withdrawAbsence']).toHaveBeenCalledWith('s1', 'c1');
  });

  it('shows the excused status of a child after the session', async () => {
    api['session'].mockReturnValue(of(detail({
      session: card({ viewerRole: 'PARENT', status: 'ENDED' }),
      children: [{ studentId: 'c1', displayName: 'Yasmine', absenceNoticed: true, reason: null, attendance: 'EXCUSED' }],
    })));
    const fixture = await render();
    expect(el(fixture, '[data-testid=detail-child-status]').textContent).toContain('live.attendance.EXCUSED');
    expect(all(fixture, '[data-testid=detail-excuse]')).toHaveLength(0);
  });

  it('shows cancelled sessions and typed errors', async () => {
    api['session'].mockReturnValue(of(detail({ session: card({ status: 'CANCELLED' }) })));
    let fixture = await render();
    expect(text(fixture)).toContain('live.detail.cancelledText');
    api['session'].mockReturnValue(throwError(() => new HttpErrorResponse({ status: 404, error: { code: 'NOT_FOUND' } })));
    fixture = await render();
    expect(el(fixture, '[data-testid=detail-error]').textContent).toContain('errors.NOT_FOUND');
  });
});
```
`src/app/features/live/next-session.component.spec.ts` :
```ts
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { of } from 'rxjs';
import { all, el, settle } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { LiveApi } from './live.api';
import { NextSessionComponent } from './next-session.component';
import { card } from './live-fixtures';

describe('NextSessionComponent', () => {
  const agenda = vi.fn();

  beforeEach(async () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-10-06T16:50:00Z'));
    agenda.mockReset();
    await TestBed.configureTestingModule({
      imports: [NextSessionComponent, translocoTesting()],
      providers: [provideRouter([]), { provide: LiveApi, useValue: { agenda } }],
    }).compileComponents();
  });

  afterEach(() => vi.useRealTimers());

  it('shows the live banner with a join action', async () => {
    agenda.mockReturnValue(of([card({ viewerRole: 'STUDENT', status: 'LIVE' }), card({ id: 's2' })]));
    const fixture = TestBed.createComponent(NextSessionComponent);
    await settle(fixture);
    expect(agenda).toHaveBeenCalledWith('2026-10-06', '2026-10-19');
    expect(el(fixture, '[data-testid=live-banner]').getAttribute('role')).toBe('status');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=live-banner-cta]').getAttribute('href')).toBe('/sessions/s1/lobby');
  });

  it('shows the next session otherwise, and nothing when empty', async () => {
    agenda.mockReturnValue(of([card({ id: 's2', startsAt: '2026-10-08T17:00:00Z', endsAt: '2026-10-08T18:30:00Z' })]));
    let fixture = TestBed.createComponent(NextSessionComponent);
    await settle(fixture);
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=next-session]').getAttribute('href')).toBe('/sessions/s2');
    agenda.mockReturnValue(of([]));
    fixture = TestBed.createComponent(NextSessionComponent);
    await settle(fixture);
    expect(all(fixture, '[data-testid=next-session], [data-testid=live-banner]')).toHaveLength(0);
  });
});
```
Dans `groups-list.page.spec.ts` et `my-groups.page.spec.ts`, ajouter aux `providers` du `TestBed` :
```ts
        { provide: LiveApi, useValue: { agenda: () => of([]) } },
```
avec `import { LiveApi } from '../live/live.api';` (et `of` depuis `rxjs` s'il n'est pas déjà importé).

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./session-detail.page`, `./next-session.component` introuvables).

- [ ] **Step 3: Écrire la feuille d'absence**

`src/app/features/live/absence-sheet.component.ts` :
```ts
import { DIALOG_DATA, DialogRef } from '@angular/cdk/dialog';
import { ChangeDetectionStrategy, Component, inject, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { firstValueFrom } from 'rxjs';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { SheetService } from '../../shared/ui/sheet.service';

interface AbsenceSheetData {
  titleId: string;
  name: string;
}

export interface AbsenceAnswer {
  reason: string | null;
}

@Component({
  selector: 'app-absence-sheet',
  imports: [TranslocoPipe, ButtonComponent, FieldDirective, FormFieldComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex flex-col gap-4' },
  template: `
    <h2 [id]="data.titleId" class="font-display text-[20px] font-bold" dir="auto">{{ 'live.detail.excuseTitle' | transloco: { name: data.name } }}</h2>
    <app-form-field [label]="'live.detail.excuseReason' | transloco">
      <textarea appField rows="3" maxlength="300" dir="auto" data-testid="excuse-reason" [value]="reason()" (input)="reason.set($any($event.target).value)"></textarea>
    </app-form-field>
    <div class="grid grid-cols-2 gap-2">
      <button type="button" appBtn variant="soft" (click)="ref.close()">{{ 'common.cancel' | transloco }}</button>
      <button type="button" appBtn data-testid="excuse-submit" (click)="ref.close({ reason: reason().trim() || null })">{{ 'live.detail.excuseSend' | transloco }}</button>
    </div>
  `,
})
export class AbsenceSheetComponent {
  protected readonly data = inject<AbsenceSheetData>(DIALOG_DATA);
  protected readonly ref = inject<DialogRef<AbsenceAnswer>>(DialogRef);
  protected readonly reason = signal('');
}

export function askAbsenceReason(sheets: SheetService, name: string): Promise<AbsenceAnswer | undefined> {
  const titleId = 'absence-sheet-title';
  const ref = sheets.open<AbsenceAnswer, AbsenceSheetData>(AbsenceSheetComponent, { data: { titleId, name }, ariaLabelledBy: titleId });
  return firstValueFrom(ref.closed);
}
```

- [ ] **Step 4: Écrire la page de détail**

`src/app/features/live/session-detail.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AttendanceStatus, ChildSessionStatus, SessionDetail } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { BadgeComponent } from '../../shared/ui/badge.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { StateScreenComponent } from '../../shared/ui/state-screen.component';
import { ToastService } from '../../shared/ui/toast.service';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { askAbsenceReason } from './absence-sheet.component';
import { LiveApi } from './live.api';
import { formatDate, longDay, timeOf } from './live-time';
import { attendanceTone, ctaFor, ctaLink, DEFAULT_COLOR } from './session-labels';

@Component({
  selector: 'app-session-detail-page',
  imports: [
    RouterLink, TranslocoPipe, BadgeComponent, ButtonComponent, IconComponent, SkeletonComponent, StateScreenComponent, TopBarComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[640px] flex-col gap-5">
      <app-top-bar class="-mx-3" [headingLevel]="2" (back)="back()" />
      @if (error(); as code) {
        <div data-testid="detail-error">
          <app-state-screen tone="neutral" icon="calendar-x" [title]="'live.loadError' | transloco" [text]="'errors.' + code | transloco" />
        </div>
      } @else if (detail(); as d) {
        <article class="relative overflow-hidden rounded-[20px] bg-surface p-5 ps-6 shadow-card">
          <span class="absolute inset-y-0 start-0 w-1.5" aria-hidden="true" [style.background]="d.session.groupColor ?? defaultColor"></span>
          <p dir="auto" class="text-small text-ink-3">{{ d.session.groupName }}</p>
          <h1 dir="auto" class="font-display text-h1 font-bold" data-testid="detail-title">{{ d.session.title }}</h1>
          <p class="mt-1 text-ink-2" data-testid="detail-when">
            {{ day() }} · <bdi dir="ltr">{{ time(d.session.startsAt) }} – {{ time(d.session.endsAt) }}</bdi>
          </p>
          <p class="mt-1 flex items-center gap-1.5 text-small text-ink-2">
            <app-icon [name]="d.session.mode === 'ONLINE' ? 'video' : 'map-pin'" [size]="16" />
            @if (d.session.mode === 'ONLINE') { {{ 'live.mode.ONLINE' | transloco }} } @else { <span dir="auto">{{ d.session.location }}</span> }
          </p>
          <p dir="auto" class="mt-1 text-small text-ink-2">{{ 'live.detail.with' | transloco: { name: d.session.teacherName } }}</p>
          <div class="mt-3 flex flex-wrap gap-2" data-testid="detail-status">
            <app-badge [tone]="d.session.status === 'LIVE' ? 'expired' : d.session.status === 'CANCELLED' ? 'revoked' : 'neutral'">
              {{ 'live.status.' + d.session.status | transloco }}
            </app-badge>
            @if (d.session.attendance; as a) {
              <app-badge [tone]="tone(a)" data-testid="detail-attendance">{{ 'live.attendance.label' | transloco }} : {{ 'live.attendance.' + a | transloco }}</app-badge>
            }
          </div>
        </article>

        @if (d.session.status === 'CANCELLED') {
          <p role="status" class="rounded-2xl bg-canvas p-4 font-semibold text-ink-2" data-testid="detail-cancelled">{{ 'live.detail.cancelledText' | transloco }}</p>
        }

        @if (cta(); as kind) {
          <a appBtn size="lg" data-testid="detail-cta" [block]="true" [variant]="kind === 'start' ? 'danger' : 'primary'" [routerLink]="link(kind)">
            <app-icon [name]="kind === 'rollCall' ? 'clipboard-check' : 'video'" [size]="20" /> {{ 'live.actions.' + kind | transloco }}
          </a>
        }
        @if (d.session.viewerRole === 'TEACHER') {
          <div class="flex flex-wrap gap-2" data-testid="detail-links">
            @if (d.session.status === 'SCHEDULED') {
              <a appBtn variant="secondary" size="sm" data-testid="detail-edit" [routerLink]="['/sessions', d.session.id, 'edit']">
                <app-icon name="pencil" [size]="16" /> {{ 'live.actions.edit' | transloco }}
              </a>
            }
            @if (d.session.status === 'ENDED') {
              <a appBtn variant="secondary" size="sm" [routerLink]="['/sessions', d.session.id, 'attendance']">{{ 'live.detail.attendance' | transloco }}</a>
              <a appBtn variant="secondary" size="sm" [routerLink]="['/sessions', d.session.id, 'summary']">{{ 'live.detail.summary' | transloco }}</a>
            }
          </div>
        }

        @for (c of d.children; track c.studentId) {
          <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-line" data-testid="detail-child" [attr.data-student-id]="c.studentId">
            <h2 dir="auto" class="font-display text-[17px] font-bold">{{ 'live.detail.childAttendance' | transloco: { name: c.displayName } }}</h2>
            <p data-testid="detail-child-status">
              @if (c.attendance; as a) {
                <app-badge [tone]="tone(a)">{{ 'live.attendance.' + a | transloco }}</app-badge>
              } @else if (d.session.status === 'ENDED') {
                <span class="text-small text-ink-3">{{ 'live.detail.attendancePending' | transloco }}</span>
              }
            </p>
            @if (c.absenceNoticed) {
              <p class="flex items-center gap-2 font-semibold text-success-ink" data-testid="detail-excused">
                <app-icon name="circle-check" [size]="18" /> {{ 'live.detail.excused' | transloco }}
              </p>
              @if (c.reason) { <p dir="auto" class="text-small text-ink-2">{{ c.reason }}</p> }
              @if (canExcuse()) {
                <button type="button" appBtn variant="link" data-testid="detail-excuse-withdraw" (click)="withdraw(c)">{{ 'live.detail.excuseWithdraw' | transloco }}</button>
              }
            } @else if (canExcuse()) {
              <button type="button" appBtn variant="secondary" data-testid="detail-excuse" (click)="excuse(c)">
                <app-icon name="message-square" [size]="18" /> {{ 'live.detail.excuse' | transloco }}
              </button>
            }
          </section>
        }

        @if (d.homework) {
          <section class="rounded-[18px] bg-warning-tint p-4 shadow-[inset_0_0_0_1px_#E0CA90]" data-testid="detail-homework">
            <h2 class="flex items-center gap-2 font-display text-[17px] font-bold"><app-icon name="notebook-pen" [size]="18" />{{ 'live.detail.homework' | transloco }}</h2>
            <p dir="auto" class="mt-1 whitespace-pre-line">{{ d.homework }}</p>
          </section>
        }
        <!-- bloc support : tâche 17 -->
        @if (d.nextStartsAt; as next) {
          <p class="flex items-center gap-2 text-ink-2" data-testid="detail-next">
            <app-icon name="calendar" [size]="18" /> {{ 'live.detail.next' | transloco: { date: nextLabel(next) } }}
          </p>
        }
      } @else {
        <app-skeleton [h]="180" [r]="20" />
        <app-skeleton [h]="56" [r]="28" />
      }
    </section>
  `,
})
export class SessionDetailPage {
  readonly sessionId = input.required<string>();

  private readonly api = inject(LiveApi);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly router = inject(Router);

  protected readonly detail = signal<SessionDetail | null>(null);
  protected readonly error = signal<string | null>(null);
  protected readonly defaultColor = DEFAULT_COLOR;
  protected readonly time = timeOf;

  protected readonly cta = computed(() => {
    const d = this.detail();
    return d ? ctaFor(d.session, new Date()) : null;
  });
  protected readonly day = computed(() => {
    const d = this.detail();
    return d ? longDay(d.session.startsAt, this.language.lang()) : '';
  });
  /** L'absence se prévient tant que la séance n'a pas commencé (même règle que le backend). */
  protected readonly canExcuse = computed(() => {
    const d = this.detail();
    return !!d && d.session.status === 'SCHEDULED' && new Date(d.session.startsAt) > new Date();
  });

  constructor() {
    effect((onCleanup) => {
      const id = this.sessionId();
      this.detail.set(null);
      this.error.set(null);
      const sub = this.api.session(id).subscribe({ next: (d) => this.detail.set(d), error: (e) => this.error.set(errorCode(e)) });
      onCleanup(() => sub.unsubscribe());
    });
  }

  protected link(kind: 'start' | 'join' | 'rollCall'): string[] {
    return ctaLink(this.detail()!.session, kind);
  }

  protected tone(status: AttendanceStatus) {
    return attendanceTone(status);
  }

  protected nextLabel(instant: string): string {
    return `${formatDate(instant, this.language.lang(), { weekday: 'long', day: 'numeric', month: 'long' })} · ${timeOf(instant)}`;
  }

  protected back(): void {
    void this.router.navigate(['/agenda']);
  }

  async excuse(child: ChildSessionStatus): Promise<void> {
    const answer = await askAbsenceReason(this.sheets, child.displayName);
    if (!answer) return;
    this.api.notifyAbsence(this.sessionId(), { childId: child.studentId, reason: answer.reason }).subscribe({
      next: (d) => {
        this.detail.set(d);
        this.toasts.success(this.transloco.translate('live.detail.excuseSent'));
      },
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }

  withdraw(child: ChildSessionStatus): void {
    this.api.withdrawAbsence(this.sessionId(), child.studentId).subscribe({
      next: (d) => {
        this.detail.set(d);
        this.toasts.success(this.transloco.translate('live.detail.excuseWithdrawn'));
      },
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }

}
```

- [ ] **Step 5: Écrire le composant « Prochaine séance / En direct »**

`src/app/features/live/next-session.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, inject, signal } from '@angular/core';
import { RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { LiveApi } from './live.api';
import { addDays, formatDate, timeOf, todayIso } from './live-time';
import { CtaKind, ctaFor, ctaLink } from './session-labels';

const REFRESH_MS = 60_000;

/** Bandeau « En direct · Rejoindre » (repli in-app des notifications) ou carte « Prochaine séance ». */
@Component({
  selector: 'app-next-session',
  imports: [RouterLink, TranslocoPipe, ButtonComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (live(); as s) {
      <div role="status" class="flex items-center gap-3 rounded-[18px] bg-danger p-4 text-white" data-testid="live-banner">
        <span class="size-2.5 shrink-0 animate-pulse rounded-full bg-white" aria-hidden="true"></span>
        <p dir="auto" class="min-w-0 flex-1 truncate font-semibold">{{ 'live.banner.live' | transloco: { title: s.title } }}</p>
        @if (action(s); as kind) {
          <a appBtn variant="secondary" size="sm" data-testid="live-banner-cta" [routerLink]="link(s, kind)">
            {{ (kind === 'start' ? 'live.banner.start' : 'live.banner.join') | transloco }}
          </a>
        }
      </div>
    } @else if (next(); as s) {
      <a class="flex items-center gap-3 rounded-[18px] bg-surface p-4 shadow-line" data-testid="next-session" [routerLink]="['/sessions', s.id]">
        <app-icon name="calendar" [size]="22" />
        <span class="min-w-0 flex-1">
          <span class="block text-caption font-semibold text-ink-3">{{ 'live.banner.next' | transloco }}</span>
          <span dir="auto" class="block truncate font-semibold">{{ s.title }}</span>
          <span class="block text-small text-ink-2">{{ 'live.banner.nextAt' | transloco: { date: day(s.startsAt), time: time(s.startsAt) } }}</span>
        </span>
        <app-icon name="chev" [size]="20" />
      </a>
    }
  `,
})
export class NextSessionComponent {
  private readonly api = inject(LiveApi);
  private readonly language = inject(LanguageService);
  private readonly sessions = signal<SessionCard[]>([]);
  private readonly now = signal(new Date());

  protected readonly live = computed(() => this.sessions().find((s) => s.status === 'LIVE' && s.viewerRole !== 'PARENT') ?? null);
  protected readonly next = computed(
    () => this.sessions().find((s) => s.status === 'SCHEDULED' && new Date(s.endsAt) > this.now()) ?? null,
  );
  protected readonly time = timeOf;

  constructor() {
    this.load();
    const timer = setInterval(() => this.load(), REFRESH_MS);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));
  }

  protected action(s: SessionCard): CtaKind | null {
    return ctaFor(s, this.now());
  }

  protected link(s: SessionCard, kind: CtaKind): string[] {
    return ctaLink(s, kind);
  }

  protected day(instant: string): string {
    return formatDate(instant, this.language.lang(), { weekday: 'long', day: 'numeric', month: 'long' });
  }

  private load(): void {
    this.now.set(new Date());
    const today = todayIso();
    this.api.agenda(today, addDays(today, 13)).subscribe({ next: (list) => this.sessions.set(list), error: () => undefined });
  }
}
```

- [ ] **Step 6: Brancher la route et les points d'entrée**

Dans `app.routes.ts`, **après** la route `sessions/:sessionId/edit` :
```ts
  {
    path: 'sessions/:sessionId',
    canActivate: [authGuard, onboardedGuard],
    loadComponent: () => import('./features/live/session-detail.page').then((m) => m.SessionDetailPage),
  },
```
Dans `features/teacher/groups-list.page.ts` : ajouter `NextSessionComponent` (import `../live/next-session.component`) au tableau `imports`, puis insérer `<app-next-session />` juste **après** le bloc `@if (plan(); as p) { <app-plan-banner … /> }`.
Dans `features/student/my-groups.page.ts` : ajouter `NextSessionComponent` au tableau `imports`, puis insérer `<app-next-session />` juste **après** la balise fermante `</header>` dans les deux variantes (primaire et collège/lycée).

- [ ] **Step 7: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS (dont `groups-list.page.spec.ts` et `my-groups.page.spec.ts` inchangés hormis le fournisseur `LiveApi`).

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `features/live/{absence-sheet.component.ts,session-detail.page.ts,session-detail.page.spec.ts,next-session.component.ts,next-session.component.spec.ts}`. Modifiés : `app.routes.ts`, `features/teacher/groups-list.page.ts`, `groups-list.page.spec.ts`, `features/student/my-groups.page.ts`, `my-groups.page.spec.ts`.

---
# Livraison L2 — Salle : jetons, attente, démarrage/fin, interactions, webhooks, limite FREE

## Task 9: Backend — port `LiveKitGateway`, fenêtres d'ouverture et jetons

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{LiveKitProperties,TokenRequest,RoomParticipant,LiveKitWebhookEvent,LiveKitGateway,LiveKitTokens,LiveKitWebhooks,LiveKitSdkGateway,SessionWindows,RoomControlService}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/{RoomController,LiveToken}.java`
- Create: `elearn-backend/src/test/java/tn/elearn/live/internal/{FakeLiveKitGateway,SessionWindowsTest,LiveKitTokensTest}.java`
- Create: `elearn-backend/src/test/java/tn/elearn/live/TokenTest.java`
- Modify: `elearn-backend/src/test/java/tn/elearn/TestSupportConfig.java`

**Interfaces:**
- Consumes: tâches 3-4 (`SessionAccess`, `LiveSessionRepository`, `AgendaService.detail`, `TestLive`), `io.livekit.server.*` (SDK 0.16.0), `MutableClock`.
- Produces:
  - `LiveKitProperties(String url, String apiKey, String apiSecret)` (`elearn.livekit`), `apiUrl()` (= `url` avec `ws` → `http`).
  - `TokenRequest(String room, String identity, String name, ParticipantRole role, boolean waiting, Instant expiresAt)`.
  - `RoomParticipant(String identity, List<String> microphoneTrackSids)`.
  - `LiveKitWebhookEvent(@Nullable String id, String event, @Nullable String room, @Nullable String identity, @Nullable Instant createdAt)`.
  - `LiveKitGateway` : `String url()`, `String createToken(TokenRequest)`, `List<RoomParticipant> listParticipants(String room)`, `void grantLiveStudent(String room, String identity)` (UpdateParticipant), `void mutePublishedTrack(String room, String identity, String trackSid)`, `void removeParticipant(String room, String identity)`, `void sendData(String room, String json)`, `void deleteRoom(String room)`, `LiveKitWebhookEvent parseWebhook(String body, String authorization)` (`UNAUTHENTICATED` si signature invalide).
  - `LiveKitTokens(apiKey, apiSecret).create(TokenRequest) : String` ; `LiveKitWebhooks(apiKey, apiSecret).parse(body, authorization)`.
  - `SessionWindows` : `TEACHER_EARLY` (15 min), `STUDENT_EARLY` (10 min), `TOKEN_GRACE` (30 min), `boolean join(SessionMode, SessionStatus, Instant startsAt, int durationMin, boolean teacher, Instant now)` (renvoie `waiting`), `void checkStart(…)`, `Instant tokenExpiry(Instant startsAt, int durationMin, Instant now)`.
  - `RoomControlService.issueToken(CurrentUser, UUID) : LiveToken`.
  - Endpoint `POST /api/live/sessions/{sessionId}/token` (`issueToken`) → `LiveToken(String url, String token, ParticipantRole role, boolean waiting)`.
  - Test : `FakeLiveKitGateway` (bean `@Primary`) : `setParticipants(String room, List<RoomParticipant>)`, `callsFor(String room) : List<String>` (formats `grant:<room>:<id>`, `mute:<room>:<id>:<sid>`, `remove:<room>:<id>`, `data:<room>:<json>`, `delete:<room>`).

- [ ] **Step 1: Écrire les tests unitaires (ils échouent)**

`src/test/java/tn/elearn/live/internal/SessionWindowsTest.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.Test;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class SessionWindowsTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    static ErrorCode joinError(SessionMode mode, SessionStatus status, boolean teacher, Instant now) {
        try {
            SessionWindows.join(mode, status, STARTS, 90, teacher, now);
            return null;
        } catch (BusinessException e) {
            return e.code();
        }
    }

    @Test
    void teacherOpensFifteenMinutesBefore() {
        assertThat(joinError(SessionMode.ONLINE, SessionStatus.SCHEDULED, true, STARTS.minus(Duration.ofMinutes(16)))).isEqualTo(ErrorCode.SESSION_NOT_OPEN_YET);
        assertThat(SessionWindows.join(SessionMode.ONLINE, SessionStatus.SCHEDULED, STARTS, 90, true, STARTS.minus(Duration.ofMinutes(15)))).isFalse();
    }

    @Test
    void studentWaitsFromTenMinutesBeforeThenJoinsWhenLive() {
        assertThat(joinError(SessionMode.ONLINE, SessionStatus.SCHEDULED, false, STARTS.minus(Duration.ofMinutes(11)))).isEqualTo(ErrorCode.SESSION_NOT_OPEN_YET);
        assertThat(SessionWindows.join(SessionMode.ONLINE, SessionStatus.SCHEDULED, STARTS, 90, false, STARTS.minus(Duration.ofMinutes(10)))).isTrue();
        assertThat(SessionWindows.join(SessionMode.ONLINE, SessionStatus.LIVE, STARTS, 90, false, STARTS.plus(Duration.ofHours(3)))).isFalse();
    }

    @Test
    void closesAfterEndCancellationAndForInPerson() {
        assertThat(joinError(SessionMode.ONLINE, SessionStatus.SCHEDULED, false, STARTS.plus(Duration.ofMinutes(90)))).isEqualTo(ErrorCode.SESSION_ENDED);
        assertThat(joinError(SessionMode.ONLINE, SessionStatus.ENDED, true, STARTS)).isEqualTo(ErrorCode.SESSION_ENDED);
        assertThat(joinError(SessionMode.ONLINE, SessionStatus.CANCELLED, true, STARTS)).isEqualTo(ErrorCode.SESSION_CANCELLED);
        assertThat(joinError(SessionMode.IN_PERSON, SessionStatus.SCHEDULED, true, STARTS)).isEqualTo(ErrorCode.IN_PERSON_SESSION);
    }

    @Test
    void startWindowMatchesTheTeacherWindow() {
        assertThatThrownBy(() -> SessionWindows.checkStart(SessionMode.ONLINE, SessionStatus.SCHEDULED, STARTS, 90, STARTS.minus(Duration.ofMinutes(16))))
                .extracting(e -> ((BusinessException) e).code()).isEqualTo(ErrorCode.SESSION_NOT_OPEN_YET);
        SessionWindows.checkStart(SessionMode.ONLINE, SessionStatus.SCHEDULED, STARTS, 90, STARTS.plus(Duration.ofMinutes(89)));
        SessionWindows.checkStart(SessionMode.ONLINE, SessionStatus.LIVE, STARTS, 90, STARTS.plus(Duration.ofHours(5)));
    }

    @Test
    void tokenLastsUntilThirtyMinutesAfterPlannedEnd() {
        assertThat(SessionWindows.tokenExpiry(STARTS, 90, STARTS)).isEqualTo(Instant.parse("2026-10-06T19:00:00Z"));
        Instant late = Instant.parse("2026-10-06T19:10:00Z");
        assertThat(SessionWindows.tokenExpiry(STARTS, 90, late)).isEqualTo(late.plus(Duration.ofMinutes(5)));
    }
}
```
`src/test/java/tn/elearn/live/internal/LiveKitTokensTest.java` :
```java
package tn.elearn.live.internal;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Instant;
import java.util.Base64;
import org.junit.jupiter.api.Test;
import tn.elearn.live.ParticipantRole;

import static org.assertj.core.api.Assertions.assertThat;

class LiveKitTokensTest {

    static final LiveKitTokens TOKENS = new LiveKitTokens("devkey", "elearn-dev-livekit-secret-0123456789abcdef");
    static final Instant EXP = Instant.parse("2026-10-06T19:00:00Z");

    static JsonNode claims(String jwt) throws Exception {
        return new ObjectMapper().readTree(Base64.getUrlDecoder().decode(jwt.split("\\.")[1]));
    }

    @Test
    void teacherTokenIsRoomAdminWithScreenShare() throws Exception {
        JsonNode c = claims(TOKENS.create(new TokenRequest("s-1", "teacher-1", "Sami", ParticipantRole.TEACHER, false, EXP)));
        assertThat(c.get("sub").asText()).isEqualTo("teacher-1");
        assertThat(c.get("name").asText()).isEqualTo("Sami");
        assertThat(c.get("exp").asLong()).isEqualTo(EXP.getEpochSecond());
        assertThat(new ObjectMapper().readTree(c.get("metadata").asText()).get("role").asText()).isEqualTo("TEACHER");
        JsonNode video = c.get("video");
        assertThat(video.get("room").asText()).isEqualTo("s-1");
        assertThat(video.get("roomAdmin").asBoolean()).isTrue();
        assertThat(video.get("canPublishSources").toString()).contains("screen_share");
    }

    @Test
    void waitingStudentCanOnlySendData() throws Exception {
        JsonNode video = claims(TOKENS.create(new TokenRequest("s-1", "student-1", "Rania", ParticipantRole.STUDENT, true, EXP))).get("video");
        assertThat(video.get("canPublish").asBoolean()).isFalse();
        assertThat(video.get("canSubscribe").asBoolean()).isFalse();
        assertThat(video.get("canPublishData").asBoolean()).isTrue();
        assertThat(video.has("roomAdmin")).isFalse();
    }

    @Test
    void liveStudentPublishesCameraAndMicrophoneOnly() throws Exception {
        JsonNode video = claims(TOKENS.create(new TokenRequest("s-1", "student-1", "Rania", ParticipantRole.STUDENT, false, EXP))).get("video");
        assertThat(video.get("canPublish").asBoolean()).isTrue();
        assertThat(video.get("canSubscribe").asBoolean()).isTrue();
        assertThat(video.get("canPublishSources").toString()).contains("camera").contains("microphone").doesNotContain("screen_share");
    }
}
```

- [ ] **Step 2: Écrire le double et le test d'intégration (ils échouent)**

`src/test/java/tn/elearn/live/internal/FakeLiveKitGateway.java` :
```java
package tn.elearn.live.internal;

import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;

/** Double de LiveKit : jetons et webhooks réels (sans réseau), appels serveur enregistrés. */
public class FakeLiveKitGateway implements LiveKitGateway {

    private final List<String> calls = new CopyOnWriteArrayList<>();
    private final Map<String, List<RoomParticipant>> participants = new ConcurrentHashMap<>();
    private final LiveKitTokens tokens;
    private final LiveKitWebhooks webhooks;
    private final String url;

    public FakeLiveKitGateway(LiveKitProperties props) {
        this.tokens = new LiveKitTokens(props.apiKey(), props.apiSecret());
        this.webhooks = new LiveKitWebhooks(props.apiKey(), props.apiSecret());
        this.url = props.url();
    }

    public void setParticipants(String room, List<RoomParticipant> list) {
        participants.put(room, List.copyOf(list));
    }

    public List<String> callsFor(String room) {
        return calls.stream().filter(c -> c.contains(":" + room)).toList();
    }

    @Override public String url() { return url; }
    @Override public String createToken(TokenRequest request) { return tokens.create(request); }
    @Override public List<RoomParticipant> listParticipants(String room) { return participants.getOrDefault(room, List.of()); }
    @Override public void grantLiveStudent(String room, String identity) { calls.add("grant:" + room + ":" + identity); }
    @Override public void mutePublishedTrack(String room, String identity, String trackSid) { calls.add("mute:" + room + ":" + identity + ":" + trackSid); }
    @Override public void removeParticipant(String room, String identity) { calls.add("remove:" + room + ":" + identity); }
    @Override public void sendData(String room, String json) { calls.add("data:" + room + ":" + json); }
    @Override public void deleteRoom(String room) { calls.add("delete:" + room); }
    @Override public LiveKitWebhookEvent parseWebhook(String body, String authorization) { return webhooks.parse(body, authorization); }
}
```
Dans `TestSupportConfig.java`, ajouter :
```java
    @Bean
    @Primary
    tn.elearn.live.internal.FakeLiveKitGateway fakeLiveKitGateway(tn.elearn.live.internal.LiveKitProperties props) {
        return new tn.elearn.live.internal.FakeLiveKitGateway(props);
    }
```
`src/test/java/tn/elearn/live/TokenTest.java` :
```java
package tn.elearn.live;

import com.fasterxml.jackson.databind.JsonNode;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.ResultActions;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;
import tn.elearn.live.internal.LiveSessionEntity;
import tn.elearn.live.internal.LiveSessionRepository;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class TokenTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired LiveSessionRepository sessions;
    @Autowired ParentLinks parentLinks;

    TestLive.Fixture f;
    String id;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void teacherGetsAnAdminTokenFromFifteenMinutesBefore() throws Exception {
        clock.set(STARTS.minus(Duration.ofMinutes(16)));
        token(f.teacher()).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_OPEN_YET"));
        clock.set(STARTS.minus(Duration.ofMinutes(14)));
        JsonNode body = ok(f.teacher());
        assertThat(body.get("role").asText()).isEqualTo("TEACHER");
        assertThat(body.get("waiting").asBoolean()).isFalse();
        assertThat(body.get("url").asText()).isEqualTo("ws://localhost:7880");
        JsonNode video = claims(body.get("token").asText()).get("video");
        assertThat(video.get("roomAdmin").asBoolean()).isTrue();
        assertThat(video.get("room").asText()).isEqualTo("s-" + id);
    }

    @Test
    void studentWaitsBeforeStartThenGetsPublishRights() throws Exception {
        clock.set(STARTS.minus(Duration.ofMinutes(11)));
        token(f.student()).andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_OPEN_YET"));
        clock.set(STARTS.minus(Duration.ofMinutes(5)));
        JsonNode waiting = ok(f.student());
        assertThat(waiting.get("waiting").asBoolean()).isTrue();
        assertThat(claims(waiting.get("token").asText()).get("video").get("canSubscribe").asBoolean()).isFalse();

        LiveSessionEntity s = sessions.findById(UUID.fromString(id)).orElseThrow();
        s.start(STARTS);
        sessions.saveAndFlush(s);
        JsonNode live = ok(f.student());
        assertThat(live.get("waiting").asBoolean()).isFalse();
        assertThat(claims(live.get("token").asText()).get("video").get("canPublish").asBoolean()).isTrue();
    }

    @Test
    void parentsAndAdminsCannotJoinAndStrangersGet404() throws Exception {
        clock.set(STARTS);
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        token(parent).andExpect(status().isForbidden());
        mvc.perform(post("/api/live/sessions/" + id + "/token").with(TestJwt.user(TestUsers.newSub("admin"), "A", "PLATFORM_ADMIN")))
                .andExpect(status().isForbidden());
        token(TestUsers.student(mvc)).andExpect(status().isNotFound());
    }

    @Test
    void noTokenAfterWindowCancellationOrInPerson() throws Exception {
        clock.set(STARTS.plus(Duration.ofMinutes(91)));
        token(f.student()).andExpect(status().isGone()).andExpect(jsonPath("$.code").value("SESSION_ENDED"));
        clock.set(TestLive.MONDAY_8H);
        mvc.perform(post("/api/live/sessions/" + id + "/cancel").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        clock.set(STARTS);
        token(f.student()).andExpect(status().isGone()).andExpect(jsonPath("$.code").value("SESSION_CANCELLED"));

        clock.set(TestLive.MONDAY_8H);
        String inPerson = TestLive.create(mvc, json, f.teacher(), TestLive.oneOffBody(f.groupId(), STARTS)
                .replace("\"ONLINE\",\"location\":null", "\"IN_PERSON\",\"location\":\"Sfax\"")).get(0).get("id").asText();
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + inPerson + "/token").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("IN_PERSON_SESSION"));
    }

    @Test
    void formerMemberCannotGetToken() throws Exception {
        clock.set(STARTS);
        mvc.perform(post("/api/groups/" + f.groupId() + "/leave").with(TestJwt.user(f.student(), "S"))).andExpect(status().isNoContent());
        token(f.student()).andExpect(status().isNotFound());
    }

    private ResultActions token(String user) throws Exception {
        return mvc.perform(post("/api/live/sessions/" + id + "/token").with(TestJwt.user(user, "Rania Trabelsi")).contentType(MediaType.APPLICATION_JSON));
    }

    private JsonNode ok(String user) throws Exception {
        return json.readTree(token(user).andExpect(status().isOk()).andReturn().getResponse().getContentAsString());
    }

    private JsonNode claims(String jwt) throws Exception {
        return json.readTree(Base64.getUrlDecoder().decode(jwt.split("\\.")[1]));
    }
}
```

- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='SessionWindowsTest,LiveKitTokensTest,TokenTest'`
Expected: échec de compilation (`LiveKitTokens`, `SessionWindows`, `LiveKitGateway` introuvables).

- [ ] **Step 4: Écrire les types du port**

`src/main/java/tn/elearn/live/internal/LiveKitProperties.java` :
```java
package tn.elearn.live.internal;

import org.springframework.boot.context.properties.ConfigurationProperties;

/** url : adresse WebSocket donnée aux clients (ws://localhost:7880) ; l'API serveur est la même adresse en http(s). */
@ConfigurationProperties("elearn.livekit")
public record LiveKitProperties(String url, String apiKey, String apiSecret) {

    public String apiUrl() {
        return url.replaceFirst("^ws", "http");
    }
}
```
`TokenRequest.java` :
```java
package tn.elearn.live.internal;

import java.time.Instant;
import tn.elearn.live.ParticipantRole;

public record TokenRequest(String room, String identity, String name, ParticipantRole role, boolean waiting, Instant expiresAt) {}
```
`RoomParticipant.java` :
```java
package tn.elearn.live.internal;

import java.util.List;

/** Participant présent dans la salle et ses pistes micro non coupées. Le rôle se déduit de l'identité (prof = teacher_id). */
public record RoomParticipant(String identity, List<String> microphoneTrackSids) {}
```
`LiveKitWebhookEvent.java` :
```java
package tn.elearn.live.internal;

import java.time.Instant;
import org.springframework.lang.Nullable;

public record LiveKitWebhookEvent(@Nullable String id, String event, @Nullable String room, @Nullable String identity, @Nullable Instant createdAt) {}
```
`LiveKitGateway.java` :
```java
package tn.elearn.live.internal;

import java.util.List;

/** Port vers LiveKit (jetons, API serveur, webhooks). Remplacé par un double dans les tests. */
public interface LiveKitGateway {

    String url();

    String createToken(TokenRequest request);

    List<RoomParticipant> listParticipants(String room);

    /** UpdateParticipant : droits « séance en direct » d'un élève (caméra + micro, abonnement, données). */
    void grantLiveStudent(String room, String identity);

    void mutePublishedTrack(String room, String identity, String trackSid);

    void removeParticipant(String room, String identity);

    /** SendData fiable vers toute la salle. */
    void sendData(String room, String json);

    void deleteRoom(String room);

    /** Vérifie la signature (JWT LiveKit + empreinte du corps) ; BusinessException UNAUTHENTICATED sinon. */
    LiveKitWebhookEvent parseWebhook(String body, String authorization);
}
```

- [ ] **Step 5: Écrire les jetons, les webhooks et l'implémentation SDK**

`LiveKitTokens.java` :
```java
package tn.elearn.live.internal;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import io.livekit.server.*;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Map;
import tn.elearn.live.ParticipantRole;

/** Jetons d'accès LiveKit (spec §6). Pur : aucun appel réseau. */
public final class LiveKitTokens {

    private static final ObjectMapper JSON = new ObjectMapper();

    private final String apiKey;
    private final String apiSecret;

    public LiveKitTokens(String apiKey, String apiSecret) {
        this.apiKey = apiKey;
        this.apiSecret = apiSecret;
    }

    public String create(TokenRequest r) {
        AccessToken token = new AccessToken(apiKey, apiSecret);
        token.setIdentity(r.identity());
        token.setName(r.name());
        token.setMetadata(metadata(r.role(), r.name()));
        token.setExpiration(Date.from(r.expiresAt()));
        List<VideoGrant> grants = new ArrayList<>(List.of(
                new RoomJoin(true), new RoomName(r.room()), new CanPublishData(true), new CanUpdateOwnMetadata(true)));
        if (r.role() == ParticipantRole.TEACHER) {
            grants.addAll(List.of(new RoomAdmin(true), new CanPublish(true), new CanSubscribe(true),
                    new CanPublishSources(List.of("camera", "microphone", "screen_share", "screen_share_audio"))));
        } else if (r.waiting()) {
            grants.addAll(List.of(new CanPublish(false), new CanSubscribe(false)));
        } else {
            grants.addAll(List.of(new CanPublish(true), new CanSubscribe(true), new CanPublishSources(List.of("camera", "microphone"))));
        }
        token.addGrants(grants);
        return token.toJwt();
    }

    static String metadata(ParticipantRole role, String firstName) {
        try {
            return JSON.writeValueAsString(Map.of("role", role.name(), "firstName", firstName));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }
}
```
Si `exp` du test `teacherTokenIsRoomAdminWithScreenShare` ne correspond pas (le SDK ignorerait `setExpiration`), remplacer `token.setExpiration(...)` par `token.setTtl(Duration.between(Instant.now(), r.expiresAt()).toMillis())` et adapter l'assertion à `isCloseTo(EXP.getEpochSecond(), within(5L))` — puis relancer.

`LiveKitWebhooks.java` :
```java
package tn.elearn.live.internal;

import io.livekit.server.WebhookReceiver;
import java.time.Instant;
import livekit.LivekitWebhook;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Vérification de signature et lecture des webhooks LiveKit. Pur : aucun appel réseau. */
public final class LiveKitWebhooks {

    private final WebhookReceiver receiver;

    public LiveKitWebhooks(String apiKey, String apiSecret) {
        this.receiver = new WebhookReceiver(apiKey, apiSecret);
    }

    public LiveKitWebhookEvent parse(String body, String authorization) {
        if (authorization == null || authorization.isBlank()) throw unauthenticated();
        String token = authorization.startsWith("Bearer ") ? authorization.substring("Bearer ".length()) : authorization;
        LivekitWebhook.WebhookEvent event;
        try {
            event = receiver.receive(body, token);
        } catch (Exception e) {
            throw unauthenticated();
        }
        String identity = event.hasParticipant() ? event.getParticipant().getIdentity() : "";
        return new LiveKitWebhookEvent(
                event.getId().isBlank() ? null : event.getId(),
                event.getEvent(),
                event.hasRoom() ? event.getRoom().getName() : null,
                identity.isBlank() ? null : identity,
                event.getCreatedAt() > 0 ? Instant.ofEpochSecond(event.getCreatedAt()) : null);
    }

    private static BusinessException unauthenticated() {
        return new BusinessException(ErrorCode.UNAUTHENTICATED, "Invalid LiveKit webhook signature");
    }
}
```
`LiveKitSdkGateway.java` :
```java
package tn.elearn.live.internal;

import io.livekit.server.RoomServiceClient;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import livekit.LivekitModels;
import org.springframework.stereotype.Component;
import retrofit2.Call;
import retrofit2.Response;

/** Implémentation réelle avec le SDK serveur LiveKit (RoomService en HTTP). */
@Component
class LiveKitSdkGateway implements LiveKitGateway {

    private static final LivekitModels.ParticipantPermission LIVE_STUDENT = LivekitModels.ParticipantPermission.newBuilder()
            .setCanSubscribe(true)
            .setCanPublish(true)
            .setCanPublishData(true)
            .setCanUpdateMetadata(true)
            .addCanPublishSources(LivekitModels.TrackSource.CAMERA)
            .addCanPublishSources(LivekitModels.TrackSource.MICROPHONE)
            .build();

    private final LiveKitProperties props;
    private final RoomServiceClient rooms;
    private final LiveKitTokens tokens;
    private final LiveKitWebhooks webhooks;

    LiveKitSdkGateway(LiveKitProperties props) {
        this.props = props;
        this.rooms = RoomServiceClient.createClient(props.apiUrl(), props.apiKey(), props.apiSecret());
        this.tokens = new LiveKitTokens(props.apiKey(), props.apiSecret());
        this.webhooks = new LiveKitWebhooks(props.apiKey(), props.apiSecret());
    }

    @Override
    public String url() {
        return props.url();
    }

    @Override
    public String createToken(TokenRequest request) {
        return tokens.create(request);
    }

    @Override
    public List<RoomParticipant> listParticipants(String room) {
        List<LivekitModels.ParticipantInfo> list = call(rooms.listParticipants(room));
        if (list == null) return List.of();
        return list.stream().map(p -> new RoomParticipant(p.getIdentity(), p.getTracksList().stream()
                .filter(t -> t.getSource() == LivekitModels.TrackSource.MICROPHONE && !t.getMuted())
                .map(LivekitModels.TrackInfo::getSid).toList())).toList();
    }

    @Override
    public void grantLiveStudent(String room, String identity) {
        call(rooms.updateParticipant(room, identity, null, null, LIVE_STUDENT));
    }

    @Override
    public void mutePublishedTrack(String room, String identity, String trackSid) {
        call(rooms.mutePublishedTrack(room, identity, trackSid, true));
    }

    @Override
    public void removeParticipant(String room, String identity) {
        call(rooms.removeParticipant(room, identity));
    }

    @Override
    public void sendData(String room, String json) {
        call(rooms.sendData(room, json.getBytes(StandardCharsets.UTF_8), LivekitModels.DataPacket.Kind.RELIABLE));
    }

    @Override
    public void deleteRoom(String room) {
        call(rooms.deleteRoom(room));
    }

    @Override
    public LiveKitWebhookEvent parseWebhook(String body, String authorization) {
        return webhooks.parse(body, authorization);
    }

    /** 404 (salle ou participant absent) : null ; autre erreur : exception. */
    private static <T> T call(Call<T> call) {
        try {
            Response<T> response = call.execute();
            if (response.isSuccessful()) return response.body();
            if (response.code() == 404) return null;
            throw new IllegalStateException("LiveKit API error " + response.code());
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }
}
```

- [ ] **Step 6: Écrire les fenêtres d'ouverture**

`SessionWindows.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Fenêtres d'ouverture de la salle (spec §4). */
final class SessionWindows {

    static final Duration TEACHER_EARLY = Duration.ofMinutes(15);
    static final Duration STUDENT_EARLY = Duration.ofMinutes(10);
    static final Duration TOKEN_GRACE = Duration.ofMinutes(30);

    private SessionWindows() {}

    /** Contrôle l'entrée ; renvoie true si l'élève entre en salle d'attente. */
    static boolean join(SessionMode mode, SessionStatus status, Instant startsAt, int durationMin, boolean teacher, Instant now) {
        closed(mode, status);
        if (status == SessionStatus.LIVE) return false;
        checkWindow(startsAt, durationMin, teacher ? TEACHER_EARLY : STUDENT_EARLY, now);
        return !teacher;
    }

    static void checkStart(SessionMode mode, SessionStatus status, Instant startsAt, int durationMin, Instant now) {
        closed(mode, status);
        if (status == SessionStatus.LIVE) return;
        checkWindow(startsAt, durationMin, TEACHER_EARLY, now);
    }

    /** Fin prévue + 30 min (au moins 5 min de validité). */
    static Instant tokenExpiry(Instant startsAt, int durationMin, Instant now) {
        Instant planned = startsAt.plus(Duration.ofMinutes(durationMin)).plus(TOKEN_GRACE);
        Instant floor = now.plus(Duration.ofMinutes(5));
        return planned.isAfter(floor) ? planned : floor;
    }

    private static void closed(SessionMode mode, SessionStatus status) {
        if (mode == SessionMode.IN_PERSON) throw new BusinessException(ErrorCode.IN_PERSON_SESSION);
        if (status == SessionStatus.CANCELLED) throw new BusinessException(ErrorCode.SESSION_CANCELLED);
        if (status == SessionStatus.ENDED) throw new BusinessException(ErrorCode.SESSION_ENDED);
    }

    private static void checkWindow(Instant startsAt, int durationMin, Duration early, Instant now) {
        if (now.isBefore(startsAt.minus(early))) throw new BusinessException(ErrorCode.SESSION_NOT_OPEN_YET);
        if (!now.isBefore(startsAt.plus(Duration.ofMinutes(durationMin)))) {
            throw new BusinessException(ErrorCode.SESSION_ENDED, "The session window is over");
        }
    }
}
```

- [ ] **Step 7: Écrire le service et le contrôleur du jeton**

`RoomControlService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.UUID;
import org.springframework.stereotype.Service;
import tn.elearn.identity.CurrentUser;
import tn.elearn.live.ParticipantRole;
import tn.elearn.live.ViewerRole;
import tn.elearn.live.web.LiveToken;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
public class RoomControlService {

    private final SessionAccess access;
    private final LiveKitGateway gateway;
    private final Clock clock;

    RoomControlService(SessionAccess access, LiveKitGateway gateway, Clock clock) {
        this.access = access;
        this.gateway = gateway;
        this.clock = clock;
    }

    public LiveToken issueToken(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.require(sessionId);
        ViewerRole role = access.viewerRole(user, s);
        if (role != ViewerRole.TEACHER && role != ViewerRole.STUDENT) {
            throw new BusinessException(ErrorCode.FORBIDDEN, "Only the teacher and the group members can join");
        }
        Instant now = clock.instant();
        boolean teacher = role == ViewerRole.TEACHER;
        boolean waiting = SessionWindows.join(s.getMode(), s.getStatus(), s.getStartsAt(), s.getDurationMin(), teacher, now);
        ParticipantRole participantRole = teacher ? ParticipantRole.TEACHER : ParticipantRole.STUDENT;
        String jwt = gateway.createToken(new TokenRequest(s.getLivekitRoom(), user.id(), firstName(user.displayName()), participantRole,
                waiting, SessionWindows.tokenExpiry(s.getStartsAt(), s.getDurationMin(), now)));
        return new LiveToken(gateway.url(), jwt, participantRole, waiting);
    }

    static String firstName(String displayName) {
        String trimmed = displayName == null ? "" : displayName.trim();
        return trimmed.isEmpty() ? "" : trimmed.split("\\s+")[0];
    }
}
```
`src/main/java/tn/elearn/live/web/LiveToken.java` :
```java
package tn.elearn.live.web;

import tn.elearn.live.ParticipantRole;

public record LiveToken(String url, String token, ParticipantRole role, boolean waiting) {}
```
`src/main/java/tn/elearn/live/web/RoomController.java` :
```java
package tn.elearn.live.web;

import java.util.UUID;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.RoomControlService;

@RestController
@RequestMapping("/api/live/sessions/{sessionId}")
class RoomController {

    private final CurrentUserProvider currentUser;
    private final RoomControlService rooms;

    RoomController(CurrentUserProvider currentUser, RoomControlService rooms) {
        this.currentUser = currentUser;
        this.rooms = rooms;
    }

    @PostMapping("/token")
    LiveToken issueToken(@PathVariable UUID sessionId) {
        return rooms.issueToken(currentUser.get(), sessionId);
    }
}
```

- [ ] **Step 8: Lancer les tests**

Run: `./mvnw -q test -Dtest='SessionWindowsTest,LiveKitTokensTest,TokenTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 9: Point de contrôle (pas de commit)**

Fichiers créés : `live/internal/{LiveKitProperties,TokenRequest,RoomParticipant,LiveKitWebhookEvent,LiveKitGateway,LiveKitTokens,LiveKitWebhooks,LiveKitSdkGateway,SessionWindows,RoomControlService}.java`, `live/web/{RoomController,LiveToken}.java`, tests `FakeLiveKitGateway`, `SessionWindowsTest`, `LiveKitTokensTest`, `TokenTest`. Modifié : `TestSupportConfig.java`.

---

## Task 10: Backend — démarrer, terminer, actions du prof, webhooks LiveKit

**Files:**
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/LiveSessionRepository.java`, `AttendanceSpanRepository.java`, `RoomControlService.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{SessionLifecycle,WebhookEventLog,WebhookService}.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/web/RoomController.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/LiveKitWebhookController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/SecurityConfig.java`
- Test: `elearn-backend/src/test/java/tn/elearn/live/{TestWebhooks,RoomControlTest,WebhookTest}.java`

**Interfaces:**
- Consumes: tâche 9 (`LiveKitGateway`, `FakeLiveKitGateway`, `RoomParticipant`, `LiveKitProperties`, `SessionWindows`), `AgendaService.detail`, `AccessPolicy.isActiveMember`, `AttendanceSpanRepository.findFirstBySessionIdAndStudentIdAndLeftAtIsNull`.
- Produces:
  - `LiveSessionRepository` : `Optional<LiveSessionEntity> findByLivekitRoom(String)`, `int markEnded(UUID id, Instant now)` (LIVE → ENDED, idempotent).
  - `AttendanceSpanRepository.closeOpenSpans(UUID sessionId, Instant now) : int`.
  - `SessionLifecycle.end(UUID sessionId, Instant now) : boolean` — chemin unique de fin (prof, webhook `room_finished`, planificateur) : transition, fermeture des spans, puis message `{"t":"system","k":"ended"}` et `DeleteRoom` (étendu par la tâche 16 pour le calcul de présence).
  - `WebhookEventLog.firstTime(String eventId) : boolean`.
  - `WebhookService.handle(LiveKitWebhookEvent)`.
  - `RoomControlService` : `SessionDetail start(CurrentUser, UUID)`, `SessionDetail end(CurrentUser, UUID)`, `void muteAll(CurrentUser, UUID)`, `void mute(CurrentUser, UUID, String userId)`, `void remove(CurrentUser, UUID, String userId)`.
  - Endpoints : `POST …/start` (`startSession`), `POST …/end` (`endSession`), `POST …/mute-all` (`muteAll`, 204), `POST …/participants/{userId}/mute` (`muteParticipant`, 204), `POST …/participants/{userId}/remove` (`removeParticipant`, 204), `POST /api/live/webhooks/livekit` (public, caché d'OpenAPI, 200 ou 401).
  - Test : `TestWebhooks.send(MockMvc, LiveKitProperties, String event, String id, String room, String identity, Instant at) : ResultActions`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/live/TestWebhooks.java` :
```java
package tn.elearn.live;

import io.livekit.server.AccessToken;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.Base64;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import tn.elearn.live.internal.LiveKitProperties;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;

/** Webhooks LiveKit signés comme le fait le serveur LiveKit (JWT avec l'empreinte SHA-256 du corps). */
public final class TestWebhooks {

    private TestWebhooks() {}

    public static String body(String event, String id, String room, String identity, Instant at) {
        String participant = identity == null ? "" : ",\"participant\":{\"identity\":\"" + identity + "\"}";
        return "{\"event\":\"" + event + "\",\"id\":\"" + id + "\",\"createdAt\":\"" + at.getEpochSecond() + "\","
                + "\"room\":{\"name\":\"" + room + "\"}" + participant + "}";
    }

    public static String sign(LiveKitProperties props, String body) throws Exception {
        AccessToken token = new AccessToken(props.apiKey(), props.apiSecret());
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(body.getBytes(StandardCharsets.UTF_8));
        token.setSha256(Base64.getEncoder().encodeToString(digest));
        return token.toJwt();
    }

    public static ResultActions send(MockMvc mvc, LiveKitProperties props, String event, String id, String room, String identity, Instant at)
            throws Exception {
        String body = body(event, id, room, identity, at);
        return mvc.perform(post("/api/live/webhooks/livekit").contentType("application/webhook+json")
                .header("Authorization", sign(props, body)).content(body));
    }

    public static ResultActions unsigned(MockMvc mvc, String body) throws Exception {
        return mvc.perform(post("/api/live/webhooks/livekit").contentType(MediaType.APPLICATION_JSON).content(body));
    }
}
```
`src/test/java/tn/elearn/live/RoomControlTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.web.servlet.ResultActions;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.live.internal.AttendanceSpanEntity;
import tn.elearn.live.internal.AttendanceSpanRepository;
import tn.elearn.live.internal.FakeLiveKitGateway;
import tn.elearn.live.internal.LiveSessionRepository;
import tn.elearn.live.internal.RoomParticipant;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class RoomControlTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired FakeLiveKitGateway gateway;
    @Autowired LiveSessionRepository sessions;
    @Autowired AttendanceSpanRepository spans;

    TestLive.Fixture f;
    String id;
    String room;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
        room = "s-" + id;
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void startAdmitsWaitingStudentsOnly() throws Exception {
        gateway.setParticipants(room, List.of(new RoomParticipant(f.teacher(), List.of()), new RoomParticipant(f.student(), List.of())));
        clock.set(STARTS.minus(Duration.ofMinutes(5)));
        action(f.teacher(), "start").andExpect(status().isOk())
                .andExpect(jsonPath("$.session.status").value("LIVE"))
                .andExpect(jsonPath("$.startedAt").value(STARTS.minus(Duration.ofMinutes(5)).toString()));
        assertThat(gateway.callsFor(room)).containsExactly("grant:" + room + ":" + f.student());
        clock.advance(Duration.ofMinutes(1));
        action(f.teacher(), "start").andExpect(status().isOk())
                .andExpect(jsonPath("$.startedAt").value(STARTS.minus(Duration.ofMinutes(5)).toString()));
    }

    @Test
    void startIsRestrictedToTheTeacherAndItsWindow() throws Exception {
        clock.set(STARTS.minus(Duration.ofMinutes(16)));
        action(f.teacher(), "start").andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_OPEN_YET"));
        clock.set(STARTS);
        action(f.student(), "start").andExpect(status().isForbidden());
        action(f.teacher(), "end").andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_LIVE"));
    }

    @Test
    void endClosesSpansNotifiesAndDeletesTheRoom() throws Exception {
        clock.set(STARTS);
        action(f.teacher(), "start").andExpect(status().isOk());
        spans.saveAndFlush(new AttendanceSpanEntity(UUID.fromString(id), f.student(), STARTS.plus(Duration.ofMinutes(1))));
        clock.set(STARTS.plus(Duration.ofMinutes(50)));
        action(f.teacher(), "end").andExpect(status().isOk())
                .andExpect(jsonPath("$.session.status").value("ENDED"))
                .andExpect(jsonPath("$.endedAt").value(STARTS.plus(Duration.ofMinutes(50)).toString()));
        assertThat(spans.findBySessionId(UUID.fromString(id))).extracting(AttendanceSpanEntity::getLeftAt)
                .containsExactly(STARTS.plus(Duration.ofMinutes(50)));
        assertThat(gateway.callsFor(room)).containsExactly(
                "data:" + room + ":{\"t\":\"system\",\"k\":\"ended\"}", "delete:" + room);
        action(f.teacher(), "end").andExpect(status().isOk());
        assertThat(gateway.callsFor(room)).hasSize(2);
    }

    @Test
    void muteAllMutesOnlyStudentMicrophones() throws Exception {
        clock.set(STARTS);
        action(f.teacher(), "start").andExpect(status().isOk());
        gateway.setParticipants(room, List.of(
                new RoomParticipant(f.teacher(), List.of("TR_teacher")),
                new RoomParticipant(f.student(), List.of("TR_a", "TR_b")),
                new RoomParticipant("someone-else", List.of())));
        action(f.teacher(), "mute-all").andExpect(status().isNoContent());
        assertThat(gateway.callsFor(room)).containsExactly(
                "mute:" + room + ":" + f.student() + ":TR_a", "mute:" + room + ":" + f.student() + ":TR_b");
    }

    @Test
    void muteAndRemoveOneParticipant() throws Exception {
        clock.set(STARTS);
        action(f.teacher(), "start").andExpect(status().isOk());
        gateway.setParticipants(room, List.of(new RoomParticipant(f.student(), List.of("TR_a"))));
        action(f.teacher(), "participants/" + f.student() + "/mute").andExpect(status().isNoContent());
        action(f.teacher(), "participants/nobody/mute").andExpect(status().isNotFound());
        action(f.teacher(), "participants/" + f.student() + "/remove").andExpect(status().isNoContent());
        action(f.teacher(), "participants/" + f.teacher() + "/remove").andExpect(status().isBadRequest());
        action(f.student(), "participants/" + f.student() + "/remove").andExpect(status().isForbidden());
        assertThat(gateway.callsFor(room)).containsExactly(
                "mute:" + room + ":" + f.student() + ":TR_a", "remove:" + room + ":" + f.student());
    }

    @Test
    void actionsRequireALiveSession() throws Exception {
        clock.set(STARTS);
        action(f.teacher(), "mute-all").andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_LIVE"));
    }

    private ResultActions action(String user, String path) throws Exception {
        return mvc.perform(post("/api/live/sessions/" + id + "/" + path).with(TestJwt.user(user, "U")));
    }
}
```
`src/test/java/tn/elearn/live/WebhookTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.live.internal.AttendanceSpanEntity;
import tn.elearn.live.internal.AttendanceSpanRepository;
import tn.elearn.live.internal.FakeLiveKitGateway;
import tn.elearn.live.internal.LiveKitProperties;
import tn.elearn.live.internal.LiveSessionRepository;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class WebhookTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired LiveKitProperties props;
    @Autowired FakeLiveKitGateway gateway;
    @Autowired AttendanceSpanRepository spans;
    @Autowired LiveSessionRepository sessions;

    TestLive.Fixture f;
    UUID id;
    String room;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = UUID.fromString(TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS));
        room = "s-" + id;
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void unsignedOrForgedWebhooksAreRejected() throws Exception {
        String body = TestWebhooks.body("participant_joined", "EV_x", room, f.student(), STARTS);
        TestWebhooks.unsigned(mvc, body).andExpect(status().isUnauthorized()).andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));
        String forged = TestWebhooks.sign(props, body.replace("EV_x", "EV_y"));
        mvc.perform(post("/api/live/webhooks/livekit").contentType("application/webhook+json").header("Authorization", forged).content(body))
                .andExpect(status().isUnauthorized());
        assertThat(spans.findBySessionId(id)).isEmpty();
    }

    @Test
    void joinedThenLeftRecordsOneSpanForStudentsOnly() throws Exception {
        TestWebhooks.send(mvc, props, "participant_joined", "EV_1", room, f.student(), STARTS.plusSeconds(60)).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_joined", "EV_2", room, f.teacher(), STARTS).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_left", "EV_3", room, f.student(), STARTS.plusSeconds(960)).andExpect(status().isOk());
        assertThat(spans.findBySessionId(id)).singleElement().satisfies(sp -> {
            assertThat(sp.getStudentId()).isEqualTo(f.student());
            assertThat(sp.getJoinedAt()).isEqualTo(STARTS.plusSeconds(60));
            assertThat(sp.getLeftAt()).isEqualTo(STARTS.plusSeconds(960));
        });
    }

    @Test
    void webhooksAreIdempotent() throws Exception {
        TestWebhooks.send(mvc, props, "participant_left", "EV_0", room, f.student(), STARTS).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_joined", "EV_1", room, f.student(), STARTS.plusSeconds(60)).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_joined", "EV_1", room, f.student(), STARTS.plusSeconds(60)).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_joined", "EV_2", room, f.student(), STARTS.plusSeconds(90)).andExpect(status().isOk());
        assertThat(spans.findBySessionId(id)).hasSize(1);
        TestWebhooks.send(mvc, props, "participant_left", "EV_3", room, f.student(), STARTS.plusSeconds(600)).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "participant_left", "EV_3", room, f.student(), STARTS.plusSeconds(600)).andExpect(status().isOk());
        assertThat(spans.findBySessionId(id)).extracting(AttendanceSpanEntity::getLeftAt).containsExactly(STARTS.plusSeconds(600));
        TestWebhooks.send(mvc, props, "participant_joined", "EV_4", "s-unknown", f.student(), STARTS).andExpect(status().isOk());
    }

    @Test
    void roomFinishedEndsALiveSession() throws Exception {
        TestWebhooks.send(mvc, props, "participant_joined", "EV_1", room, f.student(), STARTS.plusSeconds(30)).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "room_finished", "EV_9", room, null, STARTS.plusSeconds(1800)).andExpect(status().isOk());
        assertThat(sessions.findById(id).orElseThrow().getStatus()).isEqualTo(SessionStatus.ENDED);
        assertThat(spans.findBySessionId(id)).extracting(AttendanceSpanEntity::getLeftAt).containsExactly(STARTS.plusSeconds(1800));
    }

    @Test
    void roomFinishedAfterManualEndIsIgnored() throws Exception {
        clock.set(STARTS.plus(Duration.ofMinutes(20)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "room_finished", "EV_9", room, null, STARTS.plus(Duration.ofMinutes(21))).andExpect(status().isOk());
        assertThat(sessions.findById(id).orElseThrow().getEndedAt()).isEqualTo(STARTS.plus(Duration.ofMinutes(20)));
        assertThat(gateway.callsFor(room).stream().filter(c -> c.startsWith("delete:"))).hasSize(1);
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='RoomControlTest,WebhookTest'`
Expected: FAIL (404 sur `/start`, 401 attendu mais 401/403 sur le webhook sans route).

- [ ] **Step 3: Ajouter les requêtes**

Dans `LiveSessionRepository.java` (imports `org.springframework.data.jpa.repository.Modifying`, `org.springframework.data.jpa.repository.Query`, `org.springframework.transaction.annotation.Transactional`) :
```java
    Optional<LiveSessionEntity> findByLivekitRoom(String livekitRoom);

    /** LIVE → ENDED ; 0 si la séance n'était pas (ou plus) en direct : sert de verrou d'idempotence. */
    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Transactional
    @Query("""
            update LiveSessionEntity s set s.status = tn.elearn.live.SessionStatus.ENDED, s.endedAt = :now, s.version = s.version + 1
            where s.id = :id and s.status = tn.elearn.live.SessionStatus.LIVE""")
    int markEnded(UUID id, Instant now);
```
Dans `AttendanceSpanRepository.java` (mêmes imports, plus `java.time.Instant`) :
```java
    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Transactional
    @Query("update AttendanceSpanEntity sp set sp.leftAt = :now where sp.sessionId = :sessionId and sp.leftAt is null")
    int closeOpenSpans(UUID sessionId, Instant now);
```

- [ ] **Step 4: Écrire le cycle de fin, le journal et le service des webhooks**

`SessionLifecycle.java` :
```java
package tn.elearn.live.internal;

import java.time.Instant;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import org.springframework.transaction.support.TransactionTemplate;

/** Chemin unique de fin d'une séance en ligne (prof, webhook room_finished, planificateur). */
@Component
public class SessionLifecycle {

    static final String ENDED_MESSAGE = "{\"t\":\"system\",\"k\":\"ended\"}";
    private static final Logger log = LoggerFactory.getLogger(SessionLifecycle.class);

    private final LiveSessionRepository sessions;
    private final AttendanceSpanRepository spans;
    private final LiveKitGateway gateway;
    private final TransactionTemplate tx;

    SessionLifecycle(LiveSessionRepository sessions, AttendanceSpanRepository spans, LiveKitGateway gateway, TransactionTemplate tx) {
        this.sessions = sessions;
        this.spans = spans;
        this.gateway = gateway;
        this.tx = tx;
    }

    /** Termine la séance si elle est en direct ; false si une autre fin est déjà passée. */
    public boolean end(UUID sessionId, Instant now) {
        Boolean ended = tx.execute(status -> {
            if (sessions.markEnded(sessionId, now) == 0) return false;
            spans.closeOpenSpans(sessionId, now);
            return true;
        });
        if (!Boolean.TRUE.equals(ended)) return false;
        sessions.findById(sessionId).ifPresent(s -> closeRoom(s.getLivekitRoom()));
        return true;
    }

    private void closeRoom(String room) {
        try {
            gateway.sendData(room, ENDED_MESSAGE);
        } catch (RuntimeException e) {
            log.warn("Could not notify the end of room {}", room, e);
        }
        try {
            gateway.deleteRoom(room);
        } catch (RuntimeException e) {
            log.warn("Could not delete room {}", room, e);
        }
    }
}
```
`WebhookEventLog.java` :
```java
package tn.elearn.live.internal;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/** Identifiants des webhooks déjà traités ; un événement sans identifiant est toujours traité. */
@Component
class WebhookEventLog {

    private final JdbcTemplate jdbc;

    WebhookEventLog(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    boolean firstTime(String eventId) {
        if (eventId == null || eventId.isBlank()) return true;
        return jdbc.update("insert into live_webhook_event (id) values (?) on conflict (id) do nothing", eventId) == 1;
    }
}
```
`WebhookService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.Optional;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import tn.elearn.groups.AccessPolicy;
import tn.elearn.live.SessionStatus;

/** participant_joined / participant_left → spans de présence des élèves ; room_finished → fin de séance. */
@Service
public class WebhookService {

    private final LiveSessionRepository sessions;
    private final AttendanceSpanRepository spans;
    private final WebhookEventLog eventLog;
    private final AccessPolicy groupsAccess;
    private final SessionLifecycle lifecycle;
    private final TransactionTemplate tx;
    private final Clock clock;

    WebhookService(LiveSessionRepository sessions, AttendanceSpanRepository spans, WebhookEventLog eventLog, AccessPolicy groupsAccess,
                   SessionLifecycle lifecycle, TransactionTemplate tx, Clock clock) {
        this.sessions = sessions;
        this.spans = spans;
        this.eventLog = eventLog;
        this.groupsAccess = groupsAccess;
        this.lifecycle = lifecycle;
        this.tx = tx;
        this.clock = clock;
    }

    public void handle(LiveKitWebhookEvent event) {
        if (event.room() == null) return;
        Optional<LiveSessionEntity> found = sessions.findByLivekitRoom(event.room());
        if (found.isEmpty()) return;
        LiveSessionEntity s = found.get();
        Instant at = event.createdAt() != null ? event.createdAt() : clock.instant();
        if ("room_finished".equals(event.event())) {
            lifecycle.end(s.getId(), at); // sans effet si la séance n'est plus en direct
            return;
        }
        tx.executeWithoutResult(status -> {
            if (!eventLog.firstTime(event.id())) return;
            switch (event.event()) {
                case "participant_joined" -> joined(s, event.identity(), at);
                case "participant_left" -> left(s, event.identity(), at);
                default -> { }
            }
        });
    }

    private void joined(LiveSessionEntity s, String identity, Instant at) {
        if (identity == null || s.getStatus() == SessionStatus.ENDED || s.getStatus() == SessionStatus.CANCELLED) return;
        if (!groupsAccess.isActiveMember(identity, s.getGroupId())) return; // le prof et les inconnus n'ont pas de présence
        if (spans.findFirstBySessionIdAndStudentIdAndLeftAtIsNull(s.getId(), identity).isPresent()) return;
        spans.save(new AttendanceSpanEntity(s.getId(), identity, at));
    }

    private void left(LiveSessionEntity s, String identity, Instant at) {
        if (identity == null) return;
        spans.findFirstBySessionIdAndStudentIdAndLeftAtIsNull(s.getId(), identity).ifPresent(span -> span.close(at));
    }
}
```

- [ ] **Step 5: Ajouter démarrer / terminer / couper / retirer**

Remplacer `RoomControlService.java` par :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import tn.elearn.identity.CurrentUser;
import tn.elearn.live.ParticipantRole;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.ViewerRole;
import tn.elearn.live.web.LiveToken;
import tn.elearn.live.web.SessionDetail;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
public class RoomControlService {

    private static final Logger log = LoggerFactory.getLogger(RoomControlService.class);

    private final SessionAccess access;
    private final LiveSessionRepository sessions;
    private final LiveKitGateway gateway;
    private final SessionLifecycle lifecycle;
    private final AgendaService agenda;
    private final TransactionTemplate tx;
    private final Clock clock;

    RoomControlService(SessionAccess access, LiveSessionRepository sessions, LiveKitGateway gateway, SessionLifecycle lifecycle,
                       AgendaService agenda, TransactionTemplate tx, Clock clock) {
        this.access = access;
        this.sessions = sessions;
        this.gateway = gateway;
        this.lifecycle = lifecycle;
        this.agenda = agenda;
        this.tx = tx;
        this.clock = clock;
    }

    public LiveToken issueToken(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.require(sessionId);
        ViewerRole role = access.viewerRole(user, s);
        if (role != ViewerRole.TEACHER && role != ViewerRole.STUDENT) {
            throw new BusinessException(ErrorCode.FORBIDDEN, "Only the teacher and the group members can join");
        }
        Instant now = clock.instant();
        boolean teacher = role == ViewerRole.TEACHER;
        boolean waiting = SessionWindows.join(s.getMode(), s.getStatus(), s.getStartsAt(), s.getDurationMin(), teacher, now);
        ParticipantRole participantRole = teacher ? ParticipantRole.TEACHER : ParticipantRole.STUDENT;
        String jwt = gateway.createToken(new TokenRequest(s.getLivekitRoom(), user.id(), firstName(user.displayName()), participantRole,
                waiting, SessionWindows.tokenExpiry(s.getStartsAt(), s.getDurationMin(), now)));
        return new LiveToken(gateway.url(), jwt, participantRole, waiting);
    }

    /** SCHEDULED → LIVE puis admission des élèves en attente ; idempotent si déjà LIVE. */
    public SessionDetail start(CurrentUser user, UUID sessionId) {
        Instant now = clock.instant();
        LiveSessionEntity s = tx.execute(status -> {
            LiveSessionEntity session = access.requireTeacher(user, sessionId);
            SessionWindows.checkStart(session.getMode(), session.getStatus(), session.getStartsAt(), session.getDurationMin(), now);
            if (session.getStatus() == SessionStatus.SCHEDULED) {
                session.start(now);
                sessions.saveAndFlush(session);
            }
            return session;
        });
        admitWaiting(s);
        return agenda.detail(user, sessionId);
    }

    public SessionDetail end(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.requireTeacher(user, sessionId);
        switch (s.getStatus()) {
            case SCHEDULED -> throw new BusinessException(ErrorCode.SESSION_NOT_LIVE);
            case CANCELLED -> throw new BusinessException(ErrorCode.SESSION_CANCELLED);
            case LIVE -> lifecycle.end(sessionId, clock.instant());
            default -> { } // déjà terminée : on renvoie l'état courant
        }
        return agenda.detail(user, sessionId);
    }

    public void muteAll(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = requireLive(user, sessionId);
        gateway.listParticipants(s.getLivekitRoom()).stream()
                .filter(p -> !p.identity().equals(s.getTeacherId()))
                .forEach(p -> p.microphoneTrackSids().forEach(sid -> gateway.mutePublishedTrack(s.getLivekitRoom(), p.identity(), sid)));
    }

    public void mute(CurrentUser user, UUID sessionId, String userId) {
        LiveSessionEntity s = requireLive(user, sessionId);
        RoomParticipant p = gateway.listParticipants(s.getLivekitRoom()).stream()
                .filter(x -> x.identity().equals(userId)).findFirst()
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND, "Participant not in the room"));
        p.microphoneTrackSids().forEach(sid -> gateway.mutePublishedTrack(s.getLivekitRoom(), userId, sid));
    }

    public void remove(CurrentUser user, UUID sessionId, String userId) {
        LiveSessionEntity s = requireLive(user, sessionId);
        if (userId.equals(s.getTeacherId())) throw new BusinessException(ErrorCode.VALIDATION_FAILED, "The teacher cannot be removed");
        gateway.removeParticipant(s.getLivekitRoom(), userId);
    }

    private LiveSessionEntity requireLive(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.requireTeacher(user, sessionId);
        if (s.getMode() == SessionMode.IN_PERSON) throw new BusinessException(ErrorCode.IN_PERSON_SESSION);
        if (s.getStatus() != SessionStatus.LIVE) throw new BusinessException(ErrorCode.SESSION_NOT_LIVE);
        return s;
    }

    /** UpdateParticipant pour chaque élève déjà présent (le client quitte l'écran d'attente au changement de droits). */
    private void admitWaiting(LiveSessionEntity s) {
        try {
            gateway.listParticipants(s.getLivekitRoom()).stream()
                    .filter(p -> !p.identity().equals(s.getTeacherId()))
                    .forEach(p -> gateway.grantLiveStudent(s.getLivekitRoom(), p.identity()));
        } catch (RuntimeException e) {
            // les élèves en attente se reconnectent avec un nouveau jeton dès qu'ils voient la séance LIVE
            log.warn("Could not admit waiting students of room {}", s.getLivekitRoom(), e);
        }
    }

    static String firstName(String displayName) {
        String trimmed = displayName == null ? "" : displayName.trim();
        return trimmed.isEmpty() ? "" : trimmed.split("\\s+")[0];
    }
}
```

- [ ] **Step 6: Écrire les contrôleurs**

Remplacer `RoomController.java` par :
```java
package tn.elearn.live.web;

import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.RoomControlService;

@RestController
@RequestMapping("/api/live/sessions/{sessionId}")
class RoomController {

    private final CurrentUserProvider currentUser;
    private final RoomControlService rooms;

    RoomController(CurrentUserProvider currentUser, RoomControlService rooms) {
        this.currentUser = currentUser;
        this.rooms = rooms;
    }

    @PostMapping("/token")
    LiveToken issueToken(@PathVariable UUID sessionId) {
        return rooms.issueToken(currentUser.get(), sessionId);
    }

    @PostMapping("/start")
    SessionDetail startSession(@PathVariable UUID sessionId) {
        return rooms.start(currentUser.get(), sessionId);
    }

    @PostMapping("/end")
    SessionDetail endSession(@PathVariable UUID sessionId) {
        return rooms.end(currentUser.get(), sessionId);
    }

    @PostMapping("/mute-all")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void muteAll(@PathVariable UUID sessionId) {
        rooms.muteAll(currentUser.get(), sessionId);
    }

    @PostMapping("/participants/{userId}/mute")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void muteParticipant(@PathVariable UUID sessionId, @PathVariable String userId) {
        rooms.mute(currentUser.get(), sessionId, userId);
    }

    @PostMapping("/participants/{userId}/remove")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void removeParticipant(@PathVariable UUID sessionId, @PathVariable String userId) {
        rooms.remove(currentUser.get(), sessionId, userId);
    }
}
```
`src/main/java/tn/elearn/live/web/LiveKitWebhookController.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.Hidden;
import org.springframework.http.MediaType;
import org.springframework.web.bind.annotation.*;
import tn.elearn.live.internal.LiveKitGateway;
import tn.elearn.live.internal.WebhookService;

/** Public (pas de jeton Keycloak) : la signature LiveKit fait foi. */
@Hidden
@RestController
class LiveKitWebhookController {

    private final LiveKitGateway gateway;
    private final WebhookService webhooks;

    LiveKitWebhookController(LiveKitGateway gateway, WebhookService webhooks) {
        this.gateway = gateway;
        this.webhooks = webhooks;
    }

    @PostMapping(value = "/api/live/webhooks/livekit", consumes = MediaType.ALL_VALUE)
    void receiveLiveKitWebhook(@RequestBody String body, @RequestHeader(value = "Authorization", required = false) String authorization) {
        webhooks.handle(gateway.parseWebhook(body, authorization));
    }
}
```

- [ ] **Step 7: Ouvrir le webhook dans la sécurité**

Dans `shared/SecurityConfig.java` :
- ajouter `"/api/live/webhooks/**"` à la liste `permitAll()` ;
- avant `http.csrf(...)`, ajouter :
```java
        // LiveKit signe ses webhooks avec son propre JWT dans Authorization : ne pas le valider comme un jeton Keycloak
        DefaultBearerTokenResolver bearer = new DefaultBearerTokenResolver();
        BearerTokenResolver resolver = request -> request.getRequestURI().startsWith("/api/live/webhooks/") ? null : bearer.resolve(request);
```
- remplacer `.oauth2ResourceServer(o -> o.authenticationEntryPoint(entryPoint).jwt(...))` par `.oauth2ResourceServer(o -> o.bearerTokenResolver(resolver).authenticationEntryPoint(entryPoint).jwt(j -> j.jwtAuthenticationConverter(converter)))` ;
- imports : `org.springframework.security.oauth2.server.resource.web.BearerTokenResolver`, `org.springframework.security.oauth2.server.resource.web.DefaultBearerTokenResolver`.

- [ ] **Step 8: Lancer les tests**

Run: `./mvnw -q test -Dtest='RoomControlTest,WebhookTest,TokenTest,ProblemDetailsTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 9: Exporter le contrat et lancer toute la suite**

Run: `./mvnw -q test`
Expected: PASS ; `openapi/openapi.json` contient `/token`, `/start`, `/end`, `/mute-all`, `/participants/{userId}/mute|remove`, le schéma `LiveToken`, et **pas** `/api/live/webhooks/livekit`.

- [ ] **Step 10: Point de contrôle (pas de commit)**

Fichiers créés : `live/internal/{SessionLifecycle,WebhookEventLog,WebhookService}.java`, `live/web/LiveKitWebhookController.java`, tests `TestWebhooks`, `RoomControlTest`, `WebhookTest`. Modifiés : `LiveSessionRepository.java`, `AttendanceSpanRepository.java`, `RoomControlService.java`, `RoomController.java`, `shared/SecurityConfig.java`, `openapi/openapi.json`.

---

## Task 11: Backend — planificateur (avertissement et fermeture FREE, fin automatique)

**Files:**
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/LiveSessionRepository.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{LiveLimits,LiveScheduler,LiveSchedulingConfig}.java`
- Test: `elearn-backend/src/test/java/tn/elearn/live/internal/LiveLimitsTest.java`, `src/test/java/tn/elearn/live/SchedulerTest.java`

**Interfaces:**
- Consumes: `SessionLifecycle.end`, `LiveKitGateway.sendData`, `PlanService.limitsFor(teacherId).maxLiveMinutes()`, `PlanService.setPlan` (tests), `TestWebhooks`.
- Produces:
  - `LiveSessionRepository` : `List<LiveSessionEntity> findByStatus(SessionStatus)`, `int claimFreeWarn(UUID id, Instant now)`.
  - `LiveLimits` : `WARN_BEFORE` (5 min), `AUTO_END_GRACE` (30 min), `warnDue(Instant startedAt, int maxLiveMinutes, Instant now)`, `closeDue(…)`, `autoEndDue(Instant startsAt, int durationMin, Instant now)`.
  - `LiveScheduler.tick()` (public, appelé chaque minute ; étendu par la tâche 19 avec les rappels). Message de données `{"t":"system","k":"free_warn"}`.
  - `LiveSchedulingConfig` : `@EnableScheduling` sauf si `elearn.live.scheduler.enabled=false`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/live/internal/LiveLimitsTest.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

class LiveLimitsTest {

    static final Instant STARTED = Instant.parse("2026-10-06T17:00:00Z");

    @Test
    void freeWarnsAt35AndClosesAt40() {
        assertThat(LiveLimits.warnDue(STARTED, 40, STARTED.plus(Duration.ofMinutes(34)))).isFalse();
        assertThat(LiveLimits.warnDue(STARTED, 40, STARTED.plus(Duration.ofMinutes(35)))).isTrue();
        assertThat(LiveLimits.closeDue(STARTED, 40, STARTED.plus(Duration.ofMinutes(39)))).isFalse();
        assertThat(LiveLimits.closeDue(STARTED, 40, STARTED.plus(Duration.ofMinutes(40)))).isTrue();
    }

    @Test
    void unlimitedPlanNeverWarnsNorCloses() {
        assertThat(LiveLimits.warnDue(STARTED, -1, STARTED.plus(Duration.ofHours(5)))).isFalse();
        assertThat(LiveLimits.closeDue(STARTED, -1, STARTED.plus(Duration.ofHours(5)))).isFalse();
    }

    @Test
    void autoEndsThirtyMinutesAfterPlannedEnd() {
        assertThat(LiveLimits.autoEndDue(STARTED, 90, STARTED.plus(Duration.ofMinutes(119)))).isFalse();
        assertThat(LiveLimits.autoEndDue(STARTED, 90, STARTED.plus(Duration.ofMinutes(120)))).isTrue();
    }
}
```
`src/test/java/tn/elearn/live/SchedulerTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.billing.Plan;
import tn.elearn.billing.PlanService;
import tn.elearn.live.internal.FakeLiveKitGateway;
import tn.elearn.live.internal.LiveKitProperties;
import tn.elearn.live.internal.LiveScheduler;
import tn.elearn.live.internal.LiveSessionRepository;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class SchedulerTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");
    static final String FREE_WARN = "{\"t\":\"system\",\"k\":\"free_warn\"}";

    @Autowired MutableClock clock;
    @Autowired LiveScheduler scheduler;
    @Autowired FakeLiveKitGateway gateway;
    @Autowired LiveSessionRepository sessions;
    @Autowired PlanService plans;
    @Autowired LiveKitProperties props;

    TestLive.Fixture f;
    UUID id;
    String room;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = UUID.fromString(TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS));
        room = "s-" + id;
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void freeSessionIsWarnedOnceAt35AndClosedAt40() throws Exception {
        start();
        tickAt(34);
        assertThat(gateway.callsFor(room)).isEmpty();
        tickAt(35);
        tickAt(36);
        assertThat(gateway.callsFor(room)).containsExactly("data:" + room + ":" + FREE_WARN);
        tickAt(40);
        assertThat(sessions.findById(id).orElseThrow().getStatus()).isEqualTo(SessionStatus.ENDED);
        assertThat(gateway.callsFor(room)).endsWith("delete:" + room);
    }

    @Test
    void proSessionRunsUntilThirtyMinutesAfterPlannedEnd() throws Exception {
        plans.setPlan(f.teacher(), Plan.PRO, LocalDate.of(2026, 12, 31), "test");
        start();
        tickAt(45);
        assertThat(sessions.findById(id).orElseThrow().getStatus()).isEqualTo(SessionStatus.LIVE);
        assertThat(gateway.callsFor(room)).isEmpty();
        tickAt(119);
        assertThat(sessions.findById(id).orElseThrow().getStatus()).isEqualTo(SessionStatus.LIVE);
        tickAt(120);
        assertThat(sessions.findById(id).orElseThrow().getStatus()).isEqualTo(SessionStatus.ENDED);
    }

    @Test
    void endIsIdempotentAcrossTeacherSchedulerAndWebhook() throws Exception {
        start();
        clock.set(STARTS.plus(Duration.ofMinutes(10)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        tickAt(41);
        TestWebhooks.send(mvc, props, "room_finished", "EV_end", room, null, STARTS.plus(Duration.ofMinutes(42))).andExpect(status().isOk());
        assertThat(sessions.findById(id).orElseThrow().getEndedAt()).isEqualTo(STARTS.plus(Duration.ofMinutes(10)));
        assertThat(gateway.callsFor(room).stream().filter(c -> c.startsWith("delete:"))).hasSize(1);
    }

    private void start() throws Exception {
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
    }

    private void tickAt(int minutesAfterStart) {
        clock.set(STARTS.plus(Duration.ofMinutes(minutesAfterStart)));
        scheduler.tick();
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='LiveLimitsTest,SchedulerTest'`
Expected: échec de compilation (`LiveLimits`, `LiveScheduler` introuvables).

- [ ] **Step 3: Écrire les règles et les requêtes**

`LiveLimits.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;

/** Limite de durée de l'offre (FREE : 40 min, -1 = illimité) et fin automatique (spec §7 et §9). */
final class LiveLimits {

    static final Duration WARN_BEFORE = Duration.ofMinutes(5);
    static final Duration AUTO_END_GRACE = Duration.ofMinutes(30);

    private LiveLimits() {}

    static boolean warnDue(Instant startedAt, int maxLiveMinutes, Instant now) {
        return maxLiveMinutes > 0 && startedAt != null
                && !now.isBefore(startedAt.plus(Duration.ofMinutes(maxLiveMinutes)).minus(WARN_BEFORE));
    }

    static boolean closeDue(Instant startedAt, int maxLiveMinutes, Instant now) {
        return maxLiveMinutes > 0 && startedAt != null && !now.isBefore(startedAt.plus(Duration.ofMinutes(maxLiveMinutes)));
    }

    static boolean autoEndDue(Instant startsAt, int durationMin, Instant now) {
        return !now.isBefore(startsAt.plus(Duration.ofMinutes(durationMin)).plus(AUTO_END_GRACE));
    }
}
```
Dans `LiveSessionRepository.java` :
```java
    List<LiveSessionEntity> findByStatus(SessionStatus status);

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Transactional
    @Query("update LiveSessionEntity s set s.freeWarnSentAt = :now where s.id = :id and s.freeWarnSentAt is null")
    int claimFreeWarn(UUID id, Instant now);
```

- [ ] **Step 4: Écrire le planificateur**

`LiveSchedulingConfig.java` :
```java
package tn.elearn.live.internal;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.annotation.EnableScheduling;

/** Planificateur actif par défaut ; les tests le coupent (elearn.live.scheduler.enabled=false) et appellent tick(). */
@Configuration
@EnableScheduling
@ConditionalOnProperty(name = "elearn.live.scheduler.enabled", havingValue = "true", matchIfMissing = true)
class LiveSchedulingConfig {}
```
`LiveScheduler.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import tn.elearn.billing.PlanService;
import tn.elearn.live.SessionStatus;

/**
 * Tâche de fond, chaque minute. Chaque action est conditionnée par un UPDATE … WHERE x_sent_at IS NULL
 * (ou par la transition LIVE → ENDED) : idempotente même avec plusieurs instances.
 */
@Component
public class LiveScheduler {

    static final String FREE_WARN_MESSAGE = "{\"t\":\"system\",\"k\":\"free_warn\"}";
    private static final Logger log = LoggerFactory.getLogger(LiveScheduler.class);

    private final LiveSessionRepository sessions;
    private final SessionLifecycle lifecycle;
    private final LiveKitGateway gateway;
    private final PlanService plans;
    private final Clock clock;

    LiveScheduler(LiveSessionRepository sessions, SessionLifecycle lifecycle, LiveKitGateway gateway, PlanService plans, Clock clock) {
        this.sessions = sessions;
        this.lifecycle = lifecycle;
        this.gateway = gateway;
        this.plans = plans;
        this.clock = clock;
    }

    @Scheduled(fixedDelayString = "${elearn.live.scheduler.delay-ms:60000}", initialDelayString = "${elearn.live.scheduler.delay-ms:60000}")
    public void tick() {
        Instant now = clock.instant();
        for (LiveSessionEntity s : sessions.findByStatus(SessionStatus.LIVE)) {
            try {
                handleLive(s, now);
            } catch (RuntimeException e) {
                log.warn("Scheduler failed for live session {}", s.getId(), e);
            }
        }
    }

    private void handleLive(LiveSessionEntity s, Instant now) {
        int max = plans.limitsFor(s.getTeacherId()).maxLiveMinutes();
        if (LiveLimits.closeDue(s.getStartedAt(), max, now) || LiveLimits.autoEndDue(s.getStartsAt(), s.getDurationMin(), now)) {
            lifecycle.end(s.getId(), now);
            return;
        }
        if (LiveLimits.warnDue(s.getStartedAt(), max, now) && sessions.claimFreeWarn(s.getId(), now) == 1) {
            gateway.sendData(s.getLivekitRoom(), FREE_WARN_MESSAGE);
        }
    }
}
```

- [ ] **Step 5: Lancer les tests**

Run: `./mvnw -q test -Dtest='LiveLimitsTest,SchedulerTest,RoomControlTest,WebhookTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 6: Point de contrôle (pas de commit)**

Fichiers créés : `live/internal/{LiveLimits,LiveScheduler,LiveSchedulingConfig}.java`, tests `LiveLimitsTest`, `SchedulerTest`. Modifié : `LiveSessionRepository.java`.

---
## Task 12: Frontend — `LiveRoomService` (livekit-client, signals, messages de données, économie de données)

**Files:**
- Modify: `elearn-frontend/package.json`, `package-lock.json` (ajout de `livekit-client`)
- Modify: `elearn-frontend/api/openapi.json`, `src/app/core/api/schema.d.ts` (régénérés), `src/app/core/api/api.types.ts`
- Modify: `elearn-frontend/src/app/features/live/live.api.ts`, `live.api.spec.ts`
- Create: `elearn-frontend/src/app/features/live/live-room.service.ts`, `live-room.service.spec.ts`

**Interfaces:**
- Consumes: endpoints de la tâche 10 ; `livekit-client` 2.22.3 (`Room`, `RoomEvent`, `Track`, `DisconnectReason`, `ConnectionQuality`, `RemoteTrackPublication`).
- Produces:
  - Type `LiveToken` ; `LiveApi.token(id)`, `start(id)` → `SessionDetail`, `end(id)` → `SessionDetail`, `muteAll(id)`, `mute(id, userId)`, `remove(id, userId)`.
  - `LIVEKIT_ROOM_FACTORY: InjectionToken<() => Room>` (défaut : `new Room({ adaptiveStream: true, dynacast: true, publishDefaults: { simulcast: true } })`).
  - Types : `LiveParticipant { identity, name, isTeacher, isLocal, micOn, camOn, hand, quality: Quality }`, `Quality = 'good' | 'weak' | 'unknown'`, `ChatMessage { id, identity, name, text, mine }`, `Reaction { id, emoji, identity }`, `EndReason = 'ended' | 'removed' | 'left' | 'error'`, `JoinPrefs { mic, cam, saver }`, `REACTIONS = ['👍','👏','❓','🙌']`, `MAX_MESSAGE = 500`, `MAX_CHAT_TEXT = 400`.
  - `LiveRoomService` (`providedIn: 'root'`, chargé uniquement par les routes de séance) — signals : `sessionId`, `role`, `connected`, `waiting`, `reconnecting`, `participants`, `activeSpeakers`, `messages`, `connectionQuality`, `screenShare` (identité ou null), `freeWarning`, `endReason`, `reaction`, `saver`, `prefs`, `trackVersion`, calculés `hands`, `weak`, `local`, `students` ; méthodes : `isConnectedTo(sessionId)`, `connect(sessionId, teacherId, token, prefs)`, `applyMedia(prefs)`, `toggleMic()`, `toggleCam()`, `toggleScreenShare()`, `setHand(up)`, `react(emoji)`, `sendChat(text)`, `setSaver(on)`, `attach(identity, source: 'camera' | 'screen', el: HTMLVideoElement): boolean`, `startAudio()`, `leave()`.

- [ ] **Step 1: Installer `livekit-client` et régénérer le contrat**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 install livekit-client@2.22.3 --save-exact
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types
```
Expected: `package.json` contient `"livekit-client": "2.22.3"` ; `schema.d.ts` contient `LiveToken`.

- [ ] **Step 2: Écrire les tests qui échouent**

Ajouter à `live.api.spec.ts` :
```ts
  it('calls the room endpoints', () => {
    api.token('s1').subscribe();
    const token = http.expectOne(`${base}/sessions/s1/token`);
    expect(token.request.method).toBe('POST');
    token.flush({});
    api.start('s1').subscribe();
    http.expectOne(`${base}/sessions/s1/start`).flush({});
    api.end('s1').subscribe();
    http.expectOne(`${base}/sessions/s1/end`).flush({});
    api.muteAll('s1').subscribe();
    http.expectOne(`${base}/sessions/s1/mute-all`).flush(null);
    api.mute('s1', 'u1').subscribe();
    http.expectOne(`${base}/sessions/s1/participants/u1/mute`).flush(null);
    api.remove('s1', 'u1').subscribe();
    http.expectOne(`${base}/sessions/s1/participants/u1/remove`).flush(null);
  });
```
`src/app/features/live/live-room.service.spec.ts` :
```ts
import { TestBed } from '@angular/core/testing';
import { DisconnectReason, Room, RoomEvent } from 'livekit-client';
import { LiveToken } from '../../core/api/api.types';
import { LIVEKIT_ROOM_FACTORY, LiveRoomService } from './live-room.service';

type Handler = (...args: unknown[]) => void;

export class FakeParticipant {
  attributes: Record<string, string> = {};
  isMicrophoneEnabled = false;
  isCameraEnabled = false;
  isScreenShareEnabled = false;
  connectionQuality = 'excellent';
  permissions = { canSubscribe: true, canPublish: true };
  trackPublications = new Map<string, FakePublication>();
  setMicrophoneEnabled = vi.fn(async (on: boolean) => { this.isMicrophoneEnabled = on; });
  setCameraEnabled = vi.fn(async (on: boolean) => { this.isCameraEnabled = on; });
  setScreenShareEnabled = vi.fn(async (on: boolean) => { this.isScreenShareEnabled = on; });
  setAttributes = vi.fn(async (a: Record<string, string>) => { this.attributes = { ...this.attributes, ...a }; });
  publishData = vi.fn(async () => undefined);
  getTrackPublication = vi.fn(() => undefined);
  constructor(public identity: string, public name: string, public isLocal = false) {}
}

export class FakePublication {
  setSubscribed = vi.fn();
  constructor(public kind: 'audio' | 'video', public source: 'camera' | 'microphone' | 'screen_share') {}
}

export class FakeRoom {
  private handlers = new Map<string, Handler[]>();
  localParticipant: FakeParticipant;
  remoteParticipants = new Map<string, FakeParticipant>();
  connect = vi.fn(async () => undefined);
  disconnect = vi.fn(async () => undefined);
  startAudio = vi.fn(async () => undefined);
  constructor(localIdentity: string) {
    this.localParticipant = new FakeParticipant(localIdentity, 'Moi', true);
  }
  on(event: string, fn: Handler) {
    this.handlers.set(event, [...(this.handlers.get(event) ?? []), fn]);
    return this;
  }
  removeAllListeners() {
    this.handlers.clear();
    return this;
  }
  emit(event: string, ...args: unknown[]) {
    (this.handlers.get(event) ?? []).forEach((fn) => fn(...args));
  }
}

const TOKEN = (waiting: boolean, role: 'TEACHER' | 'STUDENT' = 'STUDENT'): LiveToken => ({ url: 'ws://localhost:7880', token: 'jwt', role, waiting });
const bytes = (o: unknown) => new TextEncoder().encode(JSON.stringify(o));

describe('LiveRoomService', () => {
  let room: FakeRoom;
  let service: LiveRoomService;

  beforeEach(() => {
    room = new FakeRoom('student-1');
    TestBed.configureTestingModule({ providers: [{ provide: LIVEKIT_ROOM_FACTORY, useValue: () => room as unknown as Room }] });
    service = TestBed.inject(LiveRoomService);
  });

  it('connects without auto-subscribing and flags the teacher', async () => {
    room.remoteParticipants.set('teacher-1', new FakeParticipant('teacher-1', 'Sami'));
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    expect(room.connect).toHaveBeenCalledWith('ws://localhost:7880', 'jwt', { autoSubscribe: false });
    expect(service.isConnectedTo('s1')).toBe(true);
    expect(service.participants().find((p) => p.identity === 'teacher-1')?.isTeacher).toBe(true);
    expect(service.students().map((p) => p.identity)).toEqual(['student-1']);
  });

  it('keeps a waiting student muted until the teacher grants live rights', async () => {
    room.localParticipant.permissions = { canSubscribe: false, canPublish: false };
    await service.connect('s1', 'teacher-1', TOKEN(true), { mic: true, cam: false, saver: true });
    expect(service.waiting()).toBe(true);
    expect(room.localParticipant.setMicrophoneEnabled).not.toHaveBeenCalled();
    room.localParticipant.permissions = { canSubscribe: true, canPublish: true };
    room.emit(RoomEvent.ParticipantPermissionsChanged, undefined, room.localParticipant);
    await vi.waitFor(() => expect(service.waiting()).toBe(false));
    expect(room.localParticipant.setMicrophoneEnabled).toHaveBeenCalledWith(true);
  });

  it('sends and receives chat messages, truncated to 400 characters', async () => {
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    await service.sendChat('  Bonjour  ');
    expect(room.localParticipant.publishData).toHaveBeenCalledWith(bytes({ t: 'chat', text: 'Bonjour' }), { reliable: true });
    const teacher = new FakeParticipant('teacher-1', 'Sami');
    room.emit(RoomEvent.DataReceived, bytes({ t: 'chat', text: 'x'.repeat(450) }), teacher);
    expect(service.messages().map((m) => [m.identity, m.mine, m.text.length])).toEqual([['student-1', true, 7], ['teacher-1', false, 400]]);
  });

  it('raises the hand with an attribute and sees remote hands', async () => {
    const other = new FakeParticipant('student-2', 'Aziz');
    room.remoteParticipants.set('student-2', other);
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    await service.setHand(true);
    expect(room.localParticipant.setAttributes).toHaveBeenCalledWith({ hand: '1' });
    expect(room.localParticipant.publishData).toHaveBeenCalledWith(bytes({ t: 'hand', up: true }), { reliable: true });
    other.attributes = { hand: '1' };
    room.emit(RoomEvent.ParticipantAttributesChanged, { hand: '1' }, other);
    expect(service.hands()).toEqual(['student-1', 'student-2']);
  });

  it('trusts system messages only from the server', async () => {
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    room.emit(RoomEvent.DataReceived, bytes({ t: 'system', k: 'ended' }), new FakeParticipant('student-2', 'Aziz'));
    expect(service.endReason()).toBeNull();
    room.emit(RoomEvent.DataReceived, bytes({ t: 'system', k: 'free_warn' }), undefined);
    expect(service.freeWarning()).toBe(true);
    room.emit(RoomEvent.DataReceived, bytes({ t: 'system', k: 'ended' }), undefined);
    expect(service.endReason()).toBe('ended');
  });

  it('skips student videos in data saver mode but keeps the teacher and all audio', async () => {
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    const studentCam = new FakePublication('video', 'camera');
    const studentMic = new FakePublication('audio', 'microphone');
    const teacherCam = new FakePublication('video', 'camera');
    const student = new FakeParticipant('student-2', 'Aziz');
    student.trackPublications.set('a', studentCam);
    student.trackPublications.set('b', studentMic);
    const teacher = new FakeParticipant('teacher-1', 'Sami');
    teacher.trackPublications.set('c', teacherCam);
    room.remoteParticipants.set('student-2', student);
    room.remoteParticipants.set('teacher-1', teacher);
    room.emit(RoomEvent.TrackPublished, studentCam, student);
    room.emit(RoomEvent.TrackPublished, studentMic, student);
    room.emit(RoomEvent.TrackPublished, teacherCam, teacher);
    expect(studentCam.setSubscribed).toHaveBeenLastCalledWith(false);
    expect(studentMic.setSubscribed).toHaveBeenLastCalledWith(true);
    expect(teacherCam.setSubscribed).toHaveBeenLastCalledWith(true);
    service.setSaver(false);
    expect(studentCam.setSubscribed).toHaveBeenLastCalledWith(true);
  });

  it('reports why the room was left', async () => {
    await service.connect('s1', 'teacher-1', TOKEN(false), { mic: false, cam: false, saver: true });
    room.emit(RoomEvent.Disconnected, DisconnectReason.PARTICIPANT_REMOVED);
    expect(service.endReason()).toBe('removed');
    expect(service.connected()).toBe(false);
  });
});
```

- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./live-room.service` introuvable, `api.token` inexistant).

- [ ] **Step 4: Compléter les types et `LiveApi`**

Dans `api.types.ts` : `export type LiveToken = Schemas['LiveToken'];`

Dans `live.api.ts`, ajouter `LiveToken` à l'import et les méthodes :
```ts
  token(id: string) {
    return this.http.post<LiveToken>(`${this.base}/sessions/${id}/token`, {});
  }

  start(id: string) {
    return this.http.post<SessionDetail>(`${this.base}/sessions/${id}/start`, {});
  }

  end(id: string) {
    return this.http.post<SessionDetail>(`${this.base}/sessions/${id}/end`, {});
  }

  muteAll(id: string) {
    return this.http.post<void>(`${this.base}/sessions/${id}/mute-all`, {});
  }

  mute(id: string, userId: string) {
    return this.http.post<void>(`${this.base}/sessions/${id}/participants/${userId}/mute`, {});
  }

  remove(id: string, userId: string) {
    return this.http.post<void>(`${this.base}/sessions/${id}/participants/${userId}/remove`, {});
  }
```

- [ ] **Step 5: Écrire `LiveRoomService`**

`src/app/features/live/live-room.service.ts` :
```ts
import { computed, inject, Injectable, InjectionToken, signal } from '@angular/core';
import {
  ConnectionQuality, DisconnectReason, Participant, RemoteParticipant, RemoteTrackPublication, Room, RoomEvent, Track, TrackPublication,
} from 'livekit-client';
import { LiveToken } from '../../core/api/api.types';

export type Quality = 'good' | 'weak' | 'unknown';
export type EndReason = 'ended' | 'removed' | 'left' | 'error';

export interface LiveParticipant {
  identity: string;
  name: string;
  isTeacher: boolean;
  isLocal: boolean;
  micOn: boolean;
  camOn: boolean;
  hand: boolean;
  quality: Quality;
}

export interface ChatMessage {
  id: number;
  identity: string;
  name: string;
  text: string;
  mine: boolean;
}

export interface Reaction {
  id: number;
  emoji: string;
  identity: string;
}

export interface JoinPrefs {
  mic: boolean;
  cam: boolean;
  saver: boolean;
}

export const REACTIONS = ['👍', '👏', '❓', '🙌'] as const;
/** Taille maximale d'un message de données (JSON, en caractères). */
export const MAX_MESSAGE = 500;
export const MAX_CHAT_TEXT = 400;

export type RoomFactory = () => Room;
export const LIVEKIT_ROOM_FACTORY = new InjectionToken<RoomFactory>('LIVEKIT_ROOM_FACTORY', {
  providedIn: 'root',
  factory: () => () => new Room({ adaptiveStream: true, dynacast: true, publishDefaults: { simulcast: true } }),
});

type DataMessage =
  | { t: 'chat'; text: string }
  | { t: 'hand'; up: boolean }
  | { t: 'react'; e: string }
  | { t: 'system'; k: 'free_warn' | 'ended' };

function toQuality(q: ConnectionQuality | string | undefined): Quality {
  if (q === ConnectionQuality.Poor || q === ConnectionQuality.Lost) return 'weak';
  if (q === ConnectionQuality.Excellent || q === ConnectionQuality.Good) return 'good';
  return 'unknown';
}

/**
 * État de la salle LiveKit en signals. Une seule salle à la fois ; partagé entre le lobby et la salle
 * (le prof se connecte dès le lobby pour voir les élèves en attente).
 */
@Injectable({ providedIn: 'root' })
export class LiveRoomService {
  private readonly factory = inject(LIVEKIT_ROOM_FACTORY);
  private readonly encoder = new TextEncoder();
  private readonly decoder = new TextDecoder();
  private room: Room | null = null;
  private teacherId = '';
  private nextId = 1;
  private audioHost: HTMLElement | null = null;
  private pendingPrefs: JoinPrefs = { mic: false, cam: false, saver: true };

  readonly sessionId = signal<string | null>(null);
  readonly role = signal<'TEACHER' | 'STUDENT' | null>(null);
  readonly connected = signal(false);
  readonly waiting = signal(false);
  readonly reconnecting = signal(false);
  readonly participants = signal<LiveParticipant[]>([]);
  readonly activeSpeakers = signal<string[]>([]);
  readonly messages = signal<ChatMessage[]>([]);
  readonly connectionQuality = signal<Quality>('unknown');
  readonly screenShare = signal<string | null>(null);
  readonly freeWarning = signal(false);
  readonly endReason = signal<EndReason | null>(null);
  readonly reaction = signal<Reaction | null>(null);
  readonly saver = signal(true);
  /** Choix de la pré-connexion (élève) transmis à la salle. */
  readonly prefs = signal<JoinPrefs>({ mic: false, cam: false, saver: true });
  /** Incrémenté à chaque changement de pistes : les tuiles se ré-attachent. */
  readonly trackVersion = signal(0);

  readonly hands = computed(() => this.participants().filter((p) => p.hand).map((p) => p.identity));
  readonly weak = computed(() => this.connectionQuality() === 'weak');
  readonly local = computed(() => this.participants().find((p) => p.isLocal) ?? null);
  readonly students = computed(() => this.participants().filter((p) => !p.isTeacher));

  isConnectedTo(sessionId: string): boolean {
    return this.connected() && this.sessionId() === sessionId;
  }

  async connect(sessionId: string, teacherId: string, token: LiveToken, prefs: JoinPrefs): Promise<void> {
    await this.close();
    const room = this.factory();
    this.room = room;
    this.teacherId = teacherId;
    this.pendingPrefs = prefs;
    this.sessionId.set(sessionId);
    this.role.set(token.role);
    this.saver.set(prefs.saver);
    this.messages.set([]);
    this.endReason.set(null);
    this.freeWarning.set(false);
    this.screenShare.set(null);
    this.listen(room);
    await room.connect(token.url, token.token, { autoSubscribe: false });
    this.connected.set(true);
    this.refreshWaiting();
    if (!this.waiting()) await this.applyMedia(prefs);
    this.applySubscriptions();
    this.sync();
  }

  async applyMedia(prefs: Pick<JoinPrefs, 'mic' | 'cam'>): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local) return;
    try {
      await local.setMicrophoneEnabled(prefs.mic);
      await local.setCameraEnabled(prefs.cam);
    } catch {
      // micro ou caméra refusé : la personne reste dans la salle sans média
    }
    this.sync();
  }

  async toggleMic(): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local || this.waiting()) return;
    await local.setMicrophoneEnabled(!local.isMicrophoneEnabled);
    this.sync();
  }

  async toggleCam(): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local || this.waiting()) return;
    await local.setCameraEnabled(!local.isCameraEnabled);
    this.sync();
  }

  async toggleScreenShare(): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local || this.role() !== 'TEACHER') return;
    await local.setScreenShareEnabled(!local.isScreenShareEnabled);
    this.sync();
  }

  async setHand(up: boolean): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local) return;
    await local.setAttributes({ hand: up ? '1' : '0' });
    await this.publish({ t: 'hand', up });
    this.sync();
  }

  async react(emoji: string): Promise<void> {
    const local = this.room?.localParticipant;
    if (!local || !(REACTIONS as readonly string[]).includes(emoji)) return;
    await this.publish({ t: 'react', e: emoji });
    this.reaction.set({ id: this.nextId++, emoji, identity: local.identity });
  }

  async sendChat(text: string): Promise<void> {
    const local = this.room?.localParticipant;
    const clean = text.trim().slice(0, MAX_CHAT_TEXT);
    if (!local || !clean) return;
    await this.publish({ t: 'chat', text: clean });
    this.pushChat(local.identity, local.name || local.identity, clean, true);
  }

  setSaver(on: boolean): void {
    this.saver.set(on);
    this.applySubscriptions();
  }

  attach(identity: string, source: 'camera' | 'screen', element: HTMLVideoElement): boolean {
    const room = this.room;
    if (!room) return false;
    const participant: Participant | undefined =
      identity === room.localParticipant.identity ? room.localParticipant : room.remoteParticipants.get(identity);
    const publication = participant?.getTrackPublication(source === 'camera' ? Track.Source.Camera : Track.Source.ScreenShare);
    const track = publication?.track;
    if (!track || publication.isMuted) return false;
    track.attach(element);
    return true;
  }

  async startAudio(): Promise<void> {
    await this.room?.startAudio();
  }

  async leave(): Promise<void> {
    if (!this.endReason()) this.endReason.set('left');
    await this.close();
  }

  private async close(): Promise<void> {
    const room = this.room;
    this.room = null;
    if (room) {
      room.removeAllListeners();
      await room.disconnect();
    }
    this.audioHost?.remove();
    this.audioHost = null;
    this.connected.set(false);
    this.waiting.set(false);
    this.reconnecting.set(false);
    this.participants.set([]);
  }

  private listen(room: Room): void {
    room
      .on(RoomEvent.ParticipantConnected, () => this.sync())
      .on(RoomEvent.ParticipantDisconnected, () => this.sync())
      .on(RoomEvent.TrackPublished, (publication, participant) => {
        this.applySubscription(publication, participant);
        this.sync();
      })
      .on(RoomEvent.TrackUnpublished, () => this.sync())
      .on(RoomEvent.TrackSubscribed, (track) => {
        if (track.kind === Track.Kind.Audio) this.attachAudio(track);
        this.sync();
      })
      .on(RoomEvent.TrackUnsubscribed, (track) => {
        track.detach().forEach((el) => el.remove());
        this.sync();
      })
      .on(RoomEvent.LocalTrackPublished, () => this.sync())
      .on(RoomEvent.LocalTrackUnpublished, () => this.sync())
      .on(RoomEvent.TrackMuted, () => this.sync())
      .on(RoomEvent.TrackUnmuted, () => this.sync())
      .on(RoomEvent.ActiveSpeakersChanged, (speakers) => this.activeSpeakers.set(speakers.map((s) => s.identity)))
      .on(RoomEvent.ConnectionQualityChanged, (quality, participant) => {
        if (participant.isLocal) {
          this.connectionQuality.set(toQuality(quality));
          this.applySubscriptions();
        }
        this.sync();
      })
      .on(RoomEvent.ParticipantAttributesChanged, () => this.sync())
      .on(RoomEvent.ParticipantPermissionsChanged, (_previous, participant) => {
        if (participant.isLocal) void this.onLocalPermissions();
      })
      .on(RoomEvent.DataReceived, (payload, participant) => this.onData(payload, participant))
      .on(RoomEvent.Reconnecting, () => this.reconnecting.set(true))
      .on(RoomEvent.Reconnected, () => this.reconnecting.set(false))
      .on(RoomEvent.Disconnected, (reason) => this.onDisconnected(reason));
  }

  private refreshWaiting(): void {
    const permissions = this.room?.localParticipant.permissions;
    this.waiting.set(this.role() === 'STUDENT' && !!permissions && !permissions.canSubscribe);
  }

  /** Admission par le prof (UpdateParticipant) : on quitte l'attente et on applique les choix de la pré-connexion. */
  private async onLocalPermissions(): Promise<void> {
    const wasWaiting = this.waiting();
    this.refreshWaiting();
    if (wasWaiting && !this.waiting()) {
      await this.applyMedia(this.pendingPrefs);
      this.applySubscriptions();
    }
    this.sync();
  }

  /** Audio de tous ; caméra et écran du prof ; vidéos d'élèves seulement hors économie de données et hors réseau faible. */
  private wantsVideo(participant: Participant, source: Track.Source): boolean {
    if (participant.identity === this.teacherId || source === Track.Source.ScreenShare) return true;
    return !(this.saver() || this.weak());
  }

  private applySubscription(publication: TrackPublication, participant: Participant): void {
    if (this.waiting() || participant.isLocal || !('setSubscribed' in publication)) return;
    const subscribe = publication.kind === Track.Kind.Audio || this.wantsVideo(participant, publication.source);
    (publication as RemoteTrackPublication).setSubscribed(subscribe);
  }

  private applySubscriptions(): void {
    this.room?.remoteParticipants.forEach((p) => p.trackPublications.forEach((pub) => this.applySubscription(pub, p)));
  }

  private sync(): void {
    const room = this.room;
    if (!room) {
      this.participants.set([]);
      return;
    }
    const all: Participant[] = [room.localParticipant, ...room.remoteParticipants.values()];
    let sharer: string | null = null;
    this.participants.set(all.map((p) => {
      if (p.isScreenShareEnabled) sharer = p.identity;
      return {
        identity: p.identity,
        name: p.name || p.identity,
        isTeacher: p.identity === this.teacherId,
        isLocal: p === room.localParticipant,
        micOn: p.isMicrophoneEnabled,
        camOn: p.isCameraEnabled,
        hand: p.attributes?.['hand'] === '1',
        quality: toQuality(p.connectionQuality),
      };
    }));
    this.screenShare.set(sharer);
    this.trackVersion.update((v) => v + 1);
  }

  private onData(payload: Uint8Array, participant?: RemoteParticipant): void {
    let message: DataMessage;
    try {
      message = JSON.parse(this.decoder.decode(payload)) as DataMessage;
    } catch {
      return;
    }
    switch (message?.t) {
      case 'chat':
        if (participant && typeof message.text === 'string') {
          this.pushChat(participant.identity, participant.name || participant.identity, message.text.slice(0, MAX_CHAT_TEXT), false);
        }
        break;
      case 'hand':
        this.sync();
        break;
      case 'react':
        if (participant && (REACTIONS as readonly string[]).includes(message.e)) {
          this.reaction.set({ id: this.nextId++, emoji: message.e, identity: participant.identity });
        }
        break;
      case 'system':
        if (participant) return; // seul le serveur (SendData, sans participant) envoie des messages système
        if (message.k === 'free_warn') this.freeWarning.set(true);
        if (message.k === 'ended') this.endReason.set('ended');
        break;
      default:
        break;
    }
  }

  private async publish(message: DataMessage): Promise<void> {
    const json = JSON.stringify(message);
    if (!this.room || json.length > MAX_MESSAGE) return;
    await this.room.localParticipant.publishData(this.encoder.encode(json), { reliable: true });
  }

  private pushChat(identity: string, name: string, text: string, mine: boolean): void {
    this.messages.update((list) => [...list, { id: this.nextId++, identity, name, text, mine }]);
  }

  private attachAudio(track: Track): void {
    if (!this.audioHost) {
      this.audioHost = document.createElement('div');
      this.audioHost.hidden = true;
      document.body.appendChild(this.audioHost);
    }
    this.audioHost.appendChild(track.attach());
  }

  private onDisconnected(reason?: DisconnectReason): void {
    this.connected.set(false);
    this.reconnecting.set(false);
    if (this.endReason()) return;
    this.endReason.set(
      reason === DisconnectReason.PARTICIPANT_REMOVED ? 'removed' : reason === DisconnectReason.ROOM_DELETED ? 'ended' : 'error',
    );
  }
}
```

- [ ] **Step 6: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS ; le build ne place pas `livekit-client` dans le bundle initial (`main-*.js` sous le budget de 600 kB) puisque le service n'est importé que par des composants chargés à la demande.

- [ ] **Step 7: Point de contrôle (pas de commit)**

Fichiers : `package.json`, `package-lock.json`, `api/openapi.json`, `schema.d.ts`, `api.types.ts`, `live.api.ts`, `live.api.spec.ts` (modifiés) ; `features/live/{live-room.service.ts,live-room.service.spec.ts}` (créés).

---
## Task 13: Frontend — lobby du prof et pré-connexion de l'élève (`/sessions/:id/lobby`)

**Files:**
- Create: `elearn-frontend/src/app/features/live/media-check.ts`
- Create: `elearn-frontend/src/app/features/live/teacher-lobby.component.ts`, `prejoin.component.ts`, `lobby.page.ts`, `lobby.page.spec.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`

**Interfaces:**
- Consumes: `LiveApi.session/token/start`, `LiveRoomService` (`isConnectedTo`, `connect`, `students`, `connectionQuality`, `prefs`), `ctaFor`, `STUDENT_EARLY_MIN`, `minutesUntil`, `timeOf`, `toneOf`, `pluralKey` (`shared/plural.ts`), `SessionStore.me()`.
- Produces:
  - `MediaCheck` (`providedIn: 'root'`) : `check(kind: 'audio' | 'video'): Promise<MediaState>`, `preview(): Promise<{ stream: MediaStream | null; state: MediaState }>`, `stop(stream: MediaStream | null): void` ; `MediaState = 'checking' | 'ok' | 'denied' | 'missing'`.
  - `<app-teacher-lobby [detail]>` (testids `lobby-waiting-count`, `lobby-check-mic`, `lobby-check-cam`, `lobby-check-network`, `lobby-support`, `lobby-not-open`, `lobby-error`, `lobby-start`, `lobby-in-person`).
  - `<app-prejoin [detail]>` (testids `prejoin-preview`, `prejoin-mic`, `prejoin-cam`, `prejoin-saver`, `prejoin-denied`, `prejoin-retry`, `prejoin-not-open`, `prejoin-join`).
  - `LobbyPage` (route `/sessions/:sessionId/lobby`) : prof → lobby ; élève → pré-connexion ; autre rôle → redirection vers `/sessions/:id`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/app/features/live/lobby.page.spec.ts` :
```ts
import { HttpErrorResponse } from '@angular/common/http';
import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of, throwError } from 'rxjs';
import { click, el, settle, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { SessionStore } from '../../core/session/session.store';
import { LiveApi } from './live.api';
import { LiveRoomService } from './live-room.service';
import { LobbyPage } from './lobby.page';
import { MediaCheck } from './media-check';
import { card, detail } from './live-fixtures';

describe('LobbyPage', () => {
  let api: Record<string, ReturnType<typeof vi.fn>>;
  let room: Record<string, unknown>;
  let media: Record<string, ReturnType<typeof vi.fn>>;
  let router: Router;

  async function render() {
    const fixture = TestBed.createComponent(LobbyPage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    await settle(fixture);
    return fixture;
  }

  beforeEach(async () => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date('2026-10-06T16:52:00Z'));
    api = {
      session: vi.fn().mockReturnValue(of(detail())),
      token: vi.fn().mockReturnValue(of({ url: 'ws://localhost:7880', token: 'jwt', role: 'TEACHER', waiting: false })),
      start: vi.fn().mockReturnValue(of(detail({ session: card({ status: 'LIVE' }) }))),
    };
    room = {
      isConnectedTo: vi.fn(() => false),
      connect: vi.fn(async () => undefined),
      students: signal([{ identity: 'st1', name: 'Aziz', isTeacher: false, isLocal: false, micOn: false, camOn: false, hand: false, quality: 'good' }]),
      connectionQuality: signal('good'),
      prefs: signal({ mic: false, cam: false, saver: true }),
    };
    media = {
      check: vi.fn(async () => 'ok'),
      preview: vi.fn(async () => ({ stream: null, state: 'denied' })),
      stop: vi.fn(),
    };
    await TestBed.configureTestingModule({
      imports: [LobbyPage, translocoTesting()],
      providers: [
        provideRouter([]),
        { provide: LiveApi, useValue: api },
        { provide: LiveRoomService, useValue: room },
        { provide: MediaCheck, useValue: media },
        { provide: SessionStore, useValue: { me: signal({ displayName: 'Rania Trabelsi', studentSchoolLevel: 'SECONDARY_2' }) } },
      ],
    }).compileComponents();
    router = TestBed.inject(Router);
    vi.spyOn(router, 'navigate').mockResolvedValue(true);
  });

  afterEach(() => vi.useRealTimers());

  it('connects the teacher, counts waiting students and starts', async () => {
    const fixture = await render();
    expect(room['connect']).toHaveBeenCalledWith('s1', 't1', expect.objectContaining({ token: 'jwt' }), { mic: false, cam: false, saver: false });
    expect(el(fixture, '[data-testid=lobby-waiting-count]').textContent).toContain('live.lobby.waiting_one');
    expect(el(fixture, '[data-testid=lobby-check-mic]').textContent).toContain('live.lobby.ok');
    click(fixture, '[data-testid=lobby-start]');
    await settle(fixture);
    expect(api['start']).toHaveBeenCalledWith('s1');
    expect(router.navigate).toHaveBeenCalledWith(['/sessions', 's1', 'live']);
  });

  it('tells the teacher when the room is not open yet', async () => {
    api['token'].mockReturnValue(throwError(() => new HttpErrorResponse({ status: 409, error: { code: 'SESSION_NOT_OPEN_YET' } })));
    const fixture = await render();
    expect(text(fixture)).toContain('live.lobby.notOpen');
    expect(el<HTMLButtonElement>(fixture, '[data-testid=lobby-start]').disabled).toBe(true);
  });

  it('lets a student join the waiting room with mic and camera off and data saver on', async () => {
    api['session'].mockReturnValue(of(detail({ session: card({ viewerRole: 'STUDENT' }) })));
    const fixture = await render();
    expect(el(fixture, '[data-testid=prejoin-mic]').getAttribute('aria-pressed')).toBe('false');
    expect(el(fixture, '[data-testid=prejoin-cam]').getAttribute('aria-pressed')).toBe('false');
    expect(el(fixture, '[data-testid=prejoin-saver]').getAttribute('aria-checked')).toBe('true');
    expect(el(fixture, '[data-testid=prejoin-join]').textContent).toContain('live.prejoin.waitingRoom');
    click(fixture, '[data-testid=prejoin-mic]');
    click(fixture, '[data-testid=prejoin-join]');
    expect((room['prefs'] as ReturnType<typeof signal>)()).toEqual({ mic: true, cam: false, saver: true });
    expect(router.navigate).toHaveBeenCalledWith(['/sessions', 's1', 'live']);
  });

  it('explains a blocked camera with a retry button', async () => {
    api['session'].mockReturnValue(of(detail({ session: card({ viewerRole: 'STUDENT' }) })));
    const fixture = await render();
    click(fixture, '[data-testid=prejoin-cam]');
    await settle(fixture);
    expect(el(fixture, '[data-testid=prejoin-denied]').textContent).toContain('live.prejoin.deniedTitle');
    expect(el(fixture, '[data-testid=prejoin-retry]')).toBeTruthy();
  });

  it('keeps the student out before the room opens', async () => {
    vi.setSystemTime(new Date('2026-10-06T16:30:00Z'));
    api['session'].mockReturnValue(of(detail({ session: card({ viewerRole: 'STUDENT' }) })));
    const fixture = await render();
    expect(el<HTMLButtonElement>(fixture, '[data-testid=prejoin-join]').disabled).toBe(true);
    expect(el(fixture, '[data-testid=prejoin-not-open]').textContent).toContain('live.status.soon');
  });
});
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./lobby.page`, `./media-check` introuvables).

- [ ] **Step 3: Écrire `media-check.ts`**

```ts
import { Injectable } from '@angular/core';

export type MediaState = 'checking' | 'ok' | 'denied' | 'missing';

function stateOf(error: unknown): MediaState {
  return (error as DOMException | undefined)?.name === 'NotAllowedError' ? 'denied' : 'missing';
}

/** Accès caméra et micro avant d'entrer dans la salle (vérifications du lobby, aperçu de la pré-connexion). */
@Injectable({ providedIn: 'root' })
export class MediaCheck {
  async check(kind: 'audio' | 'video'): Promise<MediaState> {
    if (!navigator.mediaDevices?.getUserMedia) return 'missing';
    try {
      const stream = await navigator.mediaDevices.getUserMedia(kind === 'audio' ? { audio: true } : { video: true });
      this.stop(stream);
      return 'ok';
    } catch (error) {
      return stateOf(error);
    }
  }

  async preview(): Promise<{ stream: MediaStream | null; state: MediaState }> {
    if (!navigator.mediaDevices?.getUserMedia) return { stream: null, state: 'missing' };
    try {
      return { stream: await navigator.mediaDevices.getUserMedia({ video: true }), state: 'ok' };
    } catch (error) {
      return { stream: null, state: stateOf(error) };
    }
  }

  stop(stream: MediaStream | null): void {
    stream?.getTracks().forEach((track) => track.stop());
  }
}
```

- [ ] **Step 4: Écrire le lobby du prof**

`src/app/features/live/teacher-lobby.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal, untracked } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { SessionDetail } from '../../core/api/api.types';
import { pluralKey } from '../../shared/plural';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent, IconName } from '../../shared/ui/icon.component';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { LiveApi } from './live.api';
import { LiveRoomService } from './live-room.service';
import { timeOf } from './live-time';
import { MediaCheck, MediaState } from './media-check';

interface CheckRow {
  testId: string;
  icon: IconName;
  label: string;
  value: string;
  ok: boolean;
}

@Component({
  selector: 'app-teacher-lobby',
  imports: [TranslocoPipe, AvatarComponent, ButtonComponent, IconComponent, TopBarComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[560px] flex-col gap-5">
      <app-top-bar class="-mx-3" [title]="'live.lobby.title' | transloco" (back)="back()" />
      <article class="flex flex-col gap-3 rounded-[20px] bg-surface p-5 shadow-card">
        <div class="flex items-center gap-3">
          <app-avatar shape="square" [name]="detail().session.groupName" [size]="48" />
          <div class="min-w-0">
            <h1 dir="auto" class="font-display text-h2 font-bold">{{ detail().session.title }}</h1>
            <p class="text-small text-ink-3">
              {{ 'live.lobby.today' | transloco }} · <bdi dir="ltr">{{ time(detail().session.startsAt) }} – {{ time(detail().session.endsAt) }}</bdi>
            </p>
          </div>
        </div>
        @if (detail().session.mode === 'ONLINE') {
          <p role="status" class="flex items-center gap-2 rounded-xl bg-success-tint p-3 font-semibold text-success-ink" data-testid="lobby-waiting-count">
            <app-icon name="users" [size]="18" /> {{ waitingLabel() }}
          </p>
        }
      </article>

      @if (detail().session.mode === 'IN_PERSON') {
        <p class="rounded-2xl bg-canvas p-4 font-semibold" data-testid="lobby-in-person">{{ 'live.lobby.inPerson' | transloco }}</p>
      } @else {
        <h2 class="font-display text-h2 font-bold">{{ 'live.lobby.checklist' | transloco }}</h2>
        <ul class="flex flex-col divide-y divide-line-faint rounded-2xl bg-surface shadow-line">
          @for (row of checks(); track row.testId) {
            <li class="flex min-h-14 items-center gap-3 px-4" [attr.data-testid]="row.testId">
              <app-icon [name]="row.icon" [size]="20" />
              <span class="flex-1 font-semibold">{{ row.label }}</span>
              <span class="flex items-center gap-1.5 text-small font-semibold" [class]="row.ok ? 'text-success-ink' : 'text-danger'">
                {{ row.value }} <app-icon [name]="row.ok ? 'circle-check' : 'circle-alert'" [size]="18" />
              </span>
            </li>
          }
        </ul>

        <section class="flex items-center gap-3 rounded-2xl bg-surface p-4 shadow-line" data-testid="lobby-support">
          <app-icon name="file-text" [size]="22" />
          <div class="min-w-0 flex-1">
            <p class="text-caption font-semibold text-ink-3">{{ 'live.lobby.support' | transloco }}</p>
            @if (detail().material; as m) {
              <p dir="auto" class="truncate font-semibold">{{ m.filename }}</p>
            } @else {
              <p class="text-small text-ink-2">{{ 'live.lobby.noSupport' | transloco }}</p>
            }
          </div>
        </section>

        @if (notOpen()) {
          <p role="status" class="font-semibold text-warning-ink" data-testid="lobby-not-open">{{ 'live.lobby.notOpen' | transloco }}</p>
        }
        @if (error(); as code) {
          <p role="alert" class="font-semibold text-danger" data-testid="lobby-error">{{ 'errors.' + code | transloco }}</p>
        }
        <button type="button" appBtn variant="danger" size="lg" data-testid="lobby-start" [block]="true" [disabled]="notOpen()" [loading]="starting()" (click)="start()">
          <span class="size-2.5 rounded-full bg-white" aria-hidden="true"></span>
          {{ (detail().session.status === 'LIVE' ? 'live.lobby.rejoin' : 'live.lobby.startNow') | transloco }}
        </button>
        <p class="text-center text-caption text-ink-3">{{ 'live.lobby.startHint' | transloco }}</p>
      }
    </section>
  `,
})
export class TeacherLobbyComponent {
  readonly detail = input.required<SessionDetail>();

  private readonly api = inject(LiveApi);
  private readonly room = inject(LiveRoomService);
  private readonly media = inject(MediaCheck);
  private readonly transloco = inject(TranslocoService);
  private readonly router = inject(Router);

  protected readonly time = timeOf;
  protected readonly micState = signal<MediaState>('checking');
  protected readonly camState = signal<MediaState>('checking');
  protected readonly notOpen = signal(false);
  protected readonly starting = signal(false);
  protected readonly error = signal<string | null>(null);

  protected readonly waitingLabel = computed(() => {
    const n = this.room.students().length;
    if (n === 0) return this.transloco.translate('live.lobby.waitingNone');
    return this.transloco.translate(pluralKey(this.transloco.getActiveLang(), 'live.lobby.waiting', n), { count: n });
  });

  protected readonly checks = computed<CheckRow[]>(() => {
    const t = (key: string) => this.transloco.translate(key);
    const media = (state: MediaState) => (state === 'ok' ? t('live.lobby.ok') : state === 'checking' ? t('live.lobby.checking') : t('live.lobby.blocked'));
    const weak = this.room.connectionQuality() === 'weak';
    return [
      { testId: 'lobby-check-mic', icon: 'mic', label: t('live.lobby.mic'), value: media(this.micState()), ok: this.micState() !== 'denied' && this.micState() !== 'missing' },
      { testId: 'lobby-check-cam', icon: 'video', label: t('live.lobby.cam'), value: media(this.camState()), ok: this.camState() !== 'denied' && this.camState() !== 'missing' },
      { testId: 'lobby-check-network', icon: 'wifi', label: t('live.lobby.network'), value: t(weak ? 'live.lobby.weak' : 'live.lobby.good'), ok: !weak },
      { testId: 'lobby-check-waiting', icon: 'users', label: t('live.lobby.waitingRoom'), value: t('live.lobby.enabled'), ok: true },
    ];
  });

  constructor() {
    effect(() => {
      const d = this.detail();
      untracked(() => {
        if (d.session.mode !== 'ONLINE') return;
        void this.media.check('audio').then((s) => this.micState.set(s));
        void this.media.check('video').then((s) => this.camState.set(s));
        this.connect(d);
      });
    });
  }

  private connect(d: SessionDetail): void {
    if (this.room.isConnectedTo(d.session.id)) return;
    this.api.token(d.session.id).subscribe({
      next: (token) => void this.room.connect(d.session.id, d.teacherId, token, { mic: false, cam: false, saver: false }),
      error: (e) => {
        const code = errorCode(e);
        if (code === 'SESSION_NOT_OPEN_YET') this.notOpen.set(true);
        else this.error.set(code);
      },
    });
  }

  protected start(): void {
    const id = this.detail().session.id;
    if (this.detail().session.status === 'LIVE') {
      void this.router.navigate(['/sessions', id, 'live']);
      return;
    }
    this.starting.set(true);
    this.api.start(id).subscribe({
      next: () => {
        this.starting.set(false);
        void this.router.navigate(['/sessions', id, 'live']);
      },
      error: (e) => {
        this.starting.set(false);
        this.error.set(errorCode(e));
      },
    });
  }

  protected back(): void {
    void this.router.navigate(['/sessions', this.detail().session.id]);
  }
}
```

- [ ] **Step 5: Écrire la pré-connexion de l'élève**

`src/app/features/live/prejoin.component.ts` :
```ts
import {
  ChangeDetectionStrategy, Component, computed, DestroyRef, effect, ElementRef, inject, input, signal, viewChild,
} from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionDetail } from '../../core/api/api.types';
import { SessionStore } from '../../core/session/session.store';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { toneOf } from '../student/student-tone';
import { LiveRoomService } from './live-room.service';
import { minutesUntil, timeOf } from './live-time';
import { MediaCheck } from './media-check';
import { ctaFor } from './session-labels';

@Component({
  selector: 'app-prejoin',
  imports: [TranslocoPipe, AvatarComponent, ButtonComponent, IconComponent, TopBarComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[560px] flex-col gap-5">
      <app-top-bar class="-mx-3" [headingLevel]="2" (back)="back()" />
      <div>
        <h1 class="font-display font-bold" [class]="kid() ? 'text-kid-h1' : 'text-h1'">{{ (kid() ? 'live.prejoin.titleKid' : 'live.prejoin.title') | transloco }}</h1>
        <p class="text-ink-2"><span dir="auto">{{ detail().session.title }}</span> · <bdi dir="ltr">{{ time(detail().session.startsAt) }} – {{ time(detail().session.endsAt) }}</bdi></p>
      </div>

      <div class="relative aspect-[4/3] overflow-hidden rounded-[20px] bg-ink" data-testid="prejoin-preview">
        <video #preview autoplay playsinline muted class="size-full -scale-x-100 object-cover" [class.hidden]="!cam()" [attr.aria-label]="'live.prejoin.camPreview' | transloco"></video>
        @if (!cam()) {
          <div class="absolute inset-0 flex items-center justify-center"><app-avatar tone="student" [name]="myName()" [size]="96" /></div>
        }
        <div class="absolute inset-x-0 bottom-3 flex justify-center gap-3">
          <button type="button" class="flex size-13 items-center justify-center rounded-full" data-testid="prejoin-mic"
                  [class]="mic() ? 'bg-white text-ink' : 'bg-danger text-white'" [attr.aria-pressed]="mic()" [attr.aria-label]="'live.prejoin.mic' | transloco"
                  (click)="mic.set(!mic())">
            <app-icon [name]="mic() ? 'mic' : 'mic-off'" />
          </button>
          <button type="button" class="flex size-13 items-center justify-center rounded-full" data-testid="prejoin-cam"
                  [class]="cam() ? 'bg-white text-ink' : 'bg-danger text-white'" [attr.aria-pressed]="cam()" [attr.aria-label]="'live.prejoin.cam' | transloco"
                  (click)="toggleCam()">
            <app-icon [name]="cam() ? 'video' : 'video-off'" />
          </button>
        </div>
      </div>

      @if (denied()) {
        <div role="alert" class="flex flex-col gap-2 rounded-2xl bg-danger-soft p-4" data-testid="prejoin-denied">
          <p class="font-semibold text-danger">{{ 'live.prejoin.deniedTitle' | transloco }}</p>
          <p class="text-small text-ink-2">{{ 'live.prejoin.deniedText' | transloco }}</p>
          <button type="button" appBtn variant="secondary" size="sm" data-testid="prejoin-retry" (click)="toggleCam()">{{ 'live.prejoin.retry' | transloco }}</button>
        </div>
      }

      <div class="flex items-center gap-3 rounded-2xl bg-surface p-4 shadow-line">
        <app-icon name="gauge" [size]="20" />
        <div class="min-w-0 flex-1">
          <p class="font-semibold" id="prejoin-saver-label">{{ 'live.prejoin.saver' | transloco }}</p>
          <p class="text-caption text-ink-3">{{ 'live.prejoin.saverHint' | transloco }}</p>
        </div>
        <button type="button" role="switch" class="relative h-7 w-12 shrink-0 rounded-full transition" data-testid="prejoin-saver"
                aria-labelledby="prejoin-saver-label" [class]="saver() ? 'bg-success' : 'bg-line-strong'" [attr.aria-checked]="saver()" (click)="saver.set(!saver())">
          <span class="absolute top-1 size-5 rounded-full bg-white transition-all" [style.inset-inline-start.px]="saver() ? 24 : 4"></span>
        </button>
      </div>

      @if (!open() && detail().session.status === 'SCHEDULED') {
        <p role="status" class="flex items-center gap-2 font-semibold text-warning-ink" data-testid="prejoin-not-open">
          <app-icon name="clock" [size]="18" /> {{ 'live.status.soon' | transloco: { m: minutesLeft() } }}
        </p>
      }
      <button type="button" appBtn size="lg" data-testid="prejoin-join" [variant]="kid() ? 'kid' : 'primary'" [block]="true" [disabled]="!open()" (click)="join()">
        {{ (detail().session.status === 'LIVE' ? 'live.prejoin.joinNow' : 'live.prejoin.waitingRoom') | transloco }}
      </button>
    </section>
  `,
})
export class PrejoinComponent {
  readonly detail = input.required<SessionDetail>();

  private readonly room = inject(LiveRoomService);
  private readonly media = inject(MediaCheck);
  private readonly session = inject(SessionStore);
  private readonly router = inject(Router);
  private readonly video = viewChild.required<ElementRef<HTMLVideoElement>>('preview');

  protected readonly time = timeOf;
  protected readonly mic = signal(false);
  protected readonly cam = signal(false);
  protected readonly saver = signal(true);
  protected readonly denied = signal(false);
  private readonly stream = signal<MediaStream | null>(null);
  private readonly now = signal(new Date());

  protected readonly kid = computed(() => toneOf(this.session.me()?.studentSchoolLevel) === 'kid');
  protected readonly myName = computed(() => this.session.me()?.displayName ?? '');
  protected readonly open = computed(() => ctaFor(this.detail().session, this.now()) !== null);
  protected readonly minutesLeft = computed(() => Math.max(1, minutesUntil(this.detail().session.startsAt, this.now())));

  constructor() {
    const timer = setInterval(() => this.now.set(new Date()), 15_000);
    inject(DestroyRef).onDestroy(() => {
      clearInterval(timer);
      this.media.stop(this.stream());
    });
    effect(() => {
      const element = this.video().nativeElement;
      element.srcObject = this.stream();
    });
  }

  async toggleCam(): Promise<void> {
    if (this.cam()) {
      this.media.stop(this.stream());
      this.stream.set(null);
      this.cam.set(false);
      return;
    }
    const { stream, state } = await this.media.preview();
    this.denied.set(state === 'denied' || state === 'missing');
    this.stream.set(stream);
    this.cam.set(!!stream);
  }

  protected join(): void {
    if (!this.open()) return;
    this.media.stop(this.stream());
    this.stream.set(null);
    this.room.prefs.set({ mic: this.mic(), cam: this.cam(), saver: this.saver() });
    void this.router.navigate(['/sessions', this.detail().session.id, 'live']);
  }

  protected back(): void {
    void this.router.navigate(['/sessions', this.detail().session.id]);
  }
}
```

- [ ] **Step 6: Écrire la page et la route**

`src/app/features/live/lobby.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, effect, inject, input, signal } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { SessionDetail } from '../../core/api/api.types';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { StateScreenComponent } from '../../shared/ui/state-screen.component';
import { LiveApi } from './live.api';
import { PrejoinComponent } from './prejoin.component';
import { TeacherLobbyComponent } from './teacher-lobby.component';

@Component({
  selector: 'app-lobby-page',
  imports: [TranslocoPipe, PrejoinComponent, SkeletonComponent, StateScreenComponent, TeacherLobbyComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (error(); as code) {
      <app-state-screen tone="neutral" icon="calendar-x" [title]="'live.loadError' | transloco" [text]="'errors.' + code | transloco" />
    } @else if (detail(); as d) {
      @switch (d.session.viewerRole) {
        @case ('TEACHER') { <app-teacher-lobby [detail]="d" /> }
        @case ('STUDENT') { <app-prejoin [detail]="d" /> }
      }
    } @else {
      <app-skeleton [h]="240" [r]="20" />
    }
  `,
})
export class LobbyPage {
  readonly sessionId = input.required<string>();

  private readonly api = inject(LiveApi);
  private readonly router = inject(Router);
  protected readonly detail = signal<SessionDetail | null>(null);
  protected readonly error = signal<string | null>(null);

  constructor() {
    effect((onCleanup) => {
      const id = this.sessionId();
      const sub = this.api.session(id).subscribe({
        next: (d) => {
          if (d.session.viewerRole !== 'TEACHER' && d.session.viewerRole !== 'STUDENT') {
            void this.router.navigate(['/sessions', id]);
            return;
          }
          this.detail.set(d);
        },
        error: (e) => this.error.set(errorCode(e)),
      });
      onCleanup(() => sub.unsubscribe());
    });
  }
}
```
Dans `app.routes.ts`, **avant** la route `sessions/:sessionId` :
```ts
  {
    path: 'sessions/:sessionId/lobby',
    canActivate: [authGuard, onboardedGuard],
    loadComponent: () => import('./features/live/lobby.page').then((m) => m.LobbyPage),
  },
```

- [ ] **Step 7: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS.

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `features/live/{media-check.ts,teacher-lobby.component.ts,prejoin.component.ts,lobby.page.ts,lobby.page.spec.ts}`. Modifié : `app.routes.ts`.

---

## Task 14: Frontend — salle (attente → direct), chat, main levée, réactions, participants, fin, mode immersif

**Files:**
- Modify: `elearn-frontend/src/app/core/layout/shell-layout.ts`, `src/app/app.ts`, `src/app/app.html`
- Create: `elearn-frontend/src/app/core/layout/shell-layout.spec.ts`
- Create: `elearn-frontend/src/app/features/live/{live-tile.component.ts,waiting.component.ts,chat-sheet.component.ts,people-panel.component.ts,room.page.ts,room.page.spec.ts}`
- Modify: `elearn-frontend/src/app/app.routes.ts`

**Interfaces:**
- Consumes: `LiveRoomService` (tâche 12), `LiveApi.session/token/end/muteAll/mute/remove`, `SheetService.confirm`, `ToastService`, `pluralKey`, `ShellLayout.desktop()`, `REACTIONS`.
- Produces:
  - `ShellRouteData.immersive` et `ShellLayout.immersive()` : ni barre latérale, ni barre haute, ni navigation du bas, `<main>` pleine largeur sans marge.
  - `<app-live-tile [participant] [source] [speaking]>` (testid `live-tile` + `data-identity`).
  - `<app-waiting [detail] (leave)>` (testid `live-waiting`).
  - `<app-chat-sheet (closed)>` (testids `chat-sheet`, `chat-close`, `chat-message`, `chat-input`, `chat-send`).
  - `<app-people-panel [sessionId]>` (testids `people-panel`, `people-row` + `data-identity`, `people-hand`, `people-mute`, `people-remove`, `people-mute-all`).
  - `RoomPage` sur `/sessions/:sessionId/live` (testids `live-connecting`, `live-room`, `live-timer`, `live-net`, `banner-weak`, `banner-reconnecting`, `banner-free`, `banner-share`, `share-stop`, `ctl-mic`, `ctl-cam`, `ctl-share`, `ctl-people`, `ctl-hand`, `ctl-react`, `ctl-chat`, `chat-unread`, `ctl-end`, `ctl-leave`, `live-error`). Après la fin : prof → `/sessions/:id/summary`, élève → `/sessions/:id/ended` ; retiré → `/sessions/:id` + toast.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/app/core/layout/shell-layout.spec.ts` :
```ts
import { Component } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { ShellLayout } from './shell-layout';

@Component({ template: '' })
class Blank {}

describe('ShellLayout', () => {
  it('reads the immersive flag of the active route', async () => {
    TestBed.configureTestingModule({
      providers: [provideRouter([{ path: 'live', component: Blank, data: { immersive: true } }, { path: '', component: Blank }])],
    });
    const router = TestBed.inject(Router);
    const layout = TestBed.inject(ShellLayout);
    await router.navigateByUrl('/live');
    expect(layout.immersive()).toBe(true);
    await router.navigateByUrl('/');
    expect(layout.immersive()).toBe(false);
  });
});
```
`src/app/features/live/room.page.spec.ts` :
```ts
import { Dialog } from '@angular/cdk/dialog';
import { ApplicationRef, signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of } from 'rxjs';
import { all, click, el, settle, setInput, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { ShellLayout } from '../../core/layout/shell-layout';
import { LiveApi } from './live.api';
import { ChatMessage, EndReason, LiveParticipant, LiveRoomService, Quality } from './live-room.service';
import { RoomPage } from './room.page';
import { card, detail } from './live-fixtures';

const person = (identity: string, over: Partial<LiveParticipant> = {}): LiveParticipant => ({
  identity, name: identity, isTeacher: false, isLocal: false, micOn: false, camOn: false, hand: false, quality: 'good', ...over,
});

function fakeRoom() {
  return {
    sessionId: signal<string | null>('s1'),
    role: signal<'TEACHER' | 'STUDENT' | null>('STUDENT'),
    connected: signal(true),
    waiting: signal(false),
    reconnecting: signal(false),
    participants: signal<LiveParticipant[]>([person('t1', { isTeacher: true }), person('me', { isLocal: true })]),
    students: signal<LiveParticipant[]>([person('me', { isLocal: true })]),
    local: signal<LiveParticipant | null>(person('me', { isLocal: true })),
    hands: signal<string[]>([]),
    activeSpeakers: signal<string[]>([]),
    messages: signal<ChatMessage[]>([]),
    connectionQuality: signal<Quality>('good'),
    weak: signal(false),
    screenShare: signal<string | null>(null),
    freeWarning: signal(false),
    endReason: signal<EndReason | null>(null),
    reaction: signal(null),
    saver: signal(true),
    prefs: signal({ mic: false, cam: false, saver: true }),
    trackVersion: signal(0),
    isConnectedTo: vi.fn(() => true),
    connect: vi.fn(async () => undefined),
    applyMedia: vi.fn(async () => undefined),
    toggleMic: vi.fn(async () => undefined),
    toggleCam: vi.fn(async () => undefined),
    toggleScreenShare: vi.fn(async () => undefined),
    setHand: vi.fn(async () => undefined),
    react: vi.fn(async () => undefined),
    sendChat: vi.fn(async () => undefined),
    setSaver: vi.fn(),
    attach: vi.fn(() => false),
    startAudio: vi.fn(async () => undefined),
    leave: vi.fn(async () => undefined),
  };
}

describe('RoomPage', () => {
  let room: ReturnType<typeof fakeRoom>;
  let api: Record<string, ReturnType<typeof vi.fn>>;
  let router: Router;
  const desktop = signal(true);

  async function render() {
    const fixture = TestBed.createComponent(RoomPage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    await settle(fixture);
    return fixture;
  }

  beforeEach(async () => {
    room = fakeRoom();
    desktop.set(true);
    api = {
      session: vi.fn().mockReturnValue(of(detail({ session: card({ viewerRole: 'STUDENT', status: 'LIVE' }), startedAt: '2026-10-06T17:00:00Z' }))),
      token: vi.fn().mockReturnValue(of({ url: 'ws://localhost:7880', token: 'jwt', role: 'STUDENT', waiting: true })),
      end: vi.fn().mockReturnValue(of(detail({ session: card({ status: 'ENDED' }) }))),
      muteAll: vi.fn().mockReturnValue(of(undefined)),
      mute: vi.fn().mockReturnValue(of(undefined)),
      remove: vi.fn().mockReturnValue(of(undefined)),
    };
    await TestBed.configureTestingModule({
      imports: [RoomPage, translocoTesting()],
      providers: [
        provideRouter([]),
        { provide: LiveRoomService, useValue: room },
        { provide: LiveApi, useValue: api },
        { provide: ShellLayout, useValue: { desktop } },
      ],
    }).compileComponents();
    router = TestBed.inject(Router);
    vi.spyOn(router, 'navigate').mockResolvedValue(true);
  });

  afterEach(() => TestBed.inject(Dialog).closeAll());

  it('connects with a fresh token and shows the waiting room', async () => {
    room.isConnectedTo.mockReturnValue(false);
    room.waiting.set(true);
    const fixture = await render();
    expect(api['token']).toHaveBeenCalledWith('s1');
    expect(room.connect).toHaveBeenCalledWith('s1', 't1', expect.objectContaining({ waiting: true }), { mic: false, cam: false, saver: true });
    expect(el(fixture, '[data-testid=live-waiting]').textContent).toContain('live.waiting.title');
  });

  it('lets a student raise the hand and react', async () => {
    const fixture = await render();
    expect(el(fixture, '[data-testid=live-room]')).toBeTruthy();
    click(fixture, '[data-testid=ctl-hand]');
    expect(room.setHand).toHaveBeenCalledWith(true);
    click(fixture, '[data-testid=ctl-react]');
    expect(room.react).toHaveBeenCalledWith('👍');
    expect(all(fixture, '[data-testid=ctl-end], [data-testid=ctl-share]')).toHaveLength(0);
  });

  it('sends a chat message from the sheet', async () => {
    room.messages.set([{ id: 1, identity: 't1', name: 'Sami', text: 'Exercice 3', mine: false }]);
    const fixture = await render();
    expect(el(fixture, '[data-testid=chat-unread]').textContent).toContain('1');
    click(fixture, '[data-testid=ctl-chat]');
    await settle(fixture);
    expect(el(fixture, '[data-testid=chat-message]').textContent).toContain('Exercice 3');
    setInput(fixture, '[data-testid=chat-input]', 'Bonjour');
    click(fixture, '[data-testid=chat-send]');
    expect(room.sendChat).toHaveBeenCalledWith('Bonjour');
  });

  it('shows the network and FREE banners', async () => {
    room.weak.set(true);
    room.freeWarning.set(true);
    room.reconnecting.set(true);
    const fixture = await render();
    expect(el(fixture, '[data-testid=banner-weak]').getAttribute('role')).toBe('status');
    expect(text(fixture)).toContain('live.room.freeWarn');
    expect(text(fixture)).toContain('live.room.reconnecting');
  });

  it('ends for everyone after confirmation and opens the summary', async () => {
    room.role.set('TEACHER');
    room.students.set([person('a'), person('b')]);
    api['session'].mockReturnValue(of(detail({ session: card({ status: 'LIVE' }), startedAt: '2026-10-06T17:00:00Z' })));
    const fixture = await render();
    click(fixture, '[data-testid=ctl-end]');
    await TestBed.inject(ApplicationRef).whenStable();
    expect(document.body.textContent).toContain('live.room.endTitle');
    (document.querySelector('[data-testid=confirm-accept]') as HTMLElement).click();
    await settle(fixture);
    expect(api['end']).toHaveBeenCalledWith('s1');
    expect(router.navigate).toHaveBeenCalledWith(['/sessions', 's1', 'summary']);
  });

  it('shows raised hands to the teacher and mutes everyone', async () => {
    room.role.set('TEACHER');
    room.participants.set([person('t1', { isTeacher: true, isLocal: true }), person('a', { hand: true })]);
    api['session'].mockReturnValue(of(detail({ session: card({ status: 'LIVE' }), startedAt: '2026-10-06T17:00:00Z' })));
    const fixture = await render();
    expect(all(fixture, '[data-testid=people-hand]')).toHaveLength(1);
    click(fixture, '[data-testid=people-mute-all]');
    expect(api['muteAll']).toHaveBeenCalledWith('s1');
  });

  it('sends the student to the end screen when the session ends', async () => {
    const fixture = await render();
    room.endReason.set('ended');
    await settle(fixture);
    expect(router.navigate).toHaveBeenCalledWith(['/sessions', 's1', 'ended']);
  });
});
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`immersive` absent, `./room.page` introuvable).

- [ ] **Step 3: Ajouter le mode immersif à la coquille**

Dans `shell-layout.ts` :
- `ShellRouteData` : ajouter `/** Écran plein (salle en direct) : ni barre latérale, ni barre haute, ni navigation du bas. */ immersive?: boolean;`
- `ShellState` : ajouter `immersive: boolean;`
- ajouter `readonly immersive = computed(() => this.state().immersive);`
- dans `read()`, renvoyer `{ url: this.router.url, publicPage: !!data.publicPage, bottomNav: data.bottomNav ?? null, immersive: !!data.immersive }`.

Dans `app.ts` :
- `showSidebar` : ajouter `&& !this.layout.immersive()` ;
- `showBottomNav` : ajouter `!this.layout.immersive() &&` en tête de l'expression.

Dans `app.html` :
- remplacer `@if (!showSidebar()) {` (barre haute) par `@if (!showSidebar() && !layout.immersive()) {` ;
- remplacer la balise `<main …>` par :
```html
    <main class="w-full flex-1" [class]="layout.immersive() ? '' : 'mx-auto max-w-[1080px] px-4 py-6 lg:px-8'" [class.pb-28]="showBottomNav()">
```

- [ ] **Step 4: Écrire la tuile, l'attente, le chat et la liste des participants**

`src/app/features/live/live-tile.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, effect, ElementRef, inject, input, signal, viewChild } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { LiveParticipant, LiveRoomService } from './live-room.service';

@Component({
  selector: 'app-live-tile',
  imports: [TranslocoPipe, AvatarComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'block' },
  template: `
    <figure
      class="relative flex items-center justify-center overflow-hidden rounded-2xl bg-[#26262B]"
      data-testid="live-tile"
      [attr.data-identity]="participant().identity"
      [class]="(source() === 'screen' ? 'aspect-video' : 'aspect-square lg:aspect-[16/10]') + (speaking() ? ' ring-2 ring-success' : '')"
    >
      <video #video autoplay playsinline class="absolute inset-0 size-full" [muted]="true"
             [class]="source() === 'screen' ? 'object-contain' : 'object-cover'" [class.hidden]="!hasVideo()"></video>
      @if (!hasVideo()) {
        <app-avatar [name]="participant().name" [size]="56" />
      }
      <figcaption class="absolute bottom-1.5 start-1.5 inline-flex max-w-[90%] items-center gap-1 rounded-full bg-black/55 px-2 py-0.5 text-caption text-white">
        @if (participant().hand) {
          <span role="img" [attr.aria-label]="'live.room.handRaised' | transloco">✋</span>
        }
        <app-icon [name]="participant().micOn ? 'mic' : 'mic-off'" [size]="14" />
        <span dir="auto" class="truncate">{{ participant().isLocal ? ('live.room.me' | transloco) : participant().name }}</span>
      </figcaption>
    </figure>
  `,
})
export class LiveTileComponent {
  readonly participant = input.required<LiveParticipant>();
  readonly source = input<'camera' | 'screen'>('camera');
  readonly speaking = input(false);

  private readonly room = inject(LiveRoomService);
  private readonly video = viewChild.required<ElementRef<HTMLVideoElement>>('video');
  protected readonly hasVideo = signal(false);

  constructor() {
    effect(() => {
      this.room.trackVersion();
      const p = this.participant();
      const wanted = this.source() === 'screen' || p.camOn;
      this.hasVideo.set(wanted && this.room.attach(p.identity, this.source(), this.video().nativeElement));
    });
  }
}
```
`src/app/features/live/waiting.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, input, output } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionDetail } from '../../core/api/api.types';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { timeOf } from './live-time';

@Component({
  selector: 'app-waiting',
  imports: [TranslocoPipe, AvatarComponent, ButtonComponent, IconComponent, TopBarComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex min-h-dvh max-w-[560px] flex-col items-center gap-5 bg-paper px-4 py-4 text-center text-ink" data-testid="live-waiting">
      <app-top-bar class="-mx-3 self-stretch" [headingLevel]="2" (back)="leave.emit()" />
      <span class="rounded-full p-2 shadow-[0_0_0_10px_rgba(25,119,158,.12)]"><app-avatar tone="teacher" [name]="detail().session.teacherName" [size]="96" /></span>
      <h1 class="font-display text-h1 font-bold">{{ 'live.waiting.title' | transloco }}</h1>
      <p dir="auto" class="text-ink-2">{{ 'live.waiting.text' | transloco: { name: detail().session.teacherName } }}</p>
      <p class="rounded-full bg-surface px-4 py-2 font-semibold shadow-line">{{ 'live.waiting.startsAt' | transloco: { time: start() } }}</p>
      <section class="w-full rounded-[18px] bg-surface p-4 text-start shadow-line">
        <h2 class="font-display font-bold">{{ 'live.waiting.meanwhile' | transloco }}</h2>
        <ul class="mt-2 flex flex-col gap-2">
          <li class="flex items-center gap-2"><app-icon name="notebook" [size]="18" />{{ 'live.waiting.tipNotebook' | transloco }}</li>
          <li class="flex items-center gap-2"><app-icon name="headphones" [size]="18" />{{ 'live.waiting.tipHeadphones' | transloco }}</li>
          <li class="flex items-center gap-2"><app-icon name="mic-off" [size]="18" />{{ 'live.waiting.tipMic' | transloco }}</li>
        </ul>
      </section>
      <button type="button" appBtn variant="secondary" (click)="leave.emit()">{{ 'live.waiting.leave' | transloco }}</button>
    </section>
  `,
})
export class WaitingComponent {
  readonly detail = input.required<SessionDetail>();
  readonly leave = output<void>();

  protected start(): string {
    return timeOf(this.detail().session.startsAt);
  }
}
```
`src/app/features/live/chat-sheet.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { FieldDirective } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { LiveRoomService, MAX_CHAT_TEXT } from './live-room.service';

/** Messages de la séance (éphémères : rien n'est stocké côté serveur). */
@Component({
  selector: 'app-chat-sheet',
  imports: [TranslocoPipe, FieldDirective, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { '(document:keydown.escape)': 'closed.emit()' },
  template: `
    <div class="fixed inset-0 z-[950] flex items-end justify-center bg-[rgba(32,32,36,.45)] lg:items-center" (click)="closed.emit()">
      <section
        role="dialog"
        aria-modal="true"
        aria-labelledby="chat-title"
        class="flex max-h-[80dvh] w-full flex-col gap-3 rounded-t-3xl bg-surface p-5 text-ink lg:max-w-[420px] lg:rounded-[20px]"
        data-testid="chat-sheet"
        (click)="$event.stopPropagation()"
      >
        <header class="flex items-center gap-2">
          <h2 id="chat-title" class="flex-1 font-display text-[20px] font-bold">{{ 'live.room.chatTitle' | transloco }}</h2>
          <button type="button" class="flex size-11 items-center justify-center rounded-full hover:bg-paper" data-testid="chat-close"
                  [attr.aria-label]="'live.room.close' | transloco" (click)="closed.emit()">
            <app-icon name="x" />
          </button>
        </header>
        <ol class="flex min-h-24 flex-1 flex-col gap-2 overflow-y-auto" aria-live="polite">
          @for (m of room.messages(); track m.id) {
            <li class="max-w-[85%] rounded-2xl px-3 py-2" data-testid="chat-message" [class]="m.mine ? 'self-end bg-primary-tint' : 'self-start bg-paper'">
              <p dir="auto" class="text-caption font-semibold text-ink-3">{{ m.mine ? ('live.room.me' | transloco) : m.name }}</p>
              <p dir="auto" class="whitespace-pre-line break-words">{{ m.text }}</p>
            </li>
          } @empty {
            <li class="text-small text-ink-3">{{ 'live.room.chatEmpty' | transloco }}</li>
          }
        </ol>
        <form class="flex gap-2" (submit)="$event.preventDefault(); send()">
          <input appField class="flex-1" dir="auto" data-testid="chat-input" [attr.maxlength]="max"
                 [attr.aria-label]="'live.room.chatPlaceholder' | transloco" [placeholder]="'live.room.chatPlaceholder' | transloco"
                 [value]="draft()" (input)="draft.set($any($event.target).value)" />
          <button type="submit" class="flex size-12 shrink-0 items-center justify-center rounded-full bg-ink text-white disabled:bg-line-soft disabled:text-ink-3"
                  data-testid="chat-send" [attr.aria-label]="'live.room.send' | transloco" [disabled]="!draft().trim()">
            <app-icon name="send" class="rtl:-scale-x-100" />
          </button>
        </form>
      </section>
    </div>
  `,
})
export class ChatSheetComponent {
  readonly closed = output<void>();
  protected readonly room = inject(LiveRoomService);
  protected readonly draft = signal('');
  protected readonly max = MAX_CHAT_TEXT;

  protected send(): void {
    const text = this.draft().trim();
    if (!text) return;
    void this.room.sendChat(text);
    this.draft.set('');
  }
}
```
`src/app/features/live/people-panel.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, inject, input } from '@angular/core';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { ToastService } from '../../shared/ui/toast.service';
import { LiveApi } from './live.api';
import { LiveParticipant, LiveRoomService } from './live-room.service';

/** Participants (prof) : mains levées, couper un micro, tout couper, retirer. */
@Component({
  selector: 'app-people-panel',
  imports: [TranslocoPipe, AvatarComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="flex flex-col gap-3 rounded-[18px] bg-[#232328] p-4 text-white" data-testid="people-panel">
      <header class="flex items-center gap-2">
        <h2 class="flex-1 font-display font-bold">{{ 'live.room.participants' | transloco: { count: room.participants().length } }}</h2>
        <button type="button" class="inline-flex min-h-11 items-center gap-1.5 rounded-full bg-white/10 px-3 text-small font-semibold hover:bg-white/15"
                data-testid="people-mute-all" (click)="muteAll()">
          <app-icon name="mic-off" [size]="16" /> {{ 'live.room.muteAll' | transloco }}
        </button>
      </header>
      <ul class="flex flex-col gap-1">
        @for (p of room.participants(); track p.identity) {
          <li class="flex min-h-12 items-center gap-2" data-testid="people-row" [attr.data-identity]="p.identity">
            <app-avatar [name]="p.name" [size]="32" />
            <span dir="auto" class="min-w-0 flex-1 truncate">{{ p.isLocal ? ('live.room.me' | transloco) : p.name }}</span>
            @if (p.hand) {
              <span role="img" data-testid="people-hand" [attr.aria-label]="'live.room.handRaised' | transloco">✋</span>
            }
            <app-icon [name]="p.micOn ? 'mic' : 'mic-off'" [size]="16" />
            @if (!p.isTeacher) {
              <button type="button" class="flex size-11 items-center justify-center rounded-full hover:bg-white/10" data-testid="people-mute"
                      [attr.aria-label]="'live.room.mute' | transloco: { name: p.name }" (click)="mute(p)">
                <app-icon name="mic-off" [size]="16" />
              </button>
              <button type="button" class="flex size-11 items-center justify-center rounded-full text-danger-soft hover:bg-white/10" data-testid="people-remove"
                      [attr.aria-label]="'live.room.remove' | transloco: { name: p.name }" (click)="remove(p)">
                <app-icon name="user-minus" [size]="16" />
              </button>
            }
          </li>
        }
      </ul>
    </section>
  `,
})
export class PeoplePanelComponent {
  readonly sessionId = input.required<string>();

  protected readonly room = inject(LiveRoomService);
  private readonly api = inject(LiveApi);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);

  protected muteAll(): void {
    this.api.muteAll(this.sessionId()).subscribe({
      next: () => this.toasts.success(this.transloco.translate('live.room.toastMuted')),
      error: (e) => this.fail(e),
    });
  }

  protected mute(p: LiveParticipant): void {
    this.api.mute(this.sessionId(), p.identity).subscribe({ error: (e) => this.fail(e) });
  }

  protected async remove(p: LiveParticipant): Promise<void> {
    const ok = await this.sheets.confirm({
      title: this.transloco.translate('live.room.removeTitle', { name: p.name }),
      message: this.transloco.translate('live.room.removeText'),
      confirmLabel: this.transloco.translate('live.room.removeConfirm'),
      icon: 'user-minus',
    });
    if (!ok) return;
    this.api.remove(this.sessionId(), p.identity).subscribe({
      next: () => this.toasts.success(this.transloco.translate('live.room.toastRemoved')),
      error: (e) => this.fail(e),
    });
  }

  private fail(e: unknown): void {
    this.toasts.error(this.transloco.translate('errors.' + errorCode(e)));
  }
}
```

- [ ] **Step 5: Écrire la page de la salle**

`src/app/features/live/room.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, effect, inject, input, signal, untracked } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { SessionDetail } from '../../core/api/api.types';
import { ShellLayout } from '../../core/layout/shell-layout';
import { pluralKey } from '../../shared/plural';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent, IconName } from '../../shared/ui/icon.component';
import { PopDirective } from '../../shared/ui/pop.directive';
import { SheetService } from '../../shared/ui/sheet.service';
import { StateScreenComponent } from '../../shared/ui/state-screen.component';
import { ToastService } from '../../shared/ui/toast.service';
import { ChatSheetComponent } from './chat-sheet.component';
import { LiveApi } from './live.api';
import { LiveRoomService, REACTIONS } from './live-room.service';
import { LiveTileComponent } from './live-tile.component';
import { PeoplePanelComponent } from './people-panel.component';
import { WaitingComponent } from './waiting.component';

const WAITING_POLL_MS = 5_000;

interface Control {
  testId: string;
  icon: IconName;
  label: string;
  pressed?: boolean;
  danger?: boolean;
  run: () => void;
}

@Component({
  selector: 'app-room-page',
  imports: [
    TranslocoPipe, ButtonComponent, ChatSheetComponent, IconComponent, LiveTileComponent, PeoplePanelComponent, PopDirective,
    StateScreenComponent, WaitingComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (error(); as code) {
      <div class="mx-auto max-w-[560px] p-4" data-testid="live-error">
        <app-state-screen tone="alert" icon="wifi-off" [title]="'live.room.error' | transloco" [text]="'errors.' + code | transloco">
          <button type="button" appBtn variant="secondary" (click)="retry()">{{ 'common.retry' | transloco }}</button>
        </app-state-screen>
      </div>
    } @else if (room.waiting() && detail(); as d) {
      <app-waiting [detail]="d" (leave)="leave()" />
    } @else if (!room.connected() || !detail()) {
      <p role="status" class="flex min-h-dvh items-center justify-center bg-[#17171B] text-white" data-testid="live-connecting">{{ 'live.room.connecting' | transloco }}</p>
    } @else {
      <div class="flex min-h-dvh flex-col bg-[#17171B] text-white" data-testid="live-room">
        <header class="flex items-center gap-3 px-4 py-3">
          <span class="inline-flex items-center gap-1.5 rounded-full bg-danger px-2.5 py-1 text-small font-bold" data-testid="live-timer">
            <span class="size-2 rounded-full bg-white" aria-hidden="true"></span><bdi dir="ltr">{{ elapsed() }}</bdi>
          </span>
          <h1 dir="auto" class="min-w-0 flex-1 truncate font-display font-bold">{{ detail()?.session?.title }}</h1>
          <span class="inline-flex items-center gap-1 text-small" data-testid="live-net" [attr.title]="'live.room.network' | transloco"
                [class]="room.weak() ? 'text-warning-line' : 'text-success-soft'">
            <app-icon [name]="room.weak() ? 'wifi-low' : 'wifi'" [size]="18" /> {{ (room.weak() ? 'live.room.netWeak' : 'live.room.netGood') | transloco }}
          </span>
        </header>

        @if (room.reconnecting()) {
          <p role="status" class="mx-3 mb-2 rounded-xl bg-warning-soft px-3 py-2 text-small font-semibold text-warning-ink" data-testid="banner-reconnecting">{{ 'live.room.reconnecting' | transloco }}</p>
        }
        @if (room.weak()) {
          <p role="status" class="mx-3 mb-2 rounded-xl bg-warning-soft px-3 py-2 text-small font-semibold text-warning-ink" data-testid="banner-weak">{{ 'live.room.weakMsg' | transloco }}</p>
        }
        @if (room.freeWarning()) {
          <p role="status" class="mx-3 mb-2 rounded-xl bg-danger-soft px-3 py-2 text-small font-semibold text-danger" data-testid="banner-free">{{ 'live.room.freeWarn' | transloco }}</p>
        }
        @if (sharer(); as s) {
          <p role="status" class="mx-3 mb-2 flex items-center gap-2 rounded-xl bg-success px-3 py-2 text-small font-semibold" data-testid="banner-share">
            <app-icon name="screen-share" [size]="16" />
            <span dir="auto" class="flex-1">{{ s.isLocal ? ('live.room.youShare' | transloco) : ('live.room.shares' | transloco: { name: s.name }) }}</span>
            @if (s.isLocal) {
              <button type="button" class="min-h-9 rounded-full bg-white/20 px-3" data-testid="share-stop" (click)="room.toggleScreenShare()">{{ 'live.room.stopShare' | transloco }}</button>
            }
          </p>
        }

        <main class="grid flex-1 gap-3 px-3 pb-3" [class]="sidePanel() ? 'lg:grid-cols-[minmax(0,1fr)_300px]' : ''">
          <div class="flex min-h-0 flex-col gap-3">
            @if (sharer(); as s) {
              <app-live-tile source="screen" [participant]="s" />
            }
            <div class="grid gap-2" [class]="layout.desktop() ? 'grid-cols-3' : 'grid-cols-2'">
              @for (p of ordered(); track p.identity) {
                <app-live-tile [participant]="p" [speaking]="room.activeSpeakers().includes(p.identity)" />
              }
            </div>
          </div>
          @if (sidePanel()) {
            <app-people-panel [sessionId]="sessionId()" />
          }
        </main>

        @if (room.reaction(); as r) {
          @if (showReaction()) {
            <span class="pointer-events-none fixed bottom-28 start-6 text-[40px]" aria-hidden="true" appPop="scale">{{ r.emoji }}</span>
          }
        }

        <nav class="sticky bottom-0 flex items-center justify-center gap-1.5 bg-[#111114] px-2 pt-2 pb-[calc(8px+env(safe-area-inset-bottom))]" [attr.aria-label]="'live.room.participants' | transloco: { count: room.participants().length }">
          @for (c of controls(); track c.testId) {
            <button type="button" class="flex min-w-14 flex-col items-center gap-1 rounded-2xl px-1.5 py-1 text-caption"
                    [attr.data-testid]="c.testId" [attr.aria-pressed]="c.pressed ?? null" (click)="c.run()">
              <span class="relative flex size-12 items-center justify-center rounded-full"
                    [class]="c.danger ? 'bg-danger' : c.pressed === false ? 'bg-white/10' : 'bg-white/20'">
                <app-icon [name]="c.icon" [size]="20" />
                @if (c.testId === 'ctl-chat' && unread() > 0) {
                  <span class="absolute -top-1 -end-1 flex min-w-5 items-center justify-center rounded-full bg-danger px-1 text-[11px] font-bold" data-testid="chat-unread"><bdi dir="ltr">{{ unread() }}</bdi></span>
                }
              </span>
              {{ c.label }}
            </button>
          }
        </nav>
      </div>
      @if (chatOpen()) {
        <app-chat-sheet (closed)="chatOpen.set(false)" />
      }
      @if (peopleOpen()) {
        <div class="fixed inset-0 z-[950] flex items-end bg-[rgba(32,32,36,.45)]" role="dialog" aria-modal="true" (click)="peopleOpen.set(false)">
          <div class="max-h-[80dvh] w-full overflow-y-auto" (click)="$event.stopPropagation()"><app-people-panel [sessionId]="sessionId()" /></div>
        </div>
      }
    }
  `,
})
export class RoomPage {
  readonly sessionId = input.required<string>();

  protected readonly room = inject(LiveRoomService);
  protected readonly layout = inject(ShellLayout);
  private readonly api = inject(LiveApi);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly router = inject(Router);

  protected readonly detail = signal<SessionDetail | null>(null);
  protected readonly error = signal<string | null>(null);
  protected readonly chatOpen = signal(false);
  protected readonly peopleOpen = signal(false);
  protected readonly showReaction = signal(false);
  private readonly seen = signal(0);
  private readonly now = signal(Date.now());
  private reactionIndex = 0;
  private livePolls = 0;

  protected readonly teacher = computed(() => this.room.role() === 'TEACHER');
  protected readonly sidePanel = computed(() => this.teacher() && this.layout.desktop());
  protected readonly sharer = computed(() => this.room.participants().find((p) => p.identity === this.room.screenShare()) ?? null);
  /** Prof d'abord, puis moi, puis les autres. */
  protected readonly ordered = computed(() =>
    [...this.room.participants()].sort((a, b) => Number(b.isTeacher) - Number(a.isTeacher) || Number(b.isLocal) - Number(a.isLocal)),
  );
  protected readonly unread = computed(() => Math.max(0, this.room.messages().filter((m) => !m.mine).length - this.seen()));
  protected readonly elapsed = computed(() => {
    const started = this.detail()?.startedAt;
    const seconds = started ? Math.max(0, Math.floor((this.now() - new Date(started).getTime()) / 1000)) : 0;
    return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
  });

  protected readonly controls = computed<Control[]>(() => {
    const t = (key: string) => this.transloco.translate(key);
    const me = this.room.local();
    const list: Control[] = [
      { testId: 'ctl-mic', icon: me?.micOn ? 'mic' : 'mic-off', label: t('live.room.mic'), pressed: !!me?.micOn, run: () => void this.room.toggleMic() },
      { testId: 'ctl-cam', icon: me?.camOn ? 'video' : 'video-off', label: t('live.room.cam'), pressed: !!me?.camOn, run: () => void this.room.toggleCam() },
    ];
    if (this.teacher()) {
      list.push({ testId: 'ctl-share', icon: 'screen-share', label: t('live.room.share'), pressed: this.room.screenShare() === me?.identity, run: () => void this.share() });
      if (!this.layout.desktop()) list.push({ testId: 'ctl-people', icon: 'users', label: t('live.room.people'), run: () => this.peopleOpen.set(true) });
    } else {
      list.push({ testId: 'ctl-hand', icon: 'hand', label: t('live.room.hand'), pressed: !!me?.hand, run: () => void this.toggleHand() });
      list.push({ testId: 'ctl-react', icon: 'smile-plus', label: t('live.room.react'), run: () => void this.react() });
    }
    list.push({ testId: 'ctl-chat', icon: 'message-circle', label: t('live.room.chat'), run: () => this.openChat() });
    list.push(this.teacher()
      ? { testId: 'ctl-end', icon: 'phone-off', label: t('live.room.end'), danger: true, run: () => void this.end() }
      : { testId: 'ctl-leave', icon: 'phone-off', label: t('live.room.leave'), danger: true, run: () => void this.leave() });
    return list;
  });

  constructor() {
    const destroyRef = inject(DestroyRef);
    const clock = setInterval(() => this.now.set(Date.now()), 1000);
    const poll = setInterval(() => this.pollWhileWaiting(), WAITING_POLL_MS);
    destroyRef.onDestroy(() => {
      clearInterval(clock);
      clearInterval(poll);
    });

    effect(() => {
      const id = this.sessionId();
      untracked(() => this.load(id));
    });

    effect(() => {
      const reason = this.room.endReason();
      if (!reason || this.room.sessionId() !== this.sessionId()) return;
      untracked(() => this.onEnd(reason));
    });

    effect((onCleanup) => {
      if (!this.room.reaction()) return;
      this.showReaction.set(true);
      const timer = setTimeout(() => this.showReaction.set(false), 1500);
      onCleanup(() => clearTimeout(timer));
    });
  }

  private load(id: string): void {
    this.api.session(id).subscribe({
      next: (d) => {
        this.detail.set(d);
        if (this.room.isConnectedTo(id)) {
          if (d.session.viewerRole === 'TEACHER') void this.room.applyMedia({ mic: true, cam: true });
          return;
        }
        this.join(d);
      },
      error: (e) => this.error.set(errorCode(e)),
    });
  }

  private join(d: SessionDetail): void {
    const prefs = d.session.viewerRole === 'TEACHER' ? { mic: true, cam: true, saver: false } : this.room.prefs();
    this.api.token(d.session.id).subscribe({
      next: (token) => {
        this.room.connect(d.session.id, d.teacherId, token, prefs).then(
          () => void this.room.startAudio(),
          () => this.error.set('NETWORK_ERROR'),
        );
      },
      error: (e) => this.error.set(errorCode(e)),
    });
  }

  /** Repli si l'admission LiveKit n'arrive pas : après 2 constats « LIVE », on se reconnecte avec un nouveau jeton. */
  private pollWhileWaiting(): void {
    if (!this.room.waiting()) {
      this.livePolls = 0;
      return;
    }
    this.api.session(this.sessionId()).subscribe({
      next: (d) => {
        this.detail.set(d);
        this.livePolls = d.session.status === 'LIVE' ? this.livePolls + 1 : 0;
        if (this.livePolls >= 2) {
          this.livePolls = 0;
          this.join(d);
        }
      },
      error: () => undefined,
    });
  }

  private onEnd(reason: string): void {
    const id = this.sessionId();
    if (reason === 'ended') {
      void this.router.navigate(['/sessions', id, this.teacher() ? 'summary' : 'ended']);
    } else if (reason === 'removed') {
      this.toasts.info(this.transloco.translate('live.room.removedMsg'));
      void this.router.navigate(['/sessions', id]);
    } else if (reason === 'error') {
      this.error.set('NETWORK_ERROR');
    }
  }

  protected retry(): void {
    this.error.set(null);
    this.load(this.sessionId());
  }

  protected openChat(): void {
    this.seen.set(this.room.messages().filter((m) => !m.mine).length);
    this.chatOpen.set(true);
  }

  private async share(): Promise<void> {
    const wasSharing = this.room.screenShare() === this.room.local()?.identity;
    await this.room.toggleScreenShare();
    if (!wasSharing) this.toasts.success(this.transloco.translate('live.room.toastShare'));
  }

  private async toggleHand(): Promise<void> {
    const up = !this.room.local()?.hand;
    await this.room.setHand(up);
    this.toasts.success(this.transloco.translate(up ? 'live.room.toastHand' : 'live.room.toastHandDown'));
  }

  private async react(): Promise<void> {
    const emoji = REACTIONS[this.reactionIndex % REACTIONS.length];
    this.reactionIndex++;
    await this.room.react(emoji);
  }

  private async end(): Promise<void> {
    const n = this.room.students().length;
    const ok = await this.sheets.confirm({
      title: this.transloco.translate('live.room.endTitle'),
      message: this.transloco.translate(pluralKey(this.transloco.getActiveLang(), 'live.room.endText', n), { count: n }),
      confirmLabel: this.transloco.translate('live.room.end'),
      cancelLabel: this.transloco.translate('live.room.cancel'),
      icon: 'phone-off',
    });
    if (!ok) return;
    const id = this.sessionId();
    this.api.end(id).subscribe({
      next: () => void this.router.navigate(['/sessions', id, 'summary']),
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }

  protected async leave(): Promise<void> {
    await this.room.leave();
    void this.router.navigate(['/agenda']);
  }

}
```

- [ ] **Step 6: Ajouter la route immersive**

Dans `app.routes.ts`, ajouter une constante sous `STUDENT_AREA` :
```ts
/** Salle en direct : plein écran. */
const IMMERSIVE: ShellRouteData = { immersive: true };
```
et, **avant** la route `sessions/:sessionId` :
```ts
  {
    path: 'sessions/:sessionId/live',
    canActivate: [authGuard, onboardedGuard],
    data: IMMERSIVE,
    loadComponent: () => import('./features/live/room.page').then((m) => m.RoomPage),
  },
```

- [ ] **Step 7: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS (dont `app.spec.ts` inchangé).

- [ ] **Step 8: Vérification manuelle rapide (pile lancée)**

Avec l'infra, le backend (`./mvnw spring-boot:run`) et le frontend (`npx ng serve`) lancés, ouvrir deux navigateurs (prof et élève) sur une séance qui commence dans moins de 10 min : l'élève voit l'attente, le prof démarre, l'élève passe en direct ; chat, main levée, réaction, « Tout couper », partage d'écran du prof et « Terminer » fonctionnent. Dans les DevTools de l'élève, profil réseau « Fast 4G » : la vidéo du prof et le son restent, les vidéos d'élèves ne sont pas reçues (économie de données).

- [ ] **Step 9: Point de contrôle (pas de commit)**

Fichiers créés : `core/layout/shell-layout.spec.ts`, `features/live/{live-tile.component.ts,waiting.component.ts,chat-sheet.component.ts,people-panel.component.ts,room.page.ts,room.page.spec.ts}`. Modifiés : `core/layout/shell-layout.ts`, `app.ts`, `app.html`, `app.routes.ts`.

---
# Livraison L3 — Présence, fichiers (MinIO), résumé, écran de fin

## Task 15: Backend — module `files` (port `FileStorage`, MinIO, URL présignées)

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V12__files.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/files/{FileStatus,FileStorage,ObjectStat,FileAccessRule,StoredFileInfo,FileService}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/files/internal/{StorageProperties,StoredFileEntity,StoredFileRepository,MinioFileStorage}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/files/web/{FilesController,CreateUploadRequest,UploadTicket,StoredFileView,DownloadLink}.java`
- Create: `elearn-backend/src/test/java/tn/elearn/files/{FakeFileStorage,TestFiles,FilesTest}.java`, `src/test/java/tn/elearn/files/internal/MinioFileStorageIT.java`
- Modify: `elearn-backend/src/test/java/tn/elearn/TestSupportConfig.java`

**Interfaces:**
- Consumes: `CurrentUserProvider`, `CurrentUser`, `ErrorCode.FILE_*`, `io.minio` 9.0.3, `org.testcontainers.containers.MinIOContainer`.
- Produces:
  - Module Modulith `files` (API publique = paquet racine `tn.elearn.files`).
  - `FileStatus {PENDING, READY}` ; `ObjectStat(long size, String contentType)` ; `StoredFileInfo(UUID id, String ownerId, String filename, String contentType, long sizeBytes, FileStatus status)`.
  - `FileStorage` : `String presignedPut(String key, Duration ttl)`, `String presignedGet(String key, String downloadName, Duration ttl)`, `Optional<ObjectStat> stat(String key)`, `void delete(String key)`.
  - `FileAccessRule` (port implémenté par les autres modules) : `boolean canRead(CurrentUser user, UUID fileId)`.
  - `FileService` : `MAX_BYTES = 20 Mo`, `UploadTicket createUpload(CurrentUser, CreateUploadRequest)`, `StoredFileView confirm(CurrentUser, UUID)`, `DownloadLink download(CurrentUser, UUID)`, `StoredFileInfo requireReadyOwnedBy(UUID fileId, String ownerId)` (404 / `FILE_NOT_READY`), `Optional<StoredFileInfo> find(UUID)`, `static String objectKey(UUID id)` = `"files/" + id`.
  - Endpoints : `POST /api/files/uploads` (`createUpload`, 201) → `UploadTicket(UUID fileId, String uploadUrl)` (PUT présigné 10 min) ; `POST /api/files/{fileId}/confirm` (`confirmUpload`) → `StoredFileView(UUID id, String filename, String contentType, long sizeBytes, FileStatus status)` ; `GET /api/files/{fileId}/download` (`downloadFile`) → `DownloadLink(String url)` (GET présigné 5 min, `Content-Disposition: attachment`).
  - Test : `FakeFileStorage` (bean `@Primary`) : `put(String key, long size, String contentType)`, `exists(String key)` ; `TestFiles.readyPdf(MockMvc, ObjectMapper, FakeFileStorage, String owner, String filename) : String fileId`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/files/FakeFileStorage.java` :
```java
package tn.elearn.files;

import java.time.Duration;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;

public class FakeFileStorage implements FileStorage {

    private final Map<String, ObjectStat> objects = new ConcurrentHashMap<>();

    /** Simule le PUT du navigateur sur l'URL présignée. */
    public void put(String key, long size, String contentType) {
        objects.put(key, new ObjectStat(size, contentType));
    }

    public boolean exists(String key) {
        return objects.containsKey(key);
    }

    @Override public String presignedPut(String key, Duration ttl) { return "http://fake-storage/" + key + "?put"; }
    @Override public String presignedGet(String key, String downloadName, Duration ttl) { return "http://fake-storage/" + key + "?get"; }
    @Override public Optional<ObjectStat> stat(String key) { return Optional.ofNullable(objects.get(key)); }
    @Override public void delete(String key) { objects.remove(key); }
}
```
Dans `TestSupportConfig.java` :
```java
    @Bean
    @Primary
    tn.elearn.files.FakeFileStorage fakeFileStorage() {
        return new tn.elearn.files.FakeFileStorage();
    }
```
`src/test/java/tn/elearn/files/TestFiles.java` :
```java
package tn.elearn.files;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.util.UUID;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import tn.elearn.TestJwt;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

public final class TestFiles {

    private TestFiles() {}

    /** Demande d'envoi, « PUT » simulé, confirmation : renvoie l'id d'un PDF READY. */
    public static String readyPdf(MockMvc mvc, ObjectMapper json, FakeFileStorage storage, String owner, String filename) throws Exception {
        String ticket = mvc.perform(post("/api/files/uploads").with(TestJwt.user(owner, "Owner")).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"filename\":\"" + filename + "\",\"contentType\":\"application/pdf\",\"size\":2048}"))
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String id = json.readTree(ticket).get("fileId").asText();
        storage.put(FileService.objectKey(UUID.fromString(id)), 2048, "application/pdf");
        mvc.perform(post("/api/files/" + id + "/confirm").with(TestJwt.user(owner, "Owner"))).andExpect(status().isOk());
        return id;
    }
}
```
`src/test/java/tn/elearn/files/FilesTest.java` :
```java
package tn.elearn.files;

import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.ResultActions;
import tn.elearn.IntegrationTest;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class FilesTest extends IntegrationTest {

    @Autowired FakeFileStorage storage;

    @Test
    void ownerUploadsConfirmsAndDownloads() throws Exception {
        String owner = TestUsers.teacher(mvc);
        String body = upload(owner, "{\"filename\":\"Chap 4.pdf\",\"contentType\":\"application/pdf\",\"size\":1234}")
                .andExpect(status().isCreated()).andReturn().getResponse().getContentAsString();
        String id = json.readTree(body).get("fileId").asText();
        assertThat(json.readTree(body).get("uploadUrl").asText()).contains("files/" + id);
        mvc.perform(post("/api/files/" + id + "/confirm").with(TestJwt.user(owner, "O")))
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("FILE_NOT_READY"));
        storage.put(FileService.objectKey(UUID.fromString(id)), 1234, "application/pdf");
        mvc.perform(post("/api/files/" + id + "/confirm").with(TestJwt.user(owner, "O")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("READY"))
                .andExpect(jsonPath("$.filename").value("Chap 4.pdf"))
                .andExpect(jsonPath("$.sizeBytes").value(1234));
        mvc.perform(get("/api/files/" + id + "/download").with(TestJwt.user(owner, "O")))
                .andExpect(status().isOk()).andExpect(jsonPath("$.url").value("http://fake-storage/files/" + id + "?get"));
    }

    @Test
    void rejectsNonPdfAndOversizedFiles() throws Exception {
        String owner = TestUsers.teacher(mvc);
        upload(owner, "{\"filename\":\"photo.png\",\"contentType\":\"image/png\",\"size\":10}")
                .andExpect(status().isUnsupportedMediaType()).andExpect(jsonPath("$.code").value("FILE_TYPE_NOT_ALLOWED"));
        upload(owner, "{\"filename\":\"big.pdf\",\"contentType\":\"application/pdf\",\"size\":20971521}")
                .andExpect(status().isPayloadTooLarge()).andExpect(jsonPath("$.code").value("FILE_TOO_LARGE"));
        // le navigateur a envoyé plus que déclaré : l'objet est supprimé à la confirmation
        String id = json.readTree(upload(owner, "{\"filename\":\"cheat.pdf\",\"contentType\":\"application/pdf\",\"size\":100}")
                .andReturn().getResponse().getContentAsString()).get("fileId").asText();
        String key = FileService.objectKey(UUID.fromString(id));
        storage.put(key, 25_000_000, "application/pdf");
        mvc.perform(post("/api/files/" + id + "/confirm").with(TestJwt.user(owner, "O")))
                .andExpect(status().isPayloadTooLarge());
        assertThat(storage.exists(key)).isFalse();
    }

    @Test
    void strangersCannotConfirmNorDownload() throws Exception {
        String owner = TestUsers.teacher(mvc);
        String id = TestFiles.readyPdf(mvc, json, storage, owner, "cours.pdf");
        String stranger = TestUsers.student(mvc);
        mvc.perform(post("/api/files/" + id + "/confirm").with(TestJwt.user(stranger, "S"))).andExpect(status().isNotFound());
        mvc.perform(get("/api/files/" + id + "/download").with(TestJwt.user(stranger, "S"))).andExpect(status().isNotFound());
    }

    private ResultActions upload(String owner, String body) throws Exception {
        return mvc.perform(post("/api/files/uploads").with(TestJwt.user(owner, "O")).contentType(MediaType.APPLICATION_JSON).content(body));
    }
}
```
`src/test/java/tn/elearn/files/internal/MinioFileStorageIT.java` :
```java
package tn.elearn.files.internal;

import io.minio.MakeBucketArgs;
import io.minio.MinioClient;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.testcontainers.containers.MinIOContainer;
import org.testcontainers.utility.DockerImageName;
import tn.elearn.files.ObjectStat;

import static org.assertj.core.api.Assertions.assertThat;

/** MinIO réel (Testcontainers) : URL présignées PUT/GET, stat, suppression. */
class MinioFileStorageIT {

    static final MinIOContainer MINIO = new MinIOContainer(DockerImageName.parse("minio/minio:latest"));
    static MinioFileStorage storage;

    @BeforeAll
    static void start() throws Exception {
        MINIO.start();
        MinioClient admin = MinioClient.builder().endpoint(MINIO.getS3URL()).region("us-east-1")
                .credentials(MINIO.getUserName(), MINIO.getPassword()).build();
        admin.makeBucket(MakeBucketArgs.builder().bucket("elearn").build());
        storage = new MinioFileStorage(new StorageProperties(MINIO.getS3URL(), "elearn", MINIO.getUserName(), MINIO.getPassword()));
    }

    @AfterAll
    static void stop() {
        MINIO.stop();
    }

    @Test
    void presignedPutThenStatThenGet() throws Exception {
        byte[] pdf = "%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF\n".getBytes(StandardCharsets.US_ASCII);
        HttpClient http = HttpClient.newHttpClient();
        String put = storage.presignedPut("files/t1", Duration.ofMinutes(10));
        HttpResponse<String> uploaded = http.send(HttpRequest.newBuilder(URI.create(put)).header("Content-Type", "application/pdf")
                .PUT(HttpRequest.BodyPublishers.ofByteArray(pdf)).build(), HttpResponse.BodyHandlers.ofString());
        assertThat(uploaded.statusCode()).isEqualTo(200);
        assertThat(storage.stat("files/t1")).contains(new ObjectStat(pdf.length, "application/pdf"));

        String get = storage.presignedGet("files/t1", "Chap 4 · الفصل.pdf", Duration.ofMinutes(5));
        HttpResponse<byte[]> downloaded = http.send(HttpRequest.newBuilder(URI.create(get)).GET().build(), HttpResponse.BodyHandlers.ofByteArray());
        assertThat(downloaded.statusCode()).isEqualTo(200);
        assertThat(downloaded.body()).isEqualTo(pdf);
        assertThat(downloaded.headers().firstValue("Content-Disposition")).hasValueSatisfying(v -> assertThat(v).startsWith("attachment"));

        storage.delete("files/t1");
        assertThat(storage.stat("files/t1")).isEmpty();
        assertThat(storage.stat("files/never-uploaded")).isEmpty();
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='FilesTest,MinioFileStorageIT'`
Expected: échec de compilation (`package tn.elearn.files does not exist`).

- [ ] **Step 3: Écrire la migration V12**

`src/main/resources/db/migration/V12__files.sql` :
```sql
create table stored_file (
    id           uuid         primary key,
    owner_id     varchar(64)  not null,
    object_key   varchar(200) not null unique,
    filename     varchar(200) not null,
    content_type varchar(100) not null,
    size_bytes   bigint       not null,
    status       varchar(16)  not null,
    created_at   timestamptz  not null default now()
);

create index idx_stored_file_owner on stored_file (owner_id);
```

- [ ] **Step 4: Écrire l'API publique du module**

`src/main/java/tn/elearn/files/FileStatus.java` :
```java
package tn.elearn.files;

public enum FileStatus { PENDING, READY }
```
`ObjectStat.java` :
```java
package tn.elearn.files;

public record ObjectStat(long size, String contentType) {}
```
`StoredFileInfo.java` :
```java
package tn.elearn.files;

import java.util.UUID;

public record StoredFileInfo(UUID id, String ownerId, String filename, String contentType, long sizeBytes, FileStatus status) {}
```
`FileStorage.java` :
```java
package tn.elearn.files;

import java.time.Duration;
import java.util.Optional;

/** Stockage d'objets (MinIO / S3). Le navigateur envoie et télécharge directement via des URL présignées. */
public interface FileStorage {

    String presignedPut(String key, Duration ttl);

    String presignedGet(String key, String downloadName, Duration ttl);

    Optional<ObjectStat> stat(String key);

    void delete(String key);
}
```
`FileAccessRule.java` :
```java
package tn.elearn.files;

import java.util.UUID;
import tn.elearn.identity.CurrentUser;

/** Port implémenté par les modules qui partagent des fichiers (ex. live : support d'une séance). */
public interface FileAccessRule {

    boolean canRead(CurrentUser user, UUID fileId);
}
```
`FileService.java` :
```java
package tn.elearn.files;

import java.time.Clock;
import java.time.Duration;
import java.util.Locale;
import java.util.Optional;
import java.util.UUID;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.files.internal.StoredFileEntity;
import tn.elearn.files.internal.StoredFileRepository;
import tn.elearn.files.web.CreateUploadRequest;
import tn.elearn.files.web.DownloadLink;
import tn.elearn.files.web.StoredFileView;
import tn.elearn.files.web.UploadTicket;
import tn.elearn.identity.CurrentUser;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional
public class FileService {

    public static final long MAX_BYTES = 20L * 1024 * 1024;
    static final Duration UPLOAD_TTL = Duration.ofMinutes(10);
    static final Duration DOWNLOAD_TTL = Duration.ofMinutes(5);
    static final String PDF = "application/pdf";

    private final StoredFileRepository files;
    private final FileStorage storage;
    private final ObjectProvider<FileAccessRule> rules;
    private final Clock clock;

    FileService(StoredFileRepository files, FileStorage storage, ObjectProvider<FileAccessRule> rules, Clock clock) {
        this.files = files;
        this.storage = storage;
        this.rules = rules;
        this.clock = clock;
    }

    public static String objectKey(UUID id) {
        return "files/" + id;
    }

    public UploadTicket createUpload(CurrentUser user, CreateUploadRequest request) {
        if (!PDF.equals(request.contentType()) || !request.filename().toLowerCase(Locale.ROOT).endsWith(".pdf")) {
            throw new BusinessException(ErrorCode.FILE_TYPE_NOT_ALLOWED);
        }
        if (request.size() > MAX_BYTES) throw new BusinessException(ErrorCode.FILE_TOO_LARGE);
        UUID id = UUID.randomUUID();
        StoredFileEntity file = files.save(new StoredFileEntity(id, user.id(), objectKey(id), sanitize(request.filename()), PDF,
                request.size(), clock.instant()));
        return new UploadTicket(file.getId(), storage.presignedPut(file.getObjectKey(), UPLOAD_TTL));
    }

    /** Vérifie l'objet réellement envoyé (taille, type) avant de le rendre utilisable. */
    public StoredFileView confirm(CurrentUser user, UUID fileId) {
        StoredFileEntity file = files.findById(fileId).filter(f -> f.getOwnerId().equals(user.id())).orElseThrow(FileService::notFound);
        if (file.getStatus() == FileStatus.READY) return view(file);
        ObjectStat stat = storage.stat(file.getObjectKey())
                .orElseThrow(() -> new BusinessException(ErrorCode.FILE_NOT_READY, "The file has not been uploaded yet"));
        if (stat.size() > MAX_BYTES) {
            storage.delete(file.getObjectKey());
            throw new BusinessException(ErrorCode.FILE_TOO_LARGE);
        }
        if (!PDF.equals(stat.contentType())) {
            storage.delete(file.getObjectKey());
            throw new BusinessException(ErrorCode.FILE_TYPE_NOT_ALLOWED);
        }
        file.markReady(stat.size());
        return view(file);
    }

    @Transactional(readOnly = true)
    public DownloadLink download(CurrentUser user, UUID fileId) {
        StoredFileEntity file = files.findById(fileId).orElseThrow(FileService::notFound);
        boolean allowed = file.getOwnerId().equals(user.id()) || rules.orderedStream().anyMatch(rule -> rule.canRead(user, fileId));
        if (!allowed) throw notFound();
        if (file.getStatus() != FileStatus.READY) throw new BusinessException(ErrorCode.FILE_NOT_READY);
        return new DownloadLink(storage.presignedGet(file.getObjectKey(), file.getFilename(), DOWNLOAD_TTL));
    }

    @Transactional(readOnly = true)
    public StoredFileInfo requireReadyOwnedBy(UUID fileId, String ownerId) {
        StoredFileEntity file = files.findById(fileId).filter(f -> f.getOwnerId().equals(ownerId)).orElseThrow(FileService::notFound);
        if (file.getStatus() != FileStatus.READY) throw new BusinessException(ErrorCode.FILE_NOT_READY);
        return info(file);
    }

    @Transactional(readOnly = true)
    public Optional<StoredFileInfo> find(UUID fileId) {
        return files.findById(fileId).map(FileService::info);
    }

    /** Nom affiché et proposé au téléchargement : sans séparateurs de chemin, 200 caractères au plus. */
    static String sanitize(String filename) {
        String cleaned = filename.replaceAll("[\\\\/\\r\\n\"]", "_").trim();
        return cleaned.length() > 200 ? cleaned.substring(cleaned.length() - 200) : cleaned;
    }

    private static StoredFileInfo info(StoredFileEntity f) {
        return new StoredFileInfo(f.getId(), f.getOwnerId(), f.getFilename(), f.getContentType(), f.getSizeBytes(), f.getStatus());
    }

    private static StoredFileView view(StoredFileEntity f) {
        return new StoredFileView(f.getId(), f.getFilename(), f.getContentType(), f.getSizeBytes(), f.getStatus());
    }

    private static BusinessException notFound() {
        return new BusinessException(ErrorCode.NOT_FOUND, "File not found");
    }
}
```

- [ ] **Step 5: Écrire l'implémentation interne**

`src/main/java/tn/elearn/files/internal/StorageProperties.java` :
```java
package tn.elearn.files.internal;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("elearn.storage")
public record StorageProperties(String endpoint, String bucket, String accessKey, String secretKey) {}
```
`StoredFileEntity.java` :
```java
package tn.elearn.files.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;
import tn.elearn.files.FileStatus;

@Entity
@Table(name = "stored_file")
public class StoredFileEntity {

    @Id
    private UUID id;

    @Column(name = "owner_id", nullable = false)
    private String ownerId;

    @Column(name = "object_key", nullable = false)
    private String objectKey;

    @Column(nullable = false)
    private String filename;

    @Column(name = "content_type", nullable = false)
    private String contentType;

    @Column(name = "size_bytes", nullable = false)
    private long sizeBytes;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private FileStatus status;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected StoredFileEntity() {}

    public StoredFileEntity(UUID id, String ownerId, String objectKey, String filename, String contentType, long sizeBytes, Instant now) {
        this.id = id;
        this.ownerId = ownerId;
        this.objectKey = objectKey;
        this.filename = filename;
        this.contentType = contentType;
        this.sizeBytes = sizeBytes;
        this.status = FileStatus.PENDING;
        this.createdAt = now;
    }

    public void markReady(long actualSize) {
        this.sizeBytes = actualSize;
        this.status = FileStatus.READY;
    }

    public UUID getId() { return id; }
    public String getOwnerId() { return ownerId; }
    public String getObjectKey() { return objectKey; }
    public String getFilename() { return filename; }
    public String getContentType() { return contentType; }
    public long getSizeBytes() { return sizeBytes; }
    public FileStatus getStatus() { return status; }
}
```
`StoredFileRepository.java` :
```java
package tn.elearn.files.internal;

import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface StoredFileRepository extends JpaRepository<StoredFileEntity, UUID> {}
```
`MinioFileStorage.java` :
```java
package tn.elearn.files.internal;

import io.minio.*;
import io.minio.errors.ErrorResponseException;
import io.minio.errors.MinioException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.TimeUnit;
import org.springframework.stereotype.Component;
import tn.elearn.files.FileStorage;
import tn.elearn.files.ObjectStat;

/** MinIO via le SDK Java. Région fixée : aucune requête réseau pour présigner. */
@Component
class MinioFileStorage implements FileStorage {

    private final MinioClient client;
    private final String bucket;

    MinioFileStorage(StorageProperties props) {
        this.client = MinioClient.builder().endpoint(props.endpoint()).region("us-east-1")
                .credentials(props.accessKey(), props.secretKey()).build();
        this.bucket = props.bucket();
    }

    @Override
    public String presignedPut(String key, Duration ttl) {
        return presign(Http.Method.PUT, key, ttl, Map.of());
    }

    @Override
    public String presignedGet(String key, String downloadName, Duration ttl) {
        String encoded = URLEncoder.encode(downloadName, StandardCharsets.UTF_8).replace("+", "%20");
        return presign(Http.Method.GET, key, ttl, Map.of("response-content-disposition", "attachment; filename*=UTF-8''" + encoded));
    }

    @Override
    public Optional<ObjectStat> stat(String key) {
        try {
            StatObjectResponse r = client.statObject(StatObjectArgs.builder().bucket(bucket).object(key).build());
            return Optional.of(new ObjectStat(r.size(), r.contentType()));
        } catch (ErrorResponseException e) {
            if ("NoSuchKey".equals(e.errorResponse().code())) return Optional.empty();
            throw new IllegalStateException("MinIO stat failed", e);
        } catch (MinioException e) {
            throw new IllegalStateException("MinIO stat failed", e);
        }
    }

    @Override
    public void delete(String key) {
        try {
            client.removeObject(RemoveObjectArgs.builder().bucket(bucket).object(key).build());
        } catch (MinioException e) {
            throw new IllegalStateException("MinIO delete failed", e);
        }
    }

    private String presign(Http.Method method, String key, Duration ttl, Map<String, String> query) {
        try {
            return client.getPresignedObjectUrl(GetPresignedObjectUrlArgs.builder().method(method).bucket(bucket).object(key)
                    .expiry((int) ttl.toSeconds(), TimeUnit.SECONDS).extraQueryParams(query).build());
        } catch (MinioException e) {
            throw new IllegalStateException("MinIO presign failed", e);
        }
    }
}
```

- [ ] **Step 6: Écrire le contrôleur et les DTO**

`src/main/java/tn/elearn/files/web/CreateUploadRequest.java` :
```java
package tn.elearn.files.web;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;

public record CreateUploadRequest(@NotBlank @Size(max = 200) String filename, @NotBlank @Size(max = 100) String contentType, @Positive long size) {}
```
`UploadTicket.java` :
```java
package tn.elearn.files.web;

import java.util.UUID;

public record UploadTicket(UUID fileId, String uploadUrl) {}
```
`StoredFileView.java` :
```java
package tn.elearn.files.web;

import java.util.UUID;
import tn.elearn.files.FileStatus;

public record StoredFileView(UUID id, String filename, String contentType, long sizeBytes, FileStatus status) {}
```
`DownloadLink.java` :
```java
package tn.elearn.files.web;

public record DownloadLink(String url) {}
```
`FilesController.java` :
```java
package tn.elearn.files.web;

import jakarta.validation.Valid;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;
import tn.elearn.files.FileService;
import tn.elearn.identity.CurrentUserProvider;

@RestController
@RequestMapping("/api/files")
class FilesController {

    private final CurrentUserProvider currentUser;
    private final FileService files;

    FilesController(CurrentUserProvider currentUser, FileService files) {
        this.currentUser = currentUser;
        this.files = files;
    }

    @PostMapping("/uploads")
    @ResponseStatus(HttpStatus.CREATED)
    UploadTicket createUpload(@Valid @RequestBody CreateUploadRequest request) {
        return files.createUpload(currentUser.get(), request);
    }

    @PostMapping("/{fileId}/confirm")
    StoredFileView confirmUpload(@PathVariable UUID fileId) {
        return files.confirm(currentUser.get(), fileId);
    }

    @GetMapping("/{fileId}/download")
    DownloadLink downloadFile(@PathVariable UUID fileId) {
        return files.download(currentUser.get(), fileId);
    }
}
```

- [ ] **Step 7: Lancer les tests**

Run: `./mvnw -q test -Dtest='FilesTest,MinioFileStorageIT,ModularityTests'`
Expected: PASS (le test MinIO démarre un conteneur `minio/minio:latest` déjà présent localement).

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `V12__files.sql`, `files/{FileStatus,FileStorage,ObjectStat,FileAccessRule,StoredFileInfo,FileService}.java`, `files/internal/{StorageProperties,StoredFileEntity,StoredFileRepository,MinioFileStorage}.java`, `files/web/{FilesController,CreateUploadRequest,UploadTicket,StoredFileView,DownloadLink}.java`, tests `FakeFileStorage`, `TestFiles`, `FilesTest`, `MinioFileStorageIT`. Modifié : `TestSupportConfig.java`.

---

## Task 16: Backend — présence (calcul, correction, validation), résumé, accès au support

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{AttendanceRules,AttendanceService,SummaryService,LiveFileAccess}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/{AttendanceController,SummaryController,AttendanceSheet,AttendanceEntryView,UpdateAttendanceRequest,AttendanceEntryUpdate,SummaryRequest}.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/{SessionLifecycle,LiveSessionEntity,LiveSessionRepository,AgendaService}.java`
- Test: `elearn-backend/src/test/java/tn/elearn/live/internal/AttendanceRulesTest.java`, `src/test/java/tn/elearn/live/{AttendanceTest,SummaryTest}.java`

**Interfaces:**
- Consumes: `GroupDirectory.activeMemberIds/find`, `ParentLinks.activeParentCount`, `UserDirectory.displayNames`, `FileService.requireReadyOwnedBy/find`, `FileAccessRule`, `SessionLifecycle`, `AttendanceSpanRepository.findBySessionId`, `AbsenceNoticeRepository.findBySessionId`, `TestWebhooks`, `TestFiles`, `FakeFileStorage`.
- Produces:
  - `AttendanceRules` : `PRESENCE_SECONDS = 600`, `LATE_AFTER = 10 min`, `record Span(Instant joinedAt, Instant leftAt)`, `record Result(Instant firstJoinAt, int totalSeconds, AttendanceStatus status)`, `online(List<Span>, Instant startsAt, Instant startedAt, Instant endedAt, boolean excused)`, `inPerson(boolean excused)`.
  - `AttendanceService` : `void computeFor(UUID sessionId)` (idempotent), `AttendanceSheet sheet(CurrentUser, UUID)`, `AttendanceSheet update(CurrentUser, UUID, UpdateAttendanceRequest)` ; `SessionLifecycle.end` appelle `computeFor` dans sa transaction.
  - `LiveSessionEntity.validateAttendance(now)` ne fixe la date qu'à la première validation.
  - `SummaryService.update(CurrentUser, UUID, SummaryRequest) : SessionDetail`.
  - `LiveFileAccess implements FileAccessRule` (séance qui référence le fichier et que l'utilisateur peut voir).
  - `AgendaService.detail` renseigne `material` (`MaterialView`).
  - `LiveSessionRepository.findByMaterialFileId(UUID) : List<LiveSessionEntity>`.
  - Endpoints : `GET /api/live/sessions/{sessionId}/attendance` (`getAttendance`), `PUT …/attendance` (`updateAttendance`), `PUT …/summary` (`updateSummary`).
  - DTO : `AttendanceSheet(UUID sessionId, String title, String groupName, SessionMode mode, Instant startsAt, @Nullable Instant startedAt, @Nullable Instant endedAt, @Nullable Instant validatedAt, boolean summarySent, List<AttendanceEntryView> entries)` ; `AttendanceEntryView(String studentId, String displayName, @Nullable Instant firstJoinAt, int totalSeconds, AttendanceStatus autoStatus, AttendanceStatus finalStatus, boolean excusedByParent, int parentCount)` ; `UpdateAttendanceRequest(@NotNull @Valid List<AttendanceEntryUpdate> entries, boolean validate, boolean notifyParents)` ; `AttendanceEntryUpdate(@NotBlank String studentId, @NotNull AttendanceStatus status)` ; `SummaryRequest(@Nullable @Size(max=1000) String homework, @Nullable UUID materialFileId)`.

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/live/internal/AttendanceRulesTest.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import org.junit.jupiter.api.Test;
import tn.elearn.live.AttendanceStatus;

import static org.assertj.core.api.Assertions.assertThat;

class AttendanceRulesTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");
    static final Instant ENDED = STARTS.plus(Duration.ofMinutes(60));

    static Instant at(int minutes) {
        return STARTS.plus(Duration.ofMinutes(minutes));
    }

    static AttendanceRules.Result online(boolean excused, AttendanceRules.Span... spans) {
        return AttendanceRules.online(List.of(spans), STARTS, STARTS, ENDED, excused);
    }

    @Test
    void presentWithTenMinutesAndOnTime() {
        AttendanceRules.Result r = online(false, new AttendanceRules.Span(at(-3), at(10)));
        assertThat(r.status()).isEqualTo(AttendanceStatus.PRESENT);
        assertThat(r.totalSeconds()).isEqualTo(600); // l'attente avant le début ne compte pas
        assertThat(r.firstJoinAt()).isEqualTo(at(-3));
    }

    @Test
    void cumulatesSpansAndClipsToTheEnd() {
        AttendanceRules.Result r = online(false, new AttendanceRules.Span(at(0), at(4)), new AttendanceRules.Span(at(55), null));
        assertThat(r.totalSeconds()).isEqualTo(540);
        assertThat(r.status()).isEqualTo(AttendanceStatus.ABSENT);
    }

    @Test
    void lateAfterTenMinutes() {
        assertThat(online(false, new AttendanceRules.Span(at(10), at(30))).status()).isEqualTo(AttendanceStatus.PRESENT);
        assertThat(online(false, new AttendanceRules.Span(at(11), at(30))).status()).isEqualTo(AttendanceStatus.LATE);
    }

    @Test
    void excusedOnlyWithoutAnyConnection() {
        assertThat(online(true).status()).isEqualTo(AttendanceStatus.EXCUSED);
        assertThat(online(true, new AttendanceRules.Span(at(0), at(30))).status()).isEqualTo(AttendanceStatus.PRESENT);
        assertThat(online(false).status()).isEqualTo(AttendanceStatus.ABSENT);
    }

    @Test
    void inPersonIsAbsentUnlessExcused() {
        assertThat(AttendanceRules.inPerson(false).status()).isEqualTo(AttendanceStatus.ABSENT);
        assertThat(AttendanceRules.inPerson(true).status()).isEqualTo(AttendanceStatus.EXCUSED);
    }
}
```
`src/test/java/tn/elearn/live/AttendanceTest.java` :
```java
package tn.elearn.live;

import com.fasterxml.jackson.databind.JsonNode;
import java.time.Duration;
import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.groups.TestGroups;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;
import tn.elearn.live.internal.LiveKitProperties;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class AttendanceTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired LiveKitProperties props;
    @Autowired ParentLinks parentLinks;

    TestLive.Fixture f;
    String a, b, c, d, parent, id, room;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        a = f.student();
        String code = TestGroups.shortCode(mvc, json, f.teacher(), f.groupId());
        b = TestUsers.student(mvc);
        c = TestUsers.student(mvc);
        d = TestUsers.student(mvc);
        for (String s : new String[] {b, c, d}) TestGroups.join(mvc, s, code, null).andExpect(status().isOk());
        parent = TestUsers.parent(mvc);
        parentLinks.link(parent, c, ConsentChannel.CODE);
        id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
        room = "s-" + id;
        mvc.perform(post("/api/live/sessions/" + id + "/absence-notice").with(TestJwt.user(parent, "P"))
                .contentType(MediaType.APPLICATION_JSON).content("{\"childId\":\"" + c + "\",\"reason\":null}")).andExpect(status().isOk());
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void computesAttendanceWhenTheSessionEnds() throws Exception {
        runOnlineSession();
        JsonNode sheet = sheet();
        Map<String, String> statuses = statuses(sheet);
        assertThat(statuses).containsEntry(a, "PRESENT").containsEntry(b, "LATE").containsEntry(c, "EXCUSED").containsEntry(d, "ABSENT");
        assertThat(sheet.get("validatedAt").isNull()).isTrue();
        mvc.perform(get("/api/live/sessions/" + id).with(TestJwt.user(a, "A"))).andExpect(jsonPath("$.session.attendance").value("PRESENT"));
        mvc.perform(get("/api/live/sessions/" + id).with(TestJwt.user(parent, "P"))).andExpect(jsonPath("$.children[0].attendance").value("EXCUSED"));
    }

    @Test
    void teacherCorrectsAndValidatesOnce() throws Exception {
        runOnlineSession();
        clock.set(STARTS.plus(Duration.ofMinutes(45)));
        update("[{\"studentId\":\"" + d + "\",\"status\":\"PRESENT\"}]", true).andExpect(status().isOk())
                .andExpect(jsonPath("$.validatedAt").value(STARTS.plus(Duration.ofMinutes(45)).toString()));
        clock.set(STARTS.plus(Duration.ofMinutes(50)));
        update("[{\"studentId\":\"" + a + "\",\"status\":\"LATE\"}]", true).andExpect(status().isOk())
                .andExpect(jsonPath("$.validatedAt").value(STARTS.plus(Duration.ofMinutes(45)).toString()));
        Map<String, String> statuses = statuses(sheet());
        assertThat(statuses).containsEntry(d, "PRESENT").containsEntry(a, "LATE");
        update("[{\"studentId\":\"" + TestUsers.student(mvc) + "\",\"status\":\"PRESENT\"}]", false)
                .andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("NOT_GROUP_MEMBER"));
    }

    @Test
    void attendanceComputedOnceOnDoubleEnd() throws Exception {
        runOnlineSession();
        update("[{\"studentId\":\"" + d + "\",\"status\":\"PRESENT\"}]", false).andExpect(status().isOk());
        TestWebhooks.send(mvc, props, "room_finished", "EV_fin", room, null, STARTS.plus(Duration.ofMinutes(41))).andExpect(status().isOk());
        JsonNode sheet = sheet();
        assertThat(sheet.get("entries")).hasSize(4);
        assertThat(statuses(sheet)).containsEntry(d, "PRESENT");
    }

    @Test
    void attendanceOpensOnlyAfterTheEndAndOnlyForTheTeacher() throws Exception {
        clock.set(STARTS);
        mvc.perform(get("/api/live/sessions/" + id + "/attendance").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_OPEN_YET"));
        mvc.perform(get("/api/live/sessions/" + id + "/attendance").with(TestJwt.user(a, "A"))).andExpect(status().isForbidden());
    }

    @Test
    void inPersonAttendanceIsManualAndClosesTheSession() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        String inPerson = TestLive.create(mvc, json, f.teacher(), TestLive.oneOffBody(f.groupId(), STARTS)
                .replace("\"ONLINE\",\"location\":null", "\"IN_PERSON\",\"location\":\"Sfax\"")).get(0).get("id").asText();
        mvc.perform(post("/api/live/sessions/" + inPerson + "/absence-notice").with(TestJwt.user(parent, "P"))
                .contentType(MediaType.APPLICATION_JSON).content("{\"childId\":\"" + c + "\",\"reason\":null}")).andExpect(status().isOk());
        mvc.perform(get("/api/live/sessions/" + inPerson + "/attendance").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isConflict());
        clock.set(STARTS.plus(Duration.ofMinutes(5)));
        JsonNode sheet = json.readTree(mvc.perform(get("/api/live/sessions/" + inPerson + "/attendance").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());
        assertThat(statuses(sheet)).containsEntry(a, "ABSENT").containsEntry(c, "EXCUSED");
        mvc.perform(put("/api/live/sessions/" + inPerson + "/attendance").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"entries\":[{\"studentId\":\"" + a + "\",\"status\":\"PRESENT\"}],\"validate\":true,\"notifyParents\":false}"))
                .andExpect(status().isOk());
        mvc.perform(get("/api/live/sessions/" + inPerson).with(TestJwt.user(a, "A")))
                .andExpect(jsonPath("$.session.status").value("ENDED"))
                .andExpect(jsonPath("$.session.attendance").value("PRESENT"));
    }

    /** a : 15 min dès le début ; b : arrive à +12 ; c : excusé, absent ; d : 4 min seulement. Fin à +40. */
    private void runOnlineSession() throws Exception {
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        webhook("participant_joined", "J-a", a, -2);
        webhook("participant_left", "L-a", a, 15);
        webhook("participant_joined", "J-b", b, 12);
        webhook("participant_left", "L-b", b, 30);
        webhook("participant_joined", "J-d", d, 1);
        webhook("participant_left", "L-d", d, 5);
        clock.set(STARTS.plus(Duration.ofMinutes(40)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
    }

    private void webhook(String event, String eventId, String identity, int minutes) throws Exception {
        TestWebhooks.send(mvc, props, event, eventId + "-" + id, room, identity, STARTS.plus(Duration.ofMinutes(minutes))).andExpect(status().isOk());
    }

    private JsonNode sheet() throws Exception {
        return json.readTree(mvc.perform(get("/api/live/sessions/" + id + "/attendance").with(TestJwt.user(f.teacher(), "T")))
                .andExpect(status().isOk()).andReturn().getResponse().getContentAsString());
    }

    private org.springframework.test.web.servlet.ResultActions update(String entries, boolean validate) throws Exception {
        return mvc.perform(put("/api/live/sessions/" + id + "/attendance").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"entries\":" + entries + ",\"validate\":" + validate + ",\"notifyParents\":false}"));
    }

    private static Map<String, String> statuses(JsonNode sheet) {
        Map<String, String> out = new HashMap<>();
        sheet.get("entries").forEach(e -> out.put(e.get("studentId").asText(), e.get("finalStatus").asText()));
        return out;
    }
}
```
`src/test/java/tn/elearn/live/SummaryTest.java` :
```java
package tn.elearn.live;

import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.ResultActions;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.files.FakeFileStorage;
import tn.elearn.files.TestFiles;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class SummaryTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired FakeFileStorage storage;
    @Autowired ParentLinks parentLinks;

    TestLive.Fixture f;
    String id;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void teacherSendsHomeworkAndPdfThatMembersCanDownload() throws Exception {
        endSession();
        String file = TestFiles.readyPdf(mvc, json, storage, f.teacher(), "Chap 4.pdf");
        clock.set(STARTS.plus(Duration.ofMinutes(50)));
        summary(f.teacher(), "{\"homework\":\"Exercices 4 à 7\",\"materialFileId\":\"" + file + "\"}")
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.homework").value("Exercices 4 à 7"))
                .andExpect(jsonPath("$.material.filename").value("Chap 4.pdf"))
                .andExpect(jsonPath("$.summarySentAt").value(STARTS.plus(Duration.ofMinutes(50)).toString()));
        clock.set(STARTS.plus(Duration.ofMinutes(55)));
        summary(f.teacher(), "{\"homework\":\"Exercices 4 à 8\",\"materialFileId\":\"" + file + "\"}")
                .andExpect(jsonPath("$.summarySentAt").value(STARTS.plus(Duration.ofMinutes(50)).toString()));

        mvc.perform(get("/api/live/sessions/" + id).with(TestJwt.user(f.student(), "S")))
                .andExpect(jsonPath("$.homework").value("Exercices 4 à 8"))
                .andExpect(jsonPath("$.material.fileId").value(file));
        mvc.perform(get("/api/files/" + file + "/download").with(TestJwt.user(f.student(), "S"))).andExpect(status().isOk());
        String parent = TestUsers.parent(mvc);
        parentLinks.link(parent, f.student(), ConsentChannel.CODE);
        mvc.perform(get("/api/files/" + file + "/download").with(TestJwt.user(parent, "P"))).andExpect(status().isOk());
        mvc.perform(get("/api/files/" + file + "/download").with(TestJwt.user(TestUsers.student(mvc), "X"))).andExpect(status().isNotFound());
    }

    @Test
    void materialMustBeReadyAndOwnedByTheTeacher() throws Exception {
        endSession();
        String pending = json.readTree(mvc.perform(post("/api/files/uploads").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"filename\":\"a.pdf\",\"contentType\":\"application/pdf\",\"size\":10}"))
                .andReturn().getResponse().getContentAsString()).get("fileId").asText();
        summary(f.teacher(), "{\"homework\":null,\"materialFileId\":\"" + pending + "\"}")
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("FILE_NOT_READY"));
        String foreign = TestFiles.readyPdf(mvc, json, storage, TestUsers.teacher(mvc), "b.pdf");
        summary(f.teacher(), "{\"homework\":null,\"materialFileId\":\"" + foreign + "\"}").andExpect(status().isNotFound());
    }

    @Test
    void summaryIsForTheTeacherAfterTheEnd() throws Exception {
        clock.set(STARTS);
        summary(f.teacher(), "{\"homework\":\"x\",\"materialFileId\":null}")
                .andExpect(status().isConflict()).andExpect(jsonPath("$.code").value("SESSION_NOT_OPEN_YET"));
        endSession();
        summary(f.student(), "{\"homework\":\"x\",\"materialFileId\":null}").andExpect(status().isForbidden());
        summary(f.teacher(), "{\"homework\":\"" + "x".repeat(1001) + "\",\"materialFileId\":null}").andExpect(status().isBadRequest());
    }

    private void endSession() throws Exception {
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        clock.set(STARTS.plus(Duration.ofMinutes(40)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
    }

    private ResultActions summary(String user, String body) throws Exception {
        return mvc.perform(put("/api/live/sessions/" + id + "/summary").with(TestJwt.user(user, "U"))
                .contentType(MediaType.APPLICATION_JSON).content(body));
    }
}
```

- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='AttendanceRulesTest,AttendanceTest,SummaryTest'`
Expected: échec de compilation (`AttendanceRules` introuvable).

- [ ] **Step 3: Écrire les règles de présence**

`AttendanceRules.java` :
```java
package tn.elearn.live.internal;

import java.time.Duration;
import java.time.Instant;
import java.util.Comparator;
import java.util.List;
import tn.elearn.live.AttendanceStatus;

/**
 * Présence automatique (spec §4) : temps cumulé entre le démarrage et la fin (l'attente ne compte pas) ;
 * à l'heure si ≥ 600 s et première connexion ≤ début prévu + 10 min ; en retard si ≥ 600 s ; sinon absent ;
 * excusé si le parent a prévenu et qu'il n'y a eu aucune connexion.
 */
final class AttendanceRules {

    static final long PRESENCE_SECONDS = 600;
    static final Duration LATE_AFTER = Duration.ofMinutes(10);

    record Span(Instant joinedAt, Instant leftAt) {}

    record Result(Instant firstJoinAt, int totalSeconds, AttendanceStatus status) {}

    private AttendanceRules() {}

    static Result online(List<Span> spans, Instant startsAt, Instant startedAt, Instant endedAt, boolean excused) {
        Instant first = spans.stream().map(Span::joinedAt).min(Comparator.naturalOrder()).orElse(null);
        long total = 0;
        for (Span span : spans) {
            Instant from = span.joinedAt().isAfter(startedAt) ? span.joinedAt() : startedAt;
            Instant to = span.leftAt() == null || span.leftAt().isAfter(endedAt) ? endedAt : span.leftAt();
            if (to.isAfter(from)) total += Duration.between(from, to).getSeconds();
        }
        AttendanceStatus status;
        if (first == null) status = excused ? AttendanceStatus.EXCUSED : AttendanceStatus.ABSENT;
        else if (total >= PRESENCE_SECONDS && !first.isAfter(startsAt.plus(LATE_AFTER))) status = AttendanceStatus.PRESENT;
        else if (total >= PRESENCE_SECONDS) status = AttendanceStatus.LATE;
        else status = AttendanceStatus.ABSENT;
        return new Result(first, (int) total, status);
    }

    static Result inPerson(boolean excused) {
        return new Result(null, 0, excused ? AttendanceStatus.EXCUSED : AttendanceStatus.ABSENT);
    }
}
```

- [ ] **Step 4: Écrire les DTO**

`src/main/java/tn/elearn/live/web/AttendanceEntryView.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import tn.elearn.live.AttendanceStatus;

public record AttendanceEntryView(
        String studentId,
        String displayName,
        @Schema(nullable = true) Instant firstJoinAt,
        int totalSeconds,
        AttendanceStatus autoStatus,
        AttendanceStatus finalStatus,
        boolean excusedByParent,
        int parentCount) {}
```
`AttendanceSheet.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import tn.elearn.live.SessionMode;

public record AttendanceSheet(
        UUID sessionId,
        String title,
        String groupName,
        SessionMode mode,
        Instant startsAt,
        @Schema(nullable = true) Instant startedAt,
        @Schema(nullable = true) Instant endedAt,
        @Schema(nullable = true) Instant validatedAt,
        boolean summarySent,
        List<AttendanceEntryView> entries) {}
```
`AttendanceEntryUpdate.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import tn.elearn.live.AttendanceStatus;

public record AttendanceEntryUpdate(@NotBlank String studentId, @NotNull AttendanceStatus status) {}
```
`UpdateAttendanceRequest.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import java.util.List;

public record UpdateAttendanceRequest(@NotNull @Valid List<AttendanceEntryUpdate> entries, boolean validate, boolean notifyParents) {}
```
`SummaryRequest.java` :
```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Size;
import java.util.UUID;

public record SummaryRequest(@Schema(nullable = true) @Size(max = 1000) String homework, @Schema(nullable = true) UUID materialFileId) {}
```

- [ ] **Step 5: Écrire le service de présence et brancher la fin**

Dans `LiveSessionEntity.java`, remplacer `validateAttendance` par :
```java
    /** Seule la première validation compte (les parents des absents ne sont prévenus qu'une fois). */
    public void validateAttendance(Instant now) {
        if (this.attendanceValidatedAt == null) this.attendanceValidatedAt = now;
    }
```
`AttendanceService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.*;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.UserDirectory;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.web.AttendanceEntryUpdate;
import tn.elearn.live.web.AttendanceEntryView;
import tn.elearn.live.web.AttendanceSheet;
import tn.elearn.live.web.UpdateAttendanceRequest;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional
public class AttendanceService {

    private final LiveSessionRepository sessions;
    private final AttendanceRepository attendance;
    private final AttendanceSpanRepository spans;
    private final AbsenceNoticeRepository notices;
    private final GroupDirectory groups;
    private final ParentLinks parentLinks;
    private final UserDirectory directory;
    private final SessionAccess access;
    private final Clock clock;

    AttendanceService(LiveSessionRepository sessions, AttendanceRepository attendance, AttendanceSpanRepository spans,
                      AbsenceNoticeRepository notices, GroupDirectory groups, ParentLinks parentLinks, UserDirectory directory,
                      SessionAccess access, Clock clock) {
        this.sessions = sessions;
        this.attendance = attendance;
        this.spans = spans;
        this.notices = notices;
        this.groups = groups;
        this.parentLinks = parentLinks;
        this.directory = directory;
        this.access = access;
        this.clock = clock;
    }

    /** Une ligne par membre actif ; sans effet si la présence a déjà été calculée. */
    public void computeFor(UUID sessionId) {
        if (attendance.existsBySessionId(sessionId)) return;
        LiveSessionEntity s = sessions.findById(sessionId).orElseThrow();
        Set<String> excused = notices.findBySessionId(sessionId).stream().map(AbsenceNoticeEntity::getStudentId).collect(Collectors.toSet());
        Map<String, List<AttendanceRules.Span>> byStudent = spans.findBySessionId(sessionId).stream()
                .collect(Collectors.groupingBy(AttendanceSpanEntity::getStudentId,
                        Collectors.mapping(sp -> new AttendanceRules.Span(sp.getJoinedAt(), sp.getLeftAt()), Collectors.toList())));
        Instant startedAt = s.getStartedAt() != null ? s.getStartedAt() : s.getStartsAt();
        Instant endedAt = s.getEndedAt() != null ? s.getEndedAt() : clock.instant();
        for (String studentId : groups.activeMemberIds(s.getGroupId())) {
            boolean isExcused = excused.contains(studentId);
            AttendanceRules.Result r = s.getMode() == SessionMode.IN_PERSON
                    ? AttendanceRules.inPerson(isExcused)
                    : AttendanceRules.online(byStudent.getOrDefault(studentId, List.of()), s.getStartsAt(), startedAt, endedAt, isExcused);
            attendance.save(new AttendanceEntity(sessionId, studentId, r.firstJoinAt(), r.totalSeconds(), r.status()));
        }
        attendance.flush();
    }

    public AttendanceSheet sheet(CurrentUser user, UUID sessionId) {
        LiveSessionEntity s = access.requireTeacher(user, sessionId);
        ensureOpen(s, clock.instant());
        computeFor(sessionId);
        return toSheet(s);
    }

    public AttendanceSheet update(CurrentUser user, UUID sessionId, UpdateAttendanceRequest request) {
        LiveSessionEntity s = access.requireTeacher(user, sessionId);
        Instant now = clock.instant();
        ensureOpen(s, now);
        computeFor(sessionId);
        Map<String, AttendanceEntity> rows = attendance.findBySessionId(sessionId).stream()
                .collect(Collectors.toMap(AttendanceEntity::getStudentId, a -> a));
        for (AttendanceEntryUpdate entry : request.entries()) {
            AttendanceEntity row = rows.get(entry.studentId());
            if (row == null) throw new BusinessException(ErrorCode.NOT_GROUP_MEMBER);
            row.correct(entry.status(), user.id());
        }
        if (request.validate()) {
            s.validateAttendance(now);
            if (s.getMode() == SessionMode.IN_PERSON && s.getStatus() == SessionStatus.SCHEDULED) s.closeInPerson(now);
        }
        return toSheet(s);
    }

    /** En ligne : après la fin. En présentiel : dès l'heure de début. */
    static void ensureOpen(LiveSessionEntity s, Instant now) {
        if (s.getStatus() == SessionStatus.CANCELLED) throw new BusinessException(ErrorCode.SESSION_CANCELLED);
        boolean open = s.getMode() == SessionMode.ONLINE ? s.getStatus() == SessionStatus.ENDED : !now.isBefore(s.getStartsAt());
        if (!open) throw new BusinessException(ErrorCode.SESSION_NOT_OPEN_YET, "Attendance is not open yet");
    }

    private AttendanceSheet toSheet(LiveSessionEntity s) {
        List<AttendanceEntity> rows = attendance.findBySessionId(s.getId());
        Set<String> excused = notices.findBySessionId(s.getId()).stream().map(AbsenceNoticeEntity::getStudentId).collect(Collectors.toSet());
        Map<String, String> names = directory.displayNames(rows.stream().map(AttendanceEntity::getStudentId).toList());
        List<AttendanceEntryView> entries = rows.stream()
                .sorted(Comparator.comparing(a -> names.getOrDefault(a.getStudentId(), "")))
                .map(a -> new AttendanceEntryView(a.getStudentId(), names.getOrDefault(a.getStudentId(), ""), a.getFirstJoinAt(),
                        a.getTotalSeconds(), a.getAutoStatus(), a.getFinalStatus(), excused.contains(a.getStudentId()),
                        (int) parentLinks.activeParentCount(a.getStudentId())))
                .toList();
        String groupName = groups.find(s.getGroupId()).map(g -> g.name()).orElse("");
        return new AttendanceSheet(s.getId(), s.getTitle(), groupName, s.getMode(), s.getStartsAt(), s.getStartedAt(), s.getEndedAt(),
                s.getAttendanceValidatedAt(), s.getSummarySentAt() != null, entries);
    }
}
```
Dans `SessionLifecycle.java` : ajouter le champ et le paramètre de constructeur `AttendanceService attendance`, et dans la transaction de `end`, après `spans.closeOpenSpans(sessionId, now);`, ajouter :
```java
            attendance.computeFor(sessionId);
```

- [ ] **Step 6: Écrire le résumé, l'accès au support et le support dans le détail**

Dans `LiveSessionRepository.java` :
```java
    List<LiveSessionEntity> findByMaterialFileId(UUID materialFileId);
```
`SummaryService.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.UUID;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.files.FileService;
import tn.elearn.identity.CurrentUser;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;
import tn.elearn.live.web.SessionDetail;
import tn.elearn.live.web.SummaryRequest;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional
public class SummaryService {

    private final SessionAccess access;
    private final FileService files;
    private final AgendaService agenda;
    private final Clock clock;

    SummaryService(SessionAccess access, FileService files, AgendaService agenda, Clock clock) {
        this.access = access;
        this.files = files;
        this.agenda = agenda;
        this.clock = clock;
    }

    /** Enregistre devoir et support ; la première fois, marque le résumé comme envoyé (rejouable). */
    public SessionDetail update(CurrentUser user, UUID sessionId, SummaryRequest request) {
        LiveSessionEntity s = access.requireTeacher(user, sessionId);
        Instant now = clock.instant();
        if (s.getStatus() == SessionStatus.CANCELLED) throw new BusinessException(ErrorCode.SESSION_CANCELLED);
        boolean open = s.getStatus() == SessionStatus.ENDED
                || (s.getMode() == SessionMode.IN_PERSON && s.getStatus() == SessionStatus.SCHEDULED && !now.isBefore(s.getStartsAt()));
        if (!open) throw new BusinessException(ErrorCode.SESSION_NOT_OPEN_YET, "The session is not over yet");
        if (request.materialFileId() != null) files.requireReadyOwnedBy(request.materialFileId(), user.id());
        String homework = request.homework() == null || request.homework().isBlank() ? null : request.homework().trim();
        s.setSummary(homework, request.materialFileId());
        if (s.getSummarySentAt() == null) s.markSummarySent(now);
        return agenda.detail(user, sessionId);
    }
}
```
`LiveFileAccess.java` :
```java
package tn.elearn.live.internal;

import java.util.UUID;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.files.FileAccessRule;
import tn.elearn.identity.CurrentUser;

/** Un support de séance se télécharge par toute personne qui voit la séance (prof, membre, parent lié, admin). */
@Component
@Transactional(readOnly = true)
class LiveFileAccess implements FileAccessRule {

    private final LiveSessionRepository sessions;
    private final SessionAccess access;

    LiveFileAccess(LiveSessionRepository sessions, SessionAccess access) {
        this.sessions = sessions;
        this.access = access;
    }

    @Override
    public boolean canRead(CurrentUser user, UUID fileId) {
        return sessions.findByMaterialFileId(fileId).stream().anyMatch(s -> access.roleOf(user, s).isPresent());
    }
}
```
Dans `AgendaService.java` : ajouter le champ et le paramètre de constructeur `FileService files` (import `tn.elearn.files.FileService`, `tn.elearn.live.web.MaterialView`), puis remplacer, dans `detail`, le commentaire et l'argument `null` du support par :
```java
        MaterialView material = s.getMaterialFileId() == null ? null
                : files.find(s.getMaterialFileId()).map(f -> new MaterialView(f.id(), f.filename(), f.sizeBytes())).orElse(null);
        return new SessionDetail(card, s.getTeacherId(), s.isRemindersEnabled(), s.getStartedAt(), s.getEndedAt(), s.getHomework(),
                material, s.getSummarySentAt(), s.getAttendanceValidatedAt(), next, seriesView, children);
```

- [ ] **Step 7: Écrire les contrôleurs**

`src/main/java/tn/elearn/live/web/AttendanceController.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.Valid;
import java.util.UUID;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.AttendanceService;

@RestController
@RequestMapping("/api/live/sessions/{sessionId}/attendance")
class AttendanceController {

    private final CurrentUserProvider currentUser;
    private final AttendanceService attendance;

    AttendanceController(CurrentUserProvider currentUser, AttendanceService attendance) {
        this.currentUser = currentUser;
        this.attendance = attendance;
    }

    @GetMapping
    AttendanceSheet getAttendance(@PathVariable UUID sessionId) {
        return attendance.sheet(currentUser.get(), sessionId);
    }

    @PutMapping
    AttendanceSheet updateAttendance(@PathVariable UUID sessionId, @Valid @RequestBody UpdateAttendanceRequest request) {
        return attendance.update(currentUser.get(), sessionId, request);
    }
}
```
`SummaryController.java` :
```java
package tn.elearn.live.web;

import jakarta.validation.Valid;
import java.util.UUID;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.SummaryService;

@RestController
class SummaryController {

    private final CurrentUserProvider currentUser;
    private final SummaryService summaries;

    SummaryController(CurrentUserProvider currentUser, SummaryService summaries) {
        this.currentUser = currentUser;
        this.summaries = summaries;
    }

    @PutMapping("/api/live/sessions/{sessionId}/summary")
    SessionDetail updateSummary(@PathVariable UUID sessionId, @Valid @RequestBody SummaryRequest request) {
        return summaries.update(currentUser.get(), sessionId, request);
    }
}
```

- [ ] **Step 8: Lancer les tests**

Run: `./mvnw -q test -Dtest='AttendanceRulesTest,AttendanceTest,SummaryTest,RoomControlTest,WebhookTest,SchedulerTest,AgendaTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 9: Exporter le contrat**

Run: `./mvnw -q test -Dtest=OpenApiExportTest`
Expected: PASS ; le contrat contient `/api/live/sessions/{sessionId}/attendance`, `/summary`, `/api/files/**`, `AttendanceSheet`, `UploadTicket`.

- [ ] **Step 10: Point de contrôle (pas de commit)**

Fichiers créés : `live/internal/{AttendanceRules,AttendanceService,SummaryService,LiveFileAccess}.java`, `live/web/{AttendanceController,SummaryController,AttendanceSheet,AttendanceEntryView,UpdateAttendanceRequest,AttendanceEntryUpdate,SummaryRequest}.java`, tests `AttendanceRulesTest`, `AttendanceTest`, `SummaryTest`. Modifiés : `SessionLifecycle.java`, `LiveSessionEntity.java`, `LiveSessionRepository.java`, `AgendaService.java`, `openapi/openapi.json`.

---
## Task 17: Frontend — présence, résumé avec dépôt de PDF, écran de fin élève, support dans le détail

**Files:**
- Modify: `elearn-frontend/api/openapi.json`, `src/app/core/api/schema.d.ts` (régénérés), `src/app/core/api/api.types.ts`
- Modify: `elearn-frontend/src/app/features/live/live.api.ts`, `live.api.spec.ts`, `live-time.ts`, `live-time.spec.ts`
- Create: `elearn-frontend/src/app/features/live/files.api.ts`, `files.api.spec.ts`
- Create: `elearn-frontend/src/app/features/live/{attendance.page.ts,attendance.page.spec.ts,summary.page.ts,summary.page.spec.ts,ended.page.ts,ended.page.spec.ts}`
- Modify: `elearn-frontend/src/app/features/live/session-detail.page.ts`, `session-detail.page.spec.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`

**Interfaces:**
- Consumes: endpoints des tâches 15-16, `pluralKey`, `formatSize`, `timeOf`, `longDay`, composants `shared/ui`.
- Produces:
  - Types : `AttendanceSheet`, `AttendanceEntryView`, `UpdateAttendanceRequest`, `SummaryRequest`, `CreateUploadRequest`, `UploadTicket`, `StoredFileView`, `DownloadLink`.
  - `LiveApi.attendance(id)`, `saveAttendance(id, body)`, `saveSummary(id, body)`.
  - `FilesApi` : `createUpload(body)`, `confirm(id)`, `download(id)`, `uploadPdf(file: File): Observable<UploadProgress>` avec `UploadProgress { progress: number; file?: StoredFileView }` ; `MAX_PDF_BYTES = 20 * 1024 * 1024`, `checkPdf(file: File): string | null` (code d'erreur ou null).
  - `live-time.ts` : `durationParts(startedAt, endedAt): { h: number; m: number } | null`.
  - `AttendancePage` (`/sessions/:sessionId/attendance`, testids `att-row` + `data-student-id`, `att-status-PRESENT|LATE|ABSENT`, `att-count-<STATUS>`, `att-notify`, `att-notify-detail`, `att-save`, `att-error`).
  - `SummaryPage` (`/sessions/:sessionId/summary`, testids `summary-duration`, `summary-present`, `summary-check-attendance`, `summary-material`, `summary-file`, `summary-progress`, `summary-homework`, `summary-next`, `summary-error`, `summary-send`).
  - `EndedPage` (`/sessions/:sessionId/ended`, testids `ended-status`, `ended-no-summary`, `ended-material`, `ended-download`, `ended-homework`, `ended-next`, `ended-back`).
  - Détail : bloc `detail-material` + `detail-download`.

- [ ] **Step 1: Régénérer le contrat**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types
```
Puis ajouter à `api.types.ts` :
```ts
export type AttendanceSheet = Schemas['AttendanceSheet'];
export type AttendanceEntryView = Schemas['AttendanceEntryView'];
export type UpdateAttendanceRequest = Schemas['UpdateAttendanceRequest'];
export type SummaryRequest = Schemas['SummaryRequest'];
export type CreateUploadRequest = Schemas['CreateUploadRequest'];
export type UploadTicket = Schemas['UploadTicket'];
export type StoredFileView = Schemas['StoredFileView'];
export type DownloadLink = Schemas['DownloadLink'];
```

- [ ] **Step 2: Écrire les tests qui échouent**

Ajouter à `live-time.spec.ts` :
```ts
  it('splits a duration in hours and minutes', () => {
    expect(durationParts('2026-10-06T17:00:00Z', '2026-10-06T18:28:00Z')).toEqual({ h: 1, m: 28 });
    expect(durationParts('2026-10-06T17:00:00Z', '2026-10-06T17:40:30Z')).toEqual({ h: 0, m: 40 });
    expect(durationParts(null, '2026-10-06T17:40:00Z')).toBeNull();
  });
```
(en ajoutant `durationParts` à l'import.)

Ajouter à `live.api.spec.ts` :
```ts
  it('reads and saves attendance and summary', () => {
    api.attendance('s1').subscribe();
    http.expectOne(`${base}/sessions/s1/attendance`).flush({});
    api.saveAttendance('s1', { entries: [{ studentId: 'a', status: 'LATE' }], validate: true, notifyParents: true }).subscribe();
    expect(http.expectOne(`${base}/sessions/s1/attendance`).request.method).toBe('PUT');
    api.saveSummary('s1', { homework: 'Ex 4', materialFileId: null }).subscribe();
    expect(http.expectOne(`${base}/sessions/s1/summary`).request.method).toBe('PUT');
  });
```
`src/app/features/live/files.api.spec.ts` :
```ts
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { checkPdf, FilesApi, UploadProgress } from './files.api';

describe('FilesApi', () => {
  let http: HttpTestingController;
  let api: FilesApi;

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    http = TestBed.inject(HttpTestingController);
    api = TestBed.inject(FilesApi);
  });

  afterEach(() => http.verify());

  it('asks for an upload URL, PUTs the file to storage then confirms', () => {
    const file = new File(['%PDF-1.4'], 'Chap 4.pdf', { type: 'application/pdf' });
    const seen: UploadProgress[] = [];
    api.uploadPdf(file).subscribe((p) => seen.push(p));
    const ticket = http.expectOne('http://localhost:8080/api/files/uploads');
    expect(ticket.request.body).toEqual({ filename: 'Chap 4.pdf', contentType: 'application/pdf', size: 8 });
    ticket.flush({ fileId: 'f1', uploadUrl: 'http://localhost:9000/elearn/files/f1?X-Amz-Signature=x' });
    const put = http.expectOne('http://localhost:9000/elearn/files/f1?X-Amz-Signature=x');
    expect(put.request.method).toBe('PUT');
    expect(put.request.headers.get('Content-Type')).toBe('application/pdf');
    expect(put.request.headers.has('Authorization')).toBe(false);
    put.flush(null);
    http.expectOne('http://localhost:8080/api/files/f1/confirm').flush({ id: 'f1', filename: 'Chap 4.pdf', contentType: 'application/pdf', sizeBytes: 8, status: 'READY' });
    expect(seen.at(-1)).toEqual({ progress: 100, file: expect.objectContaining({ id: 'f1' }) });
  });

  it('checks type and size before uploading', () => {
    expect(checkPdf(new File(['x'], 'photo.png', { type: 'image/png' }))).toBe('FILE_TYPE_NOT_ALLOWED');
    const big = new File(['x'], 'big.pdf', { type: 'application/pdf' });
    Object.defineProperty(big, 'size', { value: 20 * 1024 * 1024 + 1 });
    expect(checkPdf(big)).toBe('FILE_TOO_LARGE');
    expect(checkPdf(new File(['x'], 'ok.pdf', { type: 'application/pdf' }))).toBeNull();
  });
});
```
`src/app/features/live/attendance.page.spec.ts` :
```ts
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of } from 'rxjs';
import { all, click, el, settle } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { AttendanceSheet } from '../../core/api/api.types';
import { AttendancePage } from './attendance.page';
import { LiveApi } from './live.api';

const SHEET: AttendanceSheet = {
  sessionId: 's1', title: 'Maths', groupName: 'Maths 9e', mode: 'ONLINE', startsAt: '2026-10-06T17:00:00Z',
  startedAt: '2026-10-06T17:00:00Z', endedAt: '2026-10-06T18:28:00Z', validatedAt: null, summarySent: false,
  entries: [
    { studentId: 'a', displayName: 'Aziz', firstJoinAt: '2026-10-06T16:58:00Z', totalSeconds: 5000, autoStatus: 'PRESENT', finalStatus: 'PRESENT', excusedByParent: false, parentCount: 1 },
    { studentId: 'b', displayName: 'Lina', firstJoinAt: null, totalSeconds: 0, autoStatus: 'ABSENT', finalStatus: 'ABSENT', excusedByParent: false, parentCount: 2 },
    { studentId: 'c', displayName: 'Nour', firstJoinAt: null, totalSeconds: 0, autoStatus: 'EXCUSED', finalStatus: 'EXCUSED', excusedByParent: true, parentCount: 1 },
  ],
};

describe('AttendancePage', () => {
  let api: Record<string, ReturnType<typeof vi.fn>>;

  beforeEach(async () => {
    api = { attendance: vi.fn().mockReturnValue(of(SHEET)), saveAttendance: vi.fn().mockReturnValue(of({ ...SHEET, validatedAt: '2026-10-06T18:30:00Z' })) };
    await TestBed.configureTestingModule({
      imports: [AttendancePage, translocoTesting()],
      providers: [provideRouter([]), { provide: LiveApi, useValue: api }],
    }).compileComponents();
    vi.spyOn(TestBed.inject(Router), 'navigate').mockResolvedValue(true);
  });

  async function render() {
    const fixture = TestBed.createComponent(AttendancePage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    return fixture;
  }

  it('lists students with their pre-filled status and counters', async () => {
    const fixture = await render();
    expect(all(fixture, '[data-testid=att-row]')).toHaveLength(3);
    expect(el(fixture, '[data-testid=att-count-PRESENT]').textContent).toContain('1');
    expect(el(fixture, '[data-testid=att-count-EXCUSED]').textContent).toContain('1');
    const nour = el(fixture, '[data-testid=att-row][data-student-id=c]');
    expect(nour.querySelector('[data-testid=att-status-ABSENT]')!.getAttribute('aria-checked')).toBe('true');
    expect(nour.textContent).toContain('live.attendanceSheet.excusedBy');
    expect(el(fixture, '[data-testid=att-notify-detail]').textContent).toContain('live.attendanceSheet.notifyDetail_other');
  });

  it('corrects a status, validates and opens the summary', async () => {
    const fixture = await render();
    click(fixture, '[data-testid=att-row][data-student-id=b] [data-testid=att-status-LATE]');
    await settle(fixture);
    expect(el(fixture, '[data-testid=att-count-LATE]').textContent).toContain('1');
    click(fixture, '[data-testid=att-save]');
    await settle(fixture);
    expect(api['saveAttendance']).toHaveBeenCalledWith('s1', {
      entries: [{ studentId: 'a', status: 'PRESENT' }, { studentId: 'b', status: 'LATE' }, { studentId: 'c', status: 'EXCUSED' }],
      validate: true, notifyParents: true,
    });
    expect(TestBed.inject(Router).navigate).toHaveBeenCalledWith(['/sessions', 's1', 'summary']);
  });
});
```
`src/app/features/live/summary.page.spec.ts` :
```ts
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { of } from 'rxjs';
import { el, settle, setInput, text } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { FilesApi } from './files.api';
import { LiveApi } from './live.api';
import { card, detail } from './live-fixtures';
import { SummaryPage } from './summary.page';

describe('SummaryPage', () => {
  let api: Record<string, ReturnType<typeof vi.fn>>;
  let files: Record<string, ReturnType<typeof vi.fn>>;

  beforeEach(async () => {
    api = {
      session: vi.fn().mockReturnValue(of(detail({
        session: card({ status: 'ENDED' }), startedAt: '2026-10-06T17:00:00Z', endedAt: '2026-10-06T18:28:00Z', nextStartsAt: '2026-10-08T17:00:00Z',
      }))),
      attendance: vi.fn().mockReturnValue(of({
        sessionId: 's1', title: 'Maths', groupName: 'G', mode: 'ONLINE', startsAt: '2026-10-06T17:00:00Z', startedAt: null, endedAt: null,
        validatedAt: null, summarySent: false,
        entries: [
          { studentId: 'a', displayName: 'A', firstJoinAt: null, totalSeconds: 900, autoStatus: 'PRESENT', finalStatus: 'PRESENT', excusedByParent: false, parentCount: 0 },
          { studentId: 'b', displayName: 'B', firstJoinAt: null, totalSeconds: 0, autoStatus: 'ABSENT', finalStatus: 'ABSENT', excusedByParent: false, parentCount: 0 },
        ],
      })),
      saveSummary: vi.fn().mockReturnValue(of(detail())),
    };
    files = {
      uploadPdf: vi.fn().mockReturnValue(of({ progress: 50 }, { progress: 100, file: { id: 'f1', filename: 'Chap 4.pdf', contentType: 'application/pdf', sizeBytes: 2400000, status: 'READY' } })),
    };
    await TestBed.configureTestingModule({
      imports: [SummaryPage, translocoTesting()],
      providers: [provideRouter([]), { provide: LiveApi, useValue: api }, { provide: FilesApi, useValue: files }],
    }).compileComponents();
    vi.spyOn(TestBed.inject(Router), 'navigate').mockResolvedValue(true);
  });

  async function render() {
    const fixture = TestBed.createComponent(SummaryPage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    return fixture;
  }

  function pick(fixture: Awaited<ReturnType<typeof render>>, file: File) {
    const input = el<HTMLInputElement>(fixture, '[data-testid=summary-file]');
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    input.dispatchEvent(new Event('change'));
  }

  it('shows real stats and the attendance check', async () => {
    const fixture = await render();
    expect(el(fixture, '[data-testid=summary-duration]').textContent).toContain('live.summary.durationValue');
    expect(el(fixture, '[data-testid=summary-present]').textContent).toContain('1/2');
    expect(el<HTMLAnchorElement>(fixture, '[data-testid=summary-check-attendance]').getAttribute('href')).toBe('/sessions/s1/attendance');
    expect(text(fixture)).not.toContain('live.summary.sentToGroup');
  });

  it('uploads a PDF, then sends homework and material', async () => {
    const fixture = await render();
    pick(fixture, new File(['%PDF'], 'Chap 4.pdf', { type: 'application/pdf' }));
    await settle(fixture);
    expect(el(fixture, '[data-testid=summary-material]').textContent).toContain('Chap 4.pdf');
    setInput(fixture, '[data-testid=summary-homework]', 'Exercices 4 à 7');
    el<HTMLButtonElement>(fixture, '[data-testid=summary-send]').click();
    await settle(fixture);
    expect(api['saveSummary']).toHaveBeenCalledWith('s1', { homework: 'Exercices 4 à 7', materialFileId: 'f1' });
    expect(TestBed.inject(Router).navigate).toHaveBeenCalledWith(['/agenda']);
  });

  it('refuses a non-PDF before uploading', async () => {
    const fixture = await render();
    pick(fixture, new File(['x'], 'photo.png', { type: 'image/png' }));
    await settle(fixture);
    expect(files['uploadPdf']).not.toHaveBeenCalled();
    expect(el(fixture, '[data-testid=summary-error]').textContent).toContain('errors.FILE_TYPE_NOT_ALLOWED');
  });
});
```
`src/app/features/live/ended.page.spec.ts` :
```ts
import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { of } from 'rxjs';
import { click, el, settle } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { EndedPage } from './ended.page';
import { FilesApi } from './files.api';
import { LiveApi } from './live.api';
import { card, detail } from './live-fixtures';

describe('EndedPage', () => {
  it('shows my attendance, the homework and downloads the material', async () => {
    const download = vi.fn().mockReturnValue(of({ url: 'http://localhost:9000/elearn/files/f1?sig' }));
    const open = vi.spyOn(window, 'open').mockReturnValue(null);
    await TestBed.configureTestingModule({
      imports: [EndedPage, translocoTesting()],
      providers: [
        provideRouter([]),
        { provide: LiveApi, useValue: { session: () => of(detail({
          session: card({ viewerRole: 'STUDENT', status: 'ENDED', attendance: 'PRESENT' }), startedAt: '2026-10-06T17:00:00Z', endedAt: '2026-10-06T18:28:00Z',
          homework: 'Exercices 4 à 7', summarySentAt: '2026-10-06T18:40:00Z', material: { fileId: 'f1', filename: 'Chap 4.pdf', sizeBytes: 2400000 },
        })) } },
        { provide: FilesApi, useValue: { download } },
      ],
    }).compileComponents();
    const fixture = TestBed.createComponent(EndedPage);
    fixture.componentRef.setInput('sessionId', 's1');
    await settle(fixture);
    expect(el(fixture, '[data-testid=ended-status]').textContent).toContain('live.attendance.PRESENT');
    expect(el(fixture, '[data-testid=ended-homework]').textContent).toContain('Exercices 4 à 7');
    click(fixture, '[data-testid=ended-download]');
    expect(download).toHaveBeenCalledWith('f1');
    expect(open).toHaveBeenCalledWith('http://localhost:9000/elearn/files/f1?sig', '_blank', 'noopener');
  });
});
```
Ajouter à `session-detail.page.spec.ts` (et le fournisseur `{ provide: FilesApi, useValue: files }` avec `const files = { download: vi.fn() }` dans le `beforeEach`) :
```ts
  it('downloads the shared material', async () => {
    files.download.mockReturnValue(of({ url: 'http://localhost:9000/x' }));
    const open = vi.spyOn(window, 'open').mockReturnValue(null);
    api['session'].mockReturnValue(of(detail({ material: { fileId: 'f1', filename: 'Chap 4.pdf', sizeBytes: 2400000 } })));
    const fixture = await render();
    expect(el(fixture, '[data-testid=detail-material]').textContent).toContain('Chap 4.pdf');
    click(fixture, '[data-testid=detail-download]');
    expect(open).toHaveBeenCalledWith('http://localhost:9000/x', '_blank', 'noopener');
  });
```

- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./files.api`, `./attendance.page`, `./summary.page`, `./ended.page` introuvables ; `durationParts` absent).

- [ ] **Step 4: Compléter `live-time.ts` et `LiveApi`**

Ajouter à `live-time.ts` :
```ts
export function durationParts(startedAt: string | null, endedAt: string | null): { h: number; m: number } | null {
  if (!startedAt || !endedAt) return null;
  const minutes = Math.max(0, Math.floor((new Date(endedAt).getTime() - new Date(startedAt).getTime()) / 60_000));
  return { h: Math.floor(minutes / 60), m: minutes % 60 };
}
```
Ajouter à `live.api.ts` (imports `AttendanceSheet`, `UpdateAttendanceRequest`, `SummaryRequest`) :
```ts
  attendance(id: string) {
    return this.http.get<AttendanceSheet>(`${this.base}/sessions/${id}/attendance`);
  }

  saveAttendance(id: string, body: UpdateAttendanceRequest) {
    return this.http.put<AttendanceSheet>(`${this.base}/sessions/${id}/attendance`, body);
  }

  saveSummary(id: string, body: SummaryRequest) {
    return this.http.put<SessionDetail>(`${this.base}/sessions/${id}/summary`, body);
  }
```

- [ ] **Step 5: Écrire `FilesApi`**

`src/app/features/live/files.api.ts` :
```ts
import { HttpClient, HttpEventType, HttpHeaders, HttpRequest } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';
import { concat, filter, map, Observable, switchMap } from 'rxjs';
import { environment } from '../../../environments/environment';
import { CreateUploadRequest, DownloadLink, StoredFileView, UploadTicket } from '../../core/api/api.types';

export const MAX_PDF_BYTES = 20 * 1024 * 1024;

export interface UploadProgress {
  progress: number;
  file?: StoredFileView;
}

/** Code d'erreur (traduit par `errors.<CODE>`) si le fichier n'est pas un PDF de 20 Mo au plus. */
export function checkPdf(file: File): string | null {
  if (file.type !== 'application/pdf' || !file.name.toLowerCase().endsWith('.pdf')) return 'FILE_TYPE_NOT_ALLOWED';
  if (file.size > MAX_PDF_BYTES) return 'FILE_TOO_LARGE';
  return null;
}

@Injectable({ providedIn: 'root' })
export class FilesApi {
  private readonly http = inject(HttpClient);
  private readonly base = `${environment.apiUrl}/api/files`;

  createUpload(body: CreateUploadRequest) {
    return this.http.post<UploadTicket>(`${this.base}/uploads`, body);
  }

  confirm(id: string) {
    return this.http.post<StoredFileView>(`${this.base}/${id}/confirm`, {});
  }

  download(id: string) {
    return this.http.get<DownloadLink>(`${this.base}/${id}/download`);
  }

  /** URL présignée → PUT direct vers MinIO (progression) → confirmation. Le jeton Keycloak n'est jamais envoyé à MinIO. */
  uploadPdf(file: File): Observable<UploadProgress> {
    return this.createUpload({ filename: file.name, contentType: 'application/pdf', size: file.size }).pipe(
      switchMap((ticket) =>
        concat(
          this.http
            .request(new HttpRequest('PUT', ticket.uploadUrl, file, {
              reportProgress: true,
              headers: new HttpHeaders({ 'Content-Type': 'application/pdf' }),
            }))
            .pipe(
              filter((event) => event.type === HttpEventType.UploadProgress),
              map((event) => ({ progress: Math.min(99, Math.round((100 * event.loaded) / (event.total ?? file.size))) })),
            ),
          this.confirm(ticket.fileId).pipe(map((stored) => ({ progress: 100, file: stored }))),
        ),
      ),
    );
  }
}
```

- [ ] **Step 6: Écrire la page de présence**

`src/app/features/live/attendance.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AttendanceEntryView, AttendanceSheet, AttendanceStatus } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { pluralKey } from '../../shared/plural';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { LiveApi } from './live.api';
import { longDay, timeOf } from './live-time';

const STATUSES = ['PRESENT', 'LATE', 'ABSENT', 'EXCUSED'] as const;
const CHOICES = ['PRESENT', 'LATE', 'ABSENT'] as const;
const COUNTER_CLASS: Record<AttendanceStatus, string> = {
  PRESENT: 'bg-success-soft text-success-ink', LATE: 'bg-warning-soft text-warning-ink', ABSENT: 'bg-danger-soft text-danger', EXCUSED: 'bg-canvas text-ink-2',
};
const CHOICE_ON: Record<(typeof CHOICES)[number], string> = { PRESENT: 'bg-success text-white', LATE: 'bg-warning text-white', ABSENT: 'bg-danger text-white' };

@Component({
  selector: 'app-attendance-page',
  imports: [TranslocoPipe, AvatarComponent, ButtonComponent, IconComponent, SkeletonComponent, TopBarComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[720px] flex-col gap-5">
      <app-top-bar class="-mx-3" [headingLevel]="2" (back)="back()" />
      @if (error(); as code) {
        <p role="alert" class="font-semibold text-danger" data-testid="att-error">{{ 'errors.' + code | transloco }}</p>
      }
      @if (sheet(); as s) {
        <header>
          <h1 class="font-display text-h1 font-bold">{{ 'live.attendanceSheet.title' | transloco }}</h1>
          <p dir="auto" class="text-ink-2">{{ 'live.attendanceSheet.subtitle' | transloco: { title: s.title, date: when(s.startsAt) } }}</p>
        </header>
        <div class="grid grid-cols-2 gap-2 sm:grid-cols-4">
          @for (k of statuses; track k) {
            <div class="rounded-2xl p-3 text-center" [class]="counterClass[k]" [attr.data-testid]="'att-count-' + k">
              <p class="font-display text-[24px] font-bold"><bdi dir="ltr">{{ counts()[k] }}</bdi></p>
              <p class="text-caption font-semibold">{{ 'live.attendanceSheet.counters.' + k | transloco }}</p>
            </div>
          }
        </div>
        <p class="flex items-start gap-2 rounded-2xl bg-primary-tint p-3 text-small text-primary-strong">
          <app-icon name="sparkles" [size]="18" />
          {{ s.mode === 'ONLINE' ? ('live.attendanceSheet.auto' | transloco: { time: lateTime() }) : ('live.attendanceSheet.autoInPerson' | transloco) }}
        </p>
        @if (s.validatedAt) {
          <p class="text-small font-semibold text-success-ink">{{ 'live.attendanceSheet.validatedOn' | transloco: { date: when(s.validatedAt) } }}</p>
        }
        @if (s.entries.length === 0) {
          <p class="text-ink-3">{{ 'live.attendanceSheet.empty' | transloco }}</p>
        }
        <ul class="flex flex-col gap-2">
          @for (e of s.entries; track e.studentId) {
            <li class="flex items-center gap-3 rounded-2xl bg-surface p-3 shadow-line" data-testid="att-row" [attr.data-student-id]="e.studentId">
              <app-avatar [name]="e.displayName" [size]="40" />
              <div class="min-w-0 flex-1">
                <p dir="auto" class="truncate font-semibold">{{ e.displayName }}</p>
                <p class="text-caption text-ink-3">{{ detailLine(e) }}</p>
              </div>
              <div role="radiogroup" class="flex gap-1" [attr.aria-label]="e.displayName">
                @for (k of choices; track k) {
                  <button type="button" role="radio" class="flex size-11 items-center justify-center rounded-full font-display font-bold"
                          [class]="checked(e, k) ? choiceOn[k] : 'bg-paper text-ink-2'" [attr.aria-checked]="checked(e, k)"
                          [attr.aria-label]="'live.attendance.' + k | transloco" [attr.data-testid]="'att-status-' + k" (click)="set(e.studentId, k)">
                    {{ 'live.attendanceSheet.short.' + k | transloco }}
                  </button>
                }
              </div>
            </li>
          }
        </ul>
        <div class="flex items-center gap-3 rounded-2xl bg-surface p-4 shadow-line">
          <app-icon name="send" [size]="20" />
          <div class="min-w-0 flex-1">
            <p class="font-semibold" id="att-notify-label">{{ 'live.attendanceSheet.notify' | transloco }}</p>
            <p class="text-caption text-ink-3" data-testid="att-notify-detail">{{ notifyDetail() }}</p>
          </div>
          <button type="button" role="switch" class="relative h-7 w-12 shrink-0 rounded-full transition" data-testid="att-notify"
                  aria-labelledby="att-notify-label" [class]="notify() ? 'bg-success' : 'bg-line-strong'" [attr.aria-checked]="notify()" (click)="notify.set(!notify())">
            <span class="absolute top-1 size-5 rounded-full bg-white transition-all" [style.inset-inline-start.px]="notify() ? 24 : 4"></span>
          </button>
        </div>
        <button type="button" appBtn size="lg" data-testid="att-save" [block]="true" [loading]="saving()" (click)="save()">{{ 'live.attendanceSheet.save' | transloco }}</button>
      } @else if (!error()) {
        <app-skeleton [h]="320" [r]="18" />
      }
    </section>
  `,
})
export class AttendancePage {
  readonly sessionId = input.required<string>();

  private readonly api = inject(LiveApi);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly router = inject(Router);

  protected readonly statuses = STATUSES;
  protected readonly choices = CHOICES;
  protected readonly counterClass = COUNTER_CLASS;
  protected readonly choiceOn = CHOICE_ON;
  protected readonly sheet = signal<AttendanceSheet | null>(null);
  protected readonly values = signal<Record<string, AttendanceStatus>>({});
  protected readonly notify = signal(true);
  protected readonly saving = signal(false);
  protected readonly error = signal<string | null>(null);

  protected readonly counts = computed(() => {
    const out: Record<AttendanceStatus, number> = { PRESENT: 0, LATE: 0, ABSENT: 0, EXCUSED: 0 };
    Object.values(this.values()).forEach((status) => out[status]++);
    return out;
  });
  protected readonly notifyDetail = computed(() => {
    const n = (this.sheet()?.entries ?? []).filter((e) => this.values()[e.studentId] === 'ABSENT').reduce((sum, e) => sum + e.parentCount, 0);
    return this.transloco.translate(pluralKey(this.language.lang(), 'live.attendanceSheet.notifyDetail', n), { count: n });
  });
  protected readonly lateTime = computed(() => {
    const s = this.sheet();
    return s ? timeOf(new Date(new Date(s.startsAt).getTime() + 10 * 60_000)) : '';
  });

  constructor() {
    effect((onCleanup) => {
      const sub = this.api.attendance(this.sessionId()).subscribe({ next: (s) => this.load(s), error: (e) => this.error.set(errorCode(e)) });
      onCleanup(() => sub.unsubscribe());
    });
  }

  private load(s: AttendanceSheet): void {
    this.sheet.set(s);
    this.values.set(Object.fromEntries(s.entries.map((e) => [e.studentId, e.finalStatus])));
  }

  /** Excusé s'affiche sur « A » (maquette) ; choisir un autre statut remplace l'excuse. */
  protected checked(e: AttendanceEntryView, k: (typeof CHOICES)[number]): boolean {
    const v = this.values()[e.studentId];
    return v === k || (k === 'ABSENT' && v === 'EXCUSED');
  }

  protected set(studentId: string, status: AttendanceStatus): void {
    this.values.update((map) => ({ ...map, [studentId]: status }));
  }

  protected detailLine(e: AttendanceEntryView): string {
    if (e.excusedByParent && this.values()[e.studentId] === 'EXCUSED') return this.transloco.translate('live.attendanceSheet.excusedBy');
    if (e.firstJoinAt) return this.transloco.translate('live.attendanceSheet.joinedAt', { time: timeOf(e.firstJoinAt) });
    return this.transloco.translate('live.attendanceSheet.never');
  }

  protected when(instant: string): string {
    return `${longDay(instant, this.language.lang())} ${timeOf(instant)}`;
  }

  protected save(): void {
    const s = this.sheet();
    if (!s || this.saving()) return;
    this.saving.set(true);
    const entries = s.entries.map((e) => ({ studentId: e.studentId, status: this.values()[e.studentId] }));
    this.api.saveAttendance(this.sessionId(), { entries, validate: true, notifyParents: this.notify() }).subscribe({
      next: (saved) => {
        this.saving.set(false);
        this.toasts.success(this.transloco.translate('live.attendanceSheet.saved'));
        void this.router.navigate(saved.summarySent ? ['/agenda'] : ['/sessions', this.sessionId(), 'summary']);
      },
      error: (e) => {
        this.saving.set(false);
        this.error.set(errorCode(e));
      },
    });
  }

  protected back(): void {
    void this.router.navigate(['/sessions', this.sessionId()]);
  }
}
```

- [ ] **Step 7: Écrire la page de résumé**

`src/app/features/live/summary.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AttendanceSheet, MaterialView, SessionDetail } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { PopDirective } from '../../shared/ui/pop.directive';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { checkPdf, FilesApi } from './files.api';
import { LiveApi } from './live.api';
import { durationParts, formatDate, formatSize, timeOf } from './live-time';

@Component({
  selector: 'app-summary-page',
  imports: [RouterLink, TranslocoPipe, ButtonComponent, FieldDirective, FormFieldComponent, IconComponent, PopDirective, SkeletonComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[560px] flex-col gap-5">
      @if (detail(); as d) {
        <header class="flex flex-col items-center gap-2 text-center">
          <span class="flex size-16 items-center justify-center rounded-full bg-success text-white" appPop="scale"><app-icon name="check" [size]="32" /></span>
          <h1 class="font-display text-h1 font-bold">{{ 'live.summary.title' | transloco }}</h1>
          <p dir="auto" class="text-ink-2">{{ d.session.title }}</p>
        </header>
        <div class="grid grid-cols-2 gap-2">
          <div class="rounded-2xl bg-surface p-3 text-center shadow-line" data-testid="summary-duration">
            <p class="font-display text-[22px] font-bold"><bdi dir="ltr">{{ duration() }}</bdi></p>
            <p class="text-caption text-ink-3">{{ 'live.summary.duration' | transloco }}</p>
          </div>
          <div class="rounded-2xl bg-surface p-3 text-center shadow-line" data-testid="summary-present">
            <p class="font-display text-[22px] font-bold"><bdi dir="ltr">{{ presentLabel() }}</bdi></p>
            <p class="text-caption text-ink-3">{{ 'live.summary.present' | transloco }}</p>
          </div>
        </div>
        @if (sheet(); as s) {
          @if (!s.validatedAt) {
            <section class="flex flex-col gap-2 rounded-2xl bg-warning-tint p-4 shadow-[inset_0_0_0_1px_#E0CA90]">
              <h2 class="flex items-center gap-2 font-display font-bold text-warning-ink"><app-icon name="clipboard-check" [size]="18" />{{ 'live.summary.attCheck' | transloco }}</h2>
              <p class="text-small">{{ 'live.summary.attCheckText' | transloco: counts() }}</p>
              <a appBtn variant="secondary" size="sm" data-testid="summary-check-attendance" [routerLink]="['/sessions', d.session.id, 'attendance']">{{ 'live.summary.check' | transloco }}</a>
            </section>
          } @else {
            <p class="flex items-center gap-2 font-semibold text-success-ink"><app-icon name="circle-check" [size]="18" />{{ 'live.summary.attDone' | transloco }}</p>
          }
        }

        <section class="flex flex-col gap-2">
          <h2 class="font-display text-[17px] font-bold">{{ 'live.summary.material' | transloco }}</h2>
          @if (material(); as m) {
            <div class="flex items-center gap-3 rounded-2xl bg-surface p-3 shadow-line" data-testid="summary-material">
              <app-icon name="file-text" [size]="22" />
              <div class="min-w-0 flex-1">
                <p dir="auto" class="truncate font-semibold">{{ m.filename }}</p>
                <p class="text-caption text-ink-3">{{ 'live.detail.pdfSize' | transloco: { size: size(m.sizeBytes) } }}</p>
              </div>
            </div>
          }
          <label class="inline-flex min-h-12 cursor-pointer items-center justify-center gap-2 rounded-full bg-surface px-4 font-display font-bold shadow-[inset_0_0_0_1px_#CFCAC1] focus-within:outline-3 focus-within:outline-primary">
            <app-icon name="upload" [size]="18" /> {{ (material() ? 'live.summary.replace' : 'live.summary.upload') | transloco }}
            <input type="file" accept="application/pdf" class="sr-only" data-testid="summary-file" (change)="pick($event)" />
          </label>
          @if (progress() !== null) {
            <p role="status" class="text-small font-semibold text-primary" data-testid="summary-progress">{{ 'live.summary.uploading' | transloco: { p: progress() } }}</p>
          }
          <p class="text-caption text-ink-3">{{ 'live.summary.pdfOnly' | transloco }}</p>
        </section>

        <app-form-field [label]="'live.summary.homework' | transloco">
          <textarea appField rows="3" maxlength="1000" dir="auto" data-testid="summary-homework" [placeholder]="'live.summary.homeworkPlaceholder' | transloco"
                    [value]="homework()" (input)="homework.set($any($event.target).value)"></textarea>
        </app-form-field>

        <p class="flex items-center gap-2 text-ink-2" data-testid="summary-next">
          <app-icon name="calendar" [size]="18" />
          @if (d.nextStartsAt; as next) { {{ 'live.summary.next' | transloco: { date: nextLabel(next) } }} } @else { {{ 'live.summary.noNext' | transloco }} }
        </p>

        @if (error(); as code) {
          <p role="alert" class="font-semibold text-danger" data-testid="summary-error">{{ 'errors.' + code | transloco }}</p>
        }
        <button type="button" appBtn size="lg" data-testid="summary-send" [block]="true" [loading]="sending()" [disabled]="progress() !== null" (click)="send()">
          {{ 'live.summary.sendClose' | transloco }}
        </button>
      } @else {
        <app-skeleton [h]="420" [r]="18" />
      }
    </section>
  `,
})
export class SummaryPage {
  readonly sessionId = input.required<string>();

  private readonly api = inject(LiveApi);
  private readonly files = inject(FilesApi);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly router = inject(Router);

  protected readonly detail = signal<SessionDetail | null>(null);
  protected readonly sheet = signal<AttendanceSheet | null>(null);
  protected readonly material = signal<MaterialView | null>(null);
  protected readonly homework = signal('');
  protected readonly progress = signal<number | null>(null);
  protected readonly sending = signal(false);
  protected readonly error = signal<string | null>(null);

  protected readonly counts = computed(() => {
    const entries = this.sheet()?.entries ?? [];
    const n = (status: string) => entries.filter((e) => e.finalStatus === status).length;
    return { present: n('PRESENT'), late: n('LATE'), absent: n('ABSENT') + n('EXCUSED') };
  });
  protected readonly presentLabel = computed(() => {
    const entries = this.sheet()?.entries;
    if (!entries) return '–';
    return `${entries.filter((e) => e.finalStatus === 'PRESENT' || e.finalStatus === 'LATE').length}/${entries.length}`;
  });
  protected readonly duration = computed(() => {
    const d = this.detail();
    const parts = d ? durationParts(d.startedAt, d.endedAt) : null;
    if (!parts) return '–';
    return parts.h > 0
      ? this.transloco.translate('live.summary.durationValue', { h: parts.h, m: String(parts.m).padStart(2, '0') })
      : this.transloco.translate('live.summary.durationMinutes', { m: parts.m });
  });

  constructor() {
    effect((onCleanup) => {
      const id = this.sessionId();
      const a = this.api.session(id).subscribe({
        next: (d) => {
          this.detail.set(d);
          this.material.set(d.material);
          this.homework.set(d.homework ?? '');
        },
        error: (e) => this.error.set(errorCode(e)),
      });
      const b = this.api.attendance(id).subscribe({ next: (s) => this.sheet.set(s), error: () => this.sheet.set(null) });
      onCleanup(() => {
        a.unsubscribe();
        b.unsubscribe();
      });
    });
  }

  protected pick(event: Event): void {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    if (!file) return;
    const problem = checkPdf(file);
    if (problem) {
      this.error.set(problem);
      return;
    }
    this.error.set(null);
    this.progress.set(0);
    this.files.uploadPdf(file).subscribe({
      next: (u) => {
        this.progress.set(u.progress);
        if (u.file) {
          this.material.set({ fileId: u.file.id, filename: u.file.filename, sizeBytes: u.file.sizeBytes });
          this.progress.set(null);
        }
      },
      error: (e) => {
        this.progress.set(null);
        this.error.set(errorCode(e));
      },
    });
  }

  protected send(): void {
    if (this.sending()) return;
    this.sending.set(true);
    this.api.saveSummary(this.sessionId(), { homework: this.homework().trim() || null, materialFileId: this.material()?.fileId ?? null }).subscribe({
      next: () => {
        this.sending.set(false);
        this.toasts.success(this.transloco.translate('live.summary.sent'));
        void this.router.navigate(['/agenda']);
      },
      error: (e) => {
        this.sending.set(false);
        this.error.set(errorCode(e));
      },
    });
  }

  protected size(bytes: number): string {
    return formatSize(bytes, this.language.lang());
  }

  protected nextLabel(instant: string): string {
    return `${formatDate(instant, this.language.lang(), { weekday: 'long', day: 'numeric', month: 'long' })} · ${timeOf(instant)}`;
  }
}
```

- [ ] **Step 8: Écrire l'écran de fin de l'élève et le support dans le détail**

`src/app/features/live/ended.page.ts` :
```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, effect, inject, input, signal } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { SessionDetail } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { PopDirective } from '../../shared/ui/pop.directive';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { FilesApi } from './files.api';
import { LiveApi } from './live.api';
import { durationParts, formatDate, formatSize, timeOf } from './live-time';

const REFRESH_MS = 20_000;

@Component({
  selector: 'app-ended-page',
  imports: [RouterLink, TranslocoPipe, ButtonComponent, IconComponent, PopDirective, SkeletonComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-[560px] flex-col items-center gap-5 text-center">
      @if (detail(); as d) {
        <span class="flex size-21 items-center justify-center rounded-full bg-success-soft text-success" appPop="scale"><app-icon name="calendar-check" [size]="40" /></span>
        <h1 class="font-display text-h1 font-bold">{{ 'live.ended.title' | transloco }}</h1>
        @if (d.session.attendance; as a) {
          <p class="inline-flex items-center gap-2 rounded-full bg-success-soft px-4 py-2 font-semibold text-success-ink" data-testid="ended-status">
            <app-icon name="check" [size]="18" /> {{ 'live.attendance.' + a | transloco }}
            @if (duration(); as text) { · <bdi dir="ltr">{{ text }}</bdi> }
          </p>
        }
        @if (!d.summarySentAt) {
          <p role="status" class="text-ink-2" data-testid="ended-no-summary">{{ 'live.ended.noSummary' | transloco }}</p>
        }
        @if (d.material; as m) {
          <section class="flex w-full items-center gap-3 rounded-2xl bg-surface p-4 text-start shadow-line" data-testid="ended-material">
            <app-icon name="file-text" [size]="24" />
            <div class="min-w-0 flex-1">
              <p dir="auto" class="truncate font-semibold">{{ m.filename }}</p>
              <p dir="auto" class="text-caption text-ink-3">{{ 'live.ended.fromProf' | transloco: { name: d.session.teacherName } }} · {{ size(m.sizeBytes) }}</p>
            </div>
            <button type="button" class="flex size-11 items-center justify-center rounded-full bg-paper" data-testid="ended-download"
                    [attr.aria-label]="'live.detail.download' | transloco" (click)="download(m.fileId)">
              <app-icon name="download" [size]="20" />
            </button>
          </section>
        }
        @if (d.homework) {
          <section class="w-full rounded-2xl bg-warning-tint p-4 text-start shadow-[inset_0_0_0_1px_#E0CA90]" data-testid="ended-homework">
            <h2 class="flex items-center gap-2 font-display font-bold"><app-icon name="notebook-pen" [size]="18" />{{ 'live.detail.homework' | transloco }}</h2>
            <p dir="auto" class="mt-1 whitespace-pre-line">{{ d.homework }}</p>
          </section>
        }
        @if (d.nextStartsAt; as next) {
          <p class="flex items-center gap-2 text-ink-2" data-testid="ended-next"><app-icon name="calendar" [size]="18" />{{ 'live.detail.next' | transloco: { date: nextLabel(next) } }}</p>
        }
        <a appBtn size="lg" routerLink="/agenda" data-testid="ended-back" [block]="true">{{ 'live.ended.backAgenda' | transloco }}</a>
      } @else {
        <app-skeleton [h]="320" [r]="18" />
      }
    </section>
  `,
})
export class EndedPage {
  readonly sessionId = input.required<string>();

  private readonly api = inject(LiveApi);
  private readonly files = inject(FilesApi);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly router = inject(Router);

  protected readonly detail = signal<SessionDetail | null>(null);
  protected readonly duration = computed(() => {
    const d = this.detail();
    const parts = d ? durationParts(d.startedAt, d.endedAt) : null;
    if (!parts) return null;
    return parts.h > 0
      ? this.transloco.translate('live.summary.durationValue', { h: parts.h, m: String(parts.m).padStart(2, '0') })
      : this.transloco.translate('live.summary.durationMinutes', { m: parts.m });
  });

  constructor() {
    effect(() => this.load(this.sessionId()));
    const timer = setInterval(() => {
      if (this.detail() && !this.detail()!.summarySentAt) this.load(this.sessionId());
    }, REFRESH_MS);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));
  }

  private load(id: string): void {
    this.api.session(id).subscribe({
      next: (d) => {
        if (d.session.viewerRole === 'TEACHER') {
          void this.router.navigate(['/sessions', id, 'summary']);
          return;
        }
        this.detail.set(d);
      },
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }

  protected download(fileId: string): void {
    this.files.download(fileId).subscribe({
      next: (link) => window.open(link.url, '_blank', 'noopener'),
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }

  protected size(bytes: number): string {
    return formatSize(bytes, this.language.lang());
  }

  protected nextLabel(instant: string): string {
    return `${formatDate(instant, this.language.lang(), { weekday: 'long', day: 'numeric', month: 'long' })} · ${timeOf(instant)}`;
  }
}
```
Dans `session-detail.page.ts` : injecter `private readonly files = inject(FilesApi);` (import `./files.api`), importer `formatSize` depuis `./live-time`, remplacer le commentaire `<!-- bloc support : tâche 17 -->` par :
```html
        @if (d.material; as m) {
          <section class="flex items-center gap-3 rounded-[18px] bg-surface p-4 shadow-line" data-testid="detail-material">
            <app-icon name="file-text" [size]="24" />
            <div class="min-w-0 flex-1">
              <p dir="auto" class="truncate font-semibold">{{ m.filename }}</p>
              <p class="text-caption text-ink-3">{{ 'live.detail.pdfSize' | transloco: { size: size(m.sizeBytes) } }}</p>
            </div>
            <button type="button" appBtn variant="soft" size="sm" data-testid="detail-download" (click)="download(m.fileId)">
              <app-icon name="download" [size]="18" /> {{ 'live.detail.download' | transloco }}
            </button>
          </section>
        }
```
et ajouter les méthodes :
```ts
  protected size(bytes: number): string {
    return formatSize(bytes, this.language.lang());
  }

  protected download(fileId: string): void {
    this.files.download(fileId).subscribe({
      next: (link) => window.open(link.url, '_blank', 'noopener'),
      error: (e) => this.toasts.error(this.transloco.translate('errors.' + errorCode(e))),
    });
  }
```

- [ ] **Step 9: Ajouter les routes**

Dans `app.routes.ts`, **avant** la route `sessions/:sessionId` :
```ts
  {
    path: 'sessions/:sessionId/attendance',
    canActivate: [authGuard, onboardedGuard, roleGuard('TEACHER')],
    loadComponent: () => import('./features/live/attendance.page').then((m) => m.AttendancePage),
  },
  {
    path: 'sessions/:sessionId/summary',
    canActivate: [authGuard, onboardedGuard, roleGuard('TEACHER')],
    loadComponent: () => import('./features/live/summary.page').then((m) => m.SummaryPage),
  },
  {
    path: 'sessions/:sessionId/ended',
    canActivate: [authGuard, onboardedGuard],
    loadComponent: () => import('./features/live/ended.page').then((m) => m.EndedPage),
  },
```

- [ ] **Step 10: Lancer les tests et le build**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS.

- [ ] **Step 11: Point de contrôle (pas de commit)**

Fichiers créés : `features/live/{files.api.ts,files.api.spec.ts,attendance.page.ts,attendance.page.spec.ts,summary.page.ts,summary.page.spec.ts,ended.page.ts,ended.page.spec.ts}`. Modifiés : `api/openapi.json`, `schema.d.ts`, `api.types.ts`, `live.api.ts`, `live.api.spec.ts`, `live-time.ts`, `live-time.spec.ts`, `session-detail.page.ts`, `session-detail.page.spec.ts`, `app.routes.ts`.

---
# Livraison L4 — Web Push, rappels, parcours de bout en bout

## Task 18: Backend — Web Push (`notifications.push` : abonnements, VAPID, `PushNotifier`)

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V13__push_subscriptions.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/push/{package-info,PushSender,PushEndpoint,PushResult,PushKind,PushMessage,PushNotifier}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/{PushProperties,PushSubscriptionEntity,PushSubscriptionRepository,VapidPushSender,PushTexts}.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/{PushController,VapidKeyView,PushSubscriptionRequest}.java`
- Create: `elearn-backend/src/test/java/tn/elearn/notifications/push/{RecordingPushSender,TestPush,PushSubscriptionTest,PushNotifierTest}.java`
- Modify: `elearn-backend/src/test/java/tn/elearn/TestSupportConfig.java`

**Interfaces:**
- Consumes: `UserDirectory.localeOf(String)`, `CurrentUserProvider`, `com.interaso.webpush` 1.3.0 (`VapidKeys.fromUncompressedBytes`, `WebPushService.send`, `WebPush.SubscriptionState`, `WebPush.Urgency`, `WebPushStatusException`).
- Produces:
  - Interface nommée Modulith `push` = paquet `tn.elearn.notifications.push`.
  - `PushEndpoint(String endpoint, String p256dh, String auth)` ; `PushResult {DELIVERED, EXPIRED, FAILED}` ; `PushSender.send(PushEndpoint, String payloadJson) : PushResult`.
  - `PushKind {LIVE_REMINDER_30, LIVE_STARTING, LIVE_ABSENT, LIVE_SUMMARY}` ; `PushMessage(PushKind kind, Map<String, String> params, String url, String tag)`.
  - `PushNotifier.notify(Collection<String> userIds, PushMessage) : int` (nombre d'envois réussis ; supprime les abonnements expirés 404/410 ; ne lève jamais).
  - `PushTexts.payload(PushMessage, String locale) : String` — JSON pour `ngsw` : `{"notification":{"title","body","tag","data":{"url","onActionClick":{"default":{"operation":"navigateLastFocusedOrOpen","url"}}}}}`.
  - Endpoints : `GET /api/push/vapid-key` (`getVapidKey`) → `VapidKeyView(String publicKey)` ; `POST /api/push/subscriptions` (`subscribePush`, 204) corps `PushSubscriptionRequest(endpoint https://…, p256dh, auth, @Nullable userAgent)` ; `DELETE /api/push/subscriptions?endpoint=` (`unsubscribePush`, 204).
  - Test : `RecordingPushSender` (bean `@Primary`) : `payloadsFor(String endpoint) : List<String>`, `expire(String endpoint)` ; `TestPush.subscribe(MockMvc, String user) : String endpoint` (= `https://push.test/<user>`).

- [ ] **Step 1: Écrire les tests qui échouent**

`src/test/java/tn/elearn/notifications/push/RecordingPushSender.java` :
```java
package tn.elearn.notifications.push;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;

public class RecordingPushSender implements PushSender {

    private final Map<String, List<String>> sent = new ConcurrentHashMap<>();
    private final Set<String> expired = ConcurrentHashMap.newKeySet();

    public List<String> payloadsFor(String endpoint) {
        return sent.getOrDefault(endpoint, List.of());
    }

    /** Le service push répondra 410 pour cet endpoint. */
    public void expire(String endpoint) {
        expired.add(endpoint);
    }

    @Override
    public PushResult send(PushEndpoint endpoint, String payloadJson) {
        if (expired.contains(endpoint.endpoint())) return PushResult.EXPIRED;
        sent.computeIfAbsent(endpoint.endpoint(), e -> new CopyOnWriteArrayList<>()).add(payloadJson);
        return PushResult.DELIVERED;
    }
}
```
Dans `TestSupportConfig.java` :
```java
    @Bean
    @Primary
    tn.elearn.notifications.push.RecordingPushSender recordingPushSender() {
        return new tn.elearn.notifications.push.RecordingPushSender();
    }
```
`src/test/java/tn/elearn/notifications/push/TestPush.java` :
```java
package tn.elearn.notifications.push;

import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import tn.elearn.TestJwt;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

public final class TestPush {

    private TestPush() {}

    public static String subscribe(MockMvc mvc, String user) throws Exception {
        String endpoint = "https://push.test/" + user;
        mvc.perform(post("/api/push/subscriptions").with(TestJwt.user(user, "U")).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"endpoint\":\"" + endpoint + "\",\"p256dh\":\"BKey\",\"auth\":\"auth\",\"userAgent\":null}"))
                .andExpect(status().isNoContent());
        return endpoint;
    }
}
```
`src/test/java/tn/elearn/notifications/push/PushSubscriptionTest.java` :
```java
package tn.elearn.notifications.push;

import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class PushSubscriptionTest extends IntegrationTest {

    @Autowired PushNotifier notifier;
    @Autowired RecordingPushSender sender;

    static final PushMessage MESSAGE = new PushMessage(PushKind.LIVE_SUMMARY, Map.of("title", "Maths"), "/sessions/s1/ended", "s1");

    @Test
    void exposesThePublicVapidKey() throws Exception {
        mvc.perform(get("/api/push/vapid-key").with(TestJwt.user(TestUsers.student(mvc), "S")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.publicKey").value("BNps-IE8KIKsBY_qNYrX7ICgXEzVvKtHHtxhR5Wr_P51tz52PDM6atbt9beCunB-ouOFZC-ygEaT6BYAqyXvTuM"));
    }

    @Test
    void subscribesOncePerDeviceAndUnsubscribes() throws Exception {
        String user = TestUsers.student(mvc);
        String endpoint = TestPush.subscribe(mvc, user);
        TestPush.subscribe(mvc, user); // même appareil : pas de doublon
        assertThat(notifier.notify(List.of(user), MESSAGE)).isEqualTo(1);
        mvc.perform(delete("/api/push/subscriptions").param("endpoint", endpoint).with(TestJwt.user(user, "U"))).andExpect(status().isNoContent());
        assertThat(notifier.notify(List.of(user), MESSAGE)).isZero();
    }

    @Test
    void rejectsNonHttpsEndpoints() throws Exception {
        mvc.perform(post("/api/push/subscriptions").with(TestJwt.user(TestUsers.student(mvc), "U")).contentType(MediaType.APPLICATION_JSON)
                        .content("{\"endpoint\":\"http://169.254.169.254/latest\",\"p256dh\":\"k\",\"auth\":\"a\",\"userAgent\":null}"))
                .andExpect(status().isBadRequest()).andExpect(jsonPath("$.code").value("VALIDATION_FAILED"));
    }

    @Test
    void anotherUserCannotRemoveMySubscription() throws Exception {
        String user = TestUsers.student(mvc);
        String endpoint = TestPush.subscribe(mvc, user);
        mvc.perform(delete("/api/push/subscriptions").param("endpoint", endpoint).with(TestJwt.user(TestUsers.student(mvc), "X")))
                .andExpect(status().isNoContent());
        assertThat(notifier.notify(List.of(user), MESSAGE)).isEqualTo(1);
    }
}
```
`src/test/java/tn/elearn/notifications/push/PushNotifierTest.java` :
```java
package tn.elearn.notifications.push;

import com.fasterxml.jackson.databind.JsonNode;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class PushNotifierTest extends IntegrationTest {

    @Autowired PushNotifier notifier;
    @Autowired RecordingPushSender sender;
    @Autowired tn.elearn.notifications.internal.PushSubscriptionRepository subscriptions;

    @Test
    void sendsANgswPayloadInTheUserLanguage() throws Exception {
        String fr = TestUsers.student(mvc);
        String ar = TestUsers.student(mvc);
        mvc.perform(patch("/api/me").with(TestJwt.user(ar, "A")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"displayName\":null,\"locale\":\"ar\"}")).andExpect(status().isOk());
        String frEndpoint = TestPush.subscribe(mvc, fr);
        String arEndpoint = TestPush.subscribe(mvc, ar);
        PushMessage message = new PushMessage(PushKind.LIVE_STARTING, Map.of("title", "Maths 9e", "teacher", "Sami", "time", "18:00"),
                "/sessions/s1/lobby", "s1");

        assertThat(notifier.notify(List.of(fr, ar), message)).isEqualTo(2);

        JsonNode frPayload = json.readTree(sender.payloadsFor(frEndpoint).getLast()).get("notification");
        assertThat(frPayload.get("title").asText()).isEqualTo("Maths 9e commence");
        assertThat(frPayload.get("body").asText()).contains("Sami");
        assertThat(frPayload.get("tag").asText()).isEqualTo("s1");
        assertThat(frPayload.at("/data/onActionClick/default/operation").asText()).isEqualTo("navigateLastFocusedOrOpen");
        assertThat(frPayload.at("/data/onActionClick/default/url").asText()).isEqualTo("/sessions/s1/lobby");
        JsonNode arPayload = json.readTree(sender.payloadsFor(arEndpoint).getLast()).get("notification");
        assertThat(arPayload.get("title").asText()).isEqualTo("Maths 9e تبدأ الآن");
    }

    @Test
    void removesExpiredSubscriptions() throws Exception {
        String user = TestUsers.student(mvc);
        String endpoint = TestPush.subscribe(mvc, user);
        sender.expire(endpoint);
        PushMessage message = new PushMessage(PushKind.LIVE_SUMMARY, Map.of("title", "Maths"), "/sessions/s1/ended", "s1");
        assertThat(notifier.notify(List.of(user), message)).isZero();
        assertThat(subscriptions.findByEndpoint(endpoint)).isEmpty();
        assertThat(sender.payloadsFor(endpoint)).isEmpty();
    }
}
```
- [ ] **Step 2: Lancer les tests pour constater l'échec**

Run: `./mvnw -q test -Dtest='PushSubscriptionTest,PushNotifierTest'`
Expected: échec de compilation (`package tn.elearn.notifications.push does not exist`).

- [ ] **Step 3: Écrire la migration V13**

`src/main/resources/db/migration/V13__push_subscriptions.sql` :
```sql
create table push_subscription (
    id         uuid          primary key,
    user_id    varchar(64)   not null,
    endpoint   varchar(1000) not null unique,
    p256dh     varchar(200)  not null,
    auth       varchar(100)  not null,
    user_agent varchar(300),
    created_at timestamptz   not null default now()
);

create index idx_push_subscription_user on push_subscription (user_id);
```

- [ ] **Step 4: Écrire l'interface nommée `push`**

`src/main/java/tn/elearn/notifications/push/package-info.java` :
```java
/** Web Push (VAPID) : API utilisée par les autres modules (live, cours, activités). */
@org.springframework.modulith.NamedInterface("push")
package tn.elearn.notifications.push;
```
`PushEndpoint.java` :
```java
package tn.elearn.notifications.push;

public record PushEndpoint(String endpoint, String p256dh, String auth) {}
```
`PushResult.java` :
```java
package tn.elearn.notifications.push;

public enum PushResult { DELIVERED, EXPIRED, FAILED }
```
`PushSender.java` :
```java
package tn.elearn.notifications.push;

/** Port d'envoi Web Push (VAPID). Remplacé par un double dans les tests. */
public interface PushSender {

    PushResult send(PushEndpoint endpoint, String payloadJson);
}
```
`PushKind.java` :
```java
package tn.elearn.notifications.push;

public enum PushKind { LIVE_REMINDER_30, LIVE_STARTING, LIVE_ABSENT, LIVE_SUMMARY }
```
`PushMessage.java` :
```java
package tn.elearn.notifications.push;

import java.util.Map;

/** params : valeurs des {placeholders} du texte ; url : page ouverte au clic ; tag : une notification remplace la précédente de même tag. */
public record PushMessage(PushKind kind, Map<String, String> params, String url, String tag) {}
```
`PushNotifier.java` :
```java
package tn.elearn.notifications.push;

import java.util.Collection;
import java.util.LinkedHashSet;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import tn.elearn.identity.UserDirectory;
import tn.elearn.notifications.internal.PushSubscriptionEntity;
import tn.elearn.notifications.internal.PushSubscriptionRepository;
import tn.elearn.notifications.internal.PushTexts;

/** Envoie un message à tous les appareils des utilisateurs, dans la langue de leur profil. Ne lève jamais. */
@Service
public class PushNotifier {

    private static final Logger log = LoggerFactory.getLogger(PushNotifier.class);

    private final PushSubscriptionRepository subscriptions;
    private final PushSender sender;
    private final UserDirectory directory;

    PushNotifier(PushSubscriptionRepository subscriptions, PushSender sender, UserDirectory directory) {
        this.subscriptions = subscriptions;
        this.sender = sender;
        this.directory = directory;
    }

    public int notify(Collection<String> userIds, PushMessage message) {
        int delivered = 0;
        for (String userId : new LinkedHashSet<>(userIds)) {
            String payload;
            try {
                payload = PushTexts.payload(message, directory.localeOf(userId));
            } catch (RuntimeException e) {
                log.warn("Could not build push payload {}", message.kind(), e);
                continue;
            }
            for (PushSubscriptionEntity sub : subscriptions.findByUserId(userId)) {
                PushResult result;
                try {
                    result = sender.send(new PushEndpoint(sub.getEndpoint(), sub.getP256dh(), sub.getAuth()), payload);
                } catch (RuntimeException e) {
                    log.warn("Push failed for user {}", userId, e);
                    result = PushResult.FAILED;
                }
                if (result == PushResult.EXPIRED) subscriptions.delete(sub);
                else if (result == PushResult.DELIVERED) delivered++;
            }
        }
        return delivered;
    }
}
```

- [ ] **Step 5: Écrire l'implémentation interne**

`src/main/java/tn/elearn/notifications/internal/PushProperties.java` :
```java
package tn.elearn.notifications.internal;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("elearn.push.vapid")
public record PushProperties(String publicKey, String privateKey, String subject) {}
```
`PushSubscriptionEntity.java` :
```java
package tn.elearn.notifications.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "push_subscription")
public class PushSubscriptionEntity {

    @Id
    private UUID id;

    @Column(name = "user_id", nullable = false)
    private String userId;

    @Column(nullable = false)
    private String endpoint;

    @Column(nullable = false)
    private String p256dh;

    @Column(nullable = false)
    private String auth;

    @Column(name = "user_agent")
    private String userAgent;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected PushSubscriptionEntity() {}

    public PushSubscriptionEntity(String userId, String endpoint, String p256dh, String auth, String userAgent, Instant now) {
        this.id = UUID.randomUUID();
        this.endpoint = endpoint;
        this.createdAt = now;
        update(userId, p256dh, auth, userAgent);
    }

    /** Un endpoint appartient à un appareil : il change de propriétaire si un autre compte s'y connecte. */
    public void update(String userId, String p256dh, String auth, String userAgent) {
        this.userId = userId;
        this.p256dh = p256dh;
        this.auth = auth;
        this.userAgent = userAgent;
    }

    public String getUserId() { return userId; }
    public String getEndpoint() { return endpoint; }
    public String getP256dh() { return p256dh; }
    public String getAuth() { return auth; }
}
```
`PushSubscriptionRepository.java` :
```java
package tn.elearn.notifications.internal;

import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.jpa.repository.JpaRepository;

public interface PushSubscriptionRepository extends JpaRepository<PushSubscriptionEntity, UUID> {

    List<PushSubscriptionEntity> findByUserId(String userId);

    Optional<PushSubscriptionEntity> findByEndpoint(String endpoint);
}
```
`VapidPushSender.java` :
```java
package tn.elearn.notifications.internal;

import com.interaso.webpush.VapidKeys;
import com.interaso.webpush.WebPush;
import com.interaso.webpush.WebPushService;
import com.interaso.webpush.WebPushStatusException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;
import tn.elearn.notifications.push.PushEndpoint;
import tn.elearn.notifications.push.PushResult;
import tn.elearn.notifications.push.PushSender;

@Component
class VapidPushSender implements PushSender {

    private static final Logger log = LoggerFactory.getLogger(VapidPushSender.class);
    private static final int TTL_SECONDS = 3600;

    private final WebPushService service;

    VapidPushSender(PushProperties props) {
        this.service = new WebPushService(props.subject(), VapidKeys.fromUncompressedBytes(props.publicKey(), props.privateKey()));
    }

    @Override
    public PushResult send(PushEndpoint endpoint, String payloadJson) {
        try {
            WebPush.SubscriptionState state = service.send(payloadJson, endpoint.endpoint(), endpoint.p256dh(), endpoint.auth(),
                    TTL_SECONDS, null, WebPush.Urgency.High);
            return state == WebPush.SubscriptionState.EXPIRED ? PushResult.EXPIRED : PushResult.DELIVERED;
        } catch (Exception e) {
            if (e instanceof WebPushStatusException status && (status.getStatusCode() == 404 || status.getStatusCode() == 410)) {
                return PushResult.EXPIRED;
            }
            log.warn("Web push delivery failed", e);
            return PushResult.FAILED;
        }
    }
}
```
`PushTexts.java` :
```java
package tn.elearn.notifications.internal;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.util.Map;
import tn.elearn.notifications.push.PushKind;
import tn.elearn.notifications.push.PushMessage;

/** Textes FR/AR des notifications (formulations neutres en genre) et charge utile au format ngsw. */
public final class PushTexts {

    private static final ObjectMapper JSON = new ObjectMapper();

    private static final Map<PushKind, String[]> FR = Map.of(
            PushKind.LIVE_REMINDER_30, new String[] {"{title} commence dans 30 min", "Avec {teacher}, à {time}."},
            PushKind.LIVE_STARTING, new String[] {"{title} commence", "{teacher} t’attend. Touche pour rejoindre."},
            PushKind.LIVE_ABSENT, new String[] {"Absence à la séance {title}", "L’absence de {child} a été enregistrée pour la séance {title}."},
            PushKind.LIVE_SUMMARY, new String[] {"Résumé disponible : {title}", "Le devoir et le support de la séance sont en ligne."});

    private static final Map<PushKind, String[]> AR = Map.of(
            PushKind.LIVE_REMINDER_30, new String[] {"{title} تبدأ بعد 30 دقيقة", "مع {teacher}، على الساعة {time}."},
            PushKind.LIVE_STARTING, new String[] {"{title} تبدأ الآن", "{teacher} في انتظارك. المس للانضمام."},
            PushKind.LIVE_ABSENT, new String[] {"غياب عن حصّة {title}", "سُجّل غياب {child} عن حصّة {title}."},
            PushKind.LIVE_SUMMARY, new String[] {"الملخّص متوفّر: {title}", "واجب الحصّة ومحتواها متاحان الآن."});

    private PushTexts() {}

    public static String payload(PushMessage message, String locale) {
        String[] texts = ("ar".equals(locale) ? AR : FR).get(message.kind());
        Map<String, Object> notification = Map.of(
                "title", fill(texts[0], message.params()),
                "body", fill(texts[1], message.params()),
                "tag", message.tag(),
                "data", Map.of("url", message.url(),
                        "onActionClick", Map.of("default", Map.of("operation", "navigateLastFocusedOrOpen", "url", message.url()))));
        try {
            return JSON.writeValueAsString(Map.of("notification", notification));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    static String fill(String template, Map<String, String> params) {
        String out = template;
        for (Map.Entry<String, String> p : params.entrySet()) out = out.replace("{" + p.getKey() + "}", p.getValue());
        return out;
    }
}
```

- [ ] **Step 6: Écrire le contrôleur et les DTO**

`src/main/java/tn/elearn/notifications/web/VapidKeyView.java` :
```java
package tn.elearn.notifications.web;

public record VapidKeyView(String publicKey) {}
```
`PushSubscriptionRequest.java` :
```java
package tn.elearn.notifications.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

/** endpoint : uniquement https (les services push des navigateurs), pour ne jamais appeler une adresse interne. */
public record PushSubscriptionRequest(
        @NotBlank @Size(max = 1000) @Pattern(regexp = "^https://\\S+$") String endpoint,
        @NotBlank @Size(max = 200) String p256dh,
        @NotBlank @Size(max = 100) String auth,
        @Schema(nullable = true) @Size(max = 300) String userAgent) {}
```
`PushController.java` :
```java
package tn.elearn.notifications.web;

import jakarta.validation.Valid;
import java.time.Clock;
import org.springframework.http.HttpStatus;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.notifications.internal.PushProperties;
import tn.elearn.notifications.internal.PushSubscriptionEntity;
import tn.elearn.notifications.internal.PushSubscriptionRepository;

@RestController
@RequestMapping("/api/push")
class PushController {

    private final CurrentUserProvider currentUser;
    private final PushSubscriptionRepository subscriptions;
    private final PushProperties props;
    private final Clock clock;

    PushController(CurrentUserProvider currentUser, PushSubscriptionRepository subscriptions, PushProperties props, Clock clock) {
        this.currentUser = currentUser;
        this.subscriptions = subscriptions;
        this.props = props;
        this.clock = clock;
    }

    @GetMapping("/vapid-key")
    VapidKeyView getVapidKey() {
        currentUser.get();
        return new VapidKeyView(props.publicKey());
    }

    @PostMapping("/subscriptions")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    void subscribePush(@Valid @RequestBody PushSubscriptionRequest request) {
        CurrentUser user = currentUser.get();
        subscriptions.findByEndpoint(request.endpoint()).ifPresentOrElse(
                s -> s.update(user.id(), request.p256dh(), request.auth(), request.userAgent()),
                () -> subscriptions.save(new PushSubscriptionEntity(user.id(), request.endpoint(), request.p256dh(), request.auth(),
                        request.userAgent(), clock.instant())));
    }

    @DeleteMapping("/subscriptions")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    @Transactional
    void unsubscribePush(@RequestParam String endpoint) {
        CurrentUser user = currentUser.get();
        subscriptions.findByEndpoint(endpoint).filter(s -> s.getUserId().equals(user.id())).ifPresent(subscriptions::delete);
    }
}
```

- [ ] **Step 7: Lancer les tests**

Run: `./mvnw -q test -Dtest='PushSubscriptionTest,PushNotifierTest,LiveDependenciesSmokeTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `V13__push_subscriptions.sql`, `notifications/push/{package-info,PushSender,PushEndpoint,PushResult,PushKind,PushMessage,PushNotifier}.java`, `notifications/internal/{PushProperties,PushSubscriptionEntity,PushSubscriptionRepository,VapidPushSender,PushTexts}.java`, `notifications/web/{PushController,VapidKeyView,PushSubscriptionRequest}.java`, tests `RecordingPushSender`, `TestPush`, `PushSubscriptionTest`, `PushNotifierTest`. Modifié : `TestSupportConfig.java`.

---
## Task 19: Backend — notifications des séances (rappels 30 min et au début, parents des absents, résumé disponible)

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/{AfterCommit,LiveNotifications}.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/{LiveSessionRepository,LiveScheduler,AttendanceService,SummaryService}.java`
- Test: `elearn-backend/src/test/java/tn/elearn/live/LiveNotificationsTest.java`

**Interfaces:**
- Consumes: `PushNotifier.notify`, `PushMessage`, `PushKind` (interface nommée `push`), `GroupDirectory.activeMemberIds`, `ParentLinks.activeParentsOf`, `UserDirectory.displayNames`, `RecordingPushSender`, `TestPush`, `TestWebhooks`.
- Produces:
  - `LiveSessionRepository` : `dueReminder30(Instant now, Instant limit)`, `dueReminderStart(Instant since, Instant now)`, `claimReminder30(UUID, Instant) : int`, `claimReminderStart(UUID, Instant) : int`.
  - `AfterCommit.run(Runnable)` : exécute après le commit de la transaction courante (ou tout de suite hors transaction).
  - `LiveNotifications` : `reminder30(LiveSessionEntity)` (membres + prof, url `/sessions/{id}`), `starting(LiveSessionEntity)` (membres, url `/sessions/{id}/lobby`), `absentParents(LiveSessionEntity, List<String> absentStudentIds)` (url `/sessions/{id}`, tag `<id>:<élève>`), `summary(LiveSessionEntity)` (membres, url `/sessions/{id}/ended`). Tag par défaut : id de la séance.
  - `LiveScheduler.tick()` : rappels (si `reminders_enabled`) avant le traitement des séances en direct ; « la séance commence » envoyé entre `starts_at` et `starts_at + 10 min`.
  - Validation de présence : push aux parents des élèves `ABSENT` (jamais `EXCUSED`) à la première validation avec `notifyParents=true`. Premier résumé : push « Résumé disponible ».

- [ ] **Step 1: Écrire le test qui échoue**

`src/test/java/tn/elearn/live/LiveNotificationsTest.java` :
```java
package tn.elearn.live;

import com.fasterxml.jackson.databind.JsonNode;
import java.time.Duration;
import java.time.Instant;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.MediaType;
import tn.elearn.IntegrationTest;
import tn.elearn.MutableClock;
import tn.elearn.TestJwt;
import tn.elearn.TestUsers;
import tn.elearn.groups.TestGroups;
import tn.elearn.identity.ConsentChannel;
import tn.elearn.identity.ParentLinks;
import tn.elearn.live.internal.LiveScheduler;
import tn.elearn.notifications.push.RecordingPushSender;
import tn.elearn.notifications.push.TestPush;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class LiveNotificationsTest extends IntegrationTest {

    static final Instant STARTS = Instant.parse("2026-10-06T17:00:00Z");

    @Autowired MutableClock clock;
    @Autowired LiveScheduler scheduler;
    @Autowired RecordingPushSender sender;
    @Autowired ParentLinks parentLinks;

    TestLive.Fixture f;
    String id, studentPush, teacherPush;

    @BeforeEach
    void setUp() throws Exception {
        clock.set(TestLive.MONDAY_8H);
        f = TestLive.groupWithStudent(mvc, json);
        id = TestLive.createOneOff(mvc, json, f.teacher(), f.groupId(), STARTS);
        studentPush = TestPush.subscribe(mvc, f.student());
        teacherPush = TestPush.subscribe(mvc, f.teacher());
    }

    @AfterEach
    void unfreeze() {
        clock.reset();
    }

    @Test
    void remindsThirtyMinutesBeforeAndAtTheStartOnce() throws Exception {
        tickAt(-31);
        assertThat(sender.payloadsFor(studentPush)).isEmpty();
        tickAt(-30);
        tickAt(-29);
        assertThat(sender.payloadsFor(studentPush)).hasSize(1);
        assertThat(sender.payloadsFor(teacherPush)).hasSize(1);
        assertThat(notification(studentPush, 0).get("title").asText()).isEqualTo("Maths commence dans 30 min");
        tickAt(0);
        tickAt(1);
        assertThat(sender.payloadsFor(studentPush)).hasSize(2);
        assertThat(sender.payloadsFor(teacherPush)).hasSize(1);
        JsonNode starting = notification(studentPush, 1);
        assertThat(starting.get("title").asText()).isEqualTo("Maths commence");
        assertThat(starting.at("/data/url").asText()).isEqualTo("/sessions/" + id + "/lobby");
        assertThat(starting.get("tag").asText()).isEqualTo(id);
    }

    @Test
    void noReminderWhenDisabledNorForALateFirstTick() throws Exception {
        String quiet = TestLive.create(mvc, json, f.teacher(), TestLive.oneOffBody(f.groupId(), STARTS.plus(Duration.ofHours(2)))
                .replace("\"remindersEnabled\":true", "\"remindersEnabled\":false")).get(0).get("id").asText();
        // 18:11 : la séance de 18:00 a dépassé sa fenêtre de 10 min ; 19:59 : la séance silencieuse de 20:00 a ses rappels coupés
        clock.set(STARTS.plus(Duration.ofMinutes(11)));
        scheduler.tick();
        clock.set(STARTS.plus(Duration.ofMinutes(119)));
        scheduler.tick();
        assertThat(sender.payloadsFor(studentPush)).noneMatch(p -> p.contains(quiet));
        assertThat(sender.payloadsFor(studentPush)).isEmpty();
    }

    @Test
    void notifiesParentsOfAbsentStudentsOnceButNeverExcusedOnes() throws Exception {
        String excused = TestUsers.student(mvc);
        TestGroups.join(mvc, excused, TestGroups.shortCode(mvc, json, f.teacher(), f.groupId()), null).andExpect(status().isOk());
        String absentParent = TestUsers.parent(mvc);
        String excusedParent = TestUsers.parent(mvc);
        parentLinks.link(absentParent, f.student(), ConsentChannel.CODE);
        parentLinks.link(excusedParent, excused, ConsentChannel.CODE);
        String absentParentPush = TestPush.subscribe(mvc, absentParent);
        String excusedParentPush = TestPush.subscribe(mvc, excusedParent);
        mvc.perform(post("/api/live/sessions/" + id + "/absence-notice").with(TestJwt.user(excusedParent, "P"))
                .contentType(MediaType.APPLICATION_JSON).content("{\"childId\":\"" + excused + "\",\"reason\":null}")).andExpect(status().isOk());
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        clock.set(STARTS.plus(Duration.ofMinutes(30)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());

        validate(true);
        validate(true);
        assertThat(sender.payloadsFor(absentParentPush)).hasSize(1);
        assertThat(notification(absentParentPush, 0).get("body").asText()).contains("Maths");
        assertThat(sender.payloadsFor(excusedParentPush)).isEmpty();
    }

    @Test
    void announcesTheFirstSummaryToMembers() throws Exception {
        clock.set(STARTS);
        mvc.perform(post("/api/live/sessions/" + id + "/start").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        clock.set(STARTS.plus(Duration.ofMinutes(30)));
        mvc.perform(post("/api/live/sessions/" + id + "/end").with(TestJwt.user(f.teacher(), "T"))).andExpect(status().isOk());
        int before = sender.payloadsFor(studentPush).size();
        for (int i = 0; i < 2; i++) {
            mvc.perform(put("/api/live/sessions/" + id + "/summary").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                    .content("{\"homework\":\"Ex 4\",\"materialFileId\":null}")).andExpect(status().isOk());
        }
        assertThat(sender.payloadsFor(studentPush)).hasSize(before + 1);
        JsonNode summary = notification(studentPush, before);
        assertThat(summary.get("title").asText()).isEqualTo("Résumé disponible : Maths");
        assertThat(summary.at("/data/url").asText()).isEqualTo("/sessions/" + id + "/ended");
    }

    private void tickAt(int minutesFromStart) {
        clock.set(STARTS.plus(Duration.ofMinutes(minutesFromStart)));
        scheduler.tick();
    }

    private void validate(boolean notify) throws Exception {
        mvc.perform(put("/api/live/sessions/" + id + "/attendance").with(TestJwt.user(f.teacher(), "T")).contentType(MediaType.APPLICATION_JSON)
                .content("{\"entries\":[],\"validate\":true,\"notifyParents\":" + notify + "}")).andExpect(status().isOk());
    }

    private JsonNode notification(String endpoint, int index) throws Exception {
        return json.readTree(sender.payloadsFor(endpoint).get(index)).get("notification");
    }
}
```
- [ ] **Step 2: Lancer le test pour constater l'échec**

Run: `./mvnw -q test -Dtest=LiveNotificationsTest`
Expected: FAIL (aucune notification envoyée).

- [ ] **Step 3: Ajouter les requêtes de rappel**

Dans `LiveSessionRepository.java` :
```java
    @Query("""
            select s from LiveSessionEntity s where s.status = tn.elearn.live.SessionStatus.SCHEDULED and s.remindersEnabled = true
              and s.reminder30SentAt is null and s.startsAt > :now and s.startsAt <= :limit""")
    List<LiveSessionEntity> dueReminder30(Instant now, Instant limit);

    @Query("""
            select s from LiveSessionEntity s
            where s.status in (tn.elearn.live.SessionStatus.SCHEDULED, tn.elearn.live.SessionStatus.LIVE) and s.remindersEnabled = true
              and s.reminderStartSentAt is null and s.startsAt <= :now and s.startsAt > :since""")
    List<LiveSessionEntity> dueReminderStart(Instant since, Instant now);

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Transactional
    @Query("update LiveSessionEntity s set s.reminder30SentAt = :now where s.id = :id and s.reminder30SentAt is null")
    int claimReminder30(UUID id, Instant now);

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Transactional
    @Query("update LiveSessionEntity s set s.reminderStartSentAt = :now where s.id = :id and s.reminderStartSentAt is null")
    int claimReminderStart(UUID id, Instant now);
```

- [ ] **Step 4: Écrire `AfterCommit` et `LiveNotifications`**

`AfterCommit.java` :
```java
package tn.elearn.live.internal;

import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

/** Les notifications ne partent qu'une fois l'état enregistré (jamais pour une transaction annulée). */
final class AfterCommit {

    private AfterCommit() {}

    static void run(Runnable action) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) {
            action.run();
            return;
        }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                action.run();
            }
        });
    }
}
```
`LiveNotifications.java` :
```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.LocalTime;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.springframework.stereotype.Component;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.UserDirectory;
import tn.elearn.notifications.push.PushKind;
import tn.elearn.notifications.push.PushMessage;
import tn.elearn.notifications.push.PushNotifier;

@Component
public class LiveNotifications {

    private final PushNotifier push;
    private final GroupDirectory groups;
    private final ParentLinks parentLinks;
    private final UserDirectory directory;
    private final Clock clock;

    LiveNotifications(PushNotifier push, GroupDirectory groups, ParentLinks parentLinks, UserDirectory directory, Clock clock) {
        this.push = push;
        this.groups = groups;
        this.parentLinks = parentLinks;
        this.directory = directory;
        this.clock = clock;
    }

    public void reminder30(LiveSessionEntity s) {
        List<String> audience = new ArrayList<>(groups.activeMemberIds(s.getGroupId()));
        audience.add(s.getTeacherId());
        push.notify(audience, new PushMessage(PushKind.LIVE_REMINDER_30, params(s), "/sessions/" + s.getId(), s.getId().toString()));
    }

    public void starting(LiveSessionEntity s) {
        push.notify(groups.activeMemberIds(s.getGroupId()),
                new PushMessage(PushKind.LIVE_STARTING, params(s), "/sessions/" + s.getId() + "/lobby", s.getId().toString()));
    }

    public void summary(LiveSessionEntity s) {
        push.notify(groups.activeMemberIds(s.getGroupId()),
                new PushMessage(PushKind.LIVE_SUMMARY, params(s), "/sessions/" + s.getId() + "/ended", s.getId().toString()));
    }

    public void absentParents(LiveSessionEntity s, List<String> absentStudentIds) {
        Map<String, String> names = directory.displayNames(absentStudentIds);
        for (String student : absentStudentIds) {
            Map<String, String> params = params(s);
            params.put("child", names.getOrDefault(student, ""));
            push.notify(parentLinks.activeParentsOf(student),
                    new PushMessage(PushKind.LIVE_ABSENT, params, "/sessions/" + s.getId(), s.getId() + ":" + student));
        }
    }

    private Map<String, String> params(LiveSessionEntity s) {
        Map<String, String> p = new HashMap<>();
        p.put("title", s.getTitle());
        p.put("teacher", directory.displayNames(List.of(s.getTeacherId())).getOrDefault(s.getTeacherId(), ""));
        p.put("time", LocalTime.ofInstant(s.getStartsAt(), clock.getZone()).toString());
        return p;
    }
}
```

- [ ] **Step 5: Brancher le planificateur, la présence et le résumé**

Dans `LiveScheduler.java` : ajouter le champ et le paramètre de constructeur `LiveNotifications notifications`, la constante `private static final Duration START_WINDOW = Duration.ofMinutes(10);` et `private static final Duration REMINDER_BEFORE = Duration.ofMinutes(30);` (import `java.time.Duration`), puis au début de `tick()`, juste après `Instant now = clock.instant();` :
```java
        for (LiveSessionEntity s : sessions.dueReminder30(now, now.plus(REMINDER_BEFORE))) {
            if (sessions.claimReminder30(s.getId(), now) == 1) safely(() -> notifications.reminder30(s), s);
        }
        for (LiveSessionEntity s : sessions.dueReminderStart(now.minus(START_WINDOW), now)) {
            if (sessions.claimReminderStart(s.getId(), now) == 1) safely(() -> notifications.starting(s), s);
        }
```
et la méthode :
```java
    private void safely(Runnable action, LiveSessionEntity s) {
        try {
            action.run();
        } catch (RuntimeException e) {
            log.warn("Reminder failed for session {}", s.getId(), e);
        }
    }
```
Dans `AttendanceService.java` : ajouter le champ et le paramètre de constructeur `LiveNotifications notifications`, puis remplacer le bloc `if (request.validate()) { … }` par :
```java
        if (request.validate()) {
            boolean firstValidation = s.getAttendanceValidatedAt() == null;
            s.validateAttendance(now);
            if (s.getMode() == SessionMode.IN_PERSON && s.getStatus() == SessionStatus.SCHEDULED) s.closeInPerson(now);
            if (firstValidation && request.notifyParents()) {
                List<String> absent = rows.values().stream()
                        .filter(a -> a.getFinalStatus() == tn.elearn.live.AttendanceStatus.ABSENT)
                        .map(AttendanceEntity::getStudentId).toList();
                if (!absent.isEmpty()) AfterCommit.run(() -> notifications.absentParents(s, absent));
            }
        }
```
Dans `SummaryService.java` : ajouter le champ et le paramètre de constructeur `LiveNotifications notifications`, puis remplacer `if (s.getSummarySentAt() == null) s.markSummarySent(now);` par :
```java
        if (s.getSummarySentAt() == null) {
            s.markSummarySent(now);
            AfterCommit.run(() -> notifications.summary(s));
        }
```

- [ ] **Step 6: Lancer les tests**

Run: `./mvnw -q test -Dtest='LiveNotificationsTest,SchedulerTest,AttendanceTest,SummaryTest,ModularityTests'`
Expected: PASS.

- [ ] **Step 7: Lancer toute la suite backend et exporter le contrat**

Run: `./mvnw -q test`
Expected: PASS ; `openapi/openapi.json` contient `/api/push/vapid-key`, `/api/push/subscriptions`, `VapidKeyView`, `PushSubscriptionRequest`.

- [ ] **Step 8: Point de contrôle (pas de commit)**

Fichiers créés : `live/internal/{AfterCommit,LiveNotifications}.java`, test `LiveNotificationsTest`. Modifiés : `LiveSessionRepository.java`, `LiveScheduler.java`, `AttendanceService.java`, `SummaryService.java`, `openapi/openapi.json`.

---
## Task 20: Frontend — Web Push (`SwPush`), « Activer les rappels », clic de notification, bandeau d'indisponibilité

**Files:**
- Modify: `elearn-frontend/api/openapi.json`, `src/app/core/api/schema.d.ts` (régénérés), `src/app/core/api/api.types.ts`
- Create: `elearn-frontend/src/app/core/push/push.service.ts`, `push.service.spec.ts`
- Create: `elearn-frontend/src/app/core/push/push-toggle.component.ts`, `push-toggle.component.spec.ts`
- Modify: `elearn-frontend/src/app/app.ts` (écoute des clics de notification)
- Modify: `elearn-frontend/src/app/features/live/agenda.page.ts`, `agenda.page.spec.ts`
- Modify: `elearn-frontend/src/app/features/profile/profile.page.ts`, `profile.page.spec.ts`

**Interfaces:**
- Consumes: `GET /api/push/vapid-key`, `POST|DELETE /api/push/subscriptions` (tâche 18) ; `SwPush` (`@angular/service-worker`, déjà fourni par `provideServiceWorker` dans `app.config.ts`, actif hors mode dev) ; charge utile `ngsw` produite par `PushTexts` (le service worker Angular gère seul `notificationclick` grâce à `data.onActionClick.default = navigateLastFocusedOrOpen`).
- Produces:
  - Types `VapidKeyView`, `PushSubscriptionRequest`.
  - `PushService` (`providedIn: 'root'`) : `state: Signal<PushState>` avec `PushState = 'unsupported' | 'denied' | 'default' | 'subscribed' | 'error'`, `refresh(): Promise<void>`, `enable(): Promise<void>`, `listenToClicks(): void` (navigation interne vers `notification.data.url` quand l'application est déjà ouverte), `safeInternalUrl(url: unknown): string | null`.
  - `<app-push-toggle>` (testids `push-enable`, `push-on`, `push-unavailable`, `push-error`), affiché en haut de l'agenda et dans le profil.

- [ ] **Step 1: Régénérer le contrat et ajouter les types**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types
```
Ajouter à `api.types.ts` :
```ts
export type VapidKeyView = Schemas['VapidKeyView'];
export type PushSubscriptionRequest = Schemas['PushSubscriptionRequest'];
```

- [ ] **Step 2: Écrire les tests qui échouent**

`src/app/core/push/push.service.spec.ts` :
```ts
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { provideRouter, Router } from '@angular/router';
import { SwPush } from '@angular/service-worker';
import { of, Subject } from 'rxjs';
import { PushService, safeInternalUrl } from './push.service';

describe('PushService', () => {
  const clicks = new Subject<{ action: string; notification: NotificationOptions & { title: string } }>();
  let swPush: { isEnabled: boolean; subscription: ReturnType<typeof of>; requestSubscription: ReturnType<typeof vi.fn>; notificationClicks: Subject<unknown> };
  let http: HttpTestingController;

  function setUp(isEnabled: boolean, permission: NotificationPermission) {
    vi.stubGlobal('Notification', { permission });
    swPush = {
      isEnabled,
      subscription: of(null),
      requestSubscription: vi.fn().mockResolvedValue({
        toJSON: () => ({ endpoint: 'https://fcm.googleapis.com/x', keys: { p256dh: 'BKey', auth: 'auth' } }),
      }),
      notificationClicks: clicks,
    };
    TestBed.configureTestingModule({
      providers: [provideHttpClient(), provideHttpClientTesting(), provideRouter([]), { provide: SwPush, useValue: swPush }],
    });
    http = TestBed.inject(HttpTestingController);
    return TestBed.inject(PushService);
  }

  afterEach(() => vi.unstubAllGlobals());

  it('is unsupported without a service worker (dev, iOS without the installed app)', async () => {
    const push = setUp(false, 'default');
    await push.refresh();
    expect(push.state()).toBe('unsupported');
  });

  it('reports a denied permission', async () => {
    const push = setUp(true, 'denied');
    await push.refresh();
    expect(push.state()).toBe('denied');
  });

  it('subscribes with the server VAPID key', async () => {
    const push = setUp(true, 'default');
    const done = push.enable();
    http.expectOne('http://localhost:8080/api/push/vapid-key').flush({ publicKey: 'BPub' });
    await vi.waitFor(() => expect(swPush.requestSubscription).toHaveBeenCalledWith({ serverPublicKey: 'BPub' }));
    const save = await vi.waitFor(() => http.expectOne('http://localhost:8080/api/push/subscriptions'));
    expect(save.request.body).toEqual(expect.objectContaining({ endpoint: 'https://fcm.googleapis.com/x', p256dh: 'BKey', auth: 'auth' }));
    save.flush(null);
    await done;
    expect(push.state()).toBe('subscribed');
  });

  it('opens internal links of clicked notifications only', () => {
    const push = setUp(true, 'granted');
    const router = TestBed.inject(Router);
    const navigate = vi.spyOn(router, 'navigateByUrl').mockResolvedValue(true);
    push.listenToClicks();
    clicks.next({ action: '', notification: { title: 't', data: { url: '/sessions/s1/lobby' } } });
    clicks.next({ action: '', notification: { title: 't', data: { url: 'https://evil.example' } } });
    expect(navigate).toHaveBeenCalledTimes(1);
    expect(navigate).toHaveBeenCalledWith('/sessions/s1/lobby');
    expect(safeInternalUrl('//evil.example')).toBeNull();
  });
});
```
`src/app/core/push/push-toggle.component.spec.ts` :
```ts
import { signal } from '@angular/core';
import { TestBed } from '@angular/core/testing';
import { all, click, el, settle } from '../../../testing/dom';
import { translocoTesting } from '../../../testing/transloco-testing';
import { PushState, PushService } from './push.service';
import { PushToggleComponent } from './push-toggle.component';

describe('PushToggleComponent', () => {
  const state = signal<PushState>('default');
  const push = { state, refresh: vi.fn(async () => undefined), enable: vi.fn(async () => undefined) };

  beforeEach(async () => {
    state.set('default');
    await TestBed.configureTestingModule({ imports: [PushToggleComponent, translocoTesting()], providers: [{ provide: PushService, useValue: push }] }).compileComponents();
  });

  it('asks for permission only on an explicit click', async () => {
    const fixture = TestBed.createComponent(PushToggleComponent);
    await settle(fixture);
    expect(push.refresh).toHaveBeenCalled();
    expect(push.enable).not.toHaveBeenCalled();
    click(fixture, '[data-testid=push-enable]');
    expect(push.enable).toHaveBeenCalled();
  });

  it('explains why reminders are unavailable', async () => {
    state.set('unsupported');
    const fixture = TestBed.createComponent(PushToggleComponent);
    await settle(fixture);
    expect(el(fixture, '[data-testid=push-unavailable]').textContent).toContain('live.agenda.pushUnsupported');
    expect(all(fixture, '[data-testid=push-enable]')).toHaveLength(0);
    state.set('denied');
    await settle(fixture);
    expect(el(fixture, '[data-testid=push-unavailable]').textContent).toContain('live.agenda.pushDenied');
  });
});
```
Dans `agenda.page.spec.ts` et `profile.page.spec.ts`, ajouter aux `providers` :
```ts
        { provide: PushService, useValue: { state: signal('default'), refresh: vi.fn(async () => undefined), enable: vi.fn() } },
```
(import `PushService` depuis `../../core/push/push.service`, `signal` depuis `@angular/core` s'il manque).

- [ ] **Step 3: Lancer les tests pour constater l'échec**

Run: `npx ng test --watch=false`
Expected: FAIL (`./push.service`, `./push-toggle.component` introuvables).

- [ ] **Step 4: Écrire `PushService`**

`src/app/core/push/push.service.ts` :
```ts
import { HttpClient } from '@angular/common/http';
import { inject, Injectable, signal } from '@angular/core';
import { Router } from '@angular/router';
import { SwPush } from '@angular/service-worker';
import { firstValueFrom } from 'rxjs';
import { environment } from '../../../environments/environment';
import { PushSubscriptionRequest, VapidKeyView } from '../api/api.types';

export type PushState = 'unsupported' | 'denied' | 'default' | 'subscribed' | 'error';

/** Chemin interne uniquement (« /… », jamais « //… » ni une URL absolue). */
export function safeInternalUrl(url: unknown): string | null {
  return typeof url === 'string' && url.startsWith('/') && !url.startsWith('//') ? url : null;
}

/**
 * Rappels Web Push. La permission n'est demandée que sur action explicite (spec §8).
 * Sans service worker (mode dev, iPhone sans application installée) : « unsupported », le bandeau « En direct » prend le relais.
 */
@Injectable({ providedIn: 'root' })
export class PushService {
  private readonly swPush = inject(SwPush);
  private readonly http = inject(HttpClient);
  private readonly router = inject(Router);
  private readonly base = `${environment.apiUrl}/api/push`;
  private listening = false;

  readonly state = signal<PushState>('default');

  async refresh(): Promise<void> {
    if (!this.swPush.isEnabled || typeof Notification === 'undefined') {
      this.state.set('unsupported');
      return;
    }
    if (Notification.permission === 'denied') {
      this.state.set('denied');
      return;
    }
    const subscription = await firstValueFrom(this.swPush.subscription);
    this.state.set(subscription ? 'subscribed' : 'default');
  }

  async enable(): Promise<void> {
    if (!this.swPush.isEnabled || typeof Notification === 'undefined') {
      this.state.set('unsupported');
      return;
    }
    try {
      const key = await firstValueFrom(this.http.get<VapidKeyView>(`${this.base}/vapid-key`));
      const subscription = await this.swPush.requestSubscription({ serverPublicKey: key.publicKey });
      const json = subscription.toJSON();
      const body: PushSubscriptionRequest = {
        endpoint: json.endpoint ?? '',
        p256dh: json.keys?.['p256dh'] ?? '',
        auth: json.keys?.['auth'] ?? '',
        userAgent: navigator.userAgent.slice(0, 300),
      };
      await firstValueFrom(this.http.post<void>(`${this.base}/subscriptions`, body));
      this.state.set('subscribed');
    } catch {
      this.state.set(typeof Notification !== 'undefined' && Notification.permission === 'denied' ? 'denied' : 'error');
    }
  }

  /** Application déjà ouverte : le clic sur la notification navigue dans l'application (le service worker la met au premier plan). */
  listenToClicks(): void {
    if (this.listening || !this.swPush.isEnabled) return;
    this.listening = true;
    this.swPush.notificationClicks.subscribe(({ notification }) => {
      const url = safeInternalUrl((notification.data as { url?: unknown } | undefined)?.url);
      if (url) void this.router.navigateByUrl(url);
    });
  }
}
```

- [ ] **Step 5: Écrire le bouton et le bandeau**

`src/app/core/push/push-toggle.component.ts` :
```ts
import { ChangeDetectionStrategy, Component, inject } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { PushService } from './push.service';

@Component({
  selector: 'app-push-toggle',
  imports: [TranslocoPipe, ButtonComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @switch (push.state()) {
      @case ('subscribed') {
        <p class="flex items-center gap-2 text-small font-semibold text-success-ink" data-testid="push-on">
          <app-icon name="bell-ring" [size]="18" /> {{ 'live.agenda.pushOn' | transloco }}
        </p>
      }
      @case ('unsupported') {
        <p role="status" class="flex items-start gap-2 rounded-2xl bg-canvas p-3 text-small text-ink-2" data-testid="push-unavailable">
          <app-icon name="info" [size]="18" /> {{ 'live.agenda.pushUnsupported' | transloco }}
        </p>
      }
      @case ('denied') {
        <p role="status" class="flex items-start gap-2 rounded-2xl bg-canvas p-3 text-small text-ink-2" data-testid="push-unavailable">
          <app-icon name="info" [size]="18" /> {{ 'live.agenda.pushDenied' | transloco }}
        </p>
      }
      @default {
        <div class="flex flex-wrap items-center gap-2">
          <button type="button" appBtn variant="secondary" size="sm" data-testid="push-enable" (click)="push.enable()">
            <app-icon name="bell" [size]="18" /> {{ 'live.agenda.pushEnable' | transloco }}
          </button>
          @if (push.state() === 'error') {
            <p role="alert" class="text-small font-semibold text-danger" data-testid="push-error">{{ 'live.agenda.pushError' | transloco }}</p>
          }
        </div>
      }
    }
  `,
})
export class PushToggleComponent {
  protected readonly push = inject(PushService);

  constructor() {
    void this.push.refresh();
  }
}
```

- [ ] **Step 6: Brancher l'agenda, le profil et la coquille**

Dans `agenda.page.ts` : ajouter `PushToggleComponent` (import `../../core/push/push-toggle.component`) aux `imports` et insérer `<app-push-toggle />` juste après la balise fermante `</header>` du gabarit.
Dans `profile.page.ts` : ajouter `PushToggleComponent` aux `imports` et insérer `<app-push-toggle />` juste avant la balise `<form …>`.
Dans `app.ts` : injecter `private readonly push = inject(PushService);` (import `./core/push/push.service`) et ajouter en fin de constructeur `this.push.listenToClicks();`. Dans `app.spec.ts`, ajouter au tableau `providers` du `TestBed` (ligne 41) `{ provide: SwPush, useValue: { isEnabled: false } }` (import `SwPush` depuis `@angular/service-worker`) : sans `provideServiceWorker`, `SwPush` n'est pas injectable dans les tests.

- [ ] **Step 7: Lancer les tests et les deux builds**

Run: `npx ng test --watch=false && npx ng build`
Expected: PASS ; `dist/elearn-frontend/browser/ngsw-worker.js` et `ngsw.json` présents (build de production, service worker actif).

- [ ] **Step 8: Vérification manuelle d'un vrai push (production locale)**

Lancer `npx ng serve --configuration production` (le service worker n'est actif qu'en production). Dans Chromium, se connecter comme élève, ouvrir l'agenda, cliquer « Activer les rappels » et accepter ; planifier côté prof une séance dans 31 min avec rappels ; attendre le passage du planificateur : la notification « … commence dans 30 min » s'affiche ; un clic ouvre `/sessions/<id>`.

- [ ] **Step 9: Point de contrôle (pas de commit)**

Fichiers créés : `core/push/{push.service.ts,push.service.spec.ts,push-toggle.component.ts,push-toggle.component.spec.ts}`. Modifiés : `api/openapi.json`, `schema.d.ts`, `api.types.ts`, `app.ts`, `app.spec.ts`, `features/live/agenda.page.ts`, `agenda.page.spec.ts`, `features/profile/profile.page.ts`, `profile.page.spec.ts`.

---
## Task 21: Bout en bout — 4 parcours de séance (Playwright, vrai LiveKit) et captures d'écran

**Files:**
- Create: `elearn-frontend/e2e/live-helpers.ts`
- Create: `elearn-frontend/e2e/live.spec.ts`
- Modify: `elearn-frontend/e2e/screenshots.spec.ts`

**Interfaces:**
- Consumes: helpers du socle (`e2e/helpers.ts` : `uniqueUser`, `startFromHome`, `registerOnKeycloak`, `onboard`) ; tous les `data-testid` des tâches 6 à 20 ; pile complète (infra avec LiveKit et MinIO, backend :8080, frontend :4200).
- Produces:
  - `live-helpers.ts` : `MEDIA_ARGS`, `tunisSlot(minutesAhead): { date, time }` (arrondi aux 5 min supérieures, heure de Tunis), `tunisToday(): string`, `addDaysIso(date, n)`, `newLivePage(browser): Promise<Page>`, `teacherWithGroup(browser, groupName): Promise<{ page, code }>`, `studentInGroup(browser, code): Promise<Page>`, `planOneOff(page, groupName, title, slot): Promise<string>` (id de séance), `planWeekly(page, groupName, title, time, until)`, `openSession(page, date, title): Promise<string>`.
  - `live.spec.ts` : 4 tests en série (spec §12).
  - `screenshots.spec.ts` : test « passe visuelle séances live » (captures `screenshots/3x-*.{fr,ar}.{mobile,desktop}.png`).

- [ ] **Step 1: Écrire les helpers**

`e2e/live-helpers.ts` :
```ts
import { Browser, expect, Page } from '@playwright/test';
import { onboard, registerOnKeycloak, startFromHome, uniqueUser } from './helpers';

/** Caméra et micro simulés, sans fenêtre d'autorisation. */
export const MEDIA_ARGS = ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream'];

const TUNIS_PARTS = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Africa/Tunis', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
});

function parts(at: Date): Record<string, string> {
  return Object.fromEntries(TUNIS_PARTS.formatToParts(at).map((p) => [p.type, p.value]));
}

/** Créneau à Tunis dans `minutesAhead` minutes, arrondi aux 5 minutes supérieures (au plus +5 min). */
export function tunisSlot(minutesAhead: number): { date: string; time: string } {
  const at = new Date(Math.ceil((Date.now() + minutesAhead * 60_000) / 300_000) * 300_000);
  const p = parts(at);
  return { date: `${p['year']}-${p['month']}-${p['day']}`, time: `${p['hour']}:${p['minute']}` };
}

export function tunisToday(): string {
  const p = parts(new Date());
  return `${p['year']}-${p['month']}-${p['day']}`;
}

export function addDaysIso(date: string, n: number): string {
  const [y, m, d] = date.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d + n, 12)).toISOString().slice(0, 10);
}

export async function newLivePage(browser: Browser): Promise<Page> {
  const context = await browser.newContext({
    timezoneId: 'Africa/Tunis', locale: 'fr-FR', viewport: { width: 1280, height: 800 }, permissions: ['camera', 'microphone'],
  });
  return context.newPage();
}

/** Un prof inscrit avec un groupe ; renvoie son code d'invitation. */
export async function teacherWithGroup(browser: Browser, groupName: string): Promise<{ page: Page; code: string }> {
  const page = await newLivePage(browser);
  await startFromHome(page, 'TEACHER');
  await registerOnKeycloak(page, uniqueUser('proflive'));
  await onboard(page, 'TEACHER');
  await page.waitForURL('**/teacher');
  await page.getByTestId('new-group').click();
  await page.getByTestId('group-name').fill(groupName);
  await page.getByTestId('group-subject').fill('Physique');
  await page.getByTestId('group-submit').click();
  const code = (await page.getByTestId('created-code').textContent())!.trim();
  await page.getByTestId('created-back').click();
  return { page, code };
}

/** Un élève de 16 ans qui rejoint le groupe par son code. */
export async function studentInGroup(browser: Browser, code: string): Promise<Page> {
  const page = await newLivePage(browser);
  await page.goto(`/join/${code}`);
  await page.getByTestId('join-register').click();
  await registerOnKeycloak(page, uniqueUser('elevelive'));
  await page.waitForURL(`**/join/${code}`);
  await page.getByTestId('join-complete-profile').click();
  await onboard(page, 'STUDENT', new Date().getFullYear() - 16);
  await page.waitForURL(`**/join/${code}`);
  await page.getByTestId('join-as-student').click();
  await expect(page.getByTestId('join-result')).toBeVisible();
  return page;
}

async function fillCommon(page: Page, groupName: string, title: string): Promise<void> {
  await page.goto('/agenda/new');
  await page.locator('[data-testid^="plan-group-"]').filter({ hasText: groupName }).click();
  await page.getByTestId('plan-title').fill(title);
}

/** Séance ponctuelle ; renvoie l'id lu dans l'URL du détail. */
export async function planOneOff(page: Page, groupName: string, title: string, slot: { date: string; time: string }): Promise<string> {
  await fillCommon(page, groupName, title);
  await page.getByTestId('plan-repeat-once').click();
  await page.getByTestId('plan-date').fill(slot.date);
  await page.getByTestId('plan-time').fill(slot.time);
  await page.getByTestId('plan-submit').click();
  await page.waitForURL('**/agenda?**');
  return openSession(page, slot.date, title);
}

/** Séance hebdomadaire le jour de la semaine d'aujourd'hui (présélectionné), jusqu'à `until`. */
export async function planWeekly(page: Page, groupName: string, title: string, time: string, until: string): Promise<void> {
  await fillCommon(page, groupName, title);
  await page.getByTestId('plan-repeat-weekly').click();
  await page.getByTestId('plan-time').fill(time);
  await page.getByTestId('plan-until').fill(until);
  await page.getByTestId('plan-submit').click();
  await page.waitForURL('**/agenda?**');
}

/** Ouvre la séance depuis l'agenda (grille du prof sur desktop ou liste) et renvoie son id. */
export async function openSession(page: Page, date: string, title: string): Promise<string> {
  await page.goto(`/agenda?date=${date}`);
  await page.locator('[data-testid=grid-block], [data-testid=agenda-open]').filter({ hasText: title }).first().click();
  await page.waitForURL(/\/sessions\/[0-9a-f-]{36}$/);
  return page.url().split('/').pop()!;
}
```

- [ ] **Step 2: Écrire les 4 parcours**

`e2e/live.spec.ts` :
```ts
import { expect, Page, test } from '@playwright/test';
import { onboard, registerOnKeycloak, startFromHome, uniqueUser } from './helpers';
import {
  addDaysIso, MEDIA_ARGS, newLivePage, openSession, planOneOff, planWeekly, studentInGroup, teacherWithGroup, tunisSlot, tunisToday,
} from './live-helpers';

test.use({ launchOptions: { args: MEDIA_ARGS } });

/**
 * Séances en direct (spec §12) sur la pile complète avec un vrai LiveKit.
 * À ne pas lancer entre 23:45 et 00:15 (heure de Tunis) : les créneaux « dans quelques minutes » changeraient de jour.
 */
test.describe.serial('Séances live — parcours principaux', () => {
  const GROUP = 'Physique 2e Live E2E';
  let teacher: Page;
  let student: Page;
  let code = '';
  let liveId = '';

  test('le prof planifie une séance récurrente et l’élève la voit dans son agenda', async ({ browser }) => {
    test.setTimeout(240_000);
    ({ page: teacher, code } = await teacherWithGroup(browser, GROUP));
    student = await studentInGroup(browser, code);
    const today = tunisToday();
    await planWeekly(teacher, GROUP, 'Révision hebdo', '08:00', addDaysIso(today, 21));
    await student.goto(`/agenda?date=${addDaysIso(today, 7)}`);
    await expect(student.getByTestId('agenda-row').filter({ hasText: 'Révision hebdo' })).toBeVisible();
  });

  test('l’élève attend, le prof démarre, chat et main levée', async () => {
    test.setTimeout(240_000);
    liveId = await planOneOff(teacher, GROUP, 'Direct E2E', tunisSlot(4));

    await student.goto(`/sessions/${liveId}/lobby`);
    await student.getByTestId('prejoin-join').click();
    await expect(student.getByTestId('live-waiting')).toBeVisible({ timeout: 30_000 });

    await teacher.goto(`/sessions/${liveId}/lobby`);
    await expect(teacher.getByTestId('lobby-waiting-count')).toContainText('1', { timeout: 30_000 });
    await teacher.getByTestId('lobby-start').click();
    await teacher.waitForURL(`**/sessions/${liveId}/live`);
    await expect(teacher.getByTestId('live-room')).toBeVisible({ timeout: 30_000 });
    await expect(student.getByTestId('live-room')).toBeVisible({ timeout: 30_000 });

    await student.getByTestId('ctl-chat').click();
    await student.getByTestId('chat-input').fill('Bonjour prof');
    await student.getByTestId('chat-send').click();
    await student.getByTestId('chat-close').click();
    await teacher.getByTestId('ctl-chat').click();
    await expect(teacher.getByTestId('chat-message').filter({ hasText: 'Bonjour prof' })).toBeVisible({ timeout: 15_000 });
    await teacher.getByTestId('chat-close').click();

    await student.getByTestId('ctl-hand').click();
    await expect(teacher.getByTestId('people-hand')).toBeVisible({ timeout: 15_000 });
  });

  test('le prof termine, corrige la présence, envoie le résumé ; l’élève voit sa présence et télécharge le support', async ({ request }) => {
    test.setTimeout(240_000);
    await teacher.getByTestId('ctl-end').click();
    await teacher.getByTestId('confirm-accept').click();
    await teacher.waitForURL(`**/sessions/${liveId}/summary`);

    await teacher.getByTestId('summary-check-attendance').click();
    await teacher.waitForURL(`**/sessions/${liveId}/attendance`);
    await teacher.getByTestId('att-row').first().getByTestId('att-status-PRESENT').click();
    await teacher.getByTestId('att-save').click();
    await teacher.waitForURL(`**/sessions/${liveId}/summary`);

    await teacher.getByTestId('summary-file').setInputFiles({
      name: 'support.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\n%%EOF\n'),
    });
    await expect(teacher.getByTestId('summary-material')).toContainText('support.pdf', { timeout: 30_000 });
    await teacher.getByTestId('summary-homework').fill('Exercices 4 à 7');
    await teacher.getByTestId('summary-send').click();
    await teacher.waitForURL('**/agenda');

    await student.goto(`/sessions/${liveId}/ended`);
    await expect(student.getByTestId('ended-status')).toContainText('À l’heure');
    await expect(student.getByTestId('ended-homework')).toContainText('Exercices 4 à 7');
    const popupPromise = student.waitForEvent('popup');
    await student.getByTestId('ended-download').click();
    const popup = await popupPromise;
    expect(popup.url()).toContain('localhost:9000/elearn/files/');
    expect((await request.get(popup.url())).ok()).toBe(true);
  });

  test('le parent prévient d’une absence et voit « Excusé » après la séance', async ({ browser }) => {
    test.setTimeout(300_000);
    const parent = await newLivePage(browser);
    await startFromHome(parent, 'PARENT');
    await registerOnKeycloak(parent, uniqueUser('parentlive'));
    await onboard(parent, 'PARENT');
    await parent.waitForURL('**/parent');
    await parent.getByTestId('add-child').click();
    await parent.getByTestId('child-name').fill('Yasmine');
    await parent.getByTestId('child-level').selectOption('BASIC_7');
    await parent.getByTestId('child-birthyear').fill(String(new Date().getFullYear() - 12));
    await parent.getByTestId('child-submit').click();
    await parent.getByTestId('credentials-ack').check();
    await parent.getByTestId('credentials-done').click();
    await parent.goto(`/join/${code}`);
    await parent.getByTestId('join-child-select').locator('app-radio-card').first().click();
    await parent.getByTestId('join-as-parent').click();
    await expect(parent.getByTestId('join-result')).toBeVisible();

    const slot = tunisSlot(9);
    const id = await planOneOff(teacher, GROUP, 'Absence E2E', slot);
    await parent.goto(`/agenda?date=${slot.date}`);
    await parent.getByTestId('agenda-open').filter({ hasText: 'Absence E2E' }).click();
    await parent.waitForURL(`**/sessions/${id}`);
    await parent.getByTestId('detail-excuse').click();
    await parent.getByTestId('excuse-reason').fill('Malade');
    await parent.getByTestId('excuse-submit').click();
    await expect(parent.getByTestId('detail-excused')).toBeVisible();

    await teacher.goto(`/sessions/${id}/lobby`);
    await teacher.getByTestId('lobby-start').click();
    await teacher.waitForURL(`**/sessions/${id}/live`);
    await expect(teacher.getByTestId('live-room')).toBeVisible({ timeout: 30_000 });
    await teacher.getByTestId('ctl-end').click();
    await teacher.getByTestId('confirm-accept').click();
    await teacher.waitForURL(`**/sessions/${id}/summary`);

    await parent.reload();
    await expect(parent.getByTestId('detail-child-status')).toContainText('Excusé');
  });
});
```

- [ ] **Step 3: Étendre la passe visuelle**

Dans `e2e/screenshots.spec.ts` :
- ajouter en tête, après les imports : `import { MEDIA_ARGS, planOneOff, studentInGroup, teacherWithGroup, tunisSlot } from './live-helpers';` puis `test.use({ launchOptions: { args: MEDIA_ARGS } });`
- ajouter, sous `shootCurrent`, la fonction :
```ts
/**
 * Écrans de séance : la langue se change depuis l'agenda (le bouton de langue est absent du mode immersif),
 * puis on recharge l'écran visé dans chaque gabarit.
 */
async function shootSession(page: Page, name: string, url: string, ready: (page: Page) => Promise<void>): Promise<void> {
  for (const lang of LANGS) {
    await page.setViewportSize(VIEWPORTS.desktop);
    await page.goto('/agenda');
    await ensureLang(page, lang);
    for (const viewport of Object.keys(VIEWPORTS) as Viewport[]) {
      await page.setViewportSize(VIEWPORTS[viewport]);
      await page.goto(url);
      await ready(page);
      await settle(page);
      await page.screenshot({ path: `screenshots/${name}.${lang}.${viewport}.png`, fullPage: true });
    }
  }
}
```
- ajouter à la fin du fichier le test :
```ts
test('passe visuelle séances live FR/AR, mobile/desktop', async ({ browser }) => {
  test.setTimeout(20 * 60_000);
  const group = 'Maths 9e Captures';
  const { page: teacher, code } = await teacherWithGroup(browser, group);
  const student = await studentInGroup(browser, code);
  const slot = tunisSlot(4);
  const id = await planOneOff(teacher, group, 'Chapitre 4', slot);
  const visible = (testId: string) => async (p: Page) => expect(p.getByTestId(testId).first()).toBeVisible({ timeout: 30_000 });

  await shootSession(teacher, '30-agenda-prof', `/agenda?date=${slot.date}`, visible('agenda-plan'));
  await shootSession(student, '31-agenda-eleve', `/agenda?date=${slot.date}`, visible('week-strip'));
  await shootSession(teacher, '32-planifier', '/agenda/new', visible('plan-submit'));
  await shootSession(teacher, '33-detail-seance', `/sessions/${id}`, visible('detail-title'));
  await shootSession(student, '34-pre-connexion', `/sessions/${id}/lobby`, visible('prejoin-join'));
  await shootSession(student, '35-salle-attente', `/sessions/${id}/live`, visible('live-waiting'));
  await shootSession(teacher, '36-lobby-prof', `/sessions/${id}/lobby`, visible('lobby-start'));
  await teacher.getByTestId('lobby-start').click();
  await teacher.waitForURL(`**/sessions/${id}/live`);
  await shootSession(teacher, '37-salle-prof', `/sessions/${id}/live`, visible('live-room'));
  await shootSession(student, '38-salle-eleve', `/sessions/${id}/live`, visible('live-room'));
  await teacher.getByTestId('ctl-end').click();
  await teacher.getByTestId('confirm-accept').click();
  await teacher.waitForURL(`**/sessions/${id}/summary`);
  await shootSession(teacher, '39-presence', `/sessions/${id}/attendance`, visible('att-save'));
  await shootSession(teacher, '40-resume', `/sessions/${id}/summary`, visible('summary-send'));
  await teacher.getByTestId('summary-homework').fill('Exercices 4 à 7 page 52');
  await teacher.getByTestId('summary-send').click();
  await teacher.waitForURL('**/agenda');
  await shootSession(student, '41-fin-eleve', `/sessions/${id}/ended`, visible('ended-back'));
});
```
(`37-salle-prof` est pris après `lobby-start` puis rechargé : la reconnexion reprend la séance en cours.)

- [ ] **Step 4: Lancer la pile et les tests de bout en bout**

Run (trois terminaux, l'infra étant déjà lancée) :
```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw spring-boot:run
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng serve
cd /Users/amine/Desktop/elearn/elearn-frontend && npx playwright test e2e/live.spec.ts
```
Expected: `4 passed`. En cas d'échec, ouvrir la trace (`npx playwright show-trace test-results/<dossier>/trace.zip`) et vérifier d'abord les journaux du backend : un webhook LiveKit refusé (401) signale une clé `elearn.livekit.*` différente de `livekit/livekit.yaml`.

- [ ] **Step 5: Lancer la passe visuelle**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && SCREENSHOTS=1 npx playwright test e2e/screenshots.spec.ts`
Expected: `2 passed` ; `ls screenshots/3*.png screenshots/4*.png | wc -l` affiche `48` (12 écrans × 2 langues × 2 gabarits). Relire les captures AR : texte à droite, heures et nombres en `<bdi dir="ltr">`, aucune donnée d'exemple de la maquette.

- [ ] **Step 6: Point de contrôle (pas de commit)**

Fichiers créés : `e2e/live-helpers.ts`, `e2e/live.spec.ts`. Modifié : `e2e/screenshots.spec.ts`. Les captures `screenshots/` sont ignorées par `.gitignore`.

---
## Task 22: Vérification finale globale

**Files:**
- Aucun fichier de code. Modifie au besoin `elearn-backend/README.md` et `elearn-frontend/README.md` (section « Tester » : `e2e/live.spec.ts`, prérequis LiveKit et MinIO).

**Interfaces:**
- Consumes: tout ce qui précède.
- Produces: un rapport de vérification (sorties de commandes) remis avec le dernier point de contrôle.

- [ ] **Step 1: Infra**

Run: `cd /Users/amine/Desktop/elearn/elearn-infra && docker compose ps && ./scripts/smoke.sh`
Expected: `postgres`, `keycloak`, `mailpit`, `livekit`, `minio` en `running` (`minio-init` `exited (0)`) ; `Infra prête.` Ne lancer aucune autre commande Docker que `docker compose up -d <service>` si un **nouveau** service est arrêté.

- [ ] **Step 2: Backend complet (tests unitaires, d'intégration, MinIO et Keycloak réels)**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q verify`
Expected: BUILD SUCCESS ; aucun test ignoré parmi `ModularityTests`, `OpenApiExportTest`, `MinioFileStorageIT`, `KeycloakAdminGatewayIT`. Puis vérifier que le contrat exporté est à jour : `cmp openapi/openapi.json ../elearn-frontend/api/openapi.json` (aucune sortie).

- [ ] **Step 3: Frontend — tests, build, règles de la refonte**

Run :
```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
npx ng test --watch=false
npx ng build
grep -rnE '\b(pl|pr|ml|mr)-[0-9]|\b(left|right)-[0-9]|text-(left|right)\b' src/app/features/live src/app/core/push || echo "RTL OK"
```
Expected: tous les tests PASS ; build sans erreur ni dépassement du budget initial (600 kB en avertissement) ; `RTL OK`. Relancer aussi le contrôle de parité i18n de la tâche 5 (Step 9) : `i18n OK`.

- [ ] **Step 4: Bout en bout — socle et séances**

Avec backend (`./mvnw spring-boot:run`) et frontend (`npx ng serve`) lancés :
Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx playwright test`
Expected: `8 passed` (4 de `e2e/socle.spec.ts`, 4 de `e2e/live.spec.ts` ; `screenshots.spec.ts` est ignoré sans `SCREENSHOTS=1`).

- [ ] **Step 5: Captures**

Run: `SCREENSHOTS=1 npx playwright test e2e/screenshots.spec.ts`
Expected: `2 passed` ; les captures du socle sont régénérées et les 48 captures de séance (`screenshots/3*.png`, `screenshots/4*.png`) existent. Relire au moins `37-salle-prof`, `38-salle-eleve`, `39-presence` et `40-resume` en AR mobile.

- [ ] **Step 6: Critères de réussite manuels (spec §13)**

1. Séance de 60 min, réseau Chromium « Fast 4G » côté élève, économie de données active : le son et l'écran du prof restent fluides ; l'onglet Réseau ne montre pas de flux vidéo d'élèves.
2. Depuis la notification (build de production, tâche 20 Step 8) : tap sur la notification « La séance commence » → pré-connexion ; tap sur « Rejoindre la séance » → dans la séance (2 taps).
3. `docker compose exec -T postgres psql -U elearn -d elearn -c "select count(*) from information_schema.columns where column_name ilike '%chat%' or column_name ilike '%message%'"` renvoie `0` : aucun message de chat n'est stocké.
4. Codes d'erreur : chaque nouveau code `ErrorCode` a sa traduction FR et AR (contrôle du Step 3).

- [ ] **Step 7: Point de contrôle final (pas de commit)**

Lister les fichiers créés ou modifiés par les tâches 1 à 21 (dépôts `elearn-infra`, `elearn-backend`, `elearn-frontend`) et joindre les sorties des Steps 1 à 5.

---

## Couverture de la spec (auto-revue)

| Exigence (spec) | Tâche(s) |
|---|---|
| §1 Décisions : périmètre salle (vidéo/audio, partage prof, chat, main, réactions, couper/tout couper, retirer, attente, réseau faible, terminer) | 9, 10, 12, 13, 14 |
| §1 Chat éphémère (rien en base) | 12, 14, 22 (Step 6) |
| §1 Mode en ligne / présentiel ; présence manuelle en présentiel | 3, 7, 16, 17 |
| §2 Module `live` (`internal`, `web`), API publique `groups` (`GroupDirectory`), `FileStorage` + `stored_file` + `/api/files/**`, `PushSender` + `push_subscription` + `/api/push/**`, port `LiveKitGateway` | 2, 3, 9, 15, 18 |
| §2 Fuseau : timestamptz, règles en Africa/Tunis | 3, 4, 5 (Review Focus 5) |
| §3 Modèle de données V10 → V13, index | 3, 4, 15, 18 |
| §4 Planification ponctuelle / récurrente, ≤ 1 an et ≤ 200, portées ONE / FOLLOWING, annulation | 3, 7 (Review Focus 2) |
| §4 Durée 15-240, plafond FREE à l'exécution indiqué dans le formulaire | 3, 7, 11 |
| §4 Fenêtres prof −15 min / élève −10 min, pas de jeton après fin ou annulation | 9, 6 (`session-labels.ts`) |
| §4 Droits des 4 rôles + 404 pour les autres | 3, 4, 9, 10, 16 (Review Focus 3) |
| §4 Présence automatique, excusé, présentiel, correction, validation, parents des absents une fois | 16, 19, 17 |
| §4 Résumé : devoir + PDF READY du prof, push à la première fois, rejouable | 16, 19, 17 |
| §5 Endpoints REST, OpenAPI required/nullable, 11 codes d'erreur traduits | 2, 3, 4, 9, 10, 15, 16, 18, 5 |
| §6 Jetons (identité, prénom, métadonnées, salle `s-<uuid>`, expiration), UpdateParticipant au démarrage | 9, 10 |
| §6 Messages de données chat / hand (+ attribut) / react / system, ≤ 500 caractères | 11, 12 |
| §6 Webhooks signés, idempotents, `room_finished` | 10 (Review Focus 1) |
| §6 Réseau faible, économie de données (abonnements sélectifs) | 12, 14 |
| §7 Planificateur : rappels 30 min et au début, avertissement et fermeture FREE, fin automatique, idempotence `*_sent_at` | 11, 19 (Review Focus 4) |
| §8 Web Push VAPID, endpoints 404/410 supprimés, textes FR/AR, tag, permission sur action explicite, clic `ngsw`, explication si indisponible | 18, 19, 20 |
| §9 FREE 40 min / avertissement 35 ; PRO sans limite hors fin automatique | 11, 7 |
| §10 Écrans (agenda mobile/desktop/parent/primaire, planifier, détail, lobby/pré-connexion, attente → direct, présence, résumé, fin) | 6, 7, 8, 13, 14, 17 |
| §10 `LiveRoomService` en signals, chargement à la demande, budget initial | 12, 22 |
| §10 Points d'entrée (carte prochaine séance, bandeau En direct, onglet Agenda élève, nav latérale, parent) | 6, 8 |
| §10 États ajoutés (squelettes, vide, erreurs typées, caméra refusée + Réessayer, annulée, « Commence dans {m} min ») | 6, 8, 13, 14, 17 |
| §10 Incohérences de maquette tranchées (données réelles, statuts neutres, aria-labels traduits, « PDF · taille », boutons câblés ou retirés) | 5, 6, 8, 14, 17 |
| §11 Infra : LiveKit, MinIO + init + CORS, configuration backend, clés de dev | 1, 2 |
| §12 Tests unitaires, intégration (matrice d'accès, portées, idempotences, webhook non signé), doubles + MinIO réel, Modulith | 2-4, 9-11, 15, 16, 18, 19 |
| §12 Vitest (agenda, formulaire, `LiveRoomService`, présence, résumé avec dépôt) | 5-8, 12-14, 17, 20 |
| §12 Playwright : 4 parcours + captures FR/AR mobile/desktop + non-régression du socle | 21, 22 |
| §13 Critères de réussite | 22 |
| §14 Découpage L1 → L4 | L1 : 1-8 ; L2 : 9-14 ; L3 : 15-17 ; L4 : 18-22 |

**Hors de ce plan (spec §1 « Hors périmètre ») :** quiz éclair, tableau blanc, enregistrement, sondages, sous-groupes, calendrier automatique des vacances, envoi WhatsApp, vue mois, « Donner la parole ».
