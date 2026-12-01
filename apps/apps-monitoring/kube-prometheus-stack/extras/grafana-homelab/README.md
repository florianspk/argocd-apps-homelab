# Grafana « Homelab » as code

Dashboards et alerting du dossier Grafana **Homelab**, provisionnés par les sidecars du chart
`kube-prometheus-stack` (config dans `values-apps/monitoring/kube-prometheus-stack/values.yaml`).

| Fichier | Contenu | Découvert par |
|---|---|---|
| `dashboard-apps-overview.yaml` | Dashboard *Apps overview* (`homelab-apps`) | label `grafana_dashboard=1`, annotation `grafana_folder=Homelab` |
| `dashboard-cluster-talos.yaml` | Dashboard *Cluster Talos* (`homelab-cluster-talos`) | idem |
| `alerting-homelab.yaml` | 11 règles d'alerte, contact point `discord`, notification policy, template `homelab-discord` | label `grafana_alert=1` |
| `grafana-discord-webhook-sealed.yaml` | SealedSecret du webhook Discord (à créer, voir ci-dessous) | env `DISCORD_WEBHOOK_URL` |
| `grafana-mcp-sa-token-sealed.yaml` | SealedSecret `grafana-mcp-sa-token` (clé `token`) : token du service account `mcp` (Editor) utilisé par le MCP Grafana et `export.sh` | aucun pod, copie de sauvegarde |

> Les fichiers `.md` et `.sh` sont ignorés par Argo CD (source `directory`, seuls les YAML/JSON sont appliqués).

## Webhook Discord (une seule fois, avant le merge)

Le contact point lit `$DISCORD_WEBHOOK_URL`. Sans ce Secret, le pod Grafana ne démarre pas.

```bash
kubectl create secret generic grafana-discord-webhook -n observability \
  --from-literal=url='https://discord.com/api/webhooks/XXX/YYY' --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> grafana-discord-webhook-sealed.yaml
```

## Token du service account MCP

Le service account `mcp` vit dans la base Grafana (persistante sur le PVC `kube-prometheus-stack-grafana`) :
Grafana ne sait pas provisionner de service account par fichier, et un token ne peut pas être réimporté
avec une valeur choisie. Ce SealedSecret est donc une **sauvegarde du token**, pas un mécanisme de recréation.
Si la base est perdue, recréer le service account dans l'UI, puis resceller le nouveau token :

```bash
kubectl create secret generic grafana-mcp-sa-token -n observability \
  --from-literal=token='glsa_…' --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> grafana-mcp-sa-token-sealed.yaml
```

Relire le token (pour l'extension Grafana de Claude ou `export.sh`) :

```bash
kubectl -n observability get secret grafana-mcp-sa-token -o jsonpath='{.data.token}' | base64 -d
```

## Modifier un dashboard ou une alerte

Une fois provisionnés, ces objets sont **en lecture seule** dans l'UI Grafana.

1. Dans Grafana : *Save as* une copie (ou éditer l'alerte en copie), ajuster.
2. Mettre à jour la ressource source (uid identique), puis régénérer les ConfigMaps :
   ```bash
   GRAFANA_TOKEN=<token SA> ./export.sh   # exporte homelab-apps, homelab-cluster-talos et les règles du dossier
   ```
3. Supprimer la copie de travail dans Grafana, commit, push : Argo CD synchronise, les sidecars rechargent Grafana.

Le contact point, la policy et le template sont dans `alerting-homelab.yaml` (clé `homelab-notifications.json`) :
les modifier directement dans ce fichier. Les champs des règles (requêtes, annotations) ne sont **pas** interpolés
par Grafana ; dans les settings des contact points, un `$` littéral doit s'écrire `$$`.
