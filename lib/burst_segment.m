function [bursts, bstart, bend] = burst_segment(symbols, idle)
% BURST_SEGMENT - idle ile ayrilmis ayni-sembol kosularini tek sembole indirger.
%
%   [bursts, bstart, bend] = burst_segment(symbols, idle)
%
%   symbols : cerceve basina bir sembol karakteri (dsp_frontend ciktisi)
%   idle    : sessizlik sembolu (ornek 'N'); kosulari boler
%   bursts  : mantiksal sembol dizisi (her kosu tek karakter)
%   bstart  : her burst'un basladigi cerceve indeksi (1 tabanli)
%   bend    : her burst'un bittigi cerceve indeksi (1 tabanli)
%
%   Ayni mantiksal sembol guard sessizligiyle ayrildigi icin, payload'da
%   ardisik ayni nibble'lar (ornek 'DD') kaybolmaz: iki ayri burst olur.
%   Bu yardimci hem dfa_engine (cerceve ayristirma) hem de detect_preamble
%   (senkronizasyon) tarafindan paylasilir.

  L = numel(symbols);
  bursts = '';
  bstart = [];
  bend   = [];
  i = 1;
  while i <= L
    if symbols(i) == idle
      i = i + 1;
      continue;
    end
    s = symbols(i);
    j = i;
    while (j + 1) <= L && symbols(j+1) == s && symbols(j+1) ~= idle
      j = j + 1;
    end
    bursts(end+1) = s;     %#ok<AGROW>
    bstart(end+1) = i;     %#ok<AGROW>
    bend(end+1)   = j;     %#ok<AGROW>
    i = j + 1;
  end
end
