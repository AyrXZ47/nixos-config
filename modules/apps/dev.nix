# Toolchains de desarrollo para pc/laptop: Python científico, Rust/Dioxus y
# MongoDB. No se importa en server ni vm.
{ config, pkgs, lib, ... }:

{
  imports = [
    ./python.nix
    ./rust-dev.nix
  ];

  environment.systemPackages = with pkgs; [
    # mongodb-tools: mongodump/mongorestore/mongoexport para respaldar y
    # verificar la base de PIGNUS (Atlas M0 no incluye backups: el dump
    # nocturno es la única red).
    mongodb-tools

    # IA local: llama.cpp con Vulkan (RADV en la RX 7600), sin daemon ni
    # CUDA. El modelo y los envoltorios viven en modules/apps/shell.nix
    # (`qwen4` levanta llama-server, `bajar-qwen4` baja/retoma el GGUF).
    # Ojo: `llama-cpp` a secas es la variante CPU; esta es la que usa la GPU.
    llama-cpp-vulkan
  ];

  # Ollama RETIRADO (2026-12-10). Evaluacion:
  #  - `ollama list` vacio y ~/.ollama inexistente: no habia un solo modelo
  #    descargado en la pc. El servicio llevaba un dia arriba sin uso.
  #  - Ningun consumidor real: pdf2md extrae texto con pymupdf, no hace OCR;
  #    Obsidian Copilot puede apuntar a cualquier endpoint OpenAI-compatible.
  #  - Ollama ES llama.cpp + un daemon/gestor de modelos. Para los mismos
  #    pesos/quant el decode es practicamente el mismo; lo que cambia es el
  #    overhead de API, el modelo siempre caliente y la gestion de descargas.
  # Si vuelve la IA local: `llama-cpp-vulkan` (RADV en la RX 7600) y GGUF
  # directo de Hugging Face (`llama-server -hf <repo>:<quant>`), sin daemon
  # permanente. Medir antes de volver a meter un servicio de 8 GiB de VRAM.
  #
  # VOLVIÓ (2026-12-13) por pedido explícito: Qwen4-35B-A3B abliterated, ver
  # `qwen4` en shell.nix. Sigue sin daemon: el proceso se levanta a mano y
  # muere con Ctrl-C. Ollama no hizo falta ni ahora.
}
