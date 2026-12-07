function fr = frame_config(cfg)
% FRAME_CONFIG - cfg.frames ile ust seviye guvenlik alias'larini birlestirir.
%
%   fr = frame_config(cfg)
%
%   Kanonik alanlar cfg.frames.* altindadir. Kullanicinin ust seviye
%   cfg.psk_hex veya cfg.anti_replay_window alanlarini degistirmesi de
%   desteklenir. Bir alanin degistirilip degistirilmedigini anlamak icin
%   config() tarafindan yazilan cfg.security.* varsayilan referansi kullanilir;
%   boylece yalnizca cfg.frames.* override edildiginde alias'lar bunu ezmez.

  if ~isstruct(cfg) || ~isfield(cfg, 'frames')
    error('frame_config:args', 'cfg.frames tanimli bir config yapisi gerekli.');
  end

  fr = cfg.frames;
  sec = struct();
  if isfield(cfg, 'security') && isstruct(cfg.security)
    sec = cfg.security;
  end
  def = sec;
  if isfield(cfg, 'defaults') && isstruct(cfg.defaults)
    def = cfg.defaults;
  end

  % --- PSK -------------------------------------------------------------
  fr_psk = '';
  if isfield(fr, 'psk_hex') && ~isempty(fr.psk_hex)
    fr_psk = char(fr.psk_hex);
  end
  def_psk = fr_psk;
  if isfield(def, 'psk_hex') && ~isempty(def.psk_hex)
    def_psk = char(def.psk_hex);
  end
  sec_psk = def_psk;
  if isfield(sec, 'psk_hex') && ~isempty(sec.psk_hex)
    sec_psk = char(sec.psk_hex);
  end
  alias_psk = fr_psk;
  if isfield(cfg, 'psk_hex') && ~isempty(cfg.psk_hex)
    alias_psk = char(cfg.psk_hex);
  end

  if ~strcmpi(alias_psk, def_psk)
    fr.psk_hex = alias_psk;              % ust seviye override
  elseif ~strcmpi(sec_psk, def_psk)
    fr.psk_hex = sec_psk;                % cfg.security override
  elseif ~isempty(fr_psk)
    fr.psk_hex = fr_psk;                 % cfg.frames override / varsayilan
  else
    fr.psk_hex = def_psk;
  end

  % --- anti-replay penceresi ------------------------------------------
  fr_win = NaN;
  if isfield(fr, 'anti_replay_window') && ~isempty(fr.anti_replay_window)
    fr_win = double(fr.anti_replay_window);
  end
  def_win = fr_win;
  if isfield(def, 'anti_replay_window') && ~isempty(def.anti_replay_window)
    def_win = double(def.anti_replay_window);
  end
  sec_win = def_win;
  if isfield(sec, 'anti_replay_window') && ~isempty(sec.anti_replay_window)
    sec_win = double(sec.anti_replay_window);
  end
  alias_win = fr_win;
  if isfield(cfg, 'anti_replay_window') && ~isempty(cfg.anti_replay_window)
    alias_win = double(cfg.anti_replay_window);
  end

  if isfinite(alias_win) && alias_win ~= def_win
    fr.anti_replay_window = alias_win;
  elseif isfinite(sec_win) && sec_win ~= def_win
    fr.anti_replay_window = sec_win;
  elseif isfinite(fr_win)
    fr.anti_replay_window = fr_win;
  else
    fr.anti_replay_window = def_win;
  end

  % --- anti-replay anahtari -------------------------------------------
  if ~isfield(fr, 'anti_replay_enabled') || isempty(fr.anti_replay_enabled)
    if isfield(sec, 'anti_replay_enabled')
      fr.anti_replay_enabled = sec.anti_replay_enabled;
    else
      fr.anti_replay_enabled = true;
    end
  end
end
