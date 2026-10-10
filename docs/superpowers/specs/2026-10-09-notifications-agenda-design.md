# Notifications instantanées et agenda amélioré : conception

- **Date :** 2026-10-09
- **Statut :** validé en brainstorming (sections 1 à 3), en attente de relecture écrite.
- **Specs liées :**
  - `2026-10-05-elearn-platform-design.md` §11.2 (alertes parent) ;
  - `2026-10-06-seances-live-design.md` (agenda, Web Push, planificateur). Cette spec complète la seconde et la remplace là où elles divergent : la vue mois, exclue en sous-projet 4, est désormais incluse.
- **Contraintes permanentes :**
  - **Git :** aucun (ni init ni commit).
  - **Docker :** jamais d'arrêt ni de redémarrage d'un conteneur existant ; seulement `docker compose up -d` dans `elearn-infra`.
  - **npm :** toujours via `npx -y npm@11.21.0`.
  - **Frontend :** règles §0 de `2026-10-06-refonte-ux-design.md` (data-testid, i18n FR/AR, utilitaires RTL logiques, `<bdi dir=ltr>` pour heures et codes, a11y, une seule action noire par écran).
- **Tests (consigne utilisateur du 2026-10-09) :** aucun test automatique.
  - Ni unitaire, ni backend, ni e2e.
  - Chaque tâche se termine par `./mvnw -q compile` et/ou `npx ng build`, puis une relecture de code.
  - La vérification fonctionnelle est manuelle (§9).

## 1. Décisions de cadrage

| Sujet | Décision |
|---|---|
| Forme des notifications | <ul><li>Une cloche avec historique et compteur de non-lus.</li><li>Un toast en temps réel quand l'application est ouverte.</li><li>Le Web Push existant quand l'application est fermée.</li></ul> |
| Transport temps réel | SSE (`text/event-stream`), un seul sens (serveur → client). Les actions (lu, réglages) passent par REST. Pas de WebSocket. |
| Événements couverts | <ul><li>Cycle complet des séances.</li><li>Vie du groupe : arrivée, consentement, retrait.</li><li>Les sous-projets suivants ajouteront leurs types sans modifier l'infrastructure.</li></ul> |
| Réglages | <ul><li>Chaque utilisateur coupe le **push** type par type ; la cloche reçoit toujours tout.</li><li>Les types **critiques** ne peuvent pas être coupés.</li></ul> |
| Textes | <ul><li>En base, on stocke le type et ses paramètres ; le texte est traduit à l'affichage, en FR ou AR selon la langue active.</li><li>Le texte du push est produit côté serveur dans la langue de l'utilisateur, comme aujourd'hui.</li></ul> |
| Rétention | Les notifications de plus de 90 jours sont purgées chaque nuit. |
| Agenda | <ul><li>Vue mois.</li><li>Création d'une séance par clic sur un créneau ou un jour (prof).</li><li>Filtre par groupe (prof).</li><li>Synchronisation calendrier par flux ICS personnel.</li></ul> |
| Hors périmètre | <ul><li>Glisser-déposer pour déplacer une séance.</li><li>Jours fériés et vacances scolaires.</li><li>Grille semaine pour l'élève et le parent sur ordinateur.</li><li>Notifications par e-mail, sauf les e-mails existants.</li><li>Messagerie.</li><li>Relais SSE entre plusieurs instances du backend (prévu en §3.5).</li></ul> |

## 2. Modèle de données (Flyway V15)

V14 est déjà prise par la migration de rattrapage `V14__repair_push_and_files.sql`.

```
notification      id uuid pk, user_id varchar(64) not null, type varchar(40) not null,
                  params jsonb not null default '{}', url varchar(300) not null,
                  created_at timestamptz not null default now(), read_at timestamptz null
                  index (user_id, created_at desc)
                  index partiel (user_id) where read_at is null

notification_pref user_id varchar(64), type varchar(40), push_enabled boolean not null,
                  primary key (user_id, type)
                  -- absence de ligne = push activé

calendar_feed     user_id varchar(64) primary key, token_hash varchar(64) not null unique,
                  created_at timestamptz not null default now()
                  -- token_hash = SHA-256 hexadécimal du jeton ; le jeton clair n'est jamais stocké
```

