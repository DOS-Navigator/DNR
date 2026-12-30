{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: native window backends
//  A backend only shows a pixel array and reports input; everything visible
//  is drawn by the canvas. That keeps each platform down to a few hundred
//  lines and needs no toolkit:
//    Windows      user32/gdi32
//    macOS        AppKit through the Objective-C runtime
//    other Unix   the X11 wire protocol over a socket (no libX11, no libc),
//                 which also serves Wayland desktops through XWayland
//    any target   THeadless, for scripted tests and screenshots
//
/////////////////////////////////////////////////////////////////////////}
unit dngwin;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngdraw;

const
  kmShift = 1; kmCtrl = 2; kmAlt = 4;

  { printable keys use their upper-case ASCII code }
  kkBack = 8; kkTab = 9; kkEnter = 13; kkEsc = 27; kkSpace = 32;
  kkF1 = 256; kkF2 = 257; kkF3 = 258; kkF4 = 259; kkF5 = 260; kkF6 = 261;
  kkF7 = 262; kkF8 = 263; kkF9 = 264; kkF10 = 265; kkF11 = 266; kkF12 = 267;
  kkUp = 270; kkDown = 271; kkLeft = 272; kkRight = 273; kkHome = 274; kkEnd = 275;
  kkPgUp = 276; kkPgDn = 277; kkIns = 278; kkDel = 279;
  kkPlus = 280; kkMinus = 281; kkStar = 282;            { numeric pad }

type
  TEvKind = (evNone, evKey, evText, evDown, evUp, evMove, evWheel, evSize, evPaint,
             evClose, evFocus, evMods);
  TEvent = record
    Kind: TEvKind;
    Key: Word;
    Mods: Byte;
    X, Y, Button, Clicks, Delta: Integer;   { Delta: wheel lines, >0 is up }
    Text: AnsiString;
  end;

  TWindow = class
  private
    Q: array[0..255] of TEvent;
    QH, QN: Integer;
    LastDown: QWord;
    LastX, LastY, LastClicks: Integer;
  protected
    procedure Push(const E: TEvent);
    { Key 0: one that no command knows; it is reported, for the text that follows }
    procedure PushKey(Key: Word; Mods: Byte);
    procedure PushText(const S: AnsiString; Mods: Byte);
    procedure PushMouse(Kind: TEvKind; X, Y, Button, Delta: Integer; Mods: Byte);
    procedure PushKind(Kind: TEvKind);
    procedure Pump(TimeoutMs: Integer); virtual; abstract;
  public
    W, H: Integer;            { client size in device pixels }
    Scale: Single;            { device pixels per layout unit }
    Error: AnsiString;
    OnRepaint: procedure of object;   { called during modal resize loops }
    function  Open(const Title: AnsiString; AW, AH: Integer): Boolean; virtual; abstract;
    procedure Present(C: TCanvas); virtual; abstract;
    procedure SetTitle(const S: AnsiString); virtual;
    procedure SetChrome(Bg, Fg: TColor; Dark: Boolean); virtual;
    procedure SetIcon(OnBlack, OnWhite: TCanvas); virtual;
    procedure SetClip(const S: AnsiString); virtual;
    function  GetClip: AnsiString; virtual;
    function  Next(out E: TEvent; TimeoutMs: Integer): Boolean;
  end;

  THeadless = class(TWindow)
  private
    Clip: AnsiString;
  protected
    procedure Pump(TimeoutMs: Integer); override;
  public
    function  Open(const Title: AnsiString; AW, AH: Integer): Boolean; override;
    procedure Present(C: TCanvas); override;
    procedure SetClip(const S: AnsiString); override;
    function  GetClip: AnsiString; override;
  end;

function CreateNativeWindow: TWindow;

implementation

uses
  SysUtils, dngfs
{$IFDEF MSWINDOWS}, Windows{$ELSE}{$IFDEF DARWIN}, Math, dl{$ELSE}, BaseUnix, Unix, Sockets{$ENDIF}{$ENDIF};

{ ---- Common ------------------------------------------------------------- }

procedure TWindow.SetTitle(const S: AnsiString); begin end;
procedure TWindow.SetChrome(Bg, Fg: TColor; Dark: Boolean); begin end;
procedure TWindow.SetIcon(OnBlack, OnWhite: TCanvas); begin end;
procedure TWindow.SetClip(const S: AnsiString); begin end;
function TWindow.GetClip: AnsiString; begin Result := '' end;

procedure TWindow.Push(const E: TEvent);
begin
  { coalesce motion so a slow frame never builds a backlog }
  if (E.Kind = evMove) and (QN > 0) and (Q[(QH + QN - 1) and 255].Kind = evMove) then Dec(QN);
  if QN > 255 then Exit;
  Q[(QH + QN) and 255] := E;
  Inc(QN);
end;

procedure TWindow.PushKind(Kind: TEvKind);
var
  E: TEvent;
begin
  E := Default(TEvent);
  E.Kind := Kind;
  Push(E);
end;

procedure TWindow.PushKey(Key: Word; Mods: Byte);
var
  E: TEvent;
begin
  E := Default(TEvent);
  E.Kind := evKey; E.Key := Key; E.Mods := Mods;
  Push(E);
end;

procedure TWindow.PushText(const S: AnsiString; Mods: Byte);
var
  E: TEvent;
begin
  if (S = '') or (Byte(S[1]) < 32) or (S[1] = #127) then Exit;
  E := Default(TEvent);
  E.Kind := evText; E.Text := S; E.Mods := Mods;
  Push(E);
end;

procedure TWindow.PushMouse(Kind: TEvKind; X, Y, Button, Delta: Integer; Mods: Byte);
var
  E: TEvent;
  T: QWord;
begin
  E := Default(TEvent);
  E.Kind := Kind; E.X := X; E.Y := Y; E.Button := Button; E.Delta := Delta; E.Mods := Mods;
  if Kind = evDown then
  begin
    T := NowMs;
    if (T - LastDown < 450) and (Abs(X - LastX) < 5 * Scale) and (Abs(Y - LastY) < 5 * Scale) then
      Inc(LastClicks)
    else LastClicks := 1;
    LastDown := T; LastX := X; LastY := Y;
    E.Clicks := LastClicks;
  end;
  Push(E);
end;

function TWindow.Next(out E: TEvent; TimeoutMs: Integer): Boolean;
begin
  if QN = 0 then Pump(TimeoutMs);
  Result := QN > 0;
  if not Result then begin E := Default(TEvent); Exit end;
  E := Q[QH];
  QH := (QH + 1) and 255;
  Dec(QN);
end;

function THeadless.Open(const Title: AnsiString; AW, AH: Integer): Boolean;
begin
  W := AW; H := AH;
  if Scale = 0 then Scale := 1;
  Result := True;
end;

procedure THeadless.Pump(TimeoutMs: Integer); begin end;
procedure THeadless.Present(C: TCanvas); begin end;
procedure THeadless.SetClip(const S: AnsiString); begin Clip := S end;
function THeadless.GetClip: AnsiString; begin Result := Clip end;

function Utf8Of(C: LongWord): AnsiString;
begin
  if C < $80 then Result := Chr(C)
  else if C < $800 then Result := Chr($C0 or (C shr 6)) + Chr($80 or (C and $3F))
  else if C < $10000 then
    Result := Chr($E0 or (C shr 12)) + Chr($80 or ((C shr 6) and $3F)) + Chr($80 or (C and $3F))
  else Result := Chr($F0 or (C shr 18)) + Chr($80 or ((C shr 12) and $3F)) +
                 Chr($80 or ((C shr 6) and $3F)) + Chr($80 or (C and $3F));
end;

{ Recovers straight ARGB from the icon drawn over black and over white. }
function IconPixel(B, W: TColor): TColor;
var
  A: LongInt;
  function Ch(S: Integer): LongWord;
  var
    V: LongInt;
  begin
    if A <= 0 then Exit(0);
    V := LongInt((B shr S) and 255) * 255 div A;
    if V > 255 then V := 255;
    Result := LongWord(V) shl S;
  end;
begin
  A := 255 - (LongInt((W shr 8) and 255) - LongInt((B shr 8) and 255));
  if A < 0 then A := 0 else if A > 255 then A := 255;
  Result := (LongWord(A) shl 24) or Ch(16) or Ch(8) or Ch(0);
end;

{$IFDEF MSWINDOWS}
{ ===== Win32 / Win64 ===================================================== }

type
  TWin32Window = class(TWindow)
  private
    Wnd: HWND;
    HiSur: Word;
    LastFrame: TCanvas;
    function Mods: Byte;
    function Proc(Msg: UINT; WP: WPARAM; LP: LPARAM; out R: LRESULT): Boolean;
    procedure Blit(DC: HDC);
  protected
    procedure Pump(TimeoutMs: Integer); override;
  public
    function  Open(const Title: AnsiString; AW, AH: Integer): Boolean; override;
    procedure Present(C: TCanvas); override;
    procedure SetTitle(const S: AnsiString); override;
    procedure SetChrome(Bg, Fg: TColor; Dark: Boolean); override;
    procedure SetIcon(OnBlack, OnWhite: TCanvas); override;
    procedure SetClip(const S: AnsiString); override;
    function  GetClip: AnsiString; override;
    destructor Destroy; override;
  end;

var
  TheWin: TWin32Window = nil;

function WndProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
begin
  Result := 0;
  if (TheWin <> nil) and ((TheWin.Wnd = Wnd) or (TheWin.Wnd = 0)) then
    if TheWin.Proc(Msg, WP, LP, Result) then Exit;
  Result := DefWindowProcW(Wnd, Msg, WP, LP);
end;

function Dyn(const Dll, Name: AnsiString): Pointer;
begin
  Result := GetProcAddress(LoadLibraryA(PChar(Dll)), PChar(Name));
end;

function TWin32Window.Mods: Byte;
begin
  Result := 0;
  if GetKeyState(VK_SHIFT) < 0 then Result := Result or kmShift;
  if GetKeyState(VK_CONTROL) < 0 then Result := Result or kmCtrl;
  if GetKeyState(VK_MENU) < 0 then Result := Result or kmAlt;
end;

function VkToKey(V: WPARAM; Ext: Boolean): Word;
begin
  case V of
    VK_BACK, VK_TAB, VK_RETURN, VK_ESCAPE, VK_SPACE, Ord('0')..Ord('9'), Ord('A')..Ord('Z'): Result := V;
    VK_F1..VK_F12: Result := kkF1 + V - VK_F1;
    VK_UP: Result := kkUp;       VK_DOWN: Result := kkDown;
    VK_LEFT: Result := kkLeft;   VK_RIGHT: Result := kkRight;
    VK_HOME: Result := kkHome;   VK_END: Result := kkEnd;
    VK_PRIOR: Result := kkPgUp;  VK_NEXT: Result := kkPgDn;
    VK_INSERT: Result := kkIns;  VK_DELETE: Result := kkDel;
    VK_ADD: Result := kkPlus;    VK_SUBTRACT: Result := kkMinus;
    VK_MULTIPLY: Result := kkStar;
    VK_NUMPAD0..VK_NUMPAD9: Result := Ord('0') + V - VK_NUMPAD0;
    $BA: Result := Ord(';'); $BB: Result := Ord('='); $BC: Result := Ord(',');
    $BD: Result := Ord('-'); $BE: Result := Ord('.'); $BF, VK_DIVIDE: Result := Ord('/');
    $C0: Result := Ord('`'); $DB: Result := Ord('['); $DC: Result := Ord('\');
    $DD: Result := Ord(']'); $DE: Result := Ord('''');
  else Result := 0;
  end;
end;

function TWin32Window.Proc(Msg: UINT; WP: WPARAM; LP: LPARAM; out R: LRESULT): Boolean;
var
  PS: TPaintStruct;
  K: Word;
  X, Y: Integer;
  P: TPoint;
  C: LongWord;
  Rc: Windows.PRect;
  E: TEvent;
begin
  Result := True;
  R := 0;
  X := SmallInt(LP and $FFFF); Y := SmallInt((LP shr 16) and $FFFF);
  case Msg of
    WM_PAINT:
      begin
        BeginPaint(Wnd, @PS);
        Blit(PS.hdc);
        EndPaint(Wnd, @PS);
      end;
    WM_ERASEBKGND: R := 1;
    WM_SIZE:
      if WP <> SIZE_MINIMIZED then
      begin
        W := LP and $FFFF; H := (LP shr 16) and $FFFF;
        if W < 1 then W := 1;
        if H < 1 then H := 1;
        PushKind(evSize);
        if Assigned(OnRepaint) then OnRepaint();
      end;
    WM_GETMINMAXINFO:
      begin
        PMinMaxInfo(LP)^.ptMinTrackSize.X := Round(640 * Scale);
        PMinMaxInfo(LP)^.ptMinTrackSize.Y := Round(420 * Scale);
      end;
    $02E0: { WM_DPICHANGED }
      begin
        Scale := (WP and $FFFF) / 96;
        Rc := Windows.PRect(LP);
        SetWindowPos(Wnd, 0, Rc^.Left, Rc^.Top, Rc^.Right - Rc^.Left, Rc^.Bottom - Rc^.Top,
                     SWP_NOZORDER or SWP_NOACTIVATE);
        PushKind(evSize);
      end;
    WM_CLOSE: PushKind(evClose);
    WM_SETFOCUS, WM_KILLFOCUS:
      begin
        E := Default(TEvent);
        E.Kind := evFocus; E.Key := Ord(Msg = WM_SETFOCUS);
        Push(E);
      end;
    WM_KEYDOWN, WM_SYSKEYDOWN:
      begin
        if WP in [VK_SHIFT, VK_CONTROL, VK_MENU] then
        begin
          if LP and (1 shl 30) = 0 then
          begin E := Default(TEvent); E.Kind := evMods; E.Mods := Mods; Push(E) end;
          Exit;
        end;
        if (Msg = WM_SYSKEYDOWN) and (WP = VK_F4) then Exit(False);
        if (Msg = WM_SYSKEYDOWN) and (WP = VK_SPACE) then Exit(False);
        K := VkToKey(WP, LP and (1 shl 24) <> 0);
        PushKey(K, Mods);
      end;
    WM_KEYUP, WM_SYSKEYUP:
      if WP in [VK_SHIFT, VK_CONTROL, VK_MENU] then
      begin E := Default(TEvent); E.Kind := evMods; E.Mods := Mods; E.Key := WP; Push(E) end;
    WM_SYSCHAR: if WP = VK_SPACE then Result := False;
    WM_CHAR:
      begin
        C := WP and $FFFF;
        if (C >= $D800) and (C < $DC00) then begin HiSur := C; Exit end;
        if (C >= $DC00) and (C < $E000) then
          C := $10000 + ((LongWord(HiSur) - $D800) shl 10) + (C - $DC00);
        K := Mods;
        { Ctrl+letter arrives here as a control code; AltGr as Ctrl+Alt }
        if (K and kmCtrl <> 0) and (K and kmAlt = 0) then Exit;
        PushText(Utf8Of(C), K and kmShift);
      end;
    WM_LBUTTONDOWN, WM_RBUTTONDOWN, WM_MBUTTONDOWN:
      begin
        SetCapture(Wnd);
        K := 1; if Msg = WM_RBUTTONDOWN then K := 2 else if Msg = WM_MBUTTONDOWN then K := 3;
        PushMouse(evDown, X, Y, K, 0, Mods);
      end;
    WM_LBUTTONUP, WM_RBUTTONUP, WM_MBUTTONUP:
      begin
        ReleaseCapture;
        K := 1; if Msg = WM_RBUTTONUP then K := 2 else if Msg = WM_MBUTTONUP then K := 3;
        PushMouse(evUp, X, Y, K, 0, Mods);
      end;
    WM_MOUSEMOVE: PushMouse(evMove, X, Y, Ord(WP and MK_LBUTTON <> 0), 0, Mods);
    WM_MOUSEWHEEL:
      begin
        P.X := X; P.Y := Y;
        ScreenToClient(Wnd, P);
        PushMouse(evWheel, P.X, P.Y, 0, SmallInt((WP shr 16) and $FFFF) div 40, Mods);
      end;
  else Result := False;
  end;
end;

function TWin32Window.Open(const Title: AnsiString; AW, AH: Integer): Boolean;
type
  TCtx = function(V: PtrInt): BOOL; stdcall;
  TSysDpi = function: UINT; stdcall;
var
  C: TWndClassW;
  F: Pointer;
  R: Windows.TRect;
  MW, MH: Integer;
begin
  { per-monitor v2 where available; older systems stay system-scaled }
  F := Dyn('user32.dll', 'SetProcessDpiAwarenessContext');
  if F <> nil then TCtx(F)(-4);
  F := Dyn('user32.dll', 'GetDpiForSystem');
  Scale := 1;
  if F <> nil then Scale := TSysDpi(F)() / 96;
  FillChar(C, SizeOf(C), 0);
  C.lpfnWndProc := @WndProc;
  C.hInstance := HInstance;
  C.hCursor := LoadCursor(0, IDC_ARROW);
  C.lpszClassName := 'DNRevivedGui';
  RegisterClassW(C);
  TheWin := Self;
  AW := Round(AW * Scale); AH := Round(AH * Scale);
  SystemParametersInfoW(SPI_GETWORKAREA, 0, @R, 0);
  MW := R.Right - R.Left; MH := R.Bottom - R.Top;
  if AW > MW then AW := MW;
  if AH > MH then AH := MH;
  Wnd := CreateWindowExW(0, 'DNRevivedGui', PWideChar(UTF8Decode(Title)), WS_OVERLAPPEDWINDOW,
    R.Left + (MW - AW) div 2, R.Top + (MH - AH) div 2, AW, AH, 0, 0, HInstance, nil);
  Result := Wnd <> 0;
  if not Result then begin Error := 'cannot create a window'; Exit end;
  Windows.GetClientRect(Wnd, @R);
  W := R.Right; H := R.Bottom;
end;

destructor TWin32Window.Destroy;
begin
  if Wnd <> 0 then DestroyWindow(Wnd);
  TheWin := nil;
  inherited Destroy;
end;

procedure TWin32Window.Blit(DC: HDC);
var
  B: TBitmapInfo;
begin
  if LastFrame = nil then Exit;
  FillChar(B, SizeOf(B), 0);
  B.bmiHeader.biSize := SizeOf(B.bmiHeader);
  B.bmiHeader.biWidth := LastFrame.FW;
  B.bmiHeader.biHeight := -LastFrame.FH;
  B.bmiHeader.biPlanes := 1;
  B.bmiHeader.biBitCount := 32;
  SetDIBitsToDevice(DC, 0, 0, LastFrame.FW, LastFrame.FH, 0, 0, 0, LastFrame.FH,
                    @LastFrame.Pix[0], B, DIB_RGB_COLORS);
end;

procedure TWin32Window.Present(C: TCanvas);
var
  DC: HDC;
begin
  LastFrame := C;
  DC := GetDC(Wnd);
  Blit(DC);
  ReleaseDC(Wnd, DC);
  { shown only once the first frame exists: no white flash }
  if not IsWindowVisible(Wnd) then
  begin
    ShowWindow(Wnd, SW_SHOWNORMAL);
    SetForegroundWindow(Wnd);
  end;
end;

procedure TWin32Window.Pump(TimeoutMs: Integer);
var
  M: TMsg;
begin
  if not PeekMessageW(M, 0, 0, 0, PM_NOREMOVE) and (TimeoutMs <> 0) then
    MsgWaitForMultipleObjects(0, nil, False, DWORD(TimeoutMs), $04FF);
  while (QN = 0) and PeekMessageW(M, 0, 0, 0, PM_REMOVE) do
  begin
    { one that is not fetched below belongs to no key: an input method sent it }
    if M.message = WM_CHAR then PushKey(0, 0);
    TranslateMessage(M);
    DispatchMessageW(M);
    { the character belonging to this key press is already queued: fetch it now
      so key and text stay adjacent }
    if ((M.message = WM_KEYDOWN) or (M.message = WM_SYSKEYDOWN)) and
       PeekMessageW(M, 0, WM_CHAR, WM_CHAR, PM_REMOVE) then DispatchMessageW(M);
  end;
end;

procedure TWin32Window.SetTitle(const S: AnsiString);
begin
  SetWindowTextW(Wnd, PWideChar(UTF8Decode(S)));
end;

procedure TWin32Window.SetChrome(Bg, Fg: TColor; Dark: Boolean);
type
  TAttr = function(W: HWND; A: DWORD; P: Pointer; N: DWORD): HRESULT; stdcall;
var
  F: Pointer;
  V: LongWord;
  function Ref(C: TColor): LongWord;
  begin
    Result := ((C and 255) shl 16) or (C and $FF00) or ((C shr 16) and 255);
  end;
begin
  F := Dyn('dwmapi.dll', 'DwmSetWindowAttribute');
  if F = nil then Exit;
  V := Ord(Dark); TAttr(F)(Wnd, 20, @V, 4);
  V := Ref(Bg);   TAttr(F)(Wnd, 35, @V, 4);     { Windows 11: caption colour }
  V := Ref(Fg);   TAttr(F)(Wnd, 36, @V, 4);
end;

procedure TWin32Window.SetIcon(OnBlack, OnWhite: TCanvas);
var
  Px: array of LongWord;
  M: array of Byte;
  I: Integer;
  II: TIconInfo;
  Ic: HICON;
begin
  SetLength(Px, Length(OnBlack.Pix));
  SetLength(M, Length(OnBlack.Pix));
  for I := 0 to High(Px) do Px[I] := IconPixel(OnBlack.Pix[I], OnWhite.Pix[I]);
  II.fIcon := True; II.xHotspot := 0; II.yHotspot := 0;
  II.hbmColor := CreateBitmap(OnBlack.W, OnBlack.H, 1, 32, @Px[0]);
  II.hbmMask := CreateBitmap(OnBlack.W, OnBlack.H, 1, 1, @M[0]);
  Ic := CreateIconIndirect(@II);
  SendMessageW(Wnd, WM_SETICON, 0, LPARAM(Ic));
  SendMessageW(Wnd, WM_SETICON, 1, LPARAM(Ic));
  DeleteObject(II.hbmColor); DeleteObject(II.hbmMask);
end;

procedure TWin32Window.SetClip(const S: AnsiString);
var
  U: UnicodeString;
  G: HGLOBAL;
begin
  U := UTF8Decode(S);
  if not OpenClipboard(Wnd) then Exit;
  EmptyClipboard;
  G := GlobalAlloc(GMEM_MOVEABLE, (Length(U) + 1) * 2);
  Move(PWideChar(U)^, GlobalLock(G)^, (Length(U) + 1) * 2);
  GlobalUnlock(G);
  SetClipboardData(CF_UNICODETEXT, G);
  CloseClipboard;
end;

function TWin32Window.GetClip: AnsiString;
var
  G: HGLOBAL;
  P: PWideChar;
begin
  Result := '';
  if not OpenClipboard(Wnd) then Exit;
  G := GetClipboardData(CF_UNICODETEXT);
  if G <> 0 then
  begin
    P := GlobalLock(G);
    if P <> nil then Result := UTF8Encode(UnicodeString(P));
    GlobalUnlock(G);
  end;
  CloseClipboard;
end;

function CreateNativeWindow: TWindow;
begin
  Result := TWin32Window.Create;
end;

{$ELSE}
{$IFDEF DARWIN}
{$I dngcocoa.inc}
{$ELSE}
{$I dngx11.inc}
{$ENDIF}
{$ENDIF}

end.
