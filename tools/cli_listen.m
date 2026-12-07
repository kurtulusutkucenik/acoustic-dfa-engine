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

    if strcmpi(opts.mode, 'stream')
      opts.stream = true;
      opts.mode   = 'auto';
    end
    if opts.stream
      if isempty(opts.window_sec),  opts.window_sec = cfg.stream.window_sec; end
      if isempty(opts.hop_sec),     opts.hop_sec = cfg.stream.hop_sec; end
      if isempty(opts.max_packets), opts.max_packets = cfg.stream.max_packets; end
      if isempty(opts.jsonl_out),   opts.jsonl_out = cfg.stream.jsonl_out; end
      if ~opts.duration_set
        opts.duration = 0;   % canli stream varsayilan olarak sinirsiz
      end
    elseif isempty(opts.duration)
      opts.duration = cfg.loopback.duration_sec;
    end

    mode = resolve_mode(opts);
    if opts.stream
      [json_line, telemetry, report, info] = stream_listen(cfg, opts, mode);
      return;
    end

    [y, meta] = acquire_signal(cfg, opts, mode);
    [sym, info] = dsp_frontend(y, cfg);
    [report, ~] = dfa_engine(sym, cfg, info, opts.report_out);

    telemetry = build_telemetry(cfg, opts, mode, meta, report, info);
    json_line = jsonencode(telemetry);
    emit_json(json_line, opts.json_out);
  catch err
    telemetry = error_telemetry(cfg, opts, mode, err);
    json_line = jsonencode(telemetry);
    if opts.stream && ~isempty(opts.jsonl_out)
      emit_jsonl(json_line, opts.jsonl_out, false);
    else
      emit_json(json_line, opts.json_out);
    end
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

% =======================================================================
% Faz 6: kayan pencere / JSONL streaming
% =======================================================================
function [json_text, telemetry, last_report, last_info] = stream_listen(cfg, opts, mode)
% STREAM_LISTEN - Kesintisiz/kayan pencere dinleme ve JSONL emit.
%
%   file modunda WAV sonuna kadar, live modunda duration/max_packets
%   sinirina kadar calisir. Ayni seq_num yalnizca bir kez emit edilir.
  telemetry   = [];
  last_report = [];
  last_info   = [];
  lines       = {};
  seen_seq    = [];

  win = max(1, round(opts.window_sec * cfg.fs));
  hop = max(1, round(opts.hop_sec * cfg.fs));
  if opts.hop_sec > opts.window_sec
    error('cli_listen:stream', 'hop_sec window_sec''den buyuk olamaz.');
  end

  fid = open_jsonl(opts.jsonl_out);
  try
    switch mode
      case 'file'
        [y, meta] = acquire_signal(cfg, opts, 'file');
        ends = stream_window_ends(numel(y), win, hop);
        for i = 1:numel(ends)
          last = ends(i);
          first = max(1, last - win + 1);
          [emit, t, last_report, last_info, seen_seq] = ...
              process_stream_window(y(first:last), cfg, opts, 'file', ...
                                    meta, i, win, hop, seen_seq, 0);
          if emit
            line = jsonencode(t);
            emit_json_line(line, opts.jsonl_out, fid);
            lines{end+1} = line; %#ok<AGROW>
            telemetry = append_telemetry(telemetry, t);
          end
          if opts.max_packets > 0 && numel(seen_seq) >= opts.max_packets
            break;
          end
        end

      case 'live'
        if exist('audiorecorder', 'file') ~= 2
          error('cli_listen:audio', 'audiorecorder bulunamadi (stream/live).');
        end
        rec = audiorecorder(cfg.fs, 16, 1);
        started = tic;
        read_n  = 0;
        ring    = zeros(0, 1);
        ring_cap = 2 * win;
        last_process = -inf;
        i = 0;
        last_y = [];
        try
          record(rec);   % non-blocking: stop(rec) gelene kadar kaydet
          while true
            pause(min(max(opts.hop_sec, 0.05), 0.25));
            data = double(getaudiodata(rec));
            data = data(:);
            last_y = data;
            if numel(data) > read_n
              new = data(read_n+1:end);
              read_n = numel(data);
              ring = [ring; new]; %#ok<AGROW>
              if numel(ring) > ring_cap
                ring = ring(end-ring_cap+1:end);
              end
            end

            elapsed = toc(started);
            if numel(ring) >= win && (elapsed - last_process) >= opts.hop_sec
              last_process = elapsed;
              i = i + 1;
              meta = struct('source', 'microphone', ...
                            'input_sample_rate_hz', cfg.fs, ...
                            'resampled', false, ...
                            'duration_sec', numel(ring) / cfg.fs);
              [emit, t, last_report, last_info, seen_seq] = ...
                  process_stream_window(ring(end-win+1:end), cfg, opts, ...
                                        'live', meta, i, win, hop, ...
                                        seen_seq, elapsed);
              if emit
                line = jsonencode(t);
                emit_json_line(line, opts.jsonl_out, fid);
                lines{end+1} = line; %#ok<AGROW>
                telemetry = append_telemetry(telemetry, t);
              end
            end

            if opts.max_packets > 0 && numel(seen_seq) >= opts.max_packets
              break;
            end
            if opts.duration > 0 && elapsed >= opts.duration
              break;
            end
          end
          stop(rec);
        catch err
          try
            stop(rec);
          catch
          end
          rethrow(err);
        end

        if ~isempty(opts.wav_out) && ~isempty(last_y)
          out_dir = fileparts(opts.wav_out);
          if ~isempty(out_dir) && ~exist(out_dir, 'dir')
            mkdir(out_dir);
          end
          audiowrite(opts.wav_out, last_y, cfg.fs);
        end

      otherwise
        error('cli_listen:mode', 'Stream modu file veya live olmali.');
    end

    if ~isempty(opts.report_out) && ~isempty(last_report)
      write_json_file(opts.report_out, jsonencode(last_report));
    end
  catch err
    close_jsonl(fid);
    rethrow(err);
  end
  close_jsonl(fid);

  if isempty(lines)
    json_text = '';
  else
    json_text = strjoin(lines, sprintf('\n'));
  end
