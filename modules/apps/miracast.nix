{ pkgs, ... }:

{
  # Miracast (Wi-Fi Display, lo mismo que "Windows+K" en Windows): la app
  # GNOME pide el screencast al portal y lo transmite a la TV por P2P Wi-Fi.
  # Requiere red con NetworkManager + adaptador Wi-Fi con soporte P2P;
  # la TV debe estar en "Screen Mirroring" / "Smart View".
  #
  # Se usa SOLO para Miracast (`present miracast`, que la lanza con log).
  # Su backend de Chromecast está roto y no se usa: manda Matroska por un
  # puerto efímero, el receptor contesta LOAD_CANCELLED y el firewall ni
  # siquiera abriría ese puerto. Para Chromecast está `present cast` (HLS en
  # 7236). Evidencia y decisión: README, "Presentar en clase".
  #
  # dnsmasq: GND lo invoca por NOMBRE para servir DHCP en la interfaz
  # p2p-dev-wlpXsY una vez armado el grupo Wi-Fi. Sin el en PATH la TV nunca
  # recibe IP, la sesion de video no arranca y GND aborta con "connection
  # established .. connection lost". Va como paquete de usuario (no de sistema)
  # porque lo lanza la app de la sesion. Los puertos que tambien hacen falta
  # viven en modules/apps/desktop.nix: este archivo se importa desde
  # home/default.nix y no puede tocar el firewall del sistema.
  home.packages = with pkgs; [
    gnome-network-displays
    dnsmasq
  ];
}
