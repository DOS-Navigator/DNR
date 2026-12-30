{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - a terminal in the terminal interface
//
//  Alt-J leads there and back. The program runs in a pseudo terminal, and
//  TTerm of dngterm.pas knows what is on its screen; this shows it and hands
//  keys and the mouse on. The window of dn has the same terminal and the same
//  keys in dngshell.inc, so whatever changes here should change there too.
//
//  Almost every key belongs to the program. dn keeps Alt-J, Alt-0, Alt-Z,
//  Alt-Tab, Ctrl-Tab, Ctrl-F4 and Ctrl-F5, which are for windows, and Shift
//  with Page Up and Page Down, which show what has scrolled away.
//
/////////////////////////////////////////////////////////////////////////}
unit TermView;
{$MODE OBJFPC}{$H+}

interface

{ Alt-J: to the terminal, or from there to the panels. Another: one more }
procedure CM_Terminal(Another: Boolean);

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, Math, dngfs, dngwin, dngtool, dngpdf, dngterm, Objects, Advance, DnHelp, Drivers, Views, Dialogs, DnApp, DnMessages, Commands,
  DblWnd, FlPanelX, FlPanel, Drives, DnPlat, DnUtil, TagMeta, ToolWin, MailView;

type
  PTermView = ^TTermView;
  TTermView = object(TView)
    Tm: TTerm;
    Pt: TPty;
    Bar: PScrollBar;
    BarBusy: Boolean;
    Dir: AnsiString;                     { where it began }
    Over: Boolean;                       { the program has ended, and what it said is still there }
    Born: QWord;
    Back: Integer;                       { lines that are looked back }
    Pick: Boolean;                       { text is chosen, from X0, Y0 to X1, Y1; lines count from the first there ever was }
    X0, X1: Integer;
    Y0, Y1: Int64;
    constructor Init(var R: TRect; ABar: PScrollBar);
    destructor Done; virtual;
    procedure Draw; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    function  Begin_: Boolean;
    procedure Key(var Event: TEvent);
    procedure Press(var Event: TEvent);
    procedure Wheel(Up: Boolean);
    procedure Look(N: Integer);
    procedure Send(const B: RawByteString);
    function  Picked(X: Integer; Y: Int64): Boolean;
    procedure Copy_;
    procedure Paste;
    procedure Title;
    function  Topmost: Int64;
  end;

  PTermDlg = ^TTermDlg;
  TTermDlg = object(TToolWin)
    View: PTermView;
    procedure Make; virtual;
    procedure Poll; virtual;
    function  MayGo(Quit: Boolean): Boolean; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

{ ---- the window ---- }

procedure TTermDlg.Make;
var
  R: TRect;
  B: PScrollBar;
begin
  R.Assign(Size.X - 1, 1, Size.X, Size.Y - 1);
  B := New(PScrollBar, Init(R));
  B^.GrowMode := gfGrowLoX or gfGrowHiX or gfGrowHiY;
  Insert(B);
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PTermView, Init(R, B));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TTermDlg.Poll;
begin
  View^.Poll;
end;

function TTermDlg.MayGo(Quit: Boolean): Boolean;
var
  S: ShortString;
begin
  Result := True;
  with View^ do
  begin
    if (Pt = nil) or Over or not Pt.Working then Exit;
    if Pt.Other <> '' then S := Pt.Other + Tr(' is still running. End it?', ' ещё работает. Завершить?')
    else S := Tr('What runs in this terminal has not finished. End it?', 'Программа в этом терминале ещё работает. Завершить?');
  end;
  Select;
  Result := Confirm(S, mfYesButton + mfNoButton) = cmYes;
end;

{ The programs in it may have changed files }
procedure TTermDlg.Bye;
begin
  GlobalMessage(evCommand, cmPanelReread, nil);
end;

function TTermDlg.Doc: AnsiString;
begin
  Result := '';
  if (View^.Tm = nil) or View^.Over then Exit;
  Result := View^.Tm.Folder;
  if (Result = '') or not DirExists_(Result) then Result := View^.Dir;
end;