end

function ends = stream_window_ends(n, win, hop)
% Dosya akisinda pencere bitis orneklerini uretir (son kuyruk dahil).
  if n <= win
    ends = n;
    return;
  end
  ends = win:hop:n;
  if isempty(ends) || ends(end) ~= n
    ends(end+1) = n;
  end
end


function [emit, t, report, info, seen_seq] = process_stream_window( ...
    y, cfg, opts, source_mode, meta, window_index, win, hop, seen_seq, elapsed)
% Tek kayan pencereyi alici hattindan gecirir; benzersiz kabulu emit eder.
  emit   = false;
  t      = [];
  report = [];
  info   = [];
  if isempty(y)
    return;
  end

  [sym, info] = dsp_frontend(y, cfg);
  [report, ~] = dfa_engine(sym, cfg, info);

  if ~report.accepted || ~isfinite(report.sequence_number)
    return;
  end
  seq = double(report.sequence_number);
  if any(seen_seq == seq)
    return;
  end
  seen_seq(end+1) = seq;

  t = build_telemetry(cfg, opts, 'stream', meta, report, info);
  t.mode      = 'stream';
  t.streaming = struct('enabled', true, ...
                       'source_mode', source_mode, ...
                       'window_index', window_index, ...
                       'window_sec', win / cfg.fs, ...
                       'hop_sec', hop / cfg.fs, ...
                       'emitted_index', numel(seen_seq), ...
                       'elapsed_sec', elapsed, ...
                       'unique_sequences', numel(seen_seq));
  emit = true;
end

function telemetry = append_telemetry(telemetry, t)
  if isempty(telemetry)
    telemetry = t;
  else
    telemetry(end+1) = t; %#ok<AGROW>
  end
end

