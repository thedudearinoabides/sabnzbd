#!/usr/bin/env bash
# Ask GitHub for the newest stable SABnzbd release and print version, major,
# source tarball URL and SHA-256 as GitHub Actions outputs. Pre-releases
# (alpha, beta, RC) are skipped. Needs GH_TOKEN for the GitHub API.
set -euo pipefail

json="$(gh api repos/sabnzbd/sabnzbd/releases/latest)"

prerelease="$(jq -r '.prerelease' <<<"$json")"
draft="$(jq -r '.draft' <<<"$json")"
version="$(jq -r '.tag_name // empty' <<<"$json")"
asset="SABnzbd-${version}-src.tar.gz"
url="$(jq -r --arg n "$asset" '.assets[] | select(.name == $n) | .browser_download_url' <<<"$json")"
sha256="$(jq -r --arg n "$asset" '.assets[] | select(.name == $n) | .digest // empty' <<<"$json" | sed 's/^sha256://')"

# Refuse anything unexpected before it reaches a shell, a build or a tag.
[ "$prerelease" = false ] && [ "$draft" = false ] || { echo "latest release is a pre-release or draft" >&2; exit 1; }
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad or pre-release version: $version" >&2; exit 1; }
[[ "$url" == "https://github.com/sabnzbd/sabnzbd/releases/download/${version}/${asset}" ]] || { echo "unexpected download URL: $url" >&2; exit 1; }
[[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || { echo "missing or bad sha256: $sha256" >&2; exit 1; }

major="${version%%.*}"

{
  echo "version=$version"
  echo "major=$major"
  echo "url=$url"
  echo "sha256=$sha256"
} | tee -a "${GITHUB_OUTPUT:-/dev/stdout}"
