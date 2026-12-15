{ config, pkgs, lib, ... }:

{
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    oh-my-zsh = {
      enable = true;
      theme = "";
      plugins = [
        "git"
        "sudo"
      ];
    };

    # autosuggestions/syntax-highlighting NO van acá: los booleanos
    # `autosuggestion.enable` y `syntaxHighlighting.enable` de arriba ya las
    # cargan; declararlas de nuevo las sourceaba dos veces.
    plugins = [
      {
        name = "powerlevel10k";
        src = pkgs.zsh-powerlevel10k;
        file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
      }
    ];

    initContent = ''
      if [[ -r "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh" ]]; then
        source "''${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-''${(%):-%n}.zsh"
      fi

      [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

      # WezTerm tenía detect_password_input: cambiaba el cursor por un candado
      # rojo al detectar un prompt de contraseña (eco apagado). kitty no tiene
      # esa detección; se aproxima con su color-stack: al lanzar `sudo` se
      # empuja la paleta y se pinta el cursor de rojo (OSC 30001 + OSC 21), y
      # se restaura al volver al prompt (OSC 30101). Solo en kitty; en otras
      # terminales (nix-on-droid) no se emite nada.
      _sudo_cursor_preexec() {
        [[ -n $KITTY_WINDOW_ID ]] || return 0
        case $1 in
          sudo|sudo\ *) printf '\e]30001\e\\\e]21;cursor=rgb:ff/00/3c\e\\'; _sudo_cursor_pushed=1 ;;
        esac
      }
      _sudo_cursor_precmd() {
        [[ -n $_sudo_cursor_pushed ]] || return 0
        unset _sudo_cursor_pushed
        printf '\e]30101\e\\'
      }
      autoload -Uz add-zsh-hook
      add-zsh-hook preexec _sudo_cursor_preexec
      add-zsh-hook precmd _sudo_cursor_precmd

      bindkey "^[[1;5C" forward-word
      bindkey "^[[1;5D" backward-word
      bindkey "^H" backward-delete-word
      bindkey "^[[3;5~" delete-word

      [ -f /usr/share/fzf/shell/completion.zsh ] && source /usr/share/fzf/shell/completion.zsh
      [ -f /usr/share/fzf/shell/key-bindings.zsh ] && source /usr/share/fzf/shell/key-bindings.zsh

      # fastfetch: UNA vez por ventana NUEVA de kitty. El marker vive en
      # XDG_RUNTIME_DIR y lleva KITTY_PID + KITTY_WINDOW_ID: los shells anidados
      # de la misma ventana no lo repiten, y los ids de ventana de kitty son
      # por OS-window (dos kitty distintas pueden repetir id), así que el PID
      # desambigua. Se limpia solo al cerrar sesión. hyprdev y netrunner
      # exportan FASTFETCH_SKIP=1 en las ventanas que abren: ahí el banner
      # taparía la geometría de trabajo. Fuera de kitty (nix-on-droid) no hay
      # window id estable: se muestra una vez por shell, como antes.
      if [[ -z $FASTFETCH_SKIP ]] && command -v fastfetch >/dev/null; then
        if [[ -z $KITTY_WINDOW_ID ]]; then
          fastfetch
        else
          _ff_marker="''${XDG_RUNTIME_DIR:-/tmp}/fastfetch-kitty-$KITTY_PID-$KITTY_WINDOW_ID"
          if [[ ! -e $_ff_marker ]]; then
            touch "$_ff_marker"
            fastfetch
          fi
          unset _ff_marker
        fi
      fi

      # netrunner: btop en ESTA terminal (se reutiliza con `exec`) y nvtop en
      # una kitty nueva, SIEMPRE al lado (nunca debajo): `preselect r` es un
      # override de un solo uso del layout dwindle que fuerza que la próxima
      # ventana tileada se abra a la derecha. nvtop se lanza ANTES del exec.
      # `-d` es el flag de directorio de kitty 0.48+ (el viejo `--directory`
      # no existe: kitty salía al instante). Sin watchers ni PID tracking: el
      # usuario cierra las dos ventanas a mano. FASTFETCH_SKIP=1: la ventana
      # nueva es de trabajo, el banner taparía nvtop.
      netrunner() {
        if [[ -z "$HYPRLAND_INSTANCE_SIGNATURE" ]]; then
          echo "Error: Se requiere sesión Hyprland activa."
          return 1
        fi
        local repo="''${1:-$PWD}"
        hyprctl dispatch 'hl.dsp.layout("preselect r")' >/dev/null 2>&1
        # setsid: la ventana nueva sobrevive a esta shell (el `exec btop` de
        # abajo reemplaza este proceso).
        setsid env FASTFETCH_SKIP=1 kitty -d "$repo" -T netrunner-nvtop zsh -ic nvtop >/dev/null 2>&1 &
        exec btop
      }

      # `opencode-pair [puerto]` — el `/pair` normal bindea el servicio a
      # localhost, así que el QR no abre desde el celular. El servicio se fija
      # en 0.0.0.0 (siempre bindea: no depende de que una IP concreta siga
      # existiendo) y el QR se arma con la IP LAN de la ruta por defecto.
      # Tailscale no se usa: en la red de la UAZ el FortiGate bloquea
      # controlplane.tailscale.com, así que no hay IP 100.x disponible. El
      # firewall solo acepta el 4096 desde rangos privados (networking.nix).
      opencode-pair() {
        local ip port
        ip="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n1)"
        if [[ -z "$ip" ]]; then
          echo "Error: no hay ruta por defecto, no se puede detectar la IP LAN."
          return 1
        fi
        port="''${1:-4096}"
        opencode service set hostname 0.0.0.0
        opencode service set port "$port"
        opencode service restart
        opencode pair --url "http://$ip:$port"
      }

      # `hyprdev [directorio-repo]` — geometría de trabajo en 3 ventanas kitty
      # INDEPENDIENTES que Hyprland tilea (los gaps dejan ver el wallpaper):
      # esta terminal se REUTILIZA como OpenCode (`exec`) y solo se abren 2
      # nuevas (nvim, shell libre). OpenCode va en la ventana
      # INVOCADORA porque al tilear es la que casi no se redimensiona: la TUI
      # necesita ancho para el sidebar y el composer. Clase por defecto
      # `kitty` para que el dedupe de Caelestia las colapse a UN icono. Sin
      # watchers ni PID tracking: el usuario cierra las ventanas a mano.
      # FASTFETCH_SKIP=1 en las ventanas nuevas: son de trabajo.
      hyprdev() {
        if [[ -z "$HYPRLAND_INSTANCE_SIGNATURE" ]]; then
          echo "Error: Se requiere sesión Hyprland activa."
          return 1
        fi
        local repo="''${1:-$PWD}"
        # setsid: las ventanas nuevas sobreviven a esta shell (el `exec
        # opencode` de abajo reemplaza este proceso).
        setsid env FASTFETCH_SKIP=1 kitty -d "$repo" -T hyprdev-nvim zsh -ic nvim >/dev/null 2>&1 &
        setsid env FASTFETCH_SKIP=1 kitty -d "$repo" -T hyprdev-shell zsh >/dev/null 2>&1 &
        cd "$repo" || return 1
        exec opencode --auto
      }

      # YouTube exige PO Token a los clientes web logueados (403 al descargar);
      # tv_downgraded/tv/visionos siguen entregando URLs que funcionan con cookies.
      yt_url() {
        local u="$1"
        [[ -z "$u" ]] && u="$(wl-paste | grep -oE 'https?://(music\.|www\.)?(youtube\.com|youtu\.be)[^[:space:]"]+' | head -1)"
        print -r -- "$u" | tr -d '\\'
      }

      ytsong() {
        local url="$(yt_url "$1")"
        yt-dlp --no-warnings --no-playlist --extract-audio --audio-format opus --audio-quality 0 \
          -f "bestaudio/best" \
          --embed-metadata --embed-thumbnail --js-runtimes node \
          --cookies-from-browser brave \
          --extractor-args "youtube:player_client=tv_downgraded,tv,visionos" \
          -o "%(uploader)s - %(title)s.%(ext)s" "$url"
      }

      ytlist() {
        local url="$(yt_url "$1")"
        yt-dlp --no-warnings --ignore-errors --extract-audio --audio-format opus --audio-quality 0 \
          -f "bestaudio/best" \
          --embed-metadata --embed-thumbnail --js-runtimes node \
          --cookies-from-browser brave --no-overwrites \
          --sleep-requests 1 --sleep-interval 3 --max-sleep-interval 8 \
          --extractor-args "youtube:player_client=tv_downgraded,tv,visionos" \
          -o "%(uploader)s - %(title)s.%(ext)s" "$url"
      }

      estabilizar_clips() {
        mkdir -p listos_para_editar
        for f in *.mp4(N); do
          if [[ ! -f "listos_para_editar/$f" ]]; then
            ffmpeg -i "$f" -threads 0 -c:v libx264 -preset slow -crf 17 \
              -fps_mode cfr -r 30 -c:a copy "listos_para_editar/$f"
          fi
        done
      }

      # Re-encode a CFR 30 para Shotcut. Solo el ENCODE va en GPU (h264_vaapi).
      # El DECODE no puede ir en VA-API: con radeonsi el decoder h264 solo crea
      # superficies para anchos alineados (720p sí, 576/832 no) y revienta con
      # "Failed setup for format vaapi" -> -38; el fallback a CPU deja el frame
      # en RAM y scale_vaapi ya no puede conectarlo ("Impossible to convert").
      # Decodificando a RAM y subiendo con hwupload funciona en cualquier
      # resolución a ~20x, indistinguible del decode en GPU (el cuello es el
      # encoder). NUNCA añadir transpose propio: ffmpeg ya aplica la rotación
      # del Display Matrix, y rotar otra vez deja los verticales acostados.
      estabilizar_clips_gpu() {
        mkdir -p listos_para_editar
        for f in *.mp4(N) *.MP4(N) *.mov(N) *.MOV(N) *.mkv(N) *.MKV(N); do
          [[ -f "listos_para_editar/$f" ]] && continue
          # -c:a copy solo es seguro con AAC; el resto se re-encoda a AAC.
          local acodec="$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$f" 2>/dev/null)"
          local amap=(-c:a copy)
          [[ -n "$acodec" && "$acodec" != "aac" ]] && amap=(-c:a aac -b:a 192k)
          if ffprobe -v error -select_streams v:0 -show_entries stream=color_transfer \
            -of csv=p=0 "$f" | grep -qE "smpte2084|arib-std-b67"; then
            # El tonemap NO puede ir en GPU en esta máquina: el ffmpeg de nixpkgs
            # va sin libplacebo (--disable-libplacebo) y tonemap_vaapi aborta con
            # "VAAPI driver doesn't support HDR" en radeonsi. zscale+tonemap en
            # CPU es vectorizado y barato; el encode sigue en GPU.
            echo "HDR ($f): tonemap en CPU, encode por GPU"
            ffmpeg -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va -i "$f" \
              -vf "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=nv12,hwupload" \
              -c:v h264_vaapi -qp 18 -fps_mode cfr -r 30 "$amap[@]" "listos_para_editar/$f"
          else
            echo "SDR ($f): encode por GPU"
            ffmpeg -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va -i "$f" \
              -vf "format=nv12,hwupload,scale_vaapi=format=nv12" \
              -c:v h264_vaapi -qp 18 -fps_mode cfr -r 30 "$amap[@]" "listos_para_editar/$f"
          fi
        done
      }

      # Baja un modelo de whisper.cpp a ~/whisper.cpp/models si todavía no está.
      # Idempotente: si quedó a medias, `curl -C -` retoma desde donde iba en
      # vez de empezar de cero (3 GB por ISP lento).
      _whisper_modelo() {
        local DEST="$HOME/whisper.cpp/models/$1"
        local URL="$2"
        [[ -s "$DEST" ]] && return 0
        mkdir -p "''${DEST:h}"
        echo "Descargando $1 (una sola vez)..."
        curl -fL -C - --retry 20 --retry-all-errors --progress-bar -o "$DEST" "$URL"
      }

      subtitular() {
        local FILE="$1"
        shift
        if [ -z "$FILE" ]; then echo "Falto el archivo"; return 1; fi
        local TEMP_WAV="''${FILE%.*}_temp.wav"
        local WHISPER_DIR="$HOME/whisper.cpp"
        # BIN = whisper-cli del PATH (pkgs.whisper-cpp); el build manual
        # (~/whisper.cpp/build) ya no existe en estas máquinas.
        local BIN="$(command -v whisper-cli || echo "$WHISPER_DIR/build/bin/whisper-cli")"
        # large-v3 (no turbo) y no large-v3-turbo: en FLEURS español da 2.70%
        # de WER contra 3.12% del turbo, con el mismo comando. El turbo solo
        # gana velocidad y acá el cuello no es el modelo: corre en la RX 7600
        # por Vulkan (ggml_vulkan: AMD Radeon RX 7600 / RADV NAVI33).
        local MODEL="$WHISPER_DIR/models/ggml-large-v3.bin"
        local VAD_MODEL="$WHISPER_DIR/models/ggml-silero-v6.2.0.bin"
        _whisper_modelo ggml-large-v3.bin \
          https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3.bin || return 1
        _whisper_modelo ggml-silero-v6.2.0.bin \
          https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin || return 1
        ffmpeg -y -v error -i "$FILE" -ar 16000 -ac 1 -c:a pcm_s16le \
          -af "highpass=f=200,afftdn" "$TEMP_WAV"
        # -of nombra el srt con el nombre ORIGINAL del archivo (sin extensión),
        # no con el del wav temporal: "$FILE.srt" directamente listo para Shotcut.
        # Cues por segmento (frase), que es lo que se lee como subtítulo.
        # Para karaoke palabra por palabra, pasar los flags extra a mano:
        #   subtitular video.mp4 --max-len 1 --split-on-word
        "$BIN" -m "$MODEL" -f "$TEMP_WAV" -osrt -of "''${FILE%.*}" -l es \
          --vad -vm "$VAD_MODEL" -vt 0.50 "$@"
        rm "$TEMP_WAV"
        echo "Listo."
      }

      # Inverso de `subtitular`: texto -> voz, con las voces neuronales de
      # Microsoft (edge-tts, ver modules/apps/tts.nix). Sale un .mp3 directo
      # para Shotcut. El guion de 2 min tarda ~3 s; el cuello es la red porque
      # el texto viaja a Microsoft — para algo confidencial, no usar esto.
      narravoz() {
        local FILE="$1"
        local VOZ="''${2:-es-MX-DaliaNeural}"
        if [ -z "$FILE" ]; then
          echo "Falta el archivo de texto"
          echo "Uso: narravoz <guion.md|txt> [voz]   (por defecto: es-MX-DaliaNeural)"
          echo "Voces: edge-tts --list-voices | grep es-"
          return 1
        fi
        if [ ! -f "$FILE" ]; then echo "Error: no existe $FILE"; return 1; fi
        local OUT="''${FILE%.*}.mp3"
        edge-tts --voice "$VOZ" --file "$FILE" --write-media "$OUT" || return 1
        echo "Listo: $OUT ($(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT")s)"
      }

      # IA LOCAL (llama.cpp Vulkan, ver modules/apps/dev.nix): Qwen4-35B-A3B
      # "Uncensored Heretic v3", abliterated de OS-Software.
      # Por qué este: el abliterated más limpio que hay del Qwen4 chico —
      # toca 44 tensores de proyección (0 de los 40 expertos enrutados), deja
      # 2/208 refusals y conserva el MMLU del original (81.51% vs 81.58%).
      # Los "LookAtMyQuant" de Twitter no sirven acá: su runtime es MLX/CUDA.
      #
      # Con 8 GiB de VRAM no entra entero (36 GB en disco), pero es MoE con 3B
      # activos: `-ncmoe 40` manda los expertos a RAM y en la GPU quedan
      # atención + densas, que es lo que sí entra. La tabla PLE de 11.5 GB se
      # queda en RAM del sistema (`-ot per_layer_token_embd=CPU`).
      bajar-qwen4() {
        local DIR="$HOME/models/qwen4-35b-a3b-heretic-v3"
        local BASE="https://huggingface.co/OS-Software/Qwen4-35B-A3B-Uncensored-Heretic-v3-GGUF/resolve/main"
        local F="Qwen4-35B-A3B-Uncensored-Heretic-v3-UD-Q4_K_XL"
        mkdir -p "$DIR" || return 1
        for shard in 00001-of-00002 00002-of-00002; do
          local DEST="$DIR/$F-$shard.gguf"
          [[ -s "$DEST" ]] && continue
          echo "Descargando $F-$shard.gguf (36 GB en total, se puede cortar y retomar)..."
          curl -fL -C - --retry 50 --retry-all-errors --progress-bar \
            -o "$DEST" "$BASE/$F-$shard.gguf" || return 1
        done
      }

      # Levanta el servidor con API OpenAI-compatible en
      # http://127.0.0.1:11435. Puerto 11435 (no 11434, el de Ollama, ni 8080,
      # que queda libre para proyectos web) y `--no-webui`: el chat se usa
      # desde Obsidian o Pi, no en una pestaña del navegador. No deja daemon
      # residente, se apaga con Ctrl-C.
      #
      # Medido en la RX 7600 (36 GB de GGUF, 62 GB de RAM): 20-21 tok/s de
      # generación y 65 tok/s de prompt, con 5.4 GB de VRAM ocupados. Bajar
      # `-ncmoe` (meter expertos en la GPU) NO mejora: probado 32, 24 y 16 y
      # da lo mismo o menos (19.6), porque el cuello es el ancho de banda de
      # RAM para los 3B activos, no la VRAM. Con `-ncmoe 0` (todos los
      # expertos a la GPU) la VRAM se va a 8.4 GB, se desborda a RAM por PCIe
      # y el decode cae a 3 tok/s. Por eso los expertos se quedan todos en
      # CPU: es más rápido ahí que en una GPU que no los contiene.
      #
      # `-rea off`: el modelo razona por defecto y a 20 tok/s eso son minutos
      # de espera para una respuesta trivial. Para preguntas difíciles:
      # `qwen4 -rea on` (y subir max_tokens, el card recomienda >= 12288).
      #
      # Contexto: el modelo entrena 1M, pero el KV vive en la GPU (atención
      # offloaded) y ahí manda la VRAM, no los 62 GB de RAM. Medido acá:
      # 32k f16 = 5.79 GB, 64k f16 = 6.55, 128k f16 = 8.48 (desborda),
      # 64k q8_0 = 5.88 y 128k q8_0 = 7.02, ambos a la misma velocidad.
      # De ahí el default 64k con KV q8_0: el doble de ventana al mismo costo
      # que 32k en f16. Mandar el KV a RAM (--no-kv-offload) para llegar a
      # 128k deja 3 tok/s; no vale la pena.
      # El cuello real no es la ventana sino el prompt: 65 tok/s = 8 min para
      # llenar 32k, 17 min para 64k.
      qwen4() {
        local DIR="$HOME/models/qwen4-35b-a3b-heretic-v3"
        local MODEL="$DIR/Qwen4-35B-A3B-Uncensored-Heretic-v3-UD-Q4_K_XL-00001-of-00002.gguf"
        [[ -s "$MODEL" ]] || { bajar-qwen4 || return 1; }
        llama-server -m "$MODEL" -a qwen4 \
          --host 127.0.0.1 --port 11435 --no-webui --jinja -c 65536 \
          -ctk q8_0 -ctv q8_0 -fa on -rea off \
          -ngl 99 -ncmoe 40 -ot 'per_layer_token_embd=CPU' \
          --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0 "$@"
      }

      # Apaga el servidor de qwen4 y libera la VRAM, sin importar si se
      # levantó en esta terminal o en otra (o con setsid). Con `qwen4` en
      # primer plano alcanza Ctrl-C; esto es para cuando quedó colgado o
      # arrancado desde otro lado.
      qwen4-stop() {
        local pid="$(ss -ltnpH 'sport = :11435' 2>/dev/null | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)"
        if [ -z "$pid" ]; then echo "qwen4 no está corriendo"; return 0; fi
        kill "$pid" && echo "qwen4 detenido (VRAM liberada)"
      }

      # ONE-SHOT de actualización: flake update (TODOS los inputs) + check de
      # evaluación + build seco + switch, con guardas. Regla del repo: nunca
      # rebuild sin commit previo y nunca dejar trabajo sin commitear. Con el
      # ISP lento, el build seco avisa ANTES de tocar el sistema si hay
      # descargas gigantes o paquetes rotos.
      update-nixos() {
        local HOST="$1"
        if [ -z "$HOST" ]; then HOST="$(hostname -s | tr -d '0-9')"; fi
        if [ "$HOST" = "nixos" ]; then HOST="pc"; fi
        # Todo se evalúa/construye contra el repo, no contra el CWD de quien
        # invoca la función (antes un `update-nixos` desde otra carpeta
        # actualizaba un flake que no era).
        cd ~/workspaces/nixos-config || return 1
        echo "==> Host: $HOST"
        if [ -n "$(git status --porcelain)" ]; then
          echo "Error: working tree sucio — commit o stash antes de actualizar."
          return 1
        fi
        echo "==> nix flake update (todos los inputs)..."
        nix flake update || return 1
        echo "==> nix flake check (solo evaluación, sin construir)..."
        nix flake check --no-build || return 1
        echo "==> Build seco (sin tocar el sistema)..."
        sudo nix build --no-link .#nixosConfigurations."$HOST".config.system.build.toplevel \
          || return 1
        echo "==> Switch..."
        sudo nixos-rebuild switch --flake .#"$HOST"
      }
    '';
  };

  home.sessionVariables = {
    EDITOR = "nvim";
    COLORTERM = "truecolor";
  };

  # ytmusic: cruza la carpeta de musica contra playlists de YT Music y repara los
  # tags/portadas usando el tag PURL (sin re-descargar audio). Ver
  # odd/tasks/music-library.md. mutagen reescribe los comentarios vorbis in-place.
  home.packages = with pkgs; [
    # fpcalc: huella digital de audio (chromaprint). Sirve para confirmar que dos
    # archivos son la misma grabación y no solo el mismo título. En el cache
    # binario de nixpkgs: no compila nada.
    chromaprint
    (writeShellScriptBin "ytmusic" ''
      exec ${python3.withPackages (ps: [ ps.mutagen ps.ytmusicapi ])}/bin/python3 \
        ${./music/ytmusic.py} "$@"
    '')
  ];

  home.sessionPath = [
    "$HOME/.local/bin"
    "$HOME/.cargo/bin"
    "$HOME/.local/share/pnpm/bin"
  ];

  programs.fzf = {
    enable = true;
    enableZshIntegration = true;
  };

  home.shellAliases = {
    ls = "ls --color=auto";
    ll = "ls -lah";
    la = "ls -A";
    l = "ls -CF";
    grep = "grep --color=auto";
    nv = "nvim";
    cat = "bat";
    du = "dust";
    ps = "procs";
    top = "btop";
    tree = "eza --tree";
  };

  programs.bat.enable = true;
  programs.direnv.enable = true;
  programs.eza.enable = true;
}
