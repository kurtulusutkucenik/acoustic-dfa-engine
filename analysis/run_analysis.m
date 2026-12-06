% RUN_ANALYSIS - Monte Carlo IDS/DFA tespit ve yanlis alarm analizi.
%
%   Proje kokunden:
%       octave --no-gui --eval "run('analysis/run_analysis.m')"
%
%   veya Makefile:
%       make analysis
%
%   Ciktilar (out/analysis/):
%       detection_analysis.csv
%       detection_analysis_channel.csv   (Faz 3: kanal bozulmali gecis)
%       detection_analysis.json
%       detection_analysis.png
%
%   Bu analiz gercek zamanli bir ROC degil; sabit esik altinda SNR'a bagli
%   tespit/kabul olasiliklari ile yalnizca gurultu denemelerindeki yanlis
%   alarm oranlarini raporlar. Faz 3'te ayni izgara ikinci kez frekans
%   kaymasi + saat hatasi + yanki + jitter uygulanarak kosulur.

clear;
close all;
clc;

project_root = fileparts(fileparts(mfilename('fullpath')));
if isempty(project_root)
  project_root = pwd;
end
addpath(project_root);
addpath(fullfile(project_root, 'lib'));

if exist('OCTAVE_VERSION', 'builtin') == 0
  error('run_analysis:octave', 'Bu analiz GNU Octave icin tasarlanmistir.');
end
pkg load signal;

cfg = config(getenv('DFA_PROFILE'));
if ~exist(cfg.analysis.output_dir, 'dir')
  mkdir(cfg.analysis.output_dir);
end

printf('==============================================================\n');
printf(' MONTE CARLO IDS / DFA ANALYSIS\n');
printf('==============================================================\n');
printf(' Profile       : %s\n', upper(cfg.profile));
printf(' Protocol      : %s\n', cfg.protocol.sequence);
printf(' SNR sweep     : %s dB\n', mat2str(cfg.analysis.snr_sweep));
printf(' Signal trials : %d per SNR\n', cfg.analysis.signal_trials);
printf(' Noise trials  : %d per SNR\n', cfg.analysis.noise_trials);
printf(' Seed          : %d\n', cfg.analysis.seed);
if isfield(cfg.analysis, 'channel_enabled') && cfg.analysis.channel_enabled
  ch = cfg.analysis.channel;
  printf(' Channel pass  : +/-%g Hz, +/-%g ppm, echo %.2f @ %g ms, jitter %g ms\n', ...
         ch.freq_offset_hz, ch.clock_ppm, ch.echo_gain, ...
         ch.echo_delay_ms, ch.jitter_ms);
else
  printf(' Channel pass  : disabled (AWGN only)\n');
end
printf('\n');

res = monte_carlo_ids(cfg, cfg.analysis.snr_sweep, ...
                      cfg.analysis.signal_trials, ...
                      cfg.analysis.noise_trials);

% Faz 3: ayni SNR izgarasinda kanal bozulmali ikinci gecis.
res_ch = [];
if isfield(cfg.analysis, 'channel_enabled') && cfg.analysis.channel_enabled
  res_ch = monte_carlo_ids(cfg, cfg.analysis.snr_sweep, ...
                           cfg.analysis.channel_signal_trials, ...
                           cfg.analysis.channel_noise_trials, true);
  res.channel_pass = res_ch;
end

if isempty(res_ch)
  printf(' SNR[dB] | P(detect) | P(accept) | P(FA-IDS) | P(FA-DFA) | tonal\n');
  printf(' --------+-----------+-----------+-----------+-----------+-------\n');
  for i = 1:numel(res.snr_db)
    printf(' %7.1f | %9.3f | %9.3f | %9.3f | %9.3f | %5.1f\n', ...
           res.snr_db(i), res.p_detect(i), res.p_accept(i), ...
           res.p_false_alarm_ids(i), res.p_false_alarm_dfa(i), ...
           res.mean_tonal_frames(i));
  end
else
  printf(' SNR[dB] | P(detect) | P(acc-AWGN) | P(acc-CH) | P(FA-IDS) | P(FA-DFA) | tonal\n');
  printf(' --------+-----------+-------------+-----------+-----------+-----------+-------\n');
  for i = 1:numel(res.snr_db)
    printf(' %7.1f | %9.3f | %11.3f | %9.3f | %9.3f | %9.3f | %5.1f\n', ...
           res.snr_db(i), res.p_detect(i), res.p_accept(i), ...
           res_ch.p_accept(i), res.p_false_alarm_ids(i), ...
           res.p_false_alarm_dfa(i), res.mean_tonal_frames(i));
  end
end

% -----------------------------------------------------------------------
% CSV ve JSON ciktilari
% -----------------------------------------------------------------------
fid = fopen(cfg.analysis.csv_path, 'w');
if fid < 0
  error('run_analysis:io', 'CSV yazilamadi: %s', cfg.analysis.csv_path);
