{ config, pkgs, lib, ... }:

let
  # Direcciones fijas de tailnet para los 4 peers del cluster. Sin esto
  # Syncthing depende de discovery/relays, que la red de la UAZ bloquea; con
  # Tailscale arriba cada peer se alcanza directo por su IP 100.x.
  #
  # El servicio corre como root (tailscale status necesita el socket de root en
  # hosts donde no se configuro --operator) y habla con la API REST local de
  # Syncthing, que ya trae la apikey en config.xml. En cada host se salta su
  # propio device ID (myID), asi que la misma tabla sirve en pc y laptop.
  syncthingTailnetScript = pkgs.writeShellScript "syncthing-tailnet-addresses" ''
    set -eu
    cfg=/home/yovick/.config/syncthing/config.xml
    api="$(${pkgs.gnused}/bin/sed -n 's:.*<apikey>\(.*\)</apikey>.*:\1:p' "$cfg")"
    [ -n "$api" ] || exit 0

    # Espera a que Syncthing levante (hasta 2 min); si no, no es un fallo.
    i=0
    while [ "$i" -lt 120 ]; do
      ${pkgs.curl}/bin/curl -fsS -H "X-API-Key: $api" \
        http://127.0.0.1:8384/rest/system/status >/dev/null 2>&1 && break
      i=$((i + 1))
      ${pkgs.coreutils}/bin/sleep 1
    done
    [ "$i" -lt 120 ] || exit 0

    # Versionado de la carpeta raiz `default` (~/Sync): staggered, 30 dias.
    # Sin esto un borrado o una edicion se propaga a todos los peers sin vuelta
    # atras. Las versiones NO viven en ~/Sync/.stversions: en la laptop eso
    # crecio a 23 GB y la politica de mantenimiento lo borra. Van a
    # ~/.local/state/syncthing-versions/default (fuera del sync, en el NVMe,
    # con retencion y cleanup horario). Idempotente: se re-aplica en cada boot
    # y sobrevive a un config.xml viejo.
    ${pkgs.coreutils}/bin/mkdir -p /home/yovick/.local/state/syncthing-versions/default
    ${pkgs.curl}/bin/curl -fsS -X PATCH -H "X-API-Key: $api" \
      -H 'Content-Type: application/json' \
      -d '{"versioning":{"type":"staggered","params":{"maxAgeS":"2592000"},"cleanupIntervalS":3600,"fsPath":"/home/yovick/.local/state/syncthing-versions/default","fsType":"basic"}}' \
      http://127.0.0.1:8384/rest/config/folders/default >/dev/null || true

    status="$(${pkgs.tailscale}/bin/tailscale status --json 2>/dev/null || true)"
    [ -n "$status" ] || exit 0
    myid="$(${pkgs.curl}/bin/curl -fsS -H "X-API-Key: $api" \
      http://127.0.0.1:8384/rest/system/status \
      | ${pkgs.jq}/bin/jq -r .myID)"

    while read -r id host; do
      [ "$id" = "$myid" ] && continue
      ip="$(printf '%s' "$status" | ${pkgs.jq}/bin/jq -r --arg h "$host" \
        '.Peer[] | select(.DNSName | startswith($h + ".")) | .TailscaleIPs[0] // empty' \
        | ${pkgs.coreutils}/bin/head -n1)"
      [ -n "$ip" ] || continue
      ${pkgs.curl}/bin/curl -fsS -X PATCH -H "X-API-Key: $api" \
        -H 'Content-Type: application/json' \
        -d "{\"addresses\":[\"tcp://$ip:22000\",\"dynamic\"]}" \
        "http://127.0.0.1:8384/rest/config/devices/$id" >/dev/null
    done <<'EOF'
    NTCXXFW-WHG3EUN-NUDLRJE-G6WPFHT-NMC4FAF-HZQ2N2A-PRCFVNB-6J67TAJ nixos-pc
    YQGR3CM-SSPGMSO-Z42YNOV-QL3TJJU-7OMPDYK-OJND5D5-GEHIARN-YJAHRAH nixos-laptop-1
    IASQHNB-PNKHPC5-XVPHGXI-DARXWQH-ARX5OFJ-7KS4K5P-CCKNC7K-KHIKVQ3 yovicks-s25-fe
    6TM2XVT-NSDYRWC-LHOER5M-5SHJQPF-ORKFESR-EJLGILZ-NYF6545-DVZCVQC galaxy-tab-s10-fe
    EOF
  '';
in
{
  # syncthing por defecto en todos los hosts: arranca el daemon + Web UI en
  # 127.0.0.1:8384. Corre como yovick (el user por defecto "syncthing" no tiene
  # permisos sobre /home/yovick) con config en /home/yovick/.config/syncthing.
  # dataDir es el estado/config (~/.config/syncthing), NO la carpeta sincronizada.
  # La carpeta raiz del cluster (`default`) vive en ~/Sync y se administra por
  # API REST/GUI: no es declarativa, esta guardada en config.xml. Todo lo que
  # quede fuera de ~/Sync se propaga como borrado a los pares.
  services.syncthing = {
    enable = true;
    user = "yovick";
    dataDir = "/home/yovick";
  };

  # LAN directa: sin estos puertos, syncthing solo conecta via tailscale0
  # (trusted en tailscale.nix) o via relays. En redes ajenas (UAZ: el FortiGate
  # hace MITM de TLS y mata relays + global discovery + el propio tailscale)
  # el host quedaba incomunicado aunque hubiera pares en la misma LAN.
  # 22000 tcp/udp = sync directo, 21027/udp = local discovery (broadcast LAN).
  networking.firewall.allowedTCPPorts = [ 22000 ];
  networking.firewall.allowedUDPPorts = [ 22000 21027 ];

  # Fija la IP de tailnet de cada peer en la config de Syncthing al boot (y la
  # deja como fallback dinamico). Se ejecuta en todos los hosts que importan
  # este modulo; en pc y laptop la tabla es la misma y el propio device ID se
  # salta solo. phone/tablet no son NixOS: alla la address se agrega a mano
  # (la IP de este host es 100.105.231.71).
  systemd.services.syncthing-tailnet = {
    description = "Syncthing: addresses de tailnet para los peers";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" "syncthing.service" ];
    wants = [ "tailscaled.service" "syncthing.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = syncthingTailnetScript;
    };
  };

  # OJO (2026-09): discovery solo no alcanza. Diagnostico: al cambiar de red
  # fallaba porque los PEERS no estaban alcanzables — tailscale offline en
  # telefono/tablet/PC (Android lo mata por optimizacion de bateria) y todos
  # los peers con address 'dynamic' (dependencia total de discovery). El
  # servicio `syncthing-tailnet` de arriba fija la IP de tailnet de cada peer
  # como primera address y deja `dynamic` de fallback. Mapa real (2026-12-04):
  #   NTCXXFW pc      tcp://100.105.231.71:22000
  #   YQGR3CM laptop  tcp://100.104.25.127:22000
  #   IASQHNB phone   tcp://100.104.197.93:22000
  #   6TM2XVT tablet  tcp://100.120.221.90:22000
  # En phone/tablet (no NixOS) hay que agregar a mano la IP de este host:
  # `tcp://100.105.231.71:22000` — el resto de sus peers se configura igual
  # desde la GUI. Mitad que no se puede arreglar desde NixOS: eximir Tailscale
  # de la optimizacion de bateria en Android, o esas IPs apuntan a nada.

}