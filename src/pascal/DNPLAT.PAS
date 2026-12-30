{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revival (DNR) - Cross-Platform Hardware & OS Layer
//  Pure portable Free Pascal (Windows i386/x86_64/aarch64 & POSIX/Unix
//  Linux/macOS/BSD on any architecture). Zero inline assembly, zero
//  external C library dependencies.
//
/////////////////////////////////////////////////////////////////////////}

unit DNPlat;
{$IFDEF FPC}
  {$MODE OBJFPC}
  {$H-}
  {$PACKRECORDS C}
{$ENDIF}

interface

const
  platEvNothing   = $0000;
  platEvMouseDown = $0001;
  platEvMouseUp   = $0002;
  platEvMouseMove = $0004;
  platEvMouseAuto = $0008;

  platMbLeft      = $01;
  platMbRight     = $02;
  platMbMiddle    = $04;

  { ShiftState bits matching Turbo Vision / BIOS }
  platRightShift  = $01;
  platLeftShift   = $02;
  platCtrlShift   = $04;
  platAltShift    = $08;

type
  TPlatMouseEv = record
    What: Word;
    Buttons: Byte;
    Double: Boolean;
    X, Y: Integer;
  end;

  PPlatCells = ^TPlatCells;
  TPlatCells = array[0..$FFFFFF] of LongWord;      { as TCell in OBJECTS.PAS }

var
  PlatUseCP866: Boolean = False;
  { A key gives one byte in the code page of the screen, or ? if the letter is not there. For the
    parts that know more than that, PlatLetter is what was really typed when that was beyond ASCII,
    and 0 with every other key. PlatLetterKey is the code that this key has got }
  PlatLetter: LongWord = 0;
  PlatLetterKey: Word = 0;
  PlatKeyShift: Byte = 0;               { what was held with the last key; PlatGetShiftState is about now }

const
  PlatWheel = $110001;                  { PlatLetter, when an arrow key was the wheel of the mouse }
  PlatPicAttr = $07;
  PlatNoColour = $FFFFFFFF;             { those of the cell }
  platBold = 1; platDim = 2; platItalic = 4; platUnder = 8; platStrike = 16;

var
  PlatLooksLost: Boolean = False;       { there were too many: forget them all, and draw everything again }

{ A number for Ext of a cell: this character, with marks, and these colours, $RRGGBB. Wide: it takes
  two cells, and the second one has the next number. 0: there is no more room, see PlatLooksLost }
function  PlatLook(const Text: ShortString; Fg, Bg: LongWord; Style: Byte; Wide: Boolean): Word;
procedure PlatForgetLooks;
function  PlatLooksFull: Boolean;
{ Bytes from 128 on at the beginning of P are UTF-8, and not of the code page. Bytes: how many }
function  PlatIsUtf8(P: PChar; Len: LongInt; out Bytes: LongInt): Boolean;
function  PlatPutUtf8(D: PPlatCells; P: PChar; Len, Room: LongInt; Attr: Byte): LongInt;
{ Cells of a character: 0, 1 or 2 }
function  PlatWidth(Cp: LongWord): Integer;
{ The character of the code page that is this one, or #0 }
function  PlatToPage(Cp: LongWord): Char;
function  PlatUtf8(Cp: LongWord): ShortString;
{ The capital of a Latin, Greek or Cyrillic letter, and anything else as it is }
function  PlatUpper(Cp: LongWord): LongWord;
function  PlatLower(Cp: LongWord): LongWord;
{ The character at P: how many bytes, 0 when it is not UTF-8 }
function  PlatChar(P: PChar; Left: LongInt; out Cp: LongWord): Integer;

{ Video / Screen }
procedure PlatInitVideo(var W, H: Word);
procedure PlatDoneVideo;
procedure PlatGetScreenSize(var W, H: Word);
procedure PlatFlushScreen(Buf: PPlatCells; W, H: Word;
                          CurX, CurY: Integer; CurLines: Word;
                          ForceFull: Boolean);
function  PlatCheckResize(var NewW, NewH: Word): Boolean;
procedure PlatClearNativeScreen;

{ A picture of W x H cells. Each has two pixels, one above the other. The answer is a number for
  Ext of its first cell; the others follow, row by row, and 0 means that there is no room. The
  cells can stand anywhere, as those of a window that moves do; where the colour is not
  PlatPicAttr there is a shadow. Pix: W x 2H of $RRGGBB, which have to stay until the next call.
  Id is 0 before the first one }
function  PlatPicture(var Id: Integer; W, H: Integer; Pix: Pointer): Word;
procedure PlatPictureEnd(var Id: Integer);
{ How many colours a picture can have: 16, 256 or 16777216 }
function  PlatColours: LongInt;

{ Where the settings go: this folder, that of the program, when files can be written there, and
  otherwise the one that the system has for settings. Both end with a slash }
function  PlatSettingsDir(const Dir: ShortString): ShortString;

{ Events (separate key & mouse queues - never drops events) }
procedure PlatInitEvents;
procedure PlatDoneEvents;
function  PlatPollKey(var KeyCode: Word; var Shift: Byte): Boolean;
{ Puts back a key, ahead of those still waiting. Return the last one read first. }
procedure PlatReturnKey(KeyCode: Word; Shift: Byte);
procedure PlatReturnLetter(Letter: LongWord);
{ The letter or digit that was pressed together with Ctrl and Alt, or #0 }
function  PlatCtrlAlt(KeyCode: Word): Char;
function  PlatKeyPressed: Boolean;
function  PlatPollMouse(var Ev: TPlatMouseEv): Boolean;
function  PlatGetShiftState: Byte;
function  PlatHasMouse: Boolean;
procedure PlatWaitEvent(TimeoutMs: LongWord);

{ Time / Sleep / Sound }
function  PlatGetTickMs: QWord;
function  PlatGetBiosTicks: LongInt;
procedure PlatSleepMs(Ms: LongWord);
procedure PlatBeep(Freq, DurMs: Word);

{ Filesystem / Memory / Drives / Shell / Clipboard }
function  PlatDiskFree(const Path: String): Int64;
function  PlatDiskSize(const Path: String): Int64;
procedure PlatGetMemoryInfo(var TotalPhys, AvailPhys: Int64);
procedure PlatGetMemoryDetails(var TotalPhys, AvailPhys, TotalSwap, AvailSwap,
                               HeapUsed, HeapTotal, HeapFree: Int64);
procedure PlatGetSystemDetails(var OSName, ArchName, HostName, CPUModel: String;
                               var CPUCores: LongInt);
type
  TPlatSubDirProc = procedure(const Name: String; UserData: Pointer);

function  PlatIsReparseOrSymlink(const FullPath: String): Boolean;
procedure PlatScanSubDirs(const FullPath: String; CountLen: Boolean;
                          OnSubDir: TPlatSubDirProc; UserData: Pointer;
                          var DirSize: Int64; var FileCount: LongInt);
function  PlatGetDrivesMask: LongWord;
function  PlatRunShell(const Cmd: String): Integer;
function  PlatClipboardAvailable: Boolean;
function  PlatClipboardSet(const Data: AnsiString): Boolean;
function  PlatClipboardGet: AnsiString;
function  PlatIsUnix: Boolean;
function  PlatExpandPath(const P: String): String;
{ The Unicode character a screen byte stands for }
function  PlatByteToWide(B: Byte): WideChar;

implementation

uses
  SysUtils
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
{$IFDEF UNIX}
  , BaseUnix, Unix, TermIO
{$ENDIF}
  ;

{ =========================================================================
  CP437 / CP866 to Unicode BMP mapping tables
  ========================================================================= }

const
  { Control characters $00..$1F mapped to authentic IBM PC CP437 glyphs }
  CP437_Low: array[0..31] of WideChar = (
    #$0020, #$263A, #$263B, #$2665, #$2666, #$2663, #$2660, #$2022,
    #$25D8, #$25CB, #$25D9, #$2642, #$2640, #$266A, #$266B, #$263C,
    #$25BA, #$25C4, #$2195, #$203C, #$00B6, #$00A7, #$25AC, #$21A8,
    #$2191, #$2193, #$2192, #$2190, #$221F, #$2194, #$25B2, #$25BC
  );

  { High bytes $80..$FF for CP437 (English / Western default) }
  CP437_High: array[128..255] of WideChar = (
    #$00C7, #$00FC, #$00E9, #$00E2, #$00E4, #$00E0, #$00E5, #$00E7, { 80..87 }
    #$00EA, #$00EB, #$00E8, #$00EF, #$00EE, #$00EC, #$00C4, #$00C5, { 88..8F }
    #$00C9, #$00E6, #$00C6, #$00F4, #$00F6, #$00F2, #$00FB, #$00F9, { 90..97 }
    #$00FF, #$00D6, #$00DC, #$00A2, #$00A3, #$00A5, #$20A7, #$0192, { 98..9F }
    #$00E1, #$00ED, #$00F3, #$00FA, #$00F1, #$00D1, #$00AA, #$00BA, { A0..A7 }
    #$00BF, #$2310, #$00AC, #$00BD, #$00BC, #$00A1, #$00AB, #$00BB, { A8..AF }
    #$2591, #$2592, #$2593, #$2502, #$2524, #$2561, #$2562, #$2556, { B0..B7 }
    #$2555, #$2563, #$2551, #$2557, #$255D, #$255C, #$255B, #$2510, { B8..BF }
    #$2514, #$2534, #$252C, #$251C, #$2500, #$253C, #$255E, #$255F, { C0..C7 }
    #$255A, #$2554, #$2569, #$2566, #$2560, #$2550, #$256C, #$2567, { C8..CF }
    #$2568, #$2564, #$2565, #$2559, #$2558, #$2552, #$2553, #$256B, { D0..D7 }
    #$256A, #$2518, #$250C, #$2588, #$2584, #$258C, #$2590, #$2580, { D8..DF }
    #$03B1, #$00DF, #$0393, #$03C0, #$03A3, #$03C3, #$00B5, #$03C4, { E0..E7 }
    #$03A6, #$0398, #$03A9, #$03B4, #$221E, #$03C6, #$03B5, #$2229, { E8..EF }
    #$2261, #$00B1, #$2265, #$2264, #$2320, #$2321, #$00F7, #$2248, { F0..F7 }
    #$00B0, #$2219, #$00B7, #$221A, #$207F, #$00B2, #$25A0, #$00A0  { F8..FF }
  );

  { High bytes $80..$FF for CP866 (Russian Cyrillic + IBM box drawing) }
  CP866_High: array[128..255] of WideChar = (
    #$0410, #$0411, #$0412, #$0413, #$0414, #$0415, #$0416, #$0417, { 80..87 }
    #$0418, #$0419, #$041A, #$041B, #$041C, #$041D, #$041E, #$041F, { 88..8F }
    #$0420, #$0421, #$0422, #$0423, #$0424, #$0425, #$0426, #$0427, { 90..97 }
    #$0428, #$0429, #$042A, #$042B, #$042C, #$042D, #$042E, #$042F, { 98..9F }
    #$0430, #$0431, #$0432, #$0433, #$0434, #$0435, #$0436, #$0437, { A0..A7 }
    #$0438, #$0439, #$043A, #$043B, #$043C, #$043D, #$043E, #$043F, { A8..AF }
    #$2591, #$2592, #$2593, #$2502, #$2524, #$2561, #$2562, #$2556, { B0..B7 }
    #$2555, #$2563, #$2551, #$2557, #$255D, #$255C, #$255B, #$2510, { B8..BF }
    #$2514, #$2534, #$252C, #$251C, #$2500, #$253C, #$255E, #$255F, { C0..C7 }
    #$255A, #$2554, #$2569, #$2566, #$2560, #$2550, #$256C, #$2567, { C8..CF }
    #$2568, #$2564, #$2565, #$2559, #$2558, #$2552, #$2553, #$256B, { D0..D7 }
    #$256A, #$2518, #$250C, #$2588, #$2584, #$258C, #$2590, #$2580, { D8..DF }
    #$0440, #$0441, #$0442, #$0443, #$0444, #$0445, #$0446, #$0447, { E0..E7 }
    #$0448, #$0449, #$044A, #$044B, #$044C, #$044D, #$044E, #$044F, { E8..EF }
    #$2261, #$0451, #$0404, #$0454, #$0407, #$0457, #$040E, #$045E, { F0..F7: keep $F0 as hamburger icon }
    #$00B0, #$2219, #$00B7, #$221A, #$2116, #$00A4, #$25A0, #$00A0  { F8..FF }
  );

function DosByteToWideChar(B: Byte): WideChar;
begin
  if B < 32 then
    DosByteToWideChar := CP437_Low[B]
  else if B < 127 then
    DosByteToWideChar := WideChar(B)
  else if B = 127 then
    DosByteToWideChar := #$2302
  else if PlatUseCP866 then
    DosByteToWideChar := CP866_High[B]
  else
    DosByteToWideChar := CP437_High[B];
end;

function PlatByteToWide(B: Byte): WideChar;
begin
  PlatByteToWide := DosByteToWideChar(B);
end;

{ =========================================================================
  Shared Queue & Shadow Buffer State
  ========================================================================= }

const
  EventQueueCap = 64;

type
  TQueuedKey = record
    KeyCode: Word;
    Shift: Byte;
    Letter: LongWord;                   { when it is one beyond ASCII }
  end;

var
  KeyQ: array[0..EventQueueCap - 1] of TQueuedKey;
  KeyHead, KeyTail, KeyCount: Integer;

  MouseQ: array[0..EventQueueCap - 1] of TPlatMouseEv;
  MouseHead, MouseTail, MouseCount: Integer;

  LastClickMs: QWord;
  LastClickX, LastClickY: Integer;
  LastClickBtn: Byte;
  CurMouseBtns: Byte;
  CurMouseX, CurMouseY: Integer;
  CurShiftState: Byte;

  ShadowBuf: PPlatCells;
  ShadowCells: LongInt;
  ShadowW, ShadowH: Word;
  ShadowCurX, ShadowCurY: Integer;
  ShadowCurLines: Word;
  VideoActive: Boolean;
  EventsActive: Boolean;
  ResizeFlag: Boolean;
  CurScreenW, CurScreenH: Word;
  FallbackClip: AnsiString;

procedure EnqueueKey(KeyCode: Word; Shift: Byte);
begin
  if KeyCode = 0 then Exit;
  if KeyCount < EventQueueCap then
  begin
    KeyQ[KeyTail].KeyCode := KeyCode;
    KeyQ[KeyTail].Shift := Shift;
    KeyQ[KeyTail].Letter := 0;
    KeyTail := (KeyTail + 1) mod EventQueueCap;
    Inc(KeyCount);
  end;
end;

{ The wheel: arrow keys for the parts that know nothing else }
procedure EnqueueWheel(Up: Boolean);
var
  N: Integer;
begin
  N := KeyCount;
  if Up then EnqueueKey($4800, 0) else EnqueueKey($5000, 0);
  if KeyCount > N then KeyQ[(KeyTail + EventQueueCap - 1) mod EventQueueCap].Letter := PlatWheel;
end;

procedure PlatReturnKey(KeyCode: Word; Shift: Byte);
begin
  if (KeyCode = 0) or (KeyCount >= EventQueueCap) then Exit;
  KeyHead := (KeyHead + EventQueueCap - 1) mod EventQueueCap;
  KeyQ[KeyHead].KeyCode := KeyCode;
  KeyQ[KeyHead].Shift := Shift;
  KeyQ[KeyHead].Letter := 0;
  if (PlatLetter <> 0) and (KeyCode = PlatLetterKey) then KeyQ[KeyHead].Letter := PlatLetter;
  Inc(KeyCount);
end;

procedure PlatReturnLetter(Letter: LongWord);
begin
  PlatReturnKey(Ord('?'), 0);
  if KeyCount > 0 then KeyQ[KeyHead].Letter := Letter;
end;

{ Takes the next key out of the queue. A terminal of Unix sends a letter as the bytes of UTF-8,
  and they may come in parts }
function NextKey(var KeyCode: Word; var Shift: Byte): Boolean;
var
  U: LongWord;
  N: Integer;
begin
  PlatLetter := 0;
  NextKey := KeyCount > 0;
  if KeyCount = 0 then
  begin
    KeyCode := 0;
    Shift := CurShiftState;
    Exit;
  end;
  KeyCode := KeyQ[KeyHead].KeyCode;
  Shift := KeyQ[KeyHead].Shift;
    PlatKeyShift := Shift;
  U := KeyQ[KeyHead].Letter;
  KeyHead := (KeyHead + 1) mod EventQueueCap;
  Dec(KeyCount);
  if (U = 0) and (KeyCode >= $C2) and (KeyCode <= $F4) then
  begin
    if KeyCode >= $F0 then begin N := 3; U := KeyCode and 7 end
    else if KeyCode >= $E0 then begin N := 2; U := KeyCode and 15 end
    else begin N := 1; U := KeyCode and 31 end;
    while N > 0 do
    begin
      if KeyCount = 0 then PlatWaitEvent(25);
      if not PlatKeyPressed or (KeyQ[KeyHead].KeyCode < $80) or (KeyQ[KeyHead].KeyCode > $BF) then Break;
      U := U shl 6 or KeyQ[KeyHead].KeyCode and $3F;
      KeyHead := (KeyHead + 1) mod EventQueueCap;
      Dec(KeyCount);
      Dec(N);
    end;
    if N > 0 then U := $FFFD;
  end;
  if U = 0 then Exit;
  KeyCode := Ord(PlatToPage(U));
  if KeyCode = 0 then KeyCode := Ord('?');
  PlatLetter := U;
  PlatLetterKey := KeyCode;
end;

procedure EnqueueMouse(What: Word; Buttons: Byte; Dbl: Boolean; X, Y: Integer);
begin
  if MouseCount < EventQueueCap then
  begin
    MouseQ[MouseTail].What := What;
    MouseQ[MouseTail].Buttons := Buttons;
    MouseQ[MouseTail].Double := Dbl;
    MouseQ[MouseTail].X := X;
    MouseQ[MouseTail].Y := Y;
    MouseTail := (MouseTail + 1) mod EventQueueCap;
    Inc(MouseCount);
  end;
end;

procedure EnsureShadow(W, H: Word);
var
  Need: LongInt;
begin
  Need := LongInt(W) * LongInt(H);
  if (ShadowBuf = nil) or (ShadowCells <> Need) or (ShadowW <> W) or (ShadowH <> H) then
  begin
    if ShadowBuf <> nil then FreeMem(ShadowBuf, ShadowCells * SizeOf(LongWord));
    ShadowCells := Need;
    if Need > 0 then
    begin
      GetMem(ShadowBuf, Need * SizeOf(LongWord));
      FillChar(ShadowBuf^, Need * SizeOf(LongWord), $FF); { Force initial draw }
    end
    else
      ShadowBuf := nil;
    ShadowW := W;
    ShadowH := H;
    ShadowCurX := -1;
    ShadowCurY := -1;
    ShadowCurLines := $FFFF;
  end;
end;

{ ---- a picture on the screen ---- }

type
  TPicCell = record Up, Low: LongWord end;
  PPicCells = ^TPicCells;
  TPicCells = array[0..65535] of TPicCell;
  PPicPix = ^TPicPix;
  TPicPix = array[0..$FFFFFF] of LongWord;

const
  NoPic = $FFFFFFFF;                    { this cell shows its character }
  Dos16: array[0..15] of LongWord = (
    $000000, $0000AA, $00AA00, $00AAAA, $AA0000, $AA00AA, $AA5500, $AAAAAA,
    $555555, $5555FF, $55FF55, $55FFFF, $FF5555, $FF55FF, $FFFF55, $FFFFFF);
  { which of 16 neighbours gets the next colour first }
  Order: array[0..3, 0..3] of ShortInt = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5));

type
  TOnePic = record
    First, W, H: LongInt;                { the numbers of its cells, W = 0: nothing }
    Pix: PPicPix;
  end;

const
  FewLooks = 4096;                       { pictures leave this much to the letters }

var
  AllPics: array[1..12] of TOnePic;
  PicsOpen: Integer = 0;
  PicFresh: Boolean = False;            { it has changed since the screen was written }
  PicSeen: PPicCells = nil;              { what is on the screen; nil until the first picture }
  PicCells: LongInt = 0;

function Close16(R, G, B: Integer): LongWord;
var
  I, V, Best: Integer;
begin
  Result := 0; Best := MaxInt;
  for I := 0 to 15 do
  begin
    V := 3 * Sqr(R - Integer(Dos16[I] shr 16)) + 5 * Sqr(G - Integer(Dos16[I] shr 8 and 255)) + 2 * Sqr(B - Integer(Dos16[I] and 255));
    if V < Best then begin Best := V; Result := I end;
  end;
end;

{ The number of a colour of the 256: a cube of 6 x 6 x 6, and 24 greys }
function Close256(R, G, B: Integer): LongWord;

  function Step(V: Integer): Integer;
  begin
    if V < 48 then Step := 0 else if V < 115 then Step := 1 else Step := (V - 35) div 40;
  end;

  function Level(N: Integer): Integer;
  begin
    if N = 0 then Level := 0 else Level := 55 + 40 * N;
  end;

var
  SR, SG, SB, N, V: Integer;
begin
  SR := Step(R); SG := Step(G); SB := Step(B);
  Result := 16 + 36 * SR + 6 * SG + SB;
  N := ((R + G + B) div 3 - 3) div 10;
  if N < 0 then N := 0;
  if N > 23 then N := 23;
  V := 8 + 10 * N;
  if Sqr(R - V) + Sqr(G - V) + Sqr(B - V) < Sqr(R - Level(SR)) + Sqr(G - Level(SG)) + Sqr(B - Level(SB)) then Result := 232 + N;
end;

{ The colour as the terminal gets it. X, Y: where, for the mixing of colours it does not have }
function PicTone(C: LongWord; Shade: Boolean; X, Y: Integer): LongWord;
var
  R, G, B, D: Integer;

  function In_(V: Integer): Integer;
  begin
    if V < 0 then In_ := 0 else if V > 255 then In_ := 255 else In_ := V;
  end;

begin
  if Shade then C := C shr 2 and $3F3F3F;
  if PlatColours > 256 then Exit(C and $FFFFFF);
  R := C shr 16 and 255; G := C shr 8 and 255; B := C and 255;
  D := Order[Y and 3, X and 3] * 2 - 15;
  { black and white are there, and should stay clean }
  if (R + G + B < 24) or (R + G + B > 735) then D := 0;
  if PlatColours = 256 then
  begin
    D := D * 2 div 3;
    Exit(Close256(In_(R + D), In_(G + D), In_(B + D)));
  end;
  D := D * 4;
  Result := Close16(In_(R + D), In_(G + D), In_(B + D));
end;

{ The picture that this cell is part of, or 0 }
function PicOf(Cell: LongWord): Integer;
var
  I: Integer;
begin
  Result := 0;
  Cell := Cell shr 16;
  if (PicsOpen = 0) or (Cell = 0) then Exit;
  for I := 1 to High(AllPics) do
    if AllPics[I].W > 0 then
      if (LongInt(Cell) >= AllPics[I].First) and (LongInt(Cell) < AllPics[I].First + AllPics[I].W * AllPics[I].H) then Exit(I);
end;

{ What belongs in this cell; False: its character }
function PicHere(Cell: LongWord; out Q: TPicCell): Boolean;
var
  I: Integer;
  X, Y, N: LongInt;
begin
  Q.Up := NoPic; Q.Low := NoPic;
  Result := False;
  I := PicOf(Cell);
  if I = 0 then Exit;
  with AllPics[I] do
  begin
    N := LongInt(Cell shr 16) - First;
    X := N mod W; Y := N div W;
    N := Y * 2 * W + X;
    Q.Up := PicTone(Pix^[N], Byte(Cell shr 8) <> PlatPicAttr, X, Y * 2);
    Q.Low := PicTone(Pix^[N + W], Byte(Cell shr 8) <> PlatPicAttr, X, Y * 2 + 1);
  end;
  Result := True;
end;

{$I DNLOOK.INC}

procedure PicRoom;
var
  I: Integer;
begin
  PicsOpen := 0;
  MostLooks := UsualLooks;
  for I := 1 to High(AllPics) do
    if AllPics[I].W > 0 then
    begin
      Inc(PicsOpen);
      if AllPics[I].First - 2 < MostLooks then MostLooks := AllPics[I].First - 2;
    end;
  { letters have some of the numbers that a picture has got now }
  if LookCount > MostLooks + 1 then begin PlatLooksLost := True; LookedLast := -10000 end;
  PicFresh := True;
end;

function PlatPicture(var Id: Integer; W, H: Integer; Pix: Pointer): Word;
var
  I, Last: LongInt;
  Free_: Boolean;
begin
  PlatPicture := 0;
  if (W <= 0) or (H <= 0) or (Pix = nil) or (W * H > 65535 - FewLooks) then begin PlatPictureEnd(Id); Exit end;
  { no with here: a picture has a W, an H and a Pix as well }
  if Id > 0 then
    if AllPics[Id].W * AllPics[Id].H = W * H then
    begin
      AllPics[Id].W := W; AllPics[Id].H := H; AllPics[Id].Pix := PPicPix(Pix);
      PicFresh := True;
      Exit(AllPics[Id].First);
    end
    else AllPics[Id].W := 0;
  if Id = 0 then
    for I := 1 to High(AllPics) do if AllPics[I].W = 0 then begin Id := I; Break end;
  if Id = 0 then Exit;
  { from the end, below what others have }
  Last := 65535;
  repeat
    Free_ := True;
    for I := 1 to High(AllPics) do
      if (AllPics[I].W > 0) and (AllPics[I].First <= Last) and (AllPics[I].First + AllPics[I].W * AllPics[I].H > Last - W * H + 1) then
      begin
        Last := AllPics[I].First - 1;
        Free_ := False;
      end;
  until Free_;
  if Last - W * H + 1 < FewLooks then begin Id := 0; PicRoom; Exit end;
  AllPics[Id].First := Last - W * H + 1; AllPics[Id].Pix := PPicPix(Pix);
  AllPics[Id].W := W; AllPics[Id].H := H;
  PicRoom;
  PlatPicture := AllPics[Id].First;
end;

procedure PlatPictureEnd(var Id: Integer);
begin
  if Id = 0 then Exit;
  AllPics[Id].W := 0; AllPics[Id].Pix := nil;
  Id := 0;
  PicRoom;
end;

function PlatChar(P: PChar; Left: LongInt; out Cp: LongWord): Integer;
var
  Cut: Boolean;
begin
  PlatChar := OneChar(PByte(P), Left, Cp, Cut);
end;

{ Before a screen of Need cells is written. False: there is nothing but characters of a PC, and never was }
function PicReady(Need: LongInt): Boolean;
begin
  if (PicsOpen = 0) and (LookCount = 1) then if PicSeen = nil then Exit(False);
  if (PicSeen = nil) or (PicCells <> Need) then
  begin
    if PicSeen <> nil then FreeMem(PicSeen);
    GetMem(PicSeen, Need * SizeOf(TPicCell));
    FillChar(PicSeen^, Need * SizeOf(TPicCell), $FF);
    PicCells := Need;
  end;
  Result := True;
end;

{ Alt+Letter scan code table for A..Z }
const
  AltLetterScan: array[0..25] of Byte = (
    $1E, $30, $2E, $20, $12, $21, $22, $23, $17, $24,
    $25, $26, $32, $31, $18, $19, $10, $13, $1F, $14,
    $16, $2F, $11, $2D, $15, $2C
  );

  AltDigitScan: array[0..9] of Byte = (
    $81, $78, $79, $7A, $7B, $7C, $7D, $7E, $7F, $80
  );

function MakeAltCharKey(Ch: Char): Word;
var
  Up: Char;
begin
  Up := UpCase(Ch);
  if (Up >= 'A') and (Up <= 'Z') then
    MakeAltCharKey := Word(AltLetterScan[Ord(Up) - Ord('A')]) shl 8
  else if (Up >= '0') and (Up <= '9') then
    MakeAltCharKey := Word(AltDigitScan[Ord(Up) - Ord('0')]) shl 8
  else if Ch = '-' then MakeAltCharKey := $8200
  else if Ch = '=' then MakeAltCharKey := $8300
  else if Ch = '[' then MakeAltCharKey := $1A00
  else if Ch = ']' then MakeAltCharKey := $1B00
  else if Ch = ';' then MakeAltCharKey := $2700
  else if Ch = '''' then MakeAltCharKey := $2800
  else if Ch = '`' then MakeAltCharKey := $2900
  else if Ch = '\' then MakeAltCharKey := $2B00
  else if Ch = ',' then MakeAltCharKey := $3300
  else if Ch = '.' then MakeAltCharKey := $3400
  else if Ch = '/' then MakeAltCharKey := $3500
  else if Ch = ' ' then MakeAltCharKey := $0200
  else MakeAltCharKey := 0;
end;

{ Ctrl and Alt together with a letter or a digit. The BIOS had no codes for these }
const
  CtrlAltFirst = $C8;

function MakeCtrlAltKey(Ch: Char): Word;
begin
  Ch := UpCase(Ch);
  if Ch in ['A'..'Z'] then MakeCtrlAltKey := Word(CtrlAltFirst + Ord(Ch) - Ord('A')) shl 8
  else if Ch in ['0'..'9'] then MakeCtrlAltKey := Word(CtrlAltFirst + 26 + Ord(Ch) - Ord('0')) shl 8
  else MakeCtrlAltKey := 0;
end;

function PlatCtrlAlt(KeyCode: Word): Char;
var
  N: Integer;
begin
  PlatCtrlAlt := #0;
  N := Hi(KeyCode) - CtrlAltFirst;
  if (Lo(KeyCode) <> 0) or (N < 0) then Exit;
  if N < 26 then PlatCtrlAlt := Chr(Ord('A') + N) else if N < 36 then PlatCtrlAlt := Chr(Ord('0') + N - 26);
end;

function MakeFKey(Num: Integer; IsShift, IsCtrl, IsAlt: Boolean): Word;
begin
  if (Num < 1) or (Num > 12) then
  begin
    MakeFKey := 0;
    Exit;
  end;
  if Num <= 10 then
  begin
    if IsAlt then MakeFKey := Word($68 + Num - 1) shl 8
    else if IsCtrl then MakeFKey := Word($5E + Num - 1) shl 8
    else if IsShift then MakeFKey := Word($54 + Num - 1) shl 8
    else MakeFKey := Word($3B + Num - 1) shl 8;
  end
  else
  begin
    { F11 = 11, F12 = 12 }
    if IsAlt then MakeFKey := Word($8B + Num - 11) shl 8
    else if IsCtrl then MakeFKey := Word($89 + Num - 11) shl 8
    else if IsShift then MakeFKey := Word($87 + Num - 11) shl 8
    else MakeFKey := Word($85 + Num - 11) shl 8;
  end;
end;

{ Text of dn, where every run of letters is UTF-8 or of the code page }
function MixedToWide(const S: AnsiString): UnicodeString;
var
  I, J, N, K: LongInt;
  Cp: LongWord;
begin
  MixedToWide := '';
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] < #128 then begin MixedToWide := MixedToWide + WideChar(S[I]); Inc(I); Continue end;
    if PlatIsUtf8(@S[I], Length(S) - I + 1, N) then
    begin
      J := I;
      while J < I + N do
      begin
        K := PlatChar(@S[J], I + N - J, Cp);
        if K = 0 then Break;
        if Cp < $10000 then MixedToWide := MixedToWide + WideChar(Cp)
        else MixedToWide := MixedToWide + WideChar($D800 + (Cp - $10000) shr 10) + WideChar($DC00 + (Cp - $10000) and 1023);
        Inc(J, K);
      end;
    end
    else
      for J := I to I + N - 1 do MixedToWide := MixedToWide + DosByteToWideChar(Ord(S[J]));
    Inc(I, N);
  end;
end;

{ =========================================================================
  WINDOWS BACKEND (Win32 i386 / Win64 x86_64 / Win64 ARM64)
  ========================================================================= }

{$IFDEF MSWINDOWS}
type
  TWinMemStatusEx = record
    dwLength: DWORD;
    dwMemoryLoad: DWORD;
    ullTotalPhys: QWord;
    ullAvailPhys: QWord;
    ullTotalPageFile: QWord;
    ullAvailPageFile: QWord;
    ullTotalVirtual: QWord;
    ullAvailVirtual: QWord;
    ullAvailExtendedVirtual: QWord;
  end;

  TWinCharInfoW = packed record
    UnicodeChar: WideChar;
    Attributes: Word;
  end;
  PWinCharInfoW = ^TWinCharInfoW;

function WinGlobalMemoryStatusEx(var Buf: TWinMemStatusEx): BOOL; stdcall;
  external 'kernel32' name 'GlobalMemoryStatusEx';
function WinGetDiskFreeSpaceExA(lpDirectoryName: PAnsiChar;
  var lpFreeBytesAvailableToCaller, lpTotalNumberOfBytes,
      lpTotalNumberOfFreeBytes: QWord): BOOL; stdcall;
  external 'kernel32' name 'GetDiskFreeSpaceExA';
function WinWriteConsoleOutputW(hConsoleOutput: HANDLE; lpBuffer: PWinCharInfoW;
  dwBufferSize: COORD; dwBufferCoord: COORD;
  var lpWriteRegion: SMALL_RECT): BOOL; stdcall;
  external 'kernel32' name 'WriteConsoleOutputW';
function WinGetLogicalDrives: DWORD; stdcall;
  external 'kernel32' name 'GetLogicalDrives';

const
  WIN_ENABLE_QUICK_EDIT_MODE = $0040;
  WIN_ENABLE_EXTENDED_FLAGS  = $0080;

var
  hConIn: THandle = 0;
  hConOut: THandle = 0;
  OrigInMode: DWORD = 0;
  OrigOutMode: DWORD = 0;
  HaveOrigInMode: Boolean = False;
  WinCharBuf: PWinCharInfoW = nil;
  WinCharCap: LongInt = 0;
  WinColours: LongInt = 0;

const
  WIN_VT_PROCESSING = $0004;
  WIN_NO_AUTO_RETURN = $0008;

function EnsureConOut: THandle;
var
  Dummy: DWORD;
begin
  if (hConOut = 0) or (hConOut = INVALID_HANDLE_VALUE) then
  begin
    hConOut := GetStdHandle(STD_OUTPUT_HANDLE);
    if not GetConsoleMode(hConOut, Dummy) then
      hConOut := CreateFileA('CONOUT$', GENERIC_READ or GENERIC_WRITE,
        FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
  end;
  EnsureConOut := hConOut;
end;

{ Consoles since Windows 10 know the colours of terminals }
function PlatColours: LongInt;
var
  Mode: DWORD;
begin
  if WinColours = 0 then
  begin
    WinColours := 16;
    if GetConsoleMode(EnsureConOut, Mode) and SetConsoleMode(hConOut, Mode or WIN_VT_PROCESSING) then
    begin
      WinColours := 16777216;
      SetConsoleMode(hConOut, Mode);
    end;
  end;
  PlatColours := WinColours;
end;

function EnsureConIn: THandle;
var
  Mode: DWORD;
begin
  if (hConIn = 0) or (hConIn = INVALID_HANDLE_VALUE) then
  begin
    hConIn := GetStdHandle(STD_INPUT_HANDLE);
    if not GetConsoleMode(hConIn, Mode) then
      hConIn := CreateFileA('CONIN$', GENERIC_READ or GENERIC_WRITE,
        FILE_SHARE_READ or FILE_SHARE_WRITE, nil, OPEN_EXISTING, 0, 0);
    if (hConIn <> 0) and (hConIn <> INVALID_HANDLE_VALUE) then
    begin
      if GetConsoleMode(hConIn, OrigInMode) then
        HaveOrigInMode := True;
      SetConsoleMode(hConIn,
        WIN_ENABLE_EXTENDED_FLAGS or ENABLE_WINDOW_INPUT or ENABLE_MOUSE_INPUT);
    end;
  end;
  EnsureConIn := hConIn;
end;

procedure PlatGetScreenSize(var W, H: Word);
var
  HOut: THandle;
  CSBI: TConsoleScreenBufferInfo;
  Cols, Rows: Integer;
begin
  W := 80;
  H := 25;
  HOut := EnsureConOut;
  if (HOut = 0) or (HOut = INVALID_HANDLE_VALUE) then Exit;
  if GetConsoleScreenBufferInfo(HOut, CSBI) then
  begin
    Cols := CSBI.srWindow.Right - CSBI.srWindow.Left + 1;
    Rows := CSBI.srWindow.Bottom - CSBI.srWindow.Top + 1;
    if Cols < 40 then Cols := 80;
    if Rows < 12 then Rows := 25;
    if Cols > 255 then Cols := 255;
    if Rows > 120 then Rows := 120;
    W := Word(Cols);
    H := Word(Rows);
  end;
end;

procedure PlatInitVideo(var W, H: Word);
begin
  hConOut := 0;
  EnsureConOut;
  PlatGetScreenSize(W, H);
  CurScreenW := W;
  CurScreenH := H;
  EnsureShadow(W, H);
  VideoActive := True;
end;

procedure PlatDoneVideo;
var
  HOut: THandle;
  CI: TConsoleCursorInfo;
  CSBI: TConsoleScreenBufferInfo;
  Pos: COORD;
begin
  if not VideoActive then Exit;
  VideoActive := False;
  HOut := EnsureConOut;
  if (HOut <> 0) and (HOut <> INVALID_HANDLE_VALUE) then
  begin
    CI.dwSize := 20;
    CI.bVisible := True;
    SetConsoleCursorInfo(HOut, CI);
    if GetConsoleScreenBufferInfo(HOut, CSBI) then
    begin
      Pos.X := CSBI.srWindow.Left;
      Pos.Y := CSBI.srWindow.Bottom;
      SetConsoleCursorPosition(HOut, Pos);
    end;
  end;
  if WinCharBuf <> nil then
  begin
    FreeMem(WinCharBuf, WinCharCap * SizeOf(TWinCharInfoW));
    WinCharBuf := nil;
    WinCharCap := 0;
  end;
  if ShadowBuf <> nil then
  begin
    FreeMem(ShadowBuf, ShadowCells * SizeOf(LongWord));
    ShadowBuf := nil;
    ShadowCells := 0;
  end;
end;

procedure PlatClearNativeScreen;
var
  HOut: THandle;
  CSBI: TConsoleScreenBufferInfo;
  Cells, Written: DWORD;
  Home: COORD;
begin
  HOut := EnsureConOut;
  if (HOut = 0) or (HOut = INVALID_HANDLE_VALUE) then Exit;
  if GetConsoleScreenBufferInfo(HOut, CSBI) then
  begin
    Cells := DWORD(CSBI.dwSize.X) * DWORD(CSBI.dwSize.Y);
    Home.X := 0;
    Home.Y := 0;
    FillConsoleOutputCharacterA(HOut, ' ', Cells, Home, Written);
    FillConsoleOutputAttribute(HOut, 7, Cells, Home, Written);
    SetConsoleCursorPosition(HOut, Home);
  end;
end;

procedure PlatFlushScreen(Buf: PPlatCells; W, H: Word;
                          CurX, CurY: Integer; CurLines: Word;
                          ForceFull: Boolean);
var
  HOut: THandle;
  CSBI: TConsoleScreenBufferInfo;
  Need, Row, Col, Idx: LongInt;
  MinRow, MaxRow, DirtyRows: Integer;
  RowDirty: Boolean;
  Cell: LongWord;
  POut: PWinCharInfoW;
  BufSize, BufCoord: COORD;
  WriteRect: SMALL_RECT;
  WinTop, WinLeft: Integer;
  CurPos: COORD;
  CI: TConsoleCursorInfo;
  CurVis, Pics, Touched: Boolean;
  Q: TPicCell;

  { The cells From to Col - 1 of the row, which are in WinCharBuf }
  procedure Plain(From, Till: Integer);
  begin
    BufSize.X := SmallInt(Till - From); BufSize.Y := 1;
    BufCoord.X := 0; BufCoord.Y := 0;
    WriteRect.Left := SmallInt(WinLeft + From); WriteRect.Right := SmallInt(WinLeft + Till - 1);
    WriteRect.Top := SmallInt(WinTop + Row); WriteRect.Bottom := WriteRect.Top;
    WinWriteConsoleOutputW(HOut, WinCharBuf, BufSize, BufCoord, WriteRect);
  end;

  { Only what has changed, as the picture is written in another way than the characters }
  procedure WithPicture;
  var
    From, N: Integer;
    Mode, Done_: DWORD;
    Fresh, Alone: Boolean;
    Seq: AnsiString;
    Wide: UnicodeString;
    Last: TPicCell;

    function Changed: Boolean;
    begin
      Cell := CellHere(Buf, Idx + Col, W);
      if not PicFresh and not ForceFull and (Cell = ShadowBuf^[Idx + Col]) then Exit(False);
      if HasLook(Cell) and (Looks[Cell shr 16].Part = 2) then
      begin
        { it came with its left half }
        ShadowBuf^[Idx + Col] := Cell;
        PicSeen^[Idx + Col].Up := NoPic; PicSeen^[Idx + Col].Low := NoPic;
        Exit(False);
      end;
      Fresh := PicHere(Cell, Q);
      Changed := ForceFull or (Cell <> ShadowBuf^[Idx + Col]) or (Q.Up <> PicSeen^[Idx + Col].Up) or (Q.Low <> PicSeen^[Idx + Col].Low);
      if HasLook(Cell) then
        with Looks[Cell shr 16] do
          Fresh := (Fg <> PlatNoColour) or (Bg <> PlatNoColour) or (Style <> 0) or LookOdd(Cell) or (Length(Text) > 3);
      if Fresh and (PlatColours = 16) then Fresh := False;
    end;

    procedure Took;
    begin
      ShadowBuf^[Idx + Col] := Cell;
      PicSeen^[Idx + Col] := Q;
      Touched := True;
    end;

    function Rgb(const Kind: ShortString; V: LongWord): AnsiString;
    begin
      Rgb := Kind + ';2;' + IntToStr(V shr 16) + ';' + IntToStr(V shr 8 and 255) + ';' + IntToStr(V and 255);
    end;

  begin
    if (WinCharBuf = nil) or (WinCharCap < W) then
    begin
      if WinCharBuf <> nil then FreeMem(WinCharBuf, WinCharCap * SizeOf(TWinCharInfoW));
      WinCharCap := LongInt(W) * LongInt(H);
      GetMem(WinCharBuf, WinCharCap * SizeOf(TWinCharInfoW));
    end;
    Mode := 0;
    GetConsoleMode(HOut, Mode);
    if PlatColours > 16 then SetConsoleMode(HOut, Mode or WIN_VT_PROCESSING or WIN_NO_AUTO_RETURN);
    Row := 0;
    while Row < H do
    begin
      Idx := Row * LongInt(W);
      Col := 0;
      while Col < W do
      begin
        if not Changed then begin Inc(Col); Continue end;
        if not Touched then
        begin
          CI.dwSize := 20; CI.bVisible := False;
          SetConsoleCursorInfo(HOut, CI);
        end;
        From := Col;
        if not Fresh then
        begin
          POut := WinCharBuf;
          repeat
            Took;
            if Q.Up <> NoPic then
            begin
              POut^.UnicodeChar := #$2580;
              POut^.Attributes := Q.Up or Q.Low shl 4;
            end
            else begin
              POut^.UnicodeChar := DosByteToWideChar(Byte(Cell));
              if HasLook(Cell) then
              begin
                Wide := UTF8Decode(Looks[Cell shr 16].Text);
                if (Length(Wide) = 1) and (Looks[Cell shr 16].Part = 0) then POut^.UnicodeChar := Wide[1];
              end;
              POut^.Attributes := Byte(Cell shr 8);
            end;
            Inc(POut); Inc(Col);
          until (Col >= W) or not Changed or Fresh;
          Plain(From, Col);
          Continue;
        end;
        Wide := '';
        Last.Up := NoPic; Last.Low := NoPic;
        Alone := False;
        repeat
          Took;
          if HasLook(Cell) then
          begin
            Wide := Wide + UnicodeString(AnsiString(LookSeq(Cell))) + UTF8Decode(Looks[Cell shr 16].Text);
            Last.Up := NoPic; Last.Low := NoPic;
            Alone := LookOdd(Cell);
            Inc(Col);
            Continue;
          end;
          if (Q.Up <> Last.Up) or (Q.Low <> Last.Low) then
          begin
            Seq := #27'[' + Rgb('38', Q.Up) + ';' + Rgb('48', Q.Low) + 'm';
            Wide := Wide + UnicodeString(Seq);
            Last := Q;
          end;
          Wide := Wide + WideChar(#$2580);
          Inc(Col);
        until (Col >= W) or Alone or not Changed or not Fresh;
        Wide := Wide + UnicodeString(AnsiString(#27'[0m'));
        CurPos.X := SmallInt(WinLeft + From); CurPos.Y := SmallInt(WinTop + Row);
        SetConsoleCursorPosition(HOut, CurPos);
        N := Length(Wide);
        Done_ := 0;
        WriteConsoleW(HOut, PWideChar(Wide), N, Done_, nil);
      end;
      Inc(Row);
    end;
    SetConsoleMode(HOut, Mode);
    PicFresh := False;
  end;

begin
  if (Buf = nil) or (W = 0) or (H = 0) then Exit;
  HOut := EnsureConOut;
  if (HOut = 0) or (HOut = INVALID_HANDLE_VALUE) then Exit;

  EnsureShadow(W, H);
  Touched := False;
  Pics := PicReady(LongInt(W) * H);
  if Pics then
  begin
    MinRow := Integer(H);
    MaxRow := -1;
  end
  else if ForceFull then
  begin
    MinRow := 0;
    MaxRow := Integer(H) - 1;
  end
  else
  begin
    MinRow := Integer(H);
    MaxRow := -1;
    for Row := 0 to Integer(H) - 1 do
    begin
      RowDirty := False;
      Idx := Row * LongInt(W);
      for Col := 0 to Integer(W) - 1 do
        if Buf^[Idx + Col] <> ShadowBuf^[Idx + Col] then
        begin
          RowDirty := True;
          Break;
        end;
      if RowDirty then
      begin
        if Row < MinRow then MinRow := Row;
        if Row > MaxRow then MaxRow := Row;
      end;
    end;
  end;

  if GetConsoleScreenBufferInfo(HOut, CSBI) then
  begin
    WinLeft := CSBI.srWindow.Left;
    WinTop := CSBI.srWindow.Top;
  end
  else
  begin
    WinLeft := 0;
    WinTop := 0;
  end;

  if Pics then WithPicture;

  if MaxRow >= MinRow then
  begin
    DirtyRows := MaxRow - MinRow + 1;
    Need := LongInt(W) * LongInt(DirtyRows);
    if (WinCharBuf = nil) or (WinCharCap < Need) then
    begin
      if WinCharBuf <> nil then FreeMem(WinCharBuf, WinCharCap * SizeOf(TWinCharInfoW));
      WinCharCap := LongInt(W) * LongInt(H);
      if WinCharCap < Need then WinCharCap := Need;
      GetMem(WinCharBuf, WinCharCap * SizeOf(TWinCharInfoW));
    end;

    POut := WinCharBuf;
    for Row := MinRow to MaxRow do
    begin
      Idx := Row * LongInt(W);
      for Col := 0 to Integer(W) - 1 do
      begin
        Cell := Buf^[Idx + Col];
        ShadowBuf^[Idx + Col] := Cell;
        POut^.UnicodeChar := DosByteToWideChar(Byte(Cell));
        POut^.Attributes := Byte(Cell shr 8);
        Inc(POut);
      end;
    end;

    BufSize.X := SmallInt(W);
    BufSize.Y := SmallInt(DirtyRows);
    BufCoord.X := 0;
    BufCoord.Y := 0;
    WriteRect.Left := SmallInt(WinLeft);
    WriteRect.Top := SmallInt(WinTop + MinRow);
    WriteRect.Right := SmallInt(WinLeft + Integer(W) - 1);
    WriteRect.Bottom := SmallInt(WinTop + MaxRow);
    WinWriteConsoleOutputW(HOut, WinCharBuf, BufSize, BufCoord, WriteRect);
  end;

  { Update hardware cursor only when position or visibility changes }
  if (CurX <> ShadowCurX) or (CurY <> ShadowCurY) or (CurLines <> ShadowCurLines) or ForceFull or Touched then
  begin
    CurVis := (CurLines <> $2000) and (CurLines <> $2020) and (Hi(CurLines) < $20) and
              (CurX >= 0) and (CurY >= 0) and (CurX < Integer(W)) and (CurY < Integer(H));
    if (CurLines <> ShadowCurLines) or ForceFull or Touched then
    begin
      if CurLines = $0007 then CI.dwSize := 100
      else CI.dwSize := 20;
      CI.bVisible := CurVis;
      SetConsoleCursorInfo(HOut, CI);
    end;
    if CurVis then
    begin
      CurPos.X := SmallInt(WinLeft + CurX);
      CurPos.Y := SmallInt(WinTop + CurY);
      SetConsoleCursorPosition(HOut, CurPos);
    end;
    ShadowCurX := CurX;
    ShadowCurY := CurY;
    ShadowCurLines := CurLines;
  end;
end;

function PlatCheckResize(var NewW, NewH: Word): Boolean;
var
  W, H: Word;
begin
  PlatGetScreenSize(W, H);
  if ResizeFlag or (W <> CurScreenW) or (H <> CurScreenH) then
  begin
    CurScreenW := W;
    CurScreenH := H;
    ResizeFlag := False;
    NewW := W;
    NewH := H;
    PlatCheckResize := True;
  end
  else
  begin
    NewW := CurScreenW;
    NewH := CurScreenH;
    PlatCheckResize := False;
  end;
end;

function WinQueryShift: Byte;
var
  S: Byte;
begin
  S := 0;
  if (GetKeyState(VK_RSHIFT) and $8000) <> 0 then S := S or platRightShift;
  if (GetKeyState(VK_LSHIFT) and $8000) <> 0 then S := S or platLeftShift;
  if (GetKeyState(VK_CONTROL) and $8000) <> 0 then S := S or platCtrlShift;
  if (GetKeyState(VK_MENU) and $8000) <> 0 then S := S or platAltShift;
  WinQueryShift := S;
end;

function DecodeWinKey(const KR: TKeyEventRecord; var OutShift: Byte): Word;
var
  VK, Scan: Word;
  Ch: Char;
  CtrlState: DWORD;
  IsAlt, IsCtrl, IsShift: Boolean;
begin
  DecodeWinKey := 0;
  VK := KR.wVirtualKeyCode;
  Scan := KR.wVirtualScanCode;
  Ch := #0;
  if Word(KR.UnicodeChar) < 128 then Ch := Chr(Word(KR.UnicodeChar));
  CtrlState := KR.dwControlKeyState;

  IsAlt := (CtrlState and (LEFT_ALT_PRESSED or RIGHT_ALT_PRESSED)) <> 0;
  IsCtrl := (CtrlState and (LEFT_CTRL_PRESSED or RIGHT_CTRL_PRESSED)) <> 0;
  IsShift := (CtrlState and SHIFT_PRESSED) <> 0;

  OutShift := 0;
  if IsShift then OutShift := OutShift or platLeftShift;
  if IsCtrl then OutShift := OutShift or platCtrlShift;
  if IsAlt then OutShift := OutShift or platAltShift;

  { Ignore pure modifier keys }
  case VK of
    VK_SHIFT, VK_CONTROL, VK_MENU, VK_CAPITAL, VK_NUMLOCK,
    VK_SCROLL, VK_LWIN, VK_RWIN, VK_APPS: Exit;
  end;

  { Function keys F1..F12 }
  if (VK >= VK_F1) and (VK <= VK_F12) then
  begin
    DecodeWinKey := MakeFKey(VK - VK_F1 + 1, IsShift, IsCtrl, IsAlt);
    Exit;
  end;

  case VK of
    VK_UP:
      if IsAlt then DecodeWinKey := $9800
      else if IsCtrl then DecodeWinKey := $8D00
      else DecodeWinKey := $4800;
    VK_DOWN:
      if IsAlt then DecodeWinKey := $A000
      else if IsCtrl then DecodeWinKey := $9100
      else DecodeWinKey := $5000;
    VK_LEFT:
      if IsAlt then DecodeWinKey := $9B00
      else if IsCtrl then DecodeWinKey := $7300
      else DecodeWinKey := $4B00;
    VK_RIGHT:
      if IsAlt then DecodeWinKey := $9D00
      else if IsCtrl then DecodeWinKey := $7400
      else DecodeWinKey := $4D00;
    VK_HOME:
      if IsAlt then DecodeWinKey := $9700
      else if IsCtrl then DecodeWinKey := $7700
      else DecodeWinKey := $4700;
    VK_END:
      if IsAlt then DecodeWinKey := $9F00
      else if IsCtrl then DecodeWinKey := $7500
      else DecodeWinKey := $4F00;
    VK_PRIOR: { PgUp }
      if IsAlt then DecodeWinKey := $9900
      else if IsCtrl then DecodeWinKey := $8400
      else DecodeWinKey := $4900;
    VK_NEXT: { PgDn }
      if IsAlt then DecodeWinKey := $A100
      else if IsCtrl then DecodeWinKey := $7600
      else DecodeWinKey := $5100;
    VK_INSERT:
      if IsAlt then DecodeWinKey := $A200
      else if IsCtrl then DecodeWinKey := $9200
      else if IsShift then DecodeWinKey := $C300 { kbShiftIns }
      else DecodeWinKey := $5200;
    VK_DELETE:
      if IsAlt then DecodeWinKey := $A300
      else if IsCtrl then DecodeWinKey := $9300
      else if IsShift then DecodeWinKey := $C400 { kbShiftDel }
      else DecodeWinKey := $5300;
    VK_RETURN:
      if IsAlt then DecodeWinKey := $1C00
      else if IsCtrl then DecodeWinKey := $1C0A
      else DecodeWinKey := $1C0D;
    VK_ESCAPE:
      if IsAlt then DecodeWinKey := $0100
      else DecodeWinKey := $011B;
    VK_BACK:
      if IsAlt then DecodeWinKey := $0E00
      else if IsCtrl then DecodeWinKey := $0E7F
      else DecodeWinKey := $0E08;
    VK_TAB:
      if IsCtrl then DecodeWinKey := $9400
      else if IsShift then DecodeWinKey := $0F00
      else DecodeWinKey := $0F09;
    VK_ADD:      DecodeWinKey := $4E2B; { Gray + }
    VK_SUBTRACT: DecodeWinKey := $4A2D; { Gray - }
    VK_MULTIPLY: DecodeWinKey := $372A; { Gray * }
    VK_DIVIDE, $BF:                     { / on the pad and beside the letters }
      if IsCtrl and not IsAlt then DecodeWinKey := $9500
      else if Ch <> #0 then DecodeWinKey := ((Scan and $FF) shl 8) or Ord(Ch);
    else
    begin
      if IsAlt and (not IsCtrl) then
      begin
        if (VK >= Ord('A')) and (VK <= Ord('Z')) then
          DecodeWinKey := MakeAltCharKey(Chr(VK))
        else if (VK >= Ord('0')) and (VK <= Ord('9')) then
          DecodeWinKey := MakeAltCharKey(Chr(VK))
        else if Ch <> #0 then
          DecodeWinKey := MakeAltCharKey(Ch)
        else if Scan <> 0 then
          DecodeWinKey := (Scan and $FF) shl 8;
      end
      else if IsCtrl and (not IsAlt) then
      begin
        if (VK >= Ord('A')) and (VK <= Ord('Z')) then
          DecodeWinKey := (Word(AltLetterScan[VK - Ord('A')]) shl 8) or Word(VK - Ord('A') + 1)
        { Ctrl+/ as terminals send it, and where / is on the 7 }
        else if (Ch = #31) or IsShift and (VK = Ord('7')) then
          DecodeWinKey := $9500
        { Ctrl+Space, also as terminals send it }
        else if (VK = VK_SPACE) or (Ch = #0) and (VK = Ord('2')) then
          DecodeWinKey := $3900
        else if Ch <> #0 then
          DecodeWinKey := ((Scan and $FF) shl 8) or Ord(Ch);
      end
      { with a letter of its own it is AltGr }
      else if IsAlt and IsCtrl and (Word(KR.UnicodeChar) < 32) then
      begin
        if VK < 128 then DecodeWinKey := MakeCtrlAltKey(Chr(VK));
      end
      else if Ch <> #0 then
      begin
        DecodeWinKey := ((Scan and $FF) shl 8) or Ord(Ch);
      end;
    end;
  end;
end;

var
  HighHalf: Word = 0;

{ A letter beyond ASCII. The rare ones come in two halves }
procedure WinLetter(const KR: TKeyEventRecord);
var
  U: LongWord;
  C: DWORD;
begin
  U := Word(KR.UnicodeChar);
  if (U >= $D800) and (U < $DC00) then begin HighHalf := U; Exit end;
  if (U >= $DC00) and (U < $E000) then
    if HighHalf = 0 then Exit else U := $10000 + (LongWord(HighHalf) - $D800) shl 10 + U - $DC00;
  HighHalf := 0;
  C := KR.dwControlKeyState;
  { with Alt or Ctrl alone it is a command; both together are AltGr }
  if KR.bKeyDown and ((C and (LEFT_ALT_PRESSED or RIGHT_ALT_PRESSED) <> 0) <> (C and (LEFT_CTRL_PRESSED or RIGHT_CTRL_PRESSED) <> 0)) then Exit;
  if (U < 32) or (KeyCount >= EventQueueCap) then Exit;
  EnqueueKey(Ord('?'), 0);
  KeyQ[(KeyTail + EventQueueCap - 1) mod EventQueueCap].Letter := U;
end;

procedure WinPumpInput;
var
  HIn, HOut: THandle;
  NumWaiting, NumRead: DWORD;
  Rec: TInputRecord;
  KC: Word;
  Sh: Byte;
  NewBtns: Byte;
  MX, MY, WinLeft, WinTop: Integer;
  CSBI: TConsoleScreenBufferInfo;
  NowMs: QWord;
  IsDbl: Boolean;
begin
  HIn := EnsureConIn;
  if (HIn = 0) or (HIn = INVALID_HANDLE_VALUE) then Exit;

  while True do
  begin
    if (KeyCount >= EventQueueCap - 2) or (MouseCount >= EventQueueCap - 2) then Break;
    NumWaiting := 0;
    if (not GetNumberOfConsoleInputEvents(HIn, NumWaiting)) or (NumWaiting = 0) then Break;
    NumRead := 0;
    if (not ReadConsoleInputW(HIn, Rec, 1, NumRead)) or (NumRead = 0) then Break;

    case Rec.EventType of
      KEY_EVENT:
        begin
          if Rec.Event.KeyEvent.bKeyDown then
          begin
            Sh := 0;
            KC := DecodeWinKey(Rec.Event.KeyEvent, Sh);
            CurShiftState := Sh;
            if KC <> 0 then EnqueueKey(KC, Sh)
            else WinLetter(Rec.Event.KeyEvent);
          end
          else begin
            CurShiftState := WinQueryShift;
            { Alt and digits of the pad: the character comes when Alt goes up }
            if Rec.Event.KeyEvent.wVirtualKeyCode = VK_MENU then WinLetter(Rec.Event.KeyEvent);
          end;
        end;
      _MOUSE_EVENT:
        begin
          WinLeft := 0;
          WinTop := 0;
          HOut := EnsureConOut;
          if (HOut <> 0) and (HOut <> INVALID_HANDLE_VALUE) and
             GetConsoleScreenBufferInfo(HOut, CSBI) then
          begin
            WinLeft := CSBI.srWindow.Left;
            WinTop := CSBI.srWindow.Top;
          end;
          MX := Rec.Event.MouseEvent.dwMousePosition.X - WinLeft;
          MY := Rec.Event.MouseEvent.dwMousePosition.Y - WinTop;
          if MX < 0 then MX := 0;
          if MY < 0 then MY := 0;
          if MX >= Integer(CurScreenW) then MX := Integer(CurScreenW) - 1;
          if MY >= Integer(CurScreenH) then MY := Integer(CurScreenH) - 1;

          NewBtns := 0;
          if (Rec.Event.MouseEvent.dwButtonState and FROM_LEFT_1ST_BUTTON_PRESSED) <> 0 then
            NewBtns := NewBtns or platMbLeft;
          if (Rec.Event.MouseEvent.dwButtonState and RIGHTMOST_BUTTON_PRESSED) <> 0 then
            NewBtns := NewBtns or platMbRight;
          if (Rec.Event.MouseEvent.dwButtonState and FROM_LEFT_2ND_BUTTON_PRESSED) <> 0 then
            NewBtns := NewBtns or platMbMiddle;

          if (Rec.Event.MouseEvent.dwEventFlags and MOUSE_WHEELED) <> 0 then
          begin
            EnqueueWheel(SmallInt(HiWord(Rec.Event.MouseEvent.dwButtonState)) > 0);
          end
          else if NewBtns <> CurMouseBtns then
          begin
            if (NewBtns and (not CurMouseBtns)) <> 0 then
            begin
              NowMs := PlatGetTickMs;
              IsDbl := ((Rec.Event.MouseEvent.dwEventFlags and DOUBLE_CLICK) <> 0) or
                       ((NewBtns = LastClickBtn) and (MX = LastClickX) and (MY = LastClickY) and
                        (NowMs >= LastClickMs) and (NowMs - LastClickMs <= 400));
              LastClickMs := NowMs;
              LastClickX := MX;
              LastClickY := MY;
              LastClickBtn := NewBtns;
              EnqueueMouse(platEvMouseDown, NewBtns, IsDbl, MX, MY);
            end
            else
              EnqueueMouse(platEvMouseUp, CurMouseBtns, False, MX, MY);
            CurMouseBtns := NewBtns;
            CurMouseX := MX;
            CurMouseY := MY;
          end
          else if ((Rec.Event.MouseEvent.dwEventFlags and MOUSE_MOVED) <> 0) and
                  ((MX <> CurMouseX) or (MY <> CurMouseY)) then
          begin
            CurMouseX := MX;
            CurMouseY := MY;
            EnqueueMouse(platEvMouseMove, NewBtns, False, MX, MY);
          end;
        end;
      WINDOW_BUFFER_SIZE_EVENT:
        ResizeFlag := True;
    end;
  end;
end;

procedure PlatInitEvents;
begin
  KeyHead := 0; KeyTail := 0; KeyCount := 0;
  MouseHead := 0; MouseTail := 0; MouseCount := 0;
  CurMouseBtns := 0;
  LastClickMs := 0;
  LastClickX := -1;
  LastClickY := -1;
  LastClickBtn := 0;
  hConIn := 0;
  EnsureConIn;
  EventsActive := True;
end;

procedure PlatDoneEvents;
begin
  if not EventsActive then Exit;
  EventsActive := False;
  if HaveOrigInMode and (hConIn <> 0) and (hConIn <> INVALID_HANDLE_VALUE) then
    SetConsoleMode(hConIn, OrigInMode);
  hConIn := 0;
end;

function PlatPollKey(var KeyCode: Word; var Shift: Byte): Boolean;
begin
  WinPumpInput;
  PlatPollKey := NextKey(KeyCode, Shift);
end;

function PlatKeyPressed: Boolean;
begin
  WinPumpInput;
  PlatKeyPressed := KeyCount > 0;
end;

function PlatPollMouse(var Ev: TPlatMouseEv): Boolean;
begin
  WinPumpInput;
  if MouseCount > 0 then
  begin
    Ev := MouseQ[MouseHead];
    MouseHead := (MouseHead + 1) mod EventQueueCap;
    Dec(MouseCount);
    PlatPollMouse := True;
  end
  else
  begin
    Ev.What := platEvNothing;
    PlatPollMouse := False;
  end;
end;

function PlatGetShiftState: Byte;
begin
  CurShiftState := WinQueryShift;
  PlatGetShiftState := CurShiftState;
end;

function PlatHasMouse: Boolean;
begin
  PlatHasMouse := True;
end;

procedure PlatWaitEvent(TimeoutMs: LongWord);
var
  HIn: THandle;
begin
  if (KeyCount > 0) or (MouseCount > 0) then Exit;
  HIn := EnsureConIn;
  if (HIn <> 0) and (HIn <> INVALID_HANDLE_VALUE) then
    WaitForSingleObject(HIn, TimeoutMs)
  else
    Windows.Sleep(TimeoutMs);
end;

function PlatGetTickMs: QWord;
begin
  PlatGetTickMs := QWord(Windows.GetTickCount);
end;

procedure PlatSleepMs(Ms: LongWord);
begin
  Windows.Sleep(Ms);
end;

procedure PlatBeep(Freq, DurMs: Word);
begin
  if (Freq > 0) and (DurMs > 0) then
    Windows.Beep(Freq, DurMs);
end;

function PlatDiskFree(const Path: String): Int64;
var
  DirZ: array[0..260] of AnsiChar;
  Avail, Total, TotalFree: QWord;
  P: String;
begin
  P := Path;
  if P = '' then P := '.';
  Move(P[1], DirZ[0], Length(P));
  DirZ[Length(P)] := #0;
  Avail := 0; Total := 0; TotalFree := 0;
  if WinGetDiskFreeSpaceExA(@DirZ[0], Avail, Total, TotalFree) then
  begin
    if Avail > QWord(High(Int64)) then PlatDiskFree := High(Int64)
    else PlatDiskFree := Int64(Avail);
  end
  else
    PlatDiskFree := -1;
end;

function PlatDiskSize(const Path: String): Int64;
var
  DirZ: array[0..260] of AnsiChar;
  Avail, Total, TotalFree: QWord;
  P: String;
begin
  P := Path;
  if P = '' then P := '.';
  Move(P[1], DirZ[0], Length(P));
  DirZ[Length(P)] := #0;
  Avail := 0; Total := 0; TotalFree := 0;
  if WinGetDiskFreeSpaceExA(@DirZ[0], Avail, Total, TotalFree) then
  begin
    if Total > QWord(High(Int64)) then PlatDiskSize := High(Int64)
    else PlatDiskSize := Int64(Total);
  end
  else
    PlatDiskSize := -1;
end;

procedure PlatGetMemoryInfo(var TotalPhys, AvailPhys: Int64);
var
  MS: TWinMemStatusEx;
begin
  FillChar(MS, SizeOf(MS), 0);
  MS.dwLength := SizeOf(MS);
  if WinGlobalMemoryStatusEx(MS) then
  begin
    if MS.ullTotalPhys > QWord(High(Int64)) then TotalPhys := High(Int64)
    else TotalPhys := Int64(MS.ullTotalPhys);
    if MS.ullAvailPhys > QWord(High(Int64)) then AvailPhys := High(Int64)
    else AvailPhys := Int64(MS.ullAvailPhys);
  end
  else
  begin
    TotalPhys := 64 * 1024 * 1024;
    AvailPhys := 32 * 1024 * 1024;
  end;
end;

procedure PlatGetMemoryDetails(var TotalPhys, AvailPhys, TotalSwap, AvailSwap,
                               HeapUsed, HeapTotal, HeapFree: Int64);
var
  MS: TWinMemStatusEx;
  HS: TFPCHeapStatus;
begin
  TotalPhys := 0; AvailPhys := 0; TotalSwap := 0; AvailSwap := 0;
  FillChar(MS, SizeOf(MS), 0);
  MS.dwLength := SizeOf(MS);
  if WinGlobalMemoryStatusEx(MS) then
  begin
    if MS.ullTotalPhys > QWord(High(Int64)) then TotalPhys := High(Int64)
    else TotalPhys := Int64(MS.ullTotalPhys);
    if MS.ullAvailPhys > QWord(High(Int64)) then AvailPhys := High(Int64)
    else AvailPhys := Int64(MS.ullAvailPhys);
    if MS.ullTotalPageFile > QWord(High(Int64)) then TotalSwap := High(Int64)
    else TotalSwap := Int64(MS.ullTotalPageFile);
    if MS.ullAvailPageFile > QWord(High(Int64)) then AvailSwap := High(Int64)
    else AvailSwap := Int64(MS.ullAvailPageFile);
  end;
  HS := GetFPCHeapStatus;
  HeapUsed := HS.CurrHeapUsed;
  HeapTotal := HS.CurrHeapSize;
  HeapFree := HS.CurrHeapFree;
end;

procedure PlatGetSystemDetails(var OSName, ArchName, HostName, CPUModel: String;
                               var CPUCores: LongInt);
var
  SI: TSystemInfo;
  CompBuf: array[0..255] of AnsiChar;
  CompLen: DWORD;
  HKeyVal: HKEY;
  RegType, RegLen: DWORD;
  CpuBuf: array[0..255] of AnsiChar;
  S: String;
  I: Integer;
begin
  OSName := 'Microsoft Windows (' + {$I %FPCTARGETOS%} + ')';
  ArchName := {$I %FPCTARGETCPU%};
  HostName := 'localhost';
  CPUModel := ArchName + ' compatible';
  CPUCores := 1;

  FillChar(SI, SizeOf(SI), 0);
  GetSystemInfo(SI);
  if SI.dwNumberOfProcessors > 0 then
    CPUCores := LongInt(SI.dwNumberOfProcessors);

  CompLen := SizeOf(CompBuf) - 1;
  FillChar(CompBuf, SizeOf(CompBuf), 0);
  if GetComputerNameA(@CompBuf[0], CompLen) then
  begin
    S := '';
    for I := 0 to Integer(CompLen) - 1 do
      if CompBuf[I] <> #0 then S := S + CompBuf[I] else Break;
    if S <> '' then HostName := S;
  end;

  HKeyVal := 0;
  if RegOpenKeyExA(HKEY_LOCAL_MACHINE,
       'HARDWARE\DESCRIPTION\System\CentralProcessor\0',
       0, KEY_READ, HKeyVal) = ERROR_SUCCESS then
  begin
    RegType := 0;
    RegLen := SizeOf(CpuBuf) - 1;
    FillChar(CpuBuf, SizeOf(CpuBuf), 0);
    if RegQueryValueExA(HKeyVal, 'ProcessorNameString', nil, @RegType,
         @CpuBuf[0], @RegLen) = ERROR_SUCCESS then
    begin
      S := '';
      for I := 0 to Integer(RegLen) - 1 do
        if CpuBuf[I] <> #0 then S := S + CpuBuf[I] else Break;
      while (Length(S) > 0) and (S[1] = ' ') do Delete(S, 1, 1);
      while (Length(S) > 0) and (S[Length(S)] = ' ') do Delete(S, Length(S), 1);
      if S <> '' then CPUModel := S;
    end;
    RegCloseKey(HKeyVal);
  end;
end;

function PlatIsReparseOrSymlink(const FullPath: String): Boolean;
var
  PathZ: array[0..260] of AnsiChar;
  Attr: DWORD;
  Len: Integer;
begin
  PlatIsReparseOrSymlink := False;
  Len := Length(FullPath);
  if (Len <= 0) or (Len > 259) then Exit;
  Move(FullPath[1], PathZ[0], Len);
  PathZ[Len] := #0;
  Attr := GetFileAttributesA(@PathZ[0]);
  if (Attr <> INVALID_FILE_ATTRIBUTES) and ((Attr and $0400) <> 0) then
    PlatIsReparseOrSymlink := True;
end;

procedure PlatScanSubDirs(const FullPath: String; CountLen: Boolean;
                          OnSubDir: TPlatSubDirProc; UserData: Pointer;
                          var DirSize: Int64; var FileCount: LongInt);
var
  SR: SysUtils.TSearchRec;
  Mask, ChildPath, NameS: String;
begin
  DirSize := 0;
  FileCount := 0;
  if FullPath = '' then Exit;
  if FullPath[Length(FullPath)] = DirectorySeparator then
    Mask := FullPath + '*'
  else
    Mask := FullPath + DirectorySeparator + '*';
  if SysUtils.FindFirst(Mask, SysUtils.faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') and
         ((SR.Attr and SysUtils.faVolumeID) = 0) then
      begin
        if (SR.Attr and SysUtils.faDirectory) <> 0 then
        begin
          if (Length(SR.Name) <= 64) and ((SR.FindData.dwFileAttributes and $0400) = 0) then
          begin
            NameS := SR.Name;
            if OnSubDir <> nil then OnSubDir(NameS, UserData);
          end;
        end
        else if CountLen then
        begin
          if SR.Size > 0 then
          begin
            Inc(DirSize, SR.Size);
          end;
          Inc(FileCount);
        end;
      end;
    until SysUtils.FindNext(SR) <> 0;
    SysUtils.FindClose(SR);
  end;
end;

function PlatGetDrivesMask: LongWord;
begin
  PlatGetDrivesMask := WinGetLogicalDrives;
end;

function PlatRunShell(const Cmd: String): Integer;
var
  ComSpec: AnsiString;
  ArgStr: AnsiString;
begin
  ComSpec := SysUtils.GetEnvironmentVariable('COMSPEC');
  if ComSpec = '' then ComSpec := 'cmd.exe';
  ArgStr := '/C ' + Cmd;
  try
    PlatRunShell := SysUtils.ExecuteProcess(ComSpec, ArgStr);
  except
    PlatRunShell := -1;
  end;
end;

function PlatClipboardAvailable: Boolean;
begin
  PlatClipboardAvailable := True;
end;

function PlatClipboardSet(const Data: AnsiString): Boolean;
var
  W: UnicodeString;
  HMem: HGLOBAL;
  Ptr: Pointer;
  Len: SizeUInt;
begin
  FallbackClip := Data;
  PlatClipboardSet := False;
  W := MixedToWide(Data);
  if not OpenClipboard(0) then Exit;
  try
    EmptyClipboard;
    Len := Length(W) * 2;
    HMem := GlobalAlloc(GMEM_MOVEABLE, Len + 2);
    if HMem <> 0 then
    begin
      Ptr := GlobalLock(HMem);
      if Ptr <> nil then
      begin
        if Len > 0 then Move(W[1], Ptr^, Len);
        PWord(PByte(Ptr) + Len)^ := 0;
        GlobalUnlock(HMem);
        if SetClipboardData(CF_UNICODETEXT, HMem) <> 0 then
          PlatClipboardSet := True
        else
          GlobalFree(HMem);
      end
      else
        GlobalFree(HMem);
    end;
  finally
    CloseClipboard;
  end;
end;

function PlatClipboardGet: AnsiString;
var
  HMem: HGLOBAL;
  Ptr: PWideChar;
  Res: AnsiString;
begin
  Res := FallbackClip;
  if not OpenClipboard(0) then
  begin
    PlatClipboardGet := Res;
    Exit;
  end;
  try
    HMem := GetClipboardData(CF_UNICODETEXT);
    if HMem <> 0 then
    begin
      Ptr := PWideChar(GlobalLock(HMem));
      if Ptr <> nil then
      begin
        Res := UTF8Encode(UnicodeString(Ptr));
        SetCodePage(RawByteString(Res), CP_ACP, False);
        GlobalUnlock(HMem);
      end;
    end;
  finally
    CloseClipboard;
  end;
  PlatClipboardGet := Res;
end;

function PlatIsUnix: Boolean;
begin
  PlatIsUnix := False;
end;

{$ENDIF MSWINDOWS}

{ =========================================================================
  POSIX / UNIX BACKEND (Linux / macOS / FreeBSD on x86_64, ARM64, RISC-V...)
  Pure termios + UTF-8 ANSI/VT100 + SGR 1006 mouse + SIGWINCH. Zero ncurses.
  ========================================================================= }

{$IFDEF UNIX}
var
  OrigTermios: TermIO.Termios;
  HaveOrigTermios: Boolean = False;
  SigWinchReceived: Boolean = False;
  UnixInBuf: array[0..511] of Byte;
  UnixInLen: Integer = 0;

procedure HandleSigWinch(Sig: cInt); cdecl;
begin
  if Sig = SIGWINCH then
    SigWinchReceived := True;
end;

{ The zone of the clock. Free Pascal 3.2 follows TZ only behind a colon, and believes /etc/timezone, which can be out
  of date, more than /etc/localtime. The calendar has the same rule: here() in ical.rs }
procedure UnixZone;
var
  S, Dir: AnsiString;
  F: cInt;
  B: array[0..3] of Char;
  Good: Boolean;
begin
  S := SysUtils.GetEnvironmentVariable('TZ');
  if (S <> '') and (S[1] = ':') then Delete(S, 1, 1);
  if S = '' then S := '/etc/localtime'
  else if S[1] <> '/' then
  begin
    Dir := SysUtils.GetEnvironmentVariable('TZDIR');
    if Dir = '' then Dir := '/usr/share/zoneinfo';
    S := Dir + '/' + S;
  end;
  if Length(S) > 255 then Exit;
  F := fpOpen(S, O_RDONLY);
  if F < 0 then Exit;
  Good := (fpRead(F, B, 4) = 4) and (B[0] = 'T') and (B[1] = 'Z') and (B[2] = 'i') and (B[3] = 'f');
  fpClose(F);
  if not Good then Exit;
  Unix.ReadTimezoneFile(S);
  { FreeBSD has a newer Free Pascal, 3.2.3, with another way to say it }
{$IF declared(RefreshTZInfo)}
  Unix.RefreshTZInfo;
{$ELSE}
  Unix.GetLocalTimezone(fpTime);
{$ENDIF}
end;

procedure UnixWriteAll(const S: AnsiString);
var
  Off, Rem, W: SizeInt;
begin
  if Length(S) = 0 then Exit;
  Off := 1;
  Rem := Length(S);
  while Rem > 0 do
  begin
    W := fpWrite(1, S[Off], Rem);
    if W > 0 then
    begin
      Inc(Off, W);
      Dec(Rem, W);
    end
    else if (W < 0) and (fpGetErrno = ESysEINTR) then
      Continue
    else
      Break;
  end;
end;

procedure WideCharToUTF8Append(W: WideChar; var Dest: AnsiString; var Pos: Integer);
var
  Code: Word;
begin
  Code := Word(W);
  if Code < $80 then
  begin
    Dest[Pos] := Chr(Code);
    Inc(Pos);
  end
  else if Code < $800 then
  begin
    Dest[Pos] := Chr($C0 or (Code shr 6));
    Dest[Pos + 1] := Chr($80 or (Code and $3F));
    Inc(Pos, 2);
  end
  else
  begin
    Dest[Pos] := Chr($E0 or (Code shr 12));
    Dest[Pos + 1] := Chr($80 or ((Code shr 6) and $3F));
    Dest[Pos + 2] := Chr($80 or (Code and $3F));
    Inc(Pos, 3);
  end;
end;

procedure AppendStr(const S: ShortString; var Dest: AnsiString; var Pos: Integer);
var
  L: Integer;
begin
  L := Length(S);
  if L = 0 then Exit;
  if Pos + L + 32 > Length(Dest) then
    SetLength(Dest, Length(Dest) * 2 + L + 256);
  Move(S[1], Dest[Pos], L);
  Inc(Pos, L);
end;

function IntToShort(V: Integer): ShortString;
var
  S: ShortString;
begin
  Str(V, S);
  IntToShort := S;
end;

{ DOS color index (0..7) -> ANSI color offset (0..7): swap red/blue bits }
const
  DosToAnsiColor: array[0..7] of Byte = (0, 4, 2, 6, 1, 5, 3, 7);

procedure AppendAttrSGR(Attr: Byte; var Dest: AnsiString; var Pos: Integer);
var
  FG, BG: Byte;
  FgCode, BgCode: Integer;
begin
  FG := Attr and $0F;
  BG := (Attr shr 4) and $0F;
  if FG < 8 then FgCode := 30 + DosToAnsiColor[FG]
  else FgCode := 90 + DosToAnsiColor[FG - 8];
  if BG < 8 then BgCode := 40 + DosToAnsiColor[BG]
  else BgCode := 100 + DosToAnsiColor[BG - 8];
  AppendStr(#27'[' + IntToShort(FgCode) + ';' + IntToShort(BgCode) + 'm', Dest, Pos);
end;

var
  UnixColours: LongInt = 0;

{ What the terminal says about itself; there is no question that all of them answer }
function PlatColours: LongInt;
var
  T, P: AnsiString;

  function Has(const S: AnsiString): Boolean;
  begin
    Has := Pos(S, T) > 0;
  end;

begin
  if UnixColours = 0 then
  begin
    T := LowerCase(GetEnvironmentVariable('TERM'));
    P := LowerCase(GetEnvironmentVariable('COLORTERM'));
    if (P = 'truecolor') or (P = '24bit') or Has('direct') or Has('kitty') or Has('alacritty') or Has('foot') or Has('ghostty') or
       Has('wezterm') or Has('contour') or (GetEnvironmentVariable('WT_SESSION') <> '') or (GetEnvironmentVariable('KONSOLE_VERSION') <> '') or
       (StrToIntDef(GetEnvironmentVariable('VTE_VERSION'), 0) >= 3600) then UnixColours := 16777216
    else begin
      P := LowerCase(GetEnvironmentVariable('TERM_PROGRAM'));
      if (P = 'iterm.app') or (P = 'wezterm') or (P = 'vscode') or (P = 'ghostty') or (P = 'mintty') then UnixColours := 16777216
      else if Has('256') or Has('xterm') or Has('screen') or Has('tmux') or Has('rxvt') then UnixColours := 256
      else UnixColours := 16;
    end;
  end;
  PlatColours := UnixColours;
end;

procedure PlatGetScreenSize(var W, H: Word);
var
  WS: TWinSize;
  Cols, Rows: Integer;
begin
  W := 80;
  H := 25;
  FillChar(WS, SizeOf(WS), 0);
  if (fpIOCtl(1, TIOCGWINSZ, @WS) = 0) or (fpIOCtl(0, TIOCGWINSZ, @WS) = 0) then
  begin
    Cols := WS.ws_col;
    Rows := WS.ws_row;
    if Cols >= 40 then
    begin
      if Cols > 255 then Cols := 255;
      W := Word(Cols);
    end;
    if Rows >= 12 then
    begin
      if Rows > 120 then Rows := 120;
      H := Word(Rows);
    end;
  end;
end;

procedure PlatInitVideo(var W, H: Word);
var
  SA: SigActionRec;
begin
  FillChar(SA, SizeOf(SA), 0);
  SA.sa_handler := SigActionHandler(@HandleSigWinch);
  fpSigAction(SIGWINCH, @SA, nil);

  PlatGetScreenSize(W, H);
  CurScreenW := W;
  CurScreenH := H;
  EnsureShadow(W, H);
  { Enter alternate screen buffer, reset attributes, clear, hide cursor }
  UnixWriteAll(#27'[?1049h'#27'[0m'#27'[2J'#27'[H'#27'[?25l');
  VideoActive := True;
end;

procedure PlatDoneVideo;
begin
  if not VideoActive then Exit;
  VideoActive := False;
  { Disable mouse, show cursor, reset SGR, leave alternate screen }
  UnixWriteAll(#27'[?1006l'#27'[?1002l'#27'[?1000l'#27'[0m'#27'[?25h'#27'[?1049l');
  if ShadowBuf <> nil then
  begin
    FreeMem(ShadowBuf, ShadowCells * SizeOf(LongWord));
    ShadowBuf := nil;
    ShadowCells := 0;
  end;
end;

procedure PlatClearNativeScreen;
begin
  UnixWriteAll(#27'[0m'#27'[2J'#27'[H');
end;

procedure PlatFlushScreen(Buf: PPlatCells; W, H: Word;
                          CurX, CurY: Integer; CurLines: Word;
                          ForceFull: Boolean);
var
  OutStr: AnsiString;
  OutPos: Integer;
  Row, Col, Idx: LongInt;
  Cell: LongWord;
  Attr, LastAttr: Byte;
  HaveAttr, CurVis: Boolean;
  InRun, Pics, Other: Boolean;
  Q, Last: TPicCell;

  procedure Colour(const Kind: ShortString; V: LongWord);
  begin
    if PlatColours = 256 then AppendStr(Kind + ';5;' + IntToShort(V), OutStr, OutPos)
    else AppendStr(Kind + ';2;' + IntToShort(V shr 16) + ';' + IntToShort(V shr 8 and 255) + ';' + IntToShort(V and 255), OutStr, OutPos);
  end;

begin
  if (Buf = nil) or (W = 0) or (H = 0) then Exit;
  EnsureShadow(W, H);
  Pics := PicReady(LongInt(W) * H);
  Q.Up := NoPic; Q.Low := NoPic;
  Last := Q;

  SetLength(OutStr, LongInt(W) * LongInt(H) * 6 + 256);
  OutPos := 1;
  HaveAttr := False;
  LastAttr := 0;

  for Row := 0 to Integer(H) - 1 do
  begin
    Idx := Row * LongInt(W);
    InRun := False;
    for Col := 0 to Integer(W) - 1 do
    begin
      Cell := CellHere(Buf, Idx + Col, W);
      Other := False;
      if Pics and not PicFresh and not ForceFull and (Cell = ShadowBuf^[Idx + Col]) then Q := PicSeen^[Idx + Col]
      else if Pics then
      begin
        PicHere(Cell, Q);
        Other := (Q.Up <> PicSeen^[Idx + Col].Up) or (Q.Low <> PicSeen^[Idx + Col].Low);
        PicSeen^[Idx + Col] := Q;
      end;
      if ForceFull or Other or (Cell <> ShadowBuf^[Idx + Col]) then
      begin
        ShadowBuf^[Idx + Col] := Cell;
        if HasLook(Cell) and (Looks[Cell shr 16].Part = 2) then begin InRun := False; Continue end;
        if not InRun then
        begin
          if OutPos = 1 then
            AppendStr(#27'[?25l', OutStr, OutPos); { Hide cursor during repaint }
          AppendStr(#27'[' + IntToShort(Row + 1) + ';' + IntToShort(Col + 1) + 'H', OutStr, OutPos);
          InRun := True;
        end;
        if (Q.Up <> NoPic) and (PlatColours > 16) then
        begin
          if (Q.Up <> Last.Up) or (Q.Low <> Last.Low) then
          begin
            AppendStr(#27'[', OutStr, OutPos);
            Colour('38', Q.Up);
            AppendStr(';', OutStr, OutPos);
            Colour('48', Q.Low);
            AppendStr('m', OutStr, OutPos);
            Last := Q;
          end;
          HaveAttr := False;
          if OutPos + 16 > Length(OutStr) then SetLength(OutStr, Length(OutStr) * 2 + 256);
          WideCharToUTF8Append(#$2580, OutStr, OutPos);
          Continue;
        end;
        Last.Up := NoPic;
        if HasLook(Cell) then
        begin
          AppendStr(LookSeq(Cell), OutStr, OutPos);
          AppendStr(Looks[Cell shr 16].Text, OutStr, OutPos);
          { the next one begins without its style }
          if Looks[Cell shr 16].Style <> 0 then AppendStr(#27'[0m', OutStr, OutPos);
          HaveAttr := False;
          if LookOdd(Cell) then InRun := False;
          Continue;
        end;
        Attr := Byte(Cell shr 8);
        if Q.Up <> NoPic then Attr := Q.Up or Q.Low shl 4;
        if (not HaveAttr) or (Attr <> LastAttr) then
        begin
          AppendAttrSGR(Attr, OutStr, OutPos);
          LastAttr := Attr;
          HaveAttr := True;
        end;
        if OutPos + 16 > Length(OutStr) then
          SetLength(OutStr, Length(OutStr) * 2 + 256);
        if Q.Up <> NoPic then WideCharToUTF8Append(#$2580, OutStr, OutPos)
        else WideCharToUTF8Append(DosByteToWideChar(Byte(Cell)), OutStr, OutPos);
      end
      else
        InRun := False;
    end;
  end;
  PicFresh := False;

  CurVis := (CurLines <> $2000) and (CurLines <> $2020) and (Hi(CurLines) < $20) and
            (CurX >= 0) and (CurY >= 0) and (CurX < Integer(W)) and (CurY < Integer(H));

  if (OutPos > 1) or (CurX <> ShadowCurX) or (CurY <> ShadowCurY) or
     (CurLines <> ShadowCurLines) or ForceFull then
  begin
    if CurVis then
    begin
      AppendStr(#27'[' + IntToShort(CurY + 1) + ';' + IntToShort(CurX + 1) + 'H'#27'[?25h', OutStr, OutPos);
    end
    else if (OutPos > 1) or (CurLines <> ShadowCurLines) or ForceFull then
    begin
      AppendStr(#27'[?25l', OutStr, OutPos);
    end;
    ShadowCurX := CurX;
    ShadowCurY := CurY;
    ShadowCurLines := CurLines;
  end;

  if OutPos > 1 then
  begin
    SetLength(OutStr, OutPos - 1);
    UnixWriteAll(OutStr);
  end;
end;

function PlatCheckResize(var NewW, NewH: Word): Boolean;
var
  W, H: Word;
begin
  if SigWinchReceived then
  begin
    SigWinchReceived := False;
    PlatGetScreenSize(W, H);
    CurScreenW := W;
    CurScreenH := H;
    NewW := W;
    NewH := H;
    PlatCheckResize := True;
  end
  else
  begin
    NewW := CurScreenW;
    NewH := CurScreenH;
    PlatCheckResize := False;
  end;
end;

function UnixStdinReadable(TimeoutMs: LongInt): Boolean;
var
  Fds: TFDSet;
  TV: TTimeVal;
  Res: cInt;
begin
  fpFD_ZERO(Fds);
  fpFD_SET(0, Fds);
  TV.tv_sec := TimeoutMs div 1000;
  TV.tv_usec := (TimeoutMs mod 1000) * 1000;
  Res := fpSelect(1, @Fds, nil, nil, @TV);
  UnixStdinReadable := (Res > 0) and (fpFD_ISSET(0, Fds) <> 0);
end;

procedure UnixFillInput(WaitMs: LongInt);
var
  N: SizeInt;
begin
  if UnixInLen >= SizeOf(UnixInBuf) then Exit;
  if not UnixStdinReadable(WaitMs) then Exit;
  N := fpRead(0, UnixInBuf[UnixInLen], SizeOf(UnixInBuf) - UnixInLen);
  if N > 0 then Inc(UnixInLen, N);
end;

procedure UnixConsume(Count: Integer);
begin
  if Count <= 0 then Exit;
  if Count >= UnixInLen then
    UnixInLen := 0
  else
  begin
    Move(UnixInBuf[Count], UnixInBuf[0], UnixInLen - Count);
    Dec(UnixInLen, Count);
  end;
end;

procedure DecodeXtermMods(ModParam: Integer; var IsShift, IsCtrl, IsAlt: Boolean; var Sh: Byte);
var
  M: Integer;
begin
  M := ModParam - 1;
  if M < 0 then M := 0;
  IsShift := (M and 1) <> 0;
  IsAlt := (M and 2) <> 0;
  IsCtrl := (M and 4) <> 0;
  Sh := 0;
  if IsShift then Sh := Sh or platLeftShift;
  if IsCtrl then Sh := Sh or platCtrlShift;
  if IsAlt then Sh := Sh or platAltShift;
end;

procedure DecodeCsiTilde(Code, ModParam: Integer);
var
  IsShift, IsCtrl, IsAlt: Boolean;
  Sh: Byte;
  KC: Word;
begin
  DecodeXtermMods(ModParam, IsShift, IsCtrl, IsAlt, Sh);
  KC := 0;
  case Code of
    1, 7: if IsCtrl then KC := $7700 else if IsAlt then KC := $9700 else KC := $4700; { Home }
    2:    if IsCtrl then KC := $9200 else if IsShift then KC := $C300 else if IsAlt then KC := $A200 else KC := $5200; { Ins }
    3:    if IsCtrl then KC := $9300 else if IsShift then KC := $C400 else if IsAlt then KC := $A300 else KC := $5300; { Del }
    4, 8: if IsCtrl then KC := $7500 else if IsAlt then KC := $9F00 else KC := $4F00; { End }
    5:    if IsCtrl then KC := $8400 else if IsAlt then KC := $9900 else KC := $4900; { PgUp }
    6:    if IsCtrl then KC := $7600 else if IsAlt then KC := $A100 else KC := $5100; { PgDn }
    11:   KC := MakeFKey(1, IsShift, IsCtrl, IsAlt);
    12:   KC := MakeFKey(2, IsShift, IsCtrl, IsAlt);
    13:   KC := MakeFKey(3, IsShift, IsCtrl, IsAlt);
    14:   KC := MakeFKey(4, IsShift, IsCtrl, IsAlt);
    15:   KC := MakeFKey(5, IsShift, IsCtrl, IsAlt);
    17:   KC := MakeFKey(6, IsShift, IsCtrl, IsAlt);
    18:   KC := MakeFKey(7, IsShift, IsCtrl, IsAlt);
    19:   KC := MakeFKey(8, IsShift, IsCtrl, IsAlt);
    20:   KC := MakeFKey(9, IsShift, IsCtrl, IsAlt);
    21:   KC := MakeFKey(10, IsShift, IsCtrl, IsAlt);
    23:   KC := MakeFKey(11, IsShift, IsCtrl, IsAlt);
    24:   KC := MakeFKey(12, IsShift, IsCtrl, IsAlt);
  end;
  if KC <> 0 then
  begin
    CurShiftState := Sh;
    EnqueueKey(KC, Sh);
  end;
end;

procedure DecodeCsiFinal(FinalCh: Char; ModParam: Integer);
var
  IsShift, IsCtrl, IsAlt: Boolean;
  Sh: Byte;
  KC: Word;
begin
  DecodeXtermMods(ModParam, IsShift, IsCtrl, IsAlt, Sh);
  KC := 0;
  case FinalCh of
    'A': if IsAlt then KC := $9800 else if IsCtrl then KC := $8D00 else KC := $4800; { Up }
    'B': if IsAlt then KC := $A000 else if IsCtrl then KC := $9100 else KC := $5000; { Down }
    'C': if IsAlt then KC := $9D00 else if IsCtrl then KC := $7400 else KC := $4D00; { Right }
    'D': if IsAlt then KC := $9B00 else if IsCtrl then KC := $7300 else KC := $4B00; { Left }
    'H': if IsAlt then KC := $9700 else if IsCtrl then KC := $7700 else KC := $4700; { Home }
    'F': if IsAlt then KC := $9F00 else if IsCtrl then KC := $7500 else KC := $4F00; { End }
    'Z': begin KC := $0F00; Sh := platLeftShift; end; { Shift+Tab }
    'P': KC := MakeFKey(1, IsShift, IsCtrl, IsAlt);
    'Q': KC := MakeFKey(2, IsShift, IsCtrl, IsAlt);
    'R': KC := MakeFKey(3, IsShift, IsCtrl, IsAlt);
    'S': KC := MakeFKey(4, IsShift, IsCtrl, IsAlt);
  end;
  if KC <> 0 then
  begin
    CurShiftState := Sh;
    EnqueueKey(KC, Sh);
  end;
end;

procedure HandleSgrMouse(BtnCode, MX, MY: Integer; IsPress: Boolean);
var
  Btn: Byte;
  NowMs: QWord;
  IsDbl: Boolean;
begin
  Dec(MX); Dec(MY);
  if MX < 0 then MX := 0;
  if MY < 0 then MY := 0;
  if MX >= Integer(CurScreenW) then MX := Integer(CurScreenW) - 1;
  if MY >= Integer(CurScreenH) then MY := Integer(CurScreenH) - 1;

  { Wheel events }
  if (BtnCode and 64) <> 0 then
  begin
    EnqueueWheel((BtnCode and 3) = 0);
    Exit;
  end;

  { Motion event }
  if (BtnCode and 32) <> 0 then
  begin
    CurMouseX := MX;
    CurMouseY := MY;
    EnqueueMouse(platEvMouseMove, CurMouseBtns, False, MX, MY);
    Exit;
  end;

  case (BtnCode and 3) of
    0: Btn := platMbLeft;
    1: Btn := platMbMiddle;
    2: Btn := platMbRight;
    else Btn := 0;
  end;

  if IsPress and (Btn <> 0) then
  begin
    NowMs := PlatGetTickMs;
    IsDbl := (Btn = LastClickBtn) and (MX = LastClickX) and (MY = LastClickY) and
             (NowMs >= LastClickMs) and (NowMs - LastClickMs <= 400);
    LastClickMs := NowMs;
    LastClickX := MX;
    LastClickY := MY;
    LastClickBtn := Btn;
    CurMouseBtns := CurMouseBtns or Btn;
    CurMouseX := MX;
    CurMouseY := MY;
    EnqueueMouse(platEvMouseDown, CurMouseBtns, IsDbl, MX, MY);
  end
  else
  begin
    EnqueueMouse(platEvMouseUp, CurMouseBtns, False, MX, MY);
    CurMouseBtns := CurMouseBtns and (not Btn);
    CurMouseX := MX;
    CurMouseY := MY;
  end;
end;

var
  ShiftMs: QWord = 0;                 { when a key was read }

procedure UnixPumpInput;
var
  B, B2: Byte;
  I, P1, P2, P3, FieldIdx: Integer;
  FinalCh: Char;
  KC: Word;
begin
  UnixFillInput(0);

  { what is pasted can be longer than the queue: the rest waits here }
  while (UnixInLen > 0) and (KeyCount < EventQueueCap - 2) and (MouseCount < EventQueueCap - 2) do
  begin
    B := UnixInBuf[0];
    ShiftMs := PlatGetTickMs;

    if B = 27 then { ESC or escape sequence }
    begin
      if UnixInLen = 1 then
        UnixFillInput(25); { Wait briefly to distinguish Alt/CSI from lone ESC }
      if UnixInLen = 1 then
      begin
        UnixConsume(1);
        CurShiftState := 0;
        EnqueueKey($011B, 0); { kbEsc }
        Continue;
      end;

      B2 := UnixInBuf[1];

      { CSI: ESC [ ... }
      if B2 = Ord('[') then
      begin
        if UnixInLen < 3 then UnixFillInput(20);
        { Linux console F1..F5: ESC [ [ A..E }
        if (UnixInLen >= 4) and (UnixInBuf[2] = Ord('[')) then
        begin
          FinalCh := Chr(UnixInBuf[3]);
          UnixConsume(4);
          if (FinalCh >= 'A') and (FinalCh <= 'E') then
            EnqueueKey(MakeFKey(Ord(FinalCh) - Ord('A') + 1, False, False, False), 0);
          Continue;
        end;

        { SGR 1006 mouse: ESC [ < b ; x ; y M/m }
        if (UnixInLen >= 3) and (UnixInBuf[2] = Ord('<')) then
        begin
          I := 3;
          P1 := 0; P2 := 0; P3 := 0; FieldIdx := 0;
          while (I < UnixInLen) and (UnixInBuf[I] <> Ord('M')) and (UnixInBuf[I] <> Ord('m')) do
          begin
            if UnixInBuf[I] = Ord(';') then Inc(FieldIdx)
            else if (UnixInBuf[I] >= Ord('0')) and (UnixInBuf[I] <= Ord('9')) then
            begin
              case FieldIdx of
                0: P1 := P1 * 10 + (UnixInBuf[I] - Ord('0'));
                1: P2 := P2 * 10 + (UnixInBuf[I] - Ord('0'));
                2: P3 := P3 * 10 + (UnixInBuf[I] - Ord('0'));
              end;
            end;
            Inc(I);
          end;
          if I >= UnixInLen then
          begin
            UnixFillInput(20);
            if I >= UnixInLen then begin UnixConsume(UnixInLen); Break; end;
            Continue;
          end;
          FinalCh := Chr(UnixInBuf[I]);
          UnixConsume(I + 1);
          HandleSgrMouse(P1, P2, P3, FinalCh = 'M');
          Continue;
        end;

        { Standard CSI params: digits and semicolons terminated by $40..$7E }
        I := 2;
        P1 := 0; P2 := 0; FieldIdx := 0;
        while (I < UnixInLen) and not ((UnixInBuf[I] >= $40) and (UnixInBuf[I] <= $7E)) do
        begin
          if UnixInBuf[I] = Ord(';') then Inc(FieldIdx)
          else if (UnixInBuf[I] >= Ord('0')) and (UnixInBuf[I] <= Ord('9')) then
          begin
            if FieldIdx = 0 then P1 := P1 * 10 + (UnixInBuf[I] - Ord('0'))
            else if FieldIdx = 1 then P2 := P2 * 10 + (UnixInBuf[I] - Ord('0'));
          end;
          Inc(I);
        end;
        if I >= UnixInLen then
        begin
          UnixFillInput(20);
          if I >= UnixInLen then begin UnixConsume(UnixInLen); Break; end;
          Continue;
        end;
        FinalCh := Chr(UnixInBuf[I]);
        UnixConsume(I + 1);
        if FinalCh = '~' then
          DecodeCsiTilde(P1, P2)
        else
          DecodeCsiFinal(FinalCh, P2);
        Continue;
      end;

      { SS3: ESC O P/Q/R/S/H/F/A..D }
      if B2 = Ord('O') then
      begin
        if UnixInLen < 3 then UnixFillInput(20);
        if UnixInLen >= 3 then
        begin
          FinalCh := Chr(UnixInBuf[2]);
          UnixConsume(3);
          DecodeCsiFinal(FinalCh, 1);
          Continue;
        end;
      end;

      { Alt + key: ESC + byte }
      UnixConsume(2);
      if B2 = 27 then
      begin
        CurShiftState := 0;
        EnqueueKey($011B, 0);
      end
      else if (B2 = 13) or (B2 = 10) then
      begin
        CurShiftState := platAltShift;
        EnqueueKey($1C00, platAltShift);
      end
      else if (B2 = 127) or (B2 = 8) then
      begin
        CurShiftState := platAltShift;
        EnqueueKey($0E00, platAltShift);
      end
      else if B2 in [1..26] then
      begin
        CurShiftState := platAltShift or platCtrlShift;
        EnqueueKey(MakeCtrlAltKey(Chr(B2 + 64)), CurShiftState);
      end
      else
      begin
        KC := MakeAltCharKey(Chr(B2));
        if KC <> 0 then
        begin
          CurShiftState := platAltShift;
          if Chr(B2) in ['A'..'Z'] then CurShiftState := platAltShift or 2;
          EnqueueKey(KC, CurShiftState);
        end;
      end;
      Continue;
    end;

    { Single byte keys }
    UnixConsume(1);
    CurShiftState := 0;
    case B of
      13, 10: EnqueueKey($1C0D, 0); { Enter }
      9:      EnqueueKey($0F09, 0); { Tab }
      127, 8: EnqueueKey($0E08, 0); { BackSpace }
      1..7, 11..12, 14..26:
        begin
          CurShiftState := platCtrlShift;
          EnqueueKey((Word(AltLetterScan[B - 1]) shl 8) or Word(B), platCtrlShift);
        end;
      0: { Ctrl+Space }
        begin
          CurShiftState := platCtrlShift;
          EnqueueKey($3900, platCtrlShift);
        end;
      31: { Ctrl+/, which terminals send as Ctrl+_ }
        begin
          CurShiftState := platCtrlShift;
          EnqueueKey($9500, platCtrlShift);
        end;
      else
      begin
        if B >= 32 then
          EnqueueKey(Word(B), 0);
      end;
    end;
  end;
  { nothing tells when Ctrl or Alt is let go }
  if (CurShiftState <> 0) and (KeyCount = 0) and (PlatGetTickMs - ShiftMs >= 400) then CurShiftState := 0;
end;

procedure PlatInitEvents;
var
  Raw: TermIO.Termios;
begin
  CurShiftState := 0; { a key released while another program had the terminal }
  KeyHead := 0; KeyTail := 0; KeyCount := 0;
  MouseHead := 0; MouseTail := 0; MouseCount := 0;
  UnixInLen := 0;
  CurMouseBtns := 0;
  LastClickMs := 0;
  LastClickX := -1;
  LastClickY := -1;
  LastClickBtn := 0;

  if TCGetAttr(0, OrigTermios) = 0 then
  begin
    HaveOrigTermios := True;
    Raw := OrigTermios;
    CFMakeRaw(Raw);
    Raw.c_cc[VMIN] := 0;
    Raw.c_cc[VTIME] := 0;
    TCSetAttr(0, TCSANOW, Raw);
  end;
  { Enable SGR 1006 mouse tracking }
  UnixWriteAll(#27'[?1000h'#27'[?1002h'#27'[?1006h');
  EventsActive := True;
end;

procedure PlatDoneEvents;
begin
  if not EventsActive then Exit;
  EventsActive := False;
  UnixWriteAll(#27'[?1006l'#27'[?1002l'#27'[?1000l');
  if HaveOrigTermios then
    TCSetAttr(0, TCSANOW, OrigTermios);
end;

function PlatPollKey(var KeyCode: Word; var Shift: Byte): Boolean;
begin
  UnixPumpInput;
  if NextKey(KeyCode, Shift) then
  begin
    { others may be read already, and Shift belongs to this one }
    CurShiftState := Shift;
    PlatPollKey := True;
  end
  else PlatPollKey := False;
end;

function PlatKeyPressed: Boolean;
begin
  UnixPumpInput;
  PlatKeyPressed := KeyCount > 0;
end;

function PlatPollMouse(var Ev: TPlatMouseEv): Boolean;
begin
  UnixPumpInput;
  if MouseCount > 0 then
  begin
    Ev := MouseQ[MouseHead];
    MouseHead := (MouseHead + 1) mod EventQueueCap;
    Dec(MouseCount);
    PlatPollMouse := True;
  end
  else
  begin
    Ev.What := platEvNothing;
    PlatPollMouse := False;
  end;
end;

function PlatGetShiftState: Byte;
begin
  PlatGetShiftState := CurShiftState;
end;

function PlatHasMouse: Boolean;
begin
  PlatHasMouse := True;
end;

procedure PlatWaitEvent(TimeoutMs: LongWord);
begin
  if (KeyCount > 0) or (MouseCount > 0) or (UnixInLen > 0) then Exit;
  UnixStdinReadable(LongInt(TimeoutMs));
end;

function PlatGetTickMs: QWord;
var
  TV: TTimeVal;
begin
  fpGetTimeOfDay(@TV, nil);
  PlatGetTickMs := QWord(TV.tv_sec) * 1000 + QWord(TV.tv_usec div 1000);
end;

procedure PlatSleepMs(Ms: LongWord);
begin
  SysUtils.Sleep(Ms);
end;

procedure PlatBeep(Freq, DurMs: Word);
begin
  if (Freq > 0) and (DurMs > 0) then
    UnixWriteAll(#7);
end;

function PlatDiskFree(const Path: String): Int64;
begin
  if Path <> '' then { SysUtils.DiskFree(0) queries current mount on Unix }
    PlatDiskFree := SysUtils.DiskFree(0)
  else
    PlatDiskFree := SysUtils.DiskFree(0);
end;

function PlatDiskSize(const Path: String): Int64;
begin
  if Path <> '' then
    PlatDiskSize := SysUtils.DiskSize(0)
  else
    PlatDiskSize := SysUtils.DiskSize(0);
end;

{$IF DEFINED(DARWIN) OR DEFINED(FREEBSD)}
function BsdSysctlByName(Name: PAnsiChar; OldP: Pointer; var OldLen: SizeUInt;
                         NewP: Pointer; NewLen: SizeUInt): LongInt; cdecl;
  external 'c' name 'sysctlbyname';
{$ENDIF}

procedure PlatGetMemoryInfo(var TotalPhys, AvailPhys: Int64);
var
  SwapT, SwapA, HU, HT, HF: Int64;
begin
  PlatGetMemoryDetails(TotalPhys, AvailPhys, SwapT, SwapA, HU, HT, HF);
end;

procedure PlatGetMemoryDetails(var TotalPhys, AvailPhys, TotalSwap, AvailSwap,
                               HeapUsed, HeapTotal, HeapFree: Int64);
var
  HS: TFPCHeapStatus;
{$IFDEF LINUX}
  F: Text;
  Line, NumStr: String;
  I: Integer;
  ValKB: Int64;
  Code: Integer;
{$ENDIF}
{$IF DEFINED(DARWIN) OR DEFINED(FREEBSD)}
  MemVal: QWord;
  MemLen: SizeUInt;
{$ENDIF}
begin
  TotalPhys := 0;
  AvailPhys := 0;
  TotalSwap := 0;
  AvailSwap := 0;
  {$IFDEF LINUX}
  Assign(F, '/proc/meminfo');
  {$PUSH}{$I-}
  Reset(F);
  {$POP}
  if IOResult = 0 then
  begin
    while not Eof(F) do
    begin
      ReadLn(F, Line);
      if (Copy(Line, 1, 9) = 'MemTotal:') or
         (Copy(Line, 1, 13) = 'MemAvailable:') or
         (Copy(Line, 1, 10) = 'SwapTotal:') or
         (Copy(Line, 1, 9) = 'SwapFree:') then
      begin
        NumStr := '';
        for I := 1 to Length(Line) do
          if (Line[I] >= '0') and (Line[I] <= '9') then
            NumStr := NumStr + Line[I]
          else if NumStr <> '' then
            Break;
        Val(NumStr, ValKB, Code);
        if Code = 0 then
        begin
          if Copy(Line, 1, 9) = 'MemTotal:' then TotalPhys := ValKB * 1024
          else if Copy(Line, 1, 13) = 'MemAvailable:' then AvailPhys := ValKB * 1024
          else if Copy(Line, 1, 10) = 'SwapTotal:' then TotalSwap := ValKB * 1024
          else if Copy(Line, 1, 9) = 'SwapFree:' then AvailSwap := ValKB * 1024;
        end;
      end;
    end;
    Close(F);
  end;
  {$ENDIF}
  {$IF DEFINED(DARWIN) OR DEFINED(FREEBSD)}
  MemVal := 0; MemLen := SizeOf(MemVal);
  {$IFDEF DARWIN}
  if BsdSysctlByName('hw.memsize', @MemVal, MemLen, nil, 0) = 0 then
  {$ELSE}
  if BsdSysctlByName('hw.physmem', @MemVal, MemLen, nil, 0) = 0 then
  {$ENDIF}
  begin
    if MemVal > QWord(High(Int64)) then TotalPhys := High(Int64)
    else TotalPhys := Int64(MemVal);
    AvailPhys := TotalPhys div 2;
  end;
  {$ENDIF}
  HS := GetFPCHeapStatus;
  HeapUsed := HS.CurrHeapUsed;
  HeapTotal := HS.CurrHeapSize;
  HeapFree := HS.CurrHeapFree;
end;

procedure PlatGetSystemDetails(var OSName, ArchName, HostName, CPUModel: String;
                               var CPUCores: LongInt);
var
  U: UtsName;
{$IFDEF LINUX}
  F: Text;
  Line, ValStr: String;
  P: Integer;
  Cores: LongInt;
{$ENDIF}
begin
  OSName := {$I %FPCTARGETOS%};
  ArchName := {$I %FPCTARGETCPU%};
  HostName := 'localhost';
  CPUModel := ArchName + ' compatible';
  CPUCores := 1;

  FillChar(U, SizeOf(U), 0);
  if fpUname(U) = 0 then
  begin
    OSName := StrPas(@U.SysName[0]) + ' ' + StrPas(@U.Release[0]);
    ArchName := StrPas(@U.Machine[0]);
    HostName := StrPas(@U.NodeName[0]);
  end;

  {$IFDEF LINUX}
  Assign(F, '/etc/os-release');
  {$PUSH}{$I-}
  Reset(F);
  {$POP}
  if IOResult = 0 then
  begin
    while not Eof(F) do
    begin
      ReadLn(F, Line);
      if Copy(Line, 1, 12) = 'PRETTY_NAME=' then
      begin
        ValStr := Copy(Line, 13, 255);
        if (Length(ValStr) >= 2) and (ValStr[1] = '"') and (ValStr[Length(ValStr)] = '"') then
          ValStr := Copy(ValStr, 2, Length(ValStr) - 2);
        if ValStr <> '' then OSName := ValStr;
        Break;
      end;
    end;
    Close(F);
  end;

  Cores := 0;
  Assign(F, '/proc/cpuinfo');
  {$PUSH}{$I-}
  Reset(F);
  {$POP}
  if IOResult = 0 then
  begin
    while not Eof(F) do
    begin
      ReadLn(F, Line);
      if Copy(Line, 1, 9) = 'processor' then
        Inc(Cores)
      else if Copy(Line, 1, 10) = 'model name' then
      begin
        if CPUModel = ArchName + ' compatible' then
        begin
          P := Pos(':', Line);
          if P > 0 then
          begin
            ValStr := Copy(Line, P + 1, 255);
            while (Length(ValStr) > 0) and (ValStr[1] in [' ', #9]) do Delete(ValStr, 1, 1);
            if ValStr <> '' then CPUModel := ValStr;
          end;
        end;
      end
      else if (CPUModel = ArchName + ' compatible') and
              ((Copy(Line, 1, 8) = 'Hardware') or
               (Copy(Line, 1, 4) = 'cpu'#9)) then
      begin
        P := Pos(':', Line);
        if P > 0 then
        begin
          ValStr := Copy(Line, P + 1, 255);
          while (Length(ValStr) > 0) and (ValStr[1] in [' ', #9]) do Delete(ValStr, 1, 1);
          if ValStr <> '' then CPUModel := ValStr;
        end;
      end;
    end;
    Close(F);
  end;
  if Cores > 0 then CPUCores := Cores;
  {$ENDIF}
end;

function PlatIsReparseOrSymlink(const FullPath: String): Boolean;
var
  St: Stat;
begin
  PlatIsReparseOrSymlink := False;
  if FullPath = '' then Exit;
  FillChar(St, SizeOf(St), 0);
  if fpLStat(FullPath, St) = 0 then
    PlatIsReparseOrSymlink := fpS_ISLNK(St.st_mode);
end;

procedure PlatScanSubDirs(const FullPath: String; CountLen: Boolean;
                          OnSubDir: TPlatSubDirProc; UserData: Pointer;
                          var DirSize: Int64; var FileCount: LongInt);
var
  SR: SysUtils.TSearchRec;
  Mask, ChildPath, NameS: String;
begin
  DirSize := 0;
  FileCount := 0;
  if FullPath = '' then Exit;
  if FullPath[Length(FullPath)] = DirectorySeparator then
    Mask := FullPath + '*'
  else
    Mask := FullPath + DirectorySeparator + '*';
  if SysUtils.FindFirst(Mask, SysUtils.faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') and
         ((SR.Attr and SysUtils.faVolumeID) = 0) then
      begin
        if (SR.Attr and SysUtils.faDirectory) <> 0 then
        begin
          if FullPath[Length(FullPath)] = DirectorySeparator then
            ChildPath := FullPath + SR.Name
          else
            ChildPath := FullPath + DirectorySeparator + SR.Name;
          if (Length(SR.Name) <= 64) and not PlatIsReparseOrSymlink(ChildPath) then
          begin
            NameS := SR.Name;
            if OnSubDir <> nil then OnSubDir(NameS, UserData);
          end;
        end
        else if CountLen then
        begin
          if SR.Size > 0 then
          begin
            Inc(DirSize, SR.Size);
          end;
          Inc(FileCount);
        end;
      end;
    until SysUtils.FindNext(SR) <> 0;
    SysUtils.FindClose(SR);
  end;
end;

function PlatGetDrivesMask: LongWord;
begin
  { Expose drive C: bit so legacy drive selector maps cleanly to Unix root }
  PlatGetDrivesMask := $04;
end;

function PlatRunShell(const Cmd: String): Integer;
begin
  PlatRunShell := fpSystem(Cmd);
end;

function PlatClipboardAvailable: Boolean;
begin
  PlatClipboardAvailable := True;
end;

{ Other programs get it from the terminal, which most of them pass on (OSC 52).
  The bare console and very long texts are left out: there it would be shown. }
function PlatClipboardSet(const Data: AnsiString): Boolean;
const
  Abc: array[0..63] of Char = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var
  S, T: AnsiString;
  I, N: SizeInt;
  V: LongWord;
begin
  FallbackClip := Data;
  PlatClipboardSet := True;
  T := UTF8Encode(MixedToWide(Data));
  N := Length(T);
  if not VideoActive or (N = 0) or (N > 70000) or (GetEnvironmentVariable('TERM') = 'linux') then Exit;
  S := '';
  I := 1;
  while I <= N do
  begin
    V := Ord(T[I]) shl 16;
    if I + 1 <= N then V := V or LongWord(Ord(T[I + 1])) shl 8;
    if I + 2 <= N then V := V or Ord(T[I + 2]);
    S := S + Abc[V shr 18] + Abc[V shr 12 and 63];
    if I + 1 <= N then S := S + Abc[V shr 6 and 63] else S := S + '=';
    if I + 2 <= N then S := S + Abc[V and 63] else S := S + '=';
    Inc(I, 3);
  end;
  UnixWriteAll(#27']52;c;' + S + #7);
end;

function PlatClipboardGet: AnsiString;
begin
  PlatClipboardGet := FallbackClip;
end;

function PlatIsUnix: Boolean;
begin
  PlatIsUnix := True;
end;
{$ENDIF UNIX}

function PlatExpandPath(const P: String): String;
var
  S: AnsiString;
begin
  S := ExpandFileName(P);
  if Length(S) > 255 then SetLength(S, 255);
  PlatExpandPath := S;
end;

function PlatSettingsDir(const Dir: ShortString): ShortString;
var
  S: AnsiString;
{$IFDEF MSWINDOWS}
  H: THandle;
{$ENDIF}
begin
  PlatSettingsDir := Dir;
{$IFDEF MSWINDOWS}
  H := CreateFileA(PChar(AnsiString(Dir) + 'DN$TEST.TMP'), GENERIC_WRITE, 0, nil, CREATE_ALWAYS,
                   FILE_ATTRIBUTE_TEMPORARY or FILE_FLAG_DELETE_ON_CLOSE, 0);
  if H <> INVALID_HANDLE_VALUE then begin CloseHandle(H); Exit end;
  S := SysUtils.GetEnvironmentVariable('APPDATA');
  if S = '' then Exit;
  S := S + '\DNR\';
{$ELSE}
  if FpAccess(AnsiString(Dir), W_OK) = 0 then Exit;
  S := SysUtils.GetEnvironmentVariable('HOME');
{$IFDEF DARWIN}
  if S = '' then Exit;
  S := S + '/Library/Application Support/DNR/';
{$ELSE}
  if SysUtils.GetEnvironmentVariable('XDG_CONFIG_HOME') <> '' then S := SysUtils.GetEnvironmentVariable('XDG_CONFIG_HOME') + '/dnr/'
  else if S = '' then Exit
  else S := S + '/.config/dnr/';
{$ENDIF}
{$ENDIF}
  if (Length(S) < 200) and ForceDirectories(S) then PlatSettingsDir := S;
end;

function PlatGetBiosTicks: LongInt;
begin
  { 18.2065 Hz DOS BIOS tick counter, wrapped to 24h }
  PlatGetBiosTicks := LongInt((PlatGetTickMs * 182 div 10000) mod 1573040);
end;

{$IFDEF UNIX}
initialization
  UnixZone;
{$ENDIF}
end.
