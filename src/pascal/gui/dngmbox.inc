{ Mail. Two panels like everywhere: the list on the left, a message on the right.
  Mailboxes and accounts are chosen where drives and places are. The work is
  done by TMail; this shows it. Included by dngapp.pas. }

const
  MlRowH = 46;
  WriteCols = 72;                          { lines of a letter are broken here }
  AfNames: array[0..5] of AnsiString = ('Your name', 'Address', 'Password', 'Incoming', 'Outgoing', 'User name');
  DrNames: array[0..3] of AnsiString = ('To', 'Cc', 'Bcc', 'Subject');
  DrText = 4;                              { the places in a letter after its fields }
  DrFiles = 5;

{ ---- opening ---- }

procedure TApp.OpenMail;
begin
  if ToolPath(tlMail) = '' then begin Say(ToolMissing(tlMail), True); Exit end;
  if not GoKind([scMail, scWrite]) then
  begin
    GoHome;
    MlBack := Screen;
    Screen := scMail;
  end;
  Msg := ''; MsgBad := False;
  if Ml = nil then
  begin
    Ml := TMail.Create;
    Ml.Load;
    MlStart := True;
  end
  else if Ml.Acc >= 0 then Ml.Refresh
  else MlStart := True;
  MlAuto := NowMs;
end;

procedure TApp.MailOpen(I: Integer);
begin
  Ml.Open(I);
  MlCur := 0; MlTop := 0; MlId := ''; MlErr := ''; MlSide := 0;
  if Ml.Acc >= 0 then MlWant := Ml.Accounts[I].Id;
end;

procedure TApp.CloseMail;
begin
  { the session stays open: coming back is instant }
  if Ml <> nil then Ml.Stop;
  Screen := scPanels;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
  Refresh;
end;

{ What came from the server since the last time }
procedure TApp.MailTick;
var
  I: Integer;
begin
  if Ml.Tick then
  begin
    Dirty := True;
    if Ml.Error <> '' then
    begin
      if Ml.Boxes = nil then MlErr := Ml.Error else Say(Ml.Error, True);
      Ml.Error := '';
    end;
    if Ml.Note <> '' then begin Say(Ml.Note); Ml.Note := '' end;
    { the cursor stays on its message, wherever that is now }
    I := Ml.Row(MlId);
    if I >= 0 then MlCur := I
    else if (Ml.Rows <> nil) and (MlCur > High(Ml.Rows)) then MailTo(High(Ml.Rows));
    if Ml.Opened then
    begin
      Ml.Opened := False;
      if (Screen = scMail) and (DrSoon = '') then MlSide := 1;
      MlPTop := 0; MlSel := -1; MlMatch := -1;
    end;
    if DrBusy and Ml.SentOk then begin DrBusy := False; CloseWrite end
    else if DrBusy and (Ml.SendBad <> '') then begin DrBusy := False; DrErr := Ml.SendBad end;
    Ml.SentOk := False; Ml.SendBad := '';
  end;
  { a message that was fetched to be answered }
  if (DrSoon <> '') and Ml.HasMsg and (Ml.Msg.Id = DrSoon) and (Screen = scMail) and (Ov = ovNone) then
  begin
    if Ml.PageCols = 0 then Ml.Layout(80);
    if (Trim(Ml.Msg.Text) <> '') or (Ml.Page.Lines <> nil) or not Ml.Busy then OpenWrite(DrWant);
  end;
  if (MlSend <> nil) and (Ml.Boxes <> nil) and (Screen = scMail) and (Ov = ovNone) then
  begin
    OpenWrite(dkNew);
    if Screen = scWrite then begin Dr.Files := MlSend; DrTouched := True; Doc.Touch end;
    MlSend := nil;
  end;
  if (MlSendTo <> '') and (Ml.Boxes <> nil) and (Screen = scMail) and (Ov = ovNone) then
  begin
    OpenWrite(dkNew);
    if Screen = scWrite then begin InputSet(DrIn[0], MlSendTo); DrIn[0].Anchor := DrIn[0].Caret; DrAt := 3 end;
    MlSendTo := '';
  end;
  if (DrLost.Name <> '') and (Ml.Boxes <> nil) and (Screen = scMail) and (Ov = ovNone) then OpenLost;
  if MlStart and Ml.Known and (Screen = scMail) and (Ov = ovNone) then
  begin
    MlStart := False;
    if Ml.Accounts = nil then OpenAccount(-1)
    else begin
      I := High(Ml.Accounts);
      while (I > 0) and (Ml.Accounts[I].Id <> MlWant) do Dec(I);
      MailOpen(I);
    end;
    Dirty := True;
  end;
  if Ml.AskPassword and (Ov = ovNone) and (Screen in [scMail, scWrite]) then
  begin
    if DrBusy then DrErr := '';
    if Ml.Rejected then
      Ask(prMailPw, 'The server did not accept this password', 'Password for ' + Ml.Accounts[Ml.Acc].Id, 'Sign in', '')
    else Ask(prMailPw, 'Sign in', 'Password for ' + Ml.Accounts[Ml.Acc].Id, 'Sign in', '');
  end;
  { new mail shows up by itself while somebody is looking }
  if (Screen = scMail) and (NowMs - MlAuto > 60000) then
  begin
    MlAuto := NowMs;
    if (Ml.Boxes <> nil) and (Length(Ml.Rows) <= 100) and not Ml.Busy then Ml.Refresh;
  end;
end;

{ ---- the list ---- }

function TApp.MailChosen: TStrings_;
var
  I: Integer;
begin
  Result := nil;
  { in a message it is about that message }
  if (MlSide = 1) and Ml.HasMsg then Exit(Lst([Ml.Msg.Id]));
  for I := 0 to High(Ml.Rows) do if Ml.Rows[I].Marked then Push(Result, Ml.Rows[I].Id);
  if (Result = nil) and (MlCur >= 0) and (MlCur <= High(Ml.Rows)) then Result := Lst([Ml.Rows[MlCur].Id]);
end;

procedure TApp.MailTo(I: Integer);
begin
  if I > High(Ml.Rows) then I := High(Ml.Rows);
  if I < 0 then I := 0;
  MlCur := I;
  MlId := '';
  if MlCur <= High(Ml.Rows) then MlId := Ml.Rows[MlCur].Id;
  { the next part is fetched before it is needed }
  if MlCur > High(Ml.Rows) - 30 then Ml.More;
end;

function TApp.MailBoxIcon(R: TBoxRole): TIcon;
const
  Ic: array[TBoxRole] of TIcon = (icFolder, icMail, icPencil, icReply, icArchive, icWarn, icTrash);
begin
  Result := Ic[R];
end;

procedure TApp.DrawMailList(const R: TRect; Active: Boolean);
var
  I, X, Y, W_, Base, RowsY, FootY, N: Integer;
  Fg, Sub, Col: TColor;
  Q: TRect;
  St: AnsiString;
  Out_: Boolean;