- `user_id` est le `sub` Keycloak, comme dans le reste de la base.
- `params` ne contient que des valeurs d'affichage : titre de séance, nom de groupe, prénom, date ISO. Il ne contient jamais de secret.

## 3. Backend : module `notifications`

### 3.1 Façade publique

Elle constitue l'interface nommée Modulith `inbox` (paquet `tn.elearn.notifications.inbox`).

```java
public enum NotificationType {
  LIVE_REMINDER_30, LIVE_STARTING, LIVE_SCHEDULED, LIVE_UPDATED, LIVE_CANCELLED,
  LIVE_ABSENT, LIVE_SUMMARY, ABSENCE_NOTICED, ATTENDANCE_VALIDATED,
  MEMBER_JOINED, CONSENT_REQUESTED, CONSENT_GRANTED, MEMBER_REMOVED;
  public boolean critical() { return this == LIVE_CANCELLED || this == MEMBER_REMOVED; }
}

public interface Notifier {
  /** Enregistre une notification par destinataire dans la transaction courante ;
   *  diffusion SSE et Web Push après commit. Destinataires dédoublonnés. */
  void notify(Collection<String> recipientIds, NotificationType type, Map<String, String> params, String url);
}
```

- `PushKind` et `PushNotifier` deviennent **internes** au module.
- Le module `live` remplace ses appels à `PushNotifier` par `Notifier`. Les 4 envois actuels (rappel 30 min, début, absents, résumé) passent donc par la cloche, les toasts et le push.
- Le `tag` du push (remplacement d'une notification par une plus récente) est conservé : il vaut l'identifiant de la séance, ou `<séance>:<élève>` pour les absences.
- L'URL du push reçoit en plus `?n=<id de notification>`, ou `&n=` si elle a déjà des paramètres.

### 3.2 Déroulé d'un envoi

1. **Enregistrement :** `notify` insère les lignes `notification` dans la transaction de l'action métier. Si l'action échoue, rien n'est enregistré.
2. **Après commit**, via le mécanisme `AfterCommit` existant ; une erreur à ce stade est journalisée sans remonter :
   - **SSE :** pour chaque destinataire ayant des connexions ouvertes, envoi de l'événement `notification` (vue complète, §3.4) puis d'un événement `unread` (compteur) ;
   - **Web Push :** si le type n'est pas critique et que `notification_pref.push_enabled` vaut faux, rien n'est envoyé ; sinon envoi par `PushSender`, avec le texte de `PushTexts` dans la langue de l'utilisateur. Les abonnements expirés sont supprimés comme aujourd'hui.
3. **Hors transaction** (planificateur), `notify` ouvre sa propre transaction.

### 3.3 Sources des événements

| Type | Déclencheur | Destinataires | Critique |
|---|---|---|---|
| `LIVE_REMINDER_30` | planificateur, 30 min avant (existant) | membres actifs + prof | non |
| `LIVE_STARTING` | planificateur, au début (existant) | membres actifs | non |
| `LIVE_SCHEDULED` | création d'une séance ou d'une série. Une série produit **une** notification par destinataire, pas une par occurrence. | membres actifs + leurs parents liés | non |
| `LIVE_UPDATED` | modification de date, heure, durée, mode ou lieu (séance ou série « à partir de ») ; une notification par destinataire | membres actifs + parents | non |
| `LIVE_CANCELLED` | annulation d'une séance, ou suppression des occurrences futures d'une série | membres actifs + parents | **oui** |
| `LIVE_ABSENT` | première validation de présence avec `notifyParents` (existant) | parents des élèves `ABSENT` | non |
| `LIVE_SUMMARY` | premier envoi du résumé (existant) | membres actifs | non |
| `ABSENCE_NOTICED` | un parent prévient une absence | prof de la séance | non |
| `ATTENDANCE_VALIDATED` | première validation de présence | élèves de la séance (pas les parents) | non |
| `MEMBER_JOINED` | événement `groups.MemberJoined` (existant) | prof du groupe | non |
| `CONSENT_REQUESTED` | événement `groups.ConsentRequested` (existant) | parent, **seulement s'il a déjà un compte** (recherche par e-mail) ; l'e-mail actuel est inchangé | non |
| `CONSENT_GRANTED` | nouvel événement `groups.ConsentGranted(groupId, studentId, teacherId)` | prof du groupe | non |
| `MEMBER_REMOVED` | nouvel événement `groups.MemberRemoved(groupId, studentId, teacherId)`, publié au retrait par le prof | élève + ses parents | **oui** |

- Les événements `groups` sont écoutés dans `notifications` par `@ApplicationModuleListener`, comme `GroupEmailListener`. Ils sont asynchrones, traités après commit et republiés en cas d'échec.
- Les paramètres d'affichage (nom du groupe, prénom de l'élève, nom du prof) sont résolus par l'écouteur via les API publiques existantes (`GroupDirectory`, `UserDirectory`).
- Celui qui fait l'action n'est jamais notifié de sa propre action. Le prof qui planifie, par exemple, est retiré des destinataires.

