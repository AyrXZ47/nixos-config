# Escritorio gráfico para pc/laptop/vm: navegador, Dolphin + stack KDE,
# OnlyOffice, apps de escritorio y el cliente de virt-manager. Las suites
# pesadas (engineering/media/dev) NO se importan acá: la VM conserva GUI sin
# arrastrarlas.
{ config, pkgs, lib, ... }:

{
  # KDE Connect: daemon + puertos 1714-1764. Solo hosts con GUI; server/vm no
  # lo necesitan (la VM sí, porque conserva escritorio).
  programs.kdeconnect.enable = true;

  # Puertos de presentar (modules/apps/present.nix):
  #  - 7236/tcp: vivo HLS de `present cast` (último recurso; el receptor Cast
  #    tiene que poder pedir playlist y segmentos a la laptop).
  #  - 47984/47989/47990 tcp + 47998-48000 udp: Moonlight/Sunshine, el camino
  #    de baja latencia (`present moon`). 47990 es el web UI de pairing.
  # Miracast/GND se retiró: nunca funcionó (Matroska + puerto aleatorio + el
  # sink no aparece), así que los puertos del WFD (67/123/7236 udp) sobran.
  networking.firewall.allowedTCPPorts = [ 7236 47984 47989 47990 48010 ];
  networking.firewall.allowedUDPPorts = [ 47998 47999 48000 ];

  # Apps de escritorio que se configuran desde Home Manager.
  home-manager.users.yovick = {
    imports = [
      ./dolphin.nix
      ./present.nix
    ];

    home.packages = [
      # Obsidian con el electron del canal (43.8.3): verificado 2026-11-05, la
      # ventana renderiza bien. Sin override para no arrastrar electron_42
      # (EOL). `glib` (gio) viaja en home/default.nix para el trash del sistema.
      pkgs.obsidian
    ];

    # ── Ferdium: UDP de WebRTC (Discord) ─────────────────────────────────────
    # Ferdium trae `webRTCIPHandlingPolicy = "disable_non_proxied_udp"` en sus
    # defaults (verificado en el app.asar de 7.2.3: `const n =
    # "disable_non_proxied_udp"` y `webRTCIPHandlingPolicy: n`). Eso es Chromium
    # mandando el UDP de WebRTC *solo* por un proxy; sin proxy configurado no
    # hay candidato ICE. Sintoma exacto: la señalización (WSS/TCP 443) conecta,
    # Discord muestra la llamada como unida, la cámara local se ve y el anillo
    # de "estás hablando" se enciende (todo es local), pero no entra ni sale
    # audio ni vídeo — nadie te ve, nadie te oye, vos no oís a nadie. Brave, con
    # la política por default, funciona, y eso despista (parece un problema de
    # red). Verificado 2026-12-01 en pc: ningún socket UDP de ferdium contra los
    # SFU de Discord, y STUN respondiendo por IPv4 e IPv6 desde el mismo host.
    # Se corrige a "default" (UDP directo) en cada activación y SOLO si sigue en
    # el valor roto: si algún día elegís otra política a mano, no se toca.
    home.activation.ferdium-webrtc-udp = ''
      ferdium_settings="$HOME/.config/Ferdium/config/settings.json"
      if [ -f "$ferdium_settings" ] &&
        ${pkgs.jq}/bin/jq -e '.webRTCIPHandlingPolicy == "disable_non_proxied_udp"' "$ferdium_settings" >/dev/null 2>&1; then
        ferdium_tmp="$(mktemp)"
        ${pkgs.jq}/bin/jq '.webRTCIPHandlingPolicy = "default"' "$ferdium_settings" >"$ferdium_tmp" &&
          mv "$ferdium_tmp" "$ferdium_settings"
      fi
    '';

    # KDE Connect: sembrar notificaciones SOLO entre NixOS y Android. Entre
    # pc y laptop no viajan en ninguna direccion (son contextos independientes).
    # La config es por device-id y la escribe kdeconnectd; se recorre
    # ~/.config/kdeconnect/<id>/ en cada activacion y se mira el `type` del
    # peer en trusted_devices: phone/tablet habilitan send+receive; desktop
    # deshabilita ambos. `rm` del config del plugin borra la lista
    # `[applications]` (apps silenciadas/blacklist): al quedar vacia, cada app
    # nueva se agrega activa y se manda todo.
    # Falta el lado Android (no se puede seedear desde NixOS): permiso de
    # acceso a notificaciones + plugin "Notifications" activo + excluir la app
    # de la optimizacion de bateria.
    home.activation.kdeconnectSeed = ''
      if [ -d "$HOME/.config/kdeconnect" ]; then
        for d in "$HOME"/.config/kdeconnect/*/; do
          [ -f "$d/config" ] || continue
          devid="$(basename "$d")"
          devtype="$(${pkgs.gawk}/bin/awk -v id="$devid" '
            $0 == "[" id "]" { found = 1; next }
            /^\[/ { found = 0 }
            found && /^type=/ { sub(/^type=/, ""); print; exit }
          ' "$HOME/.config/kdeconnect/trusted_devices" 2>/dev/null || true)"
          case "$devtype" in
            phone|tablet) send=true; recv=true ;;
            *) send=false; recv=false ;;
          esac
          cfg="$d/kdeconnect_sendnotifications/config"
          mkdir -p "$d/kdeconnect_sendnotifications"
          rm -f "$cfg"
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$d/config" --group Plugins \
            --key kdeconnect_sendnotificationsEnabled --type bool "$send"
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$d/config" --group Plugins \
            --key kdeconnect_notificationsEnabled --type bool "$recv"
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$cfg" --group General --key generalPersistent --type bool false
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$cfg" --group General --key generalIncludeBody --type bool true
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$cfg" --group General --key generalSynchronizeIcons --type bool true
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$cfg" --group General --key generalUrgency --type int 0
        done
        systemctl --user try-restart app-org.kde.kdeconnect.daemon-autostart.service >/dev/null 2>&1 || true
      fi
    '';
  };

  # OnlyOffice reemplaza a LibreOffice. El módulo (no solo el paquete) pasa
  # las fuentes del sistema al FHS env; sin él OnlyOffice no usa fontconfig.
  programs.onlyoffice.enable = true;

  # Menú de aplicaciones estándar: sin esto algunas apps (KDE/Electron) no
  # aparecen en los lanzadores porque no hay applications.menu en xdg/menus.
  environment.etc."xdg/menus/applications.menu".text = ''
    <!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"
      "http://www.freedesktop.org/standards/menu-spec/menu-1.0.dtd">
    <Menu>
      <Name>Applications</Name>
      <DefaultAppDirs/>
      <DefaultDirectoryDirs/>
      <DefaultMergeDirs/>
      <Layout>
        <Merge type="all"/>
      </Layout>
    </Menu>
  '';

  # Extensiones de Brave por política:
  # - OpenCode Browse: `normal_installed` la instala sola pero deja
  #   desactivarla; el pairing (`browse pair`) sigue siendo un consentimiento
  #   del navegador. El CLI/MCP vive en modules/apps/opencode.nix.
  # - Obsidian Web Clipper: descartado por el usuario el 2026-11-27. `removed`
  #   lo desinstala en el próximo rebuild y evita que se reinstale.
  environment.etc."brave/policies/managed/extensions.json".text =
    builtins.toJSON {
      ExtensionSettings = {
        "mfnicocicmmlkpjnaffgihfjhdgjkdjg" = {
          installation_mode = "normal_installed";
          update_url = "https://clients2.google.com/service/update2/crx";
        };
        "cnjifjpddelmedmihgijeibhnjfabmlf" = {
          installation_mode = "removed";
        };
      };
    };

  # Defaults de Brave: sin política a propósito. El navegador arranca con lo
  # que tenga el perfil y el usuario elige todo desde la UI. La policy de
  # extensions.json solo instala browse y retira el clipper; no cambia
  # preferencias del navegador.

  environment.systemPackages = with pkgs; [
    # Navegador único. Brave incluye "Private Window with Tor" (no es el Tor
    # Browser endurecido, pero cubre onion y circunvención).
    brave

    keepassxc
    # Ferdium: agregador de mensajería. Arranca desde SUPER+W (time-to-work),
    # oculto en el workspace especial "communication"; no al encender el host.
    ferdium

    # Cliente de virt-manager. En pc/laptop el daemon lo habilita
    # modules.desktop.virtualisation; en la VM queda solo el cliente (no hay
    # libvirtd anidado).
    virt-manager

    # Audio Routing
    qpwgraph

    # Ventoy copia ISOs; popsicle es la GUI para el mismo flujo.
    popsicle
  ] ++ (with pkgs.kdePackages; [
    # Dolphin standalone (sin Plasma) necesita el stack KIO completo para
    # desbloquear/montar discos (kded, kio-extras: prompts de passphrase,
    # kioslaves). plasma-workspace aporta el modulo kded "soliduiserver" que
    # muestra el dialogo de passphrase al hacer click en un disco LUKS (Solid
    # depende de el: llama a org.kde.kded6 /modules/soliduiserver; sin el, el
    # click se cuelga). kdeconnect-kde NO va acá: lo provee
    # programs.kdeconnect (modules/core/networking.nix).
    dolphin
    kio
    kio-extras
    kio-fuse
    kded
    plasma-workspace
    # Ark NO es solo el GUI de archivos comprimidos: sus plugins
    # compressfileitemaction.so y extractfileitemaction.so son los que le dan a
    # Dolphin las acciones "Comprimir" y "Extraer" del menú contextual. Sin Ark
    # el menú desaparece, aunque el resto de KIO siga instalado. (Verificado
    # 2026-12-09 con `find /nix/store/...-ark-*/ -name '*fileitemaction*'`.)
    # Si algún día se quiere sacar, hay que reemplazar esos plugins primero.
    ark
    okular
    partitionmanager
    filelight
  ]);
}
