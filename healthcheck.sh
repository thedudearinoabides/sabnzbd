#!/bin/sh
# Healthy when the web UI answers on the port SABnzbd is configured to use
# ([misc] port in sabnzbd.ini, 8080 on a first start).
port=$(awk -F' *= *' '/^\[/ { s = $0 } s == "[misc]" && $1 == "port" { print $2; exit }' /config/sabnzbd.ini 2>/dev/null || true)
exec wget -q -O /dev/null "http://127.0.0.1:${port:-8080}/"
