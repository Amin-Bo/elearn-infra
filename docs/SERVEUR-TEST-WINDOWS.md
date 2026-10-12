# Serveur de test sur une machine Windows (Docker Desktop), joignable depuis Internet

Objectif : faire tourner toute la plateforme sur ta machine Windows et la tester depuis n'importe où (téléphone en 4G, amis…) avec l'**IP publique** de ta connexion, **sans acheter de domaine**.

Ce guide complète `DEPLOIEMENT-PRODUCTION.md` (même `docker-compose.prod.yml`, mêmes images Docker Hub : le code n'est pas copié sur la machine). Usage : **test uniquement**, pas de vrais élèves.

---

## 0. Pourquoi pas simplement `http://<mon-ip>` ?

L'application **exige le HTTPS** : connexion Keycloak (PKCE), caméra/micro de la visio, notifications push et mode hors ligne sont bloqués par les navigateurs sur une page non sécurisée. Or un certificat HTTPS gratuit (Let's Encrypt) demande un **nom de domaine**.

Solution gratuite : **sslip.io**. Tout nom en `…<ip>.sslip.io` pointe automatiquement vers `<ip>`. Exemple avec l'IP `41.230.12.34` :

| Adresse | Pointe vers |
|---|---|
| `https://app.41.230.12.34.sslip.io` | ta machine (application) |
| `https://auth.41.230.12.34.sslip.io` | ta machine (connexion) |
| `https://files.41.230.12.34.sslip.io` | ta machine (fichiers) |
| `wss://live.41.230.12.34.sslip.io` | ta machine (visio) |

Il suffit de mettre `DOMAIN=41.230.12.34.sslip.io` dans `.env` : Caddy obtient tout seul les certificats.

---

## 1. Vérifier que ta connexion le permet (5 min, à faire en premier)

1. **Ton IP publique** : ouvre https://ifconfig.me sur la machine Windows → note-la (ex. `41.230.12.34`).
2. **Ta box a-t-elle cette même IP ?** Connecte-toi à l'interface de ta box (souvent http://192.168.1.1) → page « État / Internet / WAN » → compare l'**adresse IP WAN** :
   - **identique** à ifconfig.me → OK, continue ;
   - **différente** (souvent en `100.64.x.x` à `100.127.x.x`, ou `10.x.x.x`) → tu es derrière un **CGNAT** : aucune redirection de ports ne fonctionnera. Demande une IP publique à ton FAI (souvent possible sur demande ou en option), ou passe directement à un VPS.
3. **IP fixe ou dynamique ?** Les box grand public changent souvent d'IP (redémarrage, nuit). Si elle change : nouvelle adresse `…sslip.io`, il faudra refaire les étapes 5 et 6. Une IP fixe (option FAI) évite ça.

---

## 2. Préparer la machine Windows

1. **Docker Desktop** à jour, moteur **WSL 2** (Settings → General → « Use the WSL 2 based engine »).
   Ressources (Settings → Resources) : au moins **4 CPU et 8 Go de RAM** pour Docker.
2. **Ne pas mettre en veille** (PowerShell en administrateur) :
   ```powershell
   powercfg /change standby-timeout-ac 0
   powercfg /change hibernate-timeout-ac 0
   ```
3. **Docker Desktop au démarrage** : Settings → General → « Start Docker Desktop when you sign in ».
4. **IP locale fixe** de la machine dans le réseau de la box (ex. `192.168.1.50`) : dans la box, « réservation DHCP » / « bail statique » pour la carte réseau du PC. Note cette IP locale (`ipconfig` → « Adresse IPv4 »).

---

## 3. Ouvrir les ports

### 3.1 Pare-feu Windows (PowerShell en administrateur)

```powershell
New-NetFirewallRule -DisplayName "eLearn HTTP"        -Direction Inbound -Protocol TCP -LocalPort 80   -Action Allow
New-NetFirewallRule -DisplayName "eLearn HTTPS"       -Direction Inbound -Protocol TCP -LocalPort 443  -Action Allow
New-NetFirewallRule -DisplayName "eLearn HTTPS UDP"   -Direction Inbound -Protocol UDP -LocalPort 443  -Action Allow
New-NetFirewallRule -DisplayName "eLearn visio TCP"   -Direction Inbound -Protocol TCP -LocalPort 7881 -Action Allow
New-NetFirewallRule -DisplayName "eLearn visio UDP"   -Direction Inbound -Protocol UDP -LocalPort 7882 -Action Allow
```

Si Windows affiche une alerte pour « Docker Desktop Backend », autorise les réseaux **privés et publics**.

### 3.2 Redirection de ports sur la box (NAT / PAT / « Serveur virtuel »)

Vers l'IP locale de la machine (ex. `192.168.1.50`) :

| Port externe | Protocole | Port interne |
|---|---|---|
| 80 | TCP | 80 |
| 443 | TCP | 443 |
| 443 | UDP | 443 |
| 7881 | TCP | 7881 |
| 7882 | UDP | 7882 |

