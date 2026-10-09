# Plateforme e-learning freelance — Spec de design (MVP)

- **Date :** 2026-10-05
- **Statut :** en revue
- **Portée de ce document :** vision produit, architecture globale et périmètre du MVP (sous-projets 1 à 6). Chaque sous-projet recevra ensuite son propre plan d'implémentation détaillé.

---

## 1. Vision et objectifs

### 1.1 Problème
En Tunisie et au Maghreb, les cours particuliers et « études » (soutien scolaire en groupe) représentent un marché très important, mais les profs les organisent avec des outils dispersés : WhatsApp pour communiquer, papier pour les devoirs, Google Meet pour la visio, aucun suivi structuré pour les parents.

### 1.2 Produit
Une plateforme e-learning **commerciale**, PWA mobile-first, en **français et arabe (RTL)**, qui permet à un **prof freelance** de :
- créer son espace et ses groupes d'élèves (groupe ou individuel) ;
- inviter ses élèves par lien, QR code, code court ou e-mail ;
- publier des cours, des activités, et donner des séances en visioconférence intégrée ;
- motiver ses élèves (gamification) et informer les parents automatiquement.

### 1.3 Cible de lancement
- **Profs freelance** (B2C/prosumer) — cible d'acquisition principale.
- **Élèves de 6 à 18 ans** (primaire, collège, lycée, préparation au Bac).
- **Parents** de ces élèves.
- Les **écoles (B2B)** viendront plus tard ; l'architecture doit le permettre sans refonte.

### 1.4 Modèle économique
Abonnement SaaS payé par le prof, avec une offre **FREE** limitée et une offre **PRO**. Les élèves paient le prof **en dehors** de la plateforme. Au lancement, le passage en PRO est **activé manuellement par l'admin** après paiement (virement, D17…) ; le paiement en ligne automatique est un sous-projet ultérieur.

### 1.5 Critères de succès du MVP
1. Un prof crée son compte, son premier groupe et partage un lien d'invitation en **moins de 5 minutes**.
2. Un élève (ou son parent pour un enfant de moins de 15 ans) rejoint un groupe depuis un lien WhatsApp en **moins de 2 minutes** sur mobile.
3. Un parent voit, sans rien demander au prof : assiduité, devoirs, notes et progression de son enfant.
4. Une séance live de 60 min avec 15 élèves fonctionne sur une connexion mobile 4G moyenne.
5. L'interface est entièrement utilisable en français et en arabe.

---

## 2. Découpage en sous-projets

| # | Sous-projet | Dans le MVP |
|---|---|---|
| 1 | Socle : identité, rôles, profils, groupes, invitations, lien parent-enfant, i18n, CI | ✅ |
| 2 | Cours et ressources, fil du groupe | ✅ |
| 3 | Activités et évaluation | ✅ |
| 4 | Séances live (LiveKit) | ✅ |
| 5 | Gamification et social | ✅ |
| 6 | Espace parent et notifications | ✅ |
| 7 | Abonnements et paiement en ligne automatique (+ enregistrement des séances) | ❌ |
| 8 | IA : assistant prof, tuteur élève, rapport parent intelligent | ❌ |
| 9 | Vitrine publique du prof / marketplace | ❌ |
| 10 | B2B écoles : établissements, admin d'école, classes | ❌ |
| 11 | Application mobile native | ❌ |

Ordre d'implémentation : 1 → 2 → 3 → 4 → 5 → 6. Chaque sous-projet produit un livrable testable de bout en bout.

---

## 3. Architecture technique

### 3.1 Vue d'ensemble

