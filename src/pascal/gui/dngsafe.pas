{ Copies of text that is not saved yet, for the day the power fails or a terminal is closed.

  Every text being changed has two files in SafeDir: NAME.text, exactly what saving would write, and NAME.info,
  which says where it belongs. The program holds the second one locked, so another dn that runs at the same time
  does not take the copy for a lost one. Saving or closing the text removes both.

  On Unix a program that dn was just starting when it ended can hold that lock a while longer, or for good when it
  hangs. So a locked copy is a lost one too when the dn that made it, on this computer, does not run any more.

  Used by both interfaces. No unit of the terminal interface or the window is needed here. }
unit dngsafe;
{$MODE OBJFPC}{$H+}
{$modeswitch exceptions}

interface

uses dngfs;

type
  TSafe = class
  private
    Name: AnsiString;              { the two files, without what comes after the dot }
    Hold: THandle;
    Was: RawByteString;            { what the copy holds }
    WasPath: AnsiString;
    At: QWord;                     { when it was last looked at, and what that took }
    Cost: QWord;
  public
    constructor Create;
    { Leaves the copy where it is }
    destructor Destroy; override;
    { How many milliseconds until the next look }
    function  Rest: Integer;
    { What: 'text' or 'letter'. Path: the file it will be saved to }
    procedure Keep(const What, Path: AnsiString; const Text: RawByteString);
    { It is saved, or not wanted }
    procedure Drop;
    { There is a copy }
    function  Kept: Boolean;
  end;

  TLost = record
    What, Path: AnsiString;
    Name: AnsiString;              { as in TSafe }
    Time: TDateTime;               { of the copy }
    Newer: Boolean;                { the file itself was changed after that }
  end;
  TLosts = array of TLost;

var
  SafeDir: AnsiString = '';        { nothing is kept while it is '' }
  SafeEvery: Integer = 4000;       { milliseconds; DNR_SAFE says another number for tests }

{ What an earlier dn left behind, the oldest first }
function  LostTexts: TLosts;
function  LostText(const L: TLost; out Text: RawByteString): Boolean;
{ The file with the text }
function  LostFile(const L: TLost): AnsiString;
procedure ForgetLost(const L: TLost; ToTrash: Boolean);
{ "report.txt, 28 Dec 15:04" and, when it is so, that the file is newer }
function  LostSays(const L: TLost): AnsiString;

implementation

uses
  {$IFDEF UNIX} BaseUnix, Unix, {$ENDIF} SysUtils;

const
  Largest = 64 * 1024 * 1024;
  NoFile = THandle(-1);

var
  Made: Integer = 0;

function Lock_(const P: AnsiString; New_: Boolean): THandle;
begin
{$IFDEF UNIX}
  if New_ then Result := FileCreate(P, fmShareExclusive, &600)
  else Result := FileOpen(P, fmOpenReadWrite or fmShareExclusive);
  { a shell that dn started would hold the lock after dn is gone }
  if Result <> NoFile then FpFcntl(Result, F_SETFD, 1 { FD_CLOEXEC });
{$ELSE}
  if New_ then Result := FileCreate(UTF8Decode(P), fmShareExclusive, 0)
  else Result := FileOpen(UTF8Decode(P), fmOpenReadWrite or fmShareExclusive);
{$ENDIF}
end;

{ The computer, for the last line of NAME.info }
function Computer: AnsiString;
begin
{$IFDEF UNIX}
  Result := GetHostName;
{$ELSE}
  Result := '';
{$ENDIF}
end;

constructor TSafe.Create;
begin
  Hold := NoFile;
  At := NowMs;
end;

destructor TSafe.Destroy;
begin
  if Hold <> NoFile then FileClose(Hold);
  inherited;
end;

function TSafe.Rest: Integer;
var
  N, W: QWord;
begin
  { a large text is copied less often }
  W := SafeEvery + 40 * Cost;
  N := NowMs - At;
  if N >= W then Result := 0 else Result := W - N;
end;

procedure TSafe.Keep(const What, Path: AnsiString; const Text: RawByteString);
var
  T0: QWord;
  S: RawByteString;
begin
  T0 := NowMs;
  At := T0;
  if (SafeDir = '') or (Length(Text) > Largest) then Exit;
  if (Hold <> NoFile) and (Path = WasPath) and (Text = Was) then Exit;
  if Hold = NoFile then
  begin
    if not MakeDirs(SafeDir) then Exit;
{$IFDEF UNIX}
    FpChmod(SafeDir, &700);
{$ENDIF}
    Inc(Made);
    Name := JoinPath(SafeDir, FormatDateTime('yyyymmdd-hhnnss', Now) + '-' + IntToStr(GetProcessID) + '-' + IntToStr(Made));
  end;
  { the text comes first: information without a text would promise too much }
  if not SaveBytes(Name + '.text', Text) then Exit;
  if (Hold = NoFile) or (Path <> WasPath) then
  begin
    if Hold <> NoFile then FileClose(Hold);
    Hold := Lock_(Name + '.info', True);
    if Hold = NoFile then begin RemoveFile(Name + '.text'); Exit end;
    S := 'dn unsaved text 1' + #10 + What + #10 + Path + #10 + Computer + #10;
    FileWrite(Hold, S[1], Length(S));
  end;
  Was := Text;
  WasPath := Path;
  At := NowMs;
  Cost := At - T0;
