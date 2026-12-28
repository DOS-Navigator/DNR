{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - folders in archives and on other computers
//
//  A path may go on behind an archive, as in C:\old\a.zip\notes, and may
//  begin with sftp://user@host. What is there is read and changed by the
//  tool `places`, which is dn as well (tools/bundle/office/src/places.rs);
//  one of it runs for every archive and computer that is looked at.
//
//  Copying from and to these is a TJob like all others, so both interfaces
//  show it, stop it and ask in the way they do for the files of the disk.
//
//  Safety rules:
//   - an archive is written anew beside the old one, and then takes its place
//   - what comes out of one is first put into a folder of its own, and goes
//     from there to its place by the rules of dngjob
//   - after a move, nothing is deleted unless all of it arrived
//   - passwords are not kept anywhere but in the tool while it runs
//
/////////////////////////////////////////////////////////////////////////}
unit dngspot;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngjob, dngtool;

type
  { A tool in a process of its own that answers one request after the other }
  TTalk = class
  private
    P: TProc;
    Tool_: TTool;
    Argv_: TStrings_;
  public
    Ready, Busy: Boolean;            { Ready: false again when it had to be started anew }
    { how the last request ended }
    Good: Boolean;
    Body: RawByteString;
    Code, Why: AnsiString;
    { what it wants to know, and how far it is }
    AskKind, AskText: AnsiString;
    BytesDone, BytesTotal, FilesDone, FilesTotal: Int64;
    Current: AnsiString;
    constructor Open(ATool: TTool; const Argv: TStrings_);
    destructor Destroy; override;
    function  Send(const W: TStrings_): Boolean;
    procedure Poll;
    procedure Tell(const S: AnsiString);
    procedure Stop_;
  end;

  { An archive, or another computer }
  TSpot = class(TTalk)
  private
    Dirs: TStrings_;
    Lists: array of TEntries;
  public
    Key: AnsiString;                 { the path of the archive, or sftp://user@host }
    Remote: Boolean;                 { Ready: it is open }
    About: TStrings_;
    constructor Create(const AKey: AnsiString);
    procedure Forget;
    procedure Keep(const Inner: AnsiString);
    function  Cached(const Inner: AnsiString; out L: TEntries): Boolean;
    function  CanChange: Boolean;
    { '' or the folder one is in after signing in }
    function  Home: AnsiString;
    function  Name_: AnsiString;
  end;

  TSpotStep = (ssOpen, ssShow, ssPlace, ssClash, ssSend, ssTemp, ssUnpack, ssGone, ssBare, ssFetched, ssAll);
  TStep_ = record
    What: TSpotStep;
    S: TSpot;
    W: TStrings_;
    A: AnsiString;
  end;

  TSpotJob = class(TJob)
  private
    Q: array of TStep_;
    At_: Integer;
    Spot: TSpot;
    Local: TJob;
    Temp, Dir, Name_, Policy_: AnsiString;
    Waiting, Trouble, Own, Second: Boolean;
    Files_: LongInt;                 { what came or went in the last of the two ways it may take }
    Bytes_: Int64;
    Changed: array of TSpot;
    Found, Back: TStrings_;          { Found: what Unpack found. Back: the copy of GiveBack }
    Clash: TStrings_;
    procedure Go(What: TSpotStep; S: TSpot; const W: TStrings_; const A: AnsiString = '');
    procedure Next;
    procedure Came;
    procedure LocalDone;
    procedure Finish;
    procedure Fail(const What: AnsiString);
    procedure Notes(S: TSpot);
    procedure Question;
    procedure SendParts(const Verb: AnsiString);
    procedure Lists_;
  public
    Views: TStrings_;                { folders to have at hand when it is done }
    Path: AnsiString;                { of Show: the folder that it found }
    Got: TStrings_;                  { of Fetch: the copies }
    Words: AnsiString;               { what to say when all went well }
    Code: AnsiString;                { why it failed }
    Careful: Boolean;                { the question should not be answered yes by accident }
    { the one copy of Fetch; '' for the others }
    function  Fetched: AnsiString;
    { Gets a folder ready to be shown. Force: also when it was read before }
    constructor Show(const APath: AnsiString; Force: Boolean = False);
    { From a place, to one, or both. ADir: as typed; for one file it may end with a new name }
    constructor Transfer(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
    constructor Remove(const ASrcs: TStrings_);
    { From, to, from, to... in one place }
    constructor Rename(const Pairs: TStrings_);
    constructor NewFolder(const APath: AnsiString);
    { Copies to look at, in a folder of their own that is gone when dn ends }
    constructor Fetch(const ASrcs: TStrings_);
    { Puts such a copy back when it was changed }
    constructor GiveBack(const Copy_: AnsiString);
    constructor Pack(const ASrcs: TStrings_; const Target, Password: AnsiString);
    { All of an archive into a folder }
    constructor Unpack(const APath, ADir: AnsiString);
    constructor Test(const APath: AnsiString);
    destructor Destroy; override;
    procedure Step(BudgetMs: Integer); override;
    procedure Answer(A: TAnswer); override;
    procedure Reply(Button: Integer; const S: AnsiString); override;
    procedure Cancel; override;
  end;

var
  SpotRu: Boolean = False;           { say things in Russian }

{ The next line of an answer, taken apart. From begins with 1 }
function  TakeRow(const Body: RawByteString; var From: Integer; out W: TStrings_): Boolean;

{ What a tool wants to know, in words. Input: 0 one of the buttons, 1 a line, 2 one that is not shown.
  Careful: it should not be answered yes by accident }
procedure TalkQuestion(S: TTalk; out Title: AnsiString; out Lines, Buttons: TStrings_; out Input: Integer; out Careful: Boolean);
{ Why it did not work, in words }
function  TalkWhy(const Code, Why: AnsiString): AnsiString;

{ Whether there can be any }
function  SpotsHere: Boolean;
{ Is this a folder in one, or one itself? }
function  SpotDir(const P: AnsiString): Boolean;
{ Is this something in one? An archive that lies on the disk is not }
function  InSpot(const P: AnsiString): Boolean;
{ The same, but only what can be one by its name: a computer, or in a file called .zip }
function  SpotPath(const P: AnsiString): Boolean;
{ Something in an archive, not the archive itself; or on another computer }
function  SpotInto(const P: AnsiString): Boolean;
{ Whether copying Src to Dst puts them into an archive or on another computer. An archive that is copied
  onto one with its name takes its place }
function  SpotTarget(const Dst: AnsiString; const Src: TStrings_): Boolean;
function  SpotSplit(const P: AnsiString; out Key, Inner: AnsiString): Boolean;
function  SpotFor(const Key: AnsiString): TSpot;
{ What was read of it; False when it has to be read first }
function  SpotList(const P: AnsiString; out L: TEntries): Boolean;
procedure SpotForget(const P: AnsiString);
{ A name behind which Enter finds a folder }
function  IsArchive(const Name: AnsiString): Boolean;
{ "N.zip", or "N 2.zip" when that is there already }
function  ZipName(const Dir, N: AnsiString): AnsiString;
{ The nearest folder of this computer }
function  LocalDir(const P: AnsiString): AnsiString;
{ Where a copy of Fetch is from; '' when it is not one }
function  AwayOf(const Copy_: AnsiString): AnsiString;
function  CopyOf(const Away: AnsiString): AnsiString;
{ The folder above, and where the original of a copy is }
function  UpOf(const Path: AnsiString): AnsiString;
function  HereNow(const Path: AnsiString): Boolean;
{ An empty file that is there once it was changed and given back }
function  NewCopy(const Away: AnsiString): AnsiString;
{ The same copy with another name }
function  Renamed(const Copy_, Name: AnsiString): AnsiString;
{ A copy that some program has changed and saved, to be given back; '' when there is none. To be asked again and again }
function  SpotChanged: AnsiString;
function  SpotLent: Boolean;
{ How to show a path of a copy }
function  ShownPath(const P: AnsiString): AnsiString;
{ The computers that are open now, and those that the settings of OpenSSH have a name for }
function  KnownHosts: TStrings_;
{ Ends all of them and removes the copies }
procedure SpotsEnd;

implementation

uses SysUtils;

type
  TLent = record
    Copy_, Away, Dir: AnsiString;
    Size, NowSize: Int64;            { as it was given, and at the last look }
    Time, NowTime: TDateTime;
    Owed: Boolean;                   { it was changed, and could not be put back yet }
  end;

var
  Spots: array of TSpot;
  Lent: array of TLent;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function Pct(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in [#9, #10, #13, '%'] then Result := Result + '%' + IntToHex(Ord(S[I]), 2) else Result := Result + S[I];
end;

function UnPct(const S: AnsiString): AnsiString;
var
  I, C: Integer;
begin
  if Pos('%', S) = 0 then Exit(S);
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and TryStrToInt('$' + Copy(S, I + 1, 2), C) then begin Result := Result + Chr(C); Inc(I, 3) end
    else begin Result := Result + S[I]; Inc(I) end;
  end;
end;

{ The words of a line }
function Split_(const S: AnsiString): TStrings_;
var
  I, From: Integer;
begin
  Result := nil;
  From := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = #9) then
    begin
      Add_(Result, UnPct(Copy(S, From, I - From)));
      From := I + 1;
    end;
end;

function TakeLine(const S: RawByteString; var From: Integer; out L: AnsiString): Boolean;
var
  I: Integer;
begin
  I := From;
  while (I <= Length(S)) and (S[I] <> #10) do Inc(I);
  Result := I <= Length(S);
  if not Result then Exit;
  L := Copy(S, From, I - From);
  From := I + 1;
end;

function TakeRow(const Body: RawByteString; var From: Integer; out W: TStrings_): Boolean;
var
  L: AnsiString;
begin
  W := nil;
  Result := TakeLine(Body, From, L);
  if Result then W := Split_(L);
end;

{ ===== the tool ========================================================= }

constructor TTalk.Open(ATool: TTool; const Argv: TStrings_);
begin
  Tool_ := ATool;
  Argv_ := Argv;
end;

constructor TSpot.Create(const AKey: AnsiString);
begin
  Open(tlSpot, nil);
  Key := AKey;
  Remote := IsRemote(Key);
end;

destructor TTalk.Destroy;
var
  T0: QWord;
begin
  if P <> nil then
  begin
    { with the end of its input it gives up what it does, and tidies up after that }
    P.EndInput;
    T0 := NowMs;
    while not P.Done and (NowMs - T0 < 3000) do SysUtils.Sleep(5);
    P.Free;
  end;
  inherited Destroy;
end;

function TTalk.Send(const W: TStrings_): Boolean;
var
  S: RawByteString;
  I: Integer;
begin
  Good := False; Body := ''; Code := ''; Why := ''; AskKind := '';
  BytesDone := 0; BytesTotal := 0; FilesDone := 0; FilesTotal := 0; Current := '';
  if (P <> nil) and P.Done then FreeAndNil(P);
  if P = nil then
  begin
    P := TProc.Create;
    P.Talk := True;
    Ready := False;
    if not ToolStart(P, Tool_, Argv_, RunDir) then
    begin
      FreeAndNil(P);
      Code := 'tool';
      Exit(False);
    end;
  end;
  S := '';
  for I := 0 to High(W) do begin if I > 0 then S := S + #9; S := S + Pct(W[I]) end;
  Result := P.Send(S + #10);
  if not Result then Code := 'tool';
  Busy := Result;
end;

procedure TTalk.Poll;
var
  I, From, N: Integer;
  L: AnsiString;
  W: TStrings_;
  Over: Boolean;
begin
  if not Busy then Exit;
  Over := P.Done;
  From := 1;
  while Busy do
  begin
    I := From;
    if not TakeLine(P.Out_, From, L) then Break;
    W := Split_(L);
    if (W[0] = 'at') and (Length(W) > 5) then
    begin
      BytesDone := StrToInt64Def(W[1], 0); BytesTotal := StrToInt64Def(W[2], 0);
      FilesDone := StrToInt64Def(W[3], 0); FilesTotal := StrToInt64Def(W[4], 0);
      Current := W[5];
    end
    else if (W[0] = 'ask') and (Length(W) > 2) then begin AskKind := W[1]; AskText := W[2] end
    else if (W[0] = 'ok') and (Length(W) > 1) then
    begin
      N := StrToIntDef(W[1], 0);
      { the rest is on its way }
      if Length(P.Out_) - From + 1 < N then begin From := I; Break end;
      Good := True;
      Body := Copy(P.Out_, From, N);
      Inc(From, N);
      Busy := False;
    end
    else if W[0] = 'no' then
    begin
      if Length(W) > 1 then Code := W[1];
      if Length(W) > 2 then Why := W[2];
      Busy := False;
    end;
  end;
  System.Delete(P.Out_, 1, From - 1);
  if Busy and Over then
  begin
    Busy := False;
    Code := 'tool'; Why := Trim(P.Err_);
    Ready := False;
  end;
  if not Busy then AskKind := '';
end;

procedure TTalk.Tell(const S: AnsiString);
begin
  AskKind := '';
  if P <> nil then P.Send('answer'#9 + Pct(S) + #10);
end;

procedure TTalk.Stop_;
var
  T0: QWord;
begin
  if not Busy then Exit;
  AskKind := '';
  P.Send('stop'#10);
  T0 := NowMs;
  while Busy and (NowMs - T0 < 4000) do begin SysUtils.Sleep(3); Poll end;
  if Busy then
  begin
    P.Kill_;
    FreeAndNil(P);
    Busy := False; Ready := False; Code := 'stopped';
  end;
end;

procedure TSpot.Forget;
begin
  Dirs := nil; Lists := nil;
end;

procedure TSpot.Keep(const Inner: AnsiString);
var
  L: TEntries;
  X: AnsiString;
  W: TStrings_;
  I, N, From: Integer;
begin
  L := nil; N := 0; From := 1;
  while TakeLine(Body, From, X) do
  begin
    W := Split_(X);
    if Length(W) < 6 then Continue;
    if N > High(L) then SetLength(L, N * 2 + 32);
    L[N] := Default(TEntry);
    with L[N] do
    begin
      Name := W[4];
      IsDir := W[0][1] in ['d', 'L'];
      IsLink := W[0][1] in ['l', 'L'];
      Size := StrToInt64Def(W[1], 0);
      if IsDir and Remote then Size := -1;
      if W[2] <> '' then Time := LocalOf(StrToInt64Def(W[2], 0));
      Hidden := Name[1] = '.';
      if IsDir then Kind := kDir else Kind := KindOf(Name);
    end;
    Inc(N);
  end;
  SetLength(L, N);
  for I := 0 to High(Dirs) do if Dirs[I] = Inner then begin Lists[I] := L; Exit end;
  Add_(Dirs, Inner);
  SetLength(Lists, Length(Dirs));
  Lists[High(Lists)] := L;
end;

function TSpot.Cached(const Inner: AnsiString; out L: TEntries): Boolean;
var
  I: Integer;
begin
  L := nil;
  for I := 0 to High(Dirs) do
    if Dirs[I] = Inner then begin L := Copy(Lists[I], 0, Length(Lists[I])); Exit(True) end;
  Result := False;
end;

function TSpot.CanChange: Boolean;
begin
  Result := (Length(About) > 1) and (About[1] = '1');
end;

function TSpot.Home: AnsiString;
begin
  if Remote and (Length(About) > 5) then Result := About[5] else Result := '';
end;

function TSpot.Name_: AnsiString;
begin
  if Remote then Result := Copy(Key, 8, MaxInt) else Result := NameOf(Key);
end;

{ ===== paths ============================================================ }

function SpotsHere: Boolean;
begin
  Result := ToolPath(tlSpot) <> '';
end;

function ZipName(const Dir, N: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := N + '.zip';
  if SpotDir(Dir) then Exit;
  I := 1;
  while Exists(JoinPath(Dir, Result)) do begin Inc(I); Result := N + ' ' + IntToStr(I) + '.zip' end;
end;

function IsArchive(const Name: AnsiString): Boolean;
begin
  Result := Pos(' ' + ExtOf(Name) + ' ', ' zip 7z tar gz tgz bz2 tbz tbz2 xz txz lzma tlz lz zst tzst jar whl apk xpi ') > 0;
end;

{ The archive a path goes through. From: whether P itself may be it }
function Through(const P: AnsiString; Itself: Boolean): AnsiString;
var
  I: Integer;
  E: TEntry;
begin
  { one that is open is known without a look at the disk }
  for I := 0 to High(Spots) do
    if not Spots[I].Remote and IsInside(P, Spots[I].Key) and (Itself or not SameName(P, Spots[I].Key)) then Exit(Spots[I].Key);
  Result := P;
  if not Itself then
  begin
    if Stat(P, E, False) then Exit('');
    Result := ParentOf(P);
  end;
  while Result <> '' do
  begin
    if Stat(Result, E, True) then if E.IsDir then Exit('') else Exit;
    Result := ParentOf(Result);
  end;
end;

function SpotDir(const P: AnsiString): Boolean;
begin
  Result := IsRemote(P) or (P <> '') and (Through(P, True) <> '');
end;

function InSpot(const P: AnsiString): Boolean;
begin
  Result := IsRemote(P) or (P <> '') and (Through(P, False) <> '');
end;

function SpotSplit(const P: AnsiString; out Key, Inner: AnsiString): Boolean;
var
  I: Integer;
begin
  Key := ''; Inner := '';
  if IsRemote(P) then
  begin
    I := 8;
    while (I <= Length(P)) and (P[I] <> '/') do Inc(I);
    Key := Copy(P, 1, I - 1);
    Inner := Copy(P, I, MaxInt);
    Exit(True);
  end;
  Key := Through(P, True);
  Result := Key <> '';
  if not Result then Exit;
  Inner := Copy(P, Length(Key) + 2, MaxInt);
{$IFDEF MSWINDOWS}
  for I := 1 to Length(Inner) do if Inner[I] = '\' then Inner[I] := '/';
{$ENDIF}
end;

function SpotPath(const P: AnsiString): Boolean;
var
  K, I: AnsiString;
begin
  Result := SpotDir(P) and SpotSplit(P, K, I) and (IsRemote(K) or IsArchive(K));
end;

function SpotInto(const P: AnsiString): Boolean;
var
  K, I: AnsiString;
begin
  Result := SpotDir(P) and SpotSplit(P, K, I) and (IsRemote(K) or IsArchive(K) and (I <> ''));
end;

function SpotTarget(const Dst: AnsiString; const Src: TStrings_): Boolean;
begin
  Result := SpotPath(Dst);
  if Result and not SpotInto(Dst) then Result := (Length(Src) <> 1) or not SameName(NameOf(Dst), NameOf(Src[0]));
end;

function InnerOf(const P: AnsiString): AnsiString;
var
  K: AnsiString;
begin
  SpotSplit(P, K, Result);
end;

function InnerJoin(const A, B: AnsiString): AnsiString;
begin
  if (A = '') or (A[Length(A)] = '/') then Result := A + B else Result := A + '/' + B;
end;

function InnerUp(const A: AnsiString): AnsiString;
var
  I: Integer;
begin
  I := Length(A);
  while (I > 0) and (A[I] <> '/') do Dec(I);
  if I = 1 then Result := '/' else Result := Copy(A, 1, I - 1);
  if (I = 1) and (A = '/') then Result := '';
end;

function InnerName(const A: AnsiString): AnsiString;
var
  I: Integer;
begin
  I := Length(A);
  while (I > 0) and (A[I] <> '/') do Dec(I);
  Result := Copy(A, I + 1, MaxInt);
end;

{ The path of a panel for a folder in a place }
function OuterOf(S: TSpot; const Inner: AnsiString): AnsiString;
var
  I: Integer;
begin
  if S.Remote then
  begin
    Result := S.Key + Inner;
    if (Length(Result) > 1) and (Inner <> '/') and (Result[Length(Result)] = '/') then SetLength(Result, Length(Result) - 1);
    Exit;
  end;
  Result := Inner;
{$IFDEF MSWINDOWS}
  for I := 1 to Length(Result) do if Result[I] = '/' then Result[I] := '\';
{$ELSE}
  I := 0; if I = 1 then ;
{$ENDIF}
  if Result = '' then Result := S.Key else Result := S.Key + Sep + Result;
end;

function SpotFor(const Key: AnsiString): TSpot;
const
  Most = 8;
var
  I: Integer;
begin
  for I := 0 to High(Spots) do if SameName(Spots[I].Key, Key) then Exit(Spots[I]);
  { the one that was opened first makes room, unless something goes on in it }
  if Length(Spots) >= Most then
    for I := 0 to High(Spots) do
      if not Spots[I].Busy then
      begin
        Spots[I].Free;
        System.Delete(Spots, I, 1);
        Break;
      end;
  Result := TSpot.Create(Key);
  SetLength(Spots, Length(Spots) + 1);
  Spots[High(Spots)] := Result;
end;

function SpotList(const P: AnsiString; out L: TEntries): Boolean;
var
  K, I: AnsiString;
  S: TSpot;
begin
  L := nil;
  if not SpotSplit(P, K, I) then Exit(False);
  S := SpotFor(K);
  Result := S.Ready and S.Cached(I, L);
end;

procedure SpotForget(const P: AnsiString);
var
  K, I: AnsiString;
begin
  if SpotSplit(P, K, I) then SpotFor(K).Forget;
end;

function LocalDir(const P: AnsiString): AnsiString;
begin
  Result := P;
  if IsRemote(P) then Exit(HomeDir);
  while (Result <> '') and not DirExists_(Result) do Result := ParentOf(Result);
  if Result = '' then Result := HomeDir;
end;

function AwayOf(const Copy_: AnsiString): AnsiString;
var
  I: Integer;
begin
  for I := 0 to High(Lent) do if Lent[I].Copy_ = Copy_ then Exit(Lent[I].Away);
  Result := '';
end;

function ShownPath(const P: AnsiString): AnsiString;
begin
  Result := AwayOf(P);
  if Result = '' then Result := P;
end;

function CopyOf(const Away: AnsiString): AnsiString;
var
  I: Integer;
begin
  for I := High(Lent) downto 0 do if (Lent[I].Away = Away) and Exists(Lent[I].Copy_) then Exit(Lent[I].Copy_);
  Result := '';
end;

procedure Look(var L: TLent);
var
  E: TEntry;
begin
  if not Stat(L.Copy_, E, True) then Exit;
  L.NowSize := E.Size; L.NowTime := E.Time;
end;

procedure Settle(var L: TLent);
begin
  Look(L);
  L.Size := L.NowSize; L.Time := L.NowTime;
end;

function LentAt(const Copy_: AnsiString): Integer;
begin
  Result := High(Lent);
  while (Result >= 0) and (Lent[Result].Copy_ <> Copy_) do Dec(Result);
end;

procedure Lend(const Copy_, Away, Dir: AnsiString);
begin
  SetLength(Lent, Length(Lent) + 1);
  Lent[High(Lent)].Copy_ := Copy_;
  Lent[High(Lent)].Away := Away;
  Lent[High(Lent)].Dir := Dir;
  Settle(Lent[High(Lent)]);
end;

function Renamed(const Copy_, Name: AnsiString): AnsiString;
var
  I: Integer;
begin
  I := LentAt(Copy_);
  Result := JoinPath(ParentOf(Copy_), Name);
  if (I < 0) or not Rename_(Copy_, Result, False) then Exit(Copy_);
  Lent[I].Copy_ := Result;
end;

function SpotLent: Boolean;
begin
  Result := Lent <> nil;
end;

var
  LastLook: QWord = 0;

function SpotChanged: AnsiString;
var
  I: Integer;
  S: Int64;
  T0: TDateTime;
begin
  Result := '';
  if (Lent = nil) or (NowMs - LastLook < 700) then Exit;
  LastLook := NowMs;
  for I := 0 to High(Lent) do
  begin
    S := Lent[I].NowSize; T0 := Lent[I].NowTime;
    Look(Lent[I]);
    { whoever writes it may not be ready yet, so it has to look the same twice }
    if ((Lent[I].NowSize <> Lent[I].Size) or (Lent[I].NowTime <> Lent[I].Time)) and (S = Lent[I].NowSize) and (T0 = Lent[I].NowTime) then
      Exit(Lent[I].Copy_);
  end;
end;

function UpOf(const Path: AnsiString): AnsiString;
begin
  Result := AwayOf(Path);
  if Result = '' then Result := Path;
  Result := ParentOf(Result);
end;

function HereNow(const Path: AnsiString): Boolean;
begin
  Result := SpotDir(Path) or DirExists_(Path);
end;

function NewCopy(const Away: AnsiString): AnsiString;
var
  D: AnsiString;
  F: TFile_;
begin
  Result := '';
  D := PrivateDir(TempBase);
  if D = '' then Exit;
  F := OpenNew(JoinPath(D, NameOf(Away)));
  if F = NoFile then Exit;
  CloseF(F);
  Result := JoinPath(D, NameOf(Away));
  Lend(Result, Away, D);
end;

procedure RemoveTree(const D: AnsiString);
var
  I: Integer;
  J: TJob;
begin
  for I := 0 to High(Lent) do if Lent[I].Dir = D then MakeReadOnly(Lent[I].Copy_, False);
  J := TJob.Create(jkDelete, Lst_([D]), '', '');
  while J.State <> jsDone do J.Step(1000);
  J.Free;
end;

procedure SpotsEnd;
var
  I: Integer;
  J: TJob;
begin
  { what was saved a moment ago, or could not be put back before }
  for I := 0 to High(Lent) do
  begin
    Look(Lent[I]);
    if not Lent[I].Owed and (Lent[I].NowSize = Lent[I].Size) and (Lent[I].NowTime = Lent[I].Time) then Continue;
    J := TSpotJob.GiveBack(Lent[I].Copy_);
    while J.State <> jsDone do if J.State = jsAsk then J.Cancel else J.Step(50);
    J.Free;
  end;
  for I := 0 to High(Spots) do Spots[I].Free;
  Spots := nil;
  for I := 0 to High(Lent) do if not Lent[I].Owed and DirExists_(Lent[I].Dir) then RemoveTree(Lent[I].Dir);
  Lent := nil;
end;

function KnownHosts: TStrings_;
var
  S: RawByteString;
  L, D: AnsiString;
  I, From: Integer;

  procedure One(const N: AnsiString);
  var
    K: Integer;
  begin
    if (N = '') or (Pos('*', N) > 0) or (Pos('?', N) > 0) or (N[1] = '!') then Exit;
    for K := 0 to High(Result) do if Result[K] = N then Exit;
    if Length(Result) < 30 then Add_(Result, N);
  end;

begin
  Result := nil;
  for I := 0 to High(Spots) do if Spots[I].Remote and Spots[I].Ready then One(Spots[I].Name_);
  D := EnvStr('DNR_SSH');
  if D = '' then D := JoinPath(HomeDir, '.ssh');
  if not LoadBytes(JoinPath(D, 'config'), 1 shl 20, S) then Exit;
  S := S + #10;
  From := 1;
  while TakeLine(S, From, L) do
  begin
    L := Trim(StringReplace(L, #9, ' ', [rfReplaceAll]));
    if LowerCase(Copy(L, 1, 5)) <> 'host ' then Continue;
    L := Trim(Copy(L, 6, MaxInt)) + ' ';
    while L <> '' do
    begin
      I := Pos(' ', L);
      One(Copy(L, 1, I - 1));
      System.Delete(L, 1, I);
    end;
  end;
end;

{ What went wrong, for people }
function Said(const Code, Why: AnsiString; S: TSpot): AnsiString;
var
  I: Integer;
  B: AnsiString;
begin
  case Code of
    'damaged': Result := T('it is damaged', 'повреждён');
    'format': Result := T('this is not an archive that dn can open', 'это не архив, который dn может открыть');
    'unsupported': Result := T('it uses something that dn does not know', 'используется то, чего dn не знает') + ' (' + Why + ')';
    'password': Result := T('the password is not the right one', 'пароль неверен');
    'nolock': Result := T('only .zip and .7z can have a password', 'пароль бывает только у .zip и .7z');
    'readonly': Result := T('it cannot be changed', 'его нельзя изменить');
    'full': Result := T('the disk is full', 'диск заполнен');
    'denied': Result := T('access is denied', 'доступ запрещён');
    'missing': Result := T('it is not there', 'не найдено');
    'exists': Result := T('this name is already taken', 'это имя уже занято');
    'kind': Result := T('a file and a folder cannot have the same name', 'у файла и папки не может быть одно имя');
    'linked': Result := T('another file in the archive is only a link to it', 'другой файл в архиве лишь ссылается на него');
    'one': Result := T('this format holds one file only. Take .zip or .tar.gz for more', 'этот формат вмещает один файл. Для нескольких возьмите .zip или .tar.gz');
    'changed': Result := T('somebody else has changed it in the meantime', 'его тем временем изменил кто-то другой');
    'memory': Result := T('there is not enough memory for it', 'не хватает памяти');
    'big': Result := T('a file is too large for this format', 'файл слишком велик для этого формата');
    'address': Result := T('type it as user@host', 'введите как user@host');
    'host': Result := T('no answer', 'нет ответа');
    'auth': Result := T('it did not accept the password or the key', 'пароль или ключ не принят');
    'nosftp': Result := T('it has no SFTP', 'там нет SFTP');
    'gone': Result := T('the connection is gone', 'связь прервана');
    'proxy': Result := T('ProxyCommand in the settings of SSH is not supported, ProxyJump is', 'ProxyCommand в настройках SSH не поддерживается, ProxyJump - да');
    'stopped': Result := T('stopped', 'остановлено');
    'link': Result := T('a link was left out', 'ссылка пропущена');
    'special': Result := T('neither a file nor a folder, left out', 'не файл и не папка, пропущено');
    'itself': Result := T('an archive cannot go into itself', 'архив нельзя поместить в него самого');
    'hostkey':
      begin
        I := Pos(#10, Why);
        B := Copy(Why, I + 1, MaxInt);
        Result := T('this is not the computer it was before, or somebody is in between. If it was set up anew, remove this line: ',
                    'это не тот компьютер, что раньше, или кто-то вклинился. Если его переустановили, удалите строку ') + B;
        Exit;
      end;
    'tool': Result := T('the part of dn for this did not start or has ended', 'часть dn для этого не запустилась или завершилась');
  else Result := Why;
  end;
  if (Result <> Why) and (Why <> '') and ((Code = 'host') or (Code = 'gone') or (Code = 'nosftp') or (Code = 'tool') or (Code = 'denied') and (S <> nil) and S.Remote) then
    Result := Result + ': ' + Why;
end;

function TalkWhy(const Code, Why: AnsiString): AnsiString;
begin
  Result := Said(Code, Why, nil);
end;

{ ===== jobs ============================================================= }

procedure TSpotJob.Go(What: TSpotStep; S: TSpot; const W: TStrings_; const A: AnsiString);
begin
  SetLength(Q, Length(Q) + 1);
  Q[High(Q)].What := What;
  Q[High(Q)].S := S;
  Q[High(Q)].W := W;
  Q[High(Q)].A := A;
end;

function Joined(const A: array of AnsiString; const B: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := Lst_(A);
  for I := 0 to High(B) do Add_(Result, B[I]);
end;

function SpotOf(const P: AnsiString): TSpot;
var
  K, I: AnsiString;
begin
  SpotSplit(P, K, I);
  Result := SpotFor(K);
end;

constructor TSpotJob.Show(const APath: AnsiString; Force: Boolean);
var
  S: TSpot;
begin
  inherited Create(jkCopy, Lst_([APath]), '', '');
  State := jsRun;
  Path := APath;
  S := SpotOf(APath);
  if Force then S.Forget;
  Title := T('Opening ', 'Открывается ') + S.Name_;
  Go(ssOpen, S, nil);
  Go(ssShow, S, nil, InnerOf(APath));
end;

constructor TSpotJob.Transfer(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
var
  A, B: TSpot;
begin
  inherited Create(AKind, ASrcs, ADir, ANewName);
  State := jsRun;
  Dir := ADir; Name_ := ANewName;
  A := nil; B := nil;
  if InSpot(ASrcs[0]) then A := SpotOf(ASrcs[0]);
  if SpotDir(ADir) then B := SpotOf(ADir);
  if A <> nil then Go(ssOpen, A, nil);
  if B <> nil then
  begin
    Go(ssOpen, B, nil);
    Go(ssPlace, B, nil, InnerOf(ADir));
    Go(ssClash, B, nil);
  end;
  if (A = B) and (AKind = jkMove) then Go(ssSend, B, Lst_(['*rename']))
  else begin
    if A <> nil then
    begin
      if B = nil then Go(ssTemp, A, nil, ADir) else Go(ssTemp, A, nil, TempBase);
      Go(ssSend, A, Lst_(['*get']));
      if B = nil then Go(ssUnpack, A, nil);
    end;
    if B <> nil then Go(ssSend, B, Lst_(['*put']));
    if AKind = jkMove then if A <> nil then Go(ssSend, A, Lst_(['*delete'])) else Go(ssGone, nil, nil);
  end;
end;

constructor TSpotJob.Remove(const ASrcs: TStrings_);
var
  S: TSpot;
begin
  inherited Create(jkDelete, ASrcs, '', '');
  State := jsRun;
  S := SpotOf(ASrcs[0]);
  Go(ssOpen, S, nil);
  Go(ssSend, S, Lst_(['*delete']));
end;

constructor TSpotJob.Rename(const Pairs: TStrings_);
var
  S: TSpot;
  W: TStrings_;
  I: Integer;
begin
  inherited Create(jkMove, Pairs, '', '');
  State := jsRun;
  Title := T('Renaming', 'Переименование');
  S := SpotOf(Pairs[0]);
  W := Lst_(['rename']);
  for I := 0 to High(Pairs) do Add_(W, InnerOf(Pairs[I]));
  Go(ssOpen, S, nil);
  Go(ssSend, S, W);
end;

constructor TSpotJob.NewFolder(const APath: AnsiString);
var
  S: TSpot;
begin
  inherited Create(jkCopy, Lst_([APath]), '', '');
  State := jsRun;
  Title := T('Making a folder', 'Создаётся папка');
  S := SpotOf(APath);
  Go(ssOpen, S, nil);
  Go(ssSend, S, Lst_(['mkdir', InnerOf(APath)]));
end;

constructor TSpotJob.Fetch(const ASrcs: TStrings_);
var
  S: TSpot;
begin
  inherited Create(jkCopy, ASrcs, '', '');
  State := jsRun;
  Title := T('Getting ', 'Извлекается ') + NameOf(ASrcs[0]);
  S := SpotOf(ASrcs[0]);
  Go(ssOpen, S, nil);
  Go(ssTemp, S, nil, TempBase);
  Go(ssSend, S, Lst_(['*get']));
  Go(ssFetched, S, nil);
end;

constructor TSpotJob.GiveBack(const Copy_: AnsiString);
var
  S: TSpot;
  I: AnsiString;
begin
  inherited Create(jkCopy, Lst_([Copy_]), '', '');
  State := jsRun;
  S := SpotOf(AwayOf(Copy_));
  Title := T('Saving into ', 'Сохраняется в ') + S.Name_;
  Words := T('Saved into ', 'Сохранено в ') + S.Name_;
  I := InnerOf(AwayOf(Copy_));
  Back := Lst_([Copy_]);
  Settle(Lent[LentAt(Copy_)]);
  Lent[LentAt(Copy_)].Owed := True;
  Go(ssOpen, S, nil);
  Go(ssSend, S, Lst_(['putas', 'replace', InnerUp(I), Copy_, InnerName(I)]));
end;

constructor TSpotJob.Pack(const ASrcs: TStrings_; const Target, Password: AnsiString);
var
  W: TStrings_;
  I, K: Integer;
  Base, N: AnsiString;
begin
  inherited Create(jkCopy, ASrcs, '', '');
  State := jsRun;
  Title := T('Packing ', 'Упаковывается ') + NameOf(Target);
  Words := T('Made ', 'Создан ') + NameOf(Target);
  { files that were found may be from many folders: the way to them from the one they have in common is kept }
  Base := ParentOf(ASrcs[0]);
  for I := 1 to High(ASrcs) do while (Base <> '') and not IsInside(ASrcs[I], Base) do Base := ParentOf(Base);
  W := Lst_(['create', Target, Password, Base]);
  for I := 0 to High(ASrcs) do
  begin
    N := NameOf(ASrcs[I]);
    if not SameName(ParentOf(ASrcs[I]), Base) then
    begin
      N := Copy(ASrcs[I], Length(Base) + 1, MaxInt);
      for K := 1 to Length(N) do if N[K] = Sep then N[K] := '/';
      while (N <> '') and (N[1] = '/') do System.Delete(N, 1, 1);
    end;
    Add_(W, N);
  end;
  Own := True;
  if Base = '' then
  begin
    Spot := TSpot.Create(Target);
    Err(NameOf(Target), T('files of different disks cannot go into it at once', 'файлы с разных дисков нельзя поместить в него сразу'));
    Exit;
  end;
  Spot := TSpot.Create(Target);
  Go(ssBare, Spot, W);
end;

constructor TSpotJob.Unpack(const APath, ADir: AnsiString);
var
  S: TSpot;
begin
  inherited Create(jkCopy, Lst_([APath]), ADir, '');
  State := jsRun;
  Dir := ADir;
  S := SpotOf(APath);
  Title := T('Unpacking ', 'Распаковывается ') + S.Name_;
  Go(ssOpen, S, nil);
  Go(ssAll, S, nil);
  Go(ssTemp, S, nil, ADir);
  Go(ssSend, S, Lst_(['*get']));
  Go(ssUnpack, S, nil);
end;

constructor TSpotJob.Test(const APath: AnsiString);
var
  S: TSpot;
begin
  inherited Create(jkCopy, Lst_([APath]), '', '');
  State := jsRun;
  S := SpotOf(APath);
  Title := T('Testing ', 'Проверяется ') + S.Name_;
  Words := S.Name_ + T(' is in order', ': всё в порядке');
  Go(ssOpen, S, nil);
  Go(ssBare, S, Lst_(['test']));
end;

destructor TSpotJob.Destroy;
begin
  if (Spot <> nil) and Spot.Busy then Spot.Stop_;
  Local.Free;
  if Temp <> '' then RemoveTree(Temp);
  if Own then Spot.Free;
  inherited Destroy;
end;

function TSpotJob.Fetched: AnsiString;
begin
  Result := '';
  if (Q <> nil) and (Q[High(Q)].What = ssFetched) and (Got <> nil) and (State = jsDone) and not Cancelled and (Errors = nil) then Result := Got[0];
end;

procedure TSpotJob.Fail(const What: AnsiString);
var
  W: AnsiString;
begin
  Code := Spot.Code;
  W := What;
  if W = '' then W := Spot.Name_;
  if (Spot.Code = 'stopped') then Cancelled := True
  else begin
    if (Spot.Why <> '') and ((Spot.Code = 'missing') or (Spot.Code = 'exists') or (Spot.Code = 'kind') or (Spot.Code = 'linked')) and (Pos('os error', Spot.Why) = 0) and
       (Pos(' ', Spot.Why) = 0) then W := Spot.Why;
    Err(W, Said(Spot.Code, Spot.Why, Spot));
  end;
  { what is left are only lists }
  At_ := Length(Q);
end;

{ What it left out }
procedure TSpotJob.Notes(S: TSpot);
var
  L: AnsiString;
  W: TStrings_;
  From: Integer;
begin
  From := 1;
  while TakeLine(S.Body, From, L) do
  begin
    W := Split_(L);
    if Length(W) < 3 then Continue;
    Trouble := True;
    if W[0] = 'there' then Inc(Skipped) else Err(W[1], Said(W[0], W[2], S));
  end;
end;

{ Requests for one folder at a time, since names are said without theirs }
procedure TSpotJob.SendParts(const Verb: AnsiString);
var
  L, W: TStrings_;
  I, J: Integer;
  D, N: AnsiString;
  S: TSpot;
  New_: array of TStep_;
  Done_: array of Boolean;

  procedure One(const A: TStrings_);
  begin
    SetLength(New_, Length(New_) + 1);
    New_[High(New_)].What := ssSend;
    New_[High(New_)].S := S;
    New_[High(New_)].W := A;
  end;

  function Left_(const Name: AnsiString): Boolean;
  var
    K: Integer;
  begin
    { these were to be skipped }
    if Policy_ = 'skip' then
      for K := 0 to High(Clash) do if Clash[K] = Name then Exit(True);
    Result := False;
  end;

begin
  S := Q[At_ - 1].S;
  New_ := nil;
  L := Found;
  if L = nil then L := Sources;
  if Verb = '*rename' then
  begin
    W := Lst_(['rename']);
    for I := 0 to High(L) do
    begin
      N := Name_;
      if N = '' then N := NameOf(L[I]);
      if Left_(N) then begin Inc(Skipped); Continue end;
      Add_(W, InnerOf(L[I]));
      Add_(W, InnerJoin(Dir, N));
    end;
    if Length(W) > 1 then One(W);
  end
  else if Verb = '*delete' then
  begin
    { all of it has to be where it was to go }
    if (Kind = jkMove) and (Trouble or (Errors <> nil) or (Skipped > 0)) then
    begin
      Err(S.Name_, T('nothing was removed from it, because not all of it was copied', 'из него ничего не удалено, потому что скопировано не всё'));
      Exit;
    end;
    W := Lst_(['delete']);
    for I := 0 to High(L) do Add_(W, InnerOf(L[I]));
    One(W);
  end
  else if (Verb = '*put') and (Temp <> '') then
  begin
    { what came from another place }
    W := nil;
    for I := 0 to High(L) do
    begin
      N := Name_;
      if N = '' then N := NameOf(L[I]);
      if (Length(L) = 1) and (Got <> nil) then W := Lst_(['putas', Policy_, Dir, Got[0], N])
      else begin
        if W = nil then W := Lst_(['put', Policy_, Dir, Temp]);
        if I <= High(Got) then Add_(W, NameOf(Got[I]));
      end;
    end;
    One(W);
  end
  else if (Verb = '*put') and (Name_ <> '') then One(Lst_(['putas', Policy_, Dir, L[0], Name_]))
  else begin
    SetLength(Done_, Length(L));
    for I := 0 to High(L) do
      if not Done_[I] then
      begin
        D := ParentOf(L[I]);
        if Verb = '*get' then W := Lst_(['get', Temp, InnerOf(D)]) else W := Lst_(['put', Policy_, Dir, D]);
        for J := I to High(L) do
          if not Done_[J] and (ParentOf(L[J]) = D) then begin Done_[J] := True; Add_(W, NameOf(L[J])) end;
        One(W);
      end;
  end;
  { they come next }
  SetLength(Q, Length(Q) + Length(New_));
  for I := High(Q) downto At_ + Length(New_) do Q[I] := Q[I - Length(New_)];
  for I := 0 to High(New_) do Q[At_ + I] := New_[I];
end;

function InTemp(const Temp: AnsiString): TStrings_;
var
  L: TEntries;
  I: Integer;
begin
  Result := nil;
  if ListDir(Temp, L) then
    for I := 0 to High(L) do Add_(Result, JoinPath(Temp, L[I].Name));
end;

procedure TSpotJob.Next;
var
  X: TStep_;
  L: TEntries;
  D: TStrings_;
  I, J: Integer;
  N: AnsiString;
begin
  if At_ > High(Q) then begin Finish; Exit end;
  X := Q[At_];
  Inc(At_);
  if X.S <> nil then Spot := X.S;
  case X.What of
    ssOpen:
      if not Spot.Ready then
      begin
        Spot.Forget;
        if Spot.Remote then Waiting := Spot.Send(Lst_(['sftp', Copy(Spot.Key, 8, MaxInt), '']))
        else Waiting := Spot.Send(Lst_(['open', Spot.Key]));
        if not Waiting then Fail('');
      end;
    ssShow, ssPlace:
      begin
        if (X.A = '') and Spot.Remote then
        begin
          X.A := Spot.Home;
          Q[At_ - 1].A := X.A;
        end;
        if (X.What = ssShow) and Spot.Cached(X.A, L) then begin Path := OuterOf(Spot, X.A); Exit end;
        Waiting := Spot.Send(Lst_(['list', X.A]));
        if not Waiting then Fail('');
      end;
    ssAll:
      begin
        Waiting := Spot.Send(Lst_(['list', '']));
        if not Waiting then Fail('');
      end;
    ssClash:
      begin
        if not Spot.CanChange then begin Spot.Code := 'readonly'; Spot.Why := ''; Fail(''); Exit end;
        Policy_ := 'replace';
        Clash := nil;
        if Spot.Cached(Dir, L) then
          for I := 0 to High(Sources) do
          begin
            N := Name_;
            if N = '' then N := NameOf(Sources[I]);
            for J := 0 to High(L) do if L[J].Name = N then begin Add_(Clash, N); Break end;
          end;
        if Clash = nil then Exit;
        if Length(Clash) = 1 then AskTitle := Clash[0] + T(' is already there', ' уже есть')
        else AskTitle := IntToStr(Length(Clash)) + T(' of these names are already there', ' из этих имён уже есть');
        AskLines := nil;
        Add_(AskLines, T('In ', 'В ') + OuterOf(Spot, Dir));
        AskInput := 0;
        if (Kind = jkMove) and InSpot(Sources[0]) and (SpotOf(Sources[0]) = Spot) then
          AskButtons := Lst_([T('Skip', 'Пропустить'), T('Cancel', 'Отмена')])
        else begin
          Add_(AskLines, T('In a folder that is there, only files of the same name are replaced.', 'В имеющейся папке заменяются только файлы с тем же именем.'));
          AskButtons := Lst_([T('Replace', 'Заменить'), T('Skip', 'Пропустить'), T('Cancel', 'Отмена')]);
        end;
        State := jsAsk;
      end;
    ssSend, ssBare:
      begin
        if X.W[0][1] = '*' then begin SendParts(X.W[0]); Exit end;
        if (X.What = ssSend) and (X.W[0] <> 'get') then
        begin
          if not Spot.CanChange then begin Spot.Code := 'readonly'; Spot.Why := ''; Fail(''); Exit end;
          SetLength(Changed, Length(Changed) + 1);
          Changed[High(Changed)] := Spot;
        end;
        Waiting := Spot.Send(X.W);
        if not Waiting then Fail('');
      end;
    ssTemp:
      begin
        if not MakeDirs(X.A) then begin Err(X.A, LastErr); At_ := Length(Q); Exit end;
        Temp := PrivateDir(X.A);
        if Temp = '' then begin Err(X.A, LastErr); At_ := Length(Q) end;
      end;
    ssUnpack:
      begin
        Got := InTemp(Temp);
        D := nil;
        for I := 0 to High(Got) do
          if (Name_ <> '') and (Length(Got) = 1) then Add_(D, JoinPath(Dir, Name_)) else Add_(D, JoinPath(Dir, NameOf(Got[I])));
        if Got <> nil then Local := TJob.CreateTo(jkMove, Got, D);
      end;
    ssGone:
      { the originals of what is now in a place }
      if Trouble or (Errors <> nil) or (Skipped > 0) then
        Err(ParentOf(Sources[0]), T('nothing was removed from there, because not all of it was copied', 'оттуда ничего не удалено, потому что скопировано не всё'))
      else Local := TJob.Create(jkDelete, Sources, '', '');
    ssFetched:
      begin
        Got := InTemp(Temp);
        for I := 0 to High(Got) do
        begin
          if Length(Got) = 1 then Lend(Got[I], Sources[0], Temp) else Lend(Got[I], JoinPath(ParentOf(Sources[0]), NameOf(Got[I])), Temp);
          { changes in an archive that came out of another one would not find their way back }
          if IsArchive(Got[I]) then MakeReadOnly(Got[I]);
        end;
        Temp := '';
      end;
  end;
end;

{ An answer is there }
procedure TSpotJob.Came;
var
  X: TStep_;
  P: AnsiString;
  L: TEntries;
  I: Integer;
begin
  Waiting := False;
  X := Q[At_ - 1];
  if Spot.Code = 'gone' then Spot.Ready := False;
  case X.What of
    ssOpen:
      if Spot.Good then
      begin
        Spot.Ready := True;
        Spot.About := Split_(Spot.Body);
        if (Length(Spot.About) > 7) and not Spot.Remote and (Spot.About[7] = '1') then
          Err(Spot.Name_, T('it is damaged; what can still be read is shown', 'повреждён; показано то, что ещё читается'));
      end
      else Fail('');
    ssShow:
      if Spot.Good then begin Spot.Keep(X.A); Path := OuterOf(Spot, X.A) end
      else begin
        P := InnerUp(X.A);
        { it may have been deleted: climb to the nearest that is there }
        if (Spot.Code = 'missing') and (P <> X.A) and (X.A <> '') and not (Spot.Remote and (P = '')) then
        begin
          Q[At_ - 1].A := P;
          Dec(At_);
        end
        else Fail('');
      end;
    ssAll:
      if Spot.Good then
      begin
        Spot.Keep('');
        Spot.Cached('', L);
        for I := 0 to High(L) do Add_(Found, OuterOf(Spot, L[I].Name));
        { nothing is in it }
        if L = nil then At_ := Length(Q);
      end
      else Fail('');
    ssPlace:
      if Spot.Good then begin Spot.Keep(X.A); Dir := X.A end
      else if Spot.Code = 'missing' then
      begin
        { a last part that is not there is a new name for one thing, and a new folder for more }
        if X.W <> nil then Fail(OuterOf(Spot, X.A))
        else if (Name_ = '') and (Length(Sources) = 1) then
        begin
          Name_ := InnerName(X.A);
          Q[At_ - 1].A := InnerUp(X.A);
          Q[At_ - 1].W := Lst_(['']);
          Dec(At_);
        end
        else begin
          Dir := X.A;
          { then this step has nothing more to do }
          Q[At_ - 1].What := ssSend;
          Q[At_ - 1].W := Lst_(['mkdir', X.A]);
          Dec(At_);
        end;
      end
      else Fail(OuterOf(Spot, X.A));
    ssBare, ssSend:
      if Spot.Good then
      begin
        if X.W[0] = 'get' then
        begin
          Notes(Spot);
          Inc(Files_, Spot.FilesTotal); Inc(Bytes_, Spot.BytesTotal);
          Got := InTemp(Temp);
        end
        else if (Copy(X.W[0], 1, 3) = 'put') or (X.W[0] = 'create') then
        begin
          Notes(Spot);
          { from one place to another: they are not counted twice }
          if (Temp <> '') and not Second then begin Files_ := 0; Bytes_ := 0; Second := True end;
          Inc(Files_, Spot.FilesTotal); Inc(Bytes_, Spot.BytesTotal);
        end
        else if X.W[0] = 'rename' then Inc(FilesDone, (Length(X.W) - 1) div 2)
        else if (X.W[0] = 'delete') and (Kind = jkDelete) then Inc(FilesDone, Length(X.W) - 1);
      end
      else Fail('');
  end;
end;

{ All that is in it, folders before what is in them }
procedure AllOf(const P: AnsiString; var L: TStrings_);
var
  E: TEntries;
  I: Integer;
begin
  Add_(L, P);
  if IsLinkPath(P) or not DirExists_(P) or not ListDir(P, E) then Exit;
  for I := 0 to High(E) do AllOf(JoinPath(P, E[I].Name), L);
end;

procedure TSpotJob.LocalDone;
var
  I: Integer;
begin
  Replaced := Replaced + Local.Replaced;
  Skipped := Skipped + Local.Skipped;
  for I := 0 to High(Local.Errors) do Add_(Errors, StringReplace(Local.Errors[I], Temp + Sep, '', [rfReplaceAll]));
  if (Local.Errors <> nil) or (Local.Skipped > 0) then Trouble := True;
  if Kind = jkCopy then
  begin
    { this is what an undo removes }
    for I := 0 to High(Local.Made) do Add_(Made, Local.Made[I]);
    I := 1;
    while I <= High(Local.Moved) do begin AllOf(Local.Moved[I], Made); Inc(I, 2) end;
  end;
  if Local.Cancelled then begin Cancelled := True; At_ := Length(Q) end;
  FreeAndNil(Local);
end;

{ The folders on the screen are read again, so that they are there at once }
procedure TSpotJob.Lists_;
var
  I, J: Integer;
  S: TSpot;
  X: TStep_;
begin
  for I := 0 to High(Changed) do Changed[I].Forget;
  for I := 0 to High(Views) do
    if SpotDir(Views[I]) then
    begin
      S := SpotOf(Views[I]);
      for J := 0 to High(Changed) do
        if (Changed[J] = S) and S.Ready then
        begin
          X := Default(TStep_);
          X.A := InnerOf(Views[I]);
          if S.Send(Lst_(['list', X.A])) then
          begin
            while S.Busy do begin S.Poll; if S.Busy then SysUtils.Sleep(1) end;
            if S.Good then S.Keep(X.A);
          end;
          Break;
        end;
    end;
  Changed := nil;
end;

procedure TSpotJob.Finish;
begin
  if Temp <> '' then RemoveTree(Temp);
  Temp := '';
  Lists_;
  if Files_ > 0 then begin FilesDone := Files_; BytesDone := Bytes_ end;
  if FilesDone < Skipped then FilesDone := Skipped;
  if Back <> nil then
    if Cancelled or (Errors <> nil) then Err(NameOf(Back[0]), T('your changes are still in ', 'ваши изменения пока в ') + Back[0])
    else if LentAt(Back[0]) >= 0 then Lent[LentAt(Back[0])].Owed := False;
  State := jsDone;
end;

{ What the tool wants to know, in words }
procedure TalkQuestion(S: TTalk; out Title: AnsiString; out Lines, Buttons: TStrings_; out Input: Integer; out Careful: Boolean);
var
  X: AnsiString;
  I: Integer;
begin
  X := S.AskText;
  I := Pos(#10, X);
  if I = 0 then I := Length(X) + 1;
  Lines := nil;
  Input := 2;
  Careful := False;
  Buttons := Lst_(['OK', T('Cancel', 'Отмена')]);
  Title := T('Password for ', 'Пароль для ') + Copy(X, 1, I - 1);
  case S.AskKind of
    'name': begin Title := T('Your name at ', 'Ваше имя на ') + X; Input := 1 end;
    'wrong': Add_(Lines, T('This was not the right one. Try again.', 'Пароль не подошёл. Попробуйте ещё раз.'));
    'phrase', 'wrongphrase':
      begin
        Title := T('Passphrase of the key ', 'Фраза-пароль ключа ') + NameOf(X);
        if S.AskKind = 'wrongphrase' then Add_(Lines, T('This was not the right one. Leave it empty to go on without the key.', 'Не подошла. Оставьте пустой, чтобы продолжить без ключа.'))
        else Add_(Lines, T('Leave it empty to go on without the key.', 'Оставьте пустой, чтобы продолжить без ключа.'));
      end;
    'question', 'secret':
      begin
        Title := Copy(X, 1, I - 1);
        System.Delete(X, 1, I);
        repeat
          I := Pos(#10, X);
          if I = 0 then I := Length(X) + 1;
          Add_(Lines, Copy(X, 1, I - 1));
          System.Delete(X, 1, I);
        until X = '';
        if S.AskKind = 'question' then Input := 1;
      end;
    'hostkey':
      begin
        Input := 0;
        Careful := True;
        Title := T('Connect to ', 'Подключиться к ') + Copy(X, 1, I - 1) + '?';
        System.Delete(X, 1, I);
        Add_(Lines, T('You have not been there before. Its key is', 'Вы там ещё не были. Ключ этого компьютера:'));
        I := Pos(#10, X);
        Add_(Lines, Copy(X, I + 1, MaxInt));
        Add_(Lines, T('Compare it with what its owner tells you, or go on if you trust the network.', 'Сравните его с тем, что сообщил владелец, или продолжайте, если доверяете сети.'));
        Buttons := Lst_([T('Trust it', 'Доверять'), T('Cancel', 'Отмена')]);
      end;
  end;
end;

procedure TSpotJob.Question;
begin
  TalkQuestion(Spot, AskTitle, AskLines, AskButtons, AskInput, Careful);
  State := jsAsk;
end;

procedure TSpotJob.Step(BudgetMs: Integer);
var
  T0: QWord;
begin
  T0 := NowMs;
  repeat
    if State in [jsAsk, jsDone] then Exit;
    if Local <> nil then
    begin
      Local.Step(BudgetMs);
      case Local.State of
        jsAsk:
          begin
            AskTitle := ''; AskSrc := Local.AskSrc; AskDst := Local.AskDst; Room := Local.Room;
            State := jsAsk;
          end;
        jsDone: LocalDone;
      end;
    end
    else if Waiting then
    begin
      Spot.Poll;
      Current := Spot.Current;
      BytesDone := Spot.BytesDone; BytesTotal := Spot.BytesTotal;
      if Spot.FilesTotal > 0 then begin FilesTotal := Spot.FilesTotal end;
      if not Spot.Busy then Came
      else if Spot.AskKind <> '' then Question
      else SysUtils.Sleep(1);
    end
    else Next;
  until NowMs - T0 >= QWord(BudgetMs);
end;

procedure TSpotJob.Answer(A: TAnswer);
begin
  if State <> jsAsk then Exit;
  if (Local = nil) or (A = anCancel) then begin Cancel; Exit end;
  Local.Answer(A);
  State := jsRun;
end;

procedure TSpotJob.Reply(Button: Integer; const S: AnsiString);
begin
  if State <> jsAsk then Exit;
  if Button >= High(AskButtons) then begin Cancel; Exit end;
  State := jsRun;
  AskTitle := '';
  if not Waiting then
  begin
    if (Button = 1) or (Length(AskButtons) = 2) then Policy_ := 'skip';
    Exit;
  end;
  if AskInput = 0 then Spot.Tell('yes') else Spot.Tell(S);
end;

procedure TSpotJob.Cancel;
begin
  if State = jsDone then Exit;
  if Waiting then Spot.Stop_;
  Waiting := False;
  if Local <> nil then begin Local.Cancel; LocalDone end;
  Cancelled := True;
  { an archive that was not opened to the end starts from the beginning }
  Finish;
end;

end.
