#!/bin/bash
# /opt/apps/deploy.sh - forced command of the GitHub Actions deploy key.
#
# sshd runs this script for every connection made with the deploy key and puts
# the word sent by the runner (the project name) in $SSH_ORIGINAL_COMMAND.
#
# Behaviour:
#   - every project: pull only the new images from GHCR, nothing else;
#   - projects listed in AUTOSTART (the Home-System itself): also recreate the
#     containers whose image changed, so the manager stays up to date.
# Containers of the other projects are started later by the Home-System
# application, never by the deploy.
set -euo pipefail

BASE=/home/homelab
AUTOSTART=(homelab)

PROJECT="${SSH_ORIGINAL_COMMAND:-}"

# Only lowercase letters, digits and hyphens, and only folders with a compose.yml.
if [[ ! "$PROJECT" =~ ^[a-z0-9-]+$ ]] || [[ ! -f "$BASE/$PROJECT/compose.yml" ]]; then
  echo "Invalid project: $PROJECT" >&2
  exit 1
fi

cd "$BASE/$PROJECT"
docker compose pull

if [[ " ${AUTOSTART[*]} " == *" $PROJECT "* ]]; then
  docker compose up -d --no-build
  echo "$PROJECT: images pulled, containers updated"
elif [[ -n "$(docker compose ps --status running -q)" ]]; then
  docker compose up -d --no-build
  echo "$PROJECT: images pulled, running containers updated"
else
  docker compose up --no-start --no-build
  echo "$PROJECT: images pulled, containers created (started by the Home-System)"
fi

# Remove the previous image versions left untagged by the pull (they are not
# used by any container) so the 32 GB Docker drive does not fill up.
docker image prune -f >/dev/null
