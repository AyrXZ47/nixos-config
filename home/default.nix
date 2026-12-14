{ config, pkgs, lib, ... }:

{
  # Solo lo común a los 4 hosts. Lo de escritorio vive en modules/apps/desktop.nix
  # (pc/laptop/vm) y lo de Mixxx en modules/apps/media.nix (pc/laptop).
  imports = [
    ../modules/apps/shell.nix
    ../modules/apps/tts.nix
    ../modules/apps/kitty.nix
    ../modules/apps/neovim.nix
    ../modules/apps/fastfetch.nix
    ../modules/apps/git.nix
    ../modules/apps/pi.nix
    ../modules/apps/opencode.nix
    ../modules/apps/deploy.nix
    ../modules/apps/fleet.nix
  ];

  home.username = "yovick";
  home.homeDirectory = "/home/yovick";
  home.stateVersion = "26.05";

  # Brave es el único navegador del sistema; lo usan las TUIs y xdg-open.
  home.sessionVariables.BROWSER = "brave";

  xdg.userDirs = {
    enable = true;
    pictures = "${config.home.homeDirectory}/Pictures";
  };

  home.file."Pictures/Screenshots/.keep".text = "";

  # Mixxx: mapping corregido del Numark Mixtrack Pro. El original de 2.5.6
  # llama engine.beginTimer() con el resultado de doFlash() en vez de una
  # función (Numark-Mixtrack-Pro-scripts.js:223), lo que llena el log de
  # "Invalid timer callback" y deja LEDs/timers rotos. Mixxx lee los mappings
  # de usuario de ~/.mixxx/controllers/ (no ~/.local/share/mixxx/). Se instala
  # ahí; en Mixxx: Preferences → Controllers → "Numark MixTrack Pro (fixed)".
  home.file.".mixxx/controllers/Numark MixTrack Pro (fixed).midi.xml".source =
    ../modules/apps/mixxx/Numark-Mixtrack-Pro-fixed.midi.xml;
  home.file.".mixxx/controllers/Numark-Mixtrack-Pro-fixed-scripts.js".source =
    ../modules/apps/mixxx/Numark-Mixtrack-Pro-fixed-scripts.js;

  # Estilo neón de mplcyberpunk aplicado a TODAS las gráficas de matplotlib
  # (matplotlib carga este rc automáticamente en cada import). El contenido es
  # el stylesheet cyberpunk.mplstyle; .source = se versiona como asset.
  xdg.configFile."matplotlib/matplotlibrc".source = ../assets/matplotlib/matplotlibrc;

  # Rust: rustup en NixOS usa un linker lld "self-contained" cuyo shim
  # (~/.rustup/.../bin/gcc-ld/ld.lld) hardcodea el store path de la derivación
  # de rustup que instaló el toolchain. Al bumpear rustup en nixpkgs ese path
  # se GC-ea y todo `cargo build` nativo falla con "ld-wrapper.sh: No such file
  # or directory" (collect2 exit 127). Forzar bfd (el linker del gcc-wrapper de
  # Nix, que no tiene shim) esquiva el shim roto sin depender de ningún store path.
  # Cargo solo lee $CARGO_HOME/config.toml (~/.cargo); ~/.config/cargo NO.
  # ponytail: techo conocido — bfd en vez del lld self-contained (algo más lento
  # en builds enormes); quitar cuando nixpkgs arregle el shim de rustup.
  home.file.".cargo/config.toml".text = ''
    [target.x86_64-unknown-linux-gnu]
    rustflags = ["-C", "link-arg=-fuse-ld=bfd"]
  '';

  programs.home-manager.enable = true;

  home.packages = with pkgs; [
    _1password-cli
    btop
    fd
    gh
    # `gio` (glib) es el comando que usa Electron para mandar a la papelera en
    # Linux fuera de KDE/GNOME. Sin él, Obsidian falla con "Failed to move to
    # the system trash". gvfs no hace falta para el trash local de /home.
    glib
    ripgrep
    unzip
    wget
    yt-dlp
  ];
}
