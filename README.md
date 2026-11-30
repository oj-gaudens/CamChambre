# CamChambre

Une caméra de surveillance maison : un PC Linux, une webcam, et c'est tout. Le programme regarde la pièce, prend une photo dès qu'il y a du mouvement, range la photo et une ligne d'historique dans Supabase, et envoie une notification sur le téléphone. Le flux vidéo est consultable en direct depuis une page web, protégée par mot de passe.

Tout tourne dans Docker et rien n'est exposé sur Internet : on y accède par un réseau privé (Tailscale). Aucune clé ni mot de passe n'est écrit dans le code, `./setup.sh` les demande et fabrique le fichier `.env`.

## Ce que ça fait

- une page web avec l'image en direct, un bouton pour couper l'alarme
- détection des mouvements rapides et des mouvements lents
- détection des visages (un carré rouge apparaît autour)
- une photo et une ligne dans Supabase à chaque détection
- une notification sur le téléphone avec ntfy, et Telegram si on veut
- en option, des adresses faciles à retenir du genre `http://camerachambre.lan`

## Comment c'est construit

```
webcam ──► camchambre (Docker, Python + OpenCV) ──► Supabase (table + photos)
                │
                ├── page web (port 8085)
                └──► ntfy (Docker) ──► téléphone
```

Deux conteneurs : `camchambre` (le programme `app.py`) et `ntfy` (le serveur de notifications). Le dossier `lan/` contient en plus de quoi faire tourner les noms en `.lan`, c'est indépendant et facultatif.

## La détection, en détail

Le programme lit la webcam en continu (640x480). Pour chaque image, il fait trois choses.

**Les mouvements rapides.** Un soustracteur de fond (MOG2 d'OpenCV) apprend à quoi ressemble la pièce quand rien ne bouge, et signale ce qui change vite.

**Les mouvements lents.** Le soustracteur de fond finit par oublier quelqu'un qui bouge très doucement. Le programme garde donc aussi une image de référence qui évolue lentement (moyenne glissante) et la compare à l'image actuelle. Une personne qui avance au ralenti ressort quand même.

**Le tri.** Les deux résultats sont combinés. On garde seulement les zones plus grandes que `MIN_AREA` pixels, et il faut qu'il y ait du mouvement sur `CONFIRM_FRAMES` images de suite. Ça évite de se déclencher pour un pixel qui clignote.

**Les visages.** Dès qu'il y a du mouvement, un détecteur de visages d'OpenCV (cascade de Haar) cherche un visage. Il ne trouve que les visages vus de face, à peu près. Quelqu'un qui entre de dos sera quand même détecté comme mouvement et enregistré, simplement sans la mention visage.

**Les photos et les notifications.**
- au maximum une photo toutes les `CAPTURE_COOLDOWN` secondes (10 par défaut)
- un visage déclenche sa propre photo, même si une photo de mouvement vient d'être prise : les deux fonctionnent en parallèle
- la notification est limitée à une toutes les `COOLDOWN` secondes (60 par défaut), pour ne pas inonder le téléphone
- les 60 premières images après le démarrage servent à calibrer la caméra, rien n'est détecté pendant ce temps (quelques secondes)

Quelques limites qu'on a vues en testant : un changement de lumière (nuage, lampe) peut déclencher une alerte, et quand quelqu'un sort de la pièce l'image de référence met quelques secondes à l'oublier, donc il peut y avoir une ou deux photos de plus après son départ. Les noms de fichiers des photos utilisent l'heure UTC (une heure de moins qu'en France en hiver). Dans Supabase, la date est stockée correctement.

## Installation

### Ce qu'il faut

- un PC Linux avec une webcam (`/dev/video0`), Docker et Docker Compose
- un compte Supabase gratuit (facultatif : sans lui, les photos restent dans `./snapshots`)
- Tailscale pour y accéder de partout sans ouvrir de port (très conseillé)
- l'application ntfy sur le téléphone

### 1. Supabase