**Paramètres par type** (clés de `params`) :
- **Séances :** `title`, `group`, `startsAt` (ISO). Pour `LIVE_UPDATED`, `startsAt` est la nouvelle date. Pour `LIVE_ABSENT`, `ABSENCE_NOTICED` et `ATTENDANCE_VALIDATED`, s'ajoutent `student` (prénom) et, pour la dernière, `status`.
- **Groupe :** `group`, `student` (prénom), `teacher` (nom affiché).

**URL par type :**
- `/sessions/{id}` par défaut ;
- `/sessions/{id}/lobby` pour `LIVE_STARTING`, sauf en présentiel, où c'est `/sessions/{id}` ;
- `/sessions/{id}/ended` pour `LIVE_SUMMARY` ;
- `/teacher/groups/{id}` pour `MEMBER_JOINED` et `CONSENT_GRANTED` ;
- `/agenda` pour `MEMBER_REMOVED` ;
- `/parent` pour `CONSENT_REQUESTED`. Le jeton secret de `/consent/:token` ne doit **jamais** être stocké dans une notification : il reste réservé au lien de l'e-mail.

### 3.4 API REST

| Méthode et chemin | Effet |
|---|---|
| `GET /api/notifications?before=<ISO>&limit=20` | Liste les plus récentes d'abord (`limit` ≤ 50) → `NotificationPage { items: NotificationView[], hasMore }` |
| `GET /api/notifications/unread-count` | → `{ count }` |
| `POST /api/notifications/{id}/read` | Marque comme lue (idempotent) → 204. Notification d'un autre utilisateur → 404. |
| `POST /api/notifications/read-all` | Marque toutes les non-lues → 204 |
| `GET /api/notifications/preferences` | → `[{ type, critical, pushEnabled }]` pour tous les types |
| `PUT /api/notifications/preferences` | Corps `[{ type, pushEnabled }]`. Les types critiques sont ignorés. → 204 |
| `GET /api/notifications/stream` | Flux SSE (§3.5) |

- `NotificationView` = `{ id, type, params, url, createdAt, read }`.
- Toutes ces routes exigent un utilisateur authentifié, quel que soit son rôle. Chaque utilisateur ne voit que ses propres notifications.

### 3.5 Flux SSE

- **`SseEmitter` Spring MVC :**
  - délai d'expiration de 30 min ; le client se reconnecte ensuite ;
  - au plus 5 connexions par utilisateur ; au-delà, la plus ancienne est fermée.
- **Registre en mémoire** `SseHub` : `userId → connexions ouvertes`. Une connexion en erreur ou expirée est retirée.
- **Événements :**
  - `notification` : `NotificationView` en JSON ;
  - `unread` : `{ count }` ;
  - `ping` : un commentaire SSE toutes les 25 s, pour que les proxys ne coupent pas la connexion.
