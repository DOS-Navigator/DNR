{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the command line
//
//  It only starts things: which interface, in which folders. Working with
//  files is what the interfaces are for.
//
/////////////////////////////////////////////////////////////////////////}
unit dngcli;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

{ Reads the command line. Returns only when the terminal interface is wanted, or
  the help or version that DN.PAS prints. Folders and files for the terminal
  interface are then in StartPath and StartFile of ADVANCE.PAS. }
procedure DispatchInterface;

{ The part of --help that is about starting }
procedure PrintCommandHelp;

implementation

uses
  SysUtils, Advance, TagMeta, dngfs, dngapp, dngcmd, dngtheme, dngfont, dngtool, dngpdf, dngmail, dngspot, dngdiff
{$IFDEF MSWINDOWS}, Windows{$ENDIF};

procedure PrintCommandHelp;
begin
  WriteLn('Usage: dn [--tui | --gui] [LEFT [RIGHT]]');
  WriteLn('       dn FILE...');
  WriteLn;
  WriteLn('  LEFT, RIGHT     Folders to open in the two panels, absolute or relative');
  WriteLn('  FILE            Open files in the terminal editor');
  WriteLn('  --tui           Terminal interface (the default)');
  WriteLn('  --gui           Graphical interface');
  WriteLn('  --theme NAME    Colours of the graphical interface: night, chart, classic, contrast');
  WriteLn('  --licenses      Print the licences of everything that is built in');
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

procedure Fail(const S: AnsiString);
var
  L: AnsiString;
begin
  L := 'dn: ' + S + LineEnding + 'dn --help shows how to start it.' + LineEnding;
{$IFDEF MSWINDOWS}
  SetConsoleOutputCP(CP_UTF8);
  WriteF(GetStdHandle(STD_ERROR_HANDLE), @L[1], Length(L));
{$ELSE}
  WriteF(2, @L[1], Length(L));
{$ENDIF}
  Halt(2);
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

procedure PrintLicences;
begin
{$IFDEF MSWINDOWS}
  SetConsoleOutputCP(CP_UTF8);
{$ENDIF}
  Out_('FONTS' + LineEnding + LineEnding + FontLicence);
  Out_(PdfLicence);
end;

{ The switches of DN 1.51: /C<file> /S<dir> /P<file>, read where they are used }
function OldSwitch(const S: AnsiString): Boolean;
begin
  Result := (Length(S) > 2) and (S[1] in ['/', '-']) and (S[2] in ['C', 'S', 'P', 'c', 's', 'p']);
{$IFDEF UNIX}
  { /srv is a folder }
  if Result and (S[1] = '/') and Exists(S) then Result := False;
{$ENDIF}
end;

procedure DispatchInterface;
var
  A, G, Script, Paths: TStrings_;
  S, Name: AnsiString;
  I, Code: Integer;
  Gui, Hidden, GuiOnly: Boolean;
  E: TEntry;
begin
  { the terminal interface keeps its own code page handling, so the switch to
    UTF-8 is undone when that is what follows }
  U8On;
  A := Args;
  Gui := Pos('gui', LowerCase(NameOf(ExePath))) > 0;      { a copy or link called dn-gui }
  Hidden := False; GuiOnly := False;
  G := nil; Script := nil; Paths := nil;
  if (A <> nil) and (A[0] = SpareArg) then
  begin
    A := SpareWait;
    if A = nil then Halt(0);
  end;
  I := 0;
  while I <= High(A) do
  begin
    S := A[I];
    Inc(I);
    if S = '' then Fail('empty path')
    else if (S = '--help') or (S = '-h') or (S = '/?') or (S = '--version') or (S = '-v') then
    begin
      U8Off;
      Exit;
    end
    else if S = PdfArg then begin PdfEngine; Halt(1) end
    else if S = ToolArg then begin ToolEngine(Copy(A, I, MaxInt)); Fail('this dn has no such tool') end
    else if S = PasswordArg then
    begin
      { as it is, whatever the code page of the console }
      SetTextCodePage(Output, CP_UTF8);
      Write(EnvStr(PasswordEnv));
      Halt(0);
    end
    else if S = '--licenses' then begin PrintLicences; Halt(0) end
    else if S = '--selftest' then
    begin
      Code := CheckCmds + CheckThemes;
      if DiffSelfTest <> '' then begin WriteLn('comparing: ', DiffSelfTest); Inc(Code) end;
      if Code = 0 then WriteLn('commands, themes and comparing: ok');
      Halt(Ord(Code > 0));
    end
    else if S = '--gui' then Gui := True
    else if S = '--tui' then Gui := False
    else if (S = '--theme') or (S = '--headless') or (S = '--scale') or (S = '--settings') then
    begin
      { GuiArgsError checks the value }
      GuiOnly := True;
      if S = '--headless' then Hidden := True;
      Add_(G, S);
      if I <= High(A) then Add_(G, A[I]);
      Inc(I);
    end
    else if S = '--script' then
    begin
      GuiOnly := True;
      Script := Copy(A, I - 1, MaxInt);
      Break;
    end
    else if OldSwitch(S) then Continue
    else if (S[1] = '-') and not Exists(FullPath(S, '')) then Fail('there is no option ' + S)
    else begin
      S := FullPath(S, '');
      if not dngfs.Stat(S, E, True) and not SpotPath(S) then Fail(S + ' does not exist');
      Add_(Paths, S);
    end;
  end;

  if Gui then
  begin
    for I := 0 to High(Paths) do Add_(G, Paths[I]);
    for I := 0 to High(Script) do Add_(G, Script[I]);
    S := GuiArgsError(G);
    if S <> '' then Fail(S);
{$IFDEF MSWINDOWS}
    if not Hidden then LeaveConsole;
{$ENDIF}
    if not Hidden then ToolWarm;
    Halt(RunGui(G));
  end;

  if GuiOnly then Fail('--theme, --headless, --scale and --script need --gui');
  S := FullPath('.', '');
  if Length(S) > 240 then Fail(S + ' cannot be shown in the terminal interface, use --gui');
  for I := 0 to High(Paths) do
  begin
    Name := ToPanel(Paths[I]);
    if Name = '' then Fail(Paths[I] + ' cannot be shown in the terminal interface, use --gui');
    if DirExists_(Paths[I]) or SpotPath(Paths[I]) then
    begin
      if StartPath[2] <> '' then Fail('at most two folders can be shown');
      if StartPath[1] = '' then StartPath[1] := Name else StartPath[2] := Name;
    end
    else if StartFiles < High(StartFile) then
    begin
      Inc(StartFiles);
      StartFile[StartFiles] := Name;
    end;
  end;
  ToolWarm;
  U8Off;
end;

end.
