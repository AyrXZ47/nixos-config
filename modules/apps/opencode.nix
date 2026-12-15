{ config, pkgs, lib, osConfig, hyprusePkg, ... }:

# OpenCode es el harness por defecto de todos los hosts. La config se siembra
# con merge idempotente (no home.file) porque OpenCode reescribe sus archivos
# al vuelo. Las claves del flake mandan; el resto del archivo se conserva.
let
  # Computer use de Hyprland solo tiene sentido en hosts gráficos (pc/laptop/
  # vm); el server headless no importa hyprland.nix.
  hyprEnabled = osConfig.modules.desktop.hyprland.enable or false;

  # El skill de hypruse vive dentro de su paquete Python (ruta con versión de
  # Python); se copia a una derivación con ruta estable para enlazarlo.
  hypruseSkill = pkgs.runCommand "hypruse-skill" { } ''
    mkdir -p $out
    cp -r ${hyprusePkg}/lib/python*/site-packages/hypruse/skill/. $out/
  '';

  # CLI de dotpm: habla con la API local del plugin (Obsidian desktop abierto)
  # y expone sus tools por stdio para OpenCode. El paquete 0.2.0 es un bundle
  # ESM autocontenido (sin dependencias npm), así que se empaqueta directo y
  # no hay `pnpm dlx` ni red en runtime.
  dotpm = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "dotpm";
    version = "0.2.0";

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/@dotpm/cli/-/cli-${version}.tgz";
      hash = "sha256-KEe1CzN5HFHWJ/NKgUf0iUgQ14OBcwu9e7tGCuWzlDU=";
    };

    sourceRoot = "package";
    nativeBuildInputs = [ pkgs.makeWrapper ];

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/dotpm $out/bin
      cp -r build package.json $out/lib/dotpm/
      makeWrapper ${pkgs.nodejs}/bin/node $out/bin/dotpm \
        --add-flags "$out/lib/dotpm/build/dotpm.js"
      runHook postInstall
    '';

    meta = {
      description = "CLI for the dotpm project-manager board";
      homepage = "https://github.com/dotpm";
      license = lib.licenses.mit;
      mainProgram = "dotpm";
    };
  };

  # Herramientas externas de REA (providers + helpers). Solo paquetes de
  # nixpkgs verificados en cache.nixos.org (cero builds locales). Fuera:
  # WABT (nixpkgs 1.0.41 < 1.0.42 exigido), sigrok-cli (0.8.0 != 0.7.2),
  # pwntools (pyelftools 0.32/unicorn 2.1.4 != 0.33/2.1.2), JADX headless
  # MCP jar (no está en nixpkgs), IDA/Hopper (comerciales), Cutter 2.5.0
  # (upstream: rechaza plugins Python).
  reaToolsEnv = {
    GHIDRA_INSTALL_DIR = "${pkgs.ghidra-bin}/lib/ghidra";
    JAVA_HOME = "${pkgs.jdk25}";
    # Kuna 1.1010: nixpkgs no tiene 1.1000; REA lo marca no verificado pero usable.
    REA_KUNA_COMMAND = "${pkgs.kuna}/bin/kuna";
    REA_ILSPY_CMD_PATH = "${pkgs.ilspycmd}/bin/ilspycmd";
    REA_ADB_PATH = "${pkgs.android-tools}/bin/adb";
    REA_APKTOOL_COMMAND = "${pkgs.apktool}/bin/apktool";
    REA_TSHARK_COMMAND = "${pkgs.wireshark-cli}/bin/tshark";
    REA_CAPINFOS_COMMAND = "${pkgs.wireshark-cli}/bin/capinfos";
    REA_TSHARK_PRLIMIT_COMMAND = "${pkgs.util-linux}/bin/prlimit";
    REA_OBJDUMP_COMMAND = "${pkgs.binutils}/bin/objdump";
    REA_YARA_COMMAND = "${pkgs.yara}/bin/yara";
    REA_GDB_COMMAND = "${pkgs.gdb}/bin/gdb";
    REA_RIZIN_COMMAND = "${pkgs.rizin}/bin/rizin";
    REA_BINWALK_COMMAND = "${pkgs.binwalk}/bin/binwalk";
    REA_UNBLOB_COMMAND = "${pkgs.unblob}/bin/unblob";
    REA_FIRMWARE_PRLIMIT_COMMAND = "${pkgs.util-linux}/bin/prlimit";
    REA_EVM_PRLIMIT_COMMAND = "${pkgs.util-linux}/bin/prlimit";
    REA_JAVASCRIPT_PRLIMIT_COMMAND = "${pkgs.util-linux}/bin/prlimit";
    REA_MITMDUMP_COMMAND = "${pkgs.mitmproxy}/bin/mitmdump";
    # Brave lo instala desktop.nix en pc/laptop/vm; en server no existe y las
    # tools web de REA avisarán sin tumbar el MCP.
    REA_BROWSER_EXECUTABLE = "/run/current-system/sw/bin/brave";
  };

  # REA: MCP + CLI de ingeniería inversa (binarios, Electron/JS, .NET, webs,
  # Android, firmware). El tarball npm trae dist y node_modules completos; se
  # ejecuta directo con node (sin npx ni red en runtime). autoPatchelf fija los
  # RPATH de los addons nativos linux-x64 (node-pty, lzma).
  rea = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "rea-agents";
    version = "7.1.0";

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/rea-agents/-/rea-agents-${version}.tgz";
      hash = "sha512-hUVnKHWF5V2E6S8qFzNsCb80Zy4agVynuv1+4ZzHV0Wt8vVZx2M3OESjrOKORLi5fPYysCnWhAoz4mh+obBkFg==";
    };

    sourceRoot = "package";
    nativeBuildInputs = [ pkgs.makeWrapper pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    dontStrip = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/rea $out/bin
      cp -r . $out/lib/rea/
      makeWrapper ${pkgs.nodejs}/bin/node $out/bin/rea \
        --add-flags "$out/lib/rea/scripts/rea.mjs" \
        ${lib.concatStringsSep " " (lib.mapAttrsToList (name: value: "--set-default ${name} ${lib.escapeShellArg (toString value)}") reaToolsEnv)}
      ln -s rea $out/bin/rea-agents
      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "Reverse engineer anything from your terminal or agent with one CLI and MCP server";
      homepage = "https://github.com/morluto/rea";
      license = licenses.mit;
      mainProgram = "rea";
    };
  };

  # DuckDuckGo MCP: compartido con nix-on-droid (ver duckduckgo-mcp.nix).
  duckduckgo-mcp = import ./duckduckgo-mcp.nix { inherit pkgs; };

  # OpenCode Browse: MCP server + extensión de Chromium. Upstream publica un
  # standalone de Bun por plataforma en npm; se parchea el intérprete para
  # NixOS y se apaga el auto-update (el store es de solo lectura). La extensión
  # se instala por política de Brave en desktop.nix; el pairing sigue
  # siendo manual (`browse pair`) porque es un consentimiento del navegador.
  browseUnwrapped = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "opencode-browse";
    version = "0.0.16";

    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/@opencode/browse-linux-x64/-/browse-linux-x64-${version}.tgz";
      hash = "sha256-SloA6xXp2LEmvtUPBJnKtR6cUBvJZThms9AC01IxBRw=";
    };

    sourceRoot = "package";
    nativeBuildInputs = [ pkgs.patchelf ];

    dontStrip = true;
    dontPatchELF = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 bin/browse $out/bin/browse
      patchelf --set-interpreter ${pkgs.glibc}/lib/ld-linux-x86-64.so.2 $out/bin/browse
      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "MCP server and CLI for OpenCode Browse";
      homepage = "https://opencode.ai/product/browse";
      license = licenses.mit;
      platforms = [ "x86_64-linux" ];
      sourceProvenance = [ sourceTypes.binaryNativeCode ];
    };
  };

  browse = pkgs.writeShellScriptBin "browse" ''
    export OPENCODE_BROWSER_AUTO_UPDATE=off
    export OPENCODE_BROWSER_UPDATE_CHECK=0
    exec ${browseUnwrapped}/bin/browse "$@"
  '';

  opencodeSeed = pkgs.writeText "opencode.json" (builtins.toJSON {
    "$schema" = "https://opencode.ai/config.json";
    model = {
      providerID = "opencode-go";
      model = "deepseek-v4.1-flash";
      variant = "high";
    };
    websearch = false;
    experimental = {
      todo = true;
    };
    # Modelo local: llama.cpp Vulkan con Qwen4-35B-A3B "Heretic v3", que
    # levanta `qwen4` (shell.nix) en 127.0.0.1:8080. No está en el catálogo de
    # models.dev, así que se declara a mano con el runtime OpenAI-compatible.
    # Solo es seleccionable en /models mientras el servidor esté corriendo.
    providers = {
      local = {
        name = "Qwen4 local (llama.cpp)";
        package = "@opencode/ai/providers/openai-compatible";
        settings = {
          baseURL = "http://127.0.0.1:11435/v1";
          apiKey = "local";
        };
        models = {
          qwen4 = {
            name = "Qwen4 35B-A3B (Heretic v3)";
            limit = {
              context = 65536;
              output = 8192;
            };
          };
        };
      };
    };
    mcp = {
      servers = {
        context7 = {
          type = "remote";
          url = "https://mcp.context7.com/mcp";
        };
        gh_grep = {
          type = "remote";
          url = "https://mcp.grep.app";
        };
        duckduckgo = {
          type = "local";
          command = [ "${duckduckgo-mcp}/bin/duckduckgo-mcp-server" ];
          timeout = {
            startup = 120000;
          };
        };
        # Navegador real (Brave) con las sesiones del usuario. La extensión
        # se instala por política en desktop.nix; el pairing es
        # manual la primera vez (`browse pair`).
        browse = {
          type = "local";
          command = [ "${browse}/bin/browse" "mcp" ];
          timeout = {
            startup = 120000;
          };
        };
        # Tablero de trabajo (proyectos/tareas del vault). Requiere Obsidian
        # abierto con el plugin project-manager y su Local API activa.
        dotpm = {
          type = "local";
          command = [
            "${dotpm}/bin/dotpm"
            "mcp"
            "--vault"
            "${config.home.homeDirectory}/Cyberdeck/Relic"
          ];
          timeout = {
            startup = 180000;
          };
        };
        # Ingeniería inversa local (binarios, Electron/JS, .NET, webs, firmware).
        # Node + script absolutos, como recomienda upstream (sin npx).
        rea = {
          type = "local";
          command = [
            "${pkgs.nodejs}/bin/node"
            "${rea}/lib/rea/scripts/rea.mjs"
            "mcp"
          ];
          environment = reaToolsEnv;
          timeout = {
            startup = 120000;
          };
        };
      } // lib.optionalAttrs hyprEnabled {
        # Computer use de Hyprland: estado semántico por IPC + screenshot +
        # input nativo (virtual-pointer/sendshortcut/wtype). Sin root, sin
        # ydotool/uinput. Verbos de shell: `hypruse --help`.
        hypruse = {
          type = "local";
          command = [ "${hyprusePkg}/bin/hypruse" ];
          timeout = {
            startup = 60000;
          };
        };
      };
    };
  });

  cliSeed = pkgs.writeText "opencode-cli.json" (builtins.toJSON {
    "$schema" = "https://opencode.ai/v2/cli.json";
    theme = {
      name = "system";
      mode = "system";
    };
    diffs = {
      wrap = "word";
    };
    # Timeline de la sesion: marca la hora de cada prompt/salida y los spans.
    keybinds = {
      "session.timeline" = "ctrl+t";
    };
    session = {
      sidebar = "auto";
      scrollbar = true;
      thinking = "hide";
      markdown = "rendered";
      image_preview = true;
      permissions = "autoaccept";
    };
    animations = true;
    tabs = {
      mode = "on";
      layout = "horizontal";
      indicators = "status";
    };
    scroll = {
      acceleration = true;
    };
    prompt = {
      paste = "compact";
      image_preview = true;
    };
    # Aviso de escritorio de OpenCode activo: sale por OSC 99 a kitty ->
    # Caelestia, que lo pinta como notificacion y reproduce low.wav (app kitty/
    # opencode en el clasificador). El sonido propio de miniaudio se apaga para
    # no duplicar el tono.
    attention = {
      notifications = true;
      sound = false;
      volume = 1;
    };
    highlights = true;
    terminal = {
      copy = "select";
    };
  });
