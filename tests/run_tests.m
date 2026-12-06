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
[y_bad, ~] = tx_modulator('SAE', cfg_bad, fullfile(tmpdir, 'bad.wav'));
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

% Yuksek seviyeli gurultu de yanlis alarm uretmemeli.
cfg_noisy = cfg;
cfg_noisy.demo.noise_rms = 0.50;
for t = 1:5
  randn('seed', 7000 + t);
  n_hi = cfg_noisy.demo.noise_rms * randn( ...
    round(cfg_noisy.demo.noise_duration * cfg_noisy.fs), 1);
  [sym_hi, info_hi] = dsp_frontend(n_hi, cfg_noisy);
  [rpt_hi, ~] = dfa_engine(sym_hi, cfg_noisy, info_hi);
  assert(~info_hi.detection.channel_present);
  assert(~rpt_hi.accepted);
  assert(strcmp(rpt_hi.status, 'IDLE'));
end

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
% 7. Kanal bozulmalari, CRC ve IDS siniflandirmasi
% ---------------------------------------------------------------------
assert(crc8('123456789') == 244);          % CRC-8/ATM referans degeri
assert(rpt.crc8_match);
assert(rpt.expected_crc8 == crc8('SABE'));
assert(strcmp(rpt.ids.threat_level, 'authorized'));
assert(strcmp(rpt_bad.ids.threat_level, 'unauthorized'));
assert(~rpt_bad.crc8_match);
assert(strcmp(rpt_n.ids.threat_level, 'clear'));

% Alarmli ama yine de tamamlanan protokol 'suspicious' olmali.
info_susp = struct('detection', struct('channel_present', true));
[rpt_susp, ~] = dfa_engine('ASABE', cfg, info_susp);
assert(strcmp(rpt_susp.status, 'ACCEPT'));
assert(rpt_susp.alarm_count >= 1);
assert(strcmp(rpt_susp.ids.threat_level, 'suspicious'));

[y_passthrough, ch_off] = channel_sim(y, cfg);
assert(isequal(y_passthrough, y));
assert(~ch_off.enabled);

cfg_ch = cfg;
cfg_ch.channel.enabled        = true;
cfg_ch.channel.freq_offset_hz = 15;
cfg_ch.channel.clock_ppm      = 120;
cfg_ch.channel.delay_ms       = 18;
cfg_ch.channel.jitter_ms      = 2;
cfg_ch.channel.echo_delay_ms  = 12;
cfg_ch.channel.echo_gain      = 0.28;

[y_ch, ch_meta] = channel_sim(y, cfg_ch);
assert(ch_meta.enabled);
assert(ch_meta.delay_samples > 0);
assert(numel(y_ch) > numel(y));

[sym_ch, info_ch] = dsp_frontend(y_ch, cfg_ch);
info_ch.channel = ch_meta;
[rpt_ch, ~] = dfa_engine(sym_ch, cfg_ch, info_ch);

assert(strcmp(rpt_ch.status, 'ACCEPT'));
assert(strcmp(rpt_ch.observed_sequence, 'SABE'));
assert(rpt_ch.alarm_count == 0);
assert(rpt_ch.crc8_match);
assert(strcmp(rpt_ch.ids.threat_level, 'authorized'));
assert(any(isfinite(info_ch.tonal_snr_db)));

% Bozulma, gecersiz protokolu gecerli hale getirmemeli.
[y_bad_ch, ch_bad_meta] = channel_sim(y_bad, cfg_ch);
[sym_bad_ch, info_bad_ch] = dsp_frontend(y_bad_ch, cfg_ch);
info_bad_ch.channel = ch_bad_meta;
[rpt_bad_ch, ~] = dfa_engine(sym_bad_ch, cfg_ch, info_bad_ch);
assert(strcmp(rpt_bad_ch.status, 'REJECT'));
assert(rpt_bad_ch.alarm_count >= 1);
assert(strcmp(rpt_bad_ch.ids.threat_level, 'unauthorized'));

% ---------------------------------------------------------------------
% 8. Ozel protokol ve Monte Carlo analiz fonksiyonu
% ---------------------------------------------------------------------
cfg_custom = config('audible', 'SAE');
assert(numel(cfg_custom.dfa.state_names) == 4);
assert(cfg_custom.dfa.delta(2,2) == 3);   % A: q1 -> q2
assert(cfg_custom.dfa.delta(3,4) == 4);   % E: q2 -> q_accept

[y_custom, ~] = tx_modulator('SAE', cfg_custom);
[sym_custom, info_custom] = dsp_frontend(y_custom, cfg_custom);
[rpt_custom, ~] = dfa_engine(sym_custom, cfg_custom, info_custom);
assert(strcmp(rpt_custom.status, 'ACCEPT'));
assert(strcmp(rpt_custom.observed_sequence, 'SAE'));

r_mc = monte_carlo_ids(cfg, [8 0], 3, 5);
assert(isequal(size(r_mc.p_detect), [1, 2]));
assert(all(r_mc.p_detect >= 0.5));
assert(all(r_mc.p_false_alarm_ids <= 0.2));
assert(all(isfinite(r_mc.mean_tonal_frames)));

% ---------------------------------------------------------------------
% Temizlik ve ozet
% ---------------------------------------------------------------------
rmdir(tmpdir, 's');

printf('ALL TESTS PASSED\n');
printf(' nominal=%s | unauthorized=%s (%d alarm) | noise=%s\n', ...
       rpt.status, rpt_bad.status, rpt_bad.alarm_count, rpt_n.status);
printf(' fft=%s | ultrasonic=%s | snr=-8dB=%s\n', ...
       rpt_fft.status, rpt_us.status, rpt_low.status);
printf(' channel=%s | custom=%s | mc_detect=%.2f/%.2f | crc8=%d\n', ...
       rpt_ch.status, rpt_custom.status, r_mc.p_detect(1), ...
       r_mc.p_detect(2), crc8('123456789'));
