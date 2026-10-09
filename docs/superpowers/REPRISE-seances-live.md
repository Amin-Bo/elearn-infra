# Reprise : sous-projet 4 « Séances live et agenda »

> **Mise à jour 2026-10-07 (fin de journée) : sous-projet 4 TERMINÉ.**
> Tâches 1 à 20, lots polish L1/L2, revue finale (backend + frontend) et sa vague de corrections : faits et relus.
> Ajout : migration de rattrapage `V14__repair_push_and_files.sql` (la base de dev avait une V13 fantôme).
> Restent, **sur demande uniquement** : Task 21 (e2e) et Task 22 (vérification globale).
> Vérifications manuelles à faire : salle LiveKit avec `auto_create: false` (rejoindre, ancien jeton refusé après « Terminer »), push réel (T20 Step 8), focus des fenêtres chat/participants, relecture AR par un arabophone.
> Détail : ledger `.superpowers/sdd/live/progress.md`.


> Point d'arrêt du **2026-10-07**, sur demande de l'utilisateur.
> Ce fichier sert à reprendre le travail dans une nouvelle session.

## 1. Pour reprendre

Dans une nouvelle session Claude Code ouverte dans `/Users/amine/Desktop/elearn`, colle ceci :

```
Reprends le sous-projet 4 (séances live) à partir de elearn-infra/docs/superpowers/REPRISE-seances-live.md.
Lis ce fichier, puis le ledger .superpowers/sdd/live/progress.md, et continue en mode sous-agents
(superpowers:subagent-driven-development) là où on s'est arrêté. Pas de git.
```

## 2. Documents de référence

| Quoi | Chemin |
|---|---|
| Spec validée (autorité) | `elearn-infra/docs/superpowers/specs/2026-10-06-seances-live-design.md` |
| Plan (22 tâches) | `elearn-infra/docs/superpowers/plans/2026-10-06-seances-live.md` |
| Inventaire maquette (textes FR/AR) | `elearn-infra/docs/design/maquettes/seance-inventaire.md` (+ `Screens Seance.dc.html`) |
| Spec plateforme / refonte UX | `specs/2026-10-05-elearn-platform-design.md`, `specs/2026-10-06-refonte-ux-design.md` |
| **Ledger (décisions + avancement)** | `.superpowers/sdd/live/progress.md` |
| Briefs par tâche | `.superpowers/sdd/live/task-N-brief.md` (+ `plan-header.md`) |
| Rapports / relectures | `.superpowers/sdd/live/task-N-report.md`, `task-N-review.md`, `task-N-fix-review.md` |
| Contrat des implémenteurs | `.superpowers/sdd/live/implementer-contract.md` |
| Gabarits de relecture | `.superpowers/sdd/live/reviewer-dispatch.md`, `reviewer-template.md`, `re-reviewer-template.md` |
| Diffs sans git | `.superpowers/sdd/live/snap.sh LABEL`, puis `review-pkg.sh BASE OUT` (instantanés dans `snapshots/`) |

## 3. Règles permanentes

- **Pas de git** : ni `git init`, ni commit.
- **Docker** :
  - interdits : `stop`, `kill`, `rm`, `restart`, `compose down/stop/restart`, `prune` ;
  - seul `docker compose up -d <service>` est autorisé dans `elearn-infra` ;
  - ne jamais toucher aux conteneurs qui ne s'appellent pas `elearn-*`.
- **npm** : toujours passer par `npx -y npm@11.21.0`.
- **Tests (consigne utilisateur)** : les implémenteurs écrivent le code et les tests du plan, mais ne lancent que leurs tests ciblés et le build.
  - Pas d'e2e.
  - Les Tasks 21 (e2e) et 22 (vérification globale) sont **différées** jusqu'à ce que l'utilisateur les demande.
- **Ports** :

  | Service | Port |
  |---|---|
  | Postgres | 5433 |
  | Keycloak | 8180 |
  | Backend | 8080 |
  | Frontend | 4200 |
  | LiveKit | 7880 (ws), 7881/tcp, **7882/udp** (port UDP unique) |
  | MinIO | 9000 / 9001 |

