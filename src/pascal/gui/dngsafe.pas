{ Copies of text that is not saved yet, for the day the power fails or a terminal is closed.

  Every text being changed has two files in SafeDir: NAME.text, exactly what saving would write, and NAME.info,
  which says where it belongs. The program holds the second one locked, so another dn that runs at the same time
  does not take the copy for a lost one. Saving or closing the text removes both.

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
  {$IFDEF UNIX} BaseUnix, {$ENDIF} SysUtils;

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
  First: Boolean;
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
  { where it belongs comes first: dn can end between the two, and a text alone is offered to nobody }
  First := Hold = NoFile;
  if First or (Path <> WasPath) then
  begin
    if not First then FileClose(Hold);
    Hold := Lock_(Name + '.info', True);
    if Hold = NoFile then begin RemoveFile(Name + '.text'); Exit end;
    S := 'dn unsaved text 1' + #10 + What + #10 + Path + #10;
    FileWrite(Hold, S[1], Length(S));
    WasPath := Path;
  end;
  if not SaveBytes(Name + '.text', Text) then
  begin
    { an older copy stays }
    if First then begin FileClose(Hold); Hold := NoFile; RemoveFile(Name + '.info') end;
    Exit;
  end;
  Was := Text;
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

begin
  Result := nil;
  if (SafeDir = '') or not DirExists_(SafeDir) or not ListDir(SafeDir, L) then Exit;
  for I := 0 to High(L) do
  begin
    if ExtOf(L[I].Name) <> 'info' then Continue;
    X := Default(TLost);
    X.Name := JoinPath(SafeDir, Copy(L[I].Name, 1, Length(L[I].Name) - 5));
    H := Lock_(X.Name + '.info', False);
    if H = NoFile then Continue;                   { another dn is at it }
    SetLength(S, 8192);
    K := FileRead(H, S[1], Length(S));
    if K < 0 then K := 0;
    SetLength(S, K);
    FileClose(H);
    { empty when dn ended while it wrote this: a text all the same, only nobody knows whose }
    if S = '' then X.What := 'text'
    else begin
      if Line <> 'dn unsaved text 1' then Continue;
      X.What := Line;
      X.Path := Line;
    end;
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
