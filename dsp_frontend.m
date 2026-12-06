function [symbols, info] = dsp_frontend(signal_in, cfg)
% DSP_FRONTEND - Cerceveleme + Hamming + Goertzel/FFT tabanli MFSK demodulatoru.
%
%   [symbols, info] = dsp_frontend(signal_in, cfg)
%
%   signal_in : dosya adi (.wav) veya mono zaman sinyali
%   symbols   : her analiz cercevesi icin bir sembol (idle = cfg.idle_symbol)
%   info      : cerceve zamanlari, guc matrisi, baskin frekans, tespit ozeti
%
%   Islem zinciri:
%     1) DC kaldirma, opsiyonel Butterworth bant geciren filtre
%     2) Ortusen cercevelere bolme (frame_len / hop_len)
%     3) Hamming penceresi
%     4) Hedef frekanslarda Goertzel (veya FFT bin) gucu
%     5) Tepeden diger tonlara oran + tepe guc payi ile ton tespiti
%     6) 3 cercevelik majority filtresi ve minimum dwell suresi
%
%   Not: Goertzel, signal paketinde bulunmadigi icin lib/goertzel_power.m
%   icinde IIR 'filter' yinelemesiyle vektorel olarak uygulanir.

  if nargin < 2
    error('dsp_frontend:args', 'dsp_frontend(signal_in, cfg) gerekli.');
  end
  if ~isfield(cfg, 'freqs') || ~isfield(cfg, 'frame_len')
    error('dsp_frontend:cfg', 'Gecersiz cfg: once config() cagirin.');
  end

  % ---------------------------------------------------------------------
  % 1. Giris: dosya veya vektor
  % ---------------------------------------------------------------------
  if ischar(signal_in)
    [raw, fs_in] = audioread(signal_in);
    if fs_in ~= cfg.fs
      error('dsp_frontend:fs', ...
            'WAV fs=%d Hz, cfg.fs=%d Hz ile uyusmuyor.', fs_in, cfg.fs);
    end
    source = signal_in;
  else
    raw = signal_in;
    source = 'array';
  end

  y = double(raw);
  if isvector(y)
    y = y(:);
  elseif size(y, 1) > size(y, 2)
    y = mean(y, 2);          % N x C -> mono
  else
    y = mean(y, 1)';         % 1 x N (veya C x N) -> mono
  end

  if isempty(y)
    error('dsp_frontend:empty', 'Giris sinyali bos.');
  end

  if cfg.rx.remove_dc
    y = y - mean(y);
  end

  % ---------------------------------------------------------------------
  % 2. Bant geciren on filtre (gurultuyu ve bant disi bilesenleri azaltir)
  % ---------------------------------------------------------------------
  if cfg.rx.use_bandpass
    if exist('butter', 'file') ~= 2 || exist('filtfilt', 'file') ~= 2
      pkg load signal;
    end
    Wn = cfg.band / (cfg.fs / 2);
    Wn = min(max(Wn, 1e-4), 0.9999);
    [b, a] = butter(cfg.rx.filter_order, Wn);
    y = filtfilt(b, a, y);   % sifir fazli filtreleme
  end

  % ---------------------------------------------------------------------
  % 3. Cerceveleme ve Hamming penceresi
  % ---------------------------------------------------------------------
  X = frame_signal(y, cfg.frame_len, cfg.hop_len);
  if isempty(X)
    error('dsp_frontend:short', ...
          'Sinyal bir analiz cercevesinden (%d ornek) kisa.', cfg.frame_len);
  end

  N = cfg.frame_len;
  F = size(X, 2);
  w = 0.54 - 0.46 * cos(2 * pi * (0:N-1)' / (N-1));
  Xw = X .* w;

  % ---------------------------------------------------------------------
  % 4. Hedef frekanslarda guc: Goertzel veya FFT
  % ---------------------------------------------------------------------
  K = numel(cfg.freqs);
  method = lower(cfg.rx.method);

  switch method
    case 'goertzel'
      P = goertzel_power(Xw, cfg.freqs, cfg.fs);

    case 'fft'
      nfft = N;
      Xf = fft(Xw, nfft, 1);
      bins = round(cfg.freqs / cfg.fs * nfft) + 1;
      if any(bins < 1) || any(bins > nfft)
        error('dsp_frontend:bin', 'Hedef frekans FFT bin araligi disinda.');
      end
      P = abs(Xf(bins, :)).^2;

    otherwise
      error('dsp_frontend:method', ...
            'Bilinmeyen cfg.rx.method: %s (goertzel | fft)', cfg.rx.method);
  end

  % ---------------------------------------------------------------------
  % 5. Ton tespiti: mutlak guc yerine spektral belirginlik kullanilir.
  %    prom_db : tepe tonun diger hedef tonlara guc orani [dB]
  %    frac    : tepe tonun dort hedef tonun toplam gucundeki payi
  % ---------------------------------------------------------------------
  [peak, idx] = max(P, [], 1);
  total       = sum(P, 1) + eps;
  other       = (total - peak) / max(K-1, 1);
  prominence  = peak ./ max(other, eps);
  prom_db     = 10 * log10(max(prominence, eps));
  peak_frac   = peak ./ total;

  frame_active = (prom_db >= cfg.rx.min_prominence_db) & ...
                 (peak_frac >= cfg.rx.min_peak_fraction);

  sym_frame = zeros(1, F);
  sym_frame(frame_active) = idx(frame_active);

  % Ham (filtresiz) sembol dizisi: hata ayiklama ve raporlama icin.
  symbols_frame = repmat(cfg.idle_symbol, 1, F);
  tmp = sym_frame > 0;
  symbols_frame(tmp) = cfg.symbols(sym_frame(tmp));

  % ---------------------------------------------------------------------
  % 6. Zamansal tutarlilik: majority filtresi + minimum dwell suresi
  % ---------------------------------------------------------------------
  sym_final = sym_frame;
  if cfg.rx.mode_filter && F >= 3
    sym_final = majority_filter(sym_final, cfg.rx.mode_filter_len);
  end
  if cfg.rx.min_dwell_frames > 1
    sym_final = minimum_dwell(sym_final, cfg.rx.min_dwell_frames);
  end

  symbols = repmat(cfg.idle_symbol, 1, F);
  tonal   = sym_final > 0;
  symbols(tonal) = cfg.symbols(sym_final(tonal));

  % ---------------------------------------------------------------------
  % 7. Zaman/frekans bilgisi ve IDS karari
  % ---------------------------------------------------------------------
  frame_times    = ((0:F-1) * cfg.hop_len + (N-1)/2) / cfg.fs;
  dominant_freq  = nan(1, F);
  dominant_freq(tonal) = cfg.freqs(sym_final(tonal));

  active_frames = sum(tonal);
  active_ratio  = active_frames / F;
  detected      = (active_frames >= cfg.ids.min_tonal_frames) && ...
                  (active_ratio  >= cfg.ids.min_active_ratio);

  detection = struct( ...
    'channel_present', logical(detected), ...
    'active_frames', active_frames, ...
    'total_frames', F, ...
    'active_ratio', active_ratio, ...
    'min_tonal_frames', cfg.ids.min_tonal_frames, ...
    'min_active_ratio', cfg.ids.min_active_ratio, ...
    'band_hz', cfg.band, ...
    'profile', cfg.profile);

  info = struct();
  info.source          = source;
  info.fs              = cfg.fs;
  info.profile         = cfg.profile;
  info.method          = method;
  info.frame_len       = N;
  info.hop_len         = cfg.hop_len;
  info.frame_times     = frame_times;
  info.freqs           = cfg.freqs;
  info.band            = cfg.band;
  info.power           = P;
  info.prominence      = prominence;
  info.prominence_db   = prom_db;
  info.peak_fraction   = peak_frac;
  info.frame_active    = frame_active;
  info.dominant_index  = sym_final;
  info.dominant_freq   = dominant_freq;
  info.symbols_frame   = symbols_frame;  % filtre oncesi
  info.symbols         = symbols;        % nihai cerceve sembolleri
  info.detection       = detection;
end

% =======================================================================
% Yerel yardimci fonksiyonlar (yalnizca bu dosyada gorunur)
% =======================================================================
function out = majority_filter(v, win_len)
% Kayan pencerede tekil cogunluk oyu. Beraberlikte merkez deger korunur.
  out = v;
  if win_len < 3 || numel(v) < 3
    return;
  end
  if mod(win_len, 2) == 0
    win_len = win_len + 1;
  end

  half = floor(win_len / 2);
  n = numel(v);
  for i = 1:n
    lo = max(1, i - half);
    hi = min(n, i + half);
    w  = v(lo:hi);
    u  = unique(w);
    counts = zeros(1, numel(u));
    for j = 1:numel(u)
      counts(j) = sum(w == u(j));
    end
    [mx, im] = max(counts);
    if sum(counts == mx) == 1
      out(i) = u(im);
    end
  end
end

function out = minimum_dwell(v, min_len)
% min_len cerceveden kisa ton kosularini idle'a cevirir (deglitch).
  out = v;
  i = 1;
  n = numel(v);
  while i <= n
    if v(i) == 0
      i = i + 1;
      continue;
    end
    j = i;
    while j + 1 <= n && v(j+1) == v(i)
      j = j + 1;
    end
    if (j - i + 1) < min_len
      out(i:j) = 0;
    end
    i = j + 1;
  end
end

