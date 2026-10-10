# Arrivée d'un nouvel utilisateur : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remplacer les pages Keycloak par défaut par un thème « elearn » (connexion, inscription avec choix du rôle, mot de passe oublié, vérification d'e-mail, OTP, erreurs) en FR/AR, et transformer `/onboarding` en assistant d'arrivée par rôle (prof 3 étapes, parent 2, élève 2) qui crée le compte applicatif dès la 1ʳᵉ étape, enregistre la suite au fil de l'eau et se termine par une carte « Pour bien démarrer » sur l'espace du rôle.

**Architecture:**
- **Infra :** thème FreeMarker `elearn-infra/keycloak/themes/elearn/login/` dérivé de `base` (gabarits redéfinis, CSS maison reprenant les jetons de l'application, deux modules JS locaux, messages FR/AR), monté en lecture seule dans le conteneur Keycloak (dev et prod). Le realm de dev déclare `loginTheme`, le profil utilisateur déclaratif (attribut `role`), le mapper `oidc-usermodel-attribute-mapper` `role` → claim `desired_role` et la *Home URL* du client ; `prod/make-realm.py` les reprend et les contrôle.
- **Backend (module `identity`) :** migration V18 (`app_user.avatar_file_id`), `OnboardingRequest` validé (niveaux `SchoolLevel`, téléphone tunisien normalisé), `PUT /api/me/teacher-profile`, `PUT /api/me/parent-profile`, `GET /api/me` enrichi (`avatarUrl`, `profileCompletion`). Deux ports d'identity pour éviter les cycles Modulith : `AvatarFiles` (implémenté par `files`) et `GroupFacts` (implémenté par `groups`) ; la règle de lecture des photos `AvatarFileAccess` vit dans `files`.
- **Frontend :** inscription par l'URL `…/protocol/openid-connect/registrations` avec `role` (Keycloak 26.0 ignore `prompt=create`), lecture du claim `desired_role`, assistant découpé en composants d'étape (`features/onboarding/*-step.component.ts`) orchestrés par `OnboardingPage` (route `/onboarding` et route de reprise `/welcome`), formulaires enfant extraits de « Mes enfants » pour être réutilisés, carte `app-getting-started` sur les trois espaces.

**Tech Stack:** Keycloak 26.0 (image `quay.io/keycloak/keycloak:26.0`, version 26.0.8 : thèmes FreeMarker, profil utilisateur déclaratif, `oidc-usermodel-attribute-mapper`) ; Java 21, Spring Boot 3.5.6, Spring Modulith 1.4.3, Flyway (V18), springdoc 2.8.13 ; Angular 21 zoneless + signals, `angular-auth-oidc-client` 22.0.1 (`AuthOptions.urlHandler`, `getPayloadFromIdToken`), Transloco FR/AR, Tailwind 4.

**Spec:** `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-10-arrivee-utilisateur-design.md` (autorité). Règles frontend : §0 de `/Users/amine/Desktop/elearn/elearn-infra/docs/superpowers/specs/2026-10-06-refonte-ux-design.md`.

**Vérifications déjà faites pendant la rédaction** (copies jetables dans un dossier temporaire, aucun fichier des dépôts modifié) :
- le thème complet a été rendu dans un Keycloak 26.0.8 jetable (port 18180) : connexion et inscription FR/AR, erreurs de champ, e-mail déjà utilisé, mot de passe oublié, nouveau mot de passe, vérification d'e-mail, configuration et saisie OTP, page d'erreur ;
- le realm modifié a été importé : attribut `role` rendu en cartes, claim `desired_role` présent dans l'ID token et le jeton d'accès, compte enfant créé par l'API admin sans `role` (201) puis connexion sans écran supplémentaire, injection `"><script>` échappée ;
- le code backend de la tâche 3 compile (`compile` et `test-compile`), le contexte Spring démarre (export OpenAPI) ;
- le code frontend des tâches 3 à 5 passe `npx ng build` : **567,15 kB → 568,20 kB (tâche 4) → 568,53 kB (tâche 5)**.

## Écarts à la spec et décisions

Constatés en lisant le code réel ou en testant Keycloak 26.0.8 ; chaque point retient la solution la plus simple compatible avec l'existant.

1. **Permissions de l'attribut `role` : `edit = ["admin", "user"]`** au lieu de `["admin"]`. Vérifié dans le Keycloak jetable : avec `edit = ["admin"]`, l'attribut n'est **pas rendu** sur la page d'inscription (le contexte d'inscription n'accorde que les droits `user`). Keycloak 26 n'a pas de réglage « modifiable seulement à l'inscription » sans extension Java. Conséquence acceptée : l'utilisateur peut changer `role` dans la console de compte Keycloak, sans effet (le claim n'accorde aucun droit, le rôle réel est attribué une seule fois par le backend).
2. **Forme exacte du profil utilisateur dans l'export 26.0 :** `components."org.keycloak.userprofile.UserProfileProvider"[0]` avec `providerId: "declarative-user-profile"` et `config."kc.user.profile.config"[0]` = la configuration JSON **sérialisée en chaîne** (import vérifié). Les quatre attributs par défaut (`username`, `email`, `firstName`, `lastName`) sont recopiés à l'identique ; `role` : `required.roles = ["user"]` (jamais pour l'API admin : comptes enfants, import), validateur `options`, annotations `inputType = select-radiobuttons` et `inputOptionLabelsI18nPrefix = elearnRole`. Pas d'`unmanagedAttributePolicy` (comportement actuel : aucun attribut non déclaré).
3. **Rendu en cartes :** les annotations servent aux gabarits de `base` non redéfinis (console de compte, mise à jour du profil). `register.ftl` rend des cartes pour l'attribut nommé `role`, options lues dans son validateur `options`, coche reprise de `attribute.values` (valeur soumise ré-affichée après erreur).
4. **`prompt=create` est ignoré par Keycloak 26.0.8** (absent d'`AuthorizationEndpoint` ; la requête actuelle de l'application affiche la page de connexion). L'application ouvre donc `…/protocol/openid-connect/registrations` avec la même requête OIDC (PKCE, `state`) grâce à `AuthOptions.urlHandler`, et ajoute `role=TEACHER|STUDENT|PARENT`. Vérifié : la page d'inscription est servie directement à cette URL (aucune redirection), `role-preselect.js` peut lire `location.search`.
5. **Champ « Nom d'utilisateur » gardé à l'inscription** (non listé par la spec) : `registrationEmailAsUsername` reste `false`, car les comptes enfants n'ont pas d'e-mail et la connexion accepte e-mail ou nom d'utilisateur.
6. **`role-preselect.js` garde la valeur dans `sessionStorage`** (onglet courant, repli silencieux) : changer de langue avant de choisir ne perd pas la pré-sélection.
7. **Textes du thème :** messages Keycloak déjà traduits en fr/ar par `base` ; seuls les messages utiles sont reformulés (vouvoiement en FR, la page servant aux profs et aux parents ; la note élève reprend le texte de la spec). Libellés de langue « Français » / « العربية » (`locale_fr`, `locale_ar`). Apostrophe typographique `’` partout (une apostrophe droite devrait être doublée pour `MessageFormat`).
8. **Gabarits redéfinis :** ceux de la spec plus `template.ftl` ; les autres gabarits de `base` s'affichent dans notre mise en page avec les classes `kc*` de `theme.properties`. **Aucun script en ligne** : la surveillance de session du thème de base (`authChecker.js`) est lancée par notre module `js/elearn.js` à partir de `data-sso-polling`. Bouton « Afficher / Masquer » en texte (pas de police d'icônes).
9. **Logo en HTML** (point corail + « eLearn », comme `app-logo`) et `resources/img/favicon.svg` ; police : pile système (les polices de l'application viennent de Google Fonts, donc d'un CDN).
10. **`baseUrl` du client `elearn-frontend`** (`http://localhost:4200/`, `https://app.<DOMAIN>/` en prod) : sans elle, `info.ftl` et `error.ftl` n'ont pas de bouton « Retour à l'application » (`client.baseUrl` vide).
11. **Ports au lieu de dépendances directes :** `files` dépend déjà d'`identity` (`FileAccessRule` reçoit un `CurrentUser`) ; une règle d'accès dans `identity` créerait un cycle. D'où le port `identity.AvatarFiles` (contrôle de la photo, URL de lecture) implémenté par `files.internal.FilesAvatarFiles`, et la règle `files.internal.AvatarFileAccess` (lisible par tout utilisateur connecté si `UserDirectory.isAvatarFile`). De même, `profileCompletion` lit les groupes par le port `identity.GroupFacts` implémenté par `groups.internal.GroupsGroupFacts`.
12. **`OnboardingRequest.levels` et `phone` existaient déjà.** `levels` devient `List<SchoolLevel>` (valeur inconnue → 400 `VALIDATION_FAILED` à la désérialisation), stockés sans doublon dans l'ordre de l'énumération ; `bio` ≤ 500. Téléphone : espaces, points, tirets ignorés, `+216`/`00216` facultatif, 8 chiffres commençant par 2 à 9, stocké `+216XXXXXXXX` ; sinon 400 `VALIDATION_FAILED` avec la propriété `field = phone`.
13. **`PUT /api/me/teacher-profile` : champ `null` (ou présentation blanche) = inchangé.** Ni suppression de photo ni effacement de la présentation dans ce chantier (vitrine, chantier 3). `PUT /api/me/parent-profile` : `phone` null ou vide efface le numéro. Les deux renvoient `MeResponse` (le frontend met la session à jour sans second appel).
14. **`avatarUrl`** = URL présignée « inline » valable 2 h, calculée à chaque `GET /api/me` ; si elle expire pendant une longue session, l'aperçu retombe sur l'avatar à initiales.
15. **Photo :** messages dédiés `onboarding.photo.*` (les messages existants `errors.FILE_TOO_LARGE` / `FILE_TYPE_NOT_ALLOWED` parlent de PDF de 20 Mo) ; quota de l'offre : message existant `errors.PLAN_LIMIT_REACHED`. L'envoi reste réservé aux profs (`FilesController` exige `TEACHER`) : aucune étape parent ne demande de photo.
16. **Une seule carte pour §3.1 et §3.5 :** `app-getting-started` a pour titre « Termine ton profil » tant que `profileCompletion.complete` est faux, « Pour bien démarrer » ensuite. L'action « profil » ouvre la route **`/welcome`** (`authGuard`, `onboardedGuard`, `data.resume`) qui rouvre l'assistant à la première étape facultative encore utile.
17. **Bouton « Retour »** seulement vers une étape encore modifiable : écran de choix du rôle avant la création du compte, étape 2 depuis l'étape 3 du prof, étape 1 depuis l'écran d'arrêt « moins de 15 ans ». Chaque 1ʳᵉ étape a le lien « Ce n'est pas mon profil : changer » (le rôle pré-sélectionné reste modifiable).
18. **Destination après la 1ʳᵉ étape :** une invitation (`/join/…`) ou un consentement (`/consent/…`) mémorisé par `PendingNavigation` est ouvert tout de suite ; toute autre adresse mémorisée est ouverte à la fin de l'assistant.
19. **`ALREADY_ONBOARDED` à la 1ʳᵉ étape = succès** (réponse perdue puis nouvel essai, double envoi) : la session est rechargée et l'assistant continue.
20. **Fin :** écran « C'est prêt ! » (confettis du composant existant, coupés par `prefers-reduced-motion`), redirection automatique après 2,5 s et bouton « Aller à mon espace ».
21. **Lien envoyé par l'élève de moins de 15 ans :** `https://<app>/?role=PARENT` ; l'accueil met la carte Parent en avant (anneau et badge « Conseillé »), sans lancer l'inscription tout seul.
22. **Formulaires enfant extraits** de `children.page.ts` en `ChildCreateFormComponent` et `ChildLinkFormComponent` (mêmes `data-testid`, mêmes clés i18n), réutilisés par l'étape « Mes enfants ».
23. **Tests existants :** ni lancés ni modifiés (consigne). Deviennent obsolètes : `onboarding.page.spec.ts`, `children.page.spec.ts` (formulaires déplacés), `home.page.spec.ts` (appel `register(role)`), l'e2e `e2e/helpers.ts` (inscription : carte de rôle obligatoire, URL `/registrations`). À reprendre quand les tests reviendront.
24. **§0.7 de la refonte UX (« Pas de git »)** est remplacé par la consigne actuelle : un commit par tâche sur `feature/espaces-utilisateurs`.
25. **Instance de dev déjà lancée :** aucune tâche ne recrée ni ne redémarre le conteneur Keycloak ; la tâche 2 documente la procédure, la tâche 6 demande l'accord de l'utilisateur avant `docker compose up -d keycloak` (ou `down -v`).

## Global Constraints

- **Git :**
  - travail sur la branche existante `feature/espaces-utilisateurs`, déjà sélectionnée dans les trois dépôts (`git -C <dépôt> branch --show-current` doit l'afficher avant chaque commit) ;
  - chaque tâche se termine par un commit dans le ou les dépôts touchés : `git -C <dépôt> add <fichiers listés>` puis `git -C <dépôt> commit -m "<type>(<portée>): <résumé en français>"` avec la ligne de fin `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` ;
  - jamais de commit sur `main`, jamais de push, jamais `git add -A` ni `git add .` ;
  - un fichier listé qui contient déjà des modifications non commitées d'une autre personne : **ne pas le commiter**, s'arrêter et le signaler (cas connu : `elearn-infra/prod/make-realm.py`, voir tâche 2, étape 1).
- **Tests : AUCUN test automatique (consigne utilisateur).** On n'écrit aucun test, on n'en lance aucun (ni unitaire, ni intégration, ni e2e, ni `ModularityTests`), aucune étape TDD. Les tests existants ne sont ni modifiés ni supprimés. `./mvnw -q test -Dtest=OpenApiExportTest` n'est lancé qu'en **outil de génération** du contrat (tâche 3 ; Docker Desktop doit tourner pour Testcontainers, aucune commande Docker de notre part).
- **Vérification de fin de tâche :**
  - backend : `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile`, plus `./mvnw -q test-compile` (signatures publiques modifiées : `MeResponse`, `OnboardingRequest`, `AppUser`) ;
  - frontend : `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build` — budget initial `600kB` ; départ **567,15 kB** ; attendu ≈ 568,2 kB après la tâche 4 et ≈ 568,5 kB après la tâche 5 (assistant, étapes et carte sont dans des chunks paresseux ; seuls `AuthService`, `MeApi` et les types touchent le chunk initial) ; plafond du chantier **570 kB** ;
  - thème : JSON du realm valide (`python3 -m json.tool`), rendu dans un Keycloak **jetable** (`docker run --rm --name kc-arrivee -p 18180:8080 … start-dev --import-realm`, port 18180 libre), pages capturées avec `curl` en FR et en AR ;
  - puis relecture et vérifications `grep` / `curl` / parcours manuel indiquées dans la tâche.
- **Docker :** jamais d'arrêt ni de redémarrage d'un conteneur existant (dont `elearn-keycloak-1`) sans l'accord explicite de l'utilisateur. Seul le conteneur jetable `kc-arrivee` créé par la tâche est arrêté (`docker stop kc-arrivee`, il est lancé avec `--rm`).
- **npm :** toujours `npx -y npm@11.21.0 …` ; binaires du projet par `npx ng …`. Aucune nouvelle dépendance.
- **Dépôts :** `/Users/amine/Desktop/elearn/elearn-infra`, `/Users/amine/Desktop/elearn/elearn-backend`, `/Users/amine/Desktop/elearn/elearn-frontend`.
- **Migration :** `V18__identity_avatar.sql` ; ne pas toucher V1 à V17.
- **Modulith :** `identity` ne dépend ni de `files` ni de `groups` (ports `AvatarFiles`, `GroupFacts`) ; `files` et `groups` dépendent d'`identity` (déjà le cas) ; aucune clé étrangère vers une table d'un autre module (`avatar_file_id` sans FK).
- **Erreurs :** `ProblemDetail.code` = nom de `tn.elearn.shared.ErrorCode` ; aucun nouveau code (`VALIDATION_FAILED`, `ROLE_NOT_ALLOWED`, `ALREADY_ONBOARDED`, `PARENT_CONSENT_REQUIRED`, `FILE_*`, `PLAN_LIMIT_REACHED`, `NOT_FOUND`, `FORBIDDEN` existants).
- **Contrat OpenAPI :** propriétés `required` (customizer existant), champ pouvant valoir `null` annoté `@Schema(nullable = true)` ; régénération à la fin de la tâche 3 : `OpenApiExportTest` (backend), `npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types` (frontend), alias dans `src/app/core/api/api.types.ts`.
- **Sécurité :**
  - `desired_role` n'accorde aucun droit : seul `POST /api/me/onboarding` attribue un rôle, une fois, jamais `PLATFORM_ADMIN` ;
  - gabarits : `?no_esc` uniquement sur `kcSanitize(…)` (messages Keycloak) ; aucune valeur saisie rendue sans échappement ; aucun script en ligne, aucun script ni ressource tiers (pas de CDN) ;
  - photos : contrôles du module `files` (type, signature, quota), réservées aux profs.
- **Frontend (§0 refonte) :**
  - **Existant à conserver :** tous les `data-testid` (`role-*`, `onboarding-next`, `onboarding-subjects`, `onboarding-city`, `onboarding-phone`, `onboarding-level`, `onboarding-birthyear`, `onboarding-submit`, `onboarding-error`, `onboarding-parent-here`, `home-role-*`, `child-*`, `link-*`, `parent-error`…) et toutes les clés i18n ;
  - **Textes :** aucun texte en dur ; tout est dans `public/i18n/fr.json` ET `ar.json` (clés identiques) ; FR : vouvoiement pour profs et parents, tutoiement pour l'élève (comme l'existant) ;
  - **RTL :** utilitaires logiques uniquement (`ps/pe/ms/me/start/end/text-start`) ; icônes directionnelles `back` / `fwd` / `chev` ; compteurs, codes et téléphones dans `<bdi dir="ltr">` ou champs `dir="ltr"` ; texte saisi en `dir="auto"` ;
  - **Accessibilité :** contraste AA ; cibles ≥ 44 px (`min-h-11`, `size-11`) ; `role="alert"` sur les erreurs ; `role="progressbar"` avec `aria-valuetext` ; titre d'étape focalisé (`appFocusOnInit`) ; `prefers-reduced-motion` respecté ;
  - **Mise en page :** une seule action noire (`appBtn` sans `variant`) par écran ; composants `shared/ui` ;
  - **Stockage navigateur :** seulement la fermeture de la carte (`elearn.gettingStarted.dismissed.<userId>`, `try/catch`) et la préférence `PreferredRole` existante.

## Review Focus

Aucun test automatique : chaque cas est vérifié par relecture, `grep`, `curl`, Keycloak jetable ou parcours manuel, dans la tâche indiquée.

1. **Le rôle choisi à l'inscription n'accorde rien et ne peut pas être forgé.** Cas visés : `role=PLATFORM_ADMIN` posté à la main sur le formulaire Keycloak ; `role` modifié ensuite dans la console de compte ; `POST /api/me/onboarding` avec `PLATFORM_ADMIN`, ou un second `POST` avec un autre rôle ; claim `desired_role` différent du rôle choisi dans l'assistant. Attendu : erreur « Choisissez votre profil » sous les cartes (validateur `options`) ; 400 `ROLE_NOT_ALLOWED` ; 409 `ALREADY_ONBOARDED` ; le frontend n'utilise `desired_role` que pour pré-sélectionner.
   → Keycloak jetable (tâche 2, étape 9, commande « rôle forgé ») ; `curl` de la tâche 3, étape 13 ; `grep desired_role` de la tâche 6, étape 2.
2. **Les comptes sans attribut `role` ne sont jamais bloqués.** Cas visés : compte enfant créé par le parent (API admin, sans e-mail ni `role`), admin plateforme importé, comptes créés avant le chantier. Attendu : création 201, connexion sans page « Mettre à jour le profil » (action `VERIFY_PROFILE` désactivée, `required.roles = ["user"]`), écran de choix du rôle dans l'assistant pour un compte antérieur.
   → Keycloak jetable (tâche 2, étape 9, commandes « compte enfant » et « admin ») ; parcours §8.3 et §8.8 (tâche 6).
3. **Thème sans injection ni ressource tierce.** Cas visés : prénom `"><script>alert(1)</script>` ré-affiché après une erreur ; message d'erreur Keycloak ; `?no_esc` ajouté par mégarde ; script en ligne ou CDN. Attendu : valeur échappée (`&quot;&gt;&lt;script&gt;`), `?no_esc` seulement après `kcSanitize(`, deux `<script src>` locaux, aucune URL `http(s)://` dans le thème.
   → `grep` + `curl` de la tâche 2, étapes 8 et 9 ; rappel tâche 6, étape 2.
4. **Photo de profil.** Cas visés : `avatarFileId` d'un fichier d'un autre prof, d'un PDF de cours, d'un fichier `PENDING`, d'une image de plus de 5 Mo ; lecture d'une photo par un élève ou un parent ; lecture d'un autre fichier du prof grâce à la nouvelle règle. Attendu : 404 `NOT_FOUND`, 415 `FILE_TYPE_NOT_ALLOWED`, 409 `FILE_NOT_READY`, 413 `FILE_TOO_LARGE` ; une photo enregistrée est lisible par tout utilisateur connecté ; aucun autre fichier ne l'est par cette règle.
   → relecture de `FilesAvatarFiles` et `AvatarFileAccess` + `curl` de la tâche 3, étape 13.
5. **Assistant : un compte, une fois, sans impasse.** Cas visés : double clic ou réponse perdue sur la 1ʳᵉ étape ; onglet fermé après la 1ʳᵉ étape ; élève de moins de 15 ans ; retour arrière après création du compte ; invitation `/join/…` en attente ; compte sans `desired_role` ni préférence locale. Attendu : `ALREADY_ONBOARDED` traité comme un succès ; carte « Termine ton profil » et reprise par `/welcome` ; écran d'arrêt sans aucun appel `POST` (et refus serveur `PARENT_CONSENT_REQUIRED` si appelé) ; pas de retour vers une 1ʳᵉ étape validée ; invitation ouverte dès la 1ʳᵉ étape ; écran de choix du rôle.
   → relecture de `OnboardingPage` (tâche 4, étape 9) ; parcours §8.2, §8.4, §8.8 et §8.9 (tâche 6) ; `curl` `ALREADY_ONBOARDED` (tâche 3, étape 13).

---

## Structure des fichiers

```
elearn-infra/
  keycloak/themes/elearn/login/
    theme.properties                       parent=base, locales=fr,ar, styles, classes kc* des gabarits de base
    template.ftl                           mise en page commune + macros fieldError, revealButton
    login.ftl, register.ftl                connexion ; inscription (cartes de rôle, mot de passe + confirmation)
    login-reset-password.ftl, login-update-password.ftl, login-verify-email.ftl,
    login-config-totp.ftl, login-otp.ftl, info.ftl, error.ftl, login-page-expired.ftl
    messages/messages_fr.properties, messages/messages_ar.properties
    resources/css/elearn.css               jetons de elearn-frontend/src/styles.css
    resources/js/elearn.js                 surveillance de session, afficher/masquer, envoi unique
    resources/js/role-preselect.js         ?role= → carte cochée si aucune ne l'est
    resources/img/favicon.svg
  keycloak/realm/elearn-realm.json         loginTheme, baseUrl, protocolMappers (desired_role), components (profil utilisateur)
  docker-compose.yml, prod/docker-compose.prod.yml   montage du dossier themes
  prod/make-realm.py                       baseUrl de prod + contrôle des éléments repris
  README.md, docs/DEPLOIEMENT-PRODUCTION.md, docs/SERVEUR-TEST-WINDOWS.md

elearn-backend/
  src/main/resources/db/migration/V18__identity_avatar.sql
  src/main/java/tn/elearn/
    identity/AvatarFiles.java, GroupFacts.java                        ports (implémentés par files et groups)
    identity/UserDirectory.java                                       + isAvatarFile
    identity/internal/AppUser.java, AppUserRepository.java            + avatarFileId, existsByAvatarFileId
    identity/internal/TeacherProfile.java, ParentProfile.java         + mutateurs
    identity/internal/PhoneNumbers.java                               normalisation +216
    identity/internal/OnboardingService.java                          niveaux, téléphone
    identity/internal/ProfileService.java                             PUT teacher-profile / parent-profile
    identity/internal/MeService.java                                  avatarUrl, profileCompletion
    identity/web/OnboardingRequest.java, MeResponse.java, MeController.java,
    identity/web/UpdateTeacherProfileRequest.java, UpdateParentProfileRequest.java, ProfileCompletion.java
    files/internal/FilesAvatarFiles.java, AvatarFileAccess.java
    groups/internal/GroupsGroupFacts.java, MembershipRepository.java  (+ existsByStudentIdAndStatus)
  openapi/openapi.json                                                régénéré

elearn-frontend/
  api/openapi.json, src/app/core/api/schema.d.ts                      régénérés ; api.types.ts : 3 alias
  src/app/core/api/me.api.ts                                          updateTeacherProfile, updateParentProfile
  src/app/core/auth/auth.service.ts                                   register(role?), desiredRole(), registrationUrl, toSelfRole
  src/app/shared/ui/stepper-bar.component.ts                          aria-valuetext
  src/app/app.routes.ts                                               route /welcome
  src/app/features/onboarding/
    onboarding-flow.ts                     étapes, reprise, règles (âge, téléphone, cycles)
    onboarding.page.ts                     orchestrateur (tâche 4, complété tâche 5)
    role-step.component.ts, teacher-profile-step.component.ts, avatar-picker.component.ts,
    teacher-intro-step.component.ts, teacher-group-step.component.ts                     (tâche 4)
    parent-contact-step.component.ts, parent-children-step.component.ts,
    student-profile-step.component.ts, student-join-step.component.ts, young-stop.component.ts,
    getting-started.component.ts                                                         (tâche 5)
  src/app/features/parent/child-create-form.component.ts, child-link-form.component.ts  (tâche 5)
  src/app/features/parent/children.page.ts, features/teacher/groups-list.page.ts,
  src/app/features/student/my-groups.page.ts, features/home/home.page.ts, features/join/join.page.ts
  public/i18n/fr.json, ar.json
```

---

# Livraison A1 : infra (thème et realm)

## Task 1: Infra — thème Keycloak « elearn » (gabarits, CSS, messages FR/AR, scripts)

**Files:**
- Create: `elearn-infra/keycloak/themes/elearn/login/theme.properties`
- Create: `elearn-infra/keycloak/themes/elearn/login/template.ftl`, `login.ftl`, `register.ftl`, `login-reset-password.ftl`, `login-update-password.ftl`, `login-verify-email.ftl`, `login-otp.ftl`, `login-config-totp.ftl`, `info.ftl`, `error.ftl`, `login-page-expired.ftl`
- Create: `elearn-infra/keycloak/themes/elearn/login/messages/messages_fr.properties`, `messages/messages_ar.properties`
- Create: `elearn-infra/keycloak/themes/elearn/login/resources/css/elearn.css`, `resources/js/elearn.js`, `resources/js/role-preselect.js`, `resources/img/favicon.svg`

**Interfaces:**
- Consumes (Keycloak 26.0, thème `base`) :
  - variables FreeMarker : `url.resourcesPath`, `url.loginAction`, `url.registrationAction`, `url.registrationUrl`, `url.loginUrl`, `url.loginResetCredentialsUrl`, `url.loginRestartFlowUrl`, `url.ssoLoginInOtherTabsUrl`, `realm.*` (`password`, `registrationAllowed`, `rememberMe`, `resetPasswordAllowed`, `loginWithEmailAllowed`, `registrationEmailAsUsername`, `duplicateEmailsAllowed`, `internationalizationEnabled`, `displayName`), `locale.currentLanguageTag`, `locale.rtl`, `locale.supported[].{url,label,languageTag}`, `message.{type,summary}`, `messagesPerField.{exists,existsError,get,getFirstError}`, `login.{username,rememberMe}`, `auth.{showUsername(),showResetCredentials(),showTryAnotherWayLink(),attemptedUsername,selectedCredential}`, `profile.attributes[].{name,displayName,value,values,required,readOnly,annotations,validators}`, `passwordRequired`, `passwordPolicies.length`, `user.email`, `totp.*`, `otpLogin.*`, `mode`, `isAppInitiatedAction`, `pageRedirectUri`, `actionUri`, `client.baseUrl`, `skipLink`, `requiredActions`, `messageHeader` ; fonctions `msg()`, `advancedMsg()`, `kcSanitize()` ;
  - `register-commons.ftl` (macro `termsAcceptance`) et `resources/js/authChecker.js` (export `startSessionPolling`) du thème `base`.
