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
%
%   Ciktilar:
%     out/loopback/loopback_report.json      ozet telemetri
%     out/loopback/dfa_report_loopback.json  dfa_engine raporu
%     out/loopback/loopback_tx.wav / loopback_rx.wav
%     out/loopback/loopback_live.wav         (yalnizca live)
%
%   Ornekler:
%     octave --no-gui --eval "addpath('tools'); loopback_test()"
%     octave --no-gui --eval "addpath('tools'); loopback_test('mode','file','input','out/audible/rx_channel.wav')"
%     octave --no-gui --eval "addpath('tools'); loopback_test('mode','live','duration',5)"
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

  report   = [];
  info     = [];
  res      = struct();
  res.tool           = 'loopback_test';
  res.version        = cfg.version;
  res.timestamp      = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  res.profile        = cfg.profile;
  res.fs             = cfg.fs;
  res.requested_mode = opts.mode;
  res.snr_db         = opts.snr;

  lead_sec = NaN;
  ch_meta  = struct('enabled', false);
  meta_tx  = struct();

  switch mode
    case 'sim'
      [y, meta_tx, lead_sec, ch_meta] = run_sim(cfg, opts);
    case 'file'
      [y, meta_tx] = run_file(cfg, opts);
    case 'live'
      try
        [y, meta_tx, lead_sec, ch_meta] = run_live(cfg, opts);
      catch err
        if ~opts.fallback
          rethrow(err);
        end
        warning('loopback:live', ...
                'Canli kayit basarisiz (%s); sim moduna dusuluyor.', ...
                err.message);
        res.fallback_from   = 'live';
        res.fallback_reason = err.message;
        [y, meta_tx, lead_sec, ch_meta] = run_sim(cfg, opts);
        mode = 'sim';
      end
  end

  % -------------------------------------------------------------------
  % Ortak alici hatti: tepe sinirlama -> dsp_frontend -> dfa_engine
  % -------------------------------------------------------------------
  peak = max(abs(y));
  if peak > cfg.tx.peak_limit
    y = y * (cfg.tx.peak_limit / peak);
  end
  audiowrite(cfg.loopback.wav_rx, y, cfg.fs);

  [sym, info] = dsp_frontend(y, cfg);
  [report, ~] = dfa_engine(sym, cfg, info, cfg.loopback.engine_json);

  res.mode         = mode;
  res.duration_sec = numel(y) / cfg.fs;
  res.payload_hex  = report.payload_hex;
  res.status       = report.status;
  res.accepted     = report.accepted;
  res.integrity_ok = report.integrity_ok;
  res.crc8_match   = report.crc8_match;
  res.alarm_count  = report.alarm_count;
  res.threat_level = report.ids.threat_level;
  res.lead_sec     = lead_sec;
  res.channel      = ch_meta;
  res.detection    = info.detection;
  if isfield(report, 'sync')
    res.sync = report.sync;
  end
  if isfield(meta_tx, 'symbols')
    res.tx_symbols = meta_tx.symbols;
  end

  res.paths = struct('report_json', cfg.loopback.report_json, ...
                     'engine_json', cfg.loopback.engine_json, ...
                     'wav_rx',      cfg.loopback.wav_rx, ...
                     'wav_tx',      cfg.loopback.wav_tx);
  switch mode
    case 'file'
      res.paths.input = opts.input;
    case 'live'
      res.paths.wav_live = cfg.loopback.wav_live;
  end

  fid = fopen(cfg.loopback.report_json, 'w');
  if fid < 0
    error('loopback_test:io', 'Rapor yazilamadi: %s', ...
          cfg.loopback.report_json);
  end
  fprintf(fid, '%s\n', jsonencode(res));
  fclose(fid);

  sync_found = 0;
  if isfield(res, 'sync') && isfield(res.sync, 'found')
    sync_found = res.sync.found;
  end

  if opts.quiet
    printf('loopback mode=%s status=%s accepted=%d payload=%s sync=%d\n', ...
           mode, res.status, res.accepted, res.payload_hex, sync_found);
  else
    print_summary(res);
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

function [y, meta_tx, lead_sec, ch_meta] = run_live(cfg, opts)
% Gercek hoparlor-mikrofon dongusu: kayit baslar, TX calinir, kayit alinir.
  if exist('audiorecorder', 'file') ~= 2
    error('loopback_test:audio', 'audiorecorder bulunamadi.');
  end

  c = cfg;
  if ~opts.snr_set
    c.tx.snr_db = cfg.loopback.live_snr_db;
  else
    c.tx.snr_db = opts.snr;
  end
  [y_tx, meta_tx] = tx_modulator(opts.payload, c, cfg.loopback.wav_tx);

  rec = audiorecorder(cfg.fs, 16, 1);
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

  y = getaudiodata(rec);
  audiowrite(cfg.loopback.wav_live, y, cfg.fs);

  lead_sec = cfg.loopback.play_lead_sec;
  ch_meta  = struct('enabled', true, 'type', 'acoustic_loopback');
end


% =======================================================================
% Yardimcilar
% =======================================================================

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
                'payload', '0xDEADBEEF', 'lead', [], 'snr', [], ...
                'snr_set', false, 'channel', [], 'duration', [], ...
                'play', true, 'fallback', true, 'seed', [], ...
                'out', '', 'quiet', false);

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
      case 'lead',     opts.lead = double(val);
      case 'snr',      opts.snr = double(val); opts.snr_set = true;
      case 'channel',  opts.channel = logical(val);
      case 'duration', opts.duration = double(val);
      case 'play',     opts.play = logical(val);
      case 'fallback', opts.fallback = logical(val);
      case 'seed',     opts.seed = double(val);
      case 'out',      opts.out = char(val);
      case 'quiet',    opts.quiet = logical(val);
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
  if isfield(res, 'sync') && isfield(res.sync, 'enabled') && res.sync.enabled
    lock_txt = 'n/a';
    if isfield(res.sync, 'lock_time')
      lock_txt = sprintf('%.3f s', res.sync.lock_time);
    end
    printf(' SYNC        : found=%d aligned=%d lock=%s\n', ...
           logical(res.sync.found), logical(res.sync.start_aligned), lock_txt);
  end
  printf(' DFA         : status=%s | integrity=%d | payload=%s | threat=%s\n', ...
         res.status, res.integrity_ok, res.payload_hex, res.threat_level);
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

