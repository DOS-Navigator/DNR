{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the user's own commands in the terminal
//
//  Alt-F10 shows them, for the panel and for the editor. What they are, and
//  what they want dn to do, is in dngown.pas; the window has the same list and
//  the same questions in dngowns.inc.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit OwnView;
{$MODE OBJFPC}{$H+}

interface

uses
  { the views come last: both worlds have a TEvent and a TRect }
  dngwin, Objects, Drivers;

{ AFP: the panel, or nil. ByKey: the command whose key was pressed, and not the list }
procedure CM_Own(AFP: Pointer; ByKey: Boolean);
{ E: a PFileEditor }
procedure CM_OwnText(E: Pointer; ByKey: Boolean);
{ A key that nothing else in dn wanted. True: it is the key of a command }
function  OwnPress(var Event: TEvent): Boolean;

implementation

uses
  SysUtils, Math, dngfs, dngtext, dngtool, dngspot, dngown, dngcmd, Advance, DnHelp, Views, Dialogs, DnApp, DnMessages, Commands,
  DnPlat, Drives, FilesCol, FlPanelX, DblWnd, TagMeta, ToolWin, MailView, DiffView, CodeView, LspView;

const
  hsOwnName = 164;

var
  PressK: Word = 0;
  PressM: Byte = 0;
  Running: Boolean = False;

{ ---- what is on the screen ---- }

{ The two panels that belong together; Act is the one that is worked in }
function Panels(AFP: Pointer; out Act, Other: PFilePanelRoot): Boolean;
var
  D: PDoubleWindow;
  L, R: PFilePanelRoot;
begin
  Act := AFP; Other := nil;
  if Act <> nil then D := PDoubleWindow(Message(Act^.Owner, evBroadcast, cmLookForPanels, nil))
  else D := PDoubleWindow(Message(Application, evBroadcast, cmLookForPanels, nil));
  if D <> nil then
  begin
    L := Pointer(D^.LPanel); R := Pointer(D^.RPanel);
    if Act = nil then if R^.GetState(sfSelected) and R^.GetState(sfVisible) then Act := R else Act := L;
    if Act = L then Other := R else Other := L;
    if (Other <> nil) and (Other^.Drive = nil) then Other := nil;
  end;
  if (Act <> nil) and (Act^.Drive = nil) then Act := nil;
  Result := Act <> nil;
end;

{ '' when it is an archive, or on another computer: a program cannot read there }
function FolderOf(P: PFilePanelRoot): AnsiString;
begin
  if (P <> nil) and (P^.Drive^.DriveType = dtDisk) then Result := FullPath(FromPanel(P^.DirectoryName), '') else Result := '';
end;

{ Inside U8On }
function Scene(AFP, E: Pointer): TOwnHere;
var
  P, O: PFilePanelRoot;
  R: PFileRec;
begin
  Result := Default(TOwnHere);
  Panels(AFP, P, O);
  Result.Folder := FolderOf(P); Result.Other := FolderOf(O);
  if Result.Folder = '' then Result.Folder := GetCurrentDir;
  if E <> nil then
  begin
    Result.InText := True;
    EdText(E, Result.Edited, Result.Text, Result.Part);
    Result.Current := Result.Edited;
    if Result.Edited <> '' then begin Result.Folder := ParentOf(Result.Edited); Add_(Result.Files, Result.Edited) end;
  end
  else if (AFP <> nil) and (P <> nil) then
  begin
    Result.Files := Chosen(P, False);
    if (Result.Files <> nil) and (P^.ScrollBar^.Value < P^.Files^.Count) then
    begin
      R := P^.Files^.At(P^.ScrollBar^.Value);
      if not IsParentDirRec(R) and (R^.Owner <> nil) then Result.Current := FullPath(FromPanel(MakeNormName(R^.Owner^, FileRecName(R))), '');
    end;
  end;
end;

{ ---- one at work ---- }

{ A page of text, one that dn does not have to write into a file first. Inside U8On }
procedure ShowText(const Title, Text: AnsiString);
const
  Most = 30000;
var
  Rows: TShorts;
  X, S: AnsiString;
  I, N, Wide, W: Integer;
  D: PToolDlg;
  T: ShortString;

  procedure Row_(const L: AnsiString);
  begin
    if N > High(Rows) then SetLength(Rows, 2 * N + 64);
    Rows[N] := Cut(L, Wide); W := Max(W, CellsOf(L)); Inc(N);
  end;

begin
  Rows := nil; N := 0; W := 40;
  Wide := Desktop^.Size.X - 9;
  X := StringReplace(Text, #13, '', [rfReplaceAll]);
  while (X <> '') and (X[Length(X)] = #10) do SetLength(X, Length(X) - 1);
  I := 1;
  while (I <= Length(X) + 1) and (N < Most) do
  begin
    S := '';
    while (I <= Length(X)) and (X[I] <> #10) do
    begin
      if X[I] = #9 then repeat S := S + ' ' until CellsOf(S) mod 8 = 0 else S := S + X[I];
      Inc(I);
    end;
    Inc(I);
    while CellsOf(S) > Wide do begin W := Max(AtCol(S, Wide), 1); Row_(Copy(S, 1, W)); System.Delete(S, 1, W); W := Wide end;
    Row_(S);
  end;
  if N >= Most then Row_(T8('There is more, which is not shown', 'Остальное не показано'));
  SetLength(Rows, N);
  T := ' ' + Cut(Title, 50) + ' ';
  U8Off;
  D := New(PToolDlg, Init(T, W + 7, Min(N + 7, Desktop^.Size.Y), '', ''));
  D^.Enter_ := cmCancel;
  D^.HelpCtx := hcOwn;
  D^.Button(Tr('Close', 'Закрыть'), cmCancel, bfDefault);
  D^.List^.Fill(Rows, 0);
  D^.List^.Select;
  Desktop^.ExecView(D);
  D^.List^.Rows := nil;
  Dispose(D, Done);
  U8On;
end;

procedure Question(X: TOwn);
var
  Kind, Title: AnsiString;
  More: TStrings_;
  S: AnsiString;
  N: TShorts;
  I, W: Integer;
  T: ShortString;
begin
  if not X.Asks(Kind, Title, More) then Exit;
  case Kind of
    'line':
      begin
        S := ''; if More <> nil then S := More[0];
        if AskLine(Cut(X.Cmd.Name, 50), Plain(Cut(Title, 56)), S, 0) then X.Reply(True, S) else X.Reply(False);
      end;
    'yes': X.Reply(Confirm(ToDos(Title), mfYesButton + mfNoButton) = cmYes);
    'choose':
      begin
        N := nil; W := 50;
        SetLength(N, Length(More));
        for I := 0 to High(More) do begin N[I] := Cut(More[I], Desktop^.Size.X - 12); W := Max(W, StrCells(N[I]) + 8) end;
        T := ' ' + Cut(Title, 60) + ' ';
        U8Off;
        I := PickRow(T, Tr('~T~ake it', '~В~ыбрать'), Tr('Type a part of it. Enter takes it', 'Введите часть. Enter - выбрать'), W, N, N, 0, hcOwn);
        U8On;
        X.Reply(I >= 0, IntToStr(I));
      end;
  else X.Reply(False);
  end;
end;

{ A line that it wants to say }
procedure Say_(E: Pointer; const S: AnsiString);
begin
  if E <> nil then begin EdSay(E, S); Exit end;
  U8Off;
  MessageBox(^C + Plain(ToDos(S)), nil, mfInformation + mfOKButton);
  U8On;
end;

{ Another program may have changed files: the panels look }
procedure Again;
begin
  U8Off;
  GlobalMessage(evCommand, cmPanelReread, nil);
  U8On;
end;

procedure GoTo_(AFP: Pointer; const F: AnsiString);
var
  P, O: PFilePanelRoot;
  S: ShortString;
begin
  S := ToPanel(F);
  if (S = '') or not Panels(AFP, P, O) then Exit;
  if DirExists_(F) then if S[Length(S)] <> DirectorySeparator then S := S + DirectorySeparator;
  U8Off;
  ShowInPanel(P, S);
  U8On;
end;

{ Inside U8On }
procedure Run(const C: TOwnCmd; const H: TOwnHere; AFP, E: Pointer);
var
  X: TOwn;
  Note: PView;
  Shown, S, Part: AnsiString;
  T: ShortString;
  Began, NoteAt: QWord;
  I: Integer;
  Esc: Boolean;
begin
  if Running then Exit;
  Running := True;
  X := TOwn.Create(C, H);
  Note := nil; Shown := ''; NoteAt := 0; Began := NowMs;
  repeat
    X.Tick;
    if X.Ended then Break;
    if X.AskKind <> '' then
    begin
      if Note <> nil then begin U8Off; Note^.Free; U8On; Note := nil end;
      Question(X);
      Began := NowMs; Shown := '';
      Continue;
    end;
    { most are done before one could read this }
    S := X.Current; Part := '';
    if S = '' then S := T8('Working...', 'Выполняется...');
    if X.BytesTotal > 0 then Part := IntToStr(100 * X.BytesDone div X.BytesTotal) + '%';
    if (NowMs - Began > 300) and (S + Part <> Shown) and (NowMs - NoteAt > 150) then
    begin
      Shown := S + Part; NoteAt := NowMs;
      T := ^C + Cut(C.Name, 26) + ^M^C + Cut(S, 26) + ^M^C + ShortString(Part) + ^M^C + Tr('Esc stops it', 'Esc - остановить');
      U8Off;
      if Note <> nil then Note^.Free;
      Note := _WriteMsg(T);
      U8On;
    end;
    U8Off;
    UpdateWriteView(Note);
    Esc := EscPressed;
    U8On;
    if Esc then X.Stop_;
    PlatSleepMs(3);
  until False;
  if Note <> nil then begin U8Off; Note^.Free; U8On end;
  KeysBack;
  Running := False;
  if E = nil then Again;
  if X.Error <> '' then
    if X.ErrLine = 0 then begin T := ToDos(X.Error); U8Off; Fail_(T); U8On end
    else if Confirm(ToDos(C.Name + ': ' + X.Error + T8('. Do you want to change it?', '. Изменить её?')), mfYesButton + mfNoButton) = cmYes then EdGo(C.Path, X.ErrLine);
  for I := 0 to High(X.Steps) do
    with X.Steps[I] do
      case What of
        odText: if E = nil then ShowText(C.Name, A) else EdPut(E, A, True);
        odPut: if E = nil then ShowText(C.Name, A) else EdPut(E, A, False);
        odSay: Say_(E, A);
        odShow: ShowText(A, B);
        odGo: GoTo_(AFP, A);
        odOpen:
          if DirExists_(A) then GoTo_(AFP, A)
          else if Line > 0 then EdGo(A, Line)
          else if not ShowFile(A, False) then Say_(E, T8('The panels cannot show the name of this file', 'Панели не могут показать имя этого файла'));
      end;
  X.Free;
end;

{ ---- the list ---- }

function Dashes(const S: AnsiString): ShortString;
begin
  Result := StringReplace(S, '+', '-', [rfReplaceAll]);
end;

{ One is made, and opened. Inside U8On }
procedure NewOne(InText: Boolean);
var
  S, F, Why: AnsiString;
begin
  S := '';
  while AskLine(Tr('New command', 'Новая команда'), Tr('What is it ~c~alled?', 'Как она ~н~азывается?'), S, hsOwnName) do
  begin
    if OwnNew(S, InText, F, Why) then begin EdGo(F, 1); Exit end;
    U8Off; Fail_(ToDos(Why)); U8On;
  end;
end;

{ Inside U8On }
procedure List(const H: TOwnHere; AFP, E: Pointer);
var
  A: TOwnCmds;
  N, R: TShorts;
  I, W, At_: Integer;
  K: ShortString;
  Cmd: Word;
begin
  At_ := 0;
  repeat
    A := OwnFor(H);
    N := nil; R := nil;
    SetLength(N, Length(A)); SetLength(R, Length(A));
    W := Min(Desktop^.Size.X - 2, 92) - 8;
    for I := 0 to High(A) do
    begin
      N[I] := ToDos(Copy(A[I].Name + ' ' + A[I].About, 1, 250));
      K := ''; if A[I].K <> 0 then K := Dashes(KeyText(A[I].K, A[I].M));
      R[I] := Cut(A[I].Name, 30);
      while StrCells(R[I]) < 31 do R[I] := R[I] + ' ';
      R[I] := R[I] + Cut(A[I].About, Max(W - 33 - Length(K), 1));
      while StrCells(R[I]) < W - Length(K) do R[I] := R[I] + ' ';
      R[I] := R[I] + K;
    end;
    U8Off;
    if A = nil then K := Tr('Ins makes the first one, a few lines of Lua. F1 explains', 'Ins - создать первую, несколько строк на Lua. F1 - справка')
    else K := Tr('Type a part of a name. F4 changes, Ins makes, F8 deletes', 'Введите часть имени. F4 - изменить, Ins - новая, F8 - удалить');
    I := PickMore(Tr(' My commands ', ' Мои команды '), K, W + 8, N, R, At_, hcOwn,
      [PickBtn(Tr('~R~un', '~З~апустить'), 0, tcGoto), PickBtn(Tr('~C~hange', '~И~зменить'), kbF4, tcEdit),
       PickBtn(Tr('~N~ew', '~Н~овая'), kbIns, tcUndo), PickBtn(Tr('~D~elete', '~У~далить'), kbF8, tcClear)], Cmd);
    U8On;
    if I >= 0 then At_ := I;
    case Cmd of
      tcUndo: begin NewOne(E <> nil); Exit end;
      tcGoto: begin if I >= 0 then Run(A[I], H, AFP, E); Exit end;
      tcEdit: if I >= 0 then begin EdGo(A[I].Path, 1); Exit end;
      tcClear:
        if I >= 0 then
          if Confirm(ToDos(T8('Delete ', 'Удалить ') + A[I].Name + T8('? Its file goes to the trash.', '? Файл попадёт в корзину.')), mfYesButton + mfNoButton) = cmYes then
          begin
            if not Trash(A[I].Path) then begin K := ToDos(LastErr); U8Off; Fail_(K); U8On end;
            OwnForget;
          end;
    else Exit;
    end;
  until False;
end;

procedure Do_(AFP, E: Pointer; ByKey: Boolean);
var
  H: TOwnHere;
  C: TOwnCmd;
  T: ShortString;
begin
  if Running then Exit;
  U8On;
  if not OwnHere then
  begin
    T := ToDos(ToolMissing(tlScript));
    U8Off;
    if not ByKey then Fail_(T);
    Exit;
  end;
  H := Scene(AFP, E);
  if ByKey then begin if OwnWith(PressK, PressM, H, C) then Run(C, H, AFP, E) end
  else begin OwnForget; List(H, AFP, E) end;
  U8Off;
end;

procedure CM_Own(AFP: Pointer; ByKey: Boolean);
begin
  Do_(AFP, nil, ByKey);
end;

procedure CM_OwnText(E: Pointer; ByKey: Boolean);
begin
  Do_(nil, E, ByKey);
end;

{ ---- keys ---- }

function OwnPress(var Event: TEvent): Boolean;
var
  K: Word;
  M: Byte;
  Ch: AnsiString;
  C: Char;
begin
  Result := False;
  if Running or (TheTopView <> nil) then Exit;
  K := 0; M := 0;
  C := PlatCtrlAlt(Event.KeyCode);
  if C <> #0 then begin K := Ord(C); M := kmCtrl or kmAlt end
  else begin
    C := GetAltChar(Event.KeyCode);
    if C > ' ' then begin K := Ord(UpCase(C)); M := kmAlt end;
  end;
  U8On;
  if K = 0 then K := KeyOf(Event, M, Ch);
  if PlatKeyShift and 3 <> 0 then M := M or kmShift;
  Result := OwnKey(K, M);
  U8Off;
  if not Result then Exit;
  PressK := K; PressM := M;
  Event.What := evNothing;
  Message(Application, evCommand, cmOwnKey, nil);
end;

end.