- **À l'ouverture :** envoi immédiat de `unread`.
- **Sécurité :** même jeton porteur que le reste de l'API (en-tête `Authorization`). Le client utilise `fetch` en streaming, jamais `EventSource`, et le jeton n'apparaît jamais dans l'URL.
- **En-têtes de réponse :** `Cache-Control: no-cache`, `X-Accel-Buffering: no`.
- **Limite connue :** le registre est local à l'instance. Le jour où plusieurs instances tourneront, il faudra un relais (Postgres `LISTEN/NOTIFY`) dans `SseHub` seulement, sans toucher aux appelants.

### 3.6 Purge

Une tâche planifiée tourne chaque nuit à 03:00 (Africa/Tunis) et supprime les `notification` dont `created_at` est antérieur à aujourd'hui moins 90 jours.

## 4. Backend : flux calendrier (ICS)

| Méthode et chemin | Effet |
|---|---|
| `GET /api/calendar/feed` (authentifié) | → `{ url }` ou `{ url: null }` |
| `POST /api/calendar/feed` (authentifié) | Crée ou régénère le lien → `{ url }`. Le jeton clair n'est renvoyé qu'ici ; l'ancien jeton devient invalide. |
| `DELETE /api/calendar/feed` (authentifié) | Supprime le lien → 204 |
| `GET /api/calendar/{token}.ics` (**public**) | Flux `text/calendar; charset=utf-8`. Jeton inconnu → 404. |

- **Jeton :** 32 octets aléatoires (`SecureRandom`), encodés en base64url. On stocke son empreinte SHA-256. La comparaison se fait sur l'empreinte (`MessageDigest.isEqual`).
- **URL renvoyée :** `<app.public-base-url>/api/calendar/<jeton>.ics`, avec une propriété de configuration à ajouter si elle est absente.
- **Contenu :** séances de `aujourd'hui − 30 j` à `aujourd'hui + 180 j`, calculées pour l'utilisateur du jeton :
  - **prof :** les séances de ses groupes ;
  - **élève :** celles de ses groupes actifs ;
  - **parent :** celles de ses enfants liés actifs, dédoublonnées.
- **Un `VEVENT` par séance :**
  - `UID` : `<id séance>@elearn` ;
  - `DTSTAMP` ;
  - `DTSTART` et `DTEND` en `TZID=Africa/Tunis`, avec un bloc `VTIMEZONE` Africa/Tunis (UTC+1, sans heure d'été) ;
  - `SUMMARY` : « titre — groupe » ;
  - `LOCATION` : l'adresse en présentiel, « En ligne » sinon (libellé selon la langue de l'utilisateur) ;
  - `URL` : `<base frontend>/sessions/<id>` ;
  - `STATUS` : `CANCELLED` pour une séance annulée, `CONFIRMED` sinon ;
  - `SEQUENCE` dérivé de la date de dernière modification.
- **En-tête du calendrier :** `X-WR-CALNAME` « eLearn — Mes séances » (FR) ou équivalent AR ; `REFRESH-INTERVAL;VALUE=DURATION:PT1H` et `X-PUBLISHED-TTL:PT1H`.
- **Protection des mineurs :** ni nom ni prénom d'élève, ni jeton ou lien de connexion à la salle, ni description libre.
- **Sécurité :** la route publique est explicitement autorisée dans la configuration Spring Security (et seulement elle).
- **Le module `live`** fournit au module calendrier une méthode publique `sessionsForFeed(userId, from, to)`. Le calendrier peut vivre dans `live` (paquet `live.calendar`), ce qui est le plus simple, puisque toutes les données y sont.

## 5. Frontend : notifications

### 5.1 `NotificationsService` (`core/notifications`, global)

