{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - what language servers know of a program
//
//  What does not depend on how it is drawn: the editor of the window
//  (dnglsps.inc) and that of the terminal (LSPVIEW.PAS) use it with the same
//  keys. The tool `lsp` talks with the servers, see
//  tools/bundle/office/src/lsp.rs. There is one of it for all texts.
//
//  Lines count from 0, and columns are letters. LetterOf and ByteOf_ go
//  between them and the bytes of a line.
//
/////////////////////////////////////////////////////////////////////////}
unit dnglsp;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngwin, dngtool, dngspot;

type
  { What can be done, for the menu and the keys }
  TLspAct = (laNone, laComplete, laHover, laDef, laBack, laUses, laType, laImpl, laFind, laNext, laList, laFix, laRename, laFormat, laStart, laStop);

  TLspSpot = record Path: AnsiString; Y, X, Y1, X1: Integer; Text, Kind: AnsiString end;
  TLspSpots = array of TLspSpot;

  TLspItem = record Num: Integer; Name, Kind, Detail: AnsiString end;
  TLspItems = array of TLspItem;

  { From Y, X to Y1, X1 becomes Text. They come from the end of a file to its beginning }
  TLspEdit = record Path: AnsiString; Y, X, Y1, X1: Integer; Text: AnsiString end;
  TLspEdits = array of TLspEdit;

  { Grade: 1 an error, 2 a warning, 3 a remark, 4 a hint }
  TLspWrong = record Y, X, Y1, X1, Grade: Integer; Source, Text: AnsiString end;
  TLspWrongs = array of TLspWrong;

  { lsNew: nobody has been asked yet. lsAsk: there is a server, and the user has to agree. lsNone: there is none.
    lsOff: the user does not want it. lsOn: it knows the text }
  TLspState = (lsNew, lsAsk, lsNone, lsOff, lsOn);

  TLspText = class
    Path: AnsiString;
    State: TLspState;
    Name, Prog, Root: AnsiString;        { of the server }
    Why: AnsiString;                     { why there is none }
    Rev, SeenRev: Integer;               { what the server has; what was seen last, and when }
    SeenAt: QWord;
  end;

  TLspFile = record Path: AnsiString; W: TLspWrongs end;

  TLspWhat = (lwNothing, lwAbout, lwOpen, lwText, lwPlain, lwNews, lwAllow, lwAct, lwPick, lwPlan, lwApply);

  TLsp = class(TTalk)
  private
    Q: array of record What: TLspWhat; W: TStrings_; Act: TLspAct; Path: AnsiString end;
    Doing: TLspWhat;
    DoingAct: TLspAct;
    DoingPath: AnsiString;
    NewsAt: QWord;
    Hinted: TStrings_;                   { folders where a server was offered }
    procedure Ask(What: TLspWhat; const W: array of AnsiString; Act: TLspAct = laNone; const Path: AnsiString = '');
    procedure Came;
    procedure Failed;
    procedure News;
    function  Spots_: TLspSpots;
    function  Edits_: TLspEdits;
  public
    Texts: array of TLspText;
    Wrong: array of TLspFile;
    { what has come. The one who asked takes it, and sets Done to laNone }
    Done: TLspAct;
    DonePath: AnsiString;
    Spots: TLspSpots;
    Items: TLspItems;
    ItemsX: Integer;                     { the word that is completed begins here }
    Words: AnsiString;
    Fixes: TStrings_;
    { a change that has to be agreed to: Apply or Leave }
    Plan: array of record Path: AnsiString; Count: Integer end;
    PlanAct: TLspAct;
    { changes for the texts that are open, and files that were changed on the disk }
    Edits: TLspEdits;
    Written: TStrings_;
    Error, Say_: AnsiString;
    Work: AnsiString;                    { what a server is doing now, such as reading the project }
    WrongRev: Integer;                   { another number when something else is wrong }
    constructor Create;
    destructor Destroy; override;
    function  Tick: Boolean;
    function  Find(const Path: AnsiString): TLspText;
    { A text is on the screen, or it is gone }
    procedure Open_(const Path: AnsiString);
    procedure Close_(const Path: AnsiString);
    procedure Saved(const Path: AnsiString);
    { Has the text to be given now? Rev: a number that is another one after each change. Soon: somebody waits }
    function  Wants(const Path: AnsiString; Rev: Integer; Soon: Boolean = False): Boolean;
    procedure Give(const Path: AnsiString; Rev: Integer; const Text: AnsiString);
    procedure Allow(const Path: AnsiString; Yes: Boolean);
    { X: a letter. More: the name to look for, or the new one; of laFix: the end of what is chosen, "Y X" }
    procedure Do_(Act: TLspAct; const Path: AnsiString; Y, X: Integer; const More: AnsiString = '');
    procedure Pick(Num: Integer; const Path: AnsiString; Y, X: Integer);
    procedure TakeFix(I: Integer);
    procedure Apply;
    procedure Leave;                     { gives up what is asked }
    function  Asking: TLspAct;           { what the user waits for }
    function  Owes: Boolean;             { something is on its way, other than news }
    function  WrongIn(const Path: AnsiString): TLspWrongs;
    { The worst in this line, -1: nothing is wrong }
    function  WrongAt(const W: TLspWrongs; Y: Integer): Integer;
    { The next one behind this place, from the beginning again after the last }
    function  NextWrong(const Path: AnsiString; Y, X: Integer): Integer;
    procedure Counts(const Path: AnsiString; out Bad, Doubtful: Integer);
    { '' when it makes no sense now }
    function  ActTitle(A: TLspAct; const Path: AnsiString): AnsiString;
  end;

{ The one for all texts. Nil until a text is opened that may have a server }
function  LspOf: TLsp;
{ This dn can talk with servers, and it is wanted }
function  LspHere: Boolean;
procedure LspEnd;

{ How many letters are before this byte of a line, and the reverse }
function  LetterOf(const S: AnsiString; Bytes: Integer): Integer;
function  ByteOf_(const S: AnsiString; Letters: Integer): Integer;
{ Makes the changes to one file in L, its lines. First, Old: the lines that they were made in; New_: what these are now }
procedure LspChange(const E: TLspEdits; const Path: AnsiString; const L: TStrings_; Count: Integer; out First, Old: Integer; out New_: TStrings_);
{ Where a place of this file, a line and a letter, is after the changes }
procedure LspMove(const E: TLspEdits; const Path: AnsiString; var Y, X: Integer);
{ "The hull has a leak (boat)" }
function  WrongText(const W: TLspWrong): AnsiString;

var
  LspIni: AnsiString = '';               { the file with the settings }
  Lsp: TLsp = nil;

const
  LspKeys: array[TLspAct] of record K: Word; M: Byte end = (
    (K: 0; M: 0), (K: kkSpace; M: kmCtrl), (K: kkF12; M: kmAlt), (K: kkF12; M: 0), (K: kkLeft; M: kmAlt), (K: kkF12; M: kmShift), (K: 0; M: 0), (K: 0; M: 0),
    (K: 0; M: 0), (K: kkF8; M: kmAlt), (K: 0; M: 0), (K: kkEnter; M: kmAlt), (K: kkF6; M: kmShift), (K: Ord('F'); M: kmAlt + kmShift), (K: 0; M: 0), (K: 0; M: 0));

implementation

uses SysUtils, Math;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

function LspHere: Boolean;
begin
  Result := (ToolPath(tlLsp) <> '') and (GetEnvironmentVariable('DNR_LSP') <> 'off');
end;

function LspOf: TLsp;
begin
  if Lsp = nil then
  begin
    if LspIni = '' then LspIni := GetEnvironmentVariable('DNR_LSP');
    if LspIni = '' then LspIni := JoinPath(ConfigDir, 'lsp.ini');
    Lsp := TLsp.Create;
  end;
  Result := Lsp;
end;

procedure LspEnd;
begin
  FreeAndNil(Lsp);
end;

function LetterOf(const S: AnsiString; Bytes: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to Min(Bytes, Length(S)) do if Ord(S[I]) and $C0 <> $80 then Inc(Result);
end;

function ByteOf_(const S: AnsiString; Letters: Integer): Integer;
begin
  Result := 0;
  while (Result < Length(S)) and ((Letters > 0) or (Ord(S[Result + 1]) and $C0 = $80)) do
  begin
    if Ord(S[Result + 1]) and $C0 <> $80 then Dec(Letters);
    Inc(Result);
  end;
end;

procedure LspChange(const E: TLspEdits; const Path: AnsiString; const L: TStrings_; Count: Integer; out First, Old: Integer; out New_: TStrings_);
var
  I, K, N, Last, A, B, P: Integer;
  Head, Tail, S: AnsiString;
  M: TStrings_;
begin
  First := MaxInt; Last := -1; Old := 0; New_ := nil;
  for I := 0 to High(E) do
    if SameName(E[I].Path, Path) then begin First := Min(First, E[I].Y); Last := Max(Last, E[I].Y1) end;
  First := EnsureRange(First, 0, Count - 1); Last := Min(Last, Count - 1);
  if Last < First then begin First := 0; Exit end;
  Old := Last - First + 1;
  New_ := Copy(L, First, Old);
  for I := 0 to High(E) do
    if SameName(E[I].Path, Path) then
    begin
      A := EnsureRange(E[I].Y - First, 0, High(New_)); B := EnsureRange(E[I].Y1 - First, A, High(New_));
      Head := Copy(New_[A], 1, ByteOf_(New_[A], E[I].X));
      Tail := Copy(New_[B], ByteOf_(New_[B], E[I].X1) + 1, MaxInt);
      S := Head + E[I].Text + Tail;
      M := nil;
      repeat
        P := Pos(#10, S);
        if P = 0 then P := Length(S) + 1;
        Add_(M, Copy(S, 1, P - 1));
        if P > Length(S) then Break;
        System.Delete(S, 1, P);
        if S = '' then begin Add_(M, ''); Break end;
      until False;
      N := Length(M) - (B - A + 1);
      if N > 0 then
      begin
        K := High(New_);
        SetLength(New_, Length(New_) + N);
        while K > B do begin New_[K + N] := New_[K]; Dec(K) end;
      end
      else if N < 0 then
      begin
        for K := B + 1 to High(New_) do New_[K + N] := New_[K];
        SetLength(New_, Length(New_) + N);
      end;
      for K := 0 to High(M) do New_[A + K] := M[K];
    end;
end;

procedure LspMove(const E: TLspEdits; const Path: AnsiString; var Y, X: Integer);
var
  I, K, N, Last: Integer;
begin
  { they come from the end of the file to its beginning, so none moves one that comes later }
  for I := 0 to High(E) do
  begin
    if not SameName(E[I].Path, Path) then Continue;
    { it is behind this place }
    if (E[I].Y > Y) or (E[I].Y = Y) and (E[I].X > X) then Continue;
    N := 0; Last := 0;
    for K := 1 to Length(E[I].Text) do if E[I].Text[K] = #10 then begin Inc(N); Last := K end;
    K := LetterOf(E[I].Text, Length(E[I].Text)) - LetterOf(E[I].Text, Last);
    if N = 0 then Inc(K, E[I].X);
    if (E[I].Y1 > Y) or (E[I].Y1 = Y) and (E[I].X1 > X) then begin Y := E[I].Y + N; X := K end
    else begin
      if E[I].Y1 = Y then X := X - E[I].X1 + K;
      Y := Y + E[I].Y + N - E[I].Y1;
    end;
  end;
end;

function WrongText(const W: TLspWrong): AnsiString;
begin
  Result := W.Text;
  if W.Source <> '' then Result := Result + ' (' + W.Source + ')';
end;

{ ---- the talk ---- }

constructor TLsp.Create;
var
  W: TStrings_;
begin
  W := nil;
  Add_(W, LspIni);
  Open(tlLsp, W);
end;

destructor TLsp.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Texts) do Texts[I].Free;
  inherited Destroy;
end;

procedure TLsp.Ask(What: TLspWhat; const W: array of AnsiString; Act: TLspAct; const Path: AnsiString);
var
  I: Integer;
begin
  SetLength(Q, Length(Q) + 1);
  Q[High(Q)].What := What;
  Q[High(Q)].Act := Act;
  Q[High(Q)].Path := Path;
  SetLength(Q[High(Q)].W, Length(W));
  for I := 0 to High(W) do Q[High(Q)].W[I] := W[I];
end;

function TLsp.Find(const Path: AnsiString): TLspText;
var
  I: Integer;
begin
  for I := 0 to High(Texts) do if SameName(Texts[I].Path, Path) then Exit(Texts[I]);
  Result := nil;
end;

procedure TLsp.Open_(const Path: AnsiString);
var
  X: TLspText;
begin
  if Path = '' then Exit;
  X := Find(Path);
  if X <> nil then Exit;
  X := TLspText.Create;
  X.Path := Path; X.Rev := -1; X.SeenRev := -1;
  SetLength(Texts, Length(Texts) + 1); Texts[High(Texts)] := X;
  Ask(lwAbout, ['about', Path], laNone, Path);
end;

procedure TLsp.Close_(const Path: AnsiString);
var
  I, K, N: Integer;
begin
  for I := 0 to High(Texts) do
    if SameName(Texts[I].Path, Path) then
    begin
      { what was still to be asked about it }
      N := 0;
      for K := 0 to High(Q) do if not SameName(Q[K].Path, Path) then begin Q[N] := Q[K]; Inc(N) end;
      SetLength(Q, N);
      if Texts[I].State = lsOn then Ask(lwPlain, ['close', Path]);
      Texts[I].Free;
      for K := I to High(Texts) - 1 do Texts[K] := Texts[K + 1];
      SetLength(Texts, Length(Texts) - 1);
      Exit;
    end;
end;

procedure TLsp.Saved(const Path: AnsiString);
var
  X: TLspText;
begin
  X := Find(Path);
  if (X <> nil) and (X.State = lsOn) then Ask(lwPlain, ['saved', Path], laNone, Path);
end;

function TLsp.Wants(const Path: AnsiString; Rev: Integer; Soon: Boolean): Boolean;
var
  X: TLspText;
begin
  X := Find(Path);
  Result := False;
  if (X = nil) or (X.State <> lsOn) or (X.Rev = Rev) then Exit;
  { who types on is not disturbed }
  if X.SeenRev <> Rev then begin X.SeenRev := Rev; X.SeenAt := NowMs end;
  Result := Soon or (X.Rev < 0) or (NowMs - X.SeenAt > 250);
end;

procedure TLsp.Give(const Path: AnsiString; Rev: Integer; const Text: AnsiString);
var
  X: TLspText;
begin
  X := Find(Path);
  if X = nil then Exit;
  if X.Rev < 0 then Ask(lwOpen, ['open', Path, Text], laNone, Path) else Ask(lwText, ['text', Path, Text], laNone, Path);
  X.Rev := Rev;
end;

procedure TLsp.Allow(const Path: AnsiString; Yes: Boolean);
const
  Answer: array[Boolean] of AnsiString = ('no', 'yes');
var
  X: TLspText;
  I: Integer;
  R: AnsiString;
begin
  X := Find(Path);
  if (X = nil) or (X.Root = '') then Exit;
  R := X.Root;
  Ask(lwAllow, ['allow', R, Answer[Yes]]);
  for I := 0 to High(Texts) do
    if SameName(Texts[I].Root, R) then
    begin
      if Yes then Texts[I].State := lsOn else Texts[I].State := lsOff;
      Texts[I].Rev := -1;
    end;
  if not Yes then begin Wrong := nil; Inc(WrongRev); Work := '' end;
end;

function TLsp.Asking: TLspAct;
var
  I: Integer;
begin
  Result := laNone;
  if Busy and (Doing in [lwAct, lwPick, lwPlan, lwApply]) then Exit(DoingAct);
  for I := 0 to High(Q) do if Q[I].What in [lwAct, lwPick, lwPlan, lwApply] then Exit(Q[I].Act);
end;

function TLsp.Owes: Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Q) do if Q[I].What <> lwNews then Exit(True);
  Result := Busy and (Doing <> lwNews);
end;

procedure TLsp.Leave;
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(Q) do if not (Q[I].What in [lwAct, lwPick, lwPlan, lwApply]) then begin Q[N] := Q[I]; Inc(N) end;
  SetLength(Q, N);
  if Busy and (Doing in [lwAct, lwPick, lwPlan]) then begin Stop_; Doing := lwNothing end;
  Done := laNone; Plan := nil;
end;

procedure TLsp.Do_(Act: TLspAct; const Path: AnsiString; Y, X: Integer; const More: AnsiString);
var
  A, B: AnsiString;
  P: Integer;
begin
  Leave;
  Error := '';
  Str(Y, A); Str(X, B);
  case Act of
    laComplete: Ask(lwAct, ['complete', Path, A, B], Act, Path);
    laHover: Ask(lwAct, ['hover', Path, A, B], Act, Path);
    laDef: Ask(lwAct, ['def', Path, A, B], Act, Path);
    laType: Ask(lwAct, ['type', Path, A, B], Act, Path);
    laImpl: Ask(lwAct, ['impl', Path, A, B], Act, Path);
    laUses: Ask(lwAct, ['uses', Path, A, B], Act, Path);
    laFind: Ask(lwAct, ['find', Path, More], Act, Path);
    laRename: Ask(lwPlan, ['rename', Path, A, B, More], Act, Path);
    laFix:
      begin
        P := Pos(' ', More);
        Ask(lwAct, ['fixes', Path, A, B, Copy(More, 1, P - 1), Copy(More, P + 1, 20)], Act, Path);
      end;
    { X: the width of a tab. More: "no" when tabs are written }
    laFormat: Ask(lwAct, ['format', Path, B, More], Act, Path);
  end;
end;

procedure TLsp.Pick(Num: Integer; const Path: AnsiString; Y, X: Integer);
begin
  Leave;
  Ask(lwPick, ['pick', IntToStr(Num), Path, IntToStr(Y), IntToStr(X)], laComplete, Path);
end;

procedure TLsp.TakeFix(I: Integer);
begin
  Leave;
  Ask(lwPlan, ['fix', IntToStr(I)], laFix);
end;

procedure TLsp.Apply;
var
  A: TLspAct;
begin
  A := PlanAct;
  Leave;
  Ask(lwApply, ['apply'], A);
end;

function TLsp.Spots_: TLspSpots;
var
  From, N: Integer;
  W: TStrings_;
begin
  Result := nil; N := 0; From := 1;
  while TakeRow(Body, From, W) do
    if Length(W) > 6 then
    begin
      if N > High(Result) then SetLength(Result, N * 2 + 16);
      Result[N].Path := W[0];
      Result[N].Y := StrToIntDef(W[1], 0); Result[N].X := StrToIntDef(W[2], 0);
      Result[N].Y1 := StrToIntDef(W[3], 0); Result[N].X1 := StrToIntDef(W[4], 0);
      Result[N].Text := W[5]; Result[N].Kind := W[6];
      Inc(N);
    end;
  SetLength(Result, N);
end;

function TLsp.Edits_: TLspEdits;
var
  From, N: Integer;
  W: TStrings_;
begin
  Result := nil; N := 0; From := 1;
  Written := nil;
  while TakeRow(Body, From, W) do
    if (Length(W) > 6) and (W[0] = 'e') then
    begin
      if N > High(Result) then SetLength(Result, N * 2 + 16);
      Result[N].Path := W[1];
      Result[N].Y := StrToIntDef(W[2], 0); Result[N].X := StrToIntDef(W[3], 0);
      Result[N].Y1 := StrToIntDef(W[4], 0); Result[N].X1 := StrToIntDef(W[5], 0);
      Result[N].Text := W[6];
      Inc(N);
    end
    else if (Length(W) > 1) and (W[0] = 'w') then Add_(Written, W[1]);
  SetLength(Result, N);
end;

procedure TLsp.News;
var
  From, I, K, N: Integer;
  W: TStrings_;
begin
  From := 1;
  while TakeRow(Body, From, W) do
    if (W[0] = 's') and (Length(W) > 4) then
    begin
      Work := '';
      case W[3] of
        'start': Work := W[1] + T(' is starting', ' запускается');
        'work': Work := W[1] + ': ' + W[4];
        'dead':
          begin
            Error := W[1] + T(' has ended', ' завершился');
            if W[4] <> '' then Error := Error + ': ' + W[4];
            for I := 0 to High(Texts) do
              if SameName(Texts[I].Root, W[2]) and (Texts[I].Name = W[1]) then begin Texts[I].State := lsNone; Texts[I].Why := Error end;
          end;
      end;
    end
    else if (W[0] = 'd') and (Length(W) > 2) then
    begin
      Inc(WrongRev);
      N := StrToIntDef(W[2], 0);
      I := 0;
      while (I <= High(Wrong)) and not SameName(Wrong[I].Path, W[1]) do Inc(I);
      if I > High(Wrong) then SetLength(Wrong, I + 1);
      Wrong[I].Path := W[1];
      Wrong[I].W := nil;
      SetLength(Wrong[I].W, N);
      for K := 0 to N - 1 do
      begin
        if not TakeRow(Body, From, W) or (Length(W) < 8) then begin SetLength(Wrong[I].W, K); Break end;
        with Wrong[I].W[K] do
        begin
          Y := StrToIntDef(W[1], 0); X := StrToIntDef(W[2], 0); Y1 := StrToIntDef(W[3], 0); X1 := StrToIntDef(W[4], 0);
          Grade := StrToIntDef(W[5], 1); Source := W[6]; Text := W[7];
        end;
      end;
      if Wrong[I].W = nil then
      begin
        for K := I to High(Wrong) - 1 do Wrong[K] := Wrong[K + 1];
        SetLength(Wrong, Length(Wrong) - 1);
      end;
    end;
end;

procedure TLsp.Came;
var
  W: TStrings_;
  From, N, I: Integer;
  X: TLspText;
begin
  From := 1;
  case Doing of
    lwAbout:
      begin
        X := Find(DoingPath);
        if (X = nil) or not TakeRow(Body, From, W) or (Length(W) < 5) then Exit;
        X.Name := W[0]; X.Prog := W[1]; X.Root := W[2];
        case W[3] of
          'yes': X.State := lsOn;
          'no': X.State := lsOff;
        else
          X.State := lsAsk;
          for I := 0 to High(Hinted) do if SameName(Hinted[I], X.Root) then Exit;
          Add_(Hinted, X.Root);
          Say_ := X.Name + T(' is on this computer and can help with ', ' есть на этом компьютере и поможет с ') + NameOf(X.Root) + T('. F12 starts it', '. F12 запустит его');
        end;
      end;
    lwNews: News;
    lwAct:
      begin
        Done := DoingAct; DonePath := DoingPath;
        case DoingAct of
          laComplete:
            begin
              Items := nil; N := 0;
              if TakeRow(Body, From, W) then ItemsX := StrToIntDef(W[0], 0);
              while TakeRow(Body, From, W) do
                if Length(W) > 3 then
                begin
                  if N > High(Items) then SetLength(Items, N * 2 + 32);
                  Items[N].Num := StrToIntDef(W[0], 0); Items[N].Name := W[1]; Items[N].Kind := W[2]; Items[N].Detail := W[3];
                  Inc(N);
                end;
              SetLength(Items, N);
            end;
          laHover:
            begin
              Words := Body;
              if Words = '' then begin Done := laNone; Say_ := T('Nothing is known of this', 'Об этом ничего не известно') end;
            end;
          laFix:
            begin
              Fixes := nil;
              while TakeRow(Body, From, W) do if Length(W) > 1 then Add_(Fixes, W[1]);
              if Fixes = nil then begin Done := laNone; Say_ := T('There is nothing to be done here', 'Здесь нечего исправить') end;
            end;
          laFormat:
            begin
              Edits := Edits_;
              if Edits = nil then begin Done := laNone; Say_ := T('It is well laid out already', 'Уже хорошо оформлено') end;
            end;
        else
          Spots := Spots_;
          if Spots = nil then begin Done := laNone; Say_ := T('Nothing was found', 'Ничего не найдено') end;
        end;
      end;
    lwPick: begin Edits := Edits_; Done := laComplete; DonePath := DoingPath; Items := nil end;
    lwPlan:
      begin
        Plan := nil;
        while TakeRow(Body, From, W) do
          if Length(W) > 1 then
          begin
            SetLength(Plan, Length(Plan) + 1);
            Plan[High(Plan)].Path := W[0]; Plan[High(Plan)].Count := StrToIntDef(W[1], 0);
          end;
        PlanAct := DoingAct;
        { what is wrong in one file and mended there needs no question }
        if (DoingAct = laFix) and (Length(Plan) = 1) and (Find(Plan[0].Path) <> nil) then Apply;
      end;
    lwApply:
      begin
        Edits := Edits_;
        Done := PlanAct; DonePath := '';
      end;
  end;
end;

procedure TLsp.Failed;
var
  X: TLspText;
  I: Integer;
begin
  X := Find(DoingPath);
  if Code = 'stopped' then Exit;
  if Code = 'tool' then
  begin
    { the tool has ended. It is started again with the next text }
    for I := 0 to High(Texts) do if Texts[I].State = lsOn then Texts[I].Rev := -1;
    Q := nil;
    if Doing <> lwAbout then begin Error := T('The language server tool has ended', 'Программа для языковых серверов завершилась'); if Why <> '' then Error := Error + ': ' + Why end
    else if X <> nil then X.State := lsNone;
    Exit;
  end;
  if Doing in [lwAbout, lwOpen] then
  begin
    if X = nil then Exit;
    X.State := lsNone;
    case Code of
      'off': X.State := lsOff;
      'ask': X.State := lsAsk;
      'missing': X.Why := T('No language server for this was found. dn looks for: ', 'Языковой сервер не найден. dn ищет: ') + Why;
      'unknown': X.Why := T('dn knows no language server for this kind of file. One can be named in ', 'dn не знает языкового сервера для таких файлов. Его можно указать в ') + LspIni;
    else begin X.Why := Why; Error := Why end;
    end;
    Exit;
  end;
  if Doing in [lwNews, lwText, lwPlain] then Exit;
  case Code of
    'cannot': Error := T('This language server cannot do that', 'Этот языковой сервер так не умеет');
    'late': Error := T('The language server does not answer', 'Языковой сервер не отвечает');
    'busy': Error := T('The language server is still reading the project. Try again', 'Языковой сервер ещё читает проект. Попробуйте ещё раз');
    'dead': Error := T('The language server has ended', 'Языковой сервер завершился');
    'nothing': Say_ := T('Nothing would change', 'Ничего не изменится');
    'closed': ;
  else Error := Why;
  end;
end;

function TLsp.Tick: Boolean;
var
  I: Integer;
  Any: Boolean;
begin
  Result := False;
  if Busy then
  begin
    Poll;
    if Busy then Exit;
    { nothing new does not have to be drawn }
    Result := (Doing <> lwNews) and not (Doing in [lwText, lwPlain]) or (Body <> '');
    if Good then Came else Failed;
    Doing := lwNothing;
  end;
  if (Q = nil) and (NowMs > NewsAt) then
  begin
    Any := False;
    for I := 0 to High(Texts) do if (Texts[I].State = lsOn) and (Texts[I].Rev >= 0) then Any := True;
    if Any then begin NewsAt := NowMs + 200; Ask(lwNews, ['news']) end;
  end;
  if (Q <> nil) and not Busy then
  begin
    Doing := Q[0].What; DoingAct := Q[0].Act; DoingPath := Q[0].Path;
    if not Send(Q[0].W) then begin Q := nil; Failed; Doing := lwNothing; Result := True end
    else System.Delete(Q, 0, 1);
  end;
end;

{ ---- what is wrong ---- }

function TLsp.WrongIn(const Path: AnsiString): TLspWrongs;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(Wrong) do if SameName(Wrong[I].Path, Path) then Exit(Wrong[I].W);
end;

function TLsp.WrongAt(const W: TLspWrongs; Y: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(W) do
    if (W[I].Y <= Y) and (W[I].Y1 >= Y) then
      if Result < 0 then Result := I
      else if (W[I].Grade < W[Result].Grade) or (W[I].Grade = W[Result].Grade) and (W[I].Y > W[Result].Y) then Result := I;
end;

function TLsp.NextWrong(const Path: AnsiString; Y, X: Integer): Integer;
var
  W: TLspWrongs;
  I: Integer;

  function Before(A, B: Integer): Boolean;
  begin
    Before := (W[A].Y < W[B].Y) or (W[A].Y = W[B].Y) and (W[A].X < W[B].X);
  end;

begin
  W := WrongIn(Path);
  Result := -1;
  for I := 0 to High(W) do
    if (W[I].Y > Y) or (W[I].Y = Y) and (W[I].X > X) then if (Result < 0) or Before(I, Result) then Result := I;
  if Result < 0 then for I := 0 to High(W) do if (Result < 0) or Before(I, Result) then Result := I;
end;

procedure TLsp.Counts(const Path: AnsiString; out Bad, Doubtful: Integer);
var
  W: TLspWrongs;
  I: Integer;
begin
  Bad := 0; Doubtful := 0;
  W := WrongIn(Path);
  for I := 0 to High(W) do if W[I].Grade = 1 then Inc(Bad) else if W[I].Grade = 2 then Inc(Doubtful);
end;

function TLsp.ActTitle(A: TLspAct; const Path: AnsiString): AnsiString;
var
  X: TLspText;
  Has: Boolean;
begin
  Result := '';
  X := Find(Path);
  if X = nil then Exit;
  { before there is a server the keys offer to start it }
  Has := X.State in [lsOn, lsAsk];
  case A of
    laComplete: if Has then Result := T('Complete the word', 'Дополнить слово');
    laHover: if Has then Result := T('What is this?', 'Что это?');
    laDef: if Has then Result := T('Go to where it is defined', 'Перейти к определению');
    laUses: if Has then Result := T('Where it is used', 'Где используется');
    laType: if Has then Result := T('Go to its type', 'Перейти к типу');
    laImpl: if Has then Result := T('Go to where it is implemented', 'Перейти к реализации');
    laFind: if Has then Result := T('Find a name in the project', 'Найти имя в проекте');
    laNext: if WrongIn(Path) <> nil then Result := T('Next problem', 'Следующая проблема');
    laList: if Wrong <> nil then Result := T('All problems', 'Все проблемы');
    laFix: if Has then Result := T('Mend or improve this', 'Исправить или улучшить');
    laRename: if Has then Result := T('Rename it everywhere', 'Переименовать везде');
    laFormat: if Has then Result := T('Lay out the text', 'Оформить текст');
    laStart: if X.State in [lsAsk, lsOff] then if X.Name <> '' then Result := T('Start ', 'Запустить ') + X.Name;
    laStop: if X.State = lsOn then Result := T('Do not use ', 'Не использовать ') + X.Name + T(' for ', ' для ') + NameOf(X.Root);
  end;
end;

finalization
  LspEnd;
end.
