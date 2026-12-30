{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - one box that finds everything
//
//  Files by their names and by the words in them, appointments, tasks, people,
//  notes and mail. What does not depend on how it is drawn: the window
//  (dngseeks.inc) and the terminal (SEEKVIEW.PAS) show the same rows.
//
//  An index of the folders that the user has chosen is on this computer. The
//  tool `seek` asks it, and another process of the same tool brings it up to
//  date: tools/bundle/office/src/seek.rs. Mail that is on a server is looked
//  for there, by the mail program, and is not in the index.
//
/////////////////////////////////////////////////////////////////////////}
unit dngseek;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngtool, dngspot, dngmail;

type
  { spWhere: the folders that are looked through }
  TSeekPart = (spAll, spDocs, spDay, spMail, spPictures, spMusic, spCode, spFolders, spWhere);

  { skLetter: mail on a server, skMail: a file with a letter; skPlace: a row of spWhere }
  TSeekKind = (skFile, skFolder, skDoc, skPicture, skVideo, skSound, skCode, skMail, skLetter, skEvent, skTask, skPerson, skNote, skPlace);

  TSeekRow = record
    Kind: TSeekKind;
    Path, Item, Title, Where_, Id: AnsiString;   { Item: in the day; of a letter its number }
    Account, Box: AnsiString;                    { of a letter }
    Time: TDateTime;                             { 0: not known }
    Size: Int64;                                 { of skPlace the number of files, -1 when it is not chosen }
    Away: Boolean;                               { a folder that cannot be reached now }
  end;
  TSeekRows = array of TSeekRow;

  { A place with the words, which are between #1 and #2 }
  TSeekSaid = record Line: Integer; Text: AnsiString end;

  TSeekAsk = (skNothing, skAskFolders, skAskState, skAskFind, skAskAbout, skAskAdd, skAskDrop);

  TSeek = class(TTalk)
  private
    Q: array of record What: TSeekAsk; W: TStrings_; Tag: AnsiString end;
    Doing: TSeekAsk;
    DoingTag, Want: AnsiString;
    Upd: TTalk;                      { brings the index up to date }
    UpdAt, AgainAt, TypedAt, UpToDate: QWord;
    Falls: Integer;                  { how many files have ended Upd }
    Found: TSeekRows;                { in the index }
    M: TMail;                        { looks on the servers }
    Letters: TSeekRows;
    MailWant, MailGot: AnsiString;   { what the servers are asked, and were asked }
    MailAcc, MailStep: Integer;
    procedure Ask(What: TSeekAsk; const W: array of AnsiString; const Tag: AnsiString = '');
    procedure Came;
    procedure Failed;
    procedure Fill;
    procedure UpdTick;
    procedure StartUpd;
    function  MailWords: AnsiString;
    function  MailTick: Boolean;
    procedure AskFind;
  public
    Home: AnsiString;
    Part: TSeekPart;
    Query: AnsiString;
    Rows: TSeekRows;
    Cur, Top, Total: Integer;        { Total: all of the index that fit, more than there are rows }
    Said: array of TSeekSaid;        { about the row under the cursor }
    SaidOf: AnsiString;
    Folders: TSeekRows;              { those that are looked through }
    Known, Loaded: Boolean;          { Folders are known; Rows belong to Query }
    Items, Unread: Int64;            { in the index; those whose words are still to be read }
    Watched: Boolean;                { somebody looks at it }
    Other: TMail;                                { the mail that is open: it may know the password already }
    Say_, Error: AnsiString;         { for the user, taken by whoever shows it }
    constructor Create;
    destructor Destroy; override;
    function  Tick: Boolean;
    procedure Look(const S: AnsiString);
    procedure Go(P: TSeekPart);
    procedure Arrive;                { it was opened }
    procedure Update;                { the index, now }
    procedure Leave;                 { nobody waits for the servers any more }
    procedure Toggle;                { the folder under the cursor }
    procedure Add(const Folder: AnsiString);
    procedure Step(N: Integer);
    procedure GoRow(I: Integer);
    function  Now_: Integer;         { the row under the cursor, or -1 }
    function  Working: Boolean;      { something that was asked for is on its way }
    function  Reading: Boolean;      { the index is being brought up to date }
    function  Progress: AnsiString;
    procedure Settle;
  end;

{ DNR_SEEK, or a folder for data of this user on this computer }
function  SeekHome: AnsiString;
function  SeekTitle(P: TSeekPart): AnsiString;
function  SeekWhen(T: TDateTime): AnsiString;

implementation

uses SysUtils, dngday;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function SeekHome: AnsiString;
begin
  Result := EnvStr('DNR_SEEK');
  if Result <> '' then Exit;
{$IFDEF MSWINDOWS}
  Result := EnvStr('LOCALAPPDATA');
  if Result = '' then Result := ConfigDir else Result := JoinPath(Result, 'DNR');
{$ELSE}
{$IFDEF DARWIN}
  Result := ConfigDir;
{$ELSE}
  Result := EnvStr('XDG_DATA_HOME');
  if Result = '' then Result := JoinPath(HomeDir, '.local/share');
  Result := JoinPath(Result, 'dnr');
{$ENDIF}
{$ENDIF}
end;

function SeekTitle(P: TSeekPart): AnsiString;
begin
  case P of
    spAll: Result := T('All', 'Всё');
    spDocs: Result := T('Documents', 'Документы');
    spDay: Result := T('Day', 'День');
    spMail: Result := T('Mail', 'Почта');
    spPictures: Result := T('Pictures', 'Картинки');
    spMusic: Result := T('Music', 'Музыка');
    spCode: Result := T('Programs', 'Программы');
    spFolders: Result := T('Folders', 'Папки');
  else Result := T('Where', 'Где');
  end;
end;

function SeekWhen(T: TDateTime): AnsiString;
begin
  if T = 0 then Exit('');
  if Trunc(T) = Trunc(SysUtils.Now) then Result := ClockText(T)
  else Result := FormatDateTime('d', T) + ' ' + Copy(MonthTitle(T), 1, Pos(' ', MonthTitle(T)) - 1);
  { three letters of the month are enough }
  if Trunc(T) <> Trunc(SysUtils.Now) then
  begin
    if SpotRu then Result := Copy(Result, 1, Pos(' ', Result) + 6) else Result := Copy(Result, 1, Pos(' ', Result) + 3);
    if FormatDateTime('yyyy', T) <> FormatDateTime('yyyy', SysUtils.Now) then Result := Result + ' ' + FormatDateTime('yyyy', T);
  end;
end;

function KindOf_(const S: AnsiString): TSeekKind;
begin
  case S of
    'folder': Result := skFolder;
    'doc': Result := skDoc;
    'picture': Result := skPicture;
    'video': Result := skVideo;
    'sound': Result := skSound;
    'code': Result := skCode;
    'mail': Result := skMail;
    'event': Result := skEvent;
    'task': Result := skTask;
    'person': Result := skPerson;
    'note': Result := skNote;
  else Result := skFile;
  end;
end;

constructor TSeek.Create;
var
  L: TStrings_;
begin
  Home := SeekHome;
  L := nil;
  SetLength(L, 2); L[0] := JoinPath(Home, 'index.db'); L[1] := DayHome;
  Open(tlSeek, L);
end;

destructor TSeek.Destroy;
begin
  Upd.Free;
  M.Free;
  inherited Destroy;
end;

procedure TSeek.Ask(What: TSeekAsk; const W: array of AnsiString; const Tag: AnsiString);
var
  I, N: Integer;
begin
  { an older question of this kind is not of interest any more }
  if What < skAskAdd then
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

procedure TSeek.AskFind;
const
  Kinds: array[TSeekPart] of AnsiString = ('', 'doc', 'day', 'mail', 'picture', 'music', 'code', 'folder', '');
begin
  if Part = spWhere then Exit;
  AgainAt := NowMs;
  Ask(skAskFind, ['find', Kinds[Part], Query, '200'], Query + #9 + IntToStr(Ord(Part)));
end;

procedure TSeek.Look(const S: AnsiString);
begin
  if S = Query then Exit;
  Query := S;
  TypedAt := NowMs;
  Cur := 0; Top := 0;
  Letters := nil; MailWant := '';
  AskFind;
end;

procedure TSeek.Go(P: TSeekPart);
begin
  if P = Part then Exit;
  Part := P;
  Cur := 0; Top := 0; Rows := nil; Said := nil; SaidOf := ''; Loaded := False;
  if P = spWhere then begin Ask(skAskFolders, ['folders']); if Known then Fill end
  else begin Found := nil; TypedAt := NowMs; AskFind end;
end;

procedure TSeek.Arrive;
begin
  Ask(skAskState, ['state']);
  Ask(skAskFolders, ['folders']);
  if Known then AskFind;
  { what has happened since }
  if (Upd = nil) and ((UpToDate = 0) or (NowMs - UpToDate > 600000)) then UpdAt := NowMs + 300;
end;

procedure TSeek.Update;
begin
  UpdAt := NowMs;
end;

procedure TSeek.StartUpd;
var
  L: TStrings_;
begin
  UpdAt := 0;
  { it begins anew, with what was chosen meanwhile }
  FreeAndNil(Upd);
  L := nil;
  SetLength(L, 2); L[0] := JoinPath(Home, 'index.db'); L[1] := DayHome;
  Upd := TTalk.Create;
  Upd.Open(tlSeek, L);
  L := nil;
  SetLength(L, 1); L[0] := 'update';
  if not Upd.Send(L) then FreeAndNil(Upd);
end;

procedure TSeek.UpdTick;
begin
  if Upd = nil then Exit;
  Upd.Poll;
  if Upd.Busy then
  begin
    { what is new is seen soon }
    if Watched and (NowMs - AgainAt > 3000) and (Q = nil) and not Busy then
    begin
      Ask(skAskState, ['state']);
      if Part = spWhere then begin AgainAt := NowMs; Ask(skAskFolders, ['folders']) end else AskFind;
    end;
    Exit;
  end;
  if Upd.Good then begin UpToDate := NowMs; Falls := 0 end
  else if Upd.Code = 'tool' then
  begin
    { a damaged file has ended it. That one is known now, and the others are still to be read }
    Inc(Falls);
    if Falls < 200 then UpdAt := NowMs + 200;
  end
  else if (Upd.Code <> 'busy') and (Upd.Code <> 'stopped') then
    if Upd.Code = 'full' then Error := T('The disk is full, so the index is not complete', 'Диск заполнен, указатель неполон') else Error := Upd.Why;
  FreeAndNil(Upd);
  Ask(skAskState, ['state']);
  Ask(skAskFolders, ['folders']);
  AskFind;
end;

function TSeek.Reading: Boolean;
begin
  Result := Upd <> nil;
end;

function TSeek.Progress: AnsiString;
begin
  Result := '';
  if Upd = nil then Exit;
  if Upd.FilesTotal > 0 then Result := T('Reading ', 'Читаю ') + IntToStr(Upd.FilesDone) + T(' of ', ' из ') + IntToStr(Upd.FilesTotal)
  else Result := T('Looking through the folders', 'Просматриваю папки');
end;

function TSeek.Working: Boolean;
begin
  Result := Busy or (Q <> nil) or (UpdAt > 0) and (NowMs >= UpdAt) or (Upd <> nil) or
    (MailWant <> '') and (MailWant <> MailGot) or (MailWords <> '') and (MailWords <> MailWant) or
    (Part <> spWhere) and (Now_ >= 0) and (Rows[Cur].Id + #9 + Query <> SaidOf);
end;

procedure TSeek.Settle;
var
  T0: QWord;
begin
  T0 := NowMs;
  while (Busy or (Q <> nil)) and (NowMs - T0 < 3000) do begin Tick; Sleep(2) end;
end;

function TSeek.Tick: Boolean;
var
  I: Integer;
  K: AnsiString;
begin
  Result := False;
  if (UpdAt > 0) and (NowMs >= UpdAt) then begin StartUpd; Result := True end;
  I := 0; if Upd <> nil then I := Upd.FilesDone + 1;
  UpdTick;
  if (Upd = nil) and (I > 0) or (Upd <> nil) and (Upd.FilesDone + 1 <> I) then Result := True;
  if MailTick then Result := True;
  if Busy then
  begin
    Poll;
    if Busy then Exit;
    Result := True;
    if Good then Came else Failed;
    Doing := skNothing;
  end;
  { about the one under the cursor, once it stays there }
  I := Now_;
  if (Q = nil) and (I >= 0) and (Part <> spWhere) then
  begin
    K := Rows[I].Id + #9 + Query;
    if K <> SaidOf then
      if Rows[I].Kind = skLetter then begin SaidOf := K; Said := nil; Result := True end
      else Ask(skAskAbout, ['about', Rows[I].Id, Query], K);
  end;
  if Q <> nil then
  begin
    Doing := Q[0].What; DoingTag := Q[0].Tag;
    if not Send(Q[0].W) then begin Q := nil; Failed; Doing := skNothing; Result := True end
    else System.Delete(Q, 0, 1);
  end;
end;

procedure TSeek.Failed;
begin
  case Doing of
    skAskAbout: begin SaidOf := DoingTag; Said := nil end;
    skAskState: ;
    skAskFind: if Code <> 'busy' then begin Loaded := True; if Code = 'tool' then Error := T('The search of this dn cannot be started', 'Поиск этого dn не запускается') else Error := Why end;
  else
    if Code = 'missing' then Error := T('This folder is not there', 'Такой папки нет') else if Code <> 'busy' then Error := Why;
    Ask(skAskFolders, ['folders']);
  end;
end;

procedure TSeek.Came;
var
  W: TStrings_;
  R: TSeekRow;
  L: TSeekRows;
  From: Integer;
begin
  From := 1; L := nil;
  case Doing of
    skAskState:
      if TakeRow(Body, From, W) and (Length(W) > 2) then begin Items := StrToInt64Def(W[0], 0); Unread := StrToInt64Def(W[1], 0) end;
    skAskFolders:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 3 then Continue;
          R := Default(TSeekRow);
          R.Kind := skPlace; R.Path := W[0]; R.Id := W[0];
          R.Title := NameOf(W[0]); if R.Title = '' then R.Title := W[0];
          R.Where_ := W[0]; R.Size := StrToInt64Def(W[1], 0); R.Away := W[2] <> '1';
          SetLength(L, Length(L) + 1); L[High(L)] := R;
        end;
        Folders := L;
        { the first time one has to say where. Not when words are there already: this answer can be late, and who
          presses Enter then wants what was found, and not the first folder to be read }
        if not Known then
        begin
          Known := True;
          if (Folders = nil) and (Query = '') and (Part = spAll) then begin Part := spWhere; Fill end else AskFind;
        end
        else if Part = spWhere then Fill;
      end;
    skAskFind:
      begin
        if DoingTag <> Query + #9 + IntToStr(Ord(Part)) then Exit;
        Total := 0;
        if TakeRow(Body, From, W) then Total := StrToIntDef(W[0], 0);
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 8 then Continue;
          R := Default(TSeekRow);
          R.Kind := KindOf_(W[0]); R.Path := W[1]; R.Item := W[2]; R.Title := W[3]; R.Where_ := W[4];
          if StrToInt64Def(W[5], 0) <> 0 then R.Time := LocalOf(StrToInt64Def(W[5], 0));
          R.Size := StrToInt64Def(W[6], 0); R.Id := W[7];
          SetLength(L, Length(L) + 1); L[High(L)] := R;
        end;
        Found := L;
        Fill;
      end;
    skAskAbout:
      begin
        SaidOf := DoingTag;
        Said := nil;
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 2 then Continue;
          SetLength(Said, Length(Said) + 1);
          Said[High(Said)].Line := StrToIntDef(W[0], 1); Said[High(Said)].Text := W[1];
        end;
      end;
    skAskAdd, skAskDrop:
      begin
        Ask(skAskFolders, ['folders']);
        Ask(skAskState, ['state']);
        if Doing = skAskAdd then UpdAt := NowMs;
      end;
  end;
end;

{ Letters stand behind the best of the others, for they come later and nothing should jump }
procedure TSeek.Fill;
var
  Was: AnsiString;
  I, K: Integer;
  P: TPlaces;
  R: TSeekRow;
  There, Any_: Boolean;
begin
  Was := Want; Want := '';
  if (Was = '') and (Now_ >= 0) then Was := Rows[Cur].Id;
  if Part = spWhere then
  begin
    Rows := Copy(Folders, 0, Length(Folders));
    { and those that people usually want }
    P := Places;
    Any_ := False;
    for I := 0 to High(P) do Any_ := Any_ or (P[I].Kind in [pkDesktop, pkDocs, pkDown]);
    for I := 0 to High(P) do
    begin
      { somebody who has none of these has all in the own folder }
      if not (P[I].Kind in [pkDesktop, pkDocs, pkDown, pkFolder]) and (Any_ or (P[I].Kind <> pkHome)) then Continue;
      There := False;
      for K := 0 to High(Folders) do There := There or SameName(Folders[K].Path, P[I].Path);
      if There then Continue;
      R := Default(TSeekRow);
      R.Kind := skPlace; R.Path := P[I].Path; R.Id := P[I].Path; R.Title := P[I].Title; R.Where_ := P[I].Path; R.Size := -1;
      SetLength(Rows, Length(Rows) + 1); Rows[High(Rows)] := R;
    end;
  end
  else begin
    Rows := Copy(Found, 0, Length(Found));
    if Part in [spAll, spMail] then
      for I := 0 to High(Letters) do begin SetLength(Rows, Length(Rows) + 1); Rows[High(Rows)] := Letters[I] end;
  end;
  Loaded := True;
  { while one types the best is what one wants, and otherwise the cursor stays on its row }
  if (Cur > 0) or (Part = spWhere) then
    for I := 0 to High(Rows) do if Rows[I].Id = Was then begin Cur := I; Exit end;
  if Cur > High(Rows) then Cur := High(Rows);
  if Cur < 0 then Cur := 0;
end;

function TSeek.Now_: Integer;
begin
  if (Cur >= 0) and (Cur <= High(Rows)) then Result := Cur else Result := -1;
end;

procedure TSeek.GoRow(I: Integer);
begin
  if I > High(Rows) then I := High(Rows);
  if I < 0 then I := 0;
  Cur := I;
end;

procedure TSeek.Step(N: Integer);
begin
  GoRow(Cur + N);
end;

{ ===== folders ========================================================== }

procedure TSeek.Toggle;
begin
  if (Part <> spWhere) or (Now_ < 0) then Exit;
  if Rows[Cur].Size < 0 then Add(Rows[Cur].Path)
  else begin
    { the process that reads it has to end first }
    if Upd <> nil then begin FreeAndNil(Upd); UpdAt := NowMs + 500 end;
    Want := Rows[Cur].Path;
    Ask(skAskDrop, ['drop', Rows[Cur].Path]);
  end;
end;

procedure TSeek.Add(const Folder: AnsiString);
begin
  Want := Folder;
  Ask(skAskAdd, ['folder', Folder]);
end;

{ ===== mail on servers ================================================== }

procedure TSeek.Leave;
begin
  MailWant := MailGot;
  if M <> nil then M.Stop;
end;

{ What a mail server is asked for. '' when nobody looks, or when it narrows files down: that says nothing to such a server }
function TSeek.MailWords: AnsiString;
begin
  Result := Trim(Query);
  if not Watched or not (Part in [spAll, spMail]) or (Length(Result) < 3) or (Pos(':', Result) > 0) then Result := '';
end;

function TSeek.MailTick: Boolean;
const
  Where_: array[0..2] of TBoxRole = (brInbox, brArchive, brSent);
var
  I: Integer;
  R: TSeekRow;
  S: AnsiString;
begin
  Result := False;
  S := MailWords;
  { once nobody types any more }
  if (S <> '') and (NowMs - TypedAt > 700) then
    if MailWant <> S then
    begin
      MailWant := S; MailGot := '';
      Letters := nil;
      MailAcc := 0; MailStep := -1;
      if M = nil then begin M := TMail.Create; M.Load end;
    end;
  if (M = nil) or (MailWant = '') then Exit;
  M.Tick;
  { nobody is asked for a password here: opening the mail does that }
  if M.AskPassword then
    if not M.Rejected and (Other <> nil) and (Other.Password <> '') and (Other.Acc >= 0) and (Other.Accounts[Other.Acc].Id = M.Accounts[M.Acc].Id) then
      M.GivePassword(Other.Password, False)
    else begin M.GiveUp; Inc(MailAcc); MailStep := -1; M.Close end;
  if M.Error <> '' then begin M.Error := ''; Inc(MailAcc); MailStep := -1 end;
  if (MailGot = MailWant) or not M.Known or M.Busy then Exit;
  if MailAcc > High(M.Accounts) then begin MailGot := MailWant; Exit(True) end;
  if (M.Acc <> MailAcc) or (M.Boxes = nil) then begin M.Open(MailAcc); MailStep := -1; if M.Acc < 0 then Inc(MailAcc); Exit end;
  { what the last question found }
  if MailStep >= 0 then
    for I := 0 to High(M.Rows) do
    begin
      if I > 40 then Break;
      R := Default(TSeekRow);
      R.Kind := skLetter;
      R.Item := M.Rows[I].Id; R.Title := M.Rows[I].Subject; R.Time := M.Rows[I].Time;
      R.Where_ := M.Rows[I].From; if M.Boxes[M.Box].Role = brSent then R.Where_ := M.Rows[I].To_;
      R.Account := M.Accounts[M.Acc].Id; R.Box := M.Boxes[M.Box].Id;
      R.Id := R.Account + #1 + R.Box + #1 + R.Item;
      SetLength(Letters, Length(Letters) + 1); Letters[High(Letters)] := R;
      Result := True;
    end;
  if Result then Fill;
  repeat
    Inc(MailStep);
    if MailStep > High(Where_) then begin Inc(MailAcc); MailStep := -1; Exit end;
    I := M.RoleBox(Where_[MailStep]);
  until I >= 0;
  if I <> M.Box then M.OpenBox(I);
  M.Find(MailWant);
end;

end.
