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

  % ---------------------------------------------------------------------
  % Faz 1 + Faz 2: payload cerceve modu (gomulu CRC-8 + preamble sync)
  %   Preamble burst dizisi aranir (kayan pencere); kilit alinirsa START
  %   hemen ardindan hizalanir. q_accept oncesinde payload sembolleri
  %   tamponlanir, alicida CRC-8 yeniden hesaplanir ve karsilastirilir.
  % ---------------------------------------------------------------------
  if is_frame_mode(cfg)
    [report, trace] = frame_eval(symbols, cfg, info);
    json_txt = jsonencode(report);
    write_json(json_path, json_txt);
    return;
  end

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

% =======================================================================
% Faz 1: cerceve (payload + gomulu CRC-8) degerlendiricisi ve yardimcilar
% =======================================================================
function [report, trace] = frame_eval(symbols, cfg, info)
% FRAME_EVAL - Tonlu burst'lari ayirir, payload/CRC'yi cozer ve dogrular.
  fr    = cfg.frames;
  idle  = cfg.idle_symbol;
  names = cfg.dfa.state_names;
  L     = numel(symbols);

  if isempty(symbols)
    symbols = '';
    L = 0;
  end

  if isfield(info, 'frame_times') && numel(info.frame_times) == L
    have_times = true;
    tvec = info.frame_times(:)';
  else
    have_times = false;
    tvec = 1:L;
  end

  % 1) Tonlu burst segmentasyonu + (Faz 2) preamble senkronizasyonu
  %    detect_preamble, burst segmentasyonunu da dondurur; boylece arama ve
  %    ayristirma ayni burst eksenini paylasir.
  sync_info = struct('enabled', false);
  if isfield(fr, 'sync') && isstruct(fr.sync) && ...
     field_default(fr.sync, 'enabled', false)
    sync_info = detect_preamble(symbols, cfg);
    bursts    = sync_info.bursts;
    bstart    = sync_info.bstart;
    bend      = sync_info.bend;
  else
    [bursts, bstart, bend] = burst_segment(symbols, idle, cfg);
  end

  % Raporlama icin preamble dizisi (cfg'de tanimliysa; yoksa bos).
  if isfield(fr, 'preamble_pattern') && ~isempty(fr.preamble_pattern)
    preamble_pattern = upper(char(fr.preamble_pattern));
  else
    preamble_pattern = '';
  end

  P         = fr.payload_bytes * (8 / fr.bits_per_symbol);
  C         = fr.crc_symbols;
  start_sym = fr.start_symbol;
  end_sym   = fr.end_symbol;
  data_syms = fr.data_symbols;

  alarms        = {};
  structural_ok = false;
  integrity_ok  = false;
  crc_match     = false;
  payload_bytes = [];
  received_crc  = NaN;
  computed_crc  = NaN;

  % START konumu: preamble kilidi varsa hemen ardindaki START'ta; kilit yoksa
  % geriye donuk uyum icin ilk START sembolunde.
  s_idx = [];
  if sync_info.enabled && sync_info.found
    if sync_info.start_aligned
      s_idx = sync_info.start_burst_index;
    else
      after = sync_info.preamble_end + 1;
      if after <= numel(bursts)
        rel = find(bursts(after:end) == start_sym, 1, 'first');
        if ~isempty(rel)
          s_idx = after + rel - 1;
        end
      end
    end
  else
    if sync_info.enabled && sync_info.require
      % Preamble zorunlu: kilitsiz pakette ilk START'a dusme yapma.
      s_idx = [];
    else
      s_idx = find(bursts == start_sym, 1, 'first');
    end
  end
  need  = 1 + P + C + 1;   % START + payload + CRC + END

  if isempty(bursts)
    status      = 'IDLE';
    reason      = 'no tonal bursts detected (silence or noise only)';
    final_state = cfg.dfa.initial_state;
  elseif sync_info.enabled && sync_info.require && ~sync_info.found
    status      = 'REJECT';
    reason      = sprintf('preamble %s required but not found', ...
                          preamble_pattern);
    alarms{end+1} = sprintf( ...
        'frame_format_error: missing preamble %s', preamble_pattern);
    final_state = cfg.dfa.initial_state;
  elseif isempty(s_idx)
    status      = 'REJECT';
    reason      = sprintf('no START symbol (%c) among %d burst(s)', ...
                          start_sym, numel(bursts));
    alarms{end+1} = sprintf('frame_format_error: missing START symbol %c', start_sym);
    final_state = cfg.dfa.initial_state;
  else
    avail = numel(bursts) - s_idx + 1;
    if avail < need
      status = 'REJECT';
      reason = sprintf('incomplete frame: %d symbol(s) after START, need %d', ...
                       avail, need);
      alarms{end+1} = sprintf( ...
          'frame_format_error: incomplete frame (%d/%d after START)', avail, need);
      final_state = 2;   % q_start
    else
      payload_syms = bursts(s_idx+1 : s_idx+P);
      crc_syms     = bursts(s_idx+1+P : s_idx+P+C);
      end_rx       = bursts(s_idx + need - 1);

      if ~all(ismember(payload_syms, data_syms))
        alarms{end+1} = 'frame_format_error: non-data symbol inside payload';
      elseif ~all(ismember(crc_syms, data_syms))
        alarms{end+1} = 'frame_format_error: non-data symbol inside CRC field';
      elseif end_rx ~= end_sym
        alarms{end+1} = sprintf( ...
            'frame_format_error: expected END %c, got %c', end_sym, end_rx);
      else
        structural_ok = true;
      end

      if structural_ok
        payload_bytes = nibbles_to_bytes(payload_syms, data_syms);
        received_crc  = nibbles_to_byte(crc_syms, data_syms);
        computed_crc  = crc8(payload_bytes);
        crc_match     = (received_crc == computed_crc);
        if ~crc_match
          alarms{end+1} = sprintf( ...
              'integrity_error: CRC-8 mismatch (sent 0x%02X, computed 0x%02X)', ...
              received_crc, computed_crc);
        end
      end

      trailing = numel(bursts) - (s_idx + need - 1);
      if trailing > 0
        alarms{end+1} = sprintf( ...
            'frame_format_warning: %d trailing burst(s) after END', trailing);
      end

      if structural_ok && crc_match
        status      = 'ACCEPT';
        reason      = sprintf('valid frame: %d-byte payload, CRC-8 OK', ...
                              numel(payload_bytes));
        final_state = cfg.dfa.accept_state;
      elseif structural_ok
        status      = 'REJECT';
        reason      = 'CRC-8 integrity check failed (payload corrupted in transit)';
        final_state = 2;
      else
        status      = 'REJECT';
        reason      = 'frame format error (structure/payload symbols invalid)';
        final_state = 2;
      end
      integrity_ok = structural_ok && crc_match;
    end
  end

  accepted = strcmp(status, 'ACCEPT');

  % Kanal varligi / IDS
  if isfield(info, 'detection') && isfield(info.detection, 'channel_present')
    channel_present = logical(info.detection.channel_present);
  else
    channel_present = ~isempty(bursts);
  end

  has_integrity = any(strncmp(alarms, 'integrity_error', 15));
  has_format    = any(strncmp(alarms, 'frame_format_error', 18));

  if ~channel_present && isempty(bursts)
    threat_level = 'clear';
  elseif accepted && isempty(alarms)
    threat_level = 'authorized';
  elseif has_integrity && ~has_format
    threat_level = 'tampered';
  elseif has_format || ~isempty(alarms)
    threat_level = 'unauthorized';
  else
    threat_level = 'suspicious';
  end



  % 2) Cerceve basina DFA durum izi
  burst_state = ones(1, numel(bursts));
  if ~isempty(s_idx)
    burst_state(s_idx) = 2;
    for k = 1:P
      if (s_idx + k) <= numel(bursts)
        burst_state(s_idx + k) = 2 + k;
      end
    end
    for k = 1:C
      if (s_idx + P + k) <= numel(bursts)
        burst_state(s_idx + P + k) = 2 + P + k;
      end
    end
    lastpos = s_idx + P + C + 1;
    if lastpos <= numel(bursts)
      burst_state(lastpos) = cfg.dfa.accept_state;
    end
    if lastpos < numel(bursts)
      burst_state(lastpos+1:end) = cfg.dfa.accept_state;
    end
  end

  states = nan(1, L);
  for b = 1:numel(bursts)
    states(bstart(b):bend(b)) = burst_state(b);
  end
  last = cfg.dfa.initial_state;
  for i = 1:L
    if isnan(states(i))
      states(i) = last;
    else
      last = states(i);
    end
  end
  if L == 0
    states = [];
  end

  actions = repmat({'idle'}, 1, L);
  for b = 1:numel(bursts)
    actions{bstart(b)} = 'transition';
    if burst_state(b) == cfg.dfa.accept_state
      if accepted
        actions{bstart(b)} = 'accept';
      else
        actions{bstart(b)} = 'reset';
      end
    end
  end
  % Preamble burst'larini senkronizasyon olarak isaretle (gorsellestirme).
  if sync_info.enabled && sync_info.found
    for b = sync_info.match_burst : sync_info.preamble_end
      actions{bstart(b)} = 'sync';
    end
  end

  % 3) Gecis listesi (gorsellestirme icin)
  transitions = struct('frame', {}, 'time', {}, 'symbol', {}, ...
                       'from_state', {}, 'from_name', {}, ...
                       'to_state', {}, 'to_name', {}, 'action', {});
  for b = 1:numel(bursts)
    fb = bstart(b);
    to_state = burst_state(b);
    if b == 1
      from_state = cfg.dfa.initial_state;
    else
      from_state = burst_state(b-1);
    end
    action = 'transition';
    if to_state == cfg.dfa.accept_state
      if accepted
        action = 'accept';
      else
        action = 'reset';
      end
    end
    transitions(end+1) = struct( ...
        'frame', fb, 'time', tvec(max(fb,1)), 'symbol', bursts(b), ...
        'from_state', from_state, 'from_name', names{from_state}, ...
        'to_state', to_state, 'to_name', names{to_state}, ...
        'action', action);
  end

  % 4) Rapor
  ids = struct();
  ids.channel_present = channel_present;
  ids.protocol_status = status;
  ids.threat_level    = threat_level;
  ids.alarm_count     = numel(alarms);
  ids.crc8_match      = crc_match;
  ids.integrity_ok    = integrity_ok;

  dfa_info = struct();
  dfa_info.mode          = 'frame';
  dfa_info.alphabet      = cfg.dfa.alphabet;
  dfa_info.state_names   = names;
  dfa_info.delta         = [];
  dfa_info.initial_state = cfg.dfa.initial_state;
  dfa_info.accept_state  = cfg.dfa.accept_state;
  dfa_info.terminal      = true;

  % Faz 2: senkronizasyon telemetrisi (preamble kilidi ve START hizasi)
  sync_report = struct('enabled', logical(sync_info.enabled));
  if sync_info.enabled
    sync_report.pattern        = sync_info.pattern;
    sync_report.require        = logical(sync_info.require);
    sync_report.found          = logical(sync_info.found);
    sync_report.locked         = logical(sync_info.locked);
    sync_report.start_aligned  = logical(sync_info.start_aligned);
    sync_report.match_burst    = sync_info.match_burst;
    sync_report.lock_frame     = sync_info.lock_frame;
    sync_report.start_frame    = sync_info.start_frame;
    sync_report.matched_frames = sync_info.matched_frames;
    if sync_info.found && have_times
      sync_report.lock_time = tvec(max(sync_info.lock_frame, 1));
      if ~isempty(sync_info.start_frame)
        sync_report.start_time = tvec(max(sync_info.start_frame, 1));
      end
    end
  end

  report = struct();
  report.protocol       = 'ACOUSTIC-DFA-FRAME/1.1';
  if isfield(cfg, 'version')
    report.engine_version = cfg.version;
  end
  report.timestamp      = datestr(now, 'yyyy-mm-ddTHH:MM:SS');
  report.frame_mode     = true;
  report.status         = status;
  report.accepted       = logical(accepted);
  report.integrity_ok   = logical(integrity_ok);
  report.structural_ok  = logical(structural_ok);
  report.final_state    = names{final_state};
  report.final_state_id = final_state;
  if ~isempty(preamble_pattern)
    report.expected_sequence = sprintf('%s+%c+PAYLOAD(%d)+CRC(%d)+%c', ...
        preamble_pattern, start_sym, P, C, end_sym);
  else
    report.expected_sequence = sprintf('%c+PAYLOAD(%d)+CRC(%d)+%c', ...
        start_sym, P, C, end_sym);
  end
  report.observed_sequence = bursts;
  report.burst_count       = numel(bursts);
  report.frame_symbols     = symbols;
  report.frame_count       = L;
  report.tonal_symbol_count = sum(symbols ~= idle);
  report.payload_bytes     = payload_bytes;
  report.payload_hex       = bytes_to_hex(payload_bytes);
  report.received_crc8     = received_crc;
  report.computed_crc8     = computed_crc;
  report.crc8_match        = logical(crc_match);
  report.frame             = struct('layout', frame_layout(fr, P, C), ...
                                    'start_symbol', start_sym, ...
                                    'end_symbol', end_sym, ...
                                    'preamble_pattern', preamble_pattern, ...
                                    'n_payload_symbols', P, ...
                                    'n_crc_symbols', C, ...
                                    'payload_bytes', fr.payload_bytes);
  report.alarm_count       = numel(alarms);
  report.alarms            = alarms;
  report.decision_reason   = reason;
  report.ids               = ids;
  report.sync              = sync_report;
  report.dfa_info          = dfa_info;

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
    report.tonal_snr_db_mean = ...
        mean(info.tonal_snr_db(isfinite(info.tonal_snr_db)));
  end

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
  trace.debounced_sequence = bursts;
  trace.raw_sequence       = symbols;
