# iptv-epg

Guide TV (XMLTV) pour la TV en direct de Jellyfin, généré dans le cluster par
[iptv-org/epg](https://github.com/iptv-org/epg).

- Values Helm (app-template) : `values-apps` → `dev/iptv-epg/values.yaml`
- Chaînes : `extras/iptv-epg-channels.yaml` (ConfigMap `channels.xml`, montée dans le pod)
- Guide servi en interne : `http://iptv-epg.servarr.svc.cluster.local:3000/guide.xml`
  (récupéré chaque nuit à 4h et au démarrage du pod, 3 jours de programmes)
- Playlist numérotée façon TNT : `http://iptv-epg.servarr.svc.cluster.local:3000/m3u/tv.m3u`
  (conteneur `playlist`, ConfigMap `extras/iptv-epg-playlist.yaml`)

## Brancher Jellyfin

1. Tuner : **TV en direct → Tuners → M3U** :
   `http://iptv-epg.servarr.svc.cluster.local:3000/m3u/tv.m3u`
2. Guide : **TV en direct → Fournisseurs de données du guide → XMLTV** :
   `http://iptv-epg.servarr.svc.cluster.local:3000/guide.xml`
3. Tâches planifiées → **Actualiser le guide**.

Les `xmltv_id` de `channels.xml` sont exactement les `tvg-id` des playlists iptv-org
(`TF1.fr@SD`, `France2.fr@SD`...) : Jellyfin associe les chaînes sans intervention.

## Ordre des chaînes (numéros)

Jellyfin trie les chaînes par numéro, et la playlist iptv-org n'en a pas (ordre alphabétique).
Le conteneur `playlist` relit `fr.m3u` toutes les 6 h et ajoute un `tvg-chno` à chaque chaîne :

- `channel-order.txt` (dans `extras/iptv-epg-playlist.yaml`) : une ligne `<numéro> <tvg-id>` ;
- les chaînes absentes de la liste sont numérotées à partir de 100.

Pour changer l'ordre, modifier `channel-order.txt` (PR). Le pod redémarre seul (Reloader),
puis lancer **Actualiser le guide** dans Jellyfin.

## Mettre à jour la liste des chaînes du guide

```sh
python3 apps/apps-dev/iptv-epg/hack/build-channels.py
```

Le script prend tous les `tvg-id` des playlists `fr.m3u` et `fra.m3u`, et pour chacun la
première source qui le connaît : SFR (image et résumé pour chaque programme), puis
programme-tv.net (sans images). Orange est exclu : le site coupe les connexions du grabber.
Le pod redémarre tout seul quand la ConfigMap change (Reloader).

Logos des chaînes : ils viennent du `tvg-logo` de la playlist et du `<icon>` du guide.

## Mises à jour de l'image

Upstream ne publie que `ghcr.io/iptv-org/epg:master`. La values fige
`master@sha256:<digest>` et Renovate (renovate.json de values-apps) ouvre au plus une PR
par semaine (lundi matin) avec le nouveau digest. À merger si un site source a cassé
(programmes vides dans les logs du pod : `ERR` ou `(0 programs)`).
