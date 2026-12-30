{ Your day: today, the calendar, tasks, people and notes. What does not depend on how it is
  drawn is in dngday.pas. Included by dngapp.pas; the terminal interface has the same keys in
  DAYVIEW.PAS. }

const
  DyIcons: array[TDayPart] of TIcon = (icClock, icCalendar, icTicked, icPerson, icPencil, icRepeat);

procedure TApp.OpenDay;
var
  Id: AnsiString;
begin
  if ToolPath(tlDay) = '' then begin Say(ToolMissing(tlDay), True); Exit end;
  if not GoKind([scDay]) then
  begin
    GoHome;
    Screen := scDay;
    DySide := 0;
  end;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
  if Agd = nil then Agd := TDay.Create;
  Id := '';
  { it leads to what one was reminded of }
  if Agd.Rings <> nil then Id := Agd.Rings[High(Agd.Rings)].Id;
  Agd.Rings := nil;
  if Id <> '' then begin Agd.Go(dpToday); Agd.Goto_(Id) end else Agd.Go(Agd.Part);
  Agd.Arrive;
  Dirty := True;
end;

procedure TApp.CloseDay;
begin
  if (Agd.Sync <> nil) and (Agd.Sync.NeedPassword <> '') then Agd.Sync.Give('');
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Refresh;
end;

procedure TApp.DayTick;
var
  F: AnsiString;
begin
  Agd.Watched := (Screen = scDay) or Beside and (Pages[IndexOf(Panes[1 - PaneNow])].Screen = scDay);
  Agd.Watch;
  if Agd.Tick then
  begin
    Dirty := True;
    if Agd.Error <> '' then begin if KindOpen([scDay]) >= 0 then Say(Agd.Error, True); Agd.Error := '' end;
    if Agd.Say_ <> '' then begin Say(Agd.Say_); Agd.Say_ := '' end;
    if Agd.FormDone then
    begin
      Agd.FormDone := False;
      if Ov = ovDay then begin Ov := ovNone; Say(Agd.FormSaid) end;
    end;
  end;
  if (Screen <> scDay) or (Ov <> ovNone) then Exit;
  if Agd.AskPw then begin OpenDayForm; Exit end;
  if Agd.NewErr <> '' then
  begin
    { what was typed is not lost }
    F := Agd.NewErr; Agd.NewErr := '';
    AskNewDay(Agd.NewText);
    PrErr := F;
  end
  else if Agd.FormNew then OpenDayForm
  else if Agd.OpenNote <> '' then
  begin
    F := Agd.OpenNote; Agd.OpenNote := '';
    GoHome;
    if not GoFile(F, True) then
    begin
      ShowDoc(F, True);
      if (Screen = scEdit) and (Doc <> nil) then Doc.Move_(0, Doc.Count, False);
    end;
    Settle;
  end;
end;

procedure TApp.AskNewDay(const Text: AnsiString);
begin
  { it has a form }
  if Agd.Part = dpAccounts then begin Agd.New(''); Exit end;
  case Agd.Part of
    dpPeople: Ask(prDayNew, 'New contact', 'Name', 'Go on', Text);
    dpNotes: Ask(prDayNew, 'New note', 'Title', 'Write', Text);
    dpTasks: Ask(prDayNew, 'New task', 'Such as: Pay the rent friday !!    with a date, ! for its priority, #List', 'Add', Text);
    dpMonth: Ask(prDayNew, 'New on ' + DateText(Agd.Date), 'Such as: Dentist 14:00-15:00 @Main street    without a time it is all day', 'Add', Text);
  else Ask(prDayNew, 'New appointment or task', 'Such as: Dentist tomorrow 14:00-15:00 @Main street    without a day it is a task', 'Add', Text);
  end;
  Inp.Anchor := Inp.Caret;
end;

{ ---- drawing ---- }

{ A list keeps its colour }
function TApp.DayColour(const List_: AnsiString): TColor;
var
  I: Integer;
  N: LongWord;
begin
  N := 7;
  for I := 1 to Length(List_) do N := (N * 31 + Ord(List_[I])) and $FFFFFF;
  case N mod 6 of
    0: Result := T.Folder;
    1: Result := T.Image;
    2: Result := T.Exe;
    3: Result := T.Archive;
    4: Result := T.Media;
  else Result := T.Code;
  end;
end;

procedure TApp.DayPanel(const R: TRect; Active: Boolean);
begin
  if Active then
  begin
    C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
    C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190));
  end
  else begin
    C.Round(R.X, R.Y, R.W, R.H, R_(10), T.PanelOff);
    C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  end;
end;

procedure TApp.DrawDayTabs(const R: TRect);
var
  X, W_: Integer;
  Pt_: TDayPart;
  Q: TRect;
  L: AnsiString;
  Short: Boolean;
begin
  X := R.X;
  Short := R.W < D(760);
  for Pt_ := Low(TDayPart) to High(TDayPart) do
  begin
    L := DayTitle(Pt_);
    if Short and (Pt_ <> Agd.Part) then L := '';
    W_ := D(34);
    if L <> '' then Inc(W_, Round(TW(faSemi, fs, L)) + D(12));
    Q := RectOf(X, R.Y, W_, R.H);
    if Pt_ = Agd.Part then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Raised); C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Faint) end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), WithAlpha(T.Text, 18));
    if Pt_ = Agd.Part then C.Icon(DyIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text)
    else C.Icon(DyIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Dim);
    if L <> '' then
      if Pt_ = Agd.Part then Txt(faSemi, fs, Q.X + D(33), Q.Y + D(20), L, T.Text) else Txt(faSans, fs, Q.X + D(33), Q.Y + D(20), L, T.Dim);
    { an account that needs the user }
    if (Pt_ = dpAccounts) and Agd.Trouble then C.Round(Q.X + D(22), Q.Y + D(5), D(7), D(7), 3.5 * S, T.Bad);
    Hit(Q, hkSide, Ord(Pt_), 0);
    Inc(X, W_ + D(4));
  end;
  { at the right: what is looked for, and the way to something new }
  L := 'New';
  W_ := Round(TW(faSemi, fs, L)) + D(44);
  Q := RectOf(R.X + R.W - W_, R.Y, W_, R.H);
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Raised);
  C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Faint);
  C.Icon(icPlus, Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text);
  Txt(faSemi, fs, Q.X + D(31), Q.Y + D(20), L, T.Text);
  Hit(Q, hkKey, Ord('N'), kmCtrl);
  W_ := Q.X - D(8) - X - D(8);
  if (Agd.Find = '') or (W_ < D(60)) then Exit;
  L := FitText(faSemi, fs * S, Agd.Find, Min(W_, D(260)) - D(40), fitEnd);
  W_ := Round(TW(faSemi, fs, L)) + D(40);
  Q := RectOf(Q.X - D(8) - W_, R.Y, W_, R.H);
  C.Round(Q.X, Q.Y, Q.W, Q.H, R.H / 2, WithAlpha(T.Mark, 40));
  C.Icon(icSearch, Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Mark);
  Txt(faSemi, fs, Q.X + D(30), Q.Y + D(20), L, T.Mark);
  Hit(Q, hkKey, kkF7, 0);
