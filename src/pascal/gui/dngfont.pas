{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: TrueType reader and glyph rasterizer
//  Pure portable Free Pascal. No FreeType, no OS font API, no GPU: the same
//  bytes produce the same pixels on every target.
//
/////////////////////////////////////////////////////////////////////////}
unit dngfont;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

type
  TMask = array of Byte;

  { Exact-area coverage accumulator. Every edge adds its signed area to the
    cells it crosses; a running sum along the row then yields coverage. }
  TRaster = class
  private
    A: array of Single;
    FW, FH, Stride: Integer;
  public
    procedure Reset(W, H: Integer);
    procedure Line(X0, Y0, X1, Y1: Single);
    procedure Quad(X0, Y0, CX, CY, X1, Y1: Single);
    procedure Resolve(out M: TMask);
  end;

  TFont = class
  private
    D: PByte;
    Size: LongInt;
    Own: array of Byte;
    TGlyf, TLoca, THmtx, TKern, TCmap: LongInt;
    CmapFmt, NumHM, KernPairs: Integer;
    LocaLong: Boolean;
    function U8(O: LongInt): Integer;
    function U16(O: LongInt): Integer;
    function S16(O: LongInt): Integer;
    function U32(O: LongInt): LongWord;
    function GlyphOfs(G: Integer; out Len: LongInt): LongInt;
    procedure Emit(R: TRaster; G: Integer; A, B, C, E, DX, DY: Single; Depth: Integer);
  public
    Upm, Ascent, Descent, XHeight, CapHeight, NumGlyphs: Integer;
    Path: AnsiString;                    { '': it is in dn }
    function Load(P: PByte; Len: LongInt): Boolean;
    function LoadFile(const Name: AnsiString): Boolean;
    function Glyph(Cp: LongWord): Integer;
    function Advance(G: Integer): Integer;
    function Kern(L, R: Integer): Integer;
    function Box(G: Integer; out X0, Y0, X1, Y1: Integer): Boolean;
    { Draws glyph G with y pointing down: (x,y) -> (x*SX+OX, OY-y*SY) }
    procedure Draw(R: TRaster; G: Integer; SX, SY, OX, OY: Single);
  end;

  TFace = (faSans, faSemi, faMono);

  PGlyphBmp = ^TGlyphBmp;
  TGlyphBmp = record
    Key: QWord;
    Left, Top, W, H: Integer;
    Mask: TMask;
  end;

{ Decodes one UTF-8 character and advances I. Malformed bytes yield U+FFFD and
  advance by one, so file names in any encoding stay visible. }
function NextCp(const S: AnsiString; var I: Integer): LongWord;

{ East Asian characters occupy two cells in monospaced text. }
function IsWide(Cp: LongWord): Boolean;
{ Cells that a character takes there: 0 for marks that stand over the one before them }
function CpWidth(Cp: LongWord): Integer;
function MonoCell(Size: Single): Integer;

procedure InitFonts;
{ Resolves a character to a concrete font: own face, wide fallback, then one of
  the system for its script, which is loaded when it is needed first. }
procedure ResolveGlyph(Face: TFace; Cp: LongWord; out FontIdx, G: Integer);
function  FontAt(Idx: Integer): TFont;
function  FontCount: Integer;
function  FaceFont(Face: TFace): TFont;
{ Stretch: how wide, in 1/32 }
function  GetGlyph(FontIdx, G: Integer; SizePx: Single; Sub: Integer; Stretch: Integer = 32): PGlyphBmp;

{ Where a font is in this program: 0 sans, 1 semibold, 2 mono, 3 for more languages }
procedure FontBytes(I: Integer; out P: Pointer; out Size: LongInt);
{ Copyright notices and licence text of the embedded fonts }
function FontLicence: AnsiString;

implementation

uses SysUtils;

{$I ../embedded_fonts.inc}

function FontLicence: AnsiString;
begin
  SetString(Result, PAnsiChar(@Font_Licence), SizeOf(Font_Licence));
end;

procedure FontBytes(I: Integer; out P: Pointer; out Size: LongInt);
begin
  case I of
    0: begin P := @Font_Sans[0]; Size := Font_Sans_Size end;
    1: begin P := @Font_Semi[0]; Size := Font_Semi_Size end;
    2: begin P := @Font_Mono[0]; Size := Font_Mono_Size end;
  else begin P := @Font_Fallback[0]; Size := Font_Fallback_Size end;
  end;
end;

function Floor0(V: Single): Integer; inline;
begin
  Result := Trunc(V);
  if Result > V then Dec(Result);
end;

{ ---- UTF-8 ------------------------------------------------------------ }

function NextCp(const S: AnsiString; var I: Integer): LongWord;
var
  B, N, K: Integer;
  C, Min: LongWord;
begin
  B := Byte(S[I]);
  Inc(I);
  if B < $80 then Exit(B);
  if (B >= $C2) and (B <= $DF) then begin N := 1; C := B and $1F; Min := $80 end
  else if (B >= $E0) and (B <= $EF) then begin N := 2; C := B and $0F; Min := $800 end
  else if (B >= $F0) and (B <= $F4) then begin N := 3; C := B and $07; Min := $10000 end
  else Exit($FFFD);
  if I + N - 1 > Length(S) then Exit($FFFD);
  for K := 0 to N - 1 do
  begin
    B := Byte(S[I + K]);
    if B and $C0 <> $80 then Exit($FFFD);
    C := (C shl 6) or LongWord(B and $3F);
  end;
  if (C < Min) or (C > $10FFFF) or ((C >= $D800) and (C <= $DFFF)) then Exit($FFFD);
  Inc(I, N);
  Result := C;
end;

function IsWide(Cp: LongWord): Boolean;
begin
  Result := (Cp >= $1100) and ((Cp <= $115F) or ((Cp >= $2E80) and (Cp <= $A4CF)) or
    ((Cp >= $AC00) and (Cp <= $D7A3)) or ((Cp >= $F900) and (Cp <= $FAFF)) or
    ((Cp >= $FE30) and (Cp <= $FE6F)) or ((Cp >= $FF00) and (Cp <= $FF60)) or
    ((Cp >= $1F300) and (Cp <= $1FAFF)) or ((Cp >= $20000) and (Cp <= $3FFFD)));
end;

{$I dngwidth.inc}

function CpWidth(Cp: LongWord): Integer;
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
  if IsWide(Cp) then Result := 2 else Result := 1;
end;

{ ---- TRaster ---------------------------------------------------------- }

procedure TRaster.Reset(W, H: Integer);
begin
  FW := W; FH := H; Stride := W + 3;
  if Length(A) < Stride * H then SetLength(A, Stride * H);
  if H > 0 then FillChar(A[0], Stride * H * SizeOf(Single), 0);
end;

procedure TRaster.Line(X0, Y0, X1, Y1: Single);
var
  Dir, DxDy, X, XN, Dy, D, XA, XB, S, F0, F1, A0, Am, A1, A2, T: Single;
  Y, YEnd, I0, I1, K, L: Integer;
begin
  if Y0 = Y1 then Exit;
  if Y0 < Y1 then Dir := 1
  else begin
    Dir := -1;
    T := X0; X0 := X1; X1 := T;
    T := Y0; Y0 := Y1; Y1 := T;
  end;
  if (Y1 <= 0) or (Y0 >= FH) then Exit;
  DxDy := (X1 - X0) / (Y1 - Y0);
  X := X0;
  if Y0 < 0 then begin X := X - Y0 * DxDy; Y0 := 0 end;
  Y := Trunc(Y0);
  YEnd := Trunc(Y1);
  if YEnd < Y1 then Inc(YEnd);
  if YEnd > FH then YEnd := FH;
  while Y < YEnd do
  begin
    L := Y * Stride;
    if Y + 1 < Y1 then Dy := Y + 1 else Dy := Y1;
    if Y > Y0 then Dy := Dy - Y else Dy := Dy - Y0;
    XN := X + DxDy * Dy;
    D := Dy * Dir;
    if X < XN then begin XA := X; XB := XN end else begin XA := XN; XB := X end;
    if XA < 0 then XA := 0;
    if XB < 0 then XB := 0;
    if XA > FW then XA := FW;
    if XB > FW then XB := FW;
    I0 := Trunc(XA);
    I1 := Trunc(XB);
    if I1 < XB then Inc(I1);
    if I1 <= I0 + 1 then
    begin
      T := 0.5 * (XA + XB) - I0;
      A[L + I0] := A[L + I0] + D - D * T;
      A[L + I0 + 1] := A[L + I0 + 1] + D * T;
    end
    else begin
      S := 1 / (XB - XA);
      F0 := XA - I0;
      A0 := 0.5 * S * (1 - F0) * (1 - F0);
      F1 := XB - I1 + 1;
      Am := 0.5 * S * F1 * F1;
      A[L + I0] := A[L + I0] + D * A0;
      if I1 = I0 + 2 then
        A[L + I0 + 1] := A[L + I0 + 1] + D * (1 - A0 - Am)
      else begin
        A1 := S * (1.5 - F0);
        A[L + I0 + 1] := A[L + I0 + 1] + D * (A1 - A0);
        for K := I0 + 2 to I1 - 2 do A[L + K] := A[L + K] + D * S;
        A2 := A1 + (I1 - I0 - 3) * S;
        A[L + I1 - 1] := A[L + I1 - 1] + D * (1 - A2 - Am);
      end;
      A[L + I1] := A[L + I1] + D * Am;
    end;
    X := XN;
    Inc(Y);
  end;
end;

procedure TRaster.Quad(X0, Y0, CX, CY, X1, Y1: Single);
var
  DX, DY, T, U, PX, PY, NX, NY: Single;
  N, I: Integer;
begin
  { flatness: deviation of a quadratic from its chord is |P0-2C+P1|/4 }
  DX := X0 - 2 * CX + X1;
  DY := Y0 - 2 * CY + Y1;
  N := 1 + Trunc(Sqrt(Sqrt(DX * DX + DY * DY) * 2.2));
  if N > 32 then N := 32;
  PX := X0; PY := Y0;
  for I := 1 to N do
  begin
    T := I / N; U := 1 - T;
    NX := U * U * X0 + 2 * U * T * CX + T * T * X1;
    NY := U * U * Y0 + 2 * U * T * CY + T * T * Y1;
    Line(PX, PY, NX, NY);
    PX := NX; PY := NY;
  end;
end;

procedure TRaster.Resolve(out M: TMask);
var
  X, Y, L, V: Integer;
  Acc: Single;
begin
  SetLength(M, FW * FH);
  for Y := 0 to FH - 1 do
  begin
    Acc := 0;
    L := Y * Stride;
    for X := 0 to FW - 1 do
    begin
      Acc := Acc + A[L + X];
      V := Round(Abs(Acc) * 255);
      if V > 255 then V := 255;
      M[Y * FW + X] := V;
    end;
  end;
end;

{ ---- TFont ------------------------------------------------------------ }

{ Every read is bounds-checked: system fallback fonts are external input. }
function TFont.U8(O: LongInt): Integer;
begin
  if (O < 0) or (O >= Size) then Result := 0 else Result := D[O];
end;

function TFont.U16(O: LongInt): Integer;
begin
  if (O < 0) or (O + 1 >= Size) then Result := 0
  else Result := (D[O] shl 8) or D[O + 1];
end;

function TFont.S16(O: LongInt): Integer;
begin
  Result := SmallInt(U16(O));
end;

function TFont.U32(O: LongInt): LongWord;
begin
  Result := (LongWord(U16(O)) shl 16) or LongWord(U16(O + 2));
end;

function TFont.LoadFile(const Name: AnsiString): Boolean;
var
  F: File;
  N, Got: LongInt;
  OldMode: Byte;
begin
  Result := False;
  Path := Name;
  OldMode := FileMode;
  FileMode := 0;
  Assign(F, Name);
  {$I-} Reset(F, 1); {$I+}
  FileMode := OldMode;
  if IOResult <> 0 then Exit;
  N := FileSize(F);
  if (N > 0) and (N < 64 * 1024 * 1024) then
  begin
    SetLength(Own, N);
    {$I-} BlockRead(F, Own[0], N, Got); {$I+}
    if (IOResult = 0) and (Got = N) then Result := Load(@Own[0], N);
  end;
  {$I-} Close(F); {$I+}
  if IOResult <> 0 then ;
end;

function TFont.Load(P: PByte; Len: LongInt): Boolean;
var
  Base, N, I, O, Sub, Best, Plat, Enc, Fmt, THead, THhea, TMaxp, TOs2: LongInt;
  Tag: LongWord;
begin
  Result := False;
  D := P; Size := Len;
  Base := 0;
  if U32(0) = $74746366 then Base := U32(12);          { 'ttcf': first face }
  if U32(Base) = $4F54544F then Exit;                  { 'OTTO': CFF outlines }
  N := U16(Base + 4);
  THead := 0; THhea := 0; TMaxp := 0; TOs2 := 0;
  TGlyf := 0; TLoca := 0; THmtx := 0; TKern := 0; TCmap := 0;
  for I := 0 to N - 1 do
  begin
    O := Base + 12 + I * 16;
    Tag := U32(O);
    case Tag of
      $68656164: THead := U32(O + 8);
      $68686561: THhea := U32(O + 8);
      $6D617870: TMaxp := U32(O + 8);
      $4F532F32: TOs2 := U32(O + 8);
      $676C7966: TGlyf := U32(O + 8);
      $6C6F6361: TLoca := U32(O + 8);
      $686D7478: THmtx := U32(O + 8);
      $6B65726E: TKern := U32(O + 8);
      $636D6170: TCmap := U32(O + 8);
    end;
  end;
  if (THead = 0) or (THhea = 0) or (TGlyf = 0) or (TLoca = 0) or (THmtx = 0) or
     (TCmap = 0) or (TMaxp = 0) then Exit;
  Upm := U16(THead + 18);
  if Upm = 0 then Exit;
  LocaLong := U16(THead + 50) <> 0;
  NumGlyphs := U16(TMaxp + 4);
  Ascent := S16(THhea + 4);
  Descent := -S16(THhea + 6);
  NumHM := U16(THhea + 34);
  if NumHM = 0 then Exit;
  XHeight := 0; CapHeight := 0;
  if (TOs2 <> 0) and (U16(TOs2) >= 2) then
  begin
    XHeight := S16(TOs2 + 86);
    CapHeight := S16(TOs2 + 88);
  end;
  if XHeight <= 0 then XHeight := Upm div 2;
  if CapHeight <= 0 then CapHeight := Upm * 7 div 10;
  Best := -1; Sub := 0;
  for I := 0 to U16(TCmap + 2) - 1 do
  begin
    O := TCmap + 4 + I * 8;
    Plat := U16(O); Enc := U16(O + 2);
    Fmt := U16(TCmap + LongInt(U32(O + 4)));
    if (Fmt = 12) and ((Plat = 0) or ((Plat = 3) and (Enc = 10))) and (Best < 2) then
    begin Best := 2; Sub := TCmap + LongInt(U32(O + 4)) end
    else if (Fmt = 4) and ((Plat = 0) or ((Plat = 3) and (Enc = 1))) and (Best < 1) then
    begin Best := 1; Sub := TCmap + LongInt(U32(O + 4)) end;
  end;
  if Best < 0 then Exit;
  TCmap := Sub;
  if Best = 2 then CmapFmt := 12 else CmapFmt := 4;
  KernPairs := 0;
  if (TKern <> 0) and (U16(TKern) = 0) and (U16(TKern + 2) > 0) and
     (U16(TKern + 8) shr 8 = 0) then
  begin
    KernPairs := U16(TKern + 10);
    Inc(TKern, 18);
  end;
  Result := True;
end;

function TFont.Glyph(Cp: LongWord): Integer;
var
  Lo, Hi, M, Seg, O, R, Start: LongInt;
begin
  Result := 0;
  if CmapFmt = 12 then
  begin
    Lo := 0; Hi := LongInt(U32(TCmap + 12)) - 1;
    while Lo <= Hi do
    begin
      M := (Lo + Hi) div 2;
      O := TCmap + 16 + M * 12;
      if Cp < U32(O) then Hi := M - 1
      else if Cp > U32(O + 4) then Lo := M + 1
      else Exit(LongInt(U32(O + 8) + Cp - U32(O)));
    end;
    Exit;
  end;
  if Cp > $FFFF then Exit;
  Seg := U16(TCmap + 6) div 2;
  Lo := 0; Hi := Seg - 1;
  while Lo < Hi do
  begin
    M := (Lo + Hi) div 2;
    if LongWord(U16(TCmap + 14 + M * 2)) < Cp then Lo := M + 1 else Hi := M;
  end;
  if Lo >= Seg then Exit;
  Start := U16(TCmap + 16 + Seg * 2 + Lo * 2);
  if (Cp < LongWord(Start)) or (Cp > LongWord(U16(TCmap + 14 + Lo * 2))) then Exit;
  O := TCmap + 16 + Seg * 6 + Lo * 2;
  R := U16(O);
  if R = 0 then
    Result := (LongInt(Cp) + S16(TCmap + 16 + Seg * 4 + Lo * 2)) and $FFFF
  else begin
    Result := U16(O + R + (LongInt(Cp) - Start) * 2);
    if Result <> 0 then
      Result := (Result + S16(TCmap + 16 + Seg * 4 + Lo * 2)) and $FFFF;
  end;
end;

function TFont.Advance(G: Integer): Integer;
begin
  if G >= NumHM then G := NumHM - 1;
  Result := U16(THmtx + G * 4);
end;

function TFont.Kern(L, R: Integer): Integer;
var
  Lo, Hi, M: Integer;
  K, V: LongWord;
begin
  Result := 0;
  if KernPairs = 0 then Exit;
  K := (LongWord(L) shl 16) or LongWord(R);
  Lo := 0; Hi := KernPairs - 1;
  while Lo <= Hi do
  begin
    M := (Lo + Hi) div 2;
    V := U32(TKern + M * 6);
    if V = K then Exit(S16(TKern + M * 6 + 4));
    if V < K then Lo := M + 1 else Hi := M - 1;
  end;
end;

function TFont.GlyphOfs(G: Integer; out Len: LongInt): LongInt;
var
  E: LongInt;
begin
  Len := 0; Result := 0;
  if (G < 0) or (G >= NumGlyphs) then Exit;
  if LocaLong then
  begin
    Result := U32(TLoca + G * 4); E := U32(TLoca + G * 4 + 4);
  end
  else begin
    Result := U16(TLoca + G * 2) * 2; E := U16(TLoca + G * 2 + 2) * 2;
  end;
  Len := E - Result;
  Result := TGlyf + Result;
end;

function TFont.Box(G: Integer; out X0, Y0, X1, Y1: Integer): Boolean;
var
  O, L: LongInt;
begin
  O := GlyphOfs(G, L);
  Result := L >= 10;
  if Result then
  begin
    X0 := S16(O + 2); Y0 := S16(O + 4); X1 := S16(O + 6); Y1 := S16(O + 8);
  end
  else begin X0 := 0; Y0 := 0; X1 := 0; Y1 := 0 end;
end;

procedure TFont.Draw(R: TRaster; G: Integer; SX, SY, OX, OY: Single);
begin
  Emit(R, G, SX, 0, 0, -SY, OX, OY, 0);
end;

{ x' = A*x + C*y + DX ; y' = B*x + E*y + DY }
procedure TFont.Emit(R: TRaster; G: Integer; A, B, C, E, DX, DY: Single; Depth: Integer);
type
  TPt = record X, Y: Single; On_: Boolean end;
var
  O, L, P, NC, NP, I, J, K, Fl, Rep, V, First, Last: LongInt;
  Flags: array of Byte;
  Pts: array of TPt;
  CX, CY, SX, SY, PX, PY, QX, QY, XX, XY, YX, YY, TX, TY, FX, FY: Single;
  HaveC: Boolean;
  Cur: TPt;
begin
  if Depth > 5 then Exit;
  O := GlyphOfs(G, L);
  if L < 10 then Exit;
  NC := S16(O);
  if NC < 0 then
  begin
    P := O + 10;
    repeat
      Fl := U16(P); K := U16(P + 2); Inc(P, 4);
      if Fl and 1 <> 0 then begin TX := S16(P); TY := S16(P + 2); Inc(P, 4) end
      else begin TX := ShortInt(U8(P)); TY := ShortInt(U8(P + 1)); Inc(P, 2) end;
      if Fl and 2 = 0 then begin TX := 0; TY := 0 end;  { point matching: unused by our fonts }
      XX := 1; XY := 0; YX := 0; YY := 1;
      if Fl and 8 <> 0 then begin XX := S16(P) / 16384; YY := XX; Inc(P, 2) end
      else if Fl and $40 <> 0 then
      begin XX := S16(P) / 16384; YY := S16(P + 2) / 16384; Inc(P, 4) end
      else if Fl and $80 <> 0 then
      begin
        XX := S16(P) / 16384; XY := S16(P + 2) / 16384;
        YX := S16(P + 4) / 16384; YY := S16(P + 6) / 16384; Inc(P, 8);
      end;
      Emit(R, K, A * XX + C * XY, B * XX + E * XY, A * YX + C * YY, B * YX + E * YY,
           A * TX + C * TY + DX, B * TX + E * TY + DY, Depth + 1);
    until (Fl and $20 = 0) or (P >= Size);
    Exit;
  end;
  if NC = 0 then Exit;
  P := O + 10;
  NP := U16(P + (NC - 1) * 2) + 1;
  P := P + NC * 2;
  P := P + 2 + U16(P);
  SetLength(Flags, NP);
  SetLength(Pts, NP);
  I := 0;
  while (I < NP) and (P < Size) do
  begin
    Fl := U8(P); Inc(P);
    Rep := 0;
    if Fl and 8 <> 0 then begin Rep := U8(P); Inc(P) end;
    while (Rep >= 0) and (I < NP) do begin Flags[I] := Fl; Inc(I); Dec(Rep) end;
  end;
  V := 0;
  for I := 0 to NP - 1 do
  begin
    Fl := Flags[I];
    if Fl and 2 <> 0 then
    begin
      if Fl and 16 <> 0 then Inc(V, U8(P)) else Dec(V, U8(P));
      Inc(P);
    end
    else if Fl and 16 = 0 then begin Inc(V, S16(P)); Inc(P, 2) end;
    Pts[I].X := V; Pts[I].On_ := Fl and 1 <> 0;
  end;
  V := 0;
  for I := 0 to NP - 1 do
  begin
    Fl := Flags[I];
    if Fl and 4 <> 0 then
    begin
      if Fl and 32 <> 0 then Inc(V, U8(P)) else Dec(V, U8(P));
      Inc(P);
    end
    else if Fl and 32 = 0 then begin Inc(V, S16(P)); Inc(P, 2) end;
    FX := Pts[I].X; FY := V;
    Pts[I].X := A * FX + C * FY + DX;
    Pts[I].Y := B * FX + E * FY + DY;
  end;
  First := 0;
  for J := 0 to NC - 1 do
  begin
    Last := U16(O + 10 + J * 2);
    if (Last >= NP) or (Last < First) then Break;
    if Pts[First].On_ then begin SX := Pts[First].X; SY := Pts[First].Y end
    else if Pts[Last].On_ then begin SX := Pts[Last].X; SY := Pts[Last].Y end
    else begin
      SX := (Pts[First].X + Pts[Last].X) / 2; SY := (Pts[First].Y + Pts[Last].Y) / 2;
    end;
    PX := SX; PY := SY; HaveC := False; CX := 0; CY := 0;
    for I := First to Last do
    begin
      Cur := Pts[I];
      if Cur.On_ then
      begin
        if HaveC then R.Quad(PX, PY, CX, CY, Cur.X, Cur.Y)
        else R.Line(PX, PY, Cur.X, Cur.Y);
        PX := Cur.X; PY := Cur.Y; HaveC := False;
      end
      else begin
        if HaveC then
        begin
          QX := (CX + Cur.X) / 2; QY := (CY + Cur.Y) / 2;
          R.Quad(PX, PY, CX, CY, QX, QY);
          PX := QX; PY := QY;
        end;
        CX := Cur.X; CY := Cur.Y; HaveC := True;
      end;
    end;
    if HaveC then R.Quad(PX, PY, CX, CY, SX, SY) else R.Line(PX, PY, SX, SY);
    First := Last + 1;
  end;
end;

{ ---- Faces, fallback, cache ------------------------------------------- }

const
  CacheSize = 8192;       { power of two }
  CacheFill = 5000;
  fiFallback = 3;
  fiSystem = 4;           { first of the lazily loaded system fonts }

var
  Fonts: array[0..63] of TFont;
  NFonts: Integer = 0;
  Cache: array[0..CacheSize - 1] of TGlyphBmp;
  CacheCount: Integer = 0;
  Rast: TRaster = nil;
  { small direct-mapped memo so repeated text skips the cmap search }
  MemoKey: array[0..1023] of LongWord;
  MemoVal: array[0..1023] of LongWord;

procedure InitFonts;
var
  I: Integer;
  procedure Add(P: PByte; L: LongInt);
  begin
    Fonts[NFonts] := TFont.Create;
    if not Fonts[NFonts].Load(P, L) then
      raise Exception.Create('embedded font is damaged');
    Inc(NFonts);
  end;
begin
  if NFonts > 0 then Exit;
  Rast := TRaster.Create;
  Add(@Font_Sans[0], Font_Sans_Size);
  Add(@Font_Semi[0], Font_Semi_Size);
  Add(@Font_Mono[0], Font_Mono_Size);
  Add(@Font_Fallback[0], Font_Fallback_Size);
  for I := 0 to High(MemoKey) do MemoKey[I] := $FFFFFFFF;
end;

{ Which fonts have the letters of a script, best first, as the names of their files without the
  ending. Outlines of the PostScript kind (.otf) are not read here. }
const
  Scripts: array[0..31] of record A, B: LongWord; Name, Files: AnsiString end = (
    (A: $0530; B: $058F; Name: 'armenian'; Files: 'segoeui|sylfaen'),
    (A: $0590; B: $05FF; Name: 'hebrew'; Files: 'segoeui|arial|liberationsans-regular'),
    (A: $0600; B: $08FF; Name: 'arabic'; Files: 'segoeui|arial|notonaskharabic-regular|notonaskharabic[wght]|geezapro'),
    (A: $0900; B: $097F; Name: 'devanagari'; Files: 'nirmala|nirmalaui|devanagari sangam mn|kohinoor'),
    (A: $0980; B: $09FF; Name: 'bengali'; Files: 'nirmala|bangla sangam mn'),
    (A: $0A00; B: $0A7F; Name: 'gurmukhi'; Files: 'nirmala|gurmukhi sangam mn'),
    (A: $0A80; B: $0AFF; Name: 'gujarati'; Files: 'nirmala|gujarati sangam mn'),
    (A: $0B00; B: $0B7F; Name: 'oriya'; Files: 'nirmala|oriya sangam mn'),
    (A: $0B80; B: $0BFF; Name: 'tamil'; Files: 'nirmala|tamil sangam mn'),
    (A: $0C00; B: $0C7F; Name: 'telugu'; Files: 'nirmala|telugu sangam mn'),
    (A: $0C80; B: $0CFF; Name: 'kannada'; Files: 'nirmala|kannada sangam mn'),
    (A: $0D00; B: $0D7F; Name: 'malayalam'; Files: 'nirmala|malayalam sangam mn'),
    (A: $0D80; B: $0DFF; Name: 'sinhala'; Files: 'nirmala|sinhala sangam mn'),
    (A: $0E00; B: $0E7F; Name: 'thai'; Files: 'leelawui|tahoma|thonburi|garuda|loma'),
    (A: $0E80; B: $0EFF; Name: 'lao'; Files: 'leelawui|lao sangam mn'),
    (A: $0F00; B: $0FFF; Name: 'tibetan'; Files: 'himalaya|kailasa'),
    (A: $1000; B: $109F; Name: 'myanmar'; Files: 'mmrtext|myanmar sangam mn'),
    (A: $10A0; B: $10FF; Name: 'georgian'; Files: 'segoeui|sylfaen'),
    (A: $1100; B: $11FF; Name: 'hangul'; Files: 'malgun|applegothic|nanumgothic|unbatang'),
    (A: $1200; B: $139F; Name: 'ethiopic'; Files: 'ebrima|kefa'),
    (A: $13A0; B: $13FF; Name: 'cherokee'; Files: 'gadugi|plantagenet cherokee'),
    (A: $1400; B: $167F; Name: 'canadianaboriginal'; Files: 'gadugi|euphemiacas'),
    (A: $1780; B: $17FF; Name: 'khmer'; Files: 'leelawui|khmer sangam mn'),
    (A: $1800; B: $18AF; Name: 'mongolian'; Files: 'monbaiti'),
    (A: $1F00; B: $1FFF; Name: ''; Files: 'segoeui|arial'),
    (A: $2000; B: $2BFF; Name: 'symbols2'; Files: 'seguisym|segoeui|apple symbols|notosanssymbols-regular'),
    (A: $2E80; B: $AABF; Name: 'cjk'; Files: 'msyh|yugothr|applegothic|hiraginosansgb|stheiti medium|wqy-microhei|wqy-zenhei|droidsansfallbackfull|droidsansfallback|uming'),
    (A: $AC00; B: $D7FF; Name: 'hangul'; Files: 'malgun|applegothic|nanumgothic|wqy-microhei|droidsansfallbackfull|unbatang'),
    (A: $FB1D; B: $FB4F; Name: 'hebrew'; Files: 'segoeui|arial'),
    (A: $FB50; B: $FEFF; Name: 'arabic'; Files: 'segoeui|arial|notonaskharabic-regular|geezapro'),
    (A: $F900; B: $FFEF; Name: 'cjk'; Files: 'msyh|yugothr|malgun|wqy-microhei|droidsansfallbackfull'),
    (A: $1F000; B: $1FBFF; Name: 'symbols2'; Files: 'seguiemj|seguisym|notoemoji-regular|notoemoji[wght]|symbola|apple symbols'));
  { letters of one width, where they are wanted, and then what has many letters }
  Even = 'cour|courier new|dejavusansmono|liberationmono-regular|notosansmono-regular';
  Many = 'segoeui|arial unicode|dejavusans|freesans|seguisym|seguihis|notosans-regular|notosans[wdth,wght]|unifont|unifont-jp|msyh|malgun';

var
  Found: array of record Name, Path: AnsiString; Idx: Integer end;    { Idx -1: not loaded, -2: of no use }
  Looked: Boolean = False;

{ The names of all fonts of this computer. Reading only the folders is quick }
procedure LookAround;
var
  N: Integer;

  procedure Folder(const D: AnsiString; Depth: Integer);
  var
    R: TSearchRec;
    X: AnsiString;
  begin
    if FindFirst(D + DirectorySeparator + '*', faAnyFile, R) <> 0 then Exit;
    repeat
      if (R.Name = '.') or (R.Name = '..') then Continue;
      if R.Attr and faDirectory <> 0 then begin if Depth > 0 then Folder(D + DirectorySeparator + R.Name, Depth - 1); Continue end;
      X := LowerCase(ExtractFileExt(R.Name));
      if (X <> '.ttf') and (X <> '.ttc') then Continue;
      if N > High(Found) then SetLength(Found, N * 2 + 256);
      Found[N].Name := LowerCase(Copy(R.Name, 1, Length(R.Name) - 4));
      Found[N].Path := D + DirectorySeparator + R.Name;
      Found[N].Idx := -1;
      Inc(N);
    until (FindNext(R) <> 0) or (N > 20000);
    FindClose(R);
  end;

begin
  Looked := True;
  N := 0;
{$IFDEF MSWINDOWS}
  Folder(GetEnvironmentVariable('SystemRoot') + '\Fonts', 0);
  Folder(GetEnvironmentVariable('LOCALAPPDATA') + '\Microsoft\Windows\Fonts', 0);
{$ELSE}
{$IFDEF DARWIN}
  Folder('/System/Library/Fonts', 1);
  Folder('/Library/Fonts', 1);
  Folder(GetEnvironmentVariable('HOME') + '/Library/Fonts', 1);
{$ELSE}
  Folder('/usr/share/fonts', 5);
  Folder('/usr/local/share/fonts', 5);
  if GetEnvironmentVariable('HOME') <> '' then
  begin
    Folder(GetEnvironmentVariable('HOME') + '/.local/share/fonts', 5);
    Folder(GetEnvironmentVariable('HOME') + '/.fonts', 3);
  end;
{$ENDIF}
{$ENDIF}
  SetLength(Found, N);
end;

procedure FromSystem(Face: TFace; Cp: LongWord; out FontIdx, G: Integer);

  function Try_(const Name: AnsiString): Boolean;
  var
    I: Integer;
    F: TFont;
  begin
    Result := False;
    for I := 0 to High(Found) do
    begin
      if Found[I].Name <> Name then Continue;
      if (Found[I].Idx = -1) and (NFonts <= High(Fonts)) then
      begin
        Found[I].Idx := -2;
        F := TFont.Create;
        if F.LoadFile(Found[I].Path) then begin Fonts[NFonts] := F; Found[I].Idx := NFonts; Inc(NFonts) end else F.Free;
      end;
      if Found[I].Idx < 0 then Continue;
      FontIdx := Found[I].Idx;
      G := Fonts[FontIdx].Glyph(Cp);
      if G <> 0 then Exit(True);
    end;
  end;

  function Any(L: AnsiString): Boolean;
  var
    P: Integer;
  begin
    while L <> '' do
    begin
      P := Pos('|', L);
      if P = 0 then P := Length(L) + 1;
      if Try_(Copy(L, 1, P - 1)) then Exit(True);
      System.Delete(L, 1, P);
    end;
    Result := False;
  end;

var
  I: Integer;
begin
  FontIdx := 0; G := 0;
  if not Looked then LookAround;
  if (Face = faMono) and (Cp < $900) then if Any(Even) then Exit;
  for I := 0 to High(Scripts) do
    with Scripts[I] do
      if (Cp >= A) and (Cp <= B) then
      begin
        if Any(Files) then Exit;
        if Name <> '' then
          if Any('notosans' + Name + '-regular|notosans' + Name + '|notosans' + Name + '[wdth,wght]|notosans' + Name + '[wght]|notoserif' + Name + '-regular|lohit-' + Name) then Exit;
      end;
  if not Any(Many) then G := 0;
end;

function FontCount: Integer;
begin
  Result := NFonts;
end;

function MonoCell(Size: Single): Integer;
var
  F: TFont;
begin
  F := Fonts[Ord(faMono)];
  Result := Round(F.Advance(F.Glyph(Ord('0'))) * Size / F.Upm);
  if Result < 1 then Result := 1;
end;

function FontAt(Idx: Integer): TFont;
begin
  Result := Fonts[Idx];
end;

function FaceFont(Face: TFace): TFont;
begin
  Result := Fonts[Ord(Face)];
end;

procedure ResolveGlyph(Face: TFace; Cp: LongWord; out FontIdx, G: Integer);
var
  K: LongWord;
  H: Integer;
begin
  K := (Cp shl 2) or LongWord(Ord(Face));
  H := (K xor (K shr 9)) and High(MemoKey);
  if MemoKey[H] = K then
  begin
    FontIdx := MemoVal[H] shr 16; G := MemoVal[H] and $FFFF;
    Exit;
  end;
  FontIdx := Ord(Face);
  G := Fonts[FontIdx].Glyph(Cp);
  if G = 0 then
  begin
    FontIdx := fiFallback;
    G := Fonts[fiFallback].Glyph(Cp);
  end;
  if (G = 0) and (Cp >= $300) then FromSystem(Face, Cp, FontIdx, G);
  if G = 0 then
  begin
    FontIdx := fiFallback;
    G := Fonts[fiFallback].Glyph($FFFD);
  end;
  MemoKey[H] := K;
  MemoVal[H] := (LongWord(FontIdx) shl 16) or LongWord(G and $FFFF);
end;

function GetGlyph(FontIdx, G: Integer; SizePx: Single; Sub, Stretch: Integer): PGlyphBmp;
var
  Key: QWord;
  H, X0, Y0, X1, Y1, L, T, R, B: Integer;
  SX, SY, XH, OX: Single;
  F: TFont;
begin
  { bit 0 set keeps a valid key distinct from an empty slot }
  Key := (QWord(Stretch) shl 48) or (QWord(FontIdx) shl 40) or (QWord(G) shl 24) or
         (QWord(Round(SizePx * 8) and $FFFF) shl 4) or QWord(Sub shl 1) or 1;
  H := Integer((Key * QWord($9E3779B1)) shr 20) and (CacheSize - 1);
  while Cache[H].Key <> 0 do
  begin
    if Cache[H].Key = Key then Exit(@Cache[H]);
    H := (H + 1) and (CacheSize - 1);
  end;
  if CacheCount >= CacheFill then
  begin
    for H := 0 to CacheSize - 1 do begin Cache[H].Key := 0; Cache[H].Mask := nil end;
    CacheCount := 0;
    H := Integer((Key * QWord($9E3779B1)) shr 20) and (CacheSize - 1);
  end;
  Inc(CacheCount);
  Result := @Cache[H];
  Result^.Key := Key;
  Result^.W := 0; Result^.H := 0; Result^.Left := 0; Result^.Top := 0;
  Result^.Mask := nil;
  F := Fonts[FontIdx];
  if not F.Box(G, X0, Y0, X1, Y1) then Exit;
  SY := SizePx / F.Upm;
  SX := SY * Stretch / 32;
  { Land the x-height exactly on the pixel grid. This is the one piece of
    hinting that matters for UI text: lower-case tops become crisp while the
    horizontal rhythm stays untouched. }
  XH := F.XHeight * SY;
  if (XH >= 3) and (XH < 24) then SY := Round(XH) / F.XHeight;
  OX := Sub / 4;
  L := Floor0(X0 * SX + OX) - 1;
  R := Floor0(X1 * SX + OX) + 2;
  T := Floor0(-Y1 * SY) - 1;
  B := Floor0(-Y0 * SY) + 2;
  if (R - L > 1024) or (B - T > 1024) then Exit;
  Rast.Reset(R - L, B - T);
  F.Draw(Rast, G, SX, SY, OX - L, -T);
  Rast.Resolve(Result^.Mask);
  Result^.Left := L; Result^.Top := T;
  Result^.W := R - L; Result^.H := B - T;
end;

end.
