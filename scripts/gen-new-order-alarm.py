#!/usr/bin/env python3
"""Genera il suono INSISTENTE della notifica "nuovo ordine" (canale Android `new_orders_v3`).

~4 s, mono, 44 100 Hz, PCM 16 bit. Otto colpi di campanello (periodo 0,5 s) che alternano
2 400 Hz e 3 000 Hz, la banda in cui l'orecchio è più sensibile e che attraversa il rumore di
un locale. Ogni colpo ha fondamentale + armoniche (x2, x3, x4) + una componente inarmonica di
campana e un attacco secco. Poi l'onda è "riempita": una saturazione dolce (tanh) alza il livello
medio (RMS) senza superare il picco, e il risultato è normalizzato a -1 dBFS (picco 0,891 del
fondo scala, nessun clipping: il valore massimo resta sotto 32 767). La durata (4 s) è inferiore
al rinvio (10 s, migrazione 0023) così ogni suono finisce prima del successivo.
Il volume reale lo decide il tablet (volume sveglia al massimo, vedi README).
Solo libreria standard, nessun download, nessun materiale con copyright, risultato
deterministico (stessi byte a ogni esecuzione).

Uso: python3 scripts/gen-new-order-alarm.py [percorso.wav]   (--help: questo testo)
Predefinito: apps/admin/android/app/src/main/res/raw/new_order_alarm_v3.wav
(il nome deve restare `new_order_alarm_v3`: è il `sound` di push_templates.ts e del canale
`new_orders_v3` in StaffApplication.kt; res/raw/keep.xml lo protegge dalla build di rilascio).
Il vecchio new_order_alarm.wav (canale v2) NON si tocca: è già sui tablet installati.
"""
import math
import os
import struct
import sys
import wave

RATE = 44100
PEAK = 10 ** (-1 / 20)      # -1 dBFS = 0,891
DRIVE = 2.2                 # saturazione dolce: più alto = onda più piena
REPEATS = 8
PERIOD = 0.5                # secondi fra un colpo e il successivo
TOTAL = REPEATS * PERIOD    # 4 s
STRIKE_DUR = 0.46           # ogni colpo si spegne prima del successivo
FREQS = [2400.0, 3000.0]    # alternati
# (rapporto, ampiezza, decadimento 1/s)
PARTIALS = [(1.0, 1.0, 5.0), (2.0, 0.6, 6.0), (3.0, 0.45, 7.0), (4.0, 0.3, 8.0), (2.76, 0.35, 9.0)]


def strike(t: float, freq: float) -> float:
    if t < 0 or t > STRIKE_DUR:
        return 0.0
    attack = min(1.0, t / 0.002)
    release = min(1.0, (STRIKE_DUR - t) / 0.03)
    v = 0.0
    for ratio, amp, decay in PARTIALS:
        v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * freq * ratio * t)
    return v * attack * release


def sample(t: float) -> float:
    k = int(t / PERIOD)
    return strike(t - k * PERIOD, FREQS[k % len(FREQS)])


def render() -> list:
    n = int(TOTAL * RATE)
    raw = [sample(i / RATE) for i in range(n)]
    peak = max(abs(x) for x in raw) or 1.0
    full = [math.tanh(DRIVE * x / peak) for x in raw]   # onda piena, |x| < 1
    peak2 = max(abs(x) for x in full) or 1.0
    return [int(round(x / peak2 * PEAK * 32767)) for x in full]


def main() -> None:
    args = sys.argv[1:]
    if args and args[0] in ('-h', '--help'):
        print(__doc__.strip())
        return
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = args[0] if args else os.path.join(root, 'apps/admin/android/app/src/main/res/raw/new_order_alarm_v3.wav')
    pcm = render()
    assert max(abs(x) for x in pcm) <= 32767 * PEAK + 1, 'clipping'
    if os.path.dirname(out):
        os.makedirs(os.path.dirname(out), exist_ok=True)
    with wave.open(out, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b''.join(struct.pack('<h', x) for x in pcm))
    pk = max(abs(x) for x in pcm)
    rms = math.sqrt(sum(x * x for x in pcm) / len(pcm))
    print(out, len(pcm), 'campioni', f'{TOTAL:.1f} s', f'picco {20 * math.log10(pk / 32768):.2f} dBFS', f'RMS {20 * math.log10(rms / 32768):.1f} dBFS')


if __name__ == '__main__':
    main()
