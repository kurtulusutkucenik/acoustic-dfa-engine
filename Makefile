# Acoustic DFA Engine - pratik gelistirme komutlari
#
#   make test       : grafik uretmeyen regresyon testleri
#   make run        : duyulabilir profil uctan uca simulasyon
#   make ultra      : ultrasonik profil simulasyonu
#   make analysis   : Monte Carlo IDS/DFA analizi (AWGN + kanal gecisi)
#   make loopback   : Faz 3 simule akustik loopback (CI dostu)
#   make loopback-live : Faz 3 gercek mikrofon/hoparlor dongusu
#                      (DURATION=6 REPEAT=15 PAYLOAD=random FALLBACK=0 MIN_PEAK=0.02 MAX_CLIP=0.05)
#   make calib      : oda gurultusu kalibrasyonu (sentetik/kayit)
#   make calib-live : mikrofonla gurultu kaydi + kalibrasyon
#   make listen     : Faz 4 WAV'i dinle, stdout'a tek satir JSON bas
#   make listen-live: Faz 4 canli mikrofon kaydi, tek satir JSON
#   make listen-stream      : Faz 6 WAV'i kayan pencere/JSONL modunda dinle
#   make listen-stream-live : Faz 6 kesintisiz mikrofon; her benzersiz paket JSONL
#   make verify     : test + iki profil simulasyonu
#   make clean      : uretilen out/ alt klasorlerini temizle

OCTAVE ?= octave-cli
OCTAVE_FLAGS ?= --no-gui
DURATION ?= 6
PROFILE ?=
REPEAT ?= 1
PAYLOAD ?= 0xDEADBEEF
FALLBACK ?= 1
MIN_PEAK ?= 0.02
MAX_CLIP ?= 0.05
STREAM ?= 0
STREAM_DURATION ?= 0
STREAM_WINDOW ?= 5.0
STREAM_HOP ?= 0.5
STREAM_MAX ?= 0

.PHONY: test run ultra analysis loopback loopback-live calib calib-live listen listen-live listen-stream listen-stream-live verify clean

test:
	cd tests && $(OCTAVE) $(OCTAVE_FLAGS) --eval "run_tests"

run:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

ultra:
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

analysis:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "run('analysis/run_analysis.m')"

loopback:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); loopback_test('mode','sim','repeat',$(REPEAT),'payload','$(PAYLOAD)','min_peak',$(MIN_PEAK),'max_clip_fraction',$(MAX_CLIP));"

loopback-live:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); loopback_test('mode','live','duration',$(DURATION),'repeat',$(REPEAT),'payload','$(PAYLOAD)','fallback',$(FALLBACK),'min_peak',$(MIN_PEAK),'max_clip_fraction',$(MAX_CLIP));"

calib:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); calibrate_noise();"

calib-live:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); calibrate_noise('record',true);"

listen:
	@if [ -z "$(FILE)" ]; then \
	  echo "kullanim: make listen FILE=yol.wav [PROFILE=ultrasonic] [STREAM=1]" >&2; exit 2; \
	fi
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('input','$(FILE)','profile','$(PROFILE)','stream',$(STREAM),'window_sec',$(STREAM_WINDOW),'hop_sec',$(STREAM_HOP),'max_packets',$(STREAM_MAX));"

listen-live:
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('mode','live','duration',$(DURATION),'profile','$(PROFILE)','stream',$(STREAM),'window_sec',$(STREAM_WINDOW),'hop_sec',$(STREAM_HOP),'max_packets',$(STREAM_MAX));"

listen-stream:
	@if [ -z "$(FILE)" ]; then \
	  echo "kullanim: make listen-stream FILE=yol.wav [PROFILE=ultrasonic]" >&2; exit 2; \
	fi
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('input','$(FILE)','profile','$(PROFILE)','stream',true,'window_sec',$(STREAM_WINDOW),'hop_sec',$(STREAM_HOP),'max_packets',$(STREAM_MAX));"

listen-stream-live:
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('mode','live','duration',$(STREAM_DURATION),'profile','$(PROFILE)','stream',true,'window_sec',$(STREAM_WINDOW),'hop_sec',$(STREAM_HOP),'max_packets',$(STREAM_MAX));"

verify: test
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

clean:
	rm -rf out/audible out/ultrasonic out/analysis out/loopback
