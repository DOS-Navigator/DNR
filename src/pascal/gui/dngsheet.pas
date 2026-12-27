{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - workbooks
//
//  What is the same in both interfaces: the sheets of an Excel file, the
//  cursor, the chosen cells, finding, and the part of the cells that is near
//  the screen. The cells come from the document engine, see dngpdf.pas and
//  tools/bundle/office/src/sheets.rs. Sheets, rows and columns count from 0.
//
/////////////////////////////////////////////////////////////////////////}
unit dngsheet;
{$MODE OBJFPC}{$H+}

interface

uses dngpdf;

type
  TSheetInfo = record
    Name: AnsiString;
    Rows, Cols: Integer;
    Hidden, Chart: Boolean;
    Heads: Integer;                      { 1: the first row says what the columns are, and stays in sight }
    Wide: array of Integer;              { characters that a column needs; 0 = nothing is in it }
    Known: Boolean;                      { Wide has been read }
    Row, Col, Top, Left: Integer;        { where one was in it }
  end;

  TGridCell = record
    Row, Col: Integer;
    Align: Char;                         { l r c }
    Bold, Italic, Formula, Note, Link: Boolean;
    Fore, Back: LongInt;                 { RRGGBB, or -1 }
    Text: AnsiString;
  end;
  PGridCell = ^TGridCell;

  TCells = record R0, C0, R1, C1: Integer end;

  { All there is to say about one cell }
  TCellInfo = record Text, Formula, Link, Note: AnsiString end;

  TBook = class
  private
    BTop, BLeft, BRows, BCols, BSheet: Integer;      { the block that is here }
    Cells: array of TGridCell;
    Place: array of Integer;             { of the block: 1 + the number of the cell }
    Merged: array of TCells;
    InfoAt: TCells;
    Info_: TCellInfo;
    SumAt: TCells;
    Sum_: AnsiString;
    function  AskNums(const A: array of AnsiString; out A0, A1, A2: Integer): Boolean;
  public
    Doc: TPdfDoc;                        { belongs to whoever made it }
    S: array of TSheetInfo;
    Cur: Integer;                        { the sheet }
    Row, Col: Integer;                   { the cursor }
    FromRow, FromCol: Integer;           { where choosing began; the same place when nothing is chosen }
    Top, Left: Integer;                  { the first ones on the screen, below the heading }
    Find: AnsiString;

    constructor Create(ADoc: TPdfDoc);
    function  Load: Boolean;
    function  Rows: Integer;             { of this sheet, at least 1 }
    function  Cols: Integer;
    function  Heads: Integer;
    { Characters for a column, from Least to Most }
    function  Wide(C, Least, Most: Integer): Integer;

    procedure ToSheet(N: Integer);
    { Another one that is not hidden }
    procedure NextSheet(Dir: Integer);
    procedure GoTo_(R, C: Integer; Choose: Boolean);
    procedure Step(DR, DC: Integer; Choose: Boolean);
    { To the end of the cells that belong together }
    procedure Jump(DR, DC: Integer; Choose: Boolean);
    procedure ChooseAll;
    function  Chosen: TCells;
    function  Several: Boolean;          { more than one cell is chosen }

    { Before drawing: these are on the screen }
    procedure Need(R, C, NR, NC: Integer);
    function  Cell(R, C: Integer): PGridCell;                { nil: nothing is there }
    { The cells that R, C is one with }
    function  Merge(R, C: Integer; out M: TCells): Boolean;
    { The cell left of C whose text may reach into it }
    function  Before(R, C: Integer): PGridCell;
    { May the text of R, C - 1 go on in R, C ? }
    function  Free_(R, C: Integer): Boolean;

    function  Info: TCellInfo;           { of the cell under the cursor }
    { "12 cells, sum 345"; Words: "cells", "sum" }
    function  Sums(const Cells_, Sum: AnsiString): AnsiString;
    { "B12", "B2:D9", "12", "Sheet2!B12" or the name of a sheet }
    function  GoRef(const X: AnsiString): Boolean;
    function  Look(Back: Boolean): Boolean;
    function  Copied(out N: Integer): AnsiString;
    function  Where: AnsiString;         { "B12", or "B2:D9" }
  end;

function ColName(C: Integer): AnsiString;
function CellName(R, C: Integer): AnsiString;

implementation

uses
  SysUtils, dngfs;

function ColName(C: Integer): AnsiString;
begin
  Result := '';
  repeat
    Result := Chr(65 + C mod 26) + Result;
    C := C div 26 - 1;
  until C < 0;
end;

function CellName(R, C: Integer): AnsiString;
begin
  Result := ColName(C) + IntToStr(R + 1);
end;

{ A number and what follows it }
function Num(var X: AnsiString): Integer;
var
  I: Integer;
begin
  I := Pos(' ', X);
  if I = 0 then I := Length(X) + 1;
  Result := StrToIntDef(Copy(X, 1, I - 1), 0);
  Delete(X, 1, I);
end;

function Word_(var X: AnsiString): AnsiString;
var
  I: Integer;
begin
  I := Pos(' ', X);
  if I = 0 then I := Length(X) + 1;
  Result := Copy(X, 1, I - 1);
  Delete(X, 1, I);
end;

function Limit(N, Low, High_: Integer): Integer;
begin
  Result := N;
  if Result > High_ then Result := High_;
  if Result < Low then Result := Low;
end;

constructor TBook.Create(ADoc: TPdfDoc);
begin
  inherited Create;
  Doc := ADoc;
  BSheet := -1;
  InfoAt.R0 := -1; SumAt.R0 := -1;
end;

function TBook.Load: Boolean;
var
  R: RawByteString;
  P, N: Integer;
  L, F: AnsiString;
begin
  S := nil;
  if not Doc.Ask(['sheets'], R) then Exit(False);
  P := 1; N := 0;
  while P <= Length(R) do
  begin
    L := NextLine(R, P);
    if L = '' then Continue;
    SetLength(S, N + 1);
    S[N] := Default(TSheetInfo);
    S[N].Rows := Num(L); S[N].Cols := Num(L);
    F := Word_(L);
    S[N].Hidden := Pos('h', F) > 0; S[N].Chart := Pos('c', F) > 0; S[N].Heads := Ord(Pos('t', F) > 0);
    S[N].Row := S[N].Heads;
    S[N].Top := S[N].Heads;
    S[N].Name := L;
    Inc(N);
  end;
  Result := N > 0;
  if not Result then Exit;
  { the first one that can be seen }
  P := 0;
  while (P < N - 1) and S[P].Hidden do Inc(P);
  if S[P].Hidden then P := 0;
  Cur := P;
  Row := S[P].Row; Col := 0; FromRow := Row; FromCol := 0;
  Top := S[P].Top; Left := 0;
end;

function TBook.Rows: Integer;
begin
  Result := S[Cur].Rows;
  if Result < 1 then Result := 1;
end;

function TBook.Cols: Integer;
begin
  Result := S[Cur].Cols;
  if Result < 1 then Result := 1;
end;

function TBook.Heads: Integer;
begin
  Result := S[Cur].Heads;
end;

function TBook.Wide(C, Least, Most: Integer): Integer;
var
  R: RawByteString;
  L: AnsiString;
  N: Integer;
begin
  with S[Cur] do
  begin
    if not Known then
    begin
      Known := True;
      if Doc.Ask(['widths', IntToStr(Cur)], R) then
      begin
        L := R; N := 0;
        SetLength(Wide, Cols);
        while (L <> '') and (N < Cols) do begin Wide[N] := Num(L); Inc(N) end;
      end;
    end;
    Result := 0;
    if (C >= 0) and (C <= High(Wide)) then Result := Wide[C];
  end;
  if Result = 0 then Result := 8;
  Result := Limit(Result, Least, Most);
end;

procedure TBook.ToSheet(N: Integer);
begin
  if (N < 0) or (N > High(S)) or (N = Cur) then Exit;
  S[Cur].Row := Row; S[Cur].Col := Col; S[Cur].Top := Top; S[Cur].Left := Left;
  Cur := N;
  Row := S[N].Row; Col := S[N].Col; Top := S[N].Top; Left := S[N].Left;
  FromRow := Row; FromCol := Col;
end;

procedure TBook.NextSheet(Dir: Integer);
var
  I, N: Integer;
begin
  N := Cur;
  for I := 1 to Length(S) do
  begin
    N := (N + Dir + Length(S)) mod Length(S);
    if not S[N].Hidden then Break;
  end;
  if not S[N].Hidden then ToSheet(N);
end;

procedure TBook.GoTo_(R, C: Integer; Choose: Boolean);
begin
  Row := Limit(R, 0, Rows - 1);
  Col := Limit(C, 0, Cols - 1);
  if not Choose then begin FromRow := Row; FromCol := Col end;
end;

procedure TBook.Step(DR, DC: Integer; Choose: Boolean);
var
  R, C: Integer;
  M: TCells;
begin
  R := Row + DR; C := Col + DC;
  { cells that are one are passed in one step }
  if not Choose and Merge(Row, Col, M) then
  begin
    if DR = 1 then R := M.R1 + 1 else if DR = -1 then R := M.R0 - 1;
    if DC = 1 then C := M.C1 + 1 else if DC = -1 then C := M.C0 - 1;
    if (DR = 1) and (R > Rows - 1) or (DC = 1) and (C > Cols - 1) then Exit;
  end;
  GoTo_(R, C, Choose);
end;

function TBook.AskNums(const A: array of AnsiString; out A0, A1, A2: Integer): Boolean;
var
  R: RawByteString;
  L: AnsiString;
begin
  A0 := 0; A1 := 0; A2 := 0;
  if not Doc.Ask(A, R) or (R = '') or (R[1] = 'n') then Exit(False);
  L := R;
  A0 := Num(L); A1 := Num(L); A2 := Num(L);
  Result := True;
end;

procedure TBook.Jump(DR, DC: Integer; Choose: Boolean);
var
  R, C, X: Integer;
begin
  if AskNums(['edge', IntToStr(Cur), IntToStr(Row), IntToStr(Col), IntToStr(DR), IntToStr(DC)], R, C, X) then GoTo_(R, C, Choose);
end;

procedure TBook.ChooseAll;
begin
  FromRow := 0; FromCol := 0;
  Row := Rows - 1; Col := Cols - 1;
end;

function TBook.Chosen: TCells;
begin
  if Row < FromRow then begin Result.R0 := Row; Result.R1 := FromRow end else begin Result.R0 := FromRow; Result.R1 := Row end;
  if Col < FromCol then begin Result.C0 := Col; Result.C1 := FromCol end else begin Result.C0 := FromCol; Result.C1 := Col end;
end;

function TBook.Several: Boolean;
begin
  Result := (Row <> FromRow) or (Col <> FromCol);
end;

{ ---- the cells near the screen ---- }

procedure TBook.Need(R, C, NR, NC: Integer);
var
  A: RawByteString;
  L, F: AnsiString;
  P, N: Integer;
  X: TGridCell;
begin
  if R + NR > Rows then NR := Rows - R;
  if C + NC > Cols then NC := Cols - C;
  if (BSheet = Cur) and (R >= BTop) and (C >= BLeft) and (R + NR <= BTop + BRows) and (C + NC <= BLeft + BCols) then Exit;
  { and as much again around it, for scrolling }
  BTop := R - NR; BLeft := C - 8;
  if BTop < 0 then BTop := 0;
  if BLeft < 0 then BLeft := 0;
  BRows := R + NR * 2 - BTop; BCols := C + NC + 8 - BLeft;
  if BTop + BRows > Rows then BRows := Rows - BTop;
  if BLeft + BCols > Cols then BCols := Cols - BLeft;
  BSheet := Cur;
  Cells := nil; Merged := nil; Place := nil;
  SetLength(Place, BRows * BCols);
  if not Doc.Ask(['cells', IntToStr(Cur), IntToStr(BTop), IntToStr(BLeft), IntToStr(BRows), IntToStr(BCols)], A) then Exit;
  P := 1; N := 0;
  while P <= Length(A) do
  begin
    L := NextLine(A, P);
    if Copy(L, 1, 2) = 'm ' then
    begin
      Delete(L, 1, 2);
      SetLength(Merged, Length(Merged) + 1);
      with Merged[High(Merged)] do begin R0 := Num(L); C0 := Num(L); R1 := Num(L); C1 := Num(L) end;
      Continue;
    end;
    X := Default(TGridCell);
    X.Row := Num(L); X.Col := Num(L);
    F := Word_(L);
    X.Align := 'l';
    if F <> '' then X.Align := F[1];
    X.Bold := Pos('b', F) > 0; X.Italic := Pos('i', F) > 0; X.Formula := Pos('f', F) > 0;
    X.Note := Pos('n', F) > 0; X.Link := Pos('u', F) > 0;
    X.Fore := StrToIntDef('$' + Word_(L), -1); X.Back := StrToIntDef('$' + Word_(L), -1);
    X.Text := L;
    if N = Length(Cells) then SetLength(Cells, N * 2 + 64);
    Cells[N] := X;
    Inc(N);
    if (X.Row >= BTop) and (X.Row < BTop + BRows) and (X.Col >= BLeft) and (X.Col < BLeft + BCols) then
      Place[(X.Row - BTop) * BCols + X.Col - BLeft] := N;
  end;
  SetLength(Cells, N);
end;

function TBook.Cell(R, C: Integer): PGridCell;
var
  I: Integer;
begin
  Result := nil;
  if BSheet <> Cur then Exit;
  if (R >= BTop) and (R < BTop + BRows) and (C >= BLeft) and (C < BLeft + BCols) then
  begin
    I := Place[(R - BTop) * BCols + C - BLeft];
    if I > 0 then Result := @Cells[I - 1];
    Exit;
  end;
  { the start of merged cells, or of a long text }
  for I := 0 to High(Cells) do if (Cells[I].Row = R) and (Cells[I].Col = C) then Exit(@Cells[I]);
end;

function TBook.Merge(R, C: Integer; out M: TCells): Boolean;
var
  I: Integer;
begin
  Result := False;
  M.R0 := R; M.R1 := R; M.C0 := C; M.C1 := C;
  if BSheet <> Cur then Exit;
  for I := 0 to High(Merged) do
    with Merged[I] do
      if (R >= R0) and (R <= R1) and (C >= C0) and (C <= C1) then begin M := Merged[I]; Exit(True) end;
end;

function TBook.Free_(R, C: Integer): Boolean;
var
  M: TCells;
  X: PGridCell;
begin
  X := Cell(R, C);
  Result := ((X = nil) or (X^.Text = '')) and not Merge(R, C, M);
end;

function TBook.Before(R, C: Integer): PGridCell;
var
  I: Integer;
  M: TCells;
begin
  Result := nil;
  if (C = 0) or not Free_(R, C) then Exit;
  I := C - 1;
  while I >= 0 do
  begin
    Result := Cell(R, I);
    if (Result <> nil) and (Result^.Text <> '') then
    begin
      if (Result^.Align <> 'l') or Merge(R, I, M) then Result := nil;
      Exit;
    end;
    { far away there is only the one cell that the engine has sent along }
    if I < BLeft then Break;
    Dec(I);
  end;
  Result := nil;
  for I := 0 to High(Cells) do
    if (Cells[I].Row = R) and (Cells[I].Col < BLeft) and (Cells[I].Align = 'l') and not Merge(R, Cells[I].Col, M) then Exit(@Cells[I]);
end;

{ ---- about the cells ---- }

function TBook.Info: TCellInfo;
var
  R: RawByteString;
  L, K: AnsiString;
  P: Integer;
  M: TCells;
begin
  if (InfoAt.R0 = Row) and (InfoAt.C0 = Col) and (InfoAt.R1 = Cur) then Exit(Info_);
  InfoAt.R0 := Row; InfoAt.C0 := Col; InfoAt.R1 := Cur;
  Info_ := Default(TCellInfo);
  Merge(Row, Col, M);
  if Doc.Ask(['cell', IntToStr(Cur), IntToStr(M.R0), IntToStr(M.C0)], R) then
  begin
    P := 1;
    while P <= Length(R) do
    begin
      L := NextLine(R, P);
      K := Word_(L);
      case K of
        'text': Info_.Text := L;
        'formula': Info_.Formula := L;
        'link': Info_.Link := L;
        'note': Info_.Note := L;
      end;
    end;
  end;
  Result := Info_;
end;

function TBook.Sums(const Cells_, Sum: AnsiString): AnsiString;
var
  R: RawByteString;
  L: AnsiString;
  N, K: Integer;
  C: TCells;
begin
  C := Chosen;
  if CompareByte(C, SumAt, SizeOf(C)) = 0 then Exit(Sum_);
  SumAt := C;
  Sum_ := '';
  if Several and Doc.Ask(['sum', IntToStr(Cur), IntToStr(C.R0), IntToStr(C.C0), IntToStr(C.R1), IntToStr(C.C1)], R) then
  begin
    L := R;
    N := Num(L); K := Num(L);
    Sum_ := IntToStr(N) + ' ' + Cells_;
    if K > 0 then Sum_ := Sum_ + ', ' + Sum + ' ' + L;
  end;
  Result := Sum_;
end;

function TBook.Where: AnsiString;
var
  C: TCells;
begin
  C := Chosen;
  Result := CellName(C.R0, C.C0);
  if Several then Result := Result + ':' + CellName(C.R1, C.C1);
end;

function TBook.GoRef(const X: AnsiString): Boolean;
var
  T, N: AnsiString;
  I, Sh, R0, C0, R1, C1: Integer;

  { "B12", "B" or "12"; -1 is what is not named }
  function One(P: AnsiString; out R, C: Integer): Boolean;
  var
    I: Integer;
  begin
    P := UpperCase(StringReplace(Trim(P), '$', '', [rfReplaceAll]));
    R := -1; C := -1;
    I := 1;
    while (I <= Length(P)) and (P[I] in ['A'..'Z']) do begin C := (C + 1) * 26 + Ord(P[I]) - 65; Inc(I) end;
    if I > 4 then Exit(False);
    if I <= Length(P) then
    begin
      R := StrToIntDef(Copy(P, I, 9), 0) - 1;
      if R < 0 then Exit(False);
    end;
    One := P <> '';
  end;

  function SheetOf(P: AnsiString): Integer;
  var
    K: Integer;
  begin
    P := Trim(P);
    if (Length(P) > 1) and (P[1] = '''') and (P[Length(P)] = '''') then
      P := StringReplace(Copy(P, 2, Length(P) - 2), '''''', '''', [rfReplaceAll]);
    for K := 0 to High(S) do if LowerU(S[K].Name) = LowerU(P) then Exit(K);
    SheetOf := -1;
  end;

begin
  Result := False;
  T := Trim(X);
  if T = '' then Exit;
  Sh := SheetOf(T);
  if Sh >= 0 then begin ToSheet(Sh); Exit(True) end;
  Sh := Cur;
  I := LastDelimiter('!', T);
  if I > 0 then
  begin
    Sh := SheetOf(Copy(T, 1, I - 1));
    if Sh < 0 then Exit;
    Delete(T, 1, I);
  end;
  I := Pos(':', T);
  N := '';
  if I > 0 then begin N := Copy(T, I + 1, MaxInt); SetLength(T, I - 1) end;
  if not One(T, R0, C0) then Exit;
  R1 := R0; C1 := C0;
  if (N <> '') and not One(N, R1, C1) then Exit;
  if (R0 >= S[Sh].Rows) and (R0 > 0) or (C0 >= S[Sh].Cols) and (C0 > 0) then Exit;
  ToSheet(Sh);
  if N = '' then
  begin
    { only a row or a column: the other one stays }
    if R0 < 0 then R0 := Row;
    if C0 < 0 then C0 := Col;
    GoTo_(R0, C0, False);
  end
  else begin
    if C1 < 0 then C1 := Cols - 1;
    if R1 < 0 then R1 := Rows - 1;
    GoTo_(R0, C0, False);
    GoTo_(R1, C1, True);
  end;
  Result := True;
end;

function TBook.Look(Back: Boolean): Boolean;
var
  Sh, R, C: Integer;
begin
  if Find = '' then Exit(False);
  Result := AskNums(['look', IntToStr(Cur), IntToStr(Row), IntToStr(Col), IntToStr(Ord(Back)), Find], Sh, R, C);
  if not Result then Exit;
  ToSheet(Sh);
  GoTo_(R, C, False);
end;

function TBook.Copied(out N: Integer): AnsiString;
var
  R: RawByteString;
  C: TCells;
begin
  C := Chosen;
  N := (C.R1 - C.R0 + 1) * (C.C1 - C.C0 + 1);
  Result := '';
  if Doc.Ask(['copy', IntToStr(Cur), IntToStr(C.R0), IntToStr(C.C0), IntToStr(C.R1), IntToStr(C.C1)], R) then
    Result := StringReplace(R, #10, LineEnding, [rfReplaceAll])
  else N := 0;
end;

end.
