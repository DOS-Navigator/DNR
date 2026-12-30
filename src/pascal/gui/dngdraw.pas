{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: software canvas
//  Anti-aliased shapes, soft shadows, text and vector icons drawn into a
//  plain 32-bit pixel array. Nothing here touches the OS or a GPU.
//
/////////////////////////////////////////////////////////////////////////}
unit dngdraw;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfont;

type
  TColor = LongWord;  { $AARRGGBB }

  TRect = record X, Y, W, H: Integer end;

  TIcon = (icNone, icFolder, icFolderUp, icFile, icText, icCode, icImage, icAudio,
           icVideo, icArchive, icExe, icDoc, icLink, icDrive, icHome, icDesktop,
           icDownload, icSearch, icCheck, icChevron, icUp, icDown, icClose, icWarn,
           icInfo, icCopy, icMove, icTrash, icPencil, icTerminal, icCompass, icEye,
           icClock, icPlus, icKey, icMail, icClip, icStar, icReply,
           icPlay, icPause, icPrev, icNext, icList, icRepeat, icMixed, icLoud,
           icCalendar, icBox, icTicked, icPerson, icBell, icGift, icBefore, icBranch, icCompare, icScript);

  TFit = (fitEnd, fitMiddle);

  TCanvas = class
  private
    CX0, CY0, CX1, CY1, Org: Integer;    { Org: where the used part begins in Pix }
    procedure Span(X0, X1, Y: Integer; C: TColor);
    procedure MaskAt(const M: TMask; MW, MH, X, Y: Integer; C: TColor);
  public
    W, H: Integer;                       { of the part that is used, see View }
    FW, FH: Integer;                     { of everything }
    Pix: array of LongWord;
    procedure Resize(AW, AH: Integer);
    { From now on only R exists, with its own corner at 0, 0 }
    procedure View(const R: TRect);
    procedure Full;
    procedure Clip(const R: TRect);
    procedure NoClip;
    function  Clipped: TRect;
    procedure Fill(X, Y, AW, AH: Integer; C: TColor);
    procedure FillV(X, Y, AW, AH: Integer; C0, C1: TColor);
    procedure Round(X, Y, AW, AH: Integer; R: Single; C: TColor);
    procedure Frame(X, Y, AW, AH: Integer; R, Thick: Single; C: TColor);
    procedure Shadow(X, Y, AW, AH: Integer; R, Blur, DY: Single; Alpha: Integer);
    procedure Seg(X0, Y0, X1, Y1, Thick: Single; C: TColor);
    function  Text(Face: TFace; Size: Single; X, Y: Single; const S: AnsiString; C: TColor;
                   Tab: Boolean = False): Single;
    { The same with a colour for each byte }
    procedure Inks(Face: TFace; Size: Single; X, Y: Single; const S: AnsiString; const C: array of TColor);
    procedure Icon(I: TIcon; X, Y, Size: Integer; C: TColor);
    { A picture of SW x SH pixels without transparent ones, stretched to AW x AH }
    procedure Picture(const Src: array of LongWord; SW, SH, X, Y, AW, AH: Integer);
    { The same for making it smaller, slower and without steps }
    procedure Smooth(const Src: array of LongWord; SW, SH, X, Y, AW, AH: Integer);
    function  SavePng(const Name: AnsiString): Boolean;
  end;

function RectOf(X, Y, W, H: Integer): TRect;
function InRect(const R: TRect; X, Y: Integer): Boolean;
function Mix(A, B: TColor; T: Integer): TColor;           { T: 0..255 toward B }
function WithAlpha(C: TColor; A: Integer): TColor;
{ WCAG relative-contrast ratio of two opaque colours. }
function Contrast(A, B: TColor): Double;

function TextW(Face: TFace; Size: Single; const S: AnsiString; Tab: Boolean = False): Single;
{ Where the caret is before byte P, from 0 }
function CaretX(Face: TFace; Size: Single; const S: AnsiString; P: Integer): Single;
{ Shortens S with an ellipsis so it fits MaxW. fitMiddle keeps the tail, so a
  long file name never hides its extension. }
function FitText(Face: TFace; Size: Single; const S: AnsiString; MaxW: Single; How: TFit): AnsiString;

implementation

uses SysUtils, dngline;

const
  Ellipsis = #$E2#$80#$A6;

var
  ToLin: array[0..255] of LongWord;
  FromLin: array[0..4095] of Byte;

procedure InitGamma;
var
  I: Integer;
begin
  { Blending text at gamma ~1.45 balances stem weight between light-on-dark and
    dark-on-light, so every theme reads at the same optical weight. }
  for I := 0 to 255 do ToLin[I] := System.Round(Exp(Ln((I + 0.0001) / 255) * 1.45) * 4095);
  for I := 0 to 4095 do FromLin[I] := System.Round(Exp(Ln((I + 0.0001) / 4095) / 1.45) * 255);
end;

function RectOf(X, Y, W, H: Integer): TRect;
begin
  Result.X := X; Result.Y := Y; Result.W := W; Result.H := H;
end;

function InRect(const R: TRect; X, Y: Integer): Boolean;
begin
  Result := (X >= R.X) and (Y >= R.Y) and (X < R.X + R.W) and (Y < R.Y + R.H);
end;

function Mix(A, B: TColor; T: Integer): TColor;
var
  I, S: Integer;
  VA, VB: LongInt;
begin
  Result := 0;
  for I := 0 to 3 do
  begin
    S := I * 8;
    VA := (A shr S) and 255; VB := (B shr S) and 255;
    Result := Result or (LongWord(VA + (VB - VA) * T div 255) shl S);
  end;
end;

function WithAlpha(C: TColor; A: Integer): TColor;
begin
  Result := (C and $FFFFFF) or (LongWord(A) shl 24);
end;

function Contrast(A, B: TColor): Double;
  function Lum(C: TColor): Double;
    function Ch(V: Integer): Double;
    begin
      Result := V / 255;
      if Result <= 0.03928 then Result := Result / 12.92
      else Result := Exp(Ln((Result + 0.055) / 1.055) * 2.4);
    end;
  begin
    Result := 0.2126 * Ch((C shr 16) and 255) + 0.7152 * Ch((C shr 8) and 255) +
              0.0722 * Ch(C and 255);
  end;
var
  X, Y, T: Double;
begin
  X := Lum(A); Y := Lum(B);
  if X < Y then begin T := X; X := Y; Y := T end;
  Result := (X + 0.05) / (Y + 0.05);
end;

procedure Blend(var D: LongWord; C: TColor; A: LongWord); inline;
var
  I: LongWord;
begin
  if A = 0 then Exit;
  if A >= 255 then begin D := C or $FF000000; Exit end;
  Inc(A, A shr 7);
  I := 256 - A;
  D := $FF000000 or
       ((((D and $FF00FF) * I + (C and $FF00FF) * A) shr 8) and $FF00FF) or
       ((((D and $00FF00) * I + (C and $00FF00) * A) shr 8) and $00FF00);
end;

{ ---- Canvas ------------------------------------------------------------ }

procedure TCanvas.Resize(AW, AH: Integer);
begin
  if AW < 1 then AW := 1;
  if AH < 1 then AH := 1;
  FW := AW; FH := AH;
  SetLength(Pix, FW * FH);
  Full;
end;

procedure TCanvas.Full;
begin
  Org := 0; W := FW; H := FH;
  NoClip;
end;

procedure TCanvas.View(const R: TRect);
begin
  Full;
  if (R.W <= 0) or (R.H <= 0) or (R.X < 0) or (R.Y < 0) or (R.X + R.W > FW) or (R.Y + R.H > FH) then Exit;
  Org := R.Y * FW + R.X; W := R.W; H := R.H;
  NoClip;
end;

procedure TCanvas.Clip(const R: TRect);
begin
  NoClip;
  if R.X > CX0 then CX0 := R.X;
  if R.Y > CY0 then CY0 := R.Y;
  if R.X + R.W < CX1 then CX1 := R.X + R.W;
  if R.Y + R.H < CY1 then CY1 := R.Y + R.H;
end;

procedure TCanvas.NoClip;
begin
  CX0 := 0; CY0 := 0; CX1 := W; CY1 := H;
end;

function TCanvas.Clipped: TRect;
begin
  Result := RectOf(CX0, CY0, CX1 - CX0, CY1 - CY0);
end;

procedure TCanvas.Span(X0, X1, Y: Integer; C: TColor);
var
  I: Integer;
  A: LongWord;
begin
  if (Y < CY0) or (Y >= CY1) then Exit;
  if X0 < CX0 then X0 := CX0;
  if X1 > CX1 then X1 := CX1;
  if X1 <= X0 then Exit;
  A := C shr 24;
  if A = 255 then FillDWord(Pix[Org + Y * FW + X0], X1 - X0, C)
  else for I := Org + Y * FW + X0 to Org + Y * FW + X1 - 1 do Blend(Pix[I], C, A);
end;

procedure TCanvas.Picture(const Src: array of LongWord; SW, SH, X, Y, AW, AH: Integer);
var
  I, J, X0, X1, R: Integer;
  D: PLongWord;
begin
  if (SW <= 0) or (SH <= 0) or (AW <= 0) or (AH <= 0) or (Length(Src) < SW * SH) then Exit;
  X0 := X; X1 := X + AW;
  if X0 < CX0 then X0 := CX0;
  if X1 > CX1 then X1 := CX1;
  if X0 >= X1 then Exit;
  for J := Y to Y + AH - 1 do
  begin
    if (J < CY0) or (J >= CY1) then Continue;
    D := @Pix[Org + J * FW + X0];
    if (AW = SW) and (AH = SH) then
    begin
      Move(Src[(J - Y) * SW + X0 - X], D^, (X1 - X0) * 4);
      Continue;
    end;
    R := Int64(J - Y) * SH div AH * SW;
    for I := X0 - X to X1 - X - 1 do
    begin
      D^ := Src[R + Int64(I) * SW div AW];
      Inc(D);
    end;
  end;
end;

procedure TCanvas.Smooth(const Src: array of LongWord; SW, SH, X, Y, AW, AH: Integer);
var
  I, J, U, V, U0, U1, V0, V1, N, R, G, B: Integer;
  P: LongWord;
begin
  if (AW >= SW) or (AH >= SH) then begin Picture(Src, SW, SH, X, Y, AW, AH); Exit end;
  if (AW <= 0) or (AH <= 0) or (Length(Src) < SW * SH) then Exit;
  for J := 0 to AH - 1 do
  begin
    if (Y + J < CY0) or (Y + J >= CY1) then Continue;
    V0 := Int64(J) * SH div AH; V1 := Int64(J + 1) * SH div AH;
    for I := 0 to AW - 1 do
    begin
      if (X + I < CX0) or (X + I >= CX1) then Continue;
      U0 := Int64(I) * SW div AW; U1 := Int64(I + 1) * SW div AW;
      { one source pixel more on each side hides the steps between whole numbers }
      if U1 < SW then Inc(U1);
      N := 0; R := 0; G := 0; B := 0;
      for V := V0 to V1 do
        if V < SH then
          for U := U0 to U1 - 1 do
          begin
            P := Src[V * SW + U];
            Inc(R, (P shr 16) and 255); Inc(G, (P shr 8) and 255); Inc(B, P and 255);
            Inc(N);
          end;
      Pix[Org + (Y + J) * FW + X + I] := $FF000000 or LongWord(R div N) shl 16 or LongWord(G div N) shl 8 or LongWord(B div N);
    end;
  end;
end;

procedure TCanvas.Fill(X, Y, AW, AH: Integer; C: TColor);
var
  J: Integer;
begin
  for J := Y to Y + AH - 1 do Span(X, X + AW, J, C);
end;

procedure TCanvas.FillV(X, Y, AW, AH: Integer; C0, C1: TColor);
var
  J: Integer;
begin
  for J := 0 to AH - 1 do Span(X, X + AW, Y + J, Mix(C0, C1, J * 255 div AH));
end;

{ Signed distance from a pixel centre to a rounded rectangle's edge. }
function BoxDist(PX, PY, CX, CY, HW, HH, R: Single): Single; inline;
var
  QX, QY, M: Single;
begin
  QX := Abs(PX - CX) - HW + R;
  QY := Abs(PY - CY) - HH + R;
  if QX > QY then M := QX else M := QY;
  if M > 0 then M := 0;
  if QX < 0 then QX := 0;
  if QY < 0 then QY := 0;
  Result := Sqrt(QX * QX + QY * QY) + M - R;
end;

procedure TCanvas.Round(X, Y, AW, AH: Integer; R: Single; C: TColor);
var
  I, J, K, RI, YY: Integer;
  D: Single;
  A: LongWord;
begin
  if (AW <= 0) or (AH <= 0) then Exit;
  if R > AW / 2 then R := AW / 2;
  if R > AH / 2 then R := AH / 2;
  if R < 0.5 then begin Fill(X, Y, AW, AH, C); Exit end;
  RI := Trunc(R) + 1;
  A := C shr 24;
  for J := 0 to AH - 1 do
  begin
    YY := Y + J;
    if (YY < CY0) or (YY >= CY1) then Continue;
    if (J >= RI) and (J < AH - RI) then begin Span(X, X + AW, YY, C); Continue end;
    for K := 0 to 1 do
      for I := 0 to RI - 1 do
      begin
        if K = 0 then YY := X + I else YY := X + AW - 1 - I;
        if (YY < CX0) or (YY >= CX1) then Continue;
        if (K = 1) and (AW - 1 - I < RI) then Continue;
        D := 0.5 - BoxDist(YY + 0.5, Y + J + 0.5, X + AW / 2, Y + AH / 2, AW / 2, AH / 2, R);
        if D <= 0 then Continue;
        if D > 1 then D := 1;
        Blend(Pix[Org + (Y + J) * FW + YY], C, System.Round(A * D));
      end;
    Span(X + RI, X + AW - RI, Y + J, C);
  end;
end;

procedure TCanvas.Frame(X, Y, AW, AH: Integer; R, Thick: Single; C: TColor);
var
  I, J, RI, T: Integer;
  D: Single;
  A: LongWord;

  procedure Dot(PX, PY: Integer);
  begin
    if (PX < CX0) or (PX >= CX1) or (PY < CY0) or (PY >= CY1) then Exit;
    D := BoxDist(PX + 0.5, PY + 0.5, X + AW / 2, Y + AH / 2, AW / 2, AH / 2, R);
    D := 0.5 + Thick / 2 - Abs(D + Thick / 2);
    if D <= 0 then Exit;
    if D > 1 then D := 1;
    Blend(Pix[Org + PY * FW + PX], C, System.Round(A * D));
  end;

begin
  if (AW <= 0) or (AH <= 0) then Exit;
  A := C shr 24;
  T := Trunc(Thick + 0.99);
  RI := Trunc(R) + 1;
  if RI < T then RI := T;
  for J := 0 to AH - 1 do
    if (J < RI) or (J >= AH - RI) then
      for I := 0 to AW - 1 do
      begin
        if (I >= RI) and (I < AW - RI) and (J >= T) and (J < AH - T) then Continue;
        Dot(X + I, Y + J);
      end
    else
      for I := 0 to T - 1 do begin Dot(X + I, Y + J); Dot(X + AW - 1 - I, Y + J) end;
end;

procedure TCanvas.Shadow(X, Y, AW, AH: Integer; R, Blur, DY: Single; Alpha: Integer);
var
  I, J, B, X0, X1: Integer;
  D: Single;
begin
  B := Trunc(Blur) + 1;
  X0 := X - B; X1 := X + AW + B;
  if X0 < CX0 then X0 := CX0;
  if X1 > CX1 then X1 := CX1;
  for J := Y - B + Trunc(DY) to Y + AH + B + Trunc(DY) do
  begin
    if (J < CY0) or (J >= CY1) then Continue;
    for I := X0 to X1 - 1 do
    begin
      { the covered interior is painted over by the caller }
      if (I > X + R) and (I < X + AW - R) and (J > Y + R) and (J < Y + AH - R) then Continue;
      D := 1 - (BoxDist(I + 0.5, J + 0.5 - DY, X + AW / 2, Y + AH / 2,
                        AW / 2, AH / 2, R) + Blur * 0.25) / (Blur * 1.25);
      if D <= 0 then Continue;
      if D > 1 then D := 1;
      Blend(Pix[Org + J * FW + I], $FF000000, System.Round(Alpha * D * D * (3 - 2 * D)));
    end;
  end;
end;

function SegDist(PX, PY, X0, Y0, X1, Y1: Single): Single; inline;
var
  DX, DY, L, T: Single;
begin
  DX := X1 - X0; DY := Y1 - Y0;
  L := DX * DX + DY * DY;
  if L > 0 then T := ((PX - X0) * DX + (PY - Y0) * DY) / L else T := 0;
  if T < 0 then T := 0 else if T > 1 then T := 1;
  DX := PX - X0 - T * DX; DY := PY - Y0 - T * DY;
  Result := DX * DX + DY * DY;
end;

procedure TCanvas.Seg(X0, Y0, X1, Y1, Thick: Single; C: TColor);
var
  I, J, AX, AY, BX, BY: Integer;
  D: Single;
  A: LongWord;
begin
  A := C shr 24;
  if X0 < X1 then begin AX := Trunc(X0 - Thick) - 1; BX := Trunc(X1 + Thick) + 1 end
  else begin AX := Trunc(X1 - Thick) - 1; BX := Trunc(X0 + Thick) + 1 end;
  if Y0 < Y1 then begin AY := Trunc(Y0 - Thick) - 1; BY := Trunc(Y1 + Thick) + 1 end
  else begin AY := Trunc(Y1 - Thick) - 1; BY := Trunc(Y0 + Thick) + 1 end;
  if AX < CX0 then AX := CX0;
  if AY < CY0 then AY := CY0;
  if BX >= CX1 then BX := CX1 - 1;
  if BY >= CY1 then BY := CY1 - 1;
  for J := AY to BY do
    for I := AX to BX do
    begin
      D := 0.5 + Thick / 2 - Sqrt(SegDist(I + 0.5, J + 0.5, X0, Y0, X1, Y1));
      if D <= 0 then Continue;
      if D > 1 then D := 1;
      Blend(Pix[Org + J * FW + I], C, System.Round(A * D));
    end;
end;

procedure TCanvas.MaskAt(const M: TMask; MW, MH, X, Y: Integer; C: TColor);
var
  I, J, I0, I1, J0, J1: Integer;
  A, CA, LR, LG, LB, D, N: LongWord;
  P: PLongWord;
begin
  I0 := 0; J0 := 0; I1 := MW; J1 := MH;
  if X < CX0 then I0 := CX0 - X;
  if Y < CY0 then J0 := CY0 - Y;
  if X + I1 > CX1 then I1 := CX1 - X;
  if Y + J1 > CY1 then J1 := CY1 - Y;
  if (I0 >= I1) or (J0 >= J1) then Exit;
  CA := C shr 24;
  LR := ToLin[(C shr 16) and 255]; LG := ToLin[(C shr 8) and 255]; LB := ToLin[C and 255];
  for J := J0 to J1 - 1 do
  begin
    P := @Pix[Org + (Y + J) * FW + X + I0];
    for I := I0 to I1 - 1 do
    begin
      A := M[J * MW + I];
      if A <> 0 then
      begin
        if CA <> 255 then A := A * CA div 255;
        if A = 255 then P^ := C
        else begin
          Inc(A, A shr 7);
          N := 256 - A;
          D := P^;
          P^ := $FF000000 or
            (LongWord(FromLin[(ToLin[(D shr 16) and 255] * N + LR * A) shr 8]) shl 16) or
            (LongWord(FromLin[(ToLin[(D shr 8) and 255] * N + LG * A) shr 8]) shl 8) or
             LongWord(FromLin[(ToLin[D and 255] * N + LB * A) shr 8]);
        end;
      end;
      Inc(P);
    end;
  end;
end;

{ ---- Text --------------------------------------------------------------- }

{ A line that the engine has laid out. Ink: one colour, or one for each byte }
procedure DrawLine(Canvas: TCanvas; const L: TLine; Left, Y: Single; const Ink: array of TColor);
var
  I, Q, IX: Integer;
  B: PGlyphBmp;
  C: TColor;
begin
  C := Ink[0];
  for I := 0 to High(L.G) do
    with L.G[I] do
    begin
      { X alone would be that of the glyph here }
      Q := System.Round((Left + L.G[I].X) * 4);
      if L.Face = faMono then Q := System.Round(Left + L.G[I].X) * 4;
      IX := Q div 4;
      Q := Q - IX * 4;
      if Q < 0 then begin Inc(Q, 4); Dec(IX) end;
      if (IX >= Canvas.CX1 + L.Size) or (IX <= Canvas.CX0 - L.Size * 3) then Continue;
      if (High(Ink) > 0) and (At_ <= High(Ink)) then C := Ink[At_];
      B := GetGlyph(Font, G, L.Size, Q, Stretch);
      if B^.W > 0 then Canvas.MaskAt(B^.Mask, B^.W, B^.H, IX + B^.Left, System.Round(Y - Up) + B^.Top, C);
    end;
end;

function Walk(Canvas: TCanvas; Face: TFace; Size: Single; X, Y: Single; const S: AnsiString;
              C: TColor; Tab: Boolean): Single;
var
  I, FI, G, PrevG, PrevF, Cell, Q, IX: Integer;
  Cp: LongWord;
  F: TFont;
  Adv, Pen, DigitW: Single;
  B: PGlyphBmp;
  L: PLine;
begin
  L := LineOf(Face, Size, S);
  if L <> nil then
  begin
    if Canvas <> nil then DrawLine(Canvas, L^, X, Y, [C]);
    Exit(L^.W);
  end;
  Pen := X;
  PrevG := 0; PrevF := -1;
  if Face = faMono then Cell := MonoCell(Size) else Cell := 0;
  DigitW := 0;
  if Tab and (Cell = 0) then
  begin
    F := FaceFont(Face);
    DigitW := F.Advance(F.Glyph(Ord('0'))) * Size / F.Upm;
  end;
  I := 1;
  while I <= Length(S) do
  begin
    Cp := NextCp(S, I);
    if Cp < 32 then Cp := 32;
    ResolveGlyph(Face, Cp, FI, G);
    F := FontAt(FI);
    if CpWidth(Cp) = 0 then Adv := 0
    else if Cell > 0 then
    begin
      Adv := Cell;
      if IsWide(Cp) then Adv := Cell * 2;
    end
    else begin
      Adv := F.Advance(G) * Size / F.Upm;
      if (PrevF = FI) and not Tab then Pen := Pen + F.Kern(PrevG, G) * Size / F.Upm;
    end;
    if Canvas <> nil then
    begin
      if (DigitW > 0) and (Cp >= Ord('0')) and (Cp <= Ord('9')) then
        Q := System.Round((Pen + (DigitW - Adv) / 2) * 4)
      else Q := System.Round(Pen * 4);
      IX := Q div 4;
      Q := Q - IX * 4;
      if Q < 0 then begin Inc(Q, 4); Dec(IX) end;
      if Cell > 0 then Q := 0;
      if (Cp <> 32) and (IX < Canvas.CX1) and (IX > Canvas.CX0 - Size * 3) then
      begin
        B := GetGlyph(FI, G, Size, Q);
        if B^.W > 0 then
          Canvas.MaskAt(B^.Mask, B^.W, B^.H, IX + B^.Left, System.Round(Y) + B^.Top, C);
      end;
    end;
    if (DigitW > 0) and (Cp >= Ord('0')) and (Cp <= Ord('9')) then Adv := DigitW;
    Pen := Pen + Adv;
    PrevG := G; PrevF := FI;
  end;
  Result := Pen - X;
end;

function TCanvas.Text(Face: TFace; Size: Single; X, Y: Single; const S: AnsiString; C: TColor;
                      Tab: Boolean): Single;
begin
  Result := Walk(Self, Face, Size, X, Y, S, C, Tab);
end;

function TextW(Face: TFace; Size: Single; const S: AnsiString; Tab: Boolean): Single;
begin
  Result := Walk(nil, Face, Size, 0, 0, S, 0, Tab);
end;

function CaretX(Face: TFace; Size: Single; const S: AnsiString; P: Integer): Single;
var
  L: PLine;
begin
  L := LineOf(Face, Size, S);
  if L <> nil then Result := LineCaret(L^, P) else Result := TextW(Face, Size, Copy(S, 1, P));
end;

procedure TCanvas.Inks(Face: TFace; Size: Single; X, Y: Single; const S: AnsiString; const C: array of TColor);
var
  L: PLine;
  I, J: Integer;
begin
  L := LineOf(Face, Size, S);
  if L <> nil then begin DrawLine(Self, L^, X, Y, C); Exit end;
  I := 0;
  while I < Length(S) do
  begin
    J := I + 1;
    while (J < Length(S)) and ((C[J] = C[I]) or (Ord(S[J + 1]) and $C0 = $80)) do Inc(J);
    X := X + Text(Face, Size, X, Y, Copy(S, I + 1, J - I), C[I]);
    I := J;
  end;
end;

function FitText(Face: TFace; Size: Single; const S: AnsiString; MaxW: Single; How: TFit): AnsiString;
var
  Ofs: array of Integer;
  N, I, Lo, Hi, M, Tail: Integer;

  function Cut(Keep: Integer): AnsiString;
  var
    T: Integer;
  begin
    if How = fitEnd then Exit(Copy(S, 1, Ofs[Keep] - 1) + Ellipsis);
    T := Keep div 3;
    if T < Tail then T := Tail;
    if T > Keep then T := Keep;
    Result := Copy(S, 1, Ofs[Keep - T] - 1) + Ellipsis + Copy(S, Ofs[N - T], MaxInt);
  end;

begin
  if TextW(Face, Size, S) <= MaxW then Exit(S);
  SetLength(Ofs, Length(S) + 1);
  N := 0; I := 1;
  while I <= Length(S) do begin Ofs[N] := I; Inc(N); NextCp(S, I) end;
  Ofs[N] := Length(S) + 1;
  { keep a short extension whole }
  Tail := 0;
  for I := N - 1 downto 1 do
    if S[Ofs[I]] = '.' then begin if N - I <= 6 then Tail := N - I + 2; Break end;
  Lo := 0; Hi := N - 1;
  while Lo < Hi do
  begin
    M := (Lo + Hi + 1) div 2;
    if TextW(Face, Size, Cut(M)) <= MaxW then Lo := M else Hi := M - 1;
  end;
  if Lo = 0 then Result := '' else Result := Cut(Lo);
end;

{ ---- Icons ---------------------------------------------------------------
  24x24 grid, 1.7-unit round strokes. M/L/H/V/Q/Z as in SVG (absolute),
  O cx cy r = circle, R x y w h r = rounded rectangle, F = fill what follows. }

const
  IconPath: array[TIcon] of AnsiString = (
    '',
    'F M3 7 Q3 5 5 5 L9 5 Q9.8 5 10.3 5.6 L11.8 7.4 L19 7.4 Q21 7.4 21 9.4 L21 17.2 Q21 19.2 19 19.2 L5 19.2 Q3 19.2 3 17.2 Z',
    'M12 19 L12 6 M6.5 11.5 L12 6 L17.5 11.5',
    'M6 4 L13.5 4 L18 8.5 L18 20 L6 20 Z M13.5 4 L13.5 8.5 L18 8.5',
    'M6 4 L13.5 4 L18 8.5 L18 20 L6 20 Z M9 11 L15 11 M9 13.8 L15 13.8 M9 16.6 L13 16.6',
    'M8.5 7 L3.5 12 L8.5 17 M15.5 7 L20.5 12 L15.5 17 M13.4 5.5 L10.6 18.5',
    'R3.5 5 17 14 2 O8.6 9.8 1.5 M4 17 L9.5 12.8 L12.6 15.4 L16 12 L20.3 16',
    'M9 17.5 L9 6 L18 4.2 L18 15.6 O6.7 17.5 2.3 O15.7 15.6 2.3',
    'R3.5 5.5 17 13 2 F M10 9 L15 12 L10 15 Z',
    'R4 4.5 16 15 2 M12 4.5 L12 7 M12 9 L12 11 R10.4 12.6 3.2 3.4 0.8',
    'R3.5 5 17 14 2 M3.5 9 L20.5 9 M8.5 12 L11 14 L8.5 16 M13 16 L16 16',
    'M5 4.5 L10.5 4.5 Q12 4.5 12 6 L12 19.5 Q12 18.3 10.5 18.3 L5 18.3 Z M19 4.5 L13.5 4.5 Q12 4.5 12 6 M12 19.5 Q12 18.3 13.5 18.3 L19 18.3 L19 4.5',
    'M9.8 14.2 L14.2 9.8 M11 7.2 L13 5.2 Q15.8 3 18.4 5.6 Q21 8.2 18.8 11 L16.8 13 M13 16.8 L11 18.8 Q8.2 21 5.6 18.4 Q3 15.8 5.2 13 L7.2 11',
    'R3.5 7 17 10 2 M7 13.6 L12 13.6 O16.8 13.6 0.5',
    'M3.8 11.6 L12 4.5 L20.2 11.6 M6 10 L6 19.4 L10 19.4 L10 14.4 L14 14.4 L14 19.4 L18 19.4 L18 10',
    'R3.5 5 17 11 2 M12 16 L12 19.5 M8.5 19.5 L15.5 19.5',
    'M12 4.5 L12 14.5 M7.5 10.5 L12 15 L16.5 10.5 M4.5 19 L19.5 19',
    'O10.6 10.6 5.8 M15 15 L20 20',
    'M5 12.6 L9.8 17.2 L19 7.2',
    'M9.5 6 L15.5 12 L9.5 18',
    'M6 15 L12 9 L18 15',
    'M6 9 L12 15 L18 9',
    'M6.5 6.5 L17.5 17.5 M17.5 6.5 L6.5 17.5',
    'M12 4.2 L21 19.6 L3 19.6 Z M12 10 L12 14.2 O12 16.8 0.4',
    'O12 12 8.3 M12 11.2 L12 16 O12 8.2 0.4',
    'R8.5 8.5 11.5 11.5 2 M5.5 15.5 Q4 15.5 4 14 L4 5.5 Q4 4 5.5 4 L14 4 Q15.5 4 15.5 5.5',
    'M4 12 L19.5 12 M14 6.5 L19.5 12 L14 17.5',
    'M4.5 7 L19.5 7 M9 7 L9 4.5 L15 4.5 L15 7 M6.5 7 L7.4 19.5 L16.6 19.5 L17.5 7 M10.2 10.5 L10.5 16 M13.8 10.5 L13.5 16',
    'M4.5 19.5 L5.6 15 L16 4.6 L19.4 8 L9 18.4 Z M13.8 6.8 L17.2 10.2',
    'M5 7 L10 12 L5 17 M12.5 17.5 L19.5 17.5',
    'O12 12 9 F M12 4.8 L14.2 9.8 L12 12 L9.8 9.8 Z M12 19.2 L9.8 14.2 L12 12 L14.2 14.2 Z M4.8 12 L9.8 9.8 L12 12 L9.8 14.2 Z M19.2 12 L14.2 14.2 L12 12 L14.2 9.8 Z',
    'M2.8 12 Q7 5.6 12 5.6 Q17 5.6 21.2 12 Q17 18.4 12 18.4 Q7 18.4 2.8 12 Z O12 12 2.9',
    'O12 12 8.3 M12 7.2 L12 12 L15.4 14',
    'M12 5 L12 19 M5 12 L19 12',
    'R3 6.5 18 11 2 M6.6 10 L6.8 10 M10.2 10 L10.4 10 M13.8 10 L14 10 M17.3 10 L17.5 10 M8 14 L16 14',
    'R3.5 5.5 17 13 2 M4.2 7 L12 13 L19.8 7',
    'M18.6 11.4 L11.4 18.6 Q8.4 21.4 5.6 18.6 Q2.8 15.8 5.6 12.8 L13.4 5 Q15.4 3 17.4 5 Q19.4 7 17.4 9 L10 16.4 Q9 17.4 8 16.4 Q7 15.4 8 14.4 L14.4 8',
    'M12 4 L14.4 9.2 L20 9.8 L15.8 13.6 L17 19.2 L12 16.4 L7 19.2 L8.2 13.6 L4 9.8 L9.6 9.2 Z',
    'M9 6.5 L4 11.5 L9 16.5 M4 11.5 L14 11.5 Q20 11.5 20 18',
    'F M7 4 L20 12 L7 20 Z',
    'F M6 4 L10 4 L10 20 L6 20 Z M14 4 L18 4 L18 20 L14 20 Z',
    'F M19 5 L9 12 L19 19 Z M5 5 L8 5 L8 19 L5 19 Z',
    'F M5 5 L15 12 L5 19 Z M16 5 L19 5 L19 19 L16 19 Z',
    'M4 6.5 L20 6.5 M4 12 L20 12 M4 17.5 L13 17.5',
    'M17 3 L20 6 L17 9 M20 6 L7 6 Q4 6 4 9 L4 11 M7 15 L4 18 L7 21 M4 18 L17 18 Q20 18 20 15 L20 13',
    'M4 7 L7 7 Q9.5 7 11 9.5 L13 14.5 Q14.5 17 17 17 L20 17 M17 14 L20 17 L17 20 M4 17 L7 17 Q9.5 17 10.5 15.5 M13.5 8.5 Q14.5 7 17 7 L20 7 M17 4 L20 7 L17 10',
    'M4 9.5 L8 9.5 L13 5 L13 19 L8 14.5 L4 14.5 Z M16 9 Q18 12 16 15 M18.5 6.5 Q22 12 18.5 17.5',
    'R3.5 5.5 17 14.5 2 M3.5 10 L20.5 10 M8 3.5 L8 7 M16 3.5 L16 7 M8 13.6 L8.2 13.6 M12 13.6 L12.2 13.6 M16 13.6 L16.2 13.6 M8 16.8 L8.2 16.8 M12 16.8 L12.2 16.8',
    'R4.5 4.5 15 15 3',
    'R4.5 4.5 15 15 3 M8 12.4 L11 15.2 L16 9.2',
    'O12 8.2 3.9 M4.5 20 Q4.5 14.6 12 14.6 Q19.5 14.6 19.5 20',
    'M5.5 17 Q7.2 15.5 7.2 11 Q7.2 5.8 12 5.8 Q16.8 5.8 16.8 11 Q16.8 15.5 18.5 17 Z M10.2 19.8 Q12 21 13.8 19.8 M12 3.8 L12 5.8',
    'R4 9 16 3.6 0.8 M5.4 12.6 L5.4 20 L18.6 20 L18.6 12.6 M12 9 L12 20 M12 9 Q7 9 7.4 6 Q8 3.4 12 9 Q16 3.4 16.6 6 Q17 9 12 9',
    'M14.5 6 L8.5 12 L14.5 18',
    'O7 6 2 O7 18 2 O17 8 2 M7 8 L7 16 M17 10 Q17 13.6 12 13.6 Q7 13.6 7 16',
    'R3.5 5 7 14 1.5 R13.5 5 7 14 1.5 M5.8 9 L8.2 9 M15.8 9 L18.2 9 M5.8 12 L8.2 12 M15.8 15 L18.2 15',
    'M13 3.5 L6 13.2 L11.2 13.2 L10.4 20.5 L18 10.4 L12.6 10.4 Z'
  );

type
  TIconMask = record Id: TIcon; Size: Integer; M: TMask end;

var
  Icons: array of TIconMask;
  IconRast: TRaster = nil;

procedure BuildIcon(I: TIcon; Size: Integer; out M: TMask);
type
  TSg = record X0, Y0, X1, Y1: Single end;
var
  S: AnsiString;
  P, N, X, Y, K: Integer;
  Sg: array of TSg;
  K1, CX, CY, SX, SY, A, B, C, D, E, T, U, NX, NY, PX, PY, Best, V: Single;
  Cmd: Char;
  Fill: Boolean;
  FM: TMask;

  function Num: Single;
  var
    Q, Code: Integer;
  begin
    while (P <= Length(S)) and (S[P] in [' ', ',']) do Inc(P);
    Q := P;
    while (P <= Length(S)) and (S[P] in ['0'..'9', '.', '-']) do Inc(P);
    Val(Copy(S, Q, P - Q), Result, Code);
    if Code <> 0 then Result := 0;
    Result := Result * K1;
  end;

  procedure Add(X0, Y0, X1, Y1: Single);
  begin
    if Fill then begin IconRast.Line(X0, Y0, X1, Y1); Exit end;
    if N > High(Sg) then SetLength(Sg, N + 64);
    Sg[N].X0 := X0; Sg[N].Y0 := Y0; Sg[N].X1 := X1; Sg[N].Y1 := Y1;
    Inc(N);
  end;

  procedure Curve(X1, Y1, X2, Y2: Single);
  var
    J: Integer;
  begin
    PX := CX; PY := CY;
    for J := 1 to 8 do
    begin
      T := J / 8; U := 1 - T;
      NX := U * U * CX + 2 * U * T * X1 + T * T * X2;
      NY := U * U * CY + 2 * U * T * Y1 + T * T * Y2;
      Add(PX, PY, NX, NY);
      PX := NX; PY := NY;
    end;
    CX := X2; CY := Y2;
  end;

begin
  S := IconPath[I];
  K1 := Size / 24;
  P := 1; N := 0; Sg := nil; Fill := False;
  CX := 0; CY := 0; SX := 0; SY := 0;
  if IconRast = nil then IconRast := TRaster.Create;
  IconRast.Reset(Size, Size);
  while P <= Length(S) do
  begin
    Cmd := S[P]; Inc(P);
    case Cmd of
      'F': Fill := True;
      'M': begin CX := Num; CY := Num; SX := CX; SY := CY end;
      'L': begin A := Num; B := Num; Add(CX, CY, A, B); CX := A; CY := B end;
      'Q': begin A := Num; B := Num; C := Num; D := Num; Curve(A, B, C, D) end;
      'Z': begin Add(CX, CY, SX, SY); CX := SX; CY := SY end;
      'O': begin
             A := Num; B := Num; C := Num;
             PX := A + C; PY := B;
             for K := 1 to 24 do
             begin
               NX := A + C * Cos(K * Pi / 12); NY := B + C * Sin(K * Pi / 12);
               Add(PX, PY, NX, NY); PX := NX; PY := NY;
             end;
           end;
      'R': begin
             A := Num; B := Num; C := Num; D := Num; E := Num;
             CX := A + E; CY := B;
             Add(CX, CY, A + C - E, B); CX := A + C - E; Curve(A + C, B, A + C, B + E);
             Add(CX, CY, A + C, B + D - E); CY := B + D - E; Curve(A + C, B + D, A + C - E, B + D);
             Add(CX, CY, A + E, B + D); CX := A + E; Curve(A, B + D, A, B + D - E);
             Add(CX, CY, A, B + E); CY := B + E; Curve(A, B, A + E, B);
           end;
    end;
  end;
  IconRast.Resolve(FM);
  SetLength(M, Size * Size);
  V := 0.85 * K1;
  if V < 0.55 then V := 0.55;
  for Y := 0 to Size - 1 do
    for X := 0 to Size - 1 do
    begin
      Best := 1E9;
      for K := 0 to N - 1 do
        with Sg[K] do
        begin
          T := SegDist(X + 0.5, Y + 0.5, X0, Y0, X1, Y1);
          if T < Best then Best := T;
        end;
      T := 0.5 + V - Sqrt(Best);
      if T < 0 then T := 0 else if T > 1 then T := 1;
      K := System.Round(T * 255);
      if FM[Y * Size + X] > K then K := FM[Y * Size + X];
      M[Y * Size + X] := K;
    end;
end;

procedure TCanvas.Icon(I: TIcon; X, Y, Size: Integer; C: TColor);
var
  K: Integer;
begin
  if (I = icNone) or (Size < 4) then Exit;
  for K := 0 to High(Icons) do
    if (Icons[K].Id = I) and (Icons[K].Size = Size) then
    begin
      MaskAt(Icons[K].M, Size, Size, X, Y, C);
      Exit;
    end;
  if Length(Icons) > 400 then Icons := nil;
  K := Length(Icons);
  SetLength(Icons, K + 1);
  Icons[K].Id := I; Icons[K].Size := Size;
  BuildIcon(I, Size, Icons[K].M);
  MaskAt(Icons[K].M, Size, Size, X, Y, C);
end;

{ ---- PNG (stored deflate blocks: no compression library needed) --------- }

function TCanvas.SavePng(const Name: AnsiString): Boolean;
var
  F: File;
  Crc: array[0..255] of LongWord;
  I, J, N, Row, Raw, Left, Chunk, O: LongInt;
  C, A, B: LongWord;
  Buf, D: array of Byte;

  procedure Be(var T: array of Byte; At: LongInt; V: LongWord);
  begin
    T[At] := V shr 24; T[At + 1] := (V shr 16) and 255;
    T[At + 2] := (V shr 8) and 255; T[At + 3] := V and 255;
  end;

  procedure Put(const Tag: AnsiString; Len: LongInt);
  var
    Hd: array[0..7] of Byte;
    K: LongInt;
    R: LongWord;
  begin
    Be(Hd, 0, Len);
    for K := 0 to 3 do Hd[4 + K] := Ord(Tag[K + 1]);
    BlockWrite(F, Hd, 8);
    if Len > 0 then BlockWrite(F, Buf[0], Len);
    R := $FFFFFFFF;
    for K := 4 to 7 do R := Crc[(R xor Hd[K]) and 255] xor (R shr 8);
    for K := 0 to Len - 1 do R := Crc[(R xor Buf[K]) and 255] xor (R shr 8);
    Be(Hd, 0, not R);
    BlockWrite(F, Hd, 4);
  end;

const
  Sig: array[0..7] of Byte = ($89, $50, $4E, $47, $0D, $0A, $1A, $0A);
begin
  for I := 0 to 255 do
  begin
    C := I;
    for J := 0 to 7 do if C and 1 <> 0 then C := $EDB88320 xor (C shr 1) else C := C shr 1;
    Crc[I] := C;
  end;
  Assign(F, Name);
  {$I-} Rewrite(F, 1); {$I+}
  if IOResult <> 0 then Exit(False);
  {$I-}
  BlockWrite(F, Sig, 8);
  SetLength(Buf, 13);
  Be(Buf, 0, W); Be(Buf, 4, H);
  Buf[8] := 8; Buf[9] := 2; Buf[10] := 0; Buf[11] := 0; Buf[12] := 0;
  Put('IHDR', 13);
  Row := W * 3 + 1; Raw := Row * H;
  SetLength(D, Raw);
  O := 0;
  for J := 0 to H - 1 do
  begin
    D[O] := 0; Inc(O);
    for I := 0 to W - 1 do
    begin
      C := Pix[Org + J * FW + I];
      D[O] := (C shr 16) and 255; D[O + 1] := (C shr 8) and 255; D[O + 2] := C and 255;
      Inc(O, 3);
    end;
  end;
  SetLength(Buf, Raw + (Raw div 65535 + 1) * 5 + 6);
  Buf[0] := $78; Buf[1] := 1;
  N := 2; O := 0; Left := Raw;
  repeat
    Chunk := Left; if Chunk > 65535 then Chunk := 65535;
    Dec(Left, Chunk);
    Buf[N] := Ord(Left = 0);
    Buf[N + 1] := Chunk and 255; Buf[N + 2] := Chunk shr 8;
    Buf[N + 3] := (not Chunk) and 255; Buf[N + 4] := ((not Chunk) shr 8) and 255;
    Move(D[O], Buf[N + 5], Chunk);
    Inc(N, Chunk + 5); Inc(O, Chunk);
  until Left = 0;
  A := 1; B := 0;
  for I := 0 to Raw - 1 do begin A := (A + D[I]) mod 65521; B := (B + A) mod 65521 end;
  Be(Buf, N, (B shl 16) or A);
  Put('IDAT', N + 4);
  Put('IEND', 0);
  Close(F);
  {$I+}
  Result := IOResult = 0;
end;

initialization
  InitGamma;
end.
