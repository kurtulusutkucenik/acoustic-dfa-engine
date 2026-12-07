function cfg = config(profile, sequence, mode)
% CONFIG - Akustik gizli kanal / DFA projesinin tek merkezli yapilandirmasi.
%
%   cfg = config()                   -> varsayilan (audible, SABE)
%   cfg = config('audible')          -> 1.2 - 2.1 kHz test bandi
%   cfg = config('ultrasonic')       -> 18.0 - 18.9 kHz ultrasonik band
%   cfg = config('audible', 'SAE')   -> farkli bir kabul dizisi
%   cfg = config('audible', '', 'frame')
%       -> Faz 1 payload cerceve modu: 16-ary veri alfabesi + gomulu CRC-8
%          Faz 2: basa [P Q P] preamble + kayan pencere senkronizasyonu
%
%   Tum moduller (tx_modulator, dsp_frontend, dfa_engine, main_sim) ayni
%   cfg yapisini kullanir. Profil secildikten sonra alanlar elle de
%   degistirilebilir; ancak cfg.symbols ile cfg.freqs uzunluklari esit
%   olmalidir.
%
%   mode = 'frame' (veya 'payload') secildiginde cfg.frames.enabled=true olur,
%   fiziksel alfabe 20 tona genisletilir ([P Q] preamble + START + 16 veri
%   + END) ve DFA lineer bir SEQ/PAYLOAD/MAC/CRC zincirine donusur. Varsayilan
%   (bos) modda eski komut protokolu (SABE) davranisi aynen korunur.
%
%   Not: Bu proje yalnizca yetkili laboratuvar / egitim ortamlarinda
%   akustik kanal analizi icin tasarlanmistir.

  persistent replay_session_counter
  if isempty(replay_session_counter)
    replay_session_counter = 0;
  end
  replay_session_counter = replay_session_counter + 1;

  if nargin < 1 || isempty(profile)
    profile = 'audible';
  end
  profile = lower(char(profile));

  if nargin < 3 || isempty(mode)
    mode = '';
  end
  mode = lower(char(mode));
  frame_mode = strcmp(mode, 'frame') || strcmp(mode, 'payload');

  % ---------------------------------------------------------------------
  % 1. Temel proje ve ornekleme bilgileri
  % ---------------------------------------------------------------------
  cfg.project = 'acoustic-dfa-engine';
  cfg.version = '1.6.0';
  cfg.fs      = 44100;          % Ornekleme frekansi [Hz]

  % ---------------------------------------------------------------------
  % 1b. Faz 6: kimlik dogrulama / anti-replay varsayilanlari
  % ---------------------------------------------------------------------
  % NOT: Bu anahtar yalnizca egitim ve regresyon testleri icindir. Saha
  % kullaniminda psk_hex mutlaka degistirilmeli ve guvenli saklanmalidir.
  cfg.security.psk_hex = ...
      '00112233445566778899AABBCCDDEEFF00112233445566778899AABBCCDDEEFF';
  cfg.security.mac_bytes            = 2;   % MAC_TAG uzunlugu (bayt)
  cfg.security.anti_replay_enabled  = true;
  cfg.security.anti_replay_window   = 64;  % 1..255 arasi sira penceresi

  % Ust seviye kisayollar (eski/kolay erisim icin ayni degerler)
  cfg.psk_hex            = cfg.security.psk_hex;
  cfg.anti_replay_window = cfg.security.anti_replay_window;
  cfg.defaults.psk_hex            = cfg.security.psk_hex;
  cfg.defaults.anti_replay_window = cfg.security.anti_replay_window;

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
  % 4. Akustik kanal bozulmalari (opsiyonel)
  % ---------------------------------------------------------------------
  % channel_sim.m tarafindan uygulanir. Varsayilan olarak kapalidir; demo
  % ve regresyon testleri gercekci senaryolar icin acabilir.
  cfg.channel.enabled        = false;
  cfg.channel.freq_offset_hz = 0;      % osilator/kanal frekans kaymasi
  cfg.channel.clock_ppm      = 0;      % ornekleme saati uyusmazligi
  cfg.channel.delay_ms       = 0;      % sabit yayilim gecikmesi
  cfg.channel.jitter_ms      = 0;      % rastgele baslangic titremesi
  cfg.channel.echo_delay_ms  = 0;      % cok yollu yanki gecikmesi
  cfg.channel.echo_gain      = 0;      % yanki kazanci (0..1)
  cfg.channel.seed           = 4242;   % deterministik jitter tohumu

  % ---------------------------------------------------------------------
  % 5. Alis / DSP on ucu parametreleri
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

  % Uyarlanabilir spektral taban: hedef tonlarin disinda kalan bant
  % binlerinden gurultu tabani tahmin edilir. Boylece sabit bir mutlak
  % esik yerine ortam gurultusune gore karar verilir.
  cfg.rx.adaptive_floor      = true;
  cfg.rx.floor_margin_db     = 8.0;   % tepe / gurultu tabani minimum orani
  cfg.rx.floor_guard_hz      = 90;    % hedef ton cevresinde tabandan cikarilan alan
  cfg.rx.floor_percentile    = 50;    % bant ici taban tahmini (medyan)

  % Osilator/kanal kaymasina karsi hedef frekans cevresinde arama.
  cfg.rx.freq_search_hz      = 20;    % +/- arama yarim genisligi [Hz]
  cfg.rx.freq_search_step_hz = 10;    % arama adimi [Hz]

  % ---------------------------------------------------------------------
  % 6. DFA (Deterministic Finite Automaton) tanimi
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
  % 7. Akustik sizinti tespiti (IDS) esikleri
  % ---------------------------------------------------------------------
  cfg.ids.min_tonal_frames = 8;    % En az 8 tonlu cerceve
  cfg.ids.min_active_ratio = 0.03; % Sinyal suresinin en az %3'u tonlu

  % ---------------------------------------------------------------------
  % 8. Monte Carlo analiz parametreleri
  % ---------------------------------------------------------------------
  root = fileparts(mfilename('fullpath'));
  if isempty(root)
    root = pwd;
  end
  cfg.analysis.signal_trials = 16;   % SNR basina sinyal denemesi
  cfg.analysis.noise_trials  = 48;   % yanlis alarm icin gurultu denemesi
  cfg.analysis.snr_sweep     = [12 8 4 0 -4 -8 -12 -16 -20];
  cfg.analysis.seed          = 20240501;
  cfg.analysis.output_dir    = fullfile(root, 'out', 'analysis');
  cfg.analysis.csv_path      = fullfile(cfg.analysis.output_dir, 'detection_analysis.csv');
  cfg.analysis.json_path     = fullfile(cfg.analysis.output_dir, 'detection_analysis.json');
  cfg.analysis.png_path      = fullfile(cfg.analysis.output_dir, 'detection_analysis.png');

  % Faz 3: kanal bozulmalarini (frekans kaymasi + yanki + jitter) Monte Carlo
  % dongusune dahil et. Ilk (AWGN) gecis her zaman calisir; ikinci gecis
  % cfg.analysis.channel_enabled=true ise daha kucuk deneme sayisiyla eklenir.
  cfg.analysis.channel_enabled       = true;
  cfg.analysis.channel_signal_trials = 8;    % kanal dongusu sinyal denemesi
  cfg.analysis.channel_noise_trials  = 24;   % kanal dongusu gurultu denemesi
  cfg.analysis.channel.freq_offset_hz = 15;  % +/- maksimum frekans kaymasi
  cfg.analysis.channel.clock_ppm      = 120; % +/- maksimum saat hatasi [ppm]
  cfg.analysis.channel.delay_ms       = 18;  % taban yayilim gecikmesi
  cfg.analysis.channel.jitter_ms      = 5;   % rastgele ek gecikme [ms]
  cfg.analysis.channel.echo_delay_ms  = 12;  % cok yollu yanki gecikmesi
  cfg.analysis.channel.echo_gain      = 0.28;% yanki kazanci (0..1)
  cfg.analysis.channel_csv_path       = fullfile(cfg.analysis.output_dir, ...
                                      'detection_analysis_channel.csv');

  % ---------------------------------------------------------------------
  % 9. Cikti dosyalari ve gorsellestirme
  % ---------------------------------------------------------------------
  cfg.output.dir              = fullfile(root, 'out', cfg.profile);
  cfg.output.wav_nominal      = fullfile(cfg.output.dir, 'tx_nominal.wav');
  cfg.output.wav_unauthorized = fullfile(cfg.output.dir, 'tx_unauthorized.wav');
  cfg.output.wav_noise        = fullfile(cfg.output.dir, 'ambient_noise.wav');
  cfg.output.wav_channel      = fullfile(cfg.output.dir, 'rx_channel.wav');
  cfg.output.json_nominal     = fullfile(cfg.output.dir, 'dfa_report.json');
  cfg.output.json_unauthorized= fullfile(cfg.output.dir, 'dfa_report_unauthorized.json');
  cfg.output.json_noise       = fullfile(cfg.output.dir, 'dfa_report_noise.json');
  cfg.output.json_channel     = fullfile(cfg.output.dir, 'dfa_report_channel.json');
  cfg.output.png_report       = fullfile(cfg.output.dir, 'simulation_report.png');

  % Faz 1/2: payload cercevesi + preamble senkronizasyonu ciktilari
  cfg.output.wav_frame        = fullfile(cfg.output.dir, 'tx_frame.wav');
  cfg.output.json_frame       = fullfile(cfg.output.dir, 'dfa_report_frame.json');
  cfg.output.json_frame_tamper= fullfile(cfg.output.dir, 'dfa_report_frame_tamper.json');
  cfg.output.wav_frame_sync   = fullfile(cfg.output.dir, 'tx_frame_sync.wav');
  cfg.output.json_frame_sync  = fullfile(cfg.output.dir, 'dfa_report_frame_sync.json');
  cfg.output.png_frame        = fullfile(cfg.output.dir, 'frame_report.png');
  cfg.output.png_frame_sync   = fullfile(cfg.output.dir, 'frame_sync_report.png');

  cfg.plot.enabled     = true;
  cfg.plot.toolkit     = 'gnuplot'; % Basliksiz (headless) PNG icin guvenli
  cfg.plot.dpi         = 110;
  cfg.plot.freq_margin = 600;       % Spektrogram y ekseni payi [Hz]
  cfg.plot.stft_len    = 512;
  cfg.plot.stft_hop    = 256;
  cfg.plot.stft_nfft   = 1024;

  % ---------------------------------------------------------------------
  % 10. Demo senaryolari
  % ---------------------------------------------------------------------
  cfg.demo.snr_sweep        = [12 8 4 0 -4 -8];
  cfg.demo.unauthorized_seq = 'SAE';  % B eksik / protokol ihlali
  cfg.demo.noise_duration   = 3.0;    % IDS ortam taramasi [s]
  cfg.demo.noise_rms        = 0.05;   % Ortam gurultusu RMS
  cfg.demo.noise_seed       = 9001;
  cfg.demo.channel.freq_offset_hz = 15;
  cfg.demo.channel.clock_ppm      = 120;
  cfg.demo.channel.delay_ms       = 18;
  cfg.demo.channel.echo_delay_ms  = 12;
  cfg.demo.channel.echo_gain      = 0.28;

  % Faz 1 demosu icin varsayilan payload (0xDEADBEEF).
  cfg.demo.frame_payload_bytes    = uint8([222 173 190 239]);

  % ---------------------------------------------------------------------
  % 11. Faz 1/2/6: Gercek over-the-air payload cercevesi
  % ---------------------------------------------------------------------
  % 16-ary (nibble) veri alfabesi + ayri START/END kontrol tonlari.
  % v1.6.0 Cerceve:
  %   [PREAMBLE] + [START] + [SEQ_NUM (2)] + [PAYLOAD (2N)]
  %              + [MAC_TAG (2M)] + [CRC8 (2)] + [END]
  % Faz 2 preamble: [P Q P]; Faz 6 MAC: HMAC-SHA256 ilk M bayti.
  frames = struct();
  frames.enabled         = frame_mode;
  frames.payload_bytes   = 4;                    % sabit payload uzunlugu (bayt)
  frames.bits_per_symbol = 4;                    % nibble -> 16-ary MFSK
  frames.sequence_bytes  = 1;                    % SEQ_NUM (1 bayt, 2 sembol)
  frames.mac_bytes       = cfg.security.mac_bytes; % MAC_TAG (2 bayt, 4 sembol)
  frames.crc_bits        = 8;
  frames.crc_symbols     = 2;                    % 8 bit / 4 bit = 2 sembol
  frames.start_symbol    = 'S';                  % kontrol tonu (veri degil)
  frames.end_symbol      = 'Z';                  % kontrol tonu (veri degil)
  frames.data_symbols    = '0123456789ABCDEF';   % 16 veri sembolu (nibble)

  % Faz 6: TX varsayilanlari + alici anti-replay politikasi
  frames.seq_num             = 0;
  frames.psk_hex             = cfg.security.psk_hex;
  frames.anti_replay_enabled = cfg.security.anti_replay_enabled;
  frames.anti_replay_window  = cfg.security.anti_replay_window;
  frames.anti_replay_id      = sprintf('%s-session-%d', cfg.profile, ...
                                        replay_session_counter);

  if frames.sequence_bytes ~= 1
    error('config:frames', 'sequence_bytes simdilik yalnizca 1 olabilir.');
  end
  if frames.mac_bytes < 1 || frames.mac_bytes > 32
    error('config:frames', 'mac_bytes 1..32 araliginda olmali.');
  end
  if frames.anti_replay_window < 1 || frames.anti_replay_window > 255 || ...
     frames.anti_replay_window ~= floor(frames.anti_replay_window)
    error('config:frames', 'anti_replay_window 1..255 arasi tam sayi olmali.');
  end

  % Faz 2: senkronizasyon preamble'i (Barker-benzeri, simetrik 'PQP').
  frames.preamble_symbols = 'PQ';
  frames.preamble_pattern = 'PQP';

  % Fiziksel alfabe: [P Q] + S + 16 veri + Z  (toplam 20 ton).
  frames.alphabet = [frames.preamble_symbols, frames.start_symbol, ...
                     frames.data_symbols, frames.end_symbol];

  if numel(unique(frames.preamble_symbols)) ~= numel(frames.preamble_symbols) || ...
     any(ismember(frames.preamble_symbols, ...
         [frames.start_symbol, frames.data_symbols, frames.end_symbol]))
    error('config:frames', ...
          'Preamble sembolleri diger sembollerle cakismamali.');
  end

  % 20 ton: 2 preamble + START + 16 veri + END. Profil bandina gore.
  switch cfg.profile
    case 'ultrasonic'
      f_base    = 17600;
      f_spacing = 100;
    otherwise
      f_base    = 1000;
      f_spacing = 100;
  end
  n_tones      = numel(frames.alphabet);
  frames.freqs = f_base + f_spacing * (0:n_tones-1);
  frames.band  = [f_base - f_spacing, frames.freqs(end) + f_spacing];

  % Faz 2: kayan pencere senkronizasyon ayarlari.
  frames.sync.enabled      = true;   % preamble'i ara ve START'i hizala
  frames.sync.require      = false;  % preamble yoksa ilk START'a dus (uyum)
  frames.sync.max_lead_sec = 2.0;    % tolere edilen 0-2 s rastgele on gecikme

  if numel(frames.alphabet) ~= numel(frames.freqs)
    error('config:frames', 'Cerceve alfabesi ve frekans sayisi esit degil.');
  end

  if max(frames.freqs) >= cfg.fs / 2
    error('config:frames', 'Cerceve frekanslarindan biri Nyquist sinirini asiyor.');
  end
  if min(diff(sort(frames.freqs))) <= 2 * cfg.fs / cfg.frame_len
    error('config:frames', 'Cerceve tonlari arasi mesafe cozunurluk icin yetersiz.');
  end

  cfg.frames = frames;

  if frame_mode
    % Fiziksel katman alfabesini/bandini cerceveye gore degistir; boylece
    % dsp_frontend ve tx_modulator degismeden 20 tonu demodule edebilir.
    cfg.symbols = cfg.frames.alphabet;
    cfg.freqs   = cfg.frames.freqs;
    cfg.band    = cfg.frames.band;

    % 20 tonlu kumede tepe guc payi kucuk oldugu icin esikler esnetilir.
    % Adaptif taban, dar ton kumesinde bos bin bulamadigindan kapatilir.
    cfg.rx.min_prominence_db = 8.0;
    cfg.rx.min_peak_fraction = 0.30;
    cfg.rx.adaptive_floor    = false;

    % Lineer cerceve DFA'si:
    % q0 -> q_start -> q_seq_1..S -> payload_1..P -> mac_1..M -> crc_1..C -> q_accept
    S = cfg.frames.sequence_bytes * (8 / cfg.frames.bits_per_symbol);
    P = cfg.frames.payload_bytes * (8 / cfg.frames.bits_per_symbol);
    M = cfg.frames.mac_bytes * (8 / cfg.frames.bits_per_symbol);
    C = cfg.frames.crc_symbols;
    ntrans  = 1 + S + P + M + C + 1; % START + SEQ + payload + MAC + CRC + END
    nstates = ntrans + 1;            % + baslangic (idle) durumu

    names  = cell(1, nstates);
    labels = cell(1, nstates);
    names{1}  = 'q0_idle'; labels{1} = 'q0';
    names{2}  = 'q_start'; labels{2} = 'S';
    for i = 1:S
      names{2+i}  = sprintf('q_seq_%d', i);
      labels{2+i} = sprintf('Q%d', i);
    end
    for i = 1:P
      names{2+S+i}  = sprintf('q_payload_%d', i);
      labels{2+S+i} = sprintf('P%d', i);
    end
    for i = 1:M
      names{2+S+P+i}  = sprintf('q_mac_%d', i);
      labels{2+S+P+i} = sprintf('M%d', i);
    end
    for i = 1:C
      names{2+S+P+M+i}  = sprintf('q_crc_%d', i);
      labels{2+S+P+M+i} = sprintf('C%d', i);
    end
    names{end}  = 'q_accept';
    labels{end} = 'qA';

    cfg.dfa.mode          = 'frame';
    cfg.dfa.alphabet      = cfg.frames.alphabet;
    cfg.dfa.delta         = [];   % cerceve modu kendi ayristiricisini kullanir
    cfg.dfa.state_names   = names;
    cfg.dfa.state_labels  = labels;
    cfg.dfa.initial_state = 1;
    cfg.dfa.accept_state  = nstates;
    cfg.dfa.debounce      = true;
    cfg.dfa.reset_state   = 1;
    cfg.dfa.terminal_accept = true;

    cfg.protocol.sequence    = '';
    cfg.protocol.description = sprintf( ...
        'Cerceve protokolu: [%s] + [%c] + SEQ(%d sembol) + PAYLOAD(%d sembol) + MAC(%d sembol) + CRC8(%d sembol) + [%c]', ...
        cfg.frames.preamble_pattern, cfg.frames.start_symbol, S, P, M, C, ...
        cfg.frames.end_symbol);
  else
    cfg.dfa.mode = 'command';
  end

  % ---------------------------------------------------------------------
  % 12. Faz 3: Gercek akustik loopback / oda gurultusu kalibrasyonu
  % ---------------------------------------------------------------------
  % tools/loopback_test.m ve tools/calibrate_noise.m tarafindan kullanilir.
  % 'sim' modu deterministik (CI dostu); 'live' modu mikrofon/hoparlor
  % gerektirir ve basarisiz olursa sim'e duser.
  cfg.loopback.mode         = 'sim';   % 'sim' | 'file' | 'live'
  cfg.loopback.duration_sec = 6.0;     % canli kayit suresi [s] (v1.6 cerceve ~3.82 s)
  cfg.loopback.lead_min_sec = 0.0;     % sim: rastgele on gecikme alt siniri
  cfg.loopback.lead_max_sec = 2.0;     % sim: rastgele on gecikme ust siniri
  cfg.loopback.snr_db        = 8;      % sim: AWGN SNR
  cfg.loopback.live_snr_db   = 40;     % live: hoparlore verilen TX SNR'i
  cfg.loopback.channel_enabled = true; % sim: kanal bozulmalarini uygula
  cfg.loopback.seed         = 7331;    % sim: deterministik gecikme/tohum
  cfg.loopback.play_lead_sec = 0.5;    % live: kayit basladiktan sonra TX [s]
  cfg.loopback.recorder_warmup_sec = 0.5; % live: ilk kayit oncesi isinma [s]
  cfg.loopback.live_retry_count = 1;   % live: gecici low RX / cerceve hatasinda ek deneme
  cfg.loopback.live_min_peak = 0.02;   % loopback: min RX tepe genligi (tum modlar)
  cfg.loopback.clip_level   = 0.999;   % loopback: clip sayilan mutlak ornek seviyesi
  cfg.loopback.clip_warn_fraction = 0.01; % loopback: uyari icin clip orani esigi
  cfg.loopback.max_clip_fraction = 0.05; % loopback: kabul icin max clip orani (1 = kapali)
  cfg.loopback.output_dir   = fullfile(root, 'out', 'loopback');
  cfg.loopback.wav_tx       = fullfile(cfg.loopback.output_dir, ...
                                       'loopback_tx.wav');
  cfg.loopback.wav_rx       = fullfile(cfg.loopback.output_dir, ...
                                       'loopback_rx.wav');
  cfg.loopback.wav_live     = fullfile(cfg.loopback.output_dir, ...
                                       'loopback_live.wav');
  cfg.loopback.report_json  = fullfile(cfg.loopback.output_dir, ...
                                       'loopback_report.json');
  cfg.loopback.engine_json  = fullfile(cfg.loopback.output_dir, ...
                                       'dfa_report_loopback.json');
  cfg.loopback.noise_json   = fullfile(cfg.loopback.output_dir, ...
                                       'noise_profile.json');
  cfg.loopback.calib_overrides = fullfile(cfg.loopback.output_dir, ...
                                       'calibration_overrides.m');

  % ---------------------------------------------------------------------
  % 13. Faz 6: kayan pencere / streaming dinleyici varsayilanlari
  % ---------------------------------------------------------------------
  % Bir cerceve ~3.8 s surer (lead + 21 sembol + trail). Pencere en az bir
  % tam cerceveyi kapsamalidir; hop ise yeni pencere sıklığını belirler.
  cfg.stream.window_sec  = 5.0;
  cfg.stream.hop_sec     = 0.5;
  cfg.stream.max_packets = 0;      % 0 = sinirsiz
  cfg.stream.jsonl_out   = '';     % bos = yalnizca stdout
end