- **Base de dev** : elle est encore à Flyway **V9** (le backend n'a pas tourné depuis).
  - V10, V11 et V12 peuvent encore être modifiées.
  - **V13 est réservée au push** (Task 18).

## 4. Avancement (22 tâches + 2 mini-tâches)

| # | Tâche | État |
|---|---|---|
| 1 | Infra LiveKit + MinIO | ✅ terminée |
| 2 | Backend : dépendances, config, ErrorCode, GroupDirectory | ✅ |
| 3 | Backend : module `live`, V10, planification | ✅ (FOLLOWING mis à jour **en place**) |
| 4 | Backend : V11, agenda, détail, absence prévenue | ✅ |
| 5 | Frontend : contrat, LiveApi, heure de Tunis, i18n | ✅ |
| 6 | Frontend : agenda | ✅ |
| 7 | Frontend : formulaire de planification | ✅ (portée choisie **avant** la saisie) |
| 8 | Frontend : détail, absence, carte « Prochaine séance », bandeau | ✅ |
| — | Lot « polish L1 » (frontend) | ✅ |
| 9 | Backend : LiveKitGateway, jetons, fenêtres | ✅ |
| 10 | Backend : start/end, actions prof, webhooks | ✅ (verrou séance, `participant_sid`) |
| 11 | Backend : planificateur FREE / fin auto | ✅ |
| — | Mini-tâche « roster » (`GET /api/live/sessions/{id}/roster`) | ✅ |
| 12 | Frontend : LiveRoomService | ✅ |
| 13 | Frontend : lobby prof + pré-connexion élève | ✅ |
| **14** | **Frontend : salle (attente → direct, chat, main, réactions…)** | ⚠️ **implémentée, relecture « Changes requested », fix round 1 INTERROMPU** |
| 15 | Backend : module `files` (MinIO, URL présignées) | ✅ (2 tours de correction sécurité) |
| **16** | **Backend : présence, résumé, accès support** | ⚠️ **implémentation INTERROMPUE en cours (code partiel, tests non lancés)** |
| 17 | Frontend : présence, résumé + PDF, écran de fin élève | ⏳ à faire (dépend de 16) |
| 18 | Backend : Web Push (V13) | ⏳ |
| 19 | Backend : notifications des séances | ⏳ |
| 20 | Frontend : Web Push | ⏳ |
| 21 | e2e Playwright + captures | ⏸ différée (consigne utilisateur) |
| 22 | Vérification finale globale | ⏸ différée |

## 5. Prochaines actions, dans l'ordre

1. **Task 16 (backend), à reprendre.**
   - Faire d'abord `snap.sh t16-resume-base`.
   - L'agent a été stoppé en cours d'écriture : le code est partiel.
   - Relancer un implémenteur avec `task-16-brief.md` **et** les ajouts du contrôleur listés ci-dessous :
     - **calcul de présence** :
       - fusionner les intervalles chevauchants (deux onglets, reconnexions) ;
       - borner à `[started_at, ended_at]` (la salle d'attente ne compte pas) ;
       - un span ouvert est fermé à `ended_at` ;
       - un `left` arrivé avant le `joined` de la même connexion est borné ;
       - ajouter un test pour chaque cas ;
     - **`FileAccessRule` côté `live`** : le support est accessible au prof, aux membres actifs et aux parents liés à un membre actif ; un ex-membre reçoit 404 ; ajouter un test ;
     - **mineurs reportés** :
       - `MaterialView` et `SeriesView` ne doivent pas être nullable au niveau du schéma (seulement sur la propriété, via `allOf`) ;
       - le `PropertyCustomizer` doit conserver la `description` ;
       - deux absences prévenues concurrentes doivent être idempotentes (pas de 500) ;
       - masquer `apiSecret` dans `LiveKitProperties.toString()` ;
       - `TokenTest` doit vérifier l'identité, l'expiration et l'absence de `roomAdmin` et du partage d'écran pour un élève ;
       - `LiveKitSdkGateway` uniquement hors profil `test`.
   - L'implémenteur commence par **faire l'état des lieux** du code partiel (fichiers live/attendance/summary modifiés) avant de compléter.
   - Puis relecture (opus).
2. **Task 14 (frontend), reprendre le fix round 1.**
   - Faire d'abord `snap.sh t14-resume-base`.
   - Corrections attendues (détail dans `task-14-review.md`) :
     - **I1** : recharger le détail après l'admission (`startedAt`, chronomètre bloqué à 0:00) ;
     - **I2** : réinitialiser `endReason` au `connect` (un élève retiré doit pouvoir revenir) et annuler session/token/roster/connect à la destruction de la page (sinon connexion fantôme, micro actif) ;
     - **I3** : focus piégé, libellé, bouton Fermer et touche Échap sur les fenêtres chat et participants ;
     - **I4** : défilement automatique du chat ;
     - **I5** : bascule « Économie de données » dans la salle (`room.setSaver`).
   - Corriger aussi les mineurs sûrs.
   - Puis relecture ciblée.
3. **Task 17** : rappels à passer à l'implémenteur :
   - valider la taille du PDF côté client (le serveur renvoie 400 si plus de 20 Mo à la création) ;
   - flux d'upload : PUT présigné vers `uploads/`, puis `POST /api/files/{id}/confirm`.
4. **Tasks 18 → 20** dans l'ordre du plan.
5. **Lot « polish L2 »** (mineurs parqués dans le ledger, à regrouper), notamment :
   - lobby : message séance terminée ou annulée, double invite de permission, `toggleMic` qui efface un refus caméra ;
   - `DUPLICATE_IDENTITY` (onglet en double) ;
   - roster rechargé si un participant inconnu arrive ;
   - test `IN_PERSON` sur mute/remove ;
   - mineurs du module `files` (STATUS_UNKNOWN, pré-contrôle de taille, `reject()`).
6. **Revue finale** de tout le sous-projet (modèle le plus capable), puis une seule vague de corrections.
7. Sur demande seulement : Tasks 21 et 22 (pile complète, e2e, captures).

## 6. Décisions prises en cours de route (résumé du ledger)

| Sujet | Décision |
|---|---|
| LiveKit UDP | Port unique **7882** (`rtc.udp_port`). La plage 50000-50100 entrait en conflit avec une appli locale. |
| `departure_timeout` LiveKit | **300 s**, pour qu'une coupure réseau générale ne termine pas la séance. La fin automatique est assurée par le planificateur. |
| Récurrence FOLLOWING | Mise à jour **en place** (les id sont conservés, donc les absences prévenues aussi). Seules les dates retirées sont supprimées et les nouvelles créées. Les séances passées ne sont jamais supprimées. |
| Édition d'une séance de série | La portée ONE / FOLLOWING est choisie **avant** la saisie. Le formulaire n'affiche ensuite que les champs pertinents. |
| `$ref` nullable (OpenAPI) | Un `PropertyCustomizer` générique dans `shared/OpenApiConfig` produit `allOf` + `nullable`. |
| Noms dans la salle | Ils viennent **toujours du serveur** (endpoint roster + `setNames`), sinon d'un libellé générique. Jamais `participant.name`. Le prof est reconnu par `identity === teacherId`. |
| Webhooks | Verrou pessimiste sur la séance. `participant_sid` est stocké, et un `left` ne ferme que sa propre connexion. Index unique partiel. |
| Fichiers | <ul><li>Envoi vers `uploads/{id}`, copie serveur vers `files/{id}`, puis contrôles (taille exacte ≤ 20 Mo, `%PDF-`) sur la copie.</li><li>Verrou sur la confirmation. Upload réservé au prof. Expiration ILM d'1 jour sur `uploads/`.</li><li>Téléchargement forcé en `application/pdf` + RFC 5987.</li></ul> |
| `[innerHTML]` | Accepté pour 2 chaînes qui n'interpolent que des dates et heures Intl. |
| Arabe | Formulations neutres en genre. Virgule décimale (locale ar-TN) acceptée. |

## 7. Environnement (fait en dehors des tâches)

- **Keycloak « HTTPS required »** : Keycloak voyait les requêtes locales arriver depuis une IP publique (VPN ou proxy).
  - Correction : `sslRequired = NONE` sur les realms `master` et `elearn` (via kcadm, sans redémarrage).
  - Le réglage est aussi ajouté dans `elearn-infra/keycloak/realm/elearn-realm.json`.
  - **Dev uniquement** : en production, remettre `external` derrière HTTPS.
- **Compte `admin` du realm** : il ne peut pas se connecter au frontend, car il lui manque `default-roles-elearn` / `offline_access`.
  - À corriger dans `elearn-realm.json` (non fait).
- **Backend** : il ne tourne pas sur 8080. Le relancer avant toute vérification de bout en bout.
- **Ports** : ils sont exposés sur `0.0.0.0`. On peut les restreindre à `127.0.0.1` si l'on travaille sur un réseau partagé.

## 8. Points ouverts côté produit et socle (décisions utilisateur)

- **C2.3** : retirer puis réintégrer un élève contourne le blocage du rachat de code parent.
- **I2** : vérification de l'e-mail du parent.
- **I3** : limitation de débit et codes plus longs.
- **I5** : configuration de production.
- Écrans de connexion Keycloak aux couleurs de la maquette : **reportés**.
- Validation de quelques termes arabes par un arabophone (ex. `lobby.ok`).
