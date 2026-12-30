{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - calendars and contacts on servers
//
//  The accounts, and bringing both sides together. The tool `day` does it, in
//  a process of its own beside the one that shows the day, so that a slow
//  server keeps nobody waiting: tools/bundle/office/src/sync.rs.
//
//  A password, or what Google and Microsoft give in place of one, is in the
//  password store of the system, and in memory. The tool asks for it.
//
/////////////////////////////////////////////////////////////////////////}
unit dngsync;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngtool, dngspot, dngmail;

type
  TDayAccount = record
    Id, Kind, Address, User, Last, Code, Why, Lists: AnsiString;
  end;

  TSyncAsk = (syNone, syClient, syList, sySet, syGone, syRun);

  TDaySync = class(TTalk)
  private
    Q: array of record What: TSyncAsk; W: TStrings_ end;
    Doing: TSyncAsk;
    Secret: TSecret;
    Known: array of record Id, Value: AnsiString end;  { the passwords of this session }
    Getting: AnsiString;             { the account whose password the store looks for }
    Typed: AnsiString;               { the password in the form }
    Form, Front_: Boolean;
    NextAt: QWord;
    procedure Ask(What: TSyncAsk; const W: array of AnsiString);
    procedure Came;
    procedure Failed;
    procedure Answer;
    procedure Know(const Id, Value: AnsiString);
  public
    Home: AnsiString;
    Accounts: array of TDayAccount;
    Loaded: Boolean;
    { taken by whoever shows it }
    News, Changed: Boolean;          { News: Accounts are others; Changed: the files are }
    Done_: Boolean;                  { the account of the form is there }
    Err, Say_: AnsiString;           { Err: of the form, or of what the user has asked for }
    NeedPassword: AnsiString;        { the account that wants a new one; to be answered with Give }
    constructor Create(const AHome: AnsiString);
    destructor Destroy; override;
    function  Tick: Boolean;
    procedure Load;
    procedure Link(const Id, Kind, Address, User, Password: AnsiString);
    procedure Unlink(const Id: AnsiString);
    procedure Run(Front: Boolean);
    procedure Give(const Password: AnsiString);
    procedure Soon;                  { something was changed here }
    procedure Watch;                 { from time to time, if there are any accounts }
    procedure GiveUp;
    procedure Hurry;                 { somebody opens the page }
    function  Working: Boolean;      { and nobody is waited for }
    function  Running: Boolean;
    function  Trouble: Boolean;      { an account needs the user }
  end;

{ Are there any accounts in this folder? }
function  SyncHere(const Home: AnsiString): Boolean;
function  SyncReason(const Code, Why: AnsiString): AnsiString;
function  SyncKind(const Kind: AnsiString): AnsiString;

implementation

uses SysUtils;

const
  Every = 15 * 60000;
  Signers: array[0..1] of AnsiString = ('google', 'microsoft');

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function SyncHere(const Home: AnsiString): Boolean;
begin
  Result := DirExists_(JoinPath(Home, '.sync'));
end;

function SyncKind(const Kind: AnsiString): AnsiString;
begin
  case Kind of
    'dav': Result := T('A server (CalDAV)', 'Сервер (CalDAV)');
    'google': Result := 'Google';
    'microsoft': Result := 'Microsoft';
    'ics': Result := T('A calendar on the web (.ics)', 'Календарь в сети (.ics)');
  else Result := Kind;
  end;
end;

function SyncReason(const Code, Why: AnsiString): AnsiString;
begin
  case Code of
    'unreachable': Result := T('The server cannot be reached: ', 'Нет связи с сервером: ') + Why;
    'timeout': Result := T('The server does not answer ', 'Сервер не отвечает ') + Why;
    'certificate': Result := T('This server cannot prove who it is: ', 'Сервер не может подтвердить, кто он: ') + Why;
    'plain': Result := T('The connection would not be encrypted. The address has to begin with https', 'Связь не была бы шифрованной. Адрес должен начинаться с https');
    'nopassword': Result := T('The password is missing', 'Нет пароля');
    'login': Result := T('The user name or the password is wrong', 'Неверное имя пользователя или пароль');
    'nouser': Result := T('Type the user name, or the mail address', 'Введите имя пользователя или адрес почты');
    'address': Result := T('Type the address of the server, or your mail address', 'Введите адрес сервера или адрес почты');
    'nodav': Result := T('No calendars were found there. The address of the server may need its folder', 'Календарей там нет. Возможно, нужен полный адрес с каталогом');
    'elsewhere': Result := T('The server sends us to another place, and the password does not go there: ', 'Сервер отправляет в другое место, и пароль туда не посылается: ') + Why;
    'server': Result := T('The server has a problem: ', 'Ошибка сервера: ') + Why;
    'refused': Result := T('The server does not take this: ', 'Сервер это не принимает: ') + Why;
    'emptied': Result := T('The server has nothing any more. What is here was kept', 'На сервере больше ничего нет. Здесь всё сохранено');
    'noclient': Result := T('This dn is not registered with ', 'Этот dn не зарегистрирован в ') + SyncKind(Why) + T(' yet. See signin.ini in the help', '. См. signin.ini в справке');
    'signin': Result := T('Signing in did not work: ', 'Войти не удалось: ') + Why;
    'format': Result := T('There is no calendar at this address', 'По этому адресу нет календаря');
    'missing': Result := T('There is nothing at this address', 'По этому адресу ничего нет');
    'stopped': Result := T('Stopped', 'Остановлено');
    'full': Result := T('The disk is full', 'Диск заполнен');
    'browser': Result := T('No web browser could be opened', 'Не удалось открыть браузер');
    'tool': Result := T('The calendar of this dn cannot be started', 'Календарь этого dn не запускается');
  else Result := Why; if Result = '' then Result := Code;
  end;
end;

constructor TDaySync.Create(const AHome: AnsiString);
var
  L: TStrings_;
begin
  Home := AHome;
  L := nil;
  SetLength(L, 1); L[0] := Home;
  Open(tlDay, L);
  Secret := TSecret.Create;
  NextAt := NowMs + 5000;
end;

destructor TDaySync.Destroy;
begin
  Secret.Free;
  inherited Destroy;
end;

procedure TDaySync.Ask(What: TSyncAsk; const W: array of AnsiString);
var
  I: Integer;
begin
  { once is enough }
  for I := 0 to High(Q) do if (Q[I].What = What) and (What in [syList, syRun]) then Exit;
  SetLength(Q, Length(Q) + 1);
  Q[High(Q)].What := What;
  SetLength(Q[High(Q)].W, Length(W));
  for I := 0 to High(W) do Q[High(Q)].W[I] := W[I];
end;

{ How dn is registered with Google and Microsoft: lines "google=ID SECRET" and "microsoft=ID" }
function ClientOf(const Kind: AnsiString; out Id, Key: AnsiString): Boolean;
var
  Raw: RawByteString;
  L: AnsiString;
  I: Integer;
begin
  Id := ''; Key := '';
  if LoadBytes(JoinPath(ConfigDir, 'signin.ini'), 4096, Raw) then
  begin
    Raw := Raw + #10;
    while Raw <> '' do
    begin
      I := Pos(#10, Raw);
      L := Trim(Copy(Raw, 1, I - 1));
      System.Delete(Raw, 1, I);
      if LowerCase(Copy(L, 1, Length(Kind) + 1)) <> Kind + '=' then Continue;
      Id := Trim(Copy(L, Length(Kind) + 2, MaxInt));
      I := Pos(' ', Id);
      if I > 0 then begin Key := Trim(Copy(Id, I, MaxInt)); Id := Copy(Id, 1, I - 1) end;
    end;
  end;
  Result := Id <> '';
end;

procedure TDaySync.Load;
begin
  Ask(syList, ['accounts']);
end;

procedure TDaySync.Link(const Id, Kind, Address, User, Password: AnsiString);
begin
  Err := ''; Done_ := False; Form := True;
  Typed := Password;
  { one that cannot be reached would only hold it up }
  if Busy and (Doing = syRun) then Stop_;
  Ask(sySet, ['account', Id, Kind, Address, User]);
end;

procedure TDaySync.Unlink(const Id: AnsiString);
begin
  Secret.Drop('day:' + Id);
  Know(Id, '');
  Ask(syGone, ['unlink', Id]);
end;

procedure TDaySync.Run(Front: Boolean);
begin
  Front_ := Front_ or Front;
  NextAt := NowMs + Every;
  Ask(syRun, ['sync', '']);
end;

procedure TDaySync.Soon;
begin
  if (Accounts <> nil) and (NextAt > NowMs + 4000) then NextAt := NowMs + 4000;
end;

procedure TDaySync.Watch;
begin
  if not Loaded and (Q = nil) and not Busy then Load
  else if (Accounts <> nil) and (NowMs >= NextAt) and (Q = nil) and not Busy then Run(False);
end;

procedure TDaySync.GiveUp;
begin
  Q := nil;
  NeedPassword := ''; Getting := '';
  Stop_;
  Doing := syNone; Form := False; Front_ := False; Typed := '';
end;

procedure TDaySync.Hurry;
begin
  { not again and again }
  if NextAt > NowMs + Every - 60000 then Exit;
  NextAt := NowMs;
end;

function TDaySync.Working: Boolean;
begin
  Result := (Busy or (Q <> nil)) and (NeedPassword = '');
end;

function TDaySync.Running: Boolean;
begin
  Result := Busy and (Doing = syRun);
end;

function TDaySync.Trouble: Boolean;
var
  I: Integer;
begin
  Result := False;
  { without a network everything else goes on }
  for I := 0 to High(Accounts) do
    case Accounts[I].Code of '', 'unreachable', 'timeout', 'stopped': ; else Result := True end;
end;

procedure TDaySync.Know(const Id, Value: AnsiString);
var
  I: Integer;
begin
  for I := 0 to High(Known) do if Known[I].Id = Id then begin Known[I].Value := Value; Exit end;
  SetLength(Known, Length(Known) + 1);
  Known[High(Known)].Id := Id; Known[High(Known)].Value := Value;
end;

procedure TDaySync.Give(const Password: AnsiString);
begin
  if Password <> '' then begin Know(NeedPassword, Password); if SecretHere then Secret.Put('day:' + NeedPassword, Password) end;
  NeedPassword := '';
  Tell(Password);
end;

{ What the tool wants to know }
procedure TDaySync.Answer;
var
  I: Integer;
  K, S: AnsiString;
begin
  K := AskKind; S := AskText;
  case K of
    'password':
      begin
        AskKind := '';
        if Form and (Typed <> '') then begin Know(S, Typed); Tell(Typed); Exit end;
        for I := 0 to High(Known) do if (Known[I].Id = S) and (Known[I].Value <> '') then begin Tell(Known[I].Value); Exit end;
        Secret.Get('day:' + S);
        Getting := S;
      end;
    { in the form it was not typed, and otherwise only somebody who waits for it is asked }
    'password-new': begin AskKind := ''; if Form or not Front_ then Tell('') else NeedPassword := S end;
    'signin': if Form or Front_ then Tell('yes') else Tell('');
    'web':
      if OpenWithSystem(S) then begin Say_ := T('Sign in in your web browser now', 'Теперь войдите в браузере'); Tell('yes') end
      else begin Stop_; Code := 'browser'; Failed; Doing := syNone end;
    'keep':
      begin
        I := Pos(#10, S);
        Know(Copy(S, 1, I - 1), Copy(S, I + 1, MaxInt));
        if SecretHere then Secret.Put('day:' + Copy(S, 1, I - 1), Copy(S, I + 1, MaxInt));
        Tell('yes');
      end;
  else Tell('');
  end;
end;

function TDaySync.Tick: Boolean;
var
  A, B: AnsiString;
  I, K: Integer;
  L: TStrings_;
begin
  Result := False;
  L := nil;
  if Getting <> '' then
  begin
    if Secret.Busy then Exit;
    A := Getting; Getting := '';
    if Secret.Value <> '' then Know(A, Secret.Value);
    Tell(Secret.Value);
    Secret.Value := '';
  end
  else if Secret.Busy then Exit;
  if Busy then
  begin
    Poll;
    if Busy and (AskKind <> '') then begin Answer; Exit(True) end;
    if Busy then Exit;
    Result := True;
    if Good then Came else Failed;
    Doing := syNone;
  end;
  if Q = nil then Exit;
  { a new process does not know yet who dn is }
  if not Ready then
    for I := 0 to High(Signers) do
      if ClientOf(Signers[I], A, B) then
      begin
        SetLength(Q, Length(Q) + 1);
        for K := High(Q) downto 1 do Q[K] := Q[K - 1];
        Q[0].What := syClient;
        SetLength(L, 4);
        L[0] := 'client'; L[1] := Signers[I]; L[2] := A; L[3] := B;
        Q[0].W := L;
        L := nil;
      end;
  Doing := Q[0].What;
  if Send(Q[0].W) then
  begin
    Ready := True;
    Result := Result or (Doing = syRun);
    Delete(Q, 0, 1);
  end
  else begin Q := nil; Failed; Doing := syNone; Result := True end;
end;

procedure TDaySync.Failed;
begin
  case Doing of
    sySet: begin Err := SyncReason(Code, Why); Form := False; Typed := '' end;
    syGone: begin Err := SyncReason(Code, Why); Load end;
    syRun: begin if Front_ and (Code <> 'stopped') then Err := SyncReason(Code, Why); Front_ := False end;
    syList: Loaded := True;
  end;
  if Code = 'tool' then Q := nil;
end;

procedure TDaySync.Came;
var
  W: TStrings_;
  From, I, Got, Sent, Gone, Both, Kept: Integer;
  S, E: AnsiString;

  procedure Add(N: Integer; const What: AnsiString);
  begin
    if N = 0 then Exit;
    if S <> '' then S := S + ', ';
    S := S + IntToStr(N) + ' ' + What;
  end;

begin
  From := 1;
  case Doing of
    syList:
      begin
        Accounts := nil;
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 8 then Continue;
          SetLength(Accounts, Length(Accounts) + 1);
          with Accounts[High(Accounts)] do
          begin
            Id := W[0]; Kind := W[1]; Address := W[2]; User := W[3]; Last := W[4]; Code := W[5]; Why := W[6]; Lists := W[7];
          end;
        end;
        Loaded := True; News := True;
      end;
    sySet:
      begin
        if (Typed <> '') and SecretHere then Secret.Put('day:' + Body, Typed);
        Done_ := True; Form := False; Typed := '';
        Load;
        Run(True);
      end;
    syGone: begin Load; Changed := True end;
    syRun:
      begin
        Got := 0; Sent := 0; Gone := 0; Both := 0; Kept := 0; E := '';
        while TakeRow(Body, From, W) do
        begin
          if Length(W) < 8 then Continue;
          Inc(Got, StrToIntDef(W[1], 0)); Inc(Sent, StrToIntDef(W[2], 0)); Inc(Gone, StrToIntDef(W[3], 0));
          Inc(Both, StrToIntDef(W[4], 0)); Inc(Kept, StrToIntDef(W[5], 0));
          if W[6] <> '' then
          begin
            if E = '' then E := W[0] + ': ' + SyncReason(W[6], W[7]);
            { a wrong one is not used again }
            if W[6] = 'login' then
            begin
              for I := 0 to High(Known) do if Known[I].Id = W[0] then Known[I].Value := '';
              Secret.Drop('day:' + W[0]);
            end;
          end;
        end;
        Changed := Got + Sent + Gone + Both > 0;
        S := '';
        Add(Got, T('received', 'получено'));
        Add(Sent, T('sent', 'отправлено'));
        Add(Gone, T('deleted', 'удалено'));
        Add(Both, T('changed on both sides, so there are two of them', 'изменено с обеих сторон, оставлены оба варианта'));
        Add(Kept, T('only here', 'только здесь'));
        if S = '' then S := T('nothing new', 'нового нет');
        if Front_ and (E <> '') then Err := E
        else if Front_ or (Both > 0) then Say_ := T('Synchronised: ', 'Синхронизировано: ') + S;
        Front_ := False;
        Load;
      end;
  end;
end;

end.
