{ Pictures: one after the other in the whole window, larger and smaller, and changing them. What
  does not depend on how it is drawn is in dngpic.pas. Included by dngapp.pas; the terminal
  interface has the same keys in PICVIEW.PAS. }

{ Change: the list of changes is open at once }
procedure TApp.OpenPicture(const F: AnsiString; Change: Boolean);
var
  I: Integer;
  E: PEntry;
begin
  if Pict = nil then Pict := TPicture.Create;
  Pict.Files := nil; Pict.At_ := 0;
  if SameName(ParentOf(F), P[Act].Path) then
    for I := 0 to High(P[Act].V) do
    begin
      E := P[Act].At(I);
      if E^.IsDir or not IsPicture(E^.Name) then Continue;
      if E^.Name = NameOf(F) then Pict.At_ := Length(Pict.Files);
      Push(Pict.Files, E^.Name);
    end;
  PxFolder := ParentOf(F);
  if Pict.Files = nil then Push(Pict.Files, NameOf(F));
  PxChange := Change;
  PxBroken := False;
  Screen := scPics; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Pict.Open(F);
  Dirty := True;
end;

procedure TApp.ClosePicture;
var
  N: AnsiString;
begin
  N := Pict.Name;
  FreeAndNil(Pict);
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Load(Act, P[Act].Path, N);
  Load(1 - Act, P[1 - Act].Path, '');
  PvPath := '';
end;

{ 0: back to the panels; otherwise the picture so many further }
procedure TApp.PxLeave(Where: Integer);
var
  N: Integer;
begin
  PxThen := Where;
  if Pict.Dirty then
  begin
    Confirm(cfPicLeave, 'Save changes to ' + Pict.Name + '?', [], ['Save', 'Discard', 'Cancel'], False);
    Exit;
  end;
  if Where = 0 then begin ClosePicture; Exit end;
  N := Pict.At_ + Where;
  if N < 0 then begin N := 0; Say('This is the first picture') end
  else if N > High(Pict.Files) then begin N := High(Pict.Files); Say('This is the last picture') end
  else if not MsgBad then Msg := '';
  if N = Pict.At_ then Exit;
  Pict.At_ := N;
  PxChange := False; PxBroken := False;
  Pict.Open(JoinPath(PxFolder, Pict.Files[N]));
end;

procedure TApp.PxTick;
begin
  if not Pict.Tick then Exit;
  Dirty := True;
  if Pict.Ready then
  begin
    if PxChange then PxList;
    PxChange := False;
  end
  else PxBroken := True;
end;

{ What can be done to it }
procedure TApp.PxList;
var
  I: Integer;
begin
  PdHeads := nil;
  SetLength(PdHeads, Length(PicChanges));
  for I := 0 to High(PdHeads) do begin PdHeads[I].Level := 1; PdHeads[I].Page := 0; PdHeads[I].Title := PicChanges[I][0] end;
  Ov := ovHeads;
  List := 0; ListTop := 0;
end;

{ Good: what the engine said }
procedure TApp.PxDid(Good: Boolean; const Note: AnsiString);
begin
  Dirty := True;
  if Pict.Doc.Gone then
  begin
    Say('The reader stopped at ' + Pict.Name + '. The file may be damaged.', True);
    FreeAndNil(Pict); Screen := scPanels; Ov := ovNone;
  end
  else if Good then Say(Note) else Say('Not changed: ' + Pict.Doc.Err, True);
end;

procedure TApp.PxPick(I: Integer);
begin
  Ov := ovNone;
  case I of
    0: begin Pict.CropStart; Msg := '' end;
    1: Ask(prPicSize, 'Size of ' + Pict.Name, 'It is ' + IntToStr(Pict.W) + ' x ' + IntToStr(Pict.H) + ' now. A width, both, or a part like 50%', 'Change', IntToStr(Pict.W));
    2: begin Pict.LightStart; Msg := '' end;
    3: PxDid(Pict.Grey, 'Made it grey');
    4: PxDid(Pict.Turn(270), 'Turned it left');
    5: PxDid(Pict.Turn(90), 'Turned it right');
    6: PxDid(Pict.Flip(False), 'Mirrored it');
    7: PxDid(Pict.Flip(True), 'Mirrored it');
    8: if Pict.CanUndo then PxDid(Pict.Undo(False), 'Took back one step') else Say('There is nothing to undo');
    9: if Pict.CanRedo then PxDid(Pict.Undo(True), 'Did it again') else Say('There is nothing to do again');
  end;
end;

