{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - mail
//
//  Himalaya, carried inside this binary, talks to the mail servers. This unit
//  keeps one session of it open, queues what the user asks for and turns the
//  answers into mailboxes, lists and messages. Nothing here waits or draws:
//  the terminal interface and the GUI both call Tick and show what is there.
//
//  Safety rules:
//   - a password is kept in the password store of the system, or only in memory
//     where there is none; it is never written to a file or a command line
//   - connections are encrypted and certificates are checked
//   - a message is laid out without the network: nothing in it can report back
//   - an address in a message is only opened when the user asks for it
//
//  All text is UTF-8.
//
/////////////////////////////////////////////////////////////////////////}
unit dngmail;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs, dngtool;

type
  { One value of JSON with what is inside it. Asking for something that is not
    there gives an empty value, never nil. }
  TJson = class
  private
    Keys: TStrings_;
    Items: array of TJson;
  public
    Kind: Char;                          { n null, b true or false, d number, s text, a list, o object }
    S: AnsiString;                       { text, number, or "true" }
    destructor Destroy; override;
    function Get(const Key: AnsiString): TJson;
    function At(I: Integer): TJson;
    function Count: Integer;
    function Yes: Boolean;
    function Int(Default_: Int64): Int64;
    property V[const Key: AnsiString]: TJson read Get; default;
  end;

  TMailAccount = record
    Own: Boolean;                        { set up in dn, not in the settings of Himalaya }
    Id, Name, Email, User: AnsiString;
    Incoming, Outgoing: AnsiString;      { host, host:port, or a folder with mail }
    Cert: AnsiString;                    { a certificate to trust, for a server of one's own }
  end;
  TMailAccounts = array of TMailAccount;

  TBoxRole = (brNone, brInbox, brDrafts, brSent, brArchive, brJunk, brTrash);
  TMailBox = record
    Id, Name: AnsiString;
    Role: TBoxRole;
    Total, Unread: Integer;              { -1 = not known }
  end;

  TMailRow = record
    Id, From, To_, Subject: AnsiString;
    Time: TDateTime;
    Seen, Flagged, Answered, Files, Marked: Boolean;
  end;

  TMailPart = record Id, Name: AnsiString; Size: Int64 end;

  TMailMsg = record
    Id, Box, Subject, From, ReplyTo, To_, Cc: AnsiString;   { addresses as they are typed }
    Time: TDateTime;
    Text, Html: AnsiString;
    Files: array of TMailPart;
    Bcc, ReplyIds, Refs: AnsiString;     { what a draft has to keep: "<id> <id>" }
  end;

  TDraftKind = (dkNew, dkReply, dkReplyAll, dkForward, dkDraft);
  TDraft = record
    Kind: TDraftKind;
    To_, Cc, Bcc, Subject, Body: AnsiString;
    Files: TStrings_;
    SrcId, SrcBox: AnsiString;           { the message it answers, forwards or continues }
    Old: array of TMailPart;             { files of that message that go along }
    OldAll: Boolean;                     { none of them was taken off }
    ReplyIds, Refs: AnsiString;
  end;

  TMailJob = (mjBoxes, mjList, mjMore, mjRead, mjFlag, mjMove, mjDelete, mjSave, mjFetch, mjBuild, mjSend, mjKeep, mjProbe);
  TMailWork = record
    Job: TMailJob;
    Line, Arg, Note, Temp: AnsiString;
    Argv: TStrings_;                     { mjBuild: runs on its own, not in the session }
    After, AfterBox: AnsiString;         { a message to be deleted once it has succeeded }
    Again: Boolean;                      { sent a second time after the connection was lost }
    Ignore: Boolean;                     { nobody waits for the answer any more }
  end;

  { The password store of the system }
  TSecret = class
  private
    P: TProc;
    Putting: Boolean;
  public
    Value: AnsiString;
    Failed: Boolean;                     { Put did not succeed }
    procedure Get(const Id: AnsiString);
    procedure Put(const Id, Secret: AnsiString);
    procedure Drop(const Id: AnsiString);
    function  Busy: Boolean;             { polls }
    destructor Destroy; override;
  end;

  TMail = class
  private
    Proc: TProc;
    Q: array of TMailWork;
    Sent: Boolean;                       { the first of Q is on its way }
    SentAt, HeardAt: QWord;
    Next_: AnsiString;
    Lay: TProc;                          { ELinks, laying out a message }
    Listing: TProc;
    Build: TProc;                        { Himalaya, writing out a message }
    Secret: TSecret;
    No: Integer;                         { more than one can be at work, each with files of its own }
    TempNo: Integer;
    GoBox, GoId: AnsiString;             { a message that is to be shown once the mailboxes are known }
    procedure GoNow;
    procedure Push(Job: TMailJob; const Line, Arg, Note: AnsiString; const Temp: AnsiString = '');
    procedure Pop;
    procedure Answer(J: TJson);
    procedure Fail(const Why: AnsiString);
    procedure StartSession;
    function  SessionArgs(const Offline: AnsiString; out A: TStrings_): Boolean;
    procedure BuildTick;
    procedure Pages(J: TJson; First: Boolean);
    procedure EndLay;
    function  ListLine: AnsiString;
    procedure List;
    procedure Leave_;                    { what is under way for the list or a message no longer matters }
    function  SessionFile: AnsiString;
    function  Temp(const Ext: AnsiString): AnsiString;
    function  Ids(const L: TStrings_): AnsiString;
    procedure DropRows(const L: TStrings_);
  public
    Accounts: TMailAccounts;
    Acc: Integer;                        { -1 = none }
    Boxes: array of TMailBox;
    Box: Integer;
    Rows: array of TMailRow;
    Total: Integer;
    Query: AnsiString;
    Msg: TMailMsg;
    HasMsg: Boolean;
    Page: TWebPage;                      { the message, laid out }
    PageCols: Integer;
    Password: AnsiString;
    AskPassword: Boolean;                { the interface has to ask for it }
    Rejected: Boolean;                   { because the one before was wrong }
    Known: Boolean;                      { the list of accounts is complete }
    Error, Note: AnsiString;             { taken by the interface, which empties them }
    SentOk: Boolean;                     { a message has gone out or was kept; emptied the same way }
    SendBad: AnsiString;                 { why it has not }
    Opened: Boolean;                     { the message that was asked for is there }

    constructor Create;
    destructor Destroy; override;

    { Reads the accounts again }
    procedure Load;
    procedure Save;                      { those of dn }
    procedure Forget(I: Integer);        { an account of dn, with its password }
    procedure Open(I: Integer);          { an account }
    procedure Close;
    procedure GivePassword(const S: AnsiString; Keep: Boolean);
    procedure GiveUp;                    { no password: what waits for it is dropped }
    { Something is under way; Tick has to be called often }
    function  Busy: Boolean;
    function  Working(J: TMailJob): Boolean;
    { A change is on its way to the server, so dn should not end now }
    function  Writing: Boolean;
    function  Tick: Boolean;             { something has changed }
    procedure Stop;                      { gives up what only reads }

    procedure OpenBox(I: Integer);
    procedure Refresh;
    procedure More;                      { the next part of the list }
    function  HasMore: Boolean;
    procedure Find(const S: AnsiString);
    procedure Read(const Id: AnsiString);
    { This message, wherever it is }
    procedure Show_(const Account, ABox, AId: AnsiString);
    procedure Layout(Cols: Integer);     { Msg into Page }
    procedure SetFlag(const L: TStrings_; const Flag: AnsiString; On_: Boolean);
    procedure Move(const L: TStrings_; ToBox: Integer);
    procedure Delete_(const L: TStrings_);
    { All files of a message, or one part of it }
    procedure SaveFiles(const Id, Part, Dir: AnsiString);
    procedure Send(const D: TDraft; Keep: Boolean);   { Keep: only as a draft }

    function  RoleBox(R: TBoxRole): Integer;          { -1 = there is none }
    function  BoxTitle(I: Integer): AnsiString;
    function  CanSend: Boolean;
    function  Row(const Id: AnsiString): Integer;
    { What the user starts from }
    function  Draft(Kind: TDraftKind): TDraft;
    { '' when it can be sent }
    function  DraftProblem(const D: TDraft): AnsiString;
  end;

{ A letter as text and back, for dngsafe.pas. Account: the Id of the one it was written with }
function  DraftText(const D: TDraft; const Account: AnsiString): RawByteString;
function  TextDraft(S: RawByteString; out Account: AnsiString): TDraft;

{ The caller frees it }
function  ParseJson(const T: AnsiString): TJson;
{ Without line breaks, control characters and those that reverse the reading order }
function  OneLine(const T: AnsiString): AnsiString;
function  CleanText(const T: AnsiString): AnsiString;
{ Plain text, wrapped, with its addresses as links }
function  TextPage(const T: AnsiString; Cols: Integer): TWebPage;
{ Servers for an address, as far as they can be known. Hint: what the user has to know }
procedure GuessServers(const Email: AnsiString; out Incoming, Outgoing, Hint: AnsiString);
{ '' when it is complete }
function  AccountProblem(const A: TMailAccount): AnsiString;
function  MailWhen(T: TDateTime): AnsiString;
{ Is there a password store? }
function  SecretHere: Boolean;

const
  { dn starts itself with this, through Himalaya, to hand over the password }
  PasswordArg = '--mail-password';
  PasswordEnv = 'DNR_MAIL_PASSWORD';

implementation

uses
  SysUtils, dngtext
{$IFDEF MSWINDOWS}, Windows{$ELSE}, BaseUnix{$ENDIF};

const
  PageSize = 100;
  IdleMs = 60000;                        { after this a connection may be gone }

{ ===== JSON ============================================================= }

var
  Nothing: TJson;

destructor TJson.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Items) do Items[I].Free;
  inherited Destroy;
end;

function TJson.Get(const Key: AnsiString): TJson;
var
  I: Integer;
begin
  for I := 0 to High(Keys) do if Keys[I] = Key then Exit(Items[I]);
  Result := Nothing;
end;

function TJson.At(I: Integer): TJson;
begin
  if (I < 0) or (I > High(Items)) then Result := Nothing else Result := Items[I];
end;

function TJson.Count: Integer;
begin
  Result := Length(Items);
end;

function TJson.Yes: Boolean;
begin
  Result := (Kind = 'b') and (S = 'true');
end;

function TJson.Int(Default_: Int64): Int64;
var
  C: Integer;
begin
  Val(S, Result, C);
  if (Kind <> 'd') or (C <> 0) then Result := Default_;
end;

function Utf8Of(U: LongWord): AnsiString;
begin
  if U < $80 then Result := Chr(U)
  else if U < $800 then Result := Chr($C0 or (U shr 6)) + Chr($80 or (U and $3F))
  else if U < $10000 then Result := Chr($E0 or (U shr 12)) + Chr($80 or ((U shr 6) and $3F)) + Chr($80 or (U and $3F))
  else Result := Chr($F0 or (U shr 18)) + Chr($80 or ((U shr 12) and $3F)) + Chr($80 or ((U shr 6) and $3F)) +
                 Chr($80 or (U and $3F));
end;

function ParseJson(const T: AnsiString): TJson;
var
  P: Integer;

  procedure Blank;
  begin
    while (P <= Length(T)) and (T[P] in [' ', #9, #10, #13]) do Inc(P);
  end;

  function Hex4: LongWord;
  var
    C: Integer;
  begin
    Val('$' + Copy(T, P, 4), Result, C);
    if C <> 0 then Result := $FFFD;
    Inc(P, 4);
  end;

  function Quoted: AnsiString;
  var
    A: Integer;
    U: LongWord;
  begin
    Result := '';
    Inc(P);
    while P <= Length(T) do
    begin
      A := P;
      while (P <= Length(T)) and not (T[P] in ['"', '\']) do Inc(P);
      Result := Result + Copy(T, A, P - A);
      if (P > Length(T)) or (T[P] = '"') then Break;
      Inc(P, 2);
      if P - 1 > Length(T) then Break;
      case T[P - 1] of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        'b': Result := Result + #8;
        'f': Result := Result + #12;
        'u':
          begin
            U := Hex4;
            if (U >= $D800) and (U < $DC00) and (Copy(T, P, 2) = '\u') then
            begin
              Inc(P, 2);
              U := $10000 + ((U and $3FF) shl 10) or (Hex4 and $3FF);
            end;
            Result := Result + Utf8Of(U);
          end;
      else Result := Result + T[P - 1];
      end;
    end;
    Inc(P);
  end;

  function Value(Depth: Integer): TJson;
  var
    A: Integer;
    K: AnsiString;
    Close_: Char;
  begin
    Result := TJson.Create;
    Result.Kind := 'n';
    Blank;
    if (P > Length(T)) or (Depth > 60) then begin P := Length(T) + 1; Exit end;
    case T[P] of
      '"': begin Result.Kind := 's'; Result.S := Quoted end;
      '[', '{':
        begin
          if T[P] = '[' then begin Result.Kind := 'a'; Close_ := ']' end
          else begin Result.Kind := 'o'; Close_ := '}' end;
          Inc(P);
          repeat
            Blank;
            if P > Length(T) then Break;
            if T[P] = Close_ then begin Inc(P); Break end;
            if T[P] = ',' then begin Inc(P); Continue end;
            if Result.Kind = 'o' then
            begin
              if T[P] <> '"' then begin P := Length(T) + 1; Break end;
              K := Quoted;
              Blank;
              if (P <= Length(T)) and (T[P] = ':') then Inc(P);
              Add_(Result.Keys, K);
            end;
            SetLength(Result.Items, Length(Result.Items) + 1);
            Result.Items[High(Result.Items)] := Value(Depth + 1);
          until False;
        end;
    else
      A := P;
      while (P <= Length(T)) and (T[P] in ['a'..'z', 'A'..'Z', '0'..'9', '+', '-', '.']) do Inc(P);
      if P = A then begin P := Length(T) + 1; Exit end;
      Result.S := Copy(T, A, P - A);
      if (Result.S = 'true') or (Result.S = 'false') then Result.Kind := 'b'
      else if Result.S <> 'null' then Result.Kind := 'd'
      else Result.S := '';
    end;
  end;

begin
  P := 1;
  Result := Value(0);
end;

{ ===== text ============================================================= }

function CleanText(const T: AnsiString): AnsiString;
var
  I, A: Integer;

  procedure Keep(Skip: Integer);
  begin
    Result := Result + Copy(T, A, I - A);
    Inc(I, Skip);
    A := I;
  end;

begin
  Result := '';
  I := 1; A := 1;
  while I <= Length(T) do
    case T[I] of
      #10, #9: Inc(I);
      #0..#8, #11..#31, #127: Keep(1);
      { U+0080..U+009F }
      #$C2: if (I < Length(T)) and (T[I + 1] in [#$80..#$9F]) then Keep(2) else Inc(I);
      { U+200B..U+200F, U+202A..U+202E, U+2060..U+206F, U+FEFF }
      #$E2:
        if (I + 1 < Length(T)) and (((T[I + 1] = #$80) and (T[I + 2] in [#$8B..#$8F, #$AA..#$AE])) or
           ((T[I + 1] = #$81) and (T[I + 2] in [#$A0..#$AF]))) then Keep(3)
        else Inc(I);
      #$EF: if (I + 1 < Length(T)) and (T[I + 1] = #$BB) and (T[I + 2] = #$BF) then Keep(3) else Inc(I);
    else Inc(I);
    end;
  Keep(0);
end;

function OneLine(const T: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := CleanText(T);
  for I := 1 to Length(Result) do if Result[I] in [#9, #10] then Result[I] := ' ';
  while Pos('  ', Result) > 0 do Result := StringReplace(Result, '  ', ' ', [rfReplaceAll]);
  Result := Trim(Result);
end;

function LinkEnd(const L: AnsiString; I: Integer): Integer;
var
  Open_: Boolean;
begin
  Result := I;
  while (Result <= Length(L)) and not (L[Result] in [#0..' ', '<', '>', '"']) do Inc(Result);
  Dec(Result);
  { what ends the sentence is not part of the address }
  Open_ := Pos('(', Copy(L, I, Result - I + 1)) > 0;
  while (Result > I) and ((L[Result] in ['.', ',', ';', ':', '!', '?', '''', ']', '}']) or ((L[Result] = ')') and not Open_)) do Dec(Result);
end;

function TextPage(const T: AnsiString; Cols: Integer): TWebPage;
var
  X, L, Lead, Url: AnsiString;
  I, J, K, Cut_: Integer;
  Links: array of record A, B: Integer; Url: AnsiString; N: Integer end;

  procedure Take(const Str: AnsiString; Off, From: Integer);
  { Str holds From.. of L after Off bytes that were put before it }
  var
    M, A, B: Integer;
  begin
    SetLength(Result.Lines, Length(Result.Lines) + 1);
    with Result.Lines[High(Result.Lines)] do
    begin
      Text := Str;
      for M := 0 to High(Links) do
      begin
        A := Links[M].A - From + 1 + Off; B := Links[M].B - From + 1 + Off;
        if A < Off + 1 then A := Off + 1;
        if B > Length(Text) then B := Length(Text);
        if A > B then Continue;
        if Links[M].N = 0 then
        begin
          SetLength(Result.Links, Length(Result.Links) + 1);
          Links[M].N := Length(Result.Links);
          Result.Links[High(Result.Links)].Url := Links[M].Url;
          Result.Links[High(Result.Links)].Text := Copy(L, Links[M].A, Links[M].B - Links[M].A + 1);
          Result.Links[High(Result.Links)].Line := High(Result.Lines);
        end;
        SetLength(Spans, Length(Spans) + 1);
        Spans[High(Spans)].P := A; Spans[High(Spans)].L := B - A + 1;
        Spans[High(Spans)].Link := Links[M].N; Spans[High(Spans)].Bold := False;
      end;
    end;
  end;

  procedure Link(A: Integer; const Before: AnsiString);
  var
    B: Integer;
  begin
    B := LinkEnd(L, A);
    if B - A < 4 then Exit;
    Url := Before + Copy(L, A, B - A + 1);
    SetLength(Links, Length(Links) + 1);
    Links[High(Links)].A := A; Links[High(Links)].B := B; Links[High(Links)].Url := Url; Links[High(Links)].N := 0;
  end;

begin
  Result := Default(TWebPage);
  if Cols < 20 then Cols := 20;
  X := StringReplace(CleanText(T), #9, '    ', [rfReplaceAll]);
  while (X <> '') and (X[Length(X)] in [' ', #10]) do SetLength(X, Length(X) - 1);
  X := X + #10;
  while X <> '' do
  begin
    I := Pos(#10, X);
    L := TrimRight(Copy(X, 1, I - 1));
    System.Delete(X, 1, I);
    Links := nil;
    I := 1;
    while I <= Length(L) do
    begin
      if (I = 1) or not (L[I - 1] in ['A'..'Z', 'a'..'z', '0'..'9']) then
      begin
        Url := LowerCase(Copy(L, I, 8));
        if (Pos('https://', Url) = 1) or (Pos('http://', Url) = 1) then Link(I, '')
        else if Pos('mailto:', Url) = 1 then Link(I, '')
        else if Pos('www.', Url) = 1 then Link(I, 'https://');
        if (Links <> nil) and (Links[High(Links)].A = I) then begin I := Links[High(Links)].B + 1; Continue end;
      end;
      Inc(I);
    end;
    { what is quoted stays quoted when it is wrapped }
    K := 1;
    while (K <= Length(L)) and (L[K] in ['>', ' ']) do Inc(K);
    Lead := '';
    if Pos('>', L) = 1 then Lead := TrimRight(Copy(L, 1, K - 1)) + ' ';
    if Length(Lead) > Cols div 2 then Lead := '';
    I := 1;
    repeat
      if I = 1 then K := 0 else K := Length(Lead);
      if ColOf(L, Length(L)) - ColOf(L, I - 1) + K <= Cols then
      begin
        if I = 1 then Take(L, 0, 1) else Take(Lead + Copy(L, I, MaxInt), K, I);
        Break;
      end;
      Cut_ := AtCol(L, ColOf(L, I - 1) + Cols - K);      { bytes that fit }
      J := Cut_ + 1;
      while (J > I) and (L[J] <> ' ') do Dec(J);
      if (J > I) and (Trim(Copy(L, I, J - I)) <> '') and (J - I > Length(Lead)) then Cut_ := J - 1;
      if Cut_ < I then Cut_ := NextCh(L, I - 1);
      if I = 1 then Take(TrimRight(Copy(L, 1, Cut_)), 0, 1)
      else Take(Lead + TrimRight(Copy(L, I, Cut_ - I + 1)), K, I);
      I := Cut_ + 1;
      while (I <= Length(L)) and (L[I] = ' ') do Inc(I);
    until I > Length(L);
  end;
end;

function MailWhen(T: TDateTime): AnsiString;
begin
  if T = 0 then Exit('');
  if Trunc(T) = Trunc(Now) then Result := FormatDateTime('hh:nn', T)
  else if FormatDateTime('yyyy', T) = FormatDateTime('yyyy', Now) then Result := FormatDateTime('d mmm hh:nn', T)
  else Result := FormatDateTime('d mmm yyyy', T);
end;

{ "2026-11-20T09:30:00+01:00" as a local time }
function IsoTime(const S: AnsiString): TDateTime;
var
  Y, M, D, H, N, Sec, Z: Integer;

  function Num(P, L: Integer): Integer;
  begin
    Result := StrToIntDef(Copy(S, P, L), -1);
  end;

begin
  Result := 0;
  Y := Num(1, 4); M := Num(6, 2); D := Num(9, 2); H := Num(12, 2); N := Num(15, 2); Sec := Num(18, 2);
  if (Y < 1970) or (M < 1) or (D < 1) or (H < 0) or (N < 0) or (Sec < 0) then Exit;
  if Sec > 59 then Sec := 59;
  Z := 0;
  if (Length(S) >= 25) and (S[Length(S) - 5] in ['+', '-']) then
  begin
    Z := Num(Length(S) - 4, 2) * 60 + Num(Length(S) - 1, 2);
    if S[Length(S) - 5] = '-' then Z := -Z;
  end;
  try
    Result := LocalOf(Round((EncodeDate(Y, M, D) - 25569) * 86400) + H * 3600 + (N - Z) * 60 + Sec);
  except
    Result := 0;
  end;
end;

{ ===== the password store =============================================== }

const
  Service = 'DOS Navigator mail';

function SecretsOff: Boolean;
begin
  Result := EnvStr('DNR_KEYRING') = 'off';
end;

{$IFDEF MSWINDOWS}
type
  TCredential = record
    Flags, Type_: DWORD;
    Target, Comment: PWideChar;
    LastWritten: TFileTime;
    Size: DWORD;
    Blob: PByte;
    Persist, AttrCount: DWORD;
    Attrs: Pointer;
    Alias, User: PWideChar;
  end;
  PCredential = ^TCredential;

function CredReadW(Target: PWideChar; T, F: DWORD; out C: PCredential): BOOL; stdcall; external 'advapi32.dll';
function CredWriteW(const C: TCredential; F: DWORD): BOOL; stdcall; external 'advapi32.dll';
function CredDeleteW(Target: PWideChar; T, F: DWORD): BOOL; stdcall; external 'advapi32.dll';
procedure CredFree(P: Pointer); stdcall; external 'advapi32.dll';

function SecretHere: Boolean;
begin
  Result := not SecretsOff;
end;

procedure TSecret.Get(const Id: AnsiString);
var
  C: PCredential;
begin
  Value := '';
  if SecretsOff or not CredReadW(PWideChar(UTF8Decode(Service + ': ' + Id)), 1, 0, C) then Exit;
  SetString(Value, PAnsiChar(C^.Blob), C^.Size);
  CredFree(C);
end;

procedure TSecret.Put(const Id, Secret: AnsiString);
var
  C: TCredential;
  T, N: UnicodeString;
begin
  T := UTF8Decode(Service + ': ' + Id); N := UTF8Decode(Id);
  FillChar(C, SizeOf(C), 0);
  C.Type_ := 1;                          { generic }
  C.Target := PWideChar(T); C.User := PWideChar(N);
  C.Size := Length(Secret); C.Blob := PByte(PAnsiChar(Secret));
  C.Persist := 2;                        { for this user on this computer }
  Failed := SecretsOff or not CredWriteW(C, 0);
end;

procedure TSecret.Drop(const Id: AnsiString);
begin
  if not SecretsOff then CredDeleteW(PWideChar(UTF8Decode(Service + ': ' + Id)), 1, 0);
end;
{$ELSE}

{ macOS has "security" for its keychain; elsewhere "secret-tool" reaches the
  store of the desktop. Both take the password on their input, not as an argument. }
function StoreTool: AnsiString;
{$IFDEF DARWIN}
begin
  Result := '/usr/bin/security';
{$ELSE}
const
  At_: array[0..3] of AnsiString = ('/usr/bin/', '/usr/local/bin/', '/bin/', '/run/current-system/sw/bin/');
var
  I: Integer;
begin
  for I := 0 to High(At_) do
  begin
    Result := At_[I] + 'secret-tool';
    if fpAccess(PChar(Result), X_OK) = 0 then Break;
    Result := '';
  end;
  { without a desktop there is no store that could answer }
  if (EnvStr('DBUS_SESSION_BUS_ADDRESS') = '') and (EnvStr('XDG_RUNTIME_DIR') = '') then Result := '';
{$ENDIF}
  if SecretsOff or ((Result <> '') and (fpAccess(PChar(Result), X_OK) <> 0)) then Result := '';
end;

function SecretHere: Boolean;
begin
  Result := StoreTool <> '';
end;

{ The keychain gives anything but plain letters back in another form, so both
  sides use hexadecimal digits }
function Hex(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do Result := Result + IntToHex(Ord(S[I]), 2);
end;

function UnHex(const S: AnsiString): AnsiString;
var
  I, N, C: Integer;
begin
  Result := '';
  for I := 1 to Length(S) div 2 do
  begin
    Val('$' + Copy(S, I * 2 - 1, 2), N, C);
    if C <> 0 then Exit('');
    Result := Result + Chr(N);
  end;
end;

procedure TSecret.Get(const Id: AnsiString);
begin
  Value := ''; Failed := False; Putting := False;
  FreeAndNil(P);
  if not SecretHere then Exit;
  P := TProc.Create;
  P.Start(StoreTool,
{$IFDEF DARWIN}
    Lst_(['find-generic-password', '-s', Service, '-a', Id, '-w']),
{$ELSE}
    Lst_(['lookup', 'service', 'dnr-mail', 'account', Id]),
{$ENDIF}
    '/', '');
end;

procedure TSecret.Put(const Id, Secret: AnsiString);
begin
  Failed := not SecretHere; Putting := True;
  FreeAndNil(P);
  if Failed then Exit;
  P := TProc.Create;
{$IFDEF DARWIN}
  P.Start(StoreTool, Lst_(['-i']), '/',
    'add-generic-password -U -s "' + Service + '" -a "' + Id + '" -w ' + Hex(Secret) + #10);
{$ELSE}
  P.Start(StoreTool, Lst_(['store', '--label=' + Service + ': ' + Id, 'service', 'dnr-mail', 'account', Id]), '/', Hex(Secret));
{$ENDIF}
end;

procedure TSecret.Drop(const Id: AnsiString);
begin
  Putting := False;
  FreeAndNil(P);
  if not SecretHere then Exit;
  P := TProc.Create;
  P.Start(StoreTool,
{$IFDEF DARWIN}
    Lst_(['delete-generic-password', '-s', Service, '-a', Id]),
{$ELSE}
    Lst_(['clear', 'service', 'dnr-mail', 'account', Id]),
{$ENDIF}
    '/', '');
end;
{$ENDIF}

function TSecret.Busy: Boolean;
begin
  if P = nil then Exit(False);
  Result := not P.Done;
  if Result then Exit;
{$IFDEF UNIX}
  if Putting then Failed := P.ExitCode <> 0
  else if P.ExitCode = 0 then Value := UnHex(Trim(P.Out_));
{$ENDIF}
  FreeAndNil(P);
end;

destructor TSecret.Destroy;
begin
  P.Free;
  inherited Destroy;
end;

{ ===== accounts ========================================================= }

function MailDir_: AnsiString;
begin
  Result := JoinPath(ConfigDir, 'mail');
  if not DirExists_(Result) then MakeDirs(Result);
{$IFDEF UNIX}
  fpChmod(Result, &700);
{$ENDIF}
end;

procedure GuessServers(const Email: AnsiString; out Incoming, Outgoing, Hint: AnsiString);
const
  App = 'needs an app password, which its website makes for you. The usual password does not work.';
var
  D: AnsiString;

  procedure Is_(const I, O, H: AnsiString);
  begin
    Incoming := I; Outgoing := O; Hint := H;
  end;

begin
  Is_('', '', '');
  D := LowerCase(Copy(Email, Pos('@', Email) + 1, MaxInt));
  if (D = '') or (D = LowerCase(Email)) then Exit;
  case D of
    'gmail.com', 'googlemail.com': Is_('imap.gmail.com', 'smtp.gmail.com', 'Gmail ' + App);
    'outlook.com', 'hotmail.com', 'live.com', 'msn.com', 'outlook.nl', 'live.nl', 'hotmail.nl':
      Is_('outlook.office365.com', 'smtp.office365.com:587',
          'Microsoft accepts no passwords here, only a sign-in through its website, which dn does not have yet.');
    'yahoo.com', 'ymail.com', 'yahoo.co.uk', 'yahoo.de', 'yahoo.fr':
      Is_('imap.mail.yahoo.com', 'smtp.mail.yahoo.com', 'Yahoo ' + App);
    'icloud.com', 'me.com', 'mac.com': Is_('imap.mail.me.com', 'smtp.mail.me.com:587', 'iCloud ' + App);
    'fastmail.com', 'fastmail.fm': Is_('imap.fastmail.com', 'smtp.fastmail.com', 'Fastmail ' + App);
    'gmx.net', 'gmx.de', 'gmx.at', 'gmx.ch':
      Is_('imap.gmx.net', 'mail.gmx.net', 'GMX has to be told on its website to allow IMAP.');
    'gmx.com', 'gmx.us', 'mail.com': Is_('imap.' + D, 'mail.' + D, '');
    'web.de': Is_('imap.web.de', 'smtp.web.de:587', 'WEB.DE has to be told on its website to allow IMAP.');
    'posteo.de', 'posteo.net': Is_('posteo.de', 'posteo.de', '');
    'yandex.ru', 'yandex.com', 'ya.ru': Is_('imap.yandex.com', 'smtp.yandex.com', 'Yandex ' + App);
    'mail.ru', 'bk.ru', 'inbox.ru', 'list.ru': Is_('imap.mail.ru', 'smtp.mail.ru', 'Mail.ru ' + App);
    'aol.com': Is_('imap.aol.com', 'smtp.aol.com', 'AOL ' + App);
    'zoho.com', 'zohomail.com': Is_('imap.zoho.com', 'smtp.zoho.com', '');
    'proton.me', 'protonmail.com', 'pm.me':
      Is_('', '', 'Proton works through its Bridge program. Type the servers that it shows.');
  else Is_('imap.' + D, 'smtp.' + D, '');
  end;
end;

{ host and port of "host", "host:port" or "[::1]:port" }
procedure Server(const S: AnsiString; Std: Integer; out Host: AnsiString; out Port: Integer);
var
  I, C: Integer;
begin
  Host := Trim(S); Port := Std;
  I := Length(Host);
  while (I > 0) and not (Host[I] in [':', ']']) do Dec(I);
  if (I > 0) and (Host[I] = ':') then
  begin
    Val(Copy(Host, I + 1, MaxInt), Port, C);
    if (C <> 0) or (Port < 1) or (Port > 65535) then Port := 0;
    SetLength(Host, I - 1);
  end;
end;

function IsFolder(const S: AnsiString): Boolean;
begin
  Result := (Pos('/', S) > 0) or (Pos('\', S) > 0);
end;

function AccountProblem(const A: TMailAccount): AnsiString;
var
  I, P: Integer;
  H: AnsiString;

  function Bad(const S, What: AnsiString): AnsiString;
  var
    K: Integer;
  begin
    Result := '';
    Server(S, 1, H, P);
    if H = '' then Exit('Type the ' + What + ' server.');
    if P = 0 then Exit('The port of the ' + What + ' server is not a number.');
    for K := 1 to Length(H) do
      if H[K] in [#0..' ', '"', '\', '/', '@', '<', '>'] then Exit('The ' + What + ' server should look like mail.example.org');
  end;

begin
  Result := '';
  I := Pos('@', A.Email);
  if (I < 2) or (I = Length(A.Email)) then Exit('The address should look like name@example.org');
  for I := 1 to Length(A.Email) do if A.Email[I] in [#0..' ', '"', '\', '<', '>', ','] then
    Exit('The address should look like name@example.org');
  for I := 1 to Length(A.User) do if A.User[I] in [#0..#31, '"', '\'] then Exit('The user name cannot contain ' + A.User[I]);
  if IsFolder(A.Incoming) then
  begin
    if not DirExists_(FullPath(A.Incoming, HomeDir)) then Exit('There is no folder ' + A.Incoming);
  end
  else Result := Bad(A.Incoming, 'incoming');
  if (Result = '') and (Trim(A.Outgoing) <> '') then Result := Bad(A.Outgoing, 'outgoing');
end;

function Toml(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '"';
  for I := 1 to Length(S) do
    if S[I] in ['"', '\'] then Result := Result + '\' + S[I]
    else if S[I] >= ' ' then Result := Result + S[I];
  Result := Result + '"';
end;

var
  Mails: Integer = 0;

constructor TMail.Create;
begin
  inherited Create;
  Secret := TSecret.Create;
  Inc(Mails); No := Mails;
  Acc := -1; Box := -1;
end;

destructor TMail.Destroy;
begin
  Close;
  Listing.Free;
  Secret.Free;
  inherited Destroy;
end;

procedure TMail.Load;
var
  Raw: RawByteString;
  L, K, V: AnsiString;
  I, J: Integer;
begin
  Accounts := nil;
  Known := False;
  if LoadBytes(JoinPath(MailDir_, 'accounts.ini'), 1 shl 20, Raw) then
    while Raw <> '' do
    begin
      I := Pos(#10, Raw);
      if I = 0 then I := Length(Raw) + 1;
      L := Trim(Copy(Raw, 1, I - 1));
      System.Delete(Raw, 1, I);
      if L = '[account]' then
      begin
        SetLength(Accounts, Length(Accounts) + 1);
        Accounts[High(Accounts)].Own := True;
        Continue;
      end;
      J := Pos('=', L);
      if (J = 0) or (Accounts = nil) then Continue;
      K := Trim(Copy(L, 1, J - 1)); V := Trim(Copy(L, J + 1, MaxInt));
      with Accounts[High(Accounts)] do
        case K of
          'email': begin Email := V; Id := V end;
          'name': Name := V;
          'user': User := V;
          'incoming': Incoming := V;
          'outgoing': Outgoing := V;
          'certificate': Cert := V;
        end;
    end;
  { and those that Himalaya has settings for on this computer }
  FreeAndNil(Listing);
  if ToolPath(tlMail) = '' then begin Known := True; Exit end;
  Listing := TProc.Create;
  if not ToolStart(Listing, tlMail, Lst_(['--json', 'account', 'list']), RunDir) then
  begin FreeAndNil(Listing); Known := True end;
end;

procedure TMail.Save;
var
  S: RawByteString;
  I: Integer;

  procedure Put(const K, V: AnsiString);
  begin
    if V <> '' then S := S + K + '=' + OneLine(V) + LineEnding;
  end;

begin
  S := '';
  for I := 0 to High(Accounts) do
    if Accounts[I].Own then
    begin
      S := S + '[account]' + LineEnding;
      Put('email', Accounts[I].Email);
      Put('name', Accounts[I].Name);
      Put('user', Accounts[I].User);
      Put('incoming', Accounts[I].Incoming);
      Put('outgoing', Accounts[I].Outgoing);
      Put('certificate', Accounts[I].Cert);
    end;
  if not SaveBytes(JoinPath(MailDir_, 'accounts.ini'), S) then Error := 'The account was not saved: ' + LastErr;
end;

procedure TMail.Forget(I: Integer);
var
  T0: QWord;
begin
  if (I < 0) or (I > High(Accounts)) or not Accounts[I].Own then Exit;
  if I = Acc then Close else if I < Acc then Dec(Acc);
  Secret.Drop(Accounts[I].Id);
  Delete(Accounts, I, 1);
  T0 := NowMs;
  while Secret.Busy and (NowMs - T0 < 2000) do SysUtils.Sleep(2);
  Save;
end;

{ What Himalaya has to know. The path of dn is in it, so it is written each time:
  a portable program moves. }
function Settings(const A: TMailAccount): AnsiString;
var
  Pw, User: AnsiString;

  function Way(const Name, S: AnsiString; Plain1, Plain2, Std: Integer): AnsiString;
  var
    Host: AnsiString;
    Port: Integer;
    Up: Boolean;
  begin
    Server(S, Std, Host, Port);
    { these ports begin without encryption and switch to it; anything else is encrypted at once }
    Up := (Port = Plain1) or (Port = Plain2);
    Result := Name + '.server = ';
    if Up then Result := Result + Toml(Name + '://' + Host + ':' + IntToStr(Port)) + #10 + Name + '.starttls = true'#10
    else Result := Result + Toml(Name + 's://' + Host + ':' + IntToStr(Port)) + #10;
    Result := Result + Name + '.sasl.plain.username = ' + Toml(User) + #10 +
              Name + '.sasl.plain.password.command = ' + Pw + #10;
  end;

begin
  Pw := '[' + Toml(ExePath) + ', "' + PasswordArg + '"]';
  User := A.User;
  if User = '' then User := A.Email;
  Result := '# Written by dn each time it opens this account. Changes here are lost.'#10 +
            '[accounts.' + Toml(A.Id) + ']'#10'default = true'#10 +
            'email = ' + Toml(A.Email) + #10;
  if A.Name <> '' then Result := Result + 'display-name = ' + Toml(A.Name) + #10;
  if A.Cert <> '' then Result := Result + 'tls.cert = ' + Toml(FullPath(A.Cert, HomeDir)) + #10;
  if IsFolder(A.Incoming) then
    { a folder has no server to say which mailbox is for what }
    Result := Result + 'maildir.root = ' + Toml({$IFDEF MSWINDOWS}
      { with \ in it Himalaya finds no names for the mailboxes }
      StringReplace(FullPath(A.Incoming, HomeDir), '\', '/', [rfReplaceAll]){$ELSE}FullPath(A.Incoming, HomeDir){$ENDIF}) + #10 +
              'mailbox.alias.sent = "Sent"'#10'mailbox.alias.drafts = "Drafts"'#10'mailbox.alias.trash = "Trash"'#10
  else Result := Result + Way('imap', A.Incoming, 143, 143, 993);
  if Trim(A.Outgoing) <> '' then Result := Result + Way('smtp', A.Outgoing, 587, 25, 465);
end;

function NeedsPassword(const A: TMailAccount): Boolean;
begin
  Result := A.Own and (not IsFolder(A.Incoming) or (Trim(A.Outgoing) <> ''));
end;

{ ===== the session ====================================================== }

{ One argument, for the shell-like reader of Himalaya }
function Arg(const S: AnsiString): AnsiString;
begin
  Result := '''' + StringReplace(StringReplace(StringReplace(S, #13, '', [rfReplaceAll]), #10, ' ', [rfReplaceAll]),
                                 '''', '''\''''', [rfReplaceAll]) + '''';
end;

function TMail.Temp(const Ext: AnsiString): AnsiString;
begin
  Inc(TempNo);
  Result := JoinPath(MailDir_, 'tmp-' + IntToStr(GetProcessID) + '-' + IntToStr(No) + '-' + IntToStr(TempNo) + Ext);
end;

{ A temporary file, or a folder with files }
procedure Gone(const P: AnsiString);
var
  L: TEntries;
  I: Integer;
begin
  if DirExists_(P) then
  begin
    if ListDir(P, L) then
      for I := 0 to High(L) do
        if L[I].Name = '..' then Continue
        else if L[I].IsDir and not L[I].IsLink then Gone(JoinPath(P, L[I].Name))
        else RemoveFile(JoinPath(P, L[I].Name));
    RemoveDir_(P);
  end
  else RemoveFile(P);
end;

{ What a dn that crashed has left }
procedure Sweep;
var
  L: TEntries;
  I: Integer;
begin
  if not ListDir(MailDir_, L) then Exit;
  for I := 0 to High(L) do
    if (Pos('tmp-', L[I].Name) = 1) and (Now - L[I].Time > 1) then Gone(JoinPath(MailDir_, L[I].Name));
end;

procedure TMail.Open(I: Integer);
begin
  Close;
  Acc := I;
  if (I < 0) or (I > High(Accounts)) then begin Acc := -1; Exit end;
  Sweep;
  if NeedsPassword(Accounts[I]) then Secret.Get(Accounts[I].Id);
  Push(mjBoxes, 'mailbox list --counts', '', '');
end;

function TMail.SessionFile: AnsiString;
begin
  Result := JoinPath(MailDir_, 'tmp-' + IntToStr(GetProcessID) + '-' + IntToStr(No) + '-session.toml');
end;

procedure TMail.Close;
var
  T0: QWord;
begin
  T0 := NowMs;
  while Secret.Putting and Secret.Busy and (NowMs - T0 < 1000) do SysUtils.Sleep(2);
  EndLay;
  while Q <> nil do Pop;
  { Windows does not remove a file that is still open }
  FreeAndNil(Proc);
  T0 := NowMs;
  if Acc >= 0 then
    while Exists(SessionFile) and not RemoveFile(SessionFile) and (NowMs - T0 < 1000) do SysUtils.Sleep(10);
  FreeAndNil(Build);
  Sent := False;
  Acc := -1; Boxes := nil; Box := -1; Rows := nil; Total := 0; Query := ''; Next_ := '';
  Msg := Default(TMailMsg); HasMsg := False; Page := Default(TWebPage);
  Password := ''; Secret.Value := ''; AskPassword := False; Rejected := False;
end;

procedure TMail.GivePassword(const S: AnsiString; Keep: Boolean);
begin
  Password := S;
  AskPassword := False; Rejected := False;
  FreeAndNil(Proc);
  Sent := False;
  if Keep and SecretHere and (S <> '') and (Acc >= 0) then Secret.Put(Accounts[Acc].Id, S);
  if (Q = nil) and (Boxes = nil) and (Acc >= 0) then Push(mjBoxes, 'mailbox list --counts', '', '');
end;

procedure TMail.GiveUp;
begin
  AskPassword := False; Rejected := False;
  while Q <> nil do Pop;
end;

{ Offline: a folder that stands in for the servers, for what needs none of them }
function TMail.SessionArgs(const Offline: AnsiString; out A: TStrings_): Boolean;
var
  F: AnsiString;
  U: TMailAccount;
begin
  A := nil;
  if Accounts[Acc].Own then
  begin
    U := Accounts[Acc];
    F := SessionFile;
    if Offline <> '' then begin F := JoinPath(Offline, 'offline.toml'); U.Incoming := Offline; U.Outgoing := '' end;
    if not SaveBytes(F, Settings(U)) then begin Fail('Mail cannot start: ' + LastErr); Exit(False) end;
    A := Lst_(['-c', F]);
  end;
  Add_(A, '-a'); Add_(A, Accounts[Acc].Id);
  Result := True;
end;

{ A draft that is continued may answer a message. Himalaya can say so only for a
  message it answers now, so it writes out the draft and dn adds those lines. }
procedure TMail.BuildTick;
var
  A: TStrings_;
  I: Integer;
  F, H: AnsiString;
begin
  if Build = nil then
  begin
    if not SessionArgs(ParentOf(Q[0].Arg), A) then Exit;
    for I := 0 to High(Q[0].Argv) do Add_(A, Q[0].Argv[I]);
    Build := TProc.Create;
    if not ToolStart(Build, tlMail, A, RunDir) then begin FreeAndNil(Build); Fail('Himalaya could not be started') end;
    Exit;
  end;
  if not Build.Done then Exit;
  F := Q[0].Arg; H := Q[0].Line;
  if (Build.ExitCode <> 0) or (Build.Out_ = '') then
  begin
    H := OneLine(Build.Err_ + ' ' + Build.Out_);
    FreeAndNil(Build);
    if H = '' then H := 'The message could not be put together';
    Fail(H);
    Exit;
  end;
  if not SaveBytes(F, H + Build.Out_) then H := LastErr else H := '';
  FreeAndNil(Build);
  if H <> '' then Fail(H) else Pop;
end;

procedure TMail.StartSession;
var
  A: TStrings_;
begin
  if not SessionArgs('', A) then Exit;
  Add_(A, '--json'); Add_(A, 'repl');
  Proc := TProc.Create;
  Proc.Talk := True;
  if Password <> '' then begin Proc.EnvName := PasswordEnv; Proc.EnvValue := Password end;
  if not ToolStart(Proc, tlMail, A, RunDir) then
  begin
    FreeAndNil(Proc);
    if ToolPath(tlMail) = '' then Fail(ToolMissing(tlMail)) else Fail('Himalaya could not be started');
    Exit;
  end;
  Proc.EnvValue := '';
  HeardAt := NowMs;
end;

procedure TMail.Push(Job: TMailJob; const Line, Arg, Note: AnsiString; const Temp: AnsiString);
var
  N: Integer;
begin
  { a change is worth finding out first whether the connection is still there:
    one that was lost is made again for the next command }
  if (Job in [mjFlag, mjMove, mjDelete, mjSave, mjBuild, mjSend, mjKeep]) and (Q = nil) and (Proc <> nil) and (NowMs - HeardAt > IdleMs) then
    Push(mjProbe, 'mailbox list', '', '');
  N := Length(Q);
  SetLength(Q, N + 1);
  Q[N] := Default(TMailWork);
  Q[N].Job := Job; Q[N].Line := Line; Q[N].Arg := Arg; Q[N].Note := Note; Q[N].Temp := Temp;
end;

procedure TMail.Pop;
begin
  if Q = nil then Exit;
  if Q[0].Temp <> '' then Gone(Q[0].Temp);
  Delete(Q, 0, 1);
  Sent := False;
end;

{ The first in the queue has failed for good }
procedure TMail.Fail(const Why: AnsiString);
var
  J: TMailJob;
begin
  if Q = nil then begin Error := Why; Exit end;
  J := Q[0].Job;
  Pop;
  { what was made ready for a message that will not go }
  if J in [mjFetch, mjBuild] then
    while (Q <> nil) and (J in [mjFetch, mjBuild]) do begin J := Q[0].Job; Pop end;
  if J in [mjSend, mjKeep] then SendBad := Why else Error := Why;
  { what was taken from the list at once has to come back }
  if J in [mjMove, mjDelete, mjFlag] then Refresh;
  { without the mailboxes there is nothing the rest could work on }
  if J = mjBoxes then while Q <> nil do Pop;
end;

function TMail.Busy: Boolean;
begin
  Result := (Listing <> nil) or (Lay <> nil) or (Secret.P <> nil) or ((Q <> nil) and not AskPassword);
end;

function TMail.Working(J: TMailJob): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Q) do if (Q[I].Job = J) and not Q[I].Ignore then Exit(True);
  Result := False;
end;

function TMail.Writing: Boolean;
begin
  Result := not AskPassword and (Working(mjFetch) or Working(mjBuild) or Working(mjSend) or Working(mjKeep) or Working(mjMove) or Working(mjDelete) or
                                 Working(mjFlag) or Working(mjSave));
end;

procedure TMail.Leave_;
var
  I: Integer;
begin
  for I := High(Q) downto 0 do
    if Q[I].Job in [mjList, mjMore, mjRead] then
      if (I = 0) and Sent then Q[0].Ignore := True else Delete(Q, I, 1);
end;

procedure TMail.Stop;
begin
  Leave_;
  if (Q <> nil) and Sent and (Q[0].Job in [mjBoxes, mjList, mjMore, mjRead, mjProbe]) then
  begin
    { the only way to stop a command is to end the session }
    FreeAndNil(Proc);
    Pop;
  end;
end;

function Reason(J: TJson): AnsiString;
var
  L: TJson;
  X: AnsiString;
begin
  Result := OneLine(J['error'].S);
  L := J['sources'];
  if L.Count > 0 then
  begin
    { "connect host:993" says nothing without its cause }
    X := OneLine(L.At(L.Count - 1).S);
    if Pos(' (os error', X) > 0 then SetLength(X, Pos(' (os error', X) - 1);
    if Pos('connect ', Result) = 1 then Result := 'No connection to ' + Copy(Result, 9, MaxInt);
    if X <> '' then Result := Result + ': ' + X;
  end;
  if Pos('invalid peer certificate', Result) > 0 then
    Result := 'The certificate of the server is not valid, so nothing was sent to it (' + Result + ')';
  if Result = '' then Result := 'The mail server gave no reason';
end;

function Address(J: TJson): AnsiString;
var
  N, E: AnsiString;
  I: Integer;
  Q: Boolean;
begin
  N := OneLine(J['name'].S); E := OneLine(J['email'].S);
  if N = '' then Exit(E);
  Q := False;
  for I := 1 to Length(N) do if N[I] in ['"', '\', ',', ';', ':', '<', '>', '(', ')', '[', ']', '@', '.'] then Q := True;
  if Q then N := '"' + StringReplace(StringReplace(N, '\', '\\', [rfReplaceAll]), '"', '\"', [rfReplaceAll]) + '"';
  Result := N + ' <' + E + '>';
end;

function Addresses(J: TJson): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to J.Count - 1 do
  begin
    if I > 0 then Result := Result + ', ';
    Result := Result + Address(J.At(I));
  end;
end;

{ Names only, for a list }
function People(J: TJson): AnsiString;
var
  I: Integer;
  X: AnsiString;
begin
  Result := '';
  for I := 0 to J.Count - 1 do
  begin
    X := OneLine(J.At(I)['name'].S);
    if X = '' then X := OneLine(J.At(I)['email'].S);
    if I > 0 then Result := Result + ', ';
    Result := Result + X;
  end;
end;

procedure TMail.Pages(J: TJson; First: Boolean);
var
  I, K, N, Was: Integer;
  E: TJson;
  R: TMailRow;
  Marks: TStrings_;
begin
  Marks := nil;
  if First then
  begin
    for I := 0 to High(Rows) do if Rows[I].Marked then Add_(Marks, Rows[I].Id);
    Rows := nil;
  end;
  Was := Length(Rows);
  for I := 0 to J['envelopes'].Count - 1 do
  begin
    E := J['envelopes'].At(I);
    R := Default(TMailRow);
    R.Id := E['id'].S;
    { what arrived meanwhile has pushed some from one page to the next }
    N := -1;
    for K := 0 to Was - 1 do if Rows[K].Id = R.Id then begin N := K; Break end;
    if N >= 0 then Continue;
    R.From := People(E['from']); R.To_ := People(E['to']);
    R.Subject := OneLine(E['subject'].S);
    R.Time := IsoTime(E['date'].S);
    R.Files := E['hasAttachment'].Yes;
    for K := 0 to E['flags'].Count - 1 do
      case E['flags'].At(K)['iana'].S of
        'seen': R.Seen := True;
        'flagged': R.Flagged := True;
        'answered': R.Answered := True;
      end;
    for K := 0 to High(Marks) do if Marks[K] = R.Id then R.Marked := True;
    SetLength(Rows, Length(Rows) + 1);
    Rows[High(Rows)] := R;
  end;
  Next_ := J['nextPage'].S;
  Total := J['total'].Int(-1);
end;

function RoleOf(const S, Name: AnsiString): TBoxRole;
begin
  Result := brNone;
  case S of
    'inbox': Result := brInbox;
    'drafts': Result := brDrafts;
    'sent': Result := brSent;
    'archive', 'all': Result := brArchive;
    'junk', 'spam': Result := brJunk;
    'trash': Result := brTrash;
    '':
      { servers and folders that do not say }
      case LowerCase(Name) of
        'inbox': Result := brInbox;
        'drafts', 'inbox.drafts': Result := brDrafts;
        'sent', 'sent items', 'sent messages', 'inbox.sent': Result := brSent;
        'archive', 'archives', 'inbox.archive': Result := brArchive;
        'junk', 'spam', 'inbox.junk', 'inbox.spam': Result := brJunk;
        'trash', 'deleted items', 'deleted messages', 'inbox.trash': Result := brTrash;
      end;
  end;
end;

{ "<a> <b>". They become lines of a message, so nothing else may be in them }
function MsgIds(J: TJson): AnsiString;
var
  I, K: Integer;
  X: AnsiString;
begin
  Result := '';
  for I := 0 to J.Count - 1 do
  begin
    X := J.At(I).S;
    for K := Length(X) downto 1 do if not (X[K] in ['!'..'~']) or (X[K] in ['<', '>']) then Delete(X, K, 1);
    if X = '' then Continue;
    if Result <> '' then Result := Result + ' ';
    Result := Result + '<' + X + '>';
  end;
end;

procedure TMail.Answer(J: TJson);
var
  W: TMailWork;
  I, K, N: Integer;
  H, X: TJson;
  B: TMailBox;
  Old: AnsiString;
  Low_: AnsiString;
begin
  W := Q[0];
  if W.Ignore then begin Pop; Exit end;
  if J['error'].Kind = 's' then
  begin
    if W.Job = mjProbe then begin Pop; Exit end;
    Low_ := LowerCase(J['error'].S);
    if (Pos('authenticat', Low_) > 0) or (Pos('login failed', Low_) > 0) or (Pos('password', Low_) > 0) then
    begin
      if (Acc >= 0) and Accounts[Acc].Own then
      begin
        { the same command again, with another password }
        Sent := False;
        FreeAndNil(Proc);
        Password := ''; Rejected := True; AskPassword := True;
        Exit;
      end;
    end
    else if (J['code'].Kind <> 's') and not W.Again and (W.Job in [mjBoxes, mjList, mjMore, mjRead, mjFetch]) and
            (Pos('connect ', Low_) <> 1) and (Boxes <> nil) then
    begin
      { the server had closed the connection; the next command makes a new one }
      Q[0].Again := True;
      Sent := False;
      Exit;
    end;
    Fail(Reason(J));
    Exit;
  end;
  case W.Job of
    mjBoxes:
      begin
        Old := '';
        if (Box >= 0) and (Box <= High(Boxes)) then Old := Boxes[Box].Id;
        Boxes := nil;
        { the ones with a role first, in the order people know }
        for K := 1 to Ord(High(TBoxRole)) + 1 do
          for I := 0 to J['mailboxes'].Count - 1 do
          begin
            X := J['mailboxes'].At(I);
            B.Id := X['id'].S; B.Name := OneLine(X['name'].S);
            B.Role := RoleOf(X['role'].S, B.Name);
            B.Total := X['total'].Int(-1); B.Unread := X['unread'].Int(-1);
            if Ord(B.Role) <> K mod (Ord(High(TBoxRole)) + 1) then Continue;
            SetLength(Boxes, Length(Boxes) + 1);
            Boxes[High(Boxes)] := B;
          end;
        Pop;
        N := -1;
        for I := 0 to High(Boxes) do if Boxes[I].Id = Old then N := I;
        if N >= 0 then Box := N
        else if Boxes <> nil then OpenBox(0)
        else Error := 'This account has no mailboxes';
        if GoId <> '' then GoNow;
        Exit;
      end;
    mjList, mjMore: Pages(J, W.Job = mjList);
    mjRead:
      begin
        H := J['headers'];
        Msg := Default(TMailMsg);
        Msg.Id := J['id'].S; Msg.Box := W.Arg;
        Msg.Subject := OneLine(H['subject'].S);
        Msg.From := Addresses(H['from']); Msg.To_ := Addresses(H['to']); Msg.Cc := Addresses(H['cc']);
        Msg.ReplyTo := Addresses(H['replyTo']); Msg.Bcc := Addresses(H['bcc']);
        Msg.ReplyIds := MsgIds(H['inReplyTo']); Msg.Refs := MsgIds(H['references']);
        Msg.Time := IsoTime(H['date'].S);
        Msg.Text := J['text'].S; Msg.Html := J['html'].S;
        for I := 0 to J['parts'].Count - 1 do
        begin
          X := J['parts'].At(I);
          if X['role'].S = 'body' then Continue;
          { pictures that belong to the layout are not files anybody has sent }
          if (X['role'].S <> 'attachment') and (X['filename'].Kind <> 's') then Continue;
          N := Length(Msg.Files);
          SetLength(Msg.Files, N + 1);
          Msg.Files[N].Id := X['id'].S;
          Msg.Files[N].Name := OneLine(X['filename'].S);
          if Msg.Files[N].Name = '' then Msg.Files[N].Name := X['mime'].S;
          Msg.Files[N].Size := X['size'].Int(0);
        end;
        HasMsg := True; Opened := True;
        PageCols := 0; Page := Default(TWebPage);
        I := Row(Msg.Id);
        if (I >= 0) and not Rows[I].Seen then
        begin
          Rows[I].Seen := True;
          if (Box >= 0) and (Boxes[Box].Unread > 0) then Dec(Boxes[Box].Unread);
        end;
      end;
    mjMove, mjDelete, mjFlag:
      begin
        if J['errors'].Count > 0 then Error := Reason(J['errors'].At(0))
        else Note := W.Note;
      end;
    mjSave:
      begin
        N := J['attachments'].Count;
        if N = 1 then Note := 'Saved ' + OneLine(NameOf(StringReplace(J['attachments'].At(0)['path'].S, '/', Sep, [rfReplaceAll]))) + ' in ' + W.Arg
        else if N = 0 then Error := 'This message has no files'
        else Note := 'Saved ' + IntToStr(N) + ' files in ' + W.Arg;
      end;
    mjFetch:
      begin
        N := J['attachments'].Count;
        if IntToStr(N) <> W.Arg then begin Fail('The files of the first message could not be fetched, so nothing was sent'); Exit end;
        { they go into the message that comes next }
        for I := 0 to N - 1 do
          if Q[1].Job = mjBuild then begin Add_(Q[1].Argv, '--attach'); Add_(Q[1].Argv, J['attachments'].At(I)['path'].S) end
          else Q[1].Line := Q[1].Line + ' --attach ' + Arg(J['attachments'].At(I)['path'].S);
      end;
    mjSend, mjKeep:
      begin
        if (J['errors'].Count > 0) then
          { it has gone out, only the copy has not been kept }
          Error := 'Sent, but not everything went well: ' + Reason(J['errors'].At(0))
        else Note := W.Note;
        SentOk := True;
        if W.After <> '' then
        begin
          Push(mjDelete, 'message delete ' + Arg(W.After) + ' -m ' + Arg(W.AfterBox), '', '');
          if (Box >= 0) and (Boxes[Box].Id = W.AfterBox) then DropRows(Lst_([W.After]));
          if HasMsg and (Msg.Id = W.After) and (Msg.Box = W.AfterBox) then begin HasMsg := False; Msg := Default(TMailMsg) end;
        end;
        { a list that it belongs in }
        if (Box >= 0) and (Boxes[Box].Role in [brDrafts, brSent]) then List;
        if (W.Arg <> '') and (Row(W.Arg) >= 0) then Rows[Row(W.Arg)].Answered := True;
      end;
  end;
  Pop;
  if (W.Job in [mjMove, mjDelete, mjSend, mjKeep]) and (Q = nil) then Push(mjBoxes, 'mailbox list --counts', '', '');
end;

function TMail.Tick: Boolean;
var
  J: TJson;
  I, K: Integer;
  L: AnsiString;
begin
  Result := False;
  if (Listing <> nil) and Listing.Done then
  begin
    J := ParseJson(Listing.Out_);
    for I := 0 to J['accounts'].Count - 1 do
    begin
      L := J['accounts'].At(I)['name'].S;
      K := High(Accounts);
      while (K >= 0) and (Accounts[K].Id <> L) do Dec(K);
      if (K >= 0) or (L = '') then Continue;
      SetLength(Accounts, Length(Accounts) + 1);
      Accounts[High(Accounts)].Id := L; Accounts[High(Accounts)].Email := L;
    end;
    J.Free;
    FreeAndNil(Listing);
    Known := True;
    Result := True;
  end;
  if (Lay <> nil) and Lay.Done then
  begin
    if Lay.ExitCode = 0 then Page := ParseWeb(Lay.Out_);
    { a page that ELinks has no text for still has the words of the message }
    if Page.Lines = nil then Page := TextPage(Msg.Text, PageCols);
    EndLay;
    Result := True;
  end;
  if Secret.P <> nil then
  begin
    if Secret.Busy then Exit;
    Result := True;
  end;
  if Secret.Failed then
  begin
    Secret.Failed := False;
    Error := 'The password store of this system did not take the password. dn asks for it again next time.';
    Result := True;
  end;
  if (Acc < 0) or (Q = nil) or AskPassword then Exit;
  if Q[0].Job = mjBuild then
  begin
    I := Length(Q);
    BuildTick;
    Exit(Length(Q) <> I);
  end;
  if (Password = '') and NeedsPassword(Accounts[Acc]) then
  begin
    Password := Secret.Value;
    Secret.Value := '';
    if Password = '' then begin AskPassword := True; Exit(True) end;
  end;
  if Proc = nil then
  begin
    StartSession;
    if Proc = nil then Exit(True);
  end;
  if not Sent then
  begin
    Sent := True;
    SentAt := NowMs;
    Proc.Send(Q[0].Line + #10);
  end;
  I := 0;
  if Proc.Done then I := -1;
  repeat
    K := Pos(#10, Proc.Out_);
    if K = 0 then Break;
    L := Trim(Copy(Proc.Out_, 1, K - 1));
    System.Delete(Proc.Out_, 1, K);
    if (L = '') or (L[1] <> '{') then Continue;
    HeardAt := NowMs;
    J := ParseJson(L);
    Answer(J);
    J.Free;
    Exit(True);
  until False;
  if I < 0 then
  begin
    { it has ended by itself }
    L := Trim(Proc.Err_);
    if L = '' then L := 'code ' + IntToStr(Proc.ExitCode);
    FreeAndNil(Proc);
    if not Q[0].Again and (Q[0].Job in [mjBoxes, mjList, mjMore, mjRead]) then begin Q[0].Again := True; Sent := False end
    else Fail('Himalaya has stopped: ' + OneLine(L));
    Exit(True);
  end;
  { sending a large file may take its time }
  if (NowMs - SentAt > 90000) and not (Q[0].Job in [mjSend, mjKeep, mjSave]) then
  begin
    FreeAndNil(Proc);
    Fail('The mail server does not answer');
    Result := True;
  end;
end;

{ ===== what the user does =============================================== }

function TMail.RoleBox(R: TBoxRole): Integer;
begin
  for Result := 0 to High(Boxes) do if Boxes[Result].Role = R then Exit;
  Result := -1;
end;

function TMail.BoxTitle(I: Integer): AnsiString;
begin
  if (I < 0) or (I > High(Boxes)) then Exit('');
  Result := Boxes[I].Name;
  if Boxes[I].Role = brInbox then Result := 'Inbox';
end;

function TMail.Row(const Id: AnsiString): Integer;
begin
  for Result := 0 to High(Rows) do if Rows[Result].Id = Id then Exit;
  Result := -1;
end;

function TMail.ListLine: AnsiString;
begin
  if Query = '' then Result := 'envelope list' else Result := 'envelope search';
  Result := Result + ' -m ' + Arg(Boxes[Box].Id) + ' -s ' + IntToStr(PageSize) + ' --has-attachment';
end;

procedure TMail.OpenBox(I: Integer);
begin
  if (I < 0) or (I > High(Boxes)) then Exit;
  Leave_;
  if I <> Box then begin Rows := nil; Total := 0; Next_ := ''; Query := '' end;
  Box := I;
  List;
end;

procedure TMail.List;
var
  L: AnsiString;
begin
  L := ListLine;
  if Query <> '' then L := L + ' --sort newest-first -- ' + Arg(Query);
  if not Working(mjList) then Push(mjList, L, '', '');
end;

procedure TMail.Refresh;
begin
  if (Box < 0) or (Box > High(Boxes)) then
  begin
    if (Acc >= 0) and not Working(mjBoxes) then Push(mjBoxes, 'mailbox list --counts', '', '');
    Exit;
  end;
  List;
  if not Working(mjBoxes) then Push(mjBoxes, 'mailbox list --counts', '', '');
end;

function TMail.HasMore: Boolean;
begin
  Result := Next_ <> '';
end;

procedure TMail.More;
var
  L: AnsiString;
begin
  if (Next_ = '') or Working(mjMore) or Working(mjList) then Exit;
  L := ListLine + ' --page-token ' + Arg(Next_);
  if Query <> '' then L := L + ' --sort newest-first -- ' + Arg(Query);
  Push(mjMore, L, '', '');
end;

procedure TMail.Find(const S: AnsiString);
begin
  if Box < 0 then Exit;
  Leave_;
  Query := Trim(S);
  Rows := nil; Total := 0; Next_ := '';
  List;
end;

procedure TMail.GoNow;
var
  I: Integer;
  Id: AnsiString;
begin
  Id := GoId; GoId := '';
  for I := 0 to High(Boxes) do
    if Boxes[I].Id = GoBox then
    begin
      if I <> Box then OpenBox(I);
      Read(Id);
      Exit;
    end;
end;

procedure TMail.Show_(const Account, ABox, AId: AnsiString);
var
  I: Integer;
begin
  GoBox := ABox; GoId := AId;
  if (Acc >= 0) and (Accounts[Acc].Id = Account) then begin if Boxes <> nil then GoNow; Exit end;
  { one that is not open yet is opened by whoever shows it, and then this is remembered }
  if Acc < 0 then Exit;
  for I := 0 to High(Accounts) do if Accounts[I].Id = Account then begin Open(I); Exit end;
  GoId := '';
end;

procedure TMail.Read(const Id: AnsiString);
var
  I: Integer;
begin
  { only the last one asked for matters }
  for I := High(Q) downto Ord(Sent) do if Q[I].Job = mjRead then Delete(Q, I, 1);
  Push(mjRead, 'message read ' + Arg(Id) + ' -m ' + Arg(Boxes[Box].Id) + ' --seen', Boxes[Box].Id, '');
end;

procedure TMail.EndLay;
begin
  FreeAndNil(Lay);
end;

procedure TMail.Layout(Cols: Integer);
var
  A: TStrings_;
begin
  if not HasMsg or (Cols = PageCols) then Exit;
  PageCols := Cols;
  EndLay;
  if (Trim(Msg.Html) = '') or (ToolPath(tlWeb) = '') then begin Page := TextPage(Msg.Text, Cols); Exit end;
  Lay := TProc.Create;
  { over its standard input: a message is not left on the disk }
  A := WebReadArgs('file:///dev/stdin', Cols);
  Insert('-force-html', A, 0);
  { the text was decoded already, whatever the page says about itself }
  Insert('set document.codepage.assume = "utf-8"', A, 0); Insert('-eval', A, 0);
  Insert('set document.codepage.force_assumed = 1', A, 0); Insert('-eval', A, 0);
  if not ToolStart(Lay, tlWeb, A, RunDir, CleanText(Msg.Html)) then
  begin
    EndLay;
    Page := TextPage(Msg.Text, Cols);
  end;
end;

function TMail.Ids(const L: TStrings_): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(L) do Result := Result + ' ' + Arg(L[I]);
end;

function Many(const L: TStrings_): AnsiString;
begin
  if Length(L) = 1 then Result := '1 message' else Result := IntToStr(Length(L)) + ' messages';
end;

procedure TMail.DropRows(const L: TStrings_);
var
  I, K: Integer;
begin
  for K := 0 to High(L) do
  begin
    I := Row(L[K]);
    if I < 0 then Continue;
    Delete(Rows, I, 1);
    if Total > 0 then Dec(Total);
  end;
end;

procedure TMail.SetFlag(const L: TStrings_; const Flag: AnsiString; On_: Boolean);
var
  I, K: Integer;
  W: AnsiString;
begin
  if (L = nil) or (Box < 0) then Exit;
  for K := 0 to High(L) do
  begin
    I := Row(L[K]);
    if I < 0 then Continue;
    if Flag = 'flagged' then Rows[I].Flagged := On_
    else if Flag = 'seen' then
    begin
      if (Rows[I].Seen <> On_) and (Boxes[Box].Unread >= 0) then
        if On_ then Dec(Boxes[Box].Unread) else Inc(Boxes[Box].Unread);
      Rows[I].Seen := On_;
    end;
  end;
  if On_ then W := 'add' else W := 'remove';
  Push(mjFlag, 'flag ' + W + Ids(L) + ' -m ' + Arg(Boxes[Box].Id) + ' --flag ' + Flag, '', '');
end;

procedure TMail.Move(const L: TStrings_; ToBox: Integer);
begin
  if (L = nil) or (Box < 0) or (ToBox < 0) or (ToBox > High(Boxes)) or (ToBox = Box) then Exit;
  Push(mjMove, 'message move' + Ids(L) + ' -f ' + Arg(Boxes[Box].Id) + ' -t ' + Arg(Boxes[ToBox].Id), '',
       'Moved ' + Many(L) + ' to ' + BoxTitle(ToBox));
  DropRows(L);
end;

procedure TMail.Delete_(const L: TStrings_);
begin
  if (L = nil) or (Box < 0) then Exit;
  Push(mjDelete, 'message delete' + Ids(L) + ' -m ' + Arg(Boxes[Box].Id), '', 'Moved ' + Many(L) + ' to the trash');
  DropRows(L);
end;

procedure TMail.SaveFiles(const Id, Part, Dir: AnsiString);
var
  L: AnsiString;
begin
  if Box < 0 then Exit;
  L := 'attachment download ' + Arg(Id);
  if Part <> '' then L := L + ' ' + Arg(Part);
  Push(mjSave, L + ' -m ' + Arg(Boxes[Box].Id) + ' --dir ' + Arg(Dir), Dir, '');
end;

function TMail.CanSend: Boolean;
begin
  Result := (Acc >= 0) and (not Accounts[Acc].Own or (Trim(Accounts[Acc].Outgoing) <> ''));
end;

{ Splits "Name <a@b>, c@d" at the commas that are not inside a name }
function SplitList(const S: AnsiString): TStrings_;
var
  I, A: Integer;
  Quoted, Angle: Boolean;
begin
  Result := nil;
  Quoted := False; Angle := False;
  A := 1; I := 1;
  while I <= Length(S) + 1 do
  begin
    if (I > Length(S)) or ((S[I] in [',', ';']) and not Quoted and not Angle) then
    begin
      if Trim(Copy(S, A, I - A)) <> '' then Add_(Result, Trim(Copy(S, A, I - A)));
      A := I + 1;
    end
    else case S[I] of
      '\': if Quoted then Inc(I);
      '"': Quoted := not Quoted;
      '<': if not Quoted then Angle := True;
      '>': if not Quoted then Angle := False;
    end;
    Inc(I);
  end;
end;

{ a@b of "Name <a@b>" }
function Bare(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := Trim(S);
  I := Length(Result);
  if (I = 0) or (Result[I] <> '>') then Exit;
  while (I > 0) and (Result[I] <> '<') do Dec(I);
  Result := Trim(Copy(Result, I + 1, Length(Result) - I - 1));
end;

function TMail.DraftProblem(const D: TDraft): AnsiString;
var
  L: TStrings_;
  I, K, At_: Integer;
  X: AnsiString;
  E: TEntry;
begin
  Result := '';
  L := SplitList(D.To_ + ',' + D.Cc + ',' + D.Bcc);
  if L = nil then Exit('Type who it is for.');
  for I := 0 to High(L) do
  begin
    X := Bare(L[I]);
    At_ := Pos('@', X);
    if (At_ < 2) or (At_ = Length(X)) then Exit(L[I] + ' is not a mail address.');
    for K := 1 to Length(X) do if X[K] in [#0..' ', '<', '>', '"', '(', ')'] then Exit(L[I] + ' is not a mail address.');
  end;
  for I := 0 to High(D.Files) do
    if not dngfs.Stat(D.Files[I], E, True) or E.IsDir then Exit(D.Files[I] + ' is not a file.');
end;

{ In the language of the words around it, whatever this computer speaks }
function LongDate(T: TDateTime): AnsiString;
const
  Months: array[1..12] of AnsiString = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
                                        'September', 'October', 'November', 'December');
var
  Y, M, D: Word;
begin
  DecodeDate(T, Y, M, D);
  Result := IntToStr(D) + ' ' + Months[M] + ' ' + IntToStr(Y) + ' at ' + FormatDateTime('hh":"nn', T);
end;

function TMail.Draft(Kind: TDraftKind): TDraft;
var
  I: Integer;
  L: TStrings_;
  Q_, Me, Seen: AnsiString;

  function Short(const S, Pre: AnsiString): AnsiString;
  begin
    Result := S;
    if Pos(LowerCase(Pre), LowerCase(S)) <> 1 then Result := Trim(Pre + ' ' + S);
  end;

  { the words of the message, also when it is only a page }
  function Words: AnsiString;
  var
    K: Integer;
  begin
    Result := CleanText(Msg.Text);
    if Trim(Result) <> '' then Exit;
    Result := '';
    for K := 0 to High(Page.Lines) do Result := Result + TrimRight(Page.Lines[K].Text) + #10;
  end;

begin
  Result := Default(TDraft);
  Result.Kind := Kind;
  if (Kind = dkNew) or not HasMsg then begin Result.Kind := dkNew; Exit end;
  Result.SrcId := Msg.Id; Result.SrcBox := Msg.Box;
  Result.OldAll := True;
  if Kind in [dkForward, dkDraft] then
  begin
    SetLength(Result.Old, Length(Msg.Files));
    for I := 0 to High(Msg.Files) do Result.Old[I] := Msg.Files[I];
  end;
  Q_ := TrimRight(Words);
  case Kind of
    dkReply, dkReplyAll:
      begin
        Result.Subject := Short(Msg.Subject, 'Re:');
        Result.To_ := Msg.ReplyTo;
        if Result.To_ = '' then Result.To_ := Msg.From;
        Me := LowerCase(Accounts[Acc].Email);
        { an answer to what one has sent oneself goes to the same people }
        if LowerCase(Bare(Result.To_)) = Me then Result.To_ := Msg.To_;
        if Kind = dkReplyAll then
        begin
          Seen := ',' + Me + ',';
          L := SplitList(Result.To_);
          for I := 0 to High(L) do Seen := Seen + LowerCase(Bare(L[I])) + ',';
          L := SplitList(Msg.To_ + ',' + Msg.Cc);
          for I := 0 to High(L) do
            if Pos(',' + LowerCase(Bare(L[I])) + ',', Seen) = 0 then
            begin
              Seen := Seen + LowerCase(Bare(L[I])) + ',';
              if Result.Cc <> '' then Result.Cc := Result.Cc + ', ';
              Result.Cc := Result.Cc + L[I];
            end;
        end;
        L := SplitList(Msg.From);
        if L = nil then L := Lst_(['']);
        Me := L[0];
        if Pos('<', Me) > 2 then Me := StringReplace(Trim(Copy(Me, 1, Pos('<', Me) - 1)), '"', '', [rfReplaceAll]);
        Result.Body := #10#10;
        if Msg.Time > 0 then Result.Body := Result.Body + 'On ' + LongDate(Msg.Time) + ' ' + Me + ' wrote:'#10
        else Result.Body := Result.Body + Me + ' wrote:'#10;
        Result.Body := Result.Body + '> ' + StringReplace(Q_, #10, #10'> ', [rfReplaceAll]) + #10;
        Result.Body := StringReplace(Result.Body, #10'> >', #10'>>', [rfReplaceAll]);
      end;
    dkForward:
      begin
        Result.Subject := Short(Msg.Subject, 'Fwd:');
        Result.Body := #10#10'---------- Forwarded message ----------'#10'From: ' + Msg.From + #10;
        if Msg.Time > 0 then Result.Body := Result.Body + 'Date: ' + LongDate(Msg.Time) + #10;
        Result.Body := Result.Body + 'Subject: ' + Msg.Subject + #10'To: ' + Msg.To_ + #10#10 + Q_ + #10;
      end;
    dkDraft:
      begin
        Result.Subject := Msg.Subject;
        Result.To_ := Msg.To_; Result.Cc := Msg.Cc; Result.Bcc := Msg.Bcc;
        Result.ReplyIds := Msg.ReplyIds; Result.Refs := Msg.Refs;
        Result.Body := Q_ + #10;
      end;
  end;
end;

const
  DraftHead: array[0..12] of AnsiString = ('To', 'Cc', 'Bcc', 'Subject', 'In-Reply-To', 'References', 'X-Message', 'X-Box', 'X-File',
                                           'X-Account', 'X-Kind', 'X-Whole', 'X-Part');

function DraftText(const D: TDraft; const Account: AnsiString): RawByteString;
var
  I: Integer;

  procedure Put(H: Integer; const V: AnsiString);
  begin
    if V <> '' then Result := Result + DraftHead[H] + ': ' + StringReplace(StringReplace(V, #13, ' ', [rfReplaceAll]), #10, ' ', [rfReplaceAll]) + #10;
  end;

begin
  Result := '';
  Put(0, D.To_); Put(1, D.Cc); Put(2, D.Bcc); Put(3, D.Subject); Put(4, D.ReplyIds); Put(5, D.Refs);
  Put(6, D.SrcId); Put(7, D.SrcBox);
  Put(9, Account); Put(10, IntToStr(Ord(D.Kind)));
  if D.OldAll then Put(11, '1');
  for I := 0 to High(D.Old) do Put(12, IntToStr(D.Old[I].Size) + '|' + D.Old[I].Id + '|' + D.Old[I].Name);
  for I := 0 to High(D.Files) do Put(8, D.Files[I]);
  Result := Result + #10 + D.Body;
end;

function TextDraft(S: RawByteString; out Account: AnsiString): TDraft;
var
  P, I: Integer;
  L, V: AnsiString;
begin
  Result := Default(TDraft);
  Account := '';
  while S <> '' do
  begin
    P := Pos(#10, S);
    if P = 0 then P := Length(S) + 1;
    L := Copy(S, 1, P - 1);
    Delete(S, 1, P);
    if L = '' then Break;
    P := Pos(': ', L);
    V := Copy(L, P + 2, MaxInt);
    I := High(DraftHead);
    while (I >= 0) and (DraftHead[I] <> Copy(L, 1, P - 1)) do Dec(I);
    case I of
      0: Result.To_ := V;
      1: Result.Cc := V;
      2: Result.Bcc := V;
      3: Result.Subject := V;
      4: Result.ReplyIds := V;
      5: Result.Refs := V;
      6: Result.SrcId := V;
      7: Result.SrcBox := V;
      8: if Exists(V) then begin SetLength(Result.Files, Length(Result.Files) + 1); Result.Files[High(Result.Files)] := V end;
      9: Account := V;
      10: if (Length(V) = 1) and (Ord(V[1]) - 48 in [0..Ord(High(TDraftKind))]) then Result.Kind := TDraftKind(Ord(V[1]) - 48);
      11: Result.OldAll := True;
      12:
        begin
          SetLength(Result.Old, Length(Result.Old) + 1);
          with Result.Old[High(Result.Old)] do
          begin
            P := Pos('|', V); Size := StrToInt64Def(Copy(V, 1, P - 1), 0); Delete(V, 1, P);
            P := Pos('|', V); Id := Copy(V, 1, P - 1); Name := Copy(V, P + 1, MaxInt);
          end;
        end;
    end;
  end;
  Result.Body := S;
end;

function Receivers(const D: TDraft): AnsiString;
var
  L: TStrings_;
begin
  L := SplitList(D.To_ + ',' + D.Cc + ',' + D.Bcc);
  Result := '';
  if L <> nil then Result := OneLine(L[0]);
  if Length(L) > 1 then Result := Result + ' and ' + IntToStr(Length(L) - 1) + ' more';
end;

procedure TMail.Send(const D: TDraft; Keep: Boolean);
var
  L, F, Dir, Raw, H, Box_, Copy_: AnsiString;
  I: Integer;
  A: TStrings_;

  procedure Each(const Opt, List_: AnsiString);
  var
    K: Integer;
    T: TStrings_;
  begin
    T := SplitList(List_);
    for K := 0 to High(T) do begin Add_(A, Opt); Add_(A, T[K]) end;
  end;

begin
  SentOk := False; SendBad := '';
  if Keep and (RoleBox(brDrafts) < 0) then begin SendBad := 'This account has no mailbox for drafts'; Exit end;
  { everything that is needed for it is in one folder, which goes with the last step }
  Dir := Temp('');
  F := JoinPath(Dir, 'body.txt'); Raw := '';
  if not MakeDirs(Dir) or not SaveBytes(F, D.Body) then
  begin SendBad := 'The text could not be handed over: ' + LastErr; Gone(Dir); Exit end;
{$IFDEF UNIX}
  fpChmod(Dir, &700);
{$ENDIF}
  A := nil;
  Each('--to', D.To_); Each('--cc', D.Cc); Each('--bcc', D.Bcc);
  Add_(A, '--subject'); Add_(A, OneLine(D.Subject));
  Add_(A, '--body-file'); Add_(A, F);
  for I := 0 to High(D.Files) do begin Add_(A, '--attach'); Add_(A, D.Files[I]) end;
  { a forwarded message brings its files itself, as long as it is all of them }
  if (D.Old <> nil) and ((D.Kind = dkDraft) or not D.OldAll) then
  begin
    L := 'attachment download ' + Arg(D.SrcId);
    for I := 0 to High(D.Old) do L := L + ' ' + Arg(D.Old[I].Id);
    Push(mjFetch, L + ' -m ' + Arg(D.SrcBox) + ' --dir ' + Arg(JoinPath(Dir, 'files')), IntToStr(Length(D.Old)), '');
  end;
  if (D.Kind = dkDraft) and (D.ReplyIds <> '') then
  begin
    Raw := JoinPath(Dir, 'message.eml');
    H := 'In-Reply-To: ' + D.ReplyIds + #10;
    if D.Refs <> '' then H := H + 'References: ' + StringReplace(D.Refs, ' ', #10' ', [rfReplaceAll]) + #10;
    Push(mjBuild, H, Raw, '');
    Insert('compose', A, 0); Insert('message', A, 0);
    Q[High(Q)].Argv := A;
  end;
  if Raw <> '' then L := 'message send ' + Arg(Raw)
  else begin
    case D.Kind of
      dkReply, dkReplyAll: L := 'message reply ' + Arg(D.SrcId) + ' -m ' + Arg(D.SrcBox) + ' --posting-style none';
      dkForward: L := 'message forward ' + Arg(D.SrcId) + ' -m ' + Arg(D.SrcBox) + ' --posting-style none';
    else L := 'message compose';
    end;
    if (D.Kind = dkForward) and not D.OldAll then L := L + ' --no-attachments';
    for I := 0 to High(A) do
      if Copy(A[I], 1, 2) = '--' then L := L + ' ' + A[I] else L := L + ' ' + Arg(A[I]);
  end;
  if Keep then
  begin
    Box_ := Arg(Boxes[RoleBox(brDrafts)].Id);
    if Raw <> '' then L := 'message add ' + Arg(Raw) + ' -f seen -f draft -m ' + Box_ else L := L + ' --save ' + Box_;
    Push(mjKeep, L, '', 'Kept in ' + BoxTitle(RoleBox(brDrafts)), Dir);
  end
  else begin
    { Gmail keeps a copy by itself }
    if (RoleBox(brSent) >= 0) and (Pos('.gmail.com', LowerCase(Accounts[Acc].Outgoing)) = 0) then
      Copy_ := ' --save ' + Arg(Boxes[RoleBox(brSent)].Id)
    else Copy_ := ' --no-save';
    if Raw = '' then Copy_ := Copy_ + ' --send';
    Push(mjSend, L + Copy_, '', 'Sent to ' + Receivers(D), Dir);
    if D.Kind in [dkReply, dkReplyAll] then Q[High(Q)].Arg := D.SrcId;
  end;
  { the draft it began as is no longer needed, once this one is safe }
  if D.Kind = dkDraft then begin Q[High(Q)].After := D.SrcId; Q[High(Q)].AfterBox := D.SrcBox end;
end;

initialization
  Nothing := TJson.Create;
  Nothing.Kind := 'n';
finalization
  Nothing.Free;
end.
