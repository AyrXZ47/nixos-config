#!/usr/bin/env python3
"""aiv — edición de video con IA local (RVM, BiRefNet, Whisper, Real-ESRGAN, ComfyUI).

Subcomandos: doctor, transcribe, autocut, matte, compose, upscale, comfy.
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageColor, ImageOps

HOME = Path.home()
BASE = HOME / ".local/share/video-ai"
COMFY = HOME / ".local/share/comfyui"
RVM_DIR = BASE / "models" / "rvm"
BIREFNET_MODEL = COMFY / "models" / "background_removal" / "birefnet.safetensors"
WHISPER_MODEL = HOME / "whisper.cpp" / "models" / "ggml-large-v3.bin"
WHISPER_VAD = HOME / "whisper.cpp" / "models" / "ggml-silero-v6.2.0.bin"
COMFY_URL = "http://127.0.0.1:8188"
VAAPI_DEVICE = "/dev/dri/renderD128"
BINARIES = ("ffmpeg", "ffprobe", "whisper-cli", "realesrgan-ncnn-vulkan")


def use_vaapi() -> bool:
    """GPU encode (RX 7600) por defecto; si no hay VAAPI, cae a libx264 CPU."""
    if not Path(VAAPI_DEVICE).exists():
        return False
    try:
        out = subprocess.run(["ffmpeg", "-hide_banner", "-encoders"], capture_output=True, text=True).stdout
    except Exception:
        return False
    return any(" h264_vaapi " in ln for ln in out.splitlines())


def vcodec_args(vaapi: bool, level: str = "5.1", crf: int = 18) -> list[str]:
    if vaapi:
        return ["-c:v", "h264_vaapi", "-rc_mode", "CQP", "-qp", "20",
                "-profile:v", "high", "-level", level, "-g", "60", "-bf", "2"]
    return ["-c:v", "libx264", "-preset", "medium", "-crf", str(crf), "-pix_fmt", "yuv420p"]


def vtail(vaapi: bool) -> str:
    return "format=nv12,hwupload" if vaapi else "format=yuv420p"


def eprint(*a, **k):
    print(*a, file=sys.stderr, **k)


def die(msg: str) -> "NoReturn":
    eprint(f"aiv: {msg}")
    raise SystemExit(1)


def need_file(path: Path) -> Path:
    if not path.exists():
        die(f"no existe: {path}")
    return path


def _nice(cmd: list) -> list[str]:
    cmd = list(map(str, cmd))
    return (["nice", "-n", "10"] if shutil.which("nice") else []) + cmd


def run(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(_nice(cmd), check=True, **kw)


def probe(path: Path) -> dict:
    """Devuelve width, height, fps, duration, has_audio de un video/imagen."""
    out = subprocess.check_output(
        [
            "ffprobe", "-v", "error",
            "-select_streams", "v:0",
            "-show_entries", "stream=width,height,r_frame_rate,avg_frame_rate,duration",
            "-show_entries", "format=duration",
            "-of", "json", str(path),
        ],
        text=True,
    )
    d = json.loads(out)
    st = d["streams"][0]
    w, h = int(st["width"]), int(st["height"])
    fps = st.get("avg_frame_rate") or st.get("r_frame_rate") or "30/1"
    if fps in ("0/0", "", "0/1"):
        fps = st.get("r_frame_rate") or "30/1"
    duration = float(st.get("duration") or d.get("format", {}).get("duration") or 0)
    a = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=index", "-of", "csv=p=0", str(path)],
        capture_output=True, text=True,
    )
    has_audio = bool(a.stdout.strip())
    return {"width": w, "height": h, "fps": fps, "duration": duration, "has_audio": has_audio}


def is_image(path: Path) -> bool:
    return path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tif", ".tiff"}


def fit_size(w: int, h: int, max_side: int) -> tuple[int, int]:
    if max_side and max_side > 0 and max(w, h) > max_side:
        s = max_side / max(w, h)
        w, h = int(round(w * s)), int(round(h * s))
    return max(2, w // 2 * 2), max(2, h // 2 * 2)


def parse_bg_color(value: str) -> np.ndarray:
    """Color sólido: #rrggbb, nombre CSS o 'r,g,b'. Devuelve (1,1,1,3) float32."""
    if "," in value:
        parts = [int(x) / 255.0 for x in value.split(",")]
        if len(parts) != 3:
            die(f"color inválido: {value}")
        rgb = parts
    else:
        try:
            rgb = [c / 255.0 for c in ImageColor.getrgb(value)[:3]]
        except ValueError:
            die(f"color inválido: {value}")
    return np.array(rgb, dtype=np.float32).reshape(1, 1, 1, 3)


