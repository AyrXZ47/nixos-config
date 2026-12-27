#!/usr/bin/env python3
"""aiv-post — de un video final (export de Shotcut) a paquete YouTube + redes sociales.

Genera: YouTube 2K sin subtítulos quemados, portada 1280x720 con tu cara,
capítulos con timestamps, y clips verticales 1080x1920 con subtítulos dinámicos.
"""
from __future__ import annotations

import argparse
import functools
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageOps

HOME = Path.home()
STYLE = HOME / ".local/share/video-ai/style"
DEFAULT_LUT = STYLE / "Lutify.me-FilmBoost10-Rec709-to-Rec709.cube"
VAAPI_DEVICE = "/dev/dri/renderD128"
INTER = "/nix/store/35vk7p1yhsnndrjrh4p5nmzm0w45l2b0-inter-4.1/share/fonts/truetype/InterVariable.ttf"
WHISPER_MODEL = HOME / "whisper.cpp/models/ggml-large-v3.bin"
WHISPER_VAD = HOME / "whisper.cpp/models/ggml-silero-v6.2.0.bin"
CYAN = "&H00FFE500&"
MAGENTA = "&H00D62BFF&"
GREEN = "&H00AAFF46&"
RED = "&H006446FF&"
YELLOW = "&H0052E5FF&"
WHITE = "&H00FFFFFF&"

KW_COLORS = {
    "SUNSHINE": CYAN, "MOONLIGHT": CYAN, "HDMI": CYAN, "DISPLAYPORT": CYAN,
    "PC": CYAN, "LAPTOP": CYAN, "NYX": CYAN, "WI-FI": CYAN, "WIFI": CYAN,
    "MÓDEM": CYAN, "MODEM": CYAN, "SWITCH": GREEN, "SWITCHER": GREEN,
    "LATENCIA": YELLOW, "CABLE": GREEN, "LAN": GREEN, "MONITOR": MAGENTA,
    "PANTALLA": MAGENTA, "HORRIBLE": RED, "INUSABLE": RED, "GRATIS": GREEN,
    "AGENTE": CYAN, "IA": CYAN, "TRUCO": GREEN, "SECRETO": MAGENTA,
}
HIGHLIGHT_WORDS = ["sunshine", "moonlight", "monitor", "latencia", "wifi", "wi-fi", "cable",
                   "switch", "hdmi", "agente", "truco", "secreto", "gratis", "gratuito", "error",
                   "nunca", "mejor", "más", "increíble", "imposible", "cómo", "por qué"]


def run(cmd, cwd=None, **kw):
    cmd = list(map(str, cmd))
    # El usuario sigue trabajando en Shotcut mientras exportamos: baja prioridad
    # para que el grade/ffmpeg no le quite el CPU a la UI.
    if shutil.which("nice"):
        cmd = ["nice", "-n", "10"] + cmd
    r = subprocess.run(cmd, cwd=cwd, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"falló: {' '.join(map(str, cmd))}\n{getattr(r, 'stderr', '') or ''}")
    return r


def eprint(*a):
    print(*a, file=sys.stderr, flush=True)


def probe(path: Path) -> dict:
    out = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height,r_frame_rate,avg_frame_rate,duration",
        "-show_entries", "format=duration", "-of", "json", str(path)
    ], text=True)
    d = json.loads(out)
    st = d["streams"][0]
    w, h = int(st["width"]), int(st["height"])
    fps = st.get("avg_frame_rate") or st.get("r_frame_rate") or "30/1"
    if fps in ("0/0", "0/1", ""):
        fps = st.get("r_frame_rate") or "30/1"
    dur = float(st.get("duration") or d.get("format", {}).get("duration") or 0)
    a = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=index", "-of", "csv=p=0", str(path)], capture_output=True, text=True)
    return {"w": w, "h": h, "fps": fps, "dur": dur, "audio": bool(a.stdout.strip())}


