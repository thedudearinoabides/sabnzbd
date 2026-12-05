# SABnzbd for Docker, hardened and minimal

A multi-arch (linux/amd64, linux/arm64) container image of
[SABnzbd](https://sabnzbd.org), built on native runners (no emulation) from
SABnzbd's official source release, vulnerability-scanned, signed and
published to GHCR. It runs as any non-root user with a read-only root
filesystem and no Linux capabilities. Not affiliated with or supported by the
SABnzbd project.

## How the image is made

The [build workflow](.github/workflows/build.yaml), which calls the shared
[container-ci](https://github.com/thedudearinoabides/container-ci) pipeline, runs on every push and
pull request, daily, and on demand:

1. Asks the GitHub API for the newest **stable** release of
   [sabnzbd/sabnzbd](https://github.com/sabnzbd/sabnzbd/releases) (alpha,
   beta and RC releases are skipped) and the SHA-256 digest GitHub publishes
   for its `SABnzbd-<version>-src.tar.gz` asset. Version, URL and digest are
   validated first ([resolve-release.sh](scripts/resolve-release.sh)).
2. Builds the [Dockerfile](Dockerfile) in two stages on a digest-pinned
   Alpine Linux base:
   - **build:** downloads the source tarball with `ADD --checksum` (the build
     fails if the digest does not match), builds UnRAR from RARLAB's source
     (pinned by SHA-256), and installs SABnzbd's Python dependencies from its
     own `requirements.txt` into a venv with [uv](https://docs.astral.sh/uv/),
     plus the security [overrides](requirements-overrides.txt) described
     below. Native modules (sabctools, cryptography, ...) are built or
     installed here.
   - **runtime:** Alpine's `python3`, `par2cmdline`, `7zip`, `libstdc++`,
     `ca-certificates` and `tzdata` after `apk upgrade`, plus the venv,
     the SABnzbd source tree and the UnRAR binary. No compilers, no pip, no
     shell scripts of its own.
3. **Fails the run if Trivy finds any fixable vulnerability rated MEDIUM or
   higher outside SABnzbd's own source tree.** That includes every Alpine
   package and every Python package in the venv: those are dependencies this
   repository chooses and can upgrade. Only SABnzbd's own files
   ([.trivy-vendor-paths](.trivy-vendor-paths)) are reported without
   blocking, because only a new SABnzbd release can change them.
4. Runs the image exactly as shown under [Run](#run) (read-only, no
   capabilities, no-new-privileges, UID 1000, empty `/config`), waits for the
   web UI and the image's own health check, checks that `par2`, `7zz` and
   `unrar` work and that SABnzbd found all three, and checks a clean
   shutdown on `docker stop`. A runtime report (processes and user,
   capabilities, listening sockets, setuid files, mounts, sizes) goes to the
   run summary and the `trivy-report-*` artifact.
5. On `main` only, in a protected environment: pushes each architecture by
   digest (after checking it is byte-for-byte the tested image) with an SPDX
   SBOM attestation and a signed `vuln` attestation of the full scan, then
   creates the multi-arch manifest, tags it and signs it with Sigstore
   (keyless, tied to this repository's workflow).

Each architecture builds on its own native GitHub runner (`ubuntu-24.04` and
`ubuntu-24.04-arm`). A failed run never touches the tags already published.
On the daily schedule, if the newest SABnzbd release is already published,
nothing is rebuilt: the published image is rescanned against the latest
vulnerability data instead, with the same report and gate.

### Changes made to SABnzbd

The source is not otherwise modified. Two defaults are changed for containers
(the build fails if either edit does not apply cleanly):

- "Check for new release" defaults to off. The image is rebuilt for each
  SABnzbd release, so the nag is noise. You can turn it back on under
  Config, General.
- The temporary download folder defaults to `/incomplete-downloads` and the
  completed folder to `/downloads`, the volumes below. Existing configs keep
  their own settings.

### RAR extraction

SABnzbd needs UnRAR for RAR archives: without it SABnzbd disables
downloading altogether, and it never uses 7-Zip for RAR. Alpine does not
package UnRAR (its license is not open source), so the build compiles UnRAR
7.23 from [RARLAB's official source](https://www.rarlab.com/rar_add.htm),
pinned by SHA-256 in the Dockerfile. RARLAB's license allows free
redistribution of UnRAR. `7zz` (7-Zip) handles 7z and other formats, and
`par2` (par2cmdline) handles verification and repair.

### Python dependency overrides

SABnzbd pins exact versions in its `requirements.txt`. When a pinned
package has a fixed vulnerability, [requirements-overrides.txt](requirements-overrides.txt)
raises it to the fixed version with `uv pip install --override`, with the
advisories and the reason recorded next to each entry. Overrides are minimum
versions, so a newer pin in a later SABnzbd release is never downgraded.
For SABnzbd 5.1.3 these are PyJWT, certifi, oauthlib and urllib3, all
dependencies of the Apprise notification library. The same file leaves out
`setuptools` and `ujson`, which SABnzbd does not need at runtime.

## Known vulnerabilities

Every image is scanned in full, including SABnzbd's own source tree, and the
results are published so you can decide for yourself:

- each run's summary has a table of findings by severity, split into
  SABnzbd's own source and everything else;
- the repository's **Security** tab lists every finding;
- every published image carries a signed vulnerability attestation:

  ```sh
  cosign verify-attestation --type vuln \
    --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
    --certificate-github-workflow-repository thedudearinoabides/sabnzbd \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    ghcr.io/thedudearinoabides/sabnzbd:latest | jq -r .payload | base64 -d | jq .predicate
  ```

Findings in SABnzbd's own source can only be fixed by the SABnzbd project, so
they are reported but do not block a release. Fixable findings anywhere else
do.

## Tags

| Tag | Meaning |
|---|---|
| `latest` | newest stable SABnzbd release |
| `<major>` e.g. `5` | newest release in that major version |
| `<version>` e.g. `5.1.3` | that release, rebuilt with Alpine and Python security updates |
| `<version>-<yyyymmdd>` | immutable build of that day, for pinning and rollback |

## Verify before running

```sh
cosign verify ghcr.io/thedudearinoabides/sabnzbd:latest \
  --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
  --certificate-github-workflow-repository thedudearinoabides/sabnzbd \
  --certificate-github-workflow-ref refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

gh attestation verify oci://ghcr.io/thedudearinoabides/sabnzbd:latest \
  --repo thedudearinoabides/sabnzbd --predicate-type https://spdx.dev/Document/v2.3
```

## Run

```sh
docker run -d --name sabnzbd \
  --user 99:100 \
  --read-only \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  --tmpfs /tmp \
  -p 8080:8080 \
  -v /path/to/config:/config \
  -v /path/to/downloads:/downloads \
  -v /path/to/incomplete-downloads:/incomplete-downloads \
  --restart unless-stopped \
  ghcr.io/thedudearinoabides/sabnzbd:latest
```

Or with Compose:

```yaml
services:
  sabnzbd:
    image: ghcr.io/thedudearinoabides/sabnzbd:latest
    user: "99:100"
    read_only: true
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    tmpfs: [/tmp]
    ports: ["8080:8080"]
    volumes:
      - ./config:/config
      - ./downloads:/downloads
      - ./incomplete-downloads:/incomplete-downloads
    restart: unless-stopped
```

Notes:

- `--user` can be any UID:GID. The three volumes must be writable by it
  (for example `chown -R 99:100` on the host directories). Without `--user`
  the image runs as UID/GID 65532.
- Only `/config`, `/downloads`, `/incomplete-downloads` and `/tmp` need to be
  writable. `HOME` is `/config`; Python writes no bytecode.
- SABnzbd runs in the foreground as PID 1 and shuts down cleanly on
  `docker stop`. On a first start (no `sabnzbd.ini` yet) it listens on
  `[::]:8080`, which covers IPv4 and IPv6. After that it uses the host and
  port saved in `sabnzbd.ini`, so an existing config keeps its port.
  `-e SABNZBD_SERVER=host:port` overrides both.
- The image has a health check against the web UI on the configured port
  (busybox `wget`).
- On first start, open `http://<host>:8080` for the setup wizard. If you
  reach SABnzbd by a host name, add it under Config, Special,
  `host_whitelist`.

## Building locally

```sh
v=5.1.3
sha=$(gh api repos/sabnzbd/sabnzbd/releases/tags/$v \
  --jq ".assets[] | select(.name == \"SABnzbd-$v-src.tar.gz\") | .digest" | cut -d: -f2)
docker build --build-arg SABNZBD_VERSION=$v --build-arg SABNZBD_SHA256=$sha -t sabnzbd:$v .
```

## License

The files in this repository are provided as is. SABnzbd is licensed under
the GNU GPL v2 or later by the SABnzbd team; UnRAR is distributed under
RARLAB's UnRAR license, a copy of which is in the image at
`/usr/share/licenses/unrar/license.txt`.
