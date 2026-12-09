{ config, pkgs, lib, ... }:

{
  nixpkgs.config.allowUnfree = true;
  # El update completo (nixpkgs 2026-11-03) marca EOL a pybars3, que el repo
  # sigue usando a proposito por kikit (KiCad). Se permite hasta migrar; sin
  # esto el sistema ni siquiera evalua.
  nixpkgs.config.permittedInsecurePackages = [
    "python3.14-pybars3-0.9.7"
    # ventoy: nixpkgs lo marca insecure porque el release trae binarios
    # precompilados (busybox, shim, grub) que no se reconstruyen desde fuente ni
    # se pueden auditar (NixOS/nixpkgs#404663). Se permite a proposito: es la
    # unica herramienta que arma una USB multiboot copiando ISOs, sin reescribir
    # la memoria en cada instalacion. Va con version fija: si `nix flake update`
    # sube ventoy, hay que actualizar esta linea.
    "ventoy-1.1.18"
  ];

  users.users.yovick = {
    isNormalUser = true;
    description = "Yovick RZ";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "i2c" "input" ];
    shell = pkgs.zsh;
    ignoreShellProgramCheck = true;
    # Clave de la laptop declarada en el repo: el pc tenia solo una clave
    # vieja y `deploy pc` fallaba con Permission denied. Asi cualquier host
    # reconstruido acepta a la laptop sin editar ~/.ssh/authorized_keys a mano.
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGQCn6Vxhsc7fmojHce1DvqYiweZ9fs/kwWcq0c0yLlL yovick@nixos-laptop"
      # Clave actual del pc (regenerada en la instalación limpia del 2026-12-03;
      # reemplaza a la vieja que quedó declarada hasta 2026-12-09).
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDO3wz7J80Vb5KdKbWrH2h3qb5OLfqA1XJWzpWBbKff0 yovick@nixos-pc"
    ];
    # El password inicial lo pone ./bootstrap.sh con `chpasswd` después del
    # primer switch. Así la evaluación del flake queda pura: no se lee ningún
    # archivo fuera del store y `nixos-rebuild` ya no necesita `--impure`.
  };

  environment.pathsToLink = [ "/share/applications" "/share/xdg-desktop-portal" ];

  home-manager.backupFileExtension = "bak";

  security.sudo.wheelNeedsPassword = true;
}
