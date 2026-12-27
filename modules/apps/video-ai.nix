# CLI local de producción audiovisual con IA (`aiv`). Se importa desde
# modules/apps/media.nix (pc y laptop).
#
# Empaqueta los launchers y sus scripts juntos en el mismo $out/bin para que
# `dirname(readlink -f $0)/aiv.py` (y los demás) funcionen también desde el
# perfil de Nix. El runtime pesado (venvs ROCm, modelos, style kit, voz) vive
# fuera del cierre Nix en ~/.local/share/{comfyui,video-ai} para no compilar
# torch en cada rebuild.
{ pkgs, ... }:
let
  videoAi = pkgs.stdenvNoCC.mkDerivation {
    pname = "video-ai-scripts";
    version = "0.2.0";
    src = ../../scripts/video-ai;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin
      cp -r . $out/bin/
      rm -rf $out/bin/__pycache__
      chmod +x $out/bin/aiv $out/bin/aiv-post $out/bin/aiv-tag \
               $out/bin/aiv-voice-enhance $out/bin/aiv-voice-clone \
               $out/bin/*.py
      runHook postInstall
    '';
  };
in
{
  home.packages = [ videoAi ];
}