```
                ┌──────────────────────────────────────────┐
  Mobile / Web  │  Angular PWA (FR/AR, RTL)                │
                │  Service Worker (hors ligne partiel,     │
                │  notifications push)                     │
                └───────┬───────────────┬──────────────────┘
                        │ OIDC (PKCE)   │ REST + WebSocket (JWT)
                ┌───────▼──────┐  ┌─────▼───────────────────────────┐
                │  Keycloak    │  │  Backend Spring Boot 3 (Java 21) │
                │  (identité)  │◄─┤  Monolithe modulaire             │
                └──────────────┘  │  (Spring Modulith)               │
                                  └──┬────────┬────────┬─────────────┘
                                     │        │        │
                               PostgreSQL  MinIO (S3)  LiveKit Server
```

### 3.2 Choix techniques

| Couche | Choix |
|---|---|
| Frontend | Angular (version stable courante), standalone components, signals, Tailwind CSS + Angular CDK, `@angular/pwa` |
| i18n | Transloco (FR, AR, changement de langue à chaud), bascule `dir="ltr"/"rtl"` ; contenu pédagogique saisi librement en FR ou AR |
| Backend | Java 21, Spring Boot 3, Spring Modulith, Spring Security (OAuth2 Resource Server), Spring Data JPA |
| Base de données | PostgreSQL, migrations Flyway |
| Identité | Keycloak (realm unique `elearn`), OIDC Authorization Code + PKCE |
| Fichiers | MinIO (compatible S3), upload/download par URL pré-signées |
| Visio | LiveKit (serveur auto-hébergé), SDK `livekit-client` côté Angular, SDK serveur Java pour les jetons |
| Temps réel | WebSocket STOMP (Spring) pour notifications, leaderboard live, quiz éclair |
| E-mails | SMTP transactionnel (fournisseur à choisir au déploiement), templates FR/AR |
| Push | Web Push (VAPID) via le Service Worker |
| Antivirus | ClamAV sur les fichiers uploadés |
| Déploiement | Docker Compose sur un VPS au lancement |
| Observabilité | Logs JSON structurés, Spring Actuator + Prometheus/Grafana, Sentry (front) |

### 3.3 Événements inter-modules
Pas de Kafka au MVP. Les modules communiquent par **événements applicatifs Spring Modulith**, persistés via l'**Event Publication Registry** (JDBC) pour garantir la livraison après redémarrage. Si un module est extrait plus tard en service séparé, ces événements pourront être externalisés vers Kafka sans changer le code métier.

### 3.4 Modules backend

Chaque module est un package de premier niveau avec une API publique (services + événements) ; les autres packages sont internes. Les frontières sont vérifiées par `ApplicationModules.verify()`.

| Module | Responsabilité | Événements publiés (exemples) |
|---|---|---|
| `identity` | Utilisateurs (miroir Keycloak), profils prof/élève/parent, comptes enfants, lien parent-enfant | `UserRegistered`, `ParentLinked` |
| `groups` | Groupes, adhésions, invitations, limites d'offre | `MemberJoined`, `MemberLeft` |
| `courses` | Cours, chapitres, leçons, ressources, partage, fil du groupe, progression de lecture | `LessonCompleted`, `ContentPublished` |
| `activities` | Activités, questions, tentatives, rendus, correction, notes | `ActivitySubmitted`, `ActivityGraded` |
| `live` | Séances, planning, jetons LiveKit, webhooks, présences, quiz éclair | `SessionScheduled`, `AttendanceRecorded` |
| `gamification` | XP, séries, badges, niveaux, avatar, leaderboard, défis, réactions | `BadgeEarned`, `LevelUp` |
| `parent` | Tableau de bord parent, alertes, bilan hebdomadaire | — |
| `messaging` | Messagerie parent ↔ prof | `MessageSent` |
| `notifications` | Push, e-mail, WebSocket, préférences de notification | — |
| `billing` | Offres FREE/PRO, activation manuelle, quotas | `PlanChanged` |
| `admin` | Back-office : utilisateurs, modération, signalements, stats, audit | — |
| `shared` | `AccessPolicy`, erreurs, utilitaires communs | — |

