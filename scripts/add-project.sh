#!/bin/bash
# add-project.sh - publish a new project on the Pi under https://<name>.local
#
# Usage (on the Pi):
#   sudo bash add-project.sh <project> <compose-source> [options]
#
#   <project>         Folder and deploy target: /home/homelab/<project>/compose.yml.
#                     Also the local name (<project>.local) unless --host is given.
#   <compose-source>  Where the production compose file comes from:
#                       ./path/to/compose.yml             local file
#                       Digao791/<Repo>                   infra/deploy/compose.yml on main
#                       Digao791/<Repo>@<branch>          same, other branch
#                       https://raw.githubusercontent.com/...   full raw URL
#
# Options:
#   --host <name>          Local name without ".local" (default: <project>)
#   --upstream <name:port> Container that receives the traffic (default: <project>-web:80)
#   --ip <address>         LAN address announced by mDNS (default: detected)
#   --start                Also start the project's containers (default: images only)
#   --dry-run              Show what would change, change nothing
#
# What it does (each step is skipped when already done, so it can be re-run):
#   1. Docker network "proxy"            create it if missing
#   2. /home/homelab/<project>/compose.yml  copy/download, validate, pull images
#   3. avahi-alias-<host>.service        announce <host>.local on the LAN
#   4. Certificate                       add DNS.N=<host>.local and reissue it with the CA
#                                        (asks for the CA key passphrase)
#   5. Home-System Nginx                 add the 443 and 80 server blocks for <host>.local
#   6. nginx -t, then recreate home-web  on any failure, every file is restored
#
# The project's containers are NOT started (the Home-System starts them), unless --start.
set -euo pipefail

# ----------------------------------------------------------------- settings
HOMELAB_USER=homelab
BASE=/home/$HOMELAB_USER
HOMELAB_DIR=$BASE/homelab
NGINX_CONF=$HOMELAB_DIR/infra/nginx.https.conf
WEB_CONTAINER=home-web
TLS_DIR=/etc/homelab/tls
CA_DIR=/etc/homelab/pki/ca
CERT_SUBJECT="/C=BR/O=HomeLab/CN=homelab.local"
CERT_DAYS=365
PROXY_NETWORK=proxy
BACKUP_ROOT=/var/backups/homelab-add-project

# ----------------------------------------------------------------- helpers
log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '    \033[32mok\033[0m %s\n' "$*"; }
skip() { printf '    \033[33mskip\033[0m %s\n' "$*"; }
warn() { printf '    \033[33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
run()  { if [[ $DRY_RUN == 1 ]]; then echo "    [dry-run] $*"; else "$@"; fi; }

usage() { sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

# ----------------------------------------------------------------- arguments
PROJECT="" SOURCE="" HOST="" UPSTREAM="" LAN_IP="" START=0 DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)     HOST="${2:?--host needs a value}"; shift 2 ;;
    --upstream) UPSTREAM="${2:?--upstream needs a value}"; shift 2 ;;
    --ip)       LAN_IP="${2:?--ip needs a value}"; shift 2 ;;
    --start)    START=1; shift ;;
    --dry-run)  DRY_RUN=1; shift ;;
    -h|--help)  usage 0 ;;
    -*)         die "unknown option: $1" ;;
    *)
      if   [[ -z $PROJECT ]]; then PROJECT="$1"
      elif [[ -z $SOURCE  ]]; then SOURCE="$1"
      else die "unexpected argument: $1"; fi
      shift ;;
  esac
done
[[ -n $PROJECT && -n $SOURCE ]] || usage 1

HOST="${HOST:-$PROJECT}"
UPSTREAM="${UPSTREAM:-$PROJECT-web:80}"
FQDN="$HOST.local"
PROJECT_DIR="$BASE/$PROJECT"
SERVICE="avahi-alias-$HOST.service"
UNIT_FILE="/etc/systemd/system/$SERVICE"

# Same rule as /opt/apps/deploy.sh: lowercase letters, digits and hyphens only.
[[ $PROJECT =~ ^[a-z0-9-]+$ ]] || die "invalid project name: $PROJECT (use a-z, 0-9 and -)"
[[ $HOST =~ ^[a-z0-9-]+$ ]]    || die "invalid host name: $HOST (one label, a-z, 0-9 and -; see Section 13.7)"
[[ $PROJECT != homelab && $HOST != homelab ]] || die "\"homelab\" is the Home-System itself"
[[ $UPSTREAM =~ ^[a-z0-9_.-]+:[0-9]+$ ]] || die "invalid --upstream: $UPSTREAM (expected name:port)"
UPSTREAM_NAME="${UPSTREAM%%:*}"

