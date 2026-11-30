#!/usr/bin/env bash
# Installation complete de CamChambre sur Debian / Ubuntu / Kali :
# Docker, Tailscale, ntfy, dnsmasq et Caddy (noms .lan), puis les conteneurs de la camera.
# Lance-le sans sudo : il te demandera ton mot de passe quand il en aura besoin.
set -euo pipefail
cd "$(dirname "$0")"

step() { echo; echo "=== $* ==="; }
ok()   { echo "  [ok] $*"; }
warn() { echo "  [!] $*"; }
die()  { echo "  [erreur] $*" >&2; exit 1; }

ask() {            # ask VAR "question" [defaut] [secret]
  local var="$1" q="$2" def="${3:-}" mode="${4:-}" val="" txt
  while true; do
    if [ -n "$def" ]; then txt="$q [$def] : "; else txt="$q : "; fi
    if [ "$mode" = "secret" ]; then read -rs -p "$txt" val; echo; else read -r -p "$txt" val; fi
    val="${val:-$def}"
    [ -n "$val" ] && break
    echo "  -> valeur obligatoire."
  done
  printf -v "$var" '%s' "$val"
}
yesno() {          # yesno "question" o|n  -> code 0 si la reponse est oui
  local q="$1" def="$2" r hint
  if [ "$def" = "o" ]; then hint="O/n"; else hint="o/N"; fi
  read -r -p "$q [$hint] : " r
  r="${r:-$def}"
  [[ "$r" =~ ^[OoYy] ]]
}

# ---------------------------------------------------------------- 0. Depart
echo "CamChambre : installation"
echo
echo "Ce script va, dans l'ordre :"
echo "  1. installer Docker (si besoin)"
echo "  2. installer Tailscale (si tu le souhaites) et te connecter"
echo "  3. te poser quelques questions et ecrire le fichier .env"
echo "  4. telecharger et lancer la camera et ntfy (les notifications)"
echo "  5. installer dnsmasq et Caddy pour les noms en .lan (si tu le souhaites)"
echo
yesno "Continuer ?" o || exit 0

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
  warn "Tu es en root : ca marche, mais le dossier du projet appartiendra a root."
else
  command -v sudo >/dev/null 2>&1 || die "sudo est necessaire (ou lance ce script en root)."
  SUDO="sudo"
fi

[ -r /etc/os-release ] || die "Systeme non reconnu (/etc/os-release introuvable)."
# shellcheck disable=SC1091
. /etc/os-release
case " ${ID:-} ${ID_LIKE:-} " in
  *debian*|*ubuntu*|*kali*) ok "Systeme : ${PRETTY_NAME:-$ID}" ;;
  *) die "Ce script gere Debian, Ubuntu et Kali. Sur une autre distribution, suis l'installation manuelle du README." ;;
esac

# ---------------------------------------------------------------- 1. Docker
step "1/5  Docker"
$SUDO apt-get update -qq || warn "apt-get update a signale une erreur, on continue."
$SUDO apt-get install -y -qq curl ca-certificates >/dev/null

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  ok "Docker est deja installe ($(docker --version))"
else
  echo "  Telechargement du script d'installation officiel de Docker (get.docker.com)..."
  curl -fsSL https://get.docker.com -o /tmp/get-docker.sh || die "Impossible de telecharger get.docker.com (internet ?)."
  $SUDO sh /tmp/get-docker.sh || die "L'installation de Docker a echoue. Regarde la partie 'Installer Docker a la main' du README."
  rm -f /tmp/get-docker.sh
  command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1 || die "Docker ou Docker Compose est toujours absent apres l'installation."
  ok "Docker installe"
fi
$SUDO systemctl enable --now docker >/dev/null 2>&1 || true

DOCKER="docker"
if ! docker info >/dev/null 2>&1; then
  DOCKER="$SUDO docker"
  if [ -n "$SUDO" ] && ! id -nG | grep -qw docker; then
    $SUDO usermod -aG docker "$USER" && ok "Ton utilisateur est ajoute au groupe docker (effectif a ta prochaine connexion)."
  fi
  warn "Pour cette installation, les commandes Docker passent par sudo."
fi
$DOCKER info >/dev/null 2>&1 || die "Le service Docker ne repond pas (sudo systemctl status docker)."

