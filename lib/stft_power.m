function [P, f, t] = stft_power(x, fs, win_len, hop_len, nfft)
% STFT_POWER - Gorsellestirme icin sade, bagimsiz STFT guc spektrogrami.
%
%   [P, f, t] = stft_power(x, fs, win_len, hop_len, nfft)
%
%   x       : zaman sinyali
%   fs      : ornekleme frekansi [Hz]
%   win_len : pencere uzunlugu [ornek]
%   hop_len : pencere kaymasi [ornek]
%   nfft    : FFT uzunlugu (varsayilan: win_len)
%
%   P       : (nfft/2+1) x F guç matrisi
%   f       : frekans vektoru [Hz]
%   t       : cerceve merkez zamanlari [s]
%
%   Octave signal paketindeki eski 'specgram' fonksiyonuna bagimli
%   kalmamak icin Hamming penceresi ve FFT dogrudan uygulanir.

  if nargin < 5 || isempty(nfft)
    nfft = win_len;
  end

  x = x(:);
  X = frame_signal(x, win_len, hop_len);
  if isempty(X)
    P = zeros(floor(nfft/2)+1, 0);
    f = (0:floor(nfft/2))' * fs / nfft;
    t = [];
    return;
  end

  % Simetrik Hamming penceresi (signal paketi 'hamming' ile ayni).
  w = 0.54 - 0.46 * cos(2 * pi * (0:win_len-1)' / (win_len - 1));
  Xw = X .* w;

  S = fft(Xw, nfft, 1);
  nf = floor(nfft/2) + 1;
  P = abs(S(1:nf, :)).^2;

  f = (0:nf-1)' * fs / nfft;
  t = ((0:size(X, 2)-1) * hop_len + (win_len-1)/2) / fs;
end
