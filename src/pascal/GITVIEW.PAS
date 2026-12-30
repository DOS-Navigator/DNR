{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - Git in the terminal interface: what has
//  changed, the history, branches
//
//  Ctrl-F8 opens it for the folder of the panel. The rows, the lines beside
//  them, the keys and the work are in dnggit.pas; the GUI draws the same in
//  dnggits.inc, so whatever changes here should change there too.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit GitView;
{$MODE OBJFPC}{$H+}

interface

{ AFP: the panel it was opened from, or nil }
procedure CM_Git(AFP: Pointer);
{ The history of the file under the cursor }
procedure CM_GitFile(AFP: Pointer);
{ A repository of a server, into a new folder of the panel }
procedure CM_Clone(AFP: Pointer);

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, Math, dngfs, dngwin, dnglay, dngtext, dngtool, dngspot, dngdiff, dnggit, Objects, Advance, DnHelp, Drivers, Views, Dialogs,
  DnApp, DnMessages, Commands, DnPlat, TagMeta, ToolWin, MailView, Drives, FlPanelX, DiffView;

const
  hsGitName = 160;
  hsGitUrl = 161;
  hsGitFind = 162;

type
  PGitView = ^TGitView;
  TGitView = object(TView)
    Gt: TGit;
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    ListW, ListH: Integer;               { ListW: 0 when only the lines are to be seen }
    PaneH: Integer;
    Above: Boolean;                      { the list is above the lines, not beside them }
    TabX: array[0..3] of Integer;        { where the names of the parts begin }
    { the form for a commit; what was typed is still there the next time }
    Inp: TInput;
    Text_: TDoc;
    Amend: Boolean;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Tabs;
    procedure Row_(var B: TDrawBuffer; I, W: Integer);
    procedure Pane_(var B: TDrawBuffer; I, X, W: Integer);
    function  Nothing_: AnsiString;
    procedure Menu_;
    procedure Do_(A: TGitAct);
    procedure Commit;
    procedure Question;
    procedure Decide;
    procedure Key(K: Word; M: Byte);
    procedure Press(X, Y: Integer; Twice, Right: Boolean);
  end;

  PGitDlg = ^TGitDlg;
  TGitDlg = object(TToolWin)
    View: PGitView;
    procedure Make; virtual;
    procedure Poll; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    function  Place: LongInt; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
    procedure Name_;
  end;

  { The words of a commit }
  PCommitView = ^TCommitView;
  TCommitView = object(TView)
    G: PGitView;
    At_, Top_: Integer;                  { At_: 0 the first line, 1 the others, 2 the box }
    Err: AnsiString;
    constructor Init(var R: TRect; AG: PGitView);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    function  TextH: Integer;
    procedure Flip;
    function  ClipGet: AnsiString;
    procedure ClipPut(const S: AnsiString);
  end;

const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;

function Here_: Boolean;
begin
  U8On; Result := ToolPath(tlGit) <> ''; U8Off;
end;

{ The names of keys and of commands, as this interface writes them }
function Dashes(const S: AnsiString): AnsiString;
begin
  Result := StringReplace(StringReplace(S, 'Ctrl+', 'Ctrl-', [rfReplaceAll]), 'Shift+', 'Shift-', [rfReplaceAll]);
end;

function KeyName_(K: Word; M: Byte): ShortString;
begin
  Result := '';
  if K = 0 then Exit;
  if M and kmCtrl <> 0 then Result := 'Ctrl-';
  if M and kmShift <> 0 then Result := Result + 'Shift-';
  case K of
    kkSpace: Result := Result + Tr('Space', 'Пробел');
    kkEnter: Result := Result + 'Enter';
    kkF1..kkF12: Result := Result + 'F' + Num(K - kkF1 + 1);
  else Result := Result + Chr(K);
  end;
end;

{ ---- the window ---- }

procedure TGitDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PGitView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
  Named('Git');
end;

procedure TGitDlg.Name_;
var
  S: ShortString;
begin
  U8On;
  if View^.Gt.Root <> '' then S := Cut(NameOf(View^.Gt.Root), 50) else S := Cut(NameOf(View^.Gt.Folder), 50);
  U8Off;
  Named('Git - ' + S);
end;

procedure TGitDlg.Poll;
begin
  View^.Poll;
end;

procedure TGitDlg.Bye;
begin
  if View^.Gt = nil then Exit;
  U8On;
  if View^.Gt.Slow then View^.Gt.Stop_;
  U8Off;
end;

function TGitDlg.Doc: AnsiString;
begin
  Result := '';
  if View^.Gt = nil then Exit;
  U8On;
  Result := GitFolder(View^.Gt.Folder);
  if Result = '' then Result := View^.Gt.Folder;
  U8Off;
end;

function TGitDlg.Place: LongInt;
begin
  Result := 0;
  if View^.Gt <> nil then Result := Ord(View^.Gt.Part);
end;

procedure TGitDlg.Again(const ADoc: AnsiString; APlace: LongInt);
var
  R: AnsiString;
begin
  U8On; if DirExists_(ADoc) then R := GitFolder(ADoc) else R := ''; U8Off;
  if (R = '') or not Here_ then begin Missing := True; Exit end;
  U8On;
  View^.Gt := TGit.Create(ADoc);
  View^.Gt.Go(TGitPart(EnsureRange(APlace, 0, Ord(High(TGitPart)))));
  View^.Gt.Arrive;
  U8Off;
  Name_;
end;

constructor TGitView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcGit;
  Gt := nil; Line := ''; Bad := False; ListW := 1; ListH := 1; PaneH := 1; Above := False; Amend := False;
  FillChar(TabX, SizeOf(TabX), 0);
  Inp := Default(TInput);
  Text_ := TDoc.Create; Text_.Eol := #10; Text_.Restore('');
end;

destructor TGitView.Done;
begin
  Line := '';
  Inp := Default(TInput);
  FreeAndNil(Text_);
  FreeAndNil(Gt);
  inherited Done;
end;

function TGitView.GetPalette: PPalette;
begin
  Result := @Pal;
end;

procedure TGitView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := Dashes(S); Bad := IsBad;
end;

{ ---- drawing ---- }

procedure TGitView.Tabs;
var
  B: TDrawBuffer;
  I, X, W: Integer;
  C: Byte;
  S: AnsiString;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  X := 0;
  for I := 0 to 2 do
  begin
    TabX[I] := X;
    S := GitTitle(TGitPart(I));
    if I = Ord(Gt.Part) then C := GetColor(6) else C := GetColor(1);
    W := CellsOf(S) + 2;
    MoveChar(B[X], ' ', C, W);
    Say8(B, X + 1, W - 2, S, C);
    Inc(X, W);
  end;
  TabX[3] := X;
  { what narrows the history, or where one is }
  S := '';
  if Gt.Part = gpHistory then
  begin
    if Gt.OnlyPath <> '' then S := Gt.OnlyPath;
    if Gt.Find <> '' then begin if S <> '' then S := S + ', '; S := S + T8('with "', 'есть "') + Gt.Find + '"' end;
    if Gt.Ref = '*' then begin if S <> '' then S := S + ', '; S := S + T8('all branches', 'все ветки') end;
  end;
  C := GetColor(2);
  if S = '' then begin S := Gt.Summary; C := GetColor(1) end;
  W := Min(CellsOf(S), Size.X - X - 3);
  if W > 0 then SayTail(B, Size.X - W - 1, W, S, C);
  U8Off; WriteLine(0, 0, Size.X, 1, B); U8On;
end;

function LaneInk(N: Integer; C: Byte): Byte;
const
  Dark: array[0..4] of Byte = (1, 5, 4, 2, 6);
  Light: array[0..4] of Byte = (11, 13, 14, 10, 12);
begin
  if C and $70 in [$00, $10, $50] then Result := C and $F0 or Light[N mod 5] else Result := C and $F0 or Dark[N mod 5];
end;

function LetterInk(L: Char; C: Byte): Byte;
begin
  case L of
    'A': Result := GreenOn(C);
    'D', 'U': Result := RedOn(C);
  else Result := LaneInk(0, C);
  end;
end;

procedure TGitView.Row_(var B: TDrawBuffer; I, W: Integer);
const
  { up 1, down 2, left 4, right 8 }
  Lines_: array[0..15] of Char = (' ', #179, #179, #179, #196, #217, #191, #180, #196, #192, #218, #195, #196, #193, #194, #197);
  Most = 10;
var
  J, K, X, E, N, Lo, Hi: Integer;
  C, Sub_, Ink: Byte;
  R: TGitRow;
  S, L: AnsiString;
  Mask: array[0..2 * Most + 1] of Byte;
  Own: array[0..2 * Most + 1] of Integer;
  Sel: Boolean;

  procedure Add(P, M, Lane: Integer);
  begin
    if (P < 0) or (P > High(Mask)) then Exit;
    if Mask[P] = 0 then Own[P] := Lane;
    Mask[P] := Mask[P] or M;
  end;

begin
  C := GetColor(5);
  MoveChar(B, ' ', C, W);
  if I > High(Gt.Rows) then Exit;
  R := Gt.Rows[I];
  if R.Kind = gkHead then
  begin
    S := R.Title;
    if Gt.Part = gpChanges then S := S + ' ' + IntToStr(Gt.Count(R.Group));
    X := 1 + Say8(B, 1, W - 2, S, GetColor(7));
    if (R.Sub <> '') and (W - X > 16) then Say8(B, X + 2, W - X - 3, R.Sub, GetColor(8));
    Exit;
  end;
  Sel := (I = Gt.Cur) and not Gt.InPane;
  X := 1;
  if R.Kind = gkCommit then
  begin
    { the picture of the history }
    N := Min(Gt.Lanes, Most);
    if W < 50 then N := Min(N, 4);
    FillChar(Mask, SizeOf(Mask), 0); FillChar(Own, SizeOf(Own), 0);
    for J := 0 to High(R.Ways) do
      with R.Ways[J] do
      begin
        if A = B then begin Add(2 * A, 3, A); Continue end;
        Lo := Min(A, B); Hi := Max(A, B);
        if A > B then K := A else K := B;
        for E := 2 * Lo + 1 to 2 * Hi - 1 do Add(E, 12, K);
        if A < B then begin Add(2 * A, 1 + 8, A); if Ends then Add(2 * B, 4, B) else Add(2 * B, 2 + 4, B) end
        else begin Add(2 * A, 1 + 4, A); if Ends then Add(2 * B, 8, B) else Add(2 * B, 2 + 8, B) end;
      end;
    for J := 0 to 2 * N - 1 do if Mask[J] <> 0 then MoveChar(B[X + J], Lines_[Mask[J]], LaneInk(Own[J], C), 1);
    if R.Col < N then
      if R.Here then MoveChar(B[X + 2 * R.Col], '@', LaneInk(R.Col, C), 1) else MoveChar(B[X + 2 * R.Col], '*', LaneInk(R.Col, C), 1);
    Inc(X, 2 * N);
  end;
  Sub_ := GetColor(8);
  if Sel then
  begin
    C := GetColor(6); Sub_ := C;
    if R.Kind = gkCommit then MoveChar(B[X], ' ', C, W - X) else MoveChar(B, ' ', C, W);
    if R.Kind = gkCommit then Inc(X);
  end
  else if (I = Gt.Cur) and Gt.InPane then MoveChar(B, #16, C, 1);
  E := W - 1;                            { where the right part begins }
  case R.Kind of
    gkFile:
      begin
        Ink := C;
        if not Sel then Ink := LetterInk(R.Letter, C);
        case R.Group of 's': S := '[x]'; 'c': S := ' ! '; else S := '[ ]' end;
        Say8(B, X, 3, S, C);
        Say8(B, X + 4, 1, R.Letter, Ink);
        Inc(X, 6);
        Inc(X, SayTail(B, X, E - X, R.Title, C) + 2);
        if (R.Sub <> '') and (E - X > 6) then SayTail(B, X, E - X, R.Sub, Sub_);
      end;
    gkCommit:
      begin
        S := GitWhen(R.Time);
        K := CellsOf(S);
        if W >= 40 then begin Say8(B, E - K, K, S, Sub_); Dec(E, K + 1) end;
        if W >= 66 then begin K := Min(CellsOf(R.Sub), 14); Say8(B, E - K, K, R.Sub, Sub_); Dec(E, K + 1) end;
        { its branches and tags }
        S := R.Names;
        while S <> '' do
        begin
          J := Pos(' ', S); if J = 0 then J := Length(S) + 1;
          L := Copy(S, 1, J - 1); System.Delete(S, 1, J);
          Ink := C;
          if L[1] = '#' then begin System.Delete(L, 1, 1); if not Sel then Ink := LaneInk(1, C) end
          else if Pos('/', L) > 0 then begin if not Sel then Ink := LaneInk(0, C) end
          else if not Sel then Ink := GreenOn(C);
          K := Min(CellsOf(L), 18) + 2;
          if X + K > E - 14 then Break;
          Say8(B, X, 1, '[', Ink); SayTail(B, X + 1, K - 2, L, Ink); Say8(B, X + K - 1, 1, ']', Ink);
          Inc(X, K + 1);
        end;
        S := R.Title; if S = '' then S := T8('No words', 'Без слов');
        Say8(B, X, E - X, S, C);
      end;
  else
    begin
      Ink := C;
      if R.Here and not Sel then Ink := GreenOn(C);
      if R.Here then S := '* ' else if R.Kind = gkTag then S := '# ' else if R.Kind = gkStash then S := '$ ' else S := '  ';
      Say8(B, X, 2, S, Ink);
      Inc(X, 2);
      S := GitWhen(R.Time);
      K := CellsOf(S);
      Say8(B, E - K, K, S, Sub_); Dec(E, K + 1);
      S := '';
      if R.Ahead > 0 then S := '+' + IntToStr(R.Ahead);
      if R.Behind > 0 then S := Trim(S + ' -' + IntToStr(R.Behind));
      if S <> '' then begin K := CellsOf(S); Say8(B, E - K, K, S, Sub_); Dec(E, K + 1) end;
      Inc(X, SayTail(B, X, E - X, R.Title, Ink) + 2);
      if (R.Sub <> '') and (E - X > 8) then Say8(B, X, E - X, R.Sub, Sub_);
    end;
  end;
end;

{ A line about the row under the cursor }
procedure TGitView.Pane_(var B: TDrawBuffer; I, X, W: Integer);
var
  C, Sub_, Ink, Strong: Byte;
  P: TGitLine;
  S: AnsiString;
  E, K, G: Integer;
  Sel: Boolean;
begin
  C := GetColor(5);
  if I > High(Gt.Pane) then Exit;
  P := Gt.Pane[I];
  Sel := Gt.InPane and (I = Gt.PCur);
  Sub_ := GetColor(8);
  case P.Kind of
    glSame, glOld, glNew:
      begin
        Ink := C; Strong := C;
        if P.Kind = glOld then begin Ink := RedLine; Strong := RedPart end;
        if P.Kind = glNew then begin Ink := GreenLine; Strong := GreenPart end;
        G := 0;
        if W >= 40 then
        begin
          if P.L > 0 then Say8(B, X, 4, Format('%4d', [P.L]), GetColor(7));
          if P.R > 0 then Say8(B, X + 5, 4, Format('%4d', [P.R]), GetColor(7));
          G := 10;
        end;
        if P.Kind <> glSame then MoveChar(B[X + G], ' ', Ink, W - G);
        if P.Kind = glOld then MoveChar(B[X + G], '-', Ink, 1) else if P.Kind = glNew then MoveChar(B[X + G], '+', Ink, 1);
        SayText(B, X + G + 1, W - G - 1, 0, P.Text, P.Parts, Ink, Strong);
        if Sel then if G > 0 then MoveChar(B[X], #0, GetColor(6), 9) else MoveChar(B[X], #0, GetColor(6), 1);
      end;
    glGap:
      begin
        if Sel then C := GetColor(6);
        MoveChar(B[X], #196, C, W);
        Say8(B, X + 2, W - 4, ' ' + Equal(P.Plus) + ' ', C);
      end;
    glWho:
      begin
        G := 0;
        if W >= 50 then
        begin
          G := 28;
          if P.Sub <> '' then begin K := CellsOf(P.Sub); Say8(B, X, 21 - K, P.Old, C); Say8(B, X + 22 - K, K, P.Sub, Sub_) end;
          Say8(B, X + 23, 4, Format('%4d', [P.R]), GetColor(7));
        end;
        SayText(B, X + G, W - G, 0, P.Text, nil, C, C);
        if Sel then MoveChar(B[X], #0, GetColor(6), Max(G - 1, 1));
      end;
    glFile, glCommit:
      begin
        Ink := C;
        if Sel then begin C := GetColor(6); Sub_ := C; Ink := C; MoveChar(B[X], ' ', C, W) end;
        E := X + W - 1;
        if P.Kind = glCommit then
        begin
          K := CellsOf(P.Sub);
          Say8(B, E - K, K, P.Sub, Sub_); Dec(E, K + 1);
          Say8(B, X, E - X, P.Text, C);
          Exit;
        end;
        if P.Minus > 0 then begin S := '-' + IntToStr(P.Minus); if not Sel then Ink := RedOn(C); Say8(B, E - Length(S), Length(S), S, Ink); Dec(E, Length(S) + 1) end;
        if P.Plus > 0 then begin S := '+' + IntToStr(P.Plus); if not Sel then Ink := GreenOn(C); Say8(B, E - Length(S), Length(S), S, Ink); Dec(E, Length(S) + 1) end;
        if not Sel then Ink := LetterInk(P.Letter, C);
        Say8(B, X, 1, P.Letter, Ink);
        K := X + 2 + SayTail(B, X + 2, E - X - 2, P.Text, C) + 2;
        if (P.Sub <> '') and (E - K > 8) then SayTail(B, K, E - K, P.Sub, Sub_);
      end;
    glTitle: Say8(B, X, W, P.Text, GetColor(7));
    glDim: Say8(B, X, W, P.Text, Sub_);
  else Say8(B, X, W, P.Text, C);
  end;
  if Sel and (P.Kind in [glText, glTitle, glDim]) then MoveChar(B[X], #0, GetColor(6), W);
end;

{ In lines of W columns }
function Wrapped(S: AnsiString; W: Integer): TStrings_;
var
  I, N: Integer;
begin
  Result := nil;
  while S <> '' do
  begin
    N := Length(S);
    if CellsOf(S) > W then
    begin
      N := AtCol(S, W);
      I := N;
      while (I > 0) and (S[I] <> ' ') do Dec(I);
      if I > 0 then N := I;
    end;
    Add_(Result, TrimRight(Copy(S, 1, N)));
    System.Delete(S, 1, N);
    S := TrimLeft(S);
  end;
end;

{ Why there are no rows }
function TGitView.Nothing_: AnsiString;
begin
  Result := '';
  if (Gt.Rows <> nil) or not Gt.Loaded then Exit;
  if Gt.NoRepo then Exit(T8('This folder is no repository. Enter makes it one', 'Эта папка не репозиторий. Enter - создать'));
  case Gt.Part of
    gpChanges:
      begin
        Result := T8('Nothing has changed since the last commit', 'После последнего коммита ничего не изменилось');
        if Gt.Head = '' then Result := T8('There is no commit yet, and no file', 'Нет ни коммитов, ни файлов');
        if Gt.State <> '' then Result := T8('F2 ends what has begun with a commit', 'F2 - завершить начатое коммитом')
        else if Gt.Ahead > 0 then Result := Result + '. ' + T8('F6 sends: ', 'F6 - отправить: ') + IntToStr(Gt.Ahead);
      end;
    gpHistory: if Gt.Find <> '' then Result := T8('No commit has ', 'Нет коммитов, где есть ') + Gt.Find else Result := T8('There is no commit yet', 'Коммитов ещё нет');
  else Result := T8('There is no branch yet. The first commit makes one', 'Веток ещё нет: первый коммит создаст ветку');
  end;
end;

procedure TGitView.Draw;
var
  B: TDrawBuffer;
  Y, X, I: Integer;
  S: AnsiString;
  C: Byte;
  W: TStrings_;
begin
  if Gt = nil then begin inherited Draw; Exit end;
  U8On;
  ListH := Max(Size.Y - 2, 1);
  case Gt.Part of gpChanges: HelpCtx := hcGit; gpHistory: HelpCtx := hcGitLog; else HelpCtx := hcGitRefs end;
  PaneH := ListH;
  Above := False;
  { the same question as in the window: see gui/dnglay.pas. A character is twice as high as it is wide }
  case Arrange(Size.X, ListH, 30, 40, 8, 12, 150) of
    arSide: if Gt.Part = gpHistory then ListW := Min(Size.X * 11 div 20, 130) else ListW := Min(Size.X * 2 div 5, 90);
    arStack:
      begin
        Above := True;
        ListW := Size.X;
        PaneH := ListH;
        ListH := PaneH * 2 div 5;
        Dec(PaneH, ListH + 1);
      end;
  else if Gt.InPane then ListW := 0 else ListW := Size.X;      { one after the other }
  end;
  X := ListW + 1;
  if (ListW = 0) or Above then X := 0;
  Gt.PWide := Max(Size.X - X - 1, 20);
  with Gt do
  begin
    if Cur < Top then Top := Cur;
    if (Cur = Top) and (Cur > 0) and (Cur <= High(Rows)) then if Rows[Cur - 1].Kind = gkHead then Dec(Top);
    if Cur >= Top + ListH then Top := Cur - ListH + 1;
    Top := EnsureRange(Top, 0, Max(Length(Rows) - ListH, 0));
    if PCur < PTop then PTop := PCur;
    if PCur >= PTop + PaneH then PTop := PCur - PaneH + 1;
    PTop := EnsureRange(PTop, 0, Max(Length(Pane) - PaneH, 0));
  end;
  Tabs;
  S := Nothing_;
  W := nil;
  if S <> '' then W := Wrapped(S, Max(Min(ListW, Size.X) - 4, 16));
  for Y := 0 to ListH - 1 do
  begin
    MoveChar(B, ' ', GetColor(5), Size.X);
    if ListW > 0 then
    begin
      Row_(B, Gt.Top + Y, ListW);
      I := Y - 1;
      if (I >= 0) and (I <= High(W)) then Say8(B, 2, ListW - 3, W[I], GetColor(8));
    end;
    if (ListW > 0) and (ListW < Size.X) then MoveChar(B[ListW], #179, GetColor(5), 1);
    if ListW < Size.X then Pane_(B, Gt.PTop + Y, X + Ord(ListW > 0), Size.X - X - 1 - Ord(ListW > 0));
    U8Off; WriteLine(0, 1 + Y, Size.X, 1, B); U8On;
  end;
  if Above then
    for Y := -1 to PaneH - 1 do
    begin
      if Y < 0 then MoveChar(B, #196, GetColor(5), Size.X) else MoveChar(B, ' ', GetColor(5), Size.X);
      if Y >= 0 then Pane_(B, Gt.PTop + Y, 0, Size.X);
      U8Off; WriteLine(0, 2 + ListH + Y, Size.X, 1, B); U8On;
    end;
  MoveChar(B, ' ', GetColor(1), Size.X);
  if Line <> '' then begin if Bad then C := GetColor(3) else C := GetColor(1); S := Line end
  else begin
    C := GetColor(2);
    S := Dashes(Gt.Progress);
    if S = '' then
      if Gt.NoRepo then S := ''
      else if Gt.InPane then S := T8('Left goes back to the list. ', 'Стрелка влево - к списку. ') + T8('F9 shows all that can be done', 'F9 - всё, что можно сделать')
      else S := T8('Right goes to its lines. ', 'Стрелка вправо - к строкам рядом. ') + T8('F9 shows all that can be done', 'F9 - всё, что можно сделать');
  end;
  Say8(B, 1, Size.X - 2, S, C);
  U8Off;
  WriteLine(0, Size.Y - 1, Size.X, 1, B);
end;

{ ---- what can be done ---- }

procedure TGitView.Menu_;
var
  Rows_: TShorts;
  Acts: array of TGitAct;
  W: PToolDlg;
  A: TGitAct;
  I: Integer;
  S, T: ShortString;
  C: Word;
begin
  Rows_ := nil; Acts := nil;
  for A := Succ(acNone) to High(TGitAct) do
    if Gt.ActTitle(A) <> '' then
    begin
      SetLength(Acts, Length(Acts) + 1); Acts[High(Acts)] := A;
      S := Cut(Gt.ActTitle(A), 40);
      T := KeyName_(GitKeys[A].K, GitKeys[A].M);
      while Length(S) + Length(T) < 52 do S := S + ' ';
      SetLength(Rows_, Length(Acts)); Rows_[High(Rows_)] := S + T;
    end;
  if Acts = nil then Exit;
  U8Off;
  W := New(PToolDlg, Init(' Git ', 60, Min(Length(Rows_) + 7, Desktop^.Size.Y), '', ''));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := hcGit;
  W^.Button(Tr('~D~o it', '~В~ыполнить'), tcGoto, bfDefault);
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.List^.Fill(Rows_, 0);
  W^.List^.Select;
  C := Desktop^.ExecView(W);
  I := W^.List^.Focused;
  W^.List^.Rows := nil;
  Dispose(W, Done);
  U8On;
  if (C = tcGoto) and (I >= 0) and (I <= High(Acts)) then Do_(Acts[I]);
end;

{ A line that must not stay empty. '' when it was left }
function Need(const T, L: ShortString; const Was: AnsiString; Hist: Word): AnsiString;
begin
  Result := Was;
  repeat
    if not AskLine(T, L, Result, Hist) then Exit('');
    Result := Trim(Result);
  until Result <> '';
end;

procedure TGitView.Do_(A: TGitAct);
var
  X: AnsiString;
  R: TGitRow;
begin
  if not (A in [acFind, acUndo]) and (Gt.ActTitle(A) = '') then Exit;
  R := Default(TGitRow);
  if Gt.Now_ >= 0 then R := Gt.Rows[Gt.Cur];
  case A of
    acStage:
      if not Gt.HasMarks then Gt.Toggle
      else if Confirm(Tr('The file still has the lines <<<<<<< and >>>>>>> that git has put there. Is the conflict solved?',
                         'В файле ещё есть строки <<<<<<< и >>>>>>>, которые поставил git. Конфликт разрешён?'), mfYesButton + mfNoButton) = cmYes then Gt.Toggle;
    acStageAll: Gt.ToggleAll;
    acCommit: Commit;
    acCompare: Gt.Compare;
    acView: begin X := Gt.FileHere; if X <> '' then if not ShowFile(X, False) then Say(T8('The panels cannot show the name of this file', 'Панели не могут показать имя этого файла'), True) end;
    acEdit: Gt.EditIt;
    acDiscard:
      if Gt.CanDiscard(X) then
        if (R.Group = 'n') or Gt.InPane then Gt.Discard
        else if Confirm(Tr('Discard the changes to ', 'Отменить изменения в ') + Cut(X, 60) + Tr('? Ctrl-Z brings them back while this window is open.', '? Ctrl-Z вернёт их, пока открыто это окно.'),
                        mfYesButton + mfNoButton) = cmYes then Gt.Discard;
    acUndo: Gt.UndoDiscard;
    acOurs: Gt.TakeSide(True);
    acTheirs: Gt.TakeSide(False);
    acSwitch: Gt.Switch(R.Title);
    acMerge: Gt.Merge;
    acUnstash: Gt.Unstash;
    acBranch: begin X := Need(Tr('New branch', 'Новая ветка'), Tr('~N~ame. What you have changed comes along', '~И~мя. Изменения перейдут на неё'), '', hsGitName); if X <> '' then Gt.NewBranch(GitName(X)) end;
    acTag: begin X := Need(Tr('Tag ', 'Метка для ') + Copy(Gt.CommitHere, 1, 8), Tr('~N~ame, such as v1.0', '~И~мя, например v1.0'), '', hsGitName); if X <> '' then Gt.NewTag(GitName(X)) end;
    acRename:
      begin
        X := Need(Tr('Rename the branch', 'Переименовать ветку'), Tr('~N~ew name. On a server it keeps its old one', '~Н~овое имя. На сервере останется старое'), R.Title, hsGitName);
        if (X <> '') and (X <> R.Title) then Gt.RenameTo(GitName(X));
      end;
    acDrop:
      if R.Kind = gkStash then
      begin
        if Confirm(Tr('Throw away ', 'Выбросить ') + Cut(R.Title, 50) + Tr('? It cannot be brought back then.', '? Вернуть будет нельзя.'), mfYesButton + mfNoButton) = cmYes then Gt.Drop(False);
      end
      else if Confirm(Tr('Delete ', 'Удалить ') + Cut(R.Title, 50) + Tr('? Only the name goes, here and not on a server.', '? Исчезнет только имя, и только здесь, не на сервере.'), mfYesButton + mfNoButton) = cmYes then Gt.Drop(False);
    acPick: Gt.Pick;
    acRevert: Gt.Revert;
    acHistory:
      if Gt.Part = gpChanges then Gt.HistoryOf(Gt.FileOfRow(Gt.Cur)) else Gt.HistoryOf(JoinPath(Gt.Root, Gt.Pane[Gt.PCur].Path));
    acBlame: Gt.WhoWrote;
    acFind:
      begin
        X := Gt.Find;
        if AskLine(Tr('Find in the history', 'Найти в истории'), Tr('~W~ords, a name, or the number of a commit', '~С~лова, имя или номер коммита'), X, hsGitFind) then
        begin
          if Gt.Part <> gpHistory then begin Gt.Find := ''; Gt.Go(gpHistory) end;
          Gt.Narrow(Trim(X));
        end;
      end;
    acAll: begin if Gt.Ref = '*' then Gt.Ref := '' else Gt.Ref := '*'; Gt.Refresh_ end;
    acCopyId: begin PlatClipboardSet(Gt.CommitHere); Say(T8('Copied ', 'Скопировано: ') + Copy(Gt.CommitHere, 1, 12)) end;
    acPull: Gt.Pull;
    acPush: Gt.Push;
    acFetch: Gt.Fetch;
    acStash: begin X := ''; if AskLine(Tr('Put all changes away', 'Отложить все изменения'), Tr('~W~hat are they? It may stay empty', '~Ч~то это? Можно оставить пустым'), X, hsGitName) then Gt.Stash(Trim(X)) end;
    acAbort:
      if Confirm(ToDos(Gt.ActTitle(acAbort)) + Tr('? The files become what they were before it began. What you have solved is lost.', '? Файлы станут такими, как до начала. Разрешённое пропадёт.'),
                 mfYesButton + mfNoButton) = cmYes then Gt.Abort_;
  end;
end;

{ ---- the form for a commit ---- }

constructor TCommitView.Init(var R: TRect; AG: PGitView);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcGit;
  G := AG; At_ := 0; Top_ := 0; Err := '';
end;

destructor TCommitView.Done;
begin
  Err := '';
  inherited Done;
end;

function TCommitView.GetPalette: PPalette;
begin
  Result := @Pal;
end;

function TCommitView.ClipGet: AnsiString;
begin
  Result := '';
  U8Off;
  SetString(Result, PAnsiChar(PlatClipboardGet), Length(PlatClipboardGet));
  U8On;
  if not ValidUtf8(Result) then Result := FromDos(Result);
end;

procedure TCommitView.ClipPut(const S: AnsiString);
begin
  PlatClipboardSet(S);
end;

{ the first line, an empty one, the others, the box, what is said }
function TCommitView.TextH: Integer;
begin
  Result := Max(Size.Y - 5, 1);
end;

{ Together with the last commit, or not. Inside U8On }
procedure TCommitView.Flip;
var
  T: QWord;
  S: AnsiString;
  I: Integer;
begin
  if G^.Gt.Head = '' then Exit;
  G^.Amend := not G^.Amend;
  if not G^.Amend or (Trim(G^.Inp.Text) <> '') then Exit;
  G^.Gt.LastCame := False;
  G^.Gt.AskLast;
  T := NowMs;
  while not G^.Gt.LastCame and (NowMs - T < 5000) do begin G^.Gt.Tick; PlatSleepMs(3) end;
  if not G^.Gt.LastCame then Exit;
  G^.Gt.LastCame := False;
  S := StringReplace(G^.Gt.LastText, #13, '', [rfReplaceAll]);
  I := Pos(#10, S); if I = 0 then I := Length(S) + 1;
  InputSet(G^.Inp, Copy(S, 1, I - 1)); G^.Inp.Anchor := G^.Inp.Caret;
  System.Delete(S, 1, I);
  while (S <> '') and (S[1] = #10) do System.Delete(S, 1, 1);
  G^.Text_.Restore(S);
end;

procedure TCommitView.Draw;
var
  B: TDrawBuffer;
  Y, I, N, Off, X, X2: Integer;
  C: Byte;
  Here: Boolean;
  S: AnsiString;
begin
  Here := GetState(sfFocused);
  HideCursor;
  N := Size.X - 3;
  with G^.Text_ do
  begin
    if CY < Top_ then Top_ := CY;
    if CY >= Top_ + TextH then Top_ := CY - TextH + 1;
  end;
  for Y := 0 to Size.Y - 1 do
  begin
    U8On;
    MoveChar(B, ' ', GetColor(1), Size.X);
    if Y = 0 then
    begin
      MoveChar(B[1], ' ', GetColor(9), Size.X - 2);
      Off := 0;
      if At_ = 0 then Off := Max(Chars(G^.Inp.Text, G^.Inp.Caret) - (N - 2), 0);
      PutLong(B, 2, N, Copy(G^.Inp.Text, 1 + AtCol(G^.Inp.Text, Off), 900), GetColor(9));
      if (At_ = 0) and Here then
      begin
        X := Max(Chars(G^.Inp.Text, Min(G^.Inp.Anchor, G^.Inp.Caret)) - Off, 0); X2 := Min(Chars(G^.Inp.Text, Max(G^.Inp.Anchor, G^.Inp.Caret)) - Off, N);
        if X2 > X then MoveChar(B[2 + X], #0, GetColor(10), X2 - X);
        SetCursor(2 + Chars(G^.Inp.Text, G^.Inp.Caret) - Off, 0);
        ShowCursor;
      end;
    end
    else if Y = 1 then
    begin
      I := CellsOf(G^.Inp.Text);
      { so long is good to read everywhere }
      if I > 72 then begin S := IntToStr(I) + T8(' letters. 72 are easy to read', ' букв. До 72 легко читать'); C := GetColor(3) end
      else begin S := T8('Below: why, and what else there is to know', 'Ниже: зачем, и что ещё следует знать'); C := GetColor(2) end;
      Say8(B, 2, N, S, C);
    end
    else if Y < 2 + TextH then
    begin
      MoveChar(B[1], ' ', GetColor(9), Size.X - 2);
      I := Top_ + Y - 2;
      if I < G^.Text_.Count then
      begin
        S := G^.Text_.Lines[I];
        Off := 0;
        if (At_ = 1) and (I = G^.Text_.CY) then Off := Max(ColOf(S, G^.Text_.CX) - (N - 2), 0);
        SayText(B, 2, N, Off, S, nil, GetColor(9), 0);
        if (At_ = 1) and Here and (I = G^.Text_.CY) then begin SetCursor(2 + ColOf(S, G^.Text_.CX) - Off, Y); ShowCursor end;
      end;
    end
    else if (Y = Size.Y - 2) and (G^.Gt.Head <> '') then
    begin
      C := GetColor(1);
      if (At_ = 2) and Here then C := GetColor(6);
      S := '[ ] '; if G^.Amend then S := '[x] ';
      S := S + T8('Put it into the last commit', 'Добавить к последнему коммиту') + '  Alt-A';
      Say8(B, 2, N, S, C);
    end
    else if Y = Size.Y - 1 then
      if Err <> '' then Say8(B, 2, N, Err, GetColor(3))
      else if G^.Amend and (G^.Gt.Upstream <> '') and (G^.Gt.Ahead = 0) then Say8(B, 2, N, T8('It is on the server already, so others may have it', 'Он уже на сервере, он может быть у других'), GetColor(3));
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
end;

procedure TCommitView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;

  procedure Leave_(Cmd: Word);
  begin
    Event.What := evCommand; Event.Command := Cmd; Event.InfoPtr := nil;
    PutEvent(Event);
    ClearEvent(Event);
  end;

begin
  inherited HandleEvent(Event);
  case Event.What of
    evBroadcast: if (Event.Command = cmReceivedFocus) or (Event.Command = cmReleasedFocus) then DrawView;
    evMouseDown:
      begin
        MakeLocal(Event.Where, Q);
        ClearEvent(Event);
        U8On;
        if Q.Y = 0 then At_ := 0
        else if (Q.Y >= 2) and (Q.Y < 2 + TextH) then
        begin
          At_ := 1;
          K := Min(Top_ + Q.Y - 2, G^.Text_.Count - 1);
          G^.Text_.Move_(AtCol(G^.Text_.Lines[K], Max(Q.X - 2, 0)), K, False);
        end
        else if Q.Y = Size.Y - 2 then begin At_ := 2; Flip end;
        U8Off;
        DrawView;
      end;
    evKeyDown:
      begin
        E := Event;
        U8On;
        K := KeyOf(E, M, Ch);
        U8Off;
        if (E.KeyCode = kbAltX) or (K = kkF1) or (K = kkEsc) or ((K = 0) and (Ch = '')) then Exit;
        if (K = kkF2) or (M = kmCtrl) and ((K = Ord('S')) or (K = kkEnter)) or (K = kkEnter) and (At_ = 0) then begin Leave_(cmOK); Exit end;
        Err := '';
        if (M = kmAlt) and (K = Ord('A')) then begin U8On; Flip; U8Off; ClearEvent(Event); DrawView; Exit end;
        if M and kmAlt <> 0 then Exit;
        { from the last one to the buttons, and back }
        if (K = kkTab) and (M = 0) or (K = kkDown) and ((At_ <> 1) or (G^.Text_.CY = G^.Text_.Count - 1)) then
          if (At_ < 1) or (At_ = 1) and (G^.Gt.Head <> '') then Inc(At_) else begin At_ := 0; Event.KeyCode := kbTab; Exit end
        else if (K = kkTab) or (K = kkUp) and ((At_ <> 1) or (G^.Text_.CY = 0)) then
          if At_ > 0 then Dec(At_)
          else begin
            if K = kkUp then begin ClearEvent(Event); Exit end;
            At_ := 1 + Ord(G^.Gt.Head <> ''); Event.KeyCode := kbShiftTab; Exit;
          end
        else begin
          U8On;
          case At_ of
            0: if Ch <> '' then InputInsert(G^.Inp, Ch) else InputKey(G^.Inp, K, M, @ClipGet, @ClipPut);
            1: if Ch <> '' then G^.Text_.Insert_(Ch, True) else G^.Text_.Key(K, M, TextH, @ClipGet, @ClipPut);
          else if (Ch = ' ') or (K = kkSpace) or (K = kkEnter) then Flip;
          end;
          U8Off;
        end;
        ClearEvent(Event);
        DrawView;
      end;
  end;
end;

{ Called inside U8On }
procedure TGitView.Commit;
var
  W: PDialog;
  V: PCommitView;
  R: TRect;
  X, I: Integer;
  T: AnsiString;
  S: ShortString;
  C: Word;

  procedure Button_(const Text: ShortString; Cmd, Look_: Word);
  begin
    R.Assign(X, W^.Size.Y - 3, X + CStrLen(Text) + 5, W^.Size.Y - 1);
    W^.Insert(New(PButton, Init(R, Text, Cmd, Look_)));
    X := R.B.X + 1;
  end;

begin
  if (Gt.Rows = nil) and (Gt.State = '') then begin Say(T8('Nothing has changed since the last commit', 'После последнего коммита ничего не изменилось')); Exit end;
  if Gt.Count('c') > 0 then begin Say(T8('First solve the conflicts', 'Сначала разрешите конфликты'), True); Exit end;
  Amend := False;
  if (Trim(Inp.Text) = '') and (Gt.State = 'merge') then InputSet(Inp, T8('Merge', 'Слияние'));
  Inp.Anchor := Inp.Caret;
  I := Gt.Count('s');
  if I > 0 then T := T8('Commit, staged files: ', 'Коммит, подготовлено файлов: ') + IntToStr(I)
  else if Gt.State <> '' then T := T8('Commit and end what has begun', 'Коммит завершит начатое')
  else T := T8('Commit, all changed files: ', 'Коммит, все изменённые файлы: ') + IntToStr(Gt.Count('w'));
  if Gt.Branch <> '' then T := T + T8(' to ', ' в ') + Gt.Branch;
  S := ' ' + Cut(T, 60) + ' ';
  U8Off;
  R.Assign(0, 0, Min(78, Desktop^.Size.X - 2), Min(18, Desktop^.Size.Y));
  W := New(PDialog, Init(R, S));
  W^.Options := W^.Options or ofCentered;
  W^.HelpCtx := hcGit;
  X := 3;
  R.Assign(1, 2, W^.Size.X - 1, W^.Size.Y - 4);
  V := New(PCommitView, Init(R, @Self));
  W^.Insert(V);
  Button_(Tr('~C~ommit', '~К~оммит'), cmOK, bfDefault);
  Button_(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  repeat
    V^.Select;
    C := Desktop^.ExecView(W);
    if (C <> cmOK) or (Trim(Inp.Text) <> '') then Break;
    U8On; V^.Err := T8('Say in the first line what was changed', 'Напишите в первой строке, что изменено'); U8Off;
    V^.At_ := 0;
  until False;
  Dispose(W, Done);
  U8On;
  if C <> cmOK then Exit;
  T := Trim(Inp.Text);
  if (Text_.Count > 1) or (Trim(Text_.Lines[0]) <> '') then begin T := T + #10; for I := 0 to Text_.Count - 1 do T := T + #10 + Text_.Lines[I] end;
  Gt.Commit(T, Amend);
  InputSet(Inp, ''); Text_.Restore('');
end;

{ ---- questions of the tool, and what has to be decided ---- }

procedure TGitView.Question;
var
  T, L, X: AnsiString;
  A, B: TStrings_;
  N, I: Integer;
  Careful, Good: Boolean;
  T1, L1: ShortString;
begin
  TalkQuestion(Gt, T, A, B, N, Careful);
  L := '';
  for I := 0 to High(A) do begin if I > 0 then L := L + ' '; L := L + A[I] end;
  if N = 0 then
  begin
    if Confirm(ToDos(T + ' ' + L), mfYesButton + mfNoButton) = cmYes then Gt.Tell('yes') else Gt.Stop_;
    Exit;
  end;
  if N = 1 then
  begin
    X := '';
    if L = '' then L := T8('~N~ame', '~И~мя');
    if AskLine(Cut(T, 60), Cut(L, 56), X, 0) then Gt.Tell(X) else Gt.Stop_;
    Exit;
  end;
  T1 := ' ' + Cut(T, 48) + ' ';
  if L = '' then L := T8('Password or token', 'Пароль или токен');
  L1 := Cut(L, 50);
  U8Off;
  Good := PasswordBox(T1, L1, Tr('~S~end', '~О~тправить'), hcGit, X);
  U8On;
  if Good then Gt.Tell(X) else Gt.Stop_;
  if X <> '' then FillChar(X[1], Length(X), 0);
end;

procedure TGitView.Decide;
var
  W: TGitWant;
  X, Y: AnsiString;
begin
  W := Gt.Want;
  Gt.Want := gwNothing;
  case W of
    gwWho:
      begin
        X := Need(Tr('Who are you?', 'Кто вы?'), Tr('Your ~n~ame. It is written into every commit', 'Ваше ~и~мя. Оно записывается в каждый коммит'), Gt.UserName, 0);
        if X = '' then Exit;
        Y := Gt.UserMail;
        repeat
          Y := Need(Tr('Who are you?', 'Кто вы?'), Tr('Your mail ~a~ddress. Everybody sees it who gets the repository', '~А~дрес почты. Его видят все, у кого есть репозиторий'), Y, 0);
          if Y = '' then Exit;
        until Pos('@', Y) > 1;
        Gt.SetWho(X, Y);
      end;
    gwUnmerged:
      if Confirm(Tr('The commits of ', 'Коммитов из ') + Cut(Gt.WantText, 50) + Tr(' are in no other branch, and are lost. Delete it?', ' нет в других ветках, они пропадут. Удалить?'),
                 mfYesButton + mfNoButton) = cmYes then Gt.Drop(True);
    gwRemote:
      begin
        X := Need(Tr('Where to?', 'Куда?'), Tr('~A~ddress of an empty repository, https://... or git@...', '~А~дрес пустого репозитория, https://... или git@...'), '', hsGitUrl);
        if X <> '' then Gt.SetRemote(X);
      end;
    gwNoRepo:
      if Confirm(Tr('This folder is no repository yet. Shall git keep every version of its files from now on?',
                    'Эта папка ещё не репозиторий. Хранить с этого момента все версии её файлов?'), mfYesButton + mfNoButton) = cmYes then Gt.Init;
  end;
end;

{ ---- keys and mouse ---- }

procedure TGitView.Key(K: Word; M: Byte);
var
  A: TGitAct;
begin
  if Bad and (K = kkEsc) and (M = 0) then begin Say(''); Exit end;
  Say('');
  case Gt.Key(K, M, ListH, PaneH, A) of
    gyAct: Do_(A);
    gyMenu: Menu_;
    gyClose: PGitDlg(Owner)^.EndModal(cmCancel);
  end;
end;

procedure TGitView.Press(X, Y: Integer; Twice, Right: Boolean);
var
  I: Integer;
begin
  Say('');
  if Y = 0 then
  begin
    for I := 0 to 2 do if (X >= TabX[I]) and (X < TabX[I + 1]) then Gt.Go(TGitPart(I));
    Exit;
  end;
  if (Y > Size.Y - 2) or Gt.NoRepo then Exit;
  if (X < ListW) and (Y <= ListH) then
  begin
    Gt.InPane := False;
    I := Gt.Top + Y - 1;
    if I > High(Gt.Rows) then Exit;
    if Gt.Rows[I].Kind = gkHead then Exit;
    Gt.GoRow(I);
    if Right then Menu_
    else if (Gt.Rows[I].Kind = gkFile) and (X < 4) then Do_(acStage)
    else if Twice then Key(kkEnter, 0);
    Exit;
  end;
  if Above then Dec(Y, ListH + 1);
  if (Gt.Pane = nil) or (X = ListW) and (ListW > 0) or (Y < 1) then Exit;
  Gt.InPane := True;
  I := Gt.PTop + Y - 1;
  if I > High(Gt.Pane) then Exit;
  Gt.PCur := I;
  if Right then Menu_ else if Twice then Key(kkEnter, 0);
end;

procedure TGitView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N: Integer;
begin
  inherited HandleEvent(Event);
  if Gt = nil then Exit;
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
          17: Key(Ord('R'), kmCtrl);
          18: Key(Ord('A'), kmCtrl);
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
        { help and leaving dn belong to the program, and so does what has Alt }
        if (E.KeyCode = kbAltX) or (E.KeyCode = kbF1) or ((K = 0) and (Ch = '')) or (M and kmAlt <> 0) and (Ch = '') then begin U8Off; Exit end;
        ClearEvent(Event);
        if (Ch = ' ') and ((Gt.Part <> gpHistory) or (Gt.Find = '')) then Key(kkSpace, 0)
        else if Ch <> '' then begin Say(''); Gt.Typed(Ch) end
        else Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, Q);
        ClearEvent(Event);
        U8On;
        Press(Q.X, Q.Y, E.Double, E.Buttons and mbRightButton <> 0);
        U8Off;
        DrawView;
      end;
  end;
end;

{ What came from the tool since the last time }
procedure TGitView.Poll;
var
  New_, Front: Boolean;
  X: TCompare;
  F, Root: AnsiString;
begin
  if Gt = nil then Exit;
  Front := Desktop^.Current = PView(Owner);
  U8On;
  Gt.Watched := GetState(sfVisible);
  Root := Gt.Root;
  New_ := Gt.Tick;
  if Gt.Error <> '' then begin Say(Gt.Error, True); Gt.Error := ''; Gt.Say_ := ''; New_ := True end;
  if Gt.Say_ <> '' then begin Say(Gt.Say_); Gt.Say_ := ''; New_ := True end;
  if Gt.Root <> Root then begin U8Off; PGitDlg(Owner)^.Name_; U8On end;
  if New_ then begin U8Off; DrawView; U8On end;
  if Front then
  begin
    if Gt.AskKind <> '' then begin Question; New_ := True end
    else if Gt.Want <> gwNothing then begin Decide; New_ := True end
    else if Gt.OpenFile_ <> '' then
    begin
      F := Gt.OpenFile_; Gt.OpenFile_ := '';
      if not ShowFile(F, True) then Say(T8('The panels cannot show the name of this file', 'Панели не могут показать имя этого файла'), True);
    end
    else if Gt.Opened <> nil then
    begin
      X := Gt.Opened; Gt.Opened := nil;
      U8Off;
      ShowDiff(X, PToolWin(Owner)^.Panel);
      U8On;
    end;
    if New_ then begin U8Off; DrawView; U8On end;
  end;
  U8Off;
end;

{ ---- the commands ---- }

{ The folder that a panel shows; '' when it is not on this computer }
function FolderOf(AFP: Pointer): AnsiString;
var
  P: PFilePanelRoot absolute AFP;
begin
  Result := '';
  U8On;
  if P = nil then Result := GetCurrentDir
  else if (P^.Drive <> nil) and (P^.Drive^.DriveType = dtDisk) then Result := FullPath(FromPanel(P^.DirectoryName), '');
  U8Off;
end;

function Can(AFP: Pointer; out Folder: AnsiString): Boolean;
begin
  Folder := '';
  Result := False;
  if not Here_ then begin Fail_(Tr('This dn was built without Git.', 'Эта программа собрана без Git.')); Exit end;
  Folder := FolderOf(AFP);
  Result := Folder <> '';
  if not Result then Fail_(Tr('This works with files of this computer. Copy them out first.', 'Это работает с файлами этого компьютера. Сначала скопируйте их.'));
end;

procedure Show(AFP: Pointer; const Folder, OneFile: AnsiString);
var
  W: PGitDlg;
  R: AnsiString;
  New_: Boolean;
begin
  U8On; R := GitFolder(Folder); if R = '' then R := Folder; U8Off;
  W := PGitDlg(ToolWith(TypeOf(TGitDlg), R));
  New_ := W = nil;
  if New_ then
  begin
    W := New(PGitDlg, Init);
    U8On; W^.View^.Gt := TGit.Create(Folder); U8Off;
  end
  else if AFP <> nil then W^.Panel := AFP;
  U8On;
  if OneFile <> '' then W^.View^.Gt.HistoryOf(OneFile);
  W^.View^.Gt.Arrive;
  U8Off;
  W^.Name_;
  if New_ then ShowTool(W, AFP) else begin W^.Select; W^.View^.DrawView end;
end;

procedure CM_Git(AFP: Pointer);
var
  F: AnsiString;
begin
  if Can(AFP, F) then Show(AFP, F, '');
end;

procedure CM_GitFile(AFP: Pointer);
var
  F: AnsiString;
  L: TStrings_;
begin
  if (AFP = nil) or not Can(AFP, F) then Exit;
  U8On; L := Chosen(AFP, False); if L <> nil then F := ParentOf(L[0]); U8Off;
  if L <> nil then Show(AFP, F, L[0]);
end;

procedure CM_Clone(AFP: Pointer);
var
  F, Url: AnsiString;
  W: PGitDlg;
begin
  if not Can(AFP, F) then Exit;
  U8On;
  Url := Need(Tr('Copy a repository from a server', 'Скопировать репозиторий с сервера'), Tr('~A~ddress, https://... or git@... It gets its own folder here', '~А~дрес, https://... или git@... Здесь будет создана папка'), '', hsGitUrl);
  if Url <> '' then F := JoinPath(F, GitCloneName(Url));
  if (Url <> '') and Exists(F) then
  begin
    U8Off; Fail_(ToDos(NameOf(F)) + Tr(' is there already', ' уже существует')); U8On;
    Url := '';
  end;
  U8Off;
  if Url = '' then Exit;
  W := New(PGitDlg, Init);
  U8On;
  W^.View^.Gt := TGit.Create(F);
  W^.View^.Gt.CloneFrom(Url);
  U8Off;
  W^.Name_;
  ShowTool(W, AFP);
end;

const
  RGitDlg: TStreamRec = (
    ObjType: 3398;
    VmtLink: TypeOf(TGitDlg);
    Load:    @TGitDlg.Load;
    Store:   @TGitDlg.Store
  );

initialization
  RegisterType(RGitDlg);
end.
