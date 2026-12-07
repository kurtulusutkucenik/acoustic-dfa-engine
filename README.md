# Acoustic DFA Engine

A modular education and research project for GNU Octave 8.4+ that combines
acoustic covert-channel simulation in air-gapped systems with deterministic
finite automaton (DFA) protocol validation.

> **Ethical and legal notice:** This software must only be used on your own
> devices and in authorized laboratory and educational environments for
> acoustic channel analysis and leakage detection. Covert data transfer or
> unauthorized signal injection into third-party systems is neither legal nor
> ethical.
>
> **Version v1.6.0:** Adds HMAC-SHA-256 authentication, a 1-byte anti-replay
> window, and a sliding-window/JSONL streaming listener.

![Audible simulation report](docs/simulation_report_audible.png)

[![octave-ci](https://github.com/kurtulusutkucenik/acoustic-dfa-engine/actions/workflows/octave-ci.yml/badge.svg)](https://github.com/kurtulusutkucenik/acoustic-dfa-engine/actions/workflows/octave-ci.yml)

> Roadmap and phase tracking: [`PLAN.md`](PLAN.md)

## What does it do?

- **MFSK transmitter:** Maps the `S`, `A`, `B`, and `E` symbols to windowed
  sinusoidal tones spaced 300 Hz apart, inserts guard silence, and produces
  `.wav` output with optional AWGN.
- **Goertzel DSP front end:** Splits the signal into overlapping frames,
  applies a Hamming window, computes Goertzel power at the target frequencies,
  and searches ±20 Hz to compensate for oscillator drift.
- **Adaptive detection:** Estimates the noise floor from in-band bins outside
  the target tones. Tone decisions are based on ambient noise rather than a
  fixed absolute threshold.
- **DFA protocol engine:** Executes the `q0 -> q1 -> q2 -> q3 -> q_accept`
  transitions, returns to `q0` on an invalid symbol, debounces consecutive
  repetitions, and produces a JSON state/alarm report.
- **Integrity, authentication, and threat classification (v1.6.0):** CRC-8/ATM
  transport integrity, a truncated `MAC_TAG` based on HMAC-SHA-256, a 1-byte
  `SEQ_NUM` anti-replay window, and `clear / authorized / unauthorized /
  suspicious / tampered` IDS classification. A wrong key raises `auth_failed`;
  a duplicate or stale sequence raises `replay_attack`.
- **Authenticated payload frame (Phase 1 + v1.6.0):**
  `config(..., 'frame')` selects a 16-ary (nibble) MFSK data alphabet and the
  `[SYNC] + [SEQ_NUM] + [PAYLOAD] + [MAC_TAG] + [CRC8] + [END]` frame layout.
  The MAC is computed over `SEQ_NUM || PAYLOAD` with the `PSK`, while CRC-8
  protects the `SEQ_NUM || PAYLOAD || MAC_TAG` body. The receiver checks
  CRC-8, then HMAC, then anti-replay, and raises the corresponding alarm on a
  mismatch.
- **Preamble synchronization (Phase 2):** A Barker-like `P Q P` frequency
  preamble is prepended to every packet. The receiver searches for the
  preamble with a sliding window over the burst sequence and aligns `START`
  when it achieves lock. Packets that arrive after 0-2 s of random
  silence/noise are therefore captured automatically (`info.sync`,
  `report.sync`).
- **Channel model:** Realistic impairment testing with frequency offset, clock
  error (ppm), multipath echo, delay, and jitter.
- **Monte Carlo analysis:** SNR-dependent detection/acceptance probabilities
  and false-alarm rates from noise-only trials, exported as CSV/JSON/PNG. In
  Phase 3, the same grid is run a second time with frequency offset + clock
  error + echo + jitter, and `p_accept` is reported separately for AWGN and
  the impaired channel.
- **Acoustic loopback (Phase 3):** `tools/loopback_test.m` feeds synthetic
  (`sim`), recorded WAV (`file`), or a real speaker-microphone loop (`live`)
  through the same `dsp_frontend -> dfa_engine` pipeline and emits JSON
  telemetry.
- **Repeated field test (Phase 5):** `loopback_test('repeat', N, 'payload',
  'random')` runs every repetition as a separate TX/RX cycle and produces a
  summary report containing `accepted_count`, `success_rate`, `status`
  (`ACCEPT`/`PARTIAL`/`REJECT`), and a `trials` array. Live repetitions reuse a
  single `audiorecorder`; each trial's RX peak amplitude is checked against
  the `min_peak` threshold and its saturation ratio against the
  `max_clip_fraction` gate. Low-level recordings are marked `REJECT` /
  `threat_level=low_level`, and over-saturated recordings are marked `REJECT`
  / `threat_level=saturated`; `MIN_PEAK=0` and `MAX_CLIP=1` disable the checks.
  `tools/analyze_pair.py` and `tools/spectrum_time.py` provide quick
  inspection of the recordings.
- **Room-noise calibration (Phase 3):** `tools/calibrate_noise.m` measures the
  noise floor, tone/floor ratio, and the p99 values of `prominence` and
  `peak_fraction` from a WAV file or microphone recording, then recommends
  `min_prominence_db`, `min_peak_fraction`, and `floor_margin_db`.
- **Headless CLI (Phase 4 + Phase 6):** `tools/cli_listen.m` feeds a WAV file
  or live microphone recording through the same `dsp_frontend -> dfa_engine`
  pipeline and writes `acoustic-dfa.telemetry/1.0` JSON telemetry to stdout.
  Normal mode emits one JSON line; `--stream`/`'stream',true` listens
  continuously with a sliding ring buffer and writes one JSONL line for every
  **unique** `seq_num` (`flush`). It also emits valid JSON on failure
  (`ok=false`). File outputs via `json_out`, `jsonl_out`, `wav_out`, and
  `report_out` are optional.
- **Pure Octave cryptography:** `lib/sha256.m`, `lib/hmac_sha256.m`, and
  `lib/auth_tag.m` implement FIPS 180-4 SHA-256 and RFC 4231 HMAC-SHA-256
  without external or closed-source libraries. The test key is intended for
  training/CI only.
- **End-to-end simulation:** Runs valid-message, unauthorized-message,
  noise-only, SNR-sweep, and impaired-channel scenarios and generates a
  spectrogram + DFA state-trace PNG.

## Repository layout

```text
acoustic-dfa-engine/
|-- config.m              # Tum parametreler, alfabe, frekanslar, DFA tablosu
|-- tx_modulator.m        # MFSK TX + AWGN + WAV yazici
|-- channel_sim.m         # Frekans/saat kaymasi, yanki, gecikme, jitter
|-- dsp_frontend.m        # Cerceveleme + Hamming + Goertzel/FFT demodulator
|-- dfa_engine.m          # DFA gecisleri, CRC-8, HMAC, anti-replay, IDS
|-- main_sim.m            # Uctan uca demo ve gorsellestirme
|-- Makefile              # test/run/loopback/listen(-stream)/verify/clean
|-- LICENSE               # MIT lisansi
|-- analysis/
|   `-- run_analysis.m    # Monte Carlo tespit/yanlis alarm analizi
|-- tools/
|   |-- loopback_test.m   # Faz 3: sim/file/live akustik loopback hatti
|   |-- calibrate_noise.m # Faz 3: oda gurultusu profili + esik onerisi
|   |-- cli_listen.m      # Faz 4/6: JSON + kayan pencere JSONL telemetri
|   |-- analyze_pair.py   # TX/RX WAV korelasyon + spektrum karsilastirmasi
|   `-- spectrum_time.py  # WAV zaman/frekans ozeti
|-- lib/
|   |-- goertzel_power.m  # Goertzel bankasi (IIR filter ile vektorize)
|   |-- frame_signal.m    # Ortusen cerceveleme
|   |-- stft_power.m      # Gorsellestirme icin STFT
|   |-- compact_sequence.m# Run-length sembol ozeti
|   |-- crc8.m            # CRC-8/ATM tasima butunlugu
|   |-- sha256.m          # Saf Octave SHA-256 (FIPS 180-4)
|   |-- hmac_sha256.m     # Saf Octave HMAC-SHA-256 (RFC 2104/4231)
|   |-- auth_tag.m        # HMAC(PSK, SEQ||PAYLOAD) -> kirpilmis MAC_TAG
|   |-- frame_encode.m    # Payload -> PREAMBLE+START+SEQ+PAYLOAD+MAC+CRC+END
|   |-- frame_config.m    # cfg.frames + ust seviye guvenlik alias cozumleyici
|   |-- frame_frames_from_symbols.m # Testler icin yapay cerceve dizisi
|   |-- is_frame_mode.m   # Cerceve modu algilama
|   |-- burst_segment.m   # idle ile ayrilan sembol kosularini ayirir
|   |-- detect_preamble.m # Kayan pencere preamble/START senkronizasyonu
|   |-- monte_carlo_ids.m # Tespit/yanlis alarm olcum fonksiyonu
|   `-- render_report.m   # Spektrogram + DFA grafigi -> PNG
|-- tests/
|   `-- run_tests.m       # Grafik uretmeyen regresyon testleri
|-- .github/workflows/
|   `-- octave-ci.yml     # GitHub Actions: test + iki profil simulasyonu
|-- docs/                 # README icin commit edilen demo gorselleri
`-- out/<profil>/         # Calisma aninda uretilir (gitignore)
```

## Quick start

Requirements:

- GNU Octave **8.4+** (tested with 9.4.0; CI uses the Ubuntu package)
- `signal` package **1.4+** (`butter`, `filtfilt`, `audiowrite`)
- `gnuplot` for headless PNG generation

Debian/Ubuntu installation:

```bash
sudo apt install octave octave-signal gnuplot
```

Verify the installation:

```bash
octave --no-gui --eval "pkg load signal; disp(pkg('list','signal'){1}.version)"
```

Run the simulation (from the repository root):

```bash
octave --no-gui --eval "main_sim"
# veya
make run
```

Ultrasonic profile (18.0-18.9 kHz):

```bash
DFA_PROFILE=ultrasonic octave --no-gui --eval "main_sim"
# veya
make ultra
```

Monte Carlo detection/false-alarm analysis:

```bash
octave --no-gui --eval "run('analysis/run_analysis.m')"
# veya
make analysis
```

Phase 3 acoustic loopback (simulation; no hardware required):

```bash
make loopback
# esdeger:
octave --no-gui --eval "addpath('tools'); loopback_test('mode','sim')"
```

Real speaker-microphone loop (microphone + speaker required):

```bash
make loopback-live
# veya daha uzun kayit / ultrasonik profil:
DFA_PROFILE=ultrasonic octave --no-gui \
  --eval "addpath('tools'); loopback_test('mode','live','duration',6)"

# 15 tekrarlı saha testi; her tekrarda rastgele 4 bayt payload.
# FALLBACK=0, canli kayit basarisiz olursa sim'e dusmesini engeller.
# MIN_PEAK dropout'u, MAX_CLIP doygun RX'i reddeder (MAX_CLIP=1 kapali).
make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 \
  MIN_PEAK=0.02 MAX_CLIP=0.05
```

Room-noise calibration:

```bash
make calib          # sentetik gurultu (CI dostu)
make calib-live     # mikrofonla 4 s gurultu kaydi + kalibrasyon
# kayitli bir WAV'dan:
octave --no-gui \
  --eval "addpath('tools'); calibrate_noise('input','out/audible/ambient_noise.wav')"
```

Phase 4 headless listener (only one JSON line on stdout):

```bash
make listen FILE=out/audible/tx_frame_sync.wav
# esdeger:
octave --no-gui \
  --eval "addpath('tools'); cli_listen('input','out/audible/tx_frame_sync.wav');"

# canli mikrofon kaydi (varsayilan 6 s; v1.6 cercevesi ~3.82 s):
make listen-live
make listen-live DURATION=6 PROFILE=ultrasonic

# Faz 6: kayan pencere / JSONL (dosya sonuna kadar; her benzersiz seq bir satir)
make listen-stream FILE=out/audible/tx_frame_sync.wav
# kesintisiz canli; Ctrl-C veya STREAM_DURATION/STREAM_MAX ile durdurulur
make listen-stream-live STREAM_DURATION=15 STREAM_MAX=3
```

Full verification (tests + both profiles):

```bash
make verify
```

Regression tests:

```bash
cd tests
octave --no-gui --eval "run_tests"
# veya kok dizinden
make test
```

Interactive Octave session:

```octave
pkg load signal
main_sim
```

## Signal design

| Parameter | Audible profile | Ultrasonic profile |
|---|---|---|
| Sampling rate `fs` | 44100 Hz | 44100 Hz |
| Symbol frequencies (S/A/B/E) | 1200 / 1500 / 1800 / 2100 Hz | 18000 / 18300 / 18600 / 18900 Hz |
| Receive band | 1050-2250 Hz | 17850-19050 Hz |
| Analysis window | 1470 samples (33.3 ms) | 1470 samples (33.3 ms) |
| Hop (shift) | 490 samples (11.1 ms, 66% overlap) | same |
| Symbol duration | 90 ms | 90 ms |
| Guard silence | 80 ms | 80 ms |
| Default SNR | 8 dB AWGN | 8 dB AWGN |
| Frequency search | ±20 Hz, 10 Hz step | same |
| Noise-floor threshold | peak / floor >= 8 dB | same |
| DFA accept sequence | `SABE` | `SABE` |

Design rationale:

- A 1470-sample window yields a bin spacing of 44100/1470 = **30 Hz**.
  Tones spaced 300 Hz apart are therefore well separated by the Hamming main
  lobe.
- The guard interval (80 ms) is kept longer than the analysis window (33.3 ms),
  so a single frame cannot contain two adjacent tones at the same time. This
  prevents spurious symbols at symbol boundaries.
- The transmitter applies a 5 ms raised-cosine ramp to each tone edge, reducing
  clicks and spectral leakage.
- AWGN is added relative to the power of the active tone samples only. SNR
  therefore remains independent of message length and silent intervals. If the
  peak limit is exceeded, the signal and noise are scaled together, preserving
  SNR.
- Even at negative SNR values such as `-8 dB`, the 90 ms Goertzel integration
  recovers the symbols (see the measurement table below).
- The Goertzel bank scans ±20 Hz around each target in 10 Hz steps. Oscillator
  mismatch and mild Doppler shift therefore do not cause symbol loss;
  `info.estimated_freq` reports the realized frequency.
- The adaptive floor excludes ±90 Hz around the target tones and uses the
  median of the remaining FFT bins in the band. When only noise is present,
  `peak / floor` remains low; no fixed absolute threshold is required.

## DFA protocol logic

The alphabet is `Sigma = {S, A, B, E}` and the silence symbol is `N`. The
state set is:

```text
Q = {q0_idle, q1_after_S, q2_after_A, q3_after_B, q_accept}
```

The only accepted sequence is `S A B E`. State diagram:

```text
                  S             A             B             E
  (q0_idle) ----------> (q1_after_S) -> (q2_after_A) -> (q3_after_B) -> ((q_accept))
      ^                       |               |               |                 |
      |                       |               |               |                 |
      +-----------------------+---------------+---------------+-----------------+
                 gecersiz sembol (delta = 0): q0'a don + alarm

  N (idle) her durumda self-loop: durum degismez.
```

Transition table (`delta: Q x Sigma -> Q`):

| State | S | A | B | E | N |
|---|---|---|---|---|---|
| `q0_idle` | `q1_after_S` | reset | reset | reset | `q0_idle` |
| `q1_after_S` | reset | `q2_after_A` | reset | reset | `q1_after_S` |
| `q2_after_A` | reset | reset | `q3_after_B` | reset | `q2_after_A` |
| `q3_after_B` | reset | reset | reset | `q_accept` | `q3_after_B` |
| `q_accept` | reset | reset | reset | reset | `q_accept` |

`reset` = return to `q0_idle` + JSON alarm record.

Additional rules:

- **Debouncing:** Consecutive frames of the same tone (`S S S ...`) count as
  one symbol. The idle `N` symbol does not clear this memory, so guard gaps
  between tones do not break the protocol.
- **Minimum dwell:** Tone runs shorter than `min_dwell_frames = 4`
  (approximately 44 ms) are discarded by the DSP front end. This removes short
  noise-induced spurious tones before they reach the DFA.
- **Terminal acceptance:** If a different symbol arrives after the `q_accept`
  state, the event is treated as a protocol violation, the machine returns to
  `q0`, and an alarm is generated.
- **CRC-8 and authentication:** In command mode, CRC-8/ATM is the fingerprint
  of the expected and observed sequence. In frame mode, CRC-8 protects the
  `SEQ_NUM || PAYLOAD || MAC_TAG` body; the receiver then compares the first
  `mac_bytes` bytes of `HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)`. A wrong key
  produces an `auth_failed` alarm and an `unauthorized` threat.
- **Anti-replay:** The `SEQ_NUM` of every accepted packet is stored in the
  receiver session. A duplicate or stale sequence number (including one
  outside `anti_replay_window`) is `REJECT`ed and raises `replay_attack`. A
  modulo-256 difference is used for the 1-byte counter; the default
  `anti_replay_window` is 64.
- **Threat classification:** `ids.threat_level` is `clear` when no channel is
  present, `authorized` for a valid protocol completed without alarms,
  `unauthorized` for an authentication/anti-replay violation or format error,
  `tampered` for CRC/transport corruption, and `suspicious` for an accepted
  packet with alarms or a partial/incomplete protocol. In the loopback repeat
  summary, capture-health failures are additionally marked `low_level` (low
  RX) or `saturated` (saturated RX), and mixed cases are marked `mixed`.
- **Determinism:** The same symbol sequence and the same `cfg` always produce
  the same state/alarm result. There is no randomness except for the timestamp;
  the AWGN seed is fixed through `cfg.tx.seed`.

## DSP chain

1. **Preprocessing:** DC removal and a fourth-order Butterworth band-pass
   filter, applied with `filtfilt` for zero-phase response.
2. **Framing:** `frame_len=1470`, `hop_len=490`; a Hamming window is applied
   to every frame.
3. **Goertzel bank:** For each target frequency,

   ```text
   s[n] = x[n] + 2*cos(w)*s[n-1] - s[n-2]
   |X(w)|^2 = s[N-1]^2 + s[N-2]^2 - 2*cos(w)*s[N-1]*s[N-2]
   ```

   The recurrence `filter(1, [1, -2cos(w), 1], X)` is executed for all frames
   at once (`lib/goertzel_power.m`). Alternatively, setting
   `cfg.rx.method = 'fft'` runs the same decision logic over FFT bins; both
   modes produce the same `SABE` result in the tests.
4. **Frequency search:** In Goertzel mode, the range
   `f_k - 20 ... f_k + 20 Hz` is scanned in 10 Hz steps for each target `f_k`,
   and the offset with the highest power is retained. No search is performed
   in FFT mode.
5. **Tone decision:** The decision combines
   `prominence_db = 10*log10(peak / mean(other_tones))`,
   `peak_fraction = peak / sum(all_tones)`, and the adaptive floor ratio
   `tonal_snr_db = 10*log10(peak / noise_floor)`. Thresholds:
   `prominence_db >= 9`, `peak_fraction >= 0.55`, `tonal_snr_db >= 8 dB`.
6. **Temporal consistency:** A 3-frame majority filter followed by a 4-frame
   minimum dwell.
7. **IDS decision:** `channel_present = true` when `tonal_frames >= 8` and
   `active_ratio >= 0.03`; the DFA report also produces the threat class.

## Channel model

`channel_sim.m` applies realistic acoustic impairments in end-to-end tests:

| Effect | `cfg.channel` field | Implementation |
|---|---|---|
| Oscillator/Doppler offset | `freq_offset_hz` | Frequency shift on the analytic signal |
| Clock mismatch | `clock_ppm` | Resampling with `interp1` |
| Multipath echo | `echo_delay_ms`, `echo_gain` | Delayed, attenuated copy |
| Propagation delay | `delay_ms` | Zero padding at the beginning |
| Random jitter | `jitter_ms`, `seed` | Deterministic uniform delay |

The channel is disabled by default (`enabled = false`). The demo scenario runs
with `+15 Hz`, `+120 ppm`, `18 ms` delay, `12 ms / 0.28` echo, and `2 ms`
jitter; the DFA still accepts `SABE`. Because AWGN is added by `tx_modulator`,
the channel model does not change SNR.

## Outputs

Each profile writes to its own directory:

```text
out/audible/                  out/ultrasonic/
|-- tx_nominal.wav            |-- tx_nominal.wav
|-- tx_unauthorized.wav       |-- tx_unauthorized.wav
|-- ambient_noise.wav         |-- ambient_noise.wav
|-- rx_channel.wav            |-- rx_channel.wav
|-- dfa_report.json           |-- dfa_report.json
|-- dfa_report_unauthorized.json
|-- dfa_report_noise.json
|-- dfa_report_channel.json
|-- simulation_report.png
|-- tx_frame.wav
|-- dfa_report_frame.json
|-- dfa_report_frame_tamper.json
|-- frame_report.png
|-- tx_frame_sync.wav
|-- dfa_report_frame_sync.json
`-- frame_sync_report.png

out/analysis/
|-- detection_analysis.csv
|-- detection_analysis_channel.csv   (Faz 3: kanal bozulmali gecis)
|-- detection_analysis.json
`-- detection_analysis.png

out/loopback/                 (Faz 3)
|-- loopback_report.json      # ozet telemetri (mod, sync, status, payload)
|-- dfa_report_loopback.json  # dfa_engine raporu
|-- noise_profile.json        # calibrate_noise olcum + oneri + SNR taramasi
|-- calibration_overrides.m   # yalnizca write_config=true ise
|-- loopback_tx.wav
|-- loopback_rx.wav
`-- loopback_live.wav         # yalnizca live modda
```

By default, `cli_listen` does not create files; it only writes JSON to stdout.
If `'json_out'`, `'jsonl_out'` (stream), `'wav_out'` (live recording), or
`'report_out'` (full `dfa_engine` report) is supplied, the corresponding paths
receive output; storing them under `out/cli/` is recommended.

Binary files under `out/` are excluded by `.gitignore` and regenerated on every
run. The images referenced by this README are committed under `docs/`.

A typical acceptance report (abridged from JSON):

```json
{
  "protocol": "ACOUSTIC-DFA/1.1",
  "engine_version": "1.6.0",
  "status": "ACCEPT",
  "accepted": true,
  "final_state": "q_accept",
  "expected_sequence": "SABE",
  "observed_sequence": "SABE",
  "expected_crc8": 134,
  "observed_crc8": 134,
  "crc8_match": true,
  "alarm_count": 0,
  "alarms": [],
  "decision_reason": "valid protocol SABE completed",
  "ids": {
    "channel_present": true,
    "protocol_status": "ACCEPT",
    "threat_level": "authorized",
    "alarm_count": 0,
    "crc8_match": true
  },
  "detection": {
    "channel_present": true,
    "active_frames": 39,
    "total_frames": 81,
    "active_ratio": 0.4815
  },
  "tonal_snr_db_mean": 20.7
}
```

A typical alarm for an unauthorized `SAE` message:

```text
frame 39 (t=0.439s): illegal symbol E in q2_after_A -> reset to q0_idle
```

## Measurement results

Audible profile, `SABE`, SNR sweep with the same noise seed:

| SNR (dB) | Tonal frames | Observed | DFA |
|---:|---:|---|---|
| 12 | 40 | `SABE` | ACCEPT |
| 8 | 39 | `SABE` | ACCEPT |
| 4 | 37 | `SABE` | ACCEPT |
| 0 | 35 | `SABE` | ACCEPT |
| -4 | 35 | `SABE` | ACCEPT |
| -8 | 33 | `SABE` | ACCEPT |

Ultrasonic profile, same scenario: `ACCEPT` at every SNR from 12 to -8 dB
(the number of tonal frames is in a similar range).

Impaired channel (`+15 Hz`, `+120 ppm`, `18 ms` delay, `12 ms / 0.28` echo,
`2 ms` jitter): `SABE` / `ACCEPT`, 42/83 tonal frames, 0 alarms.

Monte Carlo analysis (16 signal + 48 noise trials per SNR, seed 20240501):

| SNR (dB) | P(IDS detect) | P(DFA accept) | P(FA-IDS) | P(FA-DFA) |
|---:|---:|---:|---:|---:|
| 12 | 1.000 | 1.000 | 0.000 | 0.000 |
| 8 | 1.000 | 1.000 | 0.000 | 0.000 |
| 4 | 1.000 | 1.000 | 0.000 | 0.000 |
| 0 | 1.000 | 1.000 | 0.000 | 0.000 |
| -4 | 1.000 | 1.000 | 0.000 | 0.000 |
| -8 | 1.000 | 1.000 | 0.000 | 0.000 |
| -12 | 1.000 | 1.000 | 0.000 | 0.000 |
| -16 | 0.812 | 0.188 | 0.000 | 0.000 |
| -20 | 0.000 | 0.000 | 0.000 | 0.000 |

Negative tests:

- **Unauthorized `SAE`:** `REJECT`, `final_state=q0_idle`, 1 alarm,
  `threat_level=unauthorized`, CRC mismatch.
- **Noise-only 3 s ambient recording:** `0/268` tonal frames,
  `channel_present=false`, DFA `IDLE`, 0 alarms, `threat_level=clear`.
- **FFT mode:** Same `ACCEPT` result as Goertzel.
- **Ultrasonic profile:** `ACCEPT`.
- **Custom `SAE` protocol:** 4-state DFA, `ACCEPT`.
- **CRC-8 reference:** `crc8('123456789') = 244` (`0xF4`).

## Configuration

All settings are centralized in `config.m`. The most frequently changed fields
are:

| Field | Default | Description |
|---|---:|---|
| `cfg.fs` | 44100 | Sampling rate |
| `cfg.frame_len` / `hop_len` | 1470 / 490 | Analysis window and hop |
| `cfg.tx.symbol_dur` / `guard_dur` | 0.09 / 0.08 s | Tone and silence duration |
| `cfg.tx.snr_db` | 8 | AWGN SNR (including negative values) |
| `cfg.tx.seed` | 1337 | Deterministic noise seed |
| `cfg.rx.min_prominence_db` | 9 | Tone prominence threshold |
| `cfg.rx.min_peak_fraction` | 0.55 | Peak power to total power ratio |
| `cfg.rx.min_dwell_frames` | 4 | Minimum tone duration (frames) |
| `cfg.rx.adaptive_floor` | `true` | Use the spectral noise floor |
| `cfg.rx.floor_margin_db` | 8 | Minimum peak / floor ratio |
| `cfg.rx.freq_search_hz` | 20 | ± frequency search span |
| `cfg.rx.freq_search_step_hz` | 10 | Frequency search step |
| `cfg.channel.enabled` | `false` | Channel impairment model |
| `cfg.channel.freq_offset_hz` | 0 | Oscillator offset |
| `cfg.channel.clock_ppm` | 0 | Clock error |
| `cfg.analysis.signal_trials` | 16 | Signal trials per SNR |
| `cfg.analysis.noise_trials` | 48 | False-alarm trials |
| `cfg.analysis.snr_sweep` | `[12 ... -20]` | Monte Carlo SNR table |
| `cfg.analysis.channel_enabled` | `true` | Also run the Phase 3 channel pass |
| `cfg.analysis.channel_signal_trials` | 8 | Channel-pass signal trials |
| `cfg.analysis.channel_noise_trials` | 24 | Channel-pass noise trials |
| `cfg.loopback.mode` | `sim` | Default loopback mode |
| `cfg.loopback.duration_sec` | 6.0 | Live recording duration (v1.6 frame ~3.82 s) |
| `cfg.loopback.lead_max_sec` | 2.0 | Upper bound for simulated random lead delay |
| `cfg.loopback.snr_db` | 8 | Simulated AWGN SNR |
| `cfg.loopback.live_snr_db` | 40 | Live speaker TX SNR |
| `cfg.loopback.channel_enabled` | `true` | Channel impairments in sim mode |
| `cfg.loopback.recorder_warmup_sec` | 0.5 | Live recorder warm-up on first open [s] |
| `cfg.loopback.live_retry_count` | 1 | Extra attempts on transient low RX/frame error |
| `cfg.loopback.live_min_peak` | 0.02 | Loopback RX peak amplitude lower bound (0 = off) |
| `cfg.loopback.clip_level` | 0.999 | Absolute sample level considered clipped |
| `cfg.loopback.clip_warn_fraction` | 0.01 | Sample-ratio threshold for a clip warning |
| `cfg.loopback.max_clip_fraction` | 0.05 | Maximum clip ratio for acceptance (1 = off) |
| `cfg.ids.min_tonal_frames` | 8 | IDS minimum tonal frames |
| `cfg.demo.snr_sweep` | `[12 8 4 0 -4 -8]` | Demo SNR table |
| `cfg.frames.enabled` | `false` | Phase 1 payload frame mode (`config(...,'frame')`) |
| `cfg.frames.payload_bytes` | 4 | Fixed payload length (bytes) |
| `cfg.frames.data_symbols` | `0-9A-F` | 16-ary (nibble) data alphabet |
| `cfg.frames.start_symbol` / `end_symbol` | `S` / `Z` | Control tones |
| `cfg.frames.preamble_pattern` | `PQP` | Phase 2 Barker-like preamble |
| `cfg.frames.sync.enabled` | `true` | Sliding-window preamble search |
| `cfg.frames.sync.require` | `false` | Whether the preamble is mandatory (otherwise fall back to the first START) |
| `cfg.frames.sync.max_lead_sec` | 2.0 | Tolerated lead delay [s] |

Example: a different accept sequence and a more demanding noise condition:

```octave
cfg = config('audible', 'SAE');  % DFA q0 -> q1 -> q2 -> q_accept olur
cfg.tx.snr_db = 0;
cfg.plot.enabled = false;        % sadece konsol/JSON

[y, meta] = tx_modulator(cfg.protocol.sequence, cfg, 'out/test.wav');
[sym, info] = dsp_frontend('out/test.wav', cfg);
[report, trace, json] = dfa_engine(sym, cfg, info, 'out/test.json');
disp(report.status);
```

Impaired-channel example:

```octave
cfg = config();
[y, ~] = tx_modulator(cfg.protocol.sequence, cfg);
cfg.channel.enabled        = true;
cfg.channel.freq_offset_hz = 15;
cfg.channel.clock_ppm      = 120;
cfg.channel.delay_ms       = 18;
cfg.channel.echo_delay_ms  = 12;
cfg.channel.echo_gain      = 0.28;
[ych, ch] = channel_sim(y, cfg);
[sym, info] = dsp_frontend(ych, cfg);
info.channel = ch;
report = dfa_engine(sym, cfg, info);
assert(strcmp(report.status, 'ACCEPT'));
```

### Phase 1 + v1.6.0: authenticated over-the-air payload frame

The `config(..., 'frame')` call establishes a 20-tone physical layer
(`P`/`Q` preamble + `START` + 16 data symbols `0-9A-F` + `END`) and turns the
DFA into a linear `SEQ/PAYLOAD/MAC/CRC` chain. Frame layout:

```text
[PQP] + [S] + [SEQ_NUM: 2 sembol] + [PAYLOAD: 2N sembol]
      + [MAC_TAG: 2M sembol] + [CRC8: 2 sembol] + [Z]
```

- `SEQ_NUM` is 1 byte (2 nibble symbols).
- `MAC_TAG = HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)[1:cfg.frames.mac_bytes]`;
  the default `mac_bytes=2`, i.e. 4 symbols.
- `CRC8 = crc8(SEQ_NUM || PAYLOAD || MAC_TAG)`, so the header, data, and MAC
  tag all pass the transport integrity check together.
- The receiver order is **CRC-8 -> HMAC -> anti-replay**. A `CRC` failure
  raises `integrity_error`, an HMAC failure raises `auth_failed`, and a stale
  or duplicate `SEQ_NUM` raises `replay_attack`.

```octave
cfg = config('audible', '', 'frame');
cfg.tx.snr_db = 20;

payload = uint8([0xDE 0xAD 0xBE 0xEF]);   % veya '0xDEADBEEF'

% 1) Cerceveyi onceden olustur (opsiyonel; raporlama icin)
fr = frame_encode(payload, cfg, 'seq_num', 0);
disp(fr.symbol_string);   % S00DEADBEEFC7317EZ
                          % S + SEQ(00) + DEADBEEF + MAC(C731) + CRC(7E) + Z
