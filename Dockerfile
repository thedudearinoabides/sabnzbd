# SABnzbd on Alpine Linux, built from SABnzbd's official source release.
#
# build    verifies the SABnzbd source tarball against the SHA-256 that
#          GitHub publishes for the release asset, builds UnRAR from RARLAB's
#          source (Alpine does not ship it, and SABnzbd refuses to download
#          without it), and installs SABnzbd's Python dependencies into a
#          venv with uv. Compilers and headers never leave this stage.
# runtime  Alpine's python3, par2, 7-Zip, UnRAR, CA certificates and time
#          zones, plus the venv and the application. Runs as a non-root user
#          and works with a read-only root filesystem.

FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf AS build

ARG SABNZBD_VERSION
ARG SABNZBD_SHA256
# UnRAR 7.23 (stable). RARLAB publishes no checksums, so the tarball is
# pinned by the SHA-256 recorded when this version was adopted.
ARG UNRAR_VERSION=7.2.7
ARG UNRAR_SHA256=01d903a7dcf413cb2925696d7796e48e38d471f79bfe7ef3ad2aebf6c12dbefd
# Changes every CI run so `apk upgrade` is never served stale from the cache.
ARG APK_REFRESH=manual

SHELL ["/bin/ash", "-eo", "pipefail", "-c"]

# Package versions come from the digest-pinned Alpine release plus its
# security updates; Alpine removes superseded versions from its mirrors, so
# exact pins would break every rebuild.
# hadolint ignore=DL3018
RUN echo "apk refresh ${APK_REFRESH}" >/dev/null \
 && apk upgrade --no-cache \
 && apk add --no-cache build-base libffi-dev openssl-dev python3 python3-dev uv

ADD --checksum=sha256:${SABNZBD_SHA256} https://github.com/sabnzbd/sabnzbd/releases/download/${SABNZBD_VERSION}/SABnzbd-${SABNZBD_VERSION}-src.tar.gz /tmp/sabnzbd.tar.gz
ADD --checksum=sha256:${UNRAR_SHA256} https://www.rarlab.com/rar/unrarsrc-${UNRAR_VERSION}.tar.gz /tmp/unrar.tar.gz
COPY requirements-overrides.txt /tmp/requirements-overrides.txt

ENV UV_NO_CACHE=1 \
    UV_PYTHON_DOWNLOADS=never \
    UV_LINK_MODE=copy

# Container defaults patched into SABnzbd: no "new release available" check
# (the image is rebuilt for every release) and download folders on the
# documented volumes. Each edit must match exactly or the build fails.
WORKDIR /tmp
RUN tar -xzf unrar.tar.gz \
 && make -C unrar -j"$(nproc)" unrar \
 && install -D -m 0755 -s unrar/unrar /out/usr/bin/unrar \
 && install -D -m 0644 unrar/license.txt /out/usr/share/licenses/unrar/license.txt \
 && mkdir -p /app/sabnzbd \
 && tar -xzf sabnzbd.tar.gz -C /app/sabnzbd --strip-components=1 \
 && grep -qx "__version__ = \"${SABNZBD_VERSION}\"" /app/sabnzbd/sabnzbd/version.py \
 && sed -i 's|^version_check = OptionNumber("misc", "check_new_rel", 1)$|version_check = OptionNumber("misc", "check_new_rel", 0)|' /app/sabnzbd/sabnzbd/cfg.py \
 && grep -qx 'version_check = OptionNumber("misc", "check_new_rel", 0)' /app/sabnzbd/sabnzbd/cfg.py \
 && sed -i -e 's|^DEF_DOWNLOAD_DIR = os.path.normpath("Downloads/incomplete")$|DEF_DOWNLOAD_DIR = "/incomplete-downloads"|' \
           -e 's|^DEF_COMPLETE_DIR = os.path.normpath("Downloads/complete")$|DEF_COMPLETE_DIR = "/downloads"|' /app/sabnzbd/sabnzbd/constants.py \
 && grep -qx 'DEF_DOWNLOAD_DIR = "/incomplete-downloads"' /app/sabnzbd/sabnzbd/constants.py \
 && grep -qx 'DEF_COMPLETE_DIR = "/downloads"' /app/sabnzbd/sabnzbd/constants.py \
 && rm -rf /app/sabnzbd/tests /app/sabnzbd/po /app/sabnzbd/tools /app/sabnzbd/linux /app/sabnzbd/README.html \
 && uv venv --python /usr/bin/python3 /app/venv \
 && uv pip install --python /app/venv/bin/python \
      --override /tmp/requirements-overrides.txt \
      -r /app/sabnzbd/requirements.txt \
 && /app/venv/bin/python -c "import sabctools, cryptography, cherrypy, Cheetah, orjson, zc.lockfile, apprise, requests, requests_oauthlib, oauthlib.oauth2, jwt, urllib3, certifi; print('sabctools', sabctools.__version__)" \
 && ! /app/venv/bin/python -c "import setuptools" 2>/dev/null \
 && ! /app/venv/bin/python -c "import ujson" 2>/dev/null \
 && find /app/venv -type f -name '*.so' -exec strip --strip-unneeded {} + \
 && find /app -depth -type d -name __pycache__ -exec rm -rf {} +


FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

ARG SABNZBD_VERSION
ARG APK_REFRESH=manual

SHELL ["/bin/ash", "-eo", "pipefail", "-c"]

# Runtime packages only. Parts of the Python standard library SABnzbd never
# uses (pip bootstrap, IDLE, Tk, docs, demos) and bytecode caches are
# removed; Python compiles in memory instead (read-only filesystem).
# hadolint ignore=DL3018
RUN echo "apk refresh ${APK_REFRESH}" >/dev/null \
 && apk upgrade --no-cache \
 && apk add --no-cache 7zip ca-certificates libstdc++ par2cmdline python3 tzdata \
 && rm -rf /usr/lib/python3.*/ensurepip /usr/lib/python3.*/idlelib /usr/lib/python3.*/tkinter \
           /usr/lib/python3.*/turtledemo /usr/lib/python3.*/pydoc_data /usr/lib/python3.*/lib2to3 \
 && find /usr/lib/python3.* -depth -type d -name __pycache__ -exec rm -rf {} + \
 && mkdir -p /config /downloads /incomplete-downloads

COPY --from=build /out/ /
COPY --from=build /app /app

ENV HOME=/config \
    LANG=C.UTF-8 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    SABNZBD_VERSION=${SABNZBD_VERSION}

WORKDIR /config
USER 65532:65532
EXPOSE 8080

COPY --chmod=0755 entrypoint.sh healthcheck.sh /app/

# Healthy once the web UI answers on the configured port (busybox wget).
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
  CMD ["/app/healthcheck.sh"]

# Foreground (no --daemon): the entrypoint execs SABnzbd, so it is PID 1 and
# gets SIGTERM directly. It keeps the host and port saved in sabnzbd.ini and
# only defaults to [::]:8080 (IPv4 and IPv6) on a first start.
ENTRYPOINT ["/app/entrypoint.sh"]
