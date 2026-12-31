#!/usr/bin/env bash
# Builds the site, pushes it to Docker Hub, updates the server, and checks that
# the new version is really live. Settings come from .deploy.env (see README).
set -euo pipefail
cd "$(dirname "$0")"

IMAGE=wavedalpaca/personal-site:latest

step() { printf '\n==> %s\n' "$*"; }
die() { printf '\nDeploy stopped: %s\n' "$*" >&2; exit 1; }

[ -f .deploy.env ] || die "no .deploy.env file. Copy .deploy.env.example to .deploy.env and fill it in."
. ./.deploy.env
: "${DEPLOY_HOST:?set this in .deploy.env}" "${DEPLOY_KEY:?set this in .deploy.env}"
: "${DEPLOY_DIR:?set this in .deploy.env}" "${SITE_URL:?set this in .deploy.env}"

# The image is built from these files as they are on disk, so make sure what
# goes live is also in git.
[ -z "$(git status --porcelain -- site nginx.conf Dockerfile .dockerignore)" ] ||
  die "the site has uncommitted changes. Commit them first."

docker info >/dev/null 2>&1 || die "Docker isn't running. Open Docker Desktop and try again."

tmp=$(mktemp -d /tmp/deploy.XXXXXX)
remote() { ssh -S "$tmp/ssh" "$DEPLOY_HOST" "$@"; }
cleanup() {
  ssh -S "$tmp/ssh" -O exit "$DEPLOY_HOST" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# Connect before building, so a key or network problem shows up right away.
# The later commands share this connection, so the passphrase is asked for once.
step "Connecting to the server"
ssh -fNM -S "$tmp/ssh" -o ConnectTimeout=15 -o IdentitiesOnly=yes -i "$DEPLOY_KEY" "$DEPLOY_HOST" ||
  die "couldn't connect to the server."

step "Building and pushing $IMAGE"
docker buildx build --builder multiplat --platform linux/amd64,linux/arm64 \
  --metadata-file "$tmp/build.json" -t "$IMAGE" --push . || die "the build or push failed."
digest=$(sed -n 's/.*"containerimage.digest": *"\([^"]*\)".*/\1/p' "$tmp/build.json" | head -1)
[ -n "$digest" ] || die "couldn't read the new image's digest."

step "Updating the server"
remote "cd $DEPLOY_DIR && sudo -n docker compose pull -q site && sudo -n docker compose up -d --no-deps site" ||
  die "the server update failed."

# Downloading an image doesn't restart anything by itself, so check what the
# container is running, not just what was downloaded.
running=$(remote "cd $DEPLOY_DIR && sudo -n docker image inspect -f '{{.RepoDigests}}' \
  \$(sudo -n docker inspect -f '{{.Image}}' \$(sudo -n docker compose ps -q site))") ||
  die "couldn't check which version the server is running."
case $running in
  *"$digest"*) echo "The server is running the new version." ;;
  *) die "the server is still running a different version: $running" ;;
esac

step "Checking $SITE_URL"
check() { # path, expected status
  local code try
  for try in 1 2 3 4 5 6; do
    code=$(curl -s -o /dev/null -m 15 -w '%{http_code}' "$SITE_URL$1") || true
    if [ "$code" = "$2" ]; then echo "  ok  $1"; return 0; fi
    sleep 3
  done
  echo "  FAILED  $1 returned $code, expected $2"
  failed=1
}
failed=0
for file in site/*.html; do
  page=$(basename "$file" .html)
  case $page in
    index) check / 200 ;;
    404) check /404 404 ;;
    *) check "/$page" 200 ;;
  esac
done
[ "$failed" = 0 ] || die "the server was updated, but some pages aren't loading correctly."

step "Done. $SITE_URL is up to date."