# ── Whisper ────────────────────────────────────────────────────────────────

def whisper_run(inp: Path, out_base: Path, lang: str = "es", words: bool = False, quiet: bool = False) -> None:
    for p, what in ((WHISPER_MODEL, "modelo Whisper"), (WHISPER_VAD, "VAD de Whisper")):
        if not p.exists():
            die(f"falta {what}: {p} (correr 'subtitular' una vez o revisar README)")
    with tempfile.TemporaryDirectory(prefix="aiv-whisper-") as td:
        wav = Path(td) / "audio.wav"
        run([
            "ffmpeg", "-y", "-v", "error", "-i", str(inp), "-vn",
            "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le",
            "-af", "highpass=f=200,afftdn", str(wav),
        ])
        cmd = [
            "whisper-cli", "-m", str(WHISPER_MODEL), "-f", str(wav),
            "-osrt", "-ojf", "-of", str(out_base), "-l", lang,
            "--vad", "-vm", str(WHISPER_VAD), "-vt", "0.50",
        ]
        if words:
            cmd += ["--split-on-word"]
        if quiet:
            cmd += ["-np"]
        run(cmd, stdout=subprocess.DEVNULL if quiet else None)


def whisper_segments(json_path: Path) -> list[tuple[float, float, str]]:
    d = json.loads(json_path.read_text(encoding="utf-8"))
    out = []
    for seg in d.get("transcription", []):
        off = seg.get("offsets") or {}
        s, e = off.get("from"), off.get("to")
        if s is None or e is None:
            continue
        out.append((float(s) / 1000.0, float(e) / 1000.0, (seg.get("text") or "").strip()))
    return out


def cmd_transcribe(a) -> None:
    inp = need_file(Path(a.input).expanduser().resolve())
    out = Path(a.out).expanduser().resolve() if a.out else inp.with_suffix("")
    if out.suffix.lower() in {".srt", ".json", ".vtt", ".txt"}:
        out = out.with_suffix("")
    whisper_run(inp, out, a.lang, a.words)
    print(f"SRT:  {out}.srt\nJSON: {out}.json")


# ── Auto-cut por transcripción ─────────────────────────────────────────────