end;

function TApp.DayRowH(I: Integer): Integer;
begin
  case Agd.Rows[I].Kind of
    dkHead: Result := D(36);
    dkWords: Result := D(28);
  else Result := D(44);
  end;
end;

procedure TApp.DrawDayList(const R: TRect; Active: Boolean);
var
  I, X, Y, W_, YB, Base, Pt_: Integer;
  Q: TRect;
  Fg, Sub_, Col: TColor;
  L: AnsiString;
  All: Integer;
begin
  DayPanel(R, Active);
  Hit(R, hkMail, -1, 0);
  Y := R.Y + D(6);
  YB := R.Y + R.H - D(6);
  if Agd.Cur > High(Agd.Rows) then Agd.Cur := High(Agd.Rows);
  if Agd.Cur < 0 then Agd.Cur := 0;
  { the cursor is seen, and the words above it when it is the first of its group }
  if Agd.Top > High(Agd.Rows) then Agd.Top := Max(High(Agd.Rows), 0);
  I := Agd.Cur;
  if (I > 0) and (I <= High(Agd.Rows)) and (Agd.Rows[I - 1].Kind = dkHead) then Dec(I);
  if I < Agd.Top then Agd.Top := I;
  repeat
    All := 0;
    for I := Agd.Top to Min(Agd.Cur, High(Agd.Rows)) do Inc(All, DayRowH(I));
    if (All <= YB - Y) or (Agd.Top >= Agd.Cur) then Break;
    Inc(Agd.Top);
  until False;
  { nothing is left empty below while there is more above }
  repeat
    if Agd.Top <= 0 then Break;
    All := DayRowH(Agd.Top - 1);
    for I := Agd.Top to High(Agd.Rows) do Inc(All, DayRowH(I));
    if All > YB - Y then Break;
    Dec(Agd.Top);
  until False;
  DyRows := 0;
  C.Clip(RectOf(R.X, Y, R.W, YB - Y));
  for I := Agd.Top to High(Agd.Rows) do
  begin
    if Y >= YB then Break;
    with Agd.Rows[I] do
    begin
      Q := RectOf(R.X + D(8), Y, R.W - D(22), DayRowH(I) - D(2));
      Inc(Y, DayRowH(I));
      if Y <= YB then Inc(DyRows);
      if Kind = dkHead then
      begin
        X := Q.X + D(8);
        Col := T.Text;
        W_ := Round(Txt(faSemi, fs + 0.5, X, Q.Y + D(25), FitText(faSemi, (fs + 0.5) * S, Title, Q.W - D(16), fitEnd), Col));
        if (Sub <> '') and (Q.W - W_ > D(140)) then Txt(faSans, fsS + 0.5, X + W_ + D(10), Q.Y + D(25), Sub, T.Dim);
        Continue;
      end;
      if Kind = dkWords then begin Txt(faSans, fs, Q.X + D(8), Q.Y + D(18), Title, T.Dim); Continue end;
      Fg := T.Text; Sub_ := T.Dim; Col := DayColour(List);
      if I = Agd.Cur then
        if Active then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent; Col := T.OnAccent end
        else C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(6), S, T.Faint)
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
      Hit(Q, hkMail, I, 0);
      X := Q.X + D(8);
      Base := Q.Y + D(26);
      { in front: the time, a box to tick, or what it is }
      Pt_ := Q.X + Q.W - D(10);
      case Kind of
        dkEvent:
          begin
            Txt(faSans, fsS + 0.5, X, Base, FitText(faSans, (fsS + 0.5) * S, When_, D(88), fitEnd), Sub_, True);
            C.Round(X + D(94), Q.Y + D(7), D(4), Q.H - D(14), 2 * S, Col);
            Inc(X, D(108));
            { it is over }
            if (Agd.Part = dpToday) and (Stop < Now) and not AllDay and (I <> Agd.Cur) then Fg := T.Dim;
          end;
        dkTask:
          begin
            if Agd.Part in [dpToday, dpMonth] then Inc(X, D(66));
            if Done then C.Icon(icTicked, X, Q.Y + D(11), D(20), Sub_) else C.Icon(icBox, X, Q.Y + D(11), D(20), Col);
            Hit(RectOf(X - D(4), Q.Y, D(28), Q.H), hkMail, I, 1);
            if When_ <> '' then
            begin
              if Late and (I <> Agd.Cur) then Sub_ := T.Bad;
              Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, Base, When_, Sub_, True)) + D(10));
              Sub_ := T.Dim; if (I = Agd.Cur) and Active then Sub_ := T.OnAccent;
            end;
            if (Priority in [1..4]) and not Done then
            begin
              if (I = Agd.Cur) and Active then Col := T.OnAccent else Col := T.Mark;
              C.Icon(icStar, Pt_ - D(15), Q.Y + D(14), D(15), Col);
              Dec(Pt_, D(22));
            end;
            Inc(X, D(30));
            if Done then Fg := Sub_;
          end;
        dkBirthday: begin C.Icon(icGift, X + D(66), Q.Y + D(11), D(20), Col); Inc(X, D(96)) end;
        dkPerson:
          begin
            { the first letters of the name }
            C.Round(X, Q.Y + D(6), D(30), D(30), 15 * S, Mix(T.Panel, DayColour(List), 70));
            L := Initials(Title);
            Txt(faSemi, fsS + 0.5, X + (D(30) - TW(faSemi, fsS + 0.5, L)) / 2, Q.Y + D(25), L, T.Text);
            Inc(X, D(42));
          end;
        dkAccount:
          begin
            if Late then begin C.Icon(icWarn, X, Q.Y + D(11), D(20), T.Bad); if (I <> Agd.Cur) or not Active then Sub_ := T.Bad end
            else C.Icon(icCheck, X, Q.Y + D(11), D(20), Col);
            Inc(X, D(30));
            if (I = Agd.Cur) and Active then Fg := T.OnAccent;
            Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, Base, When_, Fg, True)) + D(10));
          end;
        dkNote:
          begin
            if Agd.Part = dpToday then Inc(X, D(66));
            C.Icon(icText, X, Q.Y + D(11), D(20), Sub_);
            Inc(X, D(30));
            Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, Base, When_, Sub_, True)) + D(10));
          end;
      end;
      if Again and (Kind <> dkBirthday) then begin C.Icon(icRepeat, Pt_ - D(15), Q.Y + D(14), D(15), Sub_); Dec(Pt_, D(22)) end;
      if Remind >= 0 then begin C.Icon(icBell, Pt_ - D(15), Q.Y + D(14), D(15), Sub_); Dec(Pt_, D(22)) end;
      L := Title;
      if L = '' then L := 'No title';
      W_ := Pt_ - X;
      if Sub = '' then Txt(faSans, fs, X, Base, FitText(faSans, fs * S, L, W_, fitEnd), Fg)
      else begin
        Txt(faSans, fs, X, Q.Y + D(18), FitText(faSans, fs * S, L, W_, fitEnd), Fg);
        Txt(faSans, fsS + 0.5, X, Q.Y + D(34), FitText(faSans, (fsS + 0.5) * S, Sub, W_, fitEnd), Sub_);
      end;
      if Done then C.Fill(X, Base - D(5), Min(W_, Round(TW(faSans, fs, L))), D(1), Sub_);
    end;
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), Agd.Top, Max(DyRows, 1), Length(Agd.Rows), Active);
  if (Agd.Rows = nil) and Agd.Loaded then
  begin
    if Agd.Find <> '' then L := 'Nothing here has ' + Agd.Find
    else case Agd.Part of
      dpTasks: L := 'No tasks. Ctrl+N makes one';
      dpPeople: L := 'No contacts. Ctrl+N makes one, and Enter on a .vcf file in the panels adds its people';
      dpNotes: L := 'No notes. Ctrl+N makes one';
      dpAccounts: L := 'No accounts. Your day is kept on this computer. Ctrl+N adds a server, such as iCloud, Nextcloud, Google or Microsoft, so that your phone shows the same';
    else L := '';
    end;
    Words_(R.X + D(24), R.Y + D(40), R.W - D(48), KeyWords(L), T.Dim);
  end;
