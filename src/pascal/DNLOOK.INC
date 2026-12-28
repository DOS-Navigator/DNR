{ What a cell of the screen can show beyond the 256 characters of a PC: any character, with the
  marks that belong to it, and any colour. Included by DNPLAT.PAS. A cell keeps a number (Ext of
  CellRec in OBJECTS.PAS), and this table knows what the number means. }

type
  TLook = record
    Text: string[39];
    Fg, Bg: LongWord;
    Style: Byte;
    Part: Byte;                         { 0: one cell. 1: the left half of a wide one; the right half, 2, has the next number }
    Next: Word;                         { another one with the same sum }
  end;
  TLooks = array of TLook;

const
  LookSums = 8191;

var
  UsualLooks: LongInt = 65000;          { fewer for a test, DNR_LOOKS }
  MostLooks: LongInt = 65000;           { pictures take some }
  LookedLast: LongInt = -10000;         { when they were forgotten }
  Looks: TLooks;
  LookCount: LongInt = 1;               { 0 is none }
  LookFirst: array[0..LookSums - 1] of Word;

{$I gui/dngwidth.inc}

function PlatWide(Cp: LongWord): Boolean;
begin
  PlatWide := (Cp >= $1100) and ((Cp <= $115F) or ((Cp >= $2E80) and (Cp <= $A4CF)) or ((Cp >= $AC00) and (Cp <= $D7A3)) or
    ((Cp >= $F900) and (Cp <= $FAFF)) or ((Cp >= $FE30) and (Cp <= $FE6F)) or ((Cp >= $FF00) and (Cp <= $FF60)) or
    ((Cp >= $1F300) and (Cp <= $1FAFF)) or ((Cp >= $20000) and (Cp <= $3FFFD)));
end;

function PlatWidth(Cp: LongWord): Integer;
var
  A, B, M: Integer;
begin
  if Cp < $300 then Exit(1);
  A := 0; B := High(NoWidth);
  while A <= B do
  begin
    M := (A + B) div 2;
    if Cp < NoWidth[M][0] then B := M - 1
    else if Cp > NoWidth[M][1] then A := M + 1
    else Exit(0);
  end;
  if PlatWide(Cp) then PlatWidth := 2 else PlatWidth := 1;
end;

function PlatUpper(Cp: LongWord): LongWord;
begin
  PlatUpper := Cp;
  case Cp of
    $61..$7A, $E0..$F6, $F8..$FE, $3B1..$3C1, $3C3..$3CB, $430..$44F: PlatUpper := Cp - 32;
    $FF: PlatUpper := $178;
    $100..$130, $132..$137, $14A..$177, $460..$481, $48A..$4BF, $4D0..$52F: PlatUpper := Cp and not 1;
    $139..$148, $179..$17E, $4C1..$4CE: if not Odd(Cp) then PlatUpper := Cp - 1;
    $3C2: PlatUpper := $3A3;
    $3AC: PlatUpper := $386;
    $3AD..$3AF: PlatUpper := Cp - 37;
    $3CC: PlatUpper := $38C;
    $3CD, $3CE: PlatUpper := Cp - 63;
    $450..$45F: PlatUpper := Cp - 80;
  end;
end;

function PlatLower(Cp: LongWord): LongWord;
begin
  PlatLower := Cp;
  case Cp of
    $41..$5A, $C0..$D6, $D8..$DE, $391..$3A1, $3A3..$3AB, $410..$42F: PlatLower := Cp + 32;
    $178: PlatLower := $FF;
    $100..$12F, $132..$137, $14A..$177, $460..$481, $48A..$4BF, $4D0..$52F: PlatLower := Cp or 1;
    $139..$148, $179..$17E, $4C1..$4CE: if Odd(Cp) then PlatLower := Cp + 1;
    $386: PlatLower := $3AC;
    $388..$38A: PlatLower := Cp + 37;
    $38C: PlatLower := $3CC;
    $38E, $38F: PlatLower := Cp + 63;
    $400..$40F: PlatLower := Cp + 80;
  end;
