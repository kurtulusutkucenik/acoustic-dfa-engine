# Acoustic DFA Engine

GNU Octave 9.4+ ile gelistirilmis, hava bosluklu (air-gapped) sistemlerde
akustik gizli kanal benzetimi ve bu kanalin deterministik sonlu otomata
(DFA) ile protokol dogrulamasini birlestiren moduler bir egitim/arastirma
projesi.

> **Etik ve yasal not:** Bu yazilim yalnizca kendi cihazlarinizda, yetkili
> laboratuvar ve egitim ortamlarinda akustik kanal analizi ve sizinti
> tespiti icin kullanilmalidir. Ucuncu sahislara ait sistemlerde gizli veri
> tasima veya izinsiz sinyal enjeksiyonu yasal ve etik degildir.

![Audible simulation report](docs/simulation_report_audible.png)

## Ne yapar?

- **MFSK verici:** `S`, `A`, `B`, `E` sembollerini 300 Hz aralikli
  pencerelenmis sinus tonlarina cevirir, guard silence ekler ve istege bagli
  AWGN ile `.wav` uretir.
- **Goertzel DSP on ucu:** Sinyali ortusen cercevelere boler, Hamming
  penceresi uygular ve hedef frekanslarda Goertzel gucunu hesaplar.
- **DFA protokol motoru:** `q0 -> q1 -> q2 -> q3 -> q_accept` gecislerini
  isletir; gecersiz sembolde `q0`'a doner, ardisik tekrarlari debounce eder
  ve JSON durum/alarm raporu uretir.
- **Akustik sizinti tespiti (IDS):** Tonlu cerceve oranini ve spektral
  belirginligi kullanarak ortamda MFSK kanali olup olmadigini raporlar.
- **Uctan uca simulasyon:** Gecerli mesaj, yetkisiz mesaj, yalnizca gurultu
  ve SNR supurme senaryolarini calistirir; spektrogram + DFA durum izi PNG
  uretir.

## Klasor yapisi

```text
acoustic-dfa-engine/
|-- config.m              # Tum parametreler, alfabe, frekanslar, DFA tablosu
|-- tx_modulator.m        # MFSK TX + AWGN + WAV yazici
|-- dsp_frontend.m        # Cerceveleme + Hamming + Goertzel/FFT demodulator
|-- dfa_engine.m          # DFA gecisleri, debounce, alarm, JSON raporu
|-- main_sim.m            # Uctan uca demo ve gorsellestirme
|-- lib/
|   |-- goertzel_power.m  # Goertzel bankasi (IIR filter ile vektorize)
|   |-- frame_signal.m    # Ortusen cerceveleme
|   |-- stft_power.m      # Gorsellestirme icin STFT
|   |-- compact_sequence.m# Run-length sembol ozeti
|   `-- render_report.m   # Spektrogram + DFA grafigi -> PNG
|-- tests/
|   `-- run_tests.m       # Grafik uretmeyen regresyon testleri
|-- docs/                 # README icin commit edilen demo gorselleri
`-- out/<profil>/         # Calisma aninda uretilir (gitignore)
```

## Hizli baslangic

Gereksinimler:

- GNU Octave **9.4+** (bu proje 9.4.0 ile test edildi)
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
```

Ultrasonik profil (18.0-18.9 kHz):

```bash
DFA_PROFILE=ultrasonic octave --no-gui --eval "main_sim"
```

Regresyon testleri:

```bash
cd tests
octave --no-gui --eval "run_tests"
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
4. **Ton karari:** `prominence_db = 10*log10(peak / mean(other_tones))` ve
   `peak_fraction = peak / sum(all_tones)`.
   Esikler: `prominence_db >= 9`, `peak_fraction >= 0.55`.
5. **Zamansal tutarlilik:** 3 cercevelik majority filtresi + 4 cercevelik
   minimum dwell.
6. **IDS karari:** `tonal_frames >= 8` ve `active_ratio >= 0.03` ise
   `channel_present = true`.

## Ciktilar

Her profil kendi klasorune yazar:

```text
out/audible/                  out/ultrasonic/
|-- tx_nominal.wav            |-- tx_nominal.wav
|-- tx_unauthorized.wav       |-- tx_unauthorized.wav
|-- ambient_noise.wav         |-- ambient_noise.wav
|-- dfa_report.json           |-- dfa_report.json
|-- dfa_report_unauthorized.json
|-- dfa_report_noise.json
`-- simulation_report.png
```