# ------------------------------------------------------------- 2. Tailscale
step "2/5  Tailscale"
echo "Tailscale cree un reseau prive entre ton PC et ton telephone, ce qui permet de voir la"
echo "camera de partout sans ouvrir de port sur ta box. Sans lui, la camera ne sera visible"
echo "que depuis ce PC."
USE_TS=0; TS_IP=""
if yesno "Installer et utiliser Tailscale ?" o; then
  USE_TS=1
  if command -v tailscale >/dev/null 2>&1; then
    ok "Tailscale est deja installe"
  else
    echo "  Telechargement du script d'installation officiel (tailscale.com/install.sh)..."
    curl -fsSL https://tailscale.com/install.sh -o /tmp/ts-install.sh || die "Impossible de telecharger tailscale.com/install.sh (internet ?)."
    $SUDO sh /tmp/ts-install.sh || die "L'installation de Tailscale a echoue. Regarde la partie 'Installer Tailscale a la main' du README."
    rm -f /tmp/ts-install.sh
    command -v tailscale >/dev/null 2>&1 || die "Tailscale est toujours absent apres l'installation."
    ok "Tailscale installe"
  fi
  $SUDO systemctl enable --now tailscaled >/dev/null 2>&1 || true

  TS_IP="$($SUDO tailscale ip -4 2>/dev/null | head -n1 || true)"
  if [ -z "$TS_IP" ]; then
    echo
    echo "  Connexion a ton compte Tailscale. Un lien va s'afficher : ouvre-le dans un navigateur"
    echo "  (sur ce PC ou sur ton telephone), connecte-toi, puis reviens ici."
    $SUDO tailscale up
    TS_IP="$($SUDO tailscale ip -4 2>/dev/null | head -n1 || true)"
  fi
  [ -n "$TS_IP" ] || die "Pas d'adresse Tailscale. Verifie la connexion avec : sudo tailscale up"
  ok "Adresse Tailscale de ce PC : $TS_IP"
else
  warn "Sans Tailscale, la camera ne sera accessible que depuis ce PC (127.0.0.1)."
fi

# ------------------------------------------------------ 3. Configuration .env
step "3/5  Configuration"
KEEP_ENV=0
if [ -f .env ]; then
  if yesno "Un fichier .env existe deja. Le garder tel quel ?" o; then KEEP_ENV=1; fi
fi

if [ "$KEEP_ENV" -eq 1 ]; then
  BIND_IP="$(grep '^BIND_IP=' .env | cut -d= -f2-)"
  ok ".env conserve (BIND_IP=$BIND_IP)"