end;

procedure TSafe.Drop;
begin
  Was := '';
  At := NowMs;
  if Hold = NoFile then Exit;
  FileClose(Hold);
  Hold := NoFile;
  RemoveFile(Name + '.info');
  RemoveFile(Name + '.text');
  { goes only when it is empty }
  RemoveDir_(SafeDir);
end;

function TSafe.Kept: Boolean;
begin
  Result := Hold <> NoFile;
end;

function LostTexts: TLosts;
var
  L: TEntries;
  I, J, K: Integer;
  H: THandle;
  S: RawByteString;
  E, F: TEntry;
  X: TLost;

  function Line: AnsiString;
  var
    P: Integer;
  begin
    P := Pos(#10, S);
    if P = 0 then P := Length(S) + 1;
    Result := Copy(S, 1, P - 1);
    Delete(S, 1, P);
  end;

{$IFDEF UNIX}
  { The copy is locked, but the dn that made it has ended. Its number is the third part of the name }
  function Orphan: Boolean;
  var
    N: AnsiString;
    P: Integer;
  begin
    Result := False;
    if not LoadBytes(X.Name + '.info', 8192, S) then Exit;
    Line; Line; Line;
    N := Line;
    if (N = '') or (N <> Computer) then Exit;
    N := NameOf(X.Name);
    for P := 1 to 2 do Delete(N, 1, Pos('-', N));
    P := StrToIntDef(Copy(N, 1, Pos('-', N) - 1), 0);
    Result := (P > 1) and (fpKill(P, 0) <> 0) and (fpGetErrno = ESysESRCH);
  end;
{$ENDIF}

begin
  Result := nil;
  if (SafeDir = '') or not DirExists_(SafeDir) or not ListDir(SafeDir, L) then Exit;
  for I := 0 to High(L) do
  begin
    if ExtOf(L[I].Name) <> 'info' then Continue;
    X := Default(TLost);
    X.Name := JoinPath(SafeDir, Copy(L[I].Name, 1, Length(L[I].Name) - 5));
    H := Lock_(X.Name + '.info', False);
    if H = NoFile then
    begin
      { another dn is at it }
      {$IFDEF UNIX} if not Orphan or not LoadBytes(X.Name + '.info', 8192, S) then {$ENDIF} Continue;
    end
    else begin
      SetLength(S, 8192);
      K := FileRead(H, S[1], Length(S));
      if K < 0 then K := 0;
      SetLength(S, K);
      FileClose(H);
    end;
    if Line <> 'dn unsaved text 1' then Continue;
    X.What := Line;
    X.Path := Line;
    if not dngfs.Stat(X.Name + '.text', E, True) then begin RemoveFile(X.Name + '.info'); Continue end;
    X.Time := E.Time;
    X.Newer := (X.Path <> '') and dngfs.Stat(X.Path, F, True) and (F.Time > E.Time);
    J := Length(Result);
    SetLength(Result, J + 1);
    while (J > 0) and (Result[J - 1].Time > X.Time) do Dec(J);
    for K := High(Result) downto J + 1 do Result[K] := Result[K - 1];
    Result[J] := X;
  end;
end;

function LostFile(const L: TLost): AnsiString;
begin
  Result := L.Name + '.text';
end;

function LostText(const L: TLost; out Text: RawByteString): Boolean;
begin
  Result := LoadBytes(LostFile(L), Largest, Text);
end;

procedure ForgetLost(const L: TLost; ToTrash: Boolean);
begin
  if not ToTrash or not Trash(LostFile(L)) then
    if ToTrash or not RemoveFile(LostFile(L)) then Exit;
  RemoveFile(L.Name + '.info');
  RemoveDir_(SafeDir);
end;

function LostSays(const L: TLost): AnsiString;
begin
  if L.What = 'letter' then Result := 'A letter'
  else if L.Path = '' then Result := 'A new text'
  else Result := NameOf(L.Path);
  Result := Result + ', ' + FormatDateTime('d mmm hh:nn', L.Time);
  if L.Newer then Result := Result + '. The file was changed after that';
end;

initialization
  SafeEvery := StrToIntDef(EnvStr('DNR_SAFE'), SafeEvery);
end.
