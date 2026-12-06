function [y_out, meta] = channel_sim(y, cfg)
% CHANNEL_SIM - Basit ama tekrarlanabilir akustik kanal bozulma modeli.
%
%   [y_out, meta] = channel_sim(y, cfg)
%
%   Uygulanan etkiler (cfg.channel.*):
%     * frekans kaymasi  : osilator uyusmazligi / Doppler
%     * saat kaymasi     : alici ornekleme saatinin ppm hatasi
%     * cok yollu yanki  : gecikmeli ve zayiflatilmis kopya
%     * yayilim gecikmesi: sabit + rastgele baslangic gecikmesi
%
%   AWGN burada eklenmez; tx_modulator zaten istenen SNR'da gurultu
%   uretir. Boylece kanal modeli ile SNR birbirinden bagimsiz kalir.
%
%   Girdi/cixki gercek zamanli tek kanal sinyaldir. Frekans kaymasi icin
%   analitik sinyal kullanilir; bu nedenle signal paketindeki hilbert
%   fonksiyonuna ihtiyac vardir.

  if nargin < 2
    error('channel_sim:args', 'channel_sim(y, cfg) gerekli.');
  end
  if ~isfield(cfg, 'channel')
    error('channel_sim:cfg', 'cfg.channel tanimli degil; config() kullanin.');
  end

  ch = cfg.channel;
  y  = double(y(:));
  if isempty(y)
    error('channel_sim:empty', 'Giris sinyali bos.');
  end
  if ~isfield(cfg, 'fs') || ~isfinite(cfg.fs)
    error('channel_sim:fs', 'Gecerli cfg.fs gerekli.');
  end

  fs  = cfg.fs;
  n0  = numel(y);
  t0  = (0:n0-1)' / fs;

  enabled = logical(field_or(ch, 'enabled', false));
  if ~enabled
    y_out = y;
    meta = struct('enabled', false, 'length', n0, 'peak', max(abs(y_out)));
    return;
  end

  df       = field_or(ch, 'freq_offset_hz', 0);
  ppm      = field_or(ch, 'clock_ppm', 0);
  delay_ms = field_or(ch, 'delay_ms', 0);
  jitter   = field_or(ch, 'jitter_ms', 0);
  echo_ms  = field_or(ch, 'echo_delay_ms', 0);
  echo_g   = field_or(ch, 'echo_gain', 0);
  seed     = field_or(ch, 'seed', 4242);

  if ~isfinite(df) || ~isfinite(ppm) || delay_ms < 0 || jitter < 0 || ...
     echo_ms < 0 || echo_g < 0
    error('channel_sim:params', 'Kanal parametreleri negatif/sonsuz olamaz.');
  end
  if echo_g >= 1
    error('channel_sim:echo', 'echo_gain [0, 1) araliginda olmali.');
  end

  % ---------------------------------------------------------------------
  % 1. Frekans kaymasi: analitik sinyali dondurup yeniden module et.
  % ---------------------------------------------------------------------
  if abs(df) > 0
    if exist('hilbert', 'file') ~= 2
      pkg load signal;
    end
    analytic = hilbert(y);
    y = real(analytic .* exp(1j * 2 * pi * df * t0));
  end

  % ---------------------------------------------------------------------
  % 2. Saat kaymasi: alici, kaynagi (1 + ppm) hizinda ornekler.
  % ---------------------------------------------------------------------
  if abs(ppm) > 0
    t_src = t0;
    t_new = t0 * (1 + ppm * 1e-6);
    y = interp1(t_src, y, t_new, 'linear', 0);
  end

  % ---------------------------------------------------------------------
  % 3. Cok yollu yanki: dogrudan yol + gecikmeli zayif kopya.
  % ---------------------------------------------------------------------
  echo_samples = 0;
  if echo_g > 0 && echo_ms >= 0
    echo_samples = round(echo_ms * fs / 1000);
    echo = [zeros(echo_samples, 1); y];
    echo = echo(1:numel(y));
    y = y + echo_g * echo;
  end

  % ---------------------------------------------------------------------
  % 4. Yayilim gecikmesi + rastgele jitter.
  % ---------------------------------------------------------------------
  jitter_ms = 0;
  if jitter > 0
    rand('seed', seed);
    jitter_ms = jitter * rand();
  end
  delay_samples = round((delay_ms + jitter_ms) * fs / 1000);
  if delay_samples > 0
    y = [zeros(delay_samples, 1); y];
  end

  % Tepe sinirlama: kanal kazanci WAV'i tasirmasin.
  peak = max(abs(y));
  limit = field_or(cfg.tx, 'peak_limit', 0.98);
  gain = 1;
  if peak > limit
    gain = limit / peak;
    y = y * gain;
  end

  y_out = y;
  meta = struct();
  meta.enabled         = true;
  meta.freq_offset_hz  = df;
  meta.clock_ppm       = ppm;
  meta.delay_ms        = delay_ms;
  meta.jitter_ms       = jitter_ms;
  meta.delay_samples   = delay_samples;
  meta.echo_delay_ms   = echo_ms;
  meta.echo_gain       = echo_g;
  meta.echo_samples    = echo_samples;
  meta.seed            = seed;
  meta.length          = numel(y_out);
  meta.peak            = max(abs(y_out));
  meta.gain            = gain;
end

function value = field_or(s, name, default)
% Struct alanini guvenli oku; eksik alanda varsayilani dondur.
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end