disp(fr.mac_tag_hex);      % C731
disp(fr.crc8);             % 126 (0x7E)

% 2) Uctan uca: TX -> WAV -> DSP -> DFA
[y, meta] = tx_modulator(payload, cfg, 'out/frame.wav', 'seq_num', 0);
[sym, info] = dsp_frontend(y, cfg);
rpt = dfa_engine(sym, cfg, info);

assert(rpt.integrity_ok);                 % CRC-8 tuttu
assert(rpt.mac_match && rpt.auth_ok);     % HMAC-SHA-256 tuttu
assert(rpt.sequence_number == 0);
assert(strcmp(rpt.payload_hex, 'DEADBEEF'));
disp(rpt.ids.threat_level);               % authorized
```

A wrong key or a stale/repeated `seq_num` is rejected:

```octave
cfg_wrong = cfg;
cfg_wrong.frames.psk_hex = repmat('AA', 1, 32);   % yanlis PSK
rpt = dfa_engine(sym, cfg_wrong, struct('anti_replay_reset', true));
assert(strcmp(rpt.status, 'REJECT'));
assert(any(strncmp(rpt.alarms, 'auth_failed', 11)));

% Ayni seq_num ikinci kez -> replay_attack
rpt2 = dfa_engine(sym, cfg, []);
assert(strcmp(rpt2.status, 'REJECT'));
assert(any(strncmp(rpt2.alarms, 'replay_attack', 13)));
```

The DFA catches corruption injected at the symbol level:

```octave
tampered = fr.symbol_string;
tampered(4) = 'F';                        % ilk payload nibble'i bozuldu
frames = frame_frames_from_symbols(tampered, cfg);
rpt = dfa_engine(frames, cfg, struct('anti_replay_reset', true));
assert(strcmp(rpt.status, 'REJECT'));
assert(strcmp(rpt.ids.threat_level, 'tampered'));   % integrity_error
```

The test key (`cfg.security.psk_hex`) is intended for training/CI only and
must be changed in the field. Any one of the `cfg.psk_hex` (top-level),
`cfg.security.psk_hex`, and `cfg.frames.psk_hex` aliases can be changed;
`frame_config` resolves the modified field without overwriting the others.
`anti_replay_window` (default 64) defines the forward sequence range accepted
within the same receiver session; `info.anti_replay_reset` clears the history
for tests or isolated receivers.

In a real acoustic recording, room reverberation can fill the 80 ms guard
interval; consecutive identical nibbles (for example `EE` in `DEADBEEF`) then
appear as one long burst. `lib/burst_segment.m` splits runs that are
significantly longer than `cfg.tx.symbol_dur + cfg.tx.guard_dur` into multiple
bursts according to timing. Repeated symbols are therefore preserved without
changing the protocol; this behavior is also verified as a regression test in
`tests/run_tests.m`.

`make run` / `make ultra` produce `tx_frame.wav`, `dfa_report_frame.json`,
`dfa_report_frame_tamper.json`, and `frame_report.png` in the output directory.

### Phase 2: preamble synchronization

Phase 2 removes the assumption of a fixed starting point. A Barker-like
`P Q P` frequency preamble is prepended to every packet; the receiver searches
for this sequence with a sliding window over the burst axis. When lock is
achieved, the `START` symbol is aligned immediately after the preamble, so a
packet arriving after 0-2 s of random silence/noise is captured automatically.
`dsp_frontend` reports the lock under `info.sync`, and `dfa_engine` reports the
same telemetry under `report.sync`.

```octave
cfg = config('audible', '', 'frame');
cfg.tx.snr_db = 18;

