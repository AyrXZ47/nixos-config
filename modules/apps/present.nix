# present: un entrypoint para presentar desde NixOS en cualquier pantalla.
# Reemplaza la cadena manual de wf-recorder + ffmpeg + catt que quedaba en
# /tmp y se perdía. El detalle de por qué HLS y no GND para Chromecast está
# en el encabezado de present/present.sh y en el README ("Presentar en clase").
#
# Va en home (no en el sistema) porque captura la pantalla de la sesión
# Wayland y lanza procesos del usuario. El único pedazo de sistema es el
# puerto 7236 en el firewall (el mismo del RTSP de WFD): vive en
# modules/apps/desktop.nix.
{ pkgs, ... }:

let
  py = pkgs.python3.withPackages (ps: [ ps.pychromecast ]);

  hlsServer = pkgs.writeText "present-hls-server.py"
    (builtins.readFile ./present/present-hls-server.py);
  castClient = pkgs.writeText "present-cast.py"
    (builtins.readFile ./present/present-cast.py);

  # Los mismos plugins que ve GND (el wrapper de la app los pone en su
  # GST_PLUGIN_SYSTEM_PATH). `present diag` los inspecciona con este path para
  # no reportar "FALTA" por un plugin path vacío.
  gstPlugins = pkgs.lib.makeSearchPath "lib/gstreamer-1.0"
    (with pkgs.gst_all_1; [
      gstreamer
      gst-plugins-base
      gst-plugins-good
      gst-plugins-bad
      gst-plugins-ugly
    ]);

  present = pkgs.writeShellApplication {
    name = "present";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      gnused
      gnugrep
      procps
      util-linux
      iproute2
      jq
      curl
      gnutar
      # descubrimiento y control
      avahi
      networkmanager
      iw
      gst_all_1.gstreamer
      py
      # captura / encode / servidor
      wf-recorder
      ffmpeg
      pipewire
      wireplumber
      # UI y avisos
      fuzzel
      libnotify
      # Miracast
      gnome-network-displays
    ];
    text = builtins.replaceStrings
      [ "@hlsServer@" "@castClient@" "@gstPlugins@" ]
      [ "${hlsServer}" "${castClient}" "${gstPlugins}" ]
      (builtins.readFile ./present/present.sh);
  };
in
{
  home.packages = [ present ];
}
