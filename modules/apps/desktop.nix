# Escritorio gráfico para pc/laptop/vm: navegador, Dolphin + stack KDE,
# OnlyOffice, apps de escritorio y el cliente de virt-manager. Las suites
# pesadas (engineering/media/dev) NO se importan acá: la VM conserva GUI sin
# arrastrarlas.
{ config, pkgs, lib, ... }:

{
  # KDE Connect: daemon + puertos 1714-1764. Solo hosts con GUI; server/vm no
  # lo necesitan (la VM sí, porque conserva escritorio).
  programs.kdeconnect.enable = true;

  # Presentar (modules/apps/present.nix) no abre puertos: el cast de Brave va
  # por UDP saliente hacia la TV y HDMI es local. Se retiraron GND/Miracast
  # (nunca conectó), el HLS de `present cast` (7236) y Moonlight/Sunshine.

  # Apps de escritorio que se configuran desde Home Manager.
  home-manager.users.yovick = {
    imports = [
      ./dolphin.nix
      ./present.nix
    ];

    home.packages = [
      # Obsidian con el electron del canal (43.8.3): verificado 2026-11-05, la
      # ventana renderiza bien. Sin override para no arrastrar electron_42
      # (EOL). `glib` (gio) viaja en home/default.nix para el trash del sistema.
      pkgs.obsidian
    ];

    # ── Ferdium: UDP de WebRTC (Discord) ─────────────────────────────────────
    # Ferdium trae `webRTCIPHandlingPolicy = "disable_non_proxied_udp"` en sus
    # defaults (verificado en el app.asar de 7.2.3: `const n =
    # "disable_non_proxied_udp"` y `webRTCIPHandlingPolicy: n`). Eso es Chromium
    # mandando el UDP de WebRTC *solo* por un proxy; sin proxy configurado no
    # hay candidato ICE. Sintoma exacto: la señalización (WSS/TCP 443) conecta,
    # Discord muestra la llamada como unida, la cámara local se ve y el anillo
    # de "estás hablando" se enciende (todo es local), pero no entra ni sale
    # audio ni vídeo — nadie te ve, nadie te oye, vos no oís a nadie. Brave, con
    # la política por default, funciona, y eso despista (parece un problema de
    # red). Verificado 2026-12-01 en pc: ningún socket UDP de ferdium contra los
    # SFU de Discord, y STUN respondiendo por IPv4 e IPv6 desde el mismo host.
    # Se corrige a "default" (UDP directo) en cada activación y SOLO si sigue en
    # el valor roto: si algún día elegís otra política a mano, no se toca.
    home.activation.ferdium-webrtc-udp = ''
      ferdium_settings="$HOME/.config/Ferdium/config/settings.json"
      if [ -f "$ferdium_settings" ] &&
        ${pkgs.jq}/bin/jq -e '.webRTCIPHandlingPolicy == "disable_non_proxied_udp"' "$ferdium_settings" >/dev/null 2>&1; then
        ferdium_tmp="$(mktemp)"
        ${pkgs.jq}/bin/jq '.webRTCIPHandlingPolicy = "default"' "$ferdium_settings" >"$ferdium_tmp" &&
          mv "$ferdium_tmp" "$ferdium_settings"
      fi
    '';

    # WhatsApp en Ferdium: el webview reproduce su propio tono de notificación
    # (assets estáticos de static.whatsapp.net: el mp3 "notification" y el m4a
    # "send_message") además del high.wav de Caelestia al llegar la
    # notificación de Ferdium. No se mutea el webview entero (eso silenciaba
    # notas de voz y llamadas): solo se bloquean esos audios estáticos de
    # sonido de WhatsApp; los audios de mensajes/notas de voz usan blob: y
    # siguen sonando. Las llamadas entrantes se detectan por su UI y se
    # reemplazan por el ringtone del repo.
    home.file.".local/share/sounds/cyberpunk_ringtone.mp3".source =
      ../../assets/sounds/cyberpunk_ringtone.mp3;

    xdg.configFile."Ferdium/recipes/whatsapp/user.js".text = ''
      module.exports = () => {
        const fs = require("fs");
        const ringtonePath = "/home/yovick/.local/share/sounds/cyberpunk_ringtone.mp3";
        const origPlay = HTMLMediaElement.prototype.play;
        const staticSound =
          /^https:\/\/static\.whatsapp\.net\/rsrc\.php\/.*\.(?:mp3|m4a|ogg|wav)(?:\?|$)/i;

        HTMLMediaElement.prototype.play = function (...args) {
          const src = this.currentSrc || this.src || "";
          if (!this.__ferdiumCallRingtone && staticSound.test(src))
            return Promise.resolve();
          return origPlay.apply(this, args);
        };

        let ringtone = null;
        let callActive = false;
        const isVisible = el => {
          if (!el) return false;
          // opacity:0 / visibility:hidden siguen teniendo layout; sin esto la
          // UI oculta de llamadas o de la pestana Llamadas da falso positivo.
          if (el.checkVisibility &&
              !el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }))
            return false;
          const rect = el.getBoundingClientRect();
          return rect.width > 0 && rect.height > 0;
        };
        // Solo el boton real de aceptar llamada entrante. Los selectores
        // genericos anteriores ([data-testid*="call"][data-testid*="incoming"]
        // y [aria-label*="Answer"]) matcheaban el historial de la pestana
        // Llamadas (section-incoming-call / incoming-call-*) y "Answered",
        // haciendo sonar el ringtone sin llamada. En WhatsApp Web el boton es
        // data-testid="accept-call" (el otro es decline-call, no reject-call).
        const incomingCallSelectors = [
          '[data-testid="accept-call"]',
        ];
        const hasIncomingCall = () =>
          incomingCallSelectors.some(sel => {
            try {
              return [...document.querySelectorAll(sel)].some(isVisible);
            } catch (error) {
              return false;
            }
          });

        const startRingtone = () => {
          if (callActive)
            return;
          callActive = true;
          try {
            const data = fs.readFileSync(ringtonePath);
            const url = URL.createObjectURL(new Blob([data], { type: "audio/mpeg" }));
            ringtone = new Audio(url);
            ringtone.__ferdiumCallRingtone = true;
            ringtone.loop = true;
            ringtone.volume = 1;
            origPlay.call(ringtone).catch(() => {});
          } catch (error) {
            console.warn("[Ferdium/whatsapp] no se pudo reproducir el ringtone", error);
          }
        };
        const stopRingtone = () => {
          if (!callActive)
            return;
          callActive = false;
          if (ringtone) {
            try {
              ringtone.pause();
              ringtone.currentTime = 0;
            } catch (error) {}
            ringtone = null;
          }
        };
        const checkCall = () => {
          if (hasIncomingCall())
            startRingtone();
          else
            stopRingtone();
        };

        setInterval(checkCall, 1000);
        if (document.documentElement) {
          new MutationObserver(checkCall).observe(document.documentElement, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ["aria-label", "data-testid", "class", "style"],
          });
        }
        checkCall();
      };
    '';

    # KDE Connect: Android -> PC activo en phone/tablet (reenviar las
    # novedades del telefono que no pasan por Ferdium); PC -> Android limitado
    # a kitty (comandos largos): todo lo demas (Ferdium, capturas, hyprland,
    # scripts...) se queda en la PC y no genera eco en el telefono. Entre pc y
    # laptop no viaja nada (son contextos independientes).
    #
    # La config es por device-id y la escribe kdeconnectd; se recorre
    # ~/.config/kdeconnect/<id>/ en cada activacion y se mira el `type` del
    # peer en trusted_devices. El plugin sendnotifications filtra por la lista
    # `[applications]` (NotifyingApplication serializado en QDataStream): las
    # apps ausentes se agregan activas por el propio plugin, asi que se
    # siembran las conocidas con active=false y solo kitty active=true. Si
    # aparece una app nueva, el siguiente switch la desactiva (ademas se puede
    # destildar desde la configuracion de KDE Connect).
    # Falta el lado Android (no se puede seedear desde NixOS): permiso de
    # acceso a notificaciones + plugin "Notifications" activo + excluir la app
    # de la optimizacion de bateria.
    home.activation.kdeconnectSeed = ''
      if [ -d "$HOME/.config/kdeconnect" ]; then
        # La activación de Home Manager no trae XDG_RUNTIME_DIR: sin esto
        # `systemctl --user` falla, el daemon viejo sigue vivo con su lista en
        # memoria y al recibir una notificación reescribe la config pisando el
        # seed. Se detiene ANTES de escribir y se arranca DESPUÉS.
        export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        kc_systemctl() { ${pkgs.systemd}/bin/systemctl --user "$@"; }
        kc_systemctl stop app-org.kde.kdeconnect.daemon-autostart.service >/dev/null 2>&1 || true
        for d in "$HOME"/.config/kdeconnect/*/; do
          [ -f "$d/config" ] || continue
          devid="$(basename "$d")"
          devtype="$(${pkgs.gawk}/bin/awk -v id="$devid" '
            $0 == "[" id "]" { found = 1; next }
            /^\[/ { found = 0 }
            found && /^type=/ { sub(/^type=/, ""); print; exit }
          ' "$HOME/.config/kdeconnect/trusted_devices" 2>/dev/null || true)"
          case "$devtype" in
            phone|tablet) send=true; recv=true ;;
            *) send=false; recv=false ;;
          esac
          cfg="$d/kdeconnect_sendnotifications/config"
          mkdir -p "$d/kdeconnect_sendnotifications"
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$d/config" --group Plugins \
            --key kdeconnect_sendnotificationsEnabled --type bool "$send"
          ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 \
            --file "$d/config" --group Plugins \
            --key kdeconnect_notificationsEnabled --type bool "$recv"
          ${pkgs.python3}/bin/python3 - "$cfg" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
allow = {"kitty"}
known = {
    "Ferdium", "Hyprshot", "kitty", "KDE Connect", "hyprland", "blueman",
    "caelestia-cli", "caelestia-shell", "notify-send", "present", "Brave",
    "Obsidian", "Steam", "opencode",
}

def unescape(s):
    out = bytearray()
    i = 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n == "x":
                m = re.match(r"[0-9a-fA-F]{1,2}", s[i + 2:])
                if m:
                    out.append(int(m.group(0), 16))
                    i += 2 + len(m.group(0))
                    continue
            if n in "01234567":
                m = re.match(r"[0-7]{1,3}", s[i + 1:])
                out.append(int(m.group(0), 8))
                i += 1 + len(m.group(0))
                continue
            if n == "n":
                out.append(10); i += 2; continue
            if n == "t":
                out.append(9); i += 2; continue
            if n == "r":
                out.append(13); i += 2; continue
            if n == "\\":
                out.append(92); i += 2; continue
        out.append(ord(c)); i += 1
    return bytes(out)

def escape(data):
    out = []
    for b in data:
        if b == 0:
            out.append("\\0")
        elif b == 92:
            out.append("\\\\")
        elif b == 10:
            out.append("\\n")
        elif b == 13:
            out.append("\\r")
        elif b == 9:
            out.append("\\t")
        elif 32 <= b < 127:
            out.append(chr(b))
        else:
            out.append(f"\\x{b:x}")
    return "".join(out)

def qstring(s, null_if_empty=False):
    if not s:
        return b"\xff\xff\xff\xff" if null_if_empty else b"\x00\x00\x00\x00"
    data = s.encode("utf-16-be")
    return len(data).to_bytes(4, "big") + data

def encode_app(name, active):
    raw = bytearray(b"@Variant(")
    raw += b"\x00\x00\x00\x7f"
    cls = b"NotifyingApplication\x00"
    raw += len(cls).to_bytes(4, "big") + cls
    raw += qstring(name)
    raw += qstring("")
    raw += b"\x01" if active else b"\x00"
    raw += qstring("", null_if_empty=True)
    raw += b")"
    return escape(bytes(raw))

names = set(known)
if path.exists():
    text = path.read_text()
    for line in text.splitlines():
        if "\\value=@Variant(" not in line:
            continue
        raw = unescape(line.split("=", 1)[1])
        marker = b"NotifyingApplication\x00"
        pos = raw.find(marker)
        if pos < 0:
            continue
        pos += len(marker)
        if pos + 4 > len(raw):
            continue
        n = int.from_bytes(raw[pos:pos + 4], "big")
        if n == 0xffffffff or n == 0 or pos + 4 + n > len(raw):
            continue
        name = raw[pos + 4:pos + 4 + n].decode("utf-16-be", "replace")
        if name:
            names.add(name)

lines = [
    "[General]",
    "generalIncludeBody=true",
    "generalPersistent=false",
    "generalSynchronizeIcons=true",
    "generalUrgency=0",
    "",
    "[applications]",
]
for idx, name in enumerate(sorted(names, key=str.lower), 1):
    lines.append(f"{idx}\\value={encode_app(name, name in allow)}")
lines.append(f"size={len(names)}")
path.write_text("\n".join(lines) + "\n")
PY
        done
        kc_systemctl start app-org.kde.kdeconnect.daemon-autostart.service >/dev/null 2>&1 || true
      fi
    '';
  };

  # OnlyOffice reemplaza a LibreOffice. El módulo (no solo el paquete) pasa
  # las fuentes del sistema al FHS env; sin él OnlyOffice no usa fontconfig.
  programs.onlyoffice.enable = true;

  # Menú de aplicaciones estándar: sin esto algunas apps (KDE/Electron) no
  # aparecen en los lanzadores porque no hay applications.menu en xdg/menus.
  environment.etc."xdg/menus/applications.menu".text = ''
    <!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"
      "http://www.freedesktop.org/standards/menu-spec/menu-1.0.dtd">
    <Menu>
      <Name>Applications</Name>
      <DefaultAppDirs/>
      <DefaultDirectoryDirs/>
      <DefaultMergeDirs/>
      <Layout>
        <Merge type="all"/>
      </Layout>
    </Menu>
  '';

  # Extensiones de Brave por política:
  # - OpenCode Browse: `normal_installed` la instala sola pero deja
  #   desactivarla; el pairing (`browse pair`) sigue siendo un consentimiento
  #   del navegador. El CLI/MCP vive en modules/apps/opencode.nix.
  # - Obsidian Web Clipper: descartado por el usuario el 2026-11-27. `removed`
  #   lo desinstala en el próximo rebuild y evita que se reinstale.
  environment.etc."brave/policies/managed/extensions.json".text =
    builtins.toJSON {
      ExtensionSettings = {
        "mfnicocicmmlkpjnaffgihfjhdgjkdjg" = {
          installation_mode = "normal_installed";
          update_url = "https://clients2.google.com/service/update2/crx";
        };
        "cnjifjpddelmedmihgijeibhnjfabmlf" = {
          installation_mode = "removed";
        };
      };
    };

  # Defaults de Brave: sin política a propósito. El navegador arranca con lo
  # que tenga el perfil y el usuario elige todo desde la UI. La policy de
  # extensions.json solo instala browse y retira el clipper; no cambia
  # preferencias del navegador.

  environment.systemPackages = with pkgs; [
    # Navegador único. Brave incluye "Private Window with Tor" (no es el Tor
    # Browser endurecido, pero cubre onion y circunvención).
    brave

    keepassxc
    # Ferdium: agregador de mensajería. Arranca desde SUPER+W (time-to-work),
    # oculto en el workspace especial "communication"; no al encender el host.
    ferdium

    # Cliente de virt-manager. En pc/laptop el daemon lo habilita
    # modules.desktop.virtualisation; en la VM queda solo el cliente (no hay
    # libvirtd anidado).
    virt-manager

    # Audio Routing
    qpwgraph

    # Ventoy copia ISOs; popsicle es la GUI para el mismo flujo.
    popsicle
  ] ++ (with pkgs.kdePackages; [
    # Dolphin standalone (sin Plasma) necesita el stack KIO completo para
    # desbloquear/montar discos (kded, kio-extras: prompts de passphrase,
    # kioslaves). plasma-workspace aporta el modulo kded "soliduiserver" que
    # muestra el dialogo de passphrase al hacer click en un disco LUKS (Solid
    # depende de el: llama a org.kde.kded6 /modules/soliduiserver; sin el, el
    # click se cuelga). kdeconnect-kde NO va acá: lo provee
    # programs.kdeconnect (modules/core/networking.nix).
    dolphin
    kio
    kio-extras
    kio-fuse
    kded
    plasma-workspace
    # Ark NO es solo el GUI de archivos comprimidos: sus plugins
    # compressfileitemaction.so y extractfileitemaction.so son los que le dan a
    # Dolphin las acciones "Comprimir" y "Extraer" del menú contextual. Sin Ark
    # el menú desaparece, aunque el resto de KIO siga instalado. (Verificado
    # 2026-12-09 con `find /nix/store/...-ark-*/ -name '*fileitemaction*'`.)
    # Si algún día se quiere sacar, hay que reemplazar esos plugins primero.
    ark
    okular
    partitionmanager
    filelight
  ]);
}