payload = uint8([0xDE 0xAD 0xBE 0xEF]);
[y, meta] = tx_modulator(payload, cfg);
assert(strcmp(meta.symbols(1:3), cfg.frames.preamble_pattern));   % PQP

% Kaydin basina 1.3 s rastgele sessizlik/gurultu ekle
randn('seed', 42);
y_delayed = [0.01 * randn(round(1.3 * cfg.fs), 1); y];

[sym, info] = dsp_frontend(y_delayed, cfg);
rpt = dfa_engine(sym, cfg, info);

assert(info.sync.found);          % preamble kilidi alindi
assert(info.sync.start_aligned);  % START preamble'in hemen ardinda
assert(strcmp(rpt.status, 'ACCEPT'));
assert(rpt.integrity_ok);
fprintf('lock t=%.3fs, START t=%.3fs\n', ...
        info.sync.lock_time, info.sync.start_time);
```

The preamble can be made mandatory; in that case, packets without a preamble
(not synchronized) are rejected with `frame_format_error`:

```octave
cfg.frames.sync.require = true;
% preamble'siz cerceve cekirdegi -> REJECT / unauthorized
```

`make run` additionally produces `tx_frame_sync.wav`,
`dfa_report_frame_sync.json`, and `frame_sync_report.png` in the output
directory.

### Phase 3: real acoustic loopback and calibration

Phase 3 connects the same receiver pipeline to non-simulation sources. Two
tools are provided:

| Tool | Purpose | Input |
|---|---|---|
| `tools/loopback_test.m` | Packet capture + DFA validation | synthetic, WAV, or live recording |
| `tools/calibrate_noise.m` | Threshold recommendation based on room noise | synthetic, WAV, or live recording |

`loopback_test` modes:

- `sim`: Generates a packet with `tx_modulator`, applies a 0-2 s random lead
  delay and the (default) `cfg.demo.channel` impairments. CI-friendly.
- `file`: Reads the supplied WAV; resamples to `cfg.fs` if `fs` differs.
- `live`: Starts recording with `audiorecorder`, plays the TX signal through
  the speaker, and passes the recording to the receiver. If no audio device is
  available, it warns and falls back to `sim` (`'fallback', false` disables
  this behavior).
- `auto`: Selects `file` if `input` is supplied, `live` if
  `DFA_LOOPBACK_LIVE=1`, otherwise `sim`.

```octave
addpath('tools');