procedure TTermDlg.Again(const ADoc: AnsiString; APlace: LongInt);
begin
  View^.Dir := ADoc;
  if not DirExists_(ADoc) or not View^.Begin_ then Missing := True;
end;

{ ---- the program ---- }

constructor TTermView.Init(var R: TRect; ABar: PScrollBar);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  EventMask := EventMask or evBroadcast;
  HelpCtx := hcTerminal;
  Tm := nil; Pt := nil; Bar := ABar; BarBusy := False;
  Dir := ''; Over := False; Born := 0; Back := 0;
  Pick := False;
end;

destructor TTermView.Done;
begin
  FreeAndNil(Pt); FreeAndNil(Tm);
  Dir := '';
  inherited Done;
end;

{ The shell from the settings of dn, or '' }
function Wanted: AnsiString;
var
  Raw: RawByteString;
  L: AnsiString;
  P: Integer;
begin
  Result := '';
  L := JoinPath(ParentOf(ExePath), 'dn-gui.ini');
  if not Exists(L) then L := JoinPath(ConfigDir, 'gui.ini');
  if not LoadBytes(L, 1024 * 1024, Raw) then Exit;
  P := 1;
  while P <= Length(Raw) do
  begin
    L := Trim(NextLine(Raw, P));
    if Copy(L, 1, 6) = 'shell=' then Result := Copy(L, 7, MaxInt);
  end;
end;

function TTermView.Begin_: Boolean;
begin
  FreeAndNil(Pt); FreeAndNil(Tm);
  Tm := TTerm.Create(Max(Size.X, 10), Max(Size.Y, 3));
  Pt := TPty.Create;
  Back := 0; Over := False; Pick := False;
  Born := NowMs;
  Result := Pt.Start(ShellArgs(Wanted), Dir, Tm.Cols, Tm.Rows);
  if Result then Title;
end;

procedure TTermView.Title;
var
  S: AnsiString;
begin
  S := Tm.Title;
  if S = '' then S := Tr('Terminal', 'Терминал') + ' ' + ShellName(ShellArgs(Wanted));
  if Tm.Folder <> '' then if Pos(NameOf(Tm.Folder), S) = 0 then S := S + ' - ' + Tm.Folder;
  if Over then S := S + ' - ' + Tr('ended', 'завершён');
  PTermDlg(Owner)^.Named(Copy(S, 1, 200));
end;

procedure TTermView.Poll;
var
  B: RawByteString;
  Was: Int64;
  N: Integer;
  New_: Boolean;
begin
  if Tm = nil then Exit;
  Was := Tm.BackCount + Tm.Gone;
  New_ := False;
  for N := 1 to 8 do
  begin
    B := Pt.Read_;
    if B = '' then Break;
    Tm.Feed(B);
    if Tm.Reply <> '' then begin Pt.Write_(Tm.Reply); Tm.Reply := '' end;
    New_ := True;
  end;
  { what is looked at stays where it is }
  if Back > 0 then Back := Min(Back + Tm.BackCount + Tm.Gone - Was, Tm.BackCount);
  if not Pt.Running and not Over then
  begin
    { a shell that was left goes away; one that could not start says why }
    if (Pt.ExitCode = 0) or (NowMs - Born > 3000) then begin PTermDlg(Owner)^.EndModal(cmCancel); Exit end;
    Over := True;
    New_ := True;
  end;
  if New_ then begin Title; DrawView end;
end;

{ ---- drawing ---- }

{ The number that the first line of the screen has, of all there ever were }
function TTermView.Topmost: Int64;
begin
  Result := Tm.Gone + Tm.BackCount;
end;

{ The sixteen colours of a PC are in another order. Rgb: PlatNoColour when it is one of them }
procedure Ink(V: LongWord; Usual: Byte; out Dos: Byte; out Rgb: LongWord);
const
  Order: array[0..7] of Byte = (0, 4, 2, 6, 1, 5, 3, 7);
begin
  Rgb := PlatNoColour; Dos := Usual;
  if V = 0 then Exit;
  if V <= 8 then Dos := Order[V - 1]
  else if V <= 16 then Dos := Order[V - 9] + 8
  else if V <= 256 then Rgb := TermColour(V - 1)
  else Rgb := V and $FFFFFF;
