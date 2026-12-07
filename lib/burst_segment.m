function [bursts, bstart, bend] = burst_segment(symbols, idle, cfg)
% BURST_SEGMENT - idle ile ayrilmis ayni-sembol kosularini tek sembole indirger.
%
%   [bursts, bstart, bend] = burst_segment(symbols, idle)
%   [bursts, bstart, bend] = burst_segment(symbols, idle, cfg)
%
%   symbols : cerceve basina bir sembol karakteri (dsp_frontend ciktisi)
%   idle    : sessizlik sembolu (ornek 'N'); kosulari boler
%   cfg     : opsiyonel config(); akustik kuyruk/eko guard'i doldurdugunda
%             ardisik ayni sembolleri nominal periyottan bolmek icin kullanilir
%   bursts  : mantiksal sembol dizisi (her kosu tek karakter)
%   bstart  : her burst'un basladigi cerceve indeksi (1 tabanli)
%   bend    : her burst'un bittigi cerceve indeksi (1 tabanli)
%
%   Ayni mantiksal sembol guard sessizligiyle ayrildigi icin, payload'da
%   ardisik ayni nibble'lar (ornek 'DD') kaybolmaz: iki ayri burst olur.
%   Gercek hoparlor-mikrofon dongusunde ise oda yankisi guard'i doldurup
%   iki ayni sembolu tek uzun kosuya donusturebilir. cfg verildiginde,
%   (symbol_dur + guard_dur) periyodundan belirgin sekilde uzun kosular
%   zamanlamaya gore birden fazla burst'e bolunur.
%
%   Ayni sembolun iki parcasi arasinda nominal periyodun %20'sinden kisa bir
%   idle bosluk olusursa (tespit titremesi), parcalar tek burst'e birlesir.
%   Gercek tekrar eden nibble'lar arasindaki guard bu esigin ustundedir.
%
%   Bu yardimci hem dfa_engine (cerceve ayristirma) hem de detect_preamble
%   (senkronizasyon) tarafindan paylasilir.

  L = numel(symbols);
  bursts = '';
  bstart = [];
  bend   = [];

  % Akustik tekrar periyodu (cerceve cinsinden): sembol + guard.
  period = 0;
  if nargin >= 3 && isstruct(cfg) && isfield(cfg, 'tx') && ...
     isfield(cfg, 'hop_len') && isfield(cfg, 'fs') && cfg.fs > 0
    sym_dur   = field_default(cfg.tx, 'symbol_dur', 0);
    guard_dur = field_default(cfg.tx, 'guard_dur', 0);
    hop_sec   = cfg.hop_len / cfg.fs;
    if hop_sec > 0 && (sym_dur + guard_dur) > 0
      period = (sym_dur + guard_dur) / hop_sec;
    end
  end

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

    run_len = j - i + 1;
    nrep = 1;
    if period > 0 && run_len >= 1.6 * period
      nrep = max(1, round(run_len / period));
    end

    if nrep > 1
      % Kosuyu zamanlamaya gore esit parcalara bol; her parca bir semboldur.
      edges = round(linspace(i, j + 1, nrep + 1));
      edges(1) = i;
      edges(end) = j + 1;
      for r = 1:nrep
        bursts(end+1) = s;             %#ok<AGROW>
        bstart(end+1) = edges(r);      %#ok<AGROW>
        bend(end+1)   = edges(r+1)-1;  %#ok<AGROW>
      end
    else
      bursts(end+1) = s;     %#ok<AGROW>
      bstart(end+1) = i;     %#ok<AGROW>
      bend(end+1)   = j;     %#ok<AGROW>
    end
    i = j + 1;
  end

  % Ayni sembolun iki parcasi arasinda kisa bir idle bosluk olusabilir:
  % ornekleme/tespit titremesi yuzunden tek fiziksel ton iki burst'e
  % bolunurse fazladan bir sembol gibi gorunur. Guard suresinden cok kisa
  % (nominal periyodun %20'si) olan ayni-sembol bosluklarini birlestir.
  % Gercek tekrar eden nibble'lar arasindaki guard bu esigin ustunde kalir.
  if period > 0 && numel(bursts) > 1
    max_gap = max(1, round(0.20 * period));
    merged_bursts = '';
    merged_bstart = [];
    merged_bend   = [];
    for m = 1:numel(bursts)
      if ~isempty(merged_bursts) && bursts(m) == merged_bursts(end)
        gap = bstart(m) - merged_bend(end) - 1;
        if gap > 0 && gap <= max_gap
          merged_bend(end) = bend(m);
          continue;
        end
      end
      merged_bursts(end+1) = bursts(m);       %#ok<AGROW>
      merged_bstart(end+1) = bstart(m);       %#ok<AGROW>
      merged_bend(end+1)   = bend(m);         %#ok<AGROW>
    end
    bursts = merged_bursts;
    bstart = merged_bstart;
    bend   = merged_bend;
  end
end

function value = field_default(s, name, default)
% Eski cfg yapilariyla geriye donuk uyumluluk icin guvenli alan okuma.
  if isstruct(s) && isfield(s, name) && ~isempty(s.(name))
    value = s.(name);
  else
    value = default;
  end
end