end;

{ How many bytes the character at P has, 0 when this is not UTF-8. Left: bytes that are there.
  Cut: it would go on, but the text ends }
function OneChar(P: PByte; Left: LongInt; out Cp: LongWord; out Cut: Boolean): Integer;
var
  N, I: Integer;
  Low: LongWord;
begin
  Cut := False; Cp := P[0];
  case P[0] of
    $00..$7F: Exit(1);
    $C2..$DF: begin N := 2; Cp := Cp and $1F; Low := $80 end;
    $E0..$EF: begin N := 3; Cp := Cp and $0F; Low := $800 end;
    $F0..$F4: begin N := 4; Cp := Cp and $07; Low := $10000 end;
  else Exit(0);
  end;
  for I := 1 to N - 1 do
  begin
    if I >= Left then begin Cut := True; Exit(0) end;
    if P[I] and $C0 <> $80 then Exit(0);
    Cp := Cp shl 6 or P[I] and $3F;
  end;
  if (Cp < Low) or (Cp > $10FFFF) or (Cp >= $D800) and (Cp < $E000) then Exit(0);
  OneChar := N;
end;

{ Texts of dn itself are in the code page of the screen, and names of files and most other things
  that come from outside are UTF-8. Both meet in the same strings, so each run of bytes from 128 on
  tells what it is: Russian words and lines of a frame are hardly ever right as UTF-8, and where
  they could be, this looks for bytes that no word has there. }
function PlatIsUtf8(P: PChar; Len: LongInt; out Bytes: LongInt): Boolean;
var
  I, N: LongInt;
  Cp: LongWord;
  Cut, Sure: Boolean;
  Q: PByte;
begin
  PlatIsUtf8 := False;
  Q := PByte(P);
  Bytes := 0;
  while (Bytes < Len) and (Q[Bytes] >= 128) do Inc(Bytes);
  Sure := False; I := 0;
  while I < Bytes do
  begin
    N := OneChar(Q + I, Bytes - I, Cp, Cut);
    if N = 0 then
    begin
      { a name that was cut to fit }
      if Cut and Sure and (Bytes = Len) then Break;
      Exit;
    end;
    case N of
      2: if (Q[I] = $CD) or (Q[I] = $C4) and (Q[I + 1] in [$B3, $B4, $BF]) then Exit else Sure := True;
      { in the other code page these are Russian words, and here nothing that dn writes }
      3: if not PlatUseCP866 or (Q[I + 1] >= $B0) or (Q[I + 2] >= $B0) or (Q[I + 1] < $A0) or (Q[I + 2] < $A0) then Sure := True;
    else Sure := True;
    end;
    Inc(I, N);
  end;
  PlatIsUtf8 := Sure;
end;

