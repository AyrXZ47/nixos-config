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
  quitar fondos, mockups o clips de redes, o cuando diga "listo" / "ya está" /
  "listo <video>" con un proyecto o clip en la timeline de Shotcut: ahí se
  dispara el acabado y exportación automática completa.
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

### Disparador «listo <video>» — automatización total sin preguntar
El usuario solo hace los **cortes en la timeline de Shotcut**; cuando diga
«listo», «ya está», «listo tal video/clip», o equivalente, el agente ejecuta
el post completo por su cuenta y **decide las cantidades de calidad** (no le
pregunta valores ni si aplica filtros):

1. **Detectar el proyecto/clip**: mirar la ventana de Shotcut (o su
   autosave/`.mlt` reciente) con `hypruse`/`desktop`; identificar qué proyecto
   está abierto y su nombre. Si ya hay un master exportado reciente, usarlo;
   si no, exportar el master desde la GUI de Shotcut (2560×1440, H.264 High
   calidad ~CRF 15, AAC 320k, **sin filtros ni subtítulos quemados**; el
   usuario solo corta). Si la GUI no se deja manejar, pedir solo el clic de
   Export y seguir automáticamente con el archivo.
2. **Leer el video completo**: `ffprobe` (resolución, fps, duración, audio),
   transcribir con `aiv transcribe` si no hay SRT, revisar contenido/frames
   (qué tono tiene, si está saturado, si viene en baja resolución, si falta
   voz). Inferir un título atractivo del contenido si no lo dio el usuario.
3. **Decidir y aplicar la mejora visual**: `aiv-post` por defecto ya aplica el
   acabado curado (FilmBoost10 al 75%, vibrance 0.15, sharpen 0.20,
   supersampling auto, VAAPI). Ajustar a criterio según lo leído: bajar LUT si
   satura, subir/bajar vibrance o sharpen, `--lut-strength`, `--vibrance`,
   `--sharpen`, `--supersample on|off`. Si el master es de baja resolución y
   falta detalle real, correr antes `aiv upscale` (Real-ESRGAN Vulkan GPU).
   Si el video ya trae filtros de Shotcut (raro en este flujo), `--no-grade`.
   Audio: `aiv-post` normaliza a -14 LUFS; si la voz está sucia o baja, usar
   `aiv-voice-enhance` antes (decisión del agente).
4. **Exportar todo el paquete**:
   ```bash
   aiv-post youtube master.mp4 --out-dir entrega_<slug> \
     --title "<título inferido>" --srt <srt> --social-clips 3
   ```
   Genera YouTube 2K sin subs quemados, portada con cara, capítulos,
   descripción y clips verticales 1080×1920 con subtítulos dinámicos. Para
   redes, revisar los segmentos elegidos y ajustar `--segments` si hace falta.
   Todo en GPU VAAPI y con `nice` para no trabar Shotcut.
5. **Verificar y entregar**: `ffprobe` de cada salida, mirar un frame de la
   portada y de un clip social, confirmar duraciones/audio, y reportar rutas,
   specs, tamaños y qué decisiones de calidad tomó. No dejar trabajo a medias
   ni esperar confirmación: «listo» es luz verde para todo el post.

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
- `entrega_mi_video/youtube_2k.mp4` — **2560×1440**, H.264 High VAAPI
  (`h264_vaapi`, GPU, QP 20) por defecto, audio AAC 320k normalizado a
  -14 LUFS (sin subtítulos quemados). `--encoder hevc_vaapi` para HEVC GPU,
  `--encoder x264` para CPU lento, `--qp` ajusta calidad VAAPI. El usuario solo
  hace los cortes en Shotcut: **el acabado lo decide y aplica el agente**.
  Default curado en `aiv-post`: **LUT FilmBoost10** del kit
  (`style/Lutify.me-FilmBoost10-Rec709-to-Rec709.cube`) al **75%**, vibrance
  **0.15**, sharpen **0.20**, y supersampling **auto** (2x + Lanczos si el
  master es menor a 2K; un master 4K→2K ya es downscale real). Ajustar por
  video con `--lut`, `--lut-strength`, `--vibrance`, `--sharpen`,
  `--supersample auto|on|off`; `--no-grade` solo si el master ya trae filtros.
  Si el master viene en baja resolución y falta detalle real, correr antes
  `aiv upscale` (Real-ESRGAN Vulkan GPU). Todo corre con `nice` para no trabar
  Shotcut mientras exporta.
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

### 4. Clips sociales v2 y publicación multi-red

**Estilo pedido por el usuario para clips sociales** (manda sobre el default
de `aiv-post` si difiere):
- **1080×1920, 30 fps, sin huecos negros**. Recortar/encuadrar a sangre
  (full-bleed): el video ocupa todo el alto y lo que no entra queda fuera de
  cuadro; paneo/zoom suave sigue la acción. **No achicar** el video para
  meterlo completo. Solo si no hay material para cubrir, rellenar el hueco con
  el mismo video desenfocado (blur), nunca con negro.
