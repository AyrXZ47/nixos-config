#!/usr/bin/env python3
"""Realce de voz local con Resemble Enhance (GPU ROCm): denoise + restauración/bandwidth."""
import argparse, os, subprocess, sys, tempfile, time
from pathlib import Path

import numpy as np
import soundfile as sf
import torch

BASE = Path.home() / ".local/share/video-ai"
DEFAULT_RUN = BASE / "models/resemble-enhance/enhancer_stage2"


def eprint(*a):
    print(*a, file=sys.stderr, flush=True)


def load_audio(path: Path) -> tuple[np.ndarray, int]:
    if path.suffix.lower() == ".wav":
        x, sr = sf.read(str(path), dtype="float32", always_2d=True)
        return x.mean(axis=1), sr
    with tempfile.TemporaryDirectory(prefix="aiv-enh-") as td:
        wav = Path(td) / "in.wav"
        subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", str(path), "-vn", "-ac", "1", "-ar", "44100", "-c:a", "pcm_s16le", str(wav)], check=True)
        x, sr = sf.read(str(wav), dtype="float32", always_2d=True)
        return x.mean(axis=1), sr


def main():
    ap = argparse.ArgumentParser(description="Realce de voz local (Resemble Enhance)")
    ap.add_argument("input")
    ap.add_argument("output", nargs="?")
    ap.add_argument("--nfe", type=int, default=16, help="pasos CFM (más = mejor y más lento; 16 rápido, 32 calidad)")
    ap.add_argument("--lambd", type=float, default=0.5, help="fuerza de denoise (0..1)")
    ap.add_argument("--tau", type=float, default=0.5)
    ap.add_argument("--denoise-only", action="store_true", help="solo denoise (mucho más rápido)")
    ap.add_argument("--device", default="cuda")
    ap.add_argument("--run-dir", default=str(DEFAULT_RUN))
    args = ap.parse_args()
    inp = Path(args.input).expanduser().resolve()
    if not inp.exists():
        sys.exit(f"no existe: {inp}")
    out = Path(args.output).expanduser().resolve() if args.output else inp.with_name(inp.stem + "_enhanced.wav")
    out.parent.mkdir(parents=True, exist_ok=True)

    from resemble_enhance.enhancer.inference import denoise, enhance
    x, sr = load_audio(inp)
    if sr != 44100:
        import librosa
        x = librosa.resample(x, orig_sr=sr, target_sr=44100)
        sr = 44100
    dwav = torch.from_numpy(x.astype(np.float32))
    device = args.device
    if device.startswith("cuda") and not torch.cuda.is_available():
        eprint("aiv-voice-enhance: GPU no disponible, usando CPU")
        device = "cpu"
    t0 = time.time()
    with torch.inference_mode():
        if args.denoise_only:
            y, sr2 = denoise(dwav=dwav, sr=sr, device=device, run_dir=Path(args.run_dir))
        else:
            y, sr2 = enhance(dwav=dwav, sr=sr, device=device, nfe=args.nfe,
                             solver="midpoint", lambd=args.lambd, tau=args.tau,
                             run_dir=Path(args.run_dir))
    yn = y.detach().cpu().float().numpy()
    peak = float(np.max(np.abs(yn))) if len(yn) else 0.0
    if peak > 0.891:  # deja headroom a -1 dBFS
        yn = yn * (0.891 / peak)
    sf.write(str(out), yn, int(sr2))
    print(f"Listo: {out} ({len(yn)/sr2:.2f}s, {time.time()-t0:.1f}s, {device}, nfe={args.nfe if not args.denoise_only else 'denoise-only'})")


if __name__ == "__main__":
    main()
