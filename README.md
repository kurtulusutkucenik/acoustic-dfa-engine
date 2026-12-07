# Acoustic DFA Engine

GNU Octave 8.4+ ile gelistirilmis, hava bosluklu (air-gapped) sistemlerde
akustik gizli kanal benzetimi ve bu kanalin deterministik sonlu otomata
(DFA) ile protokol dogrulamasini birlestiren moduler bir egitim/arastirma
projesi.

> **Etik ve yasal not:** Bu yazilim yalnizca kendi cihazlarinizda, yetkili
> laboratuvar ve egitim ortamlarinda akustik kanal analizi ve sizinti
> tespiti icin kullanilmalidir. Ucuncu sahislara ait sistemlerde gizli veri
> tasima veya izinsiz sinyal enjeksiyonu yasal ve etik degildir.
>
> **Sürüm v1.6.0:** HMAC-SHA-256 kimlik dogrulama, 1 baytlik anti-replay
> penceresi ve kayan pencere/JSONL streaming dinleyici eklendi.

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
- **Butunluk, kimlik dogrulama ve tehdit sinifi (v1.6.0):** CRC-8/ATM
  tasima butunlugu, HMAC-SHA-256 tabanli kirpilmis `MAC_TAG`, 1 baytlik
  `SEQ_NUM` anti-replay penceresi ve `clear / authorized / unauthorized /
  suspicious / tampered` IDS siniflandirmasi. Yanlis anahtar `auth_failed`,
  tekrar/eski sira `replay_attack` alarmi uretir.
- **Kimlik dogrulamali payload cercevesi (Faz 1 + v1.6.0):**
  `config(..., 'frame')` ile 16-ary (nibble) MFSK veri alfabesi ve
  `[SYNC] + [SEQ_NUM] + [PAYLOAD] + [MAC_TAG] + [CRC8] + [END]` cercevesi.
  MAC, `PSK` ile `SEQ_NUM || PAYLOAD` uzerinden hesaplanir; CRC-8 ise
  `SEQ_NUM || PAYLOAD || MAC_TAG` govdesini korur. Alici sirasi CRC-8 ->
  HMAC -> anti-replay'dir; uyusmazlikta ilgili alarm uretilir.
- **Preamble senkronizasyonu (Faz 2):** her paketin basina Barker-benzeri
  `P Q P` frekans preamble'i eklenir. Alici, burst dizisi uzerinde kayan
  pencere ile preamble'i arar; kilit aldiginda START'i hizalar. Boylece
  0-2 s rastgele sessizlik/gurultu sonrasinda gelen paket otomatik yakalanir
  (`info.sync`, `report.sync`).
- **Kanal modeli:** frekans kaymasi, saat hatasi (ppm), cok yollu yanki,
  gecikme ve jitter ile gercekci bozulma testi.
- **Monte Carlo analizi:** SNR'a bagli tespit/kabul olasiliklari ve
  yalnizca gurultu denemelerinde yanlis alarm oranlari; CSV/JSON/PNG.
  Faz 3'te ayni izgara ikinci kez frekans kaymasi + saat hatasi + yanki +
  jitter uygulanarak kosulur (`p_accept` AWGN ve kanal icin ayri raporlanir).
- **Akustik loopback (Faz 3):** `tools/loopback_test.m`; sentetik (`sim`),
  kaydedilmis WAV (`file`) veya gercek hoparlor-mikrofon dongusunu (`live`)
  ayni `dsp_frontend -> dfa_engine` hattina verir ve JSON telemetri uretir.
- **Tekrarli saha testi (Faz 5):** `loopback_test('repeat', N,
  'payload', 'random')` her tekrari ayri TX/RX olarak kosar; `accepted_count`,
  `success_rate`, `status` (`ACCEPT`/`PARTIAL`/`REJECT`) ve `trials` dizisi
  iceren ozet rapor uretir. Canli tekrarlarda tek bir `audiorecorder` yeniden
  kullanilir; her trial'in RX tepe genligi `min_peak` esigine ve doygunluk
  orani `max_clip_fraction` gate'ine karsi kontrol edilir. Dusuk seviyeli
  kayitlar `REJECT` / `threat_level=low_level`, asiri doygun kayitlar
  `REJECT` / `threat_level=saturated` olarak isaretlenir; `MIN_PEAK=0` ve
  `MAX_CLIP=1` kontrolleri kapatir. `tools/analyze_pair.py` ve
  `tools/spectrum_time.py` kayitlari hizlica inceler.