- **Supersampling 2×**: renderizar a 2160×3840 y bajar con Lanczos a
  1080×1920. Export H.264 VAAPI (`h264_vaapi`) con audio normalizado.
- **Texto dinámico estilo TikTok/X**: subtítulos palabra por palabra (ASS,
  pop/fade, colores por keyword) + tag superior de gancho. Fondo y encuadre
  revisados en al menos un frame por clip.
- Generador de referencia con paneo/zoom, supersampling, ASS y tags:
  `/mnt/nightcity/Videos/Yovick RZ/lap_monitor/social_v2_build/generate_clips.py`
  (transcripciones con timestamps por palabra en `/tmp/opencode/words_*.json`).

**Publicación y calendario (sin MCP nuevo; `browse` basta)**:
- Usar `browse` sobre el Brave del usuario (sesiones Ferdium exportadas a
  cookies si hace falta; Facebook/Gmail ya suelen estar logueados). No hace
  falta un MCP de redes sociales: las APIs oficiales piden tokens opacos y
  las sesiones reales ya están en el navegador.
- Un solo calendario maestro intercalando videos (ej. lap → educación → lap)
  cada 2–3 días, ~2–3 posts/semana, a las 18:00 hora local. Guardar manifiesto
  con id, archivo, caption, título, fecha y hora; los clips subidos deben pesar
  **<50 MB** (copiar a `/tmp/opencode/social_v2/` antes de `setInputFiles`).
- **Instagram**: composer nativo → Switch "Schedule content" → calendario
  (horizonte máximo ~30 días; si una fecha queda fuera, correr el final del
  calendario hacia adentro). Dejar activo **Share to Facebook** en cada Reel
  programado; Facebook se publica solo (verificar perfil).
- **X/Twitter**: `compose/post` → `scheduleOption` + 6 selects
  (mes/día/año/hora/minuto/am-pm) → confirmar → `tweetButton`. Lista de
  programados en `x.com/compose/post/unsent/scheduled`.
- **TikTok Studio**: `tiktokstudio/upload` → descripción con DraftJS
  (`execCommand('delete')` + `insertText`) → Schedule → calendario y wheel de
  hora. El botón Schedule a veces devuelve error transitorio: reintentar el
  click y **verificar en la lista de contenido** (`tiktokstudio/content`,
  scrollear el contenedor virtualizado); el horizonte nativo llega a ~1 mes.
- **YouTube Shorts**: Studio → Create → Upload videos; título + `#Shorts`,
  descripción = caption, "No, it's not made for kids" → Visibility →
  desplegar **Schedule** → calendario (el popup vive fuera del diálogo,
  `document.querySelectorAll('.calendar-month')`, scrollear
  `tp-yt-iron-list` ~260 px para JAN) → hora `6:00 PM` → botón Schedule.
  Si el video sigue en checks aparece "We're still checking your content"
  con "Got it": **igual quedó programado**; confirmar en la pestaña Shorts
  recargando (la fila tarda en pasar de Pending a Scheduled).
- Al cerrar, verificar **la lista nativa de programados de cada red**, no solo
  el log del script: un log OK/FAIL no prueba el estado final (los scripts
  pueden fallar en la verificación aunque la publicación sí haya quedado).

## Flujo A/B: edición y apoyo técnico

### Velocidad / GPU primero
- `aiv compose`, `aiv autocut`, `aiv upscale` y `aiv matte --bg ...` codifican con
  **h264_vaapi** (GPU) por defecto si existe `/dev/dri/renderD128`; si no, caen a
  libx264. `aiv-post` igual (`h264_vaapi`, `--encoder hevc_vaapi|x264`). Todo
  corre con `nice -n 10` para no tumbar la UI de Shotcut. No lanzar encodes CPU
  masivos (x265/VP9/x264) mientras el usuario edita.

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
- **Intermedios ligeros para editar**: ProRes 4444 4K con alpha pesa ~30 GB por
  10 min y se decodifica en CPU (traba Shotcut). Para transparente compatible
  con Shotcut/MLT usar **VP9 alpha WebM 2K** (`aiv matte ... -o out.webm`, o
  `-c:v libvpx-vp9 -pix_fmt yuva420p -crf 30`): ~100x más liviano y MLT
  conserva el alfa (verificado con melt). Ojo: VP9 se codifica en CPU (no hay
  encoder alpha en VAAPI); correrlo con `nice`/pocos hilos o de noche. HEVC
  alpha de x265 es chico y ffmpeg lo lee, pero MLT/Shotcut pierde el alfa: no
  usarlo para editar. Para clips opacos (stock, capturas, masters) usar
  H.264/HEVC VAAPI (GPU).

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
