{ macOS backend: AppKit through the Objective-C runtime, no Objective-C source
  and no CocoaAll unit. Included by dngwin.pas on Darwin.

  The frameworks are loaded when the window opens rather than linked, so the
  binary needs nothing but libSystem. It can then be linked on any OS without
  Apple's SDK, and dn starts in a terminal without loading AppKit.

  The window's layer shows a CGImage of the canvas. Events are taken straight
  from the NSApplication queue, so no classes have to be subclassed. }

type
  id = Pointer;
  CGFloat = Double;
  TNSPoint = record X, Y: CGFloat end;
  TNSRect = record X, Y, W, H: CGFloat end;

var
  { called through a cast to the exact signature of each method }
  objc_msgSend: Pointer;
{$IFDEF CPUX86_64}
  objc_msgSend_stret: Pointer;
{$ENDIF}
  objc_getClass: function(Name: PChar): id; cdecl;
  sel_registerName: function(Name: PChar): Pointer; cdecl;
  objc_autoreleasePoolPush: function: Pointer; cdecl;
  objc_autoreleasePoolPop: procedure(P: Pointer); cdecl;
  CGColorSpaceCreateDeviceRGB: function: Pointer; cdecl;
  CGBitmapContextCreate: function(Data: Pointer; W, H, Bpc, Stride: SizeUInt; Space: Pointer;
    Info: LongWord): Pointer; cdecl;
  CGBitmapContextCreateImage: function(C: Pointer): Pointer; cdecl;
  CGContextRelease: procedure(C: Pointer); cdecl;
  CGImageRelease: procedure(I: Pointer); cdecl;

{ '' when everything is there, otherwise what is missing }
function LoadCocoa: AnsiString;
const
  FW = '/System/Library/Frameworks/';
  Libs: array[0..3] of PChar = ('/usr/lib/libobjc.A.dylib', FW + 'AppKit.framework/AppKit',
    FW + 'QuartzCore.framework/QuartzCore', FW + 'CoreGraphics.framework/CoreGraphics');
var
  H: array[0..3] of Pointer;
  I: Integer;
  Missing: AnsiString;

  function Sym(Lib: Integer; Name: PChar): Pointer;
  begin
    Result := dlsym(H[Lib], Name);
    if (Result = nil) and (Missing = '') then Missing := Name;
  end;

