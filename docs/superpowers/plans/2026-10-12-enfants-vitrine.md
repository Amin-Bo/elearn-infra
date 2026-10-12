# Suppression d'un enfant, vitrine du prof et annuaire des profs : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Permettre à un parent de supprimer définitivement le compte enfant qu'il a créé (ou de retirer de son espace un enfant inscrit seul), donner à chaque prof une vitrine façon CV qu'il publie lui-même, et offrir aux comptes connectés un annuaire `/profs` dont les contacts ne sont jamais transmis à un élève mineur.

**Architecture:**
- **Suppression (identity → tous les modules) :** `DELETE /api/parent/children/{studentId}` décide côté serveur entre suppression (compte géré créé par ce parent) et déliaison (lien `REVOKED`). La suppression publie `identity.ChildAccountDeleted` dans la transaction qui efface liens, codes, profil et `app_user`, et inscrit le `sub` dans `deleted_account` (le provisionnement refuse alors de recréer l'utilisateur : 401). Des écouteurs `@ApplicationModuleListener` effacent ensuite les données de l'élève dans `groups`, `live`, `courses`, `notifications`, et suppriment le compte Keycloak ; `groups` publie `MemberAccountDeleted` pour que le prof soit notifié.
- **Vitrine et annuaire (identity) :** tables `teacher_showcase`, `showcase_diploma`, `showcase_experience` (V20) ; `ShowcaseService` (édition, publication, lecture filtrée selon le lecteur, annuaire en JDBC) ; service public `TeacherShowcases` pour `groups` (lien « Voir la vitrine ») et `admin` (masquage).
- **Frontend :** feuille de confirmation partagée par `/parent` et l'étape « Mes enfants » ; éditeur « Ma vitrine » (`/teacher/showcase`, garde `unsavedChanges`) ; annuaire `/profs` et page `/profs/:teacherId` (contacts WhatsApp / Appeler / E-mail, ou encart « Demande à ton parent »), tous en chunks paresseux.

**Tech Stack:** Java 21, Spring Boot 3.5.6, Spring Modulith 1.4.3 (événements JDBC, `IncompleteEventPublications`), Flyway (V19, V20), springdoc 2.8.13, Keycloak admin client ; Angular 21 zoneless + signals, formulaires réactifs, CDK Dialog (`SheetService`), Transloco FR/AR, Tailwind 4, lucide-angular.

**Spec:** `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-12-enfants-vitrine-design.md` (autorité). Règles frontend : §0 de `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-refonte-ux-design.md`.

**Vérifications déjà faites pendant la rédaction** (copies jetables des dépôts dans un dossier temporaire, aucun fichier des dépôts réels modifié, aucune écriture git) :
- les six tâches de code ont été **rejouées une à une** sur une copie vierge ; après chacune : `./mvnw -q compile`, `./mvnw -q test-compile`, export OpenAPI (contexte Spring démarré sur un PostgreSQL Testcontainers jetable : Flyway V19 et V20 appliquées, validation Hibernate des entités) et `npx ng build` ; l'état final rejoué est identique, octet pour octet, au code reproduit ci-dessous ;
- tailles `Initial total` mesurées : **568,54 kB** (départ, tâches 1 et 2) → 568,57 kB (tâche 3) → 568,57 kB (tâche 4) → **569,24 kB** (tâche 5) → **571,14 kB** (tâche 6) ;
- un test d'intégration **jetable**, écrit puis supprimé dans la copie (rien n'est livré, conformément à la consigne), a confirmé : suppression complète d'un compte enfant (adhésions, notification `MEMBER_ACCOUNT_DELETED` du prof, utilisateur Keycloak, 401 du jeton résiduel, aucune publication d'événement restante), refus d'un autre parent (404), déliaison puis nouvelle liaison par code d'un élève à deux parents, vitrine (validation, `SHOWCASE_INCOMPLETE`, publication, contacts visibles pour un parent et un élève majeur, **absents de la réponse** pour un enfant de 9 ans et un élève de 16 ans, 404 non publiée ou masquée, annuaire filtré, jokers `%` `_` échappés, 429 à la 61ᵉ recherche) ;
- `ModularityTests` lancé dans la copie seulement : aucun cycle entre modules.

## Écarts à la spec et décisions

Constatés en lisant le code réel ou pendant la vérification jetable ; chaque point retient la solution la plus simple compatible avec l'existant.

1. **Pas de colonne `student_profile.created_by_parent_id` :** l'information existe déjà. Le parent qui crée un compte enfant reçoit un lien `consent_channel = PARENT_CREATED` (page `/parent`) ou `EMAIL` (consentement avec création, `ConsentService.approve`), et un compte géré ne peut pas produire de code parent (`ParentCodeService.generateFor`), donc aucun autre parent ne peut s'y lier par ce canal. Règle unique, côté serveur : `canDeleteAccount = managedByParent && ParentLinks.canManageAccount(parent, élève)` (la règle qui protège déjà la réinitialisation du PIN). Tout autre lien → déliaison.
2. **Deux migrations, V19 et V20, au lieu d'une V19 unique :** V19 (`deleted_account`, tâche 1) et V20 (vitrine, tâche 4). Chaque tâche backend reste livrable seule, et une migration déjà appliquée ne doit plus changer (somme de contrôle Flyway).
3. **Notification du prof par un nouvel événement `groups.MemberAccountDeleted` et un nouveau type `MEMBER_ACCOUNT_DELETED`**, et non `MemberRemoved` : l'écouteur existant de `MemberRemoved` prévient l'élève et ses parents, pas le prof, et le nom de l'élève n'est plus lisible quand l'écouteur s'exécute (compte supprimé). L'événement porte donc le nom du groupe et le nom affiché. Seules les adhésions `ACTIVE` de groupes non archivés produisent une notification ; type non critique, proposé au prof dans ses réglages push.
4. **Adhésions supprimées directement**, sans passage par `REMOVED` : l'état intermédiaire, dans la même transaction, ne serait visible par personne. Les demandes en attente (`PENDING`) et les consentements approuvés pour l'élève (`consent_request.student_id`) sont supprimés aussi.
5. **Flux calendrier :** `calendar_feed` appartient au module `live` (et non `notifications`) ; il est effacé par l'écouteur de `live`. Les jetons LiveKit ne sont pas stockés ; « participations » = `attendance_span`.
6. **Nouvel essai de la suppression Keycloak :** Spring Modulith ne republie les publications incomplètes qu'au redémarrage (`republish-outstanding-events-on-restart`). `DeletedAccountMaintenance` resoumet donc toutes les 15 minutes les publications `ChildAccountDeleted` incomplètes depuis plus de 15 minutes (`IncompleteEventPublications`), et purge chaque heure les lignes `deleted_account` de plus de 30 jours. Comme `NotificationPurge`, ces tâches ne tournent que si le planificateur de `live` est actif (`elearn.live.scheduler.enabled`, vrai par défaut).
7. **`spring.modulith.events.completion-mode: delete`** et nettoyage des publications déjà terminées (V19) : sinon le registre conserve indéfiniment la charge utile JSON des événements (prénom de l'enfant, e-mails de consentement). Effet global assumé : une publication terminée est supprimée, quel que soit l'événement (aucun code ne les relit). Les notifications d'**autres** utilisateurs qui citent le prénom (prof, parent) ne portent pas l'identifiant de l'élève : elles suivent la purge existante à 90 jours. La notification « compte supprimé » du prof cite le prénom, comme le demande la spec.
8. **Déliaison puis nouvelle liaison :** `parent_child_link` est unique par (parent, élève). `ParentLinks.link` réactive la ligne `REVOKED` au lieu d'en insérer une seconde (sinon erreur 500 au moment où le parent « se relie plus tard avec un nouveau code »).
9. **`ChildSummary.canDeleteAccount`** (nouveau champ) : le frontend choisit « Supprimer le compte » ou « Retirer de mon espace » selon la règle serveur, pas seulement selon `managedByParent`. `ParentChildrenService.summary` prend désormais `(parentId, studentId)`.
10. **Publication : « photo ou titre » lu comme une alternative** (au moins l'un des deux), comme « la présentation (about ou bio) ». Codes renvoyés dans `missing` : `photoOrHeadline`, `subjects`, `about`. `ShowcaseView.missing` donne cette liste à tout moment (bandeau de l'éditeur) ; `SHOWCASE_INCOMPLETE` la renvoie dans la propriété `missing` du `ProblemDetail`.
11. **Lecteur sans rôle autorisé** (élève sans profil élève, compte sans rôle) : traité comme un mineur (`visible = false`, `reason = MINOR`), par prudence. Un élève qui est aussi parent ou prof voit les contacts.
12. **Prof suspendu :** sa vitrine renvoie 404 et n'apparaît pas dans l'annuaire.
13. **Filtres de l'annuaire :** les matières du profil sont du texte libre, saisi en FR ou en AR (puces traduites de l'assistant). Le filtre matière est donc un « contient » insensible à la casse ; les suggestions (`datalist`) sont les puces dans la langue affichée. `q` cherche dans le nom, le titre et les matières ; jokers `%` et `_` échappés ; pagination bornée à 50 pages de 20 (pas d'export) ; `level` inconnu → 400 `VALIDATION_FAILED`.
14. **Limite de débit :** aucun mécanisme générique dans le projet. `DirectoryRateLimiter` reprend `courses.internal.SaveRateLimiter` (60 recherches par minute et par utilisateur, en mémoire, par instance), seulement sur `GET /api/teachers`.
15. **Masquage admin :** `AdminTeacherView.showcaseStatus` (`NONE`, `DRAFT`, `PUBLISHED`, `HIDDEN`) ; bouton affiché seulement si une vitrine existe (sinon 404 `NOT_FOUND`) ; actions tracées dans le journal admin existant (`HIDE_SHOWCASE`, `UNHIDE_SHOWCASE`). Une vitrine masquée n'offre au prof ni « Publier » ni « Retirer » (texte explicatif).
16. **Matières, niveaux, ville :** aucune page ne permet de les modifier après l'assistant (l'étape « profil » crée le compte). Le lien « modifier » de la spec ouvre donc une zone repliable dans l'en-tête de « Ma vitrine », enregistrée par `PUT /api/me/teacher-profile` (existant) au même clic « Enregistrer », avec la photo (`app-avatar-picker` du chantier précédent). « Publier » reste désactivé tant que des modifications ne sont pas enregistrées.
17. **Page de groupe côté élève :** elle n'existe pas. Le lien « Voir la vitrine de {prof} » est sur la carte du groupe dans « Mes groupes », et sur chaque groupe de la fiche enfant (`/parent`). D'où `GroupView.teacherShowcasePublished`.
18. **Accès à `/profs` :** tout compte inscrit (`authGuard`, `onboardedGuard`) ; entrée « Trouver un prof » dans la navigation des parents et des élèves ; élève sur mobile : carte « Trouver un prof » dans « Mes groupes », et la barre du bas reste affichée sur `/profs`. Pages communes : tutoiement si le compte est **seulement** élève (`informalReader`), vouvoiement sinon.
19. **Bug existant corrigé (tâche 2) :** `PushTexts.derived` appelait `Map.of(...).get(null)` pour toute notification sans paramètre `status`, d'où une `NullPointerException` (« Could not build push payload ») : aucun Web Push ne partait, sauf « présence enregistrée ». Correctif d'une ligne, nécessaire pour que le push « compte supprimé » parte ; constaté pendant la vérification jetable.
20. **Tests existants :** ni lancés ni modifiés (consigne). `test-compile` passe : aucun test n'appelle les signatures modifiées.
21. **§0.7 de la refonte UX (« Pas de git ») et commits du plan précédent :** remplacés par la consigne actuelle, aucune écriture git ; chaque tâche se termine par un point de contrôle.
22. **Keycloak :** aucun changement de configuration ; seule l'API d'administration existante (`deleteUser`) est appelée.

## Global Constraints

- **Git : AUCUNE écriture.**
  - Ni `add`, ni `commit`, ni `push`, ni changement de branche : l'utilisateur commite lui-même. Lecture seule autorisée (`git -C <dépôt> branch --show-current`, `git -C <dépôt> status --short`, `git -C <dépôt> diff`).
  - Les trois dépôts sont sur `feature/espaces-utilisateurs` ; le vérifier au début de chaque tâche.
  - Chaque tâche se termine par un **« Point de contrôle »** qui liste les fichiers créés ou modifiés, par dépôt.
  - Ne jamais toucher aux fichiers non commités de l'utilisateur dans `elearn-infra` : `prod/make-realm.py`, `prod/.env.example`, `prod/docker-compose.mailpit.yml`, `.idea/`. Ce chantier ne modifie aucun fichier d'`elearn-infra` en dehors de ce plan.
- **Aucun test automatique** (consigne utilisateur) : on n'écrit aucun test, on n'en lance aucun (ni unitaire, ni intégration, ni e2e, ni `ModularityTests`), aucune étape TDD ; les tests existants ne sont ni modifiés ni supprimés. `./mvnw -q test -Dtest=OpenApiExportTest` est lancé **uniquement comme outil de génération** du contrat OpenAPI (tâches 1, 2 et 4 ; Docker Desktop doit tourner pour Testcontainers, aucune commande Docker de notre part).
- **Vérification de fin de tâche :**
  - backend : `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile`, plus `./mvnw -q test-compile` (signatures publiques modifiées : `ChildSummary`, `ParentChildrenService.summary`, `AdminTeacherView`, `GroupView`, `ErrorCode`, `NotificationType`) ;
  - frontend : `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build` — budget initial `600kB` ; départ **568,54 kB** ; attendu 568,57 kB (tâche 3), 569,24 kB (tâche 5), **571,14 kB** (tâche 6) ; plafond du chantier **575 kB** ;
  - puis la relecture, les `grep`, les `curl` (si le backend tourne) et le parcours manuel indiqués dans la tâche.
- **Docker :** n'arrêter ni redémarrer aucun conteneur existant (`elearn-postgres-1`, `elearn-keycloak-1`…). Lecture SQL autorisée par `docker exec elearn-postgres-1 psql …` (commande dans le conteneur, sans l'arrêter). Les conteneurs jetables (Testcontainers de l'export OpenAPI) sont autorisés.
- **npm :** uniquement via `npx -y npm@11.21.0 …` ; binaires du projet par `npx ng …`. Aucune nouvelle dépendance.
- **Dépôts :** `/Users/amine/Desktop/elearn/elearn-backend`, `/Users/amine/Desktop/elearn/elearn-frontend` (`/Users/amine/Desktop/elearn/elearn-infra` : ce plan seulement).
- **Migrations :** `V19__identity_deleted_account.sql` (tâche 1), `V20__identity_teacher_showcase.sql` (tâche 4) ; ne pas toucher V1 à V18. Aucune clé étrangère vers une table d'un autre module.
- **Modulith :** l'événement public `ChildAccountDeleted` et le service `TeacherShowcases` vivent dans le paquet racine `tn.elearn.identity` ; `groups`, `live`, `courses`, `notifications`, `admin` dépendent d'`identity` (déjà le cas) ; `notifications` dépend de `groups` (déjà le cas, `MemberAccountDeleted`) ; `identity` ne dépend d'aucun module métier. Écouteurs inter-modules : `@ApplicationModuleListener` (asynchrones, après commit, transaction propre, idempotents).
- **Erreurs :** `ProblemDetail.code` = nom de `tn.elearn.shared.ErrorCode` ; un seul nouveau code : `SHOWCASE_INCOMPLETE` (400, propriété `missing`). Champ invalide côté service : `VALIDATION_FAILED` avec la propriété `field` (comme `PhoneNumbers`).
- **Contrat OpenAPI :** propriétés `required` (customizer existant), champ pouvant valoir `null` annoté `@Schema(nullable = true)` ; operationId = nom de méthode, sans suffixe `_1` ; régénération : `OpenApiExportTest` (backend), `npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types` (frontend), alias dans `src/app/core/api/api.types.ts`.
- **Sécurité et vie privée :**
  - aucun contact de prof dans une réponse destinée à un élève mineur (filtrage dans `ShowcaseService.read`, pas à l'affichage) ; l'annuaire (`TeacherCard`) ne contient jamais de contact ;
  - textes saisis rendus par interpolation Angular (jamais `innerHTML`) ; liens `wa.me` / `tel:` construits seulement à partir de `+216XXXXXXXX` validé ; `mailto:` à partir d'un e-mail validé par le serveur ;
  - suppression : définitive, confirmée par la saisie du prénom, tracée par `log.info` avec les seuls identifiants.
- **Frontend (§0 refonte) :**
  - **Existant à conserver :** tous les `data-testid` et toutes les clés i18n existants ;
  - **Textes :** aucun texte en dur ; tout dans `public/i18n/fr.json` ET `ar.json` (mêmes clés, pluriels par `pluralKey`) ; **vouvoiement pour les profs et les parents, tutoiement pour les élèves, en FR comme en AR** (AR formel au pluriel : « احفظوا », « فضائكم » ; AR élève au singulier : « اطلب », « ابحث ») ;
  - **RTL :** utilitaires logiques uniquement (`ps/pe/ms/me/start/end/text-start/border-s`) ; icônes directionnelles `back` / `fwd` / `chev` ; années, téléphones et compteurs dans `<bdi dir="ltr">` ou champs `dir="ltr"` ; texte saisi en `dir="auto"` ;
  - **Accessibilité :** contraste AA ; cibles ≥ 44 px (`min-h-11`, `size-11`, `appBtn size="sm"`) ; erreurs liées par `aria-describedby` (`app-form-field`) ; `role="alert"` sur les erreurs ; listes réordonnables au clavier (boutons Monter / Descendre, focus qui suit l'élément, annonce `aria-live`) ; titre focalisé à l'arrivée (`appFocusOnInit`) ;
  - **Mise en page :** une seule action noire (`appBtn` sans `variant`) par écran ; composants `shared/ui` ;
  - **Stockage navigateur :** aucun nouveau.

## Review Focus

Aucun test automatique : chaque cas est vérifié par relecture, `grep`, `curl` (backend lancé) ou parcours manuel, dans la tâche indiquée.

1. **Aucun contact renvoyé à un élève mineur.** Cas visés : compte enfant (9 ans), élève inscrit seul de 16 ans, élève sans profil, élève de 19 ans, parent, prof, admin, élève qui est aussi parent ; annuaire et page vitrine ; contacts masqués par le prof (`show* = false`). Attendu : pour un mineur, `contact = {"visible":false,"reason":"MINOR","whatsapp":null,"phone":null,"email":null}` et **aucune** trace du numéro ou de l'e-mail dans le corps de la réponse ; pour les autres, seulement les canaux affichés ; `TeacherCard` sans aucun champ de contact.
   → relecture de `ShowcaseService.read` / `mayContact` / `contact` (tâche 4, étape 9) ; `curl` + `grep -c` de la tâche 4, étape 13 ; parcours §7.6 (tâche 7).
2. **Un second parent ne peut pas supprimer l'enfant.** Cas visés : parent lié par code à un élève inscrit seul (deux parents) ; parent non lié ; compte géré interrogé par un autre parent ; double clic ; même parent qui se relie après un retrait. Attendu : `UNLINKED` (compte et groupes intacts), 404 `NOT_FOUND` pour un enfant non lié ou déjà retiré, `canDeleteAccount = false` pour tout lien par code, nouvelle liaison possible (ligne réactivée, pas d'erreur 500).
   → relecture de `ParentLinks.link` (tâche 1, étape 4) et de `ParentChildrenService.remove` / `canDeleteAccount` (tâche 1, étape 5) ; `curl` de la tâche 1, étape 10 ; parcours §7.2 (tâche 7).
3. **Effacement complet des données de l'enfant dans chaque module.** Tables visées : `app_user`, `student_profile`, `parent_child_link` (tous parents), `parent_code`, `group_membership` (tous statuts), `consent_request`, `lesson_progress`, `attendance`, `attendance_span`, `absence_notice`, `calendar_feed`, `notification`, `notification_pref`, `push_subscription`, `event_publication`, compte Keycloak. Attendu : 0 ligne pour l'élève partout, 1 ligne `deleted_account`, notification `MEMBER_ACCOUNT_DELETED` du prof ; écouteurs idempotents (rejoués sans effet).
   → requête SQL de comptage de la tâche 2, étape 9 ; relecture des cinq écouteurs (tâche 2, étape 8) ; parcours §7.1 (tâche 7).
4. **Jeton résiduel d'un compte supprimé.** Cas visés : jeton d'accès encore valide après la suppression (5 min de vie), application ouverte dans un autre onglet, suppression Keycloak en échec (Keycloak arrêté par l'utilisateur, pas par nous). Attendu : 401 `UNAUTHENTICATED` sur toute requête, aucune ligne `app_user` recréée, la publication `ChildAccountDeleted` reste incomplète puis est resoumise (15 min) ; après 30 jours, la ligne `deleted_account` est purgée.
   → relecture de `UserProvisioner.provision` et `DeletedAccountMaintenance` (tâche 1, étapes 6 et 7) ; `curl` 401 + `psql` de la tâche 1, étape 10.
5. **Vitrine non publiée ou masquée → 404.** Cas visés : brouillon lu par un parent, vitrine masquée par l'admin (lecture directe et annuaire), prof suspendu, identifiant inconnu, prof qui lit sa propre vitrine non publiée (aperçu autorisé). Attendu : 404 `NOT_FOUND` et absence de l'annuaire ; 200 avec `preview: true` pour le prof lui-même ; frontend : écran « Vitrine indisponible » avec lien vers l'annuaire.
   → relecture de `ShowcaseService.read` et de `ShowcaseDirectory.search` (`published and not hidden_by_admin and status = 'ACTIVE'`) (tâche 4) ; `curl` de la tâche 4, étape 13 ; parcours §7.7 (tâche 7).

---

## Structure des fichiers

```
elearn-backend/
  src/main/resources/db/migration/V19__identity_deleted_account.sql     deleted_account + nettoyage event_publication     (T1)
  src/main/resources/db/migration/V20__identity_teacher_showcase.sql    teacher_showcase, showcase_diploma, showcase_experience (T4)
  src/main/resources/application.yml                                    completion-mode: delete                           (T1)
  src/main/java/tn/elearn/
    identity/ChildAccountDeleted.java                                   événement public                                  (T1)
    identity/ParentLinks.java                                           link() réactive un lien REVOKED                   (T1)
    identity/internal/ParentChildLink.java, ParentChildLinkRepository.java, ParentCodeRepository.java    revoke/reactivate, suppressions (T1)
    identity/internal/ParentChildrenService.java                        remove(), summary(parentId, studentId)            (T1)
    identity/internal/DeletedAccount.java, DeletedAccountRepository.java, ChildRemovalOutcome.java        (T1)
    identity/internal/UserProvisioner.java                              refus d'un sub supprimé (401)                     (T1)
    identity/internal/KeycloakChildAccountCleanup.java                  écouteur : suppression Keycloak                   (T1)
    identity/internal/DeletedAccountMaintenance.java                    purge 30 j, nouvel essai 15 min                   (T1)
    identity/web/ParentChildrenController.java, ParentLinkController.java, ChildSummary.java, RemoveChildResult.java   (T1)
    groups/MemberAccountDeleted.java, groups/internal/GroupsChildAccountCleanup.java                      (T2)
    groups/internal/MembershipRepository.java, ConsentRequestRepository.java                             (T2)
    courses/internal/CourseTables.java, CoursesChildAccountCleanup.java                                  (T2)
    live/internal/LiveChildAccountCleanup.java                                                           (T2)
    notifications/inbox/NotificationType.java, notifications/internal/PushTexts.java,
    notifications/internal/GroupNotificationListener.java, NotificationsChildAccountCleanup.java          (T2)
    identity/TeachingMode.java, ShowcaseStatus.java, TeacherShowcases.java                               (T4)
    identity/internal/TeacherShowcase.java, ShowcaseDiploma.java, ShowcaseExperience.java, TeacherShowcaseRepository.java (T4)
    identity/internal/ShowcaseService.java, ShowcaseDirectory.java, DirectoryRateLimiter.java, PhoneNumbers.java          (T4)
    identity/web/ShowcaseController.java, TeacherDirectoryController.java, UpdateShowcaseRequest.java, ShowcaseView.java,
      ShowcaseDiplomaItem.java, ShowcaseExperienceItem.java, PublicShowcaseView.java, ShowcaseContact.java,
      TeacherCard.java, TeacherDirectoryPage.java                                                       (T4)
    shared/ErrorCode.java                                               SHOWCASE_INCOMPLETE                               (T4)
    admin/web/AdminTeachersController.java, AdminTeacherView.java       hide / unhide, showcaseStatus                     (T4)
    groups/web/GroupView.java, groups/internal/GroupViews.java          teacherShowcasePublished                          (T4)
  openapi/openapi.json                                                  régénéré                                          (T1, T2, T4)

elearn-frontend/
  api/openapi.json, src/app/core/api/schema.d.ts                        régénérés                                         (T1, T2, T4)
  src/app/core/api/api.types.ts                                         RemoveChildResult (T1) ; alias vitrine (T4)
  src/app/features/parent/child-create-form.component.ts                canDeleteAccount                                  (T1)
  src/app/features/parent/parent.api.ts, child-remove-sheet.component.ts, children.page.ts      (T3 ; lien vitrine T6)
  src/app/features/onboarding/parent-children-step.component.ts                                                         (T3)
  src/app/core/notifications/notification-text.ts, notification-prefs.component.ts                                      (T3)
  src/app/features/showcase/showcase.api.ts, showcase-form.ts, showcase-editor.page.ts                                   (T5)
  src/app/features/teacher/groups-list.page.ts, features/admin/admin.api.ts, features/admin/teachers.page.ts             (T5)
  src/app/features/showcase/directory.page.ts, showcase.page.ts, features/student/my-groups.page.ts                      (T6)
  src/app/app.routes.ts, src/app/app.ts, src/app/shared/ui/icon.component.ts                                    (T5, T6)
  public/i18n/fr.json, ar.json                                                                                (T3, T5, T6)
```

---

# Livraison 1 : suppression d'un enfant

## Task 1: Backend — `DELETE /api/parent/children/{studentId}`, événement `ChildAccountDeleted`, `deleted_account`, suppression Keycloak après commit, OpenAPI et types

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V19__identity_deleted_account.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/ChildAccountDeleted.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/internal/DeletedAccount.java`, `DeletedAccountRepository.java`, `ChildRemovalOutcome.java`, `KeycloakChildAccountCleanup.java`, `DeletedAccountMaintenance.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/web/RemoveChildResult.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/ParentLinks.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/internal/ParentChildLink.java`, `ParentChildLinkRepository.java`, `ParentCodeRepository.java`, `ParentChildrenService.java` (réécrit), `UserProvisioner.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/web/ChildSummary.java`, `ParentChildrenController.java`, `ParentLinkController.java`
- Modify: `elearn-backend/src/main/resources/application.yml`
- Modify (régénérés) : `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`, `elearn-frontend/src/app/features/parent/child-create-form.component.ts`

**Interfaces:**
- Consumes (existant) :
  - `CurrentUserProvider.get() : CurrentUser`, `CurrentUser.id()`, `CurrentUser.requireRole(Role)` ;
  - `ParentLinks.canManageAccount(String parentId, String studentId) : boolean` (lien `ACTIVE` par `PARENT_CREATED` ou `EMAIL`) ;
  - `KeycloakAdminGateway.deleteUser(String userId)` (404 ignoré) ;
  - `ApplicationEventPublisher.publishEvent(Object)` ; `org.springframework.modulith.events.ApplicationModuleListener` ; `org.springframework.modulith.events.IncompleteEventPublications.resubmitIncompletePublications(Predicate<EventPublication>)` ;
  - `StudentProfile.isManagedByParent()`, `StudentProfile.getUserId()`, `AppUser.getDisplayName()`, `LinkStatus.ACTIVE|REVOKED`.
- Produces :
  - SQL : table `deleted_account(sub varchar(64) pk, deleted_at timestamptz not null)` + index `idx_deleted_account_deleted_at` ;
  - événement public `tn.elearn.identity.ChildAccountDeleted(String studentId, String parentId, String displayName)` (consommé par la tâche 2) ;
  - `ParentChildrenService.remove(String parentId, String studentId) : ChildRemovalOutcome` ; `ParentChildrenService.summary(String parentId, String studentId) : ChildSummary` (remplace `summary(String)`) ;
  - `enum ChildRemovalOutcome { DELETED, UNLINKED }` ; `record RemoveChildResult(ChildRemovalOutcome outcome)` ;
  - `ChildSummary(studentId, displayName, schoolLevel, birthYear, managedByParent, username?, canDeleteAccount: boolean)` ;
  - `ParentChildLink.revoke()`, `ParentChildLink.reactivate(ConsentChannel, Instant)` ; `ParentChildLinkRepository.findByParentIdAndStudentId(String, String) : Optional<ParentChildLink>`, `ParentChildLinkRepository.deleteByStudentId(String) : int` ; `ParentCodeRepository.deleteByStudentId(String) : int` ; `DeletedAccountRepository.deleteDeletedBefore(Instant) : int` ;
  - endpoint :

    | Méthode | Chemin | operationId | Corps | Réponse |
    |---|---|---|---|---|
    | `DELETE` | `/api/parent/children/{studentId}` | `removeChild` | — | `RemoveChildResult` (`{ "outcome": "DELETED" \| "UNLINKED" }`) ; 404 `NOT_FOUND` si l'enfant n'est pas lié `ACTIVE` à ce parent ; 403 `FORBIDDEN` sans rôle PARENT |

  - alias TypeScript (tâche 3) : `RemoveChildResult` ; `ChildSummary.canDeleteAccount: boolean`.

- [ ] **Step 1: Branche et état des dépôts (lecture seule)**

```bash
for r in elearn-backend elearn-frontend elearn-infra; do git -C /Users/amine/Desktop/elearn/$r branch --show-current; done
git -C /Users/amine/Desktop/elearn/elearn-backend status --short
git -C /Users/amine/Desktop/elearn/elearn-frontend status --short
```

Expected : trois fois `feature/espaces-utilisateurs` ; noter les fichiers déjà modifiés par l'utilisateur pour ne pas les mélanger au point de contrôle. Si une autre branche est affichée : s'arrêter et le signaler (ne jamais changer de branche).

- [ ] **Step 2: Migration V19**

Créer `src/main/resources/db/migration/V19__identity_deleted_account.sql` :

```sql
-- Comptes enfants supprimés par leur parent (spec 2026-10-12 §2.3) : un jeton encore valide d'un compte supprimé ne doit
-- pas recréer d'utilisateur au provisionnement (401). Lignes purgées après 30 jours (DeletedAccountMaintenance).
create table deleted_account (
    sub        varchar(64) primary key,
    deleted_at timestamptz not null
);

create index idx_deleted_account_deleted_at on deleted_account (deleted_at);

-- Les publications d'événements terminées sont désormais supprimées (spring.modulith.events.completion-mode=delete) :
-- on retire celles déjà terminées, dont certaines portent des prénoms d'élèves. Table créée par Spring Modulith, absente
-- d'une base neuve au moment où Flyway s'exécute.
do $$
begin
    if to_regclass('event_publication') is not null then
        delete from event_publication where completion_date is not null;
    end if;
end $$;
```

- [ ] **Step 3: Événement, marqueur de compte supprimé, résultat**

`src/main/java/tn/elearn/identity/ChildAccountDeleted.java` :

```java
package tn.elearn.identity;

/**
 * Un parent a supprimé le compte enfant qu'il avait créé (spec 2026-10-12 §2.1). Publié dans la transaction qui
 * supprime le compte applicatif ; chaque module efface ensuite les données de l'élève (écouteurs Modulith, après commit).
 * displayName sert seulement au texte de la notification envoyée aux profs ; la publication est supprimée une fois
 * terminée (spring.modulith.events.completion-mode=delete).
 */
public record ChildAccountDeleted(String studentId, String parentId, String displayName) {}
```

`src/main/java/tn/elearn/identity/internal/DeletedAccount.java` :

```java
package tn.elearn.identity.internal;

import jakarta.persistence.*;
import java.time.Instant;

/** Sub Keycloak d'un compte supprimé : le provisionnement refuse de le recréer (jeton résiduel → 401). */
@Entity
@Table(name = "deleted_account")
public class DeletedAccount {

    @Id
    private String sub;

    @Column(name = "deleted_at", nullable = false)
    private Instant deletedAt;

    protected DeletedAccount() {}

    public DeletedAccount(String sub, Instant deletedAt) {
        this.sub = sub;
        this.deletedAt = deletedAt;
    }

    public String getSub() { return sub; }
    public Instant getDeletedAt() { return deletedAt; }
}
```

`src/main/java/tn/elearn/identity/internal/DeletedAccountRepository.java` :

```java
package tn.elearn.identity.internal;

import java.time.Instant;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;

public interface DeletedAccountRepository extends JpaRepository<DeletedAccount, String> {

    @Modifying(clearAutomatically = true, flushAutomatically = true)
    @Query("delete from DeletedAccount d where d.deletedAt < :cutoff")
    int deleteDeletedBefore(Instant cutoff);
}
```

`src/main/java/tn/elearn/identity/internal/ChildRemovalOutcome.java` :

```java
package tn.elearn.identity.internal;

/** Résultat de DELETE /api/parent/children/{studentId} : compte supprimé, ou simple déliaison. */
public enum ChildRemovalOutcome { DELETED, UNLINKED }
```

`src/main/java/tn/elearn/identity/web/RemoveChildResult.java` :

```java
package tn.elearn.identity.web;

import tn.elearn.identity.internal.ChildRemovalOutcome;

public record RemoveChildResult(ChildRemovalOutcome outcome) {}
```

- [ ] **Step 4: Liens parent–enfant : retrait, réactivation, suppressions en bloc**

```diff
--- a/src/main/java/tn/elearn/identity/internal/ParentChildLink.java
+++ b/src/main/java/tn/elearn/identity/internal/ParentChildLink.java
@@ -52,4 +52,14 @@
     public LinkStatus getStatus() { return status; }
     public Instant getCreatedAt() { return createdAt; }
     public ConsentChannel getConsentChannel() { return consentChannel; }
+
+    /** Le parent retire de son espace un enfant inscrit seul (le compte de l'élève reste intact). */
+    public void revoke() { this.status = LinkStatus.REVOKED; }
+
+    /** Nouveau lien après un retrait : la ligne (unique par parent et élève) est réutilisée. */
+    public void reactivate(ConsentChannel channel, Instant now) {
+        this.status = LinkStatus.ACTIVE;
+        this.consentChannel = channel;
+        this.consentAt = now;
+    }
 }
```

```diff
--- a/src/main/java/tn/elearn/identity/internal/ParentChildLinkRepository.java
+++ b/src/main/java/tn/elearn/identity/internal/ParentChildLinkRepository.java
@@ -2,13 +2,17 @@
 
 import java.util.Collection;
 import java.util.List;
+import java.util.Optional;
 import java.util.UUID;
 import org.springframework.data.jpa.repository.JpaRepository;
+import org.springframework.data.jpa.repository.Modifying;
 import org.springframework.data.jpa.repository.Query;
 import tn.elearn.identity.ConsentChannel;
 
 public interface ParentChildLinkRepository extends JpaRepository<ParentChildLink, UUID> {
 
+    Optional<ParentChildLink> findByParentIdAndStudentId(String parentId, String studentId);
+
     boolean existsByParentIdAndStudentIdAndStatus(String parentId, String studentId, LinkStatus status);
 
     boolean existsByParentIdAndStudentIdAndStatusAndConsentChannelIn(String parentId, String studentId, LinkStatus status,
@@ -23,4 +27,9 @@
     /** Une ligne [studentId, nombre de liens] par élève ayant au moins un lien du statut donné. */
     @Query("select l.studentId, count(l) from ParentChildLink l where l.studentId in :studentIds and l.status = :status group by l.studentId")
     List<Object[]> countByStudentIds(Collection<String> studentIds, LinkStatus status);
+
+    /** Tous les liens de l'élève, quel que soit le parent ou le statut (suppression du compte enfant). */
+    @Modifying(flushAutomatically = true, clearAutomatically = true)
+    @Query("delete from ParentChildLink l where l.studentId = :studentId")
+    int deleteByStudentId(String studentId);
 }
```

```diff
--- a/src/main/java/tn/elearn/identity/internal/ParentCodeRepository.java
+++ b/src/main/java/tn/elearn/identity/internal/ParentCodeRepository.java
@@ -1,5 +1,12 @@
 package tn.elearn.identity.internal;
 
 import org.springframework.data.jpa.repository.JpaRepository;
+import org.springframework.data.jpa.repository.Modifying;
+import org.springframework.data.jpa.repository.Query;
 
-public interface ParentCodeRepository extends JpaRepository<ParentCodeEntity, String> {}
+public interface ParentCodeRepository extends JpaRepository<ParentCodeEntity, String> {
+
+    @Modifying(flushAutomatically = true, clearAutomatically = true)
+    @Query("delete from ParentCodeEntity c where c.studentId = :studentId")
+    int deleteByStudentId(String studentId);
+}
```

`ParentLinks.link` réutilise la ligne retirée (contrainte unique `(parent_id, student_id)`, écart 8) :

```diff
--- a/src/main/java/tn/elearn/identity/ParentLinks.java
+++ b/src/main/java/tn/elearn/identity/ParentLinks.java
@@ -69,6 +69,9 @@
         if (parentId.equals(studentId)) throw new BusinessException(ErrorCode.FORBIDDEN, "Cannot link to yourself");
         if (isActiveParentOf(parentId, studentId)) throw new BusinessException(ErrorCode.ALREADY_LINKED);
         if (activeParentCount(studentId) >= MAX_PARENTS) throw new BusinessException(ErrorCode.MAX_PARENTS_REACHED);
-        links.save(ParentChildLink.active(parentId, studentId, channel, clock.instant()));
+        // un lien retiré (REVOKED) est réactivé : la paire (parent, élève) est unique en base
+        links.findByParentIdAndStudentId(parentId, studentId).ifPresentOrElse(
+                revoked -> revoked.reactivate(channel, clock.instant()),
+                () -> links.save(ParentChildLink.active(parentId, studentId, channel, clock.instant())));
     }
 }
```

- [ ] **Step 5: Service : suppression ou déliaison, résumé par parent**

Remplacer tout le contenu de `src/main/java/tn/elearn/identity/internal/ParentChildrenService.java` :

```java
package tn.elearn.identity.internal;

import java.time.Clock;
import java.util.List;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.ChildAccountDeleted;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.web.ChildSummary;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

@Service
@Transactional(readOnly = true)
public class ParentChildrenService {

    private static final Logger log = LoggerFactory.getLogger(ParentChildrenService.class);

    private final ParentLinks parentLinks;
    private final AppUserRepository users;
    private final StudentProfileRepository students;
    private final ParentChildLinkRepository links;
    private final ParentCodeRepository codes;
    private final DeletedAccountRepository deletedAccounts;
    private final ApplicationEventPublisher events;
    private final Clock clock;

    ParentChildrenService(ParentLinks parentLinks, AppUserRepository users, StudentProfileRepository students,
                          ParentChildLinkRepository links, ParentCodeRepository codes, DeletedAccountRepository deletedAccounts,
                          ApplicationEventPublisher events, Clock clock) {
        this.parentLinks = parentLinks;
        this.users = users;
        this.students = students;
        this.links = links;
        this.codes = codes;
        this.deletedAccounts = deletedAccounts;
        this.events = events;
        this.clock = clock;
    }

    public List<ChildSummary> childrenOf(String parentId) {
        return parentLinks.activeChildrenOf(parentId).stream()
                .map(studentId -> summary(parentId, studentId))
                .toList();
    }

    public ChildSummary summary(String parentId, String studentId) {
        AppUser user = users.findById(studentId).orElseThrow();
        StudentProfile profile = students.findById(studentId).orElseThrow();
        return new ChildSummary(studentId, user.getDisplayName(), profile.getSchoolLevel().name(),
                profile.getBirthYear(), profile.isManagedByParent(), profile.getUsername(), canDeleteAccount(parentId, profile));
    }

    /**
     * Compte géré créé par ce parent → suppression définitive (événement ChildAccountDeleted, effacement par module et
     * suppression Keycloak après commit) ; sinon → déliaison (lien REVOKED, compte intact, élève non notifié).
     * Enfant non lié (ou lien déjà retiré) : NOT_FOUND.
     */
    @Transactional
    public ChildRemovalOutcome remove(String parentId, String studentId) {
        ParentChildLink link = links.findByParentIdAndStudentId(parentId, studentId)
                .filter(l -> l.getStatus() == LinkStatus.ACTIVE)
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        StudentProfile profile = students.findById(studentId).orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        if (!canDeleteAccount(parentId, profile)) {
            link.revoke();
            log.info("Child {} unlinked by parent {}", studentId, parentId);
            return ChildRemovalOutcome.UNLINKED;
        }
        AppUser user = users.findById(studentId).orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        events.publishEvent(new ChildAccountDeleted(studentId, parentId, user.getDisplayName()));
        links.deleteByStudentId(studentId);
        codes.deleteByStudentId(studentId);
        students.delete(profile);
        users.delete(user);
        deletedAccounts.save(new DeletedAccount(studentId, clock.instant()));
        log.info("Child account {} deleted by parent {}", studentId, parentId);
        return ChildRemovalOutcome.DELETED;
    }

    /**
     * Seul le parent qui a créé le compte peut le supprimer : compte géré par un parent et lien obtenu par création
     * (PARENT_CREATED) ou par consentement e-mail avec création (EMAIL). Un lien par code (second parent) ne permet que le retrait.
     */
    private boolean canDeleteAccount(String parentId, StudentProfile profile) {
        return profile.isManagedByParent() && parentLinks.canManageAccount(parentId, profile.getUserId());
    }
}
```

Relecture (Review Focus 2) : `remove` cherche le lien **de ce parent** (`findByParentIdAndStudentId`) au statut `ACTIVE`, sinon 404 ; la suppression n'a lieu que si `canDeleteAccount` (compte géré **et** lien `PARENT_CREATED`/`EMAIL` de ce parent) ; sinon seul **son** lien passe à `REVOKED`. L'événement est publié avant les suppressions, dans la même transaction (`@Transactional` sur la méthode, la classe étant `readOnly`). Les deux suppressions en bloc vident le contexte de persistance : `students.delete` / `users.delete` reçoivent des entités détachées, que `SimpleJpaRepository.delete` fusionne avant suppression (vérifié dans la copie).

DTO et contrôleurs :

```diff
--- a/src/main/java/tn/elearn/identity/web/ChildSummary.java
+++ b/src/main/java/tn/elearn/identity/web/ChildSummary.java
@@ -8,4 +8,6 @@
         String schoolLevel,
         int birthYear,
         boolean managedByParent,
-        @Schema(nullable = true) String username) {}
+        @Schema(nullable = true) String username,
+        @Schema(description = "Vrai si ce parent a créé le compte : il peut le supprimer ; sinon il peut seulement retirer l'enfant de son espace")
+        boolean canDeleteAccount) {}
```

```diff
--- a/src/main/java/tn/elearn/identity/web/ParentChildrenController.java
+++ b/src/main/java/tn/elearn/identity/web/ParentChildrenController.java
@@ -37,6 +37,17 @@
         return children.childrenOf(parent.id());
     }
 
