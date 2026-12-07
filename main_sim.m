% MAIN_SIM - Uctan uca akustik gizli kanal + DFA simulasyonu.
%
%   Calistirma (proje kok dizininde):
%       octave --no-gui --eval "main_sim"
%   veya Octave/GUI icinde:
%       main_sim
%
%   Senaryolar:
%     1) Gecerli SABE mesaji: TX -> WAV -> DSP -> DFA (kabul)
%     2) Yetkisiz/eksik SAE mesaji: DFA ihlal alarmi (red)
%     3) Yalnizca ortam gurultusu: IDS yanlis pozitif kontrolu
%     4) SNR supurme tablosu: dayaniklilik siniri
%     5) Kanal bozulmalari: frekans/saat kaymasi, gecikme, yanki
%     6) Faz 1: over-the-air payload cercevesi + gomulu CRC-8
%     7) Faz 2: preamble senkronizasyonu + rastgele baslangic gecikmesi
%
%   Ciktilar: out/*.wav, out/*.json, out/simulation_report.png

clear;
close all;
clc;

% -----------------------------------------------------------------------
% 0. Yol kurulumu ve ortam kontrolu
% -----------------------------------------------------------------------
project_root = fileparts(mfilename('fullpath'));
if isempty(project_root)
  project_root = pwd;
end
addpath(project_root);
addpath(fullfile(project_root, 'lib'));

if exist('OCTAVE_VERSION', 'builtin') == 0
  error('main_sim:octave', ...
        'Bu proje GNU Octave icin tasarlanmistir (MATLAB uyumlulugu garanti degil).');
end
pkg load signal;

cfg = config(getenv('DFA_PROFILE'));
if ~exist(cfg.output.dir, 'dir')
  mkdir(cfg.output.dir);
end

printf('==============================================================\n');
printf(' ACOUSTIC DFA ENGINE - GNU Octave simulasyonu\n');
printf('==============================================================\n');
printf(' Profile      : %s\n', upper(cfg.profile));
printf(' fs           : %d Hz\n', cfg.fs);
printf(' Frame / hop  : %d / %d samples (%.1f / %.1f ms)\n', ...
       cfg.frame_len, cfg.hop_len, 1000*cfg.frame_len/cfg.fs, ...
       1000*cfg.hop_len/cfg.fs);
printf(' Symbol/guard : %.0f / %.0f ms\n', ...
       1000*cfg.tx.symbol_dur, 1000*cfg.tx.guard_dur);
printf(' Alphabet     : %s (idle=%s)\n', cfg.symbols, cfg.idle_symbol);
printf(' Frequencies  : %s Hz\n', mat2str(cfg.freqs));
printf(' Protocol     : %s (%s)\n', cfg.protocol.sequence, cfg.protocol.description);
printf(' DFA states   : %d\n', numel(cfg.dfa.state_names));

% -----------------------------------------------------------------------
% 1. Nominal senaryo: gecerli SABE mesaji
% -----------------------------------------------------------------------
printf('\n[1] NOMINAL MESSAGE: %s\n', cfg.protocol.sequence);
printf('--------------------------------------------------------------\n');

[tx_y, tx_meta] = tx_modulator(cfg.protocol.sequence, cfg, cfg.output.wav_nominal);
printf(' TX : %d samples (%.3f s), WAV -> %s\n', ...
       numel(tx_y), tx_meta.duration, cfg.output.wav_nominal);

[rx_symbols, rx_info] = dsp_frontend(cfg.output.wav_nominal, cfg);
printf(' RX : %d frames, %d tonal, active_ratio=%.3f, channel_present=%d\n', ...
       rx_info.detection.total_frames, rx_info.detection.active_frames, ...
       rx_info.detection.active_ratio, rx_info.detection.channel_present);
printf(' RX symbols (RLE): %s\n', compact_sequence(rx_symbols));

[report, trace, json_txt] = dfa_engine(rx_symbols, cfg, rx_info, ...
                                       cfg.output.json_nominal);
printf(' DFA: status=%s | final=%s | accepted=%d | alarms=%d | threat=%s\n', ...
       report.status, report.final_state, report.accepted, ...
       report.alarm_count, report.ids.threat_level);
printf(' CRC8: expected=%d observed=%d match=%d\n', ...
       report.expected_crc8, report.observed_crc8, report.crc8_match);
printf('      observed=%s | reason=%s\n', ...
       report.observed_sequence, report.decision_reason);
if report.alarm_count > 0
  for k = 1:report.alarm_count
    printf('      alarm[%d]: %s\n', k, report.alarms{k});
  end
end
printf(' JSON -> %s\n', cfg.output.json_nominal);
disp(json_txt);

if cfg.plot.enabled
  try
    png_file = render_report(tx_y, cfg.fs, cfg, rx_info, trace, report, ...
                             cfg.output.png_report);
    printf(' PNG  -> %s\n', png_file);
  catch err
    warning('main_sim:render', 'Grafik uretilemedi: %s', err.message);
    close all;
  end
end

% -----------------------------------------------------------------------
% 2. Negatif senaryo: yetkisiz / eksik protokol (SAE)
% -----------------------------------------------------------------------
printf('\n[2] UNAUTHORIZED MESSAGE: %s\n', cfg.demo.unauthorized_seq);
printf('--------------------------------------------------------------\n');

cfg_bad = cfg;
cfg_bad.tx.seed = cfg.tx.seed + 7;
[~, bad_meta] = tx_modulator(cfg.demo.unauthorized_seq, cfg_bad, ...
                             cfg.output.wav_unauthorized);
[bad_symbols, bad_info] = dsp_frontend(cfg.output.wav_unauthorized, cfg_bad);
[bad_report, ~, bad_json] = dfa_engine(bad_symbols, cfg_bad, bad_info, ...
                                       cfg.output.json_unauthorized);

printf(' TX : %s (%d symbols), WAV -> %s\n', ...
       bad_meta.symbols, numel(bad_meta.symbols), cfg.output.wav_unauthorized);
printf(' RX : %s\n', compact_sequence(bad_symbols));
printf(' DFA: status=%s | final=%s | accepted=%d | alarms=%d | threat=%s\n', ...
       bad_report.status, bad_report.final_state, ...
       bad_report.accepted, bad_report.alarm_count, ...
       bad_report.ids.threat_level);
printf(' CRC8: expected=%d observed=%d match=%d\n', ...
       bad_report.expected_crc8, bad_report.observed_crc8, ...
       bad_report.crc8_match);
for k = 1:bad_report.alarm_count
  printf('      alarm[%d]: %s\n', k, bad_report.alarms{k});
end
printf(' JSON -> %s\n', cfg.output.json_unauthorized);
disp(bad_json);

% -----------------------------------------------------------------------
% 3. IDS: yalnizca ortam gurultusu (yanlis pozitif kontrolu)
% -----------------------------------------------------------------------
printf('\n[3] AMBIENT NOISE / IDS SCAN\n');
printf('--------------------------------------------------------------\n');

n_noise = round(cfg.demo.noise_duration * cfg.fs);
randn('seed', cfg.demo.noise_seed);
noise = cfg.demo.noise_rms * randn(n_noise, 1);
audiowrite(cfg.output.wav_noise, noise, cfg.fs);

[noise_symbols, noise_info] = dsp_frontend(cfg.output.wav_noise, cfg);
[noise_report, ~, noise_json] = dfa_engine(noise_symbols, cfg, noise_info, ...
                                           cfg.output.json_noise);

printf(' WAV : %s (%.1f s, RMS=%.3f)\n', ...
       cfg.output.wav_noise, cfg.demo.noise_duration, cfg.demo.noise_rms);
printf(' IDS : tonal_frames=%d/%d (%.2f%%), channel_present=%d\n', ...
       noise_info.detection.active_frames, noise_info.detection.total_frames, ...
       100*noise_info.detection.active_ratio, ...
       noise_info.detection.channel_present);
printf(' DFA : status=%s | observed="%s" | alarms=%d | threat=%s\n', ...
       noise_report.status, noise_report.observed_sequence, ...
       noise_report.alarm_count, noise_report.ids.threat_level);
printf(' JSON -> %s\n', cfg.output.json_noise);
disp(noise_json);

% -----------------------------------------------------------------------
% 4. SNR dayaniklilik supurmesi (ayni gurultu tohumu, artan gurultu)
% -----------------------------------------------------------------------
printf('\n[4] SNR ROBUSTNESS SWEEP (protocol %s)\n', cfg.protocol.sequence);
printf('--------------------------------------------------------------\n');
printf(' SNR[dB] | tonal | observed | status | alarms\n');
printf(' --------+-------+----------+--------+-------\n');

for snr = cfg.demo.snr_sweep
  cfg_snr = cfg;
  cfg_snr.tx.snr_db = snr;

  [y_snr, ~] = tx_modulator(cfg.protocol.sequence, cfg_snr);
  [sym_snr, info_snr] = dsp_frontend(y_snr, cfg_snr);
  [rep_snr, ~] = dfa_engine(sym_snr, cfg_snr, info_snr);

  printf(' %7.1f | %5d | %-8s | %-6s | %d\n', ...
         snr, sum(sym_snr ~= cfg_snr.idle_symbol), ...
         rep_snr.observed_sequence, rep_snr.status, rep_snr.alarm_count);
end

% -----------------------------------------------------------------------
% 5. Kanal bozulmalari: frekans/saat kaymasi, gecikme ve yanki
% -----------------------------------------------------------------------
printf('\n[5] CHANNEL IMPAIRMENTS\n');
printf('--------------------------------------------------------------\n');

cfg_ch = cfg;
cfg_ch.channel.enabled        = true;
cfg_ch.channel.freq_offset_hz = cfg.demo.channel.freq_offset_hz;
cfg_ch.channel.clock_ppm      = cfg.demo.channel.clock_ppm;
cfg_ch.channel.delay_ms       = cfg.demo.channel.delay_ms;
cfg_ch.channel.jitter_ms      = 2.0;
cfg_ch.channel.echo_delay_ms  = cfg.demo.channel.echo_delay_ms;
cfg_ch.channel.echo_gain      = cfg.demo.channel.echo_gain;

[tx_clean, ~] = tx_modulator(cfg.protocol.sequence, cfg_ch);
[rx_channel, channel_meta] = channel_sim(tx_clean, cfg_ch);
audiowrite(cfg.output.wav_channel, rx_channel, cfg.fs);

[sym_channel, info_channel] = dsp_frontend(rx_channel, cfg_ch);
info_channel.channel = channel_meta;
[rpt_channel, ~, json_channel] = dfa_engine(sym_channel, cfg_ch, ...
                                             info_channel, ...
                                             cfg.output.json_channel);

printf(' Kanal: df=%+.1f Hz | clock=%+.0f ppm | delay=%d samples | echo=%.2f@%.0f ms\n', ...
       channel_meta.freq_offset_hz, channel_meta.clock_ppm, ...
       channel_meta.delay_samples, channel_meta.echo_gain, ...
       channel_meta.echo_delay_ms);
printf(' RX  : %s | estimated mean freq=%.1f Hz\n', ...
       compact_sequence(sym_channel), ...
       mean(info_channel.estimated_freq(isfinite(info_channel.estimated_freq))));
printf(' DFA : status=%s | final=%s | observed=%s | alarms=%d | threat=%s\n', ...
       rpt_channel.status, rpt_channel.final_state, ...
       rpt_channel.observed_sequence, rpt_channel.alarm_count, ...
       rpt_channel.ids.threat_level);
printf(' JSON -> %s\n', cfg.output.json_channel);
disp(json_channel);

% -----------------------------------------------------------------------
% 6. Faz 1: gercek over-the-air payload cercevesi + gomulu CRC-8
% -----------------------------------------------------------------------
printf('\n[6] OVER-THE-AIR PAYLOAD FRAME (Phase 1)\n');
printf('--------------------------------------------------------------\n');

cfg_frame = config(cfg.profile, '', 'frame');
cfg_frame.tx.snr_db    = 20;
cfg_frame.plot.enabled = logical(cfg.plot.enabled);

payload_frame = cfg.demo.frame_payload_bytes;
fr_enc = frame_encode(payload_frame, cfg_frame);

printf(' Band        : [%d, %d] Hz | %d tones (START + 16 data + END)\n', ...
       cfg_frame.band(1), cfg_frame.band(2), numel(cfg_frame.freqs));
printf(' Payload     : %s (%d bytes)\n', ...
       mat2str(double(payload_frame)), numel(payload_frame));
printf(' Frame       : %s\n', fr_enc.layout);
printf(' Symbols     : %s (cekirdek)\n', fr_enc.symbol_string);
printf(' TX sequence : %s (preamble dahil)\n', fr_enc.tx_symbol_string);
printf(' SEQ / MAC   : %d / %s\n', fr_enc.sequence_number, fr_enc.mac_tag_hex);
printf(' CRC-8 (TX)  : 0x%02X\n', fr_enc.crc8);

[y_frame, meta_frame] = tx_modulator(payload_frame, cfg_frame, ...
                                     cfg_frame.output.wav_frame);
printf(' TX : %d samples (%.3f s), WAV -> %s\n', ...
       numel(meta_frame.active_mask), meta_frame.duration, ...
       cfg_frame.output.wav_frame);

[sym_frame, info_frame] = dsp_frontend(cfg_frame.output.wav_frame, cfg_frame);
[rpt_frame, trc_frame, json_frame] = dfa_engine(sym_frame, cfg_frame, ...
                                                info_frame, ...
                                                cfg_frame.output.json_frame);

printf(' RX bursts   : %s\n', rpt_frame.observed_sequence);
printf(' DFA  : status=%s | integrity=%d | crc_match=%d | mac=%d | seq=%d | threat=%s\n', ...
       rpt_frame.status, rpt_frame.integrity_ok, rpt_frame.crc8_match, ...
       rpt_frame.mac_match, rpt_frame.sequence_number, ...
       rpt_frame.ids.threat_level);
printf(' RX payload  : %s (recv CRC-8 0x%02X, computed 0x%02X)\n', ...
       rpt_frame.payload_hex, rpt_frame.received_crc8, ...
       rpt_frame.computed_crc8);
if rpt_frame.alarm_count > 0
  for k = 1:rpt_frame.alarm_count
    printf('      alarm[%d]: %s\n', k, rpt_frame.alarms{k});
  end
end
printf(' JSON -> %s\n', cfg_frame.output.json_frame);

% Bozulma demosu: payload sembolune sembol duzeyinde hata enjekte et.
tampered = fr_enc.symbol_string;
tampered(4) = 'F';   % ilk payload nibble (S + 2 SEQ sembolu sonrasi)
if tampered(4) == fr_enc.symbol_string(4)
  tampered(4) = '0';
end
frames_tamper = frame_frames_from_symbols(tampered, cfg_frame);
[rpt_tamper, ~, json_tamper] = dfa_engine(frames_tamper, cfg_frame, [], ...
                                          cfg_frame.output.json_frame_tamper);
printf('\n Tampered    : %s (1 payload sembolu bozuldu)\n', tampered);
printf(' DFA  : status=%s | integrity=%d | alarms=%d | threat=%s\n', ...
       rpt_tamper.status, rpt_tamper.integrity_ok, ...
       rpt_tamper.alarm_count, rpt_tamper.ids.threat_level);
for k = 1:rpt_tamper.alarm_count
  printf('      alarm[%d]: %s\n', k, rpt_tamper.alarms{k});
end
printf(' JSON -> %s\n', cfg_frame.output.json_frame_tamper);

if cfg_frame.plot.enabled
  try
    png_frame = fullfile(cfg.output.dir, 'frame_report.png');
    png_file = render_report(y_frame, cfg.fs, cfg_frame, ...
                             info_frame, trc_frame, rpt_frame, png_frame);
    printf(' PNG  -> %s\n', png_file);
  catch err
    warning('main_sim:render', 'Cerceve grafigi uretilemedi: %s', err.message);
    close all;
  end
end

% -----------------------------------------------------------------------
% 7. Faz 2: preamble senkronizasyonu + rastgele baslangic gecikmesi
% -----------------------------------------------------------------------
printf('\n[7] SYNCHRONIZATION / PREAMBLE (Phase 2)\n');
printf('--------------------------------------------------------------\n');

cfg_sync = cfg_frame;
cfg_sync.tx.snr_db    = 18;
cfg_sync.frames.seq_num = 1;
cfg_sync.plot.enabled = logical(cfg.plot.enabled);
[y_sync, meta_sync] = tx_modulator(payload_frame, cfg_sync, ...
                                   cfg_sync.output.wav_frame_sync);

rand('seed', 24680);
delay_s = 2.0 * rand();                 % 0-2 s rastgele on gecikme
nlead   = round(delay_s * cfg_sync.fs);
randn('seed', 24681);
lead    = 0.01 * randn(nlead, 1);       % onceki sessizlik / hafif gurultu
y_delayed = [lead; y_sync];

printf(' Preamble    : %s (Barker-benzeri, %d sembol)\n', ...
       cfg_sync.frames.preamble_pattern, ...
       numel(cfg_sync.frames.preamble_pattern));
printf(' TX symbols  : %s\n', meta_sync.symbols);
printf(' Random lead : %.3f s (%d samples) onceki sessizlik/gurultu\n', ...
       delay_s, nlead);

[sym_sync, info_sync] = dsp_frontend(y_delayed, cfg_sync);
[rpt_sync, trc_sync, json_sync] = dfa_engine(sym_sync, cfg_sync, info_sync, ...
                                             cfg_sync.output.json_frame_sync);

if isfield(info_sync, 'sync') && info_sync.sync.found
  printf(' SYNC        : locked at t=%.3f s (lead idle=%d frames)\n', ...
         info_sync.sync.lock_time, info_sync.sync.lead_idle_frames);
  printf(' START       : aligned=%d at frame %d (t=%.3f s)\n', ...
         info_sync.sync.start_aligned, info_sync.sync.start_frame, ...
         info_sync.sync.start_time);
else
  printf(' SYNC        : not locked\n');
end
printf(' DFA         : status=%s | integrity=%d | payload=%s | threat=%s\n', ...
       rpt_sync.status, rpt_sync.integrity_ok, rpt_sync.payload_hex, ...
       rpt_sync.ids.threat_level);
if rpt_sync.alarm_count > 0
  for k = 1:rpt_sync.alarm_count
    printf('      alarm[%d]: %s\n', k, rpt_sync.alarms{k});
  end
end
printf(' JSON -> %s\n', cfg_sync.output.json_frame_sync);

if cfg_sync.plot.enabled
  try
    png_sync = render_report(y_delayed, cfg.fs, cfg_sync, info_sync, ...
                             trc_sync, rpt_sync, cfg_sync.output.png_frame_sync);
    printf(' PNG  -> %s\n', png_sync);
  catch err
    warning('main_sim:render', ...
            'Senkronizasyon grafigi uretilemedi: %s', err.message);
    close all;
  end
end

% -----------------------------------------------------------------------
% 8. Uretilen dosyalar
% -----------------------------------------------------------------------
printf('\n[8] ARTIFACTS\n');
printf('--------------------------------------------------------------\n');
files = dir(fullfile(cfg.output.dir, '*'));
for k = 1:numel(files)
  if ~files(k).isdir
    printf(' %-32s %9.1f KB\n', files(k).name, files(k).bytes/1024);
  end
end

printf('\nSimulation completed.\n');
printf('JSON reports and WAV/PNG artifacts are under: %s\n', cfg.output.dir);

