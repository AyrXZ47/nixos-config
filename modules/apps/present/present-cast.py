#!/usr/bin/env python3
"""Cliente Cast mínimo: habla directo con el receptor por IP (sin mDNS ambiguo).

Uso: present-cast.py {play|stop|status} <ip> [url]

- play: manda LOAD con streamType LIVE y contentType HLS. Es el único camino
  que el Default Media Receiver acepta de forma confiable para un vivo; GND
  manda Matroska y los receptores lo cancelan (ver README).
- stop: corta el media, sin tocar el resto de la TV.
- status: imprime el playerState para el watchdog.

La salida es JSON de una línea. Nunca imprime trazas de pychromecast salvo que
PYDEBUG=1 (el watchdog no necesita ruido).
"""
import json
import os
import sys
import time

import pychromecast

CONTENT_TYPE = "application/vnd.apple.mpegurl"
MEDIA_RECEIVER = "CC1AD845"  # Default Media Receiver


def emit(**kw):
    print(json.dumps(kw))
    sys.stdout.flush()


def wait_playback(mc, seconds):
    state = "UNKNOWN"
    deadline = time.time() + seconds
    while time.time() < deadline:
        state = mc.status.player_state
        if state in ("PLAYING", "BUFFERING"):
            break
        time.sleep(0.5)
    return state


def wake(cast):
    """Reinicia la app receptora: es lo único que despierta a un Android TV."""
    try:
        cast.quit_app()
    except Exception:  # noqa: BLE001
        pass
    time.sleep(2)
    try:
        cast.start_app(MEDIA_RECEIVER)
    except Exception:  # noqa: BLE001
        pass
    time.sleep(3)
    try:
        cast.wait(timeout=8)
    except Exception:  # noqa: BLE001
        pass


def main():
    if len(sys.argv) < 3:
        emit(ok=False, error="uso: present-cast.py {play|stop|status} <ip> [url]")
        return 2

    action, ip = sys.argv[1], sys.argv[2]
    url = sys.argv[3] if len(sys.argv) > 3 else None

    try:
        casts, browser = pychromecast.get_chromecasts(known_hosts=[ip], timeout=8)
    except Exception as exc:  # noqa: BLE001
        emit(ok=False, error=f"discovery: {exc}")
        return 1

    try:
        if not casts:
            emit(ok=False, error=f"no responde un Chromecast en {ip}")
            return 1
        cast = casts[0]
        cast.wait(timeout=8)
        mc = cast.media_controller

        if action == "play":
            # Si no hay app receptora viva, el equipo está dormido: reiniciarla
            # ANTES del LOAD ahorra los 5s de espera del camino lento.
            if cast.status.app_id != MEDIA_RECEIVER:
                wake(cast)
                mc = cast.media_controller
            mc.play_media(url, CONTENT_TYPE, stream_type="LIVE")
            state = wait_playback(mc, 6)
            if state not in ("PLAYING", "BUFFERING"):
                # Un receptor de Android TV se duerme y deja de aceptar media
                # aunque siga respondiendo al canal de control (el ONN lo hace
                # a los pocos minutos). Reiniciar la app receptora lo despierta;
                # reenviar el LOAD a secas no alcanza.
                wake(cast)
                mc = cast.media_controller
                mc.play_media(url, CONTENT_TYPE, stream_type="LIVE")
                state = wait_playback(mc, 10)
            emit(ok=state in ("PLAYING", "BUFFERING", "LOADING"),
                 name=cast.name, state=state, idle=mc.status.idle_reason)
        elif action == "stop":
            mc.stop()
            emit(ok=True, name=cast.name)
        elif action == "status":
            # El media status llega por push; al conectar todavía no está.
            state = "UNKNOWN"
            deadline = time.time() + 4
            while time.time() < deadline:
                state = mc.status.player_state
                if state != "UNKNOWN":
                    break
                time.sleep(0.5)
            emit(ok=True, name=cast.name, state=state,
                 idle=mc.status.idle_reason, content=mc.status.content_id)
        else:
            emit(ok=False, error=f"acción desconocida: {action}")
            return 2
    except Exception as exc:  # noqa: BLE001
        emit(ok=False, error=f"{action}: {exc}")
        return 1
    finally:
        try:
            pychromecast.discovery.stop_discovery(browser)
        except Exception:  # noqa: BLE001
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
