# Hava Boşluklu Sistemlerde Akustik Gizli Kanalı DFA ile Doğrulamak

> **Makale taslağı — acoustic-dfa-engine v1.6.0**
>
> Bu yazı, hoparlör ve mikrofon arasındaki akustik kanalı bir araştırma
> laboratuvarında modelleyen, alıcı tarafında deterministik sonlu otomata
> (DFA) ile protokol doğrulaması yapan açık kaynak bir projeyi anlatır.
> Çalışma yalnızca kendi cihazlarımızda, yetkili laboratuvar ve eğitim
> ortamlarında yürütülmüştür. Üçüncü kişilere ait sistemlerde gizli veri
> taşımak veya izinsiz sinyal enjekte etmek yasal ve etik değildir.

Hava boşluğu (air gap), bir sistemin fiziksel olarak ayrı tutulduğu anlamına
gelir; ancak bu, çevresinde sinyal üretmediği veya algılamadığı anlamına
gelmez. Hoparlör, mikrofon, fan, güç kaynağı ve hatta titreşen bir masa bile
akustik bir kanalın parçası olabilir. Savunma tarafında sorulması gereken soru
şudur: **Ortamda kasıtlı bir akustik veri taşıma girişimi varsa bunu nasıl
görünür, ölçülebilir ve sınıflandırılabilir hale getirebiliriz?**

`acoustic-dfa-engine`, bu soruya uçtan uca bir laboratuvar hattıyla yaklaşıyor:
MFSK tabanlı bir verici, gerçekçi bir akustik kanal modeli, Goertzel/FFT DSP ön
ucu, DFA protokol motoru, CRC-8 + HMAC-SHA-256 doğrulaması, anti-replay
penceresi ve JSON/JSONL telemetrisi. Proje GNU Octave 8.4+ ile çalışıyor;
harici kapalı kutu bir kriptografi veya DSP kütüphanesi kullanmıyor.

## Sistem bir bakışta

Sinyal hattı dört ana katmandan oluşuyor:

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

Temel fikir şu: alıcı yalnızca “sinyal var mı?” diye bakmıyor. Sinyalin
**hangi frekans sembollerini hangi sırada** taşıdığını çıkarıyor, bu diziyi
sonlu bir otomata ile protokol açısından doğruluyor ve ardından taşıma
bütünlüğü ile kaynak kimliğini kontrol ediyor. Böylece “gürültü”, “rastgele
ton”, “yanlış protokol” ve “yetkisiz ama geçerli görünen paket” birbirinden
ayrılabiliyor.

## Fiziksel katman: iki profil, aynı DSP hattı

Projede aynı protokol iki farklı frekans planıyla çalıştırılıyor:

| Parametre | Duyulabilir profil | Ultrasonik profil |
|---|---|---|
| Sembol frekansları (S/A/B/E) | 1.20 / 1.50 / 1.80 / 2.10 kHz | 18.00 / 18.30 / 18.60 / 18.90 kHz |
| Örnekleme | 44.1 kHz | 44.1 kHz |
| Sembol süresi | 90 ms | 90 ms |
| Guard silence | 80 ms | 80 ms |
| Analiz penceresi | 1470 örnek / 33.3 ms | 1470 örnek / 33.3 ms |
| Hop | 490 örnek / 11.1 ms | 490 örnek / 11.1 ms |
| Varsayılan SNR | 8 dB AWGN | 8 dB AWGN |

1470 örneklik pencere, 44.1 kHz’de 30 Hz’lik bin aralığı veriyor. 300 Hz
aralıklı tonlar Hamming ana lobundan rahatça ayrılıyor. Guard süresinin analiz
penceresinden büyük tutulması, sembol geçişlerinde aynı çerçevenin iki komşu
tonu birlikte görmesini engelliyor. Her tonun kenarına 5 ms raised-cosine rampa
uygulanıyor; böylece klik ve spektral sızıntı azalıyor.