% Sim: 0.8 s on gecikme + kanal bozulmalari
res = loopback_test('mode', 'sim', 'lead', 0.8, 'channel', true);
assert(strcmp(res.status, 'ACCEPT'));

% Kaydedilmis bir WAV (ornek: main_sim ciktisi)
res = loopback_test('mode', 'file', 'input', 'out/audible/tx_frame_sync.wav');
assert(strcmp(res.status, 'ACCEPT'));

% Canli dongu (mikrofon + hoparlor)
res = loopback_test('mode', 'live', 'duration', 5, 'play', true);

% Tekrarlı saha testi: 15 ayri TX/RX, her tekrarda rastgele 4 bayt payload
% MIN_PEAK, canli RX tepe genligi icin alt sinirdir (0 = kontrolu kapat).
% MAX_CLIP, doygun RX icin ust sinirodur (1 = kontrolu kapat).
res = loopback_test('mode', 'live', 'duration', 6, 'repeat', 15, ...
                    'payload', 'random', 'fallback', false, ...
                    'min_peak', 0.02, 'max_clip_fraction', 0.05);
fprintf('success=%.1f%% (%d/%d), capture=%d/%d\n', ...
        100 * res.success_rate, res.accepted_count, res.repeat, ...
        res.capture_ok_count, res.repeat);
