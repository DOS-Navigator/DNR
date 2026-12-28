{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - what the editor would lose of a file
//
//  The editor holds lines of at most 254 letters, without tabs, blanks at their
//  ends and what ends them. It used to write what it holds: tabs became blanks,
//  long lines two, and every line got the same end. A makefile or a script did
//  not work after that.
//
//  So the file is kept as it was. A line that nobody touched is written as it
//  was, byte for byte. Others get the line end of the file, and tabs in front
//  when the file has them there.
//
/////////////////////////////////////////////////////////////////////////}
unit KeepText;
{$MODE OBJFPC}{$H+}

interface

uses Objects, SBlocks;

{ The file with this name. nil when it cannot be read }
function  KeepLoad(const Name: ShortString): Pointer;
procedure KeepStop(var H: Pointer);
{ False when it has more lines than the editor can hold, which was said then }
function  KeepFits(H: Pointer): Boolean;
{ What ends the lines of the file, or '' when it has only one }
function  KeepEnd(H: Pointer): ShortString;
{ Asks when saving would break long lines that were changed. False: do not save }
function  KeepMay(H: Pointer; Lines: PCollector): Boolean;
{ Writes the lines. LineEnd is for a file without one, or for all lines when All_ is set; Fill puts tabs in the
  place of blanks, as the option of the editor says. False: there is no H, and nothing was written }
function  KeepWrite(H: Pointer; Lines: PCollector; S: PStream; const LineEnd: ShortString; All_, Fill: Boolean): Boolean;
{ The same as bytes, also without H. Line WorkAt is Work, which is not in Lines yet; -1: there is none }
function  KeepBytes(H: Pointer; Lines: PCollector; WorkAt: LongInt; const Work: ShortString; All_: Boolean; const LineEnd: ShortString; Fill: Boolean): RawByteString;
{ The rights of this file are those of the text }
procedure KeepRights(H: Pointer; const Name: ShortString);
{ A script that may be run stays one, also when its old text became a .BAK }
procedure KeepMode(H: Pointer; const Name: ShortString);

implementation

uses
  {$IFDEF UNIX} BaseUnix, {$ENDIF}
  Drivers, Views, DnMessages, DnApp, Commands, Advance, TagMeta;

const
  Longest = 254;                         { TFileEditor.ReadBlock breaks a line there }
  MostRows = 25000;                      { ReadBlock takes no more, a collection 32760 }
  Slots = 4096;

type
  PString = Objects.PString;
  TParts = array of ShortString;

  TLine = record From, Len, Ending: LongInt; Next: LongInt; Long: Boolean end;

  TKeep = class
    Text: RawByteString;
    L: array of TLine;
    Slot: array[0..Slots - 1] of LongInt;   { the first line with such a beginning, and Next the one after it }
    Ending: ShortString;
    Tabs: Boolean;                       { it has tabs in front of its lines, more than blanks }
    HasLong: Boolean;
    Mode: LongInt;
    Rows: LongInt;                       { how many lines the editor makes of it }
    function  Parts(I: LongInt): TParts;
    function  Raw(I: LongInt): RawByteString;
    procedure Split;
    { The line that is written there, of which the editor has the Count lines from At on. -1: none }
    function  Find(Lines: PCollector; At, Expect: LongInt; out Count: LongInt): LongInt;
    function  Make(Lines: PCollector; const LineEnd: ShortString; All_, Fill: Boolean; out Broken: Boolean): RawByteString;
  end;

var
  WorkP: PString = nil;                  { see KeepBytes }
  WorkNo: LongInt = -1;

function Row(Lines: PCollector; I: LongInt): PString;
begin
  if I = WorkNo then Row := WorkP else Row := Lines^.At(I);
end;

function Text_(P: PString): ShortString;
begin
  if P = nil then Text_ := '' else Text_ := P^;
end;

procedure Trim_(var S: ShortString);
begin
  while (S <> '') and (S[Length(S)] = ' ') do Dec(S[0]);
end;

function Sum(const S: ShortString): LongInt;
var
  I: Integer;
  N: LongWord;
begin
  N := Length(S);
  for I := 1 to Length(S) do N := (N * 31 + Ord(S[I])) and $FFFFFF;
  Sum := N mod Slots;
end;

{ What ReadBlock makes of a line }
function TKeep.Parts(I: LongInt): TParts;
var
  P, N: LongInt;
  M: ShortString;

  procedure Put_;
  begin
    if N > High(Result) then SetLength(Result, N * 2 + 1);
    Trim_(M);
    Result[N] := M;
    Inc(N);
    M := '';
  end;

begin
  Result := nil; N := 0; M := '';
  for P := L[I].From to L[I].From + L[I].Len - 1 do
  begin
    if Text[P] = #9 then
      repeat M := M + ' ' until (Length(M) and 7 = 0) or (Length(M) >= Longest)
    else M := M + Text[P];
    if Length(M) >= Longest then Put_;
  end;
  Put_;
  SetLength(Result, N);
end;

function TKeep.Raw(I: LongInt): RawByteString;
begin
  Raw := Copy(Text, L[I].From, L[I].Len);
end;

procedure TKeep.Split;
var
  P, From, N, I, J, WithTab, WithBlank: LongInt;
  Q: TParts;

  procedure Line_(Ending_: LongInt);
  begin
    if N > High(L) then SetLength(L, N * 2 + 256);
    L[N].From := From; L[N].Len := P - From; L[N].Ending := Ending_;
    Inc(N);
    Inc(P, Ending_);
    From := P;
  end;

begin
  P := 1; From := 1; N := 0; WithTab := 0; WithBlank := 0;
  while P <= Length(Text) do
    if Text[P] = #10 then Line_(1)
    else if Text[P] <> #13 then Inc(P)
    else if (P < Length(Text)) and (Text[P + 1] = #10) then Line_(2)
    else Line_(1);
  Line_(0);
  SetLength(L, N);
  if L[0].Ending > 0 then Ending := Copy(Text, L[0].From + L[0].Len, L[0].Ending);
  for I := 0 to Slots - 1 do Slot[I] := -1;
  for I := N - 1 downto 0 do
  begin
    Q := Parts(I);
    L[I].Long := Length(Q) > 1;
    Inc(Rows, Length(Q));
    if L[I].Long then HasLong := True;
    J := Sum(Q[0]);
    L[I].Next := Slot[J]; Slot[J] := I;
    if L[I].Len > 0 then
      if Text[L[I].From] = #9 then Inc(WithTab)
      else if Copy(Text, L[I].From, 2) = '  ' then Inc(WithBlank);
  end;
  Tabs := WithTab > WithBlank;
end;

function TKeep.Find(Lines: PCollector; At, Expect: LongInt; out Count: LongInt): LongInt;
var
  S: ShortString;
  I, Last: LongInt;

  function Fits(I: LongInt): Boolean;
  var
    Q: TParts;
    J: Integer;
  begin
    Q := Parts(I);
    Fits := False;
    if At + Length(Q) > Lines^.Count then Exit;
    if Q[0] <> S then Exit;
    for J := 1 to High(Q) do if Q[J] <> Text_(Row(Lines, At + J)) then Exit;
    Count := Length(Q);
    Fits := True;
  end;

begin
  Count := 1;
  S := Text_(Row(Lines, At));
  Trim_(S);
  if (Expect < Length(L)) and Fits(Expect) then Exit(Expect);
  { an empty line is one like all others }
  if S = '' then Exit(-1);
  Last := -1;
  I := Slot[Sum(S)];
  while I >= 0 do
  begin
    if (I > Expect) or (Last < 0) then
      if Fits(I) then
      begin
        if I > Expect then Exit(I);
        Last := I;
      end;
    I := L[I].Next;
  end;
  Find := Last;
end;

{ Tabs in the place of blanks wherever there is room, as the editor always did it }
function Filled(const S: ShortString): RawByteString;
var
  P, N, Blank: Integer;
begin
  Result := '';
  P := 1;
  while P <= Length(S) do
  begin
    N := 0; Blank := 0;
    while (N < 8) and (P <= Length(S)) do
    begin
      Result := Result + S[P];
      if S[P] = ' ' then Inc(Blank) else Blank := 0;
      Inc(P); Inc(N);
    end;
    if (N = 8) and (Blank > 1) then
    begin
      SetLength(Result, Length(Result) - Blank);
      Result := Result + #9;
    end;
  end;
end;

function Front(const S: ShortString): Integer;
begin
  Result := 0;
  while (Result < Length(S)) and (S[Result + 1] = ' ') do Inc(Result);
end;

function TKeep.Make(Lines: PCollector; const LineEnd: ShortString; All_, Fill: Boolean; out Broken: Boolean): RawByteString;
var
  Size, At, I, J, K, N, Expect: LongInt;
  S, E: ShortString;
  R: RawByteString;
  Q: TParts;
  Whole: array of Boolean;
  Other: array of LongInt;               { the lines that are not as they were }
  Others: LongInt;

  procedure Add(const X: RawByteString);
  begin
    if X = '' then Exit;
    if Size + Length(X) > Length(Result) then SetLength(Result, (Size + Length(X)) * 2);
    Move(X[1], Result[Size + 1], Length(X));
    Inc(Size, Length(X));
  end;

begin
  Result := ''; Size := 0; Expect := 0; Broken := False;
  Whole := nil; SetLength(Whole, Length(L));
  Other := nil; SetLength(Other, Lines^.Count); Others := 0;
  E := LineEnd;
  if not All_ and (Ending <> '') then E := Ending;
  At := 0;
  while At < Lines^.Count do
  begin
    I := Find(Lines, At, Expect, N);
    R := E;
    if I >= 0 then
    begin
      Add(Raw(I));
      if not All_ and (L[I].Ending > 0) then R := Copy(Text, L[I].From + L[I].Len, L[I].Ending);
      Whole[I] := True;
      Expect := I + 1;
    end
    else begin
      Other[Others] := At; Inc(Others);
      S := Text_(Row(Lines, At));
      K := Front(S);
      { the line that was there, when it begins at the same place, says how that is written }
      if (Expect < Length(L)) and (K > 0) then
      begin
        Q := Parts(Expect);
        if Front(Q[0]) = K then
        begin
          J := L[Expect].From;
          while Text[J] in [' ', #9] do Inc(J);
          Add(Copy(Text, L[Expect].From, J - L[Expect].From));
          Delete(S, 1, K);
          K := 0;
        end;
      end;
      if Fill then Add(Filled(S))
      else begin
        if Tabs and (K >= 8) then
        begin
          Add(StringOfChar(#9, K div 8));
          Delete(S, 1, K and not 7);
        end;
        Add(S);
      end;
      { what comes next was perhaps only changed, not put in }
      if (Expect < High(L)) and (At + 1 < Lines^.Count) then
        if Find(Lines, At + 1, Expect + 1, K) = Expect + 1 then Inc(Expect);
    end;
    Inc(At, N);
    if At < Lines^.Count then Add(R);
  end;
  SetLength(Result, Size);
  if HasLong and (Others > 0) then
    for I := 0 to High(L) do
      if L[I].Long and not Whole[I] then
      begin
        Q := Parts(I);
        for J := 0 to Others - 1 do
          for K := 0 to High(Q) do
            if (Q[K] <> '') and (Q[K] = Text_(Row(Lines, Other[J]))) then begin Broken := True; Exit end;
      end;
end;

function KeepLoad(const Name: ShortString): Pointer;
var
  S: PDosStream;
  K: TKeep;
  N, At: LongInt;
{$IFDEF UNIX}
  St: Stat;
{$ENDIF}
begin
  KeepLoad := nil;
  S := New(PDosStream, Init(Name, stOpenRead));
  if S^.Status = stOK then
  begin
    K := TKeep.Create;
    SetLength(K.Text, S^.GetSize);
    At := 0;
    while (At < Length(K.Text)) and (S^.Status = stOK) do
    begin
      N := Length(K.Text) - At;
      if N > 32768 then N := 32768;
      S^.Read(K.Text[At + 1], N);
      Inc(At, N);
    end;
    K.Mode := -1;
{$IFDEF UNIX}
    if FpFStat(S^.Handle, St) = 0 then K.Mode := St.st_mode and &7777;
{$ENDIF}
    if S^.Status = stOK then begin K.Split; KeepLoad := K end else K.Free;
  end;
  Dispose(S, Done);
end;

procedure KeepStop(var H: Pointer);
begin
  TKeep(H).Free;
  H := nil;
end;

function KeepFits(H: Pointer): Boolean;
var
  N, M: ShortString;
begin
  Result := (H = nil) or (TKeep(H).Rows <= MostRows);
  if Result then Exit;
  with TKeep(H) do Str(Rows - Ord(L[High(L)].Len = 0), N); Str(MostRows, M);
  MessageBox(^C + Tr('This file has ' + N + ' lines,', 'В этом файле строк: ' + N + ',') + ^M^C +
    Tr('and this editor takes ' + M + '.', 'а редактор вмещает ' + M + '.') + ^M^C +
    Tr('The window (dn --gui) can edit it.', 'Его можно изменить в окне (dn --gui).'), nil, mfError + mfOKButton);
end;

function KeepEnd(H: Pointer): ShortString;
begin
  if H = nil then KeepEnd := '' else KeepEnd := TKeep(H).Ending;
end;

function KeepMay(H: Pointer; Lines: PCollector): Boolean;
var
  Broken: Boolean;
begin
  KeepMay := True;
  if (H = nil) or not TKeep(H).HasLong then Exit;
  TKeep(H).Make(Lines, #10, False, False, Broken);
  if Broken then
    KeepMay := MessageBox(^C + Tr('You changed a line that is longer than 254 letters.', 'Изменена строка длиннее 254 символов.') + ^M^C +
      Tr('Saving breaks it into several lines.', 'При записи она будет разбита на несколько строк.') + ^M^C +
      Tr('Save it anyway?', 'Всё равно записать?'), nil, mfWarning + mfOKCancel) = cmOK;
end;

function KeepWrite(H: Pointer; Lines: PCollector; S: PStream; const LineEnd: ShortString; All_, Fill: Boolean): Boolean;
var
  X: RawByteString;
  Broken: Boolean;
  At, N: LongInt;
begin
  KeepWrite := H <> nil;
  if H = nil then Exit;
  X := TKeep(H).Make(Lines, LineEnd, All_, Fill, Broken);
  At := 0;
  while (At < Length(X)) and (S^.Status = stOK) do
  begin
    N := Length(X) - At;
    if N > 32768 then N := 32768;
    S^.Write(X[At + 1], N);
    Inc(At, N);
  end;
end;

function KeepBytes(H: Pointer; Lines: PCollector; WorkAt: LongInt; const Work: ShortString; All_: Boolean; const LineEnd: ShortString; Fill: Boolean): RawByteString;
var
  K: TKeep;
  Broken: Boolean;
begin
  K := TKeep(H);
  if H = nil then begin K := TKeep.Create; K.Split end;
  WorkP := @Work;
  WorkNo := WorkAt;
  Result := K.Make(Lines, LineEnd, All_, Fill, Broken);
  WorkNo := -1;
  if H = nil then K.Free;
end;

procedure KeepRights(H: Pointer; const Name: ShortString);
{$IFDEF UNIX}
var
  St: Stat;
{$ENDIF}
begin
{$IFDEF UNIX}
  if H = nil then Exit;
  if FpStat(RawByteString(Name), St) = 0 then TKeep(H).Mode := St.st_mode and &7777 else TKeep(H).Mode := -1;
{$ENDIF}
end;

procedure KeepMode(H: Pointer; const Name: ShortString);
begin
{$IFDEF UNIX}
  if (H <> nil) and (TKeep(H).Mode >= 0) then FpChmod(RawByteString(Name), TKeep(H).Mode);
{$ENDIF}
end;

end.