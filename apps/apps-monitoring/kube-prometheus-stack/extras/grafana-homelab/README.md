# Grafana « Homelab » as code

Dashboards et alerting du dossier Grafana **Homelab**, provisionnés par les sidecars du chart
`kube-prometheus-stack` (config dans `values-apps/monitoring/kube-prometheus-stack/values.yaml`).

| Fichier | Contenu | Découvert par |
|---|---|---|
| `dashboard-apps-overview.yaml` | Dashboard *Apps overview* (`homelab-apps`) | label `grafana_dashboard=1`, annotation `grafana_folder=Homelab` |
| `dashboard-cluster-talos.yaml` | Dashboard *Cluster Talos* (`homelab-cluster-talos`) | idem |
| `dashboard-proxmox.yaml` | Dashboard *Proxmox* (`homelab-proxmox`) : nœuds, VM, stockages, SMART/températures de pve01/pve02 | idem |
| `dashboard-raspberry.yaml` | Dashboard *Raspberry Pi* (`homelab-raspberry`) : raspb-home-01 (Home Assistant), sous-tension, température, carte SD | idem |
| `dashboard-nas.yaml` | Dashboard *NAS Asustor* (`homelab-nas`) : RAID, SMART/températures des disques, volume1, Garage (S3) | idem |
| `dashboard-llm.yaml` | Dashboard *LLM-01* (`homelab-llm`) : llm-01 (Ollama), GPU GTX 1060 (utilisation, VRAM, température, conso), CPU/RAM/disque, SMART, MAJ apt / reboot requis | idem |
| `dashboard-cloudflare.yaml` | Dashboard *Cloudflare* (`homelab-cloudflare`) : attaques bloquées, trafic, erreurs, tunnel | idem |
| `dashboard-qbittorrent.yaml` | Dashboard *qBittorrent* (`homelab-qbittorrent`) : connexion, erreurs, envoi, espace libre, débits, ratio, seeders/leechers. Adapté du dashboard de qbittorrent-exporter | idem |
| `alerting-homelab.yaml` | 58 règles d'alerte (dont 11 Proxmox `homelab-proxmox`, 7 Raspberry Pi `homelab-raspberry`, 9 NAS/Garage `homelab-nas`, 8 Cloudflare `homelab-cloudflare`, 4 Velero `homelab-velero`, 5 qBittorrent `homelab-qbittorrent`), contact point `discord`, notification policy, template `homelab-discord` | label `grafana_alert=1` |
| `grafana-discord-webhook-sealed.yaml` | SealedSecret du webhook Discord (à créer, voir ci-dessous) | env `DISCORD_WEBHOOK_URL` |
| `garage-metrics-token-sealed.yaml` | SealedSecret du `metrics_token` de Garage (scrape `/metrics`) | `prometheusSpec.secrets` → `/etc/prometheus/secrets/garage-metrics-token/token` |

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
   GRAFANA_TOKEN=<token SA> ./export.sh   # exporte les dashboards Homelab, homelab-raspberry et les règles du dossier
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

## NAS Asustor (AS6302T, 192.168.1.88)

