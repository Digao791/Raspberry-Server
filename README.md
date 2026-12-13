# 🍓 Raspberry Server · HomeLab

Infrastructure repository of **HomeLab**, a self-hosted home server running on a **Raspberry Pi 3 Model B**.

The Pi hosts personal projects in Docker containers, serves them **only on the home network over HTTPS** (with an own certificate authority), and receives new versions automatically from **GitHub Actions through a Tailscale tunnel** used exclusively for deployments.

This repository holds three things:

1. 📘 **The complete documentation** of how the Pi was built, configured and secured.
2. 🚀 **A reusable deploy workflow** that any project can call to build ARM64 images and deploy them to the Pi.
3. 🔒 **The Tailscale lock-down** (tailnet policy + local nftables rules) that limits the VPN to deployments only.

![Network overview](docs/diagrams/02-network.png)

---

## 📘 Documentation

**[HomeLab-Raspberry-Pi-Documentation.pdf](docs/HomeLab-Raspberry-Pi-Documentation.pdf)** · read it directly on GitHub  
**[HomeLab-Raspberry-Pi-Documentation.docx](docs/HomeLab-Raspberry-Pi-Documentation.docx)** · editable Word version

English, 42 pages.

| # | Section | What it covers |
|---|---|---|
| 1 | Technical Data Sheet | Hardware, OS, network, runtime and security at a glance |
| 2 | Purpose and Overview | What the server is for and how the layers fit together |
| 3 | Hardware and Peripherals | Pi 3B, microSD, USB drives, 1 TB HDD and why a powered USB hub is required |
| 4 | Operating System Installation | Raspberry Pi Imager, cloud-init, `config.txt`, `cmdline.txt` (memory cgroups, AppArmor) |
| 5 | Storage Layout and Mounting | ext4 vs NTFS vs FAT32, formatting and testing the drives, `/etc/fstab` |
| 6 | Docker | Installation, `daemon.json` on the USB drive, systemd service and drop-ins |
| 7 | SSH | Public/private keys, Ed25519, key-only `sshd` configuration |
| 8 | HTTPS with an Own CA | What a CA, certificates and CSRs are; every `openssl` command; Nginx TLS; secure cookies |
| 9 | Firewall and Port Control | UFW, the Docker/DOCKER-USER problem, Tailscale lock-down |
| 10 | System Hardening | Fail2Ban, AppArmor, sysctl, automatic security updates, log rotation, Lynis |
| 11 | Home-System Application | Containers, Compose files, controlled Docker access, data locations |
| 12 | Automated Deployment | GitHub Actions → GHCR → Tailscale → SSH forced command |
| 13 | Publishing Projects Under Their Own Name | `https://<name>.local` through the Home-System Nginx, `proxy` network, mDNS alias |
| 14 | Persistence and Validation | What survives a reboot and how to test IPv4/IPv6 access |
| 15 | Maintenance and Known Issues | Findings, certificate renewal, routine checks |

---

## 🧾 Server at a glance

| | |
|---|---|
| **Board** | Raspberry Pi 3 Model B · 4× Cortex-A53 · 1 GB RAM |
| **Storage** | microSD 16 GB (OS) · USB 32 GB ext4 (Docker) · HDD 1 TB NTFS (files) · USB 32 GB (spare) · powered USB hub |
| **OS** | Raspberry Pi OS 64-bit (Debian 13 "trixie"), headless (`multi-user.target`) |
| **Runtime** | Docker CE + Compose, data-root on the USB drive, cgroup v2 memory limits |
| **Access** | LAN only: SSH (22), HTTP→HTTPS redirect (80), HTTPS (443) · `https://homelab.local` and project names such as `https://finance.local` |
| **Remote** | Tailscale, deployments only (`tag:ci` → TCP 22) |
| **TLS** | Own root CA (valid until 01 Dec 2036) · server certificate for `homelab.local`, `homelab` and one `<name>.local` per project, valid until **11 Dec 2027** |

### 🔐 Security controls

| Control | Status |
|---|:---:|
| SSH with Ed25519 keys only, root login disabled | ✅ |
| UFW firewall, deny by default, LAN-only rules | ✅ |
| Docker published ports restricted (DOCKER-USER) | ✅ |
| Tailnet restricted to deployments (ACL + nftables) | ✅ |
| Fail2Ban on SSH | ✅ |
| AppArmor (`docker-default` on every container) | ✅ |
| Kernel hardening (sysctl) | ✅ |
| Automatic security updates | ✅ |
| Log rotation (journald, logrotate, Docker) | ✅ |
| HTTPS with own certificate authority | ✅ |
| Secure session cookies (Secure, HttpOnly, SameSite) | ✅ |
| Persistence after reboot | ✅ |
| Local IPv4 / IPv6 validation | ✅ |

---

## 🚀 Reusable deploy workflow