Certaines box utilisent déjà le port 80/443 pour leur interface d'administration à distance : désactive l'« accès distant » de la box dans ce cas.

> **Ne redirige rien d'autre** (pas 5432, 8080, 8180, 9000…) : ces services restent internes à Docker.

---

## 4. Récupérer `elearn-infra`

Le serveur n'a **pas** besoin du code backend ni frontend : GitHub Actions construit les images et les publie sur Docker Hub (publication à faire une fois : `DEPLOIEMENT-PRODUCTION.md` §3 bis). Il suffit du dossier `elearn-infra`, par exemple :

```
C:\elearn\elearn-infra
```

- **Par archive (le plus simple)** : sur le Mac, zippe le seul dossier `elearn-infra`, puis dézippe-le sur Windows.
- **Par Git** : avant de cloner, désactive la conversion des fins de ligne, sinon les scripts shell cassent dans les conteneurs :
  ```powershell
  git config --global core.autocrlf false
  ```
- **Dépôts Docker Hub privés** : connecte Docker Desktop avec un jeton en lecture seule (Account settings → Personal access tokens, droits *Read-only*) :
  ```powershell
  docker login -u <utilisateur-docker-hub>
  ```

---

## 5. Remplir le `.env`

**Si la machine a bash** (WSL ou Git Bash) : `./generate-env.sh <IP> <e-mail> <utilisateur-docker-hub> [--mailpit]` dans `elearn-infra/prod` crée le `.env` complet (secrets, `DOCKERHUB_USER`, `APP_VERSION`, Garage) et affiche **une seule fois** le mot de passe de l'interface Garage : note-le. Sans `--mailpit`, remplis ensuite `SMTP_USERNAME` et `SMTP_PASSWORD` (voir plus bas), puis passe au §6.

**Sinon, génération manuelle** :

```powershell
cd C:\elearn\elearn-infra\prod
copy .env.example .env
notepad .env
```

