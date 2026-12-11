# present: un entrypoint para presentar desde NixOS.
# Camino principal: Brave con flags de Cast Streaming (espejo real, sin
# reproductor en el televisor). `present cast` (HLS) queda como último recurso:
# el receptor lo pinta como video, con barra de tiempo. GND/Miracast se retiró.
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
      # cast por Chromium (Brave): espejo real, sin reproductor en la TV
      brave
      # baja latencia real: Sunshine host, app Moonlight en la TV
      sunshine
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
