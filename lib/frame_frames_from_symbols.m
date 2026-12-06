function frames = frame_frames_from_symbols(bursts, cfg, nrep, ngap)
% FRAME_FRAMES_FROM_SYMBOLS - Mantiksal sembol dizisini cerceve dizisine acar.
%
%   frames = frame_frames_from_symbols(bursts, cfg)
%   frames = frame_frames_from_symbols(bursts, cfg, nrep, ngap)
%
%   bursts : mantiksal sembol dizisi (ornek: frame_encode(...).symbol_string)
%   cfg    : config() ciktisi (cfg.idle_symbol kullanilir)
%   nrep   : her sembolun tekrarlandigi cerceve sayisi (varsayilan 5)
%   ngap   : semboller arasi idle cerceve sayisi (varsayilan 4)
%
%   Her sembol nrep cerceve boyunca tekrarlanir ve aralara ngap adet idle
%   sembolu konur. Bu, dsp_frontend ciktisini taklit eden yapay bir cerceve
%   dizisidir; testlerde fiziksel katmani atlayip dfa_engine'i dogrudan
%   beslemek (deterministik sembol bozulmasi enjekte etmek) icin kullanilir.
%
%   Not: Ayni sembolun ardisik tekrari idle boslukla ayrildigi icin
%   dfa_engine bunlari ayri burst olarak gorur; payload'daki tekrar eden
%   nibble'lar kaybolmaz.

  if nargin < 3 || isempty(nrep)
    nrep = 5;
  end
  if nargin < 4 || isempty(ngap)
    ngap = 4;
  end

  bursts = upper(char(bursts));
  idle   = cfg.idle_symbol;

  frames = '';
  for k = 1:numel(bursts)
    frames = [frames, repmat(bursts(k), 1, nrep), ...   %#ok<AGROW>
                      repmat(idle, 1, ngap)];           %#ok<AGROW>
  end
  if numel(frames) >= ngap
    frames = frames(1:end-ngap);   % sondaki bosluk gereksiz
  end
end
