{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - program text in the terminal's editor
//
//  Colours, what is defined in a file, pieces and comments, for MICROED.PAS.
//  What is known of the text comes from dngcode.pas, which the GUI uses in the
//  same way (dngcodes.inc) and with the same keys.
//
//  The editor has short strings in the character set of the file. The engine
//  gets one letter for each byte that is not ASCII, so that a place in its
//  answer is a place in the string.
//
//  An editor has a TText, which it knows as a Pointer. Everything here may be
//  called with nil, which is what a text has that no engine reads.
//
/////////////////////////////////////////////////////////////////////////}
unit CodeView;
{$MODE OBJFPC}{$H+}

interface

uses Objects, SBlocks, TagMeta;

type
  { how each kind of text looks, see TTok in dngtext.pas }
  TCodeLook = array[0..8] of Byte;

const
  csAsked = 0;                           { nothing is known yet }
  csKnown = 1;
  csNot = 2;                             { no engine, or no language that it knows }

{ A text with this name, for this view (a PView). nil: nobody has to be asked }
function  CodeStart(const Name: ShortString; View: Pointer): Pointer;
procedure CodeStop(var H: Pointer);
function  CodeState(H: Pointer): Integer;
{ The lines, of which number WorkAt is Work instead, and the ones on the screen }
procedure CodeSync(H: Pointer; Lines: PCollector; WorkAt: LongInt; const Work: ShortString; First, Visible: LongInt);
{ Colours the Width cells of B, which show a line from the character X on. False: nothing is known of it }
function  CodePaint(H: Pointer; var B; Line: LongInt; X, Width: Integer; const Look: TCodeLook): Boolean;
{ The list of what is defined. The chosen line, or -1 }
function  CodeChoose(H: Pointer; Lines: PCollector; At: LongInt): LongInt;
{ The next larger piece around this one, and the way back }
function  CodeMore(H: Pointer; var X0, Y0, X1, Y1: LongInt): Boolean;
function  CodeLess(H: Pointer; var X0, Y0, X1, Y1: LongInt): Boolean;
{ Makes comments of these lines, or the reverse. False when that cannot be done, and why was said }
function  CodeComment(H: Pointer; Old, New_: PCollection): Boolean;
{ Whenever dn has nothing to do }
procedure CodeIdle;
{ A list where typing a part of a name leaves the rows that have it. The chosen row, or -1 }
function  PickRow(const Title, Go, Hint: ShortString; Wide: Integer; const Names, Rows: TShorts; Now_: Integer; Help: Word): Integer;
{ The same with several buttons. Cmd: what was chosen, tcFirst..tcLast, or cmCancel; the first button is Enter }
type
  TPickBtn = record Text: ShortString; Key, Cmd: Word end;
function  PickBtn(const Text: ShortString; Key, Cmd: Word): TPickBtn;
function  PickMore(const Title, Hint: ShortString; Wide: Integer; const Names, Rows: TShorts; Now_: Integer; Help: Word;
                   const Btns: array of TPickBtn; out Cmd: Word): Integer;

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, dngfs, dngtext, dngpdf, dngcode, Advance, Drivers, Views, Dialogs, DnApp, DnHelp, Commands;

type
  PString = Objects.PString;             { SysUtils has another one }

  TPiece = record X0, Y0, X1, Y1: LongInt end;

  TText = class
    Code: TCode;
    View: PView;
    L: TStrings_;
    Count, Rev: Integer;
    First, Visible: Integer;
    Pieces: array of TPiece;             { the smaller ones, and the last is the one that is chosen now }
    PieceRev: Integer;
    function Tick: Boolean;
    { Waits for an answer, which takes some milliseconds }
    function Wait(const Done: PBoolean): Boolean;
  end;

  { the list, with a line above it to find a name }
  PCodeDlg = ^TCodeDlg;
  TCodeDlg = object(TToolDlg)
    Names, Rows: TShorts;
    Which: array of Integer;             { the row in the list is this one of Rows }
    Typed: ShortString;
    Btns: array of TPickBtn;
    procedure Show_(At: Integer);
    procedure Go_(Rows_: Integer);
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

var
  All: array of TText;

{ ---- the text ---- }

function Letter(C: Char): Char; inline;
begin
  if C >= #$80 then Letter := 'x' else if C < ' ' then Letter := ' ' else Letter := C;
end;

function Same(P: PString; const S: AnsiString): Boolean;
var
  I, N: Integer;
begin
  if P = nil then Exit(S = '');
  N := Length(P^);
  if N <> Length(S) then Exit(False);
  for I := 1 to N do if Letter(P^[I]) <> S[I] then Exit(False);
  Result := True;
end;

function Plain7(P: PString): AnsiString;
var
  I: Integer;
begin
  if P = nil then Exit('');
  SetLength(Result, Length(P^));
  for I := 1 to Length(P^) do Result[I] := Letter(P^[I]);
end;

function TText.Tick: Boolean;
begin
  U8On;
  Result := Code.Tick(L, Count, Rev, First, Visible);
  U8Off;
end;

function TText.Wait(const Done: PBoolean): Boolean;
var
  T0: QWord;
begin
  T0 := NowMs;
  repeat
    Tick;
    if Done^ then Exit(True);
    if Code.Off or Code.Asked and not Code.Known then Break;
    Sleep(1);
  until NowMs - T0 > 10000;
  Result := False;
end;

function CodeStart(const Name: ShortString; View: Pointer): Pointer;
var
  T: TText;
  X: AnsiString;
begin
  X := ExtOf(Name);
  if not PdfHere or (Name = '') or (Pos(' ' + X + ' ', ' txt log csv tsv ') > 0) then Exit(nil);
  T := TText.Create;
  T.Code := TCode.Create(Name);
  T.View := PView(View);
  SetLength(All, Length(All) + 1);
  All[High(All)] := T;
  Result := T;
end;

procedure CodeStop(var H: Pointer);
var
  I, J: Integer;
begin
  if H = nil then Exit;
  for I := 0 to High(All) do
    if Pointer(All[I]) = H then
    begin
      All[I].Code.Free;
      All[I].Free;
      for J := I + 1 to High(All) do All[J - 1] := All[J];
      SetLength(All, High(All));
      Break;
    end;
  H := nil;
end;

function CodeState(H: Pointer): Integer;
begin
  if (H = nil) or TText(H).Code.Off then Result := csNot
  else if TText(H).Code.Known then Result := csKnown
  else if TText(H).Code.Asked then Result := csNot
  else Result := csAsked;
end;

procedure CodeSync(H: Pointer; Lines: PCollector; WorkAt: LongInt; const Work: ShortString; First, Visible: LongInt);
var
  T: TText absolute H;
  A, B, I, N: Integer;
  New_: TStrings_;

  function Line_(I: Integer): PString;
  begin
    if I = WorkAt then Line_ := @Work else Line_ := Lines^.At(I);
  end;

begin
  if CodeState(H) = csNot then Exit;
  T.First := First; T.Visible := Visible;
  N := Lines^.Count;
  A := 0;
  while (A < N) and (A < T.Count) and Same(Line_(A), T.L[A]) do Inc(A);
  if (A < N) or (A < T.Count) or (T.L = nil) then
  begin
    B := 0;
    while (B < N - A) and (B < T.Count - A) and Same(Line_(N - 1 - B), T.L[T.Count - 1 - B]) do Inc(B);
    New_ := nil;
    if N = T.Count then New_ := T.L
    else begin
      SetLength(New_, N);
      for I := 0 to A - 1 do New_[I] := T.L[I];
      for I := 1 to B do New_[N - I] := T.L[T.Count - I];
    end;
    for I := A to N - B - 1 do New_[I] := Plain7(Line_(I));
    T.L := New_; T.Count := N;
    Inc(T.Rev);
  end;
  T.Tick;
end;

function CodePaint(H: Pointer; var B; Line: LongInt; X, Width: Integer; const Look: TCodeLook): Boolean;
var
  Cell: array[0..9999] of LongWord absolute B;
  S: TSpans;
  I, J: Integer;
begin
  Result := (CodeState(H) = csKnown) and TText(H).Code.Colours(Line, S);
  if not Result then Exit;
  for I := 0 to High(S) do
    for J := S[I].P - 1 - X to S[I].P + S[I].L - 2 - X do
      if (J >= 0) and (J < Width) then Cell[J] := Cell[J] and $FFFF00FF or Look[Ord(S[I].T)] shl 8;
end;

procedure CodeIdle;
var
  I: Integer;
  T: TText;
begin
  for I := 0 to High(All) do
  begin
    T := All[I];
    if (T.Count > 0) and T.Code.Busy(T.Count, T.Rev, T.First, T.Visible) and T.Tick then T.View^.DrawView;
  end;
end;

{ ---- what is defined ---- }

function Unknown(H: Pointer): Boolean;
begin
  Result := CodeState(H) = csNot;
  if Result then Fail_(Tr('dn does not know the language of this text', 'dn не знает языка этого текста'));
end;

function KindName(const S: AnsiString): ShortString;
const
  Ru: array[0..13, 0..1] of ShortString = (
    ('function', 'функция'), ('method', 'метод'), ('class', 'класс'), ('interface', 'интерфейс'),
    ('module', 'модуль'), ('constant', 'константа'), ('type', 'тип'), ('heading', 'заголовок'),
    ('section', 'раздел'), ('rule', 'правило'), ('macro', 'макрос'), ('field', 'поле'),
    ('variable', 'переменная'), ('object', 'объект'));
var
  I: Integer;
begin
  Result := S;
  for I := 0 to High(Ru) do if Ru[I, 0] = S then Result := Tr(Ru[I, 0], Ru[I, 1]);
end;

{ The rows that have the typed text in their names }
procedure TCodeDlg.Show_(At: Integer);
var
  R: TShorts;
  I, N, Now_: Integer;
  F: ShortString;
begin
  F := LowStrg(Typed);
  R := nil; N := 0; Now_ := 0;
  SetLength(R, Length(Rows));
  SetLength(Which, Length(Rows));
  for I := 0 to High(Rows) do
    if (F = '') or (Pos(F, LowStrg(Names[I])) > 0) then
    begin
      if I = At then Now_ := N;
      R[N] := Rows[I]; Which[N] := I;
      Inc(N);
    end;
  SetLength(R, N);
  List^.Fill(R, Now_);
end;

procedure TCodeDlg.Go_(Rows_: Integer);
var
  I: Integer;
begin
  I := List^.Focused + Rows_;
  if I > List^.Range - 1 then I := List^.Range - 1;
  if I < 0 then I := 0;
  if List^.Range > 0 then List^.FocusItem(I);
end;

procedure TCodeDlg.HandleEvent(var Event: TEvent);
var
  I: Integer;
begin
  if Event.What = evKeyDown then
  begin
    for I := 0 to High(Btns) do
      if (Btns[I].Key <> 0) and (Btns[I].Key = Event.KeyCode) then begin EndModal(Btns[I].Cmd); ClearEvent(Event); Exit end;
    case Event.KeyCode of
      kbUp, kbDown, kbPgUp, kbPgDn:
        { the line for the name keeps the cursor, and these keys mean the list all the same }
        begin
          case Event.KeyCode of
            kbUp: Go_(-1);
            kbDown: Go_(1);
            kbPgUp: Go_(1 - List^.Size.Y);
          else Go_(List^.Size.Y - 1);
          end;
          List^.DrawView;
          ClearEvent(Event);
        end;
      kbEnter:
        if (Current = PView(Line)) or (Current = PView(List)) then
        begin
          if List^.Range > 0 then EndModal(tcGoto);
          ClearEvent(Event);
        end;
      kbAltF1: begin EndModal(cmCancel); ClearEvent(Event) end;
    end;
  end;
  inherited HandleEvent(Event);
  if Line^.Data^ <> Typed then begin Typed := Line^.Data^; Show_(-1) end;
end;

{ A name in another alphabet is only in the text itself }
function NameIn(P: PString; const Name: AnsiString): ShortString;
var
  I: Integer;
  High_: Boolean;
begin
  Result := Name;
  if P = nil then Exit;
  High_ := False;
  for I := 1 to Length(P^) do if P^[I] >= #$80 then High_ := True;
  if not High_ then Exit;
  { found where the engine saw it }
  I := Pos(Name, Plain7(P));
  if I > 0 then Result := Copy(P^, I, Length(Name));
end;

function Min_(A, B: Integer): Integer;
begin
  if A < B then Min_ := A else Min_ := B;
end;

function PickRow(const Title, Go, Hint: ShortString; Wide: Integer; const Names, Rows: TShorts; Now_: Integer; Help: Word): Integer;
var
  Cmd: Word;
begin
  Result := PickMore(Title, Hint, Wide, Names, Rows, Now_, Help, [PickBtn(Go, 0, tcGoto)], Cmd);
  if Cmd <> tcGoto then Result := -1;
end;

function PickBtn(const Text: ShortString; Key, Cmd: Word): TPickBtn;
begin
  Result.Text := Text; Result.Key := Key; Result.Cmd := Cmd;
end;

function PickMore(const Title, Hint: ShortString; Wide: Integer; const Names, Rows: TShorts; Now_: Integer; Help: Word;
                  const Btns: array of TPickBtn; out Cmd: Word): Integer;
var
  W: PCodeDlg;
  Hi_, I: Integer;
begin
  Result := -1;
  Hi_ := Length(Rows) + 9;
  if Hi_ < 14 then Hi_ := 14;
  W := New(PCodeDlg, Init(Title, Min_(Wide, Desktop^.Size.X - 2), Min_(Hi_, Desktop^.Size.Y - 2), Tr('~N~ame', '~И~мя'), Hint));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := Help;
  SetLength(W^.Btns, Length(Btns));
  for I := 0 to High(Btns) do
  begin
    W^.Btns[I] := Btns[I];
    if I = 0 then W^.Button(Btns[I].Text, Btns[I].Cmd, bfDefault) else W^.Button(Btns[I].Text, Btns[I].Cmd, bfNormal);
  end;
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.Names := Names; W^.Rows := Rows;
  W^.Typed := '';
  W^.Show_(Now_);
  W^.Line^.Select;
  Cmd := Desktop^.ExecView(W);
  if Cmd <> cmCancel then
    if (W^.List^.Focused >= 0) and (W^.List^.Focused < W^.List^.Range) then Result := W^.Which[W^.List^.Focused];
  W^.List^.Rows := nil; W^.Rows := nil; W^.Names := nil; W^.Which := nil; W^.Btns := nil;
  Dispose(W, Done);
end;

function CodeChoose(H: Pointer; Lines: PCollector; At: LongInt): LongInt;
var
  T: TText absolute H;
  Names, Rows: TShorts;
  I, Now_, Wide: Integer;
  S, E: ShortString;
begin
  Result := -1;
  if Unknown(H) then Exit;
  T.Tick;
  if not T.Code.ListOk then
  begin
    T.Code.WantList;
    if not T.Wait(@T.Code.ListOk) then
    begin
      { an engine that does not answer has nothing to say about the language }
      if not Unknown(H) then Fail_(Tr('This takes too long', 'Это занимает слишком много времени'));
      Exit;
    end;
  end;
  if T.Code.List = nil then begin Fail_(Tr('Nothing is defined in this file', 'В этом файле ничего не определено')); Exit end;
  Wide := Min_(72, Desktop^.Size.X - 2);
  Now_ := 0;
  Rows := nil; Names := nil;
  SetLength(Rows, Length(T.Code.List));
  SetLength(Names, Length(T.Code.List));
  for I := 0 to High(T.Code.List) do
    with T.Code.List[I] do
    begin
      if Line < Lines^.Count then Names[I] := NameIn(Lines^.At(Line), Name) else Names[I] := Name;
      E := KindName(Kind);
      while Length(E) < 11 do E := E + ' ';
      S := Num(Line + 1);
      while Length(S) < 6 do S := ' ' + S;
      E := E + S;
      S := '';
      while (Length(S) < Depth * 2) and (Length(S) < 16) do S := S + ' ';
      S := S + Cut(Names[I], Wide - 9 - Length(E) - Length(S));
      while Length(S) + Length(E) < Wide - 8 do S := S + ' ';
      Rows[I] := S + E;
      if Line <= At then Now_ := I;
    end;
  I := PickRow(Tr(' Definitions ', ' Определения '), Tr('~G~o', '~П~ерейти'), Tr('Type a part of a name. Enter goes there', 'Введите часть имени. Enter - перейти'), Wide, Names, Rows, Now_, hcPrograms);
  if I >= 0 then Result := T.Code.List[I].Line;
end;

{ ---- pieces and comments ---- }

function CodeMore(H: Pointer; var X0, Y0, X1, Y1: LongInt): Boolean;
var
  T: TText absolute H;
  P: TPiece;
  A, B, C, D: Integer;
begin
  Result := False;
  if Unknown(H) then Exit;
  P.X0 := X0; P.Y0 := Y0; P.X1 := X1; P.Y1 := Y1;
  { a choice that was made in another way begins anew }
  if (T.Pieces <> nil) and ((T.PieceRev <> T.Rev) or (CompareByte(T.Pieces[High(T.Pieces)], P, SizeOf(P)) <> 0)) then T.Pieces := nil;
  if T.Pieces = nil then begin SetLength(T.Pieces, 1); T.Pieces[0] := P; T.PieceRev := T.Rev end;
  T.Code.AskAround(Y0, X0, Y1, X1);
  if not T.Wait(@T.Code.Around) then Exit;
  T.Code.Got(A, B, C, D);
  if (A = Y0) and (B = X0) and (C = Y1) and (D = X1) then Exit;
  P.Y0 := A; P.X0 := B; P.Y1 := C; P.X1 := D;
  SetLength(T.Pieces, Length(T.Pieces) + 1);
  T.Pieces[High(T.Pieces)] := P;
  X0 := P.X0; Y0 := P.Y0; X1 := P.X1; Y1 := P.Y1;
  Result := True;
end;

function CodeLess(H: Pointer; var X0, Y0, X1, Y1: LongInt): Boolean;
var
  T: TText absolute H;
  P: TPiece;
begin
  Result := False;
  if H = nil then Exit;
  P.X0 := X0; P.Y0 := Y0; P.X1 := X1; P.Y1 := Y1;
  if (Length(T.Pieces) < 2) or (T.PieceRev <> T.Rev) or (CompareByte(T.Pieces[High(T.Pieces)], P, SizeOf(P)) <> 0) then Exit;
  SetLength(T.Pieces, High(T.Pieces));
  P := T.Pieces[High(T.Pieces)];
  X0 := P.X0; Y0 := P.Y0; X1 := P.X1; Y1 := P.Y1;
  Result := True;
end;

function CodeComment(H: Pointer; Old, New_: PCollection): Boolean;
var
  T: TText absolute H;
  L: TStrings_;
  I: Integer;
  P: PString;
  S: ShortString;
begin
  Result := False;
  if (H <> nil) and not T.Code.Asked then T.Wait(@T.Code.Known);
  if Unknown(H) then Exit;
  if T.Code.Mark = '' then begin Fail_(Tr('There are no comments in this language', 'В этом языке нет комментариев')); Exit end;
  L := nil;
  SetLength(L, Old^.Count);
  for I := 0 to High(L) do
  begin
    P := Old^.At(I);
    if P <> nil then L[I] := P^;
  end;
  ToggleComment(L, T.Code.Mark, T.Code.MarkEnd);
  for I := 0 to High(L) do
    if Length(L[I]) > 254 then begin Fail_(Tr('A line would become too long', 'Строка стала бы слишком длинной')); Exit end;
  for I := 0 to High(L) do begin S := L[I]; New_^.Insert(NewStr(S)) end;
  Result := True;
end;

end.
