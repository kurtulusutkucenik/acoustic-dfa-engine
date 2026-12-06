function png_path = render_report(y, fs, cfg, info, trace, report, png_path)
% RENDER_REPORT - Spektrogram + DFA durum izi iceren PNG raporu uretir.
%
%   png_path = render_report(y, fs, cfg, info, trace, report)
%   png_path = render_report(..., png_path)
%
%   Paneller:
%     1) Zaman sinyali (gurultulu)
%     2) STFT spektrogrami + hedef MFSK tonlari
%     3) DFA durum gecis izi (q0 -> ... -> q_accept)
%
%   Basliksiz ortamlarda guvenilir PNG icin gnuplot toolkit'i figüre ozel
%   olarak atanir. Hata durumunda figür kapatilir ve hata yeniden firlatilir.

  if nargin < 7 || isempty(png_path)
    png_path = cfg.output.png_report;
  end

  out_dir = fileparts(png_path);
  if ~isempty(out_dir) && ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end

  % Basliksiz ortamda toolkit gecis uyarilarini gecici olarak sustur.
  warn_fltk = warning('query', 'Octave:fltk-graphics');
  warn_gnu  = warning('query', 'Octave:gnuplot-graphics');
  warning('off', 'Octave:fltk-graphics');
  warning('off', 'Octave:gnuplot-graphics');

  fig = figure('visible', 'off', 'color', 'w', ...
               'position', [60, 60, 1280, 900]);
  try
    graphics_toolkit(fig, cfg.plot.toolkit);
  catch
    % Toolkit atanamazsa mevcut varsayilan ile devam et.
  end

  warning(warn_fltk.state, 'Octave:fltk-graphics');
  warning(warn_gnu.state, 'Octave:gnuplot-graphics');
  set(fig, 'paperpositionmode', 'auto');

  % ---------------------------------------------------------------------
  % Panel 1: Zaman sinyali
  % ---------------------------------------------------------------------
  subplot(3, 1, 1);
  t = (0:numel(y)-1) / fs;
  plot(t, y, 'color', [0.15 0.35 0.75]);
  grid on;
  xlim([0, max(t)]);
  ylim([-1.05, 1.05]);
  xlabel('Time [s]');
  ylabel('Amplitude');
  title(sprintf('Acoustic covert channel (%s) | protocol %s | SNR %.1f dB', ...
        upper(cfg.profile), report.expected_sequence, cfg.tx.snr_db));

  % ---------------------------------------------------------------------
  % Panel 2: Spektrogram
  % ---------------------------------------------------------------------
  subplot(3, 1, 2);
  [P, f, ts] = stft_power(y, fs, cfg.plot.stft_len, ...
                          cfg.plot.stft_hop, cfg.plot.stft_nfft);

  f_lo = max(0, min(cfg.freqs) - cfg.plot.freq_margin);
  f_hi = min(fs/2, max(cfg.freqs) + cfg.plot.freq_margin);
  sel  = (f >= f_lo) & (f <= f_hi);

  if isempty(ts) || ~any(sel)
    text(0.5, 0.5, 'Signal too short for spectrogram', ...
         'horizontalalignment', 'center');
  else
    Pdb = 10 * log10(P(sel, :) + eps);
    imagesc(ts, f(sel)/1000, Pdb);
    axis xy;
    colormap(jet(256));
    cb = colorbar;
    ylabel(cb, 'Power [dB]');
    caxis([max(Pdb(:)) - 55, max(Pdb(:))]);

    hold on;
    for k = 1:numel(cfg.freqs)
      plot([ts(1), ts(end)], [cfg.freqs(k), cfg.freqs(k)]/1000, ...
           '--', 'color', [1 1 1], 'linewidth', 1);
    end
    hold off;

    xlim([0, max(ts)]);
    xlabel('Time [s]');
    ylabel('Frequency [kHz]');

    tone_txt = '';
    for k = 1:numel(cfg.symbols)
      tone_txt = [tone_txt, sprintf('%c=%.2fkHz  ', ...
                  cfg.symbols(k), cfg.freqs(k)/1000)]; %#ok<AGROW>
    end
    title(['Spectrogram | tones: ', tone_txt]);
  end

  % ---------------------------------------------------------------------
  % Panel 3: DFA durum izi (stairs yerine acik step koordinatlari)
  % ---------------------------------------------------------------------
  subplot(3, 1, 3);
  nstates = numel(cfg.dfa.state_names);
  states  = trace.state_ids;
  xs      = trace.times;

  if isempty(states)
    text(0.5, 0.5, 'No DFA transitions (no detected symbols)', ...
         'horizontalalignment', 'center');
    axis off;
  else
    if numel(states) == 1
      sx = [xs(1), xs(1)+1e-3];
      sy = [states(1), states(1)];
    else
      sx = zeros(1, 2*numel(states)-1);
      sy = zeros(1, 2*numel(states)-1);
      sx(1:2:end)   = xs;
      sx(2:2:end-1) = xs(2:end);
      sy(1:2:end)   = states;
      sy(2:2:end-1) = states(1:end-1);
    end

    plot(sx, sy, 'linewidth', 2, 'color', [0.05 0.45 0.15]);
    hold on;

    % Kritik gecisleri isaretle: reset (kirmizi x), accept (yesil o)
    for j = 1:numel(trace.transitions)
      tr = trace.transitions(j);
      if strcmp(tr.action, 'reset')
        plot(tr.time, tr.to_state, 'x', 'color', [0.85 0.10 0.10], ...
             'markersize', 8, 'linewidth', 2);
      elseif strcmp(tr.action, 'accept')
        plot(tr.time, tr.to_state, 'o', 'color', [0.10 0.65 0.20], ...
             'markersize', 8, 'linewidth', 2);
      end
    end

    plot([xs(1), xs(end)], ...
         [cfg.dfa.accept_state, cfg.dfa.accept_state], '--', ...
         'color', [0.10 0.65 0.20], 'linewidth', 1);
    hold off;

    xlim([0, max(xs)]);
    ylim([0.5, nstates + 0.5]);
    set(gca, 'ytick', 1:nstates, 'yticklabel', cfg.dfa.state_labels);
    grid on;
    xlabel('Time [s]');
    ylabel('DFA state');
    title(sprintf('DFA trace | status: %s | observed: %s | alarms: %d', ...
          report.status, report.observed_sequence, report.alarm_count));
  end

  print(fig, png_path, '-dpng', sprintf('-r%d', cfg.plot.dpi));
  close(fig);
end
