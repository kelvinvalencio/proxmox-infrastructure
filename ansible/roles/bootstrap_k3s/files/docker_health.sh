#!/usr/bin/env bash
echo "## containers"
docker ps -a --format '{{.Names}}' | sort | while read -r c; do
  docker inspect -f '{{.Name}} {{.State.Status}} restarts={{.RestartCount}} started={{.State.StartedAt}}' "$c"
done
echo "## networks"
docker network ls --format '{{.Name}} {{.Driver}}' | sort
echo "## published ports"
docker ps --format '{{.Names}} {{.Ports}}' | sort
echo "## health"
for u in "$@"; do printf '%s %s\n' "$u" "$(curl -s -m 3 -o /dev/null -w '%{http_code}' "$u")"; done
echo "## iptables"
echo "DOCKER chains: $(iptables-save | grep -cE '^:DOCKER')"
echo "DOCKER DNAT: $(iptables-save -t nat | grep -cE -- '^-A DOCKER .*-j DNAT')"
echo "ip_forward=$(cat /proc/sys/net/ipv4/ip_forward)"