def cmd_autocut(a) -> None:
    inp = need_file(Path(a.input).expanduser().resolve())
    info = probe(inp)
    if not info["has_audio"]:
        die("el video no tiene pista de audio; no puedo detectar voz")
    with tempfile.TemporaryDirectory(prefix="aiv-cut-") as td:
        jpath = Path(a.json).expanduser().resolve() if a.json else Path(td) / "trans"
        if not a.json:
            whisper_run(inp, jpath, a.lang, quiet=True)
        if not Path(str(jpath) + ".json").exists():
            die(f"no encuentro la transcripción JSON: {jpath}.json")
        segs = whisper_segments(Path(str(jpath) + ".json"))
        if not segs:
            die("Whisper no detectó voz; el video queda igual (¿audio mudo o ruido?)")
        keep: list[list[float]] = []
        for s, e, _ in sorted(segs):
            s = max(0.0, s - a.pad)
            e = min(info["duration"], e + a.pad)
            if e <= s:
                continue
            if keep and s - keep[-1][1] <= a.min_gap:
                keep[-1][1] = max(keep[-1][1], e)
            else:
                keep.append([s, e])
        # si se descarta todo, conservar el original completo
        if not keep:
            die("no quedó ningún intervalo de voz")
        out = Path(a.out).expanduser().resolve() if a.out else inp.with_name(inp.stem + "_autocut.mp4")
        vaapi = use_vaapi()
        chunks = []
        for i, (s, e) in enumerate(keep):
            chunks.append(
                f"[0:v]trim=start={s:.3f}:end={e:.3f},setpts=PTS-STARTPTS[v{i}];"
                f"[0:a]atrim=start={s:.3f}:end={e:.3f},asetpts=PTS-STARTPTS[a{i}]"
            )
        n = len(keep)
        concat_in = "".join(f"[v{i}][a{i}]" for i in range(n))
        chunks.append(f"{concat_in}concat=n={n}:v=1:a=1[v][a];[v]{vtail(vaapi)}[vout]")
        run([
            "ffmpeg", "-y", "-v", "error",
            *(["-vaapi_device", VAAPI_DEVICE] if vaapi else []),
            "-i", str(inp),
            "-filter_complex", ";".join(chunks), "-map", "[vout]", "-map", "[a]",
            *vcodec_args(vaapi),
            "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(out),
        ])
    cuts = out.with_name(out.stem + ".cuts.json")
    cuts.write_text(json.dumps({
        "input": str(inp), "duration": info["duration"],
        "kept": [{"start": round(s, 3), "end": round(e, 3)} for s, e in keep],
        "removed_seconds": round(info["duration"] - sum(e - s for s, e in keep), 3),
    }, indent=2), encoding="utf-8")
    kept = sum(e - s for s, e in keep)
    print(f"Listo: {out}\nCortes: {cuts}\n{len(keep)} segmentos, {kept:.1f}s de {info['duration']:.1f}s")


# ── Matting IA ─────────────────────────────────────────────────────────────

def _torch():
    import torch
    return torch


def load_rvm(variant: str):
    torch = _torch()
    name = "rvm_mobilenetv3_fp32.torchscript" if variant == "mobilenet" else "rvm_resnet50_fp32.torchscript"
    path = RVM_DIR / name
    if not path.exists():
        die(f"falta modelo RVM: {path}")
    device = "cuda" if torch.cuda.is_available() else "cpu"
    if device == "cpu":
        eprint("aiv: GPU no disponible, RVM corre en CPU (lento)")
    model = torch.jit.load(str(path), map_location=device).eval().to(device)
    return model, device


def load_birefnet():
    """Carga el modelo de ComfyUI y lo deja en CPU (1024px no cabe en 8GB VRAM)."""
    app = COMFY / "app"
    if not BIREFNET_MODEL.exists():
        die(f"falta modelo BiRefNet: {BIREFNET_MODEL}")
    if str(app) not in sys.path:
        sys.path.insert(0, str(app))
    from comfy import bg_removal_model  # type: ignore
    eprint("aiv: BiRefNet en CPU (~15 s/imagen; en GPU de 8GB no cabe a 1024px)")
    m = bg_removal_model.load(str(BIREFNET_MODEL))
    if m is None:
        die("no se pudo cargar BiRefNet (archivo inválido)")
    return m


def birefnet_mask(bg_model, rgb: np.ndarray) -> np.ndarray:
    """rgb HxWx3 uint8 -> mask HxW float32 0..1 (BiRefNet en CPU)."""
    torch = _torch()
    from comfy.clip_model import clip_preprocess  # type: ignore
    torch.set_num_threads(os.cpu_count() or 4)
    h, w = rgb.shape[:2]
    x = torch.from_numpy(rgb).float().div(255.0).unsqueeze(0)  # [1,H,W,3]
    pv = clip_preprocess(x, size=bg_model.image_size, mean=bg_model.image_mean, std=bg_model.image_std, crop=False)
    with torch.no_grad():
        out = bg_model.model(pixel_values=pv.float())
        out = torch.nn.functional.interpolate(out, size=(h, w), mode="bicubic", antialias=False)
        mask = out.sigmoid()[0, 0].cpu().numpy().astype(np.float32)
    return np.clip(mask, 0.0, 1.0)