begin
  if Active then Col := T.Panel else Col := T.PanelOff;
  C.Round(R.X, R.Y, R.W, R.H, R_(10), Col);
  if Active then C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190))
  else C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Hit(R, hkSide, 0, 0);
  Base := R.Y + D(26);
  { the mailbox, where a panel has its drive }
  X := R.X + D(10);
  if Ml.Boxes <> nil then
  begin
    St := Ml.BoxTitle(Ml.Box);
    W_ := Round(TW(faSemi, fs, St)) + D(50);
    if W_ > R.W - D(60) then W_ := R.W - D(60);
    Q := RectOf(X, R.Y + D(8), W_, D(26));
    C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), Mix(Col, T.Raised, 200));
    if Hot(Q) then C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(6), S, T.Dim);
    C.Icon(MailBoxIcon(Ml.Boxes[Ml.Box].Role), Q.X + D(8), Q.Y + D(5), D(16), T.Dim);
    Txt(faSemi, fs, Q.X + D(29), Base - D(0.5), FitText(faSemi, fs * S, St, W_ - D(48), fitMiddle), T.Text);
    C.Icon(icDown, Q.X + Q.W - D(17), Q.Y + D(7), D(12), T.Dim);
    Hit(Q, hkKey, kkF1, kmAlt);
    X := Q.X + Q.W + D(12);
  end;
  W_ := R.X + R.W - D(14) - X;
  if Ml.Query <> '' then
  begin
    St := FitText(faSemi, fsS * S, Ml.Query, W_ * 0.6, fitEnd);
    N := Round(TW(faSemi, fsS, St)) + D(16);
    C.Round(R.X + R.W - D(12) - N, R.Y + D(11), N, D(20), R_(10), WithAlpha(T.Mark, 40));
    Txt(faSemi, fsS, R.X + R.W - D(4) - N, Base - D(1.5), St, T.Mark);
    Dec(W_, N + D(10));
  end;
  if (Ml.Acc >= 0) and (W_ > D(60)) then
    Txt(faSans, fs, X, Base - D(0.5), FitText(faSans, fs * S, Ml.Accounts[Ml.Acc].Email, W_, fitMiddle), T.Dim);
  C.Fill(R.X + D(12), R.Y + D(41), R.W - D(24), D(1), T.Line);

  RowsY := R.Y + D(46);
  FootY := R.Y + R.H - D(34);
  MlRows := (FootY - RowsY - D(2)) div D(MlRowH);
  if MlRows < 1 then MlRows := 1;
  if MlCur < MlTop then MlTop := MlCur;
  if MlCur >= MlTop + MlRows then MlTop := MlCur - MlRows + 1;
  if MlTop > Length(Ml.Rows) - MlRows then MlTop := Length(Ml.Rows) - MlRows;
  if MlTop < 0 then MlTop := 0;
  Out_ := (Ml.Boxes <> nil) and (Ml.Boxes[Ml.Box].Role in [brSent, brDrafts]);
  C.Clip(RectOf(R.X, RowsY, R.W, FootY - RowsY));
  for N := 0 to MlRows - 1 do
  begin
    I := MlTop + N;
    if I > High(Ml.Rows) then Break;
    with Ml.Rows[I] do
    begin
      Q := RectOf(R.X + D(8), RowsY + N * D(MlRowH), R.W - D(22), D(MlRowH) - D(2));
      Fg := T.Text; Sub := T.Dim;
      if Marked then begin Fg := T.Mark; Sub := T.Mark end;
      Col := T.Folder;
      if I = MlCur then
        if Active then
        begin
          C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent);
          Fg := T.OnAccent; Sub := T.OnAccent; Col := T.OnAccent;
        end
        else C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(6), S, T.Faint)
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
      Hit(Q, hkMail, I, 0);
      Y := Q.Y + D(18);
      if Marked then C.Icon(icCheck, Q.X + D(6), Q.Y + D(5), D(17), Fg)
      else if not Seen then C.Round(Q.X + D(11), Q.Y + D(9.5), D(8), D(8), 4 * S, Col);
      X := Q.X + Q.W - D(10);
      Dec(X, Round(TxtR(faSans, fsS + 0.5, X, Y, MailWhen(Time), Sub, True)) + D(8));
      if Files then begin C.Icon(icClip, X - D(15), Q.Y + D(6), D(15), Sub); Dec(X, D(20)) end;
      if Flagged then
      begin
        if I = MlCur then C.Icon(icStar, X - D(15), Q.Y + D(6), D(15), Sub) else C.Icon(icStar, X - D(15), Q.Y + D(6), D(15), T.Mark);
        Dec(X, D(20));
      end;
      if Answered then begin C.Icon(icReply, X - D(15), Q.Y + D(6), D(15), Sub); Dec(X, D(20)) end;
      St := From;
      if Out_ then St := To_;
      if St = '' then St := 'Nobody';
      W_ := X - Q.X - D(36);
      if Seen then Txt(faSans, fs, Q.X + D(28), Y, FitText(faSans, fs * S, St, W_, fitEnd), Fg)
      else Txt(faSemi, fs, Q.X + D(28), Y, FitText(faSemi, fs * S, St, W_, fitEnd), Fg);
      St := Subject;
      if St = '' then St := 'No subject';
      if Seen and (I <> MlCur) then Fg := Sub;
      Txt(faSans, fs - 0.5, Q.X + D(28), Y + D(18.5), FitText(faSans, (fs - 0.5) * S, St, Q.W - D(40), fitEnd), Fg);
    end;
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(10), RowsY, MlRows * D(MlRowH), MlTop, MlRows, Length(Ml.Rows), Active);
  if Ml.Rows = nil then
  begin
    St := '';
    if MlErr <> '' then
    begin
      C.Icon(icWarn, R.X + D(24), RowsY + D(22), D(20), T.Bad);
      Y := Words_(R.X + D(54), RowsY + D(38), R.W - D(80), MlErr, T.Text);
      Words_(R.X + D(54), Y + D(8), R.W - D(80), 'Ctrl+R tries again. Alt+F1 leads to the settings of the account.', T.Dim);
    end
    else if Ml.AskPassword then St := 'Waiting for the password'
    else if Ml.Busy then
      if Ml.Boxes = nil then St := 'Connecting' else St := 'Loading'
    else if Ml.Query <> '' then St := 'No message matches ' + Ml.Query
    else if Ml.Boxes <> nil then St := 'There are no messages here';
    St := FitText(faSans, fs * S, St, R.W - D(40), fitEnd);
    if St <> '' then Txt(faSans, fs, R.X + (R.W - TW(faSans, fs, St)) / 2, RowsY + D(70), St, T.Dim);
  end;

  C.Fill(R.X + D(12), FootY, R.W - D(24), D(1), T.Line);
  if Ml.Boxes = nil then Exit;
  N := 0;
  for I := 0 to High(Ml.Rows) do if Ml.Rows[I].Marked then Inc(N);
  Col := T.Dim;
  if N > 0 then begin St := Plural(N, 'message', 'messages') + ' marked'; Col := T.Mark end
  else begin
    N := Ml.Total;
    if N < 0 then N := Length(Ml.Rows);
    St := Plural(N, 'message', 'messages');
    if (Ml.Query <> '') then St := Plural(N, 'match', 'matches')
    else if Ml.Boxes[Ml.Box].Unread > 0 then St := St + ', ' + Grouped(Ml.Boxes[Ml.Box].Unread) + ' unread';
  end;
  Txt(faSans, fsS + 0.5, R.X + D(16), FootY + D(22), St, Col, True);
  if Ml.Busy then TxtR(faSans, fsS + 0.5, R.X + R.W - D(16), FootY + D(22), 'Updating', T.Dim);
end;