[[ $EUID -eq 0 ]] || die "run with sudo"
for cmd in docker openssl curl systemctl ip; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done
command -v avahi-publish >/dev/null || die "avahi-publish not found: sudo apt install avahi-utils"
[[ -f $NGINX_CONF ]]            || die "not found: $NGINX_CONF"
[[ -f $TLS_DIR/homelab.ext ]]   || die "not found: $TLS_DIR/homelab.ext"
[[ -f $TLS_DIR/homelab.key ]]   || die "not found: $TLS_DIR/homelab.key"
[[ -f $CA_DIR/homelab-ca.crt ]] || die "not found: $CA_DIR/homelab-ca.crt"

if [[ -z $LAN_IP ]]; then
  # Source address of the default route = the Pi's LAN address (ignores Docker bridges).
  LAN_IP=$(ip -4 route get 1.1.1.1 | awk '{for (i=1;i<NF;i++) if ($i=="src") {print $(i+1); exit}}')
fi
[[ $LAN_IP =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die "could not detect the LAN address; pass --ip"

# ----------------------------------------------------------------- backup / rollback
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$BACKUP_ROOT/$PROJECT-$STAMP"
ROLLBACK=()   # commands to undo, run in reverse order on failure

backup() {    # backup <file>: copy it once into $BACKUP and register its restore
  local f="$1"
  [[ $DRY_RUN == 1 ]] && return 0
  mkdir -p "$BACKUP"
  if [[ -e $f ]]; then
    cp -a "$f" "$BACKUP/$(echo "$f" | tr / _)"
    # cp (not mv) keeps the inode, so files bind-mounted into containers stay in sync
    ROLLBACK+=("cp '$BACKUP/$(echo "$f" | tr / _)' '$f'")
  else
    ROLLBACK+=("rm -f '$f'")
  fi
}

TMP=""
on_exit() {
  local rc=$?
  [[ -n $TMP ]] && rm -f "$TMP"
  [[ $rc -eq 0 || $DRY_RUN == 1 ]] && return
  printf '\n\033[31mFailed (exit %s). Restoring the previous state...\033[0m\n' "$rc" >&2
  local i
  for (( i=${#ROLLBACK[@]}-1; i>=0; i-- )); do
    echo "    undo: ${ROLLBACK[i]}" >&2
    eval "${ROLLBACK[i]}" || true
  done
  echo "Backup kept in $BACKUP" >&2
}
trap on_exit EXIT

echo
echo "Project : $PROJECT  ($PROJECT_DIR/compose.yml)"
echo "Address : https://$FQDN  ->  $UPSTREAM"
echo "LAN IP  : $LAN_IP"
[[ $DRY_RUN == 1 ]] && echo "Mode    : dry-run (nothing is changed)"
echo

# ----------------------------------------------------------------- 1. proxy network
log "1/6 Docker network \"$PROXY_NETWORK\""
if docker network inspect "$PROXY_NETWORK" >/dev/null 2>&1; then
  skip "already exists"
else
  run docker network create "$PROXY_NETWORK" >/dev/null
  ok "created"
fi

# ----------------------------------------------------------------- 2. compose file
log "2/6 Compose file"
TMP=$(mktemp)

case "$SOURCE" in
  https://*)
    URL="$SOURCE" ;;
  */*)
    if [[ -f $SOURCE ]]; then URL=""
    elif [[ $SOURCE =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(@[A-Za-z0-9_./-]+)?$ ]]; then
      REPO="${SOURCE%@*}"; BRANCH=main
      [[ $SOURCE == *@* ]] && BRANCH="${SOURCE#*@}"
      URL="https://raw.githubusercontent.com/$REPO/$BRANCH/infra/deploy/compose.yml"
    else die "compose source not found: $SOURCE"; fi ;;
  *)
    [[ -f $SOURCE ]] || die "compose source not found: $SOURCE"
    URL="" ;;
esac

if [[ -n $URL ]]; then
  curl -fsSL "$URL" -o "$TMP" || die "download failed: $URL (private repository? copy the file and pass its path)"
  ok "downloaded $URL"
else
  cp "$SOURCE" "$TMP"
  ok "read $SOURCE"
fi
sed -i 's/\r$//' "$TMP"   # files edited on Windows may carry CRLF

grep -Eq '^[[:space:]]*ports:' "$TMP" && warn "the compose file publishes ports; projects behind the proxy should not"
grep -q "container_name:[[:space:]]*$UPSTREAM_NAME\b" "$TMP" \
  || warn "no 'container_name: $UPSTREAM_NAME' in the compose file; Nginx will forward to that name (--upstream)"
grep -q "$PROXY_NETWORK" "$TMP" || warn "the compose file does not mention the \"$PROXY_NETWORK\" network"

if [[ -f $PROJECT_DIR/compose.yml ]] && cmp -s "$TMP" "$PROJECT_DIR/compose.yml"; then
  skip "$PROJECT_DIR/compose.yml is already up to date"
else
  [[ -f $PROJECT_DIR/compose.yml ]] && ok "replacing the existing compose.yml (backup kept)"
  if [[ $DRY_RUN == 0 ]]; then
    [[ -d $PROJECT_DIR ]] || { install -d -o "$HOMELAB_USER" -g "$HOMELAB_USER" "$PROJECT_DIR"; ROLLBACK+=("rmdir '$PROJECT_DIR' 2>/dev/null"); }
    backup "$PROJECT_DIR/compose.yml"
    install -m 644 -o "$HOMELAB_USER" -g "$HOMELAB_USER" "$TMP" "$PROJECT_DIR/compose.yml"
  fi
  ok "written $PROJECT_DIR/compose.yml"
fi

if [[ $DRY_RUN == 0 ]]; then
  # shellcheck disable=SC2016  # looking for a literal "${"
  if grep -q '\${' "$PROJECT_DIR/compose.yml" && [[ ! -f $PROJECT_DIR/.env ]]; then
    warn "the compose file uses \${VARIABLES} but $PROJECT_DIR/.env does not exist (create it, mode 600)"
  fi
  (cd "$PROJECT_DIR" && docker compose config --quiet) || die "docker compose config failed for $PROJECT_DIR/compose.yml"
  ok "compose file is valid"
  (cd "$PROJECT_DIR" && docker compose pull --quiet) || die "docker compose pull failed (images published to GHCR? package public or Pi logged in?)"
  ok "images pulled"
fi

# ----------------------------------------------------------------- 3. mDNS alias
log "3/6 mDNS alias $FQDN"
UNIT_CONTENT="[Unit]
Description=mDNS alias $FQDN
After=avahi-daemon.service network-online.target
Requires=avahi-daemon.service
Wants=network-online.target

[Service]
ExecStart=/usr/bin/avahi-publish -a -R $FQDN $LAN_IP
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target"

if [[ -f $UNIT_FILE ]] && [[ "$(cat "$UNIT_FILE")" == "$UNIT_CONTENT" ]] && systemctl is-active --quiet "$SERVICE"; then
  skip "$SERVICE already running"
else
  if [[ $DRY_RUN == 0 ]]; then
    backup "$UNIT_FILE"
    printf '%s\n' "$UNIT_CONTENT" > "$UNIT_FILE"
    ROLLBACK+=("systemctl disable --now '$SERVICE' 2>/dev/null; systemctl daemon-reload")
    systemctl daemon-reload
    systemctl enable --quiet "$SERVICE"
    systemctl restart "$SERVICE"
  fi
  ok "$SERVICE enabled ($FQDN -> $LAN_IP)"
fi

# ----------------------------------------------------------------- 4. certificate
log "4/6 Certificate SAN $FQDN"
EXT="$TLS_DIR/homelab.ext"
CRT="$TLS_DIR/homelab.crt"
in_ext=0; in_crt=0
grep -Eq "^DNS\.[0-9]+[[:space:]]*=[[:space:]]*${FQDN}[[:space:]]*$" "$EXT" && in_ext=1
openssl x509 -in "$CRT" -noout -ext subjectAltName 2>/dev/null | grep -q "DNS:$FQDN\b" && in_crt=1

if [[ $in_ext == 1 && $in_crt == 1 ]]; then
  skip "certificate already lists $FQDN"
else
  if [[ $in_ext == 0 ]]; then
    last=$(grep -Eo '^DNS\.[0-9]+' "$EXT" | cut -d. -f2 | sort -n | tail -1)
    n=$(( ${last:-0} + 1 ))
    backup "$EXT"
    run sh -c "printf 'DNS.%s=%s\n' '$n' '$FQDN' >> '$EXT'"
    ok "added DNS.$n=$FQDN to homelab.ext"
  fi
  if [[ $DRY_RUN == 0 ]]; then
    backup "$CRT"
    backup "$TLS_DIR/homelab.csr"
    backup "$CA_DIR/homelab-ca.srl"
    openssl req -new -key "$TLS_DIR/homelab.key" -out "$TLS_DIR/homelab.csr" -subj "$CERT_SUBJECT"
    echo "    The CA private key is encrypted: enter its passphrase."
    openssl x509 -req -in "$TLS_DIR/homelab.csr" \
      -CA "$CA_DIR/homelab-ca.crt" -CAkey "$CA_DIR/homelab-ca.key" -CAserial "$CA_DIR/homelab-ca.srl" \
      -out "$CRT.new" -days "$CERT_DAYS" -sha256 -extfile "$EXT"
    ROLLBACK+=("rm -f '$CRT.new'")
    openssl verify -CAfile "$CA_DIR/homelab-ca.crt" "$CRT.new" >/dev/null || die "new certificate does not verify"
    openssl x509 -in "$CRT.new" -noout -ext subjectAltName | grep -q "DNS:$FQDN\b" || die "new certificate is missing $FQDN"
    [[ "$(openssl x509 -in "$CRT.new" -noout -pubkey | sha256sum)" == "$(openssl pkey -in "$TLS_DIR/homelab.key" -pubout | sha256sum)" ]] \
      || die "new certificate does not match homelab.key"
    cp "$CRT.new" "$CRT" && rm -f "$CRT.new"   # cp keeps the inode of the bind-mounted file
  fi
  if [[ $DRY_RUN == 1 ]]; then ok "would reissue the certificate (CA passphrase needed)"
  else ok "certificate reissued ($(openssl x509 -in "$CRT" -noout -enddate))"; fi
fi

# ----------------------------------------------------------------- 5. nginx blocks
log "5/6 Home-System Nginx blocks for $FQDN"
MARK_BEGIN="# >>> project $HOST (added by add-project.sh)"
MARK_END="# <<< project $HOST"
VAR="\$${HOST//-/_}_upstream"
if grep -qF "$MARK_BEGIN" "$NGINX_CONF" || grep -Eq "server_name[^;]*[[:space:]]${FQDN}[[:space:];]" "$NGINX_CONF"; then
  skip "$FQDN already configured in nginx.https.conf"
  NGINX_CHANGED=0
else
  backup "$NGINX_CONF"
  BLOCK="
$MARK_BEGIN
server {
    listen 80;
    server_name $FQDN;
    return 308 https://$FQDN\$request_uri;
}

server {
    listen 443 ssl;
    server_name $FQDN;

    ssl_certificate     /etc/nginx/tls/homelab.crt;
    ssl_certificate_key /etc/nginx/tls/homelab.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy no-referrer always;

    # Docker internal DNS, resolved per request: a stopped project only returns 502
    resolver 127.0.0.11 valid=10s ipv6=off;
    set $VAR http://$UPSTREAM;

    location / {
        proxy_pass $VAR;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$remote_addr;
        proxy_set_header X-Forwarded-Proto https;
    }
}
$MARK_END"
  if [[ $DRY_RUN == 1 ]]; then
    echo "    [dry-run] would append to $NGINX_CONF:"; printf '      %s\n' "${BLOCK//$'\n'/$'\n'      }"
  else
    printf '%s\n' "$BLOCK" >> "$NGINX_CONF"
  fi
  ok "server blocks added"
  NGINX_CHANGED=1
fi

# ----------------------------------------------------------------- 6. test and apply
log "6/6 Test and apply"
if [[ $DRY_RUN == 1 ]]; then
  skip "dry-run: nginx -t and recreate of $WEB_CONTAINER not run"
else
  # Test with the new files inside the running container (they are bind-mounted).
  docker exec "$WEB_CONTAINER" nginx -t || die "nginx -t failed"
  ok "nginx -t passed"
  if [[ $NGINX_CHANGED == 1 || $in_crt == 0 ]] || ! docker inspect -f '{{json .NetworkSettings.Networks}}' "$WEB_CONTAINER" | grep -q "\"$PROXY_NETWORK\""; then
    # If anything fails from here on, bring home-web back with the restored files (runs last).
    ROLLBACK=("cd '$HOMELAB_DIR' && sudo -u '$HOMELAB_USER' docker compose up -d --force-recreate web" "${ROLLBACK[@]}")
    (cd "$HOMELAB_DIR" && sudo -u "$HOMELAB_USER" docker compose up -d --force-recreate web) || die "recreating $WEB_CONTAINER failed"
    ok "$WEB_CONTAINER recreated"
  else
    skip "$WEB_CONTAINER unchanged"
  fi
  docker inspect -f '{{json .NetworkSettings.Networks}}' "$WEB_CONTAINER" | grep -q "\"$PROXY_NETWORK\"" \
    || warn "$WEB_CONTAINER is not on the \"$PROXY_NETWORK\" network; add it to ~/homelab/compose.prod.yml (Section 13.4)"
fi

if [[ $START == 1 ]]; then
  log "Starting $PROJECT (--start)"
  run sh -c "cd '$PROJECT_DIR' && docker compose up -d --no-build"
fi

ROLLBACK=()   # success: nothing to undo
echo
log "Done: https://$FQDN"
[[ $START == 1 ]] || echo "    Containers not started: the Home-System starts them (or: cd $PROJECT_DIR && docker compose up -d)."
echo "    Backups: $BACKUP"
printf '    Check:   %s\n' "curl -sS --cacert $CA_DIR/homelab-ca.crt --resolve $FQDN:443:127.0.0.1 -o /dev/null -w '%{http_code}\\n' https://$FQDN/"
