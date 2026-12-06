# PLAN.md — acoustic-dfa-engine Yol Haritası

> **Yaşayan yol haritası:** Bu dosya projenin faz takibini tutar. Her faz
> tamamlandığında checkbox'lar güncellenir ve `make verify` / CI sonucu buraya
> not edilir.
>
> **Mevcut durum (2026-12-07):** v0.1 baseline (`cf33c4c`) + Faz 1 payload
> çerçevesi + Faz 2 preamble senkronizasyonu + Faz 3 akustik loopback ve
> oda gürültüsü kalibrasyonu + Faz 4 headless CLI/JSON telemetrisi tamamlandı.
> `make verify` → `ALL TESTS PASSED`; duyulabilir ve ultrasonik profiller
> `ACCEPT`; çerçeve modu payload + CRC-8 bütünlük doğrulaması ile çalışıyor ve
> 0–2 s rastgele başlangıç gecikmesinden sonra paketi otomatik yakalıyor.
> `tools/loopback_test.m` sim/file/live modlarında aynı alıcı hattını
> çalıştırıyor; gerçek USB mikrofon + dahili hoparlör döngüsünde
> `ACCEPT`/`DEADBEEF`/CRC-8 OK alındı. `tools/calibrate_noise.m` oda
> gürültüsüne göre eşik öneriyor; Monte Carlo analizi kanal bozulmalarını da
> kapsıyor.
> `tools/cli_listen.m` WAV veya canlı kaydı `dsp_frontend -> dfa_engine`
> hattına verip stdout'a yalnızca tek satır `acoustic-dfa.telemetry/1.0`
> JSON'u basıyor.

## Mimari Kurallar (Ajan Kısıtları)
- **Ortam:** Yalnızca GNU Octave (9.4+) + `octave-signal` paketi. Kapalı kaynak MATLAB toolbox yasak.
- **Kapsam:** Her oturumda yalnızca **tek bir faz** üzerinde çalış. Mevcut çalışan modülleri (`goertzel_power`, `dfa_engine` çekirdeği) gereksiz yere baştan yazma; yalnızca ilgili arayüzleri genişlet.
- **Doğrulama:** Her faz sonunda `make verify` ve `tests/run_tests.m` yeşil geçmeden fazı kapatma.

---

## Mevcut Durum (v0.1 — Tamamlandı)
- [x] MFSK Verici (`tx_modulator.m`) & Raised-cosine rampa & AWGN
- [x] Kanal Bozulma Modeli (`channel_sim.m`: frekans kayması, ppm saat hatası, yankı, jitter)
- [x] Goertzel / FFT DSP Ön Ucu (`dsp_frontend.m`: ±20 Hz arama, adaptif gürültü tabanı)
- [x] Dinamik DFA Motoru (`dfa_engine.m`: SABE/özel protokol, debounce, alarm, JSON çıktı)
- [x] CRC-8/ATM Parmak İzi (`lib/crc8.m`) & IDS Tehdit Sınıflandırması
- [x] Monte Carlo Analizi (`analysis/run_analysis.m`) & Regresyon Testleri & GitHub Actions CI

---

## Faz 1: Gerçek Over-the-Air Payload & Gömülü CRC-8 (Tamamlandı — 2026-12-07)
**Hedef:** CRC-8'i yalnızca gözlenen dizinin parmak izi olmaktan çıkarıp, hava boşluğundan taşınan gerçek veri yükünün (payload) bütünlük doğrulamasına dönüştürmek.
- [x] `config.m`: 16-ary (nibble) veri alfabesi (`0-9A-F`) + `S`/`Z` kontrol tonları; çerçeve formatı `[START] + [PAYLOAD (2N sembol)] + [CRC8 (2 sembol)] + [END]`; `config(..., 'frame')` ile 18 tonlu fiziksel katman ve lineer çerçeve DFA'sı.
- [x] `lib/frame_encode.m` + `tx_modulator.m`: Ham byte/hex/ASCII payload'u nibble sembollerine kodlar ve payload baytları üzerinden hesaplanan CRC-8'i 2 sembol olarak çerçeveye ekler.
- [x] `dfa_engine.m`: `q_accept` öncesinde burst segmentasyonu ile payload sembollerini tamponlar, alıcıda CRC-8'i yeniden hesaplar, iletilen CRC ile karşılaştırır; uyuşmazlıkta `integrity_error`, yapısal bozulmada `frame_format_error` alarmı üretir. Tehdit sınıfı `tampered`/`authorized`/`unauthorized`.
- [x] `tests/run_tests.m`: Sembol bozulması enjekte edilen paketin `integrity_error` ile reddedildiğini, bozulmamış paketin kabul edildiğini, tekrar eden nibble'ların korunduğunu, format hatasının yakalandığını ve gürültüde yanlış kabul olmadığını doğrulayan testler.
- [x] Doğrulama: `make verify` + `tests/run_tests.m` yeşil; çerçeve modu duyulabilir/ultrasonik profillerde −12 dB'e kadar `ACCEPT` + `integrity_ok`; kanal bozulmalarında (frekans/saat kayması + yankı) bütünlük korunur.