{ Text over several lines. Returns the baseline of the line after it. }
function TApp.Words_(X, Y, W_: Integer; const Str: AnsiString; Col: TColor): Integer;
var
  L: AnsiString;
  K: Integer;
begin
  L := Str;
  while L <> '' do
  begin
    K := Length(L);
    while (K > 1) and (TW(faSans, fs, Copy(L, 1, K)) > W_) do
    begin
      Dec(K);
      while (K > 1) and (L[K] <> ' ') do Dec(K);
    end;
    { one long word }
    if K <= 1 then begin Txt(faSans, fs, X, Y, FitText(faSans, fs * S, L, W_, fitEnd), Col); Inc(Y, D(21)); Break end;
    Txt(faSans, fs, X, Y, Trim(Copy(L, 1, K)), Col);
    L := Trim(Copy(L, K + 1, MaxInt));
    Inc(Y, D(21));
  end;
  Result := Y;
end;

{ ---- a message ---- }

procedure TApp.DrawMailPage(const R: TRect; Active: Boolean);
var
  I, X, Y, W_, Cell, Cols, X0: Integer;
  Col: TColor;
  B: TRect;
  St: AnsiString;

  procedure Who(const Lab, V: AnsiString);
  begin
    if V = '' then Exit;
    Txt(faSans, fs, R.X + D(20), Y, Lab, T.Dim);
    Txt(faSans, fs, R.X + D(66), Y, FitText(faSans, fs * S, V, R.W - D(90), fitEnd), T.Text);
    Inc(Y, D(21));
  end;

begin
  if Active then Col := T.Panel else Col := T.PanelOff;
  C.Round(R.X, R.Y, R.W, R.H, R_(10), Col);
  if Active then C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190))
  else C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Hit(R, hkSide, 1, 0);
  MlPage := 1;
  if not Ml.HasMsg then
  begin
    if Ml.Working(mjRead) then St := 'Loading the message'
    else if Ml.Rows <> nil then St := 'Enter opens a message here'
    else Exit;
    C.Icon(icMail, R.X + (R.W - D(40)) div 2, R.Y + R.H div 2 - D(52), D(40), T.Faint);
    Txt(faSans, fs, R.X + (R.W - TW(faSans, fs, St)) / 2, R.Y + R.H div 2 + D(12), St, T.Dim);
    Exit;
  end;
  St := Ml.Msg.Subject;
  if St = '' then St := 'No subject';
  W_ := Round(TxtR(faSans, fsS + 0.5, R.X + R.W - D(18), R.Y + D(30), MailWhen(Ml.Msg.Time), T.Dim, True));
  Txt(faSemi, 16, R.X + D(20), R.Y + D(31), FitText(faSemi, 16 * S, St, R.W - W_ - D(52), fitEnd), T.Text);
  Y := R.Y + D(56);
  Who('From', Ml.Msg.From);
  Who('To', Ml.Msg.To_);
  Who('Cc', Ml.Msg.Cc);
  if Ml.Msg.Files <> nil then
  begin
    X := R.X + D(20);
    for I := 0 to High(Ml.Msg.Files) do
    begin
      St := FitText(faSans, (fsS + 0.5) * S, Ml.Msg.Files[I].Name, D(190), fitMiddle);
      Cols := Round(TW(faSans, fsS + 0.5, St + '  ' + HumanSize(Ml.Msg.Files[I].Size))) + D(38);
      if (X + Cols > R.X + R.W - D(16)) and (X > R.X + D(20)) then
      begin
        { more than fit in two rows are only counted }
        if Y > R.Y + D(180) then
        begin
          Txt(faSans, fsS + 0.5, X, Y + D(6), 'and ' + IntToStr(Length(Ml.Msg.Files) - I) + ' more', T.Dim);
          Break;
        end;
        X := R.X + D(20);
        Inc(Y, D(30));
      end;
      B := RectOf(X, Y - D(11), Cols, D(25));
      C.Round(B.X, B.Y, B.W, B.H, R_(6), Mix(Col, T.Raised, 200));
      if Hot(B) then C.Frame(B.X, B.Y, B.W, B.H, R_(6), S, T.Dim);
      C.Icon(icClip, B.X + D(7), B.Y + D(5), D(15), T.Dim);
      W_ := Round(Txt(faSans, fsS + 0.5, B.X + D(27), Y + D(5.5), St, T.Text));
      Txt(faSans, fsS + 0.5, B.X + D(27) + W_ + D(7), Y + D(5.5), HumanSize(Ml.Msg.Files[I].Size), T.Dim, True);
      Hit(B, hkFile, I, 0);
      Inc(X, Cols + D(8));
    end;
    Inc(Y, D(31));
  end;
  C.Fill(R.X + D(12), Y - D(9), R.W - D(24), D(1), T.Line);

  Cell := MonoCell(fs * S);
  Cols := (R.W - D(46)) div Cell;
  if Cols > WebCols then Cols := WebCols;
  if Cols < 20 then Cols := 20;
  { laid out again when the window has another width }
  Ml.Layout(Cols);
  B := RectOf(R.X, Y - D(6), R.W, R.Y + R.H - Y + D(2));
  MlPage := (B.H - D(14)) div D(21);
  if MlPage < 1 then MlPage := 1;
  if MlPTop > Length(Ml.Page.Lines) - MlPage then MlPTop := Length(Ml.Page.Lines) - MlPage;
  if MlPTop < 0 then MlPTop := 0;
  X0 := R.X + D(20);
  if (Length(Ml.Page.Lines) > 1) or (Ml.Page.Lines <> nil) and (Ml.Page.Lines[0].Text <> '') then PageText(B, Ml.Page, MlPTop, MlPage, X0, MlSel, MlMatch, True)
  else if not Ml.Busy then Txt(faSans, fs, R.X + D(20), Y + D(24), 'This message has no text.', T.Dim);
  DrawTrack(R.X + R.W - D(10), B.Y + D(8), B.H - D(16), MlPTop, MlPage, Length(Ml.Page.Lines), Active);
end;

procedure TApp.DrawMailScreen;
var
  Y, H_, W_, G: Integer;
  Info: AnsiString;
  One: Boolean;
begin
  Info := '';
  DrawDocHead(icMail, 'Mail', Info, T.Folder);
  Y := D(44);
  H_ := C.H - Y - D(82);
  G := D(8);
  { a narrow window shows one side at a time }
  One := C.W < D(940);
  if One then
  begin
    if MlSide = 0 then DrawMailList(RectOf(D(12), Y, C.W - D(24), H_), True)
    else DrawMailPage(RectOf(D(12), Y, C.W - D(24), H_), True);
  end
  else begin
    W_ := Round((C.W - D(24) - G) * 0.4);
    DrawMailList(RectOf(D(12), Y, W_, H_), MlSide = 0);
    DrawMailPage(RectOf(D(12) + W_ + G, Y, C.W - D(24) - G - W_, H_), MlSide = 1);
  end;
  if Msg <> '' then DrawShell(Y + H_ + D(5))
  else begin
    { where a link really leads }
    if (MlSide = 1) and (MlSel >= 0) and (MlSel <= High(Ml.Page.Links)) then Info := Ml.Page.Links[MlSel].Url
    else if MlSide = 1 then Info := 'Tab goes through the links. Shift+F4 replies to all, F5 saves files to ' + P[Act].Path
    else Info := 'Space marks, Ctrl+D adds a star, Ctrl+U marks as unread. Alt+F1 shows mailboxes and accounts.';
    Txt(faSans, fsS + 0.5, D(20), Y + H_ + D(25), FitText(faSans, (fsS + 0.5) * S, Info, C.W - D(40), fitMiddle), T.Dim);
  end;
  if One then
    BarCells(['Esc', 'Ctrl+N', 'F2', 'F4', 'F5', 'F6', 'F7', 'F8'],
             ['Back', 'New', 'Fwd', 'Reply', 'Files', 'Move', 'Find', 'Delete'])
  else if MlSide = 0 then
    BarCells(['Esc', 'Enter', 'Ctrl+N', 'F2', 'F4', 'F5', 'F6', 'F7', 'F8'],
             ['Close', 'Open', 'New', 'Forward', 'Reply', 'Save files', 'Move', 'Find', 'Delete'])
  else
    BarCells(['Esc', 'Enter', 'Ctrl+N', 'F2', 'F4', 'F5', 'F6', 'F7', 'F8'],
             ['Back', 'Link', 'New', 'Forward', 'Reply', 'Save files', 'Move', 'Find', 'Delete']);
