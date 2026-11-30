#!/usr/bin/env bash
# Prepare le dossier lan/ : ecrit .env et un Caddyfile vide.
set -euo pipefail
cd "$(dirname "$0")"

if [ -f .env ]; then
  read -r -p "lan/.env existe deja, l'ecraser ? [o/N] : " r
  [[ "${r:-n}" =~ ^[OoYy] ]] || { echo "Rien change."; exit 0; }
fi

DEF_IP="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
read -r -p "IP Tailscale de cette machine [${DEF_IP:-aucune detectee}] : " TS_IP
TS_IP="${TS_IP:-$DEF_IP}"
[[ "$TS_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "IP invalide."; exit 1; }

read -r -p "Suffixe des noms [lan] : " DOMAIN
DOMAIN="${DOMAIN:-lan}"
[[ "$DOMAIN" =~ ^[a-z0-9]+$ ]] || { echo "Suffixe invalide (lettres minuscules et chiffres)."; exit 1; }

umask 077
printf 'TS_IP=%s\nDOMAIN=%s\n' "$TS_IP" "$DOMAIN" > .env
[ -f Caddyfile ] || cp Caddyfile.example Caddyfile

echo
echo "Fichiers crees. Suite :"
echo "  cd lan && docker compose up -d --build"
echo "  puis, dans la console Tailscale : DNS > Add nameserver > Custom > $TS_IP,"
echo "  avec 'Restrict to domain' = $DOMAIN (voir le README)"
echo "  et enfin : ./add-service.sh add camerachambre 8085"