## Faz 2: Senkronizasyon & Preamble (Başlangıç Tespiti) (Tamamlandı — 2026-12-07)
**Hedef:** Sabit başlangıç noktası varsayımını kaldırıp, rastgele sessizlik/gürültü sonrasında gelen paketi otomatik yakalamak.
- [x] `config.m` & `tx_modulator.m`: Paket başına Barker-benzeri frekans preamble dizisi (`P1-P2-P1` = `P Q P`) eklendi; fiziksel alfabe 20 tona genişletildi ve `frame_encode.tx_symbol_string` iletim dizisi üretildi.
- [x] `dsp_frontend.m`: `lib/detect_preamble.m` + `lib/burst_segment.m` ile burst ekseninde kayan pencere senkronizasyon kilidi yazıldı; kilit zamanı, START hizası ve ön gecikme `info.sync` altında raporlanıyor.
- [x] `dfa_engine.m`: START, preamble'in hemen ardındaki burst'tan hizalanıyor; `report.sync` telemetrisi ve `sync.require` ile zorunlu-preamble reddi eklendi.
- [x] `tests/run_tests.m`: 0–2 s rastgele başlangıç gecikmeli sinyallerde `6/6` (`%100`) paket yakalama, yanlış senkron olmaması ve zorunlu preamble reddi testleri eklendi.
- [x] Doğrulama: `make verify` + `tests/run_tests.m` yeşil; `lock_found=1`, `capture=6/6`, −12 dB'e kadar bütünlük korunuyor.

## Faz 3: Gerçek Akustik Loopback & Donanım Doğrulaması (Tamamlandı — 2026-12-07)
**Hedef:** Simülasyondan çıkıp fiziksel hoparlör-mikrofon döngüsünde (air-gap) test yapmak.
- [x] `tools/loopback_test.m`: `sim` (sentetik + rastgele ön gecikme + kanal), `file` (WAV, fs yeniden örnekleme) ve `live` (`audiorecorder` + hoparlör) modlarını tek CLI aracında birleştirdi; `dsp_frontend -> dfa_engine` hattını çalıştırıp `out/loopback/loopback_report.json` telemetrisi üretiyor. Ses aygıtı yoksa uyarı verip `sim`'e düşüyor.
- [x] `tools/calibrate_noise.m`: Oda gürültüsünü WAV/mikrofon/sentetik kaynaktan okuyup RMS, crest, bant tabanı, ton/floor oranı ve saf gürültüdeki `prominence`/`peak_fraction` p99 değerlerini ölçüyor; `min_prominence_db`, `min_peak_fraction`, `floor_margin_db` önerileri ve `[8..-12] dB` SNR taraması üretiyor.
- [x] `lib/burst_segment.m`: Gerçek oda yankısı sembol guard'ını doldurup ardışık aynı nibble'ları tek uzun burst'e birleştirdiğinde, `(symbol_dur + guard_dur)` periyodundan belirgin uzun koşuları zamanlamaya göre yeniden böler; `DEADBEEF` içindeki `EE` akustik kayıtta korunur.
- [x] `analysis/run_analysis.m`: Kanonik AWGN geçişine ek olarak frekans kayması + saat hatası + yankı + jitter içeren ikinci Monte Carlo geçişi eklendi; `detection_analysis_channel.csv`, JSON `channel_pass` ve karşılaştırmalı PNG eğrisi üretiliyor.
- [x] `config.m`: `cfg.loopback.*` ve `cfg.analysis.channel*` parametreleri eklendi; sürüm `1.4.0`.
- [x] `tests/run_tests.m`: Sim ve dosya loopback'te `ACCEPT` + sync + JSON, kalibrasyon önerilerinin mevcut eşiklerin altına düşmemesi, kanal geçişli Monte Carlo ve akustik guard dolması (birleşik tekrarlı nibble) regresyonu eklendi.
- [x] Doğrulama: `make test` / `make verify` yeşil; `loopback sim=ACCEPT`, `file=ACCEPT`; kalibrasyon önerileri üretiliyor; `mc_channel=[1 1]`; CI run `47710593702` başarılı. Gerçek donanım doğrulaması (Smartlink GK60 Pro USB mikrofon + PCH analog hoparlör, source %150 / sink %100): `loopback live=ACCEPT payload=DEADBEEF CRC=OK`, `sync=1`, `236/515` tonlu çerçeve; düzeltme sonrası CI run `47713130793` başarılı.