def rvm_image(model, device: str, rgb: np.ndarray, downsample: float | None) -> tuple[np.ndarray, np.ndarray]:
    torch = _torch()
    h, w = rgb.shape[:2]
    ratio = downsample if downsample else min(512.0 / max(h, w), 1.0)
    src = torch.from_numpy(rgb).to(device).float().div(255.0).permute(2, 0, 1).unsqueeze(0)
    rec = [None] * 4
    with torch.no_grad():
        fgr, pha, *rec = model(src, *rec, ratio)
    fgr = fgr[0].clamp(0, 1).permute(1, 2, 0).cpu().numpy()
    pha = pha[0, 0].clamp(0, 1).cpu().numpy()
    return fgr, pha


def despill_rgb(rgb: np.ndarray, mode: str | None) -> np.ndarray:
    """Despill simple tipo OBS: limita el canal del fondo a max de los otros dos."""
    if not mode:
        return rgb
    out = rgb.copy()
    if mode == "green":
        out[..., 1] = np.minimum(out[..., 1], np.maximum(out[..., 0], out[..., 2]))
    elif mode == "blue":
        out[..., 2] = np.minimum(out[..., 2], np.maximum(out[..., 0], out[..., 1]))
    return out


def _read_image_rgb(path: Path) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.uint8)


