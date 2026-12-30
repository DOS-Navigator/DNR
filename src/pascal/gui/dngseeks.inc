{ One box that finds everything. What does not depend on how it is drawn is in dngseek.pas.
  Included by dngapp.pas; the terminal interface has the same keys in SEEKVIEW.PAS. }

const
  SkIcons: array[TSeekPart] of TIcon = (icSearch, icDoc, icCalendar, icMail, icImage, icAudio, icCode, icFolder, icDrive);

procedure TApp.OpenSeek;
begin
  if ToolPath(tlSeek) = '' then begin Say(ToolMissing(tlSeek), True); Exit end;
  if not GoKind([scSeek]) then
  begin
    GoHome;
    Screen := scSeek;
  end;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
  if Sk = nil then begin Sk := TSeek.Create; InputSet(SkIn, '') end;
  { what is there is replaced by what is typed }
  SkIn.Anchor := 0; SkIn.Caret := Length(SkIn.Text);
  Sk.Arrive;
  Dirty := True;
end;

procedure TApp.CloseSeek;
begin
  Sk.Leave;
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Refresh;
end;

procedure TApp.SeekTick;
begin
  Sk.Watched := (Screen = scSeek) or Beside and (Pages[IndexOf(Panes[1 - PaneNow])].Screen = scSeek);
  Sk.Other := Ml;
  if not Sk.Tick then Exit;
  Dirty := True;
  if Sk.Error <> '' then begin if KindOpen([scSeek]) >= 0 then Say(Sk.Error, True); Sk.Error := '' end;
  if Sk.Say_ <> '' then begin Say(Sk.Say_); Sk.Say_ := '' end;
end;

{ ---- drawing ---- }

function TApp.SeekIcon(const R: TSeekRow; out Col: TColor): TIcon;
begin
  Col := T.Dim;
  case R.Kind of
    skFolder, skPlace: begin Result := icFolder; Col := T.Folder end;
    skEvent: begin Result := icCalendar; Col := T.Good end;
    skTask: begin Result := icBox; Col := T.Good end;
    skPerson: begin Result := icPerson; Col := T.Good end;
    skNote: begin Result := icPencil; Col := T.Good end;
    skMail, skLetter: begin Result := icMail; Col := T.Mark end;
  else
    Result := KindIcon(KindOf(NameOf(R.Path)));
    Col := KindColor(T, KindOf(NameOf(R.Path)));
  end;
end;

procedure TApp.DrawSeekTabs(const R: TRect);
var
  X, W_, All: Integer;
  Pt_: TSeekPart;
  Q: TRect;
  L: AnsiString;
begin
  { as many names as there is room for }
  All := 0;
  for Pt_ := Low(TSeekPart) to High(TSeekPart) do Inc(All, D(50) + Round(TW(faSemi, fs, SeekTitle(Pt_))));
  X := R.X;
  for Pt_ := Low(TSeekPart) to High(TSeekPart) do
  begin
    L := SeekTitle(Pt_);
    if (All > R.W) and (Pt_ <> Sk.Part) then L := '';
    W_ := D(34);
    if L <> '' then Inc(W_, Round(TW(faSemi, fs, L)) + D(12));
    { apart from those that are looked for }
    if Pt_ = spWhere then X := Max(X, R.X + R.W - W_);
    Q := RectOf(X, R.Y, W_, R.H);
    if Pt_ = Sk.Part then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Raised); C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Faint) end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), WithAlpha(T.Text, 18));
    if Pt_ = Sk.Part then C.Icon(SkIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text)
    else C.Icon(SkIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Dim);
    if L <> '' then
      if Pt_ = Sk.Part then Txt(faSemi, fs, Q.X + D(33), Q.Y + D(20), L, T.Text) else Txt(faSans, fs, Q.X + D(33), Q.Y + D(20), L, T.Dim);
    Hit(Q, hkSide, Ord(Pt_), 0);
    Inc(X, W_ + D(4));
  end;
end;

