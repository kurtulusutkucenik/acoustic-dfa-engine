function [report, trace, json_txt] = dfa_engine(symbols, cfg, info, json_path)
% DFA_ENGINE - Deterministik sonlu otomata cekirdegi ve JSON raporlayici.
%
%   [report, trace, json_txt] = dfa_engine(symbols, cfg)
%   [report, trace, json_txt] = dfa_engine(symbols, cfg, info, json_path)
%
%   symbols   : dsp_frontend ciktisi (her cerceve icin bir karakter)
%   cfg       : config() ciktisi (cfg.dfa.* kullanilir)
%   info      : opsiyonel dsp_frontend info yapisi (zaman ekseni/IDS ozeti)
%   json_path : opsiyonel JSON cikis dosyasi ('' ise yalnizca dondurulur)
%
%   Davranis:
%     * q0'dan baslar; delta(q, sigma) gecersizse (0) q0'a doner ve alarm
%       uretir.
%     * Idle sembolu (N) her durumda self-loop'tur, durumu degistirmez.
%     * Ardışık ayni semboller debounce edilir (cerceve tekrarlari).
%     * Yalnizca S -> A -> B -> E dizisi q_accept durumuna ulasir.
%     * q_accept terminaldir; sonrasinda gelen farkli sembol ihlal sayilir.
%     * CRC-8/ATM parmak izi ve IDS tehdit sinifi rapora eklenir.
%
%   report    : JSON'a yazilan durum/alarm ozeti (struct)
%   trace     : zaman ekseninde durum izi (gorsellestirme icin)
%   json_txt  : jsonencode(report) metni

  if nargin < 2
    error('dfa_engine:args', 'dfa_engine(symbols, cfg) gerekli.');
  end
  if nargin < 3 || isempty(info)
    info = struct();
  end
  if nargin < 4
    json_path = '';
  end

  if isempty(symbols)
    symbols = '';
  end
  symbols = upper(char(symbols));

  alphabet    = cfg.dfa.alphabet;
  idle        = cfg.idle_symbol;
  seq         = cfg.protocol.sequence;
  names       = cfg.dfa.state_names;
  nstates     = numel(names);
  state       = cfg.dfa.initial_state;
  reset_state = cfg.dfa.reset_state;
  L           = numel(symbols);

  if isfield(info, 'frame_times') && numel(info.frame_times) == L
    have_times = true;
    tvec = info.frame_times(:)';
  else
    have_times = false;
    tvec = 1:L;
  end

  states   = zeros(1, L);
  actions  = cell(1, L);
  alarms   = {};
  observed = '';
  prev     = '';

  transitions = struct('frame', {}, 'time', {}, 'symbol', {}, ...
                       'from_state', {}, 'from_name', {}, ...
                       'to_state', {}, 'to_name', {}, 'action', {});

  % ---------------------------------------------------------------------
  % Cerceve cerceve DFA islemi
  % ---------------------------------------------------------------------
  for i = 1:L
    s = symbols(i);

    % 1) Sessizlik: hicbir sey yapma (self-loop)
    if s == idle
      states(i)  = state;
      actions{i} = 'idle';
      continue;
    end

    % 2) Debouncing: ayni tonun ardisik cerceveleri tek sembol sayilir.
    if cfg.dfa.debounce && ~isempty(prev) && s == prev
      states(i)  = state;
      actions{i} = 'debounced';
      continue;
    end
    prev = s;
    observed(end+1) = s; %#ok<AGROW>

    % 3) Delta gecisi: gecersiz sembolde sifir doner
    col = find(alphabet == s, 1);
    if isempty(col)
      nxt = 0;
    else
      nxt = cfg.dfa.delta(state, col);
    end

    from = state;
    if nxt == 0
      state      = reset_state;
      action     = 'reset';
      actions{i} = action;

      if have_times
        alarms{end+1} = sprintf( ...
          'frame %d (t=%.3fs): illegal symbol %c in %s -> reset to %s', ...
          i, tvec(i), s, names{from}, names{state}); %#ok<AGROW>
      else
        alarms{end+1} = sprintf( ...
          'frame %d: illegal symbol %c in %s -> reset to %s', ...
          i, s, names{from}, names{state}); %#ok<AGROW>
      end
    else
      state = nxt;
      if state == cfg.dfa.accept_state
        action = 'accept';
      else
        action = 'transition';
      end
      actions{i} = action;
    end

    states(i) = state;
    transitions(end+1) = struct( ...
      'frame', i, 'time', tvec(i), 'symbol', s, ...
      'from_state', from, 'from_name', names{from}, ...
      'to_state', state, 'to_name', names{state}, ...
      'action', action);
  end

  accepted = (state == cfg.dfa.accept_state);
  expected_crc = crc8(seq);
  observed_crc = crc8(observed);
  crc_match    = ~isempty(observed) && (observed_crc == expected_crc);

  % ---------------------------------------------------------------------
  % Karar / rapor
  % ---------------------------------------------------------------------
  if isempty(observed)
    status = 'IDLE';
    reason = 'no tonal symbols detected (silence or noise only)';
  elseif accepted
    status = 'ACCEPT';
    if isempty(alarms)
      reason = sprintf('valid protocol %s completed', seq);
    else
      reason = sprintf('valid protocol %s completed after %d reset(s)', ...
                       seq, numel(alarms));
    end
  else
    status = 'REJECT';
    if ~isempty(alarms)
      reason = sprintf( ...
        'protocol violation: %d illegal transition(s); final state %s', ...
        numel(alarms), names{state});
    else
      reason = sprintf( ...
        'incomplete sequence: final state %s (expected %s)', ...
        names{state}, seq);
    end
  end

  % IDS siniflandirmasi: kanal var mi, protokol yetkili mi?
  if isfield(info, 'detection') && isfield(info.detection, 'channel_present')
    channel_present = logical(info.detection.channel_present);
  else
    channel_present = ~isempty(observed);
  end

  if ~channel_present
    threat_level = 'clear';
  elseif accepted && isempty(alarms)
    threat_level = 'authorized';
  elseif accepted
    threat_level = 'suspicious';   % tamamlandi ama ihlal/alarm gecmisi var
  elseif ~isempty(alarms)
    threat_level = 'unauthorized';
  else
    threat_level = 'suspicious';   % eksik/yarim protokol
  end

  ids = struct();
  ids.channel_present = channel_present;
  ids.protocol_status = status;
  ids.threat_level    = threat_level;
  ids.alarm_count     = numel(alarms);
  ids.crc8_match      = crc_match;

  trace = struct();
  trace.state_ids          = states;
  trace.state_names        = cell(1, L);
  for i = 1:L
    trace.state_names{i} = names{states(i)};
  end
  trace.actions            = actions;
  trace.symbols            = symbols;
  trace.times              = tvec;
  trace.have_times         = have_times;
  trace.transitions        = transitions;
  trace.debounced_sequence = observed;
  trace.raw_sequence       = symbols;

  dfa_info = struct();
  dfa_info.alphabet       = alphabet;
  dfa_info.state_names    = names;
  dfa_info.delta          = cfg.dfa.delta;
  dfa_info.initial_state  = cfg.dfa.initial_state;
  dfa_info.accept_state   = cfg.dfa.accept_state;
  dfa_info.terminal       = logical(cfg.dfa.terminal_accept);

  report = struct();
  report.protocol             = 'ACOUSTIC-DFA/1.1';
  if isfield(cfg, 'version')
    report.engine_version     = cfg.version;
  end
  report.timestamp            = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  report.status               = status;
  report.accepted             = logical(accepted);
  report.final_state          = names{state};
  report.final_state_id       = state;
  report.expected_sequence    = seq;
  report.observed_sequence    = observed;
  report.expected_crc8        = expected_crc;
  report.observed_crc8        = observed_crc;
  report.crc8_match           = crc_match;
  report.frame_symbols        = symbols;
  report.frame_count          = L;
  report.tonal_symbol_count   = sum(symbols ~= idle);
  report.unique_symbol_count  = numel(observed);
  report.debounce_enabled     = logical(cfg.dfa.debounce);
  report.alarm_count          = numel(alarms);
  report.alarms               = alarms;
  report.decision_reason      = reason;
  report.ids                  = ids;
  report.dfa_info             = dfa_info;

  if isfield(info, 'detection')
    report.detection = info.detection;
  end
  if isfield(info, 'profile')
    report.profile = info.profile;
  end
  if isfield(info, 'method')
    report.rx_method = info.method;
  end
  if isfield(info, 'source')
    report.source = info.source;
  end
  if isfield(info, 'channel')
    report.channel = info.channel;
  end
  if isfield(info, 'tonal_snr_db') && any(isfinite(info.tonal_snr_db))
    report.tonal_snr_db_mean = mean(info.tonal_snr_db(isfinite(info.tonal_snr_db)));
  end

  json_txt = jsonencode(report);

  % ---------------------------------------------------------------------
  % Opsiyonel JSON dosyasi
  % ---------------------------------------------------------------------
  if ~isempty(json_path)
    out_dir = fileparts(json_path);
    if ~isempty(out_dir) && ~exist(out_dir, 'dir')
      mkdir(out_dir);
    end
    fid = fopen(json_path, 'w');
    if fid < 0
      error('dfa_engine:io', 'JSON dosyasi yazilamadi: %s', json_path);
    end
    fprintf(fid, '%s\n', json_txt);
    fclose(fid);
  end
end

