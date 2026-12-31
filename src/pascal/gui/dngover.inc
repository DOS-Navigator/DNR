{ Menu, command search, dialogs, progress and help. Included by dngapp.pas. }

{ ---- building blocks ---- }

function TApp.Sheet(W_, H_: Integer; TopFrac: Single): TRect;
begin
  if W_ > C.W - D(24) then W_ := C.W - D(24);
  if H_ > C.H - D(24) then H_ := C.H - D(24);
  Result := RectOf((C.W - W_) div 2, Round((C.H - H_) * TopFrac), W_, H_);
  C.Shadow(Result.X, Result.Y, W_, H_, R_(14), D(36), D(10), 50 + 75 * Ord(T.Dark));
  C.Round(Result.X, Result.Y, W_, H_, R_(14), T.Raised);
  C.Frame(Result.X, Result.Y, W_, H_, R_(14), S, T.Line);
  Hit(Result, hkText, 0, 0);
end;

procedure TApp.Field(const R: TRect; const I: TInput; const Ghost: AnsiString; Face: TFace);
begin
  FieldIn(R, I, Ghost, Face, True, False);
end;

{ Active: it has the caret. Mask: a password, which nobody should read. }
procedure TApp.FieldIn(const R: TRect; const I: TInput; const Ghost: AnsiString; Face: TFace; Active, Mask: Boolean);
var
  X, A, B, Sh_, Base, W_: Integer;
  V: TInput;
  Pc: TParts;

  function Dots(N: Integer): AnsiString;
  var
    K: Integer;
  begin
    Dots := '';
    for K := 1 to ColOf(I.Text, N) do Dots := Dots + #$E2#$80#$A2;
  end;

  function PosOf(N: Integer): Integer;
  begin
    PosOf := Round(CaretX(Face, (fs + 0.5) * S, V.Text, N));
  end;

begin
  V := I;
  if Mask then begin V.Text := Dots(Length(I.Text)); V.Caret := Length(Dots(I.Caret)); V.Anchor := Length(Dots(I.Anchor)) end;
  if not Active then V.Anchor := V.Caret;
  C.Round(R.X, R.Y, R.W, R.H, R_(7), T.Panel);
  if Active then C.Frame(R.X, R.Y, R.W, R.H, R_(7), 1.5 * S, T.Accent) else C.Frame(R.X, R.Y, R.W, R.H, R_(7), S, T.Line);
  Base := R.Y + R.H div 2 + D(5);
  X := R.X + D(11);
  W_ := R.W - D(22);
  { slide long text so the caret stays inside }
  Sh_ := PosOf(V.Caret) - W_;
  if (Sh_ < 0) or not Active then Sh_ := 0;
  C.Clip(RectOf(X - D(1), R.Y + 1, W_ + D(3), R.H - 2));
  if V.Text = '' then Txt(faSans, fs + 0.5, X, Base, Ghost, T.Faint);
  if V.Anchor <> V.Caret then
  begin
    Pc := Covers(Face, fs + 0.5, V.Text, Min(V.Anchor, V.Caret), Max(V.Anchor, V.Caret));
    for A := 0 to High(Pc) do
    begin
      B := Round(Pc[A].X0);
      C.Fill(X + B - Sh_, R.Y + D(6), Round(Pc[A].X1) - B, R.H - D(12), Mix(T.Panel, T.Folder, 95));
    end;
  end;
  Txt(Face, fs + 0.5, X - Sh_, Base, V.Text, T.Text);
  if Active then C.Fill(X + PosOf(V.Caret) - Sh_, R.Y + D(7), D(2), R.H - D(14), T.Accent);
  C.NoClip;
end;

{ Right-aligned row. The chosen button is the only filled one; the underlined
  letter presses a button directly. }
procedure TApp.Buttons(const R: TRect; const L: TStrings_; Sel: Integer; Danger: Boolean);
var
  I, X, W_, Base: Integer;
  B: TRect;
  Fg: TColor;
begin
  X := R.X + R.W;
  for I := High(L) downto 0 do
  begin
    W_ := Round(TW(faSemi, fs, L[I])) + D(30);
    if W_ < D(84) then W_ := D(84);
    Dec(X, W_);
    B := RectOf(X, R.Y, W_, D(32));
    Base := B.Y + D(21);
    Fg := T.Text;
    if I = Sel then
    begin
      if Danger and (I = 0) then begin C.Round(B.X, B.Y, B.W, B.H, R_(7), T.Bad); Fg := T.Raised; if T.Dark then Fg := T.Bg end
      else begin C.Round(B.X, B.Y, B.W, B.H, R_(7), T.Accent); Fg := T.OnAccent end;
    end
    else begin
      if Hot(B) then C.Round(B.X, B.Y, B.W, B.H, R_(7), WithAlpha(T.Text, 22));
      C.Frame(B.X, B.Y, B.W, B.H, R_(7), S, T.Faint);
    end;
    W_ := Round(TW(faSemi, fs, L[I]));
    Txt(faSemi, fs, X + (B.W - W_) / 2, Base, L[I], Fg);
    { in a text dialog letters belong to the field, so none is promised here }
    if Ov <> ovPrompt then
      C.Fill(X + (B.W - W_) div 2, Base + D(3), Round(TW(faSemi, fs, Copy(L[I], 1, 1))), D(1), Fg);
    Hit(B, hkButton, I, 0);
    Dec(X, D(8));
  end;
end;

procedure TApp.DrawOverlay;
begin
  NHits := 0;
  if (Ov = ovMenu) and (MenuX < 0) then
  begin
    { the menu titles stay live while a menu is open }
    DrawTop;
    if NHits > 0 then Dec(NHits);
  end;
  if not (Ov in [ovMenu, ovPlaces, ovBoxes, ovHeads, ovLsp, ovLspWords, ovOwnRun]) or
     (Ov = ovLsp) and (Own <> nil) or (Ov = ovOwnRun) and (Own <> nil) and (NowMs - Own.Began >= 300) then
    if T.Dark then C.Fill(0, 0, C.W, C.H, WithAlpha(T.Bg, 150)) else C.Fill(0, 0, C.W, C.H, WithAlpha(T.Text, 95));
  Hit(RectOf(0, 0, C.W, C.H), hkOutside, 0, 0);
  if (Ov = ovMenu) and (MenuX < 0) then DrawTop;
  case Ov of
    ovMenu: DrawMenu;
    ovPalette: DrawPalette;
    ovPrompt: DrawPrompt;
    ovConfirm: DrawConfirm;
    ovPlaces: DrawPlaces;
    ovHelp: DrawHelp;
    ovJob: DrawJob;
    ovAsk: DrawAsk;
    ovFind: DrawFind;
    ovErrors: DrawErrors;
    ovTags: DrawTagEdit;
    ovByTag: DrawByTag;
    ovMeta: DrawMeta;
    ovBoxes: DrawBoxes;
    ovAccount: DrawAccount;
    ovHeads: DrawHeads;
    ovPages: DrawPagesList;
    ovNaming: DrawNaming;
    ovDay: DrawDayForm;
    ovGitMenu: DrawGitMenu;
    ovCommit: DrawCommit;
    ovLsp: DrawLspList;
    ovLspWords: DrawLspWords;
    ovOwn: DrawOwn;
    ovOwnRun: if Own <> nil then DrawOwnRun;
  end;
end;

{ ---- menu ---- }

procedure TApp.DrawMenu;
var
  I, X, Y, W_, H_, A: Integer;
  R: TRect;
  Fg, Sub: TColor;
  Cm: TCmd;
begin
  if MenuX < 0 then
  begin
    X := D(46);
    for I := 0 to MenuNo - 1 do Inc(X, Round(TW(faSans, fs, Menus[I].Title)) + D(20));
    Y := D(40);
  end
  else begin X := MenuX; Y := MenuY end;
  W_ := 0; H_ := D(12);
  for I := 0 to Menus[MenuNo].Count - 1 do
  begin
    Cm := Menus[MenuNo].Items[I];
    if Cm = cmNone then begin Inc(H_, D(11)); Continue end;
    Inc(H_, D(28));
    A := Round(TW(faSans, fs, Cmds[Cm].Title) + TW(faSans, fsS + 0.5, CmdKey(Cm)));
    if A > W_ then W_ := A;
  end;
  Inc(W_, D(92));
  if X + W_ > C.W - D(8) then X := C.W - D(8) - W_;
  if Y + H_ > C.H - D(8) then Y := C.H - D(8) - H_;
  C.Shadow(X, Y, W_, H_, R_(10), D(24), D(6), 45 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(10), T.Raised);
  C.Frame(X, Y, W_, H_, R_(10), S, T.Line);
  Hit(RectOf(X, Y, W_, H_), hkText, 0, 0);
  Inc(Y, D(6));
  for I := 0 to Menus[MenuNo].Count - 1 do
  begin
    Cm := Menus[MenuNo].Items[I];
    if Cm = cmNone then
    begin
      C.Fill(X + D(12), Y + D(5), W_ - D(24), D(1), T.Line);
      Inc(Y, D(11));
      Continue;
    end;
    R := RectOf(X + D(6), Y, W_ - D(12), D(28));
    if Hot(R) then ItemNo := I;
    Fg := T.Text; Sub := T.Dim;
    if not Enabled(Cm) then begin Fg := T.Faint; Sub := T.Faint end;
    if I = ItemNo then
    begin
      C.Round(R.X, R.Y, R.W, R.H, R_(6), T.Accent);
      Fg := T.OnAccent; Sub := T.OnAccent;
    end;
    if Checked(Cm) then C.Icon(icCheck, R.X + D(7), Y + D(6), D(16), Fg);
    Txt(faSans, fs, R.X + D(30), Y + D(19), Cmds[Cm].Title, Fg);
    TxtR(faSans, fsS + 0.5, R.X + R.W - D(12), Y + D(18.5), CmdKey(Cm), Sub);
    Hit(R, hkItem, I, 0);
    Inc(Y, D(28));
  end;