```

Each run writes the following fields to `out/loopback/loopback_report.json`:
`mode`, `status`, `accepted`, `dfa_status`, `dfa_accepted`, `capture` (`ok`,
`peak`, `rms`, `min_peak`, `max_clip_fraction`, `clip_level`, `clip_fraction`,
`clipped`, `reason`), `capture_ok`, `integrity_ok`, `sequence_number`,
`auth_ok`, `mac_match`, `mac_tag_rx`, `replay`, `payload_hex`, `sync`
(`found`, `start_aligned`, `lock_time`), `resync` (`applied`, `method`,
`skipped_symbol`, `skipped_offset`, `candidate_count`), `detection`, `lead_sec`,
`channel`, `live_attempts`, `live_failed_attempts`, `capture_initial`,
`dfa_initial`, and `paths`. A human-readable summary is printed to the console;
`'quiet', true` returns only a one-line summary.

When `repeat > 1`, the top-level report becomes a summary: `repeat`, `attempts`,
`accepted_count`, `dfa_accepted_count`, `capture_ok_count`,
`capture_fail_count`, `live_attempts`, `live_retry_count`, `resync_count`,
`auth_ok_count`, `mac_match_count`, `replay_count`, `sequence_numbers`,
`capture_peaks`, `capture_clip_fractions`, `capture_clip_max`,
`capture_clipped`, `capture_clip_fail_count`, `max_clip_fraction`, `dfa_status`,
`dfa_reasons`, `capture_reasons`, `success_rate`, `payload_mode`, `payloads`,
`trials`, and `status` (`ACCEPT` = all accepted, `PARTIAL` = some accepted,
`REJECT` = none accepted). Each trial carries its own `payload_hex`,
`sequence_number`, `status`, `dfa_status`, `dfa_accepted`, `dfa_reason`,
`dfa_alarms`, `auth_ok`, `mac_match`, `replay`, `capture`, `capture_ok`,
`sync`, `resync`, `detection`, and `paths` information. The first N-1
repetitions are written to WAV/JSON files with a `_trialNN` suffix, while the
last repetition uses the standard `loopback_*` names. If a live attempt fails
and is retried, the RX/engine files from the failed attempt are preserved with
an `_attemptNN` suffix. `file` mode does not support `repeat` or random
payloads (the payload is already fixed in the WAV file).

`min_peak` (default `cfg.loopback.live_min_peak = 0.02`) is a capture-health
threshold applied in all modes. If the RX peak amplitude is below the
threshold, the trial has `accepted=false`, `status=REJECT`, and
`threat_level=low_level`; even if the DFA resolves the weak artifact using
relative thresholds, this decision is unchanged. Use `'min_peak', 0` or `MIN_PEAK=0`
to disable the threshold. During live repetitions, `audiorecorder` is created
once and reused for all trials; the recorder is warmed up for
`cfg.loopback.recorder_warmup_sec` before the first recording. In live mode,
transient `low_rx_peak`/`empty_rx` conditions or DFA frame errors trigger a
limited number of retries controlled by `cfg.loopback.live_retry_count`
(default `1`); each attempt is subject to the same `min_peak`/clip gate, and
failed attempts are reported with `_attemptNN` artifacts. Clip failures are
excluded from retries because retrying does not correct the clip gate. `capture.clip_fraction`
shows the proportion of samples with `|RX| >= cfg.loopback.clip_level`;
`capture.clipped` becomes true when this ratio exceeds
`cfg.loopback.clip_warn_fraction`. `max_clip_fraction` (default `0.05`) is a
hard gate: if the clip ratio exceeds this value, the trial has `status=REJECT`
and `threat_level=saturated`. This check is disabled with
`'max_clip_fraction', 1` or `MAX_CLIP=1`; over-saturated recordings appear in
the console with a `SATURATION` note.

Optional Python helpers (require `numpy`) are provided under `tools/` for
quick comparison of TX/RX recordings:

```bash
python3 tools/analyze_pair.py out/loopback/loopback_tx.wav \
    out/loopback/loopback_live.wav
