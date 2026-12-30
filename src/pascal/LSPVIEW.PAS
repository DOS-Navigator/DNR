{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - language servers in the terminal's editor
//
//  Words are completed, what is wrong has a red ground, and one goes from a
//  name to where it is defined. What the servers say is in dnglsp.pas, which
//  the window uses in the same way (dnglsps.inc) and with the same keys.
//
//  The words that fit are painted by the editor itself, over its lines: a view
//  of their own would take the keys from it, and be saved with the desktop.
//
//  The editor has short strings, in UTF-8 or in the code page of an old file.
//  The servers get UTF-8, and count letters.
//
/////////////////////////////////////////////////////////////////////////}
unit LspView;
{$MODE OBJFPC}{$H+}

interface

uses
  { the views come last: both worlds have a TEvent and a TRect }
  dngwin, Objects, Drivers;

{ For MICROED.PAS. E is a PFileEditor. It has another text now, or another name }
procedure LspText(E: Pointer);
procedure LspGone(E: Pointer);
procedure LspSaved(E: Pointer);
{ True: the key was for the words that are shown }
function  LspKey(E: Pointer; var Event: TEvent): Boolean;
{ A letter was typed that begins with C }
procedure LspTyped(E: Pointer; C: Char);
function  LspClick(E: Pointer; Where: TPoint): Boolean;
procedure LspCommand(E: Pointer; Command: Word);
{ Marks what is wrong in row Row of the view, which shows this line, and puts the words over it }
procedure LspRow(E: Pointer; var B; Row: Integer; Line: LongInt);
{ What is said below the text: how many cells it takes, and drawing it }
function  LspWide(E: Pointer; Max_: Integer): Integer;
procedure LspNote(E: Pointer; var B; X, W: Integer; C: Byte);
{ Whenever dn has nothing to do }
procedure LspIdle;
function  LspDue: Boolean;

{ For OWNVIEW.PAS, inside U8On. Path: '' when it has no name yet; Part: what is marked in it }
procedure EdText(E: Pointer; out Path, Text, Part: AnsiString);
{ S takes the place of what is marked, or of the whole text, or goes to the cursor. One Undo takes it back }
procedure EdPut(E: Pointer; const S: AnsiString; Whole: Boolean);
{ This file at this line, from 1, in an editor }
procedure EdGo(const Path: AnsiString; Line: Integer);
{ Below its text, until the next key }
procedure EdSay(E: Pointer; const S: AnsiString);

implementation

uses
  SysUtils, Math, dngfs, dngtool, dngspot, dnglsp, Advance, DnHelp, Views, Dialogs, DnApp, DnMessages, Commands,
  DnPlat, SBlocks, TagMeta, MailView, DiffView, CodeView, MicroEd;

const
  hsLspName = 163;

type
  TEd = class
    E: PFileEditor;
    Path: AnsiString;                    { UTF-8; '' when no server is asked }
    File_: AnsiString;                   { the same for every text that has a name }
    Since: QWord;
    L: TStrings_;                        { the lines as they were seen last, as the editor has them }
    Count, Rev: Integer;
    Drawn: Boolean;                      { something may have changed since then }
    Bad: TLspWrongs;
    BadRev: Integer;
    procedure Look;
    function  Utf(const S: AnsiString): AnsiString;
    function  Page(const S: AnsiString): AnsiString;
    function  Line_(Y: Integer): AnsiString;
    function  Letter(Y, Bytes: Integer): Integer;
    function  Byte_(Y, Letters: Integer): Integer;
    function  Text_: AnsiString;
    function  State: TLspText;
    function  Name_(out A, B: Integer): AnsiString;
    procedure Settled;
    procedure Go(Y, X: Integer);
    { ToY, ToX: where the cursor is to be then, if not where it was in the text }
    procedure Put(const X: TLspEdits; ToY: Integer = -1; ToX: Integer = 0);
    procedure Again;
  end;

  TPop = (poNone, poWords, poAbout);

var
  All: array of TEd;
  Last: QWord = 0;
  Inside: Boolean = False;
  Note: AnsiString = '';                 { said until the next key, but long enough to be read }
  NoteAt: QWord = 0;
  NoteOut: Boolean = False;              { that key has been pressed }
  NoteBad: Boolean = False;
  Soon: QWord = 0;                       { when to complete the word }
  Hard: Boolean = False;                 { the user has asked for it, or moved in it }
  After: TLspAct;
  Back: TLspSpots;
  Going: Boolean = False;                { a file is being opened, to go there in it }
  GoingTo: TLspSpot;
  GoingAt: QWord;
  Pop: TPop = poNone;
  PopEd: TEd;
  PopY, PopX, PopSel, PopTop: Integer;   { the line, the letter where the word begins; the chosen row, the first one }
  PopR: record X, Y, W, H: Integer end;  { where it is in the view }
  About_: TStrings_;

function EdOf(E: Pointer): TEd;
var
  I: Integer;
begin
  for I := 0 to High(All) do if All[I].E = E then Exit(All[I]);
  Result := nil;
end;

function EdOn(const F: AnsiString): TEd;
var
  I: Integer;
begin
  for I := 0 to High(All) do if (All[I].File_ <> '') and SameName(All[I].File_, F) then Exit(All[I]);
  Result := nil;
end;

function EdWith(const Path: AnsiString): TEd;
var
  I: Integer;
begin
  for I := 0 to High(All) do if (All[I].Path <> '') and SameName(All[I].Path, Path) then Exit(All[I]);
  Result := nil;
end;

function Front: TEd;
var
  I: Integer;
begin
  for I := 0 to High(All) do if All[I].E^.GetState(sfFocused) then Exit(All[I]);
  Result := nil;
end;

procedure Tell(const S: AnsiString; Bad: Boolean = False);
begin
  Note := S; NoteBad := Bad; NoteAt := NowMs; NoteOut := False;
end;

procedure Shut;
begin
  Pop := poNone; Soon := 0;
end;

{ ---- the text ---- }

procedure TEd.Look;
var
  A, B, I, N: Integer;
  New_: TStrings_;

  function At_(I: Integer): Objects.PString;
  begin
    if E^.WorkModified and (I = E^.LastLine) then At_ := @E^.WorkString else At_ := E^.FileLines^.At(I);
  end;

  function Same(P: Objects.PString; const S: AnsiString): Boolean;
  begin
    if P = nil then Same := S = ''
    else Same := (Length(P^) = Length(S)) and ((S = '') or (CompareByte(P^[1], S[1], Length(S)) = 0));
  end;

begin
  Drawn := False;
  N := E^.FileLines^.Count;
  A := 0;
  while (A < N) and (A < Count) and Same(At_(A), L[A]) do Inc(A);
  if (A = N) and (A = Count) then Exit;
  B := 0;
  while (B < N - A) and (B < Count - A) and Same(At_(N - 1 - B), L[Count - 1 - B]) do Inc(B);
  New_ := nil;
  if N = Count then New_ := L
  else begin
    SetLength(New_, N);
    for I := 0 to A - 1 do New_[I] := L[I];
    for I := 1 to B do New_[N - I] := L[Count - I];
  end;
  for I := A to N - B - 1 do if At_(I) = nil then New_[I] := '' else SetString(New_[I], @At_(I)^[1], Length(At_(I)^));
  L := New_; Count := N;
  Inc(Rev);
end;

function TEd.Utf(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  if not E^.OldPage then Exit(S);
  Result := '';
  for I := 1 to Length(S) do
    if S[I] < #128 then Result := Result + S[I] else Result := Result + PlatUtf8(Ord(PlatByteToWide(Ord(S[I]))));
end;

function TEd.Page(const S: AnsiString): AnsiString;
var
  I, K: Integer;
  Cp: LongWord;
  C: Char;
begin
  if not E^.OldPage then Exit(S);
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    K := PlatChar(@S[I], Length(S) - I + 1, Cp);
    if K < 2 then begin Result := Result + S[I]; Inc(I); Continue end;
    C := PlatToPage(Cp);
    if C = #0 then C := '?';
    Result := Result + C;
    Inc(I, K);
  end;
end;

function TEd.Line_(Y: Integer): AnsiString;
var
  S: ShortString;
begin
  S := E^.ShownLine(Y);
  SetString(Result, @S[1], Length(S));
end;

function TEd.Letter(Y, Bytes: Integer): Integer;
begin
  if E^.OldPage then Result := Min(Bytes, Length(Line_(Y))) else Result := LetterOf(Line_(Y), Bytes);
end;

function TEd.Byte_(Y, Letters: Integer): Integer;
begin
  if E^.OldPage then Result := Min(Letters, Length(Line_(Y))) else Result := ByteOf_(Line_(Y), Letters);
end;

function TEd.Text_: AnsiString;
var
  I, N: Integer;
  U: TStrings_;
begin
  Look;
  U := nil;
  SetLength(U, Count);
  N := Max(Count - 1, 0);
  for I := 0 to Count - 1 do begin U[I] := Utf(L[I]); Inc(N, Length(U[I])) end;
  Result := '';
  SetLength(Result, N);
  N := 1;
  for I := 0 to Count - 1 do
  begin
    if U[I] <> '' then Move(U[I][1], Result[N], Length(U[I]));
    Inc(N, Length(U[I]));
    if I < Count - 1 then begin Result[N] := #10; Inc(N) end;
  end;
end;

function TEd.State: TLspText;
begin
  if (Lsp = nil) or (Path = '') then Result := nil else Result := Lsp.Find(Path);
end;

{ The name at the cursor, and its bytes }
function TEd.Name_(out A, B: Integer): AnsiString;
var
  S: AnsiString;

  function Good(I: Integer): Boolean;
  begin
    Good := (I >= 1) and (I <= Length(S)) and (S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_', #128..#255]);
  end;

begin
  S := Line_(E^.Delta.Y);
  A := Min(E^.Delta.X, Length(S)); B := A;
  while Good(A) do Dec(A);
  while Good(B + 1) do Inc(B);
  Result := Utf(Copy(S, A + 1, B - A));
end;

{ The line that is being changed goes to the others }
procedure TEd.Settled;
begin
  if E^.WorkModified then
  begin
    E^.ModifyLine(E^.LastLine, E^.WorkString, True);
    E^.Modified := True;
    E^.WorkModified := False;
  end;
  E^.WorkString := E^.GetLine(E^.Delta.Y);
end;

procedure TEd.Go(Y, X: Integer);
begin
  Settled;
  E^.Marking := False; E^.UnMark := True;
  Y := Max(Min(Y, E^.FileLines^.Count - 1), 0);
  if (Y < E^.Pos.Y) or (Y >= E^.Pos.Y + E^.Size.Y) then E^.Pos.Y := Max(Y - E^.Size.Y div 3, 0);
  E^.ScrollTo(Byte_(Y, X), Y);
  E^.WorkString := E^.GetLine(E^.Delta.Y);
end;

procedure TEd.Again;
begin
  E^.ChPosition := False;
  E^.DrawView;
end;

{ Changes to this text, which one Undo takes back }
procedure TEd.Put(const X: TLspEdits; ToY: Integer = -1; ToX: Integer = 0);
var
  U, New_: TStrings_;
  First, Old, I, Y, At_: Integer;
  Was: PCollection;
  W: TPoint;
begin
  Look;
  U := nil;
  SetLength(U, Count);
  for I := 0 to Count - 1 do U[I] := Utf(L[I]);
  Y := E^.Delta.Y; At_ := Letter(Y, E^.Delta.X);
  if ToY < 0 then LspMove(X, Path, Y, At_) else begin Y := ToY; At_ := ToX end;
  LspChange(X, Path, U, Count, First, Old, New_);
  if Old = 0 then Exit;
  for I := 0 to High(New_) do
  begin
    New_[I] := Page(New_[I]);
    if Length(New_[I]) > 254 then begin Tell(T8('A line would become too long', 'Строка стала бы слишком длинной'), True); Exit end;
  end;
  Settled;
  E^.Marking := False; E^.UnMark := True; E^.BlockVisible := False; E^.Mark.B := E^.Mark.A;
  Was := New(Objects.PLineCollection, Init(Old + 1, 10));
  for I := First to First + Old - 1 do Was^.Insert(Objects.NewStr(E^.GetLine(I)));
  { where they were, and how many lines are there now }
  Was^.Insert(Objects.NewStr(Num(First) + ' ' + Num(Length(New_))));
  for I := 0 to Min(Old, Length(New_)) - 1 do E^.ModifyLine(First + I, New_[I], False);
  for I := Old to High(New_) do E^.FileLines^.AtInsert(First + I, Objects.NewStr(New_[I]));
  for I := Length(New_) to Old - 1 do E^.FileLines^.AtFree(First + Length(New_));
  E^.Modified := True;
  E^.SetLimits;
  E^.WorkString := E^.GetLine(E^.Delta.Y);
  Y := Max(Min(Y, E^.FileLines^.Count - 1), 0);
  E^.ScrollTo(Byte_(Y, At_), Y);
  E^.WorkString := E^.GetLine(E^.Delta.Y);
  W := E^.Delta;
  E^.StoreUndoInfo(udSwap, W, Was);
  Drawn := True;
end;

{ ---- the editors ---- }

procedure LspText(E: Pointer);
var
  X: TEd;
  N: AnsiString;
begin
  U8On;
  X := EdOf(E);
  if X = nil then
  begin
    X := TEd.Create;
    X.E := E;
    SetLength(All, Length(All) + 1); All[High(All)] := X;
  end;
  if (Pop <> poNone) and (PopEd = X) then Shut;
  X.Path := ''; X.File_ := ''; X.Since := NowMs; X.Drawn := True; X.Bad := nil; X.BadRev := -1;
  if not X.E^.SmartPad and (X.E^.EditName <> '') and (X.E^.EditName <> 'Untitled.TXT') then
  begin
    N := FromPanel(X.E^.EditName);
    X.File_ := N;
    if (Pos(' ' + ExtOf(N) + ' ', ' txt log csv tsv ') = 0) and LspHere and not SpotDir(ParentOf(N)) then X.Path := N;
  end;
  { a server that knows it gets it anew }
  if X.State <> nil then X.State.Rev := -1;
  U8Off;
end;

procedure LspGone(E: Pointer);
var
  I, J: Integer;
begin
  for I := 0 to High(All) do
    if All[I].E = E then
    begin
      if PopEd = All[I] then begin Shut; PopEd := nil end;
      All[I].Free;
      for J := I + 1 to High(All) do All[J - 1] := All[J];
      SetLength(All, High(All));
      Exit;
    end;
end;

procedure LspSaved(E: Pointer);
var
  X: TEd;
begin
  X := EdOf(E);
  if (X = nil) or (X.State = nil) then Exit;
  if Lsp.Wants(X.Path, X.Rev, True) then Lsp.Give(X.Path, X.Rev, X.Text_);
  Lsp.Saved(X.Path);
end;

{ The server has the text as it is now }
procedure Sync(X: TEd);
begin
  X.Look;
  if Lsp.Wants(X.Path, X.Rev, True) then Lsp.Give(X.Path, X.Rev, X.Text_);
end;

{ ---- for the user's own commands ---- }

procedure EdText(E: Pointer; out Path, Text, Part: AnsiString);
var
  X: TEd;
  I: Integer;
  S: AnsiString;
begin
  Path := ''; Text := ''; Part := '';
  X := EdOf(E);
  if X = nil then Exit;
  Path := X.File_;
  Text := X.Text_;
  with X.E^ do
    if BlockVisible and ValidBlock and not VertBlock then
      for I := Mark.A.Y to Min(Mark.B.Y, X.Count - 1) do
      begin
        S := X.Line_(I);
        if I = Mark.B.Y then S := Copy(S, 1, Mark.B.X);
        if I = Mark.A.Y then System.Delete(S, 1, Mark.A.X) else Part := Part + #10;
        Part := Part + X.Utf(S);
      end;
end;

procedure EdPut(E: Pointer; const S: AnsiString; Whole: Boolean);
var
  X: TEd;
  C: TLspEdits;
  Y, At_, I: Integer;
  Last_: AnsiString;
begin
  X := EdOf(E);
  if X = nil then Exit;
  X.Look;
  Y := X.E^.Delta.Y; At_ := X.Letter(Y, X.E^.Delta.X);
  C := nil;
  SetLength(C, 1);
  C[0] := Default(TLspEdit);
  C[0].Path := X.Path; C[0].Text := StringReplace(S, #13#10, #10, [rfReplaceAll]);
  C[0].Y := Y; C[0].X := At_; C[0].Y1 := Y; C[0].X1 := At_;
  with X.E^ do
    if BlockVisible and ValidBlock and not VertBlock then
    begin
      C[0].Y := Mark.A.Y; C[0].X := X.Letter(Mark.A.Y, Mark.A.X);
      C[0].Y1 := Min(Mark.B.Y, X.Count - 1); C[0].X1 := X.Letter(C[0].Y1, Mark.B.X);
      if Mark.B.Y >= X.Count then C[0].X1 := MaxInt div 2;
      Whole := False;
    end
    else if Whole then begin C[0].Y := 0; C[0].X := 0; C[0].Y1 := Max(X.Count - 1, 0); C[0].X1 := X.Letter(C[0].Y1, MaxInt div 2) end;
  if not Whole then
  begin
    { behind what has come }
    Last_ := C[0].Text; Y := C[0].Y; At_ := C[0].X;
    for I := 1 to Length(Last_) do if Last_[I] = #10 then Inc(Y);
    I := LastDelimiter(#10, Last_);
    if I > 0 then At_ := 0;
    Inc(At_, LetterOf(Copy(Last_, I + 1, MaxInt), MaxInt div 2));
  end;
  U8Off;
  X.Put(C, Y, At_);
  X.Again;
  U8On;
end;

procedure EdSay(E: Pointer; const S: AnsiString);
begin
  Tell(StringReplace(S, #10, ' ', [rfReplaceAll]));
  if EdOf(E) <> nil then begin U8Off; EdOf(E).Again; U8On end;
end;

{ ---- lists ---- }

{ Rows with something on the right. The chosen one, or -1 }
function Pick_(const Title, Go: AnsiString; const Left, Right: TStrings_): Integer;
var
  N, R: TShorts;
  I, W: Integer;
  S: ShortString;
begin
  N := nil; R := nil;
  SetLength(N, Length(Left)); SetLength(R, Length(Left));
  W := Min(Desktop^.Size.X - 2, 100) - 8;
  for I := 0 to High(Left) do
  begin
    N[I] := ToDos(Copy(Left[I] + ' ' + Right[I], 1, 250));
    S := Cut(Left[I], W - CellsOf(Right[I]) - 2);
    while StrCells(S) + CellsOf(Right[I]) < W do S := S + ' ';
    R[I] := S + ToDos(Right[I]);
  end;
  S := ToDos(Title);
  U8Off;
  Result := PickRow(' ' + S + ' ', Go, Tr('Type a part of it. Enter takes it', 'Введите часть. Enter - выбрать'), W + 8, N, R, 0, hcLsp);
  U8On;
end;

procedure GoTo_(X: TEd; const S: TLspSpot; Keep_: Boolean);
var
  Y: TEd;
begin
  if Keep_ and (X <> nil) then
  begin
    SetLength(Back, Length(Back) + 1);
    Back[High(Back)] := Default(TLspSpot);
    Back[High(Back)].Path := X.Path; Back[High(Back)].Y := X.E^.Delta.Y; Back[High(Back)].X := X.Letter(X.E^.Delta.Y, X.E^.Delta.X);
    if Length(Back) > 200 then System.Delete(Back, 0, 1);
  end;
  Y := EdOn(S.Path);
  if Y <> nil then
  begin
    U8Off;
    if Y <> X then Y.E^.Owner^.Select;
    Y.Go(S.Y, S.X);
    U8On;
    Exit;
  end;
  if not Exists(S.Path) then begin Tell(T8('It is not there any more: ', 'Его больше нет: ') + S.Path, True); Exit end;
  Going := True; GoingTo := S; GoingAt := NowMs;
  if not ShowFile(S.Path, True) then Going := False;
end;

procedure EdGo(const Path: AnsiString; Line: Integer);
var
  S: TLspSpot;
begin
  S := Default(TLspSpot);
  S.Path := Path; S.Y := Max(Line - 1, 0);
  GoTo_(nil, S, False);
end;

procedure Spots_(X: TEd; const Title: AnsiString; const S: TLspSpots);
var
  A, B: TStrings_;
  I: Integer;
begin
  A := nil; B := nil;
  SetLength(A, Length(S)); SetLength(B, Length(S));
  for I := 0 to High(S) do begin A[I] := Trim(S[I].Text); B[I] := NameOf(S[I].Path) + ':' + IntToStr(S[I].Y + 1) end;
  I := Pick_(Title, Tr('~G~o', '~П~ерейти'), A, B);
  if I >= 0 then GoTo_(X, S[I], True);
end;

procedure Problems(X: TEd);
var
  S: TLspSpots;
  I, J, N: Integer;
begin
  S := nil; N := 0;
  for I := 0 to High(Lsp.Wrong) do
    for J := 0 to High(Lsp.Wrong[I].W) do
    begin
      SetLength(S, N + 1);
      S[N] := Default(TLspSpot);
      S[N].Path := Lsp.Wrong[I].Path; S[N].Y := Lsp.Wrong[I].W[J].Y; S[N].X := Lsp.Wrong[I].W[J].X;
      S[N].Text := StringReplace(WrongText(Lsp.Wrong[I].W[J]), #10, ' ', [rfReplaceAll]);
      Inc(N);
    end;
  if S = nil then Tell(T8('dn knows of no problem', 'dn не знает ни одной проблемы'))
  else Spots_(X, T8('Problems', 'Проблемы'), S);
end;

{ ---- asking ---- }

procedure Complete(X: TEd; Hard_: Boolean);
begin
  if (X.State = nil) or (X.State.State <> lsOn) then Exit;
  Hard := Hard_;
  Sync(X);
  Lsp.Do_(laComplete, X.Path, X.E^.Delta.Y, X.Letter(X.E^.Delta.Y, X.E^.Delta.X));
end;

{ How the lines are indented: 0 with tabs }
function Indents(X: TEd): Integer;
var
  I, N: Integer;
begin
  Result := 8;
  for I := 0 to Min(X.Count - 1, 2000) do
  begin
    if (X.L[I] <> '') and (X.L[I][1] = #9) then Exit(0);
    N := 0;
    while (N < Length(X.L[I])) and (X.L[I][N + 1] = ' ') do Inc(N);
    if (N >= 2) and (N < Result) and (N < Length(X.L[I])) then Result := N;
  end;
  if Result = 8 then Result := 4;
end;

procedure Do_(X: TEd; A: TLspAct);
var
  T: TLspText;
  Y, C, I, J: Integer;
  S, N: AnsiString;
  W: TLspWrongs;
  P: TLspSpot;
begin
  Shut;
  Note := '';
  if A = laBack then
  begin
    if Back = nil then begin Tell(T8('This is where you came from', 'Вы пришли отсюда')); Exit end;
    P := Back[High(Back)];
    SetLength(Back, Length(Back) - 1);
    GoTo_(X, P, False);
    Exit;
  end;
  if X.Path = '' then begin Tell(T8('dn knows no language server for this text', 'dn не знает языкового сервера для этого текста')); Exit end;
  T := X.State;
  if (T = nil) or (T.State = lsNew) then begin LspOf.Open_(X.Path); Tell(T8('Still looking for a language server. Try again', 'Языковой сервер ещё ищется. Повторите')); Exit end;
  if A = laList then begin Problems(X); Exit end;
  case T.State of
    lsNone: begin Tell(T.Why, True); Exit end;
    lsOff:
      if A <> laStart then
      begin
        Tell(T.Name + T8(' is not used for ', ' не используется для ') + NameOf(T.Root) + T8('. The menu Code can start it', '. Запуск - в меню Код'));
        Exit;
      end;
  end;
  if (T.State = lsAsk) or (A = laStart) then
  begin
    N := T.Name; S := NameOf(T.Root);
    { named by what it is, not by the numbers of buttons }
    I := Confirm(ToDos(T8('Start ', 'Запустить ') + N + T8(' for ', ' для ') + S + T8('? It reads the project, and may run programs that belong to it, such as its build scripts. No: never for this project.',
         '? Он читает проект и может запускать его программы, например сценарии сборки. Нет: никогда для этого проекта.')), mfYesNoCancel);
    if (I <> cmYes) and (I <> cmNo) or (EdOf(X.E) <> X) then Exit;
    Lsp.Allow(X.Path, I = cmYes);
    if I = cmNo then Exit;
    Tell(T8('Starting ', 'Запускается ') + N);
    Sync(X);
    if (A = laStart) or (T.State <> lsOn) then Exit;
  end;
  if A = laStop then begin Lsp.Allow(X.Path, False); Tell(T.Name + T8(' is not used any more for ', ' больше не используется для ') + NameOf(T.Root)); Exit end;
  Sync(X);
  Y := X.E^.Delta.Y; C := X.Letter(Y, X.E^.Delta.X);
  N := X.Name_(I, J);
  case A of
    laComplete: Complete(X, True);
    laNext:
      begin
        W := Lsp.WrongIn(X.Path);
        I := Lsp.NextWrong(X.Path, Y, C);
        if I < 0 then Tell(T8('dn knows of no problem in this text', 'dn не знает проблем в этом тексте')) else begin U8Off; X.Go(W[I].Y, W[I].X); U8On end;
      end;
    laRename:
      if N = '' then Tell(T8('Put the cursor on a name first', 'Сначала поставьте курсор на имя'))
      else begin
        S := N;
        if AskLine(Tr('Rename everywhere', 'Переименовать везде'), Tr('~N~ew name', '~Н~овое имя'), S, hsLspName) and (Trim(S) <> '') and (Trim(S) <> N) then Lsp.Do_(A, X.Path, Y, C, Trim(S));
      end;
    laFind:
      if AskLine(Tr('Find a name in the project', 'Найти имя в проекте'), Tr('A ~p~art of it', '~Ч~асть имени'), N, hsLspName) and (Trim(N) <> '') then Lsp.Do_(A, X.Path, 0, 0, Trim(N));
    laFix:
      with X.E^ do
        if BlockVisible and ValidBlock and not VertBlock then Lsp.Do_(A, X.Path, Mark.A.Y, X.Letter(Mark.A.Y, Mark.A.X), IntToStr(Mark.B.Y) + ' ' + IntToStr(X.Letter(Mark.B.Y, Mark.B.X)))
        else Lsp.Do_(A, X.Path, Y, C, IntToStr(Y) + ' ' + IntToStr(C));
    laFormat: if Indents(X) = 0 then Lsp.Do_(A, X.Path, 0, 4, 'no') else Lsp.Do_(A, X.Path, 0, Indents(X), 'yes');
  else Lsp.Do_(A, X.Path, Y, C);
  end;
end;

procedure LspCommand(E: Pointer; Command: Word);
var
  X: TEd;
begin
  X := EdOf(E);
  if X = nil then Exit;
  U8On;
  Do_(X, TLspAct(Command - cmLspBase));
  U8Off;
  if EdOf(E) = X then X.Again;
end;

{ ---- what has come ---- }

procedure Edits_(A: TLspAct);
var
  I, N: Integer;
  X: TLspEdits;
  Y: TEd;
  Seen: TStrings_;
  S: AnsiString;

  function Had(const P: AnsiString): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(Seen) do if SameName(Seen[K], P) then Exit(True);
    Had := False;
  end;

begin
  X := Lsp.Edits; Lsp.Edits := nil;
  Seen := nil; N := 0;
  for I := 0 to High(X) do
    if not Had(X[I].Path) then
    begin
      SetLength(Seen, Length(Seen) + 1); Seen[High(Seen)] := X[I].Path;
      Y := EdWith(X[I].Path);
      if Y = nil then Continue;
      Inc(N);
      U8Off;
      Y.Put(X);
      Y.Again;
      U8On;
    end;
  for I := 0 to High(Lsp.Written) do
    if ToPanel(Lsp.Written[I]) <> '' then FileChanged(ToPanel(Lsp.Written[I]));
  if (A = laRename) and (Note = '') then
  begin
    S := T8('Renamed. Files: ', 'Переименовано. Файлов: ') + IntToStr(N + Length(Lsp.Written));
    if N > 0 then S := S + T8(', not saved yet: ', ', ещё не сохранено: ') + IntToStr(N);
    Tell(S);
  end;
  Lsp.Written := nil;
end;

procedure Plan_;
var
  I, N: Integer;
  S: AnsiString;
begin
  N := 0; S := '';
  for I := 0 to High(Lsp.Plan) do
  begin
    Inc(N, Lsp.Plan[I].Count);
    if I < 5 then begin if S <> '' then S := S + ', '; S := S + NameOf(Lsp.Plan[I].Path) end;
  end;
  if High(Lsp.Plan) >= 5 then S := S + '...';
  S := T8('Places to change: ', 'Изменить мест: ') + IntToStr(N) + T8(', files: ', ', файлов: ') + IntToStr(Length(Lsp.Plan)) + ' (' + S + ')' +
       T8('. Files that are not open are changed on the disk.', '. Файлы, которые не открыты, изменяются на диске.');
  if Confirm(ToDos(S), mfOKCancel) = cmOK then Lsp.Apply else Lsp.Leave;
end;

procedure Wrap_(const Text: AnsiString; W: Integer);
var
  S, X: AnsiString;
  I, K: Integer;
begin
  About_ := nil;
  X := Text;
  repeat
    I := Pos(#10, X); if I = 0 then I := Length(X) + 1;
    S := TrimRight(StringReplace(Copy(X, 1, I - 1), #9, '    ', [rfReplaceAll]));
    System.Delete(X, 1, I);
    while CellsOf(S) > W do
    begin
      K := Length(S);
      while (K > 1) and (CellsOf(Copy(S, 1, K)) > W) do begin Dec(K); while (K > 1) and (Ord(S[K + 1]) and $C0 = $80) do Dec(K) end;
      I := K;
      while (I > K div 2) and (S[I] <> ' ') do Dec(I);
      if I > K div 2 then K := I;
      SetLength(About_, Length(About_) + 1); About_[High(About_)] := TrimRight(Copy(S, 1, K));
      System.Delete(S, 1, K);
      S := TrimLeft(S);
    end;
    SetLength(About_, Length(About_) + 1); About_[High(About_)] := S;
  until X = '';
end;

procedure Came(X: TEd);
var
  A: TLspAct;
  I: Integer;
  S: AnsiString;
  None_: TStrings_;
begin
  A := Lsp.Done; Lsp.Done := laNone;
  if Lsp.Edits <> nil then begin Edits_(A); Exit end;
  if (X = nil) or not SameName(Lsp.DonePath, X.Path) then Exit;
  case A of
    laComplete:
      begin
        S := X.Utf(X.Line_(X.E^.Delta.Y));
        I := ByteOf_(S, Lsp.ItemsX);
        { the whole word stands there already }
        if not Hard and (Length(Lsp.Items) = 1) and (Lsp.Items[0].Name = Copy(S, I + 1, ByteOf_(S, X.Letter(X.E^.Delta.Y, X.E^.Delta.X)) - I)) then Lsp.Items := nil;
        if Lsp.Items = nil then begin Pop := poNone; if Hard then Tell(T8('There is nothing to complete here', 'Здесь нечего дополнить')); Exit end;
        Pop := poWords; PopEd := X; PopY := X.E^.Delta.Y; PopX := Lsp.ItemsX; PopSel := 0; PopTop := 0;
      end;
    laHover:
      begin
        Wrap_(Lsp.Words, Min(X.E^.Size.X - 6, 90));
        Pop := poAbout; PopEd := X; PopY := X.E^.Delta.Y; PopX := X.Letter(PopY, X.E^.Delta.X); PopSel := -1; PopTop := 0;
      end;
    laFix:
      begin
        None_ := nil;
        SetLength(None_, Length(Lsp.Fixes));
        I := Pick_(T8('Mend or improve this', 'Исправить или улучшить'), Tr('~D~o it', '~В~ыполнить'), Lsp.Fixes, None_);
        if I >= 0 then Lsp.TakeFix(I);
      end;
    laUses: Spots_(X, T8('Where it is used', 'Где используется'), Lsp.Spots);
    laFind: Spots_(X, T8('Names in the project', 'Имена в проекте'), Lsp.Spots);
    laDef, laType, laImpl: if Length(Lsp.Spots) = 1 then GoTo_(X, Lsp.Spots[0], True) else Spots_(X, T8('Several places', 'Несколько мест'), Lsp.Spots);
  end;
end;

function LspDue: Boolean;
var
  N: QWord;
begin
  if (All = nil) or Inside then Exit(False);
  N := NowMs - Last;
  if Lsp = nil then Result := (N > 400) or Going and (N > 20) else Result := (N > 200) or (N > 20) and ((Soon > 0) or Lsp.Owes or Going);
end;

procedure LspIdle;
var
  I: Integer;
  X, F: TEd;
  Draw_: Boolean;
begin
  if (All = nil) and (Lsp = nil) or Inside or (NowMs - Last < 20) then Exit;
  Last := NowMs;
  Inside := True;
  U8On;
  Draw_ := False;
  if NoteOut and (Note <> '') and (NowMs - NoteAt >= 1500) then begin Note := ''; NoteBad := False; NoteOut := False; Draw_ := True end;
  for I := 0 to High(All) do
  begin
    X := All[I];
    if (X.Path = '') or (NowMs - X.Since < 300) then Continue;
    if (Lsp = nil) or (Lsp.Find(X.Path) = nil) then LspOf.Open_(X.Path);
    if X.State.State <> lsOn then Continue;
    if X.Drawn then X.Look;
    if Lsp.Wants(X.Path, X.Rev) then Lsp.Give(X.Path, X.Rev, X.Text_);
  end;
  if Going and (TheTopView = nil) then
    if EdOn(GoingTo.Path) <> nil then
    begin
      Going := False; Draw_ := True;
      U8Off;
      EdOn(GoingTo.Path).Go(GoingTo.Y, GoingTo.X);
      U8On;
    end
    else if NowMs - GoingAt > 10000 then Going := False;
  F := Front;
  if Lsp <> nil then
  begin
    for I := High(Lsp.Texts) downto 0 do if EdWith(Lsp.Texts[I].Path) = nil then Lsp.Close_(Lsp.Texts[I].Path);
    if Lsp.Tick then Draw_ := True;
    if Lsp.Error <> '' then begin Tell(Lsp.Error, True); Lsp.Error := ''; Lsp.Say_ := ''; Draw_ := True end
    else if Lsp.Say_ <> '' then begin if not NoteBad or (Note = '') then Tell(Lsp.Say_); Lsp.Say_ := ''; Draw_ := True end;
    { a question that is open comes first }
    if TheTopView = nil then
    begin
      if Lsp.Plan <> nil then begin Plan_; Draw_ := True end
      else if Lsp.Done <> laNone then begin Came(F); Draw_ := True end;
      F := Front;
      if (Soon > 0) and (NowMs > Soon) then
      begin
        Soon := 0;
        if (F <> nil) and (Lsp.Asking = laNone) then Complete(F, Hard);
      end;
      { the words belong to one place }
      if Pop <> poNone then
        if (F <> PopEd) or (F.E^.Delta.Y <> PopY) or (Pop = poWords) and (F.Letter(PopY, F.E^.Delta.X) < PopX) then begin Shut; Draw_ := True end;
    end;
  end;
  U8Off;
  if Draw_ then for I := 0 to High(All) do if All[I].E^.GetState(sfExposed) then All[I].Again;
  Inside := False;
end;

{ ---- keys ---- }

procedure Take(X: TEd);
var
  Y: Integer;
begin
  Pop := poNone;
  Sync(X);
  Y := X.E^.Delta.Y;
  if (PopSel >= 0) and (PopSel <= High(Lsp.Items)) then Lsp.Pick(Lsp.Items[PopSel].Num, X.Path, Y, X.Letter(Y, X.E^.Delta.X));
end;

function LspKey(E: Pointer; var Event: TEvent): Boolean;
var
  X: TEd;
  N: Integer;
begin
  Result := False;
  X := EdOf(E);
  if X = nil then Exit;
  if Note <> '' then
    if NowMs - NoteAt < 1500 then NoteOut := True
    else begin Note := ''; NoteBad := False; PEditWindow(X.E^.Owner)^.AInfo^.Draw end;
  if Event.KeyCode <> kbBack then Soon := 0;
  if (Pop = poNone) or (PopEd <> X) or (Lsp = nil) then Exit;
  Result := True;
  if Pop = poWords then N := Length(Lsp.Items) else N := Length(About_);
  case Event.KeyCode of
    kbUp: if Pop = poWords then begin PopSel := (PopSel + N - 1) mod N; Hard := True end else PopTop := Max(PopTop - 1, 0);
    kbDown: if Pop = poWords then begin PopSel := (PopSel + 1) mod N; Hard := True end else PopTop := Min(PopTop + 1, Max(N - PopR.H, 0));
    kbPgUp: if Pop = poWords then PopSel := Max(PopSel - 8, 0) else PopTop := Max(PopTop - PopR.H, 0);
    kbPgDn: if Pop = poWords then PopSel := Min(PopSel + 8, N - 1) else PopTop := Min(PopTop + PopR.H, Max(N - PopR.H, 0));
    kbEsc: Shut;
    kbTab: if Pop = poWords then begin U8On; Take(X); U8Off end else begin Shut; Result := False end;
    { who only types on wants a new line }
    kbEnter: if (Pop = poWords) and Hard then begin U8On; Take(X); U8Off end else begin Shut; Result := False end;
    kbBack: begin if Pop = poWords then Soon := NowMs + 60 else Shut; Result := False end;
  else
    if (Pop = poAbout) or (Event.CharCode < ' ') then Shut;
    Result := False;
  end;
  X.Again;
  if Result then Event.What := evNothing;
end;

procedure LspTyped(E: Pointer; C: Char);
var
  X: TEd;
  S: AnsiString;
  A, B, P: Integer;
begin
  X := EdOf(E);
  if (X = nil) or (X.State = nil) or (X.State.State <> lsOn) then Exit;
  if Pop = poWords then
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '_', #128..#255] then begin Soon := NowMs + 60; Exit end
    else begin Shut; X.Again end;
  Hard := False; Soon := 0;
  S := X.Line_(X.E^.Delta.Y); P := X.E^.Delta.X;
  if P > Length(S) then Exit;
  if (P < Length(S)) and (S[P + 1] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then Exit;
  if (C = '.') or (C = ':') and (Copy(S, P - 1, 2) = '::') or (C = '>') and (Copy(S, P - 1, 2) = '->') then Soon := NowMs + 60
  else begin
    U8On;
    if (Length(X.Name_(A, B)) >= 2) and not (S[A + 1] in ['0'..'9']) then Soon := NowMs + 160;
    U8Off;
  end;
end;

function LspClick(E: Pointer; Where: TPoint): Boolean;
begin
  Result := False;
  if (Pop = poNone) or (PopEd = nil) or (PopEd.E <> E) or (Lsp = nil) then Exit;
  Result := (Where.X >= PopR.X) and (Where.X < PopR.X + PopR.W) and (Where.Y >= PopR.Y) and (Where.Y < PopR.Y + PopR.H);
  if Result and (Pop = poWords) then begin PopSel := PopTop + Where.Y - PopR.Y; U8On; Take(PopEd); U8Off end else Shut;
  PopEd.Again;
end;

{ ---- drawing ---- }

type
  TCells = array[0..9999] of LongWord;

{ Where the words are to be seen }
procedure Place(X: TEd);
var
  I, N, Below, Above, R: Integer;
begin
  if Pop = poWords then N := Length(Lsp.Items) else N := Length(About_);
  R := PopY - X.E^.Pos.Y;
  Below := X.E^.Size.Y - R - 1; Above := R;
  if Pop = poWords then N := Min(N, 9);
  if (N <= Below) or (Below >= Above) then begin PopR.H := Min(N, Below); PopR.Y := R + 1 end
  else begin PopR.H := Min(N, Above); PopR.Y := R - PopR.H end;
  if PopR.H < 1 then begin PopR.H := 0; Exit end;
  if Pop = poWords then
  begin
    if PopSel >= PopTop + PopR.H then PopTop := PopSel - PopR.H + 1;
    if PopSel < PopTop then PopTop := PopSel;
  end;
  N := 16;
  for I := PopTop to PopTop + PopR.H - 1 do
    if Pop = poAbout then N := Max(N, CellsOf(About_[I]) + 2)
    else with Lsp.Items[I] do N := Max(N, CellsOf(Name) + Min(CellsOf(Detail), 36) + CellsOf(Kind) + 6);
  PopR.W := Min(N, X.E^.Size.X);
  PopR.X := Max(Min(CellOf(X.E^.ShownLine(PopY), X.Byte_(PopY, PopX)) - X.E^.Pos.X - 1, X.E^.Size.X - PopR.W), 0);
end;

procedure LspRow(E: Pointer; var B; Row: Integer; Line: LongInt);
var
  X: TEd;
  Cell: TCells absolute B;
  T: TDrawBuffer;
  TC: TCells absolute T;
  S: AnsiString;
  Raw: ShortString;
  W: TLspWrong;
  I, A, Z, K: Integer;
  C, Dim: Byte;
begin
  X := EdOf(E);
  if X = nil then Exit;
  if Row = 0 then X.Drawn := True;
  if Lsp = nil then Exit;
  if X.BadRev <> Lsp.WrongRev then begin X.BadRev := Lsp.WrongRev; X.Bad := nil; if X.Path <> '' then X.Bad := Lsp.WrongIn(X.Path) end;
  if (X.Bad <> nil) and (Line < X.E^.FileLines^.Count) then
  begin
    Raw := X.E^.ShownLine(Line);
    for I := High(X.Bad) downto 0 do
    begin
      W := X.Bad[I];
      if (W.Grade > 2) or (W.Y > Line) or (W.Y1 < Line) then Continue;
      A := 0; Z := Length(Raw);
      while (A < Z) and (Raw[A + 1] in [' ', #9]) do Inc(A);
      if W.Y = Line then A := X.Byte_(Line, W.X);
      if W.Y1 = Line then Z := X.Byte_(Line, W.X1);
      A := CellOf(Raw, A) - X.E^.Pos.X; Z := Max(CellOf(Raw, Z) - X.E^.Pos.X, A + 1);
      if W.Grade = 1 then C := $4F else C := $60;
      for K := Max(A, 0) to Min(Z, X.E^.Size.X) - 1 do Cell[K] := Cell[K] and $FFFF00FF or C shl 8;
    end;
  end;
  if (Pop = poNone) or (PopEd <> X) then Exit;
  if Row = 0 then Place(X);
  if (Row < PopR.Y) or (Row >= PopR.Y + PopR.H) then Exit;
  U8On;
  I := PopTop + Row - PopR.Y;
  C := Application^.GetColor(2); Dim := Application^.GetColor(3);
  if I = PopSel then begin C := Application^.GetColor(5); Dim := C end;
  MoveChar(T, ' ', C, PopR.W);
  if Pop = poAbout then Say8(T, 1, PopR.W - 2, About_[I], C)
  else begin
    Z := CellsOf(Lsp.Items[I].Kind);
    Say8(T, PopR.W - 1 - Z, Z, Lsp.Items[I].Kind, Dim);
    A := 1 + Say8(T, 1, PopR.W - Z - 4, Lsp.Items[I].Name, C);
    S := StringReplace(Lsp.Items[I].Detail, #10, ' ', [rfReplaceAll]);
    if PopR.W - Z - 3 - A - 2 > 3 then Say8(T, A + 2, PopR.W - Z - 3 - A - 2, S, Dim);
  end;
  U8Off;
  for I := 0 to PopR.W - 1 do Cell[PopR.X + I] := TC[I];
end;

function NoteOf(X: TEd; out Bad: Boolean): AnsiString;
var
  I: Integer;
begin
  Bad := NoteBad;
  if Note <> '' then Exit(Note);
  Bad := False;
  Result := '';
  if (X = nil) or (X.State = nil) then Exit;
  I := Lsp.WrongAt(X.Bad, X.E^.Delta.Y);
  if I >= 0 then begin Bad := X.Bad[I].Grade = 1; Result := StringReplace(WrongText(X.Bad[I]), #10, ' ', [rfReplaceAll]) end
  else if X.State.State = lsOn then Result := Lsp.Work;
end;

function LspWide(E: Pointer; Max_: Integer): Integer;
var
  Bad: Boolean;
begin
  U8On;
  Result := CellsOf(NoteOf(EdOf(E), Bad));
  if Result > 0 then Result := Max(Min(Result + 2, Max_), 0);
  U8Off;
end;

procedure LspNote(E: Pointer; var B; X, W: Integer; C: Byte);
var
  Bad: Boolean;
  S: AnsiString;
begin
  U8On;
  S := NoteOf(EdOf(E), Bad);
  if Bad then C := $4F;
  MoveChar(TCells(B)[X], ' ', C, W);
  Say8(TDrawBuffer(B), X + 1, W - 2, S, C);
  U8Off;
end;

end.