+    /**
+     * Compte créé par ce parent : suppression définitive du compte et de ses données ; sinon l'enfant est seulement retiré
+     * de l'espace du parent (spec 2026-10-12 §2). Enfant non lié : 404.
+     */
+    @DeleteMapping("/{studentId}")
+    RemoveChildResult removeChild(@PathVariable String studentId) {
+        CurrentUser parent = currentUser.get();
+        parent.requireRole(Role.PARENT);
+        return new RemoveChildResult(children.remove(parent.id(), studentId));
+    }
+
     @PostMapping("/{studentId}/reset-pin")
     ChildCredentials resetChildPin(@PathVariable String studentId) {
         CurrentUser parent = currentUser.get();
```

```diff
--- a/src/main/java/tn/elearn/identity/web/ParentLinkController.java
+++ b/src/main/java/tn/elearn/identity/web/ParentLinkController.java
@@ -27,6 +27,6 @@
         CurrentUser parent = currentUser.get();
         parent.requireRole(Role.PARENT);
         String studentId = parentCodes.redeem(parent.id(), request.code());
-        return children.summary(studentId);
+        return children.summary(parent.id(), studentId);
     }
 }
```

- [ ] **Step 6: Provisionnement : un sub supprimé ne recrée pas d'utilisateur**

```diff
--- a/src/main/java/tn/elearn/identity/internal/UserProvisioner.java
+++ b/src/main/java/tn/elearn/identity/internal/UserProvisioner.java
@@ -5,6 +5,8 @@
 import org.springframework.stereotype.Component;
 import org.springframework.transaction.annotation.Propagation;
 import org.springframework.transaction.annotation.Transactional;
+import tn.elearn.shared.BusinessException;
+import tn.elearn.shared.ErrorCode;
 
 /**
  * Crée l'utilisateur local au premier appel authentifié (miroir du compte Keycloak), puis recopie l'e-mail et le claim
@@ -15,15 +17,21 @@
 public class UserProvisioner {
 
     private final AppUserRepository users;
+    private final DeletedAccountRepository deletedAccounts;
     private final Clock clock;
 
-    UserProvisioner(AppUserRepository users, Clock clock) {
+    UserProvisioner(AppUserRepository users, DeletedAccountRepository deletedAccounts, Clock clock) {
         this.users = users;
+        this.deletedAccounts = deletedAccounts;
         this.clock = clock;
     }
 
+    /** Jeton résiduel d'un compte supprimé (sub dans deleted_account) : UNAUTHENTICATED, aucun utilisateur recréé. */
     @Transactional(propagation = Propagation.REQUIRES_NEW)
     public AppUser provision(Jwt jwt) {
+        if (deletedAccounts.existsById(jwt.getSubject())) {
+            throw new BusinessException(ErrorCode.UNAUTHENTICATED, "Account deleted");
+        }
         String email = email(jwt);
         releaseEmail(email, jwt.getSubject());
         return users.saveAndFlush(new AppUser(jwt.getSubject(), displayName(jwt), email, emailVerified(jwt), locale(jwt), clock.instant()));
```

`CurrentUserProvider` n'appelle `provision` que si `app_user` n'a pas la ligne : un jeton résiduel aboutit donc à 401 `UNAUTHENTICATED` (Review Focus 4). `provisionSafely` n'attrape que `DataIntegrityViolationException` : la `BusinessException` remonte telle quelle.

- [ ] **Step 7: Suppression Keycloak après commit, maintenance, publications terminées supprimées**

`src/main/java/tn/elearn/identity/internal/KeycloakChildAccountCleanup.java` :

```java
package tn.elearn.identity.internal;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.identity.ChildAccountDeleted;
import tn.elearn.identity.KeycloakAdminGateway;

/**
 * Supprime le compte Keycloak après la suppression du compte applicatif (écouteur Modulith : après commit, asynchrone).
 * Un échec (Keycloak indisponible) laisse la publication incomplète : elle est resoumise par DeletedAccountMaintenance
 * et au redémarrage. En attendant, la connexion échoue proprement (deleted_account → 401). deleteUser ignore un 404.
 */
@Component
class KeycloakChildAccountCleanup {

    private static final Logger log = LoggerFactory.getLogger(KeycloakChildAccountCleanup.class);

    private final KeycloakAdminGateway keycloak;

    KeycloakChildAccountCleanup(KeycloakAdminGateway keycloak) {
        this.keycloak = keycloak;
    }

    @ApplicationModuleListener
    void on(ChildAccountDeleted event) {
        try {
            keycloak.deleteUser(event.studentId());
        } catch (RuntimeException e) {
            log.warn("Keycloak deletion of child account {} failed, will be retried: {}", event.studentId(), e.toString());
            throw e;
        }
    }
}
```

`src/main/java/tn/elearn/identity/internal/DeletedAccountMaintenance.java` :

```java
package tn.elearn.identity.internal;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.modulith.events.IncompleteEventPublications;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.ChildAccountDeleted;

/**
 * Toutes les heures : purge des comptes supprimés depuis plus de 30 jours (un jeton Keycloak ne vit pas aussi longtemps) ;
 * toutes les 15 minutes : nouvel essai des effacements de compte enfant restés en échec depuis plus de 15 minutes (Keycloak indisponible,
 * base momentanément inaccessible). S'appuie sur le @EnableScheduling de LiveSchedulingConfig.
 */
@Component
class DeletedAccountMaintenance {

    static final Duration RETENTION = Duration.ofDays(30);
    static final Duration RETRY_AFTER = Duration.ofMinutes(15);
    private static final Logger log = LoggerFactory.getLogger(DeletedAccountMaintenance.class);

    private final DeletedAccountRepository deletedAccounts;
    private final IncompleteEventPublications incomplete;
    private final Clock clock;

    DeletedAccountMaintenance(DeletedAccountRepository deletedAccounts, IncompleteEventPublications incomplete, Clock clock) {
        this.deletedAccounts = deletedAccounts;
        this.incomplete = incomplete;
        this.clock = clock;
    }

    @Scheduled(cron = "0 15 * * * *", zone = "Africa/Tunis")
    @Transactional
    public void purge() {
        int purged = deletedAccounts.deleteDeletedBefore(clock.instant().minus(RETENTION));
        if (purged > 0) log.info("Purged {} deleted-account markers", purged);
    }

    @Scheduled(cron = "0 */15 * * * *", zone = "Africa/Tunis")
    public void retryChildAccountCleanups() {
        Instant before = clock.instant().minus(RETRY_AFTER);
        incomplete.resubmitIncompletePublications(p ->
                p.getEvent() instanceof ChildAccountDeleted && p.getPublicationDate().isBefore(before));
    }
}
```

`src/main/resources/application.yml` (écart 7) :

```diff
--- a/src/main/resources/application.yml
+++ b/src/main/resources/application.yml
@@ -25,6 +25,8 @@
         schema-initialization:
           enabled: true
       republish-outstanding-events-on-restart: true
+      # une publication terminée est supprimée (les événements portent des prénoms d'élèves : spec 2026-10-12 §4)
+      completion-mode: delete
 
 springdoc:
   writer-with-order-by-keys: true
```

- [ ] **Step 8: Compilation et dépendances**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
grep -rn "children.summary(studentId)" src/main/java                                # vide : plus aucun appel à l'ancienne signature
grep -rn "tn.elearn.groups\|tn.elearn.live\|tn.elearn.courses\|tn.elearn.notifications" src/main/java/tn/elearn/identity   # vide
```

Expected : aucune sortie de Maven (code 0), greps vides.

- [ ] **Step 9: Contrat OpenAPI et types frontend**

Prérequis : Docker Desktop tourne (Testcontainers) ; aucune commande Docker de notre part.

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest`
Expected : succès ; `openapi/openapi.json` réécrit. Contrôles :

```bash
cd /Users/amine/Desktop/elearn/elearn-backend
python3 -c "
import json;d=json.load(open('openapi/openapi.json'));s=d['components']['schemas']
print(d['paths']['/api/parent/children/{studentId}']['delete']['operationId'])
print(s['RemoveChildResult']['properties']['outcome']['enum'], 'canDeleteAccount' in s['ChildSummary']['required'])"
grep -o '"operationId" : "[A-Za-z_0-9]*_[0-9]"' openapi/openapi.json      # vide
```

Attendu : `removeChild`, puis `['DELETED', 'UNLINKED'] True`.

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types`
Expected : `src/app/core/api/schema.d.ts` contient `RemoveChildResult` et `canDeleteAccount: boolean`.

Alias et seul site qui construit un `ChildSummary` à la main :

```diff
--- a/src/app/core/api/api.types.ts
+++ b/src/app/core/api/api.types.ts
@@ -13,6 +13,7 @@
 export type ChildSummary = Schemas['ChildSummary'];
 export type ChildCredentials = Schemas['ChildCredentials'];
 export type CreateChildRequest = Schemas['CreateChildRequest'];
+export type RemoveChildResult = Schemas['RemoveChildResult'];
 export type ParentCodeView = Schemas['ParentCodeView'];
 export type ParentCode = Schemas['ParentCode'];
 export type PlanInfo = Schemas['PlanInfo'];
```

```diff
--- a/src/app/features/parent/child-create-form.component.ts
+++ b/src/app/features/parent/child-create-form.component.ts
@@ -100,7 +100,7 @@
         next: (credentials) =>
           this.created.emit({
             credentials,
-            child: { studentId: credentials.studentId, displayName: credentials.displayName, schoolLevel, birthYear, managedByParent: true, username: credentials.username },
+            child: { studentId: credentials.studentId, displayName: credentials.displayName, schoolLevel, birthYear, managedByParent: true, username: credentials.username, canDeleteAccount: true },
           }),
         error: (err) => this.error.set(errorCode(err)),
       });
```

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected : build réussi, `Initial total` **568,54 kB** (types seulement).

- [ ] **Step 10: Vérification manuelle (`curl`) — Review Focus 2 et 4**

Backend lancé (`./mvnw spring-boot:run` : Flyway applique V19), `API=http://localhost:8080`. Jetons copiés depuis l'onglet Réseau du navigateur (en-tête `Authorization`), comptes du Keycloak de dev :
- `$P` : parent ; `$P2` : autre parent ;
- `$K` : jeton d'un **compte enfant créé par `$P`** (se connecter avec l'identifiant et le PIN affichés), `$KID` : son identifiant (`studentId` de `GET /api/parent/children`) ;
- `$S` : élève inscrit seul, lié à `$P` **et** à `$P2` par deux codes parent (`/student/parent-code`), `$SID` : son identifiant.

```bash
API=http://localhost:8080
PSQL="docker exec elearn-postgres-1 psql -U elearn -d elearn -tAc"
# règle affichée au parent
curl -s -H "Authorization: Bearer $P" $API/api/parent/children | grep -o '"studentId":"[^"]*"\|"canDeleteAccount":[a-z]*'
#   → $KID true ; $SID false
# un autre parent ne peut rien sur le compte enfant
curl -s -o /dev/null -w '%{http_code}\n' -X DELETE -H "Authorization: Bearer $P2" $API/api/parent/children/$KID      # 404
# second parent d'un élève inscrit seul : déliaison seulement
curl -s -X DELETE -H "Authorization: Bearer $P2" $API/api/parent/children/$SID                                      # {"outcome":"UNLINKED"}
$PSQL "select count(*) from app_user where id = '$SID'"                                                             # 1 (compte intact)
curl -s -o /dev/null -w '%{http_code}\n' -X DELETE -H "Authorization: Bearer $P2" $API/api/parent/children/$SID     # 404 (déjà retiré)
#   puis $S génère un nouveau code et $P2 le saisit dans /parent : l'enfant réapparaît (ligne réactivée, pas d'erreur 500)
# suppression par le parent créateur
curl -s -X DELETE -H "Authorization: Bearer $P" $API/api/parent/children/$KID                                       # {"outcome":"DELETED"}
$PSQL "select (select count(*) from app_user where id = '$KID'), (select count(*) from deleted_account where sub = '$KID')"   # 0|1
# jeton résiduel : 401, aucun utilisateur recréé
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $K" $API/api/me                                  # 401
$PSQL "select count(*) from app_user where id = '$KID'"                                                             # 0
```

