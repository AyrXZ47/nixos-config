{ pkgs, ... }:

let
  # MPRIS falso de Mixxx: Mixxx 2.5.6 no expone org.mpris.MediaPlayer2.mixxx
  # (verificado: sin bus, sin strings en el binario, sin bridge mantenido). En
  # vez de parchearlo, publicamos nosotros el servicio en el bus de sesion con
  # las interfaces estandar para que Caelestia lo vea como reproductor activo:
  # caratula del track (mpris:artUrl, Caelestia la lee en Players.qml) y
  # bongocat (isPlaying) en el dashboard.
  #
  # Titulo/artista reales: Mixxx escribe "<Artist> - <Title> | Mixxx" en el
  # titulo de su ventana (mixxxmainwindow.cpp: slotUpdateWindowTitle) y la barra
  # de Caelestia pinta ese mismo dato (Hypr.activeToplevel.title). Se reusa
  # (via `hyprctl -j clients`) para que el panel de media muestre la pista.
  #
  # Caratula: sale de la imagen embebida en el archivo que Mixxx tiene abierto
  # (los fds de su proceso, uno por deck). No hay DB ni red de por medio: si el
  # archivo no trae imagen, se cae al logo de Mixxx.
  #
  # ponytail: techo conocido = heuristica de PipeWire + scraping del titulo de
  # ventana. El estado se deduce del state del nodo Stream/Output/Audio cuyo
  # nombre contenga "mixxx" (el wrapper de media.nix lo expone como
  # "PipeWire ALSA [.mixxx-wrapped]"); el titulo solo aparece cuando Mixxx lo
  # actualiza (pista cargada/reproduciendose). La posicion sale del offset del
  # archivo abierto (el titulo no cambia en un seek/restart). Los metodos de
  # control son no-op porque Mixxx 2.5.6 no tiene API remota. Solo lectura
  # (pw-dump + hyprctl + /proc); sin tocar el audio. Si algun dia Mixxx expone
  # MPRIS nativo (PR upstream #15754), borrar este modulo.
  mixxxMpris = pkgs.writers.writePython3Bin "mixxx-mpris" {
    libraries = [
      pkgs.python3Packages.pydbus
      pkgs.python3Packages.pygobject3
      pkgs.python3Packages.mutagen
    ];
  } ''
    import bisect
    import hashlib
    import json
    import os
    import subprocess
    import threading
    import time
    import urllib.parse
    import urllib.request

    import mutagen
    import pydbus
    from pydbus.generic import signal
    from gi.repository import GLib

    BUS_NAME = "org.mpris.MediaPlayer2.mixxx"
    OBJECT_PATH = "/org/mpris/MediaPlayer2"
    TRACK_ID = "/org/mpris/MediaPlayer2/mixxx"
    FALLBACK_ART_URL = (
        "file:///run/current-system/sw/share/icons/hicolor/256x256/apps/mixxx.png"
    )
    COVER_DIR = os.path.expanduser("~/.cache/mixxx-mpris")
    # Extensiones que Mixxx abre como pista: solo esos fds cuentan.
    AUDIO_EXTS = (
        ".opus", ".ogg", ".mp3", ".flac", ".m4a", ".mp4", ".wav", ".aiff",
        ".aif", ".wma",
    )
    FFMPEG = "${pkgs.ffmpeg}/bin/ffmpeg"  # noqa: E501 (store path)
    FFPROBE = "${pkgs.ffmpeg}/bin/ffprobe"  # noqa: E501 (store path)

    # Duración "desconocida" en microsegundos: > INT_MAX segundos, el umbral con
    # el que Caelestia omite `duration` al pedir letras (y pinta "--:--").
    UNKNOWN_LENGTH_US = 2147483648 * 1_000_000

    NODE_XML = """
    <node>
      <interface name="org.mpris.MediaPlayer2">
        <property name="CanQuit" type="b" access="read"/>
        <property name="CanRaise" type="b" access="read"/>
        <property name="HasTrackList" type="b" access="read"/>
        <property name="Identity" type="s" access="read"/>
        <property name="DesktopEntry" type="s" access="read"/>
        <property name="SupportedUriSchemes" type="as" access="read"/>
        <property name="SupportedMimeTypes" type="as" access="read"/>
      </interface>
      <interface name="org.mpris.MediaPlayer2.Player">
        <method name="Next"/>
        <method name="Previous"/>
        <method name="Pause"/>
        <method name="PlayPause"/>
        <method name="Stop"/>
        <method name="Play"/>
        <method name="Seek">
          <arg name="Offset" type="x" direction="in"/>
        </method>
        <method name="SetPosition">
          <arg name="TrackId" type="o" direction="in"/>
          <arg name="Position" type="x" direction="in"/>
        </method>
        <method name="OpenUri">
          <arg name="Uri" type="s" direction="in"/>
        </method>
        <property name="PlaybackStatus" type="s" access="read"/>
        <property name="LoopStatus" type="s" access="readwrite"/>
        <property name="Rate" type="d" access="readwrite"/>
        <property name="Shuffle" type="b" access="readwrite"/>
        <property name="Metadata" type="a{sv}" access="read"/>
        <property name="Volume" type="d" access="readwrite"/>
        <property name="Position" type="x" access="read"/>
        <property name="MinimumRate" type="d" access="read"/>
        <property name="MaximumRate" type="d" access="read"/>
        <property name="CanGoNext" type="b" access="read"/>
        <property name="CanGoPrevious" type="b" access="read"/>
        <property name="CanPlay" type="b" access="read"/>
        <property name="CanPause" type="b" access="read"/>
        <property name="CanSeek" type="b" access="read"/>
        <property name="CanControl" type="b" access="read"/>
        <signal name="Seeked">
          <arg name="Position" type="x"/>
        </signal>
      </interface>
    </node>
    """


    class MixxxMpris:
        # pydbus lee el XML de introspeccion de __doc__ (no de un docstring).
        __doc__ = NODE_XML

        # pydbus engancha estas senales a org.freedesktop.DBus.Properties y a
        # la interfaz Player.
        PropertiesChanged = signal()
        Seeked = signal()

        Identity = "Mixxx"
        DesktopEntry = "org.mixxx.Mixxx"
        CanQuit = False
        CanRaise = False
        HasTrackList = False
        SupportedUriSchemes = []
        SupportedMimeTypes = []

        LoopStatus = "None"
        Rate = 1.0
        Shuffle = False
        Volume = 1.0
        MinimumRate = 1.0
        MaximumRate = 1.0
        CanGoNext = False
        CanGoPrevious = False
        CanPlay = True
        CanPause = True
        CanSeek = False
        CanControl = True

        def __init__(self):
            self._status = "Stopped"
            self._title = "Mixxx"
            self._artist = ""
            self._album = ""
            self._length = UNKNOWN_LENGTH_US
            self._art = FALLBACK_ART_URL
            self._raw = None
            self._position_us = 0
            self._position_started = None
            # Posicion real: archivo abierto por Mixxx + indice byte->tiempo.
            self._path = None
            self._pid = None
            self._file_length = UNKNOWN_LENGTH_US
            self._index = None
            self._pending = None

        @property
        def PlaybackStatus(self):
            return self._status

        @property
        def Position(self):
            # Mixxx no tiene API remota. La posicion se ancla al offset real
            # del archivo abierto (ver sync_position), y entre polls se
            # interpola con un reloj monotono. En pausa se congela.
            pos = self._position_us
            if self._status == "Playing" and self._position_started is not None:
                pos += int((time.monotonic() - self._position_started) * 1_000_000)
            limit = (
                self._file_length
                if 0 < self._file_length < UNKNOWN_LENGTH_US
                else self._length
            )
            if 0 < limit < UNKNOWN_LENGTH_US:
                pos = min(pos, limit)
            return max(0, int(pos))

        @property
        def Metadata(self):
            metadata = {
                "mpris:trackid": GLib.Variant("o", TRACK_ID),
                "xesam:title": GLib.Variant("s", self._title),
                "mpris:artUrl": GLib.Variant("s", self._art),
                # Sin mpris:length, Quickshell reporta `length` = posición y
                # Caelestia manda una duración falsa -> lrclib /get da 404.
                "mpris:length": GLib.Variant("x", self._length),
            }
            if self._artist:
                metadata["xesam:artist"] = GLib.Variant("as", [self._artist])
            if self._album:
                metadata["xesam:album"] = GLib.Variant("s", self._album)
            return metadata

        # Mixxx no tiene API de control remoto: no-op para que los botones de
        # Caelestia no revienten.
        def Next(self):
            pass

        def Previous(self):
            pass

        def Pause(self):
            pass

        def PlayPause(self):
            pass

        def Stop(self):
            pass

        def Play(self):
            pass

        def Seek(self, Offset):
            pass

        def SetPosition(self, TrackId, Position):
            pass

        def OpenUri(self, Uri):
            pass

        def set_status(self, status):
            if status == self._status:
                return
            # Congela el reloj al pausar y lo reanuda al volver a Playing.
            if self._status == "Playing" and self._position_started is not None:
                self._position_us += int(
                    (time.monotonic() - self._position_started) * 1_000_000
                )
            self._position_started = (
                time.monotonic() if status == "Playing" else None
            )
            self._status = status
            self.PropertiesChanged(
                "org.mpris.MediaPlayer2.Player",
                {"PlaybackStatus": status},
                [],
            )

        def set_metadata(
            self, title, artist, album="", length=UNKNOWN_LENGTH_US,
            art=FALLBACK_ART_URL,
        ):
            if (title, artist) != (self._title, self._artist):
                # Pista nueva: la posición vuelve a cero y el reloj arranca
                # ahora (el poll puede llegar hasta 1 s tarde).
                self._position_us = 0
                self._position_started = (
                    time.monotonic() if self._status == "Playing" else None
                )
            if (title, artist, album, length, art) != (
                self._title,
                self._artist,
                self._album,
                self._length,
                self._art,
            ):
                self._title = title
                self._artist = artist
                self._album = album
                self._length = length
                self._art = art
                self.PropertiesChanged(
                    "org.mpris.MediaPlayer2.Player",
                    {"Metadata": self.Metadata},
                    [],
                )

        def update_track(self, raw):
            # Cachea por título crudo: una búsqueda en lrclib por pista, no por
            # cada tick del poll.
            if raw == self._raw:
                return
            self._raw = raw
            self._pending = None
            self._index = None
            if not raw:
                self._path = None
                self._file_length = UNKNOWN_LENGTH_US
                self.set_metadata("Mixxx", "")
                return
            title, artist = split_track(raw)
            pid = mixxx_pid()
            path = current_track_path(raw, artist, title, pid)
            self._path = path
            self._pid = pid
            # Los tags del archivo son mas confiables que el titulo de la
            # ventana: Mixxx lo corta con " - " y pierde artistas compuestos.
            f_artist, f_title, f_album, file_length = track_meta(path)
            artist = f_artist or artist
            title = f_title or title
            self._file_length = file_length or UNKNOWN_LENGTH_US
            canon = lrclib_lookup(title, artist, f_album, file_length)
            if canon:
                self.set_metadata(*canon)
            else:
                self.set_metadata(title, artist, f_album, self._file_length)
            # Indice de posicion y caratula en un hilo: ffprobe/ffmpeg pueden
            # tardar y bloquearian el loop de GLib (la metadata vieja quedaba
            # publicada).
            threading.Thread(
                target=self._load_track_assets, args=(raw, path), daemon=True
            ).start()

        def _load_track_assets(self, raw, path):
            GLib.idle_add(self._apply_index, raw, position_index(path))
            GLib.idle_add(self._apply_art, raw, cover_url(path))

        def _apply_index(self, raw, index):
            # Descarta el indice si la pista cambio mientras se construia.
            if raw != self._raw:
                return
            self._index = index

        def _apply_art(self, raw, art):
            # Descarta el resultado si la pista cambio mientras se extraia.
            if raw != self._raw or art == self._art:
                return
            self._art = art
            self.PropertiesChanged(
                "org.mpris.MediaPlayer2.Player",
                {"Metadata": self.Metadata},
                [],
            )

        def sync_position(self):
            # La posicion audible se deduce del archivo que Mixxx esta
            # leyendo: el offset del fd se mapea a tiempo con el indice de
            # paquetes. Detecta restarts/seeks (que el titulo de ventana no
            # cambia) y reancla el reloj; sin esto la letra seguia corriendo
            # tras reiniciar la pista.
            if not self._path or not self._index:
                return
            offset = file_pos(self._path, self._pid)
            if offset is None:
                return
            mapped = map_position(self._index, offset)
            clock = self.Position / 1_000_000
            now = time.monotonic()
            if abs(mapped - clock) > 5:
                # Un seek real persiste dos polls; los saltos del cache de
                # Mixxx (cues/loops) vuelven solos y se descartan.
                if self._pending is not None and abs(mapped - self._pending) <= 2:
                    self._pending = None
                    self._set_position(mapped, now)
                    self.Seeked(int(max(0, mapped) * 1_000_000))
                else:
                    self._pending = mapped
                return
            self._pending = None
            self._set_position(mapped, now)

        def _set_position(self, seconds, now):
            self._position_us = int(max(0.0, seconds) * 1_000_000)
            self._position_started = now if self._status == "Playing" else None


    def mixxx_states():
        try:
            raw = subprocess.run(
                ["pw-dump"],
                capture_output=True,
                text=True,
                timeout=5,
                check=True,
            ).stdout
            objects = json.loads(raw)
        except Exception:
            return []
        states = []
        for obj in objects:
            if obj.get("type") != "PipeWire:Interface:Node":
                continue
            props = (obj.get("info") or {}).get("props") or {}
            media_class = str(props.get("media.class", ""))
            # JACK (pipewire-jack) expone a Mixxx como nodo DSP "Duplex", sin
            # media.class de stream. Sin este caso el panel lo ve Stopped.
            is_output = "Output/Audio" in media_class
            is_jack = (
                props.get("media.category") == "Duplex"
                and props.get("node.name") == "Mixxx"
            )
            if not (is_output or is_jack):
                continue
            names = (
                props.get("application.name"),
                props.get("application.process.binary"),
                props.get("node.name"),
                props.get("node.description"),
            )
            if any("mixxx" in str(name).lower() for name in names):
                states.append((obj.get("info") or {}).get("state"))
        return states


    def hyprland_signature():
        # El servicio NO arranca en graphical-session.target: lo levanta el
        # wrapper de Mixxx (modules/apps/media.nix) para que solo exista
        # mientras hay un reproductor vivo. Tras un relogin de SDDM el user
        # manager puede no tener HYPRLAND_INSTANCE_SIGNATURE importada:
        # fallback = buscar el dir vivo bajo $XDG_RUNTIME_DIR/hypr.
        sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
        if sig:
            return sig
        runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        root = os.path.join(runtime, "hypr")
        try:
            names = sorted(
                os.listdir(root),
                key=lambda n: os.path.getmtime(os.path.join(root, n)),
                reverse=True,
            )
        except OSError:
            return None
        for name in names:
            try:
                with open(
                    os.path.join(root, name, "hyprland.lock"), encoding="utf-8"
                ) as lock:
                    pid = int(lock.readline().strip())
                os.kill(pid, 0)
            except (OSError, ValueError):
                continue
            return name
        return None


    def mixxx_window_title():
        # Título de la ventana de Mixxx ("Artist - Title | Mixxx"), el mismo
        # dato que pinta la barra de Caelestia. Se busca por clase y no por
        # ventana activa: funciona aunque Mixxx no tenga el foco.
        env = os.environ.copy()
        sig = hyprland_signature()
        if sig:
            env["HYPRLAND_INSTANCE_SIGNATURE"] = sig
        try:
            raw = subprocess.run(
                ["hyprctl", "-j", "clients"],
                capture_output=True,
                text=True,
                timeout=5,
                check=True,
                env=env,
            ).stdout
            clients = json.loads(raw)
        except Exception:
            return None
        for client in clients:
            if client.get("class") == "org.mixxx.Mixxx":
                return client.get("title") or None
        return None


    def split_track(raw):
        # "Artist - Title | Mixxx" -> ("Title", "Artist"); sin separador,
        # ("<lo que haya>", ""). Se corta el sufijo " | Mixxx" por la derecha.
        track = raw.rsplit(" | ", 1)[0].strip()
        if " - " in track:
            artist, _, name = track.partition(" - ")
            return name.strip(), artist.strip()
        return track, ""


    def mixxx_pid():
        # PID de Mixxx segun PipeWire. No hace falta matchear el nombre del
        # proceso: el nodo de audio que publica Mixxx y el cliente del mismo
        # bus comparten client.id, y el cliente trae application.process.id.
        try:
            raw = subprocess.run(
                ["pw-dump"],
                capture_output=True,
                text=True,
                timeout=5,
                check=True,
            ).stdout
            objects = json.loads(raw)
        except Exception:
            return None
        client_ids = set()
        for obj in objects:
            if obj.get("type") != "PipeWire:Interface:Node":
                continue
            props = (obj.get("info") or {}).get("props") or {}
            if "mixxx" in str(props.get("application.name", "")).lower():
                client_ids.add(props.get("client.id"))
        for obj in objects:
            if (
                obj.get("type") != "PipeWire:Interface:Client"
                or obj.get("id") not in client_ids
            ):
                continue
            props = (obj.get("info") or {}).get("props") or {}
            pid = props.get("application.process.id") or props.get(
                "pipewire.sec.pid"
            )
            if pid:
                return int(pid)
        return None


    def playing_files(pid):
        # Archivos de audio que Mixxx tiene abiertos: uno por deck cargado, no
        # solo el que suena. Se desambigua contra el titulo de la ventana.
        if not pid:
            return []
        try:
            fds = os.listdir("/proc/%d/fd" % pid)
        except OSError:
            return []
        files = []
        for fd in fds:
            try:
                path = os.readlink("/proc/%d/fd/%s" % (pid, fd))
            except OSError:
                continue
            if path.lower().endswith(AUDIO_EXTS) and os.path.isfile(path):
                if path not in files:
                    files.append(path)
        return files


    def track_meta(path):
        # Tags embebidos + duracion real del archivo. Vacios si no hay
        # metadatos (p.ej. opus ripeado sin tags): en ese caso Mixxx titula
        # desde el nombre y la duracion se toma de lrclib o queda desconocida.
        if not path:
            return "", "", "", 0
        try:
            audio = mutagen.File(path, easy=True)
        except Exception:
            return "", "", "", 0
        if audio is None:
            return "", "", "", 0
        tags = audio.tags or {}

        def first(key):
            value = tags.get(key)
            return str(value[0]).strip() if value else ""

        length = getattr(audio.info, "length", 0) or 0
        return (
            first("artist"),
            first("title"),
            first("album"),
            int(round(length * 1_000_000)) if length else 0,
        )


    def current_track_path(raw, artist, title, pid=None):
        # Ruta de la pista viva, sin DB: se busca entre los archivos abiertos
        # por Mixxx el que coincide con el titulo de su ventana, primero por
        # tags embebidos y despues por nombre de archivo (Mixxx titula desde
        # el filename cuando el opus no tiene tags).
        candidates = playing_files(pid or mixxx_pid())
        if not candidates:
            return None
        for path in candidates:
            if track_meta(path)[:2] == (artist, title):
                return path
        stem = raw.rsplit(" | ", 1)[0].strip()
        for path in candidates:
            if os.path.splitext(os.path.basename(path))[0] == stem:
                return path
        # Un solo archivo abierto: no hay ambiguedad posible.
        if len(candidates) == 1:
            return candidates[0]
        return None


    def file_pos(path, pid=None):
        # Offset de lectura del fd con el que Mixxx tiene abierto el archivo.
        if not path or not pid:
            return None
        try:
            fds = os.listdir("/proc/%d/fd" % pid)
        except OSError:
            return None
        for fd in fds:
            try:
                if os.readlink("/proc/%d/fd/%s" % (pid, fd)) != path:
                    continue
                with open("/proc/%d/fdinfo/%s" % (pid, fd)) as info:
                    for line in info:
                        if line.startswith("pos:"):
                            return int(line.split()[1])
            except (OSError, ValueError):
                continue
        return None


    def position_index(path):
        # Indice byte->tiempo del stream de audio: una linea por paquete de
        # ffprobe. Permite traducir el offset del fd a tiempo de reproduccion
        # (los contenedores VBR no se pueden mapear por bitrate promedio).
        if not path:
            return None
        try:
            out = subprocess.run(
                [
                    FFPROBE, "-v", "error", "-select_streams", "a:0",
                    "-show_entries", "packet=pts_time,pos",
                    "-of", "csv=p=0", path,
                ],
                capture_output=True,
                text=True,
                timeout=15,
                check=True,
            ).stdout
        except Exception:
            return None
        points = []
        for line in out.splitlines():
            time_s, _, offset = line.partition(",")
            try:
                time_s = float(time_s)
                offset = int(offset.rstrip(","))
            except ValueError:
                continue
            if time_s < 0 or offset < 0:
                continue
            points.append((offset, time_s))
        if not points:
            return None
        points.sort()
        return ([p for p, _ in points], [t for _, t in points])


    def map_position(index, offset):
        idx = bisect.bisect_right(index[0], offset) - 1
        return index[1][idx] if idx >= 0 else 0.0


    def cover_url(path):
        # ponytail: techo conocido = un ffmpeg por cambio de pista (copia el
        # stream de imagen embebido en opus/flac/mp3 a un jpg cacheado). Si la
        # pista no trae imagen o algo falla, se cae al logo de Mixxx. El -f
        # image2 es necesario: la extension .tmp no le alcanza a ffmpeg para
        # inferir el muxer de salida. El nombre lleva hash de ruta + mtime: si
        # se retagea el archivo con otra caratula, la URL cambia y Qt no sirve
        # la imagen vieja de su cache (CoverArt.qml usa FadeImage).
        if not path:
            return FALLBACK_ART_URL
        try:
            st = os.stat(path)
        except OSError:
            return FALLBACK_ART_URL
        key = hashlib.sha1(path.encode("utf-8", "surrogateescape")).hexdigest()
        dest = os.path.join(COVER_DIR, "cover-%s-%d.jpg" % (key[:12], st.st_mtime))
        tmp = dest + ".tmp"
        try:
            os.makedirs(COVER_DIR, exist_ok=True)
            subprocess.run(
                [FFMPEG, "-y", "-loglevel", "error", "-i", path, "-an",
                 "-vcodec", "copy", "-f", "image2", tmp],
                check=True,
                capture_output=True,
                timeout=15,
            )
            if not os.path.getsize(tmp):
                return FALLBACK_ART_URL
            os.replace(tmp, dest)
            keep = (os.path.basename(dest), os.path.basename(tmp))
            for old in os.listdir(COVER_DIR):
                if old not in keep:
                    os.unlink(os.path.join(COVER_DIR, old))
        except Exception:
            return FALLBACK_ART_URL
        return "file://" + urllib.parse.quote(dest)


    def lrclib_lookup(title, artist, album, file_length):
        # Una peticion HTTPS por cambio de pista. Devuelve metadata canonica
        # (title, artist, album, length_us) o None. Entre los resultados con
        # letra sincronizada se elige el de duracion mas cercana al archivo:
        # asi Caelestia pide la version correcta (remaster/live/edit) y no la
        # primera que aparezca, que era la causa de la letra desincronizada.
        params = {"track_name": title}
        if artist:
            params["artist_name"] = artist
        url = "https://lrclib.net/api/search?" + urllib.parse.urlencode(params)
        req = urllib.request.Request(url, headers={"User-Agent": "mixxx-mpris"})
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                results = json.load(resp)
        except Exception:
            return None
        if not isinstance(results, list) or not results:
            return None

        synced = [x for x in results if x.get("syncedLyrics")]
        if not synced:
            # Caelestia solo usa letra sincronizada; sin ella conviene publicar
            # los tags reales para que su propio /get busque la version.
            return None
        file_seconds = file_length / 1_000_000 if file_length else 0

        def distance(item):
            duration = item.get("duration")
            if not file_seconds or not isinstance(duration, (int, float)):
                return 0
            return abs(duration - file_seconds)

        best = min(synced, key=distance)
        # Fuera de +/-10 s es otra version (live, extended, remix): mejor no
        # inyectar una letra que va a estar corrida.
        if file_seconds and distance(best) > 10:
            return None
        duration = best.get("duration")
        length_us = (
            int(round(duration * 1_000_000))
            if isinstance(duration, (int, float)) and duration > 0
            else (file_length or UNKNOWN_LENGTH_US)
        )
        return (
            best.get("trackName") or title,
            best.get("artistName") or artist,
            best.get("albumName") or album,
            length_us,
        )


    def poll(player):
        states = mixxx_states()
        title = mixxx_window_title()
        # Sin pista cargada Mixxx deja el stream abierto y el nodo sigue
        # "running": publicar Playing ahi hace que KDE Connect replique ese
        # player a todos los dispositivos y las teclas de volumen de Android
        # terminen moviendo el volumen del host en vez del local. Con el titulo
        # en "Mixxx" (o vacio) no hay nada sonando.
        bare = not title or title.strip().lower() == "mixxx"
        if not states or bare:
            status = "Stopped"
        elif any(state == "running" for state in states):
            status = "Playing"
        else:
            status = "Paused"
        player.set_status(status)
        # Sin pista cargada no consultar lrclib: buscar el literal "Mixxx"
        # devuelve cualquier cosa (visto: "1 Pound Fish Mixxx" de tokold) y el
        # panel mostraba una canción que no existe.
        player.update_track(None if bare else title)
        player.sync_position()
        return True


    def main():
        bus = pydbus.SessionBus()
        player = MixxxMpris()
        bus.publish(BUS_NAME, (OBJECT_PATH, player))
        poll(player)
        GLib.timeout_add_seconds(1, poll, player)
        GLib.MainLoop().run()


    if __name__ == "__main__":
        main()
  '';
in
{
  home.packages = [ mixxxMpris ];

  systemd.user.services.mixxx-mpris = {
    Unit.Description = "MPRIS falso de Mixxx (org.mpris.MediaPlayer2.mixxx)";
    Service = {
      ExecStart = "${mixxxMpris}/bin/mixxx-mpris";
      Environment = [ "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt" ];
      # Solo se reinicia si falla: lo arranca/para el wrapper de Mixxx, así que
      # no debe quedar vivo tras cerrar Mixxx ni resucitar solo al inicio.
      Restart = "on-failure";
      RestartSec = 5;
    };
    # Sin Install.WantedBy: NO se habilita en graphical-session.target. El
    # wrapper de Mixxx (modules/apps/media.nix) hace `systemctl --user
    # start/stop mixxx-mpris.service` junto con el reproductor.
    Install.WantedBy = [ ];
  };
}
