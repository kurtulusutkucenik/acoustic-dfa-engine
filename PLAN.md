# PLAN.md — acoustic-dfa-engine Yol Haritası

> **Yaşayan yol haritası:** Bu dosya projenin faz takibini tutar. Her faz
> tamamlandığında checkbox'lar güncellenir ve `make verify` / CI sonucu buraya
> not edilir.
>
> **Mevcut durum (2026-12-07):** v0.1 baseline (`cf33c4c`) + Faz 1 payload
> çerçevesi tamamlandı. `make verify` → `ALL TESTS PASSED`; duyulabilir ve
> ultrasonik profiller `ACCEPT`; çerçeve modu payload + CRC-8 bütünlük
> doğrulaması ile çalışıyor.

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

## Faz 2: Senkronizasyon & Preamble (Başlangıç Tespiti)
**Hedef:** Sabit başlangıç noktası varsayımını kaldırıp, rastgele sessizlik/gürültü sonrasında gelen paketi otomatik yakalamak.
- [ ] `config.m` & `tx_modulator.m`: Paket başına belirgin bir Barker-benzeri frekans preamble dizisi (örn. `P1-P2-P1`) ekle.
- [ ] `dsp_frontend.m`: Kayıt başındaki rastgele gecikmeleri (0–2 sn) tolere edecek kayan pencere (sliding window) senkronizasyon kilidi yaz.
- [ ] `tests/run_tests.m`: Rastgele başlangıç gecikmeli sinyallerde %100 paket yakalama testi ekle.

## Faz 3: Gerçek Akustik Loopback & Donanım Doğrulaması
**Hedef:** Simülasyondan çıkıp fiziksel hoparlör-mikrofon döngüsünde (air-gap) test yapmak.
- [ ] `tools/loopback_test.m`: Mikrofondan gerçek zamanlı veya kısa tamponlu (chunked) kayıt alıp `dsp_frontend` -> `dfa_engine` hattına besleyen CLI aracı yaz.
- [ ] Gerçek oda gürültüsü profilini kaydedip `channel_sim.m` eşiklerini kalibre et.
- [ ] `analysis/run_analysis.m`: Kanal bozulmalarını (frekans kayması + yankı) Monte Carlo döngüsüne dahil et.

## Faz 4: Diğer Projelerle Köprü (JSON / CLI Entegrasyonu)
**Hedef:** Motoru otonom ajan veya güvenlik izleme altyapılarına bağlanabilir hale getirmek.
- [ ] `cli_listen.m`: Tek komutla WAV veya canlı kayıt okuyup stdout'a yalnızca tek satır standart JSON telemetrisi basan sessiz (headless) çalışma modu ekle.

---

## Takip Kayıtları
| Tarih | Faz | Durum | Not |
|---|---|---|---|
| 2026-12-07 | v0.1 | Tamamlandı | Baseline commit `cf33c4c`; CI ve regresyon testleri yeşil. |
| 2026-12-07 | Faz 1 | Tamamlandı | 16-ary payload çerçevesi + gömülü CRC-8; `make verify` yeşil, −12 dB'e kadar `integrity_ok`. |
| — | Faz 2 | Sıradaki | Preamble + kayan pencere senkronizasyonu; Faz 2'ye Faz 1 onayıyla başlanacak. |
| — | Faz 3 | Bekliyor | Donanım/loopback gereksinimi var. |
| — | Faz 4 | Bekliyor | JSON telemetri arayüzü. |
