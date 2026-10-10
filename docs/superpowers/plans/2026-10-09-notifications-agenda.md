# Notifications instantanées et agenda amélioré : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ajouter à eLearn une cloche de notifications temps réel (SSE, toasts, historique, réglages push par type, Web Push existant), les nouvelles sources d'événements (cycle des séances, vie du groupe), la vue mois de l'agenda avec planification par clic et filtre par groupe, et un flux ICS personnel.

**Architecture:** Le module Modulith `notifications` expose une interface nommée `inbox` (`Notifier`, `NotificationType`) : chaque appel enregistre une ligne `notification` par destinataire dans la transaction métier, puis, après commit et sur l'exécuteur `@Async`, pousse l'événement SSE (registre en mémoire `SseHub`) et le Web Push (filtré par `notification_pref`). Le module `live` remplace `PushNotifier` par `Notifier` et notifie planification, modification, annulation, absence prévenue et présence ; le module `groups` publie `MemberRemoved` et `ConsentGranted`, écoutés dans `notifications`. Le flux ICS vit dans `live` (`live.internal` / `live.web`). Côté Angular, un `NotificationsService` global lit le flux SSE par `fetch` en streaming (jamais `EventSource`), alimente la cloche, le panneau, la page `/notifications` et les toasts ; l'agenda gagne les vues Jour / Semaine / Mois, le filtre de groupes et les créneaux cliquables.

**Tech Stack:** Java 21, Spring Boot 3.5.6, Spring Modulith 1.4.3, Spring MVC `SseEmitter`, PostgreSQL 16 (jsonb), Flyway (V15), Hibernate 6 (`@JdbcTypeCode(SqlTypes.JSON)`), springdoc 2.8.13 (OpenAPI 3.0), `com.interaso:webpush` 1.3.0 (existant) ; Angular 21 zoneless + signals, Transloco FR/AR, Tailwind 4, `@angular/cdk/a11y` (`CdkTrapFocus`), `angular-auth-oidc-client` (`getAccessToken()`), `Intl.RelativeTimeFormat`.

**Spec:** `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-09-notifications-agenda-design.md` (autorité). Spec précédente complétée : `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-seances-live-design.md`. Règles frontend : §0 de `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-refonte-ux-design.md`.

## Écarts à la spec

Constatés en lisant le code réel ; chaque écart retient la solution la plus simple cohérente avec l'existant.

