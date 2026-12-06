function cfg = config(profile, sequence)
% CONFIG - Akustik gizli kanal / DFA projesinin tek merkezli yapilandirmasi.
%
%   cfg = config()                   -> varsayilan (audible, SABE)
%   cfg = config('audible')          -> 1.2 - 2.1 kHz test bandi
%   cfg = config('ultrasonic')       -> 18.0 - 18.9 kHz ultrasonik band
%   cfg = config('audible', 'SAE')   -> farkli bir kabul dizisi
%
%   Tum moduller (tx_modulator, dsp_frontend, dfa_engine, main_sim) ayni
%   cfg yapisini kullanir. Profil secildikten sonra alanlar elle de
%   degistirilebilir; ancak cfg.symbols ile cfg.freqs uzunluklari esit
%   olmalidir.
%
%   Not: Bu proje yalnizca yetkili laboratuvar / egitim ortamlarinda
%   akustik kanal analizi icin tasarlanmistir.

  if nargin < 1 || isempty(profile)
    profile = 'audible';
  end
  profile = lower(char(profile));

  % ---------------------------------------------------------------------
  % 1. Temel proje ve ornekleme bilgileri
  % ---------------------------------------------------------------------
  cfg.project = 'acoustic-dfa-engine';
  cfg.version = '1.0.0';
  cfg.fs      = 44100;          % Ornekleme frekansi [Hz]

  % Analiz penceresi: fs / 30 = 1470 ornek -> 30 Hz FFT bin araligi.
  % Bu cozunurluk, 300 Hz aralikli MFSK tonlarini rahatca ayirir.
  cfg.rx.freq_resolution = 30;                    % [Hz]
  cfg.frame_len = round(cfg.fs / cfg.rx.freq_resolution);  % 1470 ornek
  cfg.hop_len   = round(cfg.frame_len / 3);               % 490 ornek (%66 overlap)
  cfg.window    = 'hamming';

  % Sembol ve koruma (guard) sureleri. Guard, analiz penceresinden uzun
  % tutulur; boylece sembol gecislerinde pencerede iki ton birden kalmaz.
  cfg.tx.symbol_dur = 0.090;    % Ton suresi [s]  (~3969 ornek)
  cfg.tx.guard_dur  = 0.080;    % Semboller arasi sessizlik [s] (~3528 ornek)

  % ---------------------------------------------------------------------
  % 2. Alfabe ve MFSK frekanslari
  % ---------------------------------------------------------------------
  cfg.symbols     = 'SABE';     % Sigma: Start, Arm, Burst, End
  cfg.idle_symbol = 'N';        % Sessiz / ton yok sembolu (DFA'da self-loop)

  switch profile
    case {'audible', 'audio', 'test'}
      cfg.profile = 'audible';
      cfg.freqs   = [1200 1500 1800 2100];   % S A B E [Hz]
      cfg.band    = [1050 2250];             % Alis bandi [Hz]

    case {'ultrasonic', 'ultra', 'us'}
      cfg.profile = 'ultrasonic';
      cfg.freqs   = [18000 18300 18600 18900]; % S A B E [Hz]
      cfg.band    = [17850 19050];             % Alis bandi [Hz]

    otherwise
      error('config:profile', ...
            'Bilinmeyen profil: %s (audible | ultrasonic)', profile);
  end

  if numel(cfg.freqs) ~= numel(cfg.symbols)
    error('config:alphabet', 'cfg.symbols ve cfg.freqs uzunluklari esit degil.');
  end
  if max(cfg.freqs) >= cfg.fs / 2
    error('config:nyquist', 'Hedef frekanslardan biri Nyquist sinirini asiyor.');
  end
  if min(diff(sort(cfg.freqs))) <= 2 * cfg.fs / cfg.frame_len
    error('config:spacing', 'Tonlar arasi mesafe spektral cozunurluk icin yetersiz.');
  end

  if nargin < 2 || isempty(sequence)
    sequence = 'SABE';
  end
  cfg.protocol.sequence  = upper(char(sequence));
  cfg.protocol.meaning   = {'START', 'ARM', 'BURST', 'END'};
  cfg.protocol.description = sprintf('Deterministik komut protokolu: %s', ...
                                     cfg.protocol.sequence);
  if ~all(ismember(cfg.protocol.sequence, cfg.symbols))
    error('config:protocol', 'Protokol sembolleri alfabede bulunmuyor.');
  end

  % ---------------------------------------------------------------------
  % 3. Verici (TX) parametreleri
  % ---------------------------------------------------------------------
  cfg.tx.amplitude      = 0.60;   % Ton genligi (0..1)
  cfg.tx.ramp_dur       = 0.005;  % Yumusak acma/kapama rampasi [s]
  cfg.tx.lead_silence   = 0.10;   % Baslangic sessizligi [s]
  cfg.tx.trail_silence  = 0.15;   % Bitis sessizligi [s]
  cfg.tx.snr_db         = 8;      % AWGN isaret gucune gore SNR [dB]
  cfg.tx.seed           = 1337;   % Deterministik gurultu tohumu
  cfg.tx.peak_limit     = 0.98;   % WAV tasmasini onlemek icin tepe siniri

  % ---------------------------------------------------------------------
  % 4. Alis / DSP on ucu parametreleri
  % ---------------------------------------------------------------------
  cfg.rx.method            = 'goertzel'; % 'goertzel' | 'fft'
  cfg.rx.use_bandpass      = true;
  cfg.rx.filter_order      = 4;          % Butterworth bant geciren
  cfg.rx.min_prominence_db = 9.0;        % Tepeden diger tonlara guc orani
  cfg.rx.min_peak_fraction = 0.55;       % Tepedeki gucun toplam tona orani
  cfg.rx.mode_filter       = true;       % 3 cercevelik medyan/majority
  cfg.rx.mode_filter_len   = 3;
  cfg.rx.min_dwell_frames  = 4;          % Kisa yalanci tonlari ele (>=44 ms)
  cfg.rx.remove_dc         = true;

  % ---------------------------------------------------------------------
  % 5. DFA (Deterministic Finite Automaton) tanimi
  % ---------------------------------------------------------------------
  seq      = cfg.protocol.sequence;
  nstates  = numel(seq) + 1;
  alphabet = [cfg.symbols, cfg.idle_symbol];
  delta    = zeros(nstates, numel(alphabet));

  % delta(i, sigma_i) = i+1 : S -> q1, A -> q2, B -> q3, E -> q_accept
  for i = 1:numel(seq)
    col = find(alphabet == seq(i), 1);
    delta(i, col) = i + 1;
  end
  % Idle sembolu her durumda self-loop (durum degismez).
  delta(:, end) = (1:nstates)';

  state_names  = cell(1, nstates);
  state_labels = cell(1, nstates);
  state_names{1}  = 'q0_idle';
  state_labels{1} = 'q0';
  for i = 1:numel(seq)
    if i == numel(seq)
      state_names{i+1}  = 'q_accept';
      state_labels{i+1} = 'qA';
    else
      state_names{i+1}  = sprintf('q%d_after_%c', i, seq(i));
      state_labels{i+1} = sprintf('q%d', i);
    end
  end

  cfg.dfa.alphabet        = alphabet;   % Delta sutun sirasi
  cfg.dfa.delta           = delta;      % d: Q x Sigma -> Q (0 = gecersiz)
  cfg.dfa.state_names     = state_names;
  cfg.dfa.state_labels    = state_labels;
  cfg.dfa.initial_state   = 1;          % q0
  cfg.dfa.accept_state    = nstates;    % q_accept
  cfg.dfa.debounce        = true;
  cfg.dfa.reset_state     = 1;          % Gecersiz sembolde q0
  cfg.dfa.terminal_accept = true;       % q_accept sonrasi yeni sembol = ihlal

  % ---------------------------------------------------------------------
  % 6. Akustik sizinti tespiti (IDS) esikleri
  % ---------------------------------------------------------------------
  cfg.ids.min_tonal_frames = 8;    % En az 8 tonlu cerceve
  cfg.ids.min_active_ratio = 0.03; % Sinyal suresinin en az %3'u tonlu

  % ---------------------------------------------------------------------
  % 7. Cikti dosyalari ve gorsellestirme
  % ---------------------------------------------------------------------
  root = fileparts(mfilename('fullpath'));
  if isempty(root)
    root = pwd;
  end
  cfg.output.dir              = fullfile(root, 'out', cfg.profile);
  cfg.output.wav_nominal      = fullfile(cfg.output.dir, 'tx_nominal.wav');
  cfg.output.wav_unauthorized = fullfile(cfg.output.dir, 'tx_unauthorized.wav');
  cfg.output.wav_noise        = fullfile(cfg.output.dir, 'ambient_noise.wav');
  cfg.output.json_nominal     = fullfile(cfg.output.dir, 'dfa_report.json');
  cfg.output.json_unauthorized= fullfile(cfg.output.dir, 'dfa_report_unauthorized.json');
  cfg.output.json_noise       = fullfile(cfg.output.dir, 'dfa_report_noise.json');
  cfg.output.png_report       = fullfile(cfg.output.dir, 'simulation_report.png');

  cfg.plot.enabled     = true;
  cfg.plot.toolkit     = 'gnuplot'; % Basliksiz (headless) PNG icin guvenli
  cfg.plot.dpi         = 110;
  cfg.plot.freq_margin = 600;       % Spektrogram y ekseni payi [Hz]
  cfg.plot.stft_len    = 512;
  cfg.plot.stft_hop    = 256;
  cfg.plot.stft_nfft   = 1024;

  % ---------------------------------------------------------------------
  % 8. Demo senaryolari
  % ---------------------------------------------------------------------
  cfg.demo.snr_sweep        = [12 8 4 0 -4 -8];
  cfg.demo.unauthorized_seq = 'SAE';  % B eksik / protokol ihlali
  cfg.demo.noise_duration   = 3.0;    % IDS ortam taramasi [s]
  cfg.demo.noise_rms        = 0.05;   % Ortam gurultusu RMS
  cfg.demo.noise_seed       = 9001;
end

