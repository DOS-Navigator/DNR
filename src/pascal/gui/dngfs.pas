{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - filesystem layer shared by GUI and CLI
//  Every path is UTF-8 in an AnsiString. Windows goes through the wide API
//  (long paths included); Unix goes straight to syscalls, so names that are
//  not valid UTF-8 still round-trip byte for byte.
//
/////////////////////////////////////////////////////////////////////////}
unit dngfs;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

const
  Sep = {$IFDEF MSWINDOWS}'\'{$ELSE}'/'{$ENDIF};

type
  TStrings_ = array of AnsiString;

  TKind = (kUp, kDir, kFile, kText, kCode, kImage, kAudio, kVideo, kArchive, kExe, kDoc);

  TEntry = record
    Name: AnsiString;
    Size: Int64;          { -1: directory whose size is not known }
    Time: TDateTime;      { local time, 0 when unavailable }
    Kind: TKind;
    IsDir, IsLink, Hidden, ReadOnly, Marked: Boolean;
    Tags: AnsiString;     { TMSU tags separated by tabs, filled in by the GUI }
  end;
  PEntry = ^TEntry;
  TEntries = array of TEntry;

  TPlaceKind = (pkDrive, pkHome, pkDesktop, pkDocs, pkDown, pkFolder, pkFar);
  TPlace = record Title, Path: AnsiString; Kind: TPlaceKind end;
  TPlaces = array of TPlace;

  TFile_ = {$IFDEF MSWINDOWS}THandle{$ELSE}LongInt{$ENDIF};

const
  NoFile = TFile_(-1);

{ Must run before any path is touched: makes AnsiString mean UTF-8. }
procedure InitUtf8;
function  Args: TStrings_;                     { command line as UTF-8, without argv[0] }
function  ExePath: AnsiString;
function  EnvStr(const Name: AnsiString): AnsiString;

function  LastErr: AnsiString;                 { text of the last OS error }
{ A folder of another computer, sftp://user@host/path. What is done with these is in dngspot; here
  they are only taken apart and put together, with slashes on every system. }
function  IsRemote(const P: AnsiString): Boolean;
function  SepOf(const P: AnsiString): Char;
function  JoinPath(const A, B: AnsiString): AnsiString;
function  ParentOf(const P: AnsiString): AnsiString;     { '' at a root }
function  NameOf(const P: AnsiString): AnsiString;
function  ExtOf(const Name: AnsiString): AnsiString;     { lower case, no dot }
function  FullPath(const P, Base: AnsiString): AnsiString;
function  IsInside(const Child, Dir: AnsiString): Boolean;
function  SameName(const A, B: AnsiString): Boolean;
{ The spelling on disk. Windows opens SUB and sub alike; a tag database does not. }
function  RealCase(const P: AnsiString): AnsiString;

function  Stat(const P: AnsiString; out E: TEntry; Follow: Boolean): Boolean;
function  Exists(const P: AnsiString): Boolean;
{ Its bytes are not on this computer: reading it would download it }
function  OnlyAway(const P: AnsiString): Boolean;
function  DirExists_(const P: AnsiString): Boolean;
function  SameFile(const A, B: AnsiString): Boolean;
function  ListDir(const P: AnsiString; out L: TEntries): Boolean;
function  MakeDir(const P: AnsiString): Boolean;
function  MakeDirs(const P: AnsiString): Boolean;
{ A new folder in Base that nobody else can look into; '' when there cannot be one }
function  PrivateDir(const Base: AnsiString): AnsiString;
procedure MakeReadOnly(const P: AnsiString; On_: Boolean = True);
function  TempBase: AnsiString;
function  RemoveFile(const P: AnsiString): Boolean;
function  RemoveDir_(const P: AnsiString): Boolean;
{ Replace=False never overwrites. Fails across volumes. }
function  Rename_(const A, B: AnsiString; Replace: Boolean): Boolean;
function  IsLinkPath(const P: AnsiString): Boolean;
function  CopyLink(const A, B: AnsiString): Boolean;
function  CopyMeta(const A, B: AnsiString): Boolean;
function  Trash(const P: AnsiString): Boolean;

function  OpenRead(const P: AnsiString): TFile_;
function  OpenNew(const P: AnsiString): TFile_;          { fails if P exists }
function  ReadF(F: TFile_; Buf: Pointer; N: LongInt): LongInt;
function  WriteF(F: TFile_; Buf: Pointer; N: LongInt): Boolean;
function  SeekF(F: TFile_; Pos: Int64): Boolean;
function  CloseF(F: TFile_): Boolean;
function  LoadBytes(const P: AnsiString; Max: Int64; out S: RawByteString): Boolean;
{ Writes beside the target, then replaces it, so a failed save loses nothing. }
function  SaveBytes(const P: AnsiString; const S: RawByteString): Boolean;
{ The two halves of it, for a file that something else writes: a name beside P for the
  new version, and putting that in the place of P (Dst: P, or what the link P leads to) }
function  NewVersion(const P: AnsiString; out Dst: AnsiString): AnsiString;
function  PutInPlace(const T, Dst: AnsiString): Boolean;

function  Space(const P: AnsiString; out Free, Total: Int64): Boolean;
function  Places: TPlaces;
function  HomeDir: AnsiString;
{ A folder for programs to run in. It is not that of a panel, which could not be deleted then }
function  RunDir: AnsiString;
function  ConfigDir: AnsiString;
function  OpenWithSystem(const P: AnsiString): Boolean;
function  NowMs: QWord;
{$IFDEF UNIX}
{ Sends a signal to a program that dn started and to all that it started }
procedure SignalAll(Pid, Sig: LongInt);
{$ENDIF}
function  LocalOf(Unix: Int64): TDateTime;       { seconds since 1970 as a local time; 0 when it cannot be }

function  LowerU(const S: AnsiString): AnsiString;
function  UpperU(const S: AnsiString): AnsiString;
function  NatCompare(const A, B: AnsiString): Integer;
function  MaskMatch(const Mask, Name: AnsiString): Boolean;   { "*.pas;*.inc" }
function  HumanSize(N: Int64): AnsiString;
function  Grouped(N: Int64): AnsiString;
function  KindOf(const Name: AnsiString): TKind;

{ Child process whose combined output is polled without blocking. }
type
  TShellRun = class
  private
{$IFDEF MSWINDOWS}
    HProc, HOut, HJob: THandle;
{$ELSE}
    Pid, Fd: LongInt;
{$ENDIF}
  public
    Running: Boolean;
    ExitCode: Integer;
    function Start(const Cmd, Dir: AnsiString): Boolean;
    function Poll: RawByteString;
    procedure Kill_;
    destructor Destroy; override;
  end;

implementation

uses
  SysUtils
{$IFDEF MSWINDOWS}, Windows{$ELSE}, BaseUnix, Unix, DnTime{$ENDIF};

{$IFDEF MSWINDOWS}
{ ===== Windows ========================================================== }

var
  ErrCode: DWORD = 0;

function W(const S: AnsiString): UnicodeString;
begin
  Result := UTF8Decode(S);
end;

function U(const S: UnicodeString): AnsiString;
begin
  Result := UTF8Encode(S);
end;

{ Long paths need the \\?\ form, which bypasses all normalisation. }
function WP(const S: AnsiString): UnicodeString;
begin
  Result := W(S);
  if (Length(Result) < 240) or (Copy(Result, 1, 4) = '\\?\') then Exit;
  if Copy(Result, 1, 2) = '\\' then Result := '\\?\UNC\' + Copy(Result, 3, MaxInt)
  else Result := '\\?\' + Result;
end;

function Ok(B: Boolean): Boolean;
begin
  if not B then ErrCode := GetLastError;
  Result := B;
end;

function LastErr: AnsiString;
var
  Buf: array[0..511] of WideChar;
  N: DWORD;
begin
  N := FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM or FORMAT_MESSAGE_IGNORE_INSERTS, nil,
                      ErrCode, 0, @Buf[0], 511, nil);
  while (N > 0) and (Buf[N - 1] <= ' ') do Dec(N);
  Result := U(Copy(UnicodeString(PWideChar(@Buf[0])), 1, N));
  if Result = '' then Result := 'Error ' + IntToStr(ErrCode);
end;

function CommandLineToArgvW(L: PWideChar; out N: LongInt): PPWideChar; stdcall;
  external 'shell32.dll' name 'CommandLineToArgvW';

function Args: TStrings_;
var
  P: PPWideChar;
  N, I: LongInt;
begin
  Result := nil;
  P := CommandLineToArgvW(GetCommandLineW, N);
  if P = nil then Exit;
  SetLength(Result, N - 1);
  for I := 1 to N - 1 do Result[I - 1] := U(UnicodeString(P[I]));
  LocalFree(HLOCAL(P));
end;

function ExePath: AnsiString;
var
  Buf: array[0..4095] of WideChar;
begin
  Buf[GetModuleFileNameW(0, @Buf[0], 4095)] := #0;
  Result := U(UnicodeString(PWideChar(@Buf[0])));
end;

function CurDir_: AnsiString;
var
  Buf: array[0..4095] of WideChar;
begin
  Buf[GetCurrentDirectoryW(4095, @Buf[0])] := #0;
  Result := U(UnicodeString(PWideChar(@Buf[0])));
end;

function ReplaceFileW(A, B, Backup: PWideChar; Flags: DWORD; X1, X2: Pointer): BOOL; stdcall;
  external 'kernel32.dll';

function EnvStr(const Name: AnsiString): AnsiString;
var
  Buf: array[0..32767] of WideChar;
  N: DWORD;
begin
  N := GetEnvironmentVariableW(PWideChar(W(Name)), @Buf[0], 32767);
  Buf[N] := #0;
  Result := U(UnicodeString(PWideChar(@Buf[0])));
end;

function LocalTime_(const T: TFileTime): TDateTime;
var
  UT, LT: TSystemTime;
begin
  Result := 0;
  if (T.dwLowDateTime = 0) and (T.dwHighDateTime = 0) then Exit;
  if FileTimeToSystemTime(T, UT) and SystemTimeToTzSpecificLocalTime(nil, UT, LT) then
    try Result := SystemTimeToDateTime(LT) except Result := 0 end;
end;

function LocalOf(Unix: Int64): TDateTime;
var
  Q: Int64;
  T: TFileTime;
begin
  Q := (Unix + 11644473600) * 10000000;
  T.dwLowDateTime := DWORD(Q and $FFFFFFFF); T.dwHighDateTime := DWORD(Q shr 32);
  Result := LocalTime_(T);
end;

procedure FillEntry(var E: TEntry; Attr: DWORD; SizeHi, SizeLo: DWORD; const T: TFileTime);
begin
  E.IsDir := Attr and FILE_ATTRIBUTE_DIRECTORY <> 0;
  E.IsLink := Attr and FILE_ATTRIBUTE_REPARSE_POINT <> 0;
  { dot names are ordinary on Windows, but nobody opens the tag database by hand }
  E.Hidden := (Attr and (FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM) <> 0) or (E.Name = '.tmsu');
  E.ReadOnly := Attr and FILE_ATTRIBUTE_READONLY <> 0;
  E.Marked := False;
  E.Time := LocalTime_(T);
  if E.IsDir then begin E.Size := -1; E.Kind := kDir end
  else begin E.Size := (Int64(SizeHi) shl 32) or SizeLo; E.Kind := KindOf(E.Name) end;
end;

function Stat(const P: AnsiString; out E: TEntry; Follow: Boolean): Boolean;
var
  D: TWin32FileAttributeData;
begin
  E.Name := NameOf(P);
  Result := Ok(GetFileAttributesExW(PWideChar(WP(P)), GetFileExInfoStandard, @D));
  if Result then FillEntry(E, D.dwFileAttributes, D.nFileSizeHigh, D.nFileSizeLow, D.ftLastWriteTime);
end;

function RealCase(const P: AnsiString): AnsiString;
var
  F: TWin32FindDataW;
  H: THandle;
  D: AnsiString;
begin
  D := ParentOf(P);
  if D = '' then
  begin
    Result := P;
    if (Length(P) > 1) and (P[2] = ':') then Result[1] := UpCase(P[1]);
    Exit;
  end;
  Result := NameOf(P);
  H := FindFirstFileW(PWideChar(WP(P)), F);
  if H <> INVALID_HANDLE_VALUE then
  begin
    Windows.FindClose(H);
    Result := U(UnicodeString(PWideChar(@F.cFileName[0])));
  end;
  Result := JoinPath(RealCase(D), Result);
end;

{ OneDrive placeholders and dedup files are reparse points too; only junctions
  and symlinks are links. }
function IsLinkTag(Tag: DWORD): Boolean;
begin
  Result := (Tag = $A0000003) or (Tag = $A000000C);
end;

function ListDir(const P: AnsiString; out L: TEntries): Boolean;
var
  H: THandle;
  F: TWin32FindDataW;
  N: Integer;
  S: UnicodeString;
begin
  L := nil; N := 0;
  S := WP(P);
  if (S <> '') and (S[Length(S)] <> '\') then S := S + '\';
  H := FindFirstFileW(PWideChar(S + '*'), F);
  if H = INVALID_HANDLE_VALUE then
  begin
    Ok(False);
    Exit(ErrCode = ERROR_FILE_NOT_FOUND);
  end;
  repeat
    S := UnicodeString(PWideChar(@F.cFileName[0]));
    if (S = '.') or (S = '..') then Continue;
    if N > High(L) then SetLength(L, N * 2 + 64);
    L[N].Name := U(S);
    FillEntry(L[N], F.dwFileAttributes, F.nFileSizeHigh, F.nFileSizeLow, F.ftLastWriteTime);
    L[N].IsLink := L[N].IsLink and IsLinkTag(F.dwReserved0);
    Inc(N);
  until not FindNextFileW(H, F);
  Windows.FindClose(H);
  SetLength(L, N);
  Result := True;
end;

function IsLinkPath(const P: AnsiString): Boolean;
var
  H: THandle;
  F: TWin32FindDataW;
begin
  H := FindFirstFileW(PWideChar(WP(P)), F);
  Result := H <> INVALID_HANDLE_VALUE;
  if Result then
  begin
    Windows.FindClose(H);
    Result := (F.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and IsLinkTag(F.dwReserved0);
  end;
end;

function SameFile(const A, B: AnsiString): Boolean;
var
  HA, HB: THandle;
  IA, IB: TByHandleFileInformation;
begin
  HA := CreateFileW(PWideChar(WP(A)), 0, 7, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  HB := CreateFileW(PWideChar(WP(B)), 0, 7, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  Result := (HA <> INVALID_HANDLE_VALUE) and (HB <> INVALID_HANDLE_VALUE) and
    GetFileInformationByHandle(HA, IA) and GetFileInformationByHandle(HB, IB) and
    (IA.dwVolumeSerialNumber = IB.dwVolumeSerialNumber) and
    (IA.nFileIndexHigh = IB.nFileIndexHigh) and (IA.nFileIndexLow = IB.nFileIndexLow);
  if HA <> INVALID_HANDLE_VALUE then CloseHandle(HA);
  if HB <> INVALID_HANDLE_VALUE then CloseHandle(HB);
end;

function MakeDir(const P: AnsiString): Boolean;
begin
  Result := Ok(CreateDirectoryW(PWideChar(WP(P)), nil));
end;

function RemoveFile(const P: AnsiString): Boolean;
begin
  Result := Ok(DeleteFileW(PWideChar(WP(P))));
end;

function RemoveDir_(const P: AnsiString): Boolean;
begin
  Result := Ok(RemoveDirectoryW(PWideChar(WP(P))));
end;

function Rename_(const A, B: AnsiString; Replace: Boolean): Boolean;
var
  F: DWORD;
begin
  F := 0;
  if Replace then F := MOVEFILE_REPLACE_EXISTING;
  Result := Ok(MoveFileExW(PWideChar(WP(A)), PWideChar(WP(B)), F));
end;

function CopyLink(const A, B: AnsiString): Boolean;
begin
  ErrCode := ERROR_NOT_SUPPORTED;
  Result := False;
end;

function CopyMeta(const A, B: AnsiString): Boolean;
const
  Zone = ':Zone.Identifier';
var
  D: TWin32FileAttributeData;
  H: THandle;
  S: RawByteString;
  N: DWORD;
begin
  { carry the "downloaded from the internet" mark: dropping it would silently
    disable SmartScreen for the copy }
  if LoadBytes(A + Zone, 65536, S) and (S <> '') then
  begin
    H := CreateFileW(PWideChar(WP(B + Zone)), GENERIC_WRITE, 0, nil, CREATE_ALWAYS, 0, 0);
    if H <> INVALID_HANDLE_VALUE then
    begin
      N := 0;
      WriteFile(H, S[1], Length(S), N, nil);
      CloseHandle(H);
    end;
  end;
  Result := Ok(GetFileAttributesExW(PWideChar(WP(A)), GetFileExInfoStandard, @D));
  if not Result then Exit;
  H := CreateFileW(PWideChar(WP(B)), FILE_WRITE_ATTRIBUTES, 7, nil, OPEN_EXISTING,
                   FILE_FLAG_BACKUP_SEMANTICS, 0);
  if H <> INVALID_HANDLE_VALUE then
  begin
    SetFileTime(H, @D.ftCreationTime, nil, @D.ftLastWriteTime);
    CloseHandle(H);
  end;
  Result := Ok(SetFileAttributesW(PWideChar(WP(B)), D.dwFileAttributes and
    (FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM or FILE_ATTRIBUTE_ARCHIVE)));
end;

type
{$IFDEF CPU32}{$PACKRECORDS 1}{$ENDIF}
  TShFileOpP = record
    Wnd: HWND;
    Func: UINT;
    From, To_: PWideChar;
    Flags: Word;
    Aborted: BOOL;
    Maps: Pointer;
    Title: PWideChar;
  end;
{$PACKRECORDS C}

function SHFileOperationW(var Op: TShFileOpP): LongInt; stdcall; external 'shell32.dll';
function ShellExecuteW(Wnd: HWND; Verb, F, P, D: PWideChar; Show: LongInt): PtrInt; stdcall;
  external 'shell32.dll';

function Trash(const P: AnsiString): Boolean;
var
  Op: TShFileOpP;
  S: UnicodeString;
  R: LongInt;
begin
  FillChar(Op, SizeOf(Op), 0);
  S := W(P) + #0#0;
  Op.Func := 3;                                   { FO_DELETE }
  Op.From := PWideChar(S);
  { ALLOWUNDO | NOCONFIRMATION | SILENT | NOERRORUI | WANTNUKEWARNING: where there
    is no recycle bin Windows itself asks before deleting for good }
  Op.Flags := $40 or $10 or $04 or $400 or $4000;
  R := SHFileOperationW(Op);
  Result := (R = 0) and not Op.Aborted;
  if not Result then
    if R <> 0 then ErrCode := R else ErrCode := ERROR_CANCELLED;
end;

function OpenRead(const P: AnsiString): TFile_;
begin
  Result := CreateFileW(PWideChar(WP(P)), GENERIC_READ, 7, nil, OPEN_EXISTING,
                        FILE_FLAG_SEQUENTIAL_SCAN, 0);
  Ok(Result <> NoFile);
end;

function OpenNew(const P: AnsiString): TFile_;
begin
  Result := CreateFileW(PWideChar(WP(P)), GENERIC_WRITE, FILE_SHARE_READ, nil, CREATE_NEW,
                        FILE_ATTRIBUTE_NORMAL, 0);
  Ok(Result <> NoFile);
end;

function ReadF(F: TFile_; Buf: Pointer; N: LongInt): LongInt;
var
  G: DWORD;
begin
  G := 0;
  if Ok(ReadFile(F, Buf^, N, G, nil)) then Result := G else Result := -1;
end;

function WriteF(F: TFile_; Buf: Pointer; N: LongInt): Boolean;
var
  G: DWORD;
begin
  G := 0;
  Result := Ok(WriteFile(F, Buf^, N, G, nil)) and (LongInt(G) = N);
end;

function SeekF(F: TFile_; Pos: Int64): Boolean;
var
  Hi: LongInt;
begin
  Hi := Pos shr 32;
  Result := (SetFilePointer(F, LongInt(Pos and $FFFFFFFF), @Hi, FILE_BEGIN) <> $FFFFFFFF) or
            (GetLastError = NO_ERROR);
end;

function CloseF(F: TFile_): Boolean;
begin
  Result := Ok(CloseHandle(F));
end;

function Space(const P: AnsiString; out Free, Total: Int64): Boolean;
var
  A, T, F: ULARGE_INTEGER;
  S: UnicodeString;
begin
  Free := 0; Total := 0;
  S := W(P);
  if (S <> '') and (S[Length(S)] <> '\') then S := S + '\';
  Result := GetDiskFreeSpaceExW(PWideChar(S), @A, @T, @F);
  if Result then begin Free := A.QuadPart; Total := T.QuadPart end;
end;

function HomeDir: AnsiString;
begin
  Result := EnvStr('USERPROFILE');
  if Result = '' then Result := 'C:\';
end;

function ConfigDir: AnsiString;
begin
  Result := EnvStr('APPDATA');
  if Result = '' then Result := HomeDir;
  Result := JoinPath(Result, 'DNR');
end;

procedure AddPlace(var L: TPlaces; const T, P: AnsiString; K: TPlaceKind);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)].Title := T; L[High(L)].Path := P; L[High(L)].Kind := K;
end;

function Places: TPlaces;
var
  Mask, T: DWORD;
  I: Integer;
  R: UnicodeString;
  Buf: array[0..127] of WideChar;
  S: AnsiString;
begin
  Result := nil;
  Mask := GetLogicalDrives;
  for I := 0 to 25 do
    if Mask and (DWORD(1) shl I) <> 0 then
    begin
      R := UnicodeString(WideChar(Ord('A') + I)) + ':\';
      T := GetDriveTypeW(PWideChar(R));
      S := '';
      Buf[0] := #0;
      { only fixed disks are asked for a label: a dead network share or an empty
        card reader would block for seconds }
      if T = DRIVE_FIXED then
        if GetVolumeInformationW(PWideChar(R), @Buf[0], 127, nil, DWORD(nil^), DWORD(nil^), nil, 0) then
          S := U(UnicodeString(PWideChar(@Buf[0])));
      if S = '' then
        case T of
          DRIVE_REMOVABLE: S := 'Removable disk';
          DRIVE_REMOTE: S := 'Network drive';
          DRIVE_CDROM: S := 'Optical drive';
        else S := 'Local disk';
        end;
      AddPlace(Result, S, U(R), pkDrive);
    end;
  AddPlace(Result, 'Home', HomeDir, pkHome);
  S := JoinPath(HomeDir, 'Desktop');   if DirExists_(S) then AddPlace(Result, 'Desktop', S, pkDesktop);
  S := JoinPath(HomeDir, 'Documents'); if DirExists_(S) then AddPlace(Result, 'Documents', S, pkDocs);
  S := JoinPath(HomeDir, 'Downloads'); if DirExists_(S) then AddPlace(Result, 'Downloads', S, pkDown);
end;

function OpenWithSystem(const P: AnsiString): Boolean;
begin
  if Pos('://', P) > 0 then Result := Ok(ShellExecuteW(0, nil, PWideChar(W(P)), nil, nil, SW_SHOWNORMAL) > 32)
  else Result := Ok(ShellExecuteW(0, nil, PWideChar(W(P)), nil, PWideChar(W(ParentOf(P))), SW_SHOWNORMAL) > 32);
end;

function GetTickCount64_: QWord; stdcall; external 'kernel32.dll' name 'GetTickCount64';

function NowMs: QWord;
begin
  Result := GetTickCount64_;
end;

function CreateJobObjectW(SA: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(J, P: THandle): BOOL; stdcall; external 'kernel32.dll';
function TerminateJobObject(J: THandle; Code: UINT): BOOL; stdcall; external 'kernel32.dll';

function TShellRun.Start(const Cmd, Dir: AnsiString): Boolean;
var
  SA: TSecurityAttributes;
  SI: TStartupInfoW;
  PI: TProcessInformation;
  HW, HNul: THandle;
  L, WD: UnicodeString;
begin
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA); SA.bInheritHandle := True;
  Result := Ok(CreatePipe(HOut, HW, @SA, 65536));
  if not Result then Exit;
  SetHandleInformation(HOut, HANDLE_FLAG_INHERIT, 0);
  HNul := CreateFileW('NUL', GENERIC_READ, 3, @SA, OPEN_EXISTING, 0, 0);
  FillChar(SI, SizeOf(SI), 0);
  SI.cb := SizeOf(SI);
  SI.dwFlags := STARTF_USESTDHANDLES;
  SI.hStdInput := HNul; SI.hStdOutput := HW; SI.hStdError := HW;
  { the output pane decodes UTF-8. cmd reads the code page once, at start, so the
    command needs an inner cmd started after chcp }
  L := 'cmd.exe /d /s /c "chcp 65001>nul & cmd.exe /d /s /c "' + W(Cmd) + '""';
  UniqueString(L);
  WD := W(Dir);
  Result := Ok(CreateProcessW(nil, PWideChar(L), nil, nil, True,
                              CREATE_NO_WINDOW or CREATE_SUSPENDED, nil,
                              PWideChar(WD), SI, PI));
  CloseHandle(HW);
  if HNul <> INVALID_HANDLE_VALUE then CloseHandle(HNul);
  if Result then
  begin
    { the job makes Stop reach everything the command started, not only cmd }
    HJob := CreateJobObjectW(nil, nil);
    if HJob <> 0 then AssignProcessToJobObject(HJob, PI.hProcess);
    ResumeThread(PI.hThread);
    CloseHandle(PI.hThread); HProc := PI.hProcess; Running := True;
  end
  else begin CloseHandle(HOut); HOut := 0 end;
end;

function TShellRun.Poll: RawByteString;
var
  N, G: DWORD;
  Done: Boolean;
begin
  Result := '';
  if not Running then Exit;
  Done := WaitForSingleObject(HProc, 0) = WAIT_OBJECT_0;
  N := 0;
  if PeekNamedPipe(HOut, nil, 0, nil, @N, nil) and (N > 0) then
  begin
    if N > 262144 then N := 262144;
    SetLength(Result, N);
    G := 0;
    ReadFile(HOut, Result[1], N, G, nil);
    SetLength(Result, G);
    Exit;
  end;
  if Done then
  begin
    GetExitCodeProcess(HProc, G);
    ExitCode := LongInt(G);
    CloseHandle(HProc); CloseHandle(HOut);
    if HJob <> 0 then CloseHandle(HJob);
    HProc := 0; HOut := 0; HJob := 0;
    Running := False;
  end;
end;

procedure TShellRun.Kill_;
begin
  if not Running then Exit;
  if (HJob = 0) or not TerminateJobObject(HJob, 130) then TerminateProcess(HProc, 130);
end;

{$ELSE}
{ ===== Unix ============================================================= }

var
  ErrCode: LongInt = 0;

function Ok(B: Boolean): Boolean;
begin
  if not B then ErrCode := fpGetErrno;
  Result := B;
end;

function LastErr: AnsiString;
begin
  Result := SysErrorMessage(ErrCode);
end;

function Args: TStrings_;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, argc - 1);
  for I := 1 to argc - 1 do Result[I - 1] := AnsiString(argv[I]);
end;

function ExePath: AnsiString;
begin
{$IFDEF LINUX}
  Result := fpReadLink('/proc/self/exe');
  if Result <> '' then Exit;
{$ENDIF}
  Result := FullPath(AnsiString(argv[0]), '');
end;

function EnvStr(const Name: AnsiString): AnsiString;
begin
  Result := AnsiString(fpGetEnv(PChar(Name)));
end;

function RealCase(const P: AnsiString): AnsiString;
begin
  Result := P;
end;

procedure FillEntry(var E: TEntry; const S: BaseUnix.Stat);
begin
  E.IsDir := fpS_ISDIR(S.st_mode);
  E.IsLink := fpS_ISLNK(S.st_mode);
  E.Hidden := (E.Name <> '') and (E.Name[1] = '.');
  E.ReadOnly := S.st_mode and &222 = 0;
  E.Marked := False;
  E.Time := LocalTimeOf(S.st_mtime);
  if E.IsDir then begin E.Size := -1; E.Kind := kDir end
  else begin
    E.Size := S.st_size;
    E.Kind := KindOf(E.Name);
    if (E.Kind in [kFile, kText, kCode]) and (ExtOf(E.Name) = '') and (S.st_mode and &111 <> 0) then
      E.Kind := kExe;
  end;
end;

function Stat(const P: AnsiString; out E: TEntry; Follow: Boolean): Boolean;
var
  S: BaseUnix.Stat;
begin
  E.Name := NameOf(P);
  if Follow then Result := Ok(fpStat(PChar(P), S) = 0)
  else Result := Ok(fpLStat(PChar(P), @S) = 0);
  if Result then FillEntry(E, S);
end;

function ListDir(const P: AnsiString; out L: TEntries): Boolean;
var
  D: pDir;
  E: pDirent;
  N: Integer;
  S, T: BaseUnix.Stat;
  Nm: AnsiString;
begin
  L := nil; N := 0;
  D := fpOpenDir(PChar(P));
  Result := Ok(D <> nil);
  if not Result then Exit;
  repeat
    E := fpReadDir(D^);
    if E = nil then Break;
    Nm := AnsiString(PChar(@E^.d_name[0]));
    if (Nm = '.') or (Nm = '..') then Continue;
    if fpLStat(PChar(JoinPath(P, Nm)), @S) <> 0 then Continue;
    if N > High(L) then SetLength(L, N * 2 + 64);
    L[N].Name := Nm;
    FillEntry(L[N], S);
    { a link to a directory is entered like one }
    if L[N].IsLink and (fpStat(PChar(JoinPath(P, Nm)), T) = 0) then
    begin
      FillEntry(L[N], T);
      L[N].IsLink := True;
    end;
    Inc(N);
  until False;
  fpCloseDir(D^);
  SetLength(L, N);
end;

function IsLinkPath(const P: AnsiString): Boolean;
var
  S: BaseUnix.Stat;
begin
  Result := (fpLStat(PChar(P), @S) = 0) and fpS_ISLNK(S.st_mode);
end;

function SameFile(const A, B: AnsiString): Boolean;
var
  SA, SB: BaseUnix.Stat;
begin
  Result := (fpStat(PChar(A), SA) = 0) and (fpStat(PChar(B), SB) = 0) and
            (SA.st_dev = SB.st_dev) and (SA.st_ino = SB.st_ino);
end;

function MakeDir(const P: AnsiString): Boolean;
begin
  Result := Ok(fpMkDir(PChar(P), &777) = 0);
end;

function RemoveFile(const P: AnsiString): Boolean;
begin
  Result := Ok(fpUnlink(PChar(P)) = 0);
end;

function RemoveDir_(const P: AnsiString): Boolean;
begin
  Result := Ok(fpRmDir(PChar(P)) = 0);
end;

function Rename_(const A, B: AnsiString; Replace: Boolean): Boolean;
begin
  if not Replace and Exists(B) and not SameFile(A, B) then
  begin
    ErrCode := ESysEEXIST;
    Exit(False);
  end;
  Result := Ok(fpRename(PChar(A), PChar(B)) = 0);
end;

function CopyLink(const A, B: AnsiString): Boolean;
var
  T: AnsiString;
begin
  T := fpReadLink(A);
  Result := Ok((T <> '') and (fpSymlink(PChar(T), PChar(B)) = 0));
end;

function CopyMeta(const A, B: AnsiString): Boolean;
var
  S: BaseUnix.Stat;
  T: TUTimBuf;
begin
  Result := Ok(fpStat(PChar(A), S) = 0);
  if not Result then Exit;
  Result := Ok(fpChmod(PChar(B), S.st_mode and &7777) = 0);
  T.actime := S.st_atime; T.modtime := S.st_mtime;
  fpUtime(PChar(B), @T);
end;

function UriEsc(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in ['a'..'z', 'A'..'Z', '0'..'9', '/', '.', '-', '_', '~'] then Result := Result + S[I]
    else Result := Result + '%' + HexStr(Ord(S[I]), 2);
end;

function Trash(const P: AnsiString): Boolean;
var
  Base, Nm, Dst: AnsiString;
  I: Integer;
begin
{$IFDEF DARWIN}
  Base := JoinPath(HomeDir, '.Trash');
  { a new user may not have one yet }
  if not DirExists_(Base) then
  begin
    if not MakeDirs(Base) then Exit(False);
    fpChmod(PChar(Base), &700);
  end;
  Dst := JoinPath(Base, NameOf(P));
  if Exists(Dst) then Dst := Dst + ' ' + FormatDateTime('hh.nn.ss.zzz', Now);
  Result := Rename_(P, Dst, False);
{$ELSE}
  { freedesktop.org trash specification }
  Base := EnvStr('XDG_DATA_HOME');
  if Base = '' then Base := JoinPath(HomeDir, '.local/share');
  Base := JoinPath(Base, 'Trash');
  if not (MakeDirs(JoinPath(Base, 'files')) and MakeDirs(JoinPath(Base, 'info'))) then Exit(False);
  Nm := NameOf(P);
  Dst := Nm; I := 1;
  while Exists(JoinPath(Base, 'files/' + Dst)) or Exists(JoinPath(Base, 'info/' + Dst + '.trashinfo')) do
  begin
    Inc(I);
    Dst := Nm + '.' + IntToStr(I);
  end;
  Result := SaveBytes(JoinPath(Base, 'info/' + Dst + '.trashinfo'),
    '[Trash Info]'#10'Path=' + UriEsc(P) + #10'DeletionDate=' +
    FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Now) + #10);
  if not Result then Exit;
  Result := Rename_(P, JoinPath(Base, 'files/' + Dst), False);
  if not Result then
  begin
    I := ErrCode;
    RemoveFile(JoinPath(Base, 'info/' + Dst + '.trashinfo'));
    ErrCode := I;
  end;
{$ENDIF}
end;

function OpenRead(const P: AnsiString): TFile_;
begin
  Result := fpOpen(PChar(P), O_RDONLY);
  Ok(Result >= 0);
end;

function OpenNew(const P: AnsiString): TFile_;
begin
  Result := fpOpen(PChar(P), O_WRONLY or O_CREAT or O_EXCL, &666);
  Ok(Result >= 0);
end;

function ReadF(F: TFile_; Buf: Pointer; N: LongInt): LongInt;
begin
  repeat Result := fpRead(F, PChar(Buf), N) until (Result >= 0) or (fpGetErrno <> ESysEINTR);
  Ok(Result >= 0);
end;

function WriteF(F: TFile_; Buf: Pointer; N: LongInt): Boolean;
var
  G: LongInt;
  P: PChar;
begin
  P := Buf;
  while N > 0 do
  begin
    G := fpWrite(F, P, N);
    if (G < 0) and (fpGetErrno = ESysEINTR) then Continue;
    if G <= 0 then Exit(Ok(False));
    Inc(P, G); Dec(N, G);
  end;
  Result := True;
end;

function SeekF(F: TFile_; Pos: Int64): Boolean;
begin
  Result := fpLSeek(F, Pos, SEEK_SET) >= 0;
end;

function CloseF(F: TFile_): Boolean;
begin
  Result := Ok(fpClose(F) = 0);
end;

function Space(const P: AnsiString; out Free, Total: Int64): Boolean;
var
  S: TStatFS;
begin
  Free := 0; Total := 0;
  Result := fpStatFS(PChar(P), @S) = 0;
  if Result then
  begin
    Free := Int64(S.bavail) * Int64(S.bsize);
    Total := Int64(S.blocks) * Int64(S.bsize);
  end;
end;

function HomeDir: AnsiString;
begin
  Result := EnvStr('HOME');
  if Result = '' then Result := '/';
end;

function LocalOf(Unix: Int64): TDateTime;
begin
  Result := LocalTimeOf(Unix);
end;

function ConfigDir: AnsiString;
begin
{$IFDEF DARWIN}
  Result := JoinPath(HomeDir, 'Library/Application Support/DNR');
{$ELSE}
  Result := EnvStr('XDG_CONFIG_HOME');
  if Result = '' then Result := JoinPath(HomeDir, '.config');
  Result := JoinPath(Result, 'dnr');
{$ENDIF}
end;

function Places: TPlaces;
  procedure Add(const T, P: AnsiString; K: TPlaceKind);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Title := T; Result[High(Result)].Path := P; Result[High(Result)].Kind := K;
  end;
  procedure Sub(const T, N: AnsiString; K: TPlaceKind);
  begin
    if DirExists_(JoinPath(HomeDir, N)) then Add(T, JoinPath(HomeDir, N), K);
  end;
  procedure Mounts(const Root: AnsiString; Deep: Boolean);
  var
    L: TEntries;
    I: Integer;
  begin
    if DirExists_(Root) and ListDir(Root, L) then
      for I := 0 to High(L) do
        if L[I].IsDir and not L[I].Hidden and (Length(Result) < 40) then
          if Deep then Mounts(JoinPath(Root, L[I].Name), False)
          else Add(L[I].Name, JoinPath(Root, L[I].Name), pkDrive);
  end;
begin
  Result := nil;
  Add('File system', '/', pkDrive);
{$IFDEF DARWIN}
  Mounts('/Volumes', False);
{$ELSE}
  Mounts('/mnt', False);
  Mounts('/media', True);
  Mounts('/run/media', True);
{$ENDIF}
  Add('Home', HomeDir, pkHome);
  Sub('Desktop', 'Desktop', pkDesktop);
  Sub('Documents', 'Documents', pkDocs);
  Sub('Downloads', 'Downloads', pkDown);
end;

function OpenWithSystem(const P: AnsiString): Boolean;
var
  Pid, St: LongInt;
  A: array[0..5] of PChar;
begin
  { double fork: the viewer is reparented to init and never becomes a zombie }
  Pid := fpFork;
  if Pid < 0 then Exit(Ok(False));
  if Pid = 0 then
  begin
    if fpFork = 0 then
    begin
      fpSetSid;
      A[0] := '/bin/sh'; A[1] := '-c'; A[3] := 'sh'; A[4] := PChar(P); A[5] := nil;
      A[2] := {$IFDEF DARWIN}'exec open "$1"'{$ELSE}'exec xdg-open "$1" >/dev/null 2>&1'{$ENDIF};
      fpExecve(A[0], @A[0], envp);
      fpExit(127);
    end;
    fpExit(0);
  end;
  fpWaitPid(Pid, St, 0);
  Result := True;
end;

var
  LastMs: QWord = 0;

{ The clock of the system can be set back, and then what waits would seem to have waited for ages }
function NowMs: QWord;
var
  T: TTimeVal;
begin
  fpGetTimeOfDay(@T, nil);
  ZoneTick(T.tv_sec);
  Result := QWord(T.tv_sec) * 1000 + QWord(T.tv_usec) div 1000;
  if Result < LastMs then Result := LastMs;
  LastMs := Result;
end;

procedure SignalAll(Pid, Sig: LongInt);
begin
  if Pid <= 1 then Exit;
  { the group is there only when the new process has made it, which takes a moment after the fork.
    A signal that came too early was lost, and dn waited for an end that never came }
  if fpKill(-Pid, Sig) <> 0 then fpKill(Pid, Sig);
end;

function TShellRun.Start(const Cmd, Dir: AnsiString): Boolean;
var
  P: TFilDes;
  A: array[0..3] of PChar;
  N: LongInt;
begin
  Result := Ok(fpPipe(P) = 0);
  if not Result then Exit;
  Pid := fpFork;
  if Pid < 0 then
  begin
    Ok(False);
    fpClose(P[0]); fpClose(P[1]);
    Exit(False);
  end;
  if Pid = 0 then
  begin
    fpSetSid;
    if fpChDir(PChar(Dir)) <> 0 then fpExit(126);
    N := fpOpen('/dev/null', O_RDONLY);
    fpDup2(N, 0); fpDup2(P[1], 1); fpDup2(P[1], 2);
    for N := 3 to 63 do fpClose(N);
    A[0] := '/bin/sh'; A[1] := '-c'; A[2] := PChar(Cmd); A[3] := nil;
    fpExecve(A[0], @A[0], envp);
    fpExit(127);
  end;
  fpClose(P[1]);
  Fd := P[0];
  fpFcntl(Fd, F_SETFL, fpFcntl(Fd, F_GETFL, 0) or O_NONBLOCK);
  Running := True;
end;

function TShellRun.Poll: RawByteString;
var
  N, St: LongInt;
begin
  Result := '';
  if not Running then Exit;
  SetLength(Result, 65536);
  N := fpRead(Fd, PChar(Result), 65536);
  if N > 0 then begin SetLength(Result, N); Exit end;
  SetLength(Result, 0);
  St := 0;
  if fpWaitPid(Pid, St, WNOHANG) = Pid then
  begin
    { drain what arrived between the read and the exit }
    SetLength(Result, 65536);
    N := fpRead(Fd, PChar(Result), 65536);
    if N < 0 then N := 0;
    SetLength(Result, N);
    fpClose(Fd);
    if wIfExited(St) then ExitCode := wExitStatus(St) else ExitCode := 128 + wTermSig(St);
    Running := False;
  end;
end;

procedure TShellRun.Kill_;
begin
  if Running then SignalAll(Pid, SIGTERM);
end;
{$ENDIF}

{ ===== Shared =========================================================== }

destructor TShellRun.Destroy;
begin
  Kill_;
  inherited Destroy;
end;

procedure InitUtf8;
begin
  { Without this, assigning a UTF8String to an AnsiString would convert to the
    ANSI code page and silently destroy names. }
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);
end;

function JoinPath(const A, B: AnsiString): AnsiString;
begin
  if (A = '') or (A[Length(A)] = SepOf(A)) then Result := A + B else Result := A + SepOf(A) + B;
end;

function IsRemote(const P: AnsiString): Boolean;
begin
  Result := Copy(P, 1, 7) = 'sftp://';
end;

function SepOf(const P: AnsiString): Char;
begin
  if IsRemote(P) then Result := '/' else Result := Sep;
end;

function RootLen(const P: AnsiString): Integer;
{$IFDEF MSWINDOWS}
var
  N: Integer;
begin
  if IsRemote(P) then
  begin
    Result := 8;
    while (Result < Length(P)) and (P[Result] <> '/') do Inc(Result);
    Exit;
  end;
  if (Length(P) >= 2) and (P[2] = ':') then
  begin
    if (Length(P) >= 3) and (P[3] = '\') then Exit(3);
    Exit(2);
  end;
  if Copy(P, 1, 2) = '\\' then
  begin
    Result := 3; N := 0;
    while Result <= Length(P) do
    begin
      if P[Result] = '\' then begin Inc(N); if N = 2 then Exit end;
      Inc(Result);
    end;
    Exit(Length(P));
  end;
  if Copy(P, 1, 1) = '\' then Result := 1 else Result := 0;
end;
{$ELSE}
begin
  if IsRemote(P) then
  begin
    Result := 8;
    while (Result < Length(P)) and (P[Result] <> '/') do Inc(Result);
    Exit;
  end;
  if (P <> '') and (P[1] = '/') then Result := 1 else Result := 0;
end;
{$ENDIF}

function ParentOf(const P: AnsiString): AnsiString;
var
  I, R: Integer;
  Sep: Char;
begin
  Sep := SepOf(P);
  R := RootLen(P);
  I := Length(P);
  if (I > R) and (P[I] = Sep) then Dec(I);
  if I <= R then Exit('');
  while (I > R) and (P[I] <> Sep) do Dec(I);
  if I <= R then Result := Copy(P, 1, R) else Result := Copy(P, 1, I - 1);
end;

function NameOf(const P: AnsiString): AnsiString;
var
  I, E: Integer;
  Sep: Char;
begin
  Sep := SepOf(P);
  E := Length(P);
  if (E > RootLen(P)) and (P[E] = Sep) then Dec(E);
  I := E;
  while (I > 0) and (P[I] <> Sep) do Dec(I);
  if (I = E) or (E <= RootLen(P)) then Result := P else Result := Copy(P, I + 1, E - I);
end;

function ExtOf(const Name: AnsiString): AnsiString;
var
  I: Integer;
begin
  for I := Length(Name) downto 2 do
    if Name[I] = '.' then Exit(LowerU(Copy(Name, I + 1, MaxInt)))
    else if Name[I] = Sep then Break;
  Result := '';
end;

function RunDir: AnsiString;
begin
  Result := HomeDir;
  if not DirExists_(Result) then Result := {$IFDEF MSWINDOWS}FullPath('\', ''){$ELSE}'/'{$ENDIF};
end;

function FullPath(const P, Base: AnsiString): AnsiString;
var
  S, Part: AnsiString;
  I, J, R: Integer;
  Sep: Char;
begin
  S := P;
  if IsRemote(Base) and not IsRemote(S) and (Copy(S, 1, 1) = '/') then S := Copy(Base, 1, RootLen(Base) - Ord(Base[RootLen(Base)] = '/')) + S;
  Sep := SepOf(S);
  if (Sep = SepOf('')) and IsRemote(Base) and (RootLen(S) = 0) then Sep := '/';
{$IFDEF MSWINDOWS}
  if Sep = '\' then
  for I := 1 to Length(S) do if S[I] = '/' then S[I] := '\';
{$ENDIF}
  if (S = '~') or (Copy(S, 1, 2) = '~' + Sep) then S := HomeDir + Copy(S, 2, MaxInt);
  R := RootLen(S);
{$IFDEF MSWINDOWS}
  if (R = 2) and (Length(S) = 2) then begin S := S + '\'; R := 3 end;
  if R = 1 then begin S := Copy(Base, 1, 2) + S; R := 3 end;
{$ENDIF}
  if R = 0 then
  begin
    if Base <> '' then S := JoinPath(Base, S)
{$IFDEF MSWINDOWS}
    else S := JoinPath(CurDir_, S);
{$ELSE}
    else S := JoinPath(fpGetCwd, S);
{$ENDIF}
    R := RootLen(S);
  end;
  Result := Copy(S, 1, R);
  I := R + 1;
  while I <= Length(S) do
  begin
    J := I;
    while (J <= Length(S)) and (S[J] <> Sep) do Inc(J);
    Part := Copy(S, I, J - I);
    if Part = '..' then
    begin
      if ParentOf(Result) <> '' then Result := ParentOf(Result);
    end
    else if (Part <> '') and (Part <> '.') then Result := JoinPath(Result, Part);
    I := J + 1;
  end;
end;

function SameName(const A, B: AnsiString): Boolean;
begin
{$IF DEFINED(MSWINDOWS) OR DEFINED(DARWIN)}
  if IsRemote(A) then Exit(A = B);
  Result := LowerU(A) = LowerU(B);
{$ELSE}
  Result := A = B;
{$ENDIF}
end;

function IsInside(const Child, Dir: AnsiString): Boolean;
var
  D: AnsiString;
  Sep: Char;
begin
  Sep := SepOf(Dir);
  D := Dir;
  if (D <> '') and (D[Length(D)] <> Sep) then D := D + Sep;
  Result := SameName(Child, Dir) or SameName(Copy(Child, 1, Length(D)), D);
end;

function OnlyAway(const P: AnsiString): Boolean;
{$IFDEF MSWINDOWS}
const
  { offline, and what OneDrive and the like say: read when opened, read when touched }
  Away = $1000 or $40000 or $400000;
var
  A: LongWord;
begin
  A := GetFileAttributesW(PWideChar(WP(P)));
  Result := (A <> $FFFFFFFF) and (A and Away <> 0);
end;
{$ELSE}{$IFDEF DARWIN}
var
  S: BaseUnix.Stat;
begin
  { SF_DATALESS }
  Result := (fpStat(PChar(P), S) = 0) and (S.st_flags and $40000000 <> 0);
end;
{$ELSE}
begin
  Result := False;
end;
{$ENDIF}{$ENDIF}

function Exists(const P: AnsiString): Boolean;
var
  E: TEntry;
begin
  Result := Stat(P, E, False);
end;

function DirExists_(const P: AnsiString): Boolean;
var
  E: TEntry;
begin
  Result := Stat(P, E, True) and E.IsDir;
end;

function MakeDirs(const P: AnsiString): Boolean;
var
  Up: AnsiString;
begin
  if DirExists_(P) then Exit(True);
  Up := ParentOf(P);
  if (Up <> '') and not MakeDirs(Up) then Exit(False);
  Result := MakeDir(P);
end;

function TempBase: AnsiString;
begin
{$IFDEF MSWINDOWS}
  Result := EnvStr('TEMP');
  if Result = '' then Result := EnvStr('TMP');
{$ELSE}
  Result := EnvStr('TMPDIR');
{$ENDIF}
  if (Result = '') or not DirExists_(Result) then Result := {$IFDEF MSWINDOWS}HomeDir{$ELSE}'/tmp'{$ENDIF};
end;

function PrivateDir(const Base: AnsiString): AnsiString;
var
  I: Integer;
begin
  for I := 0 to 99 do
  begin
    Result := JoinPath(Base, '.dn-' + LowerCase(IntToHex(NowMs * 100 + QWord(I), 8)));
{$IFDEF MSWINDOWS}
    if not Exists(Result) and MakeDir(Result) then Exit;
{$ELSE}
    if fpMkDir(Result, &700) = 0 then Exit;
{$ENDIF}
  end;
  Result := '';
end;

procedure MakeReadOnly(const P: AnsiString; On_: Boolean = True);
begin
{$IFDEF MSWINDOWS}
  if On_ then SetFileAttributesW(PWideChar(WP(P)), FILE_ATTRIBUTE_READONLY) else SetFileAttributesW(PWideChar(WP(P)), FILE_ATTRIBUTE_NORMAL);
{$ELSE}
  if On_ then fpChmod(PChar(P), &400) else fpChmod(PChar(P), &600);
{$ENDIF}
end;

function LoadBytes(const P: AnsiString; Max: Int64; out S: RawByteString): Boolean;
var
  F: TFile_;
  N, G: LongInt;
begin
  S := '';
  F := OpenRead(P);
  if F = NoFile then Exit(False);
  N := 0;
  repeat
    if N >= Max then Break;
    if N + 65536 > Length(S) then SetLength(S, N * 2 + 65536);
    G := ReadF(F, @S[N + 1], 65536);
    if G > 0 then Inc(N, G);
  until G <= 0;
  Result := (G >= 0) or (N >= Max);
  if N > Max then N := Max;
  SetLength(S, N);
  CloseF(F);
end;

function NewVersion(const P: AnsiString; out Dst: AnsiString): AnsiString;
{$IFDEF UNIX}
var
  L: AnsiString;
  Hops: Integer;
{$ENDIF}
begin
  Dst := P;
{$IFDEF UNIX}
  { edit through a symlink instead of replacing it }
  for Hops := 1 to 16 do
  begin
    L := fpReadLink(Dst);
    if L = '' then Break;
    Dst := FullPath(L, ParentOf(Dst));
  end;
{$ENDIF}
  Result := Dst + '.dnr-new';
  if Exists(Result) then RemoveFile(Result);
end;

function PutInPlace(const T, Dst: AnsiString): Boolean;
var
  Old: Boolean;
{$IFDEF UNIX}
  St: BaseUnix.Stat;
{$ENDIF}
  Keep: {$IFDEF MSWINDOWS}DWORD{$ELSE}LongInt{$ENDIF};
begin
  Result := True;
  Old := Exists(Dst);
{$IFDEF UNIX}
  if Result and Old and (fpStat(PChar(Dst), St) = 0) then fpChmod(PChar(T), St.st_mode and &7777);
  if Result then Result := Rename_(T, Dst, Old);
{$ELSE}
  { ReplaceFile keeps the original's ACL, attributes and alternate streams }
  if Result then
    if Old then Result := Ok(ReplaceFileW(PWideChar(WP(Dst)), PWideChar(WP(T)), nil, 2, nil, nil))
    else Result := Rename_(T, Dst, False);
{$ENDIF}
  if not Result then begin Keep := ErrCode; RemoveFile(T); ErrCode := Keep end;
end;

function SaveBytes(const P: AnsiString; const S: RawByteString): Boolean;
var
  T, Dst: AnsiString;
  F: TFile_;
  Keep: {$IFDEF MSWINDOWS}DWORD{$ELSE}LongInt{$ENDIF};
begin
  T := NewVersion(P, Dst);
  F := OpenNew(T);
  if F = NoFile then Exit(False);
  Result := (S = '') or WriteF(F, @S[1], Length(S));
  Result := CloseF(F) and Result;
  if Result then Exit(PutInPlace(T, Dst));
  Keep := ErrCode; RemoveFile(T); ErrCode := Keep;
end;

{ The capital of a letter is what LowerU makes that letter of }
function UpperU(const S: AnsiString): AnsiString;
const
  Far: array[0..2] of Byte = (32, 80, 1);
var
  I, J: Integer;
  C: LongWord;
  L, U: AnsiString;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] < #$C3) or (S[I] > #$D1) or (I = Length(S)) or (Ord(S[I + 1]) and $C0 <> $80) then
    begin
      if S[I] in ['a'..'z'] then Result := Result + Chr(Ord(S[I]) - 32) else Result := Result + S[I];
      Inc(I);
      Continue;
    end;
    L := Copy(S, I, 2);
    C := (LongWord(Ord(S[I]) and $1F) shl 6) or LongWord(Ord(S[I + 1]) and $3F);
    if C = $3C2 then C := $3C3;      { the sigma at the end of a word }
    if C = $3C3 then L := #$CF#$83;
    for J := 0 to High(Far) do
    begin
      U := Chr($C0 or ((C - Far[J]) shr 6)) + Chr($80 or ((C - Far[J]) and $3F));
      if LowerU(U) = L then begin L := U; Break end;
    end;
    Result := Result + L;
    Inc(I, 2);
  end;
end;

function LowerU(const S: AnsiString): AnsiString;
var
  I, J: Integer;
  C: LongWord;
begin
  Result := S;
  I := 1;
  while I <= Length(S) do
    case S[I] of
      'A'..'Z': begin Result[I] := Chr(Ord(S[I]) + 32); Inc(I) end;
      #$C3..#$D1:
        begin
          if (I = Length(S)) or (Ord(S[I + 1]) and $C0 <> $80) then begin Inc(I); Continue end;
          C := (LongWord(Ord(S[I]) and $1F) shl 6) or LongWord(Ord(S[I + 1]) and $3F);
          J := 0;
          if ((C >= $C0) and (C <= $DE) and (C <> $D7)) or ((C >= $391) and (C <= $3A9)) or
             ((C >= $410) and (C <= $42F)) then J := 32
          else if (C >= $400) and (C <= $40F) then J := 80
          else if (C >= $100) and (C <= $137) and not Odd(C) and (C <> $130) then J := 1
          else if ((C >= $139) and (C <= $148) or (C >= $179) and (C <= $17E)) and Odd(C) then J := 1
          else if (C >= $14A) and (C <= $177) and not Odd(C) then J := 1
          else if (C >= $460) and (C <= $481) and not Odd(C) then J := 1;
          Inc(C, J);
          Result[I] := Chr($C0 or (C shr 6)); Result[I + 1] := Chr($80 or (C and $3F));
          Inc(I, 2);
        end;
    else Inc(I);
    end;
end;

function NatCompare(const A, B: AnsiString): Integer;
var
  X, Y: AnsiString;
  I, J, SI, SJ: Integer;
begin
  X := LowerU(A); Y := LowerU(B);
  I := 1; J := 1;
  while (I <= Length(X)) and (J <= Length(Y)) do
  begin
    if (X[I] in ['0'..'9']) and (Y[J] in ['0'..'9']) then
    begin
      while (I < Length(X)) and (X[I] = '0') and (X[I + 1] in ['0'..'9']) do Inc(I);
      while (J < Length(Y)) and (Y[J] = '0') and (Y[J + 1] in ['0'..'9']) do Inc(J);
      SI := I; SJ := J;
      while (I <= Length(X)) and (X[I] in ['0'..'9']) do Inc(I);
      while (J <= Length(Y)) and (Y[J] in ['0'..'9']) do Inc(J);
      if I - SI <> J - SJ then Exit((I - SI) - (J - SJ));
      Result := CompareStr(Copy(X, SI, I - SI), Copy(Y, SJ, J - SJ));
      if Result <> 0 then Exit;
      Continue;
    end;
    if X[I] <> Y[J] then Exit(Ord(X[I]) - Ord(Y[J]));
    Inc(I); Inc(J);
  end;
  Result := (Length(X) - I) - (Length(Y) - J);
  if Result = 0 then Result := CompareStr(A, B);
end;

function Glob(const M, S: AnsiString): Boolean;
var
  I, J, Star, Mark: Integer;
begin
  I := 1; J := 1; Star := 0; Mark := 0;
  while J <= Length(S) do
    if (I <= Length(M)) and (M[I] = '*') then begin Star := I; Mark := J; Inc(I) end
    else if (I <= Length(M)) and ((M[I] = '?') or (M[I] = S[J])) then begin Inc(I); Inc(J) end
    else if Star > 0 then begin I := Star + 1; Inc(Mark); J := Mark end
    else Exit(False);
  while (I <= Length(M)) and (M[I] = '*') do Inc(I);
  Result := I > Length(M);
end;

function MaskMatch(const Mask, Name: AnsiString): Boolean;
var
  M, S, One: AnsiString;
  P: Integer;
begin
  Result := False;
  M := LowerU(Mask); S := LowerU(Name);
  while M <> '' do
  begin
    P := Pos(';', M);
    if P = 0 then P := Length(M) + 1;
    One := Trim(Copy(M, 1, P - 1));
    Delete(M, 1, P);
    if One = '*.*' then One := '*';
    if (One <> '') and Glob(One, S) then Exit(True);
  end;
end;

function HumanSize(N: Int64): AnsiString;
const
  Un: array[0..5] of AnsiString = ('B', 'KB', 'MB', 'GB', 'TB', 'PB');
var
  V: Double;
  I: Integer;
begin
  if N < 0 then Exit('');
  if N < 1000 then Exit(IntToStr(N) + ' B');
  V := N; I := 0;
  while (V >= 999.5) and (I < 5) do begin V := V / 1024; Inc(I) end;
  if V < 9.95 then Str(V:0:1, Result) else Str(V:0:0, Result);
  Result := Result + ' ' + Un[I];
end;

function Grouped(N: Int64): AnsiString;
var
  I: Integer;
begin
  Result := IntToStr(N);
  I := Length(Result) - 2;
  while I > 1 do begin Insert(',', Result, I); Dec(I, 3) end;
end;

function KindOf(const Name: AnsiString): TKind;
const
  Tb: array[0..6] of record K: TKind; X: AnsiString end = (
    (K: kArchive; X: ' zip rar 7z gz tgz bz2 xz zst tar arj lzh ace cab iso deb rpm pkg dmg jar whl '),
    (K: kImage; X: ' png jpg jpeg gif bmp svg webp ico tif tiff heic avif psd xcf raw pcx '),
    (K: kAudio; X: ' mp3 wav flac ogg opus m4a aac wma mid midi mod xm '),
    (K: kVideo; X: ' mp4 mkv avi mov webm wmv mpg mpeg m4v flv '),
    (K: kCode; X: ' pas pp inc lpr dpr c h cc cpp hpp cs java kt js mjs ts tsx jsx py rb go rs swift php ' +
                  'lua pl sh bash zsh ps1 bat cmd asm nasm s sql html htm css scss xml json yaml yml toml ini cfg ' +
                  'conf mk cmake gradle def rc vue m r jl ex hs ml scad ' +
                  'zig nix dart kts cxx hh hxx csx pyw rake gemspec psm1 psd1 mjsx cts mts jsonc svelte el patch diff dockerfile '),
    (K: kExe; X: ' exe com msi dll so dylib app appimage scr sys '),
    (K: kDoc; X: ' pdf doc docx docm dot dotx dotm odt rtf xls xlsx xlsm xlsb xlt xltx xltm ods csv ppt pptx pptm pps ppsx ppsm pot potx potm odp epub ')
  );
var
  E: AnsiString;
  I: Integer;
begin
  E := ExtOf(Name);
  if E = '' then
  begin
    E := LowerU(Name);
    if (E = 'makefile') or (E = 'dockerfile') then Exit(kCode);
    if (E = 'readme') or (E = 'license') or (E = 'copying') or (E = 'changelog') then Exit(kText);
    Exit(kFile);
  end;
  if (E = 'txt') or (E = 'md') or (E = 'log') or (E = 'rst') or (E = 'nfo') or (E = 'diz') then Exit(kText);
  for I := 0 to High(Tb) do
    if Pos(' ' + E + ' ', Tb[I].X) > 0 then Exit(Tb[I].K);
  Result := kFile;
end;

end.