end;

procedure TApp.MailScroll(N: Integer);
var
  Most: Integer;
begin
  Most := Length(Ml.Page.Lines) - MlPage;
  if Most < 0 then Most := 0;
  if N > Most - MlPTop then MlPTop := Most else MlPTop := MlPTop + N;
  if MlPTop < 0 then MlPTop := 0;
  Dirty := True;
end;

procedure TApp.MailLink(Dir: Integer);
var
  I, N: Integer;
begin
  N := Length(Ml.Page.Links);
  if N = 0 then begin Say('There are no links in this message'); Exit end;
  I := MlSel;
  if (I < 0) or (Ml.Page.Links[I].Line < MlPTop) or (Ml.Page.Links[I].Line >= MlPTop + MlPage) then
  begin
    if Dir > 0 then
    begin
      I := 0;
      while (I < N - 1) and (Ml.Page.Links[I].Line < MlPTop) do Inc(I);
    end
    else begin
      I := N - 1;
      while (I > 0) and (Ml.Page.Links[I].Line >= MlPTop + MlPage) do Dec(I);
    end;
  end
  else I := (I + Dir + N) mod N;
  MlSel := I;
  Msg := '';
  if (Ml.Page.Links[I].Line < MlPTop) or (Ml.Page.Links[I].Line >= MlPTop + MlPage) then
  begin MlPTop := Ml.Page.Links[I].Line - MlPage div 3; MailScroll(0) end;
end;

procedure TApp.MailFollow;
var
  U: AnsiString;
  I: Integer;
begin
  if (MlSel < 0) or (MlSel > High(Ml.Page.Links)) then begin Say('Choose a link first with Tab'); Exit end;
  U := Ml.Page.Links[MlSel].Url;
  if Pos('mailto:', LowerCase(U)) = 1 then
  begin
    U := Copy(U, 8, MaxInt);
    I := Pos('?', U);
    if I > 0 then SetLength(U, I - 1);
    OpenWrite(dkNew);
    InputSet(DrIn[0], OneLine(StringReplace(U, '%40', '@', [rfReplaceAll])));
    Exit;
  end;
  { a message comes from outside, so it must not open files of this computer }
  if not WebMayGo('https:', U) then begin Say('Links of this kind do not work here: ' + U, True); Exit end;
  { a page of its own: the message stays open }
  GoHome;
  WebGo(U, -1);
end;

{ Looks for MlFind from the line after the last match, and starts over at the end }
procedure TApp.MailFindText;
var
  I, L, From: Integer;
begin
  if MlFind = '' then Exit;
  From := MlMatch + 1;
  if (MlMatch < MlPTop) or (MlMatch >= MlPTop + MlPage) then From := MlPTop;
  for I := 0 to High(Ml.Page.Lines) do
  begin
    L := (From + I) mod Length(Ml.Page.Lines);
    if Pos(LowerU(MlFind), LowerU(Ml.Page.Lines[L].Text)) > 0 then
    begin
      MlMatch := L;
      if (L < MlPTop) or (L >= MlPTop + MlPage) then begin MlPTop := L - MlPage div 3; MailScroll(0) end;
      Msg := '';
      Exit;
    end;
  end;
  Say('"' + MlFind + '" was not found');
end;

function TApp.MailKey(K: Word; M: Byte): Boolean;
var
  L: TStrings_;
  I: Integer;
  On_: Boolean;

  function None: Boolean;
  begin
    L := MailChosen;
    Result := L = nil;
    if Result then Say('Choose a message first', True);
  end;

begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  { also while there is no connection }
  if (K = kkF1) and (M = kmAlt) or ((K = kkBack) and (M = 0) and (MlSide = 0)) then begin OpenBoxes(False); Exit end;
  if (K = Ord('R')) and (M = kmCtrl) then
  begin
    MlErr := '';
    if Ml.Acc < 0 then MlStart := True else Ml.Refresh;
    Exit;
  end;
  if (K = kkEsc) or (K = kkF10) then
  begin
    if MsgBad then begin Msg := ''; MsgBad := False end
    else if MlSide = 1 then begin MlSide := 0; Msg := '' end
    else if Ml.Query <> '' then begin Ml.Find(''); MailTo(0) end
    else CloseMail;
    Exit;
  end;
  if Ml.Boxes = nil then Exit(False);
  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('N'): begin OpenWrite(dkNew); Exit end;
      Ord('D'), Ord('U'):
        begin
          if None then Exit;
          I := Ml.Row(L[0]);
          if I < 0 then Exit;
          if K = Ord('D') then begin On_ := not Ml.Rows[I].Flagged; Ml.SetFlag(L, 'flagged', On_) end
          else begin On_ := not Ml.Rows[I].Seen; Ml.SetFlag(L, 'seen', On_) end;
          Exit;
        end;
      Ord('A'): begin for I := 0 to High(Ml.Rows) do Ml.Rows[I].Marked := True; Exit end;
    end;
  if (M = kmCtrl + kmShift) and (K = Ord('A')) then
  begin for I := 0 to High(Ml.Rows) do Ml.Rows[I].Marked := False; Exit end;
  case K of
    kkF2, kkF4:
      begin
        if K = kkF2 then DrWant := dkForward
        else if M = kmShift then DrWant := dkReplyAll
        else if Ml.Boxes[Ml.Box].Role = brDrafts then DrWant := dkDraft
        else DrWant := dkReply;
        if (MlSide = 1) and Ml.HasMsg then OpenWrite(DrWant)
        else if MlCur <= High(Ml.Rows) then begin DrSoon := Ml.Rows[MlCur].Id; Ml.Read(DrSoon) end
        else Say('Choose a message first', True);
        Exit;
      end;
    kkF5:
      begin
        if None then Exit;
        for I := 0 to High(L) do Ml.SaveFiles(L[I], '', P[Act].Path);
        Exit;
      end;
    kkF6: begin if not None then OpenBoxes(True); Exit end;
    kkF7:
      begin
        if MlSide = 0 then
          Ask(prMailFind, 'Find in ' + Ml.BoxTitle(Ml.Box), 'Words, or from:anna  subject:boat  is:unread  has:attachment  date:3d',
              'Find', Ml.Query)
        else if (M = kmShift) and (MlFind <> '') then MailFindText
        else Ask(prMailText, 'Find in this message', 'Text', 'Find', MlFind);
        Exit;
      end;
    kkF8, kkDel:
      begin
        if None then Exit;
        if Ml.Boxes[Ml.Box].Role = brTrash then
          Confirm(cfMailErase, 'Delete ' + Plural(Length(L), 'message', 'messages') + ' permanently?', [], ['Delete', 'Cancel'], True)
        else MailErase;
        Exit;
      end;
  end;
  if MlSide = 0 then
    case K of
      kkUp: MailTo(MlCur - 1);
      kkDown: MailTo(MlCur + 1);
      kkPgUp: MailTo(MlCur - MlRows + 1);
      kkPgDn: MailTo(MlCur + MlRows - 1);
      kkHome: MailTo(0);
      kkEnd: MailTo(High(Ml.Rows));
      kkSpace, kkIns:
        if MlCur <= High(Ml.Rows) then
        begin
          Ml.Rows[MlCur].Marked := not Ml.Rows[MlCur].Marked;
          MailTo(MlCur + 1);
        end;
      kkStar: for I := 0 to High(Ml.Rows) do Ml.Rows[I].Marked := not Ml.Rows[I].Marked;
      kkEnter, kkRight, kkF3:
        if MlCur <= High(Ml.Rows) then
          if Ml.HasMsg and (Ml.Msg.Id = Ml.Rows[MlCur].Id) and (Ml.Msg.Box = Ml.Boxes[Ml.Box].Id) then MlSide := 1
          else begin MailTo(MlCur); DrSoon := ''; Ml.Read(Ml.Rows[MlCur].Id) end;
      kkTab: if Ml.HasMsg then MlSide := 1;
    else Result := False;
    end
  else
    case K of
      kkUp:
        if M = kmCtrl then begin MailTo(MlCur - 1); Ml.Read(MlId) end else MailScroll(-1);
      kkDown:
        if M = kmCtrl then begin MailTo(MlCur + 1); Ml.Read(MlId) end else MailScroll(1);
      kkPgUp: MailScroll(1 - MlPage);
      kkPgDn, kkSpace: MailScroll(MlPage - 1);
      kkHome: MlPTop := 0;
      kkEnd: MailScroll(MaxInt div 2);
      kkTab: if M = kmShift then MailLink(-1) else MailLink(1);
      kkEnter: MailFollow;
      kkLeft, kkBack, kkF3: MlSide := 0;
    else Result := False;
    end;
