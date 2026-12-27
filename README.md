# NixOS Configuration — Cyberpunk, Modular, Flake-Driven

[![License: GPL v3](https://img.shields.io/badge/Source%20Code-GPLv3-blue.svg)](LICENSE-SOFTWARE)
[![License: CERN-OHL-S](https://img.shields.io/badge/Hardware-CERN--OHL--S%20v2-orange.svg)](LICENSE-HARDWARE)
[![License: CC BY-SA 4.0](https://img.shields.io/badge/Docs%20%26%20Media-CC%20BY--SA%204.0-lightgrey.svg)](LICENSE-MEDIA)

Personal NixOS configuration, 100% declarative and modular. Cyberpunk-themed,
AMD-powered, Hyprland-driven. Same config runs on a VM, a desktop, a laptop and a
headless server — the idea is that whatever works in the VM works identically on
real hardware.

Built on `nixos-unstable` (nixpkgs pinned in `flake.lock`), Nix flakes, Home Manager,
and a hand-rolled cyberpunk theme (magenta `#ed1044` / cyan `#00f0ff` on deep navy).

## Hosts

| Host     | Role      | Hardware                  | GPU          | Tuning                                    |
| -------- | --------- | ------------------------- | ------------ | ----------------------------------------- |
| `pc`     | Desktop   | Ryzen 5700X               | RX 7600      | `amd_pstate=active`, governor `performance` |
| `laptop` | Mobile    | AMD laptop (ThinkPad-ish) | Integrated   | `amd_pstate=active` (común), governor `powersave`, EPP `power`/`performance`, `platform_profile` `low-power`/`performance` y GPU `auto`/`high` según batería/AC |
| `server` | Headless  | AMD                       | (none)       | `amd-common` only, no desktop             |
| `vm`     | Virtual   | QEMU/VMware               | virtio/vmwgfx| virtio initrd, LUKS + btrfs subvols      |

Every host is `x86_64-linux`, runs the `zen` kernel from nixpkgs
(`linuxPackages_zen`, cached by Hydra — see [Kernel](#hardware-moduleshardware)), enables the
`yovick` user with
Home Manager, and stores its mounts in `hosts/<name>/hardware-configuration.nix`
(`disk-by-label` for `pc`/`laptop`/`server`, generated for `vm`).

## Architecture

```
flake.nix              # Entry point — hosts & shared modules
├── hosts/             # Per-machine configuration
│   ├── pc/            # Desktop (Ryzen 5700X + RX 7600)
│   ├── laptop/        # AMD laptop / ThinkPad
│   ├── server/        # Headless server
│   └── vm/            # QEMU/VMware guest
├── modules/
│   ├── apps/          # Applications (system + home)
│   ├── core/          # User & Nix daemon tuning
│   ├── desktop/       # Hyprland (system + home), Caelestia shell
│   ├── hardware/      # AMD tuning (common, desktop, laptop)
│   └── theming/       # Cursor/fonts, Plymouth, wallpapers
├── home/              # Home Manager entry point (user `yovick`)
├── assets/            # Wallpapers (mp4 via mpvpaper) & fastfetch logo
└── bootstrap.sh       # One-shot deploy on a fresh machine
```

`flake.nix` defines a single `mkHost` wrapper: every host gets Home Manager (user
`yovick` + `home/default.nix`), the Nix optimization module, and then its own
`hosts/<name>/configuration.nix` on top.

## Software

### Desktop
- **Hyprland** — dwindle layout, 5px/10px gaps, 12px rounding. Todas las
  ventanas nacen sólidas y sin blur (regla catch-all `solid-global`); el vidrio
  queda solo en kitty y Caelestia. `SUPER+B` apaga/restaura todo: blur,
  transparencia de kitty/Caelestia, glow, sombra y borde neón.
- **SDDM** — Wayland, `sddm-astronaut` "cyberpunk" theme.
- **Caelestia** — shell Quickshell (Qt6/QML): barra lateral izquierda con
  workspaces, clock, notificaciones, batería, clipboard, emoji, launcher,
  dashboard (media/perf), utilities y menú de sesión. Lock e idle propios: a
  los 30 min de inactividad bloquea (vía `lock.sh`, así corre el wipe de
  cliphist y el perfil RGB) y diez minutos después apaga la pantalla; no
  suspende (el S3 de `pc` aborta al instante, ver
  `modules/hardware/openrgb.nix`). Config
  declarativa en `modules/desktop/caelestia.nix` (`shell.json`).
- polkit-gnome agent, `cliphist` clipboard manager, `hyprshot` screenshots,
  animated wallpapers via **mpvpaper** (looped mp4) driven through Caelestia's
  `wallpaper.postHook` (the shell computes the Material You scheme from the
  video's first frame; mpvpaper keeps painting the real background).

#### Wallpapers animados (`assets/wallpapers`)

Los 8 videos siguen el mismo contrato para que mpvpaper gaste lo mínimo y nada se
vea disparejo: **1920x1080, 24 fps, HEVC 8-bit `yuv420p` bt709, sin audio,
CRF 20, 7.5-16 s por loop y ≤ 12 MB**. La resolución se iguala al panel de 1080p;
bajar a 720p obligaría a la iGPU a escalar en cada frame (peor imagen y más
costo).

Ninguno de los originales era 4K real, así que no se buscan fuentes: el pipeline
es **IA x2 + downscale**. `scripts/wallpapers/normalize.sh <entrada> <salida>`
elige la ventana con el corte más parecido, hace un crossfade de 0.5 s en el
empalme, pasa los frames por Real-ESRGAN (`realesr-animevideov3`, 1080p→2160p) y
vuelve a 1080p con Lanczos: el archivo queda barato de decodificar (1080p) con el
detalle y la limpieza de un 4K. Correr en el PC (RX 7600, ~0.5 s/frame); en la
Vega 7 de la laptop son ~20 s/frame. `realesrgan-x4plus` queda descartado: con
`-s 2` este build arma un mosaico de tiles.

Los originales sin procesar quedan fuera de git en `~/Videos/wallpapers-src`.

### Presentar en clase (Brave, HDMI) y disposición de monitores

Un solo entrypoint: **`present`** (`modules/apps/present.nix`, atajo
`SUPER ALT P`, menú con `fuzzel`):

| Comando | Qué hace | Latencia | Notas |
| ------- | -------- | -------- | ----- |
| `present brave [url]` | abre Brave con flags de cast; cast en **⋮ → Save and share → Cast** | ~1–2 s | **espejo real**: en la TV no hay reproductor ni barra de tiempo |
| `present hdmi` / `present extend` | `monitor-mirror.sh` | ~0 | hay cable |
| `present auto` | HDMI si hay salida externa; si no, Brave | — | |
| `present status` / `stop` / `diag` | monitores y flags / cortar Brave / tar.gz | — | |

**Brave es el único camino inalámbrico que queda, y ahora va con flags.** El
cast de Chromium usa **Cast Streaming** (UDP, frames con ACK/NACK), que es
espejo real: la TV no muestra reproductor, se ve como un HDMI con latencia.
Los flags los saqué con `grep -a` del binario de Brave 1.100.62, no de un blog:

```
--cast-streaming-force-enable-hardware-h264         # H264 por VAAPI, no VP8 de CPU
--enable-features=CastStreamingOfferHardwareFirst   # preferir codec de hardware
                  ,CastMirroringNativeNV12          # evita una conversión de color
                  ,CastStreamingMaxVideoBitrate:max_bitrate_mbps/25
                  ,CastStreaming60fps               # solo con PRESENT_60=1
```

`present brave` los aplica. **Chromium no acepta flags nuevos en una instancia
viva**, así que si Brave está corriendo sin ellos lo cierra (TERM solo al
proceso principal, que guarda la sesión) y lo reabre con
`--restore-last-session`; si ya los tiene, solo abre la URL.

**Sobre resolución y fps**: el único que se fija por flag es el **fps** (30 por
defecto; `PRESENT_60=1` para 60). La **resolución no se puede fijar** desde
Chromium: captura la superficie a su tamaño (la pantalla es 1080p) y el
máximo lo reporta el receptor en sus capacidades. Lo que sí se fija es el
**encoder por hardware** y el **techo de bitrate de 25 Mbps**, que es lo que
se veía como "calidad malísima" (el default negociaba ~2 Mbps). 25 Mbps es un
techo, no un piso: si la red pierde, Chromium baja solo en vez de cortar.

**Se retiró GND/Miracast** (`modules/apps/miracast.nix` ya no existe). Probado
dos veces contra el ONN: lista el dispositivo, conecta el canal de control,
manda `LOAD` con `contentType: video/x-matroska` a un puerto **efímero** y el
receptor contesta `LOAD_CANCELLED` sin pedir un byte; en la TV solo aparece el
ícono de transmisión. No era un plugin faltante (`present diag` verificaba
`multisocketsink`, `vah264enc`, `x264enc`, `matroskamux`, `pipewiresrc`: todos
`ok`). En Linux no hay emisor AirPlay ni un Miracast que funcione de forma
confiable: el espejo real disponible es Chromium.

**Se retiró el HLS de `present cast`** (y sus `present-hls-server.py` /
`present-cast.py`, el puerto 7236 y wf-recorder/ffmpeg del paquete). Funcionaba
—`PLAYING`, 318 segmentos en 5 min, lag 0,47 s, audio del monitor verificado
con `volumedetect`— pero el **Default Media Receiver lo muestra como video,
con barra de tiempo**, y eso no se puede desactivar desde el emisor. No se
puede bajar de ~1,5–2 s: con segmentos de 0,5 s el lag fue peor (0,57 s).

- **Mirror / Extended** — `SUPER+D` = **Mirror**, `SUPER+SHIFT+D` = **Extended**.
  Los dos son deterministas: ya no alternan, así que no hay que adivinar cuál te
  tocó. `monitor-mirror.sh` tiene tres invariantes: no toca nunca el monitor
  principal (reaplicarle geometría era el bug de "extended falla"), al espejar
  le da al secundario el **mismo timing** del principal (el modo más cercano de
  su propia lista) en vez de `preferred`, porque con timings distintos Hyprland
  muestra cuadros viejos y tearing, y al pasar a Extended reafirma los
  escritorios numerados en el principal. `mirror="none"` es lo que des-espeja;
  `mirror=false` no parsea ("string type requires a string").
- **Escritorios en Extended, estilo GNOME** — `workspace-bind.sh` ata los
  escritorios 1..12 al monitor principal al arrancar y al pasar a Extended. El
  secundario recibe el siguiente número libre (13 en adelante) y queda **vacío**
  hasta que le arrastrás una ventana: no se roba ninguno de los numerados, así
  que `time-to-work` (`SUPER+W`) siempre abre sus escritorios 1-4 en el
  principal. La API Lua **no** mueve un workspace que ya existe en otro monitor
  (`hl.dsp.move_workspace_to_monitor` es nil), por eso el diseño es por orden:
  atar antes de que aparezca el secundario. Si el principal elegido no es el que
  querés (arrancó con el secundario enfocado), enfocá el correcto y volvé a
  correr el script.
- **Brillo** — cómo funciona y qué NO tocar (2026-12-16, verificado en vivo):
  - La perilla del teclado emite `KEY_VOLUMEUP`/`KEY_VOLUMEDOWN` cada ~60 ms.
    Sin `SUPER` Hyprland llama `wpctl` (±5%); con `SUPER` llama a
    `caelestia:brightnessUp`/`brightnessDown` (igual que `XF86MonBrightness*` y
    `SUPER+F11/F12`). El OSD y el valor los maneja `services/Brightness.qml` de
    Caelestia; el paso es **5%** (`services.brightnessIncrement = 0.05`), igual
    que el volumen.
  - **Parche obligatorio** en `flake.nix` (`caelestiaDedupeOverlay`,
    `substituteInPlace services/Brightness.qml`): upstream 2.5.0 usa un `Timer`
    de 500 ms que, mientras corre, encola el valor pero no actualiza
    `brightness`. Cada evento de la ventana recalcula el mismo siguiente paso y
    se pierden ~9 de cada 10. Medido en el `pc`: 601 pulsos con `SUPER` → **66**
    `ddcutil setvcp 10`; una ráfaga de 62 pulsos en 3,35 s solo hizo 8 pasos
    (80→0), mientras volumen hizo 109 cambios para 109 pulsos. El parche
    actualiza `brightness`/OSD con cada evento y un `Process` serializado aplica
    solo el último objetivo cuando termina el write anterior, sin Timer fijo ni
    cola vieja (una bajada rápida 80→0 tarda ~0,5 s).
  - **No revertir** este parche ni volver a `brightness.sh`/script directo sin
    OSD ni a un Timer/cola de 500 ms. Si upstream de Caelestia lo arregla,
    conservar la misma semántica: valor de software por evento + writes DDC/CI
    serializados y coalescidos al último objetivo.
  - En el `pc` el monitor va por DDC/CI con `ddcutil detect` → `/dev/i2c-8` y
    `ddcutil -b 8 setvcp 10 N` (~150 ms por write: mediana 152 ms, máx 301 ms).
    `ddcci-instantiate` **puede fallar al boot** si el monitor no contesta en
    20 s (`probe failed: -19`) y dejar `/sys/class/backlight` vacío; no depender
    de `ddcci8` ni de `brightnessctl` en el `pc`. El brillo funciona igual por
    `ddcutil` directo con el parche.
  - Verificación: girar `SUPER+perilla` rápido debe mover el OSD en cada detent y
    el monitor sigue el objetivo; `caelestia shell brightness get` debe coincidir
    con `ddcutil -b 8 getvcp 10 --brief` (p.ej. `0.8` ↔ `VCP 10 C 80 100`). Tests
    existentes: `nix flake check` y build de `caelestia-shell` (el `postPatch`
    falla si upstream cambia el bloque de `Brightness.qml`).
- **Por qué Windows se porta mejor espejando** — DWM clona en el pipe de
  display de la GPU con timings que negocia el driver; Hyprland re-renderiza
  cada salida con su propio damage tracking, así que si las dos salidas no
  corren el mismo modo la clonada puede mostrar frames viejos. De ahí el ajuste
  de timing del punto anterior: no es un bug de NixOS ni del kernel.
- **Dark mode** — GTK3/Qt salen de `gtk3/gtk4.extraConfig` y
  `qt.platformTheme`. Las apps GTK4/libadwaita (GNOME Network Displays,
  Nautilus) **ignoran** `gtk-application-prefer-dark-theme`: preguntan el
  esquema al portal, que lo responde leyendo `org.gnome.desktop.interface`.
  Por eso `modules/desktop/hyprland.nix` habilita `programs.dconf` y siembra
  `color-scheme = prefer-dark` en dconf: sin eso la app sale en blanco aunque
  el resto del escritorio esté en oscuro.
- **Monitor principal** — MSI MAG 255XF (24.5" FHD, 300 Hz, FreeSync Premium)
  por DP-1. El catch-all `hl.monitor({ output = "", mode = "highrr" })` toma
  solo el modo de 300 Hz y `misc:vrr = 2` deja FreeSync activo únicamente con
  una ventana en fullscreen (juegos); el escritorio queda a refresco fijo para
  evitar el flicker de VRR. El brillo va por DDC/CI: Caelestia llama a
  `ddcutil` sobre `/dev/i2c-8` (ver **Brillo**); `ddcci-instantiate` puede no
  enlazar el device del kernel si el monitor está apagado o tarda más de 20 s en
  contestar al boot, y no hace falta que lo haga.

### Shell & Terminal
- **Zsh** + Oh My Zsh (`git`, `sudo`) + **powerlevel10k** (instant prompt) +
  autosuggestions + syntax highlighting; word-wise bindings; fzf integration.
- **kitty** — tema cyberpunk vendorizado (MIT), JetBrains Mono Nerd 14px,
  0.66 de opacidad de fondo (vidrio vía Hyprland), cursor trail, símbolos a
  color, splits nativos; `hyprdev`/`netrunner` son ventanas kitty independientes.
- Aliases: `cat→bat`, `du→dust`, `ps→procs`, `top→btop`, `tree→eza --tree`.
- **fastfetch** on terminal open, with the repo logo via kitty image protocol.

### Editor & Dev
- **Neovim** (LazyVim) — tema NeoCyberVim, smear-cursor, render-markdown,
  obsidian.nvim (`~/Cyberdeck/Relic`), mason, rainbow-delimiters,
  treesitter-context, lsp_lines; multicursor.nvim
  (`<leader>mj`/`<leader>mk` añaden cursor abajo/arriba, `<leader>mn` al siguiente
  match, Ctrl+click, `<Esc>` cierra); LSPs: lua-language-server,
  stylua, typescript-language-server, pyright, gcc.
- **OpenCode v2 + DeepSeek V4.1 Flash** — agente por defecto (ver "AI stack" abajo).
- **Pi pelado** — harness de respaldo, sin gentle-ai ni paquetes.
- **Ollama retirado** (2026-12-10): no había modelos descargados ni consumidor
  real. Si vuelve la IA local, el camino es `llama-cpp-vulkan` con GGUF directo
  de Hugging Face (`llama-server -hf <repo>:<quant>`), sin daemon permanente.

### AI stack (OpenCode + Pi pelado)

- **OpenCode v2** (`pkgs.opencode`) es el harness por defecto. `hyprdev` lo
  lanza con `--auto`; la config vive en `~/.config/opencode/opencode.json` y
  `~/.config/opencode/cli.json`, sembrada por `modules/apps/opencode.nix` con
  merge idempotente (OpenCode reescribe esos archivos).
- **Modelo único**: `opencode-go/deepseek-v4.1-flash` con variante `max` para
  todas las sesiones. El root `model` acepta `{ providerID, model, variant }`;
  no hace falta tocar cada agente.
- **Notificaciones**: `cli.json` prende `attention.sound` con `volume: 1` y
  todos los eventos apuntando al `low.wav` de Caelestia (el mismo tono que
  kitty; `attention.notifications` queda apagado para no sonar doble vía
  OSC 99 -> kitty). Los WAV salen de `assets/sounds/{low,high}.mp3` vía
  `pkgs.caelestiaNotificationSounds`; `common-cli.nix` crea `/usr/bin/pw-play`
  para que el audio no dependa del PATH.
- **Skills globales**: `security-audit` (Cloudflare), `ponytail`,
  `frontend-design` (Anthropic) y `obsidian-markdown`, `obsidian-bases`,
  `json-canvas` (Obsidian) se bajan de upstream con `fetchFromGitHub` en
  `modules/apps/opencode-skills.nix` y se enlazan en
  `~/.config/opencode/skills/`. Se actualizan cambiando el `rev` y el `hash`;
  no se clonan en cada repo. También instala los comandos `/ponytail*`.
- **Producción audiovisual con IA (`aiv`)**: CLI local en `scripts/video-ai/`
  (paquete `video-ai-scripts` instalado en `~/.local/bin`) y skill `video-ai` en
  `modules/apps/opencode-skills/`. Hace matting con RVM en GPU para video
  (resnet50 TorchScript, memoria recurrente) y BiRefNet en CPU para imágenes,
  transcripción/subtítulos con Whisper large-v3 Vulkan, auto-cut por pausas,
  composición con ffmpeg, upscale Real-ESRGAN Vulkan y arranque/parada de
  ComfyUI (`aiv comfy start|stop|status`). Suma voz local: realce con
  **Resemble Enhance** en GPU (`aiv-voice-enhance`, MIT) y clonación con
  **ZONOS3-Mini** (`aiv-voice-clone`, Apache-2.0, 44.1 kHz, 43 idiomas), cada
  uno en su venv bajo `~/.local/share/video-ai` (sin tocar Nix/torch). El
  flujo "tú montas en Shotcut, yo automatizo" se dispara cuando el usuario dice
  «listo <video>»: el agente lee el proyecto/video completo, decide el acabado
  (LUT, vibrance, sharpen, supersampling o Real-ESRGAN si hace falta) y corre
  `aiv-post youtube master.mp4
  --out-dir entrega --title "..."` para exportar YouTube 2K con encode VAAPI en
  GPU por defecto (`h264_vaapi`; `hevc_vaapi` o `x264` opcionales), sin
  subtítulos quemados, acabado automático curado por el agente (FilmBoost10 al
  75%, vibrance 0.15, sharpen 0.20 y supersampling auto; `--no-grade` si el
  master ya trae filtros), portada 1280×720 con la
  cara del creador, capítulos con timestamps y clips verticales 1080×1920 con
  subtítulos dinámicos; `aiv-tag` reutiliza el kit de estilo
  (`~/.local/share/video-ai/style`). Los pesos y venvs viven en
  `~/.local/share/video-ai` y `~/.local/share/comfyui`, fuera del cierre Nix;
  `aiv doctor` verifica lo básico. La receta completa está en la skill
  `video-ai`.
- **MCPs livianos**: `context7` (docs de librerías) y `gh_grep` (búsqueda de
  código en GitHub) por HTTP, sin proceso local; `duckduckgo` local empaquetado
  en Nix (sin `uvx` en runtime) para búsqueda web y fetch sin API key ni costo.
  `websearch` nativo queda apagado para no pedir un proveedor pago.
- **Browse (navegador real)**: `browse` es un MCP local que maneja Brave con
  las sesiones del usuario. La extensión se instala por política de Brave en
  `desktop.nix`; el pairing es una vez por host con `browse pair`.
  DDG sigue siendo el camino barato para buscar; Browse queda para sitios con
  login, JS pesado o interacción real.
- **REA (ingeniería inversa)**: `rea-agents` 7.1.0 se empaqueta en Nix en
  `opencode.nix` (sin `npx` ni red en runtime) y se registra como MCP local
  `rea` en todos los hosts, con la skill `reverse-engineer-anything` que trae
  el paquete. Arranca y sirve sus 285 tools de fábrica. Las herramientas
  externas se exponen por `reaToolsEnv` (MCP + wrapper CLI) y todas salen de
  `cache.nixos.org`, sin compilar: Ghidra 12.2 (`ghidra-bin`) + JDK 25, Kuna
  1.1010, ILSpy, adb/apktool, tshark/capinfos, binwalk/unblob, mitmproxy,
  YARA, GDB, Rizin y objdump. Quedan fuera WABT (nixpkgs 1.0.41 < 1.0.42),
  sigrok-cli (0.8.0 != 0.7.2), pwntools (pyelftools/unicorn no coinciden),
  JADX (requiere un jar headless-mcp fuera de nixpkgs) e IDA/Hopper
  (comerciales).
- **Pi pelado**: se instala `pkgs.pi-coding-agent` y nada más. `pi.nix` borra
  paquetes, extensions, agentes, chains, MCPs y restos de gentle-ai en cada
  switch; solo conserva `auth.json`, sesiones y el modelo por defecto.
- **Memoria**: el vault `~/Cyberdeck/Relic` ES la memoria; no hay MCP ni índice que
  mantener. El agente busca con `rg` (tags, temas, wikilinks) y lee solo lo que
  matchea; la skill global `vault` tiene el mapa de carpetas y las recetas.
  Basic Memory se retiró el 2026-11-04: rompía en cada release y nunca llegó a
  guardar nada. Si aparece `basic-memory` en `opencode.json`, la activación lo
  borra de `mcp.servers`.
- **Tablero de trabajo (dotpm)**: el plugin `project-manager` de Obsidian
  guarda proyectos y tareas como Markdown en `~/Cyberdeck/Relic/Projects`. El CLI
  `@dotpm/cli` (paquete `dotpm` 0.2.0 en `opencode.nix`, sin `dlx` ni red) habla con
  la Local API del plugin en `127.0.0.1:27201` y se expone como MCP: el agente
  lee y actualiza el kanban en vivo. Requiere Obsidian desktop abierto con
  Settings > Local API activa; el celular no tiene API. La convención de
  títulos y tags vive en el `AGENTS.md` global y en el del vault. La skill
  local `dotpm` (`modules/apps/opencode-skills/dotpm/SKILL.md`) tiene el
  procedimiento completo: arranque/cierre de sesión, alta de repos, plantilla
  de tarea y revisión semanal.
- **Archivos**: OpenCode lee texto/CSV/imágenes nativo; para PDF se usa
  `pdf2md` (ya instalado en `common-cli.nix`) y se lee el Markdown.
- **`hyprdev`**: la ventana invocadora ejecuta `opencode --auto`; las otras
  dos siguen siendo nvim y shell libre.

### Gaming
- **Steam** (gamescope session, Remote Play + dedicated server + LAN transfers
  firewalls, protontricks) with **Proton GE**.
- **GameMode**, **MangoHud**, **Gamescope**, **ProtonUp-Qt**, Wine (Wayland),
  Winetricks.
- **Mandos PS4 (clones) por Bluetooth** (`modules/desktop/hyprland.nix` +
  `modules/apps/gaming.nix`): los clones de DS4 emparejan SIN bonding
  (`Bonded: no` en `bluetoothctl info`) y el plugin input de bluez >= 5.69
  rechaza su conexión HID (`Rejected connection from !bonded device`) a menos
  que `hardware.bluetooth.input.General.ClassicBondedOnly = false`. Trampa
  triple: la opción vive en `input.conf` (NO en `main.conf`), sección
  `[General]` (NO `[Input]` — bluez falla en silencio y queda el default
  `true`), y `bluetoothd` NO recarga config en `switch` (reiniciar a mano:
  `sudo systemctl restart bluetooth`). Emparejar por CLI con agente:
  `bluetoothctl` → `agent on` → `scan on` → (SHARE+PS en el mando) →
  `pair <MAC>` → confirmar → `trust <MAC>` → `connect <MAC>`. Tras el primer
  pair+trust, reconectar es solo presionar PS.

### Toolchains (system-wide)
- **Android**: `android-tools` (adb/fastboot).
- **Arduino**: `arduino-cli`.
- **Embedded (ESP32 / STM32)**: `esptool`, `stm32flash`, `openocd` (debug/flash).
- **Raspberry Pi**: `rpiboot` (mass-storage boot), `raspberrypi-eeprom`,
  `picocom` (serial console).
- **Rust**: `rustup` (toolchains on demand). **JS**: `pnpm`.

### Applications
Productivity: OnlyOffice, Obsidian, KeePassXC, Syncthing, Brave (navegador
default, incluye ventana privada con Tor), Ferdium (mensajería, arranca con
`SUPER W` en el workspace especial `communication`); se muestra con `SUPER CTRL C`.
Creative: Blender, Krita, GIMP, Inkscape, Audacity, Mixxx, Shotcut, VLC.
Grabación de pantalla: Caelestia (gpu-screen-recorder con VAAPI).
Engineering: KiCad 10 (simulador SPICE embebido + librería de ~50k modelos:
`spice-find` y `spice-get`, ver "KiCad + SPICE" abajo), ngspice, FreeCAD,
OpenRocket, OpenMotor.
Utilities: 1Password CLI, `gh`, btop, cava, virt-manager,
proton-vpn, openrgb, qpwgraph, dolphin, kdeconnect, yt-dlp.
Fun: `cbonsai`.

### KiCad + SPICE (circuitos — universidad)

KiCad 10 con simulador SPICE embebido (ngspice via `libngspice`) + la librería
comunitaria [kicad-spice-library](https://github.com/kicad-spice-library/KiCad-Spice-Library)
(~50k modelos: transistores, opamps, diodos, digital, manufacturas). Se
instala en pc/laptop desde `modules/apps/engineering.nix` (input
`kicad-spice-library` en flake.nix, `flake = false` por ser repo de datos).

- **Ruta fija de la librería** (idéntica en todos los hosts):
  `/run/current-system/sw/share/kicad-spice-library/` (existe por
  `environment.pathsToLink`; el buildEnv de NixOS solo enlaza los share que
  estén listados ahí).
- **Buscar un componente:** `spice-find 2n2222` — muestra variantes y de qué
  `.lib` salen. GUI alternativo: `python3
  /run/current-system/sw/share/kicad-spice-library/Scripts/form_spice.py`
  (config en `~/.config/kicad-spice/`, salidas en `~/spice-output`).
- **Extraer al proyecto:** `cd <proyecto-kicad> && spice-get 2n2222` — crea
  `localSpice.lib` en la carpeta (acumulativo: no duplica modelos ya
  extraídos; corre dentro de cualquier repo con su propia carpeta). Además
  **sanea** los modelos que ngspice rechaza (params metadata de PSpice/LTspice
  tipo `mfg=Philips`, `type=`, `SRC=`, `SYM=` — el motor de KiCad es ngspice,
  mismo error) y **verifica** que el modelo cargue de verdad en ngspice antes
  de escribirlo; si la variante top falla, cae a la siguiente.
- **En KiCad:** directiva SPICE `.include localSpice.lib` en el esquemático y
  el nombre del modelo (ej. `2N2222`) como SPICE model del símbolo. Alternativa
  sin extraer: `.include
  /run/current-system/sw/share/kicad-spice-library/Models/Transistor/BJT/BJT.lib`
  con la misma directiva.
- **ngspice CLI** (v45) instalado para netlists `.cir` por terminal
  (`.tran/.ac/.dc`); KiCad usa el mismo motor embebido.
- **Actualizar la librería** cuando el repo upstream agregue modelos:
  `nix flake update kicad-spice-library && sudo nixos-rebuild switch
  --flake .#<host>`.
- El GUI upstream se parchea al empaquetar (config.json → home y rutas Linux;
  el original escribe junto al script —store de solo lectura— y trae rutas
  Windows). `ponytail:` techo conocido — si upstream lo arregla, quitar el
  parche en el overlay `spiceLibraryOverlay`.

## Performance & Tuning

### Nix daemon (`modules/core/nix-optimization.nix`)
- `cores = 0`, `max-jobs = auto` — uses every core/thread.
- CPU/IO scheduler `idle` while building → no freezes on the desktop.
- Substituters: `cache.nixos.org` + `hyprland.cachix.org` (avoids compiling Hyprland).
- No automatic GC/upgrade (removed 2026-10-21): the four `Persistent=true`
  timers (`nix.gc`, `trim-generations`, `nix.optimise`, `system.autoUpgrade`)
  all caught up at the first boot of the day and burned 9-10 min of store GC
  plus a no-op rebuild competing with the login session. Cleanup is manual now
  — see [Day-to-Day](#day-to-day).

### Hardware (`modules/hardware/`)
- Kernel: `linuxPackages_zen` from nixpkgs in every host. Switched from the
  CachyOS kernel (chaotic-nyx) on 2026-11-26: the CachyOS `modules` output was
  on no binary cache and its hash followed the channel toolchain, so every
  channel bump recompiled the whole kernel per host (1-1.5 h). Zen keeps
  sched_ext (`scx-loader` unchanged) and is always cached; the trade is losing
  CachyOS thin-LTO/-O3 (~1-2% in-kernel, measured 2026-10-26).
- AMD microcode, `hardware.graphics` 32-bit.
- `zramSwap` at 50% memory.
- `quiet` is declared once, in `nix-optimization.nix`, for every host;
  `splash` lo agrega el módulo de plymouth en los hosts que lo tienen, y
  `loglevel=0` was removed so a live freeze still shows on console.
- Common kernel params: `split_lock_detect=off`. The NMI watchdog is deliberately
  left ON — with it off a whole-system freeze leaves no trace at all.
- Desktop: `amd_pstate=active`, `mitigations=off`, `max_cstate=1`, `performance`
  governor, `scx_lavd --performance` (sched_ext, userspace), `MESA_SHADER_CACHE_MAX_SIZE=8G`.
- Laptop: `powersave` governor + EPP `power` en batería y `performance` en AC,
  `platform_profile` `low-power`/`performance`, GPU dpm `auto`/`high` y Wi-Fi
  powersave por el mismo script (`eppSwitch`), `scx_lavd --autopower` (sigue
  AC/batería), sin `max_cstate=1`, touchpad libinput (clickfinger, natural
  scrolling), iio sensors, NetworkManager con wpa_supplicant.
- Root en `pc`/`laptop`: btrfs montado con `discard=async` (`modules/core/btrfs.nix`),
  TRIM continuo sin timer `fstrim`.
- VM: virtio/VMware guest modules, QEMU guest agent, SPICE.

### Fingerprint (`modules/hardware/fingerprint.nix`)
Activa `services.fprintd` + libfprint (el sensor del laptop, Synaptics 06cb:00bd,
lo cubre libfprint base; algunos Goodix/Validity necesitan driver TOD).

Para **registrar huellas** cuando se te antoje (por sensor, por usuario):

```bash
sudo fprintd-enroll          # pide pass y registra el índice derecho
sudo fprintd-enroll -f left-index-finger   # otro dedo: -f left-index-finger
fprintd-list yovick          # ver huellas registradas
fprintd-delete yovick        # borrar TODAS las huellas del usuario
fprintd-verify               # probar sin PAM de por medio
```

Dónde funciona la huella:
- **sudo** (terminal) — PAM `pam_fprintd`.
- **Lock de Caelestia** (bloqueo de pantalla) — el shell trae su propia unidad
  PAM (`assets/pam.d/fprint` → `pam_fprintd.so`, `lock.enableFprint = true` en
  `shell.json`); no pasa por `/etc/pam.d`.
- **NO** en SDDM: no tiene UI de huella y `pam_fprintd` bloqueaba el login
  esperando el dedo; el PAM de `login`/`sddm` está desactivado a propósito
  (`fprintAuth = false`).
- PC sin sensor: no pasa nada, todo sigue por contraseña (fprintd no encuentra
  dispositivos y `pam_fprintd` falla rápido).

> Nota: `security.pam.services.<name>.fprintAuth` **defaulta a `true`** cuando
> `services.fprintd.enable` está activo, así que todos los servicios PAM la
> heredan salvo que se apague explícitamente.

Al **volver de suspender** (suspend manual desde el menú de sesión, o al cerrar
la tapa en `laptop`) el xHCI Renesas resetea el bus y el sensor reenumera con
firmware `0.00`; libfprint lo ignora
(`unsupported firmware version`) y fprintd deja la reserva colgada, así que sudo
deja de pedir la huella. `fingerprint.nix` lo recupera solo con
`powerManagement.resumeCommands` (rebind del USB + `systemctl restart fprintd`).
Si pasa en vivo sin querer esperar al reboot: `sudo systemctl restart fprintd` y,
si sigue, rebind del USB o reboot.

Además, el **lock de Caelestia** ya estaba `secure` antes de dormir, así que al
despertar no vuelve a montar el `pam_fprintd` (muerto con el suspend) y el lock
quedaba sin huella hasta el siguiente bloqueo. El flake parchea
`modules/lock/Pam.qml` para que `onResumed` reinicie el fprint y sondee la
disponibilidad hasta que el sensor reenumere (~30 s).

El fondo del lock usa el wallpaper cacheado (`lock.useWallpaper = true`), no un
screencopy en vivo: capturar una pantalla que se está apagando era lo que mataba
el shell y dejaba la sesión en “lockdead”.

Después de un `nixos-rebuild switch` el shell que sigue corriendo es el de la
generación anterior y su IPC no se encuentra (`caelestia shell ...` falla). El
`lock.sh` lo detecta, relanza el shell y reintenta; si aun así no puede, avisa en
pantalla en vez de fingir que la sesión quedó bloqueada. Para dejar el shell
nuevo activo sin esperar al lock: `~/.config/hypr/scripts/caelestia-restart.sh`.

Si el cliente del lock muere (por ejemplo, el monitor se apaga o se desconecta
mientras el shell está bloqueando), Hyprland muestra la pantalla **lockdead** y
la sesión sigue bloqueada. Para recuperarla hay que ir a otra tty y loguearse
como `yovick` (la contraseña es la autenticación); después:

```bash
~/.config/hypr/scripts/unlock-crashed.sh
```

El script limpia el lock muerto y relanza el shell (si el shell quedó vivo pero
con el EGL trabado, el relanzamiento también destraba el compositor). No hay
atajo de teclado a propósito: un lock muerto no tiene UI de contraseña, y un
bind dejaría la sesión accesible a cualquiera que esté frente al teclado.

### Boot
- **systemd-boot** on every host; `boot.initrd.systemd` + Plymouth (solo el
  tema `ironman`, extraído de `adi1090x-plymouth-themes`); quiet boot.
- `fwupd` does not start at boot (it cost 38.9s on the laptop): the unit is
  dbus-activatable, so `fwupdmgr` starts it on demand.
- PipeWire (ALSA/Pulse/JACK) + rtkit for pro audio; ZRAM swap.

## Keybindings (Hyprland)

| Keys | Action |
| ---- | ------ |
| `SUPER Backspace` | Terminal (kitty) |
| `SUPER Delete` | Kill window |
| `SUPER V` | Toggle floating |
| `SUPER J` | Toggle split |
| `SUPER arrows` / `SUPER SHIFT arrows` | Focus / move window |
| `SUPER 1-9` / `SUPER SHIFT 1-9` | Switch / move to workspace |
| `SUPER ALT SHIFT 1-9` | Move ALL windows of active ws to N and follow (GNOME-style) |
| `SUPER W` | *time-to-work*: Mixxx → Obsidian → Brave → kitty on ws 1-4, y Ferdium en el especial `communication` (oculto) |
| `SUPER CTRL C` | Mostrar/ocultar el workspace especial `communication` (Ferdium) |
| `SUPER N` | *netrunner*: btop + nvtop (2 ventanas kitty) |
| `SUPER SPACE` | Switch keyboard layout (latam/us) |
| `SUPER L` | Lock session (Caelestia lock + hooks OpenRGB/cliphist) |
| `SUPER P` variants | Screenshot region (`SUPER SHIFT P`) / window (`SUPER CTRL P`) / screen (`SUPER P`) |
| `SUPER ALT P` | `present`: menú para presentar (Brave / HDMI / diagnóstico) |
| `SUPER CTRL SPACE` | Caelestia launcher |
| `SUPER CTRL D` / `SUPER CTRL Q` | Caelestia dashboard / session menu |
| `SUPER CTRL U` / `SUPER CTRL N` | Caelestia utilities panel / sidebar |
| `SUPER CTRL K` | Caelestia show-all (launcher + dashboard + OSD) |
| `SUPER SHIFT V` / `SUPER Period` | Clipboard history / emoji picker (Caelestia) |
| `SUPER F6/F7/F8` | Media prev / play-pause / next (Caelestia MPRIS) |
| `SUPER D` / `SUPER SHIFT D` | Mirror / Extended (deterministas, no alternan) |
| Media keys | Volume (wpctl ±5%), mic mute, brightness (Caelestia → DDC/CI ±5%; ver Brillo) |

## Custom Commands

- `hyprdev [repo]` — workspace dev en 3 ventanas kitty independientes
  (OpenCode, nvim, shell libre); el directorio opcional entra al repo
  antes de abrir todo. Cierre en cadena: si cae una ventana, se cierran las demás.
- `opencode-pair [puerto]` — bindea el servicio de OpenCode a `0.0.0.0`, lo
  reinicia y muestra el QR con la IP LAN del equipo (el firewall solo abre el
  4096 a rangos privados) para abrir la sesión desde el celular. No usa
  Tailscale: en la UAZ el FortiGate bloquea su control plane. Para salir de la
  LAN sin Tailscale, `opencode pair --remote --yes`.
- `present [brave|hdmi|stop|status|diag]` — presentar sin pelearse con el
  protocolo. `present` abre un menú; `present brave` abre Brave con los flags
  de cast (Cast Streaming: espejo real, sin reproductor en la TV; el cast se
  dispara en ⋮ → Save and share → Cast); `present hdmi` espeja con
  `monitor-mirror.sh`; `present diag` junta evidencia. Detalle en "Presentar en
  clase". Atajo: `SUPER ALT P`.
- `netrunner` — btop + nvtop en 2 ventanas kitty (nvtop al lado; se cierran a mano).
- `ytsong` / `ytlist` — download audio from clipboard (yt-dlp, cookies from Brave).
- `estabilizar_clips` / `estabilizar_clips_gpu` — re-encode clips to CFR 30
  (CPU x264, or h264_vaapi encode on GPU) for stable editing. `_gpu` accepts
  mp4/mov/mkv, applies the clip's own rotation, and re-encodes non-AAC audio to
  AAC. Only the ENCODE runs on the GPU: on radeonsi the VA-API h264 decoder
  only allocates surfaces for aligned widths (720p works, 576/832 do not), so
  decoding stays in RAM and frames are uploaded with `hwupload`. HDR10/HLG
  clips are tone-mapped on the CPU (`zscale`+`tonemap`): `ffmpeg-full` has
  libplacebo, but radeonsi's VPP has no HDR support, so `tonemap_vaapi` is
  still not usable here.
- `subtitular <video>` — Whisper (whisper.cpp) Spanish subtitles with VAD,
  named `<video>.srt` next to the file. Uses `large-v3` (FLEURS es 2.70% WER)
  rather than `large-v3-turbo` (3.12%), runs on the RX 7600 through Vulkan
  (`ggml_vulkan: AMD Radeon RX 7600`), and downloads its two models to
  `~/whisper.cpp/models` the first time it runs (resumable: `curl -C -`).
- `qwen4` — starts `llama-server` (llama.cpp Vulkan) with the local
  Qwen4-35B-A3B "Uncensored Heretic v3" abliterated GGUF on
  `http://127.0.0.1:11435`. Port 11435 because 8080 is left free for web
  projects and 11434 belongs to Ollama; `--no-webui`, because the chat lives
  in Obsidian or Pi, not in a browser tab. No daemon: it lives while the
  terminal does. 36 GB on disk, but it is a 3B-active MoE, so `-ncmoe 40`
  parks the experts in RAM and the 8 GiB card only holds attention + dense
  weights: 5.4 GB of VRAM and **20-21 tok/s** (65 tok/s of prompt). Sending
  experts to the GPU does not help — measured at `-ncmoe` 32, 24 and 16
  (19.6-21.1 tok/s, flat), and at `-ncmoe 0` the VRAM spills to 8.4 GB, the
  driver swaps through PCIe and decode collapses to **3 tok/s**. Thinking is
  off by default (`-rea off`), because at 21 tok/s the default reasoning mode
  spends minutes on a trivial answer; `qwen4 -rea on` turns it back on (then
  raise `max_tokens`, the model card suggests 12288).

  Context window: trained on 1M tokens, served as **64k** with `q8_0` KV
  cache (`-c 65536 -ctk q8_0 -ctv q8_0`). The KV lives in VRAM because
  attention is offloaded, so context is bounded by the 8 GB card, not by the
  62 GB of RAM. Measured: 32k f16 = 5.79 GB, 64k f16 = 6.55, 128k f16 = 8.48
  (spills), 64k q8_0 = 5.88 and 128k q8_0 = 7.02, same speed — hence the
  default doubling of 32k at the same VRAM cost. Moving KV to RAM
  (`--no-kv-offload`) to reach 128k drops decode to 3 tok/s. The real wall is
  prompt ingestion at 65 tok/s: 8 min to fill 32k, 17 min for 64k.

  Clients, all pointing at `http://127.0.0.1:11435/v1` (start `qwen4` first;
  nothing listens until you do):
  - **Obsidian (LLM Hub)**: already configured as local LLM "vLLM" →
    `http://127.0.0.1:11435`, model `qwen4` (data.json). The *Ollama*
    framework does not work: llama-server exposes `/v1/*`, not `/api/chat`.
    `/v1/models` serves both shapes, so discovery works.
  - **opencode**: provider `local` in `opencode.nix`, so
    `/models` → `local/qwen4`, or `opencode run --model local/qwen4 "..."`.
  - **Pi**: `~/.pi/agent/models.json` declares the provider `local`; use
    `pi --provider local --model qwen4` or `/model` inside Pi.
  - **Brave Leo**: cannot use it. Leo's bring-your-own-model speaks the Ollama
    API on a fixed `127.0.0.1:11434`, and llama-server does not implement
    `/api/chat`.
  - **curl**: `curl -s http://127.0.0.1:11435/v1/chat/completions -H
    'Content-Type: application/json' -d '{"model":"qwen4","messages":[{"role":"user","content":"hola"}]}'`.

- `bajar-qwen4` — downloads (or resumes) that GGUF, 36 GB in two shards, to
  `~/models/qwen4-35b-a3b-heretic-v3`. `qwen4` calls it on first run.
- `qwen4-stop` — kills whichever `llama-server` is listening on 11435 and
  frees the ~5.9 GB of VRAM, even if it was started in another terminal or
  detached with `setsid`. `Ctrl-C` works too when `qwen4` is in foreground.
  Nothing restarts it on its own: it stays down until the next `qwen4`.
- `narravoz <guion.md|txt> [voz]` — text to speech with Microsoft's neural
  voices via `edge-tts` (the Edge/Azure ones), default `es-MX-DaliaNeural`.
  A two-minute script takes about 3 s. The text is sent to Microsoft, so it is
  not suitable for confidential material. nixpkgs already ships 7.3.1 (the
  version that fixes the `Sec-MS-GEC` 403); no override is needed.
- `pdf2md <pdf>...` — PDF to Markdown, meant for feeding documents to an LLM
  as context. A PDF cannot be read raw (its content streams are compressed),
  so it extracts the text layer with pymupdf on CPU — no OCR, no models, ~0.5 s
  for 13 pages — and rebuilds the structure from the page geometry: headings
  from font size/bold, and the line breaks the PDF inserts mid-sentence joined
  back into paragraphs. Writes `<name>.md` next to each PDF (`-o <file>` for a
  single destination, `-o -` for stdout). A scan with no text layer is refused
  with a non-zero exit instead of writing a Markdown full of holes: silently
  partial context is worse than none. It deliberately avoids `pymupdf4llm`,
  whose list detection turns a wrapped line starting with `o ` into a bullet
  and eats the letter.
- `spice-find <modelo>` — busca un componente en la librería SPICE (~50k
  modelos de kicad-spice-library) y muestra las variantes con su archivo.
  Equivale al "buscador" de la librería, sin entrar al repo.
- `spice-get <modelo>` — desde la carpeta de un proyecto KiCad, busca y
  extrae el modelo a `localSpice.lib` del proyecto (no duplica). Sanea
  params incompatibles con ngspice (mfg=/type=/SRC=/SYM=) y verifica que el
  modelo carga antes de escribirlo. Equivale al "generador/extractor", en un
  solo comando. Detalles en "KiCad + SPICE".

## Installation on a New Machine

1. Install NixOS with the official installer (any partitioning).
2. `git clone https://github.com/<you>/nixos-config && cd nixos-config`
3. `./bootstrap.sh <host>` — regenerates `hardware-configuration.nix` from the real
   disks, runs `sudo nixos-rebuild switch --flake .#<host>`, sets the initial
   password with `chpasswd`, and commits the file.

That's it — no manual hardware step, no `gh`/GitHub auth required (the repo is public
and only the local file is touched). The flake does not read the password at eval
time, so rebuilds are pure and do not need `--impure`. Change the password later
with `passwd`.

## Adding a New Host

1. `cp -r hosts/vm hosts/<name>`
2. Edit `hosts/<name>/configuration.nix`: hostname, hardware module imports
   (`modules/hardware/*`), desktop enablement.
3. Register it in `flake.nix` under `nixosConfigurations` with `mkHost`.
4. `./bootstrap.sh <name>`.

## nix-on-droid (celular/tablet)

Config independiente para Android (app de nix-on-droid / Termux), sincronizada
desde el repo: flake propio en `nix-on-droid/` (`nixOnDroidConfigurations.default`),
**no** entra en `nix flake check` de la raíz. Reutiliza los módulos home del repo
(shell, git, neovim) via home-manager.

Para aplicar cambios, en el celular, **dentro del directorio del flake**
`nix-on-droid/` — la raíz del repo es el flake de NixOS y `--flake .` desde
ahí evalúa el flake equivocado (falla con "does not provide attribute
`nixOnDroidConfigurations...`"):

```bash
git -C ~/nixos-config pull
cd ~/nixos-config/nix-on-droid
nix-on-droid switch --flake .#default
```

**Ojo con los pins** (ver comentarios en `nix-on-droid/flake.nix` antes de tocarlos):
nixpkgs `nixos-25.11` + home-manager `release-25.11` (glibc <2.42) y nix-on-droid
anclado al master pre-PR #529 (proot 2024-05-04 con rutas que el APK ya trae en el
store). Juntos hacen que el switch active sin pasos extra. Unstable (glibc ≥2.42)
rompe la activación del proot — no es conservadurismo, es el techo actual; se
destraba cuando el PR #529 (proot nuevo) esté mergeado de forma utilizable.

**opencode** no vive en el profile nix: el output standalone no viene de la
caché binaria, el store del celular lo perdía y el profile quedaba con symlink
muerto (`command not found` sin error). Se instala por activación de home-manager
desde el tarball verificado commiteado al repo (`nix-on-droid/opencode-2.5.0.tar.xz`,
92 MB — release oficial `opencode-linux-arm64.tar.gz` de v2.5.0 en
github.com/anomalyco/opencode, recomprimido con `xz` porque gzip daba 125 MB y
GitHub rechaza blobs >100 MB; solo pide `GLIBC_2.17`, así que corre con el 2.40
del pin), extrayéndolo a `~/.opencode/bin` con `patchelf` que re-apunta el
interpreter ELF al loader de glibc del store (el binario standalone pide
`/lib/ld-linux-aarch64.so.1`, inexistente en nix-on-droid). Autocurable: cada
switch lo reinstala. Al subir de versión: descargar `opencode-linux-arm64.tar.gz`
del release de anomalyco/opencode (verificar contra `SHA256SUMS`), reempaquetar
`opencode` en la raíz como `.tar.xz` (gzip supera el límite de GitHub), reemplazar
el tarball y ajustar la referencia en `nix-on-droid/flake.nix`. El catálogo de modelos (labels tipo "DeepSeek V4.1
Flash 1214") va dentro del binario; si una versión muestra uno viejo, borrar
`~/.cache/opencode/models.json` para forzar el refresco.

**MCPs en el celular**: `configuration.nix` siembra `~/.config/opencode/opencode.json`
con merge idempotente (igual que `modules/apps/opencode.nix`) y conecta los MCPs
que aplican a Android: `context7` y `gh_grep` (HTTP remoto) y `duckduckgo` (local,
mismo paquete compartido `modules/apps/duckduckgo-mcp.nix`). `browse` (Brave de
escritorio) y `dotpm` (necesita la Local API de Obsidian desktop, que en Android
no existe) no aplican aquí. El seed también borra el viejo `mcp.serena` y
`default_agent` cuando quedaron de una config anterior.

**Vault en el celular**: Syncthing lo sincroniza en el almacenamiento compartido
(`/storage/emulated/0/Cyberdeck`), no en el HOME del proot. Una activación crea
el symlink `~/Cyberdeck -> ~/storage/shared/Cyberdeck` para que el agente lea la
memoria (`~/Cyberdeck/Relic`) con rg y las skills `vault`/`dotpm`. No hace falta
ningún permiso extra: `termux-setup-storage` ya expone `~/storage/shared`.

**rtk** sigue el mismo patrón de opencode (release prebuilt, tarball commiteado
`nix-on-droid/rtk-0.48.0-aarch64.tar.gz`, 4 MB): el paquete no existe en nixpkgs
25.11 y el de unstable no corre bajo este proot (glibc ≥2.42). La activación lo
extrae a `~/.local/bin` (ya en sessionPath por `shell.nix`) con `patchelf` al
interpreter de glibc del store + rpath a libgcc (enlaza `libgcc_s.so.1`; su
símbolo glibc más alto es 2.39, cabe en el 2.40 del pin). Verificar el checksum
contra `checksums.txt` del release al reemplazarlo. Una vez en el celular:
`rtk init -g --opencode` instala el plugin de opencode (archivo TS en
`~/.config/opencode/plugins/`, no declarativo).

**Gotchas del entorno proot** (por qué algunas cosas del PC no van aquí):
- `btop` no: proot falsifica `/proc/stat` con un stub mínimo que solo soporta `htop`.
- `fastfetch` corre con su config por defecto (la del PC usa logo PNG y líneas anchas).
- `hyprdev`/`netrunner` requieren kitty + Hyprland — no existen en Android (usa la terminal de la app).
- `ping` funciona solo si el SELinux del fabricante permite raw sockets.
- El env default de nix-on-droid no trae ni `grep`: el flake añade gnugrep, gnused,
  gnutar, gzip, bzip2, xz, zip, findutils, diffutils, procps, killall.

## Day-to-Day

```bash
sudo nixos-rebuild switch --flake .#<host>   # apply system + home changes
home-manager switch --flake .#<host>                  # Home Manager only
deploy <host>                                         # lo mismo, desde cualquier máquina (local o por ssh -t)
nix flake update                              # bump inputs
nix flake check                               # evaluate all hosts
```

No cleanup timers run in background any more (see Performance & Tuning). The
standard is the `mantenimiento` protocol: ask an agent "dale mantenimiento a mis
hosts" (skill `mantenimiento`) or run it by hand from pc/laptop:

```bash
nix flake update && nix flake check
git add -A && git commit -m "chore(update): bump inputs" && git push
mantenimiento-fleet full   # pull + rebuild + all + fwupd, en todos los hosts online
```

`mantenimiento all` is trim + scrub + prune generations + GC + optimise + short
SMART **+ atomic cleanup** (journal >30d, /tmp >2d and /var/tmp >7d excluding
open files, trash, thumbnails >30d, uv/npm/pnpm caches). `deploy <host>` only
rebuilds; it does not update inputs or clean.

`nix-collect-garbage -d` is NOT the same thing: `--delete-old` drops *every* old
generation (no rollback left). Use it only when you mean it.

## Security Notes

- **Nothing secret is committed**: no SSH keys, no tokens, no credentials, and no
  default password. `bootstrap.sh` sets the first password with `chpasswd`; it is
  never stored in the repo nor read during evaluation.
- The first-boot password only applies when `bootstrap.sh` runs; `passwd` changes it
  afterwards.
- **For people cloning this repo:** the config builds the `yovick` user (with a password
  only if you set the secret file); rename the user (`flake.nix`, `modules/core/user.nix`),
  hostname, and `git remote` to your own, then change the password after first login. The
  git identity is **not** hardcoded: it's set per-host via
  `home-manager.users.<you>.modules.apps.git.name` / `.email` (default `null`, so both are
  omitted unless you set them). Only the repo owner (or granted collaborators) can push;
  anyone can clone and fork.
- Rebuilds are pure: `user.nix` no longer reads a local password file at eval time.

### Endurecimiento base (`modules/core/hardening.nix`)

Se importa desde `mkHost`, así que aplica a los 4 hosts:

- **sysctl sin costo medible**: `kptr_restrict=2`, `kexec_load_disabled=1`,
  `suid_dumpable=0`, SIN reenvío de ICMP redirects, `tcp_rfc1337=1`.
  NixOS ya trae `randomize_va_space`, `ptrace_scope`, `dmesg_restrict`,
  `unprivileged_bpf_disabled`, `protected_*` y `tcp_syncookies`.
- **sshd acotado**: sin login de root, solo `yovick`, `MaxAuthTries=3`,
  `LoginGraceTime=30s`. El puerto 22 **no** está abierto al mundo: el firewall
  lo deja cerrado salvo en `tailscale0` (`trustedInterfaces`), así que el SSH
  solo se llega por la tailnet.
- **Contraseña SSH aún habilitada a propósito**: no hay `authorized_keys` en
  ningún host. Antes de apagarla, instalar la pubkey y probar
  `ssh -o PasswordAuthentication=no` desde otro nodo de la tailnet.
- **sudo solo para `wheel`** (`execWheelOnly`); `wheelNeedsPassword` sigue en
  `true`.

**Lo que NO se habilita, a propósito:** SELinux y AppArmor. NixOS no trae
perfiles de AppArmor cargados por defecto: activar el LSM sin escribir perfiles
por app no protege nada y sí puede romper GPU/IA/juegos. El aislamiento real de
este setup es el *sandboxing de systemd* que ya aplican los módulos de nixpkgs
(`ProtectSystem`, `ProtectHome`, `PrivateTmp`, `NoNewPrivileges`, etc.). Si algún
día se quiere MAC de verdad, el orden es: perfiles de AppArmor para los daemons
expuestos (primero), no el flag suelto.

**Rendimiento vs. seguridad:** endurecimientos que cuestan CPU (`init_on_alloc`,
`slab_nomerge`, `page_alloc.shuffle`, mitigaciones de CPU) quedan fuera porque
este repo prioriza rendimiento. El costo de cada uno se paga en cada `malloc`
o en cada llamada al sistema — se pueden probar uno por uno con
`nixos-rebuild test` si en algún momento se prefiere el otro lado.


## License

- **Source code** (`flake.nix`, `modules/`, `hosts/`, `home/`): [GNU GPLv3](LICENSE-SOFTWARE)
- **Hardware** (`hardware/`): [CERN-OHL-S v2](LICENSE-HARDWARE)
- **Documentation & media** (`docs/`, `assets/`): [CC BY-SA 4.0](LICENSE-MEDIA)
