{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the file under the cursor, beside the
//  panels
//
//  In a very wide terminal two panels need only a part of the width. What is
//  over shows the chosen file: its text, the picture, the first page of a
//  document, the files of a folder. The window does the same, see
//  DrawPreview in gui/dngview.inc; where it stands is decided in DBLWND.PAS.
//
//  It never gets a file that is not on this computer.
//
//  What was said about U8On and U8Off in TAGMETA.PAS is true here as well.
//
/////////////////////////////////////////////////////////////////////////}
unit PeekView;
{$MODE OBJFPC}{$H+}

interface

uses
  dngfs, dngtext, dngpdf, dngpic, Objects, Drivers, Views;

type
  TPeekKind = (pkNothing, pkNotHere, pkAway, pkUnread, pkFolder, pkEmpty, pkText, pkBytes, pkPicture, pkPages);

  PPeekView = ^TPeekView;
  TPeekView = object(TView)
    Kind: TPeekKind;
    Path: AnsiString;                    { what is shown; UTF-8 }
    Of_: ShortString;                    { the same, as the panel names it }
    { one, but not in here: the fields of a view are packed, and an ARM processor ends a program that
      stores a time at an odd address }
    E: array of TEntry;
    Since: QWord;                        { it has been chosen since then, and is not read yet; 0: it is }
    Files: TEntries;
    Text: TStrings_;                     { the lines, as wide as RowsW }
    RowsW, Cols: Integer;
    Doc: TDoc;
    Pic: TPicture;
    Pages: TPdfDoc;
    PicId: Integer;
    constructor Init(var R: TRect);
    destructor Done; virtual;
    procedure Draw; virtual;
    function  GetPalette: PPalette; virtual;
    procedure Poll;
  private
    function  Chosen: ShortString;
    procedure Drop;
    procedure Read_;
    procedure Fold;
    procedure Body(Y, H: Integer; var B: TDrawBuffer; First: LongWord);
  end;

{ Is it text with long lines, to be read and not to be looked at? Name: as in a panel }
function  ProseFile(const Name: ShortString): Boolean;
{ Whenever dn has nothing to do }
procedure PeekIdle;
{ It wants to be called now }
function  PeekDue: Boolean;

implementation

uses
  SysUtils, Math, dngwin, dnglay, dngtool, dngspot, dngday, Advance, FlPanel, FlPanelX, FilesCol, DnPlat, TagMeta, MailView;

const
  Rest = 160;                            { moving quickly through files should not read each of them }
  Most = 65536;                          { bytes of a text }

var
  All: array of PPeekView;               { one for each window with panels }
  Last: QWord = 0;

function T8(const En, Ru: ShortString): AnsiString;
begin
  Result := FromDos(Tr(En, Ru));
end;

{ As much of it as fits }
procedure Say8(var B: TDrawBuffer; X, W: Integer; const S: AnsiString; C: Byte);
begin
  if W <= 0 then Exit;
  if (Chars(S, Length(S)) > W) and (W > 12) then PutLong(B, X, W, Copy(S, 1, AtCol(S, W - 3)) + '...', C) else PutLong(B, X, W, S, C);
end;

function ProseFile(const Name: ShortString): Boolean;
var
  D: TDoc;
begin
  Result := False;
  U8On;
  D := TDoc.Create;
  try
    if D.Load(FullPath(FromPanel(Name), ''), 16384) then Result := not D.IsBinary and Prose(D);
  finally
    D.Free;
    U8Off;
  end;
end;

constructor TPeekView.Init(var R: TRect);
begin
  inherited Init(R);
  Kind := pkNothing; Path := ''; Of_ := ''; Since := 0; PicId := 0; RowsW := 0; Cols := 1;
  Files := nil; Text := nil; Doc := nil; Pic := nil; Pages := nil;
  EventMask := 0;
  E := nil; SetLength(E, 1);
  SetLength(All, Length(All) + 1); All[High(All)] := @Self;
end;

destructor TPeekView.Done;
var
  I: Integer;
begin
  for I := High(All) downto 0 do if All[I] = @Self then System.Delete(All, I, 1);
  Drop;
  Path := ''; E := nil;
  inherited Done;
end;

function TPeekView.GetPalette: PPalette;
const
  { of the window with the panels: text, a name, the edge }
  Pal: String[3] = #13#12#1;
begin
  Result := @Pal;
end;

procedure TPeekView.Drop;
begin
  PlatPictureEnd(PicId);
  FreeAndNil(Doc); FreeAndNil(Pic); FreeAndNil(Pages);
  Files := nil; Text := nil; RowsW := 0;
end;

{ The file under the cursor of the panel that is used }
function TPeekView.Chosen: ShortString;
var
  FP: PFilePanelRoot;
  R: PFileRec;
begin
  Result := '';
  if (Owner = nil) or (Owner^.Current = nil) or (TypeOf(Owner^.Current^) <> TypeOf(TFilePanel)) then Exit(Of_);
  FP := PFilePanelRoot(Owner^.Current);
  if (FP^.Files = nil) or (FP^.ScrollBar = nil) or (FP^.ScrollBar^.Value >= FP^.Files^.Count) then Exit;
  R := FP^.Files^.At(FP^.ScrollBar^.Value);
  if (R = nil) or (R^.Owner = nil) then Exit;
  Result := MakeNormName(R^.Owner^, FileRecName(R));
end;

procedure TPeekView.Read_;
begin
  Since := 0;
  Kind := pkNotHere;
  if InSpot(Path) or not Stat(Path, E[0], True) then Exit;
  if E[0].IsDir then
  begin
    if ListDir(Path, Files) then Kind := pkFolder else Kind := pkUnread;
    Exit;
  end;
  if OnlyAway(Path) then begin Kind := pkAway; Exit end;
  if E[0].Size = 0 then begin Kind := pkEmpty; Exit end;
  if PdfHere and IsPicture(Path) then
  begin
    Kind := pkPicture;
    Pic := TPicture.Create;
    Pic.Open(Path);
    Exit;
  end;
  if PdfHere and IsPaper(Path) then
  begin
    Kind := pkPages;
    Pages := TPdfDoc.Create;
    Pages.Open(Path);
    Exit;
  end;
  Doc := TDoc.Create;
  if not Doc.Load(Path, Most) then begin FreeAndNil(Doc); Kind := pkUnread end
  else if Doc.IsBinary then Kind := pkBytes
  else Kind := pkText;
end;

procedure TPeekView.Poll;
var
  S: ShortString;
  W_: TPdfWhat;
  Good, New_: Boolean;
  R: RawByteString;
  Page: TWebPage;
  I: Integer;
begin
  if (State and sfVisible = 0) or (Size.X < 8) then Exit;
  S := Chosen;
  New_ := False;
  U8On;
  if S <> Of_ then
  begin
    Of_ := S;
    Drop;
    Kind := pkNothing; Path := ''; Since := 0;
    if S <> '' then
    begin
      { the size and the date are known at once, the rest when the cursor stays }
      Path := FullPath(FromPanel(S), '');
      Since := NowMs;
      if InSpot(Path) or not Stat(Path, E[0], True) then Read_;
    end;
    New_ := True;
  end
  else if (Since > 0) and (NowMs - Since >= Rest) then begin Read_; New_ := True end
  else if (Kind = pkPicture) and (Pic <> nil) then
  begin
    if Pic.Tick then
    begin
      New_ := True;
      { a picture that moves would never leave the terminal alone }
      Pic.Still := True;
      if not Pic.Ready then begin FreeAndNil(Pic); Kind := pkUnread end;
    end
    else if Pic.Doc.Gone and not Pic.Ready then begin FreeAndNil(Pic); Kind := pkUnread; New_ := True end;
  end
  else if (Kind = pkPages) and (Pages <> nil) then
    if Pages.Poll(W_, Good, R) then
    begin
      New_ := True;
      if Good and (W_ = pwOpen) and not Pages.NeedPass and (Pages.Pages > 0) then
        Pages.Post(pwText, ['text', '1', IntToStr(EnsureRange(Size.X - 2, 20, 100)), '0'])
      else if Good and (W_ = pwText) then
      begin
        Page := ParseWeb(R);
        SetLength(Text, Length(Page.Lines));
        for I := 0 to High(Text) do Text[I] := Page.Lines[I].Text;
        RowsW := -1;                     { the engine has folded them }
      end;
    end
    else if Pages.Gone and (Text = nil) then begin FreeAndNil(Pages); Kind := pkUnread; New_ := True end;
  U8Off;
  if New_ then DrawView;
end;

{ The lines as wide as there is room. Long text to read stands in columns, like in a newspaper }
procedure TPeekView.Fold;
var
  I, J, N, W, P: Integer;
  F: TFolds;
  S: AnsiString;
begin
  Cols := 1;
  if RowsW < 0 then Exit;
  if Prose(Doc) then Cols := EnsureRange(Size.X div 80, 1, 4);
  W := (Size.X - 1) div Cols - 2;
  if W = RowsW then Exit;
  RowsW := W;
  Text := nil; N := 0;
  for I := 0 to Doc.Count - 1 do
  begin
    S := Printable(Doc.Lines[I]);
    { a program keeps its lines }
    if Doc.Kind = kCode then F := nil else F := Folds(S, W);
    if Length(F) < 1 then SetLength(F, 1);
    for J := 0 to High(F) do
    begin
      if N > High(Text) then SetLength(Text, N * 2 + 64);
      P := AtCol(S, F[J]);
      if J < High(F) then Text[N] := TrimRight(Copy(S, P + 1, AtCol(S, F[J + 1]) - P)) else Text[N] := Copy(S, P + 1, MaxInt);
      Inc(N);
    end;
    if N > 2000 then Break;
  end;
  SetLength(Text, N);
end;

{ Row Y of H below the head }
procedure TPeekView.Body(Y, H: Integer; var B: TDrawBuffer; First: LongWord);
var
  I, J, K, X, W, N: Integer;
  S: AnsiString;

  procedure Tell(const T: AnsiString);
  begin
    if Y = 1 then Say8(B, 1, Size.X - 2, T, GetColor(1));
  end;

begin
  case Kind of
    pkNothing: if Since > 0 then Tell(T8('Opening...', #142#226#170#224#235#162#160#165#226#225#239'...'));
    pkNotHere: Tell(T8('F3 gets it and shows it', 'F3 - '#175#174#171#227#231#168#226#236' '#168' '#175#174#170#160#167#160#226#236));
    pkAway: Tell(T8('Only in the cloud: F3 gets it and shows it', #146#174#171#236#170#174' '#162' '#174#161#171#160#170#165': F3 - '#175#174#171#227#231#168#226#236));
    pkUnread: Tell(T8('It cannot be read', #141#165' '#231#168#226#160#165#226#225#239));
    pkEmpty: Tell(T8('It is empty', #143#227#225#226#174));
    pkFolder:
      begin
        if Files = nil then begin Tell(T8('It is empty', #143#227#225#226#174)); Exit end;
        W := Size.X div EnsureRange((Length(Files) + H - 1) div H, 1, Max(Size.X div 30, 1));
        if W > 64 then W := 64;
        for K := 0 to Size.X div W - 1 do
        begin
          I := K * H + Y;
          { folders first }
          N := 0;
          for J := 0 to High(Files) do if Files[J].IsDir then Inc(N);
          if I < N then begin J := -1; repeat Inc(J); if Files[J].IsDir then Dec(I) until I < 0 end
          else if I <= High(Files) then begin Dec(I, N); J := -1; repeat Inc(J); if not Files[J].IsDir then Dec(I) until I < 0 end
          else Break;
          X := K * W + 1;
          if Files[J].IsDir then
            Say8(B, X, W - 2, Files[J].Name + DirectorySeparator, GetColor(2))
          else begin
            S := HumanSize(Files[J].Size);
            Say8(B, X, W - 4 - Length(S), Files[J].Name, GetColor(1));
            Say8(B, X + W - 3 - Length(S), Length(S), S, GetColor(1));
          end;
        end;
      end;
    pkText:
      begin
        W := (Size.X - 1) div Cols;
        for K := 0 to Cols - 1 do
          if K * H + Y <= High(Text) then Say8(B, 1 + K * W, W - 2 + Ord(Cols = 1), Text[K * H + Y], GetColor(1));
      end;
    pkPages:
      if Text <> nil then begin if Y <= High(Text) then Say8(B, 1, Size.X - 2, Text[Y], GetColor(1)) end
      else if Pages = nil then Tell(T8('It cannot be read', #141#165' '#231#168#226#160#165#226#225#239))
      else if Pages.NeedPass then Tell(T8('F3 asks for its password', 'F3 - '#162#162#165#225#226#168' '#175#160#224#174#171#236))
      else if Pages.Sheets > 0 then Tell(T8('A workbook. F3 shows its sheets', #146#160#161#171#168#230#160'. F3 - '#175#174#170#160#167#160#226#236))
      else if Pages.Idle then Tell(T8('There are no words on its first page. F3 opens it', #141#160' '#175#165#224#162#174#169' '#225#226#224#160#173#168#230#165' '#173#165#226' '#226#165#170#225#226#160'. F3 - '#174#226#170#224#235#226#236))
      else Tell(T8('Opening...', #142#226#170#224#235#162#160#165#226#225#239'...'));
    pkPicture:
      if First > 0 then for X := 0 to Size.X - 1 do B[X] := (First + LongWord(Y * Size.X + X)) shl 16 or PlatPicAttr shl 8
      else Tell(T8('Opening...', #142#226#170#224#235#162#160#165#226#225#239'...'));
    pkBytes:
      begin
        N := (Size.X - 12) div 4;
        if N >= 16 then N := N and not 7;
        if N < 4 then Exit;
        S := IntToHex(Int64(Y) * N, 8) + '  ';
        for I := Y * N + 1 to (Y + 1) * N do if I <= Length(Doc.Raw) then S := S + IntToHex(Ord(Doc.Raw[I]), 2) + ' ' else S := S + '   ';
        if Y * N < Length(Doc.Raw) then
        begin
          for I := Y * N + 1 to Min((Y + 1) * N, Length(Doc.Raw)) do
            if Doc.Raw[I] in [' '..'~'] then S := S + Doc.Raw[I] else S := S + '.';
          Say8(B, 1, Size.X - 1, S, GetColor(1));
        end;
      end;
  end;
end;

procedure TPeekView.Draw;
var
  B: TDrawBuffer;
  Y, H, I, N, Nd: Integer;
  First: LongWord;
  S: AnsiString;
begin
  U8On;
  H := Size.Y - 3;
  First := 0;
  if Kind = pkText then Fold;
  if (Kind = pkPicture) and (Pic <> nil) and Pic.Ready and (H > 0) then
  begin
    Pic.SetView(Size.X, H * 2);
    if Pic.Paint($808080, $A0A0A0, 0, 4) then First := PlatPicture(PicId, Size.X, H, @Pic.Pix[0]);
  end
  else PlatPictureEnd(PicId);
  for Y := 0 to Size.Y - 1 do
  begin
    MoveChar(B, ' ', GetColor(1), Size.X);
    if Path <> '' then
      case Y of
        0: Say8(B, 1, Size.X - 2, NameOf(Path), GetColor(2));
        1:
          begin
            S := '';
            if Kind = pkFolder then
            begin
              N := 0; Nd := 0;
              for I := 0 to High(Files) do if Files[I].IsDir then Inc(Nd) else Inc(N);
              S := FromDos(Many(Nd, 'folder', 'folders', #175#160#175#174#170)) + ', ' + FromDos(Many(N, 'file', 'files', #228#160#169#171#174#162));
            end
            else if Kind <> pkNotHere then S := HumanSize(E[0].Size);
            if (Kind = pkPicture) and (Pic <> nil) and Pic.Ready then S := S + ', ' + Pic.About;
            if (Kind = pkPages) and (Pages <> nil) and (Pages.Pages > 0) then S := S + ', ' + FromDos(Many(Pages.Pages, 'page', 'pages', #225#226#224#160#173#168#230));
            if (Kind <> pkNotHere) and (E[0].Time > 0) then S := S + ', ' + DateNear(E[0].Time) + ' ' + ClockText(E[0].Time);
            Say8(B, 1, Size.X - 2, S, GetColor(1));
          end;
        2: MoveChar(B, #196, GetColor(1), Size.X);
      else Body(Y - 3, H, B, First);
      end;
    U8Off;
    WriteLine(0, Y, Size.X, 1, B);
    U8On;
  end;
  U8Off;
end;

procedure PeekIdle;
var
  I: Integer;
begin
  if (All = nil) or (NowMs - Last < 40) then Exit;
  Last := NowMs;
  for I := High(All) downto 0 do
    if (All[I]^.Owner <> nil) and All[I]^.Owner^.GetState(sfActive) then All[I]^.Poll;
end;

function PeekDue: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(All) do
    with All[I]^ do
      if (State and sfVisible <> 0) and ((Since > 0) or (Kind = pkPicture) and (Pic <> nil) and not Pic.Ready or
         (Kind = pkPages) and (Pages <> nil) and not Pages.Idle) then Exit(NowMs - Last >= 40);
end;

end.
