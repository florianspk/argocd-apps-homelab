#!/usr/bin/env python3
"""Régénère extras/iptv-epg-channels.yaml (ConfigMap channels.xml pour iptv-org/epg).

Pour chaque tvg-id des playlists iptv-org, prend la première source EPG qui connaît
la chaîne (ordre de SOURCES) et garde le tvg-id tel quel comme xmltv_id : Jellyfin
associe alors les chaînes de la playlist au guide sans intervention.

Usage : python3 apps/apps-dev/iptv-epg/hack/build-channels.py
"""
import re
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

PLAYLISTS = [
    "https://iptv-org.github.io/iptv/countries/fr.m3u",
    "https://iptv-org.github.io/iptv/languages/fra.m3u",
]
RAW = "https://raw.githubusercontent.com/iptv-org/epg/master/sites"
SOURCES = [  # ordre de préférence
    # SFR : une image (paysage) et un résumé pour chaque programme
    f"{RAW}/tv.sfr.fr/tv.sfr.fr.channels.xml",
    # programme-tv.net : pas d'images (le parseur upstream n'en trouve plus), en complément
    f"{RAW}/programme-tv.net/programme-tv.net.channels.xml",
    # chaines-tv.orange.fr retiré : le site coupe les connexions du grabber (ECONNRESET)
]
OUT = Path(__file__).resolve().parent.parent / "extras" / "iptv-epg-channels.yaml"
HEADER = """\
# Chaînes dont iptv-org/epg récupère les programmes (monté dans /epg/public/channels.xml).
# xmltv_id = tvg-id exact des playlists iptv-org (fr.m3u / fra.m3u) : Jellyfin associe
# les chaînes tout seul. Source : SFR (images des programmes), sinon programme-tv.net.
# Régénérer : voir ../README.md
apiVersion: v1
kind: ConfigMap
metadata:
  name: iptv-epg-channels
  namespace: servarr
data:
  channels.xml: |
"""


def get(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=60) as r:
        return r.read()


ids = set()
for url in PLAYLISTS:
    ids |= set(re.findall(r'tvg-id="([^"]+)"', get(url).decode("utf-8")))

picked = {}
for url in SOURCES:
    for c in ET.fromstring(get(url)):
        x = c.get("xmltv_id")
        if x and x in ids and x not in picked:
            picked[x] = c

lines = ['<?xml version="1.0" encoding="UTF-8"?>', "<channels>"]
for x in sorted(picked, key=str.lower):
    c = picked[x]
    lines.append(
        f"  <channel site={quoteattr(c.get('site'))} site_id={quoteattr(c.get('site_id'))}"
        f" lang={quoteattr(c.get('lang') or 'fr')} xmltv_id={quoteattr(x)}>{escape(c.text or '')}</channel>"
    )
lines.append("</channels>")

OUT.write_text(HEADER + "".join(f"    {l}\n" for l in lines), encoding="utf-8")
print(f"{len(picked)} chaînes avec EPG sur {len(ids)} tvg-id -> {OUT}")
