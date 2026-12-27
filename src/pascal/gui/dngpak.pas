{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the programs carried inside this binary
//
//  fd, TMSU, ELinks, Himalaya and ExifTool (with the Perl it needs) are packed into dn by
//  tools/bundle/pack.py. A program can only be started from a file, so each
//  one is written to a private cache folder the first time it is needed and
//  reused after that. The folder name holds a checksum of the contents, so
//  versions never mix, and a damaged copy is noticed and written again.
//
//  Pack: 'DNRPAK1'#10, 16 hex digits of the SHA-256 of the unpacked data,
//  its length, the packed length (LongWord, little endian), zlib data.
//  Unpacked data, repeated: name length (Word), name with '/', flags (Byte,
//  1 = program), size (LongWord), contents. The first entry is '.run': the
//  program and its leading arguments, one per line; '@' stands for the folder.
//
/////////////////////////////////////////////////////////////////////////}
unit dngpak;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs;

type
  TPak = (pkExif, pkMail, pkWeb, pkTmsu, pkFd);

{ Is it inside this binary? }
function  PakHas(P: TPak): Boolean;
{ Makes the program ready to start. False, with the reason in Why, when that failed. }
function  PakReady(P: TPak; out Exe: AnsiString; out Lead: TStrings_; out Why: AnsiString): Boolean;

{ Something still has to be unpacked. Only a quick look. }
function  PakCold: Boolean;
procedure PakAll;
{ Its licences, name and source included; '' when it is not here }
function  PakLicence(P: TPak): RawByteString;

const
  UnpackArg = '--unpack-tools';          { dn starts itself with this }

implementation

uses
  SysUtils, zuncompr
{$IFDEF MSWINDOWS}, Windows{$ELSE}, BaseUnix{$ENDIF};

const
  Magic: array[0..7] of AnsiChar = 'DNRPAK1'#10;
  HeadLen = 32;
  PakName: array[TPak] of AnsiString = ('exiftool', 'himalaya', 'elinks', 'tmsu', 'fd');

{$IFDEF DN_TOOLS}
{$IFDEF MSWINDOWS}
{$R ../../../build/dn_tools.res}

function PakData(P: TPak; out Len: LongWord): PByte;
var
  R: HRSRC;
begin
  Result := nil; Len := 0;
  R := FindResourceW(0, PWideChar(UnicodeString('DNPAK_' + UpperCase(PakName[P]))), PWideChar(RT_RCDATA));
  if R = 0 then Exit;
  Len := SizeofResource(0, R);
  Result := LockResource(LoadResource(0, R));
end;
{$ELSE}
{$L dn_tools.o}
var
  RawTmsu: Byte; external name 'dnr_pak_tmsu';
  RawExif: Byte; external name 'dnr_pak_exiftool';
  RawFd:   Byte; external name 'dnr_pak_fd';
  RawWeb:  Byte; external name 'dnr_pak_elinks';
  RawMail: Byte; external name 'dnr_pak_himalaya';
  EndTmsu: Byte; external name 'dnr_pak_tmsu_end';
  EndExif: Byte; external name 'dnr_pak_exiftool_end';
  EndFd:   Byte; external name 'dnr_pak_fd_end';
  EndWeb:  Byte; external name 'dnr_pak_elinks_end';
  EndMail: Byte; external name 'dnr_pak_himalaya_end';

function PakData(P: TPak; out Len: LongWord): PByte;
var
  E: PByte;
begin
  case P of
    pkTmsu: begin Result := @RawTmsu; E := @EndTmsu end;
    pkExif: begin Result := @RawExif; E := @EndExif end;
    pkWeb: begin Result := @RawWeb; E := @EndWeb end;
    pkMail: begin Result := @RawMail; E := @EndMail end;
  else
    Result := @RawFd; E := @EndFd;
  end;
  Len := E - Result;
end;
{$ENDIF}
{$ELSE}
function PakData(P: TPak; out Len: LongWord): PByte;
begin
  Result := nil; Len := 0;
end;
{$ENDIF}

function U32(P: PByte): LongWord;
begin
  Result := P[0] or (LongWord(P[1]) shl 8) or (LongWord(P[2]) shl 16) or (LongWord(P[3]) shl 24);
end;

function PakHas(P: TPak): Boolean;
var
  D: PByte;
  N: LongWord;
begin
  D := PakData(P, N);
  Result := (D <> nil) and (N > HeadLen) and CompareMem(D, @Magic, 8) and (U32(D + 28) = N - HeadLen);
end;

function PakId(P: TPak): AnsiString;
var
  N: LongWord;
begin
  SetString(Result, PAnsiChar(PakData(P, N) + 8), 16);
end;

{ ===== where it goes ==================================================== }

function CacheDir(Second: Boolean): AnsiString;
begin
  if Second then
  begin
{$IFDEF MSWINDOWS}
    Result := EnvStr('TEMP');
    if Result <> '' then Result := JoinPath(Result, 'DNR');
{$ELSE}
    Result := EnvStr('TMPDIR');
    if (Result = '') or (Result[1] <> '/') then Result := '/tmp';
    Result := JoinPath(Result, 'dnr-' + IntToStr(fpGetUid));
{$ENDIF}
    Exit;
  end;
{$IFDEF MSWINDOWS}
  Result := EnvStr('LOCALAPPDATA');
  if Result <> '' then Result := JoinPath(Result, 'DNR\tools');
{$ELSE}
  Result := EnvStr('XDG_CACHE_HOME');
  if (Result = '') or (Result[1] <> '/') then
    Result := JoinPath(HomeDir, {$IFDEF DARWIN}'Library/Caches'{$ELSE}'.cache'{$ENDIF});
  Result := JoinPath(Result, 'dnr/tools');
{$ENDIF}
end;

{ Programs are started from here, so nobody else may be able to write to it.
  In /tmp another user could have made the folder first. }
function OwnDir(const D: AnsiString): Boolean;
{$IFDEF UNIX}
var
  S: BaseUnix.Stat;
begin
  if not DirExists_(D) and not MakeDirs(D) then Exit(False);
  if (fpLStat(D, S) <> 0) or not fpS_ISDIR(S.st_mode) or (S.st_uid <> fpGetEUid) then Exit(False);
  if (S.st_mode and &077 <> 0) and (fpChmod(D, &700) <> 0) then Exit(False);
  Result := True;
end;
{$ELSE}
begin
  Result := DirExists_(D) or MakeDirs(D);
end;
{$ENDIF}

procedure Wipe(const D: AnsiString);
var
  L: TEntries;
  I: Integer;
begin
  if not ListDir(D, L) then Exit;
  for I := 0 to High(L) do
    if L[I].IsDir and not L[I].IsLink then Wipe(JoinPath(D, L[I].Name))
    else RemoveFile(JoinPath(D, L[I].Name));
  RemoveDir_(D);
end;

function Native(const Name: AnsiString): AnsiString;
begin
  Result := StringReplace(Name, '/', Sep, [rfReplaceAll]);
end;

function Cut(var S: RawByteString): AnsiString;
var
  I: Integer;
begin
  I := Pos(#10, S);
  if I = 0 then I := Length(S) + 1;
  Result := Copy(S, 1, I - 1);
  System.Delete(S, 1, I);
end;

{ '.ok' is written last and lists every file with its size }
function Whole(const D: AnsiString): Boolean;
var
  S: RawByteString;
  L: AnsiString;
  E: TEntry;
  I: Integer;
begin
  Result := False;
  if not LoadBytes(JoinPath(D, '.ok'), 1 shl 20, S) or (S = '') then Exit;
  while S <> '' do
  begin
    L := Cut(S);
    I := Pos(' ', L);
    if not dngfs.Stat(JoinPath(D, Native(Copy(L, I + 1, MaxInt))), E, False) or E.IsDir or E.IsLink or
       (IntToStr(E.Size) <> Copy(L, 1, I - 1)) then Exit;
  end;
  Result := True;
end;

type
  PBytes_ = ^TBytes_;
  TBytes_ = array[0..MaxInt - 1] of Byte;

function WriteOut(P: TPak; const D: AnsiString; out Why: AnsiString): Boolean;
var
  Src, Raw, Q, Stop: PByte;
  Len, RawLen, N, Size: LongWord;
  ZLen: Cardinal;
  Name, Ok: AnsiString;
  F: TFile_;
  Flags: Byte;
{$IFDEF UNIX}
  Mode: TMode;
{$ENDIF}
begin
  Result := False;
  Src := PakData(P, Len);
  RawLen := U32(Src + 24);
  GetMem(Raw, RawLen);
  try
    ZLen := RawLen;
    if (uncompress(Raw, ZLen, Slice(PBytes_(Src + HeadLen)^, Len - HeadLen), Len - HeadLen) <> 0) or (ZLen <> RawLen) then
    begin Why := 'this copy of dn is damaged'; Exit end;
    Q := Raw; Stop := Raw + RawLen; Ok := '';
    while Q < Stop do
    begin
      N := Q[0] or (LongWord(Q[1]) shl 8);
      SetString(Name, PAnsiChar(Q + 2), N);
      Inc(Q, 2 + N);
      Flags := Q^; Size := U32(Q + 1);
      Inc(Q, 5);
      if Pos('/', Name) > 0 then
        if not MakeDirs(ParentOf(JoinPath(D, Native(Name)))) then begin Why := LastErr; Exit end;
      F := OpenNew(JoinPath(D, Native(Name)));
      if F = NoFile then begin Why := LastErr; Exit end;
      Result := (Size = 0) or WriteF(F, Q, Size);
      if not Result then Why := LastErr;
{$IFDEF UNIX}
      if Flags and 1 <> 0 then Mode := &700 else Mode := &600;
      if (fpChmod(JoinPath(D, Native(Name)), Mode) <> 0) and Result then begin Why := SysErrorMessage(fpGetErrno); Result := False end;
{$ELSE}
      if Flags = 0 then ;
{$ENDIF}
      if not CloseF(F) and Result then begin Why := LastErr; Result := False end;
      if not Result then Exit;
      Result := False;
      Ok := Ok + IntToStr(Size) + ' ' + Name + #10;
      Inc(Q, Size);
    end;
    Result := SaveBytes(JoinPath(D, '.ok'), Ok);
    if not Result then Why := LastErr;
  finally
    FreeMem(Raw);
  end;
end;

{ Other versions that were unpacked over a month ago }
procedure DropOld(P: TPak; const Base, Keep: AnsiString);
var
  L: TEntries;
  E: TEntry;
  I: Integer;
  X: AnsiString;
begin
  if not ListDir(Base, L) then Exit;
  X := PakName[P] + '-';
  for I := 0 to High(L) do
    if L[I].IsDir and not L[I].IsLink and (Copy(L[I].Name, 1, Length(X)) = X) and (L[I].Name <> Keep) and
       dngfs.Stat(JoinPath(Base, L[I].Name), E, False) and (E.Time > 0) and (Now - E.Time > 30) then
      Wipe(JoinPath(Base, L[I].Name));
end;

{ Makes room where a damaged copy is. Another dn may do the same at this moment, and have put a whole one
  there since it was looked at, which must not be deleted: so it is moved first, and looked at again. }
procedure SetAside(const Dir, Old: AnsiString);
begin
  if not DirExists_(Dir) or Whole(Dir) or not Rename_(Dir, Old, False) then Exit;
  if not (Whole(Old) and Rename_(Old, Dir, False)) then Wipe(Old);
end;

function Unpack(P: TPak; const Base: AnsiString; out Dir, Why: AnsiString): Boolean;
var
  Name, T: AnsiString;
  Tries: Integer;
begin
  Name := PakName[P] + '-' + PakId(P);
  Dir := JoinPath(Base, Name);
  Why := '';
  Result := False;
  if Base = '' then begin Why := 'there is no folder for temporary files'; Exit end;
  if not OwnDir(Base) then begin Why := Base + ' cannot be used'; Exit end;
  if Whole(Dir) then Exit(True);
  T := Dir + '.' + IntToStr(GetProcessID);
  Wipe(T);
  if not MakeDir(T) then begin Why := LastErr; Exit end;
  if not WriteOut(P, T, Why) then begin Wipe(T); Exit end;
  SetAside(Dir, T + '.old');
  Tries := 0;
  while not Rename_(T, Dir, False) do
  begin
    Why := LastErr;
    Inc(Tries);
    { another dn may have finished first; or, on Windows, a virus scanner still
      reads what was just written, and the folder cannot be renamed meanwhile }
    if Whole(Dir) then begin Wipe(T); Break end;
    if Tries > 15 then begin Wipe(T); Exit end;
    Sleep(200);
    SetAside(Dir, T + '.old');
  end;
  Why := '';
  DropOld(P, Base, Name);
  Result := True;
end;

function PakReady(P: TPak; out Exe: AnsiString; out Lead: TStrings_; out Why: AnsiString): Boolean;
var
  D, First, L: AnsiString;
  S: RawByteString;
  Second: Boolean;
begin
  Exe := ''; Lead := nil; First := '';
  Result := False;
  if not PakHas(P) then begin Why := 'it is not part of this build'; Exit end;
  for Second := False to True do
  begin
    if Unpack(P, CacheDir(Second), D, Why) and LoadBytes(JoinPath(D, '.run'), 65536, S) then
    begin
      Exe := Cut(S);
      if (Exe <> '') and (Exe[1] = '@') then Exe := JoinPath(D, Native(Copy(Exe, 2, MaxInt)));
      Lead := nil;
      while S <> '' do
      begin
        L := Cut(S);
        if (L <> '') and (L[1] = '@') then L := JoinPath(D, Native(Copy(L, 2, MaxInt)));
        SetLength(Lead, Length(Lead) + 1);
        Lead[High(Lead)] := L;
      end;
{$IFDEF UNIX}
      { a home folder can be mounted so that nothing in it may run }
      if fpAccess(Exe, X_OK) <> 0 then
      begin
        Why := D + ' does not allow programs to run';
        if First = '' then First := Why;
        Continue;
      end;
{$ENDIF}
      Exit(True);
    end;
    if First = '' then First := Why;
  end;
  Why := First;
  Exe := ''; Lead := nil;
end;

function PakCold: Boolean;
var
  P: TPak;
begin
  Result := False;
  for P := Low(TPak) to High(TPak) do
    if PakHas(P) and not Exists(JoinPath(JoinPath(CacheDir(False), PakName[P] + '-' + PakId(P)), '.ok')) then
      Exit(True);
end;

procedure PakAll;
var
  P: TPak;
  E, W: AnsiString;
  L: TStrings_;
begin
  { the small ones first }
  for P := High(TPak) downto Low(TPak) do PakReady(P, E, L, W);
end;

function PakLicence(P: TPak): RawByteString;
var
  E, W, D: AnsiString;
  L: TStrings_;
begin
  Result := '';
  if not PakReady(P, E, L, W) then Exit;
  D := JoinPath(ParentOf(E), 'LICENSES.txt');
  if LoadBytes(D, 1 shl 20, Result) then Result := LineEnding + StringOfChar('=', 78) + LineEnding + Result;
end;

end.
