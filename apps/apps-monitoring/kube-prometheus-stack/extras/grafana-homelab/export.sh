#!/usr/bin/env bash
# Ré-exporte depuis Grafana les dashboards Homelab et les règles du dossier Homelab,
# puis régénère les ConfigMaps de ce dossier. Le contact point / la policy / le template
# (clé homelab-notifications.json) sont conservés tels quels depuis le ConfigMap existant.
#
# Usage : GRAFANA_TOKEN=<token service account> [GRAFANA_URL=https://grafana.wheezy.lab] ./export.sh
set -euo pipefail

GRAFANA_URL="${GRAFANA_URL:-https://grafana.wheezy.lab}"
: "${GRAFANA_TOKEN:?GRAFANA_TOKEN requis}"
cd "$(dirname "$0")"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export KUBECONFIG=/dev/null   # génération 100 % locale, aucun accès cluster

api() { curl -fsS -H "Authorization: Bearer ${GRAFANA_TOKEN}" "${GRAFANA_URL}$1"; }

dashboard() { # uid fichier-json nom-configmap fichier-yaml
  api "/api/dashboards/uid/$1" | jq '.dashboard | del(.id, .version)' > "$tmp/$2"
  kubectl create configmap "$3" --from-file="$tmp/$2" --dry-run=client -o yaml \
    | kubectl label --local -f - grafana_dashboard=1 -o yaml \
    | kubectl annotate --local -f - grafana_folder=Homelab -o yaml \
    | sed '/creationTimestamp: null/d' > "$4"
  echo "✓ $4"
}

dashboard homelab-apps          apps-overview.json  grafana-dashboard-homelab-apps          dashboard-apps-overview.yaml
dashboard homelab-cluster-talos cluster-talos.json  grafana-dashboard-homelab-cluster-talos dashboard-cluster-talos.yaml
dashboard homelab-proxmox       proxmox.json        grafana-dashboard-homelab-proxmox       dashboard-proxmox.yaml
dashboard homelab-raspberry     raspberry-pi.json   grafana-dashboard-homelab-raspberry     dashboard-raspberry.yaml
dashboard homelab-nas           nas.json            grafana-dashboard-homelab-nas           dashboard-nas.yaml
dashboard homelab-llm           llm.json            grafana-dashboard-homelab-llm           dashboard-llm.yaml
dashboard homelab-cloudflare    cloudflare.json     grafana-dashboard-homelab-cloudflare    dashboard-cloudflare.yaml
dashboard homelab-qbittorrent   qbittorrent.json    grafana-dashboard-homelab-qbittorrent   dashboard-qbittorrent.yaml

api "/api/v1/provisioning/alert-rules/export?folderUid=homelab&format=json" > "$tmp/homelab-rules.json"
yq -r '.data."homelab-notifications.json"' < alerting-homelab.yaml > "$tmp/homelab-notifications.json"
kubectl create configmap grafana-alerting-homelab \
    --from-file="$tmp/homelab-rules.json" --from-file="$tmp/homelab-notifications.json" \
    --dry-run=client -o yaml \
  | kubectl label --local -f - grafana_alert=1 -o yaml \
  | sed '/creationTimestamp: null/d' > alerting-homelab.yaml
echo "✓ alerting-homelab.yaml ($(jq '[.groups[].rules[]] | length' "$tmp/homelab-rules.json") règles)"