end;

{ The month. Small: beside today, with a mark for days that have something }
procedure TApp.DrawDayGrid(const R: TRect; Active, Small: Boolean);
var
  I, K, X0, Y0, CW, CH, N, Room, Y: Integer;
  Q: TRect;
  Day_: TDateTime;
  L: TDayRows;
  Fg: TColor;
  St: AnsiString;
begin
  DayPanel(R, Active);
  St := MonthTitle(Agd.Date);
  if Small then Txt(faSemi, fs + 0.5, R.X + D(16), R.Y + D(26), St, T.Text) else Txt(faSemi, 17, R.X + D(18), R.Y + D(30), St, T.Text);
  Q := RectOf(R.X + R.W - D(40), R.Y + D(8), D(28), D(28));
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Raised);
  C.Icon(icChevron, Q.X + D(6), Q.Y + D(6), D(16), T.Dim);
  Hit(Q, hkRow, 2, 1);
  Dec(Q.X, D(30));
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Raised);
  C.Icon(icBefore, Q.X + D(6), Q.Y + D(6), D(16), T.Dim);
  Hit(Q, hkRow, 2, -1);
  X0 := R.X + D(10); Y0 := R.Y + D(62);
  CW := (R.W - D(20)) div 7;
  CH := (R.Y + R.H - D(8) - Y0) div 6;
  for I := 0 to 6 do
  begin
    St := DayShort(Agd.GridFrom + I);
    if Small then Txt(faSans, fsS, X0 + I * CW + (CW - TW(faSans, fsS, St)) / 2, Y0 - D(6), St, T.Faint)
    else Txt(faSans, fsS + 0.5, X0 + I * CW + D(8), Y0 - D(7), St, T.Dim);
  end;
  for I := 0 to 41 do
  begin
    Day_ := Agd.GridFrom + I;
    Q := RectOf(X0 + (I mod 7) * CW, Y0 + (I div 7) * CH, CW, CH);
    L := Agd.OnDate(Day_);
    St := FormatDateTime('d', Day_);
    Fg := T.Text;
    if FormatDateTime('mm', Day_) <> FormatDateTime('mm', Agd.Date) then Fg := T.Faint
    else if I mod 7 > 4 then Fg := T.Dim;
    Hit(Q, hkRow, 1, I);
    if Small then
    begin
      N := Min(CW, CH) - D(2);
      K := Q.X + (CW - N) div 2;
      if Trunc(Day_) = Trunc(Now) then begin C.Round(K, Q.Y, N, N, N / 2, T.Good); Fg := T.Panel end
      else if Hot(Q) then C.Round(K, Q.Y, N, N, N / 2, WithAlpha(T.Text, 20));
      Txt(faSans, fs - 0.5, Q.X + (CW - TW(faSans, fs - 0.5, St)) / 2, Q.Y + N div 2 + D(4.5), St, Fg, True);
      if (L <> nil) and (Trunc(Day_) <> Trunc(Now)) then C.Round(Q.X + CW div 2 - D(2), Q.Y + N - D(5), D(4), D(4), 2 * S, T.Good);
      Continue;
    end;
    { lines between the days }
    if I mod 7 > 0 then C.Fill(Q.X, Q.Y, D(1), Q.H, T.Line);
    C.Fill(Q.X, Q.Y, Q.W, D(1), T.Line);
    if Trunc(Day_) = Trunc(Agd.Date) then
    begin
      C.Round(Q.X + D(2), Q.Y + D(3), Q.W - D(3), Q.H - D(4), R_(6), Mix(T.Panel, T.Accent, 34));
      if Active then C.Frame(Q.X + D(2), Q.Y + D(3), Q.W - D(3), Q.H - D(4), R_(6), 2 * S, T.Accent)
      else C.Frame(Q.X + D(2), Q.Y + D(3), Q.W - D(3), Q.H - D(4), R_(6), S, T.Accent);
    end
    else if Hot(Q) then C.Round(Q.X + D(2), Q.Y + D(3), Q.W - D(3), Q.H - D(4), R_(6), WithAlpha(T.Text, 12));
    if Trunc(Day_) = Trunc(Now) then
    begin
      N := Round(TW(faSemi, fs, St)) + D(12);
      if N < D(21) then N := D(21);
      C.Round(Q.X + D(5), Q.Y + D(6), N, D(21), 10.5 * S, T.Good);
      Txt(faSemi, fs, Q.X + D(5) + (N - TW(faSemi, fs, St)) / 2, Q.Y + D(21), St, T.Panel);
    end
    else Txt(faSans, fs, Q.X + D(9), Q.Y + D(21), St, Fg, True);
    { as many as fit, and how many more there are }
    Room := (Q.H - D(30)) div D(17);
    if CW < D(56) then Room := 0;
    if (Room = 0) and (L <> nil) then begin for K := 0 to Min(High(L), 2) do C.Round(Q.X + CW - D(10) - K * D(7), Q.Y + D(12), D(5), D(5), 2.5 * S, DayColour(L[K].List)); Continue end;
    N := Length(L);
    if N > Room then N := Room - 1;
    Y := Q.Y + D(30);
    C.Clip(RectOf(Q.X, Q.Y, Q.W - D(3), Q.H));
    for K := 0 to N - 1 do
    begin
      if L[K].AllDay and (L[K].Kind = dkEvent) then
        C.Round(Q.X + D(6), Y, Q.W - D(11), D(15), R_(3), Mix(T.Panel, DayColour(L[K].List), 90))
      else C.Round(Q.X + D(7), Y + D(2), D(3), D(11), 1.5 * S, DayColour(L[K].List));
      St := L[K].Title;
      if not L[K].AllDay and (L[K].Kind = dkEvent) and (Trunc(L[K].Start) = Trunc(Day_)) and (CW > D(100)) then St := ClockText(L[K].Start) + ' ' + St;
      if L[K].Done then Txt(faSans, fsS, Q.X + D(14), Y + D(12), FitText(faSans, fsS * S, St, Q.W - D(22), fitEnd), T.Faint)
      else Txt(faSans, fsS, Q.X + D(14), Y + D(12), FitText(faSans, fsS * S, St, Q.W - D(22), fitEnd), T.Text);
      Inc(Y, D(17));
    end;
    if N < Length(L) then Txt(faSans, fsS, Q.X + D(14), Y + D(12), IntToStr(Length(L) - N) + ' more', T.Dim);
    C.NoClip;
  end;
