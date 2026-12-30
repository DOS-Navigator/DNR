{ Part of dngapp.pas: new names for many files, with a look at them before }

const
  NmNames: array[0..3] of AnsiString = ('New name', 'Find', 'Replace with', 'Count from');
  NmLetters: array[TLetters] of AnsiString = ('as they are', 'small', 'CAPITAL', 'Capital Words');

procedure TApp.OpenNaming(const Sel: TStrings_);
begin
  if Sel = nil then Exit;
  NmFiles := Sel;
  NmRule := UsualNaming;
  NmAt := 0; Btn := 0; List := 0; ListTop := 0;
  InputSet(NmIn[0], NmRule.Pattern);
  NmIn[0].Anchor := 0;
  InputSet(NmIn[1], ''); InputSet(NmIn[2], ''); InputSet(NmIn[3], '1');
  Ov := ovNaming;
  FillNaming;
end;

procedure TApp.FillNaming;
var
  I: Integer;
begin
  NmRule.Pattern := NmIn[0].Text;
  NmRule.Find := NmIn[1].Text;
  NmRule.Put := NmIn[2].Text;
  NmRule.Start := StrToIntDef(Trim(NmIn[3].Text), 1);
  NmNew := NewNames(NmFiles, NmRule, NmWrong);
  NmBad := 0; NmDiffer := 0;
  for I := 0 to High(NmFiles) do
  begin
    if NmWrong[I] <> '' then Inc(NmBad);
    if NmNew[I] <> NameOf(NmFiles[I]) then Inc(NmDiffer);
  end;
  Dirty := True;
end;

procedure TApp.DrawNaming;
var
  R, F: TRect;
  I, Y, X, W1, H_: Integer;
  Old, L: AnsiString;
  Col: TColor;
begin
  H_ := D(24);
  { as many rows as there are files and room }
  ListRows := (C.H - D(420)) div H_;
  if ListRows > 14 then ListRows := 14;
  if ListRows < 3 then ListRows := 3;
  if ListRows > Length(NmFiles) then ListRows := Length(NmFiles);
  R := Sheet(D(760), D(330) + ListRows * H_, 0.3);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(36), 'Rename ' + Plural(Length(NmFiles), 'item', 'items'), T.Text);
  Y := R.Y + D(56);
  for I := 0 to High(NmIn) do
  begin
    F := RectOf(R.X + D(122), Y, R.W - D(142), D(32));
    if I = 3 then F.W := D(110);
    Txt(faSans, fs, R.X + D(22), Y + D(21), NmNames[I], T.Dim);
    L := '';
    if I = 1 then L := 'Nothing' else if I = 2 then L := 'Nothing: what is found goes';
    FieldIn(F, NmIn[I], L, faMono, I = NmAt, False);
    Hit(F, hkField, I, 0);
    if I = 3 then
    begin
      X := F.X + F.W + D(22);
      L := KeyName('Alt+L') + '  Letters ' + NmLetters[NmRule.Letters];
      Txt(faSans, fs, X, Y + D(21), L, T.Text);
      Hit(RectOf(X, Y, Round(TW(faSans, fs, L)), D(32)), hkKey, Ord('L'), kmAlt);
      Inc(X, D(232));
      L := KeyName('Alt+R') + '  Regular expression';
      if NmRule.Regular then Col := T.Text else Col := T.Dim;
      if NmRule.Regular then C.Icon(icCheck, X - D(18), Y + D(8), D(15), T.Good);
      Txt(faSans, fs, X, Y + D(21), L, Col);
      Hit(RectOf(X, Y, Round(TW(faSans, fs, L)), D(32)), hkKey, Ord('R'), kmAlt);
    end;
    Inc(Y, D(38));
  end;
  Inc(Y, D(14));
  Txt(faSans, fsS + 0.5, R.X + D(22), Y, FitText(faSans, (fsS + 0.5) * S,
      '[N] name   [E] type   [C] counter, [C3] with 3 digits   [N2-5] letters 2 to 5   [Y] [M] [D] date   [P] folder', R.W - D(44), fitEnd), T.Dim);
  Inc(Y, D(14));
    C.Fill(R.X + D(20), Y, R.W - D(40), D(1), T.Line);
  W1 := (R.W - D(84)) div 2;
  for I := ListTop to ListTop + ListRows - 1 do
  begin
    if I > High(NmFiles) then Break;
    Inc(Y, H_);
    Old := NameOf(NmFiles[I]);
    Txt(faSans, fs, R.X + D(22), Y - D(6), FitText(faSans, fs * S, Old, W1, fitMiddle), T.Dim);
    Txt(faSans, fs, R.X + D(30) + W1, Y - D(6), #$E2#$86#$92, T.Dim);
    if NmWrong[I] <> '' then
    begin
      Col := T.Bad;
      L := NmNew[I];
      if L <> '' then L := L + '  ';
      L := L + NmWrong[I];
    end
    else begin
      L := NmNew[I];
      if L = Old then Col := T.Dim else Col := T.Text;
    end;
    Txt(faSans, fs, R.X + D(54) + W1, Y - D(6), FitText(faSans, fs * S, L, W1, fitMiddle), Col);
  end;
  DrawTrack(R.X + R.W - D(12), Y - ListRows * H_ + D(4), ListRows * H_, ListTop, ListRows, Length(NmFiles), True);
  if NmBad > 0 then L := Plural(NmBad, 'name does', 'names do') + ' not work yet'
  else if NmDiffer = 0 then L := 'Nothing changes yet'
  else L := Plural(NmDiffer, 'new name', 'new names') + '. ' + KeyName('Ctrl+Z') + ' takes it back later.';
  if NmBad > 0 then Col := T.Bad else Col := T.Dim;
  Txt(faSans, fsS + 0.5, R.X + D(22), R.Y + R.H - D(27), L, Col);
  I := Btn;
  if NmAt <= High(NmIn) then I := 0;
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(48), R.W - D(40), D(32)), Lst(['Rename', 'Cancel']), I, False);
end;