function fid = open_jsonl(path)
  fid = -1;
  if isempty(path)
    return;
  end
  out_dir = fileparts(path);
  if ~isempty(out_dir) && ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end
  fid = fopen(path, 'w');
  if fid < 0
    error('cli_listen:io', 'JSONL dosyasi yazilamadi: %s', path);
  end
end

function close_jsonl(fid)
  if ~isempty(fid) && fid >= 0
    fclose(fid);
  end
end

function emit_json_line(line, path, fid)
% stdout + opsiyonel JSONL dosyasina tek satir yazar ve flush eder.
  fprintf('%s\n', line);
  fflush(stdout);
  if ~isempty(path) && ~isempty(fid) && fid >= 0
    fprintf(fid, '%s\n', line);
    fflush(fid);
  end
end

function emit_jsonl(line, path, truncate)
% Hata yolunda da JSONL dosyasina satir ekler (varsayilan append).
  fprintf('%s\n', line);
  fflush(stdout);
  if isempty(path)
    return;
  end
  out_dir = fileparts(path);
  if ~isempty(out_dir) && ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end
  if truncate
    fid = fopen(path, 'w');
  else
    fid = fopen(path, 'a');
  end
  if fid >= 0
    fprintf(fid, '%s\n', line);
    fclose(fid);
  end
end

function write_json_file(path, txt)
  out_dir = fileparts(path);
  if ~isempty(out_dir) && ~exist(out_dir, 'dir')
    mkdir(out_dir);
  end
  fid = fopen(path, 'w');
  if fid >= 0
    fprintf(fid, '%s\n', txt);
    fclose(fid);
  end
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
  t.sequence_number       = field_or(report, 'sequence_number', NaN);
  t.sequence_hex          = field_or(report, 'sequence_hex', '');
  t.auth_ok               = logical(field_or(report, 'auth_ok', false));
  t.mac_match             = logical(field_or(report, 'mac_match', false));
  t.mac_tag_rx            = field_or(report, 'mac_tag_rx', '');
  t.mac_tag_computed      = field_or(report, 'mac_tag_computed', '');
  t.replay                = replay_telemetry(field_or(report, 'replay', struct()));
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

function r = replay_telemetry(src)
% Anti-replay telemetrisini sabit semali hale getirir.
  r = struct('checked', false, 'detected', false, ...
             'last_accepted_seq', NaN, 'window', 0, ...
             'delta', NaN, 'reason', '');
  if ~isstruct(src)
    return;
  end
  r.checked           = logical(field_or(src, 'checked', false));
  r.detected          = logical(field_or(src, 'detected', false));
  r.last_accepted_seq = field_or(src, 'last_accepted_seq', NaN);
  r.window            = field_or(src, 'window', 0);
  r.delta             = field_or(src, 'delta', NaN);
  r.reason            = field_or(src, 'reason', '');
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
  t.sequence_number       = NaN;
  t.sequence_hex          = '';
  t.auth_ok               = false;
  t.mac_match             = false;
  t.mac_tag_rx            = '';
  t.mac_tag_computed      = '';
  t.replay                = replay_telemetry(struct());
  t.stream                = logical(opts.stream);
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
                'duration', [], 'duration_set', false, ...
                'json_out', '', 'wav_out', '', 'report_out', '', ...
                'fail_on_error', false, 'stream', false, ...
                'window_sec', [], 'hop_sec', [], 'max_packets', [], ...
                'jsonl_out', '');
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
      case 'duration',      opts.duration = double(val); opts.duration_set = true;
      case 'json_out',      opts.json_out = char(val);
      case 'wav_out',       opts.wav_out = char(val);
      case 'report_out',    opts.report_out = char(val);
      case 'fail_on_error', opts.fail_on_error = logical(val);
      case 'stream',        opts.stream = logical(val);
      case 'window_sec',    opts.window_sec = double(val);
      case 'hop_sec',       opts.hop_sec = double(val);
      case 'max_packets',   opts.max_packets = double(val);
      case 'jsonl_out',     opts.jsonl_out = char(val);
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