end;

{ ---- command search ---- }

procedure TApp.FillPalette;
var
  Cm: TCmd;
  I, J, A, B: Integer;
  X: TPalItem;

  procedure Add(C_: TCmd; const Pth: AnsiString; Sc: Integer);
  begin
    if Sc <= 0 then Exit;
    SetLength(Pal, Length(Pal) + 1);
    Pal[High(Pal)].Cmd := C_; Pal[High(Pal)].Path := Pth; Pal[High(Pal)].Score := Sc; Pal[High(Pal)].Own := 0;
  end;

begin
  Pal := nil;
  for Cm := Succ(cmNone) to High(TCmd) do
  begin
    if Cm = cmPalette then Continue;
    A := Fuzzy(Inp.Text, Cmds[Cm].Title);
    { a synonym counts, a little less than the visible title }
    if Inp.Text <> '' then
    begin
      B := Pos(LowerU(Inp.Text), Cmds[Cm].Words);
      if (B = 1) or ((B > 1) and (Cmds[Cm].Words[B - 1] = ' ')) then
        if A < 700 then A := 700;
    end;
    Add(Cm, '', A);
  end;
  PalOwn := nil;
  if OwnHere then PalOwn := OwnFor(OwnScene);
  for I := 0 to High(PalOwn) do
  begin
    J := Length(Pal);
    Add(cmNone, '', Fuzzy(Inp.Text, PalOwn[I].Name));
    if J < Length(Pal) then Pal[J].Own := I + 1;
  end;
  if Inp.Text <> '' then
  begin
    for I := 0 to High(Marks) do Add(cmNone, Marks[I], Fuzzy(Inp.Text, NameOf(Marks[I])) - 5);
    for I := High(P[Act].Hist) downto 0 do
    begin
      B := 0;
      for J := 0 to High(Pal) do if SameName(Pal[J].Path, P[Act].Hist[I]) then B := 1;
      if (B = 0) and not SameName(P[Act].Hist[I], P[Act].Path) then
        Add(cmNone, P[Act].Hist[I], Fuzzy(Inp.Text, NameOf(P[Act].Hist[I])) - 10);
    end;
    { insertion sort: stable, and the list is short }
    for I := 1 to High(Pal) do
    begin
      X := Pal[I]; J := I - 1;
      while (J >= 0) and (Pal[J].Score < X.Score) do begin Pal[J + 1] := Pal[J]; Dec(J) end;
      Pal[J + 1] := X;
    end;
  end;
  List := 0; ListTop := 0;
end;

procedure TApp.RunPalette;
var
  X: TPalItem;
begin
  if List > High(Pal) then Exit;
  X := Pal[List];
  Ov := ovNone;
  if X.Cmd <> cmNone then Exec(X.Cmd) else if X.Own > 0 then OwnStart(PalOwn[X.Own - 1]) else Load(Act, X.Path, '');
end;

procedure TApp.DrawPalette;
var
  R, Q: TRect;
  I, Y, N: Integer;
  Fg, Sub: TColor;
  L: AnsiString;
begin
  ListRows := EnsureRange((C.H * 3 div 5 - D(72)) div D(32), 11, 24);
  if ListRows > (C.H - D(150)) div D(32) then ListRows := (C.H - D(150)) div D(32);
  R := Sheet(D(600), D(72) + ListRows * D(32), 0.3);
  Field(RectOf(R.X + D(12), R.Y + D(12), R.W - D(24), D(38)), Inp, 'What do you want to do?', faSans);
  Y := R.Y + D(60);
  if Pal = nil then
    Txt(faSans, fs, R.X + D(24), Y + D(22), 'No command matches. Try another word, or Esc to go back.', T.Dim);
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(Pal) then Break;
    Q := RectOf(R.X + D(8), Y, R.W - D(16), D(32));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(7), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(7), WithAlpha(T.Text, 16));
    if Pal[I].Own > 0 then
    begin
      C.Icon(icScript, Q.X + D(12), Q.Y + D(8), D(16), Sub);
      Txt(faSans, fs, Q.X + D(36), Q.Y + D(21), FitText(faSans, fs * S, PalOwn[Pal[I].Own - 1].Name, Q.W * 0.7, fitEnd), Fg);
      if PalOwn[Pal[I].Own - 1].K <> 0 then Cap(Q.X + Q.W - D(12), Q.Y + D(21), KeyText(PalOwn[Pal[I].Own - 1].K, PalOwn[Pal[I].Own - 1].M), Sub, True);
    end
    else if Pal[I].Cmd = cmNone then
    begin
      C.Icon(icFolder, Q.X + D(12), Q.Y + D(8), D(16), Sub);
      L := 'Go to ' + NameOf(Pal[I].Path);
      Txt(faSans, fs, Q.X + D(36), Q.Y + D(21), L, Fg);
      TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Q.Y + D(21),
           FitText(faSans, (fsS + 0.5) * S, Pal[I].Path, Q.W * 0.5, fitMiddle), Sub);
    end
    else begin
      if not Enabled(Pal[I].Cmd) and (I <> List) then Fg := T.Faint;
      Txt(faSans, fs, Q.X + D(14), Q.Y + D(21), Cmds[Pal[I].Cmd].Title, Fg);
      Cap(Q.X + Q.W - D(12), Q.Y + D(21), CmdKey(Pal[I].Cmd), Sub, True);
    end;
    Hit(Q, hkList, I, 0);
    Inc(Y, D(32));
  end;
  DrawTrack(R.X + R.W - D(7), R.Y + D(62), ListRows * D(32) - D(4), ListTop, ListRows, Length(Pal), True);
end;

function TApp.ListKey(K: Word; N: Integer): Boolean;
begin
  Result := True;
  case K of
    kkUp: if List > 0 then Dec(List) else List := N - 1;
    kkDown: if List < N - 1 then Inc(List) else List := 0;
    kkPgUp: Dec(List, ListRows - 1);
    kkPgDn: Inc(List, ListRows - 1);
  else Exit(False);
  end;
  if List > N - 1 then List := N - 1;
  if List < 0 then List := 0;
  if List < ListTop then ListTop := List;
  if List >= ListTop + ListRows then ListTop := List - ListRows + 1;
end;

{ ---- one-field dialog ---- }

procedure TApp.Ask(K: TPrompt; const Title, Hint, Ok, Text: AnsiString; SelName: Boolean);
begin
  Ov := ovPrompt;
  PrKind := K; PrTitle := Title; PrHint := Hint; PrOk := Ok; PrErr := '';
  if K in [prCopy, prMove] then JobSrcs := P[Act].Selection;
  InputSet(Inp, Text, SelName);
  { a prefilled value is a suggestion: typing replaces it }
  if not SelName and (Text <> '') then Inp.Anchor := 0;
  if K = prShell then ShHistAt := Length(ShHist);
  Dirty := True;
end;

procedure TApp.DrawPrompt;
var
  R: TRect;
  Y: Integer;
  F: TFace;
begin
  R := Sheet(D(540), D(184), 0.34);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(35), FitText(faSemi, 16 * S, PrTitle, R.W - D(44), fitMiddle), T.Text);
  Y := R.Y + D(62);
  Txt(faSans, fsS + 0.5, R.X + D(22), Y, FitText(faSans, (fsS + 0.5) * S, PrHint, R.W - D(44), fitMiddle), T.Dim);
  F := faSans;
  if PrKind = prShell then F := faMono;
  FieldIn(RectOf(R.X + D(20), Y + D(10), R.W - D(40), D(36)), Inp, '', F, True, HiddenIn(PrKind));
  if PrErr <> '' then
  begin
    C.Icon(icWarn, R.X + D(20), R.Y + R.H - D(44), D(16), T.Bad);
    Txt(faSans, fsS + 0.5, R.X + D(42), R.Y + R.H - D(31),
        FitText(faSans, (fsS + 0.5) * S, PrErr, R.W - D(260), fitEnd), T.Bad);
  end
  else if PrKind in [prCopy, prMove, prGoto, prAttach, prPdfAdd] then
    Txt(faSans, fsS + 0.5, R.X + D(22), R.Y + R.H - D(31), 'Tab completes the name', T.Dim)
  else if (PrKind = prShell) and (ShHist <> nil) then
    Txt(faSans, fsS + 0.5, R.X + D(22), R.Y + R.H - D(31), 'Up recalls earlier commands', T.Dim);
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(50), R.W - D(40), D(32)), Lst([PrOk, 'Cancel']), 0, False);
end;

procedure Complete(var I: TInput; const Base: AnsiString; Files: Boolean);
var
  F, Dir, Part, Best: AnsiString;
  L: TEntries;
  K, J, N: Integer;
  Dir_: Boolean;
