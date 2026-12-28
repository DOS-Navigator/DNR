{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - archives and other computers in the panels
//
//  A panel of the terminal shows a drive; this one shows a folder in an
//  archive or on another computer. What is there is read and changed by
//  dngspot.pas, as in the window, and the jobs run in the box of FILEJOB.PAS.
//  Archives of other kinds still go to ARCVIEW.PAS and its programs.
//
/////////////////////////////////////////////////////////////////////////}
unit SpotDrv;
{$MODE OBJFPC}{$H+}

interface

uses Dos, Objects, Views, Drives, FilesCol, DiskInfo, Advance, dngfs, dngspot;

type
  TReal = record
    Shown: ShortString;                  { as the panel has it }
    Name: AnsiString;
  end;

  PSpotDrive = ^TSpotDrive;
  TSpotDrive = object(TDrive)
    Place: AnsiString;                   { the folder }
    Names: array of TReal;
    Dead: Boolean;                       { it did not answer, and is not asked again by itself }
    constructor Init(const APlace: AnsiString);
    destructor Done; virtual;
    procedure Store(var S: TStream); virtual;
    procedure ChDir(ADir: PathStr); virtual;
    function  GetDir: PathStr; virtual;
    function  GetRealName: ShortString; virtual;
    function  GetDirectory(SortMode, PanelFlags: SmallInt; const FileMask: ShortString; var FreeSpace, TotalInfo: ShortString): PCollection; virtual;
    procedure CopyFiles(AFiles: PCollection; Own: PView; MoveMode: Boolean); virtual;
    procedure EraseFiles(AFiles: PCollection); virtual;
    procedure UseFile(P: PFileRec; Command: Word); virtual;
    procedure GetFreeSpace(var S: ShortString); virtual;
    procedure HandleCommand(Command: Word; InfoPtr: Pointer); virtual;
    procedure GetDirInfo(var B: TDiskInfoRec); virtual;
    procedure MakeDir; virtual;
    function  isUp: Boolean; virtual;
    procedure ChangeUp(var S: ShortString); virtual;
    procedure ChangeRoot; virtual;
    procedure GetDirLength(PF: PFileRec); virtual;
    function  RealOf(P: PFileRec): AnsiString;
    function  AllOf(L: PCollection): TStrings_;
  end;

{ Whether a path of a panel leads into one }
function  IsPlace(const S: ShortString): Boolean;
{ Opens an archive in the panel. False: it is none that dn knows, so somebody else may try }
function  SpotViewer(const AName: ShortString): Boolean;
{ Shows this place in a panel }
procedure SpotOpen(Panel: PView; const S: ShortString);
{ Asks for a computer; nil when nothing came of it }
function  SpotConnect: PDrive;
{ Puts such a drive into the panel in front }
procedure SpotInsert(D: PDrive);
{ Does the job, and has the folders at hand that the panels show }
procedure SpotRun(J: TSpotJob);
{ For these, U8On is up to who calls them }
function  SpotChosen(AFP: Pointer): TStrings_;
function  SpotPairs(const A, B: TStrings_): TStrings_;
procedure SpotRename(AFP: Pointer);
{ False: the other packers are wanted }
function  SpotPack(AFP: Pointer): Boolean;
function  SpotUnpack(const AName: ShortString): Boolean;
function  SpotTest(const AName: ShortString): Boolean;
procedure SpotIdle;
{ Everything is to be read anew }
procedure SpotAgain(D: PDrive);
{ Nobody wants to be asked for a password when dn starts, so the next start shows this folder of the disk }
function  SpotLocal(D: PDrive): PDrive;

implementation

uses
  SysUtils, dngtext, dngtool, dngjob, dngundo, DnPlat, Drivers, Dialogs, DnApp, DnMessages, DnHelp, Commands, FlPanelX, FlTools, FileCopy, FileJob,
  Startup, TagMeta, MailView, PdfView, PicView, MusView, SafeText, ToolWin;

type
  TRect = Objects.TRect;
  PString_ = Objects.PString;

const
  hsPlace = 152;

var
  Open_: array of PSpotDrive;            { those that the panels have }

{ ---- jobs ---- }

procedure SpotRun(J: TSpotJob);
var
  I: Integer;
begin
  for I := 0 to High(Open_) do Add_(J.Views, Open_[I]^.Place);
  JobRun(J, '');
end;

{ Runs it and tells what went wrong. True when nothing did }
function DoIt(J: TSpotJob): Boolean;
begin
  SpotRun(J);
  Result := not J.Cancelled and (J.Errors = nil);
  JobOver(J);
end;

procedure Told(J: TSpotJob);
begin
  U8On;
  MessageBox(^C + Plain(ToDos(J.Words)), nil, mfInformation + mfOKButton);
  U8Off;
end;

{ Reads a folder. True when it can be shown; Path is where it was found, since a folder may be gone }
function Reach(var Path: AnsiString; out Code: AnsiString): Boolean;
var
  J: TSpotJob;
  L: TEntries;
  E: TStrings_;
begin
  Code := '';
  U8On;
  Result := SpotList(Path, L);
  J := nil;
  if not Result then J := TSpotJob.Show(Path);
  U8Off;
  if J = nil then Exit;
  SpotRun(J);
  U8On;
  Result := not J.Cancelled and SpotList(J.Path, L);
  U8Off;
  if Result then Path := J.Path;
  Code := J.Code;
  E := J.Errors;
  if J.Cancelled then Code := 'stopped';
  J.Free;
  if (E <> nil) and (Code <> 'format') then
  begin
    U8On; Code := Code + ' '; U8Off;
    ShowErrors(E);
  end;
end;

{ ---- the drive ---- }

constructor TSpotDrive.Init(const APlace: AnsiString);
begin
  TObject.Init;
  Flags := ColumnsDefaults.DiskDrive and not (psShowDescript + psShowLongDesc);
  DriveType := dtPlace;
  Place := APlace;
  CurDir := ToPanel(APlace);
  SetLength(Open_, Length(Open_) + 1);
  Open_[High(Open_)] := @Self;
end;

destructor TSpotDrive.Done;
var
  I: Integer;
begin
  for I := High(Open_) downto 0 do if Open_[I] = @Self then Delete(Open_, I, 1);
  Place := ''; Names := nil;
  inherited Done;
end;

{ See SpotLocal }
procedure TSpotDrive.Store(var S: TStream);
begin
end;

function TSpotDrive.RealOf(P: PFileRec): AnsiString;
var
  I: Integer;
  S: ShortString;
begin
  S := FileRecName(P);
  for I := 0 to High(Names) do if Names[I].Shown = S then Exit(Names[I].Name);
  Result := FromPanel(S);
end;

function TSpotDrive.AllOf(L: PCollection): TStrings_;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to L^.Count - 1 do
    if not IsParentDirRec(PFileRec(L^.At(I))) then Add_(Result, JoinPath(Place, RealOf(L^.At(I))));
end;

{ A folder in this one }
procedure TSpotDrive.ChDir(ADir: PathStr);
var
  I: Integer;
  P, Code: AnsiString;
begin
  if (ADir = '') or (ADir = #0) then Exit;
  U8On;
  P := FromPanel(ADir);
  for I := 0 to High(Names) do if Names[I].Shown = ADir then P := Names[I].Name;
  P := JoinPath(Place, P);
  U8Off;
  if not Reach(P, Code) then Exit;
  Place := P;
  Dead := False;
end;

function TSpotDrive.GetDir: PathStr;
begin
  U8On;
  Result := ToPanel(ShownPath(Place));
  if Result = '' then Result := ToDos(ShownPath(Place));
  U8Off;
end;

function TSpotDrive.GetRealName: ShortString;
begin
  U8On;
  Result := ToPanel(Place);
  U8Off;
end;

function Stamp(T: TDateTime): LongInt;
var
  D: Dos.DateTime;
  Y, M, W, H, N, S, Ms: Word;
begin
  Result := 0;
  if T < 29221 then Exit;                { 1980 }
  DecodeDate(T, Y, M, W);
  DecodeTime(T, H, N, S, Ms);
  D.Year := Y; D.Month := M; D.Day := W; D.Hour := H; D.Min := N; D.Sec := S;
  PackTime(D, Result);
end;

function TSpotDrive.GetDirectory(SortMode, PanelFlags: SmallInt; const FileMask: ShortString; var FreeSpace, TotalInfo: ShortString): PCollection;
var
  L: TEntries;
  Files: PFilesCollection;
  F: PFileRec;
  I, N, K: Integer;
  A: Byte;
  S, T: ShortString;
  Code: AnsiString;
  All: Int64;

  function Taken(const X: ShortString): Boolean;
  var
    M: Integer;
  begin
    for M := 0 to I - 1 do if Names[M].Shown = X then Exit(True);
    Result := False;
  end;

begin
  if not Dead and not Reach(Place, Code) then Dead := True;
  U8On;
  if not SpotList(Place, L) then L := nil;
  CurDir := ToPanel(Place);
  if CurDir = '' then CurDir := ToDos(Place);
  New(Files, Init(Length(L) + 2, 32));
  Files^.Owner := Owner;
  Files^.SortMode := SortMode;
  Names := nil;
  SetLength(Names, Length(L));
  All := 0; N := 0;
  for I := 0 to High(L) do
  begin
    S := ToPanel(L[I].Name);
    if S = '' then
    begin
      { the code page of Windows does not have these letters }
      S := ToDos(L[I].Name);
      T := S; K := 1;
      while Taken(S) do begin Inc(K); S := T + ' (' + Num(K) + ')' end;
    end;
    Names[I].Shown := S; Names[I].Name := L[I].Name;
    if not L[I].IsDir and (FileMask <> x_x) and not InFilter(S, FileMask) then Continue;
    A := 0;
    if L[I].IsDir then A := Directory;
    if L[I].Hidden then A := A or Hidden;
    F := NewFileRec(S, 0, Stamp(L[I].Time), A, @CurDir);
    if L[I].Size > 0 then begin F^.Size := L[I].Size; F^.PSize := F^.Size end;
    if L[I].IsDir and (L[I].Size > 0) then F^.Attr := F^.Attr or $80;
    if not L[I].IsDir then begin Inc(N); Inc(All, L[I].Size) end;
    if SortMode = -1 then Files^.AtInsert(Files^.Count, F) else Files^.Insert(F);
  end;
  U8Off;
  Files^.Insert(NewFileRec('..', 0, 0, Directory, @CurDir));
  TotalInfo := CalcTotalInfo(Files^.Count, N, All);
  FreeSpace := '';
  if PanelFlags and fmiFree <> 0 then GetFreeSpace(FreeSpace);
  Advance.Abort := False;
  NoMemory := False;
  Result := Files;
end;

function About(const Place: AnsiString; out S: TSpot): TStrings_;
var
  K, I: AnsiString;
begin
  Result := nil; S := nil;
  if not SpotSplit(Place, K, I) then Exit;
  S := SpotFor(K);
  if S.Ready then Result := S.About;
end;

procedure TSpotDrive.GetFreeSpace(var S: ShortString);
var
  A: TStrings_;
  P: TSpot;
begin
  U8On;
  A := About(Place, P);
  S := '';
  if P <> nil then
    if P.Remote then S := '~' + ToDos(P.Name_) + '~'
    else if Length(A) > 5 then
    begin
      S := '~' + ToDos(UpperCase(A[0])) + ', ' + ToDos(HumanSize(StrToInt64Def(A[5], 0))) + '~';
      if A[1] <> '1' then S := S + Tr(', cannot be changed', ', не изменить');
    end;
  U8Off;
end;

procedure TSpotDrive.GetDirInfo(var B: TDiskInfoRec);
var
  A: TStrings_;
  P: TSpot;
begin
  U8On;
  A := About(Place, P);
  if P <> nil then
    if P.Remote then
    begin
      B.Title := Objects.NewStr(Tr('Another computer', 'Другой компьютер'));
      B.Dir := Objects.NewStr(ToDos(P.Name_));
    end
    else begin
      B.Title := Objects.NewStr(Tr('Archive', 'Архив'));
      B.Dir := Objects.NewStr(ToDos(ShownPath(P.Key)));
      if Length(A) > 5 then
      begin
        B.Files := Objects.NewStr('~' + ToDos(A[2]) + '~' + Tr(' files, ', ' файлов, ') + '~' + ToDos(A[3]) + '~' + Tr(' folders', ' папок'));
        B.Total := Objects.NewStr(Tr('Packed: ', 'Сжато: ') + '~' + FStr(StrToInt64Def(A[5], 0)) + '~');
        B.Free := Objects.NewStr(Tr('Unpacked: ', 'Всего: ') + '~' + FStr(StrToInt64Def(A[4], 0)) + '~');
      end;
    end;
  U8Off;
end;

procedure TSpotDrive.CopyFiles(AFiles: PCollection; Own: PView; MoveMode: Boolean);
begin
  U8On;
  SpotFrom := AllOf(AFiles);
  U8Off;
  if SpotFrom <> nil then FileCopy.CopyFiles(AFiles, Own, MoveMode, 0);
  SpotFrom := nil;
end;

procedure TSpotDrive.EraseFiles(AFiles: PCollection);
var
  L: TStrings_;
  S: ShortString;
  J: TSpotJob;
begin
  U8On;
  L := AllOf(AFiles);
  if L <> nil then
  begin
    if Length(L) = 1 then S := CutCells(ToDos(NameOf(L[0])), 50) else S := Tr(Num(Length(L)) + ' items', 'файлов ' + Num(Length(L)));
    S := Tr('Delete ', 'Удалить ') + S + '?' + ^M^C + Tr('There is no trash here, so this cannot be undone.', 'Корзины здесь нет, вернуть будет нельзя.');
  end;
  U8Off;
  if L = nil then Exit;
  if MessageBoxSafe(^C + Plain(S), nil, mfWarning + mfYesButton + mfNoButton) <> cmYes then Exit;
  J := TSpotJob.Remove(L);
  DoIt(J);
  J.Free;
end;

procedure TSpotDrive.UseFile(P: PFileRec; Command: Word);
var
  F, C: AnsiString;
  J: TSpotJob;
  S: ShortString;
  Edit: Boolean;
  Own: Pointer;
begin
  if P^.Attr and Directory <> 0 then Exit;
  Own := Owner;
  U8On;
  F := JoinPath(Place, RealOf(P));
  C := CopyOf(F);
  U8Off;
  if C = '' then
  begin
    J := TSpotJob.Fetch(Lst_([F]));
    SpotRun(J);
    U8On;
    C := J.Fetched;
    { the viewers get names in the letters of the panels }
    if (C <> '') and (ToPanel(C) = '') then
      if ExtOf(C) <> '' then C := Renamed(C, 'file.' + ExtOf(C)) else C := Renamed(C, 'file');
    U8Off;
    if J.Errors <> nil then ShowErrors(J.Errors);
    J.Free;
    if C = '' then Exit;
  end;
  U8On; S := ToPanel(C); U8Off;
  if S = '' then Exit;
  Edit := (Command = cmFileEdit) or (Command = cmEditFile);
  if Edit or (Command = cmFileView) or (Command = cmViewFile) then
    if CM_Pdf(Own, S, Edit) or CM_Picture(Own, S, Edit) or not Edit and CM_Song(Own, S) then Exit;
  Message(Application, evCommand, Command, @S);
end;

procedure TSpotDrive.HandleCommand(Command: Word; InfoPtr: Pointer);
var
  J: TSpotJob;
  Ok: Boolean;
begin
  case Command of
    cmArcTest:
      if not IsRemote(Place) then
      begin
        J := TSpotJob.Test(Place);
        Ok := DoIt(J);
        if Ok then Told(J);
        J.Free;
      end;
    cmExtractTo: if InfoPtr <> nil then CopyFiles(InfoPtr, Owner, False);
  end;
end;

{ The cursor goes to this one }
procedure FocusOn(Panel: Pointer; const Name: ShortString);
var
  P: PFilePanelRoot absolute Panel;
  I: Integer;
begin
  if not PanelHere(Panel) then Exit;
  for I := 0 to P^.Files^.Count - 1 do
    if FileRecName(P^.Files^.At(I)) = Name then begin P^.ScrollBar^.SetValue(I); Exit end;
end;

procedure TSpotDrive.MakeDir;
var
  S: ShortString;
  J: TSpotJob;
  Own: Pointer;
  N: AnsiString;
begin
  S := '';
  Own := Owner;
  if Ask_(Tr('New folder', 'Новая папка'), Tr('~N~ame', '~И~мя'), S, 200, 0) <> cmOK then Exit;
  U8On;
  N := Trim(FromDos(S));
  J := nil;
  if N <> '' then J := TSpotJob.NewFolder(JoinPath(Place, N));
  S := ToPanel(N);
  U8Off;
  if J = nil then Exit;
  if DoIt(J) then FocusOn(Own, S);
  J.Free;
end;

function TSpotDrive.isUp: Boolean;
begin
  Result := True;
end;

procedure TSpotDrive.ChangeUp(var S: ShortString);
var
  K, I: AnsiString;
begin
  S := '';
  U8On;
  SpotSplit(Place, K, I);
  if (I <> '') and (I <> '/') then
  begin
    S := ToPanel(NameOf(Place));
    if S = '' then S := ToDos(NameOf(Place));
    Place := ParentOf(Place);
    Dead := False;
    U8Off;
    Exit;
  end;
  if not IsRemote(Place) then S := ToPanel(NameOf(ShownPath(K)));
  U8Off;
  if Owner = nil then Exit;
  if Prev = nil then New(Prev, Init(0, Owner, -1));
  PFilePanelRoot(Owner)^.Drive := Prev;
  Prev^.Owner := Owner;
  if Prev^.DriveType <> dtPlace then Prev^.ChDir(Prev^.CurDir);
  if (Prev^.DriveType = dtDisk) and PView(Owner)^.GetState(sfSelected + sfActive) then ActivePanel := Owner;
  GlobalMessage(evCommand, cmRereadInfo, nil);
  Prev := nil;
  Dispose(PSpotDrive(@Self), Done);
end;

procedure TSpotDrive.ChangeRoot;
var
  K, I: AnsiString;
begin
  U8On;
  if SpotSplit(Place, K, I) then if IsRemote(K) then Place := K + '/' else Place := K;
  U8Off;
end;

procedure TSpotDrive.GetDirLength(PF: PFileRec);
begin
end;

{ ---- getting there ---- }

function IsPlace(const S: ShortString): Boolean;
begin
  U8On;
  Result := SpotDir(FromPanel(S));
  U8Off;
end;

procedure SpotInsert(D: PDrive);
var
  E: TEvent;
begin
  E.What := evCommand;
  E.Command := cmInsertDrive;
  E.InfoPtr := D;
  Desktop^.HandleEvent(E);
  if E.What <> evNothing then Dispose(D, Done);
end;

function SpotViewer(const AName: ShortString): Boolean;
var
  P, Code: AnsiString;
begin
  U8On;
  P := FullPath(FromPanel(AName), '');
  Result := IsArchive(P) and SpotsHere;
  U8Off;
  if not Result then Exit;
  if Reach(P, Code) then SpotInsert(New(PSpotDrive, Init(P)))
  else if Code = 'format' then Result := False;
end;

procedure SpotOpen(Panel: PView; const S: ShortString);
var
  P, Code: AnsiString;
begin
  U8On; P := FullPath(FromPanel(S), ''); U8Off;
  if Reach(P, Code) then Message(Panel, evCommand, cmInsertDrive, New(PSpotDrive, Init(P)));
end;

function SpotConnect: PDrive;
var
  D: PToolDlg;
  L: TStrings_;
  Rows: TShorts;
  I: Integer;
  S: ShortString;
  P, Code: AnsiString;
begin
  Result := nil;
  U8On;
  L := KnownHosts;
  Rows := nil;
  SetLength(Rows, Length(L) + 1);
  for I := 0 to High(L) do Rows[I] := ToDos(L[I]);
  U8Off;
  Rows[High(Rows)] := Tr('Another one...', 'Другой...');
  I := 0;
  if L <> nil then
  begin
    New(D, Init(Tr('Connect to another computer', 'Подключиться к другому компьютеру'), 58, 18, '', Tr('Enter connects', 'Enter - подключиться')));
    D^.HelpCtx := hcPlaces;
    D^.Enter_ := cmOK;
    D^.List^.Fill(Rows, 0);
    D^.Button(Tr('~C~onnect', '~П~одключиться'), cmOK, bfDefault);
    D^.Button(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
    D^.List^.Select;
    if Desktop^.ExecView(D) = cmOK then I := D^.List^.Focused else I := -1;
    D^.List^.Rows := nil;
    Dispose(D, Done);
  end;
  if I < 0 then Exit;
  if I <= High(L) then P := L[I]
  else begin
    S := '';
    if Ask_(Tr('Connect to another computer', 'Подключиться к другому компьютеру'), Tr('user@~c~omputer', 'user@~к~омпьютер'), S, 200, hsPlace) <> cmOK then Exit;
    U8On; P := Trim(FromDos(S)); U8Off;
    if P = '' then Exit;
  end;
  if not IsRemote(P) then P := 'sftp://' + P;
  if Reach(P, Code) then Result := New(PSpotDrive, Init(P));
end;

procedure SpotAgain(D: PDrive);
begin
  PSpotDrive(D)^.Dead := False;
  U8On; SpotForget(PSpotDrive(D)^.Place); U8Off;
end;

function SpotLocal(D: PDrive): PDrive;
var
  S: ShortString;
begin
  U8On; S := ToPanel(LocalDir(ShownPath(PSpotDrive(D)^.Place))); U8Off;
  New(Result, Init(0, D^.Owner, D^.Flags));
  if S <> '' then Result^.CurDir := S;
end;

{ ---- commands of the panel ---- }

function SpotChosen(AFP: Pointer): TStrings_;
var
  P: PFilePanelRoot absolute AFP;
  FC: PFilesCollection;
begin
  Result := nil;
  FC := GetSelection(P, False);
  if FC = nil then Exit;
  Result := PSpotDrive(P^.Drive)^.AllOf(FC);
  FC^.DeleteAll;
  Dispose(FC, Done);
end;

function SpotPairs(const A, B: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(A) do begin Add_(Result, A[I]); Add_(Result, B[I]) end;
end;

procedure SpotRename(AFP: Pointer);
var
  P: PFilePanelRoot absolute AFP;
  F: PFileRec;
  S, Was: ShortString;
  A, N: AnsiString;
  J: TSpotJob;
begin
  if (P^.Files = nil) or (P^.ScrollBar^.Value >= P^.Files^.Count) then Exit;
  F := P^.Files^.At(P^.ScrollBar^.Value);
  if IsParentDirRec(F) then Exit;
  U8On;
  A := JoinPath(PSpotDrive(P^.Drive)^.Place, PSpotDrive(P^.Drive)^.RealOf(F));
  S := ToDos(NameOf(A));
  U8Off;
  Was := S;
  if (Ask_(Tr('Rename', 'Переименовать'), Tr('~N~ew name', '~Н~овое имя'), S, 200, 0) <> cmOK) or (S = Was) then Exit;
  U8On;
  N := Trim(FromDos(S));
  J := nil;
  if N <> '' then J := TSpotJob.Rename(Lst_([A, JoinPath(ParentOf(A), N)]));
  S := ToPanel(N);
  U8Off;
  if J = nil then Exit;
  if DoIt(J) then FocusOn(AFP, S);
  J.Free;
end;

{ ---- packing ---- }

const
  bnOthers = 11204;

type
  PPackBox = ^TPackBox;
  TPackBox = object(TDialog)
    Name, Pw, Pw2: PInputLine;
    Dir: AnsiString;
    function  Valid(Command: Word): Boolean; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

procedure TPackBox.HandleEvent(var Event: TEvent);
begin
  inherited HandleEvent(Event);
  if (Event.What = evCommand) and (Event.Command = bnOthers) then begin EndModal(bnOthers); ClearEvent(Event) end;
end;

function TPackBox.Valid(Command: Word): Boolean;
var
  F: AnsiString;
  W: ShortString;
begin
  Result := inherited Valid(Command);
  if not Result or (Command <> cmOK) then Exit;
  W := '';
  U8On;
  F := FullPath(Trim(FromDos(Name^.Data^)), Dir);
  if Trim(Name^.Data^) = '' then W := Tr('Type a name first.', 'Введите имя.')
  else if not IsArchive(F) then W := Tr('The name has to end with .zip, .7z or .tar.gz, for example.', 'Имя должно кончаться, например, на .zip, .7z или .tar.gz.')
  else if (Pw^.Data^ <> '') and (ExtOf(F) <> 'zip') and (ExtOf(F) <> '7z') then W := Tr('Only .zip and .7z can have a password.', 'Пароль бывает только у .zip и .7z.')
  else if Pw^.Data^ <> Pw2^.Data^ then W := Tr('The two passwords are not the same.', 'Пароли не совпадают.')
  else if SpotDir(ParentOf(F)) or DirExists_(F) or not DirExists_(ParentOf(F)) then W := Tr('There is no such folder.', 'Такой папки нет.');
  U8Off;
  if W <> '' then begin Fail_(W); Exit(False) end;
  U8On; Result := not Exists(F); W := CutCells(ToDos(NameOf(F)), 50); U8Off;
  if not Result then
    Result := MessageBoxSafe(^C + Plain(W) + Tr(' is already there. Replace it?', ' уже есть. Заменить?'), nil, mfWarning + mfYesButton + mfNoButton) = cmYes;
end;

function SpotPack(AFP: Pointer): Boolean;
var
  P: PFilePanelRoot absolute AFP;
  L: TStrings_;
  D: PPackBox;
  R: TRect;
  S: ShortString;
  N, E, F, Pw: AnsiString;
  C: Word;
  J: TSpotJob;

  function Line(Y: Integer; const Text: ShortString; Secret: Boolean): PInputLine;
  begin
    R.Assign(24, Y, 61, Y + 1);
    New(Result, Init(R, 200));
    if Secret then Result^.Options := Result^.Options or ofSecurity;
    D^.Insert(Result);
    R.Assign(2, Y, 23, Y + 1);
    D^.Insert(New(PLabel, Init(R, Text, Result)));
  end;

begin
  Result := True;
  U8On;
  if not SpotsHere then begin U8Off; Exit(False) end;
  L := Chosen(AFP, False);
  if L <> nil then
  begin
    N := NameOf(L[0]);
    E := ExtOf(N);
    if Length(L) > 1 then N := NameOf(ParentOf(L[0]))
    else if (E <> '') and not DirExists_(L[0]) then SetLength(N, Length(N) - Length(E) - 1);
    if N = '' then N := 'files';
    if P^.Drive^.DriveType = dtDisk then F := FullPath(FromPanel(P^.DirectoryName), '') else F := ParentOf(L[0]);
    S := ToDos(ZipName(F, N));
  end;
  U8Off;
  if L = nil then Exit;
  R.Assign(0, 0, 64, 12);
  New(D, Init(R, Tr('Pack into an archive', 'Упаковать в архив')));
  D^.Options := D^.Options or ofCentered;
  D^.HelpCtx := hcPlaces;
  D^.Dir := F;
  D^.Name := Line(2, Tr('~N~ame', '~И~мя'), False);
  D^.Name^.SetData(S);
  R.Assign(3, 4, 62, 5);
  D^.Insert(New(PStaticText, Init(R, Tr('.zip .7z .tar .tar.gz .tar.xz .tar.bz2 .tar.zst', '.zip .7z .tar .tar.gz .tar.xz .tar.bz2 .tar.zst'))));
  D^.Pw := Line(6, Tr('~P~assword, if any', '~П~ароль, если нужен'), True);
  D^.Pw2 := Line(7, Tr('Once ~m~ore', '~Е~щё раз'), True);
  R.Assign(3, 9, 16, 11);
  D^.Insert(New(PButton, Init(R, Tr('Pac~k~', '~У~паковать'), cmOK, bfDefault)));
  R.Assign(17, 9, 38, 11);
  D^.Insert(New(PButton, Init(R, Tr('~O~ther packers...', '~Д~ругие...'), bnOthers, bfNormal)));
  R.Assign(39, 9, 51, 11);
  D^.Insert(New(PButton, Init(R, Tr('Cancel', 'Отмена'), cmCancel, bfNormal)));
  D^.Name^.Select;
  D^.Name^.SelectAll(True);
  C := Desktop^.ExecView(D);
  J := nil;
  if C = cmOK then
  begin
    U8On;
    F := FullPath(Trim(FromDos(D^.Name^.Data^)), D^.Dir);
    Pw := FromDos(D^.Pw^.Data^);
    SpotForget(F);
    J := TSpotJob.Pack(L, F, Pw);
    U8Off;
  end;
  FillChar(D^.Pw^.Data^[1], D^.Pw^.MaxLen, 0);
  FillChar(D^.Pw2^.Data^[1], D^.Pw2^.MaxLen, 0);
  D^.Dir := '';
  Dispose(D, Done);
  if C = bnOthers then Exit(False);
  if J = nil then Exit;
  if DoIt(J) then
  begin
    U8On; S := ToPanel(NameOf(F)); U8Off;
    FocusOn(AFP, S);
  end;
  J.Free;
end;

function SpotUnpack(const AName: ShortString): Boolean;
var
  A, N, To_: AnsiString;
  S: ShortString;
  J: TSpotJob;
begin
  U8On;
  A := FullPath(FromPanel(AName), '');
  Result := IsArchive(A) and SpotsHere;
  U8Off;
  if not Result then Exit;
  S := '';
  Message(Application, evCommand, cmPushFullName, @S);
  U8On;
  To_ := '';
  if S <> '' then To_ := FullPath(FromPanel(S), '');
  if (To_ = '') or SpotDir(To_) then To_ := ParentOf(A);
  N := NameOf(A);
  while IsArchive(N) and (ExtOf(N) <> '') do SetLength(N, Length(N) - Length(ExtOf(N)) - 1);
  S := ToDos(JoinPath(To_, N));
  U8Off;
  if Ask_(Tr('Unpack', 'Распаковать'), Tr('~I~nto the folder', '~В~ папку'), S, 200, 0) <> cmOK then Exit;
  J := nil;
  U8On;
  if Trim(S) <> '' then
  begin
    To_ := FullPath(Trim(FromDos(S)), ParentOf(A));
    if not SpotDir(To_) then J := TSpotJob.Unpack(A, To_);
  end;
  U8Off;
  if J = nil then begin Fail_(Tr('Choose a folder of this computer.', 'Выберите папку этого компьютера.')); Exit end;
  { this is for the other packers that are installed }
  SpotRun(J);
  if J.Code = 'format' then begin J.Free; Exit(False) end;
  JobOver(J);
  J.Free;
end;

function SpotTest(const AName: ShortString): Boolean;
var
  A: AnsiString;
  J: TSpotJob;
begin
  U8On;
  A := FullPath(FromPanel(AName), '');
  Result := IsArchive(A) and SpotsHere;
  U8Off;
  if not Result then Exit;
  J := TSpotJob.Test(A);
  if DoIt(J) then Told(J);
  J.Free;
end;

{ A viewer, an editor or another program has saved a copy of something in one }
procedure SpotIdle;
var
  F: AnsiString;
  J: TSpotJob;
begin
  SpotRu := PlatUseCP866;
  if not SafeReady or (TheTopView <> nil) or not SpotLent then Exit;
  U8On;
  F := SpotChanged;
  J := nil;
  if F <> '' then J := TSpotJob.GiveBack(F);
  U8Off;
  if J = nil then Exit;
  DoIt(J);
  J.Free;
end;

end.
