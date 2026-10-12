# Mettre eLearn en production — guide pas à pas

> **État au 2026-10-10.** Les fichiers de déploiement existent : `elearn-infra/prod/` (`docker-compose.prod.yml`, `Caddyfile`, `.env.example`, `generate-env.sh`, `make-realm.py`) et un `Dockerfile` ainsi qu'un workflow GitHub Actions (`.github/workflows/docker.yml`) dans `elearn-backend` et `elearn-frontend`. **Ils font foi** : les descriptions des §6.2 à §6.6 ci-dessous ne sont que des explications. Configuration validée par `docker compose config` ; jamais encore déployée sur un vrai serveur. Le script de sauvegarde (§10) reste un modèle. Ne lance pas de vrais utilisateurs avant d'avoir coché la check-list finale (§11).

**Principe :** le serveur ne reçoit **pas** le code. GitHub Actions construit les images backend et frontend et les publie sur Docker Hub ; le serveur n'a besoin que du dossier `elearn-infra` et télécharge les images.

**Démarrage rapide :** publier les images (§3 bis) → sur le serveur : `cd elearn-infra/prod && ./generate-env.sh <IP-ou-domaine> <e-mail> <utilisateur-docker-hub> [--mailpit]` → `python3 make-realm.py` → `docker compose -f docker-compose.prod.yml --env-file .env pull` → `docker compose -f docker-compose.prod.yml --env-file .env up -d`. L'image frontend est indépendante du domaine (§6.1).

Dans tout le guide, remplace `exemple.tn` par ton domaine.

---

## 1. Vue d'ensemble

```
                Internet
                   │  443 (HTTPS)        7881/TCP + 7882/UDP (média visio)
                   ▼                                 ▼
             ┌──────────┐                       ┌─────────┐
             │  Caddy   │ certificats auto      │ LiveKit │
             └────┬─────┘                       └─────────┘
   app.exemple.tn │ auth.exemple.tn │ files.exemple.tn │ live.exemple.tn
        │         │        │        │        │         │       │
   frontend   /api/* → backend   Keycloak        Garage         LiveKit (signalisation wss)
   (fichiers statiques)  │
                         ▼
                    PostgreSQL (bases elearn + keycloak) — jamais exposée
```

| Adresse | Sert | Service interne |
|---|---|---|
| `https://app.exemple.tn` | l'application (PWA) | fichiers statiques Angular |
| `https://app.exemple.tn/api/*` | l'API | `backend:8080` |
| `https://auth.exemple.tn` | connexion, inscription, mots de passe | `keycloak:8080` |
| `https://files.exemple.tn` | envoi / lecture des fichiers (URL signées) | `garage:3900` |
| `wss://live.exemple.tn` | visio (signalisation) | `livekit:7880` |

Les images `backend` et `frontend` viennent de Docker Hub (publiées par GitHub Actions, §3 bis) ; les autres services utilisent des images publiques à version figée.

Servir le frontend et l'API sous **le même domaine** évite les problèmes de CORS et simplifie les cookies, le service worker et le flux calendrier.

---

## 2. Ce que tu dois acheter ou créer (comptes externes)