begin
  if I.Text = '' then Exit;
  Dir_ := True;
  F := FullPath(I.Text, Base);
  if I.Text[Length(I.Text)] = Sep then begin Dir := F; Part := '' end
  else begin Dir := ParentOf(F); Part := NameOf(F) end;
  if (Dir = '') or not ListDir(Dir, L) then Exit;
  Best := ''; N := 0;
  for K := 0 to High(L) do
    if (L[K].IsDir or Files) and SameName(Copy(L[K].Name, 1, Length(Part)), Part) then
    begin
      Inc(N);
      Dir_ := L[K].IsDir;
      if N = 1 then Best := L[K].Name
      else begin
        J := 0;
        while (J < Length(Best)) and (J < Length(L[K].Name)) and
              SameName(Copy(Best, 1, J + 1), Copy(L[K].Name, 1, J + 1)) do Inc(J);
        SetLength(Best, J);
      end;
    end;
  if N = 0 then Exit;
  if (N = 1) and Dir_ then Best := Best + Sep;
  if Length(Best) >= Length(Part) then InputSet(I, JoinPath(Dir, Best));
end;

{ What is typed there is not for the eyes of others }
function TApp.HiddenIn(K: TPrompt): Boolean;
begin
  Result := (K in [prMailPw, prPdfPw, prPdfAddPw, prPackPw, prPackPw2]) or (K = prSpot) and (Job <> nil) and (Job.AskInput = 2) or (K = prGitAsk) and (GtAsk = 2);
end;

function Paired(const A, B: TStrings_): TStrings_;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(A) do begin Push(Result, A[I]); Push(Result, B[I]) end;
end;

procedure TApp.AcceptPrompt;
var
  X, Dst, Nm, Old: AnsiString;
  F: TFile_;
  Src: TStrings_;

  procedure Bad(const Why: AnsiString);
  begin
    PrErr := Why;
    Ov := ovPrompt;
  end;

begin
  X := Inp.Text;
  Ov := ovNone;
  if P[Act].Now_ <> nil then Old := P[Act].Now_^.Name else Old := '';
  case PrKind of
    prDayNew: Agd.New(X);
    prDayFind: Agd.Look(X);
    prGitAsk..prGitClone: begin GitPrompt(X, Dst); if Dst <> '' then Bad(Dst) end;
    prOwnLine, prOwnNew: begin OwnPrompt(X, Dst); if Dst <> '' then Bad(Dst) end;
    prLspRename, prLspFind: begin LspPrompt(X, Dst); if Dst <> '' then Bad(Dst) end;
    prSeekDir:
      begin
        Dst := FullPath(X, P[Act].Path);
        if (Trim(X) = '') or not DirExists_(Dst) then Bad('There is no such folder.') else Sk.Add(Dst);
      end;
    prCopy, prMove:
      begin
        Src := JobSrcs;
        Nm := '';
        Dst := FullPath(X, P[Act].Path);
        { there the name is looked at when the folder is known }
        if Trim(X) = '' then begin Bad('Type a folder first.'); Exit end;
        if not SpotTarget(Dst, Src) and not (SpotDir(P[1 - Act].Path) and SameName(Dst, P[1 - Act].Path)) then
          if not PlaceFor(Src, X, P[Act].Path, Dst, Nm, Old) then begin Bad(Old); Exit end;
        if PrKind = prCopy then StartJob(jkCopy, Src, Dst, Nm) else StartJob(jkMove, Src, Dst, Nm);
      end;
    prDuplicate:
      begin
        Nm := NameProblem(X);
        if (Nm = '') and Exists(JoinPath(P[Act].Path, X)) then Nm := 'This name is already taken.';
        if Nm <> '' then begin Bad(Nm); Exit end;
        StartJob(jkCopy, Lst([JoinPath(P[Act].Path, Old)]), P[Act].Path, X);
      end;
    prRename:
      begin
        Nm := NameProblem(X);
        if Nm <> '' then begin Bad(Nm); Exit end;
        if X = Old then Exit;
        if SpotDir(P[Act].Path) then
        begin
          if Job <> nil then begin Bad('Wait until the current operation finishes.'); Exit end;
          RunJob(TSpotJob.Rename(Lst([JoinPath(P[Act].Path, Old), JoinPath(P[Act].Path, X)])), X, 'Renamed to ' + X);
          Exit;
        end;
        if not Rename_(JoinPath(P[Act].Path, Old), JoinPath(P[Act].Path, X), False) then
        begin Bad(LastErr); Exit end;
        Refresh;
        P[Act].Focus(X); Reveal(Act);
        Say('Renamed to ' + X);
        RememberName(JoinPath(P[Act].Path, Old), JoinPath(P[Act].Path, X));
        TagsFollow(Lst([JoinPath(P[Act].Path, Old), JoinPath(P[Act].Path, X)]));
      end;
    prMkDir:
      begin
        if Trim(X) = '' then begin Bad('Type a name first.'); Exit end;
        Dst := FullPath(X, P[Act].Path);
        if SpotInto(Dst) then
        begin
          if Job <> nil then begin Bad('Wait until the current operation finishes.'); Exit end;
          RunJob(TSpotJob.NewFolder(Dst), X, 'Created ' + X);
          Exit;
        end;
        if Exists(Dst) then begin Bad('This name is already taken.'); Exit end;
        if not MakeDirs(Dst) then begin Bad(LastErr); Exit end;
        Refresh;
        while (ParentOf(Dst) <> '') and not SameName(ParentOf(Dst), P[Act].Path) do Dst := ParentOf(Dst);
        P[Act].Focus(NameOf(Dst)); Reveal(Act);
        Say('Created ' + X);
      end;
    prNewFile:
      begin
        Nm := NameProblem(X);
        if Nm <> '' then begin Bad(Nm); Exit end;
        if SpotDir(P[Act].Path) then
        begin
          { it is there when it is saved for the first time }
          Dst := NewCopy(JoinPath(P[Act].Path, X));
          if Dst = '' then Bad(LastErr) else ShowDoc(Dst, True);
          Exit;
        end;
        F := OpenNew(JoinPath(P[Act].Path, X));
        if F = NoFile then begin Bad(LastErr); Exit end;
        CloseF(F);
        Refresh;
        P[Act].Focus(X); Reveal(Act);
        ShowDoc(JoinPath(P[Act].Path, X), True);
      end;
    prGoto:
      begin
        if Trim(X) = '' then Exit;
        Dst := FullPath(X, P[Act].Path);
        if SpotPath(Dst) and SpotsHere then Load(Act, Dst, '')
        else if DirExists_(Dst) then begin if not Load(Act, Dst, '') then begin Bad(Msg); Msg := '' end end
        else if Exists(Dst) then Load(Act, ParentOf(Dst), NameOf(Dst))
        else Bad('There is no such folder.');
      end;
    prSpot: AnswerSpot(0, X);
    prUnpack:
      begin
        Dst := FullPath(X, LocalDir(P[Act].Path));
        if Trim(X) = '' then Bad('Type a folder first.')
        else if SpotDir(Dst) then Bad('Choose a folder of this computer.')
        else if Job <> nil then Bad('Wait until the current operation finishes.')
        else RunJob(TSpotJob.Unpack(JobSrcs[0], Dst), NameOf(Dst), 'Unpacked into ' + Dst);
      end;
    prPack, prPackPw, prPackPw2: begin Nm := ''; PackStep(X, Nm); if Nm <> '' then Bad(Nm) end;
    prConnect:
      begin
        X := Trim(X);
        if not IsRemote(X) then X := 'sftp://' + X;
        if (X = 'sftp://') or (Pos(' ', X) > 0) then begin Bad('Type it as user@computer.'); Exit end;
        Load(Act, X, '');
      end;
    prMark: MarkWhere(X, True);
    prUnmark: MarkWhere(X, False);
    prFilter:
      begin
        X := Trim(X);
        if (X = '*') or (X = '*.*') then X := '';
        { a plain word means "contains" }
        if (X <> '') and (Pos('*', X) = 0) and (Pos('?', X) = 0) then X := '*' + X + '*';
        P[Act].Filter := X;
        Rebuild(Act, Old);
      end;
    prFindText: begin FindStr := X; if X <> '' then FindInDoc(False) end;
    prShell: Shell(X);
    prWeb:
      begin
        Dst := WebAddress(X, P[Act].Path, Nm);
        if Dst = '' then Bad(Nm) else WebGo(Dst, -1);
      end;
    prMailFind: begin Ml.Find(X); MlTop := 0; MailTo(0) end;
    prMailText: begin MlFind := X; MlMatch := MlPTop - 1; MailFindText end;
    prMailPw: if X = '' then Bad('Type the password first.') else begin MlErr := ''; Ml.GivePassword(X, True); InputSet(Inp, '') end;
    prAttach:
      begin
        Dst := FullPath(X, P[Act].Path);
        if DirExists_(Dst) then Bad('This is a folder. Type the name of a file.')
        else if not Exists(Dst) then Bad('There is no such file.')
        else begin Push(Dr.Files, Dst); DrTouched := True; Doc.Touch end;
      end;
    prPdfPw..prPdfUnmark: begin PdPrompt(X, Nm); if Nm <> '' then Bad(Nm) end;
    prPicSize, prPicSave: begin PxPrompt(X, Nm); if Nm <> '' then Bad(Nm) end;
    prLine: begin LinePrompt(X, Nm); if Nm <> '' then Bad(Nm) end;
    prWebFind: begin WbFind := X; WbMatch := WbTop - 1; WebSearch end;
    prMeta:
      begin
        BackToMeta;
        with MtRows[MtView[List]] do WriteMeta(MetaSetArgs(Lst([Group + ':' + Name + '=' + X]), MtFiles, True));
      end;
  end;
end;

{ ---- question ---- }