{ The character of the screen that looks like this, or #0 }
function PlatToPage(Cp: LongWord): Char;
var
  I: Integer;
begin
  if (Cp >= 32) and (Cp < 127) then Exit(Chr(Cp));
  if (Cp >= 160) and (Cp < $10000) then
    for I := 128 to 255 do
      if Word(DosByteToWideChar(I)) = Cp then Exit(Chr(I));
  PlatToPage := #0;
end;

function PlatLook(const Text: ShortString; Fg, Bg: LongWord; Style: Byte; Wide: Boolean): Word;
var
  S: LongWord;
  I, N: LongInt;
begin
  S := Fg * 31 + Bg * 7 + Style * 3 + Ord(Wide);
  for I := 1 to Length(Text) do S := LongWord((QWord(S) * 33 + Ord(Text[I])) and $FFFFFFFF);
  S := S mod LookSums;
  N := LookFirst[S];
  while N <> 0 do
  begin
    if (Looks[N].Fg = Fg) and (Looks[N].Bg = Bg) and (Looks[N].Style = Style) and (Looks[N].Part = Ord(Wide)) and (Looks[N].Text = Text) then Exit(N);
    N := Looks[N].Next;
  end;
  if LookCount > MostLooks then begin PlatLooksLost := True; Exit(0) end;
  if Looks = nil then
  begin
    UsualLooks := StrToIntDef(SysUtils.GetEnvironmentVariable('DNR_LOOKS'), UsualLooks);
    if UsualLooks < MostLooks then MostLooks := UsualLooks;
  end;
  if LookCount + 2 > Length(Looks) then SetLength(Looks, Length(Looks) * 2 + 256);
  N := LookCount;
  Looks[N].Text := Text; Looks[N].Fg := Fg; Looks[N].Bg := Bg; Looks[N].Style := Style; Looks[N].Part := Ord(Wide);
  Looks[N].Next := LookFirst[S];
  LookFirst[S] := N;
  Inc(LookCount);
  if Wide then
  begin
    Looks[N + 1] := Looks[N];
    Looks[N + 1].Part := 2; Looks[N + 1].Next := 0;
    Inc(LookCount);
  end;
  PlatLook := N;
end;

procedure PlatForgetLooks;
begin
  LookCount := 1;
  FillChar(LookFirst, SizeOf(LookFirst), 0);
  { the numbers will mean something else }
  if ShadowBuf <> nil then FillChar(ShadowBuf^, ShadowCells * SizeOf(LongWord), $FF);
  PlatLooksLost := False;
  LookedLast := PlatGetTickMs and $3FFFFFFF;
end;

{ They have to be forgotten now. One screen that has too many would ask for it again and again }
function PlatLooksFull: Boolean;
begin
  PlatLooksFull := PlatLooksLost and (Abs(LongInt(PlatGetTickMs and $3FFFFFFF) - LookedLast) > 1000);
end;

{ Bytes of UTF-8 into cells, as many as there is Room for. The answer is how many cells these are }
function PlatPutUtf8(D: PPlatCells; P: PChar; Len, Room: LongInt; Attr: Byte): LongInt;
var
  I, N, W, At_: LongInt;
  Cp: LongWord;
  Cut: Boolean;
  A: LongWord;
  T: ShortString;
  C: Char;
begin
  I := 0; At_ := 0;
  A := LongWord(Attr) shl 8;
  while I < Len do
  begin
    N := OneChar(PByte(P) + I, Len - I, Cp, Cut);
    if N = 0 then Break;
    SetString(T, P + I, N);
    Inc(I, N);
    W := PlatWidth(Cp);
    { the marks that stand on it }
    while I < Len do
    begin
      N := OneChar(PByte(P) + I, Len - I, Cp, Cut);
      if (N = 0) or (Cp < 128) or (PlatWidth(Cp) > 0) then Break;
      if Length(T) + N <= 39 then T := T + Copy(String(P + I), 1, N);
      Inc(I, N);
    end;
    OneChar(@T[1], Length(T), Cp, Cut);
    if Cp < 32 then begin T := ' '; Cp := 32 end;
    if W = 0 then
    begin
      { a mark with nothing below it, or a sign that is not to be seen }
      W := 1;
      if (Cp >= $200B) and (Cp <= $206F) or (Cp = $FEFF) or (Cp = $AD) then T := ' ' else T := ' ' + T;
      Cp := 32;
    end;
    if At_ + W > Room then Break;
    C := PlatToPage(Cp);
    if (C <> #0) and (W = 1) and (Length(T) = Length(PlatUtf8(Cp))) then D^[At_] := A or Ord(C)
    else begin
      if C = #0 then C := '?';
      N := PlatLook(T, PlatNoColour, PlatNoColour, 0, W = 2);
      D^[At_] := LongWord(N) shl 16 or A or Ord(C);
      if W = 2 then if N = 0 then D^[At_ + 1] := A or 32 else D^[At_ + 1] := LongWord(N + 1) shl 16 or A or 32;
    end;
    Inc(At_, W);
  end;
  PlatPutUtf8 := At_;
end;

{ This cell has a character of the table, and not one of a PC or part of a picture }
function HasLook(Cell: LongWord): Boolean; inline;
begin
  HasLook := (Cell shr 16 <> 0) and (LongInt(Cell shr 16) < LookCount);
end;

{ What is seen in cell Idx of a screen W wide: half of a wide character is nothing }
function CellHere(Buf: PPlatCells; Idx, W: LongInt): LongWord;
var
  N: LongInt;
begin
  Result := Buf^[Idx];
  N := Result shr 16;
  if N = 0 then Exit;
  if PicOf(Result) <> 0 then Exit;
  if N >= LookCount then Exit(Result and $FFFF);
  case Looks[N].Part of
    1: if ((Idx + 1) mod W = 0) or (LongInt(Buf^[Idx + 1] shr 16) <> N + 1) then Result := Result and $FF00 or 32;
    2: if (Idx mod W = 0) or (LongInt(Buf^[Idx - 1] shr 16) <> N - 1) then Result := Result and $FF00 or 32;
  end;
end;

function PlatUtf8(Cp: LongWord): ShortString;
begin
  if Cp < $80 then PlatUtf8 := Chr(Cp)
  else if Cp < $800 then PlatUtf8 := Chr($C0 or Cp shr 6) + Chr($80 or Cp and 63)
  else if Cp < $10000 then PlatUtf8 := Chr($E0 or Cp shr 12) + Chr($80 or Cp shr 6 and 63) + Chr($80 or Cp and 63)
  else PlatUtf8 := Chr($F0 or Cp shr 18 and 7) + Chr($80 or Cp shr 12 and 63) + Chr($80 or Cp shr 6 and 63) + Chr($80 or Cp and 63);
end;

{ The sequence for the colours of cell Cell, which has a look }
function LookSeq(Cell: LongWord): ShortString;
const
  ToAnsi: array[0..7] of Byte = (0, 4, 2, 6, 1, 5, 3, 7);
var
  S: ShortString;

  procedure Add(V: LongWord);
  var
    X: ShortString;
  begin
    Str(V, X);
    S := S + ';' + X;
  end;

  procedure Colour(C: LongWord; Own: Byte; Base: Integer);
  begin
    if (C <> PlatNoColour) and (PlatColours > 256) then
    begin
      Add(Base + 8); Add(2); Add(C shr 16 and 255); Add(C shr 8 and 255); Add(C and 255);
      Exit;
    end;
    if (C <> PlatNoColour) and (PlatColours = 256) then
    begin
      Add(Base + 8); Add(5); Add(Close256(C shr 16 and 255, C shr 8 and 255, C and 255));
      Exit;
    end;
    if C <> PlatNoColour then Own := Close16(C shr 16 and 255, C shr 8 and 255, C and 255);
    if Own < 8 then Add(Base + ToAnsi[Own]) else Add(Base + 60 + ToAnsi[Own - 8]);
  end;

begin
  S := #27'[0';
  with Looks[Cell shr 16] do
  begin
    if Style and platBold <> 0 then Add(1);
    if Style and platDim <> 0 then Add(2);
    if Style and platItalic <> 0 then Add(3);
    if Style and platUnder <> 0 then Add(4);
    if Style and platStrike <> 0 then Add(9);
    { where there is a shadow or something is chosen the cell has got another colour }
    Colour(Fg, Byte(Cell shr 8) and 15, 30);
    Colour(Bg, Byte(Cell shr 8) shr 4, 40);
  end;
  LookSeq := S + 'm';
end;

{ True: the terminal may think that it has another width, and has to be told where to go on }
function LookOdd(Cell: LongWord): Boolean;
var
  Cp: LongWord;
  Cut: Boolean;
begin
  with Looks[Cell shr 16] do
    LookOdd := (Part = 1) or (Length(Text) > 0) and (OneChar(@Text[1], Length(Text), Cp, Cut) <> Length(Text)) or (Cp >= $590) and (Cp < $2000);
end;