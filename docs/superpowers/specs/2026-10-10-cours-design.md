# Cours et leçons (sous-projet 2) : conception

- **Date :** 2026-10-10
- **Statut :** validé en brainstorming (sections 1 à 4), en attente de relecture écrite.
- **Contexte :** première version prête pour la production = l'existant (socle, séances live, agenda, notifications) + les cours. Viendront ensuite la mise en production (VPS, TLS, Keycloak prod, SMTP, LiveKit public, ClamAV, sauvegardes, supervision, CI/CD) puis la conformité INPDP et une passe de vérification finale. Gamification, activités et fil du groupe sont reportés.
- **Specs liées :**
  - `2026-10-05-elearn-platform-design.md` §7 (cours, ressources et fil du groupe). Cette spec la remplace pour le sous-projet 2 : le fil du groupe, le bloc « activité intégrée » et le partage élève par élève sont retirés du périmètre.
  - `2026-10-09-notifications-agenda-design.md` (infrastructure de notifications réutilisée).
- **Contraintes permanentes :**
  - **Git :** aucun (ni init ni commit).
  - **Docker :** jamais d'arrêt ni de redémarrage d'un conteneur existant ; seulement `docker compose up -d` dans `elearn-infra`.
  - **npm :** toujours via `npx -y npm@11.21.0`.
  - **Frontend :** règles §0 de `2026-10-06-refonte-ux-design.md` (data-testid, i18n FR/AR, utilitaires RTL logiques, `<bdi dir=ltr>` pour heures et codes, a11y, une seule action noire par écran).
- **Tests (consigne utilisateur) :** aucun test automatique (ni unitaire, ni backend, ni e2e). Chaque tâche se termine par `./mvnw -q compile` et/ou `npx ng build`, puis une relecture de code. La vérification fonctionnelle est manuelle (§9).

## 1. Décisions de cadrage

| Sujet | Décision |
|---|---|
| Structure | Cours → chapitres → leçons. Une leçon est une liste ordonnée de blocs. |
| Rédaction | Éditeur par blocs ; les blocs texte utilisent un éditeur riche restreint (TipTap/ProseMirror) chargé uniquement sur la page d'édition. Stockage JSON structuré, jamais de HTML. |
| Partage | Par groupe uniquement (un élève suivi seul a son groupe `INDIVIDUAL`). Un cours peut être partagé avec plusieurs groupes du même prof. |
| Publication | Brouillon → publiée tout de suite ou programmée (`publishAt`, fuseau Africa/Tunis). Notification `LESSON_PUBLISHED` à la mise en ligne effective. |
| Progression | `OPENED` à la première ouverture, `COMPLETED` sur « J'ai terminé » ou en atteignant la fin du contenu. Visible par le prof (tableau par groupe) et le parent. |
| Quota de stockage | Le quota de l'offre (FREE 1 Go, PRO 20 Go, `PlanLimits.storageMb`), défini mais jamais appliqué jusqu'ici, est appliqué à l'upload dans le module `files`, pour tous les fichiers. |
| Hors périmètre | <ul><li>Fil du groupe, commentaires, signalements.</li><li>Bloc « activité intégrée » (sous-projet 3).</li><li>Gamification / XP.</li><li>ClamAV (bloc mise en production).</li><li>Duplication de cours, partage entre profs, partage élève par élève.</li><li>Transcodage vidéo (fichier lu tel quel ; MP4 recommandé).</li><li>Mise en cache hors ligne des médias.</li></ul> |

## 2. Modèle de données (Flyway V17)

V16 est prise par `V16__identity_email_verified.sql`. Les identifiants utilisateur sont des `varchar(64)` (sub Keycloak), comme dans les autres modules.

