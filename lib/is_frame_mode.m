function tf = is_frame_mode(cfg)
% IS_FRAME_MODE - cfg yapisinin Faz 1 payload cerceve modunda olup olmadigini soyler.
%
%   tf = is_frame_mode(cfg)
%
%   Cerceve modu, config(..., 'frame') ile etkinlestirilir ve cfg.frames.enabled
%   alanina isaret eder. Eski (komut protokolu) yapilarda guvenle false doner.

  tf = isstruct(cfg) && isfield(cfg, 'frames') && ...
       isfield(cfg.frames, 'enabled') && ~isempty(cfg.frames.enabled) && ...
       logical(cfg.frames.enabled);
end
