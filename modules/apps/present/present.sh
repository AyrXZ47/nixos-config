# present: un solo comando para presentar desde NixOS en cualquier pantalla.
#
# Árbol de decisión (ver README, sección "Presentar en clase"):
#   present                menú (fuzzel)
#   present auto           HDMI si hay salida externa; si no, cast; si no, miracast
#   present hdmi           espeja a la salida externa (monitor-mirror.sh)
#   present extend         extiende (des-espeja)
#   present miracast       GNOME Network Displays con log y preflight
#   present miracast --check  busca sinks Miracast 15s y sale
#   present cast [nombre]  escritorio completo a un Chromecast por HLS con audio
#                          (PRESENT_SEG=0.5 probado: no mejora latencia)
#   present stop           corta TODO lo que arrancó present (no toca apps)
#   present status         qué está corriendo y qué está reproduciendo la TV
#   present diag           junta evidencia en un tar.gz
#
# Por qué HLS y no GND para Chromecast: GND manda Matroska por un puerto
# efímero; los receptores cancelan el LOAD (evidencia en el README) y además
# el firewall no abre ese puerto. HLS en un puerto fijo (7236) sí funciona.
set -euo pipefail

STATE="${XDG_STATE_HOME:-$HOME/.local/state}/present"
RT="${XDG_RUNTIME_DIR:-/tmp}/present-hls"
PORT="${PRESENT_PORT:-7236}"
# Segmento HLS en segundos. Medido en el ONN: 0.5s NO baja la latencia (el
# receptor bufferea por tiempo, no por cantidad: lag 0.57s vs 0.47s con 1s) y
# duplica los requests, asi que 1s es el default. PRESENT_SEG=0.5 queda para
# probar en otro receptor; el server clampa TARGETDURATION a 1 por si acaso.
SEG="${PRESENT_SEG:-1}"
GOP=$(awk -v s="$SEG" 'BEGIN{printf "%d", s*30}')
HLS_SERVER="@hlsServer@"
CAST_CLIENT="@castClient@"

msg() { notify-send -a present -t "${2:-3000}" "$1" 2>/dev/null || true; }
err() { echo "present: $1" >&2; msg "present: $1" 6000; exit 1; }
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$STATE/present.log"; }

alive() { [ -f "$STATE/$1.pid" ] && kill -0 "$(cat "$STATE/$1.pid")" 2>/dev/null; }
kill_one() {
  local f="$STATE/$1.pid" p
  [ -f "$f" ] || return 0
  p=$(cat "$f" 2>/dev/null || true)
  if [ -n "${p:-}" ] && kill -0 "$p" 2>/dev/null; then
    kill -TERM -- "-$p" 2>/dev/null || kill -TERM "$p" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$p" 2>/dev/null || break; sleep 0.2; done
    kill -KILL "$p" 2>/dev/null || true
  fi
  rm -f "$f"
}