`out/` altindaki ikili dosyalar `.gitignore` ile haric tutulur; her calistirmada
yeniden uretilir. README'deki gorseller `docs/` altinda commit edilmistir.

Tipik bir kabul raporu (JSON'dan kisaltilmis):

```json
{
  "protocol": "ACOUSTIC-DFA/1.0",
  "status": "ACCEPT",
  "accepted": true,
  "final_state": "q_accept",
  "expected_sequence": "SABE",
  "observed_sequence": "SABE",
  "alarm_count": 0,
  "alarms": [],
  "decision_reason": "valid protocol SABE completed",
  "detection": {
    "channel_present": true,
    "active_frames": 40,
    "total_frames": 81,
    "active_ratio": 0.4938
  }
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
| 8 | 40 | `SABE` | ACCEPT |
| 4 | 38 | `SABE` | ACCEPT |
| 0 | 35 | `SABE` | ACCEPT |
| -4 | 35 | `SABE` | ACCEPT |
| -8 | 33 | `SABE` | ACCEPT |

Ultrasonik profil, ayni senaryo: 12..-8 dB araliginda tum SNR degerlerinde
`ACCEPT` (tonlu cerceve sayisi 33-39).

Negatif testler:

- **Yetkisiz `SAE`:** `REJECT`, `final_state=q0_idle`, 1 alarm.
- **Yalnizca 3 s ortam gurultusu:** `0/268` tonlu cerceve,
  `channel_present=false`, DFA `IDLE`, 0 alarm.
- **FFT modu:** Goertzel ile ayni `ACCEPT` sonucu.
- **Ultrasonik profil:** `ACCEPT`, 38/81 tonlu cerceve.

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
| `cfg.ids.min_tonal_frames` | 8 | IDS minimum tonlu cerceve |
| `cfg.demo.snr_sweep` | `[12 8 4 0 -4 -8]` | Demo SNR tablosu |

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

Yeni bir sembol/frekans eklemek icin `cfg.symbols` ile `cfg.freqs`
uzunluklarini birlikte guncelleyin ve `cfg.band` degerini yeni tonlari
kapsayacak sekilde genisletin. `config()` DFA durumlarini ve gecis tablosunu
`cfg.protocol.sequence` uzerinden otomatik kurar.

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
```

Testler; konfigurasyon/DFA tablosunu, cerceveleme ve Goertzel fonksiyonlarini,
WAV round-trip'ini, JSON parse'ini, yetkisiz mesaj reddini, gurultude yanlis
pozitif olmadigini, FFT modunu ve ultrasonik profili kapsar.

## Gorseller

| Duyulabilir profil | Ultrasonik profil |
|---|---|
| ![Audible](docs/simulation_report_audible.png) | ![Ultrasonic](docs/simulation_report_ultrasonic.png) |

Ust panel gurultulu zaman sinyalini, orta panel hedef tonlari ve STFT
spektrogramini, alt panel ise DFA durum izini gosterir. Yesil `o` kabul
gecisini, kirmizi `x` sifirlama/alarm gecisini isaretler.

## GitHub

Depo: <https://github.com/kurtulusutkucenik/acoustic-dfa-engine>

Her degisiklikten sonra:

```bash
git add -A
git commit -m "feat: ..."
git push
```

## Kaynaklar

- G. Goertzel, "An Algorithm for the Evaluation of Finite Trigonometric
  Series," *American Mathematical Monthly*, 1958.
- J. E. Hopcroft, R. Motwani, J. D. Ullman, *Introduction to Automata
  Theory, Languages, and Computation*.
- GNU Octave Manual: Graphics Toolkits, Signal Processing.

## Katki ve lisans

Bu proje egitim ve savunma amacli bir referans uygulamadir; lisans dosyasi
henuz eklenmemistir. Kullanmadan once kurumunuzun Etik Kurul / bilgi guvenligi
politikalarini ve yerel mevzuati kontrol edin. Katki icin issue veya pull
request acabilirsiniz.