procedure TApp.Confirm(K: TConfirm; const Title: AnsiString; const Lines, Btns: array of AnsiString; Danger: Boolean);
begin
  Ov := ovConfirm;
  CfKind := K; CfTitle := Title; CfLines := Lst(Lines); CfButtons := Lst(Btns); CfDanger := Danger;
  if K in [cfTrash, cfDelete] then JobSrcs := P[Act].Selection;
  Btn := 0;
  { nothing irreversible sits under a reflexive Enter }
  if Danger then Btn := High(CfButtons);
  Dirty := True;
end;

procedure TApp.DrawConfirm;
const
  Most = 6;
var
  R: TRect;
  I, N, Y: Integer;
  L: AnsiString;
begin
  N := Length(CfLines);
  if N > Most then N := Most;
  { one item is already named in the title }
  if (CfKind in [cfTrash, cfDelete]) and (N = 1) then N := 0;
  R := Sheet(D(500), D(112) + N * D(22) + Ord(N > 0) * D(10) + Ord(CfDanger) * D(24), 0.36);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(36), FitText(faSemi, 16 * S, CfTitle, R.W - D(44), fitMiddle), T.Text);
  Y := R.Y + D(62);
  if CfDanger then
  begin
    Txt(faSans, fs, R.X + D(22), Y, 'This cannot be undone.', T.Bad);
    Inc(Y, D(24));
  end;
  for I := 0 to N - 1 do
  begin
    L := CfLines[I];
    if CfKind in [cfTrash, cfDelete] then L := NameOf(L);
    if (I = Most - 1) and (Length(CfLines) > Most) then
      L := 'and ' + IntToStr(Length(CfLines) - Most + 1) + ' more';
    Txt(faSans, fs, R.X + D(22), Y, FitText(faSans, fs * S, L, R.W - D(44), fitMiddle), T.Dim);
    Inc(Y, D(22));
  end;
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(50), R.W - D(40), D(32)), CfButtons, Btn, CfDanger);
end;

procedure TApp.AcceptConfirm(B: Integer);
begin
  Ov := ovNone;
  case CfKind of
    cfTrash: if B = 0 then StartJob(jkTrash, JobSrcs, '', '');
    cfDelete: if B = 0 then StartJob(jkDelete, JobSrcs, '', '');
    cfUndo: if B = 0 then DoUndo;
    cfOverwrite: if B = 0 then SaveDoc(True);
    cfCloseEdit:
      if B = 0 then begin SaveDoc; if (Ov = ovNone) and not Doc.Modified then CloseDoc end
      else if B = 1 then CloseDoc;
    cfTagDb: if B = 0 then Queue(tlTmsu, tkInit, Lst(['init', P[Act].Path]), nil, P[Act].Path);
    cfStrip: begin BackToMeta; if B = 0 then WriteMeta(MetaStripArgs(MtFiles, True)) end;
    cfMailErase: if B = 0 then MailErase;
    cfMailOff:
      if B <> 0 then Ov := ovAccount
      else begin
        Ml.Forget(AfOf);
        MlErr := ''; MlSide := 0;
        if Ml.Accounts = nil then CloseMail else MailOpen(0);
      end;
    cfDraft: if B = 0 then SendDraft(True) else if B = 1 then CloseWrite;
    cfPdfClose..cfPdfOver: PdConfirm(CfKind, B);
    cfPicLeave..cfPicThere: PxConfirm(CfKind, B);
    cfTermEnd: if B = 0 then CloseTerm;
    cfLost: FindLost(B);
    cfSpot: AnswerSpot(B, '');
    cfDayEdit: if B < 2 then Agd.Edit(B = 0);
    cfDayGone: if B < 2 then Agd.Remove(B = 0);
    cfDayOff: if B = 0 then Agd.Remove(False);
    cfDiffSave: if B < 2 then begin if B = 0 then SaveCompare; if (B = 1) or not Cmr.Modified then begin FreeAndNil(Cmr); Screen := scPanels; Refresh end end;
    cfGitAsk..cfGitInit: GitConfirm(CfKind, B);
    cfLspStart, cfLspPlan: LspConfirm(CfKind, B);
    cfOwnAsk, cfOwnBad, cfOwnDrop: OwnConfirm(CfKind, B);
    cfDayAdd: if B = 0 then begin OpenDay; if Agd <> nil then Agd.Import(DyFile) end else if B = 1 then ShowDoc(DyFile, False);
    cfPack: if B = 0 then StartPack else PackPw := '';
    cfQuitMail: if B = 0 then Quit := True;
    cfQuitJob: if B = 0 then begin if Job <> nil then Job.Cancel; Quit := True end;
  end;
end;

{ ---- places ---- }

procedure TApp.OpenPlaces(Side: Integer);
var
  I: Integer;
  Fars: TStrings_;

  procedure Add(const X: AnsiString);
  begin
    SetLength(Plc, Length(Plc) + 1);
    Plc[High(Plc)].Title := Copy(X, 8, MaxInt);
    Plc[High(Plc)].Path := X;
    Plc[High(Plc)].Kind := pkFar;
    if X = '' then Plc[High(Plc)].Title := 'Another computer...';
  end;

begin
  Fars := KnownHosts;
  Ov := ovPlaces;
  PlcSide := Side;
  Plc := Places;
  for I := 0 to High(Marks) do
  begin
    SetLength(Plc, Length(Plc) + 1);
    Plc[High(Plc)].Title := NameOf(Marks[I]);
    Plc[High(Plc)].Path := Marks[I];
    Plc[High(Plc)].Kind := pkFolder;
  end;
  List := 0; ListTop := 0;
  if SpotsHere then
  begin
    for I := 0 to High(Fars) do Add('sftp://' + Fars[I]);
    Add('');
  end;
  { start on the drive the panel is on }
  for I := 0 to High(Plc) do
    if (Plc[I].Kind = pkDrive) and IsInside(P[Side].Path, Plc[I].Path) then List := I;
  Dirty := True;
end;

procedure TApp.DrawPlaces;
const
  Ic: array[TPlaceKind] of TIcon = (icDrive, icHome, icDesktop, icDoc, icDownload, icFolder, icLink);
var
  X, Y, W_, H_, I, N: Integer;
  Q: TRect;
  Fg, Sub: TColor;
begin
  W_ := D(380);
  ListRows := (C.H - D(150)) div D(30);
  N := Length(Plc);
  if N < ListRows then ListRows := N;
  H_ := ListRows * D(30) + D(12);
  { below the drive of its panel }
  I := PlcSide;
  if PanR[I].W = 0 then I := Act;
  X := PanR[I].X + D(10);
  if X + W_ > C.W - D(8) then X := C.W - D(8) - W_;
  Y := Min(PanR[I].Y + D(38), Max(C.H - D(8) - H_, D(8)));
  C.Shadow(X, Y, W_, H_, R_(10), D(24), D(6), 45 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(10), T.Raised);
  C.Frame(X, Y, W_, H_, R_(10), S, T.Line);
  Hit(RectOf(X, Y, W_, H_), hkText, 0, 0);
  Inc(Y, D(6));
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(Plc) then Break;
    Q := RectOf(X + D(6), Y, W_ - D(12), D(30));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    C.Icon(Ic[Plc[I].Kind], Q.X + D(9), Q.Y + D(6), D(17), Sub);
    Txt(faSans, fs, Q.X + D(36), Q.Y + D(20), FitText(faSans, fs * S, Plc[I].Title, D(150 + 150 * Ord(Plc[I].Path = '')), fitMiddle), Fg);
    TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Q.Y + D(20),
         FitText(faSans, (fsS + 0.5) * S, Plc[I].Path, D(150), fitMiddle), Sub);
    Hit(Q, hkPlace, I, 0);
    Inc(Y, D(30));
  end;
end;

{ ---- help ---- }

