---
name: video-ai
description: >
  Producción audiovisual con IA local en esta PC (RX 7600): edición asistida,
  matte (RVM/BiRefNet), transcripción Whisper, auto-cut, subtítulos dinámicos,
  upscale, ComfyUI, realce de voz local (Resemble Enhance), clonación de voz
  local (ZONOS3-Mini), y el flujo "tú montas en Shotcut, yo automatizo":
  mockups, exportación 2K para YouTube, portada con cara, capítulos con
  timestamps y clips verticales 1080 para redes. Usala cuando el usuario pida
  producir, editar, cortar, exportar, subtitular, clonar/mejorar voz,
  quitar fondos, mockups o clips de redes.
---

# Producción audiovisual con IA local (`aiv`)

Todo corre local en la PC (salvo `narravoz`/edge-tts, que es nube). Empezá con:

```bash
aiv doctor
```

## Herramientas instaladas (fuera de Nix, no rebuild)

- `~/.local/share/comfyui/venv` — torch 2.13 ROCm 7.1 + transformers; lo usan
  `aiv` y `aiv-post` (matte, audio, transcripción, etc.).
- `~/.local/share/video-ai/venv-enhance` — Resemble Enhance (realce de voz).
- `~/.local/share/video-ai/venv-tts` — ZONOS3-Mini (clonación de voz) +
  transformers main. OmniVoice se probó y se descartó (salida robótica/ruidosa).
- Modelos/pesos: `~/.local/share/video-ai/models`, `~/.local/share/video-ai/hf`
  (HF_HOME fijado ahí; `~/.cache/huggingface` es symlink), RVM en
  `~/.local/share/video-ai/models/rvm`, BiRefNet en
  `~/.local/share/comfyui/models/background_removal`.
- Estilo reutilizable: `~/.local/share/video-ai/style/` (fondos
  `bg_studio_*.png`, cards, tags, `ui_moonlight.png`, `cinematic_soft.cube`,
  plantilla `make_assets_template.py`). Retrato del creador para portadas:
  `~/.local/share/video-ai/portrait/creator.png`.
- Perfil de voz por defecto: `~/.local/share/video-ai/voice/ref_raw.wav` +
  `profile.txt` (actualizar con 15–40 s de voz limpia para mejorar el clon).
- No agregar torch/paquetes pesados a Nix: los rebuilds no deben compilar días.
  Todo va en venvs bajo `~/.local/share/video-ai` con las libs pineadas de
  `~/.local/share/comfyui/roots`.

## Flujo C (preferido): tú montas en Shotcut, yo automatizo

### 1. Mockups de creatividad
Para probar una idea rápido (15–40 s) antes de editar todo:
- Reutilizar `~/.local/share/video-ai/style/` (fondos, cards, tags, UI falsa,
  LUT) y el ejemplo reproducible del proyecto
  `/mnt/nightcity/Videos/Yovick RZ/lap_monitor/laptop_como_monitor_2k/edit/`
  (`make_assets.py`, `render_shots.py`, `build_audio.py`, `make_subs.py`).
- Sustituir texto/tags con `aiv-tag "TEXTO" salida.png [--accent cyan|magenta|green|red]`.
- Estilo del canal: fondos oscuros neón azul/púrpura/teal, tags de cristal
  arriba a la izquierda, cards con Inter Black, acento cyan/magenta, speaker
  alternando lado derecho/izquierdo, UI/diagramas mock, música synth original
  a bajo volumen, voz normalizada a -14 LUFS, LUT suave + vibrance + sharpen.
- Mostrar el mockup al usuario antes de escalar a video largo.

### 2. Cuando el usuario dice "ya está listo para exportar en Shotcut"
1. Pedir/leer el `.mlt` guardado (es XML: pistas, recursos, filtros, perfil) y
   **no** dar por hecho que `melt` headless reproduce igual los `qtblend` de la
   GUI; para el master final usar la exportación de Shotcut:
   - abrir Shotcut con el proyecto (si no está abierto),
   - Exportar Video a 2560×1440 (o 4K si el master lo amerita), H.264 High,
     calidad alta/CRF ~15, audio AAC 320 kbps,
   - guardar como `master.mp4` (sin subtítulos dinámicos quemados).
   Si hay `hypruse` disponible, manejar la GUI; si no, dejar los pasos exactos
   al usuario y continuar con el archivo exportado.
2. `melt` sirve para diagnóstico/inspección de frames o proyectos simples,
   pero verificar siempre un frame contra Shotcut antes de confiar un export.

### 3. Paquete automático de publicación
Con el video ya exportado (o cualquier master `.mp4/.mov`):

```bash
aiv-post youtube master.mp4 \
  --out-dir entrega_mi_video \
  --title "Título del video para la portada" \
  --srt subtitulos_corregidos.srt \
  --social-clips 3
```

Genera de un jalón:
- `entrega_mi_video/youtube_2k.mp4` — **2560×1440**, H.264 High CRF 15, audio
  AAC 320k normalizado a -14 LUFS (sin subtítulos quemados). Aplica por
  defecto el grade del canal: LUT `style/cinematic_soft.cube` al 0.65 +
  vibrance 0.20 + unsharp 0.25. Opciones: `--no-grade` para desactivarlo,
  `--lut ruta.cube`, `--lut-strength`, `--vibrance`, `--sharpen`, y
  `--supersample` (renderiza filtros a 2x y baja con Lanczos; lento, solo si
  hace falta suavizar bordes de gráficos). Si el master de Shotcut ya viene
  graduado, exportá con `--no-grade` para no duplicar el look.
