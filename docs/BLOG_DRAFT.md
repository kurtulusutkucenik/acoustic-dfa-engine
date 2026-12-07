# Validating Acoustic Covert Channels in Air-Gapped Systems with a DFA

> **Article draft — acoustic-dfa-engine v1.6.0**
>
> This article describes an open-source project that models the acoustic
> channel between a speaker and a microphone in a research laboratory and
> performs protocol validation on the receiver side with a deterministic
> finite automaton (DFA). The work was conducted only on our own devices and
> in authorized laboratory and educational environments. Carrying covert data
> over third-party systems or injecting unauthorized signals is neither legal
> nor ethical.

An air gap means that a system is physically isolated; it does not mean that
the system neither emits nor senses signals. A speaker, a microphone, a fan, a
power supply, or even a vibrating desk can be part of an acoustic channel. The
question the defense side must ask is: **If an intentional acoustic data
transfer is present, how can we make it visible, measurable, and classifiable?**

`acoustic-dfa-engine` approaches this question with an end-to-end laboratory
pipeline: an MFSK-based transmitter, a realistic acoustic channel model, a
Goertzel/FFT DSP front end, a DFA protocol engine, CRC-8 + HMAC-SHA-256
validation, an anti-replay window, and JSON/JSONL telemetry. The project runs
on GNU Octave 8.4+ and does not use external or closed-source cryptography or
DSP libraries.

## System at a glance

The signal path consists of four main layers:

```text
tx_modulator
    │  MFSK sembolleri + preamble + AWGN + WAV
    ▼
akustik kanal / kayıt
    │  frekans kayması, saat hatası, yankı, gecikme, jitter
    ▼
dsp_frontend
    │  bant geçiren filtre → çerçeveleme → Goertzel/FFT → ton kararı
    ▼
dfa_engine
    │  CRC-8 → HMAC → anti-replay → DFA geçişleri → IDS
    ▼
JSON raporu / PNG / JSONL stream
```

The core idea is that the receiver does not merely ask, “Is a signal present?”
It extracts **which frequency symbols are carried in which order**, validates
that sequence as a protocol with a finite automaton, and then checks transport
integrity and source identity. This makes it possible to distinguish “noise,”
“random tones,” “wrong protocol,” and an “unauthorized but apparently valid
packet.”

## Physical layer: two profiles, one DSP pipeline

The same protocol runs with two different frequency plans:

| Parameter | Audible profile | Ultrasonic profile |
|---|---|---|
| Symbol frequencies (S/A/B/E) | 1.20 / 1.50 / 1.80 / 2.10 kHz | 18.00 / 18.30 / 18.60 / 18.90 kHz |
| Sampling | 44.1 kHz | 44.1 kHz |
| Symbol duration | 90 ms | 90 ms |
| Guard silence | 80 ms | 80 ms |
| Analysis window | 1470 samples / 33.3 ms | 1470 samples / 33.3 ms |
| Hop | 490 samples / 11.1 ms | 490 samples / 11.1 ms |
| Default SNR | 8 dB AWGN | 8 dB AWGN |

The 1470-sample window provides 30 Hz bin spacing at 44.1 kHz. Tones spaced
300 Hz apart are comfortably separated by the Hamming main lobe. Keeping the
guard interval longer than the analysis window prevents a frame from observing
two adjacent tones during symbol transitions. A 5 ms raised-cosine ramp is
applied to each tone edge, reducing clicks and spectral leakage.

On the receiver side, the Goertzel bank scans ±20 Hz around each target
frequency in 10 Hz steps. This tolerates oscillator mismatch and slight Doppler
shift. Alternatively, the same decision logic can run over FFT bins with
`cfg.rx.method = 'fft'`. Tone decisions do not rely on an absolute threshold
alone; they combine `prominence_db`, `peak_fraction`, and `tonal_snr_db`, which
is based on an adaptive noise floor.

## DFA: the difference between “a signal exists” and “the protocol is correct”

The DFA alphabet is `{S, A, B, E}`, and the silence symbol is `N`. The only
accepted sequence is `S A B E`. The state set is:

```text
Q = {q0_idle, q1_after_S, q2_after_A, q3_after_B, q_accept}
```

```text
              S             A             B             E
(q0_idle) ---------> (q1_after_S) -> (q2_after_A) -> (q3_after_B) -> ((q_accept))
    ^                       |               |               |                 |
    +-----------------------+---------------+---------------+-----------------+
                geçersiz sembol: q0'a dön + alarm
```

What distinguishes the DFA from a standalone classifier is that it models
**transitions over time**. Consecutive identical tones are debounced; the `N`
symbol does not clear this memory, so guard gaps between tones do not break the
protocol. Short tone runs below `min_dwell_frames = 4` are discarded by the DSP
side. If a different symbol arrives after `q_accept`, the event is treated as a
protocol violation and an alarm is raised. The result is deterministic: the
same symbol sequence and the same `cfg` always produce the same state/alarm
output, apart from the timestamp.

## v1.6.0: integrity, authentication, and anti-replay

In the early versions, CRC-8 was only a fingerprint of the observed sequence.
With v1.6.0, the frame became a real transport unit:

```text
[PQP] + [S] + [SEQ_NUM: 2 sembol] + [PAYLOAD: 2N sembol]
      + [MAC_TAG: 2M sembol] + [CRC8: 2 sembol] + [Z]
```

- `SEQ_NUM` is 1 byte and is carried by 2 nibble symbols.
- `MAC_TAG` is the first `cfg.frames.mac_bytes` bytes of
  `HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)`. The default is 2 bytes, i.e. 4
  symbols.
- `CRC8` is computed over the `SEQ_NUM || PAYLOAD || MAC_TAG` body.
- The receiver order is **CRC-8 → HMAC → anti-replay**. A CRC failure raises
  `integrity_error`, an HMAC failure raises `auth_failed`, and a duplicate or
  stale `SEQ_NUM` raises `replay_attack`.

The MAC here is truncated; a 16-bit tag is sufficient for this training and
observation prototype to expose wrong keys and symbol corruption, but it is not
a production-grade authentication mechanism. A real system requires a longer
MAC, key management, and persistent storage of the replay window.

On the anti-replay side, every accepted `SEQ_NUM` is stored in the receiver
session. A modulo-256 forward difference is used for the 1-byte counter; the
default `anti_replay_window = 64`. A duplicate sequence number, or a stale one
outside the window, is rejected. Replaying the same valid packet is therefore
classified as `replay_attack`.

Threat classification expanded alongside these layers: `clear`, `authorized`,
`unauthorized`, `suspicious`, and `tampered`. The loopback side also includes
capture-health checks for low-level recordings (`low_level`) and saturated
recordings (`saturated`, `mixed`).

## Figure 1: audible spectrogram and DFA transition

![Audible acoustic channel: time signal, spectrogram, and DFA state trace](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/audible-spectrogram-dfa.png)

*Figure 1 — Audible profile (S/A/B/E = 1.20/1.50/1.80/2.10 kHz). The top panel
shows the noisy time-domain signal, the middle panel shows the STFT spectrogram
and target tones, and the bottom panel shows the DFA state trace. A green `o`
marks the transition to `q_accept`; the report shows `status=ACCEPT`,
`observed=SABE`, `alarms=0`.*

The figure also summarizes why the project is more than a spectrogram tool:
the middle panel clearly shows four distinct tone blocks, while the bottom
panel shows their order advancing as `q0 → q1 → q2 → q3 → q_accept`. Even if
individual tones are visible in the noise, the DFA does not accept symbols that
violate the sequence and duration rules.

## Figure 2: ultrasonic simulation report

![Ultrasonic acoustic channel: time signal, spectrogram, and DFA state trace](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/ultrasonic-simulation-report.png)

*Figure 2 — Ultrasonic counterpart of the same protocol (S/A/B/E =
18.00/18.30/18.60/18.90 kHz). The vertical axis of the spectrogram is zoomed to
approximately 17.5–19.5 kHz; the DFA trace again completes the `SABE` sequence
with `ACCEPT`.*