begin
  Missing := '';
  for I := 0 to High(Libs) do
  begin
    { the files themselves live in dyld's shared cache, so only dlopen can tell }
    H[I] := dlopen(Libs[I], RTLD_LAZY or RTLD_GLOBAL);
    if H[I] = nil then Exit(Libs[I]);
  end;
  objc_msgSend := Sym(0, 'objc_msgSend');
{$IFDEF CPUX86_64}
  objc_msgSend_stret := Sym(0, 'objc_msgSend_stret');
{$ENDIF}
  Pointer(objc_getClass) := Sym(0, 'objc_getClass');
  Pointer(sel_registerName) := Sym(0, 'sel_registerName');
  Pointer(objc_autoreleasePoolPush) := Sym(0, 'objc_autoreleasePoolPush');
  Pointer(objc_autoreleasePoolPop) := Sym(0, 'objc_autoreleasePoolPop');
  Pointer(CGColorSpaceCreateDeviceRGB) := Sym(3, 'CGColorSpaceCreateDeviceRGB');
  Pointer(CGBitmapContextCreate) := Sym(3, 'CGBitmapContextCreate');
  Pointer(CGBitmapContextCreateImage) := Sym(3, 'CGBitmapContextCreateImage');
  Pointer(CGContextRelease) := Sym(3, 'CGContextRelease');
  Pointer(CGImageRelease) := Sym(3, 'CGImageRelease');
  Result := Missing;
end;

type
  TM0 = function(O: id; S: Pointer): id; cdecl;
  TM1 = function(O: id; S: Pointer; A: Pointer): id; cdecl;
  TM2 = function(O: id; S: Pointer; A, B: Pointer): id; cdecl;
  TMI = function(O: id; S: Pointer; A: PtrInt): id; cdecl;
  TMD = function(O: id; S: Pointer): Double; cdecl;
  TM1D = function(O: id; S: Pointer; A: Double): id; cdecl;
  TMP = function(O: id; S: Pointer): TNSPoint; cdecl;
  TMR = function(O: id; S: Pointer): TNSRect; cdecl;
  TMSize = procedure(O: id; S: Pointer; Sz: TNSPoint); cdecl;
  TMInit = function(O: id; S: Pointer; R: TNSRect; Style, Backing: PtrUInt; Defer: Boolean): id; cdecl;
  TMNext = function(O: id; S: Pointer; Mask: QWord; Date, Mode: id; Deq: Boolean): id; cdecl;
  TMImg = function(O: id; S: Pointer; Img: Pointer; Sz: TNSPoint): id; cdecl;
  TMCol = function(O: id; S: Pointer; R, G, B, A: Double): id; cdecl;

function Sel(const N: AnsiString): Pointer; begin Result := sel_registerName(PChar(N)) end;
function Cls(const N: AnsiString): id; begin Result := objc_getClass(PChar(N)) end;
function M0(O: id; const S: AnsiString): id; begin Result := TM0(objc_msgSend)(O, Sel(S)) end;
function M1(O: id; const S: AnsiString; A: Pointer): id; begin Result := TM1(objc_msgSend)(O, Sel(S), A) end;
function MI(O: id; const S: AnsiString; A: PtrInt): id; begin Result := TMI(objc_msgSend)(O, Sel(S), A) end;
function MD(O: id; const S: AnsiString): Double; begin Result := TMD(objc_msgSend)(O, Sel(S)) end;
function MP(O: id; const S: AnsiString): TNSPoint; begin Result := TMP(objc_msgSend)(O, Sel(S)) end;
function MR(O: id; const S: AnsiString): TNSRect;
begin
{$IFDEF CPUX86_64}
  Result := TMR(objc_msgSend_stret)(O, Sel(S));
{$ELSE}
  Result := TMR(objc_msgSend)(O, Sel(S));
{$ENDIF}
end;

function NSStr(const S: AnsiString): id;
begin
  Result := M1(Cls('NSString'), 'stringWithUTF8String:', PChar(S));
end;

function PasStr(O: id): AnsiString;
begin
  if O = nil then Result := '' else Result := AnsiString(PChar(M0(O, 'UTF8String')));
end;

type
  TCocoaWindow = class(TWindow)
  private
    App, Win, View, Layer, Mode: id;
    Shown: Boolean;
    LastMods: Byte;
    procedure Metrics(Notify: Boolean);
    procedure Handle(E: id);
    function  ModsOf(E: id): Byte;
    function  IconImage(OnBlack, OnWhite: TCanvas): id;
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
  end;

procedure TCocoaWindow.Metrics(Notify: Boolean);
var
  R: TNSRect;
  S: Double;
  NW, NH: Integer;
begin
  R := MR(View, 'bounds');
  S := MD(Win, 'backingScaleFactor');
  if S < 1 then S := 1;
  NW := Round(R.W * S); NH := Round(R.H * S);
  if NW < 1 then NW := 1;
  if NH < 1 then NH := 1;
  if (NW = W) and (NH = H) and (S = Scale) then Exit;
  W := NW; H := NH; Scale := S;
  TM1D(objc_msgSend)(Layer, Sel('setContentsScale:'), S);
  if Notify then PushKind(evSize);
end;

function TCocoaWindow.Open(const Title: AnsiString; AW, AH: Integer): Boolean;
var
  R: TNSRect;
  Sz: TNSPoint;
  Pool: Pointer;
begin
  Error := LoadCocoa;
  if Error <> '' then
  begin
    Error := 'cannot load ' + Error;
    Exit(False);
  end;
  { Free Pascal traps floating point errors; AppKit computes with infinities and
    NaN as a matter of course and would be killed for it }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
  Pool := objc_autoreleasePoolPush();
  App := M0(Cls('NSApplication'), 'sharedApplication');
  MI(App, 'setActivationPolicy:', 0);
  M0(App, 'finishLaunching');
  R.X := 0; R.Y := 0; R.W := AW; R.H := AH;
  Win := TMInit(objc_msgSend)(M0(Cls('NSWindow'), 'alloc'),
    Sel('initWithContentRect:styleMask:backing:defer:'), R, 15, 2, False);
  Result := Win <> nil;
  if Result then
  begin
    MI(Win, 'setReleasedWhenClosed:', 0);
    MI(Win, 'setAcceptsMouseMovedEvents:', 1);
    Sz.X := 640; Sz.Y := 420;
    TMSize(objc_msgSend)(Win, Sel('setContentMinSize:'), Sz);
    View := M0(Win, 'contentView');
    MI(View, 'setWantsLayer:', 1);
    Layer := M0(View, 'layer');
    Mode := M0(NSStr('kCFRunLoopDefaultMode'), 'retain');
    SetTitle(Title);
    M0(Win, 'center');
    Metrics(False);
  end
  else Error := 'cannot create a window';
  objc_autoreleasePoolPop(Pool);
end;

procedure TCocoaWindow.Present(C: TCanvas);
var
  Ctx, Img, Pool, Space_: Pointer;
begin
  Pool := objc_autoreleasePoolPush();
  Space_ := CGColorSpaceCreateDeviceRGB();
  { kCGImageAlphaNoneSkipFirst or kCGBitmapByteOrder32Little }
  Ctx := CGBitmapContextCreate(@C.Pix[0], C.FW, C.FH, 8, C.FW * 4, Space_, 6 or (2 shl 12));
  if Ctx <> nil then
  begin
    Img := CGBitmapContextCreateImage(Ctx);
    M0(Cls('CATransaction'), 'begin');
    MI(Cls('CATransaction'), 'setDisableActions:', 1);
    M1(Layer, 'setContents:', Img);
    M0(Cls('CATransaction'), 'commit');
    CGImageRelease(Img);
    CGContextRelease(Ctx);
  end;
  M0(Space_, 'release');
  if not Shown then
  begin
    Shown := True;
    M1(Win, 'makeKeyAndOrderFront:', nil);
    MI(App, 'activateIgnoringOtherApps:', 1);
  end;
  objc_autoreleasePoolPop(Pool);
end;

function TCocoaWindow.ModsOf(E: id): Byte;
var
  F: PtrUInt;
begin
  F := PtrUInt(M0(E, 'modifierFlags'));
  Result := 0;
  if F and (1 shl 17) <> 0 then Result := Result or kmShift;
  { Command plays the role Ctrl has elsewhere; Ctrl itself works too }
  if F and ((1 shl 18) or (1 shl 20)) <> 0 then Result := Result or kmCtrl;
  if F and (1 shl 19) <> 0 then Result := Result or kmAlt;
end;

function MacKey(C: Integer): Word;
const
  T: array[0..50] of Char = 'ASDFHGZXCV'#0'BQWERYT123465=97-80]OU[IP'#13'LJ''K;\,/NM.'#9' `';
begin
  case C of
    0..50: Result := Ord(T[C]);
    51: Result := kkBack;  53: Result := kkEsc;   76: Result := kkEnter;
    67: Result := kkStar;  69: Result := kkPlus;  78: Result := kkMinus;
    122: Result := kkF1;  120: Result := kkF2;  99: Result := kkF3;  118: Result := kkF4;
    96: Result := kkF5;   97: Result := kkF6;   98: Result := kkF7;  100: Result := kkF8;
    101: Result := kkF9;  109: Result := kkF10; 103: Result := kkF11; 111: Result := kkF12;
    114: Result := kkIns; 115: Result := kkHome; 116: Result := kkPgUp; 117: Result := kkDel;
    119: Result := kkEnd; 121: Result := kkPgDn; 123: Result := kkLeft; 124: Result := kkRight;
    125: Result := kkDown; 126: Result := kkUp;
    82..89: Result := 48 + C - 82; 91..92: Result := 56 + C - 91;
  else Result := 0;
  end;
end;

procedure TCocoaWindow.Handle(E: id);
var
  T: PtrInt;
  P: TNSPoint;
  X, Y: Integer;
  M: Byte;
  K: Word;
  S: AnsiString;
  Ev: TEvent;
  D: Double;
begin
  T := PtrInt(M0(E, 'type'));
  M := ModsOf(E);
  case T of
    1, 2, 3, 4, 5, 6, 7, 22:
      begin
        P := MP(E, 'locationInWindow');
        X := Round(P.X * Scale); Y := H - Round(P.Y * Scale);
        if (Y >= 0) and (M0(E, 'window') = Win) then
          case T of
            1: PushMouse(evDown, X, Y, 1, 0, M);
            3: PushMouse(evDown, X, Y, 2, 0, M);
            2, 4: PushMouse(evUp, X, Y, 1, 0, M);
            5: PushMouse(evMove, X, Y, 0, 0, M);
            6, 7: PushMouse(evMove, X, Y, 1, 0, M);
            22:
              begin
                D := MD(E, 'scrollingDeltaY');
                if PtrUInt(M0(E, 'hasPreciseScrollingDeltas')) and 255 <> 0 then D := D / 8;
                if D > 0 then X := Trunc(D + 0.99) else X := -Trunc(0.99 - D);
                if D <> 0 then PushMouse(evWheel, Round(P.X * Scale), Y, 0, X, M);
              end;
          end;
      end;
    10: { key down: consumed here, so AppKit never beeps }
      begin
        K := MacKey(PtrInt(M0(E, 'keyCode')) and $FFFF);
        { follow the layout (QWERTZ, Dvorak) whenever the key types a Latin letter }
        S := PasStr(M0(E, 'charactersIgnoringModifiers'));
        if (Length(S) = 1) and (UpCase(S[1]) in ['A'..'Z', '0'..'9']) and (K < 256) then
          K := Ord(UpCase(S[1]));
        if (K = Ord('Q')) and (PtrUInt(M0(E, 'modifierFlags')) and (1 shl 20) <> 0) then
        begin PushKind(evClose); Exit end;
        if K <> 0 then PushKey(K, M);
        if (K < 256) and (M and kmCtrl = 0) then
        begin
          { Option composes characters on macOS; report plain text only }
          if M and kmAlt = 0 then PushText(PasStr(M0(E, 'characters')), M);
        end;
        Exit;
      end;
    11: Exit;
    12:
      if M <> LastMods then
      begin
        LastMods := M;
        Ev := Default(TEvent); Ev.Kind := evMods; Ev.Mods := M; Push(Ev);
      end;
  end;
  M1(App, 'sendEvent:', E);
end;

procedure TCocoaWindow.Pump(TimeoutMs: Integer);
var
  E, Date: id;
  Pool: Pointer;
begin
  Pool := objc_autoreleasePoolPush();
  if TimeoutMs < 0 then Date := M0(Cls('NSDate'), 'distantFuture')
  else Date := TM1D(objc_msgSend)(Cls('NSDate'), Sel('dateWithTimeIntervalSinceNow:'), TimeoutMs / 1000);
  repeat
    E := TMNext(objc_msgSend)(App, Sel('nextEventMatchingMask:untilDate:inMode:dequeue:'),
                               High(QWord), Date, Mode, True);
    if E = nil then Break;
    Handle(E);
    Date := M0(Cls('NSDate'), 'distantPast');
  until QN > 200;
  Metrics(True);
  if Shown and (PtrUInt(M0(Win, 'isVisible')) and 255 = 0) and
     (PtrUInt(M0(Win, 'isMiniaturized')) and 255 = 0) and
     (PtrUInt(M0(App, 'isHidden')) and 255 = 0) then PushKind(evClose);
  objc_autoreleasePoolPop(Pool);
end;

procedure TCocoaWindow.SetTitle(const S: AnsiString);
begin
  M1(Win, 'setTitle:', NSStr(S));
end;

procedure TCocoaWindow.SetChrome(Bg, Fg: TColor; Dark: Boolean);
const
  Nm: array[Boolean] of AnsiString = ('NSAppearanceNameAqua', 'NSAppearanceNameDarkAqua');
begin
  M1(Win, 'setAppearance:', M1(Cls('NSAppearance'), 'appearanceNamed:', NSStr(Nm[Dark])));
  MI(Win, 'setTitlebarAppearsTransparent:', 1);
  M1(Win, 'setBackgroundColor:', TMCol(objc_msgSend)(Cls('NSColor'),
    Sel('colorWithSRGBRed:green:blue:alpha:'), ((Bg shr 16) and 255) / 255,
    ((Bg shr 8) and 255) / 255, (Bg and 255) / 255, 1));
end;

function TCocoaWindow.IconImage(OnBlack, OnWhite: TCanvas): id;
var
  Px: array of LongWord;
  I: Integer;
  Ctx, Img: Pointer;
  Sz: TNSPoint;
begin
  Result := nil;
  SetLength(Px, Length(OnBlack.Pix));
  { drawn over black, the colours already are premultiplied }
  for I := 0 to High(Px) do
    Px[I] := (IconPixel(OnBlack.Pix[I], OnWhite.Pix[I]) and $FF000000) or (OnBlack.Pix[I] and $FFFFFF);
  Ctx := CGBitmapContextCreate(@Px[0], OnBlack.W, OnBlack.H, 8, OnBlack.W * 4,
                               CGColorSpaceCreateDeviceRGB(), 2 or (2 shl 12));
  if Ctx = nil then Exit;
  Img := CGBitmapContextCreateImage(Ctx);
  Sz.X := OnBlack.W; Sz.Y := OnBlack.H;
  Result := TMImg(objc_msgSend)(M0(Cls('NSImage'), 'alloc'), Sel('initWithCGImage:size:'), Img, Sz);
  CGImageRelease(Img);
  CGContextRelease(Ctx);
end;

procedure TCocoaWindow.SetIcon(OnBlack, OnWhite: TCanvas);
var
  I: id;
begin
  I := IconImage(OnBlack, OnWhite);
  if I <> nil then M1(App, 'setApplicationIconImage:', I);
end;

procedure TCocoaWindow.SetClip(const S: AnsiString);
var
  B: id;
begin
  B := M0(Cls('NSPasteboard'), 'generalPasteboard');
  M0(B, 'clearContents');
  TM2(objc_msgSend)(B, Sel('setString:forType:'), NSStr(S), NSStr('public.utf8-plain-text'));
end;

function TCocoaWindow.GetClip: AnsiString;
begin
  Result := PasStr(M1(M0(Cls('NSPasteboard'), 'generalPasteboard'), 'stringForType:',
                      NSStr('public.utf8-plain-text')));
end;

function CreateNativeWindow: TWindow;
begin
  Result := TCocoaWindow.Create;
end;
