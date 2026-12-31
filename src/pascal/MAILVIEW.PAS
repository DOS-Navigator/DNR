{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - mail in the terminal interface
//
//  F11 opens it. One window shows the list, a message, or a letter that is
//  being written. The work is done by TMail in dngmail, the text of a letter
//  is a TDoc of dngtext; the GUI uses both in the same way and has the same
//  keys, so whatever changes here should change in dngmbox.inc too.
//
//  Everything that handles long strings runs between U8On and U8Off, and no
//  view of the desktop may be asked to do anything there: see TAGMETA.PAS.
//
/////////////////////////////////////////////////////////////////////////}
unit MailView;
{$MODE OBJFPC}{$H+}

interface

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, dngfs, dngwin, dngtext, dngtool, dngmail, dngsafe, Objects, Advance, DnHelp, Drivers, Views, ToolWin;

procedure CM_Mail(AFP: Pointer);
{ The files that are chosen in the panel, in a new message }
procedure CM_MailFiles(AFP: Pointer);
{ A new message to this address, UTF-8. MailNews: how many are not read yet }
procedure CM_MailTo(const Addr: AnsiString);
function  MailNews: Integer;
{ This letter, found by SEEKVIEW.PAS. MailOpen: the mail that is open, or nil }
procedure CM_MailShow(const Account, Box, Id: AnsiString);
function  MailOpen: TMail;
{ Goes on with a letter that was not sent when dn ended }
procedure MailLost(const L: TLost);

{ What PDFVIEW.PAS needs too. Between U8On and U8Off: }
function  Chars(const S: AnsiString; P: Integer): Integer;
function  Cut(const S: AnsiString; W: Integer): ShortString;
function  Many(N: Integer; const One, More, Ru: ShortString): ShortString;
procedure Put(var B: TDrawBuffer; X, W: Integer; const S: ShortString; Color: Byte);
procedure PutLong(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; Color: Byte);  { UTF-8 }
function  KeyOf(const E: TEvent; out M: Byte; out Ch: AnsiString): Word;
function  AskLine(const ATitle, ALabel: ShortString; var S: AnsiString; Hist: Word): Boolean;
function  Confirm(const Text: ShortString; Buttons: Word): Word;
{ Dir: where the files are shown first, and then where one was chosen; '' = none was }
function  PickFile(const ATitle, AButton: ShortString; var Dir: AnsiString; Ctx: Word): AnsiString;
procedure OpenWeb(const Url: AnsiString; out Why: AnsiString);
{ and outside }
function  PasswordBox(const ATitle, ALabel, AButton: ShortString; Ctx: Word; out Pw: AnsiString): Boolean;

implementation

uses
  Math, dnglay, Dialogs, DnApp, DnMessages, Commands, FlPanelX, Drives, DnPlat, DnUtil, TagMeta;

const
  hsMailFind = 152;
  hsMailText = 153;

  WriteCols = 72;                        { lines of a letter are broken here }
  PageMost = 100;                        { and those of a message here }
  atText = 4;                            { the places in a letter after its fields }
  atFiles = 5;

type
  TMode = (mdList, mdRead, mdWrite);
  TAsk = (asNone, asPassword, asAccount);

  PMailView = ^TMailView;
  TMailView = object(TView)
    Mode: TMode;
    Bar: PScrollBar;
    BarBusy: Boolean;
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    Dir: AnsiString;                     { where files go and come from }
    Start: Boolean;
    Asking: TAsk;
    Want: AnsiString;                    { the account that was open before }
    Auto: QWord;
    { the list }
    Cur, Top: Integer;
    Id, Problem: AnsiString;
    { a message }
    PTop, Sel, Match: Integer;
    Look: AnsiString;
    { a letter }
    D: TDraft;
    Kind: TDraftKind;
    Soon: AnsiString;                    { a message that is fetched to be answered }
    Files: TStrings_;                    { for a new letter }
    SendTo: AnsiString;                  { and to whom }
    Lost: TLost;                         { one that was found again, see SAFETEXT.PAS }
    F: array[0..3] of TInput;
    Doc: TDoc;
    At_, FileNo, VTop, VLeft: Integer;
    Sending, Touched, Anyway: Boolean;
    constructor Init(var R: TRect; ABar: PScrollBar);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    { how the list and the message share the window }
    procedure Share(out LW, LH, MX, MY, MW, MH: Integer);
    { a row of the list, of the message or of the letter, which is W wide; Y -1 is the last one of the window }
    procedure DrawRow(Y, W: Integer; What: TMode; var B: TDrawBuffer);
    { is the message that was read last the one under the cursor? }
    function  Shown: Boolean;
    function  HeadRow(Y: Integer; out Lab, Text: AnsiString): Boolean;
    function  HeadOf(What: TMode): Integer;
    function  BodyOf(What: TMode): Integer;
    function  HeadRows: Integer;
    function  BodyRows: Integer;
    function  Title: AnsiString;
    procedure Go(I: Integer);
    procedure OpenAcc(I: Integer);
    function  Picked: TStrings_;
    procedure Gone_(const L: TStrings_);
    procedure Erase;
    procedure Scroll(N: Integer);
    procedure NextLink(Way: Integer);
    procedure Follow(I: Integer);
    procedure FindText;
    procedure Boxes(Moving: Boolean);
    procedure Account(I: Integer);
    procedure Key(K: Word; M: Byte);
    procedure Typed(const S: AnsiString);
    procedure Write_(AKind: TDraftKind);
    procedure ShowLetter;
    procedure TakeLetter;
    procedure OpenLost;
    procedure EndWrite;
    procedure Send(Keep: Boolean);
    procedure WriteKey(K: Word; M: Byte);
    function  FileCount: Integer;
    function  FileName_(I: Integer): AnsiString;
    function  ClipGet: AnsiString;
    procedure ClipPut(const S: AnsiString);
  end;

  PMailDlg = ^TMailDlg;
  TMailDlg = object(TToolWin)
    View: PMailView;
    procedure Make; virtual;
    procedure Poll; virtual;
    function  MayGo(Quit: Boolean): Boolean; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
    procedure Begin_(const ADir: AnsiString; const Files: TStrings_);
  end;

var
  Ml: TMail = nil;
  LastAcc: AnsiString;
  PickDir: AnsiString;                   { where a file was attached from }

{ ---- small things ---- }

{ Cells before byte P }
function Chars(const S: AnsiString; P: Integer): Integer;
var
  I, N: Integer;
  Cp: LongWord;
begin
  Result := 0;
  I := 1;
  while (I <= P) and (I <= Length(S)) do
  begin
    N := PlatChar(@S[I], Length(S) - I + 1, Cp);
    if N = 0 then begin N := 1; Cp := 32 end;
    if (I > 1) or (PlatWidth(Cp) > 0) then Inc(Result, PlatWidth(Cp)) else Inc(Result);
    Inc(I, N);
  end;
end;

function Cut(const S: AnsiString; W: Integer): ShortString;
begin
  Result := ToDos(S);
  if (StrCells(Result) > W) and (W > 3) then Result := CutCells(Result, W - 3) + '...';
end;

function Many(N: Integer; const One, More, Ru: ShortString): ShortString;
begin
  if N = 1 then Result := Num(N) + ' ' + Tr(One, Ru) else Result := Num(N) + ' ' + Tr(More, Ru);
end;

procedure Put(var B: TDrawBuffer; X, W: Integer; const S: ShortString; Color: Byte);
begin
  if (W > 0) and (S <> '') then MoveStr(B[X], CutCells(S, W), Color);
end;

procedure PutLong(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; Color: Byte);
begin
  if (W > 0) and (S <> '') then PlatPutUtf8(@B[X], @S[1], Length(S), W, Color);
end;

{ A key of the terminal as the GUI knows it. 0 = none; Ch: what it types }
function KeyOf(const E: TEvent; out M: Byte; out Ch: AnsiString): Word;
const
  Keys: array[0..33] of record Code, K: Word; M: Byte end = (
    (Code: kbEsc; K: kkEsc; M: 0), (Code: kbEnter; K: kkEnter; M: 0), (Code: kbCtrlEnter; K: kkEnter; M: kmCtrl),
    (Code: kbAltEnter; K: kkEnter; M: kmCtrl), (Code: kbTab; K: kkTab; M: 0), (Code: kbShiftTab; K: kkTab; M: kmShift),
    (Code: kbBack; K: kkBack; M: 0), (Code: kbCtrlBack; K: kkBack; M: kmCtrl), (Code: kbAltBack; K: Ord('Z'); M: kmCtrl),
    (Code: kbIns; K: kkIns; M: 0), (Code: kbDel; K: kkDel; M: 0), (Code: kbShiftIns; K: Ord('V'); M: kmCtrl),
    (Code: kbShiftDel; K: Ord('X'); M: kmCtrl), (Code: kbCtrlIns; K: Ord('C'); M: kmCtrl),
    (Code: kbCtrlUp; K: kkUp; M: kmCtrl), (Code: kbCtrlDown; K: kkDown; M: kmCtrl),
    (Code: kbCtrlLeft; K: kkLeft; M: kmCtrl), (Code: kbCtrlRight; K: kkRight; M: kmCtrl),
    (Code: kbCtrlHome; K: kkHome; M: kmCtrl), (Code: kbCtrlEnd; K: kkEnd; M: kmCtrl),
    (Code: kbUp; K: kkUp; M: 0), (Code: kbDown; K: kkDown; M: 0), (Code: kbLeft; K: kkLeft; M: 0),
    (Code: kbRight; K: kkRight; M: 0), (Code: kbHome; K: kkHome; M: 0), (Code: kbEnd; K: kkEnd; M: 0),
    (Code: kbPgUp; K: kkPgUp; M: 0), (Code: kbPgDn; K: kkPgDn; M: 0), (Code: kbF11; K: kkF11; M: 0),
    (Code: kbAltLeft; K: kkLeft; M: kmAlt), (Code: kbAltRight; K: kkRight; M: kmAlt),
    (Code: kbGrayPlus; K: kkPlus; M: 0), (Code: kbGrayMinus; K: kkMinus; M: 0), (Code: kbGrayAst; K: kkStar; M: 0));
var
  I: Integer;
begin
  M := 0; Ch := '';
  { those of every window }
  if (E.KeyCode = kbCtrlF4) or (E.KeyCode = kbCtrlF5) then Exit(0);
  for I := 0 to High(Keys) do
    if Keys[I].Code = E.KeyCode then
    begin
      M := Keys[I].M;
      Result := Keys[I].K;
      { Shift with a movement key selects }
      if (Result >= kkUp) and (Result <= kkPgDn) and (PlatKeyShift and 3 <> 0) then M := M or kmShift;
      { these also type }
      case Result of kkStar: Ch := '*'; kkPlus: Ch := '+'; kkMinus: Ch := '-' end;
      Exit;
    end;
  for I := 0 to 9 do
  begin
    Result := kkF1 + I;
    if E.KeyCode = kbF1 + I * 256 then Exit;
    if E.KeyCode = kbShiftF1 + I * 256 then begin M := kmShift; Exit end;
    if E.KeyCode = kbCtrlF1 + I * 256 then begin M := kmCtrl; Exit end;
    if E.KeyCode = kbAltF1 + I * 256 then begin M := kmAlt; Exit end;
  end;
  Result := 0;
  if E.CharCode in [#1..#26] then begin M := kmCtrl; Exit(Ord('A') + Ord(E.CharCode) - 1) end;
  if E.CharCode >= ' ' then
  begin
    Ch := TypedText(E);
    if E.CharCode = ' ' then Result := kkSpace;
  end;
end;

{ Shows an address in ELinks. A document comes from outside, so it must not open files of this computer }
procedure OpenWeb(const Url: AnsiString; out Why: AnsiString);
var
  Code: Integer;
  Args: TStrings_;
begin
  Why := '';
  if not WebMayGo('https:', Url) then
  begin Why := FromDos(Tr('Links of this kind do not work here: ', 'Такие ссылки здесь не открываются: ')) + Url; Exit end;
  if ToolPath(tlWeb) = '' then begin Why := ToolMissing(tlWeb); Exit end;
  Args := WebHereArgs(Url);
  U8Off;
  LeaveScreen;
  U8On; Code := ToolHere(tlWeb, Args, RunDir); U8Off;
  ReturnToScreen;
  U8On;
  if Code < 0 then Why := FromDos(Tr('ELinks could not be started', 'Не удалось запустить ELinks'));
end;

{ ---- the window ---- }

procedure TMailDlg.Make;
var
  R: TRect;
  B: PScrollBar;
begin
  { it has all of the desktop, like a page or a file that is viewed }
  R.Assign(Size.X - 2, 2, Size.X - 1, Size.Y - 2);
  B := New(PScrollBar, Init(R));
  Insert(B);
  B^.GrowMode := gfGrowLoX or gfGrowHiX or gfGrowHiY;
  R.Assign(1, 1, Size.X - 2, Size.Y - 1);
  View := New(PMailView, Init(R, B));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TMailDlg.Poll;
begin
  View^.Poll;
end;

constructor TMailView.Init(var R: TRect; ABar: PScrollBar);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  EventMask := EventMask or evBroadcast;
  HelpCtx := hcMailList;
  Mode := mdList; Bar := ABar; BarBusy := False;
  Line := ''; Bad := False; Dir := ''; Start := False; Asking := asNone; Want := ''; Auto := 0;
  Cur := 0; Top := 0; Id := ''; Problem := '';
  PTop := 0; Sel := -1; Match := -1; Look := '';
  D := Default(TDraft); Kind := dkNew; Soon := ''; Files := nil; SendTo := '';
  Doc := nil;
  At_ := 0; FileNo := 0; VTop := 0; VLeft := 0;
  Sending := False; Touched := False; Anyway := False;
end;

destructor TMailView.Done;
begin
  FreeAndNil(Doc);
  D := Default(TDraft); Files := nil; SendTo := '';
  Line := ''; Dir := ''; Want := ''; Id := ''; Problem := ''; Look := ''; Soon := '';
  Finalize(F);
  inherited Done;
end;

function TMailView.GetPalette: PPalette;
const
  { 1 the window, 2..4 labels, 5 text and list, 6 the cursor, 7 marked and links,
    8 what is quoted, 9 a field, 10 selected in it }
  P: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @P;
end;

procedure TMailView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

{ The server names its mailboxes, except the one that is the same everywhere }
function BoxName(I: Integer): AnsiString;
begin
  Result := Ml.BoxTitle(I);
  if (Result <> '') and (Ml.Boxes[I].Role = brInbox) then Result := FromDos(Tr('Inbox', 'Входящие'));
end;

function TMailView.Title: AnsiString;
begin
  Result := FromDos(Tr('Mail', 'Почта'));
  case Mode of
    mdList:
      if Ml.Acc >= 0 then
      begin
        if Ml.Boxes <> nil then Result := BoxName(Ml.Box);
        Result := Result + ' - ' + Ml.Accounts[Ml.Acc].Email;
        if Ml.Query <> '' then Result := Result + ' - ' + Ml.Query;
      end;
    mdRead: if Ml.HasMsg and (Ml.Msg.Subject <> '') then Result := Ml.Msg.Subject;
    mdWrite:
      case D.Kind of
        dkReply, dkReplyAll: Result := FromDos(Tr('Reply', 'Ответ'));
        dkForward: Result := FromDos(Tr('Forward', 'Пересылка'));
        dkDraft: Result := FromDos(Tr('Draft', 'Черновик'));
      else Result := FromDos(Tr('New message', 'Новое письмо'));
      end;
  end;
end;

{ ---- drawing ---- }

{ What stands above the text of a message }
function TMailView.HeadRow(Y: Integer; out Lab, Text: AnsiString): Boolean;
var
  I, N: Integer;

  function This(const L, T: AnsiString): Boolean;
  begin
    Result := False;
    if T = '' then Exit;
    if N = Y then begin Lab := L; Text := T; Result := True end;
    Inc(N);
  end;

begin
  N := 0; Lab := ''; Text := '';
  Result := True;
  if This(FromDos(Tr('From', 'От')), Ml.Msg.From) then Exit;
  if This(FromDos(Tr('To', 'Кому')), Ml.Msg.To_) then Exit;
  if This(FromDos(Tr('Cc', 'Копия')), Ml.Msg.Cc) then Exit;
  Text := '';
  for I := 0 to High(Ml.Msg.Files) do
  begin
    if I > 0 then Text := Text + ', ';
    Text := Text + Ml.Msg.Files[I].Name + ' (' + HumanSize(Ml.Msg.Files[I].Size) + ')';
  end;
  Result := This(FromDos(Tr('Files', 'Файлы')), Text);
  if not Result then Text := '';
end;

{ The list is beside the message or above it where both have room. A letter that is written has all of it }
procedure TMailView.Share(out LW, LH, MX, MY, MW, MH: Integer);
var
  H: Integer;
begin
  H := Size.Y - 1;
  LW := Size.X; LH := H; MX := 0; MY := 0; MW := Size.X; MH := H;
  if Mode = mdWrite then Exit;
  case Arrange(Size.X, H, 56, 50, 10, 18, 150) of
    arSide:
      begin
        LW := EnsureRange(Size.X * 2 div 5, 55, 130);
        MX := LW + 1; MW := Size.X - MX;
      end;
    arStack:
      begin
        LH := Max(H * 2 div 5, 10);
        MY := LH + 1; MH := H - MY;
      end;
  end;
end;

function TMailView.Shown: Boolean;
begin
  Result := Ml.HasMsg and ((Mode = mdRead) or (Cur <= High(Ml.Rows)) and (Ml.Msg.Id = Ml.Rows[Cur].Id));
end;

function TMailView.HeadRows: Integer;
begin
  Result := HeadOf(Mode);
end;

function TMailView.BodyRows: Integer;
begin
  Result := BodyOf(Mode);
end;

function TMailView.HeadOf(What: TMode): Integer;
var
  A, B: AnsiString;
begin
  Result := 0;
  case What of
    mdRead: while HeadRow(Result, A, B) do Inc(Result);
    mdWrite: Result := 4 + Ord(FileCount > 0);
  end;
end;

{ Rows for the list or the text; the last row of the window tells what is going on }
function TMailView.BodyOf(What: TMode): Integer;
var
  LW, LH, MX, MY, MW, MH: Integer;
begin
  Share(LW, LH, MX, MY, MW, MH);
  if What = mdList then Result := LH else Result := MH - HeadOf(What);
  if Result < 1 then Result := 1;
end;

procedure TMailView.DrawRow(Y, W: Integer; What: TMode; var B: TDrawBuffer);
var
  I, N, X, X2, Off: Integer;
  C, C2: Byte;
  Lab, Text: AnsiString;
  S, T: ShortString;
  X0, Y0, X1, Y1: Integer;

  procedure Status;
  var
    I: Integer;
  begin
    if Line <> '' then
    begin
      C := GetColor(1);
      if Bad then C := GetColor(3);
      Put(B, 1, W - 2, Cut(Line, W - 2), C);
      Exit;
    end;
    C := GetColor(2);
    S := '';
    case Mode of
      mdList:
        if Ml.Boxes <> nil then
        begin
          N := 0;
          for I := 0 to High(Ml.Rows) do if Ml.Rows[I].Marked then Inc(N);
          if N > 0 then S := Many(N, 'message marked', 'messages marked', 'отмечено')
          else begin
            N := Ml.Total;
            if N < 0 then N := Length(Ml.Rows);
            if Ml.Query <> '' then S := Many(N, 'match', 'matches', 'найдено')
            else S := Many(N, 'message', 'messages', 'писем');
            if (Ml.Query = '') and (Ml.Boxes[Ml.Box].Unread > 0) then
              S := S + ', ' + Num(Ml.Boxes[Ml.Box].Unread) + Tr(' unread', ' новых');
          end;
        end;
      mdRead:
        begin
          { where a link really leads }
          if (Sel >= 0) and (Sel <= High(Ml.Page.Links)) then S := Cut(Ml.Page.Links[Sel].Url, W - 14)
          else if Ml.Page.Links <> nil then S := Tr('Tab goes through the links', 'Tab - к следующей ссылке');
          if Length(Ml.Page.Lines) > BodyRows then
          begin
            N := (PTop + BodyRows) * 100 div Length(Ml.Page.Lines);
            if N > 100 then N := 100;
            T := Num(N) + '%';
            Put(B, W - 1 - Length(T), Length(T), T, C);
          end;
        end;
      mdWrite:
        if Sending then S := Tr('Sending the message...', 'Письмо отправляется...')
        else if At_ = atFiles then S := Tr('Del takes the file off the message', 'Del - не посылать этот файл')
        else if At_ < atText then S := Tr('Tab goes to the next field. Commas separate addresses', 'Tab - дальше. Адреса через запятую')
        else S := Tr('Shift-Tab goes back to the subject', 'Shift-Tab - назад к теме');
    end;
    Put(B, 1, W - 2, S, C);
    if Mode = mdList then
    begin
      if Ml.Busy then T := Tr('Updating', 'Обновление') else T := Tr('Alt-F1 mailboxes', 'Alt-F1 папки');
      Put(B, W - 1 - Length(T), Length(T), T, C);
    end;
  end;

  procedure ListRow;
  begin
    I := Top + Y;
    C := GetColor(5);
    MoveChar(B, ' ', C, W);
    if Ml.Rows = nil then
    begin
      S := '';
      T := '';
      if Problem <> '' then
      begin
        { it may be long }
        if Y in [1..4] then S := ToDos(Copy(Problem, 1 + AtCol(Problem, (Y - 1) * (W - 6)), AtCol(Problem, Y * (W - 6)) - AtCol(Problem, (Y - 1) * (W - 6))));
        if Y = 6 then S := Tr('Ctrl-R tries again. Alt-F1 leads to the settings of the account.',
                              'Ctrl-R - ещё раз. Alt-F1 - настройки почты.');
        Put(B, 3, W - 6, S, C);
        Exit;
      end;
      if Y <> 2 then Exit;
      if Ml.AskPassword then S := Tr('Waiting for the password', 'Нужен пароль')
      else if Ml.Busy then
        if Ml.Boxes = nil then S := Tr('Connecting...', 'Соединение...') else S := Tr('Loading...', 'Загрузка...')
      else if Ml.Query <> '' then S := Tr('No message matches', 'Ничего не найдено')
      else if Ml.Boxes <> nil then S := Tr('There are no messages here', 'Здесь нет писем');
      Put(B, (W - Length(S)) div 2, W, S, C);
      Exit;
    end;
    if I > High(Ml.Rows) then Exit;
    with Ml.Rows[I] do
    begin
      if Marked then C := GetColor(7);
      { the message beside the list has the cursor }
      if (I = Cur) and (Mode = mdList) then C := GetColor(6);
      MoveChar(B, ' ', C, W);
      if (I = Cur) and (Mode <> mdList) then Put(B, 2, 1, #16, C);
      if Marked then Put(B, 0, 1, #251, C);
      if not Seen then Put(B, 1, 1, #254, C);
      Text := From;
      if (Ml.Box >= 0) and (Ml.Boxes[Ml.Box].Role in [brSent, brDrafts]) then Text := To_;
      { in a narrow list the subject needs the room more than the sender and the hour }
      N := EnsureRange(W div 4, 10, 22);
      if Text = '' then S := '-' else S := Cut(Text, N);
      Put(B, 3, N, S, C);
      Inc(N, 5);
      S := ToDos(MailWhen(Time));
      if (W < 68) and (Length(S) > 8) and (S[Length(S) - 2] = ':') then S := Copy(S, 1, Length(S) - 6);
      X := W - 1 - Length(S);
      Put(B, X, 20, S, C);
      Dec(X, 4);
      if Flagged then Put(B, X, 1, '*', C);
      if Files then Put(B, X + 1, 1, '+', C);
      if Answered then Put(B, X + 2, 1, '<', C);
      if Subject = '' then S := Tr('No subject', 'Без темы') else S := Cut(Subject, X - N - 1);
      Put(B, N, X - N - 1, S, C);
    end;
  end;

  procedure TextRow;
  var
    N: Integer;
  begin
    C := GetColor(5);
    MoveChar(B, ' ', C, W);
    I := PTop + Y - HeadOf(mdRead);
    if (Length(Ml.Page.Lines) <= 1) and ((Ml.Page.Lines = nil) or (Ml.Page.Lines[0].Text = '')) then
    begin
      if (Y - HeadOf(mdRead) = 1) and not Ml.Busy then
        Put(B, 1, W - 2, Tr('This message has no text.', 'В этом письме нет текста.'), C);
      Exit;
    end;
    if I > High(Ml.Page.Lines) then Exit;
    with Ml.Page.Lines[I] do
    begin
      if (Text <> '') and (Text[1] = '>') then C := GetColor(8);
      PutLong(B, 1, W - 2, Text, C);
      if I = Match then MoveChar(B[1], #0, GetColor(6), W - 2);
      for N := 0 to High(Spans) do
      begin
        if Spans[N].Link = 0 then Continue;
        X := 1 + Chars(Text, Spans[N].P - 1); X2 := 1 + Chars(Text, Spans[N].P + Spans[N].L - 1);
        if X2 > W - 1 then X2 := W - 1;
        C2 := GetColor(7);
        if Spans[N].Link - 1 = Sel then C2 := GetColor(6);
        if X2 > X then MoveChar(B[X], #0, C2, X2 - X);
      end;
    end;
  end;

  procedure FieldRow;
  const
    En: array[0..3] of ShortString = ('To', 'Cc', 'Bcc', 'Subject');
    Ru: array[0..3] of ShortString = ('Кому', 'Копия', 'Скрытая', 'Тема');
  begin
    C := GetColor(2);
    if At_ = Y then C := GetColor(3);
    Put(B, 1, 12, Tr(En[Y], Ru[Y]), C);
    C := GetColor(9);
    N := W - 15;
    MoveChar(B[14], ' ', C, N);
    Off := 0;
    if At_ = Y then Off := Chars(F[Y].Text, F[Y].Caret) - (N - 3);
    if Off < 0 then Off := 0;
    Text := Copy(F[Y].Text, 1 + AtCol(F[Y].Text, Off), 900);
    PutLong(B, 15, N - 1, Text, C);
    if (At_ = Y) and (F[Y].Anchor <> F[Y].Caret) then
    begin
      X := Chars(F[Y].Text, F[Y].Anchor) - Off; X2 := Chars(F[Y].Text, F[Y].Caret) - Off;
      if X > X2 then begin I := X; X := X2; X2 := I end;
      if X < 0 then X := 0;
      if X2 > N - 1 then X2 := N - 1;
      if X2 > X then MoveChar(B[15 + X], #0, GetColor(10), X2 - X);
    end;
    if At_ = Y then SetCursor(15 + Chars(F[Y].Text, F[Y].Caret) - Off, Y);
  end;

  procedure FilesRow;
  var
    I: Integer;
  begin
    C := GetColor(2);
    if At_ = atFiles then C := GetColor(3);
    Put(B, 1, 12, Tr('Files', 'Файлы'), C);
    X := 15;
    for I := 0 to FileCount - 1 do
    begin
      { the chosen one is always there to be seen }
      if (At_ = atFiles) and (FileCount > 3) and (I < FileNo - 1) then Continue;
      S := Cut(NameOf(FileName_(I)), 24);
      if X + StrCells(S) + 4 > W then begin Put(B, X, W - X - 1, '...', GetColor(1)); Break end;
      C := GetColor(1);
      if (At_ = atFiles) and (I = FileNo) then C := GetColor(10);
      Put(B, X, 40, ' ' + S + ' ', C);
      Inc(X, StrCells(S) + 3);
    end;
  end;

  procedure LetterRow;
  begin
    C := GetColor(5);
    MoveChar(B, ' ', C, W);
    I := VTop + Y - HeadRows;
    if I >= Doc.Count then Exit;
    Text := Printable(Doc.Lines[I]);
    if (Text <> '') and (Text[1] = '>') then C := GetColor(8);
    PutLong(B, 1, W - 2, Copy(Text, 1 + AtCol(Text, VLeft), MaxInt), C);
    { the line goes on }
    if Chars(Text, Length(Text)) - VLeft > W - 2 then Put(B, W - 1, 1, #16, GetColor(7));
    if Doc.HasSel then
    begin
      Doc.SelRange(X0, Y0, X1, Y1);
      if (I >= Y0) and (I <= Y1) then
      begin
        X := 0; X2 := ColOf(Doc.Lines[I], Length(Doc.Lines[I])) + 1;
        if I = Y0 then X := ColOf(Doc.Lines[I], X0);
        if I = Y1 then X2 := ColOf(Doc.Lines[I], X1);
        Dec(X, VLeft); Dec(X2, VLeft);
        if X < 0 then X := 0;
        if X2 > W - 2 then X2 := W - 2;
        if X2 > X then MoveChar(B[1 + X], #0, GetColor(6), X2 - X);
      end;
    end;
    if (At_ = atText) and (I = Doc.CY) then SetCursor(1 + ColOf(Doc.Lines[I], Doc.CX) - VLeft, Y);
  end;

begin
  MoveChar(B, ' ', GetColor(1), W);
  if Y < 0 then begin Status; Exit end;
  case What of
    mdList: ListRow;
    mdRead:
      if not Shown then
      begin
        MoveChar(B, ' ', GetColor(5), W);
        if (Y = 2) and (Ml.Rows <> nil) then
        begin
          S := Cut(FromDos(Tr('Enter opens a message here', 'Enter - открыть письмо здесь')), W - 2);
          Put(B, (W - Length(S)) div 2, W - 1, S, GetColor(5));
        end;
      end
      else if HeadRow(Y, Lab, Text) then
      begin
        Put(B, 1, 7, ToDos(Lab), GetColor(2));
        N := W - 11;
        if Y = 0 then
        begin
          S := ToDos(MailWhen(Ml.Msg.Time));
          Put(B, W - 1 - Length(S), 20, S, GetColor(2));
          Dec(N, Length(S) + 2);
        end;
        Put(B, 9, N, Cut(Text, N), GetColor(1));
      end
      else TextRow;
    mdWrite:
      if Y < 4 then FieldRow
      else if Y < HeadRows then FilesRow
      else LetterRow;
  end;
end;

procedure TMailView.Draw;
var
  B, B2: TDrawBuffer;
  Y, N, V, C: Integer;
  LW, LH, MX, MY, MW, MH: Integer;
  T: ShortString;
begin
  if Ml = nil then begin inherited Draw; Exit end;
  U8On;
  T := ToDos(Title);
  Share(LW, LH, MX, MY, MW, MH);
  { what has to be in view }
  if Mode <> mdWrite then
  begin
    if Cur < Top then Top := Cur;
    if Cur >= Top + LH then Top := Cur - LH + 1;
    if Top > Length(Ml.Rows) - LH then Top := Length(Ml.Rows) - LH;
    if Top < 0 then Top := 0;
  end;
  case Mode of
    mdList: begin N := Length(Ml.Rows); V := Top end;
    mdRead: begin Scroll(0); N := Length(Ml.Page.Lines); V := PTop end;
  else
    if Doc.CY < VTop then VTop := Doc.CY;
    if Doc.CY >= VTop + BodyRows then VTop := Doc.CY - BodyRows + 1;
    C := ColOf(Doc.Lines[Doc.CY], Doc.CX);
    if C < VLeft then VLeft := C;
    if C > VLeft + Size.X - 4 then VLeft := C - Size.X + 12;
    if C < Size.X - 4 then VLeft := 0;
    N := Doc.Count; V := VTop;
  end;
  U8Off;
  PMailDlg(Owner)^.Named(T);
  if (Mode = mdWrite) and (At_ <> atFiles) and not Sending then ShowCursor else HideCursor;
  for Y := 0 to Size.Y - 1 do
  begin
    U8On;
    if Y = Size.Y - 1 then DrawRow(-1, Size.X, Mode, B)
    else if MX > 0 then
    begin
      DrawRow(Y, LW, mdList, B);
      DrawRow(Y, MW, mdRead, B2);
      MoveChar(B[LW], #179, GetColor(5), 1);
      Move(B2, B[MX], MW * SizeOf(B[0]));
    end
    else if MY = 0 then DrawRow(Y, Size.X, Mode, B)
    else if Y < LH then DrawRow(Y, Size.X, mdList, B)
    else if Y = LH then MoveChar(B, #196, GetColor(5), Size.X)
    else DrawRow(Y - MY, Size.X, mdRead, B);
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  BarBusy := True;
  if N > BodyRows then N := N - BodyRows else N := 0;
  Bar^.SetParams(V, 0, N, BodyRows - 1, 1);
  BarBusy := False;
end;

{ ---- the list ---- }

procedure TMailView.Go(I: Integer);
begin
  if I > High(Ml.Rows) then I := High(Ml.Rows);
  if I < 0 then I := 0;
  Cur := I;
  Id := '';
  if Cur <= High(Ml.Rows) then Id := Ml.Rows[Cur].Id;
  { the next part is fetched before it is needed }
  if Cur > High(Ml.Rows) - 30 then Ml.More;
end;

procedure TMailView.OpenAcc(I: Integer);
begin
  Ml.Open(I);
  Mode := mdList; Cur := 0; Top := 0; Id := ''; Problem := '';
  if Ml.Acc >= 0 then begin Want := Ml.Accounts[I].Id; LastAcc := Want end;
end;

{ What a command is about: the message that is open, those that are marked, or the one under the cursor }
function TMailView.Picked: TStrings_;
var
  I: Integer;
begin
  Result := nil;
  if (Mode = mdRead) and Ml.HasMsg then begin Add_(Result, Ml.Msg.Id); Exit end;
  for I := 0 to High(Ml.Rows) do if Ml.Rows[I].Marked then Add_(Result, Ml.Rows[I].Id);
  if (Result = nil) and (Cur <= High(Ml.Rows)) then Add_(Result, Ml.Rows[Cur].Id);
end;

procedure TMailView.Gone_(const L: TStrings_);
var
  I: Integer;
begin
  for I := 0 to High(L) do if Ml.HasMsg and (L[I] = Ml.Msg.Id) then begin Ml.HasMsg := False; Mode := mdList end;
  I := Ml.Row(Id);
  if I < 0 then I := Cur;
  Go(I);
end;

procedure TMailView.Erase;
var
  L: TStrings_;
begin
  L := Picked;
  if L = nil then Exit;
  Ml.Delete_(L);
  Gone_(L);
end;

{ ---- a message ---- }

procedure TMailView.Scroll(N: Integer);
var
  Most: Integer;
begin
  Most := Length(Ml.Page.Lines) - BodyRows;
  if Most < 0 then Most := 0;
  if N > Most - PTop then PTop := Most else PTop := PTop + N;
  if PTop < 0 then PTop := 0;
end;

procedure TMailView.NextLink(Way: Integer);
var
  I, N: Integer;

  function Seen(K: Integer): Boolean;
  begin
    Result := (Ml.Page.Links[K].Line >= PTop) and (Ml.Page.Links[K].Line < PTop + BodyRows);
  end;

begin
  N := Length(Ml.Page.Links);
  if N = 0 then begin Say(FromDos(Tr('There are no links in this message', 'В этом письме нет ссылок'))); Exit end;
  I := Sel;
  if (I < 0) or (I >= N) or not Seen(I) then
  begin
    if Way > 0 then
    begin
      I := 0;
      while (I < N - 1) and (Ml.Page.Links[I].Line < PTop) do Inc(I);
    end
    else begin
      I := N - 1;
      while (I > 0) and (Ml.Page.Links[I].Line >= PTop + BodyRows) do Dec(I);
    end;
  end
  else I := (I + Way + N) mod N;
  Sel := I;
  if not Seen(I) then begin PTop := Ml.Page.Links[I].Line - BodyRows div 3; Scroll(0) end;
end;

procedure TMailView.Follow(I: Integer);
var
  U, Why: AnsiString;
  K: Integer;
begin
  if (I < 0) or (I > High(Ml.Page.Links)) then
  begin Say(FromDos(Tr('Choose a link first with Tab', 'Сначала выберите ссылку: Tab'))); Exit end;
  U := Ml.Page.Links[I].Url;
  if Pos('mailto:', LowerCase(U)) = 1 then
  begin
    U := Copy(U, 8, MaxInt);
    K := Pos('?', U);
    if K > 0 then SetLength(U, K - 1);
    Write_(dkNew);
    if Mode = mdWrite then InputSet(F[0], OneLine(StringReplace(U, '%40', '@', [rfReplaceAll])));
    Exit;
  end;
  OpenWeb(U, Why);
  if Why <> '' then Say(Why, True);
end;

{ Looks for it from the line after the last match, and starts over at the end }
procedure TMailView.FindText;
var
  I, L, From: Integer;
begin
  if Look = '' then Exit;
  From := Match + 1;
  if (Match < PTop) or (Match >= PTop + BodyRows) then From := PTop;
  for I := 0 to High(Ml.Page.Lines) do
  begin
    L := (From + I) mod Length(Ml.Page.Lines);
    if Pos(LowerU(Look), LowerU(Ml.Page.Lines[L].Text)) > 0 then
    begin
      Match := L;
      if (L < PTop) or (L >= PTop + BodyRows) then begin PTop := L - BodyRows div 3; Scroll(0) end;
      Exit;
    end;
  end;
  Say('"' + Look + '" - ' + FromDos(Tr('not found', 'не найдено')));
end;

{ ---- questions ---- }

function AskLine(const ATitle, ALabel: ShortString; var S: AnsiString; Hist: Word): Boolean;
var
  T: ShortString;
  Lossy: Boolean;
begin
  T := ToDosEx(S, Lossy);
  if Lossy then T := '';
  U8Off;
  Result := Ask_(' ' + ATitle + ' ', ALabel, T, 240, Hist) = cmOK;
  U8On;
  if Result then S := FromDos(T);
end;

function Confirm(const Text: ShortString; Buttons: Word): Word;
begin
  U8Off;
  Result := MessageBox(^C + Plain(Text), nil, mfConfirmation + Buttons);
  U8On;
end;

type
  { A line that shows its text, or only how long it is }
  PAccDlg = ^TAccDlg;
  TAccDlg = object(TDialog)
    In_: array[0..5] of PInputLine;
    Hint: PStaticText;
    Shown, Guess0, Guess1: ShortString;
    procedure GetEvent(var Event: TEvent); virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Tell(const S: ShortString);
    procedure Help_;
  end;

procedure TAccDlg.Tell(const S: ShortString);
begin
  if S = Shown then Exit;
  Shown := S;
  DisposeStr(Hint^.Text);
  Hint^.Text := NewStr(S + ' ');
  Hint^.DrawView;
end;

procedure TAccDlg.Help_;
var
  A, B, H: AnsiString;
  I, N: Integer;
  S: ShortString;

  { fills a field that is empty, or still has what was filled in before }
  procedure Fill(L: PInputLine; var Old: ShortString; const V: AnsiString);
  begin
    if (L^.Data^ <> '') and (L^.Data^ <> Old) then Exit;
    S := ToDos(V);
    if L^.Data^ = S then begin Old := S; Exit end;
    Old := S;
    L^.SetData(S);
  end;

begin
  N := -1;
  for I := 0 to 5 do if Current = PView(In_[I]) then N := I;
  U8On;
  GuessServers(Trim(FromDos(In_[1]^.Data^)), A, B, H);
  if (N <> 1) and (N <> 3) and (N <> 4) then
  begin
    Fill(In_[3], Guess0, A);
    { a folder with mail does not suggest a server to send with }
    if (Pos('/', In_[3]^.Data^) = 0) and (Pos('\', In_[3]^.Data^) = 0) then Fill(In_[4], Guess1, B);
  end;
  S := ToDos(H);
  U8Off;
  if S = '' then
    case N of
      2: if SecretHere then S := Tr('It is kept in the password store of this computer, not in a file.',
                                    'Пароль хранится в хранилище паролей системы, а не в файле.')
         else S := Tr('dn finds no password store on this computer, so it asks again each time it starts.',
                      'Хранилища паролей нет, поэтому dn будет спрашивать пароль при каждом запуске.');
      3, 4: S := Tr('Connections are always encrypted. A folder with mail can be typed as the incoming server.',
                    'Связь всегда шифруется. Вместо сервера можно указать папку с почтой.');
      5: S := Tr('Only if it is not the address.', 'Только если это не адрес.');
    else S := Tr('Tab goes to the next field.', 'Tab - к следующему полю.');
    end;
  Tell(S);
end;

procedure TAccDlg.GetEvent(var Event: TEvent);
begin
  { a password is taken as it is typed, and is not limited to what the screen can show }
  inherited GetEvent(Event);
end;

procedure TAccDlg.HandleEvent(var Event: TEvent);
begin
  { a password is not for the clipboard }
  if (Event.What = evKeyDown) and (Current = PView(In_[2])) and
     ((Event.KeyCode = kbCtrlIns) or (Event.KeyCode = kbShiftDel) or (Event.KeyCode = kbCtrlC) or (Event.KeyCode = kbCtrlX)) then
    ClearEvent(Event);
  { up and down as in a form of the GUI }
  if Event.What = evKeyDown then
    if Event.KeyCode = kbDown then Event.KeyCode := kbTab
    else if Event.KeyCode = kbUp then Event.KeyCode := kbShiftTab;
  inherited HandleEvent(Event);
  if (Event.What = evCommand) and (Event.Command = tcStrip) then begin EndModal(tcStrip); ClearEvent(Event) end;
  Help_;
end;

procedure TMailView.Account(I: Integer);
const
  En: array[0..5] of ShortString = ('Your ~n~ame', '~A~ddress', '~P~assword', '~I~ncoming', '~O~utgoing', '~U~ser name');
  Ru: array[0..5] of ShortString = ('~И~мя', '~А~дрес', '~П~ароль', 'П~р~иём', 'О~т~правка', '~Л~огин');
var
  W: PAccDlg;
  R: TRect;
  K, X, Lines, At0: Integer;
  A: TMailAccount;
  Pw, Why, Was: AnsiString;
  S: ShortString;
  C: Word;

  procedure Button_(const Text: ShortString; Cmd, Look_: Word);
  begin
    R.Assign(X, W^.Size.Y - 3, X + CStrLen(Text) + 5, W^.Size.Y - 1);
    W^.Insert(New(PButton, Init(R, Text, Cmd, Look_)));
    X := R.B.X + 1;
  end;

  function Field(N: Integer): AnsiString;
  begin
    Result := Trim(FromDos(W^.In_[N]^.Data^));
  end;

begin
  if I >= 0 then A := Ml.Accounts[I] else A := Default(TMailAccount);
  if I >= 0 then S := Tr(' Settings of ', ' Настройки: ') + ToDos(A.Id) + ' ' else S := Tr(' Add a mail account ', ' Новая почта ');
  U8Off;
  Lines := 2;
  if Desktop^.Size.Y > 22 then Lines := 3;
  R.Assign(0, 0, 66, 11 + Lines);
  if R.B.X > Desktop^.Size.X - 2 then R.B.X := Desktop^.Size.X - 2;
  W := New(PAccDlg, Init(R, Copy(S, 1, R.B.X - 10)));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := hcMailList;
  W^.Shown := ''; W^.Guess0 := ''; W^.Guess1 := '';
  for K := 0 to 5 do
  begin
    R.Assign(16, 2 + K, W^.Size.X - 3, 3 + K);
    W^.In_[K] := New(PInputLine, Init(R, 200));
    if K = 2 then W^.In_[K]^.Options := W^.In_[K]^.Options or ofSecurity;
    W^.Insert(W^.In_[K]);
    R.Assign(2, 2 + K, 15, 3 + K);
    W^.Insert(New(PLabel, Init(R, Tr(En[K], Ru[K]), W^.In_[K])));
  end;
  R.Assign(3, 8, W^.Size.X - 2, 8 + Lines);
  W^.Hint := New(PStaticText, Init(R, ' '));
  W^.Insert(W^.Hint);
  X := 2;
  if I < 0 then Button_(Tr('A~d~d', '~Д~обавить'), cmOK, bfDefault) else Button_(Tr('~S~ave', 'Со~х~ранить'), cmOK, bfDefault);
  if I >= 0 then Button_(Tr('~R~emove', '~У~далить'), tcStrip, bfNormal);
  Button_(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  U8On;
  for K := 0 to 5 do
  begin
    case K of
      0: S := ToDos(A.Name);
      1: S := ToDos(A.Email);
      3: S := ToDos(A.Incoming);
      4: S := ToDos(A.Outgoing);
      5: S := ToDos(A.User);
    else S := '';
    end;
    W^.In_[K]^.SetData(S);
  end;
  Was := A.Id; At0 := 0; Pw := '';
  repeat
    U8Off;
    W^.In_[At0]^.Select;
    W^.Help_;
    C := Desktop^.ExecView(W);
    U8On;
    Why := '';
    if C = tcStrip then
      if Confirm(Tr('Remove this account from dn? Your mail stays on the server. Only the settings and the password go.',
                    'Убрать эту почту из dn? Письма останутся на сервере.'), mfYesButton + mfNoButton) = cmYes then
      begin
        Ml.Forget(I);
        Mode := mdList; Ml.HasMsg := False;
        if Ml.Accounts <> nil then OpenAcc(0) else begin Start := True; Problem := '' end;
        Break;
      end
      else begin Why := ' '; Continue end;
    if C <> cmOK then Break;
    A.Own := True;
    A.Name := OneLine(Field(0)); A.Email := Field(1);
    A.Incoming := Field(3); A.Outgoing := Field(4); A.User := Field(5);
    Pw := FromDos(W^.In_[2]^.Data^);
    Why := AccountProblem(A);
    if Pos('address', Why) > 0 then At0 := 1 else if Pos('outgoing', Why) > 0 then At0 := 4
    else if Pos('user', Why) > 0 then At0 := 5 else At0 := 3;
    if Why = '' then
      for K := 0 to High(Ml.Accounts) do
        if (K <> I) and (LowerCase(Ml.Accounts[K].Id) = LowerCase(A.Email)) then
        begin Why := FromDos(Tr('This account is there already.', 'Такая почта уже есть.')); At0 := 1 end;
    if (Why = '') and (Pw = '') and (I < 0) and
       ((A.Outgoing <> '') or ((Pos('/', A.Incoming) = 0) and (Pos('\', A.Incoming) = 0))) then
    begin Why := FromDos(Tr('Type the password.', 'Введите пароль.')); At0 := 2 end;
    if Why <> '' then
    begin
      S := ToDos(Why);
      U8Off; Fail_(S); U8On;
      Continue;
    end;
    { another address is another account, with another password }
    if (I >= 0) and (Was <> A.Email) then begin Ml.Forget(I); I := -1 end;
    A.Id := A.Email;
    if I < 0 then
    begin
      SetLength(Ml.Accounts, Length(Ml.Accounts) + 1);
      I := High(Ml.Accounts);
    end;
    Ml.Accounts[I] := A;
    Ml.Save;
    OpenAcc(I);
    if Pw <> '' then Ml.GivePassword(Pw, True);
  until Why = '';
  Pw := '';
  FillChar(W^.In_[2]^.Data^[1], W^.In_[2]^.MaxLen, 0);
  U8Off;
  Dispose(W, Done);
  U8On;
end;

{ True when something was typed }
function PasswordBox(const ATitle, ALabel, AButton: ShortString; Ctx: Word; out Pw: AnsiString): Boolean;
var
  W: PDialog;
  R: TRect;
  L: PInputLine;
begin
  R.Assign(0, 0, 56, 8);
  W := New(PDialog, Init(R, ATitle));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := Ctx;
  R.Assign(3, 3, 53, 4);
  L := New(PInputLine, Init(R, 200));
  L^.Options := L^.Options or ofSecurity;
  W^.Insert(L);
  R.Assign(2, 2, 53, 3);
  W^.Insert(New(PLabel, Init(R, Copy(ALabel, 1, 50), L)));
  R.Assign(3, 5, 18, 7);
  W^.Insert(New(PButton, Init(R, AButton, cmOK, bfDefault)));
  R.Assign(19, 5, 32, 7);
  W^.Insert(New(PButton, Init(R, Tr('Cancel', 'Отмена'), cmCancel, bfNormal)));
  L^.Select;
  Result := (Desktop^.ExecView(W) = cmOK) and (L^.Data^ <> '');
  Pw := '';
  if Result then begin U8On; Pw := FromDos(L^.Data^); U8Off end;
  FillChar(L^.Data^[1], L^.MaxLen, 0);
  Dispose(W, Done);
end;

{ Mailboxes and accounts, chosen where drives are }
procedure TMailView.Boxes(Moving: Boolean);
type
  TWhat = (wBox, wAccount, wEdit, wNew);
var
  What: array of record K: TWhat; N: Integer end;
  Rows: TShorts;
  W: PToolDlg;
  I, Now_: Integer;
  S, T, Hint: ShortString;
  C: Word;
  L: TStrings_;

  procedure Add(AK: TWhat; AN: Integer; const Text: ShortString);
  begin
    SetLength(What, Length(What) + 1);
    What[High(What)].K := AK; What[High(What)].N := AN;
    SetLength(Rows, Length(Rows) + 1);
    Rows[High(Rows)] := Text;
  end;

begin
  What := nil; Rows := nil; Now_ := 0;
  for I := 0 to High(Ml.Boxes) do
  begin
    if I = Ml.Box then
      if Moving then Continue else Now_ := Length(Rows);
    S := Cut(BoxName(I), 30);
    T := '';
    if Ml.Boxes[I].Unread > 0 then T := Num(Ml.Boxes[I].Unread) + Tr(' unread', ' новых')
    else if Ml.Boxes[I].Total > 0 then T := Num(Ml.Boxes[I].Total);
    while StrCells(S) + Length(T) < 42 do S := S + ' ';
    Add(wBox, I, S + T);
  end;
  if not Moving then
  begin
    for I := 0 to High(Ml.Accounts) do
      if I <> Ml.Acc then Add(wAccount, I, Tr('Mail of ', 'Почта ') + Cut(Ml.Accounts[I].Id, 34));
    if (Ml.Acc >= 0) and Ml.Accounts[Ml.Acc].Own then
      Add(wEdit, Ml.Acc, Tr('Settings of ', 'Настройки ') + Cut(Ml.Accounts[Ml.Acc].Id, 30));
    Add(wNew, 0, Tr('Add an account...', 'Добавить почту...'));
  end;
  if Rows = nil then begin Say(FromDos(Tr('There is no other mailbox', 'Других папок нет')), True); Exit end;
  L := Picked;
  if Moving then S := Tr(' Move ', ' Переместить ') + Many(Length(L), 'message to ', 'messages to ', 'писем в ') else S := Tr(' Mailboxes ', ' Папки ');
  if Moving then Hint := Tr('Enter moves there', 'Enter - переместить') else Hint := Tr('Enter opens it', 'Enter - открыть');
  U8Off;
  I := Length(Rows) + 7;
  if I < 12 then I := 12;
  W := New(PToolDlg, Init(S, 50, I, '', Hint));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := hcMailList;
  if Moving then W^.Button(Tr('~M~ove', '~П~ереместить'), tcGoto, bfDefault)
  else W^.Button(Tr('~O~pen', '~О~ткрыть'), tcGoto, bfDefault);
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.List^.Fill(Rows, Now_);
  W^.List^.Select;
  C := Desktop^.ExecView(W);
  I := W^.List^.Focused;
  W^.List^.Rows := nil;
  Dispose(W, Done);
  U8On;
  if (C <> tcGoto) or (I < 0) or (I > High(What)) then Exit;
  case What[I].K of
    wBox:
      if Moving then begin Ml.Move(L, What[I].N); Gone_(L) end
      else begin
        Mode := mdList;
        Ml.HasMsg := Ml.HasMsg and (What[I].N = Ml.Box);
        Ml.OpenBox(What[I].N);
        Top := 0;
        Go(0);
      end;
    wAccount: OpenAcc(What[I].N);
    wEdit: Account(What[I].N);
    wNew: Account(-1);
  end;
end;

{ ---- keys ---- }

procedure TMailView.Key(K: Word; M: Byte);
var
  L: TStrings_;
  I: Integer;
  On_: Boolean;
  S: AnsiString;

  function None: Boolean;
  begin
    L := Picked;
    Result := L = nil;
    if Result then Say(FromDos(Tr('Choose a message first', 'Сначала выберите письмо')), True);
  end;

begin
  if Mode = mdWrite then begin WriteKey(K, M); Exit end;
  Say('');
  { also while there is no connection }
  if (K = kkF1) and (M = kmAlt) or ((K = kkBack) and (M = 0) and (Mode = mdList)) then begin Boxes(False); Exit end;
  if (K = Ord('R')) and (M = kmCtrl) then
  begin
    Problem := '';
    if Ml.Acc < 0 then Start := True else Ml.Refresh;
    Exit;
  end;
  if (K = kkEsc) or (K = kkF10) or (K = kkF11) then
  begin
    if (Mode = mdRead) and (K <> kkF11) then Mode := mdList
    else if (Ml.Query <> '') and (K = kkEsc) then begin Ml.Find(''); Go(0) end
    else begin
      U8Off;
      PMailDlg(Owner)^.EndModal(cmCancel);
      U8On;
    end;
    Exit;
  end;
  if Ml.Boxes = nil then Exit;
  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('N'): begin Write_(dkNew); Exit end;
      Ord('D'), Ord('U'):
        begin
          if None then Exit;
          I := Ml.Row(L[0]);
          if I < 0 then Exit;
          if K = Ord('D') then begin On_ := not Ml.Rows[I].Flagged; Ml.SetFlag(L, 'flagged', On_) end
          else begin On_ := not Ml.Rows[I].Seen; Ml.SetFlag(L, 'seen', On_) end;
          Exit;
        end;
      Ord('A'):
        begin
          { a terminal does not tell Ctrl-Shift-A from Ctrl-A: the second time clears }
          On_ := False;
          for I := 0 to High(Ml.Rows) do if not Ml.Rows[I].Marked then On_ := True;
          for I := 0 to High(Ml.Rows) do Ml.Rows[I].Marked := On_;
          Exit;
        end;
    end;
  case K of
    kkF2, kkF4:
      begin
        if K = kkF2 then Kind := dkForward
        else if M = kmShift then Kind := dkReplyAll
        else if Ml.Boxes[Ml.Box].Role = brDrafts then Kind := dkDraft
        else Kind := dkReply;
        if (Mode = mdRead) and Ml.HasMsg then Write_(Kind)
        else if not None then begin Soon := Ml.Rows[Cur].Id; Ml.Read(Soon) end;
        Exit;
      end;
    kkF5:
      begin
        if not None then for I := 0 to High(L) do Ml.SaveFiles(L[I], '', Dir);
        Exit;
      end;
    kkF6: begin if not None then Boxes(True); Exit end;
    kkF7:
      begin
        if Mode = mdList then
        begin
          S := Ml.Query;
          if AskLine(Tr('Find words, from:anna, is:unread, date:3d', 'Поиск: слова, from:anna, is:unread'),
                     Tr('~F~ind', '~Н~айти'), S, hsMailFind) then begin Ml.Find(S); Go(0) end;
        end
        else if (M = kmShift) and (Look <> '') then FindText
        else begin
          S := Look;
          if AskLine(Tr('Find in this message', 'Поиск в письме'), Tr('~F~ind', '~Н~айти'), S, hsMailText) then
          begin Look := S; Match := PTop - 1; FindText end;
        end;
        Exit;
      end;
    kkF8, kkDel:
      begin
        if None then Exit;
        if Ml.Boxes[Ml.Box].Role = brTrash then
          if Confirm(Tr('Delete permanently: ', 'Удалить навсегда: ') + Many(Length(L), 'message', 'messages', 'писем') + '?',
                     mfYesButton + mfNoButton) <> cmYes then Exit;
        Erase;
        Exit;
      end;
  end;
  if Mode = mdList then
    case K of
      kkUp: Go(Cur - 1);
      kkDown: Go(Cur + 1);
      kkPgUp: Go(Cur - BodyRows + 1);
      kkPgDn: Go(Cur + BodyRows - 1);
      kkHome: Go(0);
      kkEnd: Go(High(Ml.Rows));
      kkSpace, kkIns:
        if Cur <= High(Ml.Rows) then
        begin
          Ml.Rows[Cur].Marked := not Ml.Rows[Cur].Marked;
          Go(Cur + 1);
        end;
      kkStar: for I := 0 to High(Ml.Rows) do Ml.Rows[I].Marked := not Ml.Rows[I].Marked;
      kkEnter, kkRight, kkF3, kkTab:
        if Cur <= High(Ml.Rows) then
          if Ml.HasMsg and (Ml.Msg.Id = Ml.Rows[Cur].Id) and (Ml.Msg.Box = Ml.Boxes[Ml.Box].Id) then Mode := mdRead
          else if K <> kkTab then begin Go(Cur); Soon := ''; Ml.Read(Ml.Rows[Cur].Id) end;
    end
  else
    case K of
      kkUp: if M = kmCtrl then begin Go(Cur - 1); Ml.Read(Id) end else Scroll(-1);
      kkDown: if M = kmCtrl then begin Go(Cur + 1); Ml.Read(Id) end else Scroll(1);
      kkPgUp: Scroll(1 - BodyRows);
      kkPgDn, kkSpace: Scroll(BodyRows - 1);
      kkHome: PTop := 0;
      kkEnd: Scroll(MaxInt div 2);
      kkTab: if M = kmShift then NextLink(-1) else NextLink(1);
      kkEnter: Follow(Sel);
      kkLeft, kkBack, kkF3: Mode := mdList;
    end;
end;

{ ---- writing ---- }

function TMailView.FileCount: Integer;
begin
  Result := Length(D.Old) + Length(D.Files);
end;

function TMailView.FileName_(I: Integer): AnsiString;
begin
  if I <= High(D.Old) then Result := D.Old[I].Name else Result := D.Files[I - Length(D.Old)];
end;

function TMailView.ClipGet: AnsiString;
begin
  { the clipboard of the terminal interface holds what its editor holds }
  Result := '';
  U8Off;
  SetString(Result, PAnsiChar(PlatClipboardGet), Length(PlatClipboardGet));
  U8On;
  if not ValidUtf8(Result) then Result := FromDos(Result);
end;

procedure TMailView.ClipPut(const S: AnsiString);
begin
  PlatClipboardSet(S);
end;

procedure TMailView.Write_(AKind: TDraftKind);
begin
  if not Ml.CanSend then
  begin
    Say(FromDos(Tr('This account has no outgoing server yet. Alt-F1 leads to its settings', 'Нет сервера для отправки. Настройки: Alt-F1')), True);
    Exit;
  end;
  D := Ml.Draft(AKind);
  ShowLetter;
end;

procedure TMailView.ShowLetter;
var
  I: Integer;
begin
  InputSet(F[0], D.To_); InputSet(F[1], D.Cc); InputSet(F[2], D.Bcc); InputSet(F[3], D.Subject);
  for I := 0 to 3 do F[I].Anchor := F[I].Caret;
  FreeAndNil(Doc);
  Doc := TDoc.Create;
  Doc.Raw := D.Body;
  Doc.Decode(enUtf8);
  VTop := 0; VLeft := 0; FileNo := 0;
  At_ := 0;
  if D.Kind in [dkReply, dkReplyAll, dkDraft] then At_ := atText;
  Sending := False; Touched := False; Anyway := False; Soon := '';
  Say('');
  Mode := mdWrite;
end;

{ What was typed goes into D }
procedure TMailView.TakeLetter;
var
  I: Integer;
begin
  D.To_ := Trim(F[0].Text); D.Cc := Trim(F[1].Text); D.Bcc := Trim(F[2].Text); D.Subject := Trim(F[3].Text);
  D.Body := '';
  for I := 0 to Doc.Count - 1 do D.Body := D.Body + TrimRight(Doc.Lines[I]) + #10;
end;

{ The letter that was being written when dn ended }
procedure TMailView.OpenLost;
var
  S: RawByteString;
  X: AnsiString;
begin
  if LostText(Lost, S) then
  begin
    Write_(dkNew);
    if Mode = mdWrite then
    begin
      D := TextDraft(S, X);
      if X <> Ml.Accounts[Ml.Acc].Id then begin D.Kind := dkNew; D.Old := nil end;
      ShowLetter;
      Touched := True;
      Doc.Touch;
      Doc.GuardAs('letter', S);
      if Doc.Guarded then ForgetLost(Lost, False);
    end;
  end;
  Lost := Default(TLost);
end;

procedure TMailView.EndWrite;
begin
  Doc.Unguard;
  FreeAndNil(Doc);
  D := Default(TDraft);
  Mode := mdList;
end;

procedure TMailView.Send(Keep: Boolean);
var
  Why: AnsiString;
begin
  if Sending then Exit;
  TakeLetter;
  if not Keep then
  begin
    Why := Ml.DraftProblem(D);
    if Why <> '' then begin Say(Why, True); if Pos('is not a file', Why) = 0 then At_ := 0; Exit end;
    if (D.Subject = '') and not Anyway then
    begin
      Anyway := True; At_ := 3;
      Say(FromDos(Tr('It has no subject. F9 sends it anyway', 'Нет темы. F9 - всё равно отправить')), True);
      Exit;
    end;
  end;
  Say('');
  Sending := True;
  Ml.Send(D, Keep);
  if Ml.SendBad <> '' then begin Sending := False; Say(Ml.SendBad, True); Ml.SendBad := '' end;
end;

type
  { The files of a folder. Folders are walked through in the same window }
  PFileDlg = ^TFileDlg;
  TFileDlg = object(TToolDlg)
    Dir_: AnsiString;                    { '' = the drives of Windows }
    What: array of record Path: AnsiString; IsDir: Boolean end;
    Where_: PStaticText;
    Typed_: ShortString;
    procedure Show_(const ADir, From: AnsiString);
    procedure Up;
    function  Into: Boolean;
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

{ Call inside U8On. From: the row where the cursor goes }
procedure TFileDlg.Show_(const ADir, From: AnsiString);
var
  L: TEntries;
  Order: array of Integer;
  Rows: TShorts;
  P: TPlaces;
  I, K, T, At, W: Integer;
  S, Z: ShortString;

  procedure Add(const APath: AnsiString; ADir_: Boolean; const Text: ShortString);
  begin
    SetLength(What, Length(What) + 1);
    What[High(What)].Path := APath; What[High(What)].IsDir := ADir_;
    SetLength(Rows, Length(Rows) + 1);
    Rows[High(Rows)] := Text;
    if (From <> '') and SameName(APath, From) then At := High(Rows);
  end;

  function Before(A, B: Integer): Boolean;
  begin
    if L[A].IsDir <> L[B].IsDir then Exit(L[A].IsDir);
    Result := NatCompare(L[A].Name, L[B].Name) < 0;
  end;

  { by halves: a folder may hold thousands of files }
  procedure Sort_(Lo, Hi: Integer);
  var
    A, B, M: Integer;
  begin
    if Lo >= Hi then Exit;
    A := Lo; B := Hi; M := Order[(Lo + Hi) div 2];
    repeat
      while Before(Order[A], M) do Inc(A);
      while Before(M, Order[B]) do Dec(B);
      if A <= B then begin T := Order[A]; Order[A] := Order[B]; Order[B] := T; Inc(A); Dec(B) end;
    until A > B;
    Sort_(Lo, B); Sort_(A, Hi);
  end;

begin
  L := nil; Order := nil; Rows := nil; At := 0;
  if (ADir <> '') and not ListDir(ADir, L) then
  begin
    S := ToDos(LastErr);
    U8Off; Fail_(S); U8On;
    Exit;
  end;
  Dir_ := ADir; What := nil; Typed_ := '';
  W := List^.Size.X - 3;
  if ADir = '' then
  begin
    P := Places;
    for I := 0 to High(P) do if P[I].Kind = pkDrive then Add(P[I].Path, True, ToDos(P[I].Path));
  end
  else begin
    if (ParentOf(ADir) <> '') {$IFDEF MSWINDOWS} or True {$ENDIF} then Add('', True, '..');
    SetLength(Order, Length(L));
    for I := 0 to High(L) do Order[I] := I;
    Sort_(0, High(L));
    for K := 0 to High(L) do
      with L[Order[K]] do
      begin
        if Hidden or (Name = '..') then Continue;
        S := Cut(Name, W - 11);
        if IsDir then Z := {$IFDEF MSWINDOWS}'\'{$ELSE}'/'{$ENDIF} else Z := ToDos(HumanSize(Size));
        if IsDir then S := S + Z
        else while StrCells(S) + Length(Z) < W do S := S + ' ';
        if not IsDir then S := S + Z;
        Add(JoinPath(ADir, Name), IsDir, S);
      end;
  end;
  { the first file, not the way up }
  if (From = '') and (Length(Rows) > 1) and (Rows[0] = '..') then At := 1;
  if ADir = '' then S := Tr('Drives', 'Диски') else S := ToDos(ADir);
  { the end of a long path says more than its beginning }
  if StrCells(S) > Where_^.Size.X - 1 then S := '...' + Copy(S, AtCell(S, StrCells(S) - Where_^.Size.X + 4) + 1, 255);
  DisposeStr(Where_^.Text);
  Where_^.Text := NewStr(S + ' ');
  List^.Fill(Rows, At);
  Where_^.DrawView;
end;

procedure TFileDlg.Up;
begin
  if Dir_ = '' then Exit;
  U8On;
  if (ParentOf(Dir_) <> '') {$IFDEF MSWINDOWS} or True {$ENDIF} then Show_(ParentOf(Dir_), Dir_);
  U8Off;
end;

{ True when the row was a folder, which is shown now }
function TFileDlg.Into: Boolean;
var
  I: Integer;
begin
  I := List^.Focused;
  Result := (I < 0) or (I > High(What)) or What[I].IsDir;
  if not Result or (I < 0) or (I > High(What)) then Exit;
  if What[I].Path = '' then begin Up; Exit end;
  U8On; Show_(What[I].Path, ''); U8Off;
end;

procedure TFileDlg.HandleEvent(var Event: TEvent);
var
  I, K: Integer;
  S: ShortString;
begin
  if (Event.What = evCommand) and (Event.Command = tcGoto) or
     (Event.What = evBroadcast) and (Event.Command = cmListItemSelected) and (Event.InfoPtr = List) then
    if Into then begin ClearEvent(Event); Exit end;
  if (Event.What = evKeyDown) and (Current = PView(List)) then
  begin
    if (Event.KeyCode = kbBack) or (Event.KeyCode = kbLeft) then begin Up; ClearEvent(Event); Exit end;
    if (Event.CharCode > ' ') or (Event.CharCode = ' ') and (Typed_ <> '') then
    begin
      { goes to the name that begins like what is typed }
      for K := 0 to 1 do
      begin
        if K = 0 then S := UpStrg(Typed_ + Event.CharCode) else S := UpStrg(Event.CharCode);
        for I := 0 to High(What) do
          if UpStrg(Copy(List^.GetText(I, 255), 1, Length(S))) = S then
          begin
            Typed_ := S;
            List^.FocusItem(I); List^.DrawView;
            ClearEvent(Event);
            Exit;
          end;
      end;
      ClearEvent(Event);
      Exit;
    end;
    Typed_ := '';
  end;
  inherited HandleEvent(Event);
end;

{ '' when none was chosen }
function PickFile(const ATitle, AButton: ShortString; var Dir: AnsiString; Ctx: Word): AnsiString;
var
  W: PFileDlg;
  R: TRect;
  H: Integer;
begin
  Result := '';
  U8Off;
  H := Desktop^.Size.Y - 4;
  if H > 24 then H := 24;
  W := New(PFileDlg, Init(ATitle, 62, H, '',
    Tr('Backspace goes up. A letter goes to the name', 'Backspace - вверх. Буква - к имени')));
  { the folder stands above its files }
  R.Assign(3, 1, W^.Size.X - 2, 2);
  W^.Where_ := New(PStaticText, Init(R, ' '));
  W^.Insert(W^.Where_);
  W^.Enter_ := tcGoto;
  W^.HelpCtx := Ctx;
  W^.Button(AButton, tcGoto, bfDefault);
  W^.Button(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  U8On; W^.Dir_ := ''; W^.Typed_ := ''; W^.Show_(Dir, ''); U8Off;
  W^.List^.Select;
  if (Desktop^.ExecView(W) = tcGoto) and (W^.List^.Focused <= High(W^.What)) then
  begin
    Result := W^.What[W^.List^.Focused].Path;
    Dir := W^.Dir_;
  end;
  W^.List^.Rows := nil; W^.What := nil; W^.Dir_ := '';
  Dispose(W, Done);
  U8On;
end;

procedure TMailView.WriteKey(K: Word; M: Byte);
var
  X: AnsiString;

  procedure Next_(Way: Integer);
  begin
    { the fields, files if there are any, then the text }
    if Way > 0 then
      case At_ of
        3: if FileCount > 0 then At_ := atFiles else At_ := atText;
        atFiles: At_ := atText;
        atText: At_ := 0;
      else Inc(At_);
      end
    else
      case At_ of
        0: At_ := atText;
        atText: if FileCount > 0 then At_ := atFiles else At_ := 3;
        atFiles: At_ := 3;
      else Dec(At_);
      end;
  end;

begin
  if Sending then Exit;
  Say('');
  if (K = Ord('S')) and (M = kmCtrl) then begin K := kkF2; M := 0 end;
  if (K = kkEnter) and (M = kmCtrl) then K := kkF9;
  if K <> kkF9 then Anyway := False;
  case K of
    kkEsc, kkF10:
      begin
        if not Touched and not Doc.Modified then begin EndWrite; Exit end;
        case Confirm(Tr('Keep this message as a draft?', 'Сохранить письмо в черновиках?'), mfYesButton + mfNoButton + mfCancelButton) of
          cmYes: Send(True);
          cmNo: EndWrite;
        end;
        Exit;
      end;
    kkF9: begin Send(False); Exit end;
    kkF2: begin Send(True); Exit end;
    kkF5:
      begin
        { the next one is often beside it }
        if (PickDir = '') or not DirExists_(PickDir) then PickDir := Dir;
        X := PickFile(Tr(' Attach a file ', ' Приложить файл '), Tr('~A~ttach', '~П~риложить'), PickDir, hcMailWrite);
        if X = '' then Exit;
        Add_(D.Files, X);
        Touched := True;
        Doc.Touch;
        Exit;
      end;
    kkTab:
      begin
        if M = kmShift then Next_(-1) else if At_ <> atText then Next_(1) else Doc.Insert_('    ', True);
        Exit;
      end;
  end;
  if At_ = atText then
  begin
    if (K = kkUp) and (M = 0) and (Doc.CY = 0) then Next_(-1)
    else Doc.Key(K, M, BodyRows - 1, @ClipGet, @ClipPut);
    Exit;
  end;
  case K of
    kkUp: if At_ > 0 then Next_(-1);
    kkDown, kkEnter: Next_(1);
  else
    if At_ = atFiles then
    begin
      case K of
        kkLeft: if FileNo > 0 then Dec(FileNo);
        kkRight: if FileNo < FileCount - 1 then Inc(FileNo);
        kkDel, kkBack, kkF8:
          begin
            if FileNo <= High(D.Old) then begin Delete(D.Old, FileNo, 1); D.OldAll := False end
            else Delete(D.Files, FileNo - Length(D.Old), 1);
            Touched := True;
            Doc.Touch;
            if FileNo >= FileCount then FileNo := FileCount - 1;
            if FileCount = 0 then begin FileNo := 0; At_ := atText end;
          end;
      end;
      Exit;
    end;
    X := F[At_].Text;
    InputKey(F[At_], K, M, @ClipGet, @ClipPut);
    if X <> F[At_].Text then begin Touched := True; Doc.Touch end;
  end;
end;

procedure TMailView.Typed(const S: AnsiString);
begin
  if Mode <> mdWrite then
  begin
    if S = '*' then Key(kkStar, 0);
    Exit;
  end;
  if Sending then Exit;
  { what is typed at the files belongs to the text }
  if At_ = atFiles then At_ := atText;
  Say('');
  if At_ = atText then begin Doc.Insert_(S, True); Doc.WrapTyped(WriteCols) end
  else begin InputInsert(F[At_], S); Touched := True; Doc.Touch end;
end;

{ ---- events ---- }

procedure TMailView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  P: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  I, N, Y: Integer;
  LW, LH, MX, MY, MW, MH: Integer;
begin
  inherited HandleEvent(Event);
  if Ml = nil then Exit;
  case Event.What of
    evBroadcast:
      if (Event.Command = cmScrollBarChanged) and (Event.InfoPtr = Bar) and not BarBusy then
      begin
        case Mode of
          mdList:
            begin
              Top := Bar^.Value;
              U8On;
              if Cur < Top then Go(Top) else if Cur >= Top + BodyRows then Go(Top + BodyRows - 1);
              U8Off;
            end;
          mdRead: PTop := Bar^.Value;
          mdWrite:
            begin
              VTop := Bar^.Value;
              if Doc.CY < VTop then Doc.Move_(0, VTop, False)
              else if Doc.CY >= VTop + BodyRows then Doc.Move_(0, VTop + BodyRows - 1, False);
            end;
        end;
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
          13: Key(Ord('N'), kmCtrl);
          14: Key(kkF1, kmAlt);
          15: Key(Ord('D'), kmCtrl);
          16: Key(Ord('U'), kmCtrl);
          17: Key(Ord('R'), kmCtrl);
          18: Key(Ord('A'), kmCtrl);
          19: Key(kkEsc, 0);
          20: Key(kkEnter, 0);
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
        if (Mode = mdWrite) and (Ch <> '') then Typed(Ch)
        else if K <> 0 then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, P);
        ClearEvent(Event);
        U8On;
        Share(LW, LH, MX, MY, MW, MH);
        if (MX > 0) or (MY > 0) then
          if (P.X >= MX) and (P.Y >= MY) and (P.Y < Size.Y - 1) then
          begin
            if not Shown then begin U8Off; Exit end;
            Mode := mdRead;
            Dec(P.X, MX); Dec(P.Y, MY);
          end
          else if (P.X < LW) and (P.Y < LH) then Mode := mdList
          else begin U8Off; Exit end;
        Y := P.Y - HeadRows;
        case Mode of
          mdList:
            if (Y >= 0) and (Y < BodyRows) and (Top + Y <= High(Ml.Rows)) then
            begin
              Go(Top + Y);
              Say('');
              if E.Buttons and mbRightButton <> 0 then Ml.Rows[Cur].Marked := not Ml.Rows[Cur].Marked
              else if E.Double then Key(kkEnter, 0);
            end;
          mdRead:
            if (Y >= 0) and (PTop + Y <= High(Ml.Page.Lines)) then
              with Ml.Page.Lines[PTop + Y] do
                for I := 0 to High(Spans) do
                  if (Spans[I].Link > 0) and (P.X - 1 >= Chars(Text, Spans[I].P - 1)) and
                     (P.X - 1 < Chars(Text, Spans[I].P + Spans[I].L - 1)) then
                  begin Sel := Spans[I].Link - 1; Follow(Sel); Break end;
          mdWrite:
            if P.Y < 4 then
            begin
              At_ := P.Y;
              F[At_].Caret := AtCol(F[At_].Text, P.X - 15); F[At_].Anchor := F[At_].Caret;
            end
            else if Y < 0 then begin At_ := atFiles end
            else if Y < BodyRows then
            begin
              At_ := atText;
              I := VTop + Y;
              if I >= Doc.Count then I := Doc.Count - 1;
              N := P.X - 1 + VLeft;
              if N < 0 then N := 0;
              Doc.Move_(AtCol(Doc.Lines[I], N), I, False);
            end;
        end;
        U8Off;
        DrawView;
      end;
  end;
end;

{ What came from the server since the last time }
procedure TMailView.Poll;
var
  I, W: Integer;
  LW, LH, MX, MY, MH: Integer;
  New_: Boolean;
  Pw: AnsiString;
  S: ShortString;
  Ask: TAsk;
  Ctx: Word;
  Front: Boolean;
begin
  if Ml = nil then Exit;
  { questions wait until this window is in front }
  Front := Owner^.State and sfActive <> 0;
  Ask := asNone;
  U8On;
  New_ := Ml.Tick;
  if New_ then
  begin
    if Ml.Error <> '' then
    begin
      if Ml.Boxes = nil then Problem := Ml.Error else Say(Ml.Error, True);
      Ml.Error := '';
    end;
    if Ml.Note <> '' then begin Say(Ml.Note); Ml.Note := '' end;
    { the cursor stays on its message, wherever that is now }
    I := Ml.Row(Id);
    if I >= 0 then Cur := I
    else if (Ml.Rows <> nil) and (Cur > High(Ml.Rows)) then Go(High(Ml.Rows));
    if Ml.Opened then
    begin
      Ml.Opened := False;
      if (Mode = mdList) and (Soon = '') then Mode := mdRead;
      PTop := 0; Sel := -1; Match := -1;
    end;
    if Sending and Ml.SentOk then begin Sending := False; EndWrite end
    else if Sending and (Ml.SendBad <> '') then begin Sending := False; Say(Ml.SendBad, True) end;
    Ml.SentOk := False; Ml.SendBad := '';
    if (Mode = mdRead) and not Ml.HasMsg then Mode := mdList;
  end;
  Share(LW, LH, MX, MY, W, MH);
  Dec(W, 2);
  if W > PageMost then W := PageMost;
  if Ml.HasMsg and (Ml.PageCols <> W) then begin Ml.Layout(W); New_ := True end;
  if (Soon <> '') and Ml.HasMsg and (Ml.Msg.Id = Soon) and (Mode = mdList) and
     ((Trim(Ml.Msg.Text) <> '') or (Ml.Page.Lines <> nil) or not Ml.Busy) then begin Write_(Kind); Soon := ''; New_ := True end;
  if (Files <> nil) and (Ml.Boxes <> nil) and (Mode = mdList) then
  begin
    Write_(dkNew);
    if Mode = mdWrite then begin D.Files := Files; Touched := True; Doc.Touch end;
    Files := nil;
    New_ := True;
  end;
  if (SendTo <> '') and (Ml.Boxes <> nil) and (Mode = mdList) then
  begin
    Write_(dkNew);
    if Mode = mdWrite then begin InputSet(F[0], SendTo); F[0].Anchor := F[0].Caret; At_ := 3 end;
    SendTo := '';
    New_ := True;
  end;
  if (Lost.Name <> '') and (Ml.Boxes <> nil) and (Mode = mdList) then begin OpenLost; New_ := True end;
  if (Mode = mdWrite) and (Doc.GuardIn = 0) then
  begin
    TakeLetter;
    Doc.GuardAs('letter', DraftText(D, Ml.Accounts[Ml.Acc].Id));
  end;
  if Start and Ml.Known and (Front or (Ml.Accounts <> nil)) then
  begin
    Start := False;
    if Ml.Accounts = nil then Ask := asAccount
    else begin
      I := High(Ml.Accounts);
      while (I > 0) and (Ml.Accounts[I].Id <> Want) do Dec(I);
      OpenAcc(I);
    end;
    New_ := True;
  end;
  if Ml.AskPassword and Front then Ask := asPassword;
  { new mail shows up by itself while somebody is looking }
  if (Mode <> mdWrite) and (NowMs - Auto > 60000) then
  begin
    Auto := NowMs;
    if (Ml.Boxes <> nil) and (Length(Ml.Rows) <= 100) and not Ml.Busy then Ml.Refresh;
  end;
  U8Off;
  Ctx := hcMailList;
  if Mode = mdRead then Ctx := hcMailRead else if Mode = mdWrite then Ctx := hcMailWrite;
  if Ctx <> HelpCtx then begin HelpCtx := Ctx; New_ := True end;
  if New_ then DrawView;
  case Ask of
    asPassword:
      begin
        U8On; S := Tr('Password for ', 'Пароль для ') + ToDos(Ml.Accounts[Ml.Acc].Id); U8Off;
        if Ml.Rejected then
        begin
          if PasswordBox(Tr(' The server did not accept this password ', ' Сервер не принял этот пароль '), S, Tr('~S~ign in', '~В~ойти'), hcMailList, Pw) then Ask := asNone;
        end
        else if PasswordBox(Tr(' Sign in ', ' Вход '), S, Tr('~S~ign in', '~В~ойти'), hcMailList, Pw) then Ask := asNone;
        U8On;
        if Ask = asNone then begin Problem := ''; Ml.GivePassword(Pw, True) end
        else begin
          Ml.GiveUp;
          if Sending then Sending := False;
          if Ml.Boxes = nil then Problem := FromDos(Tr('No password was given.', 'Пароль не введён.'));
        end;
        U8Off;
        DrawView;
      end;
    asAccount:
      begin
        U8On; Account(-1); I := Length(Ml.Accounts); U8Off;
        if I = 0 then PMailDlg(Owner)^.EndModal(cmCancel) else DrawView;
      end;
  end;
end;

{ ---- the commands ---- }

function MailWriting: Boolean;
begin
  Result := (Ml <> nil) and Ml.Writing;
end;

{ Waits for what is on its way, so that nothing is lost when the window closes }
procedure Finish_;
var
  Note: PView;
  Go_: Boolean;
begin
  U8On; Ml.Stop; U8Off;
  if not MailWriting then Exit;
  Note := WriteMsg(^M^C + Tr('Saving...', 'Запись...'));
  repeat
    UpdateWriteView(Note);
    Go_ := not EscPressed;
    U8On; Ml.Tick; U8Off;
    PlatSleepMs(5);
  until not Go_ or not MailWriting;
  Note^.Free;
end;

procedure TMailDlg.Begin_(const ADir: AnsiString; const Files: TStrings_);
begin
  U8On;
  View^.Dir := ADir;
  PickDir := '';
  View^.Files := Files;
  View^.Want := LastAcc;
  if Ml = nil then
  begin
    Ml := TMail.Create;
    Ml.Load;
    View^.Start := True;
  end
  else if Ml.Acc >= 0 then Ml.Refresh
  else begin Ml.Load; View^.Start := True end;
  View^.Auto := NowMs;
  U8Off;
end;

function TMailDlg.Doc: AnsiString;
begin
  Result := '';
  if (Ml <> nil) and (Ml.Accounts <> nil) then Result := 'mail';
end;

procedure TMailDlg.Again(const ADoc: AnsiString; APlace: LongInt);
var
  Here: Boolean;
begin
  U8On; Here := ToolPath(tlMail) <> ''; U8Off;
  if Here and (Ml = nil) then Begin_(HomeDir, nil) else Missing := True;
end;

{ A letter that is not sent comes first }
function TMailDlg.MayGo(Quit: Boolean): Boolean;
begin
  Result := True;
  if Ml = nil then Exit;
  with View^ do
    if (Mode = mdWrite) and (Touched or Doc.Modified) then
    begin
      U8On; Key(kkEsc, 0); U8Off;
      DrawView;
      Result := Mode <> mdWrite;
    end;
  if Result and Quit then Finish_;
end;

procedure TMailDlg.Bye;
var
  S: ShortString;
begin
  { the session stays open: coming back is instant }
  Finish_;
  U8On; S := ToPanel(View^.Dir); U8Off;
  RereadDirectory(S);
end;

procedure Run_(P: PFilePanelRoot; const Files: TStrings_; const Addr: AnsiString = '');
var
  W: PMailDlg;
  Dir: AnsiString;
begin
  U8On;
  Dir := HomeDir;
  if P <> nil then if (P^.Drive <> nil) and (P^.Drive^.DriveType = dtDisk) then Dir := FullPath(FromPanel(P^.DirectoryName), '');
  U8Off;
  W := PMailDlg(ToolOf(TypeOf(TMailDlg)));
  if W <> nil then
  begin
    W^.View^.Dir := Dir;
    if Files <> nil then W^.View^.Files := Files;
    if Addr <> '' then W^.View^.SendTo := Addr;
    W^.Select;
    Exit;
  end;
  W := New(PMailDlg, Init);
  W^.Begin_(Dir, Files);
  W^.View^.SendTo := Addr;
  ShowTool(W, P);
end;

procedure MailLost(const L: TLost);
var
  W: PMailDlg;
begin
  W := PMailDlg(ToolOf(TypeOf(TMailDlg)));
  if W = nil then
  begin
    U8On; if ToolPath(tlMail) <> '' then W := New(PMailDlg, Init); U8Off;
    if W = nil then Exit;
    U8On; W^.View^.Lost := L; U8Off;
    W^.Begin_(HomeDir, nil);
    ShowTool(W, nil);
  end
  else begin
    W^.View^.Lost := L;
    W^.Select;
  end;
end;

function Here_: Boolean;
begin
  U8On; Result := ToolPath(tlMail) <> ''; U8Off;
  if not Result then Fail_(Tr('Mail needs Himalaya, which this copy of dn does not have. See github.com/pimalaya/himalaya',
                              'Для почты нужна программа Himalaya: github.com/pimalaya/himalaya'));
end;

procedure CM_Mail(AFP: Pointer);
begin
  if Here_ then Run_(PFilePanelRoot(AFP), nil);
end;

procedure CM_MailTo(const Addr: AnsiString);
begin
  if Here_ then Run_(nil, nil, Addr);
end;

function MailNews: Integer;
begin
  Result := 0;
  if (Ml <> nil) and (Ml.Boxes <> nil) then Result := Ml.Boxes[Ml.Box].Unread;
end;

procedure CM_MailShow(const Account, Box, Id: AnsiString);
begin
  if not Here_ then Exit;
  if (Ml = nil) or (Ml.Acc < 0) then LastAcc := Account;
  Run_(nil, nil);
  if Ml <> nil then begin U8On; Ml.Show_(Account, Box, Id); U8Off end;
end;

function MailOpen: TMail;
begin
  Result := Ml;
end;

procedure CM_MailFiles(AFP: Pointer);
var
  L: TStrings_;
  I: Integer;
  Dirs: Boolean;
begin
  if not Here_ then Exit;
  U8On;
  L := Chosen(PFilePanelRoot(AFP), False);
  Dirs := False;
  for I := 0 to High(L) do if DirExists_(L[I]) then Dirs := True;
  U8Off;
  if Dirs then begin Fail_(Tr('Folders cannot be sent. Mark only files', 'Папки не посылаются. Отметьте только файлы')); Exit end;
  if L = nil then begin Fail_(Tr('Choose the files first', 'Сначала выберите файлы')); Exit end;
  Run_(PFilePanelRoot(AFP), L);
end;

const
  RMailDlg: TStreamRec = (
    ObjType: 3393;
    VmtLink: TypeOf(TMailDlg);
    Load:    @TMailDlg.Load;
    Store:   @TMailDlg.Store
  );

initialization
  RegisterType(RMailDlg);
finalization
  if Ml <> nil then begin U8On; FreeAndNil(Ml); U8Off end;
end.
