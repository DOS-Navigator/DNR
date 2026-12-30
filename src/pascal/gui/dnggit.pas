{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - Git: what has changed, the history, branches
//
//  What does not depend on how it is drawn: the window (dnggits.inc) and the
//  terminal (GITVIEW.PAS) show the same rows, and beside them the same lines
//  about the row under the cursor. The tool `git` does the work, see
//  tools/bundle/office/src/git.rs; the program git does not have to be there.
//
//  Nothing is lost by one key: what is discarded can be had back, and files
//  that git does not know go to the trash.
//
/////////////////////////////////////////////////////////////////////////}
unit dnggit;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngwin, dngtool, dngspot, dngtext, dngdiff;

type
  TGitPart = (gpChanges, gpHistory, gpBranches);

  { gkHead: the name of a group }
  TGitKind = (gkHead, gkFile, gkCommit, gkBranch, gkAway, gkTag, gkStash);

  { From column A of this row to B of the next one, or, when Ends, from A above to B here }
  TGitWay = record A, B: Integer; Ends: Boolean end;
  TGitWays = array of TGitWay;

  TGitRow = record
    Kind: TGitKind;
    Group: Char;                         { c conflict, s staged, w changed, n new; of a head too }
    Letter: Char;                        { A D M R C T U }
    Title, Sub, Path, Old: AnsiString;   { Path: as git writes it }
    Id, Names: AnsiString;               { of a commit; Names: the branches and tags on it }
    Time: TDateTime;
    Col: Integer;
    Ways: TGitWays;
    Merge, Here: Boolean;                { Here: the branch that one is on }
    Ahead, Behind: Integer;
  end;
  TGitRows = array of TGitRow;

  { glFile: a file of a commit. glGap: equal lines that are left out. glWho: a line of a file, and who wrote it }
  TGitLineKind = (glText, glTitle, glDim, glFile, glSame, glOld, glNew, glGap, glWho, glCommit);
  TGitLine = record
    Kind: TGitLineKind;
    Text, Sub: AnsiString;
    L, R: Integer;                       { numbers of lines, 0: none }
    Row: Integer;                        { in Cmp }
    Letter: Char;
    Path, Old, Id: AnsiString;
    Plus, Minus: Integer;
    Parts: TParts;                       { what differs in it }
  end;
  TGitLines = array of TGitLine;

  { What the user has to decide or say before it goes on }
  TGitWant = (gwNothing, gwWho, gwUnmerged, gwRemote, gwNoRepo);

  { What can be done, for the menu and the keys }
  TGitAct = (acNone, acStage, acStageAll, acCommit, acCompare, acView, acEdit, acDiscard, acUndo, acOurs, acTheirs, acSwitch, acMerge, acUnstash, acBranch,
             acTag, acRename, acDrop, acPick, acRevert, acHistory, acBlame, acFind, acAll, acCopyId, acPull, acPush, acFetch, acStash, acAbort);

  { What a key means: it has none, it was done, Act is to be done, the menu, the page is left }
  TGitKeyed = (gyNo, gyDone, gyAct, gyMenu, gyClose);

  TGitAsk = (gaNothing, gaAbout, gaStatus, gaLog, gaMore, gaBranches, gaTextA, gaTextB, gaShow, gaBranchLog, gaBlame, gaLast,
             gaDo, gaCommit, gaDiscard, gaMerge, gaNet, gaOpenA, gaOpenB);

  TGit = class(TTalk)
  private
    Q: array of record What: TGitAsk; W: TStrings_; Tag: AnsiString end;
    Doing: TGitAsk;
    DoingTag, DoingVerb: AnsiString;
    Keep: array[TGitPart] of record Rows: TGitRows; Cur, Top: Integer; Loaded: Boolean end;
    StatusWas, AboutWas: RawByteString;
    LookAt, AskedAt, Cost: QWord;        { when to look again, and how long the last look took }
    PaneOf, PaneAsk: AnsiString;         { what Pane is about; what was asked for }
    TextA: RawByteString;
    Next: TCompare;                      { to be opened }
    Lost: array of record Path, Blob: AnsiString; Text: RawByteString; Whole: Boolean end;
    LostNow: Integer;
    Again: TStrings_;                    { a commit that waits for the name of the user }
    Fresh: Boolean;                      { the first look }
    WantRow: AnsiString;                 { the cursor goes there once it has come }
    procedure Ask(What: TGitAsk; const W: array of AnsiString; const Tag: AnsiString = '');
    procedure Came;
    procedure Failed;
    procedure FillStatus;
    procedure FillLog(More_: Boolean);
    procedure FillBranches;
    procedure MakeDiff;
    procedure MakeShow;
    procedure MakeBlame;
    procedure MakeBranchLog;
    function  PaneKey: AnsiString;
    procedure PaneFor;
    procedure SetPane(const L: TGitLines; const Of_: AnsiString);
    procedure Act_(const Verb: AnsiString; const W: array of AnsiString; const Said_: AnsiString = '');
    function  RowKey(const R: TGitRow): AnsiString;
    function  Full(const P: AnsiString): AnsiString;
    procedure Reask;
  public
    Folder: AnsiString;                  { where it was opened }
    Root, Branch, Head, Upstream, State, UserName, UserMail: AnsiString;
    Ahead, Behind, Stashes, Remotes: Integer;
    Known, NoRepo: Boolean;
    Part: TGitPart;
    Rows: TGitRows;
    Cur, Top: Integer;
    Loaded, More: Boolean;               { More: the history goes on }
    Lanes: Integer;                      { so many columns has the picture of the history }
    Find, OnlyPath, Ref: AnsiString;     { what narrows the history. Ref: '' the branch one is on, '*' all }
    Pane: TGitLines;
    PCur, PTop, PWide: Integer;          { PWide: so many letters fit }
    InPane: Boolean;                     { the keys are for the lines at the right }
    Blame_: AnsiString;                  { the file whose lines are told apart by who wrote them }
    Cmp: TCompare;                       { what Pane shows when it is a difference }
    Watched: Boolean;
    Say_, Error: AnsiString;
    Want: TGitWant;
    WantText: AnsiString;
    Opened: TCompare;                    { to be shown by whoever has asked for it, who owns it then }
    OpenFile_: AnsiString;               { a file to be opened, in the editor }
    LastText: AnsiString;                { the words of the last commit, once they have come }
    LastCame: Boolean;
    constructor Create(const AFolder: AnsiString);
    destructor Destroy; override;
    function  Tick: Boolean;
    procedure Arrive;
    procedure Go(P: TGitPart);
    procedure Refresh_;
    procedure Step(N: Integer);
    procedure GoRow(I: Integer);
    procedure PaneStep(N: Integer);
    function  Now_: Integer;
    function  Working: Boolean;
    function  Slow: Boolean;             { it talks to a server }
    procedure Settle;
    function  Progress: AnsiString;
    function  Summary: AnsiString;       { main, 2 to send, 1 to fetch }
    function  Count(G: Char): Integer;
    { changes }
    procedure Toggle;                    { stage, or take back }
    procedure ToggleAll;
    procedure Commit(const Text: AnsiString; Amend: Boolean);
    procedure AskLast;
    procedure SetWho(const AName, AMail: AnsiString);
    function  CanDiscard(out What: AnsiString): Boolean;
    procedure Discard;
    procedure UndoDiscard;
    procedure TakeSide(Ours: Boolean);
    procedure Abort_;
    procedure Compare;                   { opens the two versions side by side }
    procedure EditIt;
    function  FileHere: AnsiString;      { the file under the cursor, on the disk; '' when there is none }
    function  FileOfRow(I: Integer): AnsiString;
    { '' when it makes no sense now }
    function  ActTitle(A: TGitAct): AnsiString;
    { So many rows of the list and of the lines beside it can be seen }
    function  Key(K: Word; M: Byte; ListH, PaneH: Integer; out Act: TGitAct): TGitKeyed;
    procedure Typed(const S: AnsiString);
    function  HasMarks: Boolean;         { the file has the lines that git puts around both sides of a conflict }
    { history }
    procedure Narrow(const Words: AnsiString);
    procedure HistoryOf(const F: AnsiString);
    procedure WhoWrote;
    procedure GoCommit(const Id: AnsiString);   { to it, in the history }
    function  CommitHere: AnsiString;
    procedure Pick;
    procedure Revert;
    { branches }
    procedure Switch(const N: AnsiString);
    procedure NewBranch(const N: AnsiString);
    procedure NewTag(const N: AnsiString);
    procedure RenameTo(const N: AnsiString);
    procedure Drop(Anyway: Boolean);
    procedure Merge;
    procedure Stash(const N: AnsiString);
    procedure Unstash;
    { others }
    procedure Fetch;
    procedure Pull;
    procedure Push;
    procedure SetRemote(const Url: AnsiString);
    procedure Init;
    procedure CloneFrom(const Url: AnsiString);
  end;

function  GitTitle(P: TGitPart): AnsiString;
{ How long ago or when }
function  GitWhen(T: TDateTime): AnsiString;
{ Whether this folder, or one above it, is a repository }
function  GitFolder(const P: AnsiString): AnsiString;
{ The name of the folder for what is copied from this address }
function  GitCloneName(const Url: AnsiString): AnsiString;
{ What a branch or a tag may be called }
function  GitName(const S: AnsiString): AnsiString;

const
  GitKeys: array[TGitAct] of record K: Word; M: Byte end = (
    (K: 0; M: 0), (K: kkSpace; M: 0), (K: Ord('A'); M: kmCtrl), (K: kkF2; M: 0), (K: kkEnter; M: 0), (K: kkF3; M: 0), (K: kkF4; M: 0), (K: kkF8; M: 0),
    (K: Ord('Z'); M: kmCtrl), (K: 0; M: 0), (K: 0; M: 0), (K: kkEnter; M: 0), (K: 0; M: 0), (K: kkEnter; M: 0), (K: Ord('N'); M: kmCtrl),
    (K: Ord('T'); M: kmCtrl), (K: kkF2; M: 0), (K: kkF8; M: 0), (K: 0; M: 0), (K: 0; M: 0), (K: Ord('H'); M: kmCtrl), (K: Ord('B'); M: kmCtrl), (K: kkF7; M: 0),
    (K: Ord('L'); M: kmCtrl), (K: Ord('C'); M: kmCtrl), (K: kkF5; M: 0), (K: kkF6; M: 0), (K: kkF5; M: kmShift), (K: 0; M: 0), (K: 0; M: 0));

implementation

uses SysUtils, Math, dngday;

const
  AtOnce = 300;                          { so many commits are asked for }
  MostText = 4 shl 20;
  MostLines = 6000;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function GitTitle(P: TGitPart): AnsiString;
begin
  case P of
    gpChanges: Result := T('Changes', 'Изменения');
    gpHistory: Result := T('History', 'История');
  else Result := T('Branches', 'Ветки');
  end;
end;

function GitWhen(T: TDateTime): AnsiString;
var
  M: AnsiString;
begin
  if T = 0 then Exit('');
  if Trunc(T) = Trunc(SysUtils.Now) then Exit(ClockText(T));
  M := MonthTitle(T);
  M := Copy(M, 1, Pos(' ', M) - 1);
  if SpotRu then M := Copy(M, 1, 6) else M := Copy(M, 1, 3);
  Result := FormatDateTime('d', T) + ' ' + M;
  if FormatDateTime('yyyy', T) <> FormatDateTime('yyyy', SysUtils.Now) then Result := Result + ' ' + FormatDateTime('yyyy', T);
end;

function GitFolder(const P: AnsiString): AnsiString;
begin
  Result := P;
  while (Result <> '') and not Exists(JoinPath(Result, '.git')) do Result := ParentOf(Result);
end;

function PutText(const Root, Path: AnsiString; const Text: RawByteString): AnsiString;
var
  X: TTalk;
  T0: QWord;
begin
  X := TTalk.Create;
  try
    X.Open(tlGit, Lst_([Root]));
    if X.Send(Lst_(['put', Path, Text])) then
    begin
      T0 := NowMs;
      while X.Busy and (NowMs - T0 < 20000) do begin X.Poll; Sleep(2) end;
    end;
    if X.Good then Result := ''
    else if X.Busy then Result := T('Git does not answer.', 'Git не отвечает.')
    else Result := TalkWhy(X.Code, X.Why);
  finally
    X.Free;
  end;
end;

{ What one can read is not cut in the middle of a letter }
function Wrapped(const S: AnsiString; W: Integer): TStrings_;
var
  L: AnsiString;
  I, N, Sp: Integer;
begin
  Result := nil;
  if W < 20 then W := 20;
  L := S;
  repeat
    I := 0; N := 0; Sp := 0;
    while (I < Length(L)) and (N < W) do begin if L[I + 1] = ' ' then Sp := I; I := NextCh(L, I); Inc(N) end;
    if I >= Length(L) then begin SetLength(Result, Length(Result) + 1); Result[High(Result)] := L; Exit end;
    if (L[I + 1] <> ' ') and (Sp > 0) then I := Sp;
    SetLength(Result, Length(Result) + 1); Result[High(Result)] := Copy(L, 1, I);
    System.Delete(L, 1, I);
    while (L <> '') and (L[1] = ' ') do System.Delete(L, 1, 1);
  until L = '';
end;

procedure AddLine(var L: TGitLines; K: TGitLineKind; const S: AnsiString; const Sub: AnsiString = '');
begin
  SetLength(L, Length(L) + 1);
  with L[High(L)] do
  begin
    Kind := K; Text := S; Row := -1; Letter := ' ';
  end;
  L[High(L)].Sub := Sub;
end;

constructor TGit.Create(const AFolder: AnsiString);
begin
  Folder := AFolder;
  Open(tlGit, Lst_([AFolder]));
  PWide := 70;
  Fresh := True;
  DiffPut := @PutText;
end;

destructor TGit.Destroy;
begin
  if Opened <> Next then Next.Free;
  Opened.Free;
  Cmp.Free;
  inherited Destroy;
end;

{ ===== asking =========================================================== }

procedure TGit.Ask(What: TGitAsk; const W: array of AnsiString; const Tag: AnsiString);
var
  I, N: Integer;
begin
  { an older question of this kind is not of interest any more }
  if What < gaDo then
  begin
    N := 0;
    for I := 0 to High(Q) do if Q[I].What <> What then begin Q[N] := Q[I]; Inc(N) end;
    SetLength(Q, N);
  end;
  SetLength(Q, Length(Q) + 1);
  Q[High(Q)].What := What;
  Q[High(Q)].Tag := Tag;
  SetLength(Q[High(Q)].W, Length(W));
  for I := 0 to High(W) do Q[High(Q)].W[I] := W[I];
end;

{ What the part on the screen needs }
procedure TGit.Reask;
begin
  Ask(gaAbout, ['about']);
  case Part of
    gpChanges: Ask(gaStatus, ['status']);
    gpHistory: Ask(gaLog, ['log', '0', IntToStr(Max(AtOnce, Length(Rows))), Ref, OnlyPath, Find], Ref + #9 + OnlyPath + #9 + Find);
    gpBranches: Ask(gaBranches, ['branches']);
  end;
end;

procedure TGit.Refresh_;
begin
  { an empty status is one, too: nothing has changed }
  StatusWas := #1; AboutWas := '';
  PaneOf := ''; PaneAsk := '';
  Reask;
end;

procedure TGit.Arrive;
begin
  Error := ''; Want := gwNothing;
  LookAt := 0;
  Reask;
end;

procedure TGit.Go(P: TGitPart);
begin
  if P = Part then Exit;
  Keep[Part].Rows := Rows; Keep[Part].Cur := Cur; Keep[Part].Top := Top; Keep[Part].Loaded := Loaded;
  Part := P;
  Rows := Keep[P].Rows; Cur := Keep[P].Cur; Top := Keep[P].Top; Loaded := Keep[P].Loaded;
  InPane := False;
  Blame_ := '';
  Pane := nil; PaneOf := ''; PaneAsk := ''; PCur := 0; PTop := 0;
  Reask;
end;

function TGit.Working: Boolean;
begin
  Result := Busy or (Q <> nil) or Known and (PaneOf <> PaneKey);
end;

function TGit.Slow: Boolean;
begin
  Result := Busy and (Doing = gaNet);
end;

procedure TGit.Settle;
var
  T0: QWord;
begin
  T0 := NowMs;
  while (Busy or (Q <> nil)) and (AskKind = '') and not Slow and (NowMs - T0 < 3000) do begin Tick; Sleep(2) end;
end;

function TGit.Progress: AnsiString;
begin
  Result := '';
  if not Slow then Exit;
  case DoingVerb of
    'push': Result := T('Sending', 'Отправляю');
    'clone': Result := T('Copying the repository', 'Копирую репозиторий');
  else Result := T('Fetching', 'Получаю');
  end;
  if FilesTotal > 0 then Result := Result + ' ' + IntToStr(FilesDone) + T(' of ', ' из ') + IntToStr(FilesTotal);
end;

function TGit.Summary: AnsiString;
begin
  if Branch = '' then
  begin
    if Head = '' then Exit('');
    Result := T('not on a branch, ', 'вне ветки, ') + Copy(Head, 1, 8);
  end
  else Result := Branch;
  case State of
    'merge': Result := Result + T(', in a merge', ', идёт слияние');
    'pick', 'revert': Result := Result + T(', a commit is being applied', ', переносится коммит');
    'rebase': Result := Result + T(', in a rebase', ', идёт rebase');
    '': ;
  else Result := Result + ', ' + State;
  end;
  if Ahead > 0 then Result := Result + ', ' + IntToStr(Ahead) + T(' to send', ' к отправке');
  if Behind > 0 then Result := Result + ', ' + IntToStr(Behind) + T(' to pull', ' к получению');
end;

function TGit.Count(G: Char): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(Rows) do if (Rows[I].Kind = gkFile) and (Rows[I].Group = G) then Inc(Result);
end;

function TGit.Tick: Boolean;
begin
  Result := False;
  if Busy then
  begin
    Poll;
    if Busy then Exit(Slow and (FilesDone > 0));
    Result := True;
    if Good then Came else Failed;
    Doing := gaNothing;
  end;
  if (Q = nil) and Known then PaneFor;
  { another program may have changed something }
  if (Q = nil) and Watched and Known and (Part = gpChanges) and (NowMs > LookAt) then
  begin
    LookAt := NowMs + 60000;
    Ask(gaAbout, ['about']);
    Ask(gaStatus, ['status']);
  end;
  if (Q <> nil) and not Busy then
  begin
    Doing := Q[0].What; DoingTag := Q[0].Tag; DoingVerb := Q[0].W[0];
    AskedAt := NowMs;
    if not Send(Q[0].W) then begin Q := nil; Failed; Doing := gaNothing; Result := True end
    else System.Delete(Q, 0, 1);
  end;
end;

procedure TGit.Failed;
var
  Net: Boolean;
begin
  Net := Doing = gaNet;
  if Doing in [gaTextA, gaTextB, gaShow, gaBranchLog, gaBlame] then
  begin
    { said where it would have been shown }
    Pane := nil;
    if Code <> 'stopped' then AddLine(Pane, glDim, TalkWhy(Code, Why));
    PaneOf := PaneAsk; PCur := 0; PTop := 0;
    if Doing = gaBlame then Blame_ := '';
    Exit;
  end;
  if Doing in [gaOpenA, gaOpenB] then FreeAndNil(Next);
  Loaded := True;
  { what was to follow makes no sense any more }
  if Doing >= gaDo then Q := nil;
  case Code of
    'norepo': begin NoRepo := True; Known := False; Rows := nil; Pane := nil; Want := gwNoRepo; Q := nil; Exit end;
    'owner': begin NoRepo := True; Error := T('This folder belongs to somebody else, so git does not trust it', 'Папка принадлежит другому пользователю, git ей не доверяет') end;
    'nobody': begin Want := gwWho; Exit end;
    'unmerged': begin Want := gwUnmerged; WantText := Why; Exit end;
    'noremote': begin Want := gwRemote; Exit end;
    'stopped': begin if Net then Say_ := T('Stopped', 'Остановлено') end;
    'nothing':
      if DoingVerb = 'commit' then Error := T('Nothing is staged. Space stages a file', 'Ничего не подготовлено. Пробел готовит файл')
      else if DoingVerb = 'push' then Error := T('There is no commit yet', 'Коммитов ещё нет')
      else Error := T('There are no changes to put away', 'Нет изменений, которые можно отложить');
    'notext': Error := T('Say what was changed', 'Напишите, что изменено');
    'conflicts': Error := T('First solve the conflicts', 'Сначала разрешите конфликты');
    'busy': Error := T('First finish or give up what has begun', 'Сначала завершите или отмените начатое');
    'changes': Error := T('Files that you have changed would be overwritten. Commit them or put them away first', 'Будут перезаписаны изменённые вами файлы. Сначала сохраните их в коммите или отложите');
    'behind': Error := T('The server has something new. Pull first', 'На сервере есть новое. Сначала получите его');
    'refused': Error := T('The server has refused it: ', 'Сервер отказал: ') + Why;
    'login', 'auth': Error := T('The server does not let you in', 'Сервер вас не впускает');
    'notallowed': Error := T('You may not do this there', 'Там вам это не разрешено');
    'noupstream': Error := T('This branch is not on a server yet. Push it first', 'Этой ветки ещё нет на сервере. Сначала отправьте её');
    'nobranch': Error := T('You are not on a branch', 'Вы не на ветке');
    'ismerge': Error := T('This is a merge, which cannot be applied once more or taken back here', 'Это слияние, здесь его нельзя повторить или отменить');
    'nogit': Error := T('This repository uses hooks, signatures or filters. That needs the program git, which is not installed', 'Репозиторий использует хуки, подписи или фильтры. Для этого нужна программа git, а она не установлена');
    'git': Error := T('git says: ', 'git сообщает: ') + StringReplace(Why, #10, ' ', [rfReplaceAll]);
    'name': Error := T('This is no good name for it', 'Такое имя не подходит');
    'exists': Error := T('There is one with this name', 'Такое имя уже есть');
    'nothere': Error := T('There is no repository at this address', 'По этому адресу нет репозитория');
    'address': Error := T('dn cannot reach such an address', 'dn не работает с такими адресами');
    'locked': Error := T('Another program is working with this repository', 'С этим репозиторием работает другая программа');
  else Error := TalkWhy(Code, Why);
  end;
  if (Doing >= gaDo) and (Q = nil) then Reask;
end;

procedure TGit.Came;
var
  W: TStrings_;
  From, I: Integer;
  S: AnsiString;
begin
  From := 1;
  case Doing of
    gaAbout:
      begin
        if (Body = AboutWas) or not TakeRow(Body, From, W) or (Length(W) < 11) then Exit;
        if (AboutWas <> '') and (Part <> gpChanges) then Reask;
        AboutWas := Body;
        Root := StringReplace(W[0], '/', SepOf(Folder), [rfReplaceAll]); Branch := W[1];
        { the commit that one was on is not the last one any more }
        if (Head <> '') and (Head <> W[2]) then begin Keep[gpHistory].Loaded := False; if Part <> gpChanges then begin PaneOf := ''; PaneAsk := '' end end;
        Head := W[2]; Upstream := W[3];
        Ahead := StrToIntDef(W[4], 0); Behind := StrToIntDef(W[5], 0);
        State := W[6]; UserName := W[7]; UserMail := W[8];
        Stashes := StrToIntDef(W[9], 0); Remotes := StrToIntDef(W[10], 0);
        Known := True; NoRepo := False;
      end;
    gaStatus:
      begin
        Cost := NowMs - AskedAt;
        LookAt := NowMs + Max(2500, Cost * 20);
        if Part = gpChanges then FillStatus;
        Fresh := False;
      end;
    gaLog, gaMore: if (Part = gpHistory) and (DoingTag = Ref + #9 + OnlyPath + #9 + Find) then FillLog(Doing = gaMore);
    gaBranches: if Part = gpBranches then FillBranches;
    gaTextA: TextA := Body;
    gaTextB: if DoingTag = PaneAsk then MakeDiff;
    gaShow: if DoingTag = PaneAsk then MakeShow;
    gaBranchLog: if DoingTag = PaneAsk then MakeBranchLog;
    gaBlame: if DoingTag = PaneAsk then MakeBlame;
    gaLast: if TakeRow(Body, From, W) and (Length(W) > 5) then begin LastText := W[5]; LastCame := True end;
    gaOpenA: TextA := Body;
    gaOpenB:
      if Next <> nil then
      begin
        { DoingTag: the names of both sides }
        W := nil;
        I := Pos(#9, DoingTag);
        S := Copy(DoingTag, I + 1, MaxInt);
        { the other side is a file }
        if S = '' then TextA := Body;
        Next.SetText(0, Copy(DoingTag, 1, I - 1), TextA);
        if S <> '' then Next.SetText(1, S, Body);
        if Next.PutSide >= 0 then Next.Fixed[Next.PutSide] := False;
        S := Next.Root;
        for I := 0 to 1 do if (S <> '') and Next.Doc[I].IsBinary then S := '';
        if S = '' then begin Error := T('This is not a text', 'Это не текст'); FreeAndNil(Next); Exit end;
        Next.Make;
        if Next.Hunks <> nil then begin Next.Cur := -1; Next.Next_(1) end;
        Opened.Free;
        Opened := Next; Next := nil;
      end;
    gaCommit:
      begin
        Say_ := T('Committed', 'Коммит создан');
        Again := nil; LastText := '';
        Refresh_;
      end;
    gaDiscard:
      begin
        Inc(LostNow);
        while TakeRow(Body, From, W) do
          if Length(W) > 1 then
          begin
            SetLength(Lost, Length(Lost) + 1);
            Lost[High(Lost)].Path := W[0]; Lost[High(Lost)].Blob := W[1]; Lost[High(Lost)].Whole := LostNow and 1 = 0;
            Lost[High(Lost)].Text := '';
          end;
        Say_ := T('Discarded. Ctrl+Z brings it back', 'Отменено. Ctrl+Z вернёт');
        Refresh_;
      end;
    gaMerge, gaNet, gaDo:
      begin
        S := '';
        if TakeRow(Body, From, W) then S := W[0];
        if DoingTag <> '' then Say_ := DoingTag;
        if (Doing = gaMerge) or (DoingVerb = 'pull') then
          case S of
            'same': Say_ := T('Nothing new', 'Ничего нового');
            'conflicts':
              begin
                Error := T('Both sides have changed the same lines. Solve the conflicts, then commit', 'Обе стороны изменили одни и те же строки. Разрешите конфликты и сделайте коммит');
                Say_ := '';
                Go(gpChanges);
              end;
          end;
        Keep[gpHistory].Loaded := False;
        if Q = nil then Refresh_;
      end;
  end;
end;

{ ===== rows ============================================================= }

function TGit.RowKey(const R: TGitRow): AnsiString;
begin
  Result := Chr(Ord('A') + Ord(R.Kind)) + R.Group + #9;
  case R.Kind of
    gkFile: Result := Result + R.Path;
    gkCommit: Result := Result + R.Id;
  else Result := Result + R.Title;
  end;
end;

function TGit.Full(const P: AnsiString): AnsiString;
begin
  Result := P;
  if (Result <> '') and (Result[Length(Result)] = '/') then SetLength(Result, Length(Result) - 1);
  Result := JoinPath(Root, StringReplace(Result, '/', SepOf(Root), [rfReplaceAll]));
end;

procedure TGit.FillStatus;
const
  Order: array[0..3] of Char = ('c', 's', 'w', 'n');
var
  W: TStrings_;
  From, I, N: Integer;
  R, H: TGitRow;
  Was: AnsiString;
  Last: Char;
begin
  if Loaded and (Body = StatusWas) then Exit;
  StatusWas := Body;
  Was := '';
  if (Cur >= 0) and (Cur <= High(Rows)) then Was := RowKey(Rows[Cur]);
  Rows := nil; N := 0;
  Last := #0;
  From := 1;
  while TakeRow(Body, From, W) do
  begin
    if (Length(W) < 4) or (W[0] = '') or (W[1] = '') then Continue;
    R := Default(TGitRow);
    R.Kind := gkFile; R.Group := W[0][1]; R.Letter := W[1][1]; R.Path := W[2]; R.Old := W[3];
    if N + 2 > Length(Rows) then SetLength(Rows, N * 2 + 32);
    if R.Group <> Last then
    begin
      H := Default(TGitRow);
      H.Kind := gkHead; H.Group := R.Group;
      case R.Group of
        'c': begin H.Title := T('In conflict', 'В конфликте'); H.Sub := T('both sides have changed them', 'изменены с обеих сторон') end;
        's': begin H.Title := T('Staged', 'Подготовлено'); H.Sub := T('goes into the next commit', 'войдёт в следующий коммит') end;
        'w': H.Title := T('Changed', 'Изменено');
      else begin H.Title := T('New', 'Новые'); H.Sub := T('git does not know them yet', 'git их ещё не знает') end;
      end;
      Rows[N] := H; Inc(N);
      Last := R.Group;
    end;
    R.Title := R.Path;
    if R.Title[Length(R.Title)] = '/' then SetLength(R.Title, Length(R.Title) - 1);
    I := Length(R.Title);
    while (I > 0) and (R.Title[I] <> '/') do Dec(I);
    R.Sub := Copy(R.Title, 1, I - 1);
    System.Delete(R.Title, 1, I);
    if R.Old <> '' then begin if R.Sub <> '' then R.Sub := R.Sub + ', '; R.Sub := R.Sub + T('was ', 'был ') + R.Old end;
    Rows[N] := R; Inc(N);
  end;
  SetLength(Rows, N);
  Loaded := True;
  { its file, or what is in its place now }
  for I := 0 to High(Rows) do if RowKey(Rows[I]) = Was then begin Cur := I; Was := #0; Break end;
  if Cur > High(Rows) then Cur := High(Rows);
  if Fresh or (Cur < 0) then Cur := 0;
  GoRow(Cur);
  { the same row may have other lines now }
  PaneOf := ''; PaneAsk := '';
end;

procedure TGit.FillLog(More_: Boolean);
var
  W: TStrings_;
  From, I, N, First: Integer;
  R: TGitRow;
  Was, S, X: AnsiString;
begin
  Was := WantRow;
  if (Was = '') and (Cur >= 0) and (Cur <= High(Rows)) then Was := RowKey(Rows[Cur]);
  if not More_ then Rows := nil;
  N := Length(Rows); First := N;
  From := 1;
  while TakeRow(Body, From, W) do
  begin
    if Length(W) < 8 then Continue;
    R := Default(TGitRow);
    R.Kind := gkCommit; R.Group := ' ';
    R.Id := W[0]; R.Time := LocalOf(StrToInt64Def(W[1], 0)); R.Sub := W[2]; R.Title := W[3]; R.Names := W[4];
    R.Col := StrToIntDef(W[5], 0); R.Merge := StrToIntDef(W[7], 0) > 1;
    R.Here := R.Id = Head;
    S := W[6];
    while S <> '' do
    begin
      I := Pos(',', S);
      if I = 0 then I := Length(S) + 1;
      X := Copy(S, 1, I - 1);
      System.Delete(S, 1, I);
      SetLength(R.Ways, Length(R.Ways) + 1);
      I := Pos('>', X) + Pos('<', X);
      with R.Ways[High(R.Ways)] do begin A := StrToIntDef(Copy(X, 1, I - 1), 0); B := StrToIntDef(Copy(X, I + 1, 9), 0); Ends := X[I] = '<' end;
    end;
    if N > High(Rows) then SetLength(Rows, N * 2 + 64);
    Rows[N] := R; Inc(N);
  end;
  SetLength(Rows, N);
  More := N - First >= AtOnce;
  Lanes := 0;
  if (OnlyPath = '') and (Find = '') then
    for I := 0 to High(Rows) do Lanes := Max(Lanes, Rows[I].Col + 1);
  Loaded := True;
  if Was <> '' then for I := 0 to High(Rows) do if RowKey(Rows[I]) = Was then begin Cur := I; Break end;
  WantRow := '';
  GoRow(Cur);
end;

procedure TGit.FillBranches;
var
  W: TStrings_;
  From, I, N: Integer;
  R, H: TGitRow;
  Was: AnsiString;
  Last: Char;
begin
  Was := WantRow;
  if (Was = '') and (Cur >= 0) and (Cur <= High(Rows)) then Was := RowKey(Rows[Cur]);
  Rows := nil; N := 0; Last := #0;
  From := 1;
  while TakeRow(Body, From, W) do
  begin
    if (Length(W) < 9) or (W[0] = '') then Continue;
    R := Default(TGitRow);
    case W[0][1] of
      'l': R.Kind := gkBranch;
      'r': R.Kind := gkAway;
      't': R.Kind := gkTag;
    else R.Kind := gkStash;
    end;
    R.Group := W[0][1];
    R.Title := W[1]; R.Id := W[2]; R.Time := LocalOf(StrToInt64Def(W[3], 0)); R.Sub := W[4];
    R.Here := W[5] = '1'; R.Names := W[6];
    R.Ahead := StrToIntDef(W[7], 0); R.Behind := StrToIntDef(W[8], 0);
    if R.Kind = gkStash then begin R.Old := W[1]; R.Title := W[4]; R.Sub := '' end;
    if N + 2 > Length(Rows) then SetLength(Rows, N * 2 + 32);
    if R.Group <> Last then
    begin
      H := Default(TGitRow);
      H.Kind := gkHead; H.Group := R.Group;
      case R.Kind of
        gkBranch: H.Title := T('Branches here', 'Ветки здесь');
        gkAway: H.Title := T('Branches on servers', 'Ветки на серверах');
        gkTag: H.Title := T('Tags', 'Метки');
      else H.Title := T('Put away', 'Отложено');
      end;
      Rows[N] := H; Inc(N);
      Last := R.Group;
    end;
    Rows[N] := R; Inc(N);
  end;
  SetLength(Rows, N);
  Loaded := True;
  if Was <> '' then for I := 0 to High(Rows) do if RowKey(Rows[I]) = Was then begin Cur := I; Break end;
  WantRow := '';
  GoRow(Cur);
end;

function TGit.Now_: Integer;
begin
  if (Cur >= 0) and (Cur <= High(Rows)) and (Rows[Cur].Kind <> gkHead) then Result := Cur else Result := -1;
end;

procedure TGit.GoRow(I: Integer);
begin
  if I > High(Rows) then I := High(Rows);
  if I < 0 then I := 0;
  Cur := I;
  { the cursor does not stay on the name of a group }
  if (Cur <= High(Rows)) and (Rows[Cur].Kind = gkHead) then Inc(Cur);
  if Cur > High(Rows) then Cur := High(Rows);
  if Cur < 0 then Cur := 0;
  if More and (Part = gpHistory) and (Cur > Length(Rows) - 60) then
  begin
    More := False;
    Ask(gaMore, ['log', IntToStr(Length(Rows)), IntToStr(AtOnce), Ref, OnlyPath, Find], Ref + #9 + OnlyPath + #9 + Find);
  end;
end;

procedure TGit.Step(N: Integer);
var
  I: Integer;
begin
  I := Cur + N;
  if (N < 0) and (I > 0) and (I <= High(Rows)) and (Rows[I].Kind = gkHead) then Dec(I);
  if (N < 0) and (I <= 0) then begin Top := 0; I := 0 end;
  GoRow(I);
end;

{ ===== the lines at the right =========================================== }

procedure TGit.SetPane(const L: TGitLines; const Of_: AnsiString);
begin
  Pane := L;
  PaneOf := Of_;
  if PCur > High(Pane) then PCur := High(Pane);
  if PCur < 0 then PCur := 0;
  if PTop > PCur then PTop := PCur;
end;

function TGit.PaneKey: AnsiString;
begin
  if Blame_ <> '' then Result := 'blame'#9 + Blame_
  else if Now_ < 0 then Result := ''
  else Result := RowKey(Rows[Cur]) + #9 + Rows[Cur].Letter + Rows[Cur].Id;
end;

{ Asks for what belongs to the row under the cursor }
procedure TGit.PaneFor;
var
  K, A, B_: AnsiString;
  R: TGitRow;
  D: TDoc;
begin
  K := PaneKey;
  if K = PaneAsk then Exit;
  { another row begins at its first line }
  if (PaneAsk <> '') or (PaneOf = '') and (Pane = nil) then begin PCur := 0; PTop := 0 end;
  PaneAsk := K;
  if K = '' then begin Pane := nil; PaneOf := ''; InPane := False; Exit end;
  if Blame_ <> '' then begin Ask(gaBlame, ['blame', Blame_], K); Exit end;
  R := Rows[Cur];
  case R.Kind of
    gkCommit, gkStash: Ask(gaShow, ['show', R.Id], K);
    gkBranch, gkAway, gkTag: Ask(gaBranchLog, ['log', '0', '60', R.Id, '', ''], K);
    gkFile:
      begin
        if R.Path[Length(R.Path)] = '/' then begin Pane := nil; AddLine(Pane, glDim, T('A folder that git does not know yet', 'Папка, которую git ещё не знает')); SetPane(Pane, K); Exit end;
        A := R.Path; if R.Old <> '' then A := R.Old;
        case R.Group of
          's': begin Ask(gaTextA, ['text', 'HEAD', A], K); Ask(gaTextB, ['text', 'index', R.Path], K) end;
          'c': begin Ask(gaTextA, ['text', 'ours', R.Path], K); Ask(gaTextB, ['text', 'theirs', R.Path], K) end;
        else begin
          { the file is on the disk }
          D := TDoc.Create;
          try
            B_ := '';
            if R.Letter <> 'D' then if D.Load(Full(R.Path), MostText) then B_ := D.Raw;
          finally
            D.Free;
          end;
          if R.Group = 'n' then begin TextA := ''; Body := B_; MakeDiff end
          else Ask(gaTextB, ['text', 'index', A], K);
        end;
        end;
      end;
  end;
end;

procedure TGit.MakeDiff;
var
  L: TGitLines;
  I, J, N, Plus_, Minus_: Integer;
  R: TGitRow;
  PL, PR: TParts;
  A, B_: RawByteString;
  D: TDoc;

  procedure Put(K: TGitLineKind; ARow, AL, AR: Integer; const P: TParts);
  begin
    if N > High(L) then SetLength(L, N * 2 + 64);
    with L[N] do
    begin
      Kind := K; Row := ARow; L := AL + 1; R := AR + 1; Parts := P; Letter := ' ';
      if AR >= 0 then Text := Cmp.Doc[1].Lines[AR] else if AL >= 0 then Text := Cmp.Doc[0].Lines[AL] else Text := '';
    end;
    Inc(N);
  end;

begin
  R := Rows[Cur];
  A := TextA; B_ := Body;
  if (R.Group = 'w') and (Doing = gaTextB) then
  begin
    A := Body; B_ := '';
    D := TDoc.Create;
    if R.Letter <> 'D' then if D.Load(Full(R.Path), MostText) then B_ := D.Raw;
    D.Free;
  end;
  L := nil;
  FreeAndNil(Cmp);
  Cmp := TCompare.Create;
  Cmp.SetText(0, R.Path, A);
  Cmp.SetText(1, R.Path, B_);
  if (Length(A) >= MostText) or (Length(B_) >= MostText) or Cmp.Doc[0].IsBinary or Cmp.Doc[1].IsBinary then
  begin
    AddLine(L, glDim, T('No text, or too long: ', 'Не текст или слишком длинный: ') + HumanSize(Length(A)) + ' > ' + HumanSize(Length(B_)));
    FreeAndNil(Cmp);
    SetPane(L, PaneAsk);
    Exit;
  end;
  { a text without a line has the ends of lines of the other one }
  if A = '' then Cmp.Doc[0].Eol := Cmp.Doc[1].Eol;
  Cmp.Fixed[0] := False; Cmp.Fixed[1] := False;
  Cmp.Only := True;
  Cmp.Make;
  N := 0; Plus_ := 0; Minus_ := 0;
  I := 0;
  while (I <= High(Cmp.Rows)) and (N < MostLines) do
  begin
    if Cmp.Rows[I].Skip > 0 then begin Put(glGap, I, -1, -1, nil); L[N - 1].Plus := Cmp.Rows[I].Skip; Inc(I); Continue end;
    if Cmp.Rows[I].Hunk < 0 then begin Put(glSame, I, Cmp.Rows[I].L, Cmp.Rows[I].R, nil); Inc(I); Continue end;
    J := I;
    while (J <= High(Cmp.Rows)) and (Cmp.Rows[J].Hunk = Cmp.Rows[I].Hunk) do
    begin
      if (Cmp.Rows[J].L >= 0) and (A <> '') then begin Cmp.Parts(J, PL, PR); Put(glOld, J, Cmp.Rows[J].L, -1, PL); Inc(Minus_) end;
      Inc(J);
    end;
    J := I;
    while (J <= High(Cmp.Rows)) and (Cmp.Rows[J].Hunk = Cmp.Rows[I].Hunk) do
    begin
      if (Cmp.Rows[J].R >= 0) and (B_ <> '') then begin Cmp.Parts(J, PL, PR); Put(glNew, J, -1, Cmp.Rows[J].R, PR); Inc(Plus_) end;
      Inc(J);
    end;
    I := J;
  end;
  { the end of the last line does not begin another one }
  if (N > 1) and (L[N - 1].Kind = glSame) and (L[N - 1].Text = '') and (L[N - 1].R = Cmp.Doc[1].Count) then Dec(N);
  SetLength(L, N);
  if (N = 0) or (Cmp.Hunks = nil) then
  begin
    L := nil;
    if R.Letter = 'R' then AddLine(L, glDim, T('It only has a new name', 'Изменилось только имя'))
    else if A = B_ then AddLine(L, glDim, T('The text is the same', 'Текст тот же'))
    else AddLine(L, glDim, T('Only the ends of lines differ', 'Различаются только концы строк'));
  end;
  SetPane(L, PaneAsk);
  { at the first difference }
  if (PCur = 0) and (L <> nil) then while (PCur < High(L)) and not (L[PCur].Kind in [glOld, glNew]) and (Cmp.Hunks <> nil) do Inc(PCur);
  if PCur < 8 then PTop := 0;
end;

procedure TGit.MakeShow;
var
  L: TGitLines;
  W, X: TStrings_;
  From, I, J: Integer;
  S, Ln: AnsiString;
begin
  L := nil;
  From := 1;
  if not TakeRow(Body, From, W) or (Length(W) < 6) then Exit;
  S := StringReplace(W[5], #13, '', [rfReplaceAll]);
  I := Pos(#10, S); if I = 0 then I := Length(S) + 1;
  X := Wrapped(Copy(S, 1, I - 1), PWide * 4 div 5);
  for J := 0 to High(X) do AddLine(L, glTitle, X[J]);
  System.Delete(S, 1, I);
  AddLine(L, glDim, W[2] + ' <' + W[3] + '>');
  AddLine(L, glDim, DateText(LocalOf(StrToInt64Def(W[4], 0))) + ', ' + ClockText(LocalOf(StrToInt64Def(W[4], 0))) + '   ' + Copy(W[0], 1, 10));
  if (Part = gpHistory) and (Now_ >= 0) and (Rows[Cur].Names <> '') then AddLine(L, glDim, Rows[Cur].Names);
  AddLine(L, glText, '');
  while (S <> '') and (S[1] = #10) do System.Delete(S, 1, 1);
  if S <> '' then
  begin
    while S <> '' do
    begin
      I := Pos(#10, S); if I = 0 then I := Length(S) + 1;
      Ln := Copy(S, 1, I - 1); System.Delete(S, 1, I);
      X := Wrapped(Ln, PWide);
      for J := 0 to High(X) do AddLine(L, glText, X[J]);
    end;
    AddLine(L, glText, '');
  end;
  while TakeRow(Body, From, X) do
  begin
    if Length(X) < 5 then Continue;
    AddLine(L, glFile, X[1]);
    with L[High(L)] do
    begin
      if X[0] <> '' then Letter := X[0][1];
      Path := X[1]; Old := X[2]; Plus := StrToIntDef(X[3], 0); Minus := StrToIntDef(X[4], 0); Id := W[0];
      if Old <> '' then Sub := T('was ', 'был ') + Old;
    end;
  end;
  if Pos(' ', W[1]) > 0 then begin AddLine(L, glText, ''); AddLine(L, glDim, T('A merge. These are the changes to its first side', 'Слияние. Показаны изменения относительно первой стороны')) end;
  SetPane(L, PaneAsk);
end;

procedure TGit.MakeBranchLog;
var
  L: TGitLines;
  W: TStrings_;
  From: Integer;
begin
  L := nil;
  if Now_ < 0 then Exit;
  with Rows[Cur] do
  begin
    AddLine(L, glTitle, Title);
    if Names <> '' then
    begin
      if (Ahead = 0) and (Behind = 0) then AddLine(L, glDim, T('The same as ', 'Совпадает с ') + Names)
      else AddLine(L, glDim, T('Follows ', 'Следует за ') + Names + ': ' + IntToStr(Ahead) + T(' to send, ', ' к отправке, ') + IntToStr(Behind) + T(' to pull', ' к получению'));
    end;
    AddLine(L, glText, '');
  end;
  From := 1;
  while TakeRow(Body, From, W) do
    if Length(W) > 4 then
    begin
      AddLine(L, glCommit, W[3], GitWhen(LocalOf(StrToInt64Def(W[1], 0))));
      L[High(L)].Id := W[0];
      L[High(L)].Old := W[2];
    end;
  SetPane(L, PaneAsk);
end;

procedure TGit.MakeBlame;
var
  L: TGitLines;
  W: TStrings_;
  From, I, N, F, C, Was: Integer;
  D: TDoc;
begin
  L := nil;
  D := TDoc.Create;
  try
    if not D.Load(Full(Blame_), MostText) or D.IsBinary then begin AddLine(L, glDim, T('This is not a text', 'Это не текст')); SetPane(L, PaneAsk); Exit end;
    N := D.Count;
    { the last line end does not begin another line }
    if (N > 1) and (D.Lines[N - 1] = '') then Dec(N);
    SetLength(L, N);
    for I := 0 to N - 1 do begin L[I].Kind := glWho; L[I].Text := D.Lines[I]; L[I].R := I + 1; L[I].Row := -1; L[I].Letter := ' ' end;
  finally
    D.Free;
  end;
  From := 1; Was := PCur;
  while TakeRow(Body, From, W) do
  begin
    if Length(W) < 6 then Continue;
    F := StrToIntDef(W[0], 1) - 1; C := StrToIntDef(W[1], 0);
    for I := F to Min(F + C, N) - 1 do
    begin
      L[I].Id := W[2]; L[I].Path := Blame_;
      if I = F then
        if W[2] = '' then L[I].Sub := T('not committed', 'не в коммите')
        else begin L[I].Sub := GitWhen(LocalOf(StrToInt64Def(W[4], 0))); L[I].Old := W[3] end;
      { what it was for }
      L[I].Plus := Ord(I = F);
    end;
  end;
  SetPane(L, PaneAsk);
  PCur := Min(Was, Max(High(Pane), 0));
end;

procedure TGit.PaneStep(N: Integer);
begin
  PCur := PCur + N;
  if PCur > High(Pane) then PCur := High(Pane);
  if PCur < 0 then PCur := 0;
end;

{ ===== doing ============================================================ }

procedure TGit.Act_(const Verb: AnsiString; const W: array of AnsiString; const Said_: AnsiString);
var
  A: array of AnsiString;
  I: Integer;
  What: TGitAsk;
begin
  A := nil;
  SetLength(A, Length(W) + 1);
  A[0] := Verb;
  for I := 0 to High(W) do A[I + 1] := W[I];
  What := gaDo;
  case Verb of
    'merge', 'pick', 'revert': What := gaMerge;
    'fetch', 'pull', 'push': What := gaNet;
    'discard': What := gaDiscard;
    'commit': What := gaCommit;
  end;
  Ask(What, A, Said_);
end;

{ The difference under the cursor at the right, or the file }
procedure TGit.Toggle;
var
  R: TGitRow;
  I: Integer;
begin
  if Part <> gpChanges then Exit;
  I := Now_;
  if I < 0 then Exit;
  R := Rows[I];
  if InPane and (Cmp <> nil) and (R.Group in ['s', 'w']) and (R.Letter <> 'D') and (PCur <= High(Pane)) and (Pane[PCur].Row >= 0) then
  begin
    Cmp.GoRow(Pane[PCur].Row);
    if Cmp.Here < 0 then begin Error := T('There is no difference in this line', 'В этой строке нет различия'); Exit end;
    if Length(Cmp.Hunks) > 1 then
    begin
      if R.Group = 'w' then begin Error := Cmp.Take(1); if Error = '' then Act_('put', [R.Path, Cmp.Doc[0].Bytes]) end
      else begin Error := Cmp.Take(0); if Error = '' then Act_('put', [R.Path, Cmp.Doc[1].Bytes]) end;
      Exit;
    end;
  end;
  case R.Group of
    's': if R.Old <> '' then Act_('unstage', [R.Path, R.Old]) else Act_('unstage', [R.Path]);
  else if R.Old <> '' then Act_('stage', [R.Path, R.Old]) else Act_('stage', [R.Path]);
  end;
end;

procedure TGit.ToggleAll;
begin
  if Part <> gpChanges then Exit;
  if Count('c') > 0 then begin Error := T('First solve the conflicts', 'Сначала разрешите конфликты'); Exit end;
  if Count('w') + Count('n') > 0 then Act_('stage', []) else if Count('s') > 0 then Act_('unstage', []);
end;

procedure TGit.Commit(const Text: AnsiString; Amend: Boolean);
begin
  Again := Lst_([Text, '']);
  if Amend then Again[1] := 'amend';
  { what is changed, when nothing was chosen }
  if not Amend and (Part = gpChanges) and (Count('s') = 0) and (Count('w') > 0) and (State = '') then Act_('stage', []);
  Act_('commit', [Text, Again[1]]);
end;

procedure TGit.AskLast;
begin
  LastCame := False;
  if Head <> '' then Ask(gaLast, ['show', 'HEAD']);
end;

procedure TGit.SetWho(const AName, AMail: AnsiString);
begin
  Act_('who', [AName, AMail]);
  if Again <> nil then Act_('commit', [Again[0], Again[1]]);
end;

function TGit.FileOfRow(I: Integer): AnsiString;
begin
  Result := '';
  if (I >= 0) and (I <= High(Rows)) and (Rows[I].Kind = gkFile) then Result := Full(Rows[I].Path);
end;

function TGit.FileHere: AnsiString;
begin
  Result := '';
  if Part = gpChanges then Result := FileOfRow(Now_)
  else if InPane and (PCur <= High(Pane)) and (Pane[PCur].Path <> '') then Result := Full(Pane[PCur].Path);
  if (Result <> '') and not Exists(Result) then Result := '';
end;

function TGit.CanDiscard(out What: AnsiString): Boolean;
begin
  Result := False; What := '';
  if (Part <> gpChanges) or (Now_ < 0) then Exit;
  case Rows[Cur].Group of
    's': Error := T('It is staged. Space takes that back first', 'Файл подготовлен. Сначала снимите это пробелом');
    'c': Error := T('Take one of the two sides', 'Выберите одну из сторон');
  else begin What := Rows[Cur].Title; Result := True end;
  end;
end;

procedure TGit.Discard;
var
  R: TGitRow;
  F, X: AnsiString;
begin
  if not CanDiscard(X) then Exit;
  R := Rows[Cur];
  F := Full(R.Path);
  if R.Group = 'n' then
  begin
    if Trash(F) then Say_ := R.Title + T(' is in the trash', ' в корзине') else Error := R.Title + ': ' + LastErr;
    Refresh_;
    Exit;
  end;
  if InPane and (Cmp <> nil) and (R.Letter <> 'D') and (PCur <= High(Pane)) and (Pane[PCur].Row >= 0) and (Length(Cmp.Hunks) > 1) then
  begin
    { only this difference }
    Cmp.GoRow(Pane[PCur].Row);
    if Cmp.Here < 0 then begin Error := T('There is no difference in this line', 'В этой строке нет различия'); Exit end;
    Error := Cmp.Doc[1].EditBlock;
    if Error <> '' then Exit;
    Inc(LostNow);
    SetLength(Lost, Length(Lost) + 1);
    Lost[High(Lost)].Path := R.Path; Lost[High(Lost)].Blob := '-'; Lost[High(Lost)].Text := Cmp.Doc[1].Bytes; Lost[High(Lost)].Whole := LostNow and 1 = 0;
    Error := Cmp.Take(0);
    if (Error = '') and not SaveBytes(F, Cmp.Doc[1].Bytes) then Error := LastErr;
    if Error = '' then Say_ := T('Discarded. Ctrl+Z brings it back', 'Отменено. Ctrl+Z вернёт') else SetLength(Lost, Length(Lost) - 1);
    Refresh_;
    Exit;
  end;
  if R.Old <> '' then Act_('discard', [R.Path, R.Old]) else Act_('discard', [R.Path]);
end;

procedure TGit.UndoDiscard;
var
  N: Integer;
  Which: Boolean;
begin
  if Lost = nil then begin Error := T('Nothing was discarded here', 'Здесь ничего не отменялось'); Exit end;
  { all that went at once }
  Which := Lost[High(Lost)].Whole;
  N := 0;
  while (Lost <> nil) and (Lost[High(Lost)].Whole = Which) do
  begin
    with Lost[High(Lost)] do
      if Blob = '-' then begin if not SaveBytes(Full(Path), Text) then Error := LastErr end
      else Act_('restore', [Path, Blob]);
    SetLength(Lost, Length(Lost) - 1);
    Inc(N);
  end;
  Say_ := T('It is back', 'Возвращено');
  Refresh_;
end;

procedure TGit.TakeSide(Ours: Boolean);
begin
  if (Part <> gpChanges) or (Now_ < 0) or (Rows[Cur].Group <> 'c') then begin Error := T('There is no conflict in this file', 'В этом файле нет конфликта'); Exit end;
  if Ours then Act_('side', ['ours', Rows[Cur].Path]) else Act_('side', ['theirs', Rows[Cur].Path]);
end;

procedure TGit.Abort_;
begin
  if State = '' then begin Error := T('Nothing has begun', 'Ничего не начато'); Exit end;
  Act_('abort', [], T('Everything is as it was before', 'Всё как было раньше'));
end;

{ Two versions side by side }
procedure TGit.Compare;
var
  R: TGitRow;
  A, Id: AnsiString;
begin
  FreeAndNil(Next);
  if (Part = gpChanges) and (Now_ >= 0) and (Blame_ = '') then
  begin
    R := Rows[Cur];
    if R.Path[Length(R.Path)] = '/' then begin Error := T('This is a folder', 'Это папка'); Exit end;
    if R.Group = 'n' then begin OpenFile_ := Full(R.Path); Exit end;
    A := R.Path; if R.Old <> '' then A := R.Old;
    Next := TCompare.Create;
    Next.Root := Root; Next.PutPath := R.Path;
    case R.Group of
      's':
        begin
          Next.PutSide := 1;
          Ask(gaOpenA, ['text', 'HEAD', A]);
          Ask(gaOpenB, ['text', 'index', R.Path], T('Last commit: ', 'Последний коммит: ') + A + #9 + T('Staged: ', 'Подготовлено: ') + R.Path);
        end;
      'c':
        begin
          Ask(gaOpenA, ['text', 'ours', R.Path]);
          Ask(gaOpenB, ['text', 'theirs', R.Path], T('Ours: ', 'Наша: ') + R.Path + #9 + T('Theirs: ', 'Их: ') + R.Path);
        end;
    else
      if R.Letter = 'D' then
      begin
        Ask(gaOpenA, ['text', 'index', A]);
        Ask(gaOpenB, ['text', 'HEAD', ' '], T('Was: ', 'Было: ') + A + #9 + T('Deleted', 'Удалён'));
      end
      else begin
        Next.PutSide := 0;
        Error := Next.SetFile(1, Full(R.Path));
        if Error <> '' then begin FreeAndNil(Next); Exit end;
        Ask(gaOpenB, ['text', 'index', A], T('Staged: ', 'Подготовлено: ') + A + #9);
      end;
    end;
    Exit;
  end;
  { a file of a commit }
  if (PCur <= High(Pane)) and (Pane[PCur].Kind = glFile) then
    with Pane[PCur] do
    begin
      A := Path; if Old <> '' then A := Old;
      Id := Self.Pane[PCur].Id;
      Self.Next := TCompare.Create;
      Self.Next.Root := Root;
      Ask(gaOpenA, ['text', Id + '^', A]);
      Ask(gaOpenB, ['text', Id, Path], T('Before: ', 'До: ') + A + #9 + Copy(Id, 1, 8) + ': ' + Path);
    end;
end;

procedure TGit.EditIt;
begin
  OpenFile_ := FileHere;
  if OpenFile_ = '' then Error := T('There is no such file now', 'Такого файла сейчас нет');
end;

{ ---- the history ---- }

procedure TGit.Narrow(const Words: AnsiString);
begin
  if Words = Find then Exit;
  Find := Words;
  Cur := 0; Top := 0; More := False; Loaded := False;
  if Part = gpHistory then Reask;
end;

procedure TGit.HistoryOf(const F: AnsiString);
var
  P, R: AnsiString;
begin
  P := F;
  { as git writes it }
  R := Root;
  if R = '' then R := GitFolder(F);
  if (R <> '') and SameName(R, F) then P := ''
  else if (R <> '') and IsInside(F, R) then P := Copy(F, Length(R) + 2, MaxInt);
  P := StringReplace(P, '\', '/', [rfReplaceAll]);
  if (P <> '') and (P[Length(P)] = '/') then SetLength(P, Length(P) - 1);
  OnlyPath := P;
  Find := ''; Ref := '';
  Cur := 0; Top := 0; Rows := nil; More := False; Loaded := False;
  if Part = gpHistory then Reask
  else begin Keep[gpHistory].Rows := nil; Keep[gpHistory].Cur := 0; Keep[gpHistory].Top := 0; Go(gpHistory) end;
end;

procedure TGit.WhoWrote;
var
  F: AnsiString;
begin
  if Blame_ <> '' then begin Blame_ := ''; InPane := False; Exit end;
  F := '';
  if (Part = gpChanges) and (Now_ >= 0) and (Rows[Cur].Group in ['w', 's']) then F := Rows[Cur].Path
  else if InPane and (PCur <= High(Pane)) and (Pane[PCur].Kind = glFile) then F := Pane[PCur].Path
  else if Part = gpHistory then F := OnlyPath;
  if (F = '') or not Exists(Full(F)) or DirExists_(Full(F)) then begin Error := T('Put the cursor on a file', 'Поставьте курсор на файл'); Exit end;
  Blame_ := F;
  InPane := True;
  PCur := 0; PTop := 0;
end;

function TGit.CommitHere: AnsiString;
begin
  Result := '';
  if InPane and (PCur <= High(Pane)) and (Pane[PCur].Id <> '') then Result := Pane[PCur].Id
  else if (Now_ >= 0) and (Rows[Cur].Kind <> gkFile) then Result := Rows[Cur].Id;
end;

procedure TGit.Pick;
begin
  if CommitHere <> '' then Act_('pick', [CommitHere], T('Applied to ', 'Перенесено на ') + Branch);
end;

procedure TGit.Revert;
begin
  if CommitHere <> '' then Act_('revert', [CommitHere], T('A new commit takes it back', 'Новый коммит отменяет его'));
end;

{ ---- branches ---- }

procedure TGit.Switch(const N: AnsiString);
begin
  Act_('switch', [N], T('Now on ', 'Теперь на ') + N);
end;

procedure TGit.NewBranch(const N: AnsiString);
var
  From: AnsiString;
begin
  From := '';
  if Part <> gpChanges then From := CommitHere;
  { from here the changes come along }
  if From = Head then From := '';
  Act_('branch', [N, From]);
  Act_('switch', [N], T('Now on ', 'Теперь на ') + N);
end;

procedure TGit.NewTag(const N: AnsiString);
begin
  Act_('tag', [N, CommitHere], T('Tagged ', 'Метка ') + N);
end;

procedure TGit.RenameTo(const N: AnsiString);
begin
  if (Now_ < 0) or (Rows[Cur].Kind <> gkBranch) then Exit;
  Act_('rename', [Rows[Cur].Title, N], T('Renamed to ', 'Новое имя: ') + N);
end;

procedure TGit.Drop(Anyway: Boolean);
var
  A: AnsiString;
begin
  if Now_ < 0 then Exit;
  A := ''; if Anyway then A := 'anyway';
  case Rows[Cur].Kind of
    gkBranch: if Rows[Cur].Here then Error := T('You are on this branch', 'Вы на этой ветке') else Act_('drop', ['l', Rows[Cur].Title, A], Rows[Cur].Title + T(' is gone', ' удалена'));
    gkTag: Act_('drop', ['t', Rows[Cur].Title], Rows[Cur].Title + T(' is gone', ' удалена'));
    gkStash: Act_('drop', ['s', Rows[Cur].Old], T('Gone', 'Удалено'));
  else Error := T('This one is on the server', 'Она на сервере');
  end;
end;

procedure TGit.Merge;
begin
  if (Part <> gpBranches) or (Now_ < 0) or not (Rows[Cur].Kind in [gkBranch, gkAway, gkTag]) then Exit;
  if Rows[Cur].Here then begin Error := T('You are on this branch', 'Вы на этой ветке'); Exit end;
  Act_('merge', [Rows[Cur].Title], T('Merged into ', 'Слито с ') + Branch);
end;

procedure TGit.Stash(const N: AnsiString);
begin
  Act_('stash', [N], T('Put away. It is among the branches', 'Отложено. Оно в списке веток'));
end;

procedure TGit.Unstash;
begin
  if (Now_ >= 0) and (Rows[Cur].Kind = gkStash) then Act_('unstash', [Rows[Cur].Old], T('It is back', 'Возвращено'));
end;

{ ---- servers ---- }

procedure TGit.Fetch;
begin
  if not Slow then Act_('fetch', [], T('Up to date', 'Всё свежее'));
end;

procedure TGit.Pull;
begin
  if not Slow then Act_('pull', [], T('Pulled', 'Получено'));
end;

procedure TGit.Push;
begin
  if not Slow then Act_('push', [], T('Sent', 'Отправлено'));
end;

procedure TGit.SetRemote(const Url: AnsiString);
begin
  Act_('remote', ['origin', Url]);
  Act_('push', [], T('Sent', 'Отправлено'));
end;

procedure TGit.Init;
begin
  NoRepo := False;
  Want := gwNothing;
  Act_('init', [], T('A new repository', 'Новый репозиторий'));
  Reask;
end;

procedure TGit.CloneFrom(const Url: AnsiString);
begin
  Act_('clone', [Url], T('Here it is', 'Готово'));
end;

function TGit.ActTitle(A: TGitAct): AnsiString;
var
  R: TGitRow;
  Has, Changed_, OnFile, OnCommit: Boolean;
begin
  Result := '';
  if not Known then Exit;
  Has := Now_ >= 0;
  R := Default(TGitRow);
  if Has then R := Rows[Cur];
  Changed_ := (Part = gpChanges) and Has;
  OnFile := Changed_ or InPane and (PCur <= High(Pane)) and (Pane[PCur].Kind = glFile);
  OnCommit := (CommitHere <> '') and (Blame_ = '') and ((Part = gpHistory) or (Part = gpBranches) and InPane and (R.Kind <> gkStash));
  case A of
    acStage:
      if Changed_ then
        if R.Group = 's' then Result := T('Unstage', 'Снять с подготовки')
        else if R.Group = 'c' then Result := T('It is solved', 'Конфликт разрешён')
        else Result := T('Stage for the next commit', 'Подготовить к коммиту');
    acStageAll:
      if (Part = gpChanges) and (Rows <> nil) then
        if Count('w') + Count('n') > 0 then Result := T('Stage everything', 'Подготовить всё') else Result := T('Unstage everything', 'Снять с подготовки всё');
    acCommit: if Part = gpChanges then Result := T('Commit', 'Сделать коммит');
    acCompare: if OnFile then Result := T('Compare side by side', 'Сравнить рядом');
    acView: if OnFile and (FileHere <> '') then Result := T('View the file', 'Просмотреть файл');
    acEdit: if OnFile and (FileHere <> '') then Result := T('Edit the file', 'Редактировать файл');
    acDiscard: if Changed_ and (R.Group in ['w', 'n']) then if R.Group = 'n' then Result := T('Move to the trash', 'Удалить в корзину') else Result := T('Discard the changes', 'Отменить изменения');
    acUndo: if Lost <> nil then Result := T('Bring back what was discarded', 'Вернуть отменённое');
    acOurs: if Changed_ and (R.Group = 'c') then Result := T('Take our version', 'Взять нашу версию');
    acTheirs: if Changed_ and (R.Group = 'c') then Result := T('Take their version', 'Взять их версию');
    acSwitch: if Has and (R.Kind in [gkBranch, gkAway, gkTag]) and not R.Here then Result := T('Switch to it', 'Перейти на неё');
    acMerge: if Has and (R.Kind in [gkBranch, gkAway, gkTag]) and not R.Here then Result := T('Merge it into ', 'Влить её в ') + Branch;
    acUnstash: if Has and (R.Kind = gkStash) then Result := T('Bring it back', 'Вернуть');
    acBranch: if Head <> '' then if (Part <> gpChanges) and (CommitHere <> '') and (CommitHere <> Head) then Result := T('New branch from here', 'Новая ветка отсюда') else Result := T('New branch', 'Новая ветка');
    acTag: if (Part <> gpChanges) and (CommitHere <> '') and (Blame_ = '') and (R.Kind <> gkStash) then Result := T('Tag it', 'Поставить метку');
    acRename: if Has and (R.Kind = gkBranch) then Result := T('Rename the branch', 'Переименовать ветку');
    acDrop:
      if Has then
        case R.Kind of
          gkBranch: if not R.Here then Result := T('Delete the branch', 'Удалить ветку');
          gkTag: Result := T('Delete the tag', 'Удалить метку');
          gkStash: Result := T('Throw it away', 'Выбросить');
        end;
    acPick: if OnCommit then Result := T('Apply it to ', 'Перенести на ') + Branch;
    acRevert: if OnCommit then Result := T('Take it back with a new commit', 'Отменить новым коммитом');
    acHistory: if OnFile then Result := T('History of the file', 'История файла');
    acBlame:
      if Blame_ <> '' then Result := T('Back to the changes', 'Вернуться к изменениям')
      else if OnFile or (Part = gpHistory) and (OnlyPath <> '') then Result := T('Who wrote each line', 'Кто написал каждую строку');
    acFind: Result := T('Find in the history', 'Найти в истории');
    acAll: if Part = gpHistory then if Ref = '*' then Result := T('Only this branch', 'Только эта ветка') else Result := T('All branches together', 'Все ветки вместе');
    acCopyId: if (CommitHere <> '') and (Part <> gpChanges) then Result := T('Copy its number', 'Скопировать номер');
    acPull: Result := T('Pull', 'Получить (pull)');
    acPush: Result := T('Push', 'Отправить (push)');
    acFetch: Result := T('Fetch without merging', 'Получить без слияния (fetch)');
    acStash: if (Part = gpChanges) and (Rows <> nil) and (Head <> '') then Result := T('Put all changes away', 'Отложить все изменения');
    acAbort: if State <> '' then if State = 'merge' then Result := T('Give up the merge', 'Отказаться от слияния') else Result := T('Give it up', 'Отказаться от начатого');
  end;
end;

{ ---- keys ---- }

function GitCloneName(const Url: AnsiString): AnsiString;
begin
  Result := StringReplace(Url, '\', '/', [rfReplaceAll]);
  while (Result <> '') and (Result[Length(Result)] = '/') do SetLength(Result, Length(Result) - 1);
  if Copy(Result, Length(Result) - 3, 4) = '.git' then SetLength(Result, Length(Result) - 4);
  while Pos('/', Result) > 0 do System.Delete(Result, 1, Pos('/', Result));
  while Pos(':', Result) > 0 do System.Delete(Result, 1, Pos(':', Result));
  if Result = '' then Result := 'repository';
end;

function GitName(const S: AnsiString): AnsiString;
begin
  Result := StringReplace(Trim(S), ' ', '-', [rfReplaceAll]);
end;

function TGit.HasMarks: Boolean;
var
  R: RawByteString;
begin
  Result := (Now_ >= 0) and (Rows[Cur].Group = 'c') and (FileHere <> '') and LoadBytes(FileHere, 4 shl 20, R)
            and (Pos(#10'<<<<<<< ', #10 + R) > 0) and (Pos(#10'>>>>>>> ', #10 + R) > 0);
end;

procedure TGit.GoCommit(const Id: AnsiString);
begin
  if Id = '' then begin Say_ := T('This is not committed yet', 'Этого ещё нет ни в одном коммите'); Exit end;
  Blame_ := '';
  OnlyPath := ''; Ref := '*';
  if Part <> gpHistory then Go(gpHistory);
  Find := '';
  Narrow(Copy(Id, 1, 16));
end;

{ Letters look for something in the history }
procedure TGit.Typed(const S: AnsiString);
begin
  if (Part = gpHistory) and not InPane and not NoRepo then Narrow(Find + S);
end;

function TGit.Key(K: Word; M: Byte; ListH, PaneH: Integer; out Act: TGitAct): TGitKeyed;
var
  A: TGitAct;

  procedure ToPart(N: Integer);
  begin
    Go(TGitPart((Ord(Part) + N + 3) mod 3));
  end;

  function Do_(X: TGitAct): TGitKeyed;
  begin
    Act := X;
    Do_ := gyAct;
  end;

begin
  Act := acNone;
  Result := gyDone;
  if (M = kmCtrl) and (K = Ord('F')) then begin K := kkF7; M := 0 end;
  if (M = kmCtrl) and (K = Ord('R')) then begin Refresh_; Say_ := T('Refreshed', 'Обновлено'); Exit end;
  if (M = kmCtrl) and (K = kkBack) then begin OnlyPath := ''; Refresh_; Exit end;
  if (M = kmCtrl) and (K = Ord('S')) then begin K := kkF2; M := 0 end;
  if NoRepo then
  begin
    if (K = kkEsc) or (K = kkF10) then Result := gyClose else if K = kkEnter then Want := gwNoRepo else Result := gyNo;
    Exit;
  end;
  { what was pressed before has to be done first }
  case K of kkSpace, kkEnter, kkF2, kkF3, kkF4, kkF8, kkDel, kkIns, kkF9: Settle end;
  if (K = kkDel) and (M = 0) then K := kkF8;
  if (K = kkIns) and (M = 0) then K := kkSpace;
  if M = 0 then
    case K of
      kkEsc, kkF10:
        begin
          if Slow then Stop_
          else if Blame_ <> '' then WhoWrote
          else if InPane then InPane := False
          else if Find <> '' then Narrow('')
          else if (Part = gpHistory) and (OnlyPath <> '') then begin OnlyPath := ''; Refresh_ end
          else Result := gyClose;
          Exit;
        end;
      kkTab: begin ToPart(1); Exit end;
      kkLeft: begin if Blame_ <> '' then WhoWrote; InPane := False; Exit end;
      kkRight: begin if Pane <> nil then InPane := True; Exit end;
      kkF9: Exit(gyMenu);
      kkBack: if (Part = gpHistory) and (Find <> '') then begin Narrow(Copy(Find, 1, PrevCh(Find, Length(Find)))); Exit end;
      kkEnter:
        begin
          if (Part = gpHistory) and not InPane then
          begin
            if Pane <> nil then InPane := True;
            while (PCur < High(Pane)) and (Pane[PCur].Kind <> glFile) do Inc(PCur);
            Exit;
          end;
          if InPane and (PCur <= High(Pane)) and (Pane[PCur].Kind in [glWho, glCommit]) then begin GoCommit(Pane[PCur].Id); Exit end;
          if (Now_ >= 0) and (Rows[Cur].Kind = gkStash) then if InPane then Exit(Do_(acCompare)) else Exit(Do_(acUnstash));
          if (Part = gpBranches) and not InPane then Exit(Do_(acSwitch));
          Exit(Do_(acCompare));
        end;
    end;
  if (M = kmShift) and (K = kkTab) then begin ToPart(-1); Exit end;
  if M = 0 then
    if InPane then
      case K of
        kkUp: begin PaneStep(-1); Exit end;
        kkDown: begin PaneStep(1); Exit end;
        kkPgUp: begin PaneStep(1 - Max(PaneH, 2)); Exit end;
        kkPgDn: begin PaneStep(Max(PaneH, 2) - 1); Exit end;
        kkHome: begin PCur := 0; Exit end;
        kkEnd: begin PaneStep(MaxInt div 2); Exit end;
      end
    else
      case K of
        kkUp: begin Step(-1); Exit end;
        kkDown: begin Step(1); Exit end;
        kkPgUp: begin Step(1 - Max(ListH, 2)); Exit end;
        kkPgDn: begin Step(Max(ListH, 2) - 1); Exit end;
        kkHome: begin GoRow(0); Top := 0; Exit end;
        kkEnd: begin GoRow(High(Rows)); Exit end;
      end;
  for A := Succ(acNone) to High(TGitAct) do
    if (GitKeys[A].K = K) and (GitKeys[A].M = M) and (K <> 0) and ((ActTitle(A) <> '') or (A in [acFind, acUndo])) then Exit(Do_(A));
  Result := gyNo;
end;

end.