The ultrasonic profile demonstrates that the same DSP and DFA pipeline can be
reused by changing the frequency plan. For a detector, this means that a single
algorithm family can be adapted to different bands. On real hardware, however,
the microphone and speaker frequency response in the ultrasonic band, the room
reverberation time, and the sampling chain must be validated separately;
simulation is not a substitute for that validation.

## Monte Carlo: not a threshold, but a probability distribution

A single `ACCEPT` result does not prove that a detector is reliable. In this
project, `analysis/run_analysis.m` runs many valid transmissions and noise-only
trials at each SNR point. The experiment is reproducible because all runs use
the same seed base. Starting with Phase 3, the same SNR grid is also run
through a second channel pass that includes frequency offset, clock error,
echo, delay, and jitter.

![Monte Carlo IDS/DFA detection and acceptance probabilities](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/monte-carlo-detection.png)

*Figure 3 — IDS/DFA Monte Carlo analysis for the audible profile. The blue line
shows detection probability under AWGN, green squares show DFA acceptance under
AWGN, purple diamonds show acceptance under the impaired channel, and red `x`
markers show false-alarm rates from noise-only trials.*

Summary of the current run (16 signal + 48 noise trials per SNR; channel pass 8
signal + 24 noise trials; seed `20240501`):

| SNR (dB) | P(detect) | P(accept, AWGN) | P(accept, channel) | P(FA-IDS) | P(FA-DFA) |
|---:|---:|---:|---:|---:|---:|
| 12 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 8 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 4 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 0 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| -4 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| -8 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| -12 | 1.000 | 1.000 | 0.875 | 0.000 | 0.000 |
| -16 | 0.812 | 0.188 | 0.250 | 0.000 | 0.000 |
| -20 | 0.000 | 0.000 | 0.000 | 0.000 | 0.000 |

This table separates two different definitions of success: **IDS detection**
(“there is tonal structure in the environment”) and **DFA acceptance** (“this
tonal structure completes the expected protocol”) are not the same thing. At
-16 dB, the IDS still sees the signal 81% of the time, but DFA acceptance falls
to the 18–25% range. This distinction matters for reducing alarm fatigue on the
defense side: rather than treating every tonal activity as a “protocol
violation,” the evidence level should be reported separately.

The zero false-alarm columns are not an unlimited security claim; they mean
only that no noise-induced IDS/DFA acceptance was observed with these trial
counts. Measuring smaller false-alarm rates requires more trials and broader
testing across rooms, microphones, and noise profiles.

## Continuous listening: ring buffer and JSONL

In a laboratory prototype, analyzing a single WAV file is not enough; the
receiver must stream incoming packets without missing or duplicating them, and
in a machine-readable form. v1.6.0 adds a sliding ring-buffer mode to
`tools/cli_listen.m`:

- Windows advance with `window_sec = 5.0` and `hop_sec = 0.5` defaults.
- A complete JSONL line is written for every accepted, previously unseen
  `seq_num`; the same sequence number is not emitted again.
- `jsonl_out` can also route the output to a file; stdout lines are streamed
  without buffering.
- Live mode uses `audiorecorder`; file mode can be tested in CI.

```bash
make listen-stream FILE=out/audible/tx_frame_sync.wav
make listen-stream-live STREAM_DURATION=15 STREAM_MAX=3
```

A typical stream:

```json
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":10,"payload_hex":"01020304","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":1,"unique_sequences":1}}
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":11,"payload_hex":"05060708","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":2,"unique_sequences":2}}
```

This contract makes it easy to connect the engine to a SIEM, SOAR, or
monitoring dashboard: every line can be parsed independently, and the `status`,
`threat_level`, `auth_ok`, `mac_match`, `sequence_number`, and `replay` fields
can be used directly in alarm correlation.

## What does it do for defense?

This project is not a “covert-channel product”; it is a laboratory for making
an acoustic channel **visible and measurable**. Reporting the layers separately
helps answer these questions:

1. **Is there tonal activity in the environment?** The IDS side produces
   `channel_present`, `active_ratio`, `tonal_snr_db_mean`, and an alarm count.