## Faz 4: Diğer Projelerle Köprü (JSON / CLI Entegrasyonu) (Tamamlandı — 2026-12-07)
**Hedef:** Motoru otonom ajan veya güvenlik izleme altyapılarına bağlanabilir hale getirmek.
- [x] `tools/cli_listen.m`: Tek komutla WAV (`file`) veya canlı mikrofon kaydı (`live`/`auto`) okuyup `dsp_frontend -> dfa_engine` hattını çalıştırıyor; stdout'a yalnızca tek satır `acoustic-dfa.telemetry/1.0` JSON'u basıyor. İnsan-okur log yok; hata durumunda `ok=false`, `status="ERROR"`, `error`/`error_id` alanlarıyla yine geçerli tek satır JSON üretiliyor ve canlı modda sahte simülasyona düşülmüyor.
- [x] `cli_listen` seçenekleri: `mode`, `input`, `profile`, `duration`, `json_out`, `wav_out`, `report_out`, `fail_on_error`; aynı anda tek satır stdout + isteğe bağlı tam `dfa_engine` raporu.
- [x] `config.m`: sürüm `1.5.0`; `Makefile`: `listen` (`FILE=...`) ve `listen-live` (`DURATION=...`) hedefleri.
- [x] `tests/run_tests.m`: ACCEPT WAV'ında tek satır JSON + schema + payload + sync, yalnızca gürültüde `IDLE`, geçersiz yolda `ok=false` hata JSON'u ve `json_out` dosya eşliği testleri eklendi.
- [x] Doğrulama: `make test` / `make verify` yeşil; `cli: file=ACCEPT noise=IDLE error=1 | oneline=1`; çıktı stdout'u tam olarak bir satır. CI run `47711928498` başarılı. Gerçek mikrofonla canlı `cli_listen` (TX `paplay` ile hoparlörden) `status=ACCEPT`, `payload=DEADBEEF`, `crc8_match=true`, `source=microphone` verdi; tek satır JSON sözleşmesi doğrulandı.

---

## Takip Kayıtları
| Tarih | Faz | Durum | Not |
|---|---|---|---|
| 2026-12-07 | v0.1 | Tamamlandı | Baseline commit `cf33c4c`; CI ve regresyon testleri yeşil. |
| 2026-12-07 | Faz 1 | Tamamlandı | 16-ary payload çerçevesi + gömülü CRC-8; `make verify` yeşil, −12 dB'e kadar `integrity_ok`. |
| 2026-12-07 | Faz 2 | Tamamlandı | `PQP` preamble + kayan pencere senkronizasyonu; `capture=6/6`, `make verify` yeşil. |
| 2026-12-07 | Faz 3 | Tamamlandı | Sim/file loopback + oda gürültüsü kalibrasyonu + kanal geçişli Monte Carlo; `make verify` yeşil, CI `47710593702`/`47713130793` başarılı. Gerçek USB mikrofon + dahili hoparlör canlı döngü: `ACCEPT`, `DEADBEEF`, CRC OK; akustik birleşik tekrarlı nibble regresyonu eklendi. |
| 2026-12-07 | Faz 4 | Tamamlandı | `cli_listen` tek satır JSON telemetrisi (file/live/auto, hata sözleşmesi, isteğe bağlı dosya çıktıları); `make verify` yeşil, CI `47711928498` başarılı; sürüm `1.5.0`; gerçek mikrofon canlı kayıt `ACCEPT`/`DEADBEEF`. |