end;

{ Everything about the row under the cursor }
procedure TApp.DrawDayCard(const R: TRect);
var
  I, K, X, Y, W_, Lab: Integer;
  St, L, V: AnsiString;
  Q: TRect;
begin
  DayPanel(R, False);
  I := Agd.Now_;
  if I < 0 then Exit;
  X := R.X + D(20); W_ := R.W - D(40);
  C.Clip(RectOf(R.X, R.Y + D(2), R.W, R.H - D(6)));
  Y := R.Y + D(34);
  with Agd.Rows[I] do
  begin
    St := Title;
    if St = '' then St := 'No title';
    if Kind = dkPerson then
    begin
      C.Round(X, R.Y + D(16), D(44), D(44), 22 * S, Mix(T.Panel, DayColour(List), 70));
      L := Initials(Title);
      Txt(faSemi, 16, X + (D(44) - TW(faSemi, 16, L)) / 2, R.Y + D(44), L, T.Text);
      Txt(faSemi, 17, X + D(58), R.Y + D(44), FitText(faSemi, 17 * S, St, W_ - D(58), fitEnd), T.Text);
      Y := R.Y + D(88);
    end
    else if Kind <> dkNote then
    begin
      Txt(faSemi, 17, X, Y, FitText(faSemi, 17 * S, St, W_, fitEnd), T.Text);
      Inc(Y, D(24));
      if Start > 0 then begin Y := Words_(X, Y, W_, WhenLong(Agd.Rows[I]), T.Dim); Inc(Y, D(6)) end;
      if Kind = dkBirthday then Words_(X, Y, W_, Sub, T.Text);
    end;
    if Kind = dkNote then
    begin
      { a note as it reads: titles, and lists }
      V := StringReplace(Agd.NoteText, '**', '', [rfReplaceAll]);
      while (V <> '') and (Y < R.Y + R.H) do
      begin
        K := Pos(#10, V);
        if K = 0 then K := Length(V) + 1;
        L := TrimRight(Copy(V, 1, K - 1));
        System.Delete(V, 1, K);
        if L = '' then begin Inc(Y, D(10)); Continue end;
        if L[1] = '#' then
        begin
          K := 0;
          while (L <> '') and (L[1] = '#') do begin System.Delete(L, 1, 1); Inc(K) end;
          if K = 1 then Txt(faSemi, 17, X, Y, FitText(faSemi, 17 * S, Trim(L), W_, fitEnd), T.Text)
          else Txt(faSemi, fs + 1, X, Y, FitText(faSemi, (fs + 1) * S, Trim(L), W_, fitEnd), T.Text);
          Inc(Y, D(25));
        end
        else if (Copy(TrimLeft(L), 1, 2) = '- ') or (Copy(TrimLeft(L), 1, 2) = '* ') then
        begin
          K := X + D(7) * (Length(L) - Length(TrimLeft(L)));
          L := Copy(TrimLeft(L), 3, MaxInt);
          if (Copy(L, 1, 3) = '[ ]') or (LowerCase(Copy(L, 1, 3)) = '[x]') then
          begin
            if L[2] = ' ' then C.Icon(icBox, K - D(1), Y - D(13), D(16), T.Dim) else C.Icon(icTicked, K - D(1), Y - D(13), D(16), T.Good);
            L := Trim(Copy(L, 4, MaxInt));
            Inc(K, D(6));
          end
          else C.Round(K + D(3), Y - D(6), D(4), D(4), 2 * S, T.Dim);
          Y := Words_(K + D(14), Y, W_ - (K - X) - D(14), L, T.Text);
        end
        else Y := Words_(X, Y, W_, L, T.Text);
      end;
      C.NoClip;
      Exit;
    end;
    if Agd.FactsOf <> Id + #9 + Which then begin C.NoClip; Exit end;
  end;
  Lab := Min(D(116), W_ div 3);
  for I := 0 to High(Agd.Facts) do
  begin
    V := Agd.Facts[I].Value;
    case Agd.Facts[I].Key of
      'title', 'name', 'kind', 'start', 'end', 'allday', 'zone', 'due', 'done': Continue;
      'priority': case StrToIntDef(V, 0) of 1..4: V := 'High'; 5: V := 'Medium'; 6..9: V := 'Low' else V := '' end;
      'repeat': if V <> '' then V := RepeatText(V);
      'reminder': if V <> '' then V := RemindText(StrToIntDef(V, 0));
      'birthday': if Copy(V, 1, 2) <> '--' then V := DayIn(V);
    end;
    if Trim(V) = '' then Continue;
    if Y > R.Y + R.H - D(8) then Break;
    Txt(faSans, fs, X, Y, FitText(faSans, fs * S, FactTitle(Agd.Facts[I]), Lab - D(8), fitEnd), T.Dim);
    if Agd.Facts[I].Key = 'mail' then
    begin
      Q := RectOf(X + Lab - D(4), Y - D(15), Min(W_ - Lab, Round(TW(faSans, fs, V)) + D(8)), D(21));
      if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(4), T.Raised);
      Txt(faSans, fs, X + Lab, Y, FitText(faSans, fs * S, V, W_ - Lab, fitEnd), T.Folder);
      Hit(Q, hkFile, I, 0);
      Inc(Y, D(21));
    end
    else while V <> '' do
    begin
      K := Pos(#10, V);
      if K = 0 then K := Length(V) + 1;
      L := TrimRight(Copy(V, 1, K - 1));
      System.Delete(V, 1, K);
      if L = '' then Inc(Y, D(10)) else Y := Words_(X + Lab, Y, W_ - Lab, L, T.Text);
    end;
    Inc(Y, D(4));
  end;
  C.NoClip;
end;

procedure TApp.DrawDay;
var
  Y, H_, G, HL: Integer;
  R, A, B, Q: TRect;
  How: TArrange;
  Info, Sp, En: AnsiString;

  { Q becomes the part of B at the right of its first W_ points, and B those }
  procedure Cut_(W_: Integer);
  begin
    Q := B;
    Inc(Q.X, W_ + G); Dec(Q.W, W_ + G);
    B.W := W_;
  end;

begin
  Info := DateText(Now);
  if (Ml <> nil) and (Ml.Boxes <> nil) and (Ml.Boxes[Ml.Box].Unread > 0) then Info := Plural(Ml.Boxes[Ml.Box].Unread, 'new message', 'new messages') + ', ' + Info;
  if Agd.Syncing then Info := 'Synchronising...   ' + Info;
  DrawDocHead(icCalendar, 'Your day', Info, T.Good);
  DrawDayTabs(RectOf(D(12), D(42), C.W - D(24), D(30)));
  Y := D(80); G := D(8);
  H_ := C.H - Y - D(52);
  if (Msg <> '') then Dec(H_, D(32));
  R := RectOf(D(12), Y, C.W - D(24), H_);
  if (R.W >= D(1500)) and (Agd.Part in [dpMonth, dpToday]) then
  begin
    { all three beside each other: the month with what is in it, the day, and the chosen one }
    B := R;
    if Agd.Part = dpToday then
    begin
      Cut_(EnsureRange(R.W * 3 div 10, D(440), D(760)));
      DrawDayList(B, True);
      B := Q;
      Cut_(B.W - G - EnsureRange(R.W div 4, D(380), D(640)));
      DrawDayGrid(B, False, False);
    end
    else begin
      Cut_(R.W - 2 * G - 2 * EnsureRange(R.W * 22 div 100, D(380), D(640)));
      DrawDayGrid(B, DySide = 0, False);
      B := Q;
      Cut_((B.W - G) div 2);
      DrawDayList(B, DySide = 1);
    end;
    DrawDayCard(Q);
  end
  else
    case Agd.Part of
      dpMonth:
        begin
          How := Share(R, 520, 280, 260, 180, 4000, 0.64, A, B);
          if How = arOne then
          begin
            { the month above its day, also where that is tight }
            A.H := R.H * 3 div 5; B.Y := R.Y + A.H + G; B.H := R.H - A.H - G;
            How := arStack;
          end;
          DrawDayGrid(A, DySide = 0, False);
          if How = arSide then
          begin
            HL := B.H div 2;
            DrawDayList(RectOf(B.X, B.Y, B.W, HL), DySide = 1);
            DrawDayCard(RectOf(B.X, B.Y + HL + G, B.W, B.H - HL - G));
          end
          else if B.W >= D(660) then begin Cut_((B.W - G) div 2); DrawDayList(B, DySide = 1); DrawDayCard(Q) end
          else DrawDayList(B, DySide = 1);
        end;
      dpToday:
        begin
          How := Share(R, 440, 300, 220, 244, 1100, 0.6, A, B);
          DrawDayList(A, True);
          if How = arSide then
          begin
            HL := D(236);
            if B.H - HL < D(180) then HL := 0 else DrawDayGrid(RectOf(B.X, B.Y, B.W, HL), False, True);
            if HL > 0 then Inc(HL, G);
            DrawDayCard(RectOf(B.X, B.Y + HL, B.W, B.H - HL));
          end
          else if How = arStack then
            if B.W >= D(600) then
            begin
              Cut_((B.W - G) div 2);
              DrawDayGrid(B, False, B.H < D(420));
              DrawDayCard(Q);
            end
            else DrawDayGrid(B, False, True);
        end;
    else
      How := Share(R, 380, 380, 240, 240, 760, 0.46, A, B);
      DrawDayList(A, True);
      if How <> arOne then DrawDayCard(B);
    end;
  if Msg <> '' then DrawShell(Y + H_ + D(5));
  Sp := 'Done'; En := 'Change';
  if (Agd.Now_ >= 0) and Agd.Rows[Agd.Cur].Done then Sp := 'Not done';
  if (Agd.Part = dpNotes) or (Agd.Now_ >= 0) and (Agd.Rows[Agd.Cur].Kind = dkNote) then En := 'Write';
  if (Agd.Part = dpMonth) and (DySide = 0) then
    if C.W < D(900) then BarCells(['Esc', 'Tab', 'Enter', 'Page Down', 'Home', 'Ctrl+N'], ['Close', 'Tasks', 'This day', 'Next', 'Today', 'New'])
    else BarCells(['Esc', 'Tab', 'Enter', 'Page Up', 'Page Down', 'Home', 'Ctrl+N', 'F9', 'F7'], ['Close', 'Tasks', 'This day', 'Back', 'Next', 'Today', 'New', 'Day note', 'Find'])
  else if Agd.Part = dpPeople then BarCells(['Esc', 'Tab', 'Enter', 'F2', 'Ctrl+N', 'F7', 'F8'], ['Close', 'Notes', 'Change', 'Write mail', 'New', 'Find', 'Delete'])
  else if Agd.Part = dpNotes then BarCells(['Esc', 'Tab', 'Enter', 'Ctrl+N', 'F9', 'F7', 'F8'], ['Close', 'Accounts', En, 'New', 'Day note', 'Find', 'Delete'])
  else if Agd.Part = dpAccounts then BarCells(['Esc', 'Tab', 'Enter', 'Ctrl+N', 'Ctrl+R', 'F8'], ['Close', 'Today', 'Settings', 'Add', 'Synchronise', 'Remove'])
  else if C.W < D(760) then BarCells(['Esc', 'Tab', 'Space', 'Enter', 'Ctrl+N', 'F8'], ['Close', 'Next', Sp, En, 'New', 'Delete'])
  else BarCells(['Esc', 'Tab', 'Space', 'Enter', 'Ctrl+N', 'F9', 'F7', 'F8', 'Ctrl+Z'], ['Close', 'Next page', Sp, En, 'New', 'Day note', 'Find', 'Delete', 'Undo']);
end;

{ ---- keys and mouse ---- }

procedure TApp.DayAskOne(What: TConfirm);
begin
  with Agd.Rows[Agd.Cur] do
    if What = cfDayEdit then Confirm(cfDayEdit, 'Change ' + Title + '?', ['It comes again. Only the one of ' + DateText(Start) + ', or all of them?'], ['Only this one', 'All of them', 'Cancel'], False)
    else Confirm(cfDayGone, 'Delete ' + Title + '?', ['It comes again. Only the one of ' + DateText(Start) + ', or all of them?'], ['Only this one', 'All of them', 'Cancel'], False);
end;

function TApp.DayKey(K: Word; M: Byte): Boolean;
var
  I: Integer;
  Grid: Boolean;

  procedure ToPart(N: Integer);
  begin
    DySide := 0;
    Agd.Go(TDayPart((Ord(Agd.Part) + N + Ord(High(TDayPart)) + 1) mod (Ord(High(TDayPart)) + 1)));
  end;

  procedure ToMonth(N: Integer);
  begin
    Agd.GoDate(IncMonth(Agd.Date, N));
  end;

begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  Grid := (Agd.Part = dpMonth) and (DySide = 0);
  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('N'): begin AskNewDay(''); Exit end;
      Ord('Z'): begin Agd.Undo; Exit end;
      Ord('R'): begin Agd.Reload; if Agd.SyncNow then Say('Synchronising...') else Say('Refreshed'); Exit end;
    end;
  { as in the mail }
  if (M = kmAlt) and (K = kkF1) then begin DySide := 0; Agd.Go(dpAccounts); Exit end;
  if M and not kmShift <> 0 then Exit(False);
  case K of kkEnter, kkSpace, kkF2, kkF4, kkF8, kkDel, kkIns: Agd.Settle end;
  if Grid then
    case K of
      kkLeft: begin Agd.GoDate(Agd.Date - 1); Exit end;
      kkRight: begin Agd.GoDate(Agd.Date + 1); Exit end;
      kkUp: begin Agd.GoDate(Agd.Date - 7); Exit end;
      kkDown: begin Agd.GoDate(Agd.Date + 7); Exit end;
      kkPgUp: begin ToMonth(-1); Exit end;
      kkPgDn: begin ToMonth(1); Exit end;
      kkHome: begin Agd.GoDate(Now); Exit end;
      kkEnter, kkSpace: begin if Agd.Now_ >= 0 then DySide := 1 else AskNewDay(''); Exit end;
      kkF4, kkF8, kkDel: if Agd.Now_ >= 0 then DySide := 1;
    end;
  case K of
    kkEsc, kkF10:
      if MsgBad then begin Msg := ''; MsgBad := False end
      else if Agd.Find <> '' then Agd.Look('')
      else if (Agd.Part = dpMonth) and (DySide = 1) then DySide := 0
      else CloseDay;
    kkTab: if M = kmShift then ToPart(-1) else ToPart(1);
    kkLeft, kkRight: if (Agd.Part = dpMonth) and (K = kkLeft) then DySide := 0 else Result := False;
    kkUp: Agd.Step(-1);
    kkDown: Agd.Step(1);
    kkPgUp: Agd.Step(1 - Max(DyRows, 2));
    kkPgDn: Agd.Step(Max(DyRows, 2) - 1);
    kkHome: begin Agd.GoRow(0); Agd.Top := 0 end;
    kkEnd: Agd.GoRow(High(Agd.Rows));
    kkBack: if Agd.Find <> '' then begin I := Length(Agd.Find); while (I > 1) and (Ord(Agd.Find[I]) and $C0 = $80) do Dec(I); Agd.Look(Copy(Agd.Find, 1, I - 1)) end;
    kkSpace, kkIns: Agd.Toggle;
    kkEnter, kkF4, kkF3:
      if Agd.Now_ >= 0 then
        if (Agd.Rows[Agd.Cur].Which <> '') and (Agd.Rows[Agd.Cur].Kind = dkEvent) then DayAskOne(cfDayEdit) else Agd.Edit(False);
    kkF2: if Agd.Part <> dpAccounts then DayWrite(-1);
    kkF7: begin Ask(prDayFind, 'Find in ' + LowerU(DayTitle(Agd.Part)), 'Words. Typing in the list does the same', 'Find', Agd.Find) end;
    kkF8, kkDel:
      if Agd.Now_ >= 0 then
        if Agd.Rows[Agd.Cur].Kind = dkBirthday then Say('This is the birthday of a contact', True)
        else if Agd.Rows[Agd.Cur].Kind = dkAccount then Confirm(cfDayOff, 'Remove ' + Agd.Rows[Agd.Cur].Title + ' from dn?',
          ['Everything stays on the server, and what was received stays here too.', 'Only the settings and the password go.'], ['Remove', 'Cancel'], False)
        else if (Agd.Rows[Agd.Cur].Which <> '') and (Agd.Rows[Agd.Cur].Kind = dkEvent) then DayAskOne(cfDayGone)
        else Agd.Remove(False);
    kkF9: if Agd.Part = dpMonth then Agd.DayNote(Agd.Date) else Agd.DayNote(Now);
  else Result := False;
  end;
end;

{ A letter to somebody: to the address I of what is shown, or the first }
procedure TApp.DayWrite(I: Integer);
var
  J: Integer;
begin
  if I < 0 then for J := High(Agd.Facts) downto 0 do if Agd.Facts[J].Key = 'mail' then I := J;
  if I < 0 then begin Say('There is no mail address', True); Exit end;
  MlSendTo := Agd.Facts[I].Value;
  if Agd.Now_ >= 0 then if Agd.Rows[Agd.Cur].Kind = dkPerson then MlSendTo := Agd.Rows[Agd.Cur].Title + ' <' + MlSendTo + '>';
  OpenMail;
end;

procedure TApp.DayPress(const H: THit; const E: TEvent);
begin
  case H.Kind of
    hkSide: begin DySide := 0; Agd.Go(TDayPart(H.A)) end;
    hkRow:
      case H.A of
        1:
          begin
            DySide := 0;
            if Agd.Part = dpToday then begin Agd.Go(dpMonth) end;
            Agd.GoDate(Agd.GridFrom + H.B);
            if E.Clicks = 2 then AskNewDay('');
          end;
        2: Agd.GoDate(IncMonth(Agd.Date, H.B));
      end;
    hkMail:
      begin
        if Agd.Part = dpMonth then DySide := 1;
        if H.A < 0 then Exit;
        Agd.Cur := H.A;
        if H.B = 1 then Agd.Toggle else if E.Clicks = 2 then DayKey(kkEnter, 0);
      end;
    hkFile: DayWrite(H.A);
  end;
end;

procedure TApp.DayWheel(N: Integer);
begin
  if (Agd.Part = dpMonth) and (DySide = 0) then Agd.GoDate(Agd.Date + 7 * (1 - 2 * Ord(N < 0))) else Agd.Step(N);
end;

{ What is typed looks for it }
procedure TApp.DayTyped(const Str: AnsiString);
begin
  if (Agd.Part = dpMonth) and (DySide = 0) then Exit;
  if (Str = ' ') and (Agd.Find = '') then Exit;
  Agd.Find := Agd.Find + Str;
  Agd.LookOn;
end;

{ ---- the form ---- }

procedure TApp.OpenDayForm;
var
  I: Integer;
begin
  Agd.FormNew := False;
  SetLength(DyIn, Length(Agd.Form.F));
  for I := 0 to High(DyIn) do begin InputSet(DyIn[I], Agd.Form.F[I].Value); DyIn[I].Anchor := DyIn[I].Caret end;
  DyAt := 0; DyFTop := 0; Btn := 0;
  Ov := ovDay;
  Dirty := True;
end;

procedure TApp.DrawDayForm;
var
  R, F: TRect;
  I, Y, N, RowH: Integer;
  St: AnsiString;
  Ic: TIcon;
  Act_: Boolean;
begin
  RowH := D(38);
  N := Length(Agd.Form.F);
  R := Sheet(D(600), D(128) + N * RowH, 0.4);
  { what does not fit is scrolled to }
  while (N > 3) and (D(128) + N * RowH > R.H) do Dec(N);
  if DyAt < DyFTop then DyFTop := DyAt;
  if (DyAt < Length(Agd.Form.F)) and (DyAt >= DyFTop + N) then DyFTop := DyAt - N + 1;
  case Agd.Form.Kind of dkPerson: Ic := icPerson; dkTask: Ic := icTicked; dkAccount: Ic := icRepeat else Ic := icCalendar end;
  C.Icon(Ic, R.X + D(22), R.Y + D(19), D(22), T.Text);
  Txt(faSemi, 16, R.X + D(54), R.Y + D(36), FitText(faSemi, 16 * S, Agd.Form.Title, R.W - D(80), fitEnd), T.Text);
  Y := R.Y + D(56);
  for I := DyFTop to DyFTop + N - 1 do
    with Agd.Form.F[I] do
    begin
      F := RectOf(R.X + D(142), Y, R.W - D(164), D(32));
      Act_ := I = DyAt;
      Txt(faSans, fs, R.X + D(22), Y + D(21), FitText(faSans, fs * S, Title, D(112), fitEnd), T.Dim);
      if Names = nil then FieldIn(F, DyIn[I], Ghost, faSans, Act_, Key = 'password')
      else begin
        C.Round(F.X, F.Y, F.W, F.H, R_(7), T.PanelOff);
        if Act_ then C.Frame(F.X, F.Y, F.W, F.H, R_(7), 2 * S, T.Accent) else C.Frame(F.X, F.Y, F.W, F.H, R_(7), S, T.Line);
        Txt(faSans, fs, F.X + D(11), F.Y + D(21), FitText(faSans, fs * S, Names[Pick], F.W - D(64), fitEnd), T.Text);
        C.Icon(icBefore, F.X + F.W - D(46), F.Y + D(9), D(14), T.Dim);
        C.Icon(icChevron, F.X + F.W - D(24), F.Y + D(9), D(14), T.Dim);
      end;
      Hit(F, hkField, I, Ord(Names <> nil));
      Inc(Y, RowH);
    end;
  Inc(Y, D(16));
  if Agd.FormErr <> '' then
  begin
    C.Icon(icWarn, R.X + D(20), Y - D(12), D(16), T.Bad);
    Txt(faSans, fs, R.X + D(44), Y, FitText(faSans, fs * S, Agd.FormErr, R.W - D(66), fitEnd), T.Bad);
  end
  else if Agd.FormNote <> '' then Txt(faSans, fs, R.X + D(22), Y, FitText(faSans, fs * S, Agd.FormNote, R.W - D(44), fitEnd), T.Dim);
  I := Btn;
  if DyAt <= High(Agd.Form.F) then I := 0;
  St := 'Save'; if Agd.Form.Kind = dkAccount then St := 'Connect';
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(46), R.W - D(40), D(32)), Lst([St, 'Cancel']), I, False);
end;

