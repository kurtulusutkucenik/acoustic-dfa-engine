function [y, meta] = tx_modulator(symbols, cfg, wav_path, varargin)
% TX_MODULATOR - Sembol dizisini pencerelenmis MFSK tonlarina cevirir.
%
%   [y, meta] = tx_modulator(symbols, cfg)
%   [y, meta] = tx_modulator(symbols, cfg, wav_path)
%   [y, meta] = tx_modulator(symbols, cfg, wav_path, 'seq_num', 7)
%   [y, meta] = tx_modulator(symbols, cfg, 'seq_num', 7, 'psk_hex', '...')
%
%   symbols  : 'SABE' gibi karakter dizisi veya {'S','A','B','E'} hucresi
%              Cerceve modunda (cfg.frames.enabled=true) ise bu arguman ham
%              payload'dur: bayt vektoru, ASCII metin veya '0x...' hex metni.
%   cfg      : config() ciktisi
%   wav_path : opsiyonel .wav cikis yolu ('' ise dosya yazilmaz)
%   varargin : opsiyonel 'seq_num', 'psk_hex', 'mac_bytes' override'lari
%              (cerceve modu; frame_encode'a aynen aktarilir)
%
%   y        : zaman sinyali (AWGN eklenmis olabilir), N x 1
%   meta     : sembol konumlari, frekanslar, SNR ve tohum bilgisi
%              Cerceve modunda meta.frame altinda payload/SEQ/MAC/CRC
%              kodlama bilgisi bulunur.
%
%   Her sembol, kenarlari yumusak (raised-cosine) bir sinus tonudur.
%   Semboller arasinda guard silence bulunur. AWGN, aktif ton gucune
%   gore tanimlanir; boylece SNR farkli mesaj uzunluklarinda tutarli olur.
%   Tepe siniri asilirsa sinyal ve gurultu birlikte olceklenir (SNR korunur).
%
%   Cerceve modu (v1.6.0): verilen payload frame_encode ile
%   [PREAMBLE] + [START] + [SEQ] + [PAYLOAD] + [MAC_TAG] + [CRC8] + [END]
%   sembol dizisine kodlanir, sonra bu dizinin tonlari uretilir. MAC_TAG
%   HMAC-SHA256(PSK, SEQ || PAYLOAD) ilk 2 baytidir; CRC-8 butun govdeyi
%   korur. Alici tarafinda once CRC, sonra MAC, en son anti-replay kontrolu
%   yapilir.

  if nargin < 3
    wav_path = '';
  end

  % Ucuncu arguman bir secenek adiysa wav yolu yok sayilir.
  option_names = {'seq_num', 'psk_hex', 'mac_bytes'};
  if ischar(wav_path) && any(strcmpi(wav_path, option_names))
    varargin = [{wav_path}, varargin];
    wav_path = '';
  end

  frame = [];
  if is_frame_mode(cfg)
    % Ilk arguman ham payload; coding + auth + CRC + preamble burada yapilir.
    frame = frame_encode(symbols, cfg, varargin{:});
    if isfield(frame, 'tx_symbol_string') && ~isempty(frame.tx_symbol_string)
      symbols = frame.tx_symbol_string;
    else
      symbols = frame.symbol_string;
    end
    symbols = upper(char(symbols));
    symbols = symbols(~isspace(symbols));
  else
    if ~isempty(varargin)
      error('tx_modulator:opt', ...
            'seq_num/psk_hex/mac_bytes yalnizca cerceve modunda kullanilir.');
    end
    if iscellstr(symbols)
      symbols = [symbols{:}];
    end
    symbols = upper(char(symbols));
    symbols = symbols(~isspace(symbols));
  end

  if isempty(symbols)
    error('tx_modulator:empty', 'En az bir sembol gerekli.');
  end
  if ~all(ismember(symbols, cfg.symbols))
    error('tx_modulator:symbol', ...
          'Gecersiz sembol. Alfabe: %s', cfg.symbols);
  end

  fs      = cfg.fs;
  nsym    = round(cfg.tx.symbol_dur * fs);
  guard   = round(cfg.tx.guard_dur * fs);
  lead    = round(cfg.tx.lead_silence * fs);
  trail   = round(cfg.tx.trail_silence * fs);
  ramp    = round(cfg.tx.ramp_dur * fs);
  ramp    = max(1, min(floor(nsym/2), ramp));
  K       = numel(symbols);

  total  = lead + K*(nsym + guard) + trail;
  y      = zeros(total, 1);
  active = false(total, 1);

  offsets = zeros(K, 2);
  idx_list = zeros(1, K);

  for k = 1:K
    idx = find(cfg.symbols == symbols(k), 1);
    if isempty(idx)
      error('tx_modulator:symbol', 'Sembol alfabede yok: %c', symbols(k));
    end
    idx_list(k) = idx;
    f = cfg.freqs(idx);

    n   = (0:nsym-1)';
    tone = sin(2 * pi * f * n / fs);

    % Yumusak acma/kapama: spektral sizintiyi ve klikleri azaltir.
    env  = ones(nsym, 1);
    edge = 0.5 - 0.5 * cos(pi * (0:ramp-1)' / max(ramp-1, 1));
    env(1:ramp) = edge;
    env(nsym-ramp+1:nsym) = flipud(edge);

    seg = cfg.tx.amplitude * tone .* env;

    offset = lead + (k-1)*(nsym + guard);
    y(offset+1:offset+nsym) = seg;
    active(offset+1:offset+nsym) = true;
    offsets(k, :) = [offset+1, offset+nsym];
  end

  % ---------------------------------------------------------------------
  % AWGN: referans guc yalnizca aktif ton orneklerinden hesaplanir.
  % ---------------------------------------------------------------------
  signal_power = mean(y(active).^2);
  noise_sigma  = 0;

  if isfinite(cfg.tx.snr_db)
    noise_sigma = sqrt(signal_power / 10^(cfg.tx.snr_db/10));
    randn('seed', cfg.tx.seed);          % deterministik gurultu
    y = y + noise_sigma * randn(total, 1);
  end

  % WAV tasmasini onle: sinyal + gurultu ayni kazancla olceklenir.
  peak = max(abs(y));
  gain = 1;
  if peak > cfg.tx.peak_limit
    gain = cfg.tx.peak_limit / peak;
    y = y * gain;
  end

  if ~isempty(wav_path)
    out_dir = fileparts(wav_path);
    if ~isempty(out_dir) && ~exist(out_dir, 'dir')
      mkdir(out_dir);
    end
    audiowrite(wav_path, y, fs);
  end

  % ---------------------------------------------------------------------
  % Ust veri (main_sim ve testlerde dogrulama icin)
  % ---------------------------------------------------------------------
  meta.symbols          = symbols;
  meta.symbol_freqs     = cfg.freqs(idx_list);
  meta.symbol_offsets   = offsets;                 % [baslangic, bitis] ornek
  meta.onset_times      = (offsets(:,1)-1) / fs;   % [s]
  meta.active_mask      = active;
  meta.fs               = fs;
  meta.duration         = total / fs;
  meta.symbol_dur       = cfg.tx.symbol_dur;
  meta.guard_dur        = cfg.tx.guard_dur;
  meta.snr_db           = cfg.tx.snr_db;
  meta.signal_power     = signal_power * gain^2;
  meta.noise_sigma      = noise_sigma * gain;
  meta.peak             = max(abs(y));
  meta.tx_gain          = gain;
  meta.seed             = cfg.tx.seed;
  meta.profile          = cfg.profile;
  meta.wav_path         = wav_path;

  if ~isempty(frame)
    meta.mode  = 'frame';
    meta.frame = frame;
    meta.sequence_number = frame.sequence_number;
    meta.mac_tag_hex     = frame.mac_tag_hex;
  else
    meta.mode  = 'command';
  end
end
