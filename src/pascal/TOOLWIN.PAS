{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the windows of mail, PDF, tables, pictures,
//  music and the terminal
//
//  They are windows of the desktop like panels, editors and viewers: several
//  can be open, side by side or one behind the other, the list of windows has
//  them, and they are there again when dn starts the next time.
//
//  A window never goes away while something of it is running. Whoever wants
//  that says EndModal, and it happens when dn has nothing else to do.
//
/////////////////////////////////////////////////////////////////////////}
unit ToolWin;
{$MODE OBJFPC}{$H+}

interface

uses Objects, Drivers, Views, Dialogs;

type
  PToolWin = ^TToolWin;
  TToolWin = object(TDialog)
    Panel: PView;                        { where it was opened from; may be gone, see PanelHere }
    Closing, Missing, Told: Boolean;
    constructor Init;
    constructor Load(var S: TStream);
    destructor Done; virtual;
    procedure Store(var S: TStream); virtual;
    procedure Make; virtual;             { puts its views in }
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure EndModal(Command: Word); virtual;
    procedure Close; virtual;
    procedure SizeLimits(var Min, Max: TPoint); virtual;
    function  Valid(Command: Word): Boolean; virtual;
    procedure Named(const S: ShortString);
    { what each kind of window does }
    procedure Poll; virtual;             { whenever dn has nothing to do }
    function  MayGo(Quit: Boolean): Boolean; virtual;  { asks about what is not saved }
    procedure Bye; virtual;              { it is closing }
    function  Doc: AnsiString; virtual;  { what it shows, for the next start; '' = it does not come back }
    function  Place: LongInt; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

{ Puts it on the desktop }
procedure ShowTool(W: PToolWin; APanel: Pointer);
{ The window of this kind that shows this }
function  ToolWith(Kind: Pointer; const ADoc: AnsiString): PToolWin;
function  ToolOf(Kind: Pointer): PToolWin;
{ It is not one of these, or it wants to be there when dn starts the next time }
function  ToolKept(P: Pointer): Boolean;
function  PanelHere(P: Pointer): Boolean;
{ Opens a file, named as in a panel, in the viewer or the editor of dn }
procedure ShowPlain(const Name: ShortString; Edit: Boolean);
procedure ToolsIdle;
{ They want to be called now }
function  ToolsDue: Boolean;

implementation

uses Commands, DnApp, DnPlat;

var
  All: array of PToolWin;
  Inside: Integer = 0;                   { one of them is handling an event }
  Running: Boolean = False;
  Last: QWord = 0;

constructor TToolWin.Init;
var
  R: TRect;
begin
  Desktop^.GetExtent(R);
  inherited Init(R, '');
  Panel := nil; Closing := False; Missing := False; Told := False;
  Flags := wfMove or wfGrow or wfClose or wfZoom;
  GrowMode := gfGrowAll or gfGrowRel;
  Options := Options or ofTileable;
  { what Alt-Z makes of it }
  ZoomRect.Assign(Size.X div 10, Size.Y div 10, Size.X - Size.X div 10, Size.Y - Size.Y div 10);
  Make;
  SetLength(All, Length(All) + 1);
  All[High(All)] := @Self;
end;

procedure PutText(var S: TStream; T: AnsiString);
var
  N: LongInt;
begin
  N := Length(T);
  S.Write(N, SizeOf(N));
  if N > 0 then S.Write(T[1], N);
end;

function GetText(var S: TStream): AnsiString;
var
  N: LongInt;
begin
  Result := '';
  N := 0;
  S.Read(N, SizeOf(N));
  if (S.Status <> stOk) or (N <= 0) or (N > 65000) then Exit;
  SetLength(Result, N);
  S.Read(Result[1], N);
end;

constructor TToolWin.Load(var S: TStream);
var
  R, Z: TRect;
  D: AnsiString;
  P: LongInt;
begin
  Init;
  P := 0;
  S.Read(R, SizeOf(R)); S.Read(Z, SizeOf(Z));
  D := GetText(S);
  S.Read(P, SizeOf(P));
  if S.Status <> stOk then begin Missing := True; Exit end;
  Locate(R);
  ZoomRect := Z;
  if D = '' then Missing := True else Again(D, P);
end;

procedure TToolWin.Store(var S: TStream);
var
  R: TRect;
  P: LongInt;
begin
  GetBounds(R);
  P := Place;
  S.Write(R, SizeOf(R)); S.Write(ZoomRect, SizeOf(ZoomRect));
  if Closing then PutText(S, '') else PutText(S, Doc);
  S.Write(P, SizeOf(P));
end;

destructor TToolWin.Done;
var
  I, J: Integer;
begin
  { closed by the list of windows, or with all others. When dn ends there is nothing left to tidy }
  if not Told and not Missing and (Application^.EndState = 0) then begin Told := True; Bye end;
  for I := High(All) downto 0 do
    if All[I] = @Self then
    begin
      for J := I to High(All) - 1 do All[J] := All[J + 1];
      SetLength(All, Length(All) - 1);
    end;
  inherited Done;
end;

procedure TToolWin.Make; begin end;
procedure TToolWin.Poll; begin end;
procedure TToolWin.Bye; begin end;
function TToolWin.MayGo(Quit: Boolean): Boolean; begin Result := True end;
function TToolWin.Doc: AnsiString; begin Result := '' end;
function TToolWin.Place: LongInt; begin Result := 0 end;
procedure TToolWin.Again(const ADoc: AnsiString; APlace: LongInt); begin end;

procedure TToolWin.HandleEvent(var Event: TEvent);
begin
  if (Event.What = evCommand) and (Event.Command = cmGetName) then
  begin
    { for the list of windows }
    if Title <> nil then PString(Event.InfoPtr)^ := Copy(Title^, 2, Length(Title^) - 2);
    Exit;
  end;
  Inc(Inside);
  inherited HandleEvent(Event);
  Dec(Inside);
end;

procedure TToolWin.EndModal(Command: Word);
begin
  Closing := True;
end;

procedure TToolWin.Close;
begin
  Closing := True;
end;

procedure TToolWin.SizeLimits(var Min, Max: TPoint);
begin
  inherited SizeLimits(Min, Max);
  Min.X := 36; Min.Y := 9;
end;

function TToolWin.Valid(Command: Word): Boolean;
begin
  if Command = cmValid then Exit(not Missing);
  Result := inherited Valid(Command);
  if Result and ((Command = cmClose) or (Command = cmQuit)) then Result := MayGo(Command = cmQuit);
end;

procedure TToolWin.Named(const S: ShortString);
var
  T: ShortString;
begin
  T := ' ' + Copy(S, 1, 250) + ' ';
  if (Title <> nil) and (Title^ = T) then Exit;
  DisposeStr(Title);
  Title := NewStr(T);
  if Frame <> nil then Frame^.DrawView;
end;

procedure ShowTool(W: PToolWin; APanel: Pointer);
begin
  W^.Panel := PView(APanel);
  Application^.InsertWindow(W);
end;

function ToolWith(Kind: Pointer; const ADoc: AnsiString): PToolWin;
var
  I: Integer;
begin
  for I := 0 to High(All) do
    if (TypeOf(All[I]^) = Kind) and not All[I]^.Closing and (All[I]^.Doc = ADoc) then Exit(All[I]);
  Result := nil;
end;

function ToolOf(Kind: Pointer): PToolWin;
var
  I: Integer;
begin
  for I := 0 to High(All) do
    if (TypeOf(All[I]^) = Kind) and not All[I]^.Closing then Exit(All[I]);
  Result := nil;
end;

function ToolKept(P: Pointer): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(All) do
    if All[I] = P then Exit(not All[I]^.Closing and (All[I]^.Doc <> ''));
end;

function PanelHere(P: Pointer): Boolean;
begin
  Result := (P <> nil) and (Message(Desktop, evBroadcast, cmPanelHere, P) <> nil);
end;

var
  Plain: ShortString;

procedure ShowPlain(const Name: ShortString; Edit: Boolean);
var
  E: TEvent;
begin
  Plain := Name;
  E.What := evCommand;
  if Edit then E.Command := cmIntFileEdit else E.Command := cmIntFileView;
  E.InfoPtr := @Plain;
  Application^.PutEvent(E);
end;

function ToolsDue: Boolean;
begin
  Result := (All <> nil) and (PlatGetTickMs - Last >= 25);
end;

procedure ToolsIdle;
var
  I: Integer;
  W: PToolWin;
begin
  { a question that is open comes first, also one of theirs }
  if (All = nil) or Running or (TheTopView <> nil) then Exit;
  Running := True;
  Last := PlatGetTickMs;
  for I := High(All) downto 0 do
    if (I <= High(All)) and not All[I]^.Closing then All[I]^.Poll;
  if Inside = 0 then
    for I := High(All) downto 0 do
      if (I <= High(All)) and All[I]^.Closing then
      begin
        W := All[I];
        W^.Closing := False;
        if not W^.Valid(cmClose) then Continue;
        W^.Hide;
        W^.Told := True;
        W^.Bye;
        W^.Free;
      end;
  Running := False;
end;

end.
