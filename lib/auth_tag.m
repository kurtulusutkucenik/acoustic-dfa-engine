function [tag, full_mac, info] = auth_tag(seq_num, payload, psk_hex, tag_bytes)
% AUTH_TAG - SEQ_NUM || PAYLOAD uzerinden kirpilmis HMAC-SHA-256 uretir.
%
%   [tag, full_mac, info] = auth_tag(seq_num, payload, psk_hex)
%   [tag, full_mac, info] = auth_tag(seq_num, payload, psk_hex, tag_bytes)
%
%   seq_num   : 0..255 araliginda tek bayt sira numarasi
%   payload   : uint8/double bayt vektoru, char metin veya '0x...' hex
%   psk_hex   : paylasilan gizli anahtar (hex metin)
%   tag_bytes : kirpilan etiket uzunlugu (varsayilan 2)
%
%   tag       : 1 x tag_bytes uint8 MAC_TAG
%   full_mac  : 1 x 32 uint8 tam HMAC-SHA-256
%   info      : seq_num, tag_bytes, psk_bytes, message_bytes
%
%   Anahtar ve mesaj disinda hicbir alan kimlik dogrulamaya dahil edilmez:
%   MAC = HMAC-SHA256(PSK, uint8(SEQ_NUM) || PAYLOAD)[1:tag_bytes]

  if nargin < 3
    error('auth_tag:args', 'auth_tag(seq_num, payload, psk_hex) gerekli.');
  end
  if nargin < 4 || isempty(tag_bytes)
    tag_bytes = 2;
  end

  seq_num = double(seq_num);
  if ~isscalar(seq_num) || ~isfinite(seq_num) || seq_num < 0 || ...
     seq_num > 255 || seq_num ~= floor(seq_num)
    error('auth_tag:seq', 'seq_num 0..255 araliginda tam sayi olmali.');
  end
  if ~isscalar(tag_bytes) || tag_bytes < 1 || tag_bytes > 32 || ...
     tag_bytes ~= floor(tag_bytes)
    error('auth_tag:tag', 'tag_bytes 1..32 araliginda tam sayi olmali.');
  end

  psk = hex_to_bytes(psk_hex);
  if isempty(psk)
    error('auth_tag:psk', 'psk_hex bos olamaz.');
  end

  payload = payload_to_bytes(payload);
  message = [uint8(seq_num), payload(:)'];

  full_mac = hmac_sha256(psk, message);
  tag = full_mac(1:tag_bytes);

  info = struct();
  info.seq_num       = uint8(seq_num);
  info.tag_bytes     = tag_bytes;
  info.psk_bytes     = numel(psk);
  info.message_bytes = numel(message);
end

% =======================================================================
% Yerel yardimcilar
% =======================================================================
function bytes = payload_to_bytes(payload)
  if isnumeric(payload) || islogical(payload)
    bytes = uint8(mod(round(double(payload(:)')), 256));
    return;
  end
  if ischar(payload)
    s = payload;
    if numel(s) >= 2 && strcmpi(s(1:2), '0x')
      bytes = hex_to_bytes(s(3:end));
    else
      bytes = uint8(mod(double(s(:)'), 256));
    end
    return;
  end
  error('auth_tag:payload', 'Desteklenmeyen payload tipi: %s', class(payload));
end

function bytes = hex_to_bytes(s)
  s = upper(char(s));
  s = s(~isspace(s));
  if mod(numel(s), 2) ~= 0
    error('auth_tag:hex', 'Hex metin cift sayida karakter olmali.');
  end
  if ~all(ismember(s, '0123456789ABCDEF'))
    error('auth_tag:hex', 'Gecersiz hex karakteri.');
  end
  digits = '0123456789ABCDEF';
  v = zeros(1, numel(s));
  for i = 1:numel(s)
    v(i) = find(digits == s(i), 1) - 1;
  end
  bytes = uint8(v(1:2:end) * 16 + v(2:2:end));
end
