# garmin-grafana

Données santé et sport de Garmin Connect dans Grafana, avec [garmin-grafana](https://github.com/arpanghosh8453/garmin-grafana).

| Élément | Où |
|---|---|
| Values (InfluxDB 1.11 + fetcher, app-template) | `values-apps/monitoring/garmin-grafana/values.yaml` |
| Datasource *Garmin Stats* (uid `garmin_influxdb`) + plugin `marcusolsson-hourly-heatmap-panel` | `values-apps/monitoring/kube-prometheus-stack/values.yaml` |
| Dashboard *Garmin* (`homelab-garmin`), dossier Grafana **Garmin** | `extras/dashboard-garmin.yaml` |

Le fetcher interroge Garmin Connect toutes les 5 min et écrit dans InfluxDB (`GarminStats`, sans auth,
ClusterIP uniquement). Il utilise l'API **non officielle** : Garmin peut la casser ou limiter le débit (429).

## Premier login (une fois, puis à l'expiration du token, environ 1 an)

Sans token dans le PVC `garmin-grafana-tokens`, le fetcher demande les identifiants sur un terminal
et redémarre en boucle (CrashLoopBackOff). C'est normal avant cette étape.

Le PVC est RWO et Argo CD (selfHeal) garde le fetcher à 1 replica : le pod de login est donc placé
sur le **même nœud** que le fetcher (un volume RWO peut être monté par plusieurs pods d'un même nœud).

```bash
NODE=$(kubectl -n observability get pod -l app.kubernetes.io/controller=fetcher -o jsonpath='{.items[0].spec.nodeName}')
```

```bash
kubectl -n observability run garmin-auth --rm -it --restart=Never \
  --image=ghcr.io/arpanghosh8453/garmin-fetch-data:v0.6.0 \
  --overrides='{"spec":{"nodeName":"'"$NODE"'","securityContext":{"runAsUser":1000,"runAsGroup":1000,"fsGroup":1000},
    "containers":[{"name":"garmin-auth","image":"ghcr.io/arpanghosh8453/garmin-fetch-data:v0.6.0",
    "stdin":true,"tty":true,"command":["python","garmin_grafana/garmin_fetch.py"],
    "env":[{"name":"TOKEN_DIR","value":"/home/appuser/.garminconnect"},
           {"name":"INFLUXDB_HOST","value":"garmin-grafana"},
           {"name":"INFLUXDB_DATABASE","value":"GarminStats"},
           {"name":"USER_TIMEZONE","value":"Europe/Paris"}],
    "volumeMounts":[{"name":"tokens","mountPath":"/home/appuser/.garminconnect"}]}],
    "volumes":[{"name":"tokens","persistentVolumeClaim":{"claimName":"garmin-grafana-tokens"}}]}}'
```

Saisir l'email, le mot de passe (affiché en clair) et le code MFA. Une fois `Oauth tokens stored in ...`
affiché, `Ctrl+C` (le pod est supprimé), puis :

```bash
kubectl -n observability rollout restart deploy garmin-grafana-fetcher
```

Le log du fetcher doit afficher `Login to Garmin Connect successful using stored session tokens.`
Éviter les essais ratés à répétition : Garmin bloque (429) pendant un moment.

## Historique

Au démarrage normal, seuls les jours récents sont récupérés. Pour remonter plus loin (bulk, lent :
5 s par appel), lancer le même pod `garmin-auth` en ajoutant `MANUAL_START_DATE=YYYY-MM-DD`
(et éventuellement `MANUAL_END_DATE`) dans `env`.

## Reconnexion automatique (optionnel)

Uniquement si la MFA est **désactivée** sur le compte : un Secret `garmin-grafana-credentials`
(`GARMINCONNECT_EMAIL`, `GARMINCONNECT_BASE64_PASSWORD` = mot de passe en base64), lu en `optional`
par le fetcher, permet de refaire le login seul.

```bash
kubectl create secret generic garmin-grafana-credentials -n observability \
  --from-literal=GARMINCONNECT_EMAIL='...' \
  --from-literal=GARMINCONNECT_BASE64_PASSWORD="$(printf '%s' 'motdepasse' | base64)" \
  --dry-run=client -o yaml \
| kubeseal --controller-namespace kube-system --controller-name sealed-secrets -o yaml \
> extras/garmin-grafana-credentials-sealed.yaml
```

## Mettre à jour le dashboard

Source : `Grafana_Dashboard/Garmin-Grafana-Dashboard.json` du repo upstream (même tag que l'image).
Remplacer `${DS_GARMIN_STATS}` par `garmin_influxdb`, retirer `__inputs`/`__requires`, garder
`uid: homelab-garmin`, puis régénérer le ConfigMap (JSON minifié : > 256 Ko indenté, d'où le
`serverSideApply` dans `prd/config.json`).