def font(size, weight="Bold", mono=False):
    if mono:
        return ImageFont.truetype("/nix/store/y6aqdih91hwvj24rpy4y4172xp8ba99x-jetbrains-mono-2.304/share/fonts/opentype/JetBrainsMono-Bold.otf", size)
    f = ImageFont.truetype(INTER, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def ass_time(t):
    t = max(0.0, t)
    h = int(t // 3600)
    m = int((t % 3600) // 60)
    s = t % 60
    return f"{h}:{m:02d}:{s:05.2f}"


def clean_word(w):
    w = w.strip().strip('"“”')
    while w and w[-1] in ",.;:—–-":
        w = w[:-1]
    while w and w[0] in ",.;:—–-":
        w = w[1:]
    return w.upper()


def whisper_words(video: Path, workdir: Path, lang="es"):
    wav = workdir / "words.wav"
    base = workdir / "words"
    run(["ffmpeg", "-y", "-v", "error", "-i", str(video), "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", "-af", "highpass=f=200,afftdn", str(wav)])
    run(["whisper-cli", "-m", str(WHISPER_MODEL), "-f", str(wav), "-osrt", "-ojf", "-of", str(base), "-l", lang,
         "--vad", "-vm", str(WHISPER_VAD), "-vt", "0.50", "--max-len", "1", "--split-on-word", "-np"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    d = json.loads(Path(str(base) + ".json").read_text())
    words = []
    for seg in d.get("transcription", []):
        t = seg.get("text", "").strip()
        if not t:
            continue
        o = seg["offsets"]
        words.append((o["from"] / 1000.0, o["to"] / 1000.0, t))
    words.sort(key=lambda x: x[0])
    # limpiar solapes: cada palabra empieza al menos en el fin de la anterior si se solapa demasiado
    fixed = []
    for s, e, t in words:
        if e <= s:
            e = s + 0.08
        if fixed and s < fixed[-1][1] - 0.02:
            # solape leve: recorta el inicio al fin anterior; solape grande: deja pasar
            if fixed[-1][1] - s < 0.35:
                s = fixed[-1][1]
            if e <= s:
                e = s + 0.06
        fixed.append([s, e, t])
    return fixed


def whisper_segments(video: Path, workdir: Path, lang="es"):
    wav = workdir / "chap.wav"
    base = workdir / "chap"
    run(["ffmpeg", "-y", "-v", "error", "-i", str(video), "-vn", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", "-af", "highpass=f=200,afftdn", str(wav)])
    run(["whisper-cli", "-m", str(WHISPER_MODEL), "-f", str(wav), "-osrt", "-ojf", "-of", str(base), "-l", lang,
         "--vad", "-vm", str(WHISPER_VAD), "-vt", "0.50", "-np"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    d = json.loads(Path(str(base) + ".json").read_text())
    out = []
    for seg in d.get("transcription", []):
        t = seg.get("text", "").strip()
        o = seg.get("offsets", {})
        if t and "from" in o:
            out.append((o["from"] / 1000.0, o["to"] / 1000.0, t))
    return out


def parse_srt(path: Path):
    out = []
    for blk in path.read_text(encoding="utf-8").strip().split("\n\n"):
        lines = blk.strip().splitlines()
        if len(lines) < 3:
            continue
        m = re.match(r"(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)", lines[1])
        if not m:
            continue
        g = list(map(int, m.groups()))
        a = g[0] * 3600 + g[1] * 60 + g[2] + g[3] / 1000.0
        b = g[4] * 3600 + g[5] * 60 + g[6] + g[7] / 1000.0
        out.append((a, b, " ".join(lines[2:])))
    return out


def stamp(t):
    t = max(0, int(t))
    h, m, s = t // 3600, (t % 3600) // 60, t % 60
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


# ── Grade (LUT + vibrance + sharpen) ───────────────────────────────────────

def prepare_lut(lut: Path, strength: float, workdir: Path) -> Path:
    """Mezcla la LUT con la identidad según intensity (0..1) y escribe un .cube temporal."""
    if strength >= 0.999:
        return lut
    raw = lut.read_text(encoding="utf-8", errors="replace").splitlines()
    size = None
    dmin, dmax = [0.0, 0.0, 0.0], [1.0, 1.0, 1.0]
    entries = []
    for ln in raw:
        s = ln.strip()
        if not s or s.startswith("#"):
            continue
        up = s.upper()
        if up.startswith("LUT_3D_SIZE"):
            size = int(s.split()[-1])
        elif up.startswith("DOMAIN_MIN"):
            dmin = [float(x) for x in s.split()[1:4]]
        elif up.startswith("DOMAIN_MAX"):
            dmax = [float(x) for x in s.split()[1:4]]
        elif up.startswith(("TITLE", "LUT_1D_SIZE")):
            continue
        else:
            parts = s.split()
            if len(parts) >= 3:
                try:
                    entries.append(tuple(float(x) for x in parts[:3]))
                except ValueError:
                    continue
    if not size or len(entries) != size ** 3:
        raise ValueError(f"LUT inválida: {lut} (esperaba {size**3 if size else '?'} entradas, hay {len(entries)})")
    k = max(0.0, min(1.0, strength))
    out = ["TITLE \"AIV grade\"", f"LUT_3D_SIZE {size}",
           f"DOMAIN_MIN {dmin[0]} {dmin[1]} {dmin[2]}",
           f"DOMAIN_MAX {dmax[0]} {dmax[1]} {dmax[2]}"]
    idx = 0
    for b_i in range(size):
        b0 = dmin[2] + (dmax[2] - dmin[2]) * b_i / (size - 1)
        for g_i in range(size):
            g0 = dmin[1] + (dmax[1] - dmin[1]) * g_i / (size - 1)
            for r_i in range(size):
                r0 = dmin[0] + (dmax[0] - dmin[0]) * r_i / (size - 1)
                r, g, b = entries[idx]
                idx += 1
                out.append(f"{r0 + (r - r0) * k:.6f} {g0 + (g - g0) * k:.6f} {b0 + (b - b0) * k:.6f}")
    path = workdir / f"grade_{lut.stem}_{k:.2f}.cube"
    path.write_text("\n".join(out) + "\n", encoding="utf-8")
    return path


def resolve_lut(lut, strength: float, workdir: Path):
    if not lut or str(lut).lower() in ("none", "no", "off"):
        return None
    p = Path(lut).expanduser()
    if not p.exists():
        eprint(f"aiv-post: aviso: no existe LUT {p}; exporto sin LUT")
        return None
    return prepare_lut(p, strength, workdir)


def grade_chain(lut_path, vibrance: float, sharpen: float) -> list[str]:
    parts = []
    if lut_path is not None:
        esc = str(lut_path).replace("\\", "\\\\").replace("'", "\\'")
        parts.append(f"lut3d=file='{esc}':interp=tetrahedral")
    if vibrance:
        parts.append(f"vibrance=intensity={vibrance:.3f}")
    if sharpen:
        parts.append(f"unsharp=5:5:{sharpen:.3f}:5:5:0")
    return parts


@functools.lru_cache(maxsize=None)
def _has_encoder(name: str) -> bool:
    try:
        out = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], capture_output=True, text=True).stdout
    except Exception:
        return False
    return any(f" {name} " in ln for ln in out.splitlines())


def choose_encoder(requested: str, device: str) -> str:
    """auto → VAAPI h264 (GPU) si existe; fallback a libx264 (CPU, lento)."""
    if requested == "x264":
        return "libx264"
    if requested == "auto":
        if Path(device).exists() and _has_encoder("h264_vaapi"):
            return "h264_vaapi"
        return "libx264"
    if requested in ("h264_vaapi", "hevc_vaapi"):
        if Path(device).exists() and _has_encoder(requested):
            return requested
        eprint(f"aiv-post: aviso: {requested} no disponible; uso libx264")
        return "libx264"
    return requested


# ── 2K YouTube ─────────────────────────────────────────────────────────────

def export_youtube(video: Path, outdir: Path, crf=15, grade=True, lut=DEFAULT_LUT,
                   lut_strength=0.75, vibrance=0.15, sharpen=0.20, supersample="auto",
                   encoder="auto", vaapi_device=VAAPI_DEVICE, qp=20):
    out = outdir / "youtube_2k.mp4"
    info = probe(video)
    enc = choose_encoder(encoder, vaapi_device)
    is_vaapi = enc in ("h264_vaapi", "hevc_vaapi")
    W, H = 2560, 1440
    if supersample == "auto":
        # 4K→2K ya es downscale real (supersampling); si el master es menor que 2K,
        # filtramos a 2x y bajamos con Lanczos.
        ss = info["w"] < W or info["h"] < H
    else:
        ss = supersample == "on"
    gw, gh = (W * 2, H * 2) if ss else (W, H)
    need_scale = ss or info["w"] != W or info["h"] != H
    if info["w"] < W or info["h"] < H:
        eprint(f"aiv-post: aviso: master {info['w']}x{info['h']} < {W}x{H}; supersampling auto={ss}. "
               f"Si falta detalle real, correr `aiv upscale` (Real-ESRGAN GPU) antes.")
    with tempfile.TemporaryDirectory(prefix="aiv-grade-") as td:
        lut_path = resolve_lut(lut, lut_strength, Path(td)) if grade else None
        vf = []
        if need_scale:
            vf += [f"scale={gw}:{gh}:force_original_aspect_ratio=increase", f"crop={gw}:{gh}"]
        vf.append("setsar=1")
        if grade:
            vf += grade_chain(lut_path, vibrance, sharpen)
        if ss:
            vf.append(f"scale={W}:{H}:flags=lanczos")
        vf.append("format=nv12,hwupload" if is_vaapi else "format=yuv420p")
        cmd = ["ffmpeg", "-y", "-v", "error"]
        if is_vaapi:
            cmd += ["-vaapi_device", vaapi_device]
        cmd += ["-i", str(video), "-vf", ",".join(vf)]
        if enc == "libx264":
            cmd += ["-c:v", "libx264", "-preset", "slow", "-crf", str(crf), "-profile:v", "high",
                    "-level", "5.1", "-pix_fmt", "yuv420p", "-g", "60", "-bf", "2"]
        elif enc == "h264_vaapi":
            cmd += ["-c:v", "h264_vaapi", "-rc_mode", "CQP", "-qp", str(qp),
                    "-profile:v", "high", "-level", "5.1", "-g", "60", "-bf", "2"]
        elif enc == "hevc_vaapi":
            cmd += ["-c:v", "hevc_vaapi", "-rc_mode", "CQP", "-qp", str(qp),
                    "-profile:v", "main", "-level", "5.1", "-g", "60", "-bf", "3"]
        cmd += ["-movflags", "+faststart"]
        if info["audio"]:
            cmd += ["-af", "loudnorm=I=-14:TP=-1.0:LRA=7", "-c:a", "aac", "-b:a", "320k", "-ar", "48000", "-ac", "2"]
        cmd += ["-map", "0:v:0"] + (["-map", "0:a:0"] if info["audio"] else []) + [str(out)]
        run(cmd)
    print(f"OK YouTube 2K ({enc}, {'grade' if grade else 'sin grade'}): {out} ({out.stat().st_size/1e6:.0f} MB)")
    return out


# ── Portada con cara ───────────────────────────────────────────────────────

def _matte_with_aiv(frame_png: Path, out_png: Path):
    aiv = Path(__file__).resolve().parent / "aiv"
    if not aiv.exists():
        aiv = Path(shutil.which("aiv") or "")
    if not aiv.exists():
        return False
    try:
        r = subprocess.run([str(aiv), "matte", str(frame_png), "--model", "rvm", "--despill", "green", "-o", str(out_png)],
                           capture_output=True, text=True, timeout=120)
        if r.returncode != 0 or not out_png.exists():
            return False
        im = Image.open(out_png).convert("RGBA")
        a = np.asarray(im)[:, :, 3]
        return (a > 20).mean() > 0.04
    except Exception:
        return False


def make_thumbnail(video: Path, outdir: Path, title: str, face_time=None, portrait=None):
    info = probe(video)
    dur = max(1.0, info["dur"])
    if face_time is None:
        face_time = min(max(2.0, dur * 0.15), 25.0)
    W, H = 2560, 1440
    bg_path = STYLE / ("bg_studio_purple.png" if (outdir / ".x").exists() else "bg_studio_purple.png")
    if not bg_path.exists():
        bg_path = STYLE / "bg_studio_blue.png"
    canvas = Image.open(bg_path).convert("RGBA").resize((W, H))
    # oscurece lado izquierdo para el título
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od = ImageDraw.Draw(ov)
    for x in range(W):
        alpha = int(170 * max(0.0, 1 - x / (W * 0.68)))
        od.line([(x, 0), (x, H)], fill=(3, 5, 16, alpha))
    canvas.alpha_composite(ov)

    person = None
    DEFAULT_PORTRAIT = HOME / ".local/share/video-ai/portrait/creator.png"
    with tempfile.TemporaryDirectory(prefix="aiv-thumb-") as td:
        td = Path(td)
        if not portrait and DEFAULT_PORTRAIT.exists():
            portrait = str(DEFAULT_PORTRAIT)
        if portrait:
            src = Path(portrait).expanduser().resolve()
            if src.suffix.lower() in (".mp4", ".mov", ".mkv", ".webm"):
                frame = td / "portrait.png"
                run(["ffmpeg", "-y", "-v", "error", "-ss", f"{face_time:.2f}", "-i", str(src), "-frames:v", "1", str(frame)])
                src = frame
            src_im = Image.open(src)
            if src_im.mode == "RGBA" and float((np.asarray(src_im)[:, :, 3] < 245).mean()) > 0.05:
                person = src_im.convert("RGBA")
            else:
                matted = td / "portrait_rgba.png"
                if _matte_with_aiv(src, matted):
                    person = Image.open(matted).convert("RGBA")
                else:
                    person = src_im.convert("RGBA")
        else:
            frame = td / "frame.png"
            run(["ffmpeg", "-y", "-v", "error", "-ss", f"{face_time:.2f}", "-i", str(video), "-frames:v", "1", str(frame)])
            matted = td / "frame_rgba.png"
            if _matte_with_aiv(frame, matted):
                person = Image.open(matted).convert("RGBA")
            else:
                person = Image.open(frame).convert("RGBA")
        if person is not None:
            # recortar a bounding box del alpha si aplica
            if person.mode == "RGBA":
                a = np.asarray(person)[:, :, 3]
                ys, xs = np.where(a > 25)
                if len(xs) > 50:
                    x0, x1, y0, y1 = max(0, xs.min() - 8), min(person.width, xs.max() + 8), max(0, ys.min() - 8), min(person.height, ys.max() + 8)
                    person = person.crop((x0, y0, x1, y1))
            # escalar para que ocupe ~86% de alto y pegarlo a la derecha
            max_h = int(H * 0.90)
            scale = min((W * 0.56) / person.width, max_h / person.height)
            nw, nh = max(1, int(person.width * scale)), max(1, int(person.height * scale))
            person = person.resize((nw, nh), Image.Resampling.LANCZOS)
            px = W - nw - int(W * 0.025)
            py = H - nh - int(H * 0.01)
            # sombra/glow suave
            shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
            alpha = person.split()[-1]
            black = Image.new("RGBA", person.size, (0, 0, 0, 170))
            black.putalpha(alpha.point(lambda v: int(v * 0.55)))
            shadow.alpha_composite(black, (max(0, px + 18), max(0, py + 22)))
            shadow = shadow.filter(ImageFilter.GaussianBlur(20))
            canvas.alpha_composite(shadow)
            canvas.alpha_composite(person, (px, py))

    d = ImageDraw.Draw(canvas)
    # chip arriba
    chip_font = font(44, "Bold", mono=True)
    chip = "NUEVO VIDEO  ·  2K"
    d.rounded_rectangle((120, 120, 120 + 520, 120 + 92), radius=26, fill=(8, 12, 24, 220), outline=(0, 229, 255, 220), width=3)
    d.text((150, 146), chip, font=chip_font, fill=(0, 229, 255, 255))
    # título grande envuelto a la izquierda
    max_text_w = int(W * 0.52)
    words = title.strip().split()
    lines, cur = [], ""
    f_title = font(154, "Black")
    for w in words:
        cand = (cur + " " + w).strip()
        if d.textlength(cand, font=f_title) <= max_text_w or not cur:
            cur = cand
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    lines = lines[:4]
    y = 330
    for i, line in enumerate(lines):
        fill = (0, 229, 255, 255) if i == len(lines) - 1 and len(lines) > 1 else (245, 248, 255, 255)
        # sombra
        d.multiline_text((126, y + 10), line, font=f_title, fill=(0, 0, 0, 180))
        d.multiline_text((120, y), line, font=f_title, fill=fill)
        y += 172
    # barra de acento
    d.rounded_rectangle((120, min(H - 260, y + 40), 120 + 560, min(H - 260, y + 40) + 14), radius=7, fill=(255, 43, 214, 255))
    # subtítulo
    d.text((120, min(H - 200, y + 90)), "Tutorial paso a paso · IA + edición", font=font(54, "Medium"), fill=(220, 230, 245, 245))

    out = outdir / "thumbnail_youtube.jpg"
    canvas.convert("RGB").resize((1280, 720), Image.Resampling.LANCZOS).save(out, quality=92)
    print(f"OK thumbnail: {out} (face_time={face_time:.1f}s)")
    return out


# ── Capítulos YouTube ──────────────────────────────────────────────────────

def make_chapters(video: Path, outdir: Path, title: str, srt: Path | None = None, lang="es"):
    if srt and srt.exists():
        segs = parse_srt(srt)
    else:
        with tempfile.TemporaryDirectory(prefix="aiv-chap-") as td:
            segs = whisper_segments(video, Path(td), lang)
    if not segs:
        print("sin segmentos para capítulos")
        return None
    segs = sorted(segs)
    dur = max(e for _, e, _ in segs)
    chapters = [(0.0, "Inicio")]
    cur_start = segs[0][0]
    cur_text = ""
    i = 0
    while i < len(segs):
        s, e, t = segs[i]
        if not cur_text:
            cur_start = s
        cur_text = (cur_text + " " + t).strip()
        nxt = segs[i + 1] if i + 1 < len(segs) else None
        gap = (nxt[0] - e) if nxt else 99
        elapsed = e - cur_start
        ends_sentence = bool(re.search(r"[.?!…]$", t.strip()))
        if nxt and ((elapsed >= 28 and ends_sentence and gap >= 0.25) or elapsed >= 65 or gap > 2.2):
            words = re.sub(r"^[¿¡\"“]+", "", cur_text).split()
            label = " ".join(words[:7]).strip(" .,:;¿?¡!—")
            label = label[:1].upper() + label[1:] if label else "Capítulo"
            chapters.append((cur_start, label))
            cur_text = ""
        i += 1
    # último capítulo si el texto final no se cerró
    if cur_text:
        words = re.sub(r"^[¿¡\"“]+", "", cur_text).split()
        label = " ".join(words[:7]).strip(" .,:;¿?¡!—")
        label = label[:1].upper() + label[1:] if label else "Final"
        if cur_start - chapters[-1][0] >= 12:
            chapters.append((cur_start, label))
    # evitar capítulos a menos de 8s
    cleaned = []
    for t, lab in chapters:
        if cleaned and t - cleaned[-1][0] < 8:
            continue
        cleaned.append((t, lab))
    lines = [f"{stamp(t)} {lab}" for t, lab in cleaned]
    (outdir / "chapters.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    desc = f"{title}\n\nCapítulos:\n" + "\n".join(lines) + "\n\n#video #tutorial #2k"
    (outdir / "youtube_description.txt").write_text(desc + "\n", encoding="utf-8")
    print("OK capítulos:\n" + "\n".join(lines))
    return cleaned


# ── Clips sociales verticales dinámicos ────────────────────────────────────

def build_clip_ass(words, clip_start, clip_end, out_ass: Path, lang="es"):
    clip_words = [(s, e, t, i == 0, i == len(words) - 1) for i, (s, e, t) in enumerate(words) if s >= clip_start - 0.05 and s < clip_end - 0.05]
    if not clip_words:
        return False
    ev = []
    for idx, (s, e, t, _, _) in enumerate(clip_words):
        nxt_s = clip_words[idx + 1][0] if idx + 1 < len(clip_words) else min(clip_end, e + 0.25)
        start = max(clip_start, s) - clip_start
        end = max(start + 0.08, min(clip_end, nxt_s) - clip_start)
        cw = clean_word(t)
        if not cw or not re.search(r"[A-ZÁÉÍÓÚÜÑ0-9]", cw):
            continue
        col = KW_COLORS.get(cw, WHITE)
        tags = (r"{\an2\fad(20,30)\fscx80\fscy80\t(0,70,\fscx108\fscy108)\t(70,130,\fscx100\fscy100)\c" + col + "}")
        ev.append((start, end, tags + cw))
    if not ev:
        return False
    header = [
        "[Script Info]", "Title: Social", "ScriptType: v4.00+", "PlayResX: 1080", "PlayResY: 1920",
        "WrapStyle: 2", "ScaledBorderAndShadow: yes", "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        "Style: Word,Inter,118,&H00FFFFFF,&H00FFFFFF,&H00101010,&H80000000,-1,0,0,0,100,100,1,0,1,10,5,2,60,60,230,1",
        "", "[Events]", "Format: Layer, Start, End, Marker, Effect, Text",
    ]
    # ojo: formato estándar de 9 campos después de Layer:
    header[-1] = "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
    for s, e, txt in ev:
        header.append(f"Dialogue: 0,{ass_time(s)},{ass_time(e)},Word,,0,0,0,,{txt}")
    out_ass.write_text("\n".join(header) + "\n", encoding="utf-8")
    return True


def make_vertical_tag(text, out_png: Path):
    W, H = 1080, 1920
    im = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    f = font(42, "Bold")
    tw = d.textlength(text, font=f)
    box = (50, 120, 50 + int(tw) + 94, 120 + 86)
    sh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle((box[0] + 5, box[1] + 8, box[2] + 5, box[3] + 8), radius=24, fill=(0, 0, 0, 130))
    im.alpha_composite(sh.filter(ImageFilter.GaussianBlur(12)))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle(box, radius=24, fill=(8, 12, 24, 210), outline=(0, 229, 255, 200), width=3)
    d.rounded_rectangle((box[0] + 18, box[1] + 22, box[0] + 30, box[3] - 22), radius=6, fill=(0, 229, 255, 255))
    d.text((box[0] + 50, box[1] + 18), text, font=f, fill=(245, 248, 255, 255))
    im.save(out_png)


def select_clips(words, duration, n=3, min_len=18.0, max_len=38.0):
    # frases: cortar por pausas > 0.7s o fin de oración con pausa > 0.25s
    sents = []
    cur = []
    for i, (s, e, t) in enumerate(words):
        if cur and s - cur[-1][1] > 0.85:
            sents.append(cur); cur = []
        cur.append((s, e, t))
        if cur and re.search(r"[.?!…]$", t.strip()) and (i + 1 >= len(words) or words[i + 1][0] - e > 0.28):
            sents.append(cur); cur = []
    if cur:
        sents.append(cur)
    if not sents:
        return []
    # construir ventanas de frases dentro de [min_len, max_len]
    cands = []
    for i in range(len(sents)):
        start = sents[i][0][0]
        end = start
        text = ""
        j = i
        while j < len(sents) and sents[j][-1][1] - start <= max_len:
            end = sents[j][-1][1]
            text += " " + " ".join(w[2] for w in sents[j])
            j += 1
            if end - start >= min_len:
                cands.append((start, end, text.strip()))
                break
    if not cands:
        s0 = words[0][0]; e0 = min(duration, s0 + min(max_len, duration - s0))
        cands = [(s0, e0, " ".join(w[2] for w in words if s0 <= w[0] <= e0))]
    def score(c):
        s, e, text = c
        low = text.lower()
        sc = sum(2.0 for k in HIGHLIGHT_WORDS if k in low)
        sc += len(text.split()) / max(1.0, (e - s)) * 10
        if "?" in text or "cómo" in low or "qué" in low:
            sc += 1.5
        return sc
    ranked = sorted(enumerate(cands), key=lambda x: score(x[1]), reverse=True)
    chosen = []
    for idx, c in ranked:
        if all(c[1] <= o[0] or c[0] >= o[1] for o in chosen):
            chosen.append(c)
        if len(chosen) >= n:
            break
    chosen.sort(key=lambda c: c[0])
    return chosen


def make_social_clips(video: Path, outdir: Path, n=3, segments=None, srt=None, lang="es", max_len=38.0,
                      grade=True, lut=DEFAULT_LUT, lut_strength=0.75, vibrance=0.15, sharpen=0.20,
                      encoder="auto", vaapi_device=VAAPI_DEVICE, qp=20):
    social = outdir / "social"
    social.mkdir(parents=True, exist_ok=True)
    info = probe(video)
    enc = choose_encoder(encoder, vaapi_device)
    is_vaapi = enc in ("h264_vaapi", "hevc_vaapi")
    with tempfile.TemporaryDirectory(prefix="aiv-words-") as td:
        words = whisper_words(video, Path(td), lang)
    if not words:
        eprint("sin palabras para subtítulos sociales")
        return []
    if segments:
        chosen = []
        for part in segments.split(";"):
            a, b = part.strip().split("-")
            s, e = float(a), float(b)
            txt = " ".join(w[2] for w in words if s <= w[0] <= e)
            chosen.append((s, e, txt))
    else:
        chosen = select_clips(words, info["dur"], n=n, max_len=max_len)
    with tempfile.TemporaryDirectory(prefix="aiv-grade-") as gtd:
        lut_path = resolve_lut(lut, lut_strength, Path(gtd)) if grade else None
        gparts = grade_chain(lut_path, vibrance, sharpen) if grade else []
        grade_str = ("," + ",".join(gparts)) if gparts else ""
        vtail = "format=nv12,hwupload" if is_vaapi else "format=yuv420p"
        outs = []
        for idx, (s, e, text) in enumerate(chosen, 1):
            dur = e - s
            if dur < 4:
                continue
            ass = social / f"short_{idx:02d}.ass"
            if not build_clip_ass(words, s, e, ass, lang):
                continue
            tag_text = re.sub(r"[^\wÁÉÍÓÚÜÑáéíóúüñ ?!]", "", text).strip()
            tag_text = " ".join(tag_text.split()[:5]).upper() or f"CLIP {idx}"
            tag_png = social / f"short_{idx:02d}_tag.png"
            make_vertical_tag(tag_text, tag_png)
            out = social / f"short_{idx:02d}.mp4"
            fc = (
                "[0:v]trim=start=0:end={dur:.3f},setpts=PTS-STARTPTS,split[bgs][fgs];"
                "[bgs]scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,boxblur=28:2,eq=brightness=-0.26:saturation=0.75[bg];"
                "[fgs]scale=1080:-2:flags=lanczos{grade}[fg];"
                "[bg][fg]overlay=(W-w)/2:500:shortest=1[main];"
                "[main][1:v]overlay=0:0:format=auto[tagged];"
                "[tagged]ass={ass},{vtail}[v]"
            ).format(dur=dur, ass=ass.name, grade=grade_str, vtail=vtail)
            cmd = ["ffmpeg", "-y", "-v", "error"]
            if is_vaapi:
                cmd += ["-vaapi_device", vaapi_device]
            cmd += ["-ss", f"{s:.3f}", "-t", f"{dur:.3f}", "-i", str(video),
                    "-loop", "1", "-framerate", "30", "-t", f"{dur:.3f}", "-i", str(tag_png),
                    "-filter_complex", fc, "-map", "[v]"]
            if info["audio"]:
                cmd += ["-map", "0:a:0?", "-c:a", "aac", "-b:a", "192k", "-ar", "48000", "-ac", "2"]
            if enc == "libx264":
                cmd += ["-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p"]
            elif enc == "h264_vaapi":
                cmd += ["-c:v", "h264_vaapi", "-rc_mode", "CQP", "-qp", str(qp),
                        "-profile:v", "high", "-level", "4.2", "-g", "60", "-bf", "2"]
            elif enc == "hevc_vaapi":
                cmd += ["-c:v", "hevc_vaapi", "-rc_mode", "CQP", "-qp", str(qp),
                        "-profile:v", "main", "-level", "4.2", "-g", "60", "-bf", "3"]
            cmd += ["-t", f"{dur:.3f}", "-r", "30", "-movflags", "+faststart", str(out)]
            run(cmd, cwd=str(social))
            outs.append(out)
            print(f"OK social clip {idx}: {out} ({dur:.1f}s) tag={tag_text}")
    return outs


def main():
    ap = argparse.ArgumentParser(prog="aiv-post", description="Paquete YouTube 2K + thumbnail + capítulos + clips sociales 1080")
    sub = ap.add_subparsers(dest="cmd", required=True)
    q = sub.add_parser("youtube", help="genera todo el paquete a partir de un video final")
    q.add_argument("input", help="video exportado de Shotcut (mp4/mov)")
    q.add_argument("--out-dir", required=True)
    q.add_argument("--title", default="Video")
    q.add_argument("--face-time", type=float, default=None, help="segundo del video para la cara de la portada")
    q.add_argument("--portrait", help="foto o video para la cara de la portada")
    q.add_argument("--srt", help="SRT existente para capítulos")
    q.add_argument("--social-clips", type=int, default=3)
    q.add_argument("--segments", help='segmentos manuales "12-38;70-95"')
    q.add_argument("--no-social", action="store_true")
    q.add_argument("--no-thumbnail", action="store_true")
    q.add_argument("--no-chapters", action="store_true")
    q.add_argument("--lang", default="es")
    q.add_argument("--crf", type=int, default=15, help="calidad libx264 CPU (default 15)")
    q.add_argument("--no-grade", action="store_true", help="no aplicar LUT/vibrance/sharpen (si el master ya viene graduado de Shotcut)")
    q.add_argument("--lut", default=str(DEFAULT_LUT), help="LUT .cube (default: FilmBoost10 del kit; 'none' la desactiva)")
    q.add_argument("--lut-strength", type=float, default=0.75, help="intensidad de la LUT 0..1 (default 0.75: FilmBoost10 sin saturar)")
    q.add_argument("--vibrance", type=float, default=0.15, help="vibrance (default 0.15, sutil)")
    q.add_argument("--sharpen", type=float, default=0.20, help="unsharp luma (default 0.20, sutil)")
    q.add_argument("--supersample", choices=["auto", "on", "off"], default="auto",
                   help="auto (default): 2x si el master es menor a 2K; on=forzar 2x; off=no")
    q.add_argument("--encoder", choices=["auto", "h264_vaapi", "hevc_vaapi", "x264"], default="auto",
                   help="codec de video: auto=GPU VAAPI h264 si existe (default), x264=CPU lento")
    q.add_argument("--qp", type=int, default=20, help="QP para VAAPI (default 20; menor=mejor/más pesado)")
    q.add_argument("--vaapi-device", default=VAAPI_DEVICE, help="dispositivo VAAPI (default /dev/dri/renderD128)")
    a = ap.parse_args()
    inp = Path(a.input).expanduser().resolve()
    if inp.suffix.lower() == ".mlt":
        sys.exit("aiv-post: el .mlt es de Shotcut; exporta primero el video (o pide al agente que lo exporte por GUI) y pasa el mp4/mov")
    if not inp.exists():
        sys.exit(f"no existe: {inp}")
    outdir = Path(a.out_dir).expanduser().resolve()
    outdir.mkdir(parents=True, exist_ok=True)
    grade = not a.no_grade
    lut = None if a.lut.lower() in ("none", "no", "off", "") else a.lut
    export_youtube(inp, outdir, a.crf, grade=grade, lut=lut, lut_strength=a.lut_strength,
                   vibrance=a.vibrance, sharpen=a.sharpen, supersample=a.supersample,
                   encoder=a.encoder, vaapi_device=a.vaapi_device, qp=a.qp)
    if not a.no_thumbnail:
        make_thumbnail(inp, outdir, a.title, a.face_time, a.portrait)
    if not a.no_chapters:
        make_chapters(inp, outdir, a.title, Path(a.srt).expanduser().resolve() if a.srt else None, a.lang)
    if not a.no_social:
        make_social_clips(inp, outdir, n=a.social_clips, segments=a.segments, srt=Path(a.srt).expanduser().resolve() if a.srt else None,
                          lang=a.lang, grade=grade, lut=lut, lut_strength=a.lut_strength,
                          vibrance=a.vibrance, sharpen=a.sharpen, encoder=a.encoder,
                          vaapi_device=a.vaapi_device, qp=a.qp)


if __name__ == "__main__":
    main()
