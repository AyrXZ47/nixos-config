# CLI local de producción audiovisual con IA (`aiv`). Se importa desde
# modules/apps/media.nix (pc y laptop).
#
# El runtime pesado vive fuera del cierre Nix en ~/.local/share/{comfyui,video-ai}
# (venv ROCm + modelos RVM/BiRefNet/Whisper/ComfyUI), porque torch con ROCm no
# está cacheado en cache.nixos.org. Este módulo solo enlaza el launcher de
# scripts/video-ai/aiv al PATH del usuario; la skill homónima documenta el uso.
{ ... }:
{
  home.file.".local/bin/aiv".source = ../../scripts/video-ai/aiv;
}
