# CamChambre

Transforme un PC Linux et une webcam en **caméra de surveillance privée** : flux vidéo en direct, détection de mouvement (lent et rapide) et de visages, photo à chaque passage enregistrée dans **Supabase**, et notification sur ton téléphone via **ntfy**. Le tout dans Docker, sans cloud tiers obligatoire.

> Aucune clé ni mot de passe n'est écrit dans le code : `./setup.sh` te pose les questions et crée ton fichier `.env` local.

## Fonctionnalités

- Page web avec le **flux en direct** (protégée par identifiant et mot de passe) et un bouton pour couper l'alarme
- Détection des **mouvements rapides et lents** (OpenCV) et des **visages**
- Une **photo** et une **ligne dans Supabase** à chaque détection (date, message, visage ou non, chemin de la photo)
- **Notification push** (ntfy) : « Quelqu'un est dans ta chambre », limitée à 1 par minute par défaut
- Alertes **Telegram** en option
- Accessible uniquement via ton réseau privé (Tailscale recommandé), rien n'est exposé sur Internet

## Comment ça marche

```
Webcam USB ──► camchambre (Docker, OpenCV) ──► Supabase (table passages + photos)
                    │
                    ├── page web en direct (port 8085)
                    └──► ntfy (Docker) ──► notification téléphone
```

## Prérequis

- Un PC Linux avec une webcam (`/dev/video0`) et Docker + Docker Compose
- Un compte [Supabase](https://supabase.com) gratuit (optionnel : sans lui, les photos restent dans `./snapshots`)
- [Tailscale](https://tailscale.com) (recommandé) pour y accéder de partout en privé
- L'app [ntfy](https://ntfy.sh) sur ton téléphone

## Installation

### 1. Supabase (une seule fois)

1. Crée un projet sur supabase.com.
2. Ouvre **SQL Editor → New query**, colle le contenu de [`supabase.sql`](supabase.sql) et clique sur **Run**.
3. Dans **Project Settings → API Keys**, repère l'URL du projet et la **Secret key** (`sb_secret_...`). Garde-la pour l'étape suivante.

⚠️ N'utilise jamais la clé *publishable* ici (elle ne peut pas écrire) et ne publie jamais la clé *secret*.

### 2. Configuration

```bash
git clone https://github.com/<ton-pseudo>/camchambre.git
cd camchambre
./setup.sh
```

L'assistant te demande l'IP d'écoute, la caméra, ton identifiant et ton mot de passe, les valeurs Supabase, le topic ntfy et, en option, Telegram. Il écrit le fichier `.env` (lisible uniquement par toi). Voir [`.env.example`](.env.example) pour la liste des variables.

### 3. Lancement

```bash
docker compose up -d --build
docker compose ps
docker logs camchambre
```

La page est sur `http://<IP d'écoute>:8085`.

### 4. Notifications sur le téléphone

1. Installe l'app **ntfy** (App Store / Play Store / F-Droid).
2. Ajoute un abonnement : serveur `http://<IP d'écoute>:8090`, topic = celui choisi dans `setup.sh`.
3. Garde Tailscale actif sur le téléphone et autorise ntfy dans les modes Concentration / Ne pas déranger.

Sur iPhone, pour des notifications instantanées, réponds « oui » à la question ntfy.sh dans `setup.sh` (seul un signal de réveil passe par ntfy.sh, pas le contenu), et utilise la même adresse de serveur dans l'app que celle de `NTFY_BASE_URL`.

## Configuration

| Variable | Rôle | Défaut |
|---|---|---|
| `BIND_IP` | IP sur laquelle les ports sont ouverts | `127.0.0.1` |
| `CAM_INDEX` | Numéro de la caméra (`/dev/videoN`) | `0` |
| `CAM_USER` / `CAM_PASS` | Accès à la page web (mot de passe obligatoire, 8 caractères minimum) | `admin` / aucun |
| `MIN_AREA` | Sensibilité (plus petit = plus sensible) | `1200` |
| `CONFIRM_FRAMES` | Images consécutives avec mouvement avant de déclencher | `2` |
| `CAPTURE_COOLDOWN` | Secondes entre deux photos | `10` |
| `COOLDOWN` | Secondes entre deux notifications | `60` |
| `SUPABASE_URL`, `SUPABASE_KEY` | Projet et clé Secret (vide = pas de Supabase) | vide |
| `NTFY_TOPIC`, `NTFY_BASE_URL`, `NTFY_UPSTREAM_BASE_URL` | Notifications | voir `.env.example` |
| `TELEGRAM_TOKEN`, `TELEGRAM_CHAT_IDS` | Alertes Telegram | vide |

Après un changement dans `.env` : `docker compose up -d --force-recreate camchambre`.

## Sécurité

- `.env`, `snapshots/` et `ntfy-cache/` sont dans `.gitignore` : ils ne partent jamais sur GitHub. Vérifie avec `git status` avant ton premier commit.
- Le conteneur refuse de démarrer sans mot de passe correct.
- Les ports ne sont ouverts que sur `BIND_IP`. Ne mets pas `0.0.0.0` sans protection supplémentaire.
- La clé Secret Supabase donne un accès complet à ta base : si elle fuite, supprime-la dans Supabase et crées-en une nouvelle.
- Les photos sont dans un bucket Supabase **privé**.
- Le topic ntfy n'a pas de mot de passe : garde un nom difficile à deviner.

## Usage responsable

Filme uniquement ton propre espace privé. Si d'autres personnes (colocataires, famille, invités) peuvent être filmées, informe-les. En France et en Europe, enregistrer des personnes à leur insu est encadré par la loi (RGPD, droit à l'image).

## Dépannage

| Problème | Piste |
|---|---|
| `CAMERA HS` | `ls /dev/video*` puis change `CAM_INDEX` |
| `permission denied for table passages` | Relance `supabase.sql` en entier (les `grant` sont dedans) |
| `Bucket not found` / `table not found` | Le SQL n'a pas été exécuté dans le bon projet |
| Trop d'alertes | Augmente `MIN_AREA` (ex. 2000) |
| Mouvements manqués | Baisse `MIN_AREA` (ex. 800) |
| Notification seulement en ouvrant l'app (iPhone) | Réglages ntfy, mode Concentration, option ntfy.sh de `setup.sh` |
| Le conteneur redémarre en boucle | `docker logs camchambre` |

## Option : noms privés en `.lan`

Avec Tailscale, un petit DNS (dnsmasq) et un reverse proxy (Caddy), tu peux taper `http://camerachambre.lan` au lieu d'une IP et d'un port. Ce n'est pas inclus dans ce projet, mais il suffit d'un bloc `reverse_proxy` par service dans ton Caddyfile.

## Licence

[MIT](LICENSE)