```
course            id uuid pk, teacher_id varchar(64) not null, title varchar(120) not null,
                  description varchar(2000) null, cover_file_id uuid null,
                  subject varchar(40) null, level varchar(40) null,
                  archived boolean not null default false,
                  created_at timestamptz not null default now(), updated_at timestamptz not null
                  index (teacher_id, archived)

course_chapter    id uuid pk, course_id uuid not null references course on delete cascade,
                  position int not null, title varchar(120) not null
                  index (course_id, position)

course_lesson     id uuid pk, chapter_id uuid not null references course_chapter on delete cascade,
                  position int not null, title varchar(160) not null,
                  blocks jsonb not null default '[]', blocks_version int not null default 1,
                  status varchar(16) not null default 'DRAFT',      -- DRAFT | PUBLISHED
                  publish_at timestamptz null, published_at timestamptz null,
                  notified_at timestamptz null,
                  version bigint not null default 0,                -- verrou optimiste
                  updated_at timestamptz not null
                  index (chapter_id, position)
                  index partiel (publish_at) where status = 'PUBLISHED' and notified_at is null

course_share      course_id uuid references course on delete cascade, group_id uuid not null,
                  shared_at timestamptz not null default now(), pk (course_id, group_id)
                  index (group_id)

lesson_progress   lesson_id uuid references course_lesson on delete cascade,
                  student_id varchar(64) not null, status varchar(16) not null, -- OPENED | COMPLETED
                  updated_at timestamptz not null, pk (lesson_id, student_id)
                  index (student_id)
```

**Visibilité d'une leçon pour un élève :** `status = PUBLISHED` et (`publish_at` nul ou `publish_at <= now()`), cours non archivé, et l'élève est membre actif d'au moins un groupe avec lequel le cours est partagé.

**Positions :** entiers denses recalculés par l'endpoint de réorganisation (§3.1) ; pas de contrainte d'unicité sur (parent, position) pour permettre la réécriture en une transaction.

## 3. Backend : module `courses`

Nouveau module Spring Modulith de premier niveau `tn.elearn.courses`, organisé comme `live` (`courses` public, `courses.internal`, `courses.web`). Dépendances autorisées : `identity` (CurrentUser, ParentLinks), `groups` (AccessPolicy, GroupDirectory), `files` (FileService, FileAccessRule), `shared`. Le module `notifications` dépend de l'événement public de `courses`, pas l'inverse.

### 3.1 Endpoints

**Prof (propriétaire du cours uniquement) :**

| Méthode | Chemin | Rôle |
|---|---|---|
| `POST` / `GET` | `/api/courses` | Créer / lister ses cours (`?archived=true|false`, défaut false) |
| `GET` / `PUT` | `/api/courses/{id}` | Détail (en-tête + plan complet avec états) / modifier l'en-tête |
| `DELETE` | `/api/courses/{id}` | Archiver |
| `POST` | `/api/courses/{id}/restore` | Désarchiver |
| `PUT` | `/api/courses/{id}/shares` | Remplacer la liste des groupes `{groupIds[]}` (groupes du prof, non archivés) |
| `PUT` | `/api/courses/{id}/order` | Réordonner en un appel : `[{chapterId, lessonIds[]}]` ordonné ; doit contenir exactement tous les chapitres et toutes les leçons du cours (sinon 400) |
| `POST` | `/api/courses/{id}/chapters` | Créer un chapitre (en fin) |
| `PUT` / `DELETE` | `/api/chapters/{id}` | Renommer / supprimer (avec ses leçons) |
| `POST` | `/api/chapters/{id}/lessons` | Créer une leçon (en fin, brouillon, blocs vides) |
| `GET` / `PUT` / `DELETE` | `/api/lessons/{id}` | Lire (édition) / enregistrer `{title, blocks, version}` / supprimer |
| `POST` | `/api/lessons/{id}/publish` | `{publishAt?}` ; `publishAt` absent ou passé = maintenant |
| `POST` | `/api/lessons/{id}/unpublish` | Repasse en brouillon (`notified_at` conservé : pas de renotification si republiée) |
| `GET` | `/api/groups/{groupId}/courses/progress` | Tableau élèves × leçons visibles des cours partagés avec ce groupe (prof du groupe) |

**Élève / parent :**

| Méthode | Chemin | Rôle |
|---|---|---|
| `GET` | `/api/me/courses` | Cours accessibles regroupés par groupe, avec progression (nb terminées / nb visibles) et prochaine leçon non terminée. Le parent passe `?studentId=` (enfant lié actif) |
| `GET` | `/api/courses/{id}/outline` | Plan limité aux leçons visibles, avec le statut de progression (`?studentId=` pour le parent) |
| `GET` | `/api/lessons/{id}/view` | Contenu d'une leçon visible + précédente/suivante. Pour un élève, le premier appel crée la progression `OPENED` |
| `POST` | `/api/lessons/{id}/complete` | Élève uniquement ; idempotent |

