function cal = calibrate_noise(varargin)
% CALIBRATE_NOISE - Oda gurultusu profilini olcup alici esiklerini onerir.
%
%   cal = calibrate_noise()
%   cal = calibrate_noise('input', 'oda_gurultusu.wav')
%   cal = calibrate_noise('record', true, 'duration', 5)
%   cal = calibrate_noise('profile', 'ultrasonic')
%
%   Giris oncelik sirasi:
%     1) 'input' WAV yolu (varsa)
%     2) 'record' true ise mikrofon kaydi (donanim yoksa sentetige duser)
%     3) sentetik ortam gurultusu (cfg.demo.noise_rms, deterministik)
%
%   Olculenler:
%     - RMS, tepe, crest factor, DC
%     - STFT ortalama spektrumundan bant ici gurultu tabani
%     - her hedef ton icin ortalama ton/floor orani [dB]
%     - saf gurultu uzerinde dsp_frontend: prominence_db,
%       peak_fraction ve tonal_snr_db dagilimlarinin p99 degerleri
%
%   Oneriler (mevcut esikten asagi dusmeyecek sekilde, +3 dB / +0.05 pay):
%     min_prominence_db, min_peak_fraction, floor_margin_db
%
%   Ek olarak yakalanan gurultu profili, temiz TX sinyaline olceklenerek
%   [8 4 0 -4 -8 -12] dB SNR'larda hattan gecirilir; hangi SNR'a kadar
%   ACCEPT alindigi raporlanir. Bu, sabit esiklerin gercek oda gurultusunde
%   ne kadar guvenli oldugunu gosterir.
%
%   Ciktilar:
%     out/loopback/noise_profile.json          olcum + oneri + degerlendirme
%     out/loopback/calibration_overrides.m     kopyalanabilir Octave snippet
%
%   Secenekler (isim-deger):
%     'input'        : WAV yolu ('' ise sentetik/kayit)
%     'profile'      : 'audible'|'ultrasonic'
%     'record'       : mikrofonla gurultu kaydet (false)
%     'duration'     : kayit/sentetik sure [s]  (cfg.loopback.duration_sec)
%     'seed'         : sentetik gurultu tohumu   (cfg.demo.noise_seed)
%     'out'          : JSON yolu                (cfg.loopback.noise_json)
%     'write_config' : override .m dosyasi yaz  (false)
%     'quiet'        : ayrintili ozet basma     (false)

  root = fileparts(fileparts(mfilename('fullpath')));
  if isempty(root)
    root = pwd;
  end
  addpath(root);
  addpath(fullfile(root, 'lib'));

  opts = parse_options(varargin{:});
  if isempty(opts.profile)
    opts.profile = getenv('DFA_PROFILE');
  end
  cfg = config(opts.profile, '', 'frame');
  cfg.plot.enabled = false;

  if isempty(opts.duration)
    opts.duration = cfg.loopback.duration_sec;
  end
  if isempty(opts.seed)
    opts.seed = cfg.demo.noise_seed;
  end
  if ~isempty(opts.out)
    cfg.loopback.noise_json = opts.out;
  end
  out_dir = fileparts(cfg.loopback.noise_json);
  if isempty(out_dir)
    out_dir = cfg.loopback.output_dir;
  end
  if ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end

  [y, source, fallback] = load_noise(cfg, opts, root);

  % -------------------------------------------------------------------
  % 1. Zaman alanı istatistikleri
  % -------------------------------------------------------------------
  y = double(y(:));
  if isempty(y)
    error('calibrate_noise:empty', 'Gurultu sinyali bos.');
  end
  rms_val = sqrt(mean(y .^ 2));
  peak    = max(abs(y));
  crest   = 20 * log10((peak + eps) / (rms_val + eps));

  % -------------------------------------------------------------------
  % 2. Ortalama spektrum ve bant ici taban
  % -------------------------------------------------------------------
  [P, f] = stft_power(y, cfg.fs, cfg.plot.stft_len, ...
                      cfg.plot.stft_hop, cfg.plot.stft_nfft);
  if isempty(P)
    error('calibrate_noise:stft', 'Gurultu suresi STFT icin cok kisa.');
  end
  meanP    = mean(P, 2);
  in_band  = (f >= cfg.band(1)) & (f <= cfg.band(2));
  floor_lin = max(median(meanP(in_band)), eps);
  % STFT gucu normalize edilmedigi icin tabani bant tepesine gore raporla.
  band_peak = max(meanP(in_band));
  floor_db  = 10 * log10(floor_lin / max(band_peak, eps));

  tone_snr_db = zeros(1, numel(cfg.freqs));
  for k = 1:numel(cfg.freqs)
    [~, idx] = min(abs(f - cfg.freqs(k)));   % en yakin FFT bin'i
    tone_snr_db(k) = 10 * log10(max(meanP(idx), eps) / floor_lin);
  end

  % -------------------------------------------------------------------
  % 3. Alici hattinda saf gurultu davranisi (p99 dagilimlari)
  % -------------------------------------------------------------------
  [~, info] = dsp_frontend(y, cfg);
  prom_p99   = percentile(info.prominence_db(:),   0.99);
  peakf_p99  = percentile(info.peak_fraction(:),   0.99);
  tonal_p99  = percentile(info.tonal_snr_db(:),    0.99);
  if ~isfinite(prom_p99),  prom_p99  = 0; end
  if ~isfinite(peakf_p99), peakf_p99 = 0; end
  if ~isfinite(tonal_p99) || tonal_p99 <= 0
    % Cerceve modunda uyarlanabilir taban kapali oldugu icin dsp_frontend
    % tonal_snr_db uretmez; STFT cercevelerinden esdeger bir p99 tahmin et.
    tone_idx = zeros(1, numel(cfg.freqs));
    for k = 1:numel(cfg.freqs)
      [~, tone_idx(k)] = min(abs(f - cfg.freqs(k)));
    end
    frame_tone  = max(P(tone_idx, :), [], 1);
    frame_floor = max(median(P(in_band, :), 1), eps);
    tonal_est   = 10 * log10(max(frame_tone, eps) ./ frame_floor);
    tonal_p99   = percentile(tonal_est, 0.99);
    if ~isfinite(tonal_p99)
      tonal_p99 = 0;
    end
  end

  rec = struct();
  rec.min_prominence_db = max(cfg.rx.min_prominence_db, ...
                              ceil(prom_p99 + 3));
  rec.min_peak_fraction = max(cfg.rx.min_peak_fraction, ...
                              min(0.95, ceil((peakf_p99 + 0.05) * 20) / 20));
  rec.floor_margin_db   = max(cfg.rx.floor_margin_db, ...
                              ceil(tonal_p99 + 3));

  % -------------------------------------------------------------------
  % 4. Yakalanan profil ile SNR taramasi (temiz TX + olcekli gurultu)
  % -------------------------------------------------------------------
  eval_snr = [8 4 0 -4 -8 -12];
  eval_acc = nan(size(eval_snr));
  eval_int = nan(size(eval_snr));
  for k = 1:numel(eval_snr)
    [eval_acc(k), eval_int(k)] = evaluate_with_noise(cfg, y, eval_snr(k));
  end

  % -------------------------------------------------------------------
  % 5. Rapor struct'i
  % -------------------------------------------------------------------
  cal = struct();
  cal.tool          = 'calibrate_noise';
  cal.version       = cfg.version;
  cal.timestamp     = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  cal.profile       = cfg.profile;
  cal.fs            = cfg.fs;
  cal.source        = source;
  cal.fallback_used = fallback;

  cal.noise = struct('duration_sec', numel(y) / cfg.fs, ...
                     'rms', rms_val, 'peak', peak, ...
                     'crest_db', crest, 'dc', mean(y));

  cal.spectrum = struct('floor_db', floor_db, ...
                        'tone_snr_db', tone_snr_db, ...
                        'freqs', cfg.freqs, ...
                        'band_hz', cfg.band);

  cal.observed = struct('prominence_db_p99', prom_p99, ...
                        'peak_fraction_p99', peakf_p99, ...
                        'tonal_snr_db_p99', tonal_p99);

  cal.current = struct('min_prominence_db', cfg.rx.min_prominence_db, ...
                       'min_peak_fraction', cfg.rx.min_peak_fraction, ...
                       'floor_margin_db', cfg.rx.floor_margin_db, ...
                       'adaptive_floor', cfg.rx.adaptive_floor);

  cal.recommended = rec;

  cal.evaluation = struct('snr_db', eval_snr, ...
                          'accepted', logical(eval_acc), ...
                          'integrity_ok', logical(eval_int));

  cal.paths = struct('json', cfg.loopback.noise_json, ...
                     'overrides', cfg.loopback.calib_overrides);

  fid = fopen(cfg.loopback.noise_json, 'w');
  if fid < 0
    error('calibrate_noise:io', 'JSON yazilamadi: %s', ...
          cfg.loopback.noise_json);
  end
  fprintf(fid, '%s\n', jsonencode(cal));
  fclose(fid);

  if opts.write_config
    write_overrides(cal, cfg.loopback.calib_overrides);
  end

  if ~opts.quiet
    print_summary(cal);
  end
