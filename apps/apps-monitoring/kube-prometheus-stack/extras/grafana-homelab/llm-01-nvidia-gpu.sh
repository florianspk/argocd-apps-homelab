#!/bin/sh
# Collecteur textfile node-exporter : métriques GPU NVIDIA via nvidia-smi.
# Écrit /var/lib/prometheus/node-exporter/nvidia_gpu.prom (atomique). Lancé par prometheus-node-exporter-nvidia-gpu.timer.
set -u
OUT=/var/lib/prometheus/node-exporter/nvidia_gpu.prom
TMP="$OUT.$$"
FIELDS=index,name,uuid,driver_version,pstate,utilization.gpu,utilization.memory,memory.used,memory.total,temperature.gpu,power.draw,power.limit,fan.speed,clocks.sm,clocks.mem
{
  echo "# HELP nvidia_gpu_smi_up 1 si nvidia-smi a répondu (0 = pilote KO, ex. mismatch après upgrade sans reboot)."
  echo "# TYPE nvidia_gpu_smi_up gauge"
  if DATA=$(nvidia-smi --query-gpu=$FIELDS --format=csv,noheader,nounits 2>/dev/null); then
    echo "nvidia_gpu_smi_up 1"
    echo "$DATA" | awk -F', *' '
      BEGIN {
        n = split("utilization_ratio:Utilisation GPU (0-1):0.01|memory_utilization_ratio:Utilisation du contrôleur mémoire (0-1):0.01|memory_used_bytes:VRAM utilisée:1048576|memory_total_bytes:VRAM totale:1048576|temperature_celsius:Température GPU:1|power_draw_watts:Consommation:1|power_limit_watts:Limite de consommation:1|fan_speed_ratio:Vitesse ventilateur (0-1):0.01|clock_sm_hertz:Fréquence SM:1000000|clock_mem_hertz:Fréquence mémoire:1000000", def, "|")
        for (i = 1; i <= n; i++) { split(def[i], d, ":"); name[i] = "nvidia_gpu_" d[1]; help[i] = d[2]; mult[i] = d[3] }
      }
      {
        lbl = sprintf("gpu=\"%s\",uuid=\"%s\"", $1, $3)
        info = info sprintf("nvidia_gpu_info{%s,name=\"%s\",driver_version=\"%s\",pstate=\"%s\"} 1\n", lbl, $2, $4, $5)
        for (i = 1; i <= n; i++) { v = $(i + 5); if (v ~ /^[0-9.]+$/) out[i] = out[i] sprintf("%s{%s} %.12g\n", name[i], lbl, v * mult[i]) }
      }
      END {
        printf "# HELP nvidia_gpu_info Infos GPU (valeur 1).\n# TYPE nvidia_gpu_info gauge\n%s", info
        for (i = 1; i <= n; i++) if (out[i] != "") printf "# HELP %s %s.\n# TYPE %s gauge\n%s", name[i], help[i], name[i], out[i]
      }'
  else
    echo "nvidia_gpu_smi_up 0"
  fi
} > "$TMP" && mv "$TMP" "$OUT"
