# present: un entrypoint para presentar desde NixOS.
# Camino principal: Brave con flags de Cast Streaming (espejo real, sin
# reproductor en el televisor). El resto es HDMI vía monitor-mirror.sh.
# GND/Miracast y el HLS se retiraron: el primero nunca conectó y el segundo el
# receptor lo pinta como video con barra de tiempo.
#
# Va en home (no en el sistema) porque lanza apps de la sesión. No necesita
# ningún puerto de firewall: el cast de Chromium sale por UDP hacia la TV y
# HDMI es local.
{ pkgs, ... }:

let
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
      # diagnóstico
      avahi
      networkmanager
      iw
      pipewire
      wireplumber
      # UI y avisos
      fuzzel
      libnotify
      # cast real: Chromium (espejo sin reproductor en la TV)
      brave
    ];
    text = builtins.readFile ./present/present.sh;
  };
in
{
  home.packages = [ present ];
}