procedure TApp.PxSaveAs;
var
  F: AnsiString;
begin
  F := Pict.Doc.Path;
  if Pict.Cannot(F) <> '' then if Pict.Moves then F := ChangeFileExt(F, '.gif') else F := ChangeFileExt(F, '.png');
  if not SameName(F, Pict.Doc.Path) and Exists(F) then F := FreeName_(F);
  Ask(prPicSave, 'Save ' + Pict.Name + ' as', 'The ending says which kind: png, jpg, webp, gif, tif, bmp, ico', 'Save', F, True);
end;

{ How: 0 asks first, 1 does it }
procedure TApp.PxSave(How: Integer);
var
  F, L: AnsiString;
begin
  F := Pict.Doc.Path;
  if not Pict.Dirty then begin Say('There is nothing to save'); Exit end;
  if Pict.Cannot(F) <> '' then begin PxSaveAs; Exit end;
  if How = 0 then
  begin
    L := Pict.Warning(F);
    if L <> '' then begin Confirm(cfPicOver, 'Replace ' + Pict.Name + '?', [L], ['Save another file', 'Replace', 'Cancel'], False); Exit end;
    if Pict.Doc.Stale then
    begin
      Confirm(cfPicOver, Pict.Name + ' was changed by another program', ['Saving replaces those changes with your version.'],
              ['Save another file', 'Replace', 'Cancel'], False);
      Exit;
    end;
  end;
  PxWrite(F);
end;

procedure TApp.PxWrite(const F: AnsiString);
begin
  if not Pict.Save(F) then begin PxThen := 0; PxQuit := False; Say('Not saved: ' + Pict.Doc.Err, True); Exit end;
  if SameName(ParentOf(F), PxFolder) and (Pict.Files[Pict.At_] <> NameOf(F)) then
  begin
    { the new one stands beside the old one }
    Insert(NameOf(F), Pict.Files, Pict.At_ + 1);
    Inc(Pict.At_);
  end;
  Say('Saved ' + NameOf(F)); SavedTo(F);
  if PxQuit then begin PxQuit := False; PxLeave(PxThen) end;
end;

procedure TApp.PxConfirm(K: TConfirm; B: Integer);
begin
  case K of
    cfPicLeave:
      if B = 0 then begin PxQuit := True; PxSave(0) end
      else if B = 1 then begin Pict.Dirty := False; PxLeave(PxThen) end;
    cfPicOver: if B = 0 then PxSaveAs else if B = 1 then PxSave(1) else PxQuit := False;
    cfPicThere: if B = 0 then PxWrite(PxTo) else PxQuit := False;
  end;
end;

procedure TApp.PxPrompt(const X: AnsiString; out Why: AnsiString);
var
  A, B: Integer;
  F: AnsiString;
begin
  Why := '';
  case PrKind of
    prPicSize:
      begin
        Why := ReadSize(X, Pict.W, Pict.H, A, B);
        if Why = '' then PxDid(Pict.Size(A, B), 'Now ' + IntToStr(A) + ' x ' + IntToStr(B));
      end;
    prPicSave:
      begin
        if Trim(X) = '' then begin Why := 'Type a name first.'; Exit end;
        F := FullPath(X, PxFolder);
        if DirExists_(F) then begin Why := 'This is a folder. Type the name of a file.'; Exit end;
        if not DirExists_(ParentOf(F)) then begin Why := 'There is no such folder.'; Exit end;
        Why := Pict.Cannot(F);
        if Why <> '' then Exit;
        if Exists(F) and not SameName(F, Pict.Doc.Path) then
        begin
          PxTo := F;
          Confirm(cfPicThere, NameOf(F) + ' already exists', ['It would be replaced.'], ['Replace', 'Cancel'], True);
          Exit;
        end;
        PxWrite(F);
      end;
  end;
end;

{ ---- drawing ---- }

function TApp.PxPaper: TColor;
begin
  case PxGround of
    1: Result := $FFFFFFFF;
    2: Result := $FF000000;
  else Result := T.PanelOff;
  end;
end;

{ The second colour of the squares that show through }
procedure TApp.PxSquares(G0: TColor; out G1: TColor);
begin
  if Contrast(G0, $FF000000) > 4 then G1 := Mix(G0, $FF000000, 30) else G1 := Mix(G0, $FFFFFFFF, 30);
end;

procedure TApp.DrawPicture;
var
  R, Q: TRect;
  G0, G1, Shade: TColor;
  B: TPicBox;
  L: AnsiString;
  I, X, Y, W_: Integer;