### 3.5 Structure des dépôts
Un **dépôt par composant**, regroupés localement sous `elearn/` :
```
elearn/
  elearn-backend/    Spring Boot (Maven) — publie le contrat OpenAPI
  elearn-frontend/   Angular PWA — génère ses types d'API depuis le contrat OpenAPI
  elearn-infra/      docker-compose, config Keycloak (realm export), LiveKit, MinIO,
                     environnement de dev local complet ; contient aussi docs/ (specs, plans)
```

Règles entre dépôts :
- **Contrat d'API** : le backend expose et publie sa spec OpenAPI (springdoc) à chaque release ; le frontend génère ses types TypeScript (`openapi-typescript`) à partir d'une version précise de ce contrat.
- **Versionnement** : SemVer sur le backend et le frontend ; les images Docker sont taguées par version ; `elearn-infra` référence les versions déployées.
- **CI indépendante** par dépôt.
- **Dev local** : `elearn-infra` démarre PostgreSQL, Keycloak, MinIO et LiveKit ; backend et frontend tournent depuis leur propre dépôt.

---

## 4. Identité, rôles et droits

### 4.1 Répartition Keycloak / application
- **Keycloak** gère : authentification, mots de passe, connexion Google, MFA, rôles globaux de realm `TEACHER`, `STUDENT`, `PARENT`, `PLATFORM_ADMIN`.
- **L'application** gère : toutes les relations et droits fins (propriété d'un groupe, adhésion, lien parent-enfant). Keycloak ne stocke aucune de ces relations.
- La table `app_user` a pour identifiant le `sub` Keycloak. Elle est créée au premier appel authentifié (provisioning à la volée) ou lors de la création d'un compte enfant.

Un même utilisateur peut cumuler plusieurs rôles (ex. un prof qui est aussi parent) ; l'interface propose alors un sélecteur d'espace.

### 4.2 Comptes enfants
- Un élève de **moins de 15 ans** n'a pas besoin d'e-mail.
- Le parent (ou le prof, avec validation du parent) crée le compte via l'application ; le backend le crée dans Keycloak par l'**Admin API** avec un identifiant généré (ex. `yasmine.b27`) et un **code PIN à 6 chiffres** (mot de passe Keycloak).
- Le parent peut réinitialiser le PIN, voir et gérer le compte de l'enfant.

### 4.3 Matrice des droits

| Rôle | Peut |
|---|---|
| Prof | Gérer ses groupes, contenus, activités, séances ; voir la progression des élèves de ses groupes ; écrire aux parents de ces élèves ; modérer le fil de ses groupes |
| Élève | Accéder aux groupes dont il est membre actif ; voir ses camarades de ces groupes (prénom, avatar, niveau, badges) ; envoyer des réactions prédéfinies ; commenter le fil du groupe |
| Parent | Voir toutes les données scolaires de ses enfants liés (statut `ACTIVE`) ; écrire aux profs de ses enfants ; gérer les comptes enfants qu'il a créés |
| Admin plateforme | Gérer tous les utilisateurs, la modération, les signalements, les offres, consulter les statistiques et le journal d'audit |

Toutes les vérifications passent par un composant unique `AccessPolicy` (ex. `canViewStudent(viewer, studentId)`, `canManageGroup(viewer, groupId)`). Refus par défaut.

---

## 5. Modèle de domaine

### 5.1 Entités principales

```
AppUser             id (= sub Keycloak), displayName, locale (fr|ar), avatarUrl, createdAt, status
TeacherProfile      userId, bio, subjects[], levels[], city, plan (FREE|PRO), planExpiresAt
StudentProfile      userId, schoolLevel, birthYear, managedByParent (bool), xp, level, avatarConfig
ParentProfile       userId, phone

ParentChildLink     parentId, studentId, status (PENDING|ACTIVE|REVOKED), consentAt, consentChannel

Group               id, teacherId, type (GROUP|INDIVIDUAL), name, subject, level, color, emoji,
                    requireApproval (bool), leaderboardVisible (bool), archived, schedule (récurrence)
GroupMembership     groupId, studentId, status (PENDING|ACTIVE|LEFT|REMOVED), joinedAt
Invitation          id, groupId, channel (LINK|EMAIL|CODE), token, shortCode, email?,
                    expiresAt, maxUses, usedCount, status (ACTIVE|REVOKED|EXPIRED)
```

