{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - one box that finds everything, in the
//  terminal interface
//
//  Shift-F7 opens it. What is typed is looked for in the names and the words
//  of files, in your day and in the mail. The rows and the work are in
//  dngseek.pas; the GUI uses it in the same way and has the same keys, so
//  whatever changes here should change in dngseeks.inc too.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit SeekView;
{$MODE OBJFPC}{$H+}

interface

{ AFP: the panel it was opened from, or nil }
procedure CM_Seek(AFP: Pointer);

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, Classes, Math, dngfs, dngwin, dnglay, dngtext, dngtool, dngspot, dngday, dngseek, Objects, Advance, DnHelp, Drivers, Views, Dialogs,
  DnApp, Commands, DnPlat, TagMeta, ToolWin, MailView, DayView, PdfView, PicView, MusView, FViewer, Microed, Drives, FlPanelX, DblWnd, DiffView;

const
  hsSeekDir = 159;

type
  PSeekView = ^TSeekView;
  TSeekView = object(TView)
    Inp: TInput;
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    ListW, ListH: Integer;
    CardAt: record X0, Y0, W, H: Integer end;                  { without width: not shown }
    TabX: array[0..Ord(High(TSeekPart)) + 1] of Integer;       { where the names of the parts begin }
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Tabs;
    procedure Box_;
    procedure List_;
    procedure Card;
    procedure Flush(X, Y, W: Integer; var B: TDrawBuffer);
    procedure Open_(K: Word);
    procedure AskFolder;
    procedure Key(K: Word; M: Byte);
    procedure Typed(const S: AnsiString);
    procedure Press(X, Y: Integer; Twice: Boolean);
    function  ClipGet: AnsiString;
    procedure ClipPut(const S: AnsiString);
  end;

  PSeekDlg = ^TSeekDlg;
  TSeekDlg = object(TToolWin)
    View: PSeekView;
    procedure Make; virtual;
    procedure Poll; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    function  Place: LongInt; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

var
  Sk: TSeek = nil;
  IsOpen: Boolean = False;               { its window is on the screen }

{ ---- the window ---- }

function Here_: Boolean;
begin
  U8On; Result := ToolPath(tlSeek) <> ''; U8Off;
end;

procedure Begin_;
begin
  U8On;
  if Sk = nil then Sk := TSeek.Create;
  Sk.Arrive;
  U8Off;
  IsOpen := True;
end;

procedure TSeekDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PSeekView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
  Named(Tr('Search everything', 'Поиск везде'));
end;

procedure TSeekDlg.Poll;
begin
  View^.Poll;
end;

procedure TSeekDlg.Bye;
begin
  IsOpen := False;
  Sk.Watched := False;
  U8On; Sk.Leave; U8Off;
end;

function TSeekDlg.Doc: AnsiString;
begin
  Result := 'search';
end;

function TSeekDlg.Place: LongInt;
begin
  Result := Ord(Sk.Part);
end;

procedure TSeekDlg.Again(const ADoc: AnsiString; APlace: LongInt);
begin
  if IsOpen or not Here_ then begin Missing := True; Exit end;
  Begin_;
  U8On;
  Sk.Go(TSeekPart(EnsureRange(APlace, 0, Ord(High(TSeekPart)))));
  U8Off;
end;

constructor TSeekView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcSeek;
  Line := ''; Bad := False; ListW := 1; ListH := 1;
  FillChar(TabX, SizeOf(TabX), 0);
  Initialize(Inp);
  InputSet(Inp, '');
end;

destructor TSeekView.Done;
begin
  Line := '';
  Finalize(Inp);
  inherited Done;
end;

function TSeekView.GetPalette: PPalette;
const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @Pal;
end;

procedure TSeekView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

function TSeekView.ClipGet: AnsiString;
begin
  Result := '';
  U8Off;
  SetString(Result, PAnsiChar(PlatClipboardGet), Length(PlatClipboardGet));
  U8On;
  if not ValidUtf8(Result) then Result := FromDos(Result);
end;

procedure TSeekView.ClipPut(const S: AnsiString);
begin
  PlatClipboardSet(S);
end;

{ ---- drawing ---- }

{ Called inside U8On }
procedure TSeekView.Flush(X, Y, W: Integer; var B: TDrawBuffer);
begin
  U8Off;
  WriteLine(X, Y, W, 1, B);
  U8On;
end;

procedure TSeekView.Tabs;
var
  B: TDrawBuffer;
  P, From: TSeekPart;
  X, N, All, Gap: Integer;
  S: AnsiString;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  { closer together when there is little room, and then only as many as fit }
  All := 0;
  for P := Low(TSeekPart) to High(TSeekPart) do Inc(All, CellsOf(SeekTitle(P)) + 2);
  Gap := 2;
  if All > Size.X then Gap := 1;
  { the one that is seen is always among them }
  N := 2; From := Low(TSeekPart);
  for P := From to Sk.Part do Inc(N, CellsOf(SeekTitle(P)) + Gap);
  if All > Size.X then while (N > Size.X) and (From < Sk.Part) do begin Dec(N, CellsOf(SeekTitle(From)) + Gap); Inc(From) end;
  X := 0;
  for P := Low(TSeekPart) to High(TSeekPart) do
  begin
    { apart from those that are looked for }
    if (P = spWhere) and (All < Size.X) then X := Size.X - CellsOf(SeekTitle(P)) - 2;
    TabX[Ord(P)] := X;
    if P < From then Continue;
    S := SeekTitle(P) + ' ';
    if (Gap = 2) or (P = Sk.Part) or (X = 0) then S := ' ' + S;
    if P = Sk.Part then Inc(X, Say8(B, X, Size.X - X, S, GetColor(6))) else Inc(X, Say8(B, X, Size.X - X, S, GetColor(1)));
  end;
  TabX[High(TabX)] := X;
  Flush(0, 0, Size.X, B);
end;

{ The line that one types in }
procedure TSeekView.Box_;
var
  B: TDrawBuffer;
  X, X2, N, Off, Lab_: Integer;
  S, L: AnsiString;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  L := T8('Find', 'Найти');
  Lab_ := CellsOf(L) + 2;
  if Sk.Part <> spWhere then Say8(B, 1, Lab_, L, GetColor(3)) else Say8(B, 1, Lab_, L, GetColor(2));
  { how many there are, or how far the reading is }
  S := Sk.Progress;
  if (S = '') and Sk.Loaded and (Sk.Part <> spWhere) then
    if Sk.Query = '' then S := T8('changed last', 'последние')
    else if Sk.Total >= 10000 then S := '10000+' else S := IntToStr(Max(Sk.Total, Length(Sk.Rows)));
  N := Size.X - Lab_ - 1;
  if (S <> '') and (CellsOf(S) < N div 2) then
  begin
    Dec(N, CellsOf(S) + 2);
    Say8(B, Lab_ + N + 2, CellsOf(S), S, GetColor(1));
  end;
  MoveChar(B[Lab_], ' ', GetColor(9), N);
  if (Inp.Text = '') and (N > 40) then
    Say8(B, Lab_ + 2, N - 3, T8('words  "two words"  -without  type:pdf  in:folder  newer:7d  size:+2M', 'слова  "два слова"  -без  type:pdf  in:папка  newer:7d  size:+2M'), GetColor(9));
  Off := Max(Chars(Inp.Text, Inp.Caret) - (N - 3), 0);
  PutLong(B, Lab_ + 1, N - 1, Copy(Inp.Text, 1 + AtCol(Inp.Text, Off), 900), GetColor(9));
  HideCursor;
  if (Sk.Part <> spWhere) and GetState(sfFocused) then
  begin
    X := Max(Chars(Inp.Text, Min(Inp.Anchor, Inp.Caret)) - Off, 0);
    X2 := Min(Chars(Inp.Text, Max(Inp.Anchor, Inp.Caret)) - Off, N - 1);
    if X2 > X then MoveChar(B[Lab_ + 1 + X], #0, GetColor(10), X2 - X);
    SetCursor(Lab_ + 1 + Chars(Inp.Text, Inp.Caret) - Off, 1);
    ShowCursor;
  end;
  Flush(0, 1, Size.X, B);
end;

procedure TSeekView.List_;
var
  B: TDrawBuffer;
  I, Y, X, E, N, W: Integer;
  C, C2: Byte;
  S: AnsiString;
  Mark: Char;
begin
  W := ListW;
  Sk.GoRow(Sk.Cur);
  if Sk.Cur < Sk.Top then Sk.Top := Sk.Cur;
  if Sk.Cur >= Sk.Top + ListH then Sk.Top := Sk.Cur - ListH + 1;
  Sk.Top := EnsureRange(Sk.Top, 0, Max(Length(Sk.Rows) - ListH, 0));
  S := '';
  if (Sk.Rows = nil) and Sk.Loaded then
    if Sk.Query <> '' then S := T8('Nothing has ', 'Ничего не найдено: ') + Sk.Query else S := T8('Nothing here yet', 'Здесь пока ничего нет');
  for Y := 0 to ListH - 1 do
  begin
    C := GetColor(5); C2 := GetColor(7);
    I := Sk.Top + Y;
    if (I = Sk.Cur) and (I <= High(Sk.Rows)) then begin if GetState(sfFocused) then C := GetColor(6) else C := GetColor(7); C2 := C end;
    MoveChar(B, ' ', C, W);
    if (I > High(Sk.Rows)) then begin if Y = 1 then Say8(B, 2, W - 4, S, C) end
    else with Sk.Rows[I] do
    begin
      X := 1; E := W - 1;
      if Kind = skPlace then
      begin
        if Size >= 0 then Put(B, X, 3, '[x]', C) else Put(B, X, 3, '[ ]', C);
        Inc(X, 4);
        if Size < 0 then S := '' else if Away then S := T8('not there now', 'сейчас недоступна') else S := FromDos(Many(Size, 'file', 'files', 'файлов'));
      end
      else begin
        Mark := ' ';
        case Kind of
          skFolder: Mark := #16;
          skEvent, skTask, skPerson, skNote: Mark := #15;
          skMail, skLetter: Mark := '@';
          skSound: Mark := #14;
        end;
        MoveChar(B[X], Mark, C2, 1);
        Inc(X, 2);
        S := SeekWhen(Time);
      end;
      N := Min(CellsOf(S), (E - X) div 2);
      Say8(B, E - N, N, S, C);
      Dec(E, N + 2);
      S := Title; if S = '' then S := T8('No title', 'Без названия');
      N := (E - X) * 3 div 5;
      if CellsOf(S) > N then
        if CellsOf(S) > (E - X) - 14 then N := E - X else N := CellsOf(S);
      Say8(B, X, N, S, C);
      if E - X - N > 8 then SayTail(B, X + N + 2, E - X - N - 2, Where_, C);
    end;
    Flush(0, 2 + Y, W, B);
  end;
end;

{ Everything about the row under the cursor }
procedure TSeekView.Card;
var
  B: TDrawBuffer;
  X0, W, Y, I: Integer;

  procedure Blank;
  begin
    if Y >= CardAt.H then Exit;
    MoveChar(B, ' ', GetColor(5), W);
    Flush(X0, CardAt.Y0 + Y, W, B);
    Inc(Y);
  end;

  { with the words that were found between #1 and #2 }
  procedure Words(const Text: AnsiString; C: Byte);
  var
    I, J, X, N: Integer;
    On_: Boolean;
    P: AnsiString;

    { how long the word at I is, marks apart }
    function Ahead(I: Integer): Integer;
    var
      P: AnsiString;
    begin
      P := '';
      while (I <= Length(Text)) and (Text[I] <> ' ') do begin if Text[I] > #2 then P := P + Text[I]; Inc(I) end;
      Result := CellsOf(P);
    end;

  begin
    if Y >= CardAt.H then Exit;
    MoveChar(B, ' ', GetColor(5), W);
    X := 1; I := 1; On_ := False;
    while I <= Length(Text) do
    begin
      if ((I = 1) or (Text[I - 1] = ' ')) and (X > 1) and (X + Ahead(I) > W - 1) or (X >= W - 1) then
      begin
        Flush(X0, CardAt.Y0 + Y, W, B);
        Inc(Y);
        if Y >= CardAt.H then Exit;
        MoveChar(B, ' ', GetColor(5), W);
        X := 1;
      end;
      case Text[I] of
        #1: begin On_ := True; Inc(I); Continue end;
        #2: begin On_ := False; Inc(I); Continue end;
      end;
      J := I;
      while (J <= Length(Text)) and (Text[J] > #2) and (Text[J] <> ' ') do Inc(J);
      if (J <= Length(Text)) and (Text[J] = ' ') then Inc(J);
      P := Copy(Text, I, J - I);
      { one that is wider than the card goes on in the next line }
      N := CellsOf(P);
      if (N > W - 1 - X) and (P[Length(P)] = ' ') then begin SetLength(P, Length(P) - 1); Dec(N) end;
      if N > W - 1 - X then begin P := Copy(P, 1, Max(AtCol(P, W - 1 - X), 1)); N := CellsOf(P); J := I + Length(P) end;
      if On_ then PutLong(B, X, N, P, GetColor(6)) else PutLong(B, X, N, P, C);
      Inc(X, N);
      I := J;
    end;
    Flush(X0, CardAt.Y0 + Y, W, B);
    Inc(Y);
  end;

var
  S: AnsiString;
begin
  X0 := CardAt.X0; W := CardAt.W;
  Y := 0;
  I := Sk.Now_;
  if Sk.Part = spWhere then
  begin
    Words(T8('Where dn looks', 'Где dn ищет'), GetColor(7));
    Blank;
    Words(T8('Choose the folders with Space. dn reads the files in them once and keeps an index of their words, so that it finds everything at once.',
             'Выберите папки пробелом. dn один раз прочитает файлы в них и составит указатель слов, чтобы находить всё сразу.'), GetColor(5));
    Blank;
    Words(T8('The index stays on this computer. A folder that you take off is forgotten in it, too.', 'Указатель остаётся на этом компьютере. Снятая папка удаляется и из него.'), GetColor(5));
    Blank;
    Words(T8('Your day is always found, and mail is looked for on its server.', 'Ваш день находится всегда, а почта ищется на её сервере.'), GetColor(5));
    Blank;
    Words(T8('Left out are hidden files, what git ignores, and files that are only in the cloud: of those the name is found.',
             'Не читаются скрытые файлы, всё, что пропускает git, и файлы, которые есть только в облаке: у них находится имя.'), GetColor(5));
    if Sk.Items > 0 then begin Blank; Words(T8('Items in the index: ', 'Записей в указателе: ') + IntToStr(Sk.Items), GetColor(5)) end;
  end
  else if I >= 0 then
    with Sk.Rows[I] do
    begin
      S := Title; if S = '' then S := T8('No title', 'Без названия');
      Words(S, GetColor(7));
      if Where_ <> '' then Words(Where_, GetColor(5));
      S := '';
      if Kind in [skEvent, skTask, skLetter] then begin if Time > 0 then S := DateText(Time) + ', ' + ClockText(Time) end
      else begin
        if Size > 0 then S := HumanSize(Size);
        if (Time > 0) and (Kind <> skFolder) then begin if S <> '' then S := S + ', '; S := S + DateNear(Time) + ' ' + ClockText(Time) end;
      end;
      if S <> '' then Words(S, GetColor(5));
      if Kind = skLetter then begin Blank; Words(T8('This letter is on the server. Enter opens it', 'Это письмо на сервере. Enter откроет его'), GetColor(5)) end;
      if Sk.SaidOf = Id + #9 + Sk.Query then
        for I := 0 to High(Sk.Said) do begin Blank; Words(Sk.Said[I].Text, GetColor(5)) end;
    end;
  while Y < CardAt.H do Blank;
end;

procedure TSeekView.Draw;
var
  B: TDrawBuffer;
  C: Byte;
  S: AnsiString;
  Y: Integer;
begin
  if Sk = nil then begin inherited Draw; Exit end;
  ListH := Max(Size.Y - 3, 1);
  ListW := Size.X;
  FillChar(CardAt, SizeOf(CardAt), 0);
  { the same question as in the window: see gui/dnglay.pas. A character is twice as high as it is wide }
  case Arrange(ListW, ListH, 34, 30, 8, 7, 150) of
    arSide:
      begin
        ListW := Min(Size.X * 54 div 100, 130);
        CardAt.X0 := ListW + 1; CardAt.Y0 := 2; CardAt.W := Size.X - ListW - 1; CardAt.H := ListH;
      end;
    arStack:
      begin
        Y := ListH;
        ListH := Y * 55 div 100;
        { few folders, and more to say about them }
        if Sk.Part = spWhere then ListH := EnsureRange(Length(Sk.Rows) + 1, 5, ListH);
        CardAt.Y0 := 3 + ListH; CardAt.W := Size.X; CardAt.H := Y - ListH - 1;
      end;
  end;
  U8On;
  Tabs;
  Box_;
  List_;
  if CardAt.W > 0 then
  begin
    Card;
    if CardAt.X0 = 0 then
    begin
      MoveChar(B, #196, GetColor(5), Size.X);
      Flush(0, CardAt.Y0 - 1, Size.X, B);
    end
    else begin
      MoveChar(B, #179, GetColor(5), 1);
      for Y := 2 to Size.Y - 2 do Flush(ListW, Y, 1, B);
    end;
  end;
  MoveChar(B, ' ', GetColor(1), Size.X);
  if Line <> '' then
  begin
    C := GetColor(1);
    if Bad then C := GetColor(3);
    Say8(B, 1, Size.X - 2, Line, C);
  end
  else begin
    if Sk.Part = spWhere then S := T8('Space chooses a folder or takes it off, Ctrl-N adds another one, Ctrl-R reads them again', 'Пробел - искать в папке или нет, Ctrl-N - другая папка, Ctrl-R - прочитать заново')
    else S := T8('Enter opens it, F9 shows it in its folder, Alt-F1: the folders that are looked through', 'Enter - открыть, F9 - показать в папке, Alt-F1 - где искать');
    Say8(B, 1, Size.X - 2, S, GetColor(2));
  end;
  Flush(0, Size.Y - 1, Size.X, B);
  U8Off;
end;

{ ---- opening ---- }

{ The panel it was opened from, or the one in front }
function PanelFor(W: PToolWin): Pointer;
var
  D: PDoubleWindow;
begin
  Result := nil;
  if PanelHere(W^.Panel) then Exit(W^.Panel);
  D := Message(Application, evBroadcast, cmLookForPanels, nil);
  if D = nil then Exit;
  if D^.RPanel^.GetState(sfSelected) and D^.RPanel^.GetState(sfVisible) then Result := D^.RPanel else Result := D^.LPanel;
end;

{ Whether these bytes are in the file: the viewer looks for bytes, and says so when there are none }
function HasBytes(const F: AnsiString; const What: RawByteString): Boolean;
var
  S: TFileStream;
  B: RawByteString;
begin
  Result := False;
  if What = '' then Exit;
  try
    S := TFileStream.Create(F, fmOpenRead or fmShareDenyNone);
    try
      SetLength(B, Min(S.Size, 8 shl 20));
      if B <> '' then SetLength(B, S.Read(B[1], Length(B)));
      Result := Pos(What, B) > 0;
    finally
      S.Free;
    end;
  except
    Result := False;
  end;
end;

{ Opens what is under the cursor, the way the key does it }
procedure TSeekView.Open_(K: Word);
var
  R: TSeekRow;
  S, First, Raw: ShortString;
  Word_: AnsiString;
  P: Pointer;
  I: Integer;
  Edit, At_: Boolean;
begin
  if Sk.Now_ < 0 then Exit;
  R := Sk.Rows[Sk.Cur];
  case R.Kind of
    skPlace: begin Sk.Toggle; Exit end;
    skEvent, skTask, skPerson:
      begin
        U8Off;
        case R.Kind of
          skEvent: CM_DayShow(dpMonth, R.Time, R.Item);
          skTask: CM_DayShow(dpTasks, 0, R.Item);
        else CM_DayShow(dpPeople, 0, R.Item);
        end;
        U8On;
        Exit;
      end;
    skLetter:
      begin
        U8Off;
        CM_MailShow(R.Account, R.Box, R.Item);
        U8On;
        Exit;
      end;
  end;
  if not Exists(R.Path) then begin Say(R.Title + T8(' is not there any more', ': больше нет'), True); Exit end;
  S := ToPanel(R.Path);
  if S = '' then begin Say(T8('The panels cannot show the name of this file', 'Панели не могут показать имя этого файла'), True); Exit end;
  if (R.Kind = skFolder) or (K = kkF9) then
  begin
    if R.Kind = skFolder then S := S + DirectorySeparator;
    P := PanelFor(PToolWin(Owner));
    if P = nil then begin Say(T8('There are no panels', 'Панелей нет'), True); Exit end;
    U8Off;
    ShowInPanel(P, S);
    U8On;
    Exit;
  end;
  { where the words are }
  First := ''; Raw := '';
  At_ := (Sk.Said <> nil) and (Sk.SaidOf = R.Id + #9 + Sk.Query);
  if At_ then
  begin
    I := Pos(#1, Sk.Said[0].Text);
    if I > 0 then
    begin
      Word_ := Copy(Sk.Said[0].Text, I + 1, Pos(#2, Sk.Said[0].Text) - I - 1);
      First := ToDos(Word_);
      if HasBytes(R.Path, Word_) then Raw := Word_ else if HasBytes(R.Path, First) then Raw := First else First := '';
    end;
  end;
  Edit := (K = kkF4) or (R.Kind = skNote) and (K = kkEnter);
  U8Off;
  if CM_Pdf(nil, S, Edit) or CM_Picture(nil, S, Edit) or not Edit and CM_Song(nil, S) then begin U8On; Exit end;
  if First <> '' then
  begin
    { the window that opens goes there, and Shift-F7 in it goes on }
    SearchString.What := Raw; SearchString.Opts := 0; SearchString.Dir := 0;
    SearchData.Line := First; SearchData.What := #0; SearchData.Options := 0; SearchData.Dir := 0; SearchData.Scope := 0; SearchData.Origin := 0;
  end;
  if Edit then Message(Application, evCommand, cmFileEdit, @S) else Message(Application, evCommand, cmFileView, @S);
  if (First <> '') and (Desktop^.Current <> PView(Owner)) then
    if Edit then Message(PGroup(Desktop^.Current), evCommand, cmContSearch, nil) else Message(PGroup(Desktop^.Current), evCommand, cmContinueSearch, nil);
  U8On;
end;

procedure TSeekView.AskFolder;
var
  S: AnsiString;
begin
  S := '';
  if PanelHere(PToolWin(Owner)^.Panel) then
    with PFilePanelRoot(PToolWin(Owner)^.Panel)^ do
      if (Drive <> nil) and (Drive^.DriveType = dtDisk) then S := FromPanel(DirectoryName);
  if not AskLine(Tr('Look in another folder', 'Искать и в другой папке'), Tr('~F~older', '~П~апка'), S, hsSeekDir) then Exit;
  S := Trim(S);
  if S = '' then Exit;
  S := FullPath(S, '');
  if DirExists_(S) then Sk.Add(S) else Say(T8('There is no folder ', 'Нет такой папки: ') + S, True);
end;

{ ---- keys and mouse ---- }

procedure TSeekView.Key(K: Word; M: Byte);
var
  X: AnsiString;

  procedure ToPart(N: Integer);
  const
    Many_ = Ord(High(TSeekPart)) + 1;
  begin
    Sk.Go(TSeekPart((Ord(Sk.Part) + N + Many_) mod Many_));
  end;

begin
  if Bad and (K = kkEsc) then begin Say(''); Exit end;
  Say('');
  if (M = kmCtrl) and (K = Ord('R')) then begin Sk.Update; Exit end;
  if (M = kmCtrl) and (K = Ord('N')) then begin AskFolder; Exit end;
  if (M = kmAlt) and (K = kkF1) then begin if Sk.Part = spWhere then Sk.Go(spAll) else Sk.Go(spWhere); Exit end;
  case K of kkEnter, kkF3, kkF4, kkF9, kkF8, kkDel: if M = 0 then Sk.Settle end;
  if (K = kkEsc) or (K = kkF10) then
  begin
    if (Inp.Text <> '') and (Sk.Part <> spWhere) then begin InputSet(Inp, ''); Sk.Look('') end
    else PSeekDlg(Owner)^.EndModal(cmCancel);
    Exit;
  end;
  if K = kkTab then begin if M = kmShift then ToPart(-1) else ToPart(1); Exit end;
  if M = 0 then
    case K of
      kkUp: begin Sk.Step(-1); Exit end;
      kkDown: begin Sk.Step(1); Exit end;
      kkPgUp: begin Sk.Step(1 - Max(ListH, 2)); Exit end;
      kkPgDn: begin Sk.Step(Max(ListH, 2) - 1); Exit end;
      kkEnter, kkF3, kkF4: begin Open_(K); Exit end;
      kkF9: begin if Sk.Part <> spWhere then Open_(K); Exit end;
    end;
  if Sk.Part = spWhere then
  begin
    case K of
      kkSpace: Sk.Toggle;
      kkF8, kkDel: if Sk.Now_ >= 0 then if Sk.Rows[Sk.Cur].Size >= 0 then Sk.Toggle;
      kkIns: AskFolder;
      kkHome: Sk.GoRow(0);
      kkEnd: Sk.GoRow(High(Sk.Rows));
    end;
    Exit;
  end;
  if (K = kkHome) and (M = kmCtrl) then begin Sk.GoRow(0); Exit end;
  if (K = kkEnd) and (M = kmCtrl) then begin Sk.GoRow(High(Sk.Rows)); Exit end;
  X := Inp.Text;
  InputKey(Inp, K, M, @ClipGet, @ClipPut);
  if Inp.Text <> X then Sk.Look(Inp.Text);
end;

procedure TSeekView.Typed(const S: AnsiString);
begin
  { words belong to what is looked for }
  if Sk.Part = spWhere then if S = ' ' then begin Key(kkSpace, 0); Exit end else Sk.Go(spAll);
  Say('');
  InputInsert(Inp, S);
  Sk.Look(Inp.Text);
end;

procedure TSeekView.Press(X, Y: Integer; Twice: Boolean);
var
  I: Integer;
begin
  Say('');
  if Y = 0 then
  begin
    for I := 0 to High(TabX) - 1 do if (X >= TabX[I]) and (X < TabX[I + 1]) then begin Sk.Go(TSeekPart(I)); Exit end;
    Exit;
  end;
  if Y = 1 then begin if Sk.Part = spWhere then Sk.Go(spAll); Exit end;
  I := Sk.Top + Y - 2;
  if (X >= ListW) or (Y - 2 >= ListH) or (I > High(Sk.Rows)) then Exit;
  Sk.Cur := I;
  if (Sk.Part = spWhere) and (X < 5) then Sk.Toggle else if Twice then Open_(kkEnter);
end;

procedure TSeekView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N: Integer;
begin
  inherited HandleEvent(Event);
  if Sk = nil then Exit;
  case Event.What of
    evBroadcast: if (Event.Command = cmReceivedFocus) or (Event.Command = cmReleasedFocus) then DrawView;
    evCommand:
      if (Event.Command > cmMailKeys) and (Event.Command <= cmMailLast) then
      begin
        { clicked in the bottom line }
        N := Event.Command - cmMailKeys;
        ClearEvent(Event);
        U8On;
        case N of
          1..12: Key(kkF1 + N - 1, 0);
          13: Key(Ord('N'), kmCtrl);
          19: Key(kkEsc, 0);
          20: Key(kkEnter, 0);
          26: Key(kkTab, 0);
          31: if Sk.Part = spWhere then Key(kkSpace, 0);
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
        { and so does what else has Alt }
        if (M and kmAlt <> 0) and (Ch = '') and (K <> kkF1) then begin U8Off; Exit end;
        ClearEvent(Event);
        if Ch <> '' then Typed(Ch) else Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, Q);
        ClearEvent(Event);
        U8On;
        Press(Q.X, Q.Y, E.Double);
        U8Off;
        DrawView;
      end;
  end;
end;

{ What came from the tool since the last time }
procedure TSeekView.Poll;
var
  New_: Boolean;
begin
  if Sk = nil then Exit;
  U8On;
  Sk.Watched := GetState(sfVisible);
  Sk.Other := MailOpen;
  New_ := Sk.Tick;
  if Sk.Error <> '' then begin Say(Sk.Error, True); Sk.Error := ''; New_ := True end;
  if Sk.Say_ <> '' then begin Say(StringReplace(Sk.Say_, 'Ctrl+', 'Ctrl-', [])); Sk.Say_ := ''; New_ := True end;
  U8Off;
  if New_ then DrawView;
end;

{ ---- the command ---- }

procedure CM_Seek(AFP: Pointer);
var
  W: PSeekDlg;
begin
  if not Here_ then begin Fail_(Tr('This dn was built without its search.', 'Эта программа собрана без поиска.')); Exit end;
  W := PSeekDlg(ToolOf(TypeOf(TSeekDlg)));
  Begin_;
  if W = nil then
  begin
    W := New(PSeekDlg, Init);
    ShowTool(W, AFP);
  end
  else begin
    if AFP <> nil then W^.Panel := AFP;
    { what is there is replaced by what is typed }
    W^.View^.Inp.Anchor := 0; W^.View^.Inp.Caret := Length(W^.View^.Inp.Text);
    W^.Select;
    W^.View^.DrawView;
  end;
end;

const
  RSeekDlg: TStreamRec = (
    ObjType: 3396;
    VmtLink: TypeOf(TSeekDlg);
    Load:    @TSeekDlg.Load;
    Store:   @TSeekDlg.Store
  );

initialization
  RegisterType(RSeekDlg);
finalization
  FreeAndNil(Sk);
end.