end
fprintf(fid, ['snr_db,p_detect,p_accept,p_false_alarm_ids,' ...
              'p_false_alarm_dfa,mean_tonal_frames\n']);
for i = 1:numel(res.snr_db)
  fprintf(fid, '%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n', ...
          res.snr_db(i), res.p_detect(i), res.p_accept(i), ...
          res.p_false_alarm_ids(i), res.p_false_alarm_dfa(i), ...
          res.mean_tonal_frames(i));
end
fclose(fid);

% Faz 3: kanal bozulmali gecisin ayri CSV'si (ayni SNR izgarasi).
if ~isempty(res_ch)
  fid = fopen(cfg.analysis.channel_csv_path, 'w');
  if fid < 0
    error('run_analysis:io', 'CSV yazilamadi: %s', ...
          cfg.analysis.channel_csv_path);
  end
  fprintf(fid, ['snr_db,p_detect,p_accept_channel,p_false_alarm_ids,' ...
                'p_false_alarm_dfa,mean_tonal_frames\n']);
  for i = 1:numel(res_ch.snr_db)
    fprintf(fid, '%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n', ...
            res_ch.snr_db(i), res_ch.p_detect(i), res_ch.p_accept(i), ...
            res_ch.p_false_alarm_ids(i), res_ch.p_false_alarm_dfa(i), ...
            res_ch.mean_tonal_frames(i));
  end
  fclose(fid);
end

fid = fopen(cfg.analysis.json_path, 'w');
if fid < 0
  error('run_analysis:io', 'JSON yazilamadi: %s', cfg.analysis.json_path);
end
fprintf(fid, '%s\n', jsonencode(res));
fclose(fid);

printf('\n CSV  -> %s\n', cfg.analysis.csv_path);
if ~isempty(res_ch)
  printf(' CSV  -> %s\n', cfg.analysis.channel_csv_path);
end
printf(' JSON -> %s\n', cfg.analysis.json_path);

% -----------------------------------------------------------------------
% Olasilik grafigi (basliksiz ortam icin gnuplot)
% -----------------------------------------------------------------------
try
  warn_fltk = warning('query', 'Octave:fltk-graphics');
  warn_gnu  = warning('query', 'Octave:gnuplot-graphics');
  warning('off', 'Octave:fltk-graphics');
  warning('off', 'Octave:gnuplot-graphics');

  fig = figure('visible', 'off', 'color', 'w', ...
               'position', [60, 60, 1100, 650]);
  graphics_toolkit(fig, cfg.plot.toolkit);
  warning(warn_fltk.state, 'Octave:fltk-graphics');
  warning(warn_gnu.state, 'Octave:gnuplot-graphics');

  plot(res.snr_db, res.p_detect, '-o', 'linewidth', 2, ...
       'color', [0.10 0.45 0.80], 'markerfacecolor', [0.10 0.45 0.80]);
  hold on;
  plot(res.snr_db, res.p_accept, '-s', 'linewidth', 2, ...
       'color', [0.10 0.65 0.20], 'markerfacecolor', [0.10 0.65 0.20]);
  legend_labels = {'IDS detect', 'DFA accept (AWGN)'};
  if ~isempty(res_ch)
    plot(res_ch.snr_db, res_ch.p_accept, '-d', 'linewidth', 2, ...
         'color', [0.45 0.20 0.70], 'markerfacecolor', [0.45 0.20 0.70]);
    legend_labels{end+1} = 'DFA accept (channel)';
  end
  plot(res.snr_db, res.p_false_alarm_ids, '--^', 'linewidth', 1.5, ...
       'color', [0.85 0.35 0.10]);
  plot(res.snr_db, res.p_false_alarm_dfa, ':x', 'linewidth', 1.5, ...
       'color', [0.80 0.10 0.10]);
  legend_labels{end+1} = 'IDS false alarm';
  legend_labels{end+1} = 'DFA false alarm';
  hold off;
  grid on;
  ylim([-0.02, 1.05]);
  xlim([min(res.snr_db)-0.5, max(res.snr_db)+0.5]);
  xlabel('SNR [dB]');
  ylabel('Probability');
  title(sprintf('IDS/DFA detection analysis (%s, protocol %s)', ...
                upper(cfg.profile), cfg.protocol.sequence));
  legend(legend_labels, 'location', 'southwest');
  print(fig, cfg.analysis.png_path, '-dpng', '-r110');
  close(fig);
  printf(' PNG  -> %s\n', cfg.analysis.png_path);
catch err
  warning('run_analysis:plot', 'Analiz grafigi uretilemedi: %s', err.message);
  close all;
end

printf('\nAnalysis completed.\n');