# ── sinks ────────────────────────────────────────────────────────────────────
# mDNS -> "nombre<TAB>ip". Solo IPv4: la TV y la laptop están en la misma LAN.
sinks() {
  avahi-browse -rtp _googlecast._tcp 2>/dev/null | gawk -F';' '
    /^=/ && $3=="IPv4" && $5=="_googlecast._tcp" {
      fn="";
      if (match($10, /"fn=[^"]*"/)) fn=substr($10, RSTART+4, RLENGTH-5);
      if (fn!="" && !seen[$8]++) printf "%s\t%s\n", fn, $8
    }'
}

pick_sink() {
  local list n pick
  list=$(sinks)
  [ -n "$list" ] || return 1
  if [ -n "${PRESENT_SINK:-}" ]; then
    printf '%s\n' "$list" | awk -F'\t' -v q="$PRESENT_SINK" '$1==q||$2==q' | head -1
    return 0
  fi
  n=$(printf '%s\n' "$list" | wc -l)
  if [ "$n" -le 1 ]; then printf '%s\n' "$list"; return 0; fi
  pick=$(printf '%s\n' "$list" | fuzzel --dmenu --prompt 'TV > ' --lines "$n") || return 1
  printf '%s\n' "$pick"
}

# IP local con la que se llega al receptor (la TV tiene que poder volver).
local_ip_for() {
  ip route get "$1" 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -1
}

default_monitor() {
  wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null |
    sed -n 's/^.*node.name = "\(.*\)"/\1/p' | head -1
}

# ── cadena de captura/encode/servidor ────────────────────────────────────────
# wf-recorder (wlr-screencopy, SIN portal => sin diálogo) -> h264 VAAPI con
# GOP de 1s -> MPEG-TS por FIFO -> ffmpeg remuxea a HLS (sin recodificar).
# -D fuerza frames aunque la pantalla esté quieta: sin eso la playlist se
# atasca en una diapositiva y el receptor se atrasa minutos (causa del HLS
# viejo). CPU: ~8% de un núcleo; el encode va en la GPU.
chain_start() {
  mkdir -p "$RT/hls" "$STATE"
  kill_one wf; kill_one ff
  rm -rf "${RT:?}/hls"; mkdir -p "$RT/hls"
  rm -f "$RT/video.ts"; mkfifo "$RT/video.ts"

  printf '%s' "$PORT" >"$STATE/port"
  if ! alive http; then
    python3 "$HLS_SERVER" "$RT/hls" "$PORT" >>"$STATE/http.log" 2>&1 &
    echo $! >"$STATE/http.pid"
    sleep 0.3
    (echo >"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null || { kill_one http; err "no pude abrir el puerto $PORT (¿otra instancia?)"; }
  fi

  local mon aud=() conf
  mon=$(default_monitor)
  [ -n "$mon" ] && aud=(-a "$mon.monitor")

  # 1) GPU con audio, 2) GPU sin audio, 3) CPU con audio, 4) CPU sin audio.
  for conf in "vaapi+audio" "vaapi" "x264+audio" "x264"; do
    kill_one ff; kill_one wf
    local enc=()
    case "$conf" in
      vaapi*) enc=(-c h264_vaapi -p g="$GOP") ;;
      x264*) enc=(-c libx264 -p preset=ultrafast -p tune=zerolatency -p g="$GOP") ;;
    esac
    local use_aud=()
    case "$conf" in
      *+audio*) use_aud=("${aud[@]}") ;;
    esac

    ffmpeg -hide_banner -loglevel warning -f mpegts -i "$RT/video.ts" -c copy \
      -f hls -hls_time "$SEG" -hls_list_size 8 -hls_delete_threshold 16 \
      -hls_flags delete_segments+omit_endlist+independent_segments+temp_file \
      -hls_segment_filename "$RT/hls/seg%05d.ts" "$RT/hls/playlist.m3u8" \
      >>"$STATE/ff.log" 2>&1 &
    echo $! >"$STATE/ff.pid"

    wf-recorder "${enc[@]}" -r 30 -D "${use_aud[@]}" -f "$RT/video.ts" \
      >>"$STATE/wf.log" 2>&1 &
    echo $! >"$STATE/wf.pid"
    sleep 3
    if alive wf && alive ff; then
      [ "$conf" = "vaapi+audio" ] || msg "present: encoder $conf (sin GPU o sin audio)" 4000
      log "chain up: $conf"
      return 0
    fi
    log "chain falló: $conf -> $(tail -1 "$STATE/wf.log" 2>/dev/null)"
  done
  err "no pude capturar la pantalla (revisá $STATE/wf.log)"
}

wait_ready() {
  for _ in $(seq 1 30); do
    if [ "$(find "$RT/hls" -name 'seg*.ts' 2>/dev/null | wc -l)" -ge 2 ]; then return 0; fi
    sleep 0.5
  done
  return 1
}

cast_url() { printf 'http://%s:%s/playlist.m3u8' "$(local_ip_for "$1")" "$PORT"; }

cast_play() {
  local ip="$1" out
  out=$(python3 "$CAST_CLIENT" play "$ip" "$(cast_url "$ip")") || true
  log "cast play $ip -> $out"
  grep -q '"ok": true' <<<"$out"
}

