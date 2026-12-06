function P = goertzel_power(x, freqs, fs)
% GOERTZEL_POWER - Goertzel algoritmasi ile secilmis frekanslarin gucu.
%
%   P = goertzel_power(x, freqs, fs)
%
%   x      : N x F matris (her sutun bir cerceve) veya N x 1 vektor.
%            Cerceveler onceden Hamming gibi bir pencereyle carpilmis
%            olabilir; bu durumda sonuc pencerelenmis DFT gucudur.
%   freqs  : K x 1 hedef frekans listesi [Hz]
%   fs     : ornekleme frekansi [Hz]
%   P      : K x F Goertzel guc matrisi (|X(f)|^2, normalize edilmemis)
%
%   Goertzel yinelemesi:
%       s[n] = x[n] + 2*cos(w)*s[n-1] - s[n-2]
%       |X(w)|^2 = s[N-1]^2 + s[N-2]^2 - 2*cos(w)*s[N-1]*s[N-2]
%
%   Yineleme, Octave'in vektorize 'filter' fonksiyonu ile tum cerceveler
%   icin ayni anda calistirilir; uzun sinyallerde bile hizlidir.

  if isempty(x)
    P = zeros(numel(freqs), 0);
    return;
  end
  if isvector(x)
    x = x(:);
  end

  N = size(x, 1);
  K = numel(freqs);

  if N < 2
    error('goertzel_power:short', ...
          'Goertzel icin cerceve uzunlugu en az 2 ornek olmalidir.');
  end
  if any(freqs < 0) || any(freqs >= fs / 2)
    error('goertzel_power:frequency', ...
          'Hedef frekanslar [0, fs/2) araliginda olmalidir.');
  end

  P = zeros(K, size(x, 2));

  for k = 1:K
    c = 2 * cos(2 * pi * freqs(k) / fs);

    % a = [1, -c, 1] -> s[n] = x[n] + c*s[n-1] - s[n-2]
    s = filter(1, [1, -c, 1], x);

    s1 = s(end, :);      % s[N-1]
    s2 = s(end-1, :);    % s[N-2]
    P(k, :) = s1.^2 + s2.^2 - c .* s1 .* s2;
  end
end
