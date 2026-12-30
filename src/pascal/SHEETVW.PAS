{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - Excel files in the terminal interface
//
//  F3 on a workbook shows its sheets as a grid of cells. They are read, found
//  and copied, not changed. The cursor, what is chosen and the cells themselves
//  are in dngsheet.pas; the GUI uses it in the same way and has the same keys,
//  so whatever changes here should change in dngsheets.inc too.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit SheetVw;
{$MODE OBJFPC}{$H+}

interface

{ F3 or F4 on a workbook. False: it is to be shown like any other file }
function  CM_Sheet(AFP: Pointer; const Name: ShortString): Boolean;


implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, dngfs, dngwin, dngtext, dngtool, dngmail, dngpdf, dngsheet, Objects, Advance, DnHelp, Drivers, Views, Dialogs, DnApp,
  DnMessages, Commands, FlPanelX, DnPlat, DnUtil, TagMeta, ToolWin, MailView;

const
  hsSheetGo = 157;
  hsSheetFind = 154;                     { what was looked for in documents }

type
  TColAt = record N, X, W: Integer end;    { a column on the screen; W with the line at its end }

  PSheetView = ^TSheetView;
  TSheetView = object(TView)
    Bar: PScrollBar;
    BarBusy: Boolean;
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    Pd: TPdfDoc;
    Bk: TBook;                           { nil until the file has been read }
    Problem: AnsiString;
    Full, Moved: Boolean;                { columns as wide as their contents; the cursor must be seen }
    About: array[0..3] of ShortString;   { about the cell under the cursor }
    AboutN, FirstTab: Integer;
    Co: array of TColAt;
    Tabs: array of TColAt;
    constructor Init(var R: TRect; ABar: PScrollBar);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    function  RowsHere: Integer;         { of cells, without the heading }
    function  NumW: Integer;
    function  ColW(C: Integer): Integer;
    procedure Tell;
    procedure See;
    procedure Columns_;
    function  RowOf(Y: Integer): Integer;
    procedure DrawCells(R: Integer; var B: TDrawBuffer);
    procedure DrawTabs(var B: TDrawBuffer);
    procedure DrawRow(Y: Integer; var B: TDrawBuffer);
    procedure Follow;
    procedure Sheets;
    procedure Find(Next_: Boolean);
    procedure CopyCells;
    procedure Leave;
    procedure Key(K: Word; M: Byte);
  end;

  PSheetDlg = ^TSheetDlg;
  TSheetDlg = object(TToolWin)
    View: PSheetView;
    procedure Make; virtual;
    procedure Poll; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

function Min_(A, B: Integer): Integer;
begin
  if A < B then Result := A else Result := B;
end;

{ ---- the window ---- }

procedure TSheetDlg.Make;
var
  R: TRect;
  B: PScrollBar;
begin
  R.Assign(Size.X - 2, 1, Size.X - 1, Size.Y - 2);
  B := New(PScrollBar, Init(R));
  Insert(B);
  B^.GrowMode := gfGrowLoX or gfGrowHiX or gfGrowHiY;
  R.Assign(1, 1, Size.X - 2, Size.Y - 1);
  View := New(PSheetView, Init(R, B));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TSheetDlg.Poll;
begin
  View^.Poll;
end;

constructor TSheetView.Init(var R: TRect; ABar: PScrollBar);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  EventMask := EventMask or evBroadcast;
  HelpCtx := hcSheet;
  Bar := ABar; BarBusy := False;
  Line := ''; Bad := False; Problem := '';
  Pd := nil; Bk := nil; Full := False; Moved := True; AboutN := 1; FirstTab := 0; Co := nil; Tabs := nil;
end;

destructor TSheetView.Done;
begin
  FreeAndNil(Bk); FreeAndNil(Pd);
  Line := ''; Problem := ''; Co := nil; Tabs := nil;
  inherited Done;
end;

function TSheetView.GetPalette: PPalette;
const
  { the same as in PDFVIEW.PAS }
  P: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @P;
end;

procedure TSheetView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

{ ---- where things are ---- }

{ The letters, the cells, the sheets and what is said about the cell }
function TSheetView.RowsHere: Integer;
begin
  Result := Size.Y - 2 - AboutN - Bk.Heads;
  if Result < 1 then Result := 1;
end;

function TSheetView.NumW: Integer;
begin
  Result := Length(Num(Bk.Rows)) + 2;
  if Result < 5 then Result := 5;
end;

function TSheetView.ColW(C: Integer): Integer;
var
  Most: Integer;
begin
  Most := 24;
  if Full then Most := Size.X - NumW - 3;
  if Most > 60 then Most := 60;
  Result := Bk.Wide(C, 3, Most) + 3;
end;

procedure TSheetView.See;
var
  I, X: Integer;
begin
  with Bk do
  begin
    if Row >= Heads then
    begin
      if Row < Top then Top := Row;
      if Row >= Top + RowsHere then Top := Row - RowsHere + 1;
    end;
    if Col < Left then Left := Col;
    repeat
      X := NumW;
      for I := Left to Col do Inc(X, ColW(I));
      if (X <= Size.X) or (Left >= Col) then Break;
      Inc(Left);
    until False;
  end;
end;

procedure TSheetView.Columns_;
var
  I, X: Integer;
begin
  with Bk do
  begin
    if Top > Rows - RowsHere then Top := Rows - RowsHere;
    if Top < Heads then Top := Heads;
    if Left > Cols - 1 then Left := Cols - 1;
    if Left < 0 then Left := 0;
    Co := nil;
    I := Left; X := NumW;
    while (X < Size.X) and (I < Cols) do
    begin
      SetLength(Co, Length(Co) + 1);
      Co[High(Co)].N := I; Co[High(Co)].X := X; Co[High(Co)].W := ColW(I);
      Inc(X, ColW(I)); Inc(I);
    end;
  end;
end;

{ The row of cells in line Y of the window, or -1 }
function TSheetView.RowOf(Y: Integer): Integer;
begin
  Result := Y - 1;
  if (Result < 0) or (Y >= Size.Y - 1 - AboutN) then Exit(-1);
  if Result >= Bk.Heads then Result := Bk.Top + Result - Bk.Heads;
  if Result > Bk.Rows - 1 then Result := -1;
end;

{ Finds the words for the last lines: they grow with what there is to say }
procedure TSheetView.Tell;
var
  I_: TCellInfo;
  S, T: AnsiString;
  N, K: Integer;
begin
  for N := 0 to High(About) do About[N] := '';
  AboutN := 1;
  if (Bk.S[Bk.Cur].Rows = 0) or (Bk.S[Bk.Cur].Cols = 0) then Exit;
  S := Bk.Where + '  ';
  if Bk.Several then
  begin
    About[0] := Cut(S + Bk.Sums(T8('cells', 'ячеек'), T8('sum', 'сумма')), Size.X - 2);
    Exit;
  end;
  I_ := Bk.Info;
  S := S + I_.Text;
  if (I_.Formula <> '') and (I_.Formula <> I_.Text) then S := S + '   ' + I_.Formula;
  if I_.Note <> '' then S := S + '   ' + T8('Note: ', 'Примечание: ') + I_.Note;
  if I_.Link <> '' then S := S + '   ' + T8('Enter opens ', 'Enter - открыть ') + I_.Link;
  S := OneLine(S);
  N := 0;
  repeat
    if N = High(About) then begin About[N] := Cut(S, Size.X - 2); Inc(N); Break end;
    K := Size.X - 2;
    if Chars(S, Length(S)) <= K then begin About[N] := ToDos(S); Inc(N); Break end;
    { at a space, if there is one }
    T := Copy(S, 1, AtCol(S, K));
    K := Length(T);
    while (K > Length(T) div 2) and (T[K] <> ' ') do Dec(K);
    if T[K] <> ' ' then K := Length(T);
    About[N] := ToDos(Copy(S, 1, K));
    S := TrimLeft(Copy(S, K + 1, MaxInt));
    Inc(N);
  until False;
  { a small window is for the cells }
  if N > Size.Y div 4 then N := Size.Y div 4;
  if N < 1 then N := 1;
  AboutN := N;
end;

{ ---- drawing ---- }

{ Row R of the sheet, -1 for nothing }
procedure TSheetView.DrawCells(R: Integer; var B: TDrawBuffer);
var
  J, K, W, X, X2, Room, Skip: Integer;
  C, C2: Byte;
  P: PGridCell;
  M: TCells;
  Ch: TCells;
  S: ShortString;

  function ColX(N: Integer): Integer;
  var
    I: Integer;
  begin
    ColX := NumW;
    for I := N to Bk.Left - 1 do Dec(Result, ColW(I));
    for I := Bk.Left to N - 1 do Inc(Result, ColW(I));
  end;

  { Text from column X0 on, which may be left of the cells, in Len columns }
  procedure Letters(Q: PGridCell; X0, Len: Integer);
  var
    N: Integer;
    T: AnsiString;
  begin
    if X0 + Len > W then Len := W - X0;
    if Len < 1 then Exit;
    T := Q^.Text;
    N := Chars(T, Length(T));
    C2 := C;
    if Q^.Link then C2 := GetColor(7)
    else if Q^.Bold or (R < Bk.Heads) then
      { bold is white, unless the paper is }
      if (C shr 4) and 7 = 7 then C2 := C and $F0 else C2 := C or $0F;
    if N > Len then
    begin
      Skip := 0;
      if X0 < NumW then begin Skip := NumW - X0; T := Copy(T, 1 + AtCol(T, Skip), MaxInt); Dec(Len, Skip); Inc(X0, Skip) end;
      if Len < 1 then Exit;
      S := Cut(T, Len);
    end
    else begin
      if Q^.Align = 'r' then Inc(X0, Len - N) else if Q^.Align = 'c' then Inc(X0, (Len - N) div 2);
      if X0 < NumW then begin T := Copy(T, 1 + AtCol(T, NumW - X0), MaxInt); X0 := NumW end;
      S := Cut(T, 250);
    end;
    Put(B, X0, W - X0, S, C2);
    if Q^.Note and (X0 + StrCells(S) < W) then Put(B, X0 + StrCells(S), 1, '*', GetColor(7));
  end;

begin
  W := Size.X;
  C := GetColor(5);
  MoveChar(B, ' ', C, W);
  if R < 0 then Exit;
  Ch := Bk.Chosen;
  C2 := GetColor(8);
  if (R >= Ch.R0) and (R <= Ch.R1) then C2 := GetColor(10);
  MoveChar(B, ' ', C2, NumW - 1);
  S := Num(R + 1);
  Put(B, NumW - 2 - Length(S), Length(S), S, C2);
  for J := 0 to High(Co) do Put(B, Co[J].X + Co[J].W - 1, 1, #179, GetColor(8));
  for J := 0 to High(Co) do
  begin
    P := Bk.Cell(R, Co[J].N);
    if Bk.Merge(R, Co[J].N, M) then
    begin
      if (J > 0) and (Co[J].N > M.C0) then Continue;
      X := ColX(M.C0); X2 := ColX(M.C1 + 1) - 1;
      K := X;
      if K < NumW then K := NumW;
      if X2 > K then MoveChar(B[K], ' ', C, Min_(X2, W) - K);
      { in the first of its rows that is on the screen }
      P := Bk.Cell(M.R0, M.C0);
      if (P <> nil) and ((R = M.R0) or (R = Bk.Top)) then Letters(P, X + 1, X2 - X - 1);
      Continue;
    end;
    if (P <> nil) and (P^.Text <> '') then
    begin
      Room := Co[J].W - 1;
      if P^.Align = 'l' then
      begin
        { a long text goes on over empty cells }
        K := J + 1;
        while (Room < Chars(P^.Text, Length(P^.Text)) + 2) and (K <= High(Co)) and Bk.Free_(R, Co[K].N) do
        begin
          MoveChar(B[Co[J].X + Room], ' ', C, 1);
          Inc(Room, Co[K].W);
          Inc(K);
        end;
      end;
      Letters(P, Co[J].X + 1, Room - 1);
    end
    else if J = 0 then
    begin
      { a text that begins left of the window }
      P := Bk.Before(R, Co[0].N);
      if P = nil then Continue;
      X := ColX(P^.Col) + 1;
      X2 := X + Chars(P^.Text, Length(P^.Text));
      if X2 <= NumW then Continue;
      Room := Co[0].X + Co[0].W - 1; K := 1;
      while (Room < X2 + 1) and (K <= High(Co)) and Bk.Free_(R, Co[K].N) do
      begin
        MoveChar(B[Room], ' ', C, 1);
        Room := Co[K].X + Co[K].W - 1;
        Inc(K);
      end;
      Letters(P, X, Room - X);
    end;
  end;
  { what is chosen, and the cursor, which covers all of a merged cell }
  Bk.Merge(Bk.Row, Bk.Col, M);
  for J := 0 to High(Co) do
  begin
    K := 0;
    if (R >= Ch.R0) and (R <= Ch.R1) and (Co[J].N >= Ch.C0) and (Co[J].N <= Ch.C1) then K := 10;
    if (R = Bk.Row) and (Co[J].N = Bk.Col) then K := 6;
    X2 := Co[J].X + Co[J].W - 1;
    if (R >= M.R0) and (R <= M.R1) and (Co[J].N >= M.C0) and (Co[J].N <= M.C1) then
    begin
      K := 6;
      if Co[J].N < M.C1 then Inc(X2);
    end;
    if K > 0 then MoveChar(B[Co[J].X], #0, GetColor(K), Min_(X2, W) - Co[J].X);
  end;
end;

{ The names of the sheets, the one that is shown is always among them }
procedure TSheetView.DrawTabs(var B: TDrawBuffer);
var
  I, X, W: Integer;
  S: ShortString;

  function Size_(N: Integer): Integer;
  begin
    Size_ := Chars(Bk.S[N].Name, Length(Bk.S[N].Name)) + 3;
    if Size_ > 25 then Size_ := 25;
  end;

begin
  W := Size.X;
  MoveChar(B, #196, GetColor(8), W);
  Tabs := nil;
  if FirstTab > Bk.Cur then FirstTab := Bk.Cur;
  repeat
    X := 1;
    for I := FirstTab to Bk.Cur do if not Bk.S[I].Hidden or (I = Bk.Cur) then Inc(X, Size_(I));
    if (X < W) or (FirstTab >= Bk.Cur) then Break;
    Inc(FirstTab);
  until False;
  X := 1;
  for I := FirstTab to High(Bk.S) do
  begin
    if Bk.S[I].Hidden and (I <> Bk.Cur) then Continue;
    if X >= W - 3 then begin Put(B, W - 1, 1, #16, GetColor(7)); Break end;
    S := ' ' + Cut(Bk.S[I].Name, 22) + ' ';
    if I = Bk.Cur then Put(B, X, W - X, S, GetColor(6)) else Put(B, X, W - X, S, GetColor(5));
    SetLength(Tabs, Length(Tabs) + 1);
    Tabs[High(Tabs)].N := I; Tabs[High(Tabs)].X := X; Tabs[High(Tabs)].W := StrCells(S);
    Inc(X, Size_(I));
  end;
end;

procedure TSheetView.DrawRow(Y: Integer; var B: TDrawBuffer);
var
  I, W: Integer;
  C: Byte;
  S: ShortString;
  Ch: TCells;
begin
  W := Size.X;
  if Bk = nil then
  begin
    MoveChar(B, ' ', GetColor(5), W);
    if Y = 1 then Put(B, 2, W - 4, Tr('Opening...', 'Открывается...'), GetColor(5));
    Exit;
  end;
  if Y >= Size.Y - AboutN then
  begin
    I := Y - Size.Y + AboutN;
    MoveChar(B, ' ', GetColor(1), W);
    if (Line <> '') and (I = 0) then
    begin
      C := GetColor(1);
      if Bad then C := GetColor(3);
      Put(B, 1, W - 2, Cut(Line, W - 2), C);
    end
    else if Line = '' then Put(B, 1, W - 2, About[I], GetColor(2));
    Exit;
  end;
  if Y = Size.Y - AboutN - 1 then begin DrawTabs(B); Exit end;
  if (Bk.S[Bk.Cur].Rows = 0) or (Bk.S[Bk.Cur].Cols = 0) then
  begin
    MoveChar(B, ' ', GetColor(5), W);
    if Y = 1 then
      if Bk.S[Bk.Cur].Chart then Put(B, 2, W - 4, Tr('This sheet is a chart, which cannot be shown here', 'На этом листе диаграмма, показать её здесь нельзя'), GetColor(5))
      else Put(B, 2, W - 4, Tr('This sheet is empty', 'Этот лист пуст'), GetColor(5));
    Exit;
  end;
  if Y > 0 then begin DrawCells(RowOf(Y), B); Exit end;
  { the letters }
  Ch := Bk.Chosen;
  MoveChar(B, ' ', GetColor(8), W);
  for I := 0 to High(Co) do
  begin
    C := GetColor(8);
    if (Co[I].N >= Ch.C0) and (Co[I].N <= Ch.C1) then
    begin
      C := GetColor(10);
      MoveChar(B[Co[I].X], ' ', C, Min_(Co[I].X + Co[I].W - 1, W) - Co[I].X);
    end;
    S := ColName(Co[I].N);
    if Co[I].X + (Co[I].W - 1 - Length(S)) div 2 < W then Put(B, Co[I].X + (Co[I].W - 1 - Length(S)) div 2, W - Co[I].X, S, C);
  end;
end;

procedure TSheetView.Draw;
var
  B: TDrawBuffer;
  Y, V, N, S: Integer;
begin
  if Pd = nil then begin inherited Draw; Exit end;
  V := 0; N := 0; S := 1;
  if Bk <> nil then
  begin
    U8On;
    Tell;
    if Moved then See;
    Moved := False;
    Columns_;
    if Bk.Heads > 0 then Bk.Need(0, Bk.Left, Bk.Top + RowsHere, Length(Co) + 1) else Bk.Need(Bk.Top, Bk.Left, RowsHere, Length(Co) + 1);
    V := Bk.Top - Bk.Heads; S := RowsHere - 1; N := Bk.Rows - Bk.Heads - RowsHere;
    U8Off;
  end;
  HideCursor;
  for Y := 0 to Size.Y - 1 do
  begin
    U8On; DrawRow(Y, B); U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  BarBusy := True;
  if N < 0 then N := 0;
  if V > N then N := V;
  if S < 1 then S := 1;
  Bar^.SetParams(V, 0, N, S, 1);
  BarBusy := False;
end;

{ ---- what it can do ---- }

procedure TSheetView.Follow;
var
  L, Why: AnsiString;
begin
  L := Bk.Info.Link;
  if L = '' then begin Say(T8('This cell has no link', 'В этой ячейке нет ссылки')); Exit end;
  if L[1] = '#' then
  begin
    if not Bk.GoRef(Copy(L, 2, MaxInt)) then Say(T8('This link leads nowhere: ', 'Эта ссылка никуда не ведёт: ') + Copy(L, 2, MaxInt), True);
    Exit;
  end;
  if Pos('mailto:', LowerCase(L)) = 1 then
  begin
    PlatClipboardSet(Copy(L, 8, MaxInt));
    Say(T8('Copied the address ', 'Скопирован адрес ') + Copy(L, 8, MaxInt));
    Exit;
  end;
  if PdfMayGo(L) then OpenWeb(L, Why)
  else Why := T8('Links of this kind do not work here: ', 'Такие ссылки здесь не открываются: ') + L;
  if Why <> '' then Say(Why, True);
end;

procedure TSheetView.Sheets;
var
  Rows_: TShorts;
  W: PToolDlg;
  I, H: Integer;
  S, T: ShortString;
  C: Word;
begin
  Rows_ := nil;
  SetLength(Rows_, Length(Bk.S));
  for I := 0 to High(Bk.S) do
  begin
    S := Cut(Bk.S[I].Name, 40);
    if Bk.S[I].Hidden then S := S + Tr(' (hidden)', ' (скрыт)');
    T := Many(Bk.S[I].Rows, 'row', 'rows', 'строк');
    while StrCells(S) + Length(T) < 60 do S := S + ' ';
    Rows_[I] := S + T;
  end;
  U8Off;
  H := Length(Rows_) + 7;
  if H < 12 then H := 12;
  if H > Desktop^.Size.Y - 2 then H := Desktop^.Size.Y - 2;
  W := New(PToolDlg, Init(Tr(' Sheets ', ' Листы '), 68, H, '', Tr('Enter goes there', 'Enter - перейти')));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := hcSheet;
  W^.Button(Tr('~G~o', '~П~ерейти'), tcGoto, bfDefault);
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.List^.Fill(Rows_, Bk.Cur);
  W^.List^.Select;
  C := Desktop^.ExecView(W);
  I := W^.List^.Focused;
  W^.List^.Rows := nil;
  Dispose(W, Done);
  U8On;
  if C = tcGoto then Bk.ToSheet(I);
end;

procedure TSheetView.Find(Next_: Boolean);
var
  S: AnsiString;
  Was: Integer;
begin
  if not Next_ or (Bk.Find = '') then
  begin
    S := Bk.Find;
    if not AskLine(Tr('Find in all sheets', 'Поиск по всем листам'), Tr('~F~ind', '~Н~айти'), S, hsSheetFind) or (S = '') then Exit;
    Bk.Find := S;
  end;
  Was := Bk.Cur;
  if not Bk.Look(False) then Say('"' + Bk.Find + '" - ' + T8('not found', 'не найдено'))
  else if Was <> Bk.Cur then Say(T8('Found in ', 'Найдено на листе ') + Bk.S[Bk.Cur].Name);
end;

procedure TSheetView.CopyCells;
var
  L: AnsiString;
  N: Integer;
begin
  L := Bk.Copied(N);
  if N = 0 then begin Say(T8('Not copied: ', 'Не скопировано: ') + Pd.Err, True); Exit end;
  PlatClipboardSet(L);
  Say(T8('Copied ', 'Скопировано: ') + Bk.Where);
end;

procedure TSheetView.Leave;
begin
  U8Off;
  PSheetDlg(Owner)^.EndModal(cmCancel);
  U8On;
end;

procedure TSheetView.Key(K: Word; M: Byte);
var
  S: AnsiString;
  Sh: Boolean;
begin
  Say('');
  if Bk = nil then begin if (K = kkEsc) or (K = kkF10) then Leave; Exit end;
  Sh := M and kmShift <> 0;
  Moved := True;
  if (K = kkF1) and (M = kmAlt) then begin Sheets; Exit end;
  if M and kmCtrl <> 0 then
    case K of
      Ord('F'): begin K := kkF7; M := 0; Sh := False end;
      Ord('L'), Ord('G'):
        begin
          S := '';
          if AskLine(Tr('Go to', 'Перейти'), Tr('~B~12, B2:D9 or a sheet', '~B~12, B2:D9 или лист'), S, hsSheetGo) and (Trim(S) <> '') then
            if not Bk.GoRef(S) then Say(T8('There is no such cell or sheet', 'Такой ячейки или листа нет'), True);
          Exit;
        end;
      Ord('C'), kkIns: begin CopyCells; Exit end;
      Ord('A'): begin Bk.ChooseAll; Moved := False; Exit end;
      kkPgDn: begin Bk.NextSheet(1); Exit end;
      kkPgUp: begin Bk.NextSheet(-1); Exit end;
      kkUp: begin Bk.Jump(-1, 0, Sh); Exit end;
      kkDown: begin Bk.Jump(1, 0, Sh); Exit end;
      kkLeft: begin Bk.Jump(0, -1, Sh); Exit end;
      kkRight: begin Bk.Jump(0, 1, Sh); Exit end;
      kkHome: begin Bk.GoTo_(Bk.Heads, 0, Sh); Exit end;
      kkEnd: begin Bk.GoTo_(Bk.Rows - 1, Bk.Cols - 1, Sh); Exit end;
    end;
  case K of
    kkEsc: if Bk.Several then Bk.GoTo_(Bk.Row, Bk.Col, False) else Leave;
    kkF10, kkF3: Leave;
    kkUp: Bk.Step(-1, 0, Sh);
    kkDown: Bk.Step(1, 0, Sh);
    kkLeft: Bk.Step(0, -1, Sh);
    kkRight: Bk.Step(0, 1, Sh);
    kkPgUp: Bk.GoTo_(Bk.Row - RowsHere, Bk.Col, Sh);
    kkPgDn: Bk.GoTo_(Bk.Row + RowsHere, Bk.Col, Sh);
    kkHome: Bk.GoTo_(Bk.Row, 0, Sh);
    kkEnd: Bk.GoTo_(Bk.Row, Bk.Cols - 1, Sh);
    kkTab: if Sh then Bk.NextSheet(-1) else Bk.NextSheet(1);
    kkEnter: Follow;
    kkF2, kkF4: Say(T8('Excel files can be read here, but not changed', 'Файлы Excel здесь можно читать, но не менять'));
    kkF7: Find(Sh);
    kkF8:
      begin
        Full := not Full;
        if Full then Say(T8('Columns as wide as what is in them', 'Столбцы по ширине содержимого'))
        else Say(T8('Narrow columns, so that more of them fit', 'Узкие столбцы, их помещается больше'));
      end;
  end;
end;

{ ---- events ---- }

procedure TSheetView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  P: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N: Integer;

  { The cell at P }
  procedure Point(Choose: Boolean);
  var
    I, R, C: Integer;
  begin
    if P.Y < 1 then R := Bk.Top - 1 else R := RowOf(P.Y);
    if R < 0 then if P.Y < 1 then R := 0 else R := Bk.Top + RowsHere;
    C := Bk.Left;
    for I := 0 to High(Co) do if P.X >= Co[I].X then C := Co[I].N;
    if Choose and (P.X < NumW) and (C > 0) then Dec(C);
    if Choose and (P.X >= Size.X) then Inc(C);
    Bk.GoTo_(R, C, Choose);
    Moved := Choose;
  end;

begin
  inherited HandleEvent(Event);
  if Pd = nil then Exit;
  case Event.What of
    evBroadcast:
      if (Event.Command = cmScrollBarChanged) and (Event.InfoPtr = Bar) and not BarBusy and (Bk <> nil) then
      begin
        Bk.Top := Bar^.Value + Bk.Heads;
        DrawView;
      end;
    evCommand:
      if (Event.Command > cmMailKeys) and (Event.Command <= cmMailLast) then
      begin
        { clicked in the bottom line }
        N := Event.Command - cmMailKeys;
        ClearEvent(Event);
        U8On;
        case N of
          1..12: Key(kkF1 + N - 1, 0);
          14: Key(kkF1, kmAlt);
          18: Key(Ord('A'), kmCtrl);
          19: Key(kkEsc, 0);
          20: Key(kkEnter, 0);
          21: Key(Ord('L'), kmCtrl);
          25: Key(Ord('C'), kmCtrl);
          26: Key(kkTab, 0);
        end;
        U8Off;
        DrawView;
      end;
    evKeyDown:
      begin
        E := Event;
        U8On;
        K := KeyOf(E, M, Ch);
        { help and leaving dn belong to the program }
        if (E.KeyCode = kbAltX) or (E.KeyCode = kbF1) or ((K = 0) and (Ch = '')) then begin U8Off; Exit end;
        ClearEvent(Event);
        if K <> 0 then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, P);
        if (Bk = nil) or (P.Y >= Size.Y - AboutN) then begin ClearEvent(Event); Exit end;
        U8On;
        Say('');
        if P.Y = Size.Y - AboutN - 1 then
        begin
          for N := 0 to High(Tabs) do if (P.X >= Tabs[N].X) and (P.X < Tabs[N].X + Tabs[N].W) then begin Bk.ToSheet(Tabs[N].N); Break end;
        end
        else begin
          Point(False);
          if E.Double and (Bk.Info.Link <> '') then Follow
          else begin
            U8Off;
            DrawView;
            while MouseEvent(Event, evMouseMove + evMouseAuto) do
            begin
              MakeLocal(Event.Where, P);
              U8On; Point(True); U8Off;
              DrawView;
            end;
            U8On;
          end;
        end;
        U8Off;
        ClearEvent(Event);
        DrawView;
      end;
  end;
end;

{ What came from the engine since the last time }
procedure TSheetView.Poll;
var
  What: TPdfWhat;
  Good: Boolean;
  R: RawByteString;
begin
  if Pd = nil then Exit;
  U8On;
  if Bk = nil then
  begin
    if Pd.Poll(What, Good, R) then
    begin
      if Good and (Pd.Sheets > 0) then
      begin
        Bk := TBook.Create(Pd);
        if not Bk.Load then begin FreeAndNil(Bk); Good := False; R := Pd.Err end;
      end
      else if Good then begin Good := False; R := T8('this is not a workbook', 'это не книга Excel') end;
      if not Good then begin Problem := R; Leave end;
      U8Off;
      DrawView;
      Exit;
    end;
  end
  else if Pd.Gone then
  begin
    Problem := T8('The reader stopped. The file may be damaged.', 'Чтение прервано. Возможно, файл повреждён.');
    Leave;
  end;
  U8Off;
end;

function CM_Sheet(AFP: Pointer; const Name: ShortString): Boolean;
var
  W: PSheetDlg;
  F: AnsiString;
begin
  Result := True;
  U8On; F := FullPath(FromPanel(Name), ''); U8Off;
  W := PSheetDlg(ToolWith(TypeOf(TSheetDlg), F));
  if W <> nil then begin W^.Select; Exit end;
  W := New(PSheetDlg, Init);
  W^.Again(F, 0);
  ShowTool(W, AFP);
end;

function TSheetDlg.Doc: AnsiString;
begin
  Result := '';
  if View^.Pd <> nil then Result := View^.Pd.Path;
end;

procedure TSheetDlg.Again(const ADoc: AnsiString; APlace: LongInt);
var
  T: ShortString;
begin
  if not PdfHere or not Exists(ADoc) then begin Missing := True; Exit end;
  U8On;
  with View^ do begin Pd := TPdfDoc.Create; Pd.Open(ADoc); T := Cut(NameOf(Pd.Path), 60) end;
  U8Off;
  Named(T);
end;

procedure TSheetDlg.Bye;
var
  S, F: ShortString;
begin
  U8On;
  S := ToDos(View^.Problem); F := ToPanel(Doc);
  U8Off;
  if S = '' then Exit;
  if View^.Bk <> nil then begin Fail_(S); Exit end;
  { its bytes can still be looked at }
  Fail_(Tr('Shown as plain bytes: ', 'Показан как обычный файл: ') + S);
  ShowPlain(F, False);
end;

const
  RSheetDlg: TStreamRec = (
    ObjType: 3391;
    VmtLink: TypeOf(TSheetDlg);
    Load:    @TSheetDlg.Load;
    Store:   @TSheetDlg.Store
  );

initialization
  RegisterType(RSheetDlg);
end.