procedure TApp.DrawHelp;
const
  Basic: array[0..13] of array[0..1] of AnsiString = (
    ('Type any letters', 'Find a file by name'), ('Up  Down', 'Move, or next match while finding'),
    ('Enter', 'Open the file or folder'), ('Left  Right', 'Leave or enter a folder'),
    ('Tab', 'Switch panel'), ('Shift+Up  Down', 'Mark while moving'),
    ('Space', 'Mark and step down'), ('Home  End', 'First or last item'),
    ('Page Up  Down', 'One screen'), ('Alt, then a letter', 'Open a menu'),
    ('Esc', 'Close, clear or cancel'), ('Hold Ctrl, Alt, Shift', 'See its keys on the bottom bar'),
    ('Tab in dialogs', 'Complete a name, next button'), ('Underlined letter', 'Press that button'));
  Post: array[0..13] of array[0..1] of AnsiString = (
    ('Enter', 'Open the message or link'), ('Alt+F1', 'Mailboxes and accounts'),
    ('Ctrl+N', 'New message'), ('F4', 'Reply, or go on with a draft'),
    ('Shift+F4', 'Reply to all'), ('F2', 'Forward'),
    ('F5', 'Save files, or attach one'), ('F6', 'Move to another mailbox'),
    ('F7', 'Find'), ('F8', 'Delete to trash'),
    ('Ctrl+D', 'Add or remove a star'), ('Ctrl+U', 'Mark as unread or read'),
    ('Ctrl+Up  Down', 'Previous or next message'), ('F9', 'Send'));
  Paper: array[0..25] of array[0..1] of AnsiString = (
    ('Left  Right', 'Previous or next page'), ('Ctrl+L', 'Go to page'),
    ('Alt+F1', 'Table of contents'), ('Tab', 'Next link'),
    ('Enter', 'Follow the link'), ('Alt+Left  Right', 'Back and forward'),
    ('Ctrl+=  Ctrl+-', 'Larger or smaller'), ('Ctrl+0', 'Fit the width, or the page'),
    ('F7  Shift+F7', 'Find, find next'), ('Ctrl+C', 'Copy the chosen text, or the page'),
    ('F8', 'Dark or white paper'), ('F4', 'Edit pages, and back'),
    ('', ''), ('Space', 'Mark the page'),
    ('Num +  Num -', 'Mark or unmark 1-3, 7'), ('Ctrl+A', 'Mark all pages'),
    ('F5', 'Copy pages to a new file'), ('Shift+F5', 'Add pages from a file'),
    ('Ctrl+V', 'Add the copied files'), ('F6', 'Move pages'),
    ('F8', 'Delete pages'), ('Ctrl+Left  Right', 'Turn pages'),
    ('Ctrl+Z  Ctrl+Y', 'Undo, redo'), ('F2', 'Save'),
    ('Shift+F2', 'Save under another name'), ('Esc', 'Back to reading'));
  Book: array[0..12] of array[0..1] of AnsiString = (
    ('Tab  Shift+Tab', 'Next or previous sheet'), ('Alt+F1', 'List of sheets'),
    ('Ctrl+L', 'Go to a cell, B12 or B2:D9'), ('Ctrl+Up  Down', 'To the end of the filled cells'),
    ('Ctrl+Home  End', 'First or last cell'), ('Shift+Up  Down', 'Choose cells, and see their sum'),
    ('Ctrl+A', 'Choose the whole sheet'), ('Ctrl+C', 'Copy the chosen cells'),
    ('Enter', 'Follow the link of the cell'), ('F7  Shift+F7', 'Find, find next'),
    ('F8', 'White paper, or the colours of dn'), ('Ctrl+=  Ctrl+-', 'Larger or smaller'),
    ('Esc', 'Close'));
  Pics: array[0..12] of array[0..1] of AnsiString = (
    ('Left  Right', 'Previous or next picture'), ('Home  End', 'First or last picture'),
    ('Ctrl+=  Ctrl+-', 'Larger or smaller'), ('Ctrl+0', 'Fit the window'),
    ('Ctrl+1', 'True size'), ('Up  Down', 'Move a large one, also sideways'),
    ('F4', 'Cut out, size, light, grey'), ('Ctrl+Left  Right', 'Turn it'),
    ('Ctrl+Z  Ctrl+Y', 'Undo, redo'), ('F2', 'Save'),
    ('Shift+F2', 'Save under another name'), ('F8', 'White, black or plain background'),
    ('Enter', 'Stop or play a moving one'));
  Prog: array[0..9] of array[0..1] of AnsiString = (
    ('Ctrl+L', 'Go to a line, 120 or 120:5'), ('Alt+F1', 'What is defined in a program'),
    ('F7  Shift+F7', 'Find, find next'), ('Ctrl+Z  Ctrl+Y', 'Undo, redo'),
    ('Alt+Up', 'Choose the next larger piece'), ('Alt+Down', 'And back to the smaller one'),
    ('Ctrl+/', 'Lines into a comment, and back'), ('Tab  Shift+Tab', 'Move chosen lines right, left'),
    ('F2', 'Save'), ('Esc', 'Close'));
  Seeks: array[0..11] of array[0..1] of AnsiString = (
    ('Type', 'Words, or a part of a name'), ('"two words"', 'Exactly these together'),
    ('-word', 'Without this one'), ('type:pdf  in:folder', 'Only these files, only there'),
    ('newer:7d  older:', 'Days, or 2026-01-31'), ('size:+2M', 'Bigger than that; size:-10k smaller'),
    ('Tab  Shift+Tab', 'All, documents, mail, pictures ...'), ('Enter', 'Open it, at the words'),
    ('F3  F4', 'View, edit'), ('F9', 'Show it in its folder'),
    ('Alt+F1', 'The folders that are looked through'), ('Esc', 'Empty the box; close'));
  Days: array[0..14] of array[0..1] of AnsiString = (
    ('Tab  Shift+Tab', 'Today, calendar, tasks, people, notes'), ('Alt+F1', 'Accounts on servers'), ('Ctrl+R', 'Synchronise now'), ('Ctrl+N', 'Something new, in one line'),
    ('Enter', 'Change it, or open the note'), ('Space', 'The task is done, or not'),
    ('Type any letters', 'Look for them in the list'), ('F8', 'Delete'),
    ('Ctrl+Z', 'Take it back'), ('F9', 'The note of the day'),
    ('F2', 'Write mail to somebody'), ('Left  Right  Up  Down', 'Another day, in the calendar'),
    ('Page Up  Down', 'Another month'), ('Home', 'Back to today'),
    ('Esc', 'Close'));
  Songs: array[0..10] of array[0..1] of AnsiString = (
    ('Space', 'Play or pause'), ('Enter', 'Play the chosen song'),
    ('Ctrl+Left  Right', 'Previous or next song'), ('Left  Right', 'Back or ahead 10 seconds'),
    ('+  -', 'Louder or quieter'), ('F8', 'In order, repeat, mixed'),
    ('Esc', 'Back; the music goes on'), ('F3', 'On a song: play its folder'),
    ('Ctrl+F11', 'The player, from the panels'), ('Shift+F11', 'Play or pause, from anywhere'),
    ('Ctrl+Shift+F11', 'Next song, from anywhere'));
var
  R: TRect;
  G, I, X, Y, CW, Cols, ColN, H_, YTop, MaxY, Need: Integer;

  procedure Row(const K, L: AnsiString);
  begin
    if (Y > YTop + D(4)) and (Y < R.Y + R.H - D(18)) then
    begin
      Txt(faSans, fs - 0.5, X, Y, FitText(faSans, (fs - 0.5) * S, L, CW - D(24) - TW(faSans, fsS, K), fitEnd), T.Text);
      TxtR(faSans, fsS + 0.5, X + CW - D(22), Y, K, T.Dim);
    end;
    Inc(Y, D(20.5));
  end;

  procedure Title(const L: AnsiString);
  begin
    if (Y > YTop + D(4)) and (Y < R.Y + R.H - D(18)) then
    begin
      Txt(faSemi, fs, X, Y, L, T.Text);
      C.Fill(X, Y + D(6), CW - D(22), D(1), T.Line);
    end;
    Inc(Y, D(26));
  end;

  procedure Fit_(Rows_: Integer);
  begin
    Need := D(26) + Round(Rows_ * 20.5 * S);
    if (Y + Need > YTop + H_ - HelpTop * D(20)) and (ColN < Cols - 1) and (Y > YTop + D(40) - HelpTop * D(20)) then
    begin
      if Y > MaxY then MaxY := Y;
      Inc(ColN);
      X := R.X + D(26) + ColN * CW;
      Y := YTop + D(22) - HelpTop * D(20);
    end;
  end;

  procedure Mail_;
  var
    N: Integer;
  begin
    Fit_(Length(Post));
    Title('In mail');
    for N := 0 to High(Post) do Row(KeyName(Post[N][0]), Post[N][1]);
    Inc(Y, D(14));
  end;

  procedure Paper_;
  var
    N: Integer;
  begin
    Fit_(High(Paper) + 1);
    Title('In PDF, Word and PowerPoint files');
    for N := 0 to High(Paper) do
      if Paper[N][0] = '' then begin Inc(Y, D(8)); Title('Their pages') end
      else Row(StringReplace(KeyName(Paper[N][0]), '  Ctrl+', KeyName('  Ctrl+'), []), Paper[N][1]);
    Inc(Y, D(14));
  end;

  procedure Book_;
  var
    N: Integer;
  begin
    Fit_(Length(Book));
    Title('In Excel files');
    for N := 0 to High(Book) do Row(StringReplace(KeyName(Book[N][0]), '  Ctrl+', KeyName('  Ctrl+'), []), Book[N][1]);
    Inc(Y, D(14));
  end;

  procedure Pics_;
  var
    N: Integer;
  begin
    Fit_(Length(Pics));
    Title('In pictures');
    for N := 0 to High(Pics) do Row(StringReplace(KeyName(Pics[N][0]), '  Ctrl+', KeyName('  Ctrl+'), []), Pics[N][1]);
    Inc(Y, D(14));
  end;

  procedure Prog_;
  var
    N: Integer;
  begin
    Fit_(Length(Prog));
    Title('In text and programs');
    for N := 0 to High(Prog) do Row(StringReplace(KeyName(Prog[N][0]), '  Ctrl+', KeyName('  Ctrl+'), []), Prog[N][1]);
    Inc(Y, D(14));
  end;

  procedure Days_;
  var
    N: Integer;
  begin
    Fit_(Length(Days));
    Title('In your day');
    for N := 0 to High(Days) do Row(KeyName(Days[N][0]), Days[N][1]);
    Inc(Y, D(14));
  end;

  procedure Seeks_;
  var
    N: Integer;
  begin
    Fit_(Length(Seeks));
    Title('In the search');
    for N := 0 to High(Seeks) do Row(KeyName(Seeks[N][0]), Seeks[N][1]);
    Inc(Y, D(14));
  end;

  procedure Songs_;
  var
    N: Integer;
  begin
    Fit_(Length(Songs));
    Title('In music');
    for N := 0 to High(Songs) do Row(KeyName(Songs[N][0]), Songs[N][1]);
    Inc(Y, D(14));
  end;

