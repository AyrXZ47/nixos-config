---
name: video-ai
description: >
  Edición de video con IA local en esta PC (RX 7600): quitar fondos con RVM
  (video) o BiRefNet (imágenes), transcribir con Whisper Vulkan, auto-cut por
  pausas, subtítulos SRT, composición/overlay, upscale Real-ESRGAN y generación
  con ComfyUI (Wan 2.2 / SDXL). Usala cuando el usuario pida producir, editar,
  cortar, exportar o experimentar con video/audiovisual, quitar fondo, Chroma
  Key, subtitular, upscale o generar clips. El CLI es `aiv`.
---

# Producción audiovisual con IA local (`aiv`)

Todo el stack corre en la PC, sin subir archivos a la nube. El comando es
`aiv` (symlink a `scripts/video-ai/aiv` en nixos-config; launcher del venv
ROCm de ComfyUI). Empezá siempre con:

```bash
aiv doctor
```

## Recetas

### Quitar fondo (matting IA)

```bash
# Video (persona): RVM en GPU. Salida alpha ProRes 4444 .mov
aiv matte clip.mp4 -o clip_matte.mov                 # o default junto al clip
aiv matte clip.mp4 --bg '#ff00ff' -o comp.mp4        # fondo color sólido, H.264 + audio
aiv matte clip.mp4 --bg fondo.png -o comp.mp4        # compone sobre imagen/video
aiv matte clip.mp4 --bg '#ff00ff' --despill green -o comp.mp4

# Imagen: BiRefNet (cualquier objeto, CPU ~15-30 s) o RVM (personas, GPU)
aiv matte foto.jpg -o foto_matte.png                 # PNG RGBA
aiv matte foto.jpg --model rvm -o foto_matte.png     # más rápido, solo humanos
```

- **Video → RVM** (`--variant resnet`, default; `mobilenet` más liviano).
  Procesa secuencialmente con memoria recurrente (sin parpadeo). Conserva la
  resolución original por defecto (`--max-size 0`); `--max-size 1920` achica
  la salida si se busca velocidad. `--despill green|blue` limpia derrame de
  pantalla verde/azul.
- **Imagen → BiRefNet** (`--model birefnet`, default): segmenta cualquier
  objeto saliente. Corre en CPU porque a 1024 px no entra en los 8 GB de VRAM
  con el escritorio abierto; no lo pongas en video (usá RVM). `--model auto`
  elige BiRefNet para imagen y RVM para video.
- El `.mov` alpha es ProRes 4444 (`yuva444p10le`, con audio AAC). Pesa ~20 MB
  por 3 s a 720p; para clips largos usá `--bg` (compone directo) o `--out
  salida.webm` (VP9 alpha). Para editarlo en Shotcut: poné el `.mov` en V2
  sobre el fondo en V1.
- RVM está entrenado para **personas**. Para objetos/superficies en video hace
  falta otra herramienta (SAM 2 / MatAnyone): no está instalada, proponerla
  antes de improvisar.

### Componer un alpha sobre otra imagen/video

```bash
aiv compose clip_matte.mov fondo.png out.mp4
aiv compose clip_matte.mov fondo.mp4 out.mp4 --audio voz.wav
```

El fondo se escala y recorta tipo “cover” al tamaño del foreground. El audio
sale del foreground (o de `--audio` si el foreground no tiene).

### Transcribir y subtitular (Whisper large-v3 Vulkan)

```bash
aiv transcribe video.mp4                  # deja video.srt y video.json junto al video
aiv transcribe video.mp4 -o /ruta/base    # base sin extensión
aiv transcribe video.mp4 --words          # cortes palabra por palabra (karaoke)
```

Usa `~/whisper.cpp/models/ggml-large-v3.bin` + VAD Silero y filtro de audio
(highpass/afftdn) igual que `subtitular`. Modelo 3B en GPU Vulkan (~3 s por
10 s de audio). Revisá siempre el SRT: Whisper puede alucinar en silencios.

### Auto-cut por pausas

