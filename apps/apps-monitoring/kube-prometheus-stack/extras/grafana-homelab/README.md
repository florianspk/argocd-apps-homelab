# Grafana « Homelab » as code

Dashboards et alerting du dossier Grafana **Homelab**, provisionnés par les sidecars du chart
`kube-prometheus-stack` (config dans `values-apps/monitoring/kube-prometheus-stack/values.yaml`).

| Fichier | Contenu | Découvert par |
|---|---|---|
| `dashboard-apps-overview.yaml` | Dashboard *Apps overview* (`homelab-apps`) | label `grafana_dashboard=1`, annotation `grafana_folder=Homelab` |
| `dashboard-cluster-talos.yaml` | Dashboard *Cluster Talos* (`homelab-cluster-talos`) | idem |
| `dashboard-proxmox.yaml` | Dashboard *Proxmox* (`homelab-proxmox`) : nœuds, VM, stockages, SMART/températures de pve01/pve02 | idem |
| `dashboard-raspberry.yaml` | Dashboard *Raspberry Pi* (`homelab-raspberry`) : raspb-home-01 (Home Assistant), sous-tension, température, carte SD | idem |
| `alerting-homelab.yaml` | 30 règles d'alerte (dont 11 Proxmox `homelab-proxmox`, 7 Raspberry Pi `homelab-raspberry`), contact point `discord`, notification policy, template `homelab-discord` | label `grafana_alert=1` |
| `grafana-discord-webhook-sealed.yaml` | SealedSecret du webhook Discord (à créer, voir ci-dessous) | env `DISCORD_WEBHOOK_URL` |

> Les fichiers `.md` et `.sh` sont ignorés par Argo CD (source `directory`, seuls les YAML/JSON sont appliqués).

## Webhook Discord (une seule fois, avant le merge)

Le contact point lit `$DISCORD_WEBHOOK_URL`. Sans ce Secret, le pod Grafana ne démarre pas.

```bash
kubectl create secret generic grafana-discord-webhook -n observability \
  --from-literal=url='https://discord.com/api/webhooks/XXX/YYY' --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> grafana-discord-webhook-sealed.yaml
```

## Modifier un dashboard ou une alerte

Une fois provisionnés, ces objets sont **en lecture seule** dans l'UI Grafana.

1. Dans Grafana : *Save as* une copie (ou éditer l'alerte en copie), ajuster.
2. Mettre à jour la ressource source (uid identique), puis régénérer les ConfigMaps :
   ```bash
   GRAFANA_TOKEN=<token SA> ./export.sh   # exporte homelab-apps, homelab-cluster-talos, homelab-proxmox, homelab-raspberry et les règles du dossier
   ```
3. Supprimer la copie de travail dans Grafana, commit, push : Argo CD synchronise, les sidecars rechargent Grafana.

Le contact point, la policy et le template sont dans `alerting-homelab.yaml` (clé `homelab-notifications.json`) :
les modifier directement dans ce fichier. Les champs des règles (requêtes, annotations) ne sont **pas** interpolés
par Grafana ; dans les settings des contact points, un `$` littéral doit s'écrire `$$`.

## Proxmox (pve01 / pve02)

Deux sources Prometheus, jobs déclarés dans `values-apps/monitoring/kube-prometheus-stack/values.yaml` :

| Job | Source | Contenu |
|---|---|---|
| `pve` | [`pve-exporter`](../../../pve-exporter) (namespace `observability`), une cible par nœud, `cluster=1&node=1` | état nœuds/VM, CPU/RAM/disque/réseau par VM, stockages, onboot |
| `proxmox-node` | `prometheus-node-exporter` (paquet Debian) sur chaque hôte, `:9100` | SMART (timer `prometheus-node-exporter-smartmon`), températures, I/O disques |

Chaque cible du job `pve` expose la vue complète du cluster : dédoublonner par `id` (`max by (id)`) dans les requêtes.

Côté hôtes (hors GitOps) :

```bash
# Token API lecture seule (rôle PVEAuditor), scellé dans pve-exporter/extras/pve-exporter-token-sealed.yaml
pveum user add prometheus@pve
pveum acl modify / --users prometheus@pve --roles PVEAuditor
pveum user token add prometheus@pve exporter --privsep 1
pveum acl modify / --tokens 'prometheus@pve!exporter' --roles PVEAuditor
# Sur chaque nœud
apt install --no-install-recommends prometheus-node-exporter prometheus-node-exporter-collectors
```

## Raspberry Pi (raspb-home-01)

Pi 3B+ (Home Assistant en Docker) sur un autre site, joignable uniquement par Tailscale. Le cluster ne peut pas
le scraper : le Pi **pousse** ses métriques (job `rpi-node`, `instance=raspb-home-01`) en remote write vers
`https://prometheus.wheezy.lab/api/v1/write` (`enableRemoteWriteReceiver` dans les values).
L'alerte « Raspberry Pi muet » part en *no data* : c'est elle qui détecte un Pi éteint ou un lien coupé.

Côté Pi (hors GitOps) :

| Élément | Rôle |
|---|---|
| `sudo tailscale set --accept-routes=true` | route `172.31.1.0/24` annoncée par pfSense (sinon pas d'accès à l'ingress) |
| `/etc/hosts` : `172.31.1.51 prometheus.wheezy.lab` | le Pi ne résout pas `.lab` |
| `prometheus-node-exporter` (Debian) | métriques système + systemd (`docker.service`) |
| `prometheus` (Debian 2.42) en mode agent | `/etc/default/prometheus` (`--enable-feature=agent`), `/etc/prometheus/prometheus.yml`, CA `/etc/prometheus/wheezy-ca.crt` (« Kubernetes Ingress », expire 02/2027) |
| `rpi-throttled-textfile.timer` | `vcgencmd get_throttled` → `rpi_throttled{flag,when}` (sous-tension, bridage) |