2. **Does the activity form a protocol?** The DFA looks for an expected
   sequence such as `SABE` and the associated duration rules; it marks partial
   or out-of-order sequences as `suspicious` or `unauthorized`.
3. **Was the packet corrupted in transit?** CRC-8 reports `integrity_error`.
4. **Does the packet really come from an authorized source?** HMAC reports
   `auth_failed`.
5. **Is a previously seen packet being replayed?** The anti-replay window
   produces `replay_attack`.

This separation is more useful than a single “alarm” metric, especially in
noisy environments. For example, it is possible to raise an IDS alarm on tonal
structure alone, but it should not be treated as a valid command unless DFA
acceptance occurs. Likewise, a `SABE` sequence that fails HMAC may be an
attempt to imitate the shape of the protocol.

## Limitations and production notes

This work is deliberately a prototype:

- **Truncated MAC:** The default `MAC_TAG` is 2 bytes. Although sufficient for
  training and regression tests, production requires longer tags, secure key
  storage, and key rotation.
- **CRC-8 is not cryptographic:** It detects transport errors only; the
  authentication claim belongs to the HMAC layer.
- **Anti-replay is session-based:** A 1-byte counter and a 64-packet window are
  meaningful at laboratory scale. Long-term deployment requires persistent
  counter state, device identity, and a synchronization policy.
- **Simulation is not a substitute for a real room:** Effects such as echo,
  furniture, fans, HVAC, and microphone automatic gain control must be
  validated through field testing.
- **Trial counts are limited:** The zero false alarms in the Monte Carlo table
  do not imply that the rate will remain zero in a larger sample.
- **Ethical boundary:** The tool must be used only on authorized systems, in
  your own laboratory environment, and for defense/measurement purposes.

## Reproduction

The project runs with GNU Octave 8.4+ and the `octave-signal` package. Basic
commands:

```bash
# Bağımlılıklar (Debian/Ubuntu)
sudo apt install octave octave-signal gnuplot

# Tüm regresyon testleri
make test

# Testler + duyulabilir/ultrasonik uçtan uca simülasyon
make verify

# Duyulabilir ve ultrasonik raporlar
make run
make ultra

# Monte Carlo analizi (PNG/CSV/JSON)
make analysis

# Tek WAV ve sürekli JSONL dinleme
make listen FILE=out/audible/tx_frame_sync.wav
make listen-stream FILE=out/audible/tx_frame_sync.wav
```

`make verify` returned `ALL TESTS PASSED` and `EXIT:0` in the last run; both
profiles also produced `ACCEPT`. The test summary additionally shows the
authentication, wrong-key, replay, and streaming-deduplication lines:

```text
auth: mac=1 auth=1 seq=0 | wrong-key=REJECT/1 | replay=REJECT/1
stream: lines=2 seq=60/61 dedupe_lines=1 jsonl=2
```

## Conclusion

`acoustic-dfa-engine` is a small but end-to-end laboratory that models an
acoustic covert channel not only at the “signal present / absent” level, but
jointly across the physical layer, protocol transitions, transport integrity,
source identity, and replay attacks. The DFA ties tones in noise to a
meaningful protocol sequence, while CRC-8, HMAC-SHA-256, and the anti-replay
window make the difference between “apparently valid” and “actually
authorized” visible.

The next step is to validate this pipeline in different rooms and with
different microphone/speaker hardware at larger sample sizes, and to add
stronger key management and persistent replay state alongside the truncated
MAC.

## References

- Repository: <https://github.com/kurtulusutkucenik/acoustic-dfa-engine>
- Roadmap: [`PLAN.md`](../PLAN.md)
- Frame and security details: [`README.md`](../README.md)
- DFA engine: [`dfa_engine.m`](../dfa_engine.m)
- Monte Carlo analysis: [`analysis/run_analysis.m`](../analysis/run_analysis.m)
- Streaming CLI: [`tools/cli_listen.m`](../tools/cli_listen.m)
- FIPS 180-4 SHA-256 and RFC 4231 HMAC references: `lib/sha256.m`,
  `lib/hmac_sha256.m`
