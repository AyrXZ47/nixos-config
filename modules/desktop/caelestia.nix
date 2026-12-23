{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.modules.desktop.caelestia;

  # Fuentes que las plantillas del shell piden (Sass/Qt QML resuelven por
  # fontconfig; Material Symbols es la de los iconos). Rubik (UI/reloj) ya la
  # instala theme-base: no se duplica acá.
  fonts = with pkgs; [
    material-symbols
    nerd-fonts.caskaydia-cove
  ];

  # Runtime que el shell invoca por nombre (la derivación de nixpkgs ya lo
  # envuelve, pero se instala explícito para que lo vea el PATH de la sesión y
  # no dependa de que el wrapper del paquete se use para lanzarlo).
  cliRuntime = with pkgs; [
    fuzzel
    slurp
    grim
    swappy
    dart-sass
    cliphist
  ];

  # Drag "imposible" (> ancho de cualquier monitor): los paneles que lo usan
  # solo se abren por su atajo. Interactions.qml (upstream 2.5.0) solo compara
  # el delta del puntero contra dragThreshold para revelar por arrastre, asi
  # que con este valor ese camino nunca dispara.
  # ponytail: se apaga por config en vez de parchear Interactions.qml.
  noDrag = 100000;

  # --- shell.json ---------------------------------------------------------
  # Generado como VALUE nativo de Nix y serializado con builtins.toJSON: así el
  # JSON siempre es válido y se puede editar sin miedo a comas colgantes
  # (escribirlo como text a mano invita a errores). Cubre el inventario Wayle:
  # barra a la izquierda (de fábrica en Caelestia), workspaces con iconos de
  # ventana (hyprdev/steam), statusIcons, dashboard + session, idle
  # con los timeouts que antes no existían, lock con fprint del laptop.
  shellConfig = {
    appearance = {
      deformScale = 1;
      rounding.scale = 1;
      spacing.scale = 1;
      padding.scale = 1;
      font = {
        scale = 1;
        clock = "Rubik";
        workspaces = "Rubik";
      };
      anim.durations.scale = 1;
      # El marco (#8FA6C8) es vidrio: `base` deja la barra/paneles
      # translúcidos para el blur. `layers = 1.0` mantiene opacos los tokens
      # de capa 1 (pills #5050fa) para que el texto se lea. Este archivo es el
      # default ON; el toggle Cyberpunk (SUPER+B) escribe SOLO este `enabled`
      # en ~/.config/caelestia/shell.json (jq, en caliente) para el OFF, y
      # caelestia-start.sh reaplica el estado del marcador al arrancar.
      transparency = {
        enabled = true;
        base = 0.24;
        layers = 1.0;
      };
    };

    general = {
      # Logo de NixOS (snowflake): lo usan lock y dashboard via SysInfo.osLogo
      # (ruta absoluta soportada via Paths.absolutePath). Con "" caia al logo
      # de Caelestia porque Quickshell.iconPath("nix-snowflake") no lo
      # encuentra fuera del tema.
      logo = "/run/current-system/sw/share/icons/hicolor/256x256/apps/nix-snowflake.png";
      showOverFullscreen = false;
      mediaGifSpeedAdjustment = 300;
      sessionGifSpeed = 0.7;
      apps = {
        terminal = [ "kitty" ];
        audio = [ "pavucontrol" ];
        playback = [ "mpv" ];
        explorer = [ "dolphin" ];
      };
      # Idle del shell: a los 30 min bloquea (via lock.sh, para conservar el
      # wipe de cliphist y los perfiles RGB) y diez minutos despues apaga la
      # pantalla. NO suspende: el auto-suspend se elimino porque en la PC
      # el S3 aborta al instante (ver modules/hardware/openrgb.nix) y cada
      # intento reseteaba los USB. Sin swap en disco tampoco hay hibernacion real.
      #
      # El apagado de pantalla va por script y no por `dpms off` directo: en la
      # PC el MSI MAG 255XF entra en DP Deep Sleep al cortar el enlace, tira y
      # reengancha DP-1 como hotplug y Hyprland lo vuelve a encender solo a los
      # minutos. screen-off/screen-on lo resuelven por host (ver hyprland-home).
      idle = {
        lockBeforeSleep = true;
        inhibitWhenAudio = true;
        inhibitWhenCharging = false;
        timeouts = [
          {
            timeout = 1800;
            idleAction = [ "/home/yovick/.config/hypr/scripts/lock.sh" ];
          }
          {
            timeout = 2400;
            idleAction = [ "/home/yovick/.config/hypr/scripts/screen-off.sh" ];
            returnAction = [ "/home/yovick/.config/hypr/scripts/screen-on.sh" ];
          }
        ];
      };
      battery.warnLevels = [
        {
          level = 20;
          title = "Batería baja";
          message = "Te recomendamos conectar el cargador";
          icon = "battery_android_frame_2";
        }
        {
          level = 10;
          title = "Sigues sin conectar";
          message = "Conecta el cargador <b>ahora</b>";
          icon = "battery_android_frame_1";
        }
        {
          level = 5;
          title = "Batería crítica";
          message = "CONECTA EL CARGADOR YA!!";
          icon = "battery_android_alert";
          critical = true;
        }
      ];
      battery.criticalLevel = 3;
    };

    background = {
      enabled = true;
      # mpvpaper es el dueño del fondo (ver el postHook más abajo): Caelestia NO
      # pinta wallpaper. El visualiser sí queda activo (antes era el módulo cava
      # de la barra de Wayle).
      wallpaperEnabled = false;
      desktopClock = {
        enabled = false;
        scale = 1.0;
        position = "bottom-right";
        invertColors = false;
        background = {
          enabled = false;
          opacity = 0.7;
          blur = true;
        };
        shadow = {
          enabled = true;
          opacity = 0.7;
          blur = 0.4;
        };
      };
      visualiser = {
        # eppSwitch lo prende/apaga segun el cargador (visualizer-power.sh) y
        # caelestia-start lo sincroniza al arrancar. autoHide solo lo oculta
        # cuando una ventana tileada cubre el escritorio.
        enabled = true;
        autoHide = true;
        blur = false;
        rounding = 1;
        spacing = 1;
      };
    };

    bar = {
      persistent = true;
      # Sin hover: la barra/popouts no se abren al pasar el mouse. El drag y
      # el touch siguen funcionando por los umbrales de abajo.
      showOnHover = false;
      dragThreshold = 20;
      scrollActions = {
        workspaces = true;
        volume = true;
        brightness = true;
      };
      popouts = {
        activeWindow = true;
        tray = true;
        statusIcons = true;
      };
      workspaces = {
        shown = 5;
        activeIndicator = true;
        occupiedBg = false;
        # Iconos de app por workspace: Caelestia NO deduplica (pinta uno por
        # ventana). El dedupe real (1 icono por clase) vive en el parche QML de
        # flake.nix sobre caelestia-shell; aquí se deja el máximo de iconos
        # visibles para que ese dedupe tenga margen.
        showWindows = true;
        showWindowsOnSpecialWorkspaces = true;
        maxWindowIcons = 8;
        # Estela fluida del indicador al cambiar de workspace.
        activeTrail = true;
        # Formas Material ("figuritas" del morphing) en vez de texto. Labels
        # vacíos -> cae al número del workspace.
        displayType = "shapes";
        label = "";
        occupiedLabel = "";
        activeLabel = "";
        capitalisation = "preserve";
        specialWorkspaceIcons = [
          {
            name = "special";
            icon = "star";
          }
          {
            name = "communication";
            icon = "forum";
          }
          {
            name = "music";
            icon = "music_cast";
          }
          {
            name = "todo";
            icon = "checklist";
          }
          {
            name = "sysmon";
            icon = "monitor_heart";
          }
        ];
        ignoredTags = [
          "hide_in_bar"
          "xwl_popup"
        ];
        # Solo para clases que el heurístico de .desktop no resuelve (Steam).
        # hyprdev/netrunner ya son ventanas kitty: el dedupe por
        # getAppCategoryIcon las colapsa a `terminal` sin entrada propia.
        windowIcons = [
          {
            regex = "steam(_app_(default|[0-9]+))?";
            icon = "sports_esports";
          }
        ];
      };
      activeWindow = {
        compact = false;
        inverted = false;
        showOnHover = false;
      };
      tray = {
        background = false;
        recolour = false;
        compact = false;
        iconSubs = [ ];
        # qpwgraph arranca minimizado al tray (patchbay de PipeWire): su icono
        # solo sirve para reabrir la UI, asi que se oculta. El id del
        # StatusNotifierItem es el applicationName de Qt ("qpwgraph").
        # blueman-applet corre solo como agente BlueZ (emparejar HID, ver
        # hyprland-home.nix) y su blueman-tray duplica el icono de bluetooth de
        # Caelestia. Su SNI Id es literal "blueman"
        # (blueman/main/indicators/StatusNotifierItem.py:100).
        hiddenIcons = [ "qpwgraph" "blueman" ];
      };
      clock = {
        background = false;
        showDate = false;
        showIcon = true;
      };
      statusIcons = [
        # lockStatus fuera: sus iconos de Caps/Num animan la altura de la
        # pill de estado (se veia caer/regresar). Sin el, la pill mantiene
        # altura constante y simetrica.
        {
          id = "lockStatus";
          enabled = false;
        }
        {
          id = "audio";
          enabled = false;
        }
        {
          id = "microphone";
          enabled = false;
        }
        {
          id = "kbLayout";
          enabled = true;
        }
        {
          id = "network";
          enabled = true;
        }
        {
          id = "bluetooth";
          enabled = true;
        }
        {
          id = "battery";
          enabled = true;
        }
      ];
      entries = [
        {
          id = "workspaces";
          enabled = true;
        }
        {
          id = "spacer";
          enabled = true;
        }
        {
          id = "activeWindow";
          enabled = true;
        }
        {
          id = "spacer";
          enabled = true;
        }
        {
          id = "tray";
          enabled = true;
        }
        # clock fuera: el reloj/calendario no aporta en esta barra.
        {
          id = "statusIcons";
          enabled = true;
        }
        # power y logo fuera: el apagado/logout vive en el menu de sesion
        # (SUPER+CTRL+Q) y el logo abria el launcher (SUPER+CTRL+Space), sin
        # uso y ocupando espacio en la barra.
      ];
      excludedScreens = [ ];
    };

    border = {
      thickness = 10;
      rounding = 25;
      smoothing = 20;
    };

    dashboard = {
      enabled = true;
      # Solo SUPER+CTRL+D: el borde superior del monitor es zona del navegador
      # (pestañas) y de las barras de titulo, y el dashboard salia al pasar el
      # mouse por ahi (banda de 10 px + drag desde arriba).
      showOnHover = false;
      showDashboard = true;
      showMedia = true;
      showPerformance = true;
      # Sin weatherLocation ni API keys: se apaga (el resto del dashboard
      # reemplaza al dropdown de Wayle: media + performance + lock/logout/…).
      showWeather = false;
      mediaUpdateInterval = 500;
      resourceUpdateInterval = 1000;
      # Drag/touch desde el borde superior: noDrag mataba el gesto. El hover
      # sigue apagado; el dashboard solo se abre por atajo o arrastre.
      dragThreshold = 50;
      performance = {
        showBattery = true;
        showGpu = true;
        showCpu = true;
        showMemory = true;
        showStorage = true;
        showNetwork = true;
      };
    };

    launcher = {
      enabled = true;
      showOnHover = false;
      maxShown = 7;
      maxWallpapers = 9;
      specialPrefix = "@";
      actionPrefix = ">";
      enableDangerousActions = false;
      dragThreshold = 50;
      vimKeybinds = false;
      favouriteApps = [ ];
      hiddenApps = [ ];
      useFuzzy = {
        apps = false;
        actions = false;
        schemes = false;
        variants = false;
        wallpapers = false;
      };
      # Acciones del launcher (>). Sustituyen a rofi: el prefijo `>` las lista.
      # Se reemplaza la lista entera (en este sistema de config un valor de
      # usuario pisa el default), así que van incluidas las que traía el shell
      # (Scheme/Variant/Light/Dark/Shutdown/Reboot/Logout/Lock/Sleep/Settings)
      # más las funciones propias del repo que antes vivían en rofi o en atajos
      # sueltos. Las de apagado quedan como `dangerous`.
      actions = [
        {
          name = "Wallpaper";
          icon = "image";
          description = "Elegir wallpaper (video o imagen)";
          command = [ "/home/yovick/.config/hypr/scripts/wallpaper-menu.sh" ];
        }
        {
          name = "Random wallpaper";
          icon = "casino";
          description = "Wallpaper aleatorio";
          command = [ "/home/yovick/.config/hypr/scripts/wallpaper-cycle.sh" ];
        }
        {
          name = "Scheme";
          icon = "palette";
          description = "Cambiar el esquema de color";
          command = [ "autocomplete" "scheme" ];
        }
        {
          name = "Cyberpunk";
          icon = "palette";
          description = "Volver al esquema cyberpunk";
          command = [ "caelestia" "scheme" "set" "-n" "cyberpunk" ];
        }
        {
          name = "Variant";
          icon = "colors";
          description = "Cambiar la variante del esquema";
          command = [ "autocomplete" "variant" ];
        }
        {
          name = "Light";
          icon = "light_mode";
          description = "Esquema en modo claro";
          command = [ "setMode" "light" ];
        }
        {
          name = "Dark";
          icon = "dark_mode";
          description = "Esquema en modo oscuro";
          command = [ "setMode" "dark" ];
        }
        {
          name = "Settings";
          icon = "settings";
          description = "Configurar el shell";
          command = [ "caelestia" "shell" "nexus" "open" ];
        }
        {
          name = "Clipboard";
          icon = "content_paste";
          description = "Historial del portapapeles";
          command = [ "caelestia" "clipboard" ];
        }
        {
          name = "Emoji";
          icon = "emoji_emotions";
          description = "Selector de emojis";
          command = [ "caelestia" "emoji" "-p" ];
        }
        {
          name = "Color picker";
          icon = "colorize";
          description = "Copiar el color de un pixel";
          command = [ "hyprpicker" "-a" "-f" "hex" ];
        }
        {
          name = "Screenshot";
          icon = "screenshot_region";
          description = "Captura de region";
          command = [ "hyprshot" "-m" "region" "-o" "/home/yovick/Pictures/Screenshots" ];
        }
        {
          name = "Next wallpaper";
          icon = "skip_next";
          description = "Siguiente wallpaper aleatorio";
          command = [ "/home/yovick/.config/hypr/scripts/wallpaper-cycle.sh" ];
        }
        {
          name = "Lock";
          icon = "lock";
          description = "Bloquear la sesion";
          command = [ "/home/yovick/.config/hypr/scripts/lock.sh" ];
        }
        {
          name = "Logout";
          icon = "logout";
          description = "Cerrar la sesion";
          command = [ "logout" ];
          dangerous = true;
        }
        {
          name = "Shutdown";
          icon = "power_settings_new";
          description = "Apagar";
          # Wrapper: pinta RGBRules2 ANTES de apagar (ver el script, en
          # hyprland-home.nix). systemd ya no alcanza a aplicarlo en su
          # ExecStop porque la sesion se desmantela antes de que OpenRGB
          # termine de re-detectar el hardware.
          command = [ "/home/yovick/.config/hypr/scripts/power-with-rgb" "poweroff" ];
          dangerous = true;
        }
        {
          name = "Reboot";
          icon = "restart_alt";
          description = "Reiniciar";
          command = [ "/home/yovick/.config/hypr/scripts/power-with-rgb" "reboot" ];
          dangerous = true;
        }
      ];
    };

    # fprint del laptop (el sensor ya funciona vía fprintd, ver
    # modules/hardware/fingerprint.nix). Howdy NO está instalado.
    lock = {
      enabled = true;
      # El fondo por screencopy en vivo mataba el shell con el lock puesto
      # cuando el monitor se apagaba o desconectaba: ScreencopyView capturaba
      # una pantalla fantasma y QT fallaba con "Could not create EGL surface",
      # dejando la sesion en "lockdead". Con el wallpaper cacheado el lock no
      # depende de capturar la pantalla (issue caelestia-dots/shell#1814).
      useWallpaper = true;
      recolourLogo = true;
      enableFprint = true;
      maxFprintTries = 5;
      enableHowdy = false;
      maxHowdyTries = 3;
      triggerHowdyOnWake = false;
      # Privacidad: el lock NO muestra el contenido de las notificaciones
      # (WhatsApp, correo, etc). En su lugar pinta "Unlock for notifications";
      # el listado completo vuelve al desbloquear.
      hideNotifs = true;
    };

    nexus = {
      wallpapersPerRow = 4;
      networkRescanInterval = 15000;
    };

    notifs = {
      expire = true;
      fullscreen = "On";
      defaultExpireTimeout = 5000;
      fullscreenExpireTimeout = 2000;
      clearThreshold = 0.3;
      expandThreshold = 20;
      actionOnClick = false;
      groupPreviewNum = 3;
      openExpanded = false;
    };

    osd = {
      enabled = true;
      hideDelay = 2000;
      enableBrightness = true;
      enableMicrophone = false;
    };

    services = {
      weatherLocation = "";
      # Celsius EXPLICITO (1 = Celsius en el enum TemperatureUnit de
      # caelestia-config: [Auto, Celsius, Fahrenheit, Kelvin]). El default es
      # Auto, que resuelve por Qt.locale().measurementSystem; con el locale
      # en_US.UTF-8 que fija este repo eso da ImperialUSSystem -> Fahrenheit en
      # TODO (clima, CPU, GPU). Las claves viejas `useFahrenheit` /
      # `useFahrenheitPerformance` son de Caelestia 1.x y 2.5.0 ya NO las lee:
      # por eso el shell salia en Fahrenheit aunque estuvieran en false.
      # El esquema espera el nombre del enum TemperatureUnit, no un numero.
      weatherUnits = "Celsius";
      sensorUnits = "Celsius";
      gpuType = "Auto";
      # 44 barras + espejo: el visualiser de fondo hereda el look del módulo
      # cava de la barra de Wayle (que en Caelestia no existe como módulo).
      visualiserBars = 44;
      audioIncrement = 0.1;
      # 5% por evento, igual que el volumen (wpctl 5%+/-): 20 pasos de 0 a 100.
      # El patch de services/Brightness.qml en flake.nix aplica cada evento de
      # la perilla sin Timer ni cola; ver README > Brillo.
      brightnessIncrement = 0.05;
      maxVolume = 1.0;
      # Esquema FIJO cyberpunk (#6594a8): smartScheme lo regeneraría desde el
      # wallpaper y pisaría el color en cada cambio de fondo.
      smartScheme = false;
      # Mixxx no expone MPRIS real (ver hallazgo #9); el servicio falso de
      # modules/apps/mixxx-mpris.nix publica org.mpris.MediaPlayer2.mixxx y este
      # default lo hace el player activo del panel de media (logo + bongocat).
      defaultPlayer = "Mixxx";
      playerAliases = [ ];
    };

    session = {
      enabled = true;
      dragThreshold = 30;
      vimKeybinds = false;
      icons = {
        logout = "logout";
        shutdown = "power_settings_new";
        reboot = "cached";
      };
      # Shutdown/Reboot van por `power-with-rgb` (igual que las acciones del
      # launcher, arriba): Quickshell ejecuta DIRECTAMENTE estos comandos al
      # pulsar en el menu de sesion, asi que con `poweroff`/`reboot` pelados el
      # boton del panel NUNCA pintaba RGBRules2. Confirmado en el journal
      # (2026-10-16): "poweroff requested from client PID 2864
      # ('.quickshell-wra')" y ningun openrgb entre ese instante y el teardown.
      # El wrapper con --nodetect es el unico punto que pinta el perfil con la
      # sesion (y su servidor OpenRGB) todavia vivos.
      #
      # El wrapper se invoca con `sh -c ... || poweroff`: si el script falta o
      # no es ejecutable, el apagado NO se pierde (vuelve al `poweroff` pelado
      # del baseline). Sin esto, un ~/.config dañado dejaba el menu de sesion
      # incapaz de apagar el equipo (hallazgo R3-001).
      #
      # Hibernate FUERA: la maquina no tiene swap. OJO: Caelestia 2.5.0 pinta
      # ese boton hardcodeado en modules/session/Content.qml (lee
      # Config.session.commands.hibernate); omitir la clave solo deja el
      # default del shell, asi que el boton sigue visible. Ocultarlo del todo
      # requiere el patch QML en flake.nix (fuera de este módulo).
      commands = {
        logout = [ "logout" ];
        shutdown = [ "sh" "-c" "/home/yovick/.config/hypr/scripts/power-with-rgb poweroff || poweroff" ];
        reboot = [ "sh" "-c" "/home/yovick/.config/hypr/scripts/power-with-rgb reboot || reboot" ];
      };
    };

    sidebar = {
      enabled = true;
      # Sin hover (no se abre al pasar el mouse). El drag/touch desde el borde
      # derecho vuelve con umbral 50: noDrag (100000) lo habia dejado muerto.
      showOnHover = false;
      minHoverThreshold = 200;
      dragThreshold = 50;
    };

    utilities = {
      enabled = true;
      maxToasts = 4;
      cards = {
        keepAwake = true;
        recorder = true;
        quickToggles = true;
      };
      toasts = {
        fullscreen = "off";
        configLoaded = false;
        chargingChanged = true;
        gameModeChanged = true;
        dndChanged = true;
        audioOutputChanged = true;
        audioInputChanged = true;
        capsLockChanged = false;
        numLockChanged = false;
        kbLayoutChanged = false;
        kbLimit = true;
        vpnChanged = true;
        nowPlaying = false;
      };
      vpn = {
        enabled = false;
        provider = [ ];
      };
      quickToggles = [
        {
          id = "wifi";
          enabled = true;
        }
        {
          id = "bluetooth";
          enabled = true;
        }
        {
          id = "mic";
          enabled = true;
        }
        {
          id = "settings";
          enabled = true;
        }
        {
          id = "gameMode";
          enabled = true;
        }
        {
          id = "dnd";
          enabled = true;
        }
        {
          id = "vpn";
          enabled = false;
        }
      ];
    };

    paths = {
      # El launcher de wallpapers lee SOLO imágenes; los mp4 los sirve mpvpaper
      # por el postHook. Se apunta a ~/Pictures/Wallpapers (no al store de
      # assets/) porque el CLI hace `rglob` + filtro de tamaño y quiere una
      # carpeta escribible y estable, no una ruta de solo lectura que cambia.
      wallpaperDir = "~/Pictures/Wallpapers";
      lyricsDir = "~/Music/Lyrics/";
      sessionGif = "root:/assets/kurukuru.gif";
      mediaGif = "root:/assets/bongocat.gif";
      noNotifsPic = "root:/assets/dino.png";
      lockNoNotifsPic = "root:/assets/dino.png";
    };
  };

  # Foto de perfil por defecto. Caelestia la lee de `~/.face` (ProfilePic.qml)
  # y el selector de dashboard escribe ahí con CUtils.copyFile, así que NO puede
  # ser un symlink al store: se siembra como archivo real en activation.
  faceImage = ../../assets/face.jpeg;
  faceHash = builtins.hashFile "sha256" faceImage;

  # JSON del seed y su hash, calculados UNA vez en eval (no en runtime): el hash
  # se materializa en el activation para detectar si el seed del repo cambió.
  shellJson = builtins.toJSON shellConfig;
  shellJsonHash = builtins.hashString "sha256" shellJson;
in
{
  options.modules.desktop.caelestia = {
    enable = lib.mkEnableOption "Caelestia shell (Quickshell)";

    # JSON por defecto de shell.json, materializado en el store. Lo consume el
    # activation de hyprland-home.nix para sembrarlo como archivo real (editable
    # por Nexus). Se expone como opción de solo lectura para cruzar el límite
    # NixOS -> Home Manager sin duplicar el objeto.
    shellJsonPath = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      description = "Ruta en el store con el shell.json por defecto de Caelestia.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Grabación de Caelestia (gpu-screen-recorder): el módulo de NixOS instala
    # el wrapper con setcap cap_sys_admin+ep para gsr-kms-server. Sin eso el
    # binary intenta pedir root por pkexec (y muere con exit 127 en Wayland).
    programs.gpu-screen-recorder.enable = true;

    # Caelestia no está en nixpkgs como módulo de NixOS ni en Home Manager
    # upstream: se instala el paquete (con el CLI embebido) y la config estática
    # va por xdg.configFile de Home Manager.
    environment.systemPackages = [
      pkgs.caelestia-shell
      pkgs.caelestia-cli
      pkgs.quickshell
    ] ++ fonts ++ cliRuntime;

    # El indicador de layout (statusIcon kbLayout) resuelve el código corto
    # ("latam"/"us") leyendo las reglas xkb; Caelestia busca por defecto
    # /usr/share/X11/xkb/rules/base.lst, que en NixOS no existe -> mostraba "??".
    # Se apunta al paquete. Va en sessionVariables para que lo herede el shell
    # tanto al arrancar con Hyprland como al relanzarlo con caelestia-restart.sh.
    environment.sessionVariables.CAELESTIA_XKB_RULES_PATH = "${pkgs.xkeyboard-config}/share/X11/xkb/rules/base.lst";

    # Quickshell 0.3.2 conecta a PipeWire una sola vez al arrancar; si el daemon
    # no está todavía, sin este env NO reintenta nunca. El script de arranque ya
    # espera al socket (hyprland-home.nix); esto cubre además un PipeWire que
    # tarde o se reinicie, y cualquier lanzamiento manual de `caelestia shell`.
    environment.sessionVariables.QS_PIPEWIRE_IMMEDIATE_RECONNECT = "1";

    modules.desktop.caelestia.shellJsonPath = pkgs.writeText "caelestia-shell.json" shellJson;

    fonts.packages = fonts;

    home-manager.users.yovick = {
      # shell.json NO va por xdg.configFile: seria un symlink read-only al store
      # y Nexus/Caelestia lo escriben en runtime -> "Failed to save config" en
      # cada cambio. Se siembra como archivo real con el servicio systemd de
      # abajo (idempotente: solo copia si no existe, respeta ediciones).
      #
      # config.json fue un error de la migración (el CLI solo lee cli.json): el
      # borrado vive en hyprland-home.nix, en scope de Home Manager (ahí sí hay
      # lib.hm.dag para ordenarlo tras writeBoundary).

      # OJO: caelestia-cli lee UN SOLO archivo para todo, `cli.json`
      # (`user_config_path = c_config_dir / "cli.json"` en utils/paths.py). Otra
      # ruta (config.json) se ignora por completo — error que dejó a mpvpaper
      # sin arrancar en el primer boot. Aqui va TODO lo del CLI:
      #  - theme.enableHypr=false: el CLI escribe el esquema de color en
      #    ~/.config/hypr/scheme/current.lua por defecto; con mpvpaper + Hyprland
      #    Lua eso pisaría la config del repo. El esquema lo consume el shell.
      #  - theme.enable*: el resto del theming ya lo lleva el repo
      #    (theme-base.nix, kdeglobals, rofi cyberpunk); Caelestia solo aporta el
      #    esquema de su propia UI.
      #  - wallpaper.postHook: arranca mpvpaper con el fondo real.
      xdg.configFile."caelestia/cli.json".text = builtins.toJSON {
        theme = {
          # Caelestia NO toca las terminales: escribía OSC 10/11/4 en los pts
          # y le cambiaba el tema a kitty cada `scheme set`. Kitty usa su
          # cyberpunk negro (#000000) sin que nadie se lo pise.
          enableTerm = false;
          enableHypr = false;
          enableGtk = false;
          enableQt = false;
          enableBtop = false;
          enableHtop = false;
          enableNvtop = false;
          enableCava = false;
          enableDiscord = false;
          enableChromium = false;
          enableSpicetify = false;
          enableWarp = false;
          enableZed = false;
        };
        # Grabación con gpu-screen-recorder: H.264 + AAC en GPU, calidad ultra.
        # H.264+AAC es lo único que aceptan WhatsApp y casi cualquier reproductor
        # o web; HEVC/Opus (el default de gsr en mp4) es rechazado por WhatsApp.
        # El overlay de caelestia-cli capa el fps a 30 (el monitor reporta
        # 300 Hz y grabar a 300 fps es absurdo para edición); la resolución es
        # la nativa del monitor (DP-1 = 1920x1080). -ac aac es necesario porque
        # gpu-screen-recorder elige Opus por defecto para .mp4. Audio: elegir
        # "Record fullscreen with sound" / "Record region with sound".
        record.extraArgs = [ "-q" "ultra" "-k" "h264" "-ac" "aac" ];
        # Ruta absoluta: este módulo corre en el scope de NixOS, donde
        # config.xdg.configHome (opción de Home Manager) no existe.
        wallpaper.postHook = "/home/yovick/.config/hypr/scripts/caelestia-wallpaper.sh";
      };

      # Seed estable de shell.json como symlink al store: shell.json NO puede
      # serlo (Nexus/Caelestia lo escriben en runtime), pero este archivo es
      # solo-lectura y lo consume `caelestia-restart.sh` para re-sembrar
      # shell.json si el usuario lo borra sin rebuild.
      xdg.configFile."caelestia/shell.default.json".source =
        config.modules.desktop.caelestia.shellJsonPath;

      # --- Siembra de shell.json -----------------------------------------------
      # Corre en CADA `home-manager switch` (activation), no al login. El
      # servicio systemd anterior no arrancaba al cambiar de generación (el
      # target ya estaba activo) y shell.json quedaba sin crear -> Caelestia
      # usaba los defaults y "ningún cambio se aplicaba" (visto 2026-09-19: el
      # symlink viejo lo borró Home Manager al dejar de gestionarlo).
      # Reproducible entre hosts: se siembra si el archivo falta O si el seed del
      # repo cambió (hash sha256 en un sidecar). Si existe y el seed NO cambió, se
      # respeta lo editado en Nexus. El shell vigila shell.json
      # (SettingsFile/QFileSystemWatcher) y lo recarga en caliente, así que tras
      # el switch no hace falta reiniciar.
      home.activation.caelestiaSeedConfig = {
        after = [ "writeBoundary" ];
        before = [ ];
        data = ''
          f="$HOME/.config/caelestia/shell.json"
          h="$HOME/.config/caelestia/.shell-seed.sha256"
          mkdir -p "$(dirname "$f")"
          # Symlink al store (read-only) de una generación anterior: fuera.
          if [ -L "$f" ]; then rm -f "$f"; fi
          new="${shellJsonHash}"
          old="$(cat "$h" 2>/dev/null || true)"
          # Re-siembra si falta O si el seed del repo cambió (reproducibilidad).
          # Si existe y el seed NO cambió, se respeta lo editado en Nexus.
          if [ ! -f "$f" ] || [ "$old" != "$new" ]; then
            cp ${config.modules.desktop.caelestia.shellJsonPath} "$f"
            chmod u+w "$f"
          fi
          printf '%s\n' "$new" > "$h"
        '';
      };

      # --- Siembra de la foto de perfil ----------------------------------------
      # Mismo patrón que shell.json: se siembra si `~/.face` falta o si cambió
      # el seed del repo. Si existe y el seed no cambió, se respeta la foto que
      # el usuario eligió desde el dashboard (CUtils.copyFile escribe el archivo
      # real, no un symlink). Un clean install recupera esta foto sin buscarla.
      home.activation.caelestiaFaceSeed = {
        after = [ "writeBoundary" ];
        before = [ ];
        data = ''
          f="$HOME/.face"
          h="$HOME/.local/state/caelestia/.face-seed.sha256"
          mkdir -p "$(dirname "$h")"
          # Symlink a una generación vieja del store: fuera.
          if [ -L "$f" ]; then rm -f "$f"; fi
          new="${faceHash}"
          old="$(cat "$h" 2>/dev/null || true)"
          if [ ! -f "$f" ] || [ "$old" != "$new" ]; then
            cp ${faceImage} "$f"
            chmod u+w "$f"
          fi
          printf '%s\n' "$new" > "$h"
        '';
      };

      # Reproducibilidad de la paleta: el esquema cyberpunk vive en el overlay
      # de caelestia-cli (read-only) y `scheme set` lo persiste en estado de
      # usuario, que NO se comparte entre hosts ni sobrevive a un borrado de
      # ~/.local/state. Se RE-APLICA en cada switch: comparar solo el nombre no
      # basta, porque si cambia el contenido del esquema (p.ej. el primary) el
      # nombre sigue siendo cyberpunk y el estado quedaría con la paleta vieja.
      # ponytail: fija cyberpunk a propósito; si se quisieran esquemas
      # dinámicos, basta quitar este activation.
      home.activation.caelestiaCyberpunkScheme = {
        after = [ "writeBoundary" ];
        before = [ ];
        data = ''
          # Store path EXACTO del CLI del repo: `caelestia` del PATH puede ser
          # el stock de nixpkgs (sin el esquema cyberpunk inyectado) y dejaba
          # el estado viejo/negro. El `scheme set` hace early-return si el
          # nombre ya coincide, así que se borra el estado para forzar la
          # reescritura cuando cambia la paleta del overlay.
          cli=${pkgs.caelestia-cli}/bin/caelestia
          state="''${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/scheme.json"
          marker="$HOME/.local/state/caelestia/.scheme-cli"
          # Solo re-aplicar si cambió el CLI (rebuild) o falta el estado. En un
          # boot normal se evita el `caelestia scheme set` (~3 s de activación).
          if [ -x "$cli" ] && { [ "$(cat "$marker" 2>/dev/null)" != "$cli" ] || [ ! -f "$state" ]; }; then
            mkdir -p "$(dirname "$state")" "$(dirname "$marker")"
            rm -f "$state"
            "$cli" scheme set -n cyberpunk >/dev/null 2>&1 || true
            printf '%s\n' "$cli" > "$marker"
          fi
        '';
      };
    };

    # El lock de Caelestia (WlSessionLock) usa sus propias unidades PAM en
    # assets/pam.d/{passwd,fprint,howdy}, NO /etc/pam.d. Pero el fprint tiene
    # una trampa conocida del repo (README): con services.fprintd.enable,
    # security.pam.services.<name>.fprintAuth defaulta a true. Eso solo afecta
    # a los servicios de /etc/pam.d (login/sddm/sudo/hyprlock), no al lock del
    # shell, así que no se toca aquí.
  };
}
