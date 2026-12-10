# ComfyUI con ROCm para la RX 7600 (pc). Genera video local (Wan 2.2 5B) sin
# depender de APIs pagas. Solo se importa desde hosts/pc: la laptop usa iGPU y
# ROCm no la cubre igual.
#
# Diseño a prueba de ROCm:
#   - El servicio NO arranca solo en el boot (WantedBy vacío). Se levanta con
#     `systemctl --user start comfyui` o con `comfyui-ensure`.
#   - Antes de arrancar, un wrapper verifica que torch vea la GPU. Si ROCm se
#     rompe en un update, ComfyUI se niega a arrancar en vez de caer a CPU y
#     clavar los 16 hilos.
#   - CPUQuota/Nice/MemoryMax: aun si algo se cae a CPU, no puede comerse el
#     escritorio.
{ config, pkgs, lib, ... }:

let
  cfg = config.modules.apps.comfyui;

  # nixpkgs trae torch con rocmSupport como atributo aparte (torchWithRocm).
  # ComfyUI arma su pythonEnv con withPackages, asi que hay que reemplazar torch
  # dentro del set; se hace sobre `super` para no recursar (torchWithRocm se
  # define sobre self.torch).
  comfyuiRocm = pkgs.comfyui.override {
    python3 = pkgs.python3.override {
      packageOverrides = _self: super: {
        torch = super.torch.override {
          rocmSupport = true;
          cudaSupport = false;
          triton = super.triton-no-cuda;
        };
      };
    };
  };

  # Falla rapido si ROCm no ve la GPU. El import de torch tarda ~2s, pero evita
  # el peor caso: un update deja el kernel/ROCm desalineado y ComfyUI se come
  # la maquina generando en CPU a 16 hilos.
  comfyuiGpu = pkgs.writeShellApplication {
    name = "comfyui";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      if ! ${comfyuiRocm.pythonEnv}/bin/python -c 'import torch,sys; sys.exit(0 if torch.cuda.is_available() else 1)' 2>/dev/null; then
        echo "comfyui: ROCm no detecta la GPU (torch.cuda.is_available() = false)." >&2
        echo "comfyui: no arranco en CPU para no clavar el host. Revisa 'rocminfo' o rollea la generacion." >&2
        exit 1
      fi
      exec ${lib.getExe comfyuiRocm} "$@"
    '';
  };

  # Levanta el servicio si no esta arriba y espera a que responda la API.
  comfyuiEnsure = pkgs.writeShellApplication {
    name = "comfyui-ensure";
    runtimeInputs = [ pkgs.curl pkgs.systemd ];
    text = ''
      if curl -fsS --max-time 2 http://127.0.0.1:8188/system_stats >/dev/null 2>&1; then
        exit 0
      fi
      systemctl --user start comfyui
      for _ in $(seq 1 90); do
        if curl -fsS --max-time 2 http://127.0.0.1:8188/system_stats >/dev/null 2>&1; then
          exit 0
        fi
        sleep 1
      done
      echo "comfyui-ensure: el servicio no respondio en 90s" >&2
      exit 1
    '';
  };
in
{
  options.modules.apps.comfyui.enable = lib.mkEnableOption "ComfyUI local con ROCm";

  config = lib.mkIf cfg.enable {
    home.packages = [
      comfyuiGpu
      comfyuiEnsure
      # realesrgan-ncnn-vulkan NO va aca: ya viene en modules/apps/media.nix
      # (paquete del sistema en pc y laptop), con los modelos x4plus/anime.
    ];

    # Servicio de usuario en loopback. Los modelos viven en
    # ~/.local/share/comfyui/models (el patch de nixpkgs mueve --base-directory
    # a XDG_DATA_HOME), asi que sobreviven a los rebuilds.
    systemd.user.services.comfyui = {
      Unit = {
        Description = "ComfyUI (ROCm, Wan 2.2)";
        After = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${comfyuiGpu}/bin/comfyui --listen 127.0.0.1 --port 8188 --preview-method none";
        Environment = [
          # Evita la fragmentacion del allocator de HIP en clips largos.
          "PYTORCH_HIP_ALLOC_CONF=expandable_segments:True"
        ];
        # Aunque el wrapper ya bloquea el modo CPU, si algo se degrada el
        # cgroup lo mantiene educado: nunca mas de 8 nucleos ni prioridad alta.
        CPUQuota = "800%";
        Nice = 10;
        IOSchedulingClass = "idle";
        MemoryMax = "48G";
        Restart = "on-failure";
        RestartSec = 5;
      };
      # Sin WantedBy: no arranca en el boot. Se levanta a pedido
      # (`comfyui-ensure` o systemctl --user start comfyui).
      Install.WantedBy = [ ];
    };
  };
}
