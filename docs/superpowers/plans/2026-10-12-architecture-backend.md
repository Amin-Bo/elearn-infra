# Refactoring de l'architecture du backend — plan

**Objectif :** une organisation claire et évolutive des packages du backend (Spring Modulith), **sans aucun changement
fonctionnel** : mêmes endpoints, mêmes formats JSON, même schéma de base.

**Décidé avec le propriétaire du projet le 2026-10-12** : modules découpés par métier ; même structure en couches dans
chaque module ; garde-fous automatiques (Spring Modulith + ArchUnit) ; contrat OpenAPI identique octet pour octet.

## 1. Modules

| Module | Contenu |
|---|---|
| `shared` | sécurité, erreurs (`BusinessException`, `ErrorCode`), configuration, utilitaires (module ouvert) |
| `catalog` *(nouveau)* | référentiels : matières (`subject`), niveaux scolaires (`SchoolLevel`) |
| `identity` | comptes (`AppUser`), rôles, utilisateur connecté, Keycloak, profils prof/parent/élève, onboarding, `/api/me`, comptes supprimés |
| `family` *(nouveau)* | liens parent ↔ enfant, comptes enfants, codes parent, suppression/retrait d'un enfant |
| `showcase` *(nouveau)* | vitrine du prof, annuaire, rappels de vitrine |
| `groups`, `live`, `courses`, `notifications`, `files`, `billing`, `admin` | périmètre inchangé |

Sens des dépendances visé (aucun cycle) : `catalog` ← `identity` ← `family` ← `showcase` ← `groups` ← … ← `admin`.
Quand un module « bas » a besoin d'une information d'un module « haut », on inverse la dépendance : interface (SPI) dans
l'`api` du module bas, implémentée par le module haut (exemple existant : `identity.GroupFacts` implémenté par `groups`),
ou bien un événement.

## 2. Structure de chaque module `tn.elearn.<module>`

```
api/              seul package visible des autres modules (package-info : @NamedInterface("api"))
                  événements (records), enums/records partagés, interfaces de façade, SPI implémentées ailleurs
domain/           entités JPA, enums et objets valeur internes, règles métier pures
application/      services (@Service), implémentations des façades (<Nom>Impl), tâches planifiées, écouteurs d'événements,
                  interfaces de ports internes (ex. passerelle LiveKit) implémentées par infrastructure
infrastructure/   repositories Spring Data, requêtes JDBC, clients externes (Keycloak, MinIO, LiveKit, SMTP, Web Push),
                  @ConfigurationProperties, @Configuration techniques ; sous-packages permis (ex. infrastructure/keycloak)
web/              @RestController uniquement (+ helpers propres au web)
web/dto/          records de requête et de réponse de l'API (le contrat)
```

Règles de dépendance à l'intérieur d'un module (vérifiées par ArchUnit en fin de chantier) :

- `api` → rien d'interne au module (seulement `shared`, `api` d'autres modules, JDK/Spring).
- `domain` → `api`, `shared`.
- `application` → `domain`, `api`, `infrastructure`, `web.dto`, `shared`, `api` d'autres modules. **Jamais `web` (controllers).**
  (Choix pragmatique assumé : les services construisent directement les records du contrat `web.dto`.)
- `infrastructure` → `domain`, `api`, `application` (uniquement pour implémenter un port), `shared`. Jamais `web`.
- `web` → `application`, `domain`, `api`, `web.dto`, `shared`. Jamais `infrastructure`.
- `web.dto` → `api`, `domain` (enums), `shared`.
- Autres modules : uniquement `<module>.api` (et `shared`).

Conventions :

- **Les noms de classes ne changent pas** (les noms des schémas OpenAPI viennent des noms des DTO, les operationId des
  noms de méthodes des controllers). Seule exception : une classe concrète publique utilisée par d'autres modules
  devient une **interface du même nom dans `api`** + une implémentation `<Nom>Impl` dans `application` (les appelants ne
  changent pas). Exemple fait : `billing.api.PlanService` / `billing.application.PlanServiceImpl`.
- Visibilité : une classe ou un membre utilisé depuis un autre package du même module devient `public` (l'encapsulation
  entre modules reste garantie par Spring Modulith : seuls les `api` sont visibles des autres modules).
- Pas de package `internal` ni de classe à la racine d'un module (hors `package-info.java`).
- Commentaires et javadoc conservés ; aucune logique modifiée, sauf ce qu'exige la séparation des modules (façade,
  SPI, événement), toujours à comportement identique.
- Requête de lecture qui joint des tables d'un autre module (ex. annuaire : `teacher_showcase` + `app_user` +
  `teacher_profile`) : tolérée dans `infrastructure`, commentée comme telle.

## 3. Outils (scratchpad de la session)

- `mvjava.py <projet> <mapping>` : déplace des classes (`ancien.fqn.Classe nouveau.package` par ligne), réécrit
  package et imports dans tout le projet (main + test), développe les imports `tn.elearn…*`, fait suivre les tests
  `<Nom>Test`.
- `fixvis.py <projet>` : compile (main + test) et rend publics les types/membres signalés « is not public in ».

## 4. Vérifications après chaque étape

1. `./mvnw -q -o test-compile` sans erreur.
2. `./mvnw -q -o test -Dtest=ModularityTests` vert.
3. `./mvnw -q test -Dtest=OpenApiExportTest` puis `shasum openapi/openapi.json` =
   `a0776a3ffea76387f42d16459c8cf2ecc5eb8258` (contrat identique).

Aucune autre suite de tests n'est lancée (décision du projet : tests désactivés pour l'instant, seule la compilation des
tests est maintenue). Aucune écriture git (le propriétaire commite lui-même). Aucun conteneur Docker existant touché.

## 5. Décisions prises en cours de route

- Étape 2 : `identity.api.UserDirectory` (lectures `findAccount`, `findStudent`, `findTeacherProfile`…) et
  `identity.api.UserAccounts` (écritures) servent family et showcase ; SPI `identity.api.ParentFacts` implémentée par
  family ; `TeacherStudentRelation` dans `family.api` ; nouvel essai des effacements d'enfant dans
  `family.application.ChildAccountCleanupRetry`. `KeycloakAdminGateway` exposée dans `identity.api` (à resserrer plus tard).
- Les compteurs de rappel de vitrine quittent `teacher_profile` (table d'identity) pour une table du module showcase
  `teacher_showcase_reminder` (migration V23 qui copie les valeurs puis supprime les colonnes) — fait à l'étape 3.

## 6. Étapes

1. `billing` (pilote) — fait.
2. `catalog`, `identity`, `family`, `showcase` (découpage de l'actuel `identity`).
3. `groups`.
4. `live`.
5. `courses`.
6. `notifications`, `files`, `admin`, `shared`.
7. Test ArchUnit des règles de couches, vérification finale, page `ARCHITECTURE.md` dans le backend.
