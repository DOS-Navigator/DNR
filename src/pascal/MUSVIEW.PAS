{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - music in the terminal interface
//
//  F3 on a song, or Ctrl-F11, opens the player. The songs and the playing are
//  in dngmus.pas; the GUI uses it in the same way and has the same keys, so
//  whatever changes here should change in dngmusic.inc too. The music goes on
//  when the player is closed: MusicIdle keeps it going, and a small view
//  at the end of the bottom line says what is heard.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit MusView;
{$MODE OBJFPC}{$H+}

interface

{ F3 on a song or a playlist. False: it is to be shown like any other file }
function  CM_Song(AFP: Pointer; const Name: ShortString): Boolean;
{ The player, with the songs of the panel when nothing is heard. AFP may be nil }
procedure CM_Music(AFP: Pointer);
{ Whenever dn has nothing to do. MusicDue: it wants to be called now }
procedure MusicIdle;
function  MusicDue: Boolean;

implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, Math, dngfs, dngwin, dnglay, dngtext, dngtool, dngpdf, dngpic, dngmus, dngmail, Objects, Advance, DnHelp, Drivers, Views, Dialogs, DnApp,
  DnMessages, Commands, Menus, FlPanelX, FilesCol, DnPlat, DnUtil, TagMeta, ToolWin, MailView;

const
  BarRows = 3;
  LowRows = BarRows + 6;                 { below the picture: a gap, three lines about the song, the bars, the time, the order }
  C0 = $EBA8C4; C1 = $E9B95F;            { the bars, from the first to the last }

type
  PMusView = ^TMusView;
  TMusView = object(TView)
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    Cur, Top, At_: Integer;
    LeftW, PicH: Integer;                { the picture and what is below it; no width: only the list }
    ListX, ListY, ListH: Integer;        { the songs }
    Told: AnsiString;                    { the problem that was said }
    CoverOf: AnsiString;                 { the song that Cover is of }
    Cover, Fresh: TPicture;              { and the one that is being read }
    Seen: TPixels;
    PicId: Integer;
    Fall: array[0..MusBands - 1] of Integer;
    Drawn: QWord;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    procedure Areas;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Title_;
    procedure Pixels(LW, H: Integer; out Side, SX, SY: Integer);
    procedure SongRow(Y: Integer; var B: TDrawBuffer; X, W: Integer);
    procedure Low_(Y: Integer; var B: TDrawBuffer; W: Integer);
    procedure Leave;
    procedure Key(K: Word; M: Byte);
  end;

  PMusDlg = ^TMusDlg;
  TMusDlg = object(TToolWin)
    View: PMusView;
    procedure Make; virtual;
    procedure Poll; virtual;
    procedure Bye; virtual;
  end;

  { at the end of the bottom line }
  PSongView = ^TSongView;
  TSongView = object(TView)
    Text: ShortString;
    procedure Draw; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

var
  Mu: TMusic = nil;
  Small: PSongView = nil;
  Open_: Boolean = False;                { the player is on the screen }
  Volume_: Integer = -1;
  Order_: TMusOrder = moOnce;
  Next_: QWord = 0;
  Shown: Char = ' ';                     { the keys that the bottom line had when the small view was drawn }

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

function OrderName(O: TMusOrder): ShortString;
begin
  case O of
    moOnce: Result := Tr('In order', 'По порядку');
    moAll: Result := Tr('Repeat all', 'Повторять всё');
    moOne: Result := Tr('Repeat this song', 'Повторять песню');
  else Result := Tr('Mixed', 'Вперемешку');
  end;
end;

function SetFile: AnsiString;
begin
  Result := JoinPath(ConfigDir, 'music.ini');
end;

{ How loud it was the last time, and in which order }
procedure LoadSet;
var
  Raw: RawByteString;
  L: AnsiString;
  P: Integer;
begin
  if Volume_ >= 0 then Exit;
  Volume_ := 100;
  if not LoadBytes(SetFile, 4096, Raw) then Exit;
  P := 1;
  while P <= Length(Raw) do
  begin
    L := Trim(NextLine(Raw, P));
    if Copy(L, 1, 7) = 'volume=' then Volume_ := EnsureRange(StrToIntDef(Copy(L, 8, 9), 100), 0, 100)
    else if Copy(L, 1, 6) = 'order=' then Order_ := TMusOrder(EnsureRange(StrToIntDef(Copy(L, 7, 9), 0), 0, Ord(High(TMusOrder))));
  end;
end;

procedure KeepSet;
begin
  if (Mu = nil) or (Mu.Volume = Volume_) and (Mu.Order = Order_) then Exit;
  Volume_ := Mu.Volume; Order_ := Mu.Order;
  if MakeDirs(ConfigDir) then SaveBytes(SetFile, 'volume=' + IntToStr(Volume_) + #10'order=' + IntToStr(Ord(Order_)) + #10);
end;

{ ---- at the end of the bottom line ---- }

procedure TSongView.Draw;
var
  B: TDrawBuffer;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  MoveStr(B, Text, GetColor(1));
  WriteLine(0, 0, Size.X, 1, B);
end;

procedure TSongView.HandleEvent(var Event: TEvent);
begin
  if Event.What <> evMouseDown then Exit;
  ClearEvent(Event);
  Message(Application, evCommand, cmMusic, nil);
end;

procedure SmallOff;
begin
  if Small = nil then Exit;
  Dispose(Small, Done);
  Small := nil;
end;

{ Which keys the bottom line shows, as in MENUS.PAS }
function Held: Char;
var
  S: Byte;
begin
  S := PlatGetShiftState;
  if S and 8 <> 0 then Result := '-' else if S and 4 <> 0 then Result := '+' else if S and 3 <> 0 then Result := ':' else Result := ' ';
end;

{ The columns that the bottom line leaves }
function Room: Integer;
var
  P: PStatusItem;
  N: Integer;
begin
  N := 0; Shown := Held;
  Result := 0;
  if (StatusLine = nil) or (PStatusLine(StatusLine)^.Hint(PStatusLine(StatusLine)^.HelpCtx) <> '') then Exit;
  P := PStatusLine(StatusLine)^.Items;
  while P <> nil do
  begin
    if (P^.Text <> nil) and (P^.Text^ <> '') and
       ((P^.Text^[1] = Shown) or (Shown = ' ') and not (P^.Text^[1] in [':', '+', '-'])) then Inc(N, CStrLen(P^.Text^) + 2);
    P := P^.Next;
  end;
  Result := StatusLine^.Size.X - N;
end;

procedure SmallShow;
var
  S: ShortString;
  T: AnsiString;
  R: TRect;
  W, X, Y: Integer;
begin
  W := Min(Room - 1, 40);
  if W < 14 then begin SmallOff; Exit end;
  U8On;
  if Mu.Playing then S := #16 else S := '=';
  T := TimeText(Mu.Pos);
  S := ' ' + S + ' ' + Cut(Mu.Shown(Mu.At_), W - Length(T) - 5) + ' ' + T + ' ';
  U8Off;
  if (Small <> nil) and (Small^.Text = S) and (Application^.First = PView(Small)) then Exit;
  X := Application^.Size.X; Y := StatusLine^.Origin.Y;
  R.Assign(X - StrCells(S), Y, X, Y + 1);
  if Small = nil then
  begin
    Small := New(PSongView, Init(R));
    Small^.EventMask := evMouseDown;
    Small^.Options := Small^.Options and not ofSelectable;
    Small^.Text := S;
    Application^.Insert(Small);
  end
  else begin
    Small^.Text := S;
    if (Small^.Size.X <> StrCells(S)) or (Small^.Origin.X <> R.A.X) or (Small^.Origin.Y <> Y) then Small^.Locate(R);
    { a window that was opened is over it }
    if Application^.First <> PView(Small) then Small^.MakeFirst;
    Small^.DrawView;
  end;
end;

procedure EndMusic;
begin
  U8On;
  KeepSet;
  FreeAndNil(Mu);
  U8Off;
  SmallOff;
end;

function MusicDue: Boolean;
begin
  Result := (Mu <> nil) and ((NowMs >= Next_) or (Small <> nil) and (Held <> Shown));
end;

procedure MusicIdle;
var
  W: Integer;
begin
  { its window does this itself, unless a question is open }
  if not MusicDue or Open_ and (TheTopView = nil) then Exit;
  U8On;
  Mu.Tick;
  W := Mu.Wait;
  if W < 0 then W := 500;
  Next_ := NowMs + LongWord(W);
  U8Off;
  if Open_ then Exit;
  if Mu.Ended or not Mu.Playing and (Mu.Problem <> '') then EndMusic else SmallShow;
end;

{ ---- the window ---- }

procedure TMusDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PMusView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

procedure TMusDlg.Poll;
begin
  View^.Poll;
end;

constructor TMusView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcMusic;
  Line := ''; Bad := False; Told := ''; CoverOf := '';
  Cover := nil; Fresh := nil; Seen := nil; PicId := 0;
  Cur := Mu.At_; At_ := Cur; Top := Cur - 3; Drawn := 0;
  FillChar(Fall, SizeOf(Fall), 0);
end;

destructor TMusView.Done;
begin
  PlatPictureEnd(PicId);
  FreeAndNil(Cover); FreeAndNil(Fresh);
  Line := ''; Told := ''; CoverOf := ''; Seen := nil;
  inherited Done;
end;

function TMusView.GetPalette: PPalette;
const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @Pal;
end;

procedure TMusView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

procedure TMusView.Title_;
var
  S: ShortString;
begin
  S := Tr('Music - ', 'Музыка - ') + Num(Mu.At_ + 1) + Tr(' of ', ' из ') + Num(Length(Mu.Songs));
  PMusDlg(Owner)^.Named(S);
end;

{ The song beside the list, above it, or the list alone: see gui/dnglay.pas }
procedure TMusView.Areas;
var
  H: Integer;
begin
  H := Max(Size.Y - 1, 1);
  case Arrange(Size.X, H, 26, 34, LowRows, 5, 150) of
    arSide:
      begin
        LeftW := EnsureRange(Size.X * 2 div 5, 26, Max(60, (H - LowRows) * 2 + 2)); PicH := H;
        ListX := LeftW + 1; ListY := 0; ListH := H;
      end;
    arStack:
      begin
        LeftW := Size.X; PicH := LowRows;
        { a picture when it can be larger than a stamp }
        if H >= 28 then PicH := EnsureRange(H * 55 div 100, LowRows + 6, LowRows + Size.X div 2);
        ListX := 0; ListY := PicH + 1; ListH := H - ListY;
      end;
  else LeftW := 0; PicH := 0; ListX := 0; ListY := 0; ListH := H;
  end;
end;

{ ---- drawing ---- }

function Between(A, B: LongWord; T, Of_: Integer): LongWord;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 2 do
    Result := Result or LongWord(Integer(A shr (I * 8) and 255) + (Integer(B shr (I * 8) and 255) - Integer(A shr (I * 8) and 255)) * T div Of_) shl (I * 8);
end;

{ The picture of the song, Side pixels at SX, SY, and the bars, in one that is as large as the left side }
procedure TMusView.Pixels(LW, H: Integer; out Side, SX, SY: Integer);
const
  Note: array[0..11] of Word = (    { twelve pixels in each row }
    %000001111110, %000001111110, %000001000010, %000001000010, %000001000010, %000001000010,
    %000001000010, %000111001110, %001111011110, %001111011110, %000110001100, %000000000000);
var
  X, Y, N, I, V, K, W, Y0: Integer;
begin
  Seen := nil;
  SetLength(Seen, LW * H * 2);
  Side := Min(LW - 2, (H - LowRows) * 2);
  if Side < 8 then Side := 0;
  Side := Side and not 1;
  SX := (LW - Side) div 2; SY := ((H - LowRows) * 2 - Side) div 2 and not 1;
  if Side > 0 then
  begin
    if Cover <> nil then
    begin
      Cover.SetView(Side, Side);
      if Cover.Paint(0, 0, 0, 4) then
        for Y := 0 to Side - 1 do Move(Cover.Pix[Y * Side], Seen[(SY + Y) * LW + SX], Side * 4);
    end
    else
      for Y := 0 to Side - 1 do
        for X := 0 to Side - 1 do
        begin
          K := (X * 2 - Side div 2) * 12 div Side; N := (Y * 2 - Side div 2) * 12 div Side;
          if (X * 2 >= Side div 2) and (Y * 2 >= Side div 2) and (K in [0..11]) and (N in [0..11]) and (Note[N] shr (11 - K) and 1 <> 0) then
            Seen[(SY + Y) * LW + SX + X] := C0
          else Seen[(SY + Y) * LW + SX + X] := Between($2A2030, $14222E, Y, Side);
        end;
  end;
  { every bar is as wide as a character, and so is what is between }
  W := Min((LW - 1) div 2, MusBands);
  Y0 := (H - LowRows + 4) * 2;
  if Y0 < 0 then Exit;
  for N := 0 to W - 1 do
  begin
    V := 0;
    for I := N * MusBands div W to (N + 1) * MusBands div W - 1 do V := Max(V, Fall[I]);
    V := Max(V * BarRows * 2 div 99, 1);
    X := (LW - W * 2 + 1) div 2 + N * 2;
    for Y := BarRows * 2 - V to BarRows * 2 - 1 do Seen[(Y0 + Y) * LW + X] := Between(C0, C1, N, W);
  end;
end;

{ What is below the picture. Y counts from there }
procedure TMusView.Low_(Y: Integer; var B: TDrawBuffer; W: Integer);
var
  S: AnsiString;
  T: ShortString;
  I, N: Integer;
begin
  I := Mu.At_;
  case Y of
    1: Put(B, 1, W - 2, Cut(Mu.Shown(I), W - 2), GetColor(7));
    2:
      begin
        S := Mu.By(I);
        if S = '' then S := NameOf(ParentOf(Mu.Songs[I].Path));
        Put(B, 1, W - 2, Cut(S, W - 2), GetColor(5));
      end;
    3:
      begin
        S := Mu.Facts(I);
        if Mu.Songs[I].Year <> '' then if S <> '' then S := Mu.Songs[I].Year + ', ' + S else S := Mu.Songs[I].Year;
        Put(B, 1, W - 2, Cut(S, W - 2), GetColor(5));
      end;
    4 + BarRows:
      begin
        T := TimeText(Mu.Pos);
        Put(B, 1, 9, T, GetColor(5));
        N := W - 4 - Length(T);
        if Mu.Long > 0 then
        begin
          S := TimeText(Mu.Long);
          Dec(N, Length(S) + 1);
          Put(B, W - 1 - Length(S), 9, S, GetColor(5));
        end;
        if N < 4 then Exit;
        MoveChar(B[2 + Length(T)], #196, GetColor(5), N);
        if Mu.Long > 0 then MoveChar(B[2 + Length(T)], #254, GetColor(7), Round(N * EnsureRange(Mu.Pos / Mu.Long, 0, 1)));
      end;
    5 + BarRows:
      begin
        T := Num(Mu.Volume) + '%';
        Put(B, 1, W - 3 - Length(T), OrderName(Mu.Order), GetColor(5));
        Put(B, W - 1 - Length(T), 5, T, GetColor(5));
      end;
  end;
end;

procedure TMusView.SongRow(Y: Integer; var B: TDrawBuffer; X, W: Integer);
var
  I, N: Integer;
  C: Byte;
  T: ShortString;
begin
  I := Top + Y;
  C := GetColor(5);
  if I = Cur then C := GetColor(6) else if I = Mu.At_ then C := GetColor(7);
  if I <= High(Mu.Songs) then MoveChar(B[X], ' ', C, W);
  if I > High(Mu.Songs) then Exit;
  if Mu.Songs[I].Bad then T := '!' else if I <> Mu.At_ then T := Num(I + 1) else if Mu.Playing then T := #16 else T := '=';
  Put(B, X + Max(4 - Length(T), 0), 5, T, C);
  Dec(W, 6);
  if Mu.Songs[I].Long > 0 then
  begin
    T := TimeText(Mu.Songs[I].Long);
    Put(B, X + 5 + W - Length(T), 9, T, C);
    Dec(W, Length(T) + 1);
  end;
  if Mu.Songs[I].Bad then
  begin
    Put(B, X + 5, W, Cut(Mu.Shown(I) + ': ' + Mu.Songs[I].Why, W), C);
    Exit;
  end;
  N := W;
  if (W > 44) and (Mu.Songs[I].Artist <> '') then
  begin
    N := W * 3 div 5;
    Put(B, X + 5 + N + 1, W - N - 1, Cut(Mu.Songs[I].Artist, W - N - 1), C);
  end;
  Put(B, X + 5, N, Cut(Mu.Shown(I), N), C);
end;

procedure TMusView.Draw;
var
  B: TDrawBuffer;
  X, Y, LW, H, Side, SX, SY, N: Integer;
  First: LongWord;
  S: AnsiString;
  C: Byte;
  { the cell of the picture that belongs here }
  function Dot(X: Integer): LongWord;
  begin
    if First = 0 then Result := GetColor(5) shl 8 or 32 else Result := (First + LongWord(Y * LW + X)) shl 16 or PlatPicAttr shl 8;
  end;

begin
  if Mu = nil then begin inherited Draw; Exit end;
  HideCursor;
  Drawn := NowMs;
  Areas;
  LW := LeftW; H := ListH;
  Cur := EnsureRange(Cur, 0, High(Mu.Songs));
  if Cur < Top then Top := Cur;
  if Cur >= Top + H then Top := Cur - H + 1;
  Top := Max(Min(Top, Length(Mu.Songs) - H), 0);
  Mu.LookFrom := Top; Mu.LookCount := H;
  for N := 0 to High(Fall) do if Mu.Bands[N] >= Fall[N] then Fall[N] := Mu.Bands[N] else Fall[N] := Max(Fall[N] - 11, Mu.Bands[N]);
  U8On;
  First := 0;
  if LW > 0 then
  begin
    Pixels(LW, PicH, Side, SX, SY);
    U8Off;
    First := PlatPicture(PicId, LW, PicH, @Seen[0]);
    U8On;
  end;
  U8Off;
  for Y := 0 to Size.Y - 2 do
  begin
    MoveChar(B, ' ', GetColor(5), Size.X);
    U8On;
    if (LW > 0) and (Y < PicH) then
    begin
      N := Y - (PicH - LowRows);
      if (Side > 0) and (Y * 2 >= SY) and (Y * 2 < SY + Side) then
        for X := SX to SX + Side - 1 do B[X] := Dot(X);
      if (N >= 4) and (N < 4 + BarRows) then for X := 1 to LW - 2 do B[X] := Dot(X);
      if N >= 0 then Low_(N, B, LW);
      if ListX > 0 then MoveChar(B[LW], #179, GetColor(5), 1);
    end;
    if (ListY > 0) and (Y = ListY - 1) then MoveChar(B, #196, GetColor(5), Size.X);
    if Y >= ListY then SongRow(Y - ListY, B, ListX, Size.X - ListX);
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  MoveChar(B, ' ', GetColor(1), Size.X);
  U8On;
  if Line <> '' then
  begin
    C := GetColor(1);
    if Bad then C := GetColor(3);
    Put(B, 1, Size.X - 2, Cut(Line, Size.X - 2), C);
  end
  else begin
    S := T8('Space plays and stops, Enter plays this song, Esc closes and the music goes on',
            'Пробел - пуск и пауза, Enter - эта песня, Esc закрывает, музыка играет дальше');
    Put(B, 1, Size.X - 2, Cut(S, Size.X - 2), GetColor(2));
  end;
  U8Off;
  WriteLine(0, Size.Y - 1, Size.X, 1, B);
end;

{ ---- keys ---- }

procedure TMusView.Leave;
begin
  U8Off;
  PMusDlg(Owner)^.EndModal(cmCancel);
  U8On;
end;

procedure TMusView.Key(K: Word; M: Byte);

  procedure Step(Dir: Integer);
  begin
    if not Mu.Next(Dir) then
      if Dir > 0 then Say(T8('This is the last song', 'Это последняя песня')) else Say(T8('This is the first song', 'Это первая песня'));
    Cur := Mu.At_;
  end;

begin
  Say('');
  if M = kmCtrl then
    case K of
      kkLeft: begin Step(-1); Exit end;
      kkRight: begin Step(1); Exit end;
    end;
  case K of
    kkEsc, kkF10, kkF3: Leave;
    kkSpace: Mu.Toggle;
    kkEnter: Mu.Play(Cur);
    kkLeft: Mu.Jump(-10);
    kkRight: Mu.Jump(10);
    kkUp: Dec(Cur);
    kkDown: Inc(Cur);
    kkPgUp: Dec(Cur, ListH);
    kkPgDn: Inc(Cur, ListH);
    kkHome: Cur := 0;
    kkEnd: Cur := High(Mu.Songs);
    kkPlus: Mu.Louder(5);
    kkMinus: Mu.Louder(-5);
    kkF8: Mu.NextOrder;
  end;
  Cur := EnsureRange(Cur, 0, High(Mu.Songs));
end;

{ ---- events ---- }

procedure TMusView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N, LW, X0, W: Integer;
begin
  inherited HandleEvent(Event);
  if Mu = nil then Exit;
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
          19: Key(kkEsc, 0);
          20: Key(kkEnter, 0);
          29: Key(kkPlus, 0);
          30: Key(kkMinus, 0);
          31: Key(kkSpace, 0);
          32: Key(kkRight, kmCtrl);
          33: Key(kkLeft, kmCtrl);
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
        if (Ch = '+') or (Ch = '=') then K := kkPlus else if Ch = '-' then K := kkMinus else if Ch = ' ' then K := kkSpace;
        if K <> 0 then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, Q);
        ClearEvent(Event);
        LW := LeftW;
        U8On;
        Say('');
        if (Q.X >= ListX) and (Q.Y >= ListY) and (Q.Y < ListY + ListH) then
        begin
          if Top + Q.Y - ListY <= High(Mu.Songs) then
          begin
            Cur := Top + Q.Y - ListY;
            if E.Double then Mu.Play(Cur);
          end;
        end
        else if (Q.X < LW) and (Q.Y = PicH - 2) then
        begin
          { the time: see Low_ }
          X0 := 2 + Length(TimeText(Mu.Pos));
          W := LW - 5 - Length(TimeText(Mu.Pos)) - Length(TimeText(Mu.Long));
          if (Mu.Long > 0) and (Q.X >= X0) and (Q.X < X0 + W) then Mu.SeekTo((Q.X - X0) / W * Mu.Long);
        end
        else if (Q.X < LW) and (Q.Y = PicH - 1) then Mu.NextOrder
        else if (Q.X < LW) and (Q.Y < PicH) then Mu.Toggle;
        U8Off;
        DrawView;
      end;
  end;
end;

{ What came from the engine since the last time }
procedure TMusView.Poll;
var
  F: AnsiString;
  New_: Boolean;
begin
  if Mu = nil then Exit;
  U8On;
  New_ := Mu.Tick;
  Title_;
  { the choice goes along when it was on the song that ended }
  if (Mu.At_ <> At_) and (Cur = At_) then Cur := Mu.At_;
  At_ := Mu.At_;
  if (Mu.Problem <> '') and (Mu.Problem <> Told) then Say(Mu.Problem, True);
  Told := Mu.Problem;
  F := Mu.Songs[Mu.At_].Path;
  if Mu.Songs[Mu.At_].Known and (F <> CoverOf) then
  begin
    CoverOf := F;
    FreeAndNil(Fresh);
    if Mu.Songs[Mu.At_].Cover then begin Fresh := TPicture.Create; Fresh.Open(F, 'music-cover') end else FreeAndNil(Cover);
    New_ := True;
  end;
  { the old one stays until the new one is there }
  if (Fresh <> nil) and Fresh.Tick then
  begin
    FreeAndNil(Cover);
    if Fresh.Ready then begin Cover := Fresh; Fresh := nil end else FreeAndNil(Fresh);
    New_ := True;
  end;
  U8Off;
  if New_ and (NowMs - Drawn >= 70) then DrawView;
end;

procedure TMusDlg.Bye;
var
  F: AnsiString;
begin
  Open_ := False;
  Mu.Watched := False;
  Next_ := 0;
  { the panel goes to the song that is heard, when it has it }
  F := Mu.Songs[Mu.At_].Path;
  PanelGo(Panel, F);
  U8On; KeepSet; U8Off;
  { one that stands still is put away }
  if not Mu.Playing then EndMusic;
end;

procedure Player(AFP: Pointer);
var
  W: PMusDlg;
begin
  W := PMusDlg(ToolOf(TypeOf(TMusDlg)));
  if W <> nil then begin W^.Select; Exit end;
  SmallOff;
  Open_ := True;
  Mu.Watched := True;
  W := New(PMusDlg, Init);
  U8On; W^.View^.Title_; U8Off;
  ShowTool(W, AFP);
end;

{ Inside U8On }
procedure Begin_(const L: TStrings_; First: Integer);
begin
  LoadSet;
  if Mu = nil then begin Mu := TMusic.Create; Mu.Volume := Volume_; Mu.Order := Order_ end;
  Mu.Open(L, First);
end;

{ The songs of the panel, or those that are marked when the one under the cursor is; F may be '' }
function Songs_(AFP: Pointer; const F: AnsiString; out First: Integer): TStrings_;
var
  FP: PFilePanelRoot absolute AFP;
  R: PFileRec;
  I, N, Marks: Integer;
  X: AnsiString;
  Marked: Boolean;
begin
  Result := nil; First := 0; Marks := 0; Marked := False;
  for I := 0 to FP^.Files^.Count - 1 do
  begin
    R := FP^.Files^.At(I);
    if not R^.Selected then Continue;
    Inc(Marks);
    if I = FP^.ScrollBar^.Value then Marked := True;
  end;
  Marked := (Marks > 1) and (Marked or (F = ''));
  for I := 0 to FP^.Files^.Count - 1 do
  begin
    R := FP^.Files^.At(I);
    if (R^.Attr and faDirectory <> 0) or (R^.Owner = nil) or Marked and not R^.Selected then Continue;
    X := FullPath(FromPanel(MakeNormName(R^.Owner^, FileRecName(R))), '');
    if not IsSong(X) then Continue;
    N := Length(Result);
    if I = FP^.ScrollBar^.Value then First := N;
    SetLength(Result, N + 1);
    Result[N] := X;
  end;
  if (Result = nil) and (F <> '') then begin SetLength(Result, 1); Result[0] := F end;
end;

function CM_Song(AFP: Pointer; const Name: ShortString): Boolean;
var
  L: TStrings_;
  F: AnsiString;
  First: Integer;
begin
  U8On;
  F := FromPanel(Name);
  Result := PdfHere and (IsSong(F) or IsPlaylist(F));
  U8Off;
  if not Result then Exit;
  { a program that was chosen for these files comes first }
  if ExecExtFile('DN.VWR', Name, dlLoadingViewer) then Exit;
  U8On;
  F := FullPath(F, '');
  First := 0;
  if IsPlaylist(F) then L := ReadPlaylist(F) else L := Songs_(AFP, F, First);
  if L <> nil then Begin_(L, First);
  U8Off;
  if L = nil then Fail_(Tr('No song of this list is there.', 'Ни одной песни из этого списка нет.')) else Player(AFP);
end;

procedure CM_Music(AFP: Pointer);
var
  L: TStrings_;
  First: Integer;
  Here: Boolean;
begin
  U8On; Here := PdfHere; U8Off;
  if not Here then begin Fail_(Tr('This dn was built without its music player.', 'Эта программа собрана без проигрывателя.')); Exit end;
  if Mu = nil then
  begin
    L := nil;
    U8On;
    if AFP <> nil then L := Songs_(AFP, '', First);
    if L <> nil then Begin_(L, First);
    U8Off;
    if L = nil then begin Fail_(Tr('There is no music in this folder.', 'В этой папке нет музыки.')); Exit end;
  end;
  Player(AFP);
end;

finalization
  FreeAndNil(Mu);
end.