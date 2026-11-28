{ ... }:

{
  # El stack de audio no es especifico de AMD ni del escritorio: la VM tambien lo
  # usa. Antes estaba duplicado byte por byte en amd-common.nix y en
  # hosts/vm/configuration.nix.
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # jack.enable se quito: nixpkgs lo depreco porque exporta LD_LIBRARY_PATH
    # global (impureza). El unico consumidor era Mixxx, que ahora se envuelve
    # con el pw-jack de pipewire.jack en modules/apps/media.nix.
  };

  # Headset Bluetooth barato (AZ09) sobre MediaTek MT7921: al empezar el audio
  # el equipo abre un SCO (HFP/manos libres) y el firmware tumba el A2DP
  # ("corrupted SCO packet", "SCO packet for unknown connection handle"). Se
  # dejan solo roles A2DP: sin HFP/HSP no hay SCO. SBC en vez de AAC: menos
  # latencia y mas robusto en adaptadores chinos; el micro interno sigue
  # disponible para llamadas.
  services.pipewire.wireplumber.extraConfig."51-bluez-a2dp" = {
    "monitor.bluez.properties" = {
      "bluez5.roles" = [ "a2dp_sink" "a2dp_source" ];
      "bluez5.enable-sbc-xq" = true;
      "bluez5.codecs" = [ "sbc" "sbc_xq" ];
    };
  };

  # Prioridad realtime para pipewire (necesita RT para latencia baja sin xruns).
  security.rtkit.enable = true;
}
