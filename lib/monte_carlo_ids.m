function results = monte_carlo_ids(cfg, snr_list, n_signal, n_noise)
% MONTE_CARLO_IDS - IDS/DFA tespit ve yanlis alarm oranlarini olcer.
%
%   results = monte_carlo_ids(cfg)
%   results = monte_carlo_ids(cfg, snr_list, n_signal, n_noise)
%
%   Her SNR icin:
%     * n_signal adet gecerli SABE (veya cfg.protocol.sequence) iletimi
%       uretilir; IDS tespiti ve DFA kabulu sayilir.
%     * n_noise adet yalnizca gurultu denemesi uretilir; yanlis alarm
%       oranlari olculur.
%
%   Ayni cfg.analysis.seed tabani kullanildigi icin sonuclar tekrarlanabilir.
%   Bu fonksiyon yalnizca AWGN kanalini kullanir; channel_sim.m ile akustik
%   bozulmalar ayri regresyon testlerinde dogrulanir.

  if nargin < 2 || isempty(snr_list)
    snr_list = field_default(cfg.analysis, 'snr_sweep', [12 8 4 0 -4 -8]);
  end
  if nargin < 3 || isempty(n_signal)
    n_signal = field_default(cfg.analysis, 'signal_trials', 16);
  end
  if nargin < 4 || isempty(n_noise)
    n_noise = field_default(cfg.analysis, 'noise_trials', 48);
  end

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

      [sym, info] = dsp_frontend(noise, c);
      [rpt, ~] = dfa_engine(sym, c, info);

      fa_det(t) = info.detection.channel_present;
      fa_acc(t) = rpt.accepted;
    end

    p_detect(si)   = mean(det);
    p_accept(si)   = mean(acc);
    p_fa_det(si)   = mean(fa_det);
    p_fa_acc(si)   = mean(fa_acc);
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
  results.timestamp           = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
end

function value = field_default(s, name, default)
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end