- **Signaux :** `unreadCount`, `items` (liste chargée), `hasMore`, `panelOpen`.
- **Démarrage et arrêt :** il démarre à la connexion (session OIDC disponible) et s'arrête à la déconnexion. L'arrêt ferme le flux et vide tout l'état, pour qu'un appareil partagé ne montre rien du compte précédent.
- **Flux SSE :** `fetch('/api/notifications/stream', { headers: Authorization })`, lu en streaming par un analyseur SSE minimal (lignes `event:` et `data:`, commentaires ignorés).
- **Reconnexion :** délai croissant de 1, 2, 4, 8, 16 puis 30 s. À chaque reconnexion, `unread-count` est rechargé. Quand l'onglet redevient visible et que le flux est tombé, la reconnexion est immédiate.
- **Événement `notification` :**
  - l'élément est ajouté en tête de `items` s'il y est déjà chargé ;
  - un toast s'affiche (§5.3).
- **Événement `unread` :** met à jour le compteur.
- **`markRead(id)` :** mise à jour optimiste, puis `POST`.
- **`markAllRead()`** et **`loadMore()`** (pagination `before`).
- **URL ouverte avec `?n=<id>`** (arrivée depuis un push) : `markRead(id)`, puis le paramètre est retiré de l'URL sans recharger la page.

### 5.2 Cloche et panneau

- **Bouton cloche** dans l'en-tête de `core/layout`, pour tous les rôles :
  - pastille du compteur, « 99+ » au-delà de 99 ;
  - `aria-label` « Notifications, N non lues » ;
  - testid `notif-bell` et `notif-badge`.
- **Sur ordinateur (≥ 1024 px) :** un panneau déroulant ancré à la cloche (`notif-panel`).
  - Le focus y est piégé et Échap le ferme.
  - Un clic à l'extérieur le ferme aussi.
- **Sur mobile :** la cloche navigue vers la page `/notifications` (`notif-page`).
- **Une ligne** (`notif-item`) comprend :
  - une icône par famille (séance, annulation, présence, groupe) ;
  - le texte traduit (`notifications.type.<TYPE>` avec ses paramètres) ;
  - l'heure relative en `Intl.RelativeTimeFormat`, dans la langue active ;
  - un point pour les non-lues.
- **Clic sur une ligne :** `markRead`, puis navigation vers `url` après le filtre `safeInternalUrl` existant. Une URL refusée donne seulement « marquer comme lu ».
- **Pied du panneau :**
  - « Tout marquer comme lu » (`notif-read-all`) ;
  - « Voir plus » (`notif-more`) si `hasMore` ;
  - état vide illustré (`notif-empty`) ;
  - état d'erreur avec « Réessayer » (`notif-error`).

### 5.3 Toasts

- **Quand :** à la réception d'une notification en temps réel, si le document est visible et que le panneau des notifications est fermé.
- **Contenu :** le texte traduit et un bouton « Voir », qui a le même effet qu'un clic sur la ligne. Le toast disparaît après 6 s.
- **Lecteurs d'écran :** les toasts sont annoncés (`aria-live="polite"`).
- **Service :** on utilise le service de toasts existant, en ajoutant le bouton d'action s'il ne le gère pas.

### 5.4 Réglages (page Profil, section « Notifications »)

- **En tête :** le composant existant `<app-push-toggle>` (activer le Web Push).
- **En dessous :** les types regroupés en deux thèmes.
  - « Séances » : `LIVE_*`, `ABSENCE_NOTICED`, `ATTENDANCE_VALIDATED`.
  - « Vie du groupe » : `MEMBER_*`, `CONSENT_*`.
- **Par type :** un libellé court (`notifications.pref.<TYPE>`) et un interrupteur « Push » (`notif-pref-<TYPE>`).
- **Types critiques :** l'interrupteur est désactivé et coché, avec la mention « Toujours envoyée ».
- **Filtrage par rôle :** seuls les types qui concernent le rôle de l'utilisateur sont affichés. Par exemple, `ABSENCE_NOTICED` n'apparaît que pour un prof.
- **Enregistrement :** à chaque bascule (`PUT`) ; en cas d'échec, l'interrupteur reprend sa position et une erreur s'affiche.

### 5.5 Push au premier plan

