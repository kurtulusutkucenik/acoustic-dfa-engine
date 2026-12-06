function crc = crc8(bytes)
% CRC8 - CRC-8/ATM (polinom 0x07, baslangic 0x00) ile mesaj parmak izi.
%
%   crc = crc8('SABE')        -> 0..255 arasi tamsayi
%   crc = crc8([83 65 66 69]) -> ayni sonuc
%
%   Bu deger kriptografik bir dogrulama degildir; raporlarda mesaj
%   butunlugu/parmak izi ve test karsilastirmasi icin kullanilir.
%   Referans: "123456789" icin CRC-8/ATM = 0xF4 (244).

  if nargin < 1 || isempty(bytes)
    crc = 0;
    return;
  end

  if ischar(bytes)
    bytes = double(bytes);
  else
    bytes = double(bytes(:)');
  end
  bytes = mod(round(bytes), 256);

  poly = 7;
  crc  = 0;
  for i = 1:numel(bytes)
    crc = bitxor(crc, bytes(i));
    for b = 1:8
      if bitand(crc, 128)
        crc = bitxor(bitand(crc * 2, 255), poly);
      else
        crc = bitand(crc * 2, 255);
      end
    end
  end
end