Alıcı tarafında Goertzel bankası her hedef frekansın ±20 Hz çevresini 10 Hz
adımlarla tarıyor. Bu, osilatör uyumsuzluğunu ve hafif Doppler kaymasını tolere
ediyor. Alternatif olarak `cfg.rx.method = 'fft'` ile aynı karar mantığı FFT
binleri üzerinden çalıştırılabiliyor. Ton kararı yalnızca mutlak bir eşiğe
değil; `prominence_db`, `peak_fraction` ve uyarlanabilir gürültü tabanına dayalı
`tonal_snr_db` metriklerinin birleşimine bakıyor.

## DFA: “Sinyal var” ile “protokol doğru” arasındaki fark

DFA’nın alfabesi `{S, A, B, E}` ve sessizlik sembolü `N`. Kabul edilen tek
dizi `S A B E`. Durum kümesi:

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

DFA’nın tek başına bir sınıflandırıcıdan farkı, **zaman içindeki geçişleri**
modellemesi. Ardışık aynı tonlar debounce ediliyor; `N` sembolü bu hafızayı
silmiyor, böylece tonlar arasındaki guard boşlukları protokolü bozmuyor.
`min_dwell_frames = 4` altındaki kısa ton koşulları DSP tarafında eleniyor.
`q_accept` sonrasında farklı bir sembol gelirse protokol ihlali sayılıyor ve
alarm üretiliyor. Sonuç deterministik: aynı sembol dizisi ve aynı `cfg`, zaman
damgası dışında her zaman aynı durum/alarm çıktısını veriyor.

## v1.6.0: bütünlük, kimlik doğrulama ve anti-replay

İlk sürümlerde CRC-8 yalnızca gözlenen dizinin parmak iziydi. v1.6.0 ile
çerçeve gerçek bir taşıma birimine dönüştü:

```text
[PQP] + [S] + [SEQ_NUM: 2 sembol] + [PAYLOAD: 2N sembol]
      + [MAC_TAG: 2M sembol] + [CRC8: 2 sembol] + [Z]
```

- `SEQ_NUM` 1 bayttır ve 2 nibble sembolüyle taşınır.
- `MAC_TAG`, `HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)` çıktısının ilk
  `cfg.frames.mac_bytes` baytıdır. Varsayılan 2 bayt, yani 4 semboldür.
- `CRC8`, `SEQ_NUM || PAYLOAD || MAC_TAG` gövdesi üzerinden hesaplanır.
- Alıcı sırası **CRC-8 → HMAC → anti-replay**’dir. CRC hatası
  `integrity_error`, HMAC hatası `auth_failed`, aynı/eski `SEQ_NUM`
  `replay_attack` alarmı üretir.

Buradaki MAC kırpılmıştır; 16 bitlik bir etiket, eğitim ve gözlem amaçlı bu
prototipte yanlış anahtarı ve sembol bozulmasını görünür kılmak için yeterlidir,
ancak üretim sınıfı bir kimlik doğrulama mekanizması değildir. Gerçek bir sistemde
daha uzun MAC, anahtar yönetimi ve replay penceresinin kalıcı depolanması gerekir.

Anti-replay tarafında her kabul edilen `SEQ_NUM` alıcı oturumunda saklanıyor.
1 baytlık sayaç için mod 256 ileri farkı kullanılıyor; varsayılan
`anti_replay_window = 64`. Aynı veya pencerenin dışında kalmış eski bir sıra
numarası reddediliyor. Böylece aynı geçerli paketin tekrar oynatılması
`replay_attack` olarak sınıflandırılıyor.

Tehdit sınıflandırması da bu katmanlarla birlikte genişledi:
`clear`, `authorized`, `unauthorized`, `suspicious` ve `tampered`. Loopback
tarafında ayrıca düşük seviyeli kayıt (`low_level`) ve doygun kayıt
(`saturated`, `mixed`) sağlık kontrolleri bulunuyor.

## Görsel 1: duyulabilir spektrogram ve DFA geçişi

![Duyulabilir akustik kanal: zaman sinyali, spektrogram ve DFA durum izi](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/audible-spectrogram-dfa.png)

