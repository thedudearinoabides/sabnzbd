#!/bin/sh
# Start SABnzbd in the foreground as PID 1 (exec, so it receives SIGTERM).
# First start (no sabnzbd.ini yet): listen on [::]:8080, which covers IPv4 and
# IPv6. After that, the host and port saved in sabnzbd.ini are used unchanged,
# so changing them in the web UI sticks. SABNZBD_SERVER (host:port) overrides
# both when set.
set -eu
ini=/config/sabnzbd.ini
set -- /app/venv/bin/python /app/sabnzbd/SABnzbd.py --config-file /config --browser 0 "$@"
if [ -n "${SABNZBD_SERVER:-}" ]; then
  set -- "$@" --server "$SABNZBD_SERVER"
elif [ ! -s "$ini" ]; then
  set -- "$@" --server "[::]:8080"
fi
exec "$@"
