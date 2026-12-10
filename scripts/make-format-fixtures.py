#!/usr/bin/env python3
"""Generate six short synthetic audio samples; requires ffmpeg, never uses personal music."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parent.parent / "build" / "fixtures" / "Music"
root.mkdir(parents=True, exist_ok=True)
formats = [
    ("01 晨光.wav", "pcm_s16le", 48000),
    ("02 风经过.aiff", "pcm_s16be", 44100),
    ("03 慢一点.flac", "flac", 48000),
    ("04 远处的灯.mp3", "libmp3lame", 44100),
    ("05 沿途.m4a", "aac", 48000),
    ("06 归来.m4a", "alac", 44100),
]
for index, (name, codec, rate) in enumerate(formats):
    subprocess.run([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi",
        "-i", f"sine=frequency={220 + index * 55}:duration=6:sample_rate={rate}",
        "-ac", "2", "-c:a", codec, "-metadata", f"title={Path(name).stem[3:]}",
        "-metadata", "artist=声间测试", "-metadata", "album=声音练习", str(root / name),
    ], check=True)
    (root / Path(name).with_suffix(".lrc")).write_text(
        "[00:00.00]声音练习\n[00:01.50]给音乐一点时间\n[00:03.00]让声音慢慢流动\n[00:04.50]回到此刻\n", encoding="utf-8"
    )
print(root)
