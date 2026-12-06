# PLAN.md — acoustic-dfa-engine Yol Haritası

> **Yaşayan yol haritası:** Bu dosya projenin faz takibini tutar. Her faz
> tamamlandığında checkbox'lar güncellenir ve `make verify` / CI sonucu buraya
> not edilir.
>
> **Mevcut baseline (2026-12-07):** commit `cf33c4c`, GitHub Actions
> `octave-ci` başarılı, `make test` → `ALL TESTS PASSED`, duyulabilir ve
> ultrasonik profiller → `ACCEPT`.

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

## Faz 1: Gerçek Over-the-Air Payload & Gömülü CRC-8 (Sıradaki Adım)
**Hedef:** CRC-8'i yalnızca gözlenen dizinin parmak izi olmaktan çıkarıp, hava boşluğundan taşınan gerçek veri yükünün (payload) bütünlük doğrulamasına dönüştürmek.
- [ ] `config.m`: Veri alfabesi (örn. 4-bit nibble veya 8-sembollü MFSK) ve çerçeve formatı (`[SYNC/START] + [PAYLOAD (N sembol)] + [CRC8 (2 sembol)] + [END]`) tanımla.
- [ ] `tx_modulator.m`: Verilen ham byte/hex payload'u sembol dizisine kodla ve sonuna hesaplanan CRC-8 sembollerini ekle.
- [ ] `dfa_engine.m`: `q_accept` öncesinde payload sembollerini tamponla (buffer), alıcıda CRC-8 hesapla ve iletilen CRC sembolleriyle karşılaştır (uyuşmazlıkta `integrity_error` alarmı üret).
- [ ] `tests/run_tests.m`: Bit/sembol bozulması enjekte edilen paketin DFA tarafından yakalandığını doğrulayan test ekle.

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
| — | Faz 1 | Bekliyor | Sıradaki çalışma: payload + gömülü CRC-8. |
| — | Faz 2 | Bekliyor | Faz 1 tamamlanmadan başlanmayacak. |
| — | Faz 3 | Bekliyor | Donanım/loopback gereksinimi var. |
| — | Faz 4 | Bekliyor | JSON telemetri arayüzü. |