end;

procedure TTermView.Draw;
var
  B: TDrawBuffer;
  X, Y, W: Integer;
  L: PTermRow;
  Z: TTermCell;
  Fg, Bg, Style, D: Byte;
  FgC, BgC, V: LongWord;
  Wide: Boolean;
  N: Word;
  C: Char;
  S: ShortString;
begin
  if Tm = nil then begin inherited Draw; Exit end;
  if (Size.X > 0) and (Size.Y > 0) and ((Size.X <> Tm.Cols) or (Size.Y <> Tm.Rows)) then
  begin
    Tm.Resize(Max(Size.X, 10), Max(Size.Y, 3));
    Pt.Resize(Tm.Cols, Tm.Rows);
    Back := Min(Back, Tm.BackCount);
  end;
  for Y := 0 to Size.Y - 1 do
  begin
    MoveChar(B, ' ', $07, Size.X);
    if (Y - Back >= -Tm.BackCount) and (Y < Tm.Rows) then
    begin
      L := Tm.Row(Y - Back);
      W := Min(Min(Size.X, Length(L^.C)), Tm.Cols);
      X := 0;
      while X < W do
      begin
        Z := L^.C[X];
        Wide := (X + 1 < W) and (L^.C[X + 1].At and taTail <> 0);
        if Z.At and taTail <> 0 then begin Inc(X); Continue end;
        V := Z.Fg;
        { bold has always been bright as well }
        if (Z.At and taBold <> 0) and (V <= 8) then if V = 0 then V := 16 else Inc(V, 8);
        Ink(V, 7, Fg, FgC); Ink(Z.Bg, 0, Bg, BgC);
        if Z.At and taInverse <> 0 then
        begin
          D := Fg; Fg := Bg; Bg := D;
          V := FgC; FgC := BgC; BgC := V;
        end;
        if Z.At and taHidden <> 0 then begin Fg := Bg; FgC := BgC end;
        Style := 0;
        if Z.At and taDim <> 0 then Style := Style or platDim;
        if Z.At and taItalic <> 0 then Style := Style or platItalic;
        if Z.At and taUnder <> 0 then Style := Style or platUnder;
        if Z.At and taStrike <> 0 then Style := Style or platStrike;
        if Picked(X, Topmost + Y - Back) then begin Fg := 0; Bg := 3; FgC := PlatNoColour; BgC := PlatNoColour; Style := 0 end;
        if Z.Ch < 32 then Z.Ch := 32;
        C := PlatToPage(Z.Ch);
        D := Fg or Bg shl 4;
        if (C <> #0) and not Wide and (Z.Mark = 0) and (Style = 0) and (FgC = PlatNoColour) and (BgC = PlatNoColour) then
          B[X] := LongWord(D) shl 8 or Ord(C)
        else begin
          if C = #0 then C := '?';
          S := CpText(Z.Ch);
          if Z.Mark <> 0 then S := S + MarkText(Z);
          N := PlatLook(S, FgC, BgC, Style, Wide);
          B[X] := LongWord(N) shl 16 or LongWord(D) shl 8 or Ord(C);
          if Wide then if N = 0 then B[X + 1] := LongWord(D) shl 8 or 32 else B[X + 1] := LongWord(N + 1) shl 16 or LongWord(D) shl 8 or 32;
        end;
        if Wide then Inc(X, 2) else Inc(X);
      end;
    end;
    if Over and (Y = Size.Y - 1) then
    begin
      MoveChar(B, ' ', $1F, Size.X);
      Put(B, 1, Size.X - 2, Tr('Ended with code ', 'Код завершения: ') + IntToStr(Pt.ExitCode) +
          Tr('. Enter starts it again, Esc closes', '. Enter - запустить снова, Esc - закрыть'), $1F);
    end;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  if Tm.CursorOn and not Over and (Tm.CY + Back < Size.Y) then
  begin
    SetCursor(Tm.CX, Tm.CY + Back);
    if Tm.CursorShape = 0 then BlockCursor else NormalCursor;
    ShowCursor;
  end
  else HideCursor;
  BarBusy := True;
  Bar^.SetParams(Tm.BackCount - Back, 0, Tm.BackCount, Max(Size.Y - 1, 1), 1);
  BarBusy := False;
end;

{ ---- choosing text ---- }

function TTermView.Picked(X: Integer; Y: Int64): Boolean;
begin
  if not Pick then Exit(False);
  if (Y1 < Y0) or (Y1 = Y0) and (X1 < X0) then
    Result := (Y >= Y1) and (Y <= Y0) and ((Y > Y1) or (X >= X1)) and ((Y < Y0) or (X < X0))
  else Result := (Y >= Y0) and (Y <= Y1) and ((Y > Y0) or (X >= X0)) and ((Y < Y1) or (X < X1));
end;

procedure TTermView.Copy_;
var
  AX, BX: Integer;
  A, B, First: Int64;
begin
  if not Pick then Exit;
  if (Y1 < Y0) or (Y1 = Y0) and (X1 < X0) then begin AX := X1; A := Y1; BX := X0; B := Y0 end
  else begin AX := X0; A := Y0; BX := X1; B := Y1 end;
  First := Topmost;
  if A < Tm.Gone then begin A := Tm.Gone; AX := 0 end;
  if B >= Tm.Gone then PlatClipboardSet(Tm.Text(AX, A - First, BX, B - First));
  Pick := False;
  DrawView;
end;

procedure TTermView.Paste;
var
  S: AnsiString;
begin
  S := PlatClipboardGet;
  if S <> '' then Send(Tm.PasteBytes(S));
end;

{ ---- keys and the mouse ---- }

{ Looking back ends with whatever is meant for the program }
procedure TTermView.Send(const B: RawByteString);
begin
  if (Back > 0) or Pick then begin Back := 0; Pick := False; DrawView end;
  Pt.Write_(B);
end;

{ Shows what has scrolled away: N lines further up }
procedure TTermView.Look(N: Integer);
begin
  Back := EnsureRange(Back + N, 0, Tm.BackCount);
  DrawView;
end;

procedure TTermView.Wheel(Up: Boolean);
var
  I: Integer;
  P: TPoint;
begin
  if (Tm.Mouse <> tmNone) and (Back = 0) and (PlatGetShiftState and 3 = 0) then
  begin
    MakeLocal(MouseWhere, P);
    P.X := EnsureRange(P.X, 0, Tm.Cols - 1); P.Y := EnsureRange(P.Y, 0, Tm.Rows - 1);
    if Up then Pt.Write_(Tm.MouseBytes(tpWheelUp, 0, P.X, P.Y, 0)) else Pt.Write_(Tm.MouseBytes(tpWheelDown, 0, P.X, P.Y, 0));
  end
  else if Tm.Alt then
    for I := 1 to 3 do if Up then Pt.Write_(Tm.KeyBytes(kkUp, 0)) else Pt.Write_(Tm.KeyBytes(kkDown, 0))
  else if Up then Look(3)
  else Look(-3);
end;

procedure TTermView.Key(var Event: TEvent);
const
  More: array[0..15] of record Code, K: Word; M: Byte end = (
    (Code: kbAltBack; K: kkBack; M: kmAlt), (Code: kbAltEnter; K: kkEnter; M: kmAlt), (Code: kbShiftDel; K: kkDel; M: kmShift),
    (Code: kbCtrlPgUp; K: kkPgUp; M: kmCtrl), (Code: kbCtrlPgDn; K: kkPgDn; M: kmCtrl), (Code: kbCtrlDel; K: kkDel; M: kmCtrl),
    (Code: $9800; K: kkUp; M: kmAlt), (Code: $A000; K: kkDown; M: kmAlt), (Code: kbAltHome; K: kkHome; M: kmAlt),
    (Code: kbAltEnd; K: kkEnd; M: kmAlt), (Code: kbAltPgUp; K: kkPgUp; M: kmAlt), (Code: kbAltPgDn; K: kkPgDn; M: kmAlt),
    (Code: kbAltIns; K: kkIns; M: kmAlt), (Code: kbAltDel; K: kkDel; M: kmAlt), (Code: kbF12; K: kkF12; M: 0),
    (Code: kbShiftF11; K: kkF11; M: kmShift));
var
  E: TEvent;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  C: Char;
  I: Integer;
  B: RawByteString;
begin
  E := Event;
  { those of the windows }
  case E.KeyCode of
    kbAltJ, kbAlt0, kbAltZ, kbAltTab, kbCtrlTab, kbCtrlF4, kbCtrlF5: Exit;
  end;
  ClearEvent(Event);
  if Over then
  begin
    case E.KeyCode of
      kbEsc, kbF10: PTermDlg(Owner)^.EndModal(cmCancel);
      kbEnter: begin if not Begin_ then Over := True; DrawView end;
    end;
    Exit;
  end;
  if PlatLetter = PlatWheel then
    if (E.KeyCode = kbUp) or (E.KeyCode = kbDown) then begin Wheel(E.KeyCode = kbUp); Exit end;
  K := 0; M := 0; Ch := '';
  for I := 0 to High(More) do if More[I].Code = E.KeyCode then begin K := More[I].K; M := More[I].M end;
  if K = 0 then
  begin
    C := GetAltChar(E.KeyCode);
    if C > ' ' then
    begin
      if PlatKeyShift and 3 = 0 then C := LowerCase(C);
      Send(#27 + C);
      Exit;
    end;
    C := PlatCtrlAlt(E.KeyCode);
    if C in ['A'..'Z'] then begin Send(#27 + Chr(Ord(C) - 64)); Exit end;
    if E.KeyCode = kbShiftIns then begin Paste; Exit end;
    K := KeyOf(E, M, Ch);
  end;
  if (M = kmShift) and not Tm.Alt then
    case K of
      kkPgUp: begin Look(Tm.Rows - 1); Exit end;
      kkPgDn: begin Look(1 - Tm.Rows); Exit end;
      kkHome: begin Look(Tm.BackCount); Exit end;
      kkEnd: begin Look(-Tm.BackCount); Exit end;
    end;
  if (E.KeyCode = kbCtrlIns) or Pick and (M = kmCtrl) and (K = Ord('C')) then begin Copy_; Exit end;
{$IFNDEF UNIX}
  if (M = kmCtrl) and (K = Ord('V')) then begin Paste; Exit end;
{$ENDIF}
  if (K = kkEsc) and (Back > 0) then begin Look(-Back); Exit end;
  if (Ch <> '') and (M = 0) then B := Ch
  else if (K = 0) and (E.CharCode in [#28..#31]) then B := E.CharCode
  else B := Tm.KeyBytes(K, M);
  if B <> '' then Send(B);
end;

procedure TTermView.Press(var Event: TEvent);
var
  P, Q: TPoint;
  But, A, B: Integer;
  Own: Boolean;
begin
  MakeLocal(Event.Where, P);
  P.X := EnsureRange(P.X, 0, Tm.Cols - 1); P.Y := EnsureRange(P.Y, 0, Tm.Rows - 1);
  But := 1;
  if Event.Buttons and mbRightButton <> 0 then But := 3 else if Event.Buttons and mbLeftButton = 0 then But := 2;
  Own := (Tm.Mouse <> tmNone) and (Back = 0) and (PlatGetShiftState and 3 = 0);
  if Own then
  begin
    { a program like vim or htop has the mouse; Shift takes it back }
    Pick := False;
    Pt.Write_(Tm.MouseBytes(tpDown, But, P.X, P.Y, 0));
    while MouseEvent(Event, evMouseMove) do
    begin
      MakeLocal(Event.Where, Q);
      Q.X := EnsureRange(Q.X, 0, Tm.Cols - 1); Q.Y := EnsureRange(Q.Y, 0, Tm.Rows - 1);
      if (Q.X = P.X) and (Q.Y = P.Y) then Continue;
      P := Q;
      Pt.Write_(Tm.MouseBytes(tpMove, But, P.X, P.Y, 0));
    end;
    Pt.Write_(Tm.MouseBytes(tpUp, But, P.X, P.Y, 0));
    ClearEvent(Event);
    Exit;
  end;
  if But > 1 then
  begin
    ClearEvent(Event);
    if Pick then Copy_ else Paste;
    Exit;
  end;
  if Event.Double then
  begin
    Tm.WordAt(P.X, P.Y - Back, A, B);
    X0 := A; X1 := B; Y0 := Topmost + P.Y - Back; Y1 := Y0;
    Pick := X1 > X0;
    ClearEvent(Event);
    DrawView;
    Exit;
  end;
  Pick := False;
  X0 := P.X; Y0 := Topmost + P.Y - Back; X1 := X0; Y1 := Y0;
  DrawView;
  while MouseEvent(Event, evMouseMove or evMouseAuto) do
  begin
    MakeLocal(Event.Where, Q);
    { beyond the edge the text comes along }
    if (Q.Y < 0) and (Back < Tm.BackCount) then Inc(Back) else if (Q.Y >= Size.Y) and (Back > 0) then Dec(Back);
    Q.X := EnsureRange(Q.X, 0, Tm.Cols - 1); Q.Y := EnsureRange(Q.Y, 0, Tm.Rows - 1);
    X1 := Q.X; Y1 := Topmost + Q.Y - Back;
    { the cell under the mouse belongs to it }
    if (Y1 > Y0) or (Y1 = Y0) and (X1 >= X0) then Inc(X1);
    Pick := (X1 <> X0) or (Y1 <> Y0);
    DrawView;
  end;
  ClearEvent(Event);
end;

procedure TTermView.HandleEvent(var Event: TEvent);
begin
  inherited HandleEvent(Event);
  if Tm = nil then Exit;
  case Event.What of
    evKeyDown: Key(Event);
    evMouseDown: Press(Event);
    evCommand:
      case Event.Command of
        cmTermBack: begin ClearEvent(Event); Look(Tm.Rows - 1) end;
        cmTermPaste: begin ClearEvent(Event); Paste end;
      end;
    evBroadcast:
      if (Event.Command = cmScrollBarChanged) and (Event.InfoPtr = Bar) and not BarBusy then
      begin
        Back := Tm.BackCount - Bar^.Value;
        DrawView;
      end;
  end;
end;

{ ---- the command ---- }

procedure CM_Terminal(Another: Boolean);
var
  W: PTermDlg;
  D: PDoubleWindow;
  P: PFilePanelRoot;
  Dir: AnsiString;
  S: ShortString;
begin
  W := PTermDlg(ToolOf(TypeOf(TTermDlg)));
  D := PDoubleWindow(Message(Desktop, evBroadcast, cmLookForPanels, nil));
  if (W <> nil) and not Another then
  begin
    if W^.State and sfActive = 0 then begin W^.Select; Exit end;
    { back; what was done there may have changed files }
    if D = nil then Exit;
    D^.Select;
    GlobalMessage(evCommand, cmPanelReread, nil);
    Exit;
  end;
  U8On;
  Dir := HomeDir;
  if D <> nil then
  begin
    if D^.Current = PView(D^.RightView) then P := PFilePanelRoot(D^.RPanel) else P := PFilePanelRoot(D^.LPanel);
    if (P <> nil) and (P^.Drive <> nil) and (P^.Drive^.DriveType = dtDisk) then Dir := FullPath(FromPanel(P^.DirectoryName), '');
  end;
  U8Off;
  W := New(PTermDlg, Init);
  W^.Again(Dir, 0);
  if W^.Missing then
  begin
    S := Tr('No terminal: ', 'Нет терминала: ');
    if W^.View^.Pt <> nil then S := S + W^.View^.Pt.Err;
    Dispose(W, Done);
    Fail_(S);
    Exit;
  end;
  ShowTool(W, nil);
end;

const
  RTermDlg: TStreamRec = (
    ObjType: 3394;
    VmtLink: TypeOf(TTermDlg);
    Load:    @TTermDlg.Load;
    Store:   @TTermDlg.Store
  );

initialization
  RegisterType(RTermDlg);
end.
