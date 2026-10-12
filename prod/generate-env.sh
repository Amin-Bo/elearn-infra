#!/usr/bin/env bash
# Génère prod/.env avec tous les secrets (aléatoires, au bon format). À lancer UNE fois, sur le serveur.
#
#   ./generate-env.sh <IP-ou-domaine> <e-mail> <utilisateur-docker-hub> [--mailpit]
#
#   <IP-ou-domaine>  51.38.12.34 (→ DOMAIN=51.38.12.34.sslip.io, HTTPS sans acheter de domaine) ou exemple.tn
#   <e-mail>         contact Let's Encrypt (alertes de certificat)
#   <utilisateur-docker-hub>  compte où GitHub Actions publie elearn-backend et elearn-frontend
#   --mailpit        pas encore de fournisseur d'e-mails : e-mails capturés par Mailpit (service mailpit du compose)
#
# Sans --mailpit, il reste à remplir à la main SMTP_USERNAME et SMTP_PASSWORD (compte Brevo ou autre).
# Prérequis : openssl et docker (clés VAPID, hash du mot de passe de l'interface Garage).
set -euo pipefail
cd "$(dirname "$0")"

if [[ $# -lt 3 ]]; then
  sed -n '4,11p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
fi
if [[ -e .env ]]; then
  echo "prod/.env existe déjà : refus de l'écraser (les secrets de Garage et des bases ne doivent plus changer)." >&2
  exit 1
fi

host="$1"; email="$2"; dockerhub_user="$3"; mailpit="${4:-}"
if [[ "$host" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  domain="$host.sslip.io"
else
  domain="$host"
fi

hex() { openssl rand -hex "$1"; }

echo "Génération des clés VAPID (notifications push)…"
vapid=$(docker run --rm node:22-alpine npx -y web-push@3.6.7 generate-vapid-keys --json)
vapid_public=$(sed -E 's/.*"publicKey":"([^"]+)".*/\1/' <<<"$vapid")
vapid_private=$(sed -E 's/.*"privateKey":"([^"]+)".*/\1/' <<<"$vapid")

# Interface d'administration de Garage : mot de passe affiché une seule fois, seul son hash bcrypt est stocké.
webui_password=$(hex 12)
webui_auth=$(docker run --rm httpd:2.4.65-alpine htpasswd -nbBC 10 admin "$webui_password" | tr -d '\n')

mailpit_password=$(hex 12)
if [[ "$mailpit" == "--mailpit" ]]; then
  smtp_host=mailpit; smtp_port=1025; smtp_auth=false
else
  smtp_host=smtp-relay.brevo.com; smtp_port=587; smtp_auth=true
fi

umask 077
cat > .env <<EOF
# Généré par generate-env.sh le $(date +%F). NE JAMAIS COMMITER. Garder une copie hors du serveur (gestionnaire de mots de passe).
# Ne plus changer après le premier démarrage : POSTGRES_PASSWORD, STORAGE_ACCESS_KEY, STORAGE_SECRET_KEY, GARAGE_RPC_SECRET,
# VAPID_* (sinon : base inaccessible, fichiers inaccessibles, abonnements push perdus).

DOCKERHUB_USER=$dockerhub_user
APP_VERSION=latest

DOMAIN=$domain
ACME_EMAIL=$email

POSTGRES_PASSWORD=$(hex 24)

KC_BOOTSTRAP_ADMIN_USERNAME=admin
KC_BOOTSTRAP_ADMIN_PASSWORD=$(hex 16)
KEYCLOAK_BACKEND_SECRET=$(hex 32)

LIVEKIT_API_KEY=$(hex 8)
LIVEKIT_API_SECRET=$(hex 32)

STORAGE_BUCKET=elearn
STORAGE_ACCESS_KEY=GK$(hex 12)
STORAGE_SECRET_KEY=$(hex 32)
GARAGE_RPC_SECRET=$(hex 32)
GARAGE_ADMIN_TOKEN=$(hex 32)
# entre apostrophes : le hash contient des « $ »
GARAGE_WEBUI_AUTH='$webui_auth'

VAPID_PUBLIC_KEY=$vapid_public
VAPID_PRIVATE_KEY=$vapid_private
VAPID_SUBJECT=mailto:$email

SMTP_HOST=$smtp_host
SMTP_PORT=$smtp_port
SMTP_AUTH=$smtp_auth
SMTP_USERNAME=
SMTP_PASSWORD=
MAIL_FROM=no-reply@$domain
MAIL_FROM_NAME=eLearn
# Interface Mailpit (https://mailpit.<DOMAIN>) : utilisateur:mot de passe
MAILPIT_UI_AUTH=admin:$mailpit_password
EOF

echo "prod/.env créé pour https://app.$domain"
echo "Console Keycloak : https://auth.$domain/admin  (admin / mot de passe dans .env : KC_BOOTSTRAP_ADMIN_PASSWORD)"
echo "Interface Garage (tunnel SSH, voir le guide) : utilisateur admin, mot de passe $webui_password  ← NOTE-LE, il n'est pas dans .env"
if [[ "$mailpit" != "--mailpit" ]]; then
  echo "À compléter : SMTP_USERNAME et SMTP_PASSWORD (fournisseur d'e-mails), puis : python3 make-realm.py"
else
  echo "Suite : python3 make-realm.py"
fi
echo "Interface Mailpit : https://mailpit.$domain  (admin / $mailpit_password, aussi dans .env : MAILPIT_UI_AUTH)"
