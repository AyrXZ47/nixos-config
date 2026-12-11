# present: un solo comando para presentar desde NixOS.
#
# Caminos que quedan:
#   present brave [url]   Brave con flags de cast. El cast de Chromium (Cast
#                         Streaming, UDP) es espejo real: en la TV NO aparece
#                         reproductor ni barra de tiempo. El cast se dispara en
#                         ⋮ → Save and share → Cast.
#   present hdmi          espeja a la salida externa (monitor-mirror.sh).
#   present extend        extiende (des-espeja).
#   present auto          HDMI si hay salida externa; si no, Brave.
#
# Se retiró GND/Miracast (nunca conectó: LOAD Matroska a puerto efímero,
# LOAD_CANCELLED, en la TV solo el ícono) y el HLS (`present cast`): el
# receptor lo pinta como video con barra de tiempo y no se puede evitar desde
# el emisor.
set -euo pipefail

STATE="${XDG_STATE_HOME:-$HOME/.local/state}/present"

msg() { notify-send -a present -t "${2:-3000}" "$1" 2>/dev/null || true; }
err() { echo "present: $1" >&2; msg "present: $1" 6000; exit 1; }
log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$STATE/present.log"; }

# Brave/cast de Chromium: Cast Streaming (UDP) = espejo real, sin reproductor
# en la TV. Chromium NO aplica flags nuevos a una instancia viva (las
# forwardea y las ignora), así que si Brave corre sin los flags se cierra y se
# reabre con `--restore-last-session`; si ya los tiene, solo se abre la URL.
cmd_brave() {
  mkdir -p "$STATE"
  local url="${1:-}" host main feats
  host=$(command -v brave) || err "falta brave"
  # Nombres verificados con `grep -a` en el binario de Brave 1.100.62:
  #   cast-streaming-force-enable-hardware-h264, CastStreamingOfferHardwareFirst,
  #   CastMirroringNativeNV12, CastStreamingMaxVideoBitrate (+ max_bitrate_mbps),
  #   CastStreaming60fps. Los tres primeros de la lista son los defaults del
  #   wrapper de nixpkgs: se repiten porque un segundo --enable-features pisa
  #   al primero. 25 Mbps es techo, no piso: Chromium igual baja si la red
  #   pierde, pero deja de negociar los ~2 Mbps que daban la calidad mala.
  #   La resolución no se fija acá: Chromium captura la superficie a su tamaño
  #   (la pantalla es 1080p) y la capa el máximo que reporta la TV.
  feats="AcceleratedVideoDecodeLinuxGL,AcceleratedVideoEncoder,WaylandWindowDecorations"
  feats="$feats,CastStreamingOfferHardwareFirst,CastMirroringNativeNV12"
  feats="$feats,CastStreamingMaxVideoBitrate:max_bitrate_mbps/25"
  [ "${PRESENT_60:-0}" = "1" ] && feats="$feats,CastStreaming60fps"
  local args=(
    --cast-streaming-force-enable-hardware-h264
    --enable-features="$feats"
  )

  main=$(pgrep -f 'opt/brave.com/brave/brave --' 2>/dev/null | head -1 || true)
  [ -z "$main" ] && main=$(pgrep -x brave 2>/dev/null | head -1 || true)
  if [ -n "$main" ] && ! tr '\0' '\n' <"/proc/$main/cmdline" 2>/dev/null |
       grep -q 'cast-streaming-force-enable-hardware-h264'; then
    msg "Brave: reiniciando para aplicar los flags de cast" 4000
    log "brave: reinicio (pid $main sin flags)"
    # TERM SOLO al proceso principal: así guarda la sesión y
    # `--restore-last-session` reabre las pestañas.
    kill -TERM "$main" 2>/dev/null || true
    for _ in $(seq 1 40); do kill -0 "$main" 2>/dev/null || break; sleep 0.25; done
    kill -KILL "$main" 2>/dev/null || true
    args+=(--restore-last-session)
  fi

  nohup "$host" "${args[@]}" ${url:+"$url"} >>"$STATE/brave.log" 2>&1 &
  msg "Brave listo. Menú ⋮ → 'Save and share' → Cast → 'Cast desktop' (espejo, sin reproductor)." 10000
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

cmd_auto() {
  local mons
  mons=$(hyprctl monitors -j 2>/dev/null | jq 'map(select(.disabled==false))|length' 2>/dev/null || echo 1)
  if [ "${mons:-1}" -ge 2 ]; then cmd_hdmi; return; fi
  cmd_brave
}

cmd_status() {
  local mons main flags
  mons=$(hyprctl monitors -j 2>/dev/null | jq -r '[.[] | select(.disabled==false) | .name] | join(", ")' 2>/dev/null || echo '?')
  main=$(pgrep -f 'opt/brave.com/brave/brave --' 2>/dev/null | head -1 || true)
  flags="no corre"
  if [ -n "$main" ]; then
    if tr '\0' '\n' <"/proc/$main/cmdline" 2>/dev/null |
         grep -q 'cast-streaming-force-enable-hardware-h264'; then
      flags="sí (H264 HW + 25 Mbps)"
    else
      flags="NO (corré present brave para aplicarlos)"
    fi
  fi
  printf 'monitores : %s\n' "$mons"
  printf 'Brave     : %s\n' "$flags"
  printf 'mirror    : %s\n' "$(hyprctl monitors -j 2>/dev/null |
    jq -r '[.[] | select(.mirrorOf != "none") | .name] | if length > 0 then join(", ") else "no" end' 2>/dev/null || echo '?')"
}