[`.github/workflows/deploy-pi.yml`](.github/workflows/deploy-pi.yml) builds the project's images for `linux/arm64`, pushes them to GHCR and makes the Pi pull them. The deploy **does not start containers**, except for the Home-System itself (`homelab`); the containers of the other projects are started by the Home-System application.

```mermaid
flowchart LR
    A[git push to main] --> B[Build job<br/>QEMU + Buildx<br/>linux/arm64]
    B --> C[(GHCR<br/>:sha and :latest)]
    B --> D[Deploy job<br/>joins tailnet as tag:ci]
    D -->|SSH over Tailscale| E[Pi: forced command<br/>/opt/apps/deploy.sh]
    E --> F[docker compose pull<br/>up -d only for homelab]
    C -.-> F
    F -.-> G[Home-System app<br/>starts the containers]
```

### Usage

Create `.github/workflows/deploy.yml` in the project repository:

```yaml
name: Build and Deploy

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: read
  packages: write

jobs:
  deploy:
    uses: Digao791/Raspberry-Server/.github/workflows/deploy-pi.yml@main
    with:
      deploy-target: <project-folder>
      images: |
        [
          { "name": "<project>-api", "dockerfile": "infra/Dockerfile.api" },
          { "name": "<project>-web", "dockerfile": "infra/Dockerfile.web" }
        ]
    secrets: inherit
```

### Inputs

| Input | Required | Default | Description |
|---|:---:|---|---|
| `deploy-target` | ✅ | | Folder of the project on the Pi (`/home/homelab/<deploy-target>/compose.yml`) |
| `images` | | `[]` | JSON list of `{ "name", "dockerfile", "context"? }`. Empty = deploy only |
| `platforms` | | `linux/arm64` | Build platforms |
| `registry-owner` | | repository owner, lowercase | GHCR namespace |
| `tailscale-tags` | | `tag:ci` | Tags of the ephemeral Tailscale node |
| `deploy` | | `true` | `false` = build and push only (the Pi does not pull) |

### Secrets (in the calling repository)

| Secret | Description |
|---|---|
| `TS_OAUTH_CLIENT_ID` / `TS_OAUTH_SECRET` | Tailscale OAuth client allowed to create `tag:ci` nodes |
| `PI_SSH_KEY` | Private Ed25519 deploy key (its public half is restricted on the Pi with `command="/opt/apps/deploy.sh"`) |
| `PI_USER` / `PI_HOST` | SSH user and the Pi's tailnet name or address |
| `PI_KNOWN_HOSTS` | *Optional.* Pi host key line, so the runner verifies the host instead of trusting it on first use |

### Installing or updating the deploy script on the Pi

`scripts/deploy.sh` is the source of `/opt/apps/deploy.sh`. Copy it to the Pi and install it:

```bash
scp scripts/deploy.sh homelab@homelab.local:/tmp/deploy.sh
ssh homelab@homelab.local 'bash -n /tmp/deploy.sh && install -m 755 /tmp/deploy.sh /opt/apps/deploy.sh && rm /tmp/deploy.sh'
```

### Adding a new project to the Pi

1. On the Pi, create `/home/homelab/<project>/compose.yml` using `image: ghcr.io/digao791/<image>:latest`.
2. Add the secrets above to the project repository.
3. Add the workflow above with `deploy-target: <project>`.
4. If the project must be reachable on the LAN, allow its port in UFW and in `ALLOWED_PORTS` of `/etc/homelab/firewall/docker-firewall.sh`.
5. Deploys only pull the images. Start the containers from the Home-System application (or by hand with `docker compose up -d` in the project folder).

---

## 🌐 Publishing a project under its own name

Projects are not given their own ports. Each one is served on **443 of the Home-System Nginx** under a local name, for example `https://finance.local` (Section 13 of the documentation):

1. `docker network create proxy` once on the Pi. Only the web container of each project joins it.
2. In the project repository, keep production files in `infra/deploy/` (`compose.yml` without `ports:`, unique `container_name` values, `nginx.conf`, `Dockerfile.web`).
3. Add `server` blocks for `<name>.local` in the Home-System Nginx, using `resolver 127.0.0.11` and a variable in `proxy_pass` so a stopped project never stops the Home-System.
4. Add `DNS.N=<name>.local` to the certificate and reissue it with the same CA.
5. Announce the name with a systemd service running `avahi-publish -a -R <name>.local <PI_LAN_IP>`.

### Automated: `scripts/add-project.sh`

Steps 1 and 3 to 5 above (plus copying the compose file) are done on the Pi by one script, from the project name. It is idempotent, backs up every file it touches and restores them all if any step fails (for example `nginx -t`).

```bash
scp scripts/add-project.sh homelab@homelab.local:~/          # from the PC
sudo bash ~/add-project.sh <project> Digao791/<Repo> --dry-run   # on the Pi: preview
sudo bash ~/add-project.sh <project> Digao791/<Repo>             # apply
```