begin
  { as many columns as there is room for, and as high as they need then }
  Cols := EnsureRange((C.W - D(54)) div D(360), 1, 6);
  if C.W < D(900) then Cols := Max((C.W - D(54)) div D(285), 1);
  case Cols of
    1, 2, 3: Y := C.H;
    4: Y := D(1180);
    5: Y := D(980);
  else Y := D(840);
  end;
  R := Sheet(D(54) + Cols * D(365), Y, 0.5);
  C.Icon(icKey, R.X + D(24), R.Y + D(20), D(24), T.Text);
  Txt(faSemi, 18, R.X + D(58), R.Y + D(38), 'Everything from the keyboard', T.Text);
  X := R.X + R.W - D(24);
  Dec(X, Cap(X, R.Y + D(37), 'Esc', T.Dim, True) + D(8));
  TxtR(faSans, fsS + 0.5, X, R.Y + D(37), 'Close', T.Dim);
  YTop := R.Y + D(58);
  H_ := R.H - D(70);
  CW := (R.W - D(30)) div Cols;
  ColN := 0; MaxY := 0;
  X := R.X + D(26);
  Y := YTop + D(22) - HelpTop * D(20);
  { what belongs to the screen one is on comes first }
  if Screen in [scMail, scWrite] then Mail_;
  if Screen = scPdf then Paper_;
  if Screen = scSheet then Book_;
  if Screen = scPics then Pics_;
  if Screen = scMusic then Songs_;
  if Screen = scDay then Days_;
  if Screen = scSeek then Seeks_;
  if Screen in [scView, scEdit] then Prog_;
  Title('Moving around');
  for I := 0 to High(Basic) do Row(Basic[I][0], Basic[I][1]);
  Inc(Y, D(14));
  for G := 0 to High(Menus) do
  begin
    H_ := R.H - D(70);
    Need := 0;
    for I := 0 to Menus[G].Count - 1 do if Menus[G].Items[I] <> cmNone then Inc(Need);
    Fit_(Need);
    Title(Menus[G].Title);
    for I := 0 to Menus[G].Count - 1 do
      if Menus[G].Items[I] <> cmNone then Row(CmdKey(Menus[G].Items[I]), Cmds[Menus[G].Items[I]].Title);
    Inc(Y, D(14));
  end;
  if not (Screen in [scMail, scWrite]) then Mail_;
  if Screen <> scPdf then Paper_;
  if Screen <> scSheet then Book_;
  if Screen <> scPics then Pics_;
  if Screen <> scMusic then Songs_;
  if Screen <> scDay then Days_;
  if Screen <> scSeek then Seeks_;
  if not (Screen in [scView, scEdit]) then Prog_;
  if Y > MaxY then MaxY := Y;
  { never scroll past the end }
  if (HelpTop > 0) and (MaxY < R.Y + R.H - D(60)) then Dec(HelpTop);
end;

{ ---- file operations ---- }

procedure TApp.StartJob(K: TJobKind; const Src: TStrings_; const Dir, NewName: AnsiString);
begin
  if Job <> nil then begin Say('Wait until the current operation finishes', True); Exit end;
  if Src = nil then Exit;
  if InSpot(Src[0]) or SpotDir(Dir) then
  begin
    if K in [jkCopy, jkMove] then RunJob(TSpotJob.Transfer(K, Src, Dir, NewName), '', '') else RunJob(TSpotJob.Remove(Src), '', '');
    Exit;
  end;
  JobFocus := NewName;
  if (JobFocus = '') and (K in [jkCopy, jkMove]) and SameName(Dir, P[Act].Path) then JobFocus := NameOf(Src[0]);
  RunJob(TJob.Create(K, Src, Dir, NewName), JobFocus, '');
end;

procedure TApp.StartPairs(K: TJobKind; const Src, Dst: TStrings_; const Focus_, Words: AnsiString);
begin
  if Job <> nil then begin Say('Wait until the current operation finishes', True); Exit end;
  if InSpot(Src[0]) then RunJob(TSpotJob.Rename(Paired(Src, Dst)), Focus_, Words)
  else RunJob(TJob.CreateTo(K, Src, Dst), Focus_, Words);
end;

procedure TApp.RunJob(J: TJob; const Focus_, Words: AnsiString);
begin
  Job := J;
  JobShown := 0; AskAll := False;
  JobFocus := Focus_; JobSay := Words;
  if J is TSpotJob then
  begin
    TSpotJob(J).Views := Lst([P[0].Path, P[1].Path]);
    if Words = '' then JobSay := TSpotJob(J).Words;
  end;
  { most operations finish here, without a dialog flashing by }
  Job.Step(150);
  JobTick;
end;

procedure TApp.JobTick;
begin
  if Job.State in [jsScan, jsRun] then Job.Step(12);
  case Job.State of
    jsAsk: if Job.AskTitle <> '' then AskSpot else if Ov <> ovAsk then begin Ov := ovAsk; Btn := 1; Dirty := True end;
    jsDone: JobDone;
  else
    if NowMs - JobShown > 60 then
    begin
      if Ov = ovNone then Ov := ovJob;
      JobShown := NowMs;
      Dirty := True;
    end;
  end;
end;

procedure TApp.JobDone;
const
  Verb: array[TJobKind] of AnsiString = ('Copied ', 'Moved ', 'Moved to trash: ', 'Deleted ');
var
  J: TJob;
  M: AnsiString;
  I, N: Integer;
begin
  J := Job;
  Job := nil;
  if Ov in [ovJob, ovAsk] then Ov := ovNone;
  if (J is TSpotJob) and (TSpotJob(J).Path <> '') then
  begin
    ShowDone(TSpotJob(J));
    J.Free;
    Exit;
  end;
  if (J is TSpotJob) and (TSpotJob(J).Fetched <> '') then
  begin
    M := TSpotJob(J).Fetched;
    J.Free;
    OpenFile(M, FetchFor);
    Exit;
  end;
  for I := 0 to High(P[Act].E) do P[Act].E[I].Marked := False;
  Refresh;
  if (JobFocus <> '') and (Screen = scPanels) then begin P[Act].Focus(JobFocus); Reveal(Act) end;
  N := J.FilesDone - J.Skipped;
  M := Verb[J.Kind] + Plural(N, 'item', 'items');
  if J.Kind = jkCopy then M := M + ', ' + HumanSize(J.BytesDone);
  if J.Skipped > 0 then M := M + '; skipped ' + IntToStr(J.Skipped);
  if JobSay <> '' then M := JobSay;
  if J.Cancelled then M := 'Stopped. ' + M + ' before that.';
  if J.Errors <> nil then
  begin
    Errs := J.Errors;
    ErrTitle := Plural(Length(Errs), 'problem', 'problems');
    if N > Length(Errs) then ErrTitle := ErrTitle + '; the rest succeeded';
    Ov := ovErrors;
    List := 0; ListTop := 0;
  end
  else Say(M);
  if J.Moved <> nil then TagsFollow(J.Moved);
  Remember(J);
  { folders were tidied up }
  if JobSay <> '' then Refresh;
  J.Free;
  ShowNext;
end;

procedure TApp.DrawJob;
const
  Verb: array[TJobKind] of AnsiString = ('Copying', 'Moving', 'Moving to trash', 'Deleting');
var
  R: TRect;
  X, Y: Integer;
  F, Sec, Rate: Double;
  L: AnsiString;
begin
  if Job = nil then Exit;
  R := Sheet(D(520), D(172), 0.36);
  X := R.X + D(24);
  L := Job.Title;
  if L = '' then L := Verb[Job.Kind];
  if Job.State = jsScan then L := 'Counting files';
  Txt(faSemi, 16, X, R.Y + D(36), L, T.Text);
  if Job.FilesTotal > 0 then
    TxtR(faSans, fs, R.X + R.W - D(24), R.Y + D(36), Grouped(Job.FilesDone) + ' of ' + Grouped(Job.FilesTotal), T.Dim, True);
  Txt(faSans, fs, X, R.Y + D(62), FitText(faSans, fs * S, NameOf(Job.Current), R.W - D(48), fitMiddle), T.Dim);
  F := 0;
  if Job.State <> jsScan then
    if Job.BytesTotal > 0 then F := Job.BytesDone / Job.BytesTotal
    else if Job.FilesTotal > 0 then F := Job.FilesDone / Job.FilesTotal;
  ScaleBar(X, R.Y + D(76), R.W - D(48), D(12), F, T.Folder);
  Y := R.Y + D(112);
  Sec := (NowMs - Job.Started) / 1000;
  if (Job.BytesTotal > 0) and (Job.State <> jsScan) then
  begin
    L := HumanSize(Job.BytesDone) + ' of ' + HumanSize(Job.BytesTotal);
    if (Sec > 1) and (Job.BytesDone > 0) then
    begin
      Rate := Job.BytesDone / Sec;
      L := L + ', ' + HumanSize(Round(Rate)) + '/s';
      Sec := (Job.BytesTotal - Job.BytesDone) / Rate;
      if Sec > 90 then L := L + ', about ' + IntToStr(Round(Sec / 60)) + ' min left'
      else if Sec > 3 then L := L + ', about ' + IntToStr(Round(Sec)) + ' s left';
    end;
    Txt(faSans, fsS + 0.5, X, Y, L, T.Dim, True);
  end;
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(46), R.W - D(40), D(32)), Lst(['Stop']), -1, False);
end;