*Şekil 1 — Duyulabilir profil (S/A/B/E = 1.20/1.50/1.80/2.10 kHz). Üst panel
gürültülü zaman sinyalini, orta panel STFT spektrogramını ve hedef tonları,
alt panel ise DFA durum izini gösteriyor. Yeşil `o`, `q_accept` durumuna geçişi
işaretliyor; rapor `status=ACCEPT`, `observed=SABE`, `alarms=0`.*

Grafik, projenin neden yalnızca bir spektrogram aracı olmadığını da özetliyor:
Orta panelde dört ayrı ton bloğu net biçimde görülüyor, alt panelde ise bu
blokların sırası `q0 → q1 → q2 → q3 → q_accept` olarak ilerliyor. Gürültü
içinde tek tek tonlar görünse bile DFA, sıra ve süre kurallarına uymayan
sembolleri kabul etmiyor.

## Görsel 2: ultrasonik simülasyon raporu

![Ultrasonik akustik kanal: zaman sinyali, spektrogram ve DFA durum izi](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/ultrasonic-simulation-report.png)

*Şekil 2 — Aynı protokolün ultrasonik profil karşılığı (S/A/B/E =
18.00/18.30/18.60/18.90 kHz). Spektrogramın dikey ekseni 17.5–19.5 kHz
aralığına yakınlaştırılmış; DFA izi yine `SABE` dizisini `ACCEPT` ile
tamamlıyor.*

Ultrasonik profil, aynı DSP ve DFA hattının frekans planı değiştirilerek
yeniden kullanılabildiğini gösteriyor. Dedektör tarafında bu, tek bir algoritma
ailesinin farklı bantlara uyarlanabileceği anlamına geliyor. Ancak gerçek
donanımda mikrofonun ve hoparlörün ultrasonik banttaki frekans yanıtı, odanın
yankı süresi ve örnekleme zinciri ayrıca doğrulanmalıdır; simülasyon bunun
yerine geçmez.

## Monte Carlo: eşik değil, olasılık dağılımı

Tek bir “ACCEPT” sonucu, bir dedektörün güvenilirliğini kanıtlamaz. Projede
`analysis/run_analysis.m`, her SNR noktasında çok sayıda geçerli iletim ve
yalnızca gürültü denemesi çalıştırıyor. Aynı tohum tabanı kullanıldığı için
deney tekrarlanabilir. Faz 3’ten itibaren aynı SNR ızgarası; frekans kayması,
saat hatası, yankı, gecikme ve jitter içeren ikinci bir kanal geçişiyle de
koşuluyor.

