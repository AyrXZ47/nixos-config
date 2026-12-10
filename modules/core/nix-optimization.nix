{ config, lib, pkgs, ... }:

let
  # Cache binaria propia (ver abajo). El workflow de CI usa el MISMO nombre:
  # si se cambia aca, cambia tambien en .github/workflows/binary-cache.yml.
  binaryCacheName = "ayrxz47-nixos-config";
  # Clave publica de la cache. Vacia = cache deshabilitada (no se agrega como
  # substituter ni como clave): el sistema queda igual que sin esto.
  binaryCacheKey = "+amyGHz3O38pkhJqZBhmM85KH/mYhCekYmjIolhRIkI=";

  # Mantenimiento con UNA sola regla de sudo (ver abajo). Un solo binario que
  # corre como root sin contraseña y que NO acepta comandos libres: solo los
  # subcomandos de su case.
  # LIMITE REAL, esto NO es un sandbox: `upgrade` y `full` corren
  # `nixos-rebuild --flake ~/workspaces/nixos-config`, o sea que quien pueda
  # escribir en ese repo ejecuta codigo como root sin password. El repo es de
  # confianza por construccion; si algun dia vive en un path compartido, la
  # regla de sudo tiene que desaparecer junto con esos dos subcomandos.
  mantenimiento = pkgs.writeShellScriptBin "mantenimiento" ''
    set -uo pipefail
    export PATH=/run/current-system/sw/bin:$PATH
    nvme=/dev/nvme0
    [ -e "$nvme" ] || nvme=$(ls /dev/nvme[0-9] 2>/dev/null | head -1 || true)

    # ── Limpieza atomica: paso 6/6 de `all`, o `mantenimiento limpieza` ─────
    # Borra SOLO lo regenerable: journal viejo, /tmp y /var/tmp por edad,
    # papelera, thumbnails y caches de herramientas. Nunca toca archivos de
    # menos de 2 dias (una app abierta puede estar usandolos), ni los dirs que
    # X/sessiond crean una vez y mantienen abiertos, ni el estado vivo del
    # harness de agentes (/tmp/opencode).
    limpiar_tmp() {
      local dir="$1" dias="$2"
      [ -d "$dir" ] || return 0
      find "$dir" -maxdepth 1 -mindepth 1 -mtime +"$dias" \
        ! -name '.X11-unix' ! -name '.ICE-unix' ! -name '.XIM-unix' \
        ! -name '.font-unix' ! -name '.X*-lock' ! -name 'systemd-private-*' \
        ! -name 'opencode' \
        -exec rm -rf -- {} + 2>/dev/null || true
    }

    limpiar_usuario() {
      local user="$1" home="$2"
      local path="$home/.nix-profile/bin:/etc/profiles/per-user/$user/bin:/run/current-system/sw/bin"
      # uv ya no esta instalado en ningun host: sus ~19 GiB de cache son
      # basura huerfana. Si alguna vez vuelve el binario, se pruna en vez de
      # borrar todo (los paquetes en uso sobreviven).
      if ! runuser -u "$user" -- env PATH="$path" bash -c 'command -v uv' >/dev/null 2>&1; then
        rm -rf "$home/.cache/uv"
      fi
      runuser -u "$user" -- env HOME="$home" PATH="$path" bash -c '
        set -u
        rm -rf -- "$HOME/.local/share/Trash/files"/* "$HOME/.local/share/Trash/info"/* 2>/dev/null || true
        find "$HOME/.cache/thumbnails" -type f -mtime +30 -delete 2>/dev/null || true
        command -v uv  >/dev/null 2>&1 && uv cache prune      >/dev/null 2>&1 || true
        command -v npm >/dev/null 2>&1 && npm cache clean --force >/dev/null 2>&1 || true
        command -v pnpm >/dev/null 2>&1 && pnpm store prune -y >/dev/null 2>&1 || true
      ' || true
    }

    limpiar_flatpak() {
      # Flatpak no se usa en ningun host. Si no hay binario, se borran tambien
      # los restos del sistema y de cada usuario (apps, config, cache, exports).
      if ! command -v flatpak >/dev/null 2>&1; then
        rm -rf /var/lib/flatpak /var/cache/flatpak
        for h in /home/*; do
          [ -d "$h" ] || continue
          rm -rf "$h/.local/share/flatpak" "$h/.config/flatpak" "$h/.cache/flatpak" "$h/.var/app"
        done
      fi
    }

    limpieza_atomica() {
      local user="''${SUDO_USER:-yovick}"
      local home antes despues
      home="$(getent passwd "$user" | cut -d: -f6)"
      antes=$(df --output=used -k / | tail -1)
      journalctl --vacuum-time=30d 2>/dev/null | tail -1 || true
      limpiar_tmp /tmp 2
      limpiar_tmp /var/tmp 7
      limpiar_flatpak
      if [ -n "$home" ] && [ -d "$home" ]; then limpiar_usuario "$user" "$home"; fi
      despues=$(df --output=used -k / | tail -1)
      echo "disco liberado: $(( (antes - despues) / 1024 )) MiB (aprox)"
      echo "caches: uv/npm/pnpm prune, papelera vacia, thumbnails >30d, journal >30d"
      echo "flatpak: sin rastros (no instalado)"
    }

    case "''${1:-}" in
      audit)
        echo "== sistema =="; readlink /run/current-system
        echo "== disco =="; df -h / | tail -1
        echo "== generaciones =="
        nix-env -p /nix/var/nix/profiles/system --list-generations | tail -8
        echo "== errores de este boot =="
        journalctl -p err -b --no-pager | tail -12
        echo "== tmp y caches =="
        u="''${SUDO_USER:-yovick}"; h="$(getent passwd "$u" | cut -d: -f6)"
        du -sh /tmp /var/tmp "$h/.cache" 2>/dev/null || true
        journalctl --disk-usage 2>/dev/null || true
        ;;
      trim) fstrim -av ;;
      scrub) btrfs scrub start -B / && btrfs scrub status / ;;
      scrub-status) btrfs scrub status / ;;
      gc)
        nix-env -p /nix/var/nix/profiles/system --delete-generations +3
        nix-collect-garbage
        ;;
      # Purga agresiva: deja SOLO la generación actual (sin rollback). Para el
      # "como recién instalado" que se pide de vez en cuando. `-d` borra las
      # generaciones viejas de TODOS los perfiles (system y home-manager).
      purge)
        echo "== purga: deja solo la generación actual =="
        nix-env -p /nix/var/nix/profiles/system --delete-generations old
        nix-collect-garbage -d
        find /nix/var/nix/gcroots /nix/var/nix/profiles -xtype l -delete 2>/dev/null || true
        nix-store --optimise || true
        echo "== generaciones restantes =="
        nix-env -p /nix/var/nix/profiles/system --list-generations
        ;;
      optimise) nix-store --optimise ;;
      smart) smartctl -t short "$nvme" ;;
      smart-log) smartctl -a "$nvme"; smartctl -l selftest "$nvme" ;;
      fwupd)
        # Solo chequeo: lista lo que hay para flashear. El flash real es
        # `fwupd-apply`, y eso lo corre un humano (ver AGENTS.md).
        fwupdmgr refresh
        echo
        fwupdmgr get-updates || echo "sin actualizaciones de firmware pendientes"
        ;;
      # El flash real de firmware NO vive acá: un corte a mitad no lo cubre el
      # rollback de NixOS. Lo corre un humano con `sudo fwupdmgr update`.
      limpieza) limpieza_atomica ;;
      clean|all)
        echo "== 1/6 trim =="; fstrim -av
        echo "== 2/6 scrub =="; btrfs scrub start -B /; btrfs scrub status /
        echo "== 3/6 generaciones + gc =="
        nix-env -p /nix/var/nix/profiles/system --delete-generations +3
        nix-collect-garbage
        echo "== 4/6 optimise =="
        # Un gcroot colgado (symlink a un path que el GC ya borro) hace fallar
        # `nix-store --optimise` con "getting status of ...: No such file".
        # Se podan ANTES, y si igual falla no corta el ritual: optimise es
        # dedup (ahorra espacio), no correctitud.
        find /nix/var/nix/gcroots /nix/var/nix/profiles -xtype l -delete 2>/dev/null || true
        nix-store --optimise || {
          echo "AVISO: optimise fallo. Suele ser un path en la DB que ya no esta en disco"
          echo "(se borro fuera de nix). Paths que la DB reporta como invalidos:"
          nix-store --verify 2>&1 | grep -iE "invalid|missing|disappear" | head -10
          echo "Para repararlo (una vez, como humano): sudo nix-store --verify --repair"
        }
        echo "== 5/6 smart (test corto, no bloquea) =="; smartctl -t short "$nvme"
        echo "== 6/6 limpieza =="
        limpieza_atomica
        ;;
      # Equivalente al `-Syyu`: aplica el repo tal como está en disco. NO hace
      # `nix flake update` ni `git pull`: eso lo corre el humano o el agente
      # como yovick (git como root dejaria archivos con dueno root en el repo).
      upgrade)
        repo=/home/yovick/workspaces/nixos-config
        host="''${HOSTNAME#nixos-}"   # nixos-pc -> pc, nixos-laptop -> laptop
        echo "== upgrade: $repo#$host =="
        # nyx-cache ya no existe (kernel zen de nixpkgs, cacheado por Hydra).
        # Evaluación pura: el password inicial ya no se lee en eval.
        nixos-rebuild switch --flake "$repo#$host"
        ;;
      # Ritual completo de Nix.md: actualizar y despues limpiar. Requiere que el
      # repo ya este actualizado (nix flake update + commit + push).
      full)
        "$0" upgrade
        "$0" clean
        ;;
      *)
        echo "uso: mantenimiento {audit|scrub-status|clean|all|full|upgrade|trim|scrub|gc|purge|optimise|smart|smart-log|fwupd|limpieza}" >&2
        exit 2
        ;;
    esac
  '';
in
{
  # ── Paralelismo: sin cadenas ─────────────────────────────────────────────
  # Habia 4x4 para no ahogar la laptop en updates grandes, pero prioriza la
  # velocidad: cada build usa todos los nucleos y el daemon lanza un job por
  # nucleo. Si algun update enorme se pone pesado en la laptop, se limita en
  # el momento con `--cores N`, no desde la config global.
  nix.settings.cores = 0;
  nix.settings.max-jobs = "auto";

  # `batch` deja que el daemon compita sin quedar totalmente starving como
  # `idle`; `best-effort` evita que un build degenere el I/O del escritorio.
  nix.daemonCPUSchedPolicy = "batch";
  nix.daemonIOSchedClass = "best-effort";

  # ── Cachés binarios ──────────────────────────────────────────────────────
  # `mkForce` evita que el módulo de NixOS agregue otra vez cache.nixos.org
  # (con slash) al final de la lista: antes se consultaba dos veces.
  # hyprland.cachix.org ya no hace falta: Hyprland viene de nixpkgs y está en
  # cache.nixos.org. La Cachix propia sigue para los paquetes de los overlays.
  nix.settings.substituters = lib.mkForce (
    [ "https://cache.nixos.org" ]
    ++ lib.optional (binaryCacheKey != "") "https://${binaryCacheName}.cachix.org"
  );
  nix.settings.trusted-public-keys = lib.mkForce (
    [ "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=" ]
    ++ lib.optional (binaryCacheKey != "") "${binaryCacheName}.cachix.org-1:${binaryCacheKey}"
  );

  # ── OOM: una sola política ───────────────────────────────────────────────
  # systemd-oomd (default true en NixOS) y earlyoom hacían lo mismo a la vez.
  # earlyoom es el que evita que el OOM del kernel se lleve systemd --user;
  # oomd se apaga para no tener dos asesinos compitiendo.
  systemd.oomd.enable = false;
  services.earlyoom.enable = true;

  # ── Flags experimentales (centralizado) ──────────────────────────────────
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # ── Dedup automatico del store ───────────────────────────────────────────
  # Sin esto, cada rebuild deja copias completas de los mismos archivos (el
  # store llega a 130G+ con versiones viejas de libreoffice/uhd/clang y sources
  # duplicados de nixpkgs). Con auto-optimise-store cada path nuevo se hardlinkea
  # contra su contenido identico ya existente: el mismo archivo se guarda UNA vez.
  # OJO: es dedup al instalar, no un timer; no cuesta nada en el arranque.
  nix.settings.auto-optimise-store = true;

  # ── Timers de actualizacion: NINGUNO ──────────────────────────────────────
  # fwupd-refresh.timer corre CADA HORA con Persistent=true (nixpkgs lo mete en
  # timers.target): con la maquina apagada hace catch-up en el primer arranque,
  # el mismo patron que causaba los 9-10 min de arranque descritos abajo. El
  # chequeo de firmware se corre a mano cuando toca mantenimiento:
  #   sudo fwupdmgr refresh && sudo fwupdmgr update
  # (El timer solo baja metadatos, pero es automatico y cuadruplica el patron.)
  # enable=false no alcanza: el modulo de fwupd declara `wantedBy` sin condicion
  # y el symlink en timers.target igual se crea, asi que hay que vaciarlo.
  # El .service sigue siendo dbus-activatable: `fwupdmgr` lo levanta solo, no
  # hace falta en la cadena critica de boot (costaba 38.9s).
  systemd.timers.fwupd-refresh = lib.mkIf config.services.fwupd.enable {
    enable = lib.mkForce false;
    wantedBy = lib.mkForce [ ];
  };
  systemd.services.fwupd = lib.mkIf config.services.fwupd.enable {
    wantedBy = lib.mkForce [ ];
  };

  # ── TRIM del SSD ────────────────────────────────────────────────────────
  # services.fstrim viene enable=true por defecto: timer semanal con
  # Persistent=true, o sea catch-up en el primer arranque (misma familia de
  # problemas que los timers de arriba). Por eso el timer sigue apagado.
  # El TRIM corre igual sin timer en los hosts con btrfs (pc y laptop), por la
  # via del propio filesystem: modules/core/btrfs.nix monta la raiz con
  # `discard=async`, batcheado y sin ventana horaria. Importa sobre todo en
  # NVMe, donde sin TRIM la escritura se degrada.
  # server/vm son ext4 y NO lo importan (el `discard` sincronico castiga).
  # El `fstrim -av` manual queda como extra en el mantenimiento (barato).
  services.fstrim.enable = false;

  # ── Limpieza: A MANO (desde 2026-10-21) ──────────────────────────────────
  # Se eliminaron las cuatro automatizaciones (nix.gc, trim-generations,
  # nix.optimise y system.autoUpgrade). Todas eran Persistent=true y la maquina
  # esta apagada en sus horarios, asi que hacian catch-up SIMULTANEO en el
  # primer boot del dia: 9-10 min de GC + rebuild no-op sobre el NVMe,
  # compitiendo con el arranque de la sesion (laptop 2026-10-21: 10m29s de
  # userspace, con 5.5 min de nixos-upgrade clavado en "unpacking 1 channels").
  # autoUpgrade era no-op puro: `--upgrade` no hace nada en flakes y switcheaba
  # a la MISMA generacion cada vez. Con 3 generaciones tope (ver abajo) no hay
  # nada que ganar corriendo esto solo; se corre cuando se hace mantenimiento:
  #   sudo nix-env -p /nix/var/nix/profiles/system --delete-generations +3
  #   sudo nix-collect-garbage        # SIN -d: -d borra TODAS las generaciones
  #   sudo nix-store --optimise
  #   nix flake update && sudo nixos-rebuild switch --flake .#<host>

  # ── Generaciones: EXACTAMENTE 3, sin timer ────────────────────────────────
  # `boot.loader.systemd-boot.configurationLimit` (abajo) solo acota las
  # ENTRADAS del bootloader, no las generaciones del perfil: el perfil crece
  # igual, y esa es la razon de que el limite de 3 "nunca se respetara". Lo
  # unico que podaba era `nix.gc` (eliminado el 2026-10-21 por ser timer), asi
  # que desde entonces se acumulaban hasta que alguien corriera el
  # `--delete-generations +3` a mano.
  # Esto lo hace en cada activacion: son milisegundos, borra symlinks de
  # generacion (NO borra datos del store) y `nix-env` nunca elimina la
  # generacion en uso, ni siquiera despues de un rollback a una vieja.
  # Liberar el espacio sigue siendo manual a proposito: `nix-collect-garbage`
  # es lo que tarda, y el ritual ya lo corre.
  system.activationScripts.pruneSystemGenerations = ''
    ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system \
      --delete-generations +3 >/dev/null 2>&1 || true
  '';

  # ── Logs: journald acotado a 100M ─────────────────────────────────────────
  # Sustituye el journalctl --vacuum-size de Fedora: se limita una vez y nunca
  # más hay que vaciar a mano (equivalente al --vacuum-size=100M mensual).
  services.journald.settings.Journal.SystemMaxUse = "100M";

  # ── Consola: quiet en UN solo sitio, para todos los hosts ─────────────────
  # `splash` NO va aca: lo agrega el modulo de plymouth en los hosts que lo
  # tienen (pc/laptop/vm), y meterlo de nuevo solo duplicaba el parametro.
  # nixpkgs emite SIEMPRE `loglevel=${consoleLogLevel}` (default 4), asi que el
  # nivel se fija con la opcion, no metiendo otro loglevel= en kernelParams
  # (eso era justo el duplicado que quedo fuera). 3 y no 0: durante un freeze en
  # vivo la consola sigue mostrando crit/warn. No afecta al journal, que guarda
  # todo igual.
  boot.kernelParams = [ "quiet" ];
  boot.consoleLogLevel = 3;

  # ── Rebuild manual como root sobre un repo de yovick ─────────────────────
  # `sudo nixos-rebuild --flake /home/yovick/...` corre como root y libgit2
  # rechaza el repo por no ser suyo ("not owned by current user"). El
  # safe.directory del home de yovick no le aplica a root, por eso va en
  # /etc/gitconfig.
  environment.etc."gitconfig".text = ''
    [safe]
      directory = /home/yovick/workspaces/nixos-config
  '';

  # ── Boot: sin menú y 3 generaciones en el bootloader ────────────────────
  # timeout = 0 → systemd-boot arranca el default directo (sin espera ni menú);
  # configurationLimit = 3 → el bootloader conserva 3 entradas, en linea con la
  # poda del perfil (mas entradas no sirven de nada si el perfil no las tiene).
  boot.loader.timeout = 0;
  boot.loader.systemd-boot.configurationLimit = 3;

  # ── Mantenimiento sin contraseña: UNA regla, acotada a un binario ────────
  # `mantenimiento <sub>` es lo unico que corre como root sin password. El
  # binario no acepta comandos libres (solo su `case`), con las dos excepciones
  # documentadas arriba: `upgrade` y `full` ejecutan el flake del repo como
  # root. Ni un error ni una inyeccion pueden usarlo para otra cosa.
  # Se cubren las dos formas del path porque sudo resuelve symlinks: la del
  # store (derivacion) y la de /run/current-system.
  environment.systemPackages = [ mantenimiento ];
  security.sudo.extraRules = [
    {
      users = [ "yovick" ];
      commands = [
        { command = "${mantenimiento}/bin/mantenimiento"; options = [ "NOPASSWD" ]; }
        { command = "/run/current-system/sw/bin/mantenimiento"; options = [ "NOPASSWD" ]; }
      ];
    }
  ];
}
