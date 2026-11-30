#!/usr/bin/env bash
# Run the built image the way the README says to run it (read-only root,
# no capabilities, no-new-privileges, arbitrary non-root UID, empty /config)
# and wait for the SABnzbd web UI. Check the unpack tools inside, then print
# a runtime report: who runs, what listens, what has elevated rights, size.
# Usage: smoke-test.sh <image>
set -euo pipefail

image="$1"
name="sabnzbd-smoke"
report="runtime-report.md"
port=18080
uid=1000
gid=1000

cfg="$(mktemp -d)"
sudo chown "$uid:$gid" "$cfg"
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; sudo rm -rf "$cfg"' EXIT

docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" \
  --read-only --cap-drop ALL --security-opt no-new-privileges \
  --user "$uid:$gid" --tmpfs /tmp \
  -v "$cfg:/config" \
  -p "127.0.0.1:${port}:8080" \
  "$image" >/dev/null

running() { docker inspect -f '{{.State.Running}}' "$name" | grep -q true; }

deadline=$((SECONDS + 180))
until code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/")" && [[ "$code" =~ ^(200|30[0-9])$ ]]; do
  if ! running; then
    echo "container exited" >&2; docker logs --tail 200 "$name" >&2; exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "web UI did not answer within 3 minutes (last HTTP code: ${code:-none})" >&2
    docker logs --tail 200 "$name" >&2
    exit 1
  fi
  sleep 3
done
ui_after="$SECONDS"
echo "web UI answered HTTP $code after ${ui_after}s"

# The image's own HEALTHCHECK must turn healthy too.
deadline=$((SECONDS + 150))
until [ "$(docker inspect -f '{{.State.Health.Status}}' "$name")" = healthy ]; do
  if ! running || [ "$SECONDS" -ge "$deadline" ]; then
    echo "container did not become healthy" >&2
    docker inspect -f '{{json .State.Health}}' "$name" >&2
    docker logs --tail 100 "$name" >&2
    exit 1
  fi
  sleep 5
done
echo "healthcheck: healthy"

fail=0
check() {
  local what="$1"; shift
  if out="$(docker exec "$name" "$@" 2>&1)"; then
    echo "ok: $what: $(head -n 2 <<<"$out" | tr '\n' ' ')"
  else
    echo "FAILED: $what" >&2; echo "$out" >&2; fail=1
  fi
}
check "par2 runs" par2 -V
check "7zz runs" 7zz i
check "unrar runs" unrar -iver
check "root filesystem is read-only" sh -c '! touch /probe 2>/dev/null'
check "/config is writable" sh -c 'test -s /config/sabnzbd.ini'

logs="$(docker logs "$name" 2>&1)"
for want in "par2 binary... found" "UNRAR binary... found" "7za binary... found"; do
  if grep -qF "$want" <<<"$logs"; then echo "ok: SABnzbd log: $want"; else echo "FAILED: SABnzbd log lacks '$want'" >&2; fail=1; fi
done
# nice/ionice are optional (only used for priority tuning) and logged as info.
if grep -E "NOT found|Traceback" <<<"$logs" | grep -vE "(nice|ionice) binary" >&2; then
  echo "FAILED: SABnzbd reported missing components or a traceback" >&2; fail=1
fi

api="$(curl -s "http://127.0.0.1:${port}/api?mode=version&output=json" || true)"

x() { docker exec "$name" sh -c "$1" 2>/dev/null || true; }
size="$(docker image inspect -f '{{.Size}}' "$image")"
{
  echo "### Runtime report ($(x 'uname -m'))"
  echo
  echo "- run as: \`--read-only --cap-drop ALL --security-opt no-new-privileges --user ${uid}:${gid} --tmpfs /tmp -v <empty dir>:/config\`"
  echo "- web UI: HTTP ${code} after ${ui_after}s; healthcheck: healthy"
  echo "- API version: \`${api}\`"
  echo "- image size (uncompressed): $((size / 1024 / 1024)) MiB"
  echo "- identity: \`$(x id)\`"
  echo
  echo "<details><summary>Processes</summary>"; echo; echo '```'
  x "ps -o user,group,pid,args"
  echo '```'; echo "</details>"
  echo "<details><summary>PID 1 credentials and capabilities</summary>"; echo; echo '```'
  x "grep -E '^(Uid|Gid|Groups|NoNewPrivs|Seccomp|Cap(Inh|Prm|Eff|Bnd|Amb)):' /proc/1/status"
  echo '```'; echo "</details>"
  echo "<details><summary>Listening sockets</summary>"; echo; echo '```'
  x "netstat -lntu"
  echo '```'; echo "</details>"
  echo "<details><summary>setuid / setgid files</summary>"; echo; echo '```'
  x "find / -xdev \\( -perm -4000 -o -perm -2000 \\) -type f"
  echo "(end of list)"
  echo '```'; echo "</details>"
  echo "<details><summary>Writable mounts</summary>"; echo; echo '```'
  x "grep -E ' (/|/config|/tmp|/downloads|/incomplete-downloads) ' /proc/mounts"
  echo '```'; echo "</details>"
  echo "<details><summary>Unpack tools</summary>"; echo; echo '```'
  x "par2 -V | head -n 1; 7zz | sed -n 2p; echo \"unrar \$(unrar -iver)\"; echo '7zz RAR support (RAR is extracted by unrar):'; 7zz i | grep -i rar || echo 'none'"
  echo '```'; echo "</details>"
  echo "<details><summary>Disk use</summary>"; echo; echo '```'
  x "du -sh /app/sabnzbd /app/venv /usr/lib/python3.* /usr/bin/7zz /usr/bin/unrar /usr/bin/par2 /usr/share/zoneinfo"
  echo '```'; echo "</details>"
  echo "<details><summary>Largest Python packages (KiB)</summary>"; echo; echo '```'
  x "du -sk /app/venv/lib/python3.*/site-packages/* | sort -rn | head -n 20"
  echo '```'; echo "</details>"
  echo "<details><summary>Alpine packages</summary>"; echo; echo '```'
  x "apk info -v | sort"
  echo '```'; echo "</details>"
} > "$report"

# Clean shutdown on SIGTERM (docker stop) within the grace period.
start="$SECONDS"
docker stop -t 30 "$name" >/dev/null
exit_code="$(docker inspect -f '{{.State.ExitCode}}' "$name")"
echo "- docker stop: exit code ${exit_code} after $((SECONDS - start))s" >> "$report"
if [ "$exit_code" != 0 ]; then
  echo "FAILED: exit code ${exit_code} on docker stop" >&2; fail=1
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$report" >> "$GITHUB_STEP_SUMMARY"; fi
cat "$report"
exit "$fail"