| Argument | Meaning |
|---|---|
| `<project>` | Folder `/home/homelab/<project>/`, deploy target and name `<project>.local` |
| `<compose-source>` | Local file, `Owner/Repo` (uses `infra/deploy/compose.yml` on `main`), `Owner/Repo@branch` or a raw URL |
| `--host <name>` | Local name if different from the folder (`--host finance` → `finance.local`) |
| `--upstream <name:port>` | Container that receives the traffic (default `<project>-web:80`) |
| `--ip <address>` | LAN address for mDNS (default: detected) |
| `--start` | Also start the containers (default: images only, the Home-System starts them) |
| `--dry-run` | Show the changes without applying them |

It asks for the CA key passphrase when the certificate must be reissued.

> **Naming rule.** Repository name in lower case = image prefix = folder on the Pi = `deploy-target` = web `container_name` (`<name>-web`) = `<name>.local`. The Home-System fills the address from the image name, and `add-project.sh <name> Digao791/<Repo>` then needs neither `--host` nor `--upstream`.

> **No Home-System labels on projects.** Only the Home-System containers carry `homesystem.protected=true`, which locks them in the dashboard. Personal projects carry no `homesystem.*` label, so they can be started and stopped from the Home-System.

> Use `<name>.local`, not `<name>.homelab.local`. On the Windows PC, `finance.homelab.local` did not resolve while `finance.local` did. Microsoft does not document this limit, but it is widely reported, RFC 6762 recommends a flat `.local` namespace, and Linux `nss-mdns` rejects names with more than two labels by default.

## 🔒 Tailscale lock-down

The tailnet is used **only** by deployments. Two independent layers enforce it:

| File | Where it goes | What it does |
|---|---|---|
| [`tailscale/policy.hujson`](tailscale/policy.hujson) | Tailscale admin console → Access controls | Only `tag:ci` may reach the Pi, and only on TCP 22. Includes tests |
| [`tailscale/tailscale-lockdown.nft`](tailscale/tailscale-lockdown.nft) | `/etc/homelab/tailscale-lockdown.nft` | nftables table that accepts only TCP 22 on `tailscale0`, before Tailscale's and Docker's rules |
| [`tailscale/homelab-tailnet-firewall.service`](tailscale/homelab-tailnet-firewall.service) | `/etc/systemd/system/` | Loads the table at every boot, before `tailscaled` and `docker` |

```bash
sudo install -D -m 0644 tailscale/tailscale-lockdown.nft /etc/homelab/tailscale-lockdown.nft
sudo install -m 0644 tailscale/homelab-tailnet-firewall.service /etc/systemd/system/
sudo nft -c -f /etc/homelab/tailscale-lockdown.nft
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-tailnet-firewall.service
```

> Apply these from the LAN (`ssh homelab@homelab.local`), never over the tailnet.

---

## 🗂️ Repository layout

```text
.
├── .github/workflows/deploy-pi.yml   # reusable build + deploy workflow
├── docs/
│   ├── HomeLab-Raspberry-Pi-Documentation.pdf
│   ├── HomeLab-Raspberry-Pi-Documentation.docx
│   ├── diagrams/                     # Graphviz sources (.dot) and PNG diagrams
│   └── build/                        # scripts that generate the Word document
├── scripts/
│   ├── add-project.sh                # publish a new project at https://<name>.local
│   ├── collect-pi-config.sh          # read-only collection of the Pi's configuration
│   └── deploy.sh                     # /opt/apps/deploy.sh: forced command of the deploy key
└── tailscale/                        # tailnet policy + local nftables lock-down
```

## 🔄 Keeping the documentation up to date

```bash
# 1. On the Pi: collect the current configuration (read-only)
sudo bash scripts/collect-pi-config.sh > pi-config.txt 2>&1

# 2. Update docs/build/content*.js, re-render changed diagrams and rebuild the document
dot -Tpng -Gdpi=200 docs/diagrams/02-network.dot -o docs/diagrams/02-network.png
cd docs/build && npm install docx
node build.js ../HomeLab-Raspberry-Pi-Documentation.docx && python3 fixbdr.py ../HomeLab-Raspberry-Pi-Documentation.docx
soffice --headless --convert-to pdf --outdir .. ../HomeLab-Raspberry-Pi-Documentation.docx
```

Never commit `pi-config.txt`: it contains network identifiers.

## ⚠️ Public repository

This repository is public. The LAN range, IPv6 prefix, Wi-Fi name and tailnet address are replaced by placeholders (`<LAN_SUBNET>`, `<IPV6_PREFIX>`, `<WIFI_SSID>`, `<PI_TAILNET_IP>`), and no passwords, private keys or tokens are stored here. Secrets live only on the Pi and in GitHub Actions secrets.

## 🔗 Related

- [Home-Server](https://github.com/Digao791/Home-Server) · the Home-System dashboard deployed on this Pi