- `entrega_mi_video/thumbnail_youtube.jpg` — 1280×720 con la cara del creador
  (usa por defecto `portrait/creator.png`; opciones `--portrait ruta.png` o
  `--face-time 12` para extraer un frame del video y mattear con RVM).
- `entrega_mi_video/chapters.txt` y `youtube_description.txt` — capítulos con
  timestamps exactos generados desde el SRT/transcripción para pegar en
  YouTube (`00:00 Inicio`, `00:31 ...`). Revisar títulos y ajustar si hace
  falta; `--srt` evita transcribir de nuevo y da los tiempos buenos.
- `entrega_mi_video/social/short_01.mp4 ...` — clips verticales
  **1080×1920, 30 fps**, con fondo blur, video principal 16:9 (también
  graduado con el mismo look), tag superior, y **subtítulos dinámicos palabra
  por palabra** (pop/fade, colores por keyword). `--segments "12-38;70-95"`
  fuerza cortes; `--social-clips N` elige los N mejores automáticamente. Los
  clips sociales sí llevan subtítulos dinámicos; el de YouTube **no**.

Verificar siempre `.mp4` con `ffprobe` (resolución/duración/audio) y mirar al
menos un frame de la portada y de un clip social antes de reportar.

## Flujo A/B: edición y apoyo técnico

### Matting (fondo transparente)
```bash
aiv matte video.mp4 -o video_matte.mov                  # RVM GPU, alpha ProRes 4444
aiv matte video.mp4 --bg '#ff00ff' --despill green -o comp.mp4
aiv matte foto.jpg -o foto_matte.png                    # BiRefNet CPU
aiv matte foto.jpg --model rvm -o foto_matte.png
```
- Video → RVM (`--variant resnet` default; `mobilenet` liviano). Mantiene
  resolución original (`--max-size 0` default; `--max-size 1920` para bajar).
  `--despill green|blue` limpia derrame.
- Imagen → BiRefNet (cualquier objeto, CPU ~15–35 s) o RVM (personas).
- RVM está entrenado para personas; objetos/artefactos en video requieren
  SAM 2/MatAnyone o masks compuestas (como `124831` escritorio: key verde +
  máscara estática de gear + alpha RVM).
- `aiv compose fg_alpha.mov fondo out.mp4` superpone; el `.mov` alpha se puede
  poner en V2 sobre un fondo en Shotcut.

### Transcripción, auto-cut y subtítulos
```bash
aiv transcribe video.mp4                  # .srt + .json junto al video
aiv transcribe video.mp4 --words          # (si hace falta, sumar --max-len 1 --split-on-word)
aiv autocut raw.mp4 -o cut.mp4            # corta pausas >= --min-gap, deja cuts.json
```
- Whisper large-v3 Vulkan + VAD. **Los timestamps con pausas muy largas pueden
  desfasarse**; en videos con silencios grandes verificar contra energía/audio o
  transcribir por bloques locales. Para subtítulos planos revisar siempre el SRT.

### Realce de voz local (tipo Adobe Podcast Enhance)
```bash
aiv-voice-enhance grabacion.wav salida.wav               # nfe=16, default práctico
aiv-voice-enhance grabacion.wav salida.wav --nfe 32      # más calidad, más lento
aiv-voice-enhance grabacion.wav salida.wav --denoise-only # rápido
```
- Resemble Enhance (MIT) en GPU ROCm: denoise + restauración de voz 44.1 kHz.
  En RX 7600 es pesado (~1–2 min por 10 s con nfe=16; denoise-only ~15 s/3 s).
  Salida queda con headroom a -1 dBFS; normalizar en la mezcla final.
- Acepta audio o video (extrae pista con ffmpeg); salida WAV mono 44.1 kHz.

### Clonación de voz local
```bash
aiv-voice-clone "Hola, este es un texto con mi voz clonada." -o voz.wav
aiv-voice-clone --text-file guion.txt -o voz.wav --language es --seed 7
aiv-voice-clone "..." --ref-audio ~/.local/share/video-ai/voice/ref_raw.wav -o voz.wav
```
- ZONOS3-Mini-hf (Apache 2.0) en GPU ROCm; 44.1 kHz mono; 43 idiomas (es);
  ~2.4 GB VRAM; ~5 s de audio en ~18 s (luego de cargar ~4 s).
- Usa por defecto el perfil `voice/ref_raw.wav`; para mejorar el clon,
  reemplazarlo por 15–40 s de voz limpia (sin música/ruido) y actualizar
  `voice/profile.txt`. `--speaker-cfg-scale > 1` no recomendado (puede degradar).
- OmniVoice 0.2.1 se probó y se descartó por calidad (voz robótica/ruidosa,
  24 kHz, pesos CC-BY-NC): no usarlo ni como alternativa; ZONOS3-Mini es el
  único clonador validado.
- **Nunca** clonar una voz sin consentimiento; el usuario solo usa su propia voz.

### Upscale y ComfyUI
```bash
aiv upscale clip.mp4 --scale 2 -o clip_x2.mp4
aiv comfy start|status|stop                # ComfyUI en 127.0.0.1:8188
```

## Reglas de trabajo
- No pisar originales; salidas con `*_matte`, `*_comp`, `*_autocut`,
  `entrega_*`. Pruebas en `/tmp/opencode`.
- Verificar con `ffprobe` y frames (imágenes) antes de cerrar; avisar
  limitaciones de IA (bordes, pelo, objetos, voces, timestamps).
- Todo lo local es privado; `edge-tts`/`narravoz` y cualquier API externa se
  avisan antes de usar.
- Cambios de código del CLI/skill viven en `scripts/video-ai/` y
  `modules/apps/opencode-skills/video-ai/` del repo nixos-config; commit y
  `nix flake check`; nunca `nixos-rebuild switch` sin commit previo.
