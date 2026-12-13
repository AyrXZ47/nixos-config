---
description: Ritual completo de mantenimiento en todos los hosts online
---

Cargá la skill `mantenimiento` y ejecutá el protocolo completo, en orden:
actualizá inputs, `nix flake check`, commiteá y pusheá, corré
`mantenimiento-fleet full`, leé los logs y reportá por host (generación,
espacio liberado, scrub/SMART, firmware pendiente). No flashes firmware: dejá
los comandos para el humano. Al final, agregá la entrada fechada en
`~/Cyberdeck/Relic/Netwatch/Nix.md`.
