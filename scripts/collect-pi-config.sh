#!/usr/bin/env bash
# READ-ONLY collection of the Raspberry Pi configuration, used to keep the documentation up to date.
# Changes nothing. Never reads private keys, passwords, .env files or container environment variables.
# Usage:  sudo bash collect-pi-config.sh > pi-config.txt 2>&1
# Review the output before sharing it and never commit it: it contains network identifiers.

sec() { echo; echo "==================== $* ===================="; }
run() { echo "\$ $*"; "$@" 2>&1; echo; }

sec "SYSTEM"
run cat /etc/os-release
run uname -a
run cat /proc/device-tree/model
run uptime
run free -h
run df -hT -x tmpfs -x devtmpfs
run lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL
run vcgencmd measure_temp
run vcgencmd get_throttled
run hostnamectl
run timedatectl

sec "BOOT / FIRMWARE"
for f in /boot/firmware/config.txt /boot/config.txt; do [ -f "$f" ] && run grep -vE '^\s*(#|$)' "$f"; done
for f in /boot/firmware/cmdline.txt /boot/cmdline.txt; do [ -f "$f" ] && run cat "$f"; done

sec "PERIPHERALS"
run lsusb
run ls -l /dev/serial* /dev/video* /dev/i2c* /dev/spidev* /dev/gpiochip*
run lsmod
run cat /etc/fstab

sec "NETWORK"
run ip -br addr
run ip route
run ip -6 route
run cat /etc/resolv.conf
run ls /etc/netplan /etc/NetworkManager/system-connections /etc/systemd/network
run nmcli -t device status
run iwconfig
run grep -vE '^\s*(#|$)' /etc/dhcpcd.conf
run cat /etc/hosts

sec "OPEN PORTS"
run ss -tulpn

sec "SSH"
run sshd -T
run ls -la /etc/ssh/sshd_config.d/
run bash -c 'for u in /root /home/*; do f="$u/.ssh/authorized_keys"; [ -f "$f" ] && echo "$f: $(wc -l < "$f") key(s), types: $(awk "{print \$1}" "$f" | sort | uniq -c | tr "\n" " ")"; done'

sec "UFW / FIREWALL"
run ufw status verbose
run ufw status numbered
run grep -E '^(IPV6|DEFAULT_)' /etc/default/ufw
run cat /etc/ufw/after.rules
run cat /etc/ufw/after6.rules
run iptables -S
run ip6tables -S
run iptables -S DOCKER-USER
run nft list ruleset

sec "FAIL2BAN"
run fail2ban-client status
run bash -c 'for j in $(fail2ban-client status | sed -n "s/.*Jail list:\s*//p" | tr "," " "); do fail2ban-client get $j bantime; fail2ban-client get $j findtime; fail2ban-client get $j maxretry; done'
run bash -c 'cat /etc/fail2ban/jail.local /etc/fail2ban/jail.d/*.conf 2>/dev/null | grep -vE "^\s*(#|$)"'

sec "APPARMOR"
run aa-status
run cat /sys/module/apparmor/parameters/enabled

sec "KERNEL HARDENING (sysctl)"
run bash -c 'ls /etc/sysctl.d/; cat /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null | grep -vE "^\s*(#|$)"'
run sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.all.accept_redirects net.ipv4.conf.all.send_redirects net.ipv4.conf.all.accept_source_route net.ipv4.tcp_syncookies net.ipv4.icmp_echo_ignore_broadcasts net.ipv4.ip_forward net.ipv6.conf.all.accept_ra net.ipv6.conf.all.accept_redirects kernel.kptr_restrict kernel.dmesg_restrict kernel.randomize_va_space kernel.yama.ptrace_scope fs.protected_hardlinks fs.protected_symlinks fs.suid_dumpable kernel.unprivileged_bpf_disabled

sec "AUTOMATIC UPDATES"
run bash -c 'grep -vE "^\s*(//|$)" /etc/apt/apt.conf.d/20auto-upgrades /etc/apt/apt.conf.d/50unattended-upgrades /etc/apt/apt.conf.d/52* 2>/dev/null'
run systemctl status unattended-upgrades --no-pager
run systemctl list-timers --all --no-pager

sec "LOGS / ROTATION"
run bash -c 'grep -vE "^\s*(#|$)" /etc/logrotate.conf; ls /etc/logrotate.d/'
run bash -c 'grep -vE "^\s*(#|$)" /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf 2>/dev/null'
run journalctl --disk-usage
run cat /etc/docker/daemon.json

sec "SERVICES"
run systemctl list-units --type=service --state=running --no-pager
run systemctl list-unit-files --state=enabled --no-pager
run systemctl list-timers --no-pager
run crontab -l
run ls /etc/cron.d

sec "DOCKER"
run docker version --format '{{.Server.Version}}'
run docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}\t{{.Networks}}'
run docker network ls
run docker volume ls
run docker compose ls
run bash -c 'docker ps -q | xargs -r docker inspect --format "{{.Name}} restart={{.HostConfig.RestartPolicy.Name}} readonly={{.HostConfig.ReadonlyRootfs}} privileged={{.HostConfig.Privileged}} user={{.Config.User}} secopt={{.HostConfig.SecurityOpt}} capdrop={{.HostConfig.CapDrop}} labels_project={{index .Config.Labels \"com.docker.compose.project.working_dir\"}}"'

sec "HTTPS / OWN CA (public certificates only, never keys)"
run bash -c 'ls -la /usr/local/share/ca-certificates/ /etc/ssl/certs | head -5; ls /usr/local/share/ca-certificates/'
run bash -c 'for c in $(find /etc /opt /srv /home -maxdepth 6 \( -name "*.crt" -o -name "*.pem" \) -not -path "*/ssl/certs/*" -not -iname "*key*" 2>/dev/null | head -20); do echo "--- $c"; openssl x509 -in "$c" -noout -subject -issuer -dates -ext subjectAltName,basicConstraints 2>/dev/null; done'
run bash -c 'ls /etc/nginx/sites-enabled /etc/caddy 2>/dev/null; grep -rhE "ssl_|listen|server_name|add_header|proxy_cookie|tls" /etc/nginx/sites-enabled /etc/nginx/conf.d /etc/caddy 2>/dev/null'

sec "IPv4/IPv6 VALIDATION"
run bash -c 'ip -4 addr show scope global; ip -6 addr show scope global'
run ping -c1 -W2 1.1.1.1
run ping -6 -c1 -W2 2606:4700:4700::1111

sec "USERS"
run bash -c 'getent passwd | awk -F: "\$3>=1000 && \$3<65534 {print \$1, \$7}"'
run getent group sudo docker

sec "CUSTOM SCRIPTS"
run bash -c 'ls -la /usr/local/bin /usr/local/sbin /opt /srv 2>/dev/null'
echo "END"
