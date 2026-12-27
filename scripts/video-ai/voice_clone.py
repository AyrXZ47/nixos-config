#!/usr/bin/env python3
"""Clonación de voz local con ZONOS3-Mini-hf (GPU ROCm, 44.1 kHz, Apache-2.0)."""
import argparse, os, sys, time
from pathlib import Path

import numpy as np
import soundfile as sf
import torch

BASE = Path.home() / ".local/share/video-ai"
DEFAULT_REF = BASE / "voice/ref_raw.wav"
DEFAULT_TEXT = BASE / "voice/profile.txt"


def main():
    ap = argparse.ArgumentParser(description="Genera voz clonada local (ZONOS3-Mini-hf)")
    ap.add_argument("text", nargs="?", help="texto a decir; si se omite usar --text-file")
    ap.add_argument("--text-file", help="archivo de texto")
    ap.add_argument("-o", "--out", required=True, help="WAV de salida (44.1 kHz mono)")
    ap.add_argument("--ref-audio", default=str(DEFAULT_REF), help="audio de referencia (voz a clonar)")
    ap.add_argument("-l", "--language", default="es", help="código de idioma (es, en_us, fr_fr, ...)")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--max-frames", type=int, default=None)
    ap.add_argument("--fade-out-ms", type=float, default=30.0)
    ap.add_argument("--speaker-cfg-scale", type=float, default=1.0,
                    help=">1 refuerza la voz (más lento; experimental, puede degradar)")
    ap.add_argument("--model", default="Zyphra/ZONOS3-Mini-hf")
    args = ap.parse_args()
    text = args.text
    if args.text_file:
        text = Path(args.text_file).expanduser().read_text(encoding="utf-8").strip()
    if not text:
        sys.exit("falta texto (posicional o --text-file)")
    ref = Path(args.ref_audio).expanduser().resolve()
    if not ref.exists():
        sys.exit(f"no existe audio de referencia: {ref}")
    wav, sr = sf.read(str(ref), dtype="float32", always_2d=True)
    if wav.shape[1] > 1:
        wav = wav.mean(axis=1, keepdims=True)
    out = Path(args.out).expanduser().resolve()
    out.parent.mkdir(parents=True, exist_ok=True)

    from transformers import AutoModel
    t0 = time.time()
    model = AutoModel.from_pretrained(args.model, trust_remote_code=True, dtype=torch.bfloat16, device_map="cuda")
    kw = dict(speaker_audio=wav.T, speaker_sample_rate=sr, language=args.language, seed=args.seed,
              fade_out_ms=args.fade_out_ms)
    if args.max_frames:
        kw["max_new_frames"] = args.max_frames
    if args.speaker_cfg_scale and args.speaker_cfg_scale != 1.0:
        kw["speaker_cfg_scale"] = args.speaker_cfg_scale
    t1 = time.time()
    res = model.generate(text, **kw)
    waveform = res.waveform.detach().cpu().float()
    peak = float(waveform.abs().max()) if waveform.numel() else 0.0
    if peak > 0.891:
        waveform = waveform * (0.891 / peak)
    sf.write(str(out), waveform.numpy(), int(res.sampling_rate))
    dur = len(waveform) / res.sampling_rate
    print(f"Listo: {out} ({dur:.2f}s audio, {time.time()-t1:.1f}s gen, seed={res.seed}, {args.model})")


if __name__ == "__main__":
    main()
