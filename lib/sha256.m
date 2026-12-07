function digest = sha256(data)
% SHA256 - Saf Octave SHA-256 ozeti (FIPS 180-4).
%
%   digest = sha256(data)
%
%   data   : uint8/double bayt vektoru, char metin veya mantiksal vektor
%   digest : 1x32 uint8 ozet (big-endian)
%
%   Harici kutuphane veya kapali kaynak toolbox kullanmaz. Sozcukler uint32
%   olarak tutulur; toplamalar uint64 uzerinden mod 2^32 yapilir. Boylece
%   MATLAB'in uint32 doygun (saturating) toplama davranisindan etkilenmez.
%
%   Referans: FIPS PUB 180-4, Secure Hash Standard (SHS).

  bytes = to_bytes(data);
  n     = numel(bytes);
  bits  = 8 * n;

  % 0x80 + sifir dolgu + 64-bit big-endian mesaj uzunlugu.
  pad_len = mod(56 - mod(n + 1, 64), 64);
  msg = [bytes, uint8(128), zeros(1, pad_len, 'uint8')];

  hi = floor(bits / 4294967296);
  lo = mod(bits, 4294967296);
  len_bytes = uint8([ ...
    floor(hi / 16777216), ...
    mod(floor(hi / 65536), 256), ...
    mod(floor(hi / 256), 256), ...
    mod(hi, 256), ...
    floor(lo / 16777216), ...
    mod(floor(lo / 65536), 256), ...
    mod(floor(lo / 256), 256), ...
    mod(lo, 256)]);
  msg = [msg, len_bytes];

  H = initial_hash();
  K = round_constants();

  for block_start = 1:64:numel(msg)
    w = zeros(1, 64, 'uint32');
    blk = msg(block_start:block_start+63);
    for i = 1:16
      j = (i - 1) * 4 + 1;
      w(i) = bitor(bitor(bitshift(uint32(blk(j)), 24), ...
                         bitshift(uint32(blk(j+1)), 16)), ...
                   bitor(bitshift(uint32(blk(j+2)), 8), ...
                         uint32(blk(j+3))));
    end
    for i = 17:64
      s0 = bitxor(bitxor(rotr(w(i-15), 7), rotr(w(i-15), 18)), ...
                  bitshift(w(i-15), -3));
      s1 = bitxor(bitxor(rotr(w(i-2), 17), rotr(w(i-2), 19)), ...
                  bitshift(w(i-2), -10));
      w(i) = add32(add32(add32(w(i-16), s0), w(i-7)), s1);
    end

    a = H(1); b = H(2); c = H(3); d = H(4);
    e = H(5); f = H(6); g = H(7); h = H(8);

    for i = 1:64
      S1 = bitxor(bitxor(rotr(e, 6), rotr(e, 11)), rotr(e, 25));
      ch = bitxor(bitand(e, f), bitand(bitcmp(e), g));
      t1 = add32(add32(add32(h, S1), ch), add32(K(i), w(i)));

      S0 = bitxor(bitxor(rotr(a, 2), rotr(a, 13)), rotr(a, 22));
      maj = bitxor(bitxor(bitand(a, b), bitand(a, c)), bitand(b, c));
      t2 = add32(S0, maj);

      h = g; g = f; f = e;
      e = add32(d, t1);
      d = c; c = b; b = a;
      a = add32(t1, t2);
    end

    H(1) = add32(H(1), a); H(2) = add32(H(2), b);
    H(3) = add32(H(3), c); H(4) = add32(H(4), d);
    H(5) = add32(H(5), e); H(6) = add32(H(6), f);
    H(7) = add32(H(7), g); H(8) = add32(H(8), h);
  end

  digest = zeros(1, 32, 'uint8');
  for i = 1:8
    digest(4*i-3:4*i) = uint8([ ...
      bitshift(H(i), -24), ...
      bitand(bitshift(H(i), -16), uint32(255)), ...
      bitand(bitshift(H(i), -8), uint32(255)), ...
      bitand(H(i), uint32(255))]);
  end
end

% =======================================================================
% Yerel yardimcilar
% =======================================================================
function b = to_bytes(data)
% Farkli girdi tiplerini uint8 satir vektorune cevirir.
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
  error('sha256:type', 'Desteklenmeyen veri tipi: %s', class(data));
end

function z = add32(a, b)
% uint32 toplamayi 2^32 modunda, doygunluga ugramadan hesaplar.
  z = uint32(mod(uint64(a) + uint64(b), 4294967296));
end

function y = rotr(x, n)
% uint32 degeri n bit saga dondurur.
  y = bitor(bitshift(x, -n), bitshift(x, 32 - n));
end

function H = initial_hash()
% SHA-256 baslangic ozet degerleri.
  H = uint32([ ...
    1779033703, 3144134277, 1013904242, 2773480762, ...
    1359893119, 2600822924, 528734635,  1541459225]);
end

function K = round_constants()
% SHA-256 64 tur sabiti.
  hx = { ...
    '428a2f98','71374491','b5c0fbcf','e9b5dba5','3956c25b','59f111f1', ...
    '923f82a4','ab1c5ed5','d807aa98','12835b01','243185be','550c7dc3', ...
    '72be5d74','80deb1fe','9bdc06a7','c19bf174','e49b69c1','efbe4786', ...
    '0fc19dc6','240ca1cc','2de92c6f','4a7484aa','5cb0a9dc','76f988da', ...
    '983e5152','a831c66d','b00327c8','bf597fc7','c6e00bf3','d5a79147', ...
    '06ca6351','14292967','27b70a85','2e1b2138','4d2c6dfc','53380d13', ...
    '650a7354','766a0abb','81c2c92e','92722c85','a2bfe8a1','a81a664b', ...
    'c24b8b70','c76c51a3','d192e819','d6990624','f40e3585','106aa070', ...
    '19a4c116','1e376c08','2748774c','34b0bcb5','391c0cb3','4ed8aa4a', ...
    '5b9cca4f','682e6ff3','748f82ee','78a5636f','84c87814','8cc70208', ...
    '90befffa','a4506ceb','bef9a3f7','c67178f2'};
  K = zeros(1, 64, 'uint32');
  for i = 1:64
    K(i) = uint32(hex2dec(hx{i}));
  end
end
