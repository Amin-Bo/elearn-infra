# Suppression d'un enfant, vitrine du prof et annuaire des profs — conception

- **Date :** 2026-10-12
- **Statut :** validé en brainstorming, en attente de relecture écrite.
- **Branche :** `feature/espaces-utilisateurs` (suite du chantier « arrivée d'un nouvel utilisateur »).
- **Specs liées :** `2026-10-10-arrivee-utilisateur-design.md` (photo et présentation du prof, multi-rôle) ; `2026-10-05-elearn-platform-design.md` §4 (identité, comptes enfants), §13 (protection des mineurs, INPDP) ; `2026-10-06-refonte-ux-design.md` §0 (règles UX).
- **Contraintes permanentes :**
  - **Git : aucune écriture.** Ni add, ni commit, ni push : l'utilisateur commite lui-même. Les plans utilisent des « points de contrôle » (liste des fichiers modifiés). Ne jamais toucher aux fichiers non commités de l'utilisateur dans `elearn-infra` (`prod/make-realm.py`, `prod/.env.example`, `prod/docker-compose.mailpit.yml`, `.idea/`).
  - **Docker :** aucun arrêt ni redémarrage de conteneur existant sans accord ; conteneurs jetables `docker run --rm` autorisés.
  - **npm :** toujours via `npx -y npm@11.21.0`.
  - **Frontend :** règles §0 de la refonte UX.
- **Tests (consigne utilisateur) :** aucun test automatique ; `./mvnw -q compile` / `test-compile` et `npx ng build` ; vérification manuelle (§7).

## 1. Décisions de cadrage

| Sujet | Décision |
|---|---|
| Multi-rôle | **Voulu** : un même compte peut être prof et parent (et inversement). Aucune règle n'empêche le cumul ; chaque espace s'affiche selon les rôles détenus. |
| Supprimer un enfant | Compte **créé par le parent** → suppression définitive du compte et de ses données. Enfant **inscrit lui-même puis lié** → simple déliaison, son compte reste intact. |
| Vitrine du prof | Page de présentation façon CV : photo, titre, présentation, diplômes, parcours, modalités, tarif indicatif, contacts choisis. **Non publiée par défaut** ; le prof la publie. |
| Annuaire | `/profs` : recherche des profs ayant publié leur vitrine, **réservé aux comptes connectés** (parents et élèves ; les profs y ont aussi accès). Pas de page publique sans compte dans cette version. |
| Contacts | WhatsApp, téléphone, e-mail, **chacun activé séparément** par le prof. **Visibles seulement par les parents, les profs, l'admin et les élèves non gérés par un parent et âgés d'au moins 19 ans « à l'année »** (année courante − année de naissance ; la date exacte est inconnue). Le profil élève est testé **avant** les autres rôles : un élève géré par un parent ou sous ce seuil ne voit aucun contact, même s'il est aussi parent ou prof ; il voit la vitrine sans les contacts, avec « Demande à ton parent de contacter ce prof ». Un compte parent ou prof ne peut pas ajouter un profil élève mineur (moins de 18 ans, `ROLE_NOT_ALLOWED`). |
| Modération | L'admin plateforme peut masquer une vitrine. Pas de signalement par les utilisateurs dans cette version. |
| Hors périmètre | Avis/notes, messagerie interne, page publique indexable, justificatifs de diplômes, badge « vérifié », paiement, nouvelles fonctions de gestion de groupes. |

## 2. Supprimer ou retirer un enfant

### 2.1 Règles
- Endpoint : `DELETE /api/parent/children/{studentId}` (rôle PARENT, lien `ACTIVE` avec cet élève, sinon 404).
- **Si l'élève est géré par ce parent** (`StudentProfile.managedByParent = true` et compte créé par ce parent) → **suppression du compte** :
  1. Publication de l'événement public `identity.ChildAccountDeleted(studentId, parentId, displayName)` dans la transaction.
  2. Suppression dans `identity` : liens parent–enfant (tous parents), codes parent, profil élève, `app_user`.
  3. Après commit : suppression de l'utilisateur Keycloak (`KeycloakAdminGateway.deleteUser`). En cas d'échec Keycloak : journalisé et retenté par l'Event Publication Registry (le listener Keycloak est un `@ApplicationModuleListener` dans `identity`) ; le compte applicatif est déjà supprimé, la connexion échoue donc proprement (`CurrentUserProvider` ne recrée pas d'utilisateur pour un sub supprimé — voir §2.3).
  4. Chaque module écoute `ChildAccountDeleted` et efface ses données de l'élève :
     - `groups` : adhésions (statut `REMOVED` puis suppression des lignes), demandes et consentements liés ; publie `MemberRemoved` pour chaque groupe actif afin que le prof soit notifié comme pour un retrait (raison « compte supprimé par le parent »).
     - `live` : présences, avis d'absence, jetons/participations.
     - `courses` : progression (`lesson_progress`).
     - `notifications` : notifications, préférences, abonnements push, flux calendrier.
     - `files` : aucun fichier n'appartient à un compte enfant (pas d'upload élève) ; rien à faire.
