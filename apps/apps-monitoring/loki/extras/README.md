# Connexions des serveurs dans Loki

`auth-log-shipper` envoie à Loki les connexions SSH, console et Proxmox des serveurs hors cluster.
Un script Python sans dépendance (environ 26 Mo de RAM) : `pve01` n'a pas de marge pour un agent complet.

| Fichier | Rôle |
|---|---|
| `ingress-push.yaml` | `https://loki.wheezy.lab/loki/api/v1/push`, écriture seule. Sans authentification : une machine du réseau peut écrire de faux logs, mais pas lire |
| `auth-log-shipper.py` | l'agent, lancé par systemd |
| `auth-log-shipper-install.sh` | installe ou met à jour l'agent (hors GitOps) |

Installation ou mise à jour, depuis ce dossier :

```bash
scp auth-log-shipper.py auth-log-shipper-install.sh pve01:/tmp/ && ssh -t pve01 sudo bash /tmp/auth-log-shipper-install.sh
```

Le serveur doit accepter la route Tailscale `172.31.1.0/24` de pfSense : `sudo tailscale set --accept-routes=true`.

Labels Loki : `{job="auth-log", host, source="ssh|console|pve|pve-web|heartbeat"}`.

Alertes Grafana (groupe `homelab-auth`, dossier Homelab) :

- **Connexion inconnue à un serveur** : connexion réussie depuis une IP hors de la liste, écrite dans la requête de la règle.
- **Journal de connexions muet** : plus de heartbeat depuis 20 min.
