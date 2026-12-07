function mac = hmac_sha256(key, message)
% HMAC_SHA256 - RFC 2104 uyumlu HMAC-SHA-256.
%
%   mac = hmac_sha256(key, message)
%
%   key     : uint8/double bayt vektoru veya char metin
%   message : uint8/double bayt vektoru veya char metin
%   mac     : 1x32 uint8 HMAC ozeti
%
%   Saf Octave; lib/sha256.m uzerine kuruludur.

  if nargin < 2
    error('hmac_sha256:args', 'hmac_sha256(key, message) gerekli.');
  end

  key = to_bytes(key);
  msg = to_bytes(message);

  block = 64;
  if numel(key) > block
    key = sha256(key);
  end
  key = [key, zeros(1, block - numel(key), 'uint8')];

  ipad = uint8(bitxor(uint32(key), uint32(54)));
  opad = uint8(bitxor(uint32(key), uint32(92)));

  mac = sha256([opad, sha256([ipad, msg])]);
end

function b = to_bytes(data)
  if isa(data, 'uint8')
    b = data(:)';
    return;
  end
  if ischar(data)
    b = uint8(mod(double(data(:)'), 256));
    return;
  end
  if isstring(data) && isscalar(data)
    b = uint8(mod(double(char(data)), 256));
    return;
  end
  if isnumeric(data) || islogical(data)
    b = uint8(mod(round(double(data(:)')), 256));
    return;
  end
  error('hmac_sha256:type', 'Desteklenmeyen veri tipi: %s', class(data));
end