1. **`GET /api/calendar/feed` ne peut pas renvoyer l'URL.** Le jeton clair n'est jamais stocké (seule son empreinte l'est) : le GET renvoie `CalendarFeedView { active: boolean, url: null }`. L'URL n'est renvoyée que par le `POST` (création ou régénération). Le profil affiche l'URL et les boutons Copier / Google / Apple juste après la création ou la régénération ; ensuite il indique « Un lien est actif » et propose « Régénérer » et « Désactiver » (`ics-active`).
2. **Signature de `Notifier`.** Pour conserver le `tag` du push (`<séance>` ou `<séance>:<élève>`), l'interface a une méthode à 5 arguments `notify(recipientIds, type, params, url, tag)` ; la méthode à 4 arguments de la spec est une méthode `default` qui utilise l'URL comme `tag`.
3. **Mécanisme « après commit ».** `live.internal.AfterCommit` est privé au module `live` : `notifications` enregistre sa propre synchronisation de transaction, et la livraison (SSE + push) s'exécute sur l'exécuteur `@Async` déjà activé (`SharedConfig`), pas dans le fil de la requête. Une planification pour 30 élèves et leurs parents ne ralentit donc pas la réponse HTTP. Les envois du module `live` qui passaient par `AfterCommit.run(...)` (résumé, absents) appellent désormais `LiveNotifications` directement dans la transaction ; `AfterCommit` reste utilisé pour fermer les salles LiveKit.
4. **Emplacement du flux ICS.** Dans `tn.elearn.live.internal` (service, entité, générateur) et `tn.elearn.live.web` (contrôleur), comme le reste du module, plutôt qu'un sous-paquet `live.calendar`. La propriété `app.public-base-url` n'existe pas : on ajoute `elearn.calendar.public-api-url` (`PUBLIC_API_URL`, défaut `http://localhost:8080`).
5. **`SEQUENCE` ICS.** `live_session` n'a pas de date de dernière modification ; on utilise la colonne `version` (`@Version`, incrémentée à chaque modification). Ajout d'un accesseur `getVersion()`.
6. **Clés i18n de l'agenda.** Les clés existantes de l'agenda sont sous `live.agenda.*` : les nouvelles sont `live.agenda.view.*`, `live.agenda.month.*`, `live.agenda.filter.*`, `live.agenda.slot`, `live.agenda.slotDay`, `live.agenda.slotHint`, `live.agenda.weekEmpty` (au lieu de `agenda.month.*`, `agenda.filter.*`, `agenda.plan.slot`). Les autres clés suivent la spec : `notifications.*`, `profile.calendar.*`.
7. **Place de la cloche.** Sur ordinateur, la coquille n'a pas d'en-tête mais une barre latérale : la cloche y est placée à côté du logo, et le panneau s'ouvre en position fixe à droite de la barre (début en RTL). Sur mobile, la cloche est dans l'en-tête, avant le menu de profil.
8. **Notifications de groupe.**
   - `MemberJoined` reçoit un 4ᵉ champ `byTeacher` : quand le prof valide lui-même une demande (`MembershipService.approve`), il n'est pas notifié de sa propre action.
   - `MemberRemoved` n'est publié que si l'adhésion était `ACTIVE` : refuser une demande en attente ne notifie personne.
   - `CONSENT_REQUESTED` est envoyé à tous les comptes parents dont l'e-mail correspond, sans tenir compte de la casse. `app_user.email` n'est pas unique.
9. **Paramètres d'affichage.**
   - Le « prénom » est le premier mot de `displayName` : il n'existe pas de champ prénom.
   - Les notifications de séance portent aussi `teacher`, utilisé par le push existant, et, pour une série, `repeat = "weekly"`. Ce dernier permet le texte « chaque semaine à partir du… ».
   - `ABSENCE_NOTICED` n'est envoyé qu'à la première absence prévenue pour un enfant et une séance, pas quand le motif change.
10. **Purge nocturne.** `@Scheduled(cron = "0 0 3 * * *", zone = "Africa/Tunis")` s'appuie sur le `@EnableScheduling` déjà porté par `LiveSchedulingConfig`. Elle est donc coupée, comme le planificateur, quand `elearn.live.scheduler.enabled=false` (profil `test`). On ne touche ainsi à aucune ressource de test.
11. **Vue « Semaine » hors grille.** La grille semaine reste réservée au prof sur ordinateur (spec §1, hors périmètre pour l'élève et le parent). Ailleurs, « Semaine » affiche la liste des séances de la semaine, groupée par jour. Vue par défaut, sans choix mémorisé :
    - « Semaine » pour le prof sur ordinateur ;
    - « Jour » sinon, c'est-à-dire la bande de 7 jours et la liste du jour (comportement actuel).
12. **Clic sur un créneau.** Le formulaire passe en « Une fois » quand `?date=` est valide. Un créneau correspond à une séance, pas à une série.
13. **`PushKind` supprimé.** Il est remplacé par `NotificationType`. `PushMessage` et `PushNotifier` passent dans `notifications.internal`. L'interface nommée `push` ne garde que le port `PushSender` (avec `PushEndpoint`, `PushResult`), toujours remplacé par `RecordingPushSender` en test.

## Global Constraints

- **Git : AUCUNE commande git.** Ni `git init`, ni `git add`, ni commit. Chaque tâche se termine par un « Point de contrôle » qui liste les fichiers créés, modifiés ou supprimés.
- **Tests : AUCUN test automatique (consigne utilisateur du 2026-10-09).**
  - On n'écrit aucun test et on n'en lance aucun (ni unitaire, ni intégration, ni e2e, ni `ModularityTests`).
  - Les tests existants ne sont ni modifiés ni supprimés. Seule exception : l'adaptation minimale d'imports exigée par `./mvnw -q test-compile` (tâche 1).
  - `./mvnw -q test -Dtest=OpenApiExportTest` n'est lancé que comme **outil de génération** de `openapi/openapi.json` quand l'API change. Prérequis : Docker Desktop doit tourner (Testcontainers), sans aucune commande Docker de notre part.
- **Vérification de fin de tâche :**
  - backend : `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile` (et `./mvnw -q test-compile` si une signature utilisée par les tests change) ;
  - frontend : `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`.
  
  Ces commandes sont suivies d'une relecture et des vérifications manuelles indiquées.
- **Docker :** lecture seule ; aucune commande Docker n'est nécessaire.
- **npm :** toujours `npx -y npm@11.21.0 …` ; binaires du projet via `npx ng …`.
- **Dépôts :** `/Users/amine/Desktop/elearn/elearn-backend`, `/Users/amine/Desktop/elearn/elearn-frontend` ; documentation dans `/Users/amine/Desktop/elearn/elearn-infra/docs`.
- **Migration :** `V15__notifications_calendar.sql`. Ne pas toucher `V14__repair_push_and_files.sql` ni les précédentes.
- **Modulith :**
  - package racine `tn.elearn` ; un module = un package de premier niveau ; sous-packages `internal` et `web` privés au module.
  - Nouvelle interface nommée `inbox` (`tn.elearn.notifications.inbox`), seule porte d'entrée des autres modules vers les notifications.
  - `notifications` ne dépend jamais de `live` (pas de cycle).
  - Pas de clé étrangère SQL entre tables de modules différents (`notification.user_id`, `calendar_feed.user_id` sans FK).
- **Identifiants :** `user_id` = `sub` Keycloak (`varchar(64)`), comme dans le reste de la base.
- **Fuseau :**
  - stockage `timestamptz` (UTC) ;
  - règles « jour / heure » en `Africa/Tunis` : côté backend, `clock.getZone()` du bean `Clock` ; côté frontend, fonctions de `features/live/live-time.ts` (`TUNIS`, `instantFromTunis`, `isoDateOf`, `timeOf`).
- **Erreurs :** `ProblemDetail` avec `code` = nom de `tn.elearn.shared.ErrorCode`. Aucun nouveau code : notification d'un autre utilisateur ou jeton ICS inconnu → `NOT_FOUND` (404).
- **Contrat OpenAPI :**
  - toutes les propriétés `required` ; un champ pouvant valoir `null` porte `@Schema(nullable = true)`.
  - Après chaque changement d'API : `./mvnw -q test -Dtest=OpenApiExportTest` (backend), puis `npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types` (frontend).
  - Nouveaux alias dans `src/app/core/api/api.types.ts`.
- **Sécurité :**
  - toutes les routes `/api/notifications/**` et `/api/calendar/feed` exigent un utilisateur authentifié (tous rôles) et ne touchent que ses propres données ;
  - seule `GET /api/calendar/*.ics` est publique ;
  - le jeton porteur n'apparaît jamais dans une URL ;
  - le jeton secret de consentement (`/consent/:token`) n'est jamais stocké dans une notification.
- **Données de `params` :** valeurs d'affichage seulement (titre, groupe, prénom, nom du prof, date ISO, statut, `repeat`) ; jamais de secret, jamais de lien de salle.
- **Frontend (§0 refonte) :**
  - **Existant à conserver :** tous les `data-testid` et toutes les clés i18n existants.
  - **Textes :** aucun texte en dur ; tout est dans `public/i18n/fr.json` ET `ar.json`, avec des formulations arabes neutres en genre.
  - **RTL :** utilitaires logiques uniquement (`ps/pe/ms/me/start/end/inset-inline-*`) ; icônes directionnelles `back`/`fwd`/`chev`.
  - **Nombres :** heures, dates, compteurs et URL dans `<bdi dir="ltr">` ou isolés par `ltrIsolated` / `timeIsolated` ; chiffres occidentaux (`intlLocale` → `ar-TN-u-nu-latn`).
  - **Accessibilité :** cibles ≥ 44 px ; `role="status"` ou `role="alert"` sur les messages.
  - **Mise en page :** une seule action noire (`appBtn` primary) par écran ; composants `shared/ui` (`appBtn`, `app-segmented`, `app-empty-state`, `app-skeleton`, `app-top-bar`, `SheetService.confirm`, `ToastService`).
- **Stockage navigateur :** `localStorage` toujours lu et écrit dans un `try/catch`. Clés `elearn.agenda.view` et `elearn.agenda.groups`.
- **Budget :** le build initial reste sous 600 kB (avertissement `angular.json`) ; la page `/notifications` et l'agenda sont chargés à la demande.

## Review Focus

1. **Action métier annulée après `notify`** (par exemple une validation de présence qui échoue au commit sur un conflit de version) : aucune ligne `notification`, aucun SSE, aucun push. → Point de relecture de la tâche 1, étape 9 (`NotificationService.notify` dans la transaction, livraison via `afterCommit` uniquement) et vérification manuelle de la tâche 3, étape 6.
2. **Type critique contre réglage coupé** :
   - un élève qui a coupé « séance annulée » par un `PUT` forgé, ou qui a coupé « séance modifiée », reçoit toujours le push d'annulation et de retrait de groupe ;
   - il ne reçoit plus celui de modification ;
   - la cloche reçoit tout.
   
   → Relecture de la tâche 1, étape 7 (`NotificationPrefs.pushEnabled` et `update` ignorent les critiques) et vérification manuelle de la tâche 11 (§9.2, §9.3).
3. **Changement de compte ou coupure réseau côté navigateur** :
   - après déconnexion puis connexion d'un autre compte, aucune notification ni aucun toast du premier ;
   - après un arrêt du backend d'une minute, le flux se reconnecte (1, 2, 4… 30 s, immédiatement au retour de l'onglet) sans double connexion, et le compteur est juste.
   
   → Relecture de la tâche 5, étape 5 (`stop()` vide l'état et incrémente `generation`, `AbortController`) et vérification manuelle de la tâche 11 (§9.4, §9.6).
4. **Heure de Tunis autour de minuit et créneaux passés** :
   - une séance à 23:30 (22:30 UTC) apparaît le bon jour dans la vue mois et dans le flux ICS (`DTSTART;TZID=Africa/Tunis:…T233000`) ;
   - un créneau de la grille dont le début est passé, en heure de Tunis, n'est pas un bouton.
   
   → Vérifications manuelles de la tâche 8, étape 5 et de la tâche 9, étape 9.
5. **Flux ICS régénéré ou contenant des mineurs** :
   - l'ancien jeton répond 404 après régénération ;
   - un jeton mal formé répond 404 sans requête en base ;
   - le flux ne contient aucun nom d'élève ni lien de salle ;
   - une séance annulée porte `STATUS:CANCELLED`.
   
   → Relecture et vérification manuelle (`curl`) de la tâche 9, étape 9.

---

## Structure des fichiers

```
elearn-backend/
  src/main/resources/db/migration/V15__notifications_calendar.sql   notification, notification_pref, calendar_feed
  src/main/resources/application.yml                 + elearn.calendar.public-api-url
  src/main/java/tn/elearn/
    notifications/inbox/                              package-info (@NamedInterface "inbox"), NotificationType,
                                                      Notifier, NotificationParams
    notifications/internal/                           NotificationEntity, NotificationRepository, NotificationService
                                                      (implémente Notifier), NotificationDelivery (@Async : SSE + push),
                                                      NotificationPrefs (JDBC), NotificationPurge, SseHub,
                                                      PushMessage, PushNotifier (déplacés de push/), PushTexts (13 types),
                                                      GroupNotificationListener
    notifications/push/                               PushSender, PushEndpoint, PushResult (inchangés) ;
                                                      PushKind, PushMessage, PushNotifier supprimés
    notifications/web/                                NotificationsController, NotificationView, NotificationPage,
                                                      UnreadCount, NotificationPrefView, NotificationPrefUpdate
    groups/                                           MemberJoined (+ byTeacher), MemberRemoved, ConsentGranted
    groups/internal/                                  JoinService, MembershipService, ConsentService (publication)
    identity/                                         UserDirectory (+ findParentIdsByEmail)
    identity/internal/AppUserRepository.java          + findParentIdsByEmail
    live/internal/                                    LiveNotifications (Notifier), PlanningService, AbsenceNoticeService,
                                                      AttendanceService, SummaryService, AgendaService (+ sessionsForFeed),
                                                      LiveSessionEntity (+ getVersion), CalendarProperties,
                                                      CalendarFeedEntity, CalendarFeedRepository, CalendarFeedService, IcsWriter
    live/web/                                         CalendarController, CalendarFeedView
    shared/                                           SecurityConfig (ASYNC + .ics publics), GlobalExceptionHandler
                                                      (déconnexion SSE silencieuse)
  src/test/java/tn/elearn/notifications/push/         PushNotifierTest, PushSubscriptionTest : imports adaptés seulement
  openapi/openapi.json                                régénéré

elearn-frontend/
  public/i18n/fr.json, ar.json                        + notifications.*, live.agenda.{view,month,filter,slot*,weekEmpty},
                                                      profile.calendar.*
  src/app/core/api/api.types.ts, schema.d.ts          + types notifications et calendrier
  src/app/core/notifications/                         notifications.api.ts, sse-parser.ts, notification-text.ts,
                                                      notifications.service.ts, notification-list.component.ts,
                                                      notification-bell.component.ts, notifications.page.ts,
                                                      notification-prefs.component.ts
  src/app/core/auth/auth.service.ts                   arrêt des notifications à la déconnexion
  src/app/app.ts, app.html, app.routes.ts             démarrage et arrêt du service, cloche, route /notifications
  src/app/features/profile/                           profile.page.ts (sections), calendar.api.ts,
                                                      calendar-feed.component.ts
  src/app/features/live/                              live-time.ts (+ mois), group-color.ts, agenda-prefs.ts,
                                                      group-filter.component.ts, month-grid.component.ts,
                                                      month-compact.component.ts, agenda.page.ts, week-grid.component.ts,
                                                      session-row.component.ts, plan.page.ts
```

---

# Livraison N1 : backend notifications

## Task 1: Backend — migration V15, façade `inbox`, enregistrement, livraison après commit (SSE + push), réglages, purge, bascule de `live`

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V15__notifications_calendar.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/inbox/package-info.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/inbox/NotificationType.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/inbox/Notifier.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/inbox/NotificationParams.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/NotificationView.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/NotificationPage.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/UnreadCount.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/NotificationPrefView.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/NotificationPrefUpdate.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationEntity.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationRepository.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/SseHub.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationPrefs.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/PushMessage.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/PushNotifier.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationDelivery.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationService.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationPurge.java`
- Modify (réécriture complète): `elearn-backend/src/main/java/tn/elearn/notifications/internal/PushTexts.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/notifications/push/package-info.java`
- Delete: `elearn-backend/src/main/java/tn/elearn/notifications/push/PushKind.java`, `.../push/PushMessage.java`, `.../push/PushNotifier.java`
- Modify (réécriture complète): `elearn-backend/src/main/java/tn/elearn/live/internal/LiveNotifications.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/AttendanceService.java` (envoi des absents)
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/SummaryService.java` (envoi du résumé)
- Modify (imports uniquement): `elearn-backend/src/test/java/tn/elearn/notifications/push/PushNotifierTest.java`, `.../push/PushSubscriptionTest.java`

**Interfaces:**
- Consumes (existant) : `PushSender.send(PushEndpoint, String) : PushResult`, `PushSubscriptionRepository.findByUserId(String)`, `UserDirectory.localeOf(String)`, `UserDirectory.displayNames(Collection<String>)`, `GroupDirectory.activeMemberIds(UUID)`, `GroupDirectory.find(UUID) : Optional<GroupSummary>`, `ParentLinks.activeParentsOf(String)`.
- Produces :
  - `tn.elearn.notifications.inbox.NotificationType` (13 valeurs, `boolean critical()`)
  - `tn.elearn.notifications.inbox.Notifier` : `void notify(Collection<String> recipientIds, NotificationType type, Map<String,String> params, String url, String tag)` et `default void notify(Collection<String>, NotificationType, Map<String,String>, String url)`
  - `tn.elearn.notifications.inbox.NotificationParams.firstName(String displayName) : String`
  - `tn.elearn.notifications.internal.NotificationService` (public) : `NotificationPage list(String userId, @Nullable Instant before, int limit)`, `long unreadCount(String userId)`, `void markRead(String userId, UUID id)`, `void markAllRead(String userId)`
  - `tn.elearn.notifications.internal.NotificationPrefs` (public) : `boolean pushEnabled(String userId, NotificationType type)`, `List<NotificationPrefView> list(String userId)`, `void update(String userId, List<NotificationPrefUpdate> updates)`
  - `tn.elearn.notifications.internal.SseHub` (public) : `SseEmitter open(String userId)`, `void send(String userId, String event, Object data)`, `void sendTo(String userId, SseEmitter emitter, String event, Object data)`, `boolean isConnected(String userId)`
  - DTO `web` : `NotificationView(UUID id, NotificationType type, Map<String,String> params, String url, Instant createdAt, boolean read)` avec `static NotificationView of(NotificationEntity)`, `NotificationPage(List<NotificationView> items, boolean hasMore)`, `UnreadCount(long count)`, `NotificationPrefView(NotificationType type, boolean critical, boolean pushEnabled)`, `NotificationPrefUpdate(NotificationType type, boolean pushEnabled)`
  - `tn.elearn.live.internal.LiveNotifications` (public) : `reminder30(LiveSessionEntity)`, `starting(LiveSessionEntity)`, `summary(LiveSessionEntity)`, `absentParents(LiveSessionEntity, List<String>)`, `scheduled(List<LiveSessionEntity> created, boolean weekly, String actorId)`, `updated(LiveSessionEntity, boolean weekly, String actorId)`, `cancelled(LiveSessionEntity, boolean weekly, String actorId)`, `absenceNoticed(LiveSessionEntity, String studentId)`, `attendanceValidated(LiveSessionEntity, Map<String, AttendanceStatus>)`

- [ ] **Step 1: Migration V15**

Créer `src/main/resources/db/migration/V15__notifications_calendar.sql` :

```sql
-- Notifications de l'application (cloche, temps réel, Web Push) et flux calendrier ICS.
-- user_id = sub Keycloak ; pas de clé étrangère vers app_user (tables de modules différents).

create table notification (
    id         uuid         primary key,
    user_id    varchar(64)  not null,
    type       varchar(40)  not null,
    params     jsonb        not null default '{}'::jsonb,
    url        varchar(300) not null,
    created_at timestamptz  not null default now(),
    read_at    timestamptz
);

create index idx_notification_user_created on notification (user_id, created_at desc);
create index idx_notification_user_unread on notification (user_id) where read_at is null;

-- absence de ligne = push activé
create table notification_pref (
    user_id      varchar(64) not null,
    type         varchar(40) not null,
    push_enabled boolean     not null,
    primary key (user_id, type)
);

-- token_hash = SHA-256 hexadécimal du jeton ; le jeton clair n'est jamais stocké
create table calendar_feed (
    user_id    varchar(64) primary key,
    token_hash varchar(64) not null unique,
    created_at timestamptz not null default now()
);
```

- [ ] **Step 2: Façade `inbox`**

`src/main/java/tn/elearn/notifications/inbox/package-info.java` :

```java
/** Notifications de l'application (cloche, temps réel, Web Push) : seule API du module utilisée par les autres modules. */
@org.springframework.modulith.NamedInterface("inbox")
package tn.elearn.notifications.inbox;
```

`src/main/java/tn/elearn/notifications/inbox/NotificationType.java` :

```java
package tn.elearn.notifications.inbox;

/** Types de notification. Un type critique est toujours poussé, même si l'utilisateur a coupé son push. */
public enum NotificationType {
    LIVE_REMINDER_30, LIVE_STARTING, LIVE_SCHEDULED, LIVE_UPDATED, LIVE_CANCELLED,
    LIVE_ABSENT, LIVE_SUMMARY, ABSENCE_NOTICED, ATTENDANCE_VALIDATED,
    MEMBER_JOINED, CONSENT_REQUESTED, CONSENT_GRANTED, MEMBER_REMOVED;

    public boolean critical() {
        return this == LIVE_CANCELLED || this == MEMBER_REMOVED;
    }
}
```

`src/main/java/tn/elearn/notifications/inbox/Notifier.java` :

```java
package tn.elearn.notifications.inbox;

import java.util.Collection;
import java.util.Map;

/**
 * Enregistre une notification par destinataire dans la transaction courante (ou dans sa propre transaction hors
 * transaction) ; diffusion SSE et Web Push après commit. Destinataires dédoublonnés ; l'appelant retire lui-même
 * l'auteur de l'action. params : valeurs d'affichage uniquement (jamais de secret).
 */
public interface Notifier {

    /** tag : une notification push remplace la précédente de même tag sur l'appareil (séance, ou séance:élève). */
    void notify(Collection<String> recipientIds, NotificationType type, Map<String, String> params, String url, String tag);

    default void notify(Collection<String> recipientIds, NotificationType type, Map<String, String> params, String url) {
        notify(recipientIds, type, params, url, url);
    }
}
```

`src/main/java/tn/elearn/notifications/inbox/NotificationParams.java` :

```java
package tn.elearn.notifications.inbox;

/** Aides de construction des paramètres d'affichage. */
public final class NotificationParams {

    private NotificationParams() {}

    /** Premier mot du nom affiché (le « prénom ») ; chaîne vide si inconnu. */
    public static String firstName(String displayName) {
        if (displayName == null) return "";
        String trimmed = displayName.trim();
        int space = trimmed.indexOf(' ');
        return space < 0 ? trimmed : trimmed.substring(0, space);
    }
}
```

- [ ] **Step 3: DTO exposés (`notifications/web`)**

`NotificationView.java` :

```java
package tn.elearn.notifications.web;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.internal.NotificationEntity;

/** Une notification de la cloche ; le texte est traduit côté client à partir de type et params. */
public record NotificationView(UUID id, NotificationType type, Map<String, String> params, String url, Instant createdAt, boolean read) {

    public static NotificationView of(NotificationEntity n) {
        return new NotificationView(n.getId(), n.getType(), Map.copyOf(n.getParams()), n.getUrl(), n.getCreatedAt(), n.getReadAt() != null);
    }
}
```

`NotificationPage.java` :

```java
package tn.elearn.notifications.web;

import java.util.List;

public record NotificationPage(List<NotificationView> items, boolean hasMore) {}
```

`UnreadCount.java` :

```java
package tn.elearn.notifications.web;

public record UnreadCount(long count) {}
```

`NotificationPrefView.java` :

```java
package tn.elearn.notifications.web;

import tn.elearn.notifications.inbox.NotificationType;

/** critical : push toujours envoyé, réglage non modifiable. */
public record NotificationPrefView(NotificationType type, boolean critical, boolean pushEnabled) {}
```

`NotificationPrefUpdate.java` :

```java
package tn.elearn.notifications.web;

import tn.elearn.notifications.inbox.NotificationType;

public record NotificationPrefUpdate(NotificationType type, boolean pushEnabled) {}
```

- [ ] **Step 4: Entité et dépôt**

`src/main/java/tn/elearn/notifications/internal/NotificationEntity.java` :

```java
package tn.elearn.notifications.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;
import tn.elearn.notifications.inbox.NotificationType;

@Entity
@Table(name = "notification")
public class NotificationEntity {

    @Id
    private UUID id;

    @Column(name = "user_id", nullable = false)
    private String userId;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false)
    private NotificationType type;

    @JdbcTypeCode(SqlTypes.JSON)
    @Column(nullable = false, columnDefinition = "jsonb")
    private Map<String, String> params;

    @Column(nullable = false)
    private String url;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    @Column(name = "read_at")
    private Instant readAt;

    protected NotificationEntity() {}

    public NotificationEntity(String userId, NotificationType type, Map<String, String> params, String url, Instant createdAt) {
        this.id = UUID.randomUUID();
        this.userId = userId;
        this.type = type;
        this.params = new HashMap<>(params);
        this.url = url;
        this.createdAt = createdAt;
    }

    /** Idempotent : la première lecture compte. */
    public void markRead(Instant now) {
        if (readAt == null) readAt = now;
    }

    public UUID getId() { return id; }
    public String getUserId() { return userId; }
    public NotificationType getType() { return type; }
    public Map<String, String> getParams() { return params; }
    public String getUrl() { return url; }
    public Instant getCreatedAt() { return createdAt; }
    public Instant getReadAt() { return readAt; }
}
```

`src/main/java/tn/elearn/notifications/internal/NotificationRepository.java` :

```java
package tn.elearn.notifications.internal;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.UUID;
import org.springframework.data.domain.Limit;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

public interface NotificationRepository extends JpaRepository<NotificationEntity, UUID> {

    List<NotificationEntity> findByUserIdOrderByCreatedAtDescIdDesc(String userId, Limit limit);

    List<NotificationEntity> findByUserIdAndCreatedAtBeforeOrderByCreatedAtDescIdDesc(String userId, Instant before, Limit limit);

    long countByUserIdAndReadAtIsNull(String userId);

    Optional<NotificationEntity> findByIdAndUserId(UUID id, String userId);

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Query("update NotificationEntity n set n.readAt = :now where n.userId = :userId and n.readAt is null")
    int markAllRead(String userId, Instant now);

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Query("delete from NotificationEntity n where n.createdAt < :cutoff")
    int deleteCreatedBefore(Instant cutoff);
}
```

- [ ] **Step 5: Registre SSE `SseHub`**

`src/main/java/tn/elearn/notifications/internal/SseHub.java` :

```java
package tn.elearn.notifications.internal;

import jakarta.annotation.PreDestroy;
import java.io.IOException;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

/**
 * Connexions SSE ouvertes, par utilisateur, en mémoire (locale à l'instance : un relais Postgres LISTEN/NOTIFY se
 * brancherait ici seulement). Au plus 5 connexions par utilisateur (la plus ancienne est fermée) ; délai de 30 min,
 * le client se reconnecte ; commentaire « ping » toutes les 25 s pour que les proxys ne coupent pas la connexion.
 */
@Component
public class SseHub {

    static final Duration TIMEOUT = Duration.ofMinutes(30);
    static final int MAX_PER_USER = 5;
    static final long PING_SECONDS = 25;
    private static final Logger log = LoggerFactory.getLogger(SseHub.class);

    private final ConcurrentHashMap<String, ConcurrentLinkedDeque<SseEmitter>> byUser = new ConcurrentHashMap<>();
    private final ScheduledExecutorService pinger = Executors.newSingleThreadScheduledExecutor(runnable -> {
        Thread thread = new Thread(runnable, "sse-ping");
        thread.setDaemon(true);
        return thread;
    });

    SseHub() {
        pinger.scheduleAtFixedRate(this::pingAll, PING_SECONDS, PING_SECONDS, TimeUnit.SECONDS);
    }

    public SseEmitter open(String userId) {
        SseEmitter emitter = new SseEmitter(TIMEOUT.toMillis());
        List<SseEmitter> evicted = new ArrayList<>();
        byUser.compute(userId, (key, current) -> {
            ConcurrentLinkedDeque<SseEmitter> deque = current != null ? current : new ConcurrentLinkedDeque<>();
            deque.addLast(emitter);
            while (deque.size() > MAX_PER_USER) evicted.add(deque.pollFirst());
            return deque;
        });
        evicted.forEach(SseHub::closeQuietly);
        emitter.onCompletion(() -> remove(userId, emitter));
        emitter.onTimeout(() -> {
            remove(userId, emitter);
            closeQuietly(emitter);
        });
        emitter.onError(error -> remove(userId, emitter));
        return emitter;
    }

    public boolean isConnected(String userId) {
        return byUser.containsKey(userId);
    }

    /** Envoie l'événement à toutes les connexions de l'utilisateur ; une connexion en erreur est retirée. */
    public void send(String userId, String event, Object data) {
        ConcurrentLinkedDeque<SseEmitter> deque = byUser.get(userId);
        if (deque == null) return;
        for (SseEmitter emitter : deque) sendTo(userId, emitter, event, data);
    }

    public void sendTo(String userId, SseEmitter emitter, String event, Object data) {
        // un constructeur d'événement ne se réutilise pas : un par connexion
        deliver(userId, emitter, SseEmitter.event().name(event).data(data, MediaType.APPLICATION_JSON));
    }

    private void deliver(String userId, SseEmitter emitter, SseEmitter.SseEventBuilder event) {
        try {
            emitter.send(event);
        } catch (IOException | IllegalStateException e) {
            // client parti : Spring termine la requête asynchrone ; on oublie seulement la connexion
            remove(userId, emitter);
        }
    }

    private void pingAll() {
        try {
            byUser.forEach((userId, deque) -> deque.forEach(emitter -> deliver(userId, emitter, SseEmitter.event().comment("ping"))));
        } catch (RuntimeException e) {
            // une exception arrêterait scheduleAtFixedRate
            log.warn("SSE ping failed", e);
        }
    }

    private void remove(String userId, SseEmitter emitter) {
        byUser.computeIfPresent(userId, (key, deque) -> {
            deque.remove(emitter);
            return deque.isEmpty() ? null : deque;
        });
    }

    private static void closeQuietly(SseEmitter emitter) {
        try {
            emitter.complete();
        } catch (RuntimeException ignored) {
            // déjà terminée
        }
    }

    @PreDestroy
    void shutdown() {
        pinger.shutdownNow();
        byUser.values().forEach(deque -> deque.forEach(SseHub::closeQuietly));
        byUser.clear();
    }
}
```

- [ ] **Step 6: Push interne (`PushMessage`, `PushNotifier`, `PushTexts`)**

Supprimer `src/main/java/tn/elearn/notifications/push/PushKind.java`, `push/PushMessage.java` et `push/PushNotifier.java`.

Remplacer le contenu de `src/main/java/tn/elearn/notifications/push/package-info.java` par :

```java
/** Port Web Push (VAPID) : PushSender, remplacé par un double dans les tests. Les autres modules passent par « inbox ». */
@org.springframework.modulith.NamedInterface("push")
package tn.elearn.notifications.push;
```

Créer `src/main/java/tn/elearn/notifications/internal/PushMessage.java` :

```java
package tn.elearn.notifications.internal;

import java.util.Map;
import tn.elearn.notifications.inbox.NotificationType;

/** params : valeurs des {placeholders} du texte ; url : page ouverte au clic ; tag : une notification remplace la précédente de même tag. */
public record PushMessage(NotificationType kind, Map<String, String> params, String url, String tag) {}
```

Créer `src/main/java/tn/elearn/notifications/internal/PushNotifier.java` (code de l'ancien `push/PushNotifier`, paquet et imports changés) :

```java
package tn.elearn.notifications.internal;

import java.util.Collection;
import java.util.LinkedHashSet;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.DefaultTransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;
import tn.elearn.identity.UserDirectory;
import tn.elearn.notifications.push.PushEndpoint;
import tn.elearn.notifications.push.PushResult;
import tn.elearn.notifications.push.PushSender;

/** Envoie un message à tous les appareils des utilisateurs, dans la langue de leur profil. Ne lève jamais. */
@Service
public class PushNotifier {

    private static final Logger log = LoggerFactory.getLogger(PushNotifier.class);

    private final PushSubscriptionRepository subscriptions;
    private final PushSender sender;
    private final UserDirectory directory;
    private final TransactionTemplate cleanup;

    PushNotifier(PushSubscriptionRepository subscriptions, PushSender sender, UserDirectory directory, PlatformTransactionManager txManager) {
        // la suppression d'un abonnement périmé a sa propre transaction : l'appelant est après commit (autre fil, sans transaction)
        this.cleanup = new TransactionTemplate(txManager, new DefaultTransactionDefinition(TransactionDefinition.PROPAGATION_REQUIRES_NEW));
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
                if (result == PushResult.EXPIRED) removeExpired(sub);
                else if (result == PushResult.DELIVERED) delivered++;
            }
        }
        return delivered;
    }

    private void removeExpired(PushSubscriptionEntity sub) {
        try {
            cleanup.executeWithoutResult(status -> subscriptions.delete(sub));
        } catch (RuntimeException e) {
            log.warn("Could not delete expired push subscription", e);
        }
    }
}
```

Remplacer tout le contenu de `src/main/java/tn/elearn/notifications/internal/PushTexts.java` :

```java
package tn.elearn.notifications.internal;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeParseException;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import tn.elearn.notifications.inbox.NotificationType;

/**
 * Textes FR/AR des notifications push (formulations neutres en genre) et charge utile au format ngsw.
 * Paramètres dérivés : {time}, {date} et {when} depuis startsAt (heure de Tunis), {status} traduit.
 */
public final class PushTexts {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static final ZoneId TUNIS = ZoneId.of("Africa/Tunis");
    private static final DateTimeFormatter TIME = DateTimeFormatter.ofPattern("HH:mm");
    private static final DateTimeFormatter DATE_FR = DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.FRENCH);
    private static final DateTimeFormatter DATE_AR = DateTimeFormatter.ofPattern("EEEE d MMMM", Locale.forLanguageTag("ar-TN"));

    private static final Map<NotificationType, String[]> FR = Map.ofEntries(
            Map.entry(NotificationType.LIVE_REMINDER_30, new String[] {"{title} commence dans 30 min", "Avec {teacher}, à {time}."}),
            Map.entry(NotificationType.LIVE_STARTING, new String[] {"{title} commence", "{teacher} t’attend. Touche pour rejoindre."}),
            Map.entry(NotificationType.LIVE_SCHEDULED, new String[] {"Nouvelle séance : {title}", "{group} · {when}."}),
            Map.entry(NotificationType.LIVE_UPDATED, new String[] {"Séance modifiée : {title}", "{group} · nouveau créneau {when}."}),
            Map.entry(NotificationType.LIVE_CANCELLED, new String[] {"Séance annulée : {title}", "{group} · {when}."}),
            Map.entry(NotificationType.LIVE_ABSENT, new String[] {"Absence à la séance {title}", "L’absence de {student} a été enregistrée pour la séance {title}."}),
            Map.entry(NotificationType.LIVE_SUMMARY, new String[] {"Résumé disponible : {title}", "Le devoir et le support de la séance sont en ligne."}),
            Map.entry(NotificationType.ABSENCE_NOTICED, new String[] {"Absence prévenue : {student}", "Absence de {student} prévenue pour {title}, {when}."}),
            Map.entry(NotificationType.ATTENDANCE_VALIDATED, new String[] {"Présence enregistrée : {title}", "Statut : {status}."}),
            Map.entry(NotificationType.MEMBER_JOINED, new String[] {"Nouvel élève dans {group}", "{student} a rejoint le groupe."}),
            Map.entry(NotificationType.CONSENT_REQUESTED, new String[] {"Autorisation demandée pour {student}",
                    "{student} demande à rejoindre {group} avec {teacher}. Le lien de validation est dans votre e-mail."}),
            Map.entry(NotificationType.CONSENT_GRANTED, new String[] {"Autorisation reçue : {student}", "{student} peut rejoindre {group}."}),
            Map.entry(NotificationType.MEMBER_REMOVED, new String[] {"Retrait du groupe {group}", "{student} ne fait plus partie du groupe {group}."}));

    private static final Map<NotificationType, String[]> AR = Map.ofEntries(
            Map.entry(NotificationType.LIVE_REMINDER_30, new String[] {"{title} تبدأ بعد 30 دقيقة", "مع {teacher}، على الساعة {time}."}),
            Map.entry(NotificationType.LIVE_STARTING, new String[] {"{title} تبدأ الآن", "{teacher} في انتظارك. المس للانضمام."}),
            Map.entry(NotificationType.LIVE_SCHEDULED, new String[] {"حصّة جديدة: {title}", "{group} · {when}."}),
            Map.entry(NotificationType.LIVE_UPDATED, new String[] {"تعديل حصّة: {title}", "{group} · الموعد الجديد {when}."}),
            Map.entry(NotificationType.LIVE_CANCELLED, new String[] {"إلغاء حصّة: {title}", "{group} · {when}."}),
            Map.entry(NotificationType.LIVE_ABSENT, new String[] {"غياب عن حصّة {title}", "سُجّل غياب {student} عن حصّة {title}."}),
            Map.entry(NotificationType.LIVE_SUMMARY, new String[] {"الملخّص متوفّر: {title}", "واجب الحصّة ومحتواها متاحان الآن."}),
            Map.entry(NotificationType.ABSENCE_NOTICED, new String[] {"إعلام بغياب: {student}", "إعلام بغياب {student} عن {title}، {when}."}),
            Map.entry(NotificationType.ATTENDANCE_VALIDATED, new String[] {"تسجيل الحضور: {title}", "الحالة: {status}."}),
            Map.entry(NotificationType.MEMBER_JOINED, new String[] {"انضمام إلى {group}", "انضمام {student} إلى المجموعة."}),
            Map.entry(NotificationType.CONSENT_REQUESTED, new String[] {"طلب موافقة: {student}",
                    "طلب انضمام {student} إلى {group} مع {teacher}. رابط الموافقة في بريدك الإلكتروني."}),
            Map.entry(NotificationType.CONSENT_GRANTED, new String[] {"موافقة وليّ الأمر: {student}", "يمكن لـ {student} الانضمام إلى {group}."}),
            Map.entry(NotificationType.MEMBER_REMOVED, new String[] {"الخروج من المجموعة {group}", "تمّ سحب {student} من المجموعة {group}."}));

    private static final Map<String, String[]> STATUS = Map.of(
            "PRESENT", new String[] {"à l’heure", "في الموعد"},
            "LATE", new String[] {"en retard", "تأخير"},
            "ABSENT", new String[] {"absence", "غياب"},
            "EXCUSED", new String[] {"absence excusée", "غياب مبرَّر"});

    private PushTexts() {}

    public static String payload(PushMessage message, String locale) {
        boolean ar = "ar".equals(locale);
        String[] texts = (ar ? AR : FR).get(message.kind());
        Map<String, String> params = derived(message.params(), ar);
        Map<String, Object> notification = Map.of(
                "title", fill(texts[0], params),
                "body", fill(texts[1], params),
                "tag", message.tag(),
                "data", Map.of("url", message.url(),
                        "onActionClick", Map.of("default", Map.of("operation", "navigateLastFocusedOrOpen", "url", message.url()))));
        try {
            return JSON.writeValueAsString(Map.of("notification", notification));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException(e);
        }
    }

    static Map<String, String> derived(Map<String, String> source, boolean ar) {
        Map<String, String> params = new HashMap<>(source);
        String startsAt = params.get("startsAt");
        if (startsAt != null) {
            try {
                ZonedDateTime at = Instant.parse(startsAt).atZone(TUNIS);
                params.putIfAbsent("time", at.format(TIME));
                params.putIfAbsent("date", at.format(ar ? DATE_AR : DATE_FR));
                boolean weekly = "weekly".equals(params.get("repeat"));
                String when = ar
                        ? (weekly ? "كلّ أسبوع ابتداءً من {date} على الساعة {time}" : "يوم {date} على الساعة {time}")
                        : (weekly ? "chaque semaine à partir du {date} à {time}" : "le {date} à {time}");
                params.putIfAbsent("when", fill(when, params));
            } catch (DateTimeParseException ignored) {
                // date illisible : textes sans date
            }
        }
        String[] status = STATUS.get(params.get("status"));
        if (status != null) params.put("status", status[ar ? 1 : 0]);
        return params;
    }

    static String fill(String template, Map<String, String> params) {
        String out = template;
        for (Map.Entry<String, String> p : params.entrySet()) out = out.replace("{" + p.getKey() + "}", p.getValue());
        return out.replaceAll("\\{[a-zA-Z]+\\}", "");
    }
}
```

- [ ] **Step 7: Réglages push (`NotificationPrefs`)**

`src/main/java/tn/elearn/notifications/internal/NotificationPrefs.java` :

```java
package tn.elearn.notifications.internal;

import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.springframework.jdbc.core.RowCallbackHandler;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.web.NotificationPrefUpdate;
import tn.elearn.notifications.web.NotificationPrefView;

/** Réglages du push par type (table notification_pref) ; absence de ligne = push activé ; la cloche reçoit toujours tout. */
@Component
public class NotificationPrefs {

    private final NamedParameterJdbcTemplate jdbc;

    NotificationPrefs(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** Un type critique est toujours poussé, quelle que soit la ligne en base. */
    public boolean pushEnabled(String userId, NotificationType type) {
        if (type.critical()) return true;
        List<Boolean> rows = jdbc.queryForList("select push_enabled from notification_pref where user_id = :userId and type = :type",
                Map.of("userId", userId, "type", type.name()), Boolean.class);
        return rows.isEmpty() || Boolean.TRUE.equals(rows.get(0));
    }

    /** Tous les types, dans l'ordre de l'énumération. */
    public List<NotificationPrefView> list(String userId) {
        Map<String, Boolean> stored = new HashMap<>();
        jdbc.query("select type, push_enabled from notification_pref where user_id = :userId", Map.of("userId", userId),
                (RowCallbackHandler) rs -> stored.put(rs.getString("type"), rs.getBoolean("push_enabled")));
        return Arrays.stream(NotificationType.values())
                .map(t -> new NotificationPrefView(t, t.critical(), t.critical() || stored.getOrDefault(t.name(), true)))
                .toList();
    }

    /** Les types critiques et les entrées sans type sont ignorés. */
    @Transactional
    public void update(String userId, List<NotificationPrefUpdate> updates) {
        if (updates == null) return;
        for (NotificationPrefUpdate update : updates) {
            if (update == null || update.type() == null || update.type().critical()) continue;
            jdbc.update("""
                    insert into notification_pref (user_id, type, push_enabled) values (:userId, :type, :pushEnabled)
                    on conflict (user_id, type) do update set push_enabled = excluded.push_enabled""",
                    Map.of("userId", userId, "type", update.type().name(), "pushEnabled", update.pushEnabled()));
        }
    }
}
```

- [ ] **Step 8: Livraison asynchrone (`NotificationDelivery`)**

`src/main/java/tn/elearn/notifications/internal/NotificationDelivery.java` :

```java
package tn.elearn.notifications.internal;

import java.util.List;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Component;
import tn.elearn.notifications.web.NotificationView;
import tn.elearn.notifications.web.UnreadCount;

/**
 * Après commit, sur l'exécuteur @Async : événement SSE « notification » puis « unread » pour chaque destinataire
 * connecté, puis Web Push (sauf réglage coupé pour un type non critique). Une erreur est journalisée, jamais renvoyée.
 */
@Component
class NotificationDelivery {

    private static final Logger log = LoggerFactory.getLogger(NotificationDelivery.class);

    private final SseHub hub;
    private final NotificationRepository notifications;
    private final NotificationPrefs prefs;
    private final PushNotifier push;

    NotificationDelivery(SseHub hub, NotificationRepository notifications, NotificationPrefs prefs, PushNotifier push) {
        this.hub = hub;
        this.notifications = notifications;
        this.prefs = prefs;
        this.push = push;
    }

    @Async
    public void deliver(List<NotificationEntity> saved, String tag) {
        for (NotificationEntity n : saved) {
            try {
                if (hub.isConnected(n.getUserId())) {
                    hub.send(n.getUserId(), "notification", NotificationView.of(n));
                    hub.send(n.getUserId(), "unread", new UnreadCount(notifications.countByUserIdAndReadAtIsNull(n.getUserId())));
                }
            } catch (RuntimeException e) {
                log.warn("SSE delivery failed for notification {}", n.getId(), e);
            }
            try {
                if (prefs.pushEnabled(n.getUserId(), n.getType())) {
                    push.notify(List.of(n.getUserId()), new PushMessage(n.getType(), n.getParams(), withNotificationId(n.getUrl(), n.getId()), tag));
                }
            } catch (RuntimeException e) {
                log.warn("Push delivery failed for notification {}", n.getId(), e);
            }
        }
    }

    /** L'URL du push porte l'id de notification : l'application la marque lue à l'ouverture. */
    static String withNotificationId(String url, UUID id) {
        return url + (url.contains("?") ? "&" : "?") + "n=" + id;
    }
}
```

- [ ] **Step 9: `NotificationService` (implémentation de `Notifier`, lecture, marquage)**

`src/main/java/tn/elearn/notifications/internal/NotificationService.java` :

```java
package tn.elearn.notifications.internal;

import java.time.Clock;
import java.time.Instant;
import java.util.Collection;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.domain.Limit;
import org.springframework.lang.Nullable;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.inbox.Notifier;
import tn.elearn.notifications.web.NotificationPage;
import tn.elearn.notifications.web.NotificationView;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
public class NotificationService implements Notifier {

    static final int MAX_LIMIT = 50;
    private static final Logger log = LoggerFactory.getLogger(NotificationService.class);

    private final NotificationRepository notifications;
    private final NotificationDelivery delivery;
    private final Clock clock;

    NotificationService(NotificationRepository notifications, NotificationDelivery delivery, Clock clock) {
        this.notifications = notifications;
        this.delivery = delivery;
        this.clock = clock;
    }

    /**
     * Dans la transaction de l'action métier (ou la sienne, depuis le planificateur) : si l'action échoue, rien n'est
     * enregistré ni envoyé. La diffusion n'est lancée qu'après commit.
     */
    @Override
    @Transactional
    public void notify(Collection<String> recipientIds, NotificationType type, Map<String, String> params, String url, String tag) {
        LinkedHashSet<String> recipients = new LinkedHashSet<>();
        recipientIds.stream().filter(Objects::nonNull).filter(id -> !id.isBlank()).forEach(recipients::add);
        if (recipients.isEmpty()) return;
        Instant now = clock.instant();
        Map<String, String> safeParams = params == null ? Map.of() : params;
        List<NotificationEntity> saved = notifications.saveAll(recipients.stream()
                .map(userId -> new NotificationEntity(userId, type, safeParams, url, now))
                .toList());
        afterCommit(() -> delivery.deliver(saved, tag == null ? url : tag));
    }

    @Transactional(readOnly = true)
    public NotificationPage list(String userId, @Nullable Instant before, int limit) {
        int size = Math.max(1, Math.min(limit, MAX_LIMIT));
        List<NotificationEntity> rows = before == null
                ? notifications.findByUserIdOrderByCreatedAtDescIdDesc(userId, Limit.of(size + 1))
                : notifications.findByUserIdAndCreatedAtBeforeOrderByCreatedAtDescIdDesc(userId, before, Limit.of(size + 1));
        List<NotificationView> items = rows.stream().limit(size).map(NotificationView::of).toList();
        return new NotificationPage(items, rows.size() > size);
    }

    @Transactional(readOnly = true)
    public long unreadCount(String userId) {
        return notifications.countByUserIdAndReadAtIsNull(userId);
    }

    /** Idempotent ; la notification d'un autre utilisateur répond 404 (rien n'est révélé). */
    @Transactional
    public void markRead(String userId, UUID id) {
        notifications.findByIdAndUserId(id, userId)
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND, "Notification not found"))
                .markRead(clock.instant());
    }

    @Transactional
    public void markAllRead(String userId) {
        notifications.markAllRead(userId, clock.instant());
    }

    private static void afterCommit(Runnable action) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) {
            safely(action);
            return;
        }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                safely(action);
            }
        });
    }

    /** L'état est déjà enregistré : un refus de l'exécuteur est journalisé, jamais renvoyé à l'appelant. */
    private static void safely(Runnable action) {
        try {
            action.run();
        } catch (RuntimeException e) {
            log.warn("Notification delivery could not be scheduled", e);
        }
    }
}
```

**Point de relecture (Review Focus 1) :** aucun appel à `hub`, `push` ou `delivery` en dehors de `afterCommit`. Seul `saveAll` s'exécute dans la transaction. `delivery.deliver` passe par le proxy `@Async`, injecté par le constructeur : ne jamais l'appeler sur `this`.

- [ ] **Step 10: Purge nocturne**

`src/main/java/tn/elearn/notifications/internal/NotificationPurge.java` :

```java
package tn.elearn.notifications.internal;

import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

/**
 * Chaque nuit à 03:00 (Tunis) : supprime les notifications créées avant aujourd'hui − 90 jours.
 * S'appuie sur le @EnableScheduling de LiveSchedulingConfig (coupé avec elearn.live.scheduler.enabled=false).
 */
@Component
class NotificationPurge {

    static final int RETENTION_DAYS = 90;
    private static final Logger log = LoggerFactory.getLogger(NotificationPurge.class);

    private final NotificationRepository notifications;
    private final Clock clock;

    NotificationPurge(NotificationRepository notifications, Clock clock) {
        this.notifications = notifications;
        this.clock = clock;
    }

    @Scheduled(cron = "0 0 3 * * *", zone = "Africa/Tunis")
    @Transactional
    public void purge() {
        Instant cutoff = LocalDate.now(clock).minusDays(RETENTION_DAYS).atStartOfDay(clock.getZone()).toInstant();
        int deleted = notifications.deleteCreatedBefore(cutoff);
        if (deleted > 0) log.info("Purged {} notifications older than {}", deleted, cutoff);
    }
}
```

- [ ] **Step 11: Bascule de `live` vers `Notifier`**

Remplacer tout le contenu de `src/main/java/tn/elearn/live/internal/LiveNotifications.java` :

```java
package tn.elearn.live.internal;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.stereotype.Component;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.UserDirectory;
import tn.elearn.live.AttendanceStatus;
import tn.elearn.live.SessionMode;
import tn.elearn.notifications.inbox.NotificationParams;
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.inbox.Notifier;

/**
 * Notifications des séances. À appeler dans la transaction de l'action (Notifier enregistre puis diffuse après commit) ;
 * depuis le planificateur, Notifier ouvre sa propre transaction. L'auteur de l'action n'est jamais notifié.
 */
@Component
public class LiveNotifications {

    private final Notifier notifier;
    private final GroupDirectory groups;
    private final ParentLinks parentLinks;
    private final UserDirectory directory;

    LiveNotifications(Notifier notifier, GroupDirectory groups, ParentLinks parentLinks, UserDirectory directory) {
        this.notifier = notifier;
        this.groups = groups;
        this.parentLinks = parentLinks;
        this.directory = directory;
    }

    public void reminder30(LiveSessionEntity s) {
        List<String> audience = new ArrayList<>(groups.activeMemberIds(s.getGroupId()));
        audience.add(s.getTeacherId());
        notifier.notify(audience, NotificationType.LIVE_REMINDER_30, params(s), detailUrl(s), tag(s));
    }

    public void starting(LiveSessionEntity s) {
        // présentiel : pas de salle, le lien ouvre le détail de la séance
        String url = s.getMode() == SessionMode.IN_PERSON ? detailUrl(s) : detailUrl(s) + "/lobby";
        notifier.notify(groups.activeMemberIds(s.getGroupId()), NotificationType.LIVE_STARTING, params(s), url, tag(s));
    }

    public void summary(LiveSessionEntity s) {
        notifier.notify(groups.activeMemberIds(s.getGroupId()), NotificationType.LIVE_SUMMARY, params(s), detailUrl(s) + "/ended", tag(s));
    }

    public void absentParents(LiveSessionEntity s, List<String> absentStudentIds) {
        Map<String, String> names = directory.displayNames(absentStudentIds);
        for (String student : absentStudentIds) {
            Map<String, String> p = params(s);
            p.put("student", NotificationParams.firstName(names.getOrDefault(student, "")));
            notifier.notify(parentLinks.activeParentsOf(student), NotificationType.LIVE_ABSENT, p, detailUrl(s), s.getId() + ":" + student);
        }
    }

    /** Une seule notification par destinataire, même pour une série (première occurrence). */
    public void scheduled(List<LiveSessionEntity> created, boolean weekly, String actorId) {
        if (created.isEmpty()) return;
        LiveSessionEntity first = created.stream().min(Comparator.comparing(LiveSessionEntity::getStartsAt)).orElseThrow();
        notifier.notify(without(familyOf(first.getGroupId()), actorId), NotificationType.LIVE_SCHEDULED, params(first, weekly),
                detailUrl(first), tag(first));
    }

    /** s : séance de référence après modification (nouvelle date). */
    public void updated(LiveSessionEntity s, boolean weekly, String actorId) {
        notifier.notify(without(familyOf(s.getGroupId()), actorId), NotificationType.LIVE_UPDATED, params(s, weekly), detailUrl(s), tag(s));
    }

    /** s : première séance annulée ; weekly : plusieurs occurrences annulées. Type critique (toujours poussé). */
    public void cancelled(LiveSessionEntity s, boolean weekly, String actorId) {
        notifier.notify(without(familyOf(s.getGroupId()), actorId), NotificationType.LIVE_CANCELLED, params(s, weekly), detailUrl(s), tag(s));
    }

    public void absenceNoticed(LiveSessionEntity s, String studentId) {
        Map<String, String> p = params(s);
        p.put("student", NotificationParams.firstName(directory.displayNames(List.of(studentId)).getOrDefault(studentId, "")));
        notifier.notify(List.of(s.getTeacherId()), NotificationType.ABSENCE_NOTICED, p, detailUrl(s), s.getId() + ":" + studentId);
    }

    /** Une notification par élève, avec son propre statut ; jamais aux parents. */
    public void attendanceValidated(LiveSessionEntity s, Map<String, AttendanceStatus> statuses) {
        Map<String, String> names = directory.displayNames(statuses.keySet());
        statuses.forEach((student, status) -> {
            Map<String, String> p = params(s);
            p.put("student", NotificationParams.firstName(names.getOrDefault(student, "")));
            p.put("status", status.name());
            notifier.notify(List.of(student), NotificationType.ATTENDANCE_VALIDATED, p, detailUrl(s), tag(s));
        });
    }

    /** Membres actifs du groupe et leurs parents liés actifs. */
    private List<String> familyOf(UUID groupId) {
        List<String> audience = new ArrayList<>();
        for (String member : groups.activeMemberIds(groupId)) {
            audience.add(member);
            audience.addAll(parentLinks.activeParentsOf(member));
        }
        return audience;
    }

    private static List<String> without(List<String> ids, String actorId) {
        return ids.stream().filter(id -> !id.equals(actorId)).toList();
    }

    private Map<String, String> params(LiveSessionEntity s, boolean weekly) {
        Map<String, String> p = params(s);
        if (weekly) p.put("repeat", "weekly");
        return p;
    }

    private Map<String, String> params(LiveSessionEntity s) {
        Map<String, String> p = new HashMap<>();
        p.put("title", s.getTitle());
        p.put("group", groups.find(s.getGroupId()).map(GroupSummary::name).orElse(""));
        p.put("teacher", directory.displayNames(List.of(s.getTeacherId())).getOrDefault(s.getTeacherId(), ""));
        p.put("startsAt", s.getStartsAt().toString());
        return p;
    }

    private static String detailUrl(LiveSessionEntity s) {
        return "/sessions/" + s.getId();
    }

    private static String tag(LiveSessionEntity s) {
        return s.getId().toString();
    }

    /** Statuts finaux non nuls, dans l'ordre donné. */
    static Map<String, AttendanceStatus> statuses(Map<String, AttendanceStatus> source) {
        Map<String, AttendanceStatus> out = new LinkedHashMap<>();
        source.forEach((k, v) -> {
            if (v != null) out.put(k, v);
        });
        return out;
    }
}
```

Dans `src/main/java/tn/elearn/live/internal/AttendanceService.java`, remplacer :

```java
                if (!absent.isEmpty()) AfterCommit.run(() -> notifications.absentParents(s, absent));
```

par :

```java
                if (!absent.isEmpty()) notifications.absentParents(s, absent);
```

Dans `src/main/java/tn/elearn/live/internal/SummaryService.java`, remplacer :

```java
            AfterCommit.run(() -> notifications.summary(s));
```

par :

```java
            notifications.summary(s);
```

`LiveScheduler` reste inchangé : `reminder30` et `starting` sont appelés hors transaction et `Notifier.notify` (`@Transactional`) ouvre la sienne.

- [ ] **Step 12: Compiler**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile`
Expected: aucune erreur. En cas de « cannot find symbol PushKind / PushNotifier » dans `src/main`, chercher les références restantes : `grep -rn "notifications.push.Push\(Kind\|Message\|Notifier\)" src/main`. Le résultat doit être vide.

- [ ] **Step 13: Adapter les imports de deux tests existants (compilation seulement, sans les lancer)**

Dans `src/test/java/tn/elearn/notifications/push/PushNotifierTest.java` et `src/test/java/tn/elearn/notifications/push/PushSubscriptionTest.java`, ajouter après les imports `java.*` :

```java
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.internal.PushMessage;
import tn.elearn.notifications.internal.PushNotifier;
```

puis remplacer chaque occurrence de `PushKind.` par `NotificationType.` dans ces deux fichiers. Aucune autre modification : mêmes méthodes, mêmes assertions.

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test-compile`
Expected: aucune erreur (aucun test n'est exécuté).

- [ ] **Step 14: Relecture**

- `grep -rn "AfterCommit.run" src/main/java/tn/elearn/live` ne doit plus lister que `PlanningService.closeOpenRooms`.
- `NotificationDelivery.deliver` est `public` et annoté `@Async` (`@EnableAsync` est dans `shared/SharedConfig`).
- Aucun import de `tn.elearn.live` dans `tn.elearn.notifications` (pas de cycle) : `grep -rn "tn.elearn.live" src/main/java/tn/elearn/notifications` doit être vide.
- `live` n'importe de `notifications` que `notifications.inbox` : `grep -rn "tn.elearn.notifications" src/main/java/tn/elearn/live` ne doit lister que `inbox`.

- [ ] **Point de contrôle**

Créés :
- `V15__notifications_calendar.sql` ;
- `notifications/inbox/{package-info,NotificationType,Notifier,NotificationParams}.java` ;
- `notifications/web/{NotificationView,NotificationPage,UnreadCount,NotificationPrefView,NotificationPrefUpdate}.java` ;
- `notifications/internal/{NotificationEntity,NotificationRepository,SseHub,NotificationPrefs,PushMessage,PushNotifier,NotificationDelivery,NotificationService,NotificationPurge}.java`.

Modifiés :
- `notifications/internal/PushTexts.java`, `notifications/push/package-info.java` ;
- `live/internal/{LiveNotifications,AttendanceService,SummaryService}.java` ;
- `src/test/.../push/{PushNotifierTest,PushSubscriptionTest}.java` (imports seulement).

Supprimés : `notifications/push/{PushKind,PushMessage,PushNotifier}.java`.

---

## Task 2: Backend — API REST des notifications, flux SSE, sécurité, contrat OpenAPI

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/web/NotificationsController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/SecurityConfig.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/GlobalExceptionHandler.java`
- Regenerate: `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`

**Interfaces:**
- Consumes (tâche 1) : `NotificationService.list/unreadCount/markRead/markAllRead`, `NotificationPrefs.list/update`, `SseHub.open/sendTo`, DTO `web`.
- Produces (HTTP, `operationId` = nom de méthode) :
  - `GET /api/notifications?before=<ISO>&limit=20` → `NotificationPage` (`listNotifications`)
  - `GET /api/notifications/unread-count` → `UnreadCount` (`getUnreadCount`)
  - `POST /api/notifications/{id}/read` → 204 (`markNotificationRead`)
  - `POST /api/notifications/read-all` → 204 (`markAllNotificationsRead`)
  - `GET /api/notifications/preferences` → `NotificationPrefView[]` (`getNotificationPreferences`)
  - `PUT /api/notifications/preferences` (corps `NotificationPrefUpdate[]`) → 204 (`updateNotificationPreferences`)
  - `GET /api/notifications/stream` → `text/event-stream`, événements `notification` (`NotificationView`), `unread` (`UnreadCount`), commentaire `ping` (`streamNotifications`)
  - Frontend : types `NotificationView`, `NotificationType`, `NotificationPage`, `UnreadCount`, `NotificationPrefView`, `NotificationPrefUpdate` dans `api.types.ts`.

- [ ] **Step 1: Contrôleur**

`src/main/java/tn/elearn/notifications/web/NotificationsController.java` :

```java
package tn.elearn.notifications.web;

import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.notifications.internal.NotificationPrefs;
import tn.elearn.notifications.internal.NotificationService;
import tn.elearn.notifications.internal.SseHub;

/** Cloche de l'utilisateur courant (tous rôles) : chacun ne voit que ses propres notifications. */
@RestController
@RequestMapping("/api/notifications")
class NotificationsController {

    private final CurrentUserProvider currentUser;
    private final NotificationService notifications;
    private final NotificationPrefs prefs;
    private final SseHub hub;

    NotificationsController(CurrentUserProvider currentUser, NotificationService notifications, NotificationPrefs prefs, SseHub hub) {
        this.currentUser = currentUser;
        this.notifications = notifications;
        this.prefs = prefs;
        this.hub = hub;
    }

    /** Plus récentes d'abord ; before = createdAt de la dernière reçue ; limit ≤ 50. */
    @GetMapping
    NotificationPage listNotifications(@RequestParam(required = false) Instant before, @RequestParam(defaultValue = "20") int limit) {
        return notifications.list(currentUser.get().id(), before, limit);
    }

    @GetMapping("/unread-count")
    UnreadCount getUnreadCount() {
        return new UnreadCount(notifications.unreadCount(currentUser.get().id()));
    }

    @PostMapping("/{id}/read")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void markNotificationRead(@PathVariable UUID id) {
        notifications.markRead(currentUser.get().id(), id);
    }

    @PostMapping("/read-all")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void markAllNotificationsRead() {
        notifications.markAllRead(currentUser.get().id());
    }

    @GetMapping("/preferences")
    List<NotificationPrefView> getNotificationPreferences() {
        return prefs.list(currentUser.get().id());
    }

    /** Les types critiques sont ignorés. */
    @PutMapping("/preferences")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void updateNotificationPreferences(@RequestBody List<NotificationPrefUpdate> updates) {
        prefs.update(currentUser.get().id(), updates);
    }

    /**
     * Flux SSE (même jeton porteur que le reste de l'API, en-tête Authorization). À l'ouverture : événement « unread ».
     * Le client lit le flux par fetch en streaming et se reconnecte après les 30 min de délai.
     */
    @GetMapping(path = "/stream", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    ResponseEntity<SseEmitter> streamNotifications() {
        CurrentUser user = currentUser.get();
        SseEmitter emitter = hub.open(user.id());
        hub.sendTo(user.id(), emitter, "unread", new UnreadCount(notifications.unreadCount(user.id())));
        return ResponseEntity.ok()
                .header(HttpHeaders.CACHE_CONTROL, "no-cache")
                .header("X-Accel-Buffering", "no")
                .body(emitter);
    }
}
```

- [ ] **Step 2: Sécurité (dispatch asynchrone du flux SSE)**

Dans `src/main/java/tn/elearn/shared/SecurityConfig.java` :

- ajouter l'import `import jakarta.servlet.DispatcherType;` ;
- remplacer la ligne :

```java
                .authorizeHttpRequests(a -> a
                        .requestMatchers("/actuator/health", "/v3/api-docs/**", "/swagger-ui/**", "/swagger-ui.html", "/api/public/**", "/api/live/webhooks/**").permitAll()
```

par :

```java
                .authorizeHttpRequests(a -> a
                        // dispatch asynchrone d'une réponse SSE déjà autorisée (fin, délai) : pas de second contrôle
                        .dispatcherTypeMatchers(DispatcherType.ASYNC).permitAll()
                        .requestMatchers("/actuator/health", "/v3/api-docs/**", "/swagger-ui/**", "/swagger-ui.html", "/api/public/**", "/api/live/webhooks/**").permitAll()
```

- [ ] **Step 3: Déconnexion d'un client SSE sans bruit**

Dans `src/main/java/tn/elearn/shared/GlobalExceptionHandler.java` :

- ajouter l'import `import org.springframework.web.context.request.async.AsyncRequestNotUsableException;` ;
- ajouter la méthode suivante juste avant `@ExceptionHandler(Exception.class)` :

```java
    /** Client SSE parti (onglet fermé, réseau coupé) : la réponse n'est plus utilisable, rien à écrire ni à journaliser. */
    @ExceptionHandler(AsyncRequestNotUsableException.class)
    void clientGone(AsyncRequestNotUsableException e) {
        // volontairement vide
    }
```

- [ ] **Step 4: Compiler**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile`
Expected: aucune erreur.

- [ ] **Step 5: Régénérer le contrat (outil de génération, pas validation)**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest`
Expected: `openapi/openapi.json` contient `/api/notifications`, `/api/notifications/stream` et le schéma `NotificationView`, avec `params` en `additionalProperties: {type: string}` :

```bash
grep -c '"/api/notifications' openapi/openapi.json
```

Résultat attendu : 6 ou plus.

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types`
Expected: `src/app/core/api/schema.d.ts` contient `NotificationView`.

- [ ] **Step 6: Alias de types frontend**

Ajouter à la fin de `elearn-frontend/src/app/core/api/api.types.ts` :

```ts
export type NotificationView = Schemas['NotificationView'];
export type NotificationType = NotificationView['type'];
export type NotificationPage = Schemas['NotificationPage'];
export type UnreadCount = Schemas['UnreadCount'];
export type NotificationPrefView = Schemas['NotificationPrefView'];
export type NotificationPrefUpdate = Schemas['NotificationPrefUpdate'];
```

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi.

- [ ] **Step 7: Vérification manuelle de l'API (backend lancé : `./mvnw spring-boot:run`, jeton d'un élève dans `$T`)**

```bash
curl -s -H "Authorization: Bearer $T" http://localhost:8080/api/notifications/unread-count          # {"count":0}
curl -s -H "Authorization: Bearer $T" http://localhost:8080/api/notifications/preferences            # 13 entrées, LIVE_CANCELLED critical:true
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H "Authorization: Bearer $T" -H 'Content-Type: application/json' \
  -d '[{"type":"LIVE_CANCELLED","pushEnabled":false},{"type":"LIVE_UPDATED","pushEnabled":false}]' \
  http://localhost:8080/api/notifications/preferences                                                 # 204
curl -s -H "Authorization: Bearer $T" http://localhost:8080/api/notifications/preferences            # LIVE_CANCELLED pushEnabled:true, LIVE_UPDATED false
curl -N -s -H "Authorization: Bearer $T" http://localhost:8080/api/notifications/stream               # event:unread puis « :ping » toutes les 25 s
curl -s -o /dev/null -w '%{http_code}\n' -X POST -H "Authorization: Bearer $T" \
  http://localhost:8080/api/notifications/00000000-0000-0000-0000-000000000000/read                   # 404
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/api/notifications/stream               # 401 (sans jeton)
```

Fermer le `curl -N` avec Ctrl+C : aucune trace « Unexpected error » dans le journal du backend.

- [ ] **Point de contrôle**

Créé : `notifications/web/NotificationsController.java`.

Modifiés :
- `shared/SecurityConfig.java`, `shared/GlobalExceptionHandler.java` ;
- `openapi/openapi.json` (régénéré) ;
- frontend `api/openapi.json`, `src/app/core/api/schema.d.ts` (régénérés) ;
- frontend `src/app/core/api/api.types.ts`.

---

# Livraison N2 : sources d'événements

## Task 3: Backend — notifications des séances (planifiée, modifiée, annulée, absence prévenue, présence validée)

**Files:**
- Modify (réécriture complète): `elearn-backend/src/main/java/tn/elearn/live/internal/PlanningService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/AbsenceNoticeService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/AttendanceService.java`

**Interfaces:**
- Consumes (tâche 1) : `LiveNotifications.scheduled(List<LiveSessionEntity>, boolean weekly, String actorId)`, `updated(LiveSessionEntity, boolean, String)`, `cancelled(LiveSessionEntity, boolean, String)`, `absenceNoticed(LiveSessionEntity, String)`, `attendanceValidated(LiveSessionEntity, Map<String, AttendanceStatus>)`, `absentParents(...)`, `static Map<String, AttendanceStatus> statuses(Map<String, AttendanceStatus>)`.
- Produces : aucune nouvelle API publique ; mêmes signatures publiques de `PlanningService`, `AbsenceNoticeService`, `AttendanceService` (seul le constructeur de `PlanningService` et `AbsenceNoticeService` reçoit `LiveNotifications`).

- [ ] **Step 1: `PlanningService` (création, modification, annulation)**

Remplacer tout le contenu de `src/main/java/tn/elearn/live/internal/PlanningService.java` :

```java
package tn.elearn.live.internal;

import java.time.Clock;
import java.time.DayOfWeek;
import java.time.Instant;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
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
    private final LiveKitGateway gateway;
    private final LiveNotifications notifications;
    private final Clock clock;

    PlanningService(LiveSessionRepository sessions, LiveSeriesRepository series, GroupDirectory groups, SessionAccess access,
                    SessionViews views, LiveKitGateway gateway, LiveNotifications notifications, Clock clock) {
        this.sessions = sessions;
        this.series = series;
        this.groups = groups;
        this.access = access;
        this.views = views;
        this.gateway = gateway;
        this.notifications = notifications;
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
        // une seule notification par destinataire, même pour une série ; le prof (auteur) est exclu
        notifications.scheduled(created, r.startsAt() == null, user.id());
        return asTeacher(created);
    }

    public List<SessionCard> update(CurrentUser user, UUID sessionId, UpdateScope scope, UpdateSessionRequest r) {
        LiveSessionEntity target = access.requireTeacher(user, sessionId);
        ensureEditable(target);
        SessionFields fields = fields(r.title(), r.mode(), r.location(), r.durationMin(), r.remindersEnabled());
        Instant now = clock.instant();
        if (scope == UpdateScope.ONE || target.getSeriesId() == null) {
            // titre ou rappels seuls : pas de notification ; date, heure, durée, mode ou lieu : LIVE_UPDATED
            boolean moved = logisticsChanged(target, fields);
            target.apply(fields);
            if (r.startsAt() != null && !r.startsAt().equals(target.getStartsAt())) {
                requireFuture(r.startsAt(), now);
                target.reschedule(r.startsAt());
                moved = true;
            }
            if (moved) notifications.updated(target, false, user.id());
            return asTeacher(List.of(target));
        }
        return updateFollowing(target, fields, r, now, user.id());
    }

    /**
     * Modification « cette séance et les suivantes », en place : les séances SCHEDULED à venir (à partir de la cible)
     * dont la date locale reste dans le motif sont mises à jour en gardant leur id (absences prévenues, liens) ; celles
     * hors motif sont supprimées ; les dates nouvelles sont créées, sauf si une autre séance de la série (en direct,
     * terminée, annulée, déjà commencée ou antérieure) occupe déjà la date. Une séance dont l'heure est passée n'est
     * jamais supprimée. Une seule notification LIVE_UPDATED par destinataire, sur la première séance du résultat.
     */
    private List<SessionCard> updateFollowing(LiveSessionEntity target, SessionFields fields, UpdateSessionRequest r, Instant now,
                                              String actorId) {
        LiveSeriesEntity s = series.findById(target.getSeriesId()).orElseThrow();
        ZoneId zone = clock.getZone();
        List<DayOfWeek> weekdays = r.weekdays() != null ? r.weekdays() : Weekdays.decode(s.getWeekdays());
        LocalTime time = r.startTime() != null ? LocalTime.parse(r.startTime()) : s.getStartTime();
        LocalDate endsOn = r.endsOn() != null ? r.endsOn() : s.getEndsOn();
        LocalDate fromDate = LocalDate.ofInstant(target.getStartsAt(), zone);
        // limites (1 an, 200 occurrences) appliquées à la série entière, de starts_on à ends_on
        OccurrenceGenerator.generate(Set.copyOf(weekdays), time, s.getStartsOn(), endsOn, zone);
        Map<LocalDate, Instant> pattern = new LinkedHashMap<>();
        for (Instant at : OccurrenceGenerator.generate(Set.copyOf(weekdays), time, fromDate, endsOn, zone)) {
            pattern.put(LocalDate.ofInstant(at, zone), at);
        }

        List<LiveSessionEntity> existing = sessions.findBySeriesIdOrderByStartsAt(s.getId());
        List<LiveSessionEntity> following = existing.stream()
                .filter(x -> x.getStatus() == SessionStatus.SCHEDULED && x.getStartsAt().isAfter(now)
                        && !x.getStartsAt().isBefore(target.getStartsAt()))
                .toList();
        long others = existing.size() - following.size();
        // dates occupées par une séance qui ne bouge pas : jamais recréées
        Set<LocalDate> occupied = existing.stream()
                .filter(x -> !following.contains(x))
                .map(x -> LocalDate.ofInstant(x.getStartsAt(), zone))
                .collect(Collectors.toSet());
        occupied.forEach(pattern::remove);
        if (others + pattern.size() > OccurrenceGenerator.MAX_OCCURRENCES) {
            throw new BusinessException(ErrorCode.RECURRENCE_TOO_LONG, "More than " + OccurrenceGenerator.MAX_OCCURRENCES + " occurrences");
        }
        boolean moved = logisticsChanged(target, fields);
        s.update(fields, Weekdays.encode(weekdays), time, endsOn);

        List<LiveSessionEntity> kept = new ArrayList<>();
        List<LiveSessionEntity> removed = new ArrayList<>();
        for (LiveSessionEntity x : following) {
            Instant at = pattern.remove(LocalDate.ofInstant(x.getStartsAt(), zone));
            if (at == null) {
                removed.add(x);
                continue;
            }
            requireFuture(at, now);
            x.apply(fields);
            if (!at.equals(x.getStartsAt())) {
                x.reschedule(at);
                moved = true;
            }
            kept.add(x);
        }
        sessions.deleteAll(removed);
        List<LiveSessionEntity> added = sessions.saveAll(pattern.values().stream()
                .filter(at -> at.isAfter(now))
                .map(at -> new LiveSessionEntity(s.getId(), target.getGroupId(), target.getTeacherId(), fields, at, now))
                .toList());
        if (!removed.isEmpty() || !added.isEmpty()) moved = true;
        List<LiveSessionEntity> result = new ArrayList<>(kept);
        result.addAll(added);
        result.sort(Comparator.comparing(LiveSessionEntity::getStartsAt));
        if (moved && !result.isEmpty()) notifications.updated(result.get(0), true, actorId);
        return asTeacher(result);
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
        closeOpenRooms(cancelled, clock.instant());
        // type critique : une notification par destinataire, sur la première séance annulée
        if (!cancelled.isEmpty()) notifications.cancelled(cancelled.get(0), cancelled.size() > 1, user.id());
        return asTeacher(cancelled);
    }

    /**
     * Après commit : ferme la salle (élèves en salle d'attente déconnectés). Seule une séance dont la fenêtre d'entrée est
     * ouverte peut avoir une salle (créée à la délivrance d'un jeton) ; le mode n'est pas filtré (séance passée en
     * présentiel avec des élèves déjà en attente). Salle absente : sans effet.
     */
    private void closeOpenRooms(List<LiveSessionEntity> cancelled, Instant now) {
        cancelled.stream()
                .filter(x -> !now.isBefore(x.getStartsAt().minus(SessionWindows.TEACHER_EARLY)))
                .map(LiveSessionEntity::getLivekitRoom)
                .forEach(room -> AfterCommit.run(() -> gateway.deleteRoom(room)));
    }

    static void ensureEditable(LiveSessionEntity s) {
        switch (s.getStatus()) {
            case ENDED -> throw new BusinessException(ErrorCode.SESSION_ENDED);
            case CANCELLED -> throw new BusinessException(ErrorCode.SESSION_CANCELLED);
            case LIVE -> throw new BusinessException(ErrorCode.VALIDATION_FAILED, "A live session cannot be edited");
            default -> { }
        }
    }

    /** Durée, mode ou lieu changés (la date est comparée à part). */
    static boolean logisticsChanged(LiveSessionEntity s, SessionFields f) {
        return s.getMode() != f.mode() || s.getDurationMin() != f.durationMin() || !Objects.equals(s.getLocation(), f.location());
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

Note : `logisticsChanged(target, fields)` est évalué **avant** `target.apply(fields)` ou `x.apply(fields)`, sinon les deux côtés seraient identiques.

- [ ] **Step 2: Absence prévenue → prof**

Dans `src/main/java/tn/elearn/live/internal/AbsenceNoticeService.java` :

1. Ajouter le champ et le paramètre de constructeur `LiveNotifications notifications`. Remplacer le constructeur et les champs par :

```java
    private final AbsenceNoticeRepository notices;
    private final SessionAccess access;
    private final AccessPolicy groupsAccess;
    private final ParentLinks parentLinks;
    private final AgendaService agenda;
    private final LiveNotifications notifications;
    private final Clock clock;

    AbsenceNoticeService(AbsenceNoticeRepository notices, SessionAccess access, AccessPolicy groupsAccess, ParentLinks parentLinks,
                         AgendaService agenda, LiveNotifications notifications, Clock clock) {
        this.notices = notices;
        this.access = access;
        this.groupsAccess = groupsAccess;
        this.parentLinks = parentLinks;
        this.agenda = agenda;
        this.notifications = notifications;
        this.clock = clock;
    }
```

2. Remplacer la méthode `notify(...)` par :

```java
    public SessionDetail notify(CurrentUser user, UUID sessionId, AbsenceNoticeRequest request) {
        LiveSessionEntity s = checked(user, sessionId, request.childId());
        String reason = request.reason() == null || request.reason().isBlank() ? null : request.reason().trim();
        // le prof n'est prévenu qu'une fois par enfant et par séance (un changement de motif ne renotifie pas)
        boolean first = !notices.existsById(new SessionStudentKey(s.getId(), request.childId()));
        notices.upsert(s.getId(), request.childId(), user.id(), reason, clock.instant()); // idempotent, même en concurrence
        if (first) notifications.absenceNoticed(s, request.childId());
        return agenda.detail(user, sessionId);
    }
```

- [ ] **Step 3: Présence validée → élèves**

Dans `src/main/java/tn/elearn/live/internal/AttendanceService.java`, remplacer le bloc (après la modification de la tâche 1) :

```java
            if (firstValidation && request.notifyParents()) {
                List<String> absent = rows.values().stream()
                        .filter(a -> a.getFinalStatus() == tn.elearn.live.AttendanceStatus.ABSENT)
                        .map(AttendanceEntity::getStudentId).toList();
                if (!absent.isEmpty()) notifications.absentParents(s, absent);
            }
```

par :

```java
            if (firstValidation) {
                Map<String, tn.elearn.live.AttendanceStatus> statuses = new LinkedHashMap<>();
                rows.values().forEach(a -> statuses.put(a.getStudentId(), a.getFinalStatus()));
                // chaque élève reçoit son statut (jamais ses parents) ; seule la première validation compte
                notifications.attendanceValidated(s, LiveNotifications.statuses(statuses));
                if (request.notifyParents()) {
                    List<String> absent = rows.values().stream()
                            .filter(a -> a.getFinalStatus() == tn.elearn.live.AttendanceStatus.ABSENT)
                            .map(AttendanceEntity::getStudentId).toList();
                    if (!absent.isEmpty()) notifications.absentParents(s, absent);
                }
            }
```

`java.util.*` est déjà importé (`LinkedHashMap`, `Map`).

- [ ] **Step 4: Compiler**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile`
Expected: aucune erreur. Les tests construisent ces services par Spring, aucun par `new`.

- [ ] **Step 5: Relecture**

- `PlanningService.create` : `scheduled(created, r.startsAt() == null, user.id())` est appelé une fois, après l'enregistrement, quel que soit le nombre d'occurrences.
- `update` : seul un changement de date, d'heure, de durée, de mode ou de lieu notifie. Un changement de titre seul ne notifie pas.
- `cancel` : une seule notification, même pour une série.
- Les trois excluent `user.id()` (le prof). Ils notifient les membres actifs **et** leurs parents.

- [ ] **Step 6: Vérification manuelle (backend et frontend lancés ; un prof P, un élève E membre, un parent R lié à E)**

1. P planifie une série de 3 semaines. Résultat attendu : `curl -H "Authorization: Bearer $T_E" http://localhost:8080/api/notifications` donne **une** entrée `LIVE_SCHEDULED` avec `params.repeat = "weekly"`. R en a une aussi, P aucune.
2. P change seulement le titre d'une séance : aucune nouvelle notification. P change l'heure : `LIVE_UPDATED` chez E et R.
3. P annule « cette séance et les suivantes » : une seule `LIVE_CANCELLED` chez E et R.
4. R prévient l'absence de E deux fois, avec deux motifs différents : une seule `ABSENCE_NOTICED` chez P.
5. **Review Focus 1 :**
   - ouvrir deux fois la feuille de présence de la même séance terminée ;
   - valider dans le premier onglet ;
   - modifier un statut puis valider dans le second.
   
   Le second enregistrement ne crée aucune nouvelle `ATTENDANCE_VALIDATED` (première validation seulement). Si le second échoue par `CONCURRENT_MODIFICATION`, aucune ligne n'est ajoutée : vérifier par `select count(*) from notification where type = 'ATTENDANCE_VALIDATED'` (psql en lecture, port 5433).

- [ ] **Point de contrôle**

Modifiés : `live/internal/PlanningService.java`, `live/internal/AbsenceNoticeService.java`, `live/internal/AttendanceService.java`.

---

## Task 4: Backend — événements de groupe (`MemberRemoved`, `ConsentGranted`, `MemberJoined.byTeacher`) et écouteur de notifications

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/groups/MemberRemoved.java`
- Create: `elearn-backend/src/main/java/tn/elearn/groups/ConsentGranted.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/MemberJoined.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/internal/JoinService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/internal/MembershipService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/internal/ConsentService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/internal/AppUserRepository.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/UserDirectory.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java`

**Interfaces:**
- Consumes : `Notifier` (tâche 1), `NotificationParams.firstName`, `GroupDirectory.find`, `UserDirectory.displayNames`, `ParentLinks.activeParentsOf`.
- Produces :
  - `record MemberJoined(UUID groupId, String studentId, String teacherId, boolean byTeacher)` (4ᵉ champ ajouté)
  - `record MemberRemoved(UUID groupId, String studentId, String teacherId)`
  - `record ConsentGranted(UUID groupId, String studentId, String teacherId)`
  - `UserDirectory.findParentIdsByEmail(String email) : List<String>`

- [ ] **Step 1: Événements publics de `groups`**

Remplacer le contenu de `src/main/java/tn/elearn/groups/MemberJoined.java` :

```java
package tn.elearn.groups;

import java.util.UUID;

/** byTeacher : le prof a lui-même validé l'arrivée (il n'est pas notifié de sa propre action). */
public record MemberJoined(UUID groupId, String studentId, String teacherId, boolean byTeacher) {}
```

Créer `src/main/java/tn/elearn/groups/MemberRemoved.java` :

```java
package tn.elearn.groups;

import java.util.UUID;

/** Un membre actif a été retiré du groupe par le prof. */
public record MemberRemoved(UUID groupId, String studentId, String teacherId) {}
```

Créer `src/main/java/tn/elearn/groups/ConsentGranted.java` :

```java
package tn.elearn.groups;

import java.util.UUID;

/** Un parent a validé la demande d'inscription de son enfant (consentement par e-mail). */
public record ConsentGranted(UUID groupId, String studentId, String teacherId) {}
```

- [ ] **Step 2: Publication**

Dans `src/main/java/tn/elearn/groups/internal/JoinService.java`, remplacer :

```java
            events.publishEvent(new MemberJoined(group.getId(), studentId, group.getTeacherId()));
```

par :

```java
            events.publishEvent(new MemberJoined(group.getId(), studentId, group.getTeacherId(), false));
```

Dans `src/main/java/tn/elearn/groups/internal/MembershipService.java` :

1. Ajouter l'import `import tn.elearn.groups.MemberRemoved;`.
2. Dans `approve`, remplacer :

```java
        events.publishEvent(new MemberJoined(groupId, studentId, group.getTeacherId()));
```

par :

```java
        events.publishEvent(new MemberJoined(groupId, studentId, group.getTeacherId(), true));
```

3. Remplacer la méthode `remove` par :

```java
    public void remove(CurrentUser user, UUID groupId, String studentId) {
        GroupEntity group = lookup.requireOwned(user, groupId);
        MembershipEntity membership = memberships.findByGroupIdAndStudentId(groupId, studentId)
                .filter(m -> m.getStatus() == MembershipStatus.ACTIVE || m.getStatus() == MembershipStatus.PENDING)
                .orElseThrow(() -> new BusinessException(ErrorCode.MEMBER_NOT_FOUND));
        boolean wasActive = membership.getStatus() == MembershipStatus.ACTIVE;
        membership.changeStatus(MembershipStatus.REMOVED, clock.instant());
        // refuser une demande en attente n'est pas un retrait : seul un membre actif est notifié
        if (wasActive) events.publishEvent(new MemberRemoved(groupId, studentId, group.getTeacherId()));
    }
```

Dans `src/main/java/tn/elearn/groups/internal/ConsentService.java` :

1. Ajouter l'import `import tn.elearn.groups.ConsentGranted;`.
2. Dans `approve`, à l'intérieur de `tx.execute(...)`, remplacer :

```java
            entity.approve(parent.id(), studentId, clock.instant());
```

par :

```java
            entity.approve(parent.id(), studentId, clock.instant());
            events.publishEvent(new ConsentGranted(joined.groupId(), studentId, resolved.group().getTeacherId()));
```

- [ ] **Step 3: Recherche d'un parent par e-mail (`identity`)**

Dans `src/main/java/tn/elearn/identity/internal/AppUserRepository.java`, ajouter dans l'interface :

```java
    /** Comptes parents dont l'e-mail correspond, sans tenir compte de la casse (l'e-mail n'est pas unique). */
    @Query("""
            select u.id from AppUser u
            where lower(u.email) = lower(:email)
              and u.id in (select p.userId from ParentProfile p)""")
    List<String> findParentIdsByEmail(String email);
```

Dans `src/main/java/tn/elearn/identity/UserDirectory.java`, ajouter la méthode publique :

```java
    /** Identifiants des comptes parents qui portent cet e-mail ; liste vide si aucun (le parent n'a pas encore de compte). */
    public List<String> findParentIdsByEmail(String email) {
        if (email == null || email.isBlank()) return List.of();
        return users.findParentIdsByEmail(email.trim());
    }
```

- [ ] **Step 4: Écouteur de notifications de groupe**

Créer `src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java` :

```java
package tn.elearn.notifications.internal;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.lang.Nullable;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.groups.ConsentGranted;
import tn.elearn.groups.ConsentRequested;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.groups.MemberJoined;
import tn.elearn.groups.MemberRemoved;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.UserDirectory;
import tn.elearn.notifications.inbox.NotificationParams;
import tn.elearn.notifications.inbox.NotificationType;
import tn.elearn.notifications.inbox.Notifier;

/**
 * Notifications de la vie du groupe. Écouteurs Modulith : asynchrones, après commit, dans leur propre transaction,
 * republiés en cas d'échec (comme GroupEmailListener, inchangé). Le jeton de consentement n'est jamais stocké.
 */
@Component
class GroupNotificationListener {

    private final Notifier notifier;
    private final GroupDirectory groups;
    private final UserDirectory directory;
    private final ParentLinks parentLinks;

    GroupNotificationListener(Notifier notifier, GroupDirectory groups, UserDirectory directory, ParentLinks parentLinks) {
        this.notifier = notifier;
        this.groups = groups;
        this.directory = directory;
        this.parentLinks = parentLinks;
    }

    @ApplicationModuleListener
    void on(MemberJoined event) {
        if (event.byTeacher()) return; // le prof a validé lui-même
        notifier.notify(List.of(event.teacherId()), NotificationType.MEMBER_JOINED, params(event.groupId(), event.studentId(), null),
                "/teacher/groups/" + event.groupId());
    }

    /** Seulement si le parent a déjà un compte ; l'e-mail existant (GroupEmailListener) part dans tous les cas. */
    @ApplicationModuleListener
    void on(ConsentRequested event) {
        List<String> parents = directory.findParentIdsByEmail(event.parentEmail());
        if (parents.isEmpty()) return;
        Map<String, String> params = new HashMap<>();
        params.put("group", event.groupName());
        params.put("student", NotificationParams.firstName(event.childFirstName()));
        params.put("teacher", event.teacherName());
        notifier.notify(parents, NotificationType.CONSENT_REQUESTED, params, "/parent");
    }

    @ApplicationModuleListener
    void on(ConsentGranted event) {
        notifier.notify(List.of(event.teacherId()), NotificationType.CONSENT_GRANTED, params(event.groupId(), event.studentId(), null),
                "/teacher/groups/" + event.groupId());
    }

    /** Type critique : l'élève et ses parents liés ; le prof (auteur) n'est pas destinataire. */
    @ApplicationModuleListener
    void on(MemberRemoved event) {
        List<String> recipients = new ArrayList<>();
        recipients.add(event.studentId());
        recipients.addAll(parentLinks.activeParentsOf(event.studentId()));
        recipients.remove(event.teacherId());
        notifier.notify(recipients, NotificationType.MEMBER_REMOVED, params(event.groupId(), event.studentId(), event.teacherId()), "/agenda");
    }

    private Map<String, String> params(UUID groupId, String studentId, @Nullable String teacherId) {
        Map<String, String> p = new HashMap<>();
        p.put("group", groups.find(groupId).map(GroupSummary::name).orElse(""));
        List<String> ids = teacherId == null ? List.of(studentId) : List.of(studentId, teacherId);
        Map<String, String> names = directory.displayNames(ids);
        p.put("student", NotificationParams.firstName(names.getOrDefault(studentId, "")));
        if (teacherId != null) p.put("teacher", names.getOrDefault(teacherId, ""));
        return p;
    }
}
```

- [ ] **Step 5: Compiler**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile`
Expected: aucune erreur. `JoinTest` n'utilise que `e.studentId()` : il compile sans changement.

- [ ] **Step 6: Relecture**

- `GroupEmailListener` et `GroupEmailListenerTest` sont inchangés.
- `CONSENT_REQUESTED` a pour URL `/parent`, jamais `approveUrl` : `grep -n approveUrl src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java` doit être vide.
- `MemberRemoved` n'est publié que pour un membre `ACTIVE`.
- `ConsentGranted` est publié dans la même transaction que `entity.approve` : si l'inscription échoue, aucun événement n'est publié.

- [ ] **Step 7: Vérification manuelle**

1. Un élève rejoint un groupe sans validation requise : le prof reçoit `MEMBER_JOINED` (cloche), avec l'URL `/teacher/groups/<id>`.
2. Le prof valide une demande en attente : aucune `MEMBER_JOINED` chez le prof.
3. Le prof retire un membre actif : l'élève et ses parents reçoivent `MEMBER_REMOVED`, avec l'URL `/agenda`.
4. Demande de consentement vers l'e-mail d'un parent qui a un compte :
   - le parent reçoit `CONSENT_REQUESTED`, avec l'URL `/parent` ;
   - l'e-mail (Mailpit, http://localhost:8025) part toujours ;
   - après validation, le prof reçoit `CONSENT_GRANTED`.

- [ ] **Point de contrôle**

Créés : `groups/MemberRemoved.java`, `groups/ConsentGranted.java`, `notifications/internal/GroupNotificationListener.java`.

Modifiés :
- `groups/MemberJoined.java` ;
- `groups/internal/{JoinService,MembershipService,ConsentService}.java` ;
- `identity/internal/AppUserRepository.java`, `identity/UserDirectory.java`.

---

# Livraison N3 : frontend notifications

## Task 5: Frontend — `NotificationsService` (flux SSE par fetch, reconnexion, toasts, `?n=`), textes FR/AR, branchement connexion et déconnexion

**Files:**
- Modify: `elearn-frontend/public/i18n/fr.json`, `elearn-frontend/public/i18n/ar.json` (bloc `notifications`)
- Create: `elearn-frontend/src/app/core/notifications/notifications.api.ts`
- Create: `elearn-frontend/src/app/core/notifications/sse-parser.ts`
- Create: `elearn-frontend/src/app/core/notifications/notification-text.ts`
- Create: `elearn-frontend/src/app/core/notifications/notifications.service.ts`
- Modify: `elearn-frontend/src/app/app.ts`
- Modify: `elearn-frontend/src/app/core/auth/auth.service.ts`

**Interfaces:**
- Consumes :
  - types de la tâche 2 (`NotificationView`, `NotificationType`, `NotificationPage`, `UnreadCount`, `NotificationPrefView`, `NotificationPrefUpdate`) ;
  - `safeInternalUrl(url: unknown): string | null` (`core/push/push.service.ts`) ;
  - `ToastService.show(message, tone, action?, duration?)` ;
  - `OidcSecurityService.getAccessToken(): Observable<string>` ;
  - `live-time.ts` : `longDay`, `timeIsolated`, `autoIsolated`, `intlLocale`, `formatDate`.
- Produces :
  - `NotificationsApi` : `base: string`, `list(before: string | null, limit?: number)`, `unreadCount()`, `markRead(id)`, `markAllRead()`, `preferences()`, `savePreferences(body: NotificationPrefUpdate[])`
  - `SseParser` : `push(chunk: string): SseMessage[]`, `interface SseMessage { event: string; data: string }`
  - `notificationText(n, translate, lang): string`, `relativeTime(iso, lang, now?): string`, `notificationIcon(type): IconName`
  - `NotificationsService` :
    - signaux : `unreadCount`, `items`, `hasMore`, `loaded`, `loading`, `loadError`, `panelOpen` ;
    - méthodes : `start(userId)`, `stop()`, `ensureLoaded()`, `loadMore()`, `retry()`, `markRead(id)`, `markAllRead()`, `open(n)`, `text(n)`, `refreshCount()`.

- [ ] **Step 1: Textes FR**

Dans `public/i18n/fr.json`, remplacer la fin du fichier :

```json
    "loadError": "Impossible de charger la séance."
  }
}
```

par :

```json
    "loadError": "Impossible de charger la séance."
  },
  "notifications": {
    "title": "Notifications",
    "bell": "Notifications",
    "bellUnread": "Notifications, {{n}} non lues",
    "view": "Voir",
    "readAll": "Tout marquer comme lu",
    "more": "Voir plus",
    "unread": "Non lue",
    "emptyTitle": "Aucune notification",
    "emptyText": "Les nouvelles séances, les changements et la vie de vos groupes s’afficheront ici.",
    "error": "Impossible de charger les notifications.",
    "when": {
      "once": "le {{date}} à {{time}}",
      "weekly": "chaque semaine à partir du {{date}} à {{time}}"
    },
    "type": {
      "LIVE_REMINDER_30": "« {{title}} » commence dans 30 min ({{time}}).",
      "LIVE_STARTING": "« {{title}} » commence maintenant.",
      "LIVE_SCHEDULED": "Nouvelle séance « {{title}} » ({{group}}) {{when}}.",
      "LIVE_UPDATED": "Séance modifiée : « {{title}} » ({{group}}), nouveau créneau {{when}}.",
      "LIVE_CANCELLED": "Séance annulée : « {{title}} » ({{group}}) {{when}}.",
      "LIVE_ABSENT": "Absence de {{student}} à la séance « {{title}} ».",
      "LIVE_SUMMARY": "Le résumé de « {{title}} » est disponible.",
      "ABSENCE_NOTICED": "Absence de {{student}} prévenue pour « {{title}} » {{when}}.",
      "ATTENDANCE_VALIDATED": "Présence à « {{title}} » : {{status}}.",
      "MEMBER_JOINED": "{{student}} a rejoint le groupe {{group}}.",
      "CONSENT_REQUESTED": "{{student}} demande à rejoindre le groupe {{group}} de {{teacher}}. Le lien de validation est dans votre e-mail.",
      "CONSENT_GRANTED": "Autorisation parentale reçue : {{student}} peut rejoindre {{group}}.",
      "MEMBER_REMOVED": "{{student}} ne fait plus partie du groupe {{group}}."
    },
    "pref": {
      "LIVE_REMINDER_30": "Rappel 30 min avant",
      "LIVE_STARTING": "Début de séance",
      "LIVE_SCHEDULED": "Nouvelle séance",
      "LIVE_UPDATED": "Séance modifiée",
      "LIVE_CANCELLED": "Séance annulée",
      "LIVE_ABSENT": "Absence d’un enfant",
      "LIVE_SUMMARY": "Résumé disponible",
      "ABSENCE_NOTICED": "Absence prévenue par un parent",
      "ATTENDANCE_VALIDATED": "Présence enregistrée",
      "MEMBER_JOINED": "Arrivée dans un groupe",
      "CONSENT_REQUESTED": "Autorisation parentale demandée",
      "CONSENT_GRANTED": "Autorisation parentale reçue",
      "MEMBER_REMOVED": "Retrait d’un groupe"
    },
    "prefs": {
      "title": "Notifications",
      "intro": "La cloche reçoit toujours tout. Choisissez ce qui arrive aussi en notification sur vos appareils.",
      "sessions": "Séances",
      "groups": "Vie du groupe",
      "push": "Push",
      "always": "Toujours envoyée",
      "error": "Impossible d’enregistrer ce réglage. Réessayez.",
      "loadError": "Impossible de charger les réglages."
    }
  }
}
```

- [ ] **Step 2: Textes AR (neutres en genre)**

Dans `public/i18n/ar.json`, remplacer la fin du fichier :

```json
    "loadError": "تعذّر تحميل الحصّة."
  }
}
```

par :

```json
    "loadError": "تعذّر تحميل الحصّة."
  },
  "notifications": {
    "title": "الإشعارات",
    "bell": "الإشعارات",
    "bellUnread": "الإشعارات، {{n}} غير مقروءة",
    "view": "عرض",
    "readAll": "تعليم الكلّ كمقروء",
    "more": "عرض المزيد",
    "unread": "غير مقروء",
    "emptyTitle": "لا توجد إشعارات",
    "emptyText": "ستظهر هنا الحصص الجديدة والتغييرات وأخبار مجموعاتك.",
    "error": "تعذّر تحميل الإشعارات.",
    "when": {
      "once": "يوم {{date}} على الساعة {{time}}",
      "weekly": "كلّ أسبوع ابتداءً من {{date}} على الساعة {{time}}"
    },
    "type": {
      "LIVE_REMINDER_30": "«{{title}}» تبدأ بعد 30 دقيقة ({{time}}).",
      "LIVE_STARTING": "«{{title}}» تبدأ الآن.",
      "LIVE_SCHEDULED": "حصّة جديدة «{{title}}» ({{group}}) {{when}}.",
      "LIVE_UPDATED": "تعديل حصّة «{{title}}» ({{group}}): الموعد الجديد {{when}}.",
      "LIVE_CANCELLED": "إلغاء حصّة «{{title}}» ({{group}}) {{when}}.",
      "LIVE_ABSENT": "غياب {{student}} عن حصّة «{{title}}».",
      "LIVE_SUMMARY": "ملخّص «{{title}}» متوفّر.",
      "ABSENCE_NOTICED": "إعلام بغياب {{student}} عن «{{title}}» {{when}}.",
      "ATTENDANCE_VALIDATED": "الحضور في «{{title}}»: {{status}}.",
      "MEMBER_JOINED": "انضمام {{student}} إلى المجموعة {{group}}.",
      "CONSENT_REQUESTED": "طلب انضمام {{student}} إلى مجموعة {{group}} مع {{teacher}}. رابط الموافقة في بريدك الإلكتروني.",
      "CONSENT_GRANTED": "موافقة وليّ الأمر: يمكن لـ {{student}} الانضمام إلى {{group}}.",
      "MEMBER_REMOVED": "تمّ سحب {{student}} من المجموعة {{group}}."
    },
    "pref": {
      "LIVE_REMINDER_30": "تذكير قبل 30 دقيقة",
      "LIVE_STARTING": "بداية الحصّة",
      "LIVE_SCHEDULED": "حصّة جديدة",
      "LIVE_UPDATED": "تعديل حصّة",
      "LIVE_CANCELLED": "إلغاء حصّة",
      "LIVE_ABSENT": "غياب أحد الأطفال",
      "LIVE_SUMMARY": "ملخّص متوفّر",
      "ABSENCE_NOTICED": "غياب يُعلنه وليّ أمر",
      "ATTENDANCE_VALIDATED": "تسجيل الحضور",
      "MEMBER_JOINED": "انضمام إلى مجموعة",
      "CONSENT_REQUESTED": "طلب موافقة وليّ الأمر",
      "CONSENT_GRANTED": "موافقة وليّ الأمر",
      "MEMBER_REMOVED": "السحب من مجموعة"
    },
    "prefs": {
      "title": "الإشعارات",
      "intro": "يصلك كلّ شيء في الجرس دائمًا. اختر ما يصلك أيضًا كإشعار على أجهزتك.",
      "sessions": "الحصص",
      "groups": "حياة المجموعة",
      "push": "إشعار",
      "always": "يُرسَل دائمًا",
      "error": "تعذّر حفظ هذا الإعداد. أعد المحاولة.",
      "loadError": "تعذّر تحميل الإعدادات."
    }
  }
}
```

Vérifier que les deux fichiers restent du JSON valide :

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && node -e "for (const f of ['fr','ar']) JSON.parse(require('fs').readFileSync('public/i18n/'+f+'.json','utf8')); console.log('ok')"
```

- [ ] **Step 3: Client HTTP et analyseur SSE**

`src/app/core/notifications/notifications.api.ts` :

```ts
import { HttpClient } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';
import { environment } from '../../../environments/environment';
import { NotificationPage, NotificationPrefUpdate, NotificationPrefView, UnreadCount } from '../api/api.types';

@Injectable({ providedIn: 'root' })
export class NotificationsApi {
  private readonly http = inject(HttpClient);
  readonly base = `${environment.apiUrl}/api/notifications`;

  /** Plus récentes d'abord ; `before` = `createdAt` de la dernière notification chargée. */
  list(before: string | null, limit = 20) {
    const params: Record<string, string> = { limit: String(limit) };
    if (before) params['before'] = before;
    return this.http.get<NotificationPage>(this.base, { params });
  }

  unreadCount() {
    return this.http.get<UnreadCount>(`${this.base}/unread-count`);
  }

  markRead(id: string) {
    return this.http.post<void>(`${this.base}/${id}/read`, {});
  }

  markAllRead() {
    return this.http.post<void>(`${this.base}/read-all`, {});
  }

  preferences() {
    return this.http.get<NotificationPrefView[]>(`${this.base}/preferences`);
  }

  savePreferences(body: NotificationPrefUpdate[]) {
    return this.http.put<void>(`${this.base}/preferences`, body);
  }
}
```

`src/app/core/notifications/sse-parser.ts` :

```ts
export interface SseMessage {
  event: string;
  data: string;
}

/**
 * Analyseur SSE minimal (flux lu par fetch) : lignes `event:` et `data:`, commentaires (`:ping`) ignorés,
 * message émis à la ligne vide. Fins de ligne LF, CRLF ou CR ; un morceau peut couper une ligne n'importe où.
 */
export class SseParser {
  private buffer = '';
  private event = '';
  private data: string[] = [];

  push(chunk: string): SseMessage[] {
    this.buffer += chunk;
    const out: SseMessage[] = [];
    for (;;) {
      const index = this.buffer.search(/\r\n|\r|\n/);
      if (index < 0) break;
      // « \r » en fin de morceau : attendre le morceau suivant (peut-être « \n »)
      if (this.buffer[index] === '\r' && index === this.buffer.length - 1) break;
      const separator = this.buffer.startsWith('\r\n', index) ? 2 : 1;
      const line = this.buffer.slice(0, index);
      this.buffer = this.buffer.slice(index + separator);
      this.line(line, out);
    }
    return out;
  }

  private line(line: string, out: SseMessage[]): void {
    if (line === '') {
      if (this.data.length > 0) out.push({ event: this.event || 'message', data: this.data.join('\n') });
      this.event = '';
      this.data = [];
      return;
    }
    if (line.startsWith(':')) return;
    const colon = line.indexOf(':');
    const field = colon < 0 ? line : line.slice(0, colon);
    let value = colon < 0 ? '' : line.slice(colon + 1);
    if (value.startsWith(' ')) value = value.slice(1);
    if (field === 'event') this.event = value;
    else if (field === 'data') this.data.push(value);
  }
}
```

- [ ] **Step 4: Texte, heure relative et icône d'une notification**

`src/app/core/notifications/notification-text.ts` :

```ts
import { NotificationType, NotificationView } from '../api/api.types';
import { autoIsolated, formatDate, intlLocale, longDay, timeIsolated } from '../../features/live/live-time';
import { IconName } from '../../shared/ui/icon.component';

type Translate = (key: string, params: Record<string, unknown>) => string;

/** Texte traduit d'une notification (`notifications.type.<TYPE>`), dans la langue active, heure de Tunis. */
export function notificationText(n: NotificationView, translate: Translate, lang: string): string {
  const p = n.params;
  const params: Record<string, unknown> = {
    title: autoIsolated(p['title'] ?? ''),
    group: autoIsolated(p['group'] ?? ''),
    student: autoIsolated(p['student'] ?? ''),
    teacher: autoIsolated(p['teacher'] ?? ''),
    date: '',
    time: '',
    when: '',
    status: '',
  };
  const startsAt = p['startsAt'];
  if (startsAt && !Number.isNaN(Date.parse(startsAt))) {
    const date = longDay(startsAt, lang);
    const time = timeIsolated(startsAt);
    params['date'] = date;
    params['time'] = time;
    params['when'] = translate(p['repeat'] === 'weekly' ? 'notifications.when.weekly' : 'notifications.when.once', { date, time });
  }
  if (p['status']) params['status'] = translate('live.attendance.' + p['status'], {});
  return translate('notifications.type.' + n.type, params);
}

/** « il y a 5 minutes », « hier »… (Intl.RelativeTimeFormat) ; au-delà d'une semaine, la date courte. */
export function relativeTime(iso: string, lang: string, now: Date = new Date()): string {
  const rtf = new Intl.RelativeTimeFormat(intlLocale(lang), { numeric: 'auto' });
  const seconds = Math.round((new Date(iso).getTime() - now.getTime()) / 1000);
  const abs = Math.abs(seconds);
  if (abs < 60) return rtf.format(0, 'second');
  if (abs < 3600) return rtf.format(Math.round(seconds / 60), 'minute');
  if (abs < 86_400) return rtf.format(Math.round(seconds / 3600), 'hour');
  if (abs < 7 * 86_400) return rtf.format(Math.round(seconds / 86_400), 'day');
  return formatDate(iso, lang, { day: 'numeric', month: 'short' });
}

/** Icône par famille : séance, annulation, présence, groupe. */
export function notificationIcon(type: NotificationType): IconName {
  switch (type) {
    case 'LIVE_CANCELLED':
      return 'calendar-x';
    case 'LIVE_ABSENT':
    case 'ABSENCE_NOTICED':
    case 'ATTENDANCE_VALIDATED':
      return 'clipboard-check';
    case 'MEMBER_JOINED':
    case 'CONSENT_REQUESTED':
    case 'CONSENT_GRANTED':
    case 'MEMBER_REMOVED':
      return 'users';
    default:
      return 'calendar';
  }
}
```

- [ ] **Step 5: `NotificationsService`**

`src/app/core/notifications/notifications.service.ts` :

```ts
import { DOCUMENT } from '@angular/common';
import { inject, Injectable, signal } from '@angular/core';
import { NavigationEnd, Router } from '@angular/router';
import { TranslocoService } from '@jsverse/transloco';
import { OidcSecurityService } from 'angular-auth-oidc-client';
import { filter, firstValueFrom } from 'rxjs';
import { NotificationView, UnreadCount } from '../api/api.types';
import { LanguageService } from '../i18n/language.service';
import { safeInternalUrl } from '../push/push.service';
import { ToastService } from '../../shared/ui/toast.service';
import { notificationText } from './notification-text';
import { NotificationsApi } from './notifications.api';
import { SseMessage, SseParser } from './sse-parser';

/** Délais de reconnexion du flux : 1, 2, 4, 8, 16 puis 30 s. */
const RETRY_DELAYS_MS = [1_000, 2_000, 4_000, 8_000, 16_000, 30_000];
const PAGE_SIZE = 20;
const TOAST_MS = 6_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Notifications de l'utilisateur connecté : compteur, liste (cloche), flux SSE et toasts.
 * Démarré à la connexion (`start`), arrêté à la déconnexion (`stop` vide tout l'état : un appareil partagé ne montre
 * rien du compte précédent). Le flux est lu par `fetch` en streaming avec l'en-tête Authorization (jamais `EventSource`,
 * jamais le jeton dans l'URL).
 */
@Injectable({ providedIn: 'root' })
export class NotificationsService {
  private readonly api = inject(NotificationsApi);
  private readonly oidc = inject(OidcSecurityService);
  private readonly router = inject(Router);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly document = inject(DOCUMENT);

  readonly unreadCount = signal(0);
  readonly items = signal<NotificationView[]>([]);
  readonly hasMore = signal(false);
  readonly loaded = signal(false);
  readonly loading = signal(false);
  readonly loadError = signal(false);
  readonly panelOpen = signal(false);

  private userId: string | null = null;
  /** Incrémenté à chaque arrêt : toute réponse d'une génération précédente est ignorée. */
  private generation = 0;
  private abort: AbortController | null = null;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private attempt = 0;
  private streaming = false;
  /** Notification à marquer lue, arrivée par `?n=` avant le démarrage du service. */
  private pendingRead: string | null = null;
  private readonly onVisibility = () => {
    if (this.document.visibilityState === 'visible') this.reconnectNow();
  };

  constructor() {
    this.router.events
      .pipe(filter((event): event is NavigationEnd => event instanceof NavigationEnd))
      .subscribe(() => this.takeArrivalParam());
  }

  start(userId: string): void {
    if (this.userId === userId) return;
    this.stop();
    this.userId = userId;
    this.document.addEventListener('visibilitychange', this.onVisibility);
    void this.connect(this.generation);
    this.flushPendingRead();
  }

  stop(): void {
    if (this.userId === null && !this.abort && !this.retryTimer) return;
    this.generation++;
    this.userId = null;
    this.abort?.abort();
    this.abort = null;
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.retryTimer = null;
    this.attempt = 0;
    this.streaming = false;
    this.document.removeEventListener('visibilitychange', this.onVisibility);
    this.unreadCount.set(0);
    this.items.set([]);
    this.hasMore.set(false);
    this.loaded.set(false);
    this.loading.set(false);
    this.loadError.set(false);
    this.panelOpen.set(false);
  }

  /** Première page, au premier affichage de la cloche ou de la page. */
  ensureLoaded(): void {
    if (!this.userId || this.loaded() || this.loading()) return;
    this.loadPage(null);
  }

  loadMore(): void {
    if (!this.hasMore() || this.loading()) return;
    this.loadPage(this.lastCreatedAt());
  }

  retry(): void {
    if (this.loading()) return;
    this.loadPage(this.loaded() ? this.lastCreatedAt() : null);
  }

  /** Mise à jour optimiste, puis POST ; en cas d'échec, le compteur est rechargé. */
  markRead(id: string): void {
    const item = this.items().find((x) => x.id === id);
    if (item?.read) return;
    if (item) {
      this.items.update((list) => list.map((x) => (x.id === id ? { ...x, read: true } : x)));
      this.unreadCount.update((count) => Math.max(0, count - 1));
    }
    this.api.markRead(id).subscribe({
      next: () => {
        if (!item) this.refreshCount();
      },
      error: () => this.refreshCount(),
    });
  }

  markAllRead(): void {
    this.items.update((list) => list.map((x) => (x.read ? x : { ...x, read: true })));
    this.unreadCount.set(0);
    this.api.markAllRead().subscribe({ error: () => this.refreshCount() });
  }

  /** Clic sur une ligne ou sur « Voir » d'un toast : marque lue puis navigue (URL interne uniquement). */
  open(n: NotificationView): void {
    if (!n.read) this.markRead(n.id);
    this.panelOpen.set(false);
    const url = safeInternalUrl(n.url);
    if (url) void this.router.navigateByUrl(url);
  }

  text(n: NotificationView): string {
    return notificationText(n, (key, params) => this.transloco.translate(key, params), this.language.lang());
  }

  refreshCount(): void {
    const generation = this.generation;
    this.api.unreadCount().subscribe({
      next: (c) => {
        if (generation === this.generation && this.userId) this.unreadCount.set(c.count);
      },
      error: () => undefined,
    });
  }

  private lastCreatedAt(): string | null {
    const list = this.items();
    return list.length > 0 ? list[list.length - 1].createdAt : null;
  }

  private loadPage(before: string | null): void {
    const generation = this.generation;
    this.loading.set(true);
    this.loadError.set(false);
    this.api.list(before, PAGE_SIZE).subscribe({
      next: (page) => {
        if (generation !== this.generation) return;
        this.items.update((list) => {
          const base = before ? list : [];
          const seen = new Set(base.map((x) => x.id));
          return [...base, ...page.items.filter((x) => !seen.has(x.id))];
        });
        this.hasMore.set(page.hasMore);
        this.loaded.set(true);
        this.loading.set(false);
      },
      error: () => {
        if (generation !== this.generation) return;
        this.loading.set(false);
        this.loadError.set(true);
      },
    });
  }

  private async connect(generation: number): Promise<void> {
    if (generation !== this.generation || !this.userId) return;
    const abort = new AbortController();
    this.abort = abort;
    try {
      const token = await firstValueFrom(this.oidc.getAccessToken());
      if (generation !== this.generation) return;
      const response = await fetch(`${this.api.base}/stream`, {
        headers: { Authorization: `Bearer ${token}`, Accept: 'text/event-stream' },
        cache: 'no-store',
        signal: abort.signal,
      });
      if (!response.ok || !response.body) throw new Error(`stream ${response.status}`);
      this.streaming = true;
      this.attempt = 0;
      this.refreshCount();
      const reader = response.body.getReader();
      const decoder = new TextDecoder();
      const parser = new SseParser();
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        for (const message of parser.push(decoder.decode(value, { stream: true }))) this.onMessage(message);
      }
    } catch {
      // réseau coupé, 401, serveur arrêté ou arrêt volontaire : traité ci-dessous
    } finally {
      if (this.abort === abort) this.abort = null;
      this.streaming = false;
    }
    if (generation === this.generation && this.userId) this.scheduleReconnect(generation);
  }

  private scheduleReconnect(generation: number): void {
    const delay = RETRY_DELAYS_MS[Math.min(this.attempt, RETRY_DELAYS_MS.length - 1)];
    this.attempt++;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null;
      void this.connect(generation);
    }, delay);
  }

  /** Onglet de nouveau visible et flux tombé (reconnexion en attente) : on n'attend pas le délai. */
  private reconnectNow(): void {
    if (!this.userId || this.streaming || !this.retryTimer) return;
    clearTimeout(this.retryTimer);
    this.retryTimer = null;
    void this.connect(this.generation);
  }

  private onMessage(message: SseMessage): void {
    try {
      if (message.event === 'unread') this.unreadCount.set((JSON.parse(message.data) as UnreadCount).count);
      else if (message.event === 'notification') this.receive(JSON.parse(message.data) as NotificationView);
    } catch {
      // message illisible : ignoré
    }
  }

  private receive(n: NotificationView): void {
    if (this.loaded()) this.items.update((list) => (list.some((x) => x.id === n.id) ? list : [n, ...list]));
    if (this.document.visibilityState === 'visible' && !this.panelOpen()) {
      this.toasts.show(this.text(n), 'info', { label: this.transloco.translate('notifications.view'), run: () => this.open(n) }, TOAST_MS);
    }
  }

  /** Arrivée depuis un push (`?n=<id>`) : marque lue, puis retire le paramètre sans recharger la page. */
  private takeArrivalParam(): void {
    const id = this.router.parseUrl(this.router.url).queryParams['n'];
    if (typeof id !== 'string') return;
    if (UUID.test(id)) this.pendingRead = id;
    void this.router.navigate([], { queryParams: { n: null }, queryParamsHandling: 'merge', replaceUrl: true });
    this.flushPendingRead();
  }

  private flushPendingRead(): void {
    if (!this.userId || !this.pendingRead) return;
    const id = this.pendingRead;
    this.pendingRead = null;
    this.markRead(id);
  }
}
```

**Point de relecture (Review Focus 3) :**
- `stop()` incrémente `generation`, interrompt `fetch` (`abort()`), annule le minuteur et vide **tous** les signaux.
- Chaque réponse asynchrone (page, compteur, flux) compare sa génération avant d'écrire.
- Une seule connexion à la fois : `connect` n'est appelé que par `start`, par le minuteur ou par `reconnectNow`. Ce dernier ne fait rien si le flux est ouvert ou si une connexion est en cours sans minuteur.

- [ ] **Step 6: Démarrage et arrêt**

Dans `src/app/app.ts` :

1. Ajouter l'import `import { NotificationsService } from './core/notifications/notifications.service';`.
2. Ajouter `untracked` à l'import `@angular/core` : `import { Component, computed, effect, ElementRef, inject, signal, untracked, viewChild } from '@angular/core';`.
3. Ajouter le champ `private readonly notifications = inject(NotificationsService);` après `private readonly push = inject(PushService);`.
4. Dans le constructeur, après l'`effect` qui ferme le menu, ajouter :

```ts
    // notifications : démarrées une fois la session chargée, arrêtées (état vidé) à la déconnexion.
    // untracked : start/stop lisent et écrivent les signaux du service, que cet effet ne doit pas suivre.
    effect(() => {
      const me = this.session.me();
      const authenticated = this.auth.isAuthenticated();
      untracked(() => {
        if (authenticated && me) this.notifications.start(me.id);
        else this.notifications.stop();
      });
    });
```

Dans `src/app/core/auth/auth.service.ts` :

1. Ajouter l'import `import { NotificationsService } from '../notifications/notifications.service';`.
2. Ajouter le champ `private readonly notifications = inject(NotificationsService);` après `private readonly push = inject(PushService);`.
3. Remplacer la méthode `logout()` par :

```ts
  logout(): Promise<void> {
    this.preferred.clear();
    this.notifications.stop();
    return this.push.forget().finally(() => this.oidc.logoff().subscribe());
  }
```

`NotificationsService` n'injecte pas `AuthService` : il n'y a pas de dépendance circulaire.

- [ ] **Step 7: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi, budget initial sous 600 kB (pas d'avertissement `initial exceeded maximum budget`).

- [ ] **Step 8: Vérification manuelle (backend et `npx ng serve` lancés)**

1. Élève connecté dans le navigateur A, outils de développement ouverts, onglet Réseau :
   - une requête `stream` de type `fetch` reste ouverte ;
   - l'URL ne contient aucun jeton ;
   - l'en-tête `Authorization` est présent.
2. Le prof planifie une séance dans le navigateur B : un toast « Nouvelle séance… » avec « Voir » apparaît chez l'élève en moins de 2 s. « Voir » ouvre `/sessions/<id>`.
3. Ouvrir `http://localhost:4200/agenda?n=<id d'une notification non lue de l'élève>` : l'URL devient `/agenda` et la notification est lue (`curl …/api/notifications`).

- [ ] **Point de contrôle**

Créés : `src/app/core/notifications/{notifications.api,sse-parser,notification-text,notifications.service}.ts`.

Modifiés :
- `public/i18n/fr.json`, `public/i18n/ar.json` ;
- `src/app/app.ts`, `src/app/core/auth/auth.service.ts`.

---

## Task 6: Frontend — cloche, panneau, page `/notifications` et réglages dans le profil

**Files:**
- Create: `elearn-frontend/src/app/core/notifications/notification-list.component.ts`
- Create: `elearn-frontend/src/app/core/notifications/notification-bell.component.ts`
- Create: `elearn-frontend/src/app/core/notifications/notifications.page.ts`
- Create: `elearn-frontend/src/app/core/notifications/notification-prefs.component.ts`
- Modify: `elearn-frontend/src/app/app.ts`, `elearn-frontend/src/app/app.html`, `elearn-frontend/src/app/app.routes.ts`
- Modify: `elearn-frontend/src/app/features/profile/profile.page.ts`

**Interfaces:**
- Consumes : `NotificationsService` (tâche 5), `NotificationsApi.preferences()/savePreferences()`, `notificationIcon`, `relativeTime`, `ShellLayout.desktop()`, `SessionStore.roles()`, `PushToggleComponent`.
- Produces :
  - `<app-notification-bell placement="sidebar" | "header" [dark]>` (testids `notif-bell`, `notif-badge`, `notif-panel`) ;
  - `<app-notification-list [showTitle]> (opened)` (testids `notif-item`, `notif-read-all`, `notif-more`, `notif-empty`, `notif-error`) ;
  - `NotificationsPage` (route `/notifications`, testid `notif-page`) ;
  - `<app-notification-prefs>` (testids `notif-prefs`, `notif-pref-<TYPE>`).

- [ ] **Step 1: Liste (partagée par le panneau et la page)**

`src/app/core/notifications/notification-list.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, DestroyRef, inject, input, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { NotificationView } from '../api/api.types';
import { LanguageService } from '../i18n/language.service';
import { ButtonComponent } from '../../shared/ui/button.component';
import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { notificationIcon, relativeTime } from './notification-text';
import { NotificationsService } from './notifications.service';

/** Historique des notifications : lignes, états vide / erreur / chargement, « Tout marquer comme lu », « Voir plus ». */
@Component({
  selector: 'app-notification-list',
  imports: [TranslocoPipe, ButtonComponent, EmptyStateComponent, IconComponent, SkeletonComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex min-h-0 flex-1 flex-col' },
  template: `
    @if (showTitle()) {
      <h2 class="border-b border-line-faint px-4 py-3 font-display text-[17px] font-bold">{{ 'notifications.title' | transloco }}</h2>
    }
    <div class="min-h-0 flex-1 overflow-y-auto">
      @if (!service.loaded() && service.loadError()) {
        <div role="alert" class="flex flex-col items-start gap-3 p-4" data-testid="notif-error">
          <p class="font-semibold text-danger">{{ 'notifications.error' | transloco }}</p>
          <button type="button" appBtn variant="secondary" size="sm" (click)="service.retry()">{{ 'common.retry' | transloco }}</button>
        </div>
      } @else if (!service.loaded()) {
        <div class="flex flex-col gap-2 p-4">
          <app-skeleton [h]="56" [r]="12" />
          <app-skeleton [h]="56" [r]="12" />
          <app-skeleton [h]="56" [r]="12" />
        </div>
      } @else if (service.items().length === 0) {
        <div class="p-4" data-testid="notif-empty">
          <app-empty-state icon="bell" [title]="'notifications.emptyTitle' | transloco" [text]="'notifications.emptyText' | transloco" />
        </div>
      } @else {
        <ul>
          @for (n of service.items(); track n.id) {
            <li class="border-b border-line-faint last:border-b-0">
              <button
                type="button"
                data-testid="notif-item"
                class="flex min-h-14 w-full items-start gap-3 px-4 py-3 text-start hover:bg-paper-2"
                [attr.data-read]="n.read"
                (click)="open(n)"
              >
                <span class="mt-0.5 flex size-9 shrink-0 items-center justify-center rounded-full bg-primary-tint text-primary-strong">
                  <app-icon [name]="icon(n)" [size]="18" />
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block" [class.font-semibold]="!n.read">{{ text(n) }}</span>
                  <span class="block text-caption text-ink-3">{{ relative(n.createdAt) }}</span>
                </span>
                @if (!n.read) {
                  <span class="mt-2 size-2.5 shrink-0 rounded-full bg-primary" aria-hidden="true"></span>
                  <span class="sr-only">{{ 'notifications.unread' | transloco }}</span>
                }
              </button>
            </li>
          }
        </ul>
        @if (service.loadError()) {
          <p role="alert" class="px-4 py-2 text-small font-semibold text-danger" data-testid="notif-error">
            {{ 'notifications.error' | transloco }}
            <button type="button" appBtn variant="link" size="sm" (click)="service.retry()">{{ 'common.retry' | transloco }}</button>
          </p>
        }
      }
    </div>
    @if (service.loaded() && service.items().length > 0) {
      <div class="flex flex-wrap items-center gap-2 border-t border-line-faint px-4 py-3">
        @if (service.unreadCount() > 0) {
          <button type="button" appBtn variant="link" size="sm" data-testid="notif-read-all" (click)="service.markAllRead()">
            {{ 'notifications.readAll' | transloco }}
          </button>
        }
        @if (service.hasMore()) {
          <button type="button" appBtn variant="secondary" size="sm" class="ms-auto" data-testid="notif-more"
                  [loading]="service.loading()" (click)="service.loadMore()">
            {{ 'notifications.more' | transloco }}
          </button>
        }
      </div>
    }
  `,
})
export class NotificationListComponent {
  /** Faux sur la page (son titre est dans la barre du haut). */
  readonly showTitle = input(true);
  /** Une ligne a été ouverte (le panneau se ferme). */
  readonly opened = output<void>();

  protected readonly service = inject(NotificationsService);
  private readonly language = inject(LanguageService);
  private readonly now = signal(new Date());

  constructor() {
    this.service.ensureLoaded();
    const timer = setInterval(() => this.now.set(new Date()), 60_000);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));
  }

  protected text(n: NotificationView): string {
    this.language.lang(); // re-rendu au changement de langue
    return this.service.text(n);
  }

  protected relative(iso: string): string {
    return relativeTime(iso, this.language.lang(), this.now());
  }

  protected icon(n: NotificationView) {
    return notificationIcon(n.type);
  }

  protected open(n: NotificationView): void {
    this.opened.emit();
    this.service.open(n);
  }
}
```

- [ ] **Step 2: Cloche (panneau sur ordinateur, lien vers la page sur mobile)**

`src/app/core/notifications/notification-bell.component.ts` :

```ts
import { CdkTrapFocus } from '@angular/cdk/a11y';
import { ChangeDetectionStrategy, Component, computed, ElementRef, inject, input } from '@angular/core';
import { RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { ShellLayout } from '../layout/shell-layout';
import { IconComponent } from '../../shared/ui/icon.component';
import { NotificationListComponent } from './notification-list.component';
import { NotificationsService } from './notifications.service';

/**
 * Cloche de la coquille, tous rôles. ≥ 1024 px : panneau déroulant (focus piégé, Échap et clic extérieur ferment).
 * Mobile : lien vers /notifications. Pastille « 99+ » au-delà de 99.
 */
@Component({
  selector: 'app-notification-bell',
  imports: [CdkTrapFocus, RouterLink, TranslocoPipe, IconComponent, NotificationListComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'block', '(document:click)': 'onDocumentClick($event)', '(document:keydown.escape)': 'close()' },
  template: `
    @if (layout.desktop()) {
      <button
        type="button"
        data-testid="notif-bell"
        class="relative flex size-11 items-center justify-center rounded-full"
        [class]="dark() ? 'text-white hover:bg-white/12' : 'text-ink-2 hover:bg-canvas'"
        aria-haspopup="dialog"
        [attr.aria-expanded]="service.panelOpen()"
        [attr.aria-controls]="service.panelOpen() ? 'notif-panel' : null"
        [attr.aria-label]="(count() > 0 ? 'notifications.bellUnread' : 'notifications.bell') | transloco: { n: count() }"
        (click)="toggle()"
      >
        <app-icon name="bell" [size]="20" />
        @if (count() > 0) {
          <span data-testid="notif-badge" aria-hidden="true"
                class="absolute -end-0.5 -top-0.5 flex h-5 min-w-5 items-center justify-center rounded-full bg-danger px-1 text-[11px] font-bold text-white">
            <bdi dir="ltr">{{ badge() }}</bdi>
          </span>
        }
      </button>
      @if (service.panelOpen()) {
        <div
          id="notif-panel"
          data-testid="notif-panel"
          role="dialog"
          [attr.aria-label]="'notifications.title' | transloco"
          cdkTrapFocus
          [cdkTrapFocusAutoCapture]="true"
          class="fixed z-[950] flex max-h-[min(640px,calc(100dvh-32px))] w-[400px] flex-col overflow-hidden rounded-2xl bg-surface text-ink shadow-toast"
          [class]="placement() === 'sidebar' ? 'top-4 start-[264px]' : 'top-16 end-4'"
        >
          <app-notification-list (opened)="close()" />
        </div>
      }
    } @else {
      <a
        routerLink="/notifications"
        data-testid="notif-bell"
        class="relative flex size-11 items-center justify-center rounded-full text-ink-2 hover:bg-canvas"
        [attr.aria-label]="(count() > 0 ? 'notifications.bellUnread' : 'notifications.bell') | transloco: { n: count() }"
      >
        <app-icon name="bell" [size]="22" />
        @if (count() > 0) {
          <span data-testid="notif-badge" aria-hidden="true"
                class="absolute -end-0.5 -top-0.5 flex h-5 min-w-5 items-center justify-center rounded-full bg-danger px-1 text-[11px] font-bold text-white">
            <bdi dir="ltr">{{ badge() }}</bdi>
          </span>
        }
      </a>
    }
  `,
})
export class NotificationBellComponent {
  /** `sidebar` : barre latérale (panneau à côté) ; `header` : barre haute (panneau sous la cloche, côté fin). */
  readonly placement = input<'sidebar' | 'header'>('header');
  /** Barre latérale sombre de l'administration. */
  readonly dark = input(false);

  protected readonly service = inject(NotificationsService);
  protected readonly layout = inject(ShellLayout);
  private readonly host = inject<ElementRef<HTMLElement>>(ElementRef);

  protected readonly count = computed(() => this.service.unreadCount());
  protected readonly badge = computed(() => (this.count() > 99 ? '99+' : String(this.count())));

  protected toggle(): void {
    const open = !this.service.panelOpen();
    this.service.panelOpen.set(open);
    if (open) this.service.ensureLoaded();
  }

  protected close(): void {
    if (this.service.panelOpen()) this.service.panelOpen.set(false);
  }

  protected onDocumentClick(event: MouseEvent): void {
    if (this.service.panelOpen() && !this.host.nativeElement.contains(event.target as Node)) this.close();
  }
}
```

`cdkTrapFocusAutoCapture` donne le focus au premier élément du panneau à l'ouverture et le rend à la cloche à la fermeture.

- [ ] **Step 3: Page mobile `/notifications`**

`src/app/core/notifications/notifications.page.ts` :

```ts
import { Location } from '@angular/common';
import { ChangeDetectionStrategy, Component, inject } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { NotificationListComponent } from './notification-list.component';

@Component({
  selector: 'app-notifications-page',
  imports: [TranslocoPipe, TopBarComponent, NotificationListComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-lg flex-col gap-4" data-testid="notif-page">
      <app-top-bar class="-mx-3" [title]="'notifications.title' | transloco" [focusTitle]="true" (back)="back()" />
      <div class="flex flex-col overflow-hidden rounded-[18px] bg-surface shadow-card">
        <app-notification-list [showTitle]="false" />
      </div>
    </section>
  `,
})
export class NotificationsPage {
  private readonly location = inject(Location);
  private readonly router = inject(Router);

  protected back(): void {
    if (history.length > 1) this.location.back();
    else void this.router.navigateByUrl('/');
  }
}
```

Dans `src/app/app.routes.ts`, ajouter avant la route `path: 'agenda/new'` :

```ts
  {
    path: 'notifications',
    canActivate: [authGuard, onboardedGuard],
    loadComponent: () => import('./core/notifications/notifications.page').then((m) => m.NotificationsPage),
  },
```

- [ ] **Step 4: Cloche dans la coquille**

Dans `src/app/app.ts` :

1. Ajouter l'import `import { NotificationBellComponent } from './core/notifications/notification-bell.component';`.
2. Ajouter `NotificationBellComponent` au tableau `imports` du `@Component`.

Dans `src/app/app.html` :

1. Barre latérale : remplacer :

```html
        @if (dark()) {
          <span class="rounded-full bg-white/12 px-2.5 py-0.5 text-caption font-bold">{{ 'ui.adminBadge' | transloco }}</span>
        }
      </div>
```

par :

```html
        @if (dark()) {
          <span class="rounded-full bg-white/12 px-2.5 py-0.5 text-caption font-bold">{{ 'ui.adminBadge' | transloco }}</span>
        }
        <app-notification-bell class="ms-auto" placement="sidebar" [dark]="dark()" />
      </div>
```

2. Barre haute : remplacer :

```html
        @if (auth.isAuthenticated()) {
          <div #menuRoot class="relative">
```

par :

```html
        @if (auth.isAuthenticated()) {
          <app-notification-bell placement="header" />
          <div #menuRoot class="relative">
```

- [ ] **Step 5: Réglages des notifications (profil)**

`src/app/core/notifications/notification-prefs.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { finalize } from 'rxjs';
import { NotificationPrefView, NotificationType } from '../api/api.types';
import { PushToggleComponent } from '../push/push-toggle.component';
import { SessionStore } from '../session/session.store';
import { ButtonComponent } from '../../shared/ui/button.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { NotificationsApi } from './notifications.api';

const SESSION_TYPES: NotificationType[] = [
  'LIVE_REMINDER_30', 'LIVE_STARTING', 'LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_ABSENT', 'LIVE_SUMMARY',
  'ABSENCE_NOTICED', 'ATTENDANCE_VALIDATED',
];
const GROUP_TYPES: NotificationType[] = ['MEMBER_JOINED', 'CONSENT_REQUESTED', 'CONSENT_GRANTED', 'MEMBER_REMOVED'];

/** Types reçus par chaque rôle (spec §3.3) : seuls ceux-là sont proposés. */
const ROLE_TYPES: Record<string, NotificationType[]> = {
  TEACHER: ['LIVE_REMINDER_30', 'ABSENCE_NOTICED', 'MEMBER_JOINED', 'CONSENT_GRANTED'],
  STUDENT: ['LIVE_REMINDER_30', 'LIVE_STARTING', 'LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_SUMMARY', 'ATTENDANCE_VALIDATED', 'MEMBER_REMOVED'],
  PARENT: ['LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_ABSENT', 'CONSENT_REQUESTED', 'MEMBER_REMOVED'],
};

/** Section « Notifications » du profil : activation du Web Push, puis push par type (la cloche reçoit toujours tout). */
@Component({
  selector: 'app-notification-prefs',
  imports: [TranslocoPipe, ButtonComponent, PushToggleComponent, SkeletonComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="flex flex-col gap-4 rounded-[18px] bg-surface p-4 shadow-card" data-testid="notif-prefs">
      <h2 class="font-display text-h2 font-bold">{{ 'notifications.prefs.title' | transloco }}</h2>
      <app-push-toggle />
      @if (themes().length > 0) {
        <p class="text-small text-ink-2">{{ 'notifications.prefs.intro' | transloco }}</p>
        @if (loadError()) {
          <div role="alert" class="flex flex-wrap items-center gap-3">
            <p class="min-w-0 flex-1 font-semibold text-danger">{{ 'notifications.prefs.loadError' | transloco }}</p>
            <button type="button" appBtn variant="secondary" size="sm" (click)="load()">{{ 'common.retry' | transloco }}</button>
          </div>
        } @else if (!prefs()) {
          <app-skeleton [h]="160" [r]="14" />
        } @else {
          @for (theme of themes(); track theme.key) {
            <div class="flex flex-col">
              <div class="flex items-center gap-3 pb-1">
                <h3 class="min-w-0 flex-1 text-[15px] font-semibold text-ink-2">{{ 'notifications.prefs.' + theme.key | transloco }}</h3>
                <span class="w-14 text-center text-caption font-semibold text-ink-3" aria-hidden="true">{{ 'notifications.prefs.push' | transloco }}</span>
              </div>
              <ul class="divide-y divide-line-faint">
                @for (type of theme.types; track type) {
                  <li class="flex min-h-14 items-center gap-3">
                    <div class="min-w-0 flex-1">
                      <p class="font-semibold">{{ 'notifications.pref.' + type | transloco }}</p>
                      @if (isCritical(type)) {
                        <p class="text-caption text-ink-3">{{ 'notifications.prefs.always' | transloco }}</p>
                      }
                    </div>
                    <button
                      type="button"
                      role="switch"
                      class="flex h-11 w-14 shrink-0 items-center justify-center disabled:cursor-not-allowed disabled:opacity-60"
                      [attr.data-testid]="'notif-pref-' + type"
                      [attr.aria-label]="('notifications.pref.' + type | transloco) + ' — ' + ('notifications.prefs.push' | transloco)"
                      [attr.aria-checked]="enabled(type)"
                      [disabled]="isCritical(type) || saving().has(type)"
                      (click)="toggle(type)"
                    >
                      <span class="relative h-7 w-12 rounded-full transition" [class]="enabled(type) ? 'bg-success' : 'bg-line-strong'">
                        <span class="absolute top-1 size-5 rounded-full bg-white transition-all" [style.inset-inline-start.px]="enabled(type) ? 24 : 4"></span>
                      </span>
                    </button>
                  </li>
                }
              </ul>
            </div>
          }
        }
      }
    </section>
  `,
})
export class NotificationPrefsComponent {
  private readonly api = inject(NotificationsApi);
  private readonly session = inject(SessionStore);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);

  protected readonly prefs = signal<NotificationPrefView[] | null>(null);
  protected readonly loadError = signal(false);
  protected readonly saving = signal<ReadonlySet<NotificationType>>(new Set());

  private readonly visible = computed(() => {
    const types = new Set<NotificationType>();
    for (const role of this.session.roles()) (ROLE_TYPES[role] ?? []).forEach((t) => types.add(t));
    return types;
  });
  protected readonly themes = computed(() =>
    [
      { key: 'sessions', types: SESSION_TYPES.filter((t) => this.visible().has(t)) },
      { key: 'groups', types: GROUP_TYPES.filter((t) => this.visible().has(t)) },
    ].filter((theme) => theme.types.length > 0),
  );

  constructor() {
    this.load();
  }

  protected load(): void {
    this.loadError.set(false);
    this.api.preferences().subscribe({
      next: (list) => this.prefs.set(list),
      error: () => this.loadError.set(true),
    });
  }

  protected isCritical(type: NotificationType): boolean {
    return this.prefs()?.find((p) => p.type === type)?.critical ?? false;
  }

  protected enabled(type: NotificationType): boolean {
    return this.prefs()?.find((p) => p.type === type)?.pushEnabled ?? true;
  }

  /** Enregistré à chaque bascule ; en cas d'échec, l'interrupteur reprend sa position et une erreur s'affiche. */
  protected toggle(type: NotificationType): void {
    if (!this.prefs() || this.isCritical(type) || this.saving().has(type)) return;
    const next = !this.enabled(type);
    this.setLocal(type, next);
    this.saving.update((s) => new Set(s).add(type));
    this.api
      .savePreferences([{ type, pushEnabled: next }])
      .pipe(
        finalize(() =>
          this.saving.update((s) => {
            const copy = new Set(s);
            copy.delete(type);
            return copy;
          }),
        ),
      )
      .subscribe({
        error: () => {
          this.setLocal(type, !next);
          this.toasts.error(this.transloco.translate('notifications.prefs.error'));
        },
      });
  }

  private setLocal(type: NotificationType, pushEnabled: boolean): void {
    this.prefs.update((list) => list?.map((p) => (p.type === type ? { ...p, pushEnabled } : p)) ?? null);
  }
}
```

Dans `src/app/features/profile/profile.page.ts` :

1. Remplacer l'import `import { PushToggleComponent } from '../../core/push/push-toggle.component';` par `import { NotificationPrefsComponent } from '../../core/notifications/notification-prefs.component';`.
2. Dans le tableau `imports` du `@Component`, remplacer `PushToggleComponent` par `NotificationPrefsComponent`.
3. Dans le gabarit, remplacer :

```html
      <app-push-toggle />
      <form class="flex flex-col gap-5" [formGroup]="form" (ngSubmit)="save()">
```

par :

```html
      <form class="flex flex-col gap-5" [formGroup]="form" (ngSubmit)="save()">
```

4. Dans le gabarit, remplacer :

```html
      </form>

      <button type="button" appBtn variant="secondary" size="lg" [block]="true" data-testid="profile-logout" (click)="auth.logout()">
```

par :

```html
      </form>

      <app-notification-prefs />

      <button type="button" appBtn variant="secondary" size="lg" [block]="true" data-testid="profile-logout" (click)="auth.logout()">
```

Les testids de `<app-push-toggle>` (`push-enable`, `push-on`…) restent présents dans le profil, désormais dans la section « Notifications ».

- [ ] **Step 6: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi ; un chunk paresseux `notifications-page` apparaît ; le budget initial reste sous 600 kB.

- [ ] **Step 7: Vérification manuelle**

1. **Ordinateur (≥ 1024 px), FR :**
   - la cloche figure dans la barre latérale, avec la pastille du nombre de non-lues ;
   - le clic ouvre `notif-panel` et le focus entre dans le panneau ; Tab reste dans le panneau ;
   - Échap ferme et rend le focus à la cloche ; un clic hors du panneau ferme aussi.
2. Clic sur une ligne : la ligne passe en lue, le compteur baisse et la page de la séance s'ouvre. Une notification dont l'URL serait externe se marque lue sans navigation (relecture de `safeInternalUrl`).
3. **Mobile (DevTools, 390 px) :** la cloche de l'en-tête ouvre `/notifications` ; « Voir plus » charge la page suivante ; « Tout marquer comme lu » met le compteur à 0.
4. **Arabe :**
   - textes traduits, heure relative en arabe, chiffres occidentaux ;
   - panneau du côté début (miroir) ;
   - la pastille « 99+ » ne s'inverse pas.
5. **Profil :**
   - élève : thèmes « Séances » et « Vie du groupe » ; « Séance annulée » et « Retrait d'un groupe » sont cochés, désactivés, avec la mention « Toujours envoyée » ;
   - prof : pas de « Présence enregistrée », mais « Absence prévenue par un parent » ;
   - couper le backend puis basculer un interrupteur : il revient à sa position et un toast d'erreur apparaît.

- [ ] **Point de contrôle**

Créés : `src/app/core/notifications/{notification-list.component,notification-bell.component,notifications.page,notification-prefs.component}.ts`.

Modifiés : `src/app/app.ts`, `src/app/app.html`, `src/app/app.routes.ts`, `src/app/features/profile/profile.page.ts`.

---

# Livraison A1 : agenda frontend

## Task 7: Frontend — vues Jour / Semaine / Mois, filtre par groupe, couleurs de groupe

**Files:**
- Modify: `elearn-frontend/public/i18n/fr.json`, `elearn-frontend/public/i18n/ar.json` (`live.agenda.*`)
- Modify: `elearn-frontend/src/app/features/live/live-time.ts` (fonctions de mois)
- Create: `elearn-frontend/src/app/features/live/group-color.ts`
- Create: `elearn-frontend/src/app/features/live/agenda-prefs.ts`
- Create: `elearn-frontend/src/app/features/live/group-filter.component.ts`
- Create: `elearn-frontend/src/app/features/live/month-grid.component.ts`
- Create: `elearn-frontend/src/app/features/live/month-compact.component.ts`
- Modify: `elearn-frontend/src/app/features/live/session-row.component.ts`
- Modify (réécriture complète): `elearn-frontend/src/app/features/live/agenda.page.ts`

**Interfaces:**
- Consumes :
  - `LiveApi.agenda(from, to, childId?)` (limite backend : 62 jours ; la vue mois en demande 42) ;
  - `TeacherApi.listGroups()` ;
  - `SessionCard` (`groupId`, `groupColor`, `status`, `startsAt`) ;
  - `live-time.ts` existant (`addDays`, `mondayOf`, `weekOf`, `isoDateOf`, `timeOf`, `longDay`, `formatDate`, `dayNumber`, `weekdayOf`, `WEEKDAYS`, `todayIso`).
- Produces :
  - `live-time.ts` : `firstOfMonth(date): IsoDate`, `addMonths(date, n): IsoDate`, `monthGridOf(date): IsoDate[]` (42 jours), `isValidIsoDate(value): value is string`
  - `group-color.ts` : `GROUP_PALETTE`, `groupColor(groupId: string, color: string | null | undefined): string`, `sessionColor(s: { groupId: string; groupColor: string | null }): string`
  - `agenda-prefs.ts` : `type AgendaView = 'day' | 'week' | 'month'`, `readView()`, `saveView(v)`, `readGroups(): string[]`, `saveGroups(ids: Iterable<string>)`
  - `<app-group-filter [groups]="FilterGroup[]" [selected]="ReadonlySet<string>" (selectedChange)>` ; `interface FilterGroup { id: string; name: string; color: string }`
  - `<app-month-grid [days] [month] [sessions] [today] [canPlan] (dayPicked)>` (testids `agenda-month`, `agenda-month-day-<date>`, `agenda-month-pill`, `agenda-month-more`, `agenda-month-plan-<date>`)
  - `<app-month-compact [days] [month] [sessions] [today] [selected] (picked)>`
  - `AgendaPage` : testids `agenda-view-day|week|month`, `agenda-filter-all`, `agenda-filter-<groupId>`, `agenda-week-list`

- [ ] **Step 1: Textes FR et AR**

Dans `public/i18n/fr.json`, remplacer :

```json
      "kidWhen": "{{day}} à {{time}}",
```

par :

```json
      "kidWhen": "{{day}} à {{time}}",
      "view": {
        "label": "Affichage de l’agenda",
        "day": "Jour",
        "week": "Semaine",
        "month": "Mois"
      },
      "month": {
        "prev": "Mois précédent",
        "next": "Mois suivant",
        "more": "+{{n}}",
        "moreLabel": "{{n}} autres séances, voir la journée"
      },
      "weekEmpty": "Aucune séance cette semaine",
      "filter": {
        "label": "Filtrer par groupe",
        "all": "Tous"
      },
      "slot": "Planifier le {{day}} à {{time}}",
      "slotDay": "Planifier une séance le {{day}}",
      "slotHint": "+ Planifier",
```

Dans `public/i18n/ar.json`, remplacer :

```json
      "kidWhen": "{{day}} على الساعة {{time}}",
```

par :

```json
      "kidWhen": "{{day}} على الساعة {{time}}",
      "view": {
        "label": "طريقة عرض الرزنامة",
        "day": "يوم",
        "week": "أسبوع",
        "month": "شهر"
      },
      "month": {
        "prev": "الشهر السابق",
        "next": "الشهر التالي",
        "more": "+{{n}}",
        "moreLabel": "{{n}} حصص أخرى، عرض اليوم"
      },
      "weekEmpty": "لا توجد حصص هذا الأسبوع",
      "filter": {
        "label": "تصفية حسب المجموعة",
        "all": "الكلّ"
      },
      "slot": "برمجة حصّة يوم {{day}} على الساعة {{time}}",
      "slotDay": "برمجة حصّة يوم {{day}}",
      "slotHint": "+ برمجة",
```

Vérifier le JSON :

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && node -e "for (const f of ['fr','ar']) JSON.parse(require('fs').readFileSync('public/i18n/'+f+'.json','utf8')); console.log('ok')"
```

- [ ] **Step 2: Fonctions de mois (`live-time.ts`)**

Ajouter après la fonction `dayNumber` de `src/app/features/live/live-time.ts` :

```ts
/** Premier jour du mois de `date`. */
export function firstOfMonth(date: IsoDate): IsoDate {
  return date.slice(0, 8) + '01';
}

/** Premier jour du mois décalé de `n` mois. */
export function addMonths(date: IsoDate, n: number): IsoDate {
  const [y, m] = date.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1 + n, 1, 12)).toISOString().slice(0, 10);
}

/** Les 42 jours (6 semaines, lundi → dimanche) affichés pour le mois de `date`. */
export function monthGridOf(date: IsoDate): IsoDate[] {
  const start = mondayOf(firstOfMonth(date));
  return Array.from({ length: 42 }, (_, i) => addDays(start, i));
}

/** Date ISO réelle (refuse « 2026-02-30 », « 2026-13-01 », texte libre). */
export function isValidIsoDate(value: string | null | undefined): value is string {
  return !!value && /^\d{4}-\d{2}-\d{2}$/.test(value) && addDays(value, 0) === value;
}
```

- [ ] **Step 3: Couleur de groupe partagée**

`src/app/features/live/group-color.ts` :

```ts
/** Palette fixe de 8 couleurs pour les groupes sans couleur choisie. */
export const GROUP_PALETTE = ['#19779E', '#7A4FB5', '#C2562F', '#2E8A57', '#B8457A', '#8A6D1F', '#3B5BBF', '#A33A3A'] as const;

/** `color` du groupe (#RRGGBB) si elle existe, sinon une couleur de la palette choisie par un hachage stable (FNV-1a) de l'id. */
export function groupColor(groupId: string, color: string | null | undefined): string {
  if (color && /^#[0-9a-fA-F]{6}$/.test(color)) return color;
  let hash = 0x811c9dc5;
  for (let i = 0; i < groupId.length; i++) {
    hash ^= groupId.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193);
  }
  return GROUP_PALETTE[(hash >>> 0) % GROUP_PALETTE.length];
}

export function sessionColor(s: { groupId: string; groupColor: string | null }): string {
  return groupColor(s.groupId, s.groupColor);
}

/** Fond teinté lisible à partir de la couleur du groupe. */
export function tintOf(color: string): string {
  return `color-mix(in srgb, ${color} 14%, white)`;
}
```

- [ ] **Step 4: Mémorisation sur l'appareil**

`src/app/features/live/agenda-prefs.ts` :

```ts
export type AgendaView = 'day' | 'week' | 'month';

const VIEW_KEY = 'elearn.agenda.view';
const GROUPS_KEY = 'elearn.agenda.groups';

/** Vue choisie sur cet appareil ; null si aucune ou stockage indisponible (navigation privée). */
export function readView(): AgendaView | null {
  try {
    const value = localStorage.getItem(VIEW_KEY);
    return value === 'day' || value === 'week' || value === 'month' ? value : null;
  } catch {
    return null;
  }
}

export function saveView(view: AgendaView): void {
  try {
    localStorage.setItem(VIEW_KEY, view);
  } catch {
    // stockage indisponible : le choix vaut pour la session
  }
}

/** Groupes filtrés (ids) ; liste vide = tous. */
export function readGroups(): string[] {
  try {
    const raw = localStorage.getItem(GROUPS_KEY);
    const parsed: unknown = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

export function saveGroups(ids: Iterable<string>): void {
  try {
    localStorage.setItem(GROUPS_KEY, JSON.stringify([...ids]));
  } catch {
    // stockage indisponible
  }
}
```

- [ ] **Step 5: Pastilles de filtre**

`src/app/features/live/group-filter.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, input, output } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';

export interface FilterGroup {
  id: string;
  name: string;
  color: string;
}

/** Filtre par groupe du prof : choix multiple ; « Tous » (aucun choisi) réinitialise. */
@Component({
  selector: 'app-group-filter',
  imports: [TranslocoPipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div role="group" class="flex flex-wrap gap-2" [attr.aria-label]="'live.agenda.filter.label' | transloco">
      <button
        type="button"
        data-testid="agenda-filter-all"
        class="min-h-11 rounded-full px-4 font-semibold"
        [class]="selected().size === 0 ? 'bg-primary-strong text-white' : 'bg-surface text-ink shadow-line'"
        [attr.aria-pressed]="selected().size === 0"
        (click)="selectedChange.emit(none)"
      >
        {{ 'live.agenda.filter.all' | transloco }}
      </button>
      @for (g of groups(); track g.id) {
        <button
          type="button"
          class="inline-flex min-h-11 items-center gap-2 rounded-full px-4 font-semibold"
          [class]="selected().has(g.id) ? 'text-white' : 'bg-surface text-ink shadow-line'"
          [style.background]="selected().has(g.id) ? g.color : null"
          [attr.aria-pressed]="selected().has(g.id)"
          [attr.data-testid]="'agenda-filter-' + g.id"
          (click)="toggle(g.id)"
        >
          <span class="size-2.5 rounded-full" aria-hidden="true" [style.background]="selected().has(g.id) ? 'white' : g.color"></span>
          <span dir="auto">{{ g.name }}</span>
        </button>
      }
    </div>
  `,
})
export class GroupFilterComponent {
  readonly groups = input.required<FilterGroup[]>();
  readonly selected = input.required<ReadonlySet<string>>();
  readonly selectedChange = output<ReadonlySet<string>>();

  protected readonly none: ReadonlySet<string> = new Set<string>();

  protected toggle(id: string): void {
    const next = new Set(this.selected());
    if (next.has(id)) next.delete(id);
    else next.add(id);
    this.selectedChange.emit(next);
  }
}
```

- [ ] **Step 6: Vue mois sur ordinateur**

`src/app/features/live/month-grid.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, input, output } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { sessionColor, tintOf } from './group-color';
import { dayNumber, isoDateOf, longDay, timeOf, WEEKDAYS } from './live-time';

const MAX_PILLS = 3;

/**
 * Vue mois (≥ 1024 px) : 6 semaines, lundi → dimanche (miroir en RTL par la grille). Jusqu'à 3 pastilles par jour,
 * puis « +N » ; le numéro du jour et « +N » basculent en vue jour ; la zone vide d'un jour (prof, jour non passé)
 * ouvre la planification à cette date.
 */
@Component({
  selector: 'app-month-grid',
  imports: [RouterLink, TranslocoPipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="rounded-[18px] bg-surface p-3 shadow-card" data-testid="agenda-month">
      <div class="grid grid-cols-7 gap-1">
        @for (d of weekdays; track d) {
          <div class="pb-1 text-center text-caption font-semibold text-ink-3">{{ 'live.days.' + d | transloco }}</div>
        }
        @for (day of days(); track day) {
          <div
            class="flex min-h-[112px] min-w-0 flex-col gap-1 rounded-xl p-1.5"
            [class]="inMonth(day) ? 'bg-paper-2' : 'bg-paper-2 opacity-50'"
            [attr.data-testid]="'agenda-month-day-' + day"
          >
            <button
              type="button"
              class="flex min-h-7 min-w-7 items-center justify-center self-start rounded-full px-1.5 font-display text-small font-bold"
              [class]="day === today() ? 'bg-primary text-white' : 'text-ink hover:bg-canvas'"
              [attr.aria-label]="dayLabel(day)"
              [attr.aria-current]="day === today() ? 'date' : null"
              (click)="dayPicked.emit(day)"
            >
              <bdi dir="ltr">{{ number(day) }}</bdi>
            </button>
            @for (s of shown(day); track s.id) {
              <a
                data-testid="agenda-month-pill"
                class="flex min-w-0 items-center gap-1 rounded-lg px-1.5 py-0.5 text-caption font-semibold"
                [class.line-through]="s.status === 'CANCELLED'"
                [class.opacity-60]="s.status === 'CANCELLED'"
                [style.background]="tint(s)"
                [style.color]="color(s)"
                [routerLink]="['/sessions', s.id]"
              >
                <bdi dir="ltr" class="shrink-0">{{ time(s.startsAt) }}</bdi>
                <span dir="auto" class="truncate">{{ s.title }}</span>
              </a>
            }
            @if (extra(day) > 0) {
              <button
                type="button"
                data-testid="agenda-month-more"
                class="self-start rounded-lg px-1.5 text-caption font-bold text-primary hover:bg-canvas"
                [attr.aria-label]="'live.agenda.month.moreLabel' | transloco: { n: extra(day) }"
                (click)="dayPicked.emit(day)"
              >
                <bdi dir="ltr">{{ 'live.agenda.month.more' | transloco: { n: extra(day) } }}</bdi>
              </button>
            }
            @if (canPlan() && day >= today()) {
              <button
                type="button"
                class="mt-auto min-h-6 flex-1 rounded-lg text-caption font-semibold text-primary opacity-0 transition hover:bg-primary-tint hover:opacity-100 focus-visible:bg-primary-tint focus-visible:opacity-100"
                [attr.data-testid]="'agenda-month-plan-' + day"
                [attr.aria-label]="'live.agenda.slotDay' | transloco: { day: dayLabel(day) }"
                (click)="plan(day)"
              >
                {{ 'live.agenda.slotHint' | transloco }}
              </button>
            }
          </div>
        }
      </div>
    </div>
  `,
})
export class MonthGridComponent {
  /** Les 42 jours affichés (`monthGridOf`). */
  readonly days = input.required<string[]>();
  /** Mois affiché, `YYYY-MM`. */
  readonly month = input.required<string>();
  readonly sessions = input.required<SessionCard[]>();
  readonly today = input.required<string>();
  /** Prof : la zone vide d'un jour non passé ouvre la planification. */
  readonly canPlan = input(false);
  readonly dayPicked = output<string>();

  private readonly router = inject(Router);
  private readonly language = inject(LanguageService);
  protected readonly weekdays = WEEKDAYS;
  protected readonly number = dayNumber;
  protected readonly time = timeOf;

  private readonly byDay = computed(() => {
    const map = new Map<string, SessionCard[]>();
    for (const s of [...this.sessions()].sort((a, b) => a.startsAt.localeCompare(b.startsAt))) {
      const day = isoDateOf(s.startsAt);
      map.set(day, [...(map.get(day) ?? []), s]);
    }
    return map;
  });

  protected inMonth(day: string): boolean {
    return day.startsWith(this.month());
  }

  protected shown(day: string): SessionCard[] {
    return (this.byDay().get(day) ?? []).slice(0, MAX_PILLS);
  }

  protected extra(day: string): number {
    return Math.max(0, (this.byDay().get(day)?.length ?? 0) - MAX_PILLS);
  }

  protected color(s: SessionCard): string {
    return sessionColor(s);
  }

  protected tint(s: SessionCard): string {
    return tintOf(sessionColor(s));
  }

  protected dayLabel(day: string): string {
    return longDay(day, this.language.lang());
  }

  protected plan(day: string): void {
    void this.router.navigate(['/agenda/new'], { queryParams: { date: day } });
  }
}
```

- [ ] **Step 7: Vue mois compacte (mobile)**

`src/app/features/live/month-compact.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, input, output } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { sessionColor } from './group-color';
import { dayNumber, isoDateOf, longDay, WEEKDAYS } from './live-time';

/** Calendrier compact (mobile) : un point coloré par séance (au plus 3) ; toucher un jour le sélectionne. */
@Component({
  selector: 'app-month-compact',
  imports: [TranslocoPipe],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="rounded-[18px] bg-surface p-2 shadow-card" data-testid="agenda-month">
      <div class="grid grid-cols-7 gap-0.5">
        @for (d of weekdays; track d) {
          <div class="pb-1 text-center text-caption font-semibold text-ink-3">{{ 'live.days.' + d | transloco }}</div>
        }
        @for (day of days(); track day) {
          <button
            type="button"
            class="flex min-h-12 flex-col items-center justify-center gap-1 rounded-xl"
            [class]="cellClass(day)"
            [attr.aria-pressed]="day === selected()"
            [attr.aria-current]="day === today() ? 'date' : null"
            [attr.aria-label]="dayLabel(day)"
            [attr.data-testid]="'agenda-month-day-' + day"
            (click)="picked.emit(day)"
          >
            <bdi dir="ltr" class="text-small font-bold">{{ number(day) }}</bdi>
            <span class="flex h-1.5 gap-0.5" aria-hidden="true">
              @for (c of dots(day); track $index) {
                <span class="size-1.5 rounded-full" [style.background]="c"></span>
              }
            </span>
          </button>
        }
      </div>
    </div>
  `,
})
export class MonthCompactComponent {
  readonly days = input.required<string[]>();
  readonly month = input.required<string>();
  readonly sessions = input.required<SessionCard[]>();
  readonly today = input.required<string>();
  readonly selected = input.required<string>();
  readonly picked = output<string>();

  private readonly language = inject(LanguageService);
  protected readonly weekdays = WEEKDAYS;
  protected readonly number = dayNumber;

  private readonly colorsByDay = computed(() => {
    const map = new Map<string, string[]>();
    for (const s of [...this.sessions()].sort((a, b) => a.startsAt.localeCompare(b.startsAt))) {
      if (s.status === 'CANCELLED') continue;
      const day = isoDateOf(s.startsAt);
      const list = map.get(day) ?? [];
      if (list.length < 3) map.set(day, [...list, sessionColor(s)]);
    }
    return map;
  });

  protected dots(day: string): string[] {
    return this.colorsByDay().get(day) ?? [];
  }

  protected cellClass(day: string): string {
    if (day === this.selected()) return 'bg-ink text-white';
    const muted = day.startsWith(this.month()) ? '' : ' opacity-50';
    return (day === this.today() ? 'bg-primary-tint text-primary-strong' : 'text-ink') + muted;
  }

  protected dayLabel(day: string): string {
    return longDay(day, this.language.lang());
  }
}
```

- [ ] **Step 8: Couleur de groupe dans la ligne de séance**

Dans `src/app/features/live/session-row.component.ts` :

1. Remplacer l'import `import { attendanceTone, CtaKind, ctaFor, ctaLink, DEFAULT_COLOR, soonMinutes } from './session-labels';` par :

```ts
import { sessionColor } from './group-color';
import { attendanceTone, CtaKind, ctaFor, ctaLink, soonMinutes } from './session-labels';
```

2. Dans le gabarit, remplacer `[style.background]="s().groupColor ?? defaultColor"` par `[style.background]="color()"`.
3. Dans la classe, remplacer `protected readonly defaultColor = DEFAULT_COLOR;` par `protected readonly color = computed(() => sessionColor(this.s()));`.

- [ ] **Step 9: Page agenda (vues, filtre, chargement par plage)**

Remplacer tout le contenu de `src/app/features/live/agenda.page.ts` :

```ts
import { NgTemplateOutlet } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, DestroyRef, effect, inject, input, linkedSignal, signal, untracked } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { AttendanceStatus, ChildSummary, GroupView, SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { ShellLayout } from '../../core/layout/shell-layout';
import { PushToggleComponent } from '../../core/push/push-toggle.component';
import { SessionStore } from '../../core/session/session.store';
import { BadgeComponent } from '../../shared/ui/badge.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SegmentedComponent, SegmentedOption } from '../../shared/ui/segmented.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ParentApi } from '../parent/parent.api';
import { subjectStyle, toneOf } from '../student/student-tone';
import { TeacherApi } from '../teacher/teacher.api';
import { AgendaView, readGroups, readView, saveGroups, saveView } from './agenda-prefs';
import { groupColor } from './group-color';
import { FilterGroup, GroupFilterComponent } from './group-filter.component';
import { LiveApi } from './live.api';
import {
  addDays, addMonths, firstOfMonth, formatDate, isoDateOf, isValidIsoDate, longDay, monthGridOf, timeOf, todayIso, weekOf,
} from './live-time';
import { MonthCompactComponent } from './month-compact.component';
import { MonthGridComponent } from './month-grid.component';
import { attendanceTone, ctaFor } from './session-labels';
import { SessionRowComponent } from './session-row.component';
import { WeekGridComponent } from './week-grid.component';
import { WeekStripComponent } from './week-strip.component';

interface Range {
  from: string;
  to: string;
}

@Component({
  selector: 'app-agenda-page',
  imports: [
    NgTemplateOutlet, RouterLink, TranslocoPipe, BadgeComponent, ButtonComponent, EmptyStateComponent, IconComponent, SkeletonComponent,
    SessionRowComponent, SegmentedComponent, PushToggleComponent, WeekGridComponent, WeekStripComponent, MonthGridComponent,
    MonthCompactComponent, GroupFilterComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="flex flex-col gap-5">
      <header class="flex items-start gap-3">
        <div class="min-w-0 flex-1">
          <p dir="auto" class="text-[15px] text-ink-3">{{ (kid() ? 'live.agenda.helloKid' : 'live.agenda.hello') | transloco: { name: firstName() } }}</p>
          <h1 class="font-display text-h1 font-bold">{{ 'live.agenda.title' | transloco }}</h1>
          @if (!kid() && view() === 'week') {
            <p class="text-small text-ink-3">{{ 'live.agenda.weekOf' | transloco: { date: weekLabel() } }}</p>
          } @else if (!kid() && view() === 'month') {
            <p class="text-small text-ink-3" data-testid="agenda-month-label">{{ monthLabel() }}</p>
          }
        </div>
        @if (isTeacher()) {
          <a appBtn size="sm" routerLink="/agenda/new" data-testid="agenda-plan">
            <app-icon name="plus" [size]="18" /> {{ (layout.desktop() ? 'live.agenda.planLong' : 'live.agenda.planShort') | transloco }}
          </a>
        }
      </header>
      <app-push-toggle />

      @if (parentView()) {
        @if (childrenLoaded() && children().length === 0) {
          <app-empty-state icon="users" [title]="'live.agenda.noChildren' | transloco" />
        } @else {
          <app-segmented
            [options]="childOptions()"
            [value]="childId() ?? ''"
            (valueChange)="childId.set($event)"
            [label]="'live.agenda.childTabs' | transloco"
          />
        }
      }

      @if (!kid()) {
        <app-segmented [options]="viewOptions()" [value]="view()" (valueChange)="setView($event)" [label]="'live.agenda.view.label' | transloco" />
      }

      @if (showFilter()) {
        <app-group-filter [groups]="filterGroups()" [selected]="groupFilter()" (selectedChange)="setGroupFilter($event)" />
      }

      @if (error(); as code) {
        <div role="alert" class="flex flex-wrap items-center gap-3 rounded-[18px] bg-danger-soft p-4" data-testid="agenda-error">
          <p class="min-w-0 flex-1 font-semibold text-danger">{{ 'errors.' + code | transloco }}</p>
          <button type="button" appBtn variant="secondary" size="sm" data-testid="agenda-retry" (click)="reload()">{{ 'common.retry' | transloco }}</button>
        </div>
      }

      @if (showBody()) {
      <div role="tabpanel" id="agenda-panel" class="flex flex-col gap-5" [attr.aria-labelledby]="childId() ? 'agenda-tab-' + childId() : null">
      @if (!kid()) {
      <div class="flex items-center gap-2">
        <button type="button" class="flex size-11 items-center justify-center rounded-full bg-surface shadow-line" data-testid="agenda-prev"
                [attr.aria-label]="(view() === 'month' ? 'live.agenda.month.prev' : 'live.agenda.prevWeek') | transloco" (click)="shift(-1)">
          <app-icon name="back" />
        </button>
        <button type="button" class="flex size-11 items-center justify-center rounded-full bg-surface shadow-line" data-testid="agenda-next"
                [attr.aria-label]="(view() === 'month' ? 'live.agenda.month.next' : 'live.agenda.nextWeek') | transloco" (click)="shift(1)">
          <app-icon name="fwd" />
        </button>
        <button type="button" appBtn variant="secondary" size="sm" (click)="pick(today())">{{ 'live.agenda.today' | transloco }}</button>
      </div>
      }

      @if (kid()) {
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
          } @else if (sessions() !== null && !error()) {
            <app-empty-state emoji="📅" [title]="'live.agenda.kidNone' | transloco" />
          } @else if (!error()) {
            <app-skeleton [h]="220" [r]="22" />
          }
        </div>
      } @else if (view() === 'month') {
        @if (visible(); as list) {
          @if (layout.desktop()) {
            <app-month-grid [days]="monthDays()" [month]="monthKey()" [sessions]="list" [today]="today()" [canPlan]="isTeacher()" (dayPicked)="openDay($event)" />
          } @else {
            <app-month-compact [days]="monthDays()" [month]="monthKey()" [sessions]="list" [today]="today()" [selected]="selected()" (picked)="pick($event)" />
            <ng-container [ngTemplateOutlet]="dayList" />
          }
        } @else if (!error()) {
          <app-skeleton [h]="384" [r]="18" />
        }
      } @else if (view() === 'week') {
        @if (visible(); as list) {
          @if (gridMode()) {
            <app-week-grid [days]="week()" [sessions]="list" [today]="today()" />
          } @else {
            <div class="flex flex-col gap-5" data-testid="agenda-week-list">
              @for (d of weekList(); track d.day) {
                <section class="flex flex-col gap-3">
                  <h2 class="font-display text-h2 font-bold">{{ d.label }}</h2>
                  @for (s of d.items; track s.id) {
                    <app-session-row [session]="s" [now]="now()" />
                  }
                </section>
              } @empty {
                <app-empty-state
                  icon="calendar"
                  [notebook]="true"
                  [title]="'live.agenda.weekEmpty' | transloco"
                  [text]="(isTeacher() ? 'live.agenda.emptyTeacher' : 'live.agenda.emptyOther') | transloco"
                />
              }
            </div>
          }
        } @else if (!error()) {
          <app-skeleton [h]="384" [r]="18" />
        }
      } @else {
        <app-week-strip [days]="week()" [selected]="selected()" [marked]="marked()" (picked)="pick($event)" />
        <ng-container [ngTemplateOutlet]="dayList" />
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
      </div>
      }
    </section>

    <ng-template #dayList>
      <h2 class="font-display text-h2 font-bold">{{ 'live.agenda.dayList' | transloco: { date: dayLabel() } }}</h2>
      @if (visible() === null) {
        @if (!error()) {
          <app-skeleton [h]="112" [r]="18" />
          <app-skeleton [h]="112" [r]="18" />
        }
      } @else if (error()) {
        <!-- erreur affichée plus haut : pas d'état vide trompeur -->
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
    </ng-template>
  `,
})
export class AgendaPage {
  /** Paramètre de requête `?date=YYYY-MM-DD` (liaison des entrées du routeur). */
  readonly date = input<string>();

  private readonly api = inject(LiveApi);
  private readonly parentApi = inject(ParentApi);
  private readonly teacherApi = inject(TeacherApi);
  private readonly session = inject(SessionStore);
  protected readonly layout = inject(ShellLayout);
  private readonly language = inject(LanguageService);
  private readonly transloco = inject(TranslocoService);
  private readonly router = inject(Router);

  protected readonly now = signal(new Date());
  protected readonly today = computed(() => todayIso(this.now()));
  protected readonly selected = linkedSignal(() => {
    const d = this.date();
    return isValidIsoDate(d) ? d : todayIso();
  });
  protected readonly week = computed(() => weekOf(this.selected()));
  protected readonly monthDays = computed(() => monthGridOf(this.selected()));
  protected readonly monthKey = computed(() => this.selected().slice(0, 7));

  private readonly roles = computed(() => this.session.roles());
  protected readonly isTeacher = computed(() => this.roles().includes('TEACHER'));
  private readonly isStudent = computed(() => this.roles().includes('STUDENT'));
  protected readonly parentView = computed(() => this.roles().includes('PARENT') && !this.isTeacher() && !this.isStudent());
  protected readonly kid = computed(() => this.isStudent() && !this.isTeacher() && toneOf(this.session.me()?.studentSchoolLevel) === 'kid');
  /** Grille semaine : prof sur ordinateur uniquement (spec : pas de grille pour l'élève et le parent). */
  protected readonly gridMode = computed(() => this.layout.desktop() && this.isTeacher());
  protected readonly firstName = computed(() => (this.session.me()?.displayName ?? '').trim().split(/\s+/)[0]);

  /** Vue choisie (mémorisée sur l'appareil) ; sinon semaine pour le prof sur ordinateur, jour ailleurs. */
  private readonly viewChoice = signal<AgendaView | null>(readView());
  protected readonly view = computed<AgendaView>(() => {
    if (this.kid()) return 'day';
    return this.viewChoice() ?? (this.gridMode() ? 'week' : 'day');
  });
  protected readonly viewOptions = computed<SegmentedOption<AgendaView>[]>(() => {
    this.language.lang();
    return (['day', 'week', 'month'] as const).map((v) => ({
      value: v, label: this.transloco.translate('live.agenda.view.' + v), testId: 'agenda-view-' + v,
    }));
  });

  /** Plage chargée : la semaine, ou les 42 jours de la grille du mois (sous la limite de 62 jours). */
  private readonly range = computed<Range>(
    () => {
      if (this.view() === 'month') {
        const days = this.monthDays();
        return { from: days[0], to: days[days.length - 1] };
      }
      const days = this.week();
      return { from: days[0], to: days[6] };
    },
    { equal: (a, b) => a.from === b.from && a.to === b.to },
  );

  protected readonly children = signal<ChildSummary[]>([]);
  protected readonly childrenLoaded = signal(false);
  protected readonly childId = signal<string | null>(null);
  protected readonly childOptions = computed<SegmentedOption<string>[]>(() =>
    this.children().map((c) => ({
      value: c.studentId, label: c.displayName, id: 'agenda-tab-' + c.studentId, controls: 'agenda-panel', testId: 'agenda-child-' + c.studentId,
    })),
  );
  protected readonly showBody = computed(() => !(this.parentView() && this.childrenLoaded() && !this.childId()));
  private readonly reloadTick = signal(0);
  protected readonly childName = computed(() => this.children().find((c) => c.studentId === this.childId())?.displayName ?? '');

  /** Filtre par groupe (prof) : ids choisis, vide = tous ; mémorisé sur l'appareil. */
  private readonly teacherGroups = signal<GroupView[]>([]);
  protected readonly groupFilter = signal<ReadonlySet<string>>(new Set(readGroups()));
  protected readonly filterGroups = computed<FilterGroup[]>(() =>
    this.teacherGroups().map((g) => ({ id: g.id, name: g.name, color: groupColor(g.id, g.color) })),
  );
  protected readonly showFilter = computed(() => this.isTeacher() && !this.kid() && this.teacherGroups().length > 1);

  protected readonly sessions = signal<SessionCard[] | null>(null);
  private readonly monthSessions = signal<SessionCard[]>([]);
  protected readonly error = signal<string | null>(null);

  /** Séances affichées : filtrées côté client, dans les trois vues. */
  protected readonly visible = computed(() => {
    const list = this.sessions();
    const filter = this.groupFilter();
    if (!list || !this.showFilter() || filter.size === 0) return list;
    return list.filter((s) => filter.has(s.groupId));
  });
  protected readonly dayCards = computed(() => (this.visible() ?? []).filter((s) => isoDateOf(s.startsAt) === this.selected()));
  protected readonly marked = computed(
    () => new Set((this.visible() ?? []).filter((s) => s.status !== 'CANCELLED').map((s) => isoDateOf(s.startsAt))),
  );
  protected readonly weekList = computed(() =>
    this.week()
      .map((day) => ({
        day,
        label: longDay(day, this.language.lang()),
        items: (this.visible() ?? []).filter((s) => isoDateOf(s.startsAt) === day),
      }))
      .filter((d) => d.items.length > 0),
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
  protected readonly monthLabel = computed(() =>
    formatDate(firstOfMonth(this.selected()), this.language.lang(), { month: 'long', year: 'numeric' }),
  );

  protected readonly time = timeOf;

  constructor() {
    const timer = setInterval(() => this.now.set(new Date()), 30_000);
    inject(DestroyRef).onDestroy(() => clearInterval(timer));

    effect((onCleanup) => {
      if (!this.parentView()) return;
      this.reloadTick();
      this.childrenLoaded.set(false);
      const sub = this.parentApi.children().subscribe({
        next: (list) => {
          this.error.set(null);
          this.children.set(list);
          const current = untracked(() => this.childId());
          this.childId.set(list.find((c) => c.studentId === current)?.studentId ?? list[0]?.studentId ?? null);
          this.childrenLoaded.set(true);
        },
        error: (e) => {
          this.childrenLoaded.set(true);
          this.error.set(errorCode(e));
        },
      });
      onCleanup(() => sub.unsubscribe());
    });

    // groupes du prof (pastilles du filtre) ; les ids mémorisés d'un groupe disparu sont oubliés
    effect((onCleanup) => {
      if (!this.isTeacher()) return;
      const sub = this.teacherApi.listGroups().subscribe({
        next: (list) => {
          this.teacherGroups.set(list);
          const ids = new Set(list.map((g) => g.id));
          const current = untracked(() => this.groupFilter());
          const kept = [...current].filter((id) => ids.has(id));
          if (kept.length !== current.size) this.setGroupFilter(new Set(kept));
        },
        error: () => this.teacherGroups.set([]),
      });
      onCleanup(() => sub.unsubscribe());
    });

    // un seul appel agenda par plage affichée (semaine ou 42 jours du mois)
    effect((onCleanup) => {
      const { from, to } = this.range();
      const child = this.childId();
      this.reloadTick();
      if (this.parentView() && (!this.childrenLoaded() || !child)) return;
      this.sessions.set(null);
      const sub = this.api.agenda(from, to, child).subscribe({
        next: (list) => {
          this.error.set(null);
          this.sessions.set(list);
        },
        error: (e) => {
          this.error.set(errorCode(e));
        },
      });
      onCleanup(() => sub.unsubscribe());
    });

    effect((onCleanup) => {
      const child = this.childId();
      this.monthSessions.set([]);
      if (!this.parentView() || !child) return;
      const first = this.today().slice(0, 8) + '01';
      const last = addDays(addDays(first, 32).slice(0, 8) + '01', -1);
      const sub = this.api.agenda(first, last, child).subscribe({ next: (list) => this.monthSessions.set(list), error: () => this.monthSessions.set([]) });
      onCleanup(() => sub.unsubscribe());
    });
  }

  protected reload(): void {
    this.error.set(null);
    this.reloadTick.update((n) => n + 1);
  }

  protected setView(view: AgendaView): void {
    this.viewChoice.set(view);
    saveView(view);
  }

  protected setGroupFilter(ids: ReadonlySet<string>): void {
    this.groupFilter.set(new Set(ids));
    saveGroups(ids);
  }

  /** Numéro du jour ou « +N » dans la vue mois : bascule en vue jour sur ce jour. */
  protected openDay(day: string): void {
    this.setView('day');
    this.pick(day);
  }

  protected pick(day: string): void {
    this.selected.set(day);
    void this.router.navigate([], { queryParams: { date: day }, queryParamsHandling: 'merge', replaceUrl: true });
  }

  /** Mois précédent / suivant en vue mois, semaine précédente / suivante sinon. */
  protected shift(direction: 1 | -1): void {
    this.pick(this.view() === 'month' ? addMonths(this.selected(), direction) : addDays(this.selected(), 7 * direction));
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

Les testids existants sont conservés : `agenda-plan`, `agenda-error`, `agenda-retry`, `agenda-prev`, `agenda-next`, `agenda-kid`, `agenda-kid-join`, `agenda-presence`, `agenda-child-<id>`, `week-strip`, `week-grid`, `agenda-row`. Le sélecteur de vues n'est pas montré à l'élève de primaire (`kid`).

- [ ] **Step 10: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi, sans avertissement d'import inutilisé (`DEFAULT_COLOR` reste exporté par `session-labels.ts`, non importé).

- [ ] **Step 11: Vérification manuelle (§9.8, §9.10)**

1. **Prof sur ordinateur, 3 groupes :**
   - « Semaine » est sélectionné par défaut ;
   - « Mois » affiche 6 lignes du lundi au dimanche ;
   - les jours hors du mois sont atténués et le jour courant est mis en évidence ;
   - les pastilles ont la couleur des groupes (palette si le groupe n'a pas de couleur) ;
   - une séance annulée est barrée ;
   - un jour avec 5 séances montre 3 pastilles et « +2 ». « +2 » et le numéro du jour basculent en vue jour.
2. Mois précédent / suivant : une seule requête `agenda?from=…&to=…` de 42 jours par mois (onglet Réseau).
3. **Filtre :**
   - choisir 2 groupes, puis vérifier les trois vues filtrées ;
   - recharger la page : filtre et vue conservés ;
   - « Tous » réinitialise ;
   - un prof avec un seul groupe ne voit pas la barre.
4. **Élève sur mobile :**
   - Jour / Semaine / Mois disponibles ;
   - « Mois » : calendrier compact à points ; toucher un jour affiche ses séances en dessous ;
   - « Semaine » : liste groupée par jour.
5. **Arabe :** colonnes du mois en miroir (lundi à droite), noms des jours traduits, chiffres occidentaux.
6. **Navigation privée** (stockage bloqué) : la page s'affiche sans erreur.

- [ ] **Point de contrôle**

Créés : `src/app/features/live/{group-color,agenda-prefs,group-filter.component,month-grid.component,month-compact.component}.ts`.

Modifiés :
- `public/i18n/fr.json`, `public/i18n/ar.json` ;
- `src/app/features/live/{live-time,session-row.component,agenda.page}.ts`.

---

## Task 8: Frontend — créneaux cliquables de la grille semaine et pré-remplissage du formulaire

**Files:**
- Modify (réécriture complète): `elearn-frontend/src/app/features/live/week-grid.component.ts`
- Modify: `elearn-frontend/src/app/features/live/agenda.page.ts` (liaison `canPlan` et `now`)
- Modify: `elearn-frontend/src/app/features/live/plan.page.ts`

**Interfaces:**
- Consumes :
  - `sessionColor`, `tintOf` (tâche 7) ;
  - `instantFromTunis`, `isValidIsoDate`, `longDay`, `weekdayOf` (`live-time.ts`) ;
  - clés `live.agenda.slot`, `live.agenda.slotHint` (tâche 7).
- Produces :
  - `<app-week-grid [days] [sessions] [today] [canPlan] [now]>` (testids `week-grid`, `grid-block`, `grid-slot`, `grid-continues`) ;
  - `PlanPage` lit `?date=YYYY-MM-DD&time=HH:mm` (entrées `dateParam` et `timeParam`, alias `date` et `time`).

- [ ] **Step 1: Grille semaine avec créneaux de 30 min**

Remplacer tout le contenu de `src/app/features/live/week-grid.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, input } from '@angular/core';
import { Router, RouterLink } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { sessionColor, tintOf } from './group-color';
import { dayNumber, instantFromTunis, isoDateOf, longDay, timeOf, weekdayOf } from './live-time';

const HOUR_PX = 64;
const SLOT_MIN = 30;

interface Slot {
  time: string;
  top: number;
}

function hourOf(instant: string): number {
  const [h, m] = timeOf(instant).split(':').map(Number);
  return h + m / 60;
}

function endHourOf(s: SessionCard): number {
  const start = hourOf(s.startsAt);
  return start + Math.min(s.durationMin / 60, 24 - start);
}

function pad(n: number): string {
  return String(n).padStart(2, '0');
}

/**
 * Vue semaine du prof (≥ 1024 px) : lundi → samedi (+ dimanche s'il a des séances), 64 px par heure.
 * canPlan : chaque créneau de 30 min libre (aucune séance non annulée ne le chevauche) et non passé (heure de Tunis)
 * est un bouton qui ouvre la planification pré-remplie.
 */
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
            @if (canPlan()) {
              @for (slot of slotsByDay().get(day) ?? []; track slot.time) {
                <button
                  type="button"
                  data-testid="grid-slot"
                  class="absolute inset-x-0.5 flex items-center justify-center rounded-lg text-caption font-semibold text-primary opacity-0 transition hover:bg-primary-tint hover:opacity-100 focus-visible:bg-primary-tint focus-visible:opacity-100"
                  [attr.data-slot]="day + 'T' + slot.time"
                  [style.top.px]="slot.top + 1"
                  [style.height.px]="slotPx - 2"
                  [attr.aria-label]="'live.agenda.slot' | transloco: { day: dayLabel(day), time: slot.time }"
                  (click)="plan(day, slot.time)"
                >
                  {{ 'live.agenda.slotHint' | transloco }}
                </button>
              }
            }
            @for (s of byDay().get(day) ?? []; track s.id) {
              <a
                data-testid="grid-block"
                class="absolute overflow-hidden rounded-xl p-2 text-start text-caption font-semibold"
                [routerLink]="['/sessions', s.id]"
                [style.top.px]="top(s)"
                [style.height.px]="blockHeight(s)"
                [style.inline-size]="'calc(' + 100 / lane(s).cols + '% - 4px)'"
                [style.inset-inline-start]="'calc(' + (100 * lane(s).col) / lane(s).cols + '% + 2px)'"
                [style.background]="plain(s) ? tint(s) : null"
                [style.border-inline-start]="plain(s) ? '4px solid ' + color(s) : null"
                [class]="s.status === 'LIVE' ? 'bg-danger text-white' : s.status === 'CANCELLED' ? 'bg-canvas text-ink-3 line-through' : 'text-ink'"
              >
                <span dir="auto" class="block truncate">{{ s.title }}</span>
                <bdi dir="ltr" class="block">{{ time(s.startsAt) }}–{{ time(s.endsAt) }}</bdi>
                @if (continues(s)) {
                  <span class="block" aria-hidden="true" data-testid="grid-continues">▾</span>
                }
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
  /** Prof : créneaux libres et non passés cliquables. */
  readonly canPlan = input(false);
  /** Instant courant (rafraîchi par la page) : un créneau dont le début est passé n'est pas cliquable. */
  readonly now = input<Date>(new Date());

  private readonly router = inject(Router);
  private readonly language = inject(LanguageService);
  protected readonly hourPx = HOUR_PX;
  protected readonly slotPx = (HOUR_PX * SLOT_MIN) / 60;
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
  /** Pistes côte à côte : par groupe de séances qui se chevauchent, première piste libre. */
  protected readonly lanes = computed(() => {
    const result = new Map<string, { col: number; cols: number }>();
    for (const list of this.byDay().values()) {
      const sorted = [...list].sort((a, b) => a.startsAt.localeCompare(b.startsAt));
      let cluster: { id: string; col: number }[] = [];
      let laneEnds: number[] = [];
      let clusterEnd = -1;
      const flush = () => {
        for (const c of cluster) result.set(c.id, { col: c.col, cols: Math.max(1, laneEnds.length) });
        cluster = [];
        laneEnds = [];
      };
      for (const s of sorted) {
        const start = hourOf(s.startsAt);
        const end = endHourOf(s);
        if (cluster.length && start >= clusterEnd) flush();
        let col = laneEnds.findIndex((e) => e <= start);
        if (col < 0) col = laneEnds.length;
        laneEnds[col] = end;
        clusterEnd = cluster.length ? Math.max(clusterEnd, end) : end;
        cluster.push({ id: s.id, col });
      }
      flush();
    }
    return result;
  });
  protected readonly columns = computed(() => this.days().filter((d, i) => i < 6 || this.byDay().has(d)));
  protected readonly startHour = computed(() => Math.floor(Math.min(15, ...this.sessions().map((s) => hourOf(s.startsAt)))));
  protected readonly endHour = computed(() =>
    Math.ceil(Math.max(21, ...this.sessions().map((s) => (isoDateOf(s.endsAt) === isoDateOf(s.startsAt) ? hourOf(s.endsAt) : 24)))),
  );
  protected readonly hours = computed(() => Array.from({ length: this.endHour() - this.startHour() }, (_, i) => this.startHour() + i));
  protected readonly height = computed(() => (this.endHour() - this.startHour()) * HOUR_PX);

  /** Créneaux de 30 min libres et à venir, par jour affiché. */
  protected readonly slotsByDay = computed(() => {
    const result = new Map<string, Slot[]>();
    if (!this.canPlan()) return result;
    const now = this.now().getTime();
    for (const day of this.columns()) {
      const busy = (this.byDay().get(day) ?? []).filter((s) => s.status !== 'CANCELLED').map((s) => [hourOf(s.startsAt), endHourOf(s)]);
      const slots: Slot[] = [];
      for (let minutes = this.startHour() * 60; minutes + SLOT_MIN <= this.endHour() * 60; minutes += SLOT_MIN) {
        const start = minutes / 60;
        const end = (minutes + SLOT_MIN) / 60;
        if (busy.some(([from, to]) => from < end && to > start)) continue;
        const time = `${pad(Math.floor(minutes / 60))}:${pad(minutes % 60)}`;
        if (new Date(instantFromTunis(day, time)).getTime() <= now) continue; // passé, heure de Tunis
        slots.push({ time, top: (start - this.startHour()) * HOUR_PX });
      }
      result.set(day, slots);
    }
    return result;
  });

  protected top(s: SessionCard): number {
    return (hourOf(s.startsAt) - this.startHour()) * HOUR_PX + 2;
  }

  protected blockHeight(s: SessionCard): number {
    const hours = Math.min(s.durationMin / 60, 24 - hourOf(s.startsAt));
    return Math.max(28, hours * HOUR_PX - 4);
  }

  protected lane(s: SessionCard): { col: number; cols: number } {
    return this.lanes().get(s.id) ?? { col: 0, cols: 1 };
  }

  protected continues(s: SessionCard): boolean {
    return isoDateOf(s.endsAt) !== isoDateOf(s.startsAt);
  }

  /** Séance planifiée ou terminée : teinte du groupe (en direct et annulée gardent leur style). */
  protected plain(s: SessionCard): boolean {
    return s.status === 'SCHEDULED' || s.status === 'ENDED';
  }

  protected color(s: SessionCard): string {
    return sessionColor(s);
  }

  protected tint(s: SessionCard): string {
    return tintOf(sessionColor(s));
  }

  protected label(h: number): string {
    return `${String(h).padStart(2, '0')}:00`;
  }

  protected dayLabel(day: string): string {
    return longDay(day, this.language.lang());
  }

  protected plan(day: string, time: string): void {
    void this.router.navigate(['/agenda/new'], { queryParams: { date: day, time } });
  }
}
```

- [ ] **Step 2: Liaison dans la page agenda**

Dans `src/app/features/live/agenda.page.ts`, remplacer :

```html
            <app-week-grid [days]="week()" [sessions]="list" [today]="today()" />
```

par :

```html
            <app-week-grid [days]="week()" [sessions]="list" [today]="today()" [canPlan]="isTeacher()" [now]="now()" />
```

- [ ] **Step 3: Pré-remplissage du formulaire de planification**

Dans `src/app/features/live/plan.page.ts` :

1. Remplacer la ligne d'import Angular par :

```ts
import { ChangeDetectionStrategy, Component, computed, effect, inject, input, signal, untracked } from '@angular/core';
```

2. Remplacer l'import de `live-time` par :

```ts
import {
  instantFromTunis, isoDateOf, isValidIsoDate, longDay, schoolYearEnd, timeOf, todayIso, Weekday, WEEKDAYS, weekdayOf,
} from './live-time';
```

3. Après `const ISO = /^\d{4}-\d{2}-\d{2}$/;`, ajouter :

```ts
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;
```

4. Après `readonly sessionId = input<string>();`, ajouter :

```ts
  /** Pré-remplissage depuis l'agenda : `/agenda/new?date=YYYY-MM-DD&time=HH:mm` ; une valeur invalide est ignorée. */
  readonly dateParam = input<string | undefined>(undefined, { alias: 'date' });
  readonly timeParam = input<string | undefined>(undefined, { alias: 'time' });
```

5. Au début du constructeur (avant le premier `effect`), ajouter :

```ts
    // clic sur un créneau ou un jour de l'agenda : séance ponctuelle à cette date (et heure)
    effect(() => {
      const date = this.dateParam();
      const time = this.timeParam();
      if (this.sessionId()) return;
      untracked(() => {
        if (isValidIsoDate(date) && date >= todayIso()) {
          this.repeat.set('once');
          this.date.set(date);
          this.weekdays.set([weekdayOf(date)]);
        }
        if (time && TIME.test(time)) this.startTime.set(time);
      });
    });
```

Le contrôle existant `errors()` signale toujours une date et heure passées (`live.plan.errPast`), par exemple un créneau devenu passé pendant la saisie.

- [ ] **Step 4: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi.

- [ ] **Step 5: Vérification manuelle (§9.9, Review Focus 4)**

1. **Prof sur ordinateur, vue Semaine :**
   - survoler un créneau libre affiche « + Planifier » ; Tab y amène le focus et l'affiche aussi ;
   - un lecteur d'écran (VoiceOver) lit « Planifier le mardi 13 octobre à 17:30 » ;
   - clic : `/agenda/new?date=2026-10-13&time=17:30`, formulaire en « Une fois », date 13/10 et heure 17:30 pré-remplies.
2. Un créneau chevauché par une séance planifiée n'a pas de bouton ; celui d'une séance annulée en a un.
3. Les créneaux d'aujourd'hui antérieurs à l'heure actuelle de Tunis n'ont pas de bouton. Contrôle : régler le fuseau du système sur UTC−5, recharger, et les créneaux passés sont ceux de l'heure de Tunis, pas de l'heure locale.
4. **Vue Mois :** clic dans la zone vide d'un jour à venir : `/agenda/new?date=…`, sans heure. Un jour passé n'a pas de bouton.
5. `/agenda/new?date=2026-02-30&time=25:00` : le formulaire garde ses valeurs par défaut.
6. Séance à 23:30 heure de Tunis : elle apparaît sur la bonne journée dans la grille et dans le mois.

- [ ] **Point de contrôle**

Modifiés : `src/app/features/live/{week-grid.component,agenda.page,plan.page}.ts`.

---

# Livraison A2 : flux ICS

## Task 9: Backend — flux calendrier ICS (jeton, endpoints, génération)

**Files:**
- Modify: `elearn-backend/src/main/resources/application.yml`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/CalendarProperties.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/CalendarFeedEntity.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/CalendarFeedRepository.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/IcsWriter.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/CalendarFeedService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/LiveSessionEntity.java` (+ `getVersion()`)
- Modify: `elearn-backend/src/main/java/tn/elearn/live/internal/AgendaService.java` (+ `sessionsForFeed`)
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/CalendarFeedView.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/web/CalendarController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/SecurityConfig.java`
- Regenerate: `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`

**Interfaces:**
- Consumes :
  - table `calendar_feed` (V15, tâche 1) ;
  - `GroupDirectory.findAll(Collection<UUID>)`, `GroupDirectory.activeGroupIdsOf(String)`, `ParentLinks.activeChildrenOf(String)`, `UserDirectory.localeOf(String)` ;
  - `ElearnProperties.frontendUrl()`.
- Produces :
  - `AgendaService.sessionsForFeed(String userId, Instant from, Instant to) : List<LiveSessionEntity>`
  - `CalendarFeedService` : `boolean isActive(String userId)`, `String create(String userId)` (URL complète), `void delete(String userId)`, `String ics(String token)`
  - HTTP :
    - `GET /api/calendar/feed` → `CalendarFeedView { active, url: null }` (`getCalendarFeed`)
    - `POST /api/calendar/feed` → `CalendarFeedView { active: true, url }` (`createCalendarFeed`)
    - `DELETE /api/calendar/feed` → 204 (`deleteCalendarFeed`)
    - `GET /api/calendar/{token}.ics` (public) → `text/calendar; charset=UTF-8` (`getCalendarIcs`)
  - Frontend : type `CalendarFeedView`.

- [ ] **Step 1: Configuration**

Dans `src/main/resources/application.yml`, sous `elearn:` et juste avant `  livekit:`, ajouter :

```yaml
  calendar:
    # URL publique de l'API (lien d'abonnement ICS donné aux calendriers externes)
    public-api-url: ${PUBLIC_API_URL:http://localhost:8080}
```

Créer `src/main/java/tn/elearn/live/internal/CalendarProperties.java` :

```java
package tn.elearn.live.internal;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties("elearn.calendar")
public record CalendarProperties(String publicApiUrl) {}
```

`@ConfigurationPropertiesScan` (sur `ElearnBackendApplication`) l'enregistre.

- [ ] **Step 2: Entité et dépôt `calendar_feed`**

`src/main/java/tn/elearn/live/internal/CalendarFeedEntity.java` :

```java
package tn.elearn.live.internal;

import jakarta.persistence.*;
import java.time.Instant;

/** Lien d'abonnement ICS d'un utilisateur : seule l'empreinte SHA-256 du jeton est stockée. */
@Entity
@Table(name = "calendar_feed")
public class CalendarFeedEntity {

    @Id
    @Column(name = "user_id")
    private String userId;

    @Column(name = "token_hash", nullable = false)
    private String tokenHash;

    @Column(name = "created_at", nullable = false)
    private Instant createdAt;

    protected CalendarFeedEntity() {}

    public String getUserId() { return userId; }
    public String getTokenHash() { return tokenHash; }
    public Instant getCreatedAt() { return createdAt; }
}
```

`src/main/java/tn/elearn/live/internal/CalendarFeedRepository.java` :

```java
package tn.elearn.live.internal;

import java.time.Instant;
import java.util.Optional;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

public interface CalendarFeedRepository extends JpaRepository<CalendarFeedEntity, String> {

    Optional<CalendarFeedEntity> findByTokenHash(String tokenHash);

    /** Crée ou remplace le jeton (l'ancien devient invalide), en une instruction : deux clics simultanés ne se heurtent pas. */
    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Query(value = """
            insert into calendar_feed (user_id, token_hash, created_at) values (:userId, :tokenHash, :createdAt)
            on conflict (user_id) do update set token_hash = excluded.token_hash, created_at = excluded.created_at""", nativeQuery = true)
    int upsert(String userId, String tokenHash, Instant createdAt);
}
```

- [ ] **Step 3: Version de séance et séances du flux**

Dans `src/main/java/tn/elearn/live/internal/LiveSessionEntity.java`, ajouter après `public Instant getAttendanceValidatedAt() { ... }` :

```java
    /** Incrémentée à chaque modification (@Version) : SEQUENCE du flux ICS. */
    public long getVersion() { return version; }
```

Dans `src/main/java/tn/elearn/live/internal/AgendaService.java`, ajouter après la méthode `agenda(...)` :

```java
    /**
     * Séances du flux ICS d'un utilisateur, sur [from, to[ : celles qu'il enseigne, celles de ses groupes actifs (élève)
     * et celles des groupes actifs de ses enfants liés (parent), dédoublonnées, par date. Pas de limite de 62 jours.
     */
    public List<LiveSessionEntity> sessionsForFeed(String userId, Instant from, Instant to) {
        Map<UUID, LiveSessionEntity> found = new LinkedHashMap<>();
        sessions.findByTeacherIdAndStartsAtGreaterThanEqualAndStartsAtLessThanOrderByStartsAt(userId, from, to)
                .forEach(s -> found.putIfAbsent(s.getId(), s));
        ofGroups(groups.activeGroupIdsOf(userId), from, to).forEach(s -> found.putIfAbsent(s.getId(), s));
        for (String child : parentLinks.activeChildrenOf(userId)) {
            ofGroups(groups.activeGroupIdsOf(child), from, to).forEach(s -> found.putIfAbsent(s.getId(), s));
        }
        return found.values().stream().sorted(Comparator.comparing(LiveSessionEntity::getStartsAt)).toList();
    }
```

`java.util.*` et `java.time.Instant` sont déjà importés.

- [ ] **Step 4: Générateur ICS**

`src/main/java/tn/elearn/live/internal/IcsWriter.java` :

```java
package tn.elearn.live.internal;

import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import tn.elearn.groups.GroupSummary;
import tn.elearn.live.SessionMode;
import tn.elearn.live.SessionStatus;

/**
 * Calendrier iCalendar (RFC 5545) des séances : heures en TZID=Africa/Tunis (bloc VTIMEZONE, UTC+1 sans heure d'été),
 * lignes CRLF repliées à 75 octets. Jamais de nom d'élève, de lien de salle ni de description libre.
 */
final class IcsWriter {

    private static final ZoneId TUNIS = ZoneId.of("Africa/Tunis");
    private static final DateTimeFormatter LOCAL = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss");
    private static final DateTimeFormatter UTC = DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'").withZone(ZoneOffset.UTC);

    private IcsWriter() {}

    static String calendar(List<LiveSessionEntity> sessions, Map<UUID, GroupSummary> groups, boolean ar, String frontendUrl, Instant now) {
        StringBuilder out = new StringBuilder();
        line(out, "BEGIN:VCALENDAR");
        line(out, "VERSION:2.0");
        line(out, "PRODID:-//eLearn//Seances//FR");
        line(out, "CALSCALE:GREGORIAN");
        line(out, "METHOD:PUBLISH");
        line(out, "X-WR-CALNAME:" + text(ar ? "eLearn — حصصي" : "eLearn — Mes séances"));
        line(out, "X-WR-TIMEZONE:Africa/Tunis");
        line(out, "REFRESH-INTERVAL;VALUE=DURATION:PT1H");
        line(out, "X-PUBLISHED-TTL:PT1H");
        line(out, "BEGIN:VTIMEZONE");
        line(out, "TZID:Africa/Tunis");
        line(out, "BEGIN:STANDARD");
        line(out, "DTSTART:19700101T000000");
        line(out, "TZOFFSETFROM:+0100");
        line(out, "TZOFFSETTO:+0100");
        line(out, "TZNAME:CET");
        line(out, "END:STANDARD");
        line(out, "END:VTIMEZONE");
        String stamp = UTC.format(now);
        String base = frontendUrl.endsWith("/") ? frontendUrl.substring(0, frontendUrl.length() - 1) : frontendUrl;
        for (LiveSessionEntity s : sessions) {
            GroupSummary group = groups.get(s.getGroupId());
            String summary = group == null ? s.getTitle() : s.getTitle() + " — " + group.name();
            String location = s.getMode() == SessionMode.IN_PERSON && s.getLocation() != null ? s.getLocation() : (ar ? "عن بعد" : "En ligne");
            line(out, "BEGIN:VEVENT");
            line(out, "UID:" + s.getId() + "@elearn");
            line(out, "DTSTAMP:" + stamp);
            line(out, "DTSTART;TZID=Africa/Tunis:" + LOCAL.format(s.getStartsAt().atZone(TUNIS)));
            line(out, "DTEND;TZID=Africa/Tunis:" + LOCAL.format(s.endsAt().atZone(TUNIS)));
            line(out, "SUMMARY:" + text(summary));
            line(out, "LOCATION:" + text(location));
            line(out, "URL:" + base + "/sessions/" + s.getId());
            line(out, "STATUS:" + (s.getStatus() == SessionStatus.CANCELLED ? "CANCELLED" : "CONFIRMED"));
            line(out, "SEQUENCE:" + s.getVersion());
            line(out, "END:VEVENT");
        }
        line(out, "END:VCALENDAR");
        return out.toString();
    }

    /** Échappement d'une valeur TEXT (RFC 5545 §3.3.11). */
    static String text(String value) {
        return value.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
                .replace("\r\n", "\\n").replace("\n", "\\n").replace("\r", "\\n");
    }

    /** Ajoute une ligne terminée par CRLF, repliée à 75 octets UTF-8 sans couper un caractère. */
    private static void line(StringBuilder out, String content) {
        int bytes = 0;
        for (int i = 0; i < content.length(); ) {
            int cp = content.codePointAt(i);
            int length = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
            if (bytes + length > 75) {
                out.append("\r\n ");
                bytes = 1;
            }
            out.appendCodePoint(cp);
            bytes += length;
            i += Character.charCount(cp);
        }
        out.append("\r\n");
    }
}
```

- [ ] **Step 5: Service du flux**

`src/main/java/tn/elearn/live/internal/CalendarFeedService.java` :

```java
package tn.elearn.live.internal;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.Base64;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Pattern;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.GroupDirectory;
import tn.elearn.groups.GroupSummary;
import tn.elearn.identity.UserDirectory;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ElearnProperties;
import tn.elearn.shared.ErrorCode;

/**
 * Lien d'abonnement ICS personnel. Jeton : 32 octets aléatoires en base64url (43 caractères), renvoyé une seule fois ;
 * seule son empreinte SHA-256 est stockée. Flux : séances d'aujourd'hui − 30 j à aujourd'hui + 180 j (heure de Tunis).
 */
@Service
@Transactional
public class CalendarFeedService {

    static final Pattern TOKEN = Pattern.compile("^[A-Za-z0-9_-]{43}$");
    static final int PAST_DAYS = 30;
    static final int FUTURE_DAYS = 180;
    private static final SecureRandom RANDOM = new SecureRandom();

    private final CalendarFeedRepository feeds;
    private final AgendaService agenda;
    private final GroupDirectory groups;
    private final UserDirectory directory;
    private final CalendarProperties calendar;
    private final ElearnProperties app;
    private final Clock clock;

    CalendarFeedService(CalendarFeedRepository feeds, AgendaService agenda, GroupDirectory groups, UserDirectory directory,
                        CalendarProperties calendar, ElearnProperties app, Clock clock) {
        this.feeds = feeds;
        this.agenda = agenda;
        this.groups = groups;
        this.directory = directory;
        this.calendar = calendar;
        this.app = app;
        this.clock = clock;
    }

    @Transactional(readOnly = true)
    public boolean isActive(String userId) {
        return feeds.existsById(userId);
    }

    /** Crée ou régénère le lien ; renvoie l'URL complète (le seul moment où le jeton clair existe). */
    public String create(String userId) {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        feeds.upsert(userId, hash(token), clock.instant());
        String base = calendar.publicApiUrl().endsWith("/")
                ? calendar.publicApiUrl().substring(0, calendar.publicApiUrl().length() - 1)
                : calendar.publicApiUrl();
        return base + "/api/calendar/" + token + ".ics";
    }

    public void delete(String userId) {
        feeds.deleteById(userId);
    }

    /** Jeton mal formé ou inconnu : 404 (un jeton mal formé ne touche pas la base). */
    @Transactional(readOnly = true)
    public String ics(String token) {
        if (token == null || !TOKEN.matcher(token).matches()) throw notFound();
        String hash = hash(token);
        CalendarFeedEntity feed = feeds.findByTokenHash(hash)
                .filter(f -> MessageDigest.isEqual(f.getTokenHash().getBytes(StandardCharsets.US_ASCII), hash.getBytes(StandardCharsets.US_ASCII)))
                .orElseThrow(CalendarFeedService::notFound);
        ZoneId zone = clock.getZone();
        LocalDate today = LocalDate.now(clock);
        Instant from = today.minusDays(PAST_DAYS).atStartOfDay(zone).toInstant();
        Instant to = today.plusDays(FUTURE_DAYS + 1L).atStartOfDay(zone).toInstant();
        List<LiveSessionEntity> list = agenda.sessionsForFeed(feed.getUserId(), from, to);
        Map<UUID, GroupSummary> groupsById = groups.findAll(list.stream().map(LiveSessionEntity::getGroupId).distinct().toList());
        boolean ar = "ar".equals(directory.localeOf(feed.getUserId()));
        return IcsWriter.calendar(list, groupsById, ar, app.frontendUrl(), clock.instant());
    }

    static String hash(String token) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8)));
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    private static BusinessException notFound() {
        return new BusinessException(ErrorCode.NOT_FOUND, "Calendar feed not found");
    }
}
```

- [ ] **Step 6: Contrôleur et vue**

`src/main/java/tn/elearn/live/web/CalendarFeedView.java` :

```java
package tn.elearn.live.web;

import io.swagger.v3.oas.annotations.media.Schema;

/** active : un lien existe ; url : seulement juste après création ou régénération (le jeton clair n'est pas stocké). */
public record CalendarFeedView(boolean active, @Schema(nullable = true) String url) {}
```

`src/main/java/tn/elearn/live/web/CalendarController.java` :

```java
package tn.elearn.live.web;

import java.nio.charset.StandardCharsets;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.live.internal.CalendarFeedService;

@RestController
@RequestMapping("/api/calendar")
class CalendarController {

    private static final MediaType TEXT_CALENDAR = new MediaType("text", "calendar", StandardCharsets.UTF_8);

    private final CurrentUserProvider currentUser;
    private final CalendarFeedService feeds;

    CalendarController(CurrentUserProvider currentUser, CalendarFeedService feeds) {
        this.currentUser = currentUser;
        this.feeds = feeds;
    }

    @GetMapping("/feed")
    CalendarFeedView getCalendarFeed() {
        return new CalendarFeedView(feeds.isActive(currentUser.get().id()), null);
    }

    /** Crée ou régénère le lien : l'ancien devient invalide. */
    @PostMapping("/feed")
    CalendarFeedView createCalendarFeed() {
        return new CalendarFeedView(true, feeds.create(currentUser.get().id()));
    }

    @DeleteMapping("/feed")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void deleteCalendarFeed() {
        feeds.delete(currentUser.get().id());
    }

    /** Public (le jeton fait office d'accès) ; jeton inconnu → 404. */
    @GetMapping("/{token}.ics")
    ResponseEntity<String> getCalendarIcs(@PathVariable String token) {
        return ResponseEntity.ok()
                .contentType(TEXT_CALENDAR)
                .header(HttpHeaders.CACHE_CONTROL, "private, max-age=300")
                .body(feeds.ics(token));
    }
}
```

- [ ] **Step 7: Route publique (et seulement elle)**

Dans `src/main/java/tn/elearn/shared/SecurityConfig.java` :

- ajouter l'import `import org.springframework.http.HttpMethod;` ;
- remplacer :

```java
                        .requestMatchers("/actuator/health", "/v3/api-docs/**", "/swagger-ui/**", "/swagger-ui.html", "/api/public/**", "/api/live/webhooks/**").permitAll()
```

par :

```java
                        .requestMatchers("/actuator/health", "/v3/api-docs/**", "/swagger-ui/**", "/swagger-ui.html", "/api/public/**", "/api/live/webhooks/**").permitAll()
                        // flux ICS : le jeton du chemin fait office d'accès (calendriers externes, sans jeton porteur)
                        .requestMatchers(HttpMethod.GET, "/api/calendar/*.ics").permitAll()
```

- [ ] **Step 8: Compiler, régénérer le contrat, types frontend**

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile`
Expected: aucune erreur.

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest`
Expected: `grep -c '"/api/calendar' openapi/openapi.json` ≥ 2 ; schéma `CalendarFeedView` avec `url` `nullable: true`.

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types`

Ajouter à la fin de `src/app/core/api/api.types.ts` :

```ts
export type CalendarFeedView = Schemas['CalendarFeedView'];
```

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi.

- [ ] **Step 9: Vérification manuelle (Review Focus 4 et 5 ; backend lancé, jeton d'un parent dans `$T`)**

```bash
U=$(curl -s -X POST -H "Authorization: Bearer $T" http://localhost:8080/api/calendar/feed | sed -E 's/.*"url":"([^"]+)".*/\1/')
curl -s -H "Authorization: Bearer $T" http://localhost:8080/api/calendar/feed      # {"active":true,"url":null}
curl -s -D - "$U" | head -20      # 200, Content-Type: text/calendar;charset=UTF-8, BEGIN:VCALENDAR, VTIMEZONE Africa/Tunis
curl -s "$U" | grep -E 'DTSTART|STATUS|SUMMARY|LOCATION'
```

Attendu :
- une séance à 23:30, heure de Tunis, donne `DTSTART;TZID=Africa/Tunis:2026…T233000` ;
- une séance annulée donne `STATUS:CANCELLED` ;
- `SUMMARY` vaut « titre — groupe », sans prénom d'enfant ;
- aucune URL `/lobby` ni `/live` (`curl -s "$U" | grep -c lobby` → 0).

```bash
curl -s -X POST -H "Authorization: Bearer $T" http://localhost:8080/api/calendar/feed > /dev/null   # régénère
curl -s -o /dev/null -w '%{http_code}\n' "$U"                                                     # 404 : l'ancien lien est invalide
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/api/calendar/abc.ics              # 404 (mal formé)
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/api/calendar/feed                 # 401 (route non publique)
```

- [ ] **Point de contrôle**

Créés :
- `live/internal/{CalendarProperties,CalendarFeedEntity,CalendarFeedRepository,IcsWriter,CalendarFeedService}.java` ;
- `live/web/{CalendarFeedView,CalendarController}.java`.

Modifiés :
- `application.yml` ;
- `live/internal/{LiveSessionEntity,AgendaService}.java`, `shared/SecurityConfig.java` ;
- `openapi/openapi.json` (régénéré) ;
- frontend `api/openapi.json`, `schema.d.ts` (régénérés), `api.types.ts`.

---

## Task 10: Frontend — section « Agenda » du profil (synchronisation calendrier)

**Files:**
- Modify: `elearn-frontend/public/i18n/fr.json`, `elearn-frontend/public/i18n/ar.json` (`profile.calendar.*`)
- Create: `elearn-frontend/src/app/features/profile/calendar.api.ts`
- Create: `elearn-frontend/src/app/features/profile/calendar-feed.component.ts`
- Modify: `elearn-frontend/src/app/features/profile/profile.page.ts`

**Interfaces:**
- Consumes : `CalendarFeedView` (tâche 9), `SheetService.confirm(...)`, `ToastService`, `errorCode`.
- Produces : `CalendarApi` (`get()`, `create()`, `remove()`) et `<app-calendar-feed>`, avec les testids `profile-calendar`, `ics-create`, `ics-url`, `ics-copy`, `ics-google`, `ics-apple`, `ics-regenerate`, `ics-delete`, `ics-active`.

- [ ] **Step 1: Textes FR et AR**

Dans `public/i18n/fr.json`, remplacer :

```json
    "password": "Mot de passe",
```

par :

```json
    "password": "Mot de passe",
    "calendar": {
      "title": "Agenda",
      "help": "Abonnez votre calendrier (Google Agenda, Apple Calendrier…) à vos séances. Il se met à jour tout seul, en général en quelques heures.",
      "create": "Synchroniser avec mon calendrier",
      "copy": "Copier",
      "copied": "Lien copié.",
      "google": "Ajouter à Google Agenda",
      "apple": "Ajouter à Apple Calendrier",
      "regenerate": "Régénérer le lien",
      "regenerateTitle": "Régénérer le lien ?",
      "regenerateText": "L’ancien lien cessera de fonctionner : les calendriers abonnés avec lui ne recevront plus vos séances.",
      "regenerateConfirm": "Régénérer",
      "regenerated": "Nouveau lien créé.",
      "delete": "Désactiver",
      "deleteTitle": "Désactiver la synchronisation ?",
      "deleteText": "Le lien cessera de fonctionner et vos séances disparaîtront des calendriers abonnés.",
      "deleteConfirm": "Désactiver",
      "deleted": "Synchronisation désactivée.",
      "active": "Un lien de synchronisation est actif. Pour l’ajouter à un autre calendrier, régénérez-le : l’ancien cessera de fonctionner.",
      "private": "Ce lien est personnel : ne le partagez pas.",
      "loadError": "Impossible de charger la synchronisation du calendrier."
    },
```

Dans `public/i18n/ar.json`, remplacer :

```json
    "password": "كلمة المرور",
```

par :

```json
    "password": "كلمة المرور",
    "calendar": {
      "title": "الرزنامة",
      "help": "اربط رزنامتك (رزنامة Google، رزنامة Apple…) بحصصك. تتحدّث وحدها، عادةً في غضون ساعات.",
      "create": "المزامنة مع رزنامتي",
      "copy": "نسخ",
      "copied": "تمّ نسخ الرابط.",
      "google": "إضافة إلى رزنامة Google",
      "apple": "إضافة إلى رزنامة Apple",
      "regenerate": "تجديد الرابط",
      "regenerateTitle": "تجديد الرابط؟",
      "regenerateText": "سيتوقّف الرابط القديم عن العمل: لن تصل حصصك بعد الآن إلى الرزنامات المشتركة به.",
      "regenerateConfirm": "تجديد",
      "regenerated": "تمّ إنشاء رابط جديد.",
      "delete": "إيقاف",
      "deleteTitle": "إيقاف المزامنة؟",
      "deleteText": "سيتوقّف الرابط وستختفي حصصك من الرزنامات المشتركة.",
      "deleteConfirm": "إيقاف",
      "deleted": "تمّ إيقاف المزامنة.",
      "active": "رابط مزامنة نشط. لإضافته إلى رزنامة أخرى، جدّده: سيتوقّف الرابط القديم.",
      "private": "هذا الرابط شخصي: لا تشاركه.",
      "loadError": "تعذّر تحميل مزامنة الرزنامة."
    },
```

Vérifier le JSON :

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && node -e "for (const f of ['fr','ar']) JSON.parse(require('fs').readFileSync('public/i18n/'+f+'.json','utf8')); console.log('ok')"
```

- [ ] **Step 2: Client HTTP**

`src/app/features/profile/calendar.api.ts` :

```ts
import { HttpClient } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';
import { environment } from '../../../environments/environment';
import { CalendarFeedView } from '../../core/api/api.types';

@Injectable({ providedIn: 'root' })
export class CalendarApi {
  private readonly http = inject(HttpClient);
  private readonly base = `${environment.apiUrl}/api/calendar/feed`;

  get() {
    return this.http.get<CalendarFeedView>(this.base);
  }

  /** Crée ou régénère : seule réponse qui contient l'URL. */
  create() {
    return this.http.post<CalendarFeedView>(this.base, {});
  }

  remove() {
    return this.http.delete<void>(this.base);
  }
}
```

- [ ] **Step 3: Section du profil**

`src/app/features/profile/calendar-feed.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { firstValueFrom } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { ButtonComponent } from '../../shared/ui/button.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { CalendarApi } from './calendar.api';

/**
 * Synchronisation calendrier (flux ICS personnel). L'URL n'est connue que juste après création ou régénération
 * (le serveur ne stocke que l'empreinte du jeton) ; ensuite, « lien actif » avec Régénérer / Désactiver.
 */
@Component({
  selector: 'app-calendar-feed',
  imports: [TranslocoPipe, ButtonComponent, IconComponent, SkeletonComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" data-testid="profile-calendar">
      <h2 class="font-display text-h2 font-bold">{{ 'profile.calendar.title' | transloco }}</h2>
      <p class="text-small text-ink-2">{{ 'profile.calendar.help' | transloco }}</p>
      @if (loadError(); as code) {
        <div role="alert" class="flex flex-wrap items-center gap-3">
          <p class="min-w-0 flex-1 font-semibold text-danger">{{ 'profile.calendar.loadError' | transloco }}</p>
          <button type="button" appBtn variant="secondary" size="sm" (click)="load()">{{ 'common.retry' | transloco }}</button>
        </div>
      } @else if (active() === null) {
        <app-skeleton [h]="48" [r]="14" />
      } @else if (!active()) {
        <button type="button" appBtn variant="secondary" data-testid="ics-create" [loading]="busy()" (click)="create()">
          <app-icon name="calendar-check" [size]="18" /> {{ 'profile.calendar.create' | transloco }}
        </button>
      } @else {
        @if (url(); as u) {
          <p class="break-all rounded-xl bg-paper-2 p-3 text-small" data-testid="ics-url"><bdi dir="ltr">{{ u }}</bdi></p>
          <div class="flex flex-wrap gap-2">
            <button type="button" appBtn variant="secondary" size="sm" data-testid="ics-copy" (click)="copy(u)">
              <app-icon name="copy" [size]="18" /> {{ 'profile.calendar.copy' | transloco }}
            </button>
            <a appBtn variant="secondary" size="sm" data-testid="ics-google" target="_blank" rel="noopener" [href]="googleUrl()">
              {{ 'profile.calendar.google' | transloco }}
            </a>
            <a appBtn variant="secondary" size="sm" data-testid="ics-apple" [href]="webcalUrl()">
              {{ 'profile.calendar.apple' | transloco }}
            </a>
          </div>
        } @else {
          <p role="status" class="text-small text-ink-2" data-testid="ics-active">{{ 'profile.calendar.active' | transloco }}</p>
        }
        <p class="flex items-center gap-2 text-caption text-ink-3">
          <app-icon name="lock" [size]="16" /> {{ 'profile.calendar.private' | transloco }}
        </p>
        @if (error(); as code) {
          <p role="alert" class="text-caption font-semibold text-danger">{{ 'errors.' + code | transloco }}</p>
        }
        <div class="flex flex-wrap gap-2">
          <button type="button" appBtn variant="soft" size="sm" data-testid="ics-regenerate" [loading]="busy()" (click)="regenerate()">
            <app-icon name="refresh-cw" [size]="18" /> {{ 'profile.calendar.regenerate' | transloco }}
          </button>
          <button type="button" appBtn variant="link" size="sm" class="text-danger" data-testid="ics-delete" [disabled]="busy()" (click)="remove()">
            {{ 'profile.calendar.delete' | transloco }}
          </button>
        </div>
      }
    </section>
  `,
})
export class CalendarFeedComponent {
  private readonly api = inject(CalendarApi);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);

  protected readonly active = signal<boolean | null>(null);
  protected readonly url = signal<string | null>(null);
  protected readonly busy = signal(false);
  protected readonly error = signal<string | null>(null);
  protected readonly loadError = signal<string | null>(null);

  /** webcal:// : ouvre l'abonnement dans Apple Calendrier (et la plupart des clients). */
  protected readonly webcalUrl = computed(() => (this.url() ?? '').replace(/^https?:\/\//, 'webcal://'));
  protected readonly googleUrl = computed(() => `https://calendar.google.com/calendar/r?cid=${encodeURIComponent(this.webcalUrl())}`);

  constructor() {
    this.load();
  }

  protected load(): void {
    this.loadError.set(null);
    this.api.get().subscribe({
      next: (feed) => this.active.set(feed.active),
      error: (e) => this.loadError.set(errorCode(e)),
    });
  }

  protected async create(): Promise<void> {
    await this.generate('');
  }

  protected async regenerate(): Promise<void> {
    const ok = await this.sheets.confirm({
      title: this.t('profile.calendar.regenerateTitle'),
      message: this.t('profile.calendar.regenerateText'),
      confirmLabel: this.t('profile.calendar.regenerateConfirm'),
      cancelLabel: this.t('common.cancel'),
      icon: 'refresh-cw',
      tone: 'warning',
    });
    if (ok) await this.generate('profile.calendar.regenerated');
  }

  protected async remove(): Promise<void> {
    if (this.busy()) return;
    const ok = await this.sheets.confirm({
      title: this.t('profile.calendar.deleteTitle'),
      message: this.t('profile.calendar.deleteText'),
      confirmLabel: this.t('profile.calendar.deleteConfirm'),
      cancelLabel: this.t('common.cancel'),
      icon: 'calendar-x',
      tone: 'danger',
    });
    if (!ok) return;
    this.busy.set(true);
    this.error.set(null);
    try {
      await firstValueFrom(this.api.remove());
      this.active.set(false);
      this.url.set(null);
      this.toasts.success(this.t('profile.calendar.deleted'));
    } catch (e) {
      this.error.set(errorCode(e));
    } finally {
      this.busy.set(false);
    }
  }

  protected async copy(url: string): Promise<void> {
    try {
      await navigator.clipboard.writeText(url);
      this.toasts.success(this.t('profile.calendar.copied'));
    } catch {
      this.toasts.error(this.t('errors.INTERNAL_ERROR'));
    }
  }

  private async generate(successKey: string): Promise<void> {
    if (this.busy()) return;
    this.busy.set(true);
    this.error.set(null);
    try {
      const feed = await firstValueFrom(this.api.create());
      this.active.set(feed.active);
      this.url.set(feed.url);
      if (successKey) this.toasts.success(this.t(successKey));
    } catch (e) {
      this.error.set(errorCode(e));
      this.toasts.error(this.t('errors.' + errorCode(e)));
    } finally {
      this.busy.set(false);
    }
  }

  private t(key: string): string {
    return this.transloco.translate(key);
  }
}
```

Note : à la création (`ics-create`), une erreur s'affiche en toast, car la zone `error()` n'est rendue que dans l'état « actif ».

- [ ] **Step 4: Branchement dans le profil**

Dans `src/app/features/profile/profile.page.ts` :

1. Ajouter l'import `import { CalendarFeedComponent } from './calendar-feed.component';`.
2. Ajouter `CalendarFeedComponent` au tableau `imports` du `@Component`.
3. Dans le gabarit, remplacer :

```html
      <app-notification-prefs />
```

par :

```html
      <app-notification-prefs />

      <app-calendar-feed />
```

- [ ] **Step 5: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected: build réussi.

- [ ] **Step 6: Vérification manuelle (§9.11, critère « abonnement en moins d'une minute »)**

1. **Profil → « Synchroniser avec mon calendrier » :**
   - le lien apparaît dans `ics-url`, en LTR même en arabe ;
   - « Copier » met le lien dans le presse-papiers et affiche un toast ;
   - « Ajouter à Google Agenda » ouvre `calendar.google.com/calendar/r?cid=webcal%3A%2F%2F…` ;
   - « Ajouter à Apple Calendrier » propose l'abonnement `webcal://…`.
2. Recharger le profil : « Un lien de synchronisation est actif… » (`ics-active`), avec « Régénérer » et « Désactiver ».
3. Régénérer (confirmation) : nouveau lien affiché ; l'ancien répond 404 (`curl`).
4. Désactiver (confirmation) : retour au bouton `ics-create` ; le lien répond 404.
5. **Abonnement réel** (Google Agenda par URL, ou Apple Calendrier sur macOS) :
   - les séances apparaissent à la bonne heure de Tunis ;
   - une séance annulée dans eLearn apparaît annulée au rafraîchissement suivant (jusqu'à quelques heures chez Google).

- [ ] **Point de contrôle**

Créés : `src/app/features/profile/{calendar.api,calendar-feed.component}.ts`.

Modifiés : `public/i18n/fr.json`, `public/i18n/ar.json`, `src/app/features/profile/profile.page.ts`.

---

## Task 11: Vérification finale globale (manuelle, spec §9 et §10)

**Files:** aucun (vérification seulement).

**Interfaces:** Consumes : tout le livrable des tâches 1 à 10.

- [ ] **Step 1: Builds**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
```

Attendu :
- backend et `test-compile` sans erreur ;
- `ng build` réussi, avec un bundle initial sous 600 kB (aucun avertissement `exceeded maximum budget` pour `initial`).

- [ ] **Step 2: Relecture transversale**

- `grep -rn "EventSource" src/app` (frontend) : vide.
- `grep -rn "access_token\|token=" src/app/core/notifications` : vide (le jeton ne passe jamais dans une URL).
- `grep -rn "notifications.internal\|notifications.web" ../elearn-backend/src/main/java/tn/elearn/{live,groups,identity}` : vide. Les autres modules ne passent que par `notifications.inbox`.
- `grep -rn "consent/" ../elearn-backend/src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java` : vide.

- [ ] **Step 3: Parcours manuels de la spec §9**

Deux navigateurs (A : élève, B : prof), plus un parent lié pour les cas parents.

| § | Action | Résultat attendu |
|---|---|---|
| 9.1 | B planifie une séance | Chez A : compteur +1 sans rechargement, toast « Nouvelle séance… » en moins de 2 s |
| 9.2 | A coupe tout ce qui est modifiable dans le profil ; B annule la séance | A reçoit quand même le push (« Séance annulée »), et la cloche l'affiche ; l'interrupteur « Séance annulée » est grisé et coché |
| 9.3 | A coupe « Séance modifiée » ; B change l'heure | Pas de push chez A ; la notification est dans la cloche |
| 9.4 | Arrêter le backend 1 min (Ctrl+C sur `spring-boot:run`), puis le relancer | Le flux se reconnecte seul (onglet Réseau : nouvelles tentatives espacées, au plus 30 s) ; le compteur est juste |
| 9.5 | Application fermée, cliquer un push | L'application s'ouvre sur la bonne page, la notification est lue, `?n=` disparaît de l'URL |
| 9.5 bis | Push reçu application ouverte au premier plan | Noter si le navigateur affiche aussi la notification système en plus du toast (spec §5.5 : acceptable, pas de service worker personnalisé) |
| 9.6 | A se déconnecte ; un autre compte se connecte dans le même navigateur | Cloche vide ou du nouveau compte uniquement ; aucun toast de l'ancien |
| 9.7 | Passer en arabe | Cloche, textes, heure relative traduits ; panneau et mois en miroir ; chiffres occidentaux |
| 9.8 | Vue mois | Couleurs de groupes, annulée barrée, mois précédent et suivant, bascule vers la vue jour |
| 9.9 | Clic sur un créneau | Formulaire pré-rempli ; créneau passé non cliquable |
| 9.10 | Filtre par groupe | Les trois vues sont filtrées, conservées après rechargement |
| 9.11 | Flux ICS | Abonnement, heures de Tunis, annulation visible, ancien lien en 404 après régénération, aucun nom d'élève |

- [ ] **Step 4: Purge (lecture seule)**

Relire `NotificationPurge` : cron `0 0 3 * * *` en zone `Africa/Tunis`, seuil `LocalDate.now(clock).minusDays(90)`. Aucune exécution forcée n'est nécessaire.

- [ ] **Point de contrôle**

Aucun fichier modifié. Consigner dans le compte rendu de livraison les résultats des parcours 9.1 à 9.11, dont l'observation 9.5 bis.

---

## Couverture de la spec (auto-revue)

| Spec | Tâche |
|---|---|
| §1 Forme (cloche, toast, push), transport SSE, rétention 90 j | 1, 2, 5, 6 |
| §2 Modèle V15 (`notification`, `notification_pref`, `calendar_feed`) | 1 |
| §3.1 `NotificationType`, `Notifier`, interface `inbox`, `PushKind`/`PushNotifier` internes, `tag`, `?n=` | 1 (écarts 2, 13) |
| §3.2 Enregistrement transactionnel, après commit SSE puis push, réglages, hors transaction | 1 (écart 3) |
| §3.3 Sources des événements, paramètres, URL, acteur exclu | 1 (`LiveNotifications`), 3, 4 (écarts 8, 9) |
| §3.4 API REST | 2 |
| §3.5 Flux SSE (30 min, 5 connexions, ping 25 s, `unread` à l'ouverture, en-têtes, jeton en en-tête) | 1 (`SseHub`), 2, 5 |
| §3.6 Purge 03:00 Tunis | 1 (écart 10) |
| §4 ICS (jeton, empreinte, endpoints, contenu, VTIMEZONE, mineurs, sécurité, `sessionsForFeed`) | 9 (écarts 1, 4, 5) |
| §5.1 Service (signaux, start et stop, fetch streaming, reconnexion, visibilité, markRead, loadMore, `?n=`) | 5 |
| §5.2 Cloche, panneau, page, ligne, pied | 6 (écart 7) |
| §5.3 Toasts (visible, panneau fermé, « Voir », 6 s, `aria-live`) | 5 (`ToastService` existant gère l'action) |
| §5.4 Réglages (push-toggle, thèmes, critiques, filtrage par rôle, PUT par bascule, retour arrière) | 6 |
| §5.5 Push au premier plan | 11 (vérification 9.5 bis) |
| §6.1 Vue mois (sélecteur, mémorisation, grille et compact, annulée, aujourd'hui, autres mois, 42 jours, Intl, RTL) | 7 (écart 11) |
| §6.2 Clic créneau et jour, passé non cliquable, pré-remplissage, a11y | 7 (mois), 8 (écart 12) |
| §6.3 Filtre et couleurs | 7 |
| §6.4 Section Agenda du profil | 10 (écart 1) |
| §7 i18n FR/AR | 5, 7, 10 (écart 6) |
| §8 Contrat OpenAPI | 2, 9 |
| §9 Vérification manuelle | 11 (et étapes de vérification de chaque tâche) |
| §10 Critères de réussite | 11 |
