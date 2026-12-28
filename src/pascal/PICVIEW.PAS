{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - pictures in the terminal interface
//
//  F3 on a picture shows it in the whole window, two pixels in each cell, in
//  as many colours as the terminal has (PlatSetPicture in DNPLAT.PAS). F4 also
//  opens the list of what can be changed. The view, the changes and the saving
//  are in dngpic.pas; the GUI uses it in the same way and has the same keys,
//  so whatever changes here should change in dngpics.inc too.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit PicView;
{$MODE OBJFPC}{$H+}

interface

{ F3 or F4 on a picture. False: it is to be shown like any other file }
function  CM_Picture(AFP: Pointer; const Name: ShortString; Edit: Boolean): Boolean;


implementation

uses
  { the views come last: both worlds have a TEvent and a TRect }
  SysUtils, dngfs, dngwin, dngtext, dngtool, dngjob, dngmail, dngpdf, dngpic, Objects, Advance, DnHelp, Drivers, Views, Dialogs, DnApp,
  DnMessages, Commands, FlPanelX, FilesCol, Drives, DnPlat, DnUtil, TagMeta, ToolWin, MailView;

const
  hsPicSize = 158;
  hsPicFile = 156;                       { where documents were saved }

  Frame_ = $FFC857;                      { around the part that is cut out }

type
  PPicView = ^TPicView;
  TPicView = object(TView)
    Line: AnsiString;                    { said at the bottom }
    Bad: Boolean;
    P: TPicture;
    Problem: AnsiString;                 { why it cannot be shown }
    Change, White, Drag, Written: Boolean; { open the list at once; what is behind it; the mouse; a file was saved }
    Seen: TPixels;                       { what the terminal gets }
    PicId: Integer;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure Poll;
    { called between U8On and U8Off }
    procedure Say(const S: AnsiString; IsBad: Boolean = False);
    procedure Title_;
    procedure Pixels;
    procedure DrawLine_(var B: TDrawBuffer);
    function  Ground: LongWord;
    procedure Did(Good: Boolean; const Note: AnsiString);
    procedure Changes;
    procedure Pick(I: Integer);
    procedure NewSize;
    function  SaveAs: Boolean;
    function  Save: Boolean;
    function  Write_(const F: AnsiString): Boolean;
    function  MayGo: Boolean;
    procedure Go(N: Integer);
    procedure Leave;
    procedure Key(K: Word; M: Byte);
  end;

  PPicDlg = ^TPicDlg;
  TPicDlg = object(TToolWin)
    View: PPicView;
    procedure Make; virtual;
    procedure Poll; virtual;
    function  MayGo(Quit: Boolean): Boolean; virtual;
    procedure Bye; virtual;
    function  Doc: AnsiString; virtual;
    procedure Again(const ADoc: AnsiString; APlace: LongInt); virtual;
  end;

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

function LightName(I: Integer): ShortString;
begin
  case I of
    0: Result := Tr('Brightness', 'Яркость');
    1: Result := Tr('Contrast', 'Контраст');
  else Result := Tr('Colour', 'Цвет');
  end;
end;

function ChangeName(I: Integer): ShortString;
const
  Ru: array[0..High(PicChanges)] of ShortString = ('Вырезать часть', 'Размер', 'Яркость, контраст и цвет', 'Оттенки серого',
    'Повернуть влево', 'Повернуть вправо', 'Отразить слева направо', 'Отразить сверху вниз', 'Отменить', 'Вернуть');
begin
  Result := Tr(PicChanges[I][0], Ru[I]);
end;

{ The pictures that are in the folder with this one, and which it is }
function Beside_(const F: AnsiString; out At_: Integer): TStrings_;
var
  L: TEntries;
  E: TEntry;
  I, J: Integer;
begin
  Result := nil; At_ := 0; L := nil;
  ListDir(ParentOf(F), L);
  for I := 1 to High(L) do
  begin
    E := L[I]; J := I;
    while (J > 0) and (CompareText(L[J - 1].Name, E.Name) > 0) do begin L[J] := L[J - 1]; Dec(J) end;
    L[J] := E;
  end;
  for I := 0 to High(L) do
  begin
    if L[I].IsDir or not IsPicture(L[I].Name) then Continue;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := JoinPath(ParentOf(F), L[I].Name);
    if Result[High(Result)] = F then At_ := High(Result);
  end;
  if (Result = nil) or (Result[At_] <> F) then begin SetLength(Result, 1); Result[0] := F; At_ := 0 end;
end;

{ ---- the window ---- }

procedure TPicDlg.Make;
var
  R: TRect;
begin
  R.Assign(1, 1, Size.X - 1, Size.Y - 1);
  View := New(PPicView, Init(R));
  Insert(View);
  View^.GrowMode := gfGrowHiX or gfGrowHiY;
  View^.Select;
end;

function TPicDlg.Doc: AnsiString;
begin
  Result := '';
  if View^.P <> nil then Result := View^.P.Files[View^.P.At_];
end;

procedure TPicDlg.Again(const ADoc: AnsiString; APlace: LongInt);
begin
  if not PdfHere or not Exists(ADoc) then begin Missing := True; Exit end;
  U8On;
  View^.P := TPicture.Create;
  View^.P.Files := Beside_(ADoc, View^.P.At_);
  View^.P.Open(ADoc);
  View^.Title_;
  U8Off;
end;

function TPicDlg.MayGo(Quit: Boolean): Boolean;
begin
  if View^.P = nil then Exit(True);
  U8On; Result := View^.MayGo; U8Off;
end;

procedure TPicDlg.Bye;
var
  S: ShortString;
begin
  PanelGo(Panel, Doc);
  U8On; S := ToPanel(ParentOf(Doc)); U8Off;
  if View^.Written then RereadDirectory(S);
end;

procedure TPicDlg.Poll;
begin
  View^.Poll;
end;

constructor TPicView.Init(var R: TRect);
begin
  inherited Init(R);
  Options := Options or ofSelectable or ofFirstClick;
  HelpCtx := hcPicture;
  Line := ''; Bad := False; Problem := '';
  P := nil; Seen := nil; PicId := 0;
  Change := False; White := False; Drag := False; Written := False;
end;

destructor TPicView.Done;
begin
  PlatPictureEnd(PicId);
  FreeAndNil(P);
  Line := ''; Problem := ''; Seen := nil;
  inherited Done;
end;

function TPicView.GetPalette: PPalette;
const
  { the same as in PDFVIEW.PAS }
  Pal: String[10] = #6#7#8#9#26#27#28#29#19#20;
begin
  Result := @Pal;
end;

procedure TPicView.Say(const S: AnsiString; IsBad: Boolean = False);
begin
  Line := S; Bad := IsBad;
end;

procedure TPicView.Title_;
var
  S: ShortString;
begin
  S := Cut(P.Name, 50);
  if P.Dirty then S := S + ' *';
  if Length(P.Files) > 1 then S := S + ' - ' + Num(P.At_ + 1) + Tr(' of ', ' из ') + Num(Length(P.Files));
  PPicDlg(Owner)^.Named(S);
end;

{ ---- drawing ---- }

function TPicView.Ground: LongWord;
begin
  if White then Result := $FFFFFF else Result := 0;
end;

{ Makes what is seen; the box of the part that is cut out is drawn into it }
procedure TPicView.Pixels;
var
  B: TPicBox;
  X, Y, X1, Y1: Integer;
  G: LongWord;
begin
  P.SetView(Size.X, (Size.Y - 1) * 2);
  if White then G := $D8D8D8 else G := $303030;
  if not P.Paint(Ground, G, Ground, 4) then begin Seen := nil; Exit end;
  Seen := Copy(P.Pix, 0, Length(P.Pix));
  if P.Work <> paCrop then Exit;
  B := P.BoxSeen;
  { the frame stands around it, when there is room }
  X1 := B.X + B.W; Y1 := B.Y + B.H;
  for Y := 0 to P.VH - 1 do
    for X := 0 to P.VW - 1 do
    begin
      if (X >= B.X) and (X < X1) and (Y >= B.Y) and (Y < Y1) then Continue;
      if (X >= B.X - 1) and (X <= X1) and (Y >= B.Y - 1) and (Y <= Y1) then Seen[Y * P.VW + X] := Frame_
      else Seen[Y * P.VW + X] := Seen[Y * P.VW + X] shr 2 and $3F3F3F;
    end;
end;

procedure TPicView.DrawLine_(var B: TDrawBuffer);
var
  S: AnsiString;
  T: ShortString;
  I, X: Integer;
  C: Byte;
begin
  MoveChar(B, ' ', GetColor(1), Size.X);
  if Line <> '' then
  begin
    C := GetColor(1);
    if Bad then C := GetColor(3);
    Put(B, 1, Size.X - 2, Cut(Line, Size.X - 2), C);
    Exit;
  end;
  if not P.Ready then Exit;
  if P.Work = paLight then
  begin
    X := 1;
    for I := 0 to 2 do
    begin
      T := ' ' + LightName(I) + ' ';
      if P.Light[I] > 0 then T := T + '+';
      T := T + Num(P.Light[I]) + ' ';
      C := GetColor(2);
      if I = P.LightAt then C := GetColor(10);
      if X + Length(T) < Size.X then Put(B, X, Size.X - X, T, C);
      Inc(X, Length(T) + 1);
    end;
    if X + 32 < Size.X then Put(B, X + 1, Size.X - X - 2, Tr('Enter keeps it, Esc does not', 'Enter - оставить, Esc - нет'), GetColor(1));
    Exit;
  end;
  if P.Work = paCrop then
    S := IntToStr(P.Box.W) + ' x ' + IntToStr(P.Box.H) + T8('  Enter cuts it out, Shift and arrows change its size', '  Enter - вырезать, Shift и стрелки - размер')
  else begin
    if P.Drawing and not P.CanUndo then S := 'SVG'
    else S := IntToStr(P.W) + ' x ' + IntToStr(P.H) + ', ' + P.Kind;
    if P.Bits > 8 then S := S + ', ' + IntToStr(P.Bits) + T8(' bits', ' бит');
    if P.Moves then S := S + ', ' + T8('frame ', 'кадр ') + IntToStr(P.Frame + 1) + T8(' of ', ' из ') + IntToStr(Length(P.Waits));
    S := S + ', ' + IntToStr(Round(P.Scale * 100)) + '%';
  end;
  Put(B, 1, Size.X - 2, Cut(S, Size.X - 2), GetColor(2));
end;

procedure TPicView.Draw;
var
  B: TDrawBuffer;
  Y, X: Integer;
  First: LongWord;
  Show_: Boolean;
begin
  if P = nil then begin inherited Draw; Exit end;
  HideCursor;
  U8On;
  Seen := nil;
  if P.Ready then Pixels;
  U8Off;
  First := 0;
  if Seen <> nil then First := PlatPicture(PicId, Size.X, Size.Y - 1, @Seen[0]) else PlatPictureEnd(PicId);
  Show_ := First > 0;
  for Y := 0 to Size.Y - 2 do
  begin
    if Show_ then for X := 0 to Size.X - 1 do B[X] := (First + LongWord(Y * Size.X + X)) shl 16 or PlatPicAttr shl 8
    else begin
      MoveChar(B, ' ', GetColor(5), Size.X);
      if Y = 1 then
      begin
        U8On;
        if Problem <> '' then Put(B, 2, Size.X - 4, Cut(T8('This picture cannot be shown: ', 'Этот рисунок нельзя показать: ') + Problem, Size.X - 4), GetColor(5))
        else if not P.Ready then Put(B, 2, Size.X - 4, Tr('Opening...', 'Открывается...'), GetColor(5));
        U8Off;
      end;
    end;
    WriteLine(0, Y, Size.X, 1, B);
  end;
  U8On; DrawLine_(B); U8Off;
  WriteLine(0, Size.Y - 1, Size.X, 1, B);
end;

{ ---- changes ---- }

procedure TPicView.Did(Good: Boolean; const Note: AnsiString);
begin
  if Good then Say(Note) else Say(T8('Not changed: ', 'Не изменено: ') + P.Doc.Err, True);
end;

procedure TPicView.Changes;
var
  Rows_: TShorts;
  W: PToolDlg;
  I: Integer;
  S, T: ShortString;
  C: Word;
begin
  Rows_ := nil;
  SetLength(Rows_, Length(PicChanges));
  for I := 0 to High(Rows_) do
  begin
    S := ChangeName(I);
    T := StringReplace(PicChanges[I][1], '+', '-', []);
    while Length(S) + Length(T) < 42 do S := S + ' ';
    Rows_[I] := S + T;
  end;
  U8Off;
  W := New(PToolDlg, Init(Tr(' Change the picture ', ' Изменить рисунок '), 50, Length(Rows_) + 7, '', ''));
  W^.Enter_ := tcGoto;
  W^.HelpCtx := hcPicture;
  W^.Button(Tr('~C~hange', '~И~зменить'), tcGoto, bfDefault);
  W^.Button(Tr('Close', 'Закрыть'), cmCancel, bfNormal);
  W^.List^.Fill(Rows_, 0);
  W^.List^.Select;
  C := Desktop^.ExecView(W);
  I := W^.List^.Focused;
  W^.List^.Rows := nil;
  Dispose(W, Done);
  U8On;
  if C = tcGoto then Pick(I);
end;

procedure TPicView.NewSize;
var
  S, Why: AnsiString;
  A, B: Integer;
begin
  S := IntToStr(P.W);
  repeat
    if not AskLine(Tr('Size, now ', 'Размер, сейчас ') + Num(P.W) + ' x ' + Num(P.H), Tr('~W~idth, both like 800 x 600, or 50%', '~Ш~ирина, оба числа (800 x 600) или 50%'),
                   S, hsPicSize) then Exit;
    Why := ReadSize(S, P.W, P.H, A, B);
    if Why = '' then Break;
    U8Off;
    Fail_(Tr('Type a width, like 800, or 800 x 600, or 50%', 'Введите ширину, например 800, или 800 x 600, или 50%'));
    U8On;
  until False;
  Did(P.Size(A, B), T8('Now ', 'Теперь ') + IntToStr(A) + ' x ' + IntToStr(B));
end;

procedure TPicView.Pick(I: Integer);
begin
  case I of
    0: P.CropStart;
    1: NewSize;
    2: P.LightStart;
    3: Did(P.Grey, T8('Made it grey', 'Сделан серым'));
    4: Did(P.Turn(270), T8('Turned it left', 'Повёрнут влево'));
    5: Did(P.Turn(90), T8('Turned it right', 'Повёрнут вправо'));
    6: Did(P.Flip(False), T8('Mirrored it', 'Отражён'));
    7: Did(P.Flip(True), T8('Mirrored it', 'Отражён'));
    8: if P.CanUndo then Did(P.Undo(False), T8('Took back one step', 'Шаг отменён')) else Say(T8('There is nothing to undo', 'Отменять нечего'));
    9: if P.CanRedo then Did(P.Undo(True), T8('Did it again', 'Шаг возвращён')) else Say(T8('There is nothing to do again', 'Возвращать нечего'));
  end;
end;

{ ---- files ---- }

function TPicView.Write_(const F: AnsiString): Boolean;
begin
  Result := P.Save(F);
  if not Result then begin Say(T8('Not saved, the old file is as it was: ', 'Не сохранено, старый файл цел: ') + P.Doc.Err, True); Exit end;
  Written := True;
  Say(T8('Saved ', 'Сохранён ') + NameOf(F));
end;

function TPicView.SaveAs: Boolean;
var
  S, F: AnsiString;

  procedure Wrong(const Why: ShortString);
  begin
    U8Off; Fail_(Why); U8On;
  end;

begin
  Result := False;
  S := P.Doc.Path;
  if P.Cannot(S) <> '' then if P.Moves then S := ChangeFileExt(S, '.gif') else S := ChangeFileExt(S, '.png');
  if not SameName(S, P.Doc.Path) and Exists(S) then S := FreeName(S);
  repeat
    if not AskLine(Tr('Save as', 'Сохранить как'), Tr('~F~ile: png, jpg, webp, gif, tif, bmp, ico', '~Ф~айл: png, jpg, webp, gif, tif, bmp, ico'), S, hsPicFile) then Exit;
    if Trim(S) = '' then Continue;
    F := FullPath(Trim(S), ParentOf(P.Doc.Path));
    if DirExists_(F) then Wrong(Tr('This is a folder. Type the name of a file.', 'Это папка. Введите имя файла.'))
    else if not DirExists_(ParentOf(F)) then Wrong(Tr('There is no such folder.', 'Такой папки нет.'))
    else if P.Cannot(F) <> '' then
      Wrong(Tr('Pictures cannot be saved as this kind. Use png, jpg, webp, gif, tif, bmp or ico.', 'Рисунок нельзя сохранить в таком виде. Годятся png, jpg, webp, gif, tif, bmp и ico.'))
    else if SameName(F, P.Doc.Path) or not Exists(F) then Break
    else if Confirm(Cut(NameOf(F), 40) + Tr(' already exists. Replace it?', ' уже есть. Заменить?'), mfYesButton + mfNoButton) = cmYes then Break;
  until False;
  Result := Write_(F);
end;

{ True when nothing is left to save }
function TPicView.Save: Boolean;
var
  S: ShortString;
begin
  if not P.Dirty then begin Say(T8('There is nothing to save', 'Сохранять нечего')); Exit(True) end;
  if P.Cannot(P.Doc.Path) <> '' then Exit(SaveAs);
  Result := False;
  S := '';
  if P.Warning(P.Doc.Path) <> '' then
    case P.Loses of
      'bits': S := Tr('The file has more than 8 bits for a colour, and 8 would stay.', 'В файле больше 8 бит на цвет, останется 8.');
      'pages': S := Tr('The file has more pages, and only this one would stay.', 'В файле несколько страниц, останется только эта.');
    else S := Tr('The file has the picture in several sizes, and only this one would stay.', 'В файле несколько размеров рисунка, останется только этот.');
    end;
  if S <> '' then
    case Confirm(S + Tr(' Save another file and keep this one?', ' Сохранить в другой файл, а этот оставить?'), mfYesButton + mfNoButton + mfCancelButton) of
      cmYes: Exit(SaveAs);
      cmNo: ;
    else Exit;
    end;
  if P.Doc.Stale then
    if Confirm(Tr('Another program has changed this file. Replace it with your version?',
                  'Файл изменила другая программа. Заменить его вашей версией?'), mfYesButton + mfNoButton) <> cmYes then Exit;
  Result := Write_(P.Doc.Path);
end;

{ Asks what becomes of the changes. False: one stays with this picture }
function TPicView.MayGo: Boolean;
begin
  if P.Doc.Gone or not P.Dirty then Exit(True);
  case Confirm(Tr('Save changes to ', 'Сохранить изменения в ') + Cut(P.Name, 40) + '?', mfYesButton + mfNoButton + mfCancelButton) of
    cmYes: Result := Save;
    cmNo: Result := True;
  else Result := False;
  end;
end;

procedure TPicView.Go(N: Integer);
begin
  if N < 0 then begin N := 0; Say(T8('This is the first picture', 'Это первый рисунок')) end
  else if N > High(P.Files) then begin N := High(P.Files); Say(T8('This is the last picture', 'Это последний рисунок')) end;
  if (N = P.At_) or not MayGo then Exit;
  P.At_ := N;
  Problem := ''; Change := False;
  P.Open(P.Files[N]);
end;

{ What becomes of the changes is asked before the window closes, however that came: see MayGo }
procedure TPicView.Leave;
begin
  U8Off;
  PPicDlg(Owner)^.EndModal(cmCancel);
  U8On;
end;

{ ---- keys ---- }

procedure TPicView.Key(K: Word; M: Byte);
var
  N, DX, DY: Integer;
  S: AnsiString;
begin
  Say('');
  if P.Doc.Gone then begin Leave; Exit end;
  DX := 0; DY := 0;
  case K of
    kkLeft: DX := -1;
    kkRight: DX := 1;
    kkUp: DY := -1;
    kkDown: DY := 1;
  end;
  if P.Work = paCrop then
  begin
    { one pixel of the screen, or of the picture }
    if M and kmCtrl <> 0 then N := 1 else N := Round(2 / P.Scale);
    if N < 1 then N := 1;
    case K of
      kkEsc: P.Work := paLook;
      kkEnter, kkF2: begin S := T8('Cut it to ', 'Вырезано: ') + IntToStr(P.Box.W) + ' x ' + IntToStr(P.Box.H); Did(P.CropDone, S) end;
      kkLeft, kkRight, kkUp, kkDown: if M and kmShift <> 0 then P.CropSize(DX * N, DY * N) else P.CropMove(DX * N, DY * N);
      Ord('A'): if M = kmCtrl then P.CropTo(0, 0, P.W, P.H);
    end;
    Exit;
  end;
  if P.Work = paLight then
  begin
    if M and kmCtrl <> 0 then N := 1 else N := 5;
    case K of
      kkEsc: P.LightOff;
      kkEnter, kkF2: P.LightDone;
      kkUp, kkDown: P.LightAt := (P.LightAt + DY + 3) mod 3;
      kkTab: if M and kmShift <> 0 then P.LightAt := (P.LightAt + 2) mod 3 else P.LightAt := (P.LightAt + 1) mod 3;
      kkLeft, kkRight: if not P.LightBy(DX * N) then Did(False, '');
      kkPlus: if not P.LightBy(5) then Did(False, '');
      kkMinus: if not P.LightBy(-5) then Did(False, '');
      Ord('0'), kkDel, kkHome: if not P.LightBy(-P.Light[P.LightAt]) then Did(False, '');
    end;
    Exit;
  end;
  if M = kmCtrl then
    case K of
      Ord('S'): begin K := kkF2; M := 0 end;
      Ord('Z'): begin if P.Ready then Pick(8); Exit end;
      Ord('Y'): begin if P.Ready then Pick(9); Exit end;
      kkLeft: begin if P.Ready then Pick(4); Exit end;
      kkRight: begin if P.Ready then Pick(5); Exit end;
    end;
  case K of
    kkEsc, kkF10, kkF3: Leave;
    kkLeft, kkRight, kkUp, kkDown:
      { a large one is moved in the window }
      if P.Ready and P.CanPan then P.Pan(DX * P.VW div 8, DY * P.VH div 8)
      else if DX <> 0 then Go(P.At_ + DX) else Go(P.At_ + DY);
    kkPgDn, kkSpace: Go(P.At_ + 1);
    kkPgUp, kkBack: Go(P.At_ - 1);
    kkHome: Go(0);
    kkEnd: Go(High(P.Files));
    kkPlus, Ord('='): P.Bigger(1.25);
    kkMinus: P.Bigger(0.8);
    Ord('0'): P.Fit := True;
    Ord('1'): if P.Ready then P.Actual;
    kkEnter: if P.Moves then P.Still := not P.Still else if P.Fit then begin if P.Ready then P.Actual end else P.Fit := True;
    kkF2: if P.Ready then if M = kmShift then SaveAs else Save;
    kkF4: if P.Ready then Changes;
    kkF8: White := not White;
  end;
end;

{ ---- events ---- }

procedure TPicView.HandleEvent(var Event: TEvent);
var
  E: TEvent;
  Q, Was: TPoint;
  K: Word;
  M: Byte;
  Ch: AnsiString;
  N, X0, Y0, X1, Y1: Integer;
begin
  inherited HandleEvent(Event);
  if P = nil then Exit;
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
          22: Key(kkRight, kmCtrl);
          23: Key(Ord('Z'), kmCtrl);
          27: Key(kkPgDn, 0);
          28: Key(kkPgUp, 0);
          29: Key(kkPlus, 0);
          30: Key(kkMinus, 0);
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
        if Ch = '+' then K := kkPlus else if Ch = '-' then K := kkMinus
        else if (K = 0) and (Length(Ch) = 1) and (Ch[1] in ['0', '1', '=']) then K := Ord(Ch[1]);
        if K <> 0 then Key(K, M);
        U8Off;
        DrawView;
      end;
    evMouseDown:
      begin
        E := Event;
        MakeLocal(E.Where, Q);
        ClearEvent(Event);
        if not P.Ready or (Q.Y >= Size.Y - 1) then Exit;
        U8On;
        Say('');
        if E.Double and (P.Work = paLook) then
        begin
          if P.Fit then P.BiggerAt(1 / P.Scale, Q.X, Q.Y * 2) else P.Fit := True;
          U8Off;
          DrawView;
          Exit;
        end;
        P.Under(Q.X, Q.Y * 2, X0, Y0);
        U8Off;
        Was := Q;
        while MouseEvent(Event, evMouseMove) do
        begin
          MakeLocal(Event.Where, Q);
          U8On;
          if P.Work = paCrop then
          begin
            P.Under(Q.X, Q.Y * 2, X1, Y1);
            P.CropTo(X0, Y0, X1, Y1);
          end
          else P.Pan(Was.X - Q.X, (Was.Y - Q.Y) * 2);
          U8Off;
          Was := Q;
          DrawView;
        end;
        ClearEvent(Event);
      end;
  end;
end;

{ What came from the engine since the last time, and the next frame of a moving picture }
procedure TPicView.Poll;
begin
  if P = nil then Exit;
  U8On;
  Title_;
  if P.Tick then
  begin
    if not P.Ready then Problem := P.Doc.Err
    else if Change then
    begin
      Change := False;
      U8Off; DrawView; U8On;
      Changes;
    end;
    U8Off;
    DrawView;
    Exit;
  end;
  if P.Doc.Gone and (Problem = '') then
  begin
    Problem := T8('the reader stopped. The file may be damaged', 'чтение прервано. Возможно, файл повреждён');
    P.Ready := False;
    U8Off;
    DrawView;
    Exit;
  end;
  U8Off;
end;

function CM_Picture(AFP: Pointer; const Name: ShortString; Edit: Boolean): Boolean;
var
  FP: PFilePanelRoot absolute AFP;
  W: PPicDlg;
  R: PFileRec;
  F, X: AnsiString;
  I, N: Integer;
begin
  U8On; Result := PdfHere and IsPicture(FromPanel(Name)); U8Off;
  if not Result then Exit;
  { a program that was chosen for these files comes first }
  if Edit then begin if ExecExtFile('DN.EDT', Name, dlLoadingEditor) then Exit end
  else if ExecExtFile('DN.VWR', Name, dlLoadingViewer) then Exit;
  U8On; F := FullPath(FromPanel(Name), ''); U8Off;
  W := PPicDlg(ToolWith(TypeOf(TPicDlg), F));
  if W <> nil then begin W^.View^.Change := Edit; W^.Select; Exit end;
  W := New(PPicDlg, Init);
  U8On;
  with W^.View^ do
  begin
    P := TPicture.Create;
    for I := 0 to FP^.Files^.Count - 1 do
    begin
      R := FP^.Files^.At(I);
      if (R^.Attr and faDirectory <> 0) or (R^.Owner = nil) then Continue;
      X := FullPath(FromPanel(MakeNormName(R^.Owner^, FileRecName(R))), '');
      if not IsPicture(X) then Continue;
      N := Length(P.Files);
      SetLength(P.Files, N + 1); P.Files[N] := X;
      if I = FP^.ScrollBar^.Value then P.At_ := N;
    end;
    if P.Files = nil then begin SetLength(P.Files, 1); P.Files[0] := F end;
    Change := Edit;
    P.Open(F);
    Title_;
  end;
  U8Off;
  ShowTool(W, FP);
end;

const
  RPicDlg: TStreamRec = (
    ObjType: 3390;
    VmtLink: TypeOf(TPicDlg);
    Load:    @TPicDlg.Load;
    Store:   @TPicDlg.Store
  );

initialization
  RegisterType(RPicDlg);
end.