end;

procedure TApp.MailErase;
var
  L: TStrings_;
begin
  L := MailChosen;
  if L = nil then Exit;
  Ml.Delete_(L);
  MailGone(L);
end;

{ After messages have left the list: the cursor goes to what took their place }
procedure TApp.MailGone(const L: TStrings_);
var
  I: Integer;
begin
  for I := 0 to High(L) do if Ml.HasMsg and (L[I] = Ml.Msg.Id) then begin Ml.HasMsg := False; MlSide := 0 end;
  { still on the message it was on, if that is there }
  I := Ml.Row(MlId);
  if I < 0 then I := MlCur;
  MailTo(I);
end;

{ ---- mailboxes and accounts ---- }

procedure TApp.OpenBoxes(ForMove: Boolean);
var
  I: Integer;

  procedure Add(K: TBoxLine; N: Integer);
  begin
    SetLength(Bx, Length(Bx) + 1);
    Bx[High(Bx)].Kind := K; Bx[High(Bx)].N := N;
  end;

begin
  Bx := nil; BxMove := ForMove;
  List := 0; ListTop := 0;
  for I := 0 to High(Ml.Boxes) do
  begin
    if ForMove and (I = Ml.Box) then Continue;
    if not ForMove and (I = Ml.Box) then List := Length(Bx);
    Add(blBox, I);
  end;
  if not ForMove then
  begin
    for I := 0 to High(Ml.Accounts) do if I <> Ml.Acc then Add(blAccount, I);
    if (Ml.Acc >= 0) and Ml.Accounts[Ml.Acc].Own then Add(blEdit, Ml.Acc);
    Add(blNew, 0);
  end;
  if Bx = nil then begin Say('There is no other mailbox', True); Exit end;
  Ov := ovBoxes;
end;

function TApp.BoxText(I: Integer): AnsiString;
begin
  case Bx[I].Kind of
    blBox: Result := Ml.BoxTitle(Bx[I].N);
    blAccount: Result := Ml.Accounts[Bx[I].N].Id;
    blEdit: Result := 'Settings of ' + Ml.Accounts[Bx[I].N].Id;
  else Result := 'Add an account';
  end;
end;

procedure TApp.DrawBoxes;
var
  X, Y, W_, H_, I, N, Lines: Integer;
  Q: TRect;
  Fg, Sub: TColor;
  Ic: TIcon;
  L: AnsiString;
begin
  W_ := D(340);
  if W_ > C.W - D(30) then W_ := C.W - D(30);
  Lines := 0;
  for I := 1 to High(Bx) do if (Bx[I].Kind <> blBox) and (Bx[I - 1].Kind = blBox) then Inc(Lines);
  ListRows := (C.H - D(150)) div D(30);
  if Length(Bx) < ListRows then ListRows := Length(Bx);
  H_ := ListRows * D(30) + D(12) + Lines * D(9) + Ord(BxMove) * D(30);
  X := D(22);
  Y := D(82);
  C.Shadow(X, Y, W_, H_, R_(10), D(24), D(6), 45 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(10), T.Raised);
  C.Frame(X, Y, W_, H_, R_(10), S, T.Line);
  Hit(RectOf(X, Y, W_, H_), hkText, 0, 0);
  Inc(Y, D(6));
  if BxMove then
  begin
    N := Length(MailChosen);
    Txt(faSemi, fs, X + D(16), Y + D(20), 'Move ' + Plural(N, 'message', 'messages') + ' to', T.Text);
    Inc(Y, D(30));
  end;
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(Bx) then Break;
    if (I > 0) and (N > 0) and (Bx[I].Kind <> blBox) and (Bx[I - 1].Kind = blBox) then
    begin
      C.Fill(X + D(12), Y + D(4), W_ - D(24), D(1), T.Line);
      Inc(Y, D(9));
    end;
    Q := RectOf(X + D(6), Y, W_ - D(12), D(30));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    L := '';
    case Bx[I].Kind of
      blBox:
        begin
          Ic := MailBoxIcon(Ml.Boxes[Bx[I].N].Role);
          if Ml.Boxes[Bx[I].N].Unread > 0 then L := Grouped(Ml.Boxes[Bx[I].N].Unread) + ' unread'
          else if Ml.Boxes[Bx[I].N].Total > 0 then L := Grouped(Ml.Boxes[Bx[I].N].Total);
        end;
      blAccount: Ic := icMail;
      blEdit: Ic := icPencil;
    else Ic := icPlus;
    end;
    C.Icon(Ic, Q.X + D(9), Q.Y + D(6), D(17), Sub);
    Txt(faSans, fs, Q.X + D(36), Q.Y + D(20),
        FitText(faSans, fs * S, BoxText(I), Q.W - D(56) - TW(faSans, fsS + 0.5, L), fitMiddle), Fg);
    TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Q.Y + D(20), L, Sub, True);
    Hit(Q, hkPlace, I, 0);
    Inc(Y, D(30));
  end;
end;