end

% =======================================================================
% Yardimcilar
% =======================================================================

function [y, source, fallback] = load_noise(cfg, opts, root)
% Sirasiyla WAV -> mikrofon -> sentetik gurultu.
  y        = [];
  source   = '';
  fallback = false;

  if ~isempty(opts.input)
    [raw, fs_in] = audioread(opts.input);
    y = double(raw);
    if size(y, 2) > 1
      y = mean(y, 2);
    end
    y = y(:);
    if fs_in ~= cfg.fs
      n_in  = numel(y);
      t_src = (0:n_in-1)' / fs_in;
      n_out = round(n_in * cfg.fs / fs_in);
      t_new = (0:n_out-1)' / cfg.fs;
      y = interp1(t_src, y, t_new, 'linear', 0);
    end
    source = opts.input;
    return;
  end

  if opts.record
    try
      if exist('audiorecorder', 'file') ~= 2
        error('calibrate_noise:audio', 'audiorecorder bulunamadi.');
      end
      rec = audiorecorder(cfg.fs, 16, 1);
      recordblocking(rec, opts.duration);
      y = getaudiodata(rec);
      source = 'microphone';
      wav_noise = fullfile(root, 'out', 'loopback', 'noise_capture.wav');
      if ~exist(fileparts(wav_noise), 'dir')
        mkdir(fileparts(wav_noise));
      end
      audiowrite(wav_noise, y, cfg.fs);
      return;
    catch err
      warning('calibrate_noise:record', ...
              'Mikrofon kaydi basarisiz (%s); sentetik gurultu kullaniliyor.', ...
              err.message);
      fallback = true;
    end
  end

  randn('seed', opts.seed);
  y = cfg.demo.noise_rms * randn(round(opts.duration * cfg.fs), 1);
  source = 'synthetic';
