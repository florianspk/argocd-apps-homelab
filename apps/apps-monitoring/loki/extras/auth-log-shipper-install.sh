#!/usr/bin/env bash
# Installe auth-log-shipper sur un serveur Debian/Ubuntu/Proxmox. À lancer avec sudo, à côté de auth-log-shipper.py.
# Désinstaller : systemctl disable --now auth-log-shipper && rm -r /usr/local/lib/auth-log-shipper /etc/systemd/system/auth-log-shipper.service
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "À lancer avec sudo" >&2; exit 1; }
cd "$(dirname "$0")"
dir=/usr/local/lib/auth-log-shipper
install -d -m 755 "$dir"
install -m 755 auth-log-shipper.py "$dir/auth-log-shipper.py"
# CA interne « Kubernetes Ingress » (certificat public, expire en 11/2036)
cat > "$dir/ca.crt" <<'PEM'
-----BEGIN CERTIFICATE-----
MIIB0jCCAXigAwIBAgIUVK71d6ryJUaaoQjnoiMICCuarH0wCgYIKoZIzj0EAwIw
RzETMBEGA1UEChMKd2hlZXp5LmxhYjETMBEGA1UECxMKS3ViZXJuZXRlczEbMBkG
A1UEAxMSS3ViZXJuZXRlcyBJbmdyZXNzMB4XDTI2MTEyOTExMTYyMVoXDTM2MTEy
NjExMTYyMVowRzETMBEGA1UEChMKd2hlZXp5LmxhYjETMBEGA1UECxMKS3ViZXJu
ZXRlczEbMBkGA1UEAxMSS3ViZXJuZXRlcyBJbmdyZXNzMFkwEwYHKoZIzj0CAQYI
KoZIzj0DAQcDQgAEupdQJORgdp83wkFwOjE8aou3ZnmCOB3Q7SsH0kSuJQneLG7X
U4jY39AlKiQDLrxYonCn9jKA19qdA/z35N4QGaNCMEAwDgYDVR0PAQH/BAQDAgKk
MA8GA1UdEwEB/wQFMAMBAf8wHQYDVR0OBBYEFPKaQCzYmI4GXtOQ43u82y7nmK2g
MAoGCCqGSM49BAMCA0gAMEUCIQC2m9ZVj+O6TDaqaJe4A1gcpKb6+uEpe+UC4z4Z
WW4I+wIgNZEE+bm2NqbkgWOHl5APtrUeqrlnOPxFJUkMOgDbThs=
-----END CERTIFICATE-----
PEM
grep -qw loki.wheezy.lab /etc/hosts || echo "172.31.1.51 loki.wheezy.lab" >> /etc/hosts

cat > /etc/systemd/system/auth-log-shipper.service <<'UNIT'
[Unit]
Description=Envoi des connexions vers Loki
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 -I /usr/local/lib/auth-log-shipper/auth-log-shipper.py
Environment=LOKI_CA=/usr/local/lib/auth-log-shipper/ca.crt
DynamicUser=yes
SupplementaryGroups=systemd-journal
StateDirectory=auth-log-shipper
# Lecture de /var/log/pveproxy (Proxmox), réservé à www-data
AmbientCapabilities=CAP_DAC_READ_SEARCH
CapabilityBoundingSet=CAP_DAC_READ_SEARCH
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
MemoryMax=64M
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable auth-log-shipper
systemctl restart auth-log-shipper
sleep 4
systemctl --no-pager --lines=5 status auth-log-shipper
