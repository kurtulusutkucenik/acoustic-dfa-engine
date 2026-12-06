function [json_line, telemetry, report, info] = cli_listen(varargin)
% CLI_LISTEN - Headless dinleyici: tek satir JSON telemetri uretir.
%
%   [json_line, telemetry] = cli_listen('input', 'kayit.wav')
%   [json_line, telemetry] = cli_listen('mode', 'live', 'duration', 5)
%
%   Zincir: WAV / canli kayit -> dsp_frontend -> dfa_engine -> tek satir
%   JSON. Amac, motoru otonom ajanlara veya izleme altyapisina baglamak;
%   stdout yalnizca bir satir JSON icerir, insan-okur log basilmaz.
%
%   Secenekler (isim-deger ciftleri; kucuk/buyuk harf duyarsiz):
%     'mode'         : 'auto'|'file'|'live'  (auto: input varsa file, yoksa live)
%     'input'        : WAV yolu               (file modu)
%     'profile'      : 'audible'|'ultrasonic' (DFA_PROFILE)
%     'duration'     : canli kayit suresi [s] (cfg.loopback.duration_sec)
%     'json_out'     : ayni JSON satirini dosyaya da yaz
%     'wav_out'      : canli kaydi WAV olarak sakla
%     'report_out'   : dfa_engine tam raporunu JSON dosyasina yaz
%     'fail_on_error': hata JSON'u basildiktan sonra yeniden firlat (false)
%
%   Ciktilar:
%     json_line : tek satir JSON metni (stdout'a basilir)
%     telemetry : ayni alanlarin Octave struct hali
%     report    : dfa_engine raporu (hata durumunda bos)
%     info      : dsp_frontend bilgisi (hata durumunda bos)
%
%   Telemetri semasi (acoustic-dfa.telemetry/1.0):
%     schema, engine_version, timestamp, ok, mode, source, profile,
%     sample_rate_hz, input_sample_rate_hz, resampled, duration_sec,
%     status, accepted, integrity_ok, crc8_match, payload_hex,
%     threat_level, alarm_count, decision_reason, rx_method,
%     detection.{channel_present,active_frames,total_frames,active_ratio,...},
%     sync.{enabled,found,locked,start_aligned,lock_time_sec,...}
%
%   Hata halinde `ok=false`, `status="ERROR"` ve `error` alani uretilir.
%   Varsayilan olarak fonksiyon hata firlatmaz; boylece headless tuketici
%   her zaman gecerli JSON alir. 'fail_on_error', true ile hata yeniden
%   firlatilir (JSON yine de basilir).
%
%   Ornekler:
%     octave --no-gui --eval "addpath('tools'); cli_listen('input','out/audible/tx_frame_sync.wav');"
%     octave --no-gui --eval "addpath('tools'); cli_listen('mode','live','duration',4);"
%     octave --no-gui --eval "addpath('tools'); cli_listen('input','k.wav','json_out','out/cli/telemetry.json');"
%
%   Not: 'live' modu gercek mikrofon ve calisan ses sunucusu (ALSA/PulseAudio)
%   gerektirir. Erisilemezse JSON hata nesnesi dondurulur; sahte bir sim
%   sonucu uretilmez.

  root = fileparts(fileparts(mfilename('fullpath')));
  if isempty(root)
    root = pwd;
  end
  addpath(root);
  addpath(fullfile(root, 'lib'));

  opts = default_options();
  cfg = [];
  report = [];
  info = [];
  telemetry = struct();
  mode = '';

  try
    opts = parse_options(opts, varargin{:});
    if isempty(opts.profile)
      opts.profile = getenv('DFA_PROFILE');
    end
    cfg = config(opts.profile, '', 'frame');
    cfg.plot.enabled = false;
    if isempty(opts.duration)
      opts.duration = cfg.loopback.duration_sec;
    end

    mode = resolve_mode(opts);
    [y, meta] = acquire_signal(cfg, opts, mode);
    [sym, info] = dsp_frontend(y, cfg);
    [report, ~] = dfa_engine(sym, cfg, info, opts.report_out);

    telemetry = build_telemetry(cfg, opts, mode, meta, report, info);
    json_line = jsonencode(telemetry);
    emit_json(json_line, opts.json_out);
  catch err
    telemetry = error_telemetry(cfg, opts, mode, err);
    json_line = jsonencode(telemetry);
    emit_json(json_line, opts.json_out);
    report = [];
    info = [];
    if opts.fail_on_error
      rethrow(err);
    end
  end
end

% =======================================================================
% Girdi edinme
% =======================================================================
function [y, meta] = acquire_signal(cfg, opts, mode)
% WAV dosyasini veya canli mikrofon kaydini cfg.fs'e hazirlar.
  meta = struct('source', '', 'input_sample_rate_hz', cfg.fs, ...
                'resampled', false, 'duration_sec', NaN);

  switch mode
    case 'file'
      if exist(opts.input, 'file') ~= 2
        error('cli_listen:input', 'WAV bulunamadi: %s', opts.input);
      end
      [raw, fs_in] = audioread(opts.input);
      y = double(raw);
      if size(y, 2) > 1
        y = mean(y, 2);
      end
      y = y(:);
      if isempty(y)
        error('cli_listen:empty', 'WAV bos: %s', opts.input);
      end

      meta.source = opts.input;
      meta.input_sample_rate_hz = fs_in;
      if fs_in ~= cfg.fs
        n_in  = numel(y);
        t_src = (0:n_in-1)' / fs_in;
        n_out = round(n_in * cfg.fs / fs_in);
        t_new = (0:n_out-1)' / cfg.fs;
        y = interp1(t_src, y, t_new, 'linear', 0);
        meta.resampled = true;
      end

    case 'live'
      if exist('audiorecorder', 'file') ~= 2
        error('cli_listen:audio', 'audiorecorder bulunamadi (canli mod).');
      end
      if ~(isfinite(opts.duration) && opts.duration > 0)
        error('cli_listen:duration', 'Gecersiz kayit suresi: %g', opts.duration);
      end

      rec = audiorecorder(cfg.fs, 16, 1);
      recordblocking(rec, opts.duration);
      y = double(getaudiodata(rec));
      y = y(:);
      meta.source = 'microphone';

      if ~isempty(opts.wav_out)
        out_dir = fileparts(opts.wav_out);
        if ~isempty(out_dir) && ~exist(out_dir, 'dir')
          mkdir(out_dir);
        end
        audiowrite(opts.wav_out, y, cfg.fs);
        meta.wav_out = opts.wav_out;
      end
  end

  if isempty(y)
    error('cli_listen:empty', 'Alinan sinyal bos.');
  end
  y(~isfinite(y)) = 0;
  meta.duration_sec = numel(y) / cfg.fs;
end

function emit_json(json_line, json_out)
% Tek satir JSON'u stdout'a basar; istenirse ayni satiri dosyaya yazar.
  fprintf('%s\n', json_line);
  fflush(stdout);

  if isempty(json_out)
    return;
  end

  try
    out_dir = fileparts(json_out);
    if ~isempty(out_dir) && ~exist(out_dir, 'dir')
      mkdir(out_dir);
    end
    fid = fopen(json_out, 'w');
    if fid >= 0
      fprintf(fid, '%s\n', json_line);
      fclose(fid);
    end
  catch
    % Dosya hatasi stdout telemetrisini bozmamali.
  end
end

% =======================================================================
% Telemetri
% =======================================================================
function t = build_telemetry(cfg, opts, mode, meta, report, info)
  t = struct();
  t.schema                = 'acoustic-dfa.telemetry/1.0';
  t.engine_version        = cfg.version;
  t.timestamp             = report.timestamp;
  t.ok                    = true;
  t.mode                  = mode;
  t.source                = meta.source;
  t.profile               = cfg.profile;
  t.sample_rate_hz        = cfg.fs;
  t.input_sample_rate_hz  = meta.input_sample_rate_hz;
  t.resampled             = logical(meta.resampled);
  t.duration_sec          = meta.duration_sec;
  t.status                = report.status;
  t.accepted              = logical(report.accepted);
  t.integrity_ok          = logical(report.integrity_ok);
  t.crc8_match            = logical(report.crc8_match);
  t.payload_hex           = report.payload_hex;
  t.threat_level          = report.ids.threat_level;
  t.alarm_count           = report.alarm_count;
  t.decision_reason       = report.decision_reason;
  t.rx_method             = field_or(info, 'method', 'unknown');
  t.detection             = detection_telemetry(cfg, report);
  t.sync                  = sync_telemetry(field_or(report, 'sync', struct()));

  if isfield(meta, 'wav_out')
    t.wav_out = meta.wav_out;
  end
  if ~isempty(opts.json_out)
    t.json_out = opts.json_out;
  end
end

function d = detection_telemetry(cfg, report)
% IDS tespit ozetini sabit alanli bir JSON nesnesine cevirir.
  src = struct();
  if isfield(report, 'detection') && isstruct(report.detection)
    src = report.detection;
  end

  d = struct();
  d.channel_present  = logical(field_or(src, 'channel_present', false));
  d.active_frames    = field_or(src, 'active_frames', 0);
  d.total_frames     = field_or(src, 'total_frames', 0);
  d.active_ratio     = field_or(src, 'active_ratio', 0);
  d.min_tonal_frames = field_or(src, 'min_tonal_frames', 0);
  d.min_active_ratio = field_or(src, 'min_active_ratio', 0);
  d.band_hz          = cfg.band;
  d.profile          = cfg.profile;
end

function s = sync_telemetry(src)
% Preamble kilidi alanlarini eksiksiz, sabit semali hale getirir.
  s = struct();
  s.enabled        = false;
  s.require        = false;
  s.pattern        = '';
  s.found          = false;
  s.locked         = false;
  s.start_aligned  = false;
  s.matched_frames = 0;
  s.lock_frame     = NaN;
  s.start_frame    = NaN;
  s.lock_time_sec  = NaN;
  s.start_time_sec = NaN;

  if ~isstruct(src)
    return;
  end

  s.enabled        = logical(field_or(src, 'enabled', false));
  s.require        = logical(field_or(src, 'require', false));
  s.pattern        = field_or(src, 'pattern', '');
  s.found          = logical(field_or(src, 'found', false));
  s.locked         = logical(field_or(src, 'locked', false));
  s.start_aligned  = logical(field_or(src, 'start_aligned', false));
  s.matched_frames = field_or(src, 'matched_frames', 0);
  s.lock_frame     = field_or(src, 'lock_frame', NaN);
  s.start_frame    = field_or(src, 'start_frame', NaN);
  s.lock_time_sec  = field_or(src, 'lock_time', NaN);
  s.start_time_sec = field_or(src, 'start_time', NaN);
end

function t = error_telemetry(cfg, opts, mode, err)
% Hata durumunda da tuketicinin okuyabilecegi sabit semali JSON uretir.
  t = struct();
  t.schema         = 'acoustic-dfa.telemetry/1.0';
  t.engine_version = 'unknown';
  t.profile        = opts.profile;
  t.sample_rate_hz = 0;

  if isstruct(cfg)
    if isfield(cfg, 'version')
      t.engine_version = cfg.version;
    end
    if isfield(cfg, 'profile')
      t.profile = cfg.profile;
    end
    if isfield(cfg, 'fs')
      t.sample_rate_hz = cfg.fs;
    end
  end
  if isempty(t.profile)
    t.profile = 'unknown';
  end

  if strcmp(mode, 'live') || (isempty(mode) && isempty(opts.input))
    source = 'microphone';
  else
    source = opts.input;
  end

  t.timestamp             = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  t.ok                    = false;
  t.mode                  = mode;
  if isempty(t.mode)
    t.mode = opts.mode;
  end
  t.source                = source;
  t.input_sample_rate_hz  = t.sample_rate_hz;
  t.resampled             = false;
  t.duration_sec          = NaN;
  t.status                = 'ERROR';
  t.accepted              = false;
  t.integrity_ok          = false;
  t.crc8_match            = false;
  t.payload_hex           = '';
  t.threat_level          = 'unknown';
  t.alarm_count           = 0;
  t.decision_reason       = '';
  t.rx_method             = 'unknown';
  t.detection             = struct('channel_present', false, ...
                                   'active_frames', 0, ...
                                   'total_frames', 0, ...
                                   'active_ratio', 0, ...
                                   'min_tonal_frames', 0, ...
                                   'min_active_ratio', 0, ...
                                   'band_hz', [], ...
                                   'profile', t.profile);
  t.sync                  = sync_telemetry(struct());
  t.error                 = err.message;
  t.error_id              = err.identifier;
end

% =======================================================================
% Secenekler
% =======================================================================
function opts = default_options()
  opts = struct('mode', 'auto', 'profile', '', 'input', '', ...
                'duration', [], 'json_out', '', 'wav_out', '', ...
                'report_out', '', 'fail_on_error', false);
end

function opts = parse_options(opts, varargin)
% Isim-deger ciftlerini dogrula ve varsayilanlarla birlestir.
  if mod(numel(varargin), 2) ~= 0
    error('cli_listen:args', 'Secenekler isim-deger ciftleri olmali.');
  end

  for k = 1:2:numel(varargin)
    name = lower(char(varargin{k}));
    val  = varargin{k+1};
    switch name
      case 'mode',          opts.mode = lower(char(val));
      case 'profile',       opts.profile = char(val);
      case 'input',         opts.input = char(val);
      case 'duration',      opts.duration = double(val);
      case 'json_out',      opts.json_out = char(val);
      case 'wav_out',       opts.wav_out = char(val);
      case 'report_out',    opts.report_out = char(val);
      case 'fail_on_error', opts.fail_on_error = logical(val);
      otherwise
        error('cli_listen:opt', 'Bilinmeyen secenek: %s', name);
    end
  end
end

function mode = resolve_mode(opts)
% 'auto' secimini girdi varligina gore cozer.
  mode = lower(opts.mode);
  if any(strcmp(mode, {'auto', ''}))
    if isempty(opts.input)
      mode = 'live';
    else
      mode = 'file';
    end
  end

  if ~any(strcmp(mode, {'file', 'live'}))
    error('cli_listen:mode', ...
          'Gecersiz mod: %s (file|live|auto)', mode);
  end
  if strcmp(mode, 'file') && isempty(opts.input)
    error('cli_listen:input', ...
          'file modu icin ''input'' WAV yolu gerekli.');
  end
end

function value = field_or(s, name, default)
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end



