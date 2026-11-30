# CamChambre

Une caméra de surveillance maison. Il suffit d'un PC Linux et d'une webcam : le programme regarde la pièce, prend une photo dès qu'il y a du mouvement, range la photo et une ligne d'historique dans Supabase, et envoie une alerte sur ton téléphone. Tu peux aussi voir l'image en direct depuis une page web protégée par un mot de passe.

Tout tourne dans Docker, et rien n'est ouvert sur Internet : on y accède par un réseau privé (Tailscale). Les alertes passent par ntfy, un petit serveur de notifications qui tourne lui aussi sur ton PC.

Ce guide est écrit pour quelqu'un qui n'a jamais installé Docker ni Tailscale. Si tu veux juste que ça marche, suis la partie "Installation rapide". Si le script échoue ou si tu veux comprendre chaque pièce, la partie "Installation à la main" détaille tout.

## Sommaire

1. [Ce que ça fait](#ce-que-ça-fait)
2. [Les mots à connaître](#les-mots-à-connaître)
3. [Ce qu'il te faut](#ce-quil-te-faut)
4. [Installation rapide](#installation-rapide)
5. [Vérifier que tout marche](#vérifier-que-tout-marche)
6. [Installation à la main](#installation-à-la-main)
7. [Comment c'est construit](#comment-cest-construit)
8. [La détection, en détail](#la-détection-en-détail)
9. [Utilisation au quotidien](#utilisation-au-quotidien)
10. [Les réglages](#les-réglages)
11. [Les noms en .lan](#les-noms-en-lan)
12. [Sécurité](#sécurité)
13. [Si ça ne marche pas](#si-ça-ne-marche-pas)
14. [Désinstaller](#désinstaller)

## Ce que ça fait

- une page web avec l'image en direct et un bouton pour couper l'alarme
- détection des mouvements rapides et des mouvements lents
- détection des visages (un carré rouge apparaît autour)
- une photo et une ligne dans Supabase à chaque détection
- une notification sur tous les téléphones et PC abonnés, avec ntfy
- en option, des adresses faciles à retenir comme `http://camerachambre.lan`

## Les mots à connaître

Pas besoin de tout retenir, tu peux revenir ici quand un mot t'arrête.

**Terminal.** La fenêtre noire où on tape des commandes. Sur Ubuntu et Kali, `Ctrl+Alt+T` l'ouvre. Pour coller une commande, utilise `Ctrl+Shift+V` (et non `Ctrl+V`). Une commande se lance avec `Entrée`.

**Docker.** Un outil qui fait tourner des programmes dans des "boîtes" isolées appelées **conteneurs**. L'avantage : on n'installe rien à la main sur le PC, et on peut tout supprimer proprement. Une **image** est le modèle à partir duquel on crée un conteneur, et **Docker Compose** lance plusieurs conteneurs d'un coup à partir d'un fichier `docker-compose.yml`.

**Tailscale.** Un VPN, c'est-à-dire un réseau privé qui relie tes appareils entre eux, où qu'ils soient. Une fois Tailscale installé sur le PC et sur le téléphone, ils se voient comme s'ils étaient dans la même maison. Chaque appareil reçoit une adresse du type `100.x.y.z`.

**ntfy.** Un serveur de notifications. Le programme lui envoie un message sur un **topic** (un canal portant un nom), et tous les appareils abonnés à ce topic reçoivent l'alerte. L'application ntfy existe sur iPhone et Android.

**Supabase.** Une base de données en ligne. Elle garde l'historique des passages et les photos.

**DNS.** L'annuaire d'Internet : il traduit un nom (`camerachambre.lan`) en adresse IP.

**Reverse proxy.** Un aiguilleur : il reçoit les visites et les envoie vers le bon programme selon le nom demandé. Ici c'est Caddy.

**Fichier `.env`.** Un fichier de réglages avec tes mots de passe et tes clés. Il reste sur ton PC et ne doit jamais être publié.

## Ce qu'il te faut

- un PC sous Debian, Ubuntu ou Kali, allumé tant que tu veux surveiller (le script d'installation ne gère pas Windows ni macOS)
- une webcam branchée en USB
- une connexion Internet
- un téléphone
- deux comptes gratuits : Tailscale et Supabase (la création est expliquée juste après)
- environ 30 minutes

## Installation rapide

### Étape 1 : créer les deux comptes

**Tailscale.** Va sur tailscale.com, clique sur "Get started" et connecte-toi avec un compte Google, Microsoft, Apple ou GitHub. Retiens lequel : tu devras utiliser le même sur le téléphone.

**Supabase.** (Tu peux sauter cette partie si tu ne veux pas d'historique en ligne : les photos resteront dans le dossier `snapshots/`.)

1. Va sur supabase.com, clique sur "Start your project" et crée un compte.
2. Clique sur "New project". Donne un nom (par exemple `camchambre`), choisis un mot de passe pour la base (note-le dans un coin, on ne s'en sert pas ici) et une région proche de chez toi, par exemple en Europe.
3. Attends une minute ou deux que le projet se crée.
4. Dans le menu de gauche, ouvre **Project Settings**, puis **API Keys**. Note l'**URL du projet** (elle finit par `.supabase.co`) et crée ou révèle la **Secret key** (elle commence par `sb_secret_`). C'est elle qu'il faudra donner au script. Ne prends pas la "publishable", elle ne peut pas écrire dans la base.

### Étape 2 : télécharger le projet

Ouvre un terminal et tape :

```bash
sudo apt install -y git
git clone https://github.com/<ton-pseudo>/camchambre.git
cd camchambre
```

Remplace `<ton-pseudo>` par le nom du compte GitHub qui héberge le projet. Si tu as reçu le projet en fichier zip, dézippe-le et entre dans le dossier avec `cd`.

### Étape 3 : lancer le script

```bash
./install.sh
```

Si le terminal répond "Permission denied", donne le droit d'exécution aux scripts puis relance :

```bash
chmod +x install.sh lan/add-service.sh
./install.sh
```

Ne lance pas le script avec `sudo` devant : il te demandera ton mot de passe de session quand il en aura besoin.

Ce que fait le script, dans l'ordre :

1. **Docker.** S'il n'est pas déjà là, il télécharge le script d'installation officiel de Docker (get.docker.com) et l'exécute. Il démarre le service et ajoute ton utilisateur au groupe `docker`.
2. **Tailscale.** Si tu acceptes, il télécharge le script officiel (tailscale.com/install.sh) et l'exécute, puis te connecte. Un lien s'affiche : ouvre-le dans un navigateur, connecte-toi à ton compte Tailscale et reviens au terminal.
3. **Configuration.** Il te pose les questions du tableau ci-dessous et écrit le fichier `.env`, lisible uniquement par toi.
4. **Caméra et ntfy.** Il télécharge les images Docker, construit le programme de la caméra et lance les deux conteneurs `camchambre` et `ntfy`.
5. **Noms en .lan.** Si tu acceptes, il lance dnsmasq et Caddy et crée les adresses `camerachambre.lan` et `ntfy.lan`.

Les questions posées :

| Question | Quoi répondre |
|---|---|
| Continuer ? | `Entrée` pour oui |
| Installer et utiliser Tailscale ? | `Entrée` (oui). Dis non seulement si tu veux voir la caméra uniquement depuis ce PC |
| Adresse d'écoute | `Entrée` : il propose l'adresse Tailscale du PC |
| Numéro de la caméra | `0` dans la plupart des cas. Il affiche les caméras trouvées (`/dev/video0`, `/dev/video1`...) ; avec une seule webcam, essaie `0` |
| Nom d'utilisateur pour la page web | `Entrée` pour `admin`, ou ce que tu veux |
| Mot de passe | au moins 8 caractères, lettres et chiffres (les symboles `._@%+=:,!-` sont acceptés). Il te le fait taper deux fois et ne l'affiche pas |
| Enregistrer les passages dans Supabase ? | `Entrée` (oui) puis l'URL du projet et la Secret key. La saisie de la clé est masquée, c'est normal |
| Topic ntfy | `Entrée` : il propose un nom avec des caractères au hasard, difficile à deviner |
| Tu recevras les alertes sur un iPhone ? | `o` si c'est le cas (ça active un réglage qui aide les notifications à arriver vite sur iPhone), sinon `Entrée` |
| Installer les noms .lan ? | `Entrée` (oui) |

À la fin, le script affiche un résumé avec les adresses et les étapes qu'il ne peut pas faire à ta place. Les voici en détail.

### Étape 4 : les trois réglages manuels

**A. Supabase : créer la table (une seule fois).**
1. Affiche le fichier dans le terminal avec `cat supabase.sql` et copie tout son contenu (ou ouvre-le dans un éditeur).
2. Dans Supabase, ouvre **SQL Editor** dans le menu de gauche, puis **New query**.
3. Colle le contenu et clique sur **Run**. Tu dois voir "Success".

Ça crée la table `passages`, le bucket privé `snapshots` (le dossier des photos) et les droits d'écriture pour la clé secrète.

**B. Tailscale : dire que les noms en `.lan` se demandent à ton PC** (seulement si tu as installé les noms .lan).
1. Va sur login.tailscale.com, puis dans l'onglet **DNS**.
2. Vérifie que **MagicDNS** est activé.
3. Dans la section **Nameservers**, clique sur **Add nameserver**, puis **Custom**.
4. Saisis l'adresse Tailscale de ton PC (celle que le script a affichée, `100.x.y.z`).
5. Active l'option **Restrict to domain** (le libellé peut un peu changer) et écris `lan` comme domaine.
6. Enregistre.

Attention à ne pas mettre cette adresse dans la liste "Global nameservers" : tous les appareils enverraient alors toutes leurs requêtes à ton PC, qui ne sait répondre que pour `.lan`, et Internet cesserait de marcher chez eux. L'option "Restrict to domain" sert exactement à l'éviter.

**C. Le téléphone.**
1. Installe l'application **Tailscale** (App Store ou Play Store), connecte-toi avec le même compte que sur le PC et active l'interrupteur de connexion. Une clé ou un symbole VPN apparaît en haut de l'écran quand c'est actif.
2. Installe l'application **ntfy** (App Store, Play Store ou F-Droid) et autorise les notifications quand elle le demande.
3. Dans ntfy, appuie sur le **+**. Saisis le **nom du topic** donné par le script (par exemple `chambre-3fa9c2d1`). Active **Use another server** et saisis `http://100.x.y.z:8090` (l'adresse affichée par le script). Appuie sur **Subscribe**.
4. Sur iPhone, si tu es en mode Concentration ou Ne pas déranger (la petite lune), autorise ntfy dans les applications admises, sinon les notifications seront coupées.

Tous les appareils qui s'abonnent au même topic recevront les alertes : ajoute ton PC, un deuxième téléphone, etc.

## Vérifier que tout marche

Fais ces vérifications dans l'ordre. À chaque étape, ce qui est attendu est indiqué.

**1. Les conteneurs tournent.** Dans le dossier du projet :

```bash
docker compose ps
```

Tu dois voir deux lignes, `camchambre` et `ntfy`, avec `Up` dans la colonne du statut. Si Docker répond "permission denied", ajoute `sudo` devant (ou déconnecte-toi puis reconnecte-toi : l'ajout au groupe `docker` ne prend effet qu'à la prochaine session).

**2. La page de la caméra.** Ouvre `http://100.x.y.z:8085` dans un navigateur (avec ton adresse), identifiant et mot de passe choisis. Tu dois voir ta pièce en direct. Sous l'image, il est écrit "Camera OK". Sur le téléphone, la même adresse marche si Tailscale est actif. Si tu as installé les noms .lan et fait l'étape B, `http://camerachambre.lan` marche aussi.

**3. La notification.** Envoie un message de test (adapte l'adresse et le topic) :

```bash
curl -d "test" http://100.x.y.z:8090/ton-topic
```

Le message "test" doit apparaître dans ntfy sur le téléphone.

**4. La détection.** Attends 10 secondes sans bouger devant la caméra (elle se calibre), puis agite la main devant l'objectif. Sur la page web, "MOUVEMENT" s'affiche avec un carré vert autour de ce qui bouge. Quelques secondes plus tard, une alerte part sur le téléphone : "Quelqu'un est dans ta chambre".

**5. Supabase.** Dans Supabase, ouvre **Table Editor**, puis `passages` : une ligne par détection. Dans **Storage**, puis `snapshots` : les photos.

Si une étape échoue, va à [Si ça ne marche pas](#si-ça-ne-marche-pas).

## Installation à la main

Utile si le script a échoué ou si tu veux comprendre. Toutes les commandes se tapent dans un terminal.

### Installer Docker à la main

La méthode officielle, qui marche sur Debian, Ubuntu et Kali :

```bash
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh
```

La première commande télécharge le script d'installation dans le fichier `get-docker.sh`, la seconde l'exécute avec les droits administrateur (`sudo`). Quand c'est fini, vérifie :

```bash
docker --version
docker compose version
```

Chaque commande doit afficher un numéro de version. Ensuite, pour pouvoir utiliser Docker sans taper `sudo` à chaque fois :

```bash
sudo usermod -aG docker $USER
```

Puis déconnecte-toi de ta session et reconnecte-toi (ou redémarre) pour que ce soit pris en compte. Teste avec `docker run --rm hello-world` : un message de bienvenue doit s'afficher.

### Installer Tailscale à la main

```bash
curl -fsSL https://tailscale.com/install.sh -o tailscale-install.sh
sudo sh tailscale-install.sh
sudo tailscale up
```

La dernière commande affiche un lien. Ouvre-le dans un navigateur, connecte-toi à ton compte Tailscale et valide l'ajout de l'appareil. Vérifie ensuite l'adresse du PC :

```bash
tailscale ip -4
```

Elle commence par `100.`. Note-la, tu en auras besoin partout. Pour le téléphone, installe l'application Tailscale et connecte-toi avec le même compte.

### Installer ntfy à la main

Sur le PC, il n'y a rien à installer à la main : ntfy est un conteneur déjà décrit dans `docker-compose.yml` (image officielle `binwiederhier/ntfy`). Il démarre en même temps que la caméra, avec la commande de la section suivante. Il écoute sur le port 8090, et seulement sur l'adresse indiquée par `BIND_IP`.

Sur le téléphone, installe l'application ntfy et abonne-toi comme dans l'étape C de l'installation rapide.

### Lancer la caméra et ntfy à la main

1. Crée le fichier de réglages. Le plus simple est de copier le modèle :

```bash
cp .env.example .env
nano .env
```

`nano` est un petit éditeur de texte dans le terminal : modifie les lignes avec les flèches du clavier, enregistre avec `Ctrl+O` puis `Entrée`, quitte avec `Ctrl+X`. Remplis au minimum `BIND_IP` (ton adresse Tailscale), `NTFY_BASE_URL` (`http://` suivi de la même adresse et de `:8090`), `NTFY_TOPIC` (un nom difficile à deviner), `CAM_PASS` (ton mot de passe) et, si tu l'utilises, `SUPABASE_URL` et `SUPABASE_KEY`. Pour que le fichier ne soit lisible que par toi : `chmod 600 .env`.

2. Cherche le numéro de ta caméra :

```bash
ls /dev/video*
```

Si tu vois `/dev/video0`, laisse `CAM_INDEX=0`. Sinon mets le bon numéro dans `.env`.

3. Construis et lance :

```bash
docker compose up -d --build
```

`up` démarre les conteneurs, `-d` les laisse tourner en arrière-plan, `--build` construit l'image de la caméra. Le premier lancement télécharge Python et OpenCV : compte une à trois minutes. Vérifie avec `docker compose ps`.

### Installer Caddy et dnsmasq à la main (noms en .lan)

Tout est dans le dossier `lan/`.

1. Crée le fichier `lan/.env` avec ton adresse Tailscale :

```bash
cd lan
printf 'TS_IP=100.x.y.z\nDOMAIN=lan\n' > .env
cp Caddyfile.example Caddyfile
```

2. Lance dnsmasq (l'annuaire) et Caddy (l'aiguilleur) :

```bash
docker compose up -d --build
```

3. Fais l'étape B (Tailscale, console d'administration).

4. Ajoute les services, un par un, avec le script (voir [Les noms en .lan](#les-noms-en-lan)) :

```bash
./add-service.sh add camerachambre 8085
./add-service.sh add ntfy 8090
```

## Comment c'est construit

```
webcam ──► camchambre (Docker, Python + OpenCV) ──► Supabase (table + photos)
                │
                ├── page web (port 8085)
                └──► ntfy (Docker) ──► téléphones et PC abonnés au topic
```

Deux conteneurs pour la caméra : `camchambre` (le programme `app.py`) et `ntfy` (les notifications). Deux autres, dans `lan/`, pour les noms : `dns-lan` et `caddy`.

Les fichiers du projet :

| Fichier | À quoi il sert |
|---|---|
| `install.sh` | l'installation complète : Docker, Tailscale, questions, lancement |
| `app.py` | le programme : lit la webcam, détecte, enregistre, notifie, sert la page web |
| `Dockerfile`, `requirements.txt` | la recette pour construire l'image du programme |
| `docker-compose.yml` | lance `camchambre` et `ntfy` |
| `.env.example` | modèle du fichier de réglages (`.env` est créé par le script) |
| `supabase.sql` | à coller une fois dans Supabase pour créer la table et le bucket |
| `lan/docker-compose.yml` | lance `dns-lan` (dnsmasq) et `caddy` |
| `lan/dnsmasq/Dockerfile` | la recette de l'image dnsmasq |
| `lan/add-service.sh` | ajoute, retire ou liste les services servis par Caddy |
| `lan/Caddyfile.example` | modèle de la configuration de Caddy |
| `.gitignore` | liste des fichiers qui ne partent jamais sur GitHub |

## La détection, en détail

Le programme lit la webcam en continu (640x480). Pour chaque image, il fait plusieurs choses.

**Les mouvements rapides.** Un soustracteur de fond (MOG2, dans OpenCV) apprend à quoi ressemble la pièce quand rien ne bouge, et signale ce qui change vite.

**Les mouvements lents.** Le soustracteur de fond finit par oublier quelqu'un qui bouge très doucement. Le programme garde donc aussi une image de référence qui évolue lentement (une moyenne glissante) et la compare à l'image actuelle. Une personne qui avance au ralenti ressort quand même.

**Le tri.** Les deux résultats sont combinés. On garde les zones plus grandes que `MIN_AREA` pixels, et il faut du mouvement sur `CONFIRM_FRAMES` images de suite. Ça évite de se déclencher pour un pixel qui clignote.

**Les visages.** Dès qu'il y a du mouvement, un détecteur de visages d'OpenCV (cascade de Haar) en cherche un. Il ne trouve que les visages vus de face, à peu près. Quelqu'un qui entre de dos sera quand même détecté comme mouvement et enregistré, simplement sans la mention visage.

**Les photos et les notifications.**

- au maximum une photo toutes les `CAPTURE_COOLDOWN` secondes (10 par défaut)
- un visage déclenche sa propre photo, même si une photo de mouvement vient d'être prise : les deux marchent en parallèle
- la notification est limitée à une toutes les `COOLDOWN` secondes (60 par défaut), pour ne pas inonder le téléphone
- les 60 premières images après le démarrage servent à calibrer la caméra : rien n'est détecté pendant ces quelques secondes

Quelques limites constatées en testant. Un changement de lumière (un nuage, une lampe qu'on allume) peut déclencher une alerte. Quand quelqu'un sort de la pièce, l'image de référence met quelques secondes à l'oublier, donc il peut y avoir une ou deux photos de plus après son départ. Les noms de fichiers des photos utilisent l'heure UTC (une heure de moins qu'en France en hiver) ; dans Supabase, la date est enregistrée correctement.

## Utilisation au quotidien

Il n'y a rien à faire : le programme tourne tout seul et redémarre avec le PC.

- **La page web.** `http://100.x.y.z:8085`. Elle montre l'image en direct, l'état (caméra OK, mouvement, visage), la dernière alerte et un bouton pour activer ou couper l'alarme. La page `/snapshots` liste les dernières photos.
- **L'historique.** Dans Supabase : **Table Editor**, `passages` pour les lignes, **Storage**, `snapshots` pour les photos.
- **La notification.** Elle dit "Quelqu'un est dans ta chambre - vérifie l'image sur Supabase". Appuyer dessus ouvre Supabase.

Commandes utiles, dans le dossier du projet :

```bash
docker compose ps                                  # les conteneurs tournent-ils ?
docker logs --since 5m camchambre                  # ce qui s'est passé ces 5 dernières minutes
docker compose up -d --force-recreate camchambre   # relancer après avoir modifié .env
docker compose down                                # tout arrêter
docker compose up -d                               # tout redémarrer
```

## Les réglages

Tout se règle dans le fichier `.env`. Après chaque modification, relance avec `docker compose up -d --force-recreate camchambre`.

| Variable | Ce que ça change | Valeur par défaut |
|---|---|---|
| `BIND_IP` | adresse sur laquelle les ports sont ouverts | `127.0.0.1` |
| `CAM_INDEX` | numéro de la caméra (`/dev/videoN`) | `0` |
| `CAM_USER`, `CAM_PASS` | accès à la page web, mot de passe obligatoire (8 caractères minimum) | `admin`, aucun |
| `MIN_AREA` | sensibilité, plus petit = plus sensible | `1200` |
| `CONFIRM_FRAMES` | images de suite avec du mouvement avant de déclencher | `2` |
| `CAPTURE_COOLDOWN` | secondes entre deux photos | `10` |
| `COOLDOWN` | secondes entre deux notifications | `60` |
| `SUPABASE_URL`, `SUPABASE_KEY` | projet et clé secrète, vide = pas de Supabase | vide |
| `NTFY_TOPIC` | nom du canal des alertes | tiré au hasard |
| `NTFY_BASE_URL` | adresse du serveur ntfy, la même que dans l'application du téléphone | `http://<BIND_IP>:8090` |
| `NTFY_UPSTREAM_BASE_URL` | `https://ntfy.sh` pour aider les notifications iPhone, vide sinon | vide |

Trop d'alertes : monte `MIN_AREA` (2000 par exemple). Des mouvements ratés : baisse-le (800).

Sur iPhone, les notifications d'un serveur ntfy perso arrivent parfois en retard. Le réglage `NTFY_UPSTREAM_BASE_URL=https://ntfy.sh` règle ça : le serveur envoie seulement un signal de réveil à ntfy.sh, le contenu du message reste chez toi. Dans ce cas, l'adresse du serveur dans l'application doit être exactement celle de `NTFY_BASE_URL`.

## Les noms en .lan

Taper `http://100.x.y.z:8085` à chaque fois n'est pas pratique. Avec deux petits programmes, on peut taper `http://camerachambre.lan`. Ça reste privé (seuls les appareils connectés à Tailscale y accèdent) et ça ne coûte rien. Ça marche pour la caméra, pour ntfy, et pour n'importe quel autre service du PC.

### Les trois pièces

**Tailscale** relie le PC et le téléphone. Il donne aussi un nom à chaque machine (MagicDNS), mais c'est le nom de la machine, pas celui d'un service.

**dnsmasq** (conteneur `dns-lan`) est l'annuaire. Il n'a qu'une règle : tout nom qui finit par `.lan` renvoie vers l'adresse Tailscale du PC. Donc `camerachambre.lan`, `ntfy.lan` et tout ce qu'on inventera plus tard pointent vers le PC. Il tourne en mode `network_mode: host` et n'écoute que sur l'adresse Tailscale.

**Caddy** (conteneur `caddy`) est l'aiguilleur. Le DNS donne l'adresse du PC mais pas le port. Caddy reçoit les visites sur le port 80 (celui qu'on ne tape jamais) et regarde quel nom a été demandé : `camerachambre.lan` part vers le port 8085, `ntfy.lan` vers le 8090.

### Ce qui se passe quand on tape `http://camerachambre.lan`

1. Le téléphone demande à Tailscale l'adresse de `camerachambre.lan`.
2. Tailscale envoie la question à dnsmasq (c'est la règle "Restrict to domain" de l'étape B), qui répond avec l'adresse Tailscale du PC.
3. Le téléphone se connecte au PC sur le port 80, à travers le VPN.
4. Caddy lit le nom demandé et renvoie vers le port 8085.
5. La page de la caméra s'affiche.

### Ajouter un service avec le script

Pour chaque nouveau service, il faut un bloc dans la configuration de Caddy. Le script `lan/add-service.sh` le fait à ta place :

```bash
cd lan
./add-service.sh add camerachambre 8085        # http://camerachambre.lan
./add-service.sh add ntfy 8090                 # http://ntfy.lan
./add-service.sh add openwebui 3000 127.0.0.1  # un service qui écoute en local
./add-service.sh list                          # voir ce qui est configuré
./add-service.sh remove ntfy                   # retirer un service
```

La forme est `add <nom> <port> [hôte]`. Sans hôte, il vise l'adresse Tailscale du PC. Pour un service qui tourne sur un autre PC, installe Tailscale dessus et donne son adresse Tailscale en troisième argument.

À chaque ajout, le script vérifie le nom et le port (et refuse un nom déjà présent), sauvegarde la configuration dans `Caddyfile.bak`, ajoute le bloc ci-dessous, redémarre Caddy et interroge Caddy pour afficher sa réponse.

```
http://camerachambre.lan {
    bind 100.x.y.z
    reverse_proxy 100.x.y.z:8085
}
```

La réponse attendue est un `200` ou un `302`. Un `502 Bad Gateway` veut dire que Caddy marche mais que le service derrière ne répond pas sur cette adresse. Si ta configuration de Caddy est ailleurs, indique son chemin : `CADDYFILE=~/caddy/Caddyfile ./add-service.sh add camerachambre 8085`.

Chaque bloc a un `bind` sur l'adresse Tailscale : Caddy n'écoute que là, donc rien n'est visible sur le réseau de la maison ni sur Internet.

## Sécurité

- `.env`, `snapshots/` et `ntfy-cache/` sont dans `.gitignore` et ne partent jamais sur GitHub. Lance `git status` avant ton premier commit pour vérifier.
- Le conteneur de la caméra refuse de démarrer sans mot de passe correct.
- Les ports ne s'ouvrent que sur `BIND_IP`, qui vaut `127.0.0.1` tant que tu n'as pas choisi autre chose. Évite `0.0.0.0`.
- Si la clé secrète Supabase fuite (message, capture d'écran), supprime-la dans Supabase et crées-en une nouvelle.
- Les photos sont dans un bucket Supabase privé.
- Le topic ntfy n'a pas de mot de passe : prends un nom difficile à deviner (le script en propose un avec des caractères au hasard) et garde le serveur accessible seulement via Tailscale.

### Filmer chez soi

N'installe la caméra que dans ton espace privé. Si d'autres personnes peuvent être filmées (famille, colocataires, invités), préviens-les. Enregistrer quelqu'un à son insu est encadré par la loi en France et en Europe.

## Si ça ne marche pas

| Ce qu'on voit | Ce qu'il faut regarder |
|---|---|
| `Permission denied` en lançant `./install.sh` | `chmod +x install.sh lan/add-service.sh` |
| `permission denied` avec `docker` | ajoute `sudo` devant, ou déconnecte-toi puis reconnecte-toi (groupe `docker`) |
| le script Docker ou Tailscale ne se télécharge pas | vérifie la connexion Internet, puis suis la partie "Installation à la main" |
| "CAMERA HS" sur la page | `ls /dev/video*`, puis change `CAM_INDEX` dans `.env` |
| `docker compose` dit que `.env` n'existe pas | lance `./install.sh` d'abord (ou copie `.env.example`) |
| le conteneur `camchambre` redémarre en boucle | `docker logs camchambre` : souvent un mot de passe manquant ou trop court |
| la page ne s'ouvre pas sur le téléphone | Tailscale doit être actif sur le téléphone, et l'adresse doit être celle du PC (`100.x.y.z`) |
| `permission denied for table passages` | relance `supabase.sql` en entier dans Supabase, les droits y sont |
| `Bucket not found` ou `table not found` | le SQL n'a pas été lancé dans le bon projet Supabase |
| aucune notification | test avec `curl -d "test" http://100.x.y.z:8090/ton-topic` ; vérifie le topic, l'adresse du serveur dans ntfy, et que Tailscale est actif |
| notification seulement quand on ouvre ntfy (iPhone) | mode Concentration, réglages de notifications de ntfy, option `NTFY_UPSTREAM_BASE_URL` |
| `camerachambre.lan` ne s'ouvre pas | étape B faite ? Tailscale actif sur le téléphone ? Teste depuis le PC : `curl -I http://camerachambre.lan` |
| erreur `502` avec les noms .lan | le service derrière ne répond pas sur le port donné |
| Caddy ne démarre pas | `docker logs caddy` : le port 80 de l'adresse Tailscale est peut-être déjà pris par un autre programme |
| trop d'alertes | monte `MIN_AREA` (2000) |
| mouvements manqués | baisse `MIN_AREA` (800) |

## Désinstaller

Dans le dossier du projet :

```bash
docker compose down            # arrête et supprime les conteneurs camchambre et ntfy
cd lan && docker compose down  # arrête dnsmasq et Caddy (si tu les avais installés)
```

Pour tout effacer, supprime ensuite le dossier du projet (attention : ça supprime aussi les photos de `snapshots/` et ton `.env`). Pour déconnecter le PC de Tailscale : `sudo tailscale down`. Les comptes Tailscale et Supabase se suppriment depuis leurs sites.

## Licence

MIT, voir le fichier `LICENSE`.
