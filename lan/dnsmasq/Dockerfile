FROM alpine:3.20
RUN apk add --no-cache dnsmasq
# TS_IP = IP Tailscale de la machine, DOMAIN = suffixe (lan par defaut)
CMD ["sh", "-c", "exec dnsmasq -k --listen-address=$TS_IP --bind-interfaces --no-resolv --no-hosts --address=/$DOMAIN/$TS_IP --log-queries --log-facility=-"]