procedure TApp.DayPick(I, N: Integer);
var
  K: Integer;
begin
  if Agd.FormWait then Exit;
  for K := 0 to High(DyIn) do if Agd.Form.F[K].Names = nil then Agd.Form.F[K].Value := DyIn[K].Text;
  if not Agd.Pick_(I, N) then Exit;
  SetLength(DyIn, Length(Agd.Form.F));
  for K := 0 to High(DyIn) do InputSet(DyIn[K], Agd.Form.F[K].Value);
end;

function TApp.DayFormKey(K: Word; M: Byte): Boolean;
var
  I, Last: Integer;

  procedure Go(N: Integer);
  begin
    Last := High(DyIn) + 2;
    DyAt := (N + Last + 1) mod (Last + 1);
    Btn := 0;
    if DyAt > High(DyIn) then Btn := DyAt - High(DyIn) - 1
    else begin DyIn[DyAt].Caret := Length(DyIn[DyAt].Text); DyIn[DyAt].Anchor := DyIn[DyAt].Caret end;
  end;

begin
  Result := True;
  { a server is being asked }
  if Agd.FormWait and (K <> kkEsc) then Exit;
  if (K = kkF2) or (K = Ord('S')) and (M = kmCtrl) then begin K := kkEnter; DyAt := 0; Btn := 0 end;
  case K of
    kkEsc: begin Ov := ovNone; Agd.LeaveForm end;
    kkTab: if M = kmShift then Go(DyAt - 1) else Go(DyAt + 1);
    kkUp: Go(DyAt - 1);
    kkDown: Go(DyAt + 1);
    kkEnter:
      begin
        if (DyAt <= High(DyIn)) and not MouseUsed then Btn := 0;
        if Btn = 1 then begin DayFormKey(kkEsc, 0); Exit end;
        for I := 0 to High(DyIn) do if Agd.Form.F[I].Names = nil then Agd.Form.F[I].Value := DyIn[I].Text;
        Agd.Save;
      end;
  else
    if DyAt > High(DyIn) then
    begin
      if K = kkLeft then Go(DyAt - 1) else if K = kkRight then Go(DyAt + 1);
      Exit;
    end;
    if Agd.Form.F[DyAt].Names <> nil then
    begin
      if K = kkLeft then DayPick(DyAt, -1) else if (K = kkRight) or (K = kkSpace) then DayPick(DyAt, 1);
      Exit;
    end;
    Agd.FormErr := '';
    { a password is not for the clipboard }
    if (Agd.Form.F[DyAt].Key = 'password') and (M and kmCtrl <> 0) and ((K = Ord('C')) or (K = Ord('X'))) then Exit;
    Result := InputKey(DyIn[DyAt], K, M, @ClipGet, @ClipPut);
  end;
