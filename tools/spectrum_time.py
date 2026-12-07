import sys
import wave
import numpy as np

def load(p):
    w = wave.open(p, 'rb')
    n = w.getnframes(); ch = w.getnchannels(); sw = w.getsampwidth(); fs = w.getframerate()
    raw = w.readframes(n); w.close()
    if sw == 2:
        x = np.frombuffer(raw, dtype='<i2').astype(np.float64) / 32768.0
    elif sw == 4:
        x = np.frombuffer(raw, dtype='<i4').astype(np.float64) / 2147483648.0
    else:
        raise RuntimeError((p, sw))
    if ch > 1:
        x = x.reshape(-1, ch).mean(axis=1)
    return x, fs

for p in sys.argv[1:]:
    x, fs = load(p)
    print('\n', p, 'n', len(x), 'dur', round(len(x)/fs, 3),
          'rms', round(float(np.sqrt(np.mean(x**2))), 4))
    win = int(0.1 * fs)
    for i in range(0, len(x) - win + 1, win):
        s = x[i:i+win]
        r = float(np.sqrt(np.mean(s**2)))
        X = np.abs(np.fft.rfft(s * np.hanning(len(s))))
        f = np.fft.rfftfreq(len(s), 1/fs)
        fpk = float(f[np.argmax(X)]) if len(X) else 0
        if r > 0.005:
            print(f'  t={i/fs:5.2f} rms={r:.4f} peak={fpk:7.1f} Hz')
