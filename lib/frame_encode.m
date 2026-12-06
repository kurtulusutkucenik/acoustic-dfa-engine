function frame = frame_encode(payload, cfg)
% FRAME_ENCODE - Ham payload baytlarini MFSK sembol cercevesine kodlar.
%
%   frame = frame_encode(payload, cfg)
%
%   payload : uint8/double bayt vektoru, ASCII metin veya '0xDEADBEEF'
%             seklinde hex metin. Alternatif olarak .bytes veya .hex
%             alanli bir struct verilebilir.
%   cfg     : config(..., 'frame') ciktisi (cfg.frames.* kullanilir).
%
%   Cerceve formati (Faz 1 + Faz 2):
%       [PREAMBLE (P Q P)] + [START] + [PAYLOAD (2N veri sembolu)]
%                         + [CRC8 (2 sembol)] + [END]
%
%   Her payload bayti iki adet 4-bit 'nibble'a (yuksek/dusuk) ayrilir ve
%   16-sembollu MFSK veri alfabesine eslenir. CRC-8/ATM, payload baytlari
%   uzerinden hesaplanir ve 2 sembol olarak cerceveye eklenir. Boylece CRC,
%   tasinan gercek veri yukunun butunluk dogrulamasidir (yalnizca gozlenen
%   dizinin parmak izi degil).
%
%   Faz 2'de cercevenin basina iki kontrol tonuyla (varsayilan 'P' ve 'Q')
%   kodlanan Barker-benzeri 'PQP' preamble dizisi eklenir. Alci bu diziyi
%   kayan pencere ile arayarak rastgele sessizlik sonrasinda paketi yakalar.
%
%   Donen struct alanlari:
%     .bytes, .nibbles, .crc8, .crc_nibbles
%     .start_symbol, .end_symbol
%     .payload_symbols, .crc_symbols
%     .symbol_string    : cerceve cekirdegi (preamble'siz)
%     .preamble_string  : preamble dizisi ( or. 'PQP')
%     .tx_symbol_string : [preamble] + cerceve cekirdegi (iletim dizisi)
%     .layout           : insan-okur cerceve tanimi
%
%   Ornek:
%       cfg = config('audible', '', 'frame');
%       f = frame_encode(uint8([0xDE 0xAD 0xBE 0xEF]), cfg);
%       disp(f.symbol_string);   % 'S' + 8 payload sembolu + 2 CRC + 'Z'

  if nargin < 2
    error('frame_encode:args', 'frame_encode(payload, cfg) gerekli.');
  end
  if ~is_frame_mode(cfg)
    error('frame_encode:mode', ...
          'frame_encode icin cfg.frames.enabled=true olmali (config(...,''frame'')).');
  end

  fr    = cfg.frames;
  bytes = payload_to_bytes(payload);
  bytes = bytes(:);
  N     = numel(bytes);

  if isfield(fr, 'payload_bytes') && ~isempty(fr.payload_bytes) && ...
     N ~= fr.payload_bytes
    error('frame_encode:length', ...
          'payload %d bayt; cfg.frames.payload_bytes=%d bekleniyor.', ...
          N, fr.payload_bytes);
  end

  data_symbols = fr.data_symbols;

  % Bayt -> iki adet 4-bit parca (yuksek, dusuk).
  nibbles = zeros(2 * N, 1);
  for i = 1:N
    nibbles(2 * i - 1) = floor(bytes(i) / 16);
    nibbles(2 * i)     = mod(bytes(i), 16);
  end
  payload_symbols = data_symbols(nibbles + 1);

  % CRC-8 payload baytlari uzerinden: 1 bayt -> 2 sembol.
  crc_val     = crc8(bytes);
  crc_nibbles = [floor(crc_val / 16), mod(crc_val, 16)];
  crc_symbols = data_symbols(crc_nibbles + 1);

  % Cerceve cekirdegi (preamble'siz): geriye donuk uyum icin korunur.
  symbol_string = [fr.start_symbol, payload_symbols, crc_symbols, fr.end_symbol];

  % Faz 2: iletim dizisine Barker-benzeri preamble'i basa ekle.
  if isfield(fr, 'preamble_pattern') && ~isempty(fr.preamble_pattern)
    preamble_string = upper(char(fr.preamble_pattern));
  else
    preamble_string = '';
  end
  tx_symbol_string = [preamble_string, symbol_string];

  frame = struct();
  frame.bytes           = bytes;
  frame.nibbles         = nibbles;
  frame.crc8            = crc_val;
  frame.crc_nibbles     = crc_nibbles(:);
  frame.start_symbol    = fr.start_symbol;
  frame.end_symbol      = fr.end_symbol;
  frame.data_symbols    = data_symbols;
  frame.payload_symbols = payload_symbols;
  frame.crc_symbols     = crc_symbols;
  frame.symbol_string   = symbol_string;       % preamble'siz cekirdek
  frame.preamble_string = preamble_string;
  frame.tx_symbol_string= tx_symbol_string;    % [preamble] + cekirdek
  frame.payload_bytes   = N;
  frame.n_payload_syms  = 2 * N;
  frame.n_crc_syms      = numel(crc_symbols);
  frame.n_preamble_syms = numel(preamble_string);

  if isempty(preamble_string)
    frame.layout = sprintf( ...
        '[%c] + PAYLOAD(%d sembol) + CRC8(%d sembol) + [%c]', ...
        fr.start_symbol, 2 * N, numel(crc_symbols), fr.end_symbol);
  else
    frame.layout = sprintf( ...
        '[%s] + [%c] + PAYLOAD(%d sembol) + CRC8(%d sembol) + [%c]', ...
        preamble_string, fr.start_symbol, 2 * N, numel(crc_symbols), ...
        fr.end_symbol);
  end
end

% =======================================================================
% Yerel yardimci fonksiyonlar
% =======================================================================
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
