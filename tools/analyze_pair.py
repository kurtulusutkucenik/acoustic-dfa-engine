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

tx_path, rx_path = sys.argv[1], sys.argv[2]
tx, fs = load(tx_path)
rx, fs_rx = load(rx_path)
print('tx', len(tx), fs, 'rms', round(float(np.sqrt(np.mean(tx**2))), 4))
print('rx', len(rx), fs_rx, 'rms', round(float(np.sqrt(np.mean(rx**2))), 4),
      'peak', round(float(np.max(np.abs(rx))), 4),
      'clip%', round(float(np.mean(np.abs(rx) >= 0.999) * 100), 3))

best = (-1.0, 0)
for off in range(0, max(1, len(rx) - len(tx)), int(0.01 * fs_rx)):
    s = rx[off:off+len(tx)]
    if len(s) < len(tx):
        break
    c = float(np.corrcoef(tx, s)[0, 1])
    if c > best[0]:
        best = (c, off)
print('best corr=', round(best[0], 4), 'offset=', round(best[1]/fs_rx, 3), 's')
seg = rx[best[1]:best[1]+len(tx)]
for name, x in [('tx', tx), ('rx', seg)]:
    X = np.abs(np.fft.rfft(x * np.hanning(len(x))))
    f = np.fft.rfftfreq(len(x), 1/fs_rx)
    idx = np.argsort(X)[-8:][::-1]
    peaks = [(round(float(f[i]), 1), round(float(X[i]/X.max()), 3)) for i in idx]
    print(name, 'top peaks:', peaks)

win = int(0.25 * fs_rx)
print('rx 0.25s window RMS:')
for i in range(0, len(rx) - win + 1, win):
    r = float(np.sqrt(np.mean(rx[i:i+win]**2)))
    if r > 1e-4:
        print(f'  t={i/fs_rx:5.2f}s rms={r:.4f}')