Un élève peut appartenir à plusieurs groupes de plusieurs profs. Son tableau de bord agrège tous ses groupes.

Un groupe `INDIVIDUAL` n'accepte qu'un seul membre actif. Le champ `Group.schedule` est purement informatif (affiché sur la page du groupe, ex. « mardi 18h ») ; les séances réelles sont des `LiveSession` (§ 9).

Les entités des modules `courses`, `activities`, `live` et `gamification` sont décrites dans les sections 7 à 9.

### 5.2 Limites d'offre

| Limite | FREE | PRO |
|---|---|---|
| Groupes actifs | 2 | illimité |
| Élèves actifs (tous groupes) | 15 | illimité |
| Durée max d'une séance live | 40 min | illimitée |
| Stockage de fichiers | 1 Go | 20 Go |
| Statistiques détaillées par question | ❌ | ✅ |

Les valeurs sont configurables côté serveur. Une action qui dépasse une limite renvoie l'erreur `PLAN_LIMIT_REACHED` ; l'interface affiche un message clair et la procédure de passage en PRO.

---

## 6. Invitations et inscription

### 6.1 Côté prof
À la création d'un groupe, le prof obtient automatiquement :
- un **lien** `https://<domaine>/join/<token>` ;
- un **QR code** de ce lien ;
- un **code court** lisible (ex. `MATH-7K2P`) saisissable dans l'app ;
- la possibilité d'envoyer des **invitations e-mail** nominatives.

Il peut régénérer ou révoquer le lien, fixer une expiration et un nombre maximum d'utilisations.

### 6.2 Parcours de la personne invitée
1. Ouverture du lien → page publique du groupe (nom, prof, matière, niveau).
2. **Déjà connecté(e)** → bouton « Rejoindre » (en tant qu'élève, ou en tant que parent pour l'un de ses enfants).
3. **Pas de compte** → choix « Je suis élève » / « Je suis parent » :
   - **Élève de 15 ans ou plus** : inscription autonome (e-mail ou Google) ; adhésion immédiate ; proposition de lier un parent ensuite.
   - **Élève de moins de 15 ans** : l'élève saisit le téléphone ou l'e-mail d'un parent ; le parent reçoit une demande de consentement. L'adhésion et le compte ne deviennent actifs qu'après validation du parent.
   - **Parent** : inscription, ajout d'un ou plusieurs enfants (comptes avec PIN), puis inscription de l'enfant choisi au groupe.
4. Si le groupe a `requireApproval = true`, l'adhésion reste `PENDING` jusqu'à validation par le prof.

### 6.3 Lier un parent après coup
- L'élève génère un **code parent** (valable 48 h) depuis son profil, que le parent saisit ; ou
- Le prof envoie une invitation parent par élève.

---

## 7. Cours, ressources et fil du groupe

### 7.1 Entités
```
Course          id, teacherId, title, description, coverUrl, subject, level, language
Chapter         id, courseId, position, title
Lesson          id, chapterId, position, title, blocks (JSON ordonné), publishAt?
CourseShare     courseId, groupId? | studentId?, sharedAt
LessonProgress  lessonId, studentId, status (OPENED|COMPLETED), updatedAt
GroupPost       id, groupId, authorId, text, attachments[], pinned, createdAt
PostComment     id, postId, authorId, text, hidden (modération), createdAt
Report          id, reporterId, targetType, targetId, reason, status
```

### 7.2 Blocs de leçon
Texte riche, image, vidéo (upload ou YouTube), PDF, audio, formule KaTeX, lien, activité intégrée (référence vers une activité du module `activities`).

