# Acoustic DFA Engine - pratik gelistirme komutlari
#
#   make test       : grafik uretmeyen regresyon testleri
#   make run        : duyulabilir profil uctan uca simulasyon
#   make ultra      : ultrasonik profil simulasyonu
#   make analysis   : Monte Carlo IDS/DFA analizi (AWGN + kanal gecisi)
#   make loopback   : Faz 3 simule akustik loopback (CI dostu)
#   make loopback-live : Faz 3 gercek mikrofon/hoparlor dongusu
#   make calib      : oda gurultusu kalibrasyonu (sentetik/kayit)
#   make calib-live : mikrofonla gurultu kaydi + kalibrasyon
#   make listen     : Faz 4 WAV'i dinle, stdout'a tek satir JSON bas
#   make listen-live: Faz 4 canli mikrofon kaydi, tek satir JSON
#   make verify     : test + iki profil simulasyonu
#   make clean      : uretilen out/ alt klasorlerini temizle

OCTAVE ?= octave-cli
OCTAVE_FLAGS ?= --no-gui
DURATION ?= 4
PROFILE ?=

.PHONY: test run ultra analysis loopback loopback-live calib calib-live listen listen-live verify clean

test:
	cd tests && $(OCTAVE) $(OCTAVE_FLAGS) --eval "run_tests"

run:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

ultra:
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

analysis:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "run('analysis/run_analysis.m')"

loopback:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); loopback_test('mode','sim');"

loopback-live:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); loopback_test('mode','live');"

calib:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); calibrate_noise();"

calib-live:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); calibrate_noise('record',true);"

listen:
	@if [ -z "$(FILE)" ]; then \
	  echo "kullanim: make listen FILE=yol.wav [PROFILE=ultrasonic]" >&2; exit 2; \
	fi
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('input','$(FILE)','profile','$(PROFILE)');"

listen-live:
	@$(OCTAVE) $(OCTAVE_FLAGS) --eval "addpath('tools'); cli_listen('mode','live','duration',$(DURATION),'profile','$(PROFILE)');"

verify: test
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

clean:
	rm -rf out/audible out/ultrasonic out/analysis out/loopback