python3 tools/spectrum_time.py out/loopback/loopback_live_trial*.wav
```

`calibrate_noise` runs `dsp_frontend` on pure noise and measures the p99 values
of the `prominence_db`, `peak_fraction`, and `tonal_snr_db` distributions; it
then produces conservative recommendations that do not fall below the current
thresholds. Next, it scales the captured noise to a clean TX signal and runs the
pipeline at `[8 4 0 -4 -8 -12]` dB SNR:

```octave
cal = calibrate_noise('record', true, 'duration', 5);
disp(cal.recommended);            % min_prominence_db, min_peak_fraction, ...
cal = calibrate_noise('input', 'out/audible/ambient_noise.wav', ...
                      'write_config', true);   % calibration_overrides.m
```

To apply the recommendations, run the `cfg.rx.*` assignments from
`out/loopback/calibration_overrides.m` after the `config(...)` call. This file
does not modify `config.m` automatically, so regression tests are unaffected.

> **Hardware note:** `live` and `calib-live` require a real microphone/speaker
> and a working audio server (PulseAudio/ALSA). In headless CI environments,
> use `make loopback` / `make calib` instead of these targets.
> Real validation (2026-12-07): Smartlink GK60 Pro USB microphone + PCH analog
> speaker, source 150% / sink 100% with
> `loopback_test('mode','live','duration',6,'fallback',false)` →
> `ACCEPT`, payload `DEADBEEF`, CRC-8 OK; a live `cli_listen` recording also
> returned `ACCEPT` with one-line JSON under the same conditions.
>
> During 15 repeated live runs, the USB audio device reset in some trials and
> RX dropped to nearly zero; because the DFA still resolved the artifact with
> relative thresholds, the old report misleadingly showed `15/15 ACCEPT`. In
> the recordings, trial 13 had `peak=0.0106`, trial 14 had `0.0080`, and the
> final trial had `0.0091`. Replaying the same WAV files with the new
> `min_peak=0.02` check accepted `12/15`; the three low-level trials became
> `REJECT`/`low_level`. Every trial's `capture.peak` value is now compared with
> `min_peak`, and reusing the same `audiorecorder` object prevents the device
> from being reopened for every trial.
>
> After the fix, the 15-repeat live matrix (2026-12-07) produced `15/15
> ACCEPT`, `capture=15/15`, `fallback_from=''`; all 15 random payloads passed
> CRC-8. `alarm_count=12` came only from `frame_format_warning: N trailing
> burst(s) after END` warnings and did not affect the integrity/CRC result.
> However, RX was saturated in the same run at source 147% / sink 150%: every
> WAV had `peak~1.00003`, and `20.8-36.5%` of samples were `>=0.999`. After
> clip diagnostics were added, the run was repeated at the same gain: although
> it appeared as `15/15 ACCEPT`, `capture_clip_max=0.277` and all 15 trials
> were `clipped`; `alarm_count=14` was again only the trailing-burst warning.
> A `max_clip_fraction=0.05` hard gate was therefore added; replaying the last
> live WAV with the new code produced `status=REJECT`,
> `threat_level=saturated`, `clip=0.237`, and a new run at the same gain
> produced `0/15 REJECT`, `threat_level=saturated`.
>
> Clean-gain validation (2026-12-07, source/sink 60%):
> `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05`
> → `15/15 ACCEPT`, `capture=15/15`, `peak min=0.2202 max=0.2281`,
> `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, `integrity=1`, `crc8=1`.
> All 15 random payloads matched the TX sequence exactly and passed CRC-8;
> `alarm_count=2` was only the `N trailing burst(s) after END` warnings in
> T07/T15 and did not affect the integrity result. The first attempt at the
> same gain produced `12/15`: in T09, the same symbol was split in two by a
> 2-frame detection gap, which was fixed by the short-gap merging in
> `lib/burst_segment.m`, and the replay returned `ACCEPT`; the missing symbols
> in T02/T08 resolved on their own in the new clean run. The live matrix should
> therefore be evaluated through repeated runs and artifact replay, not a
> single run.
>
> Final live validation (2026-12-07, source/sink 60%):
> `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05`
> → `15/15 ACCEPT`, `capture=15/15`, `peak min=0.1127 max=0.1975`,
> `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, `integrity=1`, `crc8=1`.
> The first trial was rejected with `low_rx_peak 0.0114 < 0.0200`; it was
> retried with the same gate under `live_retry_count=1` and became `ACCEPT`
> (`live_retry=1/15`, capture retry). The other 14 trials passed on the first
> attempt. `resync_count=0`; `alarm_count=11` came only from `N trailing
> burst(s) after END` warnings and did not affect the integrity/CRC result.

### Phase 4: headless CLI and JSON telemetry

`tools/cli_listen.m` connects the receiver pipeline to autonomous agents and
monitoring infrastructure. It passes a WAV file or live microphone recording
through the `dsp_frontend -> dfa_engine` chain and writes **only one line** of
JSON to stdout. There is no human-readable summary, warning, or `disp` output.

| Option | Default | Description |
|---|---|---|
| `'mode'` | `auto` | `file`, `live`, or `auto` (`file` if input is supplied, otherwise `live`) |
| `'input'` | `''` | WAV path (`file` mode) |
| `'profile'` | `DFA_PROFILE` / `audible` | `audible` or `ultrasonic` |
| `'duration'` | `cfg.loopback.duration_sec` | Live recording duration [s] |
| `'json_out'` | `''` | Also write the same JSON line to a file |
| `'wav_out'` | `''` | Save the live recording as WAV |
| `'report_out'` | `''` | Write the full `dfa_engine` report to a JSON file |
| `'fail_on_error'` | `false` | Rethrow the error after printing the error JSON |
| `'stream'` | `false` | Sliding-window/JSONL mode (also enabled by `mode=stream`) |
| `'window_sec'` | `cfg.stream.window_sec` (5.0) | Ring-buffer window length [s] |
| `'hop_sec'` | `cfg.stream.hop_sec` (0.5) | New-window step [s] |
| `'max_packets'` | `cfg.stream.max_packets` (0) | Unique-packet limit; 0 = unlimited |
| `'jsonl_out'` | `cfg.stream.jsonl_out` (`''`) | Also write emitted JSONL lines to a file |

```bash
make listen FILE=out/audible/tx_frame_sync.wav
DFA_PROFILE=ultrasonic make listen FILE=out/ultrasonic/tx_frame_sync.wav
make listen-live DURATION=6