```bash
aiv autocut raw.mp4 -o cut.mp4                      # transcribe y corta
aiv autocut raw.mp4 -o cut.mp4 --json raw            # reusa raw.json de transcribe
aiv autocut raw.mp4 --min-gap 0.7 --pad 0.15         # pausas >=0.7s se eliminan
```

- Detecta intervalos de voz por segmentos de Whisper, los une si la pausa
  entre ellos es menor a `--min-gap` (default 0.5 s) y recorta el resto con
  ffmpeg (re-encode H.264/AAC, CFR). Deja `<out>.cuts.json` con los intervalos
  conservados y los segundos eliminados.
- Sirve para talking-head/YouTube; **siempre revisá** el resultado (puede
  cortar respiraciones o muletillas que sí querías, o silencios que no).
- No usa `auto-editor`; no hace falta instalarlo.

### Upscale (Real-ESRGAN Vulkan)

```bash
aiv upscale foto.jpg --scale 2 -o foto_x2.png
aiv upscale clip.mp4 --scale 4 -o clip_x4.mp4
```

Modelos: `realesrgan-x4plus` (default), `realesrgan-x4plus-anime`,
`realesrnet-x4plus`, `realesr-animevideov3`. Es por frame en PNG -> es lento
en video (0.5 s de 640x360 tardó ~24 s); usarlo en tomas cortas o stills.

### Generación local con ComfyUI (Wan 2.2 5B / Animagine XL)

```bash
aiv comfy start      # levanta http://127.0.0.1:8188 en background (log en video-ai/run/comfy.log)
aiv comfy status
aiv comfy stop
```

- App: `~/.local/share/comfyui/app` (v0.45.4); venv ROCm: `~/.local/share/comfyui/venv`;
  modelos: `~/.local/share/comfyui/models` (Wan 2.2 5B, VAE, UMT5, Animagine
  XL, BiRefNet en `background_removal/`). El arranque usa `scripts/comfy_run.sh`
  (exporta las libs Nix que necesita torch).
- ComfyUI tiene nodo nativo `Remove Background` con BiRefNet (`LoadBackgroundRemovalModel`
  + `RemoveBackground`) pero a 1024 px OOM-ea en la RX 7600 de 8 GB; por eso
  `aiv matte` para imágenes carga el modelo en CPU. No lo fuerces a GPU sin
  bajar resolución/VRAM.
- Para generación, usar workflows/API HTTP en 8188; si hay que automatizar una
  generación repetible, escribir un JSON de workflow y postearlo a `/prompt`.
- `generate_video` nativo de OpenCode es de pago/Console API: preferir ComfyUI
  local salvo que el usuario pida el modelo de nube.

## Reglas de trabajo

- No pises originales: los comandos crean `*_matte`, `*_comp`, `*_autocut` salvo
  `-o` explícito. Trabajar en `/tmp/opencode` para pruebas y dejar los
  resultados finales junto al proyecto o donde pida el usuario.
- Verificá siempre con `ffprobe` (codec, dimensiones, fps, duración, audio) y
  mirá al menos un frame del resultado (`ffmpeg -ss ... -frames:v 1 ...jpg` y
  `read` nativo).
- Matting/autocut son IA: pueden fallar en bordes, pelo, manos, objetos
  verdes, voces bajas o música. Mostrar/avisar antes de dar por cerrado.
- **Local vs nube**: todo lo de arriba es local. `narravoz` (edge-tts) manda
  texto a Microsoft: si el contenido es confidencial, no usarlo; pedir TTS
  local (Piper) antes.
- Si hay que cambiar modelos o dependencias del venv, tocar un archivo por vez,
  probar `aiv doctor` y no romper ComfyUI ni las libs pineadas en
  `~/.local/share/comfyui/roots`.
- El código del CLI vive en `scripts/video-ai/` (repo nixos-config) y queda
  enlazado en `~/.local/bin/aiv`; la skill en
  `modules/apps/opencode-skills/video-ai/`. Mantener ambos sincronizados.