function TApp.BoxesKey(K: Word; M: Byte): Boolean;
var
  I, N: Integer;
  L: TStrings_;
begin
  Result := True;
  case K of
    kkEsc: Ov := ovNone;
    kkHome: begin List := 0; ListTop := 0 end;
    kkEnd: begin List := High(Bx) - 1; ListKey(kkDown, Length(Bx)) end;
    kkEnter:
      begin
        Ov := ovNone;
        N := Bx[List].N;
        case Bx[List].Kind of
          blBox:
            if BxMove then
            begin
              L := MailChosen;
              Ml.Move(L, N);
              MailGone(L);
            end
            else begin
              MlSide := 0;
              Ml.HasMsg := Ml.HasMsg and (N = Ml.Box);
              Ml.OpenBox(N);
              MlTop := 0;
              MailTo(0);
            end;
          blAccount: MailOpen(N);
          blEdit: OpenAccount(N);
          blNew: OpenAccount(-1);
        end;
      end;
  else
    if not ListKey(K, Length(Bx)) and (M = 0) and (K >= Ord('A')) and (K <= Ord('Z')) then
      for I := 1 to Length(Bx) do
      begin
        N := (List + I) mod Length(Bx);
        if Ord(UpCase(BoxText(N)[1])) <> K then Continue;
        List := N;
        if N >= ListTop + ListRows then ListTop := N - ListRows + 1;
        if N < ListTop then ListTop := N;
        Break;
      end;
  end;
end;

{ ---- an account ---- }

procedure TApp.OpenAccount(I: Integer);
var
  K: Integer;
begin
  Ov := ovAccount;
  AfOf := I; AfAt := 0; AfErr := ''; Btn := 0;
  for K := 0 to High(AfIn) do InputSet(AfIn[K], '');
  if I >= 0 then
    with Ml.Accounts[I] do
    begin
      InputSet(AfIn[0], Name); InputSet(AfIn[1], Email);
      InputSet(AfIn[3], Incoming); InputSet(AfIn[4], Outgoing); InputSet(AfIn[5], User);
    end;
  AccountGuess;
  Dirty := True;
end;

procedure TApp.AccountGuess;
begin
  GuessServers(Trim(AfIn[1].Text), AfGuess[0], AfGuess[1], AfHint);
end;

procedure TApp.DrawAccount;
var
  R, F: TRect;
  I, Y: Integer;
  Gh, L: AnsiString;
  B: TStrings_;
begin
  R := Sheet(D(560), D(420), 0.4);
  C.Icon(icMail, R.X + D(22), R.Y + D(19), D(22), T.Text);
  if AfOf < 0 then L := 'Add a mail account' else L := 'Settings of ' + Ml.Accounts[AfOf].Id;
  Txt(faSemi, 16, R.X + D(54), R.Y + D(36), FitText(faSemi, 16 * S, L, R.W - D(80), fitMiddle), T.Text);
  Y := R.Y + D(58);
  for I := 0 to High(AfIn) do
  begin
    case I of
      0: Gh := 'As others will see it';
      1: Gh := 'name@example.org';
      2: if AfOf < 0 then Gh := '' else Gh := 'Unchanged';
      3: begin Gh := AfGuess[0]; if Gh = '' then Gh := 'imap.example.org, or a folder with mail' end;
      4: begin Gh := AfGuess[1]; if Gh = '' then Gh := 'smtp.example.org' end;
    else Gh := Trim(AfIn[1].Text); if Gh = '' then Gh := 'The address';
    end;
    F := RectOf(R.X + D(122), Y, R.W - D(142), D(34));
    Txt(faSans, fs, R.X + D(22), Y + D(22), AfNames[I], T.Dim);
    FieldIn(F, AfIn[I], Gh, faSans, I = AfAt, I = 2);
    Hit(F, hkField, I, 0);
    Inc(Y, D(40));
  end;
  Inc(Y, D(16));
  if AfErr <> '' then
  begin
    C.Icon(icWarn, R.X + D(20), Y - D(12), D(16), T.Bad);
    Words_(R.X + D(44), Y, R.W - D(66), AfErr, T.Bad);
  end
  else begin
    L := AfHint;
    if L = '' then
      if AfAt = 2 then
        if SecretHere then L := 'It is kept in the password store of this computer, not in a file.'
        else L := 'dn finds no password store on this computer, so it asks again each time it starts.'
      else if AfAt in [3, 4] then L := 'Leave this empty to use the server shown in grey. Connections are always encrypted.'
      else L := 'Tab goes to the next field.';
    Words_(R.X + D(22), Y, R.W - D(44), L, T.Dim);
  end;
  if AfOf < 0 then B := Lst(['Add', 'Cancel']) else B := Lst(['Save', 'Remove', 'Cancel']);
  I := Btn;
  if AfAt <= High(AfIn) then I := 0;
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(48), R.W - D(40), D(32)), B, I, False);
end;

procedure TApp.AcceptAccount;
var
  A: TMailAccount;
  I: Integer;
  Pw: AnsiString;