procedure TApp.AcceptNaming;
var
  A, B: TStrings_;
begin
  if NmBad > 0 then
  begin
    { to the first one that is wrong }
    ListTop := 0;
    while (ListTop < High(NmFiles)) and (NmWrong[ListTop] = '') do Inc(ListTop);
    Dirty := True;
    Exit;
  end;
  if not Renaming(NmFiles, NmNew, A, B) then begin Ov := ovNone; Say('No name was changed'); Exit end;
  Ov := ovNone;
  StartPairs(jkMove, A, B, NmNew[0], 'Renamed ' + Plural(NmDiffer, 'item', 'items'));
end;

function TApp.NamingKey(K: Word; M: Byte): Boolean;

  procedure Go(I: Integer);
  begin
    NmAt := (I + Length(NmIn) + 2) mod (Length(NmIn) + 2);
    Btn := 0;
    if NmAt > High(NmIn) then Btn := NmAt - Length(NmIn)
    else begin NmIn[NmAt].Caret := Length(NmIn[NmAt].Text); NmIn[NmAt].Anchor := 0 end;
  end;

  procedure Roll(N: Integer);
  begin
    ListTop := ListTop + N;
    if ListTop > Length(NmFiles) - ListRows then ListTop := Length(NmFiles) - ListRows;
    if ListTop < 0 then ListTop := 0;
  end;

begin
  Result := True;
  Dirty := True;
  if (M = kmAlt) and (K = Ord('L')) then
  begin
    if NmRule.Letters = High(TLetters) then NmRule.Letters := Low(TLetters) else Inc(NmRule.Letters);
    FillNaming;
    Exit;
  end;
  if (M = kmAlt) and (K = Ord('R')) then begin NmRule.Regular := not NmRule.Regular; FillNaming; Exit end;
  case K of
    kkEsc: Ov := ovNone;
    kkTab: if M = kmShift then Go(NmAt - 1) else Go(NmAt + 1);
    kkUp: Go(NmAt - 1);
    kkDown: Go(NmAt + 1);
    kkPgUp: Roll(1 - ListRows);
    kkPgDn: Roll(ListRows - 1);
    kkEnter: if (Btn = 1) and ((NmAt > High(NmIn)) or MouseUsed) then Ov := ovNone else AcceptNaming;
  else
    if NmAt > High(NmIn) then
    begin
      if K = kkLeft then Go(NmAt - 1) else if K = kkRight then Go(NmAt + 1);
      Exit;
    end;
    Result := InputKey(NmIn[NmAt], K, M, @ClipGet, @ClipPut);
    FillNaming;
  end;
end;

{ ---- taking back ---- }

procedure TApp.AskUndo;
var
  W, N: AnsiString;
begin
  if Job <> nil then begin Say('Wait until the current operation finishes', True); Exit end;
  W := UndoWhat;
  if W = '' then begin Say('There is nothing to take back', True); Exit end;
  N := UndoNote;
  if not UndoTrashes and (N = '') then begin DoUndo; Exit end;
  if UndoTrashes then
    if N <> '' then N := 'The copies go to the trash. ' + N else N := 'The copies go to the trash.';
  Confirm(cfUndo, 'Undo ' + W + '?', [N], ['Undo', 'Cancel'], False);
end;

procedure TApp.DoUndo;
var
  W: AnsiString;
  J: TJob;
begin
  W := UndoWhat;
  J := UndoJob;
  if J = nil then begin Say('Nothing is left of it', True); Exit end;
  RunJob(J, '', 'Undone: ' + W);
end;
