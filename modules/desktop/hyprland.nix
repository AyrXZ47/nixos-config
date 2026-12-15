{ config, pkgs, lib, ... }:

let
  cfg = config.modules.desktop.hyprland;

  # Una sola derivación para los dos usos: environment.systemPackages la
  # enlaza en /run/current-system/sw/share/sddm y extraPackages le da a SDDM
  # el entorno QML/Qt del tema.
  sddmTheme = pkgs.sddm-astronaut.override { embeddedTheme = "cyberpunk"; };
in
{
  options.modules.desktop.hyprland = {
    enable = lib.mkEnableOption "Hyprland window manager";
  };

  config = lib.mkIf cfg.enable {
    # dconf: lo necesita el color-scheme de abajo. libadwaita (GNOME Network
    # Displays, Nautilus, cualquier app GTK4 moderna) IGNORA
    # gtk-application-prefer-dark-theme: pregunta el esquema al portal
    # (org.freedesktop.appearance color-scheme), que xdg-desktop-portal-gtk
    # responde leyendo org.gnome.desktop.interface. Sin dconf esa clave queda en
    # el default del schema ("default" = claro) aunque GTK3/Qt vayan en dark,
    # que es exactamente el bug: GN Displays blanco en el pc y oscuro en la
    # laptop, donde el dconf tenia residuos de una sesion GNOME.
    programs.dconf.enable = true;

    # Bus AT-SPI para apps GTK/Qt: lo usan hypruse ui/click_ui y el modo
    # background (click por nombre de control). Sin esto el módulo desactiva
    # la accesibilidad (NO_AT_BRIDGE=1, GTK_A11Y=none) y solo queda visión.
    services.gnome.at-spi2-core.enable = true;

    home-manager.users.yovick = {
      imports = [ ./hyprland-home.nix ];
      # Fuente de verdad del dark mode para el portal y libadwaita. GTK3 y Qt
      # siguen por gtk3/gtk4.extraConfig y qt.platformTheme (abajo).
      dconf.settings."org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
        gtk-theme = "Adwaita-dark";
      };

      gtk = {
        enable = true;
        theme = {
          name = "Adwaita-dark";
          package = pkgs.gnome-themes-extra;
        };
        iconTheme = {
          name = "Papirus-Dark";
          package = pkgs.papirus-icon-theme;
        };
        # Cursor por gsettings: GTK y el platform theme gtk3 de Qt (QT_QPA_...
        # = gtk3, ver abajo) leen gtk-cursor-theme-name, NO el XCURSOR_THEME de
        # entorno. Sin esto apps Qt como KeepassXC se quedan con el cursor de
        # fábrica aunque XCURSOR_THEME diga Bibata-Material-Deep-Blue. Es el
        # mismo paquete que theme-base.nix usa en home.pointerCursor.
        cursorTheme = {
          name = "Bibata-Material-Deep-Blue";
          package = pkgs.bibata-material-deep-blue;
          size = 30;
        };
        gtk3.extraConfig = {
          gtk-application-prefer-dark-theme = 1;
        };
        gtk4.extraConfig = {
          gtk-application-prefer-dark-theme = 1;
        };
      };
      qt = {
        enable = true;
        platformTheme.name = "gtk3";
        style = {
          name = "adwaita-dark";
          package = pkgs.adwaita-qt;
        };
      };
      xdg.configFile."kdeglobals" = {
        text = ''
          [KDE]
          ColorScheme=BreezeDark
          widgetStyle=Breeze
          [General]
          colorScheme=BreezeDark
          # "Abrir terminal" de Dolphin (Shift+F4 / menu contextual) lanza el
          # terminal via KIO (KTerminalLauncherJob). Sin esta clave busca
          # konsole y, sin el paquete, falla con "No terminal emulator found".
          # El panel EMBEBIDO (F4) NO usa esto: embebe el KPart de Konsole y sin
          # konsole instalado solo muestra su aviso; no lo usamos.
          TerminalApplication=kitty
        '';
      };
      home.sessionVariables = {
        GTK_THEME = "Adwaita:dark";
        QT_QPA_PLATFORMTHEME = "gtk3";
        # Hyprland, no KDE: XDG_CURRENT_DESKTOP=KDE hace que xdg-open use kfmclient
        # (no instalado) y nunca abra el navegador (rompía gh auth login).
        XDG_CURRENT_DESKTOP = "Hyprland";
      };
    };

    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
      theme = "sddm-astronaut-theme";
      extraPackages = [ sddmTheme ];
    };

    # udisks2: Dolphin lista/monta los discos extra (sda/sdb) sin fstab
    services.udisks2.enable = true;
    # Solo el contenedor del root (nvme0n1p2) va con UDISKS_IGNORE
    # (HintIgnore -> StorageVolume.ignored): lo monta el initrd, nunca se
    # desbloquea desde el escritorio, y el volumen desencriptado ya aparece
    # via fstab. El contenedor de Mikoshi se DEJA visible a proposito: es la
    # unica forma de que Dolphin ofrezca el desbloqueo (click -> dialogo de
    # passphrase de soliduiserver, kded de plasma-workspace). Al desbloquear
    # KFilePlacesModel (kio) muestra contenedor + volumen duplicados (no hay
    # dedup); se esconde el del volumen (/dev/mapper/...) una vez con click
    # derecho -> Hide, y persiste en kfileplaces.xml (bookmark por uuid), asi
    # el contenedor queda solo: desbloquea y navega al mountpoint.
    services.udev.extraRules = ''
      # root (nvme0n1p2): contenedor LUKS, siempre montado por el initrd
      SUBSYSTEM=="block", ENV{ID_FS_TYPE}=="crypto_LUKS", ENV{ID_FS_UUID}=="b6a58d8d-5ccb-436d-8837-bbeebc89a57b", ENV{UDISKS_IGNORE}="1"
    '';
    # Daemons runtime del dashboard de Wayle (red, bluetooth, batería)
    hardware.bluetooth.enable = true;
    # Los clones de DS4 emparejan SIN bonding (Bonded: no) y el plugin input de
    # bluez >= 5.69 rechaza HID de dispositivos !bonded ("Rejected connection
    # from !bonded device") a menos que se relaje esta opción. Es el workaround
    # documentado para mandos genéricos de PS4.
    # ponytail: ClassicBondedOnly=false permite conexiones HID sin cifrar por
    # bonding (superficie del CVE-2020-27263); si algún día los mandos bondan
    # de verdad, borrar este bloque.
    hardware.bluetooth.input.General.ClassicBondedOnly = false;
    # Agente BlueZ. Sin un default agent registrado en el bus, bluez aborta el
    # emparejamiento que pide confirmar passkey:
    #   src/device.c:new_auth() No agent available for request type 2
    #   device_confirm_passkey: Operation not permitted
    # y el teclado se queda sin bondar. El panel de Caelestia solo llama
    # Device1.Pair() (quickshell 0.3.2 no implementa org.bluez.Agent1), asi que
    # el agente lo levanta blueman-applet en la sesion (hyprland-home.nix); aqui
    # se habilita el lado sistema: D-Bus org.blueman.Mechanism y sus units.
    services.blueman.enable = true;
    services.upower.enable = true;
    # Brillo de monitores externos via DDC/CI (i2c) con ddcutil
    hardware.i2c.enable = true;
    services.udev.packages = [ pkgs.ddcutil ];
    services.displayManager.gdm.enable = lib.mkForce false;
    services.desktopManager.gnome.enable = lib.mkForce false;

    programs.hyprland = {
      enable = true;
      # XWayland sigue por Steam (CEF sin backend Wayland). Obsidian y
      # OMNeT++ ya corren nativos.
      xwayland.enable = true;
    };

    environment.sessionVariables = {
      NIXOS_OZONE_WL = "1";
      # Aca vivia WLR_NO_HARDWARE_CURSORS=1: apagaba el plano de cursor por
      # hardware y obligaba a un repintado del compositor por CADA movimiento del
      # mouse. Con amdgpu/RADV el cursor va por hardware (gratis). Si algun dia
      # aparece un cursor duplicado o con lag, esa es la linea a devolver.
    };

    environment.systemPackages = with pkgs; [
      mpvpaper
      cliphist
      # El tema debe estar en systemPackages para que `pathsToLink =
      # [ "/share/sddm" ]` lo enlace en /run/current-system/sw/share/sddm.
      # `extraPackages` solo lo mete en el entorno de SDDM: sin esto, SDDM
      # reporta "theme doesn't exist" y cae al tema embedded.
      sddmTheme
      # wayle fuera: el shell es Caelestia (modules/desktop/caelestia.nix).
      # El lock/idle tambien son de Caelestia, no hyprlock/hypridle.
      wl-clipboard
      # Color picker del portal: xdg-desktop-portal-hyprland necesita hyprpicker
      # (o slurp) para implementar PickColor (el "eyedropper" del Chroma Key de
      # Shotcut y cualquier app que use el portal Screenshot). Sin él:
      # "[ERR] Neither slurp nor hyprpicker found. We can't pick colors."
      hyprpicker
      polkit_gnome
      brightnessctl
      ddcutil
      jq # parsing de hyprctl -j en monitor-mirror.sh
    ];

    # security.pam.services.hyprlock ya no aplica: hyprlock se elimino y el lock
    # de Caelestia usa sus propias unidades PAM dentro del paquete
    # (assets/pam.d/{passwd,fprint}), no /etc/pam.d. El trap de fprintAuth
    # (default true con fprintd) sigue afectando a login/sddm/sudo, por eso el
    # modulo fingerprint mantiene login/sddm en fprintAuth=false.

    security.polkit.enable = true;
    # Montar/desbloquear discos (udisks2) sin pedir contraseña al usuario wheel
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (subject.isInGroup("wheel") &&
            (action.id == "org.freedesktop.udisks2.filesystem-mount" ||
             action.id == "org.freedesktop.udisks2.filesystem-mount-system" ||
             action.id == "org.freedesktop.udisks2.filesystem-unmount-others" ||
             action.id == "org.freedesktop.udisks2.filesystem-unmount-others-seat" ||
             action.id == "org.freedesktop.udisks2.encrypted-unlock" ||
             action.id == "org.freedesktop.udisks2.encrypted-unlock-system" ||
             action.id == "org.freedesktop.udisks2.encrypted-lock")) {
          return polkit.Result.YES;
        }
      });
    '';

    xdg.portal = {
      enable = true;
      # Hyprland tiene su propio portal; wlr sobra y solo duplica D-Bus.
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      config.hyprland.default = [ "hyprland" "gtk" ];
    };

    # Las fuentes viven en modules/theming/theme-base.nix; no se duplican acá.

    # El agente polkit corre via exec-once en hyprland-home.nix; este servicio
    # nunca arrancaba (graphical-session.target inactivo con systemd.enable=false).
    # Nota: dos agentes polkit a la vez rompen los diálogos de autenticación.

  };
}