Puis : se connecter avec l'identifiant et le PIN de l'enfant supprimé → refus Keycloak « identifiant ou mot de passe invalide » (compte Keycloak supprimé par l'écouteur). Journal du backend : `Child account <id> deleted by parent <id>` (aucun nom).

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-backend` — créés : `src/main/resources/db/migration/V19__identity_deleted_account.sql`, `src/main/java/tn/elearn/identity/ChildAccountDeleted.java`, `src/main/java/tn/elearn/identity/internal/DeletedAccount.java`, `src/main/java/tn/elearn/identity/internal/DeletedAccountRepository.java`, `src/main/java/tn/elearn/identity/internal/ChildRemovalOutcome.java`, `src/main/java/tn/elearn/identity/internal/KeycloakChildAccountCleanup.java`, `src/main/java/tn/elearn/identity/internal/DeletedAccountMaintenance.java`, `src/main/java/tn/elearn/identity/web/RemoveChildResult.java` ; modifiés : `src/main/java/tn/elearn/identity/ParentLinks.java`, `src/main/java/tn/elearn/identity/internal/ParentChildLink.java`, `src/main/java/tn/elearn/identity/internal/ParentChildLinkRepository.java`, `src/main/java/tn/elearn/identity/internal/ParentCodeRepository.java`, `src/main/java/tn/elearn/identity/internal/ParentChildrenService.java`, `src/main/java/tn/elearn/identity/internal/UserProvisioner.java`, `src/main/java/tn/elearn/identity/web/ChildSummary.java`, `src/main/java/tn/elearn/identity/web/ParentChildrenController.java`, `src/main/java/tn/elearn/identity/web/ParentLinkController.java`, `src/main/resources/application.yml`, `openapi/openapi.json`.
- `elearn-frontend` — modifiés : `api/openapi.json`, `src/app/core/api/schema.d.ts`, `src/app/core/api/api.types.ts`, `src/app/features/parent/child-create-form.component.ts`.
- `elearn-infra` : aucun.

Contrôle : `git -C <dépôt> status --short` ne montre que ces fichiers (en plus de ceux notés à l'étape 1).

## Task 2: Backend — effacement des données de l'enfant dans chaque module et notification du prof

**Files:**
- Create: `elearn-backend/src/main/java/tn/elearn/groups/MemberAccountDeleted.java`
- Create: `elearn-backend/src/main/java/tn/elearn/groups/internal/GroupsChildAccountCleanup.java`
- Create: `elearn-backend/src/main/java/tn/elearn/courses/internal/CoursesChildAccountCleanup.java`
- Create: `elearn-backend/src/main/java/tn/elearn/live/internal/LiveChildAccountCleanup.java`
- Create: `elearn-backend/src/main/java/tn/elearn/notifications/internal/NotificationsChildAccountCleanup.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/internal/MembershipRepository.java`, `ConsentRequestRepository.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/courses/internal/CourseTables.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/notifications/inbox/NotificationType.java`, `notifications/internal/PushTexts.java`, `notifications/internal/GroupNotificationListener.java`
- Modify (régénérés) : `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`

**Interfaces:**
- Consumes :
  - tâche 1 : `tn.elearn.identity.ChildAccountDeleted(String studentId, String parentId, String displayName)` ;
  - existant : `MembershipRepository.findByStudentIdAndStatusIn(String, Collection<MembershipStatus>)`, `GroupRepository.findByIdInAndArchivedFalse(Collection<UUID>)`, `GroupEntity.getId/getName/getTeacherId`, `Notifier.notify(Collection<String>, NotificationType, Map<String,String>, String url, String tag)`, `NotificationParams.firstName(String)`, `NamedParameterJdbcTemplate`.
- Produces :
  - événement public `tn.elearn.groups.MemberAccountDeleted(UUID groupId, String groupName, String teacherId, String studentDisplayName)` ;
  - `NotificationType.MEMBER_ACCOUNT_DELETED` (non critique ; paramètres `group`, `student` ; URL `/teacher/groups/{groupId}` ; destinataire : le prof) — valeur ajoutée au type TypeScript `NotificationType` (tâche 3 : textes et réglages) ;
  - `MembershipRepository.deleteByStudentId(String) : int`, `ConsentRequestRepository.deleteByStudentId(String) : int`, `CourseTables.deleteProgressOf(String) : int` ;
  - écouteurs `@ApplicationModuleListener void on(ChildAccountDeleted)` : `GroupsChildAccountCleanup`, `CoursesChildAccountCleanup`, `LiveChildAccountCleanup`, `NotificationsChildAccountCleanup` ; `GroupNotificationListener.on(MemberAccountDeleted)`.

- [ ] **Step 1: Branche (lecture seule)**

```bash
git -C /Users/amine/Desktop/elearn/elearn-backend branch --show-current     # feature/espaces-utilisateurs
```

- [ ] **Step 2: `groups` — événement et suppressions en bloc**

`src/main/java/tn/elearn/groups/MemberAccountDeleted.java` :

```java
package tn.elearn.groups;

import java.util.UUID;

/**
 * Un membre actif a quitté le groupe parce que son parent a supprimé son compte (identity.ChildAccountDeleted).
 * Le compte n'existant plus, le nom affiché voyage avec l'événement (texte de la notification du prof).
 */
public record MemberAccountDeleted(UUID groupId, String groupName, String teacherId, String studentDisplayName) {}
```

```diff
--- a/src/main/java/tn/elearn/groups/internal/MembershipRepository.java
+++ b/src/main/java/tn/elearn/groups/internal/MembershipRepository.java
@@ -5,6 +5,7 @@
 import java.util.Optional;
 import java.util.UUID;
 import org.springframework.data.jpa.repository.JpaRepository;
+import org.springframework.data.jpa.repository.Modifying;
 import org.springframework.data.jpa.repository.Query;
 import tn.elearn.groups.MembershipStatus;
 
@@ -46,4 +47,9 @@
             where g.id = m.groupId and g.teacherId = :teacherId
               and m.status = tn.elearn.groups.MembershipStatus.ACTIVE and m.studentId = :studentId""")
     boolean isActiveStudentInAnyGroupOf(String teacherId, String studentId);
+
+    /** Toutes les adhésions de l'élève, quel que soit leur statut (compte enfant supprimé). */
+    @Modifying(flushAutomatically = true, clearAutomatically = true)
+    @Query("delete from MembershipEntity m where m.studentId = :studentId")
+    int deleteByStudentId(String studentId);
 }
```

```diff
--- a/src/main/java/tn/elearn/groups/internal/ConsentRequestRepository.java
+++ b/src/main/java/tn/elearn/groups/internal/ConsentRequestRepository.java
@@ -6,6 +6,7 @@
 import jakarta.persistence.LockModeType;
 import org.springframework.data.jpa.repository.JpaRepository;
 import org.springframework.data.jpa.repository.Lock;
+import org.springframework.data.jpa.repository.Modifying;
 import org.springframework.data.jpa.repository.Query;
 
 public interface ConsentRequestRepository extends JpaRepository<ConsentRequestEntity, UUID> {
@@ -17,4 +18,9 @@
     Optional<ConsentRequestEntity> findByTokenForUpdate(String token);
 
     long countByParentEmailAndCreatedAtAfter(String parentEmail, Instant since);
+
+    /** Demandes approuvées pour cet élève (prénom, e-mail du parent) : compte enfant supprimé. */
+    @Modifying(flushAutomatically = true, clearAutomatically = true)
+    @Query("delete from ConsentRequestEntity c where c.studentId = :studentId")
+    int deleteByStudentId(String studentId);
 }
```

- [ ] **Step 3: `groups` — écouteur : prof prévenu, adhésions et consentements supprimés**

`src/main/java/tn/elearn/groups/internal/GroupsChildAccountCleanup.java` :

```java
package tn.elearn.groups.internal;

import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.function.Function;
import java.util.stream.Collectors;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.groups.MemberAccountDeleted;
import tn.elearn.groups.MembershipStatus;
import tn.elearn.identity.ChildAccountDeleted;

/**
 * Compte enfant supprimé : le prof de chaque groupe actif dont l'enfant était membre actif est prévenu
 * (MemberAccountDeleted), puis les adhésions (tous statuts) et les demandes de consentement de l'élève sont supprimées.
 * Écouteur Modulith (après commit, transaction propre, republié en cas d'échec) ; idempotent.
 */
@Component
class GroupsChildAccountCleanup {

    private final MembershipRepository memberships;
    private final GroupRepository groups;
    private final ConsentRequestRepository consents;
    private final ApplicationEventPublisher events;

    GroupsChildAccountCleanup(MembershipRepository memberships, GroupRepository groups, ConsentRequestRepository consents,
                              ApplicationEventPublisher events) {
        this.memberships = memberships;
        this.groups = groups;
        this.consents = consents;
        this.events = events;
    }

    @ApplicationModuleListener
    void on(ChildAccountDeleted event) {
        List<UUID> activeGroupIds = memberships.findByStudentIdAndStatusIn(event.studentId(), List.of(MembershipStatus.ACTIVE)).stream()
                .map(MembershipEntity::getGroupId).toList();
        Map<UUID, GroupEntity> byId = groups.findByIdInAndArchivedFalse(activeGroupIds).stream()
                .collect(Collectors.toMap(GroupEntity::getId, Function.identity()));
        byId.values().forEach(group -> events.publishEvent(
                new MemberAccountDeleted(group.getId(), group.getName(), group.getTeacherId(), event.displayName())));
        memberships.deleteByStudentId(event.studentId());
        consents.deleteByStudentId(event.studentId());
    }
}
```

- [ ] **Step 4: `courses` — progression**

```diff
--- a/src/main/java/tn/elearn/courses/internal/CourseTables.java
+++ b/src/main/java/tn/elearn/courses/internal/CourseTables.java
@@ -27,6 +27,13 @@
         this.jdbc = jdbc;
     }
 
+    // ---- compte enfant supprimé
+
+    /** Toute la progression de l'élève (lesson_progress), quel que soit le cours. */
+    public int deleteProgressOf(String studentId) {
+        return jdbc.update("delete from lesson_progress where student_id = :studentId", Map.of("studentId", studentId));
+    }
+
     // ---- partage
 
     public List<UUID> sharedGroupIds(UUID courseId) {
```

`src/main/java/tn/elearn/courses/internal/CoursesChildAccountCleanup.java` :

```java
package tn.elearn.courses.internal;

import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.identity.ChildAccountDeleted;

/** Compte enfant supprimé : sa progression de lecture est effacée (écouteur Modulith, après commit, idempotent). */
@Component
class CoursesChildAccountCleanup {

    private final CourseTables tables;

    CoursesChildAccountCleanup(CourseTables tables) {
        this.tables = tables;
    }

    @ApplicationModuleListener
    void on(ChildAccountDeleted event) {
        tables.deleteProgressOf(event.studentId());
    }
}
```

- [ ] **Step 5: `live` — présences, intervalles de connexion, avis d'absence, flux calendrier**

`src/main/java/tn/elearn/live/internal/LiveChildAccountCleanup.java` :

```java
package tn.elearn.live.internal;

import java.util.Map;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.identity.ChildAccountDeleted;

/**
 * Compte enfant supprimé : présences (et leurs intervalles de connexion), avis d'absence et flux calendrier de l'élève
 * sont effacés. Les jetons LiveKit ne sont pas stockés (durée de vie courte). Écouteur Modulith, après commit, idempotent.
 */
@Component
class LiveChildAccountCleanup {

    private final NamedParameterJdbcTemplate jdbc;

    LiveChildAccountCleanup(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @ApplicationModuleListener
    void on(ChildAccountDeleted event) {
        Map<String, String> id = Map.of("studentId", event.studentId());
        jdbc.update("delete from attendance_span where student_id = :studentId", id);
        jdbc.update("delete from attendance where student_id = :studentId", id);
        jdbc.update("delete from absence_notice where student_id = :studentId", id);
        jdbc.update("delete from calendar_feed where user_id = :studentId", id);
    }
}
```

- [ ] **Step 6: `notifications` — données de l'élève**

`src/main/java/tn/elearn/notifications/internal/NotificationsChildAccountCleanup.java` :

```java
package tn.elearn.notifications.internal;

import java.util.Map;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.modulith.events.ApplicationModuleListener;
import org.springframework.stereotype.Component;
import tn.elearn.identity.ChildAccountDeleted;

/**
 * Compte enfant supprimé : ses notifications, ses réglages de push et ses abonnements Web Push sont effacés.
 * Les notifications d'autres utilisateurs qui citent son prénom (prof, parent) suivent la purge à 90 jours
 * (NotificationPurge) : elles ne portent pas l'identifiant de l'élève. Écouteur Modulith, après commit, idempotent.
 */
@Component
class NotificationsChildAccountCleanup {

    private final NamedParameterJdbcTemplate jdbc;

    NotificationsChildAccountCleanup(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @ApplicationModuleListener
    void on(ChildAccountDeleted event) {
        Map<String, String> id = Map.of("userId", event.studentId());
        jdbc.update("delete from notification where user_id = :userId", id);
        jdbc.update("delete from notification_pref where user_id = :userId", id);
        jdbc.update("delete from push_subscription where user_id = :userId", id);
    }
}
```

- [ ] **Step 7: `notifications` — nouveau type, textes push, notification du prof, correctif `PushTexts`**

```diff
--- a/src/main/java/tn/elearn/notifications/inbox/NotificationType.java
+++ b/src/main/java/tn/elearn/notifications/inbox/NotificationType.java
@@ -4,7 +4,7 @@
 public enum NotificationType {
     LIVE_REMINDER_30, LIVE_STARTING, LIVE_SCHEDULED, LIVE_UPDATED, LIVE_CANCELLED,
     LIVE_ABSENT, LIVE_SUMMARY, ABSENCE_NOTICED, ATTENDANCE_VALIDATED,
-    MEMBER_JOINED, CONSENT_REQUESTED, CONSENT_GRANTED, MEMBER_REMOVED,
+    MEMBER_JOINED, CONSENT_REQUESTED, CONSENT_GRANTED, MEMBER_REMOVED, MEMBER_ACCOUNT_DELETED,
     LESSON_PUBLISHED, COURSE_SHARED;
 
     public boolean critical() {
```

`PushTexts` : textes FR/AR du nouveau type (chaque type doit avoir une entrée dans `FR` et dans `AR`, sinon `payload` lève une exception) et correctif de `derived` (écart 19) :

```diff
--- a/src/main/java/tn/elearn/notifications/internal/PushTexts.java
+++ b/src/main/java/tn/elearn/notifications/internal/PushTexts.java
@@ -42,6 +42,8 @@
                     "{student} demande à rejoindre {group} avec {teacher}. Le lien de validation est dans votre e-mail."}),
             Map.entry(NotificationType.CONSENT_GRANTED, new String[] {"Autorisation reçue : {student}", "{student} peut rejoindre {group}."}),
             Map.entry(NotificationType.MEMBER_REMOVED, new String[] {"Retrait du groupe {group}", "{student} ne fait plus partie du groupe {group}."}),
+            Map.entry(NotificationType.MEMBER_ACCOUNT_DELETED, new String[] {"Compte supprimé : {student}",
+                    "Le parent de {student} a supprimé son compte. {student} ne fait plus partie du groupe {group}."}),
             Map.entry(NotificationType.LESSON_PUBLISHED, new String[] {"Nouvelle leçon : {lessonTitle}", "{courseTitle} · Touchez pour la lire."}),
             Map.entry(NotificationType.COURSE_SHARED, new String[] {"Nouveau cours : {courseTitle}", "Un cours a été partagé avec le groupe."}));
 
@@ -60,6 +62,8 @@
                     "طلب انضمام {student} إلى {group} مع {teacher}. رابط الموافقة في بريدك الإلكتروني."}),
             Map.entry(NotificationType.CONSENT_GRANTED, new String[] {"موافقة وليّ الأمر: {student}", "يمكن لـ {student} الانضمام إلى {group}."}),
             Map.entry(NotificationType.MEMBER_REMOVED, new String[] {"الخروج من المجموعة {group}", "تمّ سحب {student} من المجموعة {group}."}),
+            Map.entry(NotificationType.MEMBER_ACCOUNT_DELETED, new String[] {"حذف حساب: {student}",
+                    "حذف وليّ أمر {student} حسابه. لم يعد {student} ضمن المجموعة {group}."}),
             Map.entry(NotificationType.LESSON_PUBLISHED, new String[] {"درس جديد: {lessonTitle}", "{courseTitle} · المس للقراءة."}),
             Map.entry(NotificationType.COURSE_SHARED, new String[] {"دورة جديدة: {courseTitle}", "تمّت مشاركة دورة مع المجموعة."}));
 
@@ -105,7 +109,9 @@
                 // date illisible : textes sans date
             }
         }
-        String[] status = STATUS.get(params.get("status"));
+        // Map.of(...).get(null) lève une NullPointerException : seulement si le paramètre existe
+        String rawStatus = params.get("status");
+        String[] status = rawStatus == null ? null : STATUS.get(rawStatus);
         if (status != null) params.put("status", status[ar ? 1 : 0]);
         return params;
     }
```

```diff
--- a/src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java
+++ b/src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java
@@ -12,6 +12,7 @@
 import tn.elearn.groups.ConsentRequested;
 import tn.elearn.groups.GroupDirectory;
 import tn.elearn.groups.GroupSummary;
+import tn.elearn.groups.MemberAccountDeleted;
 import tn.elearn.groups.MemberJoined;
 import tn.elearn.groups.MemberRemoved;
 import tn.elearn.identity.ParentLinks;
@@ -78,6 +79,16 @@
                 tag(event.groupId(), event.studentId()));
     }
 
+    /** Compte enfant supprimé par son parent : seul le prof est prévenu (l'élève n'existe plus, le parent est l'auteur). */
+    @ApplicationModuleListener
+    void on(MemberAccountDeleted event) {
+        Map<String, String> params = new HashMap<>();
+        params.put("group", event.groupName());
+        params.put("student", NotificationParams.firstName(event.studentDisplayName()));
+        notifier.notify(List.of(event.teacherId()), NotificationType.MEMBER_ACCOUNT_DELETED, params,
+                "/teacher/groups/" + event.groupId(), event.groupId() + ":account-deleted");
+    }
+
     /** Tag Web Push : un push par (groupe, élève), pour que le suivant ne remplace pas le précédent sur l'appareil. */
     private static String tag(UUID groupId, String studentId) {
         return groupId + ":" + studentId;
```

- [ ] **Step 8: Compilation et relecture**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
grep -rln "void on(ChildAccountDeleted" src/main/java | sort
grep -c "MEMBER_ACCOUNT_DELETED" src/main/java/tn/elearn/notifications/internal/PushTexts.java     # 2 (FR et AR)
```

Expected : Maven silencieux ; cinq fichiers listés (`courses/internal/CoursesChildAccountCleanup.java`, `groups/internal/GroupsChildAccountCleanup.java`, `identity/internal/KeycloakChildAccountCleanup.java`, `live/internal/LiveChildAccountCleanup.java`, `notifications/internal/NotificationsChildAccountCleanup.java`) ; `2`.

Relecture (Review Focus 3) : chaque écouteur est idempotent (un nouvel essai ne trouve plus rien et ne publie plus rien) ; `GroupsChildAccountCleanup` publie `MemberAccountDeleted` **avant** de supprimer les adhésions, dans sa propre transaction (une erreur annule les deux) ; seul `user_id`/`student_id` de l'élève est visé (jamais `parent_id` ni `teacher_id`).

- [ ] **Step 9: Contrat OpenAPI, types, et contrôle de l'effacement (SQL)**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest
grep -c '"MEMBER_ACCOUNT_DELETED"' openapi/openapi.json                     # ≥ 1
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types && npx ng build
```

Expected : export réussi ; `schema.d.ts` contient `"MEMBER_ACCOUNT_DELETED"` dans l'union des types de notification ; build réussi, `Initial total` **568,54 kB**.

Contrôle d'effacement (backend relancé, `$KID2` = identifiant d'un **nouveau** compte enfant créé par `$P`, membre actif d'un groupe du prof d'identifiant `$TID` (lien d'invitation ouvert par le parent), ayant lu une leçon, avec une présence enregistrée et un avis d'absence ; puis supprimé par `curl -s -X DELETE -H "Authorization: Bearer $P" http://localhost:8080/api/parent/children/$KID2` ; attendre quelques secondes, les écouteurs sont asynchrones) :

```bash
docker exec elearn-postgres-1 psql -U elearn -d elearn -tAc "
select 'app_user', count(*) from app_user where id = '$KID2' union all
select 'student_profile', count(*) from student_profile where user_id = '$KID2' union all
select 'parent_child_link', count(*) from parent_child_link where student_id = '$KID2' union all
select 'parent_code', count(*) from parent_code where student_id = '$KID2' union all
select 'group_membership', count(*) from group_membership where student_id = '$KID2' union all
select 'consent_request', count(*) from consent_request where student_id = '$KID2' union all
select 'lesson_progress', count(*) from lesson_progress where student_id = '$KID2' union all
select 'attendance', count(*) from attendance where student_id = '$KID2' union all
select 'attendance_span', count(*) from attendance_span where student_id = '$KID2' union all
select 'absence_notice', count(*) from absence_notice where student_id = '$KID2' union all
select 'calendar_feed', count(*) from calendar_feed where user_id = '$KID2' union all
select 'notification', count(*) from notification where user_id = '$KID2' union all
select 'notification_pref', count(*) from notification_pref where user_id = '$KID2' union all
select 'push_subscription', count(*) from push_subscription where user_id = '$KID2' union all
select 'event_publication (incomplètes)', count(*) from event_publication where completion_date is null union all
select 'deleted_account', count(*) from deleted_account where sub = '$KID2'"
docker exec elearn-postgres-1 psql -U elearn -d elearn -tAc "select type, params from notification where user_id = '$TID' order by created_at desc limit 1"
```

Attendu : `0` partout, sauf `deleted_account|1` ; dernière notification du prof : `MEMBER_ACCOUNT_DELETED|{"group": "<nom du groupe>", "student": "<prénom>"}`. Une publication incomplète restante signale un écouteur en échec : lire le journal du backend.

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-backend` — créés : `src/main/java/tn/elearn/groups/MemberAccountDeleted.java`, `src/main/java/tn/elearn/groups/internal/GroupsChildAccountCleanup.java`, `src/main/java/tn/elearn/courses/internal/CoursesChildAccountCleanup.java`, `src/main/java/tn/elearn/live/internal/LiveChildAccountCleanup.java`, `src/main/java/tn/elearn/notifications/internal/NotificationsChildAccountCleanup.java` ; modifiés : `src/main/java/tn/elearn/groups/internal/MembershipRepository.java`, `src/main/java/tn/elearn/groups/internal/ConsentRequestRepository.java`, `src/main/java/tn/elearn/courses/internal/CourseTables.java`, `src/main/java/tn/elearn/notifications/inbox/NotificationType.java`, `src/main/java/tn/elearn/notifications/internal/PushTexts.java`, `src/main/java/tn/elearn/notifications/internal/GroupNotificationListener.java`, `openapi/openapi.json`.
- `elearn-frontend` — modifiés : `api/openapi.json`, `src/app/core/api/schema.d.ts`.
- `elearn-infra` : aucun.

## Task 3: Frontend — « Supprimer le compte » / « Retirer de mon espace » sur `/parent` et dans l'étape « Mes enfants », textes de la notification du prof

**Files:**
- Create: `elearn-frontend/src/app/features/parent/child-remove-sheet.component.ts`
- Modify: `elearn-frontend/src/app/features/parent/parent.api.ts`, `children.page.ts`
- Modify: `elearn-frontend/src/app/features/onboarding/parent-children-step.component.ts`
- Modify: `elearn-frontend/src/app/core/notifications/notification-text.ts`, `notification-prefs.component.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `public/i18n/ar.json`

**Interfaces:**
- Consumes :
  - tâche 1 : `DELETE /api/parent/children/{studentId}` → `RemoveChildResult` ; `ChildSummary.canDeleteAccount` ; alias `RemoveChildResult` ;
  - tâche 2 : valeur `'MEMBER_ACCOUNT_DELETED'` du type `NotificationType` (paramètres `group`, `student`) ;
  - existant : `SheetService.open<R, D, C>(component, { data, ariaLabelledBy }) : DialogRef<R, C>`, `DIALOG_DATA`, `DialogRef.disableClose`, `ToastService.success(msg)`, `errorCode(err)`, `app-form-field` / `appField`, `appBtn` (`variant` `danger` | `primary` | `soft` | `link`, `loading`, `disabled`).
- Produces :
  - `ParentApi.removeChild(studentId: string) : Observable<RemoveChildResult>` ;
  - `child-remove-sheet.component.ts` : `openChildRemoval(sheets: SheetService, child: ChildSummary) : Promise<RemoveChildResult | undefined>` (la feuille appelle l'API ; `undefined` si annulation), `childFirstName(displayName: string) : string`, `sameName(typed: string, expected: string) : boolean` ;
  - `data-testid` : `child-remove` (fiche `/parent`), `onboarding-child-remove` (étape « Mes enfants »), `child-remove-confirm-input`, `child-remove-accept`, `child-remove-cancel`, `child-remove-error` ;
  - clés i18n : `parent.remove.*`, `notifications.type.MEMBER_ACCOUNT_DELETED`, `notifications.pref.MEMBER_ACCOUNT_DELETED`.

- [ ] **Step 1: Branche (lecture seule)**

```bash
git -C /Users/amine/Desktop/elearn/elearn-frontend branch --show-current     # feature/espaces-utilisateurs
```

- [ ] **Step 2: Appel API**

```diff
--- a/src/app/features/parent/parent.api.ts
+++ b/src/app/features/parent/parent.api.ts
@@ -3,6 +3,7 @@
 import { environment } from '../../../environments/environment';
 import {
   ChildCredentials, ChildSummary, ConsentApprovalRequest, ConsentApprovalResult, ConsentRequestView, CreateChildRequest, MembershipView,
+  RemoveChildResult,
 } from '../../core/api/api.types';
 
 @Injectable({ providedIn: 'root' })
@@ -22,6 +23,11 @@
     return this.http.post<ChildCredentials>(`${this.base}/parent/children/${studentId}/reset-pin`, {});
   }
 
+  /** Compte créé par ce parent : supprimé définitivement ; sinon l'enfant est seulement retiré de son espace. */
+  removeChild(studentId: string) {
+    return this.http.delete<RemoveChildResult>(`${this.base}/parent/children/${studentId}`);
+  }
+
   redeemCode(code: string) {
     return this.http.post<ChildSummary>(`${this.base}/parent/links`, { code });
   }
```

- [ ] **Step 3: Feuille de confirmation partagée**

Créer `src/app/features/parent/child-remove-sheet.component.ts` :

```ts
import { DIALOG_DATA, DialogRef } from '@angular/cdk/dialog';
import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize, firstValueFrom } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { ChildSummary, RemoveChildResult } from '../../core/api/api.types';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { ParentApi } from './parent.api';

interface ChildRemoveSheetData {
  child: ChildSummary;
  titleId: string;
}

let nextId = 0;

/** Prénom affiché (premier mot du nom). */
export function childFirstName(displayName: string): string {
  return displayName.trim().split(/\s+/)[0] ?? displayName;
}

/** Comparaison de la saisie de confirmation : sans tenir compte de la casse ni des espaces. */
export function sameName(typed: string, expected: string): boolean {
  const norm = (s: string) => s.toLocaleLowerCase().replace(/\s+/g, '');
  return norm(typed).length > 0 && norm(typed) === norm(expected);
}

/**
 * Ouvre la confirmation « Supprimer le compte » (compte créé par ce parent, saisie du prénom exigée) ou « Retirer de mon
 * espace » (enfant lié par code). La feuille appelle l'API ; résultat undefined si le parent annule.
 */
export function openChildRemoval(sheets: SheetService, child: ChildSummary): Promise<RemoveChildResult | undefined> {
  const titleId = `child-remove-title-${nextId++}`;
  const ref = sheets.open<RemoveChildResult, ChildRemoveSheetData>(ChildRemoveSheetComponent, {
    data: { child, titleId },
    ariaLabelledBy: titleId,
  });
  return firstValueFrom(ref.closed);
}

@Component({
  selector: 'app-child-remove-sheet',
  imports: [TranslocoPipe, ButtonComponent, FieldDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex flex-col gap-4' },
  template: `
    <span class="flex size-12 items-center justify-center rounded-2xl" [class]="deleting ? 'bg-danger-soft text-danger' : 'bg-warning-soft text-warning-ink'">
      <app-icon [name]="deleting ? 'trash-2' : 'unlink'" [size]="24" />
    </span>
    <h2 [id]="data.titleId" class="font-display text-[20px] font-bold">
      {{ (deleting ? 'parent.remove.deleteTitle' : 'parent.remove.unlinkTitle') | transloco: { name } }}
    </h2>
    <p class="text-[15px] text-ink-2">{{ (deleting ? 'parent.remove.deleteText' : 'parent.remove.unlinkText') | transloco: { name } }}</p>

    @if (deleting) {
      <app-form-field [label]="'parent.remove.typeName' | transloco: { name }">
        <input
          appField
          dir="auto"
          autocomplete="off"
          autocapitalize="off"
          spellcheck="false"
          data-testid="child-remove-confirm-input"
          [value]="typed()"
          (input)="typed.set($any($event.target).value)"
        />
      </app-form-field>
    }

    @if (error(); as code) {
      <p class="text-caption font-semibold text-danger" role="alert" data-testid="child-remove-error">{{ 'errors.' + code | transloco }}</p>
    }

    <div class="grid grid-cols-2 gap-2">
      <button type="button" appBtn variant="soft" data-testid="child-remove-cancel" [disabled]="busy()" (click)="ref.close()">
        {{ 'common.cancel' | transloco }}
      </button>
      <button
        type="button"
        appBtn
        [variant]="deleting ? 'danger' : 'primary'"
        data-testid="child-remove-accept"
        [disabled]="!canConfirm()"
        [loading]="busy()"
        (click)="confirm()"
      >
        {{ (deleting ? 'parent.remove.deleteAction' : 'parent.remove.unlinkAction') | transloco }}
      </button>
    </div>
  `,
})
export class ChildRemoveSheetComponent {
  protected readonly data = inject<ChildRemoveSheetData>(DIALOG_DATA);
  protected readonly ref = inject<DialogRef<RemoveChildResult>>(DialogRef);
  private readonly api = inject(ParentApi);

  protected readonly deleting = this.data.child.canDeleteAccount;
  protected readonly name = childFirstName(this.data.child.displayName);
  protected readonly typed = signal('');
  protected readonly busy = signal(false);
  protected readonly error = signal<string | null>(null);
  protected readonly canConfirm = computed(() => !this.deleting || sameName(this.typed(), this.name));

  protected confirm(): void {
    if (this.busy() || !this.canConfirm()) return;
    this.busy.set(true);
    this.error.set(null);
    // pendant l'appel, Échap et le voile ne ferment pas la feuille (résultat sinon perdu)
    this.ref.disableClose = true;
    this.api
      .removeChild(this.data.child.studentId)
      .pipe(
        finalize(() => {
          this.busy.set(false);
          this.ref.disableClose = false;
        }),
      )
      .subscribe({
        next: (result) => this.ref.close(result),
        error: (err) => this.error.set(errorCode(err)),
      });
  }
}
```

Comportement : suppression → texte de la spec, champ « Tapez {prénom} pour confirmer » (comparaison sans casse ni espaces, bouton danger inactif tant que la saisie ne correspond pas) ; déliaison → texte « … Son compte n'est pas supprimé. » et bouton noir. Pendant l'appel, Échap et le voile ne ferment pas la feuille ; une erreur reste affichée dans la feuille (`role="alert"`), la saisie est conservée.

- [ ] **Step 4: Page « Mes enfants » (`/parent`)**

```diff
--- a/src/app/features/parent/children.page.ts
+++ b/src/app/features/parent/children.page.ts
@@ -1,5 +1,5 @@
 import { DOCUMENT } from '@angular/common';
-import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
+import { ChangeDetectionStrategy, Component, computed, ElementRef, inject, signal, viewChild } from '@angular/core';
 import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
 import { finalize } from 'rxjs';
 import { errorCode } from '../../core/api/api-error';
@@ -22,6 +22,7 @@
 import { ChildCoursesComponent } from '../courses/child-courses.component';
 import { GettingStartedComponent, StartItem } from '../onboarding/getting-started.component';
 import { ChildCreateFormComponent, CreatedChild } from './child-create-form.component';
+import { childFirstName, openChildRemoval } from './child-remove-sheet.component';
 import { ChildLinkFormComponent } from './child-link-form.component';
 import { ParentApi } from './parent.api';
 
@@ -73,7 +74,7 @@
               @if (parentFirstName(); as name) {
                 <p class="text-[15px] text-ink-3">{{ 'parent.hello' | transloco: { name } }}</p>
               }
-              <h1 class="font-display text-h1 font-bold" [appFocusOnInit]="moved()">{{ 'parent.title' | transloco }}</h1>
+              <h1 #listTitle tabindex="-1" class="font-display text-h1 font-bold outline-none" [appFocusOnInit]="moved()">{{ 'parent.title' | transloco }}</h1>
             </div>
             @if (desktop()) {
               <button type="button" appBtn variant="secondary" data-testid="link-open" (click)="show('link')">
@@ -173,6 +174,19 @@
                     <button type="button" appBtn variant="soft" size="sm" data-testid="child-join-group" (click)="joinGroupInfo()">
                       <app-icon name="user-plus" [size]="18" />{{ 'parent.joinGroup' | transloco }}
                     </button>
+                    <button
+                      type="button"
+                      appBtn
+                      variant="link"
+                      size="sm"
+                      class="ms-auto text-danger"
+                      data-testid="child-remove"
+                      [disabled]="submitting()"
+                      (click)="remove(child)"
+                    >
+                      <app-icon [name]="child.canDeleteAccount ? 'trash-2' : 'unlink'" [size]="18" />
+                      {{ (child.canDeleteAccount ? 'parent.remove.delete' : 'parent.remove.unlink') | transloco }}
+                    </button>
                   </div>
                 </article>
               }
@@ -218,6 +232,7 @@
   protected readonly moved = signal(false);
 
   protected readonly desktop = this.layout.desktop;
+  private readonly listTitle = viewChild<ElementRef<HTMLElement>>('listTitle');
   private readonly parentName = computed(() => this.session.me()?.displayName?.trim() ?? '');
   protected readonly parentFirstName = computed(() => this.parentName().split(/\s+/)[0] ?? '');
   /** Carte « Pour bien démarrer » : un enfant lié. */
@@ -289,6 +304,24 @@
     });
   }
 
+  /** Supprimer le compte (créé par ce parent) ou retirer l'enfant de l'espace ; puis toast et focus sur le titre de la liste. */
+  async remove(child: ChildSummary): Promise<void> {
+    if (this.submitting()) return;
+    this.submitting.set(true);
+    const result = await openChildRemoval(this.sheets, child);
+    this.submitting.set(false);
+    if (!result) return;
+    this.children.update((list) => list.filter((c) => c.studentId !== child.studentId));
+    this.groupsByChild.update((all) => {
+      const next = { ...all };
+      delete next[child.studentId];
+      return next;
+    });
+    const name = childFirstName(child.displayName);
+    this.toasts.success(this.transloco.translate(result.outcome === 'DELETED' ? 'parent.remove.deleted' : 'parent.remove.unlinked', { name }));
+    this.listTitle()?.nativeElement.focus();
+  }
+
   onLinked(child: ChildSummary): void {
     this.children.update((list) => [...list, child]);
     this.loadGroups(child.studentId);
```

Après succès : l'enfant quitte la liste (et ses groupes en cache), toast « Le compte de {prénom} a été supprimé. » ou « {prénom} a été retiré(e) de votre espace. », focus sur le titre « Mes enfants » (`#listTitle`, `tabindex="-1"`).

- [ ] **Step 5: Étape « Mes enfants » de l'assistant**

```diff
--- a/src/app/features/onboarding/parent-children-step.component.ts
+++ b/src/app/features/onboarding/parent-children-step.component.ts
@@ -1,5 +1,5 @@
-import { ChangeDetectionStrategy, Component, computed, inject, output, signal } from '@angular/core';
-import { TranslocoPipe } from '@jsverse/transloco';
+import { ChangeDetectionStrategy, Component, computed, ElementRef, inject, output, signal, viewChild } from '@angular/core';
+import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
 import { errorCode } from '../../core/api/api-error';
 import { ChildCredentials, ChildSummary } from '../../core/api/api.types';
 import { SessionStore } from '../../core/session/session.store';
@@ -8,9 +8,12 @@
 import { CredentialsCardComponent } from '../../shared/ui/credentials-card.component';
 import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
 import { IconComponent } from '../../shared/ui/icon.component';
+import { SheetService } from '../../shared/ui/sheet.service';
 import { SkeletonComponent } from '../../shared/ui/skeleton.component';
+import { ToastService } from '../../shared/ui/toast.service';
 import { ChildCreateFormComponent, CreatedChild } from '../parent/child-create-form.component';
 import { ChildLinkFormComponent } from '../parent/child-link-form.component';
+import { childFirstName, openChildRemoval } from '../parent/child-remove-sheet.component';
 import { ParentApi } from '../parent/parent.api';
 
 type View = 'list' | 'add' | 'link' | 'credentials';
@@ -46,7 +49,7 @@
         }
         @default {
           <header>
-            <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.children.title' | transloco }}</h2>
+            <h2 #listTitle class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.children.title' | transloco }}</h2>
             <p class="mt-1 text-ink-2">{{ 'onboarding.children.text' | transloco }}</p>
           </header>
 
@@ -69,6 +72,16 @@
                     <p class="text-small text-ink-3">{{ 'levels.' + child.schoolLevel | transloco }}</p>
                   </div>
                   <app-icon name="circle-check" class="text-success" [size]="22" />
+                  <button
+                    type="button"
+                    class="flex size-11 shrink-0 items-center justify-center rounded-full text-danger hover:bg-danger-soft"
+                    data-testid="onboarding-child-remove"
+                    [attr.aria-label]="(child.canDeleteAccount ? 'parent.remove.deleteNamed' : 'parent.remove.unlinkNamed') | transloco: { name: firstName(child.displayName) }"
+                    [disabled]="removing()"
+                    (click)="remove(child)"
+                  >
+                    <app-icon [name]="child.canDeleteAccount ? 'trash-2' : 'unlink'" [size]="20" />
+                  </button>
                 </li>
               } @empty {
                 <li class="text-small text-ink-3">{{ 'onboarding.children.empty' | transloco }}</li>
@@ -103,12 +116,17 @@
 
   private readonly api = inject(ParentApi);
   private readonly session = inject(SessionStore);
+  private readonly sheets = inject(SheetService);
+  private readonly toasts = inject(ToastService);
+  private readonly transloco = inject(TranslocoService);
+  private readonly listTitle = viewChild<ElementRef<HTMLElement>>('listTitle');
 
   protected readonly view = signal<View>('list');
   protected readonly children = signal<ChildSummary[]>([]);
   protected readonly loading = signal(true);
   protected readonly loadError = signal<string | null>(null);
   protected readonly credentials = signal<ChildCredentials | null>(null);
+  protected readonly removing = signal(false);
   protected readonly hasChildren = computed(() => this.children().length > 0);
   protected readonly defaultLastName = computed(() => (this.session.me()?.displayName ?? '').trim().split(/\s+/).slice(1).join(' '));
 
@@ -149,6 +167,19 @@
   }
 
   protected firstName(displayName: string): string {
-    return displayName.trim().split(/\s+/)[0] ?? displayName;
+    return childFirstName(displayName);
   }
+
+  /** Même confirmation que la page « Mes enfants » ; focus rendu au titre de la liste. */
+  protected async remove(child: ChildSummary): Promise<void> {
+    if (this.removing()) return;
+    this.removing.set(true);
+    const result = await openChildRemoval(this.sheets, child);
+    this.removing.set(false);
+    if (!result) return;
+    this.children.update((list) => list.filter((c) => c.studentId !== child.studentId));
+    const key = result.outcome === 'DELETED' ? 'parent.remove.deleted' : 'parent.remove.unlinked';
+    this.toasts.success(this.transloco.translate(key, { name: childFirstName(child.displayName) }));
+    this.listTitle()?.nativeElement.focus();
+  }
 }
```

- [ ] **Step 6: Notification « compte supprimé » du prof (cloche, réglages)**

```diff
--- a/src/app/core/notifications/notification-text.ts
+++ b/src/app/core/notifications/notification-text.ts
@@ -56,6 +56,7 @@
     case 'CONSENT_REQUESTED':
     case 'CONSENT_GRANTED':
     case 'MEMBER_REMOVED':
+    case 'MEMBER_ACCOUNT_DELETED':
       return 'users';
     case 'LESSON_PUBLISHED':
     case 'COURSE_SHARED':
```

```diff
--- a/src/app/core/notifications/notification-prefs.component.ts
+++ b/src/app/core/notifications/notification-prefs.component.ts
@@ -13,12 +13,12 @@
   'LIVE_REMINDER_30', 'LIVE_STARTING', 'LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_ABSENT', 'LIVE_SUMMARY',
   'ABSENCE_NOTICED', 'ATTENDANCE_VALIDATED',
 ];
-const GROUP_TYPES: NotificationType[] = ['MEMBER_JOINED', 'CONSENT_REQUESTED', 'CONSENT_GRANTED', 'MEMBER_REMOVED'];
+const GROUP_TYPES: NotificationType[] = ['MEMBER_JOINED', 'CONSENT_REQUESTED', 'CONSENT_GRANTED', 'MEMBER_REMOVED', 'MEMBER_ACCOUNT_DELETED'];
 const COURSE_TYPES: NotificationType[] = ['LESSON_PUBLISHED', 'COURSE_SHARED'];
 
 /** Types reçus par chaque rôle (spec §3.3) : seuls ceux-là sont proposés. */
 const ROLE_TYPES: Record<string, NotificationType[]> = {
-  TEACHER: ['LIVE_REMINDER_30', 'ABSENCE_NOTICED', 'MEMBER_JOINED', 'CONSENT_GRANTED'],
+  TEACHER: ['LIVE_REMINDER_30', 'ABSENCE_NOTICED', 'MEMBER_JOINED', 'CONSENT_GRANTED', 'MEMBER_ACCOUNT_DELETED'],
   STUDENT: ['LIVE_REMINDER_30', 'LIVE_STARTING', 'LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_SUMMARY', 'ATTENDANCE_VALIDATED', 'MEMBER_REMOVED', 'LESSON_PUBLISHED', 'COURSE_SHARED'],
   PARENT: ['LIVE_SCHEDULED', 'LIVE_UPDATED', 'LIVE_CANCELLED', 'LIVE_ABSENT', 'CONSENT_REQUESTED', 'MEMBER_REMOVED', 'LESSON_PUBLISHED', 'COURSE_SHARED'],
 };
```

- [ ] **Step 7: Textes FR et AR**

Outil de fusion sans écraser de clé existante (temporaire, hors dépôt) :

```bash
cat > "${TMPDIR:-/tmp}/merge-i18n.mjs" <<'EOF'
// Fusion profonde de clés i18n dans public/i18n/<lang>.json, sans écraser une clé existante.
// Usage (depuis elearn-frontend) : node merge-i18n.mjs public/i18n/fr.json ajout-fr.json
import { readFileSync, writeFileSync } from 'node:fs';
const [target, addition] = process.argv.slice(2);
const base = JSON.parse(readFileSync(target, 'utf8'));
const extra = JSON.parse(readFileSync(addition, 'utf8'));
function merge(into, from, path) {
  for (const [key, value] of Object.entries(from)) {
    const where = path ? `${path}.${key}` : key;
    if (value && typeof value === 'object') {
      if (into[key] !== undefined && (typeof into[key] !== 'object' || into[key] === null)) throw new Error(`conflit : ${where}`);
      into[key] ??= {};
      merge(into[key], value, where);
    } else {
      if (into[key] !== undefined) throw new Error(`clé déjà présente : ${where}`);
      into[key] = value;
    }
  }
}
merge(base, extra, '');
writeFileSync(target, JSON.stringify(base, null, 2) + '\n');
console.log(`${target} : clés ajoutées depuis ${addition}`);
EOF
```

Créer `"${TMPDIR:-/tmp}/i18n-t3-fr.json"` :

```json
{
  "parent": {
    "remove": {
      "delete": "Supprimer le compte",
      "unlink": "Retirer de mon espace",
      "deleteNamed": "Supprimer le compte de {{name}}",
      "unlinkNamed": "Retirer {{name}} de mon espace",
      "deleteTitle": "Supprimer le compte de {{name}} ?",
      "unlinkTitle": "Retirer {{name}} de votre espace ?",
      "deleteText": "Le compte de {{name}}, sa progression, ses présences et ses groupes seront supprimés définitivement.",
      "unlinkText": "{{name}} ne sera plus visible dans votre espace. Son compte n’est pas supprimé.",
      "typeName": "Tapez {{name}} pour confirmer",
      "deleteAction": "Supprimer définitivement",
      "unlinkAction": "Retirer",
      "deleted": "Le compte de {{name}} a été supprimé.",
      "unlinked": "{{name}} a été retiré(e) de votre espace."
    }
  },
  "notifications": {
    "type": {
      "MEMBER_ACCOUNT_DELETED": "Le parent de {{student}} a supprimé son compte : {{student}} ne fait plus partie du groupe {{group}}."
    },
    "pref": {
      "MEMBER_ACCOUNT_DELETED": "Compte d’élève supprimé par un parent"
    }
  }
}
```

Créer `"${TMPDIR:-/tmp}/i18n-t3-ar.json"` :

```json
{
  "parent": {
    "remove": {
      "delete": "حذف الحساب",
      "unlink": "إزالة من فضائي",
      "deleteNamed": "حذف حساب {{name}}",
      "unlinkNamed": "إزالة {{name}} من فضائي",
      "deleteTitle": "حذف حساب {{name}}؟",
      "unlinkTitle": "إزالة {{name}} من فضائكم؟",
      "deleteText": "سيتمّ نهائيًا حذف حساب {{name}} وتقدّمه وحضوره ومجموعاته.",
      "unlinkText": "لن يظهر {{name}} بعد الآن في فضائكم. لا يُحذف حسابه.",
      "typeName": "اكتبوا {{name}} للتأكيد",
      "deleteAction": "حذف نهائي",
      "unlinkAction": "إزالة",
      "deleted": "تمّ حذف حساب {{name}}.",
      "unlinked": "تمّت إزالة {{name}} من فضائكم."
    }
  },
  "notifications": {
    "type": {
      "MEMBER_ACCOUNT_DELETED": "حذف وليّ أمر {{student}} حسابه: لم يعد {{student}} ضمن المجموعة {{group}}."
    },
    "pref": {
      "MEMBER_ACCOUNT_DELETED": "حذف حساب تلميذ من قِبل وليّ أمره"
    }
  }
}
```

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/fr.json "${TMPDIR:-/tmp}/i18n-t3-fr.json"
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/ar.json "${TMPDIR:-/tmp}/i18n-t3-ar.json"
```

Expected : deux lignes « clés ajoutées », aucune erreur « clé déjà présente ».

- [ ] **Step 8: Build et contrôles**

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
grep -rn "innerHTML\|bypassSecurityTrust" src/app/features/parent src/app/features/onboarding     # vide
grep -rn "removeChild(" src/app --include='*.ts' | grep -v spec                                        # parent.api.ts et child-remove-sheet.component.ts
```

Expected : build réussi, `Initial total` **568,57 kB** ; greps conformes.

- [ ] **Step 9: Parcours manuel (backend des tâches 1 et 2 lancé)**

1. Parent, `/parent`, enfant créé par lui : « Supprimer le compte » → feuille rouge ; bouton inactif tant que le prénom n'est pas tapé (essayer « YASMINE », « yas mine » : acceptés ; « Yasmin » : refusé) ; Échap ferme sans rien faire ; confirmer → l'enfant disparaît, toast, focus sur « Mes enfants » (lecteur d'écran : titre annoncé).
2. Parent lié par code à un élève inscrit seul : « Retirer de mon espace » → feuille sans saisie, texte « Son compte n'est pas supprimé » ; confirmer → toast « … retiré(e) de votre espace ».
3. Assistant parent (`/welcome` ou nouveau compte) : bouton poubelle sur la ligne d'un enfant (libellé lu : « Supprimer le compte de {prénom} »), même feuille, focus rendu au titre de l'étape.
4. Réseau coupé (outils du navigateur) pendant la confirmation : message d'erreur dans la feuille, saisie conservée, nouvel essai possible.
5. Prof du groupe de l'enfant supprimé : la cloche affiche « Le parent de {prénom} a supprimé son compte : {prénom} ne fait plus partie du groupe {groupe}. » ; réglages de notifications du profil : ligne « Compte d'élève supprimé par un parent ».
6. Les mêmes écrans en arabe (RTL, vouvoiement pluriel) et sur mobile (feuille du bas, cibles ≥ 44 px).

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-frontend` — créé : `src/app/features/parent/child-remove-sheet.component.ts` ; modifiés : `src/app/features/parent/parent.api.ts`, `src/app/features/parent/children.page.ts`, `src/app/features/onboarding/parent-children-step.component.ts`, `src/app/core/notifications/notification-text.ts`, `src/app/core/notifications/notification-prefs.component.ts`, `public/i18n/fr.json`, `public/i18n/ar.json`.
- `elearn-backend`, `elearn-infra` : aucun.

# Livraison 2 : vitrine du prof et annuaire

## Task 4: Backend — vitrine (V20, entités, endpoints prof, annuaire, lecture filtrée selon le lecteur, masquage admin, lien depuis les groupes), OpenAPI et types

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V20__identity_teacher_showcase.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/TeachingMode.java`, `ShowcaseStatus.java`, `TeacherShowcases.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/internal/TeacherShowcase.java`, `ShowcaseDiploma.java`, `ShowcaseExperience.java`, `TeacherShowcaseRepository.java`, `ShowcaseDirectory.java`, `DirectoryRateLimiter.java`, `ShowcaseService.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/web/ShowcaseDiplomaItem.java`, `ShowcaseExperienceItem.java`, `UpdateShowcaseRequest.java`, `ShowcaseView.java`, `ShowcaseContact.java`, `PublicShowcaseView.java`, `TeacherCard.java`, `TeacherDirectoryPage.java`, `ShowcaseController.java`, `TeacherDirectoryController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/internal/PhoneNumbers.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/shared/ErrorCode.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/admin/web/AdminTeacherView.java`, `AdminTeachersController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/web/GroupView.java`, `groups/internal/GroupViews.java`
- Modify (régénérés) : `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`

**Interfaces:**
- Consumes (existant) :
  - `CurrentUser.id()`, `hasRole(Role)`, `requireRole(Role)` ; `AgePolicy.isMinor(int birthYear, Clock)` ;
  - `AvatarFiles.readUrl(UUID) : Optional<String>` (chantier précédent) ; `AppUser.getAvatarFileId/getDisplayName/getStatus` ; `TeacherProfile.getSubjects/getLevels/getCity/getBio` ; `StudentProfile.getBirthYear` ;
  - `PhoneNumbers.normalizeTunisian(String)` (devient une surcharge) ; `UserDirectory.findTeacher(String)`, `searchTeachers(String, int)` ; `AuditLog.record(actor, action, target, details)` ; `PlanService.currentPlan(String)`.
- Produces :
  - SQL : `teacher_showcase`, `showcase_diploma`, `showcase_experience` (spec §3.1) ;
  - `enum TeachingMode { ONLINE, IN_PERSON, AT_HOME }`, `enum ShowcaseStatus { NONE, DRAFT, PUBLISHED, HIDDEN }` (paquet `tn.elearn.identity`) ;
  - service public `TeacherShowcases` : `Set<String> publishedAmong(Collection<String> teacherIds)`, `Map<String, ShowcaseStatus> statuses(Collection<String> teacherIds)`, `ShowcaseStatus setHiddenByAdmin(String teacherId, boolean hidden)` ;
  - `ShowcaseService` : `mine(CurrentUser)`, `update(CurrentUser, UpdateShowcaseRequest)`, `publish(CurrentUser)`, `unpublish(CurrentUser)` → `ShowcaseView` ; `read(CurrentUser reader, String teacherId) : PublicShowcaseView` ; `search(CurrentUser, String subject, SchoolLevel level, String city, String q, int page) : TeacherDirectoryPage` ;
  - `PhoneNumbers.normalizeTunisian(String raw, String field)` ; `ErrorCode.SHOWCASE_INCOMPLETE` (400, propriété `missing: string[]`) ;
  - DTO :
    - `UpdateShowcaseRequest(headline? ≤120, about? ≤2000, teachingModes?: TeachingMode[] ≤3, priceNote? ≤120, contactWhatsapp? ≤32, contactPhone? ≤32, contactEmail? ≤254 e-mail, showWhatsapp, showPhone, showEmail, diplomas?: ShowcaseDiplomaItem[] ≤20, experiences?: ShowcaseExperienceItem[] ≤20)` ;
    - `ShowcaseDiplomaItem(title ≤160, institution? ≤160, year?)` ; `ShowcaseExperienceItem(role ≤160, organization? ≤160, startYear, endYear?, description? ≤500)` ;
    - `ShowcaseView(teacherId, displayName, avatarUrl?, city?, subjects[], levels[], bio?, status: ShowcaseStatus, headline?, about?, teachingModes[], priceNote?, contactWhatsapp?, contactPhone?, contactEmail?, showWhatsapp, showPhone, showEmail, diplomas[], experiences[], missing: string[], updatedAt)` ;
    - `PublicShowcaseView(teacherId, displayName, avatarUrl?, headline?, about?, city?, subjects[], levels[], teachingModes[], priceNote?, diplomas[], experiences[], contact: ShowcaseContact, preview, published, updatedAt)` ;
    - `ShowcaseContact(visible, reason?: 'MINOR', whatsapp?, phone?, email?)` ;
    - `TeacherCard(id, displayName, avatarUrl?, headline?, subjects[], levels[], city?, teachingModes[])` (aucun contact) ; `TeacherDirectoryPage(items: TeacherCard[], page, hasMore)` ;
    - `AdminTeacherView(…, showcaseStatus: ShowcaseStatus)` ; `GroupView(…, teacherShowcasePublished: boolean, …)` ;
  - endpoints :

    | Méthode | Chemin | operationId | Corps / paramètres | Réponse |
    |---|---|---|---|---|
    | `GET` | `/api/me/showcase` | `getMyShowcase` | — | `ShowcaseView` (créée vide à la 1ʳᵉ lecture ; rôle TEACHER) |
    | `PUT` | `/api/me/showcase` | `updateMyShowcase` | `UpdateShowcaseRequest` | `ShowcaseView` |
    | `POST` | `/api/me/showcase/publish` | `publishMyShowcase` | — | `ShowcaseView` ou 400 `SHOWCASE_INCOMPLETE` |
    | `POST` | `/api/me/showcase/unpublish` | `unpublishMyShowcase` | — | `ShowcaseView` |
    | `GET` | `/api/teachers` | `searchTeacherDirectory` | `subject?`, `level?: SchoolLevel`, `city?`, `q?`, `page=0` | `TeacherDirectoryPage` ; 429 `RATE_LIMITED` |
    | `GET` | `/api/teachers/{teacherId}` | `getTeacherShowcase` | — | `PublicShowcaseView` ; 404 `NOT_FOUND` |
    | `POST` | `/api/admin/teachers/{teacherId}/showcase/hide` | `hideTeacherShowcase` | — | `AdminTeacherView` (PLATFORM_ADMIN) |
    | `POST` | `/api/admin/teachers/{teacherId}/showcase/unhide` | `unhideTeacherShowcase` | — | `AdminTeacherView` |

  - alias TypeScript (tâches 5 et 6) : `ShowcaseView`, `UpdateShowcaseRequest`, `ShowcaseDiplomaItem`, `ShowcaseExperienceItem`, `ShowcaseStatus`, `TeachingMode`, `PublicShowcaseView`, `ShowcaseContact`, `TeacherCard`, `TeacherDirectoryPage`.

- [ ] **Step 1: Branche (lecture seule)**

```bash
git -C /Users/amine/Desktop/elearn/elearn-backend branch --show-current     # feature/espaces-utilisateurs
```

- [ ] **Step 2: Migration V20**

Créer `src/main/resources/db/migration/V20__identity_teacher_showcase.sql` :

```sql
-- Vitrine du prof (spec 2026-10-12 §3.1), module identity comme le profil prof. Non publiée par défaut ; masquable par
-- l'admin. Diplômes et parcours : ordre = position (remplacés en bloc par PUT /api/me/showcase).
create table teacher_showcase (
    teacher_id       varchar(64)   primary key references app_user (id),
    published        boolean       not null default false,
    hidden_by_admin  boolean       not null default false,
    headline         varchar(120),
    about            varchar(2000),
    teaching_modes   varchar(40)[] not null default '{}',
    price_note       varchar(120),
    contact_whatsapp varchar(16),
    contact_phone    varchar(16),
    contact_email    varchar(254),
    show_whatsapp    boolean       not null default false,
    show_phone       boolean       not null default false,
    show_email       boolean       not null default false,
    updated_at       timestamptz   not null
);

-- annuaire : vitrines visibles, les plus récemment mises à jour d'abord
create index idx_teacher_showcase_listed on teacher_showcase (updated_at desc) where published and not hidden_by_admin;

create table showcase_diploma (
    id          uuid         primary key,
    teacher_id  varchar(64)  not null references teacher_showcase (teacher_id) on delete cascade,
    position    int          not null,
    title       varchar(160) not null,
    institution varchar(160),
    year        int
);

create index idx_showcase_diploma_teacher on showcase_diploma (teacher_id, position);

create table showcase_experience (
    id           uuid         primary key,
    teacher_id   varchar(64)  not null references teacher_showcase (teacher_id) on delete cascade,
    position     int          not null,
    role         varchar(160) not null,
    organization varchar(160),
    start_year   int          not null,
    end_year     int,
    description  varchar(500),
    check (end_year is null or end_year >= start_year)
);

create index idx_showcase_experience_teacher on showcase_experience (teacher_id, position);
```

- [ ] **Step 3: Énumérations publiques**

`src/main/java/tn/elearn/identity/TeachingMode.java` :

```java
package tn.elearn.identity;

/** Modalités de cours affichées sur la vitrine du prof. */
public enum TeachingMode { ONLINE, IN_PERSON, AT_HOME }
```

`src/main/java/tn/elearn/identity/ShowcaseStatus.java` :

```java
package tn.elearn.identity;

/** État de la vitrine d'un prof : aucune, brouillon, publiée, masquée par l'admin (prioritaire). */
public enum ShowcaseStatus { NONE, DRAFT, PUBLISHED, HIDDEN }
```

- [ ] **Step 4: Entités et dépôt**

`src/main/java/tn/elearn/identity/internal/ShowcaseDiploma.java` :

```java
package tn.elearn.identity.internal;

import jakarta.persistence.*;
import java.util.UUID;

@Entity
@Table(name = "showcase_diploma")
public class ShowcaseDiploma {

    @Id
    private UUID id;

    @Column(nullable = false)
    private int position;

    @Column(nullable = false)
    private String title;

    private String institution;

    private Integer year;

    protected ShowcaseDiploma() {}

    public ShowcaseDiploma(int position, String title, String institution, Integer year) {
        this.id = UUID.randomUUID();
        this.position = position;
        this.title = title;
        this.institution = institution;
        this.year = year;
    }

    public int getPosition() { return position; }
    public String getTitle() { return title; }
    public String getInstitution() { return institution; }
    public Integer getYear() { return year; }
}
```

`src/main/java/tn/elearn/identity/internal/ShowcaseExperience.java` :

```java
package tn.elearn.identity.internal;

import jakarta.persistence.*;
import java.util.UUID;

@Entity
@Table(name = "showcase_experience")
public class ShowcaseExperience {

    @Id
    private UUID id;

    @Column(nullable = false)
    private int position;

    @Column(nullable = false)
    private String role;

    private String organization;

    @Column(name = "start_year", nullable = false)
    private int startYear;

    /** null = aujourd'hui (poste en cours). */
    @Column(name = "end_year")
    private Integer endYear;

    private String description;

    protected ShowcaseExperience() {}

    public ShowcaseExperience(int position, String role, String organization, int startYear, Integer endYear, String description) {
        this.id = UUID.randomUUID();
        this.position = position;
        this.role = role;
        this.organization = organization;
        this.startYear = startYear;
        this.endYear = endYear;
        this.description = description;
    }

    public int getPosition() { return position; }
    public String getRole() { return role; }
    public String getOrganization() { return organization; }
    public int getStartYear() { return startYear; }
    public Integer getEndYear() { return endYear; }
    public String getDescription() { return description; }
}
```

`src/main/java/tn/elearn/identity/internal/TeacherShowcase.java` (même schéma de colonne tableau que `TeacherProfile` ; listes en `@OneToMany` unidirectionnel avec `orphanRemoval`, validées par Hibernate au démarrage) :

```java
package tn.elearn.identity.internal;

import jakarta.persistence.*;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;
import tn.elearn.identity.ShowcaseStatus;

/** Vitrine du prof (spec 2026-10-12 §3.1) : créée vide à la première lecture, non publiée par défaut. */
@Entity
@Table(name = "teacher_showcase")
public class TeacherShowcase {

    @Id
    @Column(name = "teacher_id")
    private String teacherId;

    @Column(nullable = false)
    private boolean published;

    @Column(name = "hidden_by_admin", nullable = false)
    private boolean hiddenByAdmin;

    private String headline;

    private String about;

    /** Valeurs de TeachingMode, dans l'ordre de l'énumération. */
    @JdbcTypeCode(SqlTypes.ARRAY)
    @Column(name = "teaching_modes", columnDefinition = "varchar(40)[]", nullable = false)
    private List<String> teachingModes = new ArrayList<>();

    @Column(name = "price_note")
    private String priceNote;

    @Column(name = "contact_whatsapp")
    private String contactWhatsapp;

    @Column(name = "contact_phone")
    private String contactPhone;

    @Column(name = "contact_email")
    private String contactEmail;

    @Column(name = "show_whatsapp", nullable = false)
    private boolean showWhatsapp;

    @Column(name = "show_phone", nullable = false)
    private boolean showPhone;

    @Column(name = "show_email", nullable = false)
    private boolean showEmail;

    @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    @OneToMany(cascade = CascadeType.ALL, orphanRemoval = true)
    @JoinColumn(name = "teacher_id", nullable = false)
    @OrderBy("position")
    private List<ShowcaseDiploma> diplomas = new ArrayList<>();

    @OneToMany(cascade = CascadeType.ALL, orphanRemoval = true)
    @JoinColumn(name = "teacher_id", nullable = false)
    @OrderBy("position")
    private List<ShowcaseExperience> experiences = new ArrayList<>();

    protected TeacherShowcase() {}

    public TeacherShowcase(String teacherId, Instant now) {
        this.teacherId = teacherId;
        this.updatedAt = now;
    }

    public String getTeacherId() { return teacherId; }
    public boolean isPublished() { return published; }
    public boolean isHiddenByAdmin() { return hiddenByAdmin; }
    public String getHeadline() { return headline; }
    public String getAbout() { return about; }
    public List<String> getTeachingModes() { return List.copyOf(teachingModes); }
    public String getPriceNote() { return priceNote; }
    public String getContactWhatsapp() { return contactWhatsapp; }
    public String getContactPhone() { return contactPhone; }
    public String getContactEmail() { return contactEmail; }
    public boolean isShowWhatsapp() { return showWhatsapp; }
    public boolean isShowPhone() { return showPhone; }
    public boolean isShowEmail() { return showEmail; }
    public Instant getUpdatedAt() { return updatedAt; }
    public List<ShowcaseDiploma> getDiplomas() { return List.copyOf(diplomas); }
    public List<ShowcaseExperience> getExperiences() { return List.copyOf(experiences); }

    /** Visible dans l'annuaire et par les autres utilisateurs. */
    public boolean isListed() { return published && !hiddenByAdmin; }

    public ShowcaseStatus status() {
        if (hiddenByAdmin) return ShowcaseStatus.HIDDEN;
        return published ? ShowcaseStatus.PUBLISHED : ShowcaseStatus.DRAFT;
    }

    public void describe(String headline, String about, List<String> teachingModes, String priceNote, Instant now) {
        this.headline = headline;
        this.about = about;
        this.teachingModes = new ArrayList<>(teachingModes);
        this.priceNote = priceNote;
        this.updatedAt = now;
    }

    public void changeContacts(String whatsapp, boolean showWhatsapp, String phone, boolean showPhone, String email, boolean showEmail) {
        this.contactWhatsapp = whatsapp;
        this.showWhatsapp = showWhatsapp;
        this.contactPhone = phone;
        this.showPhone = showPhone;
        this.contactEmail = email;
        this.showEmail = showEmail;
    }

    /** Remplace les listes (l'ordre reçu donne la position) ; les anciennes lignes sont supprimées (orphanRemoval). */
    public void replaceDiplomas(List<ShowcaseDiploma> items) {
        diplomas.clear();
        diplomas.addAll(items);
    }

    public void replaceExperiences(List<ShowcaseExperience> items) {
        experiences.clear();
        experiences.addAll(items);
    }

    public void publish(Instant now) {
        this.published = true;
        this.updatedAt = now;
    }

    public void unpublish() { this.published = false; }

    public void hideByAdmin(boolean hidden) { this.hiddenByAdmin = hidden; }
}
```

`src/main/java/tn/elearn/identity/internal/TeacherShowcaseRepository.java` :

```java
package tn.elearn.identity.internal;

import org.springframework.data.jpa.repository.JpaRepository;

public interface TeacherShowcaseRepository extends JpaRepository<TeacherShowcase, String> {}
```

- [ ] **Step 5: Service public pour les autres modules**

`src/main/java/tn/elearn/identity/TeacherShowcases.java` :

```java
package tn.elearn.identity;

import java.util.Collection;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.internal.TeacherShowcase;
import tn.elearn.identity.internal.TeacherShowcaseRepository;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** État des vitrines de profs, pour les autres modules (liens depuis les groupes, modération par l'admin). */
@Service
@Transactional(readOnly = true)
public class TeacherShowcases {

    private final TeacherShowcaseRepository showcases;

    TeacherShowcases(TeacherShowcaseRepository showcases) {
        this.showcases = showcases;
    }

    /** Profs dont la vitrine est publiée et non masquée. */
    public Set<String> publishedAmong(Collection<String> teacherIds) {
        if (teacherIds.isEmpty()) return Set.of();
        return showcases.findAllById(teacherIds).stream().filter(TeacherShowcase::isListed)
                .map(TeacherShowcase::getTeacherId).collect(Collectors.toSet());
    }

    /** État par prof ; un prof sans vitrine n'a pas d'entrée (NONE). */
    public Map<String, ShowcaseStatus> statuses(Collection<String> teacherIds) {
        if (teacherIds.isEmpty()) return Map.of();
        return showcases.findAllById(teacherIds).stream()
                .collect(Collectors.toMap(TeacherShowcase::getTeacherId, TeacherShowcase::status));
    }

    /** Masque ou réaffiche la vitrine (admin plateforme) ; NOT_FOUND si le prof n'en a pas. Renvoie le nouvel état. */
    @Transactional
    public ShowcaseStatus setHiddenByAdmin(String teacherId, boolean hidden) {
        TeacherShowcase showcase = showcases.findById(teacherId).orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        showcase.hideByAdmin(hidden);
        return showcase.status();
    }
}
```

- [ ] **Step 6: Téléphones (nom du champ en erreur), code d'erreur**

```diff
--- a/src/main/java/tn/elearn/identity/internal/PhoneNumbers.java
+++ b/src/main/java/tn/elearn/identity/internal/PhoneNumbers.java
@@ -18,10 +18,15 @@
      * facultatif. Autre format : VALIDATION_FAILED avec la propriété field=phone.
      */
     static String normalizeTunisian(String raw) {
+        return normalizeTunisian(raw, "phone");
+    }
+
+    /** Comme normalizeTunisian(raw), l'erreur portant le nom du champ donné (ex. contactWhatsapp). */
+    static String normalizeTunisian(String raw, String field) {
         if (raw == null || raw.isBlank()) return null;
         Matcher m = TUNISIAN.matcher(raw.replaceAll("[\\s.()\\-]", ""));
         if (!m.matches()) {
-            throw new BusinessException(ErrorCode.VALIDATION_FAILED, "phone must be +216 followed by 8 digits", Map.of("field", "phone"));
+            throw new BusinessException(ErrorCode.VALIDATION_FAILED, field + " must be +216 followed by 8 digits", Map.of("field", field));
         }
         return "+216" + m.group(1);
     }
```

```diff
--- a/src/main/java/tn/elearn/shared/ErrorCode.java
+++ b/src/main/java/tn/elearn/shared/ErrorCode.java
@@ -47,6 +47,7 @@
     FILE_TYPE_NOT_ALLOWED(HttpStatus.UNSUPPORTED_MEDIA_TYPE),
     STALE_LESSON(HttpStatus.CONFLICT),
     INVALID_BLOCKS(HttpStatus.BAD_REQUEST),
+    SHOWCASE_INCOMPLETE(HttpStatus.BAD_REQUEST),
     INTERNAL_ERROR(HttpStatus.INTERNAL_SERVER_ERROR);
 
     private final HttpStatus status;
```

- [ ] **Step 7: DTO**

`src/main/java/tn/elearn/identity/web/ShowcaseDiplomaItem.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/** Diplôme de la vitrine (année 1950 à l'année en cours, contrôlée par le service). */
public record ShowcaseDiplomaItem(
        @NotBlank @Size(max = 160) String title,
        @Schema(nullable = true) @Size(max = 160) String institution,
        @Schema(nullable = true) Integer year) {}
```

`src/main/java/tn/elearn/identity/web/ShowcaseExperienceItem.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

/** Étape du parcours ; endYear null = poste en cours. Années 1950 à l'année en cours, endYear ≥ startYear. */
public record ShowcaseExperienceItem(
        @NotBlank @Size(max = 160) String role,
        @Schema(nullable = true) @Size(max = 160) String organization,
        @NotNull Integer startYear,
        @Schema(nullable = true) Integer endYear,
        @Schema(nullable = true) @Size(max = 500) String description) {}
```

`src/main/java/tn/elearn/identity/web/UpdateShowcaseRequest.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import tn.elearn.identity.TeachingMode;

/**
 * PUT /api/me/showcase : remplace toute la vitrine (champ null = vidé, liste null = vide ; ordre des listes = position).
 * Téléphones tunisiens normalisés (+216XXXXXXXX) ; un canal affiché (show*) exige sa valeur.
 */
public record UpdateShowcaseRequest(
        @Schema(nullable = true) @Size(max = 120) String headline,
        @Schema(nullable = true) @Size(max = 2000) String about,
        @Schema(nullable = true) @Size(max = 3) List<@NotNull TeachingMode> teachingModes,
        @Schema(nullable = true) @Size(max = 120) String priceNote,
        @Schema(nullable = true) @Size(max = 32) String contactWhatsapp,
        @Schema(nullable = true) @Size(max = 32) String contactPhone,
        @Schema(nullable = true) @Size(max = 254) @Email String contactEmail,
        boolean showWhatsapp,
        boolean showPhone,
        boolean showEmail,
        @Schema(nullable = true) @Size(max = 20) List<@NotNull @Valid ShowcaseDiplomaItem> diplomas,
        @Schema(nullable = true) @Size(max = 20) List<@NotNull @Valid ShowcaseExperienceItem> experiences) {}
```

`src/main/java/tn/elearn/identity/web/ShowcaseView.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.List;
import tn.elearn.identity.ShowcaseStatus;
import tn.elearn.identity.TeachingMode;

/** Vitrine complète du prof connecté (éditeur « Ma vitrine »), avec les éléments repris de son profil. */
public record ShowcaseView(
        String teacherId,
        String displayName,
        @Schema(nullable = true, description = "URL de lecture de la photo de profil (présignée, 2 h)") String avatarUrl,
        @Schema(nullable = true) String city,
        List<String> subjects,
        List<String> levels,
        @Schema(nullable = true, description = "Présentation courte de l'assistant d'arrivée") String bio,
        ShowcaseStatus status,
        @Schema(nullable = true) String headline,
        @Schema(nullable = true) String about,
        List<TeachingMode> teachingModes,
        @Schema(nullable = true) String priceNote,
        @Schema(nullable = true) String contactWhatsapp,
        @Schema(nullable = true) String contactPhone,
        @Schema(nullable = true) String contactEmail,
        boolean showWhatsapp,
        boolean showPhone,
        boolean showEmail,
        List<ShowcaseDiplomaItem> diplomas,
        List<ShowcaseExperienceItem> experiences,
        @Schema(description = "Ce qui manque pour publier : photoOrHeadline, subjects, about") List<String> missing,
        Instant updatedAt) {}
```

`src/main/java/tn/elearn/identity/web/ShowcaseContact.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;

/**
 * Contacts d'une vitrine selon le lecteur : visibles (seulement les canaux que le prof affiche) pour un parent, un prof,
 * un admin ou un élève majeur ; jamais transmis à un élève mineur (visible=false, reason=MINOR).
 */
public record ShowcaseContact(
        boolean visible,
        @Schema(nullable = true) ContactHiddenReason reason,
        @Schema(nullable = true, description = "+216XXXXXXXX") String whatsapp,
        @Schema(nullable = true, description = "+216XXXXXXXX") String phone,
        @Schema(nullable = true) String email) {

    public enum ContactHiddenReason { MINOR }

    public static ShowcaseContact hiddenForMinor() {
        return new ShowcaseContact(false, ContactHiddenReason.MINOR, null, null, null);
    }
}
```

`src/main/java/tn/elearn/identity/web/PublicShowcaseView.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.time.Instant;
import java.util.List;
import tn.elearn.identity.TeachingMode;

/** Vitrine telle que la voit un autre utilisateur (ou le prof lui-même en aperçu). Contacts filtrés côté serveur. */
public record PublicShowcaseView(
        String teacherId,
        String displayName,
        @Schema(nullable = true, description = "URL de lecture de la photo de profil (présignée, 2 h)") String avatarUrl,
        @Schema(nullable = true) String headline,
        @Schema(nullable = true, description = "Présentation longue, ou à défaut la présentation courte du profil") String about,
        @Schema(nullable = true) String city,
        List<String> subjects,
        List<String> levels,
        List<TeachingMode> teachingModes,
        @Schema(nullable = true) String priceNote,
        List<ShowcaseDiplomaItem> diplomas,
        List<ShowcaseExperienceItem> experiences,
        ShowcaseContact contact,
        @Schema(description = "Vrai si le lecteur est le prof lui-même (aperçu, éventuellement non publié)") boolean preview,
        boolean published,
        Instant updatedAt) {}
```

`src/main/java/tn/elearn/identity/web/TeacherCard.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.util.List;
import tn.elearn.identity.TeachingMode;

/** Carte de l'annuaire des profs. */
public record TeacherCard(
        String id,
        String displayName,
        @Schema(nullable = true, description = "URL de lecture de la photo de profil (présignée, 2 h)") String avatarUrl,
        @Schema(nullable = true) String headline,
        List<String> subjects,
        List<String> levels,
        @Schema(nullable = true) String city,
        List<TeachingMode> teachingModes) {}
```

`src/main/java/tn/elearn/identity/web/TeacherDirectoryPage.java` :

```java
package tn.elearn.identity.web;

import java.util.List;

/** Page de l'annuaire (20 cartes au plus, numérotée à partir de 0) ; hasMore : une page suivante existe. */
public record TeacherDirectoryPage(List<TeacherCard> items, int page, boolean hasMore) {}
```

- [ ] **Step 8: Requête de l'annuaire et limite de débit**

`src/main/java/tn/elearn/identity/internal/ShowcaseDirectory.java` (SQL construit seulement avec des fragments constants ; toutes les valeurs passent en paramètres nommés) :

```java
package tn.elearn.identity.internal;

import java.sql.Array;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.UUID;
import org.springframework.jdbc.core.namedparam.MapSqlParameterSource;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.stereotype.Component;
import tn.elearn.identity.SchoolLevel;

/**
 * Requête de l'annuaire : vitrines publiées et non masquées de profs actifs, filtrées (matière, niveau, ville, texte libre,
 * sans tenir compte de la casse), les plus récemment mises à jour d'abord. Une ligne de plus que la page pour savoir s'il
 * en reste. Les filtres absents ne figurent pas dans la requête (pas de paramètre null non typé pour PostgreSQL).
 */
@Component
class ShowcaseDirectory {

    record Row(String id, String displayName, UUID avatarFileId, String headline, List<String> subjects, List<String> levels,
               String city, List<String> teachingModes) {}

    private final NamedParameterJdbcTemplate jdbc;

    ShowcaseDirectory(NamedParameterJdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    List<Row> search(String subject, SchoolLevel level, String city, String query, int offset, int limit) {
        StringBuilder sql = new StringBuilder("""
                select u.id, u.display_name, u.avatar_file_id, s.headline, s.teaching_modes, t.subjects, t.levels, t.city
                from teacher_showcase s
                join app_user u on u.id = s.teacher_id
                join teacher_profile t on t.user_id = s.teacher_id
                where s.published and not s.hidden_by_admin and u.status = 'ACTIVE'
                """);
        MapSqlParameterSource params = new MapSqlParameterSource().addValue("offset", offset).addValue("limit", limit);
        if (subject != null) {
            sql.append(" and exists (select 1 from unnest(t.subjects) x where lower(x) like :subject escape '\\')");
            params.addValue("subject", contains(subject));
        }
        if (level != null) {
            sql.append(" and :level = any(t.levels)");
            params.addValue("level", level.name());
        }
        if (city != null) {
            sql.append(" and lower(coalesce(t.city, '')) like :city escape '\\'");
            params.addValue("city", contains(city));
        }
        if (query != null) {
            sql.append("""
                     and (lower(u.display_name) like :q escape '\\'
                          or lower(coalesce(s.headline, '')) like :q escape '\\'
                          or exists (select 1 from unnest(t.subjects) x where lower(x) like :q escape '\\'))""");
            params.addValue("q", contains(query));
        }
        sql.append(" order by s.updated_at desc, s.teacher_id offset :offset limit :limit");
        return jdbc.query(sql.toString(), params, (rs, i) -> new Row(rs.getString("id"), rs.getString("display_name"),
                rs.getObject("avatar_file_id", UUID.class), rs.getString("headline"), strings(rs, "subjects"), strings(rs, "levels"),
                rs.getString("city"), strings(rs, "teaching_modes")));
    }

    /** Motif LIKE « contient », en minuscules, jokers de l'utilisateur échappés. */
    static String contains(String raw) {
        String escaped = raw.trim().toLowerCase(Locale.ROOT).replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_");
        return "%" + escaped + "%";
    }

    private static List<String> strings(ResultSet rs, String column) throws SQLException {
        Array array = rs.getArray(column);
        if (array == null) return List.of();
        return new ArrayList<>(Arrays.asList((String[]) array.getArray()));
    }
}
```

`src/main/java/tn/elearn/identity/internal/DirectoryRateLimiter.java` :

```java
package tn.elearn.identity.internal;

import java.time.Clock;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.stereotype.Component;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/**
 * 60 recherches dans l'annuaire par minute et par utilisateur (spec 2026-10-12 §4). Même mécanisme que
 * courses.internal.SaveRateLimiter (aucun limiteur générique dans le projet) : compteur en mémoire par minute
 * calendaire, propre à chaque instance.
 */
@Component
class DirectoryRateLimiter {

    static final int MAX_PER_MINUTE = 60;
    private static final int CLEANUP_THRESHOLD = 10_000;

    private final Clock clock;
    /** utilisateur → {minute, nombre}. */
    private final ConcurrentHashMap<String, long[]> windows = new ConcurrentHashMap<>();

    DirectoryRateLimiter(Clock clock) {
        this.clock = clock;
    }

    void check(String userId) {
        long minute = clock.millis() / 60_000;
        long[] window = windows.compute(userId, (key, current) ->
                current == null || current[0] != minute ? new long[] {minute, 1} : new long[] {minute, current[1] + 1});
        if (windows.size() > CLEANUP_THRESHOLD) windows.entrySet().removeIf(e -> e.getValue()[0] != minute);
        if (window[1] > MAX_PER_MINUTE) throw new BusinessException(ErrorCode.RATE_LIMITED, "Too many directory searches, wait a moment");
    }
}
```

- [ ] **Step 9: Service de la vitrine**

`src/main/java/tn/elearn/identity/internal/ShowcaseService.java` :

```java
package tn.elearn.identity.internal;

import java.time.Clock;
import java.time.Year;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.stream.IntStream;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.AgePolicy;
import tn.elearn.identity.AvatarFiles;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.Role;
import tn.elearn.identity.SchoolLevel;
import tn.elearn.identity.TeachingMode;
import tn.elearn.identity.web.PublicShowcaseView;
import tn.elearn.identity.web.ShowcaseContact;
import tn.elearn.identity.web.ShowcaseDiplomaItem;
import tn.elearn.identity.web.ShowcaseExperienceItem;
import tn.elearn.identity.web.ShowcaseView;
import tn.elearn.identity.web.TeacherCard;
import tn.elearn.identity.web.TeacherDirectoryPage;
import tn.elearn.identity.web.UpdateShowcaseRequest;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/**
 * Vitrine du prof (spec 2026-10-12 §3) : édition et publication par le prof, lecture filtrée selon le lecteur, annuaire.
 * Aucun contact n'est renvoyé à un élève mineur : le filtrage est fait ici, pas à l'affichage.
 */
@Service
@Transactional
public class ShowcaseService {

    static final int PAGE_SIZE = 20;
    /** Pas d'export : l'annuaire s'arrête à 50 pages (1 000 cartes). */
    static final int MAX_PAGE = 49;
    static final int MIN_YEAR = 1950;

    private final TeacherShowcaseRepository showcases;
    private final TeacherProfileRepository teachers;
    private final StudentProfileRepository students;
    private final AppUserRepository users;
    private final AvatarFiles avatars;
    private final ShowcaseDirectory directory;
    private final DirectoryRateLimiter rateLimiter;
    private final Clock clock;

    ShowcaseService(TeacherShowcaseRepository showcases, TeacherProfileRepository teachers, StudentProfileRepository students,
                    AppUserRepository users, AvatarFiles avatars, ShowcaseDirectory directory, DirectoryRateLimiter rateLimiter,
                    Clock clock) {
        this.showcases = showcases;
        this.teachers = teachers;
        this.students = students;
        this.users = users;
        this.avatars = avatars;
        this.directory = directory;
        this.rateLimiter = rateLimiter;
        this.clock = clock;
    }

    // ---- prof : « Ma vitrine »

    /** Vitrine du prof connecté, créée vide (brouillon) à la première lecture. */
    public ShowcaseView mine(CurrentUser user) {
        return view(requireOwn(user));
    }

    /** Remplace toute la vitrine ; une vitrine publiée le reste (le prof la retire explicitement). */
    public ShowcaseView update(CurrentUser user, UpdateShowcaseRequest request) {
        TeacherShowcase showcase = requireOwn(user);
        String whatsapp = PhoneNumbers.normalizeTunisian(request.contactWhatsapp(), "contactWhatsapp");
        String phone = PhoneNumbers.normalizeTunisian(request.contactPhone(), "contactPhone");
        String email = blankToNull(request.contactEmail());
        requireValueIfShown(request.showWhatsapp(), whatsapp, "contactWhatsapp");
        requireValueIfShown(request.showPhone(), phone, "contactPhone");
        requireValueIfShown(request.showEmail(), email, "contactEmail");
        List<ShowcaseDiplomaItem> diplomas = Objects.requireNonNullElse(request.diplomas(), List.of());
        List<ShowcaseExperienceItem> experiences = Objects.requireNonNullElse(request.experiences(), List.of());
        int currentYear = Year.now(clock).getValue();
        for (int i = 0; i < diplomas.size(); i++) {
            Integer year = diplomas.get(i).year();
            if (year != null) requireYear(year, currentYear, "diplomas[" + i + "].year");
        }
        for (int i = 0; i < experiences.size(); i++) {
            ShowcaseExperienceItem e = experiences.get(i);
            requireYear(e.startYear(), currentYear, "experiences[" + i + "].startYear");
            if (e.endYear() != null) {
                requireYear(e.endYear(), currentYear, "experiences[" + i + "].endYear");
                if (e.endYear() < e.startYear()) invalid("experiences[" + i + "].endYear", "endYear must not be before startYear");
            }
        }

        showcase.describe(blankToNull(request.headline()), blankToNull(request.about()), modeNames(request.teachingModes()),
                blankToNull(request.priceNote()), clock.instant());
        showcase.changeContacts(whatsapp, request.showWhatsapp(), phone, request.showPhone(), email, request.showEmail());
        showcase.replaceDiplomas(IntStream.range(0, diplomas.size()).mapToObj(i -> {
            ShowcaseDiplomaItem d = diplomas.get(i);
            return new ShowcaseDiploma(i, d.title().trim(), blankToNull(d.institution()), d.year());
        }).toList());
        showcase.replaceExperiences(IntStream.range(0, experiences.size()).mapToObj(i -> {
            ShowcaseExperienceItem e = experiences.get(i);
            return new ShowcaseExperience(i, e.role().trim(), blankToNull(e.organization()), e.startYear(), e.endYear(),
                    blankToNull(e.description()));
        }).toList());
        return view(showcase);
    }

    /** SHOWCASE_INCOMPLETE (400, propriété missing) s'il manque la photo et le titre, une matière, ou toute présentation. */
    public ShowcaseView publish(CurrentUser user) {
        TeacherShowcase showcase = requireOwn(user);
        List<String> missing = missing(showcase, teachers.findById(user.id()).orElseThrow(), users.findById(user.id()).orElseThrow());
        if (!missing.isEmpty()) {
            throw new BusinessException(ErrorCode.SHOWCASE_INCOMPLETE, "Showcase is incomplete", Map.of("missing", missing));
        }
        showcase.publish(clock.instant());
        return view(showcase);
    }

    public ShowcaseView unpublish(CurrentUser user) {
        TeacherShowcase showcase = requireOwn(user);
        showcase.unpublish();
        return view(showcase);
    }

    // ---- lecture par les autres utilisateurs

    /**
     * Vitrine d'un prof : le prof lui-même la voit toujours (aperçu) ; les autres seulement si elle est publiée et non
     * masquée (sinon NOT_FOUND, comme une vitrine inexistante).
     */
    @Transactional(readOnly = true)
    public PublicShowcaseView read(CurrentUser reader, String teacherId) {
        boolean self = reader.id().equals(teacherId);
        TeacherShowcase showcase = showcases.findById(teacherId)
                .filter(s -> self || s.isListed())
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        TeacherProfile profile = teachers.findById(teacherId).orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        AppUser user = users.findById(teacherId).filter(u -> self || u.getStatus() == UserStatus.ACTIVE)
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND));
        String about = showcase.getAbout() != null ? showcase.getAbout() : blankToNull(profile.getBio());
        return new PublicShowcaseView(teacherId, user.getDisplayName(), avatarUrl(user), showcase.getHeadline(), about,
                profile.getCity(), profile.getSubjects(), profile.getLevels(), modes(showcase.getTeachingModes()),
                showcase.getPriceNote(), diplomaItems(showcase), experienceItems(showcase),
                mayContact(reader) ? contact(showcase) : ShowcaseContact.hiddenForMinor(), self, showcase.isListed(),
                showcase.getUpdatedAt());
    }

    /** Annuaire (spec §3.3) : 20 cartes par page, 60 recherches par minute et par utilisateur. */
    @Transactional(readOnly = true)
    public TeacherDirectoryPage search(CurrentUser reader, String subject, SchoolLevel level, String city, String query, int page) {
        rateLimiter.check(reader.id());
        int safePage = Math.clamp(page, 0, MAX_PAGE);
        List<ShowcaseDirectory.Row> rows = directory.search(blankToNull(subject), level, blankToNull(city), blankToNull(query),
                safePage * PAGE_SIZE, PAGE_SIZE + 1);
        List<TeacherCard> cards = rows.stream().limit(PAGE_SIZE).map(r -> new TeacherCard(r.id(), r.displayName(),
                r.avatarFileId() == null ? null : avatars.readUrl(r.avatarFileId()).orElse(null), r.headline(), r.subjects(),
                r.levels(), r.city(), modes(r.teachingModes()))).toList();
        return new TeacherDirectoryPage(cards, safePage, rows.size() > PAGE_SIZE && safePage < MAX_PAGE);
    }

    // ---- règles

    /** Parent, prof, admin, ou élève majeur ; un élève sans profil est traité comme mineur. */
    private boolean mayContact(CurrentUser reader) {
        if (reader.hasRole(Role.PARENT) || reader.hasRole(Role.TEACHER) || reader.hasRole(Role.PLATFORM_ADMIN)) return true;
        if (!reader.hasRole(Role.STUDENT)) return false;
        return students.findById(reader.id()).map(s -> !AgePolicy.isMinor(s.getBirthYear(), clock)).orElse(false);
    }

    /** Seulement les canaux que le prof affiche. */
    private static ShowcaseContact contact(TeacherShowcase s) {
        return new ShowcaseContact(true, null,
                s.isShowWhatsapp() ? s.getContactWhatsapp() : null,
                s.isShowPhone() ? s.getContactPhone() : null,
                s.isShowEmail() ? s.getContactEmail() : null);
    }

    static List<String> missing(TeacherShowcase showcase, TeacherProfile profile, AppUser user) {
        List<String> missing = new ArrayList<>();
        if (user.getAvatarFileId() == null && showcase.getHeadline() == null) missing.add("photoOrHeadline");
        if (profile.getSubjects().isEmpty()) missing.add("subjects");
        if (showcase.getAbout() == null && blankToNull(profile.getBio()) == null) missing.add("about");
        return missing;
    }

    private TeacherShowcase requireOwn(CurrentUser user) {
        user.requireRole(Role.TEACHER);
        if (!teachers.existsById(user.id())) throw new BusinessException(ErrorCode.FORBIDDEN, "Teacher profile required");
        return showcases.findById(user.id()).orElseGet(() -> showcases.save(new TeacherShowcase(user.id(), clock.instant())));
    }

    private ShowcaseView view(TeacherShowcase s) {
        TeacherProfile profile = teachers.findById(s.getTeacherId()).orElseThrow();
        AppUser user = users.findById(s.getTeacherId()).orElseThrow();
        return new ShowcaseView(s.getTeacherId(), user.getDisplayName(), avatarUrl(user), profile.getCity(), profile.getSubjects(),
                profile.getLevels(), profile.getBio(), s.status(), s.getHeadline(), s.getAbout(), modes(s.getTeachingModes()),
                s.getPriceNote(), s.getContactWhatsapp(), s.getContactPhone(), s.getContactEmail(), s.isShowWhatsapp(),
                s.isShowPhone(), s.isShowEmail(), diplomaItems(s), experienceItems(s), missing(s, profile, user), s.getUpdatedAt());
    }

    private String avatarUrl(AppUser user) {
        return user.getAvatarFileId() == null ? null : avatars.readUrl(user.getAvatarFileId()).orElse(null);
    }

    private static List<ShowcaseDiplomaItem> diplomaItems(TeacherShowcase s) {
        return s.getDiplomas().stream().map(d -> new ShowcaseDiplomaItem(d.getTitle(), d.getInstitution(), d.getYear())).toList();
    }

    private static List<ShowcaseExperienceItem> experienceItems(TeacherShowcase s) {
        return s.getExperiences().stream().map(e -> new ShowcaseExperienceItem(e.getRole(), e.getOrganization(), e.getStartYear(),
                e.getEndYear(), e.getDescription())).toList();
    }

    /** Sans doublon, dans l'ordre de l'énumération. */
    private static List<String> modeNames(List<TeachingMode> modes) {
        if (modes == null) return List.of();
        return Arrays.stream(TeachingMode.values()).filter(modes::contains).map(Enum::name).toList();
    }

    private static List<TeachingMode> modes(List<String> names) {
        return names.stream().map(TeachingMode::valueOf).toList();
    }

    private static void requireValueIfShown(boolean shown, String value, String field) {
        if (shown && value == null) invalid(field, field + " is required when shown");
    }

    private static void requireYear(int year, int currentYear, String field) {
        if (year < MIN_YEAR || year > currentYear) invalid(field, "year must be between " + MIN_YEAR + " and " + currentYear);
    }

    private static void invalid(String field, String detail) {
        throw new BusinessException(ErrorCode.VALIDATION_FAILED, detail, Map.of("field", field));
    }

    private static String blankToNull(String value) {
        return value == null || value.isBlank() ? null : value.trim();
    }
}
```

Relecture (Review Focus 1 et 5) :
- `read` : le filtre `self || s.isListed()` précède toute construction de vue ; un prof suspendu ou une vitrine absente donnent le même 404 ;
- les contacts ne passent **que** par `contact(showcase)`, appelé seulement si `mayContact(reader)` ; sinon `ShowcaseContact.hiddenForMinor()` (tous les champs à `null`) ;
- `mayContact` : PARENT, TEACHER, PLATFORM_ADMIN → oui ; STUDENT → seulement avec un profil élève et `!AgePolicy.isMinor` ; tout autre cas → non ;
- `search` ne lit aucune colonne de contact (`ShowcaseDirectory.Row`).

- [ ] **Step 10: Contrôleurs**

`src/main/java/tn/elearn/identity/web/ShowcaseController.java` :

```java
package tn.elearn.identity.web;

import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.identity.internal.ShowcaseService;

/** « Ma vitrine » du prof connecté (spec 2026-10-12 §3.2). */
@RestController
@RequestMapping("/api/me/showcase")
class ShowcaseController {

    private final CurrentUserProvider currentUser;
    private final ShowcaseService showcases;

    ShowcaseController(CurrentUserProvider currentUser, ShowcaseService showcases) {
        this.currentUser = currentUser;
        this.showcases = showcases;
    }

    /** Créée vide (brouillon) à la première lecture. */
    @GetMapping
    ShowcaseView getMyShowcase() {
        return showcases.mine(currentUser.get());
    }

    @PutMapping
    ShowcaseView updateMyShowcase(@Valid @RequestBody UpdateShowcaseRequest request) {
        return showcases.update(currentUser.get(), request);
    }

    /** SHOWCASE_INCOMPLETE (400) avec la liste missing si la vitrine ne peut pas être publiée. */
    @PostMapping("/publish")
    ShowcaseView publishMyShowcase() {
        return showcases.publish(currentUser.get());
    }

    @PostMapping("/unpublish")
    ShowcaseView unpublishMyShowcase() {
        return showcases.unpublish(currentUser.get());
    }
}
```

`src/main/java/tn/elearn/identity/web/TeacherDirectoryController.java` :

```java
package tn.elearn.identity.web;

import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.identity.SchoolLevel;
import tn.elearn.identity.internal.ShowcaseService;

/** Annuaire des profs et lecture d'une vitrine, réservés aux comptes connectés (spec 2026-10-12 §3.3). */
@RestController
@RequestMapping("/api/teachers")
class TeacherDirectoryController {

    private final CurrentUserProvider currentUser;
    private final ShowcaseService showcases;

    TeacherDirectoryController(CurrentUserProvider currentUser, ShowcaseService showcases) {
        this.currentUser = currentUser;
        this.showcases = showcases;
    }

    @GetMapping
    TeacherDirectoryPage searchTeacherDirectory(@RequestParam(required = false) String subject,
                                                @RequestParam(required = false) SchoolLevel level,
                                                @RequestParam(required = false) String city,
                                                @RequestParam(required = false) String q,
                                                @RequestParam(defaultValue = "0") int page) {
        return showcases.search(currentUser.get(), subject, level, city, q, page);
    }

    /** Vitrine non publiée, masquée ou inexistante : 404 (sauf pour le prof lui-même, en aperçu). */
    @GetMapping("/{teacherId}")
    PublicShowcaseView getTeacherShowcase(@PathVariable String teacherId) {
        return showcases.read(currentUser.get(), teacherId);
    }
}
```

- [ ] **Step 11: Admin (masquage) et groupes (lien « Voir la vitrine »)**

```diff
--- a/src/main/java/tn/elearn/admin/web/AdminTeacherView.java
+++ b/src/main/java/tn/elearn/admin/web/AdminTeacherView.java
@@ -3,10 +3,12 @@
 import io.swagger.v3.oas.annotations.media.Schema;
 import java.time.LocalDate;
 import tn.elearn.billing.Plan;
+import tn.elearn.identity.ShowcaseStatus;
 
 public record AdminTeacherView(
         String id,
         String displayName,
         @Schema(nullable = true) String email,
         Plan plan,
-        @Schema(nullable = true) LocalDate planExpiresAt) {}
+        @Schema(nullable = true) LocalDate planExpiresAt,
+        ShowcaseStatus showcaseStatus) {}
```

```diff
--- a/src/main/java/tn/elearn/admin/web/AdminTeachersController.java
+++ b/src/main/java/tn/elearn/admin/web/AdminTeachersController.java
@@ -2,6 +2,7 @@
 
 import jakarta.validation.Valid;
 import java.util.List;
+import java.util.Map;
 import org.springframework.web.bind.annotation.*;
 import tn.elearn.admin.internal.AuditLog;
 import tn.elearn.billing.PlanInfo;
@@ -19,19 +20,24 @@
     private final CurrentUserProvider currentUser;
     private final UserDirectory directory;
     private final PlanService plans;
+    private final TeacherShowcases showcases;
     private final AuditLog audit;
 
-    AdminTeachersController(CurrentUserProvider currentUser, UserDirectory directory, PlanService plans, AuditLog audit) {
+    AdminTeachersController(CurrentUserProvider currentUser, UserDirectory directory, PlanService plans, TeacherShowcases showcases,
+                            AuditLog audit) {
         this.currentUser = currentUser;
         this.directory = directory;
         this.plans = plans;
+        this.showcases = showcases;
         this.audit = audit;
     }
 
     @GetMapping
     List<AdminTeacherView> searchTeachers(@RequestParam(defaultValue = "") String query) {
         currentUser.get().requireRole(Role.PLATFORM_ADMIN);
-        return directory.searchTeachers(query, SEARCH_LIMIT).stream().map(this::view).toList();
+        List<UserSummary> teachers = directory.searchTeachers(query, SEARCH_LIMIT);
+        Map<String, ShowcaseStatus> statuses = showcases.statuses(teachers.stream().map(UserSummary::id).toList());
+        return teachers.stream().map(t -> view(t, statuses.getOrDefault(t.id(), ShowcaseStatus.NONE))).toList();
     }
 
     @PutMapping("/{teacherId}/plan")
@@ -45,8 +51,32 @@
         return view(teacher);
     }
 
+    /** Modération (spec 2026-10-12 §3.3) : la vitrine disparaît de l'annuaire et renvoie 404 ; NOT_FOUND sans vitrine. */
+    @PostMapping("/{teacherId}/showcase/hide")
+    AdminTeacherView hideTeacherShowcase(@PathVariable String teacherId) {
+        return setShowcaseHidden(teacherId, true);
+    }
+
+    @PostMapping("/{teacherId}/showcase/unhide")
+    AdminTeacherView unhideTeacherShowcase(@PathVariable String teacherId) {
+        return setShowcaseHidden(teacherId, false);
+    }
+
+    private AdminTeacherView setShowcaseHidden(String teacherId, boolean hidden) {
+        CurrentUser admin = currentUser.get();
+        admin.requireRole(Role.PLATFORM_ADMIN);
+        UserSummary teacher = directory.findTeacher(teacherId).orElseThrow(() -> new BusinessException(ErrorCode.TEACHER_NOT_FOUND));
+        ShowcaseStatus status = showcases.setHiddenByAdmin(teacherId, hidden);
+        audit.record(admin.id(), hidden ? "HIDE_SHOWCASE" : "UNHIDE_SHOWCASE", teacherId, null);
+        return view(teacher, status);
+    }
+
     private AdminTeacherView view(UserSummary teacher) {
+        return view(teacher, showcases.statuses(List.of(teacher.id())).getOrDefault(teacher.id(), ShowcaseStatus.NONE));
+    }
+
+    private AdminTeacherView view(UserSummary teacher, ShowcaseStatus showcaseStatus) {
         PlanInfo plan = plans.currentPlan(teacher.id());
-        return new AdminTeacherView(teacher.id(), teacher.displayName(), teacher.email(), plan.plan(), plan.expiresAt());
+        return new AdminTeacherView(teacher.id(), teacher.displayName(), teacher.email(), plan.plan(), plan.expiresAt(), showcaseStatus);
     }
 }
```

```diff
--- a/src/main/java/tn/elearn/groups/web/GroupView.java
+++ b/src/main/java/tn/elearn/groups/web/GroupView.java
@@ -19,5 +19,6 @@
         boolean archived,
         String teacherId,
         String teacherName,
+        @Schema(description = "Vitrine du prof publiée et visible : lien « Voir la vitrine »") boolean teacherShowcasePublished,
         long activeMemberCount,
         long pendingMemberCount) {}
```

```diff
--- a/src/main/java/tn/elearn/groups/internal/GroupViews.java
+++ b/src/main/java/tn/elearn/groups/internal/GroupViews.java
@@ -2,9 +2,11 @@
 
 import java.util.List;
 import java.util.Map;
+import java.util.Set;
 import org.springframework.stereotype.Component;
 import tn.elearn.groups.MembershipStatus;
 import tn.elearn.groups.web.GroupView;
+import tn.elearn.identity.TeacherShowcases;
 import tn.elearn.identity.UserDirectory;
 
 @Component
@@ -12,10 +14,12 @@
 
     private final MembershipRepository memberships;
     private final UserDirectory directory;
+    private final TeacherShowcases showcases;
 
-    GroupViews(MembershipRepository memberships, UserDirectory directory) {
+    GroupViews(MembershipRepository memberships, UserDirectory directory, TeacherShowcases showcases) {
         this.memberships = memberships;
         this.directory = directory;
+        this.showcases = showcases;
     }
 
     public GroupView of(GroupEntity group) {
@@ -23,11 +27,13 @@
     }
 
     public List<GroupView> of(List<GroupEntity> groups) {
-        Map<String, String> names = directory.displayNames(groups.stream().map(GroupEntity::getTeacherId).distinct().toList());
+        List<String> teacherIds = groups.stream().map(GroupEntity::getTeacherId).distinct().toList();
+        Map<String, String> names = directory.displayNames(teacherIds);
+        Set<String> published = showcases.publishedAmong(teacherIds);
         return groups.stream().map(g -> new GroupView(
                 g.getId(), g.getName(), g.getType(), g.getSubject(), g.getLevel(), g.getColor(), g.getEmoji(),
                 g.getScheduleText(), g.isRequireApproval(), g.isLeaderboardVisible(), g.isArchived(),
-                g.getTeacherId(), names.getOrDefault(g.getTeacherId(), ""),
+                g.getTeacherId(), names.getOrDefault(g.getTeacherId(), ""), published.contains(g.getTeacherId()),
                 memberships.countByGroupIdAndStatus(g.getId(), MembershipStatus.ACTIVE),
                 memberships.countByGroupIdAndStatus(g.getId(), MembershipStatus.PENDING))).toList();
     }
```

- [ ] **Step 12: Compilation, dépendances, contrat et types**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
grep -rn "tn.elearn.groups\|tn.elearn.admin\|tn.elearn.files" src/main/java/tn/elearn/identity      # vide
grep -rn "contact" src/main/java/tn/elearn/identity/web/TeacherCard.java src/main/java/tn/elearn/identity/internal/ShowcaseDirectory.java   # vide
./mvnw -q test -Dtest=OpenApiExportTest
python3 -c "
import json;d=json.load(open('openapi/openapi.json'));s=d['components']['schemas']
for p in ('/api/me/showcase','/api/me/showcase/publish','/api/me/showcase/unpublish','/api/teachers','/api/teachers/{teacherId}','/api/admin/teachers/{teacherId}/showcase/hide','/api/admin/teachers/{teacherId}/showcase/unhide'):
  print(p, [v['operationId'] for v in d['paths'][p].values()])
print(s['ShowcaseContact']['properties']['reason'], sorted(s['TeacherCard']['properties']))"
grep -o '"operationId" : "[A-Za-z_0-9]*_[0-9]"' openapi/openapi.json      # vide
```

Attendu :
- Maven silencieux, greps vides ;
- operationId : `getMyShowcase`, `updateMyShowcase`, `publishMyShowcase`, `unpublishMyShowcase`, `searchTeacherDirectory`, `getTeacherShowcase`, `hideTeacherShowcase`, `unhideTeacherShowcase` ;
- `reason` : `{'type': 'string', 'nullable': True, 'enum': ['MINOR']}` ; `TeacherCard` : `['avatarUrl', 'city', 'displayName', 'headline', 'id', 'levels', 'subjects', 'teachingModes']`.

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types
```

```diff
--- a/src/app/core/api/api.types.ts
+++ b/src/app/core/api/api.types.ts
@@ -65,6 +65,17 @@
 export type NotificationPrefUpdate = Schemas['NotificationPrefUpdate'];
 export type CalendarFeedView = Schemas['CalendarFeedView'];
 
+export type ShowcaseView = Schemas['ShowcaseView'];
+export type UpdateShowcaseRequest = Schemas['UpdateShowcaseRequest'];
+export type ShowcaseDiplomaItem = Schemas['ShowcaseDiplomaItem'];
+export type ShowcaseExperienceItem = Schemas['ShowcaseExperienceItem'];
+export type ShowcaseStatus = ShowcaseView['status'];
+export type TeachingMode = ShowcaseView['teachingModes'][number];
+export type PublicShowcaseView = Schemas['PublicShowcaseView'];
+export type ShowcaseContact = Schemas['ShowcaseContact'];
+export type TeacherCard = Schemas['TeacherCard'];
+export type TeacherDirectoryPage = Schemas['TeacherDirectoryPage'];
+
 export type CourseCard = Schemas['CourseCard'];
 export type CourseDetail = Schemas['CourseDetail'];
 export type ChapterView = Schemas['ChapterView'];
```

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected : build réussi, `Initial total` **568,57 kB**.

- [ ] **Step 13: Vérification manuelle (`curl`) — Review Focus 1 et 5**

Backend relancé (Flyway applique V20). Jetons : `$T` prof **sans photo ni présentation** (compte créé en passant l'étape « Présentation » de l'assistant ; au moins une matière ; `$TID` son identifiant), `$P` parent, `$K` compte enfant de 9 ans créé par `$P`, `$S16` élève inscrit seul de 16 ans, `$S19` élève inscrit seul de 19 ans, `$A` admin plateforme.

```bash
API=http://localhost:8080; J=(-H 'Content-Type: application/json')
curl -s -H "Authorization: Bearer $T" $API/api/me/showcase | grep -o '"status":"[A-Z]*"\|"missing":\[[^]]*\]'
#   → "status":"DRAFT" ; "missing":["photoOrHeadline","about"]
curl -s -X POST -H "Authorization: Bearer $T" $API/api/me/showcase/publish | grep -o '"code":"[A-Z_]*"\|"missing":\[[^]]*\]'
#   → "code":"SHOWCASE_INCOMPLETE" ; "missing":["photoOrHeadline","about"]
curl -s -X PUT -H "Authorization: Bearer $T" "${J[@]}" -d '{"showPhone":true}' $API/api/me/showcase | grep -o '"code":"[A-Z_]*"\|"field":"[a-zA-Z]*"'
#   → VALIDATION_FAILED, field contactPhone
curl -s -X PUT -H "Authorization: Bearer $T" "${J[@]}" -d '{"experiences":[{"role":"Prof","startYear":2015,"endYear":2010}]}' $API/api/me/showcase | grep -o '"field":"[^"]*"'
#   → experiences[0].endYear
curl -s -X PUT -H "Authorization: Bearer $T" "${J[@]}" -d '{"headline":"Professeur de mathématiques","about":"Ligne 1\nLigne 2","teachingModes":["AT_HOME","ONLINE"],"priceNote":"40 DT / mois","contactWhatsapp":"20 123 456","contactPhone":"71 000 000","contactEmail":"prof@example.tn","showWhatsapp":true,"showPhone":false,"showEmail":true,"diplomas":[{"title":"Maîtrise de mathématiques","institution":"FST","year":2010}],"experiences":[{"role":"Professeur","organization":"Lycée pilote","startYear":2012,"endYear":null,"description":null}]}' $API/api/me/showcase | grep -o '"contactWhatsapp":"[^"]*"\|"teachingModes":\[[^]]*\]'
#   → +21620123456 ; ["ONLINE","AT_HOME"]
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $P" $API/api/teachers/$TID          # 404 (brouillon)
curl -s -H "Authorization: Bearer $T" $API/api/teachers/$TID | grep -o '"preview":[a-z]*'               # true (aperçu)
curl -s -X POST -H "Authorization: Bearer $T" $API/api/me/showcase/publish | grep -o '"status":"[A-Z]*"' # PUBLISHED
curl -s -H "Authorization: Bearer $P" $API/api/teachers/$TID | grep -o '"contact":{[^}]*}'
#   → {"visible":true,"reason":null,"whatsapp":"+21620123456","phone":null,"email":"prof@example.tn"} (téléphone non affiché)
for TOKEN in "$K" "$S16"; do
  curl -s -H "Authorization: Bearer $TOKEN" $API/api/teachers/$TID | grep -o '"contact":{[^}]*}'
  curl -s -H "Authorization: Bearer $TOKEN" $API/api/teachers/$TID | grep -c '20123456\|prof@example.tn\|71000000'
done
#   → deux fois {"visible":false,"reason":"MINOR","whatsapp":null,"phone":null,"email":null} puis 0
curl -s -H "Authorization: Bearer $S19" $API/api/teachers/$TID | grep -o '"visible":[a-z]*'               # true
curl -s -H "Authorization: Bearer $K" "$API/api/teachers?subject=math" | grep -c '20123456\|prof@example.tn'  # 0 (cartes sans contact)
curl -s -H "Authorization: Bearer $P" "$API/api/teachers?q=100%25_" | grep -o '"items":\[\]'             # jokers échappés
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $P" "$API/api/teachers?level=CP"       # 400
curl -s -X POST -H "Authorization: Bearer $A" $API/api/admin/teachers/$TID/showcase/hide | grep -o '"showcaseStatus":"[A-Z]*"'   # HIDDEN
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $P" $API/api/teachers/$TID             # 404
curl -s -H "Authorization: Bearer $P" $API/api/teachers | grep -c "$TID"                                   # 0
curl -s -X POST -H "Authorization: Bearer $A" $API/api/admin/teachers/$TID/showcase/unhide | grep -o '"showcaseStatus":"[A-Z]*"' # PUBLISHED
curl -s -o /dev/null -w '%{http_code}\n' -X POST -H "Authorization: Bearer $P" $API/api/admin/teachers/$TID/showcase/hide       # 403
for i in $(seq 61); do curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $S19" $API/api/teachers; done | tail -1   # 429
```

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-backend` — créés : `src/main/resources/db/migration/V20__identity_teacher_showcase.sql`, `src/main/java/tn/elearn/identity/TeachingMode.java`, `src/main/java/tn/elearn/identity/ShowcaseStatus.java`, `src/main/java/tn/elearn/identity/TeacherShowcases.java`, `src/main/java/tn/elearn/identity/internal/TeacherShowcase.java`, `src/main/java/tn/elearn/identity/internal/ShowcaseDiploma.java`, `src/main/java/tn/elearn/identity/internal/ShowcaseExperience.java`, `src/main/java/tn/elearn/identity/internal/TeacherShowcaseRepository.java`, `src/main/java/tn/elearn/identity/internal/ShowcaseDirectory.java`, `src/main/java/tn/elearn/identity/internal/DirectoryRateLimiter.java`, `src/main/java/tn/elearn/identity/internal/ShowcaseService.java`, `src/main/java/tn/elearn/identity/web/ShowcaseDiplomaItem.java`, `src/main/java/tn/elearn/identity/web/ShowcaseExperienceItem.java`, `src/main/java/tn/elearn/identity/web/UpdateShowcaseRequest.java`, `src/main/java/tn/elearn/identity/web/ShowcaseView.java`, `src/main/java/tn/elearn/identity/web/ShowcaseContact.java`, `src/main/java/tn/elearn/identity/web/PublicShowcaseView.java`, `src/main/java/tn/elearn/identity/web/TeacherCard.java`, `src/main/java/tn/elearn/identity/web/TeacherDirectoryPage.java`, `src/main/java/tn/elearn/identity/web/ShowcaseController.java`, `src/main/java/tn/elearn/identity/web/TeacherDirectoryController.java` ; modifiés : `src/main/java/tn/elearn/identity/internal/PhoneNumbers.java`, `src/main/java/tn/elearn/shared/ErrorCode.java`, `src/main/java/tn/elearn/admin/web/AdminTeacherView.java`, `src/main/java/tn/elearn/admin/web/AdminTeachersController.java`, `src/main/java/tn/elearn/groups/web/GroupView.java`, `src/main/java/tn/elearn/groups/internal/GroupViews.java`, `openapi/openapi.json`.
- `elearn-frontend` — modifiés : `api/openapi.json`, `src/app/core/api/schema.d.ts`, `src/app/core/api/api.types.ts`.
- `elearn-infra` : aucun.

## Task 5: Frontend — « Ma vitrine » côté prof (éditeur, publication, aperçu), carte « Pour bien démarrer », action admin

**Files:**
- Create: `elearn-frontend/src/app/features/showcase/showcase.api.ts`, `showcase-form.ts`, `showcase-editor.page.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`, `src/app/app.ts`, `src/app/shared/ui/icon.component.ts`
- Modify: `elearn-frontend/src/app/features/teacher/groups-list.page.ts`
- Modify: `elearn-frontend/src/app/features/admin/admin.api.ts`, `teachers.page.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `public/i18n/ar.json`

**Interfaces:**
- Consumes :
  - tâche 4 : endpoints `/api/me/showcase*`, `/api/teachers*`, `/api/admin/teachers/{id}/showcase/hide|unhide` ; alias `ShowcaseView`, `UpdateShowcaseRequest`, `TeachingMode`, `PublicShowcaseView`, `TeacherDirectoryPage` ; `AdminTeacherView.showcaseStatus` ; `SHOWCASE_INCOMPLETE` + `missing` ;
  - existant : `MeApi.updateTeacherProfile(UpdateTeacherProfileRequest) : Observable<Me>`, `SessionStore.me`, `AvatarPickerComponent` (`currentUrl`, `name`, `(uploaded)`, `(cleared)`, `busy()`), `LEVEL_CYCLES`, `tunisianDigits(raw)`, `LeaveGuarded` + `unsavedChangesGuard`, `SheetService.confirm`, `GettingStartedComponent` / `StartItem`.
- Produces :
  - `ShowcaseApi` : `mine()`, `update(body)`, `publish()`, `unpublish()` → `Observable<ShowcaseView>` ; `directory(filters: DirectoryFilters, page: number) : Observable<TeacherDirectoryPage>` ; `teacher(teacherId: string) : Observable<PublicShowcaseView>` ; `interface DirectoryFilters { subject: string; level: SchoolLevel | ''; city: string; q: string }` (directory et teacher utilisés en tâche 6) ;
  - `showcase-form.ts` : `buildShowcaseForm(fb)`, `ShowcaseForm`, `diplomaForm(fb, d?)`, `experienceForm(fb, e?)`, `fillShowcaseForm(form, fb, view)`, `showcaseRequest(form) : UpdateShowcaseRequest`, `parseSubjects(raw) : string[]`, `moveItem(array, index, delta) : number`, `tunisianPhone`, `yearRange(currentYear?)`, constantes `MAX_ITEMS = 20`, `MIN_YEAR = 1950`, `TEACHING_MODES`, `MAX_SUBJECTS = 10` ;
  - `ShowcaseEditorPage` (route `/teacher/showcase`, `canDeactivate: [unsavedChangesGuard]`, `implements LeaveGuarded`) ;
  - `AdminApi.setShowcaseHidden(teacherId: string, hidden: boolean) : Observable<AdminTeacherView>` ;
  - icônes `arrow-up`, `arrow-down` ; entrée de navigation prof « Ma vitrine » (`showcase.nav`, icône `id-card`) ; action `showcase` de la carte du prof ;
  - `data-testid` : `showcase-preview`, `showcase-status`, `showcase-publish`, `showcase-unpublish`, `showcase-missing`, `showcase-headline`, `showcase-edit-profile`, `showcase-subjects`, `showcase-city`, `showcase-about`, `showcase-diploma-<i>`, `diploma-up-<i>`, `diploma-down-<i>`, `showcase-add-diploma`, `showcase-experience-<i>`, `experience-up-<i>`, `experience-down-<i>`, `showcase-add-experience`, `showcase-mode-<MODE>`, `showcase-price`, `showcase-whatsapp`, `showcase-phone`, `showcase-email`, `showcase-show-whatsapp`, `showcase-show-phone`, `showcase-show-email`, `showcase-save`, `showcase-error`, `showcase-retry`, `admin-showcase`, `admin-showcase-toggle`, `getting-started-showcase` ;
  - clés i18n : `showcase.*`, `start.items.showcase`, `admin.showcase.*`, `errors.SHOWCASE_INCOMPLETE`.

- [ ] **Step 1: Branche (lecture seule)**

```bash
git -C /Users/amine/Desktop/elearn/elearn-frontend branch --show-current     # feature/espaces-utilisateurs
```

- [ ] **Step 2: Client API de la vitrine (prof, annuaire, lecture)**

Créer `src/app/features/showcase/showcase.api.ts` :

```ts
import { HttpClient, HttpParams } from '@angular/common/http';
import { inject, Injectable } from '@angular/core';
import { environment } from '../../../environments/environment';
import { PublicShowcaseView, SchoolLevel, ShowcaseView, TeacherDirectoryPage, UpdateShowcaseRequest } from '../../core/api/api.types';

/** Filtres de l'annuaire ; une valeur vide n'est pas envoyée. */
export interface DirectoryFilters {
  subject: string;
  level: SchoolLevel | '';
  city: string;
  q: string;
}

@Injectable({ providedIn: 'root' })
export class ShowcaseApi {
  private readonly http = inject(HttpClient);
  private readonly base = `${environment.apiUrl}/api`;

  // ---- prof : « Ma vitrine »

  /** Créée vide (brouillon) à la première lecture. */
  mine() {
    return this.http.get<ShowcaseView>(`${this.base}/me/showcase`);
  }

  update(body: UpdateShowcaseRequest) {
    return this.http.put<ShowcaseView>(`${this.base}/me/showcase`, body);
  }

  /** 400 SHOWCASE_INCOMPLETE (propriété `missing`) si la vitrine ne peut pas être publiée. */
  publish() {
    return this.http.post<ShowcaseView>(`${this.base}/me/showcase/publish`, {});
  }

  unpublish() {
    return this.http.post<ShowcaseView>(`${this.base}/me/showcase/unpublish`, {});
  }

  // ---- annuaire et lecture

  directory(filters: DirectoryFilters, page: number) {
    let params = new HttpParams().set('page', page);
    for (const key of ['subject', 'level', 'city', 'q'] as const) {
      const value = filters[key].trim();
      if (value) params = params.set(key, value);
    }
    return this.http.get<TeacherDirectoryPage>(`${this.base}/teachers`, { params });
  }

  /** 404 si la vitrine n'est pas publiée ou est masquée (sauf pour le prof lui-même). */
  teacher(teacherId: string) {
    return this.http.get<PublicShowcaseView>(`${this.base}/teachers/${encodeURIComponent(teacherId)}`);
  }
}
```

- [ ] **Step 3: Formulaire de la vitrine (règles alignées sur le serveur)**

Créer `src/app/features/showcase/showcase-form.ts` :

```ts
import { AbstractControl, FormArray, FormControl, FormGroup, NonNullableFormBuilder, ValidationErrors, ValidatorFn, Validators } from '@angular/forms';
import { SchoolLevel, ShowcaseView, TeachingMode, UpdateShowcaseRequest } from '../../core/api/api.types';
import { tunisianDigits } from '../onboarding/onboarding-flow';

/** Mêmes bornes que le serveur (ShowcaseService, UpdateShowcaseRequest). */
export const MAX_ITEMS = 20;
export const MIN_YEAR = 1950;
export const TEACHING_MODES: readonly TeachingMode[] = ['ONLINE', 'IN_PERSON', 'AT_HOME'];
export const MAX_SUBJECTS = 10;
export const MAX_SUBJECT_LENGTH = 60;

export type DiplomaForm = FormGroup<{
  title: FormControl<string>;
  institution: FormControl<string>;
  year: FormControl<number | null>;
}>;

export type ExperienceForm = FormGroup<{
  role: FormControl<string>;
  organization: FormControl<string>;
  startYear: FormControl<number | null>;
  current: FormControl<boolean>;
  endYear: FormControl<number | null>;
  description: FormControl<string>;
}>;

/** Champ vide ou numéro tunisien (8 chiffres après +216, le premier de 2 à 9). */
export const tunisianPhone: ValidatorFn = (control) => {
  const value = (control.value as string).trim();
  return !value || tunisianDigits(value) ? null : { phone: true };
};

/** Année entre 1950 et l'année en cours (champ vide accepté : `required` à part). */
export function yearRange(currentYear = new Date().getFullYear()): ValidatorFn {
  return (control) => {
    const value = control.value as number | null;
    return value === null || (Number.isInteger(value) && value >= MIN_YEAR && value <= currentYear) ? null : { year: true };
  };
}

/** Fin ≥ début, fin exigée si le poste n'est pas « en cours ». */
const experienceYears: ValidatorFn = (group: AbstractControl): ValidationErrors | null => {
  const v = (group as ExperienceForm).getRawValue();
  if (v.current || v.startYear === null) return null;
  if (v.endYear === null) return { endRequired: true };
  return v.endYear < v.startYear ? { endBeforeStart: true } : null;
};

/** Un canal affiché exige sa valeur (règle du serveur, vérifiée avant l'envoi). */
const shownChannelsHaveValue: ValidatorFn = (group: AbstractControl): ValidationErrors | null => {
  const v = group.getRawValue() as { whatsapp: string; phone: string; email: string; showWhatsapp: boolean; showPhone: boolean; showEmail: boolean };
  const errors: ValidationErrors = {};
  if (v.showWhatsapp && !v.whatsapp.trim()) errors['whatsappRequired'] = true;
  if (v.showPhone && !v.phone.trim()) errors['phoneRequired'] = true;
  if (v.showEmail && !v.email.trim()) errors['emailRequired'] = true;
  return Object.keys(errors).length ? errors : null;
};

export function buildShowcaseForm(fb: NonNullableFormBuilder) {
  return fb.group(
    {
      headline: ['', Validators.maxLength(120)],
      about: ['', Validators.maxLength(2000)],
      modes: fb.group({ ONLINE: [false], IN_PERSON: [false], AT_HOME: [false] }),
      priceNote: ['', Validators.maxLength(120)],
      whatsapp: ['', tunisianPhone],
      phone: ['', tunisianPhone],
      email: ['', [Validators.email, Validators.maxLength(254)]],
      showWhatsapp: [false],
      showPhone: [false],
      showEmail: [false],
      diplomas: fb.array<DiplomaForm>([]),
      experiences: fb.array<ExperienceForm>([]),
      profile: fb.group({
        subjects: ['', Validators.maxLength(700)],
        levels: fb.control<SchoolLevel[]>([]),
        city: ['', Validators.maxLength(120)],
      }),
    },
    { validators: shownChannelsHaveValue },
  );
}

export type ShowcaseForm = ReturnType<typeof buildShowcaseForm>;

export function diplomaForm(fb: NonNullableFormBuilder, d?: { title: string; institution: string | null; year: number | null }): DiplomaForm {
  return fb.group({
    title: [d?.title ?? '', [Validators.required, Validators.maxLength(160)]],
    institution: [d?.institution ?? '', Validators.maxLength(160)],
    year: fb.control<number | null>(d?.year ?? null, yearRange()),
  });
}

export function experienceForm(
  fb: NonNullableFormBuilder,
  e?: { role: string; organization: string | null; startYear: number; endYear: number | null; description: string | null },
): ExperienceForm {
  const group = fb.group(
    {
      role: [e?.role ?? '', [Validators.required, Validators.maxLength(160)]],
      organization: [e?.organization ?? '', Validators.maxLength(160)],
      startYear: fb.control<number | null>(e?.startYear ?? null, [Validators.required, yearRange()]),
      current: [e ? e.endYear === null : false],
      endYear: fb.control<number | null>(e?.endYear ?? null, yearRange()),
      description: [e?.description ?? '', Validators.maxLength(500)],
    },
    { validators: experienceYears },
  );
  if (group.controls.current.value) group.controls.endYear.disable({ emitEvent: false });
  return group;
}

/** Remplit le formulaire depuis la vitrine enregistrée (téléphones affichés sans +216). */
export function fillShowcaseForm(form: ShowcaseForm, fb: NonNullableFormBuilder, view: ShowcaseView): void {
  form.controls.diplomas.clear({ emitEvent: false });
  view.diplomas.forEach((d) => form.controls.diplomas.push(diplomaForm(fb, d), { emitEvent: false }));
  form.controls.experiences.clear({ emitEvent: false });
  view.experiences.forEach((e) => form.controls.experiences.push(experienceForm(fb, e), { emitEvent: false }));
  form.reset(
    {
      headline: view.headline ?? '',
      about: view.about ?? '',
      modes: { ONLINE: view.teachingModes.includes('ONLINE'), IN_PERSON: view.teachingModes.includes('IN_PERSON'), AT_HOME: view.teachingModes.includes('AT_HOME') },
      priceNote: view.priceNote ?? '',
      whatsapp: localDigits(view.contactWhatsapp),
      phone: localDigits(view.contactPhone),
      email: view.contactEmail ?? '',
      showWhatsapp: view.showWhatsapp,
      showPhone: view.showPhone,
      showEmail: view.showEmail,
      profile: { subjects: view.subjects.join(', '), levels: view.levels as SchoolLevel[], city: view.city ?? '' },
    },
    { emitEvent: false },
  );
}

/** Corps de PUT /api/me/showcase (ordre des listes = position ; champ vide = null). */
export function showcaseRequest(form: ShowcaseForm): UpdateShowcaseRequest {
  const v = form.getRawValue();
  const text = (s: string) => s.trim() || null;
  return {
    headline: text(v.headline),
    about: text(v.about),
    teachingModes: TEACHING_MODES.filter((mode) => v.modes[mode]),
    priceNote: text(v.priceNote),
    contactWhatsapp: text(v.whatsapp),
    contactPhone: text(v.phone),
    contactEmail: text(v.email),
    showWhatsapp: v.showWhatsapp,
    showPhone: v.showPhone,
    showEmail: v.showEmail,
    diplomas: v.diplomas.map((d) => ({ title: d.title.trim(), institution: text(d.institution), year: d.year })),
    experiences: v.experiences.map((e) => ({
      role: e.role.trim(),
      organization: text(e.organization),
      startYear: e.startYear ?? 0,
      endYear: e.current ? null : e.endYear,
      description: text(e.description),
    })),
  };
}

/** Matières saisies séparées par des virgules : sans doublon, 60 caractères chacune. */
export function parseSubjects(raw: string): string[] {
  const items = raw.split(/[,،]/).map((s) => s.trim().slice(0, MAX_SUBJECT_LENGTH).trim()).filter(Boolean);
  return [...new Set(items)];
}

function localDigits(stored: string | null): string {
  return stored ? stored.replace(/^\+216/, '') : '';
}

/** Déplace un élément d'une liste réordonnable ; renvoie le nouvel indice (ou l'ancien si impossible). */
export function moveItem(array: FormArray, index: number, delta: -1 | 1): number {
  const target = index + delta;
  if (target < 0 || target >= array.length) return index;
  const control = array.at(index);
  array.removeAt(index, { emitEvent: false });
  array.insert(target, control);
  array.markAsDirty();
  return target;
}
```

- [ ] **Step 4: Page « Ma vitrine »**

Créer `src/app/features/showcase/showcase-editor.page.ts` :

```ts
import { afterNextRender, ChangeDetectionStrategy, Component, computed, DestroyRef, ElementRef, inject, Injector, signal, viewChild } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { FormArray, NonNullableFormBuilder, ReactiveFormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { HttpErrorResponse } from '@angular/common/http';
import { finalize, Observable, of, switchMap, tap } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { Me, SchoolLevel, ShowcaseView } from '../../core/api/api.types';
import { MeApi } from '../../core/api/me.api';
import { SessionStore } from '../../core/session/session.store';
import { BadgeComponent } from '../../shared/ui/badge.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SheetService } from '../../shared/ui/sheet.service';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { StateScreenComponent } from '../../shared/ui/state-screen.component';
import { ToastService } from '../../shared/ui/toast.service';
import { LeaveGuarded } from '../courses/unsaved-changes.guard';
import { AvatarPickerComponent } from '../onboarding/avatar-picker.component';
import { LEVEL_CYCLES } from '../onboarding/onboarding-flow';
import { ShowcaseApi } from './showcase.api';
import {
  buildShowcaseForm, diplomaForm, experienceForm, fillShowcaseForm, MAX_ITEMS, MAX_SUBJECTS, moveItem, parseSubjects,
  showcaseRequest, TEACHING_MODES,
} from './showcase-form';

/**
 * « Ma vitrine » (spec 2026-10-12 §3.4) : formulaire en sections, enregistrement explicite (profil puis vitrine),
 * garde de sortie, bandeau d'état avec Publier / Retirer, aperçu tel que le voit un parent.
 */
@Component({
  selector: 'app-showcase-editor-page',
  imports: [
    ReactiveFormsModule, RouterLink, TranslocoPipe, AvatarPickerComponent, BadgeComponent, ButtonComponent, FieldDirective,
    FocusOnInitDirective, FormFieldComponent, IconComponent, SkeletonComponent, StateScreenComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { '(window:beforeunload)': 'onBeforeUnload($event)' },
  template: `
    @if (loadError(); as code) {
      <app-state-screen tone="alert" icon="cloud-off" [title]="'showcase.loadError' | transloco" [text]="'errors.' + code | transloco">
        <button type="button" appBtn variant="secondary" data-testid="showcase-retry" (click)="load()">{{ 'common.retry' | transloco }}</button>
      </app-state-screen>
    } @else if (showcase(); as s) {
      <form class="mx-auto flex max-w-2xl flex-col gap-5" [formGroup]="form" (ngSubmit)="save()" novalidate>
        <header class="flex flex-wrap items-end gap-3">
          <div class="min-w-0 flex-1">
            <h1 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'showcase.title' | transloco }}</h1>
            <p class="text-ink-2">{{ 'showcase.subtitle' | transloco }}</p>
          </div>
          <a appBtn variant="secondary" size="sm" data-testid="showcase-preview" [routerLink]="['/profs', s.teacherId]">
            <app-icon name="eye" [size]="18" />{{ 'showcase.preview' | transloco }}
          </a>
        </header>

        <!-- Bandeau d'état -->
        <section class="flex flex-col gap-3 rounded-[18px] p-4 shadow-line" [class]="s.status === 'PUBLISHED' ? 'bg-success-tint' : 'bg-paper-2'" data-testid="showcase-status" aria-labelledby="showcase-status-title">
          <div class="flex flex-wrap items-center gap-3">
            <app-badge [tone]="statusTone(s.status)">{{ 'showcase.status.' + s.status | transloco }}</app-badge>
            <p id="showcase-status-title" class="min-w-0 flex-1 text-small text-ink-2">{{ 'showcase.statusText.' + s.status | transloco }}</p>
            @if (s.status === 'PUBLISHED') {
              <button type="button" appBtn variant="secondary" size="sm" data-testid="showcase-unpublish" [loading]="publishing()" (click)="unpublish()">
                {{ 'showcase.unpublish' | transloco }}
              </button>
            } @else if (s.status === 'DRAFT') {
              <button type="button" appBtn variant="success" size="sm" data-testid="showcase-publish" [disabled]="dirty()" [loading]="publishing()" (click)="publish()">
                {{ 'showcase.publish' | transloco }}
              </button>
            }
          </div>
          @if (dirty() && s.status === 'DRAFT') {
            <p class="text-caption text-ink-3">{{ 'showcase.saveBeforePublish' | transloco }}</p>
          }
          @if (missing().length > 0 && s.status === 'DRAFT') {
            <div #missingBox tabindex="-1" class="outline-none" [attr.role]="publishTried() ? 'alert' : null" data-testid="showcase-missing">
              <p class="text-small font-semibold">{{ 'showcase.missingTitle' | transloco }}</p>
              <ul class="mt-1 list-disc ps-5 text-small text-ink-2">
                @for (key of missing(); track key) {
                  <li>{{ 'showcase.missing.' + key | transloco }}</li>
                }
              </ul>
            </div>
          }
        </section>

        <!-- En-tête -->
        <section class="flex flex-col gap-4 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-head">
          <h2 id="sc-head" class="font-display text-h2 font-bold">{{ 'showcase.sections.header' | transloco }}</h2>
          <app-avatar-picker [currentUrl]="s.avatarUrl" [name]="s.displayName" (uploaded)="onAvatar($event)" (cleared)="avatarFileId.set(null)" />
          <app-form-field [label]="'showcase.headline' | transloco" [hint]="'showcase.headlineHint' | transloco" [error]="fieldError('headline')">
            <input appField formControlName="headline" dir="auto" maxlength="120" data-testid="showcase-headline" />
          </app-form-field>

          <div class="flex flex-col gap-2 rounded-2xl bg-paper p-3" formGroupName="profile">
            <div class="flex flex-wrap items-start gap-2">
              <dl class="min-w-0 flex-1 text-small">
                <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcase.subjects' | transloco }}</dt><dd dir="auto">{{ s.subjects.join(', ') || '—' }}</dd></div>
                <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcase.levels' | transloco }}</dt><dd>{{ levelsText(s.levels) || '—' }}</dd></div>
                <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'onboarding.city' | transloco }}</dt><dd dir="auto">{{ s.city || '—' }}</dd></div>
              </dl>
              <button type="button" appBtn variant="link" size="sm" aria-controls="sc-profile-fields" [attr.aria-expanded]="editProfile()" data-testid="showcase-edit-profile" (click)="editProfile.set(!editProfile())">
                <app-icon name="pencil" [size]="16" />{{ 'showcase.editProfile' | transloco }}
              </button>
            </div>
            @if (editProfile()) {
              <div id="sc-profile-fields" class="flex flex-col gap-3">
                <app-form-field [label]="'onboarding.subjects' | transloco" [error]="subjectsError()">
                  <input appField formControlName="subjects" dir="auto" maxlength="700" data-testid="showcase-subjects" />
                </app-form-field>
                <fieldset class="flex flex-col gap-2">
                  <legend class="mb-1 text-[15px] font-semibold">{{ 'onboarding.levelsLabel' | transloco }}</legend>
                  @for (cycle of cycles; track cycle.key) {
                    <div class="flex flex-col gap-1" role="group" [attr.aria-labelledby]="'sc-cycle-' + cycle.key">
                      <span class="text-caption font-semibold text-ink-3" [id]="'sc-cycle-' + cycle.key">{{ 'onboarding.cycles.' + cycle.key | transloco }}</span>
                      <div class="grid grid-cols-2 gap-x-3 sm:grid-cols-3">
                        @for (level of cycle.levels; track level) {
                          <label class="flex min-h-11 items-center gap-3">
                            <input type="checkbox" class="size-5 accent-primary" [checked]="hasLevel(level)" (change)="toggleLevel(level)" />
                            <span>{{ 'levels.' + level | transloco }}</span>
                          </label>
                        }
                      </div>
                    </div>
                  }
                </fieldset>
                <app-form-field [label]="('onboarding.city' | transloco) + ' ' + ('common.optional' | transloco)">
                  <input appField formControlName="city" dir="auto" maxlength="120" autocomplete="address-level2" data-testid="showcase-city" />
                </app-form-field>
              </div>
            }
          </div>
        </section>

        <!-- À propos -->
        <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-about">
          <h2 id="sc-about" class="font-display text-h2 font-bold">{{ 'showcase.sections.about' | transloco }}</h2>
          <app-form-field [label]="'showcase.about' | transloco" [hint]="'showcase.aboutHint' | transloco" [error]="fieldError('about')">
            <textarea appField formControlName="about" dir="auto" rows="8" maxlength="2000" class="py-3" data-testid="showcase-about"></textarea>
          </app-form-field>
          <p class="-mt-2 text-end text-caption text-ink-3" aria-live="polite"><bdi dir="ltr">{{ aboutLength() }}/2000</bdi></p>
        </section>

        <!-- Diplômes -->
        <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-diplomas" formArrayName="diplomas">
          <h2 id="sc-diplomas" class="font-display text-h2 font-bold">{{ 'showcase.sections.diplomas' | transloco }}</h2>
          @for (d of diplomas.controls; track d; let i = $index) {
            <fieldset class="flex flex-col gap-3 rounded-2xl bg-paper p-3" [formGroupName]="i" [attr.data-testid]="'showcase-diploma-' + i">
              <legend class="sr-only">{{ 'showcase.diplomaN' | transloco: { n: i + 1 } }}</legend>
              <app-form-field [label]="'showcase.diplomaTitle' | transloco" [error]="itemError(d.controls.title)">
                <input appField formControlName="title" dir="auto" maxlength="160" />
              </app-form-field>
              <div class="grid gap-3 sm:grid-cols-[1fr_120px]">
                <app-form-field [label]="('showcase.institution' | transloco) + ' ' + ('common.optional' | transloco)">
                  <input appField formControlName="institution" dir="auto" maxlength="160" />
                </app-form-field>
                <app-form-field [label]="('showcase.year' | transloco) + ' ' + ('common.optional' | transloco)" [error]="itemError(d.controls.year)">
                  <input appField formControlName="year" type="number" inputmode="numeric" dir="ltr" min="1950" [max]="currentYear" />
                </app-form-field>
              </div>
              <div class="flex flex-wrap gap-1">
                <button type="button" appBtn variant="soft" size="sm" [attr.data-testid]="'diploma-up-' + i" [disabled]="i === 0" [attr.aria-label]="'showcase.moveUp' | transloco: { n: i + 1 }" (click)="move(diplomas, i, -1, 'diploma')">
                  <app-icon name="arrow-up" [size]="18" />
                </button>
                <button type="button" appBtn variant="soft" size="sm" [attr.data-testid]="'diploma-down-' + i" [disabled]="i === diplomas.length - 1" [attr.aria-label]="'showcase.moveDown' | transloco: { n: i + 1 }" (click)="move(diplomas, i, 1, 'diploma')">
                  <app-icon name="arrow-down" [size]="18" />
                </button>
                <button type="button" appBtn variant="link" size="sm" class="ms-auto text-danger" [attr.aria-label]="'showcase.removeN' | transloco: { n: i + 1 }" (click)="removeAt(diplomas, i)">
                  <app-icon name="trash-2" [size]="18" />{{ 'showcase.remove' | transloco }}
                </button>
              </div>
            </fieldset>
          }
          @if (diplomas.length < maxItems) {
            <button type="button" appBtn variant="secondary" size="sm" class="self-start" data-testid="showcase-add-diploma" (click)="addDiploma()">
              <app-icon name="plus" [size]="18" />{{ 'showcase.addDiploma' | transloco }}
            </button>
          }
        </section>

        <!-- Parcours -->
        <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-experiences" formArrayName="experiences">
          <h2 id="sc-experiences" class="font-display text-h2 font-bold">{{ 'showcase.sections.experiences' | transloco }}</h2>
          @for (e of experiences.controls; track e; let i = $index) {
            <fieldset class="flex flex-col gap-3 rounded-2xl bg-paper p-3" [formGroupName]="i" [attr.data-testid]="'showcase-experience-' + i">
              <legend class="sr-only">{{ 'showcase.experienceN' | transloco: { n: i + 1 } }}</legend>
              <app-form-field [label]="'showcase.role' | transloco" [error]="itemError(e.controls.role)">
                <input appField formControlName="role" dir="auto" maxlength="160" />
              </app-form-field>
              <app-form-field [label]="('showcase.organization' | transloco) + ' ' + ('common.optional' | transloco)">
                <input appField formControlName="organization" dir="auto" maxlength="160" />
              </app-form-field>
              <div class="grid grid-cols-2 gap-3">
                <app-form-field [label]="'showcase.startYear' | transloco" [error]="itemError(e.controls.startYear)">
                  <input appField formControlName="startYear" type="number" inputmode="numeric" dir="ltr" min="1950" [max]="currentYear" />
                </app-form-field>
                <app-form-field [label]="'showcase.endYear' | transloco" [error]="endYearError(e)">
                  <input appField formControlName="endYear" type="number" inputmode="numeric" dir="ltr" min="1950" [max]="currentYear" />
                </app-form-field>
              </div>
              <label class="flex min-h-11 items-center gap-3">
                <input type="checkbox" class="size-5 accent-primary" formControlName="current" (change)="onCurrent(e.controls.current.value, e.controls.endYear)" />
                <span>{{ 'showcase.current' | transloco }}</span>
              </label>
              <app-form-field [label]="('showcase.description' | transloco) + ' ' + ('common.optional' | transloco)" [error]="itemError(e.controls.description)">
                <textarea appField formControlName="description" dir="auto" rows="3" maxlength="500" class="py-3"></textarea>
              </app-form-field>
              <div class="flex flex-wrap gap-1">
                <button type="button" appBtn variant="soft" size="sm" [attr.data-testid]="'experience-up-' + i" [disabled]="i === 0" [attr.aria-label]="'showcase.moveUp' | transloco: { n: i + 1 }" (click)="move(experiences, i, -1, 'experience')">
                  <app-icon name="arrow-up" [size]="18" />
                </button>
                <button type="button" appBtn variant="soft" size="sm" [attr.data-testid]="'experience-down-' + i" [disabled]="i === experiences.length - 1" [attr.aria-label]="'showcase.moveDown' | transloco: { n: i + 1 }" (click)="move(experiences, i, 1, 'experience')">
                  <app-icon name="arrow-down" [size]="18" />
                </button>
                <button type="button" appBtn variant="link" size="sm" class="ms-auto text-danger" [attr.aria-label]="'showcase.removeN' | transloco: { n: i + 1 }" (click)="removeAt(experiences, i)">
                  <app-icon name="trash-2" [size]="18" />{{ 'showcase.remove' | transloco }}
                </button>
              </div>
            </fieldset>
          }
          @if (experiences.length < maxItems) {
            <button type="button" appBtn variant="secondary" size="sm" class="self-start" data-testid="showcase-add-experience" (click)="addExperience()">
              <app-icon name="plus" [size]="18" />{{ 'showcase.addExperience' | transloco }}
            </button>
          }
        </section>

        <!-- Modalités et tarif -->
        <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-modes">
          <h2 id="sc-modes" class="font-display text-h2 font-bold">{{ 'showcase.sections.modes' | transloco }}</h2>
          <fieldset class="flex flex-wrap gap-x-5" formGroupName="modes">
            <legend class="sr-only">{{ 'showcase.sections.modes' | transloco }}</legend>
            @for (mode of modes; track mode) {
              <label class="flex min-h-11 items-center gap-3">
                <input type="checkbox" class="size-5 accent-primary" [formControlName]="mode" [attr.data-testid]="'showcase-mode-' + mode" />
                <span>{{ 'showcase.mode.' + mode | transloco }}</span>
              </label>
            }
          </fieldset>
          <app-form-field [label]="('showcase.priceNote' | transloco) + ' ' + ('common.optional' | transloco)" [hint]="'showcase.priceNoteHint' | transloco">
            <input appField formControlName="priceNote" dir="auto" maxlength="120" data-testid="showcase-price" />
          </app-form-field>
        </section>

        <!-- Contact -->
        <section class="flex flex-col gap-3 rounded-[18px] bg-surface p-4 shadow-card" aria-labelledby="sc-contact">
          <h2 id="sc-contact" class="font-display text-h2 font-bold">{{ 'showcase.sections.contact' | transloco }}</h2>
          <p class="flex items-start gap-2 rounded-2xl bg-primary-tint p-3 text-small text-primary-strong">
            <app-icon name="shield-check" [size]="18" />{{ 'showcase.contactNote' | transloco }}
          </p>
          <app-form-field [label]="'showcase.whatsapp' | transloco" prefix="+216" [error]="contactError('whatsapp')">
            <input appField formControlName="whatsapp" type="tel" inputmode="tel" dir="ltr" autocomplete="tel-national" data-testid="showcase-whatsapp" />
          </app-form-field>
          <label class="-mt-1 flex min-h-11 items-center gap-3">
            <input type="checkbox" role="switch" class="size-5 accent-primary" formControlName="showWhatsapp" data-testid="showcase-show-whatsapp" />
            <span>{{ 'showcase.show' | transloco }}</span>
          </label>
          <app-form-field [label]="'showcase.phone' | transloco" prefix="+216" [error]="contactError('phone')">
            <input appField formControlName="phone" type="tel" inputmode="tel" dir="ltr" autocomplete="tel-national" data-testid="showcase-phone" />
          </app-form-field>
          <label class="-mt-1 flex min-h-11 items-center gap-3">
            <input type="checkbox" role="switch" class="size-5 accent-primary" formControlName="showPhone" data-testid="showcase-show-phone" />
            <span>{{ 'showcase.show' | transloco }}</span>
          </label>
          <app-form-field [label]="'showcase.email' | transloco" [error]="contactError('email')">
            <input appField formControlName="email" type="email" dir="ltr" autocomplete="email" maxlength="254" data-testid="showcase-email" />
          </app-form-field>
          <label class="-mt-1 flex min-h-11 items-center gap-3">
            <input type="checkbox" role="switch" class="size-5 accent-primary" formControlName="showEmail" data-testid="showcase-show-email" />
            <span>{{ 'showcase.show' | transloco }}</span>
          </label>
        </section>

        <p class="sr-only" role="status" aria-live="polite">{{ announcement() }}</p>
        @if (saveError(); as code) {
          <p class="font-semibold text-danger" role="alert" data-testid="showcase-error">{{ (code === 'FORM' ? 'showcase.formInvalid' : 'errors.' + code) | transloco }}</p>
        }
        <div class="sticky bottom-0 z-10 -mx-4 flex gap-2 bg-canvas/95 px-4 pt-3 pb-[calc(12px+env(safe-area-inset-bottom))]">
          <button type="submit" appBtn size="lg" [block]="true" data-testid="showcase-save" [loading]="saving()" [disabled]="uploading()">
            {{ 'common.save' | transloco }}
          </button>
        </div>
      </form>
    } @else {
      <div class="mx-auto flex max-w-2xl flex-col gap-4" role="status" [attr.aria-label]="'app.loading' | transloco">
        <app-skeleton h="40" r="12" w="60%" />
        <app-skeleton h="96" r="18" />
        <app-skeleton h="240" r="18" />
      </div>
    }
  `,
})
export class ShowcaseEditorPage implements LeaveGuarded {
  private readonly api = inject(ShowcaseApi);
  private readonly meApi = inject(MeApi);
  private readonly session = inject(SessionStore);
  private readonly fb = inject(NonNullableFormBuilder);
  private readonly sheets = inject(SheetService);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly host = inject<ElementRef<HTMLElement>>(ElementRef);
  private readonly injector = inject(Injector);

  protected readonly cycles = LEVEL_CYCLES;
  protected readonly modes = TEACHING_MODES;
  protected readonly maxItems = MAX_ITEMS;
  protected readonly currentYear = new Date().getFullYear();

  readonly form = buildShowcaseForm(this.fb);
  protected readonly showcase = signal<ShowcaseView | null>(null);
  protected readonly loadError = signal<string | null>(null);
  protected readonly saving = signal(false);
  protected readonly publishing = signal(false);
  protected readonly saveError = signal<string | null>(null);
  protected readonly dirty = signal(false);
  protected readonly editProfile = signal(false);
  protected readonly publishTried = signal(false);
  protected readonly announcement = signal('');
  /** Photo envoyée mais pas encore enregistrée dans le profil. */
  protected readonly avatarFileId = signal<string | null>(null);
  private readonly picker = viewChild(AvatarPickerComponent);
  protected readonly uploading = computed(() => this.picker()?.busy() ?? false);
  /** Champs manquants pour publier : ceux de la vitrine enregistrée, ou ceux renvoyés par SHOWCASE_INCOMPLETE. */
  protected readonly missing = signal<string[]>([]);
  private readonly levelsValue = signal<SchoolLevel[]>([]);
  protected readonly aboutLength = signal(0);
  protected readonly diplomas = this.form.controls.diplomas;
  protected readonly experiences = this.form.controls.experiences;
  private readonly submitted = signal(false);

  constructor() {
    this.form.valueChanges.pipe(takeUntilDestroyed(inject(DestroyRef))).subscribe(() => {
      this.dirty.set(true);
      this.aboutLength.set(this.form.controls.about.value.length);
      this.levelsValue.set(this.form.controls.profile.controls.levels.value);
    });
    this.load();
  }

  load(): void {
    this.loadError.set(null);
    this.api.mine().subscribe({
      next: (view) => this.apply(view),
      error: (err) => this.loadError.set(errorCode(err)),
    });
  }

  // ---- enregistrement

  save(): void {
    if (this.saving() || this.uploading()) return;
    this.submitted.set(true);
    this.saveError.set(null);
    const subjects = parseSubjects(this.form.controls.profile.controls.subjects.value);
    if (this.form.invalid || subjects.length > MAX_SUBJECTS) {
      this.form.markAllAsTouched();
      this.saveError.set('FORM');
      this.focusFirstInvalid();
      return;
    }
    this.saving.set(true);
    const profileChanged = this.form.controls.profile.dirty || this.avatarFileId() !== null;
    const profile$: Observable<Me | null> = profileChanged ? this.saveProfile(subjects) : of(null);
    profile$
      .pipe(
        switchMap(() => this.api.update(showcaseRequest(this.form))),
        finalize(() => this.saving.set(false)),
      )
      .subscribe({
        next: (view) => {
          this.apply(view);
          this.toasts.success(this.transloco.translate('showcase.saved'));
        },
        error: (err) => this.saveError.set(errorCode(err)),
      });
  }

  private saveProfile(subjects: string[]): Observable<Me> {
    const p = this.form.controls.profile.getRawValue();
    const changed = this.form.controls.profile.dirty;
    return this.meApi
      .updateTeacherProfile({
        bio: null,
        avatarFileId: this.avatarFileId(),
        subjects: changed ? subjects : null,
        levels: changed ? p.levels : null,
        city: changed ? p.city.trim() : null,
      })
      .pipe(tap((me) => this.session.me.set(me)));
  }

  // ---- publication

  publish(): void {
    if (this.publishing() || this.dirty()) return;
    this.publishing.set(true);
    this.publishTried.set(true);
    this.api.publish().pipe(finalize(() => this.publishing.set(false))).subscribe({
      next: (view) => {
        this.apply(view);
        this.toasts.success(this.transloco.translate('showcase.published'));
      },
      error: (err) => {
        const missing = err instanceof HttpErrorResponse ? (err.error as { missing?: unknown } | null)?.missing : null;
        if (errorCode(err) === 'SHOWCASE_INCOMPLETE' && Array.isArray(missing)) {
          this.missing.set(missing as string[]);
          this.focus('[data-testid=showcase-missing]');
        } else {
          this.toasts.error(this.transloco.translate('errors.' + errorCode(err)));
        }
      },
    });
  }

  unpublish(): void {
    if (this.publishing()) return;
    this.publishing.set(true);
    this.api.unpublish().pipe(finalize(() => this.publishing.set(false))).subscribe({
      next: (view) => {
        this.apply(view);
        this.toasts.success(this.transloco.translate('showcase.unpublished'));
      },
      error: (err) => this.toasts.error(this.transloco.translate('errors.' + errorCode(err))),
    });
  }

  // ---- listes

  protected addDiploma(): void {
    this.diplomas.push(diplomaForm(this.fb));
    this.focus(`[data-testid=showcase-diploma-${this.diplomas.length - 1}] input`);
  }

  protected addExperience(): void {
    this.experiences.push(experienceForm(this.fb));
    this.focus(`[data-testid=showcase-experience-${this.experiences.length - 1}] input`);
  }

  protected removeAt(array: FormArray, index: number): void {
    array.removeAt(index);
    array.markAsDirty();
    this.announcement.set(this.transloco.translate('showcase.removedAnnounce'));
  }

  /** Monter / descendre au clavier : le focus suit l'élément déplacé, la nouvelle position est annoncée. */
  protected move(array: FormArray, index: number, delta: -1 | 1, kind: 'diploma' | 'experience'): void {
    const target = moveItem(array, index, delta);
    if (target === index) return;
    this.announcement.set(this.transloco.translate('showcase.movedAnnounce', { n: target + 1, total: array.length }));
    // même sens si le bouton reste actif à la nouvelle position, sinon le bouton inverse
    const stillEnabled = delta < 0 ? target > 0 : target < array.length - 1;
    const button = (delta < 0) === stillEnabled ? 'up' : 'down';
    this.focus(`[data-testid=${kind}-${button}-${target}]`);
  }

  protected onCurrent(current: boolean, endYear: ExperienceEndYear): void {
    if (current) {
      endYear.setValue(null);
      endYear.disable();
    } else {
      endYear.enable();
    }
  }

  // ---- profil (matières, niveaux, ville, photo)

  protected onAvatar(fileId: string): void {
    this.avatarFileId.set(fileId);
    this.dirty.set(true);
  }

  protected hasLevel(level: SchoolLevel): boolean {
    return this.levelsValue().includes(level);
  }

  protected toggleLevel(level: SchoolLevel): void {
    const control = this.form.controls.profile.controls.levels;
    const next = control.value.includes(level) ? control.value.filter((l) => l !== level) : [...control.value, level];
    control.setValue(next);
    control.markAsDirty();
  }

  protected levelsText(levels: readonly string[]): string {
    return levels.map((l) => this.transloco.translate('levels.' + l)).join(', ');
  }

  // ---- erreurs de champ

  protected fieldError(name: 'headline' | 'about'): string | null {
    const control = this.form.controls[name];
    return control.touched && control.hasError('maxlength') ? this.transloco.translate('showcase.errors.tooLong') : null;
  }

  protected itemError(control: { touched: boolean; errors: Record<string, unknown> | null }): string | null {
    if (!control.touched || !control.errors) return null;
    if (control.errors['required']) return this.transloco.translate('showcase.errors.required');
    if (control.errors['year']) return this.transloco.translate('showcase.errors.year', { max: this.currentYear });
    return this.transloco.translate('showcase.errors.tooLong');
  }

  protected endYearError(group: ExperienceGroup): string | null {
    const own = this.itemError(group.controls.endYear);
    if (own) return own;
    if (!group.controls.endYear.touched && !this.submitted()) return null;
    if (group.hasError('endRequired')) return this.transloco.translate('showcase.errors.endRequired');
    if (group.hasError('endBeforeStart')) return this.transloco.translate('showcase.errors.endBeforeStart');
    return null;
  }

  protected subjectsError(): string | null {
    return parseSubjects(this.form.controls.profile.controls.subjects.value).length > MAX_SUBJECTS
      ? this.transloco.translate('showcase.errors.subjects', { max: MAX_SUBJECTS })
      : null;
  }

  protected contactError(channel: 'whatsapp' | 'phone' | 'email'): string | null {
    const control = this.form.controls[channel];
    if (control.touched && control.hasError('phone')) return this.transloco.translate('onboarding.phoneInvalid');
    if (control.touched && control.hasError('email')) return this.transloco.translate('showcase.errors.email');
    if ((control.touched || this.submitted()) && this.form.hasError(channel + 'Required')) {
      return this.transloco.translate('showcase.errors.shownEmpty');
    }
    return null;
  }

  protected statusTone(status: ShowcaseView['status']): 'ok' | 'neutral' | 'revoked' {
    return status === 'PUBLISHED' ? 'ok' : status === 'HIDDEN' ? 'revoked' : 'neutral';
  }

  // ---- sortie

  canLeave(): boolean | Promise<boolean> {
    if (!this.dirty() && !this.uploading()) return true;
    return this.sheets.confirm({
      title: this.transloco.translate('showcase.leaveTitle'),
      message: this.transloco.translate('showcase.leaveText'),
      confirmLabel: this.transloco.translate('showcase.leave'),
      tone: 'warning',
    });
  }

  protected onBeforeUnload(event: BeforeUnloadEvent): void {
    if (!this.dirty()) return;
    event.preventDefault();
    event.returnValue = '';
  }

  private apply(view: ShowcaseView): void {
    this.showcase.set(view);
    this.missing.set(view.missing);
    fillShowcaseForm(this.form, this.fb, view);
    this.aboutLength.set(this.form.controls.about.value.length);
    this.levelsValue.set(this.form.controls.profile.controls.levels.value);
    this.avatarFileId.set(null);
    this.dirty.set(false);
    this.submitted.set(false);
    this.publishTried.set(false);
  }

  private focusFirstInvalid(): void {
    this.focus('[aria-invalid=true]');
  }

  private focus(selector: string): void {
    afterNextRender(() => this.host.nativeElement.querySelector<HTMLElement>(selector)?.focus(), { injector: this.injector });
  }
}

type ExperienceGroup = ReturnType<typeof experienceForm>;
type ExperienceEndYear = ExperienceGroup['controls']['endYear'];
```

Points de relecture :
- enregistrement explicite : `PUT /api/me/teacher-profile` seulement si la photo, les matières, les niveaux ou la ville ont changé, puis `PUT /api/me/showcase` ; la session est mise à jour avec la réponse du profil (`session.me.set`) ;
- formulaire invalide : message `showcase.formInvalid`, focus sur le premier champ `aria-invalid="true"` ;
- garde de sortie (`canLeave`) et `beforeunload` tant que `dirty()` ou qu'une photo est en cours d'envoi ;
- réordonnancement au clavier : `move` déplace le contrôle, annonce « Déplacé en position n sur N » (`role="status"`) et rend le focus au bouton du même sens s'il reste actif, sinon au bouton inverse ;
- texte saisi en `dir="auto"`, téléphones et années en `dir="ltr"`, préfixe `+216` affiché par `app-form-field`.

- [ ] **Step 5: Route, navigation, icônes**

```diff
--- a/src/app/app.routes.ts
+++ b/src/app/app.routes.ts
@@ -33,6 +33,11 @@
     children: [
       { path: '', loadComponent: () => import('./features/teacher/groups-list.page').then((m) => m.GroupsListPage) },
       { path: 'groups/:groupId', loadComponent: () => import('./features/teacher/group-detail.page').then((m) => m.GroupDetailPage) },
+      {
+        path: 'showcase',
+        canDeactivate: [unsavedChangesGuard],
+        loadComponent: () => import('./features/showcase/showcase-editor.page').then((m) => m.ShowcaseEditorPage),
+      },
       { path: 'courses', loadComponent: () => import('./features/courses/courses-list.page').then((m) => m.CoursesListPage) },
       { path: 'courses/:courseId', loadComponent: () => import('./features/courses/course.page').then((m) => m.CoursePage) },
       {
```

```diff
--- a/src/app/app.ts
+++ b/src/app/app.ts
@@ -31,8 +31,9 @@
 }
 
 const NAV: NavLink[] = [
-  { roles: ['TEACHER'], path: '/teacher', label: 'nav.teacher', icon: 'users', exclude: ['/teacher/courses', '/teacher/lessons'] },
+  { roles: ['TEACHER'], path: '/teacher', label: 'nav.teacher', icon: 'users', exclude: ['/teacher/courses', '/teacher/lessons', '/teacher/showcase'] },
   { roles: ['TEACHER'], path: '/teacher/courses', label: 'courses.nav', icon: 'notebook', also: ['/teacher/lessons'] },
+  { roles: ['TEACHER'], path: '/teacher/showcase', label: 'showcase.nav', icon: 'id-card' },
   { roles: ['PARENT'], path: '/parent', label: 'nav.parent', icon: 'users' },
   { roles: ['STUDENT'], path: '/student', label: 'nav.student', icon: 'backpack', exclude: ['/student/courses', '/courses'] },
   { roles: ['STUDENT'], path: '/student/courses', label: 'student.nav.courses', icon: 'notebook', also: ['/courses'] },
```

```diff
--- a/src/app/shared/ui/icon.component.ts
+++ b/src/app/shared/ui/icon.component.ts
@@ -1,6 +1,6 @@
 import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
 import {
-  Archive, ArrowLeft, ArrowRight, Backpack, BadgeCheck, Bell, BellRing, CalendarCheck, CalendarX, ClipboardCheck, FileText, Headphones, MapPin,
+  Archive, ArrowDown, ArrowLeft, ArrowRight, ArrowUp, Backpack, BadgeCheck, Bell, BellRing, CalendarCheck, CalendarX, ClipboardCheck, FileText, Headphones, MapPin,
   MessageSquare, Mic, MicOff, Notebook, NotebookPen, Pencil, GripVertical, PhoneOff, ScreenShare, ScreenShareOff, SmilePlus, Upload, Video, VideoOff,
   Wifi, WifiLow, Calendar, Check, ChevronDown, ChevronRight, CircleAlert, CircleCheck,
   Clock, ClockAlert, CloudOff, Copy, Download, Eye, EyeOff, Gauge, Gift, GraduationCap, Hand, House, IdCard, ImageDown, Info,
@@ -12,7 +12,7 @@
 
 /** Jeu d'icônes de la refonte (spec §1.3), servi localement par lucide-angular. */
 const ICONS = {
-  'arrow-left': ArrowLeft, 'arrow-right': ArrowRight, 'chevron-right': ChevronRight, 'chevron-down': ChevronDown,
+  'arrow-left': ArrowLeft, 'arrow-right': ArrowRight, 'arrow-up': ArrowUp, 'arrow-down': ArrowDown, 'chevron-right': ChevronRight, 'chevron-down': ChevronDown,
   plus: Plus, minus: Minus, users: Users, user: User, 'user-plus': UserPlus, 'user-minus': UserMinus, 'user-check': UserCheck,
   clock: Clock, 'clock-alert': ClockAlert, lock: Lock, 'lock-keyhole': LockKeyhole, sparkles: Sparkles, copy: Copy, check: Check,
   x: X, 'message-circle': MessageCircle, send: Send, 'maximize-2': Maximize2, download: Download, 'refresh-cw': RefreshCw,
```

- [ ] **Step 6: Carte « Pour bien démarrer » du prof : « Publier ma vitrine »**

```diff
--- a/src/app/features/teacher/groups-list.page.ts
+++ b/src/app/features/teacher/groups-list.page.ts
@@ -3,7 +3,7 @@
 import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
 import { Router, RouterLink } from '@angular/router';
 import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
-import { finalize, forkJoin } from 'rxjs';
+import { catchError, finalize, forkJoin, map, of } from 'rxjs';
 import { errorCode } from '../../core/api/api-error';
 import { CreateGroupRequest, GroupView, PlanInfo, SchoolLevel } from '../../core/api/api.types';
 import { ShellLayout } from '../../core/layout/shell-layout';
@@ -25,6 +25,7 @@
 import { SkeletonComponent } from '../../shared/ui/skeleton.component';
 import { SheetService } from '../../shared/ui/sheet.service';
 import { TopBarComponent } from '../../shared/ui/top-bar.component';
+import { ShowcaseApi } from '../showcase/showcase.api';
 import { GroupCreatedComponent } from './group-created.component';
 import { TeacherApi } from './teacher.api';
 
@@ -244,6 +245,7 @@
 })
 export class GroupsListPage {
   private readonly api = inject(TeacherApi);
+  private readonly showcaseApi = inject(ShowcaseApi);
   private readonly fb = inject(NonNullableFormBuilder);
   private readonly sheets = inject(SheetService);
   private readonly transloco = inject(TranslocoService);
@@ -271,13 +273,22 @@
     const plan = this.plan();
     return plan?.plan === 'FREE' && this.activeGroups().length >= plan.limits.maxGroups;
   });
-  /** Carte « Pour bien démarrer » : profil complété, premier groupe, premier élève. */
+  /** Vitrine publiée (action « Publier ma vitrine » de la carte, hors complétion du profil) ; faux si indisponible. */
+  readonly showcasePublished = toSignal(
+    this.showcaseApi.mine().pipe(
+      map((s) => s.status === 'PUBLISHED'),
+      catchError(() => of(false)),
+    ),
+    { initialValue: false },
+  );
+  /** Carte « Pour bien démarrer » : profil complété, premier groupe, premier élève, vitrine publiée. */
   protected readonly startItems = computed<StartItem[]>(() => {
     const missing = this.session.me()?.profileCompletion.missing ?? [];
     return [
       { id: 'profile', labelKey: 'start.items.profile', profile: true, done: !missing.includes('bio') && !missing.includes('avatar') },
       { id: 'group', labelKey: 'start.items.group', profile: true, done: this.activeGroups().length > 0 },
       { id: 'student', labelKey: 'start.items.student', done: this.studentsUsed() > 0 },
+      { id: 'showcase', labelKey: 'start.items.showcase', done: this.showcasePublished() },
     ];
   });
   protected readonly teacherName = computed(() => this.session.me()?.displayName ?? '');
@@ -347,6 +358,10 @@
       this.router.navigateByUrl('/welcome');
       return;
     }
+    if (id === 'showcase') {
+      this.router.navigateByUrl('/teacher/showcase');
+      return;
+    }
     const first = this.activeGroups()[0];
     // premier élève : le lien d'invitation est dans le détail du groupe
     if (id === 'student' && first) this.router.navigate(['/teacher/groups', first.id]);
```

(L'action ne compte pas dans « Termine ton profil » : pas de `profile: true`. Une erreur de chargement laisse l'action non cochée.)

- [ ] **Step 7: Admin : masquer / réafficher la vitrine**

```diff
--- a/src/app/features/admin/admin.api.ts
+++ b/src/app/features/admin/admin.api.ts
@@ -15,4 +15,9 @@
   setPlan(teacherId: string, body: SetPlanRequest) {
     return this.http.put<AdminTeacherView>(`${this.base}/${teacherId}/plan`, body);
   }
+
+  /** Masque (hidden = true) ou réaffiche la vitrine du prof ; renvoie la ligne à jour. */
+  setShowcaseHidden(teacherId: string, hidden: boolean) {
+    return this.http.post<AdminTeacherView>(`${this.base}/${teacherId}/showcase/${hidden ? 'hide' : 'unhide'}`, {});
+  }
 }
```

```diff
--- a/src/app/features/admin/teachers.page.ts
+++ b/src/app/features/admin/teachers.page.ts
@@ -393,6 +393,27 @@
               >
                 {{ 'admin.setFree' | transloco }}
               </button>
+
+              <div class="flex flex-wrap items-center gap-3 border-t border-line-faint pt-4" data-testid="admin-showcase">
+                <span class="text-[15px] font-semibold">{{ 'admin.showcase.title' | transloco }}</span>
+                <app-badge [tone]="t.showcaseStatus === 'PUBLISHED' ? 'ok' : t.showcaseStatus === 'HIDDEN' ? 'revoked' : 'neutral'">
+                  {{ 'admin.showcase.status.' + t.showcaseStatus | transloco }}
+                </app-badge>
+                @if (t.showcaseStatus !== 'NONE') {
+                  <button
+                    type="button"
+                    appBtn
+                    variant="secondary"
+                    size="sm"
+                    class="ms-auto"
+                    [loading]="saving()"
+                    data-testid="admin-showcase-toggle"
+                    (click)="toggleShowcase(t)"
+                  >
+                    {{ (t.showcaseStatus === 'HIDDEN' ? 'admin.showcase.unhide' : 'admin.showcase.hide') | transloco }}
+                  </button>
+                }
+              </div>
             </aside>
           } @else {
             <aside
@@ -570,6 +591,39 @@
     }
     if (ok)
       this.update(teacher, { plan: 'FREE', expiresAt: null, paymentRef: null }, 'admin.toastFree');
+  }
+
+  /** Masquer demande confirmation (la vitrine disparaît de l'annuaire) ; réafficher est immédiat. */
+  async toggleShowcase(teacher: AdminTeacherView): Promise<void> {
+    if (this.saving() || this.confirming()) return;
+    const hide = teacher.showcaseStatus !== 'HIDDEN';
+    if (hide) {
+      this.confirming.set(true);
+      let ok = false;
+      try {
+        ok = await this.sheets.confirm({
+          title: this.transloco.translate('admin.showcase.hideTitle', { name: teacher.displayName }),
+          message: this.transloco.translate('admin.showcase.hideText'),
+          confirmLabel: this.transloco.translate('admin.showcase.hide'),
+          icon: 'eye-off',
+        });
+      } finally {
+        this.confirming.set(false);
+      }
+      if (!ok) return;
+    }
+    this.saving.set(true);
+    this.api.setShowcaseHidden(teacher.id, hide).subscribe({
+      next: (updated) => {
+        this.saving.set(false);
+        this.teachers.update((list) => (list ?? []).map((t) => (t.id === updated.id ? updated : t)));
+        this.toasts.success(this.transloco.translate(hide ? 'admin.showcase.hidden' : 'admin.showcase.shown', { name: updated.displayName }));
+      },
+      error: (err) => {
+        this.saving.set(false);
+        this.toasts.error(this.transloco.translate(`errors.${errorCode(err)}`));
+      },
+    });
   }
 
   private update(
```

- [ ] **Step 8: Textes FR et AR**

Outil de fusion (identique à la tâche 3 ; à recréer si le dossier temporaire a été vidé) :

```bash
cat > "${TMPDIR:-/tmp}/merge-i18n.mjs" <<'EOF'
// Fusion profonde de clés i18n dans public/i18n/<lang>.json, sans écraser une clé existante.
// Usage (depuis elearn-frontend) : node merge-i18n.mjs public/i18n/fr.json ajout-fr.json
import { readFileSync, writeFileSync } from 'node:fs';
const [target, addition] = process.argv.slice(2);
const base = JSON.parse(readFileSync(target, 'utf8'));
const extra = JSON.parse(readFileSync(addition, 'utf8'));
function merge(into, from, path) {
  for (const [key, value] of Object.entries(from)) {
    const where = path ? `${path}.${key}` : key;
    if (value && typeof value === 'object') {
      if (into[key] !== undefined && (typeof into[key] !== 'object' || into[key] === null)) throw new Error(`conflit : ${where}`);
      into[key] ??= {};
      merge(into[key], value, where);
    } else {
      if (into[key] !== undefined) throw new Error(`clé déjà présente : ${where}`);
      into[key] = value;
    }
  }
}
merge(base, extra, '');
writeFileSync(target, JSON.stringify(base, null, 2) + '\n');
console.log(`${target} : clés ajoutées depuis ${addition}`);
EOF
```

Créer `"${TMPDIR:-/tmp}/i18n-t5-fr.json"` :

```json
{
  "showcase": {
    "nav": "Ma vitrine",
    "title": "Ma vitrine",
    "subtitle": "Votre page de présentation, visible par les parents et les élèves quand vous la publiez.",
    "preview": "Aperçu",
    "loadError": "Impossible de charger votre vitrine.",
    "status": {
      "DRAFT": "Brouillon",
      "PUBLISHED": "Publiée",
      "HIDDEN": "Masquée",
      "NONE": "Aucune"
    },
    "statusText": {
      "DRAFT": "Brouillon — non visible. Publiez-la pour apparaître dans l’annuaire.",
      "PUBLISHED": "Publiée — visible dans l’annuaire par les parents et les élèves.",
      "HIDDEN": "Masquée par l’équipe eLearn : elle n’apparaît plus dans l’annuaire. Contactez-nous pour en savoir plus.",
      "NONE": ""
    },
    "publish": "Publier",
    "unpublish": "Retirer",
    "published": "Votre vitrine est publiée.",
    "unpublished": "Votre vitrine n’est plus visible.",
    "saved": "Vitrine enregistrée.",
    "saveBeforePublish": "Enregistrez vos modifications avant de publier.",
    "missingTitle": "Pour publier, il manque :",
    "missing": {
      "photoOrHeadline": "une photo ou un titre (en-tête)",
      "subjects": "au moins une matière (en-tête, « Modifier »)",
      "about": "une présentation (À propos)"
    },
    "sections": {
      "header": "En-tête",
      "about": "À propos",
      "diplomas": "Diplômes",
      "experiences": "Parcours",
      "modes": "Modalités et tarif",
      "contact": "Contact"
    },
    "headline": "Titre",
    "headlineHint": "Par exemple : Professeur de mathématiques au lycée",
    "subjects": "Matières :",
    "levels": "Niveaux :",
    "editProfile": "Modifier",
    "about": "Présentation",
    "aboutHint": "Votre approche, votre expérience, ce que vos élèves peuvent attendre. Texte simple, retours à la ligne conservés.",
    "diplomaN": "Diplôme {{n}}",
    "diplomaTitle": "Intitulé du diplôme",
    "institution": "Établissement",
    "year": "Année",
    "addDiploma": "Ajouter un diplôme",
    "experienceN": "Étape {{n}} du parcours",
    "role": "Poste ou fonction",
    "organization": "Établissement ou structure",
    "startYear": "Début (année)",
    "endYear": "Fin (année)",
    "current": "En cours",
    "description": "Description",
    "addExperience": "Ajouter une étape",
    "moveUp": "Monter l’élément {{n}}",
    "moveDown": "Descendre l’élément {{n}}",
    "removeN": "Supprimer l’élément {{n}}",
    "remove": "Supprimer",
    "movedAnnounce": "Déplacé en position {{n}} sur {{total}}.",
    "removedAnnounce": "Élément supprimé.",
    "mode": {
      "ONLINE": "En ligne",
      "IN_PERSON": "En présentiel",
      "AT_HOME": "À domicile"
    },
    "priceNote": "Tarif indicatif",
    "priceNoteHint": "Texte libre, par exemple : 40 DT / mois",
    "contactNote": "Vos coordonnées sont visibles par les parents et les élèves majeurs uniquement, et seulement pour les canaux que vous affichez.",
    "whatsapp": "WhatsApp",
    "phone": "Téléphone",
    "email": "E-mail",
    "show": "Afficher sur ma vitrine",
    "formInvalid": "Vérifiez les champs signalés.",
    "errors": {
      "required": "Champ obligatoire.",
      "tooLong": "Texte trop long.",
      "year": "Année entre 1950 et {{max}}.",
      "endRequired": "Indiquez l’année de fin, ou cochez « En cours ».",
      "endBeforeStart": "La fin ne peut pas précéder le début.",
      "email": "Adresse e-mail invalide.",
      "shownEmpty": "Renseignez ce contact ou décochez « Afficher ».",
      "subjects": "{{max}} matières au maximum."
    },
    "leaveTitle": "Quitter sans enregistrer ?",
    "leaveText": "Vos modifications de la vitrine seront perdues.",
    "leave": "Quitter"
  },
  "start": {
    "items": {
      "showcase": "Publier ma vitrine"
    }
  },
  "admin": {
    "showcase": {
      "title": "Vitrine",
      "status": {
        "NONE": "Aucune",
        "DRAFT": "Brouillon",
        "PUBLISHED": "Publiée",
        "HIDDEN": "Masquée"
      },
      "hide": "Masquer la vitrine",
      "unhide": "Réafficher",
      "hideTitle": "Masquer la vitrine de {{name}} ?",
      "hideText": "Elle disparaît de l’annuaire et ne peut plus être consultée. Vous pourrez la réafficher.",
      "hidden": "Vitrine de {{name}} masquée.",
      "shown": "Vitrine de {{name}} réaffichée."
    }
  },
  "errors": {
    "SHOWCASE_INCOMPLETE": "La vitrine est incomplète."
  }
}
```

Créer `"${TMPDIR:-/tmp}/i18n-t5-ar.json"` :

```json
{
  "showcase": {
    "nav": "واجهتي",
    "title": "واجهتي",
    "subtitle": "صفحة تقديمكم، يراها الأولياء والتلاميذ عند نشرها.",
    "preview": "معاينة",
    "loadError": "تعذّر تحميل واجهتكم.",
    "status": {
      "DRAFT": "مسودّة",
      "PUBLISHED": "منشورة",
      "HIDDEN": "مخفيّة",
      "NONE": "لا توجد"
    },
    "statusText": {
      "DRAFT": "مسودّة — غير ظاهرة. انشروها لتظهروا في الدليل.",
      "PUBLISHED": "منشورة — ظاهرة في الدليل للأولياء والتلاميذ.",
      "HIDDEN": "أخفاها فريق eLearn: لم تعد تظهر في الدليل. تواصلوا معنا لمزيد من المعلومات.",
      "NONE": ""
    },
    "publish": "نشر",
    "unpublish": "سحب",
    "published": "تمّ نشر واجهتكم.",
    "unpublished": "لم تعد واجهتكم ظاهرة.",
    "saved": "تمّ حفظ الواجهة.",
    "saveBeforePublish": "احفظوا تعديلاتكم قبل النشر.",
    "missingTitle": "للنشر، ينقص:",
    "missing": {
      "photoOrHeadline": "صورة أو عنوان (الرأسية)",
      "subjects": "مادّة واحدة على الأقلّ (الرأسية، «تعديل»)",
      "about": "تقديم (نبذة)"
    },
    "sections": {
      "header": "الرأسية",
      "about": "نبذة",
      "diplomas": "الشهادات",
      "experiences": "المسيرة",
      "modes": "طرق التدريس والتعريفة",
      "contact": "التواصل"
    },
    "headline": "العنوان",
    "headlineHint": "مثال: أستاذ رياضيات في المعهد",
    "subjects": "المواد:",
    "levels": "المستويات:",
    "editProfile": "تعديل",
    "about": "التقديم",
    "aboutHint": "طريقتكم وخبرتكم وما يمكن أن ينتظره تلاميذكم. نصّ بسيط، مع الحفاظ على الأسطر.",
    "diplomaN": "الشهادة {{n}}",
    "diplomaTitle": "اسم الشهادة",
    "institution": "المؤسّسة",
    "year": "السنة",
    "addDiploma": "إضافة شهادة",
    "experienceN": "المرحلة {{n}} من المسيرة",
    "role": "الخطّة أو الوظيفة",
    "organization": "المؤسّسة أو الهيكل",
    "startYear": "البداية (السنة)",
    "endYear": "النهاية (السنة)",
    "current": "حاليًا",
    "description": "الوصف",
    "addExperience": "إضافة مرحلة",
    "moveUp": "رفع العنصر {{n}}",
    "moveDown": "إنزال العنصر {{n}}",
    "removeN": "حذف العنصر {{n}}",
    "remove": "حذف",
    "movedAnnounce": "نُقل إلى الموضع {{n}} من {{total}}.",
    "removedAnnounce": "تمّ حذف العنصر.",
    "mode": {
      "ONLINE": "عن بعد",
      "IN_PERSON": "حضوريًا",
      "AT_HOME": "في المنزل"
    },
    "priceNote": "تعريفة تقريبية",
    "priceNoteHint": "نصّ حرّ، مثال: 40 د.ت / شهر",
    "contactNote": "معطيات التواصل ظاهرة للأولياء والتلاميذ الرّاشدين فقط، وللقنوات التي تختارون إظهارها فقط.",
    "whatsapp": "واتساب",
    "phone": "الهاتف",
    "email": "البريد الإلكتروني",
    "show": "إظهار في واجهتي",
    "formInvalid": "تثبّتوا من الحقول المشار إليها.",
    "errors": {
      "required": "حقل إجباري.",
      "tooLong": "النصّ طويل جدًّا.",
      "year": "سنة بين 1950 و{{max}}.",
      "endRequired": "أدخلوا سنة النهاية، أو اختاروا «حاليًا».",
      "endBeforeStart": "لا يمكن أن تسبق النهايةُ البداية.",
      "email": "بريد إلكتروني غير صالح.",
      "shownEmpty": "أدخلوا وسيلة التواصل هذه أو ألغوا «إظهار».",
      "subjects": "{{max}} مواد على الأكثر."
    },
    "leaveTitle": "المغادرة دون حفظ؟",
    "leaveText": "ستضيع تعديلاتكم على الواجهة.",
    "leave": "مغادرة"
  },
  "start": {
    "items": {
      "showcase": "نشر واجهتي"
    }
  },
  "admin": {
    "showcase": {
      "title": "الواجهة",
      "status": {
        "NONE": "لا توجد",
        "DRAFT": "مسودّة",
        "PUBLISHED": "منشورة",
        "HIDDEN": "مخفيّة"
      },
      "hide": "إخفاء الواجهة",
      "unhide": "إعادة الإظهار",
      "hideTitle": "إخفاء واجهة {{name}}؟",
      "hideText": "تختفي من الدليل ولا يمكن الاطّلاع عليها. يمكنكم إعادة إظهارها.",
      "hidden": "تمّ إخفاء واجهة {{name}}.",
      "shown": "تمّت إعادة إظهار واجهة {{name}}."
    }
  },
  "errors": {
    "SHOWCASE_INCOMPLETE": "الواجهة غير مكتملة."
  }
}
```

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/fr.json "${TMPDIR:-/tmp}/i18n-t5-fr.json"
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/ar.json "${TMPDIR:-/tmp}/i18n-t5-ar.json"
```

- [ ] **Step 9: Build et contrôles**

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
grep -l "app-showcase-editor-page" dist/*/browser/main-*.js                          # vide (chunk paresseux)
grep -rn "innerHTML\|bypassSecurityTrust" src/app/features/showcase                  # vide
```

Expected : build réussi, `Initial total` **569,24 kB** (icônes et entrée de navigation), chunk `showcase-editor-page` ≈ 31 kB ; greps vides.

- [ ] **Step 10: Parcours manuel (backend de la tâche 4 lancé) — spec §7.4 et §7.7**

1. Prof : menu « Ma vitrine » → bandeau « Brouillon — non visible », liste « Pour publier, il manque : … ».
2. Remplir titre, présentation (compteur `n/2000`), deux diplômes et trois étapes ; réordonner au clavier (Tab jusqu'à « Monter l'élément 2 », Entrée : le focus suit, l'annonce est lue) ; cocher « En cours » sur une étape (année de fin désactivée et vidée) ; saisir une fin avant le début → message sous le champ.
3. Contacts : WhatsApp `20 123 456` affiché, téléphone invalide `123` → « Numéro tunisien de 8 chiffres, par exemple 20 123 456. » ; cocher « Afficher » sur l'e-mail vide → « Renseignez ce contact ou décochez « Afficher » ».
4. « Modifier » (en-tête) : changer la ville et une matière ; nouvelle photo ; « Enregistrer » → toast « Vitrine enregistrée. », photo et ville à jour dans l'en-tête.
5. Modifier un champ puis cliquer « Mes groupes » → feuille « Quitter sans enregistrer ? » ; recharger l'onglet → alerte du navigateur.
6. « Publier » désactivé tant que des modifications ne sont pas enregistrées ; après enregistrement : « Publier » → bandeau « Publiée » ; avec une présentation vidée → erreur `SHOWCASE_INCOMPLETE` listée, focus sur la liste.
7. « Aperçu » → `/profs/<id>` (page de la tâche 6 ; avant elle, la route renvoie vers l'accueil).
8. Carte « Pour bien démarrer » de `/teacher` : « Publier ma vitrine » cochée après publication.
9. Admin `/admin` : sélectionner le prof → bloc « Vitrine » (badge « Publiée ») → « Masquer la vitrine » (confirmation) → badge « Masquée », toast ; « Réafficher ». Prof : bandeau « Masquée par l'équipe eLearn », sans Publier ni Retirer.
10. Arabe : vouvoiement pluriel, champs et boutons en miroir, années et téléphones lisibles de gauche à droite ; mobile : bouton « Enregistrer » collé en bas.

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-frontend` — créés : `src/app/features/showcase/showcase.api.ts`, `src/app/features/showcase/showcase-form.ts`, `src/app/features/showcase/showcase-editor.page.ts` ; modifiés : `src/app/app.routes.ts`, `src/app/app.ts`, `src/app/shared/ui/icon.component.ts`, `src/app/features/teacher/groups-list.page.ts`, `src/app/features/admin/admin.api.ts`, `src/app/features/admin/teachers.page.ts`, `public/i18n/fr.json`, `public/i18n/ar.json`.
- `elearn-backend`, `elearn-infra` : aucun.

## Task 6: Frontend — annuaire `/profs`, page vitrine `/profs/:teacherId`, liens depuis les groupes et la fiche enfant

**Files:**
- Create: `elearn-frontend/src/app/features/showcase/directory.page.ts`, `showcase.page.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`, `src/app/app.ts`, `src/app/shared/ui/icon.component.ts`
- Modify: `elearn-frontend/src/app/features/student/my-groups.page.ts`
- Modify: `elearn-frontend/src/app/features/parent/children.page.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `public/i18n/ar.json`

**Interfaces:**
- Consumes :
  - tâche 5 : `ShowcaseApi.directory(filters: DirectoryFilters, page: number)`, `ShowcaseApi.teacher(teacherId: string)`, `DirectoryFilters` ; clés `showcase.mode.*`, `showcase.sections.*`, `showcase.subjects`, `showcase.levels`, `showcase.priceNote` ;
  - tâche 4 : `PublicShowcaseView`, `ShowcaseContact`, `TeacherCard`, `TeacherDirectoryPage`, `GroupView.teacherShowcasePublished`, `GroupView.teacherId` ;
  - existant : `SessionStore.roles()`, `LanguageService.lang()`, `pluralKey(lang, base, n)`, `SCHOOL_LEVELS`, `SUBJECT_CHIPS`, `ToastService`, `withComponentInputBinding` (paramètre de route en `input`), `appBtn variant="whatsapp"` (icône incluse).
- Produces :
  - routes `profs` (`DirectoryPage`) et `profs/:teacherId` (`ShowcasePage`, `teacherId = input.required<string>()`), gardes `authGuard` + `onboardedGuard` ;
  - `informalReader(roles: readonly string[]) : boolean` (tutoiement si le compte est seulement élève) ;
  - navigation « Trouver un prof » (`directory.nav`, icône `search`) pour PARENT et STUDENT ; barre du bas élève conservée sur `/profs` ;
  - icônes `phone`, `mail`, `share-2` ;
  - `data-testid` : `directory-q`, `directory-subject`, `directory-level`, `directory-city`, `directory-card`, `directory-more`, `directory-empty`, `directory-error`, `showcase-page`, `showcase-back`, `showcase-back-directory`, `showcase-preview-banner`, `showcase-contact`, `showcase-whatsapp`, `showcase-call`, `showcase-mail`, `showcase-minor`, `showcase-share`, `student-teacher-showcase`, `student-find-teacher`, `child-teacher-showcase` ;
  - clés i18n : `directory.*`, `showcasePage.*`, `student.seeShowcase`, `student.findTeacherText`, `parent.seeShowcase`.

- [ ] **Step 1: Branche (lecture seule)**

```bash
git -C /Users/amine/Desktop/elearn/elearn-frontend branch --show-current     # feature/espaces-utilisateurs
```

- [ ] **Step 2: Annuaire**

Créer `src/app/features/showcase/directory.page.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, inject, signal } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { NonNullableFormBuilder, ReactiveFormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { debounceTime, distinctUntilChanged, Subscription } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { SchoolLevel, TeacherCard } from '../../core/api/api.types';
import { LanguageService } from '../../core/i18n/language.service';
import { SessionStore } from '../../core/session/session.store';
import { pluralKey } from '../../shared/plural';
import { SCHOOL_LEVELS } from '../../shared/school-levels';
import { SUBJECT_CHIPS } from '../../shared/subject-chips';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ToastService } from '../../shared/ui/toast.service';
import { DirectoryFilters, ShowcaseApi } from './showcase.api';

/** Tutoiement pour un compte seulement élève ; vouvoiement pour les parents et les profs. */
export function informalReader(roles: readonly string[]): boolean {
  return roles.includes('STUDENT') && !roles.includes('PARENT') && !roles.includes('TEACHER');
}

/**
 * Annuaire « Trouver un prof » (spec 2026-10-12 §3.5) : filtres matière, niveau, ville, recherche libre ; cartes ;
 * pagination « Voir plus » ; état vide. Réservé aux comptes connectés ; 60 recherches par minute (RATE_LIMITED).
 */
@Component({
  selector: 'app-directory-page',
  imports: [
    ReactiveFormsModule, RouterLink, TranslocoPipe, AvatarComponent, ButtonComponent, EmptyStateComponent, FieldDirective,
    FocusOnInitDirective, FormFieldComponent, IconComponent, SkeletonComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-3xl flex-col gap-5">
      <header>
        <h1 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'directory.title' | transloco }}</h1>
        <p class="text-ink-2">{{ (informal() ? 'directory.introStudent' : 'directory.intro') | transloco }}</p>
      </header>

      <form class="grid gap-3 rounded-[18px] bg-paper-2 p-4 shadow-line sm:grid-cols-2" role="search" [formGroup]="filters" (ngSubmit)="search()">
        <app-form-field class="sm:col-span-2" [label]="'directory.q' | transloco">
          <input appField type="search" formControlName="q" dir="auto" maxlength="80" data-testid="directory-q" />
        </app-form-field>
        <app-form-field [label]="'directory.subject' | transloco">
          <input appField formControlName="subject" dir="auto" maxlength="60" list="directory-subjects" data-testid="directory-subject" />
        </app-form-field>
        <datalist id="directory-subjects">
          @for (chip of chips(); track chip) {
            <option [value]="chip"></option>
          }
        </datalist>
        <app-form-field [label]="'directory.level' | transloco">
          <select appField formControlName="level" data-testid="directory-level">
            <option value="">{{ 'directory.anyLevel' | transloco }}</option>
            @for (level of levels; track level) {
              <option [value]="level">{{ 'levels.' + level | transloco }}</option>
            }
          </select>
        </app-form-field>
        <app-form-field class="sm:col-span-2" [label]="'directory.city' | transloco">
          <input appField formControlName="city" dir="auto" maxlength="80" autocomplete="address-level2" data-testid="directory-city" />
        </app-form-field>
      </form>

      <p class="sr-only" role="status" aria-live="polite">{{ resultAnnouncement() }}</p>

      @if (error(); as code) {
        <div class="flex flex-col items-center gap-3 rounded-[18px] bg-surface p-6 text-center shadow-line" role="alert" data-testid="directory-error">
          <p class="font-semibold text-danger">{{ 'errors.' + code | transloco }}</p>
          <button type="button" appBtn variant="secondary" (click)="search()">
            <app-icon name="refresh-cw" [size]="18" />{{ 'common.retry' | transloco }}
          </button>
        </div>
      } @else if (cards() === null) {
        <div class="flex flex-col gap-3" role="status" [attr.aria-label]="'app.loading' | transloco">
          <app-skeleton h="96" r="18" />
          <app-skeleton h="96" r="18" />
        </div>
      } @else if (cards()!.length === 0) {
        <app-empty-state icon="search" [title]="'directory.emptyTitle' | transloco" [text]="(informal() ? 'directory.emptyTextStudent' : 'directory.emptyText') | transloco" data-testid="directory-empty" />
      } @else {
        <ul class="grid gap-3 sm:grid-cols-2">
          @for (t of cards(); track t.id) {
            <li>
              <a
                class="flex h-full min-h-24 gap-3 rounded-[18px] bg-surface p-4 shadow-card hover:bg-paper-2"
                [routerLink]="['/profs', t.id]"
                data-testid="directory-card"
              >
                @if (t.avatarUrl) {
                  <img [src]="t.avatarUrl" alt="" class="size-14 shrink-0 rounded-full object-cover" loading="lazy" />
                } @else {
                  <app-avatar [name]="t.displayName" tone="teacher" [size]="56" />
                }
                <span class="flex min-w-0 flex-1 flex-col gap-1">
                  <span dir="auto" class="truncate font-display text-[17px] font-bold">{{ t.displayName }}</span>
                  @if (t.headline) {
                    <span dir="auto" class="line-clamp-2 text-small text-ink-2">{{ t.headline }}</span>
                  }
                  <span dir="auto" class="truncate text-small text-ink-3">{{ t.subjects.join(' · ') }}</span>
                  <span class="flex flex-wrap gap-x-3 text-caption text-ink-3">
                    @if (t.city) {
                      <span class="inline-flex items-center gap-1" dir="auto"><app-icon name="map-pin" [size]="14" />{{ t.city }}</span>
                    }
                    @for (mode of t.teachingModes; track mode) {
                      <span>{{ 'showcase.mode.' + mode | transloco }}</span>
                    }
                  </span>
                </span>
              </a>
            </li>
          }
        </ul>
        @if (hasMore()) {
          <button type="button" appBtn variant="secondary" class="self-center" data-testid="directory-more" [loading]="loadingMore()" (click)="more()">
            {{ 'directory.more' | transloco }}
          </button>
        }
      }
    </section>
  `,
})
export class DirectoryPage {
  private readonly api = inject(ShowcaseApi);
  private readonly fb = inject(NonNullableFormBuilder);
  private readonly session = inject(SessionStore);
  private readonly transloco = inject(TranslocoService);
  private readonly language = inject(LanguageService);
  private readonly toasts = inject(ToastService);

  protected readonly levels = SCHOOL_LEVELS;
  protected readonly informal = computed(() => informalReader(this.session.roles()));
  /** Suggestions de matières (puces de l'assistant, dans la langue affichée). */
  protected readonly chips = computed(() =>
    SUBJECT_CHIPS.map((c) => this.transloco.translate('onboarding.chips.' + c)),
  );

  readonly filters = this.fb.group({ q: [''], subject: [''], level: this.fb.control<SchoolLevel | ''>(''), city: [''] });
  protected readonly cards = signal<TeacherCard[] | null>(null);
  protected readonly hasMore = signal(false);
  protected readonly loadingMore = signal(false);
  protected readonly error = signal<string | null>(null);
  protected readonly resultAnnouncement = signal('');
  private page = 0;
  private request: Subscription | null = null;

  constructor() {
    this.filters.valueChanges
      .pipe(debounceTime(350), distinctUntilChanged((a, b) => JSON.stringify(a) === JSON.stringify(b)), takeUntilDestroyed(inject(DestroyRef)))
      .subscribe(() => this.search());
    this.search();
  }

  search(): void {
    this.page = 0;
    this.cards.set(null);
    this.fetch(false);
  }

  more(): void {
    if (this.loadingMore()) return;
    this.page += 1;
    this.loadingMore.set(true);
    this.fetch(true);
  }

  private fetch(append: boolean): void {
    this.error.set(null);
    this.request?.unsubscribe();
    this.request = this.api.directory(this.filters.getRawValue() as DirectoryFilters, this.page).subscribe({
      next: (result) => {
        this.cards.update((list) => (append && list ? [...list, ...result.items] : result.items));
        this.hasMore.set(result.hasMore);
        this.loadingMore.set(false);
        const count = this.cards()?.length ?? 0;
        this.resultAnnouncement.set(
          count === 0
            ? this.transloco.translate('directory.emptyTitle')
            : this.transloco.translate(pluralKey(this.language.lang(), 'directory.shown', count), { count }),
        );
      },
      error: (err) => {
        this.loadingMore.set(false);
        if (!append) {
          this.error.set(errorCode(err));
          return;
        }
        // « Voir plus » en échec : la liste reste affichée
        this.page -= 1;
        this.toasts.error(this.transloco.translate('errors.' + errorCode(err)));
      },
    });
  }
}
```

Filtres appliqués au fil de la saisie (350 ms, sans doublon) ; « Voir plus » ajoute la page suivante (une erreur sur « Voir plus » garde la liste et affiche un toast) ; le nombre de profs affichés est annoncé (`role="status"`, pluriel `pluralKey`). `RATE_LIMITED` s'affiche avec « Réessayer ».

- [ ] **Step 3: Page vitrine**

Créer `src/app/features/showcase/showcase.page.ts` :

```ts
import { DOCUMENT } from '@angular/common';
import { ChangeDetectionStrategy, Component, computed, inject, input, signal } from '@angular/core';
import { toObservable, takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { RouterLink } from '@angular/router';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { catchError, map, of, switchMap } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { PublicShowcaseView } from '../../core/api/api.types';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { StateScreenComponent } from '../../shared/ui/state-screen.component';
import { ToastService } from '../../shared/ui/toast.service';
import { ShowcaseApi } from './showcase.api';

/** Numéro tel que stocké par le serveur (+216 et 8 chiffres) ; toute autre valeur n'ouvre aucun lien. */
const TUNISIAN = /^\+216[2-9]\d{7}$/;

type State = { view: PublicShowcaseView } | { error: string } | null;

/**
 * Page vitrine `/profs/:teacherId` (spec 2026-10-12 §3.5). Textes du prof en texte brut (interpolation, `dir="auto"`).
 * Contacts : ceux renvoyés par le serveur (jamais à un élève mineur) ; sinon encart « Demande à ton parent… » et partage.
 */
@Component({
  selector: 'app-showcase-page',
  imports: [RouterLink, TranslocoPipe, AvatarComponent, ButtonComponent, FocusOnInitDirective, IconComponent, SkeletonComponent, StateScreenComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (state(); as st) {
      @if ('error' in st) {
        <app-state-screen
          [tone]="st.error === 'NOT_FOUND' ? 'neutral' : 'alert'"
          [icon]="st.error === 'NOT_FOUND' ? 'eye-off' : 'cloud-off'"
          [title]="(st.error === 'NOT_FOUND' ? 'showcasePage.notFound' : 'showcasePage.loadError') | transloco"
          [text]="(st.error === 'NOT_FOUND' ? 'showcasePage.notFoundText' : 'errors.' + st.error) | transloco"
        >
          <a appBtn variant="secondary" routerLink="/profs" data-testid="showcase-back-directory">{{ 'showcasePage.backToDirectory' | transloco }}</a>
        </app-state-screen>
      } @else {
        @let v = st.view;
        <article class="mx-auto flex max-w-2xl flex-col gap-5" data-testid="showcase-page">
          <a class="-ms-2 flex min-h-11 items-center gap-1 self-start rounded-full px-2 font-semibold text-ink-2 hover:bg-canvas" [routerLink]="v.preview ? '/teacher/showcase' : '/profs'" data-testid="showcase-back">
            <app-icon name="back" [size]="20" />{{ (v.preview ? 'showcasePage.backToEditor' : 'showcasePage.backToDirectory') | transloco }}
          </a>

          @if (v.preview) {
            <p class="flex items-start gap-2 rounded-2xl bg-primary-tint p-3 text-small text-primary-strong" data-testid="showcase-preview-banner">
              <app-icon name="eye" [size]="18" />{{ (v.published ? 'showcasePage.previewPublished' : 'showcasePage.previewDraft') | transloco }}
            </p>
          }

          <header class="flex flex-col gap-4 rounded-[20px] bg-surface p-5 shadow-card sm:flex-row sm:items-start">
            @if (v.avatarUrl && !photoBroken()) {
              <img [src]="v.avatarUrl" alt="" class="size-24 shrink-0 rounded-full object-cover" (error)="photoBroken.set(true)" />
            } @else {
              <app-avatar [name]="v.displayName" tone="teacher" [size]="96" />
            }
            <div class="flex min-w-0 flex-1 flex-col gap-2">
              <h1 dir="auto" class="font-display text-h1 font-bold" appFocusOnInit>{{ v.displayName }}</h1>
              @if (v.headline) {
                <p dir="auto" class="text-[17px] text-ink-2">{{ v.headline }}</p>
              }
              <dl class="flex flex-col gap-1 text-small">
                @if (v.city) {
                  <div class="flex items-center gap-2"><dt class="sr-only">{{ 'onboarding.city' | transloco }}</dt><app-icon name="map-pin" [size]="16" /><dd dir="auto">{{ v.city }}</dd></div>
                }
                @if (v.subjects.length) {
                  <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcase.subjects' | transloco }}</dt><dd dir="auto">{{ v.subjects.join(', ') }}</dd></div>
                }
                @if (v.levels.length) {
                  <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcase.levels' | transloco }}</dt><dd>{{ levelsText(v.levels) }}</dd></div>
                }
                @if (v.teachingModes.length) {
                  <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcasePage.modes' | transloco }}</dt><dd>{{ modesText(v.teachingModes) }}</dd></div>
                }
                @if (v.priceNote) {
                  <div class="flex flex-wrap gap-1"><dt class="font-semibold">{{ 'showcase.priceNote' | transloco }}</dt><dd dir="auto">{{ v.priceNote }}</dd></div>
                }
              </dl>
            </div>
          </header>

          <!-- Contact -->
          <section class="flex flex-col gap-3 rounded-[20px] bg-surface p-5 shadow-card" aria-labelledby="sp-contact" data-testid="showcase-contact">
            <h2 id="sp-contact" class="font-display text-h2 font-bold">{{ 'showcase.sections.contact' | transloco }}</h2>
            @if (v.contact.visible) {
              @if (whatsappUrl(v); as url) {
                <a appBtn variant="whatsapp" [block]="true" [href]="url" target="_blank" rel="noopener noreferrer" data-testid="showcase-whatsapp">
                  {{ 'showcasePage.whatsapp' | transloco }}
                </a>
              }
              @if (phoneUrl(v); as url) {
                <a appBtn variant="secondary" [block]="true" [href]="url" data-testid="showcase-call">
                  <app-icon name="phone" [size]="20" />{{ 'showcasePage.call' | transloco }}&nbsp;<bdi dir="ltr">{{ v.contact.phone }}</bdi>
                </a>
              }
              @if (v.contact.email; as email) {
                <a appBtn variant="secondary" [block]="true" [href]="'mailto:' + email" data-testid="showcase-mail">
                  <app-icon name="mail" [size]="20" />{{ 'showcasePage.email' | transloco }}
                </a>
              }
              @if (!whatsappUrl(v) && !phoneUrl(v) && !v.contact.email) {
                <p class="text-small text-ink-3">{{ 'showcasePage.noContact' | transloco }}</p>
              }
            } @else {
              <div class="flex flex-col gap-3 rounded-2xl bg-kid-sand p-4 text-kid-sand-ink" data-testid="showcase-minor">
                <p class="flex items-start gap-2 font-semibold"><app-icon name="users" [size]="20" />{{ 'showcasePage.askParent' | transloco }}</p>
                <button type="button" appBtn variant="secondary" size="sm" class="self-start" data-testid="showcase-share" (click)="share(v)">
                  <app-icon name="share-2" [size]="18" />{{ 'showcasePage.share' | transloco }}
                </button>
              </div>
            }
          </section>

          @if (v.about) {
            <section class="flex flex-col gap-2 rounded-[20px] bg-surface p-5 shadow-card" aria-labelledby="sp-about">
              <h2 id="sp-about" class="font-display text-h2 font-bold">{{ 'showcase.sections.about' | transloco }}</h2>
              <p dir="auto" class="whitespace-pre-line break-words text-ink-2">{{ v.about }}</p>
            </section>
          }

          @if (v.diplomas.length) {
            <section class="flex flex-col gap-2 rounded-[20px] bg-surface p-5 shadow-card" aria-labelledby="sp-diplomas">
              <h2 id="sp-diplomas" class="font-display text-h2 font-bold">{{ 'showcase.sections.diplomas' | transloco }}</h2>
              <ul class="flex flex-col gap-3">
                @for (d of v.diplomas; track $index) {
                  <li class="flex items-start gap-3">
                    <app-icon name="graduation-cap" class="mt-0.5 text-ink-3" [size]="20" />
                    <div class="min-w-0 flex-1">
                      <p dir="auto" class="font-semibold">{{ d.title }}</p>
                      @if (d.institution || d.year) {
                        <p class="text-small text-ink-3"><span dir="auto">{{ d.institution }}</span>@if (d.institution && d.year) { · }@if (d.year) {<bdi dir="ltr">{{ d.year }}</bdi>}</p>
                      }
                    </div>
                  </li>
                }
              </ul>
            </section>
          }

          @if (v.experiences.length) {
            <section class="flex flex-col gap-2 rounded-[20px] bg-surface p-5 shadow-card" aria-labelledby="sp-experiences">
              <h2 id="sp-experiences" class="font-display text-h2 font-bold">{{ 'showcase.sections.experiences' | transloco }}</h2>
              <ol class="flex flex-col border-s-2 border-line ps-4">
                @for (e of v.experiences; track $index) {
                  <li class="relative pb-4 last:pb-0">
                    <span class="absolute -start-[23px] top-1.5 size-3 rounded-full bg-primary" aria-hidden="true"></span>
                    <p class="text-caption font-semibold text-ink-3">
                      <bdi dir="ltr">{{ e.startYear }}</bdi> –
                      @if (e.endYear) {
                        <bdi dir="ltr">{{ e.endYear }}</bdi>
                      } @else {
                        <span>{{ 'showcasePage.today' | transloco }}</span>
                      }
                    </p>
                    <p dir="auto" class="font-semibold">{{ e.role }}</p>
                    @if (e.organization) {
                      <p dir="auto" class="text-small text-ink-2">{{ e.organization }}</p>
                    }
                    @if (e.description) {
                      <p dir="auto" class="mt-1 whitespace-pre-line break-words text-small text-ink-2">{{ e.description }}</p>
                    }
                  </li>
                }
              </ol>
            </section>
          }
        </article>
      }
    } @else {
      <div class="mx-auto flex max-w-2xl flex-col gap-4" role="status" [attr.aria-label]="'app.loading' | transloco">
        <app-skeleton h="160" r="20" />
        <app-skeleton h="120" r="20" />
      </div>
    }
  `,
})
export class ShowcasePage {
  /** Paramètre de route (withComponentInputBinding). */
  readonly teacherId = input.required<string>();

  private readonly api = inject(ShowcaseApi);
  private readonly transloco = inject(TranslocoService);
  private readonly toasts = inject(ToastService);
  private readonly document = inject(DOCUMENT);

  protected readonly state = signal<State>(null);
  protected readonly photoBroken = signal(false);

  constructor() {
    toObservable(this.teacherId)
      .pipe(
        switchMap((id) => {
          this.state.set(null);
          this.photoBroken.set(false);
          return this.api.teacher(id).pipe(
            map((view): State => ({ view })),
            catchError((err) => of<State>({ error: errorCode(err) })),
          );
        }),
        takeUntilDestroyed(),
      )
      .subscribe((state) => this.state.set(state));
  }

  protected whatsappUrl(v: PublicShowcaseView): string | null {
    const n = v.contact.whatsapp;
    return n && TUNISIAN.test(n) ? `https://wa.me/${n.slice(1)}` : null;
  }

  protected phoneUrl(v: PublicShowcaseView): string | null {
    const n = v.contact.phone;
    return n && TUNISIAN.test(n) ? `tel:${n}` : null;
  }

  protected levelsText(levels: readonly string[]): string {
    return levels.map((l) => this.transloco.translate('levels.' + l)).join(', ');
  }

  protected modesText(modes: readonly string[]): string {
    return modes.map((m) => this.transloco.translate('showcase.mode.' + m)).join(', ');
  }

  /** Élève mineur : partage du lien de la vitrine (feuille de partage du système, sinon copie). */
  protected async share(v: PublicShowcaseView): Promise<void> {
    const nav = this.document.defaultView?.navigator;
    const url = this.document.location.href;
    if (nav?.share) {
      try {
        await nav.share({ title: v.displayName, url });
        return;
      } catch (e) {
        if ((e as DOMException)?.name === 'AbortError') return;
      }
    }
    try {
      await nav!.clipboard.writeText(url);
      this.toasts.success(this.transloco.translate('showcasePage.linkCopied'));
    } catch {
      this.toasts.error(this.transloco.translate('showcasePage.copyFailed'));
    }
  }
}
```

Relecture (Review Focus 1 et 5) : les boutons de contact n'existent que si `contact.visible` (valeur du serveur) ; `wa.me` et `tel:` seulement pour `+216` suivi de 8 chiffres (sinon aucun lien) ; WhatsApp en nouvel onglet avec `rel="noopener noreferrer"` ; présentation et descriptions en texte brut (`whitespace-pre-line`, interpolation) ; 404 → « Vitrine indisponible » avec retour à l'annuaire ; aperçu du prof : bandeau et retour vers l'éditeur.

- [ ] **Step 4: Routes, navigation, icônes**

```diff
--- a/src/app/app.routes.ts
+++ b/src/app/app.routes.ts
@@ -70,6 +70,17 @@
     ],
   },
   {
+    // annuaire des profs : tout compte connecté (parents, élèves, profs)
+    path: 'profs',
+    canActivate: [authGuard, onboardedGuard],
+    loadComponent: () => import('./features/showcase/directory.page').then((m) => m.DirectoryPage),
+  },
+  {
+    path: 'profs/:teacherId',
+    canActivate: [authGuard, onboardedGuard],
+    loadComponent: () => import('./features/showcase/showcase.page').then((m) => m.ShowcasePage),
+  },
+  {
     path: 'profile',
     canActivate: [authGuard, onboardedGuard],
     loadComponent: () => import('./features/profile/profile.page').then((m) => m.ProfilePage),
```

```diff
--- a/src/app/app.ts
+++ b/src/app/app.ts
@@ -38,6 +38,7 @@
   { roles: ['STUDENT'], path: '/student', label: 'nav.student', icon: 'backpack', exclude: ['/student/courses', '/courses'] },
   { roles: ['STUDENT'], path: '/student/courses', label: 'student.nav.courses', icon: 'notebook', also: ['/courses'] },
   { roles: ['TEACHER', 'STUDENT', 'PARENT'], path: '/agenda', label: 'live.nav.agenda', icon: 'calendar' },
+  { roles: ['PARENT', 'STUDENT'], path: '/profs', label: 'directory.nav', icon: 'search' },
   { roles: ['PLATFORM_ADMIN'], path: '/admin', label: 'nav.admin', icon: 'presentation' },
   { roles: null, path: '/profile', label: 'app.profile', icon: 'user' },
 ];
@@ -80,7 +81,7 @@
       !this.layout.desktop() &&
       this.auth.isAuthenticated() &&
       (this.layout.bottomNav() === 'student' || (this.session.roles().includes('STUDENT') &&
-          ['/profile', '/agenda', '/courses'].some((prefix) => this.layout.url().startsWith(prefix)))),
+          ['/profile', '/agenda', '/courses', '/profs'].some((prefix) => this.layout.url().startsWith(prefix)))),
   );
   readonly dark = computed(() => this.layout.adminArea());
   /** Libellé de langue cible (« العربية » en français, « Français » en arabe). */
```

```diff
--- a/src/app/shared/ui/icon.component.ts
+++ b/src/app/shared/ui/icon.component.ts
@@ -1,12 +1,12 @@
 import { ChangeDetectionStrategy, Component, computed, input } from '@angular/core';
 import {
   Archive, ArrowDown, ArrowLeft, ArrowRight, ArrowUp, Backpack, BadgeCheck, Bell, BellRing, CalendarCheck, CalendarX, ClipboardCheck, FileText, Headphones, MapPin,
-  MessageSquare, Mic, MicOff, Notebook, NotebookPen, Pencil, GripVertical, PhoneOff, ScreenShare, ScreenShareOff, SmilePlus, Upload, Video, VideoOff,
+  MessageSquare, Mic, MicOff, Notebook, NotebookPen, Pencil, GripVertical, Phone, PhoneOff, ScreenShare, ScreenShareOff, SmilePlus, Upload, Video, VideoOff,
   Wifi, WifiLow, Calendar, Check, ChevronDown, ChevronRight, CircleAlert, CircleCheck,
   Clock, ClockAlert, CloudOff, Copy, Download, Eye, EyeOff, Gauge, Gift, GraduationCap, Hand, House, IdCard, ImageDown, Info,
   KeyRound, Languages, Link, Link2Off, LoaderCircle, Lock, LockKeyhole, LogIn, LogOut, LucideAngularModule, LucideIconData,
-  MailOpen, Maximize2, MessageCircle, Minus, PartyPopper, Plus, Presentation, Printer, Receipt, RefreshCw, ScanLine, Search,
-  Send, Settings, ShieldAlert, ShieldCheck, Sparkles, Timer, Trash2, TriangleAlert, Unlink, User, UserCheck, UserMinus,
+  Mail, MailOpen, Maximize2, MessageCircle, Minus, PartyPopper, Plus, Presentation, Printer, Receipt, RefreshCw, ScanLine, Search,
+  Send, Settings, Share2, ShieldAlert, ShieldCheck, Sparkles, Timer, Trash2, TriangleAlert, Unlink, User, UserCheck, UserMinus,
   UserPlus, Users, WifiOff, X,
 } from 'lucide-angular';
 
@@ -26,7 +26,7 @@
   'trash-2': Trash2, 'scan-line': ScanLine,
   video: Video, 'video-off': VideoOff, mic: Mic, 'mic-off': MicOff, 'map-pin': MapPin, 'bell-ring': BellRing, wifi: Wifi,
   'wifi-low': WifiLow, 'screen-share': ScreenShare, 'screen-share-off': ScreenShareOff, 'smile-plus': SmilePlus,
-  'phone-off': PhoneOff, 'message-square': MessageSquare, notebook: Notebook, 'notebook-pen': NotebookPen,
+  phone: Phone, 'phone-off': PhoneOff, mail: Mail, 'share-2': Share2, 'message-square': MessageSquare, notebook: Notebook, 'notebook-pen': NotebookPen,
   headphones: Headphones, 'clipboard-check': ClipboardCheck, 'file-text': FileText, 'calendar-check': CalendarCheck,
   'calendar-x': CalendarX, upload: Upload, pencil: Pencil, 'grip-vertical': GripVertical, archive: Archive,
 } satisfies Record<string, LucideIconData>;
```

- [ ] **Step 5: Liens depuis « Mes groupes » (élève) et la fiche enfant (parent)**

```diff
--- a/src/app/features/student/my-groups.page.ts
+++ b/src/app/features/student/my-groups.page.ts
@@ -63,6 +63,11 @@
               <span class="absolute end-4 top-3 text-[56px] leading-none" aria-hidden="true">{{ style(m).emoji }}</span>
               <h3 class="pe-16 font-display text-[24px] font-bold">{{ m.group.name }}</h3>
               <p class="pe-16 text-kid-body">{{ m.group.teacherName }}</p>
+              @if (m.group.teacherShowcasePublished) {
+                <a class="self-start text-small font-bold underline underline-offset-4" [routerLink]="['/profs', m.group.teacherId]" data-testid="student-teacher-showcase">
+                  {{ 'student.seeShowcase' | transloco: { teacher: m.group.teacherName } }}
+                </a>
+              }
               <div class="flex flex-wrap items-center gap-2">
                 @if (m.group.scheduleText) {
                   <span class="inline-flex min-h-8 items-center rounded-full bg-white px-3 text-small font-semibold">{{ 'student.scheduleChip' | transloco: { schedule: m.group.scheduleText } }}</span>
@@ -87,6 +92,19 @@
           <span class="flex-1">
             <span class="block font-display text-[18px] font-bold">{{ 'student.parentCode' | transloco }}</span>
             <span class="block text-small text-ink-2">{{ 'student.parentCardKid' | transloco }}</span>
+          </span>
+          <app-icon name="chev" [size]="22" />
+        </a>
+
+        <a
+          routerLink="/profs"
+          data-testid="student-find-teacher"
+          class="flex min-h-16 items-center gap-3 rounded-3xl bg-white p-4 shadow-[0_4px_0_#E0CA90]"
+        >
+          <span class="text-[32px]" aria-hidden="true">🔎</span>
+          <span class="flex-1">
+            <span class="block font-display text-[18px] font-bold">{{ 'directory.nav' | transloco }}</span>
+            <span class="block text-small text-ink-2">{{ 'student.findTeacherText' | transloco }}</span>
           </span>
           <app-icon name="chev" [size]="22" />
         </a>
@@ -116,6 +134,11 @@
                 @if (m.status === 'PENDING') {
                   <app-badge class="mt-1 inline-block" tone="pending">{{ 'membership.PENDING' | transloco }}</app-badge>
                 }
+                @if (m.group.teacherShowcasePublished) {
+                  <a class="inline-flex min-h-11 items-center text-small font-semibold text-primary-strong underline underline-offset-4" [routerLink]="['/profs', m.group.teacherId]" data-testid="student-teacher-showcase">
+                    {{ 'student.seeShowcase' | transloco: { teacher: m.group.teacherName } }}
+                  </a>
+                }
               </div>
               <button type="button" appBtn variant="soft" size="sm" data-testid="student-leave" (click)="leave(m)">{{ 'student.leave' | transloco }}</button>
             </li>
@@ -153,6 +176,19 @@
           </span>
           <app-icon name="chev" [size]="20" />
         </a>
+
+        <a
+          routerLink="/profs"
+          data-testid="student-find-teacher"
+          class="flex min-h-16 items-center gap-3 rounded-[18px] bg-surface p-4 shadow-line"
+        >
+          <span class="flex size-11 shrink-0 items-center justify-center rounded-xl bg-primary-tint text-primary-strong"><app-icon name="search" [size]="22" /></span>
+          <span class="flex-1">
+            <span class="block font-semibold">{{ 'directory.nav' | transloco }}</span>
+            <span class="block text-small text-ink-3">{{ 'student.findTeacherText' | transloco }}</span>
+          </span>
+          <app-icon name="chev" [size]="20" />
+        </a>
       </section>
     }
   `,
```

```diff
--- a/src/app/features/parent/children.page.ts
+++ b/src/app/features/parent/children.page.ts
@@ -1,5 +1,6 @@
 import { DOCUMENT } from '@angular/common';
 import { ChangeDetectionStrategy, Component, computed, ElementRef, inject, signal, viewChild } from '@angular/core';
+import { RouterLink } from '@angular/router';
 import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
 import { finalize } from 'rxjs';
 import { errorCode } from '../../core/api/api-error';
@@ -33,7 +34,7 @@
   selector: 'app-children-page',
   imports: [
     ChildCoursesComponent, ChildCreateFormComponent, ChildLinkFormComponent, GettingStartedComponent,
-    TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, ConfettiComponent, CredentialsCardComponent,
+    RouterLink, TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, ConfettiComponent, CredentialsCardComponent,
     EmptyStateComponent, FocusOnInitDirective, IconComponent, PopDirective, SkeletonComponent, TopBarComponent,
   ],
   changeDetection: ChangeDetectionStrategy.OnPush,
@@ -150,6 +151,11 @@
                           <div class="min-w-0 flex-1">
                             <p dir="auto" class="truncate font-semibold">{{ m.group.name }}</p>
                             <p dir="auto" class="truncate text-small text-ink-3">{{ m.group.teacherName }}</p>
+                            @if (m.group.teacherShowcasePublished) {
+                              <a class="inline-flex min-h-11 items-center text-small font-semibold text-primary-strong underline underline-offset-4" [routerLink]="['/profs', m.group.teacherId]" data-testid="child-teacher-showcase">
+                                {{ 'parent.seeShowcase' | transloco: { teacher: m.group.teacherName } }}
+                              </a>
+                            }
                           </div>
                           <app-badge [tone]="badgeTone(m.status)">{{ (m.status === 'PENDING' ? 'parent.pendingTeacher' : 'membership.' + m.status) | transloco }}</app-badge>
                         </li>
```

- [ ] **Step 6: Textes FR et AR**

Outil de fusion (identique à la tâche 3 ; à recréer si le dossier temporaire a été vidé) :

```bash
cat > "${TMPDIR:-/tmp}/merge-i18n.mjs" <<'EOF'
// Fusion profonde de clés i18n dans public/i18n/<lang>.json, sans écraser une clé existante.
// Usage (depuis elearn-frontend) : node merge-i18n.mjs public/i18n/fr.json ajout-fr.json
import { readFileSync, writeFileSync } from 'node:fs';
const [target, addition] = process.argv.slice(2);
const base = JSON.parse(readFileSync(target, 'utf8'));
const extra = JSON.parse(readFileSync(addition, 'utf8'));
function merge(into, from, path) {
  for (const [key, value] of Object.entries(from)) {
    const where = path ? `${path}.${key}` : key;
    if (value && typeof value === 'object') {
      if (into[key] !== undefined && (typeof into[key] !== 'object' || into[key] === null)) throw new Error(`conflit : ${where}`);
      into[key] ??= {};
      merge(into[key], value, where);
    } else {
      if (into[key] !== undefined) throw new Error(`clé déjà présente : ${where}`);
      into[key] = value;
    }
  }
}
merge(base, extra, '');
writeFileSync(target, JSON.stringify(base, null, 2) + '\n');
console.log(`${target} : clés ajoutées depuis ${addition}`);
EOF
```

Créer `"${TMPDIR:-/tmp}/i18n-t6-fr.json"` :

```json
{
  "directory": {
    "nav": "Trouver un prof",
    "title": "Trouver un prof",
    "intro": "Cherchez par matière, niveau ou ville, puis consultez la vitrine du prof.",
    "introStudent": "Cherche par matière, niveau ou ville, puis consulte la vitrine du prof.",
    "q": "Recherche (nom, titre, matière)",
    "subject": "Matière",
    "level": "Niveau",
    "anyLevel": "Tous les niveaux",
    "city": "Ville",
    "more": "Voir plus",
    "emptyTitle": "Aucun prof trouvé",
    "emptyText": "Essayez une autre matière ou une autre ville, ou retirez un filtre.",
    "emptyTextStudent": "Essaie une autre matière ou une autre ville, ou retire un filtre.",
    "shown_one": "{{count}} prof affiché",
    "shown_other": "{{count}} profs affichés"
  },
  "showcasePage": {
    "backToDirectory": "Tous les profs",
    "backToEditor": "Retour à ma vitrine",
    "previewPublished": "Aperçu : voici votre vitrine telle que la voit un parent.",
    "previewDraft": "Aperçu d’un brouillon : personne d’autre ne voit cette page tant qu’elle n’est pas publiée.",
    "modes": "Modalités :",
    "whatsapp": "Écrire sur WhatsApp",
    "call": "Appeler",
    "email": "Envoyer un e-mail",
    "noContact": "Ce prof n’affiche pas de coordonnées pour le moment.",
    "askParent": "Demande à ton parent de contacter ce prof.",
    "share": "Partager le lien avec mon parent",
    "linkCopied": "Lien copié : envoie-le à ton parent.",
    "copyFailed": "Impossible de copier le lien.",
    "today": "aujourd’hui",
    "notFound": "Vitrine indisponible",
    "notFoundText": "Cette vitrine n’existe pas ou n’est plus publiée.",
    "loadError": "Impossible de charger la vitrine."
  },
  "student": {
    "seeShowcase": "Voir la vitrine de {{teacher}}",
    "findTeacherText": "Découvre les profs et leurs vitrines."
  },
  "parent": {
    "seeShowcase": "Voir la vitrine de {{teacher}}"
  }
}
```

Créer `"${TMPDIR:-/tmp}/i18n-t6-ar.json"` (pluriels arabes `_one`, `_two`, `_few`, `_many`, `_other`, comme les clés existantes) :

```json
{
  "directory": {
    "nav": "إيجاد أستاذ",
    "title": "إيجاد أستاذ",
    "intro": "ابحثوا حسب المادّة أو المستوى أو المدينة، ثمّ اطّلعوا على واجهة الأستاذ.",
    "introStudent": "ابحث حسب المادّة أو المستوى أو المدينة، ثمّ اطّلع على واجهة الأستاذ.",
    "q": "بحث (الاسم، العنوان، المادّة)",
    "subject": "المادّة",
    "level": "المستوى",
    "anyLevel": "كلّ المستويات",
    "city": "المدينة",
    "more": "عرض المزيد",
    "emptyTitle": "لم يُعثر على أيّ أستاذ",
    "emptyText": "جرّبوا مادّة أو مدينة أخرى، أو احذفوا أحد المرشّحات.",
    "emptyTextStudent": "جرّب مادّة أو مدينة أخرى، أو احذف أحد المرشّحات.",
    "shown_one": "أستاذ واحد معروض",
    "shown_two": "أستاذان معروضان",
    "shown_few": "{{count}} أساتذة معروضين",
    "shown_many": "{{count}} أستاذًا معروضًا",
    "shown_other": "{{count}} أستاذ معروض"
  },
  "showcasePage": {
    "backToDirectory": "كلّ الأساتذة",
    "backToEditor": "العودة إلى واجهتي",
    "previewPublished": "معاينة: هذه واجهتكم كما يراها وليّ الأمر.",
    "previewDraft": "معاينة مسودّة: لا يرى أحد غيركم هذه الصفحة قبل نشرها.",
    "modes": "طرق التدريس:",
    "whatsapp": "مراسلة عبر واتساب",
    "call": "اتّصال",
    "email": "إرسال بريد إلكتروني",
    "noContact": "لا يعرض هذا الأستاذ معطيات تواصل حاليًا.",
    "askParent": "اطلب من وليّ أمرك التواصل مع هذا الأستاذ.",
    "share": "مشاركة الرابط مع وليّ أمري",
    "linkCopied": "تمّ نسخ الرابط: أرسله إلى وليّ أمرك.",
    "copyFailed": "تعذّر نسخ الرابط.",
    "today": "اليوم",
    "notFound": "الواجهة غير متاحة",
    "notFoundText": "هذه الواجهة غير موجودة أو لم تعد منشورة.",
    "loadError": "تعذّر تحميل الواجهة."
  },
  "student": {
    "seeShowcase": "الاطّلاع على واجهة {{teacher}}",
    "findTeacherText": "اكتشف الأساتذة وواجهاتهم."
  },
  "parent": {
    "seeShowcase": "الاطّلاع على واجهة {{teacher}}"
  }
}
```

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/fr.json "${TMPDIR:-/tmp}/i18n-t6-fr.json"
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/ar.json "${TMPDIR:-/tmp}/i18n-t6-ar.json"
```

- [ ] **Step 7: Build et contrôles**

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
grep -l "app-directory-page\|app-showcase-page" dist/*/browser/main-*.js                     # vide (chunks paresseux)
grep -rn "innerHTML\|bypassSecurityTrust" src/app/features/showcase src/app/features/student  # vide
grep -n "wa.me\|tel:\|mailto:" src/app/features/showcase/showcase.page.ts                     # 3 lignes : whatsappUrl, phoneUrl, lien mailto
```

Expected : build réussi, `Initial total` **571,14 kB** (≤ 575 kB, budget 600 kB).

- [ ] **Step 8: Parcours manuel (backend des tâches 1 à 4 lancé) — spec §7.5, §7.6 et §7.8**

1. Parent : « Trouver un prof » (barre latérale ou menu du profil) → cartes ; filtres matière (suggestions des puces), niveau, ville, recherche libre ; état vide « Aucun prof trouvé » ; « Voir plus » s'il y a plus de 20 vitrines.
2. Carte → page vitrine : en-tête, À propos (retours à la ligne conservés), diplômes, parcours (« 2012 – aujourd'hui ») ; « Écrire sur WhatsApp » ouvre `https://wa.me/216XXXXXXXX` dans un nouvel onglet ; « Appeler » propose `tel:+216…` ; « Envoyer un e-mail » ouvre la messagerie. Deux clics depuis la carte (§8).
3. Élève majeur (19 ans) : mêmes contacts. Compte enfant (9 ans) et élève de 16 ans : encart « Demande à ton parent de contacter ce prof » ; « Partager le lien avec mon parent » ouvre la feuille de partage du téléphone, sinon copie (« Lien copié »). Dans l'onglet Réseau, la réponse de `/api/teachers/<id>` ne contient ni numéro ni e-mail.
4. Élève : carte de groupe « Voir la vitrine de {prof} » (seulement si publiée) ; carte « Trouver un prof » sous « Mes groupes » ; sur mobile, la barre du bas reste visible sur `/profs`.
5. Parent : sur la fiche de l'enfant, sous chaque groupe, « Voir la vitrine de {prof} ».
6. Vitrine masquée par l'admin ou retirée : lien direct → « Vitrine indisponible » ; disparue de l'annuaire et des liens de groupes.
7. FR/AR (tutoiement élève, vouvoiement parent), clavier seul (filtres, cartes, boutons de contact), lecteur d'écran (titres, annonce du nombre de résultats), mobile 360 px sans défilement horizontal.

- [ ] **Point de contrôle**

Aucune écriture git. Fichiers de la tâche :
- `elearn-frontend` — créés : `src/app/features/showcase/directory.page.ts`, `src/app/features/showcase/showcase.page.ts` ; modifiés : `src/app/app.routes.ts`, `src/app/app.ts`, `src/app/shared/ui/icon.component.ts`, `src/app/features/student/my-groups.page.ts`, `src/app/features/parent/children.page.ts`, `public/i18n/fr.json`, `public/i18n/ar.json`.
- `elearn-backend`, `elearn-infra` : aucun.

# Livraison 3 : vérification

## Task 7: Vérification finale (compilation, build, budget, sécurité, i18n) et parcours manuels §7

**Files:** aucun (vérification seulement).

**Interfaces:** Consumes : tout le livrable des tâches 1 à 6.

- [ ] **Step 1: Compilation et build**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
```

Attendu :
- backend et `test-compile` sans erreur ;
- `ng build` réussi, sans avertissement `exceeded maximum budget` ;
- `Initial total` ≤ **575 kB** (attendu 571,14 kB ; départ 568,54 kB ; budget 600 kB) ;
- éditeur, annuaire et page vitrine restent paresseux : `grep -l "app-showcase-editor-page\|app-directory-page\|app-showcase-page" dist/*/browser/main-*.js` → vide.

- [ ] **Step 2: Greps de sécurité et de cohérence**

Depuis `elearn-backend` :

```bash
grep -rn "tn.elearn.groups\|tn.elearn.live\|tn.elearn.courses\|tn.elearn.notifications\|tn.elearn.admin\|tn.elearn.files" src/main/java/tn/elearn/identity   # vide
grep -rln "void on(ChildAccountDeleted" src/main/java | wc -l                                  # 5
grep -n "hiddenForMinor\|mayContact(reader)" src/main/java/tn/elearn/identity/internal/ShowcaseService.java   # la seule branche qui renvoie des contacts
grep -n "completion-mode" src/main/resources/application.yml                                  # completion-mode: delete
ls src/main/resources/db/migration | grep -E '^V(18|19|20)__'                               # V18__identity_avatar.sql, V19__identity_deleted_account.sql, V20__identity_teacher_showcase.sql
```

Depuis `elearn-frontend` :

```bash
grep -rn "innerHTML\|bypassSecurityTrust" src/app/features/showcase src/app/features/parent src/app/features/onboarding src/app/features/student   # vide
grep -rn "removeChild(" src/app --include='*.ts' | grep -v spec                               # parent.api.ts, child-remove-sheet.component.ts
grep -rln "'/profs'" src/app --include='*.ts' | grep -v spec                                   # app.ts, my-groups.page.ts, children.page.ts, showcase-editor.page.ts, directory.page.ts, showcase.page.ts
```

Depuis `elearn-infra` (rien ne doit avoir changé hors du plan) :

```bash
git -C /Users/amine/Desktop/elearn/elearn-infra status --short     # ce plan, la spec, et les éventuels fichiers non commités de l'utilisateur (prod/make-realm.py, prod/.env.example, prod/docker-compose.mailpit.yml, .idea/), non modifiés
```

Relecture des dépendances Modulith (pas de `ModularityTests`, consigne) : `identity` → `shared` ; `groups`, `live`, `courses`, `notifications`, `admin` → `identity` ; `notifications` → `groups` ; aucun cycle.

- [ ] **Step 3: Clés i18n identiques FR / AR**

Depuis `elearn-frontend` :

```bash
node -e "
const fr=require('./public/i18n/fr.json'), ar=require('./public/i18n/ar.json');
const keys=(o,p='')=>Object.entries(o).flatMap(([k,v])=>v&&typeof v==='object'?keys(v,p+k+'.'):[p+k]);
const base=k=>k.replace(/_(one|two|few|many|other)\$/,'');
const f=new Set(keys(fr).map(base)), a=new Set(keys(ar).map(base));
console.log('fr seulement', [...f].filter(k=>!a.has(k)));
console.log('ar seulement', [...a].filter(k=>!f.has(k)));
"
```

Attendu : deux listes vides.

- [ ] **Step 4: Parcours manuels de la spec §7**

Backend relancé (V19 et V20 appliquées), frontend `npx ng serve`. Navigateurs : A (ordinateur, Chrome), B (téléphone ou fenêtre ≤ 400 px), une fenêtre privée par compte. Aucun conteneur existant n'est arrêté ni redémarré.

| § | Action | Résultat attendu | Tâche de référence |
|---|---|---|---|
| 7.1 | Parent : supprimer un enfant créé par lui (membre d'un groupe, avec progression et présences) | Feuille avec saisie du prénom ; enfant retiré de la liste, toast ; connexion de l'enfant refusée ; jeton encore ouvert → 401 ; requête SQL de comptage : 0 partout sauf `deleted_account` ; le prof reçoit « Le parent de {prénom} a supprimé son compte… » | 1 (étape 10), 2 (étape 9), 3 (étape 9) |
| 7.2 | Parent : retirer un enfant inscrit seul et lié par code | « Retirer de mon espace » ; l'enfant disparaît de l'espace parent ; son compte, ses groupes et son autre parent sont intacts ; nouvelle liaison par un nouveau code possible | 1 (étape 10), 3 (étape 9) |
| 7.3 | Multi-rôle : un prof qui est aussi parent | Navigation avec « Mes groupes », « Ma vitrine » et « Mes enfants » ; suppression de son enfant possible ; contacts des vitrines visibles | 1, 3, 5 |
| 7.4 | Prof : remplir la vitrine (diplômes, parcours réordonnés au clavier, contacts), publier ; essayer de publier incomplète | Bandeau Brouillon → Publiée ; refus `SHOWCASE_INCOMPLETE` avec la liste des éléments manquants | 4 (étape 13), 5 (étape 10) |
| 7.5 | Parent : annuaire → filtres → vitrine → WhatsApp, téléphone, e-mail | Bonne conversation `wa.me/216…`, `tel:` et `mailto:` corrects ; deux clics depuis la carte | 6 (étape 8) |
| 7.6 | Élève majeur ; élève mineur (compte enfant) — vérifier aussi la réponse API (onglet Réseau) | Majeur : contacts ; mineur : encart « Demande à ton parent… », partage du lien, aucun numéro ni e-mail dans la réponse | 4 (étape 13), 6 (étape 8) |
| 7.7 | Admin : masquer une vitrine, puis la réafficher | Disparaît de l'annuaire et des liens de groupes, lien direct → « Vitrine indisponible » (404) ; réapparaît après « Réafficher » | 4 (étape 13), 5 (étape 10), 6 (étape 8) |
| 7.8 | FR/AR, mobile, clavier sur tous les écrans du chantier | `dir="rtl"`, miroir logique, tutoiement élève / vouvoiement parent et prof dans les deux langues, cibles ≥ 44 px, focus visible, aucun défilement horizontal à 360 px | 3, 5, 6 |

Critères de réussite (spec §8) à noter dans le compte rendu :
- aucune coordonnée de prof dans une réponse destinée à un élève mineur (7.6, `grep -c` de la tâche 4 → 0) ;
- un parent trouve un prof par matière et ville et le contacte en deux clics (7.5) ;
- supprimer un compte enfant ne laisse aucune donnée personnelle dans l'application (7.1, requête de la tâche 2) ;
- `Initial total` mesuré ≤ 600 kB ; compilation et build verts.

- [ ] **Point de contrôle**

Aucun fichier modifié, aucune écriture git. Consigner dans le compte rendu de livraison : résultats des parcours 7.1 à 7.8, taille initiale mesurée, éventuelles publications d'événements incomplètes restantes (doivent être 0), et la liste complète des fichiers des points de contrôle 1 à 6 pour le commit de l'utilisateur.

---

## Couverture de la spec (auto-revue)

| Spec | Tâche |
|---|---|
| §1 Multi-rôle (cumul sans règle d'exclusion) | rien à bloquer ; navigation par rôles (`app.ts`, tâches 5 et 6) ; parcours 7.3 |
| §1 Supprimer / délier, vitrine non publiée par défaut, annuaire réservé aux connectés, contacts par canal, modération admin, hors périmètre | 1, 4, 5, 6 ; rien d'autre n'est ajouté (ni avis, ni messagerie, ni page publique) |
| §2.1 Endpoint, règle de suppression, événement dans la transaction, suppressions identity, Keycloak après commit avec nouvel essai, effacement par module, `MemberRemoved` → notification du prof, déliaison `REVOKED`, réponse `outcome` | 1, 2 ; écarts 1, 3, 4, 5, 6 |
| §2.2 Boutons « Supprimer le compte » / « Retirer de mon espace » sur `/parent` et dans l'assistant, feuille avec saisie du prénom (casse et espaces ignorés), toast et focus | 3 |
| §2.3 Parent lié `ACTIVE`, suppression réservée au créateur, `deleted_account` → 401, purge 30 jours, journal sans nom | 1 ; écarts 1, 6 |
| §3.1 Tables et bornes (20/20, années 1950–année courante, fin ≥ début) | 4 (V20, `ShowcaseService.update`), 5 (`showcase-form.ts`) ; écart 2 |
| §3.2 GET (création à la 1ʳᵉ lecture), PUT (remplacement, téléphones normalisés, e-mail, canal affiché ⇒ valeur), publish / unpublish, `SHOWCASE_INCOMPLETE` | 4 ; écart 10 |
| §3.3 Annuaire (filtres, tri, 20 par page, cartes), lecture avec bloc `contact` selon le lecteur, aperçu du prof, 404, photo (règle existante), hide / unhide | 4 ; écarts 11 à 15 |
| §3.4 « Ma vitrine » : navigation, sections, photo réutilisée, compteur, listes réordonnables, « en cours », contacts avec rappel, enregistrement explicite, garde, bandeau d'état, erreurs, aperçu, carte « Pour bien démarrer » | 5 ; écart 16 |
| §3.5 Annuaire `/profs` (navigation, barre du bas élève), page vitrine (contacts, encart mineur, partage), liens depuis les groupes et la fiche enfant, action admin | 6, 5 (admin) ; écarts 17, 18 |
| §4 Sécurité et vie privée (filtrage serveur, texte brut, liens normalisés, pagination bornée, limite de débit, suppression tracée) | 4, 6 ; Review Focus 1, 3, 4, 5 ; écarts 7, 13, 14 |
| §5 i18n FR/AR mêmes clés, pluriels, accessibilité, RTL | 3, 5, 6 ; tâche 7, étape 3 |
| §6 Erreurs `NOT_FOUND`, `SHOWCASE_INCOMPLETE`, `VALIDATION_FAILED`, `RATE_LIMITED` | 1, 4 ; affichage 3, 5, 6 |
| §7 Vérification manuelle | 7 (étape 4) et vérifications de chaque tâche |
| §8 Critères de réussite | 7 (étapes 1 et 4) |
| §9 Découpage | 1 → tâches 1 et 2 (identity séparé des autres modules, trop gros pour une tâche) ; 2 → 3 ; 3 → 4 ; 4 → 5 ; 5 → 6 ; 6 → 7 |

## Auto-relecture

- **Placeholders :** aucun « TBD », « à compléter » ni renvoi « similaire à la tâche N » ; chaque fichier créé est donné en entier, chaque fichier modifié par un diff unifié produit depuis la copie rejouée tâche par tâche ; l'outil de fusion i18n est répété dans les tâches 3, 5 et 6.
- **Cohérence des noms entre tâches :**
  - `ChildAccountDeleted(studentId, parentId, displayName)` (tâche 1) = paramètre des cinq écouteurs (tâches 1 et 2) ;
  - `RemoveChildResult.outcome` `DELETED` | `UNLINKED` (tâche 1) = `result.outcome === 'DELETED'` (tâche 3) ; `ChildSummary.canDeleteAccount` (tâche 1) = libellés et feuille (tâche 3) et `child-create-form` (tâche 1) ;
  - `MemberAccountDeleted(groupId, groupName, teacherId, studentDisplayName)` (tâche 2) = `GroupNotificationListener.on` ; type `MEMBER_ACCOUNT_DELETED` (tâche 2) = `notification-text.ts`, `notification-prefs.component.ts`, clés `notifications.type/pref.MEMBER_ACCOUNT_DELETED` (tâche 3) ;
  - `missing` : `photoOrHeadline`, `subjects`, `about` (tâche 4, `ShowcaseService.missing`) = clés `showcase.missing.*` (tâche 5) ;
  - `ShowcaseStatus` `NONE|DRAFT|PUBLISHED|HIDDEN` (tâche 4) = `showcase.status.*`, `admin.showcase.status.*`, `statusTone` et `toggleShowcase` (tâche 5) ;
  - `ShowcaseApi.directory` / `teacher` (créés tâche 5) = `DirectoryPage` / `ShowcasePage` (tâche 6) ; `DirectoryFilters.level: SchoolLevel | ''` = filtre `level` du formulaire ;
  - `GroupView.teacherShowcasePublished` + `teacherId` (tâche 4) = liens `student-teacher-showcase` et `child-teacher-showcase` (tâche 6) ;
  - `ShowcaseContact.visible / reason / whatsapp / phone / email` (tâche 4) = `whatsappUrl`, `phoneUrl`, `mailto:` et encart mineur (tâche 6).
- **Hypothèses vérifiées dans la copie :** démarrage du contexte Spring avec V19 et V20 (validation Hibernate de `varchar(40)[]` et des `@OneToMany` unidirectionnels), bean `IncompleteEventPublications` injecté, `completion-mode: delete` (aucune publication restante après la suppression), comportement des écouteurs, filtrage des contacts, 404, 429, déliaison puis nouvelle liaison, tailles des builds tâche par tâche.