end

function [accepted, integrity_ok] = evaluate_with_noise(cfg, noise, snr_db)
% Temiz TX'e yakalanan gurultuyu hedef SNR'da ekleyip hatti kosar.
  c = cfg;
  c.tx.snr_db = 200;                    % neredeyse gurultusuz TX

  [y_tx, meta] = tx_modulator(cfg.demo.frame_payload_bytes, c);
  if isfield(meta, 'active_mask') && any(meta.active_mask)
    sig_pow = mean(y_tx(meta.active_mask) .^ 2);
  else
    sig_pow = mean(y_tx .^ 2);
  end

  n = noise(:);
  L = numel(y_tx);
  if numel(n) >= L
    n = n(1:L);
  else
    n = repmat(n, ceil(L / numel(n)), 1);
    n = n(1:L);
  end

  n_rms = max(sqrt(mean(n .^ 2)), 1e-6);
  scale = sqrt(sig_pow / (10 ^ (snr_db / 10))) / n_rms;
  y_rx  = y_tx + scale * n;

  [~, info] = dsp_frontend(y_rx, c);
  [rpt, ~] = dfa_engine(info.symbols, c, info);

  accepted     = logical(rpt.accepted);
  integrity_ok = logical(rpt.integrity_ok);
end


function print_summary(cal)
  printf('\n==============================================================\n');
  printf(' NOISE PROFILE CALIBRATION (%s)\n', upper(cal.profile));
  printf('==============================================================\n');
  printf(' Source      : %s', cal.source);
  if cal.fallback_used
    printf(' (kayit basarisiz -> sentetik)');
  end
  printf('\n');
  printf(' Noise       : rms=%.4f peak=%.3f crest=%.1f dB dc=%+.4f\n', ...
         cal.noise.rms, cal.noise.peak, cal.noise.crest_db, cal.noise.dc);
  printf(' Floor       : %.1f dB rel. (band %d-%d Hz)\n', ...
         cal.spectrum.floor_db, cal.spectrum.band_hz(1), ...
         cal.spectrum.band_hz(2));
  printf(' Tone SNR    : min=%.1f / mean=%.1f / max=%.1f dB\n', ...
         min(cal.spectrum.tone_snr_db), mean(cal.spectrum.tone_snr_db), ...
         max(cal.spectrum.tone_snr_db));
  printf(' Observed p99: prominence=%.1f dB, peak_frac=%.2f, tonal=%.1f dB\n', ...
         cal.observed.prominence_db_p99, cal.observed.peak_fraction_p99, ...
         cal.observed.tonal_snr_db_p99);

  printf('\n                       current -> recommended\n');
  printf(' min_prominence_db : %5.1f -> %5.1f\n', ...
         cal.current.min_prominence_db, cal.recommended.min_prominence_db);
  printf(' min_peak_fraction : %5.2f -> %5.2f\n', ...
         cal.current.min_peak_fraction, cal.recommended.min_peak_fraction);
  if cal.current.adaptive_floor
    printf(' floor_margin_db   : %5.1f -> %5.1f\n', ...
           cal.current.floor_margin_db, cal.recommended.floor_margin_db);
  end

  printf('\n Captured-noise SNR sweep (1 trial each):\n');
  for k = 1:numel(cal.evaluation.snr_db)
    printf('  %+5.1f dB : %-7s (integrity=%d)\n', ...
           cal.evaluation.snr_db(k), ...
           string_bool(cal.evaluation.accepted(k)), ...
           cal.evaluation.integrity_ok(k));
  end

  printf('\n JSON -> %s\n', cal.paths.json);
  if exist(cal.paths.overrides, 'file')
    printf(' Overrides -> %s\n', cal.paths.overrides);
  end