- **Oda gurultusu kalibrasyonu (Faz 3):** `tools/calibrate_noise.m`; WAV
  veya mikrofon kaydindan gurultu tabanini, ton/floor oranini ve saf
  gurultudeki `prominence`/`peak_fraction` p99 degerlerini olcup
  `min_prominence_db`, `min_peak_fraction` ve `floor_margin_db` onerir.
- **Headless CLI (Faz 4 + Faz 6):** `tools/cli_listen.m`; WAV veya canli
  mikrofon kaydini ayni `dsp_frontend -> dfa_engine` hattina verip stdout'a
  `acoustic-dfa.telemetry/1.0` JSON telemetrisi basar. Normal modda tek
  satir JSON; `--stream`/`'stream',true` modunda kayan ring buffer ile
  kesintisiz dinler ve her **benzersiz** `seq_num` icin tek satir JSONL
  yazar (`flush`). Hata durumunda da gecerli JSON (`ok=false`) uretir;
  `json_out`, `jsonl_out`, `wav_out` ve `report_out` ile dosya ciktilari
  istege baglidir.
- **Saf Octave kriptografi:** `lib/sha256.m`, `lib/hmac_sha256.m` ve
  `lib/auth_tag.m`; harici/kapali kutuphane kullanmadan FIPS 180-4 SHA-256
  ve RFC 4231 HMAC-SHA-256. Test anahtari yalnizca egitim/CI icindir.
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

Faz 3 akustik loopback (simulasyon; donanim gerekmez):

```bash
make loopback
# esdeger:
octave --no-gui --eval "addpath('tools'); loopback_test('mode','sim')"
```

Gercek hoparlor-mikrofon dongusu (mikrofon + hoparlor gerekir):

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

Oda gurultusu kalibrasyonu:

```bash
make calib          # sentetik gurultu (CI dostu)
make calib-live     # mikrofonla 4 s gurultu kaydi + kalibrasyon
# kayitli bir WAV'dan:
octave --no-gui \
  --eval "addpath('tools'); calibrate_noise('input','out/audible/ambient_noise.wav')"
```

