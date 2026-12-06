function results = monte_carlo_ids(cfg, snr_list, n_signal, n_noise, use_channel)
% MONTE_CARLO_IDS - IDS/DFA tespit ve yanlis alarm oranlarini olcer.
%
%   results = monte_carlo_ids(cfg)
%   results = monte_carlo_ids(cfg, snr_list, n_signal, n_noise, use_channel)
%
%   Her SNR icin:
%     * n_signal adet gecerli SABE (veya cfg.protocol.sequence) iletimi
%       uretilir; IDS tespiti ve DFA kabulu sayilir.
%     * n_noise adet yalnizca gurultu denemesi uretilir; yanlis alarm
%       oranlari olculur.
%
%   use_channel=true ise her denemeye channel_sim.m ile akustik kanal
%   bozulmalari (frekans kaymasi, saat hatasi, yanki, jitter) uygulanir.
%   Bozulma buyuklukleri cfg.analysis.channel.* ust sinirlarindan deneme
%   basina deterministik olarak orneklenir. Varsayilan false'dur; boylece
%   AWGN temel cizgisi korunur.
%
%   Ayni cfg.analysis.seed tabani kullanildigi icin sonuclar tekrarlanabilir.

  if nargin < 2 || isempty(snr_list)
    snr_list = field_default(cfg.analysis, 'snr_sweep', [12 8 4 0 -4 -8]);
  end
  if nargin < 3 || isempty(n_signal)
    n_signal = field_default(cfg.analysis, 'signal_trials', 16);
  end
  if nargin < 4 || isempty(n_noise)
    n_noise = field_default(cfg.analysis, 'noise_trials', 48);
  end
  if nargin < 5 || isempty(use_channel)
    use_channel = false;
  end
  use_channel = logical(use_channel);

  n_snr = numel(snr_list);
  p_detect   = zeros(1, n_snr);
  p_accept   = zeros(1, n_snr);
  p_fa_det   = zeros(1, n_snr);
  p_fa_acc   = zeros(1, n_snr);
  mean_tonal = zeros(1, n_snr);

  for si = 1:n_snr
    snr = snr_list(si);
    det = false(1, n_signal);
    acc = false(1, n_signal);
    tonal = zeros(1, n_signal);

    for t = 1:n_signal
      c = cfg;
      c.tx.snr_db = snr;
      c.tx.seed   = cfg.analysis.seed + 1000 * si + t;

      [y, ~] = tx_modulator(cfg.protocol.sequence, c);
      if use_channel
        c.channel = channel_params(cfg.analysis, ...
                                   cfg.analysis.seed + 7000 * si + t);
        y = channel_sim(y, c);
      end
      [sym, info] = dsp_frontend(y, c);
      [rpt, ~] = dfa_engine(sym, c, info);

      det(t)   = info.detection.channel_present;
      acc(t)   = rpt.accepted;
      tonal(t) = info.detection.active_frames;
    end

    fa_det = false(1, n_noise);
    fa_acc = false(1, n_noise);

    for t = 1:n_noise
      c = cfg;
      c.tx.seed = cfg.analysis.seed + 1000 * si + t;
      randn('seed', cfg.demo.noise_seed + 1000 * si + t);
      noise = cfg.demo.noise_rms * randn( ...
        round(cfg.demo.noise_duration * cfg.fs), 1);

      if use_channel
        c.channel = channel_params(cfg.analysis, ...
                                   cfg.analysis.seed + 9000 * si + t);
        noise = channel_sim(noise, c);
      end

      [sym, info] = dsp_frontend(noise, c);
      [rpt, ~] = dfa_engine(sym, c, info);

      fa_det(t) = info.detection.channel_present;
      fa_acc(t) = rpt.accepted;
    end

    if n_noise > 0
      p_fa_det(si) = mean(fa_det);
      p_fa_acc(si) = mean(fa_acc);
    else
      p_fa_det(si) = NaN;
      p_fa_acc(si) = NaN;
    end

    p_detect(si)   = mean(det);
    p_accept(si)   = mean(acc);
    mean_tonal(si) = mean(tonal);
  end

  results = struct();
  results.protocol            = cfg.protocol.sequence;
  results.profile             = cfg.profile;
  results.snr_db              = snr_list(:)';
  results.n_signal            = n_signal;
  results.n_noise             = n_noise;
  results.p_detect            = p_detect;
  results.p_accept            = p_accept;
  results.p_false_alarm_ids   = p_fa_det;
  results.p_false_alarm_dfa   = p_fa_acc;
  results.mean_tonal_frames   = mean_tonal;
  results.noise_rms           = cfg.demo.noise_rms;
  results.noise_duration_s    = cfg.demo.noise_duration;
  results.seed                = cfg.analysis.seed;
  results.channel_enabled     = use_channel;
  if use_channel
    results.channel_limits = cfg.analysis.channel;
  end
  results.timestamp           = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
end

function ch = channel_params(analysis, seed)
% Deneme basina deterministik kanal bozulmasi ornekle.
  base = analysis.channel;
  rand('seed', seed);
  r = rand(1, 6);

  ch = base;
  ch.enabled        = true;
  ch.freq_offset_hz = base.freq_offset_hz * (2 * r(1) - 1);
  ch.clock_ppm      = base.clock_ppm * (2 * r(2) - 1);
  ch.delay_ms       = base.delay_ms * r(3);
  ch.jitter_ms      = base.jitter_ms * r(4);
  ch.echo_gain      = base.echo_gain * (0.5 + 0.5 * r(5));
  ch.echo_delay_ms  = base.echo_delay_ms * (0.5 + 0.5 * r(6));
  ch.seed           = seed;
end

function value = field_default(s, name, default)
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end