1. Crée un projet sur supabase.com.
2. Va dans **SQL Editor**, clique sur **New query**, colle le contenu de `supabase.sql` et lance avec **Run**. Ça crée la table `passages`, le bucket privé `snapshots` et les droits d'écriture.
3. Dans **Project Settings > API Keys**, note l'URL du projet et la **Secret key** (elle commence par `sb_secret_`).

Il faut bien la clé secrète. La clé publishable (`sb_publishable_...`) ne peut pas écrire dans la table, et c'est voulu. La clé secrète donne un accès complet à ta base : ne la publie jamais.

### 2. La configuration

```bash
git clone https://github.com/<ton-pseudo>/camchambre.git
cd camchambre
./setup.sh
```

Le script pose les questions une par une : l'IP sur laquelle écouter (il détecte celle de Tailscale), le numéro de caméra, l'identifiant et le mot de passe de la page web (saisie masquée), l'URL et la clé Supabase, le nom du topic ntfy et, si tu veux, Telegram. Il refuse les mots de passe trop courts et la clé publique à la place de la clé secrète. À la fin il écrit `.env`, lisible uniquement par ton utilisateur.

Si tu préfères le faire à la main : `cp .env.example .env` et remplis les valeurs.

### 3. Le lancement

```bash
docker compose up -d --build
docker compose ps
docker logs camchambre
```

