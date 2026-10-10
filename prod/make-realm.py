#!/usr/bin/env python3
"""Génère prod/realm/elearn-realm.json à partir du realm de développement et de prod/.env.

Usage : cd elearn-infra/prod && python3 make-realm.py
Le fichier produit contient des secrets : il est ignoré par Git (voir .gitignore).
Keycloak ne l'importe qu'au premier démarrage (si le realm n'existe pas encore).
"""
import json
import os
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
SOURCE = HERE.parent / "keycloak" / "realm" / "elearn-realm.json"
TARGET = HERE / "realm" / "elearn-realm.json"


def load_env(path):
    env = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        env[key.strip()] = value.strip().strip('"').strip("'")
    return env


def main():
    env_file = HERE / ".env"
    if not env_file.exists():
        sys.exit("prod/.env introuvable : copie .env.example en .env et remplis-le.")
    env = load_env(env_file)
    required = ["DOMAIN", "KEYCLOAK_BACKEND_SECRET", "SMTP_HOST", "SMTP_PORT", "SMTP_USERNAME",
                "SMTP_PASSWORD", "MAIL_FROM"]
    missing = [k for k in required if not env.get(k)]
    if missing:
        sys.exit("Valeurs manquantes dans .env : " + ", ".join(missing))

    app = "https://app." + env["DOMAIN"]
    realm = json.loads(SOURCE.read_text(encoding="utf-8"))

    realm["sslRequired"] = "external"
    realm["smtpServer"] = {
        "host": env["SMTP_HOST"],
        "port": env["SMTP_PORT"],
        "from": env["MAIL_FROM"],
        "fromDisplayName": env.get("MAIL_FROM_NAME", "eLearn"),
        "auth": "true",
        "starttls": "true",
        "user": env["SMTP_USERNAME"],
        "password": env["SMTP_PASSWORD"],
    }

    found = set()
    for client in realm.get("clients", []):
        if client.get("clientId") == "elearn-frontend":
            client["redirectUris"] = [app + "/*"]
            client["webOrigins"] = [app]
            client.setdefault("attributes", {})["post.logout.redirect.uris"] = app + "/*"
            found.add("elearn-frontend")
        elif client.get("clientId") == "elearn-backend":
            client["secret"] = env["KEYCLOAK_BACKEND_SECRET"]
            found.add("elearn-backend")
    if found != {"elearn-frontend", "elearn-backend"}:
        sys.exit("Clients attendus introuvables dans le realm source : " + str(found))

    # Action OTP disponible (Keycloak n'active que les actions listées dans le realm importé).
    actions_list = realm.setdefault("requiredActions", [])
    if not any(a.get("alias") == "CONFIGURE_TOTP" for a in actions_list):
        actions_list.append({"alias": "CONFIGURE_TOTP", "name": "Configure OTP", "providerId": "CONFIGURE_TOTP",
                             "enabled": True, "defaultAction": False, "priority": 10, "config": {}})

    # Le compte admin plateforme est créé sans mot de passe : à définir dans la console,
    # avec OTP obligatoire (voir le guide §8.3).
    for user in realm.get("users", []):
        if user.get("username") == "admin":
            user.pop("credentials", None)
            actions = set(user.get("requiredActions", []))
            actions.update({"UPDATE_PASSWORD", "CONFIGURE_TOTP"})
            user["requiredActions"] = sorted(actions)

    TARGET.parent.mkdir(exist_ok=True)
    TARGET.write_text(json.dumps(realm, ensure_ascii=False, indent=2), encoding="utf-8")
    os.chmod(TARGET, 0o600)
    print(f"Realm de production écrit : {TARGET}")


if __name__ == "__main__":
    main()
