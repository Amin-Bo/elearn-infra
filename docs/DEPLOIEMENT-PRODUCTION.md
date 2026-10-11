# Mettre eLearn en production — guide pas à pas

> **État au 2026-10-10.** Les fichiers de déploiement existent : `elearn-infra/prod/` (`docker-compose.prod.yml`, `Caddyfile`, `.env.example`, `make-realm.py`) et un `Dockerfile` dans `elearn-backend` et `elearn-frontend`. **Ils font foi** : les extraits des §6.2 à §6.6 ci-dessous sont l'ancienne version de travail, garde-les seulement comme explication. Configuration validée par `docker compose config` ; jamais encore déployée sur un vrai serveur. Le script de sauvegarde (§10) reste un modèle. Ne lance pas de vrais utilisateurs avant d'avoir coché la check-list finale (§11).

**Démarrage rapide :** `cd elearn-infra/prod && cp .env.example .env && chmod 600 .env` → remplir `.env` → `python3 make-realm.py` → `docker compose -f docker-compose.prod.yml --env-file .env up -d --build`. Le frontend reçoit les adresses de production au build (aucune modification manuelle de `environment.ts` nécessaire, §6.1 obsolète).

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
   frontend   /api/* → backend   Keycloak        MinIO          LiveKit (signalisation wss)
   (fichiers statiques)  │
                         ▼
                    PostgreSQL (bases elearn + keycloak) — jamais exposée
```

| Adresse | Sert | Service interne |
|---|---|---|
| `https://app.exemple.tn` | l'application (PWA) | fichiers statiques Angular |
| `https://app.exemple.tn/api/*` | l'API | `backend:8080` |
| `https://auth.exemple.tn` | connexion, inscription, mots de passe | `keycloak:8080` |
| `https://files.exemple.tn` | envoi / lecture des fichiers (URL signées) | `minio:9000` |
| `wss://live.exemple.tn` | visio (signalisation) | `livekit:7880` |

Servir le frontend et l'API sous **le même domaine** évite les problèmes de CORS et simplifie les cookies, le service worker et le flux calendrier.

---

## 2. Ce que tu dois acheter ou créer (comptes externes)

| Quoi | Pourquoi | Suggestions | Coût indicatif |
|---|---|---|---|
| **Un serveur (VPS)** | héberger toute la plateforme | Hetzner Cloud (https://www.hetzner.com/cloud), OVHcloud (https://www.ovhcloud.com/fr/vps/), Contabo, DigitalOcean | 10–25 €/mois |
| **Un nom de domaine** | adresses publiques + certificats HTTPS | `.tn` via un registrar agréé ATI (https://www.registre.tn) ; `.com` via OVH, Namecheap, Cloudflare | 10–40 €/an |
| **Un fournisseur d'e-mails (SMTP)** | invitations, consentement parental, vérification d'e-mail, mot de passe oublié | Brevo (https://www.brevo.com, offre gratuite 300 e-mails/jour), Mailjet, Amazon SES | 0–25 €/mois |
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

> Attention : Docker publie ses ports en contournant `ufw`. Dans `docker-compose.prod.yml`, **ne publie aucun port** sauf ceux de Caddy (80, 443) et de LiveKit (7881, 7882/udp).

---

## 5. Générer les secrets

Génère chaque valeur **une seule fois**, garde-les dans un gestionnaire de mots de passe (Bitwarden, 1Password, KeePass) et dans le fichier `.env` du serveur (§7). **Ne les commite jamais.**

| Secret | Commande | Utilisé par |
|---|---|---|
| Mot de passe PostgreSQL | `openssl rand -base64 32` | `POSTGRES_PASSWORD`, `DB_PASSWORD`, `KC_DB_PASSWORD` |
| Admin console Keycloak | `openssl rand -base64 24` | `KC_BOOTSTRAP_ADMIN_PASSWORD` |
| Secret du client `elearn-backend` | `openssl rand -hex 32` | realm Keycloak **et** `KEYCLOAK_BACKEND_SECRET` |
| Clé et secret LiveKit | clé : `openssl rand -hex 8` ; secret : `openssl rand -base64 48` (≥ 32 caractères) | `livekit.yaml` **et** `LIVEKIT_API_KEY` / `LIVEKIT_API_SECRET` |
| Identifiants MinIO | utilisateur : `elearn-prod` ; mot de passe : `openssl rand -base64 32` | `MINIO_ROOT_USER/PASSWORD` **et** `STORAGE_ACCESS_KEY/SECRET_KEY` |
| Paire VAPID (push web) | `npx -y web-push generate-vapid-keys` | `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` |
| Mot de passe SMTP | fourni par Brevo / Mailjet / SES | `SPRING_MAIL_PASSWORD` et realm Keycloak |
| Mot de passe du compte `admin` plateforme | à choisir (≥ 14 caractères) | console Keycloak (§8.3) |

> **Les valeurs de développement actuelles sont publiques** (dans `.env.example`, `application.yml`, `livekit.yaml`, le realm : `devkey`, `dev-backend-secret`, `elearn-dev-secret`, `Admin123!`, la paire VAPID de dev). Aucune ne doit se retrouver en production.

> La paire VAPID ne doit **plus jamais changer** une fois en production : la changer casse les abonnements push de tous les utilisateurs.

---

## 6. Récupérer le code et préparer les fichiers

```bash
# sur le VPS, en utilisateur elearn
mkdir -p ~/elearn && cd ~/elearn
# copier les 3 dépôts (git clone depuis ton hébergeur Git, ou rsync depuis ta machine)
rsync -a --exclude node_modules --exclude target --exclude dist ~/chemin/elearn-backend ~/chemin/elearn-frontend ~/chemin/elearn-infra ./
```

### 6.1 Frontend : adresses de production

Le frontend n'a qu'un fichier d'environnement : `elearn-frontend/src/environments/environment.ts`. Avant le build de production, mets :

```ts
export const environment = {
  apiUrl: 'https://app.exemple.tn',
  keycloakIssuer: 'https://auth.exemple.tn/realms/elearn',
  keycloakClientId: 'elearn-frontend',
};
```

Et dans `elearn-frontend/ngsw-config.json` (cache hors ligne des leçons, ajouté par le chantier « Cours ») : remplace `http://localhost:8080` par `https://app.exemple.tn`.

> À améliorer dans le bloc mise en production : un `environment.prod.ts` + `fileReplacements`, pour ne plus éditer ce fichier à la main.

### 6.2 Modèle — `elearn-backend/Dockerfile`

```dockerfile
FROM eclipse-temurin:21-jdk AS build
WORKDIR /app
COPY . .
RUN ./mvnw -q -DskipTests package

FROM eclipse-temurin:21-jre
WORKDIR /app
RUN useradd -r elearn
COPY --from=build /app/target/*.jar app.jar
USER elearn
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "app.jar"]
```

### 6.3 Modèle — `elearn-frontend/Dockerfile` (image Caddy qui contient le frontend)

```dockerfile
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npx -y npm@11.21.0 ci
COPY . .
RUN npx ng build

FROM caddy:2.10-alpine
COPY --from=build /app/dist/elearn-frontend/browser /srv/app
```

### 6.4 Modèle — `elearn-infra/prod/Caddyfile`

```caddyfile
{
	email admin@exemple.tn   # pour Let's Encrypt
}

app.exemple.tn {
	encode zstd gzip
	handle /api/* {
		reverse_proxy backend:8080 {
			flush_interval -1          # flux SSE des notifications
		}
	}
	handle {
		root * /srv/app
		@nocache path /index.html /ngsw-worker.js /ngsw.json
		header @nocache Cache-Control "no-cache"
		try_files {path} /index.html
		file_server
	}
	header {
		Strict-Transport-Security "max-age=31536000"
		X-Content-Type-Options "nosniff"
		Referrer-Policy "strict-origin-when-cross-origin"
	}
}

auth.exemple.tn {
	reverse_proxy keycloak:8080
}

files.exemple.tn {
	reverse_proxy minio:9000        # l'en-tête Host est conservé : indispensable aux URL signées
}

live.exemple.tn {
	reverse_proxy livekit:7880
}
```

### 6.5 Modèle — `elearn-infra/prod/livekit.yaml`

```yaml
port: 7880
bind_addresses: ["0.0.0.0"]
rtc:
  tcp_port: 7881
  udp_port: 7882
  use_external_ip: true          # découvre l'IP publique du VPS
keys:
  CLE_LIVEKIT: SECRET_LIVEKIT    # les valeurs générées au §5
webhook:
  api_key: CLE_LIVEKIT
  urls:
    - http://backend:8080/api/live/webhooks/livekit
room:
  auto_create: false
  empty_timeout: 300
  departure_timeout: 300
logging:
  level: info
```

Réseaux d'établissements ou d'entreprises très fermés (seul le 443 sort) : il faudra activer le serveur TURN intégré de LiveKit en TLS sur un sous-domaine `turn.exemple.tn` (https://docs.livekit.io/home/self-hosting/deployment/). À prévoir si des élèves se connectent depuis de tels réseaux.

### 6.6 Modèle — `elearn-infra/prod/docker-compose.prod.yml`

```yaml
name: elearn-prod

services:
  postgres:
    image: postgres:16-alpine
    restart: unless-stopped
    environment:
      POSTGRES_USER: elearn
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: elearn
    volumes:
      - pgdata:/var/lib/postgresql/data
      - ../postgres/init:/docker-entrypoint-initdb.d:ro   # crée la base keycloak
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U elearn -d elearn"]
      interval: 5s
      retries: 20

  keycloak:
    image: quay.io/keycloak/keycloak:26.0
    restart: unless-stopped
    command: ["start", "--import-realm"]
    environment:
      KC_BOOTSTRAP_ADMIN_USERNAME: admin
      KC_BOOTSTRAP_ADMIN_PASSWORD: ${KC_BOOTSTRAP_ADMIN_PASSWORD}
      KC_DB: postgres
      KC_DB_URL: jdbc:postgresql://postgres:5432/keycloak
      KC_DB_USERNAME: elearn
      KC_DB_PASSWORD: ${POSTGRES_PASSWORD}
      KC_HOSTNAME: https://auth.${DOMAIN}
      KC_HTTP_ENABLED: "true"          # TLS terminé par Caddy
      KC_PROXY_HEADERS: xforwarded
      KC_HEALTH_ENABLED: "true"
    volumes:
      - ./realm:/opt/keycloak/data/import:ro    # realm de PRODUCTION (§8.1)
    depends_on:
      postgres: { condition: service_healthy }

  minio:
    image: minio/minio:RELEASE.2025-09-07T16-13-09Z
    restart: unless-stopped
    command: ["server", "/data"]
    environment:
      MINIO_ROOT_USER: ${STORAGE_ACCESS_KEY}
      MINIO_ROOT_PASSWORD: ${STORAGE_SECRET_KEY}
      MINIO_API_CORS_ALLOW_ORIGIN: https://app.${DOMAIN}
    volumes:
      - miniodata:/data

  minio-init:
    image: minio/mc:latest
    depends_on: [minio]
    entrypoint: ["/bin/sh", "-c"]
    command:
      - >
        sleep 5 &&
        mc alias set local http://minio:9000 $${STORAGE_ACCESS_KEY} $${STORAGE_SECRET_KEY} &&
        mc mb --ignore-existing local/elearn &&
        mc anonymous set none local/elearn &&
        (mc ilm rule rm --all --force local/elearn || true) &&
        mc ilm rule add --expire-days 1 --prefix uploads/ local/elearn
    environment:
      STORAGE_ACCESS_KEY: ${STORAGE_ACCESS_KEY}
      STORAGE_SECRET_KEY: ${STORAGE_SECRET_KEY}
    restart: "no"

  livekit:
    image: livekit/livekit-server:v1.13.8
    restart: unless-stopped
    command: ["--config", "/etc/livekit.yaml"]
    ports:
      - "7881:7881"
      - "7882:7882/udp"
    volumes:
      - ./livekit.yaml:/etc/livekit.yaml:ro

  backend:
    build: ../../elearn-backend
    restart: unless-stopped
    env_file: .env
    environment:
      DB_URL: jdbc:postgresql://postgres:5432/elearn
      DB_USER: elearn
      DB_PASSWORD: ${POSTGRES_PASSWORD}
      KEYCLOAK_ISSUER: https://auth.${DOMAIN}/realms/elearn
      KEYCLOAK_URL: http://keycloak:8080
      FRONTEND_URL: https://app.${DOMAIN}
      PUBLIC_API_URL: https://app.${DOMAIN}
      LIVEKIT_URL: wss://live.${DOMAIN}
      STORAGE_ENDPOINT: https://files.${DOMAIN}
    depends_on:
      postgres: { condition: service_healthy }
      keycloak: { condition: service_started }

  caddy:
    build: ../../elearn-frontend          # image Caddy + frontend (§6.3)
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config

volumes:
  pgdata:
  miniodata:
  caddy_data:
  caddy_config:
```

> Points à valider lors du bloc mise en production :
> - `KEYCLOAK_ISSUER` (adresse publique) doit correspondre exactement au champ `iss` des jetons. Avec `KC_HOSTNAME` défini, Keycloak émet l'adresse publique : le backend doit donc pouvoir joindre `https://auth.exemple.tn` depuis le conteneur (résolution DNS publique, OK sur un VPS).
> - `STORAGE_ENDPOINT` est l'adresse publique, car les URL signées sont ouvertes par le navigateur ; le backend passe donc lui aussi par Caddy pour parler à MinIO.
> - Choisis une version figée de l'image MinIO (la ligne ci-dessus est un exemple de format) : vérifie la dernière sur https://hub.docker.com/r/minio/minio/tags.

---

## 7. Le fichier `.env` de production

À créer sur le serveur : `~/elearn/elearn-infra/prod/.env`, droits `chmod 600 .env`, **jamais commité**.

```dotenv
DOMAIN=exemple.tn

# PostgreSQL
POSTGRES_PASSWORD=<§5>

# Keycloak
KC_BOOTSTRAP_ADMIN_PASSWORD=<§5>
KEYCLOAK_BACKEND_SECRET=<§5, identique au secret du client elearn-backend dans le realm>

# LiveKit (identiques à prod/livekit.yaml)
LIVEKIT_API_KEY=<§5>
LIVEKIT_API_SECRET=<§5>

# MinIO
STORAGE_BUCKET=elearn
STORAGE_ACCESS_KEY=elearn-prod
STORAGE_SECRET_KEY=<§5>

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
seule) : les dépôts doivent garder leur disposition (`elearn-infra/keycloak/themes/elearn`). En production, Keycloak met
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
cd ~/elearn/elearn-infra/prod
docker compose -f docker-compose.prod.yml --env-file .env up -d --build
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs -f backend   # attendre "Started ElearnBackendApplication"
```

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

```bash
cd ~/elearn && rsync … (ou git pull dans chaque dépôt)
cd elearn-infra/prod
./backup.sh                                              # §10, toujours avant une mise à jour
docker compose -f docker-compose.prod.yml --env-file .env up -d --build backend caddy
```

---

## 10. Sauvegardes (indispensable)

Ce qu'il faut sauvegarder : la base **elearn**, la base **keycloak** (tous les comptes !), le bucket MinIO **elearn**, le fichier `.env` et le dossier `prod/realm/`.

Modèle `elearn-infra/prod/backup.sh` :

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
D=$(date +%F-%H%M)
mkdir -p ~/backups/$D
docker compose -f docker-compose.prod.yml exec -T postgres pg_dump -U elearn -Fc elearn   > ~/backups/$D/elearn.dump
docker compose -f docker-compose.prod.yml exec -T postgres pg_dump -U elearn -Fc keycloak > ~/backups/$D/keycloak.dump
docker run --rm --network elearn-prod_default -v ~/backups/$D:/out --env-file .env minio/mc:latest \
  sh -c 'mc alias set local http://minio:9000 "$STORAGE_ACCESS_KEY" "$STORAGE_SECRET_KEY" && mc mirror --quiet local/elearn /out/minio'
# copie hors serveur (exemple : Storage Box via rsync/ssh)
rsync -a ~/backups/$D/ u123456@u123456.your-storagebox.de:elearn/$D/
find ~/backups -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} +
```

Planification (cron de l'utilisateur `elearn`, chaque nuit à 2 h) :

```cron
0 2 * * * /home/elearn/elearn/elearn-infra/prod/backup.sh >> /home/elearn/backup.log 2>&1
```

**Teste une restauration** au moins une fois avant le lancement (`pg_restore -d …` sur un serveur de test). Une sauvegarde jamais restaurée n'est pas une sauvegarde.

---

## 11. Check-list avant d'ouvrir aux vrais utilisateurs

**Sécurité**
- [ ] Aucun secret de développement en production (§5).
- [ ] Mot de passe `admin` changé, MFA activé pour l'admin plateforme.
- [ ] Seuls les ports 22, 80, 443, 7881/tcp, 7882/udp ouverts ; PostgreSQL, MinIO, Keycloak et le backend non joignables directement.
- [ ] `sslRequired: external` sur le realm.
- [ ] Antivirus des fichiers envoyés (ClamAV, exigé par la spec) — **pas encore développé**.
- [ ] Limites de débit sur la connexion et l'inscription (Keycloak brute force actif).

**Fiabilité**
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

1. Créer et tester pour de bon les fichiers des §6.2 à §6.6 et §10 (aujourd'hui des modèles).
2. `environment.prod.ts` et adresse du cache hors ligne paramétrables.
3. ClamAV sur les fichiers envoyés.
4. Logs JSON + supervision (Prometheus/Grafana ou équivalent léger), alerte e-mail.
5. Délai maximum sur l'envoi des notifications push (point laissé de côté au chantier notifications).
6. CI/CD : construire les images à chaque version et déployer en une commande.
7. Pages légales, export/suppression de compte, journal d'audit.
8. Passe de tests automatiques et parcours manuels complets.
