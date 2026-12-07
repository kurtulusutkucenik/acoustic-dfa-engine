function [res, report, info] = loopback_test(varargin)
% LOOPBACK_TEST - Akustik loopback hattini (hava/WAV/kanal) uctan uca kosar.
%
%   res = loopback_test()
%   res = loopback_test('mode', 'sim')
%   res = loopback_test('mode', 'file', 'input', 'out/audible/rx_channel.wav')
%   res = loopback_test('mode', 'live', 'profile', 'ultrasonic', 'duration', 5)
%
%   Zincir: tx_modulator -> (hava | WAV | channel_sim) -> dsp_frontend ->
%   dfa_engine. Amac, simulasyon disi kaynaklardan (WAV kaydi veya gercek
%   hoparlor-mikrofon dongusu) gelen paketlerin de Faz 1/2 hattindan
%   gectigini tek komutla dogrulamak ve JSON telemetri uretmektir.
%
%   Modlar:
%     'sim'  : sentetik TX + rastgele on gecikme (+ kanal) -> alici (CI dostu)
%     'file' : kaydedilmis bir WAV'i aliciya ver (fs farkliysa yeniden ornekle)
%     'live' : mikrofon/hoparlor ile gercek akustik dongu (donanim gerekir)
%     'auto' : input verilmisse 'file'; DFA_LOOPBACK_LIVE=1 ise 'live'; yoksa 'sim'
%
%   Secenekler (isim-deger ciftleri; kucuk/buyuk harf duyarsiz):
%     'mode'     : 'auto'|'sim'|'file'|'live'   (cfg.loopback.mode)
%     'profile'  : 'audible'|'ultrasonic'       (DFA_PROFILE)
%     'input'    : WAV yolu (file)
%     'payload'  : hex/ASCII/uint8 payload      ('0xDEADBEEF')
%                  veya 'random' -> her tekrarda 4 bayt rastgele
%     'repeat'   : tekrar sayisi (1; yalnizca sim/live)
%     'lead'     : sim on gecikmesi [s]         (rastgele 0..2)
%     'snr'      : AWGN SNR [dB]                (sim: cfg.loopback.snr_db,
%                                                live: cfg.loopback.live_snr_db)
%     'channel'  : sim kanal bozulmalari        (cfg.loopback.channel_enabled)
%     'duration' : live kayit suresi [s]        (cfg.loopback.duration_sec)
%     'play'     : live modda TX'i hoparlorden cal (true)
%     'fallback' : live basarisizsa sim'e dus   (true)
%     'seed'     : sim gecikme/tohum            (cfg.loopback.seed)
%     'out'      : rapor JSON yolu              (cfg.loopback.report_json)
%     'quiet'    : yalnizca tek satir ozet      (false)
%     'min_peak' : RX tepe genligi alt siniri   (cfg.loopback.live_min_peak)
%                  0 verilirse kayit-sagligi kontrolu kapanir
%     'max_clip_fraction' : kabul icin maksimum clip orani
%                  (cfg.loopback.max_clip_fraction; 1 = kapali)
%
%   Tekrarlar:
%     'repeat' > 1 ise her tekrar ayri TX/RX olarak kosar. Raporun ust
%     seviyesinde accepted_count, dfa_accepted_count, dfa_status,
%     capture_ok_count, success_rate, status (ACCEPT/PARTIAL/REJECT) ve
%     trials dizisi bulunur. Trial bazinda dfa_reason/dfa_alarms ve capture
%     nedeni ayrica saklanir.
%     Ilk N-1 tekrarin WAV/engine dosyalari _trialNN sonekiyle, son tekrar
%     standart adlarla yazilir.
%
%   Kayit sagligi:
%     Her trial'da RX tepe genligi olculur. 'min_peak' altindaki kayitlar
%     DFA 'ACCEPT' dese bile accepted=false, status=REJECT ve
%     threat_level=low_level olarak isaretlenir. Boylece ses cihazi
%     dropout'larindan kalan sessiz kuyruk basarili trial gibi gorunmez.
%     Capture.clip_fraction/capture.clipped doygunlugu raporlar;
%     clip_fraction 'max_clip_fraction' degerini asarsa trial
%     threat_level=saturated ile REJECT edilir. 'max_clip_fraction' 1
%     verilerek clip gate kapatilabilir.
%     Canli tekrarlarda tek audiorecorder yeniden kullanilir ve ilk kayittan
%     once cfg.loopback.recorder_warmup_sec kadar isinma yapilir.
%     Cihaz/amplifikator acilisindaki dusuk seviye veya tek seferlik sembol
%     kaybi/parazit nedeniyle olusan cerceve hatasi icin canli modda
%     cfg.loopback.live_retry_count kadar sinirli retry yapilir. Her deneme
%     ayni min_peak/clip gate'ine tabidir; raporda live_attempts,
%     capture_initial, dfa_initial ve ilk deneme WAV'i (_attemptNN) saklanir.
%
%   Cerceve yeniden senkronizasyonu:
%     Alici, START sonrasi tek bir sahte burst (or. sembol gecisinde olusan
%     kisa parazit ton) nedeniyle cerceveyi kaydirabilir. dfa_engine, tek
%     ekstra burst'lu pencereyi CRC-8 ile dogrular; yalnizca tam veri +
%     CRC + END tutan benzersiz aday kabul edilir. Rapor trial.resync
%     alaninda applied/skipped_symbol/candidate_count tasir.
%
%   Ciktilar:
%     out/loopback/loopback_report.json      ozet telemetri (repeat ozeti)
%     out/loopback/dfa_report_loopback.json  son dfa_engine raporu
%     out/loopback/loopback_tx.wav / loopback_rx.wav
%     out/loopback/loopback_live.wav         (yalnizca live)
%     out/loopback/*_trialNN.wav             (repeat > 1, ilk N-1 tekrar)
%
%   Ornekler:
%     octave --no-gui --eval "addpath('tools'); loopback_test()"
%     octave --no-gui --eval "addpath('tools'); loopback_test('mode','file','input','out/audible/rx_channel.wav')"
%     octave --no-gui --eval "addpath('tools'); loopback_test('mode','live','duration',5)"
%     octave --no-gui --eval "addpath('tools'); loopback_test('mode','live','duration',6,'repeat',15,'payload','random','fallback',false)"
%
%   Not: 'live' modu gercek mikrofon/hoparlor gerektirir. Donanim veya
%   ses sunucusu yoksa (CI/headless) uyari verip 'sim' moduna duser.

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

  if ~isempty(opts.out)
    cfg.loopback.report_json = opts.out;
  end
  out_dir = fileparts(cfg.loopback.report_json);
  if isempty(out_dir)
    out_dir = cfg.loopback.output_dir;
  end
  if ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end

  if isempty(opts.mode),     opts.mode = cfg.loopback.mode; end
  if isempty(opts.duration), opts.duration = cfg.loopback.duration_sec; end
  if isempty(opts.channel),  opts.channel = cfg.loopback.channel_enabled; end
  if isempty(opts.seed),     opts.seed = cfg.loopback.seed; end
  if isempty(opts.repeat),   opts.repeat = 1; end
  if isempty(opts.min_peak), opts.min_peak = cfg.loopback.live_min_peak; end
  if ~isscalar(opts.min_peak) || ~isfinite(opts.min_peak) || opts.min_peak < 0
    error('loopback_test:min_peak', ...
          'min_peak negatif olmayan sonlu bir skaler olmali.');
  end
  cfg.loopback.live_min_peak = double(opts.min_peak);

  if isempty(opts.max_clip_fraction)
    opts.max_clip_fraction = cfg.loopback.max_clip_fraction;
  end
  if ~isscalar(opts.max_clip_fraction) || ~isfinite(opts.max_clip_fraction) || ...
     opts.max_clip_fraction < 0 || opts.max_clip_fraction > 1
    error('loopback_test:max_clip_fraction', ...
          'max_clip_fraction 0..1 araliginda sonlu bir skaler olmali.');
  end
  cfg.loopback.max_clip_fraction = double(opts.max_clip_fraction);

  opts.random_payload = is_random_payload(opts.payload);
  if isempty(opts.snr)
    if strcmpi(opts.mode, 'live')
      opts.snr = cfg.loopback.live_snr_db;
    else
      opts.snr = cfg.loopback.snr_db;
    end
  end

  mode = resolve_mode(opts);
  if strcmp(mode, 'file') && isempty(opts.input)
    error('loopback_test:input', 'file modu icin ''input'' WAV yolu gerekli.');
  end
  validate_repeat(opts.repeat);
  if opts.repeat > 1 && strcmp(mode, 'file')
    error('loopback_test:repeat', ...
          'file modunda repeat>1 desteklenmiyor; tek WAV zaten tekrar analiz edilebilir.');
  end
  if is_random_payload(opts.payload) && strcmp(mode, 'file')
    error('loopback_test:payload', ...
          'file modunda ''random'' payload kullanilamaz; payload WAV icinde sabittir.');
  end

  ntrials = opts.repeat;
  trials  = cell(1, ntrials);
  report  = [];
  info    = [];

  % Canli tekrarlarda ses aygitini her trial'da yeniden acmamak icin tek
  % audiorecorder nesnesi kullan; ilk kayittan once kisa warm-up yap.
  live_rec = [];
  if strcmp(mode, 'live') && ntrials > 1
    live_rec = prepare_live_recorder(cfg, opts);
  end

  next_seq = 0;   % her TX denemesinde monoton artan SEQ_NUM
  for k = 1:ntrials
    trial_opts = opts;
    if ntrials > 1 && strcmp(mode, 'sim')
      trial_opts.seed = opts.seed + k - 1;
    end
    trial_opts.payload = make_trial_payload(opts, k);

    trial_cfg = cfg;
    if ntrials > 1 && k < ntrials
      suffix = sprintf('_trial%02d', k);
      trial_cfg.loopback.wav_tx = add_suffix(cfg.loopback.wav_tx, suffix);
      trial_cfg.loopback.wav_rx = add_suffix(cfg.loopback.wav_rx, suffix);
      trial_cfg.loopback.wav_live = add_suffix(cfg.loopback.wav_live, suffix);
      trial_cfg.loopback.engine_json = add_suffix(cfg.loopback.engine_json, suffix);
    end

    % Cihaz/amplifikator acilisindaki dusuk seviye veya tek seferlik sembol
    % kaybi/parazit nedeniyle olusan cerceve hatasi icin canli modda sinirli
    % retry. Her deneme capture gate'ine tabidir; ilk denemenin telemetrisi
    % raporda ayrica saklanir.
    max_attempts = 1;
    if strcmp(mode, 'live')
      retry_count = 0;
      if isfield(cfg.loopback, 'live_retry_count')
        retry_count = max(0, double(cfg.loopback.live_retry_count));
      elseif isfield(cfg.loopback, 'capture_retry_count')
        retry_count = max(0, double(cfg.loopback.capture_retry_count));
      end
      max_attempts = 1 + retry_count;
    end

    live_attempt = 0;
    initial_capture = [];
    initial_report = [];
    while true
      live_attempt = live_attempt + 1;
      trial_cfg.frames.seq_num = next_seq;
      next_seq = mod(next_seq + 1, 256);

      [y, meta_tx, lead_sec, ch_meta, trial_mode, fallback_from, fallback_reason] = ...
          run_mode(trial_cfg, trial_opts, mode, live_rec);

      % Kayit sagligi: cok dusuk seviyeli RX'i ACCEPT sayma.
      capture = evaluate_capture(y, cfg);
      if isempty(initial_capture)
        initial_capture = capture;   % ilk denemenin capture telemetrisi
      end

      % ---------------------------------------------------------------
      % Ortak alici hatti: tepe sinirlama -> dsp_frontend -> dfa_engine
      % ---------------------------------------------------------------
      peak = max(abs(y));
      if peak > cfg.tx.peak_limit
        y = y * (cfg.tx.peak_limit / peak);
      end

      [sym, trial_info] = dsp_frontend(y, trial_cfg);

      [trial_report, ~] = dfa_engine(sym, trial_cfg, trial_info, ...
                                     trial_cfg.loopback.engine_json);
      if isempty(initial_report)
        initial_report = trial_report;   % ilk denemenin DFA telemetrisi
      end

      if capture.ok && trial_report.accepted
        break;
      end
      if live_attempt >= max_attempts || ...
         ~should_retry_live_attempt(capture, trial_report)
        break;
      end

      % Basarisiz denemenin RX/live kaydini ve engine raporunu sakla;
      % sonraki deneme ayni taban dosya yollarini yeniden yazacak.
      failed_rx = add_suffix(trial_cfg.loopback.wav_rx, ...
                             sprintf('_attempt%02d', live_attempt));
      audiowrite(failed_rx, y, cfg.fs);
      failed_engine = add_suffix(trial_cfg.loopback.engine_json, ...
                                 sprintf('_attempt%02d', live_attempt));
      if exist(trial_cfg.loopback.engine_json, 'file') == 2
        copyfile(trial_cfg.loopback.engine_json, failed_engine);
      end
      if exist(trial_cfg.loopback.wav_live, 'file') == 2
        failed_live = add_suffix(trial_cfg.loopback.wav_live, ...
                                 sprintf('_attempt%02d', live_attempt));
        copyfile(trial_cfg.loopback.wav_live, failed_live);
      end
      if ~opts.quiet
        if ~capture.ok
          retry_reason = capture.reason;
        elseif isfield(trial_report, 'decision_reason')
          retry_reason = trial_report.decision_reason;
        else
          retry_reason = trial_report.status;
        end
        printf('[%02d/%02d] live retry %d/%d: %s\n', ...
               k, ntrials, live_attempt, max_attempts - 1, retry_reason);
        fflush(stdout);
      end
    end

    audiowrite(trial_cfg.loopback.wav_rx, y, cfg.fs);

    trials{k} = make_trial_result(k, trial_mode, trial_cfg, trial_opts, ...
        y, meta_tx, lead_sec, ch_meta, trial_report, trial_info, capture, ...
        fallback_from, fallback_reason);
    trials{k}.live_attempts = live_attempt;
    trials{k}.live_failed_attempts = live_attempt - 1;
    trials{k}.capture_initial = initial_capture;
    trials{k}.dfa_initial = initial_report;
    report = trial_report;
    info   = trial_info;

    if ntrials > 1 && ~opts.quiet
      sync_found = 0;
      if isfield(trial_report, 'sync') && isfield(trial_report.sync, 'found')
        sync_found = trial_report.sync.found;
      end
      printf('[%02d/%02d] payload=%s status=%s accepted=%d sync=%d peak=%.4f clip=%.3f', ...
             k, ntrials, trial_report.payload_hex, trials{k}.status, ...
             trials{k}.accepted, sync_found, capture.peak, ...
             capture.clip_fraction);
      if live_attempt > 1
        printf(' attempts=%d', live_attempt);
      end
      printf('\n');
      fflush(stdout);
    end
  end

  trials = [trials{:}];
  if ntrials == 1
    res = trials(1);
  else
    res = aggregate_results(trials, opts, cfg, mode);
  end

  fid = fopen(cfg.loopback.report_json, 'w');
  if fid < 0
    error('loopback_test:io', 'Rapor yazilamadi: %s', ...
          cfg.loopback.report_json);
  end
  fprintf(fid, '%s\n', jsonencode(res));
  fclose(fid);

  if opts.quiet
    if ntrials == 1
      sync_found = 0;
      if isfield(res, 'sync') && isfield(res.sync, 'found')
        sync_found = res.sync.found;
      end
      printf('loopback mode=%s status=%s accepted=%d payload=%s sync=%d capture_ok=%d peak=%.4f clip=%.3f gate=%.3f\n', ...
             res.mode, res.status, res.accepted, res.payload_hex, sync_found, ...
             res.capture_ok, res.capture.peak, res.capture.clip_fraction, ...
             res.capture.max_clip_fraction);
    else
      printf('loopback mode=%s trials=%d accepted=%d success=%.3f status=%s payload=%s capture_ok=%d/%d clip_max=%.3f gate=%.3f\n', ...
             res.mode, res.repeat, res.accepted_count, res.success_rate, ...
             res.status, res.payload_mode, res.capture_ok_count, res.repeat, ...
             res.capture_clip_max, res.max_clip_fraction);
    end
  elseif ntrials == 1
    print_summary(res);
  else
    print_trials_summary(res);
  end
end

% =======================================================================
% Mod calistiricilari
% =======================================================================

function [y, meta_tx, lead_sec, ch_meta] = run_sim(cfg, opts)
% Sentetik TX + rastgele on gecikme (ve opsiyonel kanal) -> alici girisi.
  c = cfg;
  c.tx.snr_db = opts.snr;

  rand('seed', opts.seed);
  if isempty(opts.lead)
    lo = cfg.loopback.lead_min_sec;
    hi = cfg.loopback.lead_max_sec;
    lead_sec = lo + (hi - lo) * rand();
  else
    lead_sec = max(0, double(opts.lead));
  end

  [y_tx, meta_tx] = tx_modulator(opts.payload, c, cfg.loopback.wav_tx);

  % On gecikme: gercek oda gibi alcak seviyeli ortam gurultusu.
  randn('seed', opts.seed + 1);
  ambient = cfg.demo.noise_rms * randn(round(lead_sec * cfg.fs), 1);
  y = [ambient; y_tx(:)];

  ch_meta = struct('enabled', false);
  if opts.channel
    c.channel            = cfg.demo.channel;
    c.channel.enabled    = true;
    c.channel.jitter_ms  = 5;
    c.channel.seed       = opts.seed + 2;
    [y, ch_meta] = channel_sim(y, c);
  end
end

function [y, meta_tx] = run_file(cfg, opts)
% Kaydedilmis WAV'i alici ornekleme hizina getir.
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

  meta_tx = struct('source', opts.input, 'fs_in', fs_in);
end

function [y, meta_tx, lead_sec, ch_meta] = run_live(cfg, opts, rec)
% Gercek hoparlor-mikrofon dongusu: kayit baslar, TX calinir, kayit alinir.
  if nargin < 3
    rec = [];
  end
  if isempty(rec)
    rec = create_live_recorder(cfg);
  end

  c = cfg;
  if ~opts.snr_set
    c.tx.snr_db = cfg.loopback.live_snr_db;
  else
    c.tx.snr_db = opts.snr;
  end
  [y_tx, meta_tx] = tx_modulator(opts.payload, c, cfg.loopback.wav_tx);

  try
    record(rec, opts.duration);
    pause(cfg.loopback.play_lead_sec);

    if opts.play
      sound(y_tx, cfg.fs);
    end

    remain = opts.duration - cfg.loopback.play_lead_sec - ...
             numel(y_tx) / cfg.fs - 0.2;
    if remain > 0
      pause(remain);
    end
    stop(rec);
  catch err
    try
      stop(rec);
    catch
    end
    rethrow(err);
  end

  y = getaudiodata(rec);
  if isempty(y)
    error('loopback_test:audio', 'Canli kayit bos dondu.');
  end
  audiowrite(cfg.loopback.wav_live, y, cfg.fs);

  lead_sec = cfg.loopback.play_lead_sec;
  ch_meta  = struct('enabled', true, 'type', 'acoustic_loopback');
end

function rec = create_live_recorder(cfg)
% Tek bir audiorecorder olustur ve ilk kayit oncesi kisa warm-up yap.
% Boylece tekrarlarda cihaz her trial'da yeniden acilmaz.
  if exist('audiorecorder', 'file') ~= 2
    error('loopback_test:audio', 'audiorecorder bulunamadi.');
  end

  rec = audiorecorder(cfg.fs, 16, 1);
  warm = max(0, double(cfg.loopback.recorder_warmup_sec));
  if warm > 0
    record(rec, warm);
    pause(warm + 0.1);
    stop(rec);
    getaudiodata(rec);   % warm-up tamponunu temizle
  end
end

function rec = prepare_live_recorder(cfg, opts)
% Repeat oncesi recorder'i hazirla. Fallback acikken hazirlik hatasi
% tum kosuyu durdurmaz; her trial kendi fallback'ini uygular.
  rec = [];
  try
    rec = create_live_recorder(cfg);
  catch err
    if ~opts.fallback
      rethrow(err);
    end
    warning('loopback:live', ...
            'Canli kayit hazirlanamadi (%s); sim moduna dusulecek.', ...
            err.message);
  end
end

function capture = evaluate_capture(y, cfg)
% Trial bazinda kayit sagligi. Cok dusuk RX seviyesi, DFA goreli
% esiklerle yanlislikla ACCEPT verse bile basarili sayilmaz.
% Tum modlarda uygulanir; 'min_peak' 0 verilerek kapatilabilir.
% Doygun RX de 'max_clip_fraction' ile hard gate'e tabidir; 1 degeri
% clip kontrolunu kapatir.
  min_peak = cfg.loopback.live_min_peak;
  max_clip_fraction = cfg.loopback.max_clip_fraction;
  capture = struct('ok', true, 'peak', 0, 'rms', 0, ...
                   'min_peak', min_peak, ...
                   'max_clip_fraction', max_clip_fraction, ...
                   'clip_level', cfg.loopback.clip_level, ...
                   'clip_fraction', 0, 'clipped', false, 'reason', '');

  if isempty(y)
    capture.ok = false;
    capture.reason = 'empty_rx';
    return;
  end

  y = double(y(:));
  capture.peak = max(abs(y));
  capture.rms  = sqrt(mean(y .^ 2));
  capture.clip_fraction = mean(abs(y) >= capture.clip_level);
  capture.clipped = capture.clip_fraction >= cfg.loopback.clip_warn_fraction;

  if ~isfinite(capture.peak) || capture.peak < min_peak
    capture.ok = false;
    capture.reason = sprintf('low_rx_peak %.4f < %.4f', ...
                             capture.peak, min_peak);
  elseif capture.clip_fraction > max_clip_fraction
    capture.ok = false;
    capture.reason = sprintf('clipped_rx %.3f > %.3f', ...
                             capture.clip_fraction, max_clip_fraction);
  end
end


function tf = is_retryable_capture(capture)
% Dusuk seviye/bos kayit cihaz acilisindan kaynaklanabilir; clip gate'i
% yeniden denemeyle duzelmez, bu nedenle retry kapsamina alinmaz.
  tf = false;
  if ~capture.ok
    tf = strncmp(capture.reason, 'low_rx_peak', 11) || ...
         strcmp(capture.reason, 'empty_rx');
  end
end


function tf = should_retry_live_attempt(capture, report)
% Canli denemede capture saglikliyken DFA reddi tek seferlik sembol
% kaybi/parazitten kaynaklanabilir. Bir kez daha dene; kalici hata son
% denemede yine REJECT olarak raporlanir.
  if ~capture.ok
    tf = is_retryable_capture(capture);
    return;
  end
  tf = ~logical(report.accepted);
end


function [y, meta_tx, lead_sec, ch_meta, mode_used, ...
          fallback_from, fallback_reason] = run_mode(cfg, opts, mode, live_rec)
% Secilen modu kos; live basarisizsa (fallback acikken) sim'e dus.
  lead_sec = NaN;
  ch_meta  = struct('enabled', false);
  meta_tx  = struct();
  mode_used = mode;
  fallback_from = '';
  fallback_reason = '';

  switch mode
    case 'sim'
      [y, meta_tx, lead_sec, ch_meta] = run_sim(cfg, opts);
    case 'file'
      [y, meta_tx] = run_file(cfg, opts);
    case 'live'
      try
        [y, meta_tx, lead_sec, ch_meta] = run_live(cfg, opts, live_rec);
      catch err
        if ~opts.fallback
          rethrow(err);
        end
        warning('loopback:live', ...
                'Canli kayit basarisiz (%s); sim moduna dusuluyor.', ...
                err.message);
        fallback_from   = 'live';
        fallback_reason = err.message;
        [y, meta_tx, lead_sec, ch_meta] = run_sim(cfg, opts);
        mode_used = 'sim';
      end
  end
end

function r = make_trial_result(k, trial_mode, cfg, opts, y, meta_tx, ...
                               lead_sec, ch_meta, report, info, capture, ...
                               fallback_from, fallback_reason)
% Tek bir tekrarin telemetrisini sabit alanli bir struct olarak kur.
  r = struct();
  r.tool           = 'loopback_test';
  r.version        = cfg.version;
  r.timestamp      = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  r.profile        = cfg.profile;
  r.fs             = cfg.fs;
  r.requested_mode = opts.mode;
  r.mode           = trial_mode;
  r.trial          = k;
  r.repeat         = opts.repeat;
  r.snr_db         = opts.snr;
  if (isfield(opts, 'random_payload') && opts.random_payload) || ...
     is_random_payload(opts.payload)
    r.payload_mode = 'random';
  else
    r.payload_mode = 'fixed';
  end
  r.duration_sec = numel(y) / cfg.fs;
  r.payload_hex  = report.payload_hex;
  r.sequence_number = field_default(report, 'sequence_number', NaN);
  r.sequence_hex    = field_default(report, 'sequence_hex', '');
  r.auth_ok         = logical(field_default(report, 'auth_ok', false));
  r.mac_match       = logical(field_default(report, 'mac_match', false));
  r.mac_tag_rx      = field_default(report, 'mac_tag_rx', '');
  if isfield(report, 'replay')
    r.replay = report.replay;
  else
    r.replay = struct('checked', false, 'detected', false, ...
                      'last_accepted_seq', NaN, 'window', 0, ...
                      'delta', NaN, 'reason', '');
  end
  r.dfa_status   = report.status;
  r.dfa_accepted = report.accepted;
  r.dfa_reason   = report.decision_reason;
  if isfield(report, 'alarms')
    r.dfa_alarms = report.alarms;
  else
    r.dfa_alarms = {};
  end
  r.status       = report.status;
  r.accepted     = logical(report.accepted) && logical(capture.ok);
  r.capture      = capture;
  r.capture_ok   = logical(capture.ok);
  if ~r.capture_ok
    % DFA goreli esiklerle zayif artigi cozebilir; kayit sagligi yoksa
    % trial'i basarili sayma.
    r.status = 'REJECT';
  end
  r.integrity_ok = report.integrity_ok;
  r.crc8_match   = report.crc8_match;
  r.alarm_count  = report.alarm_count;
  r.threat_level = report.ids.threat_level;
  if ~r.capture_ok
    if strncmp(capture.reason, 'clipped_rx', 10)
      r.threat_level = 'saturated';
    else
      r.threat_level = 'low_level';
    end
  end
  r.lead_sec     = lead_sec;
  r.channel      = ch_meta;
  r.detection    = info.detection;
  if isfield(report, 'sync')
    r.sync = report.sync;
  else
    r.sync = struct('enabled', false);
  end
  if isfield(report, 'resync')
    r.resync = report.resync;
  else
    r.resync = struct('applied', false, 'method', ...
                      'single_burst_removal_crc', 'skipped_symbol', '', ...
                      'skipped_offset', 0, 'candidate_count', 0, ...
                      'recovered_sequence', '');
  end
  if isfield(meta_tx, 'symbols')
    r.tx_symbols = meta_tx.symbols;
  else
    r.tx_symbols = '';
  end
  r.fallback_from   = fallback_from;
  r.fallback_reason = fallback_reason;
  r.paths = struct('report_json', cfg.loopback.report_json, ...
                   'engine_json', cfg.loopback.engine_json, ...
                   'wav_rx',      cfg.loopback.wav_rx, ...
                   'wav_tx',      cfg.loopback.wav_tx, ...
                   'wav_live',    cfg.loopback.wav_live, ...
                   'input',       opts.input);
end


% =======================================================================
% Tekrar ozeti
% =======================================================================

function res = aggregate_results(trials, opts, cfg, mode)
% N tekrarin sonuclarini tek bir rapora indirger.
  n = numel(trials);
  accepted     = [trials.accepted];
  dfa_accepted = [trials.dfa_accepted];
  capture_ok   = [trials.capture_ok];
  integrity    = [trials.integrity_ok];
  crc_ok       = [trials.crc8_match];

  res = struct();
  res.tool           = 'loopback_test';
  res.version        = cfg.version;
  res.timestamp      = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  res.profile        = cfg.profile;
  res.fs             = cfg.fs;
  res.requested_mode = opts.mode;
  res.mode           = mode;
  res.repeat         = n;
  res.attempts       = n;
  res.snr_db         = opts.snr;
  if is_random_payload(opts.payload)
    res.payload_mode = 'random';
    res.payload_hex  = 'RANDOM';
  else
    res.payload_mode = 'fixed';
    res.payload_hex  = trials(1).payload_hex;
  end
  res.payloads = {trials.payload_hex};
  res.accepted_count     = sum(accepted);
  res.dfa_accepted_count = sum(dfa_accepted);
  res.capture_ok_count   = sum(capture_ok);
  res.capture_fail_count = n - res.capture_ok_count;
  res.live_attempts      = [trials.live_attempts];
  res.live_retry_count   = sum(res.live_attempts > 1);
  res.capture_attempts   = res.live_attempts;   % geriye donuk alan adi
  res.capture_retry_count = res.live_retry_count;
  res.resync_count       = sum(arrayfun(@(t) logical(t.resync.applied), trials));
  res.success_rate       = res.accepted_count / n;
  if res.dfa_accepted_count == n
    res.dfa_status = 'ACCEPT';
  elseif res.dfa_accepted_count > 0
    res.dfa_status = 'PARTIAL';
  else
    res.dfa_status = 'REJECT';
  end
  res.dfa_reasons = arrayfun(@(t) t.dfa_reason, trials, ...
                             'UniformOutput', false);
  res.capture_reasons = arrayfun(@(t) t.capture.reason, trials, ...
                                 'UniformOutput', false);
  if res.accepted_count == n
    res.status = 'ACCEPT';
  elseif res.accepted_count > 0
    res.status = 'PARTIAL';
  else
    res.status = 'REJECT';
  end
  res.accepted       = res.accepted_count == n;
  res.dfa_accepted   = all(dfa_accepted);
  res.capture_ok     = all(capture_ok);
  res.capture_peaks  = zeros(1, n);
  res.capture_clip_fractions = zeros(1, n);
  capture_clipped = false;
  for k = 1:n
    res.capture_peaks(k) = trials(k).capture.peak;
    res.capture_clip_fractions(k) = trials(k).capture.clip_fraction;
    capture_clipped = capture_clipped || trials(k).capture.clipped;
  end
  res.capture_clip_max = max(res.capture_clip_fractions);
  res.capture_clipped  = capture_clipped;
  res.capture_clip_fail_count = sum(~capture_ok & ...
      (res.capture_clip_fractions > cfg.loopback.max_clip_fraction));
  res.max_clip_fraction = cfg.loopback.max_clip_fraction;
  res.integrity_ok = all(integrity);
  res.crc8_match   = all(crc_ok);
  res.auth_ok_count = sum([trials.auth_ok]);
  res.mac_match_count = sum([trials.mac_match]);
  res.replay_count = sum(arrayfun(@(t) logical(t.replay.detected), trials));
  res.sequence_numbers = [trials.sequence_number];
  res.alarm_count  = sum([trials.alarm_count]);
  if res.accepted && res.integrity_ok
    res.threat_level = 'authorized';
  elseif res.capture_fail_count == n
    if res.capture_clip_fail_count == n
      res.threat_level = 'saturated';
    elseif res.capture_clip_fail_count > 0
      res.threat_level = 'mixed';
    else
      res.threat_level = 'low_level';
    end
  elseif res.accepted_count > 0 || res.capture_fail_count > 0
    res.threat_level = 'mixed';
  else
    res.threat_level = 'unauthorized';
  end
  res.duration_sec = [trials.duration_sec];
  res.lead_sec     = [trials.lead_sec];
  res.channel      = trials(end).channel;
  res.detection    = aggregate_detection(trials);
  res.sync         = aggregate_sync(trials);
  res.tx_symbols   = '';
  res.trial_modes  = {trials.mode};
  res.fallback_from   = '';
  res.fallback_reason = '';
  for k = 1:n
    if ~isempty(trials(k).fallback_from)
      res.fallback_from   = trials(k).fallback_from;
      res.fallback_reason = trials(k).fallback_reason;
      break;
    end
  end
  res.trials = trials;
  res.paths  = trials(end).paths;
  res.paths.report_json = cfg.loopback.report_json;
end

function s = aggregate_sync(trials)
  n = numel(trials);
  enabled = false;
  found_count = 0;
  aligned_count = 0;
  locks = [];
  for k = 1:n
    if isfield(trials(k).sync, 'enabled') && trials(k).sync.enabled
      enabled = true;
      if isfield(trials(k).sync, 'found') && trials(k).sync.found
        found_count = found_count + 1;
      end
      if isfield(trials(k).sync, 'start_aligned') && trials(k).sync.start_aligned
        aligned_count = aligned_count + 1;
      end
      if isfield(trials(k).sync, 'lock_time')
        locks(end+1) = trials(k).sync.lock_time; %#ok<AGROW>
      end
    end
  end
  s = struct('enabled', enabled, ...
             'found', found_count == n, ...
             'start_aligned', aligned_count == n, ...
             'found_count', found_count, ...
             'aligned_count', aligned_count, ...
             'attempts', n, ...
             'found_rate', found_count / n, ...
             'aligned_rate', aligned_count / n);
  if ~isempty(locks)
    s.lock_times = locks;
  end
end

function d = aggregate_detection(trials)
  total = 0;
  active = 0;
  for k = 1:numel(trials)
    if isfield(trials(k), 'detection') && ...
       isfield(trials(k).detection, 'total_frames')
      total = total + trials(k).detection.total_frames;
      active = active + trials(k).detection.active_frames;
    end
  end
  if total > 0
    ratio = active / total;
  else
    ratio = 0;
  end
  d = struct('total_frames', total, ...
             'active_frames', active, ...
             'active_ratio', ratio, ...
             'channel_present', active > 0);
end

function print_trials_summary(res)
% Tekrarlı kosunun insan-okur ozeti.
  printf('\n==============================================================\n');
  printf(' ACOUSTIC LOOPBACK REPEAT (%s)\n', upper(res.profile));
  printf('==============================================================\n');
  printf(' Mode        : %s (repeat=%d)\n', res.mode, res.repeat);
  if strcmp(res.payload_mode, 'random')
    printf(' Payload     : rastgele (her tekrar 4 bayt)\n');
  else
    printf(' Payload     : %s\n', res.payload_hex);
  end
  printf(' Trials      : %d/%d accepted (%.1f%%)\n', ...
         res.accepted_count, res.repeat, 100 * res.success_rate);
  printf(' Capture     : ok=%d/%d (peak min %.4f, max %.4f; clip max %.3f/%.3f)\n', ...
         res.capture_ok_count, res.repeat, ...
         min(res.capture_peaks), max(res.capture_peaks), ...
         res.capture_clip_max, res.max_clip_fraction);
  if isfield(res, 'live_retry_count') && res.live_retry_count > 0
    capture_retries = 0;
    dfa_retries = 0;
    for k = 1:res.repeat
      if res.trials(k).live_attempts > 1
        if isfield(res.trials(k), 'capture_initial') && ...
           ~res.trials(k).capture_initial.ok
          capture_retries = capture_retries + 1;
        else
          dfa_retries = dfa_retries + 1;
        end
      end
    end
    printf(' Retry       : %d/%d trial(s) yeniden denendi (capture=%d, dfa=%d; gate korunuyor)\n', ...
           res.live_retry_count, res.repeat, capture_retries, dfa_retries);
  end
  if res.capture_clipped
    if res.capture_clip_fail_count > 0
      printf('               SATURATION: %d/%d trial clip gate''ini asti (max %.3f > %.3f)\n', ...
             res.capture_clip_fail_count, res.repeat, ...
             res.capture_clip_max, res.max_clip_fraction);
    else
      printf('               SATURATION: RX orneklerinin en az biri clip esigini asti\n');
    end
  end
  printf(' DFA         : status=%s | dfa_accept=%d/%d | integrity=%d | crc8=%d | alarms=%d\n', ...
         field_default(res, 'dfa_status', res.status), ...
         res.dfa_accepted_count, res.repeat, ...
         res.integrity_ok, res.crc8_match, res.alarm_count);
  if isfield(res, 'resync_count') && res.resync_count > 0
    printf(' Resync      : %d/%d trial CRC-8 ile tek-sahte-burst atlanarak duzeltildi\n', ...
           res.resync_count, res.repeat);
  end
  if isfield(res, 'sync') && isfield(res.sync, 'enabled') && res.sync.enabled
    printf(' SYNC        : found=%d/%d aligned=%d/%d\n', ...
           res.sync.found_count, res.sync.attempts, ...
           res.sync.aligned_count, res.sync.attempts);
  end
  printf(' Report      : %s\n', res.paths.report_json);
  failed = find(~[res.trials.accepted]);
  for k = failed
    sync_found = 0;
    if isfield(res.trials(k).sync, 'found')
      sync_found = res.trials(k).sync.found;
    end
    printf(' Fail [%02d] payload=%s status=%s sync=%d\n', ...
           k, res.trials(k).payload_hex, res.trials(k).status, sync_found);
    if isfield(res.trials(k), 'dfa_reason') && ~isempty(res.trials(k).dfa_reason)
      printf('      dfa_reason=%s\n', res.trials(k).dfa_reason);
    end
    if isfield(res.trials(k), 'capture') && ~res.trials(k).capture.ok
      dfa_status = field_default(res.trials(k), 'dfa_status', 'n/a');
      printf('      capture=%s (peak %.4f, dfa=%s)\n', ...
             res.trials(k).capture.reason, res.trials(k).capture.peak, ...
             dfa_status);
    end
  end
end

% =======================================================================
% Yardimcilar
% =======================================================================

function validate_repeat(n)
% repeat pozitif tam sayi olmali.
  if ~isscalar(n) || ~isfinite(n) || n < 1 || n ~= fix(n)
    error('loopback_test:repeat', ...
          'repeat pozitif tam sayi olmali (ornek: 15).');
  end
end

function tf = is_random_payload(payload)
% 'random' ozel degerini (buyuk/kucuk harf duyarsiz) tanir.
  tf = false;
  if ischar(payload)
    tf = strcmpi(payload, 'random');
  elseif isstring(payload) && isscalar(payload)
    tf = strcmpi(char(payload), 'random');
  end
end

function payload = make_trial_payload(opts, trial)
% Sabit payload'u aynen; 'random' ise trial'a bagli 4 bayt uret.
  if is_random_payload(opts.payload)
    rand('seed', opts.seed + 1000 + trial);
    payload = uint8(floor(256 * rand(1, 4)));
  else
    payload = opts.payload;
  end
end

function path_out = add_suffix(path_in, suffix)
% Dosya adina uzantidan once sonek ekle.
  [d, n, e] = fileparts(path_in);
  path_out = fullfile(d, [n suffix e]);
end

function mode = resolve_mode(opts)
% 'auto' secimini ortama gore cozer.
  mode = lower(opts.mode);
  if strcmp(mode, 'auto')
    if ~isempty(opts.input)
      mode = 'file';
    elseif strcmp(getenv('DFA_LOOPBACK_LIVE'), '1')
      mode = 'live';
    else
      mode = 'sim';
    end
  end
  if ~any(strcmp(mode, {'sim', 'file', 'live'}))
    error('loopback_test:mode', ...
          'Gecersiz mod: %s (sim|file|live|auto)', mode);
  end
end

function opts = parse_options(varargin)
% Isim-deger ciftlerini dogrula ve varsayilanlarla birlestir.
  opts = struct('mode', '', 'profile', '', 'input', '', ...
                'payload', '0xDEADBEEF', 'repeat', [], 'lead', [], 'snr', [], ...
                'snr_set', false, 'channel', [], 'duration', [], ...
                'play', true, 'fallback', true, 'seed', [], ...
                'out', '', 'quiet', false, 'min_peak', [], ...
                'max_clip_fraction', []);

  if mod(numel(varargin), 2) ~= 0
    error('loopback_test:args', 'Secenekler isim-deger ciftleri olmali.');
  end

  for k = 1:2:numel(varargin)
    name = lower(char(varargin{k}));
    val  = varargin{k+1};
    switch name
      case 'mode',     opts.mode = lower(char(val));
      case 'profile',  opts.profile = char(val);
      case 'input',    opts.input = char(val);
      case 'payload',  opts.payload = val;
      case 'repeat',   opts.repeat = double(val);
      case 'lead',     opts.lead = double(val);
      case 'snr',      opts.snr = double(val); opts.snr_set = true;
      case 'channel',  opts.channel = logical(val);
      case 'duration', opts.duration = double(val);
      case 'play',     opts.play = logical(val);
      case 'fallback', opts.fallback = logical(val);
      case 'seed',     opts.seed = double(val);
      case 'out',      opts.out = char(val);
      case 'quiet',    opts.quiet = logical(val);
      case 'min_peak', opts.min_peak = double(val);
      case 'max_clip_fraction', opts.max_clip_fraction = double(val);
      otherwise
        error('loopback_test:opt', 'Bilinmeyen secenek: %s', name);
    end
  end
end

function print_summary(res)
% Insan-okur ozet.
  printf('\n==============================================================\n');
  printf(' ACOUSTIC LOOPBACK (%s)\n', upper(res.profile));
  printf('==============================================================\n');
  printf(' Mode        : %s\n', res.mode);
  if isfield(res, 'tx_symbols')
    printf(' TX symbols  : %s\n', res.tx_symbols);
  end
  if isfinite(res.lead_sec)
    printf(' Lead        : %.3f s\n', res.lead_sec);
  end
  if isfield(res.channel, 'enabled') && res.channel.enabled
    if isfield(res.channel, 'freq_offset_hz')
      printf(' Channel     : freq %+.1f Hz, ppm %+.1f, echo %.2f @ %.1f ms\n', ...
             res.channel.freq_offset_hz, res.channel.clock_ppm, ...
             res.channel.echo_gain, res.channel.echo_delay_ms);
    else
      printf(' Channel     : %s\n', ...
             char(field_default(res.channel, 'type', 'enabled')));
    end
  end
  printf(' Duration    : %.2f s (%d analiz cercevesi)\n', ...
         res.duration_sec, res.detection.total_frames);
  printf(' Detection   : %s (%d/%d tonlu cerceve, oran %.2f)\n', ...
         string_bool(res.detection.channel_present), ...
         res.detection.active_frames, res.detection.total_frames, ...
         res.detection.active_ratio);
  if isfield(res, 'capture')
    printf(' Capture     : peak=%.4f rms=%.4f clip=%.3f/%.3f ok=%d\n', ...
           res.capture.peak, res.capture.rms, ...
           res.capture.clip_fraction, res.capture.max_clip_fraction, ...
           res.capture.ok);
    if res.capture.clipped
      printf('               SATURATION: RX clip esigini asti\n');
    end
  end
  if isfield(res, 'sync') && isfield(res.sync, 'enabled') && res.sync.enabled
    lock_txt = 'n/a';
    if isfield(res.sync, 'lock_time')
      lock_txt = sprintf('%.3f s', res.sync.lock_time);
    end
    printf(' SYNC        : found=%d aligned=%d lock=%s\n', ...
           logical(res.sync.found), logical(res.sync.start_aligned), lock_txt);
  end
  printf(' DFA         : status=%s | dfa_status=%s | integrity=%d | payload=%s | threat=%s\n', ...
         res.status, field_default(res, 'dfa_status', res.status), ...
         res.integrity_ok, res.payload_hex, res.threat_level);
  if res.alarm_count > 0
    printf(' Alarms      : %d\n', res.alarm_count);
  end
  printf(' Report      : %s\n', res.paths.report_json);
end

function value = field_default(s, name, default)
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end

function txt = string_bool(flag)
  if flag
    txt = 'TESPIT';
  else
    txt = 'sessiz';
  end
end

