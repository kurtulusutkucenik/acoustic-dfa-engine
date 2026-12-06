function sync = detect_preamble(symbols, cfg)
% DETECT_PREAMBLE - Frame sembol dizisinde preamble'i kayan pencere ile arar.
%
%   sync = detect_preamble(symbols, cfg)
%
%   symbols : dsp_frontend ciktisi (her analiz cercevesi icin bir karakter)
%   cfg     : config(..., 'frame') ciktisi (cfg.frames.* kullanilir)
%
%   Donen alanlar:
%     .enabled, .pattern, .start_symbol, .require
%     .bursts, .bstart, .bend   : burst segmentasyonu (dfa ile paylasilir)
%     .found          : preamble burst dizisinde bulundu mu (kilit)
%     .locked         : .found ile ayni (geriye donuk/okunur uyum)
%     .start_aligned  : preamble'den hemen sonra START sembolu geliyor mu
%     .match_burst    : preamble'in ilk burst indeksi
%     .preamble_end   : preamble'in son burst indeksi
%     .start_burst_index : START'in burst indeksi (varsa)
%     .lock_frame     : preamble'in ilk cercevesi (1 tabanli, varsa)
%     .start_frame    : START'in ilk cercevesi (1 tabanli, varsa)
%     .matched_frames : preamble boyunca tonlu cerceve sayisi
%     .n_bursts       : toplam burst sayisi
%
%   Preamble, veri/CRC alaninda bulunmayan iki kontrol tonuyla (varsayilan
%   'PQP') kodlanir. Bu dizilim yalnizca paket basinda gonderildiginden ve
%   'P'/'Q' veri alfabesinde olmadigindan, burst dizisinde yapilan duz metin
%   aramasi (strfind) kesin sonuc verir. Boylece alici sabit bir baslangic
%   noktasi varsaymadan, rastgele sessizlik sonrasinda gelen paketi yakalar.
%
%   Not: Preamble bulunamazsa .found=false doner; cagiran taraf (dfa_engine)
%   geriye donuk uyumluluk icin ilk START sembolune duseiblir.

  idle = cfg.idle_symbol;
  fr   = cfg.frames;

  [bursts, bstart, bend] = burst_segment(symbols, idle, cfg);

  pattern   = upper(char(fr.preamble_pattern));
  start_sym = upper(char(fr.start_symbol));
  if isfield(fr, 'sync') && isstruct(fr.sync) && isfield(fr.sync, 'require')
    require_sync = logical(fr.sync.require);
  else
    require_sync = false;
  end

  sync = struct();
  sync.enabled           = true;
  sync.pattern           = pattern;
  sync.start_symbol      = start_sym;
  sync.require           = require_sync;
  sync.bursts            = bursts;
  sync.bstart            = bstart;
  sync.bend              = bend;
  sync.n_bursts          = numel(bursts);
  sync.found             = false;
  sync.locked            = false;
  sync.start_aligned     = false;
  sync.match_burst       = [];
  sync.preamble_end      = [];
  sync.start_burst_index = [];
  sync.lock_frame        = [];
  sync.start_frame       = [];
  sync.matched_frames    = 0;

  if isempty(pattern) || numel(bursts) < numel(pattern)
    return;
  end

  pos = strfind(bursts, pattern);
  if isempty(pos)
    return;
  end

  % Hemen ardindan START gelen eslesmeyi tercih et; yoksa ilk eslesmeyi al.
  chosen = pos(1);
  for p = pos
    nxt = p + numel(pattern);
    if nxt <= numel(bursts) && bursts(nxt) == start_sym
      chosen = p;
      break;
    end
  end

  sync.found          = true;
  sync.locked         = true;
  sync.match_burst    = chosen;
  sync.preamble_end   = chosen + numel(pattern) - 1;
  sync.lock_frame     = bstart(chosen);
  sync.matched_frames = bend(sync.preamble_end) - bstart(chosen) + 1;

  nxt = sync.preamble_end + 1;
  if nxt <= numel(bursts)
    sync.start_burst_index = nxt;
    sync.start_frame       = bstart(nxt);
    sync.start_aligned     = bursts(nxt) == start_sym;
  end
end