ADM 5 (pas de paquet node-exporter, pas de root en SSH) : les exporters tournent en conteneurs, déployés
avec Portainer CE (App Central d'ADM). Trois jobs Prometheus dans les values :

| Job | Source | Contenu |
|---|---|---|
| `nas-node` | conteneur `node-exporter`, `:9100` | CPU/RAM, `/volume1`, RAID (`node_md_*`, md1 = données, md0/md126 = système/swap), I/O, températures CPU |
| `nas-smartctl` | conteneur `smartctl-exporter` (privilégié), `:9633`, scrape toutes les 2 min | SMART des 2 WD Red (statut, température, secteurs réalloués/en attente, CRC) |
| `garage` | API admin de Garage (stack `GarageFS`), `:3903` | santé du cluster, requêtes/erreurs/latence S3, resync des blocs. Bearer `metrics_token` (SealedSecret ci-dessus) |

Stack Portainer **monitoring** (Stacks > Add stack > Web editor) :

```yaml
services:
  node-exporter:
    image: quay.io/prometheus/node-exporter:v1.9.1
    container_name: node-exporter
    restart: unless-stopped
    network_mode: host
    pid: host
    command:
      - --path.rootfs=/host
      - --web.listen-address=:9100
    volumes:
      - /:/host:ro

  smartctl-exporter:
    image: prometheuscommunity/smartctl-exporter:v0.13.0
    container_name: smartctl-exporter
    restart: unless-stopped
    privileged: true
    user: root
    ports:
      - "9633:9633"
```

Le `metrics_token` vient de `/volume1/Docker/GarageFS/garage.toml` (section `[admin]`). S'il change, resceller :

```bash
ssh backupserveur.wallaby-marlin.ts.net "grep -E '^metrics_token' /volume1/Docker/GarageFS/garage.toml | cut -d'\"' -f2 | tr -d '\n'" \
| kubectl create secret generic garage-metrics-token -n observability --from-file=token=/dev/stdin --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml > garage-metrics-token-sealed.yaml
```

Si le pare-feu d'ADM est actif (Services > Pare-feu), autoriser 9100 et 9633 depuis les nœuds du cluster.

## LLM-01 (192.168.2.202, Ollama)

Ubuntu 26.04 bare metal (i7-6700, 18 Go, GTX 1060 6 Go). Tout passe par node-exporter, job `llm-node`
(`192.168.2.202:9100`, scrape 30 s) :

| Source | Contenu |
|---|---|
| paquet `prometheus-node-exporter` | CPU/RAM, `/`, I/O, réseau, températures `coretemp` |
| paquet `prometheus-node-exporter-collectors` (timers apt/smartmon/nvme) | `apt_upgrades_pending`, `node_reboot_required`, `smartmon_*` (WD10EZEX) |
| collecteur textfile `llm-01-nvidia-gpu.sh` → `/usr/local/sbin/node-exporter-nvidia-gpu.sh`, timer 15 s | `nvidia_gpu_*` (utilisation, VRAM, température, conso, ventilateur, fréquences) et `nvidia_gpu_smi_up` |

Pas d'exporteur GPU dans les dépôts Ubuntu : le script lit `nvidia-smi --query-gpu` et écrit
`/var/lib/prometheus/node-exporter/nvidia_gpu.prom`. `nvidia_gpu_smi_up 0` = nvidia-smi KO, en général
le pilote a été mis à jour et le reboot n'est pas encore fait (« Driver/library version mismatch »).

Installation (à refaire si la machine est réinstallée) :

```bash
sudo apt install -y prometheus-node-exporter prometheus-node-exporter-collectors
scp llm-01-nvidia-gpu.sh llm-01.wallaby-marlin.ts.net:/tmp/
ssh llm-01.wallaby-marlin.ts.net 'sudo install -m 755 /tmp/llm-01-nvidia-gpu.sh /usr/local/sbin/node-exporter-nvidia-gpu.sh'
```

`/etc/systemd/system/prometheus-node-exporter-nvidia-gpu.service` :

```ini
[Unit]
Description=Collect NVIDIA GPU metrics for prometheus-node-exporter

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/node-exporter-nvidia-gpu.sh
```

`/etc/systemd/system/prometheus-node-exporter-nvidia-gpu.timer` (puis `sudo systemctl daemon-reload && sudo systemctl enable --now prometheus-node-exporter-nvidia-gpu.timer`) :

```ini
[Unit]
Description=Run NVIDIA GPU metrics collection every 15 seconds

[Timer]
OnBootSec=30s
OnUnitActiveSec=15s
AccuracySec=1s

[Install]
WantedBy=timers.target
```

## Cloudflare (wheezy.fr / florianspk.fr)

| Source | Contenu |
|---|---|
| job `cloudflare` : [`cloudflare-exporter`](../../../cloudflare-exporter) (script maison, les exporters publics ignorent les zones gratuites) | requêtes, actions du pare-feu, pays, erreurs. Gauges sur 1 h et 24 h glissantes : pas de `rate()` ni `increase()` |
| Loki : logs JSON de `cloudflare-exporter` (`{app="cloudflare-exporter"} \| json \| event="firewall"`) | une ligne par requête arrêtée : IP, réseau (ASN), pays, site, chemin, navigateur. Sommer `count` et non les lignes : Cloudflare échantillonne pendant les rafales. Lu toutes les 5 min avec 2 min de décalage, l'heure réelle est dans le champ `time`. Conservé 7 jours (rétention Loki). Un redémarrage peut dupliquer ou perdre quelques minutes d'événements |
| job `kubernetes-pods` : cloudflared, `:2000` | connexions et requêtes du tunnel |

Token à créer **avant le merge** : Cloudflare > My Profile > API Tokens > Custom token, droit
*Zone > Analytics > Read*, limité aux deux domaines. Puis, avec le contexte kubectl du homelab :

```bash
read -rs CF && printf %s "$CF" | kubectl create secret generic cloudflare-exporter-token -n observability \
  --from-file=CF_API_TOKEN=/dev/stdin --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> ../../../cloudflare-exporter/extras/cloudflare-exporter-token-sealed.yaml
```

## qBittorrent (servarr)

Métriques via [`qbittorrent-exporter`](../../../../apps-dev/servarr/extras/qbittorrent-exporter) (martabal/qbittorrent-exporter),
namespace `servarr`, ServiceMonitor `release: kube-prometheus-stack`. Auth par la clé API de la WebUI (qBittorrent >= 5.2).

| Alerte | Seuil |
|---|---|
| qBittorrent injoignable | aucune métrique pendant 10 min (critical) |
| qBittorrent pas connecté | `connection_status` firewalled/disconnected pendant 15 min : redirection de port PIA perdue ou VPN coupé |
| Torrents en erreur | `error` / `missingFiles` pendant 15 min |
| qBittorrent n'envoie plus rien | 0 octet envoyé en 48 h alors que des torrents partagent (attend 48 h de données) |
| Disque presque plein | moins de 50 Go libres pendant 30 min |

Si la clé API est régénérée dans qBittorrent (Options > WebUI), resceller :

```bash
kubectl -n servarr exec deploy/servarr-qbittorrent -c servarr -- grep '^APIKey=' /config/qBittorrent/qBittorrent.conf \
| sed 's/^APIKey=//' | tr -d '\r\n' \
| kubectl create secret generic qbittorrent-exporter -n servarr --from-file=QBITTORRENT_API_KEY=/dev/stdin --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> ../../../../apps-dev/servarr/extras/qbittorrent-exporter/qbittorrent-exporter-sealed.yaml
```