def _save_rgba(path: Path, rgb: np.ndarray, alpha: np.ndarray, bg: str | None) -> None:
    """Guarda PNG/JPEG: RGBA si no hay bg; si hay color/imagen, compone opaco."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if bg is None:
        rgba = np.concatenate([rgb, (alpha[..., None] * 255).astype(np.uint8)], axis=2)
        Image.fromarray(rgba, "RGBA").save(path)
        return
    if Path(bg).expanduser().exists():
        bgim = Image.open(Path(bg).expanduser()).convert("RGB")
        bgim = ImageOps.fit(bgim, (rgb.shape[1], rgb.shape[0]), method=Image.Resampling.LANCZOS)
        bga = np.asarray(bgim, dtype=np.float32) / 255.0
    else:
        bga = parse_bg_color(bg)  # (1,1,1,3)
    a = alpha[..., None]
    out = rgb.astype(np.float32) / 255.0 * a + bga * (1.0 - a)
    out_u8 = np.clip(out * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(out_u8).save(path)


def matte_image(inp: Path, out: Path, model_name: str, bg: str | None, downsample: float | None, max_side: int, variant: str, despill: str | None) -> None:
    rgb = _read_image_rgb(inp)
    if model_name == "birefnet":
        m = load_birefnet()
        alpha = birefnet_mask(m, rgb)
        fg = rgb
        if despill:
            fg = np.clip(despill_rgb(fg.astype(np.float32) / 255.0, despill) * 255.0 + 0.5, 0, 255).astype(np.uint8)
    else:
        model, device = load_rvm(variant)
        fg, alpha = rvm_image(model, device, rgb, downsample)
        fg = despill_rgb(fg, despill)
        fg = np.clip(fg * 255.0 + 0.5, 0, 255).astype(np.uint8)
    _save_rgba(out, fg, alpha, bg)
    print(f"Listo: {out}")


def _ffmpeg_encoder(video_out: Path, w: int, h: int, fps: str, inp: Path, pix_fmt_in: str, alpha: bool) -> subprocess.Popen:
    cmd = [
        "ffmpeg", "-y", "-v", "error",
        "-f", "rawvideo", "-pix_fmt", pix_fmt_in, "-s", f"{w}x{h}", "-r", fps, "-i", "-",
        "-i", str(inp),
        "-map", "0:v:0", "-map", "1:a?",
    ]
    if alpha:
        if video_out.suffix.lower() == ".webm":
            cmd += ["-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p", "-b:v", "0", "-crf", "24", "-auto-alt-ref", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4",
                    "-c:a", "libopus", "-b:a", "128k"]
        else:
            cmd += ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le", "-vendor", "apl0", "-qscale:v", "12",
                    "-c:a", "aac", "-b:a", "192k"]
    else:
        vaapi = use_vaapi()
        if vaapi:
            cmd = ["ffmpeg", "-y", "-v", "error", "-vaapi_device", VAAPI_DEVICE] + cmd[3:]
            cmd += ["-vf", vtail(vaapi)]
        cmd += vcodec_args(vaapi, level="4.2")
        cmd += ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
    cmd += ["-shortest", str(video_out)]
    return subprocess.Popen(_nice(cmd), stdin=subprocess.PIPE)


def matte_video(inp: Path, out: Path, variant: str, max_size: int, downsample: float | None, bg: str | None, despill: str | None = None) -> None:
    info = probe(inp)
    w, h = fit_size(info["width"], info["height"], max_size)
    model, device = load_rvm(variant)
    torch = _torch()
    alpha = bg is None
    if alpha:
        if out.suffix.lower() not in (".mov", ".webm"):
            out = out.with_suffix(".mov")
    elif out.suffix.lower() not in (".mp4", ".mkv", ".webm", ".mov"):
        out = out.with_suffix(".mp4")
    bg_t = None
    if not alpha:
        rgb_bg = parse_bg_color(bg)[0, 0, 0]
        bg_t = torch.tensor(rgb_bg, dtype=torch.float32, device=device).view(3, 1, 1)
    out.parent.mkdir(parents=True, exist_ok=True)
    dec = subprocess.Popen(
        ["ffmpeg", "-v", "error", "-i", str(inp), "-vf", f"scale={w}:{h}", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
        stdout=subprocess.PIPE,
    )
    pix = "rgba" if alpha else "rgb24"
    enc = _ffmpeg_encoder(out, w, h, info["fps"], inp, pix, alpha)
    assert dec.stdout and enc.stdin
    n = 0
    rec = [None] * 4
    ratio = downsample if downsample else min(512.0 / max(w, h), 1.0)
    frame_bytes = w * h * 3
    t0 = time.time()
    try:
        while True:
            buf = dec.stdout.read(frame_bytes)
            if len(buf) < frame_bytes:
                break
            arr = np.frombuffer(buf, dtype=np.uint8).reshape(h, w, 3)
            src = torch.from_numpy(arr).to(device, non_blocking=True)
            src = src.permute(2, 0, 1).unsqueeze(0).float().div_(255.0)
            with torch.no_grad():
                fgr, pha, *rec = model(src, *rec, ratio)
                fgr = fgr[0].clamp(0, 1)
                pha = pha[0, 0].clamp(0, 1)
                if despill == "green":
                    fgr[1] = torch.minimum(fgr[1], torch.maximum(fgr[0], fgr[2]))
                elif despill == "blue":
                    fgr[2] = torch.minimum(fgr[2], torch.maximum(fgr[0], fgr[1]))
                if alpha:
                    out_t = torch.cat([fgr, pha.unsqueeze(0)], dim=0)
                else:
                    out_t = fgr * pha + bg_t * (1.0 - pha)
                out_u8 = out_t.mul(255.0).round_().clamp_(0, 255).to(torch.uint8).permute(1, 2, 0).contiguous()
            enc.stdin.write(out_u8.cpu().numpy().tobytes())
            n += 1
            if n % 100 == 0:
                eprint(f"aiv: {n} frames ({time.time() - t0:.0f}s)")
        enc.stdin.close()
        dec.stdout.close()
        rc = enc.wait()
        dec.wait()
        if rc != 0:
            die("ffmpeg falló al codificar el video")
    except BrokenPipeError:
        die("ffmpeg cerró el pipe (revisar espacio/disco o codec)")
    print(f"Listo: {out} ({n} frames, {time.time() - t0:.0f}s, RVM {variant})")


def cmd_matte(a) -> None:
    inp = need_file(Path(a.input).expanduser().resolve())
    if is_image(inp):
        model_name = a.model if a.model != "auto" else "birefnet"
        out = Path(a.out).expanduser().resolve() if a.out else inp.with_name(inp.stem + ("_comp.png" if a.bg else "_matte.png"))
        matte_image(inp, out, model_name, a.bg, a.downsample, a.max_size, a.variant, a.despill)
        return
    if a.model == "birefnet":
        die("BiRefNet en este stack es solo para imágenes; para video usar RVM (--model rvm o auto)")
    if a.bg and Path(a.bg).expanduser().exists():
        bg_path = Path(a.bg).expanduser().resolve()
        out = Path(a.out).expanduser().resolve() if a.out else inp.with_name(inp.stem + "_comp.mp4")
        with tempfile.TemporaryDirectory(prefix="aiv-matte-") as td:
            tmp = Path(td) / "alpha.mov"
            matte_video(inp, tmp, a.variant, a.max_size, a.downsample, None, a.despill)
            compose_files(tmp, bg_path, out, None)
        print(f"Listo: {out}")
        return
    if a.out:
        out = Path(a.out).expanduser().resolve()
    elif a.bg:
        out = inp.with_name(inp.stem + "_comp.mp4")
    else:
        out = inp.with_name(inp.stem + "_matte.mov")
    matte_video(inp, out, a.variant, a.max_size, a.downsample, a.bg, a.despill)


# ── Composición ────────────────────────────────────────────────────────────

def compose_files(fg: Path, bg: Path, out: Path, audio: Path | None) -> None:
    info = probe(fg)
    w, h = info["width"], info["height"]
    dur = info["duration"]
    fps = info["fps"]
    out.parent.mkdir(parents=True, exist_ok=True)
    vaapi = use_vaapi()
    tail = vtail(vaapi)
    pre = ["ffmpeg", "-y", "-v", "error"] + (["-vaapi_device", VAAPI_DEVICE] if vaapi else [])
    if is_image(bg):
        cmd = [
            *pre,
            "-loop", "1", "-i", str(bg), "-i", str(fg),
            "-filter_complex",
            f"[0:v]scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},setsar=1[bg];"
            f"[bg][1:v]overlay=0:0:shortest=1,{tail}[v]",
            "-map", "[v]",
        ]
    else:
        cmd = [
            *pre,
            "-stream_loop", "-1", "-i", str(bg), "-i", str(fg),
            "-filter_complex",
            f"[0:v]scale={w}:{h}:force_original_aspect_ratio=increase,crop={w}:{h},setsar=1[bg];"
            f"[bg][1:v]overlay=0:0:shortest=1,{tail}[v]",
            "-map", "[v]",
        ]
    # audio: del fg si tiene, si no del --audio explícito
    if info["has_audio"]:
        cmd += ["-map", "1:a:0?"]
    elif audio:
        idx = 2
        cmd += ["-i", str(audio), "-map", f"{idx}:a:0"]
    cmd += vcodec_args(vaapi)
    if info["has_audio"] or audio:
        cmd += ["-c:a", "aac", "-b:a", "192k"]
    cmd += ["-t", f"{dur:.3f}", "-movflags", "+faststart", str(out)]
    run(cmd)


def cmd_compose(a) -> None:
    fg = need_file(Path(a.fg).expanduser().resolve())
    bg = need_file(Path(a.bg).expanduser().resolve())
    out = Path(a.out).expanduser().resolve()
    compose_files(fg, bg, out, Path(a.audio).expanduser().resolve() if a.audio else None)
    print(f"Listo: {out}")


# ── Upscale Real-ESRGAN (Vulkan) ───────────────────────────────────────────

def cmd_upscale(a) -> None:
    inp = need_file(Path(a.input).expanduser().resolve())
    if is_image(inp):
        out = Path(a.out).expanduser().resolve() if a.out else inp.with_name(inp.stem + f"_x{a.scale}.png")
        run(["realesrgan-ncnn-vulkan", "-i", str(inp), "-o", str(out),
             "-n", a.model, "-s", str(a.scale), "-f", Path(out).suffix.lstrip(".") or "png", "-t", "256"])
        print(f"Listo: {out}")
        return
    info = probe(inp)
    out = Path(a.out).expanduser().resolve() if a.out else inp.with_name(inp.stem + f"_x{a.scale}.mp4")
    with tempfile.TemporaryDirectory(prefix="aiv-up-") as td:
        src, up = Path(td) / "in", Path(td) / "up"
        src.mkdir(); up.mkdir()
        run(["ffmpeg", "-y", "-v", "error", "-i", str(inp), "-fps_mode", "passthrough", str(src / "f_%06d.png")])
        run(["realesrgan-ncnn-vulkan", "-i", str(src), "-o", str(up),
             "-n", a.model, "-s", str(a.scale), "-f", "png", "-t", "256", "-j", "2:2:2"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        vaapi = use_vaapi()
        cmd = [
            "ffmpeg", "-y", "-v", "error",
            *(["-vaapi_device", VAAPI_DEVICE] if vaapi else []),
            "-framerate", info["fps"], "-i", str(up / "f_%06d.png"),
            "-i", str(inp), "-map", "0:v:0", "-map", "1:a?",
            "-vf", f"scale=trunc(iw/2)*2:trunc(ih/2)*2:flags=lanczos,{vtail(vaapi)}",
            *vcodec_args(vaapi),
            "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart", str(out),
        ]
        run(cmd)
    print(f"Listo: {out}")


# ── ComfyUI ────────────────────────────────────────────────────────────────

def comfy_reachable(timeout: float = 2.0) -> bool:
    try:
        with urllib.request.urlopen(COMFY_URL + "/system_stats", timeout=timeout) as r:
            return r.status == 200
    except Exception:
        return False


def _pidfile() -> Path:
    p = BASE / "run" / "comfy.pid"
    p.parent.mkdir(parents=True, exist_ok=True)
    return p


def cmd_comfy(a) -> None:
    pf = _pidfile()
    if a.action == "status":
        alive = False
        if pf.exists():
            try:
                os.kill(int(pf.read_text().strip()), 0)
                alive = True
            except Exception:
                pass
        print(f"ComfyUI: {'corriendo' if alive and comfy_reachable() else 'detenido'}")
        if alive and comfy_reachable():
            print(f"URL: {COMFY_URL}")
        return
    if a.action == "stop":
        if not pf.exists():
            print("ComfyUI: no había pid registrado")
            return
        pid = int(pf.read_text().strip())
        try:
            os.killpg(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        for _ in range(50):
            try:
                os.kill(pid, 0)
                time.sleep(0.2)
            except ProcessLookupError:
                break
        else:
            try:
                os.killpg(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        pf.unlink(missing_ok=True)
        print("ComfyUI: detenido")
        return
    if comfy_reachable():
        print(f"ComfyUI ya está corriendo en {COMFY_URL}")
        return
    log = BASE / "run" / "comfy.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    script = COMFY / "scripts" / "comfy_run.sh"
    need_file(script)
    with open(log, "ab") as f:
        proc = subprocess.Popen([str(script)], stdout=f, stderr=subprocess.STDOUT, start_new_session=True)
    pf.write_text(str(proc.pid))
    for _ in range(120):
        if comfy_reachable(1.0):
            print(f"ComfyUI listo en {COMFY_URL} (pid {proc.pid}, log {log})")
            return
        if proc.poll() is not None:
            die(f"ComfyUI murió al arrancar; ver {log}")
        time.sleep(1)
    die(f"ComfyUI no respondió en 120s; ver {log}")


# ── Doctor ─────────────────────────────────────────────────────────────────

def cmd_doctor(a) -> None:
    ok = True
    for c in BINARIES:
        p = shutil.which(c)
        print(f"{'OK ' if p else 'FALTA'} {c}: {p or ''}")
        ok &= bool(p)
    for name, p in [
        ("Whisper large-v3", WHISPER_MODEL),
        ("Whisper VAD", WHISPER_VAD),
        ("BiRefNet", BIREFNET_MODEL),
        ("RVM resnet50", RVM_DIR / "rvm_resnet50_fp32.torchscript"),
        ("RVM mobilenetv3", RVM_DIR / "rvm_mobilenetv3_fp32.torchscript"),
    ]:
        print(f"{'OK ' if p.exists() else 'FALTA'} {name}: {p}")
        ok &= p.exists()
    try:
        import torch
        print(f"OK  torch {torch.__version__} (rocm {torch.version.hip}) GPU={torch.cuda.is_available()}"
              + (f" {torch.cuda.get_device_name(0)}" if torch.cuda.is_available() else ""))
    except Exception as e:
        print(f"FALTA torch: {e}")
        ok = False
    comfy = COMFY / "app" / "main.py"
    print(f"{'OK ' if comfy.exists() else 'FALTA'} ComfyUI: {COMFY}")
    ok &= comfy.exists()
    for name, path in [
        ("Resemble Enhance (venv)", BASE / "venv-enhance/bin/python"),
        ("ZONOS3-Mini (venv)", BASE / "venv-tts/bin/python"),
        ("Perfil de voz", BASE / "voice/ref_raw.wav"),
        ("Retrato creador", BASE / "portrait/creator.png"),
        ("Style kit", BASE / "style/bg_studio_purple.png"),
    ]:
        print(f"{'OK ' if path.exists() else 'FALTA'} {name}: {path}")
        ok &= path.exists()
    print("estado:", "listo" if ok else "incompleto")
    raise SystemExit(0 if ok else 1)


# ── CLI ────────────────────────────────────────────────────────────────────

def main() -> None:
    p = argparse.ArgumentParser(prog="aiv", description="Edición de video con IA local (RVM, BiRefNet, Whisper, Real-ESRGAN, ComfyUI)")
    sub = p.add_subparsers(dest="cmd", required=True)

    q = sub.add_parser("doctor", help="verificar binarios, modelos y GPU")
    q.set_defaults(func=cmd_doctor)

    q = sub.add_parser("transcribe", help="audio/video -> SRT + JSON con Whisper (GPU Vulkan)")
    q.add_argument("input")
    q.add_argument("-o", "--out", help="ruta base sin extensión (default: junto al input)")
    q.add_argument("-l", "--lang", default="es")
    q.add_argument("--words", action="store_true", help="partir por palabra (karaoke)")
    q.set_defaults(func=cmd_transcribe)

    q = sub.add_parser("autocut", help="quitar silencios por transcripción y concatenar")
    q.add_argument("input")
    q.add_argument("-o", "--out")
    q.add_argument("--json", help="JSON de Whisper ya generado (ahorra transcribir)")
    q.add_argument("-l", "--lang", default="es")
    q.add_argument("--min-gap", type=float, default=0.5, help="pausas >= esto se eliminan (segundos)")
    q.add_argument("--pad", type=float, default=0.12, help="margen alrededor de la voz (segundos)")
    q.set_defaults(func=cmd_autocut)

    q = sub.add_parser("matte", help="fondo transparente con IA (video: RVM; imagen: BiRefNet/RVM)")
    q.add_argument("input")
    q.add_argument("-o", "--out", help="salida (.mov/.webm con alpha, o .mp4/.png con --bg)")
    q.add_argument("--model", choices=["auto", "rvm", "birefnet"], default="auto")
    q.add_argument("--variant", choices=["resnet", "mobilenet"], default="resnet")
    q.add_argument("--bg", help="#rrggbb, nombre CSS, r,g,b o ruta de imagen/video de fondo")
    q.add_argument("--max-size", type=int, default=0, help="lado mayor máximo para el matte de video (0 = resolución original; default)")
    q.add_argument("--downsample", type=float, default=None, help="downsample_ratio de RVM (default auto ~512px lado mayor)")
    q.add_argument("--despill", choices=["green", "blue"], default=None, help="limpiar derrame de fondo verde/azul")
    q.set_defaults(func=cmd_matte)

    q = sub.add_parser("compose", help="superponer un foreground con alpha sobre un fondo")
    q.add_argument("fg")
    q.add_argument("bg")
    q.add_argument("out")
    q.add_argument("--audio", help="audio alternativo si el fg no lo trae")
    q.set_defaults(func=cmd_compose)

    q = sub.add_parser("upscale", help="upscale x2/x3/x4 con Real-ESRGAN (Vulkan)")
    q.add_argument("input")
    q.add_argument("-o", "--out")
    q.add_argument("--scale", type=int, choices=[2, 3, 4], default=2)
    q.add_argument("--model", default="realesrgan-x4plus",
                   choices=["realesrgan-x4plus", "realesrgan-x4plus-anime", "realesrnet-x4plus", "realesr-animevideov3"])
    q.set_defaults(func=cmd_upscale)

    q = sub.add_parser("comfy", help="arrancar/parar el servidor ComfyUI local (Wan 2.2, SDXL, BiRefNet)")
    q.add_argument("action", choices=["start", "stop", "status"])
    q.set_defaults(func=cmd_comfy)

    args = p.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