### 7.3 Règles
- Un cours appartient au prof et peut être partagé avec plusieurs groupes et/ou élèves individuels.
- Une leçon peut être programmée (`publishAt`) ; elle reste invisible aux élèves avant cette date.
- Une leçon est `COMPLETED` quand l'élève la marque terminée ou atteint la fin du contenu ; l'événement `LessonCompleted` est publié.
- Fil du groupe : le prof publie (texte, fichiers, photos) ; les élèves commentent ; le prof peut masquer un commentaire ; tout membre peut signaler un contenu à l'admin.

---

## 8. Activités et évaluation

### 8.1 Entités
```
Activity        id, teacherId, title, instructions, mode (PRACTICE|ASSESSMENT), kind (QUIZ|ASSIGNMENT),
                dueAt?, maxAttempts, timeLimitSec?, shuffle, maxScore
ActivityAssign  activityId, groupId? | studentId?, assignedAt
Question        id, activityId?, bankOwnerId?, type, prompt, data (JSON), points, explanation
Attempt         id, activityId, studentId, startedAt, submittedAt, score, answers (JSON), clientId
Submission      id, activityId, studentId, files[], text, audioUrl?, submittedAt, late (bool)
Grade           submissionId, score, comment, annotations (JSON), gradedBy, gradedAt
```

### 8.2 Types de questions (correction automatique)
QCM (choix unique/multiple), vrai/faux, texte à trous, association, remise en ordre, réponse numérique avec tolérance.

### 8.3 Devoirs (correction par le prof)
Rendu par photo(s) de copie, PDF, texte ou enregistrement audio. Le prof note, commente et peut **annoter l'image** (annotations stockées en JSON vectoriel superposé à l'image d'origine).

### 8.4 Règles
- `PRACTICE` : pas de note visible par le parent, tentatives illimitées par défaut.
- `ASSESSMENT` : note enregistrée, visible par le parent, nombre de tentatives limité.
- Un rendu après `dueAt` est accepté mais marqué `late`.
- Banque de questions réutilisable par prof.
- Vue résultats prof : taux de rendu, moyenne, distribution, questions les plus ratées (détail par question réservé à PRO).
- Événements : `ActivitySubmitted`, `ActivityGraded`.

### 8.5 Hors ligne
Une tentative de quiz démarrée hors ligne est stockée localement (IndexedDB) avec un `clientId` unique et synchronisée au retour du réseau. Le serveur déduplique par `clientId`. L'horodatage de soumission retenu est l'horodatage client, borné par l'heure de réception serveur.

---

## 9. Séances live

### 9.1 Entités
```
LiveSession     id, groupId, teacherId, title, startsAt, durationMin, recurrenceRule?, status
                (SCHEDULED|LIVE|ENDED|CANCELLED), livekitRoom
Attendance      sessionId, studentId, joinedAt, leftAt, totalSeconds, status (PRESENT|LATE|ABSENT)
FlashQuiz       id, sessionId, questionId, launchedAt, closedAt
FlashAnswer     flashQuizId, studentId, answer, correct, answeredAt
```

### 9.2 Fonctionnement
- Le prof planifie une séance ponctuelle ou récurrente liée à un groupe ; elle apparaît dans le calendrier de l'élève et du parent.
- Rappels push à J-1 et 15 min avant.
- Pour rejoindre, le client demande un **jeton LiveKit** au backend ; le backend vérifie via `AccessPolicy` que l'utilisateur est le prof ou un membre actif du groupe, et que la séance est dans sa fenêtre horaire (ouverture 10 min avant). Le prof reçoit les droits d'administration de la salle.
- Fonctions en séance : vidéo/audio, partage d'écran, tableau blanc partagé, chat, lever la main, mise en sourdine par le prof, quiz éclair (le prof lance une question ; réponses agrégées en temps réel par WebSocket).
- **Présences** : calculées à partir des webhooks LiveKit (`participant_joined` / `participant_left`). Règles par défaut : présent si ≥ 50 % de la durée, en retard si arrivée > 10 min après le début, absent sinon. Calcul définitif à la fin de la séance → `AttendanceRecorded`.
- Offre FREE : la salle est fermée automatiquement à 40 min (avertissement à 35 min).
- Connexion faible : simulcast et dynacast LiveKit ; bascule possible en mode audio seul.
- **Enregistrement des séances : hors MVP** (sous-projet 7).

