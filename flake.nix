{
  description = "NixOS configuration — modular, cyberpunk, flake-driven";

  inputs = {
    # nixpkgs: CANAL nixos-unstable, NO la rama git.
    # La rama (`github:NixOS/nixpkgs/nixos-unstable`) avanza en cada commit
    # mergeado (~73 commits/dia) y Hydra NO alcanza ese ritmo: la mayoria de
    # paquetes quedan sin binario y el rebuild los compila (visto 2026-10-17:
    # 40 min, shotcut 10 min + 418 derivaciones, con la laptop ahogandose).
    # El CANAL solo se promueve cuando Hydra termino de construir: todo lo que
    # pidas tiene binario en cache.nixos.org -> `nix flake update` pasa de
    # decenas de minutos a descargas de segundos. Sigue siendo bleeding edge
    # (el canal va ~1-2 dias detras de la rama, no una version atras).
    # Al ser un tarball de URL movil, `nix flake update` lo avanza solo al
    # ultimo estado promovido; no hay que tocar el rev a mano.
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Computer use para Hyprland: MCP + verbos de shell (desktop, screenshot,
    # pointer, keyboard, ui/click_ui, hypr, launch, sequence). Trae flake
    # propio y empaqueta Python puro con dependencias de nixpkgs. Solo se
    # usa en hosts con Hyprland (opencode.nix lo gatea por osConfig).
    hypruse = {
      url = "github:IlyasKhallouki/hypruse";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Librería comunitaria de ~50k modelos SPICE (transistores, opamps, diodos,
    # lógica digital, manufacturas...). Se distribuye a todos los hosts como
    # pkgs.kicad-spice-library (overlay spiceLibraryOverlay, ver abajo) e
    # incluye los scripts de búsqueda/extracción. `flake = false`: repo de
    # datos puro (sin flake.nix propio). Actualizar modelos:
    # `nix flake update kicad-spice-library`.
    kicad-spice-library = {
      url = "github:kicad-spice-library/KiCad-Spice-Library";
      flake = false;
    };

    # Pi (earendil-works/pi) sale de nixpkgs (`pkgs.pi-coding-agent`), que lo
    # empaqueta con binario en cache.nixos.org. Antes venia de un flake input
    # pinneado a `main`: eso compilaba pi desde fuente en CADA `nix flake
    # update` (no hay binario en cache para una derivacion propia) y arrastraba
    # un segundo clone de earendil-works/pi al lock. La razon original (el tag
    # v1.2.0 rompia el build de nix) ya no aplica: nixpkgs empaqueta 1.3.0 y su
    # installCheck pasa. Cuando nixpkgs suba de version, se hereda con el canal.
    # Si hace falta adelantarse a nixpkgs: `pkgs.pi-coding-agent.overrideAttrs`
    # con version/src/npmDepsHash nuevos, pero eso vuelve a compilar local.
  };

  outputs =
    { nixpkgs, home-manager, kicad-spice-library, hypruse, ... }:
    let
      system = "x86_64-linux";
      hyprusePkg = hypruse.packages.${system}.default;
      # Backend del portal RemoteDesktop para el remote input de KDE Connect en Hyprland.
      # kdeconnect (Wayland) inyecta teclado/raton via org.freedesktop.portal.RemoteDesktop
      # y ni wlr, gtk ni hyprland implementan esa interfaz; este shim la expone y reenvia
      # los eventos a zwlr_virtual_pointer/zwp_virtual_keyboard. No esta en nixpkgs.
      # Wiring: modules/desktop/hyprland-home.nix. Version 0.1.0, commit e86a0fb (2026-07-26).
      kdeconnectRemoteInputOverlay = final: prev: {
        hypr-kdeconnect-fix = prev.stdenv.mkDerivation {
          pname = "hypr-kdeconnect-fix";
          version = "0.1.0";
          src = prev.fetchFromGitHub {
            owner = "gfhdhytghd";
            repo = "hypr-kdeconnect-fix";
            rev = "e86a0fb17826cb8ea987665ded7428534e4a1a9d";
            hash = "sha256-VcXxVtlnkPjO6l0ky/n+0qa87Uc3c8hRM0twfgl+AiM=";
          };
          nativeBuildInputs = [ prev.cmake prev.pkg-config prev.wayland.dev prev.wayland-scanner ];
          buildInputs = [ prev.qt6.qtbase prev.libei prev.libxkbcommon prev.wayland ];
          # Daemon D-Bus sin QPA/QML: no necesita el wrapper de Qt.
          dontWrapQtApps = true;
          doCheck = true;
          meta = {
            description = "RemoteDesktop portal backend for KDE Connect remote input (Hyprland)";
            homepage = "https://github.com/gfhdhytghd/hypr-kdeconnect-fix";
            license = prev.lib.licenses.mit;
            maintainers = [ ];
            platforms = prev.lib.platforms.linux;
          };
        };
      };

      # Gentle-AI: retirado (2026-10-30). OpenCode es el harness por defecto y
      # Pi queda pelado; no se mantiene overlay ni binario de gentle.

      # Librería SPICE de la comunidad (~50k modelos) como paquete de datos:
      # copia el repo a $out/share/kicad-spice-library y empaqueta los buscador
      # `spice-find` (buscar) y `spice-get` (buscar + extraer al proyecto). El
      # repo original no es un build, solo datos + scripts.
      # Se parchea el GUI (form_spice.py) para Linux: upstream escribe
      # config.json JUNTO al script (store = solo lectura) y trae rutas Windows
      # de fábrica (D:/... crashea el __init__ al hacer makedirs del output).
      # ponytail: techo conocido — si upstream arregla Linux, quitar el parche.
      spiceLibraryOverlay = final: prev: let
        spiceSrc = kicad-spice-library;
        spicePython = final.python3.withPackages (ps: [ ps.termcolor ]);
      in {
        kicad-spice-library = final.runCommand "kicad-spice-library" {
          nativeBuildInputs = [ final.makeWrapper ];
        } ''
          mkdir -p $out/share/kicad-spice-library $out/bin
          cp -r ${spiceSrc}/Models ${spiceSrc}/Scripts ${spiceSrc}/Supported.pickle \
            ${spiceSrc}/Supported.txt ${spiceSrc}/README.md ${spiceSrc}/LICENSE \
            $out/share/kicad-spice-library/
          makeWrapper ${spicePython}/bin/python3 $out/bin/spice-find \
            --add-flags "$out/share/kicad-spice-library/Scripts/check_supported.py"
          # spice-get: buscador + extractor en un comando, pensado para correr
          # DENTRO de la carpeta de un proyecto KiCad. Elige la misma variante
          # recomendada que el GUI (Manufacturer > spice_complete > uncategorized),
          # sane los params metadata que ngspice rechaza (mfg=/type=/SRC=/SYM=),
          # verifica la carga real en ngspice y acumula en localSpice.lib sin
          # duplicar modelos ya extraidos.
          mkdir -p $out/libexec
          cat > $out/libexec/spice-get.py <<'PYEOF'
#!/usr/bin/env python3
"""spice-get: extrae un modelo de la libreria SPICE al proyecto actual.

Uso: spice-get <modelo> [<modelo> ...]   (correr dentro del proyecto KiCad)

Busca <modelo> en la libreria comunitaria (~50k modelos), elige la variante
recomendada (Manufacturer > spice_complete > uncategorized) y la extrae a
localSpice.lib en el directorio actual. Si el modelo ya esta definido en
localSpice.lib, no lo duplica.

Flujo tipico en un proyecto:
  spice-find lm741         # confirmar que existe y ver variantes
  spice-get lm741          # extrae a localSpice.lib del proyecto
  # en KiCad: directiva SPICE ".include localSpice.lib" + nombre del modelo
  # en el campo SPICE model del simbolo (o Model de su prop. SPICE).

Ademas, spice-get sane lo que el repo upstream no: quita parametros metadata
de PSpice/LTspice que ngspice rechaza (mfg=, type=, SRC=, SYM=), verifica que
el modelo carga de verdad en ngspice (lo usa en un .op minimo) y si la
variante top falla, cae a la siguiente.
"""
import os
import pickle
import re
import subprocess
import sys
import tempfile

LIB_ROOT = os.path.join(
    os.path.dirname(os.path.dirname(os.path.realpath(__file__))),
    "share",
    "kicad-spice-library",
)
SCRIPTS_DIR = os.path.join(LIB_ROOT, "Scripts")
PICKLE = os.path.join(LIB_ROOT, "Supported.pickle")
EXTRACTOR = os.path.join(SCRIPTS_DIR, "extractModels.pl")
OUTPUT = "localSpice.lib"


def priority(path):
    if path.startswith("Manufacturer"):
        return 0
    if "spice_complete" in path:
        return 1
    return 2


def already_defined(model, text):
    # La definicion extraida puede diferir en mayusculas del nombre pedido.
    pattern = r"^\.(model|subckt)\s+" + re.escape(model) + r"\b"
    return re.search(pattern, text, re.IGNORECASE | re.MULTILINE) is not None


def extract_manual(model, path):
    # Fallback cuando extractModels.pl no matchea (p.ej. librerias que cierran
    # el .subckt con .ends sin nombre). Lee el .lib original con regex simple,
    # case-insensitive, y cubre continuaciones "+" de los .model.
    lib_path = os.path.join(LIB_ROOT, "Models", path)
    with open(lib_path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    name = re.escape(model)
    sub = re.search(
        r"^\.subckt\s+" + name + r"\b.*?(?=^\.ends\b)",
        text,
        re.IGNORECASE | re.DOTALL | re.MULTILINE,
    )
    if sub:
        return sub.group(0) + "\n.ends\n"
    mod = re.search(
        r"^\.model\s+" + name + r"\b[^\n]*(?:\n\+\s*[^\n]*)*",
        text,
        re.IGNORECASE | re.MULTILINE,
    )
    if mod:
        return mod.group(0) + "\n"
    return None


def sanitize(body):
    # Quita params metadata con valor no numerico (mfg=Philips, type=NPN,
    # SRC=..., SYM=...): ngspice los rechaza y descarta el modelo completo.
    # Los valores numericos (100P, 1E-14, .7, -2.5m) no se tocan. El bucle
    # cubre varios junk encadenados (mfg=A SRC=B, ...) que un solo pase deja.
    pattern = r"\s*,\s*\w+=[A-Za-z][^,)]*|\s+\w+=[A-Za-z][^,)]*(?=\s*[,)])"
    prev = None
    while prev != body:
        prev = body
        body = re.sub(pattern, "", body)
    return body


def guess_usage(model, body):
    # Dispositivo de prueba minimo segun el tipo de definicion extraida.
    m = re.search(r"^\.model\s+\S+\s+(\S+)", body, re.MULTILINE)
    if m:
        t = m.group(1).upper()
        if t == "D":
            return "D1 1 0 {}".format(model)
        if t in ("NPN", "PNP"):
            return "Q1 1 1 0 {}".format(model)
        if t in ("NJF", "PJF"):
            return "J1 1 1 0 {}".format(model)
        if t in ("NMOS", "PMOS"):
            return "M1 1 1 0 0 {}".format(model)
        return None  # tipo desconocido: confiar en sanitize
    m = re.search(r"^\.subckt\s+\S+(.*)$", body, re.MULTILINE)
    if m:
        pins = [w for w in m.group(1).split() if not w.startswith("*")]
        if pins:
            nodes = " ".join("n{}".format(i) for i in range(len(pins)))
            return "X1 {} {}".format(nodes, model)
    return None


def model_loads(model, body):
    # Verifica que el modelo realmente carga en ngspice usandolo en un .op
    # minimo: los modelos con params basura se descartan SILENCIOSAMENTE y el
    # error solo aparece al usarlos ("can't find model").
    usage = guess_usage(model, body)
    if usage is None:
        return True
    fd, path = tempfile.mkstemp(suffix=".cir")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(body + "\n" + usage + "\n.op\n.end\n")
        r = subprocess.run(["ngspice", "-b", path], capture_output=True, text=True)
    finally:
        os.unlink(path)
    out = (r.stdout + r.stderr).lower()
    bad = (
        "can't find model" in out
        or "undefined parameter" in out
        or "expression err" in out
        or "error" in out
    )
    return not bad


def main(argv):
    if len(argv) < 2:
        print("Uso: spice-get <modelo> [<modelo> ...]  (dentro del proyecto)")
        return 1
    with open(PICKLE, "rb") as f:
        supported = pickle.load(f)

    existing = ""
    if os.path.exists(OUTPUT):
        with open(OUTPUT, "r", encoding="utf-8", errors="replace") as f:
            existing = f.read()

    for raw in argv[1:]:
        model = raw.lower()
        if model not in supported:
            print("{}: no encontrado. Prueba 'spice-find {}' para ver sugerencias.".format(raw, raw))
            continue
        if already_defined(model, existing):
            print("{}: ya esta en {}. Nada que hacer.".format(model, OUTPUT))
            continue
        candidates = sorted(supported[model], key=priority)
        chosen = None
        body = None
        for cand in candidates:
            cand = cand.replace("\\", "/")
            try:
                out = subprocess.run(
                    ["perl", EXTRACTOR, "{}#{}".format(model, cand)],
                    cwd=SCRIPTS_DIR,
                    capture_output=True,
                    check=True,
                    text=True,
                ).stdout
            except subprocess.CalledProcessError:
                continue
            b = out.split("\n*\n", 1)[1] if "\n*\n" in out else out
            if not re.search(r"^\.(model|subckt)\s", b, re.MULTILINE):
                # extractModels.pl no siempre matchea (librerias que cierran
                # con .ends sin nombre): fallback con regex sobre el .lib.
                b = extract_manual(model, cand) or ""
            b = sanitize(b.strip())
            if b and model_loads(model, b):
                chosen, body = cand, b
                break
        if body is None:
            print("{}: ninguna variante usable. Usa .include directo del .lib o revisa spice-find.".format(model))
            continue
        with open(OUTPUT, "a", encoding="utf-8") as f:
            f.write("* {} (extraido por spice-get desde {})\n".format(model, chosen))
            f.write(body + "\n")
        existing += body + "\n"
        print("{}: extraido de '{}' -> {} en {}".format(model, chosen, OUTPUT, os.getcwd()))

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
PYEOF
          makeWrapper ${spicePython}/bin/python3 $out/bin/spice-get \
            --add-flags "$out/libexec/spice-get.py"
          substituteInPlace $out/share/kicad-spice-library/Scripts/form_spice.py \
            --replace-fail "os.path.join(os.path.dirname(__file__), 'config.json')" \
              "os.path.expanduser('~/.config/kicad-spice/form_spice.json')" \
            --replace-fail "'scripts_dir': r'D:/kicad/library/KiCad-Spice-Library/Scripts'," \
              "'scripts_dir': '$out/share/kicad-spice-library/Scripts'," \
            --replace-fail "'output_dir':  r'D:/kicad/library/my-lib'" \
              "'output_dir':  os.path.expanduser('~/spice-output')"
        '';
      };

      # Tema de cursor Material Bibata (SakibShahariar/material-bibata-cursor),
      # variante Deep Blue (Material 3: cuerpo oscuro + contorno azul vibrante),
      # como paquete de datos: extrae solo la carpeta del tema deep blue del
      # tar.gz precompilado del release v1.3.0 (bibata-material-dark, ya trae
      # cursors/*.xcur + index.theme + symlinks, no se construye nada) y la
      # copia a $out/share/icons/Bibata-Material-Deep-Blue. Estándar Xcursor lo
      # recoge cualquier app. Se fuerza via home-manager pointerCursor
      # (theme-base.nix).
      bibataCursorOverlay = final: prev: {
        bibata-material-deep-blue = final.runCommand "bibata-material-deep-blue" {
          nativeBuildInputs = [ prev.gnutar ];
        } ''
          mkdir -p $out/share/icons
          tar xzf ${prev.fetchurl {
            url = "https://github.com/SakibShahariar/material-bibata-cursor/releases/download/v1.3.0/bibata-material-dark-v1.3.0.tar.gz";
            hash = "sha256-8M/aOIy+b819lQemyKIaAfYKjCgmDIO4WzLyB3G752s=";
          }} -C $out/share/icons bibata-material-dark-v1.3.0/Bibata-Material-Deep-Blue
          mv $out/share/icons/bibata-material-dark-v1.3.0/Bibata-Material-Deep-Blue \
             $out/share/icons/Bibata-Material-Deep-Blue
          rm -rf $out/share/icons/bibata-material-dark-v1.3.0
        '';
      };

      # Caelestia: la barra pinta UN icono de app por VENTANA en cada workspace
      # (Workspace.qml: `windows.slice(0, maxWindowIcons)`), asi que N terminales
      # en el mismo workspace muestran N veces el mismo icono. Wayle deduplicaba
      # por clase; aqui se reimplementa: agrupar por `class` de la ventana y
      # quedarse con una ventana por grupo antes del slice.
      # ponytail: parche de una expresion sobre el tarball del release
      # (nixpkgs 2.5.0, ultima release al 2026-11-27). Si upstream lo hace
      # nativo o cambia el QML, el substitute falla ruidosamente en el build ->
      # actualizar los parches. Cambio de comportamiento 100% visual; no toca
      # servicios ni datos.
      caelestiaDedupeOverlay = final: prev: let
        # Sonidos de notificacion normalizados y expandidos a 4.0 (FL/FR/RL/RR)
        # para que suenen en los cuatro canales del MixTrack (pc). En un sink
        # stereo (laptop) PipeWire los downmixea solo. `loudnorm` iguala el
        # volumen percibido de los dos mp3; el volumen del stream queda en 1.0
        # y el master del sistema sigue mandando (no se ignora).
        notificationSounds = prev.runCommand "caelestia-notification-sounds" {
          nativeBuildInputs = [ prev.ffmpeg ];
        } ''
          mkdir -p $out
          ffmpeg -y -v error -i ${./assets/sounds/low.mp3} \
            -af "loudnorm=I=-16:TP=-1.5:LRA=11,pan=quad|FL=c0|FR=c1|BL=c0|BR=c1" \
            -ar 48000 -c:a pcm_s16le $out/low.wav
          ffmpeg -y -v error -i ${./assets/sounds/high.mp3} \
            -af "loudnorm=I=-16:TP=-1.5:LRA=11,pan=quad|FL=c0|FR=c1|BL=c0|BR=c1" \
            -ar 48000 -c:a pcm_s16le $out/high.wav
        '';
      in {
        # Mismos WAV normalizados para los modulos (Ferdium/kitty via Caelestia y
        # el tono propio de OpenCode).
        caelestiaNotificationSounds = notificationSounds;

        caelestia-shell = prev.caelestia-shell.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace modules/bar/components/workspaces/Workspace.qml \
              --replace-fail \
            'readonly property list<HyprlandToplevel> toplevels: Hypr.toplevelsForWs(ws, GlobalConfig.bar.workspaces.ignoredTags)' \
            'readonly property list<HyprlandToplevel> toplevels: {
                        const seen = new Set();
                        return Hypr.toplevelsForWs(ws, GlobalConfig.bar.workspaces.ignoredTags).filter(w => {
                            const key = w.lastIpcObject.class;
                            if (seen.has(key))
                                return false;
                            seen.add(key);
                            return true;
                        });
                    }'

            # Workspaces: clickear el workspace activo abria el especial
            # generico "special" (vacio). Como SpecialWorkspaces lista todos
            # los special:* y en Hyprland Lua los especiales no tienen id, ese
            # especial vacio se pintaba como copia de communication (Ferdium
            # duplicado en la barra). El click en el activo no hace nada y
            # solo se listan especiales con ventanas.
            substituteInPlace modules/bar/components/workspaces/Workspaces.qml \
              --replace-fail \
            '                if (Hypr.activeWsId !== ws)
                    Hypr.focusWorkspace(ws);
                else
                    Hypr.toggleSpecial("special");' \
            '                if (Hypr.activeWsId !== ws)
                    Hypr.focusWorkspace(ws);'
            substituteInPlace modules/bar/components/workspaces/SpecialWorkspaces.qml \
              --replace-fail \
            'return Hypr.workspaces.values.filter(w => w.name.startsWith("special:") && (allMonitors || w.monitor === root.monitor)).map(w => w.id);' \
            'return Hypr.workspaces.values.filter(w => w.name.startsWith("special:") && w.lastIpcObject.windows > 0 && (allMonitors || w.monitor === root.monitor)).map(w => w.id);'

            # Islas #5050fa de Caelestia: todas las superficies con ese azul
            # (pills de la barra, search bar, cards del dashboard, sidebar,
            # notificaciones, popouts, botones/controles, file dialog, lock,
            # nexus...) salen de StyledRect/StyledClippingRect (o heredan de
            # ellos: ButtonBase, ItemList, etc.). Se les agrega un halo rojo
            # exterior con MultiEffect shadow (#ed1044) + un glow interior
            # sutil (borde rojo difuminado) como las ventanas de Hyprland. Se
            # apaga con Cyberpunk OFF (Colours.transparency.enabled).
            cat > components/StyledRect.qml <<'EOF'
import QtQuick
import QtQuick.Effects
import qs.services

Rectangle {
    id: root

    color: "transparent"

    property bool ledGlow: Math.abs(color.r - 0.3137255) < 0.004 && Math.abs(color.g - 0.3137255) < 0.004 && Math.abs(color.b - 0.9803922) < 0.004
    readonly property bool ledActive: ledGlow && Colours.transparency.enabled
    layer.enabled: ledActive
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#ed1044"
        shadowOpacity: 1.0
        shadowBlur: 1.0
        blurMax: 56
    }

    Rectangle {
        anchors.fill: parent
        visible: root.ledActive
        z: 100
        color: "transparent"
        radius: root.radius
        border.width: 4
        border.color: Qt.alpha("#ed1044", 0.9)
        opacity: 0.85
        layer.enabled: root.ledActive
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1.0
            blurMax: 24
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.ledActive
        z: 101
        color: "transparent"
        radius: root.radius
        border.width: 1
        border.color: "#FFB3C7"
    }

    Behavior on color {
        CAnim {}
    }
}
EOF
            cat > components/StyledClippingRect.qml <<'EOF'
import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import qs.services

ClippingRectangle {
    id: root

    color: "transparent"

    property bool ledGlow: Math.abs(color.r - 0.3137255) < 0.004 && Math.abs(color.g - 0.3137255) < 0.004 && Math.abs(color.b - 0.9803922) < 0.004
    readonly property bool ledActive: ledGlow && Colours.transparency.enabled
    layer.enabled: ledActive
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#ed1044"
        shadowOpacity: 1.0
        shadowBlur: 1.0
        blurMax: 56
    }

    Rectangle {
        anchors.fill: parent
        visible: root.ledActive
        z: 100
        color: "transparent"
        radius: root.radius
        border.width: 4
        border.color: Qt.alpha("#ed1044", 0.9)
        opacity: 0.85
        layer.enabled: root.ledActive
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1.0
            blurMax: 24
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.ledActive
        z: 101
        color: "transparent"
        radius: root.radius
        border.width: 1
        border.color: "#FFB3C7"
    }

    Behavior on color {
        CAnim {}
    }
}
EOF

            # Texto rojo en general (dashboard: hora, clima, calendario, media,
            # performance; lyrics; etc.): mismo efecto neon que el titulo de la
            # barra. Se detecta el rojo #ed1044 sin tocar la propiedad color
            # (evita romper bindings dinamicos como tabs o lyrics): el layer
            # sube el brillo para dejar nucleo claro tendiendo a rojo #FFE6EC,
            # con outline y shadow rojo #ed1044.
            cat > components/StyledText.qml <<'EOF'
import QtQuick
import QtQuick.Effects
import Caelestia.Config
import qs.services

Text {
    id: root

    property bool animate: false

    renderType: Text.NativeRendering
    textFormat: Text.PlainText
    color: Colours.palette.m3onSurface
    font: Tokens.font.body.small

    property bool neon: false

    readonly property bool neonRed: Math.abs(color.r - 0.9294118) < 0.004 && Math.abs(color.g - 0.0627451) < 0.004 && Math.abs(color.b - 0.2666667) < 0.004
    readonly property bool neonActive: (neon || neonRed) && Colours.transparency.enabled
    style: neonActive ? Text.Outline : Text.Normal
    styleColor: "#ed1044"
    layer.enabled: neonActive
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#ff3366"
        shadowOpacity: 1.0
        shadowBlur: 1.0
        blurMax: 48
    }

    Behavior on color {
        CAnim {}
    }

    Behavior on text {
        enabled: root.animate

        SequentialAnimation {
            Anim {
                target: root
                property: "opacity"
                to: 0
                type: Anim.FastEffects
            }
            PropertyAction {}
            Anim {
                target: root
                property: "opacity"
                to: 1
                type: Anim.DefaultEffects
            }
        }
    }
}
EOF

            # El glow de las pills se cortaba en rectangulo por el clip del
            # propio StyledClippingRect/StatusIcons y el clip de BarWrapper.
            # BarWrapper solo necesita clip durante la animacion de ocultar.
            substituteInPlace modules/bar/BarWrapper.qml \
              --replace-fail \
            '    clip: true
    visible: width > Config.border.thickness' \
            '    clip: width < contentWidth
    visible: width > Config.border.thickness'
            substituteInPlace modules/bar/components/StatusIcons.qml \
              --replace-fail \
            '    radius: Tokens.rounding.full

    clip: true
    implicitWidth' \
            '    radius: Tokens.rounding.full

    implicitWidth'
            substituteInPlace modules/bar/components/workspaces/Workspaces.qml \
              --replace-fail \
            'StyledClippingRect {
    id: root' \
            'StyledRect {
    id: root'

            # Dashboard: el viewport solo recorta mientras se desliza entre
            # tabs (ahi hace falta para que no se vean los paneles vecinos).
            # En reposo no recorta, asi el halo rojo de las cards no se corta.
            substituteInPlace modules/dashboard/Content.qml \
              --replace-fail \
            '    ClippingRectangle {
        id: viewWrapper

        anchors.top: tabs.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Tokens.padding.large

        radius: Tokens.rounding.large
        color: "transparent"' \
            '    Item {
        id: viewWrapper

        anchors.top: tabs.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Tokens.padding.large

        clip: view.moving || Math.abs(view.contentX - (view.currentItem?.x ?? 0)) > 0.5'

            # Texto rojo de la ventana activa (barra): glow LED rojo como las
            # islas, sin clip que lo corte. El layer va en el Item raiz (no en
            # el Title rotado) porque el layer.enabled sobre el texto rotado
            # recortaba la textura al ancho del item y cortaba el titulo.
            substituteInPlace modules/bar/components/ActiveWindow.qml \
              --replace-fail \
            'import QtQuick
import Caelestia.Config' \
            'import QtQuick
import QtQuick.Effects
import Caelestia.Config' \
              --replace-fail \
            '    clip: true
    implicitWidth: Math.max(icon.implicitWidth, current.implicitHeight)' \
            '    implicitWidth: Math.max(icon.implicitWidth, current.implicitHeight)' \
              --replace-fail \
            '    required property Brightness.Monitor monitor
    property color colour: Colours.palette.m3primary' \
            '    required property Brightness.Monitor monitor
    property color colour: Colours.palette.m3primary

    layer.enabled: Colours.transparency.enabled
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#ff3366"
        shadowOpacity: 1.0
        shadowBlur: 1.0
        blurMax: 48
    }' \
              --replace-fail \
            '    implicitWidth: Math.max(icon.implicitWidth, current.implicitHeight)
    implicitHeight: icon.implicitHeight + current.implicitWidth + current.anchors.topMargin' \
            '    implicitWidth: Math.max(icon.implicitWidth, current.implicitHeight) + 32
    implicitHeight: icon.implicitHeight + current.implicitWidth + current.anchors.topMargin + 24' \
              --replace-fail \
            '        font: metrics.font
        color: root.colour
        opacity: root.current === this ? 1 : 0' \
            '        font: metrics.font
        color: "#FFB3C7"
        style: Text.Outline
        styleColor: "#ed1044"
        opacity: root.current === this ? 1 : 0'

            # Letra actual en Media: su delegate ya trae un MultiEffect propio
            # (override), asi que se le agrega brightness/glow rojo neon igual
            # que StyledText.
            substituteInPlace modules/dashboard/media/LyricList.qml \
              --replace-fail \
            '            layer.enabled: effectScale > 0
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Colours.palette.m3primary
                shadowOpacity: 0.5 * lyric.effectScale
                shadowBlur: 0.6 * lyric.effectScale
                blur: 0.4 * lyric.effectScale
            }' \
            '            layer.enabled: effectScale > 0
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#ff3366"
                shadowOpacity: 1.0 * lyric.effectScale
                shadowBlur: 1.0 * lyric.effectScale
                blurMax: 48
            }'

            # Card de bateria (Performance): usar el mismo LED rojo que las
            # demas cards aunque su fondo no sea #5050fa.
            substituteInPlace modules/dashboard/performance/BatteryTank.qml \
              --replace-fail \
            '    color: Colours.palette.m3secondaryContainer
    radius: Tokens.rounding.large' \
            '    color: Colours.palette.m3secondaryContainer
    ledGlow: true
    radius: Tokens.rounding.large'

            # Sidebar / notificaciones: habia dos fondos apilados (el #5050fa
            # exterior y la card interna m3surfaceContainerLow). Se deja solo
            # el exterior #5050fa con su marco LED y la interna transparente.
            substituteInPlace modules/sidebar/Content.qml \
              --replace-fail \
            '            radius: Tokens.rounding.large
            color: Colours.tPalette.m3surfaceContainerLow' \
            '            radius: Tokens.rounding.large
            color: "transparent"'

            # Textos rojos de dashboard/media/performance: mismo neon exacto
            # que la barra (nucleo #FFB3C7 + Text.Outline #ed1044 + shadow
            # #ff3366). Se cambia el color solo en los StyledText rojos.
            substituteInPlace modules/dashboard/Tabs.qml \
              --replace-fail \
            '                text: tab.text
                color: tab.current ? Colours.palette.m3primary : Colours.palette.m3onSurfaceVariant' \
            '                text: tab.text
                color: tab.current ? "#FFB3C7" : Colours.palette.m3onSurfaceVariant
                neon: tab.current'
            substituteInPlace modules/dashboard/WeatherTab.qml \
              --replace-fail \
            '                    StyledText {
                        text: Weather.temp
                        font: Tokens.font.body.builders.large.size(28 * 2).weight(Font.Medium).build()
                        color: Colours.palette.m3primary
                    }' \
            '                    StyledText {
                        text: Weather.temp
                        font: Tokens.font.body.builders.large.size(28 * 2).weight(Font.Medium).build()
                        color: "#FFB3C7"
                        neon: true
                    }' \
              --replace-fail \
            '                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: forecastItem.index === 0 ? Tr.trCtx("Today", "forecast column") : new Date(forecastItem.modelData.date).toLocaleDateString(Qt.locale(), "ddd")
                            font: Tokens.font.body.builders.medium.weight(Font.DemiBold).build()
                            color: Colours.palette.m3primary
                        }' \
            '                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: forecastItem.index === 0 ? Tr.trCtx("Today", "forecast column") : new Date(forecastItem.modelData.date).toLocaleDateString(Qt.locale(), "ddd")
                            font: Tokens.font.body.builders.medium.weight(Font.DemiBold).build()
                            color: "#FFB3C7"
                            neon: true
                        }'
            substituteInPlace modules/dashboard/dash/Calendar.qml \
              --replace-fail \
            '                    text: grid.title
                    color: Colours.palette.m3primary
                    font: Tokens.font.title.builders.small.capitalisation(Font.Capitalize).build()' \
            '                    text: grid.title
                    color: "#FFB3C7"
                    neon: true
                    font: Tokens.font.title.builders.small.capitalisation(Font.Capitalize).build()'
            substituteInPlace modules/dashboard/dash/SmallWeather.qml \
              --replace-fail \
            '            text: Weather.temp
            color: Colours.palette.m3primary' \
            '            text: Weather.temp
            color: "#FFB3C7"
            neon: true'
            substituteInPlace modules/dashboard/dash/Media.qml \
              --replace-fail \
            '        text: (Players.active?.trackTitle ?? Tr.tr("No media")) || Tr.tr("Unknown title")
        color: Colours.palette.m3primary' \
            '        text: (Players.active?.trackTitle ?? Tr.tr("No media")) || Tr.tr("Unknown title")
        color: "#FFB3C7"
        neon: true'
            substituteInPlace modules/dashboard/dash/DateTime.qml \
              --replace-fail \
            '        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: "•••"
            color: Colours.palette.m3primary' \
            '        StyledText {
            Layout.alignment: Qt.AlignHCenter
            text: "•••"
            color: "#FFB3C7"
            neon: true' \
              --replace-fail \
            '            sourceComponent: StyledText {
                text: "•••"
                color: Colours.palette.m3primary' \
            '            sourceComponent: StyledText {
                text: "•••"
                color: "#FFB3C7"
                neon: true' \
              --replace-fail \
            '            sourceComponent: StyledText {
                text: Time.amPmStr
                color: Colours.palette.m3primary' \
            '            sourceComponent: StyledText {
                text: Time.amPmStr
                color: "#FFB3C7"
                neon: true'
            substituteInPlace modules/dashboard/media/LyricList.qml \
              --replace-fail \
            '            color: ListView.isCurrentItem ? Colours.palette.m3primary : mouse.containsMouse ? Colours.palette.m3onSurface : Colours.palette.m3outline' \
            '            color: ListView.isCurrentItem ? "#FFB3C7" : mouse.containsMouse ? Colours.palette.m3onSurface : Colours.palette.m3outline
            neon: ListView.isCurrentItem'
            substituteInPlace modules/dashboard/performance/HeroCard.qml \
              --replace-fail \
            '    color: Colours.tPalette.m3surfaceContainer
    radius: Tokens.rounding.extraLarge' \
            '    readonly property bool accentIsRed: Math.abs(root.accent.r - Colours.palette.m3primary.r) < 0.004 && Math.abs(root.accent.g - Colours.palette.m3primary.g) < 0.004 && Math.abs(root.accent.b - Colours.palette.m3primary.b) < 0.004

    color: Colours.tPalette.m3surfaceContainer
    radius: Tokens.rounding.extraLarge' \
              --replace-fail \
            '        StyledText {
            text: root.label
            font: Tokens.font.title.medium
            color: root.accent
        }' \
            '        StyledText {
            text: root.label
            font: Tokens.font.title.medium
            color: root.accentIsRed ? "#FFB3C7" : root.accent
            neon: root.accentIsRed
        }' \
              --replace-fail \
            '            text: isNaN(root.usage) ? "..." : Strings.percentOne(root.usage)
            color: root.accent' \
            '            text: isNaN(root.usage) ? "..." : Strings.percentOne(root.usage)
            color: root.accentIsRed ? "#FFB3C7" : root.accent
            neon: root.accentIsRed'
            substituteInPlace modules/dashboard/performance/BatteryTank.qml \
              --replace-fail \
            '        readonly property bool charging: [UPowerDeviceState.Charging, UPowerDeviceState.FullyCharged, UPowerDeviceState.PendingCharge].includes(UPower.displayDevice.state)' \
            '        readonly property bool charging: [UPowerDeviceState.Charging, UPowerDeviceState.FullyCharged, UPowerDeviceState.PendingCharge].includes(UPower.displayDevice.state)
        readonly property bool accentIsRed: Math.abs(contents.accentColour.r - Colours.palette.m3primary.r) < 0.004 && Math.abs(contents.accentColour.g - Colours.palette.m3primary.g) < 0.004 && Math.abs(contents.accentColour.b - Colours.palette.m3primary.b) < 0.004'

            # Figuritas indicadoras de workspace: de blanco a #ABF4FF.
            substituteInPlace modules/bar/components/workspaces/Workspace.qml \
              --replace-fail \
            '        if (focused || isOccupied || Config.bar.workspaces.occupiedBg)
            return Colours.palette.m3onSurface;' \
            '        if (focused || isOccupied || Config.bar.workspaces.occupiedBg)
            return "#ABF4FF";'

            # LED rojo tambien en los sliders OSD de volumen/brillo y en los
            # botones del menu de sesion (logout/shutdown/reboot).
            substituteInPlace components/controls/FilledSlider.qml \
              --replace-fail \
            '    background: StyledRect {
        color: Colours.layer(Colours.palette.m3surfaceContainer, 2)' \
            '    background: StyledRect {
        ledGlow: true
        color: Colours.layer(Colours.palette.m3surfaceContainer, 2)'
            substituteInPlace modules/session/Content.qml \
              --replace-fail \
            '        inactiveColour: activeFocus ? Colours.palette.m3secondaryContainer : Colours.tPalette.m3surfaceContainer' \
            '        ledGlow: true
        inactiveColour: activeFocus ? Colours.palette.m3secondaryContainer : Colours.tPalette.m3surfaceContainer'

            # Barra de estado: el indicador de Bluetooth ya cuenta la historia
            # (habilitado/conectado) y su popout lista los dispositivos. El
            # Repeater de BluetoothStatus pintaba un icono extra por cada mouse
            # o teclado conectado y llenaba la barra al pedo.
            substituteInPlace modules/bar/components/status/BluetoothStatus.qml \
              --replace-fail \
            'values: Bluetooth.devices.values.filter(d => d.state !== BluetoothDeviceState.Disconnected)' \
            'values: []'

            # Brillo por DDC/CI: upstream usa un Timer de 500 ms que, mientras
            # corre, encola el valor pero no actualiza brightness. Con la perilla
            # (SUPER+volumen) eso descarta ~9 de cada 10 eventos y repite el
            # mismo siguiente paso: medido 62 vueltas -> 8 writes, 3.35 s.
            # Ademas cada ddcutil tarda ~150 ms. Reemplazo: el valor de
            # software avanza con cada evento y un Process serializado aplica
            # solo el ultimo objetivo cuando termina el write anterior, sin
            # Timer fijo ni cola que envejece.
            substituteInPlace services/Brightness.qml \
              --replace-fail \
            '        property real brightness
        property real queuedBrightness: NaN

        readonly property Process initProc: Process {
            stdout: StdioCollector {
                onStreamFinished: {
                    if (monitor.isAppleDisplay) {
                        const val = parseInt(text.trim());
                        monitor.brightness = val / 101;
                    } else {
                        const [, , , cur, max] = text.split(" ");
                        monitor.brightness = parseInt(cur) / parseInt(max);
                    }
                }
            }
        }

        readonly property Timer timer: Timer {
            interval: 500
            onTriggered: {
                if (!isNaN(monitor.queuedBrightness)) {
                    monitor.setBrightness(monitor.queuedBrightness);
                    monitor.queuedBrightness = NaN;
                }
            }
        }

        function setBrightness(value: real): void {
            value = Math.max(0, Math.min(1, value));
            const rounded = Math.round(value * 100);
            if (Math.round(brightness * 100) === rounded)
                return;

            if (isDdc && timer.running) {
                queuedBrightness = value;
                return;
            }

            brightness = value;

            if (isAppleDisplay)
                Quickshell.execDetached(["asdbctl", "set", rounded]);
            else if (isDdc)
                Quickshell.execDetached(["ddcutil", "-b", busNum, "setvcp", "10", rounded]);
            else
                Quickshell.execDetached(["brightnessctl", "s", `''${rounded}%`]);

            if (isDdc)
                timer.restart();
        }' \
            '        property real brightness
        property real targetBrightness: NaN
        property bool applying: false
        property int appliedRounded: -1

        readonly property Process initProc: Process {
            stdout: StdioCollector {
                onStreamFinished: {
                    if (monitor.isAppleDisplay) {
                        const val = parseInt(text.trim());
                        monitor.brightness = val / 101;
                    } else {
                        const [, , , cur, max] = text.split(" ");
                        monitor.brightness = parseInt(cur) / parseInt(max);
                    }
                }
            }
        }

        // Worker serializado: mientras un write esta en curso los eventos
        // nuevos solo actualizan targetBrightness; al terminar se aplica el
        // ultimo objetivo. El OSD avanza con cada evento de la perilla.
        readonly property Process applyProc: Process {
            onExited: { // qmllint disable signal-handler-parameters
                monitor.applying = false;
                if (isNaN(monitor.targetBrightness))
                    return;
                const next = monitor.targetBrightness;
                monitor.targetBrightness = NaN;
                const rounded = Math.round(next * 100);
                if (rounded === monitor.appliedRounded)
                    return;
                monitor.applyToHardware(next, rounded);
            }
        }

        function applyToHardware(value: real, rounded: int): void {
            monitor.applying = true;
            monitor.appliedRounded = rounded;
            if (isAppleDisplay)
                applyProc.command = ["asdbctl", "set", rounded];
            else if (isDdc)
                applyProc.command = ["ddcutil", "-b", busNum, "setvcp", "10", rounded];
            else
                applyProc.command = ["brightnessctl", "s", `''${rounded}%`];
            applyProc.running = true;
        }

        function setBrightness(value: real): void {
            value = Math.max(0, Math.min(1, value));
            const rounded = Math.round(value * 100);
            if (Math.round(brightness * 100) === rounded)
                return;

            brightness = value;

            if (applying) {
                targetBrightness = value;
                return;
            }

            applyToHardware(value, rounded);
        }'

            # Notificaciones nativas (caps/num lock incluidos, son toasts): anclar
            # los toasts arriba-derecha, bajo las notificaciones, y darles el mismo
            # fondo que notifications/Notification.qml.
            substituteInPlace modules/drawers/Panels.qml \
              --replace-fail \
            'anchors.bottom: sidebar.visible ? parent.bottom : utilities.top' \
            'anchors.top: notifications.bottom' \
              --replace-fail \
            'anchors.right: sidebar.left' \
            'anchors.right: parent.right'
            substituteInPlace modules/utilities/toasts/ToastItem.qml \
              --replace-fail \
            'return Colours.palette.m3surface;' \
            'return Colours.tPalette.m3surfaceContainer;'

            # Todo toast interno de Caelestia (Toaster, QML o C++: game mode,
            # bateria, audio, VPN, ...) se espeja en Notifs.qml y se cierra el
            # Toast original. El stack flotante Toasts.Toasts queda vacio para
            # que nunca se pinte una tarjeta fuera del marco de Caelestia.
            substituteInPlace modules/drawers/Panels.qml \
              --replace-fail \
            '    Toasts.Toasts {
        id: toasts

        anchors.top: notifications.bottom
        anchors.right: parent.right
        anchors.margins: Tokens.padding.medium
    }' \
            '    Item {
        id: toasts

        visible: false
    }'

            # Todas las notificaciones internas pasan por el mismo renderer que
            # las externas: al aparecer un Toast de Toaster se crea un NotifData
            # equivalente (frame de Notification.qml, historial, DND y
            # fullscreen) y se cierra el Toast original.
            substituteInPlace services/Notifs.qml \
              --replace-fail \
            '    FileView {
        id: storage' \
            '    property bool mirroringToasts: false

    function mirrorToasts(): void {
        if (root.mirroringToasts)
            return;
        root.mirroringToasts = true;
        const pending = [];
        for (const toast of Toaster.toasts) {
            if (!toast.closed)
                pending.push(toast);
        }
        for (const toast of pending) {
            const urgent = toast.type === Toast.Warning || toast.type === Toast.Error;
            const comp = notifComp.createObject(root, {
                popup: root.shouldShowPopup(),
                summary: toast.title,
                body: toast.message,
                appName: "Caelestia",
                appIcon: "",
                image: "",
                urgency: urgent ? NotificationUrgency.Critical : NotificationUrgency.Normal,
                expireTimeout: toast.timeout,
                hints: ({}),
                actions: []
            });
            root.list = [comp, ...root.list];
            toast.close();
        }
        root.mirroringToasts = false;
    }

    Connections {
        target: Toaster

        function onToastsChanged(): void {
            root.mirrorToasts();
        }
    }

    Component.onCompleted: root.mirrorToasts()

    FileView {
        id: storage'

            # Sonido de notificaciones: Caelestia no reproduce nada al recibir
            # una notificacion externa (WhatsApp, correo, kitty...). El tono va
            # por app, no por urgencia: kitty (y OpenCode, que llega por OSC 99
            # a traves de kitty), Hyprshot, caelestia-cli, caelestia-shell y
            # notify-send -> low.wav; el resto (Ferdium, KDE Connect,
            # present, hyprland, ...) -> high.wav. Los WAV ya vienen normalizados
            # y en 4.0 (FL/FR/RL/RR). Volumen del stream 1.0: el master del sink
            # sigue aplicandose (no se ignora). DND sigue silenciando todo.
            substituteInPlace services/Notifs.qml \
              --replace-fail \
            '        onNotification: notif => {
            notif.tracked = true;' \
            '        onNotification: notif => {
            // OpenCode/kitty puede entregar el mismo "Session done" dos veces
            // (~1 ms de diferencia): ignorar el duplicado antes de sonar y
            // agregarlo a la lista.
            const dup = root.list.some(n => !n.closed && n.appName === notif.appName && n.summary === notif.summary && n.body === notif.body && Date.now() - n.time.getTime() < 1500);
            if (dup) {
                notif.dismiss();
                return;
            }
            notif.tracked = true;
            if (!props.dnd) {
                const app = (notif.appName ?? "").toLowerCase();
                const low = app.includes("kitty") || app.includes("opencode") || app.includes("hyprshot") || app.includes("caelestia-cli") || app.includes("caelestia-shell") || app.includes("notify-send");
                const sound = low ? "${notificationSounds}/low.wav" : "${notificationSounds}/high.wav";
                Quickshell.execDetached(["${prev.pipewire}/bin/pw-play", "--channel-map", "FL,FR,RL,RR", "--volume", "1.0", sound]);
            }'

            # Game mode agresivo: ademas de apagar animaciones/blur/gaps/sombras
            # en Hyprland, ejecuta el script que cierra ordenadamente las apps
            # de trabajo y pausa el wallpaper para liberar RAM/VRAM.
            substituteInPlace services/GameMode.qml \
              --replace-fail \
            '        if (enabled) {
            setDynamicConfs();' \
            '        if (enabled) {
            Quickshell.execDetached(["/home/yovick/.config/hypr/scripts/game-mode.sh", "on"]);
            setDynamicConfs();' \
              --replace-fail \
            '        } else {
            Hypr.extras.message("reload");' \
            '        } else {
            Quickshell.execDetached(["/home/yovick/.config/hypr/scripts/game-mode.sh", "off"]);
            Hypr.extras.message("reload");'

            # Toasts internos de bateria con sonido: avisos de nivel bajo,
            # hibernacion inminente y cargador conectado/desconectado. El resto
            # de toasts internos de Caelestia (DND, game mode, layout, caps/num,
            # cambio de audio, VPN, now playing, ...) sigue en silencio.
            substituteInPlace modules/BatteryMonitor.qml \
              --replace-fail \
            'import Caelestia.Services' \
            'import Caelestia.Services
import qs.services' \
              --replace-fail \
            '    property real lastPercentage: 100' \
            '    property real lastPercentage: 100

    function playSound(file: string): void {
        if (Notifs.dnd)
            return;
        Quickshell.execDetached(["${prev.pipewire}/bin/pw-play", "--channel-map", "FL,FR,RL,RR", "--volume", "1.0", "${notificationSounds}/" + file]);
    }' \
              --replace-fail \
            'Toaster.toast(Tr.trMarked(level.title ?? Tr.tr("Battery warning"))' \
            'root.playSound("high.wav"); Toaster.toast(Tr.trMarked(level.title ?? Tr.tr("Battery warning"))' \
              --replace-fail \
            'Toaster.toast(Tr.tr("Hibernating in 5 seconds")' \
            'root.playSound("high.wav"); Toaster.toast(Tr.tr("Hibernating in 5 seconds")' \
              --replace-fail \
            'Toaster.toast(Tr.tr("Charger unplugged")' \
            'root.playSound("low.wav"); Toaster.toast(Tr.tr("Charger unplugged")' \
              --replace-fail \
            'Toaster.toast(Tr.tr("Charger plugged in")' \
            'root.playSound("low.wav"); Toaster.toast(Tr.tr("Charger plugged in")'

            # Notificaciones con el mismo lenguaje visual que los toasts de
            # Caelestia (borde + Elevation). NO se tocan los margins del
            # ClippingWrapperRectangle: el calculo de implicitHeight de
            # Content.qml no los contempla y la tarjeta quedaba cortada por
            # abajo (visto 2026-12-10).
            substituteInPlace modules/notifications/Notification.qml \
              --replace-fail \
            '    color: root.modelData.urgency === NotificationUrgency.Critical ? Colours.palette.m3secondaryContainer : Colours.tPalette.m3surfaceContainer
    radius: Tokens.rounding.large' \
            '    color: root.modelData.urgency === NotificationUrgency.Critical ? Colours.palette.m3secondaryContainer : Colours.tPalette.m3surfaceContainer
    radius: Tokens.rounding.large
    border.width: 1
    border.color: Qt.alpha(Colours.palette.m3outlineVariant, 0.3)

    Elevation {
        anchors.fill: parent
        radius: parent.radius
        opacity: parent.opacity
        z: -1
        level: 3
    }'

            # Dashboard por atajo: si se abre con el puntero sobre la banda
            # superior, `onDashboardChanged` no activaba el modo atajo y el
            # primer movimiento del mouse lo cerraba (habia que pulsar dos
            # veces). Con showOnHover=false el panel abierto por atajo debe
            # quedarse hasta que lo cierren, este donde este el puntero.
            substituteInPlace modules/drawers/Interactions.qml \
              --replace-fail \
            '                const inDashboardArea = root.inTopPanel(root.panels.dashboard, root.mouseX, root.mouseY);
                if (!inDashboardArea) {
                    root.dashboardShortcutActive = true;
                }' \
            '                const inDashboardArea = root.inTopPanel(root.panels.dashboard, root.mouseX, root.mouseY);
                if (!Config.dashboard.showOnHover || !inDashboardArea) {
                    root.dashboardShortcutActive = true;
                }'

            # Utilidades (SUPER+CTRL+U): el panel de la esquina inferior
            # derecha NO tiene flag `showOnHover` (caelestia-config solo expone
            # enabled/maxToasts/cards/toasts), asi que salia solo con pasar el
            # mouse por la esquina. Se corta el revelado por hover aca; el atajo
            # sigue funcionando porque al abrirlo `utilitiesShortcutActive`
            # queda en true y el panel se mantiene hasta cerrarlo o tocar fuera.
            substituteInPlace modules/drawers/Interactions.qml \
              --replace-fail \
            'const showUtilities = inBottomPanel(panels.utilities, x, y, true);' \
            'const showUtilities = pressed && inBottomPanel(panels.utilities, x, y, true); // sin hover; drag/touch'

            # Iconos reales de apps: reemplazar el MaterialIcon de categoria por
            # el Image del icono declarado en el .desktop de la ventana.
            # (indentacion via $ind: el multilinea literal se dedenta en Nix y no
            # matchea la sangria real de Workspace.qml en 2.5.0)
            ind='                '
            substituteInPlace modules/bar/components/workspaces/Workspace.qml \
              --replace-fail \
            "''${ind}delegate: MaterialIcon {
''${ind}    id: win

''${ind}    required property var modelData
''${ind}    required property int index // Needed, LazyListView will fail to set it if it doesn't exist

''${ind}    grade: 0
''${ind}    horizontalAlignment: Text.AlignHCenter
''${ind}    text: Icons.getAppCategoryIcon(modelData.lastIpcObject.class, \"terminal\")
''${ind}    color: root.onOtherMonitor ? root.offMonitorColour : Colours.palette.m3onSurfaceVariant" \
            "''${ind}delegate: Image {
''${ind}    id: win

''${ind}    required property var modelData
''${ind}    required property int index
''${ind}    fillMode: Image.PreserveAspectFit
''${ind}    horizontalAlignment: Image.AlignHCenter
''${ind}    source: Icons.getAppIcon(modelData.lastIpcObject.class, \"\")
''${ind}    sourceSize: Qt.size(Math.round(Tokens.font.icon.small.pointSize * 1.33), Math.round(Tokens.font.icon.small.pointSize * 1.33))"

            # Icono del workspace activo: el Colouriser recoloreaba todo el
            # contenido del mask a m3onPrimary y aplanaba los iconos reales a un
            # solo color. Se desactiva el recoloreo conservando el redibujado.
            substituteInPlace modules/bar/components/workspaces/ActiveIndicator.qml \
              --replace-fail \
            '        colorizationColor: Colours.palette.m3onPrimary' \
            '        colorizationColor: Colours.palette.m3onPrimary
                    colorization: 0
                    brightness: 0'

            # Bounce del indicador de ventanas al enfocar el workspace (port del
            # workspace-bounce de Wayle): escala con overshoot ~1.25 y vuelve.
            substituteInPlace modules/bar/components/workspaces/Workspace.qml \
              --replace-fail \
            'Behavior on LazyListView.visibleHeight {
        Anim {}
    }' \
            'Connections {
                    target: root

                    function onFocusedChanged(): void {
                        if (root.focused)
                            bounce.restart();
                    }
                }

                SequentialAnimation {
                    id: bounce

                    NumberAnimation {
                        target: windows
                        property: "scale"
                        to: 1.25
                        duration: 120
                        easing: Easing.OutQuad
                    }

                    NumberAnimation {
                        target: windows
                        property: "scale"
                        to: 1
                        duration: 260
                        easing: Easing.OutBack
                    }
                }

                Behavior on LazyListView.visibleHeight {
        Anim {}
    }'

            # UPS/nobreak: Quickshell define isLaptopBattery=false para
            # Type=Ups (C++ compilado), asi que el tank/icono de bateria nunca
            # sale con el CPS LX1100G3. Tratar `Ups` como bateria en el QML.
            substituteInPlace modules/dashboard/Performance.qml \
              --replace-fail \
            '!(UPower.displayDevice.isLaptopBattery && Config.dashboard.performance.showBattery)' \
            '!((UPower.displayDevice.isLaptopBattery || UPower.displayDevice.type === UPowerDeviceType.Ups) && Config.dashboard.performance.showBattery)' \
              --replace-fail \
            'active: UPower.displayDevice.isLaptopBattery && Config.dashboard.performance.showBattery' \
            'active: (UPower.displayDevice.isLaptopBattery || UPower.displayDevice.type === UPowerDeviceType.Ups) && Config.dashboard.performance.showBattery'
            substituteInPlace modules/bar/components/status/BatteryStatus.qml \
              --replace-fail \
            'if (!UPower.displayDevice.isLaptopBattery) {' \
            'if (!(UPower.displayDevice.isLaptopBattery || UPower.displayDevice.type === UPowerDeviceType.Ups)) {'
            substituteInPlace modules/bar/popouts/Battery.qml \
              --replace-fail \
            'text: UPower.displayDevice.isLaptopBattery ? Tr.trCtx("Remaining:' \
            'text: (UPower.displayDevice.isLaptopBattery || UPower.displayDevice.type === UPowerDeviceType.Ups) ? Tr.trCtx("Remaining:' \
              --replace-fail \
            'if (!dev.isLaptopBattery)' \
            'if (!(dev.isLaptopBattery || dev.type === UPowerDeviceType.Ups))'
            substituteInPlace modules/lock/Fetch.qml \
              --replace-fail \
            'const hasBatt = UPower.displayDevice.isLaptopBattery;' \
            'const hasBatt = UPower.displayDevice.isLaptopBattery || UPower.displayDevice.type === UPowerDeviceType.Ups;'

            # Indicador de layout estilo GNOME: codigo corto (ES/EN) en vez de
            # "latam"/"us", y una talla menor para que la barra no engorde.
            substituteInPlace modules/bar/components/StatusIcons.qml \
              --replace-fail \
            'text: Hypr.kbLayout' \
            'text: ({ latam: "ES", es: "ES", us: "EN", gb: "EN", fr: "FR", de: "DE", br: "PT", pt: "PT", it: "IT" })[Hypr.kbLayout] ?? Hypr.kbLayout.slice(0, 2).toUpperCase()' \
              --replace-fail \
            'font: Tokens.font.mono.medium' \
            'font: Tokens.font.mono.small'

            # Watts reales de la bateria/UPS (changeRate = EnergyRate; positivo
            # cargando, negativo descargando). Solo visible si el dato existe.
            ind='            '
            substituteInPlace modules/dashboard/performance/BatteryTank.qml \
              --replace-fail \
            "''${ind}StyledText {
''${ind}    text: Strings.percentOne(UPower.displayDevice.percentage)
''${ind}    color: contents.accentColour
''${ind}    font: Tokens.font.headline.medium
''${ind}}" \
            "''${ind}StyledText {
''${ind}    visible: Math.abs(UPower.displayDevice.changeRate) > 0.05
''${ind}    text: Math.abs(UPower.displayDevice.changeRate).toFixed(1) + \" W\"
''${ind}    color: contents.subTextColour
''${ind}    font: Tokens.font.body.small
''${ind}}

''${ind}StyledText {
''${ind}    text: Strings.percentOne(UPower.displayDevice.percentage)
''${ind}    color: contents.accentIsRed ? \"#FFB3C7\" : contents.accentColour
''${ind}    neon: contents.accentIsRed
''${ind}    font: Tokens.font.headline.medium
''${ind}}"

            # Huella: el lock solo chequeaba disponibilidad UNA vez al bloquear.
            # Como cada `fprintd-list` resetea el USB del sensor (y el pam_fprintd
            # de despues abre mientras reenumera), si esa unica vez cae en el
            # reset el lock se queda sin huella toda la sesion. Ahora, si el
            # chequeo falla estando bloqueado, reintenta cada 3 s (20 intentos =
            # 60 s) igual que tras onResumed; el timer para al arrancar el pam.
            ind='        '
            indx='    '
            substituteInPlace modules/lock/Pam.qml \
              --replace-fail \
            "''${ind}function onResumed(): void {
''${ind}    if (howdy.canAttempt && !howdy.active && GlobalConfig.lock.triggerHowdyOnWake)
''${ind}        howdy.start();
''${ind}}

''${ind}target: SessionManager
''${indx}}" \
            "''${ind}function onResumed(): void {
''${ind}    if (howdy.canAttempt && !howdy.active && GlobalConfig.lock.triggerHowdyOnWake)
''${ind}        howdy.start();
''${ind}    fprint.reset();
''${ind}    fprint.available = false;
''${ind}    resumeFprint.attempts = 0;
''${ind}    resumeFprint.start();
''${ind}}

''${ind}target: SessionManager
''${indx}}

''${indx}Timer {
''${ind}    id: resumeFprint

''${ind}    property int attempts: 0

''${ind}    interval: 3000
''${ind}    repeat: true
''${ind}    onTriggered: {
''${ind}        attempts++;
''${ind}        if (!root.lock.secure || fprint.active || fprint.available || attempts > 20)
''${ind}            stop();
''${ind}        else
''${ind}            fprint.checkAvailable();
''${ind}    }
''${indx}}" \
              --replace-fail \
            '        onAvailProcExited: root.restartFprint()' \
            '        onAvailProcExited: {
                        root.restartFprint();
                        if (!available && root.lock.secure && !resumeFprint.running) {
                            resumeFprint.attempts = 0;
                            resumeFprint.start();
                        }
                    }'

            # Lock: no capturar una pantalla que Quickshell ya marco como no
            # respaldada por un wl_output (monitor apagado/desconectado). Sin
            # este guard, el ScreencopyView del fondo pide captura de una
            # "pantalla fantasma" y el shell puede morir con "Could not create
            # EGL surface"; Hyprland queda en la pantalla "lockdead" con la
            # sesion bloqueada. `live: false` (PR #1238) convierte el fondo en
            # una foto: no retiene el output cuando el monitor se apaga.
            # El nombre vacio es la senal del QScreen placeholder; el chequeo
            # contra Quickshell.screens no alcanza porque el placeholder esta
            # en esa lista (verificado 2026-11-04).
            substituteInPlace modules/lock/LockSurface.qml \
              --replace-fail \
            'captureSource: root.screen' \
            "captureSource: root.screen?.name ? root.screen : null${"\n"}            live: false"

            # Menú de sesión sin Hibernate: no hay swap en disco (solo zram),
            # así que el botón no puede funcionar. Se quita el bloque y se
            # recablea el foco de shutdown/reboot.
            ind='    '
            substituteInPlace modules/session/Content.qml \
              --replace-fail \
            "''${ind}SessionButton {
''${ind}    id: hibernate

''${ind}    icon: Config.session.icons.hibernate
''${ind}    command: Config.session.commands.hibernate

''${ind}    KeyNavigation.up: shutdown
''${ind}    KeyNavigation.down: reboot
''${ind}}" \
            ""
            substituteInPlace modules/session/Content.qml \
              --replace-fail \
            '        KeyNavigation.down: hibernate' \
            '        KeyNavigation.down: reboot' \
              --replace-fail \
            '        KeyNavigation.up: hibernate' \
            '        KeyNavigation.up: shutdown'

            # Pills de Caelestia (busqueda del launcher y barra): el tinte del
            # wallpaper cambia el color en cada arranque aunque el raw sea el
            # mismo. El dueno las quiere exactas: #5050fa fijo, sin tinte.
            substituteInPlace components/controls/SearchBar.qml \
              --replace-fail \
            'color: Colours.tPalette.m3surfaceContainer' \
            'color: "#5050fa"'
            substituteInPlace modules/bar/components/workspaces/Workspaces.qml \
              --replace-fail \
            'color: Colours.tPalette.m3surfaceContainer' \
            'color: "#5050fa"'
            substituteInPlace modules/bar/components/StatusIcons.qml \
              --replace-fail \
            'color: Colours.tPalette.m3surfaceContainer' \
            'color: "#5050fa"'
            substituteInPlace modules/bar/components/StatusIcons.qml \
              --replace-fail \
            'property color colour: Colours.palette.m3secondary' \
            'property color colour: "#ABF4FF"'
            substituteInPlace modules/bar/components/Clock.qml \
              --replace-fail \
            'color: Qt.alpha(Colours.tPalette.m3surfaceContainer, Config.bar.clock.background ? Colours.tPalette.m3surfaceContainer.a : 0)' \
            'color: Config.bar.clock.background ? "#5050fa" : "transparent"'
            substituteInPlace modules/bar/components/Tray.qml \
              --replace-fail \
            'color: Qt.alpha(Colours.tPalette.m3surfaceContainer, (Config.bar.tray.background && items.count > 0) ? Colours.tPalette.m3surfaceContainer.a : 0)' \
            'color: (Config.bar.tray.background && items.count > 0) ? "#5050fa" : "transparent"'

            # Todos los paneles de Caelestia (popouts, notificaciones, file
            # dialog, dashboard, sidebar, utilities) que usaban el token
            # tintado van a #5050fa literal: el dueno quiere el mismo color en
            # TODOS los paneles, sin que el wallpaper lo mueva.
            for f in $(grep -rl 'Colours\.tPalette\.m3surfaceContainer' modules components); do
              sed -i -E 's/Colours\.tPalette\.m3surfaceContainer([^A-Za-z.]|$)/"#5050fa"\1/g' "$f"
            done

            # Notificaciones del sidebar: cada grupo era #5050fa+7 (invisible
            # sobre el fondo). Tarjeta oscura con borde sutil y mas aire entre
            # grupos para que se vea donde empieza y termina cada uno.
            substituteInPlace modules/sidebar/NotifGroup.qml \
              --replace-fail \
            'color: Colours.layer(Colours.palette.m3surfaceContainer, 2)' \
            'color: "transparent"'
            substituteInPlace modules/sidebar/NotifDockList.qml \
              --replace-fail \
            'spacing: Tokens.spacing.small' \
            'spacing: Tokens.spacing.medium'

            # Paneles de Caelestia: el blob usa `surface` (el marco #8FA6C8).
            # La tarjeta interna del sidebar va #5050fa, como el resto de
            # paneles/pills; el texto blanco se lee sobre ese azul.
            cind='    '
            substituteInPlace modules/sidebar/Content.qml \
              --replace-fail \
            "''${cind}ColumnLayout {" \
            "''${cind}StyledRect {
''${cind}    anchors.fill: parent
''${cind}    z: -1
''${cind}    radius: Tokens.rounding.large
''${cind}    color: \"#5050fa\"
''${cind}}

''${cind}ColumnLayout {"

            # PAM con confdir propio (assets/pam.d): al no haber un `other` ahi,
            # libpam loguea "_pam_init_handlers: no default config other" en cada
            # contexto (ruido en el journal). Se agrega un fallback que deniega;
            # los servicios reales (passwd/fprint/howdy) tienen su archivo propio.
            printf '#%%PAM-1.0\nauth required pam_deny.so\naccount required pam_deny.so\n' \
              > assets/pam.d/other
          '';
        });
      };

      # Caelestia: el CLI solo lista los esquemas que viven dentro de su propio
      # paquete (`scheme_data_dir` read-only en el store), no existe carpeta de
      # esquemas de usuario. Se inyecta `cyberpunk` (paleta de Wayle) con
      # postInstall para que `caelestia scheme set -n cyberpunk` funcione.
      caelestiaCyberpunkSchemeOverlay = final: prev: {
        caelestia-cli = prev.caelestia-cli.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            # Grabar desde Caelestia/Quickshell: gpu-screen-recorder heredaba
            # stdin/stdout/stderr del proceso `caelestia record` lanzado por el
            # Process de Quickshell; al salir el CLI se cerraba el pipe y el
            # recorder moria por SIGPIPE dejando un mp4 de 88 bytes (sin
            # frames, invisible para el panel). Se desacoplan las stdio y se
            # mata por PID exacto en stop/pause (pkill -f tambien podia matar
            # otro proceso cuya cmdline contuviera el nombre).
            rec=$(echo $out/lib/python*/site-packages/caelestia/subcommands/record.py)
            substituteInPlace "$rec" \
              --replace-fail \
            '            subprocess.run(["pkill", "-USR2", "-f", RECORDER], stdout=subprocess.DEVNULL)' \
            '            for pid in subprocess.run(["pidof", RECORDER], capture_output=True, text=True).stdout.split(): subprocess.run(["kill", "-USR2", pid])' \
              --replace-fail \
            '        proc = subprocess.Popen([RECORDER, *args, "-o", str(recording_path)], start_new_session=True)' \
            '        proc = subprocess.Popen([RECORDER, *args, "-o", str(recording_path)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)' \
              --replace-fail \
            '        subprocess.run(["pkill", "-f", RECORDER], stdout=subprocess.DEVNULL)' \
            '        for pid in subprocess.run(["pidof", RECORDER], capture_output=True, text=True).stdout.split(): subprocess.run(["kill", "-TERM", pid])' \
              --replace-fail \
            '            "--action=watch=Watch",' \
            '            "-t", "5000", "--action=watch=Watch",' \
              --replace-fail \
            'args += [focused_monitor["name"], "-f", str(round(focused_monitor["refreshRate"]))]' \
            'args += [focused_monitor["name"], "-f", str(min(30, max(1, round(focused_monitor["refreshRate"]))))]' \
              --replace-fail \
            'args += ["-f", str(max_rr)]' \
            'args += ["-f", str(min(30, max_rr) if max_rr else 30)]'

            scheme_dir=$(echo $out/lib/python*/site-packages/caelestia/data/schemes)
            mkdir -p $scheme_dir/cyberpunk/default
            cat > $scheme_dir/cyberpunk/default/dark.txt <<'SCHEME'
            primary_paletteKeyColor ed1044
            secondary_paletteKeyColor 00aaff
            tertiary_paletteKeyColor 00ff88
            neutral_paletteKeyColor 141428
            neutral_variant_paletteKeyColor 1e1e3a
            background 0a0a12
            onBackground d4d4f0
            surface 8fa6c8
            surfaceDim 0a0a12
            surfaceBright 2a2a44
            surfaceContainerLowest 14143a
            surfaceContainerLow 1a1a44
            surfaceContainer 1a1a44
            surfaceContainerHigh 222259
            surfaceContainerHighest 28286a
            onSurface ffffff
            surfaceVariant 222259
            onSurfaceVariant e8eeff
            inverseSurface d4d4f0
            inverseOnSurface 141428
            outline a9b8d8
            outlineVariant a9b8d8
            shadow 000000
            scrim 000000
            surfaceTint ed1044
            primary ed1044
            onPrimary ffffff
            primaryContainer 222259
            onPrimaryContainer ffb3c9
            inversePrimary ed1044
            secondary 00aaff
            onSecondary 001a2e
            secondaryContainer 0d2b44
            onSecondaryContainer b3e0ff
            tertiary abf4ff
            onTertiary 002e18
            tertiaryContainer 0d4430
            onTertiaryContainer b3ffd6
            error ff0040
            onError ffffff
            errorContainer 44001a
            onErrorContainer ffb3c4
            primaryFixed ffb3c9
            primaryFixedDim ed1044
            onPrimaryFixed 3a0018
            onPrimaryFixedVariant 90083a
            secondaryFixed b3e0ff
            secondaryFixedDim 00aaff
            onSecondaryFixed 001a2e
            onSecondaryFixedVariant 005a8a
            tertiaryFixed b3ffd6
            tertiaryFixedDim 00ff88
            onTertiaryFixed 002e18
            onTertiaryFixedVariant 00663a
            term0 0a0a12
            term1 ff0040
            term2 00ff88
            term3 ffcc00
            term4 8888aa
            term5 ed1044
            term6 00aaff
            term7 d4d4f0
            term8 555577
            term9 ff4d80
            term10 66ffb0
            term11 ffe680
            term12 aaaaCC
            term13 ff66a0
            term14 80ccff
            term15 ffffff
            rosewater ffd4e0
            flamingo ffb3c9
            pink ff66a0
            mauve ed1044
            red ff0040
            maroon c40033
            peach ffcc00
            yellow ffcc00
            green 00ff88
            teal 00d4d4
            sky 00aaff
            sapphire 0088dd
            blue 00aaff
            lavender 8888aa
            klink 00aaff
            klinkSelection 00aaff
            kvisited ed1044
            kvisitedSelection ed1044
            knegative ff0040
            knegativeSelection ff0040
            kneutral 8888aa
            kneutralSelection 8888aa
            kpositive 00ff88
            kpositiveSelection 00ff88
            text d4d4f0
            subtext1 8888aa
            subtext0 555577
            overlay2 3a3a5c
            overlay1 2a2a44
            overlay0 1e1e3a
            surface2 2a2a44
            surface1 1e1e3a
            surface0 141428
            base 0a0a12
            mantle 0a0a12
            crust 08080f
            success 00ff88
            onSuccess 002e18
            successContainer 0d4430
            onSuccessContainer b3ffd6
            SCHEME
          '';
        });
      };

      mkHost = hostName: hostModules: nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          # Overlay visible en todos los modulos y en home-manager (useGlobalPkgs=true).
          { nixpkgs.overlays = [ kdeconnectRemoteInputOverlay spiceLibraryOverlay bibataCursorOverlay caelestiaDedupeOverlay caelestiaCyberpunkSchemeOverlay ]; }
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              # hostName real ("nixos-laptop", no "laptop"): fastfetch lo usa
              # para calcular el ancho de su caja con el largo de {host-name}.
              # El prefijo nixos- lo agrega mkHost porque el attr del flake es
              # "laptop"/"pc"/... y networking.hostName es nixos-<attr>.
              extraSpecialArgs = {
                hostName = "nixos-${hostName}";
                inherit hyprusePkg;
              };
              users.yovick = import ./home/default.nix;
            };
          }

          ./modules/core/nix-optimization.nix
          ./modules/core/hardening.nix
          # Politica comun de los 4 hosts (loader, openssh, zona, locale, git).
          ./modules/core/common-host.nix
          # PipeWire + rtkit, igual en los 4 (antes duplicado en 2 lugares).
          ./modules/core/audio.nix
          # Kernel zen de nixpkgs para los 4 hosts (sched_ext, cacheado por Hydra).
          ./modules/core/kernel-zen.nix
        ] ++ hostModules;
      };
    in
    {
      # OpenRocket stock de nixpkgs (24.12): sin overlay propio.
      packages.x86_64-linux.openrocket = (import nixpkgs { inherit system; }).openrocket;

      # Pi suelto: `nix build .#pi` verifica la misma derivacion que usan los
      # hosts (pkgs.pi-coding-agent del canal, con binario en cache).
      packages.x86_64-linux.pi = (import nixpkgs { inherit system; }).pi-coding-agent;

      # Check de pdf2md (ver modules/apps/pdf2md.nix): reconstruye titulos y une
      # las frases que el PDF corta, y se niega a convertir un escaneo sin capa
      # de texto (un markdown incompleto como contexto es peor que ninguno).
      checks.x86_64-linux.pdf2md =
        let
          pkgs = import nixpkgs { inherit system; };
          pdf2md = import ./modules/apps/pdf2md.nix { inherit pkgs; };
          pdfPython = pkgs.python3.withPackages (ps: [ ps.pymupdf ]);
        in
        pkgs.runCommand "check-pdf2md"
          { nativeBuildInputs = [ pdf2md pdfPython pkgs.gnugrep pkgs.coreutils ]; }
          ''
            # Fixtures al vuelo: un PDF con texto y otro solo con un rectangulo
            # (lo que se ve en un escaneo: pagina sin capa de texto).
            python3 - <<'PY'
            import pymupdf

            d = pymupdf.open()
            p = d.new_page()
            p.insert_text((72, 72), "TITULO", fontsize=20)
            p.insert_text((72, 120), "una frase que el PDF corta", fontsize=10)
            p.insert_text((72, 135), "en dos renglones.", fontsize=10)
            d.save("texto.pdf")

            d = pymupdf.open()
            d.new_page().draw_rect(pymupdf.Rect(50, 50, 500, 700))
            d.save("escaneo.pdf")
            PY

            pdf2md texto.pdf
            grep -qx '## TITULO' texto.md
            grep -q 'una frase que el PDF corta en dos renglones\.' texto.md

            if pdf2md escaneo.pdf; then
              echo "pdf2md acepto un PDF sin capa de texto" >&2
              exit 1
            fi
            test ! -e escaneo.md

            touch "$out"
          '';

      nixosConfigurations = {
        pc = mkHost "pc" [ ./hosts/pc/configuration.nix ];
        laptop = mkHost "laptop" [ ./hosts/laptop/configuration.nix ];
        server = mkHost "server" [ ./hosts/server/configuration.nix ];
        vm = mkHost "vm" [ ./hosts/vm/configuration.nix ];
      };
    };
}