else
  DEF_IP="${TS_IP:-127.0.0.1}"
  echo "Adresse d'ecoute : 127.0.0.1 = seulement ce PC, l'IP Tailscale = ce PC et tes appareils Tailscale."
  ask BIND_IP "Adresse d'ecoute" "$DEF_IP"

  echo
  echo "Cameras detectees : $(ls /dev/video* 2>/dev/null | tr '\n' ' ' || true)"
  ask CAM_INDEX "Numero de la camera (0 pour /dev/video0)" "0"
  [ -e "/dev/video$CAM_INDEX" ] || warn "/dev/video$CAM_INDEX n'existe pas (verifie avec : ls /dev/video*)"

  echo
  ask CAM_USER "Nom d'utilisateur pour la page web" "admin"
  while true; do
    ask CAM_PASS "Mot de passe (8 caracteres minimum, lettres/chiffres/._@%+=:,!-)" "" secret
    ask CAM_PASS2 "Confirme le mot de passe" "" secret
    if [ "$CAM_PASS" != "$CAM_PASS2" ]; then echo "  -> les deux mots de passe different."; continue; fi
    if ! [[ "$CAM_PASS" =~ ^[A-Za-z0-9._@%+=:,!-]{8,}$ ]]; then echo "  -> trop court ou caracteres non autorises."; continue; fi
    case "${CAM_PASS,,}" in changeme|password|motdepasse|azerty123|12345678) echo "  -> mot de passe trop previsible."; continue;; esac
    break
  done

  SUPABASE_URL=""; SUPABASE_KEY=""
  echo
  if yesno "Enregistrer les passages dans Supabase ?" o; then
    echo "Supabase > Project Settings > API : l'URL du projet et la Secret key (sb_secret_...)."
    while true; do
      ask SUPABASE_URL "URL du projet (https://xxxx.supabase.co)"
      [[ "$SUPABASE_URL" =~ ^https://[a-z0-9]+\.supabase\.co/?$ ]] && break
      echo "  -> format attendu : https://xxxx.supabase.co"
    done
    SUPABASE_URL="${SUPABASE_URL%/}"
    while true; do
      ask SUPABASE_KEY "Secret key (saisie masquee)" "" secret
      if [[ "$SUPABASE_KEY" == sb_publishable_* ]]; then echo "  -> c'est la cle publique, elle ne peut pas ecrire. Il faut la Secret key."; continue; fi
      [[ "$SUPABASE_KEY" =~ ^(sb_secret_|eyJ) ]] && break
      echo "  -> la cle doit commencer par sb_secret_ (ou eyJ pour l'ancienne service_role)."
    done
  fi

  echo
  RAND="$(head -c4 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  echo "Le topic ntfy est le 'canal' des alertes. Il n'a pas de mot de passe : garde un nom difficile a deviner."
  ask NTFY_TOPIC "Topic ntfy" "chambre-$RAND"
  NTFY_UPSTREAM_BASE_URL=""
  if yesno "Tu recevras les alertes sur un iPhone ?" n; then
    NTFY_UPSTREAM_BASE_URL="https://ntfy.sh"
  fi

  umask 077
  {
    echo "# Genere par install.sh - NE JAMAIS COMMIT"
    echo "BIND_IP=$BIND_IP"
    echo "NTFY_BASE_URL=http://$BIND_IP:8090"
    echo "NTFY_TOPIC=$NTFY_TOPIC"
    echo "NTFY_UPSTREAM_BASE_URL=$NTFY_UPSTREAM_BASE_URL"
    echo "CAM_INDEX=$CAM_INDEX"
    echo "CAM_USER=$CAM_USER"
    echo "CAM_PASS=$CAM_PASS"
    echo "MIN_AREA=1200"
    echo "CONFIRM_FRAMES=2"
    echo "CAPTURE_COOLDOWN=10"
    echo "COOLDOWN=60"
    echo "SUPABASE_URL=$SUPABASE_URL"
    echo "SUPABASE_KEY=$SUPABASE_KEY"
    echo "SUPABASE_TABLE=passages"
    echo "SUPABASE_BUCKET=snapshots"
  } > .env
  chmod 600 .env
  ok ".env cree (lisible uniquement par toi)"
fi
NTFY_TOPIC="$(grep '^NTFY_TOPIC=' .env | cut -d= -f2-)"
WITH_SUPABASE=0; grep -q '^SUPABASE_URL=https' .env && WITH_SUPABASE=1

# ------------------------------------------------- 4. Camera + ntfy (Docker)
step "4/5  Camera et ntfy"
echo "  Telechargement des images et construction (1 a 3 minutes la premiere fois)..."
$DOCKER compose up -d --build
sleep 3
for c in camchambre ntfy; do
  if $DOCKER ps --format '{{.Names}}' | grep -qx "$c"; then ok "conteneur $c lance"; else warn "conteneur $c absent : $DOCKER logs $c"; fi
done

# ------------------------------------------------ 5. Noms .lan (dnsmasq + Caddy)
step "5/5  Noms en .lan (facultatif)"
LAN_DONE=0
if [ "$USE_TS" -eq 1 ]; then
  echo "Avec dnsmasq et Caddy, tu pourras taper http://camerachambre.lan au lieu de $TS_IP:8085."
  if yesno "Installer les noms .lan ?" o; then
    umask 077
    printf 'TS_IP=%s\nDOMAIN=lan\n' "$TS_IP" > lan/.env
    [ -f lan/Caddyfile ] || cp lan/Caddyfile.example lan/Caddyfile
    echo "  Telechargement et lancement de dnsmasq et Caddy..."
    ( cd lan && $DOCKER compose up -d --build )
    sleep 2
    for s in "camerachambre 8085" "ntfy 8090"; do
      set -- $s
      DOCKER_CMD="$DOCKER" TS_IP="$TS_IP" ./lan/add-service.sh add "$1" "$2" || warn "$1.lan : deja present ou erreur (voir le message ci-dessus)."
    done
    LAN_DONE=1
  fi
else
  warn "Etape ignoree (elle demande Tailscale)."
fi

# ---------------------------------------------------------------- Fin
IP_SHOWN="${BIND_IP:-127.0.0.1}"
echo
echo "=============================================================="
echo " Installation terminee."
echo "=============================================================="
echo " Page de la camera : http://$IP_SHOWN:8085"
echo " Serveur ntfy      : http://$IP_SHOWN:8090   (topic : $NTFY_TOPIC)"
[ "$LAN_DONE" -eq 1 ] && echo " Noms .lan         : http://camerachambre.lan  et  http://ntfy.lan (apres l'etape Tailscale ci-dessous)"
echo
echo "Il reste quelques etapes que le script ne peut pas faire a ta place :"
n=1
if [ "$WITH_SUPABASE" -eq 1 ]; then
  echo " $n. Supabase : ouvre SQL Editor > New query, colle le contenu du fichier supabase.sql, clique sur Run."
  n=$((n+1))
fi
if [ "$LAN_DONE" -eq 1 ]; then
  echo " $n. Tailscale (login.tailscale.com > DNS) : verifie que MagicDNS est active, puis Nameservers >"
  echo "    Add nameserver > Custom : $TS_IP, active 'Restrict to domain' et ecris : lan"
  n=$((n+1))
fi
echo " $n. Telephone : installe Tailscale (meme compte) et l'application ntfy. Dans ntfy : +, topic"
echo "    $NTFY_TOPIC, 'Use another server' = http://$IP_SHOWN:8090, Subscribe."
echo
echo "Test des notifications :  curl -d \"test\" http://$IP_SHOWN:8090/$NTFY_TOPIC"
echo "Voir les erreurs :        $DOCKER logs --since 5m camchambre"
if [ "$DOCKER" != "docker" ] && [ -n "$SUDO" ]; then
  echo "Note : reconnecte-toi a ta session pour utiliser docker sans sudo."
fi
