{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - resumable file operations
//  A job is a state machine advanced in small time slices, so the interface
//  stays live without threads (which would drag libc into the static ELF).
//
//  Safety rules:
//   - an existing file is only replaced after its replacement is complete
//   - a source is only removed after its copy closed without error
//   - links are never followed when deleting
//
/////////////////////////////////////////////////////////////////////////}
unit dngjob;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs;

type
  TJobKind = (jkCopy, jkMove, jkTrash, jkDelete);
  TJobState = (jsScan, jsRun, jsAsk, jsDone);
  { the last two are only policies: replace what is older, and write behind what is there }
  TAnswer = (anReplace, anSkip, anKeepBoth, anReplaceAll, anSkipAll, anKeepAll, anCancel, anNewer, anAppend);

  TOpKind = (opMkDir, opFile, opLink, opRmDir, opDel, opTrash);

  TOp = record
    Kind: TOpKind;
    Src, Dst: AnsiString;
    Size: Int64;
  end;

  TFrame = record
    Src, Dst: AnsiString;
    L: TEntries;
    I: Integer;
  end;

  TJob = class
  private
    Srcs, Dsts: TStrings_;
    SrcI: Integer;
    DstDir, DstName: AnsiString;
    Stack: array of TFrame;
    Ops: array of TOp;
    NOps, OpI: Integer;
    FIn, FOut: TFile_;
    Temp, Target: AnsiString;
    TargetOld, Behind, Checking, RoomOk, Across: Boolean;
    NMoved, NMade, NGone: Integer;
    Buf2: array of Byte;
    Buf: array of Byte;
    Policy: TAnswer;
    HavePolicy, Answered: Boolean;
    Answer_: TAnswer;
    Failed: array of AnsiString;     { sources that must survive }
    procedure Add(K: TOpKind; const S, D: AnsiString; Size: Int64);
    procedure Went(const A, B: AnsiString);
    procedure Trim_;
    function  NewDirs(const D: AnsiString): Boolean;
    function  Same: Boolean;
    procedure ScanStep;
    procedure ScanItem(const S, D: AnsiString; const E: TEntry);
    procedure RunStep;
    procedure BeginFile;
    procedure FinishFile;
    procedure Drop;
  protected
    procedure Err(const P, Why: AnsiString);
  public
    Kind: TJobKind;
    State: TJobState;
    Cancelled: Boolean;
    Errors: TStrings_;
    FilesDone, FilesTotal, Skipped: LongInt;
    BytesDone, BytesTotal: Int64;
    Started: QWord;
    Current: AnsiString;             { path being worked on }
    AskSrc, AskDst: AnsiString;
    { these three are complete when the job is done }
    Moved: TStrings_;                { from, to, from, to... }
    Made: TStrings_;                 { what was not there before, folders before what is in them }
    Gone: TStrings_;                 { folders that a move left empty and removed }
    Replaced: LongInt;               { files that were there and are no more }
    Ends: TStrings_;                 { for every source where it goes; '' when it did not begin }
    Verify: Boolean;                 { read every copy again }
    Room: Int64;                     { with AskDst = '' the question is whether to go on with only so much free }
    { another question, with a text or a password when AskInput is 1 or 2. The last button is the harmless one }
    Title, AskTitle: AnsiString;     { Title: what it does, when the kind does not say it }
    AskLines, AskButtons: TStrings_;
    AskInput: Integer;
    { NewName: rename a single source on the way; '' keeps names }
    constructor Create(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
    { every source has a place of its own to go to }
    constructor CreateTo(AKind: TJobKind; const ASrcs, ADsts: TStrings_);
    destructor Destroy; override;
    procedure Step(BudgetMs: Integer); virtual;
    procedure Answer(A: TAnswer); virtual;
    procedure Reply(Button: Integer; const S: AnsiString); virtual;
    procedure SetPolicy(A: TAnswer);
    procedure Cancel; virtual;
    { what it was given to do, and where each of them went; '' when that was not begun }
    property Sources: TStrings_ read Srcs;
    { whether something in it, or itself, was skipped or failed }
    function  Tainted(const Dir: AnsiString): Boolean;
    function  Fine(const Src: AnsiString): Boolean;
  end;

{ "name (2).ext" that does not exist yet }
function FreeName(const P: AnsiString): AnsiString;
{ What was typed as the place for these: a folder, which is made when it is missing, or for one
  of them its new name too. False: Why says what is wrong with it }
function PlaceFor(const Src: TStrings_; const Typed, Base: AnsiString; out Dir, NewName, Why: AnsiString): Boolean;

implementation

uses SysUtils;

const
  BufSize = 1024 * 1024;

function FreeName(const P: AnsiString): AnsiString;
var
  Nm, Ext: AnsiString;
  I: Integer;
begin
  Nm := NameOf(P);
  Ext := ExtOf(Nm);
  if (Ext <> '') and not DirExists_(P) then
  begin
    Ext := Copy(Nm, Length(Nm) - Length(Ext), MaxInt);
    Nm := Copy(Nm, 1, Length(Nm) - Length(Ext));
  end
  else Ext := '';
  I := 2;
  repeat
    Result := JoinPath(ParentOf(P), Nm + ' (' + IntToStr(I) + ')' + Ext);
    Inc(I);
  until not Exists(Result);
end;

function PlaceFor(const Src: TStrings_; const Typed, Base: AnsiString; out Dir, NewName, Why: AnsiString): Boolean;
begin
  Dir := ''; NewName := ''; Why := '';
  if Trim(Typed) = '' then begin Why := 'Type a folder first.'; Exit(False) end;
  Dir := FullPath(Typed, Base);
  if not DirExists_(Dir) then
    { one source and an unknown last part: that part is the new name }
    if (Length(Src) = 1) and (Typed[Length(Typed)] <> Sep) and DirExists_(ParentOf(Dir)) then
    begin NewName := NameOf(Dir); Dir := ParentOf(Dir) end
    else if not MakeDirs(Dir) then begin Why := LastErr; Exit(False) end;
  Result := True;
end;

constructor TJob.Create(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
begin
  Kind := AKind;
  Srcs := ASrcs;
  DstDir := ADir;
  DstName := ANewName;
  SetLength(Ends, Length(Srcs));
  FIn := NoFile; FOut := NoFile;
  State := jsScan;
  Started := NowMs;
end;

constructor TJob.CreateTo(AKind: TJobKind; const ASrcs, ADsts: TStrings_);
begin
  Create(AKind, ASrcs, '', '');
  Dsts := ADsts;
end;

destructor TJob.Destroy;
begin
  Drop;
  inherited Destroy;
end;

{ Closes the file in flight and removes its partial copy. }
procedure TJob.Drop;
begin
  if FIn <> NoFile then CloseF(FIn);
  if FOut <> NoFile then CloseF(FOut);
  if Temp <> '' then RemoveFile(Temp);
  FIn := NoFile; FOut := NoFile; Temp := '';
  Behind := False; Checking := False;
end;

procedure TJob.Err(const P, Why: AnsiString);
begin
  SetLength(Errors, Length(Errors) + 1);
  Errors[High(Errors)] := P + ': ' + Why;
  SetLength(Failed, Length(Failed) + 1);
  Failed[High(Failed)] := P;
end;

function TJob.Fine(const Src: AnsiString): Boolean;
begin
  Result := not Tainted(Src);
end;

function TJob.Tainted(const Dir: AnsiString): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Failed) do
    if IsInside(Failed[I], Dir) then Exit(True);
  Result := False;
end;

procedure TJob.Add(K: TOpKind; const S, D: AnsiString; Size: Int64);
begin
  if NOps > High(Ops) then SetLength(Ops, NOps * 2 + 64);
  Ops[NOps].Kind := K;
  Ops[NOps].Src := S; Ops[NOps].Dst := D; Ops[NOps].Size := Size;
  Inc(NOps);
  if K in [opFile, opLink, opDel, opTrash] then
  begin
    Inc(FilesTotal);
    if Size > 0 then Inc(BytesTotal, Size);
  end;
end;

procedure TJob.ScanItem(const S, D: AnsiString; const E: TEntry);
var
  F: TFrame;
begin
  Current := S;
  if IsLinkPath(S) then
  begin
    if Kind = jkDelete then
    begin
      { a directory link is removed as a directory on Windows, as a file on Unix }
{$IFDEF MSWINDOWS}
      if E.IsDir then begin Add(opRmDir, S, '', 0); Exit end;
{$ENDIF}
      Add(opDel, S, '', 0);
    end
{$IFDEF MSWINDOWS}
    else if E.IsDir then Err(S, 'directory links are not copied')
    else Add(opFile, S, D, E.Size);     { copies what the link points to }
{$ELSE}
    else Add(opLink, S, D, 0);
{$ENDIF}
    Exit;
  end;
  if not E.IsDir then
  begin
    if Kind = jkDelete then Add(opDel, S, '', E.Size) else Add(opFile, S, D, E.Size);
    Exit;
  end;
  F.Src := S; F.Dst := D; F.I := 0;
  if not ListDir(S, F.L) then begin Err(S, LastErr); Exit end;
  if Kind <> jkDelete then Add(opMkDir, S, D, 0);
  SetLength(Stack, Length(Stack) + 1);
  Stack[High(Stack)] := F;
end;

procedure Put(var L: TStrings_; var N: Integer; const S: AnsiString);
begin
  if N > High(L) then SetLength(L, N * 2 + 16);
  L[N] := S;
  Inc(N);
end;

procedure TJob.Went(const A, B: AnsiString);
begin
  Put(Moved, NMoved, A);
  Put(Moved, NMoved, B);
end;

procedure TJob.Trim_;
begin
  SetLength(Moved, NMoved);
  SetLength(Made, NMade);
  SetLength(Gone, NGone);
end;

{ Makes a folder with those above it, and keeps which ones were new }
function TJob.NewDirs(const D: AnsiString): Boolean;
begin
  if DirExists_(D) then Exit(True);
  if (ParentOf(D) <> '') and not NewDirs(ParentOf(D)) then Exit(False);
  Result := MakeDir(D);
  if Result then Put(Made, NMade, D);
end;

procedure TJob.ScanStep;
var
  N: Integer;
  S, D, Into: AnsiString;
  E: TEntry;
  Total: Int64;
begin
  N := High(Stack);
  if N >= 0 then
  begin
    if Stack[N].I > High(Stack[N].L) then
    begin
      if Kind in [jkMove, jkDelete] then Add(opRmDir, Stack[N].Src, '', 0);
      SetLength(Stack, N);
      Exit;
    end;
    E := Stack[N].L[Stack[N].I];
    Inc(Stack[N].I);
    ScanItem(JoinPath(Stack[N].Src, E.Name), JoinPath(Stack[N].Dst, E.Name), E);
    Exit;
  end;
  if SrcI > High(Srcs) then
  begin
    State := jsRun;
    { said before the first byte, not after an hour }
    if ((Kind = jkCopy) or Across) and (BytesTotal > 0) and not RoomOk then
    begin
      S := DstDir;
      if (S = '') and (Dsts <> nil) then S := ParentOf(Dsts[0]);
      while (S <> '') and not DirExists_(S) do S := ParentOf(S);
      if (S <> '') and Space(S, Room, Total) and (Room < BytesTotal) then
      begin
        AskSrc := S; AskDst := '';
        State := jsAsk;
      end;
    end;
    Exit;
  end;
  S := Srcs[SrcI];
  if Dsts <> nil then Into := ParentOf(Dsts[SrcI]) else Into := DstDir;
  Inc(SrcI);
  if not Stat(S, E, False) then begin Err(S, LastErr); Exit end;
  if Kind = jkTrash then begin Add(opTrash, S, '', 0); Exit end;
  if Kind = jkDelete then begin ScanItem(S, '', E); Exit end;
  if Dsts <> nil then D := Dsts[SrcI - 1]
  else if DstName <> '' then D := JoinPath(DstDir, DstName)
  else D := JoinPath(DstDir, NameOf(S));
  if E.IsDir and not IsLinkPath(S) and IsInside(D, S) and not SameName(D, S) then
  begin
    Err(S, 'cannot be placed inside itself');
    Exit;
  end;
  if Exists(D) and SameFile(S, D) then
  begin
    if Kind = jkMove then
    begin
      { same file: only a change of letter case is meaningful }
      if (D <> S) and SameName(D, S) then
      begin
        if Rename_(S, D, False) then begin Inc(FilesDone); Went(S, D); Ends[SrcI - 1] := D end else Err(S, LastErr);
      end
      else Err(S, 'source and destination are the same');
      Exit;
    end;
    if not SameName(D, S) then begin Err(S, 'source and destination are the same'); Exit end;
    D := FreeName(D);            { copying onto itself makes a duplicate }
  end;
  Ends[SrcI - 1] := D;
  { fast path: a rename moves any tree instantly within a volume }
  if (Kind = jkMove) and not Exists(D) and NewDirs(Into) then
  begin
    if Rename_(S, D, False) then
    begin
      Inc(FilesTotal); Inc(FilesDone);
      Went(S, D);
      Exit;
    end;
    Across := True;
  end;
  ScanItem(S, D, E);
end;

procedure TJob.BeginFile;
var
  E: TEntry;
  A: TAnswer;
  Then_: TDateTime;
begin
  Target := Ops[OpI].Dst;
  Current := Ops[OpI].Src;
  TargetOld := Stat(Target, E, False);
  if TargetOld then
  begin
    if SameFile(Current, Target) then
    begin
      Err(Current, 'source and destination are the same');
      Inc(OpI);
      Exit;
    end;
    if E.IsDir then
    begin
      Err(Current, 'a folder with this name already exists');
      Inc(OpI);
      Exit;
    end;
    Then_ := E.Time;
    if Answered then A := Answer_
    else if HavePolicy then A := Policy
    else begin
      AskSrc := Current; AskDst := Target;
      State := jsAsk;
      Exit;
    end;
    Answered := False;
    { two seconds: a FAT disk keeps no more }
    if A = anNewer then
      if Stat(Current, E, True) and (E.Time > Then_ + 2 / 86400) then A := anReplace else A := anSkip;
    case A of
      anAppend: Behind := Ops[OpI].Kind = opFile;
      anSkip:
        begin
          Inc(Skipped); Inc(FilesDone); Inc(BytesDone, Ops[OpI].Size);
          SetLength(Failed, Length(Failed) + 1);
          Failed[High(Failed)] := Current;      { keeps its folder from being removed }
          Inc(OpI);
          Exit;
        end;
      anKeepBoth: begin Target := FreeName(Target); TargetOld := False end;
    end;
  end;
  Answered := False;
  if Ops[OpI].Kind = opLink then
  begin
    if TargetOld and not RemoveFile(Target) then Err(Current, LastErr)
    else if not CopyLink(Current, Target) then Err(Current, LastErr)
    else begin
      if TargetOld then Inc(Replaced);
      if Kind = jkMove then
        if RemoveFile(Current) then Went(Current, Target) else Err(Current, LastErr)
      else if not TargetOld then Put(Made, NMade, Target);
    end;
    Inc(FilesDone); Inc(OpI);
    Exit;
  end;
  if (Kind = jkMove) and not Behind and Rename_(Current, Target, TargetOld) then
  begin
    Went(Current, Target);
    if TargetOld then Inc(Replaced);
    Inc(FilesDone); Inc(BytesDone, Ops[OpI].Size); Inc(OpI);
    Exit;
  end;
  if Behind then FIn := OpenRead(Target) else FIn := OpenRead(Current);
  if FIn = NoFile then begin Err(Current, LastErr); Behind := False; Inc(OpI); Exit end;
  Temp := Target + '.dnr-part';
  if Exists(Temp) then RemoveFile(Temp);
  FOut := OpenNew(Temp);
  if FOut = NoFile then
  begin
    Err(Target, LastErr);
    SetLength(Failed, Length(Failed) + 1);
    Failed[High(Failed)] := Current;
    Temp := '';
    Drop;
    Inc(OpI);
  end;
end;

procedure TJob.FinishFile;
var
  Good: Boolean;
begin
  CloseF(FIn); FIn := NoFile;
  Good := CloseF(FOut); FOut := NoFile;
  if Good and Verify and not Checking then
  begin
    { both are read again, in the same small steps }
    FIn := OpenRead(Current);
    FOut := OpenRead(Temp);
    Checking := True;
    if (FIn <> NoFile) and (FOut <> NoFile) then Exit;
    Good := False;
  end;
  if Good then
  begin
    CopyMeta(Current, Temp);
    Good := Rename_(Temp, Target, TargetOld);
  end;
  if not Good then Err(Current, LastErr);
  if Good then if TargetOld then Inc(Replaced) else if Kind = jkCopy then Put(Made, NMade, Target);
  if Good then Temp := '';
  Drop;
  if Good and (Kind = jkMove) then
    if RemoveFile(Current) then Went(Current, Target) else Err(Current, LastErr);
  Inc(FilesDone);
  Inc(OpI);
end;

{ Whether the next piece of the copy is what was meant to be written }
function TJob.Same: Boolean;
var
  N, M: LongInt;
begin
  if Buf2 = nil then SetLength(Buf2, BufSize);
  N := ReadF(FIn, @Buf[0], BufSize);
  M := ReadF(FOut, @Buf2[0], BufSize);
  Result := (N >= 0) and (N = M) and ((N = 0) or (CompareByte(Buf[0], Buf2[0], N) = 0));
  if Result and (N = 0) then FinishFile;
end;

procedure TJob.RunStep;
var
  N: LongInt;
  E: TEntry;
begin
  if FIn <> NoFile then
  begin
    if Buf = nil then SetLength(Buf, BufSize);
    if Checking then
    begin
      if Same then Exit;
      Err(Current, 'the copy is not the same as the file');
      Drop;
      Inc(OpI);
      Exit;
    end;
    N := ReadF(FIn, @Buf[0], BufSize);
    if (N = 0) and Behind then
    begin
      { now what is written behind it }
      Behind := False;
      CloseF(FIn);
      FIn := OpenRead(Current);
      if FIn <> NoFile then Exit;
      N := -1;
    end;
    if N = 0 then begin FinishFile; Exit end;
    if (N < 0) or not WriteF(FOut, @Buf[0], N) then
    begin
      Err(Current, LastErr);
      Drop;
      Inc(OpI);
      Exit;
    end;
    if not Behind then Inc(BytesDone, N);
    Exit;
  end;
  if OpI >= NOps then begin Trim_; State := jsDone; Exit end;
  with Ops[OpI] do
  begin
    Current := Src;
    case Kind of
      opFile, opLink: begin BeginFile; Exit end;
      opMkDir:
        if Stat(Dst, E, True) then
        begin
          if not E.IsDir then Err(Src, 'a file with this name already exists');
        end
        else if not NewDirs(Dst) then Err(Src, LastErr);
      opRmDir:
        { a folder that still holds something skipped or failed must stay }
        if not Tainted(Src) then
          if not RemoveDir_(Src) then Err(Src, LastErr) else if Self.Kind = jkMove then Put(Gone, NGone, Src);
      opDel:
        begin
          if not RemoveFile(Src) then Err(Src, LastErr);
          Inc(FilesDone); Inc(BytesDone, Size);
        end;
      opTrash:
        begin
          if not Trash(Src) then Err(Src, LastErr);
          Inc(FilesDone);
        end;
    end;
  end;
  Inc(OpI);
end;

procedure TJob.Step(BudgetMs: Integer);
var
  T: QWord;
begin
  T := NowMs;
  repeat
    case State of
      jsScan: ScanStep;
      jsRun: RunStep;
    else Exit;
    end;
  until NowMs - T >= QWord(BudgetMs);
end;

procedure TJob.Answer(A: TAnswer);
begin
  if State <> jsAsk then Exit;
  if A = anCancel then begin Cancel; Exit end;
  if AskDst = '' then begin RoomOk := True; State := jsRun; Exit end;
  if A in [anReplaceAll..anKeepAll] then
  begin
    A := TAnswer(Ord(A) - 3);
    SetPolicy(A);
  end;
  Answer_ := A;
  Answered := True;
  State := jsRun;
end;

procedure TJob.Reply(Button: Integer; const S: AnsiString);
begin
  { only what is derived from this asks so }
end;

procedure TJob.SetPolicy(A: TAnswer);
begin
  Policy := A;
  HavePolicy := True;
end;

procedure TJob.Cancel;
begin
  Drop;
  Trim_;
  Cancelled := True;
  State := jsDone;
end;

end.
