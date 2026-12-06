# Acoustic DFA Engine

GNU Octave 8.4+ ile gelistirilmis, hava bosluklu (air-gapped) sistemlerde
akustik gizli kanal benzetimi ve bu kanalin deterministik sonlu otomata
(DFA) ile protokol dogrulamasini birlestiren moduler bir egitim/arastirma
projesi.

> **Etik ve yasal not:** Bu yazilim yalnizca kendi cihazlarinizda, yetkili
> laboratuvar ve egitim ortamlarinda akustik kanal analizi ve sizinti
> tespiti icin kullanilmalidir. Ucuncu sahislara ait sistemlerde gizli veri
> tasima veya izinsiz sinyal enjeksiyonu yasal ve etik degildir.

![Audible simulation report](docs/simulation_report_audible.png)

[![octave-ci](https://github.com/kurtulusutkucenik/acoustic-dfa-engine/actions/workflows/octave-ci.yml/badge.svg)](https://github.com/kurtulusutkucenik/acoustic-dfa-engine/actions/workflows/octave-ci.yml)

> Yol haritası ve faz takibi: [`PLAN.md`](PLAN.md)

## Ne yapar?

- **MFSK verici:** `S`, `A`, `B`, `E` sembollerini 300 Hz aralikli
  pencerelenmis sinus tonlarina cevirir, guard silence ekler ve istege bagli
  AWGN ile `.wav` uretir.
- **Goertzel DSP on ucu:** Sinyali ortusen cercevelere boler, Hamming
  penceresi uygular, hedef frekanslarda Goertzel gucunu hesaplar ve osilator
  kaymasina karsi +/-20 Hz arar.
- **Uyarlanabilir tespit:** Hedef tonlarin disindaki bant binlerinden
  gurultu tabani tahmin edilir; sabit mutlak esik yerine ortam gurultusune
  gore ton karari verilir.
- **DFA protokol motoru:** `q0 -> q1 -> q2 -> q3 -> q_accept` gecislerini
  isletir; gecersiz sembolde `q0`'a doner, ardisik tekrarlari debounce eder
  ve JSON durum/alarm raporu uretir.
- **Butunluk ve tehdit sinifi:** CRC-8 mesaj parmak izi, `clear /
  authorized / unauthorized / suspicious` IDS siniflandirmasi ve JSON alarm
  kaydi.
- **Over-the-air payload cercevesi (Faz 1):** `config(..., 'frame')` ile
  16-ary (nibble) MFSK veri alfabesi ve
  `[START] + PAYLOAD + CRC8 + [END]` cercevesi. CRC-8 hava boslugundan
  tasinan gercek veri uzerinden hesaplanir; alicida yeniden hesaplanip
  karsilastirilir, uyusmazlikta `integrity_error` alarmi uretilir.
- **Preamble senkronizasyonu (Faz 2):** her paketin basina Barker-benzeri
  `P Q P` frekans preamble'i eklenir. Alici, burst dizisi uzerinde kayan
  pencere ile preamble'i arar; kilit aldiginda START'i hizalar. Boylece
  0-2 s rastgele sessizlik/gurultu sonrasinda gelen paket otomatik yakalanir
  (`info.sync`, `report.sync`).
- **Kanal modeli:** frekans kaymasi, saat hatasi (ppm), cok yollu yanki,
  gecikme ve jitter ile gercekci bozulma testi.
- **Monte Carlo analizi:** SNR'a bagli tespit/kabul olasiliklari ve
  yalnizca gurultu denemelerinde yanlis alarm oranlari; CSV/JSON/PNG.
- **Uctan uca simulasyon:** Gecerli mesaj, yetkisiz mesaj, yalnizca gurultu,
  SNR supurme ve bozuk kanal senaryolarini calistirir; spektrogram + DFA
  durum izi PNG uretir.

## Klasor yapisi

```text
acoustic-dfa-engine/
|-- config.m              # Tum parametreler, alfabe, frekanslar, DFA tablosu
|-- tx_modulator.m        # MFSK TX + AWGN + WAV yazici
|-- channel_sim.m         # Frekans/saat kaymasi, yanki, gecikme, jitter
|-- dsp_frontend.m        # Cerceveleme + Hamming + Goertzel/FFT demodulator
|-- dfa_engine.m          # DFA gecisleri, debounce, CRC-8, IDS, JSON raporu
|-- main_sim.m            # Uctan uca demo ve gorsellestirme
|-- Makefile              # test/run/ultra/analysis/verify/clean
|-- LICENSE               # MIT lisansi
|-- analysis/
|   `-- run_analysis.m    # Monte Carlo tespit/yanlis alarm analizi
|-- lib/
|   |-- goertzel_power.m  # Goertzel bankasi (IIR filter ile vektorize)
|   |-- frame_signal.m    # Ortusen cerceveleme
|   |-- stft_power.m      # Gorsellestirme icin STFT
|   |-- compact_sequence.m# Run-length sembol ozeti
|   |-- crc8.m            # CRC-8/ATM mesaj parmak izi
|   |-- frame_encode.m    # Payload -> PREAMBLE+START+PAYLOAD+CRC8+END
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

## Hizli baslangic

Gereksinimler:

- GNU Octave **8.4+** (bu proje 9.4.0 ile test edildi; CI Ubuntu paketini kullanir)
- `signal` paketi **1.4+** (`butter`, `filtfilt`, `audiowrite`)
- Basliksiz PNG uretimi icin `gnuplot`

Debian/Ubuntu kurulumu:

```bash
sudo apt install octave octave-signal gnuplot
```

Kontrol:

```bash
octave --no-gui --eval "pkg load signal; disp(pkg('list','signal'){1}.version)"
```

Simulasyonu calistirma (proje kokunde):

```bash
octave --no-gui --eval "main_sim"
# veya
make run
```

Ultrasonik profil (18.0-18.9 kHz):

```bash
DFA_PROFILE=ultrasonic octave --no-gui --eval "main_sim"
# veya
make ultra
```

Monte Carlo tespit/yanlis alarm analizi:

```bash
octave --no-gui --eval "run('analysis/run_analysis.m')"
# veya
make analysis
```

Tum dogrulama (testler + iki profil):

```bash
make verify
```

Regresyon testleri:

```bash
cd tests
octave --no-gui --eval "run_tests"
# veya kok dizinden
make test
```

Etkilesimli Octave oturumunda:

```octave
pkg load signal
main_sim
```

## Sinyal tasarimi

| Parametre | Duyulabilir profil | Ultrasonik profil |
|---|---|---|
| Ornekleme `fs` | 44100 Hz | 44100 Hz |
| Sembol frekanslari (S/A/B/E) | 1200 / 1500 / 1800 / 2100 Hz | 18000 / 18300 / 18600 / 18900 Hz |
| Alis bandi | 1050-2250 Hz | 17850-19050 Hz |
| Analiz penceresi | 1470 ornek (33.3 ms) | 1470 ornek (33.3 ms) |
| Hop (kayma) | 490 ornek (11.1 ms, %66 ortusme) | ayni |
| Sembol suresi | 90 ms | 90 ms |
| Guard silence | 80 ms | 80 ms |
| Varsayilan SNR | 8 dB AWGN | 8 dB AWGN |
| Frekans arama | +/-20 Hz, 10 Hz adim | ayni |
| Gurultu tabani esigi | tepe / taban >= 8 dB | ayni |
| DFA kabul dizisi | `SABE` | `SABE` |

Tasarim gerekceleri:

- 1470 ornek, 44100/1470 = **30 Hz** bin araligi verir. 300 Hz aralikli
  tonlar Hamming ana lobundan rahatca ayrilir.
- Guard suresi (80 ms) analiz penceresinden (33.3 ms) buyuk tutulur; boylece
  bir cerceve ayni anda iki komsu tonu kapsamaz. Bu, sembol gecislerinde
  yalanci sembol uretimini engeller.
- Verici her tonun kenarina 5 ms raised-cosine rampa uygular; klik ve
  spektral sizinti azalir.
- AWGN, yalnizca aktif ton orneklerinin gucune gore eklenir. Boylece SNR,
  mesaj uzunlugundan ve sessizliklerden bagimsiz kalir. Tepe siniri asilirsa
  sinyal ve gurultu birlikte olceklenir; SNR korunur.
- `-8 dB` gibi negatif SNR degerlerinde bile 90 ms'lik Goertzel entegrasyonu
  sembolleri kurtarir (asagidaki olcum tablosu).
- Goertzel bankasi her hedefin +/-20 Hz cevresinde 10 Hz adimla taranir.
  Boylece osilator uyusmazligi ve hafif Doppler kaymasi sembol kaybina yol
  acmaz; `info.estimated_freq` gerceklesen frekansi raporlar.
- Uyarlanabilir taban, hedef tonlarin +/-90 Hz cevresini disarida birakip
  bant icindeki diger FFT binlerinin medyanini kullanir. Yalnizca gurultu
  varken `peak / floor` dusuk kalir; sabit bir mutlak esik gerekmez.

## DFA protokol mantigi

Alfabe `Sigma = {S, A, B, E}` ve sessizlik sembolu `N`'dir. Durum kumesi:

```text
Q = {q0_idle, q1_after_S, q2_after_A, q3_after_B, q_accept}
```

Kabul edilen tek dizisi `S A B E`'dir. Durum diyagrami:

```text
                  S             A             B             E
  (q0_idle) ----------> (q1_after_S) -> (q2_after_A) -> (q3_after_B) -> ((q_accept))
      ^                       |               |               |                 |
      |                       |               |               |                 |
      +-----------------------+---------------+---------------+-----------------+
                 gecersiz sembol (delta = 0): q0'a don + alarm

  N (idle) her durumda self-loop: durum degismez.
```

Gecis tablosu (`delta: Q x Sigma -> Q`):

| Durum | S | A | B | E | N |
|---|---|---|---|---|---|
| `q0_idle` | `q1_after_S` | reset | reset | reset | `q0_idle` |
| `q1_after_S` | reset | `q2_after_A` | reset | reset | `q1_after_S` |
| `q2_after_A` | reset | reset | `q3_after_B` | reset | `q2_after_A` |
| `q3_after_B` | reset | reset | reset | `q_accept` | `q3_after_B` |
| `q_accept` | reset | reset | reset | reset | `q_accept` |

`reset` = `q0_idle` durumuna donus + JSON alarm kaydi.

Ek kurallar:

- **Debouncing:** Ayni tonun ardisik cerceveleri (`S S S ...`) tek sembol
  sayilir. Idle `N` sembolu bu hafizayi silmez; boylece ton ile ton arasindaki
  guard bosluklari protokolu bozmaz.
- **Minimum dwell:** DSP on ucunda `min_dwell_frames = 4` (yaklasik 44 ms)
  altindaki ton kosulari elenir. Bu, gurultuden kaynaklanan kisa yalanci
  tonlari DFA'ya ulasmadan temizler.
- **Terminal kabul:** `q_accept` durumundan sonra farkli bir sembol gelirse
  protokol ihlali sayilir, `q0`'a donulur ve alarm uretilir.
- **CRC-8 parmak izi:** Beklenen ve gozlenen dizinin CRC-8/ATM degeri rapora
  yazilir. Bu kriptografik bir dogrulama degil, mesaj butunlugu/denetim
  karsilastirmasi icin bir parmak izidir.
- **Tehdit siniflandirmasi:** `ids.threat_level`; kanal yoksa `clear`, alarmsiz
  tamamlanan gecerli protokol `authorized`, ihlal alarmi `unauthorized`,
  alarmli kabul veya yarim/eksik protokol `suspicious` olur.
- **Deterministiklik:** Ayni sembol dizisi ve ayni `cfg` her zaman ayni
  durum/alarm sonucunu verir. Zaman damgasi disinda rastgelelik yoktur;
  AWGN tohumu `cfg.tx.seed` ile sabittir.

## DSP zinciri

1. **On isleme:** DC kaldirma, Butterworth (4. derece) bant geciren filtre;
   `filtfilt` ile sifir fazli uygulama.
2. **Cerceveleme:** `frame_len=1470`, `hop_len=490`; her cerceveye Hamming
   penceresi.
3. **Goertzel bankasi:** Her hedef frekans icin

   ```text
   s[n] = x[n] + 2*cos(w)*s[n-1] - s[n-2]
   |X(w)|^2 = s[N-1]^2 + s[N-2]^2 - 2*cos(w)*s[N-1]*s[N-2]
   ```

   Yineleme `filter(1, [1, -2cos(w), 1], X)` ile tum cerceveler icin ayni
   anda calistirilir (`lib/goertzel_power.m`). Alternatif olarak
   `cfg.rx.method = 'fft'` ile ayni karar mantigi FFT binleri uzerinden
   calistirilabilir; iki mod da testlerde ayni `SABE` sonucunu verir.
4. **Frekans arama:** Goertzel modunda her hedef `f_k` icin
   `f_k - 20 ... f_k + 20 Hz` araligi 10 Hz adimla taranir; en yuksek gucu
   veren ofset saklanir. FFT modunda arama yapilmaz.
5. **Ton karari:** `prominence_db = 10*log10(peak / mean(other_tones))`,
   `peak_fraction = peak / sum(all_tones)` ve uyarlanabilir taban orani
   `tonal_snr_db = 10*log10(peak / noise_floor)` birlikte kullanilir.
   Esikler: `prominence_db >= 9`, `peak_fraction >= 0.55`,
   `tonal_snr_db >= 8 dB`.
6. **Zamansal tutarlilik:** 3 cercevelik majority filtresi + 4 cercevelik
   minimum dwell.
7. **IDS karari:** `tonal_frames >= 8` ve `active_ratio >= 0.03` ise
   `channel_present = true`; DFA raporu ayni zamanda tehdit sinifi uretir.

## Kanal modeli

`channel_sim.m`, uctan uca testlerde gercekci akustik bozulmalari uygular:

| Etki | `cfg.channel` alani | Uygulama |
|---|---|---|
| Osilator/Doppler kaymasi | `freq_offset_hz` | Analitik sinyal uzerinde frekans kaydirma |
| Saat uyusmazligi | `clock_ppm` | `interp1` ile yeniden ornekleme |
| Cok yollu yanki | `echo_delay_ms`, `echo_gain` | Gecikmeli, zayiflatilmis kopya |
| Yayilim gecikmesi | `delay_ms` | Basa sifir ekleme |
| Rastgele jitter | `jitter_ms`, `seed` | Deterministik uniform gecikme |

Varsayilan olarak kanal kapalidir (`enabled = false`). Demo senaryosu
`+15 Hz`, `+120 ppm`, `18 ms` gecikme, `12 ms / 0.28` yanki ve `2 ms` jitter
ile calisir; DFA yine `SABE` kabul eder. AWGN `tx_modulator` tarafindan
eklendigi icin kanal modeli SNR'i degistirmez.

## Ciktilar

Her profil kendi klasorune yazar:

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
|-- detection_analysis.json
`-- detection_analysis.png
```

`out/` altindaki ikili dosyalar `.gitignore` ile haric tutulur; her calistirmada
yeniden uretilir. README'deki gorseller `docs/` altinda commit edilmistir.

Tipik bir kabul raporu (JSON'dan kisaltilmis):

```json
{
  "protocol": "ACOUSTIC-DFA/1.1",
  "engine_version": "1.3.0",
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

Yetkisiz `SAE` mesaji icin tipik alarm:

```text
frame 39 (t=0.439s): illegal symbol E in q2_after_A -> reset to q0_idle
```

## Olcum sonuclari

Duyulabilir profil, `SABE`, ayni gurultu tohumu ile SNR supurmesi:

| SNR (dB) | Tonlu cerceve | Gozlenen | DFA |
|---:|---:|---|---|
| 12 | 40 | `SABE` | ACCEPT |
| 8 | 39 | `SABE` | ACCEPT |
| 4 | 37 | `SABE` | ACCEPT |
| 0 | 35 | `SABE` | ACCEPT |
| -4 | 35 | `SABE` | ACCEPT |
| -8 | 33 | `SABE` | ACCEPT |

Ultrasonik profil, ayni senaryo: 12..-8 dB araliginda tum SNR degerlerinde
`ACCEPT` (tonlu cerceve sayisi benzer aralikta).

Bozuk kanal (`+15 Hz`, `+120 ppm`, `18 ms` gecikme, `12 ms / 0.28` yanki,
`2 ms` jitter): `SABE` / `ACCEPT`, 42/83 tonlu cerceve, 0 alarm.

Monte Carlo analizi (16 sinyal + 48 gurultu denemesi/SNR, tohum 20240501):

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

Negatif testler:

- **Yetkisiz `SAE`:** `REJECT`, `final_state=q0_idle`, 1 alarm,
  `threat_level=unauthorized`, CRC uyusmazligi.
- **Yalnizca 3 s ortam gurultusu:** `0/268` tonlu cerceve,
  `channel_present=false`, DFA `IDLE`, 0 alarm, `threat_level=clear`.
- **FFT modu:** Goertzel ile ayni `ACCEPT` sonucu.
- **Ultrasonik profil:** `ACCEPT`.
- **Ozel `SAE` protokolu:** 4 durumlu DFA, `ACCEPT`.
- **CRC-8 referansi:** `crc8('123456789') = 244` (`0xF4`).

## Yapilandirma

Tum ayarlar `config.m` icinde tek yerde toplanmistir. Sik degistirilenler:

| Alan | Varsayilan | Aciklama |
|---|---:|---|
| `cfg.fs` | 44100 | Ornekleme frekansi |
| `cfg.frame_len` / `hop_len` | 1470 / 490 | Analiz penceresi ve kaymasi |
| `cfg.tx.symbol_dur` / `guard_dur` | 0.09 / 0.08 s | Ton ve sessizlik suresi |
| `cfg.tx.snr_db` | 8 | AWGN SNR (negatif degerler dahil) |
| `cfg.tx.seed` | 1337 | Deterministik gurultu tohumu |
| `cfg.rx.min_prominence_db` | 9 | Ton belirginlik esigi |
| `cfg.rx.min_peak_fraction` | 0.55 | Tepe gucun toplam guca orani |
| `cfg.rx.min_dwell_frames` | 4 | Minimum ton suresi (cerceve) |
| `cfg.rx.adaptive_floor` | `true` | Spektral gurultu tabani kullan |
| `cfg.rx.floor_margin_db` | 8 | Tepe / taban minimum orani |
| `cfg.rx.freq_search_hz` | 20 | +/- frekans arama genisligi |
| `cfg.rx.freq_search_step_hz` | 10 | Frekans arama adimi |
| `cfg.channel.enabled` | `false` | Kanal bozulma modeli |
| `cfg.channel.freq_offset_hz` | 0 | Osilator kaymasi |
| `cfg.channel.clock_ppm` | 0 | Saat hatasi |
| `cfg.analysis.signal_trials` | 16 | SNR basina sinyal denemesi |
| `cfg.analysis.noise_trials` | 48 | Yanlis alarm denemesi |
| `cfg.analysis.snr_sweep` | `[12 ... -20]` | Monte Carlo SNR tablosu |
| `cfg.ids.min_tonal_frames` | 8 | IDS minimum tonlu cerceve |
| `cfg.demo.snr_sweep` | `[12 8 4 0 -4 -8]` | Demo SNR tablosu |
| `cfg.frames.enabled` | `false` | Faz 1 payload cerceve modu (`config(...,'frame')`) |
| `cfg.frames.payload_bytes` | 4 | Sabit payload uzunlugu (bayt) |
| `cfg.frames.data_symbols` | `0-9A-F` | 16-ary (nibble) veri alfabesi |
| `cfg.frames.start_symbol` / `end_symbol` | `S` / `Z` | Kontrol tonlari |
| `cfg.frames.preamble_pattern` | `PQP` | Faz 2 Barker-benzeri preamble |
| `cfg.frames.sync.enabled` | `true` | Kayan pencere preamble aramasi |
| `cfg.frames.sync.require` | `false` | Preamble zorunlu mu (yoksa ilk START'a dus) |
| `cfg.frames.sync.max_lead_sec` | 2.0 | Tolere edilen on gecikme [s] |

Ornek: farkli bir kabul dizisi ve daha zorlu gurultu kosulu:

```octave
cfg = config('audible', 'SAE');  % DFA q0 -> q1 -> q2 -> q_accept olur
cfg.tx.snr_db = 0;
cfg.plot.enabled = false;        % sadece konsol/JSON

[y, meta] = tx_modulator(cfg.protocol.sequence, cfg, 'out/test.wav');
[sym, info] = dsp_frontend('out/test.wav', cfg);
[report, trace, json] = dfa_engine(sym, cfg, info, 'out/test.json');
disp(report.status);
```

Bozuk kanal ornegi:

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

### Faz 1: over-the-air payload cercevesi

`config(..., 'frame')` cagrisi 20 tonlu bir fiziksel katman kurar
(`P`/`Q` preamble + `START` + 16 veri sembolu `0-9A-F` + `END`) ve DFA'yi
lineer bir payload/CRC zincirine cevirir. Verici, verilen ham payload'u
kodlar ve CRC-8'i cerceveye gömer; alici payload'u tamponlayip CRC-8'i
yeniden hesaplar. `fr.symbol_string` preamble'siz cerceve cekirdegini,
`fr.tx_symbol_string` ise `[P Q P]` preamble'i dahil iletim dizisini verir.

```octave
cfg = config('audible', '', 'frame');
cfg.tx.snr_db = 20;

payload = uint8([0xDE 0xAD 0xBE 0xEF]);   % veya '0xDEADBEEF'

% 1) Cerceveyi onceden olustur (opsiyonel; raporlama icin)
fr = frame_encode(payload, cfg);
disp(fr.symbol_string);   % SDEADBEEFCAZ  ([S] + 8 payload + 2 CRC + [Z])
disp(fr.crc8);            % 202 (0xCA)

% 2) Uctan uca: TX -> WAV -> DSP -> DFA
[y, meta] = tx_modulator(payload, cfg, 'out/frame.wav');
[sym, info] = dsp_frontend(y, cfg);
rpt = dfa_engine(sym, cfg, info);

assert(rpt.integrity_ok);                 % CRC-8 tuttu
assert(strcmp(rpt.payload_hex, 'DEADBEEF'));
disp(rpt.ids.threat_level);               % authorized
```

Sembol duzeyinde bozulma enjekte edildiginde DFA bunu yakalar:

```octave
tampered = fr.symbol_string;
tampered(2) = 'F';                        % bir payload nibble'i bozuldu
frames = frame_frames_from_symbols(tampered, cfg);
rpt = dfa_engine(frames, cfg, []);
assert(strcmp(rpt.status, 'REJECT'));
assert(strcmp(rpt.ids.threat_level, 'tampered'));   % integrity_error
```

`make run` / `make ultra` cikti dizininde `tx_frame.wav`,
`dfa_report_frame.json`, `dfa_report_frame_tamper.json` ve
`frame_report.png` artefaktlarini uretir.

### Faz 2: preamble senkronizasyonu

Faz 2, sabit baslangic noktasi varsayimini kaldirir. Her paketin basina
Barker-benzeri `P Q P` frekans preamble'i eklenir; alici bu diziyi burst
ekseninde kayan pencere ile arar. Kilit alindiginda `START` sembolu preamble'in
hemen ardinda hizalanir; boylece 0-2 s rastgele sessizlik/gurultu sonrasinda
gelen paket otomatik yakalanir. `dsp_frontend` kilidi `info.sync` altinda,
`dfa_engine` ise ayni telemetriyi `report.sync` altinda raporlar.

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

Preamble zorunlu kilinabilir; bu durumda preamble'siz (senkronize olmamis)
paketler `frame_format_error` ile reddedilir:

```octave
cfg.frames.sync.require = true;
% preamble'siz cerceve cekirdegi -> REJECT / unauthorized
```

`make run` cikti dizininde ek olarak `tx_frame_sync.wav`,
`dfa_report_frame_sync.json` ve `frame_sync_report.png` uretilir.

Yeni bir sembol/frekans eklemek icin `cfg.symbols` ile `cfg.freqs`
uzunluklarini birlikte guncelleyin ve `cfg.band` degerini yeni tonlari
kapsayacak sekilde genisletin. `config()` DFA durumlarini ve gecis tablosunu
`cfg.protocol.sequence` uzerinden otomatik kurar. Cerceve modunda alfabe ve
DFA `cfg.frames` tanimindan turetilir.

## Testler

```bash
cd tests
octave --no-gui --eval "run_tests"
```

Beklenen cikti:

```text
ALL TESTS PASSED
 nominal=ACCEPT | unauthorized=REJECT (1 alarm) | noise=IDLE
 fft=ACCEPT | ultrasonic=ACCEPT | snr=-8dB=ACCEPT
 channel=ACCEPT | custom=ACCEPT | mc_detect=1.00/1.00 | crc8=244
 frame=ACCEPT (payload=DEADBEEF, integ=1) | tampered=REJECT | format=REJECT
 sync: capture=6/6 | lock_found=1 | preamble=PQP
```

Testler; konfigurasyon/DFA tablosunu, cerceveleme ve Goertzel fonksiyonlarini,
WAV round-trip'ini, JSON parse'ini, yetkisiz mesaj reddini, gurultude yanlis
pozitif olmadigini, FFT modunu, ultrasonik profili, CRC-8 degerini, IDS tehdit
siniflandirmasini, kanal bozulmalarini, ozel `SAE` protokolunu, Faz 1 payload
cercevesini (kodlama, uctan uca CRC-8 dogrulamasi, tekrarli nibble'lar, sembol
bozulmasi -> `integrity_error`, format hatasi), Faz 2 preamble
senkronizasyonunu (0-2 s rastgele on gecikmede `6/6` paket yakalama, yanlis
senkron yok, zorunlu preamble reddi) ve Monte Carlo fonksiyonunu kapsar.

## Monte Carlo analizi

`analysis/run_analysis.m`, her SNR icin `cfg.analysis.signal_trials` adet
gecerli iletim ve `cfg.analysis.noise_trials` adet yalnizca-gurultu denemesi
calistirir. Ayni tohum tabani kullanildigi icin tekrarlanabilir.

Ciktilar:

- `out/analysis/detection_analysis.csv` — SNR, `P(detect)`, `P(accept)`,
  IDS/DFA yanlis alarm oranlari, ortalama tonlu cerceve.
- `out/analysis/detection_analysis.json` — ayni sonuclarin makine okunur hali.
- `out/analysis/detection_analysis.png` — olasilik-SNR grafigi.

Not: Bu, esik supurmeli bir ROC degil; sabit esik altinda tespit/kabul
olasiliklari ve yanlis alarm oranlaridir.

![Monte Carlo detection analysis](docs/detection_analysis_audible.png)

## Gorseller

| Duyulabilir profil | Ultrasonik profil |
|---|---|
| ![Audible](docs/simulation_report_audible.png) | ![Ultrasonic](docs/simulation_report_ultrasonic.png) |

Ust panel gurultulu zaman sinyalini, orta panel hedef tonlari ve STFT
spektrogramini, alt panel ise DFA durum izini gosterir. Yesil `o` kabul
gecisini, kirmizi `x` sifirlama/alarm gecisini isaretler.

## GitHub

Depo: <https://github.com/kurtulusutkucenik/acoustic-dfa-engine>

GitHub Actions (`.github/workflows/octave-ci.yml`) her push/PR'da Octave,
`signal` paketi ve gnuplot kurar; regresyon testlerini, duyulabilir ve
ultrasonik uctan uca simulasyonlari calistirir; `out/` artefaktlarini yukler.

Her degisiklikten sonra:

```bash
make verify
git add -A
git commit -m "feat: ..."
git push
```

## Kaynaklar

- G. Goertzel, "An Algorithm for the Evaluation of Finite Trigonometric
  Series," *American Mathematical Monthly*, 1958.
- ITU-T I.432.1, CRC-8/ATM (polinom 0x07) referansi.
- J. E. Hopcroft, R. Motwani, J. D. Ullman, *Introduction to Automata
  Theory, Languages, and Computation*.
- GNU Octave Manual: Graphics Toolkits, Signal Processing.

## Katki ve lisans

Bu proje **MIT Lisansı** ile yayimlanmistir; ayrintilar icin [`LICENSE`](LICENSE)
dosyasina bakin. Bu yazilim egitim ve savunma amacli bir referans
uygulamadir; kullanmadan once kurumunuzun Etik Kurul / bilgi guvenligi
politikalarini ve yerel mevzuati kontrol edin. Katki icin issue veya pull
request acabilirsiniz.


