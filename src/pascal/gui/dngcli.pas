{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - command line, and the choice of interface
//
//  One executable, three faces:
//    dn               the DOS Navigator terminal interface (unchanged)
//    dn gui           the graphical interface
//    dn <command>     a single file operation, then exit
//  A copy or link of the program whose name contains "gui" starts graphically.
//
//  File operations run the very job engine the graphical interface uses.
//
/////////////////////////////////////////////////////////////////////////}
unit dngcli;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

{ Handles GUI and CLI invocations and never returns from them. Returns when
  the terminal interface should start. }
procedure DispatchInterface;

{ The extra lines for "dn --help". }
procedure PrintCommandHelp;

implementation

uses
  SysUtils, dngfs, dngjob, dngapp, dngcmd, dngtheme, dngfont
{$IFDEF MSWINDOWS}, Windows{$ENDIF};

const
  Usage: array[0..10] of array[0..2] of AnsiString = (
    ('gui', '[LEFT [RIGHT]]', 'Open the graphical interface'),
    ('tui', '', 'Open the terminal interface (the default)'),
    ('ls', '[-a] [-l] [--json] [PATH]', 'List a folder'),
    ('cp', '[-f|-n|-k] SOURCE... TARGET', 'Copy files and folders'),
    ('mv', '[-f|-n|-k] SOURCE... TARGET', 'Move or rename'),
    ('rm', '[-r] [--trash] PATH...', 'Delete; -r is needed for folders'),
    ('mkdir', 'PATH...', 'Create folders, parents included'),
    ('cat', 'FILE...', 'Print files'),
    ('hex', 'FILE', 'Print a file as hexadecimal'),
    ('find', 'PATTERN [PATH]', 'Find files, for example "*.pas;*.inc"'),
    ('licenses', '', 'Print the licence of the embedded fonts'));

procedure PrintCommandHelp;
var
  I: Integer;
begin
  WriteLn;
  WriteLn('Commands:');
  for I := 0 to High(Usage) do
    WriteLn('  dn ', Usage[I][0], ' ', Usage[I][1], StringOfChar(' ', 35 - Length(Usage[I][0] + Usage[I][1])),
            Usage[I][2]);
  WriteLn;
  WriteLn('When a target exists: -f replaces it, -n skips it, -k keeps both.');
  WriteLn('Without one of these, cp and mv stop and report it.');
  WriteLn('Exit codes: 0 done, 1 something failed, 2 wrong usage.');
end;

{ Bytes go out untouched. On a Windows console UTF-8 needs its code page. }
procedure Out_(const S: RawByteString);
begin
{$IFDEF MSWINDOWS}
  if S <> '' then WriteF(GetStdHandle(STD_OUTPUT_HANDLE), @S[1], Length(S));
{$ELSE}
  if S <> '' then WriteF(1, @S[1], Length(S));
{$ENDIF}
end;

procedure Err_(const S: AnsiString);
var
  L: AnsiString;
begin
  L := 'dn: ' + S + LineEnding;
{$IFDEF MSWINDOWS}
  WriteF(GetStdHandle(STD_ERROR_HANDLE), @L[1], Length(L));
{$ELSE}
  WriteF(2, @L[1], Length(L));
{$ENDIF}
end;

function Json(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '"';
  for I := 1 to Length(S) do
    case S[I] of
      '"', '\': Result := Result + '\' + S[I];
      #0..#31: Result := Result + '\u00' + HexStr(Ord(S[I]), 2);
    else Result := Result + S[I];
    end;
  Result := Result + '"';
end;

type
  TNameSort = array of Integer;

procedure SortNames(const L: TEntries; var V: TNameSort; Lo, Hi: Integer);
var
  I, J, M, T: Integer;

  function Cmp(A, B: Integer): Integer;
  begin
    if L[A].IsDir <> L[B].IsDir then
      if L[A].IsDir then Exit(-1) else Exit(1);
    Result := NatCompare(L[A].Name, L[B].Name);
  end;

begin
  if Lo >= Hi then Exit;
  I := Lo; J := Hi; M := V[(Lo + Hi) div 2];
  repeat
    while Cmp(V[I], M) < 0 do Inc(I);
    while Cmp(V[J], M) > 0 do Dec(J);
    if I <= J then begin T := V[I]; V[I] := V[J]; V[J] := T; Inc(I); Dec(J) end;
  until I > J;
  SortNames(L, V, Lo, J);
  SortNames(L, V, I, Hi);
end;

function CmdLs(const P: TStrings_; All, Long, AsJson: Boolean): Integer;
var
  L: TEntries;
  V: TNameSort;
  I, N: Integer;
  Dir, S, Z: AnsiString;
begin
  if Length(P) > 1 then begin Err_('ls takes one folder'); Exit(2) end;
  if P = nil then Dir := FullPath('.', '') else Dir := FullPath(P[0], '');
  if not ListDir(Dir, L) then begin Err_(Dir + ': ' + LastErr); Exit(1) end;
  N := 0;
  SetLength(V, Length(L));
  for I := 0 to High(L) do if All or not L[I].Hidden then begin V[N] := I; Inc(N) end;
  SortNames(L, V, 0, N - 1);
  if AsJson then Out_('[');
  for I := 0 to N - 1 do
    with L[V[I]] do
      if AsJson then
      begin
        if I > 0 then S := ',' else S := '';
        S := S + LineEnding + '  {"name": ' + Json(Name) + ', "dir": ';
        if IsDir then S := S + 'true, "size": null' else S := S + 'false, "size": ' + IntToStr(Size);
        if IsLink then S := S + ', "link": true' else S := S + ', "link": false';
        Out_(S + ', "modified": "' + FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Time) + '"}');
      end
      else begin
        S := Name;
        if IsDir then S := S + Sep;
        if Long then
        begin
          if IsDir then Z := '' else Z := Grouped(Size);
          S := StringOfChar(' ', 15 - Length(Z)) + Z + '  ' + FormatDateTime('yyyy-mm-dd hh:nn', Time) + '  ' + S;
        end;
        Out_(S + LineEnding);
      end;
  if AsJson then begin if N > 0 then Out_(LineEnding); Out_(']' + LineEnding) end;
  Result := 0;
end;

function RunJob(K: TJobKind; const Src: TStrings_; const Dir, NewName: AnsiString; Flag: Char): Integer;
var
  J: TJob;
  I: Integer;
begin
  J := TJob.Create(K, Src, Dir, NewName);
  case Flag of
    'f': J.SetPolicy(anReplace);
    'n': J.SetPolicy(anSkip);
    'k': J.SetPolicy(anKeepBoth);
  end;
  Result := 0;
  while J.State <> jsDone do
  begin
    J.Step(1000);
    if J.State = jsAsk then
    begin
      Err_(J.AskDst + ' already exists. Use -f to replace it, -n to skip it or -k to keep both.');
      J.Cancel;
      Result := 1;
    end;
  end;
  for I := 0 to High(J.Errors) do begin Err_(J.Errors[I]); Result := 1 end;
  J.Free;
end;

function CmdCopy(K: TJobKind; const P: TStrings_; Flag: Char): Integer;
var
  Src: TStrings_;
  Dst, Nm, Last: AnsiString;
  I: Integer;
begin
  if Length(P) < 2 then begin Err_('name at least one source and a target'); Exit(2) end;
  SetLength(Src, High(P));
  for I := 0 to High(Src) do Src[I] := FullPath(P[I], '');
  Last := P[High(P)];
  Dst := FullPath(Last, '');
  Nm := '';
  if not DirExists_(Dst) then
  begin
    if (Length(Src) > 1) or (Last[Length(Last)] = '/') or (Last[Length(Last)] = Sep) then
    begin Err_(Dst + ' is not a folder'); Exit(1) end;
    Nm := NameOf(Dst);
    Dst := ParentOf(Dst);
    if not DirExists_(Dst) then begin Err_(Dst + ' does not exist'); Exit(1) end;
  end;
  Result := RunJob(K, Src, Dst, Nm, Flag);
end;

function CmdRm(const P: TStrings_; Deep, ToTrash: Boolean): Integer;
var
  Src: TStrings_;
  I: Integer;
  E: TEntry;
begin
  if P = nil then begin Err_('name what to delete'); Exit(2) end;
  SetLength(Src, Length(P));
  { check everything before touching anything }
  for I := 0 to High(P) do
  begin
    Src[I] := FullPath(P[I], '');
    if not Stat(Src[I], E, False) then begin Err_(Src[I] + ': ' + LastErr); Exit(1) end;
    if ParentOf(Src[I]) = '' then begin Err_('refusing to delete ' + Src[I]); Exit(1) end;
    if E.IsDir and not Deep and not ToTrash and not IsLinkPath(Src[I]) then
    begin Err_(Src[I] + ' is a folder. Use -r to delete it with everything inside.'); Exit(1) end;
  end;
  if ToTrash then Result := RunJob(jkTrash, Src, '', '', #0) else Result := RunJob(jkDelete, Src, '', '', #0);
end;

function CmdCat(const P: TStrings_): Integer;
var
  I, N: Integer;
  F: TFile_;
  B: RawByteString;
begin
  if P = nil then begin Err_('name a file'); Exit(2) end;
  Result := 0;
  SetLength(B, 65536);
  for I := 0 to High(P) do
  begin
    F := OpenRead(FullPath(P[I], ''));
    if F = NoFile then begin Err_(P[I] + ': ' + LastErr); Result := 1; Continue end;
    repeat
      N := ReadF(F, @B[1], 65536);
      if N > 0 then Out_(Copy(B, 1, N));
    until N <= 0;
    if N < 0 then begin Err_(P[I] + ': ' + LastErr); Result := 1 end;
    CloseF(F);
  end;
end;

function CmdHex(const P: TStrings_): Integer;
var
  F: TFile_;
  B: array[0..4095] of Byte;
  N, I, J: Integer;
  O: Int64;
  L, A, S: AnsiString;
begin
  if Length(P) <> 1 then begin Err_('hex takes one file'); Exit(2) end;
  F := OpenRead(FullPath(P[0], ''));
  if F = NoFile then begin Err_(P[0] + ': ' + LastErr); Exit(1) end;
  O := 0;
  repeat
    N := ReadF(F, @B[0], SizeOf(B));
    S := '';
    I := 0;
    while I < N do
    begin
      L := HexStr(O + I, 8) + ' '; A := '';
      for J := 0 to 15 do
      begin
        if J = 8 then L := L + ' ';
        if I + J < N then
        begin
          L := L + ' ' + HexStr(B[I + J], 2);
          if (B[I + J] >= 32) and (B[I + J] < 127) then A := A + Chr(B[I + J]) else A := A + '.';
        end
        else L := L + '   ';
      end;
      S := S + L + '  ' + A + LineEnding;
      Inc(I, 16);
    end;
    Out_(S);
    if N > 0 then Inc(O, N);
  until N <= 0;
  CloseF(F);
  Result := Ord(N < 0);
end;

function CmdFind(const P: TStrings_): Integer;
var
  Stack: TStrings_;
  L: TEntries;
  Dir, M: AnsiString;
  I: Integer;
  Any: Boolean;
begin
  if (P = nil) or (Length(P) > 2) then begin Err_('name a pattern and, optionally, a folder'); Exit(2) end;
  SetLength(Stack, 1);
  if Length(P) = 2 then Stack[0] := FullPath(P[1], '') else Stack[0] := FullPath('.', '');
  if not DirExists_(Stack[0]) then begin Err_(Stack[0] + ' is not a folder'); Exit(1) end;
  M := P[0];
  if (Pos('*', M) = 0) and (Pos('?', M) = 0) then M := '*' + M + '*';
  Any := False;
  while Stack <> nil do
  begin
    Dir := Stack[High(Stack)];
    SetLength(Stack, High(Stack));
    if not ListDir(Dir, L) then begin Err_(Dir + ': ' + LastErr); Continue end;
    for I := High(L) downto 0 do
    begin
      if MaskMatch(M, L[I].Name) then begin Any := True; Out_(JoinPath(Dir, L[I].Name) + LineEnding) end;
      if L[I].IsDir and not L[I].IsLink then
      begin
        SetLength(Stack, Length(Stack) + 1);
        Stack[High(Stack)] := JoinPath(Dir, L[I].Name);
      end;
    end;
  end;
  Result := Ord(not Any);
end;

{$IFDEF MSWINDOWS}
function GetConsoleProcessList(P: PDWORD; N: DWORD): DWORD; stdcall; external 'kernel32.dll';

{ This is a console program, because the terminal interface needs one. The
  window must not hold a shell's prompt or leave an empty console behind. }
procedure LeaveConsole;
var
  Ids: array[0..3] of DWORD;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  L: UnicodeString;
  N: DWORD;
begin
  { counted, not looked up by window: a hidden or pseudo console may have none }
  N := GetConsoleProcessList(@Ids[0], 4);
  if N = 0 then Exit;
  if N = 1 then begin FreeConsole; Exit end;
  { started from a shell: continue in a detached copy so the prompt returns }
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  L := UnicodeString(GetCommandLineW);
  UniqueString(L);
  if CreateProcessW(PWideChar(UTF8Decode(ExePath)), PWideChar(L), nil, nil, False, DETACHED_PROCESS,
                    nil, nil, SI, PI) then
  begin
    CloseHandle(PI.hThread); CloseHandle(PI.hProcess);
    Halt(0);
  end;
end;
{$ENDIF}

procedure DispatchInterface;
var
  A, P: TStrings_;
  Cmd, S: AnsiString;
  I, K, Code: Integer;
  Flag: Char;
  All, Long, AsJson, Deep, ToTrash, Plain_, Known: Boolean;

  procedure StartGui;
  var
    J: Integer;
    Hl: Boolean;
  begin
    Hl := False;
    for J := 0 to High(A) do
    begin
      if A[J] = '--script' then Break;
      if A[J] = '--headless' then Hl := True;
      if (A[J] = '--help') or (A[J] = '-h') then
      begin
        WriteLn('Usage: dn gui [--theme night|chart|classic|contrast] [LEFT [RIGHT]]');
        WriteLn('Press F1 in the window for every shortcut.');
        WriteLn;
        WriteLn('For tests and screenshots, on any system and without a display:');
        WriteLn('  dn gui --headless 1280x800 [--scale 1.5] [LEFT [RIGHT]] --script STEP...');
        WriteLn('  steps: a key such as f5 or ctrl+p, text:WORDS, click:X:Y, wait, shot:FILE.png, dump');
        Halt(0);
      end;
    end;
    S := GuiArgsError(A);
    if S <> '' then begin Err_('gui: ' + S); Halt(2) end;
{$IFDEF MSWINDOWS}
    if not Hl then LeaveConsole;
{$ENDIF}
    Halt(RunGui(A));
  end;

begin
  { the terminal interface keeps its own code page handling, so nothing global
    changes until this is known to be a GUI or CLI run }
  Cmd := ParamStr(1);
  S := LowerCase(ExtractFileName(ParamStr(0)));
  if (ParamCount = 0) or (Cmd = 'tui') then
  begin
    if (Pos('gui', S) = 0) or (Cmd = 'tui') then Exit;
    Cmd := 'gui';
  end
  else if Pos('gui', S) > 0 then
  begin
    { "dn-gui FOLDER" }
    if Cmd <> 'gui' then
    begin
      if (Cmd[1] = '-') and (Cmd <> '--headless') and (Cmd <> '--theme') then Exit;
      InitUtf8;
      A := Args;
      StartGui;
    end;
  end;
  Known := False;
  for I := 0 to High(Usage) do if Usage[I][0] = Cmd then Known := True;
  if not Known and (Cmd <> 'selftest') then Exit;
  InitUtf8;
  A := Args;
  if A <> nil then A := Copy(A, 1, MaxInt);
  if Cmd = 'gui' then StartGui;
  if Cmd = 'licenses' then begin Out_(FontLicence); Halt(0) end;
  if Cmd = 'selftest' then
  begin
    Code := CheckCmds + CheckThemes;
    if Code = 0 then WriteLn('commands and themes: ok');
    Halt(Ord(Code > 0));
  end;
{$IFDEF MSWINDOWS}
  SetConsoleOutputCP(CP_UTF8);
{$ENDIF}
  P := nil; Flag := #0; Plain_ := False;
  All := False; Long := False; AsJson := False; Deep := False; ToTrash := False;
  for I := 0 to High(A) do
  begin
    S := A[I];
    if Plain_ or (Length(S) < 2) or (S[1] <> '-') then
    begin
      if S = '' then begin Err_('empty path'); Halt(2) end;
      SetLength(P, Length(P) + 1);
      P[High(P)] := S;
      Continue;
    end;
    if S = '--' then begin Plain_ := True; Continue end;
    Known := True;
    if S = '--json' then begin AsJson := True; Known := Cmd = 'ls' end
    else if S = '--trash' then begin ToTrash := True; Known := Cmd = 'rm' end
    else if (S = '--help') or (S = '-h') then begin PrintCommandHelp; Halt(0) end
    else if Copy(S, 1, 2) = '--' then Known := False
    else
      for K := 2 to Length(S) do
        case S[K] of
          'a': begin All := True; Known := Known and (Cmd = 'ls') end;
          'l': begin Long := True; Known := Known and (Cmd = 'ls') end;
          'r': begin Deep := True; Known := Known and ((Cmd = 'rm') or (Cmd = 'cp')) end;
          'f', 'n', 'k': begin Flag := S[K]; Known := Known and ((Cmd = 'cp') or (Cmd = 'mv')) end;
        else Known := False;
        end;
    if not Known then begin Err_(Cmd + ' has no option ' + S); Halt(2) end;
  end;
  case Cmd of
    'ls': Code := CmdLs(P, All, Long, AsJson);
    'cp': Code := CmdCopy(jkCopy, P, Flag);
    'mv': Code := CmdCopy(jkMove, P, Flag);
    'rm': Code := CmdRm(P, Deep, ToTrash);
    'cat': Code := CmdCat(P);
    'hex': Code := CmdHex(P);
    'find': Code := CmdFind(P);
    'mkdir':
      begin
        Code := Ord(P = nil) * 2;
        if P = nil then Err_('name a folder');
        for I := 0 to High(P) do
          if not MakeDirs(FullPath(P[I], '')) then begin Err_(P[I] + ': ' + LastErr); Code := 1 end;
      end;
  else Code := 2;
  end;
  Halt(Code);
end;

end.