# ── subcomandos ──────────────────────────────────────────────────────────────
cmd_cast() {
  mkdir -p "$STATE"
  local line ip name
  line=$(pick_sink) || true
  [ -n "${line:-}" ] || err "no hay Chromecast en la red (mDNS _googlecast._tcp)"
  ip="${line##*$'\t'}"; name="${line%%$'\t'*}"

  [ -n "$(local_ip_for "$ip")" ] || err "no hay ruta hacia $ip"
  if alive wf && alive ff; then
    # ya está corriendo: solo re-apuntar al receptor pedido (idempotente)
    printf '%s' "$ip" >"$STATE/sink_ip"; printf '%s' "$name" >"$STATE/sink_name"
    cmd_watch_start
    if cast_play "$ip"; then msg "present: $name" 3000; else return 1; fi
    return 0
  fi

  printf '%s' "$ip" >"$STATE/sink_ip"; printf '%s' "$name" >"$STATE/sink_name"
  chain_start
  wait_ready || err "HLS no generó segmentos (ver $STATE/ff.log)"
  cmd_watch_start
  if cast_play "$ip"; then
    msg "present: transmitiendo a $name (2s de latencia)" 4000
  else
    msg "present: $name aceptó el pedido pero no arrancó. Dejá la TV encendida y en la misma red; reintento cada 10s. Si el puerto $PORT no está abierto (nixos-rebuild), la TV no puede pedir el video." 9000
    return 1
  fi
}

cmd_watch_start() {
  alive watch && return 0
  # Lock file en vez de comparar pids: `nohup ... &` da el pid real del
  # watchdog (con setsid el $! era el pid de setsid y el loop se mataba solo).
  : >"$STATE/watch.lock"
  nohup "$0" watch >>"$STATE/watch.log" 2>&1 &
  echo $! >"$STATE/watch.pid"
}

cmd_watch() {
  local fails=0 now last stale
  while [ -f "$STATE/watch.lock" ]; do
    sleep 10
    if ! alive wf || ! alive ff || ! alive http; then
      log "watch: pipeline caído, reinicio"
      chain_start || exit 1
      wait_ready || { fails=$((fails+1)); continue; }
      cast_play "$(cat "$STATE/sink_ip")" || true
      continue
    fi
    now=$(date +%s)
    last=$(awk '/\/seg/{t=$1} END{print t}' "$STATE/http.log" 2>/dev/null || true)
    stale=$(awk -v n="$now" -v l="${last:-0}" 'BEGIN{print ((n-l)>30)?1:0}' 2>/dev/null || echo 0)
    if [ "$stale" = "1" ]; then
      fails=$((fails+1))
      log "watch: la TV no pide segmentos (intento $fails)"
      cast_play "$(cat "$STATE/sink_ip")" || true
      if [ "$fails" -ge 3 ]; then
        msg "present: la TV dejó de responder; corto" 6000
        cmd_stop; exit 0
      fi
    else
      fails=0
    fi
  done
}

cmd_stop() {
  local ip wpid
  ip=$(cat "$STATE/sink_ip" 2>/dev/null || true)
  wpid=$(cat "$STATE/watch.pid" 2>/dev/null || true)
  rm -f "$STATE/watch.lock" "$STATE/watch.pid"
  # Si lo llama el propio watchdog (3 fallos), no se mata a sí mismo.
  if [ -n "${wpid:-}" ] && [ "$wpid" != "$$" ]; then
    kill -TERM "$wpid" 2>/dev/null || true
  fi
  kill_one gnd; kill_one wf; kill_one ff; kill_one http
  if [ -n "${ip:-}" ]; then
    python3 "$CAST_CLIENT" stop "$ip" >/dev/null 2>&1 || true
  fi
  rm -rf "$RT"
  rm -f "$STATE/sink_ip" "$STATE/sink_name" "$STATE/port"
  msg "present: cortado" 2500
}

cmd_status() {
  local ip name segs st lastseg mt port
  ip=$(cat "$STATE/sink_ip" 2>/dev/null || true)
  name=$(cat "$STATE/sink_name" 2>/dev/null || true)
  port=$(cat "$STATE/port" 2>/dev/null || echo "$PORT")
  printf 'receptor : %s\n' "${name:-—}${ip:+ ($ip)}"
  printf 'captura  : %s\n' "$(alive wf && echo 'wf-recorder ok' || echo 'detenida')"
  printf 'encoder  : %s\n' "$(alive ff && echo 'ffmpeg ok' || echo 'detenido')"
  printf 'servidor : %s\n' "$(alive http && echo "HTTP :$port ok" || echo 'detenido')"
  segs=$(find "$RT/hls" -name 'seg*.ts' 2>/dev/null | wc -l || true)
  if [ "${segs:-0}" -gt 0 ]; then
    lastseg=$(find "$RT/hls" -name 'seg*.ts' 2>/dev/null | sort | tail -1 || true)
    mt=$(stat -c %Y "$lastseg" 2>/dev/null || echo 0)
    printf 'segmentos: %s (último hace %ss)\n' "$segs" "$(( $(date +%s) - mt ))"
  fi
  if [ -n "${ip:-}" ]; then
    st=$(python3 "$CAST_CLIENT" status "$ip" 2>/dev/null || echo '{}')
    printf 'TV       : %s%s\n' \
      "$(sed -n 's/.*"state": "\([^"]*\)".*/\1/p' <<<"$st")" \
      "$(sed -n 's/.*"idle": "\([^"]*\)".*/\1/p' <<<"$st" | sed 's/^/ (idle: /; s/$/)/')"
  fi
}