end

function write_overrides(cal, path)
% Kopyalanabilir Octave atamalari (config.m sonrasinda calistirilabilir).
  fid = fopen(path, 'w');
  if fid < 0
    warning('calibrate_noise:io', 'Override yazilamadi: %s', path);
    return;
  end
  fprintf(fid, '%% calibrate_noise tarafindan uretildi\n');
  fprintf(fid, '%% profile=%s, %s\n', cal.profile, cal.timestamp);
  fprintf(fid, '%% Sentetik/kayitli gurultu: rms=%.4f, floor=%.1f dB\n\n', ...
          cal.noise.rms, cal.spectrum.floor_db);
  fprintf(fid, 'cfg.rx.min_prominence_db = %.1f;\n', ...
          cal.recommended.min_prominence_db);
  fprintf(fid, 'cfg.rx.min_peak_fraction = %.2f;\n', ...
          cal.recommended.min_peak_fraction);
  if cal.current.adaptive_floor
    fprintf(fid, 'cfg.rx.floor_margin_db = %.1f;\n', ...
            cal.recommended.floor_margin_db);
  end
  fclose(fid);
end

function v = percentile(x, p)
% Istatistik paketi gerektirmeyen yuzdelik dilim.
  x = sort(x(isfinite(x)));
  if isempty(x)
    v = NaN;
    return;
  end
  idx = min(numel(x), max(1, round(p * numel(x))));
  v = x(idx);
end

function txt = string_bool(flag)
  if flag
    txt = 'ACCEPT';
  else
    txt = 'REJECT';
  end
end

function opts = parse_options(varargin)
  opts = struct('input', '', 'profile', '', 'record', false, ...
                'duration', [], 'seed', [], 'out', '', ...
                'write_config', false, 'quiet', false);

  if mod(numel(varargin), 2) ~= 0
    error('calibrate_noise:args', 'Secenekler isim-deger ciftleri olmali.');
  end

  for k = 1:2:numel(varargin)
    name = lower(char(varargin{k}));
    val  = varargin{k+1};
    switch name
      case 'input',        opts.input = char(val);
      case 'profile',      opts.profile = char(val);
      case 'record',       opts.record = logical(val);
      case 'duration',     opts.duration = double(val);
      case 'seed',         opts.seed = double(val);
      case 'out',          opts.out = char(val);
      case 'write_config', opts.write_config = logical(val);
      case 'quiet',        opts.quiet = logical(val);
      otherwise
        error('calibrate_noise:opt', 'Bilinmeyen secenek: %s', name);
    end
  end
end