procedure TApp.DrawAsk;
var
  R, Q: TRect;
  A, B: TEntry;
  I, X, W_: Integer;

  procedure Card(CX_: Integer; const Head: AnsiString; const E: TEntry; Newer: Boolean);
  begin
    C.Round(CX_, R.Y + D(76), W_, D(78), R_(8), T.Panel);
    C.Frame(CX_, R.Y + D(76), W_, D(78), R_(8), S, T.Line);
    Txt(faSans, fsS + 0.5, CX_ + D(14), R.Y + D(97), Head, T.Dim);
    if Newer then TxtR(faSemi, fsS + 0.5, CX_ + W_ - D(14), R.Y + D(97), 'Newer', T.Good);
    Txt(faSemi, fs, CX_ + D(14), R.Y + D(119), HumanSize(E.Size), T.Text, True);
    Txt(faSans, fs, CX_ + D(14), R.Y + D(140), FormatDateTime('d mmm yyyy hh:nn:ss', E.Time), T.Text, True);
  end;

begin
  if Job = nil then Exit;
  if Job.AskDst = '' then
  begin
    R := Sheet(D(520), D(150), 0.36);
    C.Icon(icWarn, R.X + D(22), R.Y + D(20), D(20), T.Bad);
    Txt(faSemi, 16, R.X + D(50), R.Y + D(36), 'There is not enough room', T.Text);
    Txt(faSans, fs, R.X + D(24), R.Y + D(68), FitText(faSans, fs * S, HumanSize(Job.BytesTotal) + ' to write, and ' +
        HumanSize(Job.Room) + ' free in ' + Job.AskSrc, R.W - D(48), fitMiddle), T.Dim);
    Buttons(RectOf(R.X + D(20), R.Y + R.H - D(48), R.W - D(40), D(32)), Lst(['Go on', 'Cancel']), Btn, False);
    Exit;
  end;
  R := Sheet(D(560), D(258), 0.36);
  Stat(Job.AskSrc, A, True);
  Stat(Job.AskDst, B, True);
  Txt(faSemi, 16, R.X + D(24), R.Y + D(36),
      FitText(faSemi, 16 * S, NameOf(Job.AskDst) + ' already exists', R.W - D(48), fitMiddle), T.Text);
  Txt(faSans, fsS + 0.5, R.X + D(24), R.Y + D(60),
      FitText(faSans, (fsS + 0.5) * S, 'In ' + ParentOf(Job.AskDst), R.W - D(48), fitMiddle), T.Dim);
  W_ := (R.W - D(60)) div 2;
  Card(R.X + D(24), 'Already there', B, B.Time > A.Time);
  Card(R.X + D(36) + W_, 'Being placed', A, A.Time > B.Time);
  X := R.X + D(24);
  I := R.Y + D(172);
  Q := RectOf(X, I, D(240), D(22));
  C.Frame(X, I + D(1), D(17), D(17), R_(4), S, T.Dim);
  if AskAll then C.Icon(icCheck, X + D(1), I + D(2), D(15), T.Text);
  Txt(faSans, fs, X + D(26), I + D(14.5), 'All remaining files the same way', T.Text);
  C.Fill(X + D(26), I + D(17.5), Round(TW(faSans, fs, 'A')), D(1), T.Text);
  Hit(Q, hkKey, Ord('A'), 0);
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(48), R.W - D(40), D(32)),
          Lst(['Replace', 'Skip', 'Keep both', 'Cancel']), Btn, False);
end;

procedure TApp.DrawErrors;
var
  R: TRect;
  I, N, Y: Integer;
begin
  N := Length(Errs);
  ListRows := 10;
  if N < ListRows then ListRows := N;
  R := Sheet(D(680), D(116) + ListRows * D(24), 0.36);
  C.Icon(icWarn, R.X + D(22), R.Y + D(20), D(20), T.Bad);
  Txt(faSemi, 16, R.X + D(50), R.Y + D(36), ErrTitle, T.Text);
  Y := R.Y + D(68);
  for I := ListTop to ListTop + ListRows - 1 do
  begin
    if I > High(Errs) then Break;
    Txt(faSans, fs, R.X + D(24), Y, FitText(faSans, fs * S, Errs[I], R.W - D(52), fitMiddle), T.Text);
    Inc(Y, D(24));
  end;
  DrawTrack(R.X + R.W - D(12), R.Y + D(54), ListRows * D(24), ListTop, ListRows, N, True);
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(48), R.W - D(40), D(32)), Lst(['Close']), 0, False);
end;

{ ---- find files ---- }

procedure TApp.StartFind;
begin
  FindMask := Trim(Inp.Text);
  if FindMask = '' then Exit;
  FindStop;
  Found := nil;
  FindNow := FindRoot;
  List := 0; ListTop := 0;
  FindOn := True;
  if ToolPath(tlFd) = '' then begin FindStack := Lst([FindRoot]); Exit end;
  FindProc := TProc.Create;
  if not ToolStart(FindProc, tlFd, FindArgs(FindMask, FindRoot, 5000), FindRoot) then
  begin FindStop; FindWhy := 'fd could not be started' end;
end;

procedure TApp.FindStop;
begin
  if FindProc <> nil then FreeAndNil(FindProc);
  FindOn := False; FindStack := nil; FindWhy := '';
end;

procedure TApp.FindTick;
var
  L: TEntries;
  I: Integer;
  Dir, M: AnsiString;
  T0: QWord;
begin
  if FindProc <> nil then
  begin
    I := Length(Found);
    if FindProc.Done then
    begin
      TakeFound(FindProc.Out_, Found);
      { folders that may not be read are no failure }
      if (Found = nil) and (FindProc.ExitCode > 0) then M := ToolError(FindProc) else M := '';
      FindStop;
      FindWhy := M;
      Dirty := True;
    end
    else TakeFound(FindProc.Out_, Found);
    if Length(Found) <> I then Dirty := True;
    Exit;
  end;
  T0 := NowMs;
  M := FindMask;
  if (Pos('*', M) = 0) and (Pos('?', M) = 0) then M := '*' + M + '*';
  repeat
    if (FindStack = nil) or (Length(Found) >= 5000) then begin FindOn := False; FindStack := nil; Break end;
    Dir := FindStack[High(FindStack)];
    SetLength(FindStack, High(FindStack));
    FindNow := Dir;
    if not ListDir(Dir, L) then Continue;
    for I := High(L) downto 0 do
      { links are not followed: they can form loops }
      if L[I].IsDir and not L[I].IsLink then Push(FindStack, JoinPath(Dir, L[I].Name));
    for I := 0 to High(L) do
      if MaskMatch(M, L[I].Name) then Push(Found, JoinPath(Dir, L[I].Name));
  until NowMs - T0 > 12;
  Dirty := True;
end;

procedure TApp.DrawFind;
var
  R, Q: TRect;
  I, N, Y, X: Integer;
  Fg, Sub: TColor;
  L: AnsiString;
begin
  ListRows := (C.H - D(230)) div D(28);
  if ListRows > 16 then ListRows := 16;
  R := Sheet(D(760), D(134) + ListRows * D(28), 0.35);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(35), 'Find files', T.Text);
  TxtR(faSans, fsS + 0.5, R.X + R.W - D(22), R.Y + D(35),
       FitText(faSans, (fsS + 0.5) * S, 'In ' + FindRoot, R.W - D(180), fitMiddle), T.Dim);
  Field(RectOf(R.X + D(20), R.Y + D(50), R.W - D(40), D(36)), Inp, 'Part of a name, or *.pas;*.inc  size:+10M  newer:2d', faSans);
  Y := R.Y + D(96);
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(Found) then Break;
    Q := RectOf(R.X + D(14), Y, R.W - D(28), D(28));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    X := Q.X + D(12);
    L := FitText(faSans, fs * S, NameOf(Found[I]), Q.W * 0.5, fitMiddle);
    Txt(faSans, fs, X, Y + D(19), L, Fg);
    L := Copy(ParentOf(Found[I]), Length(FindRoot) + 1, MaxInt);
    if (L <> '') and (L[1] = Sep) then System.Delete(L, 1, 1);
    TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Y + D(19),
         FitText(faSans, (fsS + 0.5) * S, L, Q.W * 0.42, fitMiddle), Sub);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(28));
  end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(98), ListRows * D(28), ListTop, ListRows, Length(Found), True);
  if FindMask = '' then L := 'Enter starts the search'
  else begin
    L := Plural(Length(Found), 'match', 'matches');
    if FindOn then L := L + ', looking in ' + FindNow
    else if FindWhy <> '' then L := FindWhy
    else if Length(Found) >= 5000 then L := 'The first 5,000 matches. Use a narrower pattern to see the rest.'
    else if Found <> nil then L := L + '. Enter goes to the chosen one.'
    else L := 'Nothing matches ' + FindMask;
  end;
  Txt(faSans, fsS + 0.5, R.X + D(24), R.Y + R.H - D(15),
      FitText(faSans, (fsS + 0.5) * S, L, R.W - D(48), fitMiddle), T.Dim);
end;

{ Shows a file found by a search in its folder }
procedure TApp.Visit(const Path: AnsiString);
begin
  Ov := ovNone;
  if not Load(Act, ParentOf(Path), NameOf(Path)) then Exit;
  if (P[Act].Now_ <> nil) and not SameName(P[Act].Now_^.Name, NameOf(Path)) and not Hidden then
  begin Hidden := True; Rebuild(Act, NameOf(Path)); Rebuild(1 - Act, '') end;
end;

{ ---- keys for all of the above ---- }

