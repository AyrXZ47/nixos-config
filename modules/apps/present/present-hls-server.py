#!/usr/bin/env python3
"""Servidor HTTP del vivo HLS para `present cast`.

Uso: present-hls-server.py <dir> <puerto>

`python3 -m http.server` no alcanza para un receptor Cast/ExoPlayer:
 1. Sirve `.ts` como `text/vnd.trolltech.linguist` (mimetypes de Python).
 2. No implementa `Range`. El receptor sondea con `Range: bytes=0-`; si
    recibe un 200 con el archivo entero, aborta el load (y el síntoma es
    "acepta el cast pero nunca pide segmentos", igual que un firewall).
 3. Habla HTTP/1.0: cierra la conexión en cada request.
 4. No manda `Cache-Control` en la playlist: una playlist viva cacheada no
    avanza.
Por eso el server propio. El log es `epoch request path range`, que el
watchdog usa para saber si la TV sigue pidiendo.
"""
import http.server
import os
import re
import sys
import time


def main():
    if len(sys.argv) < 3:
        sys.exit("uso: present-hls-server.py <dir> <puerto>")
    root = os.path.abspath(sys.argv[1])
    port = int(sys.argv[2])
    os.chdir(root)

    class Handler(http.server.SimpleHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):  # noqa: A003
            sys.stderr.write("%.3f %s %s range=%s\n"
                             % (time.time(), self.command, self.path,
                                self.headers.get("Range")))
            sys.stderr.flush()

        def guess_type(self, path):
            if path.endswith(".m3u8"):
                return "application/vnd.apple.mpegurl"
            if path.endswith(".ts"):
                return "video/mp2t"
            if path.endswith(".mp4"):
                return "video/mp4"
            return super().guess_type(path)

        def do_GET(self):  # noqa: N802
            if self.path == "/":
                self.send_response(302)
                self.send_header("Location", "/playlist.m3u8")
                self.end_headers()
                return

            path = self.translate_path(self.path)
            if not os.path.isfile(path):
                self.send_error(404)
                return

            # Playlist: se sirve reescrita. Con segmentos de 0.5s ffmpeg escribe
            # "#EXT-X-TARGETDURATION:0", que es invalido (el spec pide el entero
            # >= la duracion maxima); algunos receptores lo toleran y otros no.
            # Se clampa a >=1 al vuelo en vez de parchear el archivo que ffmpeg
            # reescribe cada segundo (carrera).
            if path.endswith(".m3u8"):
                with open(path, "rb") as fh:
                    body = fh.read()
                body = re.sub(rb"(#EXT-X-TARGETDURATION:)0\b", rb"\g<1>1", body)
                self.send_response(200)
                self.send_header("Content-Type", "application/vnd.apple.mpegurl")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Access-Control-Allow-Origin", "*")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                try:
                    self.wfile.write(body)
                except (BrokenPipeError, ConnectionResetError):
                    pass
                return

            size = os.path.getsize(path)
            start, end, code = 0, size - 1, 200
            match = re.match(r"bytes=(\d*)-(\d*)", self.headers.get("Range") or "")
            if match and (match.group(1) or match.group(2)):
                if match.group(1):
                    start = int(match.group(1))
                if match.group(2):
                    end = min(int(match.group(2)), size - 1)
                code = 206

            length = max(0, end - start + 1)
            self.send_response(code)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(length))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Cache-Control", "max-age=10")
            if code == 206:
                self.send_header("Content-Range",
                                 "bytes %d-%d/%d" % (start, end, size))
            self.end_headers()

            with open(path, "rb") as fh:
                fh.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = fh.read(min(65536, remaining))
                    if not chunk:
                        break
                    try:
                        self.wfile.write(chunk)
                    except (BrokenPipeError, ConnectionResetError):
                        return
                    remaining -= len(chunk)

    http.server.ThreadingHTTPServer.allow_reuse_address = True
    with http.server.ThreadingHTTPServer(("0.0.0.0", port), Handler) as srv:
        srv.serve_forever()


if __name__ == "__main__":
    main()
