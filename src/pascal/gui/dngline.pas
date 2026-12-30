{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: one line of text in any alphabet
//
//  Most text needs none of this: each character is one glyph, one after the
//  other. Arabic letters change with their neighbours and run from right to
//  left, and in Hindi several letters become one sign. For such a line dn asks
//  the engine, which is dn in a process of its own (dngpdf.pas), and
//  tools/bundle/office/src/text.rs there has the rules. A line is asked for
//  once and remembered.
//
//  Places in a line are bytes from 0, distances are pixels.
//
/////////////////////////////////////////////////////////////////////////}
unit dngline;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfont;

type
  { X: where the pen is, Stretch: in 1/32 }
  TPlacedGlyph = record Font, G, At_, Stretch: Integer; X, Up: Single end;
  { The letters from byte A to B, and where they are }
  TCluster = record A, B: Integer; X0, X1: Single; Rtl: Boolean end;
  TLine = record
    S: AnsiString;
    Face: TFace;
    Size: Single;
    G: array of TPlacedGlyph;
    C: array of TCluster;        { in the order of the text }
    W: Single;
  end;
  PLine = ^TLine;
  TPart = record X0, X1: Single end;
  TParts = array of TPart;

{ This text needs the engine }
function  Special(const S: AnsiString): Boolean;
function  SpecialCp(Cp: LongWord): Boolean;
{ How it is drawn; nil: as any other text, because it is, or because the engine does not answer }
function  LineOf(Face: TFace; Size: Single; const S: AnsiString): PLine;
{ Where the caret is before byte P }
function  LineCaret(const L: TLine; P: Integer): Single;
{ The byte before which a click at X puts the caret }
function  LineHit(const L: TLine; X: Single): Integer;
{ What the bytes from A to B cover, which can be several pieces }
function  LineParts(const L: TLine; A, B: Integer): TParts;
procedure LineEnd;

implementation

uses SysUtils, Math, dngfs, dngpdf, dngtext;

const
  Kept = 512;                { a power of two }
  Longest = 6000;            { a longer line stays as it is }

var
  Engine: TPdfDoc = nil;
  Lines: array[0..Kept - 1] of PLine;
  Told: array of Boolean;    { the engine has this font }
  Broken: Integer = 0;

function SpecialCp(Cp: LongWord): Boolean;
begin
  if Cp < $590 then Exit(False);
  Result := (Cp < $10A0) or (Cp >= $1200) and (Cp < $1D00) and (Cp <> $13A0) or (Cp = $200D) or (Cp = $200E) or (Cp = $200F) or
    (Cp >= $202A) and (Cp <= $202E) or (Cp >= $2066) and (Cp <= $2069) or (Cp >= $A800) and (Cp < $AC00) or
    (Cp >= $FB1D) and (Cp < $FE00) or (Cp = $FE0F) or (Cp >= $FE70) and (Cp < $FEFF) or (Cp >= $10800) and (Cp < $12000) or
    (Cp >= $1E800) and (Cp < $1F000) or (Cp >= $1F3FB) and (Cp <= $1F3FF);
end;

function Special(const S: AnsiString): Boolean;
var
  I: Integer;
begin
  Result := False;
  I := 1;
  while I <= Length(S) do
  begin
    { the first letters that need it begin with this byte }
    if S[I] < #$D6 then begin Inc(I); Continue end;
    if SpecialCp(NextCp(S, I)) then Exit(True);
  end;
end;

{ Letters whose strokes meet, or that hang on one line, so that a gap between two would be seen }
function Joined(Cp: LongWord): Boolean;
begin
  Result := (Cp >= $600) and (Cp < $780) or (Cp >= $7C0) and (Cp < $A80) or (Cp >= $1800) and (Cp < $18B0) or
            (Cp >= $FB50) and (Cp < $FE00) or (Cp >= $FE70) and (Cp < $FEFF);
end;

function Tell(F: Integer): Boolean;
var
  R: RawByteString;
  N: AnsiString;
begin
  if (F <= High(Told)) and Told[F] then Exit(True);
  N := FontAt(F).Path;
  if N = '' then N := 'own ' + IntToStr(F) else N := Plain_(N);
  Result := Engine.Ask(['text-font', IntToStr(F), N], R);
  if not Result then Exit;
  if F > High(Told) then SetLength(Told, F + 1);
  Told[F] := True;
end;

function Number(const S: RawByteString; var P: Integer): Integer;
var
  Minus: Boolean;
begin
  Result := 0;
  Minus := (P <= Length(S)) and (S[P] = '-');
  if Minus then Inc(P);
  while (P <= Length(S)) and (S[P] in ['0'..'9']) do begin Result := Result * 10 + Ord(S[P]) - 48; Inc(P) end;
  Inc(P);
  if Minus then Result := -Result;
end;

function Make(var L: TLine): Boolean;
var
  Parts: AnsiString;
  R: RawByteString;
  I, J, K, P, N, F, G, Last, First, Cell, Cells: Integer;
  Cp: LongWord;
  Wide, X, Is_, Want, Scale, Off: Single;
  Raw: array of record F, G, At_, Wide, DX, DY, Lev: Integer end;
  Start: array of Boolean;
  Join: Boolean;
  T: TCluster;
begin
  Result := False;
  if Engine = nil then Engine := TPdfDoc.Create;
  if Engine.Gone then
  begin
    { something in a text ended it: the next one gets another engine, but not for ever }
    Inc(Broken);
    if Broken > 5 then Exit;
    FreeAndNil(Engine);
    Told := nil;
    Engine := TPdfDoc.Create;
  end;
  { a mark takes the font of what it stands on }
  Parts := ''; Last := -1; I := 1;
  while I <= Length(L.S) do
  begin
    J := I;
    Cp := NextCp(L.S, I);
    if (Last < 0) or (CpWidth(Cp) > 0) then ResolveGlyph(L.Face, Cp, F, G) else F := Last;
    if (F <> Last) and (Last >= 0) then Parts := Parts + IntToStr(Last) + ' ' + IntToStr(J - 1) + ' ';
    if F <> Last then if not Tell(F) then Exit;
    Last := F;
  end;
  Parts := Parts + IntToStr(Last) + ' ' + IntToStr(Length(L.S));
  if not Engine.Ask(['text-line', '0', Parts, L.S], R) then Exit;
  Raw := nil; N := 0; P := 1;
  SetLength(Start, Length(L.S) + 1);
  for I := 0 to High(Start) do Start[I] := False;
  while P < Length(R) do
  begin
    if N > High(Raw) then SetLength(Raw, N * 2 + 32);
    with Raw[N] do
    begin
      F := Number(R, P); G := Number(R, P); At_ := Number(R, P); Wide := Number(R, P);
      DX := Number(R, P); DY := Number(R, P); Lev := Number(R, P);
      if (At_ < 0) or (At_ >= Length(L.S)) or (F < 0) or (F >= FontCount) then Exit;
      Start[At_] := True;
    end;
    Inc(N);
  end;
  if L.Face = faMono then Cell := MonoCell(L.Size) else Cell := 0;
  SetLength(L.G, N); SetLength(L.C, N);
  I := 0; K := 0; X := 0;
  while I < N do
  begin
    { the glyphs of one group of letters }
    First := I; Wide := 0;
    Scale := L.Size / FontAt(Raw[I].F).Upm;
    while (I < N) and (Raw[I].At_ = Raw[First].At_) do begin Wide := Wide + Raw[I].Wide * Scale; Inc(I) end;
    with L.C[K] do
    begin
      A := Raw[First].At_; B := A + 1;
      while (B < Length(L.S)) and not Start[B] do Inc(B);
      Rtl := Odd(Raw[First].Lev);
    end;
    Is_ := Wide; Off := 0; Want := 1;
    if Cell > 0 then
    begin
      { it fills its cells: what is joined by getting wider or narrower, others stand in the middle }
      Cells := 0; J := L.C[K].A + 1; Join := False;
      while J <= L.C[K].B do begin Cp := NextCp(L.S, J); Inc(Cells, CpWidth(Cp)); Join := Join or Joined(Cp) end;
      Is_ := Cells * Cell;
      if Wide > 0 then
        if (Wide > Is_) or Join then Want := EnsureRange(Is_ / Wide, 0.4, 1.7);
      if not Join then Off := (Is_ - Wide * Want) / 2;
    end;
    L.C[K].X0 := X; L.C[K].X1 := X + Is_;
    Wide := X + Off;
    for J := First to I - 1 do
    begin
      L.G[J].Font := Raw[J].F; L.G[J].G := Raw[J].G; L.G[J].At_ := Raw[J].At_;
      L.G[J].Stretch := Round(Want * 32);
      L.G[J].X := Wide + Raw[J].DX * Scale * Want; L.G[J].Up := Raw[J].DY * Scale;
      Wide := Wide + Raw[J].Wide * Scale * Want;
    end;
    X := X + Is_;
    Inc(K);
  end;
  SetLength(L.C, K);
  L.W := X;
  { in the order of the text }
  for I := 1 to K - 1 do
  begin
    J := I;
    while (J > 0) and (L.C[J - 1].A > L.C[J].A) do begin T := L.C[J]; L.C[J] := L.C[J - 1]; L.C[J - 1] := T; Dec(J) end;
  end;
  Result := K > 0;
end;

function LineOf(Face: TFace; Size: Single; const S: AnsiString): PLine;
var
  H: LongWord;
  I: Integer;
begin
  Result := nil;
  if (Length(S) > Longest) or not PdfHere or not Special(S) or not ValidUtf8(S) then Exit;
  H := 5381 + Ord(Face) + LongWord(Round(Size * 8)) * 31;
  for I := 1 to Length(S) do H := LongWord((QWord(H) * 33 + Ord(S[I])) and $FFFFFFFF);
  I := (H xor (H shr 13)) and (Kept - 1);
  if Lines[I] <> nil then
    if (Lines[I]^.S = S) and (Lines[I]^.Face = Face) and (Lines[I]^.Size = Size) then
    begin
      if Lines[I]^.C <> nil then Result := Lines[I];
      Exit;
    end
    else begin Dispose(Lines[I]); Lines[I] := nil end;
  New(Lines[I]);
  Lines[I]^.S := S; Lines[I]^.Face := Face; Lines[I]^.Size := Size;
  { one that failed is remembered as well }
  if Make(Lines[I]^) then Result := Lines[I] else Lines[I]^.C := nil;
end;

function LineCaret(const L: TLine; P: Integer): Single;
var
  I, J, N, Q: Integer;
begin
  if P >= Length(L.S) then
  begin
    { after the last letter }
    with L.C[High(L.C)] do if Rtl then Result := X0 else Result := X1;
    Exit;
  end;
  I := High(L.C);
  while (I > 0) and (L.C[I].A > P) do Dec(I);
  with L.C[I] do
  begin
    { several letters can be one glyph: the caret takes even steps over it }
    N := 0; Q := 0; J := A;
    while J < B do begin if J < P then Inc(Q); Inc(N); J := NextLetter(L.S, J) end;
    if N = 0 then N := 1;
    if Rtl then Result := X1 - (X1 - X0) * Q / N else Result := X0 + (X1 - X0) * Q / N;
  end;
end;

function LineHit(const L: TLine; X: Single): Integer;
var
  I, J, N, Q: Integer;
  Part: Single;
begin
  if X <= 0 then X := 0.01;
  if X >= L.W then X := L.W - 0.01;
  for I := 0 to High(L.C) do
    with L.C[I] do
      if (X >= X0) and (X < X1) then
      begin
        N := 0; J := A;
        while J < B do begin Inc(N); J := NextLetter(L.S, J) end;
        Part := (X - X0) / (X1 - X0);
        if Rtl then Part := 1 - Part;
        Q := Round(Part * N);
        Result := A;
        while (Q > 0) and (Result < B) do begin Result := NextLetter(L.S, Result); Dec(Q) end;
        if Result > B then Result := B;
        Exit;
      end;
  Result := Length(L.S);
end;

function LineParts(const L: TLine; A, B: Integer): TParts;
var
  I, J, N: Integer;
  P, Q, T: Single;
begin
  Result := nil; N := 0;
  for I := 0 to High(L.C) do
  begin
    if (L.C[I].B <= A) or (L.C[I].A >= B) then Continue;
    P := L.C[I].X0; Q := L.C[I].X1;
    if A > L.C[I].A then if L.C[I].Rtl then Q := LineCaret(L, A) else P := LineCaret(L, A);
    if B < L.C[I].B then if L.C[I].Rtl then P := LineCaret(L, B) else Q := LineCaret(L, B);
    if P > Q then begin T := P; P := Q; Q := T end;
    { what touches is one piece }
    J := N - 1;
    while (J >= 0) and (Abs(Result[J].X1 - P) > 0.6) and (Abs(Result[J].X0 - Q) > 0.6) do Dec(J);
    if J >= 0 then
    begin
      if P < Result[J].X0 then Result[J].X0 := P;
      if Q > Result[J].X1 then Result[J].X1 := Q;
      Continue;
    end;
    SetLength(Result, N + 1);
    Result[N].X0 := P; Result[N].X1 := Q;
    Inc(N);
  end;
end;

procedure LineEnd;
begin
  FreeAndNil(Engine);
  Told := nil;
end;

finalization
  LineEnd;
end.