---

## 10. Gamification et social

### 10.1 Entités
```
XpEvent         id, studentId, groupId?, source (LESSON|ACTIVITY|ATTENDANCE|ON_TIME|RETRY_IMPROVED|BONUS),
                sourceId, points, createdAt     (unique sur source + sourceId + studentId)
Streak          studentId, currentDays, bestDays, lastActiveDate, freezesLeftThisWeek
Badge           code, nameFr, nameAr, icon, rule (définie en code)
StudentBadge    studentId, badgeCode, earnedAt
AvatarItem      code, unlockLevel, slot
Reaction        fromStudentId, toStudentId, groupId, kind (CLAP|FIRE|STRONG), createdAt
GroupChallenge  id, teacherId, groupIds[], startsAt, endsAt, metric
```

### 10.2 Barème XP par défaut (configurable)
| Action | XP |
|---|---|
| Leçon terminée | 10 |
| Activité rendue | 20 |
| Rendue avant la date limite | +10 |
| Présence en séance | 30 |
| Score ≥ 80 % | +10 |
| Amélioration du score lors d'une nouvelle tentative | +5 |

L'XP est attribuée en réaction aux événements des autres modules. Idempotence garantie par la contrainte d'unicité sur `XpEvent`.

### 10.3 Règles
- **Série** : un jour compte si l'élève réalise au moins une action rapportant de l'XP ; un « joker » par semaine préserve la série.
- **Badges** : règles codées (ex. `EARLY_BIRD`, `TEN_ON_TIME`, `PERFECT_SCORE`, `COMEBACK`).
- **Niveaux** : seuils d'XP cumulée ; chaque niveau débloque des accessoires d'avatar.
- **Leaderboard** : par groupe, sur l'**XP gagnée dans la semaine** (lundi 00:00 → dimanche 23:59, fuseau Africa/Tunis). Mis à jour en temps réel par WebSocket.
- **Primaire** (niveau scolaire ≤ 6e année) : pas de rang individuel affiché ; affichage d'un objectif collectif du groupe et du top 3.
- Le prof peut masquer le leaderboard d'un groupe (`leaderboardVisible`).
- **Défis entre groupes** d'un même prof, sur une période donnée.
- **Social** : l'élève voit ses camarades de groupe et peut leur envoyer des réactions prédéfinies (limitées à 10 par jour). **Aucune messagerie libre entre élèves.**

---

## 11. Espace parent et notifications

### 11.1 Tableau de bord par enfant
Assiduité, progression par groupe/matière, devoirs à venir et en retard, notes et commentaires du prof, prochaines séances, badges récents. Sélecteur d'enfant pour les parents de plusieurs enfants.

### 11.2 Alertes
| Déclencheur | Canal |
|---|---|
| Devoir non rendu à la date limite | push |
| Absence à une séance | push |
| Note d'évaluation publiée | push |
| Moyenne des 3 dernières évaluations en baisse de plus de 15 points par rapport aux 3 précédentes | push + e-mail |
| Nouveau message du prof | push |

Le parent peut désactiver chaque type d'alerte.

### 11.3 Bilan hebdomadaire
Généré chaque dimanche à 18:00 (Africa/Tunis) par enfant : XP de la semaine, présences, devoirs rendus/manquants, notes, commentaires. Envoi par push et e-mail, avec un lien de partage WhatsApp.

### 11.4 Messagerie parent ↔ prof
Conversations 1-1 entre un parent et un prof d'un de ses enfants. C'est la seule messagerie privée de la plateforme. Texte et pièces jointes ; signalement possible à l'admin.

---