end

function value = field_default(s, name, default)
% FIELD_DEFAULT - Eksik/bos alanlarda guvenli varsayilan okuma.
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end

function bytes = nibbles_to_bytes(syms, data_syms)
% NIBBLES_TO_BYTES - Veri sembollerini (ciftler halinde) baytlara cevirir.
  v = syms_to_values(syms, data_syms);
  if mod(numel(v), 2) ~= 0
    error('dfa_engine:frame', 'Payload nibble sayisi cift olmali.');
  end
  bytes = v(1:2:end) * 16 + v(2:2:end);
  bytes = bytes(:)';
end

function byte = nibbles_to_byte(syms, data_syms)
% NIBBLES_TO_BYTE - CRC alanindaki sembolleri tek bayta cevirir.
  v = syms_to_values(syms, data_syms);
  byte = 0;
  for k = 1:numel(v)
    byte = byte * 16 + v(k);
  end
end

function v = syms_to_values(syms, data_syms)
% Veri sembolu karakterlerini 0..15 sayisal degerlere cevirir.
  v = zeros(1, numel(syms));
  for k = 1:numel(syms)
    idx = find(data_syms == syms(k), 1);
    if isempty(idx)
      error('dfa_engine:frame', 'Veri alfabesinde olmayan sembol: %c', syms(k));
    end
    v(k) = idx - 1;
  end
