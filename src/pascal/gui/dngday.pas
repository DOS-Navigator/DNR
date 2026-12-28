{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - appointments, tasks, contacts and notes
//
//  Everything about them that does not depend on how it is drawn; the window
//  (dngdays.inc) and the terminal (DAYVIEW.PAS) show the same rows and forms.
//  They are ordinary files in one folder, .ics, .vcf and .md, which the tool
//  `day` reads and writes. It is dn as well: tools/bundle/office/src/day.rs.
//
//  Nothing here waits: a request is put in a row, and Tick has the answer.
//
/////////////////////////////////////////////////////////////////////////}
unit dngday;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngtool, dngspot, dngsync;

type
  TDayPart = (dpToday, dpMonth, dpTasks, dpPeople, dpNotes, dpAccounts);

  { dkHead: words above a group; dkWords: in place of rows that are not there }
  TDayKind = (dkHead, dkWords, dkEvent, dkBirthday, dkTask, dkPerson, dkNote, dkAccount);

  TDayRow = record
    Kind: TDayKind;
    Id, Which: AnsiString;           { of a note the file; Which: the one of many that repeat }
    Start, Stop: TDateTime;          { 0: none. Stop of a whole day is that day }
    AllDay, Again, Done, Late: Boolean;
    Priority, Remind: Integer;       { 0: none, 1 is high; Remind: minutes before, -1: not }
    Title, Sub, When_, List: AnsiString;
  end;
  TDayRows = array of TDayRow;

  TDayFact = record Key, Kind, Value: AnsiString end;
  TDayFacts = array of TDayFact;

  { One line of a form. With Names something is chosen, otherwise it is typed. The Key 'password' is not to be seen }
  TDayField = record
    Key, Kind, Title, Value, Ghost: AnsiString;
    Names, Values: TStrings_;
    Pick, WasPick: Integer;          { Was: before the user changed it }
    Was: AnsiString;
  end;
  TDayForm = record
    Kind: TDayKind;
    Id, Which, Title: AnsiString;
    F: array of TDayField;
  end;

  TDayRing = record At_, Start: TDateTime; Kind: TDayKind; Id, Title: AnsiString end;

  TDayAsk = (daNone, daAgenda, daTasks, daPeople, daNotes, daLists, daShow, daRing,
             daForm, daSave, daNew, daNote, daChange, daUndo, daImport);

  TDay = class(TTalk)
  private
    Q: array of record What: TDayAsk; W: TStrings_; Tag: AnsiString end;
    Doing: TDayAsk;
    DoingTag, Want: AnsiString;      { Want: the item the cursor goes to when it is there }
    LoadedAt, RangAt: QWord;
    RangTo: TDateTime;
    procedure Ask(What: TDayAsk; const W: array of AnsiString; const Tag: AnsiString = '');
    procedure AskList(What: TDayAsk; const W: TStrings_; const Tag: AnsiString);
    procedure Came;
    procedure Failed;
    procedure Fill;
    procedure FillForm;
    procedure ReadNote;
    procedure ReadAccount;
    procedure NeedSync;
    function  TickSync: Boolean;
    procedure FillAccount(const Kind_, Address, User, Password: AnsiString);
    function  Fits(const R: TDayRow): Boolean;
  public
    Home: AnsiString;
    Part: TDayPart;
    Date: TDateTime;                 { the chosen day of the month }
    Find: AnsiString;
    Rows: TDayRows;                  { what is shown }
    Cur, Top: Integer;
    Agenda, Tasks, People, Notes: TDayRows;
    Calendars, Books: TStrings_;     { the lists for appointments and tasks, and those for people }
    Loaded: Boolean;                 { Rows are those of Part }
    Facts: TDayFacts;                { about the row under the cursor }
    FactsOf: AnsiString;
    NoteText: AnsiString;
    Form: TDayForm;
    FormNew, FormDone: Boolean;      { a form is to be shown; it was saved }
    FormErr, FormNote: AnsiString;   { FormNote: what it waits for }
    FormWait: Boolean;
    Sync: TDaySync;                  { nil: there are no accounts }
    Say_, Error: AnsiString;         { for the user, taken by whoever shows it }
    NewErr, NewText: AnsiString;     { what was typed for something new, and why it does not go }
    OpenNote: AnsiString;            { this note is to be opened in the editor }
    Watched: Boolean;                { somebody looks at it }
    Rings: array of TDayRing;        { reminders that are due }
    constructor Create;
    destructor Destroy; override;
    { Goes on with the work. True: something is to be drawn anew }
    function  Tick: Boolean;
    procedure Reload;
    procedure Go(P: TDayPart);
    procedure GoDate(D: TDateTime);
    procedure Look(const S: AnsiString);
    procedure LookOn;                { Find was changed }
    function  Working: Boolean;
    procedure Settle;                { waits for what is on its way, before something is done with it }
    { The cursor. Step passes over what is no item }
    procedure GoRow(I: Integer);
    procedure Step(N: Integer);
    procedure Goto_(const Id: AnsiString);
    function  Now_: Integer;         { the row of the item under the cursor, or -1 }
    { What the user does with it. One: only this one of those that repeat }
    procedure New(const Text: AnsiString);
    procedure Toggle;
    procedure Remove(One: Boolean);
    procedure Undo;
    procedure Edit(One: Boolean);
    procedure Save;
    function  Pick_(I, N: Integer): Boolean;   { another choice in the line I. True: the form has other lines now }
    function  AskPw: Boolean;                  { a server wants a password, and here is the form for it }
    function  FormSaid: AnsiString;            { once it is done }
    procedure LeaveForm;                       { what it waits for is not wanted any more }
    { Both sides are brought together: now, or soon because somebody looks }
    function  SyncNow: Boolean;                { False: there is nothing to do that with }
    procedure Arrive;
    function  Syncing: Boolean;
    function  Trouble: Boolean;
    procedure DayNote(D: TDateTime);
    procedure Import(const F: AnsiString);
    { Is there anything to be reminded of? To be asked again and again }
    procedure Watch;
    { The appointments of the day D among those that were read }
    function  OnDate(D: TDateTime): TDayRows;
    function  GridFrom: TDateTime;   { the first of the 42 days that are shown with the month }
  end;

{ Where they are: DNR_DAY, or the folder Day beside the documents }
function  DayHome: AnsiString;
function  DayHere: Boolean;          { there is something in it }
function  IsDayFile(const Name: AnsiString): Boolean;
function  DayTitle(P: TDayPart): AnsiString;
function  DayShort(D: TDateTime): AnsiString;        { Mon }
function  MonthTitle(D: TDateTime): AnsiString;      { January 2027 }
function  DateText(D: TDateTime): AnsiString;        { Monday 4 January, with the year when it is another }
function  DateNear(D: TDateTime): AnsiString;        { Today, Tomorrow, Mon 4 January }
function  ClockText(D: TDateTime): AnsiString;
function  WhenText(const R: TDayRow; D: TDateTime): AnsiString;  { on this day }
function  WhenLong(const R: TDayRow): AnsiString;
function  RepeatText(const Rule: AnsiString): AnsiString;
function  RemindText(M: Integer): AnsiString;
function  FactTitle(const F: TDayFact): AnsiString;
function  DayIn(const Iso: AnsiString): AnsiString;  { 1990-01-31 for people }
function  Initials(const Name: AnsiString): AnsiString;
function  RingText(const R: TDayRing): AnsiString;

implementation

uses SysUtils, DateUtils;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

{ ===== words ============================================================ }

const
  DaysEn: array[1..7] of AnsiString = ('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday');
  DaysRu: array[1..7] of AnsiString = ('Понедельник', 'Вторник', 'Среда', 'Четверг', 'Пятница', 'Суббота', 'Воскресенье');
  ShortRu: array[1..7] of AnsiString = ('Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс');
  MonthsEn: array[1..12] of AnsiString = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December');
  MonthsRu: array[1..12] of AnsiString = ('Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август',
    'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь');
  OfRu: array[1..12] of AnsiString = ('января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа',
    'сентября', 'октября', 'ноября', 'декабря');

function DayHome: AnsiString;
var
  L: TPlaces;
  I: Integer;
begin
  Result := EnvStr('DNR_DAY');
  if Result <> '' then Exit;
  L := Places;
  for I := 0 to High(L) do if L[I].Kind = pkDocs then Exit(JoinPath(L[I].Path, 'Day'));
  Result := JoinPath(HomeDir, 'Day');
end;

function DayHere: Boolean;
begin
  Result := DirExists_(JoinPath(DayHome, 'calendar'));
end;

function IsDayFile(const Name: AnsiString): Boolean;
var
  E: AnsiString;
begin
  E := ExtOf(Name);
  Result := (E = 'ics') or (E = 'vcf') or (E = 'ical') or (E = 'vcard');
end;

function DayTitle(P: TDayPart): AnsiString;
begin
  case P of
    dpToday: Result := T('Today', 'Сегодня');
    dpMonth: Result := T('Calendar', 'Календарь');
    dpTasks: Result := T('Tasks', 'Задачи');
    dpPeople: Result := T('People', 'Люди');
    dpNotes: Result := T('Notes', 'Заметки');
  else Result := T('Accounts', 'Серверы');
  end;
end;

function DayShort(D: TDateTime): AnsiString;
begin
  Result := T(Copy(DaysEn[DayOfTheWeek(D)], 1, 3), ShortRu[DayOfTheWeek(D)]);
end;

function MonthTitle(D: TDateTime): AnsiString;
begin
  Result := T(MonthsEn[MonthOf(D)], MonthsRu[MonthOf(D)]) + ' ' + IntToStr(YearOf(D));
end;

function DayMonth(D: TDateTime): AnsiString;
begin
  Result := IntToStr(DayOf(D)) + ' ' + T(MonthsEn[MonthOf(D)], OfRu[MonthOf(D)]);
  if YearOf(D) <> YearOf(SysUtils.Date) then Result := Result + ' ' + IntToStr(YearOf(D));
end;

function DateText(D: TDateTime): AnsiString;
begin
  Result := T(DaysEn[DayOfTheWeek(D)] + ' ', DaysRu[DayOfTheWeek(D)] + ', ') + DayMonth(D);
end;

function DateNear(D: TDateTime): AnsiString;
var
  N: Integer;
begin
  N := Trunc(D) - Trunc(SysUtils.Date);
  if N = 0 then Result := T('Today', 'Сегодня')
  else if N = 1 then Result := T('Tomorrow', 'Завтра')
  else if N = -1 then Result := T('Yesterday', 'Вчера')
  else Result := DayShort(D) + ' ' + DayMonth(D);
end;

function ClockText(D: TDateTime): AnsiString;
begin
  Result := FormatDateTime('hh":"nn', D);
end;

{ Whether it is over at the very beginning of a day, which it does not touch then }
function LastDay(const R: TDayRow): TDateTime;
begin
  Result := Trunc(R.Stop);
  if not R.AllDay and (R.Stop > R.Start) and (Frac(R.Stop) < 1 / 86400) then Result := Result - 1;
end;

function WhenText(const R: TDayRow; D: TDateTime): AnsiString;
var
  A, B: Boolean;
begin
  if (R.Kind = dkBirthday) or (R.Start = 0) then Exit('');
  A := Trunc(R.Start) = Trunc(D);
  B := LastDay(R) = Trunc(D);
  if R.AllDay or not A and not B then Exit(T('All day', 'Весь день'));
  if R.Stop <= R.Start then Exit(ClockText(R.Start));
  if A and B then Result := ClockText(R.Start) + ' - ' + ClockText(R.Stop)
  else if A then Result := T('from ', 'с ') + ClockText(R.Start)
  else Result := T('until ', 'до ') + ClockText(R.Stop);
end;

function WhenLong(const R: TDayRow): AnsiString;
begin
  if R.Start = 0 then Exit('');
  Result := DateText(R.Start);
  if R.AllDay then begin if R.Stop > R.Start then Result := Result + ' - ' + DateText(R.Stop); Exit end;
  Result := Result + ', ' + ClockText(R.Start);
  if R.Stop <= R.Start then Exit;
  if Trunc(R.Stop) = Trunc(R.Start) then Result := Result + ' - ' + ClockText(R.Stop)
  else Result := Result + ' - ' + DateText(R.Stop) + ', ' + ClockText(R.Stop);
end;

const
  Rules: array[0..6] of AnsiString = ('', 'FREQ=DAILY', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR', 'FREQ=WEEKLY',
    'FREQ=WEEKLY;INTERVAL=2', 'FREQ=MONTHLY', 'FREQ=YEARLY');
  Minutes_: array[0..10] of Integer = (-1, 0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080);

function RepeatText(const Rule: AnsiString): AnsiString;
var
  I: Integer;
begin
  for I := 0 to High(Rules) do
    if UpperCase(Rule) = Rules[I] then
      case I of
        0: Exit(T('Never', 'Никогда'));
        1: Exit(T('Every day', 'Каждый день'));
        2: Exit(T('Every working day', 'По рабочим дням'));
        3: Exit(T('Every week', 'Каждую неделю'));
        4: Exit(T('Every two weeks', 'Каждые две недели'));
        5: Exit(T('Every month', 'Каждый месяц'));
        6: Exit(T('Every year', 'Каждый год'));
      end;
  { a rule of another program is kept }
  if Pos('DAILY', Rule) > 0 then Result := T('By days', 'По дням')
  else if Pos('WEEKLY', Rule) > 0 then Result := T('On some days of the week', 'По дням недели')
  else if Pos('MONTHLY', Rule) > 0 then Result := T('On some days of the month', 'По дням месяца')
  else Result := T('By a rule of its own', 'По своему правилу');
  if Pos('UNTIL=', Rule) + Pos('COUNT=', Rule) > 0 then Result := Result + T(', up to an end', ', до срока');
end;

function RemindText(M: Integer): AnsiString;
begin
  if M < 0 then Result := T('No', 'Нет')
  else if M = 0 then Result := T('When it begins', 'В начале')
  else if M mod 10080 = 0 then if M = 10080 then Result := T('A week before', 'За неделю') else Result := IntToStr(M div 10080) + T(' weeks before', ' нед. до начала')
  else if M mod 1440 = 0 then if M = 1440 then Result := T('A day before', 'За день') else Result := IntToStr(M div 1440) + T(' days before', ' дн. до начала')
  else if M mod 60 = 0 then if M = 60 then Result := T('An hour before', 'За час') else Result := IntToStr(M div 60) + T(' hours before', ' ч. до начала')
  else Result := IntToStr(M) + T(' minutes before', ' мин. до начала');
end;

function KindText(const K: AnsiString): AnsiString;
begin
  if Pos('cell', K) > 0 then Result := T('mobile', 'мобильный')
  else if Pos('work', K) > 0 then Result := T('work', 'рабочий')
  else if Pos('home', K) > 0 then Result := T('home', 'домашний')
  else Result := K;
end;

function KeyText_(const K: AnsiString): AnsiString;
begin
  case K of
    'title': Result := T('What', 'Что');
    'name': Result := T('Name', 'Имя');
    'when', 'start': Result := T('When', 'Когда');
    'due': Result := T('Until', 'Срок');
    'place': Result := T('Where', 'Где');
    'repeat': Result := T('Again', 'Повтор');
    'reminder': Result := T('Remind', 'Напомнить');
    'priority': Result := T('Priority', 'Важность');
    'list': Result := T('List', 'Список');
    'notes': Result := T('Notes', 'Заметки');
    'web': Result := T('Web page', 'Сайт');
    'company': Result := T('Company', 'Организация');
    'job': Result := T('Position', 'Должность');
    'nickname': Result := T('Nickname', 'Прозвище');
    'mail': Result := T('Mail', 'Почта');
    'phone': Result := T('Phone', 'Телефон');
    'address': Result := T('Address', 'Адрес');
    'birthday': Result := T('Birthday', 'Рождение');
    'organizer': Result := T('Invited by', 'Пригласил');
    'guest': Result := T('With', 'Участник');
    'service': Result := T('Kind', 'Вид');
    'user': Result := T('User name', 'Имя входа');
    'password': Result := T('Password', 'Пароль');
    'lists': Result := T('Lists', 'Списки');
    'last': Result := T('Last time', 'Обновлено');
    'state': Result := T('Problem', 'Ошибка');
  else Result := K;
  end;
end;

function FactTitle(const F: TDayFact): AnsiString;
begin
  Result := KeyText_(F.Key);
  if F.Kind <> '' then Result := Result + ', ' + KindText(F.Kind);
end;

function RingText(const R: TDayRing): AnsiString;
var
  M: Integer;
begin
  M := Round((R.Start - SysUtils.Now) * 1440);
  if Frac(R.Start) = 0 then Result := DateNear(R.Start)
  else if M <= 0 then Result := T('Now', 'Сейчас')
  else if M < 60 then Result := T('In ', 'Через ') + IntToStr(M) + T(' min', ' мин.')
  else if Trunc(R.Start) = Trunc(SysUtils.Date) then Result := ClockText(R.Start)
  else Result := DateNear(R.Start) + ', ' + ClockText(R.Start);
  Result := Result + ': ' + R.Title;
end;

{ ===== what the tool says =============================================== }

function TimeOf_(const S: AnsiString): TDateTime;
var
  Y, M, D, H, N: Integer;
begin
  Result := 0;
  if not (TryStrToInt(Copy(S, 1, 4), Y) and TryStrToInt(Copy(S, 6, 2), M) and TryStrToInt(Copy(S, 9, 2), D)) then Exit;
  if not (TryStrToInt(Copy(S, 12, 2), H) and TryStrToInt(Copy(S, 15, 2), N)) then begin H := 0; N := 0 end;
  if not TryEncodeDateTime(Y, M, D, H, N, 0, 0, Result) then Result := 0;
end;

function DateOut(D: TDateTime): AnsiString;
begin
  Result := FormatDateTime('yyyy"-"mm"-"dd', D);
end;

function TimeOut(D: TDateTime): AnsiString;
begin
  Result := DateOut(D) + 'T' + ClockText(D);
end;

function DayIn(const Iso: AnsiString): AnsiString;
begin
  if TimeOf_(Iso) = 0 then Result := Iso else Result := IntToStr(DayOf(TimeOf_(Iso))) + ' ' + T(MonthsEn[MonthOf(TimeOf_(Iso))], OfRu[MonthOf(TimeOf_(Iso))]) + ' ' + IntToStr(YearOf(TimeOf_(Iso)));
end;

function Initials(const Name: AnsiString): AnsiString;

  function First(I: Integer): AnsiString;
  var
    N: Integer;
  begin
    N := 1;
    while (I + N <= Length(Name)) and (Ord(Name[I + N]) and $C0 = $80) do Inc(N);
    Result := UpperU(Copy(Name, I, N));
  end;

var
  I: Integer;
begin
  Result := '';
  if Name = '' then Exit;
  Result := First(1);
  I := Length(Name);
  while (I > 1) and (Name[I] <> ' ') do Dec(I);
  if (I > 1) and (I < Length(Name)) then Result := Result + First(I + 1);
end;

procedure AddRow(var L: TDayRows; const R: TDayRow);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := R;
end;

function Reason(const Code, Why: AnsiString): AnsiString;
begin
  case Code of
    'tool': Result := T('The calendar of this dn cannot be started', 'Календарь этого dn не запускается');
    'when': Result := T('When is that? For example: tomorrow 14:00-15:00, or 2027-01-31', 'Когда это? Например: завтра 14:00-15:00 или 2027-01-31');
    'noname': Result := T('It needs a name', 'Нужно название');
    'order': Result := T('It would end before it begins', 'Конец раньше начала');
    'missing': Result := T('It is not there any more', 'Этого уже нет');
    'format': Result := T('There is nothing for a calendar or an address book in this file', 'В этом файле нет ничего для календаря или адресной книги');
    'denied': Result := T('You may not write in the folder ', 'Нет права записи в каталог ') + Why;
    'full': Result := T('The disk is full', 'Диск заполнен');
    'readonly': Result := T('This is read-only', 'Только для чтения');
  else Result := Why; if Result = '' then Result := Code;
  end;
end;

{ ===== requests ========================================================= }

constructor TDay.Create;
var
  L: TStrings_;
begin
  Home := DayHome;
  L := nil;
  SetLength(L, 1); L[0] := Home;
  Open(tlDay, L);
  Date := SysUtils.Date;
end;

destructor TDay.Destroy;
begin
  Sync.Free;
  inherited Destroy;
end;

procedure TDay.AskList(What: TDayAsk; const W: TStrings_; const Tag: AnsiString);
var
  I, N: Integer;
begin
  { an older question of this kind is not of interest any more }
  if What <= daRing then
  begin
    N := 0;
    for I := 0 to High(Q) do if Q[I].What <> What then begin Q[N] := Q[I]; Inc(N) end;
    SetLength(Q, N);
  end;
  SetLength(Q, Length(Q) + 1);
  Q[High(Q)].What := What;
  Q[High(Q)].W := W;
  Q[High(Q)].Tag := Tag;
end;

procedure TDay.Ask(What: TDayAsk; const W: array of AnsiString; const Tag: AnsiString);
var
  L: TStrings_;
  I: Integer;
begin
  L := nil;
  SetLength(L, Length(W));
  for I := 0 to High(W) do L[I] := W[I];
  AskList(What, L, Tag);
end;

function TDay.GridFrom: TDateTime;
begin
  Result := StartOfTheMonth(Date);
  Result := Trunc(Result) - (DayOfTheWeek(Result) - 1);
end;

procedure TDay.Reload;
var
  A: TDateTime;
begin
  LoadedAt := NowMs;
  if Calendars = nil then Ask(daLists, ['lists']);
  case Part of
    dpToday:
      begin
        { with the month beside it }
        Date := SysUtils.Date;
        if GridFrom + 42 < Date + 8 then A := Date + 8 else A := GridFrom + 42;
        Ask(daAgenda, ['agenda', DateOut(GridFrom), DateOut(A)], DateOut(GridFrom));
        Ask(daTasks, ['tasks']);
        Ask(daNotes, ['notes', '']);
      end;
    dpMonth: Ask(daAgenda, ['agenda', DateOut(GridFrom), DateOut(GridFrom + 42)], DateOut(GridFrom));
    dpTasks: Ask(daTasks, ['tasks']);
    dpPeople: Ask(daPeople, ['people', Find]);
    dpNotes: Ask(daNotes, ['notes', Find]);
    dpAccounts: begin NeedSync; Sync.Load; if Sync.Loaded then Fill end;
  end;
end;

procedure TDay.Go(P: TDayPart);
begin
  if P <> Part then begin Find := ''; Rows := nil; Cur := 0; Top := 0; Loaded := False; Facts := nil; FactsOf := '' end;
  Part := P;
  Reload;
end;

procedure TDay.GoDate(D: TDateTime);
var
  Old: TDateTime;
begin
  Old := GridFrom;
  Date := Trunc(D);
  if GridFrom <> Old then Reload else begin Cur := 0; Fill end;
end;

procedure TDay.Look(const S: AnsiString);
begin
  Find := Trim(S);
  LookOn;
end;

procedure TDay.LookOn;
begin
  Cur := 0; Top := 0;
  if Part in [dpPeople, dpNotes] then Reload else Fill;
end;

procedure TDay.Settle;
var
  T: QWord;
begin
  T := NowMs;
  while (Busy or (Q <> nil)) and (NowMs - T < 3000) do begin Tick; Sleep(2) end;
end;

function TDay.Working: Boolean;
begin
  Result := Busy or FormNew or (OpenNote <> '') or (NewErr <> '') or (Q <> nil) or
    { the question for a password is not there yet }
    (Sync <> nil) and (Sync.NeedPassword <> '') and ((Form.Kind <> dkAccount) or (Form.Id <> Sync.NeedPassword)) or
    (Sync <> nil) and Sync.Working and ((Part = dpAccounts) or FormWait or Sync.Running) or (Now_ >= 0) and (Rows[Cur].Id + #9 + Rows[Cur].Which <> FactsOf);
end;

function TDay.Tick: Boolean;
var
  X: TDayAsk;
  K: AnsiString;
  I: Integer;
begin
  Result := (Sync <> nil) and TickSync;
  if Busy then
  begin
    Poll;
    if Busy then Exit;
    Result := True;
    if Good then Came else Failed;
    Doing := daNone;
  end;
  { what the cursor is on, once it stays there }
  I := Now_;
  if (Q = nil) and (I >= 0) then
  begin
    K := Rows[I].Id + #9 + Rows[I].Which;
    if K <> FactsOf then
      if Rows[I].Kind = dkNote then begin FactsOf := K; Facts := nil; ReadNote; Result := True end
      else if Rows[I].Kind = dkAccount then begin FactsOf := K; ReadAccount; Result := True end
      else Ask(daShow, ['show', Rows[I].Id, Rows[I].Which], K);
  end;
  if Q <> nil then
  begin
    X := Q[0].What;
    Doing := X; DoingTag := Q[0].Tag;
    if not Send(Q[0].W) then begin Failed; Result := True end;
    Delete(Q, 0, 1);
  end
  { other programs can change these files too }
  else if Watched and Loaded and (LoadedAt > 0) and (NowMs - LoadedAt > 20000) then Reload;
end;

procedure TDay.Failed;
begin
  case Doing of
    daShow: begin FactsOf := DoingTag; Facts := nil end;
    daRing: ;
    daSave: FormErr := Reason(Code, Why);
    daNew, daNote: NewErr := Reason(Code, Why);
    daAgenda, daTasks, daPeople, daNotes:
      begin
        Error := Reason(Code, Why);
        { it would only fail again }
        if Code = 'tool' then begin Q := nil; LoadedAt := 0 end;
      end;
    daUndo: if Code = 'missing' then Say_ := T('There is nothing to undo', 'Отменять нечего') else Error := Reason(Code, Why);
  else Error := Reason(Code, Why);
  end;
end;

procedure TDay.Came;
var
  W: TStrings_;
  R: TDayRow;
  F: TDayFact;
  G: TDayRing;
  L: TDayRows;
  From, I: Integer;
begin
  From := 1; L := nil;
  case Doing of
    daAgenda:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 12 then Continue;
          R := Default(TDayRow); R.Remind := -1;
          case W[0] of 't': R.Kind := dkTask; 'b': R.Kind := dkBirthday; else R.Kind := dkEvent end;
          R.Id := W[1]; R.Which := W[2];
          R.Start := TimeOf_(W[3]); R.Stop := TimeOf_(W[4]);
          R.AllDay := W[5] = '1'; R.Again := W[6] = '1'; R.Done := W[7] = '1';
          R.Title := W[8]; R.Sub := W[9]; R.List := W[10];
          R.Remind := StrToIntDef(W[11], -1);
          if R.Kind = dkTask then begin R.Priority := StrToIntDef(R.Sub, 0); R.Sub := '' end;
          R.Late := (R.Kind = dkTask) and not R.Done and (R.Start < SysUtils.Date);
          if R.Kind = dkBirthday then
          begin
            if R.Sub <> '' then R.Sub := T(R.Sub + ' years', 'лет: ' + R.Sub);
            R.Sub := T('Birthday', 'День рождения') + Copy(', ', 1, 2 * Ord(R.Sub <> '')) + R.Sub;
          end;
          AddRow(L, R);
        end;
        { the month was changed meanwhile, and another question is on its way }
        if (DoingTag <> '') and (DoingTag <> DateOut(GridFrom)) then Exit;
        Agenda := L;
      end;
    daTasks:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 10 then Continue;
          R := Default(TDayRow); R.Remind := -1;
          R.Kind := dkTask;
          R.Id := W[0]; R.Done := W[1] = '1'; R.Priority := StrToIntDef(W[2], 0);
          R.Start := TimeOf_(W[3]); R.Stop := R.Start; R.AllDay := Pos('T', W[3]) = 0;
          R.Title := W[5]; R.List := W[6]; R.Again := W[7] = '1'; R.Sub := W[8];
          R.Remind := -1;
          R.Late := not R.Done and (R.Start > 0) and (R.Start < SysUtils.Date);
          I := Pos(#10, R.Sub);
          if I > 0 then R.Sub := Copy(R.Sub, 1, I - 1);
          AddRow(L, R);
        end;
        Tasks := L;
      end;
    daPeople:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 6 then Continue;
          R := Default(TDayRow); R.Remind := -1;
          R.Kind := dkPerson;
          R.Id := W[0]; R.Title := W[1]; R.List := W[5];
          R.Sub := W[2];
          if R.Sub = '' then R.Sub := W[3];
          if R.Sub = '' then R.Sub := W[4];
          if R.Title = '' then R.Title := R.Sub;
          AddRow(L, R);
        end;
        People := L;
      end;
    daNotes:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 4 then Continue;
          R := Default(TDayRow); R.Remind := -1;
          R.Kind := dkNote;
          R.Id := W[0]; R.Title := W[1]; R.Sub := StringReplace(W[3], '**', '', [rfReplaceAll]);
          R.Start := LocalOf(StrToInt64Def(W[2], 0)); R.Stop := R.Start;
          AddRow(L, R);
        end;
        Notes := L;
        { it may be the one that is shown }
        FactsOf := '';
      end;
    daLists:
      begin
        Calendars := nil; Books := nil;
        while TakeRow(Body, From, W) do
          if Length(W) > 1 then
            if W[0] = 'c' then begin SetLength(Calendars, Length(Calendars) + 1); Calendars[High(Calendars)] := W[1] end
            else begin SetLength(Books, Length(Books) + 1); Books[High(Books)] := W[1] end;
        Exit;
      end;
    daShow, daForm:
      begin
        Facts := nil;
        while TakeRow(Body, From, W) do
        begin
          F := Default(TDayFact);
          F.Key := W[0];
          if Length(W) > 2 then begin F.Kind := W[1]; F.Value := W[2] end else if Length(W) > 1 then F.Value := W[1];
          SetLength(Facts, Length(Facts) + 1);
          Facts[High(Facts)] := F;
        end;
        FactsOf := DoingTag;
        if Doing = daForm then FillForm;
        Exit;
      end;
    daRing:
      begin
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 5 then Continue;
          G := Default(TDayRing);
          G.At_ := TimeOf_(W[0]); G.Start := TimeOf_(W[4]); G.Id := W[2]; G.Title := W[3];
          if W[1] = 't' then G.Kind := dkTask else G.Kind := dkEvent;
          SetLength(Rings, Length(Rings) + 1);
          Rings[High(Rings)] := G;
        end;
        Exit;
      end;
    daNew:
      begin
        if TakeRow(Body + #10, From, W) and (Length(W) > 1) then Want := W[1];
        Say_ := DoingTag;
      end;
    daSave: begin Want := Body; FormDone := True end;
    daNote: OpenNote := Body;
    daChange, daUndo: Say_ := DoingTag;
    daImport:
      begin
        TakeRow(Body + #10, From, W);
        if Length(W) > 1 then
        begin
          Say_ := T('New: ', 'Новых: ') + W[0];
          if W[1] <> '0' then Say_ := Say_ + T(', there already: ', ', уже было: ') + W[1];
        end;
      end;
  end;
  if Doing in [daNew, daSave, daNote, daChange, daUndo, daImport] then
  begin
    FactsOf := '';
    Calendars := nil;
    if Loaded then Reload;
    if (Sync <> nil) and (Doing <> daNote) then Sync.Soon;
  end
  else if ((Part = dpToday) and (Doing in [daAgenda, daTasks, daNotes])) or ((Part = dpMonth) and (Doing = daAgenda)) or
          ((Part = dpTasks) and (Doing = daTasks)) or ((Part = dpPeople) and (Doing = daPeople)) or ((Part = dpNotes) and (Doing = daNotes)) then Fill;
end;

procedure TDay.ReadNote;
var
  S: RawByteString;
  I: Integer;
begin
  NoteText := '';
  I := Now_;
  if (I >= 0) and LoadBytes(Rows[I].Id, 200000, S) then NoteText := S;
end;

{ ===== accounts ========================================================= }

procedure TDay.NeedSync;
begin
  if Sync = nil then Sync := TDaySync.Create(Home);
end;

function TDay.TickSync: Boolean;
begin
  Result := Sync.Tick;
  if Sync.News then
  begin
    Sync.News := False; Result := True;
    if Part = dpAccounts then begin FactsOf := ''; Fill end;
  end;
  if Sync.Changed then
  begin
    Sync.Changed := False; Result := True;
    Calendars := nil; FactsOf := '';
    if Loaded and (Part <> dpAccounts) then Reload;
  end;
  if Sync.Say_ <> '' then
  begin
    if FormWait then FormNote := Sync.Say_ else Say_ := Sync.Say_;
    Sync.Say_ := ''; Result := True;
  end;
  if Sync.Err <> '' then
  begin
    if FormWait then FormErr := Sync.Err else Error := Sync.Err;
    FormWait := False; FormNote := '';
    Sync.Err := ''; Result := True;
  end;
  if Sync.Done_ then
  begin
    Sync.Done_ := False; Result := True;
    if FormWait then FormDone := True;
    FormWait := False; FormNote := '';
  end;
end;

function TDay.SyncNow: Boolean;
begin
  if (Sync = nil) and SyncHere(Home) then NeedSync;
  Result := (Sync <> nil) and (not Sync.Loaded or (Sync.Accounts <> nil));
  if Result then Sync.Run(True);
end;

procedure TDay.Arrive;
begin
  if (Sync = nil) and SyncHere(Home) then NeedSync;
  if Sync <> nil then Sync.Hurry;
end;

function TDay.Syncing: Boolean;
begin
  Result := (Sync <> nil) and Sync.Running;
end;

function TDay.Trouble: Boolean;
begin
  Result := (Sync <> nil) and Sync.Trouble;
end;

procedure TDay.ReadAccount;

  procedure Add(const K, V: AnsiString);
  begin
    if V = '' then Exit;
    SetLength(Facts, Length(Facts) + 1);
    Facts[High(Facts)] := Default(TDayFact);
    Facts[High(Facts)].Key := K; Facts[High(Facts)].Value := V;
  end;

var
  I: Integer;
begin
  Facts := nil;
  for I := 0 to High(Sync.Accounts) do
    if Sync.Accounts[I].Id = Rows[Cur].Id then
      with Sync.Accounts[I] do
      begin
        Add('service', SyncKind(Kind));
        Add('address', Address);
        Add('user', User);
        Add('lists', Lists);
        if Last <> '' then Add('last', DateNear(TimeOf_(Last)) + ' ' + ClockText(TimeOf_(Last)));
        if Code <> '' then Add('state', SyncReason(Code, Why));
      end;
end;

{ ===== rows ============================================================= }

function Touches(const R: TDayRow; D: TDateTime): Boolean;
begin
  if R.Kind = dkTask then Result := (Trunc(R.Start) = Trunc(D)) or R.Late and (Trunc(D) = Trunc(SysUtils.Date))
  else Result := (Trunc(R.Start) <= Trunc(D)) and (LastDay(R) >= Trunc(D));
end;

function TDay.OnDate(D: TDateTime): TDayRows;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(Agenda) do if Touches(Agenda[I], D) then AddRow(Result, Agenda[I]);
end;

function TDay.Fits(const R: TDayRow): Boolean;
begin
  Result := (Find = '') or (Part in [dpPeople, dpNotes]) or (Pos(LowerU(Find), LowerU(R.Title + #10 + R.Sub + #10 + R.List)) > 0);
end;

procedure TDay.Fill;
var
  Key: AnsiString;
  I, N, K, Was: Integer;
  D: TDateTime;
  L: TDayRows;
  One: TDayRow;
  Known: set of 0..31;

  procedure Head(const S, Sub: AnsiString; Kind: TDayKind = dkHead);
  var
    R: TDayRow;
  begin
    R := Default(TDayRow); R.Remind := -1;
    R.Kind := Kind; R.Title := S; R.Sub := Sub;
    AddRow(Rows, R);
  end;

  procedure Put(R: TDayRow; D: TDateTime);
  begin
    if D > 0 then R.When_ := WhenText(R, D);
    if (R.Kind = dkTask) and (R.Start > 0) then
      if R.Late or (D = 0) then begin R.When_ := DateNear(R.Start); if not R.AllDay then R.When_ := R.When_ + ' ' + ClockText(R.Start) end
      else if R.AllDay then R.When_ := '';
    if R.Kind = dkNote then R.When_ := DateNear(R.Start);
    AddRow(Rows, R);
  end;

  { the open tasks between two days, or those without one }
  procedure Group(const S: AnsiString; A, B: TDateTime);
  var
    I: Integer;
    First: Boolean;
  begin
    First := True;
    for I := 0 to High(Tasks) do
      if not Tasks[I].Done and Fits(Tasks[I]) and (Trunc(Tasks[I].Start) >= A) and (Trunc(Tasks[I].Start) < B) then
      begin
        if First then Head(S, '');
        First := False;
        Put(Tasks[I], 0);
      end;
  end;

begin
  Key := Want;
  Was := Cur;
  if (Key = '') and (Now_ >= 0) then Key := Rows[Cur].Id + #9 + Rows[Cur].Which;
  Rows := nil;
  D := SysUtils.Date;
  case Part of
    dpToday:
      begin
        for N := 0 to 7 do
        begin
          L := OnDate(D + N);
          K := 0;
          for I := 0 to High(L) do
            if Fits(L[I]) then
            begin
              if K = 0 then if N < 2 then Head(DateNear(D + N), DateText(D + N)) else Head(DateText(D + N), '');
              Inc(K);
              Put(L[I], D + N);
            end;
          if (N = 0) and (K = 0) and (Find = '') then
          begin
            Head(DateNear(D), DateText(D));
            Head(T('Nothing planned', 'Ничего не запланировано'), '', dkWords);
          end;
        end;
        { what has no day yet, and what was written last }
        K := 0;
        for I := 0 to High(Tasks) do
          if not Tasks[I].Done and (Tasks[I].Start = 0) and Fits(Tasks[I]) then
          begin
            if K = 0 then Head(T('To do', 'Сделать'), '');
            Inc(K);
            if K <= 8 then Put(Tasks[I], 0);
          end;
        if K > 8 then Head(T('and ', 'и ещё ') + IntToStr(K - 8) + T(' more', ''), '', dkWords);
        K := 0;
        for I := 0 to High(Notes) do
          if (K < 5) and Fits(Notes[I]) then
          begin
            if K = 0 then Head(T('Notes', 'Заметки'), '');
            Inc(K);
            Put(Notes[I], 0);
          end;
      end;
    dpMonth:
      begin
        L := OnDate(Date);
        Head(DateText(Date), '');
        K := 0;
        for I := 0 to High(L) do if Fits(L[I]) then begin Put(L[I], Date); Inc(K) end;
        if K = 0 then Head(T('Nothing on this day', 'В этот день ничего нет'), '', dkWords);
      end;
    dpTasks:
      begin
        Group(T('Overdue', 'Просрочено'), 1, D);
        Group(T('Today', 'Сегодня'), D, D + 1);
        Group(T('The next seven days', 'Ближайшие семь дней'), D + 1, D + 8);
        Group(T('Later', 'Позже'), D + 8, 1000000);
        Group(T('Without a date', 'Без срока'), 0, 1);
        K := 0;
        for I := 0 to High(Tasks) do
          if Tasks[I].Done and Fits(Tasks[I]) and (K < 50) then
          begin
            if K = 0 then Head(T('Done', 'Сделано'), '');
            Inc(K);
            Put(Tasks[I], 0);
          end;
      end;
    dpPeople:
      for I := 0 to High(People) do Put(People[I], 0);
    dpNotes:
      for I := 0 to High(Notes) do Put(Notes[I], 0);
    dpAccounts:
      if Sync <> nil then
        for I := 0 to High(Sync.Accounts) do
        begin
          One := Default(TDayRow); One.Remind := -1;
          One.Kind := dkAccount;
          with Sync.Accounts[I] do
          begin
            One.Id := Id; One.List := Id;
            One.Title := User; if One.Title = '' then One.Title := Address;
            if One.Title = '' then One.Title := SyncKind(Kind);
            One.Late := Code <> '';
            if One.Late then One.Sub := SyncReason(Code, Why)
            else begin One.Sub := SyncKind(Kind); if Lists <> '' then One.Sub := One.Sub + ': ' + StringReplace(Lists, #10, ', ', [rfReplaceAll]) end;
          end;
          if Sync.Accounts[I].Last <> '' then One.When_ := DateNear(TimeOf_(Sync.Accounts[I].Last)) + ' ' + ClockText(TimeOf_(Sync.Accounts[I].Last));
          if Fits(One) then AddRow(Rows, One);
        end;
  end;
  Loaded := True;
  { the cursor stays on its item, wherever that is now }
  Known := [];
  for I := 0 to High(Rows) do
    if (Rows[I].Kind > dkWords) and ((Rows[I].Id + #9 + Rows[I].Which = Key) or (Want <> '') and (Rows[I].Id = Want)) then
    begin
      Cur := I; Want := '';
      Include(Known, 1);
      Break;
    end;
  if not (1 in Known) then GoRow(Was);
end;

function TDay.Now_: Integer;
begin
  if (Cur >= 0) and (Cur <= High(Rows)) and (Rows[Cur].Kind > dkWords) then Result := Cur else Result := -1;
end;

{ To this row, or the next that is an item }
procedure TDay.GoRow(I: Integer);
var
  K: Integer;
begin
  if I > High(Rows) then I := High(Rows);
  if I < 0 then I := 0;
  Cur := I;
  for K := I to High(Rows) do if Rows[K].Kind > dkWords then begin Cur := K; Exit end;
  for K := I downto 0 do if (K <= High(Rows)) and (Rows[K].Kind > dkWords) then begin Cur := K; Exit end;
end;

procedure TDay.Step(N: Integer);
var
  I, Way: Integer;
begin
  if N < 0 then Way := -1 else Way := 1;
  I := Cur + N;
  if I < 0 then I := 0;
  if I > High(Rows) then I := High(Rows);
  while (I >= 0) and (I <= High(Rows)) and (Rows[I].Kind <= dkWords) do Inc(I, Way);
  if (I >= 0) and (I <= High(Rows)) then Cur := I
  else if Abs(N) > 1 then if Way < 0 then GoRow(0) else GoRow(High(Rows));
end;

procedure TDay.Goto_(const Id: AnsiString);
begin
  Want := Id;
  if Loaded then Fill;
end;

{ ===== what the user does =============================================== }

procedure TDay.New(const Text: AnsiString);
begin
  NewText := Text;
  case Part of
    dpToday: Ask(daNew, ['new', '', '', '', Text], T('Added', 'Добавлено'));
    dpMonth: Ask(daNew, ['new', 'e', '', DateOut(Date), Text], T('Added', 'Добавлено'));
    dpTasks: Ask(daNew, ['new', 't', '', '', Text], T('Added', 'Добавлено'));
    dpNotes: Ask(daNote, ['note', Text]);
    dpAccounts:
      begin
        NeedSync;
        Form := Default(TDayForm);
        Form.Kind := dkAccount;
        FillAccount('dav', '', '', '');
        FormNew := True;
      end;
  else
    { a person has more to say, so there is a form }
    Form := Default(TDayForm);
    Form.Kind := dkPerson;
    Facts := nil;
    SetLength(Facts, 1);
    Facts[0] := Default(TDayFact);
    Facts[0].Key := 'name'; Facts[0].Value := Trim(Text);
    FillForm;
  end;
end;

procedure TDay.Toggle;
begin
  if (Now_ < 0) or (Rows[Cur].Kind <> dkTask) then Exit;
  with Rows[Cur] do
    if Done then Ask(daChange, ['done', Id, '0'], T('Open again', 'Снова открыто'))
    else if Again then Ask(daChange, ['done', Id, '1'], T('Done, until the next time', 'Сделано, до следующего раза'))
    else Ask(daChange, ['done', Id, '1'], T('Done', 'Сделано'));
end;

procedure TDay.Remove(One: Boolean);
var
  S: AnsiString;
begin
  if (Now_ < 0) or (Rows[Cur].Kind = dkBirthday) then Exit;
  S := T('Deleted. Ctrl+Z brings it back', 'Удалено. Ctrl+Z вернёт');
  with Rows[Cur] do
    if Kind = dkAccount then Sync.Unlink(Id)
    else if Kind = dkNote then Ask(daChange, ['drop', Id], S)
    else if One then Ask(daChange, ['remove', Id, Which], S)
    else Ask(daChange, ['remove', Id, ''], S);
end;

procedure TDay.Undo;
begin
  Ask(daUndo, ['undo'], T('Undone', 'Отменено'));
end;

procedure TDay.Edit(One: Boolean);
var
  I: Integer;
begin
  if Now_ < 0 then Exit;
  if Rows[Cur].Kind = dkAccount then
  begin
    for I := 0 to High(Sync.Accounts) do
      if Sync.Accounts[I].Id = Rows[Cur].Id then
      begin
        Form := Default(TDayForm);
        Form.Kind := dkAccount; Form.Id := Rows[Cur].Id;
        with Sync.Accounts[I] do FillAccount(Kind, Address, User, '');
        FormNew := True;
      end;
    Exit;
  end;
  with Rows[Cur] do
  begin
    if Kind = dkNote then begin OpenNote := Id; Exit end;
    Form := Default(TDayForm);
    Form.Kind := Kind; Form.Id := Id;
    if Kind = dkBirthday then Form.Kind := dkPerson;
    if One then Form.Which := Which;
    if Calendars = nil then Ask(daLists, ['lists']);
    Ask(daForm, ['show', Id, Form.Which], Id + #9 + Which);
  end;
end;

procedure TDay.DayNote(D: TDateTime);
begin
  Ask(daNote, ['today', DateOut(D)]);
end;

procedure TDay.Import(const F: AnsiString);
begin
  Ask(daImport, ['import', F, '']);
end;

{ The form of an account has the lines that its kind needs }
procedure TDay.FillAccount(const Kind_, Address, User, Password: AnsiString);
const
  Kinds: array[0..3] of AnsiString = ('dav', 'google', 'microsoft', 'ics');

  procedure Put(const Key, Value, Ghost: AnsiString);
  begin
    SetLength(Form.F, Length(Form.F) + 1);
    Form.F[High(Form.F)] := Default(TDayField);
    Form.F[High(Form.F)].Key := Key;
    Form.F[High(Form.F)].Title := KeyText_(Key);
    Form.F[High(Form.F)].Value := Value;
    Form.F[High(Form.F)].Ghost := Ghost;
  end;

var
  I: Integer;
begin
  Form.F := nil;
  FormErr := ''; FormNote := ''; FormWait := False;
  if Form.Id = '' then Form.Title := T('Calendars and contacts of a server', 'Календари и контакты с сервера') else Form.Title := Form.Id;
  Put('service', '', '');
  for I := 0 to High(Kinds) do
    { one that is there stays what it is }
    if (Form.Id = '') or (Kinds[I] = Kind_) then
      with Form.F[0] do
      begin
        SetLength(Names, Length(Names) + 1); Names[High(Names)] := SyncKind(Kinds[I]);
        SetLength(Values, Length(Values) + 1); Values[High(Values)] := Kinds[I];
        if Kinds[I] = Kind_ then Pick := High(Values);
      end;
  case Kind_ of
    'dav':
      begin
        Put('address', Address, T('cloud.example.org, icloud.com, fastmail.com', 'cloud.example.org, icloud.com, fastmail.com'));
        Put('user', User, 'name@example.org');
        if Form.Id = '' then Put('password', Password, T('iCloud and Fastmail want one that is made for an app', 'iCloud и Fastmail требуют пароль для приложений'))
        else Put('password', Password, T('empty: it stays as it is', 'пусто: останется прежним'));
      end;
    'ics': Put('address', Address, 'https://example.org/holidays.ics');
    'google': Put('user', User, 'name@gmail.com');
    'microsoft': Put('user', User, 'name@outlook.com');
  end;
end;

function TDay.Pick_(I, N: Integer): Boolean;

  function Of_(const Key: AnsiString): AnsiString;
  var
    I: Integer;
  begin
    for I := 0 to High(Form.F) do if Form.F[I].Key = Key then Exit(Form.F[I].Value);
    Result := '';
  end;

begin
  with Form.F[I] do Pick := (Pick + N + Length(Names)) mod Length(Names);
  Result := Form.F[I].Key = 'service';
  if Result then FillAccount(Form.F[I].Values[Form.F[I].Pick], Of_('address'), Of_('user'), Of_('password'));
end;

function TDay.AskPw: Boolean;
begin
  Result := (Sync <> nil) and (Sync.NeedPassword <> '');
  if not Result then Exit;
  Form := Default(TDayForm);
  Form.Kind := dkAccount; Form.Id := Sync.NeedPassword;
  Form.Title := T('Password for ', 'Пароль для ') + Sync.NeedPassword;
  SetLength(Form.F, 1);
  Form.F[0] := Default(TDayField);
  Form.F[0].Key := 'password'; Form.F[0].Title := KeyText_('password');
  FormErr := ''; FormNote := '';
  FormNew := True;
end;

function TDay.FormSaid: AnsiString;
begin
  if Form.Kind <> dkAccount then Result := T('Saved', 'Сохранено')
  else if Form.F[0].Key = 'password' then Result := T('Synchronising...', 'Синхронизация...')
  else Result := T('Connected', 'Подключено');
end;

procedure TDay.LeaveForm;
begin
  if FormWait then Sync.GiveUp
  else if (Sync <> nil) and (Sync.NeedPassword <> '') and (Form.Kind = dkAccount) then Sync.Give('');
  FormWait := False; FormNote := ''; FormErr := '';
end;

{ The form with what is known }
procedure TDay.FillForm;

  function Of_(const Key: AnsiString): AnsiString;
  var
    I: Integer;
  begin
    for I := 0 to High(Facts) do if Facts[I].Key = Key then Exit(Facts[I].Value);
    Result := '';
  end;

  procedure Put(const Key, Value, Ghost: AnsiString; const Kind: AnsiString = '');
  begin
    SetLength(Form.F, Length(Form.F) + 1);
    Form.F[High(Form.F)] := Default(TDayField);
    Form.F[High(Form.F)].Key := Key;
    Form.F[High(Form.F)].Kind := Kind;
    Form.F[High(Form.F)].Title := KeyText_(Key);
    if Kind <> '' then Form.F[High(Form.F)].Title := Form.F[High(Form.F)].Title + ', ' + KindText(Kind);
    Form.F[High(Form.F)].Value := StringReplace(Value, #10, ' / ', [rfReplaceAll]);
    Form.F[High(Form.F)].Was := Form.F[High(Form.F)].Value;
    Form.F[High(Form.F)].Ghost := Ghost;
  end;

  procedure Choice(const AName, AValue, Chosen: AnsiString);
  begin
    with Form.F[High(Form.F)] do
    begin
      SetLength(Names, Length(Names) + 1); Names[High(Names)] := AName;
      SetLength(Values, Length(Values) + 1); Values[High(Values)] := AValue;
      if AValue = Chosen then Pick := High(Values);
      WasPick := Pick;
    end;
  end;

  procedure Lists_(const L: TStrings_);
  var
    I: Integer;
    N: AnsiString;
    Seen: Boolean;
  begin
    N := Of_('list');
    Put('list', '', '');
    Seen := N = '';
    for I := 0 to High(L) do begin Choice(L[I], L[I], N); Seen := Seen or (L[I] = N) end;
    if not Seen then Choice(N, N, N);
    if Form.F[High(Form.F)].Names = nil then Choice('Personal', 'Personal', 'Personal');
  end;

  { all that are there, and an empty one }
  procedure Many(const Key, Ghost: AnsiString);
  var
    I: Integer;
  begin
    for I := 0 to High(Facts) do if Facts[I].Key = Key then Put(Key, Facts[I].Value, '', Facts[I].Kind);
    Put(Key, '', Ghost);
  end;

var
  I, M: Integer;
  S, A, B: AnsiString;
begin
  Form.F := nil;
  FormErr := '';
  if Form.Kind = dkPerson then
  begin
    if Form.Id = '' then Form.Title := T('New contact', 'Новый контакт') else Form.Title := T('Contact', 'Контакт');
    Put('name', Of_('name'), '');
    Put('company', Of_('company'), '');
    Put('job', Of_('job'), '');
    Many('mail', 'name@example.org');
    Many('phone', '+31 6 ...');
    for I := 0 to High(Facts) do if Facts[I].Key = 'address' then Put('address', Facts[I].Value, '', Facts[I].Kind);
    if Of_('address') = '' then Put('address', '', T('Street, town', 'Улица, город'));
    Put('birthday', Of_('birthday'), '1990-01-31');
    Put('web', Of_('web'), '');
    Put('notes', Of_('notes'), '');
    Lists_(Books);
  end
  else begin
    if Form.Kind = dkTask then Form.Title := T('Task', 'Задача') else Form.Title := T('Appointment', 'Встреча');
    if Form.Which <> '' then Form.Title := Form.Title + T(', only this one', ', только эта');
    Put('title', Of_('title'), '');
    if Form.Kind = dkTask then Put('when', StringReplace(Of_('due'), 'T', ' ', []), T('tomorrow, or 2027-01-31 14:00', 'завтра, или 2027-01-31 14:00'))
    else begin
      A := Of_('start'); B := Of_('end');
      if (Copy(A, 1, 10) = Copy(B, 1, 10)) and (Length(A) > 10) then B := Copy(B, 12, 5);
      S := StringReplace(A, 'T', ' ', []);
      if (B <> '') and (B <> A) then S := S + ' - ' + StringReplace(B, 'T', ' ', []);
      Put('when', S, T('tomorrow 14:00-15:00', 'завтра 14:00-15:00'));
      Put('place', Of_('place'), '');
    end;
    if Form.Which = '' then
    begin
      Put('repeat', '', '');
      S := Of_('repeat');
      for I := 0 to High(Rules) do Choice(RepeatText(Rules[I]), Rules[I], S);
      if (S <> '') and (Form.F[High(Form.F)].Pick = 0) then Choice(RepeatText(S), S, S);
    end;
    Put('reminder', '', '');
    M := StrToIntDef(Of_('reminder'), -1);
    for I := 0 to High(Minutes_) do Choice(RemindText(Minutes_[I]), Copy(IntToStr(Minutes_[I]), 1, 9 * Ord(Minutes_[I] >= 0)), Copy(IntToStr(M), 1, 9 * Ord(M >= 0)));
    if (M > 0) and (Form.F[High(Form.F)].Pick = 0) then Choice(RemindText(M), IntToStr(M), IntToStr(M));
    if Form.Kind = dkTask then
    begin
      Put('priority', '', '');
      M := StrToIntDef(Of_('priority'), 0);
      if M > 0 then if M < 5 then S := '1' else if M = 5 then S := '5' else S := '9' else S := '0';
      Choice(T('None', 'Нет'), '0', S); Choice(T('High', 'Высокая'), '1', S);
      Choice(T('Medium', 'Средняя'), '5', S); Choice(T('Low', 'Низкая'), '9', S);
    end;
    if Form.Which = '' then Lists_(Calendars);
    Put('notes', Of_('notes'), '');
  end;
  FormNew := True;
end;

procedure TDay.Save;
var
  W: TStrings_;
  I: Integer;
  List, A, U, P: AnsiString;

  procedure Add(const S: AnsiString);
  begin
    SetLength(W, Length(W) + 1);
    W[High(W)] := S;
  end;

  { What was not touched is not sent, so that it stays exactly as another program wrote it.
    Several lines of a kind go together. }
  function Changed(const Key: AnsiString): Boolean;
  var
    I: Integer;
  begin
    Result := False;
    for I := 0 to High(Form.F) do
      if (Form.F[I].Key = Key) and ((Form.F[I].Value <> Form.F[I].Was) or (Form.F[I].Pick <> Form.F[I].WasPick)) then Exit(True);
  end;

  function Said(const F: TDayField): AnsiString;
  begin
    if F.Names <> nil then Result := F.Values[F.Pick]
    else Result := StringReplace(Trim(F.Value), ' / ', #10, [rfReplaceAll]);
  end;

begin
  if FormWait then Exit;
  FormErr := '';
  List := '';
  if (Form.Kind = dkAccount) and (Form.F[0].Key = 'password') then
  begin
    if Form.F[0].Value = '' then FormErr := SyncReason('nopassword', '')
    else begin Sync.Give(Form.F[0].Value); Form.F[0].Value := ''; FormDone := True end;
    Exit;
  end;
  if Form.Kind = dkAccount then
  begin
    A := ''; U := ''; P := '';
    for I := 1 to High(Form.F) do
      case Form.F[I].Key of 'address': A := Trim(Form.F[I].Value); 'user': U := Trim(Form.F[I].Value); 'password': P := Form.F[I].Value end;
    { the address of the mail says enough }
    if (A = '') and (Pos('@', U) > 0) and (Form.F[0].Values[Form.F[0].Pick] = 'dav') then A := U;
    FormWait := True;
    FormNote := T('Connecting...', 'Соединение...');
    Sync.Link(Form.Id, Form.F[0].Values[Form.F[0].Pick], A, U, P);
    Exit;
  end;
  for I := 0 to High(Form.F) do if Form.F[I].Key = 'list' then List := Said(Form.F[I]);
  W := nil;
  if Form.Kind = dkPerson then
  begin
    Add('person'); Add(Form.Id); Add(List);
    for I := 0 to High(Form.F) do
      if (Form.F[I].Key <> 'list') and (Changed(Form.F[I].Key) or (Form.Id = '') and (Said(Form.F[I]) <> '')) then
      begin Add(Form.F[I].Key); Add(Form.F[I].Kind); Add(Said(Form.F[I])) end;
  end
  else begin
    Add('save');
    if Form.Kind = dkTask then Add('t') else Add('e');
    Add(Form.Id); Add(Form.Which); Add(List);
    for I := 0 to High(Form.F) do
      if (Form.F[I].Key <> 'list') and Changed(Form.F[I].Key) then begin Add(Form.F[I].Key); Add(Said(Form.F[I])) end;
  end;
  AskList(daSave, W, '');
end;

{ ===== reminders ======================================================== }

procedure TDay.Watch;
var
  A: TDateTime;
begin
  if Sync <> nil then Sync.Watch;
  if (RangAt > 0) and (NowMs - RangAt < 20000) then Exit;
  RangAt := NowMs;
  if (Sync = nil) and SyncHere(Home) then NeedSync;
  A := RecodeTime(SysUtils.Now, HourOf(SysUtils.Now), MinuteOf(SysUtils.Now), 0, 0) + 1 / 1440;
  { what was missed while dn was not running for a moment }
  if RangTo = 0 then RangTo := A - 10 / 1440;
  if A <= RangTo + 1 / 86400 then Exit;
  Ask(daRing, ['reminders', TimeOut(RangTo), TimeOut(A)]);
  RangTo := A;
end;

end.
