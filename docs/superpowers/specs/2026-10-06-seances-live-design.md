# Sous-projet 4 — Séances live et agenda : conception

- **Date :** 2026-10-06
- **Statut :** validé en brainstorming (sections 1 à 4), en attente de relecture écrite.
- **Spec parente :** `2026-10-05-elearn-platform-design.md` §9 (cette spec la précise et la remplace là où elles divergent).
- **Maquette :** projet Claude Design « eLearn Maquettes », fichiers `Screens Seance.dc.html` et `Flux D - Seance en direct.dc.html` (copie locale dans `docs/design/maquettes/`). Inventaire écran par écran (textes FR/AR, actions, états) : `docs/design/maquettes/seance-inventaire.md` — **référence obligatoire pour les textes et la mise en page**.
- **Contraintes permanentes :** pas de git (ni init ni commit) ; ne jamais arrêter/redémarrer de conteneur existant (seulement `docker compose up -d` dans `elearn-infra`) ; npm via `npx -y npm@11.21.0` ; règles §0 de `2026-10-06-refonte-ux-design.md` (data-testid, i18n FR/AR, utilitaires RTL logiques, `<bdi dir=ltr>` pour codes/heures/e-mails, a11y, une seule action noire par écran).

## 1. Décisions de cadrage

| Sujet | Décision |
|---|---|
| Périmètre salle | Cœur + interactions : vidéo/audio, partage d'écran (prof uniquement), chat, main levée, réactions, couper un micro / tout couper, retirer un élève, salle d'attente, réseau faible / économie de données, terminer. |
| Hors périmètre | Quiz éclair, tableau blanc, enregistrement, sondages, sous-groupes, calendrier automatique des vacances scolaires, envoi WhatsApp, vue mois, « Donner la parole ». |
| Temps réel | Approche 1 : tout passe par LiveKit (data channels + API serveur appelée par le backend). Pas de WebSocket Spring. |
| Chat | Éphémère (LiveKit uniquement, rien en base). |
| Salle d'attente | Seulement avant le démarrage par le prof ; au `start`, tous les élèves en attente sont admis automatiquement ; ensuite entrée directe. Le prof peut retirer un participant. |
| Mode | En ligne (salle LiveKit) ou en présentiel (adresse, pas de salle, présence saisie à la main). |
| Présence auto | Présent si connecté ≥ 10 min cumulées ; en retard si 1re connexion > début + 10 min ; absent sinon ; `EXCUSED` si absence prévenue par le parent. |
| Fin de séance | Devoir en texte libre ; support PDF partagé (MinIO) ; absence prévenue par le parent. |
| Notifications | Web Push (VAPID) + bandeau in-app « En direct ». |
| Récurrence | Occurrences matérialisées (une ligne par séance) jusqu'à la date de fin (défaut : 30 juin de l'année scolaire). Vacances : annulation manuelle. |
| Planificateur | Tâche Spring `@Scheduled` chaque minute, idempotente par marqueurs `*_sent_at`. |

## 2. Architecture

