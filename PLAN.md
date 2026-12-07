# PLAN.md — acoustic-dfa-engine Yol Haritası

> **Yaşayan yol haritası:** Bu dosya projenin faz takibini tutar. Her faz
> tamamlandığında checkbox'lar güncellenir ve `make verify` / CI sonucu buraya
> not edilir.
>
> **Mevcut durum (2026-12-07):** v0.1 baseline (`cf33c4c`) + Faz 1 payload
> çerçevesi + Faz 2 preamble senkronizasyonu + Faz 3 akustik loopback ve
> oda gürültüsü kalibrasyonu + Faz 4 headless CLI/JSON telemetrisi + Faz 5
> saha güvenilirliği tamamlandı. **v1.6.0 (Faz 6)** ile kimlik doğrulamalı
> çerçeve (`SEQ_NUM + HMAC-SHA-256 MAC_TAG + CRC-8`), anti-replay penceresi
> ve kayan ring buffer/JSONL streaming dinleyici eklendi.
> Faz 5'in 1. ve 2. adımı da tamamlandı: tekrarlı canlı test altyapısı
> (`loopback_test` `repeat`/`random` payload + özet rapor) ve `tools/`
> altındaki Python analiz yardımcıları hazır. 15 koşuluk ilk saha matrisinde
> USB ses cihazı dropout'ları DFA tarafından yanlışlıkla `ACCEPT` sayıldı;
> RX tepe genliği tabanlı kayıt-sağlığı kontrolü (`MIN_PEAK`) eklendi.
> Düzeltme sonrası matris `15/15 ACCEPT` verse de RX doygundu; clip tanılaması
> ve `MAX_CLIP` hard gate'i eklendi. Temiz %60 kazançla 2026-12-07 matrisi
> `15/15 ACCEPT`, `capture=15/15`, `clip=0.000`, CRC-8 OK verdi. Aynı sembolün
> kısa tespit boşluğuyla ikiye bölünmesini birleştiren `burst_segment`
> düzeltmesi de eklendi.
> `make verify` → `ALL TESTS PASSED`; duyulabilir ve ultrasonik profiller
> `ACCEPT`; çerçeve modu payload + CRC-8 + HMAC bütünlük/kimlik doğrulaması
> ile çalışıyor ve 0–2 s rastgele başlangıç gecikmesinden sonra paketi
> otomatik yakalıyor.
> `tools/loopback_test.m` sim/file/live modlarında aynı alıcı hattını
> çalıştırıyor; gerçek USB mikrofon + dahili hoparlör döngüsünde
> `ACCEPT`/`DEADBEEF`/CRC-8 OK alındı. `tools/calibrate_noise.m` oda
> gürültüsüne göre eşik öneriyor; Monte Carlo analizi kanal bozulmalarını da
> kapsıyor.
> `tools/cli_listen.m` WAV veya canlı kaydı `dsp_frontend -> dfa_engine`
> hattına verip normal modda tek satır JSON; `--stream` modunda her benzersiz
> paket için tek satır JSONL üretiyor.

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

## Faz 5: Saha Güvenilirliği — Tekrarlı Canlı Test (Tamamlandı — 2026-12-07)
**Hedef:** Tek bir başarılı canlı ölçümü tekrarlanabilir bir başarı oranına dönüştürmek; protokolü veya eşikleri büyütmeden önce saha verisi toplamak.