Le premier démarrage prend une minute ou deux (téléchargement et construction de l'image). Ensuite, la page est sur `http://<IP d'écoute>:8085`.

### 4. Les notifications sur le téléphone

1. Installe l'application **ntfy** (App Store, Play Store ou F-Droid).
2. Ajoute un abonnement : dans "Use another server" mets `http://<IP d'écoute>:8090`, et comme nom de topic celui choisi dans `setup.sh`.
3. Laisse Tailscale activé sur le téléphone, sinon il n'atteint pas le serveur.
4. Sur iPhone, vérifie que le mode Concentration ou Ne pas déranger n'empêche pas ntfy d'afficher les notifications.

Sur iPhone, les notifications d'un serveur ntfy perso arrivent parfois avec du retard. Le réglage "ntfy.sh" de `setup.sh` règle ça : le serveur envoie seulement un signal de réveil à ntfy.sh, le contenu du message reste chez toi. Dans ce cas, l'adresse du serveur dans l'application doit être exactement celle de `NTFY_BASE_URL` dans le `.env`.

Pour tester sans bouger devant la caméra :

```bash
curl -d "test" http://<IP d'écoute>:8090/<ton-topic>
```

## Utilisation

Au quotidien il n'y a rien à faire, le programme tourne tout seul et redémarre avec la machine.

- **La page web** : `http://<IP d'écoute>:8085`. Elle montre l'image en direct, l'état (caméra OK, mouvement, visage), la dernière alerte, et un bouton pour activer ou couper l'alarme. La page `/snapshots` liste les dernières photos prises.
- **L'historique** : dans Supabase, **Table Editor > passages** pour les lignes, **Storage > snapshots** pour les photos.
- **La notification** : elle dit "Quelqu'un est dans ta chambre - vérifie l'image sur Supabase". Appuyer dessus ouvre Supabase.

Commandes utiles, à lancer dans le dossier du projet :

```bash
docker logs --since 5m camchambre                   # voir ce qui se passe, les erreurs
docker compose up -d --force-recreate camchambre    # relancer après avoir modifié .env
docker compose down                                 # tout arrêter
```

## Les réglages

| Variable | Ce que ça change | Valeur par défaut |
|---|---|---|
| `BIND_IP` | IP sur laquelle les ports sont ouverts | `127.0.0.1` |
| `CAM_INDEX` | numéro de la caméra (`/dev/videoN`) | `0` |
| `CAM_USER`, `CAM_PASS` | accès à la page web, mot de passe obligatoire (8 caractères minimum) | `admin`, aucun |
| `MIN_AREA` | sensibilité, plus petit = plus sensible | `1200` |
| `CONFIRM_FRAMES` | images de suite avec du mouvement avant de déclencher | `2` |
| `CAPTURE_COOLDOWN` | secondes entre deux photos | `10` |
| `COOLDOWN` | secondes entre deux notifications | `60` |
| `SUPABASE_URL`, `SUPABASE_KEY` | projet et clé secrète, vide = pas de Supabase | vide |
| `NTFY_TOPIC`, `NTFY_BASE_URL`, `NTFY_UPSTREAM_BASE_URL` | notifications | voir `.env.example` |
| `TELEGRAM_TOKEN`, `TELEGRAM_CHAT_IDS` | alertes Telegram | vide |

Trop d'alertes : monte `MIN_AREA` (2000 par exemple). Des mouvements ratés : baisse-le (800). Après chaque modification du `.env`, relance avec `docker compose up -d --force-recreate camchambre`.

## Des adresses faciles avec les noms .lan (facultatif)

Taper `http://100.x.y.z:8085` à chaque fois n'est pas pratique. Avec trois outils on peut taper `http://camerachambre.lan` à la place. Ça reste privé (seuls les appareils connectés à Tailscale y accèdent) et ça ne coûte rien. Ça marche pour la caméra, pour ntfy, et pour n'importe quel autre service de la machine (par exemple `openwebui.lan`).

### Les trois pièces

**Tailscale** est le réseau privé qui relie la machine et le téléphone, comme s'ils étaient sur le même réseau local, où qu'ils soient. Chaque appareil reçoit une IP en `100.x.y.z`. Son MagicDNS donne aussi un nom à chaque machine, mais c'est le nom de la machine, pas celui d'un service.

**dnsmasq** (conteneur `dns-lan`) est l'annuaire. Un DNS sert à traduire un nom en adresse IP. Celui-ci n'a qu'une règle : tout nom qui finit par `.lan` renvoie vers l'IP Tailscale de la machine. Donc `camerachambre.lan`, `ntfy.lan` et tout ce qu'on inventera plus tard pointent vers la machine. Il tourne en `network_mode: host` et n'écoute que sur l'IP Tailscale.

**Caddy** (conteneur `caddy`) est l'aiguilleur. Le DNS donne l'adresse de la machine mais pas le port. Caddy reçoit les visites sur le port 80 (celui qu'on ne tape jamais) et regarde quel nom a été demandé : `camerachambre.lan` part vers le port 8085, `ntfy.lan` vers le 8090, etc. C'est ce qu'on appelle un reverse proxy. Sa configuration tient dans un fichier, le Caddyfile.

### Ce qui se passe quand on tape http://camerachambre.lan

1. Le téléphone demande à Tailscale l'IP de `camerachambre.lan`.
2. Tailscale envoie la question à dnsmasq, qui répond avec l'IP Tailscale de la machine.
3. Le téléphone se connecte à la machine sur le port 80, à travers le VPN.
4. Caddy lit le nom demandé et renvoie vers le port 8085.
5. La page de la caméra s'affiche.

### Mise en place

Dans le dossier `lan/` :

```bash
cd lan
./setup-lan.sh
docker compose up -d --build
```

`setup-lan.sh` demande l'IP Tailscale et le suffixe (`lan`), puis écrit `lan/.env` et un Caddyfile vide.

Il reste une étape, dans la console d'administration de Tailscale (login.tailscale.com) :

1. vérifier que **MagicDNS** est activé (page DNS)
2. dans **Nameservers**, faire **Add nameserver > Custom** et saisir l'IP Tailscale de la machine
3. activer **Restrict to domain** (le libellé peut varier) et saisir `lan`

C'est cette règle de split DNS qui dit "pour tout ce qui finit par `.lan`, demande à cette IP". Il ne faut surtout pas mettre ce serveur dans la liste **Global nameservers** : toutes les requêtes de tous les appareils passeraient par lui et il ne sait répondre qu'aux noms en `.lan`. C'est l'erreur la plus fréquente.

Sur le téléphone, l'option "Use Tailscale DNS settings" de l'application Tailscale doit être activée (elle l'est par défaut).

### Ajouter un service avec le script

Pour chaque nouveau service, il suffit d'un bloc dans le Caddyfile. Le script `add-service.sh` le fait à ta place :

```bash
./add-service.sh add camerachambre 8085
./add-service.sh add ntfy 8090
./add-service.sh add openwebui 3000 127.0.0.1
./add-service.sh list
./add-service.sh remove ntfy
```

La forme est `add <nom> <port> [hôte]`. Sans hôte, il vise l'IP Tailscale de la machine. Pour un service qui tourne sur un autre PC, installe Tailscale dessus et donne son IP en troisième argument.

Pour chaque ajout, le script :
1. vérifie le nom et le port, et refuse un nom déjà présent
2. sauvegarde le Caddyfile en `Caddyfile.bak`
3. ajoute le bloc ci-dessous
4. redémarre Caddy
5. interroge Caddy directement pour afficher la réponse

```
http://camerachambre.lan {
    bind 100.x.y.z
    reverse_proxy 100.x.y.z:8085
}
```

La réponse attendue est un `200` ou un `302`. Un `502 Bad Gateway` veut dire que Caddy marche mais que le service ne répond pas sur l'adresse indiquée.

Tu as déjà un Caddyfile ailleurs, par exemple dans `~/caddy` ? Pas besoin de tout refaire, indique juste son chemin :

```bash
CADDYFILE=~/caddy/Caddyfile ./add-service.sh add camerachambre 8085
```

### Sécurité

Chaque bloc a un `bind` sur l'IP Tailscale : Caddy n'écoute que là. Rien n'est visible sur le réseau de la maison ni sur Internet.

## Sécurité

- `.env`, `snapshots/` et `ntfy-cache/` sont dans `.gitignore` et ne partent jamais sur GitHub. Lance `git status` avant ton premier commit pour vérifier.
- Le conteneur refuse de démarrer sans mot de passe correct.
- Les ports ne s'ouvrent que sur `BIND_IP`, qui vaut `127.0.0.1` tant que tu n'as pas choisi autre chose. Évite `0.0.0.0`.
- Si la clé secrète Supabase fuite (dans un message, une capture d'écran), supprime-la dans Supabase et crées-en une nouvelle.
- Les photos sont dans un bucket Supabase privé.
- Le topic ntfy n'a pas de mot de passe : prends un nom difficile à deviner (le script en propose un avec un suffixe aléatoire).

## Filmer chez soi

N'installe la caméra que dans ton espace privé. Si d'autres personnes peuvent être filmées (famille, colocataires, invités), préviens-les. Enregistrer quelqu'un à son insu est encadré par la loi en France et en Europe.

## Si ça ne marche pas

| Ce qu'on voit | Ce qu'il faut regarder |
|---|---|
| "CAMERA HS" sur la page | `ls /dev/video*`, puis change `CAM_INDEX` |
| `permission denied for table passages` | relance `supabase.sql` en entier, les droits y sont |
| `Bucket not found` ou `table not found` | le SQL n'a pas été lancé dans le bon projet Supabase |
| le conteneur redémarre en boucle | `docker logs camchambre`, souvent un mot de passe manquant dans `.env` |
| `docker compose` dit que `.env` n'existe pas | lance `./setup.sh` d'abord |
| notification seulement quand on ouvre ntfy (iPhone) | mode Concentration, réglages de notifications de ntfy, option ntfy.sh |
| `camerachambre.lan` ne s'ouvre pas | Tailscale actif sur le téléphone, split DNS bien associé au domaine `lan`, puis `curl -I http://camerachambre.lan` depuis la machine |
| erreur `502` avec les noms .lan | le service derrière ne répond pas sur le port donné |

## Licence

MIT, voir le fichier `LICENSE`.