begin
  if AfOf >= 0 then A := Ml.Accounts[AfOf] else A := Default(TMailAccount);
  A.Own := True;
  A.Name := OneLine(AfIn[0].Text); A.Email := Trim(AfIn[1].Text);
  A.Incoming := Trim(AfIn[3].Text); A.Outgoing := Trim(AfIn[4].Text); A.User := Trim(AfIn[5].Text);
  if A.Incoming = '' then A.Incoming := AfGuess[0];
  { a folder with mail does not suggest a server to send with }
  if (A.Outgoing = '') and (Pos('/', A.Incoming) = 0) and (Pos('\', A.Incoming) = 0) then A.Outgoing := AfGuess[1];
  Pw := AfIn[2].Text;
  AfErr := AccountProblem(A);
  if AfErr <> '' then
  begin
    if Pos('address', AfErr) > 0 then AfAt := 1 else if Pos('outgoing', AfErr) > 0 then AfAt := 4
    else if Pos('user', AfErr) > 0 then AfAt := 5 else AfAt := 3;
    Exit;
  end;
  for I := 0 to High(Ml.Accounts) do
    if (I <> AfOf) and (LowerCase(Ml.Accounts[I].Id) = LowerCase(A.Email)) then
    begin AfErr := 'This account is there already.'; AfAt := 1; Exit end;
  if (Pw = '') and (AfOf < 0) and ((A.Outgoing <> '') or ((Pos('/', A.Incoming) = 0) and (Pos('\', A.Incoming) = 0))) then
  begin AfErr := 'Type the password.'; AfAt := 2; Exit end;
  { another address is another account, with another password }
  if (AfOf >= 0) and (A.Id <> A.Email) then begin Ml.Forget(AfOf); AfOf := -1 end;
  A.Id := A.Email;
  I := AfOf;
  if I < 0 then
  begin
    SetLength(Ml.Accounts, Length(Ml.Accounts) + 1);
    I := High(Ml.Accounts);
  end;
  Ml.Accounts[I] := A;
  Ml.Save;
  Ov := ovNone;
  MailOpen(I);
  if Pw <> '' then Ml.GivePassword(Pw, True);
  { not kept longer than needed }
  for I := 0 to High(AfIn) do InputSet(AfIn[I], '');
end;

function TApp.AccountKey(K: Word; M: Byte): Boolean;
var
  N, Last: Integer;

  procedure Go(I: Integer);
  begin
    { the buttons follow the fields }
    Last := High(AfIn) + 2 + Ord(AfOf >= 0);
    AfAt := (I + Last + 1) mod (Last + 1);
    Btn := 0;
    if AfAt > High(AfIn) then Btn := AfAt - High(AfIn) - 1
    else begin AfIn[AfAt].Caret := Length(AfIn[AfAt].Text); AfIn[AfAt].Anchor := AfIn[AfAt].Caret end;
  end;

begin
  Result := True;
  case K of
    kkEsc:
      begin
        Ov := ovNone;
        if Ml.Accounts = nil then CloseMail;
      end;
    kkTab: if M = kmShift then Go(AfAt - 1) else Go(AfAt + 1);
    kkUp: Go(AfAt - 1);
    kkDown: Go(AfAt + 1);
    kkEnter:
      begin
        N := Btn;
        if (AfAt <= High(AfIn)) and not MouseUsed then N := 0;
        if (AfOf < 0) and (N = 1) then N := 2;
        case N of
          0: AcceptAccount;
          1: Confirm(cfMailOff, 'Remove ' + Ml.Accounts[AfOf].Id + ' from dn?',
                     ['Your mail stays on the server. Only the settings and the password go.'], ['Remove', 'Cancel'], False);
          2: AccountKey(kkEsc, 0);
        end;
      end;
  else
    if AfAt > High(AfIn) then
    begin
      if K = kkLeft then Go(AfAt - 1) else if K = kkRight then Go(AfAt + 1);
      Exit;
    end;
    { a password is not for the clipboard }
    if (AfAt = 2) and (M and kmCtrl <> 0) and (K in [Ord('C'), Ord('X')]) then Exit;
    Result := InputKey(AfIn[AfAt], K, M, @ClipGet, @ClipPut);
    AfErr := '';
    AccountGuess;
  end;
end;

{ ---- writing ---- }

procedure TApp.OpenWrite(Kind: TDraftKind);
begin
  if not Ml.CanSend then
  begin
    Say('This account has no outgoing server yet. Alt+F1 leads to its settings.', True);
    Exit;
  end;
  Dr := Ml.Draft(Kind);
  ShowDraft;
end;

procedure TApp.ShowDraft;
var
  I: Integer;
begin
  InputSet(DrIn[0], Dr.To_); InputSet(DrIn[1], Dr.Cc); InputSet(DrIn[2], Dr.Bcc); InputSet(DrIn[3], Dr.Subject);
  for I := 0 to 3 do DrIn[I].Anchor := DrIn[I].Caret;
  FreeAndNil(Doc);
  Doc := TDoc.Create;
  Doc.Raw := Dr.Body;
  Doc.Decode(enUtf8);
  VTop := 0; VLeft := 0; LCX := -1; LCY := -1;
  Wrap := False;
  DrAt := 0; DrFile := 0;
  if Dr.Kind in [dkReply, dkReplyAll, dkDraft] then DrAt := DrText;
  DrErr := ''; DrBusy := False; DrTouched := False; DrSoon := '';
  Msg := ''; MsgBad := False;
  Screen := scWrite;
end;

{ The letter that was being written when dn ended }
procedure TApp.OpenLost;
var
  Raw: RawByteString;
  X: AnsiString;
begin
  if not LostText(DrLost, Raw) then begin DrLost := Default(TLost); Exit end;
  OpenWrite(dkNew);
  if Screen <> scWrite then begin DrLost := Default(TLost); Exit end;
  Dr := TextDraft(Raw, X);
  if X <> Ml.Accounts[Ml.Acc].Id then begin Dr.Kind := dkNew; Dr.Old := nil end;
  ShowDraft;
  DrTouched := True;
  Doc.Touch;
  Doc.GuardAs('letter', Raw);
  if Doc.Guarded then ForgetLost(DrLost, False);
  DrLost := Default(TLost);
end;

procedure TApp.CloseWrite;
begin
  Doc.Unguard;
  FreeAndNil(Doc);
  Dr := Default(TDraft);
  Screen := scMail;
  Ov := ovNone;
  DrErr := '';
end;

{ What was typed goes into Dr }
procedure TApp.TakeDraft(DC: TDoc);
var
  I: Integer;
begin
  Dr.To_ := Trim(DrIn[0].Text); Dr.Cc := Trim(DrIn[1].Text); Dr.Bcc := Trim(DrIn[2].Text); Dr.Subject := Trim(DrIn[3].Text);
  Dr.Body := '';
  for I := 0 to DC.Count - 1 do Dr.Body := Dr.Body + TrimRight(DC.Lines[I]) + #10;
end;

procedure TApp.SendDraft(Keep: Boolean);
begin
  if DrBusy then Exit;
  TakeDraft(Doc);
  if not Keep then
  begin
    DrErr := Ml.DraftProblem(Dr);
    if DrErr <> '' then begin if Pos('is not a file', DrErr) = 0 then DrAt := 0; Exit end;
    if Dr.Subject = '' then
      if DrErr2 <> 'subject' then
      begin
        DrErr2 := 'subject'; DrErr := 'It has no subject. F9 sends it anyway.'; DrAt := 3;
        Exit;
      end;
  end;
  DrErr2 := '';
  DrErr := '';
  DrBusy := True;
  Ml.Send(Dr, Keep);
  if Ml.SendBad <> '' then begin DrBusy := False; DrErr := Ml.SendBad; Ml.SendBad := '' end;
end;

{ The files of a letter: first those of the message it goes on from }
function TApp.DrFileCount: Integer;
begin
  Result := Length(Dr.Old) + Length(Dr.Files);
end;

function TApp.DrFileName(I: Integer): AnsiString;
begin
  if I <= High(Dr.Old) then Result := Dr.Old[I].Name else Result := Dr.Files[I - Length(Dr.Old)];
end;

procedure TApp.DrawWrite;
var
  R, F: TRect;
  I, X, Y, W_, Cl: Integer;
  Title, Info, St: AnsiString;
begin
  case Dr.Kind of
    dkReply, dkReplyAll: Title := 'Reply';
    dkForward: Title := 'Forward';
    dkDraft: Title := 'Draft';
  else Title := 'New message';
  end;
  Info := 'From ' + Ml.Accounts[Ml.Acc].Email;
  if DrBusy then Info := 'Sending';
  DrawDocHead(icPencil, Title, Info, T.Text);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(82));
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Y := R.Y + D(8);
  for I := 0 to 3 do
  begin
    F := RectOf(R.X + D(84), Y, R.W - D(96), D(30));
    Txt(faSans, fs, R.X + D(20), Y + D(20), DrNames[I], T.Dim);
    if (I = DrAt) and (Ov = ovNone) then FieldIn(F, DrIn[I], '', faSans, True, False)
    else begin
      Txt(faSans, fs + 0.5, F.X + D(11), Y + D(20), FitText(faSans, (fs + 0.5) * S, DrIn[I].Text, F.W - D(22), fitEnd), T.Text);
      C.Fill(R.X + D(20), Y + D(31), R.W - D(40), D(1), WithAlpha(T.Line, 150));
    end;
    Hit(RectOf(R.X, Y, R.W, D(32)), hkField, I, 0);
    Inc(Y, D(33));
  end;
  if DrFileCount > 0 then
  begin
    X := R.X + D(20);
    for I := 0 to DrFileCount - 1 do
    begin
      St := FitText(faSans, (fsS + 0.5) * S, NameOf(DrFileName(I)), D(190), fitMiddle);
      W_ := Round(TW(faSans, fsS + 0.5, St)) + D(36);
      if X + W_ > R.X + R.W - D(16) then begin Txt(faSans, fsS + 0.5, X, Y + D(20), 'and more', T.Dim); Break end;
      F := RectOf(X, Y + D(4), W_, D(25));
      if (DrAt = DrFiles) and (I = DrFile) then
      begin
        C.Round(F.X, F.Y, F.W, F.H, R_(6), T.Accent);
        C.Icon(icClip, F.X + D(7), F.Y + D(5), D(15), T.OnAccent);
        Txt(faSans, fsS + 0.5, F.X + D(27), Y + D(21), St, T.OnAccent);
      end
      else begin
        C.Round(F.X, F.Y, F.W, F.H, R_(6), Mix(T.Panel, T.Raised, 200));
        C.Icon(icClip, F.X + D(7), F.Y + D(5), D(15), T.Dim);
        Txt(faSans, fsS + 0.5, F.X + D(27), Y + D(21), St, T.Text);
      end;
      Hit(F, hkFile, I, 0);
      Inc(X, W_ + D(8));
    end;
    Inc(Y, D(34));
  end;
  F := RectOf(R.X, Y, R.W, R.Y + R.H - Y - D(4));
  VRows := (F.H - D(12)) div D(20);
  Cl := LineX(Doc.Lines[Doc.CY], Doc.CX) div MonoCell(fs * S);
  if (LCX <> Doc.CX) or (LCY <> Doc.CY) then
  begin
    if Doc.CY < VTop then VTop := Doc.CY;
    if Doc.CY >= VTop + VRows then VTop := Doc.CY - VRows + 1;
    if Cl < VLeft then VLeft := Cl;
    if (VCols > 0) and (Cl > VLeft + VCols - 2) then VLeft := Cl - VCols + 8;
    if VLeft < 0 then VLeft := 0;
    LCX := Doc.CX; LCY := Doc.CY;
  end;
  if VTop >= Doc.Count then VTop := Doc.Count - 1;
  Hit(F, hkText, 0, 0);
  DrawTextArea(RectOf(F.X + D(8), F.Y, F.W - D(8), F.H), Doc, VTop, VLeft, False, DrAt = DrText);
  DrawTrack(R.X + R.W - D(10), F.Y + D(8), F.H - D(16), VTop, VRows, Doc.Count, True);
  Y := R.Y + R.H + D(5);
  if DrErr <> '' then
  begin
    C.Icon(icWarn, D(16), Y + D(7), D(16), T.Bad);
    Txt(faSans, fs, D(40), Y + D(20), FitText(faSans, fs * S, DrErr, C.W - D(60), fitEnd), T.Bad);
  end
  else if Msg <> '' then DrawShell(Y)
  else begin
    if DrBusy then St := 'Sending the message'
    else if DrAt = DrFiles then St := 'Del takes the file off the message. ' + DrFileName(DrFile)
    else if DrAt < DrText then St := 'Tab goes to the next field. Several addresses are separated by commas.'
    else St := 'Shift+Tab goes back to the subject.';
    Txt(faSans, fsS + 0.5, D(20), Y + D(20), FitText(faSans, (fsS + 0.5) * S, St, C.W - D(40), fitMiddle), T.Dim);
  end;
  BarCells(['Esc', 'F2', 'F5', 'F9', 'Ctrl+Z', 'Ctrl+Y'], ['Close', 'Save draft', 'Attach', 'Send', 'Undo', 'Redo']);
end;

procedure TApp.WriteGo(Dir: Integer);
begin
  { fields, files if there are any, then the text }
  if Dir > 0 then
    case DrAt of
      3: if DrFileCount > 0 then DrAt := DrFiles else DrAt := DrText;
      DrFiles: DrAt := DrText;
      DrText: DrAt := 0;
    else Inc(DrAt);
    end
  else
    case DrAt of
      0: DrAt := DrText;
      DrText: if DrFileCount > 0 then DrAt := DrFiles else DrAt := 3;
      DrFiles: DrAt := 3;
    else Dec(DrAt);
    end;
end;

function TApp.WriteKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
begin
  Result := True;
  if DrBusy then begin if K = kkEsc then Say('The message is on its way. One moment.'); Exit end;
  if (K = kkEnter) and (M = kmCtrl) then begin K := kkF9; M := 0 end;
  if K <> kkF9 then DrErr2 := '';
  if M and kmCtrl = 0 then DrErr := '';
  if (K = Ord('S')) and (M = kmCtrl) then begin K := kkF2; M := 0 end;
  case K of
    kkEsc, kkF10:
      begin
        if DrTouched or Doc.Modified then
          Confirm(cfDraft, 'Keep this message as a draft?', [], ['Keep', 'Discard', 'Go on writing'], False)
        else CloseWrite;
        Exit;
      end;
    kkF9: begin SendDraft(False); Exit end;
    kkF2: begin SendDraft(True); Exit end;
    kkF5:
      begin
        X := '';
        if (P[Act].Now_ <> nil) and not P[Act].Now_^.IsDir then X := JoinPath(P[Act].Path, P[Act].Now_^.Name)
        else X := JoinPath(P[Act].Path, '');
        Ask(prAttach, 'Attach a file', 'Path of the file', 'Attach', X);
        Exit;
      end;
    kkTab:
      if (M and kmCtrl = 0) then begin if M = kmShift then WriteGo(-1) else if DrAt <> DrText then WriteGo(1) else Doc.Insert_('    ', True); Exit end;
  end;
  if DrAt = DrText then
  begin
    if (K = kkUp) and (M = 0) and (Doc.CY = 0) then begin WriteGo(-1); Exit end;
    Result := Doc.Key(K, M, VRows - 1, @ClipGet, @ClipPut);
    Exit;
  end;
  case K of
    kkUp: if DrAt > 0 then WriteGo(-1);
    kkDown, kkEnter: WriteGo(1);
  else
    if DrAt = DrFiles then
    begin
      case K of
        kkLeft: if DrFile > 0 then Dec(DrFile);
        kkRight: if DrFile < DrFileCount - 1 then Inc(DrFile);
        kkDel, kkBack, kkF8:
          begin
            if DrFile <= High(Dr.Old) then begin Delete(Dr.Old, DrFile, 1); Dr.OldAll := False end
            else Delete(Dr.Files, DrFile - Length(Dr.Old), 1);
            DrTouched := True;
            Doc.Touch;
            if DrFile >= DrFileCount then DrFile := DrFileCount - 1;
            if DrFileCount = 0 then begin DrFile := 0; DrAt := DrText end;
          end;
      else Result := False;
      end;
      Exit;
    end;
    X := DrIn[DrAt].Text;
    Result := InputKey(DrIn[DrAt], K, M, @ClipGet, @ClipPut);
    if X <> DrIn[DrAt].Text then begin DrTouched := True; Doc.Touch end;
  end;
end;

{ Files that are chosen in the panel, in a new message }
procedure TApp.MailFiles(const L: TStrings_);
var
  I: Integer;
begin
  MlSend := nil;
  for I := 0 to High(L) do
    if DirExists_(L[I]) then begin Say('Folders cannot be sent. Mark only files.', True); Exit end
    else Push(MlSend, L[I]);
  OpenMail;
end;