- Produces :
  - thème de type `login` nommé **`elearn`** (dossier monté en tâche 2) ;
  - macro `registrationLayout bodyClass="" displayInfo=false displayMessage=true displayRequiredFields=false` (sections `header`, `show-username`, `form`, `info`, `socialProviders`) et macros `fieldError name`, `revealButton target` dans `template.ftl` ;
  - champ de formulaire `role` (radio `TEACHER` | `STUDENT` | `PARENT`, id `role-<VALEUR>`) ; note `#role-student-note` ;
  - paramètre d'URL lu : `role` (`location.search`) ; clé `sessionStorage` : `elearn.kcRole` ;
  - clés de messages `elearn*` (dont `elearnRole.<RÔLE>` et `elearnRole.<RÔLE>.desc`, utilisées aussi par l'annotation `inputOptionLabelsI18nPrefix = elearnRole` de la tâche 2), `profile.attributes.role`, `locale_fr`, `locale_ar` + messages Keycloak reformulés.

- [ ] **Step 1: Dossier et `theme.properties`**

Créer `elearn-infra/keycloak/themes/elearn/login/theme.properties` :

```properties
# Thème de connexion eLearn : gabarits FreeMarker dérivés de « base », CSS maison (aucun framework, aucun CDN).
parent=base
locales=fr,ar
styles=css/elearn.css

# Classes utilisées par les gabarits de « base » que ce thème ne redéfinit pas (mise à jour du profil, choix
# d'authentification, consentement…) : ils reprennent ainsi le style des champs et boutons d'eLearn.
kcFormClass=el-form
kcFormGroupClass=el-field
kcLabelWrapperClass=el-label-row
kcLabelClass=el-label
kcInputWrapperClass=el-control
kcInputClass=el-input
kcInputGroup=el-input-group
kcInputErrorMessageClass=el-error
kcInputHelperTextBeforeClass=el-hint
kcInputHelperTextAfterClass=el-hint
kcInputClassRadio=el-choice
kcInputClassRadioInput=el-choice__input
kcInputClassRadioLabel=el-choice__label
kcInputClassCheckbox=el-choice
kcInputClassCheckboxInput=el-choice__input
kcInputClassCheckboxLabel=el-choice__label
kcCheckboxInputClass=el-choice__input
kcFormOptionsClass=el-options
kcFormOptionsWrapperClass=el-options
kcFormButtonsClass=el-actions
kcFormSettingClass=el-options
kcButtonClass=el-btn
kcButtonPrimaryClass=el-btn--primary
kcButtonDefaultClass=el-btn--secondary
kcButtonBlockClass=el-btn--block
kcButtonLargeClass=el-btn--lg
kcAlertClass=el-alert
kcAlertTitleClass=el-alert__text
kcFormGroupHeader=el-group-title
kcContentWrapperClass=el-group
```

- [ ] **Step 2: Mise en page commune `template.ftl`**

Même macro et mêmes sections que le `template.ftl` de `base` (vérifié sur l'image 26.0.8), pour que les gabarits de `base` non redéfinis s'y affichent. `<html lang dir>` selon la locale, sélecteur de langue en liens (`aria-current`), messages en `role="alert"` (erreur) ou `role="status"`.

```ftl
<#--
  Mise en page commune du thème eLearn. Même macro et mêmes sections que le template.ftl de « base »
  (header, show-username, form, info, socialProviders) : les gabarits de « base » non redéfinis s'y affichent aussi.
  Aucune valeur saisie par l'utilisateur n'est rendue avec ?no_esc ; seuls les messages Keycloak passent par kcSanitize.
-->
<#macro registrationLayout bodyClass="" displayInfo=false displayMessage=true displayRequiredFields=false>
<!DOCTYPE html>
<html lang="${(locale.currentLanguageTag)!'fr'}" dir="${((locale.rtl)!false)?then('rtl','ltr')}">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <meta name="color-scheme" content="light">
    <meta name="theme-color" content="#F4F2EE">
    <title>${msg("loginTitle",(realm.displayName!'eLearn'))}</title>
    <link rel="icon" type="image/svg+xml" href="${url.resourcesPath}/img/favicon.svg">
    <#if properties.styles?has_content>
        <#list properties.styles?split(' ') as style>
            <link href="${url.resourcesPath}/${style}" rel="stylesheet">
        </#list>
    </#if>
    <script type="module" src="${url.resourcesPath}/js/elearn.js"></script>
</head>
<body class="el-body ${bodyClass}" data-sso-polling="${url.ssoLoginInOtherTabsUrl}">
<div class="el-page">
    <header class="el-top">
        <span class="el-logo" dir="ltr"><span class="el-logo__dot" aria-hidden="true"></span>eLearn</span>
        <#if realm.internationalizationEnabled && locale.supported?size gt 1>
            <nav class="el-lang" aria-label="${msg("languages")}">
                <#list locale.supported as l>
                    <a class="el-lang__link" href="${l.url}" lang="${l.languageTag}" hreflang="${l.languageTag}"
                       <#if l.languageTag == locale.currentLanguageTag>aria-current="true"</#if>>${l.label}</a>
                </#list>
            </nav>
        </#if>
    </header>

    <main class="el-card" id="kc-content">
        <#if !(auth?has_content && auth.showUsername() && !auth.showResetCredentials())>
            <h1 class="el-title" id="kc-page-title"><#nested "header"></h1>
        <#else>
            <#nested "show-username">
            <h1 class="el-title" id="kc-page-title"><#nested "header"></h1>
            <div class="el-attempted" id="kc-username">
                <bdi dir="ltr" id="kc-attempted-username">${auth.attemptedUsername}</bdi>
                <a class="el-link" id="reset-login" href="${url.loginRestartFlowUrl}">${msg("elearnChangeAccount")}</a>
            </div>
        </#if>

        <#if displayRequiredFields>
            <p class="el-required-note">${msg("elearnRequiredNote")}</p>
        </#if>

        <#-- Les avertissements de connexion ne concernent pas les actions lancées par l'application. -->
        <#if displayMessage && message?has_content && (message.type != 'warning' || !isAppInitiatedAction??)>
            <div class="el-alert el-alert--${message.type}" <#if message.type == 'error'>role="alert"<#else>role="status"</#if>>
                <span class="el-alert__text">${kcSanitize(message.summary)?no_esc}</span>
            </div>
        </#if>

        <#nested "form">

        <#if auth?has_content && auth.showTryAnotherWayLink()>
            <form id="kc-select-try-another-way-form" action="${url.loginAction}" method="post" class="el-options">
                <input type="hidden" name="tryAnotherWay" value="on">
                <button type="submit" class="el-link-button" id="try-another-way">${msg("doTryAnotherWay")}</button>
            </form>
        </#if>

        <#nested "socialProviders">

        <#if displayInfo>
            <div class="el-info" id="kc-info">
                <#nested "info">
            </div>
        </#if>
    </main>

    <footer class="el-footer">${msg("elearnFooter")}</footer>
</div>
</body>
</html>
</#macro>

<#-- Message d'erreur d'un champ (texte Keycloak assaini), relié au champ par aria-describedby="input-error-<nom>". -->
<#macro fieldError name>
    <#if messagesPerField.existsError(name)>
        <p class="el-error" id="input-error-${name}" aria-live="polite">${kcSanitize(messagesPerField.get(name))?no_esc}</p>
    </#if>
</#macro>

<#-- Bouton « Afficher / Masquer » d'un champ mot de passe (js/elearn.js). -->
<#macro revealButton target>
    <button type="button" class="el-reveal" aria-controls="${target}" data-el-reveal
            data-label-show="${msg('elearnShow')}" data-label-hide="${msg('elearnHide')}">${msg('elearnShow')}</button>
</#macro>
```

- [ ] **Step 3: Connexion `login.ftl`**

Identifiant « E-mail ou nom d'utilisateur » (`dir="ltr"`), mot de passe avec « Afficher / Masquer », « Rester connecté », « Mot de passe oublié ? », « Créer un compte ». L'erreur (identifiant ou mot de passe) est reliée aux deux champs par `aria-describedby`.

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('username','password') displayInfo=realm.password && realm.registrationAllowed && !registrationDisabled??; section>
    <#if section = "header">
        ${msg("elearnLoginTitle")}
    <#elseif section = "form">
        <#if realm.password>
            <#assign loginError = messagesPerField.existsError('username','password')>
            <form id="kc-form-login" class="el-form" action="${url.loginAction}" method="post" data-el-once>
                <#if !usernameHidden??>
                    <div class="el-field">
                        <label for="username" class="el-label"><#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if></label>
                        <input id="username" class="el-input" name="username" value="${(login.username!'')}" type="text" dir="ltr"
                               autofocus autocomplete="username" autocapitalize="none" spellcheck="false"
                               <#if loginError>aria-invalid="true" aria-describedby="input-error-username"</#if>>
                        <#if loginError>
                            <p class="el-error" id="input-error-username" aria-live="polite">${kcSanitize(messagesPerField.getFirstError('username','password'))?no_esc}</p>
                        </#if>
                    </div>
                </#if>

                <div class="el-field">
                    <label for="password" class="el-label">${msg("password")}</label>
                    <div class="el-input-group" dir="ltr">
                        <input id="password" class="el-input" name="password" type="password" autocomplete="current-password"
                               <#if loginError>aria-invalid="true" aria-describedby="input-error-username"</#if>>
                        <@layout.revealButton target="password"/>
                    </div>
                    <#if usernameHidden?? && loginError>
                        <p class="el-error" id="input-error-username" aria-live="polite">${kcSanitize(messagesPerField.getFirstError('username','password'))?no_esc}</p>
                    </#if>
                </div>

                <div class="el-options">
                    <#if realm.rememberMe && !usernameHidden??>
                        <label class="el-check">
                            <input id="rememberMe" name="rememberMe" type="checkbox" <#if login.rememberMe??>checked</#if>>
                            <span>${msg("rememberMe")}</span>
                        </label>
                    </#if>
                    <#if realm.resetPasswordAllowed>
                        <a class="el-link" href="${url.loginResetCredentialsUrl}">${msg("doForgotPassword")}</a>
                    </#if>
                </div>

                <input type="hidden" id="id-hidden-input" name="credentialId" <#if auth.selectedCredential?has_content>value="${auth.selectedCredential}"</#if>>
                <button class="el-btn el-btn--primary el-btn--block el-btn--lg" name="login" id="kc-login" type="submit">${msg("doLogIn")}</button>
            </form>
        </#if>
    <#elseif section = "info">
        <#if realm.password && realm.registrationAllowed && !registrationDisabled??>
            <p id="kc-registration">${msg("noAccount")} <a class="el-link" href="${url.registrationUrl}">${msg("elearnCreateAccount")}</a></p>
        </#if>
    </#if>
</@layout.registrationLayout>
```

- [ ] **Step 4: Inscription `register.ftl`**

Cartes de rôle en tête (boutons radio stylés, fieldset/legend, note sous la carte Élève), prénom et nom sur une ligne dès 420 px, e-mail, nom d'utilisateur (écart 5), mot de passe + aide de la règle (`passwordPolicies.length`, 6 caractères en dev) + confirmation. Une erreur sur `role` (absent ou valeur forgée) affiche toujours `elearnRoleRequired`.

```ftl
<#import "template.ftl" as layout>
<#import "register-commons.ftl" as registerCommons>
<#--
  Inscription : cartes de rôle (attribut de profil « role », options lues dans son validateur « options »), puis prénom,
  nom, e-mail, nom d'utilisateur et mot de passe. Après une erreur, Keycloak ré-affiche les valeurs soumises
  (attribute.value / attribute.values). js/role-preselect.js coche la carte demandée par ?role= si aucune ne l'est.
-->
<#macro textField attribute type="text" autocomplete="" ltr=false>
    <div class="el-field">
        <label for="${attribute.name}" class="el-label">${advancedMsg(attribute.displayName!attribute.name)}<#if attribute.required> <span class="el-req" aria-hidden="true">*</span></#if></label>
        <input type="${type}" id="${attribute.name}" name="${attribute.name}" value="${(attribute.value!'')}" class="el-input"
               <#if ltr>dir="ltr"<#else>dir="auto"</#if>
               <#if autocomplete?has_content>autocomplete="${autocomplete}"</#if>
               <#if attribute.required>aria-required="true"</#if>
               <#if attribute.readOnly>disabled</#if>
               <#if attribute.annotations.inputTypeMaxlength??>maxlength="${attribute.annotations.inputTypeMaxlength}"</#if>
               <#if messagesPerField.existsError(attribute.name)>aria-invalid="true" aria-describedby="input-error-${attribute.name}"</#if>>
        <@layout.fieldError name=attribute.name/>
    </div>
</#macro>

<#macro roleCards attribute>
    <#if attribute.validators.options?? && attribute.validators.options.options??>
        <#assign roleOptions = attribute.validators.options.options>
    <#else>
        <#assign roleOptions = []>
    </#if>
    <fieldset class="el-roles" <#if messagesPerField.existsError('role')>aria-describedby="input-error-role"</#if>>
        <legend class="el-label">${msg("elearnRoleLegend")} <span class="el-req" aria-hidden="true">*</span></legend>
        <div class="el-roles__list">
            <#list roleOptions as option>
                <div class="el-role">
                    <input type="radio" class="el-role__input" id="role-${option}" name="role" value="${option}"
                           <#if attribute.values?seq_contains(option)>checked</#if>
                           <#if messagesPerField.existsError('role')>aria-invalid="true"</#if>
                           <#if option == 'STUDENT'>aria-describedby="role-student-note"</#if>>
                    <label class="el-role__card el-role__card--${option?lower_case}" for="role-${option}">
                        <span class="el-role__icon" aria-hidden="true">
                            <#if option == 'TEACHER'>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M2 3h20"/><path d="M21 3v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V3"/><path d="m7 21 5-5 5 5"/></svg>
                            <#elseif option == 'STUDENT'>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 10a4 4 0 0 1 4-4h8a4 4 0 0 1 4 4v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z"/><path d="M8 10h8"/><path d="M8 18h8"/><path d="M8 22v-6a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v6"/><path d="M9 6V4a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2"/></svg>
                            <#else>
                                <svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>
                            </#if>
                        </span>
                        <span class="el-role__text">
                            <span class="el-role__title">${msg("elearnRole." + option)}</span>
                            <span class="el-role__desc">${msg("elearnRole." + option + ".desc")}</span>
                        </span>
                    </label>
                    <#if option == 'STUDENT'>
                        <p class="el-role__note" id="role-student-note">${msg("elearnStudentUnder15")}</p>
                    </#if>
                </div>
            </#list>
        </div>
        <#if messagesPerField.existsError('role')>
            <p class="el-error" id="input-error-role" aria-live="polite">${msg("elearnRoleRequired")}</p>
        </#if>
    </fieldset>
</#macro>

<@layout.registrationLayout displayMessage=messagesPerField.exists('global') displayRequiredFields=true displayInfo=true; section>
    <#if section = "header">
        <#if messageHeader??>${kcSanitize(msg("${messageHeader}"))?no_esc}<#else>${msg("elearnRegisterTitle")}</#if>
    <#elseif section = "form">
        <#assign attrs = {}>
        <#list profile.attributes as a><#assign attrs = attrs + {a.name: a}></#list>

        <form id="kc-register-form" class="el-form" action="${url.registrationAction}" method="post" data-el-once>
            <#if attrs.role??><@roleCards attribute=attrs.role/></#if>

            <div class="el-row">
                <#if attrs.firstName??><@textField attribute=attrs.firstName autocomplete="given-name"/></#if>
                <#if attrs.lastName??><@textField attribute=attrs.lastName autocomplete="family-name"/></#if>
            </div>
            <#if attrs.email??><@textField attribute=attrs.email type="email" autocomplete="email" ltr=true/></#if>
            <#if attrs.username??><@textField attribute=attrs.username autocomplete="username" ltr=true/></#if>

            <#-- Attributs ajoutés plus tard au profil : rendus en champ texte simple. -->
            <#list profile.attributes as a>
                <#if !['role','firstName','lastName','email','username']?seq_contains(a.name)>
                    <@textField attribute=a/>
                </#if>
            </#list>

            <#if passwordRequired??>
                <div class="el-field">
                    <label for="password" class="el-label">${msg("password")} <span class="el-req" aria-hidden="true">*</span></label>
                    <div class="el-input-group" dir="ltr">
                        <input type="password" id="password" class="el-input" name="password" autocomplete="new-password" aria-required="true"
                               aria-describedby="password-hint<#if messagesPerField.existsError('password')> input-error-password</#if>"
                               <#if messagesPerField.existsError('password','password-confirm')>aria-invalid="true"</#if>>
                        <@layout.revealButton target="password"/>
                    </div>
                    <p class="el-hint" id="password-hint">
                        <#if (passwordPolicies.length)??>${msg("elearnPasswordHint", passwordPolicies.length)}<#else>${msg("elearnPasswordHintDefault")}</#if>
                    </p>
                    <@layout.fieldError name="password"/>
                </div>
                <div class="el-field">
                    <label for="password-confirm" class="el-label">${msg("passwordConfirm")} <span class="el-req" aria-hidden="true">*</span></label>
                    <div class="el-input-group" dir="ltr">
                        <input type="password" id="password-confirm" class="el-input" name="password-confirm" autocomplete="new-password" aria-required="true"
                               <#if messagesPerField.existsError('password-confirm')>aria-invalid="true" aria-describedby="input-error-password-confirm"</#if>>
                        <@layout.revealButton target="password-confirm"/>
                    </div>
                    <@layout.fieldError name="password-confirm"/>
                </div>
            </#if>

            <@registerCommons.termsAcceptance/>

            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("elearnRegisterSubmit")}</button>
        </form>
        <script type="module" src="${url.resourcesPath}/js/role-preselect.js"></script>
    <#elseif section = "info">
        <p>${msg("elearnHaveAccount")} <a class="el-link" href="${url.loginUrl}">${msg("doLogIn")}</a></p>
    </#if>
</@layout.registrationLayout>
```

- [ ] **Step 5: Mot de passe oublié et nouveau mot de passe**

`login-reset-password.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayInfo=true displayMessage=!messagesPerField.existsError('username'); section>
    <#if section = "header">
        ${msg("emailForgotTitle")}
    <#elseif section = "form">
        <form id="kc-reset-password-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <div class="el-field">
                <label for="username" class="el-label"><#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if></label>
                <input type="text" id="username" name="username" class="el-input" dir="ltr" autofocus autocomplete="username" autocapitalize="none" spellcheck="false"
                       value="${(auth.attemptedUsername!'')}"
                       aria-describedby="reset-hint<#if messagesPerField.existsError('username')> input-error-username</#if>"
                       <#if messagesPerField.existsError('username')>aria-invalid="true"</#if>>
                <p class="el-hint" id="reset-hint"><#if realm.duplicateEmailsAllowed>${msg("emailInstructionUsername")}<#else>${msg("emailInstruction")}</#if></p>
                <@layout.fieldError name="username"/>
            </div>
            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("elearnSendLink")}</button>
        </form>
    <#elseif section = "info">
        <a class="el-link" href="${url.loginUrl}">${msg("elearnBackToLogin")}</a>
    </#if>
</@layout.registrationLayout>
```

`login-update-password.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('password','password-confirm'); section>
    <#if section = "header">
        ${msg("elearnNewPasswordTitle")}
    <#elseif section = "form">
        <form id="kc-passwd-update-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <div class="el-field">
                <label for="password-new" class="el-label">${msg("passwordNew")}</label>
                <div class="el-input-group" dir="ltr">
                    <input type="password" id="password-new" name="password-new" class="el-input" autofocus autocomplete="new-password"
                           aria-describedby="password-hint<#if messagesPerField.existsError('password')> input-error-password</#if>"
                           <#if messagesPerField.existsError('password','password-confirm')>aria-invalid="true"</#if>>
                    <@layout.revealButton target="password-new"/>
                </div>
                <p class="el-hint" id="password-hint">
                    <#if (passwordPolicies.length)??>${msg("elearnPasswordHint", passwordPolicies.length)}<#else>${msg("elearnPasswordHintDefault")}</#if>
                </p>
                <@layout.fieldError name="password"/>
            </div>
            <div class="el-field">
                <label for="password-confirm" class="el-label">${msg("passwordConfirm")}</label>
                <div class="el-input-group" dir="ltr">
                    <input type="password" id="password-confirm" name="password-confirm" class="el-input" autocomplete="new-password"
                           <#if messagesPerField.existsError('password-confirm')>aria-invalid="true" aria-describedby="input-error-password-confirm"</#if>>
                    <@layout.revealButton target="password-confirm"/>
                </div>
                <@layout.fieldError name="password-confirm"/>
            </div>
            <label class="el-check">
                <input type="checkbox" id="logout-sessions" name="logout-sessions" value="on" checked>
                <span>${msg("logoutOtherSessions")}</span>
            </label>
            <div class="el-actions">
                <button class="el-btn el-btn--primary el-btn--block el-btn--lg" type="submit">${msg("doSubmit")}</button>
                <#if isAppInitiatedAction??>
                    <button class="el-btn el-btn--secondary el-btn--block" type="submit" name="cancel-aia" value="true">${msg("doCancel")}</button>
                </#if>
            </div>
        </form>
    </#if>
</@layout.registrationLayout>
```

- [ ] **Step 6: Vérification d'e-mail et OTP**

`login-verify-email.ftl` (« Un e-mail a été envoyé à … » + « Renvoyer l'e-mail », lien `url.loginAction` comme le thème de base) :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayInfo=true; section>
    <#if section = "header">
        ${msg("emailVerifyTitle")}
    <#elseif section = "form">
        <div class="el-hero" aria-hidden="true">✉️</div>
        <p class="el-text">${msg("elearnVerifySent")} <bdi dir="ltr" class="el-strong">${(user.email)!''}</bdi></p>
        <p class="el-text el-muted">${msg("elearnVerifyHelp")}</p>
    <#elseif section = "info">
        <a class="el-btn el-btn--secondary el-btn--block" href="${url.loginAction}">${msg("elearnResendEmail")}</a>
    </#if>
</@layout.registrationLayout>
```

`login-otp.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('totp'); section>
    <#if section = "header">
        ${msg("elearnOtpTitle")}
    <#elseif section = "form">
        <form id="kc-otp-login-form" class="el-form" action="${url.loginAction}" method="post" data-el-once>
            <#if otpLogin.userOtpCredentials?size gt 1>
                <fieldset class="el-field">
                    <legend class="el-label">${msg("elearnOtpDevice")}</legend>
                    <#list otpLogin.userOtpCredentials as otpCredential>
                        <label class="el-check">
                            <input id="kc-otp-credential-${otpCredential?index}" type="radio" name="selectedCredentialId" value="${otpCredential.id}"
                                   <#if otpCredential.id == otpLogin.selectedCredentialId>checked</#if>>
                            <span dir="auto">${otpCredential.userLabel}</span>
                        </label>
                    </#list>
                </fieldset>
            </#if>
            <div class="el-field">
                <label for="otp" class="el-label">${msg("loginOtpOneTime")}</label>
                <input id="otp" name="otp" type="text" class="el-input el-input--code" dir="ltr" autofocus
                       autocomplete="one-time-code" inputmode="numeric"
                       <#if messagesPerField.existsError('totp')>aria-invalid="true" aria-describedby="input-error-totp"</#if>>
                <@layout.fieldError name="totp"/>
            </div>
            <button class="el-btn el-btn--primary el-btn--block el-btn--lg" name="login" id="kc-login" type="submit">${msg("doLogIn")}</button>
        </form>
    </#if>
</@layout.registrationLayout>
```

