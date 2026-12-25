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
  TAnswer = (anReplace, anSkip, anKeepBoth, anReplaceAll, anSkipAll, anKeepAll, anCancel);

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
    Srcs: TStrings_;
    SrcI: Integer;
    DstDir, DstName: AnsiString;
    Stack: array of TFrame;
    Ops: array of TOp;
    NOps, OpI: Integer;
    FIn, FOut: TFile_;
    Temp, Target: AnsiString;
    TargetOld: Boolean;
    Buf: array of Byte;
    Policy: TAnswer;
    HavePolicy, Answered: Boolean;
    Answer_: TAnswer;
    Failed: array of AnsiString;     { sources that must survive }
    procedure Add(K: TOpKind; const S, D: AnsiString; Size: Int64);
    procedure Err(const P, Why: AnsiString);
    procedure Went(const A, B: AnsiString);
    procedure ScanStep;
    procedure ScanItem(const S, D: AnsiString; const E: TEntry);
    procedure RunStep;
    procedure BeginFile;
    procedure FinishFile;
    procedure Drop;
    function  Tainted(const Dir: AnsiString): Boolean;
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
    Moved: TStrings_;                { from, to, from, to... }
    { NewName: rename a single source on the way; '' keeps names }
    constructor Create(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
    destructor Destroy; override;
    procedure Step(BudgetMs: Integer);
    procedure Answer(A: TAnswer);
    procedure SetPolicy(A: TAnswer);
    procedure Cancel;
  end;

{ "name (2).ext" that does not exist yet }
function FreeName(const P: AnsiString): AnsiString;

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

constructor TJob.Create(AKind: TJobKind; const ASrcs: TStrings_; const ADir, ANewName: AnsiString);
begin
  Kind := AKind;
  Srcs := ASrcs;
  DstDir := ADir;
  DstName := ANewName;
  FIn := NoFile; FOut := NoFile;
  State := jsScan;
  Started := NowMs;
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
end;

procedure TJob.Err(const P, Why: AnsiString);
begin
  SetLength(Errors, Length(Errors) + 1);
  Errors[High(Errors)] := P + ': ' + Why;
  SetLength(Failed, Length(Failed) + 1);
  Failed[High(Failed)] := P;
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

procedure TJob.Went(const A, B: AnsiString);
begin
  SetLength(Moved, Length(Moved) + 2);
  Moved[High(Moved) - 1] := A;
  Moved[High(Moved)] := B;
end;

procedure TJob.ScanStep;
var
  N: Integer;
  S, D: AnsiString;
  E: TEntry;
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
  if SrcI > High(Srcs) then begin State := jsRun; Exit end;
  S := Srcs[SrcI];
  Inc(SrcI);
  if not Stat(S, E, False) then begin Err(S, LastErr); Exit end;
  if Kind = jkTrash then begin Add(opTrash, S, '', 0); Exit end;
  if Kind = jkDelete then begin ScanItem(S, '', E); Exit end;
  if DstName <> '' then D := JoinPath(DstDir, DstName) else D := JoinPath(DstDir, NameOf(S));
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
        if Rename_(S, D, False) then begin Inc(FilesDone); Went(S, D) end else Err(S, LastErr);
      end
      else Err(S, 'source and destination are the same');
      Exit;
    end;
    if not SameName(D, S) then begin Err(S, 'source and destination are the same'); Exit end;
    D := FreeName(D);            { copying onto itself makes a duplicate }
  end;
  { fast path: a rename moves any tree instantly within a volume }
  if (Kind = jkMove) and not Exists(D) and MakeDirs(DstDir) and Rename_(S, D, False) then
  begin
    Inc(FilesTotal); Inc(FilesDone);
    Went(S, D);
    Exit;
  end;
  ScanItem(S, D, E);
end;

procedure TJob.BeginFile;
var
  E: TEntry;
  A: TAnswer;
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
    if Answered then A := Answer_
    else if HavePolicy then A := Policy
    else begin
      AskSrc := Current; AskDst := Target;
      State := jsAsk;
      Exit;
    end;
    Answered := False;
    case A of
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
    else if Kind = jkMove then
      if RemoveFile(Current) then Went(Current, Target) else Err(Current, LastErr);
    Inc(FilesDone); Inc(OpI);
    Exit;
  end;
  if (Kind = jkMove) and Rename_(Current, Target, TargetOld) then
  begin
    Went(Current, Target);
    Inc(FilesDone); Inc(BytesDone, Ops[OpI].Size); Inc(OpI);
    Exit;
  end;
  FIn := OpenRead(Current);
  if FIn = NoFile then begin Err(Current, LastErr); Inc(OpI); Exit end;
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
  if Good then
  begin
    CopyMeta(Current, Temp);
    Good := Rename_(Temp, Target, TargetOld);
  end;
  if not Good then Err(Current, LastErr);
  if Good then Temp := '';
  Drop;
  if Good and (Kind = jkMove) then
    if RemoveFile(Current) then Went(Current, Target) else Err(Current, LastErr);
  Inc(FilesDone);
  Inc(OpI);
end;

procedure TJob.RunStep;
var
  N: LongInt;
  E: TEntry;
begin
  if FIn <> NoFile then
  begin
    if Buf = nil then SetLength(Buf, BufSize);
    N := ReadF(FIn, @Buf[0], BufSize);
    if N = 0 then begin FinishFile; Exit end;
    if (N < 0) or not WriteF(FOut, @Buf[0], N) then
    begin
      Err(Current, LastErr);
      Drop;
      Inc(OpI);
      Exit;
    end;
    Inc(BytesDone, N);
    Exit;
  end;
  if OpI >= NOps then begin State := jsDone; Exit end;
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
        else if not MakeDirs(Dst) then Err(Src, LastErr);
      opRmDir:
        { a folder that still holds something skipped or failed must stay }
        if not Tainted(Src) and not RemoveDir_(Src) then Err(Src, LastErr);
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
  if A >= anReplaceAll then SetPolicy(TAnswer(Ord(A) - 3));
  if A >= anReplaceAll then A := TAnswer(Ord(A) - 3);
  Answer_ := A;
  Answered := True;
  State := jsRun;
end;

procedure TJob.SetPolicy(A: TAnswer);
begin
  Policy := A;
  HavePolicy := True;
end;

procedure TJob.Cancel;
begin
  Drop;
  Cancelled := True;
  State := jsDone;
end;

end.