![Monte Carlo IDS/DFA tespit ve kabul olasılıkları](https://raw.githubusercontent.com/kurtulusutkucenik/acoustic-dfa-engine/main/docs/images/monte-carlo-detection.png)

*Şekil 3 — Duyulabilir profilde IDS/DFA Monte Carlo analizi. Mavi çizgi AWGN
altında tespit olasılığını, yeşil kareler AWGN altında DFA kabul olasılığını,
mor elmaslar bozuk kanal altında kabul olasılığını, kırmızı `x` işaretleri ise
yalnızca gürültü denemelerindeki yanlış alarm oranlarını gösteriyor.*

Güncel çalıştırmanın özeti (16 sinyal + 48 gürültü denemesi/SNR; kanal geçişi
8 sinyal + 24 gürültü; tohum `20240501`):

| SNR (dB) | P(detect) | P(accept, AWGN) | P(accept, kanal) | P(FA-IDS) | P(FA-DFA) |
|---:|---:|---:|---:|---:|---:|
| 12 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 8 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 4 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| 0 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| −4 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| −8 | 1.000 | 1.000 | 1.000 | 0.000 | 0.000 |
| −12 | 1.000 | 1.000 | 0.875 | 0.000 | 0.000 |
| −16 | 0.812 | 0.188 | 0.250 | 0.000 | 0.000 |
| −20 | 0.000 | 0.000 | 0.000 | 0.000 | 0.000 |

Bu tablo, iki farklı başarı tanımını ayırıyor: **IDS tespiti** (“ortamda
tonal yapı var”) ile **DFA kabulü** (“bu tonal yapı beklenen protokolü
tamamlıyor”) aynı şey değil. −16 dB’de IDS hâlâ sinyali %81 oranında
görüyor, fakat DFA kabulü %18–25 bandına düşüyor. Bu ayrım, savunma
tarafında alarm yorgunluğunu azaltmak için önemli: her tonal aktiviteyi
“protokol ihlali” saymak yerine, kanıt seviyesini ayrı raporlamak gerekiyor.

Yanlış alarm sütunlarının sıfır çıkması, sınırsız bir güvenlik iddiası değil;
bu deneme sayılarında yalnızca gürültü kaynaklı IDS/DFA kabulü gözlenmediği
anlamına geliyor. Daha küçük yanlış alarm oranlarını ölçmek için deneme sayısı
artırılmalı ve farklı odalar, mikrofonlar ve gürültü profilleriyle
genişletilmelidir.

## Sürekli dinleme: ring buffer ve JSONL

Bir laboratuvar prototipinde tek bir WAV’ı analiz etmek yeterli değil; alıcının
aynı anda gelen paketleri kaçırmadan, tekrar üretmeden ve makine tarafından
okunabilir biçimde akıtması gerekiyor. v1.6.0 ile `tools/cli_listen.m` kayan
ring buffer modu kazandı:

- `window_sec = 5.0`, `hop_sec = 0.5` varsayılanlarıyla pencereler öteleniyor.
- Her kabul edilen ve daha önce görülmemiş `seq_num` için tam bir JSONL satırı
  yazılıyor; aynı sıra numarası tekrar basılmıyor.
- `jsonl_out` ile çıktı dosyaya da yönlendirilebiliyor; stdout satırları
  tamponlanmadan akıtılıyor.
- Canlı mod `audiorecorder` ile çalışıyor; dosya modu CI’da test edilebiliyor.

```bash
make listen-stream FILE=out/audible/tx_frame_sync.wav
make listen-stream-live STREAM_DURATION=15 STREAM_MAX=3
```

Tipik bir akış:

```json
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":10,"payload_hex":"01020304","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":1,"unique_sequences":1}}
{"schema":"acoustic-dfa.telemetry/1.0","mode":"stream","status":"ACCEPT",
 "sequence_number":11,"payload_hex":"05060708","auth_ok":true,
 "streaming":{"enabled":true,"emitted_index":2,"unique_sequences":2}}
```

Bu sözleşme, motoru bir SIEM, SOAR veya izleme paneline bağlamayı
kolaylaştırıyor: her satır bağımsız olarak parse edilebilir; `status`,
`threat_level`, `auth_ok`, `mac_match`, `sequence_number` ve `replay`
alanları doğrudan alarm korelasyonunda kullanılabilir.

## Savunma tarafında ne işe yarıyor?

Bu proje bir “gizli kanal ürünü” değil; tersine, akustik kanalı **görünür ve
ölçülebilir** kılmak için bir laboratuvar. Katmanların ayrı ayrı raporlanması
şu soruları yanıtlamayı sağlıyor:

1. **Ortamda tonal aktivite var mı?** IDS tarafı `channel_present`,
   `active_ratio`, `tonal_snr_db_mean` ve alarm sayısını üretiyor.
2. **Aktivite bir protokol oluşturuyor mu?** DFA, `SABE` gibi beklenen
   diziyi ve süre kurallarını arıyor; yarım kalan veya sırası bozulan
   dizileri `suspicious` ya da `unauthorized` olarak işaretliyor.
3. **Paket taşıma sırasında bozuldu mu?** CRC-8 `integrity_error` veriyor.
4. **Paket gerçekten yetkili bir kaynaktan mı?** HMAC `auth_failed` veriyor.
5. **Daha önce görülmüş bir paket tekrar mı oynatılıyor?** Anti-replay
   penceresi `replay_attack` üretiyor.

Bu ayrım, özellikle yüksek gürültülü ortamlarda tek bir “alarm” metriğinden
daha kullanışlı. Örneğin yalnızca tonal yapı görüldüğünde IDS alarmı üretmek
mümkün; fakat DFA kabulü gerçekleşmedikçe bunu “geçerli komut” saymamak
gerekiyor. Benzer biçimde HMAC doğrulanmadan gelen bir `SABE` dizisi,
protokolün şeklini taklit eden bir girişim olabilir.

## Sınırlar ve üretim notları

Bu çalışma bilinçli olarak bir prototip:

- **Kırpılmış MAC:** Varsayılan `MAC_TAG` 2 bayttır. Eğitim ve regresyon
  testleri için yeterli olsa da üretimde daha uzun etiket, güvenli anahtar
  saklama ve anahtar rotasyonu gerekir.
- **CRC-8 kriptografik değildir:** Yalnızca taşıma hatasını sezer; kimlik
  doğrulama iddiası HMAC katmanına aittir.
- **Anti-replay oturum bazlıdır:** 1 baytlık sayaç ve 64 paketlik pencere,
  laboratuvar ölçeğinde anlamlıdır. Uzun süreli dağıtımda kalıcı sayaç
  durumu, cihaz kimliği ve senkronizasyon politikası gerekir.
- **Simülasyon gerçek odanın yerini tutmaz:** Yankı, mobilya, fan, HVAC ve
  mikrofon otomatik kazancı gibi etkiler saha testiyle doğrulanmalıdır.
- **Deneme sayıları sınırlıdır:** Monte Carlo tablosundaki sıfır yanlış
  alarm, daha büyük örneklemde de sıfır kalacağı anlamına gelmez.
- **Etik sınır:** Araç yalnızca yetkili sistemlerde, kendi laboratuvar
  ortamınızda ve savunma/ölçüm amacıyla kullanılmalıdır.

## Yeniden üretim

Proje GNU Octave 8.4+ ve `octave-signal` paketiyle çalışıyor. Temel komutlar:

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

`make verify` son çalıştırmada `ALL TESTS PASSED` ve `EXIT:0` verdi; iki
profil de `ACCEPT` üretti. Test özetinde kimlik doğrulama, yanlış anahtar,
replay ve streaming dedupe satırları ayrıca görünüyor:

```text
auth: mac=1 auth=1 seq=0 | wrong-key=REJECT/1 | replay=REJECT/1
stream: lines=2 seq=60/61 dedupe_lines=1 jsonl=2
```

## Sonuç

`acoustic-dfa-engine`, akustik bir gizli kanalı yalnızca “sinyal var / yok”
düzeyinde değil; fiziksel katman, protokol geçişleri, taşıma bütünlüğü,
kaynak kimliği ve tekrar saldırısı katmanlarında birlikte modelleyen küçük ama
uçtan uca bir laboratuvar. DFA, gürültü içindeki tonları anlamlı bir protokol
sırasına bağlarken; CRC-8, HMAC-SHA-256 ve anti-replay penceresi “geçerli
görünen” ile “gerçekten yetkili” arasındaki farkı görünür kılıyor.

Bir sonraki adım, bu hattı farklı odalarda ve farklı mikrofon/hoparlör
donanımlarıyla daha büyük örneklemlerde doğrulamak; kırpılmış MAC’in yanına
daha güçlü anahtar yönetimi ve kalıcı replay durumu eklemek olacak.

## Kaynaklar

- Depo: <https://github.com/kurtulusutkucenik/acoustic-dfa-engine>
- Yol haritası: [`PLAN.md`](../PLAN.md)
- Çerçeve ve güvenlik ayrıntıları: [`README.md`](../README.md)
- DFA motoru: [`dfa_engine.m`](../dfa_engine.m)
- Monte Carlo analizi: [`analysis/run_analysis.m`](../analysis/run_analysis.m)
- Streaming CLI: [`tools/cli_listen.m`](../tools/cli_listen.m)
- FIPS 180-4 SHA-256 ve RFC 4231 HMAC referansları: `lib/sha256.m`,
  `lib/hmac_sha256.m`