## 12. Administration (admin plateforme)
- Recherche et gestion des utilisateurs (suspendre, réactiver, réinitialiser l'accès).
- Gestion des offres : activer/prolonger/arrêter le PRO d'un prof (avec référence de paiement saisie manuellement).
- File de modération : signalements de contenus et de messages.
- Statistiques : profs actifs, élèves actifs, groupes, séances, conversion FREE → PRO.
- Journal d'audit de toutes les actions admin.

---

## 13. Sécurité et protection des mineurs
- OIDC + PKCE ; backend en resource server JWT ; MFA obligatoire pour `PLATFORM_ADMIN`, optionnelle pour les profs.
- Contrôle d'accès centralisé (`AccessPolicy`), refus par défaut.
- Consentement parental tracé pour les moins de 15 ans (date, canal, parent).
- Minimisation des données des élèves ; aucune donnée d'un élève visible en dehors de ses groupes, de ses parents liés et de l'admin.
- Conformité à la loi tunisienne n° 2004-63 (INPDP) ; pratiques alignées sur le RGPD (droit d'accès, de suppression, export).
- Fichiers : URL pré-signées à courte durée, contrôle du type MIME et de la taille, scan ClamAV avant mise à disposition.
- Limitation de débit : connexion, création d'invitations, utilisation de codes, réactions.
- Journal d'audit des actions sensibles.

---

## 14. Gestion des erreurs
- Réponses d'erreur API au format **RFC 7807** (`ProblemDetail`) avec un champ `code` métier stable (ex. `INVITATION_EXPIRED`, `INVITATION_EXHAUSTED`, `PLAN_LIMIT_REACHED`, `NOT_GROUP_MEMBER`, `SESSION_NOT_OPEN`), traduit côté Angular.
- Interface : messages clairs en FR/AR, jamais de trace technique.
- PWA hors ligne : les leçons déjà consultées restent lisibles ; les tentatives de quiz sont synchronisées au retour du réseau (§ 8.5).
- Visio : reconnexion automatique ; message si la séance n'est pas encore ouverte ou est terminée.
- Échecs d'envoi d'e-mail/push : réessais avec backoff via l'Event Publication Registry ; pas de blocage de l'action d'origine.

---

## 15. Stratégie de tests
- **TDD** sur les règles métier des modules.
- **Backend** :
  - tests unitaires des règles (calcul XP, présences, quotas, expiration d'invitation…) ;
  - `ApplicationModules.verify()` et `@ApplicationModuleTest` pour les frontières de modules ;
  - tests d'intégration avec **Testcontainers** (PostgreSQL, Keycloak, MinIO) ;
  - **matrice de tests d'autorisation** couvrant chaque rôle × chaque ressource (ex. « un parent ne voit pas un enfant non lié », « un élève ne voit pas un groupe dont il n'est pas membre »).
- **Frontend** : tests unitaires des composants et services ; tests **Playwright** des parcours critiques en FR et AR :
  1. inscription prof → création de groupe → copie du lien ;
  2. lien d'invitation → inscription élève ≥ 15 ans → groupe rejoint ;
  3. lien d'invitation → élève < 15 ans → consentement parent → groupe rejoint ;
  4. réalisation d'un quiz → note → visible côté parent ;
  5. rejoindre une séance live (avec LiveKit de test).
- **CI** : chaque dépôt a son pipeline (build, tests, lint) à chaque push ; le frontend vérifie que son client généré correspond à la version du contrat OpenAPI référencée.

---

## 16. Hors périmètre du MVP
- Paiement en ligne automatique des abonnements et enregistrement des séances (sous-projet 7).
- Toutes les fonctionnalités d'IA (sous-projet 8).
- Vitrine publique des profs / marketplace, avis (sous-projet 9).
- Écoles, admin d'école, classes institutionnelles (sous-projet 10).
- Application mobile native (sous-projet 11).
- Mode révision en duo entre élèves.
- Messagerie libre entre élèves (exclue par choix de sécurité, non prévue).
