# Arrivée d'un nouvel utilisateur : connexion, inscription et assistant par rôle — conception

- **Date :** 2026-10-10
- **Statut :** validé en brainstorming (sections 1 à 3), en attente de relecture écrite.
- **Branche :** `feature/espaces-utilisateurs` (créée depuis `main` dans les trois dépôts). Cette branche portera successivement trois chantiers, chacun avec sa spec :
  1. **ce document** — connexion/inscription aux couleurs d'eLearn + assistant d'arrivée selon le rôle ;
  2. gestion des enfants (parent) et des groupes (prof) — spec à venir ;
  3. vitrine publique du prof façon CV — spec à venir (s'appuie sur la photo et la présentation saisies ici).
- **Specs liées :** `2026-10-05-elearn-platform-design.md` §4 (identité, rôles), §6 (invitations et inscription) ; `2026-10-06-refonte-ux-design.md` §0 (règles UX contraignantes).
- **Contraintes permanentes :**
  - **Git :** travail uniquement sur `feature/espaces-utilisateurs`, un commit par tâche (message en français + `Co-Authored-By`), jamais sur `main`, aucun push ni fusion sans demande explicite.
  - **Docker :** jamais d'arrêt ni de redémarrage d'un conteneur existant sans accord ; `docker compose up -d` autorisé dans `elearn-infra`.
  - **npm :** toujours via `npx -y npm@11.21.0`.
  - **Frontend :** règles §0 de la refonte UX (data-testid, i18n FR/AR, utilitaires RTL logiques, `<bdi dir=ltr>` pour codes et numéros, a11y AA, cibles ≥ 44 px, une seule action noire par écran).
- **Tests (consigne utilisateur) :** aucun test automatique. Chaque tâche se termine par `./mvnw -q compile` et/ou `npx ng build`, puis relecture de code ; vérification fonctionnelle manuelle (§8).

## 1. Décisions de cadrage

| Sujet | Décision |
|---|---|
| Écrans de connexion/inscription | **Thème Keycloak personnalisé** (`elearn`, type `login`, FreeMarker + CSS), Keycloak garde toute la sécurité. Écartés : Keycloakify (2ᵉ techno frontend), formulaires dans l'app (mot de passe transitant par l'app, protections Keycloak perdues). |
| Partage des données | **Keycloak = identité** (rôle souhaité, prénom, nom, e-mail, mot de passe, langue). **Application = profil selon le rôle** (assistant en 2–3 étapes). |
| Rôle choisi à l'inscription | Attribut de profil Keycloak `role` ∈ {`TEACHER`, `STUDENT`, `PARENT`}, transmis dans le jeton. **Simple pré-sélection** : le rôle réel reste attribué par le backend à l'onboarding, une seule fois. |
| Hors périmètre | Connexion Google ; habillage des e-mails Keycloak (traduits, présentation par défaut) ; photo pour les élèves ; vitrine publique (chantier 3) ; nouvelles fonctions de gestion enfants/groupes (chantier 2). |

## 2. Thème Keycloak « elearn »

### 2.1 Emplacement et activation
- Dossier `elearn-infra/keycloak/themes/elearn/login/` : `theme.properties` (`parent=base`, `locales=fr,ar`), gabarits `.ftl`, `messages/messages_fr.properties`, `messages/messages_ar.properties`, `resources/css/elearn.css`, `resources/img/` (logo).
- Monté dans le conteneur Keycloak : `./keycloak/themes:/opt/keycloak/themes:ro` dans `docker-compose.yml` (dev) et `../keycloak/themes:/opt/keycloak/themes:ro` dans `prod/docker-compose.prod.yml`.
- Dev : cache des thèmes désactivé (`start-dev` le fait déjà) pour voir les modifications au rechargement.
- Realm de dev : `"loginTheme": "elearn"`, `"internationalizationEnabled": true`, `"supportedLocales": ["fr","ar"]`, `"defaultLocale": "fr"`. `prod/make-realm.py` recopie ces champs (il part du realm de dev).

### 2.2 Pages
Mise en page commune (`template.ftl`) : logo, carte centrée sur fond aux couleurs de l'application, titre, zone de messages, sélecteur de langue FR/AR, pied de page discret. `<html lang dir>` selon la locale (`dir="rtl"` pour `ar`).