| Quoi | Pourquoi | Suggestions | Coût indicatif |
|---|---|---|---|
| **Un serveur (VPS)** | héberger toute la plateforme | Hetzner Cloud (https://www.hetzner.com/cloud), OVHcloud (https://www.ovhcloud.com/fr/vps/), Contabo, DigitalOcean | 10–25 €/mois |
| **Un nom de domaine** | adresses publiques + certificats HTTPS | `.tn` via un registrar agréé ATI (https://www.registre.tn) ; `.com` via OVH, Namecheap, Cloudflare | 10–40 €/an |
| **Un fournisseur d'e-mails (SMTP)** | invitations, consentement parental, vérification d'e-mail, mot de passe oublié | Brevo (https://www.brevo.com, offre gratuite 300 e-mails/jour), Mailjet, Amazon SES | 0–25 €/mois |
| **Un compte Docker Hub** | stocker les images backend et frontend construites par GitHub Actions | https://hub.docker.com (dépôts privés : voir §3 bis) | 0–11 $/mois |
| **Un espace de sauvegarde hors serveur** | survivre à la perte du VPS | Hetzner Storage Box, OVH Object Storage, Backblaze B2 | 3–10 €/mois |

**VPS conseillé pour démarrer :** 4 vCPU, 8 Go de RAM, 80 Go de SSD minimum (plus si beaucoup de vidéos), Ubuntu 24.04 LTS, **adresse IPv4 publique fixe**. Prends un datacenter proche (Europe de l'Ouest : Francfort, Paris, Gravelines) pour une bonne latence depuis la Tunisie.

> Héberger chez soi (box Internet) est déconseillé : CGNAT fréquent chez les FAI tunisiens (pas de redirection de ports possible), débit montant trop faible pour les vidéos et la visio, coupures.

---

## 3. DNS (chez ton registrar)

Crée ces enregistrements, tous vers l'IPv4 publique du VPS (`203.0.113.10` ici en exemple) :

| Type | Nom | Valeur |
|---|---|---|
| A | `app` | 203.0.113.10 |
| A | `auth` | 203.0.113.10 |
| A | `files` | 203.0.113.10 |
| A | `live` | 203.0.113.10 |

Pour les e-mails, ajoute aussi chez le registrar les enregistrements **SPF, DKIM et DMARC** donnés par ton fournisseur SMTP (sinon tes e-mails partiront en spam). Vérifie avec https://www.mail-tester.com.

Si tu utilises Cloudflare comme DNS : mets `live` en **« DNS only » (nuage gris)**, le proxy Cloudflare ne transporte pas l'UDP de la visio.

---

## 3 bis. Publier les images (GitHub Actions + Docker Hub)

À faire une fois, depuis ta machine (pas sur le serveur). Chaque dépôt (`elearn-backend`, `elearn-frontend`) contient `.github/workflows/docker.yml` : à chaque push sur `main` (ou lancement manuel), il construit l'image pour `linux/amd64` et la publie sur Docker Hub sous `<DOCKERHUB_USERNAME>/elearn-backend` et `<DOCKERHUB_USERNAME>/elearn-frontend`, avec les étiquettes `latest` et `sha-<7 premiers caractères du commit>`.

1. **Compte Docker Hub** : https://hub.docker.com → note ton nom d'utilisateur.
2. **Créer les dépôts** `elearn-backend` et `elearn-frontend` (Repositories → Create). **Privés conseillés** : l'image backend contient le code compilé. Vérifie d'abord les limites de privés de ton offre Docker Hub (l'offre gratuite en limite le nombre) ; sinon, dépôts publics.
3. **Jeton d'accès** : Account settings → Personal access tokens → Generate new token, droits **Read & Write**. Copie-le (affiché une seule fois).
4. **Dans CHAQUE dépôt GitHub** (`Amin-Bo/elearn-backend` **et** `Amin-Bo/elearn-frontend`) : Settings → Secrets and variables → Actions :
   - onglet **Variables** → New repository variable : `DOCKERHUB_USERNAME` = ton utilisateur Docker Hub ;
   - onglet **Secrets** → New repository secret : `DOCKERHUB_TOKEN` = le jeton de l'étape 3.
5. Vérifier Settings → Actions → General : les Actions sont autorisées.
6. **Déclencher** : push sur `main`, ou onglet Actions → workflow **docker** → Run workflow.
7. **Vérifier** sur Docker Hub : les deux dépôts contiennent les étiquettes `latest` et `sha-xxxxxxx`.

> Le workflow `ci.yml` déjà présent lance des tests actuellement désactivés ou obsolètes : il peut échouer, mais il n'empêche pas la publication des images.

---

## 4. Préparer le serveur

```bash
# en root sur le VPS
apt update && apt upgrade -y
adduser elearn && usermod -aG sudo elearn
# connexion par clé SSH uniquement, puis dans /etc/ssh/sshd_config :
#   PasswordAuthentication no
#   PermitRootLogin no
systemctl restart ssh

# Docker (https://docs.docker.com/engine/install/ubuntu/)
curl -fsSL https://get.docker.com | sh
usermod -aG docker elearn

# pare-feu : seuls ces ports sont ouverts
ufw default deny incoming
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 7881/tcp     # LiveKit média (TCP, repli)
ufw allow 7882/udp     # LiveKit média (UDP)
ufw enable

# mises à jour de sécurité automatiques
apt install -y unattended-upgrades && dpkg-reconfigure -plow unattended-upgrades
```

> Attention : Docker publie ses ports en contournant `ufw`. Dans `docker-compose.prod.yml`, **ne publie aucun port** sauf ceux de Caddy (80, 443) et de LiveKit (7881, 7882/udp). Seule exception : l'interface d'administration de Garage, liée à `127.0.0.1:3909` (joignable par tunnel SSH uniquement, voir « Interface d'administration de Garage »).

---

## 5. Générer les secrets

**Le plus simple :** sur le serveur, `cd elearn-infra/prod && ./generate-env.sh <IP-ou-domaine> <e-mail> <utilisateur-docker-hub> [--mailpit]`
crée `prod/.env` avec toutes les valeurs ci-dessous (formats respectés, fichier en `chmod 600`, refus d'écraser un `.env`
existant). Avec une IP, `DOMAIN` devient `<IP>.sslip.io`. `DOCKERHUB_USER` reçoit l'utilisateur Docker Hub et `APP_VERSION` vaut `latest`. Sans `--mailpit`, il reste à remplir `SMTP_USERNAME` et
`SMTP_PASSWORD`. Le script génère aussi `GARAGE_ADMIN_TOKEN` et `GARAGE_WEBUI_AUTH` et **affiche une seule fois** le mot de passe de l'interface Garage (utilisateur `admin`) : note-le, il n'est pas dans `.env` (seul son hash y est). Prérequis : `openssl` et `docker`. Le tableau suivant détaille ce que le script génère.

Génère chaque valeur **une seule fois**, garde-les dans un gestionnaire de mots de passe (Bitwarden, 1Password, KeePass) et dans le fichier `.env` du serveur (§7). **Ne les commite jamais.**

| Secret | Commande | Utilisé par |
|---|---|---|
| Mot de passe PostgreSQL | `openssl rand -base64 32` | `POSTGRES_PASSWORD`, `DB_PASSWORD`, `KC_DB_PASSWORD` |
| Admin console Keycloak | `openssl rand -base64 24` | `KC_BOOTSTRAP_ADMIN_PASSWORD` |
| Secret du client `elearn-backend` | `openssl rand -hex 32` | realm Keycloak **et** `KEYCLOAK_BACKEND_SECRET` |
| Clé et secret LiveKit | clé : `openssl rand -hex 8` ; secret : `openssl rand -base64 48` (≥ 32 caractères) | `LIVEKIT_API_KEY` / `LIVEKIT_API_SECRET` (`.env`) |
| Clé d'accès Garage | `echo "GK$(openssl rand -hex 12)"` (GK + 24 hex, format imposé) | `STORAGE_ACCESS_KEY` |
| Secret Garage | `openssl rand -hex 32` (64 hex, format imposé) | `STORAGE_SECRET_KEY` |
| Secret RPC Garage | `openssl rand -hex 32` | `GARAGE_RPC_SECRET` |
| Jeton admin de Garage | `openssl rand -hex 32` | `GARAGE_ADMIN_TOKEN` |
| Mot de passe de l'interface Garage | `openssl rand -hex 12` ; hash : `docker run --rm httpd:2.4.65-alpine htpasswd -nbBC 10 admin <mot-de-passe>` | `GARAGE_WEBUI_AUTH` (`admin:<hash>`, entre apostrophes dans `.env`) |
| Paire VAPID (push web) | `npx -y web-push generate-vapid-keys` | `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` |
| Mot de passe SMTP | fourni par Brevo / Mailjet / SES | `SPRING_MAIL_PASSWORD` et realm Keycloak |
| Mot de passe du compte `admin` plateforme | à choisir (≥ 14 caractères) | console Keycloak (§8.3) |

> **Les valeurs de développement actuelles sont publiques** (dans `.env.example`, `application.yml`, `livekit.yaml`, le realm : `devkey`, `dev-backend-secret`, `elearn-dev-secret`, `Admin123!`, la paire VAPID de dev). Aucune ne doit se retrouver en production.

> La clé et le secret Garage sont enregistrés au **premier démarrage** : ne plus les changer ensuite.

> La paire VAPID ne doit **plus jamais changer** une fois en production : la changer casse les abonnements push de tous les utilisateurs.

---

## Sans nom de domaine : sslip.io

Pour tester sans acheter de domaine : `DOMAIN=<IP>.sslip.io` (ex. `DOMAIN=51.38.12.34.sslip.io`). Tu obtiens `app.`, `auth.`, `files.` et `live.51.38.12.34.sslip.io`, avec de vrais certificats Let's Encrypt émis par Caddy.

- HTTP sur IP nue est impossible : la connexion PKCE (`crypto.subtle`), la caméra/micro, le service worker et le push exigent HTTPS.
- Passer plus tard à un vrai domaine : changer `DOMAIN` dans `.env`, relancer `python3 make-realm.py` (le realm n'est importé qu'au premier démarrage : sinon, modifier les URL du client `elearn-frontend` dans la console Keycloak), puis relancer `docker compose -f docker-compose.prod.yml --env-file .env up -d`. Aucune reconstruction d'image : elle ne dépend pas du domaine.

---

## 6. Récupérer `elearn-infra` et préparer les fichiers

Le serveur n'a besoin que du dossier `elearn-infra` (compose, `Caddyfile`, `garage/`, `keycloak/realm` et `keycloak/themes`) : pas de code backend ni frontend.

```bash
# depuis ta machine : copier le seul dossier elearn-infra
scp -r elearn-infra elearn@<IP>:~/
# ou, sur le VPS, en utilisateur elearn : git clone <adresse du dépôt elearn-infra> ~/elearn-infra
```

Si les dépôts Docker Hub sont **privés**, connecte le serveur à Docker Hub avec un jeton en **lecture seule** (Account settings → Personal access tokens, droits *Read-only*) :

```bash
docker login -u <utilisateur-docker-hub>     # colle le jeton Read-only comme mot de passe
```

### 6.1 Frontend : adresses de production

Rien à éditer à la main, et plus rien n'est injecté au build : l'image frontend est **indépendante du domaine**. Le navigateur calcule les adresses à partir de la page servie (`https://app.<DOMAIN>` : l'API est sur la même origine ; Keycloak est sur `https://auth.<DOMAIN>`). Seul `DOMAIN` dans `.env` compte.

### 6.2 `elearn-backend/Dockerfile`

Fichier réel du dépôt (utilisé par GitHub Actions) : construction Maven (JDK 21) puis image d'exécution JRE, utilisateur non root. Rien à modifier.

### 6.3 `elearn-frontend/Dockerfile` (image Caddy qui contient le frontend)

Fichier réel du dépôt (utilisé par GitHub Actions) : construction Angular indépendante du domaine, puis image Caddy qui sert le frontend. Rien à modifier.

### 6.4 `elearn-infra/prod/Caddyfile`

Le fichier réel fait foi : `elearn-infra/prod/Caddyfile` (HTTPS automatique, `app.` = frontend + `/api/*` → `backend:8080`, `auth.` → `keycloak:8080`, `files.` → `garage:3900`, `live.` → `livekit:7880`). Sur `files.`, l'en-tête `Host` est conservé tel quel : indispensable à la vérification des URL signées.

### 6.5 LiveKit

Pas de fichier `livekit.yaml` en production : la configuration est passée par la variable `LIVEKIT_CONFIG` du service
`livekit` dans `prod/docker-compose.prod.yml` (ports 7881/tcp et 7882/udp, IP publique découverte automatiquement,
webhook vers le backend). La clé et le secret viennent de `LIVEKIT_API_KEY` / `LIVEKIT_API_SECRET` du `.env`.

Réseaux d'établissements ou d'entreprises très fermés (seul le 443 sort) : il faudra activer le serveur TURN intégré de LiveKit en TLS sur un sous-domaine `turn.exemple.tn` (https://docs.livekit.io/home/self-hosting/deployment/). À prévoir si des élèves se connectent depuis de tels réseaux.

### 6.6 `elearn-infra/prod/docker-compose.prod.yml`

Le fichier réel fait foi : `elearn-infra/prod/docker-compose.prod.yml`. Services : `postgres`, `keycloak`, `garage` (stockage S3, image figée `dxflrs/garage:v2.4.1`, volumes `garage_meta` et `garage_data`), `garage-init` (CORS pour `https://app.<DOMAIN>` + expiration de `uploads/` après 1 jour, via l'AWS CLI), `garage-webui` (interface d'administration, `127.0.0.1:3909`), `livekit`, `backend` et `caddy` (image frontend). Les images `backend` et `caddy` sont `${DOCKERHUB_USER}/elearn-backend` et `${DOCKERHUB_USER}/elearn-frontend`, en version `${APP_VERSION:-latest}`. Le réglage de Garage est dans `elearn-infra/garage/garage.toml` (un seul nœud, région `us-east-1`).

Points à connaître :
- `KEYCLOAK_ISSUER` (adresse publique) doit correspondre exactement au champ `iss` des jetons ; le backend joint `https://auth.<DOMAIN>` par Caddy, à l'intérieur du réseau Docker (alias réseau).
- `STORAGE_ENDPOINT` est l'adresse publique (`https://files.<DOMAIN>`), car les URL signées sont ouvertes par le navigateur ; le backend passe lui aussi par Caddy pour parler à Garage.
- Le stockage historique (MinIO, plus maintenu ni publié) a été remplacé par Garage ; il n'y a pas de migration des anciens fichiers.

---

## 7. Le fichier `.env` de production

Normalement créé par `generate-env.sh` (§5) ; sinon à créer sur le serveur : `~/elearn-infra/prod/.env`, droits `chmod 600 .env`, **jamais commité**.

```dotenv
DOMAIN=exemple.tn
ACME_EMAIL=contact@exemple.tn

# Images Docker Hub (GitHub Actions) : utilisateur et version (latest ou sha-xxxxxxx)
DOCKERHUB_USER=<utilisateur Docker Hub>
APP_VERSION=latest

# PostgreSQL
POSTGRES_PASSWORD=<§5>

# Keycloak
KC_BOOTSTRAP_ADMIN_PASSWORD=<§5>
KEYCLOAK_BACKEND_SECRET=<§5, identique au secret du client elearn-backend dans le realm>

# LiveKit
LIVEKIT_API_KEY=<§5>
LIVEKIT_API_SECRET=<§5>

# Stockage Garage (valeurs figées au premier démarrage)
STORAGE_BUCKET=elearn
STORAGE_ACCESS_KEY=<§5, GK + 24 hex>
STORAGE_SECRET_KEY=<§5, 64 hex>
GARAGE_RPC_SECRET=<§5>
GARAGE_ADMIN_TOKEN=<§5>
GARAGE_WEBUI_AUTH='admin:<hash bcrypt §5>'

# Push web
VAPID_PUBLIC_KEY=<§5>
VAPID_PRIVATE_KEY=<§5>
VAPID_SUBJECT=mailto:contact@exemple.tn

# E-mails (exemple Brevo ; adapte à ton fournisseur)
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SPRING_MAIL_USERNAME=<identifiant SMTP>
SPRING_MAIL_PASSWORD=<clé SMTP>
SPRING_MAIL_PROPERTIES_MAIL_SMTP_AUTH=true
SPRING_MAIL_PROPERTIES_MAIL_SMTP_STARTTLS_ENABLE=true
MAIL_FROM=no-reply@exemple.tn
```

### Tableau de référence des paramètres du backend

| Variable | Rôle | Valeur de dev (à remplacer) | Valeur de prod |
|---|---|---|---|
| `DB_URL` / `DB_USER` / `DB_PASSWORD` | base PostgreSQL | `localhost:5433`, `elearn`/`elearn` | `postgres:5432`, secret |
| `KEYCLOAK_ISSUER` | vérification des jetons | `http://localhost:8180/realms/elearn` | `https://auth.exemple.tn/realms/elearn` |
| `KEYCLOAK_URL` | API admin Keycloak (création des comptes enfants) | `http://localhost:8180` | `http://keycloak:8080` |
| `KEYCLOAK_BACKEND_SECRET` | secret du client `elearn-backend` | `dev-backend-secret` | secret §5 |
| `FRONTEND_URL` | liens dans les e-mails + CORS | `http://localhost:4200` | `https://app.exemple.tn` |
| `PUBLIC_API_URL` | lien d'abonnement calendrier (ICS) | `http://localhost:8080` | `https://app.exemple.tn` |
| `LIVEKIT_URL` | adresse visio donnée au navigateur | `ws://localhost:7880` | `wss://live.exemple.tn` |
| `LIVEKIT_API_KEY` / `LIVEKIT_API_SECRET` | jetons de visio | `devkey` / secret de dev | §5 |
| `STORAGE_ENDPOINT` / `STORAGE_BUCKET` / `STORAGE_ACCESS_KEY` / `STORAGE_SECRET_KEY` | fichiers | `http://localhost:9000`, `elearn`, dev | `https://files.exemple.tn`, §5 |
| `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` / `VAPID_SUBJECT` | notifications push | paire de dev | §5 |
| `SMTP_HOST` / `SMTP_PORT` + `SPRING_MAIL_*` | e-mails | Mailpit `localhost:1025` | fournisseur SMTP |
| `MAIL_FROM` | expéditeur | `no-reply@elearn.local` | `no-reply@exemple.tn` |

Les limites des offres (FREE : 2 groupes, 15 élèves, 40 min de visio, 1 Go ; PRO : illimité, 20 Go) sont dans `application.yml` (`elearn.plans.*`) et peuvent être surchargées par variables (`ELEARN_PLANS_FREE_STORAGE_MB=...`).

---

## 8. Keycloak de production

### 8.1 Préparer le realm de production

Copie `elearn-infra/keycloak/realm/elearn-realm.json` vers `elearn-infra/prod/realm/elearn-realm.json` (**ne pas commiter cette copie** : elle contiendra des secrets) et modifie :

| Champ | Dev | Prod |
|---|---|---|
| `sslRequired` | `none` | `external` |
| client `elearn-frontend` → `redirectUris` | `http://localhost:4200/*` | `https://app.exemple.tn/*` |
| client `elearn-frontend` → `webOrigins` | `http://localhost:4200` | `https://app.exemple.tn` |
| client `elearn-frontend` → `attributes."post.logout.redirect.uris"` | `http://localhost:4200/*` | `https://app.exemple.tn/*` |
| client `elearn-frontend` → `baseUrl` (*Home URL*) | `http://localhost:4200/` | `https://app.exemple.tn/` |
| client `elearn-backend` → `secret` | `dev-backend-secret` | secret §5 |
| `smtpServer` | Mailpit | `{"host":"smtp-relay.brevo.com","port":"587","from":"no-reply@exemple.tn","fromDisplayName":"eLearn","auth":"true","starttls":"true","user":"<identifiant>","password":"<clé SMTP>"}` |
| utilisateur `admin` → `credentials` | `Admin123!` | supprime le bloc `credentials` : tu définiras le mot de passe à la main (§8.3) |

`verifyEmail: true` et les actions `VERIFY_EMAIL` / `UPDATE_PASSWORD` sont déjà en place dans le realm.

`make-realm.py` reprend aussi du realm de dev le thème de connexion (`loginTheme: elearn`), les langues FR/AR, le profil
utilisateur (attribut `role` demandé à l'inscription) et le mapper `desired_role` ; il règle la *Home URL* du client
`elearn-frontend` sur `https://app.exemple.tn/` (bouton « Retour à l'application » des pages Keycloak) et s'arrête si
l'un de ces éléments manque dans le realm source.

**Thème de connexion.** `docker-compose.prod.yml` monte `../keycloak/themes` dans `/opt/keycloak/themes` (lecture
seule) : le dossier `elearn-infra` doit garder sa disposition (`elearn-infra/keycloak/themes/elearn`). En production, Keycloak met
le thème en cache : après une mise à jour du thème, `docker compose -f docker-compose.prod.yml --env-file .env up -d
--force-recreate keycloak`. Realm de production déjà créé avant ce thème : appliquer les réglages « à la main » du
`README.md` d'`elearn-infra` (thème, attribut `role`, mapper, Home URL) dans `https://auth.exemple.tn/admin`, en
saisissant comme *Home URL* `https://app.exemple.tn/` (et non `http://localhost:4200/` du README).

### 8.2 Premier démarrage

Le realm n'est importé **qu'au premier démarrage** (s'il n'existe pas déjà dans la base). Toute modification ultérieure se fait dans la console : `https://auth.exemple.tn/admin` (utilisateur `admin`, mot de passe `KC_BOOTSTRAP_ADMIN_PASSWORD`).

### 8.3 Après le premier démarrage

1. Console → realm **elearn** → Users → `admin` → Credentials → définir un mot de passe fort (non temporaire).
2. Activer l'**OTP (MFA) obligatoire pour l'admin** plateforme : Users → `admin` → Required user actions → *Configure OTP* (la spec impose le MFA pour `PLATFORM_ADMIN`).
3. Realm settings → Email → **Test connection** pour valider le SMTP.
4. Realm settings → Security defenses → vérifier que la protection contre le brute force est active (elle l'est dans le realm).
5. Console d'administration du realm **master** : changer le mot de passe bootstrap en un compte admin permanent, puis supprimer l'admin temporaire (Keycloak l'indique dans un bandeau).

Doc : https://www.keycloak.org/server/configuration-production

---

## 9. Lancer

```bash
cd ~/elearn-infra/prod
docker compose -f docker-compose.prod.yml --env-file .env pull
docker compose -f docker-compose.prod.yml --env-file .env up -d
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs -f backend   # attendre "Started ElearnBackendApplication"
```

Mailpit fait partie du compose (phase de test) : avec `--mailpit`, les e-mails sont capturés et lisibles sur `https://mailpit.<DOMAIN>` (entrée DNS A `mailpit` en plus des quatre autres), identifiants dans `MAILPIT_UI_AUTH` du `.env`. Passage à un vrai SMTP : `SMTP_HOST`/`SMTP_PORT`/`SMTP_USERNAME`/`SMTP_PASSWORD`, `SMTP_AUTH=true` dans `.env`, `up -d`, puis corriger le SMTP du realm dans la console Keycloak (Realm settings → Email).

Le backend applique tout seul les migrations de base (Flyway) au démarrage.

### Vérifications immédiates

| Test | Commande / action | Attendu |
|---|---|---|
| HTTPS app | ouvrir `https://app.exemple.tn` | page d'accueil, cadenas valide |
| API | `curl -s -o /dev/null -w '%{http_code}' https://app.exemple.tn/api/notifications/unread-count` | `401` (non connecté) : le backend répond derrière Caddy |
| Santé backend | `docker compose -f docker-compose.prod.yml logs backend \| grep Started` | ligne « Started ElearnBackendApplication » ; `/actuator` n'est pas exposé publiquement (Caddy ne relaie que `/api/*`) |
| Keycloak | `https://auth.exemple.tn/realms/elearn/.well-known/openid-configuration` | JSON avec `"issuer":"https://auth.exemple.tn/realms/elearn"` |
| Inscription | créer un compte parent | e-mail de vérification reçu (pas en spam) |
| Fichiers | un prof envoie une image de couverture de cours | l'image s'affiche |
| Visio | lancer une séance depuis un téléphone en **4G** (pas le Wi-Fi du serveur) | son et image des deux côtés |
| Push | autoriser les notifications sur mobile, planifier une séance | notification reçue |
| Calendrier | profil → lien calendrier → l'ajouter dans Google Agenda | séances visibles |

Testeur WebRTC LiveKit : https://livekit.io/connection-test (adresse `wss://live.exemple.tn` + un jeton généré par une séance).

### Mettre à jour plus tard

1. Push sur `main` (backend et/ou frontend), puis attendre la fin du workflow **docker** (onglet Actions de GitHub, ~ quelques minutes).
2. Sur le serveur :

```bash
cd ~/elearn-infra/prod
./backup.sh                                              # §10, toujours avant une mise à jour
docker compose -f docker-compose.prod.yml --env-file .env pull
docker compose -f docker-compose.prod.yml --env-file .env up -d
```

**Retour arrière** : dans `.env`, mettre `APP_VERSION=sha-xxxxxxx` (étiquette de la version précédente sur Docker Hub), puis `up -d`. Remettre `latest` pour suivre à nouveau la dernière version.

(Après une mise à jour du dossier `elearn-infra` lui-même, recopie-le puis relance `up -d`.)

### Interface d'administration de Garage

L'interface (buckets, clés, état du cluster) n'est **pas** exposée sur Internet : elle écoute sur `127.0.0.1:3909` du serveur. Accès par tunnel SSH depuis ta machine :

```bash
ssh -L 3909:localhost:3909 elearn@<serveur>
```

puis http://localhost:3909 : utilisateur `admin`, mot de passe affiché une seule fois par `generate-env.sh` (§5). Mot de passe perdu : génère un nouveau hash (`docker run --rm httpd:2.4.65-alpine htpasswd -nbBC 10 admin <mot-de-passe>`), remplace `GARAGE_WEBUI_AUTH` dans `.env`, puis `up -d`. En développement : http://localhost:3909, `admin` / `admin`.

---

## 10. Sauvegardes (indispensable)

Ce qu'il faut sauvegarder : la base **elearn**, la base **keycloak** (tous les comptes !), le bucket Garage **elearn**, le fichier `.env` et le dossier `prod/realm/`.

Modèle `elearn-infra/prod/backup.sh` :

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
D=$(date +%F-%H%M)
mkdir -p ~/backups/$D
docker compose -f docker-compose.prod.yml exec -T postgres pg_dump -U elearn -Fc elearn   > ~/backups/$D/elearn.dump
docker compose -f docker-compose.prod.yml exec -T postgres pg_dump -U elearn -Fc keycloak > ~/backups/$D/keycloak.dump
set -a; . ./.env; set +a
mkdir -p ~/backups/$D/files
docker run --rm --network elearn-prod_default -v ~/backups/$D/files:/out \
  -e AWS_ACCESS_KEY_ID="$STORAGE_ACCESS_KEY" -e AWS_SECRET_ACCESS_KEY="$STORAGE_SECRET_KEY" -e AWS_DEFAULT_REGION=us-east-1 \
  amazon/aws-cli:2.27.50 --endpoint-url http://garage:3900 s3 sync s3://elearn /out
# copie hors serveur (exemple : Storage Box via rsync/ssh)
rsync -a ~/backups/$D/ u123456@u123456.your-storagebox.de:elearn/$D/
find ~/backups -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} +
```

Les volumes `garage_meta` et `garage_data` peuvent aussi être sauvegardés **à froid** (arrêter `garage`, copier les deux volumes, relancer) : plus rapide à restaurer qu'un `s3 sync`, mais avec une courte coupure du stockage.

Planification (cron de l'utilisateur `elearn`, chaque nuit à 2 h) :

```cron
0 2 * * * /home/elearn/elearn-infra/prod/backup.sh >> /home/elearn/backup.log 2>&1
```

**Teste une restauration** au moins une fois avant le lancement (`pg_restore -d …` sur un serveur de test). Une sauvegarde jamais restaurée n'est pas une sauvegarde.

---

## 11. Check-list avant d'ouvrir aux vrais utilisateurs

**Sécurité**
- [ ] Aucun secret de développement en production (§5).
- [ ] Mot de passe `admin` changé, MFA activé pour l'admin plateforme.
- [ ] Seuls les ports 22, 80, 443, 7881/tcp, 7882/udp ouverts ; PostgreSQL, Garage, Keycloak et le backend non joignables directement ; interface Garage (3909) accessible seulement par tunnel SSH.
- [ ] Dépôts Docker Hub privés (ou choix du public assumé) ; serveur connecté avec un jeton Read-only ; jeton Read & Write présent uniquement dans les secrets GitHub.
- [ ] `sslRequired: external` sur le realm.
- [ ] Antivirus des fichiers envoyés (ClamAV, exigé par la spec) — **pas encore développé**.
- [ ] Limites de débit sur la connexion et l'inscription (Keycloak brute force actif).

**Fiabilité**
- [ ] Images publiées par GitHub Actions ; `APP_VERSION` connu pour un retour arrière rapide.
- [ ] Sauvegarde nocturne + copie hors serveur + restauration testée.
- [ ] Supervision minimale : un service de surveillance d'URL (UptimeRobot, https://uptimerobot.com, gratuit) sur `https://app.exemple.tn` et `https://auth.exemple.tn`.
- [ ] Espace disque surveillé (vidéos des cours).
- [ ] Tests automatiques relancés au moins une fois (ils sont en pause depuis le 2026-10-09 ; certains, connus, sont devenus obsolètes).
- [ ] Parcours manuels des specs faits (séances live §9 de `2026-10-09-notifications-agenda-design.md`, cours §9 de `2026-10-10-cours-design.md`).

**Légal (Tunisie)**
- [ ] Déclaration du traitement de données personnelles auprès de l'**INPDP** (https://www.inpdp.nat.tn). Les données de **mineurs** sont concernées : vérifie si une autorisation préalable est nécessaire.
- [ ] Pages **mentions légales**, **politique de confidentialité** et **conditions d'utilisation** — **pas encore développées**.
- [ ] Export et suppression de compte (droits des personnes) — **pas encore développés**.
- [ ] Contrats avec les hébergeurs et le fournisseur d'e-mails (données hébergées hors de Tunisie : vérifie l'encadrement des transferts avec l'INPDP).

---

## 12. Ce qui reste à développer avant une vraie production

Ces points sont prévus dans les blocs « mise en production » et « conformité » :

1. Tester en conditions réelles le script de sauvegarde du §10 et sa restauration.
2. ClamAV sur les fichiers envoyés.
3. Logs JSON + supervision (Prometheus/Grafana ou équivalent léger), alerte e-mail.
4. Délai maximum sur l'envoi des notifications push (point laissé de côté au chantier notifications).
5. Déploiement : la construction des images est automatisée (GitHub Actions → Docker Hub) ; reste à automatiser le déploiement sur le serveur (aujourd'hui : `pull` + `up -d` à la main) et à rétablir des tests dans `ci.yml`.
6. Pages légales, export/suppression de compte, journal d'audit.
7. Passe de tests automatiques et parcours manuels complets.
