function txt = compact_sequence(symbols)
% COMPACT_SEQUENCE - Sembol dizisini run-length formatinda ozetler.
%
%   txt = compact_sequence('SSSNAAAA') -> 'S x3 | N x1 | A x4'
%
%   Uzun cerceve dizilerini konsolda okunabilir hale getirir.

  if isempty(symbols)
    txt = '(empty)';
    return;
  end

  symbols = char(symbols);
  parts = {};
  i = 1;
  n = numel(symbols);

  while i <= n
    j = i;
    while j + 1 <= n && symbols(j+1) == symbols(i)
      j = j + 1;
    end
    parts{end+1} = sprintf('%c x%d', symbols(i), j - i + 1); %#ok<AGROW>
    i = j + 1;
  end

  txt = strjoin(parts, ' | ');
end