**Adım 1 — test altyapısı (tamamlandı):**
- [x] `tools/analyze_pair.py` ve `tools/spectrum_time.py`, `/tmp` altından `tools/` altına taşındı; TX/RX korelasyonu, offset, RMS/tepe/clip ve zaman-frekans özeti aynı komutlarla alınabiliyor.
- [x] `tools/loopback_test.m`: `'repeat', N` ile her tekrarı ayrı TX/RX olarak koşuyor; `'payload', 'random'` ile tekrar başına 4 bayt rastgele payload üretiyor. Üst seviye raporda `repeat`, `attempts`, `accepted_count`, `success_rate`, `payload_mode`, `payloads`, `trials` ve `status` (`ACCEPT`/`PARTIAL`/`REJECT`) bulunuyor.
- [x] Tekrar artefaktları: ilk N-1 koşu `_trialNN` sonekli WAV/engine JSON, son koşu standart `loopback_*` adları; `file` modunda `repeat>1` ve `random` payload açık hata veriyor.
- [x] `Makefile`: `REPEAT`, `PAYLOAD`, `FALLBACK`, `MIN_PEAK`, `MAX_CLIP` değişkenleri; `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05` tek satırlık canlı matris komutu.
- [x] `tools/loopback_test.m` kayıt-sağlığı: canlı tekrarlarda tek `audiorecorder` yeniden kullanılıyor ve ilk kayıttan önce `recorder_warmup_sec` kadar ısınma yapılıyor. Her trial'da RX `peak`/`rms` ölçülüp `min_peak` (varsayılan `0.02`) ile karşılaştırılıyor; DFA `ACCEPT` dese bile düşük seviyeli trial `status=REJECT`, `threat_level=low_level` oluyor. `dfa_status`/`dfa_accepted` ayrı alanlarda korunuyor; `MIN_PEAK=0` kontrolü kapatıyor. Doygunluk `capture.clip_fraction`/`capture.clipped` ile raporlanıyor; `max_clip_fraction` (varsayılan `0.05`) aşılırsa trial `status=REJECT`, `threat_level=saturated` oluyor; `MAX_CLIP=1` gate'i kapatıyor.
- [x] `tests/run_tests.m` §13: 3 tekrarlı sim + rastgele payload; trial sayısı, payload formatı, `accepted_count`, `success_rate`, `ACCEPT`, `capture_ok_count` ve JSON `trials` dizisi doğrulanıyor. Ek olarak varsayılan/override `min_peak`, 1e-3 ölçekli düşük RX WAV'ında `DFA=ACCEPT` iken `trial=REJECT`, `MIN_PEAK=0` ile kontrolün kapanması; doygun WAV'da `MAX_CLIP` reddi ve `MAX_CLIP=1` ile kapanması test ediliyor.
- [x] `lib/burst_segment.m`: aynı sembolün 2 çerçevelik kısa tespit boşluğuyla ikiye bölünmesi tek burst'e birleştiriliyor; gerçek guard aralığı olan tekrar eden nibble'lar ayrı kalıyor (§9j). Repeat özetine `dfa_status`, `dfa_reasons`, `capture_reasons`; trial'a `dfa_reason`/`dfa_alarms` eklendi.
- [x] `dfa_engine.m`: START sonrasında tek bir sahte burst (ör. sembol geçişinde kısa parazit) nedeniyle kayan çerçeve için CRC-8 doğrulamalı tek-burst resync eklendi. Yalnızca tam veri + CRC + END tutan benzersiz aday kabul edilir; kurtarma `frame_resync_warning` ve `resync` telemetrisiyle raporlanır. Spurious-burst, bozuk-payload ve gözlenen `...E C A...` canlı vakası için regresyon testleri eklendi.
- [x] `tools/loopback_test.m`: canlı modda geçici `low_rx_peak`/`empty_rx` veya DFA çerçeve hatasında `cfg.loopback.live_retry_count` (varsayılan `1`) kadar retry; her deneme aynı `min_peak`/clip gate'ine tabidir, clip retry edilmez. Başarısız deneme RX/engine dosyaları `_attemptNN` sonekiyle korunur; raporda `live_attempts`, `live_retry_count`, `capture_initial`, `dfa_initial`, `resync_count` bulunur.
- [x] Doğrulama: `make test` yeşil (`loopback repeat: trials=3 accepted=3 status=ACCEPT random=random capture=3/3`; `low-rx: dfa=ACCEPT trial=REJECT capture=0 ... | off=ACCEPT`; `clip: fraction=0.160 gate=0.050 capture_ok=0 threat=saturated | off=ACCEPT`); `make verify` → `EXIT:0`, `ALL TESTS PASSED`, duyulabilir ve ultrasonik profiller `ACCEPT`. Canlı sessiz kayıt denemesi `peak=0.0000` ile `REJECT` verdi ve ses seviyeleri değişmedi.