begin
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  L := Pict.About;
  if Pict.Ready then L := L + ', ' + IntToStr(Round(Pict.Scale * 100)) + '%';
  if Length(Pict.Files) > 1 then
  begin
    if L <> '' then L := ', ' + L;
    L := IntToStr(Pict.At_ + 1) + ' of ' + IntToStr(Length(Pict.Files)) + L;
  end;
  if Pict.Dirty then DrawDocHead(icImage, Pict.Name + ' *', L, T.Image) else DrawDocHead(icImage, Pict.Name, L, T.Image);
  PxArea := RectOf(R.X + D(1), R.Y + D(1), R.W - D(2), R.H - D(2));
  C.Fill(R.X, R.Y, R.W, R.H, PxPaper);
  if Pict.Ready then
  begin
    Pict.SetView(PxArea.W, PxArea.H);
    G0 := PxPaper;
    PxSquares(G0, G1);
    if Pict.Paint(G0, G1, G0, D(10)) then C.Picture(Pict.Pix, Pict.VW, Pict.VH, PxArea.X, PxArea.Y, Pict.VW, Pict.VH)
    else if Pict.Doc.Gone then begin PxDid(False, ''); DrawPanels; Exit end
    else Txt(faSans, fs, R.X + D(16), R.Y + D(30), 'It cannot be drawn: ' + Pict.Doc.Err, T.Dim);
    Hit(PxArea, hkText, 0, 0);
  end
  else if PxBroken then
  begin
    Q := RectOf(R.X + D(16), R.Y + D(14), R.W - D(32), D(24));
    C.Round(Q.X - D(8), Q.Y - D(2), Q.W + D(16), D(26), R_(6), T.Panel);
    Txt(faSans, fs, Q.X, Q.Y + D(16), FitText(faSans, fs * S, 'This picture cannot be shown: ' + Pict.Doc.Err, Q.W, fitEnd), T.Text);
  end;
  if (Pict.Work = paCrop) and Pict.Ready then
  begin
    B := Pict.BoxSeen;
    Q := RectOf(PxArea.X + B.X, PxArea.Y + B.Y, B.W, B.H);
    Shade := $98000000;
    C.Clip(PxArea);
    C.Fill(PxArea.X, PxArea.Y, PxArea.W, Q.Y - PxArea.Y, Shade);
    C.Fill(PxArea.X, Q.Y + Q.H, PxArea.W, PxArea.Y + PxArea.H - Q.Y - Q.H, Shade);
    C.Fill(PxArea.X, Q.Y, Q.X - PxArea.X, Q.H, Shade);
    C.Fill(Q.X + Q.W, Q.Y, PxArea.X + PxArea.W - Q.X - Q.W, Q.H, Shade);
    if (Q.W > D(90)) and (Q.H > D(90)) then
      for I := 1 to 2 do
      begin
        C.Fill(Q.X + Q.W * I div 3, Q.Y, 1, Q.H, $50FFFFFF);
        C.Fill(Q.X, Q.Y + Q.H * I div 3, Q.W, 1, $50FFFFFF);
      end;
    C.Frame(Q.X - D(2), Q.Y - D(2), Q.W + D(4), Q.H + D(4), 0, D(2), T.Accent);
    L := IntToStr(Pict.Box.W) + ' x ' + IntToStr(Pict.Box.H);
    W_ := Round(TW(faSemi, fs, L)) + D(20);
    X := Q.X + (Q.W - W_) div 2; Y := Q.Y + Q.H + D(8);
    if Y + D(26) > PxArea.Y + PxArea.H then Y := Q.Y + Q.H - D(34);
    C.Round(X, Y, W_, D(26), R_(6), T.Accent);
    Txt(faSemi, fs, X + D(10), Y + D(18), L, T.OnAccent);
    C.NoClip;
  end;
  if (Pict.Work = paLight) and Pict.Ready then PxLightBox;
  C.Frame(R.X, R.Y, R.W, R.H, 0, S, T.Line);
  { over the picture, which should not jump }
  if Msg <> '' then
  begin
    C.Fill(R.X, R.Y + R.H - D(31), R.W, D(31), T.Panel);
    C.Frame(R.X, R.Y + R.H - D(31), R.W, D(31), 0, S, T.Line);
    DrawShell(R.Y + R.H - D(31));
  end;
  case Pict.Work of
    paCrop: BarCells(['Esc', 'Enter', 'Up', 'Shift+Up', 'Ctrl+Up'], ['Cancel', 'Cut out', 'Move', 'Size', 'One pixel']);
    paLight: BarCells(['Esc', 'Enter', 'Up', 'Down', 'Left', 'Right', '0'], ['Cancel', 'Keep', 'Before', 'Next', 'Less', 'More', 'As it was']);
  else
    if C.W < D(1000) then BarCells(['Esc', 'Left', 'Right', 'F4', 'F2', 'F8'], ['Close', 'Previous', 'Next', 'Change', 'Save', 'Background'])
    else BarCells(['Esc', 'Left', 'Right', 'Ctrl+=', 'Ctrl+-', 'Ctrl+0', 'Ctrl+1', 'F4', 'F2', 'F8'],
             ['Close', 'Previous', 'Next', 'Larger', 'Smaller', 'Fit', 'True size', 'Change', 'Save', 'Background']);
  end;