# Faz 6: kayan pencere + JSONL
make listen-stream FILE=out/audible/tx_frame_sync.wav
# canli, sinirsiz (Ctrl-C ile durdur); DURATION veya STREAM_MAX ile sinirlanabilir
make listen-stream-live
make listen-stream-live STREAM_DURATION=15 STREAM_MAX=3
# STREAM=1 mevcut hedeflerde de stream modunu acar
make listen FILE=out/audible/tx_frame_sync.wav STREAM=1
```

A typical successful telemetry record (one line; formatted here for
readability):

```json
{"schema":"acoustic-dfa.telemetry/1.0","engine_version":"1.6.0",
 "timestamp":"2026-12-07T20:55:00","ok":true,"mode":"file",
 "source":"out/audible/tx_frame_sync.wav","profile":"audible",
 "sample_rate_hz":44100,"input_sample_rate_hz":44100,"resampled":false,
 "duration_sec":3.82,"status":"ACCEPT","accepted":true,
 "integrity_ok":true,"crc8_match":true,"payload_hex":"DEADBEEF",
 "sequence_number":0,"sequence_hex":"0","auth_ok":true,"mac_match":true,
 "mac_tag_rx":"C731","mac_tag_computed":"C731",
 "replay":{"checked":true,"detected":false,"last_accepted_seq":0,
           "window":64,"delta":null,"reason":""},
 "threat_level":"authorized","alarm_count":0,
 "decision_reason":"valid authenticated frame: seq=0, 4-byte payload, CRC-8/HMAC OK",
 "rx_method":"goertzel",
 "detection":{"channel_present":true,"active_frames":151,
              "total_frames":250,"active_ratio":0.604,
              "min_tonal_frames":8,"min_active_ratio":0.03,
              "band_hz":[900,3000],"profile":"audible"},
 "sync":{"enabled":true,"require":false,"pattern":"PQP","found":true,
         "locked":true,"start_aligned":true,"matched_frames":41,
         "lock_frame":8,"start_frame":54,
         "lock_time_sec":0.09443,"start_time_sec":0.60554}}
```

The contract also holds for a silent room or an invalid WAV: it still emits a
single JSON line with `ok=false`, `status="ERROR"`, and the `error` and
`error_id` fields. When `live` mode fails, it does **not** fall back to a fake
simulation result. If `fail_on_error=true` is supplied, the error is rethrown
after the JSON is printed; with the default `false`, the process exits with `0`
and leaves the decision to the consumer.

```bash
# ornek: yalnizca kabul edilen paketin payload'ini al
octave --no-gui \
  --eval "addpath('tools'); cli_listen('input','out/audible/tx_frame_sync.wav');" \
  | jq -r 'select(.ok and .accepted) | .payload_hex'
