{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - PDF, Word and PowerPoint in the terminal interface
//
//  F3 on a PDF reads it, F4 shows its pages as a list where they are marked,
//  moved, turned and deleted like files in a panel. A terminal shows no
//  pictures, so reading is about the text: in lines as long as the window, or
//  where it stands on the page (F8). The work is done by TPdfDoc in dngpdf; the
//  GUI uses it in the same way and has the same keys, so whatever changes here
//  should change in dngpages.inc too. Pages that were made of a Word or
//  PowerPoint file are read and copied, not changed. Excel files are shown by
//  SHEETVW.PAS.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit PdfView;
{$MODE OBJFPC}{$H+}

interface

{ F3 or F4 on a PDF or an Office file. False: it is to be shown like any other file }
function  CM_Pdf(AFP: Pointer; const Name: ShortString; Edit: Boolean): Boolean;
{ The files that are chosen in the panel, in one new document }
procedure CM_PdfJoin(AFP: Pointer);


implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, dngfs, dngwin, dngtext, dngtool, dngjob, dngmail, dngpdf, Objects, Advance, DnHelp, Drivers, Views, Dialogs, DnApp,
  DnMessages, Commands, FlPanelX, Drives, DnPlat, DnUtil, TagMeta, ToolWin, MailView, SheetVw;

const
  hsPdfFind = 154;
  hsPdfPages = 155;
  hsPdfFile = 156;

  LineMost = 100;                        { longer lines are hard to read }

type
  TPlace = record Page, Row: Integer end;
  TPageText = record Have: Boolean; Lay: TWebPage end;
  { a part of a match that is in one line }
  THit = record No, Line, Col, Len: Integer end;

  PPdfView = ^TPdfView;
  TPdfView = object(TView)
    Bar: PScrollBar;
    BarBusy: Boolean;
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    Dir, Other, SaveTo: AnsiString;      { where files go and come from }
    Pd: TPdfDoc;
    Ready, NeedPw, WrongPw, Over: Boolean;
    Problem: AnsiString;
    Discard: Boolean;
    PageWas: LongInt;                    { where it was when dn ended }
    Heads: TPdfHeads;
    Txt: array of TPageText;
    TxtW: Integer;
    { reading: a page has a row with its number, its lines and an empty one }
    At_: TPlace;
    Left_, Wide: Integer;
    Printed: Boolean;
    LkPage, LkAt: Integer;
    Look: AnsiString;
    HitPage, HitAt, HitN: Integer;
    Hits: array of THit;
    Hist: array of TPlace;
    HistAt: Integer;
    { the list of pages }
    Mark: array of Boolean;
    Cur, Top: Integer;
    constructor Init(var R: TRect; ABar: PScrollBar);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    function  Name_: AnsiString;
    function  BodyRows: Integer;
    procedure Opened;
    function  Page(I: Integer): Boolean;
    function  RowsOf(I: Integer): Integer;
    function  RowAt(P, L: Integer): Integer;
    procedure DrawRow(Y: Integer; var B: TDrawBuffer);
    procedure DrawText(P, R: Integer; var B: TDrawBuffer);
    procedure DrawPage(I: Integer; var B: TDrawBuffer);
    procedure DrawLine_(var B: TDrawBuffer);
    procedure Scroll(N: Integer);
    procedure Show_(P, L: Integer);
    procedure Go(N: Integer; Remember: Boolean);
    procedure Back(Way: Integer);
    procedure NextLink(Way: Integer);
    procedure Follow;
    procedure Locate;
    procedure Find(Next_: Boolean);
    procedure Contents;
    procedure CopyPage;
    procedure Layout_;
    function  Chosen_: TPages;
    function  PagesText(const L: TPages): AnsiString;
    function  MayEdit: Boolean;
    procedure Changed(const Note: AnsiString);
    procedure Arrange(const L: TPages; To_: Integer; const Note: AnsiString);
    procedure Turn(Degrees: Integer);
    procedure AddFile(const F: AnsiString);
    procedure MarkPages(On_: Boolean);
    procedure MovePages;
    procedure CopyOut;
    procedure AsPdf;
    function  NoEdit: Boolean;
    procedure Undo(Again: Boolean);
    function  AskFile(const ATitle, AButton: ShortString; const Was: AnsiString; Own: Boolean; out F: AnsiString): Boolean;
    function  SaveAs(Copy_: Boolean): Boolean;
    function  Save: Boolean;
    procedure Leave;
    procedure Key(K: Word; M: Byte);
    procedure PagesKey(K: Word; M: Byte);
  end;

  PPdfDlg = ^TPdfDlg;
  TPdfDlg = object(TToolWin)
    View: PPdfView;
    procedure Make; virtual;
    procedure Poll; virtual;
    function  MayGo(Quit: Boolean): Boolean; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    function  Place: LongInt; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

{ Something that has to be seen. Between U8On and U8Off }
procedure Wrong(const S: ShortString);
begin
  U8Off; Fail_(S); U8On;
end;

{ ---- the window ---- }

procedure TPdfDlg.Make;
var
  R: TRect;
  B: PScrollBar;
begin
  R.Assign(Size.X - 2, 1, Size.X - 1, Size.Y - 2);
  B := New(PScrollBar, Init(R));
  Insert(B);
  B^.GrowMode := gfGrowLoX or gfGrowHiX or gfGrowHiY;
  R.Assign(1, 1, Size.X - 2, Size.Y - 1);
  View := New(PPdfView, Init(R, B));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TPdfDlg.Poll;
begin
  View^.Poll;
end;

constructor TPdfView.Init(var R: TRect; ABar: PScrollBar);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  EventMask := EventMask or evBroadcast;
  HelpCtx := hcPdfRead;
  Bar := ABar; BarBusy := False;
  Line := ''; Bad := False; Dir := ''; Other := ''; SaveTo := ''; Problem := ''; Look := '';
  Pd := nil; Ready := False; NeedPw := False; WrongPw := False; Over := False; Discard := False;
  Heads := nil; Txt := nil; TxtW := 0;
  At_.Page := 0; At_.Row := 0; Left_ := 0; Wide := 0; Printed := False;
  LkPage := -1; LkAt := -1; HitPage := -1; HitAt := 0; HitN := 0; Hits := nil; Hist := nil; HistAt := 0;
  Mark := nil; Cur := 0; Top := 0; PageWas := 0;
end;

destructor TPdfView.Done;
begin
  FreeAndNil(Pd);
  Line := ''; Dir := ''; Other := ''; SaveTo := ''; Problem := ''; Look := '';
  Heads := nil; Txt := nil; Hits := nil; Hist := nil; Mark := nil;
  inherited Done;
end;

function TPdfView.GetPalette: PPalette;
const
  { the same as in MAILVIEW.PAS: 1 the window, 2..4 labels, 5 text and list, 6 the cursor,
    7 marked and links, 8 what is quoted, 9 a field, 10 selected in it }
  P: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @P;
end;

procedure TPdfView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

function TPdfView.Name_: AnsiString;
begin
  if Pd.Path = '' then Result := T8('New document', 'Новый документ') else Result := NameOf(Pd.Path);
end;

{ The last row of the window tells where one is }
function TPdfView.BodyRows: Integer;
begin
  Result := Size.Y - 1;
  if Result < 1 then Result := 1;
end;

procedure TPdfView.Opened;
begin
  Ready := True;
  SetLength(Mark, Pd.Pages);
  Heads := Pd.Outline;
  { F4 asks for what is not possible here, but reading is }
  if Pd.Office and Over then begin Over := False; NoEdit end;
end;

{ ---- the text of the pages ---- }

{ Fetches the text of a page when it is not here yet. False: the engine is gone }
function TPdfView.Page(I: Integer): Boolean;
var
  W: Integer;
  R: RawByteString;
begin
  W := Size.X - 2;
  if W > LineMost then W := LineMost;
  if (W <> TxtW) or (Length(Txt) <> Pd.Pages) then begin Txt := nil; TxtW := W; SetLength(Txt, Pd.Pages); Hits := nil end;
  Result := (I >= 0) and (I <= High(Txt));
  if not Result or Txt[I].Have then Exit;
  Txt[I].Have := True;
  if Pd.Ask(['text', IntToStr(I + 1), IntToStr(W), IntToStr(Ord(Printed))], R) then Txt[I].Lay := ParseWeb(R);
end;

function TPdfView.RowsOf(I: Integer): Integer;
begin
  Result := 3;
  if Page(I) and (Length(Txt[I].Lay.Lines) > 1) then Result := Length(Txt[I].Lay.Lines) + 2;
end;

{ The row of the window where line L of page P is, or -1 }
function TPdfView.RowAt(P, L: Integer): Integer;
var
  I: Integer;
begin
  if (P < At_.Page) or (P = At_.Page) and (L + 1 < At_.Row) then Exit(-1);
  I := At_.Page; Result := -At_.Row;
  while (I < P) and (Result < BodyRows) do begin Inc(Result, RowsOf(I)); Inc(I) end;
  Inc(Result, L + 1);
  if (I < P) or (Result >= BodyRows) then Result := -1;
end;

procedure TPdfView.Scroll(N: Integer);
var
  Most: Integer;
begin
  with At_ do
  begin
    Inc(Row, N);
    if Page >= Pd.Pages then begin Page := Pd.Pages - 1; Row := MaxInt div 2 end;
    while (Row < 0) and (Page > 0) do begin Dec(Page); Inc(Row, RowsOf(Page)) end;
    while (Page < Pd.Pages - 1) and (Row >= RowsOf(Page)) do begin Dec(Row, RowsOf(Page)); Inc(Page) end;
    if Page = Pd.Pages - 1 then
    begin
      Most := RowsOf(Page) - BodyRows;
      if Row > Most then Row := Most;
    end;
    if Row < 0 then Row := 0;
  end;
end;

procedure TPdfView.Show_(P, L: Integer);
var
  R: Integer;
begin
  R := RowAt(P, L);
  if (R >= 0) and (R < BodyRows - 1) then Exit;
  At_.Page := P; At_.Row := L + 1;
  Scroll(-(BodyRows div 3));
end;

procedure TPdfView.Go(N: Integer; Remember: Boolean);
begin
  if N > Pd.Pages - 1 then N := Pd.Pages - 1;
  if N < 0 then N := 0;
  if Remember then
  begin
    SetLength(Hist, HistAt + 2);
    Hist[HistAt] := At_;
    Inc(HistAt);
  end;
  At_.Page := N; At_.Row := 0;
  if Remember then Hist[HistAt] := At_;
end;

procedure TPdfView.Back(Way: Integer);
begin
  if (HistAt + Way < 0) or (HistAt + Way > High(Hist)) then
  begin
    if Way < 0 then Say(T8('This is where you began. Esc closes the document.', 'Здесь вы начали. Esc закрывает документ.'))
    else Say(T8('There is no next place', 'Дальше ничего нет'));
    Exit;
  end;
  Hist[HistAt] := At_;
  Inc(HistAt, Way);
  At_ := Hist[HistAt];
  Scroll(0);
end;

procedure TPdfView.Layout_;
var
  P: Integer;
begin
  Printed := not Printed;
  P := At_.Page;
  Txt := nil; Hits := nil; Left_ := 0; LkPage := -1;
  Go(P, False);
  if HitPage >= 0 then Locate;
  if Printed then Say(T8('Every word where it stands on the page', 'Слова стоят так же, как на странице'))
  else Say(T8('Lines as long as the window', 'Строки по ширине окна'));
end;

procedure TPdfView.CopyPage;
var
  R: RawByteString;
  P, N: Integer;
begin
  if not Pd.Ask(['select', IntToStr(At_.Page + 1), '0', '0', '99999', '99999', '0'], R) then
  begin Say(T8('Not copied: ', 'Не скопировано: ') + Pd.Err, True); Exit end;
  P := 1;
  N := StrToIntDef(NextLine(R, P), 0);
  ParseBoxes(R, P, N);
  R := Copy(R, P, MaxInt);
  if Trim(R) = '' then
  begin Say(T8('This page has no text. It may be a picture.', 'На этой странице нет текста. Возможно, это картинка.')); Exit end;
  PlatClipboardSet(StringReplace(R, #10, LineEnding, [rfReplaceAll]));
  Say(T8('Copied the text of page ', 'Скопирован текст страницы ') + IntToStr(At_.Page + 1));
end;

{ ---- links and contents ---- }

procedure TPdfView.NextLink(Way: Integer);
var
  P, K: Integer;
  T0: QWord;

  function Links: Integer;
  begin
    Result := 0;
    if Page(P) then Result := Length(Txt[P].Lay.Links);
  end;

  { on the side of the window where one comes from }
  function Passed: Boolean;
  var
    L: Integer;
  begin
    L := Txt[P].Lay.Links[K].Line;
    if RowAt(P, L) >= 0 then Exit(False);
    Result := (P < At_.Page) or (P = At_.Page) and (L + 1 < At_.Row);
    if Way < 0 then Result := not Result;
  end;

begin
  P := LkPage; K := LkAt;
  if (P < 0) or (K >= Links) or (RowAt(P, Txt[P].Lay.Links[K].Line) < 0) then
  begin
    P := At_.Page; K := -1;
    if Way < 0 then
    begin
      while (P < Pd.Pages - 1) and (RowAt(P + 1, -1) >= 0) do Inc(P);
      K := Links;
    end;
  end;
  T0 := NowMs;
  repeat
    Inc(K, Way);
    if (K >= 0) and (K < Links) then begin if Passed then Continue else Break end;
    Inc(P, Way);
    if (P < 0) or (P >= Pd.Pages) or Pd.Gone or (NowMs - T0 > 700) then
    begin Say(T8('There are no more links near here', 'Рядом больше нет ссылок')); Exit end;
    if Way > 0 then K := -1 else K := Links;
  until False;
  LkPage := P; LkAt := K;
  Show_(P, Txt[P].Lay.Links[K].Line);
end;

procedure TPdfView.Follow;
var
  U, Why: AnsiString;
  N, I: Integer;
begin
  if (LkPage < 0) or not Page(LkPage) or (LkAt > High(Txt[LkPage].Lay.Links)) then
  begin Say(T8('Choose a link first with Tab', 'Сначала выберите ссылку: Tab')); Exit end;
  U := Txt[LkPage].Lay.Links[LkAt].Url;
  if (U <> '') and (U[1] = '#') then
  begin
    I := Pos(' ', U);
    if I = 0 then I := Length(U) + 1;
    N := StrToIntDef(Copy(U, 2, I - 2), 0);
    if (N > 0) and (N <= Pd.Pages) then begin Go(N - 1, True); LkPage := -1 end;
  end
  else if Pos('mailto:', LowerCase(U)) = 1 then
  begin
    PlatClipboardSet(Copy(U, 8, MaxInt));
    Say(T8('Copied the address ', 'Скопирован адрес ') + Copy(U, 8, MaxInt));
  end
  else begin
    if PdfMayGo(U) then OpenWeb(U, Why)
    else Why := T8('Links of this kind do not work here: ', 'Такие ссылки здесь не открываются: ') + U;
    if Why <> '' then Say(Why, True);
  end;
end;

procedure TPdfView.Contents;
var
  Rows: TShorts;
  W: PToolDlg;
  I, H, Now_: Integer;
  S, T: ShortString;
  C: Word;
begin
  if Heads = nil then begin Say(T8('This document has no table of contents', 'В документе нет оглавления')); Exit end;
  Rows := nil; Now_ := 0;
  SetLength(Rows, Length(Heads));
  for I := 0 to High(Heads) do
  begin
    S := '';
    while (Length(S) < Heads[I].Level * 2) and (Length(S) < 16) do S := S + ' ';
    S := S + Cut(Heads[I].Title, 52 - Length(S));
    T := '';
    if Heads[I].Page > 0 then T := Num(Heads[I].Page);
    while StrCells(S) + Length(T) < 60 do S := S + ' ';
    Rows[I] := S + T;
    H := At_.Page;
    if Over then H := Cur;
    if (Heads[I].Page > 0) and (Heads[I].Page <= H + 1) then Now_ := I;
  end;
  U8Off;
  H := Length(Rows) + 7;
  if H < 12 then H := 12;
  if H > Desktop^.Size.Y - 2 then H := Desktop^.Size.Y - 2;
  W := New(PToolDlg, Init(Tr(' Contents ', ' Оглавление '), 68, H, '', Tr('Enter goes there', 'Enter - перейти')));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := hcPdfRead;
  W^.Button(Tr('~G~o', '~П~ерейти'), tcGoto, bfDefault);
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.List^.Fill(Rows, Now_);
  W^.List^.Select;
  C := Desktop^.ExecView(W);
  I := W^.List^.Focused;
  W^.List^.Rows := nil;
  Dispose(W, Done);
  U8On;
  if (C <> tcGoto) or (I < 0) or (I > High(Heads)) then Exit;
  if Heads[I].Page < 1 then Say(T8('This line leads nowhere', 'Эта строка никуда не ведёт'))
  else if Over then Cur := Heads[I].Page - 1
  else Go(Heads[I].Page - 1, True);
end;

{ ---- finding ---- }

{ The engine told the page. Where on it is found again here, because it knows nothing of these lines }
procedure TPdfView.Locate;
var
  T, N: UnicodeString;
  L, C: array of Integer;
  I, K, J, Count: Integer;

  procedure Put_(Ch: UnicodeChar; ALine, ACol: Integer);
  begin
    if Ch < ' ' then Ch := ' ';
    { how many spaces there are says nothing }
    if (Ch = ' ') and ((Count = 0) or (T[Count] = ' ')) then Exit;
    if Count = Length(T) then
    begin
      SetLength(T, Count * 2 + 256); SetLength(L, Length(T) + 1); SetLength(C, Length(T) + 1);
    end;
    Inc(Count);
    T[Count] := Ch; L[Count] := ALine; C[Count] := ACol;
  end;

  procedure Squeeze(const S: AnsiString; ALine: Integer);
  var
    W: UnicodeString;
    X: Integer;
  begin
    W := UTF8Decode(LowerU(S));
    for X := 1 to Length(W) do Put_(W[X], ALine, X - 1);
  end;

begin
  Hits := nil; HitN := 0;
  if (HitPage < 0) or (Look = '') or not Page(HitPage) then Exit;
  T := ''; L := nil; C := nil; Count := 0;
  Squeeze(Look, 0);
  while (Count > 0) and (T[Count] = ' ') do Dec(Count);
  N := Copy(T, 1, Count);
  if N = '' then Exit;
  Count := 0;
  for I := 0 to High(Txt[HitPage].Lay.Lines) do
  begin
    Squeeze(Txt[HitPage].Lay.Lines[I].Text, I);
    Put_(' ', I, 0);
  end;
  K := 1;
  while K + Length(N) - 1 <= Count do
  begin
    if (T[K] <> N[1]) or (CompareWord(T[K], N[1], Length(N)) <> 0) then begin Inc(K); Continue end;
    for I := K to K + Length(N) - 1 do
    begin
      J := High(Hits);
      if (I = K) or (Hits[J].Line <> L[I]) then
      begin
        Inc(J);
        SetLength(Hits, J + 1);
        Hits[J].No := HitN; Hits[J].Line := L[I]; Hits[J].Col := C[I];
      end;
      if C[I] >= Hits[J].Col then Hits[J].Len := C[I] - Hits[J].Col + 1;
    end;
    Inc(HitN);
    Inc(K, Length(N));
  end;
end;

procedure TPdfView.Find(Next_: Boolean);
var
  R: RawByteString;
  L: AnsiString;
  From, Left, N, P: Integer;
  Stop: Boolean;

  procedure See;
  var
    I: Integer;
  begin
    if HitN < 2 then Say(T8('Found on page ', 'Найдено на странице ') + IntToStr(HitPage + 1));
    for I := 0 to High(Hits) do if Hits[I].No = HitAt then begin Show_(HitPage, Hits[I].Line); Exit end;
    Go(HitPage, False);
  end;

begin
  if Look = '' then Exit;
  if Next_ and (HitPage >= 0) and (HitAt < HitN - 1) then begin Inc(HitAt); See; Exit end;
  From := At_.Page;
  if Next_ and (HitPage >= 0) then From := (HitPage + 1) mod Pd.Pages;
  Left := Pd.Pages;
  HitPage := -1; Hits := nil; HitN := 0;
  repeat
    if not Pd.Ask(['find', IntToStr(From + 1), '1', IntToStr(Left), Look], R) then
    begin Say(T8('Not found: ', 'Не найдено: ') + Pd.Err, True); Exit end;
    P := 1;
    L := NextLine(R, P);
    N := StrToIntDef(Copy(L, 6, 9), 0) - 1;
    if Pos('page ', L) = 1 then
    begin
      HitPage := N; HitAt := 0;
      Locate;
      See;
      Exit;
    end;
    if Pos('more ', L) <> 1 then Break;
    Dec(Left, (N - From + Pd.Pages) mod Pd.Pages);
    From := N;
    Say(T8('Looking at page ', 'Просматривается страница ') + IntToStr(N + 1) + T8('. Esc stops.', '. Esc - остановить.'));
    U8Off; DrawView; Stop := EscPressed; U8On;
    if Stop then begin Say(T8('Stopped', 'Остановлено')); Exit end;
  until Left <= 0;
  Say('"' + Look + '" - ' + T8('not found', 'не найдено'));
end;

{ ---- drawing ---- }

procedure TPdfView.DrawText(P, R: Integer; var B: TDrawBuffer);
var
  W, I, X, X2, Off: Integer;
  C, C2: Byte;
  S: ShortString;

  procedure Mark_(From, Len: Integer; Color: Byte);
  begin
    X := 1 + From - Left_; X2 := X + Len;
    if X < 1 then X := 1;
    if X2 > W - 1 then X2 := W - 1;
    if X2 > X then MoveChar(B[X], #0, Color, X2 - X);
  end;

begin
  W := Size.X;
  C := GetColor(5);
  MoveChar(B, ' ', C, W);
  if P >= Pd.Pages then Exit;
  if R = 0 then
  begin
    MoveChar(B, #196, GetColor(8), W);
    Put(B, 2, 12, ' ' + Num(P + 1) + ' ', GetColor(8));
    Exit;
  end;
  if not Page(P) then Exit;
  Dec(R);
  with Txt[P].Lay do
  begin
    if Lines = nil then
    begin
      if R = 0 then
        Put(B, 1, W - 2, Tr('This page has no text, it may be a picture. The window of dn shows it: dn --gui',
                            'Здесь нет текста, возможно, это картинка. Её покажет окно dn: dn --gui'), GetColor(8));
      Exit;
    end;
    if R > High(Lines) then Exit;
    with Lines[R] do
    begin
      I := Chars(Text, Length(Text));
      if I > Wide then Wide := I;
      Off := 1;
      if Left_ > 0 then Off := 1 + AtCol(Text, Left_);
      PutLong(B, 1, W - 2, Copy(Text, Off, MaxInt), C);
      if I - Left_ > W - 2 then Put(B, W - 1, 1, #16, GetColor(7));
      for I := 0 to High(Spans) do
      begin
        X := Chars(Text, Spans[I].P - 1); X2 := Chars(Text, Spans[I].P + Spans[I].L - 1);
        if Spans[I].Link > 0 then
        begin
          C2 := GetColor(7);
          if (P = LkPage) and (Spans[I].Link - 1 = LkAt) then C2 := GetColor(6);
        end
        { bold is white, unless the paper is }
        else if (C shr 4) and 7 = 7 then C2 := C and $F0 else C2 := C or $0F;
        Mark_(X, X2 - X, C2);
      end;
    end;
  end;
  if P = HitPage then
    for I := 0 to High(Hits) do
      if Hits[I].Line = R then
      begin
        C2 := GetColor(10);
        if Hits[I].No = HitAt then C2 := GetColor(6);
        Mark_(Hits[I].Col, Hits[I].Len, C2);
      end;
end;

{ "A4", "A4 wide" or its size in millimetres }
function Shape(W, H: Single): ShortString;
const
  N: array[0..5] of record S: String[7]; W, H: Integer end = (
    (S: 'A4'; W: 595; H: 842), (S: 'Letter'; W: 612; H: 792), (S: 'A3'; W: 842; H: 1191),
    (S: 'A5'; W: 420; H: 595), (S: 'Legal'; W: 612; H: 1008), (S: 'A2'; W: 1191; H: 1684));
var
  I: Integer;
begin
  for I := 0 to High(N) do
  begin
    if (Abs(W - N[I].W) < 4) and (Abs(H - N[I].H) < 4) then Exit(N[I].S);
    if (Abs(H - N[I].W) < 4) and (Abs(W - N[I].H) < 4) then Exit(N[I].S + Tr(' wide', ' альб.'));
  end;
  Result := Num(Round(W / 72 * 25.4)) + 'x' + Num(Round(H / 72 * 25.4)) + Tr(' mm', ' мм');
end;

{ A page in the list: its number, its size and how it begins }
procedure TPdfView.DrawPage(I: Integer; var B: TDrawBuffer);
var
  W, L: Integer;
  C: Byte;
  S: ShortString;
  T: AnsiString;
begin
  W := Size.X;
  C := GetColor(5);
  MoveChar(B, ' ', C, W);
  if (I < 0) or (I >= Pd.Pages) then Exit;
  if Mark[I] then C := GetColor(7);
  if I = Cur then C := GetColor(6);
  MoveChar(B, ' ', C, W);
  if Mark[I] then Put(B, 0, 1, #251, C);
  S := Num(I + 1);
  Put(B, 7 - Length(S), 6, S, C);
  Put(B, 9, 13, Shape(Pd.Sizes[I].W, Pd.Sizes[I].H), C);
  if (I > High(Txt)) or not Txt[I].Have then Exit;
  T := ''; L := 0;
  while (L <= High(Txt[I].Lay.Lines)) and (Length(T) < W) do begin T := T + ' ' + Trim(Txt[I].Lay.Lines[L].Text); Inc(L) end;
  { without the frames of tables: U+2500 to U+257F }
  L := 1;
  while L <= Length(T) - 2 do
    if (T[L] = #$E2) and (T[L + 1] in [#$94, #$95]) then begin Delete(T, L, 2); T[L] := ' ' end else Inc(L);
  T := OneLine(T);
  while Pos('  ', T) > 0 do T := StringReplace(T, '  ', ' ', [rfReplaceAll]);
  T := Trim(T);
  if T = '' then S := Tr('(no text)', '(без текста)') else S := Cut(T, W - 24);
  Put(B, 23, W - 24, S, C);
end;

procedure TPdfView.DrawLine_(var B: TDrawBuffer);
var
  W, I, N: Integer;
  C: Byte;
  S, T: ShortString;
begin
  W := Size.X;
  MoveChar(B, ' ', GetColor(1), W);
  if Line <> '' then
  begin
    C := GetColor(1);
    if Bad then C := GetColor(3);
    Put(B, 1, W - 2, Cut(Line, W - 2), C);
    Exit;
  end;
  if not Ready then Exit;
  C := GetColor(2);
  T := '';
  if Over then
  begin
    N := 0;
    for I := 0 to High(Mark) do if Mark[I] then Inc(N);
    S := Many(Pd.Pages, 'page', 'pages', 'стр.');
    if N > 0 then S := Num(N) + Tr(' of ', ' из ') + S + Tr(' marked', ' отмечено');
    T := Tr('Enter reads the page', 'Enter - читать страницу');
  end
  else begin
    S := Tr('Page ', 'Страница ') + Num(At_.Page + 1) + Tr(' of ', ' из ') + Num(Pd.Pages);
    if Heads <> nil then T := Tr('Alt-F1 contents', 'Alt-F1 оглавление');
    if (HitPage >= 0) and (HitN > 1) then
      S := S + Tr(', match ', ', найдено ') + Num(HitAt + 1) + Tr(' of ', ' из ') + Num(HitN);
  end;
  if Pd.Modified then S := S + Tr(', changed', ', изменено');
  { where a link really leads }
  if not Over and (LkPage >= 0) and (LkPage <= High(Txt)) and (LkAt <= High(Txt[LkPage].Lay.Links)) then
  begin
    S := Cut(Txt[LkPage].Lay.Links[LkAt].Url, W - 2);
    if (S <> '') and (S[1] = '#') then
    begin
      Delete(S, 1, 1);
      I := Pos(' ', S);
      if I > 0 then S[0] := Chr(I - 1);
      S := Tr('Page ', 'Страница ') + S;
    end;
    if StrCells(S) + StrCells(T) > W - 4 then T := '';
  end;
  Put(B, 1, W - 2, S, C);
  Put(B, W - 1 - Length(T), Length(T), T, C);
end;

procedure TPdfView.DrawRow(Y: Integer; var B: TDrawBuffer);
begin
  if Y = Size.Y - 1 then begin DrawLine_(B); Exit end;
  if not Ready then
  begin
    MoveChar(B, ' ', GetColor(5), Size.X);
    if Y = 1 then Put(B, 2, Size.X - 4, Tr('Opening...', 'Открывается...'), GetColor(5));
  end
  else if Over then DrawPage(Top + Y, B);
end;

procedure TPdfView.Draw;
var
  B: TDrawBuffer;
  Y, V, N, S: Integer;
  T: ShortString;
  P: TPlace;
begin
  if Pd = nil then begin inherited Draw; Exit end;
  U8On;
  T := ToDos(Name_);
  if Pd.Modified then T := T + ' *';
  N := 0; V := 0; S := 1;
  P := At_;
  if Ready and Over then
  begin
    if Cur > Pd.Pages - 1 then Cur := Pd.Pages - 1;
    if Cur < 0 then Cur := 0;
    if Cur < Top then Top := Cur;
    if Cur >= Top + BodyRows then Top := Cur - BodyRows + 1;
    if Top > Pd.Pages - BodyRows then Top := Pd.Pages - BodyRows;
    if Top < 0 then Top := 0;
    V := Top; N := Pd.Pages - BodyRows; S := BodyRows - 1;
  end
  else if Ready then
  begin
    Scroll(0);
    P := At_;
    { how long all pages are is not known; a page counts as 32 }
    V := At_.Page * 32 + At_.Row * 32 div RowsOf(At_.Page); N := Pd.Pages * 32 - 1; S := 32;
    Wide := 0;
  end;
  U8Off;
  PPdfDlg(Owner)^.Named(T);
  HideCursor;
  for Y := 0 to Size.Y - 1 do
  begin
    U8On;
    if Ready and not Over and (Y < Size.Y - 1) then
    begin
      DrawText(P.Page, P.Row, B);
      Inc(P.Row);
      if (P.Page < Pd.Pages) and (P.Row >= RowsOf(P.Page)) then begin Inc(P.Page); P.Row := 0 end;
    end
    else DrawRow(Y, B);
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  BarBusy := True;
  if N < 0 then N := 0;
  if V > N then N := V;
  Bar^.SetParams(V, 0, N, S, 1);
  BarBusy := False;
end;

{ ---- the list of pages ---- }

{ The pages that are marked, or the one under the cursor }
function TPdfView.Chosen_: TPages;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(Mark) do
    if Mark[I] then begin SetLength(Result, Length(Result) + 1); Result[High(Result)] := I + 1 end;
  if (Result = nil) and (Cur < Pd.Pages) then begin SetLength(Result, 1); Result[0] := Cur + 1 end;
end;

function TPdfView.PagesText(const L: TPages): AnsiString;
begin
  if Length(L) = 1 then Result := T8('page ', 'страница ') + IntToStr(L[0]) else Result := IntToStr(Length(L)) + T8(' pages', ' стр.');
end;

{ Tells why, and is always False }
function TPdfView.NoEdit: Boolean;
begin
  Say(T8('Office files can be read here, but not changed', 'Файлы Office здесь можно читать, но не менять'));
  Result := False;
end;

function TPdfView.MayEdit: Boolean;
begin
  if Pd.Office then Exit(NoEdit);
  Result := Pd.MayEdit;
  if not Result then Say(T8('The author of this document does not allow changes', 'Автор документа запретил изменения'), True);
end;

procedure TPdfView.Changed(const Note: AnsiString);
begin
  Txt := nil; Hits := nil; HitPage := -1; LkPage := -1; Hist := nil; HistAt := 0;
  Mark := nil; SetLength(Mark, Pd.Pages);
  if Cur > Pd.Pages - 1 then Cur := Pd.Pages - 1;
  if Cur < 0 then Cur := 0;
  Heads := Pd.Outline;
  Say(Note);
end;

{ L is taken out and put before page To_ of the rest; 0 = nowhere }
procedure TPdfView.Arrange(const L: TPages; To_: Integer; const Note: AnsiString);
var
  O: TPages;
  Gone_: array of Boolean;
  I, N, K: Integer;

  procedure All_;
  var
    J: Integer;
  begin
    for J := 0 to High(L) do begin O[N] := L[J]; Inc(N) end;
  end;

begin
  if not MayEdit then Exit;
  O := nil; Gone_ := nil;
  SetLength(Gone_, Pd.Pages + 1);
  for I := 0 to High(L) do Gone_[L[I]] := True;
  SetLength(O, Pd.Pages);
  N := 0; K := 0;
  for I := 1 to Pd.Pages do
  begin
    if Gone_[I] then Continue;
    Inc(K);
    if K = To_ then All_;
    O[N] := I; Inc(N);
  end;
  if To_ > K then All_;
  SetLength(O, N);
  if N = 0 then begin Say(T8('A document needs at least one page', 'Хотя бы одна страница должна остаться'), True); Exit end;
  if not Pd.Order(O) then begin Say(T8('Not done: ', 'Не сделано: ') + Pd.Err, True); Exit end;
  if To_ > 0 then Cur := To_ - 1 else if L <> nil then Cur := L[0] - 1;
  Changed(Note);
end;

procedure TPdfView.Turn(Degrees: Integer);
var
  L: TPages;
  I: Integer;
  M: array of Boolean;
begin
  L := Chosen_;
  if (L = nil) or not MayEdit then Exit;
  if not Pd.Rotate(L, Degrees) then begin Say(T8('Not done: ', 'Не сделано: ') + Pd.Err, True); Exit end;
  { the marks stay, so that it can be done again }
  M := Copy(Mark, 0, Length(Mark));
  Changed(T8('Turned ', 'Повёрнуто: ') + PagesText(L));
  for I := 0 to High(M) do Mark[I] := M[I];
end;

procedure TPdfView.Undo(Again: Boolean);
begin
  if Again and not Pd.CanRedo then begin Say(T8('There is nothing to do again', 'Повторять нечего')); Exit end;
  if not Again and not Pd.CanUndo then begin Say(T8('There is nothing to undo', 'Отменять нечего')); Exit end;
  if not Pd.Undo(Again) then begin Say(T8('Not done: ', 'Не сделано: ') + Pd.Err, True); Exit end;
  if Again then Changed(T8('Did it again', 'Сделано снова')) else Changed(T8('Took back the last change', 'Последнее изменение отменено'));
end;

{ A file is put after the page under the cursor }
procedure TPdfView.AddFile(const F: AnsiString);
var
  P, Was, J: Integer;
  Pw: AnsiString;
  S: ShortString;
  Good, Again: Boolean;
begin
  P := Cur + 2;
  if Pd.Pages = 0 then P := 1;
  Was := Pd.Pages; Pw := ''; Again := False;
  while not Pd.Insert(P, F, Pw) do
  begin
    if (Pd.Err <> 'the document needs its password') and (Pd.Err <> 'wrong password') then
    begin Say(NameOf(F) + T8(' was not added: ', ' не добавлен: ') + Pd.Err, True); Exit end;
    S := Tr(' This document is protected ', ' Документ защищён ');
    if Again then S := Tr(' This password is wrong ', ' Неверный пароль ');
    U8Off;
    Good := PasswordBox(S, Tr('Password', 'Пароль'), Tr('~A~dd', '~Д~обавить'), hcPdfPages, Pw);
    U8On;
    if not Good then Exit;
    Again := True;
  end;
  Changed(T8('Added ', 'Добавлено: ') + FromDos(Many(Pd.Pages - Was, 'page', 'pages', 'стр.')));
  { they are marked: turning or moving them comes next }
  for J := P - 1 to P - 2 + Pd.Pages - Was do Mark[J] := True;
  Cur := P - 1;
end;

procedure TPdfView.MarkPages(On_: Boolean);
var
  S, Why: AnsiString;
  L: TPages;
  T: ShortString;
  I: Integer;
begin
  S := '';
  if On_ then T := Tr('Mark pages', 'Отметить страницы') else T := Tr('Unmark pages', 'Снять отметку');
  repeat
    if not AskLine(T, Tr('Like ~1~-3, 7, 12-', '~1~-3, 7, 12-'), S, hsPdfPages) then Exit;
    Why := ReadPages(S, Pd.Pages, L);
    if Why = '' then Break;
    Wrong(Tr(Why, 'Страницы пишут так: 1-3, 7, 12-. Всего их ' + Num(Pd.Pages) + '.'));
  until False;
  for I := 0 to High(L) do Mark[L[I] - 1] := On_;
  Cur := L[0] - 1;
end;

procedure TPdfView.MovePages;
var
  L: TPages;
  S: AnsiString;
  N, Most: Integer;
begin
  L := Chosen_;
  if not MayEdit then Exit;
  Most := Pd.Pages - Length(L) + 1;
  if Most = 1 then begin Say(T8('There is no other page to move them past', 'Других страниц нет, перемещать некуда'), True); Exit end;
  S := '';
  repeat
    if not AskLine(Tr('Move ', 'Переместить: ') + ToDos(PagesText(L)), Tr('~N~ew number of the first one', '~Н~овый номер первой'), S, hsPdfPages) then Exit;
    N := StrToIntDef(Trim(S), 0);
    if (N >= 1) and (N <= Most) then Break;
    Wrong(Tr('Type a number from 1 to ', 'Нужно число от 1 до ') + Num(Most));
  until False;
  Arrange(L, N, T8('Moved ', 'Перемещено: ') + PagesText(L));
end;

{ ---- files ---- }

{ Own: the file of the document may be chosen, it is written again then }
function TPdfView.AskFile(const ATitle, AButton: ShortString; const Was: AnsiString; Own: Boolean; out F: AnsiString): Boolean;
var
  S: AnsiString;
begin
  Result := False;
  S := Was;
  repeat
    if not AskLine(ATitle, AButton, S, hsPdfFile) then Exit;
    if Trim(S) = '' then Continue;
    F := FullPath(Trim(S), Dir);
    if DirExists_(F) then begin Wrong(Tr('This is a folder. Type the name of a file.', 'Это папка. Введите имя файла.')); Continue end;
    if not IsPdf(F) then F := F + '.pdf';
    if not DirExists_(ParentOf(F)) then begin Wrong(Tr('There is no such folder.', 'Такой папки нет.')); Continue end;
    if SameName(F, Pd.Path) then
    begin
      if Own then Exit(True);
      Wrong(Tr('This is the document itself. Choose another name.', 'Это сам документ. Выберите другое имя.'));
      Continue;
    end;
    if not Exists(F) then Exit(True);
    if Confirm(Cut(NameOf(F), 40) + Tr(' already exists. Replace it?', ' уже есть. Заменить?'), mfYesButton + mfNoButton) = cmYes then Exit(True);
  until False;
end;

function Free_(const F: AnsiString): AnsiString;
begin
  if Exists(F) then Result := FreeName(F) else Result := F;
end;

procedure TPdfView.CopyOut;
var
  L: TPages;
  F, X: AnsiString;
begin
  L := Chosen_;
  if (L = nil) or not (Pd.Office or MayEdit) then Exit;
  F := PageList(L);
  if Length(F) > 24 then F := IntToStr(Length(L));
  if Length(L) = 1 then F := ' page ' + F else F := ' pages ' + F;
  if Pd.Path = '' then F := 'Pages' + F
  else F := ChangeFileExt(NameOf(Pd.Path), '') + F;
  F := Free_(JoinPath(Other, F + '.pdf'));
  if not AskFile(Tr('Copy ', 'Копировать: ') + ToDos(PagesText(L)), Tr('~T~o a new file', '~В~ новый файл'), F, False, X) then Exit;
  if Pd.Extract(L, X) then Say(T8('Copied ', 'Скопировано: ') + PagesText(L) + T8(' to ', ' в ') + NameOf(X))
  else Say(T8('Not written: ', 'Не записано: ') + Pd.Err, True);
end;

{ All pages of an Office file, as a PDF }
procedure TPdfView.AsPdf;
var
  L: TPages;
  X: AnsiString;
  I: Integer;
begin
  L := nil;
  SetLength(L, Pd.Pages);
  for I := 0 to High(L) do L[I] := I + 1;
  if not AskFile(Tr('Save as a PDF', 'Сохранить как PDF'), Tr('~F~ile', '~Ф~айл'),
                 Free_(JoinPath(ParentOf(Pd.Path), ChangeFileExt(NameOf(Pd.Path), '.pdf'))), False, X) then Exit;
  if Pd.Extract(L, X) then Say(T8('Saved ', 'Сохранён ') + NameOf(X)) else Say(T8('Not saved: ', 'Не сохранено: ') + Pd.Err, True);
end;

function TPdfView.SaveAs(Copy_: Boolean): Boolean;
var
  F, X: AnsiString;
  T: ShortString;
begin
  if Pd.Path = '' then F := Free_(SaveTo) else if Copy_ then F := Free_(Pd.Path) else F := Pd.Path;
  if Copy_ then T := Tr('Save a copy', 'Сохранить копию') else T := Tr('Save as', 'Сохранить как');
  Result := AskFile(T, Tr('~F~ile', '~Ф~айл'), F, not Copy_, X);
  if not Result then Exit;
  Result := Pd.Save(X);
  if Result then Say(T8('Saved ', 'Сохранён ') + NameOf(X)) else Say(T8('Not saved: ', 'Не сохранено: ') + Pd.Err, True);
end;

{ True when nothing is left to save }
function TPdfView.Save: Boolean;
begin
  if Pd.Path = '' then Exit(SaveAs(False));
  if not Pd.Modified then begin Say(T8('There is nothing to save', 'Сохранять нечего')); Exit(True) end;
  Result := False;
  if Pd.Signed then
    case Confirm(Tr('This document is signed. After saving, others will see that it was changed. Save a copy and keep the original?',
                    'Документ подписан. После записи будет видно, что он изменён. Сохранить копию, а его оставить?'),
                 mfYesButton + mfNoButton + mfCancelButton) of
      cmYes: Exit(SaveAs(True));
      cmNo: ;
    else Exit;
    end;
  if Pd.Stale then
    if Confirm(Tr('Another program has changed this file. Replace it with your version?',
                  'Файл изменила другая программа. Заменить его вашей версией?'), mfYesButton + mfNoButton) <> cmYes then Exit;
  Result := Pd.Save(Pd.Path);
  if Result then Say(T8('Saved ', 'Сохранён ') + NameOf(Pd.Path))
  else Say(T8('Not saved, the old file is as it was: ', 'Не сохранено, старый файл цел: ') + Pd.Err, True);
end;

{ What becomes of the changes is asked before the window closes, however that came: see MayGo }
procedure TPdfView.Leave;
begin
  U8Off;
  PPdfDlg(Owner)^.EndModal(cmCancel);
  U8On;
end;

{ ---- keys ---- }

procedure TPdfView.PagesKey(K: Word; M: Byte);
var
  I: Integer;
  On_: Boolean;
  F: AnsiString;

  procedure Go_(N: Integer);
  var
    A, B, I: Integer;
  begin
    A := Cur;
    if N > Pd.Pages - 1 then N := Pd.Pages - 1;
    if N < 0 then N := 0;
    Cur := N;
    if M <> kmShift then Exit;
    { Shift marks what the cursor passes over, as in the panels }
    B := N;
    if A > B then begin I := A; A := B; B := I end;
    for I := A to B do Mark[I] := True;
  end;

begin
  if M = kmCtrl then
    case K of
      kkLeft: begin Turn(-90); Exit end;
      kkRight: begin Turn(90); Exit end;
      Ord('A'):
        begin
          { a terminal does not tell Ctrl-Shift-A from Ctrl-A: the second time clears }
          On_ := False;
          for I := 0 to High(Mark) do if not Mark[I] then On_ := True;
          for I := 0 to High(Mark) do Mark[I] := On_;
          Exit;
        end;
    end;
  if (Pd.Pages = 0) and not ((K = kkEsc) or (K = kkF10) or (K = kkF3) or (K = kkF5) and (M = kmShift)) then Exit;
  case K of
    kkEsc, kkEnter:
      if Pd.Pages = 0 then Leave else begin Over := False; Go(Cur, False) end;
    kkF10, kkF3: Leave;
    kkUp, kkLeft: Go_(Cur - 1);
    kkDown, kkRight: Go_(Cur + 1);
    kkPgUp: Go_(Cur - BodyRows + 1);
    kkPgDn: Go_(Cur + BodyRows - 1);
    kkHome: Go_(0);
    kkEnd: Go_(MaxInt);
    kkSpace, kkIns:
      begin
        Mark[Cur] := not Mark[Cur];
        if Cur < Pd.Pages - 1 then Inc(Cur);
      end;
    kkStar: for I := 0 to High(Mark) do Mark[I] := not Mark[I];
    kkPlus: MarkPages(True);
    kkMinus: MarkPages(False);
    kkF5:
      if M = kmShift then
      begin
        if not MayEdit then Exit;
        F := PickFile(Tr(' Add pages of a PDF, JPEG or PNG file ', ' Добавить страницы из PDF, JPEG, PNG '), Tr('~A~dd', '~Д~обавить'), Other, hcPdfPages);
        if F = '' then Exit;
        if IsPdfPart(F) then AddFile(F)
        else Say(T8('Only PDF, JPEG and PNG files can be added', 'Добавить можно только PDF, JPEG и PNG'), True);
      end
      else CopyOut;
    kkF6: MovePages;
    kkF8, kkDel:
      Arrange(Chosen_, 0, T8('Deleted ', 'Удалено: ') + PagesText(Chosen_) + T8('. Ctrl-Z brings back what was deleted.', '. Ctrl-Z - вернуть.'));
  end;
end;

procedure TPdfView.Key(K: Word; M: Byte);
var
  S: AnsiString;
  N: Integer;
begin
  Say('');
  if not Ready then begin if (K = kkEsc) or (K = kkF10) then Leave; Exit end;
  if (K = kkF1) and (M = kmAlt) then begin Contents; Exit end;
  if M = kmCtrl then
    case K of
      Ord('S'): begin K := kkF2; M := 0 end;
      Ord('Z'): begin Undo(False); Exit end;
      Ord('Y'): begin Undo(True); Exit end;
      Ord('L'), Ord('G'):
        begin
          if Pd.Pages = 0 then Exit;
          S := '';
          if not AskLine(Tr('Go to page', 'К странице'), '~1~ - ' + Num(Pd.Pages), S, hsPdfPages) then Exit;
          N := StrToIntDef(Trim(S), 0);
          if (N < 1) or (N > Pd.Pages) then
            Say(T8('There are pages 1 to ', 'Есть страницы от 1 до ') + IntToStr(Pd.Pages), True)
          else if Over then Cur := N - 1 else Go(N - 1, True);
          Exit;
        end;
    end;
  if K = kkF2 then begin if Pd.Office then AsPdf else if M = kmShift then SaveAs(False) else Save; Exit end;
  if (K = kkF4) and (M = 0) then
  begin
    if not Over then begin Over := True; Cur := At_.Page end
    else if Pd.Pages > 0 then begin Over := False; Go(Cur, False) end;
    Exit;
  end;
  if Over then begin PagesKey(K, M); Exit end;

  case M of
    kmCtrl:
      case K of
        Ord('F'): begin K := kkF7; M := 0 end;
        Ord('C'): begin CopyPage; Exit end;
      end;
    kmAlt:
      case K of
        kkLeft: begin Back(-1); Exit end;
        kkRight: begin Back(1); Exit end;
      end;
  end;
  case K of
    kkEsc, kkF10, kkF3: Leave;
    kkUp: Scroll(-1);
    kkDown: Scroll(1);
    kkPgUp: Scroll(1 - BodyRows);
    kkPgDn, kkSpace: Scroll(BodyRows - 1);
    kkHome: Go(0, False);
    kkEnd: begin Go(MaxInt, False); Scroll(MaxInt div 2) end;
    kkLeft:
      if (Left_ > 0) or (Wide > Size.X - 2) then begin Dec(Left_, 8); if Left_ < 0 then Left_ := 0 end
      { first to the top of this page }
      else if At_.Row > 0 then Go(At_.Page, False) else Go(At_.Page - 1, False);
    kkRight:
      if Wide - Left_ > Size.X - 2 then Inc(Left_, 8) else if Left_ = 0 then Go(At_.Page + 1, False);
    kkTab: if M = kmShift then NextLink(-1) else NextLink(1);
    kkEnter: Follow;
    kkBack: Back(-1);
    kkF7:
      if (M = kmShift) and (Look <> '') then Find(True)
      else begin
        S := Look;
        if AskLine(Tr('Find in this document', 'Поиск в документе'), Tr('~F~ind', '~Н~айти'), S, hsPdfFind) then
        begin Look := S; HitPage := -1; Hits := nil; Find(False) end;
      end;
    kkF8: Layout_;
  end;
end;

{ ---- events ---- }

procedure TPdfView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  P: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  I, N, Pg, R: Integer;
begin
  inherited HandleEvent(Event);
  if Pd = nil then Exit;
  case Event.What of
    evBroadcast:
      if (Event.Command = cmScrollBarChanged) and (Event.InfoPtr = Bar) and not BarBusy and Ready then
      begin
        U8On;
        if Over then
        begin
          Top := Bar^.Value;
          if Cur < Top then Cur := Top else if Cur >= Top + BodyRows then Cur := Top + BodyRows - 1;
        end
        { one row for a click on the arrow }
        else if Bar^.Value = At_.Page * 32 + At_.Row * 32 div RowsOf(At_.Page) + 1 then Scroll(1)
        else if Bar^.Value = At_.Page * 32 + At_.Row * 32 div RowsOf(At_.Page) - 1 then Scroll(-1)
        else begin
          At_.Page := Bar^.Value div 32;
          At_.Row := 0;
          if At_.Page < Pd.Pages then At_.Row := (Bar^.Value mod 32) * RowsOf(At_.Page) div 32;
          Scroll(0);
        end;
        U8Off;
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
          22: Key(kkRight, kmCtrl);
          23: Key(Ord('Z'), kmCtrl);
          24: Key(kkF5, kmShift);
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
        if Ch = '+' then K := kkPlus else if Ch = '-' then K := kkMinus else if Ch = '*' then K := kkStar;
        if K <> 0 then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, P);
        ClearEvent(Event);
        if not Ready or (P.Y >= BodyRows) then Exit;
        U8On;
        Say('');
        if Over then
        begin
          I := Top + P.Y;
          if I < Pd.Pages then
          begin
            Cur := I;
            if E.Buttons and mbRightButton <> 0 then Mark[I] := not Mark[I]
            else if E.Double then Key(kkEnter, 0);
          end;
        end
        else begin
          { the line that was clicked }
          Pg := At_.Page; R := At_.Row + P.Y;
          while (Pg < Pd.Pages) and (R >= RowsOf(Pg)) do begin Dec(R, RowsOf(Pg)); Inc(Pg) end;
          if (Pg < Pd.Pages) and (R > 0) and Page(Pg) and (R - 1 <= High(Txt[Pg].Lay.Lines)) then
            with Txt[Pg].Lay.Lines[R - 1] do
              for I := 0 to High(Spans) do
                if (Spans[I].Link > 0) and (P.X - 1 + Left_ >= Chars(Text, Spans[I].P - 1)) and
                   (P.X - 1 + Left_ < Chars(Text, Spans[I].P + Spans[I].L - 1)) then
                begin LkPage := Pg; LkAt := Spans[I].Link - 1; Follow; Break end;
        end;
        U8Off;
        DrawView;
      end;
  end;
end;

{ What came from the engine since the last time }
procedure TPdfView.Poll;
var
  What: TPdfWhat;
  Good, New_: Boolean;
  R: RawByteString;
  S: ShortString;
  Pw: AnsiString;
  I: Integer;
  T0: QWord;
begin
  if Pd = nil then Exit;
  New_ := False;
  U8On;
  if not Ready then
  begin
    if Pd.Poll(What, Good, R) then
    begin
      New_ := True;
      if Good and (Pd.Sheets > 0) then begin Good := False; R := T8('this is a workbook', 'это книга Excel') end;
      if not Good then begin Problem := R; Leave end
      else if Pd.NeedPass then NeedPw := True
      else begin
        Opened;
        if (PageWas > 0) and (PageWas < Pd.Pages) then At_.Page := PageWas;
      end;
    end;
  end
  else if Pd.Gone then
  begin
    Problem := T8('The reader stopped. The file may be damaged.', 'Чтение прервано. Возможно, файл повреждён.');
    if Pd.Modified then Problem := T8('The PDF reader stopped, and your changes are lost.', 'Чтение PDF прервано, изменения потеряны.');
    Leave;
  end
  else if Over then
  begin
    { how the pages that are listed begin }
    T0 := NowMs;
    for I := Top to Top + BodyRows - 1 do
      if (I < Pd.Pages) and ((I > High(Txt)) or not Txt[I].Have) and (NowMs - T0 < 40) then New_ := Page(I) or New_;
  end;
  U8Off;
  I := hcPdfRead;
  if Over then I := hcPdfPages;
  if Pd.Office then if Over then I := hcOfficePages else I := hcOfficeRead;
  if I <> HelpCtx then begin HelpCtx := I; New_ := True end;
  if New_ then DrawView;
  if NeedPw and (Owner^.State and sfActive <> 0) then
  begin
    NeedPw := False;
    S := Tr(' This document is protected ', ' Документ защищён ');
    if WrongPw then S := Tr(' This password is wrong ', ' Неверный пароль ');
    if not PasswordBox(S, Tr('Password', 'Пароль'), Tr('~O~pen', '~О~ткрыть'), hcPdfRead, Pw) then begin U8On; Leave; U8Off; Exit end;
    U8On;
    if Pd.Pass(Pw) then Opened
    else if Pd.Err = 'wrong password' then begin NeedPw := True; WrongPw := True end
    else begin Problem := Pd.Err; Leave end;
    U8Off;
    DrawView;
  end;
end;

{ ---- the commands ---- }

function TPdfDlg.Doc: AnsiString;
begin
  Result := '';
  if View^.Pd <> nil then Result := View^.Pd.Path;
end;

function TPdfDlg.Place: LongInt;
begin
  if View^.Ready then Result := View^.At_.Page else Result := View^.PageWas;
end;

procedure TPdfDlg.Again(const ADoc: AnsiString; APlace: LongInt);
begin
  if not PdfHere or not Exists(ADoc) then begin Missing := True; Exit end;
  U8On;
  with View^ do
  begin
    Dir := ParentOf(ADoc); Other := Dir;
    WordPicture := T8('Picture', 'Рисунок'); WordNotes := T8('Notes', 'Заметки');
    PageWas := APlace;
    Pd := TPdfDoc.Create;
    Pd.Open(ADoc);
  end;
  U8Off;
end;

function TPdfDlg.MayGo(Quit: Boolean): Boolean;
begin
  Result := True;
  U8On;
  with View^ do
    if Ready and not Pd.Gone and Pd.Modified then
      case Confirm(Tr('Save changes to ', 'Сохранить изменения в ') + Cut(Name_, 40) + '?', mfYesButton + mfNoButton + mfCancelButton) of
        cmYes: Result := Save;
        cmNo: ;
      else Result := False;
      end;
  U8Off;
end;

{ What went wrong is told }
procedure TPdfDlg.Bye;
var
  S, F, A, B: ShortString;
  Was, Edit: Boolean;
begin
  U8On;
  with View^ do
  begin
    S := ToDos(Problem); F := ToPanel(Doc); A := ToPanel(Dir); B := ToPanel(Other);
    Was := Ready; Edit := Over;
  end;
  U8Off;
  if S <> '' then
    if Was then Fail_(S)
    else begin
      { its bytes can still be looked at }
      Fail_(Tr('Shown as plain bytes: ', 'Показан как обычный файл: ') + S);
      ShowPlain(F, Edit);
    end;
  RereadDirectory(A);
  if A <> B then RereadDirectory(B);
end;

function New_(P: PFilePanelRoot): PPdfDlg;
var
  S: ShortString;
begin
  Result := New(PPdfDlg, Init);
  S := '';
  if P^.Owner <> nil then Message(P^.Owner, evCommand, cmPushFirstName, @S);
  U8On;
  with Result^.View^ do
  begin
    if (P^.Drive <> nil) and (P^.Drive^.DriveType = dtDisk) then Dir := FullPath(FromPanel(P^.DirectoryName), '') else Dir := HomeDir;
    Other := Dir;
    if S <> '' then Other := FullPath(FromPanel(S), '');
    if not DirExists_(Other) then Other := Dir;
    Pd := TPdfDoc.Create;
    WordPicture := T8('Picture', 'Рисунок'); WordNotes := T8('Notes', 'Заметки');
  end;
  U8Off;
end;

function CM_Pdf(AFP: Pointer; const Name: ShortString; Edit: Boolean): Boolean;
var
  Kind: TDocKind;
  P: PFilePanelRoot absolute AFP;
  W: PPdfDlg;
  F: AnsiString;
begin
  Result := False;
  U8On; Kind := DocKind(FromPanel(Name)); Result := PdfHere and (Kind <> dkOther); U8Off;
  if not Result then Exit;
  { a program that was chosen for these files comes first }
  if Edit then begin if ExecExtFile('DN.EDT', Name, dlLoadingEditor) then Exit end
  else if ExecExtFile('DN.VWR', Name, dlLoadingViewer) then Exit;
  if Kind = dkSheets then Exit(CM_Sheet(AFP, Name));
  U8On; F := FullPath(FromPanel(Name), ''); U8Off;
  W := PPdfDlg(ToolWith(TypeOf(TPdfDlg), F));
  if W <> nil then begin W^.Select; Exit end;
  W := New_(P);
  U8On;
  W^.View^.Over := Edit;
  W^.View^.Pd.Open(F);
  U8Off;
  ShowTool(W, P);
end;

procedure CM_PdfJoin(AFP: Pointer);
var
  P: PFilePanelRoot absolute AFP;
  W: PPdfDlg;
  L: TStrings_;
  I, N: Integer;
  Why: AnsiString;
  S: ShortString;
begin
  if not PdfHere then begin Fail_(Tr('This dn was built without its PDF reader', 'Этот dn собран без чтения PDF')); Exit end;
  U8On;
  L := Chosen(AFP, True);
  U8Off;
  if L = nil then begin Fail_(Tr('Choose PDF, JPEG or PNG files first', 'Сначала выберите файлы PDF, JPEG или PNG')); Exit end;
  W := New_(P);
  U8On;
  Why := ''; N := 0;
  with W^.View^ do
  begin
    if not Pd.OpenNew_ then Why := Pd.Err
    else
      for I := 0 to High(L) do
        if not IsPdfPart(L[I]) then
        begin if Why = '' then Why := NameOf(L[I]) + ': ' + T8('only PDF, JPEG and PNG files can be joined', 'объединить можно только PDF, JPEG и PNG') end
        else if Pd.Insert(Pd.Pages + 1, L[I], '') then Inc(N)
        else if Why = '' then Why := NameOf(L[I]) + ': ' + Pd.Err;
    SaveTo := JoinPath(ParentOf(L[0]), 'Joined.pdf');
    Over := True;
    if N > 0 then
    begin
      Opened;
      Say(T8('Joined ', 'Объединено: ') + FromDos(Many(N, 'file', 'files', 'файлов')) + T8('. F2 saves the new document.', '. F2 - сохранить.'));
      if Why <> '' then Say(T8('Not everything is here. ', 'Здесь не всё. ') + Why, True);
    end;
  end;
  S := ToDos(Why);
  U8Off;
  if N > 0 then begin ShowTool(W, P); Exit end;
  Fail_(S);
  Dispose(W, Done);
end;

const
  RPdfDlg: TStreamRec = (
    ObjType: 3392;
    VmtLink: TypeOf(TPdfDlg);
    Load:    @TPdfDlg.Load;
    Store:   @TPdfDlg.Store
  );

initialization
  RegisterType(RPdfDlg);
end.
