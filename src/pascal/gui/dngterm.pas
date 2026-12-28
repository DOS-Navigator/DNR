{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - a terminal, for both interfaces
//
//  TPty   runs a program in a pseudo terminal of the system: ConPTY on
//         Windows (10 version 1809 and later), /dev/ptmx elsewhere.
//  TTerm  is the screen of that terminal. It takes what the program sends,
//         as a VT220 with the additions of xterm, and turns keys, the mouse
//         and pasted text into what the program expects.
//
//  Neither draws anything: see dngshell.inc for the window and TERMVIEW.PAS
//  for the terminal interface.
//
/////////////////////////////////////////////////////////////////////////}
unit dngterm;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs;

const
  { TTermCell.At }
  taBold = 1; taDim = 2; taItalic = 4; taUnder = 8; taBlink = 16; taInverse = 32; taHidden = 64; taStrike = 128;
  taTail = 256;                          { the right half of a wide character }
  MostBack = 10000;                      { lines that are kept above the screen }

type
  { Colours: 0 = that of the theme, 1..256 = a number of the palette + 1, $1000000 + RRGGBB }
  TTermCell = record Ch, Mark, Fg, Bg, At: LongWord end;     { Ch 0 = nothing; Mark: an accent over it }
  TTermRow = record C: array of TTermCell; Wrapped: Boolean end;  { Wrapped: it goes on in the next one }
  PTermRow = ^TTermRow;
  TTermRows = array of TTermRow;
  TTermPen = record X, Y: Integer; Fg, Bg, At: LongWord; Origin: Boolean; Sets: array[0..1] of Byte; Use: Byte end;
  TTermMouse = (tmNone, tmPress, tmDrag, tmAll);
  TTermAct = (tpDown, tpUp, tpMove, tpWheelUp, tpWheelDown);

  TTerm = class
  private
    Scr, Other: TTermRows;               { the screen that is shown, and the other one of the two }
    Back: TTermRows;                     { a ring }
    BackAt: Integer;                     { its oldest line }
    Pen, Kept, KeptOther: TTermPen;
    Top_, Bot: Integer;
    Tabs: array of Boolean;
    Late: Boolean;                       { the last column is filled; the next character begins a line }
    AutoWrap, Insert_, KeysApp, PadApp, Paste_, NewLine_: Boolean;
    LastCh: LongWord;
    State: (tsText, tsEsc, tsEscInt, tsCsi, tsOsc, tsSkip);
    EscInt: AnsiChar;
    Par: AnsiString;                     { of a sequence that has begun }
    Uni, UniLow: LongWord;
    UniLeft: Integer;
    function  Blank: TTermCell;
    procedure Clear(var R: TTermRow; A, B: Integer);
    function  NewRow: TTermRow;
    procedure ScrollUp(A, B, N: Integer);
    procedure ScrollDown(A, B, N: Integer);
    procedure LineFeed;
    procedure Put(Cp: LongWord);
    procedure Control(Ch: AnsiChar);
    procedure Escape(Ch: AnsiChar);
    procedure Csi(Final: AnsiChar);
    procedure Osc;
    procedure Sgr;
    procedure Mode(N: Integer; Priv, On_: Boolean);
    procedure SwitchTo(Alt_: Boolean);
    procedure GoTo_(X, Y: Integer);
    procedure Unwide(var R: TTermRow; X: Integer);
    procedure Reset;
  public
    Cols, Rows: Integer;
    BackCount: Integer;
    Gone: Int64;                         { lines that have left the ring: the number of the oldest one }
    Title: AnsiString;
    Folder: AnsiString;                  { where the shell is, if it tells }
    Reply: RawByteString;                { what the program asked for; to be sent to it }
    Rev: LongWord;                       { another number after each change }
    Bell: Boolean;
    Alt: Boolean;                        { a program has the whole screen }
    CursorOn: Boolean;
    CursorShape: Integer;                { 0 block, 1 underline, 2 bar }
    Mouse: TTermMouse;
    MouseSgr, FocusWanted: Boolean;
    constructor Create(ACols, ARows: Integer);
    procedure Feed(const S: RawByteString);
    procedure Resize(ACols, ARows: Integer);
    { Line I: 0 is the first one of the screen, -1 the one above it, down to -BackCount }
    function  Row(I: Integer): PTermRow;
    function  CX: Integer;
    function  CY: Integer;
    procedure ClearBack;
    { From column X0 of line Y0 to before X1 of Y1 }
    function  Text(X0, Y0, X1, Y1: Integer): AnsiString;
    { What the word at X, Y covers }
    procedure WordAt(X, Y: Integer; out A, B: Integer);
    { What the program gets for a key; '' = it is not one that a terminal knows. K and M as in dngwin }
    function  KeyBytes(K: Word; M: Byte): RawByteString;
    function  PasteBytes(const S: AnsiString): RawByteString;
    function  MouseBytes(What: TTermAct; Button, X, Y: Integer; M: Byte): RawByteString;
  end;

  TPty = class
  private
{$IFDEF MSWINDOWS}
    Con: Pointer;
    HIn, HOut, Proc, Job: THandle;
{$ELSE}
    Fd: LongInt;
    Pid: LongInt;
{$ENDIF}
    Rest: RawByteString;                 { not taken yet }
    EndAt: QWord;
    procedure Push_;
  public
    ExitCode: Integer;
    Running: Boolean;                    { False once everything it wrote has been read }
    Err: AnsiString;
    LastAt: QWord;                       { when something went in or out }
    Other: AnsiString;     { what Working has found, if the system says it }
    destructor Destroy; override;
    { A[0] is the program. Dir: where it starts }
    function  Start(const A: TStrings_; const Dir: AnsiString; Cols, Rows: Integer): Boolean;
    function  Read_: RawByteString;
    procedure Write_(const S: RawByteString);
    procedure Resize(Cols, Rows: Integer);
    procedure Stop;
    { Something runs in the shell }
    function  Working: Boolean;
  end;

{ The shell of the user, with what it needs to start. Want: another one, or '' }
function ShellArgs(const Want: AnsiString): TStrings_;
{ "pwsh" }
function ShellName(const A: TStrings_): AnsiString;
{ The 256 colours after the first 16, which belong to the theme: $RRGGBB }
function TermColour(N: Integer): LongWord;
{ Screen columns of a character: 0, 1 or 2 }
function CpWidth(Cp: LongWord): Integer;
function CpText(Cp: LongWord): AnsiString;

implementation

uses
  SysUtils, dngfont, dngwin
{$IFDEF MSWINDOWS}, Windows{$ENDIF}
{$IFDEF UNIX}, BaseUnix, Unix{$IFDEF FREEBSD}, Syscall{$ENDIF}{$ENDIF};

{ ---- characters ------------------------------------------------------------- }

function CpText(Cp: LongWord): AnsiString;
begin
  if Cp < $80 then Result := Chr(Cp)
  else if Cp < $800 then Result := Chr($C0 or Cp shr 6) + Chr($80 or Cp and 63)
  else if Cp < $10000 then Result := Chr($E0 or Cp shr 12) + Chr($80 or Cp shr 6 and 63) + Chr($80 or Cp and 63)
  else Result := Chr($F0 or Cp shr 18 and 7) + Chr($80 or Cp shr 12 and 63) + Chr($80 or Cp shr 6 and 63) + Chr($80 or Cp and 63);
end;

function CpWidth(Cp: LongWord): Integer;
const
  { marks that stand over the character before them }
  Zero: array[0..37] of array[0..1] of LongWord = (
    ($0300, $036F), ($0483, $0489), ($0591, $05BD), ($05BF, $05BF), ($05C1, $05C2), ($05C4, $05C5), ($0610, $061A),
    ($064B, $065F), ($0670, $0670), ($06D6, $06DC), ($06DF, $06E4), ($06E7, $06E8), ($06EA, $06ED), ($0711, $0711),
    ($0730, $074A), ($0900, $0902), ($093C, $093C), ($0941, $0948), ($094D, $094D), ($0E31, $0E31), ($0E34, $0E3A),
    ($0E47, $0E4E), ($1AB0, $1AFF), ($1DC0, $1DFF), ($200B, $200F), ($202A, $202E), ($2060, $2064), ($20D0, $20FF),
    ($302A, $302D), ($3099, $309A), ($FE00, $FE0F), ($FE20, $FE2F), ($FEFF, $FEFF), ($1F3FB, $1F3FF), ($E0001, $E007F),
    ($E0100, $E01EF), ($00AD, $00AD), ($1160, $11FF));
var
  I: Integer;
begin
  if Cp < $AD then Exit(1);
  for I := 0 to High(Zero) do if (Cp >= Zero[I][0]) and (Cp <= Zero[I][1]) then Exit(0);
  if IsWide(Cp) then Result := 2 else Result := 1;
end;

function TermColour(N: Integer): LongWord;

  function Lv(V: Integer): LongWord;
  begin
    if V = 0 then Lv := 0 else Lv := 55 + 40 * V;
  end;

begin
  if N < 16 then Exit(0);
  if N >= 232 then begin Result := 8 + 10 * (N - 232); Result := Result shl 16 or Result shl 8 or Result; Exit end;
  Dec(N, 16);
  Result := Lv(N div 36) shl 16 or Lv(N div 6 mod 6) shl 8 or Lv(N mod 6);
end;

{ ---- the screen ------------------------------------------------------------- }

constructor TTerm.Create(ACols, ARows: Integer);
begin
  inherited Create;
  Cols := 1; Rows := 1;
  SetLength(Back, 64);
  Reset;
  Resize(ACols, ARows);
end;

function TTerm.Blank: TTermCell;
begin
  Result.Ch := 0; Result.Mark := 0; Result.Fg := 0; Result.Bg := Pen.Bg; Result.At := 0;
  if Pen.At and taInverse <> 0 then Result.Bg := 0;
end;

procedure TTerm.Clear(var R: TTermRow; A, B: Integer);
var
  I: Integer;
  X: TTermCell;
begin
  X := Blank;
  { what is beyond the edge goes as well }
  if B >= Cols then begin B := Length(R.C); R.Wrapped := False end;
  if A < 0 then A := 0;
  for I := A to B - 1 do R.C[I] := X;
end;

function TTerm.NewRow: TTermRow;
begin
  Result.C := nil;
  Result.Wrapped := False;
  SetLength(Result.C, Cols);
  Clear(Result, 0, Cols);
end;

procedure TTerm.Reset;
var
  I: Integer;
begin
  Pen := Default(TTermPen);
  Kept := Pen; KeptOther := Pen;
  Top_ := 0; Bot := Rows - 1;
  AutoWrap := True; Insert_ := False; KeysApp := False; PadApp := False; Paste_ := False; NewLine_ := False;
  CursorOn := True; CursorShape := 0; Mouse := tmNone; MouseSgr := False; FocusWanted := False;
  Late := False; Alt := False; Other := nil;
  SetLength(Scr, Rows);
  for I := 0 to Rows - 1 do Scr[I] := NewRow;
  SetLength(Tabs, Cols);
  for I := 0 to High(Tabs) do Tabs[I] := (I > 0) and (I mod 8 = 0);
end;

function TTerm.Row(I: Integer): PTermRow;
begin
  if I >= 0 then Result := @Scr[I] else Result := @Back[(BackAt + BackCount + I) mod Length(Back)];
end;

function TTerm.CX: Integer;
begin
  Result := Pen.X;
end;

function TTerm.CY: Integer;
begin
  Result := Pen.Y;
end;

procedure TTerm.ClearBack;
begin
  Inc(Gone, BackCount);
  Back := nil;
  SetLength(Back, 64);
  BackAt := 0; BackCount := 0;
  Inc(Rev);
end;

procedure TTerm.ScrollUp(A, B, N: Integer);
var
  I, J: Integer;
  Big: TTermRows;
begin
  if N > B - A + 1 then N := B - A + 1;
  for J := 1 to N do
  begin
    if (A = 0) and not Alt then
    begin
      if (BackCount = Length(Back)) and (BackCount < MostBack) then
      begin
        Big := nil;
        SetLength(Big, Length(Back) * 2);
        for I := 0 to BackCount - 1 do Big[I] := Back[(BackAt + I) mod Length(Back)];
        Back := Big; BackAt := 0;
      end;
      if BackCount >= MostBack then begin BackAt := (BackAt + 1) mod Length(Back); Dec(BackCount); Inc(Gone) end;
      Back[(BackAt + BackCount) mod Length(Back)] := Scr[0];
      Inc(BackCount);
    end;
    for I := A to B - 1 do Scr[I] := Scr[I + 1];
    Scr[B] := NewRow;
  end;
end;

procedure TTerm.ScrollDown(A, B, N: Integer);
var
  I, J: Integer;
begin
  if N > B - A + 1 then N := B - A + 1;
  for J := 1 to N do
  begin
    for I := B downto A + 1 do Scr[I] := Scr[I - 1];
    Scr[A] := NewRow;
  end;
end;

procedure TTerm.LineFeed;
begin
  if Pen.Y = Bot then ScrollUp(Top_, Bot, 1)
  else if Pen.Y < Rows - 1 then Inc(Pen.Y);
end;

procedure TTerm.GoTo_(X, Y: Integer);
var
  A, B: Integer;
begin
  A := 0; B := Rows - 1;
  if Pen.Origin then begin A := Top_; B := Bot; Inc(Y, A) end;
  if X < 0 then X := 0;
  if X >= Cols then X := Cols - 1;
  if Y < A then Y := A;
  if Y > B then Y := B;
  Pen.X := X; Pen.Y := Y;
  Late := False;
end;

{ Half of a wide character cannot stay }
procedure TTerm.Unwide(var R: TTermRow; X: Integer);
begin
  if (X < 0) or (X > High(R.C)) then Exit;
  if (R.C[X].At and taTail <> 0) and (X > 0) then begin R.C[X - 1].Ch := 0; R.C[X - 1].Mark := 0 end;
  if (X < High(R.C)) and (R.C[X + 1].At and taTail <> 0) then
  begin R.C[X + 1].Ch := 0; R.C[X + 1].At := R.C[X + 1].At and not taTail end;
end;

procedure TTerm.Put(Cp: LongWord);
const
  { the letters ` to ~ of the line drawing set }
  Lines: array[$60..$7E] of Word = ($25C6, $2592, $2409, $240C, $240D, $240A, $00B0, $00B1, $2424, $240B, $2518, $2510,
    $250C, $2514, $253C, $23BA, $23BB, $2500, $23BC, $23BD, $251C, $2524, $2534, $252C, $2502, $2264, $2265, $03C0, $2260, $00A3, $00B7);
var
  W, I: Integer;
  R: PTermRow;
begin
  if (Pen.Sets[Pen.Use] = 1) and (Cp >= $60) and (Cp <= $7E) then Cp := Lines[Cp];
  W := CpWidth(Cp);
  if W = 0 then
  begin
    I := Pen.X - Ord(not Late);
    if I < 0 then Exit;
    if (Scr[Pen.Y].C[I].At and taTail <> 0) and (I > 0) then Dec(I);
    if (Cp < $200B) or (Cp > $200F) then if Scr[Pen.Y].C[I].Mark = 0 then Scr[Pen.Y].C[I].Mark := Cp;
    Exit;
  end;
  if Late and AutoWrap or (W = 2) and (Pen.X = Cols - 1) and AutoWrap then
  begin
    Scr[Pen.Y].Wrapped := True;
    Pen.X := 0;
    LineFeed;
  end;
  Late := False;
  if (W = 2) and (Pen.X > Cols - 2) then if Cols < 2 then Exit else Pen.X := Cols - 2;
  R := @Scr[Pen.Y];
  { rows are shared when they were copied }
  SetLength(R^.C, Length(R^.C));
  if Insert_ then
  begin
    Unwide(R^, Pen.X);
    for I := Cols - 1 downto Pen.X + W do R^.C[I] := R^.C[I - W];
  end
  else begin
    Unwide(R^, Pen.X);
    if W = 2 then Unwide(R^, Pen.X + 1);
  end;
  with R^.C[Pen.X] do begin Ch := Cp; Mark := 0; Fg := Pen.Fg; Bg := Pen.Bg; At := Pen.At end;
  if W = 2 then
    with R^.C[Pen.X + 1] do begin Ch := 0; Mark := 0; Fg := Pen.Fg; Bg := Pen.Bg; At := Pen.At or taTail end;
  LastCh := Cp;
  Inc(Pen.X, W);
  if Pen.X >= Cols then begin Pen.X := Cols - 1; Late := True end;
end;

procedure TTerm.Control(Ch: AnsiChar);
begin
  case Ch of
    #7: Bell := True;
    #8: begin if Pen.X > 0 then Dec(Pen.X); Late := False end;
    #9:
      begin
        repeat Inc(Pen.X) until (Pen.X >= Cols - 1) or Tabs[Pen.X];
        if Pen.X > Cols - 1 then Pen.X := Cols - 1;
      end;
    #10, #11, #12: begin LineFeed; if NewLine_ then Pen.X := 0; Late := False end;
    #13: begin Pen.X := 0; Late := False end;
    #14: Pen.Use := 1;
    #15: Pen.Use := 0;
    #27: begin State := tsEsc; Par := '' end;
  end;
end;

procedure TTerm.SwitchTo(Alt_: Boolean);
var
  R: TTermRows;
  P: TTermPen;
  I: Integer;
begin
  if Alt = Alt_ then Exit;
  Alt := Alt_;
  R := Scr; Scr := Other; Other := R;
  P := Kept; Kept := KeptOther; KeptOther := P;
  if Length(Scr) <> Rows then SetLength(Scr, Rows);
  for I := 0 to Rows - 1 do
    if Alt or (Length(Scr[I].C) < Cols) then
      if Scr[I].C = nil then Scr[I] := NewRow
      else if Alt then Clear(Scr[I], 0, Cols);
  Top_ := 0; Bot := Rows - 1; Late := False;
end;

procedure TTerm.Mode(N: Integer; Priv, On_: Boolean);

  procedure Track(M: TTermMouse);
  begin
    if On_ then Mouse := M else Mouse := tmNone;
  end;

begin
  if not Priv then
  begin
    case N of
      4: Insert_ := On_;
      20: NewLine_ := On_;
    end;
    Exit;
  end;
  case N of
    1: KeysApp := On_;
    6: begin Pen.Origin := On_; GoTo_(0, 0) end;
    7: AutoWrap := On_;
    25: CursorOn := On_;
    47, 1047: SwitchTo(On_);
    1048: if On_ then Kept := Pen else begin Pen := Kept; Late := False end;
    1049:
      if On_ then begin if not Alt then begin Kept := Pen; SwitchTo(True); GoTo_(0, 0) end end
      else if Alt then begin SwitchTo(False); Pen := Kept; Late := False; GoTo_(Pen.X, Pen.Y - Top_ * Ord(Pen.Origin)) end;
    9, 1000: Track(tmPress);
    1002: Track(tmDrag);
    1003: Track(tmAll);
    1004: FocusWanted := On_;
    1006: MouseSgr := On_;
    2004: Paste_ := On_;
  end;
end;

procedure TTerm.Escape(Ch: AnsiChar);
var
  X, Y: Integer;
begin
  State := tsText;
  case Ch of
    '[': State := tsCsi;
    ']': State := tsOsc;
    'P', 'X', '^', '_': State := tsSkip;
    ' '..'/': begin State := tsEscInt; EscInt := Ch end;
    '7': Kept := Pen;
    '8': begin Pen := Kept; Late := False; if Pen.X >= Cols then Pen.X := Cols - 1; if Pen.Y >= Rows then Pen.Y := Rows - 1 end;
    'D': LineFeed;
    'E': begin LineFeed; Pen.X := 0; Late := False end;
    'H': Tabs[Pen.X] := True;
    'M': if Pen.Y = Top_ then ScrollDown(Top_, Bot, 1) else if Pen.Y > 0 then Dec(Pen.Y);
    'Z': Reply := Reply + #27'[?62;22c';
    '=': PadApp := True;
    '>': PadApp := False;
    'c': begin X := Cols; Y := Rows; Reset; Resize(X, Y); Title := '' end;
  end;
end;

procedure TTerm.Sgr;
var
  I, N, J: Integer;
  L: array[0..63] of Integer;            { -1 = nothing between two separators }
  Sub: array[0..63] of Boolean;          { it follows a colon }

  { The colour after 38, 48 or 58. I ends on its last number }
  function Colour(out V: LongWord): Boolean;
  var
    A: array[0..3] of Integer;
    K, From: Integer;
  begin
    Result := False; V := 0;
    if I + 1 >= N then begin I := N; Exit end;
    if Sub[I + 1] then
    begin
      { 38:2::R:G:B or 38:2:R:G:B or 38:5:N }
      K := I + 1;
      while (K < N) and Sub[K] do Inc(K);
      From := I + 2;
      if L[I + 1] = 5 then begin if From < K then begin V := L[From] and 255 + 1; Result := True end end
      else if L[I + 1] = 2 then
      begin
        if K - From >= 4 then Inc(From);
        if K - From >= 3 then
        begin
          V := $1000000 or LongWord(L[From] and 255) shl 16 or LongWord(L[From + 1] and 255) shl 8 or LongWord(L[From + 2] and 255);
          Result := True;
        end;
      end;
      I := K - 1;
      Exit;
    end;
    A[0] := L[I + 1];
    if A[0] = 5 then
    begin
      if I + 2 < N then begin V := L[I + 2] and 255 + 1; Result := True end;
      Inc(I, 2);
    end
    else if A[0] = 2 then
    begin
      if I + 4 < N then
      begin
        V := $1000000 or LongWord(L[I + 2] and 255) shl 16 or LongWord(L[I + 3] and 255) shl 8 or LongWord(L[I + 4] and 255);
        Result := True;
      end;
      Inc(I, 4);
    end
    else Inc(I);
  end;

var
  V: LongWord;
begin
  N := 0; L[0] := -1; Sub[0] := False;
  for J := 1 to Length(Par) do
    case Par[J] of
      '0'..'9': begin if L[N] < 0 then L[N] := 0; if L[N] < 100000 then L[N] := L[N] * 10 + Ord(Par[J]) - 48 end;
      ';', ':': begin if N < High(L) then Inc(N); L[N] := -1; Sub[N] := Par[J] = ':' end;
    end;
  Inc(N);
  I := 0;
  while I < N do
  begin
    J := L[I];
    case J of
      -1, 0: begin Pen.Fg := 0; Pen.Bg := 0; Pen.At := 0 end;
      1: Pen.At := Pen.At or taBold;
      2: Pen.At := Pen.At or taDim;
      3: Pen.At := Pen.At or taItalic;
      4:
        begin
          Pen.At := Pen.At or taUnder;
          if (I + 1 < N) and Sub[I + 1] then begin Inc(I); if L[I] = 0 then Pen.At := Pen.At and not taUnder end;
        end;
      5, 6: Pen.At := Pen.At or taBlink;
      7: Pen.At := Pen.At or taInverse;
      8: Pen.At := Pen.At or taHidden;
      9: Pen.At := Pen.At or taStrike;
      21: Pen.At := Pen.At or taUnder;
      22: Pen.At := Pen.At and not (taBold or taDim);
      23: Pen.At := Pen.At and not taItalic;
      24: Pen.At := Pen.At and not taUnder;
      25: Pen.At := Pen.At and not taBlink;
      27: Pen.At := Pen.At and not taInverse;
      28: Pen.At := Pen.At and not taHidden;
      29: Pen.At := Pen.At and not taStrike;
      30..37: Pen.Fg := J - 29;
      38: if Colour(V) then Pen.Fg := V;
      39: Pen.Fg := 0;
      40..47: Pen.Bg := J - 39;
      48: if Colour(V) then Pen.Bg := V;
      49: Pen.Bg := 0;
      58: Colour(V);
      90..97: Pen.Fg := J - 81;
      100..107: Pen.Bg := J - 91;
    end;
    Inc(I);
  end;
end;

procedure TTerm.Csi(Final: AnsiChar);
var
  P: array[0..15] of Integer;
  N, I, K: Integer;
  Lead, Mid: AnsiChar;

  function Arg(I, Or_: Integer): Integer;
  begin
    if (I >= N) or (P[I] <= 0) then Result := Or_ else Result := P[I];
  end;

  procedure Fresh(var R: TTermRow);      { it may be shared }
  begin
    SetLength(R.C, Length(R.C));
  end;

begin
  State := tsText;
  Lead := #0; Mid := #0;
  if (Par <> '') and (Par[1] in ['<'..'?']) then begin Lead := Par[1]; System.Delete(Par, 1, 1) end;
  if (Par <> '') and (Par[Length(Par)] in [' '..'/']) then begin Mid := Par[Length(Par)]; SetLength(Par, Length(Par) - 1) end;
  if (Final = 'm') and (Lead = #0) and (Mid = #0) then begin Sgr; Exit end;
  N := 0; P[0] := -1;
  for I := 1 to Length(Par) do
    case Par[I] of
      '0'..'9': begin if P[N] < 0 then P[N] := 0; if P[N] < 100000 then P[N] := P[N] * 10 + Ord(Par[I]) - 48 end;
      ';', ':': begin if N < High(P) then Inc(N); P[N] := -1 end;
    end;
  Inc(N);
  if Mid <> #0 then
  begin
    if (Mid = ' ') and (Final = 'q') then
      case Arg(0, 1) of
        3, 4: CursorShape := 1;
        5, 6: CursorShape := 2;
      else CursorShape := 0;
      end
    else if (Mid = '!') and (Final = 'p') then
    begin
      Pen.Fg := 0; Pen.Bg := 0; Pen.At := 0; Pen.Origin := False; Pen.Sets[0] := 0; Pen.Sets[1] := 0; Pen.Use := 0;
      Top_ := 0; Bot := Rows - 1; Insert_ := False; KeysApp := False; CursorOn := True; AutoWrap := True;
    end
    else if (Mid = '$') and (Final = 'p') then
    begin
      { "is this mode there?" 1 set, 2 reset, 0 unknown }
      K := 0;
      if Lead = '?' then
        case Arg(0, 0) of
          1: K := 2 - Ord(KeysApp); 7: K := 2 - Ord(AutoWrap); 25: K := 2 - Ord(CursorOn); 1049: K := 2 - Ord(Alt); 2004: K := 2 - Ord(Paste_);
          1006: K := 2 - Ord(MouseSgr);
        end;
      Reply := Reply + #27'[' + Lead + IntToStr(Arg(0, 0)) + ';' + IntToStr(K) + '$y';
    end;
    Exit;
  end;
  if Lead <> #0 then
  begin
    case Final of
      'h', 'l': if Lead = '?' then for I := 0 to N - 1 do if P[I] >= 0 then Mode(P[I], True, Final = 'h');
      'c': if Lead = '>' then Reply := Reply + #27'[>1;10;0c';
      'n': if (Lead = '?') and (Arg(0, 0) = 6) then Reply := Reply + #27'[?' + IntToStr(Pen.Y + 1) + ';' + IntToStr(Pen.X + 1) + 'R';
      'q': if Lead = '>' then Reply := Reply + #27'P>|dn'#27'\';
      'J': if Lead = '?' then for I := Pen.Y to Rows - 1 do begin Fresh(Scr[I]); Clear(Scr[I], 0, Cols) end;
    end;
    Exit;
  end;
  K := Arg(0, 1);
  case Final of
    '@':
      begin
        Fresh(Scr[Pen.Y]);
        Unwide(Scr[Pen.Y], Pen.X);
        for I := Cols - 1 downto Pen.X + K do Scr[Pen.Y].C[I] := Scr[Pen.Y].C[I - K];
        if Pen.X + K > Cols then K := Cols - Pen.X;
        for I := Pen.X to Pen.X + K - 1 do Scr[Pen.Y].C[I] := Blank;
        Late := False;
      end;
    'A': begin I := 0; if Pen.Y >= Top_ then I := Top_; Dec(Pen.Y, K); if Pen.Y < I then Pen.Y := I; Late := False end;
    'B', 'e': begin I := Rows - 1; if Pen.Y <= Bot then I := Bot; Inc(Pen.Y, K); if Pen.Y > I then Pen.Y := I; Late := False end;
    'C', 'a': begin Inc(Pen.X, K); if Pen.X > Cols - 1 then Pen.X := Cols - 1; Late := False end;
    'D': begin Dec(Pen.X, K); if Pen.X < 0 then Pen.X := 0; Late := False end;
    'E': begin Pen.X := 0; Inc(Pen.Y, K); if Pen.Y > Rows - 1 then Pen.Y := Rows - 1; Late := False end;
    'F': begin Pen.X := 0; Dec(Pen.Y, K); if Pen.Y < 0 then Pen.Y := 0; Late := False end;
    'G', '`': begin if K > Cols then K := Cols; Pen.X := K - 1; Late := False end;
    'H', 'f': GoTo_(Arg(1, 1) - 1, K - 1);
    'I': for I := 1 to K do Control(#9);
    'J':
      case Arg(0, 0) of
        0:
          begin
            Fresh(Scr[Pen.Y]); Unwide(Scr[Pen.Y], Pen.X); Clear(Scr[Pen.Y], Pen.X, Cols);
            for I := Pen.Y + 1 to Rows - 1 do Scr[I] := NewRow;
          end;
        1:
          begin
            for I := 0 to Pen.Y - 1 do Scr[I] := NewRow;
            Fresh(Scr[Pen.Y]);
            if Pen.X + 1 < Cols then Clear(Scr[Pen.Y], 0, Pen.X + 1) else Scr[Pen.Y] := NewRow;
          end;
        2: for I := 0 to Rows - 1 do Scr[I] := NewRow;
        3: ClearBack;
      end;
    'K':
      begin
        Fresh(Scr[Pen.Y]);
        case Arg(0, 0) of
          0: begin Unwide(Scr[Pen.Y], Pen.X); Clear(Scr[Pen.Y], Pen.X, Cols) end;
          1: if Pen.X + 1 < Cols then Clear(Scr[Pen.Y], 0, Pen.X + 1) else Clear(Scr[Pen.Y], 0, Cols);
          2: Clear(Scr[Pen.Y], 0, Cols);
        end;
        Late := False;
      end;
    'L': if (Pen.Y >= Top_) and (Pen.Y <= Bot) then begin ScrollDown(Pen.Y, Bot, K); Pen.X := 0; Late := False end;
    'M':
      if (Pen.Y >= Top_) and (Pen.Y <= Bot) then
      begin
        { lines that are taken out are not history }
        if K > Bot - Pen.Y + 1 then K := Bot - Pen.Y + 1;
        for I := Pen.Y to Bot do if I + K <= Bot then Scr[I] := Scr[I + K] else Scr[I] := NewRow;
        Pen.X := 0; Late := False;
      end;
    'P':
      begin
        Fresh(Scr[Pen.Y]);
        Unwide(Scr[Pen.Y], Pen.X);
        for I := Pen.X to Cols - 1 do if I + K < Cols then Scr[Pen.Y].C[I] := Scr[Pen.Y].C[I + K] else Scr[Pen.Y].C[I] := Blank;
        Late := False;
      end;
    'S': ScrollUp(Top_, Bot, K);
    'T': if N < 2 then ScrollDown(Top_, Bot, K);
    'X':
      begin
        Fresh(Scr[Pen.Y]);
        for I := Pen.X to Pen.X + K - 1 do if I < Cols then begin Unwide(Scr[Pen.Y], I); Scr[Pen.Y].C[I] := Blank end;
        Late := False;
      end;
    'Z': for I := 1 to K do begin repeat Dec(Pen.X) until (Pen.X <= 0) or Tabs[Pen.X]; if Pen.X < 0 then Pen.X := 0 end;
    'b': begin if K > Cols * Rows then K := Cols * Rows; if LastCh <> 0 then for I := 1 to K do Put(LastCh) end;
    'c': if Arg(0, 0) = 0 then Reply := Reply + #27'[?62;22c';
    'd': GoTo_(Pen.X, K - 1);
    'g': if Arg(0, 0) = 0 then Tabs[Pen.X] := False else if P[0] = 3 then for I := 0 to High(Tabs) do Tabs[I] := False;
    'h', 'l': for I := 0 to N - 1 do if P[I] >= 0 then Mode(P[I], False, Final = 'h');
    'n':
      case Arg(0, 0) of
        5: Reply := Reply + #27'[0n';
        6: Reply := Reply + #27'[' + IntToStr(Pen.Y - Top_ * Ord(Pen.Origin) + 1) + ';' + IntToStr(Pen.X + 1) + 'R';
      end;
    'r':
      begin
        Dec(K); I := Arg(1, Rows) - 1;
        if I > Rows - 1 then I := Rows - 1;
        if K < I then begin Top_ := K; Bot := I; GoTo_(0, 0) end;
      end;
    's': Kept := Pen;
    'u': begin Pen := Kept; Late := False end;
    't': if Arg(0, 0) = 18 then Reply := Reply + #27'[8;' + IntToStr(Rows) + ';' + IntToStr(Cols) + 't';
  end;
end;

{ "0;title", "7;file://host/folder" }
procedure TTerm.Osc;
var
  I, N, Cd: Integer;
  V: AnsiString;
  J: Integer;
begin
  I := Pos(';', Par);
  if I = 0 then Exit;
  Val(Copy(Par, 1, I - 1), N, Cd);
  if Cd <> 0 then Exit;
  V := Copy(Par, I + 1, MaxInt);
  case N of
    0, 2:
      begin
        Title := '';
        for J := 1 to Length(V) do if V[J] >= ' ' then Title := Title + V[J];
      end;
    7:
      if Pos('file://', V) = 1 then
      begin
        System.Delete(V, 1, 7);
        I := Pos('/', V);
        if I = 0 then Exit;
        V := Copy(V, I, MaxInt);
        Folder := '';
        I := 1;
        while I <= Length(V) do
        begin
          if (V[I] = '%') and (I + 2 <= Length(V)) then
          begin
            Val('$' + Copy(V, I + 1, 2), J, Cd);
            if Cd = 0 then begin Folder := Folder + Chr(J); Inc(I, 3); Continue end;
          end;
          Folder := Folder + V[I];
          Inc(I);
        end;
{$IFDEF MSWINDOWS}
        if (Length(Folder) > 2) and (Folder[3] = ':') then System.Delete(Folder, 1, 1);
        Folder := StringReplace(Folder, '/', '\', [rfReplaceAll]);
{$ENDIF}
      end;
    9: if Copy(V, 1, 2) = '9;' then Folder := StringReplace(Copy(V, 3, MaxInt), '"', '', [rfReplaceAll]);
    { the colours, which programs ask for to know whether it is a dark terminal: not answered }
  end;
end;

procedure TTerm.Feed(const S: RawByteString);
var
  I: Integer;
  Ch: AnsiChar;
  B: Byte;
begin
  if S = '' then Exit;
  Inc(Rev);
  for I := 1 to Length(S) do
  begin
    Ch := S[I];
    B := Ord(Ch);
    if (UniLeft > 0) and (State = tsText) then
    begin
      if B and $C0 = $80 then
      begin
        Uni := Uni shl 6 or (B and $3F);
        Dec(UniLeft);
        if UniLeft = 0 then
          if (Uni < UniLow) or (Uni > $10FFFF) or (Uni >= $D800) and (Uni < $E000) then Put($FFFD) else Put(Uni);
        Continue;
      end;
      UniLeft := 0;
      Put($FFFD);
    end;
    case State of
      tsText:
        if B < 32 then Control(Ch)
        else if B < 127 then Put(B)
        else if B = 127 then
        else if B < $C2 then Put($FFFD)
        else if B < $E0 then begin Uni := B and $1F; UniLeft := 1; UniLow := $80 end
        else if B < $F0 then begin Uni := B and $0F; UniLeft := 2; UniLow := $800 end
        else if B < $F5 then begin Uni := B and $07; UniLeft := 3; UniLow := $10000 end
        else Put($FFFD);
      tsEsc:
        if Ch in [#24, #26] then State := tsText
        else if B < 32 then Control(Ch)
        else Escape(Ch);
      tsEscInt:
        if Ch in [' '..'/'] then EscInt := Ch
        else if B < 32 then Control(Ch)
        else begin
          State := tsText;
          case EscInt of
            '(': Pen.Sets[0] := Ord(Ch = '0');
            ')': Pen.Sets[1] := Ord(Ch = '0');
            '#': if Ch = '8' then for B := 0 to Rows - 1 do begin GoTo_(0, B); while not Late do Put(Ord('E')) end;
          end;
        end;
      tsCsi:
        if Ch in [#24, #26] then State := tsText
        else if Ch = #27 then begin State := tsEsc; Par := '' end
        else if B < 32 then Control(Ch)
        else if Ch in ['@'..'~'] then Csi(Ch)
        else if Length(Par) < 256 then Par := Par + Ch;
      tsOsc:
        if Ch = #7 then begin State := tsText; Osc end
        else if Ch = #27 then begin Osc; State := tsEsc; Par := '' end
        else if Ch in [#24, #26] then State := tsText
        else if Length(Par) < 4096 then Par := Par + Ch;
      tsSkip:
        if Ch = #27 then State := tsEsc else if Ch in [#24, #26] then State := tsText;
    end;
  end;
end;

procedure TTerm.Resize(ACols, ARows: Integer);
var
  I: Integer;

  procedure Fit(var L: TTermRows; Shown: Boolean);
  var
    J, Off, K, Was: Integer;
    X: TTermCell;
  begin
    if L = nil then Exit;
    Was := Length(L);
    { the cursor stays on the screen: lines above it make room }
    if Shown then
    begin
      Off := Pen.Y - ARows + 1;
      if Off > 0 then
      begin
        ScrollUp(0, Rows - 1, Off);
        Dec(Pen.Y, Off);
      end;
    end;
    SetLength(L, ARows);
    X := Default(TTermCell);
    for J := 0 to ARows - 1 do
    begin
      K := 0;
      if J < Was then K := Length(L[J].C);
      if K < ACols then
      begin
        SetLength(L[J].C, ACols);
        for K := K to ACols - 1 do L[J].C[K] := X;
      end;
    end;
  end;

begin
  if ACols < 2 then ACols := 2;
  if ARows < 1 then ARows := 1;
  if (ACols = Cols) and (ARows = Rows) then Exit;
  Fit(Scr, True);
  Fit(Other, False);
  for I := 0 to High(Scr) do Scr[I].Wrapped := Scr[I].Wrapped and (ACols = Cols);
  I := Length(Tabs);
  SetLength(Tabs, ACols);
  for I := I to ACols - 1 do Tabs[I] := I mod 8 = 0;
  Cols := ACols; Rows := ARows;
  Top_ := 0; Bot := Rows - 1; Late := False;
  if Pen.X >= Cols then Pen.X := Cols - 1;
  if Pen.Y >= Rows then Pen.Y := Rows - 1;
  if Kept.X >= Cols then Kept.X := Cols - 1;
  if Kept.Y >= Rows then Kept.Y := Rows - 1;
  if KeptOther.X >= Cols then KeptOther.X := Cols - 1;
  if KeptOther.Y >= Rows then KeptOther.Y := Rows - 1;
  Inc(Rev);
end;

function TTerm.Text(X0, Y0, X1, Y1: Integer): AnsiString;
var
  I, J, A, B, E: Integer;
  R: PTermRow;
begin
  Result := '';
  for J := Y0 to Y1 do
  begin
    if (J < -BackCount) or (J >= Rows) then Continue;
    R := Row(J);
    A := 0; B := Length(R^.C);
    if B > Cols then B := Cols;
    if J = Y0 then A := X0;
    if (J = Y1) and (X1 < B) then B := X1;
    { spaces at the end of a line are only empty cells }
    E := B;
    if (B = Cols) or (J < Y1) then while (E > A) and (R^.C[E - 1].Ch in [0, 32]) and not R^.Wrapped do Dec(E);
    for I := A to E - 1 do
    begin
      if R^.C[I].At and taTail <> 0 then Continue;
      if R^.C[I].Ch = 0 then Result := Result + ' ' else Result := Result + CpText(R^.C[I].Ch);
      if R^.C[I].Mark <> 0 then Result := Result + CpText(R^.C[I].Mark);
    end;
    if (J < Y1) and not R^.Wrapped then Result := Result + LineEnding;
  end;
end;

procedure TTerm.WordAt(X, Y: Integer; out A, B: Integer);
var
  R: PTermRow;

  function In_(I: Integer): Boolean;
  begin
    if (I < 0) or (I >= Cols) or (I > High(R^.C)) then Exit(False);
    Result := (R^.C[I].At and taTail <> 0) or (R^.C[I].Ch > 32) and
              ((R^.C[I].Ch > 127) or (AnsiChar(R^.C[I].Ch) in ['0'..'9', 'A'..'Z', 'a'..'z', '_', '-', '.', '/', '\', ':', '~', '@', '%', '+', '#', '=', '?', '&']));
  end;

begin
  R := Row(Y);
  A := X; B := X + 1;
  if not In_(X) then Exit;
  while In_(A - 1) do Dec(A);
  while In_(B) do Inc(B);
end;

{ ---- to the program ---------------------------------------------------------- }

function TTerm.KeyBytes(K: Word; M: Byte): RawByteString;
var
  P: Integer;

  function Letter(Ch: AnsiChar): RawByteString;        { arrows, Home, End, F1 to F4 }
  begin
    if P > 1 then Result := #27'[1;' + IntToStr(P) + Ch
    else if Ch in ['P'..'S'] then Result := #27'O' + Ch
    else if KeysApp then Result := #27'O' + Ch
    else Result := #27'[' + Ch;
  end;

  function Number(N: Integer): RawByteString;
  begin
    if P > 1 then Result := #27'[' + IntToStr(N) + ';' + IntToStr(P) + '~' else Result := #27'[' + IntToStr(N) + '~';
  end;

const
  FN: array[5..12] of Byte = (15, 17, 18, 19, 20, 21, 23, 24);
begin
  Result := '';
  P := 1 + Ord(M and kmShift <> 0) + 2 * Ord(M and kmAlt <> 0) + 4 * Ord(M and kmCtrl <> 0);
  case K of
    kkUp: Exit(Letter('A'));
    kkDown: Exit(Letter('B'));
    kkRight: Exit(Letter('C'));
    kkLeft: Exit(Letter('D'));
    kkHome: Exit(Letter('H'));
    kkEnd: Exit(Letter('F'));
    kkIns: Exit(Number(2));
    kkDel: Exit(Number(3));
    kkPgUp: Exit(Number(5));
    kkPgDn: Exit(Number(6));
    kkF1..kkF1 + 3: Exit(Letter(Chr(Ord('P') + K - kkF1)));
    kkF1 + 4..kkF12: Exit(Number(FN[K - kkF1 + 1]));
    kkEnter: Result := #13;
    kkEsc: Result := #27;
    kkTab: if M and kmShift <> 0 then Exit(#27'[Z') else Result := #9;
    kkBack: if M and kmCtrl <> 0 then Result := #8 else Result := #127;
    kkSpace: if M and kmCtrl <> 0 then Result := #0 else if M and kmAlt <> 0 then Result := ' ';
  else
    if M and kmCtrl <> 0 then
      case K of
        Ord('A')..Ord('Z'): Result := Chr(K - 64);
        Ord('['): Result := #27;
        Ord('\'): Result := #28;
        Ord(']'): Result := #29;
        Ord('2'): Result := #0;
        Ord('6'): Result := #30;
        Ord('/'), Ord('-'): Result := #31;
      end
    else if M and kmAlt <> 0 then
      case K of
        Ord('A')..Ord('Z'): if M and kmShift <> 0 then Result := Chr(K) else Result := Chr(K + 32);
        33..64, 91..96: Result := Chr(K);
      end;
  end;
  if (Result <> '') and (M and kmAlt <> 0) then Result := #27 + Result;
end;

function TTerm.PasteBytes(const S: AnsiString): RawByteString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    case S[I] of
      #13: Result := Result + #13;
      #10: if (I = 1) or (S[I - 1] <> #13) then Result := Result + #13;
      #9: Result := Result + #9;
      { nothing in the text may end the pasting or press keys }
      #0..#8, #11, #12, #14..#31, #127: ;
    else Result := Result + S[I];
    end;
  if Paste_ and (Result <> '') then Result := #27'[200~' + Result + #27'[201~';
end;

{ Button: 1 left, 2 right, 3 middle, as in dngwin; X, Y from 0 }
function TTerm.MouseBytes(What: TTermAct; Button, X, Y: Integer; M: Byte): RawByteString;
var
  B: Integer;
begin
  Result := '';
  if (Mouse = tmNone) or (X < 0) or (Y < 0) or (X >= Cols) or (Y >= Rows) then Exit;
  if (What = tpMove) and ((Mouse = tmPress) or (Mouse = tmDrag) and (Button = 0)) then Exit;
  case Button of
    1: B := 0; 2: B := 2; 3: B := 1;
  else B := 3;
  end;
  if What = tpWheelUp then B := 64 else if What = tpWheelDown then B := 65;
  if What = tpMove then Inc(B, 32);
  if M and kmShift <> 0 then Inc(B, 4);
  if M and kmAlt <> 0 then Inc(B, 8);
  if M and kmCtrl <> 0 then Inc(B, 16);
  if MouseSgr then
  begin
    Result := #27'[<' + IntToStr(B) + ';' + IntToStr(X + 1) + ';' + IntToStr(Y + 1);
    if What = tpUp then Result := Result + 'm' else Result := Result + 'M';
  end
  else if (X < 223) and (Y < 223) then
  begin
    if What = tpUp then B := B or 3;
    Result := #27'[M' + Chr(32 + B) + Chr(33 + X) + Chr(33 + Y);
  end;
end;

{ ---- which program ------------------------------------------------------------ }

function FileThere(const F: AnsiString): Boolean;
var
  E: TEntry;
begin
  Result := Stat(F, E, True) and not E.IsDir;
end;

function InPath(const Name: AnsiString): AnsiString;
var
  P, D: AnsiString;
  I: Integer;
begin
  P := EnvStr('PATH') + PathSeparator;
  while P <> '' do
  begin
    I := Pos(PathSeparator, P);
    D := StringReplace(Copy(P, 1, I - 1), '"', '', [rfReplaceAll]);
    System.Delete(P, 1, I);
    if (D <> '') and FileThere(JoinPath(D, Name)) then Exit(JoinPath(D, Name));
  end;
  Result := '';
end;

{ Words, of which some are in quotes }
function SplitLine(const S: AnsiString): TStrings_;
var
  I: Integer;
  X: AnsiString;
  In_, Has: Boolean;
begin
  Result := nil; X := ''; In_ := False; Has := False;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = ' ') and not In_ then
    begin
      if Has then begin SetLength(Result, Length(Result) + 1); Result[High(Result)] := X end;
      X := ''; Has := False;
    end
    else if S[I] = '"' then begin In_ := not In_; Has := True end
    else begin X := X + S[I]; Has := True end;
end;

function ShellArgs(const Want: AnsiString): TStrings_;
var
  X: AnsiString;

  procedure One(const S: AnsiString);
  begin
    SetLength(Result, 1);
    Result[0] := S;
  end;

begin
  Result := nil;
  X := EnvStr('DNR_SHELL');
  if X = '' then X := Want;
  if X <> '' then
  begin
    if FileThere(X) then One(X) else Result := SplitLine(X);
    if Result <> nil then
    begin
      if (Pos('/', Result[0]) = 0) and (Pos('\', Result[0]) = 0) then
      begin
        X := InPath(Result[0]);
{$IFDEF MSWINDOWS}
        if X = '' then X := InPath(Result[0] + '.exe');
{$ENDIF}
        if X <> '' then Result[0] := X;
      end;
      Exit;
    end;
  end;
{$IFDEF MSWINDOWS}
  X := InPath('pwsh.exe');
  if X = '' then X := InPath('powershell.exe');
  if X <> '' then
  begin
    SetLength(Result, 2);
    Result[0] := X; Result[1] := '-NoLogo';
    Exit;
  end;
  X := EnvStr('COMSPEC');
  if X = '' then X := 'cmd.exe';
  One(X);
{$ELSE}
  X := EnvStr('SHELL');
  if (X = '') or not FileThere(X) then X := '/bin/sh';
  One(X);
{$ENDIF}
end;

function ShellName(const A: TStrings_): AnsiString;
begin
  if A = nil then Exit('');
  Result := NameOf(A[0]);
  if LowerCase(Copy(Result, Length(Result) - 3, 4)) = '.exe' then SetLength(Result, Length(Result) - 4);
end;

{ ---- the program in its terminal ------------------------------------------------ }

destructor TPty.Destroy;
begin
  Stop;
  inherited Destroy;
end;

procedure TPty.Write_(const S: RawByteString);
begin
  if S = '' then Exit;
  Rest := Rest + S;
  LastAt := NowMs;
  Push_;
end;

{$IFDEF MSWINDOWS}

type
  TNewCon = function(Size: LongInt; HIn, HOut: THandle; Flags: DWORD; out Con: Pointer): HRESULT; stdcall;
  TSizeCon = function(Con: Pointer; Size: LongInt): HRESULT; stdcall;
  TEndCon = procedure(Con: Pointer); stdcall;
  TInfoEx = record SI: TStartupInfoW; List: Pointer end;
  TLimits = record
    Time1, Time2: Int64;
    Flags: DWORD;
    MinSet, MaxSet: PtrUInt;
    Active: DWORD;
    Affinity: PtrUInt;
    Priority, Scheduling: DWORD;
    Counts: array[0..5] of Int64;
    Memory: array[0..3] of PtrUInt;
  end;

function InitializeProcThreadAttributeList(L: Pointer; N, Flags: DWORD; var Size: PtrUInt): BOOL; stdcall; external 'kernel32.dll';
function UpdateProcThreadAttribute(L: Pointer; Flags: DWORD; What: PtrUInt; V: Pointer; Size: PtrUInt; Old, OldSize: Pointer): BOOL;
  stdcall; external 'kernel32.dll';
function SetInformationJobObject(J: THandle; What: DWORD; P: Pointer; Size: DWORD): BOOL; stdcall; external 'kernel32.dll';
function QueryInformationJobObject(J: THandle; What: DWORD; P: Pointer; Size: DWORD; Got: Pointer): BOOL; stdcall; external 'kernel32.dll';
function CreateJobObjectW(SA: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function TerminateJobObject(J: THandle; Code: UINT): BOOL; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(J, P: THandle): BOOL; stdcall; external 'kernel32.dll';

var
  NewCon: TNewCon = nil;
  SizeCon: TSizeCon = nil;
  EndCon: TEndCon = nil;

function ConHere: Boolean;
var
  H: THandle;
begin
  if not Assigned(NewCon) then
  begin
    H := GetModuleHandleW('kernel32.dll');
    Pointer(SizeCon) := GetProcAddress(H, 'ResizePseudoConsole');
    Pointer(EndCon) := GetProcAddress(H, 'ClosePseudoConsole');
    Pointer(NewCon) := GetProcAddress(H, 'CreatePseudoConsole');
  end;
  Result := Assigned(NewCon) and Assigned(SizeCon) and Assigned(EndCon);
end;

{ As the C library takes it apart again }
function Quoted(const S: AnsiString): AnsiString;
var
  I, N: Integer;
begin
  if (S <> '') and (Pos(' ', S) = 0) and (Pos(#9, S) = 0) and (Pos('"', S) = 0) then Exit(S);
  Result := '"'; N := 0;
  for I := 1 to Length(S) do
  begin
    if S[I] = '\' then Inc(N)
    else begin
      if S[I] = '"' then Result := Result + StringOfChar('\', N + 1);
      N := 0;
    end;
    Result := Result + S[I];
  end;
  Result := Result + StringOfChar('\', N) + '"';
end;

procedure Shut(var H: THandle);
begin
  if H <> 0 then CloseHandle(H);
  H := 0;
end;

function TPty.Start(const A: TStrings_; const Dir: AnsiString; Cols, Rows: Integer): Boolean;
const
  PSEUDOCONSOLE = $20016; JOB_LIST = $2000D; EXTENDED = $80000; UNICODE_ENV = $400; ASLEEP = 4;
var
  RIn, WOut: THandle;
  X: TInfoEx;
  B: array[0..31] of Pointer;
  N: PtrUInt;
  L: TLimits;
  PI: TProcessInformation;
  Line, Dir_: UnicodeString;
  S: AnsiString;
  I: Integer;
begin
  Result := False;
  Err := '';
  if A = nil then begin Err := 'there is no shell'; Exit end;
  if not ConHere then begin Err := 'this needs Windows 10 of 2018 (version 1809) or later'; Exit end;
  RIn := 0; WOut := 0;
  if not CreatePipe(RIn, HIn, nil, 65536) or not CreatePipe(HOut, WOut, nil, 65536) or
     (NewCon(Rows shl 16 or Cols, RIn, WOut, 0, Con) < 0) then
  begin
    Err := 'Windows gave no terminal: ' + SysErrorMessage(GetLastError);
    Con := nil;
    Shut(RIn); Shut(WOut); Shut(HIn); Shut(HOut);
    Exit;
  end;
  Shut(RIn); Shut(WOut);
  { everything that is started in it ends with it }
  Job := CreateJobObjectW(nil, nil);
  FillChar(L, SizeOf(L), 0);
  L.Flags := $2000;
  SetInformationJobObject(Job, 9, @L, SizeOf(L));
  S := '';
  for I := 0 to High(A) do begin if I > 0 then S := S + ' '; S := S + Quoted(A[I]) end;
  Line := UTF8Decode(S);
  UniqueString(Line);
  Dir_ := UTF8Decode(Dir);
  FillChar(X, SizeOf(X), 0);
  X.SI.cb := SizeOf(X);
  { without this it would write to where dn itself writes, if that is not a console }
  X.SI.dwFlags := STARTF_USESTDHANDLES;
  N := SizeOf(B);
  X.List := @B;
  FillChar(PI, SizeOf(PI), 0);
  Result := InitializeProcThreadAttributeList(X.List, 2, 0, N) and
            UpdateProcThreadAttribute(X.List, 0, PSEUDOCONSOLE, Con, SizeOf(Pointer), nil, nil) and
            UpdateProcThreadAttribute(X.List, 0, JOB_LIST, @Job, SizeOf(Job), nil, nil) and
            CreateProcessW(nil, PWideChar(Line), nil, nil, False, EXTENDED or UNICODE_ENV, nil, PWideChar(Dir_), X.SI, PI);
  if not Result then
  begin
    { a program from the Microsoft Store does not start inside a job, but can be put into one }
    N := SizeOf(B);
    Result := InitializeProcThreadAttributeList(X.List, 1, 0, N) and
              UpdateProcThreadAttribute(X.List, 0, PSEUDOCONSOLE, Con, SizeOf(Pointer), nil, nil) and
              CreateProcessW(nil, PWideChar(Line), nil, nil, False, EXTENDED or UNICODE_ENV or ASLEEP, nil, PWideChar(Dir_), X.SI, PI);
    if Result then
    begin
      if not AssignProcessToJobObject(Job, PI.hProcess) then Shut(Job);
      ResumeThread(PI.hThread);
    end;
  end;
  if not Result then
  begin
    Err := SysErrorMessage(GetLastError);
    Stop;
    Exit;
  end;
  CloseHandle(PI.hThread);
  Proc := PI.hProcess;
  Running := True;
  EndAt := 0;
  LastAt := NowMs;
end;

procedure TPty.Push_;
var
  Done_: DWORD;
begin
  if (HIn = 0) or (Rest = '') then Exit;
  { the console takes it at once; more than the pipe holds waits here }
  Done_ := 0;
  if Length(Rest) > 4096 then
  begin
    if WriteFile(HIn, Rest[1], 4096, Done_, nil) then System.Delete(Rest, 1, Done_) else Rest := '';
  end
  else begin WriteFile(HIn, Rest[1], Length(Rest), Done_, nil); Rest := '' end;
end;

function TPty.Read_: RawByteString;
var
  N, Got, Code: DWORD;
begin
  Result := '';
  if HOut = 0 then begin Running := False; Exit end;
  Push_;
  while Length(Result) < 256 * 1024 do
  begin
    N := 0;
    if not PeekNamedPipe(HOut, nil, 0, nil, @N, nil) or (N = 0) then Break;
    if N > 65536 then N := 65536;
    SetLength(Result, Length(Result) + N);
    if not ReadFile(HOut, Result[Length(Result) - N + 1], N, Got, nil) then Got := 0;
    SetLength(Result, Length(Result) - N + Got);
    if Got = 0 then Break;
  end;
  if Result <> '' then begin LastAt := NowMs; if EndAt <> 0 then EndAt := NowMs; Exit end;
  if Running and (WaitForSingleObject(Proc, 0) = WAIT_OBJECT_0) then
    { the console still writes the last lines after that }
    if EndAt = 0 then EndAt := NowMs
    else if NowMs - EndAt > 150 then
    begin
      GetExitCodeProcess(Proc, Code);
      ExitCode := Integer(Code);
      Running := False;
    end;
end;

procedure TPty.Resize(Cols, Rows: Integer);
begin
  if Con <> nil then begin SizeCon(Con, Rows shl 16 or Cols); LastAt := NowMs end;
end;

procedure TPty.Stop;
var
  C: Pointer;
begin
  Running := False;
  if Job <> 0 then TerminateJobObject(Job, 1);
  Shut(Job); Shut(Proc);
  { in this order: ending the console waits until somebody has read all of it, or nobody can }
  Shut(HIn); Shut(HOut);
  C := Con;
  Con := nil;
  if C <> nil then EndCon(C);
  Rest := '';
end;

function QueryFullProcessImageNameW(P: THandle; Flags: DWORD; Name: PWideChar; var Size: DWORD): BOOL; stdcall; external 'kernel32.dll';
function GetProcessId(P: THandle): DWORD; stdcall; external 'kernel32.dll';

function TPty.Working: Boolean;
var
  L: record All, Count: DWORD; Id: array[0..255] of PtrUInt end;
  W: array[0..1023] of WideChar;
  I: Integer;
  H: THandle;
  N: DWORD;
  S: AnsiString;
begin
  Result := False;
  Other := '';
  if not Running or (Job = 0) then Exit;
  L.Count := 0;
  { with more than that it fails, and has still filled the list }
  QueryInformationJobObject(Job, 3, @L, SizeOf(L), nil);
  for I := 0 to Integer(L.Count) - 1 do
  begin
    if (I > High(L.Id)) or (L.Id[I] = GetProcessId(Proc)) then Continue;
    S := '';
    H := OpenProcess($1000, False, L.Id[I]);
    if H = 0 then Continue;
    N := Length(W);
    if QueryFullProcessImageNameW(H, 0, W, N) then S := NameOf(UTF8Encode(UnicodeString(PWideChar(@W[0]))));
    CloseHandle(H);
    if LowerCase(Copy(S, Length(S) - 3, 4)) = '.exe' then SetLength(S, Length(S) - 4);
    { Windows itself adds these }
    if (LowerCase(S) = 'conhost') or (LowerCase(S) = 'openconsole') then Continue;
    Other := S;
    Exit(True);
  end;
end;

{$ELSE}

const
{$IF DEFINED(LINUX)}
  {$IF DEFINED(CPUPOWERPC64) OR DEFINED(CPUPOWERPC)}
  UNLOCK = $80045431; NUMBER = $40045430; SETSIZE = $80087467; SETTY = $540E; INFRONT = $40047477;
  {$ELSE}
  UNLOCK = $40045431; NUMBER = $80045430; SETSIZE = $5414; SETTY = $540E; INFRONT = $540F;
  {$ENDIF}
  NOCTTY = $100; CLOEXEC = $80000;
{$ELSEIF DEFINED(DARWIN)}
  GRANT = $20007454; UNLOCK = $20007452; PTNAME = $40807453; SETSIZE = $80087467; SETTY = $20007461; INFRONT = $40047477;
  NOCTTY = $20000; CLOEXEC = $1000000;
{$ELSE}
  NUMBER = $4004740F; SETSIZE = $80087467; SETTY = $20007461; INFRONT = $40047477;
  NOCTTY = $8000; CLOEXEC = $100000;
{$ENDIF}

type
  TSize = record Rows, Cols, X, Y: Word end;

{ The two ends of a new terminal }
function NewPty(out Master: cint; out Slave: AnsiString): Boolean;
var
  N: cint;
{$IFDEF DARWIN}
  Name: array[0..127] of AnsiChar;
{$ENDIF}
begin
  Result := False;
  Slave := '';
{$IF DEFINED(LINUX)}
  Master := fpOpen('/dev/ptmx', O_RDWR or NOCTTY or CLOEXEC);
  if Master < 0 then Exit;
  N := 0;
  if (fpIOCtl(Master, UNLOCK, @N) <> 0) or (fpIOCtl(Master, NUMBER, @N) <> 0) then begin fpClose(Master); Exit end;
  Slave := '/dev/pts/' + IntToStr(N);
{$ELSEIF DEFINED(DARWIN)}
  Master := fpOpen('/dev/ptmx', O_RDWR or NOCTTY or CLOEXEC);
  if Master < 0 then Exit;
  FillChar(Name, SizeOf(Name), 0);
  N := 0;
  if (fpIOCtl(Master, GRANT, @N) <> 0) or (fpIOCtl(Master, UNLOCK, @N) <> 0) or (fpIOCtl(Master, PTNAME, @Name) <> 0) then
  begin fpClose(Master); Exit end;
  Slave := PAnsiChar(@Name);
{$ELSE}
  Master := Do_SysCall(504, O_RDWR or NOCTTY or CLOEXEC);          { posix_openpt }
  if Master < 0 then Exit;
  N := 0;
  if fpIOCtl(Master, NUMBER, @N) <> 0 then begin fpClose(Master); Exit end;
  Slave := '/dev/pts/' + IntToStr(N);
{$ENDIF}
  Result := True;
end;

function TPty.Start(const A: TStrings_; const Dir: AnsiString; Cols, Rows: Integer): Boolean;
var
  Slave, Exe, Arg0: AnsiString;
  Env: array of AnsiString;
  EnvP, ArgP: array of PChar;
  I, S, N: cint;
  P: PPChar;
  X: AnsiString;
  Z: TSize;
  Mask: TSigSet;
begin
  Result := False;
  Err := '';
  if A = nil then begin Err := 'there is no shell'; Exit end;
  Exe := A[0];
  if Pos('/', Exe) = 0 then Exe := InPath(Exe);
  if (Exe = '') or not FileThere(Exe) then begin Err := A[0] + ' is not there'; Exit end;
  { everything is ready before the fork: after it nothing may be allocated }
  Env := nil;
  P := envp;
  while (P <> nil) and (P^ <> nil) do
  begin
    X := P^;
    if (Pos('TERM=', X) <> 1) and (Pos('COLORTERM=', X) <> 1) and (Pos('TERM_PROGRAM', X) <> 1) and (Pos('COLUMNS=', X) <> 1) and
       (Pos('LINES=', X) <> 1) and (Pos('VTE_VERSION=', X) <> 1) then
    begin SetLength(Env, Length(Env) + 1); Env[High(Env)] := X end;
    Inc(P);
  end;
  SetLength(Env, Length(Env) + 3);
  Env[High(Env) - 2] := 'TERM=xterm-256color';
  Env[High(Env) - 1] := 'COLORTERM=truecolor';
  Env[High(Env)] := 'TERM_PROGRAM=dn';
  SetLength(EnvP, Length(Env) + 1);
  for I := 0 to High(Env) do EnvP[I] := PChar(Env[I]);
  EnvP[High(EnvP)] := nil;
  Arg0 := A[0];
{$IFDEF DARWIN}
  { a program that is started from the Finder has no PATH worth the name; a login shell makes one }
  if Length(A) = 1 then Arg0 := '-' + NameOf(A[0]);
{$ENDIF}
  SetLength(ArgP, Length(A) + 1);
  ArgP[0] := PChar(Arg0);
  for I := 1 to High(A) do ArgP[I] := PChar(A[I]);
  ArgP[High(ArgP)] := nil;
  if not NewPty(Fd, Slave) then begin Fd := -1; Err := 'the system gave no terminal: ' + SysErrorMessage(fpGetErrno); Exit end;
  Z.Rows := Rows; Z.Cols := Cols; Z.X := 0; Z.Y := 0;
  fpIOCtl(Fd, SETSIZE, @Z);
  Pid := fpFork;
  if Pid = 0 then
  begin
    fpSetSid;
    S := fpOpen(PChar(Slave), O_RDWR);
    if S < 0 then fpExit(126);
    N := 0;
    fpIOCtl(S, SETTY, Pointer(PtrInt(N)));
    fpDup2(S, 0); fpDup2(S, 1); fpDup2(S, 2);
    for I := 3 to 255 do fpClose(I);
    { what dn ignores would be ignored by everything that is started here }
    for I := 1 to 31 do if not (I in [9, 17, 19]) then fpSignal(I, SignalHandler(SIG_DFL));
    fpSigEmptySet(Mask);
    fpSigProcMask(SIG_SETMASK, @Mask, nil);
    if (Dir = '') or (fpChDir(PChar(Dir)) <> 0) then fpChDir('/');
    fpExecve(PChar(Exe), @ArgP[0], @EnvP[0]);
    fpExit(127);
  end;
  if Pid < 0 then
  begin
    Err := SysErrorMessage(fpGetErrno);
    fpClose(Fd); Fd := -1; Pid := 0;
    Exit;
  end;
  fpFcntl(Fd, F_SETFL, fpFcntl(Fd, F_GETFL, 0) or O_NONBLOCK);
  Running := True;
  LastAt := NowMs;
  Result := True;
end;

procedure TPty.Push_;
var
  N: TsSize;
begin
  while (Rest <> '') and (Fd > 0) do
  begin
    N := fpWrite(Fd, Rest[1], Length(Rest));
    if N <= 0 then
    begin
      if (N < 0) and (fpGetErrno <> ESysEAGAIN) and (fpGetErrno <> ESysEINTR) then Rest := '';
      Exit;
    end;
    System.Delete(Rest, 1, N);
  end;
end;

function TPty.Read_: RawByteString;
var
  B: array[0..16383] of Byte;
  N: TsSize;
  St: cint;
  Ended: Boolean;
  L: Integer;
begin
  Result := '';
  if (Fd <= 0) or not Running then Exit;
  Push_;
  Ended := False;
  while Length(Result) < 256 * 1024 do
  begin
    N := fpRead(Fd, B, SizeOf(B));
    if N > 0 then
    begin
      L := Length(Result);
      SetLength(Result, L + N);
      Move(B, Result[L + 1], N);
      Continue;
    end;
    if (N < 0) and (fpGetErrno = ESysEINTR) then Continue;
    { EIO: nobody has the other end any more }
    Ended := (N = 0) or (fpGetErrno <> ESysEAGAIN);
    Break;
  end;
  if Result <> '' then LastAt := NowMs;
  if (Pid > 0) and (Ended or (EndAt = 0)) then
    if fpWaitPid(Pid, St, WNOHANG) = Pid then
    begin
      if wifexited(St) then ExitCode := wexitstatus(St) else ExitCode := 128 + wtermsig(St);
      Pid := 0;
      EndAt := NowMs;
    end;
  { a job it left behind may keep the terminal open }
  if (Result = '') and (Pid = 0) and (Ended or (NowMs - EndAt > 150)) then Running := False;
end;

procedure TPty.Resize(Cols, Rows: Integer);
var
  Z: TSize;
begin
  if Fd <= 0 then Exit;
  Z.Rows := Rows; Z.Cols := Cols; Z.X := 0; Z.Y := 0;
  fpIOCtl(Fd, SETSIZE, @Z);
  LastAt := NowMs;
end;

procedure TPty.Stop;
var
  St: cint;
  I: Integer;
begin
  Running := False;
  if Pid > 0 then
  begin
    fpKill(-Pid, SIGHUP);
    fpKill(-Pid, SIGCONT);
  end;
  if Fd > 0 then fpClose(Fd);
  Fd := -1;
  if Pid > 0 then
  begin
    { one that does not listen is ended }
    for I := 1 to 40 do
      if fpWaitPid(Pid, St, WNOHANG) = 0 then Sleep(5) else begin Pid := 0; Break end;
    if Pid > 0 then begin fpKill(-Pid, SIGKILL); fpWaitPid(Pid, St, 0) end;
  end;
  Pid := 0;
  Rest := '';
end;

function TPty.Working: Boolean;
var
  N: cint;
begin
  N := 0;
  Result := Running and (Pid > 0) and (fpIOCtl(Fd, INFRONT, @N) = 0) and (N > 0) and (N <> Pid);
end;

{$ENDIF}

end.