`login-config-totp.ftl` (QR code, code manuel, saisie ; réservé de fait à l'admin plateforme) :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=!messagesPerField.existsError('totp','userLabel'); section>
    <#if section = "header">
        ${msg("loginTotpTitle")}
    <#elseif section = "form">
        <ol class="el-steps" id="kc-totp-settings">
            <li>
                <p>${msg("loginTotpStep1")}</p>
                <ul class="el-apps" id="kc-totp-supported-apps">
                    <#list totp.supportedApplications as app><li>${msg(app)}</li></#list>
                </ul>
            </li>
            <#if mode?? && mode = "manual">
                <li>
                    <p>${msg("loginTotpManualStep2")}</p>
                    <p><bdi dir="ltr" class="el-secret" id="kc-totp-secret-key">${totp.totpSecretEncoded}</bdi></p>
                    <p><a class="el-link" href="${totp.qrUrl}" id="mode-barcode">${msg("loginTotpScanBarcode")}</a></p>
                </li>
                <li>
                    <p>${msg("loginTotpManualStep3")}</p>
                    <ul class="el-apps">
                        <li id="kc-totp-type">${msg("loginTotpType")} : ${msg("loginTotp." + totp.policy.type)}</li>
                        <li id="kc-totp-algorithm">${msg("loginTotpAlgorithm")} : <bdi dir="ltr">${totp.policy.getAlgorithmKey()}</bdi></li>
                        <li id="kc-totp-digits">${msg("loginTotpDigits")} : <bdi dir="ltr">${totp.policy.digits}</bdi></li>
                        <#if totp.policy.type = "totp">
                            <li id="kc-totp-period">${msg("loginTotpInterval")} : <bdi dir="ltr">${totp.policy.period}</bdi></li>
                        <#elseif totp.policy.type = "hotp">
                            <li id="kc-totp-counter">${msg("loginTotpCounter")} : <bdi dir="ltr">${totp.policy.initialCounter}</bdi></li>
                        </#if>
                    </ul>
                </li>
            <#else>
                <li>
                    <p>${msg("loginTotpStep2")}</p>
                    <img class="el-qr" id="kc-totp-secret-qr-code" src="data:image/png;base64, ${totp.totpSecretQrCode}" alt="${msg("elearnQrAlt")}" width="200" height="200">
                    <p><a class="el-link" href="${totp.manualUrl}" id="mode-manual">${msg("loginTotpUnableToScan")}</a></p>
                </li>
            </#if>
            <li><p>${msg("loginTotpStep3")}</p><p class="el-muted">${msg("loginTotpStep3DeviceName")}</p></li>
        </ol>

        <form action="${url.loginAction}" class="el-form" id="kc-totp-settings-form" method="post" data-el-once>
            <div class="el-field">
                <label for="totp" class="el-label">${msg("authenticatorCode")} <span class="el-req" aria-hidden="true">*</span></label>
                <input type="text" id="totp" name="totp" class="el-input el-input--code" dir="ltr" autocomplete="one-time-code" inputmode="numeric" aria-required="true"
                       <#if messagesPerField.existsError('totp')>aria-invalid="true" aria-describedby="input-error-totp"</#if>>
                <@layout.fieldError name="totp"/>
                <input type="hidden" id="totpSecret" name="totpSecret" value="${totp.totpSecret}">
                <#if mode??><input type="hidden" id="mode" name="mode" value="${mode}"></#if>
            </div>
            <div class="el-field">
                <label for="userLabel" class="el-label">${msg("loginTotpDeviceName")}<#if totp.otpCredentials?size gte 1> <span class="el-req" aria-hidden="true">*</span></#if></label>
                <input type="text" id="userLabel" name="userLabel" class="el-input" dir="auto" autocomplete="off"
                       <#if messagesPerField.existsError('userLabel')>aria-invalid="true" aria-describedby="input-error-userLabel"</#if>>
                <@layout.fieldError name="userLabel"/>
            </div>
            <label class="el-check">
                <input type="checkbox" id="logout-sessions" name="logout-sessions" value="on" checked>
                <span>${msg("logoutOtherSessions")}</span>
            </label>
            <div class="el-actions">
                <button type="submit" class="el-btn el-btn--primary el-btn--block el-btn--lg" id="saveTOTPBtn">${msg("doSubmit")}</button>
                <#if isAppInitiatedAction??>
                    <button type="submit" class="el-btn el-btn--secondary el-btn--block" id="cancelTOTPBtn" name="cancel-aia" value="true">${msg("doCancel")}</button>
                </#if>
            </div>
        </form>
    </#if>
</@layout.registrationLayout>
```

- [ ] **Step 7: Messages, erreur, page expirée**

`info.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=false; section>
    <#if section = "header">
        <#if messageHeader??>${kcSanitize(msg("${messageHeader}"))?no_esc}<#else>${message.summary}</#if>
    <#elseif section = "form">
        <div id="kc-info-message" class="el-stack">
            <p class="el-text">${message.summary}<#if requiredActions??><#list requiredActions>&nbsp;: <strong><#items as reqActionItem>${kcSanitize(msg("requiredAction.${reqActionItem}"))?no_esc}<#sep>, </#items></strong></#list></#if></p>
            <#if !skipLink??>
                <#if pageRedirectUri?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${pageRedirectUri}">${msg("elearnBackToApp")}</a>
                <#elseif actionUri?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${actionUri}">${msg("elearnContinue")}</a>
                <#elseif (client.baseUrl)?has_content>
                    <a class="el-btn el-btn--primary el-btn--block" href="${client.baseUrl}">${msg("elearnBackToApp")}</a>
                </#if>
            </#if>
        </div>
    </#if>
</@layout.registrationLayout>
```

`error.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout displayMessage=false; section>
    <#if section = "header">
        ${msg("elearnErrorTitle")}
    <#elseif section = "form">
        <div id="kc-error-message" class="el-stack">
            <p class="el-text" role="alert">${kcSanitize(message.summary)?no_esc}</p>
            <#if !skipLink?? && client?? && client.baseUrl?has_content>
                <a class="el-btn el-btn--primary el-btn--block" id="backToApplication" href="${client.baseUrl}">${msg("elearnBackToApp")}</a>
            </#if>
        </div>
    </#if>
</@layout.registrationLayout>
```

`login-page-expired.ftl` :

```ftl
<#import "template.ftl" as layout>
<@layout.registrationLayout; section>
    <#if section = "header">
        ${msg("pageExpiredTitle")}
    <#elseif section = "form">
        <div class="el-stack">
            <p class="el-text">${msg("elearnPageExpiredText")}</p>
            <a class="el-btn el-btn--primary el-btn--block" id="loginContinueLink" href="${url.loginAction}">${msg("elearnContinue")}</a>
            <a class="el-btn el-btn--secondary el-btn--block" id="loginRestartLink" href="${url.loginRestartFlowUrl}">${msg("elearnRestart")}</a>
        </div>
    </#if>
</@layout.registrationLayout>
```

- [ ] **Step 8: Messages FR et AR**

Fichiers lus en UTF-8 par Keycloak 26 (comme `messages_ar.properties` de `base`). Mêmes clés dans les deux fichiers.

`messages/messages_fr.properties` :

```properties
# Thème eLearn : textes propres au thème (préfixe elearn) et messages Keycloak reformulés.
# Apostrophe typographique ’ uniquement (une apostrophe droite devrait être doublée pour MessageFormat).
loginTitle=Connexion à {0}
locale_fr=Français
locale_ar=العربية
languages=Langue
elearnFooter=eLearn · cours de soutien en Tunisie
elearnRequiredNote=Les champs marqués * sont obligatoires.
elearnChangeAccount=Changer de compte
elearnShow=Afficher
elearnHide=Masquer
elearnLoginTitle=Connexion
elearnCreateAccount=Créer un compte
elearnRegisterTitle=Créer mon compte
elearnRegisterSubmit=Créer mon compte
elearnHaveAccount=Déjà inscrit ?
elearnRoleLegend=Je suis…
elearnRole.TEACHER=Prof
elearnRole.TEACHER.desc=Je crée mes groupes et j’invite mes élèves
elearnRole.STUDENT=Élève
elearnRole.STUDENT.desc=Je rejoins le groupe de mon prof
elearnRole.PARENT=Parent
elearnRole.PARENT.desc=Je suis mes enfants et je les inscris
elearnStudentUnder15=Tu as moins de 15 ans ? C’est ton parent qui crée ton compte.
elearnRoleRequired=Choisissez votre profil : prof, élève ou parent.
elearnPasswordHint=Au moins {0} caractères.
elearnPasswordHintDefault=Choisissez un mot de passe que vous n’utilisez nulle part ailleurs.
elearnSendLink=Envoyer le lien
elearnBackToLogin=Retour à la connexion
elearnNewPasswordTitle=Nouveau mot de passe
elearnVerifySent=Un e-mail a été envoyé à
elearnVerifyHelp=Ouvrez-le et cliquez sur le lien pour activer votre compte. Pensez à regarder dans les courriers indésirables.
elearnResendEmail=Renvoyer l’e-mail
elearnOtpTitle=Code de vérification
elearnOtpDevice=Appareil
elearnQrAlt=QR code à scanner avec l’application d’authentification
elearnBackToApp=Retour à l’application
elearnContinue=Continuer
elearnRestart=Recommencer
elearnErrorTitle=Un problème est survenu
elearnPageExpiredText=Cette page a expiré. Continuez là où vous en étiez, ou recommencez la connexion.
profile.attributes.role=Profil

username=Nom d’utilisateur
usernameOrEmail=E-mail ou nom d’utilisateur
email=E-mail
firstName=Prénom
lastName=Nom
password=Mot de passe
passwordConfirm=Confirmer le mot de passe
passwordNew=Nouveau mot de passe
rememberMe=Rester connecté
doForgotPassword=Mot de passe oublié ?
noAccount=Pas encore de compte ?
doLogIn=Se connecter
doRegister=Créer mon compte
doSubmit=Valider
doCancel=Annuler
showPassword=Afficher le mot de passe
hidePassword=Masquer le mot de passe
logoutOtherSessions=Me déconnecter de mes autres appareils
emailForgotTitle=Mot de passe oublié
emailInstruction=Saisissez votre e-mail ou votre nom d’utilisateur : nous vous enverrons un lien pour choisir un nouveau mot de passe.
emailInstructionUsername=Saisissez votre nom d’utilisateur : nous vous enverrons un lien pour choisir un nouveau mot de passe.
emailVerifyTitle=Vérifiez votre e-mail
pageExpiredTitle=Page expirée
loginTotpTitle=Configurer la double vérification

invalidUserMessage=Identifiant ou mot de passe incorrect.
invalidUsernameOrEmailMessage=Identifiant ou e-mail incorrect.
accountDisabledMessage=Ce compte est désactivé. Contactez le support eLearn.
accountTemporarilyDisabledMessage=Trop d’essais : ce compte est bloqué quelques minutes. Réessayez plus tard.
emailExistsMessage=Cette adresse e-mail est déjà utilisée. Connectez-vous ou utilisez « Mot de passe oublié ».
usernameExistsMessage=Ce nom d’utilisateur est déjà pris.
invalidEmailMessage=Adresse e-mail invalide.
missingEmailMessage=Indiquez votre e-mail.
missingUsernameMessage=Indiquez votre nom d’utilisateur.
missingFirstNameMessage=Indiquez votre prénom.
missingLastNameMessage=Indiquez votre nom.
missingPasswordMessage=Indiquez un mot de passe.
invalidPasswordConfirmMessage=Les deux mots de passe ne sont pas identiques.
invalidPasswordMinLengthMessage=Mot de passe trop court : {0} caractères au minimum.
invalidPasswordExistingMessage=Choisissez un mot de passe différent de l’ancien.
notMatchPasswordMessage=Les deux mots de passe ne sont pas identiques.
error-user-attribute-required=Ce champ est obligatoire.
error-invalid-value=Valeur invalide.
error-invalid-email=Adresse e-mail invalide.
emailSentMessage=Si un compte correspond, un e-mail vient d’être envoyé avec un lien.
emailVerifiedMessage=Votre adresse e-mail est confirmée.
accountUpdatedMessage=Votre compte est à jour.
accountPasswordUpdatedMessage=Votre mot de passe a été modifié.
verifyEmailMessage=Confirmez votre adresse e-mail pour activer votre compte.
updatePasswordMessage=Choisissez un nouveau mot de passe.
expiredActionMessage=Ce lien a expiré. Recommencez.
expiredActionTokenNoSessionMessage=Ce lien a expiré.
expiredCodeMessage=Délai dépassé. Connectez-vous à nouveau.
loginTimeout=Délai dépassé. Recommencez la connexion.
cookieNotFoundMessage=Les cookies sont nécessaires pour se connecter. Activez-les puis réessayez.
invalidTotpMessage=Code incorrect.
missingTotpMessage=Indiquez le code de l’application.
```

`messages/messages_ar.properties` :

```properties
# سمة eLearn: نصوص خاصة بالسمة (البادئة elearn) ورسائل Keycloak بصياغة التطبيق.
loginTitle=تسجيل الدخول إلى {0}
locale_fr=Français
locale_ar=العربية
languages=اللغة
elearnFooter=eLearn · دروس الدعم في تونس
elearnRequiredNote=الحقول المميّزة بـ * إلزامية.
elearnChangeAccount=تغيير الحساب
elearnShow=إظهار
elearnHide=إخفاء
elearnLoginTitle=تسجيل الدخول
elearnCreateAccount=إنشاء حساب
elearnRegisterTitle=إنشاء حسابي
elearnRegisterSubmit=إنشاء حسابي
elearnHaveAccount=لديك حساب بالفعل؟
elearnRoleLegend=أنا…
elearnRole.TEACHER=أستاذ(ة)
elearnRole.TEACHER.desc=أنشئ مجموعاتي وأدعو تلاميذي
elearnRole.STUDENT=تلميذ(ة)
elearnRole.STUDENT.desc=أنضمّ إلى مجموعة أستاذي
elearnRole.PARENT=وليّ أمر
elearnRole.PARENT.desc=أتابع أبنائي وأسجّلهم
elearnStudentUnder15=عمرك أقلّ من 15 سنة؟ وليّك هو من ينشئ حسابك.
elearnRoleRequired=اختر ملفّك: أستاذ أو تلميذ أو وليّ أمر.
elearnPasswordHint={0} أحرف على الأقل.
elearnPasswordHintDefault=اختر كلمة مرور لا تستعملها في أيّ مكان آخر.
elearnSendLink=إرسال الرابط
elearnBackToLogin=العودة إلى تسجيل الدخول
elearnNewPasswordTitle=كلمة مرور جديدة
elearnVerifySent=أُرسل بريد إلكتروني إلى
elearnVerifyHelp=افتحه واضغط على الرابط لتفعيل حسابك. تحقّق أيضًا من البريد غير المرغوب فيه.
elearnResendEmail=إعادة إرسال البريد
elearnOtpTitle=رمز التحقّق
elearnOtpDevice=الجهاز
elearnQrAlt=رمز QR يُمسح بتطبيق المصادقة
elearnBackToApp=العودة إلى التطبيق
elearnContinue=متابعة
elearnRestart=البدء من جديد
elearnErrorTitle=حدث خطأ
elearnPageExpiredText=انتهت صلاحية هذه الصفحة. تابع من حيث توقّفت، أو أعد تسجيل الدخول.
profile.attributes.role=الملف

username=اسم المستخدم
usernameOrEmail=البريد الإلكتروني أو اسم المستخدم
email=البريد الإلكتروني
firstName=الاسم
lastName=اللقب
password=كلمة المرور
passwordConfirm=تأكيد كلمة المرور
passwordNew=كلمة المرور الجديدة
rememberMe=البقاء متّصلًا
doForgotPassword=نسيت كلمة المرور؟
noAccount=ليس لديك حساب بعد؟
doLogIn=تسجيل الدخول
doRegister=إنشاء حسابي
doSubmit=تأكيد
doCancel=إلغاء
showPassword=إظهار كلمة المرور
hidePassword=إخفاء كلمة المرور
logoutOtherSessions=تسجيل الخروج من أجهزتي الأخرى
emailForgotTitle=نسيت كلمة المرور
emailInstruction=أدخل بريدك الإلكتروني أو اسم المستخدم: سنرسل إليك رابطًا لاختيار كلمة مرور جديدة.
emailInstructionUsername=أدخل اسم المستخدم: سنرسل إليك رابطًا لاختيار كلمة مرور جديدة.
emailVerifyTitle=تحقّق من بريدك الإلكتروني
pageExpiredTitle=انتهت صلاحية الصفحة
loginTotpTitle=إعداد التحقّق بخطوتين

invalidUserMessage=المعرّف أو كلمة المرور غير صحيحة.
invalidUsernameOrEmailMessage=المعرّف أو البريد الإلكتروني غير صحيح.
accountDisabledMessage=هذا الحساب معطّل. اتصل بدعم eLearn.
accountTemporarilyDisabledMessage=محاولات كثيرة: الحساب مقفل لبضع دقائق. أعد المحاولة لاحقًا.
emailExistsMessage=هذا البريد الإلكتروني مستعمل. سجّل الدخول أو استعمل «نسيت كلمة المرور».
usernameExistsMessage=اسم المستخدم هذا مأخوذ.
invalidEmailMessage=بريد إلكتروني غير صالح.
missingEmailMessage=أدخل بريدك الإلكتروني.
missingUsernameMessage=أدخل اسم المستخدم.
missingFirstNameMessage=أدخل اسمك.
missingLastNameMessage=أدخل لقبك.
missingPasswordMessage=أدخل كلمة مرور.
invalidPasswordConfirmMessage=كلمتا المرور غير متطابقتين.
invalidPasswordMinLengthMessage=كلمة المرور قصيرة جدًا: {0} أحرف على الأقل.
invalidPasswordExistingMessage=اختر كلمة مرور مختلفة عن القديمة.
notMatchPasswordMessage=كلمتا المرور غير متطابقتين.
error-user-attribute-required=هذا الحقل إلزامي.
error-invalid-value=قيمة غير صالحة.
error-invalid-email=بريد إلكتروني غير صالح.
emailSentMessage=إذا كان الحساب موجودًا، فقد أُرسل بريد يحتوي على رابط.
emailVerifiedMessage=تمّ تأكيد بريدك الإلكتروني.
accountUpdatedMessage=تمّ تحديث حسابك.
accountPasswordUpdatedMessage=تمّ تغيير كلمة المرور.
verifyEmailMessage=أكّد بريدك الإلكتروني لتفعيل حسابك.
updatePasswordMessage=اختر كلمة مرور جديدة.
expiredActionMessage=انتهت صلاحية هذا الرابط. أعد المحاولة.
expiredActionTokenNoSessionMessage=انتهت صلاحية هذا الرابط.
expiredCodeMessage=انتهت المهلة. سجّل الدخول من جديد.
loginTimeout=انتهت المهلة. أعد تسجيل الدخول.
cookieNotFoundMessage=ملفات تعريف الارتباط ضرورية لتسجيل الدخول. فعّلها ثم أعد المحاولة.
invalidTotpMessage=رمز غير صحيح.
missingTotpMessage=أدخل رمز التطبيق.
```

- [ ] **Step 9: Feuille de style `resources/css/elearn.css`**

Jetons repris de `elearn-frontend/src/styles.css` (`@theme`) : couleurs, rayons `field/tile/card`, ombres, tailles `h1/body/small/caption`, focus `3px #19779E` décalé de 3 px, boutons pilule (noir = action principale), champs 48 px. Contrastes AA vérifiés sur les couples utilisés (`#68676C` sur blanc 5,6:1 ; `#A8383B` sur `#FDE8E8` 5,2:1 ; `#19779E` sur blanc 4,9:1).

```css
/*
 * Thème de connexion eLearn. Jetons repris de elearn-frontend/src/styles.css (@theme) : garder les deux synchronisés.
 * Utilitaires logiques uniquement (margin-inline, padding-inline, inset-inline, text-align: start) : RTL sans règle dédiée.
 * Police : celles de l'application viennent de Google Fonts (CDN) ; ici, pile système (aucune ressource externe).
 */
:root {
  --font-sans: system-ui, -apple-system, "Segoe UI", Roboto, "Noto Sans", "Noto Sans Arabic", Tahoma, sans-serif;
  --color-paper: #F4F2EE;
  --color-paper-2: #FBFAF7;
  --color-canvas: #ECEAE6;
  --color-surface: #FFFFFF;
  --color-line-strong: #CFCAC1;
  --color-line-soft: #E3DED6;
  --color-line-hover: #A9A39A;
  --color-ink: #202024;
  --color-ink-hover: #38383E;
  --color-ink-2: #4E4D52;
  --color-ink-3: #68676C;
  --color-primary: #19779E;
  --color-primary-strong: #104059;
  --color-primary-soft: #D6EEF8;
  --color-primary-tint: #E7EFF3;
  --color-success-ink: #1F5A3A;
  --color-success-soft: #E3F3E7;
  --color-warning-ink: #6B4E0E;
  --color-warning-tint: #FBF5E4;
  --color-warning-line: #E0CA90;
  --color-danger: #A8383B;
  --color-danger-soft: #FDE8E8;
  --color-brand-dot: #DA6A6C;
  --color-teacher-bg: #D6EEF8; --color-teacher-fg: #104059;
  --color-parent-bg: #FFE2E2;  --color-parent-fg: #6D191C;
  --color-student-bg: #C0ECC9; --color-student-fg: #254A38;
  --text-h1: 26px;
  --text-body: 16px;
  --text-small: 14px;
  --text-caption: 13px;
  --radius-field: 12px;
  --radius-tile: 14px;
  --radius-card: 18px;
  --shadow-card: 0 8px 24px rgb(32 32 36 / .07);
  --shadow-field: inset 0 0 0 1px var(--color-line-strong);
  --ease-soft: cubic-bezier(.2, .8, .2, 1);
}

*, ::before, ::after { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body.el-body {
  margin: 0;
  min-height: 100vh;
  background: var(--color-paper);
  color: var(--color-ink);
  font-family: var(--font-sans);
  font-size: var(--text-body);
  line-height: 1.45;
  -webkit-font-smoothing: antialiased;
}
[lang="ar"] body.el-body { line-height: 1.6; letter-spacing: 0; }
:focus-visible { outline: 3px solid var(--color-primary); outline-offset: 3px; }
p { margin: 0; }
bdi { unicode-bidi: isolate; }

/* Mise en page : carte centrée, pleine largeur sous 480 px */
.el-page {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 16px;
  min-height: 100vh;
  padding-block: 16px 24px;
  padding-inline: 16px;
}
.el-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  width: 100%;
  max-width: 440px;
}
.el-logo {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 22px;
  font-weight: 700;
  line-height: 1;
  color: var(--color-ink);
}
.el-logo__dot { width: 12px; height: 12px; border-radius: 999px; background: var(--color-brand-dot); }
.el-lang { display: flex; gap: 4px; padding: 4px; border-radius: 999px; background: var(--color-canvas); }
.el-lang__link {
  display: inline-flex;
  align-items: center;
  min-height: 44px;
  padding-inline: 14px;
  border-radius: 999px;
  color: var(--color-ink-2);
  font-weight: 600;
  text-decoration: none;
}
.el-lang__link[aria-current="true"] { background: var(--color-surface); color: var(--color-ink); box-shadow: 0 1px 2px rgb(32 32 36 / .12); }
.el-card {
  display: flex;
  flex-direction: column;
  gap: 16px;
  width: 100%;
  max-width: 440px;
  padding: 24px;
  border-radius: var(--radius-card);
  background: var(--color-surface);
  box-shadow: var(--shadow-card);
}
@media (max-width: 479px) {
  .el-page { padding-inline: 0; padding-block-start: 12px; }
  .el-top { padding-inline: 16px; }
  .el-card { border-radius: 0; box-shadow: none; padding: 20px 16px 28px; flex: 1; }
}
.el-title { margin: 0; font-size: var(--text-h1); line-height: 1.15; font-weight: 700; }
.el-footer { color: var(--color-ink-3); font-size: var(--text-caption); text-align: center; }
.el-required-note, .el-muted { color: var(--color-ink-3); font-size: var(--text-small); }
.el-text { color: var(--color-ink-2); }
.el-strong { font-weight: 700; color: var(--color-ink); }
.el-stack { display: flex; flex-direction: column; gap: 16px; }
.el-hero { font-size: 48px; line-height: 1; text-align: center; }
.el-info { padding-block-start: 16px; border-block-start: 1px solid var(--color-line-soft); color: var(--color-ink-2); text-align: center; }
.el-attempted { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; padding: 8px 12px; border-radius: var(--radius-field); background: var(--color-paper); font-weight: 600; }

/* Formulaires */
.el-form { display: flex; flex-direction: column; gap: 18px; }
.el-row { display: grid; grid-template-columns: 1fr; gap: 18px; }
@media (min-width: 420px) { .el-row { grid-template-columns: 1fr 1fr; } }
.el-field { display: flex; flex-direction: column; gap: 6px; min-width: 0; margin: 0; padding: 0; border: 0; }
.el-label { font-size: 15px; font-weight: 600; color: var(--color-ink); padding: 0; }
.el-req { color: var(--color-danger); }
.el-input {
  width: 100%;
  min-height: 48px;
  padding-inline: 14px;
  border: 0;
  border-radius: var(--radius-field);
  background: var(--color-surface);
  box-shadow: var(--shadow-field);
  color: var(--color-ink);
  font: inherit;
  text-align: start;
}
.el-input:hover { box-shadow: inset 0 0 0 1px var(--color-line-hover); }
.el-input:focus { outline: none; box-shadow: inset 0 0 0 2px var(--color-primary); }
.el-input:focus-visible { outline: 3px solid var(--color-primary); outline-offset: 3px; }
.el-input[aria-invalid="true"] { box-shadow: inset 0 0 0 2px var(--color-danger); }
.el-input:disabled { background: var(--color-paper); color: var(--color-ink-3); }
.el-input--code { font-size: 22px; letter-spacing: .2em; text-align: center; }
.el-input-group { position: relative; display: flex; }
.el-input-group .el-input { padding-inline-end: 104px; }
.el-reveal {
  position: absolute;
  inset-block: 2px;
  inset-inline-end: 2px;
  min-width: 44px;
  min-height: 44px;
  padding-inline: 14px;
  border: 0;
  border-radius: 10px;
  background: transparent;
  color: var(--color-primary-strong);
  font: inherit;
  font-size: var(--text-small);
  font-weight: 700;
  cursor: pointer;
}
.el-reveal:hover { background: var(--color-primary-tint); }
.el-hint { color: var(--color-ink-3); font-size: var(--text-caption); }
.el-error { color: var(--color-danger); font-size: var(--text-caption); font-weight: 600; }
.el-options { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; }
.el-check { display: inline-flex; align-items: center; gap: 10px; min-height: 44px; cursor: pointer; }
.el-check input { width: 20px; height: 20px; margin: 0; accent-color: var(--color-primary); }
.el-actions { display: flex; flex-direction: column; gap: 8px; }

/* Choix génériques (gabarits de base : boutons radio / cases du profil) */
.el-choice { display: flex; align-items: center; gap: 10px; min-height: 44px; }
.el-choice__input { width: 20px; height: 20px; margin: 0; accent-color: var(--color-primary); }

/* Liens et boutons : une seule action noire par écran (bouton principal du formulaire) */
.el-link { display: inline-flex; align-items: center; min-height: 44px; color: var(--color-primary); font-weight: 600; text-decoration: underline; text-underline-offset: 3px; }
.el-link-button { min-height: 44px; padding: 0; border: 0; background: none; color: var(--color-primary); font: inherit; font-weight: 600; text-decoration: underline; cursor: pointer; }
.el-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 48px;
  padding-inline: 20px;
  border: 0;
  border-radius: 999px;
  font: inherit;
  font-weight: 700;
  text-decoration: none;
  cursor: pointer;
  transition: background-color .15s var(--ease-soft), box-shadow .15s var(--ease-soft);
}
.el-btn--lg { min-height: 56px; font-size: 17px; }
.el-btn--block { width: 100%; }
.el-btn--primary { background: var(--color-ink); color: #FFFFFF; }
.el-btn--primary:hover { background: var(--color-ink-hover); }
.el-btn--secondary { background: var(--color-surface); color: var(--color-ink); box-shadow: inset 0 0 0 1px var(--color-line-strong); }
.el-btn--secondary:hover { background: var(--color-paper); box-shadow: inset 0 0 0 1px var(--color-line-hover); }
.el-btn:disabled { background: var(--color-line-soft); color: var(--color-ink-3); box-shadow: none; cursor: default; }

/* Messages */
.el-alert { padding: 12px 14px; border-radius: var(--radius-tile); font-weight: 600; }
.el-alert--error { background: var(--color-danger-soft); color: var(--color-danger); }
.el-alert--warning { background: var(--color-warning-tint); color: var(--color-warning-ink); box-shadow: inset 0 0 0 1px var(--color-warning-line); }
.el-alert--success { background: var(--color-success-soft); color: var(--color-success-ink); }
.el-alert--info { background: var(--color-primary-tint); color: var(--color-primary-strong); }

/* Cartes de rôle (inscription) */
.el-roles { margin: 0; padding: 0; border: 0; min-width: 0; display: flex; flex-direction: column; gap: 8px; }
.el-roles__list { display: flex; flex-direction: column; gap: 10px; }
.el-role { position: relative; }
.el-role__input { position: absolute; opacity: 0; width: 1px; height: 1px; margin: 0; }
.el-role__card {
  display: flex;
  align-items: center;
  gap: 14px;
  min-height: 76px;
  padding: 14px 16px;
  border-radius: var(--radius-card);
  background: var(--color-surface);
  box-shadow: inset 0 0 0 1px var(--color-line-soft);
  cursor: pointer;
  text-align: start;
  transition: box-shadow .15s var(--ease-soft);
}
.el-role__card:hover { box-shadow: inset 0 0 0 2px var(--color-line-hover); }
.el-role__input:checked + .el-role__card { box-shadow: inset 0 0 0 2px var(--color-primary); background: var(--color-paper-2); }
.el-role__input:focus-visible + .el-role__card { outline: 3px solid var(--color-primary); outline-offset: 3px; }
.el-role__input[aria-invalid="true"] + .el-role__card { box-shadow: inset 0 0 0 2px var(--color-danger); }
.el-role__icon { display: flex; flex-shrink: 0; align-items: center; justify-content: center; width: 48px; height: 48px; border-radius: var(--radius-tile); }
.el-role__card--teacher .el-role__icon { background: var(--color-teacher-bg); color: var(--color-teacher-fg); }
.el-role__card--parent .el-role__icon { background: var(--color-parent-bg); color: var(--color-parent-fg); }
.el-role__card--student .el-role__icon { background: var(--color-student-bg); color: var(--color-student-fg); }
.el-role__text { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.el-role__title { font-size: 18px; font-weight: 700; }
.el-role__desc { color: var(--color-ink-2); font-size: var(--text-small); }
.el-role__input:checked + .el-role__card .el-role__title::after { content: " ✓"; color: var(--color-primary); }
.el-role__note { margin-block-start: 6px; padding-inline: 4px; color: var(--color-ink-2); font-size: var(--text-caption); }

/* OTP */
.el-steps { margin: 0; padding-inline-start: 20px; display: flex; flex-direction: column; gap: 12px; color: var(--color-ink-2); }
.el-apps { margin: 6px 0 0; padding-inline-start: 18px; }
.el-qr { display: block; margin-block: 8px; border-radius: var(--radius-tile); box-shadow: inset 0 0 0 1px var(--color-line-soft); }
.el-secret { display: inline-block; padding: 8px 12px; border-radius: var(--radius-field); background: var(--color-paper); font-family: ui-monospace, Menlo, Consolas, monospace; font-weight: 700; word-break: break-all; }

/* Groupes d'attributs (gabarits de base) */
.el-group-title { font-weight: 700; }

@media (prefers-reduced-motion: reduce) {
  *, ::before, ::after { animation-duration: .01ms !important; animation-iteration-count: 1 !important; transition-duration: .01ms !important; scroll-behavior: auto !important; }
}
```

- [ ] **Step 10: Scripts locaux et icône**

`resources/js/elearn.js` (module ; importe `./authChecker.js`, servi par le thème `base` via l'héritage des ressources) :

```js
// Comportements communs du thème eLearn (module chargé par template.ftl ; aucun script en ligne, aucune dépendance).
import { startSessionPolling } from "./authChecker.js";

// Connexion faite dans un autre onglet : Keycloak redirige cet onglet (même comportement que le thème de base).
const polling = document.body.dataset.ssoPolling;
if (polling) startSessionPolling(polling);

// Bouton « Afficher / Masquer » des mots de passe : le libellé change, le champ passe de password à text.
document.querySelectorAll("[data-el-reveal]").forEach((button) => {
  const field = document.getElementById(button.getAttribute("aria-controls"));
  if (!field) return;
  button.addEventListener("click", () => {
    const show = field.type === "password";
    field.type = show ? "text" : "password";
    button.textContent = show ? button.dataset.labelHide : button.dataset.labelShow;
  });
});

// Un seul envoi par formulaire (double clic, réseau lent).
document.querySelectorAll("form[data-el-once]").forEach((form) => {
  form.addEventListener("submit", () => {
    form.querySelectorAll("button[type=submit]:not([name=cancel-aia])").forEach((b) => {
      // désactivé après l'envoi : la valeur du bouton cliqué (ex. name="login") part quand même
      setTimeout(() => b.setAttribute("disabled", ""), 0);
    });
  });
});
```

`resources/js/role-preselect.js` :

```js
// Pré-sélection du rôle sur la page d'inscription : l'application ajoute ?role=TEACHER|STUDENT|PARENT à l'URL
// d'autorisation. On coche la carte correspondante seulement si aucune ne l'est déjà (après une erreur de formulaire,
// Keycloak ré-affiche la valeur soumise) ; une valeur inconnue est ignorée. La valeur est gardée pour l'onglet
// (sessionStorage) : changer de langue avant de choisir ne la perd pas.
const KEY = "elearn.kcRole";
const ROLES = ["TEACHER", "STUDENT", "PARENT"];

function wanted() {
  const fromUrl = new URLSearchParams(location.search).get("role");
  try {
    if (fromUrl && ROLES.includes(fromUrl)) sessionStorage.setItem(KEY, fromUrl);
    return fromUrl && ROLES.includes(fromUrl) ? fromUrl : sessionStorage.getItem(KEY);
  } catch {
    return fromUrl;
  }
}

const role = wanted();
const radios = Array.from(document.querySelectorAll('input[type=radio][name="role"]'));
if (role && ROLES.includes(role) && !radios.some((r) => r.checked)) {
  const target = radios.find((r) => r.value === role);
  if (target) target.checked = true;
}
```

`resources/img/favicon.svg` :

```xml
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="8" fill="#202024"/><circle cx="16" cy="16" r="7" fill="#DA6A6C"/></svg>
```

- [ ] **Step 11: Vérifications statiques**

```bash
cd /Users/amine/Desktop/elearn/elearn-infra/keycloak/themes/elearn/login
grep -rn "no_esc" . | grep -v "kcSanitize("            # une seule ligne : le commentaire d'en-tête de template.ftl
grep -rn "http://\|https://" . | grep -v xmlns          # vide : aucune ressource externe
grep -rn "<script" *.ftl                                # 2 lignes : js/elearn.js (template) et js/role-preselect.js (register)
k(){ grep -E '^[A-Za-z]' "$1" | cut -d= -f1 | sort; }; diff <(k messages/messages_fr.properties) <(k messages/messages_ar.properties) && echo "clés identiques"
grep -rhoE 'msg\("[A-Za-z.]+"' *.ftl | sed 's/msg("//;s/"//' | sort -u | while read key; do
  grep -q "^$key=" messages/messages_fr.properties || echo "base : $key"; done
```

Attendu : « clés identiques » ; la dernière commande ne liste que des clés fournies par `base` (`authenticatorCode`, `doTryAnotherWay`, `loginOtpOneTime`, `loginTotp*`) et les préfixes dynamiques `elearnRole.` / `loginTotp.`.

- [ ] **Step 12: Rendu rapide dans un Keycloak jetable (connexion et inscription FR/AR)**

Realm temporaire (copie du realm de dev avec `loginTheme = elearn`, hors dépôt), thème du dépôt monté en lecture seule, port 18180. Le Keycloak de dev (`elearn-keycloak-1`, port 8180) n'est pas touché.

```bash
T="${TMPDIR:-/tmp}/kc-arrivee" && mkdir -p "$T/import" && cd /Users/amine/Desktop/elearn/elearn-infra
python3 -c "import json,sys;r=json.load(open(sys.argv[1]));r['loginTheme']='elearn';r['verifyEmail']=False;r['smtpServer']={};json.dump(r,open(sys.argv[2],'w'),ensure_ascii=False)" keycloak/realm/elearn-realm.json "$T/import/elearn-realm.json"
docker run -d --rm --name kc-arrivee -p 18180:8080 -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
  -v "$T/import:/opt/keycloak/data/import:ro" -v "$PWD/keycloak/themes:/opt/keycloak/themes:ro" \
  quay.io/keycloak/keycloak:26.0 start-dev --import-realm
until curl -sf -o /dev/null http://localhost:18180/realms/elearn/.well-known/openid-configuration; do sleep 2; done
P='client_id=elearn-frontend&redirect_uri=http%3A%2F%2Flocalhost%3A4200%2F&response_type=code&scope=openid&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256'
for lang in fr ar; do
  curl -s "http://localhost:18180/realms/elearn/protocol/openid-connect/auth?$P&ui_locales=$lang" -o "$T/login-$lang.html" -w "login $lang %{http_code}\n"
  curl -s "http://localhost:18180/realms/elearn/protocol/openid-connect/registrations?$P&ui_locales=$lang&role=TEACHER" -o "$T/register-$lang.html" -w "register $lang %{http_code}\n"
done
grep -o '<html[^>]*>' "$T/login-ar.html"; grep -c 'el-card' "$T/register-fr.html"
docker logs kc-arrivee 2>&1 | grep -ci freemarker
docker stop kc-arrivee
```

Attendu : quatre `200` ; `<html lang="ar" dir="rtl">` ; `el-card` présent ; 0 erreur FreeMarker dans les journaux. Les cartes de rôle n'apparaissent qu'après la tâche 2 (attribut `role` du profil utilisateur). Ouvrir `"$T"/login-ar.html` n'est pas représentatif (CSS servie par Keycloak) : le rendu visuel se contrôle à la tâche 6.

- [ ] **Step 13: Commit**

```bash
git -C /Users/amine/Desktop/elearn/elearn-infra add keycloak/themes/elearn
git -C /Users/amine/Desktop/elearn/elearn-infra commit -m "feat(keycloak): thème de connexion elearn (connexion, inscription, mot de passe, OTP) en FR/AR" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Task 2: Infra — realm (profil `role`, mapper `desired_role`, thème, Home URL), montages dev/prod, `make-realm.py`, docs, vérification dans un Keycloak jetable

**Files:**
- Modify: `elearn-infra/keycloak/realm/elearn-realm.json`
- Modify: `elearn-infra/docker-compose.yml`, `elearn-infra/prod/docker-compose.prod.yml`
- Modify: `elearn-infra/prod/make-realm.py`
- Modify: `elearn-infra/README.md`, `elearn-infra/docs/DEPLOIEMENT-PRODUCTION.md`, `elearn-infra/docs/SERVEUR-TEST-WINDOWS.md`

**Interfaces:**
- Consumes : thème `elearn` (tâche 1), clés `elearnRole.*` et `profile.attributes.role`.
- Produces :
  - realm : `"loginTheme": "elearn"` ; client `elearn-frontend` : `"baseUrl": "http://localhost:4200/"` et mapper `desired_role` (`oidc-usermodel-attribute-mapper`, `user.attribute = role`, `claim.name = desired_role`, `jsonType.label = String`, ID token, jeton d'accès, userinfo, introspection) ;
  - profil utilisateur : attribut **`role`** ∈ {`TEACHER`, `STUDENT`, `PARENT`}, `required.roles = ["user"]`, `permissions.view = permissions.edit = ["admin","user"]` (écart 1) ;
  - **claim JWT `desired_role`** (chaîne, absent pour un compte sans attribut) consommé par la tâche 4 ;
  - URL d'inscription `…/realms/elearn/protocol/openid-connect/registrations?…&role=<RÔLE>` (consommée par la tâche 4) ;
  - montage `./keycloak/themes:/opt/keycloak/themes:ro` (dev) et `../keycloak/themes:/opt/keycloak/themes:ro` (prod).

- [ ] **Step 1: Pré-requis — état du dépôt**

```bash
git -C /Users/amine/Desktop/elearn/elearn-infra status --short
```

Au moment de la rédaction : ` M prod/.env.example`, ` M prod/make-realm.py` (mode Mailpit) et `?? prod/docker-compose.mailpit.yml`, travail non commité d'une autre personne. Le diff de l'étape 6 s'applique **sur** cette version de travail de `make-realm.py`. **Si `prod/make-realm.py` est encore modifié et non commité au démarrage de la tâche : ne pas le commiter avec cette tâche** ; s'arrêter et demander au contrôleur (le travail Mailpit doit être commité d'abord, par son auteur). Ne jamais toucher `prod/.env.example` ni `prod/docker-compose.mailpit.yml`.

- [ ] **Step 2: Realm de dev**

Appliquer ce diff à `elearn-infra/keycloak/realm/elearn-realm.json` (la chaîne `kc.user.profile.config` est la configuration du profil sérialisée en JSON, à recopier exactement) :

```diff
--- a/keycloak/realm/elearn-realm.json
+++ b/keycloak/realm/elearn-realm.json
@@ -3,6 +3,7 @@
   "enabled": true,
   "sslRequired": "none",
   "displayName": "eLearn",
+  "loginTheme": "elearn",
   "registrationAllowed": true,
   "registrationEmailAsUsername": false,
   "loginWithEmailAllowed": true,
@@ -86,10 +87,30 @@
       "directAccessGrantsEnabled": false,
       "redirectUris": ["http://localhost:4200/*"],
       "webOrigins": ["http://localhost:4200"],
+      "baseUrl": "http://localhost:4200/",
       "attributes": {
         "pkce.code.challenge.method": "S256",
         "post.logout.redirect.uris": "http://localhost:4200/*"
-      }
+      },
+      "protocolMappers": [
+        {
+          "name": "desired_role",
+          "protocol": "openid-connect",
+          "protocolMapper": "oidc-usermodel-attribute-mapper",
+          "consentRequired": false,
+          "config": {
+            "user.attribute": "role",
+            "claim.name": "desired_role",
+            "jsonType.label": "String",
+            "multivalued": "false",
+            "aggregate.attrs": "false",
+            "id.token.claim": "true",
+            "access.token.claim": "true",
+            "userinfo.token.claim": "true",
+            "introspection.token.claim": "true"
+          }
+        }
+      ]
     },
     {
       "clientId": "elearn-backend",
@@ -102,6 +123,19 @@
       "serviceAccountsEnabled": true
     }
   ],
