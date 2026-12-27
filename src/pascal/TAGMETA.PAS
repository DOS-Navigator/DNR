{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - tags and metadata in the terminal interface
//
//  F12 tags of the chosen files, Alt-F12 find by tag, Shift-F12 metadata.
//  The work is done by dngtool, which the GUI and the command line share.
//
//  The panels hold short strings in the code page of the system, the screen
//  shows CP437 or CP866, and dngtool speaks UTF-8. Everything that handles
//  long strings runs between U8On and U8Off; the dialogs only ever see text
//  that ToDos has converted.
//
/////////////////////////////////////////////////////////////////////////}
unit TagMeta;
{$MODE OBJFPC}{$H+}

interface

uses
  Objects, Drivers, Views, Dialogs, Scroller, dngfs, dngtool;

procedure CM_Tags(AFP: Pointer);
procedure CM_FindTag(AFP: Pointer);
procedure CM_Metadata(AFP: Pointer);
procedure CM_WebPage(AFP: Pointer);
{ Between these, text in memory is UTF-8 as in the units of the GUI }
procedure U8On;
procedure U8Off;
{ A UTF-8 path as the panels write it; '' when they cannot hold it. Call inside U8On. }
function  ToPanel(const S: AnsiString): ShortString;
{ Around a rename or move, so that tags stay with the file }
procedure TagsWillMove(const OldName: ShortString);
procedure TagsMoved(const NewName: ShortString);

{ The search of FILEFIND.PAS, done by fd. Names are as in the panels; files whose
  name the panels cannot hold are only counted. }
function  FdReady: Boolean;
function  FdStart(const Dir, Query: ShortString; Deep, OneDisk: Boolean): Boolean;
function  FdDone: Boolean;               { polls }
function  FdCount: LongInt;
function  FdName(I: LongInt): ShortString;
function  FdError: ShortString;          { '' when it went well }
procedure FdStop;

{ What MAILVIEW.PAS shares: text, and the dialog with a list }
function  ToDos(const S: AnsiString): ShortString;
function  ToDosEx(const S: AnsiString; out Lossy: Boolean): ShortString;
function  FromDos(const S: ShortString): AnsiString;
function  FromKeys(const S: ShortString): AnsiString;
{ A dialog, and a question, where what is typed becomes text of the screen on every system }
function  Exec_(D: PView): Word;
function  Ask_(const Title, ALabel: ShortString; var S: ShortString; Limit: Byte; Hist: Word): Word;
{ How many bytes a character that begins like this has }
function  Utf8Len(C: Char): Integer;
function  FromPanel(const S: ShortString): AnsiString;
function  Tr(const En, Ru: ShortString): ShortString;
function  Num(N: Integer): ShortString;
function  Plain(const S: ShortString): ShortString;
procedure Fail_(const S: ShortString);
function  EscPressed: Boolean;

const

  tcFirst  = 11120;
  tcEdit   = 11120;
  tcClear  = 11121;
  tcStrip  = 11122;
  tcUndo   = 11123;
  tcGoto   = 11124;
  tcLast   = 11124;

type
  TShorts = array of ShortString;

  PToolList = ^TToolList;
  TToolList = object(TListViewer)
    Rows: TShorts;
    function GetText(Item: SmallInt; MaxLen: SmallInt): ShortString; virtual;
    procedure Fill(const ARows: TShorts; At: Integer);
  end;

  TTagRow = record
    Tag: AnsiString;
    Name: ShortString;
    Have: Integer;                       { how many of the files have it }
    Want: (wNo, wYes, wSame);
  end;

  PToolDlg = ^TToolDlg;
  TToolDlg = object(TDialog)
    List: PToolList;
    Line: PInputLine;
    Bar: PScrollBar;
    Enter_: Word;                        { what choosing a row does; 0 = switch a tag }
    Tags: array of TTagRow;
    Files: Integer;
    ButX: Integer;
    constructor Init(const ATitle: ShortString; W, H: Integer; const Ask, Hint: ShortString);
    procedure Button(const Text: ShortString; Cmd: Word; Look: Word);
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure ShowTags(At: Integer);
    procedure Switch;
    procedure AddTyped;
  end;

{ The files that are chosen in a panel. Call inside U8On. }
function  Chosen(AFP: Pointer; NoFolders: Boolean): TStrings_;

implementation

uses
{$IFDEF MSWINDOWS} Windows, {$ENDIF}
  SysUtils, Advance, DnHelp, DnApp, DnMessages,
  Commands, FilesCol, FlPanelX, FlTools, Drives, DnPlat, DnUtil, dngtext;

const
  hsTagQuery = 150;
  hsWebAddress = 151;

{ ---- text ---- }

var
  U8Depth: Integer = 0;
  OldCP, OldRtlCP: TSystemCodePage;

procedure U8On;
begin
  if U8Depth = 0 then
  begin
    OldCP := DefaultSystemCodePage;
    OldRtlCP := DefaultRTLFileSystemCodePage;
    InitUtf8;
  end;
  Inc(U8Depth);
end;

procedure U8Off;
begin
  Dec(U8Depth);
  if U8Depth > 0 then Exit;
  SetMultiByteConversionCodePage(OldCP);
  SetMultiByteRTLFileSystemCodePage(OldRtlCP);
end;

{ UTF-8 to what the screen can show. Lossy: something could not be. }
function ToDosEx(const S: AnsiString; out Lossy: Boolean): ShortString;
const
  { U+00C0 to U+017F without their accents }
  Latin: array[0..191] of Char =
    'AAAAAAACEEEEIIIIDNOOOOOxOUUUUYTsaaaaaaaceeeeiiiidnooooo/ouuuuyty' +
    'AaAaAaCcCcCcCcDdDdEeEeEeEeEeGgGgGgGgHhHhIiIiIiIiIiIiJjKkkLlLlLlL' +
    'lLlNnNnNnnNnOoOoOoOoRrRrRrSsSsSsSsTtTtTtUuUuUuUuUuUuWwYyYZzZzZzs';
var
  I, N: Integer;
  B: Byte;
  U: LongWord;
  C: Char;
begin
  Result := '';
  Lossy := False;
  I := 1;
  while I <= Length(S) do
  begin
    B := Ord(S[I]);
    Inc(I);
    N := 0; U := B;
    if B >= $F0 then begin N := 3; U := B and 7 end
    else if B >= $E0 then begin N := 2; U := B and 15 end
    else if B >= $C0 then begin N := 1; U := B and 31 end;
    while (N > 0) and (I <= Length(S)) and (Ord(S[I]) and $C0 = $80) do
    begin U := (U shl 6) or (Ord(S[I]) and $3F); Inc(I); Dec(N) end;
    C := '?';
    if (U >= 32) and (U < 127) then C := Chr(U)
    else begin
      for N := 128 to 255 do if Ord(PlatByteToWide(N)) = U then begin C := Chr(N); Break end;
      if C = '?' then
      begin
        Lossy := True;
        case U of
          $2010..$2015: C := '-';
          $2018, $2019: C := '''';
          $201C..$201E, $AB, $BB: C := '"';
          { the signs before the lines of a list }
          $2022, $25CF, $25AA, $25A0, $2023, $F0B7: C := #249;
          $25E6, $25CB: C := 'o';
          $2192, $25BA, $27A2: C := '>';
          $2190: C := '<';
          $2713, $2714: C := #251;
          $2212, $AD: C := '-';
          $2026: C := '.';
          $2000..$200A, $202F, $205F, $3000: C := ' ';
          $C0..$17F: C := Latin[U - $C0];
          0..31: C := ' ';
        end;
      end;
    end;
    if Length(Result) = 255 then begin Lossy := True; Exit end;
    Result := Result + C;
  end;
end;

function ToDos(const S: AnsiString): ShortString;
var
  L: Boolean;
begin
  Result := ToDosEx(S, L);
end;

{ Text of the screen as UTF-8. Call inside U8On. }
function FromDos(const S: ShortString): AnsiString;
var
  I: Integer;
  W: UnicodeString;
begin
  W := '';
  for I := 1 to Length(S) do W := W + PlatByteToWide(Ord(S[I]));
  Result := UTF8Encode(W);
end;

{ What was typed without PlatKeysToPage: a terminal of Unix types UTF-8 }
function FromKeys(const S: ShortString): AnsiString;
begin
{$IFDEF UNIX}
  Result := S;
  if ValidUtf8(Result) then Exit;
{$ENDIF}
  Result := FromDos(S);
end;

function Exec_(D: PView): Word;
var
  Old: Boolean;
begin
  Old := PlatKeysToPage;
  PlatKeysToPage := True;
  Result := Desktop^.ExecView(D);
  PlatKeysToPage := Old;
end;

function Ask_(const Title, ALabel: ShortString; var S: ShortString; Limit: Byte; Hist: Word): Word;
var
  Old: Boolean;
begin
  Old := PlatKeysToPage;
  PlatKeysToPage := True;
  Result := InputBox(Title, ALabel, S, Limit, Hist);
  PlatKeysToPage := Old;
end;

function Utf8Len(C: Char): Integer;
begin
  case C of
    #$C2..#$DF: Result := 2;
    #$E0..#$EF: Result := 3;
    #$F0..#$F4: Result := 4;
  else Result := 1;
  end;
end;

{ A name from a panel. Call inside U8On. }
function FromPanel(const S: ShortString): AnsiString;
{$IFDEF MSWINDOWS}
var
  W: UnicodeString;
begin
  W := '';
  if S = '' then Exit('');
  SetLength(W, Length(S));
  SetLength(W, MultiByteToWideChar(CP_ACP, 0, @S[1], Length(S), PWideChar(W), Length(S)));
  Result := UTF8Encode(W);
end;
{$ELSE}
begin
  SetString(Result, @S[1], Length(S));
end;
{$ENDIF}

{ The way back; '' when the panels cannot hold the name }
function ToPanel(const S: AnsiString): ShortString;
{$IFDEF MSWINDOWS}
var
  W: UnicodeString;
  N: Integer;
  Bad: BOOL;
begin
  Result := '';
  W := UTF8Decode(S);
  if (W = '') or (Length(W) > 250) then Exit;
  Bad := False;
  N := WideCharToMultiByte(CP_ACP, 0, PWideChar(W), Length(W), @Result[1], 250, nil, @Bad);
  if not Bad then SetLength(Result, N);
end;
{$ELSE}
begin
  if Length(S) > 250 then Result := '' else Result := S;
end;
{$ENDIF}

{ Interface text in the language of the menus }
function Tr(const En, Ru: ShortString): ShortString;
var
  A: AnsiString;
begin
  if not PlatUseCP866 then Exit(En);
  SetString(A, @Ru[1], Length(Ru));
  Result := ToDos(A);
end;

function Num(N: Integer): ShortString;
begin
  System.Str(N, Result);
end;

{ MessageBox reads % as the start of a parameter }
function Plain(const S: ShortString): ShortString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
  begin
    if Length(Result) > 200 then Exit;
    if S[I] = '%' then Result := Result + '%';
    Result := Result + S[I];
  end;
end;

procedure Fail_(const S: ShortString);
begin
  MessageBox(^C + Plain(S), nil, mfError + mfOKButton);
end;

{ ---- running a tool ---- }

var
  Held: array[0..31] of Word;            { typed while a tool was running }
  HeldN: Integer = 0;

function EscPressed: Boolean;
var
  E: TEvent;
begin
  Application^.Idle;
  GetKeyEvent(E);
  Result := (E.What = evKeyDown) and (E.KeyCode = kbEsc);
  if Result then HeldN := 0
  else if (E.What = evKeyDown) and (HeldN <= High(Held)) then
  begin Held[HeldN] := E.KeyCode; Inc(HeldN) end;
end;

{ Shows a note if it takes a while. Reading can be stopped with Esc; writing is
  left to finish. Call inside U8On; the caller frees the result. }
function Work(T: TTool; const Args: TStrings_; const Dir: AnsiString; Writing: Boolean;
              out Stopped: Boolean): TProc;
var
  Note: PView;
  Text: ShortString;
  Depth: Integer;
begin
  Stopped := False;
  if Writing then Text := Tr('Saving...', 'Запись...') else Text := Tr('Reading...', 'Чтение...');
  Note := WriteMsg(^M^C + Text);
  Result := TProc.Create;
  if not ToolStart(Result, T, Args, Dir) then
  begin
    Result.ExitCode := 127;
    if ToolPath(T) = '' then Result.Err_ := ToolMissing(T) else Result.Err_ := ToolName[T] + ' could not be started';
  end
  else
    while not Result.Done do
    begin
      { the desktop must not meet the changed code page }
      Depth := U8Depth;
      U8Depth := 1; U8Off;
      UpdateWriteView(Note);
      if EscPressed and not Writing then Stopped := True;
      U8On; U8Depth := Depth;
      if Stopped then begin Result.Kill_; Break end;
      PlatSleepMs(10);
    end;
  for Depth := HeldN - 1 downto 0 do PlatReturnKey(Held[Depth], 0);
  HeldN := 0;
  Note^.Free;
end;

{ Runs a tool and reports a failure. True on success. }
function DoWork(T: TTool; const Args: TStrings_; const Dir: AnsiString; Writing: Boolean;
                out Output: RawByteString): Boolean;
var
  R: TProc;
  Stopped: Boolean;
  E: ShortString;
begin
  Output := '';
  R := Work(T, Args, Dir, Writing, Stopped);
  E := ToDos(ToolError(R));
  if not Stopped and (E = '') then E := ToDos(ToolWarning(R));
  Result := not Stopped and (ToolError(R) = '');
  Output := R.Out_;
  R.Free;
  { a warning after reading is only noise }
  if not Stopped and (E <> '') and (Writing or not Result) then Fail_(E);
end;

{ ---- the dialog: a list, perhaps a line to type in, and buttons ---- }

function TToolList.GetText(Item: SmallInt; MaxLen: SmallInt): ShortString;
begin
  if (Item >= 0) and (Item <= High(Rows)) then Result := Rows[Item] else Result := '';
end;

procedure TToolList.Fill(const ARows: TShorts; At: Integer);
begin
  Rows := ARows;
  if At > High(Rows) then At := High(Rows);
  if At < 0 then At := 0;
  SetRange(Length(Rows));
  if Rows <> nil then FocusItem(At);
  DrawView;
end;

constructor TToolDlg.Init(const ATitle: ShortString; W, H: Integer; const Ask, Hint: ShortString);
var
  R: Objects.TRect;
  Y: Integer;
  L: PLabel;
begin
  if W > Desktop^.Size.X - 2 then W := Desktop^.Size.X - 2;
  if H > Desktop^.Size.Y - 1 then H := Desktop^.Size.Y - 1;
  R.Assign(0, 0, W, H);
  inherited Init(R, Copy(ATitle, 1, W - 10));
  Options := Options or ofCentered;
  HelpCtx := hcInputBox;
  List := nil; Line := nil; Tags := nil; Enter_ := 0; ButX := 2; Files := 0;
  Y := 2;
  if Ask <> '' then
  begin
    R.Assign(4 + CStrLen(Ask), 2, W - 3, 3);
    Line := New(PInputLine, Init(R, 200));
    Insert(Line);
    R.Assign(2, 2, 3 + CStrLen(Ask), 3);
    L := New(PLabel, Init(R, Ask, Line));
    Insert(L);
    Y := 4;
  end;
  R.Assign(W - 3, Y, W - 2, H - 5);
  Bar := New(PScrollBar, Init(R));
  Insert(Bar);
  R.Assign(2, Y, W - 3, H - 5);
  List := New(PToolList, Init(R, 1, nil, Bar));
  Insert(List);
  R.Assign(3, H - 5, W - 2, H - 4);
  Insert(New(PStaticText, Init(R, Copy(Hint, 1, W - 5))));
end;

procedure TToolDlg.Button(const Text: ShortString; Cmd: Word; Look: Word);
var
  R: Objects.TRect;
begin
  R.Assign(ButX, Size.Y - 3, ButX + CStrLen(Text) + 5, Size.Y - 1);
  Insert(New(PButton, Init(R, Text, Cmd, Look)));
  ButX := R.B.X + 1;
end;

procedure TToolDlg.HandleEvent(var Event: TEvent);
begin
  if Event.What = evKeyDown then
  begin
    if Line <> nil then
    begin
      if Current = PView(Line) then
        case Event.KeyCode of
          kbEnter: if Line^.Data^ <> '' then begin AddTyped; ClearEvent(Event) end;
          kbDown: begin List^.Select; ClearEvent(Event) end;
        end
      else if (Current = PView(List)) and (Event.KeyCode = kbUp) and (List^.Focused = 0) then
      begin Line^.Select; ClearEvent(Event) end;
    end;
    if (Current = PView(List)) and (Enter_ = tcEdit) and (Event.KeyCode = kbDel) then
    begin EndModal(tcClear); ClearEvent(Event) end;
  end;
  inherited HandleEvent(Event);
  if (Event.What = evCommand) and (Event.Command >= tcFirst) and (Event.Command <= tcLast) then
  begin EndModal(Event.Command); ClearEvent(Event) end
  else if (Event.What = evBroadcast) and (Event.Command = cmListItemSelected) and (Event.InfoPtr = List) then
  begin
    if Enter_ <> 0 then EndModal(Enter_) else Switch;
    ClearEvent(Event);
  end;
end;

procedure TToolDlg.ShowTags(At: Integer);
var
  Rows: TShorts;
  I: Integer;
begin
  Rows := nil;
  SetLength(Rows, Length(Tags));
  for I := 0 to High(Tags) do
    case Tags[I].Want of
      wNo:   Rows[I] := '[ ] ' + Tags[I].Name;
      wYes:  Rows[I] := '[X] ' + Tags[I].Name;
      wSame: Rows[I] := '[-] ' + Tags[I].Name + '  (' + Num(Tags[I].Have) + '/' + Num(Files) + ')';
    end;
  List^.Fill(Rows, At);
end;

procedure TToolDlg.Switch;
var
  I: Integer;
begin
  I := List^.Focused;
  if I > High(Tags) then Exit;
  case Tags[I].Want of
    wSame: Tags[I].Want := wYes;
    wYes: Tags[I].Want := wNo;
  else if (Tags[I].Have > 0) and (Tags[I].Have < Files) then Tags[I].Want := wSame
    else Tags[I].Want := wYes;
  end;
  ShowTags(I);
end;

procedure TToolDlg.AddTyped;
var
  T: AnsiString;
  S, Why: ShortString;
  I, At: Integer;
begin
  S := Line^.Data^;
  U8On;
  T := Trim(FromDos(S));
  Why := ToDos(TagProblem(T));
  At := -1;
  if Why = '' then
  begin
    for I := 0 to High(Tags) do if Tags[I].Tag = T then At := I;
    if At < 0 then
    begin
      At := Length(Tags);
      SetLength(Tags, At + 1);
      Tags[At].Tag := T; Tags[At].Name := ToDos(T); Tags[At].Have := 0;
    end;
    Tags[At].Want := wYes;
  end;
  U8Off;
  if Why <> '' then begin Fail_(Why); Exit end;
  S := '';
  Line^.SetData(S);
  ShowTags(At);
end;

{ ---- what is chosen in the panel ---- }

{ Full names. Call inside U8On. }
function Chosen(AFP: Pointer; NoFolders: Boolean): TStrings_;
var
  P: PFilePanelRoot absolute AFP;
  FC: PFilesCollection;
  PF: PFileRec;
  I: Integer;
begin
  Result := nil;
  if (P^.Drive = nil) or not (P^.Drive^.DriveType in [dtDisk, dtTemp, dtFind, dtList]) then Exit;
  FC := GetSelection(P, False);
  if FC = nil then Exit;
  for I := 0 to FC^.Count - 1 do
  begin
    PF := FC^.At(I);
    if IsParentDirRec(PF) or (PF^.Owner = nil) then Continue;
    if NoFolders and (PF^.Attr and faDirectory <> 0) then Continue;
    Add_(Result, FullPath(FromPanel(MakeNormName(PF^.Owner^, FileRecName(PF))), ''));
  end;
  FC^.DeleteAll;
  Dispose(FC, Done);
end;

{ "crew.jpg" or "3 files" }
function Describe(const L: TStrings_): ShortString;
begin
  if Length(L) = 1 then Result := ToDos(NameOf(L[0]))
  else Result := Num(Length(L)) + Tr(' files', ' файл.');
end;

function Ready(T: TTool): Boolean;
begin
  U8On;
  Result := ToolPath(T) <> '';
  U8Off;
  if not Result then
    if T = tlWeb then Fail_(Tr('Web pages need ELinks, which is not installed. Get it at github.com/rkd77/elinks',
                               'Для веб-страниц нужна программа ELinks: github.com/rkd77/elinks'))
    else if T = tlTmsu then Fail_(Tr('Tags need TMSU, which is not installed. Get it at tmsu.org',
                                'Для меток нужна программа TMSU: tmsu.org'))
    else Fail_(Tr('Metadata needs ExifTool, which is not installed. Get it at exiftool.org',
                  'Для метаданных нужна программа ExifTool: exiftool.org'));
end;

{ ---- F12 ---- }

procedure Sort_(var L: TStrings_);
var
  I, J: Integer;
  S: AnsiString;
begin
  for I := 1 to High(L) do
  begin
    S := L[I]; J := I - 1;
    while (J >= 0) and (LowerCase(L[J]) > LowerCase(S)) do begin L[J + 1] := L[J]; Dec(J) end;
    L[J + 1] := S;
  end;
end;

procedure EditTags(P: PFilePanelRoot);
var
  Files, All, L: TStrings_;
  Per, Got: TTaggedList;
  B: TBatches;
  D: PToolDlg;
  O: RawByteString;
  I, J, K, N: Integer;
  Dir: AnsiString;
  Title: ShortString;
  Good: Boolean;
  C: Word;

  function Has(const T: TTagged; const Tag: AnsiString): Boolean;
  var
    X: Integer;
  begin
    for X := 0 to High(T.Tags) do if T.Tags[X] = Tag then Exit(True);
    Result := False;
  end;

  procedure Note(const Tag: AnsiString; Count: Integer);
  var
    X: Integer;
  begin
    for X := 0 to High(D^.Tags) do
      if D^.Tags[X].Tag = Tag then begin Inc(D^.Tags[X].Have, Count); Exit end;
    SetLength(D^.Tags, Length(D^.Tags) + 1);
    X := High(D^.Tags);
    D^.Tags[X].Tag := Tag; D^.Tags[X].Name := ToDos(Tag); D^.Tags[X].Have := Count;
  end;

begin
  U8On;
  Files := Chosen(P, False);
  if Files = nil then begin U8Off; Exit end;
  for I := 0 to High(Files) do
    if not Exists(Files[I]) then
    begin
      Title := ToDos(NameOf(Files[I]));
      U8Off;
      Fail_(Title + ^M^C + Tr('cannot be opened under this name', 'не открывается под этим именем'));
      Exit;
    end;
  Dir := ParentOf(Files[0]);
  if Dir = '' then Dir := Files[0];
  if TagRoot(Dir) = '' then
  begin
    Title := ToDos(Dir);
    if Length(Title) > 60 then Title := '...' + Copy(Title, Length(Title) - 56, 57);
    U8Off;
    C := MessageBox(^C + Tr('There are no tags here yet. Start using them in', 'Здесь ещё нет меток. Начать вести их в') +
                    ^M^C + Plain(Title) + ^M^C + Tr('and the folders inside it?', 'и вложенных каталогах?'),
                    nil, mfConfirmation + mfYesButton + mfNoButton);
    if C <> cmYes then Exit;
    U8On;
    if not DoWork(tlTmsu, Lst_(['init', Dir]), Dir, True, O) then begin U8Off; Exit end;
  end;

  B := Batches(Files);
  Per := nil; Good := True;
  for I := 0 to High(B) do
  begin
    if TagRoot(B[I].Dir) = '' then
    begin
      Title := ToDos(B[I].Dir);
      U8Off;
      Fail_(Tr('There are no tags in ', 'Нет меток в ') + Title);
      Exit;
    end;
    if Good then Good := DoWork(tlTmsu, TagListArgs(B[I].Files, True), B[I].Dir, False, O);
    Got := ParseTagged(O, B[I].Dir);
    for J := 0 to High(Got) do begin SetLength(Per, Length(Per) + 1); Per[High(Per)] := Got[J] end;
  end;
  if Good then Good := DoWork(tlTmsu, Lst_(['tags', '-1']), Dir, False, O);
  if not Good then begin U8Off; Exit end;
  All := ParseTagNames(O);
  Sort_(All);
  Title := Tr(' Tags of ', ' Метки: ') + Describe(Files) + ' ';

  D := New(PToolDlg, Init(Title, 58, 20, Tr('~N~ew tag', '~Н~овая метка'),
           Tr('Space adds or removes, Enter saves', 'Пробел - выбрать, Enter - записать')));
  D^.Files := Length(Files);
  L := nil;
  for I := 0 to High(Per) do for J := 0 to High(Per[I].Tags) do Add_(L, Per[I].Tags[J]);
  Sort_(L);
  for I := 0 to High(L) do Note(L[I], 1);
  for I := 0 to High(All) do Note(All[I], 0);
  for I := 0 to High(D^.Tags) do
    if D^.Tags[I].Have = 0 then D^.Tags[I].Want := wNo
    else if D^.Tags[I].Have >= D^.Files then D^.Tags[I].Want := wYes
    else D^.Tags[I].Want := wSame;
  U8Off;

  D^.Button(Tr('~S~ave', '~З~аписать'), cmOK, bfDefault);
  D^.Button(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  D^.ShowTags(0);
  if D^.Tags = nil then D^.Line^.Select else D^.List^.Select;
  C := Exec_(D);
  { a name still in the line when Save is pressed counts }
  if (C = cmOK) and (D^.Line^.Data^ <> '') then D^.AddTyped;
  if C <> cmOK then begin D^.Tags := nil; D^.List^.Rows := nil; Dispose(D, Done); Exit end;

  U8On;
  Good := True;
  L := nil;
  for K := 0 to High(D^.Tags) do
    with D^.Tags[K] do if (Want = wYes) and (Have < D^.Files) then Add_(L, Tag);
  if L <> nil then
    for I := 0 to High(B) do
      if Good then Good := DoWork(tlTmsu, TagArgs(True, L, B[I].Files), B[I].Dir, True, O);
  for K := 0 to High(D^.Tags) do
    if Good and (D^.Tags[K].Want = wNo) and (D^.Tags[K].Have > 0) then
      for I := 0 to High(B) do
      begin
        { TMSU refuses to remove a tag from a file without it }
        L := nil;
        for J := 0 to High(B[I].Files) do
          for N := 0 to High(Per) do
            if SameName(Per[N].Path, B[I].Files[J]) and Has(Per[N], D^.Tags[K].Tag) then
            begin Add_(L, B[I].Files[J]); Break end;
        if (L <> nil) and Good then
          Good := DoWork(tlTmsu, TagArgs(False, Lst_([D^.Tags[K].Tag]), L), B[I].Dir, True, O);
      end;
  D^.Tags := nil;
  U8Off;
  D^.List^.Rows := nil;
  Dispose(D, Done);
end;

procedure CM_Tags(AFP: Pointer);
begin
  if Ready(tlTmsu) then EditTags(PFilePanelRoot(AFP));
end;

{ ---- Alt-F12 ---- }

{ Puts the cursor on a file. The panel's own search compares short names. }
procedure GoTo_(P: PFilePanelRoot; const Path: ShortString; const Name: ShortString);
var
  I: Integer;
  S: ShortString;
begin
  S := Path;
  Message(P, evCommand, cmFindGotoFile, @S);
  for I := 0 to P^.Files^.Count - 1 do
    if FileRecName(P^.Files^.At(I)) = Name then
    begin
      P^.ScrollBar^.SetValue(I);
      P^.Owner^.Redraw;
      Exit;
    end;
end;

procedure CM_FindTag(AFP: Pointer);
var
  P: PFilePanelRoot absolute AFP;
  Dir, Root: AnsiString;
  Found: TStrings_;
  Rows: TShorts;
  O: RawByteString;
  D: PToolDlg;
  Q, S, Name: ShortString;
  I, At: Integer;
  Good: Boolean;
  C: Word;
begin
  if not Ready(tlTmsu) then Exit;
  U8On;
  Dir := '';
  if (P^.Drive <> nil) and (P^.Drive^.DriveType = dtDisk) then Dir := FullPath(FromPanel(P^.DirectoryName), '');
  Root := '';
  if Dir <> '' then Root := TagRoot(Dir);
  U8Off;
  if Root = '' then
  begin
    Fail_(Tr('There are no tags here yet. Add one with F12', 'Здесь ещё нет меток. Добавить: F12'));
    Exit;
  end;
  Q := '';
  repeat
    if Ask_(Tr(' Find by tag ', ' Поиск по меткам '), Tr('~Q~uery', '~З~апрос'), Q, 200, hsTagQuery) <> cmOK then Exit;
    if Q = '' then Exit;
    U8On;
    Good := DoWork(tlTmsu, QueryArgs(FromDos(Q)), Dir, False, O);
    Found := nil;
    if Good then Found := ParseFiles(O, Dir);
    U8Off;
    if Good and (Found = nil) then
    begin
      MessageBox(^C + Tr('No files match', 'Ничего не найдено'), nil, mfInformation + mfOKButton);
      Good := False;
    end;
  until Good;

  U8On;
  Rows := nil;
  SetLength(Rows, Length(Found));
  for I := 0 to High(Found) do
    if IsInside(Found[I], Root) then
    begin
      At := Length(Root) + 1;
      if (At <= Length(Found[I])) and (Found[I][At] = Sep) then Inc(At);
      Rows[I] := ToDos(Copy(Found[I], At, MaxInt));
    end
    else Rows[I] := ToDos(Found[I]);
  U8Off;
  S := Num(Length(Found)) + Tr(' found: ', ' найдено: ') + Q;
  D := New(PToolDlg, Init(' ' + S + ' ', 72, 20, '', Tr('Enter goes to the file', 'Enter - перейти к файлу')));
  D^.Enter_ := tcGoto;
  D^.Button(Tr('~G~o to', '~П~ерейти'), tcGoto, bfDefault);
  D^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  D^.List^.Fill(Rows, 0);
  D^.List^.Select;
  C := Exec_(D);
  At := D^.List^.Focused;
  D^.List^.Rows := nil;
  Dispose(D, Done);
  if (C <> tcGoto) or (At > High(Found)) then Exit;
  U8On;
  S := ToPanel(Found[At]);
  Name := ToPanel(NameOf(Found[At]));
  Good := Exists(Found[At]);
  U8Off;
  if not Good then Fail_(Rows[At] + ^M^C + Tr('is no longer there', 'больше не существует'))
  else if S = '' then Fail_(Tr('The panels cannot show this name', 'Панель не может показать это имя'))
  else GoTo_(P, S, Name);
end;

{ ---- Shift-F12 ---- }

{ ---- Ctrl-F12 ---- }

{ The page under the cursor, or an address, in ELinks. It has the whole screen until it ends. }
procedure CM_WebPage(AFP: Pointer);
var
  P: PFilePanelRoot absolute AFP;
  Dir, Url, Why: AnsiString;
  PF: PFileRec;
  Q: ShortString;
  Args: TStrings_;
  Code: Integer;
begin
  if not Ready(tlWeb) then Exit;
  Url := '';
  U8On;
  Dir := HomeDir;
  if (P^.Drive <> nil) and (P^.Drive^.DriveType in [dtDisk, dtTemp, dtFind, dtList]) then
  begin
    if P^.Drive^.DriveType = dtDisk then Dir := FullPath(FromPanel(P^.DirectoryName), '');
    if (P^.Files <> nil) and (P^.ScrollBar^.Value >= 0) and (P^.ScrollBar^.Value < P^.Files^.Count) then
    begin
      PF := P^.Files^.At(P^.ScrollBar^.Value);
      if (PF <> nil) and (PF^.Owner <> nil) and (PF^.Attr and faDirectory = 0) and IsWebPage(FromPanel(FileRecName(PF))) then
        Url := FileUrl(FullPath(FromPanel(MakeNormName(PF^.Owner^, FileRecName(PF))), ''));
    end;
  end;
  U8Off;
  Q := '';
  while Url = '' do
  begin
    if Ask_(Tr(' Web page ', ' Веб-страница '), Tr('~A~ddress', '~А~дрес'), Q, 200, hsWebAddress) <> cmOK then Exit;
    if Q = '' then Exit;
    U8On;
    Url := WebAddress(FromDos(Q), Dir, Why);
    U8Off;
    if Url = '' then Fail_(Tr(Why, 'Это не адрес. Пример: example.com'));
  end;
  U8On; Args := WebHereArgs(Url); U8Off;
  LeaveScreen;
  U8On; Code := ToolHere(tlWeb, Args, Dir); U8Off;
  ReturnToScreen;
  if Code < 0 then Fail_(Tr('ELinks could not be started', 'Не удалось запустить ELinks'));
end;

procedure CM_Metadata(AFP: Pointer);
var
  P: PFilePanelRoot absolute AFP;
  Files, L: TStrings_;
  M: TMetaRows;
  Rows: TShorts;
  RowOf: array of Integer;
  D: PToolDlg;
  Dir, G, T: AnsiString;
  Title, What, S, Old, Ask: ShortString;
  O: RawByteString;
  I, At: Integer;
  C: Word;
  Lossy, Changed, Again: Boolean;

  function Load: Boolean;
  var
    I: Integer;
  begin
    U8On;
    Result := DoWork(tlExif, MetaReadArgs(Files), Dir, False, O);
    if Result then
    begin
      M := MergeMeta(ParseMeta(O));
      Rows := nil; RowOf := nil;
      G := #0;
      for I := 0 to High(M) do
      begin
        if M[I].Common then T := 'Summary' else T := GroupTitle(M[I].Group);
        if T <> G then
        begin
          G := T;
          SetLength(Rows, Length(Rows) + 1); SetLength(RowOf, Length(Rows));
          if M[I].Common then Rows[High(Rows)] := Tr('Summary', 'Главное') else Rows[High(Rows)] := ToDos(T);
          RowOf[High(RowOf)] := -1;
        end;
        SetLength(Rows, Length(Rows) + 1); SetLength(RowOf, Length(Rows));
        S := Copy(ToDos(M[I].Title), 1, 24);
        while Length(S) < 25 do S := S + ' ';
        if M[I].Value = Differ then S := '  ' + S + Tr('(different values)', '(разные значения)')
        else S := '  ' + S + Copy(ToDos(M[I].Value), 1, 220);
        Rows[High(Rows)] := S;
        RowOf[High(RowOf)] := I;
      end;
    end;
    U8Off;
  end;

  procedure Write_(const Args: TStrings_);
  begin
    { called inside U8On }
    DoWork(tlExif, Args, Dir, True, O);
    Changed := True;
    Again := True;
  end;

begin
  if not Ready(tlExif) then Exit;
  U8On;
  Files := Chosen(P, True);
  if Files = nil then begin U8Off; Exit end;
  Dir := ParentOf(Files[0]);
  What := Describe(Files);
  Title := Tr(' Metadata of ', ' Метаданные: ') + What + ' ';
  U8Off;
  Changed := False;
  if not Load then Exit;
  D := New(PToolDlg, Init(Title, 76, 22, '', Tr('Enter changes a value, Del clears it', 'Enter - изменить, Del - очистить')));
  D^.Enter_ := tcEdit;
  D^.Button(Tr('~E~dit', '~И~зменить'), tcEdit, bfDefault);
  D^.Button(Tr('C~l~ear', '~О~чистить'), tcClear, bfNormal);
  D^.Button(Tr('~R~emove all', 'Удалить ~в~се'), tcStrip, bfNormal);
  D^.Button(Tr('~U~ndo', '~В~ернуть'), tcUndo, bfNormal);
  D^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  At := 1;
  repeat
    D^.List^.Fill(Rows, At);
    D^.List^.Select;
    C := Exec_(D);
    At := D^.List^.Focused;
    Again := False;
    I := -1;
    if At <= High(RowOf) then I := RowOf[At];
    case C of
      tcEdit, tcClear:
        if I >= 0 then
          if not M[I].CanEdit then
            Fail_(Tr('This is read from the file itself and cannot be changed', 'Это свойство самого файла, его нельзя изменить'))
          else if C = tcClear then
          begin
            U8On;
            if M[I].Value <> '' then Write_(MetaSetArgs(Lst_([M[I].Group + ':' + M[I].Name + '=']), Files, True));
            U8Off;
          end
          else begin
            U8On;
            T := M[I].Value;
            if T = Differ then T := '';
            S := ToDosEx(T, Lossy);
            Old := S;
            Ask := ' ' + Copy(ToDos(M[I].Title), 1, 40) + ' ';
            if Pos(', ', T) > 0 then
              if (M[I].Name = 'Keywords') or (M[I].Name = 'Subject') then Ask := Ask + Tr('(separate with commas) ', '(через запятую) ');
            U8Off;
            if Lossy or (Length(S) > 240) then
              Fail_(Tr('This value has text that this screen cannot show. Change it in the GUI',
                       'Это значение нельзя показать целиком. Измените его в графическом режиме'))
            else if (Ask_(Ask, Tr('~V~alue', '~З~начение'), S, 240, 0) = cmOK) and
                    ((S <> Old) or (M[I].Value = Differ)) then
            begin
              U8On;
              Write_(MetaSetArgs(Lst_([M[I].Group + ':' + M[I].Name + '=' + FromDos(S)]), Files, True));
              U8Off;
            end;
          end;
      tcStrip:
        if MessageBox(^C + Tr('Remove everything that can be removed from', 'Удалить все метаданные из') + ^M^C +
                      Plain(Copy(What, 1, 80)) + '?' +
                      ^M^C + Tr('Undo brings it back.', 'Можно вернуть обратно.'),
                      nil, mfConfirmation + mfYesButton + mfNoButton) = cmYes then
        begin U8On; Write_(MetaStripArgs(Files, True)); U8Off end;
      tcUndo:
        begin
          U8On;
          L := nil;
          for I := 0 to High(Files) do if Exists(Files[I] + '_original') then Add_(L, Files[I]);
          if L <> nil then Write_(MetaUndoArgs(L));
          U8Off;
          if L = nil then
            MessageBox(^C + Tr('There is no earlier version to go back to', 'Прежней версии нет'), nil, mfInformation + mfOKButton);
        end;
    end;
    if Again and not Load then C := cmCancel;
  until (C < tcFirst) or (C > tcLast);
  D^.List^.Rows := nil;
  Dispose(D, Done);
  if Changed then RereadDirectory(P^.DirectoryName);
end;

var
  Moving: AnsiString;                    { '' when no tags are at stake }

procedure TagsWillMove(const OldName: ShortString);
begin
  Moving := '';
  U8On;
  try
    { asked now, because the spelling on disk is gone after the rename }
    Moving := FullPath(FromPanel(OldName), '');
    if TagRoot(ParentOf(Moving)) = '' then Moving := '' else Moving := RealCase(Moving);
  except
    Moving := '';
  end;
  U8Off;
end;

procedure TagsMoved(const NewName: ShortString);
begin
  if Moving = '' then Exit;
  U8On;
  try
    KeepTags(Moving, FullPath(FromPanel(NewName), ''));
  except
    { the file was moved; tags are a courtesy }
  end;
  Moving := '';
  U8Off;
end;

{ ---- searching ---- }

var
  FdProc: TProc = nil;
  FdFound: TStrings_;
  FdWhy: ShortString;

function FdReady: Boolean;
begin
  U8On;
  Result := ToolPath(tlFd) <> '';
  U8Off;
end;

function FdStart(const Dir, Query: ShortString; Deep, OneDisk: Boolean): Boolean;
var
  A, B: TStrings_;
  I: Integer;
  R: AnsiString;
begin
  FdStop;
  U8On;
  R := FullPath(FromPanel(Dir), '');
  A := FindArgs(FromDos(Query), R, 0);
  { names with a dot in front are left out here, as they always were }
  B := Lst_(['--exclude=.*']);
  if not Deep then Add_(B, '--max-depth=1');
  if OneDisk then Add_(B, '--one-file-system')
  else if R = '/' then begin Add_(B, '--exclude=/proc'); Add_(B, '--exclude=/sys'); Add_(B, '--exclude=/dev') end;
  for I := 0 to High(A) do Add_(B, A[I]);
  FdProc := TProc.Create;
  Result := ToolStart(FdProc, tlFd, B, R);
  U8Off;
  if not Result then begin FdStop; FdWhy := 'fd could not be started' end;
end;

function FdDone: Boolean;
begin
  if FdProc = nil then Exit(True);
  U8On;
  Result := FdProc.Done;
  TakeFound(FdProc.Out_, FdFound);
  if Result then
  begin
    if (FdFound = nil) and (FdProc.ExitCode > 0) then FdWhy := ToDos(ToolError(FdProc));
    FreeAndNil(FdProc);
  end;
  U8Off;
end;

function FdCount: LongInt;
begin
  Result := Length(FdFound);
end;

function FdName(I: LongInt): ShortString;
begin
  U8On;
  Result := ToPanel(FdFound[I]);
  U8Off;
end;

function FdError: ShortString;
begin
  Result := FdWhy;
end;

procedure FdStop;
begin
  if FdProc <> nil then FreeAndNil(FdProc);
  FdFound := nil;
  FdWhy := '';
end;

end.
