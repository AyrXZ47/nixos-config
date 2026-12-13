---
name: mantenimiento
description: >
  Protocolo completo de mantenimiento de los hosts NixOS: actualizar, rebuild,
  GC, poda a 3 generaciones, optimise, TRIM/scrub, SMART, limpieza atómica
  (incluido /tmp y /var/tmp) y auditoría de huérfanos (cero flatpak, cero
  .bak/backups, cero carpetas de software no instalado) en todos los hosts
  online. Usala cuando el usuario diga "mantenimiento", "dale mantenimiento a
  mis hosts", "protocolo de mantenimiento", "limpiá todo", "actualizá todo",
  "deploy full" o cuando hayan pasado 15-30 días del último ritual.
---

# Mantenimiento de hosts

Un solo prompt basta: "dale mantenimiento a mis hosts". Esta skill ejecuta el
ritual completo desde el host donde estés (pc o laptop) sobre **todos** los
hosts del flake. La nota canónica es `~/Cyberdeck/Relic/Netwatch/Nix.md`; si algo no
coincide, manda el código de `modules/` y esa nota se actualiza.

## Política fija (desde 2026-12-09)

- **Máximo 3 generaciones system por host.** `mantenimiento gc` poda a las 3
  más nuevas y hace GC. `mantenimiento purge` deja solo la actual y es la
  opción nuclear para "como recién instalado"; no es la rutina.
- **Cero flatpak.** No se instala y no se deja rastro: `mantenimiento
  limpieza` borra `/var/lib/flatpak`, `/var/cache/flatpak` y los
  `~/.local/share/flatpak`, `~/.config/flatpak`, `~/.cache/flatpak` y
  `~/.var/app` de cada usuario si el binario no existe. El binario no está en
  PATH; la libflatpak que arrastra `xdg-desktop-portal` no se considera
  instalación y no se parchea (rompería portales).
- **Cero `.bak`, `.old`, `.orig`, `*~`, papelera y backups de software no
  usado.** Los documentos personales no se tocan. `~/Cyberdeck/.stversions` SÍ se
  conserva: es el versionado de Syncthing (staggered 30 días, cleanup horario).
  No se borra a mano; si crece, se baja la retención en `syncthing.nix`.
- **Cero carpetas/cachés de software no instalado.** Antes de borrar, se
  verifica que la app no esté instalada; la data de apps vivas no se borra.
- **Cero archivos/carpetas tmp viejos.** `mantenimiento limpieza` poda `/tmp`
  >2 días y `/var/tmp` >7 días, sin tocar `/tmp/opencode`, sockets
  X/ICE/XIM/font ni `systemd-private-*`.
- **No tocar archivos personales** (`Documents`, `Downloads`, `Pictures`,
  `Music`, `Videos`, `Cyberdeck/Relic`) ni la data de apps que sí están instaladas.
- **Un solo escritor del repo.** Si otra sesión está trabajando, no compitas:
  avisá y esperá.
- **Firmware no se flashea.** `fwupd` solo lista; el `fwupdmgr update` lo corre
  el humano.
- **Obsidian se toca cerrado.** Los plugins se actualizan desde
  Settings > Community plugins; el agente avisa, no lo hace por API.

## Pasos

1. **Estado previo.** `cd ~/workspaces/nixos-config && git status`. Si hay
   cambios sin commit, commitealos (conventional commit) o preguntá si no son
   tuyos. Después `git pull --ff-only`.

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
   >30d; `uv`/`npm`/`pnpm` prune; `~/.cache/uv` huérfano si `uv` no está;
   flatpak sin rastros si no está instalado). Los hosts apagados salen `SKIP`.

6. **Auditoría de huérfanos (obligatoria).** En cada host online:

   ```
   python3 ~/workspaces/nixos-config/scripts/audit-huerfanos.py
   ```

   Revisar los `????` (pueden ser servicios del sistema). Borrar solo
   carpetas/cachés de apps que ya no están; nunca data de apps instaladas ni
   archivos personales. El auditor también reporta `.bak/.old/.orig`, restos
   por nombre de vendor, `.desktop` muertos e IDs de MIME inexistentes.
   Cerrar con `sudo mantenimiento gc` para dejar máximo 3 generaciones.

7. **Leer y reportar.** Logs en `/tmp/mantenimiento-fleet-<fecha>/<host>.log`.
   Reportar por host: `OK`/`SKIP`/`FAIL`, generación nueva, espacio liberado,
   resultado de scrub/SMART, `fwupd` y resultado del auditor. Si un host falló,
   decí por qué y qué comando queda pendiente.

8. **Firmware pendiente (humano).** Si `fwupd` lista updates, entregar la lista
   exacta, un comando por línea, indicando el host:
   `ssh yovick@nixos-<host> sudo fwupdmgr update`. No ejecutarlo.

9. **Obsidian (solo hosts con GUI).** Recordar actualizar plugins desde
   Settings > Community plugins, con Obsidian cerrado.

10. **nix-on-droid (teléfono).** No es remoto (sin sshd; lo administra
    Android): si toca, dejar los dos comandos del ritual para correr en el
    teléfono.

11. **Dejar constancia.** Agregar una entrada fechada al final de
    `~/Cyberdeck/Relic/Netwatch/Nix.md` con: fecha, hosts y generaciones, espacio
    liberado, SMART/scrub, resultado del auditor, pendientes y commits. Esa nota
    es la memoria; la próxima sesión lee eso, no un task completado.

## Atajos

- `sudo mantenimiento audit` — estado sin tocar nada (incluye tamaño de tmp y
  cachés).
- `sudo mantenimiento gc` — poda a las 3 generaciones más nuevas + GC (política
  normal de los hosts).
- `sudo mantenimiento purge` — deja solo la generación actual; sin rollback.
- `sudo mantenimiento limpieza` — limpieza atómica + flatpak sin rastros.
- `python3 scripts/audit-huerfanos.py` — auditoría de huérfanos; solo reporta.
- `deploy <host>` — solo rebuild de un host (no limpia, no actualiza inputs).
- `mantenimiento-fleet status|audit|upgrade|all|fwupd` — por etapa.
- Si el fleet no llega a un host: `tailscale status`, alias SSH en
  `~/.ssh/config`, claves en `modules/core/user.nix`, y `SKIP` no se fuerza.

## Verificación

Después del ritual, `nix flake check` debe seguir OK, `git status` limpio, el
auditor debe dar **0** `.bak`/`.old`, **0** restos por vendor, **0** `.desktop`
muertos y **0** MIME muertos, y cada host debe tener **≤3 generaciones**. Si se
tocó código de mantenimiento, `mantenimiento all` y `mantenimiento limpieza`
deben correr sin error e ser idempotentes.
