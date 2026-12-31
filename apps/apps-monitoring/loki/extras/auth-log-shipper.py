#!/usr/bin/env python3
"""Envoie à Loki les connexions d'un serveur (SSH, console, Proxmox). Bibliothèque standard uniquement.

Labels : job="auth-log", host, source = ssh | console | pve | pve-web | heartbeat.
Le heartbeat permet d'alerter si l'agent est coupé, premier réflexe d'un intrus.
"""
import json
import os
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

URL = os.environ.get("LOKI_URL", "https://loki.wheezy.lab/loki/api/v1/push")
CA = os.environ.get("LOKI_CA")
CURSOR = os.path.join(os.environ.get("STATE_DIRECTORY", "."), "cursor")
PVE_LOG = os.environ.get("PVE_ACCESS_LOG", "/var/log/pveproxy/access.log")
HEARTBEAT = int(os.environ.get("HEARTBEAT", "300"))
HOST = socket.gethostname().split(".")[0]
SOURCES = {"sshd": "ssh", "sshd-session": "ssh", "login": "console", "pvedaemon": "pve"}
TLS = ssl.create_default_context(cafile=CA) if URL.startswith("https") else None


def push(source, line, ts=None):
    """Bloque jusqu'à la livraison : le journal sert de tampon si Loki est coupé."""
    stream = {"job": "auth-log", "host": HOST, "source": source}
    body = json.dumps({"streams": [{"stream": stream, "values": [[str(ts or time.time_ns()), line[:2000]]]}]}).encode()
    delay = 2
    while True:
        try:
            req = urllib.request.Request(URL, body, {"Content-Type": "application/json"})
            urllib.request.urlopen(req, timeout=15, context=TLS).close()
            return
        except urllib.error.HTTPError as exc:
            if 400 <= exc.code < 500 and exc.code not in (404, 408, 429):  # ligne refusée (trop ancienne...) : la renvoyer ne sert à rien
                print(f"ligne refusee par Loki ({exc.code})", file=sys.stderr, flush=True)
                return
            error = exc
        except OSError as exc:
            error = exc
        print(f"Loki injoignable, nouvel essai dans {delay}s : {error}", file=sys.stderr, flush=True)
        time.sleep(delay)
        delay = min(delay * 2, 300)


def follow_journal():
    cmd = ["journalctl", "-f", "-o", "json", "--no-pager"]
    for ident in SOURCES:
        cmd += ["-t", ident]
    try:
        with open(CURSOR) as f:
            cmd += ["--after-cursor", f.read().strip(), "-n", "all"]
    except FileNotFoundError:
        cmd += ["-n", "20"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, text=True, errors="replace")
    for raw in proc.stdout:
        entry = json.loads(raw)
        msg = entry.get("MESSAGE")
        if isinstance(msg, list):  # octets non imprimables
            msg = bytes(msg).decode("utf-8", "replace")
        if msg:
            push(SOURCES.get(entry.get("SYSLOG_IDENTIFIER"), "ssh"), msg, int(entry["__REALTIME_TIMESTAMP"]) * 1000)
        with open(CURSOR + ".tmp", "w") as f:
            f.write(entry["__CURSOR"])
        os.replace(CURSOR + ".tmp", CURSOR)
    raise RuntimeError("journalctl s'est arrete")


def follow_pve():
    """Connexions à l'interface web : le journal de pvedaemon ne donne pas l'IP des connexions réussies."""
    proc = subprocess.Popen(["tail", "-n0", "-F", PVE_LOG], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            text=True, errors="replace")
    for line in proc.stdout:
        if '"POST ' in line and ("/access/ticket" in line or "/access/openid/login" in line):
            push("pve-web", line.strip())
    raise RuntimeError("tail s'est arrete")


def heartbeat():
    while True:
        push("heartbeat", "ok")
        time.sleep(HEARTBEAT)


def run(target):
    try:
        target()
    except Exception as exc:
        print(f"arret : {exc}", file=sys.stderr, flush=True)
        os._exit(1)  # systemd relance le service


if __name__ == "__main__":
    tasks = [follow_journal, heartbeat]
    if os.path.isdir(os.path.dirname(PVE_LOG)):
        tasks.append(follow_pve)
    threads = [threading.Thread(target=run, args=(t,)) for t in tasks]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
