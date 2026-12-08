#!/usr/bin/env python3
"""Genera apps/admin/assets/alert.wav: due toni sinusoidali (~0,4 s), mono 16 bit 22050 Hz.
Nessun download: python3 standard. Uso: python3 scripts/gen-alert-wav.py <percorso>"""
import math, struct, sys, wave

RATE = 22050
out = sys.argv[1] if len(sys.argv) > 1 else "apps/admin/assets/alert.wav"
frames = bytearray()
for freq, dur in ((880.0, 0.18), (0.0, 0.04), (1320.0, 0.18)):
    n = int(RATE * dur)
    for i in range(n):
        env = min(1.0, i / (0.01 * RATE), (n - i) / (0.01 * RATE))  # attacco/rilascio 10 ms
        v = 0.6 * env * math.sin(2 * math.pi * freq * i / RATE) if freq else 0.0
        frames += struct.pack("<h", int(v * 32767))
with wave.open(out, "wb") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(RATE)
    w.writeframes(bytes(frames))
print(out, len(frames) // 2, "campioni")