**Adım 2 — 15 tekrarlı canlı saha matrisi (düzeltme sonrası koşuldu — 2026-12-07):**
- [x] İlk 15 koşu alındı; ancak USB ses cihazı bazı trial'larda resetlendi ve RX neredeyse sıfıra düştü. DFA göreli eşikleri bu artığı çözebildiği için rapor yanıltıcı biçimde `15/15 ACCEPT` gösterdi. Kayıtlarda trial 13 `peak=0.0106`, trial 14 `0.0080`, final `0.0091`; yeni `min_peak=0.02` ile aynı WAV'ların tekrar oynatımı `12/15 ACCEPT`, 3 `REJECT/low_level` verdi.
- [x] Kök neden kodda ses seviyesi düşürme olmadığı, cihazın reset/dropout yaşadığı şeklinde belirlendi; tek `audiorecorder` + `min_peak` tabanlı kayıt-sağlığı kontrolü eklendi. 3 turluk sessiz canlı koşu tek recorder'ın yeniden kullanıldığını (`duration≈3.0 s`/trial, cihaz hatası yok) ve tüm turların `REJECT/low_level` olduğunu doğruladı.
- [x] Düzeltme sonrası `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02` koşuldu: `15/15 ACCEPT`, `capture=15/15`, `fallback_from=''`; 15 rastgele payload'ın tamamı CRC-8 OK. `alarm_count=12` yalnızca `frame_format_warning: N trailing burst(s) after END` uyarılarından geliyor; integrity/CRC sonucunu etkilemiyor.
- [x] Artefaktlar `out/loopback/` altında; ayrıca `/tmp/loopback_live_15trial_20261207_110520/`, `/tmp/loopback_live_clipgate_20261207_111343/`, `/tmp/loopback_live_clean_20261207_112639/` (12/15, merge öncesi) ve `/tmp/loopback_live_clean15_20261207_113106/` (final 15/15) altına kopyalandı. 15 trial'ın tamamı gerçek `live` modda koştu, simülasyona fallback olmadı.
- [x] Doygunluk bulgusu: aynı canlı koşuda source %147 / sink %150 ile RX doygun. Tüm WAV'larda `peak≈1.00003`, örneklerin `%20.8–36.5`'i `>=0.999`. Clip tanılaması eklendikten sonra aynı kazançla tekrar koşuldu: görünürde `15/15 ACCEPT`, fakat `capture_clip_max=0.277`, 15/15 trial `clipped`, `alarm_count=14` (yine yalnızca trailing burst). `max_clip_fraction=0.05` hard gate'i eklendi; son canlı WAV'ın yeni kodla replay'i `status=REJECT`, `threat_level=saturated`, `clip=0.237` verdi; aynı kazançla yeni koşu da `0/15 REJECT` verecek.
- [x] Temiz kazanç doğrulaması (source/sink %60): `make loopback-live DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05` → `15/15 ACCEPT`, `capture=15/15`, `peak 0.2202–0.2281`, `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, CRC-8 OK; 15 payload TX dizisiyle eşleşti. `alarm_count=2` yalnızca T07/T15 trailing-burst uyarısı. Aynı kazançla ilk koşuda `12/15` alınmıştı; T09 kısa-boşluk birleştirmesiyle replay'de `ACCEPT` oldu, T02/T08 eksik-sembol hataları yeni koşuda düzeldi.
- [x] Retry/resync sonrası son canlı matris (2026-12-07): `15/15 ACCEPT`, `capture=15/15`, `peak 0.1127–0.1975`, `capture_clip_max=0.000/0.050`, `dfa_status=ACCEPT`, `integrity=1`, `crc8=1`. İlk trial `low_rx_peak 0.0114 < 0.0200` ile reddedildi; `live_retry_count=1` kapsamında yeniden denendi ve aynı gate ile `ACCEPT` oldu (`live_retry=1/15`, capture=1, dfa=0). Diğer 14 trial tek denemede geçti; `resync_count=0`; `alarm_count=11` yalnızca `N trailing burst(s) after END` uyarısı.
- [x] Sonuçlar README/PLAN'a işlendi; başarı oranı protokol/eşik değişikliği gerektirmiyor. Gelecekte tekrarlanabilirlik için canlı matris birden çok koşu ve artefakt replay'i ile değerlendirilmeli.

## Faz 6: Kriptografik Kimlik Doğrulama & Sürekli Dinleme (v1.6.0 — Tamamlandı, 2026-12-07)
**Hedef:** CRC-8 taşıma bütünlüğünün üzerine paylaşılan anahtarla kimlik doğrulama, tekrar saldırısı koruması ve kesintisiz JSONL dinleme eklemek.

**Kimlik doğrulama ve anti-replay:**
- [x] `config.m`: sürüm `1.6.0`; `cfg.security.psk_hex` (varsayılan test anahtarı), `mac_bytes=2`, `anti_replay_window=64`, `anti_replay_enabled=true`; `cfg.frames.*` ve üst seviye `cfg.psk_hex`/`cfg.anti_replay_window` kısayolları eklendi.
- [x] Çerçeve formatı `[PREAMBLE(PQP)] + [START] + [SEQ_NUM(2 sembol)] + [PAYLOAD(2N)] + [MAC_TAG(2M)] + [CRC8(2)] + [END]` olarak güncellendi. `frame_encode` SEQ/MAC alanlarını, `tx_modulator` `'seq_num'`/`'psk_hex'`/`'mac_bytes'` override'larını destekliyor.
- [x] `lib/sha256.m`, `lib/hmac_sha256.m`, `lib/auth_tag.m`: harici/kapalı kütüphane olmadan FIPS 180-4 SHA-256 ve RFC 4231 HMAC-SHA-256; `MAC_TAG = HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)[1:mac_bytes]`.
- [x] CRC-8 artık `SEQ_NUM || PAYLOAD || MAC_TAG` üzerinden hesaplanıyor. `dfa_engine` sırası **CRC-8 → HMAC → anti-replay**; CRC hatası `integrity_error`, HMAC hatası `auth_failed`, eski/aynı SEQ `replay_attack` alarmı ve `unauthorized` tehdidi üretiyor.
- [x] Anti-replay: kabul edilen son `seq_num` alıcı oturumunda persistent tutulur; 1 baytlık sayaç için mod 256 farkı ve `anti_replay_window` kullanılır. Aynı/eski veya pencere dışı ileri sıra reddedilir; `info.anti_replay_reset` test/izole alıcı için sıfırlar.
- [x] `loopback_test`: her TX denemesinde monoton `seq_num` üretir; trial/retry telemetrisine `sequence_number`, `auth_ok`, `mac_match`, `mac_tag_rx`, `replay` ve özet `auth_ok_count`/`mac_match_count`/`replay_count` eklendi.
- [x] Tek-burst resync adayı artık CRC-8 + HMAC birlikte doğrulanıyor; sahte veya bozuk payload kurtarılamıyor.

**Streaming + JSONL:**
- [x] `tools/cli_listen.m`: `'stream',true` (veya `'mode','stream'`) kayan ring buffer; `window_sec=5.0`, `hop_sec=0.5`, `max_packets`, `jsonl_out`. Dosya modu CI dostu, canlı mod `audiorecorder` ile bloklamadan kesintisiz dinliyor.
- [x] Her benzersiz kabul edilen `seq_num` için stdout'a tek satır JSONL (`fflush`); aynı `seq_num` tekrar basılmıyor; `jsonl_out` dosya eşliği ve hata satırı (`ok=false`) korunuyor.
- [x] `Makefile`: `STREAM=1`, `listen-stream`, `listen-stream-live`, `STREAM_DURATION`, `STREAM_WINDOW`, `STREAM_HOP`, `STREAM_MAX` hedef/değişkenleri eklendi.
- [x] `tests/run_tests.m`: SHA-256/HMAC referans vektörleri; yanlış PSK → `auth_failed`; aynı ve eski SEQ → `replay_attack`; iki paketli WAV'da 2 benzersiz JSONL satırı; aynı SEQ tekrarında dedupe (1 satır); `jsonl_out` dosya eşliği.
- [x] Doğrulama: `make test` → `ALL TESTS PASSED`; `make verify` → `EXIT:0`, duyulabilir ve ultrasonik profiller `ACCEPT`; stream testinde `lines=2 seq=60/61 dedupe_lines=1 jsonl=2`.


---

## Takip Kayıtları
| Tarih | Faz | Durum | Not |
|---|---|---|---|
| 2026-12-07 | v0.1 | Tamamlandı | Baseline commit `cf33c4c`; CI ve regresyon testleri yeşil. |
| 2026-12-07 | Faz 1 | Tamamlandı | 16-ary payload çerçevesi + gömülü CRC-8; `make verify` yeşil, −12 dB'e kadar `integrity_ok`. |
| 2026-12-07 | Faz 2 | Tamamlandı | `PQP` preamble + kayan pencere senkronizasyonu; `capture=6/6`, `make verify` yeşil. |
| 2026-12-07 | Faz 3 | Tamamlandı | Sim/file loopback + oda gürültüsü kalibrasyonu + kanal geçişli Monte Carlo; `make verify` yeşil, CI `47710593702`/`47713130793` başarılı. Gerçek USB mikrofon + dahili hoparlör canlı döngü: `ACCEPT`, `DEADBEEF`, CRC OK; akustik birleşik tekrarlı nibble regresyonu eklendi. |
| 2026-12-07 | Faz 4 | Tamamlandı | `cli_listen` tek satır JSON telemetrisi (file/live/auto, hata sözleşmesi, isteğe bağlı dosya çıktıları); `make verify` yeşil, CI `47711928498` başarılı; sürüm `1.5.0`; gerçek mikrofon canlı kayıt `ACCEPT`/`DEADBEEF`. |
| 2026-12-07 | Faz 5 | Tamamlandı | Adım 1-2 tamamlandı: Python analiz araçları `tools/` altında; `loopback_test` `repeat`/`random` payload + özet `trials` raporu; `MIN_PEAK` kayıt-sağlığı ve `MAX_CLIP` doygunluk gate'i eklendi. Tek-burst CRC-8 resync ve canlı `live_retry_count` retry telemetrisi eklendi. Son canlı matris `15/15 ACCEPT`, `capture=15/15`, `clip=0.000`, CRC-8 OK (`live_retry=1/15`, `resync=0`); T09 kısa-boşluk birleştirmesi replay'de doğrulandı. `make test` / `make verify` yeşil. |
| 2026-12-07 | Faz 6 / v1.6.0 | Tamamlandı | HMAC-SHA-256 kimlik doğrulama (`auth_failed`), 1 baytlık anti-replay penceresi (`replay_attack`), `[SEQ + PAYLOAD + MAC + CRC8]` çerçevesi ve kayan ring buffer/JSONL streaming (`listen-stream`, `listen-stream-live`) eklendi. `make verify` yeşil; stream testi `lines=2 seq=60/61 dedupe_lines=1 jsonl=2`. |
