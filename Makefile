# Acoustic DFA Engine - pratik gelistirme komutlari
#
#   make test       : grafik uretmeyen regresyon testleri
#   make run        : duyulabilir profil uctan uca simulasyon
#   make ultra      : ultrasonik profil simulasyonu
#   make analysis   : Monte Carlo IDS/DFA analizi
#   make verify     : test + iki profil simulasyonu
#   make clean      : uretilen out/ alt klasorlerini temizle

OCTAVE ?= octave-cli
OCTAVE_FLAGS ?= --no-gui

.PHONY: test run ultra analysis verify clean

test:
	cd tests && $(OCTAVE) $(OCTAVE_FLAGS) --eval "run_tests"

run:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

ultra:
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

analysis:
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "run('analysis/run_analysis.m')"

verify: test
	$(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"
	DFA_PROFILE=ultrasonic $(OCTAVE) $(OCTAVE_FLAGS) --eval "main_sim"

clean:
	rm -rf out/audible out/ultrasonic out/analysis