- **Sinon** (élève autonome lié par code) → **déliaison** : le lien `ParentChildLink` passe à `REVOKED` ; aucune donnée de l'élève n'est supprimée ; l'élève n'est pas notifié (le parent peut se relier plus tard avec un nouveau code).
- Réponse : `{ outcome: "DELETED" | "UNLINKED" }`.

### 2.2 Interface (`/parent` et étape « Mes enfants » de l'assistant)
- Sur chaque fiche enfant : menu ou bouton secondaire **« Supprimer le compte »** (enfant géré) ou **« Retirer de mon espace »** (enfant lié).
- Feuille de confirmation :
  - suppression : texte « Le compte de {prénom}, sa progression, ses présences et ses groupes seront supprimés définitivement. » + champ « Tapez {prénom} pour confirmer » (comparaison insensible à la casse et aux espaces) + bouton danger ;
  - déliaison : texte « {prénom} ne sera plus visible dans votre espace. Son compte n'est pas supprimé. » + bouton.
- Après succès : retrait de la liste, toast, focus sur le titre de la liste.

### 2.3 Sécurité
- Contrôle d'accès : seul un parent lié `ACTIVE` ; la **suppression** exige en plus que ce parent soit **celui qui a créé le compte**. Si cette information n'est pas déjà stockée, ajouter `student_profile.created_by_parent_id` (migration V19, renseignée à la création d'un compte enfant ; pour les comptes enfants existants, renseignée avec le parent du premier lien `ACTIVE`). Un autre parent lié (second parent) ne peut que **retirer** l'enfant de son espace.
- `CurrentUserProvider` / `UserProvisioner` : un jeton résiduel d'un compte supprimé (sub inconnu, et marqué supprimé) ne doit pas recréer un utilisateur : table `deleted_account(sub, deleted_at)` consultée par le provisionnement → 401. Purge après 30 jours.
- Journal : la suppression est tracée (`log.info` avec ids, sans nom).

## 3. Vitrine du prof

### 3.1 Données (migration V19, module `identity` — le profil prof y vit déjà)
```
teacher_showcase      teacher_id varchar(64) pk references app_user,
                      published boolean not null default false,
                      hidden_by_admin boolean not null default false,
                      headline varchar(120) null,            -- ex. « Professeur de mathématiques »
                      about varchar(2000) null,              -- présentation longue (la bio courte de l'arrivée reste en résumé)
                      teaching_modes varchar(40)[] not null default '{}',   -- ONLINE | IN_PERSON | AT_HOME
                      price_note varchar(120) null,          -- texte libre, ex. « 40 DT / mois »
                      contact_whatsapp varchar(16) null,     -- +216XXXXXXXX
                      contact_phone varchar(16) null,
                      contact_email varchar(254) null,
                      show_whatsapp boolean not null default false,
                      show_phone boolean not null default false,
                      show_email boolean not null default false,
                      updated_at timestamptz not null
showcase_diploma      id uuid pk, teacher_id varchar(64) references teacher_showcase on delete cascade,
                      position int not null, title varchar(160) not null,
                      institution varchar(160) null, year int null
showcase_experience   id uuid pk, teacher_id varchar(64) references teacher_showcase on delete cascade,
                      position int not null, role varchar(160) not null, organization varchar(160) null,
                      start_year int not null, end_year int null,   -- null = aujourd'hui
                      description varchar(500) null
```
Bornes : 20 diplômes, 20 expériences ; années 1950–année courante ; `end_year ≥ start_year`.

### 3.2 Endpoints prof
- `GET /api/me/showcase` — vitrine complète du prof connecté, sans effet de bord : vue vide (brouillon) tant que le prof n'a rien enregistré. La vitrine est **créée au premier enregistrement** (PUT, ou publication), par une insertion sûre face à deux créations concurrentes. Tant qu'elle n'existe pas, l'admin voit « Aucune ».
- `PUT /api/me/showcase` — remplace en un appel : `headline`, `about`, `teachingModes`, `priceNote`, contacts + booléens `show*`, listes `diplomas[]` et `experiences[]` (ordre = position). Validation : téléphone/WhatsApp tunisiens normalisés (`PhoneNumbers` existant), e-mail valide, un canal `show*=true` exige sa valeur. Si le PUT rend **incomplète** une vitrine publiée (mêmes conditions que la publication), elle **repasse en brouillon** ; la réponse l'indique (`autoUnpublished`, `status`, `published`, `missing`).
- `POST /api/me/showcase/publish` / `POST /api/me/showcase/unpublish`. Publication refusée (`SHOWCASE_INCOMPLETE`, 400) si manquent : photo **ou** titre, au moins une matière, et la présentation (`about` ou bio).

### 3.3 Endpoints annuaire et lecture
- `GET /api/teachers?subject=&level=&city=&q=&page=` — vitrines `published = true` et `hidden_by_admin = false` de profs actifs (`subject` et `city` : 80 caractères au plus, `q` : 100 ; au-delà, 400 `VALIDATION_FAILED`), tri par mise à jour récente ; cartes : id, nom affiché, photo (URL de lecture), titre, matières, niveaux, ville, modes. 20 par page.
- `GET /api/teachers/{teacherId}` — vitrine complète **sans** contacts, plus un bloc `contact` :
  - le **profil élève du lecteur est testé d'abord** : s'il en a un et qu'il est géré par un parent (`managedByParent`) ou âgé de moins de 19 ans à l'année (`AgePolicy.mayReceiveContacts`, seuil `CONTACT_MIN_AGE_BY_YEAR = 19`), la réponse est `{ visible: false, reason: "MINOR" }`, **quels que soient ses autres rôles** (aucun numéro dans la réponse) ;
  - sinon `{ visible: true, whatsapp?, phone?, email? }` (seulement les canaux `show*`) si le lecteur est **parent**, **prof**, **admin**, ou **élève non géré âgé d'au moins 19 ans à l'année** ; tout autre lecteur (compte sans rôle autorisé) est traité comme mineur ;
  - un compte déjà parent ou prof ne peut pas ajouter un profil élève mineur (moins de 18 ans) : `POST /api/me/onboarding` répond 400 `ROLE_NOT_ALLOWED` ;
  - un prof voit toujours sa propre vitrine complète (aperçu), même non publiée ou masquée (champs `published` et `hiddenByAdmin`), et une vue vide s'il n'a encore rien enregistré.
- Vitrine non publiée ou masquée → 404 pour tout autre lecteur.
- Accès photo : la règle existante (photo lisible par tout utilisateur connecté) suffit.
- Admin : `POST /api/admin/teachers/{teacherId}/showcase/hide` et `/unhide` (rôle PLATFORM_ADMIN).

### 3.4 Interface prof — « Ma vitrine » (`/teacher/showcase`)
- Entrée dans la navigation prof.
- Formulaire en sections : En-tête (photo — réutilise l'envoi existant de l'assistant —, titre, ville, matières/niveaux en lecture avec lien « modifier » vers le profil), À propos (2000 caractères, compteur), Diplômes (liste ajout/suppression/monter/descendre), Parcours (idem, « en cours » coché ⇒ pas d'année de fin), Modalités et tarif, Contact (trois champs + interrupteur « afficher » par canal, avec rappel « visible par les parents et les élèves majeurs uniquement »).
- Enregistrement explicite (bouton « Enregistrer »), garde de sortie si modifications non enregistrées (garde existante `unsavedChanges`).
- Bandeau d'état : « Brouillon — non visible » / « Publiée » + bouton Publier/Retirer ; erreurs `SHOWCASE_INCOMPLETE` listées par champ.
- « Aperçu » : ouvre la page vitrine telle que la voit un parent.
- Carte « Pour bien démarrer » du prof : action supplémentaire « Publier ma vitrine » (hors complétion du profil).

### 3.5 Interface parent / élève
- **Annuaire `/profs`** (entrée de navigation « Trouver un prof » pour parents et élèves ; barre du bas élève : accessible depuis « Mes groupes » plutôt qu'un 6ᵉ onglet) : filtres matière, niveau, ville (champ texte), recherche libre, cartes, pagination « Voir plus », état vide.
- **Page vitrine `/profs/:teacherId`** : en-tête (photo, nom, titre, ville, matières, niveaux, modes, tarif), À propos (`dir="auto"`, texte brut, retours à la ligne conservés), Diplômes, Parcours (frise simple), Contact :
  - visible → boutons **WhatsApp** (`https://wa.me/216XXXXXXXX`, nouvel onglet, `rel="noopener noreferrer"`), **Appeler** (`tel:`), **E-mail** (`mailto:`) ;
  - mineur → encart « Demande à ton parent de contacter ce prof » + bouton de partage du lien de la vitrine (`navigator.share` ou copie).
- **Liens depuis les groupes** : sur la page d'un groupe côté élève et sur la fiche enfant côté parent, « Voir la vitrine de {prof} » si elle est publiée.
- **Admin** (`/admin`) : sur la ligne d'un prof, bouton « Masquer la vitrine / Réafficher ».

## 4. Sécurité et vie privée
- Aucun contact n'est renvoyé par l'API à un élève mineur (filtrage côté serveur, pas seulement à l'affichage).
- Champs texte rendus en texte brut (interpolation Angular), jamais en HTML ; liens de contact construits à partir de valeurs normalisées et validées côté serveur.
- Annuaire : pagination bornée (20), pas d'export ; limite de débit simple sur `GET /api/teachers` (60 requêtes/minute/utilisateur, mécanisme en mémoire existant si présent).
- Suppression d'enfant : définitive, confirmée, tracée ; aucune donnée personnelle de l'enfant ne subsiste dans l'application (hors journaux techniques sans nom).

## 5. i18n et accessibilité
- Toutes les chaînes en FR (vouvoiement prof/parent, tutoiement élève) et AR, mêmes clés.
- Pluriels via `pluralKey` existant. Formulaires accessibles (labels, erreurs `aria-describedby`), listes réordonnables au clavier, cibles ≥ 44 px, contraste AA, RTL logique.

## 6. Erreurs
| Code | Cas |
|---|---|
| `NOT_FOUND` (404) | enfant non lié, vitrine non publiée/masquée/inexistante |
| `SHOWCASE_INCOMPLETE` (400) | publication sans photo/titre, matière ou présentation ; détail des champs manquants |
| `VALIDATION_FAILED` (400) | téléphone/e-mail invalide, bornes dépassées, canal affiché sans valeur |
| `RATE_LIMITED` (429) | annuaire interrogé trop vite |

## 7. Vérification manuelle
1. Parent : supprimer un enfant créé par lui → plus de compte (connexion refusée), plus de trace dans les groupes ; le prof reçoit la notification de retrait.
2. Parent : retirer un enfant autonome lié → l'enfant disparaît de l'espace parent, son compte et ses groupes sont intacts.
3. Multi-rôle : un prof qui est aussi parent voit ses deux espaces et peut supprimer son enfant.
4. Prof : remplir la vitrine (diplômes, parcours réordonnés, contacts), publier ; publication refusée si incomplète avec les champs indiqués.
5. Parent : annuaire → filtres → vitrine → WhatsApp ouvre la bonne conversation, téléphone et e-mail fonctionnent.
6. Élève majeur : voit les contacts ; élève mineur (compte enfant) : ne voit pas les contacts (vérifier aussi la réponse API), voit l'encart parent.
7. Admin : masquer une vitrine → disparaît de l'annuaire et renvoie 404 ; réafficher.
8. FR/AR, mobile, clavier.

## 8. Critères de réussite
- Aucune coordonnée de prof n'est transmise à un élève mineur.
- Un parent trouve un prof par matière et ville et le contacte en deux clics.
- Supprimer un compte enfant ne laisse aucune donnée personnelle dans l'application.
- Budget initial frontend ≤ 600 kB ; compilation et build verts.

## 9. Découpage en livraisons (pour le plan)
1. Backend : `DELETE /api/parent/children/{id}`, événement `ChildAccountDeleted`, effacement par module, suppression Keycloak après commit, table `deleted_account`.
2. Frontend : actions « Supprimer le compte » / « Retirer de mon espace » sur `/parent` et dans l'assistant.
3. Backend : vitrine (V19, entités, endpoints prof, annuaire, lecture filtrée selon le lecteur, masquage admin), OpenAPI + types.
4. Frontend : « Ma vitrine » côté prof (éditeur, publication, aperçu) + action admin.
5. Frontend : annuaire `/profs`, page vitrine, liens depuis groupes et fiches enfant.
6. Vérification finale.