Le prof propriétaire peut aussi appeler `outline` et `view` (aperçu élève) : il voit alors aussi les brouillons, sans création de progression.

### 3.2 Contrôle d'accès

`CourseAccess` (interne) centralise les règles, refus par défaut :
- `canEdit(user, courseId)` : `course.teacherId == user.id`.
- `canRead(user, courseId)` : propriétaire, ou élève membre actif d'un groupe partagé (`AccessPolicy.isActiveMember`), ou parent ayant un lien `ACTIVE` vers un tel élève (`ParentLinks`).
- Une ressource inaccessible renvoie **404** (pas de 403) pour ne pas révéler son existence.
- `PUT /shares` vérifie que chaque groupe appartient au prof (`AccessPolicy.isOwner`).

### 3.3 Blocs

JSON : `{"v":1,"blocks":[{ "id": "<uuid>", "type": "...", ... }]}` (l'`id` de bloc est généré par le client, utilisé pour l'ordre et les clés Angular).

| Type | Champs |
|---|---|
| `text` | `doc` : document ProseMirror restreint. Nœuds : `paragraph`, `heading` (niveaux 2–3), `bulletList`, `orderedList`, `listItem`, `hardBreak`, `text`. Marques : `bold`, `italic`, `link` (`href` http/https uniquement). |
| `image` | `fileId`, `alt` (obligatoire, 1–300 caractères) |
| `video` | soit `fileId`, soit `youtubeId` (regex `^[A-Za-z0-9_-]{11}$`), `title?` |
| `pdf` | `fileId`, `title?` |
| `audio` | `fileId`, `title?` |
| `math` | `latex` (1–2000 caractères), `display` (bool) |
| `link` | `url` (http/https, ≤ 2000), `label` (1–200) |

