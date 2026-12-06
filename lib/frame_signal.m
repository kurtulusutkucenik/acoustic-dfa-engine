function X = frame_signal(x, frame_len, hop_len)
% FRAME_SIGNAL - Sinyali ortusen cercevelere boler.
%
%   X = frame_signal(x, frame_len, hop_len)
%
%   x         : N x 1 (veya N x C) sinyal
%   frame_len : cerceve uzunlugu [ornek]
%   hop_len   : cerceveler arasi kayma [ornek]
%
%   X         : frame_len x F matris; her sutun bir cerceve.
%               Sona tasmayan eksik cerceveler atilir (sifir dolgu yok).
%
%   Ornek: frame_len=1470, hop_len=490 -> %66 ortusme.

  x = x(:);
  n = numel(x);

  if frame_len < 1 || hop_len < 1
    error('frame_signal:params', 'frame_len ve hop_len pozitif olmalidir.');
  end
  if n < frame_len
    X = zeros(frame_len, 0);
    return;
  end

  nframes = 1 + floor((n - frame_len) / hop_len);
  idx = (0:frame_len-1)' + (0:nframes-1) * hop_len + 1;
  X = x(idx);
end