- Nouveau module Spring Modulith **`live`** (`tn.elearn.live`, sous-paquets `internal`, `web`). Dépendances autorisées : `groups` (membres actifs, prof du groupe — via une API publique du module, à ajouter si absente), `identity` (liens parent-enfant, profil), `billing` (offre FREE/PRO), `shared`, `notifications`.
- Nouveaux ports partagés, réutilisables par les sous-projets Cours et Activités :
  - `shared.storage.FileStorage` (implémentation MinIO via SDK S3/MinIO Java) + table `stored_file` + endpoints `/api/files/**` (module `shared` ou nouveau module `files` — l'implémenteur suit la structure Modulith existante et garde le test de structure vert).
  - `notifications.push.PushSender` (implémentation Web Push VAPID, bibliothèque `nl.martijndwars:web-push` ou équivalente maintenue) + table `push_subscription` + endpoints `/api/push/**`.
- Port `live.internal.LiveKitGateway` : création de jeton, `UpdateParticipant`, `MutePublishedTrack`, `RemoveParticipant`, `SendData`, `DeleteRoom`, vérification de signature des webhooks. Implémentation avec le SDK serveur LiveKit Java (`io.livekit:livekit-server`).
- Fuseau : stockage `timestamptz` (UTC) ; saisie, affichage et règles « jour de semaine / heure » en `Africa/Tunis`.

## 3. Modèle de données (Flyway V10 → V13)

```
live_series       id uuid pk, group_id, teacher_id, title, mode (ONLINE|IN_PERSON), location null,
                  weekdays text (ex. "TUE,THU"), start_time time, duration_min int,
                  starts_on date, ends_on date, reminders_enabled bool, created_at
live_session      id uuid pk, series_id null fk, group_id, teacher_id, title, mode, location null,
                  starts_at timestamptz, duration_min int,
                  status (SCHEDULED|LIVE|ENDED|CANCELLED), livekit_room text unique,
                  started_at null, ended_at null, homework text null (≤ 1000), material_file_id null fk,
                  reminders_enabled bool,
                  reminder_30_sent_at null, reminder_start_sent_at null, free_warn_sent_at null,
                  summary_sent_at null, attendance_validated_at null, version (verrou optimiste)
attendance        pk(session_id, student_id), first_join_at null, total_seconds int,
                  auto_status, final_status (PRESENT|LATE|ABSENT|EXCUSED), corrected_by null
attendance_span   id, session_id, student_id, joined_at, left_at null
absence_notice    pk(session_id, student_id), parent_id, reason null (≤ 300), created_at
stored_file       id uuid, owner_id, object_key, filename, content_type, size_bytes, status (PENDING|READY), created_at
push_subscription id, user_id, endpoint unique, p256dh, auth, user_agent, created_at
```

Index : `live_session(group_id, starts_at)`, `live_session(status, starts_at)`, `attendance_span(session_id, student_id)`.

## 4. Règles métier

- **Planification.**
  - **Séance ponctuelle :** une seule `live_session`.
  - **Séance récurrente :** une `live_series`, plus une `live_session` par jour de semaine choisi entre `starts_on` et `ends_on` inclus. Maximum 1 an et 200 occurrences, sinon erreur `RECURRENCE_TOO_LONG`.
  - **`PATCH scope=ONE` :** ne modifie que la ligne visée.
  - **`PATCH scope=FOLLOWING` :** met à jour la série. Les occurrences `SCHEDULED` dont `starts_at` est postérieur ou égal à celui de la séance visée sont supprimées puis régénérées, en recalculant les `starts_at`. Les séances `LIVE` et `ENDED` ne sont jamais touchées.
  - **Annulation :** même logique de portée ; les séances passent en `CANCELLED` et ne sont pas supprimées.
- **Durée :** de 15 à 240 min. En FREE, la durée est plafonnée à 40 min à l'exécution (§9), pas à la saisie ; le formulaire l'indique.
- **Fenêtres.**
  - Le prof peut démarrer de `starts_at − 15 min` à `starts_at + durée`.
  - L'élève obtient un jeton à partir de `starts_at − 10 min`, d'abord en attente, puis dès que la séance est `LIVE`.
  - Après `ENDED` ou `CANCELLED`, aucun jeton n'est délivré.
- **Droits.**
  - **Prof du groupe :** toutes les opérations.
  - **Membre actif du groupe :** agenda, détail, jeton.
  - **Parent lié :** agenda et détail des séances de ses enfants, plus l'absence prévenue (uniquement pour une séance `SCHEDULED` pas encore commencée).
  - **Admin :** lecture seule.
  - **Toute autre personne :** 404, pour ne rien révéler de l'existence de la séance.
- **Présence.**
  - À `end`, ou au webhook `room_finished`, les spans ouverts sont fermés.
  - Pour chaque membre actif au moment de la séance, on calcule `total_seconds` et `first_join_at`, puis `auto_status` :
    - `EXCUSED` s'il existe un `absence_notice` et aucune connexion ;
    - sinon `PRESENT` si au moins 600 s et `first_join_at` ≤ début + 10 min ;
    - sinon `LATE` si au moins 600 s et arrivée plus tard ;
    - sinon `ABSENT`.
  - `final_status` est initialisé à `auto_status`.
  - **Présentiel :** pas de calcul ; `auto_status` vaut `ABSENT`, sauf `EXCUSED`.
  - **Validation par le prof :** la correction fixe `final_status` et `corrected_by` ; la validation fixe `attendance_validated_at`. Si `notifyParents` est vrai, un push est envoyé aux parents des élèves `ABSENT` (jamais `EXCUSED`), une seule fois.
- **Résumé :** `PUT summary` enregistre `homework` et `material_file_id`. Le fichier doit être `READY` et appartenir au prof. La première fois, la requête fixe `summary_sent_at` et envoie un push « Résumé disponible » aux membres. Elle reste rejouable sans renvoyer de push.

## 5. API REST

OpenAPI 3.0 : toutes les propriétés sont `required`, et les champs nullables portent `nullable: true`. Les erreurs sont en ProblemDetail avec `ErrorCode`.

```
GET    /api/live/agenda?from&to[&childId]             → [SessionCard] (max 62 jours)
GET    /api/live/sessions/{id}                        → SessionDetail (dont myAttendance, homework, material, absenceNotice)
POST   /api/live/sessions                             prof : ponctuelle {startsAt} ou récurrente {weekdays,startTime,startsOn,endsOn}
PATCH  /api/live/sessions/{id}?scope=ONE|FOLLOWING
POST   /api/live/sessions/{id}/cancel?scope=ONE|FOLLOWING
POST   /api/live/sessions/{id}/token                  → {url, token, role (TEACHER|STUDENT), waiting}
POST   /api/live/sessions/{id}/start                  prof → LIVE, started_at, admission des élèves en attente
POST   /api/live/sessions/{id}/end                    prof → ENDED, DeleteRoom, calcul présence
POST   /api/live/sessions/{id}/mute-all               prof
POST   /api/live/sessions/{id}/participants/{userId}/mute     prof
POST   /api/live/sessions/{id}/participants/{userId}/remove   prof
POST   /api/live/webhooks/livekit                     public, signature LiveKit obligatoire (sinon 401)
GET    /api/live/sessions/{id}/attendance             prof
PUT    /api/live/sessions/{id}/attendance             prof {entries:[{studentId,status}], validate, notifyParents}
PUT    /api/live/sessions/{id}/summary                prof {homework, materialFileId}
POST   /api/live/sessions/{id}/absence-notice         parent {childId, reason}
DELETE /api/live/sessions/{id}/absence-notice?childId parent
POST   /api/files/uploads                             {filename, contentType, size} → {fileId, uploadUrl (PUT présigné 10 min)}
POST   /api/files/{id}/confirm                        → vérifie l'objet (taille, type) → READY
GET    /api/files/{id}/download                       → {url (GET présigné 5 min)} ; accès : propriétaire, ou membre/parent d'une séance qui référence le fichier
GET    /api/push/vapid-key ; POST /api/push/subscriptions ; DELETE /api/push/subscriptions?endpoint
```

**Codes d'erreur ajoutés à `ErrorCode`**

| Code | Cas |
|---|---|
| `SESSION_NOT_OPEN_YET` | La salle n'est pas encore ouverte. |
| `SESSION_ENDED` | La séance est terminée. |
| `SESSION_CANCELLED` | La séance a été annulée. |
| `SESSION_NOT_LIVE` | La séance n'est pas en cours. |
| `NOT_GROUP_MEMBER` | L'utilisateur n'est pas membre actif du groupe. |
| `IN_PERSON_SESSION` | Séance en présentiel : pas de salle LiveKit. |
| `RECURRENCE_TOO_LONG` | Plus d'1 an ou plus de 200 occurrences. |
| `FILE_TOO_LARGE` | Fichier de plus de 20 Mo. |
| `FILE_TYPE_NOT_ALLOWED` | Fichier qui n'est pas un PDF. |
| `FILE_NOT_READY` | Le fichier n'est pas encore confirmé. |
| `ABSENCE_NOTICE_CLOSED` | Il est trop tard pour prévenir d'une absence. |

Ces codes sont traduits en FR et en AR côté frontend.

## 6. LiveKit

### Jetons

- **Contenu commun :**
  - `identity` : le `sub` Keycloak ;
  - `name` : le prénom ;
  - `metadata` : `{role, firstName}` ;
  - salle : `livekit_room`, de la forme `s-<uuid>` ;
  - durée de validité : fin prévue + 30 min.
- **Prof :** `roomAdmin`, `roomJoin`, `canPublish` (caméra, micro, partage d'écran), `canSubscribe`, `canPublishData`.
- **Élève, si la séance n'est pas `LIVE` (salle d'attente) :** `canPublish=false`, `canSubscribe=false`, `canPublishData=true`.
- **Élève, si la séance est `LIVE` :** `canPublish` avec les sources `camera` et `microphone` seulement, `canSubscribe`, `canPublishData`.
- **`start` :** pour chaque participant élève présent dans la salle, `UpdateParticipant` lui accorde les droits « LIVE ». Le client détecte le changement de droits et quitte l'écran d'attente.

### Messages de données

Format JSON `{t, …}`, fiable, ≤ 500 caractères.

| Message | Contenu |
|---|---|
| `chat` | `{t:'chat', text}` |
| `hand` | `{t:'hand', up}`, avec l'attribut participant `hand=1\|0` pour les participants qui arrivent ensuite |
| `react` | `{t:'react', e}`, `e` parmi 👍 👏 ❓ 🙌 |
| `system` | envoyé par le serveur via `SendData` : `{t:'system', k:'free_warn'\|'ended'}` |

### Webhooks

Signature vérifiée (JWT LiveKit + hash du corps).

| Événement | Effet |
|---|---|
| `participant_joined` | ouvre un `attendance_span`, seulement pour un élève |
| `participant_left` | ferme le span |
| `room_finished` | si la séance est encore `LIVE`, elle passe `ENDED` et la présence est calculée |

Le traitement est idempotent : un événement rejoué n'ouvre pas de second span.

### Réseau faible

- Côté client : `adaptiveStream`, `dynacast`, simulcast.
- Le mode « économie de données », activé par défaut à la pré-connexion, coupe l'abonnement aux vidéos des élèves et garde l'audio de tous, ainsi que la caméra et l'écran du prof.

## 7. Planificateur (chaque minute)

Chaque action prend la forme `UPDATE … SET x_sent_at = now() WHERE id = ? AND x_sent_at IS NULL`. Elle n'agit que si une ligne est modifiée, ce qui la rend idempotente même avec plusieurs instances.

1. **Rappel 30 min avant** (si `reminders_enabled`) : push aux membres actifs et au prof.
2. **Rappel au début** (si `reminders_enabled`) : push « La séance commence », qui ouvre `/sessions/:id/lobby`.
3. **Avertissement FREE :** offre FREE, séance `LIVE` depuis 35 min ou plus, envoi du message `system free_warn`.
4. **Fermeture FREE :** offre FREE, séance `LIVE` depuis 40 min ou plus, fin de la séance (même chemin que `end`).
5. **Fin automatique :** une séance `LIVE` encore ouverte 30 min après sa fin prévue est terminée.

## 8. Web Push

- Clés VAPID dans la configuration du backend (`elearn.push.vapid.*`) ; clés de dev dans `elearn-infra/.env.example`.
- Abonnements par appareil. Un endpoint qui répond 404 ou 410 est supprimé.
- Contenu : `{title, body, url, tag}`, avec texte FR ou AR selon la langue du profil. Le `tag` vaut l'id de la séance, pour qu'une notification remplace la précédente.
- La permission est demandée sur action explicite (bouton « Activer les rappels » dans l'agenda ou le profil), jamais au premier lancement.
- Le service worker Angular (`ngsw`) gère le clic et ouvre `url`.
- Si le push n'est pas disponible (iOS sans installation de la PWA, refus), l'agenda affiche une explication et le bandeau in-app suffit.

## 9. Offre FREE / PRO

- **FREE :** salle fermée à 40 min, avec un avertissement à 35 min (bandeau dans la salle et texte dans le formulaire de planification). Les autres limites existantes (`billing`) restent inchangées.
- **PRO :** pas de limite de durée, hormis la fin automatique (§7).

## 10. Frontend

- **Composants et textes :** composants `shared/ui` de la refonte. Les textes FR/AR viennent de `seance-inventaire.md`, sous les nouvelles clés i18n `live.*`.
- **Écrans :**

| Route | Écran maquette | Rôles |
|---|---|---|
| `/agenda` | `agenda` (mobile : jour + bande semaine) ; `agendaDesk` (grille lun–sam ≥ 1024px, prof) ; variantes parent (onglets enfants) et primaire | prof, élève, parent |
| `/agenda/new`, `/sessions/:id/edit` | `plan` (groupe, titre, en ligne/présentiel + adresse, jours, heure, durée, répéter jusqu'au, rappels ; choix de portée à l'édition d'une récurrence) | prof |
| `/sessions/:id` | détail (à venir/passée) : statut, ma présence, devoir, support, « Prévenir d'une absence » (parent) | tous |
| `/sessions/:id/lobby` | `lobby` (prof : micro/caméra/réseau, élèves en attente, support) / `prejoin` (élève : aperçu, micro+caméra coupés, économie de données ON ; variante primaire) | prof, élève |
| `/sessions/:id/live` | `waiting` → `live` (grille, partage d'écran, chat, main levée, réactions, liste participants + couper/retirer/tout couper, terminer avec confirmation, bandeaux réseau faible / reconnexion / FREE) | prof, élève |
| `/sessions/:id/attendance` | `attendance` | prof |
| `/sessions/:id/summary` | `summary` (devoir, dépôt PDF avec progression, prochaine séance, « Envoyer le résumé et fermer ») | prof |
| `/sessions/:id/ended` | `ended` | élève |

- **Service `LiveRoomService`** (lazy, avec `livekit-client`) : signals `participants`, `activeSpeakers`, `hands`, `messages`, `connectionQuality`, `waiting`, `screenShare`. Les routes de séance sont chargées en lazy load, et le bundle initial reste sous le seuil de 600 kB.
- **Points d'entrée :**
  - carte « Prochaine séance » et bandeau « En direct · Rejoindre » sur l'accueil du prof et sur « Mes groupes » de l'élève ;
  - onglet « Agenda » dans la nav du bas de l'élève et dans la nav latérale desktop ;
  - le parent accède à l'agenda depuis son espace.
- **États ajoutés (absents de la maquette) :**
  - chargement en squelettes ;
  - agenda vide ;
  - erreurs typées ;
  - caméra ou micro refusé, avec une explication et un bouton « Réessayer » ;
  - séance annulée ;
  - séance pas encore ouverte, avec le texte « Commence dans {m} min ».
- **Incohérences de la maquette tranchées :**
  - compteurs, noms et heures viennent toujours des données réelles ;
  - le libellé de présence ne dépend pas du genre (« Présence : à l'heure / en retard / absent·e » remplacé par « Statut : À l'heure / En retard / Absence / Excusé », équivalents AR neutres) ;
  - les `aria-label` sont traduits ;
  - « PDF · N pages » devient « PDF · taille » ;
  - les boutons sans comportement sont soit câblés, soit retirés.

## 11. Infra (`elearn-infra`)

- Le `docker-compose.yml` reçoit uniquement des **ajouts** ; aucun service existant n'est modifié ni redémarré.
- **`livekit`** :
  - image `livekit/livekit-server` en mode dev, avec `livekit.yaml` (clés API de dev) ;
  - webhook vers `http://host.docker.internal:8080/api/live/webhooks/livekit` ;
  - ports `7880`, `7881/tcp`, `7882/udp`.
- **`minio`** :
  - ports `9000` et `9001` ;
  - service d'initialisation (`minio/mc`) qui crée le bucket `elearn` et applique un CORS autorisant `http://localhost:4200`.
- **Configuration du backend :**
  - `elearn.livekit.{url,api-key,api-secret}` ;
  - `elearn.storage.{endpoint,bucket,access-key,secret-key}` ;
  - `elearn.push.vapid.{public-key,private-key,subject}`.

## 12. Tests

- **Backend, tests unitaires :**
  - règles de présence (seuils 600 s et +10 min, excusé, présentiel) ;
  - génération des occurrences (jours multiples, bornes, passage à l'heure d'été, limite 200) ;
  - fenêtres d'ouverture ;
  - limite FREE.
- **Backend, tests d'intégration (Testcontainers Postgres)** :
  - matrice d'accès des 4 rôles et des non-membres sur chaque endpoint ;
  - portée `ONE` / `FOLLOWING` ;
  - idempotence du planificateur et des webhooks ;
  - webhook non signé rejeté.
- **Backend, doubles et tests réels :**
  - `LiveKitGateway`, `PushSender` et `FileStorage` sont remplacés par des faux ;
  - un test MinIO réel (Testcontainers) vérifie les URL présignées ;
  - le test de structure Modulith reste vert.
- **Frontend, Vitest :**
  - agenda (calcul de la semaine, RTL, enfants) ;
  - formulaire de planification ;
  - `LiveRoomService` sur un faux `Room` ;
  - présence ;
  - résumé avec dépôt.
- **Frontend, Playwright de bout en bout** sur la pile complète, avec un vrai LiveKit et Chromium en `--use-fake-ui-for-media-stream --use-fake-device-for-media-stream` :
  1. le prof planifie une séance récurrente et l'élève la voit dans son agenda ;
  2. l'élève entre en attente, le prof démarre, l'élève est admis, échange un message de chat et lève la main, et le prof voit la main levée ;
  3. le prof termine, corrige la présence et valide, puis envoie le résumé avec un PDF ; l'élève voit sa présence et télécharge le support ;
  4. le parent prévient d'une absence et voit « Excusé » après la séance.
- **Captures :** extension de `e2e/screenshots.spec.ts` aux écrans de séance, en FR et AR, mobile et desktop.
- **Non-régression :** les 4 tests de bout en bout du socle restent verts.

## 13. Critères de réussite

1. Une séance de 60 min avec 15 élèves tient sur une 4G moyenne. Vérification manuelle avec la limitation réseau de Chromium, en mode économie de données.
2. Depuis la notification, un élève est dans la séance en 2 taps au plus : le tap sur la notification ouvre la pré-connexion, le tap sur « Rejoindre » le fait entrer.
3. Aucun message de chat n'est stocké côté serveur.
4. Toutes les erreurs sont typées et traduites en FR et en AR, et tous les écrans fonctionnent en RTL.
5. Tous les tests sont verts : backend, Vitest, tests de bout en bout du socle et des séances.

## 14. Découpage en livraisons (pour le plan)

| Livraison | Contenu |
|---|---|
| L1 | Infra (LiveKit, MinIO) et socle `live` : migrations, planification ponctuelle et récurrente, agenda (API et écrans), détail, absence prévenue. |
| L2 | Salle : jetons, lobby / pré-connexion, attente, start / end, interactions, actions du prof, webhooks, limite FREE. |
| L3 | Présence (calcul, correction, validation), fichiers (MinIO), résumé, écran de fin côté élève. |
| L4 | Web Push : abonnements, rappels, « la séance commence », parents des absents, et le parcours de bout en bout complet. |
