{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - search (fd), tags (TMSU), metadata (ExifTool),
//  web pages (ELinks) and mail (Himalaya, see dngmail)
//
//  All are inside this binary, which starts itself again to be one of them, see
//  dngpdf. This unit runs them without a shell and understands what they print.
//  The terminal interface and the GUI both go through it.
//
//  Safety rules:
//   - a tool is never taken from the folder being browsed
//   - arguments are passed as a list; no shell sees a file name
//   - ExifTool keeps the previous version of a file as NAME_original
//
//  All text is UTF-8. Tags are kept as "name" or "name=value" with a literal
//  equals sign in the name written \=.
//
/////////////////////////////////////////////////////////////////////////}
unit dngtool;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs;

type
  TTool = (tlTmsu, tlExif, tlFd, tlWeb, tlMail, tlSpot, tlDay, tlSeek, tlGit, tlLsp, tlScript);   { those from tlSpot on are nowhere but in dn }

  { A child process with separate output and error text, polled without blocking }
  TProc = class
  private
{$IFDEF MSWINDOWS}
    HProc, HOut, HErr, HJob, HIn: THandle;
{$ELSE}
    Pid, FOut, FErr, FIn: LongInt;
{$ENDIF}
    procedure Drain;
    { Bytes of its output, waiting up to Ms for the first: 0 = none yet, -1 = it is gone }
    function  Read_(P: Pointer; Max, Ms: LongInt): LongInt;
  public
    Running: Boolean;
    ExitCode: Integer;
    Out_, Err_: RawByteString;
    Talk: Boolean;                       { set before Start: Send may follow }
    EnvName, EnvValue: AnsiString;       { set before Start: only the child gets to see it }
    function  Start(const Exe: AnsiString; const Argv: TStrings_; const Dir: AnsiString;
                    const Input: RawByteString): Boolean;
    function  Done: Boolean;             { polls; True once finished }
    function  Send(const S: RawByteString): Boolean;
    { For a program that answers with "ok N" or "err N" in a line and then N bytes.
      Waits up to Ms. 0 = no answer yet, 1 = here it is, -1 = the program is gone }
    function  Answer(out Good: Boolean; out R: RawByteString; Ms: LongInt): Integer;
    procedure EndInput;
    procedure Wait;
    procedure Kill_;
    destructor Destroy; override;
  end;

  TTagged = record Path: AnsiString; Tags: TStrings_ end;
  TTaggedList = array of TTagged;

  TMetaRow = record
    Group, Name: AnsiString;             { as ExifTool writes them }
    Title, Value: AnsiString;
    CanEdit, Common: Boolean;
  end;
  TMetaRows = array of TMetaRow;
  TMetaFile = record Path: AnsiString; Rows: TMetaRows end;
  TMetaFiles = array of TMetaFile;

const
  ToolName: array[TTool] of AnsiString = ('TMSU', 'ExifTool', 'fd', 'ELinks', 'Himalaya', 'dn', 'dn', 'dn', 'dn', 'dn', 'dn');

{ Full path of the program, which is this one, or '' when there is none. A build without them looks elsewhere;
  DNR_TMSU, DNR_EXIFTOOL, DNR_FD, DNR_ELINKS and DNR_HIMALAYA name another one. }
function  ToolPath(T: TTool): AnsiString;
function  ToolMissing(T: TTool): AnsiString;
{ Gets ready for the next one, where starting takes long. Returns at once. }
procedure ToolWarm;
const
  SpareArg = '--spare';                  { dn starts itself with this }
{ Waits until something is wanted, and says what: PdfArg, or ToolArg and more }
function  SpareWait: TStrings_;
{ Starts a tool in Dir. False only when it cannot be started at all. Not for ExifTool: Input. }
function  ToolStart(P: TProc; T: TTool; const Argv: TStrings_; const Dir: AnsiString; const Input: RawByteString = ''): Boolean;
{ Runs to the end. The caller frees the result. }
function  ToolRun(T: TTool; const Argv: TStrings_; const Dir: AnsiString): TProc;
{ Gives it the terminal until it ends. The caller has restored the terminal before.
  Returns its exit code, or -1 when it could not be started. }
function  ToolHere(T: TTool; const Argv: TStrings_; const Dir: AnsiString): Integer;
{ Why it failed, in one line; '' when it succeeded }
function  ToolError(P: TProc): AnsiString;
{ A warning worth showing after success, else '' }
function  ToolWarning(P: TProc): AnsiString;

{ A tag database belongs to a folder, so TMSU runs once per folder of the files }
type
  TBatch = record Dir: AnsiString; Files: TStrings_ end;
  TBatches = array of TBatch;

function  Batches(const L: TStrings_): TBatches;
function  Lst_(const A: array of AnsiString): TStrings_;
procedure Add_(var L: TStrings_; const S: AnsiString);
{ Adds paths spelled as they are on disk }
procedure AddReal(var L: TStrings_; const Files: TStrings_);

{ --- tags --- }
{ Folder whose database covers Dir; '' when there is none }
function  TagRoot(const Dir: AnsiString): AnsiString;
function  TagSplit(const Tag: AnsiString; out Name, Value: AnsiString): Boolean;
{ What people type: "year=2026", "two words" }
function  TagProblem(const Tag: AnsiString): AnsiString;
function  TagArgs(Add: Boolean; const Tags, Files: TStrings_): TStrings_;
function  TagListArgs(const Files: TStrings_; Explicit_: Boolean): TStrings_;
function  ParseTagged(const S: RawByteString; const Dir: AnsiString): TTaggedList;
function  ParseTagNames(const S: RawByteString): TStrings_;
function  QueryArgs(const Query: AnsiString): TStrings_;
function  QueryWord(const Tag: AnsiString): AnsiString;     { a tag as it must appear in a query }
function  ParseFiles(const S: RawByteString; const Dir: AnsiString): TStrings_;

{ A search for files below Root. Query is part of a name, or patterns such as
  *.pas;*.inc;-old*, in capitals or not, and may contain conditions:
  size:+10M size:-1k newer:2d older:2026-01-31 type:folder type:file re:^a.*z$
  Max = 0 finds everything. Nothing is left out for being hidden or ignored by git. }
function  FindArgs(const Query, Root: AnsiString; Max: Integer): TStrings_;
{ Takes the complete paths out of S, which may still be growing }
procedure TakeFound(var S: RawByteString; var L: TStrings_);
{ After a rename or move. Quiet: a file without tags is not an error. }
function  KeepTagsArgs(const A, B: AnsiString; out Args: TStrings_; out Dir: AnsiString): Boolean;
procedure KeepTags(const A, B: AnsiString);

{ --- web pages --- }
type
  TWebSpan = record P, L, Link: Integer; Bold: Boolean end;   { bytes from 1; Link from 1, 0 = none }
  TWebLine = record Text: AnsiString; Spans: array of TWebSpan end;
  TWebLink = record Url, Text: AnsiString; Line: Integer end;
  TWebAnchor = record Name: AnsiString; Line: Integer end;
  TWebPage = record
    Title, Url, Kind: AnsiString;        { Url: where it was found in the end; Kind: MIME type }
    Form: Boolean;                       { it has something to fill in }
    Lines: array of TWebLine;
    Links: array of TWebLink;
    Anchors: array of TWebAnchor;
  end;

function  IsWebPage(const Path: AnsiString): Boolean;
{ What was typed, or a file, as an address; '' with the reason in Why }
function  WebAddress(const Typed, Dir: AnsiString; out Why: AnsiString): AnsiString;
function  FileUrl(const Path: AnsiString): AnsiString;
{ May a page at From lead to Url? Pages from the web must not open files of this computer. }
function  WebMayGo(const From, Url: AnsiString): Boolean;
function  WebHost(const Url: AnsiString): AnsiString;
function  WebReadArgs(const Url: AnsiString; Cols: Integer): TStrings_;
{ For ToolHere. It keeps its settings and bookmarks in the folder of dn. }
function  WebHereArgs(const Url: AnsiString): TStrings_;
function  ParseWeb(const S: RawByteString): TWebPage;

{ --- metadata --- }
function  MetaReadArgs(const Files: TStrings_): TStrings_;
function  ParseMeta(const S: RawByteString): TMetaFiles;
{ Pairs are "NAME=VALUE" }
function  MetaSetArgs(const Pairs, Files: TStrings_; Backup: Boolean): TStrings_;
function  MetaStripArgs(const Files: TStrings_; Backup: Boolean): TStrings_;
function  MetaUndoArgs(const Files: TStrings_): TStrings_;
function  GroupTitle(const Group: AnsiString): AnsiString;
const
  Differ = #1;                           { a value that is not the same in all files }
function  MergeMeta(const M: TMetaFiles): TMetaRows;

implementation

uses
  SysUtils, dngpdf
{$IFDEF MSWINDOWS}, Windows{$ELSE}, BaseUnix{$ENDIF};

function Lst_(const A: array of AnsiString): TStrings_;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

procedure Add_(var L: TStrings_; const S: AnsiString);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := S;
end;

{ ===== searching ======================================================== }

function FindArgs(const Query, Root: AnsiString; Max: Integer): TStrings_;
var
  Mask, W, Key, V, Rx, Part: AnsiString;
  I: Integer;

  procedure Word_(const X: AnsiString);
  var
    N: Integer;
  begin
    N := Pos(':', X);
    Key := LowerCase(Copy(X, 1, N)); V := Copy(X, N + 1, MaxInt);
    if (V <> '') and (Key = 'size:') then
    begin
      if not (V[1] in ['+', '-']) then V := '+' + V;
      Add_(Result, '--size=' + V);
    end
    else if (V <> '') and (Key = 'newer:') then Add_(Result, '--changed-within=' + V)
    else if (V <> '') and (Key = 'older:') then Add_(Result, '--changed-before=' + V)
    else if (Key = 'type:') and ((V = 'folder') or (V = 'file') or (V = 'link')) then
    begin
      if V = 'folder' then V := 'directory' else if V = 'link' then V := 'symlink';
      Add_(Result, '--type=' + V);
    end
    else begin
      if Mask <> '' then Mask := Mask + ' ';
      Mask := Mask + X;
    end;
  end;

  function Escaped(const X: AnsiString): AnsiString;
  var
    K: Integer;
  begin
    Result := '';
    for K := 1 to Length(X) do
      case X[K] of
        '*': Result := Result + '.*';
        '?': Result := Result + '.';
        '.', '+', '(', ')', '[', ']', '{', '}', '^', '$', '|', '\', '#', '&', '-', '~':
          Result := Result + '\' + X[K];
      else Result := Result + X[K];
      end;
  end;

begin
  Result := Lst_(['--hidden', '--no-ignore', '--color=never', '--absolute-path', '--print0', '--ignore-case']);
  if Max > 0 then Add_(Result, '--max-results=' + IntToStr(Max));
  Mask := ''; Rx := '';
  W := Trim(Query);
  while W <> '' do
  begin
    if LowerCase(Copy(W, 1, 3)) = 're:' then begin Rx := Copy(W, 4, MaxInt); Break end;
    I := Pos(' ', W);
    if I = 0 then I := Length(W) + 1;
    Word_(Copy(W, 1, I - 1));
    System.Delete(W, 1, I);
  end;
  if Rx = '' then
  begin
    Mask := Mask + ';';
    while Mask <> '' do
    begin
      I := Pos(';', Mask);
      Part := Trim(Copy(Mask, 1, I - 1));
      System.Delete(Mask, 1, I);
      if Part = '' then Continue;
      if (Part[1] = '-') and ((Pos('*', Part) > 0) or (Pos('?', Part) > 0)) then
      begin Add_(Result, '--exclude=' + Copy(Part, 2, MaxInt)); Continue end;
      if Rx <> '' then Rx := Rx + '|';
      { *.* means every file, with or without a dot, as it always did in DN }
      if Part = '*.*' then Rx := Rx + '^'
      else if (Pos('*', Part) > 0) or (Pos('?', Part) > 0) then Rx := Rx + '^' + Escaped(Part) + '$'
      else Rx := Rx + Escaped(Part);
    end;
    Rx := '(?s)' + Rx;
  end;
  Add_(Result, '--');
  Add_(Result, Rx);
  Add_(Result, Root);
end;

procedure TakeFound(var S: RawByteString; var L: TStrings_);
var
  I, From, N: Integer;
  X: AnsiString;
begin
  From := 1; N := Length(L);
  for I := 1 to Length(S) do
    if S[I] = #0 then
    begin
      X := Copy(S, From, I - From);
      From := I + 1;
      { fd marks folders with a separator at the end }
      if (Length(X) > 1) and (X[Length(X)] = Sep) and (ParentOf(X) <> '') then SetLength(X, Length(X) - 1);
      if N = Length(L) then SetLength(L, N * 2 + 64);
      L[N] := X;
      Inc(N);
    end;
  SetLength(L, N);
  System.Delete(S, 1, From - 1);
end;

{ ===== processes ======================================================== }

{$IFDEF MSWINDOWS}
function CreateJobObjectW(SA: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(J, P: THandle): BOOL; stdcall; external 'kernel32.dll';
function TerminateJobObject(J: THandle; Code: UINT): BOOL; stdcall; external 'kernel32.dll';

{ The quoting rules of CommandLineToArgvW and the C runtime }
function Quote(const S: UnicodeString): UnicodeString;
var
  I, N: Integer;
begin
  if (S <> '') and (Pos(' ', S) = 0) and (Pos(#9, S) = 0) and (Pos('"', S) = 0) then Exit(S);
  Result := '"';
  N := 0;
  for I := 1 to Length(S) do
  begin
    if S[I] = '\' then begin Inc(N); Continue end;
    if S[I] = '"' then N := N * 2 + 1;
    Result := Result + StringOfChar(WideChar('\'), N) + S[I];
    N := 0;
  end;
  Result := Result + StringOfChar(WideChar('\'), N * 2) + '"';
end;

{ --- a copy of dn in reserve ---

  Where a company watches its computers, Windows reads all of a program that has no
  signature each time it is started, which takes a third of a second for dn. So two
  copies of dn wait in the background with SpareArg, and become what is asked for. They are
  made in a thread, as starting them is what takes the time. It must not use strings or the
  heap, because Free Pascal does not know about it. They wait in the folder of Windows, as a
  folder that a program is in cannot be renamed or deleted.

  Each is made in a job that ends with dn. Else Windows would leave a copy behind, suspended
  for good, when dn ends while it is being made. A copy that got work is free of that. }

type
  TStartupInfoEx = record SI: TStartupInfoW; List: Pointer end;
  TSpare = record Proc, HIn, HOut, HErr, Job: THandle end;
  TJobLimits = record
    Time1, Time2: Int64;
    Flags: DWORD;
    MinSet, MaxSet: PtrUInt;
    Active: DWORD;
    Affinity: PtrUInt;
    Priority, Scheduling: DWORD;
    Counts: array[0..5] of Int64;
    Memory: array[0..3] of PtrUInt;
  end;

function InitializeProcThreadAttributeList(L: Pointer; N, Flags: DWORD; var Size: PtrUInt): BOOL; stdcall; external 'kernel32.dll';
function UpdateProcThreadAttribute(L: Pointer; Flags: DWORD; What: PtrUInt; V: Pointer; Size: PtrUInt; Old, OldSize: Pointer): BOOL;
  stdcall; external 'kernel32.dll';
function SetInformationJobObject(J: THandle; What: DWORD; P: Pointer; Size: DWORD): BOOL; stdcall; external 'kernel32.dll';

{ Whether what is in this job ends when nobody has a handle of it any more }
function JobEnds(J: THandle; Yes: Boolean): Boolean;
const
  LIMITS = 9; KILL_ON_CLOSE = $2000;
var
  L: TJobLimits;
begin
  FillChar(L, SizeOf(L), 0);
  if Yes then L.Flags := KILL_ON_CLOSE;
  Result := SetInformationJobObject(J, LIMITS, @L, SizeOf(L));
end;

{ Starts Line with these three handles, and it gets no others. With a Job it is in that from the start,
  which needs Windows 10 }
function StartWith(Exe, Line, Dir: PWideChar; Flags: DWORD; RIn, WOut, WErr, Job: THandle; out PI: TProcessInformation): Boolean;
const
  HANDLE_LIST = $20002; JOB_LIST = $2000D; EXTENDED = $80000;
var
  X: TStartupInfoEx;
  H: array[0..2] of THandle;
  B: array[0..31] of Pointer;
  N: PtrUInt;
begin
  FillChar(X, SizeOf(X), 0);
  X.SI.cb := SizeOf(X);
  X.SI.dwFlags := STARTF_USESTDHANDLES;
  X.SI.hStdInput := RIn; X.SI.hStdOutput := WOut; X.SI.hStdError := WErr;
  H[0] := RIn; H[1] := WOut; H[2] := WErr;
  N := SizeOf(B);
  X.List := @B;
  if not InitializeProcThreadAttributeList(X.List, 1 + Ord(Job <> 0), 0, N) or
     not UpdateProcThreadAttribute(X.List, 0, HANDLE_LIST, @H, SizeOf(H), nil, nil) or
     (Job <> 0) and not UpdateProcThreadAttribute(X.List, 0, JOB_LIST, @Job, SizeOf(Job), nil, nil) then Exit(False);
  Result := CreateProcessW(Exe, Line, nil, nil, True, Flags or EXTENDED, nil, Dir, X.SI, PI);
end;

{ Three pipes. Only the ends of the child can be handed on. }
function Pipes(out RIn, WIn, ROut, WOut, RErr, WErr: THandle; Room: DWORD): Boolean;
begin
  RIn := 0; WIn := 0; ROut := 0; WOut := 0; RErr := 0; WErr := 0;
  Result := CreatePipe(RIn, WIn, nil, Room) and CreatePipe(ROut, WOut, nil, 65536) and CreatePipe(RErr, WErr, nil, 65536) and
            SetHandleInformation(RIn, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) and
            SetHandleInformation(WOut, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) and
            SetHandleInformation(WErr, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
end;

procedure Shut(var H: THandle);
begin
  if H <> 0 then CloseHandle(H);
  H := 0;
end;

const
  SpareRoom = 65536;
  spNone = 0; spComing = 1; spReady = 2; spTaken = 3; spNever = 4;

var
  Spares: array[0..1] of TSpare;
  SpareIs: array[0..1] of LongInt;
  SpareLine: array[0..1] of UnicodeString;     { Windows may write into it }
  SpareExe: UnicodeString;
  SpareDir: array[0..MAX_PATH] of WideChar;

function MakeSpare(P: Pointer): DWORD; stdcall;
var
  K: PtrUInt;
  RIn, WOut, WErr: THandle;
  PI: TProcessInformation;
begin
  K := PtrUInt(P);
  Result := 0;
  with Spares[K] do
  begin
    Job := CreateJobObjectW(nil, nil);
    if Pipes(RIn, HIn, HOut, WOut, HErr, WErr, SpareRoom) and (Job <> 0) and JobEnds(Job, True) and
       StartWith(PWideChar(SpareExe), PWideChar(SpareLine[K]), @SpareDir, CREATE_NO_WINDOW, RIn, WOut, WErr, Job, PI) then
    begin
      CloseHandle(PI.hThread);
      Proc := PI.hProcess;
      Result := 1;
    end;
    Shut(RIn); Shut(WOut); Shut(WErr);
    if Result = 0 then begin Shut(HIn); Shut(HOut); Shut(HErr); Shut(Job) end;
  end;
  if Result = 1 then InterlockedExchange(SpareIs[K], spReady) else InterlockedExchange(SpareIs[K], spNever);
end;

procedure ToolWarm;
var
  K: PtrUInt;
  H: THandle;
  Id: DWORD;
begin
  if not PdfHere then Exit;
  if SpareExe = '' then
  begin
    GetWindowsDirectoryW(@SpareDir, MAX_PATH);
    SpareExe := UTF8Decode(ExePath);
  end;
  for K := 0 to High(Spares) do
    if InterlockedCompareExchange(SpareIs[K], spComing, spNone) = spNone then
    begin
      SpareLine[K] := Quote(SpareExe) + ' ' + SpareArg;
      UniqueString(SpareLine[K]);
      H := CreateThread(nil, 65536, @MakeSpare, Pointer(K), 0, Id);
      if H = 0 then InterlockedExchange(SpareIs[K], spNone) else CloseHandle(H);
    end;
end;

{ Tells a waiting copy what to be: the length, then texts that end with #0 }
function TakeSpare(const Argv: TStrings_; const Dir, EnvName, EnvValue: AnsiString; const Input: RawByteString; out S: TSpare): Boolean;
var
  K, I: Integer;
  M: RawByteString;
  L: LongWord;
  N: DWORD;
  Here: array[0..32767] of WideChar;

  { byte by byte, as + would change the code page of what it joins }
  procedure Put(const X: RawByteString);
  var
    Z: Integer;
  begin
    Z := Length(M);
    SetLength(M, Z + Length(X) + 1);
    if X <> '' then Move(X[1], M[Z + 1], Length(X));
    M[Length(M)] := #0;
  end;

begin
  Result := False;
  M := '';
  if Dir <> '' then Put(Dir)
  else begin
    if GetCurrentDirectoryW(Length(Here), @Here) = 0 then Exit;
    Put(UTF8Encode(UnicodeString(PWideChar(@Here))));
  end;
  Put(EnvName); Put(EnvValue);
  for I := 0 to High(Argv) do Put(Argv[I]);
  L := Length(M);
  SetLength(M, L + 4 + LongWord(Length(Input)));
  Move(M[1], M[5], L);
  Move(L, M[1], 4);
  if Input <> '' then Move(Input[1], M[L + 5], Length(Input));
  { more would have to wait until it is read }
  if Length(M) > SpareRoom - 4096 then Exit;
  for K := 0 to High(Spares) do
    if InterlockedCompareExchange(SpareIs[K], spTaken, spReady) = spReady then
    begin
      S := Spares[K];
      InterlockedExchange(SpareIs[K], spNone);
      N := 0;
      Result := (WaitForSingleObject(S.Proc, 0) = WAIT_TIMEOUT) and JobEnds(S.Job, False) and
                WriteFile(S.HIn, M[1], Length(M), N, nil) and (N = DWORD(Length(M)));
      if Result then Break;
      Shut(S.HIn); Shut(S.HOut); Shut(S.HErr); Shut(S.Proc); Shut(S.Job);
    end;
  ToolWarm;
end;

function SpareWait: TStrings_;
var
  H: THandle;
  L: LongWord;
  M: RawByteString;
  I, K: Integer;
  T: TStrings_;

  function Get(P: Pointer; Size: DWORD): Boolean;
  var
    N: DWORD;
  begin
    while Size > 0 do
    begin
      N := 0;
      if not ReadFile(H, P^, Size, N, nil) or (N = 0) then Exit(False);
      Inc(PByte(P), N);
      Dec(Size, N);
    end;
    Result := True;
  end;

begin
  Result := nil;
  H := GetStdHandle(STD_INPUT_HANDLE);
  L := 0;
  { dn has ended when nothing comes }
  if not Get(@L, 4) or (L < 4) or (L > SpareRoom) then Exit;
  SetLength(M, L);
  if not Get(@M[1], L) then Exit;
  T := nil; K := 1;
  for I := 1 to Length(M) do
    if M[I] = #0 then begin Add_(T, Copy(M, K, I - K)); K := I + 1 end;
  if Length(T) < 4 then Exit;
  if (T[0] <> '') and not SetCurrentDirectoryW(PWideChar(UTF8Decode(T[0]))) then Exit;
  if T[1] <> '' then SetEnvironmentVariableW(PWideChar(UTF8Decode(T[1])), PWideChar(UTF8Decode(T[2])));
  Result := Copy(T, 3, MaxInt);
end;

function TProc.Start(const Exe: AnsiString; const Argv: TStrings_; const Dir: AnsiString;
                     const Input: RawByteString): Boolean;
var
  PI: TProcessInformation;
  S: TSpare;
  WOut, WErr, RIn, WIn: THandle;
  L, WD, WX: UnicodeString;
  I: Integer;
  N: DWORD;
begin
  Out_ := ''; Err_ := ''; ExitCode := -1;
  if (Argv <> nil) and ((Argv[0] = ToolArg) or (Argv[0] = PdfArg)) and (Exe = ExePath) and
     TakeSpare(Argv, Dir, EnvName, EnvValue, Input, S) then
  begin
    HProc := S.Proc; HIn := S.HIn; HOut := S.HOut; HErr := S.HErr; HJob := S.Job;
    if not Talk then EndInput;
    Running := True;
    Exit(True);
  end;
  { the pipe holds all of the input, so writing it never blocks }
  Result := Pipes(RIn, WIn, HOut, WOut, HErr, WErr, Length(Input) + 4096);
  if Result then
  begin
    if Input <> '' then WriteFile(WIn, Input[1], Length(Input), N, nil);
    if not Talk then Shut(WIn);
    WX := UTF8Decode(Exe);
    L := Quote(WX);
    for I := 0 to High(Argv) do L := L + ' ' + Quote(UTF8Decode(Argv[I]));
    UniqueString(L);
    WD := UTF8Decode(Dir);
    if EnvName <> '' then
      SetEnvironmentVariableW(PWideChar(UTF8Decode(EnvName)), PWideChar(UTF8Decode(EnvValue)));
    { launchers start the real program as a child: the job stops both. Until the program runs the job
      also ends it with dn }
    HJob := CreateJobObjectW(nil, nil);
    Result := (HJob <> 0) and JobEnds(HJob, True) and
              StartWith(PWideChar(WX), PWideChar(L), PWideChar(WD), CREATE_NO_WINDOW or CREATE_SUSPENDED, RIn, WOut, WErr, HJob, PI);
    if not Result then
    begin
      UniqueString(L);
      Result := StartWith(PWideChar(WX), PWideChar(L), PWideChar(WD), CREATE_NO_WINDOW or CREATE_SUSPENDED, RIn, WOut, WErr, 0, PI);
      if Result and (HJob <> 0) then AssignProcessToJobObject(HJob, PI.hProcess);
      if not Result then Shut(HJob);
    end;
    if EnvName <> '' then SetEnvironmentVariableW(PWideChar(UTF8Decode(EnvName)), nil);
  end;
  Shut(WOut); Shut(WErr); Shut(RIn);
  if Result then HIn := WIn else Shut(WIn);
  if not Result then begin Shut(HOut); Shut(HErr); Exit end;
  ResumeThread(PI.hThread);
  if HJob <> 0 then JobEnds(HJob, False);
  CloseHandle(PI.hThread);
  HProc := PI.hProcess;
  Running := True;
end;

procedure TProc.Drain;

  procedure Take(H: THandle; var S: RawByteString);
  var
    N, G: DWORD;
    L: Integer;
  begin
    N := 0;
    while PeekNamedPipe(H, nil, 0, nil, @N, nil) and (N > 0) do
    begin
      L := Length(S);
      SetLength(S, L + LongInt(N));
      G := 0;
      ReadFile(H, S[L + 1], N, G, nil);
      SetLength(S, L + LongInt(G));
      if G = 0 then Break;
      N := 0;
    end;
  end;

begin
  Take(HOut, Out_);
  Take(HErr, Err_);
end;

function TProc.Read_(P: Pointer; Max, Ms: LongInt): LongInt;
var
  N, G: DWORD;
  I: Integer;
begin
  I := 0;
  repeat
    N := 0;
    if not PeekNamedPipe(HOut, nil, 0, nil, @N, nil) then Exit(-1);
    if (N > 0) or (Ms <= 0) then Break;
    { a short answer is here before the shortest sleep of Windows is over }
    if I < 300 then begin Inc(I); SysUtils.Sleep(0); Continue end;
    SysUtils.Sleep(1);
    Dec(Ms);
  until False;
  if N = 0 then Exit(0);
  G := 0;
  if not ReadFile(HOut, P^, Max, G, nil) or (G = 0) then Exit(-1);
  Result := LongInt(G);
end;

function TProc.Done: Boolean;
var
  G: DWORD;
  Over: Boolean;
begin
  if not Running then Exit(True);
  { ask first, drain after: nothing written before the exit can be missed }
  Over := WaitForSingleObject(HProc, 0) = WAIT_OBJECT_0;
  Drain;
  if Over then
  begin
    GetExitCodeProcess(HProc, G);
    ExitCode := LongInt(G);
    EndInput;
    CloseHandle(HProc); CloseHandle(HOut); CloseHandle(HErr);
    if HJob <> 0 then CloseHandle(HJob);
    Running := False;
  end;
  Result := Over;
end;

function TProc.Send(const S: RawByteString): Boolean;
var
  N: DWORD;
begin
  N := 0;
  Result := (HIn <> 0) and (S <> '') and WriteFile(HIn, S[1], Length(S), N, nil) and (LongInt(N) = Length(S));
end;

procedure TProc.EndInput;
begin
  if HIn <> 0 then CloseHandle(HIn);
  HIn := 0;
end;

procedure TProc.Kill_;
begin
  if not Running then Exit;
  if (HJob = 0) or not TerminateJobObject(HJob, 130) then TerminateProcess(HProc, 130);
end;
{$ELSE}
procedure ToolWarm;
begin
  { starting a program takes no time here }
end;

function SpareWait: TStrings_;
begin
  Result := nil;
end;

function TProc.Start(const Exe: AnsiString; const Argv: TStrings_; const Dir: AnsiString;
                     const Input: RawByteString): Boolean;
var
  PO, PE, PI: TFilDes;
  A, E: array of PChar;
  I, N: LongInt;
  P: PPChar;
  X: AnsiString;
  Feed: Boolean;
begin
  Out_ := ''; Err_ := ''; ExitCode := -1;
  { built before the fork: the child must not allocate }
  SetLength(A, Length(Argv) + 2);
  A[0] := PChar(Exe);
  for I := 0 to High(Argv) do A[I + 1] := PChar(Argv[I]);
  A[High(A)] := nil;
  P := envp;
  if EnvName <> '' then
  begin
    N := 0;
    while P[N] <> nil do Inc(N);
    SetLength(E, N + 2);
    for I := 0 to N - 1 do E[I] := P[I];
    X := EnvName + '=' + EnvValue;
    E[N] := PChar(X); E[N + 1] := nil;
    P := @E[0];
  end;
  Feed := Talk or (Input <> '');
  if fpPipe(PO) <> 0 then Exit(False);
  if fpPipe(PE) <> 0 then begin fpClose(PO[0]); fpClose(PO[1]); Exit(False) end;
  if Feed and (fpPipe(PI) <> 0) then
  begin fpClose(PO[0]); fpClose(PO[1]); fpClose(PE[0]); fpClose(PE[1]); Exit(False) end;
  Pid := fpFork;
  if Pid = 0 then
  begin
    fpSetSid;
    if fpChDir(PChar(Dir)) <> 0 then fpExit(126);
    if Feed then N := PI[0] else N := fpOpen('/dev/null', O_RDONLY);
    fpDup2(N, 0); fpDup2(PO[1], 1); fpDup2(PE[1], 2);
    for N := 3 to 63 do fpClose(N);
    fpExecve(PChar(Exe), @A[0], P);
    fpExit(127);
  end;
  fpClose(PO[1]); fpClose(PE[1]);
  if Feed then fpClose(PI[0]);
  if Pid < 0 then
  begin
    fpClose(PO[0]); fpClose(PE[0]);
    if Feed then fpClose(PI[1]);
    Exit(False);
  end;
  FIn := 0;
  if Feed then
  begin
    FIn := PI[1];
    if Input <> '' then Send(Input);
    if not Talk then EndInput;
  end;
  FOut := PO[0]; FErr := PE[0];
  fpFcntl(FOut, F_SETFL, fpFcntl(FOut, F_GETFL, 0) or O_NONBLOCK);
  fpFcntl(FErr, F_SETFL, fpFcntl(FErr, F_GETFL, 0) or O_NONBLOCK);
  Running := True;
  Result := True;
end;

procedure TProc.Drain;

  procedure Take(F: LongInt; var S: RawByteString);
  var
    B: array[0..16383] of Char;
    N, L: LongInt;
  begin
    repeat
      N := fpRead(F, @B[0], SizeOf(B));
      if N <= 0 then Break;
      L := Length(S);
      SetLength(S, L + N);
      Move(B[0], S[L + 1], N);
    until False;
  end;

begin
  Take(FOut, Out_);
  Take(FErr, Err_);
end;

function TProc.Read_(P: Pointer; Max, Ms: LongInt): LongInt;
var
  F: tpollfd;
begin
  F.fd := FOut; F.events := POLLIN; F.revents := 0;
  if fpPoll(@F, 1, Ms) <= 0 then Exit(0);
  Result := fpRead(FOut, P, Max);
  if Result = 0 then Exit(-1);
  if Result < 0 then
    if (fpGetErrno = ESysEAGAIN) or (fpGetErrno = ESysEINTR) then Result := 0 else Result := -1;
end;

function TProc.Done: Boolean;
var
  St: LongInt;
  Over: Boolean;
begin
  if not Running then Exit(True);
  St := 0;
  Over := fpWaitPid(Pid, St, WNOHANG) = Pid;
  Drain;
  if Over then
  begin
    if wIfExited(St) then ExitCode := wExitStatus(St) else ExitCode := 128 + wTermSig(St);
    EndInput;
    fpClose(FOut); fpClose(FErr);
    Running := False;
  end;
  Result := Over;
end;

function TProc.Send(const S: RawByteString): Boolean;
var
  Was: SignalHandler;
begin
  if (FIn = 0) or (S = '') then Exit(False);
  { it may be gone already, which must not end dn as well }
  Was := fpSignal(SIGPIPE, SignalHandler(SIG_IGN));
  Result := fpWrite(FIn, S[1], Length(S)) = Length(S);
  fpSignal(SIGPIPE, Was);
end;

procedure TProc.EndInput;
begin
  if FIn > 0 then fpClose(FIn);
  FIn := 0;
end;

procedure TProc.Kill_;
begin
  if Running then SignalAll(Pid, SIGTERM);
end;
{$ENDIF}

function TProc.Answer(out Good: Boolean; out R: RawByteString; Ms: LongInt): Integer;
var
  B: array[0..65535] of Char;
  I, N, L, At_: LongInt;
begin
  Good := False; R := '';
  if not Running then Exit(-1);
  I := Pos(#10, Out_);
  if I = 0 then
  begin
    N := Read_(@B[0], SizeOf(B), Ms);
    if N <= 0 then Exit(N);
    L := Length(Out_);
    SetLength(Out_, L + N);
    Move(B[0], Out_[L + 1], N);
    I := Pos(#10, Out_);
    if I = 0 then Exit(0);
  end;
  Good := Copy(Out_, 1, 3) = 'ok ';
  L := StrToIntDef(Copy(Out_, Pos(' ', Out_) + 1, I - Pos(' ', Out_) - 1), -1);
  if L < 0 then Exit(-1);
  { it has all of the answer ready, so the rest comes without a pause }
  At_ := Length(Out_) - I;
  if At_ > L then At_ := L;
  SetLength(R, L);
  if At_ > 0 then Move(Out_[I + 1], R[1], At_);
  System.Delete(Out_, 1, I + At_);
  while At_ < L do
  begin
    N := Read_(@R[At_ + 1], L - At_, 10000);
    if N <= 0 then Exit(-1);
    Inc(At_, N);
  end;
  Result := 1;
end;

procedure TProc.Wait;
begin
  while not Done do SysUtils.Sleep(2);
end;

destructor TProc.Destroy;
{$IFDEF UNIX}
var
  T0: QWord;
{$ENDIF}
begin
  if Running then
  begin
    Kill_;
{$IFDEF UNIX}
    { one that does not listen is ended }
    T0 := NowMs;
    while not Done and (NowMs - T0 < 2000) do SysUtils.Sleep(2);
    if Running then SignalAll(Pid, SIGKILL);
{$ENDIF}
    Wait;
  end;
  inherited Destroy;
end;

{ ===== finding the tools ================================================ }

var
  Known: array[TTool] of Boolean;
  Paths: array[TTool] of AnsiString;
  Lead: array[TTool] of TStrings_;       { arguments that come before all others }

function IsAbs(const P: AnsiString): Boolean;
begin
{$IFDEF MSWINDOWS}
  Result := ((Length(P) > 3) and (P[2] = ':') and (P[3] in ['\', '/'])) or (Copy(P, 1, 2) = '\\');
{$ELSE}
  Result := (P <> '') and (P[1] = '/');
{$ENDIF}
end;

function IsProgram(const P: AnsiString): Boolean;
var
  E: TEntry;
begin
  Result := IsAbs(P) and dngfs.Stat(P, E, True) and not E.IsDir;
{$IFDEF UNIX}
  Result := Result and (fpAccess(PChar(P), X_OK) = 0);
{$ENDIF}
end;

{$IFDEF MSWINDOWS}
{ Batch files cannot be handed arbitrary file names safely: cmd would interpret
  them. The usual one-line launcher only names the real program, so that is
  started instead; any other script is left alone. }
function Launcher(const P: AnsiString): AnsiString;
var
  S: RawByteString;
  L, X: AnsiString;
  I, N: Integer;
begin
  Result := '';
  if not LoadBytes(P, 4096, S) then Exit;
  N := 0;
  while S <> '' do
  begin
    I := Pos(#10, S);
    if I = 0 then I := Length(S) + 1;
    L := Trim(Copy(S, 1, I - 1));
    System.Delete(S, 1, I);
    if (L <> '') and (L[1] = '@') then System.Delete(L, 1, 1);
    X := LowerCase(L);
    if (L = '') or (Copy(X, 1, 4) = 'rem ') or (X = 'rem') or (Copy(X, 1, 2) = '::') or
       (X = 'echo off') or (X = 'setlocal') then Continue;
    Inc(N);
    if Copy(L, Length(L) - 1, 2) <> '%*' then Exit('');
    L := Trim(Copy(L, 1, Length(L) - 2));
    if (Length(L) > 2) and (L[1] = '"') and (L[Length(L)] = '"') then L := Copy(L, 2, Length(L) - 2);
    if (Pos('"', L) > 0) or (Pos('%', L) > 0) or (ExtOf(L) <> 'exe') then Exit('');
    Result := L;
  end;
  if (N <> 1) or not IsProgram(Result) then Result := '';
end;
{$ENDIF}

function ToolPath(T: TTool): AnsiString;
const
  Base: array[TTool] of AnsiString = ('tmsu', 'exiftool', 'fd', 'elinks', 'himalaya', 'places', 'day', 'seek', 'git', 'lsp', 'script');
  Env: array[TTool] of AnsiString = ('DNR_TMSU', 'DNR_EXIFTOOL', 'DNR_FD', 'DNR_ELINKS', 'DNR_HIMALAYA', 'DNR_PLACES', 'DNR_DAYTOOL', 'DNR_DAYTOOL', 'DNR_DAYTOOL', 'DNR_DAYTOOL', 'DNR_DAYTOOL');
var
  L, D: AnsiString;
  I: Integer;

  function Try_(const Dir: AnsiString): Boolean;
  var
    P: AnsiString;
  begin
    Result := False;
    { a relative entry in PATH would mean the folder being browsed }
    if not IsAbs(Dir + Sep) then Exit;
    P := JoinPath(Dir, Base[T]);
{$IFDEF MSWINDOWS}
    if IsProgram(P + '.exe') then P := P + '.exe'
    else if IsProgram(P + '.cmd') then P := Launcher(P + '.cmd')
    else if IsProgram(P + '.bat') then P := Launcher(P + '.bat')
    else Exit;
{$ENDIF}
    if (P = '') or not IsProgram(P) then Exit;
    Paths[T] := P;
    Result := True;
  end;

begin
  if Known[T] then Exit(Paths[T]);
  Known[T] := True;
  Paths[T] := '';
  D := EnvStr(Env[T]);
  if D <> '' then
  begin
    { an explicit choice is final, so "" can also switch a tool off by naming nothing real }
    if IsProgram(D) then Paths[T] := D;
    if T >= tlSeek then Lead[T] := Lst_([Base[T]]);
    Exit(Paths[T]);
  end;
  if PdfHere then
  begin
    Lead[T] := Lst_([ToolArg, Base[T]]);
    Paths[T] := ExePath;
    Exit(Paths[T]);
  end;
  { these are nowhere but in dn }
  if T >= tlSpot then Exit('');
  if Try_(ParentOf(ExePath)) then Exit(Paths[T]);
  L := EnvStr('PATH');
{$IFDEF MSWINDOWS}
  L := L + ';';
{$ELSE}
  { a program started from the desktop gets a shorter PATH than a shell }
  L := L + ':/usr/local/bin:/opt/homebrew/bin:/usr/bin:/opt/local/bin:' + JoinPath(HomeDir, '.local/bin') + ':' +
       JoinPath(HomeDir, 'go/bin') + ':';
{$ENDIF}
  while L <> '' do
  begin
    I := Pos({$IFDEF MSWINDOWS}';'{$ELSE}':'{$ENDIF}, L);
    if I = 0 then I := Length(L) + 1;
    D := Copy(L, 1, I - 1);
    System.Delete(L, 1, I);
    if (Length(D) > 1) and (D[1] = '"') then D := Copy(D, 2, Length(D) - 2);
    if (D <> '') and Try_(D) then Exit(Paths[T]);
  end;
  Result := '';
end;

function ToolMissing(T: TTool): AnsiString;
begin
  if T = tlFd then Result := 'This needs fd, which is not installed. Get it at github.com/sharkdp/fd'
  else if T = tlWeb then Result := 'Web pages need ELinks, which is not installed. Get it at github.com/rkd77/elinks'
  else if T = tlMail then Result := 'Mail needs Himalaya, which is not installed. Get it at github.com/pimalaya/himalaya'
  else if T = tlSpot then Result := 'This build of dn has no archives and no SFTP'
  else if T = tlDay then Result := 'This build of dn has no calendar'
  else if T = tlSeek then Result := 'This build of dn has no search'
  else if T = tlGit then Result := 'This build of dn has no Git'
  else if T = tlLsp then Result := 'This build of dn cannot talk to language servers'
  else if T = tlScript then Result := 'This build of dn runs no scripts'
  else if T = tlTmsu then Result := 'Tags need TMSU, which is not installed. Get it at tmsu.org'
  else Result := 'Metadata needs ExifTool, which is not installed. Get it at exiftool.org';
end;

function WithLead(T: TTool; const Argv: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := Copy(Lead[T], 0, Length(Lead[T]));
  for I := 0 to High(Argv) do Add_(Result, Argv[I]);
end;

function ToolStart(P: TProc; T: TTool; const Argv: TStrings_; const Dir: AnsiString; const Input: RawByteString): Boolean;
{$IFDEF MSWINDOWS}
var
  S: RawByteString;
  I: Integer;
{$ENDIF}
begin
  if ToolPath(T) = '' then Exit(False);
{$IFDEF MSWINDOWS}
  if T = tlExif then
  begin
    { ExifTool reads its Windows command line in the ANSI code page; an argument
      file is UTF-8 and has no length limit }
    S := '';
    for I := 0 to High(Argv) do
    begin
      if (Pos(#10, Argv[I]) > 0) or (Pos(#13, Argv[I]) > 0) then Exit(False);
      S := S + Argv[I] + #10;
    end;
    Exit(P.Start(ToolPath(T), WithLead(T, Lst_(['-charset', 'filename=UTF8', '-@', '-'])), Dir, S));
  end;
{$ENDIF}
  Result := P.Start(ToolPath(T), WithLead(T, Argv), Dir, Input);
end;

function ToolRun(T: TTool; const Argv: TStrings_; const Dir: AnsiString): TProc;
begin
  Result := TProc.Create;
  if ToolStart(Result, T, Argv, Dir) then Result.Wait
  else begin
    Result.ExitCode := 127;
    if ToolPath(T) = '' then Result.Err_ := ToolMissing(T) else Result.Err_ := ToolName[T] + ' could not be started';
  end;
end;

{$IFDEF MSWINDOWS}
function ToolHere(T: TTool; const Argv: TStrings_; const Dir: AnsiString): Integer;
var
  SI: TStartupInfoW;
  PI: TProcessInformation;
  A: TStrings_;
  L, WX, WD: UnicodeString;
  I: Integer;
  G, CIn, COut: DWORD;
begin
  Result := -1;
  if ToolPath(T) = '' then Exit;
  A := WithLead(T, Argv);
  WX := UTF8Decode(ToolPath(T)); WD := UTF8Decode(Dir);
  L := Quote(WX);
  for I := 0 to High(A) do L := L + ' ' + Quote(UTF8Decode(A[I]));
  UniqueString(L);
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  CIn := GetConsoleCP; COut := GetConsoleOutputCP;
  SetConsoleCP(CP_UTF8); SetConsoleOutputCP(CP_UTF8);
  if CreateProcessW(PWideChar(WX), PWideChar(L), nil, nil, False, 0, nil, PWideChar(WD), SI, PI) then
  begin
    CloseHandle(PI.hThread);
    WaitForSingleObject(PI.hProcess, INFINITE);
    G := 0;
    GetExitCodeProcess(PI.hProcess, G);
    Result := LongInt(G) and $7FFFFFFF;
    CloseHandle(PI.hProcess);
  end;
  if CIn <> 0 then SetConsoleCP(CIn);
  if COut <> 0 then SetConsoleOutputCP(COut);
end;
{$ELSE}
function ToolHere(T: TTool; const Argv: TStrings_; const Dir: AnsiString): Integer;
var
  L: TStrings_;
  A: array of PChar;
  Exe: AnsiString;
  I, St: LongInt;
  Pid, R: TPid;
begin
  Exe := ToolPath(T);
  if Exe = '' then Exit(-1);
  L := WithLead(T, Argv);
  SetLength(A, Length(L) + 2);
  A[0] := PChar(Exe);
  for I := 0 to High(L) do A[I + 1] := PChar(L[I]);
  A[High(A)] := nil;
  Pid := fpFork;
  if Pid < 0 then Exit(-1);
  if Pid = 0 then
  begin
    for I := 1 to 31 do fpSignal(I, SignalHandler(SIG_DFL));
    if fpChDir(PChar(Dir)) <> 0 then ;
    fpExecve(PChar(Exe), @A[0], envp);
    fpExit(127);
  end;
  St := 0;
  repeat R := fpWaitPid(Pid, St, 0) until (R = Pid) or ((R < 0) and (fpGetErrno <> ESysEINTR));
  if R <> Pid then Exit(-1);
  if wIfExited(St) then Result := wExitStatus(St) else Result := 128 + wTermSig(St);
  if Result = 127 then Result := -1;
end;
{$ENDIF}

function NextLine(var S: RawByteString; out L: AnsiString): Boolean;
var
  I: Integer;
begin
  Result := S <> '';
  if not Result then Exit;
  I := Pos(#10, S);
  if I = 0 then I := Length(S) + 1;
  L := Copy(S, 1, I - 1);
  if (L <> '') and (L[Length(L)] = #13) then SetLength(L, Length(L) - 1);
  System.Delete(S, 1, I);
end;

function StartsWith(const S, A: AnsiString): Boolean;
begin
  Result := Copy(S, 1, Length(A)) = A;
end;

function Message_(P: TProc; const Mark: AnsiString): AnsiString;
var
  S: RawByteString;
  L: AnsiString;
begin
  Result := '';
  S := P.Err_;
  while NextLine(S, L) do
  begin
    L := Trim(L);
    if StartsWith(L, Mark) then Exit(Trim(Copy(L, Length(Mark) + 1, MaxInt)));
  end;
end;

function ToolError(P: TProc): AnsiString;
var
  S: RawByteString;
  L: AnsiString;
begin
  Result := Message_(P, 'Error:');
  if (Result <> '') or (P.ExitCode = 0) then Exit;
  Result := Message_(P, 'Warning:');
  if Result <> '' then Exit;
  S := P.Err_;
  while NextLine(S, L) do
  begin
    L := Trim(L);
    { notes about tags or the database being created are not the problem }
    if (L = '') or StartsWith(L, 'tmsu: new ') or
       (StartsWith(L, 'tmsu: ') and (Copy(L, Length(L) - 18, 19) = ': creating database')) then Continue;
    if StartsWith(L, 'tmsu: ') then System.Delete(L, 1, 6);
    Exit(L);
  end;
  Result := 'The tool stopped with code ' + IntToStr(P.ExitCode);
end;

function ToolWarning(P: TProc): AnsiString;
begin
  Result := '';
  if P.ExitCode = 0 then Result := Message_(P, 'Warning:');
  if StartsWith(Result, '[minor] ') then System.Delete(Result, 1, 8);
end;

{ ===== TMSU ============================================================= }

function TagRoot(const Dir: AnsiString): AnsiString;
var
  P: AnsiString;
begin
  { the order TMSU itself uses }
  P := EnvStr('TMSU_DB');
  if P <> '' then
  begin
    if not Exists(P) then Exit('');
    P := ParentOf(FullPath(P, Dir));
    if NameOf(P) = '.tmsu' then P := ParentOf(P);
    Exit(P);
  end;
  P := Dir;
  while P <> '' do
  begin
    if Exists(JoinPath(JoinPath(P, '.tmsu'), 'db')) then Exit(P);
    P := ParentOf(P);
  end;
  Result := '';
  if Exists(JoinPath(JoinPath(HomeDir, '.tmsu'), 'default.db')) then Result := HomeDir;
end;

function Batches(const L: TStrings_): TBatches;
const
  Most = 24000;                       { characters; Windows allows 32767 }
var
  I, J, N: Integer;
  D: AnsiString;
begin
  Result := nil;
  N := 0;
  for I := 0 to High(L) do
  begin
    D := ParentOf(L[I]);
    if D = '' then D := L[I];
    J := High(Result);
    if (J < 0) or not SameName(Result[J].Dir, D) or (N + Length(L[I]) > Most) then
    begin
      SetLength(Result, Length(Result) + 1);
      J := High(Result);
      Result[J].Dir := D; Result[J].Files := nil;
      N := 0;
    end;
    Add_(Result[J].Files, L[I]);
    Inc(N, Length(L[I]) + 3);
  end;
end;

{ Splits at the first equals sign that is not written \= }
function TagSplit(const Tag: AnsiString; out Name, Value: AnsiString): Boolean;
var
  I: Integer;
begin
  Name := ''; Value := '';
  Result := False;
  I := 1;
  while I <= Length(Tag) do
  begin
    if (Tag[I] = '\') and (I < Length(Tag)) and (Tag[I + 1] = '=') then begin Name := Name + '='; Inc(I, 2); Continue end;
    if Tag[I] = '=' then begin Value := Copy(Tag, I + 1, MaxInt); Exit(True) end;
    Name := Name + Tag[I];
    Inc(I);
  end;
end;

function TagProblem(const Tag: AnsiString): AnsiString;
var
  N, V: AnsiString;
  I: Integer;
  Eq: Boolean;
begin
  Eq := TagSplit(Tag, N, V);
  if Trim(N) = '' then Exit('A tag needs a name');
  if Eq and (Trim(V) = '') then Exit('Type a value after the equals sign');
  if (N = '.') or (N = '..') then Exit('This name is reserved');
  for I := 1 to Length(N) do if N[I] in ['/', '\'] then Exit('A tag cannot contain ' + N[I]);
  for I := 1 to Length(Tag) do if Tag[I] < ' ' then Exit('A tag cannot contain a line break or tab');
  { these are operators in searches }
  case LowerCase(N) of
    'and', 'or', 'not', 'eq', 'ne', 'lt', 'gt', 'le', 'ge':
      Exit('"' + N + '" has a meaning in searches. Choose another name');
  end;
  Result := '';
end;

{ TMSU reads a --tags list twice: first as words, then each as NAME=VALUE }
function Encode(const Tag: AnsiString): AnsiString;
var
  N, V: AnsiString;

  function Inner(const S: AnsiString; Eq: Boolean): AnsiString;
  var
    I: Integer;
  begin
    Result := '';
    for I := 1 to Length(S) do
    begin
      if (S[I] = '\') or (Eq and (S[I] = '=')) then Result := Result + '\';
      Result := Result + S[I];
    end;
  end;

  function Outer(const S: AnsiString): AnsiString;
  var
    I: Integer;
  begin
    Result := '';
    for I := 1 to Length(S) do
    begin
      if S[I] in ['\', ' ', '"', ''''] then Result := Result + '\';
      Result := Result + S[I];
    end;
  end;

begin
  if TagSplit(Tag, N, V) then Result := Outer(Inner(N, True) + '=' + Inner(V, False))
  else Result := Outer(Inner(N, True));
end;

procedure AddReal(var L: TStrings_; const Files: TStrings_);
var
  I: Integer;
  D, Was, Real: AnsiString;
begin
  Was := ''; Real := '';
  for I := 0 to High(Files) do
  begin
    D := ParentOf(Files[I]);
    if D = '' then begin Add_(L, Files[I]); Continue end;
    if D <> Was then begin Was := D; Real := RealCase(D) end;
    { the panels of the terminal interface show folders in capitals }
    if DirExists_(Files[I]) then Add_(L, RealCase(Files[I])) else Add_(L, JoinPath(Real, NameOf(Files[I])));
  end;
end;

function TagArgs(Add: Boolean; const Tags, Files: TStrings_): TStrings_;
var
  I: Integer;
  T: AnsiString;
begin
  T := '';
  for I := 0 to High(Tags) do begin if I > 0 then T := T + ' '; T := T + Encode(Tags[I]) end;
  if Add then Result := Lst_(['tag', '--tags=' + T]) else Result := Lst_(['untag', '--tags=' + T]);
  { callers pass full paths, so none can look like an option }
  AddReal(Result, Files);
end;

function TagListArgs(const Files: TStrings_; Explicit_: Boolean): TStrings_;
begin
  Result := Lst_(['tags', '--name=always']);
  if Explicit_ then Add_(Result, '--explicit');
  AddReal(Result, Files);
end;

{ TMSU writes "path: tag tag=value", escaping what would be ambiguous }
function ParseTagged(const S: RawByteString; const Dir: AnsiString): TTaggedList;
var
  R: RawByteString;
  L, W_: AnsiString;
  I: Integer;
begin
  Result := nil;
  R := S;
  while NextLine(R, L) do
  begin
    W_ := '';
    I := 1;
    while (I <= Length(L)) and (L[I] <> ':') do
    begin
      if (L[I] = '\') and (I < Length(L)) then Inc(I);
      W_ := W_ + L[I];
      Inc(I);
    end;
    if (I > Length(L)) or (W_ = '') then Continue;
    SetLength(Result, Length(Result) + 1);
    with Result[High(Result)] do
    begin
      Path := FullPath(W_, Dir);
      Tags := nil;
      Inc(I);
      W_ := '';
      while I <= Length(L) do
      begin
        if (L[I] = '\') and (I < Length(L)) and (L[I + 1] = ' ') then begin W_ := W_ + ' '; Inc(I, 2); Continue end;
        if L[I] = ' ' then begin if W_ <> '' then Add_(Tags, W_); W_ := '' end
        else W_ := W_ + L[I];
        Inc(I);
      end;
      if W_ <> '' then Add_(Tags, W_);
    end;
  end;
end;

function ParseTagNames(const S: RawByteString): TStrings_;
var
  R: RawByteString;
  L: AnsiString;
begin
  Result := nil;
  R := S;
  while NextLine(R, L) do
    if L <> '' then Add_(Result, StringReplace(L, '\ ', ' ', [rfReplaceAll]));
end;

function QueryArgs(const Query: AnsiString): TStrings_;
begin
  Result := Lst_(['files', '-0', '--', Query]);
end;

function QueryWord(const Tag: AnsiString): AnsiString;
var
  N, V: AnsiString;
  Eq: Boolean;

  function Esc(const S: AnsiString): AnsiString;
  var
    I: Integer;
  begin
    Result := '';
    for I := 1 to Length(S) do
    begin
      if S[I] in ['\', ' ', '(', ')', '<', '>', '=', '!'] then Result := Result + '\';
      Result := Result + S[I];
    end;
  end;

begin
  Eq := TagSplit(Tag, N, V);
  Result := Esc(N);
  if Eq then Result := Result + ' = ' + Esc(V);
end;

function ParseFiles(const S: RawByteString; const Dir: AnsiString): TStrings_;
var
  I, A: Integer;
begin
  Result := nil;
  A := 1;
  for I := 1 to Length(S) do
    if S[I] = #0 then
    begin
      if I > A then Add_(Result, FullPath(Copy(S, A, I - A), Dir));
      A := I + 1;
    end;
end;

function KeepTagsArgs(const A, B: AnsiString; out Args: TStrings_; out Dir: AnsiString): Boolean;
var
  R: AnsiString;
begin
  Args := nil;
  Dir := ParentOf(A);
  while (Dir <> '') and not DirExists_(Dir) do Dir := ParentOf(Dir);
  Result := False;
  if Dir = '' then Exit;
  R := TagRoot(Dir);
  { outside the folder the database covers, another database (or none) applies }
  if (R = '') or not SameName(R, TagRoot(ParentOf(B))) or (ToolPath(tlTmsu) = '') then Exit;
  R := A;
  if ParentOf(A) <> '' then R := JoinPath(RealCase(ParentOf(A)), NameOf(A));
  Args := Lst_(['repair', '--manual', R, RealCase(B)]);
  Result := True;
end;

procedure KeepTags(const A, B: AnsiString);
var
  L: TStrings_;
  D: AnsiString;
begin
  if KeepTagsArgs(A, B, L, D) then ToolRun(tlTmsu, L, D).Free;
end;

{ ===== ELinks =========================================================== }

function IsWebPage(const Path: AnsiString): Boolean;
begin
  case ExtOf(NameOf(Path)) of
    'htm', 'html', 'xhtml', 'xht', 'shtml': Result := True;
  else Result := False;
  end;
end;

function FileUrl(const Path: AnsiString): AnsiString;
var
  I: Integer;
  P: AnsiString;
begin
  P := {$IFDEF MSWINDOWS}'/' + StringReplace(Path, '\', '/', [rfReplaceAll]){$ELSE}Path{$ENDIF};
  Result := 'file://';
  for I := 1 to Length(P) do
    if P[I] in ['A'..'Z', 'a'..'z', '0'..'9', '/', '.', '-', '_', '~', ':'] then Result := Result + P[I]
    else Result := Result + '%' + IntToHex(Ord(P[I]), 2);
end;

function Scheme(const Url: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while (I <= Length(Url)) and (Url[I] in ['A'..'Z', 'a'..'z', '0'..'9', '+', '-', '.']) do Inc(I);
  if (I > 1) and (I <= Length(Url)) and (Url[I] = ':') then Result := LowerCase(Copy(Url, 1, I - 1));
end;

function WebAddress(const Typed, Dir: AnsiString; out Why: AnsiString): AnsiString;
var
  X, F, H: AnsiString;
  I: Integer;
begin
  Why := ''; Result := '';
  X := Trim(Typed);
  if X = '' then begin Why := 'Type an address first.'; Exit end;
  for I := 1 to Length(X) do if X[I] < ' ' then begin Why := 'An address cannot contain a line break.'; Exit end;
  if Pos('://', X) > 1 then
  begin
    case Scheme(X) of
      'http', 'https', 'ftp', 'file': Result := StringReplace(X, ' ', '%20', [rfReplaceAll]);
    else Why := 'Only http, https, ftp and file addresses work here.';
    end;
    Exit;
  end;
  case Scheme(X) of
    'mailto', 'javascript', 'data', 'tel', 'about':
      begin Why := 'Only http, https, ftp and file addresses work here.'; Exit end;
  end;
  { a file when it looks like one: "example.com" could be both }
  F := FullPath(X, Dir);
  if (IsWebPage(X) or (Pos('/', X) = 1) or (Pos('.', X) = 1) or (X[1] = '~') or (Pos('\', X) > 0)) and
     Exists(F) and not DirExists_(F) then Exit(FileUrl(F));
  if Pos(' ', X) > 0 then begin Why := 'This is not an address. It should look like example.com'; Exit end;
  if X[1] in ['/', '.', '\', '-'] then begin Why := X + ' was not found.'; Exit end;
  H := LowerCase(X);
  if (Pos('localhost', H) = 1) or (Pos('127.', H) = 1) or (Pos('[::1]', H) = 1) then Result := 'http://' + X
  else Result := 'https://' + X;
end;

function WebMayGo(const From, Url: AnsiString): Boolean;
begin
  case Scheme(Url) of
    'http', 'https', 'ftp': Result := True;
    'file': Result := Scheme(From) = 'file';
  else Result := False;
  end;
end;

function WebHost(const Url: AnsiString): AnsiString;
var
  I: Integer;
begin
  if Scheme(Url) = 'file' then Exit('This computer');
  Result := Copy(Url, Pos('://', Url) + 3, MaxInt);
  I := 1;
  while (I <= Length(Result)) and not (Result[I] in ['/', '?', '#']) do Inc(I);
  SetLength(Result, I - 1);
  { what stands before an @ is a name and password, not the site }
  while Pos('@', Result) > 0 do System.Delete(Result, 1, Pos('@', Result));
end;

function WebReadArgs(const Url: AnsiString; Cols: Integer): TStrings_;
begin
  Result := Lst_(['-no-home', '-no-connect', '-dump', '1', '-dump-charset', 'utf-8', '-dump-width', IntToStr(Cols),
                  '-no-references', '-no-numbering', '-eval', 'set document.dump.terminal_hyperlinks = 1']);
  { a file on this computer has no business on the network }
  if Scheme(Url) = 'file' then begin Add_(Result, '-localhost'); Add_(Result, '1') end;
  Add_(Result, Url);
end;

function WebHereArgs(const Url: AnsiString): TStrings_;
var
  D: AnsiString;
begin
  D := JoinPath(ConfigDir, 'elinks');
  MakeDirs(D);
  { each window on its own, which would keep it from saving bookmarks and the like }
  Result := Lst_(['-no-connect', '-touch-files', '-config-dir', D]);
  if Url <> '' then Add_(Result, Url);
end;

{ ELinks knows \\server\share as /UNC/server/share }
function Share(const Url: AnsiString): AnsiString;
begin
  Result := Url;
{$IFDEF MSWINDOWS}
  if StartsWith(Url, 'file:///UNC/') then Result := 'file://///' + Copy(Url, 13, MaxInt);
{$ENDIF}
end;

function ParseWeb(const S: RawByteString): TWebPage;
var
  I, J, N, Ln, Cur, Prev, From: Integer;
  X, Url, Text: AnsiString;
  Bold: Boolean;

  { ends the run of characters that look the same }
  procedure Cut;
  var
    N: Integer;
  begin
    N := Length(Text) + 1;      { a line has a Text of its own }
    if (N > From) and ((Cur > 0) or Bold) then
      with Result.Lines[Ln] do
      begin
        SetLength(Spans, Length(Spans) + 1);
        Spans[High(Spans)].P := From; Spans[High(Spans)].L := N - From;
        Spans[High(Spans)].Link := Cur; Spans[High(Spans)].Bold := Bold;
      end;
    From := N;
  end;

  procedure Osc(const O: AnsiString);
  var
    K, C: Integer;
  begin
    if StartsWith(O, '0;') then Result.Title := Trim(Copy(O, 3, MaxInt))
    else if StartsWith(O, '7;') then Result.Url := Share(Copy(O, 3, MaxInt))
    else if StartsWith(O, '1;type=') then Result.Kind := Copy(O, 8, MaxInt)
    else if O = '1;form' then Result.Form := True
    else if StartsWith(O, '1;#') then
    begin
      K := Length(O);
      while (K > 3) and (O[K] <> '=') do Dec(K);
      SetLength(Result.Anchors, Length(Result.Anchors) + 1);
      Result.Anchors[High(Result.Anchors)].Name := Copy(O, 4, K - 4);
      Val(Copy(O, K + 1, 9), Result.Anchors[High(Result.Anchors)].Line, C);
    end
    else if StartsWith(O, '8;;') then
    begin
      Cut;
      Url := Share(Copy(O, 4, MaxInt));
      if Url = '' then begin if Cur > 0 then Prev := Cur; Cur := 0; Exit end;
      { a link that goes on in the next line is still one link }
      if (Prev > 0) and (Result.Links[Prev - 1].Url = Url) and (Result.Links[Prev - 1].Line < Ln) and
         (Trim(Text) = '') and (Prev = Length(Result.Links)) then begin Cur := Prev; Exit end;
      SetLength(Result.Links, Length(Result.Links) + 1);
      Cur := Length(Result.Links);
      Result.Links[Cur - 1].Url := Url;
      Result.Links[Cur - 1].Line := Ln;
    end;
  end;

begin
  Result := Default(TWebPage);
  N := 0;
  for I := 1 to Length(S) do if S[I] = #10 then Inc(N);
  SetLength(Result.Lines, N + 1);
  Ln := 0; Cur := 0; Prev := 0; From := 1; Text := ''; Bold := False;
  I := 1;
  while I <= Length(S) do
  begin
    case S[I] of
      #10:
        begin
          Cut;
          Result.Lines[Ln].Text := Text;
          Inc(Ln);
          Text := ''; From := 1;
        end;
      #13: ;
      #27:
        if (I < Length(S)) and (S[I + 1] = ']') then
        begin
          J := I + 2;
          while (J < Length(S)) and not ((S[J] = #27) and (S[J + 1] = '\')) do Inc(J);
          Osc(Copy(S, I + 2, J - I - 2));
          I := J + 1;
        end
        else begin
          J := I + 1;
          while (J < Length(S)) and not (S[J] in ['A'..'Z', 'a'..'z']) do Inc(J);
          X := Copy(S, I, J - I + 1);
          if X = #27'[1m' then begin Cut; Bold := True end
          else if X = #27'[22m' then begin Cut; Bold := False end;
          I := J;
        end;
    else
      { whole runs at once: pages can be long }
      J := I;
      while (J <= Length(S)) and not (S[J] in [#10, #13, #27]) do Inc(J);
      Text := Text + Copy(S, I, J - I);
      I := J - 1;
    end;
    Inc(I);
  end;
  Cut;
  Result.Lines[Ln].Text := Text;
  { nothing but the header, or empty lines at the end }
  N := Length(Result.Lines);
  while (N > 0) and (Result.Lines[N - 1].Text = '') do Dec(N);
  SetLength(Result.Lines, N);
  for I := 0 to N - 1 do
    for J := 0 to High(Result.Lines[I].Spans) do
      with Result.Lines[I].Spans[J] do
        if Link > 0 then
        begin
          X := Copy(Result.Lines[I].Text, P, L);
          if Result.Links[Link - 1].Text <> '' then X := Result.Links[Link - 1].Text + ' ' + X;
          Result.Links[Link - 1].Text := X;
        end;
end;

{ ===== ExifTool ========================================================= }

type
  TCommon = record Title, Name, Pdf: AnsiString end;

const
  { What people look for first, always listed even when empty. The MWG names
    keep EXIF, IPTC and XMP copies of one fact in step. }
  Commons: array[0..6] of TCommon = (
    (Title: 'Title';       Name: 'XMP-dc:Title';         Pdf: 'PDF:Title'),
    (Title: 'Description'; Name: 'MWG:Description';      Pdf: 'PDF:Subject'),
    (Title: 'Keywords';    Name: 'MWG:Keywords';         Pdf: 'PDF:Keywords'),
    (Title: 'Author';      Name: 'MWG:Creator';          Pdf: 'PDF:Author'),
    (Title: 'Copyright';   Name: 'MWG:Copyright';        Pdf: 'XMP-dc:Rights'),
    (Title: 'Date taken';  Name: 'MWG:DateTimeOriginal'; Pdf: ''),
    (Title: 'Rating';      Name: 'MWG:Rating';           Pdf: ''));

function MetaReadArgs(const Files: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := Lst_(['-use', 'MWG', '-j', '-l', '-G1', '-a', '-sep', ', ']);
  for I := 0 to High(Files) do Add_(Result, Files[I]);
end;

function MetaNameProblem(const Name: AnsiString): AnsiString;
var
  I: Integer;
  L: AnsiString;
begin
  Result := '';
  if Name = '' then Exit('A field needs a name');
  for I := 1 to Length(Name) do
    if not (Name[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_', '-', ':', '#']) then
      Exit(Name + ' is not a field name');
  if Name[1] = '-' then Exit(Name + ' is not a field name');
  L := LowerCase(Name);
  while Pos(':', L) > 0 do System.Delete(L, 1, Pos(':', L));
  if (L <> '') and (L[Length(L)] = '#') then SetLength(L, Length(L) - 1);
  { to ExifTool, writing these renames, moves or links the file }
  case L of
    'filename', 'directory', 'hardlink', 'symlink', 'testname', 'all':
      Result := Name + ' cannot be set here';
  end;
end;

function MetaSetArgs(const Pairs, Files: TStrings_; Backup: Boolean): TStrings_;
var
  I: Integer;
begin
  Result := Lst_(['-use', 'MWG', '-sep', ', ']);
  if not Backup then Add_(Result, '-overwrite_original');
  for I := 0 to High(Pairs) do Add_(Result, '-' + Pairs[I]);
  for I := 0 to High(Files) do Add_(Result, Files[I]);
end;

function MetaStripArgs(const Files: TStrings_; Backup: Boolean): TStrings_;
var
  I: Integer;
begin
  { orientation and colour are not about anyone, and pictures look wrong without them }
  Result := Lst_(['-all=', '-tagsfromfile', '@', '-ColorSpaceTags', '-Orientation']);
  if not Backup then Add_(Result, '-overwrite_original');
  for I := 0 to High(Files) do Add_(Result, Files[I]);
end;

function MetaUndoArgs(const Files: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := Lst_(['-restore_original']);
  for I := 0 to High(Files) do Add_(Result, Files[I]);
end;

function GroupTitle(const Group: AnsiString): AnsiString;
begin
  case Group of
    'IFD0': Result := 'Image (EXIF)';
    'ExifIFD': Result := 'Camera (EXIF)';
    'IFD1': Result := 'Thumbnail (EXIF)';
    'GPS': Result := 'Location (GPS)';
    'Composite': Result := 'Calculated';
    'ExifTool': Result := 'ExifTool';
    'MWG': Result := 'Summary';
  else Result := StringReplace(Group, '_', ' ', [rfReplaceAll]);
  end;
end;

{ One file: everything. Several: the summary, with what they have in common. }
function MergeMeta(const M: TMetaFiles): TMetaRows;
var
  I, J, K: Integer;
begin
  Result := nil;
  if M = nil then Exit;
  if Length(M) = 1 then Exit(M[0].Rows);
  for J := 0 to High(M[0].Rows) do
  begin
    if not M[0].Rows[J].Common then Break;
    SetLength(Result, J + 1);
    Result[J] := M[0].Rows[J];
    for I := 1 to High(M) do
      for K := 0 to High(M[I].Rows) do
        if (M[I].Rows[K].Title = Result[J].Title) and M[I].Rows[K].Common then
        begin
          if M[I].Rows[K].Value <> Result[J].Value then Result[J].Value := Differ;
          Break;
        end;
  end;
end;

function ParseMeta(const S: RawByteString): TMetaFiles;
var
  I: Integer;
  Key, Sub, V: AnsiString;
  All: TMetaRows;

  procedure Blank;
  begin
    while (I <= Length(S)) and (S[I] in [#9, #10, #13, ' ', ',', ':']) do Inc(I);
  end;

  function Hex4(P: Integer): LongWord;
  var
    C: Integer;
  begin
    Val('$' + Copy(S, P, 4), Result, C);
    if C <> 0 then Result := $FFFD;
  end;

  { A string, number or word. Lists were already joined by -sep; one that still
    arrives as a list (an older ExifTool) is joined here. }
  function Scalar: AnsiString;
  var
    U: LongWord;
    N: Integer;
  begin
    Result := '';
    Blank;
    if I > Length(S) then Exit;
    if S[I] = '"' then
    begin
      Inc(I);
      while (I <= Length(S)) and (S[I] <> '"') do
      begin
        if S[I] <> '\' then begin Result := Result + S[I]; Inc(I); Continue end;
        Inc(I);
        if I > Length(S) then Break;
        case S[I] of
          'n', 'r', 't': Result := Result + ' ';
          'b', 'f': ;
          'u':
            begin
              U := Hex4(I + 1);
              Inc(I, 4);
              if (U >= $D800) and (U < $DC00) and (Copy(S, I + 1, 2) = '\u') then
              begin
                U := $10000 + ((U and $3FF) shl 10) or (Hex4(I + 3) and $3FF);
                Inc(I, 6);
              end;
              if U < 32 then
              else if U < $80 then Result := Result + Chr(U)
              else if U < $800 then Result := Result + Chr($C0 or (U shr 6)) + Chr($80 or (U and $3F))
              else if U < $10000 then
                Result := Result + Chr($E0 or (U shr 12)) + Chr($80 or ((U shr 6) and $3F)) + Chr($80 or (U and $3F))
              else
                Result := Result + Chr($F0 or (U shr 18)) + Chr($80 or ((U shr 12) and $3F)) +
                          Chr($80 or ((U shr 6) and $3F)) + Chr($80 or (U and $3F));
            end;
        else Result := Result + S[I];
        end;
        Inc(I);
      end;
      Inc(I);
    end
    else if S[I] in ['[', '{'] then
    begin
      Inc(I);
      repeat
        Blank;
        if (I > Length(S)) or (S[I] in [']', '}']) then Break;
        if Result <> '' then Result := Result + ', ';
        Result := Result + Scalar;
      until False;
      Inc(I);
    end
    else begin
      N := I;
      while (I <= Length(S)) and not (S[I] in [',', '}', ']', #10, #13, ' ']) do Inc(I);
      Result := Copy(S, N, I - N);
      if I = N then Inc(I);
    end;
  end;

  procedure Finish(const Path: AnsiString);
  var
    K, J: Integer;
    R: TMetaRow;
    Pdf: Boolean;
    Nm: AnsiString;

    function Get(const Full: AnsiString): AnsiString;
    var
      N: Integer;
    begin
      Result := '';
      for N := 0 to High(All) do
        if All[N].Group + ':' + All[N].Name = Full then Exit(All[N].Value);
    end;

    procedure Put_(const X: TMetaRow);
    begin
      with Result[High(Result)] do begin SetLength(Rows, Length(Rows) + 1); Rows[High(Rows)] := X end;
    end;

  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Path := Path;
    Result[High(Result)].Rows := nil;
    Pdf := Get('File:FileType') = 'PDF';
    for K := 0 to High(Commons) do
    begin
      if Pdf then Nm := Commons[K].Pdf else Nm := Commons[K].Name;
      if Nm = '' then Continue;
      R := Default(TMetaRow);
      J := Pos(':', Nm);
      R.Group := Copy(Nm, 1, J - 1); R.Name := Copy(Nm, J + 1, MaxInt);
      R.Title := Commons[K].Title;
      R.Value := Get(Nm);
      { releases differ in how they label the reconciled values }
      if (R.Value = '') and (R.Group = 'MWG') then R.Value := Get('Composite:' + R.Name);
      R.CanEdit := True; R.Common := True;
      Put_(R);
    end;
    for K := 0 to High(All) do
      with All[K] do
      begin
        { the file panel already shows what the file system knows }
        if (Group = 'System') or (Group = 'MWG') then Continue;
        if (Group = 'ExifTool') and (Name <> 'Warning') and (Name <> 'Error') then Continue;
        CanEdit := (Group <> 'File') and (Group <> 'ExifTool') and (Group <> 'Composite') and
                   (Copy(Group, 1, 3) <> 'ICC') and (MetaNameProblem(Name) = '');
        Put_(All[K]);
      end;
  end;

var
  Src: AnsiString;
  R: TMetaRow;
begin
  Result := nil;
  I := 1;
  while I <= Length(S) do
  begin
    { one object per file }
    if S[I] <> '{' then begin Inc(I); Continue end;
    Inc(I);
    All := nil; Src := '';
    repeat
      Blank;
      if (I > Length(S)) or (S[I] = '}') then Break;
      Key := Scalar;
      Blank;
      if I > Length(S) then Break;
      if S[I] <> '{' then begin V := Scalar; if Key = 'SourceFile' then Src := V; Continue end;
      Inc(I);
      R := Default(TMetaRow);
      R.Group := Copy(Key, 1, Pos(':', Key) - 1);
      R.Name := Copy(Key, Pos(':', Key) + 1, MaxInt);
      repeat
        Blank;
        if (I > Length(S)) or (S[I] = '}') then Break;
        Sub := Scalar;
        V := Scalar;
        if Sub = 'desc' then R.Title := V
        else if Sub = 'val' then R.Value := V;
      until False;
      Inc(I);
      if R.Title = '' then R.Title := R.Name;
      SetLength(All, Length(All) + 1);
      All[High(All)] := R;
    until False;
    Inc(I);
{$IFDEF MSWINDOWS}
    Src := StringReplace(Src, '/', '\', [rfReplaceAll]);
{$ENDIF}
    if Src <> '' then Finish(Src);
  end;
end;

end.