`BlockValidator` (serveur) refuse avec `INVALID_BLOCKS` (détail : index et motif du premier bloc fautif) :
- type, nœud, marque ou attribut inconnu ;
- plus de 200 blocs ou JSON sérialisé > 256 Ko ;
- `fileId` qui n'appartient pas au prof ou dont le statut n'est pas `READY` (`FILE_NOT_READY`) ; type MIME incohérent avec le bloc (image/*, video/*, application/pdf, audio/*).

### 3.4 Enregistrement et concurrence

- `PUT /api/lessons/{id}` remplace titre et blocs en entier. Le corps porte `version` ; si elle diffère de la version en base → **409 `STALE_LESSON`**.
- Les blocs d'une leçon **publiée** peuvent être modifiés : la modification est visible immédiatement par les élèves, sans nouvelle notification.
- Limite de débit : 60 enregistrements de leçon par minute et par prof (429 `RATE_LIMITED`), avec le mécanisme existant du projet s'il y en a un, sinon un compteur en mémoire par utilisateur.

### 3.5 Publication et notifications

- **Publication immédiate :** `status = PUBLISHED`, `published_at = now()`, `publish_at = null`. Si `notified_at` est nul : `notified_at = now()` et publication de l'événement public `LessonPublished(lessonId, courseId, courseTitle, lessonTitle, groupIds)` dans la transaction (livraison après commit via l'Event Publication Registry).
- **Publication programmée :** `status = PUBLISHED`, `publish_at` futur. `LessonPublishScheduler` (`@Scheduled` chaque minute) sélectionne `status = PUBLISHED and notified_at is null and publish_at <= now()` avec `FOR UPDATE SKIP LOCKED`, renseigne `notified_at` et publie `LessonPublished` pour chacune.
- Un cours archivé ou sans partage ne génère pas d'événement (`notified_at` est quand même renseigné pour ne pas notifier plus tard).
- **Partage :** l'ajout d'un groupe par `PUT /shares` publie `CourseShared(courseId, courseTitle, groupId)` pour chaque groupe nouvellement ajouté, s'il existe au moins une leçon visible.
- **Module `notifications` :** deux nouveaux types non critiques dans `NotificationType` : `LESSON_PUBLISHED` (params : `courseTitle`, `lessonTitle` ; url `/courses/{courseId}/lessons/{lessonId}`) et `COURSE_SHARED` (params : `courseTitle` ; url `/courses/{courseId}`). Un listener (sur le modèle de `GroupNotificationListener`) notifie chaque membre actif des groupes concernés, une seule fois par élève même s'il est dans plusieurs groupes, plus ses parents liés actifs. Préférences de push et textes FR/AR (`PushTexts`) comme pour les autres types ; tag push `lesson:{lessonId}` / `course:{courseId}`.

### 3.6 Fichiers

- `CourseFileAccessRule implements FileAccessRule` : `canRead(user, fileId)` vrai si le fichier est la couverture d'un cours lisible, ou est référencé par un bloc d'une leçon que l'utilisateur peut voir (le propriétaire voit aussi ses brouillons). Une table d'index `lesson_file (lesson_id, file_id)` est maintenue à chaque enregistrement de leçon pour éviter de parcourir le JSON (ajoutée à V17, `on delete cascade`).
- **Quota (module `files`) :** à la création d'un ticket d'upload, si `octets utilisés par le prof + taille annoncée > storageMb` de son offre → `PLAN_LIMIT_REACHED`. Octets utilisés = somme des fichiers du propriétaire hors fichiers supprimés. S'applique à tous les fichiers (cours et séances live).
- **Tailles max par fichier :** 500 Mo pour `video/*`, 50 Mo pour le reste ; types acceptés pour les cours : `image/jpeg|png|webp|gif`, `video/mp4|webm`, `application/pdf`, `audio/mpeg|mp4|ogg|webm`.
- Les fichiers ne sont pas supprimés quand un bloc est retiré (pas de ramasse-miettes dans ce chantier).

### 3.7 Migration et contrat

- `V17__courses.sql` : tables du §2 + `lesson_file`.
- Contrat OpenAPI régénéré, types frontend régénérés (même procédure que les chantiers précédents).
- `ApplicationModules.verify()` doit rester vert (vérifié par le test Modulith existant si l'utilisateur l'autorise, sinon par relecture des dépendances).

## 4. Frontend : côté prof

### 4.1 Navigation et liste
- Nouvelle entrée « Cours » dans la navigation prof → `/teacher/courses`.
- Liste en cartes : couverture (ou pastille matière), titre, groupes partagés (pastilles de couleur du groupe), nombre de leçons publiées / total. Filtre Actifs / Archivés. Action principale « Nouveau cours » (dialogue : titre obligatoire, matière, niveau).
- État vide avec explication et bouton de création.

### 4.2 Page d'un cours (`/teacher/courses/:courseId`)
- En-tête : titre, description, matière, niveau, couverture (upload image) — édition en place ; « Partager avec des groupes » (feuille avec cases à cocher sur les groupes non archivés du prof) ; menu « Archiver / Restaurer ».
- Plan : chapitres repliables ; chaque leçon montre une pastille d'état : Brouillon / Programmée (date, heure `<bdi dir=ltr>`) / Publiée.
- Réorganisation : glisser-déposer CDK (chapitres entre eux, leçons dans et entre chapitres) **et** boutons « Monter / Descendre » accessibles au clavier et sur mobile ; un seul appel `PUT /order` après chaque déplacement, avec retour arrière visuel en cas d'échec.
- Ajouter un chapitre, ajouter une leçon (ouvre l'éditeur), renommer, supprimer (confirmation indiquant le nombre de leçons supprimées).

### 4.3 Éditeur de leçon (`/teacher/lessons/:lessonId/edit`)
- Titre de la leçon, puis pile de blocs. Entre deux blocs et en fin : « + Ajouter un bloc » (menu : Texte, Image, Vidéo, PDF, Audio, Formule, Lien). Sur chaque bloc : Monter, Descendre, Supprimer.
- **Texte :** TipTap avec barre restreinte (Titre 2/3, gras, italique, listes, lien) ; extensions limitées au schéma du §3.3 ; `dir="auto"` sur l'éditeur.
- **Médias :** upload via le module `files` (ticket → PUT signé → finalisation), barre de progression, message clair si quota atteint ou fichier trop gros ; image : champ texte alternatif obligatoire.
- **Vidéo YouTube :** le prof colle un lien (`youtube.com/watch?v=`, `youtu.be/`, `/shorts/`, `/embed/`), converti en identifiant ; lien non reconnu → message d'erreur.
- **Formule :** saisie LaTeX avec aperçu KaTeX en direct ; erreur de syntaxe affichée sous le champ.
- **Enregistrement automatique** 2 s après la dernière modification ; indicateur « Enregistrement… / Enregistré / Erreur – Réessayer » (`aria-live="polite"`). Garde de sortie (`canDeactivate` + `beforeunload`) si des modifications ne sont pas enregistrées. En cas de 409, dialogue « Cette leçon a été modifiée ailleurs » avec « Recharger » (perte des modifications locales, confirmée).
- **Aperçu élève :** bascule vers le lecteur (§5.2) avec les données en cours.
- **Publier :** feuille « Maintenant » / « Programmer » (date + heure, fuseau Africa/Tunis, date passée refusée). Désactivé (`aria-disabled`) tant qu'il reste des modifications non enregistrées. Pour une leçon publiée : « Repasser en brouillon ».
- TipTap n'est importé que par cette route (chunk paresseux).

### 4.4 Progression (page du groupe)
- Nouvel onglet « Cours » sur `/teacher/groups/:groupId` : pour chaque cours partagé, un vrai `<table>` élèves × leçons visibles (en-têtes `scope`, état « Ouverte / Terminée / — » en texte + icône, pas la couleur seule), défilement horizontal sur mobile avec première colonne figée.

## 5. Frontend : côté élève et parent

### 5.1 Liste (`/student/courses`)
- Nouvel onglet « Cours » dans la barre du bas élève.
- Cours regroupés par groupe (nom + couleur du groupe), carte avec barre de progression (`role="progressbar"`, valeur textuelle « 3 sur 8 leçons ») et action « Continuer » vers la prochaine leçon non terminée (ou « Revoir » si tout est terminé).

### 5.2 Lecteur (`/courses/:courseId/lessons/:lessonId`, et `/courses/:courseId` → redirige vers la prochaine leçon)
- Route accessible aux rôles élève, parent et prof (le serveur décide via §3.2).
- Mise en page de lecture mobile d'abord ; plan du cours dans un tiroir (CDK) avec l'état de chaque leçon.
- Rendu des blocs par des composants Angular dédiés, **sans `innerHTML`** : le document ProseMirror du bloc texte est parcouru récursivement en templates ; liens avec `rel="noopener noreferrer"` et `target="_blank"`.
- Image : `<img loading="lazy" alt>` ; vidéo fichier : `<video controls preload="metadata">` ; YouTube : `<iframe>` vers `https://www.youtube-nocookie.com/embed/{id}` (URL construite à partir de l'identifiant validé), `title` renseigné ; PDF : lien d'ouverture dans un nouvel onglet + téléchargement ; audio : `<audio controls>`.
- Formule : KaTeX chargé par `import()` uniquement si la leçon contient un bloc `math` ; options `trust: false`, `maxSize: 10`, `maxExpand: 100`, `throwOnError: false` ; sa sortie HTML est la seule insertion HTML autorisée (elle provient de KaTeX, pas du contenu).
- `dir="auto"` sur chaque bloc de texte.
- Bas de page : « Leçon précédente / suivante », bouton « J'ai terminé » (élève). Marquage automatique `COMPLETED` quand une sentinelle en fin de contenu devient visible (IntersectionObserver) après au moins 5 s sur la page.
- Parent : même lecteur en lecture seule (pas de bouton « J'ai terminé », aucune progression créée).

### 5.3 Parent
- Sur la fiche de chaque enfant (`/parent`), section « Cours » : liste issue de `GET /api/me/courses?studentId=` avec progression ; ouverture du lecteur.

### 5.4 Hors ligne
- `ngsw-config.json` : groupe de données `freshness` (réseau d'abord, repli sur le cache, délai 5 s) pour `/api/lessons/*/view` et `/api/courses/*/outline`, 50 entrées, 7 jours. Médias non mis en cache. Le bandeau hors ligne existant s'applique.

### 5.5 Budget
- Chargement initial : au plus +10 Ko par rapport à l'état courant (560,65 kB), budget 600 kB tenu. TipTap et KaTeX hors de l'initial.

## 6. Erreurs

| Code | HTTP | Message utilisateur (FR, traduit en AR) |
|---|---|---|
| `NOT_FOUND` | 404 | Page « introuvable » existante |
| `STALE_LESSON` | 409 | « Cette leçon a été modifiée ailleurs. Recharger ? » |
| `INVALID_BLOCKS` | 400 | « Un bloc n'est pas valide (bloc n° X : motif) » |
| `FILE_NOT_READY` | 400 | « Fichier encore en cours de traitement, réessayez dans un instant » |
| `PLAN_LIMIT_REACHED` | 402 (comme l'existant) | Message et procédure de passage en PRO existants |
| `RATE_LIMITED` | 429 | « Trop de requêtes, patientez un instant » |

Enregistrement automatique en échec réseau : brouillon conservé en mémoire, nouvelle tentative à 2 s, 5 s, 15 s puis bouton « Réessayer ».

## 7. i18n

Toutes les nouvelles chaînes en FR et AR (`fr.json` / `ar.json` aux clés identiques, pluriels `_one/_other` en FR et `_one/_two/_few/_many/_other` en AR via `pluralKey`). Types de notification `LESSON_PUBLISHED` et `COURSE_SHARED` ajoutés aux libellés de la cloche, des préférences et à `PushTexts`.

## 8. Contrat OpenAPI

Nouveaux endpoints du §3.1 documentés ; blocs typés comme objet JSON libre côté contrat (`additionalProperties`), avec des types TypeScript écrits à la main côté frontend pour les blocs (`lesson-blocks.ts`), alignés sur le §3.3.

## 9. Vérification manuelle (pas de tests automatiques)

1. Prof : créer un cours, deux chapitres, trois leçons ; réordonner (souris, clavier, mobile) ; recharger → ordre conservé.
2. Rédiger une leçon avec chaque type de bloc (texte FR et AR, image avec alt, vidéo MP4, YouTube, PDF, audio, formule, lien) ; enregistrement automatique visible ; quitter avec modifications → avertissement.
3. Ouvrir la même leçon dans deux onglets, modifier les deux → 409 et dialogue.
4. Publier maintenant → l'élève d'un groupe partagé reçoit la notification (cloche + push) et voit la leçon ; l'élève d'un groupe non partagé ne voit rien (404 sur l'URL directe).
5. Programmer dans 2 minutes → invisible avant, visible et notifiée une seule fois après.
6. Élève : ouvrir (OPENED), aller en bas (COMPLETED après 5 s), « Continuer » mène à la suivante ; progression visible dans l'onglet « Cours » du groupe côté prof.
7. Parent : voir la progression de l'enfant et lire une leçon sans la marquer.
8. Prof FREE : dépasser 1 Go (ou abaisser temporairement la limite) → `PLAN_LIMIT_REACHED` avec le message PRO.
9. Archiver le cours → disparaît côté élève ; restaurer → réapparaît avec la progression.
10. Interface en arabe : RTL correct, blocs FR affichés en LTR, contrastes et cibles conformes ; hors ligne : une leçon déjà ouverte se relit.

## 10. Critères de réussite

- Un prof publie une première leçon multimédia en moins de 10 minutes.
- Un élève atteint une nouvelle leçon depuis la notification en un tap.
- Aucune insertion de HTML provenant du contenu du prof.
- Budget initial frontend ≤ 600 kB ; compilation backend et build frontend verts.

## 11. Découpage en livraisons (pour le plan)

1. Backend : migration V17, entités, `CourseAccess`, CRUD cours/chapitres/leçons, ordre, partage.
2. Backend : `BlockValidator`, enregistrement avec version, `lesson_file`, `CourseFileAccessRule`, quota de stockage dans `files`.
3. Backend : publication, planificateur, événements, types de notification + listener + `PushTexts` ; endpoints élève/parent et progression ; OpenAPI régénéré.
4. Frontend : API générée, liste des cours et page d'un cours (plan, réorganisation, partage).
5. Frontend : éditeur de leçon (TipTap, blocs, uploads, enregistrement automatique, publication).
6. Frontend : lecteur (rendu des blocs, KaTeX paresseux, progression), liste élève, section parent, onglet progression du groupe, service worker, i18n.
7. Vérification finale (compilation, build, budget, greps de sécurité) et parcours manuels §9.