+  "components": {
+    "org.keycloak.userprofile.UserProfileProvider": [
+      {
+        "providerId": "declarative-user-profile",
+        "subComponents": {},
+        "config": {
+          "kc.user.profile.config": [
+            "{\"attributes\": [{\"name\": \"username\", \"displayName\": \"${username}\", \"permissions\": {\"view\": [\"admin\", \"user\"], \"edit\": [\"admin\", \"user\"]}, \"validations\": {\"length\": {\"min\": 3, \"max\": 255}, \"username-prohibited-characters\": {}, \"up-username-not-idn-homograph\": {}}}, {\"name\": \"email\", \"displayName\": \"${email}\", \"required\": {\"roles\": [\"user\"]}, \"permissions\": {\"view\": [\"admin\", \"user\"], \"edit\": [\"admin\", \"user\"]}, \"validations\": {\"email\": {}, \"length\": {\"max\": 255}}}, {\"name\": \"firstName\", \"displayName\": \"${firstName}\", \"required\": {\"roles\": [\"user\"]}, \"permissions\": {\"view\": [\"admin\", \"user\"], \"edit\": [\"admin\", \"user\"]}, \"validations\": {\"length\": {\"max\": 255}, \"person-name-prohibited-characters\": {}}}, {\"name\": \"lastName\", \"displayName\": \"${lastName}\", \"required\": {\"roles\": [\"user\"]}, \"permissions\": {\"view\": [\"admin\", \"user\"], \"edit\": [\"admin\", \"user\"]}, \"validations\": {\"length\": {\"max\": 255}, \"person-name-prohibited-characters\": {}}}, {\"name\": \"role\", \"displayName\": \"${profile.attributes.role}\", \"required\": {\"roles\": [\"user\"]}, \"permissions\": {\"view\": [\"admin\", \"user\"], \"edit\": [\"admin\", \"user\"]}, \"validations\": {\"options\": {\"options\": [\"TEACHER\", \"STUDENT\", \"PARENT\"]}}, \"annotations\": {\"inputType\": \"select-radiobuttons\", \"inputOptionLabelsI18nPrefix\": \"elearnRole\"}, \"multivalued\": false}], \"groups\": [{\"name\": \"user-metadata\", \"displayHeader\": \"User metadata\", \"displayDescription\": \"Attributes, which refer to user metadata\"}]}"
+          ]
+        }
+      }
+    ]
+  },
   "users": [
     {
       "username": "service-account-elearn-backend",
```

Configuration du profil utilisateur (lisible) — c'est exactement le contenu de la chaîne ci-dessus :

```json
{
  "attributes": [
    {
      "name": "username",
      "displayName": "${username}",
      "permissions": {
        "view": [
          "admin",
          "user"
        ],
        "edit": [
          "admin",
          "user"
        ]
      },
      "validations": {
        "length": {
          "min": 3,
          "max": 255
        },
        "username-prohibited-characters": {},
        "up-username-not-idn-homograph": {}
      }
    },
    {
      "name": "email",
      "displayName": "${email}",
      "required": {
        "roles": [
          "user"
        ]
      },
      "permissions": {
        "view": [
          "admin",
          "user"
        ],
        "edit": [
          "admin",
          "user"
        ]
      },
      "validations": {
        "email": {},
        "length": {
          "max": 255
        }
      }
    },
    {
      "name": "firstName",
      "displayName": "${firstName}",
      "required": {
        "roles": [
          "user"
        ]
      },
      "permissions": {
        "view": [
          "admin",
          "user"
        ],
        "edit": [
          "admin",
          "user"
        ]
      },
      "validations": {
        "length": {
          "max": 255
        },
        "person-name-prohibited-characters": {}
      }
    },
    {
      "name": "lastName",
      "displayName": "${lastName}",
      "required": {
        "roles": [
          "user"
        ]
      },
      "permissions": {
        "view": [
          "admin",
          "user"
        ],
        "edit": [
          "admin",
          "user"
        ]
      },
      "validations": {
        "length": {
          "max": 255
        },
        "person-name-prohibited-characters": {}
      }
    },
    {
      "name": "role",
      "displayName": "${profile.attributes.role}",
      "required": {
        "roles": [
          "user"
        ]
      },
      "permissions": {
        "view": [
          "admin",
          "user"
        ],
        "edit": [
          "admin",
          "user"
        ]
      },
      "validations": {
        "options": {
          "options": [
            "TEACHER",
            "STUDENT",
            "PARENT"
          ]
        }
      },
      "annotations": {
        "inputType": "select-radiobuttons",
        "inputOptionLabelsI18nPrefix": "elearnRole"
      },
      "multivalued": false
    }
  ],
  "groups": [
    {
      "name": "user-metadata",
      "displayHeader": "User metadata",
      "displayDescription": "Attributes, which refer to user metadata"
    }
  ]
}
```

- [ ] **Step 3: Validation du JSON**

```bash
cd /Users/amine/Desktop/elearn/elearn-infra
python3 -m json.tool keycloak/realm/elearn-realm.json > /dev/null && echo "realm OK"
python3 - <<'EOF'
import json
r = json.load(open("keycloak/realm/elearn-realm.json"))
up = json.loads(r["components"]["org.keycloak.userprofile.UserProfileProvider"][0]["config"]["kc.user.profile.config"][0])
role = next(a for a in up["attributes"] if a["name"] == "role")
front = next(c for c in r["clients"] if c["clientId"] == "elearn-frontend")
print(r["loginTheme"], front["baseUrl"], [m["name"] for m in front["protocolMappers"]], role["permissions"]["edit"], role["validations"]["options"]["options"])
EOF
```

Attendu : `realm OK` puis `elearn http://localhost:4200/ ['desired_role'] ['admin', 'user'] ['TEACHER', 'STUDENT', 'PARENT']`.

- [ ] **Step 4: Montage du thème en dev**

```diff
--- a/docker-compose.yml
+++ b/docker-compose.yml
@@ -34,6 +34,7 @@
       - "8180:8180"
     volumes:
       - ./keycloak/realm:/opt/keycloak/data/import:ro
+      - ./keycloak/themes:/opt/keycloak/themes:ro   # thème de connexion « elearn » (cache désactivé par start-dev)
     depends_on:
       postgres:
         condition: service_healthy
```

Contrôle sans toucher aux conteneurs : `cd /Users/amine/Desktop/elearn/elearn-infra && docker compose config -q && echo "compose OK"`. **Ne pas lancer `docker compose up`** : le conteneur Keycloak existant serait recréé (accord de l'utilisateur requis, tâche 6).

- [ ] **Step 5: Montage du thème en prod**

```diff
--- a/prod/docker-compose.prod.yml
+++ b/prod/docker-compose.prod.yml
@@ -56,6 +56,7 @@
       KC_HEALTH_ENABLED: "true"
     volumes:
       - ./realm:/opt/keycloak/data/import:ro   # généré par make-realm.py ; importé seulement si le realm n'existe pas
+      - ../keycloak/themes:/opt/keycloak/themes:ro   # thème de connexion « elearn » (pages de connexion et d'inscription)
     depends_on:
       postgres:
         condition: service_healthy
```

- [ ] **Step 6: `make-realm.py`**

Le thème, les langues, le profil et le mapper sont repris du realm de dev (le script part de sa copie) ; on règle la *Home URL* de prod et on contrôle leur présence :

```diff
--- a/prod/make-realm.py
+++ b/prod/make-realm.py
@@ -61,6 +61,7 @@
         if client.get("clientId") == "elearn-frontend":
             client["redirectUris"] = [app + "/*"]
             client["webOrigins"] = [app]
+            client["baseUrl"] = app + "/"   # bouton « Retour à l'application » des pages du thème
             client.setdefault("attributes", {})["post.logout.redirect.uris"] = app + "/*"
             found.add("elearn-frontend")
         elif client.get("clientId") == "elearn-backend":
@@ -69,6 +70,18 @@
     if found != {"elearn-frontend", "elearn-backend"}:
         sys.exit("Clients attendus introuvables dans le realm source : " + str(found))
 
+    # Thème, langues, profil utilisateur « role » et mapper desired_role sont repris tels quels du realm de dev.
+    front = next(c for c in realm["clients"] if c.get("clientId") == "elearn-frontend")
+    checks = {
+        "loginTheme=elearn": realm.get("loginTheme") == "elearn",
+        "langues fr/ar": realm.get("internationalizationEnabled") and set(realm.get("supportedLocales", [])) == {"fr", "ar"},
+        "profil utilisateur (attribut role)": "org.keycloak.userprofile.UserProfileProvider" in realm.get("components", {}),
+        "mapper desired_role": any(m.get("name") == "desired_role" for m in front.get("protocolMappers", [])),
+    }
+    missing_parts = [name for name, ok in checks.items() if not ok]
+    if missing_parts:
+        sys.exit("Realm source incomplet : " + ", ".join(missing_parts))
+
     # Action OTP disponible (Keycloak n'active que les actions listées dans le realm importé).
     actions_list = realm.setdefault("requiredActions", [])
     if not any(a.get("alias") == "CONFIGURE_TOTP" for a in actions_list):
```

Essai dans une copie temporaire (aucun fichier créé dans le dépôt) :

```bash
T="${TMPDIR:-/tmp}/make-realm-test" && rm -rf "$T" && mkdir -p "$T" && cp -R /Users/amine/Desktop/elearn/elearn-infra/prod /Users/amine/Desktop/elearn/elearn-infra/keycloak "$T"/
printf 'DOMAIN=exemple.tn\nKEYCLOAK_BACKEND_SECRET=x\nSMTP_HOST=h\nSMTP_PORT=587\nSMTP_USERNAME=u\nSMTP_PASSWORD=p\nMAIL_FROM=a@b.c\n' > "$T/prod/.env"
(cd "$T/prod" && python3 make-realm.py) && python3 -c "import json,sys;r=json.load(open(sys.argv[1]));f=[c for c in r['clients'] if c['clientId']=='elearn-frontend'][0];print(r['loginTheme'],f['baseUrl'],[m['name'] for m in f['protocolMappers']])" "$T/prod/realm/elearn-realm.json"
rm -rf "$T"
```

Attendu : `Realm de production écrit : …` puis `elearn https://app.exemple.tn/ ['desired_role']`.

- [ ] **Step 7: Documentation**

`README.md` (thème, realm, procédure pour l'instance déjà lancée, spec §7) :

```diff
--- a/README.md
+++ b/README.md
@@ -19,6 +19,35 @@
 
 Réinitialiser complètement (realm réimporté) : `docker compose down -v && docker compose up -d`.
 
+## Thème de connexion « elearn »
+Les pages Keycloak (connexion, inscription avec choix du rôle, mot de passe oublié, vérification d'e-mail, OTP, erreurs)
+sont dans `keycloak/themes/elearn/login/` : gabarits FreeMarker dérivés du thème `base`, `resources/css/elearn.css`
+(jetons repris de `elearn-frontend/src/styles.css`), textes FR/AR dans `messages/`. Le dossier est monté dans le
+conteneur (`/opt/keycloak/themes`) ; en dev, `start-dev` désactive le cache : recharger la page suffit.
+
+Le realm (`keycloak/realm/elearn-realm.json`) déclare `loginTheme: elearn`, le profil utilisateur (attribut `role` :
+TEACHER, STUDENT ou PARENT, demandé à l'inscription, jamais aux comptes créés par l'API admin) et le mapper
+`desired_role` du client `elearn-frontend` (claim de l'ID token et du jeton d'accès, simple pré-sélection : le rôle réel
+est attribué par le backend à l'onboarding).
+
+**Instance déjà lancée** (le realm n'est importé qu'à la création de la base) — au choix :
+1. *Réinitialisation* (efface les comptes de dev ; demander l'accord avant) : `docker compose down -v && docker compose up -d`.
+2. *Réglages à la main* :
+   - monter le thème : `docker compose up -d keycloak` recrée le conteneur avec le nouveau volume (accord nécessaire :
+     Keycloak redémarre) ;
+   - console http://localhost:8180/admin → realm **elearn** → *Realm settings* → *Themes* → *Login theme* : `elearn` ;
+   - *Realm settings* → *User profile* → *Create attribute* : *Attribute [Name]* `role`, *Display name*
+     `${profile.attributes.role}`, *Required field* activé avec *Required for* = *Only users* et *Required when* =
+     *Always*, *Who can edit* et *Who can view* : *User* et *Admin*, validateur `options` (`TEACHER`, `STUDENT`,
+     `PARENT`), annotations `inputType` = `select-radiobuttons` et `inputOptionLabelsI18nPrefix` = `elearnRole` ;
+   - *Clients* → `elearn-frontend` → *Settings* → *Home URL* : `http://localhost:4200/` ;
+   - *Clients* → `elearn-frontend` → *Client scopes* → `elearn-frontend-dedicated` → *Configure a new mapper* →
+     *User Attribute* : nom `desired_role`, *User Attribute* `role`, *Token Claim Name* `desired_role`, type `String`,
+     ID token, access token et userinfo activés.
+
+Les comptes existants n'ont pas d'attribut `role` : ils ne sont pas bloqués (l'action « Verify Profile » est désactivée)
+et l'application leur propose l'écran de choix du rôle.
+
 Les specs et plans sont dans `docs/superpowers/`.
 
 ## Lancer toute la plateforme
```

`docs/DEPLOIEMENT-PRODUCTION.md` :

```diff
--- a/docs/DEPLOIEMENT-PRODUCTION.md
+++ b/docs/DEPLOIEMENT-PRODUCTION.md
@@ -444,6 +444,17 @@
 
 `verifyEmail: true` et les actions `VERIFY_EMAIL` / `UPDATE_PASSWORD` sont déjà en place dans le realm.
 
+`make-realm.py` reprend aussi du realm de dev le thème de connexion (`loginTheme: elearn`), les langues FR/AR, le profil
+utilisateur (attribut `role` demandé à l'inscription) et le mapper `desired_role` ; il règle la *Home URL* du client
+`elearn-frontend` sur `https://app.exemple.tn/` (bouton « Retour à l'application » des pages Keycloak) et s'arrête si
+l'un de ces éléments manque dans le realm source.
+
+**Thème de connexion.** `docker-compose.prod.yml` monte `../keycloak/themes` dans `/opt/keycloak/themes` (lecture
+seule) : les dépôts doivent garder leur disposition (`elearn-infra/keycloak/themes/elearn`). En production, Keycloak met
+le thème en cache : après une mise à jour du thème, `docker compose -f docker-compose.prod.yml --env-file .env up -d
+--force-recreate keycloak`. Realm de production déjà créé avant ce thème : appliquer les réglages « à la main » du
+`README.md` d'`elearn-infra` (thème, attribut `role`, mapper, Home URL) dans `https://auth.exemple.tn/admin`.
+
 ### 8.2 Premier démarrage
 
 Le realm n'est importé **qu'au premier démarrage** (s'il n'existe pas déjà dans la base). Toute modification ultérieure se fait dans la console : `https://auth.exemple.tn/admin` (utilisateur `admin`, mot de passe `KC_BOOTSTRAP_ADMIN_PASSWORD`).
```

`docs/SERVEUR-TEST-WINDOWS.md` :

```diff
--- a/docs/SERVEUR-TEST-WINDOWS.md
+++ b/docs/SERVEUR-TEST-WINDOWS.md
@@ -150,6 +150,10 @@
 
 Résultat attendu : `Realm de production écrit : /infra/prod/realm/elearn-realm.json`.
 
+Le thème de connexion eLearn (`elearn-infra\keycloak\themes\elearn`) est monté par `docker-compose.prod.yml` : garder
+les trois dossiers côte à côte (§4) suffit. Avec le moteur Hyper-V de Docker Desktop (pas WSL 2), vérifier que
+`C:\elearn` est partagé (Settings → Resources → File sharing), sinon Keycloak affiche le thème par défaut.
+
 ---
 
 ## 7. Lancer
```

- [ ] **Step 8: Contrôles de sécurité du thème (Review Focus 3)**

```bash
cd /Users/amine/Desktop/elearn/elearn-infra/keycloak/themes/elearn/login
grep -rn "no_esc" . | grep -v "kcSanitize("     # seulement le commentaire de template.ftl
grep -rn "http://\|https://" . | grep -v xmlns   # vide
grep -rn "onclick\|onsubmit\|javascript:" .      # vide (aucun script en ligne)
```

- [ ] **Step 9: Vérification complète dans un Keycloak jetable (Review Focus 1, 2, 3)**

Realm du dépôt avec seulement `verifyEmail` coupé et SMTP vidé (pour obtenir un jeton juste après l'inscription), thème du dépôt monté, port 18180.

```bash
T="${TMPDIR:-/tmp}/kc-arrivee" && rm -rf "$T" && mkdir -p "$T/import" && cd /Users/amine/Desktop/elearn/elearn-infra
python3 -c "import json,sys;r=json.load(open(sys.argv[1]));r['verifyEmail']=False;r['smtpServer']={};json.dump(r,open(sys.argv[2],'w'),ensure_ascii=False)" keycloak/realm/elearn-realm.json "$T/import/elearn-realm.json"
docker run -d --rm --name kc-arrivee -p 18180:8080 -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
  -v "$T/import:/opt/keycloak/data/import:ro" -v "$PWD/keycloak/themes:/opt/keycloak/themes:ro" \
  quay.io/keycloak/keycloak:26.0 start-dev --import-realm
until curl -sf -o /dev/null http://localhost:18180/realms/elearn/.well-known/openid-configuration; do sleep 2; done
K=http://localhost:18180
P='client_id=elearn-frontend&redirect_uri=http%3A%2F%2Flocalhost%3A4200%2F&response_type=code&scope=openid&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256'
act(){ grep -o 'action="[^"]*login-actions/[^"]*"' "$1" | head -1 | sed 's/action="//;s/"$//;s/&amp;/\&/g'; }

# 1. pages FR / AR (captures conservées dans $T pour la tâche 6)
for lang in fr ar; do
  curl -s "$K/realms/elearn/protocol/openid-connect/auth?$P&ui_locales=$lang" -o "$T/login-$lang.html" -w "login $lang %{http_code}\n"
  curl -s "$K/realms/elearn/protocol/openid-connect/registrations?$P&ui_locales=$lang&role=PARENT" -o "$T/register-$lang.html" -w "register $lang %{http_code} %{num_redirects}\n"
done
grep -c 'class="el-role__input"' "$T/register-fr.html"                                   # 3 cartes
grep -o 'lang="ar" dir="rtl"' "$T/register-ar.html"

# 2. rôle forgé + injection (même session)
rm -f "$T/jar"; curl -s -c "$T/jar" -b "$T/jar" "$K/realms/elearn/protocol/openid-connect/registrations?$P&ui_locales=fr" -o "$T/r.html"
curl -s -c "$T/jar" -b "$T/jar" -o "$T/forged.html" --data-urlencode username=xss1 --data-urlencode email=xss1@test.tn \
  --data-urlencode 'firstName="><script>alert(1)</script>' --data-urlencode lastName=Ben --data-urlencode password=abcdef1 \
  --data-urlencode password-confirm=zzz --data-urlencode role=PLATFORM_ADMIN "$(act "$T/r.html")"
grep -o 'id="input-error-role"[^<]*>[^<]*' "$T/forged.html"                              # « Choisissez votre profil … »
grep -o 'value="&quot;&gt;&lt;script&gt;[^"]*"' "$T/forged.html"; grep -c '<script>alert' "$T/forged.html"   # échappé ; 0

# 3. inscription réussie → claim desired_role
curl -s -c "$T/jar" -b "$T/jar" -o /dev/null -w '%{redirect_url}\n' --data-urlencode username=prof1 --data-urlencode email=prof1@test.tn \
  --data-urlencode firstName=Ali --data-urlencode lastName=Ben --data-urlencode password=abcdef1 --data-urlencode password-confirm=abcdef1 \
  --data-urlencode role=TEACHER "$(act "$T/forged.html")" > "$T/redirect.txt"
CODE=$(sed -n 's/.*code=\([^& ]*\).*/\1/p' "$T/redirect.txt")
curl -s -d grant_type=authorization_code -d client_id=elearn-frontend -d code="$CODE" -d redirect_uri=http://localhost:4200/ \
  -d code_verifier=dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk "$K/realms/elearn/protocol/openid-connect/token" \
  | python3 -c "import sys,json,base64;t=json.load(sys.stdin)
for k in ('access_token','id_token'):
  p=t[k].split('.')[1];p+='='*(-len(p)%4);print(k,json.loads(base64.urlsafe_b64decode(p)).get('desired_role'))"

# 4. compte enfant (API admin, sans e-mail ni role) puis connexion ; 5. admin plateforme importé
A=$(curl -s -d grant_type=password -d client_id=admin-cli -d username=admin -d password=admin "$K/realms/master/protocol/openid-connect/token" | python3 -c 'import sys,json;print(json.load(sys.stdin)["access_token"])')
curl -s -o /dev/null -w 'enfant %{http_code}\n' -X POST -H "Authorization: Bearer $A" -H 'Content-Type: application/json' \
  -d '{"username":"enfant1","firstName":"Sami","enabled":true,"credentials":[{"type":"password","value":"abc123","temporary":false}]}' "$K/admin/realms/elearn/users"
for who in "enfant1 abc123" "admin Admin123!"; do set -- $who
  rm -f "$T/jar2"; curl -s -c "$T/jar2" -b "$T/jar2" "$K/realms/elearn/protocol/openid-connect/auth?$P" -o "$T/l.html"
  curl -s -c "$T/jar2" -b "$T/jar2" -o /dev/null -w "connexion $1 %{http_code} %{redirect_url}\n" --data-urlencode username="$1" --data-urlencode password="$2" "$(act "$T/l.html")" | cut -c1-60
done
docker logs kc-arrivee 2>&1 | grep -ci freemarker
docker stop kc-arrivee
```

Attendu :
- `login fr 200`, `register fr 200 0`, idem `ar` (inscription servie directement à l'URL `/registrations`, aucune redirection) ; 3 cartes ; `lang="ar" dir="rtl"` ;
- rôle forgé : message « Choisissez votre profil : prof, élève ou parent. » ; prénom ré-affiché échappé ; `0` balise `<script>alert` ;
- `access_token TEACHER` et `id_token TEACHER` ;
- `enfant 201`, `connexion enfant1 302 http://localhost:4200/?session_state=…`, `connexion admin 302 http://localhost:4200/?…` (aucune page « Mettre à jour le profil ») ;
- `0` erreur FreeMarker.

- [ ] **Step 10: Commit**

Seulement si l'étape 1 n'a signalé aucune modification étrangère dans `prod/make-realm.py` :

```bash
git -C /Users/amine/Desktop/elearn/elearn-infra add keycloak/realm/elearn-realm.json docker-compose.yml prod/docker-compose.prod.yml prod/make-realm.py README.md docs/DEPLOIEMENT-PRODUCTION.md docs/SERVEUR-TEST-WINDOWS.md
git -C /Users/amine/Desktop/elearn/elearn-infra commit -m "feat(keycloak): realm avec thème elearn, attribut role et claim desired_role ; montage du thème en dev et en prod" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

# Livraison A2 : backend

## Task 3: Backend — V18, onboarding validé, `PUT /api/me/teacher-profile` et `/parent-profile`, `GET /api/me` (`avatarUrl`, `profileCompletion`), règle d'accès photo, OpenAPI et types frontend

**Files:**
- Create: `elearn-backend/src/main/resources/db/migration/V18__identity_avatar.sql`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/AvatarFiles.java`, `GroupFacts.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/internal/PhoneNumbers.java`, `ProfileService.java`
- Create: `elearn-backend/src/main/java/tn/elearn/identity/web/UpdateTeacherProfileRequest.java`, `UpdateParentProfileRequest.java`, `ProfileCompletion.java`
- Create: `elearn-backend/src/main/java/tn/elearn/files/internal/FilesAvatarFiles.java`, `AvatarFileAccess.java`
- Create: `elearn-backend/src/main/java/tn/elearn/groups/internal/GroupsGroupFacts.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/internal/AppUser.java`, `AppUserRepository.java`, `TeacherProfile.java`, `ParentProfile.java`, `OnboardingService.java`, `MeService.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/UserDirectory.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/identity/web/OnboardingRequest.java`, `MeResponse.java`, `MeController.java`
- Modify: `elearn-backend/src/main/java/tn/elearn/groups/internal/MembershipRepository.java`
- Modify (régénérés): `elearn-backend/openapi/openapi.json`, `elearn-frontend/api/openapi.json`, `elearn-frontend/src/app/core/api/schema.d.ts`
- Modify: `elearn-frontend/src/app/core/api/api.types.ts`

**Interfaces:**
- Consumes (existant) :
  - `CurrentUserProvider.get() : CurrentUser`, `CurrentUser.id()`, `CurrentUser.hasRole(Role)`, `CurrentUser.requireRole(Role)`, `CurrentUser.roles()` ;
  - `ParentLinks.activeChildrenOf(String) : List<String>` ; `AgePolicy` (inchangé) ; `KeycloakAdminGateway.assignRealmRole` (inchangé) ;
  - `StoredFileRepository.findById(UUID)`, `StoredFileEntity.getOwnerId/getStatus/getContentType/getSizeBytes/getObjectKey`, `FileStorage.presignedInline(String key, String contentType, Duration ttl)`, `UploadService.INLINE_TTL` (2 h, visibilité paquet) ;
  - `GroupRepository.countByTeacherIdAndArchivedFalse(String)` ;
  - `BusinessException(ErrorCode, String detail, Map<String,Object> properties)`.
- Produces :
  - SQL : `app_user.avatar_file_id uuid null` + index partiel `idx_app_user_avatar` ;
  - ports publics d'identity :
    - `interface AvatarFiles { long MAX_AVATAR_BYTES = 5 Mo; void requireAvatar(UUID fileId, String ownerId); Optional<String> readUrl(UUID fileId); }` ;
    - `interface GroupFacts { boolean ownsActiveGroup(String teacherId); boolean isActiveMemberOfAnyGroup(String studentId); }` ;
  - `UserDirectory.isAvatarFile(UUID) : boolean` ; `AppUser.getAvatarFileId()`, `AppUser.changeAvatar(UUID)` ; `AppUserRepository.existsByAvatarFileId(UUID)` ; `TeacherProfile.changeBio/changeSubjects/changeLevels/changeCity` ; `ParentProfile.changePhone` ; `MembershipRepository.existsByStudentIdAndStatus(String, MembershipStatus)` ;
  - `ProfileService.updateTeacher(CurrentUser, UpdateTeacherProfileRequest)`, `ProfileService.updateParent(CurrentUser, UpdateParentProfileRequest)` ;
  - DTO :
    - `OnboardingRequest(role, subjects?, levels?: SchoolLevel[], city?, bio? ≤ 500, phone?, schoolLevel?, birthYear?)` ;
    - `UpdateTeacherProfileRequest(bio? ≤ 500, avatarFileId?: UUID, subjects?, levels?: SchoolLevel[], city?)` ;
    - `UpdateParentProfileRequest(phone?)` ;
    - `ProfileCompletion(complete: boolean, missing: string[])` — valeurs : `bio`, `avatar`, `group` (prof), `child` (parent), `group` (élève) ;
    - `MeResponse(id, displayName, email?, locale, roles, studentSchoolLevel?, studentBirthYear?, managedByParent, avatarUrl?, profileCompletion)` ;
  - endpoints (operationId = nom de méthode) :

    | Méthode | Chemin | operationId | Corps | Réponse |
    |---|---|---|---|---|
    | `POST` | `/api/me/onboarding` | `onboard` (existant) | `OnboardingRequest` | `MeResponse` |
    | `GET` | `/api/me` | `getMe` (existant) | — | `MeResponse` |
    | `PUT` | `/api/me/teacher-profile` | `updateTeacherProfile` | `UpdateTeacherProfileRequest` | `MeResponse` |
    | `PUT` | `/api/me/parent-profile` | `updateParentProfile` | `UpdateParentProfileRequest` | `MeResponse` |

  - alias TypeScript (tâches 4 et 5) : `ProfileCompletion`, `UpdateTeacherProfileRequest`, `UpdateParentProfileRequest` ; `Me` gagne `avatarUrl: string | null` et `profileCompletion`.

- [ ] **Step 1: Migration V18**

Créer `src/main/resources/db/migration/V18__identity_avatar.sql` :

```sql
-- Photo de profil (prof) : identifiant d'un fichier READY du module files (image JPEG / PNG / WebP de 5 Mo au plus),
-- sans clé étrangère (table d'un autre module). L'index sert la règle d'accès (« ce fichier est-il une photo de profil ? »).
alter table app_user add column avatar_file_id uuid;

create index idx_app_user_avatar on app_user (avatar_file_id) where avatar_file_id is not null;
```

- [ ] **Step 2: Ports d'identity**

`src/main/java/tn/elearn/identity/AvatarFiles.java` :

```java
package tn.elearn.identity;

import java.util.Optional;
import java.util.UUID;

/**
 * Port exposé par identity, implémenté par le module files (identity ne dépend pas de files : files dépend déjà
 * d'identity pour CurrentUser). Contrôle et lecture de la photo de profil d'un prof.
 */
public interface AvatarFiles {

    /** Taille maximale d'une photo de profil. */
    long MAX_AVATAR_BYTES = 5L * 1024 * 1024;

    /**
     * Le fichier appartient à {@code ownerId}, est READY et est une image JPEG, PNG ou WebP de 5 Mo au plus.
     * Sinon : NOT_FOUND (inconnu ou à quelqu'un d'autre), FILE_NOT_READY, FILE_TYPE_NOT_ALLOWED ou FILE_TOO_LARGE.
     */
    void requireAvatar(UUID fileId, String ownerId);

    /** URL de lecture « inline » (présignée, 2 h) ; vide si le fichier n'existe plus ou n'est pas READY. */
    Optional<String> readUrl(UUID fileId);
}
```

`src/main/java/tn/elearn/identity/GroupFacts.java` :

```java
package tn.elearn.identity;

/**
 * Port exposé par identity, implémenté par le module groups (identity ne dépend pas de groups).
 * Faits utilisés pour le taux de complétion du profil (GET /api/me).
 */
public interface GroupFacts {

    /** Le prof possède au moins un groupe non archivé. */
    boolean ownsActiveGroup(String teacherId);

    /** L'élève est membre actif d'au moins un groupe. */
    boolean isActiveMemberOfAnyGroup(String studentId);
}
```

- [ ] **Step 3: Entités, dépôt, annuaire**

`identity/internal/AppUser.java` :

```diff
--- a/src/main/java/tn/elearn/identity/internal/AppUser.java
+++ b/src/main/java/tn/elearn/identity/internal/AppUser.java
@@ -3,6 +3,7 @@
 import jakarta.persistence.*;
 import java.time.Instant;
 import java.util.Objects;
+import java.util.UUID;
 
 @Entity
 @Table(name = "app_user")
@@ -29,6 +30,10 @@
     @Column(name = "created_at", nullable = false)
     private Instant createdAt;
 
+    /** Photo de profil (fichier READY du module files), null si aucune. */
+    @Column(name = "avatar_file_id")
+    private UUID avatarFileId;
+
     protected AppUser() {}
 
     public AppUser(String id, String displayName, String email, boolean emailVerified, String locale, Instant createdAt) {
@@ -48,6 +53,7 @@
     public String getLocale() { return locale; }
     public UserStatus getStatus() { return status; }
     public Instant getCreatedAt() { return createdAt; }
+    public UUID getAvatarFileId() { return avatarFileId; }
 
     /** Vrai si l'e-mail ou son statut de vérification diffère de celui du jeton. */
     public boolean emailDiffers(String email, boolean emailVerified) {
@@ -60,6 +66,7 @@
     }
 
     public void rename(String displayName) { this.displayName = displayName; }
+    public void changeAvatar(UUID avatarFileId) { this.avatarFileId = avatarFileId; }
     public void changeLocale(String locale) { this.locale = locale; }
     public void suspend() { this.status = UserStatus.SUSPENDED; }
     public void reactivate() { this.status = UserStatus.ACTIVE; }
```

`identity/internal/AppUserRepository.java` :

```diff
--- a/src/main/java/tn/elearn/identity/internal/AppUserRepository.java
+++ b/src/main/java/tn/elearn/identity/internal/AppUserRepository.java
@@ -1,6 +1,7 @@
 package tn.elearn.identity.internal;
 
 import java.util.List;
+import java.util.UUID;
 import org.springframework.data.domain.Pageable;
 import org.springframework.data.jpa.repository.JpaRepository;
 import org.springframework.data.jpa.repository.Modifying;
@@ -8,6 +9,9 @@
 
 public interface AppUserRepository extends JpaRepository<AppUser, String> {
 
+    /** Vrai si ce fichier est la photo de profil d'un utilisateur (règle d'accès du module files). */
+    boolean existsByAvatarFileId(UUID avatarFileId);
+
     @Query("""
             select u from AppUser u
             where u.id in (select t.userId from TeacherProfile t)
```

`identity/internal/TeacherProfile.java` :

```diff
--- a/src/main/java/tn/elearn/identity/internal/TeacherProfile.java
+++ b/src/main/java/tn/elearn/identity/internal/TeacherProfile.java
@@ -41,4 +41,9 @@
     public List<String> getSubjects() { return List.copyOf(subjects); }
     public List<String> getLevels() { return List.copyOf(levels); }
     public String getCity() { return city; }
+
+    public void changeBio(String bio) { this.bio = bio; }
+    public void changeSubjects(List<String> subjects) { this.subjects = new ArrayList<>(subjects); }
+    public void changeLevels(List<String> levels) { this.levels = new ArrayList<>(levels); }
+    public void changeCity(String city) { this.city = city; }
 }
```

`identity/internal/ParentProfile.java` :

```diff
--- a/src/main/java/tn/elearn/identity/internal/ParentProfile.java
+++ b/src/main/java/tn/elearn/identity/internal/ParentProfile.java
@@ -21,4 +21,6 @@
 
     public String getUserId() { return userId; }
     public String getPhone() { return phone; }
+
+    public void changePhone(String phone) { this.phone = phone; }
 }
```

`identity/UserDirectory.java` :

```diff
--- a/src/main/java/tn/elearn/identity/UserDirectory.java
+++ b/src/main/java/tn/elearn/identity/UserDirectory.java
@@ -4,6 +4,7 @@
 import java.util.List;
 import java.util.Map;
 import java.util.Optional;
+import java.util.UUID;
 import java.util.stream.Collectors;
 import org.springframework.data.domain.PageRequest;
 import org.springframework.stereotype.Service;
@@ -58,6 +59,11 @@
         return students.existsById(id);
     }
 
+    /** Vrai si le fichier est la photo de profil d'un utilisateur (lisible par tout utilisateur connecté). */
+    public boolean isAvatarFile(UUID fileId) {
+        return users.existsByAvatarFileId(fileId);
+    }
+
     private static UserSummary summary(AppUser u) {
         return new UserSummary(u.getId(), u.getDisplayName(), u.getEmail());
     }
```

- [ ] **Step 4: Téléphone tunisien**

Créer `identity/internal/PhoneNumbers.java` :

```java
package tn.elearn.identity.internal;

import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Numéros tunisiens : « +216 » et 8 chiffres (premier chiffre 2 à 9), stockés sous la forme +216XXXXXXXX. */
final class PhoneNumbers {

    private static final Pattern TUNISIAN = Pattern.compile("(?:\\+216|00216)?([2-9]\\d{7})");

    private PhoneNumbers() {}

    /**
     * null ou vide : null (téléphone facultatif). Espaces, points, tirets et parenthèses ignorés ; préfixe +216 ou 00216
     * facultatif. Autre format : VALIDATION_FAILED avec la propriété field=phone.
     */
    static String normalizeTunisian(String raw) {
        if (raw == null || raw.isBlank()) return null;
        Matcher m = TUNISIAN.matcher(raw.replaceAll("[\\s.()\\-]", ""));
        if (!m.matches()) {
            throw new BusinessException(ErrorCode.VALIDATION_FAILED, "phone must be +216 followed by 8 digits", Map.of("field", "phone"));
        }
        return "+216" + m.group(1);
    }
}
```

- [ ] **Step 5: DTO**

Remplacer `identity/web/OnboardingRequest.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import tn.elearn.identity.Role;
import tn.elearn.identity.SchoolLevel;

/**
 * Première étape de l'assistant : attribue le rôle (une seule fois) et crée le profil.
 * Prof : subjects, levels (valeurs de SchoolLevel), city. Parent : phone (+216 et 8 chiffres, normalisé par le serveur).
 * Élève : schoolLevel, birthYear (15 ans au moins).
 */
public record OnboardingRequest(
        @NotNull Role role,
        @Schema(nullable = true) @Size(max = 10) List<@Size(min = 1, max = 60) String> subjects,
        @Schema(nullable = true) @Size(max = 13) List<@NotNull SchoolLevel> levels,
        @Schema(nullable = true) @Size(max = 120) String city,
        @Schema(nullable = true) @Size(max = 500) String bio,
        @Schema(nullable = true) @Size(max = 32) String phone,
        @Schema(nullable = true) SchoolLevel schoolLevel,
        @Schema(nullable = true) Integer birthYear) {}
```

Créer `identity/web/UpdateTeacherProfileRequest.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.List;
import java.util.UUID;
import tn.elearn.identity.SchoolLevel;

/**
 * Profil du prof (étape « Présentation » de l'assistant, puis vitrine du chantier 3). Chaque champ null est laissé
 * inchangé ; une présentation vide (blancs) aussi. avatarFileId : image READY du prof (JPEG, PNG, WebP, 5 Mo au plus).
 */
public record UpdateTeacherProfileRequest(
        @Schema(nullable = true) @Size(max = 500) String bio,
        @Schema(nullable = true) UUID avatarFileId,
        @Schema(nullable = true) @Size(max = 10) List<@Size(min = 1, max = 60) String> subjects,
        @Schema(nullable = true) @Size(max = 13) List<@NotNull SchoolLevel> levels,
        @Schema(nullable = true) @Size(max = 120) String city) {}
```

Créer `identity/web/UpdateParentProfileRequest.java` :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Size;

/** Coordonnées du parent : phone (+216 et 8 chiffres, normalisé) ; null ou vide efface le numéro. */
public record UpdateParentProfileRequest(@Schema(nullable = true) @Size(max = 32) String phone) {}
```

Créer `identity/web/ProfileCompletion.java` :

```java
package tn.elearn.identity.web;

import java.util.List;

/**
 * Ce qu'il reste à faire après l'assistant. missing : prof → « bio », « avatar », « group » ; parent → « child » ;
 * élève → « group ». complete = missing vide (toujours vrai pour un compte sans rôle ou administrateur).
 */
public record ProfileCompletion(boolean complete, List<String> missing) {}
```

Remplacer `identity/web/MeResponse.java` (deux champs ajoutés à la fin) :

```java
package tn.elearn.identity.web;

import io.swagger.v3.oas.annotations.media.Schema;
import java.util.List;

public record MeResponse(
        String id,
        String displayName,
        @Schema(nullable = true) String email,
        String locale,
        List<String> roles,
        @Schema(nullable = true) String studentSchoolLevel,
        @Schema(nullable = true) Integer studentBirthYear,
        boolean managedByParent,
        @Schema(nullable = true, description = "URL de lecture de la photo de profil (présignée, 2 h)") String avatarUrl,
        ProfileCompletion profileCompletion) {}
```

- [ ] **Step 6: Onboarding : niveaux et téléphone**

`identity/internal/OnboardingService.java` (logique d'attribution du rôle inchangée : une fois, jamais `PLATFORM_ADMIN`, comptes enfants exclus de TEACHER/PARENT) :

```diff
--- a/src/main/java/tn/elearn/identity/internal/OnboardingService.java
+++ b/src/main/java/tn/elearn/identity/internal/OnboardingService.java
@@ -8,6 +8,7 @@
 import tn.elearn.identity.CurrentUser;
 import tn.elearn.identity.KeycloakAdminGateway;
 import tn.elearn.identity.Role;
+import tn.elearn.identity.SchoolLevel;
 import tn.elearn.identity.web.OnboardingRequest;
 import tn.elearn.shared.BusinessException;
 import tn.elearn.shared.ErrorCode;
@@ -39,11 +40,12 @@
         switch (request.role()) {
             case TEACHER -> {
                 if (teachers.existsById(user.id())) throw new BusinessException(ErrorCode.ALREADY_ONBOARDED);
-                teachers.save(new TeacherProfile(user.id(), request.bio(), orEmpty(request.subjects()), orEmpty(request.levels()), request.city()));
+                teachers.save(new TeacherProfile(user.id(), blankToNull(request.bio()), orEmpty(request.subjects()),
+                        levelNames(request.levels()), blankToNull(request.city())));
             }
             case PARENT -> {
                 if (parents.existsById(user.id())) throw new BusinessException(ErrorCode.ALREADY_ONBOARDED);
-                parents.save(new ParentProfile(user.id(), request.phone()));
+                parents.save(new ParentProfile(user.id(), PhoneNumbers.normalizeTunisian(request.phone())));
             }
             case STUDENT -> {
                 if (students.existsById(user.id())) throw new BusinessException(ErrorCode.ALREADY_ONBOARDED);
@@ -70,7 +72,16 @@
                 .orElse(false);
     }
 
-    private static List<String> orEmpty(List<String> values) {
+    static List<String> orEmpty(List<String> values) {
         return values == null ? List.of() : values.stream().map(String::trim).toList();
     }
+
+    /** Niveaux enseignés, sans doublon, dans l'ordre de l'énumération (primaire → bac). */
+    static List<String> levelNames(List<SchoolLevel> levels) {
+        return levels == null ? List.of() : levels.stream().distinct().sorted().map(Enum::name).toList();
+    }
+
+    static String blankToNull(String value) {
+        return value == null || value.isBlank() ? null : value.trim();
+    }
 }
```

- [ ] **Step 7: `ProfileService`**

Créer `identity/internal/ProfileService.java` :

```java
package tn.elearn.identity.internal;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.AvatarFiles;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.Role;
import tn.elearn.identity.web.UpdateParentProfileRequest;
import tn.elearn.identity.web.UpdateTeacherProfileRequest;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Étapes facultatives de l'assistant : présentation du prof (photo, texte), coordonnées du parent. */
@Service
@Transactional
public class ProfileService {

    private final AppUserRepository users;
    private final TeacherProfileRepository teachers;
    private final ParentProfileRepository parents;
    private final AvatarFiles avatars;

    ProfileService(AppUserRepository users, TeacherProfileRepository teachers, ParentProfileRepository parents, AvatarFiles avatars) {
        this.users = users;
        this.teachers = teachers;
        this.parents = parents;
        this.avatars = avatars;
    }

    /** Champs null (ou présentation blanche) inchangés ; la photo est contrôlée par le module files avant d'être retenue. */
    public void updateTeacher(CurrentUser user, UpdateTeacherProfileRequest request) {
        user.requireRole(Role.TEACHER);
        TeacherProfile profile = teachers.findById(user.id())
                .orElseThrow(() -> new BusinessException(ErrorCode.FORBIDDEN, "Teacher profile required"));
        if (request.avatarFileId() != null) {
            avatars.requireAvatar(request.avatarFileId(), user.id());
            users.findById(user.id()).orElseThrow().changeAvatar(request.avatarFileId());
        }
        if (request.bio() != null && !request.bio().isBlank()) profile.changeBio(request.bio().trim());
        if (request.subjects() != null) profile.changeSubjects(OnboardingService.orEmpty(request.subjects()));
        if (request.levels() != null) profile.changeLevels(OnboardingService.levelNames(request.levels()));
        if (request.city() != null) profile.changeCity(OnboardingService.blankToNull(request.city()));
    }

    public void updateParent(CurrentUser user, UpdateParentProfileRequest request) {
        user.requireRole(Role.PARENT);
        ParentProfile profile = parents.findById(user.id())
                .orElseThrow(() -> new BusinessException(ErrorCode.FORBIDDEN, "Parent profile required"));
        profile.changePhone(PhoneNumbers.normalizeTunisian(request.phone()));
    }
}
```

- [ ] **Step 8: `MeService` et `MeController`**

Remplacer `identity/internal/MeService.java` :

```java
package tn.elearn.identity.internal;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.identity.AvatarFiles;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.GroupFacts;
import tn.elearn.identity.ParentLinks;
import tn.elearn.identity.Role;
import tn.elearn.identity.web.MeResponse;
import tn.elearn.identity.web.ProfileCompletion;
import tn.elearn.identity.web.UpdateMeRequest;

@Service
@Transactional
public class MeService {

    private final AppUserRepository users;
    private final StudentProfileRepository students;
    private final TeacherProfileRepository teachers;
    private final ParentLinks parentLinks;
    private final GroupFacts groupFacts;
    private final AvatarFiles avatars;

    MeService(AppUserRepository users, StudentProfileRepository students, TeacherProfileRepository teachers, ParentLinks parentLinks,
              GroupFacts groupFacts, AvatarFiles avatars) {
        this.users = users;
        this.students = students;
        this.teachers = teachers;
        this.parentLinks = parentLinks;
        this.groupFacts = groupFacts;
        this.avatars = avatars;
    }

    @Transactional(readOnly = true)
    public MeResponse describe(CurrentUser current) {
        AppUser user = users.findById(current.id()).orElseThrow();
        List<String> roles = current.roles().stream().map(Enum::name).sorted().toList();
        var student = students.findById(current.id());
        String avatarUrl = user.getAvatarFileId() == null ? null : avatars.readUrl(user.getAvatarFileId()).orElse(null);
        return new MeResponse(user.getId(), user.getDisplayName(), user.getEmail(), user.getLocale(), roles,
                student.map(s -> s.getSchoolLevel().name()).orElse(null),
                student.map(StudentProfile::getBirthYear).orElse(null),
                student.map(StudentProfile::isManagedByParent).orElse(false),
                avatarUrl,
                completion(current, user));
    }

    public MeResponse update(CurrentUser current, UpdateMeRequest request) {
        AppUser user = users.findById(current.id()).orElseThrow();
        if (request.displayName() != null) user.rename(request.displayName().trim());
        if (request.locale() != null) user.changeLocale(request.locale());
        return describe(current);
    }

    /** Ce qui manque selon les rôles (spec §4) : prof → bio, avatar, group ; parent → child ; élève → group. */
    private ProfileCompletion completion(CurrentUser current, AppUser user) {
        Set<String> missing = new LinkedHashSet<>();
        if (current.hasRole(Role.TEACHER)) {
            boolean noBio = teachers.findById(user.getId()).map(t -> t.getBio() == null || t.getBio().isBlank()).orElse(true);
            if (noBio) missing.add("bio");
            if (user.getAvatarFileId() == null) missing.add("avatar");
            if (!groupFacts.ownsActiveGroup(user.getId())) missing.add("group");
        }
        if (current.hasRole(Role.PARENT) && parentLinks.activeChildrenOf(user.getId()).isEmpty()) missing.add("child");
        if (current.hasRole(Role.STUDENT) && !groupFacts.isActiveMemberOfAnyGroup(user.getId())) missing.add("group");
        return new ProfileCompletion(missing.isEmpty(), new ArrayList<>(missing));
    }
}
```

Remplacer `identity/web/MeController.java` :

```java
package tn.elearn.identity.web;

import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.*;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.CurrentUserProvider;
import tn.elearn.identity.internal.MeService;
import tn.elearn.identity.internal.ProfileService;

@RestController
@RequestMapping("/api/me")
class MeController {

    private final CurrentUserProvider currentUser;
    private final MeService me;
    private final ProfileService profiles;

    MeController(CurrentUserProvider currentUser, MeService me, ProfileService profiles) {
        this.currentUser = currentUser;
        this.me = me;
        this.profiles = profiles;
    }

    @GetMapping
    MeResponse getMe() {
        return me.describe(currentUser.get());
    }

    @PatchMapping
    MeResponse updateMe(@Valid @RequestBody UpdateMeRequest request) {
        return me.update(currentUser.get(), request);
    }

    /** Présentation du prof (photo, texte) et enseignement ; champs null inchangés. */
    @PutMapping("/teacher-profile")
    MeResponse updateTeacherProfile(@Valid @RequestBody UpdateTeacherProfileRequest request) {
        CurrentUser user = currentUser.get();
        profiles.updateTeacher(user, request);
        return me.describe(user);
    }

    @PutMapping("/parent-profile")
    MeResponse updateParentProfile(@Valid @RequestBody UpdateParentProfileRequest request) {
        CurrentUser user = currentUser.get();
        profiles.updateParent(user, request);
        return me.describe(user);
    }
}
```

- [ ] **Step 9: Module `files` : contrôle et lecture des photos**

Créer `files/internal/FilesAvatarFiles.java` :

```java
package tn.elearn.files.internal;

import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.files.FileStatus;
import tn.elearn.files.FileStorage;
import tn.elearn.identity.AvatarFiles;
import tn.elearn.shared.BusinessException;
import tn.elearn.shared.ErrorCode;

/** Implémente le port d'identity : photo de profil = image du prof, READY, JPEG / PNG / WebP, 5 Mo au plus. */
@Component
@Transactional(readOnly = true)
class FilesAvatarFiles implements AvatarFiles {

    static final Set<String> AVATAR_TYPES = Set.of("image/jpeg", "image/png", "image/webp");

    private final StoredFileRepository files;
    private final FileStorage storage;

    FilesAvatarFiles(StoredFileRepository files, FileStorage storage) {
        this.files = files;
        this.storage = storage;
    }

    @Override
    public void requireAvatar(UUID fileId, String ownerId) {
        StoredFileEntity file = files.findById(fileId).filter(f -> f.getOwnerId().equals(ownerId))
                .orElseThrow(() -> new BusinessException(ErrorCode.NOT_FOUND, "File not found"));
        if (file.getStatus() != FileStatus.READY) throw new BusinessException(ErrorCode.FILE_NOT_READY);
        if (!AVATAR_TYPES.contains(file.getContentType())) throw new BusinessException(ErrorCode.FILE_TYPE_NOT_ALLOWED);
        if (file.getSizeBytes() > MAX_AVATAR_BYTES) throw new BusinessException(ErrorCode.FILE_TOO_LARGE);
    }

    @Override
    public Optional<String> readUrl(UUID fileId) {
        return files.findById(fileId)
                .filter(f -> f.getStatus() == FileStatus.READY)
                .map(f -> storage.presignedInline(f.getObjectKey(), f.getContentType(), UploadService.INLINE_TTL));
    }
}
```

Créer `files/internal/AvatarFileAccess.java` (règle ajoutée à celles de `live` et `courses`, interrogées par `UploadService.downloadUrl`) :

```java
package tn.elearn.files.internal;

import java.util.UUID;
import org.springframework.stereotype.Component;
import tn.elearn.files.FileAccessRule;
import tn.elearn.identity.CurrentUser;
import tn.elearn.identity.UserDirectory;

/**
 * Une photo de profil se lit par tout utilisateur connecté (spec §4 ; la vitrine publique du chantier 3 ajoutera la
 * lecture anonyme). Seul un fichier enregistré comme photo (app_user.avatar_file_id) est concerné : les autres fichiers
 * du prof restent soumis à leurs propres règles.
 */
@Component
class AvatarFileAccess implements FileAccessRule {

    private final UserDirectory directory;

    AvatarFileAccess(UserDirectory directory) {
        this.directory = directory;
    }

    @Override
    public boolean canRead(CurrentUser user, UUID fileId) {
        return directory.isAvatarFile(fileId);
    }
}
```

- [ ] **Step 10: Module `groups` : faits pour la complétion**

`groups/internal/MembershipRepository.java` :

```diff
--- a/src/main/java/tn/elearn/groups/internal/MembershipRepository.java
+++ b/src/main/java/tn/elearn/groups/internal/MembershipRepository.java
@@ -14,6 +14,8 @@
 
     boolean existsByGroupIdAndStudentIdAndStatus(UUID groupId, String studentId, MembershipStatus status);
 
+    boolean existsByStudentIdAndStatus(String studentId, MembershipStatus status);
+
     boolean existsByGroupIdAndStudentIdInAndStatus(UUID groupId, Collection<String> studentIds, MembershipStatus status);
 
     long countByGroupIdAndStatus(UUID groupId, MembershipStatus status);
```

Créer `groups/internal/GroupsGroupFacts.java` :

```java
package tn.elearn.groups.internal;

import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import tn.elearn.groups.MembershipStatus;
import tn.elearn.identity.GroupFacts;

/** Implémente le port d'identity utilisé par la complétion du profil (GET /api/me). */
@Component
@Transactional(readOnly = true)
class GroupsGroupFacts implements GroupFacts {

    private final GroupRepository groups;
    private final MembershipRepository memberships;

    GroupsGroupFacts(GroupRepository groups, MembershipRepository memberships) {
        this.groups = groups;
        this.memberships = memberships;
    }

    @Override
    public boolean ownsActiveGroup(String teacherId) {
        return groups.countByTeacherIdAndArchivedFalse(teacherId) > 0;
    }

    @Override
    public boolean isActiveMemberOfAnyGroup(String studentId) {
        return memberships.existsByStudentIdAndStatus(studentId, MembershipStatus.ACTIVE);
    }
}
```

- [ ] **Step 11: Compilation et dépendances**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
grep -rn "tn.elearn.files\|tn.elearn.groups" src/main/java/tn/elearn/identity      # vide : identity ne dépend ni de files ni de groups
grep -rn "files.internal\|groups.internal" src/main/java/tn/elearn --include=*.java | grep -v "/files/\|/groups/"   # vide
```

Expected : aucune sortie de Maven (code 0), greps vides. Relecture : `FilesAvatarFiles.requireAvatar` vérifie propriétaire → statut → type → taille dans cet ordre ; `AvatarFileAccess.canRead` ne répond vrai que pour un identifiant présent dans `app_user.avatar_file_id` (Review Focus 4).

- [ ] **Step 12: Contrat OpenAPI et types frontend**

Prérequis : Docker Desktop tourne (Testcontainers) ; aucune commande Docker de notre part.

Run: `cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q test -Dtest=OpenApiExportTest`
Expected : succès ; `openapi/openapi.json` réécrit. Contrôles :

```bash
cd /Users/amine/Desktop/elearn/elearn-backend
python3 -c "
import json;d=json.load(open('openapi/openapi.json'));s=d['components']['schemas']
print({p:[v['operationId'] for v in d['paths'][p].values()] for p in ('/api/me/teacher-profile','/api/me/parent-profile','/api/me/onboarding')})
print(sorted(s['MeResponse']['required']))
print(s['OnboardingRequest']['properties']['levels']['items'].get('enum',[])[:2], s['ProfileCompletion']['required'])"
grep -o '"operationId" : "[A-Za-z_0-9]*_[0-9]"' openapi/openapi.json      # vide
```

Attendu : `{'/api/me/teacher-profile': ['updateTeacherProfile'], '/api/me/parent-profile': ['updateParentProfile'], '/api/me/onboarding': ['onboard']}` ; `required` de `MeResponse` contient `avatarUrl` et `profileCompletion` ; `['PRIMARY_1', 'PRIMARY_2'] ['complete', 'missing']`.

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx -y npm@11.21.0 run api:sync && npx -y npm@11.21.0 run api:types`
Expected : `src/app/core/api/schema.d.ts` contient `ProfileCompletion`, `UpdateTeacherProfileRequest`, `avatarUrl: string | null`.

Ajouter les alias à `elearn-frontend/src/app/core/api/api.types.ts` :

```diff
--- a/src/app/core/api/api.types.ts
+++ b/src/app/core/api/api.types.ts
@@ -5,6 +5,9 @@
 export type Me = Schemas['MeResponse'];
 export type UpdateMeRequest = Schemas['UpdateMeRequest'];
 export type OnboardingRequest = Schemas['OnboardingRequest'];
+export type ProfileCompletion = Schemas['ProfileCompletion'];
+export type UpdateTeacherProfileRequest = Schemas['UpdateTeacherProfileRequest'];
+export type UpdateParentProfileRequest = Schemas['UpdateParentProfileRequest'];
 export type Role = OnboardingRequest['role'];
 export type SchoolLevel = NonNullable<OnboardingRequest['schoolLevel']>;
 export type ChildSummary = Schemas['ChildSummary'];
```

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected : build réussi, `Initial total` **567,15 kB** (types seulement ; l'onboarding actuel envoie `levels: null`, compatible).

- [ ] **Step 13: Vérification manuelle (`curl`) — Review Focus 1, 4, 5**

Backend lancé (`./mvnw spring-boot:run`, Flyway applique V18), `API=http://localhost:8080`. Lecture SQL par `docker exec elearn-postgres-1 psql …` (simple commande dans le conteneur existant, ni arrêt ni redémarrage). Jetons copiés depuis l'onglet Réseau du navigateur (en-tête `Authorization`), comptes créés sur le Keycloak de dev actuel :
- `$N` : compte neuf sans rôle ; `$T` : prof ; `$T2` : autre prof ; `$S` : élève ;
- fichiers du prof `$T` (envoyés avec `POST /api/files/uploads` puis `PUT` présigné et `confirm`, comme une couverture de cours) : `$IMG` image JPEG < 5 Mo, `$PDF` un PDF ; `$IMG2` : image de `$T2`.

```bash
API=http://localhost:8080; J=(-H 'Content-Type: application/json')
# Focus 1 : PLATFORM_ADMIN refusé, rôle attribué une seule fois
curl -s -X POST -H "Authorization: Bearer $N" "${J[@]}" -d '{"role":"PLATFORM_ADMIN","subjects":null,"levels":null,"city":null,"bio":null,"phone":null,"schoolLevel":null,"birthYear":null}' $API/api/me/onboarding | grep -o '"code":"[A-Z_]*"'   # ROLE_NOT_ALLOWED
curl -s -X POST -H "Authorization: Bearer $N" "${J[@]}" -d '{"role":"PARENT","subjects":null,"levels":null,"city":null,"bio":null,"phone":"20 123 456","schoolLevel":null,"birthYear":null}' $API/api/me/onboarding | grep -o '"profileCompletion":{[^}]*}'   # {"complete":false,"missing":["child"]}
curl -s -o /dev/null -w '%{http_code}\n' -X POST -H "Authorization: Bearer $N" "${J[@]}" -d '{"role":"PARENT","subjects":null,"levels":null,"city":null,"bio":null,"phone":null,"schoolLevel":null,"birthYear":null}' $API/api/me/onboarding   # 409 (ALREADY_ONBOARDED)
docker exec elearn-postgres-1 psql -U elearn -d elearn -tAc "select phone from parent_profile order by user_id desc limit 5"   # contient +21620123456
curl -s -X PUT -H "Authorization: Bearer $N" "${J[@]}" -d '{"phone":"123"}' $API/api/me/parent-profile | grep -o '"code":"[A-Z_]*"\|"field":"phone"'   # VALIDATION_FAILED, field phone
curl -s -X PUT -H "Authorization: Bearer $N" "${J[@]}" -d '{"bio":"x","avatarFileId":null,"subjects":null,"levels":null,"city":null}' $API/api/me/teacher-profile | grep -o '"code":"[A-Z_]*"'   # FORBIDDEN (pas prof)
# niveaux validés
curl -s -X POST -H "Authorization: Bearer $N" "${J[@]}" -d '{"role":"TEACHER","levels":["CP"]}' $API/api/me/onboarding | grep -o '"code":"[A-Z_]*"'   # VALIDATION_FAILED
# Focus 4 : photo
for f in $IMG2 $PDF; do curl -s -X PUT -H "Authorization: Bearer $T" "${J[@]}" -d "{\"bio\":null,\"avatarFileId\":\"$f\",\"subjects\":null,\"levels\":null,\"city\":null}" $API/api/me/teacher-profile | grep -o '"code":"[A-Z_]*"'; done   # NOT_FOUND puis FILE_TYPE_NOT_ALLOWED
curl -s -X PUT -H "Authorization: Bearer $T" "${J[@]}" -d "{\"bio\":\"Prof de maths à Sfax.\",\"avatarFileId\":\"$IMG\",\"subjects\":null,\"levels\":[\"BAC\",\"SECONDARY_3\",\"BAC\"],\"city\":null}" $API/api/me/teacher-profile | grep -o '"avatarUrl":"http[^"]*\|"missing":\[[^]]*\]'   # URL présignée ; ["group"] si aucun groupe
docker exec elearn-postgres-1 psql -U elearn -d elearn -tAc "select levels from teacher_profile where bio = 'Prof de maths à Sfax.'"   # {SECONDARY_3,BAC}
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $S" "$API/api/files/$IMG/download?inline=true"   # 200 (photo lisible par un connecté)
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $S" "$API/api/files/$PDF/download"                # 404 (les autres fichiers restent protégés)
# Focus 5 : élève de moins de 15 ans refusé par le serveur
curl -s -X POST -H "Authorization: Bearer $S" "${J[@]}" -d "{\"role\":\"STUDENT\",\"schoolLevel\":\"BASIC_7\",\"birthYear\":$(( $(date +%Y) - 12 ))}" $API/api/me/onboarding | grep -o '"code":"[A-Z_]*"'   # PARENT_CONSENT_REQUIRED (ou ALREADY_ONBOARDED si $S est déjà élève : utiliser un compte neuf)
```

- [ ] **Step 14: Commits**

```bash
git -C /Users/amine/Desktop/elearn/elearn-backend add src/main/resources/db/migration/V18__identity_avatar.sql \
  src/main/java/tn/elearn/identity/AvatarFiles.java src/main/java/tn/elearn/identity/GroupFacts.java src/main/java/tn/elearn/identity/UserDirectory.java \
  src/main/java/tn/elearn/identity/internal/AppUser.java src/main/java/tn/elearn/identity/internal/AppUserRepository.java \
  src/main/java/tn/elearn/identity/internal/TeacherProfile.java src/main/java/tn/elearn/identity/internal/ParentProfile.java \
  src/main/java/tn/elearn/identity/internal/PhoneNumbers.java src/main/java/tn/elearn/identity/internal/OnboardingService.java \
  src/main/java/tn/elearn/identity/internal/ProfileService.java src/main/java/tn/elearn/identity/internal/MeService.java \
  src/main/java/tn/elearn/identity/web/OnboardingRequest.java src/main/java/tn/elearn/identity/web/MeResponse.java src/main/java/tn/elearn/identity/web/MeController.java \
  src/main/java/tn/elearn/identity/web/UpdateTeacherProfileRequest.java src/main/java/tn/elearn/identity/web/UpdateParentProfileRequest.java \
  src/main/java/tn/elearn/identity/web/ProfileCompletion.java src/main/java/tn/elearn/files/internal/FilesAvatarFiles.java \
  src/main/java/tn/elearn/files/internal/AvatarFileAccess.java src/main/java/tn/elearn/groups/internal/GroupsGroupFacts.java \
  src/main/java/tn/elearn/groups/internal/MembershipRepository.java openapi/openapi.json
git -C /Users/amine/Desktop/elearn/elearn-backend commit -m "feat(identity): profil prof et parent, photo de profil, complétion du profil dans /api/me" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git -C /Users/amine/Desktop/elearn/elearn-frontend add api/openapi.json src/app/core/api/schema.d.ts src/app/core/api/api.types.ts
git -C /Users/amine/Desktop/elearn/elearn-frontend commit -m "chore(api): types régénérés (profil prof et parent, complétion)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

# Livraison A3 : frontend

## Task 4: Frontend — inscription par `/registrations` avec rôle, claim `desired_role`, assistant (structure, choix du rôle, étapes prof)

**Files:**
- Modify: `elearn-frontend/src/app/core/api/me.api.ts`
- Modify: `elearn-frontend/src/app/core/auth/auth.service.ts`
- Modify: `elearn-frontend/src/app/shared/ui/stepper-bar.component.ts`
- Modify: `elearn-frontend/src/app/app.routes.ts`
- Create: `elearn-frontend/src/app/features/onboarding/onboarding-flow.ts`, `role-step.component.ts`, `teacher-profile-step.component.ts`, `avatar-picker.component.ts`, `teacher-intro-step.component.ts`, `teacher-group-step.component.ts`
- Modify (réécrit): `elearn-frontend/src/app/features/onboarding/onboarding.page.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `elearn-frontend/public/i18n/ar.json`

**Interfaces:**
- Consumes :
  - tâche 3 : `Me.avatarUrl`, `Me.profileCompletion.{complete,missing}`, `UpdateTeacherProfileRequest`, `PUT /api/me/teacher-profile`, `PUT /api/me/parent-profile`, `OnboardingRequest.levels: SchoolLevel[]` ;
  - tâche 2 : claim `desired_role` (ID token), URL `/protocol/openid-connect/registrations`, paramètre `role` ;
  - existant : `OidcSecurityService.authorize(configId?, { customParams, urlHandler })`, `OidcSecurityService.getPayloadFromIdToken() : Observable<any>`, `SessionStore.{me, roles, load()}`, `PreferredRole.{get,clear}`, `PendingNavigation.consume()`, `homeFor(roles)`, `TeacherApi.createGroup(CreateGroupRequest)`, `GroupCreatedComponent` (`[group]`, `(viewGroups)`), `FilesApi.upload(file, contentType) : Observable<UploadProgress>`, `SUBJECT_CHIPS`, `SCHOOL_LEVELS`, `ROLE_OPTIONS`, composants `shared/ui` (`appBtn`, `app-form-field`/`appField`, `app-radio-card`/`appRadioGroup`, `app-stepper-bar`, `app-top-bar`, `app-confetti`, `appPop`, `appFocusOnInit`, `app-avatar`, `app-skeleton`, `app-icon`).
- Produces :
  - `MeApi.updateTeacherProfile(body: UpdateTeacherProfileRequest) : Observable<Me>`, `MeApi.updateParentProfile(body: UpdateParentProfileRequest) : Observable<Me>` ;
  - `AuthService.register(role?: SelfRole) : void`, `AuthService.desiredRole() : Observable<SelfRole | null>` ; fonctions exportées `registrationUrl(authorizeUrl: string) : string`, `toSelfRole(value: unknown) : SelfRole | null` ;
  - route **`/welcome`** (`authGuard`, `onboardedGuard`, `data: { resume: true }`) → `OnboardingPage` ;
  - `onboarding-flow.ts` : `type StepId`, `STEPS: Record<SelfRole, readonly StepId[]>`, `SELF_REGISTRATION_MIN_AGE`, `isUnderSelfRegistrationAge(birthYear, currentYear?)`, `primaryRole(roles)`, `resumeStep(role, missing)`, `isPriorityDestination(url)`, `LEVEL_CYCLES`, `tunisianDigits(raw)` ;
  - composants : `app-role-step` (`[initial]`, `(chosen): SelfRole`), `app-teacher-profile-step` (`(done)`, `(changeRole)`), `app-avatar-picker` (`[currentUrl]`, `[name]`, `(uploaded): string`, `busy`), `app-teacher-intro-step` (`(done)`), `app-teacher-group-step` (`(done)`), `OnboardingPage` (méthodes `firstStepDone()`, `advance()`, `back()`, `showRoles()`, `tooYoung()`, `go()`) ; constantes `AVATAR_TYPES`, `AVATAR_MAX_BYTES`, `avatarTypeOf(file)` ;
  - `data-testid` nouveaux : `onboarding-stepper`, `onboarding-change-role`, `onboarding-level-<NIVEAU>`, `avatar-input`, `avatar-preview`, `avatar-error`, `onboarding-bio`, `onboarding-intro-save`, `onboarding-skip`, `onboarding-group-name`, `onboarding-group-subject`, `onboarding-group-level`, `onboarding-group-submit`, `onboarding-done`, `onboarding-go` ;
  - clés i18n : `onboarding.changeRole`, `onboarding.retry`, `onboarding.skip`, `onboarding.levelsLabel`, `onboarding.cycles.{primary,basic,secondary}`, `onboarding.intro.{title,text,bio,bioHint}`, `onboarding.photo.{choose,replace,hint,tooLarge,badType,uploading,progress}`, `onboarding.group.{title,text,create}`, `onboarding.done.{title,text,go}`.

- [ ] **Step 1: `MeApi`**

```diff
--- a/src/app/core/api/me.api.ts
+++ b/src/app/core/api/me.api.ts
@@ -1,7 +1,7 @@
 import { HttpClient } from '@angular/common/http';
 import { inject, Injectable } from '@angular/core';
 import { environment } from '../../../environments/environment';
-import { Me, OnboardingRequest, UpdateMeRequest } from './api.types';
+import { Me, OnboardingRequest, UpdateMeRequest, UpdateParentProfileRequest, UpdateTeacherProfileRequest } from './api.types';
 
 @Injectable({ providedIn: 'root' })
 export class MeApi {
@@ -19,4 +19,13 @@
   onboard(body: OnboardingRequest) {
     return this.http.post<Me>(`${this.base}/onboarding`, body);
   }
+
+  /** Champs null inchangés ; renvoie le profil à jour (photo, complétion). */
+  updateTeacherProfile(body: UpdateTeacherProfileRequest) {
+    return this.http.put<Me>(`${this.base}/teacher-profile`, body);
+  }
+
+  updateParentProfile(body: UpdateParentProfileRequest) {
+    return this.http.put<Me>(`${this.base}/parent-profile`, body);
+  }
 }
```

- [ ] **Step 2: `AuthService` : inscription avec rôle, claim `desired_role`**

`prompt: 'create'` est retiré (ignoré par Keycloak 26.0, écart 4). `urlHandler` reçoit l'URL d'autorisation complète (état et PKCE déjà mémorisés par la bibliothèque) ; on n'en change que le chemin.

```diff
--- a/src/app/core/auth/auth.service.ts
+++ b/src/app/core/auth/auth.service.ts
@@ -1,13 +1,26 @@
 import { inject, Injectable } from '@angular/core';
 import { toSignal } from '@angular/core/rxjs-interop';
 import { OidcSecurityService } from 'angular-auth-oidc-client';
-import { catchError, defer, map, Observable, of, shareReplay } from 'rxjs';
+import { catchError, defer, map, Observable, of, shareReplay, take } from 'rxjs';
 import { LanguageService } from '../i18n/language.service';
 import { NotificationsService } from '../notifications/notifications.service';
 import { clearLessonCache } from '../offline/lesson-cache';
 import { PushService } from '../push/push.service';
 import { PreferredRole } from '../session/preferred-role';
+import { SelfRole } from '../../shared/role-options';
 
+const SELF_ROLES: readonly string[] = ['TEACHER', 'PARENT', 'STUDENT'];
+
+/** URL d'autorisation → page d'inscription de Keycloak (même requête OIDC ; Keycloak 26.0 ignore prompt=create). */
+export function registrationUrl(authorizeUrl: string): string {
+  return authorizeUrl.replace('/protocol/openid-connect/auth?', '/protocol/openid-connect/registrations?');
+}
+
+/** Rôle choisissable par l'utilisateur, ou null (valeur absente ou inconnue). */
+export function toSelfRole(value: unknown): SelfRole | null {
+  return typeof value === 'string' && SELF_ROLES.includes(value) ? (value as SelfRole) : null;
+}
+
 @Injectable({ providedIn: 'root' })
 export class AuthService {
   private readonly oidc = inject(OidcSecurityService);
@@ -33,10 +46,25 @@
     this.oidc.authorize(undefined, { customParams: { ui_locales: this.language.lang() } });
   }
 
-  register(): void {
-    this.oidc.authorize(undefined, { customParams: { ui_locales: this.language.lang(), prompt: 'create' } });
+  /**
+   * Inscription sur la page « registrations » de Keycloak. `role` pré-coche la carte correspondante du thème
+   * (resources/js/role-preselect.js) : simple pré-sélection, modifiable, qui n'accorde aucun droit.
+   */
+  register(role?: SelfRole): void {
+    const customParams: Record<string, string> = { ui_locales: this.language.lang() };
+    if (role) customParams['role'] = role;
+    this.oidc.authorize(undefined, { customParams, urlHandler: (url) => window.location.assign(registrationUrl(url)) });
   }
 
+  /** Rôle choisi sur la page d'inscription (claim desired_role de l'ID token) ; null pour un compte antérieur ou créé par un parent. */
+  desiredRole(): Observable<SelfRole | null> {
+    return this.oidc.getPayloadFromIdToken().pipe(
+      take(1),
+      map((payload: { desired_role?: unknown } | null) => toSelfRole(payload?.desired_role)),
+      catchError(() => of(null)),
+    );
+  }
+
   /**
    * Déconnexion : le rôle choisi sur l'accueil et l'abonnement push de l'appareil sont oubliés (la personne suivante sur
    * l'appareil n'en hérite pas). Le retrait de l'abonnement (borné à quelques secondes) précède la fin de session, et les leçons gardées hors ligne sont effacées.
```

- [ ] **Step 3: Barre d'étapes : valeur textuelle**

```diff
--- a/src/app/shared/ui/stepper-bar.component.ts
+++ b/src/app/shared/ui/stepper-bar.component.ts
@@ -15,6 +15,7 @@
       aria-valuemin="0"
       [attr.aria-valuenow]="step()"
       [attr.aria-valuemax]="total()"
+      [attr.aria-valuetext]="'ui.step' | transloco: { step: step(), total: total() }"
       [attr.aria-label]="'ui.step' | transloco: { step: step(), total: total() }"
     >
       <div data-testid="stepper-fill" class="h-full rounded-full bg-primary transition-[width] duration-300 ease-soft" [style.width]="width()"></div>
```

- [ ] **Step 4: Règles de l'assistant `onboarding-flow.ts`**

```ts
import { SchoolLevel } from '../../core/api/api.types';
import { SelfRole } from '../../shared/role-options';
import { SCHOOL_LEVELS } from '../../shared/school-levels';

/** Étapes de l'assistant (spec §3). La première de chaque rôle crée le compte applicatif (POST /api/me/onboarding). */
export type StepId =
  | 'teacher-profile' | 'teacher-intro' | 'teacher-group'
  | 'parent-contact' | 'parent-children'
  | 'student-profile' | 'student-join';

export const STEPS: Record<SelfRole, readonly StepId[]> = {
  TEACHER: ['teacher-profile', 'teacher-intro', 'teacher-group'],
  PARENT: ['parent-contact', 'parent-children'],
  STUDENT: ['student-profile', 'student-join'],
};

/** Âge minimum pour s'inscrire seul (AgePolicy.SELF_REGISTRATION_MIN_AGE côté serveur). */
export const SELF_REGISTRATION_MIN_AGE = 15;

/** Même calcul que AgePolicy : année en cours moins année de naissance. */
export function isUnderSelfRegistrationAge(birthYear: number, currentYear = new Date().getFullYear()): boolean {
  return currentYear - birthYear < SELF_REGISTRATION_MIN_AGE;
}

/** Rôle dont on reprend l'assistant (« Termine ton profil ») : prof, puis parent, puis élève. */
export function primaryRole(roles: readonly string[]): SelfRole | null {
  return (['TEACHER', 'PARENT', 'STUDENT'] as const).find((role) => roles.includes(role)) ?? null;
}

/** Première étape facultative encore utile selon profileCompletion.missing ; null si tout est fait. */
export function resumeStep(role: SelfRole, missing: readonly string[]): StepId | null {
  switch (role) {
    case 'TEACHER':
      if (missing.includes('bio') || missing.includes('avatar')) return 'teacher-intro';
      return missing.includes('group') ? 'teacher-group' : null;
    case 'PARENT':
      return missing.includes('child') ? 'parent-children' : null;
    case 'STUDENT':
      return missing.includes('group') ? 'student-join' : null;
  }
}

/** Après la 1re étape, une invitation ou une demande de consentement en attente passe avant les étapes facultatives. */
export function isPriorityDestination(url: string | null): url is string {
  return !!url && (url.startsWith('/join/') || url.startsWith('/consent/'));
}

/** Niveaux groupés par cycle (cases à cocher de l'étape « Profil » du prof). */
export const LEVEL_CYCLES: readonly { key: 'primary' | 'basic' | 'secondary'; levels: readonly SchoolLevel[] }[] = [
  { key: 'primary', levels: SCHOOL_LEVELS.filter((l) => l.startsWith('PRIMARY_')) },
  { key: 'basic', levels: SCHOOL_LEVELS.filter((l) => l.startsWith('BASIC_')) },
  { key: 'secondary', levels: SCHOOL_LEVELS.filter((l) => l.startsWith('SECONDARY_') || l === 'BAC') },
];

/** Numéro tunisien saisi après le préfixe +216 : 8 chiffres, le premier de 2 à 9 (espaces, points et tirets ignorés). */
export function tunisianDigits(raw: string): string | null {
  const digits = raw.replace(/[\s.()-]/g, '').replace(/^(\+216|00216)/, '');
  return /^[2-9]\d{7}$/.test(digits) ? digits : null;
}
```

- [ ] **Step 5: Écran de choix du rôle**

`role-step.component.ts` (reprend l'étape 1 actuelle, mêmes `data-testid` `role-*` et `onboarding-next`) :

```ts
import { ChangeDetectionStrategy, Component, input, OnInit, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { ROLE_OPTIONS, SelfRole } from '../../shared/role-options';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { IconComponent } from '../../shared/ui/icon.component';
import { RadioCardComponent, RadioGroupDirective } from '../../shared/ui/radio-card.component';

/** Écran de choix du rôle : seulement si ni le claim desired_role ni la préférence locale ne le donnent (comptes antérieurs). */
@Component({
  selector: 'app-role-step',
  imports: [TranslocoPipe, ButtonComponent, FocusOnInitDirective, IconComponent, RadioCardComponent, RadioGroupDirective],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex flex-col gap-5' },
  template: `
    <header class="px-3">
      <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.whoTitle' | transloco }}</h2>
      <p class="mt-1 text-ink-2">{{ 'onboarding.whoSubtitle' | transloco }}</p>
    </header>

    <div appRadioGroup class="flex flex-col gap-3 px-3" [attr.aria-label]="'onboarding.whoTitle' | transloco">
      @for (option of options; track option.role) {
        <app-radio-card class="min-h-24" [checked]="role() === option.role" [attr.data-testid]="'role-' + option.role" (picked)="role.set(option.role)">
          <div class="flex items-center gap-4">
            <span class="flex size-14 shrink-0 items-center justify-center rounded-2xl" [class]="option.tone">
              <app-icon [name]="option.icon" [size]="28" />
            </span>
            <div>
              <div class="font-display text-h2 font-bold">{{ 'onboarding.' + option.key + '.title' | transloco }}</div>
              <div class="text-small text-ink-2">{{ 'onboarding.' + option.key + '.desc' | transloco }}</div>
            </div>
          </div>
        </app-radio-card>
      }
    </div>

    <div class="px-3">
      <button type="button" appBtn size="lg" [block]="true" data-testid="onboarding-next" [disabled]="!role()" (click)="next()">
        {{ 'common.continue' | transloco }}
        <app-icon name="fwd" [size]="20" />
      </button>
    </div>
  `,
})
export class RoleStepComponent implements OnInit {
  readonly initial = input<SelfRole | null>(null);
  readonly chosen = output<SelfRole>();

  readonly options = ROLE_OPTIONS.map((option) => ({ ...option, key: option.role.toLowerCase() }));
  protected readonly role = signal<SelfRole | null>(null);

  ngOnInit(): void {
    this.role.set(this.initial());
  }

  protected next(): void {
    const role = this.role();
    if (role) this.chosen.emit(role);
  }
}
```

- [ ] **Step 6: Prof, étape 1 « Profil »**

`teacher-profile-step.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { NonNullableFormBuilder, ReactiveFormsModule } from '@angular/forms';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { finalize, switchMap } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { SchoolLevel } from '../../core/api/api.types';
import { MeApi } from '../../core/api/me.api';
import { SessionStore } from '../../core/session/session.store';
import { SUBJECT_CHIPS, SubjectChip } from '../../shared/subject-chips';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { LEVEL_CYCLES } from './onboarding-flow';

/** Prof, étape 1 (obligatoire) : matières, niveaux enseignés, ville. Crée le compte applicatif (rôle TEACHER). */
@Component({
  selector: 'app-teacher-profile-step',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5 px-3" [formGroup]="form" (ngSubmit)="submit()">
      <header>
        <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.teacherProfile' | transloco }}</h2>
        <button type="button" appBtn variant="link" size="sm" class="-ms-4" data-testid="onboarding-change-role" (click)="changeRole.emit()">
          {{ 'onboarding.changeRole' | transloco }}
        </button>
      </header>

      <fieldset class="flex flex-col gap-2">
        <legend class="mb-1.5 text-[15px] font-semibold">{{ 'onboarding.subjectsLabel' | transloco }}</legend>
        <div class="flex flex-wrap gap-2">
          @for (chip of chips; track chip) {
            <button
              type="button"
              class="min-h-11 rounded-full px-4 font-semibold transition"
              [class]="isChipOn(chip) ? 'bg-primary-strong text-white' : 'bg-surface text-ink shadow-field'"
              [attr.aria-pressed]="isChipOn(chip)"
              [attr.data-testid]="'subject-chip-' + chip"
              (click)="toggleChip(chip)"
            >
              {{ 'onboarding.chips.' + chip | transloco }}
            </button>
          }
        </div>
      </fieldset>
      <app-form-field [label]="'onboarding.subjects' | transloco" [hint]="'onboarding.subjectsOther' | transloco">
        <input appField formControlName="subjects" data-testid="onboarding-subjects" />
      </app-form-field>

      <fieldset class="flex flex-col gap-3">
        <legend class="mb-1.5 text-[15px] font-semibold">{{ 'onboarding.levelsLabel' | transloco }} {{ 'common.optional' | transloco }}</legend>
        @for (cycle of cycles; track cycle.key) {
          <div class="flex flex-col gap-1" role="group" [attr.aria-labelledby]="'cycle-' + cycle.key">
            <span class="text-caption font-semibold text-ink-3" [id]="'cycle-' + cycle.key">{{ 'onboarding.cycles.' + cycle.key | transloco }}</span>
            <div class="grid grid-cols-2 gap-x-3 sm:grid-cols-3">
              @for (level of cycle.levels; track level) {
                <label class="flex min-h-11 items-center gap-3">
                  <input
                    type="checkbox"
                    class="size-5 accent-primary"
                    [checked]="levels().has(level)"
                    [attr.data-testid]="'onboarding-level-' + level"
                    (change)="toggleLevel(level)"
                  />
                  <span>{{ 'levels.' + level | transloco }}</span>
                </label>
              }
            </div>
          </div>
        }
      </fieldset>

      <app-form-field [label]="('onboarding.city' | transloco) + ' ' + ('common.optional' | transloco)">
        <input appField formControlName="city" autocomplete="address-level2" data-testid="onboarding-city" />
      </app-form-field>
      <div class="flex items-start gap-3 rounded-2xl bg-success-tint p-4 text-[#1F4A33]">
        <app-icon name="gift" [size]="22" />
        <p>{{ 'onboarding.freeOffer' | transloco }}</p>
      </div>

      @if (error(); as code) {
        <p class="font-semibold text-danger" role="alert" data-testid="onboarding-error">{{ 'errors.' + code | transloco }}</p>
      }
      <button appBtn type="submit" size="lg" [block]="true" data-testid="onboarding-submit" [loading]="submitting()">
        {{ (error() ? 'onboarding.retry' : 'onboarding.create') | transloco }}
      </button>
    </form>
  `,
})
export class TeacherProfileStepComponent {
  readonly done = output<void>();
  readonly changeRole = output<void>();

  private readonly api = inject(MeApi);
  private readonly session = inject(SessionStore);
  private readonly transloco = inject(TranslocoService);
  private readonly fb = inject(NonNullableFormBuilder);

  readonly chips = SUBJECT_CHIPS;
  readonly cycles = LEVEL_CYCLES;
  protected readonly selectedChips = signal<readonly SubjectChip[]>([]);
  protected readonly levels = signal<ReadonlySet<SchoolLevel>>(new Set());
  protected readonly error = signal<string | null>(null);
  protected readonly submitting = signal(false);
  readonly form = this.fb.group({ subjects: [''], city: [''] });

  protected isChipOn(chip: SubjectChip): boolean {
    return this.selectedChips().includes(chip);
  }

  protected toggleChip(chip: SubjectChip): void {
    this.selectedChips.update((list) => (list.includes(chip) ? list.filter((c) => c !== chip) : [...list, chip]));
  }

  protected toggleLevel(level: SchoolLevel): void {
    this.levels.update((set) => {
      const next = new Set(set);
      if (!next.delete(level)) next.add(level);
      return next;
    });
  }

  /** Saisie conservée en cas d'échec : le bouton devient « Réessayer ». */
  protected submit(): void {
    if (this.submitting()) return;
    const v = this.form.getRawValue();
    this.submitting.set(true);
    this.error.set(null);
    this.api
      .onboard({
        role: 'TEACHER',
        subjects: this.subjects(v.subjects),
        levels: [...this.levels()],
        city: v.city.trim() || null,
        bio: null,
        phone: null,
        schoolLevel: null,
        birthYear: null,
      })
      .pipe(switchMap(() => this.session.load()), finalize(() => this.submitting.set(false)))
      .subscribe({ next: () => this.done.emit(), error: (err) => this.fail(errorCode(err)) });
  }

  /** Compte déjà créé (réponse perdue puis nouvel essai, double clic) : on continue l'assistant. */
  private fail(code: string): void {
    if (code === 'ALREADY_ONBOARDED') {
      this.session.load().subscribe({ next: () => this.done.emit(), error: (err) => this.error.set(errorCode(err)) });
      return;
    }
    this.error.set(code);
  }

  /** Puces sélectionnées (libellés traduits) puis matières libres, sans doublon. */
  private subjects(free: string): string[] {
    const chips = this.selectedChips().map((chip) => this.transloco.translate('onboarding.chips.' + chip));
    const typed = free.split(',').map((s) => s.trim()).filter((s) => s.length > 0);
    return [...new Set([...chips, ...typed])];
  }
}
```

- [ ] **Step 7: Prof, étape 2 « Présentation » (photo et texte)**

`avatar-picker.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, inject, input, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { Subscription } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { FilesApi } from '../live/files.api';

/** Mêmes règles que le port AvatarFiles du serveur : JPEG, PNG ou WebP, 5 Mo au plus. */
export const AVATAR_TYPES: readonly string[] = ['image/jpeg', 'image/png', 'image/webp'];
export const AVATAR_MAX_BYTES = 5 * 1024 * 1024;
const BY_EXTENSION: Record<string, string> = { jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp' };

/** Type retenu (navigateur, sinon extension) ou null s'il n'est pas accepté. */
export function avatarTypeOf(file: File): string | null {
  const type = file.type === 'image/jpg' ? 'image/jpeg' : file.type || BY_EXTENSION[file.name.toLowerCase().split('.').pop() ?? ''] || '';
  return AVATAR_TYPES.includes(type) ? type : null;
}

/** Photo de profil : aperçu rond (recadrage centré par object-cover), envoi par le module files avec progression. */
@Component({
  selector: 'app-avatar-picker',
  imports: [TranslocoPipe, AvatarComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex items-center gap-4' },
  template: `
    @if (preview() ?? currentUrl(); as src) {
      <img [src]="src" alt="" class="size-24 shrink-0 rounded-full object-cover object-center shadow-line" data-testid="avatar-preview" (error)="broken.set(true)" [class.hidden]="broken()" />
    }
    @if (!(preview() ?? currentUrl()) || broken()) {
      <app-avatar [name]="name()" tone="teacher" [size]="96" />
    }
    <div class="flex min-w-0 flex-1 flex-col gap-2">
      <label
        class="inline-flex min-h-11 cursor-pointer items-center gap-2 self-start rounded-full bg-surface px-4 font-semibold text-ink shadow-[inset_0_0_0_1px_#CFCAC1] hover:bg-paper has-[:focus-visible]:outline-3 has-[:focus-visible]:outline-offset-3 has-[:focus-visible]:outline-primary"
        [class.opacity-60]="busy()"
      >
        <app-icon name="upload" [size]="18" />
        {{ ((preview() ?? currentUrl()) ? 'onboarding.photo.replace' : 'onboarding.photo.choose') | transloco }}
        <input type="file" class="sr-only" accept="image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp" [disabled]="busy()" data-testid="avatar-input" (change)="pick($event)" />
      </label>
      <p class="text-caption text-ink-3">{{ 'onboarding.photo.hint' | transloco }}</p>
      @if (progress() !== null) {
        <div
          role="progressbar"
          class="h-2 overflow-hidden rounded-full bg-canvas"
          aria-valuemin="0"
          aria-valuemax="100"
          [attr.aria-valuenow]="progress()"
          [attr.aria-valuetext]="'onboarding.photo.uploading' | transloco: { percent: progress() }"
          [attr.aria-label]="'onboarding.photo.progress' | transloco"
        >
          <div class="h-full rounded-full bg-primary transition-[width]" [style.width.%]="progress()"></div>
        </div>
      }
      @if (error(); as key) {
        <p class="text-caption font-semibold text-danger" role="alert" data-testid="avatar-error">{{ key | transloco }}</p>
      }
    </div>
  `,
})
export class AvatarPickerComponent {
  /** Photo déjà enregistrée (MeResponse.avatarUrl). */
  readonly currentUrl = input<string | null>(null);
  /** Nom affiché dans l'avatar de repli (initiales). */
  readonly name = input('');
  /** Identifiant du fichier confirmé (READY), à enregistrer par PUT /api/me/teacher-profile. */
  readonly uploaded = output<string>();

  private readonly files = inject(FilesApi);
  private sub: Subscription | null = null;

  protected readonly preview = signal<string | null>(null);
  protected readonly broken = signal(false);
  protected readonly progress = signal<number | null>(null);
  protected readonly error = signal<string | null>(null);
  readonly busy = computed(() => this.progress() !== null);

  constructor() {
    inject(DestroyRef).onDestroy(() => {
      this.sub?.unsubscribe();
      this.revoke();
    });
  }

  protected pick(event: Event): void {
    const field = event.target as HTMLInputElement;
    const file = field.files?.[0];
    field.value = '';
    if (!file) return;
    const type = avatarTypeOf(file);
    if (!type) return this.error.set('onboarding.photo.badType');
    if (file.size > AVATAR_MAX_BYTES) return this.error.set('onboarding.photo.tooLarge');
    this.error.set(null);
    this.revoke();
    this.broken.set(false);
    this.preview.set(URL.createObjectURL(file));
    this.progress.set(0);
    this.sub?.unsubscribe();
    this.sub = this.files.upload(file, type).subscribe({
      next: (step) => {
        this.progress.set(step.progress);
        if (step.file) this.uploaded.emit(step.file.id);
      },
      error: (e) => {
        this.progress.set(null);
        this.revoke();
        this.error.set(this.messageKey(errorCode(e)));
      },
      complete: () => this.progress.set(null),
    });
  }

  private messageKey(code: string): string {
    if (code === 'FILE_TOO_LARGE') return 'onboarding.photo.tooLarge';
    if (code === 'FILE_TYPE_NOT_ALLOWED') return 'onboarding.photo.badType';
    return 'errors.' + code;
  }

  private revoke(): void {
    const url = this.preview();
    if (url) URL.revokeObjectURL(url);
    this.preview.set(null);
  }
}
```

`teacher-intro-step.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, output, signal, viewChild } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { MeApi } from '../../core/api/me.api';
import { SessionStore } from '../../core/session/session.store';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { AvatarPickerComponent } from './avatar-picker.component';

const BIO_MAX = 500;

/** Prof, étape 2 (facultative) : photo et présentation → PUT /api/me/teacher-profile. */
@Component({
  selector: 'app-teacher-intro-step',
  imports: [TranslocoPipe, AvatarPickerComponent, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="flex flex-col gap-5 px-3">
      <header>
        <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.intro.title' | transloco }}</h2>
        <p class="mt-1 text-ink-2">{{ 'onboarding.intro.text' | transloco }}</p>
      </header>

      <app-avatar-picker [currentUrl]="me()?.avatarUrl ?? null" [name]="me()?.displayName ?? ''" (uploaded)="avatarFileId.set($event)" />

      @if (askBio()) {
        <app-form-field [label]="('onboarding.intro.bio' | transloco) + ' ' + ('common.optional' | transloco)" [hint]="'onboarding.intro.bioHint' | transloco">
          <textarea appField rows="5" dir="auto" [maxLength]="bioMax" data-testid="onboarding-bio" [value]="bio()" (input)="bio.set($any($event.target).value)"></textarea>
        </app-form-field>
        <p class="-mt-3 text-end text-caption text-ink-3" aria-live="polite"><bdi dir="ltr">{{ bio().length }}/{{ bioMax }}</bdi></p>
      }

      @if (error(); as code) {
        <p class="font-semibold text-danger" role="alert" data-testid="onboarding-error">{{ 'errors.' + code | transloco }}</p>
      }
      <button type="button" appBtn size="lg" [block]="true" data-testid="onboarding-intro-save" [loading]="saving()" [disabled]="uploading()" (click)="save()">
        {{ (error() ? 'onboarding.retry' : 'common.continue') | transloco }}
      </button>
      <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-skip" (click)="done.emit()">
        {{ 'onboarding.skip' | transloco }}
      </button>
    </div>
  `,
})
export class TeacherIntroStepComponent {
  readonly done = output<void>();

  private readonly api = inject(MeApi);
  private readonly session = inject(SessionStore);

  readonly bioMax = BIO_MAX;
  protected readonly me = this.session.me;
  /** Présentation demandée seulement si elle manque encore (reprise : une présentation existante n'est pas réaffichée vide). */
  protected readonly askBio = computed(() => this.me()?.profileCompletion.missing.includes('bio') ?? true);
  protected readonly bio = signal('');
  protected readonly avatarFileId = signal<string | null>(null);
  protected readonly saving = signal(false);
  /** Envoi de la photo en cours : on attend sa confirmation avant d'enregistrer. */
  private readonly picker = viewChild(AvatarPickerComponent);
  protected readonly uploading = computed(() => this.picker()?.busy() ?? false);
  protected readonly error = signal<string | null>(null);

  protected save(): void {
    if (this.saving()) return;
    const bio = this.bio().trim();
    const avatarFileId = this.avatarFileId();
    if (!bio && !avatarFileId) {
      this.done.emit();
      return;
    }
    this.saving.set(true);
    this.error.set(null);
    this.api
      .updateTeacherProfile({ bio: bio || null, avatarFileId, subjects: null, levels: null, city: null })
      .pipe(finalize(() => this.saving.set(false)))
      .subscribe({
        next: (me) => {
          this.session.me.set(me);
          this.done.emit();
        },
        error: (err) => this.error.set(errorCode(err)),
      });
  }
}
```

- [ ] **Step 8: Prof, étape 3 « Premier groupe »**

`teacher-group-step.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { finalize } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { GroupView, SchoolLevel } from '../../core/api/api.types';
import { SCHOOL_LEVELS } from '../../shared/school-levels';
import { SUBJECT_CHIPS, SubjectChip } from '../../shared/subject-chips';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { GroupCreatedComponent } from '../teacher/group-created.component';
import { TeacherApi } from '../teacher/teacher.api';

/** Prof, étape 3 (facultative) : création de groupe en version courte (nom, matière, niveau), puis lien d'invitation. */
@Component({
  selector: 'app-teacher-group-step',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, GroupCreatedComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (created(); as group) {
      <app-group-created [group]="group" (viewGroups)="done.emit()" />
    } @else {
      <form class="flex flex-col gap-5 px-3" [formGroup]="form" (ngSubmit)="create()">
        <header>
          <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.group.title' | transloco }}</h2>
          <p class="mt-1 text-ink-2">{{ 'onboarding.group.text' | transloco }}</p>
        </header>
        <app-form-field [label]="'teacher.form.name' | transloco" [hint]="'teacher.form.nameHint' | transloco">
          <input appField formControlName="name" data-testid="onboarding-group-name" />
        </app-form-field>
        <div class="flex flex-col gap-2">
          <app-form-field [label]="'teacher.form.subject' | transloco">
            <input appField formControlName="subject" data-testid="onboarding-group-subject" />
          </app-form-field>
          <div class="flex flex-wrap gap-2">
            @for (chip of chips; track chip) {
              <button
                type="button"
                class="min-h-11 rounded-full px-4 font-semibold transition"
                [class]="isChipOn(chip) ? 'bg-primary-strong text-white' : 'bg-surface text-ink shadow-field'"
                [attr.aria-pressed]="isChipOn(chip)"
                (click)="toggleChip(chip)"
              >
                {{ 'onboarding.chips.' + chip | transloco }}
              </button>
            }
          </div>
        </div>
        <app-form-field [label]="'teacher.form.level' | transloco">
          <select appField formControlName="level" data-testid="onboarding-group-level">
            <option value="">—</option>
            @for (level of levels; track level) {
              <option [value]="level">{{ 'levels.' + level | transloco }}</option>
            }
          </select>
        </app-form-field>
        @if (error(); as code) {
          <p class="font-semibold text-danger" role="alert" data-testid="onboarding-error">{{ 'errors.' + code | transloco }}</p>
        }
        <button type="submit" appBtn size="lg" [block]="true" [loading]="submitting()" [disabled]="form.invalid" data-testid="onboarding-group-submit">
          {{ (error() ? 'onboarding.retry' : 'onboarding.group.create') | transloco }}
        </button>
        <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-skip" (click)="done.emit()">
          {{ 'onboarding.skip' | transloco }}
        </button>
      </form>
    }
  `,
})
export class TeacherGroupStepComponent {
  readonly done = output<void>();

  private readonly api = inject(TeacherApi);
  private readonly transloco = inject(TranslocoService);
  private readonly fb = inject(NonNullableFormBuilder);

  readonly chips = SUBJECT_CHIPS;
  readonly levels = SCHOOL_LEVELS;
  protected readonly created = signal<GroupView | null>(null);
  protected readonly submitting = signal(false);
  protected readonly error = signal<string | null>(null);
  readonly form = this.fb.group({
    name: ['', [Validators.required, Validators.maxLength(80)]],
    subject: ['', Validators.maxLength(60)],
    level: [''],
  });
  private readonly subjectValue = toSignal(this.form.controls.subject.valueChanges, { initialValue: '' });

  protected isChipOn(chip: SubjectChip): boolean {
    return this.subjectValue() === this.chipLabel(chip);
  }

  /** Sélection unique, comme le formulaire complet de la liste des groupes. */
  protected toggleChip(chip: SubjectChip): void {
    this.form.controls.subject.setValue(this.isChipOn(chip) ? '' : this.chipLabel(chip));
  }

  /** PLAN_LIMIT_REACHED (offre FREE) : message existant errors.PLAN_LIMIT_REACHED. */
  protected create(): void {
    if (this.form.invalid || this.submitting()) return;
    const v = this.form.getRawValue();
    this.submitting.set(true);
    this.error.set(null);
    this.api
      .createGroup({
        name: v.name.trim(),
        type: 'GROUP',
        subject: v.subject.trim() || null,
        level: (v.level || null) as SchoolLevel | null,
        color: null,
        emoji: null,
        scheduleText: null,
        requireApproval: false,
        leaderboardVisible: null,
      })
      .pipe(finalize(() => this.submitting.set(false)))
      .subscribe({ next: (group) => this.created.set(group), error: (err) => this.error.set(errorCode(err)) });
  }

  private chipLabel(chip: SubjectChip): string {
    return this.transloco.translate('onboarding.chips.' + chip);
  }
}
```

- [ ] **Step 9: Orchestrateur `onboarding.page.ts` (Review Focus 5)**

Remplacer tout le fichier. Les étapes parent et élève, et l'écran d'arrêt, sont branchés à la tâche 5 (entre les deux tâches, un parent ou un élève voit l'écran de chargement : ne pas livrer la branche dans cet état).

```ts
import { ChangeDetectionStrategy, Component, computed, DestroyRef, inject, signal } from '@angular/core';
import { ActivatedRoute, Router } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { AuthService } from '../../core/auth/auth.service';
import { homeFor } from '../../core/auth/guards';
import { PendingNavigation } from '../../core/session/pending-navigation';
import { PreferredRole } from '../../core/session/preferred-role';
import { SessionStore } from '../../core/session/session.store';
import { SelfRole } from '../../shared/role-options';
import { ButtonComponent } from '../../shared/ui/button.component';
import { ConfettiComponent } from '../../shared/ui/confetti.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { IconComponent } from '../../shared/ui/icon.component';
import { PopDirective } from '../../shared/ui/pop.directive';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { StepperBarComponent } from '../../shared/ui/stepper-bar.component';
import { TopBarComponent } from '../../shared/ui/top-bar.component';
import { isPriorityDestination, primaryRole, resumeStep, StepId, STEPS } from './onboarding-flow';
import { RoleStepComponent } from './role-step.component';
import { TeacherGroupStepComponent } from './teacher-group-step.component';
import { TeacherIntroStepComponent } from './teacher-intro-step.component';
import { TeacherProfileStepComponent } from './teacher-profile-step.component';

type Screen = 'loading' | 'role' | 'step' | 'young' | 'done';

/** Délai avant la redirection automatique vers l'espace du rôle (écran final, confettis). */
const DONE_REDIRECT_MS = 2500;

/**
 * Assistant d'arrivée (spec §3). `/onboarding` (comptes sans rôle) : rôle tiré du claim desired_role, puis de la
 * préférence locale, sinon écran de choix. `/welcome` (data.resume) : reprise des étapes facultatives encore utiles
 * (carte « Termine ton profil »). Le compte applicatif est créé à la validation de la 1re étape.
 */
@Component({
  selector: 'app-onboarding-page',
  imports: [
    TranslocoPipe, ButtonComponent, ConfettiComponent, FocusOnInitDirective, IconComponent, PopDirective, SkeletonComponent, StepperBarComponent,
    TopBarComponent, RoleStepComponent, TeacherProfileStepComponent, TeacherIntroStepComponent, TeacherGroupStepComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <section class="mx-auto flex max-w-xl flex-col gap-5">
      <app-top-bar [title]="'onboarding.welcome' | transloco" [backable]="canGoBack()" (back)="back()" />
      @if (stepNumber() > 0) {
        <app-stepper-bar class="px-3" data-testid="onboarding-stepper" [step]="stepNumber()" [total]="steps().length" />
      }

      @switch (screen()) {
        @case ('loading') {
          <div class="flex flex-col gap-3 px-3" role="status" [attr.aria-label]="'onboarding.welcome' | transloco">
            <app-skeleton h="32" r="10" w="70%" />
            <app-skeleton h="96" r="20" />
            <app-skeleton h="96" r="20" />
          </div>
        }
        @case ('role') {
          <app-role-step [initial]="role()" (chosen)="chooseRole($event)" />
        }
        @case ('done') {
          <div class="flex flex-col items-center gap-4 px-6 py-8 text-center" data-testid="onboarding-done">
            <app-confetti [trigger]="true" />
            <span appPop="scale" class="flex size-20 items-center justify-center rounded-full bg-success text-white">
              <app-icon name="check" [size]="44" [strokeWidth]="3" />
            </span>
            <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.done.title' | transloco }}</h2>
            <p class="text-ink-2" role="status">{{ 'onboarding.done.text' | transloco }}</p>
            <button type="button" appBtn size="lg" [block]="true" data-testid="onboarding-go" (click)="go()">
              {{ 'onboarding.done.go' | transloco }}
              <app-icon name="fwd" [size]="20" />
            </button>
          </div>
        }
        @default {
          @switch (step()) {
            @case ('teacher-profile') {
              <app-teacher-profile-step (done)="firstStepDone()" (changeRole)="showRoles()" />
            }
            @case ('teacher-intro') {
              <app-teacher-intro-step (done)="advance()" />
            }
            @case ('teacher-group') {
              <app-teacher-group-step (done)="advance()" />
            }
          }
        }
      }
    </section>
  `,
})
export class OnboardingPage {
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);
  private readonly auth = inject(AuthService);
  private readonly session = inject(SessionStore);
  private readonly pending = inject(PendingNavigation);
  private readonly preferred = inject(PreferredRole);

  /** /welcome : reprise des étapes facultatives (compte déjà créé). */
  protected readonly resume = this.route.snapshot.data['resume'] === true;
  protected readonly screen = signal<Screen>('loading');
  protected readonly role = signal<SelfRole | null>(null);
  protected readonly step = signal<StepId | null>(null);
  /** Vrai si le rôle a été choisi sur l'écran de choix : « Retour » y ramène depuis la 1re étape. */
  private readonly rolePicked = signal(false);
  /** Adresse à ouvrir à la fin (onboardedGuard l'a mémorisée), hors invitation / consentement ouverts dès la 1re étape. */
  private destination: string | null = null;
  private redirectTimer: ReturnType<typeof setTimeout> | undefined;

  protected readonly steps = computed(() => {
    const role = this.role();
    return role ? STEPS[role] : [];
  });
  protected readonly stepNumber = computed(() => {
    const step = this.step();
    return this.screen() === 'step' && step ? this.steps().indexOf(step) + 1 : 0;
  });
  /** Retour possible tant que l'étape précédente reste modifiable (jamais vers une 1re étape déjà validée). */
  protected readonly canGoBack = computed(() => {
    const step = this.step();
    if (this.screen() === 'young') return true;
    if (this.screen() !== 'step' || !step) return false;
    if (step === 'teacher-group') return true;
    return !this.resume && this.rolePicked() && this.steps()[0] === step;
  });

  constructor() {
    inject(DestroyRef).onDestroy(() => clearTimeout(this.redirectTimer));
    if (this.resume) this.startResume();
    else this.startFirstRun();
  }

  private startFirstRun(): void {
    this.auth.desiredRole().subscribe((desired) => {
      const role = desired ?? this.preferred.get();
      if (role) this.open(role, STEPS[role][0]);
      else this.screen.set('role');
    });
  }

  private startResume(): void {
    const me = this.session.me();
    const role = me ? primaryRole(me.roles) : null;
    const step = me && role ? resumeStep(role, me.profileCompletion.missing) : null;
    if (!role || !step) {
      this.router.navigateByUrl(homeFor(me?.roles ?? []), { replaceUrl: true });
      return;
    }
    this.open(role, step);
  }

  protected chooseRole(role: SelfRole): void {
    this.rolePicked.set(true);
    this.open(role, STEPS[role][0]);
  }

  protected showRoles(): void {
    this.rolePicked.set(true);
    this.step.set(null);
    this.screen.set('role');
  }

  /** 1re étape validée : compte créé. Une invitation ou un consentement en attente est ouvert tout de suite. */
  protected firstStepDone(): void {
    this.preferred.clear();
    const next = this.pending.consume();
    if (isPriorityDestination(next)) {
      this.router.navigateByUrl(next);
      return;
    }
    this.destination = next;
    this.advance();
  }

  protected advance(): void {
    const role = this.role();
    const step = this.step();
    if (!role || !step) return;
    const following = STEPS[role][STEPS[role].indexOf(step) + 1];
    const missing = this.session.me()?.profileCompletion.missing ?? [];
    // en reprise, le premier groupe n'est proposé que s'il manque encore
    const useful = !!following && (!this.resume || following !== 'teacher-group' || missing.includes('group'));
    if (useful) this.open(role, following);
    else this.finish();
  }

  protected back(): void {
    const role = this.role();
    if (!role) return;
    if (this.screen() === 'young') {
      this.open(role, STEPS[role][0]);
    } else if (this.step() === 'teacher-group') {
      this.open(role, 'teacher-intro');
    } else {
      this.showRoles();
    }
  }

  protected tooYoung(): void {
    this.preferred.clear();
    this.screen.set('young');
  }

  private finish(): void {
    this.screen.set('done');
    this.step.set(null);
    this.redirectTimer = setTimeout(() => this.go(), DONE_REDIRECT_MS);
  }

  protected go(): void {
    clearTimeout(this.redirectTimer);
    this.router.navigateByUrl(this.destination ?? homeFor(this.session.roles()));
  }

  private open(role: SelfRole, step: StepId): void {
    this.role.set(role);
    this.step.set(step);
    this.screen.set('step');
  }
}
```

Relecture (Review Focus 5) :
- la 1ʳᵉ étape est la seule à appeler `POST /api/me/onboarding` ; `ALREADY_ONBOARDED` → session rechargée et assistant poursuivi (`fail()` des composants d'étape) ;
- `canGoBack` ne ramène jamais vers une 1ʳᵉ étape validée ; en reprise (`/welcome`), aucun retour vers l'écran de rôle ;
- `firstStepDone()` ouvre tout de suite `/join/…` ou `/consent/…` ; sinon l'adresse mémorisée est gardée pour `go()` ;
- le minuteur de redirection est annulé à la destruction de la page.

- [ ] **Step 10: Route de reprise `/welcome`**

```diff
--- a/src/app/app.routes.ts
+++ b/src/app/app.routes.ts
@@ -21,6 +21,13 @@
     loadComponent: () => import('./features/onboarding/onboarding.page').then((m) => m.OnboardingPage),
   },
   {
+    // reprise de l'assistant (carte « Termine ton profil ») : compte déjà créé
+    path: 'welcome',
+    canActivate: [authGuard, onboardedGuard],
+    data: { resume: true },
+    loadComponent: () => import('./features/onboarding/onboarding.page').then((m) => m.OnboardingPage),
+  },
+  {
     path: 'teacher',
     canActivate: [authGuard, onboardedGuard, roleGuard('TEACHER')],
     children: [
```

- [ ] **Step 11: Textes FR et AR**

Fusion sans écraser de clé existante (outil temporaire, non commité) :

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

Créer `"${TMPDIR:-/tmp}/i18n-t4-fr.json"` :

```json
{
  "onboarding": {
    "changeRole": "Ce n’est pas mon profil : changer",
    "retry": "Réessayer",
    "skip": "Passer cette étape",
    "levelsLabel": "Niveaux enseignés",
    "cycles": { "primary": "Primaire", "basic": "Collège (enseignement de base)", "secondary": "Lycée" },
    "intro": {
      "title": "Présentez-vous",
      "text": "Une photo et quelques mots rassurent les parents et les élèves.",
      "bio": "Présentation",
      "bioHint": "Votre parcours, votre façon d’enseigner, vos disponibilités…"
    },
    "photo": {
      "choose": "Choisir une photo",
      "replace": "Changer de photo",
      "hint": "JPEG, PNG ou WebP, 5 Mo au maximum.",
      "tooLarge": "Photo trop lourde : 5 Mo au maximum.",
      "badType": "Format non accepté : JPEG, PNG ou WebP.",
      "uploading": "Envoi de la photo : {{percent}} %",
      "progress": "Envoi de la photo"
    },
    "group": {
      "title": "Votre premier groupe",
      "text": "Créez-le maintenant : vous recevrez un lien à envoyer à vos élèves.",
      "create": "Créer le groupe"
    },
    "done": {
      "title": "C’est prêt !",
      "text": "Direction votre espace…",
      "go": "Aller à mon espace"
    }
  }
}
```

Créer `"${TMPDIR:-/tmp}/i18n-t4-ar.json"` :

```json
{
  "onboarding": {
    "changeRole": "ليس هذا ملفي: تغيير",
    "retry": "إعادة المحاولة",
    "skip": "تخطّي هذه الخطوة",
    "levelsLabel": "المستويات التي أدرّسها",
    "cycles": { "primary": "الابتدائي", "basic": "الإعدادي (التعليم الأساسي)", "secondary": "الثانوي" },
    "intro": {
      "title": "قدّم نفسك",
      "text": "صورة وبضع كلمات تطمئن الأولياء والتلاميذ.",
      "bio": "التقديم",
      "bioHint": "مسيرتك، طريقتك في التدريس، أوقاتك المتاحة…"
    },
    "photo": {
      "choose": "اختيار صورة",
      "replace": "تغيير الصورة",
      "hint": "JPEG أو PNG أو WebP، 5 ميغابايت على الأكثر.",
      "tooLarge": "الصورة كبيرة جدًا: 5 ميغابايت على الأكثر.",
      "badType": "صيغة غير مقبولة: JPEG أو PNG أو WebP.",
      "uploading": "إرسال الصورة: {{percent}} %",
      "progress": "إرسال الصورة"
    },
    "group": {
      "title": "مجموعتك الأولى",
      "text": "أنشئها الآن: ستحصل على رابط ترسله إلى تلاميذك.",
      "create": "إنشاء المجموعة"
    },
    "done": {
      "title": "كل شيء جاهز!",
      "text": "نتوجّه إلى مساحتك…",
      "go": "الذهاب إلى مساحتي"
    }
  }
}
```

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/fr.json "${TMPDIR:-/tmp}/i18n-t4-fr.json"
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/ar.json "${TMPDIR:-/tmp}/i18n-t4-ar.json"
git -C /Users/amine/Desktop/elearn/elearn-frontend diff --stat public/i18n   # seulement des ajouts (+ la virgule de la ligne précédant chaque ajout)
```

- [ ] **Step 12: Build**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected : build réussi, sans avertissement de budget ; `Initial total` ≈ **568,2 kB** (+1,05 kB mesuré : `AuthService`, `MeApi`) ; l'assistant est dans le chunk paresseux de `onboarding-page`.

- [ ] **Step 13: Vérification manuelle**

Avec le Keycloak de dev actuel (thème pas encore monté, `desired_role` absent tant que le realm n'est pas réappliqué) :
- accueil → « Prof » : l'URL ouverte se termine par `/protocol/openid-connect/registrations?…&role=TEACHER` (page d'inscription de Keycloak, plus la page de connexion) ;
- nouveau compte → `/onboarding` : sans claim, la préférence locale « Prof » ouvre l'étape 1 (« Étape 1 sur 3 ») ; « Ce n'est pas mon profil : changer » → écran de rôle ; « Retour » revient à l'étape 1 ;
- étape 1 validée → étape 2 (pas de retour possible vers l'étape 1) ; photo de 6 Mo → « Photo trop lourde » ; photo valide → aperçu rond, « Continuer » attend la fin de l'envoi ;
- étape 3 : groupe créé → écran « Groupe créé » ; « Voir mes groupes » → « C'est prêt ! », confettis, redirection vers `/teacher` après 2,5 s ;
- recharger `/welcome` avec ce compte : redirection vers `/teacher` (plus rien à faire si photo, présentation et groupe sont là) ;
- en arabe : barre d'étapes, flèches et champs en RTL.

- [ ] **Step 14: Commit**

```bash
git -C /Users/amine/Desktop/elearn/elearn-frontend add src/app/core/api/me.api.ts src/app/core/auth/auth.service.ts src/app/shared/ui/stepper-bar.component.ts src/app/app.routes.ts \
  src/app/features/onboarding/onboarding-flow.ts src/app/features/onboarding/role-step.component.ts src/app/features/onboarding/teacher-profile-step.component.ts \
  src/app/features/onboarding/avatar-picker.component.ts src/app/features/onboarding/teacher-intro-step.component.ts src/app/features/onboarding/teacher-group-step.component.ts \
  src/app/features/onboarding/onboarding.page.ts public/i18n/fr.json public/i18n/ar.json
git -C /Users/amine/Desktop/elearn/elearn-frontend commit -m "feat(onboarding): assistant d'arrivée par étapes (choix du rôle, étapes prof) et inscription avec rôle pré-sélectionné" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Task 5: Frontend — étapes parent et élève, formulaires enfant partagés, accueil (« Je suis… » avec pré-sélection), carte « Pour bien démarrer » / « Termine ton profil », i18n

**Files:**
- Create: `elearn-frontend/src/app/features/parent/child-create-form.component.ts`, `child-link-form.component.ts`
- Create: `elearn-frontend/src/app/features/onboarding/parent-contact-step.component.ts`, `parent-children-step.component.ts`, `student-profile-step.component.ts`, `student-join-step.component.ts`, `young-stop.component.ts`, `getting-started.component.ts`
- Modify: `elearn-frontend/src/app/features/onboarding/onboarding.page.ts`
- Modify: `elearn-frontend/src/app/features/parent/children.page.ts`
- Modify: `elearn-frontend/src/app/features/teacher/groups-list.page.ts`
- Modify: `elearn-frontend/src/app/features/student/my-groups.page.ts`
- Modify: `elearn-frontend/src/app/features/home/home.page.ts`, `elearn-frontend/src/app/features/join/join.page.ts`
- Modify: `elearn-frontend/public/i18n/fr.json`, `elearn-frontend/public/i18n/ar.json`

**Interfaces:**
- Consumes :
  - tâche 4 : `OnboardingPage` (`firstStepDone()`, `advance()`, `showRoles()`, `tooYoung()`), `isUnderSelfRegistrationAge`, `tunisianDigits`, `AuthService.register(role)`, `toSelfRole`, clés `onboarding.retry`, `onboarding.skip`, `onboarding.changeRole` ;
  - tâche 3 : `Me.profileCompletion`, `Me.id` ;
  - existant : `ParentApi.{children, createChild, redeemCode}`, `ChildCredentials`, `ChildSummary`, `CredentialsCardComponent` (`[name] [username] [pin] [withDone] (done)`), `MeApi.onboard`, `typedJoinCode`, `finalizeJoinCode`, `joinTarget` (`features/student/student-tone.ts`), `ToastService.{success,error}`, `AuthService.logout()`, clés `parent.*`, `student.join`, `student.joinCode`, `student.codeHint`, `onboarding.young.*`, `common.back`, `common.retry`.
- Produces :
  - `app-child-create-form` (`[defaultLastName]`, `(created): CreatedChild`) avec `interface CreatedChild { credentials: ChildCredentials; child: ChildSummary }` ; `app-child-link-form` (`(linked): ChildSummary`) ;
  - `app-parent-contact-step` (`(done)`, `(changeRole)`), `app-parent-children-step` (`(done)`), `app-student-profile-step` (`(done)`, `(tooYoung)`, `(changeRole)`), `app-student-join-step` (`(done)`), `app-young-stop`, fonction `parentInviteUrl(origin) : string` (`<origin>/?role=PARENT`) ;
  - `app-getting-started` (`[items]: readonly StartItem[]`, `(act): string`) avec `interface StartItem { id: string; labelKey: string; done: boolean }` ; clé locale `elearn.gettingStarted.dismissed.<userId>` ;
  - `HomePage.suggested` (lecture de `?role=`) ; `JoinPage.register()` → `auth.register('STUDENT')`, `registerParent()` → `auth.register('PARENT')` ;
  - `data-testid` nouveaux : `onboarding-add-child`, `onboarding-link-child`, `onboarding-child`, `onboarding-children-done`, `onboarding-children-back`, `onboarding-children-retry`, `onboarding-young`, `onboarding-share-parent`, `onboarding-join-code`, `onboarding-join-submit`, `getting-started`, `getting-started-dismiss`, `getting-started-<id>`, `getting-started-done-<id>` ; conservés : `onboarding-phone`, `onboarding-level`, `onboarding-birthyear`, `onboarding-submit`, `onboarding-error`, `onboarding-parent-here`, `child-*`, `link-*`, `parent-error`, `credentials-title` ;
  - clés i18n : `home.suggested`, `onboarding.phoneInvalid`, `onboarding.children.{title,text,empty,create,link,done}`, `onboarding.join.{title,text,reminder}`, `onboarding.young.{share,shareText,copied,copyFailed}`, `start.{title,finishTitle,dismiss,doneSr,allDone}`, `start.items.{profile,group,student,child,join}`.

- [ ] **Step 1: Formulaires enfant partagés**

Extraits tels quels de `children.page.ts` (gabarit, validateurs, `data-testid`, clés i18n). `child-create-form.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, inject, input, OnInit, output, signal } from '@angular/core';
import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { ChildCredentials, ChildSummary, SchoolLevel } from '../../core/api/api.types';
import { SCHOOL_LEVELS } from '../../shared/school-levels';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { ParentApi } from './parent.api';

export interface CreatedChild {
  credentials: ChildCredentials;
  child: ChildSummary;
}

/**
 * Création du compte d'un enfant (moins de 15 ans, règle serveur existante) : formulaire de « Mes enfants », réutilisé
 * par l'assistant d'arrivée du parent. Émet les identifiants à afficher et la ligne à ajouter à la liste.
 */
@Component({
  selector: 'app-child-create-form',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5" [formGroup]="childForm" (ngSubmit)="createChild()">
      <app-form-field [label]="'parent.form.name' | transloco">
        <input appField formControlName="displayName" autocomplete="off" data-testid="child-name" />
      </app-form-field>
      <app-form-field
        [label]="'parent.form.lastName' | transloco"
        [hint]="'parent.form.lastNameHint' | transloco"
        [error]="childForm.hasError('nameTooLong') ? ('parent.form.nameTooLong' | transloco) : ''"
      >
        <input appField formControlName="lastName" autocomplete="off" data-testid="child-lastname" />
      </app-form-field>
      <app-form-field [label]="'parent.form.level' | transloco">
        <select appField formControlName="schoolLevel" data-testid="child-level">
          <option value="">—</option>
          @for (level of levels; track level) {
            <option [value]="level">{{ 'levels.' + level | transloco }}</option>
          }
        </select>
      </app-form-field>
      <app-form-field [label]="'parent.form.birthYear' | transloco">
        <input appField type="number" inputmode="numeric" dir="ltr" formControlName="birthYear" data-testid="child-birthyear" />
      </app-form-field>

      <p class="flex gap-3 rounded-tile bg-primary-tint p-3.5 text-small text-primary-strong">
        <app-icon name="id-card" [size]="22" class="mt-0.5 shrink-0" />
        <span>{{ 'parent.form.cardInfo' | transloco }}</span>
      </p>

      @if (error(); as code) {
        <p class="text-caption font-semibold text-danger" role="alert" data-testid="parent-error">{{ 'errors.' + code | transloco }}</p>
      }
      <div class="sticky bottom-0 z-10 -mx-4 bg-canvas/95 px-4 pt-3 pb-[calc(12px+env(safe-area-inset-bottom))] lg:static lg:mx-0 lg:bg-transparent lg:px-0 lg:pb-3">
        <button type="submit" appBtn size="lg" [block]="true" [loading]="submitting()" [disabled]="childForm.invalid" data-testid="child-submit">
          {{ 'parent.form.create' | transloco }}
        </button>
      </div>
    </form>
  `,
})
export class ChildCreateFormComponent implements OnInit {
  /** Nom de famille proposé (celui du parent, s'il est déductible). */
  readonly defaultLastName = input('');
  readonly created = output<CreatedChild>();

  private readonly api = inject(ParentApi);
  private readonly fb = inject(NonNullableFormBuilder);

  readonly levels = SCHOOL_LEVELS;
  protected readonly error = signal<string | null>(null);
  protected readonly submitting = signal(false);
  readonly childForm = this.fb.group({
    displayName: ['', [Validators.required, Validators.maxLength(40)]],
    lastName: ['', Validators.maxLength(40)],
    schoolLevel: ['', Validators.required],
    birthYear: this.fb.control<number | null>(null, Validators.required),
  }, { validators: (g) => (`${g.get('displayName')?.value ?? ''} ${g.get('lastName')?.value ?? ''}`.trim().length > 60 ? { nameTooLong: true } : null) });

  ngOnInit(): void {
    this.childForm.controls.lastName.setValue(this.defaultLastName());
  }

  protected createChild(): void {
    if (this.childForm.invalid || this.submitting()) return;
    const v = this.childForm.getRawValue();
    const displayName = `${v.displayName.trim()} ${v.lastName.trim()}`.trim();
    const schoolLevel = v.schoolLevel as SchoolLevel;
    const birthYear = v.birthYear ?? 0;
    this.submitting.set(true);
    this.error.set(null);
    this.api
      .createChild({ displayName, schoolLevel, birthYear })
      .pipe(finalize(() => this.submitting.set(false)))
      .subscribe({
        next: (credentials) =>
          this.created.emit({
            credentials,
            child: { studentId: credentials.studentId, displayName: credentials.displayName, schoolLevel, birthYear, managedByParent: true, username: credentials.username },
          }),
        error: (err) => this.error.set(errorCode(err)),
      });
  }
}
```

`child-link-form.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { ChildSummary } from '../../core/api/api.types';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { ParentApi } from './parent.api';

/** Liaison d'un enfant déjà inscrit par son code parent (8 caractères) : « Mes enfants » et assistant d'arrivée. */
@Component({
  selector: 'app-child-link-form',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FormFieldComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5" [formGroup]="linkForm" (ngSubmit)="link()">
      <p class="text-ink-2">{{ 'parent.link.text' | transloco }}</p>
      <app-form-field [label]="'parent.link.code' | transloco" [hint]="'parent.link.hint' | transloco">
        <input
          appField
          formControlName="code"
          dir="ltr"
          maxlength="8"
          autocomplete="off"
          autocapitalize="characters"
          spellcheck="false"
          class="min-h-16 rounded-2xl text-center font-display text-[28px] tracking-[.12em] uppercase"
          data-testid="link-code"
        />
      </app-form-field>
      @if (error(); as code) {
        <p class="text-caption font-semibold text-danger" role="alert" data-testid="parent-error">{{ 'errors.' + code | transloco }}</p>
      }
      <button type="submit" appBtn size="lg" [block]="true" [loading]="linking()" [disabled]="linkForm.invalid" data-testid="link-submit">
        {{ 'parent.link.action' | transloco }}
      </button>
    </form>
  `,
})
export class ChildLinkFormComponent {
  readonly linked = output<ChildSummary>();

  private readonly api = inject(ParentApi);
  private readonly fb = inject(NonNullableFormBuilder);

  protected readonly error = signal<string | null>(null);
  protected readonly linking = signal(false);
  readonly linkForm = this.fb.group({ code: ['', [Validators.required, Validators.minLength(8), Validators.maxLength(8)]] });

  protected link(): void {
    if (this.linkForm.invalid || this.linking()) return;
    this.linking.set(true);
    this.error.set(null);
    this.api
      .redeemCode(this.linkForm.getRawValue().code.trim())
      .pipe(finalize(() => this.linking.set(false)))
      .subscribe({ next: (child) => this.linked.emit(child), error: (err) => this.error.set(errorCode(err)) });
  }
}
```

- [ ] **Step 2: « Mes enfants » utilise les formulaires partagés et la carte**

`children.page.ts` (le formulaire « add » et le formulaire « link » deviennent les deux composants ; `submitting` reste pour la réinitialisation du PIN ; carte `app-getting-started` avec l'action « Ajouter mon enfant ») :

```diff
--- a/src/app/features/parent/children.page.ts
+++ b/src/app/features/parent/children.page.ts
@@ -1,13 +1,11 @@
 import { DOCUMENT } from '@angular/common';
 import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
-import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
 import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
 import { finalize } from 'rxjs';
 import { errorCode } from '../../core/api/api-error';
-import { ChildCredentials, ChildSummary, MembershipView, SchoolLevel } from '../../core/api/api.types';
+import { ChildCredentials, ChildSummary, MembershipView } from '../../core/api/api.types';
 import { ShellLayout } from '../../core/layout/shell-layout';
 import { SessionStore } from '../../core/session/session.store';
-import { SCHOOL_LEVELS } from '../../shared/school-levels';
 import { AvatarComponent } from '../../shared/ui/avatar.component';
 import { BadgeComponent } from '../../shared/ui/badge.component';
 import { ButtonComponent } from '../../shared/ui/button.component';
@@ -15,7 +13,6 @@
 import { EmptyStateComponent } from '../../shared/ui/empty-state.component';
 import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
 import { CredentialsCardComponent } from '../../shared/ui/credentials-card.component';
-import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
 import { IconComponent } from '../../shared/ui/icon.component';
 import { PopDirective } from '../../shared/ui/pop.directive';
 import { SheetService } from '../../shared/ui/sheet.service';
@@ -23,6 +20,9 @@
 import { ToastService } from '../../shared/ui/toast.service';
 import { TopBarComponent } from '../../shared/ui/top-bar.component';
 import { ChildCoursesComponent } from '../courses/child-courses.component';
+import { GettingStartedComponent, StartItem } from '../onboarding/getting-started.component';
+import { ChildCreateFormComponent, CreatedChild } from './child-create-form.component';
+import { ChildLinkFormComponent } from './child-link-form.component';
 import { ParentApi } from './parent.api';
 
 type View = 'list' | 'add' | 'link' | 'credentials';
@@ -31,9 +31,9 @@
 @Component({
   selector: 'app-children-page',
   imports: [
-    ChildCoursesComponent,
-    ReactiveFormsModule, TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, ConfettiComponent, CredentialsCardComponent,
-    EmptyStateComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent, PopDirective, SkeletonComponent, TopBarComponent,
+    ChildCoursesComponent, ChildCreateFormComponent, ChildLinkFormComponent, GettingStartedComponent,
+    TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, ConfettiComponent, CredentialsCardComponent,
+    EmptyStateComponent, FocusOnInitDirective, IconComponent, PopDirective, SkeletonComponent, TopBarComponent,
   ],
   changeDetection: ChangeDetectionStrategy.OnPush,
   template: `
@@ -41,70 +41,13 @@
       @case ('add') {
         <section class="mx-auto flex max-w-xl flex-col gap-4">
           <app-top-bar class="-mx-3" [title]="'parent.addChild' | transloco" [focusTitle]="true" (back)="show('list')" />
-          <form class="flex flex-col gap-5" [formGroup]="childForm" (ngSubmit)="createChild()">
-            <app-form-field [label]="'parent.form.name' | transloco">
-              <input appField formControlName="displayName" autocomplete="off" data-testid="child-name" />
-            </app-form-field>
-            <app-form-field
-              [label]="'parent.form.lastName' | transloco"
-              [hint]="'parent.form.lastNameHint' | transloco"
-              [error]="childForm.hasError('nameTooLong') ? ('parent.form.nameTooLong' | transloco) : ''"
-            >
-              <input appField formControlName="lastName" autocomplete="off" data-testid="child-lastname" />
-            </app-form-field>
-            <app-form-field [label]="'parent.form.level' | transloco">
-              <select appField formControlName="schoolLevel" data-testid="child-level">
-                <option value="">—</option>
-                @for (level of levels; track level) {
-                  <option [value]="level">{{ 'levels.' + level | transloco }}</option>
-                }
-              </select>
-            </app-form-field>
-            <app-form-field [label]="'parent.form.birthYear' | transloco">
-              <input appField type="number" inputmode="numeric" dir="ltr" formControlName="birthYear" data-testid="child-birthyear" />
-            </app-form-field>
-
-            <p class="flex gap-3 rounded-tile bg-primary-tint p-3.5 text-small text-primary-strong">
-              <app-icon name="id-card" [size]="22" class="mt-0.5 shrink-0" />
-              <span>{{ 'parent.form.cardInfo' | transloco }}</span>
-            </p>
-
-            @if (error(); as code) {
-              <p class="text-caption font-semibold text-danger" role="alert" data-testid="parent-error">{{ 'errors.' + code | transloco }}</p>
-            }
-            <div class="sticky bottom-0 z-10 -mx-4 bg-canvas/95 px-4 pt-3 pb-[calc(12px+env(safe-area-inset-bottom))] lg:static lg:mx-0 lg:bg-transparent lg:px-0 lg:pb-3">
-              <button type="submit" appBtn size="lg" [block]="true" [loading]="submitting()" [disabled]="childForm.invalid" data-testid="child-submit">
-                {{ 'parent.form.create' | transloco }}
-              </button>
-            </div>
-          </form>
+          <app-child-create-form [defaultLastName]="defaultLastName()" (created)="onCreated($event)" />
         </section>
       }
       @case ('link') {
         <section class="mx-auto flex max-w-xl flex-col gap-4">
           <app-top-bar class="-mx-3" [title]="'parent.link.heading' | transloco" [focusTitle]="true" (back)="show('list')" />
-          <form class="flex flex-col gap-5" [formGroup]="linkForm" (ngSubmit)="link()">
-            <p class="text-ink-2">{{ 'parent.link.text' | transloco }}</p>
-            <app-form-field [label]="'parent.link.code' | transloco" [hint]="'parent.link.hint' | transloco">
-              <input
-                appField
-                formControlName="code"
-                dir="ltr"
-                maxlength="8"
-                autocomplete="off"
-                autocapitalize="characters"
-                spellcheck="false"
-                class="min-h-16 rounded-2xl text-center font-display text-[28px] tracking-[.12em] uppercase"
-                data-testid="link-code"
-              />
-            </app-form-field>
-            @if (error(); as code) {
-              <p class="text-caption font-semibold text-danger" role="alert" data-testid="parent-error">{{ 'errors.' + code | transloco }}</p>
-            }
-            <button type="submit" appBtn size="lg" [block]="true" [loading]="linking()" [disabled]="linkForm.invalid" data-testid="link-submit">
-              {{ 'parent.link.action' | transloco }}
-            </button>
-          </form>
+          <app-child-link-form (linked)="onLinked($event)" />
         </section>
       }
       @case ('credentials') {
@@ -146,6 +89,10 @@
             <p class="text-caption font-semibold text-danger" role="alert" data-testid="parent-error">{{ 'errors.' + code | transloco }}</p>
           }
 
+          @if (!loading() && !loadError()) {
+            <app-getting-started [items]="startItems()" (act)="show('add')" />
+          }
+
           @if (loading()) {
             <div class="grid grid-cols-[repeat(auto-fill,minmax(min(100%,340px),1fr))] gap-3" data-testid="children-loading">
               @for (i of [1, 2]; track i) {
@@ -249,7 +196,6 @@
 })
 export class ChildrenPage {
   private readonly api = inject(ParentApi);
-  private readonly fb = inject(NonNullableFormBuilder);
   private readonly sheets = inject(SheetService);
   private readonly toasts = inject(ToastService);
   private readonly transloco = inject(TranslocoService);
@@ -257,7 +203,6 @@
   private readonly layout = inject(ShellLayout);
   private readonly document = inject(DOCUMENT);
 
-  readonly levels = SCHOOL_LEVELS;
   readonly view = signal<View>('list');
   readonly children = signal<ChildSummary[]>([]);
   readonly groupsByChild = signal<Partial<Record<string, MembershipView[]>>>({});
@@ -269,22 +214,19 @@
   readonly loadError = signal<string | null>(null);
   /** Garde de double envoi (création d'enfant, réinitialisation du PIN). */
   readonly submitting = signal(false);
-  readonly linking = signal(false);
   /** Vrai dès qu'on a quitté la liste : à son retour, son titre reçoit le focus. */
   protected readonly moved = signal(false);
 
   protected readonly desktop = this.layout.desktop;
   private readonly parentName = computed(() => this.session.me()?.displayName?.trim() ?? '');
   protected readonly parentFirstName = computed(() => this.parentName().split(/\s+/)[0] ?? '');
+  /** Carte « Pour bien démarrer » : un enfant lié. */
+  protected readonly startItems = computed<StartItem[]>(() => [
+    { id: 'child', labelKey: 'start.items.child', done: this.children().length > 0 },
+  ]);
+  /** Nom de famille du parent, si déductible (le nom affiché contient au moins deux mots). */
+  protected readonly defaultLastName = computed(() => this.parentName().split(/\s+/).slice(1).join(' '));
 
-  readonly childForm = this.fb.group({
-    displayName: ['', [Validators.required, Validators.maxLength(40)]],
-    lastName: ['', Validators.maxLength(40)],
-    schoolLevel: ['', Validators.required],
-    birthYear: this.fb.control<number | null>(null, Validators.required),
-  }, { validators: (g) => (`${g.get('displayName')?.value ?? ''} ${g.get('lastName')?.value ?? ''}`.trim().length > 60 ? { nameTooLong: true } : null) });
-  readonly linkForm = this.fb.group({ code: ['', [Validators.required, Validators.minLength(8), Validators.maxLength(8)]] });
-
   constructor() {
     this.load();
   }
@@ -308,12 +250,6 @@
   show(view: View): void {
     this.error.set(null);
     if (view !== 'credentials') this.credentials.set(null);
-    if (view === 'add') {
-      // Nom de famille du parent, si déductible (le nom affiché contient au moins deux mots).
-      const lastName = this.parentName().split(/\s+/).slice(1).join(' ');
-      this.childForm.reset({ displayName: '', lastName, schoolLevel: '', birthYear: null });
-    }
-    if (view === 'link') this.linkForm.reset();
     this.moved.set(true);
     this.view.set(view);
   }
@@ -326,26 +262,10 @@
     return status === 'ACTIVE' ? 'member' : status === 'PENDING' ? 'pending' : 'neutral';
   }
 
-  createChild(): void {
-    if (this.childForm.invalid || this.submitting()) return;
-    const v = this.childForm.getRawValue();
-    const displayName = `${v.displayName.trim()} ${v.lastName.trim()}`.trim();
-    this.submitting.set(true);
-    this.api
-      .createChild({ displayName, schoolLevel: v.schoolLevel as SchoolLevel, birthYear: v.birthYear ?? 0 })
-      .pipe(finalize(() => this.submitting.set(false)))
-      .subscribe({
-        next: (created) => {
-          this.children.update((list) => [
-            ...list,
-            { studentId: created.studentId, displayName: created.displayName, schoolLevel: v.schoolLevel as SchoolLevel,
-              birthYear: v.birthYear ?? 0, managedByParent: true, username: created.username },
-          ]);
-          this.groupsByChild.update((all) => ({ ...all, [created.studentId]: [] }));
-          this.showCredentials(created, 'created');
-        },
-        error: (err) => this.error.set(errorCode(err)),
-      });
+  onCreated({ credentials, child }: CreatedChild): void {
+    this.children.update((list) => [...list, child]);
+    this.groupsByChild.update((all) => ({ ...all, [child.studentId]: [] }));
+    this.showCredentials(credentials, 'created');
   }
 
   async resetPin(child: ChildSummary): Promise<void> {
@@ -369,21 +289,11 @@
     });
   }
 
-  link(): void {
-    if (this.linkForm.invalid || this.linking()) return;
-    this.linking.set(true);
-    this.api
-      .redeemCode(this.linkForm.getRawValue().code.trim())
-      .pipe(finalize(() => this.linking.set(false)))
-      .subscribe({
-        next: (child) => {
-          this.children.update((list) => [...list, child]);
-          this.loadGroups(child.studentId);
-          this.toasts.success(this.transloco.translate('parent.link.success', { name: this.firstName(child.displayName) }));
-          this.show('list');
-        },
-        error: (err) => this.error.set(errorCode(err)),
-      });
+  onLinked(child: ChildSummary): void {
+    this.children.update((list) => [...list, child]);
+    this.loadGroups(child.studentId);
+    this.toasts.success(this.transloco.translate('parent.link.success', { name: this.firstName(child.displayName) }));
+    this.show('list');
   }
 
   async copyUsername(username: string): Promise<void> {
```

- [ ] **Step 3: Parent, étape 1 « Coordonnées »**

`parent-contact-step.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, output, signal } from '@angular/core';
import { toSignal } from '@angular/core/rxjs-interop';
import { NonNullableFormBuilder, ReactiveFormsModule } from '@angular/forms';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize, switchMap } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { MeApi } from '../../core/api/me.api';
import { SessionStore } from '../../core/session/session.store';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { tunisianDigits } from './onboarding-flow';

/** Parent, étape 1 (obligatoire) : téléphone facultatif (+216 et 8 chiffres). Crée le compte applicatif (rôle PARENT). */
@Component({
  selector: 'app-parent-contact-step',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5 px-3" [formGroup]="form" (ngSubmit)="submit()">
      <header>
        <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.parentProfile' | transloco }}</h2>
        <button type="button" appBtn variant="link" size="sm" class="-ms-4" data-testid="onboarding-change-role" (click)="changeRole.emit()">
          {{ 'onboarding.changeRole' | transloco }}
        </button>
      </header>
      <app-form-field
        prefix="+216"
        [label]="('onboarding.phone' | transloco) + ' ' + ('common.optional' | transloco)"
        [hint]="'onboarding.phoneHint' | transloco"
        [error]="phoneInvalid() ? ('onboarding.phoneInvalid' | transloco) : null"
      >
        <input appField type="tel" dir="ltr" inputmode="tel" autocomplete="tel-national" formControlName="phone" data-testid="onboarding-phone" />
      </app-form-field>
      <div class="flex items-start gap-3 rounded-2xl p-4 shadow-line">
        <app-icon name="user-plus" [size]="22" />
        <p>{{ 'onboarding.addChildrenLater' | transloco }}</p>
      </div>
      @if (error(); as code) {
        <p class="font-semibold text-danger" role="alert" data-testid="onboarding-error">{{ 'errors.' + code | transloco }}</p>
      }
      <button appBtn type="submit" size="lg" [block]="true" data-testid="onboarding-submit" [loading]="submitting()">
        {{ (error() ? 'onboarding.retry' : 'onboarding.create') | transloco }}
      </button>
    </form>
  `,
})
export class ParentContactStepComponent {
  readonly done = output<void>();
  readonly changeRole = output<void>();

  private readonly api = inject(MeApi);
  private readonly session = inject(SessionStore);
  private readonly fb = inject(NonNullableFormBuilder);

  readonly form = this.fb.group({ phone: [''] });
  private readonly phone = toSignal(this.form.controls.phone.valueChanges, { initialValue: '' });
  private readonly touched = signal(false);
  protected readonly phoneInvalid = computed(() => this.touched() && this.phone().trim() !== '' && tunisianDigits(this.phone()) === null);
  protected readonly error = signal<string | null>(null);
  protected readonly submitting = signal(false);

  protected submit(): void {
    if (this.submitting()) return;
    this.touched.set(true);
    const raw = this.phone().trim();
    const digits = raw ? tunisianDigits(raw) : null;
    if (raw && !digits) return;
    this.submitting.set(true);
    this.error.set(null);
    this.api
      .onboard({ role: 'PARENT', subjects: null, levels: null, city: null, bio: null, phone: digits ? `+216${digits}` : null, schoolLevel: null, birthYear: null })
      .pipe(switchMap(() => this.session.load()), finalize(() => this.submitting.set(false)))
      .subscribe({ next: () => this.done.emit(), error: (err) => this.fail(errorCode(err)) });
  }

  /** Compte déjà créé (réponse perdue puis nouvel essai, double clic) : on continue l'assistant. */
  private fail(code: string): void {
    if (code === 'ALREADY_ONBOARDED') {
      this.session.load().subscribe({ next: () => this.done.emit(), error: (err) => this.error.set(errorCode(err)) });
      return;
    }
    this.error.set(code);
  }
}
```

- [ ] **Step 4: Parent, étape 2 « Mes enfants »**

`parent-children-step.component.ts` (une seule action noire : « Créer le compte de mon enfant » tant qu'il n'y a pas d'enfant, « Terminer » ensuite) :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { errorCode } from '../../core/api/api-error';
import { ChildCredentials, ChildSummary } from '../../core/api/api.types';
import { SessionStore } from '../../core/session/session.store';
import { AvatarComponent } from '../../shared/ui/avatar.component';
import { ButtonComponent } from '../../shared/ui/button.component';
import { CredentialsCardComponent } from '../../shared/ui/credentials-card.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { IconComponent } from '../../shared/ui/icon.component';
import { SkeletonComponent } from '../../shared/ui/skeleton.component';
import { ChildCreateFormComponent, CreatedChild } from '../parent/child-create-form.component';
import { ChildLinkFormComponent } from '../parent/child-link-form.component';
import { ParentApi } from '../parent/parent.api';

type View = 'list' | 'add' | 'link' | 'credentials';

/** Parent, étape 2 (facultative) : enfants liés (liste mise à jour en direct), création d'un compte enfant, liaison par code. */
@Component({
  selector: 'app-parent-children-step',
  imports: [
    TranslocoPipe, AvatarComponent, ButtonComponent, ChildCreateFormComponent, ChildLinkFormComponent, CredentialsCardComponent,
    FocusOnInitDirective, IconComponent, SkeletonComponent,
  ],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <div class="flex flex-col gap-5 px-3">
      @switch (view()) {
        @case ('add') {
          <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'parent.addChild' | transloco }}</h2>
          <app-child-create-form [defaultLastName]="defaultLastName()" (created)="onCreated($event)" />
          <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-children-back" (click)="view.set('list')">{{ 'common.back' | transloco }}</button>
        }
        @case ('link') {
          <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'parent.link.heading' | transloco }}</h2>
          <app-child-link-form (linked)="onLinked($event)" />
          <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-children-back" (click)="view.set('list')">{{ 'common.back' | transloco }}</button>
        }
        @case ('credentials') {
          @if (credentials(); as c) {
            <h2 class="text-center font-display text-h1 font-bold" data-testid="credentials-title" appFocusOnInit>
              {{ 'parent.credentials.created' | transloco: { name: firstName(c.displayName) } }}
            </h2>
            <app-credentials-card [name]="c.displayName" [username]="c.username" [pin]="c.pin" [withDone]="true" (done)="view.set('list')" />
          }
        }
        @default {
          <header>
            <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.children.title' | transloco }}</h2>
            <p class="mt-1 text-ink-2">{{ 'onboarding.children.text' | transloco }}</p>
          </header>

          @if (loading()) {
            <app-skeleton h="64" r="18" />
          } @else if (loadError(); as code) {
            <div class="flex flex-col items-center gap-3 rounded-[18px] bg-surface p-5 text-center shadow-line" role="alert">
              <p class="font-semibold text-danger">{{ 'errors.' + code | transloco }}</p>
              <button type="button" appBtn variant="secondary" size="sm" data-testid="onboarding-children-retry" (click)="load()">
                <app-icon name="refresh-cw" [size]="18" />{{ 'common.retry' | transloco }}
              </button>
            </div>
          } @else {
            <ul class="flex flex-col gap-2" aria-live="polite" [attr.aria-label]="'onboarding.children.title' | transloco">
              @for (child of children(); track child.studentId) {
                <li class="flex min-h-16 items-center gap-3 rounded-[18px] bg-surface p-3 shadow-line" data-testid="onboarding-child">
                  <app-avatar [name]="child.displayName" emoji="🧒" [size]="40" />
                  <div class="min-w-0 flex-1">
                    <p dir="auto" class="truncate font-semibold">{{ child.displayName }}</p>
                    <p class="text-small text-ink-3">{{ 'levels.' + child.schoolLevel | transloco }}</p>
                  </div>
                  <app-icon name="circle-check" class="text-success" [size]="22" />
                </li>
              } @empty {
                <li class="text-small text-ink-3">{{ 'onboarding.children.empty' | transloco }}</li>
              }
            </ul>
          }

          <div class="flex flex-col gap-2">
            <button type="button" appBtn size="lg" [block]="true" [variant]="hasChildren() ? 'secondary' : 'primary'" data-testid="onboarding-add-child" (click)="view.set('add')">
              <app-icon name="plus" [size]="20" />{{ 'onboarding.children.create' | transloco }}
            </button>
            <button type="button" appBtn size="lg" variant="secondary" [block]="true" data-testid="onboarding-link-child" (click)="view.set('link')">
              <app-icon name="link" [size]="20" />{{ 'onboarding.children.link' | transloco }}
            </button>
            @if (hasChildren()) {
              <button type="button" appBtn size="lg" [block]="true" data-testid="onboarding-children-done" (click)="done.emit()">
                {{ 'onboarding.children.done' | transloco }}
              </button>
            } @else {
              <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-skip" (click)="done.emit()">
                {{ 'onboarding.skip' | transloco }}
              </button>
            }
          </div>
        }
      }
    </div>
  `,
})
export class ParentChildrenStepComponent {
  readonly done = output<void>();

  private readonly api = inject(ParentApi);
  private readonly session = inject(SessionStore);

  protected readonly view = signal<View>('list');
  protected readonly children = signal<ChildSummary[]>([]);
  protected readonly loading = signal(true);
  protected readonly loadError = signal<string | null>(null);
  protected readonly credentials = signal<ChildCredentials | null>(null);
  protected readonly hasChildren = computed(() => this.children().length > 0);
  protected readonly defaultLastName = computed(() => (this.session.me()?.displayName ?? '').trim().split(/\s+/).slice(1).join(' '));

  constructor() {
    this.load();
  }

  protected load(): void {
    this.loading.set(true);
    this.loadError.set(null);
    this.api.children().subscribe({
      next: (list) => {
        this.children.set(list);
        this.loading.set(false);
      },
      error: (err) => {
        this.loadError.set(errorCode(err));
        this.loading.set(false);
      },
    });
  }

  protected onCreated({ credentials, child }: CreatedChild): void {
    this.children.update((list) => [...list, child]);
    this.credentials.set(credentials);
    this.view.set('credentials');
  }

  protected onLinked(child: ChildSummary): void {
    this.children.update((list) => [...list, child]);
    this.view.set('list');
  }

  protected firstName(displayName: string): string {
    return displayName.trim().split(/\s+/)[0] ?? displayName;
  }
}
```

- [ ] **Step 5: Élève, étape 1 « Profil » et écran d'arrêt**

`student-profile-step.component.ts` (moins de 15 ans : aucun appel au serveur) :

```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { TranslocoPipe } from '@jsverse/transloco';
import { finalize, switchMap } from 'rxjs';
import { errorCode } from '../../core/api/api-error';
import { SchoolLevel } from '../../core/api/api.types';
import { MeApi } from '../../core/api/me.api';
import { SessionStore } from '../../core/session/session.store';
import { SCHOOL_LEVELS } from '../../shared/school-levels';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { isUnderSelfRegistrationAge } from './onboarding-flow';

/**
 * Élève, étape 1 (obligatoire) : niveau et année de naissance. Moins de 15 ans : écran d'arrêt sans appel au serveur
 * (aucun compte applicatif créé) ; le serveur applique aussi la règle (PARENT_CONSENT_REQUIRED).
 */
@Component({
  selector: 'app-student-profile-step',
  imports: [ReactiveFormsModule, TranslocoPipe, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5 px-3" [formGroup]="form" (ngSubmit)="submit()">
      <header>
        <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.studentProfile' | transloco }}</h2>
        <button type="button" appBtn variant="link" size="sm" class="-ms-4" data-testid="onboarding-change-role" (click)="changeRole.emit()">
          {{ 'onboarding.changeRole' | transloco }}
        </button>
      </header>
      <app-form-field [label]="'onboarding.schoolLevel' | transloco">
        <select appField formControlName="schoolLevel" data-testid="onboarding-level">
          <option value="">—</option>
          @for (level of levels; track level) {
            <option [value]="level">{{ 'levels.' + level | transloco }}</option>
          }
        </select>
      </app-form-field>
      <app-form-field [label]="'onboarding.birthYear' | transloco">
        <input appField type="number" inputmode="numeric" dir="ltr" formControlName="birthYear" data-testid="onboarding-birthyear" />
      </app-form-field>
      <p class="flex items-start gap-2 text-small text-ink-2">
        <app-icon name="lock" [size]="16" class="mt-0.5" />
        <span>{{ 'onboarding.birthYearHint' | transloco }}</span>
      </p>
      <p class="text-small text-ink-3">{{ 'onboarding.under15' | transloco }}</p>
      @if (error(); as code) {
        <p class="font-semibold text-danger" role="alert" data-testid="onboarding-error">{{ 'errors.' + code | transloco }}</p>
      }
      <button appBtn type="submit" size="lg" [block]="true" data-testid="onboarding-submit" [loading]="submitting()" [disabled]="form.invalid">
        {{ (error() ? 'onboarding.retry' : 'common.continue') | transloco }}
      </button>
    </form>
  `,
})
export class StudentProfileStepComponent {
  readonly done = output<void>();
  readonly tooYoung = output<void>();
  readonly changeRole = output<void>();

  private readonly api = inject(MeApi);
  private readonly session = inject(SessionStore);
  private readonly fb = inject(NonNullableFormBuilder);

  readonly levels = SCHOOL_LEVELS;
  protected readonly error = signal<string | null>(null);
  protected readonly submitting = signal(false);
  readonly form = this.fb.group({
    schoolLevel: ['', Validators.required],
    birthYear: this.fb.control<number | null>(null, Validators.required),
  });

  protected submit(): void {
    if (this.form.invalid || this.submitting()) return;
    const v = this.form.getRawValue();
    const birthYear = v.birthYear ?? 0;
    if (isUnderSelfRegistrationAge(birthYear)) {
      this.tooYoung.emit();
      return;
    }
    this.submitting.set(true);
    this.error.set(null);
    this.api
      .onboard({ role: 'STUDENT', subjects: null, levels: null, city: null, bio: null, phone: null, schoolLevel: v.schoolLevel as SchoolLevel, birthYear })
      .pipe(switchMap(() => this.session.load()), finalize(() => this.submitting.set(false)))
      .subscribe({ next: () => this.done.emit(), error: (err) => this.fail(errorCode(err)) });
  }

  private fail(code: string): void {
    if (code === 'PARENT_CONSENT_REQUIRED') {
      this.tooYoung.emit();
      return;
    }
    if (code === 'ALREADY_ONBOARDED') {
      this.session.load().subscribe({ next: () => this.done.emit(), error: (err) => this.error.set(errorCode(err)) });
      return;
    }
    this.error.set(code);
  }
}
```

`young-stop.component.ts` (partage natif, sinon copie ; « Mon parent est à côté de moi » garde le comportement actuel) :

```ts
import { DOCUMENT } from '@angular/common';
import { ChangeDetectionStrategy, Component, inject } from '@angular/core';
import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
import { AuthService } from '../../core/auth/auth.service';
import { PreferredRole } from '../../core/session/preferred-role';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { IconComponent } from '../../shared/ui/icon.component';
import { ToastService } from '../../shared/ui/toast.service';

/** Adresse envoyée au parent : l'accueil de l'application avec le rôle Parent mis en avant. */
export function parentInviteUrl(origin: string): string {
  return `${origin}/?role=PARENT`;
}

/** Élève de moins de 15 ans : aucun compte applicatif créé ; on envoie le lien de l'application au parent. */
@Component({
  selector: 'app-young-stop',
  imports: [TranslocoPipe, ButtonComponent, FocusOnInitDirective, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  host: { class: 'flex flex-col items-center gap-4 px-6 py-6 text-center', role: 'alert', 'data-testid': 'onboarding-young' },
  template: `
    <span class="flex size-[72px] items-center justify-center rounded-3xl bg-kid-coral text-4xl" aria-hidden="true">🤝</span>
    <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.young.title' | transloco }}</h2>
    <p class="text-ink-2">{{ 'onboarding.young.text' | transloco }}</p>
    <button type="button" appBtn size="lg" [block]="true" data-testid="onboarding-share-parent" (click)="share()">
      <app-icon name="send" [size]="20" />{{ 'onboarding.young.share' | transloco }}
    </button>
    <button type="button" appBtn variant="secondary" size="lg" [block]="true" data-testid="onboarding-parent-here" (click)="parentHere()">
      {{ 'onboarding.young.parentHere' | transloco }}
    </button>
    <p class="text-small text-ink-3">{{ 'onboarding.young.askTeacher' | transloco }}</p>
  `,
})
export class YoungStopComponent {
  private readonly auth = inject(AuthService);
  private readonly preferred = inject(PreferredRole);
  private readonly toasts = inject(ToastService);
  private readonly transloco = inject(TranslocoService);
  private readonly document = inject(DOCUMENT);

  /** Partage natif si disponible (mobile), sinon copie du message et du lien ; annuler le partage n'affiche rien. */
  protected async share(): Promise<void> {
    const nav = this.document.defaultView!.navigator;
    const url = parentInviteUrl(this.document.location.origin);
    const text = this.transloco.translate('onboarding.young.shareText');
    if (typeof nav.share === 'function') {
      try {
        await nav.share({ title: this.transloco.translate('ui.brand'), text, url });
        return;
      } catch (e) {
        if (e instanceof DOMException && e.name === 'AbortError') return;
      }
    }
    try {
      await nav.clipboard.writeText(`${text} ${url}`);
      this.toasts.success(this.transloco.translate('onboarding.young.copied'));
    } catch {
      this.toasts.error(this.transloco.translate('onboarding.young.copyFailed'));
    }
  }

  /** Le parent prend la main sur cet appareil : le rôle « élève » mémorisé ne doit pas lui être pré-sélectionné. */
  protected parentHere(): void {
    this.preferred.clear();
    this.auth.logout();
  }
}
```

- [ ] **Step 6: Élève, étape 2 « Rejoindre un prof »**

`student-join-step.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, inject, output, signal } from '@angular/core';
import { Router } from '@angular/router';
import { TranslocoPipe } from '@jsverse/transloco';
import { ButtonComponent } from '../../shared/ui/button.component';
import { FocusOnInitDirective } from '../../shared/ui/focus-on-init.directive';
import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
import { IconComponent } from '../../shared/ui/icon.component';
import { finalizeJoinCode, joinTarget, typedJoinCode } from '../student/student-tone';

/** Élève, étape 2 (facultative) : code donné par le prof (même parcours que /student/code → /join/:code) ou rappel du lien. */
@Component({
  selector: 'app-student-join-step',
  imports: [TranslocoPipe, ButtonComponent, FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    <form class="flex flex-col gap-5 px-3" (submit)="$event.preventDefault(); submit()">
      <header>
        <h2 class="font-display text-h1 font-bold" appFocusOnInit>{{ 'onboarding.join.title' | transloco }}</h2>
        <p class="mt-1 text-ink-2">{{ 'onboarding.join.text' | transloco }}</p>
      </header>
      <app-form-field [label]="'student.joinCode' | transloco" [hint]="'student.codeHint' | transloco">
        <input
          appField
          class="font-display uppercase"
          dir="ltr"
          autocomplete="off"
          autocorrect="off"
          spellcheck="false"
          autocapitalize="characters"
          maxlength="64"
          data-testid="onboarding-join-code"
          [value]="code()"
          (input)="onInput($event)"
          (paste)="onPaste($event)"
        />
      </app-form-field>
      <p class="flex items-start gap-3 rounded-2xl bg-primary-tint p-4 text-small text-primary-strong">
        <app-icon name="link" [size]="20" class="mt-0.5 shrink-0" />
        <span>{{ 'onboarding.join.reminder' | transloco }}</span>
      </p>
      <button type="submit" appBtn size="lg" [block]="true" [disabled]="!code().trim()" data-testid="onboarding-join-submit">
        {{ 'student.join' | transloco }}
      </button>
      <button type="button" appBtn variant="link" class="self-center" data-testid="onboarding-skip" (click)="done.emit()">
        {{ 'onboarding.skip' | transloco }}
      </button>
    </form>
  `,
})
export class StudentJoinStepComponent {
  readonly done = output<void>();

  private readonly router = inject(Router);
  protected readonly code = signal('');

  protected onInput(event: Event): void {
    const input = event.target as HTMLInputElement;
    const typed = typedJoinCode(input.value);
    input.value = typed;
    this.code.set(typed);
  }

  protected onPaste(event: Event): void {
    const pasted = (event as ClipboardEvent).clipboardData?.getData('text');
    if (!pasted) return;
    event.preventDefault();
    const final = finalizeJoinCode(pasted);
    (event.target as HTMLInputElement).value = final;
    this.code.set(final);
  }

  /** La page /join affiche le groupe, fait la demande et gère les cas (groupe plein, code expiré…). */
  protected submit(): void {
    const code = this.code().trim();
    if (code) this.router.navigate(['/join', joinTarget(code)]);
  }
}
```

- [ ] **Step 7: Brancher les étapes parent et élève dans l'orchestrateur**

`onboarding.page.ts` (version de la tâche 4 → version finale) :

```diff
--- a/src/app/features/onboarding/onboarding.page.ts
+++ b/src/app/features/onboarding/onboarding.page.ts
@@ -16,10 +16,15 @@
 import { StepperBarComponent } from '../../shared/ui/stepper-bar.component';
 import { TopBarComponent } from '../../shared/ui/top-bar.component';
 import { isPriorityDestination, primaryRole, resumeStep, StepId, STEPS } from './onboarding-flow';
+import { ParentChildrenStepComponent } from './parent-children-step.component';
+import { ParentContactStepComponent } from './parent-contact-step.component';
 import { RoleStepComponent } from './role-step.component';
+import { StudentJoinStepComponent } from './student-join-step.component';
+import { StudentProfileStepComponent } from './student-profile-step.component';
 import { TeacherGroupStepComponent } from './teacher-group-step.component';
 import { TeacherIntroStepComponent } from './teacher-intro-step.component';
 import { TeacherProfileStepComponent } from './teacher-profile-step.component';
+import { YoungStopComponent } from './young-stop.component';
 
 type Screen = 'loading' | 'role' | 'step' | 'young' | 'done';
 
@@ -36,6 +41,7 @@
   imports: [
     TranslocoPipe, ButtonComponent, ConfettiComponent, FocusOnInitDirective, IconComponent, PopDirective, SkeletonComponent, StepperBarComponent,
     TopBarComponent, RoleStepComponent, TeacherProfileStepComponent, TeacherIntroStepComponent, TeacherGroupStepComponent,
+    ParentContactStepComponent, ParentChildrenStepComponent, StudentProfileStepComponent, StudentJoinStepComponent, YoungStopComponent,
   ],
   changeDetection: ChangeDetectionStrategy.OnPush,
   template: `
@@ -56,6 +62,9 @@
         @case ('role') {
           <app-role-step [initial]="role()" (chosen)="chooseRole($event)" />
         }
+        @case ('young') {
+          <app-young-stop />
+        }
         @case ('done') {
           <div class="flex flex-col items-center gap-4 px-6 py-8 text-center" data-testid="onboarding-done">
             <app-confetti [trigger]="true" />
@@ -81,6 +90,18 @@
             @case ('teacher-group') {
               <app-teacher-group-step (done)="advance()" />
             }
+            @case ('parent-contact') {
+              <app-parent-contact-step (done)="firstStepDone()" (changeRole)="showRoles()" />
+            }
+            @case ('parent-children') {
+              <app-parent-children-step (done)="advance()" />
+            }
+            @case ('student-profile') {
+              <app-student-profile-step (done)="firstStepDone()" (tooYoung)="tooYoung()" (changeRole)="showRoles()" />
+            }
+            @case ('student-join') {
+              <app-student-join-step (done)="advance()" />
+            }
           }
         }
       }
```

- [ ] **Step 8: Carte « Pour bien démarrer » / « Termine ton profil »**

`getting-started.component.ts` :

```ts
import { ChangeDetectionStrategy, Component, computed, inject, input, output, signal } from '@angular/core';
import { TranslocoPipe } from '@jsverse/transloco';
import { SessionStore } from '../../core/session/session.store';
import { IconComponent } from '../../shared/ui/icon.component';

/** Une action de la carte, cochée automatiquement selon l'état (spec §3.5). */
export interface StartItem {
  id: string;
  /** Clé i18n du libellé. */
  labelKey: string;
  done: boolean;
}

const KEY_PREFIX = 'elearn.gettingStarted.dismissed.';

function isDismissed(userId: string | undefined): boolean {
  if (!userId) return false;
  try {
    return localStorage.getItem(KEY_PREFIX + userId) === '1';
  } catch {
    return false;
  }
}

/**
 * Carte « Pour bien démarrer » de l'espace de chaque rôle ; titre « Termine ton profil » tant que
 * profileCompletion.complete est faux (assistant interrompu après la 1re étape). Fermeture mémorisée par utilisateur
 * (stockage local, repli silencieux s'il est indisponible : la carte réapparaît au prochain chargement).
 */
@Component({
  selector: 'app-getting-started',
  imports: [TranslocoPipe, IconComponent],
  changeDetection: ChangeDetectionStrategy.OnPush,
  template: `
    @if (!dismissed()) {
      <section class="flex flex-col gap-2 rounded-[18px] bg-surface p-4 shadow-card" data-testid="getting-started" aria-labelledby="getting-started-title">
        <div class="flex items-center gap-2">
          <h2 id="getting-started-title" class="min-w-0 flex-1 font-display text-h2 font-bold">
            {{ (incomplete() ? 'start.finishTitle' : 'start.title') | transloco }}
          </h2>
          <bdi dir="ltr" class="text-small font-semibold text-ink-3">{{ doneCount() }}/{{ items().length }}</bdi>
          <button
            type="button"
            class="flex size-11 shrink-0 items-center justify-center rounded-full text-ink-2 hover:bg-paper"
            data-testid="getting-started-dismiss"
            [attr.aria-label]="'start.dismiss' | transloco"
            (click)="dismiss()"
          >
            <app-icon name="x" [size]="20" />
          </button>
        </div>
        <ul class="flex flex-col">
          @for (item of items(); track item.id) {
            <li>
              @if (item.done) {
                <p class="flex min-h-11 items-center gap-3 text-ink-3" [attr.data-testid]="'getting-started-done-' + item.id">
                  <span class="flex size-6 shrink-0 items-center justify-center rounded-full bg-success text-white">
                    <app-icon name="check" [size]="14" [strokeWidth]="3" />
                  </span>
                  <span class="flex-1">{{ item.labelKey | transloco }}</span>
                  <span class="sr-only">{{ 'start.doneSr' | transloco }}</span>
                </p>
              } @else {
                <button
                  type="button"
                  class="flex min-h-11 w-full items-center gap-3 rounded-xl text-start font-semibold hover:bg-paper"
                  [attr.data-testid]="'getting-started-' + item.id"
                  (click)="act.emit(item.id)"
                >
                  <span class="size-6 shrink-0 rounded-full shadow-[inset_0_0_0_2px_#CFCAC1]" aria-hidden="true"></span>
                  <span class="flex-1">{{ item.labelKey | transloco }}</span>
                  <app-icon name="chev" class="text-ink-3" [size]="18" />
                </button>
              }
            </li>
          }
        </ul>
        @if (doneCount() === items().length) {
          <p class="text-small font-semibold text-success-ink" role="status">{{ 'start.allDone' | transloco }}</p>
        }
      </section>
    }
  `,
})
export class GettingStartedComponent {
  readonly items = input.required<readonly StartItem[]>();
  /** Identifiant de l'action non faite choisie (la page ouvre le formulaire ou la route correspondante). */
  readonly act = output<string>();

  private readonly session = inject(SessionStore);
  protected readonly incomplete = computed(() => this.session.me()?.profileCompletion.complete === false);
  protected readonly doneCount = computed(() => this.items().filter((item) => item.done).length);
  protected readonly dismissed = signal(isDismissed(this.session.me()?.id));

  protected dismiss(): void {
    this.dismissed.set(true);
    const id = this.session.me()?.id;
    if (!id) return;
    try {
      localStorage.setItem(KEY_PREFIX + id, '1');
    } catch {
      // stockage indisponible : la carte reviendra au prochain chargement
    }
  }
}
```

- [ ] **Step 9: La carte sur l'espace prof et l'espace élève**

`groups-list.page.ts` (profil complété → `/welcome` ; premier groupe → formulaire ; premier élève → détail du premier groupe, où se trouve l'invitation) :

```diff
--- a/src/app/features/teacher/groups-list.page.ts
+++ b/src/app/features/teacher/groups-list.page.ts
@@ -1,7 +1,7 @@
 import { ChangeDetectionStrategy, Component, computed, inject, signal } from '@angular/core';
 import { toSignal } from '@angular/core/rxjs-interop';
 import { NonNullableFormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
-import { RouterLink } from '@angular/router';
+import { Router, RouterLink } from '@angular/router';
 import { TranslocoPipe, TranslocoService } from '@jsverse/transloco';
 import { finalize, forkJoin } from 'rxjs';
 import { errorCode } from '../../core/api/api-error';
@@ -19,6 +19,7 @@
 import { FieldDirective, FormFieldComponent } from '../../shared/ui/form-field.component';
 import { IconComponent } from '../../shared/ui/icon.component';
 import { NextSessionComponent } from '../live/next-session.component';
+import { GettingStartedComponent, StartItem } from '../onboarding/getting-started.component';
 import { PlanBannerComponent } from '../../shared/ui/plan-banner.component';
 import { SegmentedComponent, SegmentedOption } from '../../shared/ui/segmented.component';
 import { SkeletonComponent } from '../../shared/ui/skeleton.component';
@@ -35,7 +36,7 @@
   imports: [
     ReactiveFormsModule, RouterLink, TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, EmptyStateComponent,
     FieldDirective, FocusOnInitDirective, FormFieldComponent, IconComponent, NextSessionComponent, PlanBannerComponent, SegmentedComponent, TopBarComponent, GroupCreatedComponent,
-    SkeletonComponent,
+    SkeletonComponent, GettingStartedComponent,
   ],
   changeDetection: ChangeDetectionStrategy.OnPush,
   template: `
@@ -154,6 +155,10 @@
             <app-plan-banner data-testid="plan-banner" [plan]="p" [groupsUsed]="activeGroups().length" [studentsUsed]="studentsUsed()" (upgrade)="showProInfo()" />
           }
 
+          @if (!loading() && !loadError()) {
+            <app-getting-started [items]="startItems()" (act)="onStart($event)" />
+          }
+
           <app-next-session />
 
           @if (loading()) {
@@ -244,6 +249,7 @@
   private readonly transloco = inject(TranslocoService);
   private readonly session = inject(SessionStore);
   private readonly layout = inject(ShellLayout);
+  private readonly router = inject(Router);
 
   readonly levels = SCHOOL_LEVELS;
   readonly chips = SUBJECT_CHIPS;
@@ -264,6 +270,15 @@
   protected readonly groupLimitReached = computed(() => {
     const plan = this.plan();
     return plan?.plan === 'FREE' && this.activeGroups().length >= plan.limits.maxGroups;
+  });
+  /** Carte « Pour bien démarrer » : profil complété, premier groupe, premier élève. */
+  protected readonly startItems = computed<StartItem[]>(() => {
+    const missing = this.session.me()?.profileCompletion.missing ?? [];
+    return [
+      { id: 'profile', labelKey: 'start.items.profile', done: !missing.includes('bio') && !missing.includes('avatar') },
+      { id: 'group', labelKey: 'start.items.group', done: this.activeGroups().length > 0 },
+      { id: 'student', labelKey: 'start.items.student', done: this.studentsUsed() > 0 },
+    ];
   });
   protected readonly teacherName = computed(() => this.session.me()?.displayName ?? '');
   protected readonly firstName = computed(() => this.teacherName().trim().split(/\s+/)[0] ?? '');
@@ -327,6 +342,17 @@
     this.view.set('form');
   }
 
+  protected onStart(id: string): void {
+    if (id === 'profile') {
+      this.router.navigateByUrl('/welcome');
+      return;
+    }
+    const first = this.activeGroups()[0];
+    // premier élève : le lien d'invitation est dans le détail du groupe
+    if (id === 'student' && first) this.router.navigate(['/teacher/groups', first.id]);
+    else this.openForm();
+  }
+
   closeForm(): void {
     this.moved.set(true);
     this.view.set('list');
```

`my-groups.page.ts` (versions « primaire » et « collège / lycée » ; action → `/student/code`) :

```diff
--- a/src/app/features/student/my-groups.page.ts
+++ b/src/app/features/student/my-groups.page.ts
@@ -18,6 +18,7 @@
 import { StateScreenComponent } from '../../shared/ui/state-screen.component';
 import { ToastService } from '../../shared/ui/toast.service';
 import { NextSessionComponent } from '../live/next-session.component';
+import { GettingStartedComponent, StartItem } from '../onboarding/getting-started.component';
 import { StudentApi } from './student.api';
 import { joinTarget, typedJoinCode, finalizeJoinCode, subjectStyle, toneOf, useKidBackground } from './student-tone';
 
@@ -25,7 +26,7 @@
   selector: 'app-my-groups-page',
   imports: [
     ReactiveFormsModule, RouterLink, TranslocoPipe, AvatarComponent, BadgeComponent, ButtonComponent, EmptyStateComponent,
-    FieldDirective, FormFieldComponent, IconComponent, NextSessionComponent, SkeletonComponent, StateScreenComponent,
+    FieldDirective, FormFieldComponent, GettingStartedComponent, IconComponent, NextSessionComponent, SkeletonComponent, StateScreenComponent,
   ],
   changeDetection: ChangeDetectionStrategy.OnPush,
   template: `
@@ -50,6 +51,7 @@
           </div>
         </header>
         <app-next-session />
+        <app-getting-started [items]="startItems()" (act)="openCodePage()" />
 
         <h2 class="font-display text-h2 font-bold">{{ 'student.title' | transloco }}</h2>
         @if (memberships().length === 0) {
@@ -99,6 +101,7 @@
           </div>
         </header>
         <app-next-session />
+        <app-getting-started [items]="startItems()" (act)="openCodePage()" />
 
         @if (memberships().length === 0) {
           <app-empty-state icon="users" [title]="'student.emptyTitle' | transloco" [text]="'student.empty' | transloco" [notebook]="true" />
@@ -173,6 +176,10 @@
   protected readonly firstName = computed(() => (this.me()?.displayName ?? '').trim().split(/\s+/)[0]);
   protected readonly countKey = computed(() => pluralKey(this.language.lang(), 'student.groupsCount', this.memberships().length));
   readonly joinForm = this.fb.group({ code: ['', [Validators.required, Validators.maxLength(64)]] });
+  /** Carte « Pour bien démarrer » : un groupe rejoint (adhésion active). */
+  protected readonly startItems = computed<StartItem[]>(() => [
+    { id: 'join', labelKey: 'start.items.join', done: this.memberships().some((m) => m.status === 'ACTIVE') },
+  ]);
 
   constructor() {
     useKidBackground(() => this.kid());
@@ -210,6 +217,10 @@
     this.joinForm.controls.code.setValue(final);
   }
 
+  protected openCodePage(): void {
+    this.router.navigate(['/student/code']);
+  }
+
   openJoin(): void {
     const code = this.joinForm.getRawValue().code.trim();
     if (!code) return;
```

- [ ] **Step 10: Accueil et page d'invitation**

`home.page.ts` (« Je suis… » transmet le rôle à Keycloak ; `?role=PARENT` met la carte en avant) :

```diff
--- a/src/app/features/home/home.page.ts
+++ b/src/app/features/home/home.page.ts
@@ -1,6 +1,7 @@
 import { ChangeDetectionStrategy, Component, inject } from '@angular/core';
+import { ActivatedRoute } from '@angular/router';
 import { TranslocoPipe } from '@jsverse/transloco';
-import { AuthService } from '../../core/auth/auth.service';
+import { AuthService, toSelfRole } from '../../core/auth/auth.service';
 import { PreferredRole } from '../../core/session/preferred-role';
 import { ROLE_OPTIONS, SelfRole } from '../../shared/role-options';
 import { IconComponent } from '../../shared/ui/icon.component';
@@ -27,6 +28,8 @@
           <button
             type="button"
             class="flex min-h-[76px] items-center gap-4 rounded-2xl bg-surface p-4 text-start shadow-line transition hover:shadow-[inset_0_0_0_2px_#19779E]"
+            [class.ring-2]="option.role === suggested"
+            [class.ring-primary]="option.role === suggested"
             [attr.data-testid]="'home-role-' + option.role"
             (click)="choose(option.role)"
           >
@@ -34,7 +37,12 @@
               <app-icon [name]="option.icon" [size]="26" />
             </span>
             <span class="min-w-0 flex-1">
-              <span class="block font-display text-h2 font-bold">{{ 'home.role.' + option.role + '.title' | transloco }}</span>
+              <span class="block font-display text-h2 font-bold">
+                {{ 'home.role.' + option.role + '.title' | transloco }}
+                @if (option.role === suggested) {
+                  <span class="ms-2 inline-flex min-h-6 items-center rounded-full bg-primary-soft px-2 align-middle text-caption font-semibold text-primary-strong">{{ 'home.suggested' | transloco }}</span>
+                }
+              </span>
               <span class="block text-small text-ink-2">{{ 'home.role.' + option.role + '.desc' | transloco }}</span>
             </span>
             <app-icon name="chev" class="text-ink-3" [size]="22" />
@@ -60,9 +68,12 @@
   protected readonly auth = inject(AuthService);
   private readonly preferred = inject(PreferredRole);
   protected readonly options = ROLE_OPTIONS;
+  /** ?role=PARENT : lien envoyé par un élève de moins de 15 ans ; la carte correspondante est mise en avant. */
+  protected readonly suggested = toSelfRole(inject(ActivatedRoute).snapshot.queryParamMap.get('role'));
 
+  /** Le rôle est aussi passé à Keycloak : la carte correspondante est pré-cochée sur la page d'inscription. */
   choose(role: SelfRole): void {
     this.preferred.set(role);
-    this.auth.register();
+    this.auth.register(role);
   }
 }
```

`join.page.ts` (le rôle choisi sur la page d'invitation est pré-coché à l'inscription ; « Je suis parent » garde l'invitation en attente) :

```diff
--- a/src/app/features/join/join.page.ts
+++ b/src/app/features/join/join.page.ts
@@ -467,13 +467,14 @@
 
   register(): void {
     this.pending.set(`/join/${this.code()}`);
-    this.auth.register();
+    this.auth.register('STUDENT');
   }
 
-  /** « Je suis parent » : l'onboarding pré-sélectionne Parent (et non un rôle Élève mémorisé sur l'appareil). */
+  /** « Je suis parent » : l'inscription et l'onboarding pré-sélectionnent Parent (et non un rôle Élève mémorisé sur l'appareil). */
   registerParent(): void {
     this.preferred.set('PARENT');
-    this.register();
+    this.pending.set(`/join/${this.code()}`);
+    this.auth.register('PARENT');
   }
 
   backToChoice(): void {
```

- [ ] **Step 11: Textes FR et AR**

Recréer l'outil de fusion si le dossier temporaire a été vidé (même contenu qu'à la tâche 4, étape 11). Créer `"${TMPDIR:-/tmp}/i18n-t5-fr.json"` :

```json
{
  "home": { "suggested": "Conseillé" },
  "onboarding": {
    "phoneInvalid": "Numéro tunisien de 8 chiffres, par exemple 20 123 456.",
    "children": {
      "title": "Vos enfants",
      "text": "Créez le compte de votre enfant de moins de 15 ans, ou liez un enfant déjà inscrit avec son code parent.",
      "empty": "Aucun enfant pour l’instant.",
      "create": "Créer le compte de mon enfant",
      "link": "Lier un enfant déjà inscrit",
      "done": "Terminer"
    },
    "join": {
      "title": "Rejoins ton prof",
      "text": "Tape le code que ton prof t’a donné.",
      "reminder": "Ton prof t’a envoyé un lien ? Ouvre-le simplement : tu arriveras directement sur son groupe."
    },
    "young": {
      "share": "Envoyer le lien à mon parent",
      "shareText": "Peux-tu créer mon compte eLearn ? Ça prend 2 minutes :",
      "copied": "Lien copié : envoie-le à ton parent.",
      "copyFailed": "Impossible de copier le lien."
    }
  },
  "start": {
    "title": "Pour bien démarrer",
    "finishTitle": "Termine ton profil",
    "dismiss": "Masquer la carte",
    "doneSr": "(fait)",
    "allDone": "Tout est prêt, bonne route !",
    "items": {
      "profile": "Compléter mon profil (photo et présentation)",
      "group": "Créer mon premier groupe",
      "student": "Accueillir mon premier élève",
      "child": "Ajouter mon enfant",
      "join": "Rejoindre le groupe de mon prof"
    }
  }
}
```

Créer `"${TMPDIR:-/tmp}/i18n-t5-ar.json"` :

```json
{
  "home": { "suggested": "مقترح" },
  "onboarding": {
    "phoneInvalid": "رقم تونسي من 8 أرقام، مثلًا 20 123 456.",
    "children": {
      "title": "أبناؤك",
      "text": "أنشئ حساب ابنك الذي يقلّ عمره عن 15 سنة، أو اربط ابنًا مسجّلًا برمز الولي.",
      "empty": "لا يوجد أبناء حاليًا.",
      "create": "إنشاء حساب ابني",
      "link": "ربط ابن مسجّل",
      "done": "إنهاء"
    },
    "join": {
      "title": "انضمّ إلى أستاذك",
      "text": "اكتب الرمز الذي أعطاك إياه أستاذك.",
      "reminder": "أرسل لك أستاذك رابطًا؟ افتحه فقط: ستصل مباشرة إلى مجموعته."
    },
    "young": {
      "share": "إرسال الرابط إلى وليّي",
      "shareText": "هل يمكنك إنشاء حسابي على eLearn؟ لن يستغرق الأمر سوى دقيقتين:",
      "copied": "تمّ نسخ الرابط: أرسله إلى وليّك.",
      "copyFailed": "تعذّر نسخ الرابط."
    }
  },
  "start": {
    "title": "للبدء بسهولة",
    "finishTitle": "أكمل ملفّك",
    "dismiss": "إخفاء البطاقة",
    "doneSr": "(تمّ)",
    "allDone": "كل شيء جاهز، بالتوفيق!",
    "items": {
      "profile": "إكمال ملفّي (الصورة والتقديم)",
      "group": "إنشاء مجموعتي الأولى",
      "student": "استقبال أول تلميذ",
      "child": "إضافة ابني",
      "join": "الانضمام إلى مجموعة أستاذي"
    }
  }
}
```

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/fr.json "${TMPDIR:-/tmp}/i18n-t5-fr.json"
node "${TMPDIR:-/tmp}/merge-i18n.mjs" public/i18n/ar.json "${TMPDIR:-/tmp}/i18n-t5-ar.json"
```

- [ ] **Step 12: Build et contrôles**

Run: `cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build`
Expected : build réussi, sans avertissement de budget ; `Initial total` ≈ **568,5 kB** (mesuré 568,53 kB).

```bash
cd /Users/amine/Desktop/elearn/elearn-frontend
grep -rn "childForm\|linkForm" src/app/features/parent/children.page.ts                  # vide (déplacés)
grep -rn 'data-testid="child-submit"\|data-testid="link-submit"' src/app/features/parent # dans child-create-form / child-link-form
grep -rn "localStorage" src/app/features/onboarding                                      # seulement getting-started.component.ts (try/catch)
```

- [ ] **Step 13: Vérification manuelle**

- Parent : étape 1 avec `12 34` → « Numéro tunisien de 8 chiffres » ; avec `20 123 456` → étape 2 ; « Créer le compte de mon enfant » → carte d'identifiants → retour à la liste (l'enfant apparaît) ; « Lier un enfant déjà inscrit » avec un code faux → message `errors.PARENT_CODE_INVALID` ; « Terminer » → confettis → `/parent` avec la carte « Pour bien démarrer » cochée.
- Élève : année de naissance = année en cours − 12 → écran d'arrêt, onglet Réseau sans aucun `POST /api/me/onboarding` ; « Envoyer le lien à mon parent » (mobile : feuille de partage ; ordinateur : toast « Lien copié ») ; « Retour » → étape 1. Année − 16 → étape 2 ; code d'un groupe → page `/join/…`.
- Fermer l'onglet après l'étape 1 du prof → `/teacher` affiche « Termine ton profil » ; « Compléter mon profil » → `/welcome` à l'étape 2 sur 3 ; « Masquer la carte » → elle ne revient pas au rechargement (navigation privée : elle revient, sans erreur).
- `/?role=PARENT` (déconnecté) : carte Parent entourée avec le badge « Conseillé » ; clic → inscription avec la carte Parent cochée.

- [ ] **Step 14: Commit**

```bash
git -C /Users/amine/Desktop/elearn/elearn-frontend add src/app/features/parent/child-create-form.component.ts src/app/features/parent/child-link-form.component.ts \
  src/app/features/parent/children.page.ts src/app/features/onboarding/parent-contact-step.component.ts src/app/features/onboarding/parent-children-step.component.ts \
  src/app/features/onboarding/student-profile-step.component.ts src/app/features/onboarding/student-join-step.component.ts src/app/features/onboarding/young-stop.component.ts \
  src/app/features/onboarding/getting-started.component.ts src/app/features/onboarding/onboarding.page.ts src/app/features/teacher/groups-list.page.ts \
  src/app/features/student/my-groups.page.ts src/app/features/home/home.page.ts src/app/features/join/join.page.ts public/i18n/fr.json public/i18n/ar.json
git -C /Users/amine/Desktop/elearn/elearn-frontend commit -m "feat(onboarding): étapes parent et élève, carte « Pour bien démarrer », accueil avec rôle pré-sélectionné" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

## Task 6: Vérification finale (compilation, build, budget, sécurité, i18n) et parcours manuels §8

**Files:** aucun (vérification seulement).

**Interfaces:** Consumes : tout le livrable des tâches 1 à 5.

- [ ] **Step 1: Compilation et build**

```bash
cd /Users/amine/Desktop/elearn/elearn-backend && ./mvnw -q compile && ./mvnw -q test-compile
cd /Users/amine/Desktop/elearn/elearn-frontend && npx ng build
```

Attendu :
- backend et `test-compile` sans erreur ;
- `ng build` réussi, sans avertissement `exceeded maximum budget` ;
- ligne `Initial total` ≤ **570 kB** (attendu ≈ 568,5 kB ; départ 567,15 kB) ;
- l'assistant reste paresseux : `grep -l "app-teacher-intro-step" dist/*/browser/main-*.js` → vide.

- [ ] **Step 2: Greps de sécurité et de cohérence**

Depuis `elearn-frontend` :

```bash
grep -rn "desired_role" src/app                                  # uniquement core/auth/auth.service.ts (desiredRole)
grep -rn "prompt: 'create'" src/app                              # vide
grep -rn "innerHTML\|bypassSecurityTrust" src/app/features/onboarding src/app/features/parent   # vide
grep -rn "auth.register(" src/app --include=*.ts | grep -v spec  # home (register(role)), join (STUDENT / PARENT)
```

Depuis `elearn-backend` :

```bash
grep -rn "tn.elearn.files\|tn.elearn.groups" src/main/java/tn/elearn/identity                      # vide
grep -rn "PLATFORM_ADMIN -> throw" src/main/java/tn/elearn/identity/internal/OnboardingService.java  # 1 ligne (inchangée)
```

Depuis `elearn-infra` :

```bash
grep -rn "no_esc" keycloak/themes | grep -v "kcSanitize("          # seulement le commentaire de template.ftl
grep -rn "http://\|https://" keycloak/themes | grep -v xmlns        # vide
python3 -m json.tool keycloak/realm/elearn-realm.json > /dev/null && echo "realm OK"
```

Relecture des dépendances Modulith (pas de `ModularityTests`, consigne) : `identity` → `shared` ; `files` → `identity` (port `AvatarFiles`, `UserDirectory`) ; `groups` → `identity` (port `GroupFacts`) ; aucun cycle.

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

Attendu : deux listes vides. Thème : `diff` des clés de `messages_fr.properties` / `messages_ar.properties` (tâche 1, étape 11) toujours vide.

- [ ] **Step 4: Mettre le Keycloak de dev à jour — avec l'accord de l'utilisateur**

Le conteneur `elearn-keycloak-1` existe déjà et le realm n'est pas réimporté. **Demander l'accord explicite de l'utilisateur**, puis appliquer l'option qu'il choisit (procédure détaillée dans `elearn-infra/README.md`, section « Thème de connexion ») :
1. réinitialisation complète : `cd /Users/amine/Desktop/elearn/elearn-infra && docker compose down -v && docker compose up -d` (efface comptes et données de dev) ;
2. ou recréation du seul conteneur Keycloak pour monter le thème (`docker compose up -d keycloak`), puis réglages dans la console (thème, attribut `role`, Home URL, mapper `desired_role`).

Sans accord : faire seulement les parcours 8.1, 8.5 (URL `/registrations?…&role=TEACHER` ouverte à la main) et 8.7 sur les pages du Keycloak jetable de la tâche 2, étape 9 (le frontend n'est pas branché sur ce Keycloak), et le noter dans le compte rendu.

- [ ] **Step 5: Parcours manuels de la spec §8**

Navigateurs : A (ordinateur, Chrome), B (téléphone ou fenêtre ≤ 400 px), une fenêtre privée par compte. Mailpit : http://localhost:8025.

| § | Action | Résultat attendu | Tâche de référence |
|---|---|---|---|
| 8.1 | Connexion et inscription en FR puis AR, en A et B ; tout au clavier (Tab, Espace sur les cartes, Entrée) ; contrastes (outil du navigateur) | Thème eLearn partout, `dir="rtl"` en arabe, cartes pleine largeur < 480 px, focus visible, cibles ≥ 44 px, aucun style Keycloak par défaut | 1, 2 (étape 9) |
| 8.2 | Accueil « Prof » → inscription (carte Prof cochée) → e-mail de vérification (Mailpit) → assistant pré-sélectionné Prof → 3 étapes, une fois en remplissant tout, une fois en passant les étapes 2 et 3 | « Étape n sur 3 », photo ronde, groupe créé avec code d'invitation, « C'est prêt ! », espace prof avec la carte (cases cochées selon l'état) | 4 (étapes 9, 13), 5 (étape 9) |
| 8.3 | Inscription Parent → étape 2 : créer un compte enfant → identifiants affichés → se déconnecter, se connecter avec le compte enfant | Carte d'identifiants ; l'enfant se connecte sur le thème eLearn sans écran supplémentaire | 5 (étapes 4, 13), 2 (étape 9) |
| 8.4 | Inscription Élève ≥ 15 ans → rejoindre un prof par code ; Élève < 15 ans | Page `/join/…` puis groupe ; écran d'arrêt, lien partagé ou copié, aucun `POST /api/me/onboarding` | 5 (étapes 5, 6, 13) |
| 8.5 | Accueil déconnecté → « Je suis prof » | Page d'inscription Keycloak, carte Prof cochée ; changer de langue avant de choisir garde la pré-sélection | 2 (étape 9), 4 (étape 13) |
| 8.6 | Mot de passe oublié de bout en bout (Mailpit) ; ouvrir deux fois le lien (lien expiré) ; admin plateforme : OTP (prod ou action « Configure OTP » activée à la main en dev) | Pages « Mot de passe oublié », « Nouveau mot de passe », message de lien expiré avec « Retour à l'application », QR code et saisie du code | 1, 2 |
| 8.7 | Erreurs : e-mail déjà utilisé, mot de passe de 3 caractères, mots de passe différents, aucun rôle choisi | Message traduit sous le champ concerné, relié par `aria-describedby` ; valeurs saisies conservées (rôle compris) | 1 (étape 4), 2 (étape 9) |
| 8.8 | Compte créé avant le chantier (sans `role`), sans préférence locale (stockage vidé) | Connexion sans écran Keycloak supplémentaire ; écran de choix du rôle dans l'assistant | 2 (étape 9), 4 (étape 9) |
| 8.9 | Prof : fermer l'onglet après l'étape 1, rouvrir l'application | `/teacher` avec « Termine ton profil » ; reprise par `/welcome` à l'étape 2 sur 3 | 5 (étape 13) |

Critères de réussite (spec §9) à noter dans le compte rendu :
- aucune page Keycloak au style par défaut rencontrée pendant les parcours ;
- temps mesuré pour « inscription prof + premier groupe » (objectif : moins de 5 minutes) ;
- `Initial total` mesuré (étape 1) ≤ 600 kB (plafond du chantier 570 kB) ; compilation et build verts.

- [ ] **Point de contrôle**

Aucun fichier modifié, aucun commit. Consigner dans le compte rendu de livraison : résultats des parcours 8.1 à 8.9, taille initiale mesurée, option retenue pour le Keycloak de dev (étape 4), tests existants devenus obsolètes (écart 23, non lancés).

---

## Couverture de la spec (auto-revue)

| Spec | Tâche |
|---|---|
| §1 Thème Keycloak, partage identité / profil, `role` simple pré-sélection, hors périmètre (Google, e-mails, photo élève, vitrine, chantier 2) | 1, 2, 3 ; écarts 1, 15 ; rien d'autre n'est touché |
| §2.1 Dossier, `theme.properties` (`parent=base`, `locales=fr,ar`), montage dev/prod, cache dev, realm (`loginTheme`, i18n), `make-realm.py` | 1 (étape 1), 2 (étapes 2, 4 à 6) |
| §2.2 Mise en page commune, `lang`/`dir`, sélecteur FR/AR, gabarits listés, erreurs sous le champ avec `aria-describedby` | 1 (étapes 2 à 7) ; écart 8 |
| §2.3 CSS maison aux jetons de l'app, RTL logique, mobile d'abord, AA, 44 px, focus, `prefers-reduced-motion`, police sans CDN, messages FR/AR | 1 (étapes 8, 9) ; écarts 7, 9 |
| §2.4 Profil utilisateur `role` (requis pour les users, options, permissions, annotation), mapper `desired_role`, pré-sélection `?role=` par script local, comptes enfants | 2 (étapes 2, 3, 9), 1 (étapes 4, 10), 4 (étape 2) ; écarts 1 à 4, 6 |
| §3.1 Assistant (étape n sur N, progressbar textuelle, Retour, action unique, Passer), rôle du claim puis local, écran de choix, compte créé à la 1ʳᵉ étape, carte « Termine ton profil », confettis et redirection | 4 (étapes 3, 9), 5 (étapes 7, 8) ; écarts 16 à 20 |
| §3.2 Prof : profil (puces + autre, niveaux par cycle, ville), présentation (photo ≤ 5 Mo jpeg/png/webp, aperçu rond, ≤ 500 caractères avec compteur), premier groupe (version courte + `group-created`) | 4 (étapes 6 à 8) |
| §3.3 Parent : téléphone +216, enfants (liste en direct, création et identifiants, règle < 15 ans, liaison par code) | 5 (étapes 1 à 4) ; écart 22 |
| §3.4 Élève : niveau, année, arrêt < 15 ans avec partage / copie du lien vers l'accueil Parent, aucun compte ; rejoindre un prof | 5 (étapes 5, 6, 10) ; écart 21 |
| §3.5 Carte « Pour bien démarrer » (prof 3 actions, parent 1, élève 1), fermeture mémorisée par utilisateur avec repli | 5 (étapes 2, 8, 9) |
| §4 `OnboardingRequest` (niveaux, téléphone), `PUT teacher-profile`, `PUT parent-profile`, `GET /api/me` (`avatarUrl`, `profileCompletion`), V18, règle d'accès photo, OpenAPI + types | 3 ; écarts 11 à 14 |
| §5 Erreurs et cas limites | 1 (messages), 3 (codes), 4 et 5 (Réessayer, saisie conservée, `PLAN_LIMIT_REACHED`, écran de rôle, < 15 ans, `notOnboardedGuard` inchangé) |
| §6 Sécurité (`desired_role` sans droit, échappement, pas de script tiers, photos limitées) | Review Focus 1, 3, 4 ; 2 (étapes 8, 9), 3 (étape 13), 6 (étape 2) |
| §7 Dev et prod (montage, realm, instance lancée, documentation) | 2 (étapes 4 à 7), 6 (étape 4) ; écart 25 |
| §8 Vérification manuelle | 6 (étape 5) et vérifications de chaque tâche |
| §9 Critères de réussite | 6 (étapes 1, 5) |
| §10 Découpage | Livraison 1 → tâches 1 et 2 (thème séparé du realm, trop gros pour une tâche) ; 2 → 3 ; 3 → 4 ; 4 → 5 ; 5 → 6 |

## Auto-relecture

- **Placeholders :** aucun « TBD », « à compléter » ni renvoi « similaire à la tâche N » : chaque fichier créé est donné en entier, chaque fichier modifié par un diff unifié produit depuis une copie compilée. Les seuls renvois sont des réutilisations explicites d'outils (fusion i18n de la tâche 4 réutilisée en tâche 5, captures du Keycloak jetable).
- **Cohérence des noms entre tâches :**
  - claim `desired_role` (tâche 2) = lecture `payload.desired_role` dans `AuthService.desiredRole()` (tâche 4) ;
  - paramètre `role` et valeurs `TEACHER|STUDENT|PARENT` : validateur du profil (tâche 2), `role-preselect.js` (tâche 1), `AuthService.register(role)` (tâche 4), `HomePage` / `JoinPage` (tâche 5) ;
  - préfixe `elearnRole` : annotation `inputOptionLabelsI18nPrefix` (tâche 2) = clés `elearnRole.<RÔLE>` (tâche 1) ;
  - `profileCompletion.missing` : valeurs `bio`, `avatar`, `group`, `child` (tâche 3, `MeService.completion`) = `resumeStep` (tâche 4) et `startItems` (tâche 5) ;
  - `PUT /api/me/teacher-profile` / `updateTeacherProfile` (tâche 3) = `MeApi.updateTeacherProfile` (tâche 4) ; `UpdateParentProfileRequest` / `MeApi.updateParentProfile` produits pour la reprise des coordonnées (non appelés par l'assistant, qui envoie le téléphone à l'onboarding) ;
  - route `/welcome` (tâche 4) = action « profil » de la carte (tâche 5) ;
  - `StepId` : `teacher-profile`, `teacher-intro`, `teacher-group`, `parent-contact`, `parent-children`, `student-profile`, `student-join` identiques dans `onboarding-flow.ts` et les `@case` de la page.
- **Hypothèses vérifiées :** gabarits et variables FreeMarker (lus dans `org.keycloak.keycloak-themes-26.0.8.jar` et les classes de `keycloak-services`), format d'import du profil utilisateur, refus d'affichage avec `edit=["admin"]`, absence de `prompt=create`, `urlHandler` d'`angular-auth-oidc-client` 22.0.1, compilation backend, démarrage du contexte Spring, build frontend et tailles.