cmd_hdmi() {
  local s="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/monitor-mirror.sh"
  [ -x "$s" ] || err "falta $s"
  "$s" mirror
}

cmd_extend() {
  local s="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/monitor-mirror.sh"
  [ -x "$s" ] || err "falta $s"
  "$s" extended
}

cmd_miracast_check() {
  mkdir -p "$STATE"
  local bin log pid p2p p2ps mice found
  bin=$(command -v gnome-network-displays) || err "falta gnome-network-displays"
  p2p=$(nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="wifi-p2p"{print $1}' | head -1)
  log="$STATE/miracast-check.log"
  : >"$log"
  G_MESSAGES_DEBUG=all GST_DEBUG=1 "$bin" >"$log" 2>&1 &
  pid=$!
  sleep 15
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  p2ps=$(grep -c 'WFDP2PProvider: Found a new sink' "$log" 2>/dev/null || true)
  mice=$(grep -c 'NdWFDMiceProvider: Creating sink' "$log" 2>/dev/null || true)
  printf 'Wi-Fi P2P : %s\n' "${p2p:-NO DISPONIBLE}"
  printf 'WFD P2P   : %s sink(s)\n' "${p2ps:-0}"
  printf 'WFD MICE  : %s sink(s)\n' "${mice:-0}"
  grep -E 'WFDP2PProvider: Found a new sink|NdWFDMiceProvider: Creating sink' "$log" 2>/dev/null |
    sed 's/.*Gnd-DEBUG: [0-9:.]* //' || true
  found=$(( ${p2ps:-0} + ${mice:-0} ))
  if [ "$found" -eq 0 ]; then
    msg "Miracast: 0 sinks. Poné la TV en Screen Mirroring / Smart View (y misma red)." 9000
    echo "present: 0 sinks Miracast (log: $log)"
    return 1
  fi
  msg "Miracast: $found sink(s) encontrados" 6000
  return 0
}

cmd_miracast() {
  mkdir -p "$STATE"
  if [ "${1:-}" = "--check" ]; then cmd_miracast_check; return; fi
  local p2p mice
  p2p=$(nmcli -t -f DEVICE,TYPE device status | awk -F: '$2=="wifi-p2p"{print $1}' | head -1)
  [ -n "$p2p" ] || err "este equipo no expone Wi-Fi P2P (falta driver/NetworkManager P2P)"
  mice=$(avahi-browse -rtp _display._tcp 2>/dev/null | awk -F';' '/^=/{print $4}' | sort -u | tr '\n' ' ')
  log "miracast: p2p=$p2p mice='${mice}'"
  G_MESSAGES_DEBUG=all GST_DEBUG=3 gnome-network-displays >>"$STATE/miracast.log" 2>&1 &
  echo $! >"$STATE/gnd.pid"
  if [ -n "$mice" ]; then
    msg "Miracast: sinks MICE visibles. Elegí la TV en la ventana." 6000
  else
    msg "Miracast: poné la TV en Screen Mirroring / Smart View. Log: $STATE/miracast.log" 8000
  fi
}

cmd_auto() {
  local mons
  mons=$(hyprctl monitors -j 2>/dev/null | jq 'map(select(.disabled==false))|length' 2>/dev/null || echo 1)
  if [ "${mons:-1}" -ge 2 ]; then cmd_hdmi; return; fi
  if [ -n "$(sinks)" ]; then cmd_cast; return; fi
  cmd_miracast
}

cmd_diag() {
  mkdir -p "$STATE"
  local d
  d="$STATE/diag/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$d"
  {
    echo "# host: $(hostname) $(date)"; echo "# kernel: $(uname -r)"
    echo "# gnd: $(command -v gnome-network-displays || echo none)"
  } >"$d/summary.txt"
  nmcli device status >"$d/nmcli-device.txt" 2>&1 || true
  nmcli -f all device show >"$d/nmcli-all.txt" 2>&1 || true
  avahi-browse -art >"$d/avahi.txt" 2>&1 || true
  { echo '_googlecast._tcp'; avahi-browse -rtp _googlecast._tcp; \
    echo '_display._tcp (MICE)'; avahi-browse -rtp _display._tcp; } >"$d/mdns-cast.txt" 2>&1 || true
  pw-dump >"$d/pw-dump.json" 2>&1 || true
  wpctl status >"$d/wpctl.txt" 2>&1 || true
  hyprctl monitors all -j >"$d/monitors.json" 2>&1 || true
  ss -lntup >"$d/sockets.txt" 2>&1 || true
  ip -brief addr >"$d/ip.txt" 2>&1 || true
  iw dev >"$d/iw-dev.txt" 2>&1 || true
  iw list >"$d/iw-list.txt" 2>&1 || true
  wpa_cli -i wlp3s0 status >"$d/wpa.txt" 2>&1 || true
  command -v gst-inspect-1.0 >/dev/null && \
    for e in multisocketsink vah264enc x264enc matroskamux pipewiresrc; do
      GST_PLUGIN_SYSTEM_PATH_1_0="@gstPlugins@" \
        gst-inspect-1.0 "$e" >/dev/null 2>&1 && echo "$e: ok" || echo "$e: FALTA"
    done >"$d/gst-elements.txt" 2>&1 || true
  journalctl --user -b -n 400 >"$d/journal-user.log" 2>&1 || true
  journalctl --user -b -n 400 -t xdg-desktop-portal-hyprland >"$d/portal.log" 2>&1 || true
  for f in miracast.log wf.log ff.log http.log present.log; do
    [ -f "$STATE/$f" ] && tail -n 300 "$STATE/$f" >"$d/$f" || true
  done
  tar -czf "$d.tar.gz" -C "$d/.." "$(basename "$d")"
  msg "present: diagnóstico en $d.tar.gz" 6000
  echo "$d.tar.gz"
}

cmd_menu() {
  local choice
  choice=$(cat <<'EOF' | fuzzel --dmenu --prompt 'present > ' --lines 7
Espejo local (HDMI)
Extender (HDMI)
Miracast (TV / Smart View)
Chromecast (HLS, audio)
Estado
Detener
Diagnóstico
EOF
) || return 0
  case "$choice" in
    "Espejo local (HDMI)") cmd_hdmi ;;
    "Extender (HDMI)") cmd_extend ;;
    "Miracast (TV / Smart View)") cmd_miracast ;;
    "Chromecast (HLS, audio)") cmd_cast ;;
    "Estado") cmd_status ;;
    "Detener") cmd_stop ;;
    "Diagnóstico") cmd_diag ;;
  esac
}