Un push qui arrive pendant que l'application est au premier plan ne doit pas s'afficher en plus du toast. Si le service worker Angular affiche la notification système même au premier plan, le texte de la notification reste acceptable et ce point est noté pour vérification manuelle (§9), sans service worker personnalisé.

## 6. Frontend : agenda

### 6.1 Vue mois

- **Sélecteur Jour / Semaine / Mois** (`agenda-view-day|week|month`) pour le prof, l'élève et le parent. La variante simplifiée pour les élèves de primaire reste sans vue mois.
- **Mémorisation :** le choix est conservé sur l'appareil (localStorage, lecture protégée par try/catch).
- **Sur ordinateur :** une grille de 6 semaines, du lundi au dimanche (`agenda-month`).
  - Chaque jour liste ses séances en pastilles de la couleur du groupe (heure + titre), jusqu'à 3, puis « +N ».
  - Le clic sur une pastille ouvre le détail ; le clic sur « +N » ou sur le numéro du jour bascule en vue jour.
- **Sur mobile :** un calendrier compact, avec des points colorés (au plus 3) sous chaque jour qui a des séances. Toucher un jour affiche sa liste en dessous, avec les lignes de séance existantes.
- **Affichage :**
  - séance annulée barrée ;
  - jour courant mis en évidence ;
  - jours des autres mois atténués ;
  - mois suivant et précédent accessibles par les boutons existants.
- **Chargement :** un seul appel agenda par mois affiché, sur 42 jours, sous la limite de 62 jours.
- **Locale :** noms de mois et de jours via `Intl` ; ordre des colonnes en miroir en arabe (RTL).

### 6.2 Créer une séance en cliquant (prof)

- **Grille semaine :** un créneau vide de 30 min, sans séance qui le chevauche, est cliquable.
  - Il affiche « + Planifier » au survol et au focus.
  - Il navigue vers `/agenda/new?date=YYYY-MM-DD&time=HH:mm`.
- **Vue mois :** le clic sur la zone vide d'un jour navigue vers `/agenda/new?date=YYYY-MM-DD`.
- **Créneaux passés :** jamais cliquables. Un créneau est passé quand son heure de début est antérieure à maintenant, heure de Tunis.
- **Formulaire de planification :** il lit `date` et `time` dans les paramètres de requête et pré-remplit les champs. Une valeur invalide est ignorée.
- **Accessibilité :** le créneau est un vrai bouton, avec un libellé lu par les lecteurs d'écran (« Planifier le mardi 12 à 17:30 »).

### 6.3 Filtre par groupe (prof)

- **Pastilles** (`agenda-filter-<groupId>`, `agenda-filter-all`) aux couleurs des groupes.
  - Choix multiple ; « Tous » réinitialise.
  - Le choix est mémorisé sur l'appareil.
  - La barre n'apparaît pas si le prof n'a qu'un seul groupe.
- **Filtrage :** côté client, sur les données déjà chargées, dans les trois vues.
- **Couleur de groupe :** `groupColor`, sinon une couleur d'une palette fixe de 8, choisie par un hachage stable de l'identifiant du groupe. La fonction est partagée avec la grille et la vue mois.
- **Parent :** il garde ses onglets par enfant, sans filtre de groupe.

### 6.4 Synchronisation calendrier (page Profil, section « Agenda »)

- **Sans lien :** bouton « Synchroniser avec mon calendrier » (`ics-create`).
- **Avec lien :**
  - le lien est affiché en `<bdi dir=ltr>` (`ics-url`) ;
  - boutons « Copier » (`ics-copy`), « Ajouter à Google Agenda » (`ics-google`) et « Ajouter à Apple Calendrier » (`ics-apple`, lien `webcal://`) ;
  - « Régénérer le lien » (`ics-regenerate`), avec confirmation ;
  - « Désactiver » (`ics-delete`).
- **Le lien Google Agenda** est `https://calendar.google.com/calendar/r?cid=<url webcal encodée>`.
- **Textes d'aide :**
  - les calendriers se mettent à jour tout seuls, en général en quelques heures ;
  - le lien est personnel et ne doit pas être partagé.

## 7. i18n

