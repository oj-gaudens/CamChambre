#!/usr/bin/env bash
# Ajoute, retire ou liste les services servis par Caddy sous un nom en .lan.
#
#   ./add-service.sh add nom port [hote]     ex : ./add-service.sh add camerachambre 8085
#   ./add-service.sh remove nom
#   ./add-service.sh list
#
# Variables utiles : CADDYFILE (chemin du Caddyfile), DOMAIN (lan), TS_IP,
# CADDY_CONTAINER (caddy), DOCKER_CMD (docker, ou "sudo docker").
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CADDYFILE="${CADDYFILE:-$HERE/Caddyfile}"
DOMAIN="${DOMAIN:-lan}"
CONTAINER="${CADDY_CONTAINER:-caddy}"
DOCKER_CMD="${DOCKER_CMD:-docker}"
TS_IP="${TS_IP:-$(tailscale ip -4 2>/dev/null | head -n1 || true)}"

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
}

check_name() {
  [[ "$1" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || { echo "Nom invalide : '$1' (minuscules, chiffres et tirets)."; exit 1; }
}

need_caddyfile() {
  [ -f "$CADDYFILE" ] || { echo "Caddyfile introuvable : $CADDYFILE"; echo "Indique son chemin : CADDYFILE=~/caddy/Caddyfile $0 ..."; exit 1; }
}

has_block() {
  grep -qE "^http://$1\.$DOMAIN[[:space:]]*\{" "$CADDYFILE"
}

reload_caddy() {
  if $DOCKER_CMD ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTAINER"; then
    $DOCKER_CMD restart "$CONTAINER" >/dev/null
    echo "Caddy redemarre."
    return 0
  fi
  echo "Conteneur '$CONTAINER' introuvable : redemarre Caddy toi-meme ($DOCKER_CMD restart $CONTAINER)."
  return 1
}

check_service() {
  # on interroge Caddy directement avec le bon nom, sans passer par le DNS
  local name="$1" out
  sleep 1
  if out="$(curl -sI --max-time 5 -H "Host: $name.$DOMAIN" "http://$TS_IP/" 2>/dev/null | head -n1)" && [ -n "$out" ]; then
    echo "Reponse : $out"
    case "$out" in
      *" 502"*) echo "502 = Caddy marche mais le service ne repond pas a l'adresse indiquee." ;;
    esac
  else
    echo "Caddy ne repond pas sur $TS_IP:80 (verifie 'docker logs $CONTAINER')."
  fi
}

cmd_add() {
  [ $# -ge 2 ] || usage
  local name="$1" port="$2" host="${3:-$TS_IP}"
  check_name "$name"
  [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || { echo "Port invalide : $port"; exit 1; }
  [ -n "$TS_IP" ] || { echo "IP Tailscale introuvable. Lance : TS_IP=100.x.y.z $0 add $name $port"; exit 1; }
  need_caddyfile
  if has_block "$name"; then echo "$name.$DOMAIN existe deja dans le Caddyfile."; exit 1; fi

  cp "$CADDYFILE" "$CADDYFILE.bak"
  printf '\nhttp://%s.%s {\n    bind %s\n    reverse_proxy %s:%s\n}\n' "$name" "$DOMAIN" "$TS_IP" "$host" "$port" >> "$CADDYFILE"
  echo "Ajoute : http://$name.$DOMAIN -> $host:$port"
  reload_caddy && check_service "$name" || true
}

cmd_remove() {
  [ $# -eq 1 ] || usage
  local name="$1" tmp
  check_name "$name"
  need_caddyfile
  has_block "$name" || { echo "$name.$DOMAIN n'est pas dans le Caddyfile."; exit 1; }
  cp "$CADDYFILE" "$CADDYFILE.bak"
  tmp="$(mktemp)"
  awk -v start="http://$name.$DOMAIN" '
    index($0, start) == 1 && $0 ~ /\{[[:space:]]*$/ { skip = 1; next }
    skip && /^\}/ { skip = 0; next }
    !skip { print }
  ' "$CADDYFILE" > "$tmp"
  cat "$tmp" > "$CADDYFILE"   # on garde le meme fichier (utile avec un montage Docker)
  rm -f "$tmp"
  echo "Retire : $name.$DOMAIN"
  reload_caddy || true
}

cmd_list() {
  need_caddyfile
  awk '
    /^http:\/\// { site = $1; sub(/^http:\/\//, "", site) }
    /reverse_proxy/ && site != "" { printf "%-28s -> %s\n", site, $2; site = "" }
  ' "$CADDYFILE"
}

case "${1:-}" in
  add)    shift; cmd_add "$@" ;;
  remove) shift; cmd_remove "$@" ;;
  list)   cmd_list ;;
  *)      usage ;;
esac