```

> **Hardware note:** `make listen-live` and `make listen-stream-live` require a
> real microphone and a working audio server. In CI, use
> `make listen FILE=...` / `make listen-stream FILE=...` (file mode).

### Phase 6: sliding-window and JSONL streaming

`cli_listen(..., 'stream', true)` (or `'mode', 'stream'`) runs the receiver
pipeline over a continuous ring buffer:

- The default window is `cfg.stream.window_sec = 5.0 s` and the hop is `0.5 s`.
  Because a complete frame lasts approximately `3.82 s`, a 5 s window covers
  one packet comfortably; `hop_sec` sets how often a new window is evaluated.
- In `file` mode it listens until the end of the WAV; in `live` mode it listens
  until `duration` (`0` = unlimited) or the `max_packets` limit. Live recording
  is acquired without blocking through `audiorecorder`, and new samples are
  added to the ring buffer.
- Every accepted packet is keyed by `report.sequence_number`. The same
  `seq_num` is **not emitted twice**; anti-replay already rejects the packet
  with `replay_attack`.
- The output is one JSON line per packet, and `stdout` is `fflush`ed after each
  line. If `jsonl_out` is supplied, the same lines are also written to a file.
  On failure, an `ok=false`/`status=ERROR` line is emitted; no fake packet is
  printed.
- The `streaming` object contains `source_mode`, `window_index`, `window_sec`,
  `hop_sec`, `emitted_index`, `elapsed_sec`, and `unique_sequences`.

```bash
# Iki benzersiz paket iceren bir WAV'i JSONL olarak dinle
make listen-stream FILE=/tmp/stream_two.wav

# Ayni islevi dogrudan Octave ile:
octave --no-gui --eval "addpath('tools'); cli_listen( ...
  'input','/tmp/stream_two.wav','stream',true, ...
  'window_sec',5.0,'hop_sec',0.5,'max_packets',2, ...
  'jsonl_out','out/cli/stream.jsonl');"
```

Typical two-line output (each line is a separate JSONL record):

```json
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":10,"payload_hex":"01020304","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":1,"unique_sequences":1}}
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":11,"payload_hex":"05060708","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":2,"unique_sequences":2}}
```

To add a new symbol or frequency, update the lengths of `cfg.symbols` and
`cfg.freqs` together and widen `cfg.band` to cover the new tones. `config()`
builds the DFA states and transition table automatically from
`cfg.protocol.sequence`. In frame mode, the alphabet and DFA are derived from
the `cfg.frames` definition.

## Tests

```bash
cd tests
octave --no-gui --eval "run_tests"
```

Expected output:

```text
ALL TESTS PASSED
 nominal=ACCEPT | unauthorized=REJECT (1 alarm) | noise=IDLE
 fft=ACCEPT | ultrasonic=ACCEPT | snr=-8dB=ACCEPT
 channel=ACCEPT | custom=ACCEPT | mc_detect=1.00/1.00 | crc8=244
 frame=ACCEPT (payload=DEADBEEF, integ=1) | tampered=REJECT | format=REJECT
 auth: mac=1 auth=1 seq=0 | wrong-key=REJECT/1 | replay=REJECT/1
 stream: lines=2 seq=60/61 dedupe_lines=1 jsonl=2
 sync: capture=6/6 | lock_found=1 | preamble=PQP
 loopback: sim=ACCEPT file=ACCEPT | calib_prom=11.0 | mc_channel=[1 1]
 cli: file=ACCEPT noise=IDLE error=1 | oneline=1
```

The tests cover the configuration/DFA table, framing and Goertzel functions,
WAV round-trip, JSON parsing, unauthorized-message rejection, absence of false
positives in noise, FFT mode, the ultrasonic profile, the CRC-8 value, IDS
threat classification, channel impairments, the custom `SAE` protocol, the
Phase 1 payload frame (encoding, end-to-end CRC-8 validation, repeated
nibbles, symbol corruption -> `integrity_error`, format error, and the repeated
nibble regression when the acoustic guard interval fills), Phase 2 preamble
synchronization (`6/6` packet capture with 0-2 s random lead, no false sync,
mandatory-preamble rejection), the Phase 3 loopback pipeline (ACCEPT in sim +
file mode, JSON telemetry, calibration recommendations, Monte Carlo with the
channel pass), the Phase 4 `cli_listen` interface (one-line JSON,
ACCEPT/IDLE/error contract, `json_out`), and the Phase 6 authentication and
streaming layer (SHA-256 and HMAC reference vectors, wrong PSK ->
`auth_failed`, duplicate/stale `seq_num` -> `replay_attack`, two unique JSONL
lines from a multi-packet WAV, deduplication on a repeated `seq_num`, and
`jsonl_out` file parity).

## Monte Carlo analysis

For each SNR, `analysis/run_analysis.m` runs `cfg.analysis.signal_trials` valid
transmissions and `cfg.analysis.noise_trials` noise-only trials. The analysis
is reproducible because all runs use the same seed base. In Phase 3, when
`cfg.analysis.channel_enabled=true`, the same SNR grid is run a second time
with the `channel_sim.m` impairments (frequency offset + clock error + echo +
jitter) and a smaller trial count, measuring how much the acceptance rate drops
under the impaired channel.

Outputs:

- `out/analysis/detection_analysis.csv` — SNR, `P(detect)`, `P(accept)`,
  IDS/DFA false-alarm rates, and mean tonal frames.
- `out/analysis/detection_analysis_channel.csv` — `P(accept_channel)` values
  for the channel pass.
- `out/analysis/detection_analysis.json` — Machine-readable form; the channel
  pass is stored under the `channel_pass` key.
- `out/analysis/detection_analysis.png` — Probability-versus-SNR plot (AWGN and
  channel acceptance curves together).

Note: This is not a threshold-sweep ROC; it reports detection/acceptance
probabilities and false-alarm rates at a fixed threshold.

![Monte Carlo detection analysis](docs/detection_analysis_audible.png)

## Figures

| Audible profile | Ultrasonic profile |
|---|---|
| ![Audible](docs/simulation_report_audible.png) | ![Ultrasonic](docs/simulation_report_ultrasonic.png) |

The top panel shows the noisy time-domain signal, the middle panel shows the
target tones and the STFT spectrogram, and the bottom panel shows the DFA state
trace. A green `o` marks an acceptance transition; a red `x` marks a
reset/alarm transition.

## GitHub

Repository: <https://github.com/kurtulusutkucenik/acoustic-dfa-engine>

GitHub Actions (`.github/workflows/octave-ci.yml`) installs Octave, the
`signal` package, and gnuplot on every push/PR; it runs the regression tests
and the audible and ultrasonic end-to-end simulations, then uploads the `out/`
artifacts.

After every change:

```bash
make verify
git add -A
git commit -m "feat: ..."
git push
```

## References

- G. Goertzel, "An Algorithm for the Evaluation of Finite Trigonometric
  Series," *American Mathematical Monthly*, 1958.
- ITU-T I.432.1, CRC-8/ATM (polynomial 0x07) reference.
- J. E. Hopcroft, R. Motwani, J. D. Ullman, *Introduction to Automata
  Theory, Languages, and Computation*.
- GNU Octave Manual: Graphics Toolkits, Signal Processing.

## Contributing and license

This project is released under the **MIT License**; see the [`LICENSE`](LICENSE)
file for details. This software is a reference implementation for education and
defense purposes; before use, review your organization's Ethics Board /
information security policies and applicable local law. You can open an issue
or pull request to contribute.