mkdir -p "$STATE"
case "${1:-menu}" in
  menu|"") cmd_menu ;;
  auto) cmd_auto ;;
  hdmi|mirror) cmd_hdmi ;;
  extend) cmd_extend ;;
  miracast) shift || true; cmd_miracast "${1:-}" ;;
  cast) shift || true; [ $# -gt 0 ] && PRESENT_SINK="$*"; cmd_cast ;;
  stop) cmd_stop ;;
  status) cmd_status ;;
  diag) cmd_diag ;;
  watch) cmd_watch ;;
  -h|--help|help)
    cat <<'USAGE'
present: un solo comando para presentar desde NixOS en cualquier pantalla.

  present                menú (fuzzel)
  present auto           HDMI si hay salida externa; si no, cast; si no, miracast
  present hdmi           espeja a la salida externa (monitor-mirror.sh)
  present extend         extiende (des-espeja)
  present miracast       GNOME Network Displays con log y preflight
  present miracast --check  busca sinks Miracast 15s y sale (0 sinks = TV apagada)
  present cast [nombre]  escritorio completo a un Chromecast por HLS con audio
                         (PRESENT_SEG=0.5 probado: no baja la latencia)
  present stop           corta TODO lo que arrancó present (no toca apps)
  present status         qué está corriendo y qué está reproduciendo la TV
  present diag           junta evidencia en un tar.gz
USAGE
    ;;
  *) err "opción desconocida: $1 (present --help)" ;;
esac