end;

{ Three bars over the lower end of the picture }
procedure TApp.PxLightBox;
var
  Q, B: TRect;
  I, X, M: Integer;
  V: AnsiString;
begin
  Q.W := D(420);
  if Q.W > PxArea.W - D(20) then Q.W := PxArea.W - D(20);
  Q.H := D(108);
  Q.X := PxArea.X + (PxArea.W - Q.W) div 2; Q.Y := PxArea.Y + PxArea.H - Q.H - D(14);
  C.Shadow(Q.X, Q.Y, Q.W, Q.H, R_(10), D(20), D(5), 90);
  C.Round(Q.X, Q.Y, Q.W, Q.H, R_(10), T.Raised);
  C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(10), S, T.Line);
  for I := 0 to 2 do
  begin
    X := Q.Y + D(12) + I * D(29);
    if I = Pict.LightAt then
    begin
      C.Round(Q.X + D(8), X, Q.W - D(16), D(26), R_(6), WithAlpha(T.Accent, 40));
      Txt(faSemi, fs, Q.X + D(18), X + D(18), PicLights[I], T.Text);
    end
    else Txt(faSans, fs, Q.X + D(18), X + D(18), PicLights[I], T.Text);
    V := IntToStr(Pict.Light[I]);
    if Pict.Light[I] > 0 then V := '+' + V;
    TxtR(faSans, fs, Q.X + Q.W - D(18), X + D(18), V, T.Text, True);
    B := RectOf(Q.X + D(112), X + D(11), Q.W - D(180), D(4));
    C.Round(B.X, B.Y, B.W, B.H, D(2), T.Line);
    M := B.X + B.W div 2;
    if Pict.Light[I] >= 0 then C.Fill(M, B.Y, B.W * Pict.Light[I] div 200, B.H, T.Accent)
    else C.Fill(M + B.W * Pict.Light[I] div 200, B.Y, -B.W * Pict.Light[I] div 200, B.H, T.Accent);
    C.Round(M + B.W * Pict.Light[I] div 200 - D(6), B.Y - D(4), D(12), D(12), D(6), T.Accent);
    PxBars[I] := RectOf(B.X, X, B.W, D(26));
    Hit(PxBars[I], hkSide, I, 0);
  end;
end;

{ ---- keys and mouse ---- }

function TApp.PxKey(K: Word; M: Byte): Boolean;
var
  N, DX, DY: Integer;
  L: AnsiString;
begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  DX := 0; DY := 0;
  case K of
    kkLeft: DX := -1;
    kkRight: DX := 1;
    kkUp: DY := -1;
    kkDown: DY := 1;
  end;
  if Pict.Work = paCrop then
  begin
    { ten pixels of the screen, or one of the picture }
    if M and kmCtrl <> 0 then N := 1 else N := Round(D(10) / Pict.Scale);
    if N < 1 then N := 1;
    case K of
      kkEsc: Pict.Work := paLook;
      kkEnter, kkF2: begin L := 'Cut it to ' + IntToStr(Pict.Box.W) + ' x ' + IntToStr(Pict.Box.H); PxDid(Pict.CropDone, L) end;
      kkLeft, kkRight, kkUp, kkDown: if M and kmShift <> 0 then Pict.CropSize(DX * N, DY * N) else Pict.CropMove(DX * N, DY * N);
      Ord('A'): if M = kmCtrl then Pict.CropTo(0, 0, Pict.W, Pict.H);
    else Exit(False);
    end;
    Exit;
  end;
  if Pict.Work = paLight then
  begin
    if M and kmCtrl <> 0 then N := 1 else N := 5;
    case K of
      kkEsc: Pict.LightOff;
      kkEnter, kkF2: begin Pict.LightDone; if Pict.Dirty then Say('Changed the light') end;
      kkUp, kkDown: Pict.LightAt := (Pict.LightAt + DY + 3) mod 3;
      kkTab: if M and kmShift <> 0 then Pict.LightAt := (Pict.LightAt + 2) mod 3 else Pict.LightAt := (Pict.LightAt + 1) mod 3;
      kkLeft, kkRight: if not Pict.LightBy(DX * N) then PxDid(False, '');
      Ord('0'), kkDel, kkHome: if not Pict.LightBy(-Pict.Light[Pict.LightAt]) then PxDid(False, '');
    else Exit(False);
    end;
    Exit;
  end;
  if M = kmCtrl then
    case K of
      Ord('S'): begin K := kkF2; M := 0 end;
      Ord('Z'): begin if Pict.Ready then PxPick(8); Exit end;
      Ord('Y'): begin if Pict.Ready then PxPick(9); Exit end;
      kkLeft: begin if Pict.Ready then PxPick(4); Exit end;
      kkRight: begin if Pict.Ready then PxPick(5); Exit end;
      Ord('0'): begin Pict.Fit := True; Exit end;
      Ord('1'): begin if Pict.Ready then Pict.Actual; Exit end;
    end;
  if M and kmCtrl <> 0 then
    case FindCmd(K, M) of
      cmBigger: begin Pict.Bigger(1.25); Exit end;
      cmSmaller: begin Pict.Bigger(0.8); Exit end;
      cmNormalSize: begin Pict.Fit := True; Exit end;
    end;
  case K of
    kkEsc, kkF10, kkF3:
      if (K = kkEsc) and MsgBad then begin Msg := ''; MsgBad := False end else PxLeave(0);
    kkLeft, kkRight, kkUp, kkDown:
      { a large one is moved in the window, and at its end the next one comes }
      if Pict.CanPan then Pict.Pan(DX * PxArea.W div 8, DY * PxArea.H div 8)
      else if DX <> 0 then PxLeave(DX) else PxLeave(DY);
    kkPgDn, kkSpace: PxLeave(1);
    kkPgUp, kkBack: PxLeave(-1);
    kkHome: if Pict.At_ > 0 then PxLeave(-Pict.At_);
    kkEnd: if Pict.At_ < High(Pict.Files) then PxLeave(High(Pict.Files) - Pict.At_);
    kkEnter: if Pict.Moves then Pict.Still := not Pict.Still else if Pict.Fit then Pict.Actual else Pict.Fit := True;
    kkF2: if Pict.Ready then if M = kmShift then PxSaveAs else PxSave(0);
    kkF4: if Pict.Ready then PxList;
    kkF8: PxGround := (PxGround + 1) mod 3;
  else Result := False;
  end;
end;

procedure TApp.PxPress(X, Y, Clicks: Integer);
begin
  PxDragX := X; PxDragY := Y;
  if (Pict.Work = paLook) and (Clicks = 2) then
    if Pict.Fit then Pict.BiggerAt(1 / Pict.Scale, X - PxArea.X, Y - PxArea.Y) else Pict.Fit := True;
end;

procedure TApp.PxDragTo(X, Y: Integer);
var
  X0, Y0, X1, Y1: Integer;
begin
  if Pict.Work = paCrop then
  begin
    Pict.Under(PxDragX - PxArea.X, PxDragY - PxArea.Y, X0, Y0);
    Pict.Under(X - PxArea.X, Y - PxArea.Y, X1, Y1);
    Pict.CropTo(X0, Y0, X1, Y1);
    Exit;
  end;
  Pict.Pan(PxDragX - X, PxDragY - Y);
  PxDragX := X; PxDragY := Y;
end;

{ A click on one of the three bars }
procedure TApp.PxSlide(I, X: Integer);
begin
  Pict.LightAt := I;
  if not Pict.LightBy((X - PxBars[I].X) * 200 div PxBars[I].W - 100 - Pict.Light[I]) then PxDid(False, '');
end;

procedure TApp.PxWheel(N: Integer; Zoom_: Boolean);
begin
  if not Pict.Ready then Exit;
  if Pict.Work = paLight then begin if N < 0 then Pict.LightBy(5) else Pict.LightBy(-5) end
  else if Zoom_ or not Pict.Fit or (Pict.Work = paCrop) then
  begin
    if N < 0 then Pict.BiggerAt(1.15, MX - PxArea.X, MY - PxArea.Y) else Pict.BiggerAt(1 / 1.15, MX - PxArea.X, MY - PxArea.Y);
  end
  else if N > 0 then PxLeave(1) else PxLeave(-1);
end;