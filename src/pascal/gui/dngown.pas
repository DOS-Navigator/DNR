{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the user's own commands
//
//  Each is a file in the folder `commands` beside the settings, written in
//  Lua. Its first lines say what it is called:
//
//    -- name: Number the lines
//    -- about: Puts a number before each line
//    -- key: ctrl+alt+n
//    -- for: text
//
//  What does not depend on how it is drawn is here: the window (dngowns.inc)
//  and the terminal (OWNVIEW.PAS) use it. The tool `script` runs them, see
//  tools/bundle/office/src/script.rs.
//
/////////////////////////////////////////////////////////////////////////}
unit dngown;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngwin, dngtool, dngspot;

type
  TOwnCmd = record
    Path, Name, About: AnsiString;
    Suits: AnsiString;                   { ' text jpg folder ', or '' for everything }
    K: Word; M: Byte;                    { its key, or 0 }
  end;
  TOwnCmds = array of TOwnCmd;

  { What is on the screen }
  TOwnHere = record
    Folder, Other, Current: AnsiString;
    Files: TStrings_;
    { the editor }
    InText: Boolean;
    Edited, Text, Part: AnsiString;
  end;

  { odText: the text, or what is chosen in it, becomes A. odPut: A goes to the cursor }
  TOwnDo = (odSay, odShow, odOpen, odGo, odText, odPut);
  TOwnStep = record What: TOwnDo; A, B: AnsiString; Line: Integer end;

  { One of them at work }
  TOwn = class(TTalk)
    Cmd: TOwnCmd;
    Here: TOwnHere;
    Began: QWord;
    Ended: Boolean;
    Error: AnsiString;                   { '' when it went well, or was stopped }
    ErrLine: Integer;                    { where in the file, from 1, or 0 }
    Steps: array of TOwnStep;            { what is to be done now }
    constructor Create(const C: TOwnCmd; const H: TOwnHere);
    { True: there is something new. A question for the user is in Kind; Reply answers it }
    function  Tick: Boolean;
    function  Asks(out Kind, Title: AnsiString; out More: TStrings_): Boolean;
    procedure Reply(Yes: Boolean; const S: AnsiString = '');
    function  Said: AnsiString;          { what it says about how far it is }
  end;

function  OwnHere: Boolean;
function  OwnDir: AnsiString;
{ All of them, by name. What has changed in the folder is seen after a moment }
function  OwnList: TOwnCmds;
{ Those that make sense here }
function  OwnFor(const H: TOwnHere): TOwnCmds;
{ The one with this key that makes sense here }
function  OwnWith(K: Word; M: Byte; const H: TOwnHere; out C: TOwnCmd): Boolean;
{ Whether any has this key: asked before H is made, which may be a long text }
function  OwnKey(K: Word; M: Byte): Boolean;
{ A new one with an example in it. Why: '' or what is wrong }
function  OwnNew(const Name: AnsiString; InText: Boolean; out Path, Why: AnsiString): Boolean;
{ The file under OwnDir changed just now }
procedure OwnForget;

implementation

uses SysUtils, Math, dngcmd, dngtext;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function OwnHere: Boolean;
begin
  Result := ToolPath(tlScript) <> '';
end;

function OwnDir: AnsiString;
begin
  Result := GetEnvironmentVariable('DNR_COMMANDS');
  if Result = '' then Result := JoinPath(ConfigDir, 'commands');
end;

var
  All: TOwnCmds;
  Seen: AnsiString = #0;                 { the files as they were when All was made }
  SeenAt: QWord = 0;

procedure OwnForget;
begin
  SeenAt := 0;
end;

{ A key that types a letter, or that everybody expects to do something else, is not taken }
function MayBeKey(K: Word; M: Byte): Boolean;
begin
  Result := (K <> 0) and ((M and (kmCtrl or kmAlt) <> 0) or (K >= kkF1) and (K <= kkF12)) and (K <> kkEsc) and (K <> kkTab);
end;

function Head(const E: TEntry; const Path: AnsiString): TOwnCmd;
var
  Raw: RawByteString;
  L, W, V: AnsiString;
  I, P: Integer;
begin
  Result := Default(TOwnCmd);
  Result.Path := Path;
  Result.Name := Copy(E.Name, 1, Length(E.Name) - 4);
  if not LoadBytes(Path, 1024 * 1024, Raw) then Exit;
  if Copy(Raw, 1, 3) = #$EF#$BB#$BF then System.Delete(Raw, 1, 3);
  for I := 1 to 30 do
  begin
    P := Pos(#10, Raw);
    if P = 0 then P := Length(Raw) + 1;
    L := Trim(Copy(Raw, 1, P - 1));
    System.Delete(Raw, 1, P);
    if Copy(L, 1, 2) = '--' then
    begin
      P := Pos(':', L);
      if P = 0 then Continue;
      W := LowerCase(Trim(Copy(L, 3, P - 3))); V := Trim(Copy(L, P + 1, MaxInt));
      if V <> '' then
        case W of
          'name': Result.Name := V;
          'about': Result.About := V;
          'key':
            begin
              Result.K := ParseKey(StringReplace(V, ' ', '', [rfReplaceAll]), Result.M);
              if not MayBeKey(Result.K, Result.M) then Result.K := 0;
            end;
          'for': Result.Suits := ' ' + LowerCase(StringReplace(StringReplace(StringReplace(V, ',', ' ', [rfReplaceAll]), '*.', '', [rfReplaceAll]), ' .', ' ', [rfReplaceAll])) + ' ';
        end;
    end
    else if (L <> '') or (Raw = '') then Break;
  end;
end;

function OwnList: TOwnCmds;
var
  L: TEntries;
  S: AnsiString;
  I, J: Integer;
  X: TOwnCmd;
begin
  if (SeenAt > 0) and (NowMs - SeenAt < 1500) then Exit(All);
  SeenAt := NowMs;
  if not DirExists_(OwnDir) or not ListDir(OwnDir, L) then L := nil;
  S := OwnDir;
  for I := 0 to High(L) do
    if not L[I].IsDir and (ExtOf(L[I].Name) = 'lua') then S := S + #0 + L[I].Name + #1 + IntToStr(L[I].Size) + #1 + FloatToStr(L[I].Time);
  if S = Seen then Exit(All);
  Seen := S;
  All := nil;
  for I := 0 to High(L) do
    if not L[I].IsDir and (ExtOf(L[I].Name) = 'lua') then
    begin
      SetLength(All, Length(All) + 1);
      All[High(All)] := Head(L[I], JoinPath(OwnDir, L[I].Name));
    end;
  for I := 1 to High(All) do
  begin
    X := All[I]; J := I - 1;
    while (J >= 0) and (CompareStr(LowerU(All[J].Name), LowerU(X.Name)) > 0) do begin All[J + 1] := All[J]; Dec(J) end;
    All[J + 1] := X;
  end;
  Result := All;
end;

function Fits(const C: TOwnCmd; const H: TOwnHere): Boolean;
var
  I: Integer;

  function Has(const W: AnsiString): Boolean;
  begin
    Has := (W <> '') and (Pos(' ' + W + ' ', C.Suits) > 0);
  end;

begin
  if Trim(C.Suits) = '' then Exit(True);
  if H.InText then Exit(Has('text') or Has(ExtOf(NameOf(H.Edited))));
  if Has('folder') then Exit(True);
  if Has('files') then Exit(H.Files <> nil);
  for I := 0 to High(H.Files) do if Has(ExtOf(NameOf(H.Files[I]))) then Exit(True);
  Result := False;
end;

function OwnFor(const H: TOwnHere): TOwnCmds;
var
  A: TOwnCmds;
  I, N: Integer;
begin
  A := OwnList;
  Result := nil; N := 0;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do if Fits(A[I], H) then begin Result[N] := A[I]; Inc(N) end;
  SetLength(Result, N);
end;

function OwnKey(K: Word; M: Byte): Boolean;
var
  I: Integer;
begin
  Result := False;
  if not MayBeKey(K, M) or not OwnHere then Exit;
  OwnList;
  for I := 0 to High(All) do if (All[I].K = K) and (All[I].M = M) then Exit(True);
end;

function OwnWith(K: Word; M: Byte; const H: TOwnHere; out C: TOwnCmd): Boolean;
var
  A: TOwnCmds;
  I: Integer;
begin
  A := OwnFor(H);
  for I := 0 to High(A) do if (A[I].K = K) and (A[I].M = M) then begin C := A[I]; Exit(True) end;
  C := Default(TOwnCmd);
  Result := False;
end;

function OwnNew(const Name: AnsiString; InText: Boolean; out Path, Why: AnsiString): Boolean;
var
  F, S: AnsiString;
  I: Integer;
begin
  Result := False; Why := ''; Path := '';
  F := LowerU(Trim(Name));
  for I := 1 to Length(F) do if F[I] in [#0..#32, '/', '\', ':', '*', '?', '"', '<', '>', '|', '.'] then F[I] := '-';
  while (F <> '') and (F[Length(F)] = '-') do SetLength(F, Length(F) - 1);
  if F = '' then begin Why := T('Type a name first', 'Сначала введите имя'); Exit end;
  Path := JoinPath(OwnDir, F + '.lua');
  if Exists(Path) then begin Why := T('There is one with this name already', 'Команда с таким именем уже есть'); Exit end;
  if not DirExists_(OwnDir) and not ForceDirectories(OwnDir) then begin Why := T('Cannot make the folder ', 'Не удалось создать папку ') + OwnDir; Exit end;
  S := '-- name: ' + Trim(Name) + #10 +
       T('-- about: What it does, in a few words', '-- about: Что она делает, в нескольких словах') + #10;
  if InText then S := S + '-- for: text'#10 else S := S + '-- for: files'#10;
  S := S + T('-- key: (such as ctrl+alt+n)', '-- key: (например ctrl+alt+n)') + #10#10;
  if InText then
    S := S + T('-- dn.text is the whole text, dn.chosen the part that is marked, or nil', '-- dn.text - весь текст, dn.chosen - выделенная часть или nil') + #10 +
         'local text = dn.chosen or dn.text'#10 +
         'local lines = select(2, text:gsub("\n", "\n")) + 1'#10 +
         'dn.say(lines .. " lines, " .. #text .. " bytes")'#10#10 +
         T('-- dn.replace(text) puts another text in its place, dn.insert(text) adds one at the cursor', '-- dn.replace(text) заменяет его, dn.insert(text) вставляет текст у курсора') + #10
  else
    S := S + T('-- dn.files are the marked files, dn.folder and dn.other the folders of the panels', '-- dn.files - отмеченные файлы, dn.folder и dn.other - папки панелей') + #10 +
         'local size = 0'#10 +
         'for _, file in ipairs(dn.files) do'#10 +
         '  size = size + dn.info(file).size'#10 +
         'end'#10 +
         'dn.say(#dn.files .. " files, " .. size .. " bytes")'#10;
  S := S + #10 + T('-- F1 in the list of commands shows all that a command can do', '-- F1 в списке команд показывает всё, что может команда') + #10;
  if not SaveBytes(Path, S) then begin Why := LastErr; Exit end;
  OwnForget;
  Result := True;
end;

{ ---- one at work ---- }

constructor TOwn.Create(const C: TOwnCmd; const H: TOwnHere);
var
  W: TStrings_;
  I: Integer;
begin
  Cmd := C; Here := H; Began := NowMs;
  W := nil;
  Open(tlScript, W);
  SetLength(W, 8 + Length(H.Files));
  W[0] := 'run'; W[1] := C.Path; W[2] := H.Folder; W[3] := H.Other; W[4] := H.Current;
  if H.InText then begin W[5] := H.Edited; W[6] := H.Text; W[7] := H.Part; if H.Edited = '' then W[5] := T('Untitled', 'Без имени') end;
  for I := 0 to High(H.Files) do W[8 + I] := H.Files[I];
  Send(W);
end;

function TOwn.Asks(out Kind, Title: AnsiString; out More: TStrings_): Boolean;
var
  X: AnsiString;
  I: Integer;
begin
  Kind := AskKind; Title := ''; More := nil;
  Result := not Ended and (AskKind <> '');
  if not Result then Exit;
  if AskKind = 'yes' then begin Title := AskText; Exit end;
  X := AskText + #10;
  I := Pos(#10, X);
  Title := Copy(X, 1, I - 1); System.Delete(X, 1, I);
  while X <> '' do begin I := Pos(#10, X); Add_(More, Copy(X, 1, I - 1)); System.Delete(X, 1, I) end;
end;

procedure TOwn.Reply(Yes: Boolean; const S: AnsiString);
begin
  if Yes then Tell('+' + S) else Tell('-' + S);
end;

function TOwn.Said: AnsiString;
begin
  Result := Current;
  if BytesTotal > 0 then Result := Result + ' ' + IntToStr(100 * BytesDone div BytesTotal) + '%';
end;

function TOwn.Tick: Boolean;
var
  From, I, J: Integer;
  W: TStrings_;
  Was: AnsiString;
begin
  Result := False;
  if Ended then Exit;
  Was := Said + #0 + AskKind;
  Poll;
  if AskKind = 'trash' then
  begin
    { the same trash that dn uses, and the same way back }
    if Trash(AskText) then Reply(True) else Reply(False, LastErr);
  end;
  Result := Busy and (Was <> Said + #0 + AskKind);
  if Busy then Exit;
  Ended := True; Result := True;
  if not Good then
  begin
    if Code = 'stopped' then Exit;
    Error := Why;
    if Code = 'tool' then begin if Error = '' then Error := ToolMissing(tlScript) end
    else if Error = '' then Error := Code;
    { "name.lua:12: what is wrong" }
    I := Pos(NameOf(Cmd.Path) + ':', Error);
    if I = 1 then
    begin
      I := Length(NameOf(Cmd.Path)) + 2; J := I;
      while (J <= Length(Error)) and (Error[J] in ['0'..'9']) do Inc(J);
      ErrLine := StrToIntDef(Copy(Error, I, J - I), 0);
      if ErrLine > 0 then Error := T('Line ', 'Строка ') + IntToStr(ErrLine) + ': ' + Trim(Copy(Error, J + 1, MaxInt));
    end;
    Exit;
  end;
  From := 1;
  while TakeRow(Body, From, W) do
  begin
    SetLength(W, Max(Length(W), 3));
    SetLength(Steps, Length(Steps) + 1);
    with Steps[High(Steps)] do
    begin
      A := W[1]; B := W[2]; Line := 0;
      case W[0] of
        'say': What := odSay;
        'show': begin What := odShow; if A + '.lua' = NameOf(Cmd.Path) then A := Cmd.Name end;
        'open': begin What := odOpen; Line := StrToIntDef(B, 0) end;
        'go': What := odGo;
        'text': What := odText;
      else What := odPut;
      end;
    end;
  end;
end;

end.
