{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - your day in the terminal interface
//
//  Alt-F11 opens it: today, the calendar, tasks, people and notes. The rows,
//  the forms and the work are in dngday.pas; the GUI uses it in the same way
//  and has the same keys, so whatever changes here should change in
//  dngdays.inc too. Reminders come also when it is closed: DayIdle asks for
//  them, and a small view in the corner says them.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit DayView;
{$MODE OBJFPC}{$H+}

interface

uses dngday;

procedure CM_Day;
{ One thing of it, found by SEEKVIEW.PAS. When_ is for the calendar }
procedure CM_DayShow(Part: TDayPart; When_: TDateTime; const Id: AnsiString);
{ Enter on a file of a calendar or an address book. False: it is none, or this dn has no calendar }
function  CM_DayFile(const Name: ShortString): Boolean;
{ Whenever dn has nothing to do. DayDue: it wants to be called now }
procedure DayIdle;
function  DayDue: Boolean;

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, DateUtils, Math, dngfs, dngwin, dnglay, dngtext, dngtool, dngspot, Objects, Advance, DnHelp, Drivers, Views, Dialogs,
  DnApp, DnMessages, Commands, DnPlat, TagMeta, ToolWin, MailView;

const
  hsDayNew = 154;
  hsDayFind = 155;
  TimeW = 14;                            { the column with the time }
  LabelW = 14;                           { the names in front of what is known; wider where there is room }

type
  TArea = record X0, Y0, W, H: Integer end;

  PDayView = ^TDayView;
  TDayView = object(TView)
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    Side, Shown_: Integer;               { of the calendar: 0 the month, 1 its day; the rows that fit }
    ListAt, GridAt, CardAt: TArea;
    CellW, CellH: Integer;
    TabX: array[0..Ord(High(TDayPart)) + 1] of Integer;        { where the names of the parts begin }
    MailX: Integer;
    MailRow: array of Integer;           { the lines of the card with an address: which fact }
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure SetState(AState: Word; Enable: Boolean); virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Title_;
    procedure Areas;
    procedure Tabs;
    procedure List_;
    procedure ListRow(I: Integer; var B: TDrawBuffer; W: Integer; Active: Boolean);
    procedure Grid(Active: Boolean);
    procedure Card;
    procedure Flush(const A: TArea; Y: Integer; var B: TDrawBuffer);
    function  RowH(I: Integer): Integer;
    function  OnGrid: Boolean;
    procedure Leave;
    procedure Key(K: Word; M: Byte);
    procedure Typed(const S: AnsiString);
    procedure Press(X, Y: Integer; Twice: Boolean);
    procedure AskNew(const Text: AnsiString);
    procedure Change(Gone: Boolean);
    procedure WriteMail(I: Integer);
    procedure RunForm;
  end;

  PDayDlg = ^TDayDlg;
  TDayDlg = object(TToolWin)
    View: PDayView;
    procedure Make; virtual;
    procedure Poll; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    function  Place: LongInt; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

  { The lines of a form }
  PFormView = ^TFormView;
  TFormView = object(TView)
    In_: array of TInput;
    At_, Top_, Lab_: Integer;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Take;                      { the lines, as they are in the form }
    procedure Give;
    function  Lines_: Integer;
    procedure Pick_(N: Integer);
    function  ClipGet: AnsiString;
    procedure ClipPut(const S: AnsiString);
  end;

  { a reminder, in the corner }
  PRingView = ^TRingView;
  TRingView = object(TView)
    Text, Below: ShortString;
    procedure Draw; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

var
  Agd: TDay = nil;
  Ring: PRingView = nil;
  Open_: Boolean = False;                { its window is on the screen }
  Next_: QWord = 1;                      { when DayIdle is called again; 0: never }

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

function Pal_: PPalette;
const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @Pal;
end;

function CellsOf(const S: AnsiString): Integer;
begin
  Result := Chars(S, Length(S));
end;

{ As much of it as fits. The number of columns it takes }
function Say8(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte): Integer;
begin
  Result := CellsOf(S);
  if W <= 0 then Exit(0);
  if Result <= W then begin PutLong(B, X, W, S, C); Exit end;
  Result := W;
  if W > 12 then PutLong(B, X, W, Copy(S, 1, AtCol(S, W - 3)) + '...', C) else PutLong(B, X, W, Copy(S, 1, AtCol(S, W)), C);
end;

procedure SayRight(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte);
var
  N: Integer;
begin
  N := Min(CellsOf(S), W);
  Say8(B, X + W - N, N, S, C);
end;

{ The next line of a text that is W wide, and no words apart }
function NextPart(var S: AnsiString; W: Integer): AnsiString;
var
  I, E: Integer;
begin
  E := Pos(#10, S);
  if E = 0 then E := Length(S) + 1;
  Result := Copy(S, 1, E - 1);
  if CellsOf(Result) <= W then begin Delete(S, 1, E); Exit end;
  I := AtCol(Result, W);
  E := I + 1;
  while (E > 1) and (Result[E] <> ' ') do Dec(E);
  if E <= 1 then E := Max(I, 1);
  Result := TrimRight(Copy(Result, 1, E));
  Delete(S, 1, E);
  S := TrimLeft(S);
end;

{ ---- a reminder ---- }

procedure TRingView.Draw;
var
  B: TDrawBuffer;
  Y: Integer;
  C, F: Byte;
begin
  { the colours of a dialog, see TDayView.GetPalette }
  C := GetColor(37); F := GetColor(33);
  for Y := 0 to Size.Y - 1 do
  begin
    MoveChar(B, ' ', C, Size.X);
    if (Y = 0) or (Y = Size.Y - 1) then
    begin
      MoveChar(B, #205, F, Size.X);
      if Y = 0 then begin MoveChar(B, #201, F, 1); MoveChar(B[Size.X - 1], #187, F, 1); MoveStr(B[Size.X - 5], '[x]', F) end
      else begin MoveChar(B, #200, F, 1); MoveChar(B[Size.X - 1], #188, F, 1) end;
    end
    else begin
      MoveChar(B, #186, F, 1); MoveChar(B[Size.X - 1], #186, F, 1);
      if Y = 1 then begin MoveStr(B[2], #13, GetColor(39)); MoveStr(B[4], Text, GetColor(39)) end else MoveStr(B[4], Below, C);
    end;
    WriteLine(0, Y, Size.X, 1, B);
  end;
end;

procedure RingOff;
begin
  if Agd <> nil then Agd.Rings := nil;
  if Ring = nil then Exit;
  Dispose(Ring, Done);
  Ring := nil;
end;

procedure TRingView.HandleEvent(var Event: TEvent);
var
  Q: TPoint;
begin
  if (Event.What = evKeyDown) and (Event.KeyCode = kbEsc) then begin ClearEvent(Event); RingOff; Exit end;
  if Event.What <> evMouseDown then Exit;
  MakeLocal(Event.Where, Q);
  ClearEvent(Event);
  if (Q.Y = 0) and (Q.X >= Size.X - 5) then RingOff else CM_Day;
end;

procedure RingShow;
var
  S, L: ShortString;
  R: TRect;
  W, X: Integer;
begin
  { a menu or a question is not covered }
  if TheTopView <> nil then Exit;
  W := Min(Desktop^.Size.X - 2, 46);
  if (W < 20) or (Desktop^.Size.Y < 6) then Exit;
  U8On;
  S := Cut(RingText(Agd.Rings[High(Agd.Rings)]), W - 6);
  L := Tr('Alt-F11 shows it, Esc puts it away', 'Alt-F11 покажет, Esc уберёт');
  if Length(Agd.Rings) > 1 then L := '+' + Num(Length(Agd.Rings) - 1) + '. ' + L;
  L := CutCells(L, W - 6);
  U8Off;
  if (Ring <> nil) and (Ring^.Text = S) and (Ring^.Below = L) and (Application^.First = PView(Ring)) then Exit;
  X := Desktop^.Origin.X + Desktop^.Size.X - W - 1;
  R.Assign(X, Desktop^.Origin.Y + 1, X + W, Desktop^.Origin.Y + 5);
  if Ring = nil then
  begin
    Ring := New(PRingView, Init(R));
    Ring^.EventMask := evMouseDown or evKeyDown;
    Ring^.Options := (Ring^.Options and not ofSelectable) or ofPreProcess;
    Ring^.State := Ring^.State or sfShadow;
    Ring^.Text := S; Ring^.Below := L;
    Application^.Insert(Ring);
  end
  else begin
    Ring^.Text := S; Ring^.Below := L;
    if Ring^.Origin.X <> X then Ring^.Locate(R);
    { a window that was opened is over it }
    if Application^.First <> PView(Ring) then Ring^.MakeFirst;
    Ring^.DrawView;
  end;
end;

function Here_: Boolean;
begin
  U8On; Result := ToolPath(tlDay) <> ''; U8Off;
end;

function DayDue: Boolean;
begin
  Result := (Next_ > 0) and (NowMs >= Next_);
end;

procedure DayIdle;
begin
  if not DayDue then Exit;
  if Agd = nil then
  begin
    { reminders come also when nobody has opened it. The start of dn does not wait for that }
    if Next_ = 1 then begin Next_ := NowMs + 2500; Exit end;
    Next_ := 0;
    if not Here_ then Exit;
    U8On;
    if DayHere then Agd := TDay.Create;
    U8Off;
    if Agd = nil then Exit;
  end;
  U8On;
  Agd.Watch;
  if not Open_ then begin Agd.Watched := False; Agd.Tick; Agd.Error := ''; Agd.Say_ := '' end;
  U8Off;
  if Agd.Busy or Agd.Syncing then Next_ := NowMs + 30 else Next_ := NowMs + 1000;
  if Agd.Rings <> nil then RingShow;
end;

{ ---- the window ---- }

procedure TDayDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PDayView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TDayDlg.Poll;
begin
  View^.Poll;
end;

procedure TDayDlg.Bye;
begin
  Open_ := False;
  Agd.Watched := False;
  if (Agd.Sync <> nil) and (Agd.Sync.NeedPassword <> '') then Agd.Sync.Give('');
end;

function TDayDlg.Doc: AnsiString;
begin
  Result := 'day';
end;

function TDayDlg.Place: LongInt;
begin
  Result := Ord(Agd.Part);
end;

procedure Begin_;
begin
  U8On;
  if Agd = nil then Agd := TDay.Create;
  Agd.Arrive;
  U8Off;
  Open_ := True;
  if Next_ = 0 then Next_ := NowMs + 1000;
end;

procedure TDayDlg.Again(const ADoc: AnsiString; APlace: LongInt);
begin
  if Open_ or not Here_ then begin Missing := True; Exit end;
  Begin_;
  U8On;
  Agd.Go(TDayPart(EnsureRange(APlace, 0, Ord(High(TDayPart)))));
  View^.Title_;
  U8Off;
end;

constructor TDayView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcDay;
  Line := ''; Bad := False; Side := 0; Shown_ := 1; CellW := 0; CellH := 0; MailX := 0; MailRow := nil;
  FillChar(ListAt, SizeOf(TArea), 0); GridAt := ListAt; CardAt := ListAt;
  FillChar(TabX, SizeOf(TabX), 0);
end;

destructor TDayView.Done;
begin
  Line := ''; MailRow := nil;
  inherited Done;
end;

function TDayView.GetPalette: PPalette;
begin
  Result := Pal_;
end;

{ Coming back to it, perhaps from a note that was written }
procedure TDayView.SetState(AState: Word; Enable: Boolean);
begin
  inherited SetState(AState, Enable);
  if (AState and sfFocused = 0) or (Agd = nil) then Exit;
  if Enable and Agd.Loaded then begin U8On; Agd.Reload; U8Off end;
end;

procedure TDayView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

procedure TDayView.Title_;
begin
  PDayDlg(Owner)^.Named(Tr('Your day', 'Ваш день') + ' - ' + ToDos(DayTitle(Agd.Part)));
end;

function TDayView.OnGrid: Boolean;
begin
  Result := (Agd.Part = dpMonth) and (Side = 0);
end;

{ ---- drawing ---- }

{ Where everything is. An area without width is not shown }
procedure TDayView.Areas;
var
  W, H, N, K: Integer;
  How: TArrange;

  function Area(X, Y, AW, AH: Integer): TArea;
  begin
    Result.X0 := X; Result.Y0 := Y; Result.W := AW; Result.H := AH;
  end;

  { the list and the card share what is left below Y }
  procedure Below(Y, AH: Integer);
  begin
    if W >= 64 then
    begin
      ListAt := Area(0, Y, W div 2, AH);
      CardAt := Area(W div 2 + 1, Y, W - W div 2 - 1, AH);
    end
    else if AH >= 16 then
    begin
      ListAt := Area(0, Y, W, AH div 2);
      CardAt := Area(0, Y + AH div 2 + 1, W, AH - AH div 2 - 1);
    end
    else ListAt := Area(0, Y, W, AH);
  end;

begin
  W := Size.X; H := Max(Size.Y - 2, 1);
  GridAt := Area(0, 0, 0, 0); CardAt := GridAt;
  { the same question as in the window: see gui/dnglay.pas. A character is twice as high as it is wide }
  How := Arrange(W, H, 34, 30, 8, 8, 150);
  case Agd.Part of
    dpMonth:
      if How = arSide then
      begin
        { titles in the days when there is room for them }
        if W >= 114 then N := W * 62 div 100 else N := 37;
        GridAt := Area(0, 1, N, H);
        N := N + 1;
        ListAt := Area(N, 1, W - N, H);
        if H >= 12 then begin ListAt.H := H div 2; CardAt := Area(N, 2 + ListAt.H, W - N, H - ListAt.H - 1) end;
      end
      else if H >= 12 then
      begin
        { the month above its day }
        N := 8;
        if (W >= 70) and (H >= 28) then N := 2 + 6 * Max((H * 45 div 100 - 2) div 6, 1);
        GridAt := Area(0, 1, W, N);
        Below(N + 2, H - N - 1);
      end
      else ListAt := Area(0, 1, W, H);
    dpToday:
      case How of
        arSide:
          begin
            N := Max(W * 58 div 100, W - 56);
            K := 8;
            { room for a month with titles in it }
            if (W >= 170) and (H >= 28) then
            begin
              N := EnsureRange(W * 45 div 100, 80, 130);
              K := 2 + 6 * Max((H * 55 div 100 - 2) div 6, 2);
            end;
            ListAt := Area(0, 1, N, H);
            N := N + 1;
            CardAt := Area(N, 1, W - N, H);
            if H >= 16 then begin GridAt := Area(N, 1, W - N, K); CardAt.Y0 := K + 2; CardAt.H := H - K - 1 end;
          end;
        arStack:
          if W >= 64 then
          begin
            K := EnsureRange(H * 35 div 100, 8, 14);
            ListAt := Area(0, 1, W, H - K - 1);
            GridAt := Area(0, H - K + 1, 37, K);
            CardAt := Area(38, H - K + 1, W - 38, K);
          end
          else begin
            { the list, the month, and what is known when there is room for that too }
            K := 0;
            if H >= 26 then K := Max((H - 10) * 35 div 100, 6);
            ListAt := Area(0, 1, W, H - 9 - K - Ord(K > 0));
            GridAt := Area(0, 2 + ListAt.H, W, 8);
            if K > 0 then CardAt := Area(0, H - K + 1, W, K);
          end;
      else ListAt := Area(0, 1, W, H);
      end;
  else
    case How of
      arSide:
        begin
          N := Min(W * 46 div 100, 100);
          ListAt := Area(0, 1, N, H);
          CardAt := Area(N + 1, 1, W - N - 1, H);
        end;
      arStack:
        begin
          ListAt := Area(0, 1, W, H div 2);
          CardAt := Area(0, H div 2 + 2, W, H - H div 2 - 1);
        end;
    else ListAt := Area(0, 1, W, H);
    end;
  end;
end;

{ Writes a line of an area. Called inside U8On }
procedure TDayView.Flush(const A: TArea; Y: Integer; var B: TDrawBuffer);
begin
  U8Off;
  WriteLine(A.X0, A.Y0 + Y, A.W, 1, B);
  U8On;
end;

procedure TDayView.Tabs;
var
  B: TDrawBuffer;
  P, From: TDayPart;
  X, N: Integer;
  S: AnsiString;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  { the one that is seen is always among them }
  N := 0; From := Low(TDayPart);
  for P := From to Agd.Part do Inc(N, CellsOf(DayTitle(P)) + 2);
  while (N > Size.X) and (From < Agd.Part) do begin Dec(N, CellsOf(DayTitle(From)) + 2); Inc(From) end;
  X := 0;
  for P := Low(TDayPart) to High(TDayPart) do
  begin
    TabX[Ord(P)] := X;
    if P < From then Continue;
    S := ' ' + DayTitle(P) + ' ';
    { an account that needs the user }
    if (P = dpAccounts) and Agd.Trouble then S := ' ' + DayTitle(P) + '! ';
    if P = Agd.Part then N := Say8(B, X, Size.X - X, S, GetColor(6)) else N := Say8(B, X, Size.X - X, S, GetColor(1));
    Inc(X, N);
  end;
  TabX[High(TabX)] := X;
  MailX := Size.X;
  if Agd.Find <> '' then S := T8('Find: ', 'Поиск: ') + Agd.Find
  else begin
    S := '';
    N := MailNews;
    if Agd.Syncing then begin S := T8('Synchronising', 'Синхронизация'); if CellsOf(S) >= Size.X - X - 3 then S := '' end
    else if N > 0 then S := FromDos(Many(N, 'new message', 'new messages', 'новых писем'));
    if (CellsOf(S) < Size.X - X - 3) and not Agd.Syncing then MailX := Size.X - 1 - CellsOf(S);
  end;
  if S <> '' then
    if Agd.Find <> '' then SayRight(B, X + 2, Size.X - X - 3, S, GetColor(3))
    else if Agd.Syncing then SayRight(B, X + 2, Size.X - X - 3, S, GetColor(1))
    else if MailX < Size.X then Say8(B, MailX, Size.X - MailX - 1, S, GetColor(3));
  U8Off;
  WriteLine(0, 0, Size.X, 1, B);
  U8On;
end;

{ Words above a group have an empty line in front }
function TDayView.RowH(I: Integer): Integer;
begin
  if (Agd.Rows[I].Kind = dkHead) and (I > Agd.Top) then Result := 2 else Result := 1;
end;

procedure TDayView.ListRow(I: Integer; var B: TDrawBuffer; W: Integer; Active: Boolean);
var
  C, C2: Byte;
  X, E, N: Integer;
  S: AnsiString;
begin
  C := GetColor(5);
  with Agd.Rows[I] do
  begin
    if Kind = dkHead then
    begin
      N := Say8(B, 1, W - 2, Title, GetColor(7));
      if (Sub <> '') and (W - N > 16) then Say8(B, N + 3, W - N - 4, Sub, C);
      Exit;
    end;
    if Kind = dkWords then begin Say8(B, 1, W - 2, Title, C); Exit end;
    C2 := GetColor(7);
    if I = Agd.Cur then
    begin
      if Active then C := GetColor(6) else C := GetColor(7);
      C2 := C;
      MoveChar(B, ' ', C, W);
    end;
    X := 1; E := W - 1;
    case Kind of
      dkEvent: begin Say8(B, X, TimeW - 1, When_, C); Inc(X, TimeW) end;
      dkBirthday: begin Inc(X, TimeW); MoveChar(B[X - 3], #15, C2, 1) end;
      dkTask:
        begin
          if Agd.Part in [dpToday, dpMonth] then Inc(X, TimeW - 4);
          if Done then Put(B, X, 3, '[x]', C) else Put(B, X, 3, '[ ]', C);
          Inc(X, 4);
          if When_ <> '' then
          begin
            N := Min(CellsOf(When_), (E - X) div 2);
            if Late then SayRight(B, E - N, N, When_, C2) else SayRight(B, E - N, N, When_, C);
            Dec(E, N + 1);
          end;
          if (Priority in [1..4]) and not Done then begin MoveChar(B[E - 1], '!', C2, 1); Dec(E, 2) end;
        end;
      dkAccount:
        begin
          { its name, and below it on the card everything else }
          if Late then begin MoveChar(B[X], '!', C2, 1); if I <> Agd.Cur then C := C2 end else MoveChar(B[X], #251, C2, 1);
          Inc(X, 2);
          N := Min(CellsOf(When_), (E - X) div 2);
          SayRight(B, E - N, N, When_, C);
          Dec(E, N + 1);
        end;
      dkNote:
        begin
          if Agd.Part = dpToday then Inc(X, TimeW);
          N := Min(CellsOf(When_), (E - X) div 2);
          SayRight(B, E - N, N, When_, C);
          Dec(E, N + 1);
        end;
    end;
    { it comes again; it reminds }
    if Again and (Kind <> dkBirthday) then begin MoveChar(B[E - 1], #29, C, 1); Dec(E, 2) end;
    if Remind >= 0 then begin MoveChar(B[E - 1], #13, C, 1); Dec(E, 2) end;
    S := Title;
    if S = '' then S := T8('No title', 'Без названия');
    if Sub = '' then Say8(B, X, E - X, S, C)
    else begin
      { what else there is, in a second column when there is room }
      N := Say8(B, X, E - X, S, C);
      if (Kind in [dkPerson, dkNote]) and (N < (E - X) * 2 div 5) then N := (E - X) * 2 div 5;
      if E - X - N > 8 then
        if Kind in [dkPerson, dkNote] then Say8(B, X + N + 2, E - X - N - 2, Sub, C)
        else Say8(B, X + N, E - X - N, ', ' + Sub, C);
    end;
  end;
end;

procedure TDayView.List_;
var
  B: TDrawBuffer;
  I, Y, All: Integer;
  S: AnsiString;
  Active: Boolean;
begin
  Active := not OnGrid and GetState(sfFocused);
  with ListAt do
  begin
    if Agd.Cur > High(Agd.Rows) then Agd.Cur := High(Agd.Rows);
    if Agd.Cur < 0 then Agd.Cur := 0;
    if Agd.Top > High(Agd.Rows) then Agd.Top := Max(High(Agd.Rows), 0);
    { the cursor is seen, and the words above it when it is the first of its group }
    I := Agd.Cur;
    while (I > 0) and (I <= High(Agd.Rows)) and (Agd.Rows[I - 1].Kind = dkHead) do Dec(I);
    if I < Agd.Top then Agd.Top := I;
    repeat
      All := 0;
      for I := Agd.Top to Min(Agd.Cur, High(Agd.Rows)) do Inc(All, RowH(I));
      if (All <= H) or (Agd.Top >= Agd.Cur) then Break;
      Inc(Agd.Top);
    until False;
    { nothing is left empty below while there is more above }
    while Agd.Top > 0 do
    begin
      Dec(Agd.Top);
      All := 0;
      for I := Agd.Top to High(Agd.Rows) do Inc(All, RowH(I));
      if All > H then begin Inc(Agd.Top); Break end;
    end;
    Shown_ := 0;
    Y := 0;
    for I := Agd.Top to High(Agd.Rows) do
    begin
      if Y >= H then Break;
      if RowH(I) = 2 then
      begin
        MoveChar(B, ' ', GetColor(5), W);
        Flush(ListAt, Y, B);
        Inc(Y);
        if Y >= H then Break;
      end;
      MoveChar(B, ' ', GetColor(5), W);
      ListRow(I, B, W, Active);
      Flush(ListAt, Y, B);
      Inc(Y); Inc(Shown_);
    end;
    S := '';
    if (Agd.Rows = nil) and Agd.Loaded then
      if Agd.Find <> '' then S := T8('Nothing here has ', 'Ничего не найдено: ') + Agd.Find
      else case Agd.Part of
        dpTasks: S := T8('No tasks. Ctrl-N makes one', 'Задач нет. Ctrl-N - новая');
        dpPeople: S := T8('No contacts. Ctrl-N makes one, and Enter on a .vcf file in the panels adds its people',
                          'Контактов нет. Ctrl-N - новый; Enter на файле .vcf в панели добавит людей из него');
        dpNotes: S := T8('No notes. Ctrl-N makes one', 'Заметок нет. Ctrl-N - новая');
        dpAccounts: S := T8('No accounts. Your day is kept on this computer. Ctrl-N adds a server, such as iCloud, Nextcloud, Google or Microsoft, so that your phone shows the same',
                            'Серверов нет: ваш день хранится на этом компьютере. Ctrl-N добавит сервер, например iCloud, Nextcloud, Google или Microsoft, и телефон покажет то же самое');
      end;
    while Y < H do
    begin
      MoveChar(B, ' ', GetColor(5), W);
      if (Y > 0) and (S <> '') then Say8(B, 2, W - 4, NextPart(S, W - 4), GetColor(5));
      Flush(ListAt, Y, B);
      Inc(Y);
    end;
  end;
end;

procedure TDayView.Grid(Active: Boolean);
var
  B: TDrawBuffer;
  Y, Week, I, K, X, Left_, N, Room: Integer;
  D: TDateTime;
  L: TDayRows;
  C: Byte;
  S: AnsiString;
begin
  with GridAt do
  begin
    CellW := W div 7;
    CellH := Max((H - 2) div 6, 1);
    if CellW < 10 then begin CellW := Min(CellW, 5); CellH := Min(CellH, 2) end;
    Left_ := 0;
    if CellW <= 5 then Left_ := (W - CellW * 7) div 2;
    for Y := 0 to H - 1 do
    begin
      MoveChar(B, ' ', GetColor(5), W);
      if Y = 0 then
      begin
        Say8(B, Left_ + 1, W - 10, MonthTitle(Agd.Date), GetColor(7));
        MoveChar(B[Left_ + CellW * 7 - 4], #17, GetColor(5), 1);
        MoveChar(B[Left_ + CellW * 7 - 2], #16, GetColor(5), 1);
      end
      else if Y = 1 then
        for I := 0 to 6 do Say8(B, Left_ + I * CellW + 1, CellW - 1, DayShort(Agd.GridFrom + I), GetColor(5))
      else begin
        Week := (Y - 2) div CellH;
        if Week <= 5 then
          for I := 0 to 6 do
          begin
            X := Left_ + I * CellW;
            D := Agd.GridFrom + Week * 7 + I;
            C := GetColor(5);
            if Trunc(D) = Trunc(Agd.Date) then
            begin
              if Active then C := GetColor(6) else C := GetColor(7);
              if Active and ((CellW > 5) or ((Y - 2) mod CellH = 0)) then MoveChar(B[X], ' ', C, CellW - Ord(CellW > 5));
            end;
            L := Agd.OnDate(D);
            K := (Y - 2) mod CellH;
            if K = 0 then
            begin
              S := IntToStr(DayOf(D));
              if Length(S) < 2 then S := ' ' + S;
              { the days of another month have only a point }
              if (MonthOf(D) <> MonthOf(Agd.Date)) and (CellW <= 5) then MoveChar(B[X + 2], #250, C, 1)
              else if Trunc(D) = Trunc(Now) then
              begin
                if C = GetColor(5) then C := GetColor(7);
                Put(B, X, 4, '[' + ToDos(Trim(S)) + ']', C);
              end
              else Put(B, X + 1, 2, ToDos(S), C);
              if (L <> nil) and ((CellW > 5) or (MonthOf(D) = MonthOf(Agd.Date))) then
                if CellW <= 5 then begin if Trunc(D) <> Trunc(Now) then MoveChar(B[X + 3], #7, C, 1) end
                else if CellH = 1 then for N := 0 to Min(High(L), 2) do MoveChar(B[X + 5 + N], #7, C, 1);
            end
            else if (CellW > 5) and (K <= CellH - 1) then
            begin
              { as many as fit, and how many more there are }
              Room := CellH - 1;
              if (Length(L) > Room) and (K = Room) then S := '+' + IntToStr(Length(L) - Room + 1)
              else if K <= Length(L) then
              begin
                S := L[K - 1].Title;
                if not L[K - 1].AllDay and (L[K - 1].Kind = dkEvent) and (Trunc(L[K - 1].Start) = Trunc(D)) and (CellW > 17) then S := ClockText(L[K - 1].Start) + ' ' + S;
              end
              else S := '';
              Say8(B, X + 1, CellW - 3, S, C);
            end;
          end;
      end;
      Flush(GridAt, Y, B);
    end;
  end;
end;

{ Everything about the row under the cursor }
procedure TDayView.Card;
var
  B: TDrawBuffer;
  Y, I, Lab_: Integer;

  procedure Line_(const Lab, Text: AnsiString; C: Byte; Fact: Integer = -1);
  begin
    if Y >= CardAt.H then Exit;
    MoveChar(B, ' ', GetColor(5), CardAt.W);
    if Lab <> '' then Say8(B, 1, Lab_ - 2, Lab, GetColor(5));
    if Lab <> #1 then Say8(B, 1, CardAt.W - 2, Text, C);
    SetLength(MailRow, Y + 1);
    MailRow[Y] := Fact;
    Flush(CardAt, Y, B);
    Inc(Y);
  end;

  procedure Fact(const Lab, Text: AnsiString; Which: Integer);
  var
    S: AnsiString;
    First: Boolean;
    C: Byte;
  begin
    S := Text; First := True;
    C := GetColor(5);
    if Which >= 0 then C := GetColor(7);
    while (S <> '') and (Y < CardAt.H) do
    begin
      MoveChar(B, ' ', GetColor(5), CardAt.W);
      if First then Say8(B, 1, Lab_ - 2, Lab, GetColor(5));
      First := False;
      Say8(B, Lab_, CardAt.W - Lab_ - 1, NextPart(S, CardAt.W - Lab_ - 1), C);
      SetLength(MailRow, Y + 1);
      MailRow[Y] := Which;
      Flush(CardAt, Y, B);
      Inc(Y);
    end;
  end;

  procedure Words(const Text: AnsiString; C: Byte; Indent: Integer = 0);
  var
    S, P: AnsiString;
    First: Boolean;
  begin
    S := Text; First := True;
    while (S <> '') and (Y < CardAt.H) do
    begin
      P := NextPart(S, CardAt.W - 2 - Indent);
      if not First then P := StringOfChar(' ', Indent) + P;
      Line_('', P, C);
      First := False;
    end;
  end;

  procedure Note;
  var
    V, L: AnsiString;
    K, N: Integer;
  begin
    V := StringReplace(StringReplace(Agd.NoteText, '**', '', [rfReplaceAll]), #13, '', [rfReplaceAll]);
    while (V <> '') and (Y < CardAt.H) do
    begin
      K := Pos(#10, V);
      if K = 0 then K := Length(V) + 1;
      L := TrimRight(Copy(V, 1, K - 1));
      Delete(V, 1, K);
      N := Length(L) - Length(TrimLeft(L));
      if L = '' then Line_('', '', GetColor(5))
      else if L[1] = '#' then
      begin
        while (L <> '') and (L[1] = '#') do Delete(L, 1, 1);
        Words(Trim(L), GetColor(7));
      end
      else if (Copy(L, N + 1, 2) = '- ') or (Copy(L, N + 1, 2) = '* ') then
      begin
        L[N + 1] := '-';
        if (Copy(L, N + 3, 3) = '[ ]') or (LowerCase(Copy(L, N + 3, 3)) = '[x]') then begin Delete(L, N + 1, 2); Words(L, GetColor(5), N + 4) end
        else Words(L, GetColor(5), N + 2);
      end
      else Words(L, GetColor(5));
    end;
  end;

var
  J: Integer;
  S, V: AnsiString;
begin
  Y := 0; MailRow := nil;
  Lab_ := LabelW;
  if CardAt.W >= 46 then Inc(Lab_, 6);
  I := Agd.Now_;
  if I >= 0 then
    with Agd.Rows[I] do
      if Kind = dkNote then Note
      else begin
        S := Title;
        if S = '' then S := T8('No title', 'Без названия');
        Words(S, GetColor(7));
        if (Kind <> dkPerson) and (Start > 0) then Words(WhenLong(Agd.Rows[I]), GetColor(5));
        if Kind = dkBirthday then Words(Sub, GetColor(5));
        Line_('', '', GetColor(5));
        if Agd.FactsOf = Id + #9 + Which then
          for J := 0 to High(Agd.Facts) do
          begin
            V := Agd.Facts[J].Value;
            case Agd.Facts[J].Key of
              'title', 'name', 'kind', 'start', 'end', 'allday', 'zone', 'due', 'done': Continue;
              'priority':
                case StrToIntDef(V, 0) of
                  1..4: V := T8('High', 'Высокая'); 5: V := T8('Medium', 'Средняя'); 6..9: V := T8('Low', 'Низкая');
                else V := '';
                end;
              'repeat': if V <> '' then V := RepeatText(V);
              'reminder': if V <> '' then V := RemindText(StrToIntDef(V, 0));
              'birthday': if Copy(V, 1, 2) <> '--' then V := DayIn(V);
            end;
            V := Trim(StringReplace(V, #13, '', [rfReplaceAll]));
            if V = '' then Continue;
            if Agd.Facts[J].Key = 'mail' then Fact(FactTitle(Agd.Facts[J]), V, J) else Fact(FactTitle(Agd.Facts[J]), V, -1);
          end;
      end;
  while Y < CardAt.H do Line_('', '', GetColor(5));
end;

procedure TDayView.Draw;
var
  B: TDrawBuffer;
  C: Byte;
  S: AnsiString;

  { the lines at the left of an area and above it, where another one is }
  procedure Edges(const A: TArea);
  var
    Y: Integer;
    Up: Boolean;
  begin
    if A.W <= 0 then Exit;
    MoveChar(B, #179, GetColor(5), 1);
    if A.X0 > 0 then for Y := A.Y0 to A.Y0 + A.H - 1 do WriteLine(A.X0 - 1, Y, 1, 1, B);
    if A.Y0 = 1 then Exit;
    MoveChar(B, #196, GetColor(5), A.W + 1);
    if A.X0 = 0 then begin WriteLine(0, A.Y0 - 1, A.W, 1, B); Exit end;
    { where the two lines meet: is there one above it, too? }
    Up := (ListAt.X0 = A.X0) and (ListAt.Y0 < A.Y0) or (GridAt.X0 = A.X0) and (GridAt.Y0 < A.Y0) and (GridAt.W > 0);
    if Up then MoveChar(B, #195, GetColor(5), 1) else MoveChar(B, #194, GetColor(5), 1);
    WriteLine(A.X0 - 1, A.Y0 - 1, A.W + 1, 1, B);
  end;

begin
  if Agd = nil then begin inherited Draw; Exit end;
  HideCursor;
  U8On;
  Areas;
  Tabs;
  List_;
  if GridAt.W > 0 then Grid(OnGrid and GetState(sfFocused));
  if CardAt.W > 0 then Card;
  { the lines between }
  U8Off;
  Edges(ListAt); Edges(GridAt); Edges(CardAt);
  U8On;
  MoveChar(B, ' ', GetColor(1), Size.X);
  if Line <> '' then
  begin
    C := GetColor(1);
    if Bad then C := GetColor(3);
    Say8(B, 1, Size.X - 2, Line, C);
  end
  else begin
    if OnGrid then S := T8('The arrows go from day to day, PgUp and PgDn from month to month, Home to today', 'Стрелки - по дням, PgUp и PgDn - по месяцам, Home - сегодня')
    else if Agd.Part = dpPeople then S := T8('Typing finds somebody, F2 writes a letter', 'Набор текста ищет, F2 - написать письмо')
    else if Agd.Part = dpAccounts then S := T8('Ctrl-R synchronises now. dn also does it by itself: after a change, and every 15 minutes', 'Ctrl-R - синхронизировать сейчас. dn делает это и сам: после изменений и каждые 15 минут')
    else if Agd.Part = dpNotes then S := T8('Typing finds in all notes. They are files in the folder Day', 'Набор текста ищет во всех заметках. Это файлы в папке Day')
    else S := T8('Ctrl-N makes something new in one line, such as: Dentist tomorrow 14:00-15:00', 'Ctrl-N - новое одной строкой, например: Врач завтра 14:00-15:00');
    Say8(B, 1, Size.X - 2, S, GetColor(2));
  end;
  U8Off;
  WriteLine(0, Size.Y - 1, Size.X, 1, B);
end;

{ ---- the form ---- }

procedure TFormView.Give;
var
  I: Integer;
begin
  SetLength(In_, Length(Agd.Form.F));
  for I := 0 to High(In_) do begin InputSet(In_[I], Agd.Form.F[I].Value); In_[I].Anchor := In_[I].Caret end;
end;

procedure TFormView.Take;
var
  I: Integer;
begin
  for I := 0 to High(In_) do if Agd.Form.F[I].Names = nil then Agd.Form.F[I].Value := In_[I].Text;
end;

constructor TFormView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcDay;
  In_ := nil;
  Give;
  At_ := 0; Top_ := 0;
  Lab_ := LabelW;
  if Size.X >= 60 then Inc(Lab_, 5);
end;

destructor TFormView.Done;
begin
  In_ := nil;
  inherited Done;
end;

function TFormView.GetPalette: PPalette;
begin
  Result := Pal_;
end;

function TFormView.ClipGet: AnsiString;
begin
  Result := '';
  U8Off;
  SetString(Result, PAnsiChar(PlatClipboardGet), Length(PlatClipboardGet));
  U8On;
  if not ValidUtf8(Result) then Result := FromDos(Result);
end;

procedure TFormView.ClipPut(const S: AnsiString);
begin
  PlatClipboardSet(S);
end;

{ below them: an empty line, and what is said }
function TFormView.Lines_: Integer;
begin
  Result := Max(Size.Y - 2, 1);
end;

procedure TFormView.Pick_(N: Integer);
begin
  Take;
  if Agd.Pick_(At_, N) then Give;
end;

procedure TFormView.Draw;
var
  B: TDrawBuffer;
  Y, I, N, Off, X, X2: Integer;
  C: Byte;
  Here: Boolean;
  S: AnsiString;
begin
  Here := GetState(sfFocused);
  if At_ < Top_ then Top_ := At_;
  if At_ >= Top_ + Lines_ then Top_ := At_ - Lines_ + 1;
  HideCursor;
  N := Size.X - Lab_ - 1;
  for Y := 0 to Size.Y - 1 do
  begin
    U8On;
    MoveChar(B, ' ', GetColor(1), Size.X);
    I := Top_ + Y;
    if (Y < Lines_) and (I <= High(In_)) then
      with Agd.Form.F[I] do
      begin
        C := GetColor(2);
        if (I = At_) and Here then C := GetColor(3);
        Say8(B, 1, Lab_ - 2, Title, C);
        C := GetColor(9);
        MoveChar(B[Lab_], ' ', C, N);
        if Names <> nil then
        begin
          if (I = At_) and Here then MoveChar(B[Lab_], ' ', GetColor(10), N);
          if (I = At_) and Here then C := GetColor(10);
          MoveChar(B[Lab_], #17, C, 1); MoveChar(B[Lab_ + N - 1], #16, C, 1);
          Say8(B, Lab_ + 2, N - 4, Names[Pick], C);
        end
        else begin
          Off := 0;
          S := In_[I].Text;
          if Key = 'password' then S := StringOfChar('*', Chars(S, Length(S)));
          if I = At_ then Off := Max(Chars(In_[I].Text, In_[I].Caret) - (N - 3), 0);
          PutLong(B, Lab_ + 1, N - 1, Copy(S, 1 + AtCol(S, Off), 900), C);
          if (I = At_) and Here then
          begin
            X := Chars(In_[I].Text, Min(In_[I].Anchor, In_[I].Caret)) - Off; X2 := Chars(In_[I].Text, Max(In_[I].Anchor, In_[I].Caret)) - Off;
            X := Max(X, 0); X2 := Min(X2, N - 1);
            if X2 > X then MoveChar(B[Lab_ + 1 + X], #0, GetColor(10), X2 - X);
            SetCursor(Lab_ + 1 + Chars(In_[I].Text, In_[I].Caret) - Off, Y);
            ShowCursor;
          end;
        end;
      end
    else if Y = Size.Y - 1 then
    begin
      C := GetColor(1);
      S := '';
      if Agd.FormErr <> '' then begin S := Agd.FormErr; C := GetColor(3) end
      else if Agd.FormNote <> '' then S := Agd.FormNote + T8(' Esc stops it', ' Esc - прервать')
      else if Here and (At_ <= High(In_)) then
        if Agd.Form.F[At_].Names <> nil then S := T8('Left and right choose', 'Стрелки влево и вправо - выбор')
        else if Agd.Form.F[At_].Ghost <> '' then S := T8('Such as: ', 'Например: ') + Agd.Form.F[At_].Ghost;
      Say8(B, 1, Size.X - 2, S, C);
    end;
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
end;

procedure TFormView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
begin
  inherited HandleEvent(Event);
  case Event.What of
    evBroadcast: if (Event.Command = cmReceivedFocus) or (Event.Command = cmReleasedFocus) then DrawView;
    evMouseDown:
      begin
        MakeLocal(Event.Where, Q);
        ClearEvent(Event);
        if (Q.Y >= Lines_) or (Top_ + Q.Y > High(In_)) then Exit;
        At_ := Top_ + Q.Y;
        U8On;
        if (Agd.Form.F[At_].Names <> nil) and (Q.X >= Lab_) then
          if Q.X < Lab_ + 2 then Pick_(-1) else Pick_(1);
        U8Off;
        DrawView;
      end;
    evKeyDown:
      begin
        E := Event;
        U8On;
        K := KeyOf(E, M, Ch);
        U8Off;
        if (E.KeyCode = kbAltX) or (K = kkF1) or (K = kkEsc) or (K = kkEnter) or ((K = 0) and (Ch = '')) then Exit;
        if (K = kkF2) or (K = Ord('S')) and (M = kmCtrl) then
        begin
          Event.What := evCommand; Event.Command := cmOK; Event.InfoPtr := nil;
          PutEvent(Event);
          ClearEvent(Event);
          Exit;
        end;
        { from the last line to the buttons, and back }
        if (K = kkDown) or (K = kkTab) and (M = 0) then
          if At_ < High(In_) then begin Inc(At_); In_[At_].Caret := Length(In_[At_].Text); In_[At_].Anchor := In_[At_].Caret end
          else begin At_ := 0; Event.KeyCode := kbTab; Exit end
        else if (K = kkUp) or (K = kkTab) then
          if At_ > 0 then begin Dec(At_); In_[At_].Caret := Length(In_[At_].Text); In_[At_].Anchor := In_[At_].Caret end
          else begin At_ := High(In_); Event.KeyCode := kbShiftTab; Exit end
        else begin
          U8On;
          Agd.FormErr := '';
          if Agd.Form.F[At_].Names <> nil then
          begin
            if (K = kkLeft) or (Ch = '-') then Pick_(-1) else if (K = kkRight) or (K = kkSpace) or (Ch = '+') then Pick_(1);
          end
          else if Ch <> '' then InputInsert(In_[At_], Ch)
          { a password is not for the clipboard }
          else if (Agd.Form.F[At_].Key = 'password') and (M and kmCtrl <> 0) and ((K = Ord('C')) or (K = Ord('X'))) then
          else InputKey(In_[At_], K, M, @ClipGet, @ClipPut);
          U8Off;
        end;
        ClearEvent(Event);
        DrawView;
      end;
  end;
end;

{ The form is filled in and saved, or left. Called inside U8On }
procedure TDayView.RunForm;
var
  W: PDialog;
  V: PFormView;
  R: TRect;
  X: Integer;
  T, Most: QWord;
  S: ShortString;
  E: TEvent;
  Note: AnsiString;

  procedure Button_(const Text: ShortString; Cmd, Look_: Word);
  begin
    R.Assign(X, W^.Size.Y - 3, X + CStrLen(Text) + 5, W^.Size.Y - 1);
    W^.Insert(New(PButton, Init(R, Text, Cmd, Look_)));
    X := R.B.X + 1;
  end;

begin
  Agd.FormNew := False;
  S := ' ' + Cut(Agd.Form.Title, 50) + ' ';
  U8Off;
  R.Assign(0, 0, Min(72, Desktop^.Size.X - 2), Min(Max(Length(Agd.Form.F), 4 * Ord(Agd.Form.F[0].Key = 'service')) + 8, Desktop^.Size.Y));
  W := New(PDialog, Init(R, S));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := hcDay;
  X := 3;
  R.Assign(1, 2, W^.Size.X - 1, W^.Size.Y - 4);
  U8On; V := New(PFormView, Init(R)); U8Off;
  W^.Insert(V);
  if Agd.Form.Kind = dkAccount then Button_(Tr('~C~onnect', '~П~одключить'), cmOK, bfDefault) else Button_(Tr('~S~ave', 'Со~х~ранить'), cmOK, bfDefault);
  Button_(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  repeat
    V^.Select;
    if Desktop^.ExecView(W) <> cmOK then Break;
    U8On;
    V^.Take;
    Agd.FormDone := False; Agd.Error := '';
    Agd.Save;
    T := NowMs;
    Most := 20000; Note := '';
    { a server is slower, and somebody who signs in in the browser even more }
    if Agd.FormWait then begin Most := 600000; U8Off; Desktop^.Insert(W); U8On end;
    while not Agd.FormDone and (Agd.FormErr = '') do
    begin
      Agd.Tick;
      if Agd.FormWait then
      begin
        U8Off;
        if Agd.FormNote <> Note then V^.DrawView;
        Note := Agd.FormNote;
        GetKeyEvent(E);
        U8On;
        if (E.What = evKeyDown) and (E.KeyCode = kbEsc) then begin Agd.LeaveForm; Agd.FormErr := T8('Stopped', 'Остановлено') end;
      end;
      if Agd.Error <> '' then begin Agd.FormErr := Agd.Error; Agd.Error := '' end;
      if NowMs - T > Most then Agd.FormErr := T8('It takes too long. Try again', 'Слишком долго. Попробуйте ещё раз');
      PlatSleepMs(3);
    end;
    U8Off;
    if Most > 20000 then Desktop^.Delete(W);
  until Agd.FormDone;
  if Agd.FormDone then begin Agd.FormDone := False; Say(Agd.FormSaid) end;
  Agd.LeaveForm;
  Dispose(W, Done);
  U8On;
end;

{ ---- keys ---- }

procedure TDayView.Leave;
begin
  U8Off;
  PDayDlg(Owner)^.EndModal(cmCancel);
  U8On;
end;

{ A line to type in, with an example below it. Called inside U8On }
function AskBelow(const T, ALabel, Hint: ShortString; var S: AnsiString; Hist: Word): Boolean;
var
  W: PDialog;
  L: PInputLine;
  R: TRect;
  X: Integer;
  V: ShortString;

  procedure Button_(const Text: ShortString; Cmd, Look_: Word);
  begin
    R.Assign(X, W^.Size.Y - 3, X + CStrLen(Text) + 5, W^.Size.Y - 1);
    W^.Insert(New(PButton, Init(R, Text, Cmd, Look_)));
    X := R.B.X + 1;
  end;

begin
  V := ToDos(S);
  U8Off;
  R.Assign(0, 0, Min(72, Desktop^.Size.X - 2), 10);
  W := New(PDialog, Init(R, ' ' + Copy(T, 1, R.B.X - 12) + ' '));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := hcDay;
  R.Assign(3, 3, W^.Size.X - 6, 4);
  L := New(PInputLine, Init(R, 240));
  W^.Insert(L);
  R.Assign(W^.Size.X - 6, 3, W^.Size.X - 3, 4);
  W^.Insert(New(PHistory, Init(R, L, Hist)));
  R.Assign(2, 2, W^.Size.X - 3, 3);
  W^.Insert(New(PLabel, Init(R, ALabel, L)));
  R.Assign(3, 4, W^.Size.X - 3, 6);
  W^.Insert(New(PStaticText, Init(R, Plain(Hint) + ' ')));
  X := 3;
  Button_(Tr('~O~K', '~О~К'), cmOK, bfDefault);
  Button_(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  L^.SetData(V);
  L^.Select;
  Result := Desktop^.ExecView(W) = cmOK;
  if Result then L^.GetData(V);
  Dispose(W, Done);
  U8On;
  if Result then S := FromDos(V);
end;

procedure TDayView.AskNew(const Text: AnsiString);
var
  T, L, H: ShortString;
  S: AnsiString;
begin
  { it has a form }
  if Agd.Part = dpAccounts then begin Agd.New(''); Exit end;
  L := Tr('~I~n one line', '~О~дной строкой'); H := '';
  case Agd.Part of
    dpPeople: begin T := Tr('New contact', 'Новый контакт'); L := Tr('~N~ame', '~И~мя') end;
    dpNotes: begin T := Tr('New note', 'Новая заметка'); L := Tr('~T~itle', '~Н~азвание') end;
    dpTasks: begin T := Tr('New task', 'Новая задача'); H := Tr('Such as: Pay the rent friday !! #Home. ! is its priority, # its list', 'Например: Оплатить счёт пятница !! #Дом. ! - важность, # - список') end;
    dpMonth: begin T := Tr('New on ', 'Новое: ') + ToDos(DateText(Agd.Date)); H := Tr('Such as: Dentist 14:00-15:00 @Main street. Without a time it is all day', 'Например: Врач 14:00-15:00 @Невский 5. Без времени - на весь день') end;
  else begin T := Tr('New appointment or task', 'Новая встреча или задача'); H := Tr('Such as: Dentist tomorrow 14:00-15:00 @Main street. Without a day it is a task', 'Например: Врач завтра 14:00-15:00 @Невский 5. Без дня это задача') end;
  end;
  S := Text;
  if AskBelow(T, L, H, S, hsDayNew) and (Trim(S) <> '') then Agd.New(S);
end;

{ One of those that come again, or all? }
function OneOrAll(const T, Text: ShortString): Word;
var
  W: PDialog;
  R: TRect;
  X: Integer;

  procedure Button_(const Text: ShortString; Cmd, Look_: Word);
  begin
    R.Assign(X, W^.Size.Y - 3, X + CStrLen(Text) + 5, W^.Size.Y - 1);
    W^.Insert(New(PButton, Init(R, Text, Cmd, Look_)));
    X := R.B.X + 1;
  end;

begin
  U8Off;
  R.Assign(0, 0, 56, 9);
  W := New(PDialog, Init(R, T));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := hcDay;
  R.Assign(3, 2, 53, 5);
  W^.Insert(New(PStaticText, Init(R, Text)));
  X := 3;
  Button_(Tr('~O~nly this one', '~Т~олько эту'), cmYes, bfDefault);
  Button_(Tr('~A~ll of them', '~В~се'), cmNo, bfNormal);
  Button_(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  W^.SelectNext(False);
  Result := Desktop^.ExecView(W);
  Dispose(W, Done);
  U8On;
end;

procedure TDayView.Change(Gone: Boolean);
var
  A: Word;
  T: ShortString;
begin
  if Agd.Now_ < 0 then Exit;
  A := cmNo;
  with Agd.Rows[Agd.Cur] do
  begin
    if Gone and (Kind = dkBirthday) then begin Say(T8('This is the birthday of a contact', 'Это день рождения из контактов'), True); Exit end;
    if Gone and (Kind = dkAccount) then
    begin
      if Confirm(Tr('Remove ', 'Убрать ') + Cut(Title, 40) + Tr(' from dn? Everything stays on the server, and what was received stays here too. Only the settings and the password go.',
        ' из dn? На сервере всё останется, полученное останется и здесь. Удалятся только настройки и пароль.'), mfYesButton + mfNoButton) = cmYes then Agd.Remove(False);
      Exit;
    end;
    if (Which <> '') and (Kind = dkEvent) then
    begin
      if Gone then T := Tr(' Delete ', ' Удалить ') else T := Tr(' Change ', ' Изменить ');
      A := OneOrAll(T, Plain(Cut(Title, 40)) + #13 + Tr('It comes again. Only the one of ', 'Повторяется. Только эту (') + ToDos(DateText(Start)) + Tr(', or all of them?', ') или все?'));
    end;
  end;
  if A = cmCancel then Exit;
  if Gone then Agd.Remove(A = cmYes) else Agd.Edit(A = cmYes);
end;

{ A letter to somebody: to the address I of what is shown, or the first }
procedure TDayView.WriteMail(I: Integer);
var
  J: Integer;
  S: AnsiString;
begin
  if I < 0 then for J := High(Agd.Facts) downto 0 do if Agd.Facts[J].Key = 'mail' then I := J;
  if I < 0 then begin Say(T8('There is no mail address', 'Адреса почты нет'), True); Exit end;
  S := Agd.Facts[I].Value;
  if Agd.Now_ >= 0 then if Agd.Rows[Agd.Cur].Kind = dkPerson then S := Agd.Rows[Agd.Cur].Title + ' <' + S + '>';
  U8Off;
  CM_MailTo(S);
  U8On;
end;

procedure TDayView.Key(K: Word; M: Byte);
var
  I: Integer;
  S: AnsiString;

  procedure ToPart(N: Integer);
  begin
    Side := 0;
    Agd.Go(TDayPart((Ord(Agd.Part) + N + Ord(High(TDayPart)) + 1) mod (Ord(High(TDayPart)) + 1)));
    Title_;
  end;

begin
  I := Ord(Bad);
  Say('');
  if (I = 1) and (K = kkEsc) then Exit;
  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('N'): begin AskNew(''); Exit end;
      Ord('Z'): begin Agd.Undo; Exit end;
      Ord('R'): begin Agd.Reload; if Agd.SyncNow then Say(T8('Synchronising...', 'Синхронизация...')) else Say(T8('Refreshed', 'Обновлено')); Exit end;
    end;
  { as in the mail }
  if (M = kmAlt) and (K = kkF1) then begin Side := 0; Agd.Go(dpAccounts); Title_; Exit end;
  if M and not kmShift <> 0 then Exit;
  case K of kkEnter, kkSpace, kkF2, kkF4, kkF8, kkDel, kkIns: Agd.Settle end;
  if OnGrid then
    case K of
      kkLeft: begin Agd.GoDate(Agd.Date - 1); Exit end;
      kkRight: begin Agd.GoDate(Agd.Date + 1); Exit end;
      kkUp: begin Agd.GoDate(Agd.Date - 7); Exit end;
      kkDown: begin Agd.GoDate(Agd.Date + 7); Exit end;
      kkPgUp: begin Agd.GoDate(IncMonth(Agd.Date, -1)); Exit end;
      kkPgDn: begin Agd.GoDate(IncMonth(Agd.Date, 1)); Exit end;
      kkHome: begin Agd.GoDate(Now); Exit end;
      kkEnter, kkSpace: begin if Agd.Now_ >= 0 then Side := 1 else AskNew(''); Exit end;
      kkF4, kkF8, kkDel: if Agd.Now_ >= 0 then Side := 1;
    end;
  case K of
    kkEsc, kkF10:
      if Agd.Find <> '' then Agd.Look('')
      else if (Agd.Part = dpMonth) and (Side = 1) then Side := 0
      else Leave;
    kkTab: if M = kmShift then ToPart(-1) else ToPart(1);
    kkLeft: if Agd.Part = dpMonth then Side := 0;
    kkUp: Agd.Step(-1);
    kkDown: Agd.Step(1);
    kkPgUp: Agd.Step(1 - Max(Shown_, 2));
    kkPgDn: Agd.Step(Max(Shown_, 2) - 1);
    kkHome: begin Agd.GoRow(0); Agd.Top := 0 end;
    kkEnd: Agd.GoRow(High(Agd.Rows));
    kkBack:
      if Agd.Find <> '' then
      begin
        I := Length(Agd.Find);
        while (I > 1) and (Ord(Agd.Find[I]) and $C0 = $80) do Dec(I);
        Agd.Look(Copy(Agd.Find, 1, I - 1));
      end;
    kkSpace, kkIns: Agd.Toggle;
    kkEnter, kkF4, kkF3: Change(False);
    kkF2: if Agd.Part <> dpAccounts then WriteMail(-1);
    kkF7:
      begin
        S := Agd.Find;
        if AskLine(Tr('Find', 'Поиск'), Tr('~W~ords', '~С~лова'), S, hsDayFind) then Agd.Look(S);
      end;
    kkF8, kkDel: Change(True);
    kkF9: if Agd.Part = dpMonth then Agd.DayNote(Agd.Date) else Agd.DayNote(Now);
  end;
end;

{ What is typed looks for it }
procedure TDayView.Typed(const S: AnsiString);
begin
  if OnGrid then Exit;
  Say('');
  Agd.Find := Agd.Find + S;
  Agd.LookOn;
end;

{ ---- events ---- }

procedure TDayView.Press(X, Y: Integer; Twice: Boolean);
var
  I, N: Integer;

  function In_(const A: TArea): Boolean;
  begin
    Result := (X >= A.X0) and (X < A.X0 + A.W) and (Y >= A.Y0) and (Y < A.Y0 + A.H);
  end;

begin
  Say('');
  if Y = 0 then
  begin
    for I := 0 to Ord(High(TDayPart)) do
      if (X >= TabX[I]) and (X < TabX[I + 1]) then begin Side := 0; Agd.Go(TDayPart(I)); Title_; Exit end;
    if X >= MailX then begin U8Off; CM_Mail(nil); U8On end;
    Exit;
  end;
  if In_(ListAt) then
  begin
    if Agd.Part = dpMonth then Side := 1;
    N := ListAt.Y0;
    for I := Agd.Top to High(Agd.Rows) do
    begin
      Inc(N, RowH(I));
      if N <= Y then Continue;
      if (Y < N - 1) or (Agd.Rows[I].Kind <= dkWords) then Exit;
      Agd.Cur := I;
      N := 1;
      if Agd.Part in [dpToday, dpMonth] then N := TimeW - 3;
      if (Agd.Rows[I].Kind = dkTask) and (X - ListAt.X0 >= N) and (X - ListAt.X0 < N + 3) then Agd.Toggle
      else if Twice then Key(kkEnter, 0);
      Exit;
    end;
  end
  else if In_(GridAt) then
  begin
    N := GridAt.X0;
    if CellW <= 5 then Inc(N, (GridAt.W - CellW * 7) div 2);
    X := X - N; Y := Y - GridAt.Y0;
    if (X < 0) or (X >= CellW * 7) then Exit;
    if Y = 0 then
    begin
      if (X >= CellW * 7 - 5) and (X < CellW * 7 - 3) then Agd.GoDate(IncMonth(Agd.Date, -1))
      else if X >= CellW * 7 - 3 then Agd.GoDate(IncMonth(Agd.Date, 1));
      Exit;
    end;
    if (Y < 2) or ((Y - 2) div CellH > 5) then Exit;
    I := (Y - 2) div CellH * 7 + X div CellW;
    Side := 0;
    if Agd.Part = dpToday then begin Agd.Go(dpMonth); Title_ end;
    Agd.GoDate(Agd.GridFrom + I);
    if Twice then AskNew('');
  end
  else if In_(CardAt) then
  begin
    I := Y - CardAt.Y0;
    if (I <= High(MailRow)) and (MailRow[I] >= 0) then WriteMail(MailRow[I]);
  end;
end;

procedure TDayView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N: Integer;
begin
  inherited HandleEvent(Event);
  if Agd = nil then Exit;
  case Event.What of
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
          23: Key(Ord('Z'), kmCtrl);
          26: Key(kkTab, 0);
          31: Key(kkSpace, 0);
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
        { a space ends a task, but it belongs to words that are looked for }
        if (Ch <> '') and ((K <> kkSpace) or (Agd.Find <> '')) then Typed(Ch) else Key(K, M);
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
procedure TDayView.Poll;
var
  New_: Boolean;
  S: AnsiString;
  F: ShortString;
begin
  if Agd = nil then Exit;
  U8On;
  Agd.Watched := GetState(sfVisible);
  New_ := Agd.Tick;
  if Agd.Error <> '' then begin Say(Agd.Error, True); Agd.Error := '' end;
  if Agd.Say_ <> '' then begin Say(StringReplace(Agd.Say_, 'Ctrl+', 'Ctrl-', [])); Agd.Say_ := '' end;
  if Agd.NewErr <> '' then
  begin
    { what was typed is not lost }
    S := Agd.NewErr; Agd.NewErr := '';
    U8Off; DrawView; Fail_(ToDos(S)); U8On;
    AskNew(Agd.NewText);
    New_ := True;
  end;
  if not Agd.FormNew and GetState(sfFocused) then Agd.AskPw;
  if Agd.FormNew then begin RunForm; New_ := True end;
  if Agd.OpenNote <> '' then
  begin
    F := ToPanel(Agd.OpenNote); Agd.OpenNote := '';
    U8Off;
    if F <> '' then ShowPlain(F, True)
    else Fail_(Tr('The panels cannot show the name of this note.', 'Панели не могут показать имя этой заметки.'));
    U8On;
    New_ := True;
  end;
  U8Off;
  if New_ then DrawView;
end;

{ ---- the commands ---- }

procedure CM_Day;
var
  W: PDayDlg;
  Id: AnsiString;
begin
  if not Here_ then begin Fail_(Tr('This dn was built without its calendar.', 'Эта программа собрана без календаря.')); Exit end;
  W := PDayDlg(ToolOf(TypeOf(TDayDlg)));
  { it leads to what one was reminded of }
  Id := '';
  if (Agd <> nil) and (Agd.Rings <> nil) then Id := Agd.Rings[High(Agd.Rings)].Id;
  RingOff;
  Begin_;
  U8On;
  if Id <> '' then begin Agd.Go(dpToday); Agd.Goto_(Id) end else if W = nil then Agd.Go(Agd.Part);
  U8Off;
  if W = nil then
  begin
    W := New(PDayDlg, Init);
    U8On; W^.View^.Title_; U8Off;
    ShowTool(W, nil);
  end
  else begin
    U8On; W^.View^.Title_; U8Off;
    W^.Select;
    W^.View^.DrawView;
  end;
end;

procedure CM_DayShow(Part: TDayPart; When_: TDateTime; const Id: AnsiString);
var
  W: PDayDlg;
begin
  CM_Day;
  W := PDayDlg(ToolOf(TypeOf(TDayDlg)));
  if W = nil then Exit;
  U8On;
  Agd.Go(Part);
  if When_ > 0 then Agd.GoDate(When_);
  Agd.Goto_(Id);
  W^.View^.Side := Ord(Part = dpMonth);
  W^.View^.Title_;
  U8Off;
  W^.View^.DrawView;
end;

function CM_DayFile(const Name: ShortString): Boolean;
var
  F: AnsiString;
begin
  U8On;
  F := FullPath(FromPanel(Name), '');
  Result := IsDayFile(F) and Exists(F) and not DirExists_(F);
  U8Off;
  if Result then Result := Here_;
  if not Result then Exit;
  U8On;
  if Confirm(Tr('Add ', 'Добавить ') + Cut(NameOf(F), 40) + Tr(' to your day? Its appointments, tasks and people become yours.',
             ' в ваш день? Встречи, задачи и люди станут вашими.'), mfYesButton + mfNoButton) <> cmYes then begin U8Off; Exit end;
  U8Off;
  CM_Day;
  U8On; Agd.Import(F); U8Off;
end;

const
  RDayDlg: TStreamRec = (
    ObjType: 3395;
    VmtLink: TypeOf(TDayDlg);
    Load:    @TDayDlg.Load;
    Store:   @TDayDlg.Store
  );

initialization
  RegisterType(RDayDlg);
finalization
  FreeAndNil(Agd);
end.
