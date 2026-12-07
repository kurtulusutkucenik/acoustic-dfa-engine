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
addpath(fullfile(root, 'tools'));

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

% SHA-256 / HMAC-SHA-256 referans vektorleri (FIPS 180-4 / RFC 4231)
sha_hex = @(x) lower(reshape(dec2hex(sha256(x), 2)', 1, []));
assert(strcmp(sha_hex('abc'), ...
  'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'));
assert(strcmp(sha_hex(''), ...
  'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'));
hmac_hex = @(k, m) lower(reshape(dec2hex(hmac_sha256(k, m), 2)', 1, []));
assert(strcmp(hmac_hex(repmat(uint8(11), 1, 20), 'Hi There'), ...
  'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7'));
assert(strcmp(hmac_hex('Jefe', 'what do ya want for nothing?'), ...
  '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843'));
test_tag = auth_tag(7, uint8([222 173 190 239]), ...
                    '00112233445566778899AABBCCDDEEFF', 2);
assert(isequal(size(test_tag), [1, 2]));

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
% 9. Faz 1: gercek over-the-air payload cercevesi + gomulu CRC-8
% ---------------------------------------------------------------------
cfg_f = config('audible', '', 'frame');
assert(cfg_f.frames.enabled);
assert(numel(cfg_f.symbols) == 20);
assert(numel(cfg_f.freqs) == 20);
assert(numel(cfg_f.dfa.state_names) == cfg_f.dfa.accept_state);
assert(strcmp(cfg_f.dfa.mode, 'frame'));
assert(strcmp(cfg_f.frames.preamble_pattern, 'PQP'));
assert(cfg_f.frames.sync.enabled);
assert(strcmp(cfg_f.frames.alphabet(1), cfg_f.frames.preamble_symbols(1)));
assert(strcmp(cfg_f.frames.alphabet(2), cfg_f.frames.preamble_symbols(2)));
assert(strcmp(cfg_f.frames.alphabet(3), cfg_f.frames.start_symbol));
assert(strcmp(cfg_f.frames.alphabet(end), cfg_f.frames.end_symbol));

% 9a. Kodlama: preamble + SEQ + bayt -> nibble + MAC_TAG + CRC-8
payload = uint8([0xDE 0xAD 0xBE 0xEF]);
fr_enc  = frame_encode(payload, cfg_f);
assert(fr_enc.sequence_number == 0);
assert(strcmp(fr_enc.mac_tag_hex, ...
       sprintf('%02X%02X', fr_enc.mac_tag(1), fr_enc.mac_tag(2))));
assert(fr_enc.crc8 == crc8([uint8(fr_enc.sequence_number), payload(:)', ...
                           fr_enc.mac_tag(:)']));
assert(numel(fr_enc.symbol_string) == 1 + 2 + 2*numel(payload) + 4 + 2 + 1);
assert(fr_enc.symbol_string(1) == cfg_f.frames.start_symbol);
assert(fr_enc.symbol_string(end) == cfg_f.frames.end_symbol);
assert(numel(fr_enc.sequence_symbols) == 2);
assert(numel(fr_enc.payload_symbols) == 8);
assert(numel(fr_enc.mac_symbols) == 4);
assert(all(ismember(fr_enc.payload_symbols, cfg_f.frames.data_symbols)));
% Faz 2: iletim dizisi preamble ile baslar, cekirdek degismez.
assert(strcmp(fr_enc.preamble_string, cfg_f.frames.preamble_pattern));
assert(numel(fr_enc.tx_symbol_string) == numel(fr_enc.symbol_string) + 3);
assert(strcmp(fr_enc.tx_symbol_string(1:3), cfg_f.frames.preamble_pattern));
assert(strcmp(fr_enc.tx_symbol_string(4:end), fr_enc.symbol_string));

% 9b. Uctan uca: TX(WAV) -> DSP -> DFA; payload + CRC dogrulanir
cfg_f.tx.snr_db = 20;
wav_f = fullfile(tmpdir, 'frame.wav');
[~, meta_f] = tx_modulator(payload, cfg_f, wav_f);
assert(strcmp(meta_f.mode, 'frame'));
assert(meta_f.frame.crc8 == fr_enc.crc8);

[sym_f, info_f] = dsp_frontend(wav_f, cfg_f);
info_f.anti_replay_reset = true;
[rpt_f, trc_f] = dfa_engine(sym_f, cfg_f, info_f, fullfile(tmpdir, 'frame.json'));
assert(strcmp(rpt_f.status, 'ACCEPT'));
assert(rpt_f.accepted);
assert(rpt_f.integrity_ok);
assert(rpt_f.structural_ok);
assert(rpt_f.crc8_match);
assert(rpt_f.mac_match);
assert(rpt_f.auth_ok);
assert(rpt_f.sequence_number == 0);
assert(rpt_f.alarm_count == 0);
assert(isequal(rpt_f.payload_bytes(:), double(payload(:))));
assert(strcmp(rpt_f.payload_hex, 'DEADBEEF'));
assert(rpt_f.received_crc8 == fr_enc.crc8);
assert(strcmp(rpt_f.ids.threat_level, 'authorized'));
assert(strcmp(trc_f.state_names{end}, ...
       cfg_f.dfa.state_names{cfg_f.dfa.accept_state}));
% Faz 2: fiziksel paket preamble kilidi ile senkronize olmali.
assert(isfield(info_f, 'sync'));
assert(info_f.sync.found);
assert(info_f.sync.start_aligned);
assert(info_f.sync.lock_time > 0);
assert(rpt_f.sync.found);
assert(rpt_f.sync.start_aligned);

Rf = jsondecode(fileread(fullfile(tmpdir, 'frame.json')));
assert(Rf.accepted == true);
assert(Rf.integrity_ok == true);
assert(Rf.auth_ok == true);
assert(Rf.sequence_number == 0);
assert(strcmp(Rf.payload_hex, 'DEADBEEF'));
assert(Rf.sync.found == true);
assert(Rf.sync.start_aligned == true);

% 9b-auth. Yanlis PSK: CRC gecer, HMAC dusar -> auth_failed/unauthorized
cfg_wrong = cfg_f;
cfg_wrong.frames.psk_hex = ...
    'FFEEDDCCBBAA99887766554433221100FFEEDDCCBBAA99887766554433221100';
info_wrong = struct('anti_replay_reset', true);
[rpt_wrong, ~] = dfa_engine(frame_frames_from_symbols(fr_enc.symbol_string, ...
                          cfg_f), cfg_wrong, info_wrong);
assert(strcmp(rpt_wrong.status, 'REJECT'));
assert(rpt_wrong.integrity_ok);
assert(~rpt_wrong.mac_match);
assert(~rpt_wrong.auth_ok);
assert(strcmp(rpt_wrong.ids.threat_level, 'unauthorized'));
assert(any(strncmp(rpt_wrong.alarms, 'auth_failed', 11)));

% 9b-replay. Ayni seq_num ikinci kez gelirse replay_attack
cfg_ar = cfg_f;
cfg_ar.frames.anti_replay_id = 'test-anti-replay';
cfg_ar.frames.seq_num = 50;
fr_ar = frame_encode(payload, cfg_ar);
ar_syms = frame_frames_from_symbols(fr_ar.symbol_string, cfg_ar);
info_ar = struct('anti_replay_reset', true);
[rpt_ar1, ~] = dfa_engine(ar_syms, cfg_ar, info_ar);
assert(strcmp(rpt_ar1.status, 'ACCEPT'));
assert(~rpt_ar1.replay.detected);
[rpt_ar2, ~] = dfa_engine(ar_syms, cfg_ar, []);
assert(strcmp(rpt_ar2.status, 'REJECT'));
assert(rpt_ar2.integrity_ok && rpt_ar2.mac_match);
assert(rpt_ar2.replay.detected);
assert(strcmp(rpt_ar2.ids.threat_level, 'unauthorized'));
assert(any(strncmp(rpt_ar2.alarms, 'replay_attack', 13)));
assert(rpt_ar2.replay.last_accepted_seq == 50);

% Eski seq_num de replay sayilir.
cfg_ar.frames.seq_num = 49;
fr_old = frame_encode(payload, cfg_ar);
[rpt_old, ~] = dfa_engine(frame_frames_from_symbols(fr_old.symbol_string, ...
                         cfg_ar), cfg_ar, []);
assert(strcmp(rpt_old.status, 'REJECT'));
assert(rpt_old.replay.detected);
assert(any(strncmp(rpt_old.alarms, 'replay_attack', 13)));

% 9c. Tekrar eden nibble'lar (11 22 33 44) kaybolmamali (burst segmentasyonu)
p_rep = uint8([0x11 0x22 0x33 0x44]);
fr_rep = frame_encode(p_rep, cfg_f);
assert(numel(fr_rep.symbol_string) == 1 + 2 + 8 + 4 + 2 + 1);
[y_rep, ~] = tx_modulator(p_rep, cfg_f);
[sym_rep, info_rep] = dsp_frontend(y_rep, cfg_f);
info_rep.anti_replay_reset = true;
[rpt_rep, ~] = dfa_engine(sym_rep, cfg_f, info_rep);
assert(strcmp(rpt_rep.status, 'ACCEPT'));
assert(strcmp(rpt_rep.payload_hex, '11223344'));

% 9d. Sembol bozulmasi (payload nibble degisimi) -> integrity_error
clean_bursts = fr_enc.symbol_string;
tampered = clean_bursts;
tampered(4) = 'F';   % ilk payload nibble (S + SEQ sonrasi)
if tampered(4) == clean_bursts(4)
  tampered(4) = '0';
end
frames_t = frame_frames_from_symbols(tampered, cfg_f);
[rpt_t, ~] = dfa_engine(frames_t, cfg_f, []);
assert(strcmp(rpt_t.status, 'REJECT'));
assert(~rpt_t.integrity_ok);
assert(~rpt_t.crc8_match);
assert(rpt_t.alarm_count >= 1);
assert(any(strncmp(rpt_t.alarms, 'integrity_error', 15)));
assert(strcmp(rpt_t.ids.threat_level, 'tampered'));

% 9e. Format hatasi: END sembolu bozulunca frame_format_error
broken = clean_bursts;
broken(end) = '0';   % 'Z' yerine veri sembolu
frames_b = frame_frames_from_symbols(broken, cfg_f);
[rpt_b2, ~] = dfa_engine(frames_b, cfg_f, []);
assert(strcmp(rpt_b2.status, 'REJECT'));
assert(any(strncmp(rpt_b2.alarms, 'frame_format_error', 18)));

% 9f. Bozulmamis yapay cerceve -> ACCEPT (fiziksel katman atlanir)
frames_ok = frame_frames_from_symbols(clean_bursts, cfg_f);
info_ok = struct('anti_replay_reset', true);
[rpt_ok, trc_ok] = dfa_engine(frames_ok, cfg_f, info_ok);
assert(strcmp(rpt_ok.status, 'ACCEPT'));
assert(rpt_ok.integrity_ok);
assert(rpt_ok.auth_ok);
assert(isfield(rpt_ok, 'resync') && ~rpt_ok.resync.applied);
assert(strcmp(trc_ok.state_names{end}, ...
       cfg_f.dfa.state_names{cfg_f.dfa.accept_state}));

% 9g. Yalnizca gurultu: cerceve modu yanlis kabul uretmemeli
cfg_fn = cfg_f;
n_false_accept = 0;
for t = 1:5
  randn('seed', 6100 + t);
  noise_f = cfg.demo.noise_rms * randn(round(1.5*cfg_fn.fs), 1);
  [sym_nf, info_nf] = dsp_frontend(noise_f, cfg_fn);
  [rpt_nf, ~] = dfa_engine(sym_nf, cfg_fn, info_nf);
  if rpt_nf.accepted
    n_false_accept = n_false_accept + 1;
  end
end
assert(n_false_accept == 0);

% 9h. Kanal bozulmalari (frekans/saat kaymasi + yanki) altinda butunluk korunur
cfg_fc = cfg_f;
cfg_fc.tx.snr_db = 20;
cfg_fc.frames.seq_num = 30;
[y_fc, ~] = tx_modulator(payload, cfg_fc);
cfg_fc.channel.enabled        = true;
cfg_fc.channel.freq_offset_hz = 15;
cfg_fc.channel.clock_ppm      = 120;
cfg_fc.channel.delay_ms       = 18;
cfg_fc.channel.jitter_ms      = 2;
cfg_fc.channel.echo_delay_ms  = 12;
cfg_fc.channel.echo_gain      = 0.28;
[ych_f, ch_f] = channel_sim(y_fc, cfg_fc);
[sym_fc, info_fc] = dsp_frontend(ych_f, cfg_fc);
info_fc.channel = ch_f;
[rpt_fc, ~] = dfa_engine(sym_fc, cfg_fc, info_fc);
assert(strcmp(rpt_fc.status, 'ACCEPT'));
assert(rpt_fc.integrity_ok);
assert(strcmp(rpt_fc.payload_hex, 'DEADBEEF'));

% 9i. Akustik guard dolmasi: ardisik ayni nibble tek uzun burst olsa da ayrilir
% Gercek hoparlor-mikrofon kaydinda oda yankisi sembol arasi sessizligi
% doldurur; iki ayni sembol (DEADBEEF icindeki 'EE') tek kosuya birlesir.
% burst_segment cfg.tx periyoduna gore uzun kosuyu yeniden bolmelidir.
p_ee = uint8([0xDE 0xAD 0xBE 0xEF]);
cfg_f.frames.seq_num = 31;
fr_ee = frame_encode(p_ee, cfg_f);
merged = '';
for k = 1:numel(fr_ee.tx_symbol_string)
  % Her sembol 15 cerceve; guard yok. Ardisik ayni semboller (EE) boylece
  % 30 cercevelik tek bir kosuya birlesir.
  merged = [merged, repmat(fr_ee.tx_symbol_string(k), 1, 15)]; %#ok<AGROW>
end
[bursts_m, ~, ~] = burst_segment(merged, cfg_f.idle_symbol, cfg_f);
assert(strcmp(bursts_m, fr_ee.tx_symbol_string));
[rpt_m, ~] = dfa_engine(merged, cfg_f, []);
assert(strcmp(rpt_m.status, 'ACCEPT'));
assert(rpt_m.integrity_ok);
assert(strcmp(rpt_m.payload_hex, 'DEADBEEF'));

% 9j. Ayni sembolun kisa bir tespit bosluguyla ikiye bolunmesi tek burst
% sayilmali; gercek guard boslugu olan tekrar eden semboller ayrilmali.
near_split = [repmat('5', 1, 8), repmat(cfg_f.idle_symbol, 1, 2), ...
              repmat('5', 1, 5)];
[b_near, ~, ~] = burst_segment(near_split, cfg_f.idle_symbol, cfg_f);
assert(strcmp(b_near, '5'));
far_split = [repmat('5', 1, 5), repmat(cfg_f.idle_symbol, 1, 4), ...
             repmat('5', 1, 5)];
[b_far, ~, ~] = burst_segment(far_split, cfg_f.idle_symbol, cfg_f);
assert(strcmp(b_far, '55'));

% 9k. Cerceve icinde tek sahte burst: CRC+HMAC dogruluyorsa yeniden senkronize et.
cfg_f.frames.seq_num = 32;
fr_re = frame_encode(payload, cfg_f);
clean_bursts = fr_re.symbol_string;
spurious = [clean_bursts(1:4), 'C', clean_bursts(5:end)];
frames_sp = frame_frames_from_symbols(spurious, cfg_f);
[rpt_sp, ~] = dfa_engine(frames_sp, cfg_f, []);
assert(strcmp(rpt_sp.status, 'ACCEPT'));
assert(rpt_sp.integrity_ok && rpt_sp.crc8_match);
assert(strcmp(rpt_sp.payload_hex, 'DEADBEEF'));
assert(rpt_sp.resync.applied);
assert(rpt_sp.resync.candidate_count == 1);
assert(strcmp(rpt_sp.resync.skipped_symbol, 'C'));
assert(strcmp(rpt_sp.resync.recovered_sequence, clean_bursts));
assert(rpt_sp.alarm_count == 1);
assert(any(strncmp(rpt_sp.alarms, 'frame_resync_warning', 20)));

% 9l. Sahte burst + bozuk payload: CRC tutmadigi icin kurtarma yapilmamali.
corrupt = spurious;
if corrupt(6) == '0'
  corrupt(6) = '1';
else
  corrupt(6) = '0';
end
frames_c = frame_frames_from_symbols(corrupt, cfg_f);
[rpt_c, ~] = dfa_engine(frames_c, cfg_f, []);
assert(strcmp(rpt_c.status, 'REJECT'));
assert(~rpt_c.integrity_ok);
assert(~rpt_c.resync.applied);
assert(rpt_c.resync.candidate_count == 0);
assert(any(strncmp(rpt_c.alarms, 'frame_format_error', 18)));

% 9m. Gercek canli hatada gorulen '...E C A...' ekstra burst regresyonu.
cfg_f.frames.seq_num = 33;
fr_eca0 = frame_encode(payload, cfg_f);
obs_base = fr_eca0.symbol_string;
obs_e_c_a = [fr_eca0.preamble_string, obs_base(1:4), 'C', obs_base(5:end)];
frames_eca = frame_frames_from_symbols(obs_e_c_a, cfg_f);
[rpt_eca, ~] = dfa_engine(frames_eca, cfg_f, []);
assert(strcmp(rpt_eca.status, 'ACCEPT'));
assert(strcmp(rpt_eca.payload_hex, 'DEADBEEF'));
assert(rpt_eca.resync.applied);
assert(strcmp(rpt_eca.resync.skipped_symbol, 'C'));
assert(strcmp(rpt_eca.resync.recovered_sequence, obs_base));

% ---------------------------------------------------------------------
% 10. Faz 2: preamble senkronizasyonu + rastgele baslangic gecikmesi
% ---------------------------------------------------------------------
% 10a. Kayan pencere dedektoru: alakasiz burst'larin ardindaki preamble'i bulur
garbage = '11223344';                        % preamble oncesi veri burst'lari
synth   = [garbage, fr_enc.tx_symbol_string];
frames_s = frame_frames_from_symbols(synth, cfg_f);
sync_s   = detect_preamble(frames_s, cfg_f);
assert(sync_s.found);
assert(sync_s.start_aligned);
assert(strcmp(sync_s.pattern, cfg_f.frames.preamble_pattern));
assert(sync_s.match_burst == numel(garbage) + 1);
assert(strcmp(sync_s.bursts(sync_s.start_burst_index), ...
              cfg_f.frames.start_symbol));

% 10b. Rastgele 0-2 s on gecikme: %100 paket yakalama
cfg_sync = cfg_f;
cfg_sync.tx.snr_db = 18;
cfg_sync.frames.seq_num = 40;
[y_sync_tx, meta_sync_tx] = tx_modulator(payload, cfg_sync);
assert(strcmp(meta_sync_tx.symbols, frame_encode(payload, cfg_sync).tx_symbol_string));

delay_grid = [0.0 0.3 0.75 1.2 1.6 2.0];
n_capture  = 0;
for t = 1:numel(delay_grid)
  rand('seed', 4000 + t);
  delay = min(delay_grid(t) + 0.05 * rand(), 2.0);
  nlead = round(delay * cfg_sync.fs);
  randn('seed', 5000 + t);
  lead  = 0.01 * randn(nlead, 1);      % on gecikme: hafif ortam gurultusu
  y_del = [lead; y_sync_tx];

  [sym_d, info_d] = dsp_frontend(y_del, cfg_sync);
  info_d.anti_replay_reset = true;
  [rpt_d, ~] = dfa_engine(sym_d, cfg_sync, info_d);

  assert(strcmp(rpt_d.status, 'ACCEPT'));
  assert(rpt_d.integrity_ok);
  assert(strcmp(rpt_d.payload_hex, 'DEADBEEF'));
  assert(isfield(info_d, 'sync') && info_d.sync.found);
  assert(info_d.sync.start_aligned);
  % Kilit, enjekte edilen gecikmeden sonra ve makul toleransta olmali.
  assert(info_d.sync.lock_time > delay);
  assert(info_d.sync.lock_time < delay + 0.6);

  n_capture = n_capture + 1;
end
assert(n_capture == numel(delay_grid));   % %100 yakalama

% 10c. Yalnizca gurultu: preamble kilidi alinmamali (yanlis senkron yok)
randn('seed', 6500);
[~, info_null] = dsp_frontend( ...
    cfg.demo.noise_rms * randn(round(1.5 * cfg_sync.fs), 1), cfg_sync);
assert(isfield(info_null, 'sync'));
assert(~info_null.sync.found);

% 10d. Preamble zorunlu kilinirsa yalnizca cerceve cekirdegi reddedilmeli
cfg_req = cfg_f;
cfg_req.frames.sync.require = true;
[rpt_req, ~] = dfa_engine(frame_frames_from_symbols(fr_enc.symbol_string, ...
                           cfg_req), cfg_req, []);
assert(strcmp(rpt_req.status, 'REJECT'));
assert(strcmp(rpt_req.ids.threat_level, 'unauthorized'));

% ---------------------------------------------------------------------
% 11. Faz 3: loopback araci + oda gurultusu kalibrasyonu
% ---------------------------------------------------------------------

% 11a. Sim loopback: sabit on gecikme + kanal -> ACCEPT + preamble kilidi
res_lb = loopback_test('mode', 'sim', 'profile', 'audible', ...
                       'payload', '0xDEADBEEF', 'lead', 0.8, ...
                       'snr', 10, 'channel', true, 'seed', 2024, ...
                       'out', fullfile(tmpdir, 'loopback.json'), ...
                       'quiet', true);
assert(strcmp(res_lb.status, 'ACCEPT'));
assert(res_lb.accepted);
assert(res_lb.integrity_ok);
assert(res_lb.auth_ok);
assert(res_lb.mac_match);
assert(isfinite(res_lb.sequence_number));
assert(strcmp(res_lb.payload_hex, 'DEADBEEF'));
assert(res_lb.sync.found);
assert(res_lb.sync.start_aligned);
assert(abs(res_lb.lead_sec - 0.8) < 1e-9);
assert(exist(res_lb.paths.wav_rx, 'file') == 2);

R_lb = jsondecode(fileread(res_lb.paths.report_json));
assert(strcmp(R_lb.status, 'ACCEPT'));
assert(R_lb.sync.found == true);

% 11b. Dosya loopback: ayni RX WAV'i dosyadan tekrar gecir
res_lbf = loopback_test('mode', 'file', 'input', res_lb.paths.wav_rx, ...
                        'profile', 'audible', ...
                        'out', fullfile(tmpdir, 'loopback_file.json'), ...
                        'quiet', true);
assert(strcmp(res_lbf.status, 'ACCEPT'));
assert(res_lbf.integrity_ok);
assert(res_lbf.auth_ok);
assert(res_lbf.mac_match);

% 11c. Oda gurultusu kalibrasyonu: oneriler mevcut esikten dusuk olamaz
cal_n = calibrate_noise('profile', 'audible', 'duration', 2.0, ...
                        'seed', 321, ...
                        'out', fullfile(tmpdir, 'noise_profile.json'), ...
                        'quiet', true);
assert(isfinite(cal_n.noise.rms) && cal_n.noise.rms > 0);
assert(all(isfinite(cal_n.spectrum.tone_snr_db)));
assert(cal_n.recommended.min_prominence_db >= cal_n.current.min_prominence_db);
assert(cal_n.recommended.min_peak_fraction >= cal_n.current.min_peak_fraction);
assert(cal_n.recommended.min_peak_fraction <= 0.95);
assert(numel(cal_n.evaluation.snr_db) == 6);
assert(any(cal_n.evaluation.accepted));
C_n = jsondecode(fileread(cal_n.paths.json));
assert(abs(C_n.noise.rms - cal_n.noise.rms) < 1e-9);

% 11d. Monte Carlo kanal gecisi: bozulmalar tespiti korumali
r_mc_ch = monte_carlo_ids(cfg, [8 0], 2, 3, true);
assert(r_mc_ch.channel_enabled);
assert(isequal(size(r_mc_ch.p_accept), [1, 2]));
assert(all(isfinite(r_mc_ch.p_accept)));
assert(r_mc_ch.p_detect(1) >= 0.5);
assert(r_mc_ch.channel_limits.freq_offset_hz == ...
       cfg.analysis.channel.freq_offset_hz);

% ---------------------------------------------------------------------
% 12. Faz 4: headless CLI telemetrisi (tek satir JSON)
% ---------------------------------------------------------------------

% 12a. Dosya modu: loopback RX WAV -> tek satir JSON + schema
cli_out = evalc("cli_listen('input', res_lb.paths.wav_rx, 'profile', 'audible', 'json_out', fullfile(tmpdir, 'cli.json'));");
cli_out = strtrim(cli_out);
assert(isempty(strfind(cli_out, sprintf('\n'))));
C_cli = jsondecode(cli_out);
assert(C_cli.ok == true);
assert(strcmp(C_cli.schema, 'acoustic-dfa.telemetry/1.0'));
assert(strcmp(C_cli.engine_version, cfg.version));
assert(strcmp(C_cli.mode, 'file'));
assert(strcmp(C_cli.status, 'ACCEPT'));
assert(C_cli.accepted && C_cli.integrity_ok && C_cli.crc8_match);
assert(C_cli.auth_ok && C_cli.mac_match);
assert(isfinite(C_cli.sequence_number));
assert(strcmp(C_cli.payload_hex, 'DEADBEEF'));
assert(C_cli.sync.found && C_cli.sync.start_aligned);
assert(C_cli.detection.channel_present);
assert(C_cli.sample_rate_hz == cfg.fs);
cfg_cli = config('audible', '', 'frame');
assert(isequal(C_cli.detection.band_hz(:), cfg_cli.band(:)));
assert(C_cli.duration_sec > 0);
C_cli_file = jsondecode(fileread(fullfile(tmpdir, 'cli.json')));
assert(strcmp(C_cli_file.status, 'ACCEPT'));
assert(C_cli_file.auth_ok == true);
assert(strcmp(C_cli_file.payload_hex, 'DEADBEEF'));

% 12b. Yalnizca gurultu: tek satir JSON, IDLE, yanlis kabul yok
cli_noise_out = evalc("cli_listen('input', fullfile(tmpdir, 'noise.wav'), 'profile', 'audible');");
cli_noise_out = strtrim(cli_noise_out);
assert(isempty(strfind(cli_noise_out, sprintf('\n'))));
C_noise = jsondecode(cli_noise_out);
assert(C_noise.ok == true);
assert(strcmp(C_noise.status, 'IDLE'));
assert(~C_noise.accepted);
assert(~C_noise.detection.channel_present);
assert(~C_noise.sync.found);

% 12c. Hata yolu: gecersiz WAV yolu -> ok=false, tek satir JSON
cli_err_out = evalc("cli_listen('input', fullfile(tmpdir, 'yok.wav'));");
cli_err_out = strtrim(cli_err_out);
assert(isempty(strfind(cli_err_out, sprintf('\n'))));
C_err = jsondecode(cli_err_out);
assert(C_err.ok == false);
assert(strcmp(C_err.status, 'ERROR'));
assert(strcmp(C_err.mode, 'file'));
assert(~isempty(C_err.error));
assert(~C_err.accepted);

% ---------------------------------------------------------------------
% 12d. Faz 6: kayan pencere streaming + JSONL + seq dedupe
% ---------------------------------------------------------------------
cfg_st = config('audible', '', 'frame');
cfg_st.tx.snr_db = 20;
[y_st1, ~] = tx_modulator(uint8([1 2 3 4]), cfg_st, 'seq_num', 60);
[y_st2, ~] = tx_modulator(uint8([5 6 7 8]), cfg_st, 'seq_num', 61);
st_gap = round(0.2 * cfg_st.fs);
wav_st = fullfile(tmpdir, 'stream_two.wav');
audiowrite(wav_st, [y_st1; zeros(st_gap, 1); y_st2], cfg_st.fs);
jsonl_st = fullfile(tmpdir, 'stream_two.jsonl');

st_cmd = sprintf(['cli_listen(''input'',''%s'',''stream'',true,' ...
                  '''window_sec'',5.0,''hop_sec'',0.5,' ...
                  '''max_packets'',2,''jsonl_out'',''%s'');'], ...
                 wav_st, jsonl_st);
st_out = evalc(st_cmd);
st_out = strtrim(st_out);
st_lines = strsplit(st_out, sprintf('\n'));
assert(numel(st_lines) == 2);
assert(isempty(strfind(st_out, sprintf('\n\n'))));
C_st1 = jsondecode(st_lines{1});
C_st2 = jsondecode(st_lines{2});
assert(C_st1.streaming.enabled && C_st2.streaming.enabled);
assert(strcmp(C_st1.mode, 'stream') && strcmp(C_st2.mode, 'stream'));
assert(C_st1.sequence_number == 60 && C_st2.sequence_number == 61);
assert(strcmp(C_st1.payload_hex, '01020304'));
assert(strcmp(C_st2.payload_hex, '05060708'));
assert(C_st1.auth_ok && C_st2.auth_ok);
assert(C_st1.mac_match && C_st2.mac_match);
assert(C_st2.streaming.emitted_index == 2);
st_file_lines = strsplit(strtrim(fileread(jsonl_st)), sprintf('\n'));
assert(numel(st_file_lines) == 2);

% Ayni seq_num tekrar eden WAV: yalnizca bir benzersiz satir emit edilmeli.
wav_dup = fullfile(tmpdir, 'stream_dup.wav');
audiowrite(wav_dup, [y_st1; zeros(st_gap, 1); y_st1], cfg_st.fs);
st_dup_out = evalc(sprintf(['cli_listen(''input'',''%s'',''stream'',true,' ...
                            '''window_sec'',5.0,''hop_sec'',0.5,' ...
                            '''max_packets'',2);'], wav_dup));
st_dup_lines = strsplit(strtrim(st_dup_out), sprintf('\n'));
assert(numel(st_dup_lines) == 1);
C_dup = jsondecode(st_dup_lines{1});
assert(C_dup.sequence_number == 60);
assert(C_dup.streaming.unique_sequences == 1);

% ---------------------------------------------------------------------
% 13. Faz 5: tekrarlı loopback + rastgele payload
% ---------------------------------------------------------------------
% Her trial ayri TX/RX; varsayilan WAV artefaktlarini degistirdigi icin
% dosya/CLI testlerinden sonra kosar.
res_lbr = loopback_test('mode', 'sim', 'profile', 'audible', ...
                        'payload', 'random', 'repeat', 3, 'lead', 0.2, ...
                        'snr', 40, 'channel', false, 'seed', 2025, ...
                        'out', fullfile(tmpdir, 'loopback_repeat.json'), ...
                        'quiet', true);
assert(res_lbr.repeat == 3);
assert(res_lbr.attempts == 3);
assert(numel(res_lbr.trials) == 3);
assert(res_lbr.accepted_count == 3);
assert(res_lbr.dfa_accepted_count == 3);
assert(strcmp(res_lbr.dfa_status, 'ACCEPT'));
assert(numel(res_lbr.dfa_reasons) == 3);
assert(res_lbr.capture_ok_count == 3);
assert(res_lbr.capture_fail_count == 0);
assert(res_lbr.auth_ok_count == 3);
assert(res_lbr.mac_match_count == 3);
assert(res_lbr.replay_count == 0);
assert(isequal(res_lbr.sequence_numbers, [0 1 2]));
assert(res_lbr.capture_ok);
assert(abs(res_lbr.success_rate - 1) < 1e-9);
assert(strcmp(res_lbr.status, 'ACCEPT'));
assert(strcmp(res_lbr.payload_mode, 'random'));
assert(strcmp(res_lbr.payload_hex, 'RANDOM'));
assert(numel(res_lbr.payloads) == 3);
for k = 1:3
  assert(numel(res_lbr.trials(k).payload_hex) == 8);
  assert(strcmp(res_lbr.trials(k).status, 'ACCEPT'));
  assert(strcmp(res_lbr.trials(k).payload_mode, 'random'));
  assert(res_lbr.trials(k).auth_ok);
  assert(res_lbr.trials(k).mac_match);
  assert(res_lbr.trials(k).sequence_number == k - 1);
  assert(res_lbr.trials(k).capture_ok);
  assert(res_lbr.trials(k).capture.ok);
  assert(res_lbr.trials(k).capture.peak > 0);
  assert(isfield(res_lbr.trials(k).capture, 'clip_fraction'));
  assert(res_lbr.trials(k).capture.clip_fraction == 0);
  assert(~res_lbr.trials(k).capture.clipped);
end
R_lbr = jsondecode(fileread(res_lbr.paths.report_json));
assert(R_lbr.repeat == 3);
assert(R_lbr.accepted_count == 3);
assert(R_lbr.dfa_accepted_count == 3);
assert(strcmp(R_lbr.dfa_status, 'ACCEPT'));
assert(R_lbr.auth_ok_count == 3);
assert(R_lbr.mac_match_count == 3);
assert(R_lbr.replay_count == 0);
assert(numel(R_lbr.dfa_reasons) == 3);
assert(R_lbr.capture_ok_count == 3);
assert(R_lbr.capture_fail_count == 0);
assert(R_lbr.capture_ok);
assert(numel(R_lbr.trials) == 3);
assert(R_lbr.trials(1).capture.ok);

% 13b. Varsayilan MIN_PEAK ve MAX_CLIP config'ten gelir.
assert(abs(res_lbr.trials(1).capture.min_peak - ...
           cfg_f.loopback.live_min_peak) < 1e-12);
assert(abs(res_lbr.trials(1).capture.max_clip_fraction - ...
           cfg_f.loopback.max_clip_fraction) < 1e-12);

% 13c. Repeat ozeti de kayit sagligini yansitir: tum trial'lar dusuk
% seviyedeyse DFA kabul etse bile ust seviye REJECT/low_level olur.
res_lbr_low = loopback_test('mode', 'sim', 'profile', 'audible', ...
                            'payload', 'random', 'repeat', 3, 'lead', 0.2, ...
                            'snr', 40, 'channel', false, 'seed', 2026, ...
                            'min_peak', 2.0, ...
                            'out', fullfile(tmpdir, 'loopback_repeat_low.json'), ...
                            'quiet', true);
assert(res_lbr_low.accepted_count == 0);
assert(res_lbr_low.dfa_accepted_count == 3);
assert(res_lbr_low.capture_ok_count == 0);
assert(res_lbr_low.capture_fail_count == 3);
assert(strcmp(res_lbr_low.status, 'REJECT'));
assert(strcmp(res_lbr_low.threat_level, 'low_level'));
assert(~res_lbr_low.accepted);

% 13d. Dusuk RX tepe genligi: DFA goreli esiklerle cozse bile trial
% reddedilmeli; boylece USB/ses cihazi dropout'i basari gibi gorunmez.
[y_low_src, ~] = tx_modulator('0xDEADBEEF', cfg_f, ...
                              fullfile(tmpdir, 'low_src.wav'));
low_wav = fullfile(tmpdir, 'low_rx.wav');
audiowrite(low_wav, 1e-3 * y_low_src, cfg_f.fs);
res_low = loopback_test('mode', 'file', 'input', low_wav, ...
                        'profile', 'audible', 'min_peak', 0.123, ...
                        'out', fullfile(tmpdir, 'loopback_low.json'), ...
                        'quiet', true);
assert(abs(res_low.capture.min_peak - 0.123) < 1e-12);
assert(res_low.capture.peak < 0.123);
assert(res_low.capture.clip_fraction == 0);
assert(~res_low.capture_ok);
assert(strcmp(res_low.dfa_status, 'ACCEPT'));
assert(strcmp(res_low.status, 'REJECT'));
assert(~res_low.accepted);
assert(strcmp(res_low.threat_level, 'low_level'));
assert(~isempty(strfind(res_low.capture.reason, 'low_rx_peak')));
R_low = jsondecode(fileread(res_low.paths.report_json));
assert(strcmp(R_low.status, 'REJECT'));
assert(strcmp(R_low.dfa_status, 'ACCEPT'));
assert(R_low.capture.ok == false);
assert(R_low.accepted == false);

% 13e. MIN_PEAK=0 saglik kontrolunu kapatir (DFA karari tek basina).
res_low_off = loopback_test('mode', 'file', 'input', low_wav, ...
                            'profile', 'audible', 'min_peak', 0, ...
                            'out', fullfile(tmpdir, 'loopback_low_off.json'), ...
                            'quiet', true);
assert(res_low_off.capture.min_peak == 0);
assert(res_low_off.capture_ok);
assert(strcmp(res_low_off.status, 'ACCEPT'));

% 13f. Clipping hard gate: doygun RX, DFA/CRC basarili olsa bile
% max_clip_fraction asilinca REJECT/saturated olur.
clip_wav = fullfile(tmpdir, 'clip_rx.wav');
clip_src = max(-1, min(1, 2 * y_low_src));
audiowrite(clip_wav, clip_src, cfg_f.fs);
res_clip = loopback_test('mode', 'file', 'input', clip_wav, ...
                        'profile', 'audible', 'min_peak', 0, ...
                        'out', fullfile(tmpdir, 'loopback_clip.json'), ...
                        'quiet', true);
assert(res_clip.capture.clip_fraction > cfg_f.loopback.max_clip_fraction);
assert(res_clip.capture.clipped);
assert(~res_clip.capture_ok);
assert(~res_clip.accepted);
assert(strcmp(res_clip.status, 'REJECT'));
assert(strcmp(res_clip.threat_level, 'saturated'));
assert(abs(res_clip.capture.max_clip_fraction - ...
           cfg_f.loopback.max_clip_fraction) < 1e-12);
assert(~isempty(strfind(res_clip.capture.reason, 'clipped_rx')));
R_clip = jsondecode(fileread(res_clip.paths.report_json));
assert(R_clip.capture.clip_fraction > 0);
assert(R_clip.capture.clipped == true);
assert(R_clip.capture.ok == false);
assert(R_clip.accepted == false);
assert(strcmp(R_clip.status, 'REJECT'));
assert(strcmp(R_clip.threat_level, 'saturated'));

% 13g. MAX_CLIP=1 clip gate'ini kapatir; tanilama alanlari korunur.
res_clip_off = loopback_test('mode', 'file', 'input', clip_wav, ...
                            'profile', 'audible', 'min_peak', 0, ...
                            'max_clip_fraction', 1, ...
                            'out', fullfile(tmpdir, 'loopback_clip_off.json'), ...
                            'quiet', true);
assert(res_clip_off.capture.clip_fraction > 0);
assert(res_clip_off.capture.clipped);
assert(res_clip_off.capture_ok);
assert(strcmp(res_clip_off.status, 'ACCEPT'));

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
printf(' frame=%s (payload=%s, integ=%d) | tampered=%s | format=%s\n', ...
       rpt_f.status, rpt_f.payload_hex, rpt_f.integrity_ok, ...
       rpt_t.status, rpt_b2.status);
printf(' auth: mac=%d auth=%d seq=%d | wrong-key=%s/%d | replay=%s/%d\n', ...
       rpt_f.mac_match, rpt_f.auth_ok, rpt_f.sequence_number, ...
       rpt_wrong.status, any(strncmp(rpt_wrong.alarms, 'auth_failed', 11)), ...
       rpt_ar2.status, rpt_ar2.replay.detected);
printf(' stream: lines=%d seq=%d/%d dedupe_lines=%d jsonl=%d\n', ...
       numel(st_lines), C_st1.sequence_number, C_st2.sequence_number, ...
       numel(st_dup_lines), numel(st_file_lines));
printf(' sync: capture=%d/%d | lock_found=%d | preamble=%s\n', ...
       n_capture, numel(delay_grid), rpt_f.sync.found, ...
       cfg_f.frames.preamble_pattern);
printf(' loopback: sim=%s file=%s | calib_prom=%.1f | mc_channel=%s\n', ...
       res_lb.status, res_lbf.status, ...
       cal_n.recommended.min_prominence_db, ...
       mat2str(r_mc_ch.p_accept, 2));
printf(' loopback repeat: trials=%d accepted=%d status=%s random=%s capture=%d/%d\n', ...
       res_lbr.repeat, res_lbr.accepted_count, res_lbr.status, ...
       res_lbr.payload_mode, res_lbr.capture_ok_count, res_lbr.repeat);
printf(' low-rx: dfa=%s trial=%s capture=%d peak=%.4f min=%.3f | off=%s\n', ...
       res_low.dfa_status, res_low.status, res_low.capture_ok, ...
       res_low.capture.peak, res_low.capture.min_peak, res_low_off.status);
printf(' low-rx repeat: accepted=%d dfa=%d capture=%d/%d status=%s threat=%s\n', ...
       res_lbr_low.accepted_count, res_lbr_low.dfa_accepted_count, ...
       res_lbr_low.capture_ok_count, res_lbr_low.repeat, ...
       res_lbr_low.status, res_lbr_low.threat_level);
printf(' clip: fraction=%.3f gate=%.3f capture_ok=%d threat=%s | off=%s\n', ...
       res_clip.capture.clip_fraction, res_clip.capture.max_clip_fraction, ...
       res_clip.capture_ok, res_clip.threat_level, res_clip_off.status);

printf(' cli: file=%s noise=%s error=%d | oneline=1\n', ...
       C_cli.status, C_noise.status, ~C_err.ok);
