{ config, pkgs, lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/core/user.nix
    ../../modules/core/btrfs.nix
    ../../modules/core/networking.nix
    ../../modules/core/tailscale.nix
    ../../modules/desktop/hyprland.nix
    ../../modules/desktop/caelestia.nix
    ../../modules/desktop/virtualisation.nix
    ../../modules/theming/theme-base.nix
    ../../modules/theming/plymouth.nix
    ../../modules/hardware/amd-desktop.nix
    ../../modules/hardware/fingerprint.nix
    ../../modules/hardware/openrgb.nix
    ../../modules/hardware/mtp.nix
    ../../modules/hardware/sdr.nix
    ../../modules/apps/common-cli.nix
    ../../modules/apps/syncthing.nix
    ../../modules/apps/desktop.nix
    ../../modules/apps/engineering.nix
    ../../modules/apps/media.nix
    ../../modules/apps/dev.nix
    ../../modules/apps/gaming.nix
    ../../modules/apps/docker.nix
  ];

  modules.desktop.hyprland = {
    enable = true;
  };
  modules.desktop.caelestia.enable = true;

  # KVM/QEMU + libvirt para virt-manager (el paquete ya viene de
  # modules/apps/desktop.nix; esto habilita el daemon que el cliente necesita).
  modules.desktop.virtualisation.enable = true;

  # SDDM elige la ultima sesion usada; al no haber ninguna, sin esto puede
  # caer en otra .desktop. Ahora hay monitor fisico y login normal: no hay
  # autologin (el root sigue pidiendo passphrase por LUKS).
  services.displayManager.defaultSession = "hyprland";

  modules.hardware.openrgb.enable = true;
  modules.hardware.mtp.enable = true;
  modules.hardware.fingerprint.enable = true;
  modules.hardware.sdr.enable = true;

  # openrgb: el binario ya lo trae modules/hardware/openrgb.nix.

  # fwupd: servicio para actualizar firmware (BIOS/SSD). Uso: `fwupdmgr refresh && fwupdmgr update`.
  # El `wantedBy = mkForce []` (no arrancar en boot) vive en nix-optimization.nix.
  services.fwupd.enable = true;

  # Loader, openssh, zona, locale e identidad de git: modules/core/common-host.nix.
  system.stateVersion = "26.05";

  networking.hostName = "nixos-pc";

  # Wi-Fi del PC (Intel 7265): es de escritorio, no hay batería que cuidar.
  # networking.nix deja `wifi.powersave = true` para que el laptop lo apague
  # en AC con eppSwitch; el PC no tiene ese servicio y quedaba con powersave
  # ON (latencia y asociación inestable). El perfil guardado de la red ya
  # lleva `802-11-wireless.powersave = 2`; esto cubre perfiles nuevos.
  networking.networkmanager.wifi.powersave = lib.mkForce false;

  # MTU 1500 en ethernet: el "corte a mitad" (SSL_ERROR_SYSCALL, probado con
  # 1500 en su día) NO era la interfaz sino el camino PPPoE del ISP, limitado a
  # 1492 (el gateway responde "Frag needed (mtu = 1492)"). El RTL8168 no
  # absorbe el PMTUD, así que el fix real es el MSS clamping a 1452 que vive en
  # modules/core/networking.nix: los SYNs anuncian 1452, los datos del servidor
  # llegan de 1492 exactos y caben — sin PMTUD de por medio. 1500 queda para la
  # LAN local, que sí lo soporta. No volver a 1400: era un parche sintomático
  # que pagaba ~7% de overhead por paquete.
  networking.interfaces.enp5s0.mtu = 1500;

  # NM no refleja networking.interfaces.*.mtu en su profile regenerado (el
  # switch lo perde al reiniciar NM y la interfaz se queda con el MTU viejo).
  # Oneshot determinista post-NM: fuerza el 1500 del camino LAN (el limite
  # real del ISP es 1492 por PPPoE y lo cubre el MSS clamping del firewall).
  systemd.services.enp5s0-mtu = {
    description = "Fija el MTU de enp5s0 a 1500 (post-NetworkManager)";
    wantedBy = [ "network-online.target" ];
    after = [ "NetworkManager.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.iproute2}/bin/ip link set enp5s0 mtu 1500
    '';
  };

  # ddcci: expone el monitor externo (DDC/CI) como /sys/class/backlight/ddcci0.
  # Asi Caelestia (OSD de brillo: osd.enableBrightness + scroll en la barra) y
  # brightnessctl pueden controlar el brillo, sin depender de ddcutil por cada
  # cambio. Sin esto no hay /sys/class/backlight en este PC (monitor externo) y
  # el brillo solo va por DDC.
  # ddcci: el paquete instala con `install` propio en vez de kbuild
  # `modules_install`, y ahi es donde nixpkgs corre cmd_sign=kmodigest. Sin
  # firma no queda el .ko.cer que el merge de lib/modules espera (desde 7.2.11
  # concatena un certificado por modulo) y el build muere con
  # "cat: extra/ddcci.ko.cer: No such file". kmodigest firma el .ko y deja el
  # .cer al lado; solo se recompila este modulo (segundos, no el kernel).
  # dontStrip: el strip de fixupPhase reescribe el .ko y tira la firma que
  # acaba de anexar kmodigest, dejando firma invalida (el kernel rechaza el
  # modulo). Con el .ko sin tocar, firma y certificado coinciden.
  # ponytail: techo conocido — borrar el override cuando nixpkgs empaquete
  # ddcci via modules_install (ya firmado) o suba un fix upstream.
  boot.extraModulePackages = [
    (config.boot.kernelPackages.ddcci-driver.overrideAttrs (old: {
      dontStrip = true;
      postInstall = (old.postInstall or "") + ''
        for ko in $out/lib/modules/*/extra/*.ko; do
          ${pkgs.binutils}/bin/strip -S -p "$ko"
          ${pkgs.kmodigest}/bin/kmodigest "$ko"
        done
      '';
    }))
  ];
  boot.kernelModules = [ "ddcci" "ddcci-backlight" ];

  # OJO: aca vivia "options ddcci delay=20". Se saco el 2026-10-29:
  # bajar el delay del driver produjo escrituras poco confiables y el panel
  # terminaba volviendo a su valor por defecto (100%). El default de 60 ms es
  # el que andaba antes de esta sesion; no se toca mas.

  # OJO: aca vivia una regla udev que relanzaba ddcci-instantiate en cada
  # ACTION=="change" de DRM. Mala idea: Hyprland emite cambios de conector al
  # hacer modeset (cambiar de workspace, rearmar layout), el servicio borraba y
  # re-creaba los dispositivos, y ddcci-backlight aplica el valor INICIAL (=
  # maximo) al registrar uno nuevo -> el brillo saltaba a 100% solo por
  # moverse entre workspaces. 13 arranques en un boot, verificado 2026-10-29.
  # Si se conecta un monitor despues del boot y no aparece su backlight:
  #   sudo systemctl restart ddcci-instantiate

  # ddcci: desde kernel 6.8 el auto-probe de displays esta roto (el driver no
  # instancia el dispositivo por si solo), y sin el, /sys/class/backlight queda
  # vacio -> Caelestia no puede leer el brillo (icono/OSD vacios). Fix:
  # instanciar manualmente el
  # dispositivo 0x37 (DDC/CI) en el bus i2c del conector conectado.
  # Ojo: en DP el DDC/CI viaja por el bus i2c AUXILIAR (drm_dp_auxN, nombre
  # "AMDGPU DM aux hw bus"), NO por el symlink ddc (que apunta a un i2c del
  # conector que no responde a 0x37 -> probe -19, backlight vacio). Se prueba el
  # aux primero y se cae al symlink ddc solo para conectores sin aux (HDMI/DVI).
  # El probe del core falla -19 si corre antes de que el display manager ponga
  # el monitor en marcha (en el boot el MSI MAG 255XF todavia no responde a
  # DDC/CI, aunque luego si, verificado con ddcutil). Por eso el servicio se
  # dispara con graphical.target (despues de display-manager) y reintenta
  # borrando el device stale hasta que ddcci lo enlaza (driver presente).
  systemd.services.ddcci-instantiate = {
    description = "Instancia el dispositivo ddcci del monitor DDC/CI";
    wantedBy = [ "graphical.target" ];
    after = [ "display-manager.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      # Limpieza: ddcci se instancia por bus i2c. Si el cable cambia de puerto
      # (DP-1 -> DP-2), el device viejo queda apuntando a un conector
      # desconectado: brightnessctl escribe, el kernel dice OK, el OSD se mueve
      # y el PANEL NO CAMBIA. Se borran todos los 0x37 antes de re-instanciar.
      for d in /sys/bus/i2c/devices/*-0037; do
        [ -e "$d" ] || continue
        b=$(basename "$d")
        echo 0x37 > "/sys/bus/i2c/devices/i2c-''${b%%-*}/delete_device" 2>/dev/null || true
      done

      for conn in /sys/class/drm/card*-*-*; do
        [ -d "$conn" ] || continue
        [ "$(cat "$conn/status" 2>/dev/null)" = "connected" ] || continue
        bus=""
        for i2c in "$conn"/i2c-*; do
          [ -r "$i2c/name" ] && grep -qi aux "$i2c/name" && bus=$(basename "$i2c") && break
        done
        [ -z "$bus" ] && [ -e "$conn/ddc" ] && bus=$(basename "$(readlink -f "$conn/ddc")")
        [ -z "$bus" ] && continue
        [ -w "/sys/bus/i2c/devices/$bus/new_device" ] || continue
        # dir del device: "<n>-0037" (bus i2c-n), no "$bus/0-0037".
        n="''${bus#i2c-}"
        dev="/sys/bus/i2c/devices/$n-0037"
        # El monitor tarda ~6s en contestar DDC/CI despues de display-manager.
        # Si el probe corre antes, el core de ddcci falla -19 y DEJA el device
        # creado sin driver: esperar no alcanza, hay que borrarlo y reintentar.
        # Techo 20s para no colgar el boot si el monitor esta apagado.
        # delete y DESPUES esperar a que el kernel lo saque: si se re-crea
        # antes, el probe choca con el device viejo y queda en -17 (EEXIST)
        # para siempre -> nodo muerto y el brillo no cambia (visto 2026-10-28).
        deadline=$((SECONDS + 20))
        while [ "$SECONDS" -lt "$deadline" ] && [ ! -L "$dev/driver" ]; do
          if [ -e "$dev" ]; then
            echo 0x37 > "/sys/bus/i2c/devices/$bus/delete_device" 2>/dev/null || true
            for i in $(seq 1 25); do [ -e "$dev" ] || break; sleep 0.2; done
          fi
          echo ddcci 0x37 > "/sys/bus/i2c/devices/$bus/new_device" 2>/dev/null || true
          for i in $(seq 1 25); do [ -L "$dev/driver" ] && break; sleep 0.1; done
          [ -L "$dev/driver" ] && break
          sleep 0.5
        done
      done
    '';
  };

  # NightCity (2TB, ext4): disco de datos interno, montado siempre en el boot.
  # nofail: si algun dia falta el disco el boot no se cuelga. Con fstab Dolphin
  # lo lista en Devices sin necesidad de click (udisks2 ya no lo toca).
  fileSystems."/mnt/nightcity" = {
    device = "/dev/disk/by-uuid/14c6cc67-3079-4434-b078-e29a7177dcf6";
    fsType = "ext4";
    options = [ "nofail" ];
  };

  # ComfyUI NO va en Nix: `torch` con rocmSupport compila aotriton + PyTorch
  # enteros (no hay binario en cache) y el rebuild es inviable. Vive en un venv
  # pineado con wheels ROCm fuera del cierre de Nix.

  # kdeconnect: los puertos 1714-1764 viven en modules/core/networking.nix
  # (compartido por los 4 hosts).

  # Identidad de git: modules/core/common-host.nix (misma en los 4 hosts).

}