- **Nouvelles clés en FR et AR :**
  - `notifications.*` : titres, types avec leurs paramètres, réglages, états ;
  - `agenda.month.*`, `agenda.filter.*`, `agenda.plan.slot` ;
  - `profile.calendar.*`.
- **Formulations arabes neutres en genre.**
- **Le test existant de cohérence des clés** (`i18n-keys.spec.ts`) reste en place mais n'est pas lancé, conformément à la consigne.

## 8. Contrat OpenAPI

Après les changements backend :
1. régénérer `openapi.json` (`OpenApiExportTest` est le seul mécanisme d'export ; il est lancé comme outil de génération, pas comme test de validation) ;
2. puis côté frontend `api:sync` et `api:types`.

## 9. Vérification manuelle (pas de tests automatiques)

1. **Arrivée en temps réel :** le prof planifie une séance. Le compteur de la cloche de l'élève, ouvert dans un autre navigateur, augmente sans rechargement, et un toast apparaît.
2. **Annulation :** la notification est toujours poussée, même si l'élève a coupé le push « séance annulée » (le réglage est impossible dans l'interface) ; elle apparaît aussi dans la cloche.
3. **Réglage push :** l'élève coupe le push de « séance modifiée ». Il ne reçoit plus le push, mais la notification apparaît dans la cloche.
4. **Coupure réseau :** couper le backend 1 min puis le relancer. Le flux se reconnecte et le compteur est juste.
5. **Arrivée depuis un push :** cliquer un push. L'application s'ouvre sur la bonne page et la notification est marquée lue.
6. **Changement de compte :** se déconnecter puis se connecter avec un autre compte sur le même navigateur. Aucune notification du premier compte n'est visible.
7. **Arabe :** cloche, textes et heure relative traduits, mise en page en miroir.
8. **Vue mois :** séances et couleurs justes, séance annulée barrée, navigation mois précédent et suivant, bascule vers la vue jour.
9. **Clic sur un créneau :** il ouvre le formulaire pré-rempli. Un créneau passé ne réagit pas.
10. **Filtre par groupe :** il filtre les trois vues et est conservé après rechargement.
11. **Flux ICS :**
    - abonnement dans Google Agenda ou Apple Calendrier : les séances apparaissent à la bonne heure de Tunis, et une annulation apparaît annulée après rafraîchissement ;
    - régénérer le lien rend l'ancien lien invalide (404) ;
    - le flux ne contient aucun nom d'élève.

## 10. Critères de réussite

- **Instantané :** une notification apparaît chez le destinataire connecté en moins de 2 s, sans rechargement.
- **Ordre de l'historique :** la cloche reflète l'historique dans le bon ordre, avec le bon compteur, après reconnexion, rechargement ou changement d'appareil.
- **Réglages :** ils sont respectés pour le push, et les types critiques sont toujours envoyés.
- **Agenda :** le prof planifie en deux clics depuis l'agenda, et filtre ses groupes.
- **ICS :** un utilisateur s'abonne en moins d'une minute depuis son profil.
- **Build :** `./mvnw -q compile` et `npx ng build` passent ; le build initial reste sous le budget de 600 kB.

## 11. Découpage en livraisons (pour le plan)

| Lot | Contenu |
|---|---|
| N1 | Backend notifications : V15, `Notifier`, enregistrement, après commit (SSE et push), réglages, API REST, flux SSE, purge. Bascule de `live` vers `Notifier` pour les 4 envois existants. |
| N2 | Backend sources d'événements : séances (planifiée, modifiée, annulée, absence prévenue, présence validée) et groupes (nouveaux événements `MemberRemoved` et `ConsentGranted`, écouteurs). |
| N3 | Frontend notifications : service, flux SSE, cloche, panneau et page, toasts, réglages dans le profil, gestion de `?n=`. |
| A1 | Agenda frontend : vue mois, clic sur un créneau ou un jour (avec pré-remplissage du formulaire), filtre par groupe, couleurs. |
| A2 | Flux ICS : backend (table, endpoints, génération) et frontend (section du profil). |