procedure TApp.DrawSeekList(const R: TRect);
var
  I, X, Y, W_, Row, Right_: Integer;
  Q: TRect;
  Fg, Sub_, Col: TColor;
  Ic: TIcon;
  L: AnsiString;
begin
  DayPanel(R, True);
  Hit(R, hkMail, -1, 0);
  Row := D(44);
  SkRows := Max((R.H - D(12)) div Row, 1);
  Sk.GoRow(Sk.Cur);
  if Sk.Cur < Sk.Top then Sk.Top := Sk.Cur;
  if Sk.Cur >= Sk.Top + SkRows then Sk.Top := Sk.Cur - SkRows + 1;
  if Sk.Top > Max(Length(Sk.Rows) - SkRows, 0) then Sk.Top := Max(Length(Sk.Rows) - SkRows, 0);
  Y := R.Y + D(6);
  for I := Sk.Top to Min(Sk.Top + SkRows - 1, High(Sk.Rows)) do
    with Sk.Rows[I] do
    begin
      Q := RectOf(R.X + D(8), Y, R.W - D(22), Row - D(2));
      Inc(Y, Row);
      Fg := T.Text; Sub_ := T.Dim;
      Ic := SeekIcon(Sk.Rows[I], Col);
      if I = Sk.Cur then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent; Col := T.OnAccent end
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
      Hit(Q, hkMail, I, 0);
      X := Q.X + D(10);
      if Kind = skPlace then if Size >= 0 then Ic := icTicked else Ic := icBox;
      C.Icon(Ic, X, Q.Y + D(11), D(20), Col);
      if Kind = skPlace then Hit(RectOf(X - D(6), Q.Y, D(32), Q.H), hkMail, I, 1);
      Inc(X, D(32));
      Right_ := Q.X + Q.W - D(10);
      L := SeekWhen(Time);
      if Kind = skPlace then
        if Size < 0 then L := '' else if Away then L := 'Not there now' else L := Plural(Size, 'file', 'files');
      if L <> '' then Dec(Right_, Round(TxtR(faSans, fsS + 0.5, Right_, Q.Y + D(26), L, Sub_, True)) + D(12));
      W_ := Right_ - X;
      L := Title; if L = '' then L := 'No title';
      if Where_ = '' then Txt(faSans, fs, X, Q.Y + D(26), FitText(faSans, fs * S, L, W_, fitMiddle), Fg)
      else begin
        Txt(faSans, fs, X, Q.Y + D(18), FitText(faSans, fs * S, L, W_, fitMiddle), Fg);
        Txt(faSans, fsS + 0.5, X, Q.Y + D(34), FitText(faSans, (fsS + 0.5) * S, Where_, W_, fitMiddle), Sub_);
      end;
    end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), Sk.Top, SkRows, Length(Sk.Rows), True);
  if (Sk.Rows <> nil) or not Sk.Loaded then Exit;
  if Sk.Query <> '' then L := 'Nothing has ' + Sk.Query else L := 'Nothing here yet';
  if Sk.Reading then L := L + '. The files are still being read';
  Words_(R.X + D(24), R.Y + D(40), R.W - D(48), KeyWords(L), T.Dim);
end;