cmd_diag() {
  mkdir -p "$STATE"
  local d
  d="$STATE/diag/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$d"
  {
    echo "# host: $(hostname) $(date)"
    echo "# kernel: $(uname -r)"
    echo "# brave: $(command -v brave || echo none)"
  } >"$d/summary.txt"
  nmcli device status >"$d/nmcli-device.txt" 2>&1 || true
  nmcli -f all device show >"$d/nmcli-all.txt" 2>&1 || true
  avahi-browse -rtp _googlecast._tcp >"$d/mdns-cast.txt" 2>&1 || true
  pw-dump >"$d/pw-dump.json" 2>&1 || true
  wpctl status >"$d/wpctl.txt" 2>&1 || true
  hyprctl monitors all -j >"$d/monitors.json" 2>&1 || true
  ss -lntup >"$d/sockets.txt" 2>&1 || true
  ip -brief addr >"$d/ip.txt" 2>&1 || true
  iw dev >"$d/iw-dev.txt" 2>&1 || true
  journalctl --user -b -n 400 >"$d/journal-user.log" 2>&1 || true
  for f in brave.log present.log; do
    [ -f "$STATE/$f" ] && tail -n 300 "$STATE/$f" >"$d/$f" || true
  done
  tar -czf "$d.tar.gz" -C "$d/.." "$(basename "$d")"
  msg "present: diagnóstico en $d.tar.gz" 6000
  echo "$d.tar.gz"
}

cmd_menu() {
  local choice
  choice=$(cat <<'EOF' | fuzzel --dmenu --prompt 'present > ' --lines 5
Brave (cast, mirroring)
Espejo local (HDMI)
Extender (HDMI)
Estado
Diagnóstico
EOF
) || return 0
  case "$choice" in
    "Brave (cast, mirroring)") cmd_brave ;;
    "Espejo local (HDMI)") cmd_hdmi ;;
    "Extender (HDMI)") cmd_extend ;;
    "Estado") cmd_status ;;
    "Diagnóstico") cmd_diag ;;
  esac
}

mkdir -p "$STATE"
case "${1:-menu}" in
  menu|"") cmd_menu ;;
  auto) cmd_auto ;;
  brave) shift || true; cmd_brave "${1:-}" ;;
  hdmi|mirror) cmd_hdmi ;;
  extend) cmd_extend ;;
  status) cmd_status ;;
  diag) cmd_diag ;;
  stop)
    echo "No hay nada que cortar: Brave lo cerrás vos (Ctrl+Q)."
    msg "No hay nada que cortar: Brave lo cerrás vos." 3000
    ;;
  -h|--help|help)
    cat <<'USAGE'
present: un solo comando para presentar desde NixOS.

  present                menú (fuzzel)
  present auto           HDMI si hay salida externa; si no, Brave
  present brave [url]    Brave con flags de cast (cast: ⋮ > Save and share > Cast)
  present hdmi           espeja a la salida externa (monitor-mirror.sh)
  present extend         extiende (des-espeja)
  present status         qué monitores hay y si Brave corre con los flags
  present stop           no hay daemons: Brave lo cerrás vos (Ctrl+Q)
  present diag           junta evidencia en un tar.gz
USAGE
    ;;
  *) err "opción desconocida: $1 (present --help)" ;;
esac