in
{
  imports = [ ./opencode-skills.nix ];

  home.packages = [
    pkgs.opencode dotpm duckduckgo-mcp browse rea
    # Herramientas externas de REA (todas en cache.nixos.org).
    pkgs.ghidra-bin pkgs.jdk25 pkgs.kuna pkgs.ilspycmd
    pkgs.android-tools pkgs.apktool pkgs.wireshark-cli
    pkgs.yara pkgs.gdb pkgs.rizin pkgs.binwalk pkgs.unblob pkgs.mitmproxy
  ] ++ lib.optional hyprEnabled hyprusePkg;

  # Skill de hypruse (le enseña a OpenCode el flujo desktop-first y las
  # reglas de seguridad; el paquete también expone los mismos verbos).
  home.file.".config/opencode/skills/hypruse" = lib.mkIf hyprEnabled {
    source = hypruseSkill;
  };

  # Tono de notificacion (el mismo que Caelestia usa para kitty). El archivo
  # queda en una ruta estable para que la config de OpenCode no dependa de un
  # store path que el GC pueda llevarse.
  home.file.".config/opencode/sounds/low.wav".source = "${pkgs.caelestiaNotificationSounds}/low.wav";

  # Workflow que upstream instala con `rea setup`; viaja dentro del paquete.
  home.file.".config/opencode/skills/reverse-engineer-anything".source =
    "${rea}/lib/rea/skills/reverse-engineer-anything";

  # Hindsight se retiro (2026-10-30): requeria Ollama para extraer hechos y no
  # sirve en laptop ni nix-on-droid. Se borra el runtime/config local y se
  # limpian las entradas viejas del opencode.json en ensureOpencodeConfig.
  home.activation.removeHindsight = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    rm -rf "$HOME/.hindsight"
  '';

  # DSH se retiró (2026-11-27): no se usa. Se limpia el estado/config local.
  home.activation.removeDsh = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    rm -rf "$HOME/.dsh" "$HOME/.dsh-tui"
  '';

  # Basic Memory se retiro (2026-11-04): rompia en cada release (0.18.5 cambio
  # el schema de config y greenlet necesita libstdc++) y nunca llego a guardar
  # nada. La memoria durable vive en el vault, que el agente lee con grep.
  home.activation.removeBasicMemory = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    rm -rf "$HOME/.basic-memory"
    rmdir "$HOME/Cyberdeck/Relic/PC & AI/Memory" 2>/dev/null || true
  '';

  home.activation.ensureOpencodeConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.coreutils}/bin/mkdir -p "$HOME/.config/opencode"

    merge_json() {
      file="$1"
      seed="$2"
      if [ ! -f "$file" ]; then
        ${pkgs.coreutils}/bin/install -m 600 "$seed" "$file"
        return
      fi
      ${pkgs.python3}/bin/python3 - "$file" "$seed" <<'PY'
import json, sys

path, seedf = sys.argv[1], sys.argv[2]
seed = json.load(open(seedf))
try:
    cur = json.load(open(path))
except (OSError, ValueError):
    cur = {}

cur.pop("default_agent", None)
# sound_pack es decorativo en 2.5.0 (el tono sale de attention.sounds).
if isinstance(cur.get("attention"), dict):
    cur["attention"].pop("sound_pack", None)
mcp = cur.get("mcp")
if isinstance(mcp, dict):
    # La config real vive en mcp.servers.<nombre>; el nivel mcp.* directo
    # (formato viejo) se limpia igual por si quedo de una migracion.
    mcp.pop("serena", None)
    mcp.pop("basic-memory", None)
    servers = mcp.get("servers")
    if isinstance(servers, dict):
        servers.pop("serena", None)
        servers.pop("basic-memory", None)

# Migracion: Hindsight y el subagente review viejo ya no existen. Se limpian
# del archivo vivo aunque el merge no los vuelva a sembrar.
for key in ("plugin", "plugins"):
    value = cur.get(key)
    if isinstance(value, list):
        value = [item for item in value if "hindsight" not in str(item).lower()]
        if value:
            cur[key] = value
        else:
            cur.pop(key, None)
    elif isinstance(value, str) and "hindsight" in value.lower():
        cur.pop(key, None)

agents = cur.get("agents")
if isinstance(agents, dict):
    review = agents.get("review")
    if isinstance(review, dict) and review.get("description") == "Revisa cambios y riesgos sin editar archivos":
        agents.pop("review", None)
    if not agents:
        cur.pop("agents", None)

before = json.dumps(cur, sort_keys=True)

def merge(dst, src):
    for key, value in src.items():
        if isinstance(value, dict) and isinstance(dst.get(key), dict):
            merge(dst[key], value)
        else:
            dst[key] = value

merge(cur, seed)
if json.dumps(cur, sort_keys=True) != before:
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(cur, f, indent=2)
        f.write("\n")
    import os
    os.replace(tmp, path)
PY
    }

    merge_json "$HOME/.config/opencode/opencode.json" ${opencodeSeed}
    merge_json "$HOME/.config/opencode/cli.json" ${cliSeed}

    # service.json guarda el hostname al que bindea el servicio. Una IP
    # concreta (p. ej. la 100.x de Tailscale que dejaba el opencode-pair
    # viejo) deja de existir al cambiar de red y opencode no arranca con
    # EADDRNOTAVAIL. Solo loopback/wildcard son seguros; el resto se pasa a
    # 0.0.0.0, que siempre bindea (el firewall limita el 4096 a la LAN).
    service="$HOME/.config/opencode/service.json"
    if [ -f "$service" ]; then
      ${pkgs.python3}/bin/python3 - "$service" <<'PY'
import json, os, sys

path = sys.argv[1]
try:
    cfg = json.load(open(path))
except (OSError, ValueError):
    sys.exit(0)

if cfg.get("hostname") not in (None, "127.0.0.1", "localhost", "::1", "0.0.0.0"):
    cfg["hostname"] = "0.0.0.0"
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(cfg, f, indent=2)
        f.write("\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)
PY
    fi
  '';
}