| Gabarit | Contenu |
|---|---|
| `login.ftl` | Identifiant (e-mail ou nom d'utilisateur — les comptes enfants n'ont pas d'e-mail), mot de passe (bouton afficher/masquer), « Rester connecté », lien « Mot de passe oublié ? », lien « Créer un compte » |
| `register.ftl` | **Cartes de rôle** Prof / Élève / Parent (boutons radio stylés, obligatoires, pré-cochés si `?role=` est présent dans l'URL d'autorisation — voir §2.4), prénom, nom, e-mail, mot de passe + confirmation, aide sur les règles du mot de passe ; sous la carte Élève : « Tu as moins de 15 ans ? C'est ton parent qui crée ton compte. » |
| `login-reset-password.ftl`, `login-update-password.ftl` | Demande de lien, puis nouveau mot de passe + confirmation |
| `login-verify-email.ftl` | « Un e-mail a été envoyé à … » + « Renvoyer l'e-mail » |
| `login-config-totp.ftl`, `login-otp.ftl` | Configuration OTP (QR code + code manuel + saisie) et saisie du code (admin plateforme) |
| `info.ftl`, `error.ftl`, `login-page-expired.ftl` | Messages (lien expiré, action effectuée, compte désactivé…) avec bouton de retour vers l'application |

Les messages d'erreur de champ (`messagesPerField`) s'affichent sous le champ concerné, reliés par `aria-describedby`.

### 2.3 Rendu
- `elearn.css` écrit à la main, **mêmes jetons** que l'application (couleurs, rayons, police, tailles, boutons, champs, focus) repris de `elearn-frontend/src/styles.css` ; utilitaires logiques (`margin-inline`, `padding-inline`, `text-align: start`) pour le RTL ; aucun framework ni script tiers.
- Mobile d'abord (carte pleine largeur < 480 px), contraste AA, cibles ≥ 44 px, focus visible, `prefers-reduced-motion` respecté.
- Police : celle de l'application si elle est servie localement par le frontend ; sinon pile système. Aucune ressource chargée depuis un CDN externe.
- Toutes les chaînes du thème et les messages Keycloak utiles (erreurs de connexion, d'inscription, de mot de passe, d'e-mail) traduits dans `messages_fr` et `messages_ar`.

### 2.4 Attribut `role`
- **Profil utilisateur déclaratif** (Keycloak 26, `UPConfig` du realm) : attribut `role`, requis à l'inscription pour les utilisateurs (pas pour les comptes créés par l'API admin : comptes enfants, admin), validateur `options` = `TEACHER`, `STUDENT`, `PARENT`, modifiable par l'utilisateur uniquement à l'inscription (`permissions.edit = ["admin"]`, `view = ["admin","user"]`), annotation pour le rendu en cartes dans `register.ftl`.
- **Mapper** de protocole sur le client `elearn-frontend` : attribut utilisateur `role` → claim `desired_role` dans le jeton d'accès et l'ID token.
- **Pré-sélection depuis l'application :** les boutons « Je suis prof / élève / parent » de l'accueil lancent l'inscription (`prompt=create`, comme aujourd'hui) avec un paramètre supplémentaire `role=TEACHER|STUDENT|PARENT` dans l'URL d'autorisation. La première page d'inscription est rendue à cette URL : un petit script du thème (`resources/js/role-preselect.js`, fichier local, pas de script en ligne ni tiers) lit `role` dans `location.search` et coche la carte correspondante **seulement si aucune n'est déjà cochée** (valeur invalide ignorée). Après une erreur de formulaire, Keycloak ré-affiche la valeur soumise. Le rôle reste modifiable sur la page ; la préférence locale `PreferredRole` existante est aussi renseignée, en secours pour l'assistant.
- Comptes enfants (créés par le parent via l'API admin) : pas d'attribut `role` requis ; ils passent par le flux existant.

## 3. Assistant d'arrivée (frontend)

### 3.1 Déroulé commun
- Route `/onboarding` existante, gardée par `notOnboardedGuard` (inchangé), refaite en **assistant par étapes** : en-tête « Étape n sur N » + barre de progression (`role="progressbar"`, valeur textuelle), bouton « Retour », bouton principal unique par étape, « Passer cette étape » (lien) pour les étapes facultatives.
- Rôle pré-sélectionné depuis le claim `desired_role` (puis `PreferredRole` local en secours). **Écran de choix du rôle** affiché seulement si aucun des deux n'est disponible (comptes antérieurs).
- **Le compte applicatif est créé à la validation de la première étape** (`POST /api/me/onboarding`). Les étapes suivantes enregistrent au fur et à mesure (appels du §4). Fermer l'onglet après la 1ʳᵉ étape n'empêche pas d'utiliser l'application : l'espace du rôle affiche une carte « Termine ton profil » tant que `profileCompletion` est incomplet.
- Fin : confettis (composant existant, désactivés si `prefers-reduced-motion`), redirection vers l'espace du rôle.

### 3.2 Prof (3 étapes)
1. **Profil** (obligatoire) : matières (pastilles existantes + champ « autre »), niveaux enseignés (cases à cocher groupées par cycle, `SCHOOL_LEVELS` existant), ville (facultative). Valide → `POST /api/me/onboarding` (rôle TEACHER, matières, niveaux, ville).
2. **Présentation** (facultative) : photo (image ≤ 5 Mo, jpeg/png/webp, envoyée via le module `files`, aperçu rond, recadrage centré par CSS) et présentation (≤ 500 caractères, compteur). → `PUT /api/me/teacher-profile`.
3. **Premier groupe** (facultative) : formulaire de création de groupe existant, version courte (nom, matière, niveau) ; affichage du lien/code d'invitation créé (composant `group-created` existant).

### 3.3 Parent (2 étapes)
1. **Coordonnées** (téléphone facultatif, format `+216` + 8 chiffres, normalisé côté serveur). Valide → `POST /api/me/onboarding` (rôle PARENT, téléphone).
2. **Mes enfants** (facultative) : liste mise à jour en direct ; « Créer le compte de mon enfant » (formulaire et carte d'identifiants existants, règle < 15 ans) ; « Lier un enfant déjà inscrit » (saisie du code parent existant).

### 3.4 Élève (2 étapes)
1. **Profil** : niveau, année de naissance. Si âge < 15 ans : écran d'arrêt (explication, bouton « Envoyer le lien à mon parent » — partage natif `navigator.share` si disponible, sinon copie — vers l'accueil de l'application avec le rôle Parent pré-sélectionné), **aucun compte créé** ; la règle est aussi appliquée par le backend (existant). Sinon → `POST /api/me/onboarding` (rôle STUDENT, niveau, année).
2. **Rejoindre un prof** (facultative) : saisie d'un code (flux `join-code` existant) ou rappel « ouvre le lien reçu de ton prof ».

### 3.5 Carte « Pour bien démarrer »
Sur l'espace de chaque rôle, tant qu'elle n'est pas fermée : 2–3 actions cochées automatiquement selon l'état (prof : profil complété, premier groupe, premier élève ; parent : un enfant lié ; élève : un groupe rejoint). Fermeture mémorisée par utilisateur (stockage local, avec repli silencieux si indisponible).

## 4. Backend

- `OnboardingRequest` : ajout de `levels` (prof) et `phone` (parent) ; validation (niveaux ∈ `SchoolLevel`, téléphone tunisien). Logique d'attribution du rôle inchangée (une seule fois, rôle ≠ PLATFORM_ADMIN).
- `PUT /api/me/teacher-profile` (prof) : `bio` (≤ 500), `avatarFileId` (image du prof, statut READY), `subjects`, `levels`, `city`.
- `PUT /api/me/parent-profile` (parent) : `phone`.
- `GET /api/me` : ajout de `avatarUrl` (URL de lecture si photo) et `profileCompletion` (`{ complete: boolean, missing: string[] }` selon le rôle : prof → `bio`, `avatar`, `group` ; parent → `child` ; élève → `group`).
- Migration **V18** : `app_user.avatar_file_id uuid null`.
- Accès à la photo : règle `FileAccessRule` du module identity — lisible par tout utilisateur connecté (la vitrine publique, chantier 3, ajoutera la lecture anonyme).
- Contrat OpenAPI et types frontend régénérés.

## 5. Erreurs et cas limites

| Cas | Comportement |
|---|---|
| E-mail déjà utilisé, mot de passe trop faible, mots de passe différents, rôle non choisi | Message traduit sous le champ (thème) |
| Échec d'enregistrement d'une étape | On reste sur l'étape, message + « Réessayer », saisie conservée |
| Limite de l'offre FREE au 1ᵉʳ groupe ou au compte enfant | Message `PLAN_LIMIT_REACHED` existant |
| Compte antérieur sans `desired_role` | Écran de choix du rôle |
| Élève < 15 ans | Arrêt côté client et refus côté serveur (existant) |
| Rôle déjà attribué | Assistant jamais reproposé (`notOnboardedGuard`) |
| Photo refusée (type, taille, quota) | Message existant du module `files` |

## 6. Sécurité
- `desired_role` n'accorde aucun droit ; seul `POST /api/me/onboarding` attribue un rôle, une fois, jamais `PLATFORM_ADMIN`.
- Gabarits FreeMarker : valeurs échappées (comportement par défaut du thème de base, ne jamais utiliser `?no_esc` sur une donnée utilisateur) ; aucun script tiers ; aucune donnée sensible ajoutée au thème.
- Photo : contrôles existants du module `files` (type, signature, quota) ; photos limitées aux profs et parents (minimisation des données des mineurs).

## 7. Dev et prod
- Montage du dossier `themes` (dev et prod), champs du realm (`loginTheme`, i18n, profil utilisateur, mapper) dans le realm de dev, repris par `make-realm.py`.
- **Instance de dev déjà lancée** : le realm n'est pas réimporté. Le guide de la tâche infra donne la procédure : soit réinitialisation (`docker compose down -v && docker compose up -d`, avec l'accord de l'utilisateur), soit réglages dans la console (thème, profil utilisateur, mapper) pas à pas.
- Documentation mise à jour : `elearn-infra/README.md` (thème), `docs/DEPLOIEMENT-PRODUCTION.md` et `docs/SERVEUR-TEST-WINDOWS.md` (montage du thème).

## 8. Vérification manuelle

1. Connexion et inscription en FR et en AR (RTL correct), sur mobile (≤ 400 px) et ordinateur ; navigation clavier complète ; contrastes.
2. Inscription Prof → e-mail de vérification → assistant pré-sélectionné Prof → 3 étapes (avec et sans les étapes facultatives) → espace prof avec carte « Pour bien démarrer ».
3. Inscription Parent → création d'un compte enfant dans l'assistant → identifiants affichés → l'enfant se connecte avec le nouveau thème.
4. Inscription Élève ≥ 15 ans → rejoindre un prof par code ; Élève < 15 ans → arrêt + lien parent, aucun compte créé.
5. Bouton « Je suis prof » de l'accueil → rôle pré-coché sur l'inscription.
6. Mot de passe oublié de bout en bout ; lien expiré ; OTP de l'admin plateforme.
7. Erreurs : e-mail déjà utilisé, mot de passe faible, rôle non choisi.
8. Compte existant avant le chantier (sans `role`) → écran de choix du rôle.
9. Fermer l'onglet après la 1ʳᵉ étape → carte « Termine ton profil » sur l'espace.

## 9. Critères de réussite
- Aucune page Keycloak au style par défaut visible par un utilisateur.
- Un prof crée son compte et son premier groupe en moins de 5 minutes (critère §1.5 de la spec d'origine).
- Budget initial frontend ≤ 600 kB ; compilation backend et build frontend verts.

## 10. Découpage en livraisons (pour le plan)
1. Infra : thème Keycloak (gabarits, CSS, messages FR/AR), montage dev/prod, realm (loginTheme, i18n, profil utilisateur `role`, mapper `desired_role`), `make-realm.py`, docs.
2. Backend : V18, `OnboardingRequest` enrichi, `PUT /api/me/teacher-profile`, `PUT /api/me/parent-profile`, `GET /api/me` (`avatarUrl`, `profileCompletion`), règle d'accès photo, OpenAPI + types.
3. Frontend : assistant (structure, choix du rôle, étapes prof).
4. Frontend : étapes parent et élève, accueil (« Je suis… » avec pré-sélection), carte « Pour bien démarrer » et « Termine ton profil », i18n.
5. Vérification finale (compilation, build, budget, greps) + parcours §8.
