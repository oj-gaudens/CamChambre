#!/usr/bin/env bash
# Assistant de configuration : pose les questions et ecrit le fichier .env
set -euo pipefail
cd "$(dirname "$0")"

ask() {            # ask VAR "question" [defaut] [secret]  -> valeur obligatoire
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
ask_opt() {        # ask_opt VAR "question"  -> peut rester vide
  local var="$1" q="$2" val=""
  read -r -p "$q (Entree pour passer) : " val
  printf -v "$var" '%s' "$val"
}
yesno() {          # yesno "question" o|n  -> 0 si oui
  local q="$1" def="$2" r hint
  if [ "$def" = "o" ]; then hint="O/n"; else hint="o/N"; fi
  read -r -p "$q [$hint] : " r
  r="${r:-$def}"
  [[ "$r" =~ ^[OoYy] ]]
}

echo "=== CamChambre : configuration ==="
if [ -f .env ]; then
  yesno "Un fichier .env existe deja. L'ecraser ?" n || { echo "Annule, .env conserve."; exit 0; }
fi

# --- Reseau
DEF_IP="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
DEF_IP="${DEF_IP:-127.0.0.1}"
echo
echo "Adresse d'ecoute : l'IP Tailscale (100.x.x.x) rend la camera accessible uniquement via ton VPN."
echo "127.0.0.1 = accessible seulement depuis cette machine."
ask BIND_IP "IP d'ecoute" "$DEF_IP"

# --- Camera
echo
echo "Cameras detectees : $(ls /dev/video* 2>/dev/null | tr '\n' ' ' || true)"
ask CAM_INDEX "Numero de la camera (0 pour /dev/video0)" "0"
[ -e "/dev/video$CAM_INDEX" ] || echo "  ! /dev/video$CAM_INDEX n'existe pas (verifie avec : ls /dev/video*)"

# --- Acces web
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

# --- Supabase
SUPABASE_URL=""; SUPABASE_KEY=""
echo
if yesno "Enregistrer les passages dans Supabase ?" o; then
  echo "Supabase > Project Settings > API : URL du projet et Secret key (sb_secret_...)."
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

# --- ntfy
echo
RAND="$(head -c4 /dev/urandom | od -An -tx1 | tr -d ' \n')"
echo "Le topic ntfy n'a pas de mot de passe : choisis un nom difficile a deviner."
ask NTFY_TOPIC "Topic ntfy" "chambre-$RAND"
NTFY_UPSTREAM_BASE_URL=""
if yesno "iPhone : utiliser ntfy.sh pour reveiller l'app (notifications instantanees) ?" n; then
  NTFY_UPSTREAM_BASE_URL="https://ntfy.sh"
fi

# --- Telegram (optionnel)
echo
TELEGRAM_TOKEN=""; TELEGRAM_CHAT_IDS=""
if yesno "Ajouter des alertes Telegram ?" n; then
  ask TELEGRAM_TOKEN "Token du bot (BotFather)" "" secret
  ask TELEGRAM_CHAT_IDS "Chat id(s), separes par des virgules"
fi

# --- Ecriture du .env
umask 077
{
  echo "# Genere par setup.sh - NE JAMAIS COMMIT"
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
  echo "TELEGRAM_TOKEN=$TELEGRAM_TOKEN"
  echo "TELEGRAM_CHAT_IDS=$TELEGRAM_CHAT_IDS"
} > .env
chmod 600 .env

echo
echo "OK : .env cree (lisible uniquement par toi)."
echo "Suite :"
echo "  docker compose up -d --build"
echo "  Page web : http://$BIND_IP:8085   |   ntfy : http://$BIND_IP:8090 (topic : $NTFY_TOPIC)"
