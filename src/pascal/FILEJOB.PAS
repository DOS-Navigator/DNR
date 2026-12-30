{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - copying, moving and renaming
//
//  The work is done by dngjob.pas, as in the window: names are kept as they
//  are, files may be of any size, what is there is replaced only after its
//  replacement is complete, and all of it can be taken back.
//
/////////////////////////////////////////////////////////////////////////}
unit FileJob;
{$MODE OBJFPC}{$H+}
{$modeswitch exceptions}

interface

uses Objects, Drivers, Views, FilesCol, dngfs, dngjob;

{ What was typed in the dialog of F5 or F6 is done to these files. Mode and Opts as in FILECOPY.PAS }
procedure JobFiles(Files: PCollection; Owner: PView; Move: Boolean; FromTemp: Byte; const Typed: ShortString; Mode, Opts: Word);
procedure CM_UndoFiles;
procedure CM_RenameMany(AFP: Pointer);
{ Whether the key that renames is meant for several files }
function  ManyChosen(AFP: Pointer): Boolean;
{ One file has got a new name; names as in the panels }
procedure NameChanged(const A, B: ShortString);
{ The descriptions of the files of a folder; Notes gets the name of the file they are in }
procedure NotesFor(const Dir: ShortString; Files: PFilesCollection; Notes: Objects.PString);
{ One description in such a file; Name as in the panels, no Text takes it out }
function  SetNote(const Notes, Name, Text: ShortString): Boolean;
{ Does a job and shows how far it is; then what is to be done after every job: errors, undo, the panels }
procedure JobRun(J: TJob; const Title: ShortString);
procedure JobOver(J: TJob);
procedure ShowErrors(const L: TStrings_);

var
  { The files that F5 and F6 are for when they are in an archive or on another computer }
  SpotFrom: TStrings_ = nil;

implementation

uses
  SysUtils, Classes, dngtext, dngtool, dngundo, dngnames, dngspot, SpotDrv, Advance, DnHelp, Dialogs, DnApp, DnMessages, Commands, FlPanelX, Drives,
  Startup, FileFind, Archiver, Tree, RStrings, TagMeta, DnPlat;

type
  TRect = Objects.TRect;

function Ru(const S: AnsiString): ShortString;
begin
  case S of
    'Type a name first.': Result := Tr('', 'Нет имени.');
    'This name is reserved.': Result := Tr('', 'Это имя занято системой.');
    'Two files would have this name.': Result := Tr('', 'Так назывались бы два файла.');
    'This name is already taken.': Result := Tr('', 'Такое имя уже есть.');
    'A name cannot end with a dot or a space.': Result := Tr('', 'Имя не кончается точкой или пробелом.');
    'The expression is not complete.', 'The expression does not work here.': Result := Tr('', 'Выражение неверно.');
  else
    if Copy(S, 1, 22) = 'A name cannot contain ' then Result := Tr('', 'В имени нельзя: ') + Copy(S, 23, 8)
    else Result := ToDos(S);
  end;
  if Result = '' then Result := ToDos(S);
end;

{ ---- the box with the progress ---- }

type
  PJobView = ^TJobView;
  TJobView = object(TView)
    J: TJob;
    procedure Draw; virtual;
  end;

  PJobBox = ^TJobBox;
  TJobBox = object(TDialog)
    Shows: PJobView;
    constructor Init(const ATitle: ShortString; AJob: TJob);
  end;

function Size_(N: Int64): ShortString;
begin
  Result := ToDos(HumanSize(N));
end;

procedure TJobView.Draw;
var
  B: TDrawBuffer;
  C: Byte;
  Y, W, N: Integer;
  S, S2: ShortString;
  F, Sec, Rate: Double;
begin
  C := Owner^.GetColor(6);
  W := Size.X;
  U8On;
  F := 0;
  if J.State <> jsScan then
    if J.BytesTotal > 0 then F := J.BytesDone / J.BytesTotal
    else if J.FilesTotal > 0 then F := J.FilesDone / J.FilesTotal;
  if F > 1 then F := 1;
  for Y := 0 to Size.Y - 1 do
  begin
    S := ''; S2 := '';
    case Y of
      0: S := CutCells(ToDos(NameOf(J.Current)), W);
      1: S := CutCells(ToDos(ParentOf(J.Current)), W);
      3:
        begin
          N := Round(F * W);
          S := Strg(#219, N) + Strg(#176, W - N);
        end;
      4:
        if J.State = jsScan then S := Tr('Counting files: ', 'Подсчёт файлов: ') + Num(J.FilesTotal)
        else begin
          S := Num(J.FilesDone) + Tr(' of ', ' из ') + Num(J.FilesTotal);
          if J.BytesTotal > 0 then S2 := Size_(J.BytesDone) + Tr(' of ', ' из ') + Size_(J.BytesTotal);
        end;
      5:
        begin
          Sec := (NowMs - J.Started) / 1000;
          if (J.State = jsRun) and (Sec > 1) and (J.BytesDone > 0) then
          begin
            Rate := J.BytesDone / Sec;
            S := Size_(Round(Rate)) + Tr('/s', '/с');
            Sec := (J.BytesTotal - J.BytesDone) / Rate;
            if Sec > 90 then S2 := Tr('about ', 'около ') + Num(Round(Sec / 60)) + Tr(' min left', ' мин')
            else S2 := Tr('about ', 'около ') + Num(Round(Sec)) + Tr(' s left', ' с');
          end;
        end;
    end;
    U8Off;
    MoveChar(B, ' ', C, W);
    MoveStr(B, S, C);
    if S2 <> '' then MoveStr(B[W - StrCells(S2)], S2, C);
    WriteLine(0, Y, W, 1, B);
    U8On;
  end;
  U8Off;
end;

constructor TJobBox.Init(const ATitle: ShortString; AJob: TJob);
var
  R: TRect;
begin
  R.Assign(0, 0, 64, 12);
  inherited Init(R, ATitle);
  Options := Options or ofCentered;
  R.Assign(3, 2, Size.X - 3, 8);
  Shows := New(PJobView, Init(R));
  Shows^.J := AJob;
  Insert(Shows);
  R.Assign(26, 9, 38, 11);
  Insert(New(PButton, Init(R, Tr('~S~top', '~С~топ'), cmCancel, bfDefault)));
end;

{ ---- questions ---- }

const
  bnReplace = 11200;
  bnAppend  = 11201;
  bnBoth    = 11202;
  bnSkip    = 11203;

type
  PAskBox = ^TAskBox;
  TAskBox = object(TDialog)
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

procedure TAskBox.HandleEvent(var Event: TEvent);
begin
  inherited HandleEvent(Event);
  if (Event.What = evCommand) and (Event.Command >= bnReplace) and (Event.Command <= bnSkip) then
  begin
    EndModal(Event.Command);
    ClearEvent(Event);
  end;
end;

{ The names of all buttons stand in a row under the text }
procedure AskWhat(J: TJob);
var
  D: PAskBox;
  R: TRect;
  A, B: TEntry;
  T1, T2, Nm, Dir: ShortString;
  Same: PCheckBoxes;
  X: Integer;
  C, V: Word;
  An: TAnswer;

  function Line(const Head: ShortString; const E: TEntry; Newer: Boolean): ShortString;
  var
    N: ShortString;
  begin
    System.Str(E.Size, N);
    Result := Head + ' ' + Copy(N + '                ', 1, 16) + ToDos(FormatDateTime('dd.mm.yyyy hh:nn:ss', E.Time));
    if Newer then Result := Result + Tr('  newer', '  новее');
  end;

  procedure But(const Text: ShortString; Cmd, Look: Word);
  begin
    R.Assign(X, 10, X + CStrLen(Text) + 4, 12);
    D^.Insert(New(PButton, Init(R, Text, Cmd, Look)));
    X := R.B.X + 1;
  end;

begin
  U8On;
  dngfs.Stat(J.AskSrc, A, True);
  dngfs.Stat(J.AskDst, B, True);
  Nm := ToDos(NameOf(J.AskDst));
  Dir := ToDos(ParentOf(J.AskDst));
  T1 := Line(Tr('There now:', 'Уже есть: '), B, B.Time > A.Time);
  T2 := Line(Tr('The other:', 'Другой:   '), A, A.Time > B.Time);
  U8Off;
  R.Assign(0, 0, 66, 13);
  New(D, Init(R, Tr('This name is already there', 'Такое имя уже есть')));
  D^.Options := D^.Options or ofCentered;
  D^.HelpCtx := hcOverwriteQuery;
  R.Assign(3, 2, 63, 3);
  D^.Insert(New(PStaticText, Init(R, CutCells(Nm, 60))));
  R.Assign(3, 3, 63, 4);
  D^.Insert(New(PStaticText, Init(R, CutCells(Dir, 60))));
  R.Assign(3, 5, 63, 6);
  D^.Insert(New(PStaticText, Init(R, T1)));
  R.Assign(3, 6, 63, 7);
  D^.Insert(New(PStaticText, Init(R, T2)));
  R.Assign(3, 8, 63, 9);
  New(Same, Init(R, NewSItem(Tr('The same for ~a~ll remaining files', '~Т~ак же для всех остальных файлов'), nil)));
  D^.Insert(Same);
  X := 3;
  But(Tr('~R~eplace', '~З~аменить'), bnReplace, bfNormal);
  But(Tr('~S~kip', '~П~ропустить'), bnSkip, bfDefault);
  But(Tr('~K~eep both', '~О~ба'), bnBoth, bfNormal);
  But(Tr('A~p~pend', '~Д~описать'), bnAppend, bfNormal);
  But(Tr('Cancel', 'Отмена'), cmCancel, bfNormal);
  D^.SelectNext(False);
  { Enter alone replaces nothing }
  D^.SelectNext(False);
  D^.SelectNext(False);
  C := Desktop^.ExecView(D);
  V := 0;
  Same^.GetData(V);
  Dispose(D, Done);
  case C of
    bnReplace: An := anReplace;
    bnBoth: An := anKeepBoth;
    bnAppend: An := anAppend;
    bnSkip: An := anSkip;
  else An := anCancel;
  end;
  if (V and 1 <> 0) and (An <> anCancel) then J.SetPolicy(An);
  J.Answer(An);
end;

procedure AskRoom(J: TJob);
var
  S: ShortString;
begin
  U8On;
  S := Tr('There is not enough room: ', 'Мало места: ') + Size_(J.BytesTotal) + Tr(' to write, ', ' записать, ') +
       Size_(J.Room) + Tr(' free. Go on?', ' свободно. Продолжить?');
  U8Off;
  if MessageBox(^C + Plain(S), nil, mfWarning + mfYesButton + mfNoButton) = cmYes then J.Answer(anReplace) else J.Answer(anCancel);
end;

{ What a place wants to know: a password, whether to trust it, what to do with a name that is there }
procedure AskMore(J: TJob);
var
  D: PAskBox;
  R: TRect;
  L: PInputLine;
  T, S: ShortString;
  Rows, Buts: TShorts;
  I, X, Y, N, Def: Integer;
  C: Word;
  Reply: AnsiString;
begin
  U8On;
  T := ToDos(J.AskTitle);
  SetLength(Rows, Length(J.AskLines));
  for I := 0 to High(Rows) do Rows[I] := ToDos(J.AskLines[I]);
  SetLength(Buts, Length(J.AskButtons));
  for I := 0 to High(Buts) do begin S := ToDos(J.AskButtons[I]); Buts[I] := '~' + CutCells(S, 1) + '~' + Copy(S, Length(CutCells(S, 1)) + 1, 255) end;
  U8Off;
  Y := 2;
  for I := 0 to High(Rows) do Inc(Y, (StrCells(Rows[I]) + 69) div 60);
  R.Assign(0, 0, 66, Y + 4 + 2 * Ord(J.AskInput <> 0));
  New(D, Init(R, CutCells(T, 58)));
  D^.Options := D^.Options or ofCentered;
  D^.HelpCtx := hcPlaces;
  Y := 2;
  for I := 0 to High(Rows) do
  begin
    N := (StrCells(Rows[I]) + 69) div 60;
    R.Assign(3, Y, 63, Y + N);
    D^.Insert(New(PStaticText, Init(R, Rows[I])));
    Inc(Y, N);
  end;
  L := nil;
  if J.AskInput <> 0 then
  begin
    R.Assign(3, Y, 63, Y + 1);
    L := New(PInputLine, Init(R, 200));
    if J.AskInput = 2 then L^.Options := L^.Options or ofSecurity;
    D^.Insert(L);
    Inc(Y, 2);
  end
  else Inc(Y);
  { the last one is harmless, and nothing is replaced because of a hasty Enter }
  Def := High(Buts) - Ord(not ((J is TSpotJob) and TSpotJob(J).Careful));
  X := 3;
  for I := 0 to High(Buts) do
  begin
    R.Assign(X, Y, X + CStrLen(Buts[I]) + 4, Y + 2);
    if I = Def then C := bfDefault else C := bfNormal;
    if I = High(Buts) then N := cmCancel else N := bnReplace + I;
    D^.Insert(New(PButton, Init(R, Buts[I], N, C)));
    X := R.B.X + 1;
  end;
  if L <> nil then L^.Select
  else begin
    D^.SelectNext(False);
    for I := 1 to Def do D^.SelectNext(False);
  end;
  C := Desktop^.ExecView(D);
  Reply := '';
  U8On;
  if L <> nil then
  begin
    Reply := FromDos(L^.Data^);
    FillChar(L^.Data^[1], L^.MaxLen, 0);
  end;
  if (C >= bnReplace) and (C <= bnSkip) then J.Reply(C - bnReplace, Reply) else J.Reply(High(J.AskButtons), '');
  U8Off;
  Dispose(D, Done);
end;

procedure ShowErrors(const L: TStrings_);
const
  W = 69;
var
  D: PToolDlg;
  Rows: TShorts;
  I: Integer;

  { Long ones go on in the next line, a path can end in the middle of a word }
  procedure Put(S: AnsiString);
  var
    K, N, Gap: Integer;
    Lead: string[2];
  begin
    Lead := '';
    repeat
      K := 1; N := 0; Gap := 0;
      while K <= Length(S) do
      begin
        if Ord(S[K]) and $C0 <> $80 then
        begin
          if N = W - Length(Lead) then Break;
          Inc(N);
          if S[K] = ' ' then Gap := K;
        end;
        Inc(K);
      end;
      if (K <= Length(S)) and (Gap > W div 3) then K := Gap;
      SetLength(Rows, Length(Rows) + 1);
      Rows[High(Rows)] := Lead + ToDos(Copy(S, 1, K - 1));
      S := TrimLeft(Copy(S, K, MaxInt));
      Lead := '  ';
    until S = '';
  end;

begin
  Rows := nil;
  U8On;
  for I := 0 to High(L) do Put(L[I]);
  U8Off;
  I := Length(Rows) + 7;
  if I < 10 then I := 10;
  if I > 18 then I := 18;
  New(D, Init(Tr('Not everything went well', 'Не всё удалось'), 76, I, '', ''));
  D^.HelpCtx := hcCopyDialog;
  D^.List^.Fill(Rows, 0);
  D^.Button('O~K~', cmOK, bfDefault);
  D^.List^.Select;
  Desktop^.ExecView(D);
  D^.List^.Rows := nil;
  Dispose(D, Done);
end;

{ ---- running it ---- }

procedure JobRun(J: TJob; const Title: ShortString);
var
  B: PJobBox;
  T0, Last: QWord;
  E: TEvent;
  T: ShortString;
begin
  B := nil;
  T0 := NowMs; Last := 0;
  while J.State <> jsDone do
  begin
    if J.State = jsAsk then
    begin
      if J.AskTitle <> '' then AskMore(J) else if J.AskDst = '' then AskRoom(J) else AskWhat(J);
      Continue;
    end;
    U8On;
    J.Step(60);
    U8Off;
    { most of them are done before a window could be read }
    if (B = nil) and (J.State in [jsScan, jsRun]) and (NowMs - T0 > 400) then
    begin
      T := Title;
      if J.Title <> '' then begin U8On; T := ToDos(J.Title); U8Off end;
      New(B, Init(CutCells(T, 54), J));
      Desktop^.Insert(B);
    end;
    if B = nil then Continue;
    if NowMs - Last > 100 then begin Last := NowMs; B^.Shows^.DrawView end;
    Application^.GetEvent(E);
    if (E.What = evCommand) and (E.Command = cmCancel) or (E.What = evKeyDown) and (E.KeyCode = kbEsc) then
    begin
      U8On; J.Cancel; U8Off;
    end
    else if E.What and (evMouse or evKeyDown) <> 0 then B^.HandleEvent(E)
    else if E.What = evCommand then
      { a command for the program waits: nothing else is done now }
    else if E.What <> evNothing then Application^.HandleEvent(E);
  end;
  if B <> nil then Dispose(B, Done);
end;

{ ---- descriptions (DESCRIPT.ION, FILES.BBS) ---- }

{ The file with the descriptions of a folder; Add: the name it would have }
function NotesOf(const Dir: AnsiString; const Like: AnsiString): AnsiString;
var
  L, One: AnsiString;
  I: Integer;
  E: TEntry;
begin
  L := FMSetup.DIZ;
  while L <> '' do
  begin
    I := Pos(';', L);
    if I = 0 then I := Length(L) + 1;
    One := Copy(L, 1, I - 1);
    System.Delete(L, 1, I);
    if (One = '') or (One[1] in ['+', '-', '<', '>', '[']) then Continue;
    Result := JoinPath(Dir, One);
    if dngfs.Stat(Result, E, True) and not E.IsDir then Exit;
    Result := JoinPath(Dir, LowerCase(One));
    if dngfs.Stat(Result, E, True) and not E.IsDir then Exit;
  end;
  if Like = '' then Result := '' else Result := JoinPath(Dir, Like);
end;

const
  MaxNotes = 4 * 1024 * 1024;
  Bom = #$EF#$BB#$BF;

{ The name at the beginning of a line, which is taken off }
function CutName(var L: AnsiString): AnsiString;
var
  K: Integer;
begin
  if (L <> '') and (L[1] = '"') then
  begin
    K := Pos('"', L, 2);
    if K = 0 then K := Length(L) + 1;
    Result := Copy(L, 2, K - 2);
    System.Delete(L, 1, K);
  end
  else begin
    K := 1;
    while (K <= Length(L)) and (L[K] > ' ') do Inc(K);
    Result := Copy(L, 1, K - 1);
    System.Delete(L, 1, K - 1);
  end;
end;

{ Text of the code page of the screen as UTF-8 }
function FromPage(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] < #128 then Result := Result + S[I] else Result := Result + PlatUtf8(Ord(PlatByteToWide(Ord(S[I]))));
end;

{ Adds a line. The file keeps its letters, UTF-8 or the code page, unless those of the line are not in it }
procedure AddNote(var Text: AnsiString; const Name, Note: AnsiString);
var
  L, D: AnsiString;
  I, N: Integer;
  U: LongWord;
  C: Char;
begin
  L := Name;
  if (Pos(' ', L) > 0) or (Pos('"', L) > 0) then L := '"' + L + '"';
  L := L + Note;
  if (L[Length(L)] <> #10) then L := L + LineEnding;
  if not ValidUtf8(Text) then
  begin
    D := '';
    I := 1;
    while I <= Length(L) do
    begin
      N := PlatChar(@L[I], Length(L) - I + 1, U);
      if U < 128 then C := Chr(U) else C := PlatToPage(U);
      if (N = 0) or (C = #0) then Break;
      D := D + C;
      Inc(I, N);
    end;
    if I > Length(L) then L := D else Text := FromPage(Text);
  end;
  if (Text <> '') and (Text[Length(Text)] <> #10) then Text := Text + LineEnding;
  Text := Text + L;
end;

{ Takes the lines of this file out of Text and gives them back without the name }
function TakeNote(var Text: AnsiString; const Name: AnsiString): AnsiString;
var
  P, Q: Integer;
  L, N: AnsiString;
  Mine: Boolean;
begin
  Result := '';
  Mine := False;
  P := 1;
  if Copy(Text, 1, 3) = Bom then P := 4;
  while P <= Length(Text) do
  begin
    Q := P;
    while (Q <= Length(Text)) and (Text[Q] <> #10) do Inc(Q);
    L := Copy(Text, P, Q - P + 1);
    if Mine and not (L[1] in [' ', '.', #9]) then Mine := False
    else if not Mine and not (L[1] in [' ', '.', #9, #10, #13]) then
    begin
      N := CutName(L);
      Mine := LowerU(FromDos(N)) = LowerU(Name);
      if not Mine then L := '';
    end
    else if not Mine then L := '';
    if Mine then
    begin
      Result := Result + L;
      System.Delete(Text, P, Q - P + 1);
    end
    else P := Q + 1;
  end;
end;

procedure NotesFor(const Dir: ShortString; Files: PFilesCollection; Notes: Objects.PString);
var
  A, L: AnsiString;
  T: RawByteString;
  All: TStringList;
  P, Q, N, I: Integer;
  F: PFileRec;
begin
  U8On;
  All := TStringList.Create;
  try
    for I := 0 to Files^.Count - 1 do PFileRec(Files^.At(I))^.DIZ := nil;
    A := NotesOf(FromPanel(Dir), '');
    if (A = '') or not LoadBytes(A, MaxNotes, T) then Exit;
    Notes^ := ToPanel(A);
    P := 1;
    if Copy(T, 1, 3) = Bom then P := 4;
    N := 0;
    while P <= Length(T) do
    begin
      Q := P;
      while (Q <= Length(T)) and (T[Q] <> #10) do Inc(Q);
      L := TrimRight(Copy(T, P, Q - P));
      P := Q + 1;
      Inc(N);
      if (L = '') or (L[1] in [' ', '.', #9]) then
        if (Length(L) < 2) or (L[1] <> '.') or (L[2] <= ' ') then Continue;
      A := LowerU(FromDos(CutName(L)));
      L := Trim(L);
      if L = '' then Continue;
      if ValidUtf8(L) then L := ToDos(L);
      All.AddObject(A + #1 + L, System.TObject(PtrInt(N)));
    end;
    All.CaseSensitive := True;
    All.UseLocale := False;
    All.Duplicates := dupAccept;
    All.Sorted := True;
    for I := 0 to Files^.Count - 1 do
    begin
      F := Files^.At(I);
      A := LowerU(FromPanel(FileRecName(F))) + #1;
      All.Find(A, N);
      if (N >= All.Count) or (Copy(All[N], 1, Length(A)) <> A) then Continue;
      New(F^.DIZ);
      F^.DIZ^.DIZ := Objects.NewStr(Copy(All[N], Length(A) + 1, 255));
      F^.DIZ^.Owner := Notes;
      F^.DIZ^.Line := PtrInt(All.Objects[N]);
      F^.DIZ^.isDisposable := True;
    end;
  finally
    All.Free;
    U8Off;
  end;
end;

function SetNote(const Notes, Name, Text: ShortString): Boolean;
var
  A, N: AnsiString;
  T: RawByteString;
  S: AnsiString;
begin
  U8On;
  try
    A := FromPanel(Notes);
    N := FromPanel(Name);
    T := '';
    if Exists(A) and not LoadBytes(A, MaxNotes, T) then Exit(False);
    S := T;
    TakeNote(S, N);
    if Text <> '' then AddNote(S, N, ' ' + FromDos(Text));
    Result := (S = T) or SaveBytes(A, S);
  finally
    U8Off;
  end;
end;

{ Descriptions go with their files; Which: only of these (when they were shown).
  One that cannot be written at its new place stays at the old one, and the errors of the job say so }
procedure CarryNotes(J: TJob; Which: PCollection);
var
  I: Integer;
  A, B, Src, Dst, Note, Nm, Told: AnsiString;
  T: RawByteString;

  { Once for each file with descriptions, however many files were on their way }
  procedure Stays;
  var
    Why: AnsiString;
  begin
    Why := LastErr;
    if (Why <> '') and (Why[Length(Why)] <> '.') then Why := Why + '.';
    if Pos(#0 + B + #0, Told) > 0 then Exit;
    Told := Told + #0 + B + #0;
    SetLength(J.Errors, Length(J.Errors) + 1);
    J.Errors[High(J.Errors)] := B + ': ' + Why + ' ' + FromDos(Tr('The description was left behind.', 'Описание не перенесено.'));
  end;

begin
  Told := '';
  for I := 0 to High(J.Sources) do
  begin
    if (J.Ends[I] = '') or not J.Fine(J.Sources[I]) then Continue;
    if (Which <> nil) and (PFileRec(Which^.At(I))^.DIZ = nil) then Continue;
    A := NotesOf(ParentOf(J.Sources[I]), '');
    if (A = '') or SameName(A, J.Sources[I]) or not LoadBytes(A, 4 * 1024 * 1024, T) then Continue;
    Src := T;
    Note := TakeNote(Src, NameOf(J.Sources[I]));
    if Note = '' then Continue;
    if not ValidUtf8(T) then Note := FromPage(Note);
    B := NotesOf(ParentOf(J.Ends[I]), NameOf(A));
    Dst := '';
    if SameName(A, B) then begin if J.Kind = jkMove then Dst := Src else Dst := T end
    else if Exists(B) then
      if LoadBytes(B, 4 * 1024 * 1024, T) then Dst := T else begin Stays; Continue end;
    Nm := NameOf(J.Ends[I]);
    TakeNote(Dst, Nm);
    AddNote(Dst, Nm, Note);
    if not SaveBytes(B, Dst) then begin Stays; Continue end;
    if (J.Kind = jkMove) and not SameName(A, B) and (FMSetup.Options and fmoPreserveDesc = 0) then
      if Trim(Src) = '' then RemoveFile(A) else SaveBytes(A, Src);
  end;
end;

{ After every job: the tags follow, it can be taken back, the panels show it }
procedure JobOver(J: TJob);
var
  I: Integer;
begin
  U8On;
  try
    I := 0;
    { every pair starts a program; the tags of very many files are left }
    if Length(J.Moved) <= 400 then
      while I < High(J.Moved) do
      begin
        KeepTags(J.Moved[I], J.Moved[I + 1]);
        Inc(I, 2);
      end;
    Remember(J);
    if J.Kind = jkMove then CarryNotes(J, nil);
  finally
    U8Off;
  end;
  if J.Errors <> nil then ShowErrors(J.Errors);
  GlobalMessage(evCommand, cmPanelReread, nil);
end;

{ ---- F5 and F6 ---- }

{ "*.bak" for "letter.txt" is "letter.bak"; the last dot counts, and names may be long }
function ByMask(const Mask, Name: AnsiString): AnsiString;
var
  MB, ME, NB, NE: AnsiString;

  procedure Split(const S: AnsiString; out B, E: AnsiString);
  var
    I: Integer;
  begin
    I := Length(S);
    while (I > 1) and (S[I] <> '.') do Dec(I);
    if I > 1 then begin B := Copy(S, 1, I - 1); E := Copy(S, I + 1, MaxInt) end else begin B := S; E := '' end;
  end;

  function Fit(const M, S: AnsiString): AnsiString;
  var
    I, K: Integer;
  begin
    Result := '';
    K := 1;
    for I := 1 to Length(M) do
      case M[I] of
        '*': begin Result := Result + Copy(S, K, MaxInt); K := Length(S) + 1 end;
        '?':
          if K <= Length(S) then
          begin
            repeat
              Result := Result + S[K];
              Inc(K);
            until (K > Length(S)) or (Ord(S[K]) and $C0 <> $80);
          end;
      else
        Result := Result + M[I];
        if (K <= Length(S)) and (Ord(M[I]) and $C0 <> $80) then
          repeat Inc(K) until (K > Length(S)) or (Ord(S[K]) and $C0 <> $80);
      end;
  end;

begin
  if (Mask = '*') or (Mask = '*.*') then Exit(Name);
  Split(Mask, MB, ME);
  Split(Name, NB, NE);
  Result := Fit(MB, NB);
  if (Pos('.', Mask) = 0) and (NE <> '') then Result := Result + '.' + NE
  else begin
    NE := Fit(ME, NE);
    if NE <> '' then Result := Result + '.' + NE;
  end;
end;

procedure JobFiles(Files: PCollection; Owner: PView; Move: Boolean; FromTemp: Byte; const Typed: ShortString; Mode, Opts: Word);
const
  { cpmOverwrite, cpmAppend, cpmAskOver, cpmSkipAll, cpmRefresh }
  Policies: array[0..4] of TAnswer = (anReplace, anAppend, anCancel, anSkip, anNewer);
var
  Src, Dst: TStrings_;
  I: Integer;
  PF: PFileRec;
  Base, X, Dir, Nm, Why: AnsiString;
  J: TJob;
  K: TJobKind;
  Title: ShortString;
  S: string[1];
begin
  Src := nil; Dst := nil; J := nil; Why := '';
  if Move then K := jkMove else K := jkCopy;
  U8On;
  if SpotFrom <> nil then Src := Copy(SpotFrom, 0, Length(SpotFrom))
  else for I := 0 to Files^.Count - 1 do
  begin
    PF := Files^.At(I);
    Add_(Src, FullPath(FromPanel(MakeNormName(CnvString(PF^.Owner), FileRecName(PF))), ''));
  end;
  Base := ParentOf(Src[0]);
  if FromTemp <> 0 then Base := FullPath(FromPanel(CurrentDirectory), '');
  X := Trim(FromDos(Typed));
  Nm := NameOf(X);
  Dir := '';
  if X <> '' then Dir := FullPath(X, Base);
  if (Dir <> '') and ((SpotFrom <> nil) or SpotTarget(Dir, Src)) then
  begin
    { from an archive or another computer, to one, or both }
    if (Pos('*', Nm) > 0) or (Pos('?', Nm) > 0) then
    begin
      Dir := ParentOf(Dir);
      if (Nm = '*') or (Nm = '*.*') then Nm := ''
      else if Length(Src) = 1 then Nm := ByMask(Nm, NameOf(Src[0]))
      else Why := FromDos(Tr('Here only one file at a time can get a new name.', 'Здесь новое имя можно дать только одному файлу.'));
    end
    else Nm := '';
    if (Why = '') and not SpotTarget(Dir, Src) and (Nm = '') then PlaceFor(Src, X, Base, Dir, Nm, Why);
    if Why = '' then J := TSpotJob.Transfer(K, Src, Dir, Nm);
    U8Off;
    if J = nil then begin Fail_(Ru(Why)); Exit end;
    SpotRun(TSpotJob(J));
    if not J.Cancelled and (J.Errors = nil) and (Owner <> nil) then
      for I := 0 to Files^.Count - 1 do Message(Owner, evCommand, cmCopyUnselect, Files^.At(I));
    JobOver(J);
    J.Free;
    Exit;
  end;
  if (X <> '') and not (X[Length(X)] in [Sep{$IFDEF MSWINDOWS}, '/'{$ENDIF}]) and ((Pos('*', Nm) > 0) or (Pos('?', Nm) > 0)) then
  begin
    Dir := FullPath(Copy(X, 1, Length(X) - Length(Nm)), Base);
    if Copy(X, 1, Length(X) - Length(Nm)) = '' then Dir := Base;
    SetLength(Dst, Length(Src));
    for I := 0 to High(Src) do
    begin
      Dst[I] := JoinPath(Dir, ByMask(Nm, NameOf(Src[I])));
      Why := NameProblem(NameOf(Dst[I]));
      if Why <> '' then Break;
    end;
    if Why = '' then J := TJob.CreateTo(K, Src, Dst);
  end
  else if PlaceFor(Src, X, Base, Dir, Nm, Why) then J := TJob.Create(K, Src, Dir, Nm);
  U8Off;
  if J = nil then begin Fail_(Ru(Why)); Exit end;
  if (Mode <= High(Policies)) and (Mode <> 2) then J.SetPolicy(Policies[Mode]);
  J.Verify := Opts and $02 <> 0;
  if Move then Title := Tr('Moving', 'Перенос') else Title := Tr('Copying', 'Копирование');
  JobRun(J, Title);
  if not J.Cancelled then
    for I := 0 to High(Src) do
    begin
      if not J.Fine(Src[I]) then Continue;
      PF := Files^.At(I);
      if Owner <> nil then Message(Owner, evCommand, cmCopyUnselect, PF);
      if Move and (FromTemp <> 0) and (TempFiles <> nil) then TempFiles^.DeleteFile(PF);
    end;
  if not Move then
  begin
    U8On;
    if Opts and $04 <> 0 then CarryNotes(J, nil) else CarryNotes(J, Files);
    U8Off;
  end;
  JobOver(J);
  if (Dir <> '') and (Dir[1] in ['A'..'Z', 'a'..'z']) then
  begin
    S := UpCase(Dir[1]);
    GlobalMessage(evCommand, cmRereadTree, @S);
  end;
  if Owner <> nil then Message(Owner, evCommand, cmRecountDirs, nil);
  J.Free;
end;

{ ---- taking back ---- }

procedure CM_UndoFiles;
var
  K: TUndoKind;
  N, R: Integer;
  Name: AnsiString;
  S: ShortString;
  J: TJob;
begin
  if not UndoLast(K, N, R, Name) then
  begin
    MessageBox(^C + Tr('There is nothing to take back', 'Отменять нечего'), nil, mfInformation + mfOKButton);
    Exit;
  end;
  U8On;
  case K of
    ukCopy: S := Tr('Undo copying ', 'Отменить копирование: ');
    ukMove: S := Tr('Undo moving ', 'Отменить перенос: ');
    ukName: S := Tr('Undo renaming ', 'Отменить переименование: ');
  end;
  if N = 1 then S := S + CutCells(ToDos(Name), 60) else S := S + Tr(Num(N) + ' items', 'файлов ' + Num(N));
  S := S + '?';
  if K = ukCopy then S := S + ^M^C + Tr('The copies go to the trash.', 'Копии попадут в корзину.');
  if R > 0 then S := S + ^M^C + Num(R) + Tr(' replaced files do not come back.', ' заменённых файлов не вернуть.');
  U8Off;
  { as in the window: a question only when something goes to the trash or does not come back }
  if ((K = ukCopy) or (R > 0)) and (MessageBox(^C + Plain(S), nil, mfConfirmation + mfYesButton + mfNoButton) <> cmYes) then Exit;
  U8On;
  J := UndoJob;
  U8Off;
  if J = nil then begin Fail_(Tr('Nothing is left of it', 'От этого ничего не осталось')); Exit end;
  JobRun(J, Tr('Undoing', 'Отмена'));
  JobOver(J);
  J.Free;
end;

procedure NameChanged(const A, B: ShortString);
var
  N: AnsiString;
begin
  U8On;
  { what was typed may be in the letters of the screen }
  N := FullPath(FromPanel(B), '');
  if not Exists(N) then N := FullPath(FromDos(B), '');
  RememberName(FullPath(FromPanel(A), ''), N);
  U8Off;
end;

{ ---- many names ---- }

type
  PNamesBox = ^TNamesBox;
  TNamesBox = object(TDialog)
    Files, New_, Wrong: TStrings_;
    Lines: array[0..3] of PInputLine;
    Was: array[0..3] of ShortString;
    Letters: PRadioButtons;
    Regular: PCheckBoxes;
    WasL, WasR: Word;
    List: PToolList;
    Bad, Differ: Integer;
    Note: PParamText;
    NoteText: ShortString;
    NotePtr: Pointer;
    constructor Init(const AFiles: TStrings_);
    procedure Fill(Always: Boolean);
    procedure HandleEvent(var Event: TEvent); virtual;
    function  Valid(Command: Word): Boolean; virtual;
  end;

constructor TNamesBox.Init(const AFiles: TStrings_);
const
  En: array[0..3] of ShortString = ('~N~ew name', '~F~ind', '~R~eplace with', '~C~ount from');
  Rus: array[0..3] of ShortString = ('~И~мя', '~Н~айти', '~З~аменить на', '~С~чёт с');
var
  R: TRect;
  I, W, H: Integer;
  B: PScrollBar;
  S: ShortString;
begin
  W := Max(76, Min(100, Desktop^.Size.X - 4));
  H := Min(28, Desktop^.Size.Y - 1);
  R.Assign(0, 0, W, H);
  inherited Init(R, Tr('Rename ' + Num(Length(AFiles)) + ' files', 'Переименовать файлов: ' + Num(Length(AFiles))));
  Options := Options or ofCentered;
  HelpCtx := hcRenameMany;
  Files := AFiles;
  for I := 0 to 3 do
  begin
    if I = 3 then R.Assign(17, 5, 26, 6) else R.Assign(17, 2 + I, W - 3, 3 + I);
    New(Lines[I], Init(R, 200));
    Insert(Lines[I]);
    R.Assign(2, 2 + I, 16, 3 + I);
    Insert(New(PLabel, Init(R, Tr(En[I], Rus[I]), Lines[I])));
  end;
  R.Assign(28, 5, W - 24, 7);
  New(Letters, Init(R, NewSItem(Tr('~a~s it is', '~к~ак есть'), NewSItem(Tr('sma~l~l', '~м~алые'),
      NewSItem(Tr('CA~P~ITAL', '~Б~ОЛЬШИЕ'), NewSItem(Tr('~W~ords', 'С~л~ова'), nil))))));
  Insert(Letters);
  R.Assign(W - 23, 5, W - 3, 6);
  New(Regular, Init(R, NewSItem(Tr('regular e~x~pr.', '~в~ыражение'), nil)));
  Insert(Regular);
  R.Assign(2, 7, W - 2, 8);
  Insert(New(PStaticText, Init(R, Tr('[N] name [E] type [C3] counter, 3 digits [N2-5] letters 2 to 5 [Y][M][D]',
                                     '[N] имя [E] тип [C3] счётчик, 3 цифры [N2-5] буквы 2-5 [Y][M][D] дата'))));
  R.Assign(W - 3, 8, W - 2, H - 4);
  New(B, Init(R));
  Insert(B);
  R.Assign(2, 8, W - 3, H - 4);
  New(List, Init(R, 1, nil, B));
  Insert(List);
  NotePtr := @NoteText;
  R.Assign(2, H - 3, W - 28, H - 2);
  New(Note, Init(R, '%s', 1));
  Note^.SetData(NotePtr);
  Insert(Note);
  R.Assign(W - 27, H - 3, W - 14, H - 1);
  Insert(New(PButton, Init(R, Tr('Re~n~ame', '~Г~отово'), cmOK, bfDefault)));
  R.Assign(W - 13, H - 3, W - 2, H - 1);
  Insert(New(PButton, Init(R, Tr('Cancel', 'Отмена'), cmCancel, bfNormal)));
  S := '[N].[E]';
  Lines[0]^.SetData(S);
  S := '1';
  Lines[3]^.SetData(S);
  Lines[0]^.Select;
  Lines[0]^.SelectAll(True);
  Fill(True);
end;

procedure TNamesBox.Fill(Always: Boolean);
var
  N: TNaming;
  I, W: Integer;
  L, R: Word;
  Rows: TShorts;
  S: ShortString;
begin
  Letters^.GetData(L);
  Regular^.GetData(R);
  if (L <> WasL) or (R <> WasR) then Always := True;
  for I := 0 to 3 do if Lines[I]^.Data^ <> Was[I] then Always := True;
  if not Always then Exit;
  WasL := L; WasR := R;
  for I := 0 to 3 do Was[I] := Lines[I]^.Data^;
  U8On;
  N := UsualNaming;
  N.Pattern := FromDos(Was[0]);
  N.Find := FromDos(Was[1]);
  N.Put := FromDos(Was[2]);
  N.Start := StrToIntDef(Trim(Was[3]), 1);
  N.Letters := TLetters(L and 3);
  N.Regular := R and 1 <> 0;
  New_ := NewNames(Files, N, Wrong);
  Bad := 0; Differ := 0;
  Rows := nil;
  SetLength(Rows, Length(Files));
  W := (List^.Size.X - 6) div 2;
  for I := 0 to High(Files) do
  begin
    if New_[I] <> NameOf(Files[I]) then Inc(Differ);
    S := ToDos(New_[I]);
    if Wrong[I] <> '' then begin Inc(Bad); S := '! ' + Ru(Wrong[I]) + '  ' + S end
    else if New_[I] = NameOf(Files[I]) then S := '=';
    Rows[I] := FitCells(CutCells(ToDos(NameOf(Files[I])), W), W) + ' '#16' ' + S;
  end;
  U8Off;
  List^.Fill(Rows, List^.Focused);
  if Bad > 0 then NoteText := Num(Bad) + Tr(' names do not work yet', ' имён пока неверны')
  else if Differ = 0 then NoteText := Tr('Nothing changes yet', 'Пока ничего не меняется')
  else NoteText := Tr(Num(Differ) + ' new names. Ctrl-Z undoes it', 'Новых имён: ' + Num(Differ) + '. Ctrl-Z отменит');
  Note^.DrawView;
end;

procedure TNamesBox.HandleEvent(var Event: TEvent);
var
  I: Integer;
begin
  { up and down go through the fields, the list has its own }
  if (Event.What = evKeyDown) and ((Event.KeyCode = kbUp) or (Event.KeyCode = kbDown)) then
    for I := 0 to 3 do
      if Current = PView(Lines[I]) then
      begin
        if Event.KeyCode = kbUp then Lines[(I + 3) mod 4]^.Select else Lines[(I + 1) mod 4]^.Select;
        ClearEvent(Event);
        Exit;
      end;
  if (Event.What = evKeyDown) and ((Event.KeyCode = kbPgUp) or (Event.KeyCode = kbPgDn)) and (Current <> PView(List)) then
  begin
    List^.HandleEvent(Event);
    if Event.What = evKeyDown then
    begin
      if Event.KeyCode = kbPgUp then I := -List^.Size.Y else I := List^.Size.Y;
      List^.FocusItem(Max(0, Min(High(Files), List^.Focused + I)));
      ClearEvent(Event);
    end;
    Exit;
  end;
  inherited HandleEvent(Event);
  Fill(False);
end;

function TNamesBox.Valid(Command: Word): Boolean;
var
  I: Integer;
begin
  Result := inherited Valid(Command);
  if not Result or (Command <> cmOK) or (Bad = 0) then Exit;
  I := 0;
  while (I < High(Wrong)) and (Wrong[I] = '') do Inc(I);
  List^.FocusItem(I);
  Result := False;
end;

function ManyChosen(AFP: Pointer): Boolean;
begin
  Result := PFilePanelRoot(AFP)^.SelNum > 1;
end;

procedure CM_RenameMany(AFP: Pointer);
var
  L, A, B: TStrings_;
  D: PNamesBox;
  C: Word;
  J: TJob;
begin
  U8On;
  if PFilePanelRoot(AFP)^.Drive^.DriveType = dtPlace then L := SpotChosen(AFP) else L := Chosen(AFP, False);
  U8Off;
  if L = nil then Exit;
  New(D, Init(L));
  C := Desktop^.ExecView(D);
  J := nil;
  U8On;
  if (C = cmOK) and (D^.Bad = 0) and Renaming(L, D^.New_, A, B) then 
    if InSpot(A[0]) then J := TSpotJob.Rename(SpotPairs(A, B)) else J := TJob.CreateTo(jkMove, A, B);
  U8Off;
  D^.List^.Rows := nil;
  D^.Files := nil; D^.New_ := nil; D^.Wrong := nil;
  Dispose(D, Done);
  if J = nil then Exit;
  JobRun(J, Tr('Renaming', 'Переименование'));
  JobOver(J);
  J.Free;
end;

end.
