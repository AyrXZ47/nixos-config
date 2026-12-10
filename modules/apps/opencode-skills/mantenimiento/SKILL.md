---
name: mantenimiento
description: >
  Protocolo completo de mantenimiento de los hosts NixOS: actualizar, rebuild,
  GC, poda de generaciones, optimise, TRIM/scrub, SMART y limpieza atómica de
  tmp, cachés, papelera y huérfanos en todos los hosts online. Usala cuando el
  usuario diga "mantenimiento", "dale mantenimiento a mis hosts", "protocolo de
  mantenimiento", "limpiá todo", "actualizá todo", "deploy full" o cuando hayan
  pasado 15-30 días del último ritual.
---

# Mantenimiento de hosts

Un solo prompt basta: "dale mantenimiento a mis hosts". Esta skill ejecuta el
ritual completo desde el host donde estés (pc o laptop) sobre **todos** los
hosts del flake. La nota canónica es `~/Sync/Notes/PC & AI/Nix.md`; si algo no
coincide, manda el código de `modules/` y esa nota se actualiza.

## Reglas duras

- **Commit antes de rebuild.** Nunca `nixos-rebuild`/`deploy` con el árbol
  sucio. El repo es la fuente del estado; si el cambio no está commiteado, no
  existe.
- **Firmware no se flashea.** `fwupd` solo lista. Al final se le pasan al
  humano los comandos exactos. Un corte a mitad de flash no lo cubre el
  rollback de NixOS.
- **No tocar bytes que no son tuyos.** La limpieza borra solo lo regenerable
  (tmp viejo, cachés, papelera, journal). No se corre `fwupdmgr update`, no se
  editan generaciones a mano ni `hardware-configuration.nix`.
- **Un solo escritor del repo.** Si otra sesión está trabajando, no compitas:
  avisá y esperá.
- **Obsidian se toca cerrado.** Los plugins se actualizan desde
  Settings > Community plugins, con Obsidian cerrado; el agente avisa, no lo
  hace por API.

## Pasos

1. **Estado previo.** `cd ~/workspaces/nixos-config && git status`. Si hay
   cambios sin commit, commitealos primero (conventional commit) o preguntá si
   no son tuyos. Después `git pull --ff-only`.

2. **Actualizar inputs.** `nix flake update`. Es lo único que avanza
   `flake.lock`; nada automático lo hace.

3. **Evaluar los 4 hosts.** `nix flake check`. Si falla, pará y arreglá antes
   de tocar hosts.

4. **Commitear y pushear el lockfile** si cambió:
   `git add -A && git commit -m "chore(update): bump inputs" && git push`.

5. **Ritual en todos los hosts online**:

   ```
   mantenimiento-fleet full
   ```

   Corre en paralelo y sin TTY: `git pull --ff-only` + `nix flake check` +
   `sudo mantenimiento upgrade` + `sudo mantenimiento all` + `fwupd` (lista).
   `all` incluye: TRIM, scrub btrfs, poda a 3 generaciones, GC, optimise,
   SMART corto y **limpieza atómica** (journal >30d; `/tmp` >2d y `/var/tmp`
   >7d, sin tocar archivos abiertos ni `/tmp/opencode`; papelera; thumbnails
   >30d; `uv`/`npm`/`pnpm` prune; `~/.cache/uv` huérfano si `uv` no está).
   Los hosts apagados salen `SKIP`, no es error.

6. **Leer y reportar.** Logs en `/tmp/mantenimiento-fleet-<fecha>/<host>.log`.
   Reportar por host: `OK`/`SKIP`/`FAIL`, generación nueva, espacio liberado,
   resultado de scrub/SMART y `fwupd`. Si un host falló, decí por qué y qué
   comando queda pendiente.

7. **Firmware pendiente (humano).** Si `fwupd` lista updates, entregar la lista
   exacta, un comando por línea, indicando el host:
   `ssh yovick@nixos-<host> sudo fwupdmgr update`. No ejecutarlo.

8. **Obsidian (solo hosts con GUI).** Recordar actualizar plugins desde
   Settings > Community plugins, con Obsidian cerrado.

9. **nix-on-droid (teléfono).** No es remoto (sin sshd; lo administra
   Android): si toca, dejar los dos comandos del ritual para correr en el
   teléfono.

10. **Dejar constancia.** Agregar una entrada fechada al final de
    `~/Sync/Notes/PC & AI/Nix.md` con: fecha, hosts y generaciones, espacio
    liberado, SMART/scrub, pendientes y commits. Esa nota es la memoria; la
    próxima sesión lee eso, no un task completado.

## Atajos

- `sudo mantenimiento audit` — estado sin tocar nada (incluye tamaño de tmp y
  cachés).
- `sudo mantenimiento gc` — poda a las 3 generaciones más nuevas + GC (política
  normal de los hosts).
- `sudo mantenimiento purge` — deja solo la generación actual; sin rollback.
- `sudo mantenimiento limpieza` — solo la limpieza atómica.
- `deploy <host>` — solo rebuild de un host (no limpia, no actualiza inputs).
- `mantenimiento-fleet status|audit|upgrade|all|fwupd` — por etapa.
- Si el fleet no llega a un host: `tailscale status`, claves SSH en
  `modules/core/user.nix`, y `SKIP` no se fuerza.

## Verificación

Después del ritual, `nix flake check` debe seguir OK y `git status` limpio. Si
se tocó código de mantenimiento, el criterio es: `mantenimiento all` corre sin
error, `mantenimiento-fleet full` da `OK` en pc y laptop, y la limpieza es
idempotente (correrla dos veces no rompe nada).
