% RUN_TESTS - Bagimsiz regresyon testleri (grafik uretmez).
%
%   cd tests
%   octave --no-gui --eval "run_tests"
%
%   veya proje kokunden:
%   octave --no-gui --eval "run('tests/run_tests.m')"

clear;
close all;
clc;

this_file  = mfilename('fullpath');
tests_dir  = fileparts(this_file);
root       = fileparts(tests_dir);
addpath(root);
addpath(fullfile(root, 'lib'));

assert(exist('OCTAVE_VERSION', 'builtin') == 5 || ...
       exist('OCTAVE_VERSION', 'builtin') == 1, ...
       'GNU Octave gerekli.');
pkg load signal;

% ---------------------------------------------------------------------
% 1. Konfigurasyon ve DFA tablosu
% ---------------------------------------------------------------------
cfg = config();
assert(cfg.fs == 44100);
assert(cfg.frame_len == 1470);
assert(isequal(size(cfg.dfa.delta), [5, 5]));
assert(strcmp(cfg.dfa.state_names{1}, 'q0_idle'));
assert(strcmp(cfg.dfa.state_names{end}, 'q_accept'));
assert(cfg.dfa.delta(1,1) == 2);   % S: q0 -> q1
assert(cfg.dfa.delta(4,4) == 5);   % E: q3 -> q_accept

cfg_u = config('ultrasonic');
assert(numel(cfg_u.freqs) == numel(cfg_u.symbols));
assert(max(cfg_u.freqs) < cfg_u.fs/2);

% ---------------------------------------------------------------------
% 2. Yardimci DSP fonksiyonlari
% ---------------------------------------------------------------------
x = (1:10)';
X = frame_signal(x, 4, 2);
assert(isequal(size(X), [4, 4]));
assert(isequal(X(:,2), [3; 4; 5; 6]));

fs_t = 8000;
n_t  = (0:799)';
tone = sin(2*pi*1000*n_t/fs_t);
P = goertzel_power(tone, [1000, 1200], fs_t);
assert(P(1) > 100 * P(2));
assert(strcmp(compact_sequence('SSSNAA'), 'S x3 | N x1 | A x2'));

% ---------------------------------------------------------------------
% 3. Uctan uca nominal senaryo (WAV round-trip + JSON)
% ---------------------------------------------------------------------
tmpdir = tempname();
mkdir(tmpdir);
wav_nom = fullfile(tmpdir, 'nominal.wav');

[y, meta] = tx_modulator('SABE', cfg, wav_nom);
assert(numel(y) == numel(meta.active_mask));
assert(max(abs(y)) <= cfg.tx.peak_limit + 1e-9);

[sym, info] = dsp_frontend(wav_nom, cfg);
[rpt, trc] = dfa_engine(sym, cfg, info, fullfile(tmpdir, 'report.json'));

assert(strcmp(rpt.status, 'ACCEPT'));
assert(rpt.accepted);
assert(strcmp(rpt.observed_sequence, 'SABE'));
assert(rpt.alarm_count == 0);
assert(info.detection.channel_present);
assert(strcmp(trc.state_names{end}, 'q_accept'));

R = jsondecode(fileread(fullfile(tmpdir, 'report.json')));
assert(R.accepted == true);
assert(strcmp(R.final_state, 'q_accept'));

% ---------------------------------------------------------------------
% 4. Yetkisiz / eksik protokol reddi
% ---------------------------------------------------------------------
cfg_bad = cfg;
cfg_bad.tx.seed = cfg.tx.seed + 7;
[~, ~] = tx_modulator('SAE', cfg_bad, fullfile(tmpdir, 'bad.wav'));
[sym_bad, info_bad] = dsp_frontend(fullfile(tmpdir, 'bad.wav'), cfg_bad);
[rpt_bad, ~] = dfa_engine(sym_bad, cfg_bad, info_bad);

assert(strcmp(rpt_bad.status, 'REJECT'));
assert(~rpt_bad.accepted);
assert(rpt_bad.alarm_count >= 1);
assert(strcmp(rpt_bad.final_state, 'q0_idle'));

% ---------------------------------------------------------------------
% 5. Yalnizca gurultu: IDS yanlis pozitif kontrolu
% ---------------------------------------------------------------------
randn('seed', cfg.demo.noise_seed);
noise = cfg.demo.noise_rms * randn(round(cfg.demo.noise_duration*cfg.fs), 1);
audiowrite(fullfile(tmpdir, 'noise.wav'), noise, cfg.fs);

[sym_n, info_n] = dsp_frontend(fullfile(tmpdir, 'noise.wav'), cfg);
[rpt_n, ~] = dfa_engine(sym_n, cfg, info_n);

assert(~info_n.detection.channel_present);
assert(strcmp(rpt_n.status, 'IDLE'));
assert(rpt_n.alarm_count == 0);

% ---------------------------------------------------------------------
% 6. FFT modu, ultrasonik profil ve dusuk SNR
% ---------------------------------------------------------------------
cfg_fft = cfg;
cfg_fft.rx.method = 'fft';
[y_fft, ~] = tx_modulator('SABE', cfg_fft);
[sym_fft, info_fft] = dsp_frontend(y_fft, cfg_fft);
[rpt_fft, ~] = dfa_engine(sym_fft, cfg_fft, info_fft);
assert(strcmp(rpt_fft.status, 'ACCEPT'));

[y_us, ~] = tx_modulator('SABE', cfg_u);
[sym_us, info_us] = dsp_frontend(y_us, cfg_u);
[rpt_us, ~] = dfa_engine(sym_us, cfg_u, info_us);
assert(strcmp(rpt_us.status, 'ACCEPT'));

cfg_low = cfg;
cfg_low.tx.snr_db = -8;
[y_low, ~] = tx_modulator('SABE', cfg_low);
[sym_low, info_low] = dsp_frontend(y_low, cfg_low);
[rpt_low, ~] = dfa_engine(sym_low, cfg_low, info_low);
assert(strcmp(rpt_low.status, 'ACCEPT'));

% ---------------------------------------------------------------------
% Temizlik ve ozet
% ---------------------------------------------------------------------
rmdir(tmpdir, 's');

printf('ALL TESTS PASSED\n');
printf(' nominal=%s | unauthorized=%s (%d alarm) | noise=%s\n', ...
       rpt.status, rpt_bad.status, rpt_bad.alarm_count, rpt_n.status);
printf(' fft=%s | ultrasonic=%s | snr=-8dB=%s\n', ...
       rpt_fft.status, rpt_us.status, rpt_low.status);