Faz 4 headless dinleyici (stdout'a yalnizca tek satir JSON):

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
- **CRC-8 ve kimlik dogrulama:** Komut modunda CRC-8/ATM beklenen ve
  gozlenen dizinin parmak izidir. Cerceve modunda CRC-8
  `SEQ_NUM || PAYLOAD || MAC_TAG` govdesini korur; ardindan
  `HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)` ilk `mac_bytes` bayti ile
  karsilastirilir. Yanlis anahtar `auth_failed` alarmi ve `unauthorized`
  tehdidi uretir.
- **Anti-replay:** Her kabul edilen paketin `SEQ_NUM` degeri alici oturumunda
  saklanir. Ayni veya eski (ve `anti_replay_window` disindaki) sira numarasi
  `REJECT` edilir ve `replay_attack` alarmi uretilir. 1 baytlik sayac icin
  mod 256 farki kullanilir; `anti_replay_window` varsayilani 64'tur.
- **Tehdit siniflandirmasi:** `ids.threat_level`; kanal yoksa `clear`, alarmsiz
  tamamlanan gecerli protokol `authorized`, kimlik/anti-replay ihlali veya
  format hatasi `unauthorized`, CRC/transport bozulmasi `tampered`, alarmli
  kabul veya yarim/eksik protokol `suspicious` olur. Loopback tekrar
  ozetinde kayit-sagligi basarisizligi ayrica `low_level` (dusuk RX) veya
  `saturated` (doygun RX), karisik durumlar `mixed` olarak isaretlenir.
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

`cli_listen` varsayilan olarak dosya uretmez; yalnizca stdout'a JSON basar.
`'json_out'`, `'jsonl_out'` (stream), `'wav_out'` (canli kayit) veya
`'report_out'` (tam `dfa_engine` raporu) verilirse ilgili yollara yazar;
`out/cli/` altinda tutulmalari onerilir.

`out/` altindaki ikili dosyalar `.gitignore` ile haric tutulur; her calistirmada
yeniden uretilir. README'deki gorseller `docs/` altinda commit edilmistir.

Tipik bir kabul raporu (JSON'dan kisaltilmis):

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
| `cfg.analysis.channel_enabled` | `true` | Faz 3 kanal gecisini de kos |
| `cfg.analysis.channel_signal_trials` | 8 | Kanal gecisi sinyal denemesi |
| `cfg.analysis.channel_noise_trials` | 24 | Kanal gecisi gurultu denemesi |
| `cfg.loopback.mode` | `sim` | Varsayilan loopback modu |
| `cfg.loopback.duration_sec` | 6.0 | Live kayit suresi (v1.6 çerçevesi ~3.82 s) |
| `cfg.loopback.lead_max_sec` | 2.0 | Sim rastgele on gecikme ust siniri |
| `cfg.loopback.snr_db` | 8 | Sim AWGN SNR |
| `cfg.loopback.live_snr_db` | 40 | Live hoparlor TX SNR'i |
| `cfg.loopback.channel_enabled` | `true` | Sim modda kanal bozulmalari |
| `cfg.loopback.recorder_warmup_sec` | 0.5 | Live recorder ilk acilis isinmasi [s] |
| `cfg.loopback.live_retry_count` | 1 | Live gecici low RX/cerceve hatasinda ek deneme sayisi |
| `cfg.loopback.live_min_peak` | 0.02 | Loopback RX tepe genligi alt siniri (0 = kapali) |
| `cfg.loopback.clip_level` | 0.999 | Clip sayilan mutlak ornek seviyesi |
| `cfg.loopback.clip_warn_fraction` | 0.01 | Clip uyarisi icin ornek orani esigi |
| `cfg.loopback.max_clip_fraction` | 0.05 | Kabul icin maksimum clip orani (1 = kapali) |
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

### Faz 1 + v1.6.0: kimlik dogrulamali over-the-air payload cercevesi

`config(..., 'frame')` cagrisi 20 tonlu bir fiziksel katman kurar
(`P`/`Q` preamble + `START` + 16 veri sembolu `0-9A-F` + `END`) ve DFA'yi
lineer bir `SEQ/PAYLOAD/MAC/CRC` zincirine cevirir. Cerceve:

```text
[PQP] + [S] + [SEQ_NUM: 2 sembol] + [PAYLOAD: 2N sembol]
      + [MAC_TAG: 2M sembol] + [CRC8: 2 sembol] + [Z]
```

- `SEQ_NUM` 1 bayttir (2 nibble sembolu).
- `MAC_TAG = HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)[1:cfg.frames.mac_bytes]`;
  varsayilan `mac_bytes=2`, yani 4 sembol.
- `CRC8 = crc8(SEQ_NUM || PAYLOAD || MAC_TAG)`; boylece baslik, veri ve MAC
  etiketi birlikte tasima butunlugu kontrolunden gecer.
- Alici sirasi **CRC-8 -> HMAC -> anti-replay**'dir. `CRC` hatasi
  `integrity_error`, HMAC hatasi `auth_failed`, eski/ayni `SEQ_NUM`
  `replay_attack` alarmi uretir.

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

Yanlis anahtar veya eski/tekrar `seq_num` reddedilir:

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

Sembol duzeyinde bozulma enjekte edildiginde DFA bunu yakalar:

```octave
tampered = fr.symbol_string;
tampered(4) = 'F';                        % ilk payload nibble'i bozuldu
frames = frame_frames_from_symbols(tampered, cfg);
rpt = dfa_engine(frames, cfg, struct('anti_replay_reset', true));
assert(strcmp(rpt.status, 'REJECT'));
assert(strcmp(rpt.ids.threat_level, 'tampered'));   % integrity_error
```

Test anahtari (`cfg.security.psk_hex`) yalnizca egitim/CI icindir; sahada
mutlaka degistirilmelidir. `cfg.psk_hex` (ust seviye), `cfg.security.psk_hex`
ve `cfg.frames.psk_hex` alias'larindan biri degistirilebilir; `frame_config`
degisen alani digerlerini ezmeden cozer. `anti_replay_window` (varsayilan 64)
ayni alici oturumunda kabul edilen ileri sira araligini belirler;
`info.anti_replay_reset` test/izole alici icin gecmisi sifirlar.

Gercek akustik kayitta oda yankisi 80 ms guard'i doldurabilir; bu durumda
ardisik ayni nibble'lar (ornek `DEADBEEF` icindeki `EE`) tek uzun burst olarak
gorunur. `lib/burst_segment.m`, `cfg.tx.symbol_dur + cfg.tx.guard_dur`
periyodundan belirgin uzun kosulari zamanlamaya gore birden fazla burst'e
boler. Boylece protokol degismeden tekrarli semboller korunur; bu davranis
`tests/run_tests.m` icinde ayrica regresyon olarak dogrulanir.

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

### Faz 3: gercek akustik loopback ve kalibrasyon

Faz 3, ayni alici hattini simulasyon disi kaynaklara baglar. Iki arac vardir:

| Arac | Amac | Girdi |
|---|---|---|
| `tools/loopback_test.m` | Paket yakalama + DFA dogrulama | sentetik, WAV veya canli kayit |
| `tools/calibrate_noise.m` | Oda gurultusune gore esik onerisi | sentetik, WAV veya canli kayit |

`loopback_test` modlari:

- `sim`: `tx_modulator` ile paket uretir, 0-2 s rastgele on gecikme ve
  (varsayilan) `cfg.demo.channel` bozulmalarini uygular. CI dostudur.
- `file`: verilen WAV'i okur; `fs` farkliysa `cfg.fs`'e yeniden ornekler.
- `live`: `audiorecorder` ile kayit baslatir, TX'i hoparlorden calar ve
  kaydi aliciya verir. Ses aygiti yoksa uyari verip `sim`'e duser
  (`'fallback', false` ile bu davranis kapatilabilir).
- `auto`: `input` varsa `file`, `DFA_LOOPBACK_LIVE=1` ise `live`, yoksa `sim`.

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

Her kosu `out/loopback/loopback_report.json` icine su alanlari yazar:
`mode`, `status`, `accepted`, `dfa_status`, `dfa_accepted`, `capture` (`ok`,
`peak`, `rms`, `min_peak`, `max_clip_fraction`, `clip_level`, `clip_fraction`,
`clipped`, `reason`), `capture_ok`, `integrity_ok`, `sequence_number`,
`auth_ok`, `mac_match`, `mac_tag_rx`, `replay`, `payload_hex`, `sync`
(`found`, `start_aligned`, `lock_time`), `resync` (`applied`, `method`,
`skipped_symbol`, `skipped_offset`, `candidate_count`), `detection`, `lead_sec`,
`channel`, `live_attempts`, `live_failed_attempts`, `capture_initial`,
`dfa_initial` ve `paths`. Konsolda insan-okur ozet basilir; `'quiet', true` ile
yalnizca tek satir ozet alinir.

`repeat > 1` oldugunda ust seviye rapor bir ozet olur: `repeat`, `attempts`,
`accepted_count`, `dfa_accepted_count`, `capture_ok_count`,
`capture_fail_count`, `live_attempts`, `live_retry_count`, `resync_count`,
`auth_ok_count`, `mac_match_count`, `replay_count`, `sequence_numbers`,
`capture_peaks`, `capture_clip_fractions`, `capture_clip_max`,
`capture_clipped`, `capture_clip_fail_count`, `max_clip_fraction`, `dfa_status`,
`dfa_reasons`, `capture_reasons`, `success_rate`, `payload_mode`, `payloads`,
`trials` ve `status` (`ACCEPT` = tumu kabul, `PARTIAL` = bir kismi, `REJECT` =
hicbiri). Her trial kendi `payload_hex`, `sequence_number`, `status`,
`dfa_status`, `dfa_accepted`, `dfa_reason`, `dfa_alarms`, `auth_ok`,
`mac_match`, `replay`, `capture`, `capture_ok`, `sync`, `resync`,
`detection` ve `paths` bilgisini tasir. Ilk N-1 tekrar `_trialNN`
sonekli WAV/JSON dosyalarina, son tekrar standart `loopback_*` adlarina
yazilir. Canli bir deneme basarisiz olup yeniden denendiginde basarisiz
denemenin RX/engine dosyalari `_attemptNN` sonekiyle korunur. `file` modunda
`repeat` ve `random` payload desteklenmez (payload zaten WAV icinde sabittir).

`min_peak` (varsayilan `cfg.loopback.live_min_peak = 0.02`) tum modlarda
uygulanan bir kayit-sagligi esigidir. RX tepe genligi esigin altindaysa trial
`accepted=false`, `status=REJECT`, `threat_level=low_level` olur; DFA'nin
goreli esiklerle zayif artigi cozmesi bu karari degistirmez. Esigi kapatmak
icin `'min_peak', 0` veya `MIN_PEAK=0` kullanin. Canli tekrarlarda
`audiorecorder` bir kez olusturulup tum trial'larda yeniden kullanilir; ilk
kayittan once `cfg.loopback.recorder_warmup_sec` kadar isinma yapilir. Canli
modda gecici `low_rx_peak`/`empty_rx` veya DFA cerceve hatasi icin
`cfg.loopback.live_retry_count` (varsayilan `1`) kadar sinirli yeniden deneme
yapilir; her deneme ayni `min_peak`/clip gate'ine tabidir ve basarisiz
denemeler `_attemptNN` artefaktlariyla raporlanir. Clip gate'i yeniden
denemeyle duzelmedigi icin clip hatasi retry kapsaminda degildir.
`capture.clip_fraction`, `|RX| >= cfg.loopback.clip_level` oranini gosterir;
`capture.clipped` bu oran `cfg.loopback.clip_warn_fraction` esigini asinca
true olur. `max_clip_fraction` (varsayilan `0.05`) hard gate'tir: clip orani
bu degeri asarsa trial `status=REJECT`, `threat_level=saturated` olur. Bu
kontrol `'max_clip_fraction', 1` veya `MAX_CLIP=1` ile kapatilir; asiri doygun
kayitlar konsolda `SATURATION` notuyla gorunur.

Opsiyonel Python yardimcilari (`numpy` gerekir) TX/RX kayitlarini hizlica
karsilastirmak icin `tools/` altindadir:

```bash
python3 tools/analyze_pair.py out/loopback/loopback_tx.wav \
    out/loopback/loopback_live.wav
python3 tools/spectrum_time.py out/loopback/loopback_live_trial*.wav
```

`calibrate_noise`, saf gurultu uzerinde `dsp_frontend` calistirarak
`prominence_db`, `peak_fraction` ve `tonal_snr_db` dagilimlarinin p99
degerlerini olcer; mevcut esiklerin altina inmeyen muhafazakar oneriler
uretir. Ardindan yakalanan gurultuyu temiz TX'e olcekleyip
`[8 4 0 -4 -8 -12]` dB SNR'larda hatti kosar:

```octave
cal = calibrate_noise('record', true, 'duration', 5);
disp(cal.recommended);            % min_prominence_db, min_peak_fraction, ...
cal = calibrate_noise('input', 'out/audible/ambient_noise.wav', ...
                      'write_config', true);   % calibration_overrides.m
```

Onerileri uygulamak icin `out/loopback/calibration_overrides.m` icindeki
`cfg.rx.*` atamalarini `config(...)` cagrisindan sonra calistirin. Bu dosya
`config.m`'yi otomatik degistirmez; boylece regresyon testleri etkilenmez.

> **Donanim notu:** `live` ve `calib-live` gercek mikrofon/hoparlor ve
> calisan bir ses sunucusu (PulseAudio/ALSA) gerektirir. Basliksiz CI
> ortamlarinda bu hedefler yerine `make loopback` / `make calib` kullanin.
> Gercek dogrulama (2026-12-07): Smartlink GK60 Pro USB mikrofon + PCH analog
> hoparlor, source %150 / sink %100 ile
> `loopback_test('mode','live','duration',6,'fallback',false)` →
> `ACCEPT`, payload `DEADBEEF`, CRC-8 OK; `cli_listen` canli kayit da ayni
> kosulda tek satir JSON ile `ACCEPT` verdi.
>
> 15 tekrarlı canli kosuda USB ses cihazi bazi trial'larda resetlendi ve RX
> neredeyse sifira dustu; DFA goreli esikleri bu artigi yine de cozdugu icin
> eski rapor yaniltici bicimde `15/15 ACCEPT` gosterdi. Kayitlarda trial 13
> `peak=0.0106`, trial 14 `0.0080`, final `0.0091` idi. Ayni WAV'lar yeni
> `min_peak=0.02` kontroluyle tekrar oynatildiginda `12/15` kabul edildi;
> uc dusuk seviyeli trial `REJECT`/`low_level` oldu. Artik her trial'in
> `capture.peak` degeri `min_peak` ile karsilastirilir; ayni `audiorecorder`
> nesnesinin tekrar kullanimi cihazin her trial'da yeniden acilmasini onler.
>
> Duzeltme sonrasi 15 tekrarli canli matris (2026-12-07): `15/15 ACCEPT`,
> `capture=15/15`, `fallback_from=''`; 15 rastgele payload'in tamami CRC-8
> OK. `alarm_count=12` yalnizca `frame_format_warning: N trailing burst(s)
> after END` uyarilarindan geliyor; integrity/CRC sonucunu etkilemiyor.
> Ancak ayni kosuda source %147 / sink %150 ile RX doygundu: tum WAV'larda
> `peak~1.00003` ve orneklerin `%20.8-36.5`'i `>=0.999` idi. Clip tanilamasi
> eklendikten sonra ayni kazanc ile tekrar kosuldu: `15/15 ACCEPT` gorunse
> de `capture_clip_max=0.277` ve 15/15 trial `clipped` idi; `alarm_count=14`
> yine yalnizca trailing-burst uyarisiydi. Bu nedenle `max_clip_fraction=0.05`
> hard gate'i eklendi; son canli WAV'in yeni kodla replay'i `status=REJECT`,
> `threat_level=saturated`, `clip=0.237` verdi; ayni kazanc ile yeni bir kosu
> da `0/15 REJECT`, `threat_level=saturated` verir.
>
> Temiz kazanç doğrulaması (2026-12-07, source/sink %60):
> `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05`
> → `15/15 ACCEPT`, `capture=15/15`, `peak min=0.2202 max=0.2281`,
> `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, `integrity=1`, `crc8=1`.
> 15 rastgele payload'in tamamı TX dizisiyle birebir eşleşti ve CRC-8 OK;
> `alarm_count=2` yalnızca T07/T15'teki `N trailing burst(s) after END`
> uyarılarıydı, integrity sonucunu etkilemedi. Aynı kazançla ilk denemede
> `12/15` alınmıştı: T09'daki aynı sembolün 2 çerçevelik tespit boşluğuyla
> ikiye bölünmesi `lib/burst_segment.m` kısa-boşluk birleştirmesiyle düzeltildi
> ve replay `ACCEPT` verdi; T02/T08'deki eksik semboller ise yeni temiz koşuda
> kendiliğinden düzeldi. Bu nedenle canlı matris tek koşuyla değil, tekrarlı
> koşu ve artefakt replay'i ile değerlendirilmelidir.
>
> Son canlı doğrulama (2026-12-07, source/sink %60):
> `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05`
> → `15/15 ACCEPT`, `capture=15/15`, `peak min=0.1127 max=0.1975`,
> `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, `integrity=1`, `crc8=1`.
> İlk trial `low_rx_peak 0.0114 < 0.0200` ile reddedildi; `live_retry_count=1`
> kapsamında aynı gate ile yeniden denendi ve `ACCEPT` oldu (`live_retry=1/15`,
> capture retry). Diğer 14 trial tek denemede geçti. `resync_count=0`;
> `alarm_count=11` yalnızca `N trailing burst(s) after END` uyarılarından
> geliyor ve integrity/CRC sonucunu etkilemiyor.

### Faz 4: headless CLI ve JSON telemetrisi

`tools/cli_listen.m`, alici hattini otonom ajanlara ve izleme
altyapilarina baglar. Bir WAV dosyasini veya canli mikrofon kaydini
`dsp_frontend -> dfa_engine` zincirinden gecirir; stdout'a **yalnizca tek
satir** JSON basar. Insan-okur ozet, uyari veya `disp` ciktisi yoktur.

| Secenek | Varsayilan | Aciklama |
|---|---|---|
| `'mode'` | `auto` | `file`, `live` veya `auto` (input varsa `file`, yoksa `live`) |
| `'input'` | `''` | WAV yolu (`file` modu) |
| `'profile'` | `DFA_PROFILE` / `audible` | `audible` veya `ultrasonic` |
| `'duration'` | `cfg.loopback.duration_sec` | Canli kayit suresi [s] |
| `'json_out'` | `''` | Ayni JSON satirini dosyaya da yaz |
| `'wav_out'` | `''` | Canli kaydi WAV olarak sakla |
| `'report_out'` | `''` | Tam `dfa_engine` raporunu JSON dosyasina yaz |
| `'fail_on_error'` | `false` | Hata JSON'u basildiktan sonra hatayi yeniden firlat |
| `'stream'` | `false` | Kayan pencere/JSONL modu (`mode=stream` ile de acilir) |
| `'window_sec'` | `cfg.stream.window_sec` (5.0) | Ring buffer pencere uzunlugu [s] |
| `'hop_sec'` | `cfg.stream.hop_sec` (0.5) | Yeni pencere adimi [s] |
| `'max_packets'` | `cfg.stream.max_packets` (0) | Benzersiz paket siniri; 0 = sinirsiz |
| `'jsonl_out'` | `cfg.stream.jsonl_out` (`''`) | Emit edilen JSONL satirlarini dosyaya da yaz |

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

Tipik bir basarili telemetri (tek satir; burada okunabilirlik icin
bicimlendirildi):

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

Sessiz odada veya gecersiz WAV'da da sozlesme bozulmaz: `ok=false`,
`status="ERROR"`, `error` ve `error_id` alanlariyla yine tek satir JSON
uretilir. `live` modu basarisiz oldugunda sahte bir simulasyon sonucuna
**dusulmez**. `fail_on_error=true` verilirse JSON basildiktan sonra hata
yeniden firlatilir; varsayilan `false` ile surec `0` ile ciker ve karar
tuketiciye birakilir.

```bash
# ornek: yalnizca kabul edilen paketin payload'ini al
octave --no-gui \
  --eval "addpath('tools'); cli_listen('input','out/audible/tx_frame_sync.wav');" \
  | jq -r 'select(.ok and .accepted) | .payload_hex'
```

> **Donanim notu:** `make listen-live` ve `make listen-stream-live` gercek
> mikrofon ve calisan bir ses sunucusu gerektirir. CI'da
> `make listen FILE=...` / `make listen-stream FILE=...` (dosya modu)
> kullanilir.

### Faz 6: kayan pencere ve JSONL streaming

`cli_listen(..., 'stream', true)` (veya `'mode', 'stream'`) alici hattini
kesintisiz bir ring buffer uzerinde calistirir:

- Varsayilan pencere `cfg.stream.window_sec = 5.0 s`, hop `0.5 s`'dir. Bir
  tam cerceve yaklasik `3.82 s` surdugu icin 5 s pencere tek paketi rahat
  kapsar; `hop_sec` yeni pencere sıklığını belirler.
- `file` modunda WAV sonuna kadar, `live` modunda `duration` (`0` = sinirsiz)
  veya `max_packets` sinirina kadar dinler. `live` kaydi `audiorecorder` ile
  bloklamadan alinir; yeni ornekler ring buffer'a eklenir.
- Her kabul edilen paket icin `report.sequence_number` anahtari kullanilir.
  Ayni `seq_num` ikinci kez **emit edilmez**; anti-replay zaten paketi
  `replay_attack` ile reddeder.
- Cikti her paket icin tek satir JSON'dur; her satirdan sonra `stdout`
  `fflush` edilir. `jsonl_out` verilirse ayni satirlar dosyaya da yazilir.
  Hata durumunda `ok=false`/`status=ERROR` satiri uretilir; sahte paket
  basilmaz.
- `streaming` nesnesi `source_mode`, `window_index`, `window_sec`, `hop_sec`,
  `emitted_index`, `elapsed_sec` ve `unique_sequences` alanlarini tasir.

```bash
# Iki benzersiz paket iceren bir WAV'i JSONL olarak dinle
make listen-stream FILE=/tmp/stream_two.wav

# Ayni islevi dogrudan Octave ile:
octave --no-gui --eval "addpath('tools'); cli_listen( ...
  'input','/tmp/stream_two.wav','stream',true, ...
  'window_sec',5.0,'hop_sec',0.5,'max_packets',2, ...
  'jsonl_out','out/cli/stream.jsonl');"
```

Tipik iki satirlik cikti (her satir ayri JSONL kaydidir):

```json
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":10,"payload_hex":"01020304","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":1,"unique_sequences":1}}
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":11,"payload_hex":"05060708","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":2,"unique_sequences":2}}
```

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
 auth: mac=1 auth=1 seq=0 | wrong-key=REJECT/1 | replay=REJECT/1
 stream: lines=2 seq=60/61 dedupe_lines=1 jsonl=2
 sync: capture=6/6 | lock_found=1 | preamble=PQP
 loopback: sim=ACCEPT file=ACCEPT | calib_prom=11.0 | mc_channel=[1 1]
 cli: file=ACCEPT noise=IDLE error=1 | oneline=1
```

Testler; konfigurasyon/DFA tablosunu, cerceveleme ve Goertzel fonksiyonlarini,
WAV round-trip'ini, JSON parse'ini, yetkisiz mesaj reddini, gurultude yanlis
pozitif olmadigini, FFT modunu, ultrasonik profili, CRC-8 degerini, IDS tehdit
siniflandirmasini, kanal bozulmalarini, ozel `SAE` protokolunu, Faz 1 payload
cercevesini (kodlama, uctan uca CRC-8 dogrulamasi, tekrarli nibble'lar, sembol
bozulmasi -> `integrity_error`, format hatasi, akustik guard dolmasinda
birlesen tekrarli nibble regresyonu), Faz 2 preamble
senkronizasyonunu (0-2 s rastgele on gecikmede `6/6` paket yakalama, yanlis
senkron yok, zorunlu preamble reddi), Faz 3 loopback hattini (sim + dosya
modunda ACCEPT, JSON telemetri, kalibrasyon onerileri, kanal gecisli Monte
Carlo), Faz 4 `cli_listen` arayuzunu (tek satir JSON, ACCEPT/IDLE/hata
sozlesmesi, `json_out`) ve Faz 6 kimlik dogrulama/streaming katmanini
(SHA-256 ve HMAC referans vektorleri, yanlis PSK -> `auth_failed`, ayni/eski
`seq_num` -> `replay_attack`, coklu paketli WAV'da iki benzersiz JSONL satiri,
ayni `seq_num` tekrarinda dedupe, `jsonl_out` dosya esligi) kapsar.

## Monte Carlo analizi

`analysis/run_analysis.m`, her SNR icin `cfg.analysis.signal_trials` adet
gecerli iletim ve `cfg.analysis.noise_trials` adet yalnizca-gurultu denemesi
calistirir. Ayni tohum tabani kullanildigi icin tekrarlanabilir. Faz 3'te
`cfg.analysis.channel_enabled=true` ise ayni SNR izgarasi ikinci kez
`channel_sim.m` bozulmalari (frekans kaymasi + saat hatasi + yanki + jitter)
uygulanarak daha kucuk deneme sayisiyla kosulur; boylece kanal altinda
kabul oraninin ne kadar dustugu olculur.

Ciktilar:

- `out/analysis/detection_analysis.csv` — SNR, `P(detect)`, `P(accept)`,
  IDS/DFA yanlis alarm oranlari, ortalama tonlu cerceve.
- `out/analysis/detection_analysis_channel.csv` — kanal gecisinin
  `P(accept_channel)` degerleri.
- `out/analysis/detection_analysis.json` — makine okunur hal; kanal gecisi
  `channel_pass` anahtari altinda yer alir.
- `out/analysis/detection_analysis.png` — olasilik-SNR grafigi (AWGN ve
  kanal kabul egrileri birlikte).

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


