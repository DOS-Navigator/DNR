{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - new names for many files at once
//
//  A pattern makes the name, then a text in it can be replaced, then the
//  letters change case. The names are shown before anything happens; the
//  renaming itself is a move, which can be taken back like any other.
//
/////////////////////////////////////////////////////////////////////////}
unit dngnames;
{$MODE OBJFPC}{$H+}

interface

uses dngfs;

type
  TLetters = (ltAsIs, ltLower, ltUpper, ltWords);
  TNaming = record
    { [N] name, [E] extension, [C] counter, [Y] [M] [D] the file's date, [P] its folder;
      [N2-5] letters 2 to 5, [N3-] from the third. The rest is taken as it is. }
    Pattern: AnsiString;
    Find, Put: AnsiString;           { Find is replaced everywhere in the name, not in the extension }
    Regular: Boolean;                { Find is a regular expression, Put may have $1 }
    Start, Step, Digits: Integer;
    Letters: TLetters;
  end;

{ '' when Nm can be a file name. The colon matters: on Windows "a:b" would
  silently write into a hidden stream of file "a". }
function  NameProblem(const Nm: AnsiString): AnsiString;
function  UsualNaming: TNaming;
{ The new names, without folder, and what is wrong with each ('' when nothing is) }
function  NewNames(const Files: TStrings_; const N: TNaming; out Wrong: TStrings_): TStrings_;
{ What a move has to do for them, in an order in which no name is taken: files that
  exchange their names go through a third one. False when nothing changes }
function  Renaming(const Files, Names: TStrings_; out From, To_: TStrings_): Boolean;

implementation

uses SysUtils, URegExpr;

function NameProblem(const Nm: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  if Trim(Nm) = '' then Exit('Type a name first.');
  if (Nm = '.') or (Nm = '..') then Exit('This name is reserved.');
  for I := 1 to Length(Nm) do
    if (Nm[I] = '/') {$IFDEF MSWINDOWS}or (Nm[I] in ['\', ':', '*', '?', '"', '<', '>', '|', #0..#31]){$ENDIF} then
      Exit('A name cannot contain ' + Nm[I]);
{$IFDEF MSWINDOWS}
  { Windows would drop them without a word }
  if Nm[Length(Nm)] in ['.', ' '] then Exit('A name cannot end with a dot or a space.');
{$ENDIF}
end;

function UsualNaming: TNaming;
begin
  Result := Default(TNaming);
  Result.Pattern := '[N].[E]';
  Result.Start := 1; Result.Step := 1; Result.Digits := 1;
end;

{ Letters A to B of S, counted as people do }
function Letters_(const S: AnsiString; A, B: Integer): AnsiString;
var
  I, N, L: Integer;
begin
  Result := '';
  I := 1; N := 0;
  while I <= Length(S) do
  begin
    L := 1;
    while (I + L <= Length(S)) and (Ord(S[I + L]) and $C0 = $80) do Inc(L);
    Inc(N);
    if (N >= A) and (N <= B) then Result := Result + Copy(S, I, L);
    Inc(I, L);
  end;
end;

function Words_(const S: AnsiString): AnsiString;
var
  I, L: Integer;
  First: Boolean;
  P: AnsiString;
begin
  Result := '';
  First := True;
  I := 1;
  while I <= Length(S) do
  begin
    L := 1;
    while (I + L <= Length(S)) and (Ord(S[I + L]) and $C0 = $80) do Inc(L);
    P := Copy(S, I, L);
    if First then P := UpperU(P) else P := LowerU(P);
    First := P[1] in [' ', '-', '_', '.', '(', '[', '+', ','];
    Result := Result + P;
    Inc(I, L);
  end;
end;

{ "3-" or "2-5" or "4" }
procedure Range(const S: AnsiString; out A, B: Integer);
var
  K: Integer;
begin
  K := Pos('-', S);
  if S = '' then begin A := 1; B := MaxInt; Exit end;
  if K = 0 then begin A := StrToIntDef(S, 0); B := A; Exit end;
  A := StrToIntDef(Copy(S, 1, K - 1), 1);
  if K = Length(S) then B := MaxInt else B := StrToIntDef(Copy(S, K + 1, MaxInt), 0);
end;

function Fill(const N: TNaming; const F: AnsiString; Num: Integer): AnsiString;
var
  Nm, Base, Ext, W, V: AnsiString;
  I, J, A, B, K: Integer;
  E: TEntry;
  Known: Boolean;
begin
  Nm := NameOf(F);
  Ext := ExtOf(Nm);
  E := Default(TEntry);
  Stat(F, E, True);
  if E.IsDir then Ext := '';
  { as it is written, not in small letters }
  if Ext <> '' then Ext := Copy(Nm, Length(Nm) - Length(Ext) + 1, MaxInt);
  Base := Nm;
  if Ext <> '' then SetLength(Base, Length(Nm) - Length(Ext) - 1);
  Result := '';
  I := 1;
  while I <= Length(N.Pattern) do
  begin
    J := 0;
    if N.Pattern[I] = '[' then J := Pos(']', N.Pattern, I);
    if J < I + 2 then begin Result := Result + N.Pattern[I]; Inc(I); Continue end;
    W := Copy(N.Pattern, I + 2, J - I - 2);
    Known := True;
    case UpCase(N.Pattern[I + 1]) of
      'N': begin Range(W, A, B); V := Letters_(Base, A, B) end;
      'E':
        begin
          Range(W, A, B);
          V := Letters_(Ext, A, B);
          { without an extension there is no dot for it either }
          if (Ext = '') and (Result <> '') and (Result[Length(Result)] = '.') then SetLength(Result, Length(Result) - 1);
        end;
      'P': begin Range(W, A, B); V := Letters_(NameOf(ParentOf(F)), A, B) end;
      'C':
        begin
          V := IntToStr(Abs(Num));
          K := StrToIntDef(W, N.Digits);
          while (Length(V) < K) and (Length(V) < 20) do V := '0' + V;
          if Num < 0 then V := '-' + V;
        end;
      'Y': if W <> '' then Known := False else V := FormatDateTime('yyyy', E.Time);
      'M': if W <> '' then Known := False else V := FormatDateTime('mm', E.Time);
      'D': if W <> '' then Known := False else V := FormatDateTime('dd', E.Time);
      'H': if W <> '' then Known := False else V := FormatDateTime('hh', E.Time);
      'I': if W <> '' then Known := False else V := FormatDateTime('nn', E.Time);
      'S': if W <> '' then Known := False else V := FormatDateTime('ss', E.Time);
    else Known := False;
    end;
    if (W <> '') and (W[1] <> '-') and not (W[1] in ['0'..'9']) then Known := False;
    if not Known then begin Result := Result + N.Pattern[I]; Inc(I); Continue end;
    Result := Result + V;
    I := J + 1;
  end;
end;

function NewNames(const Files: TStrings_; const N: TNaming; out Wrong: TStrings_): TStrings_;
var
  I, J, Num, X: Integer;
  S, Ext, Bad: AnsiString;
  R: TRegExpr;
  Order: array of Integer;

  { two of them that are the same for this system }
  function Key(I: Integer): AnsiString;
  begin
    Result := JoinPath(ParentOf(Files[I]), NewNames[I]);
  {$IFNDEF LINUX}
    Result := LowerU(Result);
  {$ENDIF}
  end;

  procedure Sort(L, H: Integer);
  var
    A, B, T: Integer;
    M: AnsiString;
  begin
    while L < H do
    begin
      A := L; B := H; M := Key(Order[(L + H) div 2]);
      repeat
        while CompareStr(Key(Order[A]), M) < 0 do Inc(A);
        while CompareStr(Key(Order[B]), M) > 0 do Dec(B);
        if A <= B then begin T := Order[A]; Order[A] := Order[B]; Order[B] := T; Inc(A); Dec(B) end;
      until A > B;
      if B - L < H - A then begin Sort(L, B); L := A end else begin Sort(A, H); H := B end;
    end;
  end;

begin
  Result := nil; Wrong := nil;
  SetLength(Result, Length(Files));
  SetLength(Wrong, Length(Files));
  Bad := '';
  R := nil;
  if N.Regular and (N.Find <> '') then
  begin
    R := TRegExpr.Create;
    try
      R.Expression := UTF8Decode(N.Find);
      R.Compile;
    except
      on E: Exception do Bad := 'The expression is not complete.';
    end;
  end;
  try
    Num := N.Start;
    for I := 0 to High(Files) do
    begin
      S := Fill(N, Files[I], Num);
      Inc(Num, N.Step);
      Ext := ExtOf(S);
      if (Ext = '') or DirExists_(Files[I]) then Ext := '' else Ext := Copy(S, Length(S) - Length(Ext), MaxInt);
      SetLength(S, Length(S) - Length(Ext));
      if (N.Find <> '') and (Bad = '') then
        if R <> nil then
          try S := UTF8Encode(R.Replace(UTF8Decode(S), UTF8Decode(N.Put), True)) except on E: Exception do Bad := 'The expression does not work here.' end
        else S := StringReplace(S, N.Find, N.Put, [rfReplaceAll]);
      case N.Letters of
        ltLower: begin S := LowerU(S); Ext := LowerU(Ext) end;
        ltUpper: begin S := UpperU(S); Ext := UpperU(Ext) end;
        ltWords: S := Words_(S);
      end;
      Result[I] := S + Ext;
      if Bad <> '' then Wrong[I] := Bad else Wrong[I] := NameProblem(Result[I]);
    end;
  finally
    R.Free;
  end;
  { the same name twice, or that of a file which is not among them }
  SetLength(Order, Length(Files));
  for I := 0 to High(Order) do Order[I] := I;
  Sort(0, High(Order));
  for I := 1 to High(Order) do
    if Key(Order[I]) = Key(Order[I - 1]) then
      for X := I - 1 to I do if Wrong[Order[X]] = '' then Wrong[Order[X]] := 'Two files would have this name.';
  for I := 0 to High(Files) do
  begin
    if (Wrong[I] <> '') or (Result[I] = NameOf(Files[I])) then Continue;
    S := JoinPath(ParentOf(Files[I]), Result[I]);
    if SameName(S, Files[I]) or not Exists(S) then Continue;
    J := 0;
    while (J <= High(Files)) and not SameName(Files[J], S) do Inc(J);
    if J > High(Files) then Wrong[I] := 'This name is already taken.';
  end;
end;

function Renaming(const Files, Names: TStrings_; out From, To_: TStrings_): Boolean;
var
  Src, Dst: TStrings_;
  Done: array of Boolean;
  I, J, N, Left, K: Integer;
  T: AnsiString;
  Free_, Went: Boolean;

  procedure Add(const A, B: AnsiString);
  begin
    SetLength(From, Length(From) + 1); From[High(From)] := A;
    SetLength(To_, Length(To_) + 1); To_[High(To_)] := B;
  end;

begin
  From := nil; To_ := nil;
  Src := Copy(Files);
  SetLength(Dst, Length(Src));
  SetLength(Done, Length(Src));
  Left := 0;
  for I := 0 to High(Src) do
  begin
    Dst[I] := JoinPath(ParentOf(Src[I]), Names[I]);
    Done[I] := Dst[I] = Src[I];
    if not Done[I] then Inc(Left);
  end;
  Result := Left > 0;
  while Left > 0 do
  begin
    Went := False;
    for I := 0 to High(Src) do
    begin
      if Done[I] then Continue;
      Free_ := True;
      if Exists(Dst[I]) then
        for J := 0 to High(Src) do
          if (J <> I) and not Done[J] and SameName(Src[J], Dst[I]) then begin Free_ := False; Break end;
      if not Free_ then Continue;
      Add(Src[I], Dst[I]);
      Done[I] := True;
      Went := True;
      Dec(Left);
    end;
    if Went then Continue;
    { a ring: one of them steps aside }
    for I := 0 to High(Src) do
    begin
      if Done[I] then Continue;
      K := 0;
      repeat
        T := Dst[I] + '.dnr-' + IntToStr(K);
        Inc(K);
        N := 0;
        while (N <= High(Dst)) and not SameName(Dst[N], T) do Inc(N);
      until not Exists(T) and (N > High(Dst));
      Add(Src[I], T);
      Src[I] := T;
      Break;
    end;
  end;
end;

end.
