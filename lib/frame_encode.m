function frame = frame_encode(payload, cfg, varargin)
% FRAME_ENCODE - Ham payload baytlarini kimlik dogrulamali MFSK cercevesine kodlar.
%
%   frame = frame_encode(payload, cfg)
%   frame = frame_encode(payload, cfg, 'seq_num', 7, 'psk_hex', '...')
%
%   payload : uint8/double bayt vektoru, ASCII metin veya '0xDEADBEEF'
%             seklinde hex metin. Alternatif olarak .bytes/.hex ve
%             istege bagli .seq_num/.psk_hex alanli bir struct verilebilir.
%   cfg     : config(..., 'frame') ciktisi (cfg.frames.* kullanilir).
%
%   Cerceve formati (v1.6.0):
%       [PREAMBLE (P Q P)] + [START] + [SEQ_NUM (2 sembol)]
%                         + [PAYLOAD (2N sembol)] + [MAC_TAG (2M sembol)]
%                         + [CRC8 (2 sembol)] + [END]
%
%   SEQ_NUM (1 bayt) ve payload nibble'lara ayrilir. MAC_TAG,
%   HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD) ozetinin ilk cfg.frames.mac_bytes
%   baytidir. CRC-8/ATM ise SEQ_NUM || PAYLOAD || MAC_TAG uzerinden
%   hesaplanir; boylece hem tasima butunlugu hem de kimlik dogrulama
%   etiketi korunur.
%
%   Opsiyonel isim-deger override'lari:
%     'seq_num'  : 0..255 TX sira numarasi (cfg.frames.seq_num)
%     'psk_hex'  : paylasilan gizli anahtar (cfg.frames.psk_hex)
%     'mac_bytes': kirpilan MAC uzunlugu (cfg.frames.mac_bytes)
%
%   Donen struct alanlari:
%     .bytes, .nibbles, .sequence_number, .sequence_symbols
%     .mac_tag, .mac_tag_hex, .mac_full, .mac_symbols
%     .crc8, .crc_nibbles, .crc_symbols
%     .start_symbol, .end_symbol, .payload_symbols
%     .symbol_string    : cerceve cekirdegi (preamble'siz)
%     .preamble_string  : preamble dizisi ( or. 'PQP')
%     .tx_symbol_string : [preamble] + cerceve cekirdegi (iletim dizisi)
%     .layout           : insan-okur cerceve tanimi
%
%   Ornek:
%       cfg = config('audible', '', 'frame');
%       f = frame_encode(uint8([0xDE 0xAD 0xBE 0xEF]), cfg, 'seq_num', 7);
%       disp(f.symbol_string);   % S + SEQ + 8 payload + 4 MAC + 2 CRC + Z

  if nargin < 2
    error('frame_encode:args', 'frame_encode(payload, cfg) gerekli.');
  end
  if ~is_frame_mode(cfg)
    error('frame_encode:mode', ...
          'frame_encode icin cfg.frames.enabled=true olmali (config(...,''frame'')).');
  end

  fr    = frame_config(cfg);
  opts  = parse_frame_options(payload, fr, varargin{:});
  bytes = payload_to_bytes(payload);
  bytes = bytes(:);
  N     = numel(bytes);
  seq_num   = opts.seq_num;
  psk_hex   = opts.psk_hex;
  mac_bytes = opts.mac_bytes;

  if isfield(fr, 'payload_bytes') && ~isempty(fr.payload_bytes) && ...
     N ~= fr.payload_bytes
    error('frame_encode:length', ...
          'payload %d bayt; cfg.frames.payload_bytes=%d bekleniyor.', ...
          N, fr.payload_bytes);
  end

  data_symbols = fr.data_symbols;

  % SEQ_NUM ve payload -> nibble sembolleri.
  seq_nibbles = bytes_to_nibbles(uint8(seq_num));
  seq_symbols = data_symbols(seq_nibbles + 1);

  nibbles = bytes_to_nibbles(bytes);
  payload_symbols = data_symbols(nibbles + 1);

  % MAC_TAG = HMAC-SHA256(PSK, SEQ_NUM || PAYLOAD)[1:mac_bytes]
  [mac_tag, mac_full] = auth_tag(seq_num, bytes, psk_hex, mac_bytes);
  mac_nibbles = bytes_to_nibbles(mac_tag);
  mac_symbols = data_symbols(mac_nibbles + 1);

  % CRC-8, cercevenin kimlik dogrulamali govdesi uzerinden hesaplanir.
  authenticated_bytes = [uint8(seq_num), bytes(:)', mac_tag(:)'];
  crc_val     = crc8(authenticated_bytes);
  crc_nibbles = [floor(crc_val / 16), mod(crc_val, 16)];
  crc_symbols = data_symbols(crc_nibbles + 1);

  % Cerceve cekirdegi (preamble'siz): geriye donuk uyum icin korunur.
  symbol_string = [fr.start_symbol, seq_symbols, payload_symbols, ...
                   mac_symbols, crc_symbols, fr.end_symbol];

  % Faz 2: iletim dizisine Barker-benzeri preamble'i basa ekle.
  if isfield(fr, 'preamble_pattern') && ~isempty(fr.preamble_pattern)
    preamble_string = upper(char(fr.preamble_pattern));
  else
    preamble_string = '';
  end
  tx_symbol_string = [preamble_string, symbol_string];

  frame = struct();
  frame.bytes              = bytes;
  frame.nibbles            = nibbles;
  frame.sequence_number    = uint8(seq_num);
  frame.sequence_nibbles   = seq_nibbles(:);
  frame.sequence_symbols   = seq_symbols;
  frame.mac_tag            = mac_tag(:)';
  frame.mac_tag_hex        = bytes_to_hex(mac_tag);
  frame.mac_full           = mac_full;
  frame.mac_nibbles        = mac_nibbles(:);
  frame.mac_symbols        = mac_symbols;
  frame.authenticated_bytes= authenticated_bytes;
  frame.crc8               = crc_val;
  frame.crc_nibbles        = crc_nibbles(:);
  frame.start_symbol       = fr.start_symbol;
  frame.end_symbol         = fr.end_symbol;
  frame.data_symbols       = data_symbols;
  frame.payload_symbols    = payload_symbols;
  frame.crc_symbols        = crc_symbols;
  frame.symbol_string      = symbol_string;       % preamble'siz cekirdek
  frame.preamble_string    = preamble_string;
  frame.tx_symbol_string   = tx_symbol_string;    % [preamble] + cekirdek
  frame.payload_bytes      = N;
  frame.n_sequence_syms    = numel(seq_symbols);
  frame.n_payload_syms     = 2 * N;
  frame.n_mac_syms         = numel(mac_symbols);
  frame.n_crc_syms         = numel(crc_symbols);
  frame.n_preamble_syms    = numel(preamble_string);

  if isempty(preamble_string)
    frame.layout = sprintf( ...
        '[%c] + SEQ(%d sembol) + PAYLOAD(%d sembol) + MAC(%d sembol) + CRC8(%d sembol) + [%c]', ...
        fr.start_symbol, numel(seq_symbols), 2 * N, numel(mac_symbols), ...
        numel(crc_symbols), fr.end_symbol);
  else
    frame.layout = sprintf( ...
        '[%s] + [%c] + SEQ(%d sembol) + PAYLOAD(%d sembol) + MAC(%d sembol) + CRC8(%d sembol) + [%c]', ...
        preamble_string, fr.start_symbol, numel(seq_symbols), 2 * N, ...
        numel(mac_symbols), numel(crc_symbols), fr.end_symbol);
  end
end

% =======================================================================
% Yerel yardimci fonksiyonlar
% =======================================================================
function opts = parse_frame_options(payload, fr, varargin)
% TX seq_num/psk/mac override'larini payload struct + cfg + varargin'dan cozer.
  opts = struct();
  opts.seq_num   = field_or(fr, 'seq_num', 0);
  opts.psk_hex   = field_or(fr, 'psk_hex', '');
  opts.mac_bytes = field_or(fr, 'mac_bytes', 2);

  if isstruct(payload)
    opts.seq_num = field_or(payload, 'seq_num', opts.seq_num);
    opts.psk_hex = field_or(payload, 'psk_hex', opts.psk_hex);
    opts.mac_bytes = field_or(payload, 'mac_bytes', opts.mac_bytes);
  end

  if mod(numel(varargin), 2) ~= 0
    error('frame_encode:args', 'Opsiyonlar isim-deger ciftleri olmali.');
  end
  for k = 1:2:numel(varargin)
    name = lower(char(varargin{k}));
    val  = varargin{k+1};
    switch name
      case 'seq_num',   opts.seq_num = double(val);
      case 'psk_hex',   opts.psk_hex = char(val);
      case 'mac_bytes', opts.mac_bytes = double(val);
      otherwise
        error('frame_encode:opt', 'Bilinmeyen secenek: %s', name);
    end
  end

  if ~isscalar(opts.seq_num) || ~isfinite(opts.seq_num) || ...
     opts.seq_num < 0 || opts.seq_num > 255 || opts.seq_num ~= floor(opts.seq_num)
    error('frame_encode:seq', 'seq_num 0..255 araliginda tam sayi olmali.');
  end
  if isempty(opts.psk_hex)
    error('frame_encode:psk', 'psk_hex bos olamaz.');
  end
  if ~isscalar(opts.mac_bytes) || opts.mac_bytes < 1 || opts.mac_bytes > 32 || ...
     opts.mac_bytes ~= floor(opts.mac_bytes)
    error('frame_encode:mac', 'mac_bytes 1..32 araliginda tam sayi olmali.');
  end
end

function v = field_or(s, name, default)
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    v = s.(name);
  else
    v = default;
  end
end

function nibbles = bytes_to_nibbles(bytes)
% Her bayti yuksek/dusuk 4-bit parcalara ayirir (satir vektor).
  bytes = uint8(bytes(:)');
  nibbles = zeros(1, 2 * numel(bytes));
  nibbles(1:2:end) = floor(double(bytes) / 16);
  nibbles(2:2:end) = mod(double(bytes), 16);
end

function hex = bytes_to_hex(bytes)
  hex = '';
  for k = 1:numel(bytes)
    hex = [hex, sprintf('%02X', double(bytes(k)))]; %#ok<AGROW>
  end
end
function bytes = payload_to_bytes(payload)
% Farkli payload tiplerini bayt vektorune cevirir.
  if isstruct(payload)
    if isfield(payload, 'bytes') && ~isempty(payload.bytes)
      bytes = mod(round(double(payload.bytes(:))), 256);
    elseif isfield(payload, 'hex') && ~isempty(payload.hex)
      bytes = hex_to_bytes(payload.hex);
    else
      error('frame_encode:payload', 'Struct payload .bytes veya .hex icermeli.');
    end
    return;
  end

  if isnumeric(payload)
    bytes = mod(round(double(payload(:))), 256);
    return;
  end

  if ischar(payload)
    s = payload;
    if numel(s) >= 2 && strcmpi(s(1:2), '0x')
      bytes = hex_to_bytes(s(3:end));
    else
      bytes = mod(double(s(:)), 256);   % ASCII metin -> bayt
    end
    return;
  end

  error('frame_encode:payload', 'Desteklenmeyen payload tipi: %s', class(payload));
end

function bytes = hex_to_bytes(s)
% 'DEADBEEF' metnini bayt vektorune cevirir.
  s = upper(s(~isspace(s)));
  if mod(numel(s), 2) ~= 0
    error('frame_encode:hex', 'Hex payload cift sayida karakter olmali.');
  end
  if ~all(ismember(s, '0123456789ABCDEF'))
    error('frame_encode:hex', 'Gecersiz hex karakteri.');
  end
  digits = '0123456789ABCDEF';
  v = zeros(1, numel(s));
  for i = 1:numel(s)
    v(i) = find(digits == s(i), 1) - 1;
  end
  bytes = (v(1:2:end) * 16 + v(2:2:end))';
end