function TApp.OverlayKey(K: Word; M: Byte): Boolean;
var
  I, N: Integer;
  X: AnsiString;

  procedure MenuStep(Dir: Integer);
  begin
    repeat
      ItemNo := (ItemNo + Dir + Menus[MenuNo].Count) mod Menus[MenuNo].Count;
    until Menus[MenuNo].Items[ItemNo] <> cmNone;
  end;

  { -1 when the letter belongs to no button }
  function ByLetter(const L: TStrings_): Integer;
  begin
    if (K >= Ord('A')) and (K <= Ord('Z')) and (M and (kmCtrl or kmAlt) = 0) then
      for Result := 0 to High(L) do if UpCase(L[Result][1]) = Chr(K) then Exit;
    Result := -1;
  end;

  procedure BtnStep(Count_: Integer);
  begin
    case K of
      kkLeft, kkUp: Btn := (Btn + Count_ - 1) mod Count_;
      kkRight, kkDown: Btn := (Btn + 1) mod Count_;
      kkTab: if M = kmShift then Btn := (Btn + Count_ - 1) mod Count_ else Btn := (Btn + 1) mod Count_;
    end;
  end;

begin
  Result := True;
  Dirty := True;
  case Ov of
    ovMenu:
      case K of
        kkEsc, kkF10: Ov := ovNone;
        kkLeft: if MenuX < 0 then begin MenuNo := (MenuNo + High(Menus)) mod Length(Menus); ItemNo := 0 end;
        kkRight: if MenuX < 0 then begin MenuNo := (MenuNo + 1) mod Length(Menus); ItemNo := 0 end;
        kkUp: MenuStep(-1);
        kkDown: MenuStep(1);
        kkHome: ItemNo := 0;
        kkEnd: begin ItemNo := 0; MenuStep(-1) end;
        kkEnter, kkSpace: if Enabled(Menus[MenuNo].Items[ItemNo]) then Exec(Menus[MenuNo].Items[ItemNo]);
      else
        if M and kmAlt <> 0 then
        begin
          for I := 0 to High(Menus) do
            if K = Ord(UpCase(Menus[I].Title[1])) then begin MenuNo := I; ItemNo := 0; MenuX := -1 end;
        end
        else if (M = 0) and (K >= Ord('A')) and (K <= Ord('Z')) then
        begin
          { a letter jumps to the next item starting with it }
          for I := 1 to Menus[MenuNo].Count do
          begin
            N := (ItemNo + I) mod Menus[MenuNo].Count;
            if (Menus[MenuNo].Items[N] <> cmNone) and (Cmds[Menus[MenuNo].Items[N]].Title[1] = Chr(K)) then
            begin ItemNo := N; Break end;
          end;
        end
        else if FindCmd(K, M) <> cmNone then Exec(FindCmd(K, M));
      end;
    ovPages: Result := PagesListKey(K, M);
    ovPalette:
      if K = kkEsc then Ov := ovNone
      else if K = kkEnter then RunPalette
      else if ListKey(K, Length(Pal)) then
      else begin
        X := Inp.Text;
        Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
        if X <> Inp.Text then FillPalette;
      end;
    ovPrompt:
      case K of
        kkEsc:
          if PrKind = prMeta then BackToMeta
          else begin
            Ov := ovNone;
            if PrKind = prMailPw then
            begin
              Ml.GiveUp;
              if DrBusy then begin DrBusy := False; DrErr := 'Not sent: the server needs the password.' end
              else if Ml.Boxes = nil then CloseMail;
            end;
            if PrKind = prPdfPw then ClosePdf;
            if PrKind = prSpot then AnswerSpot(99, '');
            if (PrKind = prGitAsk) and (Gt <> nil) then Gt.Stop_;
            PackPw := '';
          end;
        kkEnter:
          if (NHits > 0) and (Btn = 1) and MouseUsed then begin Btn := 0; OverlayKey(kkEsc, 0) end
          else AcceptPrompt;
        kkTab: if PrKind in [prCopy, prMove, prGoto, prAttach, prPdfAdd] then Complete(Inp, P[Act].Path, PrKind in [prAttach, prPdfAdd]);
        kkUp, kkDown:
          if (PrKind = prShell) and (ShHist <> nil) then
          begin
            if K = kkUp then Dec(ShHistAt) else Inc(ShHistAt);
            if ShHistAt < 0 then ShHistAt := 0;
            if ShHistAt > High(ShHist) then begin ShHistAt := Length(ShHist); InputSet(Inp, '') end
            else InputSet(Inp, ShHist[ShHistAt]);
          end;
      else
        { a password is not for the clipboard }
        if HiddenIn(PrKind) and (M and kmCtrl <> 0) and (K in [Ord('C'), Ord('X')]) then Exit;
        Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
        PrErr := '';
      end;
    ovConfirm:
      case K of
        kkEsc: AcceptConfirm(High(CfButtons));
        kkEnter, kkSpace: AcceptConfirm(Btn);
      else
        BtnStep(Length(CfButtons));
        I := ByLetter(CfButtons);
        if I >= 0 then AcceptConfirm(I);
      end;
    ovPlaces:
      case K of
        kkEsc: Ov := ovNone;
        kkEnter:
          begin
            Ov := ovNone;
            Act := PlcSide;
            if Plc[List].Path = '' then Exec(cmConnect) else Load(Act, Plc[List].Path, '');
          end;
        kkHome: begin List := 0; ListTop := 0 end;
        kkEnd: begin List := High(Plc) - 1; ListKey(kkDown, Length(Plc)) end;
      else
        if not ListKey(K, Length(Plc)) and (M and not kmAlt = 0) then
        begin
          { a drive letter goes there at once; other letters step through titles }
          for I := 0 to High(Plc) do
            if (Plc[I].Kind = pkDrive) and (Length(Plc[I].Path) = 3) and (Ord(Plc[I].Path[1]) = K) then
            begin List := I; OverlayKey(kkEnter, 0); Exit end;
          for I := 1 to Length(Plc) do
          begin
            N := (List + I) mod Length(Plc);
            if (Plc[N].Title <> '') and (Ord(UpCase(Plc[N].Title[1])) = K) then
            begin List := N; if N >= ListTop + ListRows then ListTop := N - ListRows + 1; if N < ListTop then ListTop := N; Break end;
          end;
        end;
      end;
    ovHelp:
      case K of
        kkUp: if HelpTop > 0 then Dec(HelpTop);
        kkDown: Inc(HelpTop);
        kkPgUp: begin Dec(HelpTop, 12); if HelpTop < 0 then HelpTop := 0 end;
        kkPgDn, kkSpace: Inc(HelpTop, 12);
        kkEsc, kkEnter, kkF1, kkF10: Ov := ovNone;
      end;
    ovJob: if (K in [kkEsc, kkEnter, Ord('S')]) and (Job <> nil) then begin Job.Cancel; JobDone end;
    ovAsk:
      begin
        if Job = nil then begin Ov := ovNone; Exit end;
        I := -1;
        if Job.AskDst = '' then
        begin
          case K of
            kkEsc: I := 1;
            kkEnter: I := Btn;
          else
            BtnStep(2);
            I := ByLetter(Lst(['Go on', 'Cancel']));
          end;
          if I < 0 then Exit;
          Ov := ovNone;
          if I = 0 then Job.Answer(anReplace) else Job.Answer(anCancel);
          JobTick;
          Exit;
        end;
        case K of
          kkEsc: I := 3;
          kkEnter: I := Btn;
          Ord('A'), kkSpace: AskAll := not AskAll;
        else
          BtnStep(4);
          I := ByLetter(Lst(['Replace', 'Skip', 'Keep both', 'Cancel']));
        end;
        if I < 0 then Exit;
        Ov := ovNone;
        if I = 3 then Job.Answer(anCancel)
        else if AskAll then Job.Answer(TAnswer(Ord(anReplaceAll) + I))
        else Job.Answer(TAnswer(I));
        JobTick;
      end;
    ovFind:
      case K of
        kkEsc: begin FindStop; Ov := ovNone end;
        kkEnter:
          if Trim(Inp.Text) <> FindMask then StartFind
          else if List <= High(Found) then
          begin
            FindStop;
            Visit(Found[List]);
          end;
      else
        if (Found = nil) or not ListKey(K, Length(Found)) then
          Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
      end;
    ovTags: Result := TagKey(K, M);
    ovByTag: Result := ByTagKey(K, M);
    ovMeta: Result := MetaKey(K, M);
    ovBoxes: Result := BoxesKey(K, M);
    ovAccount: Result := AccountKey(K, M);
    ovHeads: Result := HeadsKey(K, M);
    ovNaming: Result := NamingKey(K, M);
    ovDay: Result := DayFormKey(K, M);
    ovGitMenu: Result := GitMenuKey(K, M);
    ovCommit: Result := CommitKey(K, M);
    ovLsp: Result := LspListKey(K, M);
    ovOwn: Result := OwnListKey(K, M);
    ovOwnRun: if (K = kkEsc) and (Own <> nil) then Own.Stop_;
    ovLspWords:
      case K of
        kkUp: Dec(LsTop);
        kkDown: Inc(LsTop);
        kkPgUp: Dec(LsTop, 10);
        kkPgDn: Inc(LsTop, 10);
      else Ov := ovNone;
      end;
    ovErrors:
      if K in [kkEsc, kkEnter, kkSpace, Ord('C')] then Ov := ovNone
      else ListKey(K, Length(Errs) - ListRows + 1);
  end;
end;