{ A line with the words that were found between #1 and #2. The Y of the next line }
function TApp.SeekWords(X, Y, W_: Integer; const Str: AnsiString): Integer;
var
  I, J, X0: Integer;
  On_: Boolean;
  Pt_: AnsiString;
  W1: Integer;

  { how long the word that begins at I is, marks apart }
  function Ahead(I: Integer): Integer;
  var
    Pt_: AnsiString;
  begin
    Pt_ := '';
    while (I <= Length(Str)) and (Str[I] <> ' ') do begin if Str[I] > #2 then Pt_ := Pt_ + Str[I]; Inc(I) end;
    Result := Round(TW(faSans, fs, Pt_));
  end;

begin
  X0 := X; On_ := False;
  I := 1;
  while I <= Length(Str) do
  begin
    if (I = 1) or (Str[I - 1] = ' ') then if (X > X0) and (X + Ahead(I) > X0 + W_) then begin X := X0; Inc(Y, D(21)) end;
    case Str[I] of
      #1: begin On_ := True; Inc(I); Continue end;
      #2: begin On_ := False; Inc(I); Continue end;
    end;
    J := I;
    while (J <= Length(Str)) and (Str[J] > #2) and (Str[J] <> ' ') do Inc(J);
    if (J <= Length(Str)) and (Str[J] = ' ') then Inc(J);
    Pt_ := Copy(Str, I, J - I);
    W1 := Round(TW(faSans, fs, Pt_));
    if On_ then C.Round(X - D(1), Y - D(14), W1 + D(2), D(19), R_(3), WithAlpha(T.Mark, 70));
    { one that is wider than the card }
    if X + W1 > X0 + W_ + D(4) then Pt_ := FitText(faSans, fs * S, Pt_, X0 + W_ - X, fitEnd);
    Txt(faSans, fs, X, Y, Pt_, T.Text);
    Inc(X, W1);
    I := J;
  end;
  Result := Y + D(21);
end;

{ The places in it that have the words }
procedure TApp.DrawSeekCard(const R: TRect);
var
  I, X, Y, W_: Integer;
  Col: TColor;
  Ic: TIcon;
  L: AnsiString;
begin
  DayPanel(R, False);
  X := R.X + D(20); W_ := R.W - D(40);
  C.Clip(RectOf(R.X, R.Y + D(2), R.W, R.H - D(6)));
  if Sk.Part = spWhere then
  begin
    Txt(faSemi, 17, X, R.Y + D(34), FitText(faSemi, 17 * S, 'Where dn looks', W_, fitEnd), T.Text);
    Y := Words_(X, R.Y + D(62), W_, 'Choose the folders with Space. dn reads the files in them once and keeps an index of their words, so that it finds everything at once.', T.Text);
    Y := Words_(X, Y + D(10), W_, 'The index stays on this computer. A folder that you take off is forgotten in it, too.', T.Text);
    Y := Words_(X, Y + D(10), W_, 'Your day is always found, and mail is looked for on its server.', T.Text);
    Y := Words_(X, Y + D(10), W_, 'Left out are hidden files, what git ignores, and files that are only in the cloud: of those the name is found.', T.Dim);
    if Sk.Items > 0 then Words_(X, Y + D(10), W_, Plural(Sk.Items, 'item', 'items') + ' in the index', T.Dim);
    C.NoClip;
    Exit;
  end;
  I := Sk.Now_;
  if I < 0 then begin C.NoClip; Exit end;
  Ic := SeekIcon(Sk.Rows[I], Col);
  C.Icon(Ic, X, R.Y + D(18), D(22), Col);
  with Sk.Rows[I] do
  begin
    L := Title; if L = '' then L := 'No title';
    Txt(faSemi, 17, X + D(32), R.Y + D(35), FitText(faSemi, 17 * S, L, W_ - D(32), fitMiddle), T.Text);
    Y := R.Y + D(62);
    if Where_ <> '' then begin Y := Words_(X, Y, W_, Where_, T.Dim) end;
    L := '';
    if Kind in [skEvent, skTask, skLetter] then begin if Time > 0 then L := DateText(Time) + ', ' + ClockText(Time) end
    else begin
      if Size > 0 then L := HumanSize(Size);
      if (Time > 0) and (Kind <> skFolder) then begin if L <> '' then L := L + ', '; L := L + DateNear(Time) + ' ' + ClockText(Time) end;
    end;
    if L <> '' then Y := Words_(X, Y, W_, L, T.Dim);
    if Kind = skLetter then Y := Words_(X, Y + D(10), W_, KeyWords('This letter is on the server. Enter opens it'), T.Dim);
  end;
  Inc(Y, D(8));
  if Sk.SaidOf = Sk.Rows[I].Id + #9 + Sk.Query then
    for I := 0 to High(Sk.Said) do
    begin
      if Y > R.Y + R.H then Break;
      if I > 0 then begin C.Fill(X, Y - D(12), W_, D(1), T.Line); Inc(Y, D(8)) end;
      Y := SeekWords(X, Y, W_, Sk.Said[I].Text) + D(6);
    end;
  C.NoClip;
end;

procedure TApp.DrawSeek;
var
  Y, H_, W_: Integer;
  Info: AnsiString;
begin
  Info := Sk.Progress;
  if (Info = '') and Sk.Loaded and (Sk.Part <> spWhere) then
    if Sk.Total >= 10000 then Info := 'More than 10000' else if Sk.Query <> '' then Info := Plural(Max(Sk.Total, Length(Sk.Rows)), 'result', 'results') else Info := 'What was changed last';
  DrawDocHead(icSearch, 'Search', Info, T.Accent);
  FieldIn(RectOf(D(12), D(42), C.W - D(24), D(36)), SkIn, 'Words or a name.  "Words together"  -without  type:pdf  in:folder  newer:7d  size:+2M', faSans, Sk.Part <> spWhere, False);
  Hit(RectOf(D(12), D(42), C.W - D(24), D(36)), hkField, 0, 0);
  DrawSeekTabs(RectOf(D(12), D(86), C.W - D(24), D(30)));
  Y := D(124);
  H_ := C.H - Y - D(52);
  if Msg <> '' then Dec(H_, D(32));
  if C.W < D(820) then DrawSeekList(RectOf(D(12), Y, C.W - D(24), H_))
  else begin
    W_ := Round((C.W - D(32)) * 0.52);
    DrawSeekList(RectOf(D(12), Y, W_, H_));
    DrawSeekCard(RectOf(D(20) + W_, Y, C.W - D(32) - W_, H_));
  end;
  if Msg <> '' then DrawShell(Y + H_ + D(5));
  if Sk.Part = spWhere then BarCells(['Esc', 'Tab', 'Space', 'Ctrl+N', 'Ctrl+R'], ['Close', 'Everything', 'Look here, or not', 'Another folder', 'Read again'])
  else if C.W < D(760) then BarCells(['Esc', 'Tab', 'Enter', 'F3', 'F9'], ['Close', 'Next', 'Open', 'View', 'Its folder'])
  else BarCells(['Esc', 'Tab', 'Enter', 'F3', 'F4', 'F9', 'Alt+F1', 'Ctrl+R'], ['Close', 'Next kind', 'Open', 'View', 'Edit', 'Its folder', 'Where', 'Read again']);
end;

{ ---- keys and mouse ---- }

{ Opens what is under the cursor, the way a command does it }
procedure TApp.SeekOpen(Cm: TCmd);
var
  R: TSeekRow;
  N: Integer;
  W_: AnsiString;
begin
  if Sk.Now_ < 0 then Exit;
  R := Sk.Rows[Sk.Cur];
  N := 0;
  if (Sk.Said <> nil) and (Sk.SaidOf = R.Id + #9 + Sk.Query) then N := Sk.Said[0].Line;
  case R.Kind of
    skPlace: Sk.Toggle;
    skEvent, skTask, skPerson:
      begin
        OpenDay;
        if (Screen <> scDay) or (Agd = nil) then Exit;
        case R.Kind of
          skEvent: begin Agd.Go(dpMonth); if R.Time > 0 then Agd.GoDate(R.Time); DySide := 1 end;
          skTask: Agd.Go(dpTasks);
        else Agd.Go(dpPeople);
        end;
        Agd.Goto_(R.Item);
      end;
    skLetter:
      begin
        MlWant := R.Account;
        OpenMail;
        if Ml <> nil then Ml.Show_(R.Account, R.Box, R.Item);
      end;
    skFolder:
      begin
        GoHome;
        Load(Act, R.Path, '');
      end;
  else
    if not Exists(R.Path) then begin Say(R.Title + ' is not there any more', True); Exit end;
    if Cm = cmUp then begin GoHome; Visit(R.Path); Exit end;
    if (R.Kind = skNote) and (Cm = cmOpen) then Cm := cmEdit;
    { what dn shows itself is shown, at the words; the rest belongs to other programs }
    if (Cm = cmOpen) and (R.Kind in [skDoc, skPicture, skSound, skCode, skMail]) then Cm := cmView;
    W_ := Sk.Query;
    if Cm <> cmOpen then GoHome;
    OpenFile(R.Path, Cm);
    if (Screen in [scView, scEdit]) and (Doc <> nil) and (N > 1) and (N <= Doc.Count) and (W_ <> '') then
    begin
      Doc.Move_(0, N - 1, False);
      if Screen = scView then VTop := Max(N - 4, 0) else SeeCaret;
    end;
    Settle;
  end;
end;

function TApp.SeekKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;

  procedure ToPart(N: Integer);
  const
    Many = Ord(High(TSeekPart)) + 1;
  begin
    Sk.Go(TSeekPart((Ord(Sk.Part) + N + Many) mod Many));
  end;

begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  if (M = kmCtrl) and (K = Ord('R')) then begin Sk.Update; Exit end;
  if (M = kmCtrl) and (K = Ord('N')) then begin K := kkIns; M := 0 end;
  if (M = kmAlt) and (K = kkF1) then begin if Sk.Part = spWhere then Sk.Go(spAll) else Sk.Go(spWhere); Exit end;
  case K of kkEnter, kkF3, kkF4, kkF9, kkF8, kkDel: if M = 0 then Sk.Settle end;
  if (K = kkEsc) or (K = kkF10) then
  begin
    if MsgBad then begin Msg := ''; MsgBad := False end
    else if (SkIn.Text <> '') and (Sk.Part <> spWhere) then begin InputSet(SkIn, ''); Sk.Look('') end
    else CloseSeek;
    Exit;
  end;
  if K = kkTab then begin if M = kmShift then ToPart(-1) else if M = 0 then ToPart(1) else Result := False; Exit end;
  if M = 0 then
    case K of
      kkUp: begin Sk.Step(-1); Exit end;
      kkDown: begin Sk.Step(1); Exit end;
      kkPgUp: begin Sk.Step(1 - Max(SkRows, 2)); Exit end;
      kkPgDn: begin Sk.Step(Max(SkRows, 2) - 1); Exit end;
      kkEnter: begin SeekOpen(cmOpen); Exit end;
      kkF3: begin SeekOpen(cmView); Exit end;
      kkF4: begin SeekOpen(cmEdit); Exit end;
      kkF9: if Sk.Part <> spWhere then begin SeekOpen(cmUp); Exit end;
    end;
  if Sk.Part = spWhere then
  begin
    case K of
      kkSpace: Sk.Toggle;
      kkF8, kkDel: if (Sk.Now_ >= 0) and (Sk.Rows[Sk.Cur].Size >= 0) then Sk.Toggle;
      kkIns: Ask(prSeekDir, 'Look in another folder', 'Folder', 'Look here', LocalDir(P[Act].Path));
      kkHome: Sk.GoRow(0);
      kkEnd: Sk.GoRow(High(Sk.Rows));
    else Result := False;
    end;
    Exit;
  end;
  if (K = kkHome) and (M = kmCtrl) then begin Sk.GoRow(0); Exit end;
  if (K = kkEnd) and (M = kmCtrl) then begin Sk.GoRow(High(Sk.Rows)); Exit end;
  X := SkIn.Text;
  Result := InputKey(SkIn, K, M, @ClipGet, @ClipPut);
  if SkIn.Text <> X then Sk.Look(SkIn.Text);
end;

procedure TApp.SeekTyped(const Str: AnsiString);
begin
  { words belong to what is looked for }
  if Sk.Part = spWhere then if Str = ' ' then Exit else Sk.Go(spAll);
  InputInsert(SkIn, Str);
  Sk.Look(SkIn.Text);
end;

procedure TApp.SeekPress(const H: THit; const E: TEvent);
begin
  case H.Kind of
    hkSide: Sk.Go(TSeekPart(H.A));
    hkField: if Sk.Part = spWhere then Sk.Go(spAll);
    hkMail:
      if H.A >= 0 then
      begin
        Sk.Cur := H.A;
        if H.B = 1 then Sk.Toggle else if E.Clicks = 2 then SeekKey(kkEnter, 0);
      end;
  end;
end;
