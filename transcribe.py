#!/usr/bin/env python3
"""Transcribe audio to timestamped Markdown with faster-whisper.

Usage: transcribe.py <audio> <out.md> [model]
Device auto-detect: CUDA float16 if a GPU is usable, else CPU int8.
Override with WHISPER_DEVICE=cuda|cpu, WHISPER_LANG=zh|en|... (empty = auto).
"""
import os
import sys
import time


def ts(sec):
    sec = int(sec)
    h, m, s = sec // 3600, (sec % 3600) // 60, sec % 60
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def pick_device():
    forced = os.environ.get("WHISPER_DEVICE", "").strip().lower()
    if forced in ("cuda", "cpu"):
        return forced, "float16" if forced == "cuda" else "int8"
    try:
        import ctranslate2

        if ctranslate2.get_cuda_device_count() > 0:
            return "cuda", "float16"
    except Exception:
        pass
    return "cpu", "int8"


def main():
    if len(sys.argv) < 3 or sys.argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if len(sys.argv) > 1 else 2
    audio, out = sys.argv[1], sys.argv[2]
    model_name = sys.argv[3] if len(sys.argv) > 3 else os.environ.get(
        "WHISPER_MODEL", "large-v3-turbo"
    )
    lang = os.environ.get("WHISPER_LANG", "zh") or None
    device, compute = pick_device()
    print(f"device={device} compute={compute} model={model_name}", flush=True)

    from faster_whisper import WhisperModel

    def run(device, compute):
        t0 = time.time()
        model = WhisperModel(model_name, device=device, compute_type=compute)
        print(f"model_load_s={time.time() - t0:.1f}", flush=True)
        t0 = time.time()
        segments, info = model.transcribe(
            audio, language=lang, beam_size=5, vad_filter=True
        )
        lines = []
        for s in segments:
            text = s.text.strip()
            if text:
                lines.append(f"[{ts(s.start)}] {text}")
        return lines, info, time.time() - t0

    try:
        lines, info, elapsed = run(device, compute)
    except Exception as e:
        # CUDA can fail late (e.g. libcublas missing at encode time, after the
        # model loads fine), so the CPU fallback must cover transcription too.
        if device != "cuda":
            raise
        print(f"cuda failed ({e}); falling back to cpu int8", flush=True)
        lines, info, elapsed = run("cpu", "int8")
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"audio_duration_s={info.duration:.1f}")
    print(f"transcribe_s={elapsed:.1f}")
    if elapsed > 0:
        print(f"realtime_x={info.duration / elapsed:.1f}")
    print(f"segments={len(lines)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