end

function hex = bytes_to_hex(bytes)
% BYTES_TO_HEX - Bayt vektorunu 'DEADBEEF' bicimli buyuk harf hex metne cevirir.
  if isempty(bytes)
    hex = '';
    return;
  end
  bytes = mod(round(double(bytes(:)')), 256);
  hex = '';
  for k = 1:numel(bytes)
    hex = [hex, sprintf('%02X', bytes(k))]; %#ok<AGROW>
  end
end

function s = frame_layout(fr, P, C)
% FRAME_LAYOUT - Insan-okur cerceve tanimi (preamble varsa dahil edilir).
  if isfield(fr, 'preamble_pattern') && ~isempty(fr.preamble_pattern)
    s = sprintf('[%s] + [%c] + PAYLOAD(%d sembol) + CRC8(%d sembol) + [%c]', ...
                upper(char(fr.preamble_pattern)), fr.start_symbol, P, C, ...
                fr.end_symbol);
  else
    s = sprintf('[%c] + PAYLOAD(%d sembol) + CRC8(%d sembol) + [%c]', ...
                fr.start_symbol, P, C, fr.end_symbol);
  end
end

function write_json(json_path, json_txt)
% WRITE_JSON - Opsiyonel JSON rapor dosyasini yazar.
  if isempty(json_path)
    return;
  end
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