end;

{ ---- reminders ---- }

{ In the corner of the window, over whatever is open. It takes no key but Esc }
procedure TApp.DrawRing;
var
  R: TRect;
  L: AnsiString;
begin
  if (Agd = nil) or (Agd.Rings = nil) then begin DyRing.W := 0; Exit end;
  R.W := Min(D(380), C.W - D(24)); R.H := D(66);
  R.X := C.W - R.W - D(16); R.Y := D(16);
  DyRing := R;
  C.Round(R.X - D(3), R.Y - D(1), R.W + D(6), R.H + D(7), R_(13), WithAlpha($FF000000, 60));
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Raised);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, T.Good);
  C.Icon(icBell, R.X + D(14), R.Y + D(20), D(26), T.Good);
  L := RingText(Agd.Rings[High(Agd.Rings)]);
  Txt(faSemi, fs + 0.5, R.X + D(52), R.Y + D(28), FitText(faSemi, (fs + 0.5) * S, L, R.W - D(92), fitEnd), T.Text);
  L := CmdKey(cmDay) + ' shows it, Esc puts it away';
  if Length(Agd.Rings) > 1 then L := IntToStr(Length(Agd.Rings) - 1) + ' more. ' + L;
  Txt(faSans, fsS + 0.5, R.X + D(52), R.Y + D(48), FitText(faSans, (fsS + 0.5) * S, L, R.W - D(64), fitEnd), T.Dim);
  C.Icon(icClose, R.X + R.W - D(30), R.Y + D(12), D(16), T.Dim);
end;

{ True: the click was for it }
function TApp.RingPress(X, Y: Integer): Boolean;
begin
  Result := (DyRing.W > 0) and InRect(DyRing, X, Y);
  if not Result then Exit;
  if (X > DyRing.X + DyRing.W - D(38)) and (Y < DyRing.Y + D(36)) then Agd.Rings := nil else OpenDay;
  Dirty := True;
end;