Valeurs à mettre (exemple avec l'IP `41.230.12.34`) :

```dotenv
DOMAIN=41.230.12.34.sslip.io
ACME_EMAIL=ton.email@exemple.com
DOCKERHUB_USER=<utilisateur Docker Hub>
APP_VERSION=latest
```

**Générer les secrets** (sans rien installer, grâce à Docker — une commande par secret, copie le résultat dans `.env`) :

```powershell
# POSTGRES_PASSWORD, KC_BOOTSTRAP_ADMIN_PASSWORD, KEYCLOAK_BACKEND_SECRET, LIVEKIT_API_SECRET,
# STORAGE_SECRET_KEY (64 hex) et GARAGE_RPC_SECRET
docker run --rm alpine/openssl rand -hex 32

# STORAGE_ACCESS_KEY : préfixer le résultat par GK (ex. GK3fa9c01b22d4e57a8c1b90de)
docker run --rm alpine/openssl rand -hex 12

# LIVEKIT_API_KEY
docker run --rm alpine/openssl rand -hex 8

# VAPID_PUBLIC_KEY et VAPID_PRIVATE_KEY (les deux sortent d'un coup)
docker run --rm node:22-alpine npx -y web-push generate-vapid-keys
```

Interface d'administration de Garage : `GARAGE_ADMIN_TOKEN` = `docker run --rm alpine/openssl rand -hex 32`. Choisis un mot de passe, note-le, puis génère `GARAGE_WEBUI_AUTH` :

```powershell
docker run --rm httpd:2.4.65-alpine htpasswd -nbBC 10 admin <mot-de-passe>
```

Colle `GARAGE_ADMIN_TOKEN=<jeton>` et `GARAGE_WEBUI_AUTH='<résultat>'` dans `.env`, la valeur de `GARAGE_WEBUI_AUTH` **entre apostrophes** (le hash contient des `$`).

Utilise des secrets **hexadécimaux** (`-hex`) : aucun caractère spécial qui pourrait gêner. `STORAGE_ACCESS_KEY` (GK + 24 hex) et `STORAGE_SECRET_KEY` (64 hex) sont enregistrés par Garage au **premier démarrage** : ne plus les changer ensuite.

**E-mails : obligatoires.** La vérification d'adresse est activée à l'inscription : sans SMTP, personne ne peut créer de compte. Crée un compte gratuit Brevo (https://www.brevo.com) → « SMTP & API » → récupère l'identifiant et la clé SMTP :

```dotenv
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SMTP_USERNAME=<identifiant Brevo>
SMTP_PASSWORD=<clé SMTP Brevo>
MAIL_FROM=<l'adresse e-mail validée comme expéditeur dans Brevo>
```

---

## 6. Générer le realm Keycloak

Sans installer Python, avec Docker :

```powershell
cd C:\elearn\elearn-infra
docker run --rm -v "${PWD}:/infra" -w /infra/prod python:3.12-alpine python make-realm.py
```

Résultat attendu : `Realm de production écrit : /infra/prod/realm/elearn-realm.json`.

Le thème de connexion eLearn (`elearn-infra\keycloak\themes\elearn`) est monté par `docker-compose.prod.yml` : garder
le dossier `elearn-infra` complet (§4) suffit. Avec le moteur Hyper-V de Docker Desktop (pas WSL 2), vérifier que
`C:\elearn` est partagé (Settings → Resources → File sharing), sinon Keycloak affiche le thème par défaut.

---

## 7. Lancer

```powershell
cd C:\elearn\elearn-infra\prod
docker compose -f docker-compose.prod.yml --env-file .env pull
docker compose -f docker-compose.prod.yml --env-file .env up -d
```

Avec Mailpit (`--mailpit`), les e-mails sont lisibles sur `https://mailpit.<DOMAIN>` (identifiants : `MAILPIT_UI_AUTH` du `.env`). Le premier lancement télécharge les images depuis Docker Hub (quelques minutes). Suivre :

```powershell
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs -f caddy     # certificats : « certificate obtained successfully »
docker compose -f docker-compose.prod.yml logs -f backend   # attendre « Started ElearnBackendApplication »
```

---

## 8. Premiers réglages Keycloak

1. Ouvre `https://auth.41.230.12.34.sslip.io/admin` → utilisateur `admin`, mot de passe = `KC_BOOTSTRAP_ADMIN_PASSWORD`.
2. En haut à gauche, choisis le realm **elearn** → Users → `admin` → Credentials → « Set password » (non temporaire). C'est le compte **admin de la plateforme** ; à sa première connexion à l'application, il devra configurer l'OTP (application Google Authenticator, Microsoft Authenticator…).
3. Realm settings → Email → **Test connection** pour vérifier Brevo.
4. **Interface Garage** (buckets, clés) : http://localhost:3909 **depuis la machine Windows elle-même** (le port n'écoute que sur `127.0.0.1`, pas depuis Internet) ; utilisateur `admin`, mot de passe noté à la génération.

---

## 9. Tester

Depuis un **téléphone en 4G** (pas en Wi-Fi sur ta box : beaucoup de box ne savent pas renvoyer vers elles-mêmes leur IP publique) :

| Test | Attendu |
|---|---|
| `https://app.41.230.12.34.sslip.io` | page d'accueil, cadenas valide |
| Inscription d'un prof | e-mail de vérification reçu, compte activé |
| Création d'un groupe + invitation d'un élève (2ᵉ téléphone ou navigateur privé) | l'élève rejoint le groupe |
| Cours : créer, rédiger une leçon avec une image, publier | l'élève reçoit la notification et lit la leçon |
| Séance live entre deux téléphones en 4G | son et image des deux côtés |
| Notifications push (autoriser sur le téléphone) | notification reçue appli fermée |

Depuis le **Wi-Fi de chez toi**, si les adresses `…sslip.io` ne répondent pas alors qu'elles marchent en 4G : c'est la box (pas de « NAT loopback »). Teste en 4G, ou depuis la machine elle-même.

---

## 10. En cas de problème

| Symptôme | Cause probable | Que faire |
|---|---|---|
| Caddy : erreur de certificat / « timeout during connect » | ports 80/443 non joignables depuis Internet | vérifier redirection box + pare-feu Windows ; tester sur https://www.yougetsignal.com/tools/open-ports/ |
| Caddy : « too many certificates » | trop de tentatives (limite Let's Encrypt) | attendre une heure, ne pas relancer en boucle |
| Connexion : « Invalid redirect_uri » | realm généré avec un autre `DOMAIN` | supprimer les volumes (voir ci-dessous) ou corriger le client `elearn-frontend` dans la console Keycloak |
| Visio : on se voit pas / tourne en rond | ports 7881/tcp ou 7882/udp non redirigés | vérifier box + pare-feu ; tester avec deux téléphones en 4G |
| L'IP a changé | box redémarrée | refaire §5 (`DOMAIN`), §6, puis repartir de zéro (ci-dessous) |
| Pas d'e-mail | SMTP | Realm settings → Email → Test connection ; vérifier l'expéditeur validé dans Brevo |

**Tout remettre à zéro** (efface comptes, cours, fichiers — test uniquement) :

```powershell
docker compose -f docker-compose.prod.yml down -v
docker compose -f docker-compose.prod.yml --env-file .env up -d
```

**Mettre à jour** (après un push sur `main` et la fin du workflow GitHub Actions) : `docker compose -f docker-compose.prod.yml --env-file .env pull` puis `... up -d`. Retour arrière : `APP_VERSION=sha-xxxxxxx` dans `.env`, puis `up -d`.

**Arrêter** sans rien perdre : `docker compose -f docker-compose.prod.yml stop` ; **relancer** : `... start`.

---

## 11. Limites de ce montage

- Ton PC doit rester allumé ; ta connexion (débit montant) limite les vidéos et la visio à quelques personnes.
- Les données sont sur ton PC : pas de sauvegarde automatique ici.
- Adresse en `sslip.io` peu présentable et dépendante de ton IP.
- Pour de vrais utilisateurs : VPS + vrai domaine (`DEPLOIEMENT-PRODUCTION.md`), mêmes fichiers, seule la valeur de `DOMAIN` change.
