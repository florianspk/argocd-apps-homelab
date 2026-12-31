# falco-triage

Trie les alertes Falco avant qu'elles arrivent sur Discord.

1. Le script lit les événements Falco dans Loki.
2. Un LLM local juge chaque événement. Il ne peut faire taire que les comportements déclarés.
3. En cas de doute, Claude donne un second avis (appels limités, mots de passe et jetons masqués autant que possible).
4. Le verdict part dans Loki (`{app="falco-triage"}`). Grafana alerte si ce n'est pas `normal`, et aussi
   quand un événement reste sans verdict.

Ce dépôt est public : la liste des comportements connus est dans `values-apps` (privé),
`monitoring/falco-triage/values.yaml`. Ne pas la mettre ici.

Hors Git pour l'instant : Falco, ses règles d'alerte Grafana et le dashboard Cybersécurité.
