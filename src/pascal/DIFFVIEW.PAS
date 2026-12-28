{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - two texts side by side, in the terminal
//  interface
//
//  Ctrl-F7 compares the files under the cursors of both panels, or two that
//  are marked. The rows and the work are in dngdiff.pas; the GUI uses it in
//  the same way and has the same keys, so whatever changes here should change
//  in dngdiffs.inc too.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit DiffView;
{$MODE OBJFPC}{$H+}

interface

uses
  { the views come last: both worlds have a TEvent and a TRect }
  dngwin, dngdiff, dngtext, Drivers, Objects, Views, ToolWin;

{ AFP: the panel it was opened from }
procedure CM_Compare(AFP: Pointer);
{ X belongs to the window from now on. Outside U8On }
procedure ShowDiff(X: TCompare; AFP: Pointer);

{ What GITVIEW.PAS needs too. Between U8On and U8Off: }
function  T8(const En, Ru: ShortString): AnsiString;
function  CellsOf(const S: AnsiString): Integer;
{ As much of it as fits. The number of columns it takes }
function  Say8(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte): Integer;
{ The end of a path says more than its beginning }
function  SayTail(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte): Integer;
{ A line of a text from column Left on, with the parts that differ in another colour }
procedure SayText(var B: TDrawBuffer; X, W, Left: Integer; const S: AnsiString; const P: TParts; C, Strong: Byte);
{ Colours for what is gone and what is new, on the ground of C }
function  RedOn(C: Byte): Byte;
function  GreenOn(C: Byte): Byte;
{ Opens a file, UTF-8, in the editor or the viewer }
function  ShowFile(const F: AnsiString; Edit: Boolean): Boolean;

{ "1 equal line" }
function  Equal(N: Integer): AnsiString;

const
  { a line that is gone, or new, and what differs in it. The same on every ground: the usual one of the
    lists is cyan, where green cannot be read }
  RedLine = $0C;
  GreenLine = $0A;
  RedPart = $4F;
  GreenPart = $2F;

implementation

uses
  SysUtils, Math, dngfs, dngspot, Advance, DnHelp, Dialogs, DnMessages,
  DnApp, Commands, DnPlat, TagMeta, MailView, PdfView, PicView, Drives, FlPanelX, DblWnd;

type
  PDiffView = ^TDiffView;
  TDiffView = object(TView)
    X: TCompare;
    Line: AnsiString;                    { said at the bottom }
    Bad, Leave: Boolean;                 { Leave: saving over what another program has written was asked for once }
    Half, Gut, ListH: Integer;
    LookAt: QWord;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Flush(AX, Y, W: Integer; var B: TDrawBuffer);
    function  Save: Boolean;
    procedure Edit;
    procedure Copy_;
    procedure Key(K: Word; M: Byte);
    procedure Press(AX, Y: Integer; Twice: Boolean);
  end;

  PDiffDlg = ^TDiffDlg;
  TDiffDlg = object(TToolWin)
    View: PDiffView;
    procedure Make; virtual;
    procedure Poll; virtual;
    function  MayGo(Quit: Boolean): Boolean; virtual;
  end;

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

function CellsOf(const S: AnsiString): Integer;
begin
  Result := Chars(S, Length(S));
end;

function Say8(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte): Integer;
begin
  Result := CellsOf(S);
  if W <= 0 then Exit(0);
  if Result <= W then begin PutLong(B, X, W, S, C); Exit end;
  Result := W;
  if W > 12 then PutLong(B, X, W, Copy(S, 1, AtCol(S, W - 3)) + '...', C) else PutLong(B, X, W, Copy(S, 1, AtCol(S, W)), C);
end;

function SayTail(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte): Integer;
begin
  Result := CellsOf(S);
  if (Result <= W) or (W <= 6) then Exit(Say8(B, X, W, S, C));
  PutLong(B, X, W, '...' + Copy(S, AtCol(S, Result - W + 3) + 1, Length(S)), C);
  Result := W;
end;

procedure SayText(var B: TDrawBuffer; X, W, Left: Integer; const S: AnsiString; const P: TParts; C, Strong: Byte);
var
  T: AnsiString;
  I, A, Z: Integer;
begin
  if W <= 0 then Exit;
  T := Printable(S);
  PutLong(B, X, W, Copy(T, 1 + AtCol(T, Left), W * 4), C);
  for I := 0 to High(P) do
  begin
    A := Max(ColOf(S, P[I].P - 1) - Left, 0);
    Z := Min(ColOf(S, P[I].P + P[I].L - 1) - Left, W);
    if Z > A then MoveChar(B[X + A], #0, Strong, Z - A);
  end;
end;

function RedOn(C: Byte): Byte;
begin
  Result := C and $F0;
  if C and $70 in [$00, $10, $50] then Result := Result or $0C else Result := Result or $04;
end;

function GreenOn(C: Byte): Byte;
begin
  Result := C and $F0;
  case C and $70 of
    $00, $10, $50: Result := Result or $0A;
    $20, $30: Result := Result or $0E;
  else Result := Result or $02;
  end;
end;

function Equal(N: Integer): AnsiString;
begin
  if N = 1 then Result := T8('1 equal line', '1 одинаковая строка') else Result := IntToStr(N) + T8(' equal lines', ' одинаковых строк');
end;

function ShowFile(const F: AnsiString; Edit: Boolean): Boolean;
var
  S: ShortString;
begin
  S := ToPanel(F);
  Result := S <> '';
  if not Result then Exit;
  U8Off;
  if not CM_Pdf(nil, S, Edit) and not CM_Picture(nil, S, Edit) then
    if Edit then Message(Application, evCommand, cmFileEdit, @S) else Message(Application, evCommand, cmFileView, @S);
  U8On;
end;

{ ---- the window ---- }

procedure TDiffDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PDiffView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
  Named(Tr('Compare', 'Сравнение'));
end;

procedure TDiffDlg.Poll;
begin
  View^.Poll;
end;

function TDiffDlg.MayGo(Quit: Boolean): Boolean;
begin
  Result := True;
  if (View^.X = nil) or not View^.X.Modified then Exit;
  Select;
  case MessageBox(^C + Tr('Save the changes?', 'Сохранить изменения?'), nil, mfConfirmation + mfYesNoCancel) of
    cmYes: begin U8On; Result := View^.Save; U8Off; View^.DrawView end;
    cmNo: ;
  else Result := False;
  end;
end;

constructor TDiffView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcDiff;
  X := nil; Line := ''; Bad := False; Leave := False; Half := 1; Gut := 0; ListH := 1; LookAt := 0;
end;

destructor TDiffView.Done;
begin
  Line := '';
  FreeAndNil(X);
  inherited Done;
end;

function TDiffView.GetPalette: PPalette;
const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @Pal;
end;

procedure TDiffView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

procedure TDiffView.Flush(AX, Y, W: Integer; var B: TDrawBuffer);
begin
  U8Off;
  WriteLine(AX, Y, W, 1, B);
  U8On;
end;

procedure TDiffView.Draw;
var
  B: TDrawBuffer;
  I, K, X0, Y, L, Hunk: Integer;
  C, C2, Ink: Byte;
  S: AnsiString;
  Pt: array[0..1] of TParts;
  Mark: Char;
begin
  if X = nil then begin inherited Draw; Exit end;
  U8On;
  X.Make;
  ListH := Max(Size.Y - 2, 1);
  Half := (Size.X - 3) div 2;
  Gut := 0;
  if Half >= 34 then Gut := Max(Length(IntToStr(Max(X.Doc[0].Count, X.Doc[1].Count))), 3) + 1;
  if X.Cur < X.Top then X.Top := X.Cur;
  if X.Cur >= X.Top + ListH then X.Top := X.Cur - ListH + 1;
  X.Top := EnsureRange(X.Top, 0, Max(Length(X.Rows) - ListH, 0));
  Hunk := X.Here;
  { the names }
  MoveChar(B, ' ', GetColor(1), Size.X);
  for K := 0 to 1 do
  begin
    X0 := K * (Half + 3);
    if K = X.Side then C := GetColor(6) else C := GetColor(1);
    MoveChar(B[X0], ' ', C, Half);
    S := X.Name[K];
    if X.Doc[K].Modified then S := '* ' + S;
    SayTail(B, X0 + 1, Half - 2, S, C);
  end;
  Flush(0, 0, Size.X, B);
  for Y := 0 to ListH - 1 do
  begin
    I := X.Top + Y;
    C := GetColor(5);
    MoveChar(B, ' ', C, Size.X);
    Mark := #179;
    if I <= High(X.Rows) then
      if X.Rows[I].Skip > 0 then
      begin
        MoveChar(B, #196, C, Size.X);
        S := ' ' + Equal(X.Rows[I].Skip) + ' ';
        for K := 0 to 1 do Say8(B, K * (Half + 3) + Gut + 1, Half - Gut - 2, S, C);
        Mark := #197;
      end
      else begin
        Pt[0] := nil; Pt[1] := nil;
        if (X.Rows[I].Hunk >= 0) and (X.Rows[I].L >= 0) and (X.Rows[I].R >= 0) then X.Parts(I, Pt[0], Pt[1]);
        if X.Rows[I].Hunk >= 0 then if X.Rows[I].L < 0 then Mark := '+' else if X.Rows[I].R < 0 then Mark := '-' else Mark := '*';
        for K := 0 to 1 do
        begin
          X0 := K * (Half + 3);
          if K = 0 then L := X.Rows[I].L else L := X.Rows[I].R;
          Ink := C;
          if X.Rows[I].Hunk >= 0 then if K = 0 then Ink := RedLine else Ink := GreenLine;
          if L < 0 then begin MoveChar(B[X0 + Gut], #250, C, Half - Gut); Continue end;
          MoveChar(B[X0 + Gut], ' ', Ink, Half - Gut);
          if Gut > 0 then Say8(B, X0, Gut - 1, Format('%*d', [Gut - 1, L + 1]), GetColor(7));
          C2 := GreenPart; if K = 0 then C2 := RedPart;
          SayText(B, X0 + Gut, Half - Gut, X.Left, X.Doc[K].Lines[L], Pt[K], Ink, C2);
        end;
      end;
    C2 := C;
    if (I <= High(X.Rows)) and (Hunk >= 0) and (X.Rows[I].Hunk = Hunk) then C2 := GetColor(6);
    MoveChar(B[Half], ' ', C2, 3);
    MoveChar(B[Half + 1], Mark, C2, 1);
    { where one is }
    if (I = X.Cur) and (I <= High(X.Rows)) and GetState(sfFocused) then
    begin
      X0 := X.Side * (Half + 3);
      if Gut > 0 then MoveChar(B[X0], #0, GetColor(6), Gut - 1) else MoveChar(B[X0], #0, GetColor(6), 1);
    end;
    Flush(0, 1 + Y, Size.X, B);
  end;
  MoveChar(B, ' ', GetColor(1), Size.X);
  if Hunk >= 0 then S := IntToStr(Hunk + 1) + T8(' of ', ' из ') + IntToStr(Length(X.Hunks)) else if X.Hunks = nil then S := T8('no differences', 'различий нет') else S := T8('differences: ', 'различий: ') + IntToStr(Length(X.Hunks));
  if X.Loose then S := S + T8(', without spaces', ', без пробелов');
  K := CellsOf(S);
  Say8(B, Size.X - K - 1, K, S, GetColor(1));
  if Line <> '' then begin if Bad then C := GetColor(3) else C := GetColor(1); S := Line end
  else begin C := GetColor(2); S := T8('F5 copies it to the other side, Backspace goes to the previous one, Ctrl-Z undoes', 'F5 - скопировать на другую сторону, Backspace - предыдущее, Ctrl-Z - отмена') end;
  Say8(B, 1, Size.X - K - 4, S, C);
  Flush(0, Size.Y - 1, Size.X, B);
  U8Off;
end;

{ ---- keys and mouse ---- }

{ Called inside U8On. False: something is still not saved }
function TDiffView.Save: Boolean;
var
  I: Integer;
  Why: AnsiString;
begin
  Result := False;
  Why := '';
  if not X.Modified then begin Say(T8('Nothing has changed', 'Ничего не изменилось')); Exit(True) end;
  for I := 0 to 1 do
    if (Why = '') and X.Doc[I].Modified then
      if (I <> X.PutSide) and (X.Doc[I].Time <> 0) and X.Doc[I].Stale and not Leave then
      begin
        Leave := True;
        Say(NameOf(X.Name[I]) + T8(' was changed by another program. F2 once more replaces it', ' изменён другой программой. Ещё раз F2 - заменить'), True);
        Exit;
      end
      else Why := X.Save(I);
  Leave := False;
  if Why <> '' then Say(Why, True) else Say(T8('Saved', 'Сохранено'));
  Result := Why = '';
end;

procedure TDiffView.Edit;
var
  F: AnsiString;
begin
  F := X.Doc[X.Side].Path;
  if (X.Doc[X.Side].Time = 0) or not Exists(F) then begin Say(T8('This side is not a file', 'Эта сторона не файл'), True); Exit end;
  if X.Modified then begin Say(T8('Save it first', 'Сначала сохраните'), True); Exit end;
  if not ShowFile(F, True) then Say(T8('The panels cannot show the name of this file', 'Панели не могут показать имя этого файла'), True);
end;

{ The text of the difference, or of the line }
procedure TDiffView.Copy_;
var
  I, H: Integer;
  S: AnsiString;
begin
  H := X.Here; S := '';
  if H < 0 then S := X.Line(X.Side, X.Cur)
  else
    for I := 0 to High(X.Rows) do
      if X.Rows[I].Hunk = H then
        if (X.Side = 0) and (X.Rows[I].L >= 0) or (X.Side = 1) and (X.Rows[I].R >= 0) then S := S + X.Line(X.Side, I) + #10;
  PlatClipboardSet(S);
  Say(T8('Copied', 'Скопировано'));
end;

procedure TDiffView.Key(K: Word; M: Byte);

  procedure Next_(Dir: Integer);
  begin
    if X.Next_(Dir) then
    begin
      if (X.Cur < X.Top + 2) or (X.Cur > X.Top + ListH * 2 div 3) then X.Top := X.Cur - ListH div 3;
    end
    else if X.Hunks = nil then Say(T8('No differences', 'Различий нет'))
    else if Dir > 0 then Say(T8('This is the last difference', 'Это последнее различие')) else Say(T8('This is the first difference', 'Это первое различие'));
  end;

  procedure Take(From: Integer);
  var
    Why: AnsiString;
  begin
    Why := X.Take(From);
    if Why <> '' then Say(Why, True) else if X.Hunks = nil then Say(T8('They are the same now. F2 saves', 'Теперь они одинаковы. F2 - сохранить'));
  end;

begin
  if (K <> kkF2) and (K <> Ord('S')) then Leave := False;
  Say('');
  if M = kmAlt then
    case K of
      kkDown: Next_(1);
      kkUp: Next_(-1);
      kkLeft: Take(1);
      kkRight: Take(0);
    end;
  if M = kmCtrl then
    case K of
      Ord('S'): Save;
      Ord('Z'): X.Undo;
      Ord('R'): begin X.Reload; Say(T8('Read again', 'Прочитано заново')) end;
      Ord('C'), kkIns: Copy_;
      kkHome: X.GoRow(0);
      kkEnd: X.GoRow(High(X.Rows));
    end;
  if (M = kmShift) and (K = kkF9) then begin X.Loose := not X.Loose; X.Make end;
  if (M = kmShift) and (K = kkTab) then X.Side := 1 - X.Side;
  if M <> 0 then Exit;
  case K of
    kkEsc, kkF10: PDiffDlg(Owner)^.EndModal(cmCancel);
    kkUp: X.Step(-1);
    kkDown: X.Step(1);
    kkPgUp: X.Step(1 - Max(ListH, 2));
    kkPgDn: X.Step(Max(ListH, 2) - 1);
    kkHome: begin X.Left := 0; X.GoRow(0) end;
    kkEnd: X.GoRow(High(X.Rows));
    kkLeft: X.Left := Max(X.Left - 8, 0);
    kkRight: Inc(X.Left, 8);
    kkTab: X.Side := 1 - X.Side;
    kkSpace, kkEnter: Next_(1);
    kkBack: Next_(-1);
    kkF2: Save;
    kkF4: Edit;
    kkF5: Take(X.Side);
    kkF9: begin X.Only := not X.Only; X.Make end;
  end;
end;

procedure TDiffView.Press(AX, Y: Integer; Twice: Boolean);
var
  I: Integer;
begin
  Say('');
  if AX < Half then X.Side := 0 else if AX >= Half + 3 then X.Side := 1;
  I := X.Top + Y - 1;
  if (Y < 1) or (Y > ListH) or (I > High(X.Rows)) then Exit;
  X.GoRow(I);
  if Twice and (X.Rows[I].Skip > 0) then begin X.Only := False; X.Make end;
end;

procedure TDiffView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N: Integer;
begin
  inherited HandleEvent(Event);
  if X = nil then Exit;
  case Event.What of
    evBroadcast: if (Event.Command = cmReceivedFocus) or (Event.Command = cmReleasedFocus) then DrawView;
    evCommand:
      if (Event.Command > cmMailKeys) and (Event.Command <= cmMailLast) then
      begin
        { clicked in the bottom line }
        N := Event.Command - cmMailKeys;
        ClearEvent(Event);
        U8On;
        case N of
          1..12: Key(kkF1 + N - 1, 0);
          19: Key(kkEsc, 0);
          20: Key(kkSpace, 0);
          23: Key(Ord('Z'), kmCtrl);
          26: Key(kkTab, 0);
        end;
        U8Off;
        DrawView;
      end;
    evKeyDown:
      begin
        E := Event;
        U8On;
        K := KeyOf(E, M, Ch);
        { help and leaving dn belong to the program }
        if (E.KeyCode = kbAltX) or (E.KeyCode = kbF1) or ((K = 0) and (Ch = '')) then begin U8Off; Exit end;
        { and so does what else has Alt }
        if (M and kmAlt <> 0) and (K <> kkUp) and (K <> kkDown) and (K <> kkLeft) and (K <> kkRight) then begin U8Off; Exit end;
        ClearEvent(Event);
        if Ch = ' ' then Key(kkSpace, 0) else if Ch = '' then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, Q);
        ClearEvent(Event);
        U8On;
        Press(Q.X, Q.Y, E.Double);
        U8Off;
        DrawView;
      end;
  end;
end;

{ Whether another program has changed one of them, now and then }
procedure TDiffView.Poll;
var
  I: Integer;
begin
  if X = nil then Exit;
  U8On;
  for I := 0 to 1 do if (I <> X.PutSide) and not X.Fixed[I] then X.Doc[I].Guard;
  if GetState(sfVisible) and (NowMs > LookAt) then
  begin
    LookAt := NowMs + 1500;
    if not X.Modified and X.Stale then
    begin
      X.Reload;
      Say(T8('Read again, it has changed', 'Прочитано заново: файл изменился'));
      U8Off;
      DrawView;
      Exit;
    end;
  end;
  U8Off;
end;

{ ---- the command ---- }

procedure ShowDiff(X: TCompare; AFP: Pointer);
var
  W: PDiffDlg;
  A, B: ShortString;
begin
  W := New(PDiffDlg, Init);
  W^.View^.X := X;
  U8On; A := Cut(NameOf(X.Name[0]), 40); B := Cut(NameOf(X.Name[1]), 40); U8Off;
  if A = B then W^.Named(Tr('Compare ', 'Сравнение: ') + A) else W^.Named(A + Tr(' and ', ' и ') + B);
  ShowTool(W, AFP);
end;

{ The other panel of the same window, when it is to be seen }
function OtherOf(P: PFilePanelRoot; out AtLeft: Boolean): PFilePanelRoot;
var
  D: PDoubleWindow;
begin
  Result := nil; AtLeft := False;
  D := PDoubleWindow(Message(P^.Owner, evBroadcast, cmLookForPanels, nil));
  if D = nil then Exit;
  AtLeft := Pointer(D^.LPanel) = Pointer(P);
  if AtLeft then Result := D^.RPanel else Result := D^.LPanel;
  if not Result^.GetState(sfVisible) or (Result^.Drive = nil) then Result := nil;
end;

{ The file under the cursor of a panel; '' when it is a folder }
function Under(P: PFilePanelRoot): AnsiString;
var
  L: TStrings_;
begin
  Result := '';
  if P = nil then Exit;
  L := Chosen(P, True);
  if Length(L) = 1 then Result := L[0];
end;

procedure CM_Compare(AFP: Pointer);
var
  P, Other: PFilePanelRoot;
  L: TStrings_;
  A, B, S: AnsiString;
  X: TCompare;
  AtLeft: Boolean;
begin
  P := PFilePanelRoot(AFP);
  if P = nil then Exit;
  U8On;
  A := ''; B := '';
  L := Chosen(P, True);
  if Length(L) = 2 then begin A := L[0]; B := L[1] end
  else if Length(L) = 1 then
  begin
    A := L[0];
    U8Off; Other := OtherOf(P, AtLeft); U8On;
    if Other <> nil then
    begin
      { the file with the same name, or that under the other cursor }
      if Other^.Drive^.DriveType = dtDisk then S := JoinPath(FromPanel(Other^.DirectoryName), NameOf(A)) else S := '';
      if (S <> '') and Exists(S) and not DirExists_(S) and not SameName(S, A) then B := S else B := Under(Other);
      { the left panel stays at the left }
      if (B <> '') and not AtLeft then begin S := A; A := B; B := S end;
    end;
  end;
  if (A = '') or (B = '') or SameName(A, B) then S := T8('Mark two files, or put the cursor of each panel on a file.', 'Отметьте два файла или поставьте курсор каждой панели на файл.')
  else begin
    X := TCompare.Create;
    S := X.Open(A, B);
    if S <> '' then X.Free;
  end;
  U8Off;
  if S <> '' then begin MessageBox(^C + Plain(ToDos(S)), nil, mfInformation + mfOKButton); Exit end;
  ShowDiff(X, AFP);
end;

const
  RDiffDlg: TStreamRec = (
    ObjType: 3397;
    VmtLink: TypeOf(TDiffDlg);
    Load:    @TDiffDlg.Load;
    Store:   @TDiffDlg.Store
  );

initialization
  RegisterType(RDiffDlg);
end.
