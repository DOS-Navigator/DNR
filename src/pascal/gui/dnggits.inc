{ Git: what has changed, the history, branches. What does not depend on how it is drawn is in
  dnggit.pas. Included by dngapp.pas; the terminal interface has the same keys in GITVIEW.PAS. }

const
  GtIcons: array[TGitPart] of TIcon = (icPencil, icClock, icBranch);

{ What: 0 the folder of the panel, 1 the history of the file under the cursor }
procedure TApp.OpenGit(const Folder: AnsiString; What: Integer; const F: AnsiString);
var
  I: Integer;
  R: AnsiString;
begin
  if ToolPath(tlGit) = '' then begin Say(ToolMissing(tlGit), True); Exit end;
  if SpotDir(Folder) then begin Say('This works with files of this computer. Copy them out first.', True); Exit end;
  R := GitFolder(Folder);
  { it is open already }
  for I := 1 to High(Pages) do
    if (PageAt(I).Gt <> nil) and ((R <> '') and SameName(GitFolder(PageAt(I).Gt.Folder), R) or (R = '') and SameName(PageAt(I).Gt.Folder, Folder)) then
    begin
      GoPage(I);
      if What = 1 then Gt.HistoryOf(F);
      Gt.Arrive;
      Exit;
    end;
  GoHome;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
  Screen := scGit;
  FreeAndNil(Gt);
  Gt := TGit.Create(Folder);
  if What = 1 then Gt.HistoryOf(F);
  Gt.Arrive;
  Settle;
  Dirty := True;
end;

procedure TApp.CloseGit;
begin
  if Gt.Slow then Gt.Stop_;
  FreeAndNil(Gt);
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Refresh;
end;

{ Something is on its way, or somebody has to be asked. Away: this page is not in front }
procedure TApp.GitTick;
var
  X: TCompare;
  F, L: AnsiString;
  A, B: TStrings_;
  I, N: Integer;
  Careful: Boolean;
begin
  Gt.Watched := not AwayTick or Beside;
  if Gt.Tick then Dirty := True;
  if Gt.Error <> '' then begin Say(Gt.Error, True); Gt.Error := ''; Gt.Say_ := '' end
  else if Gt.Say_ <> '' then begin Say(Gt.Say_); Gt.Say_ := '' end;
  if (Gt.AskKind <> '') and (Ov = ovNone) then
  begin
    TalkQuestion(Gt, F, A, B, N, Careful);
    GtAsk := N;
    if N = 0 then begin Confirm(cfGitAsk, F, A, B, False); Btn := High(CfButtons) end
    else begin
      L := '';
      for I := 0 to High(A) do begin if I > 0 then L := L + ' '; L := L + A[I] end;
      if L = '' then L := 'It is kept by the program git, if that is installed';
      Ask(prGitAsk, F, L, 'OK', '');
    end;
    Exit;
  end;
  if AwayTick or (Ov <> ovNone) and (Ov <> ovCommit) then Exit;
  if (Ov = ovCommit) and Gt.LastCame and CmAmend then begin Gt.LastCame := False; CommitText(Gt.LastText) end;
  if Ov <> ovNone then Exit;
  case Gt.Want of
    gwWho:
      begin
        Gt.Want := gwNothing;
        Ask(prGitWho, 'Who are you?', 'Your name. It is written into every commit, and kept in the settings of git', 'Next', Gt.UserName);
      end;
    gwUnmerged:
      begin
        Gt.Want := gwNothing;
        Confirm(cfGitAnyway, 'Delete ' + Gt.WantText + ' although it is nowhere else?', ['Its commits are in no other branch, and are lost.'], ['Delete', 'Cancel'], True);
        Btn := 1;
      end;
    gwRemote:
      begin
        Gt.Want := gwNothing;
        Ask(prGitRemote, 'Where to?', 'The address of an empty repository on a server, https://... or git@...', 'Send', '');
      end;
    gwNoRepo:
      begin
        Gt.Want := gwNothing;
        Confirm(cfGitInit, 'This folder is no repository yet', ['Git keeps every version of the files in ' + NameOf(Gt.Folder) + ' from now on, if you want that.'], ['Begin', 'Copy one from a server', 'Cancel'], False);
      end;
  end;
  if Gt = nil then Exit;
  if Gt.OpenFile_ <> '' then
  begin
    F := Gt.OpenFile_; Gt.OpenFile_ := '';
    GoHome;
    OpenFile(F, cmEdit);
    Settle;
    Exit;
  end;
  if Gt.Opened <> nil then
  begin
    X := Gt.Opened; Gt.Opened := nil;
    ShowCompare(X);
  end;
end;

{ ---- drawing ---- }

function TApp.GitLane(N: Integer): TColor;
begin
  case N mod 6 of
    0: Result := T.Folder;
    1: Result := T.Media;
    2: Result := T.Exe;
    3: Result := T.Archive;
    4: Result := T.Image;
  else Result := T.Code;
  end;
end;

function TApp.GitInk(L: Char): TColor;
begin
  case L of
    'A': Result := T.Good;
    'D', 'U': Result := T.Bad;
    'R', 'C': Result := T.Folder;
  else Result := T.Mark;
  end;
end;

{ A line of the history from one row to the next, with soft edges }
procedure TApp.GitWay(X0, Y0, X1, Y1: Integer; Col: TColor);
var
  Y, X, A, B_: Integer;
  Q, F0, F1, W_, Cov: Single;

  function At_(Y: Integer): Single;
  begin
    Q := (Y - Y0) / Max(Y1 - Y0, 1);
    At_ := X0 + (X1 - X0) * Q * Q * (3 - 2 * Q);
  end;

begin
  W_ := Max(1.6 * S, 1);
  for Y := Y0 to Y1 - 1 do
  begin
    F0 := At_(Y); F1 := At_(Y + 1);
    if F0 > F1 then begin Q := F0; F0 := F1; F1 := Q end;
    F0 := F0 - W_ / 2; F1 := F1 + W_ / 2;
    A := Trunc(F0); B_ := Trunc(F1);
    for X := A to B_ do
    begin
      Cov := Min(F1, X + 1) - Max(F0, X);
      if Cov > 0.02 then C.Fill(X, Y, 1, 1, WithAlpha(Col, Round(Min(Cov, 1) * 255)));
    end;
  end;
end;

procedure TApp.DrawGitTabs(const R: TRect);
var
  X, W_: Integer;
  Pt_: TGitPart;
  Q: TRect;
  L: AnsiString;

  { something that narrows the history, to be taken off }
  procedure Chip(Ic: TIcon; const S_: AnsiString; K: Word; M: Byte);
  var
    N: Integer;
  begin
    N := Round(Min(TW(faSemi, fs, S_), D(240))) + D(42);
    if X + N > R.X + R.W - D(110) then Exit;
    Q := RectOf(X, R.Y, N, R.H);
    C.Round(Q.X, Q.Y, Q.W, Q.H, R.H / 2, WithAlpha(T.Mark, 40));
    C.Icon(Ic, Q.X + D(10), Q.Y + (Q.H - D(16)) div 2, D(16), T.Mark);
    Txt(faSemi, fs, Q.X + D(31), Q.Y + D(20), FitText(faSemi, fs * S, S_, N - D(40), fitMiddle), T.Mark);
    Hit(Q, hkKey, K, M);
    Inc(X, N + D(6));
  end;

begin
  X := R.X;
  for Pt_ := Low(TGitPart) to High(TGitPart) do
  begin
    L := GitTitle(Pt_);
    if (R.W < D(560)) and (Pt_ <> Gt.Part) then L := '';
    W_ := D(34);
    if L <> '' then Inc(W_, Round(TW(faSemi, fs, L)) + D(12));
    Q := RectOf(X, R.Y, W_, R.H);
    if Pt_ = Gt.Part then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Raised); C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Faint) end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), WithAlpha(T.Text, 18));
    if Pt_ = Gt.Part then C.Icon(GtIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text)
    else C.Icon(GtIcons[Pt_], Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Dim);
    if L <> '' then
      if Pt_ = Gt.Part then Txt(faSemi, fs, Q.X + D(33), Q.Y + D(20), L, T.Text) else Txt(faSans, fs, Q.X + D(33), Q.Y + D(20), L, T.Dim);
    Hit(Q, hkSide, Ord(Pt_), 0);
    Inc(X, W_ + D(4));
  end;
  Inc(X, D(8));
  if Gt.Part = gpHistory then
  begin
    if Gt.OnlyPath <> '' then Chip(icDoc, Gt.OnlyPath, kkBack, kmCtrl);
    if Gt.Find <> '' then Chip(icSearch, Gt.Find, kkF7, 0);
    if Gt.Ref = '*' then Chip(icBranch, 'All branches', Ord('L'), kmCtrl);
  end;
  case Gt.Part of
    gpChanges: L := 'Commit';
    gpHistory: L := 'Find';
  else L := 'New';
  end;
  W_ := Round(TW(faSemi, fs, L)) + D(44);
  Q := RectOf(R.X + R.W - W_, R.Y, W_, R.H);
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Raised);
  C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Faint);
  case Gt.Part of
    gpChanges: begin C.Icon(icCheck, Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text); Hit(Q, hkKey, kkF2, 0) end;
    gpHistory: begin C.Icon(icSearch, Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text); Hit(Q, hkKey, kkF7, 0) end;
  else begin C.Icon(icPlus, Q.X + D(9), Q.Y + (Q.H - D(16)) div 2, D(16), T.Text); Hit(Q, hkKey, Ord('N'), kmCtrl) end;
  end;
  Txt(faSemi, fs, Q.X + D(31), Q.Y + D(20), L, T.Text);
end;

function TApp.GitRowH(I: Integer): Integer;
begin
  if Gt.Rows[I].Kind = gkHead then Result := D(36) else Result := D(30);
end;

procedure TApp.DrawGitList(const R: TRect; Active: Boolean);
var
  I, J, K, X, Y, YB, All, Gr, Pt_, W_, N: Integer;
  Q: TRect;
  Fg, Sub_, Ink: TColor;
  L, S_: AnsiString;
  YAt: array of Integer;
begin
  DayPanel(R, Active);
  Hit(R, hkMail, -1, 0);
  Y := R.Y + D(6); YB := R.Y + R.H - D(6);
  with Gt do
  begin
    if Top > High(Rows) then Top := Max(High(Rows), 0);
    I := Cur;
    if (I > 0) and (I <= High(Rows)) and (Rows[I - 1].Kind = gkHead) then Dec(I);
    if I < Top then Top := I;
    if Cur - Top > 400 then Top := Cur - 100;
    repeat
      All := 0;
      for I := Top to Min(Cur, High(Rows)) do Inc(All, GitRowH(I));
      if (All <= YB - Y) or (Top >= Cur) then Break;
      Inc(Top);
    until False;
    { nothing is left empty below while there is more above }
    while Top > 0 do
    begin
      All := GitRowH(Top - 1);
      I := Top;
      while (I <= High(Rows)) and (All <= YB - Y) do begin Inc(All, GitRowH(I)); Inc(I) end;
      if All > YB - Y then Break;
      Dec(Top);
    end;
  end;
  GtRows := 0;
  Gr := 0;
  if (Gt.Part = gpHistory) and (Gt.Lanes > 0) then Gr := Min(Gt.Lanes, 10) * D(14) + D(8);
  C.Clip(RectOf(R.X, Y, R.W, YB - Y));
  YAt := nil;
  for I := Gt.Top to High(Gt.Rows) do
  begin
    if Y >= YB then Break;
    SetLength(YAt, Length(YAt) + 1); YAt[High(YAt)] := Y;
    N := GitRowH(I);
    Q := RectOf(R.X + D(8) + Gr, Y, R.W - D(22) - Gr, N - D(2));
    Inc(Y, N);
    if Y <= YB then Inc(GtRows);
    with Gt.Rows[I] do
    begin
      if Kind = gkHead then
      begin
        X := Q.X + D(8);
        W_ := Round(Txt(faSemi, fs + 0.5, X, Q.Y + D(25), Title, T.Text));
        if Gt.Part = gpChanges then begin L := IntToStr(Gt.Count(Group)); Inc(W_, D(8) + Round(Txt(faSans, fsS + 0.5, X + W_ + D(8), Q.Y + D(25), L, T.Dim))) end;
        if (Sub <> '') and (Q.W - W_ > D(200)) then Txt(faSans, fsS + 0.5, X + W_ + D(12), Q.Y + D(25), Sub, T.Faint);
        Continue;
      end;
      Fg := T.Text; Sub_ := T.Dim; Ink := T.Dim;
      if I = Gt.Cur then
        if Active then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end
        else C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(6), S, T.Faint)
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
      Hit(Q, hkMail, I, 0);
      X := Q.X + D(8);
      Pt_ := Q.X + Q.W - D(10);
      K := Q.Y + D(19);
      case Kind of
        gkFile:
          begin
            if (I = Gt.Cur) and Active then Ink := T.OnAccent else Ink := GitInk(Letter);
            { the box says whether it goes into the commit }
            if Group = 'c' then C.Icon(icWarn, X, Q.Y + D(5), D(18), Ink)
            else if Group = 's' then C.Icon(icTicked, X, Q.Y + D(5), D(18), Ink) else C.Icon(icBox, X, Q.Y + D(5), D(18), Ink);
            Hit(RectOf(X - D(4), Q.Y, D(26), Q.H), hkMail, I, 1);
            Inc(X, D(28));
            Txt(faMono, fs - 1, X, K, Letter, Ink);
            Inc(X, D(18));
            W_ := Pt_ - X;
            J := Round(Txt(faSans, fs, X, K, FitText(faSans, fs * S, Title, W_, fitMiddle), Fg)) + D(12);
            if (Letter = 'D') then C.Fill(X, K - D(5), J - D(12), D(1), Fg);
            if (Sub <> '') and (W_ - J > D(40)) then Txt(faSans, fsS + 0.5, X + J, K, FitText(faSans, (fsS + 0.5) * S, Sub, W_ - J, fitMiddle), Sub_);
          end;
        gkCommit:
          begin
            Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, K, GitWhen(Time), Sub_, True)) + D(12));
            if R.W > D(520) then
            begin
              L := FitText(faSans, (fsS + 0.5) * S, Sub, D(110), fitEnd);
              Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, K, L, Sub_)) + D(12));
            end;
            { its branches and tags }
            S_ := Names;
            while S_ <> '' do
            begin
              J := Pos(' ', S_); if J = 0 then J := Length(S_) + 1;
              L := Copy(S_, 1, J - 1); System.Delete(S_, 1, J);
              Ink := T.Good;
              if L[1] = '#' then begin System.Delete(L, 1, 1); Ink := T.Archive end else if Pos('/', L) > 0 then Ink := T.Folder;
              L := FitText(faSemi, (fsS - 0.5) * S, L, D(130), fitMiddle);
              W_ := Round(TW(faSemi, fsS - 0.5, L)) + D(14);
              if X + W_ > Pt_ - D(80) then Break;
              if (I = Gt.Cur) and Active then begin C.Frame(X, Q.Y + D(5), W_, D(18), D(9), S, T.OnAccent); Txt(faSemi, fsS - 0.5, X + D(7), Q.Y + D(18), L, T.OnAccent) end
              else begin C.Round(X, Q.Y + D(5), W_, D(18), D(9), WithAlpha(Ink, 45)); Txt(faSemi, fsS - 0.5, X + D(7), Q.Y + D(18), L, Ink) end;
              Inc(X, W_ + D(6));
            end;
            L := Title; if L = '' then L := 'No words';
            Txt(faSans, fs, X, K, FitText(faSans, fs * S, L, Pt_ - X, fitEnd), Fg);
          end;
      else begin
          if (I = Gt.Cur) and Active then Ink := T.OnAccent else if Here then Ink := T.Good;
          if Kind = gkTag then C.Icon(icStar, X, Q.Y + D(5), D(18), Ink) else if Kind = gkStash then C.Icon(icArchive, X, Q.Y + D(5), D(18), Ink)
          else if Here then C.Icon(icCheck, X, Q.Y + D(5), D(18), Ink) else C.Icon(icBranch, X, Q.Y + D(5), D(18), Ink);
          Inc(X, D(28));
          Dec(Pt_, Round(TxtR(faSans, fsS + 0.5, Pt_, K, GitWhen(Time), Sub_, True)) + D(12));
          L := '';
          if Ahead > 0 then L := '+' + IntToStr(Ahead);
          if Behind > 0 then L := Trim(L + ' -' + IntToStr(Behind));
          if L <> '' then Dec(Pt_, Round(TxtR(faSemi, fsS + 0.5, Pt_, K, L, Sub_, True)) + D(12));
          W_ := Pt_ - X;
          if Here then J := Round(Txt(faSemi, fs, X, K, FitText(faSemi, fs * S, Title, W_, fitMiddle), Fg)) + D(14)
          else J := Round(Txt(faSans, fs, X, K, FitText(faSans, fs * S, Title, W_, fitMiddle), Fg)) + D(14);
          if (Sub <> '') and (W_ - J > D(60)) then Txt(faSans, fsS + 0.5, X + J, K, FitText(faSans, (fsS + 0.5) * S, Sub, W_ - J, fitEnd), Sub_);
        end;
      end;
    end;
  end;
  { the picture of the history, over the rows }
  if Gr > 0 then
  begin
    for I := Max(Gt.Top - 1, 0) to Min(Gt.Top + High(YAt), High(Gt.Rows)) do
    begin
      if I < Gt.Top then Y := R.Y + D(6) - D(16) else Y := YAt[I - Gt.Top] + D(14);
      for J := 0 to High(Gt.Rows[I].Ways) do
        with Gt.Rows[I].Ways[J] do
        begin
          if Ends then Continue;
          K := B;
          { what comes to an end in the next row goes to its place there }
          if I < High(Gt.Rows) then for N := 0 to High(Gt.Rows[I + 1].Ways) do if Gt.Rows[I + 1].Ways[N].Ends and (Gt.Rows[I + 1].Ways[N].A = B) then K := Gt.Rows[I + 1].Ways[N].B;
          if (A > 9) and (K > 9) then Continue;
          N := B; if A > N then N := A;
          GitWay(R.X + D(16) + Min(A, 10) * D(14), Y, R.X + D(16) + Min(K, 10) * D(14), Y + D(30), GitLane(N));
        end;
    end;
    for I := Gt.Top to Min(Gt.Top + High(YAt), High(Gt.Rows)) do
    begin
      if Gt.Rows[I].Col > 9 then Continue;
      X := R.X + D(16) + Gt.Rows[I].Col * D(14); Y := YAt[I - Gt.Top] + D(14);
      N := D(9); if Gt.Rows[I].Merge then N := D(7);
      if Gt.Rows[I].Here then
      begin
        C.Round(X - D(6.5), Y - D(6.5), D(13), D(13), D(6.5), T.Panel);
        C.Frame(X - D(6.5), Y - D(6.5), D(13), D(13), D(6.5), 2 * S, GitLane(Gt.Rows[I].Col));
        N := D(5);
      end;
      C.Round(X - N div 2, Y - N div 2, N, N, N / 2, GitLane(Gt.Rows[I].Col));
    end;
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), Gt.Top, Max(GtRows, 1), Length(Gt.Rows), Active);
  if (Gt.Rows <> nil) or not Gt.Loaded then Exit;
  L := '';
  if Gt.NoRepo then L := 'This folder is no repository'
  else case Gt.Part of
    gpChanges:
      begin
        L := 'Nothing has changed since the last commit';
        if Gt.Head = '' then L := 'There is no commit yet, and no file';
        if Gt.Ahead > 0 then L := L + '. F6 sends ' + Plural(Gt.Ahead, 'commit', 'commits') + ' to the server';
        if Gt.State <> '' then L := L + '. F2 ends what has begun with a commit';
      end;
    gpHistory: if Gt.Find <> '' then L := 'No commit has ' + Gt.Find else L := 'There is no commit yet';
  else L := 'There is no branch yet. The first commit makes one';
  end;
  Words_(R.X + D(24), R.Y + D(40), R.W - D(48), L, T.Dim);
end;

{ All that is known of the row under the cursor }
procedure TApp.DrawGitPane(const Z: TRect; Active: Boolean);
var
  I, X, Y, LH, Cell, Gut, Cols, W_, J: Integer;
  Q: TRect;
  Tint, Fg, Sub_: TColor;
  Num: AnsiString;
  Diff, Who: Boolean;
  Blk: array[0..1] of Boolean;
  At_: array[0..1] of Integer;
  Sp: TSpans;
begin
  DayPanel(Z, Active);
  Hit(Z, hkFile, -1, 0);
  Cell := MonoCell(fs * S);
  Gt.PWide := Round((Z.W - D(44)) / Max(TW(faSans, fs, 'nnnnnnnnnn') / 10, 1));
  LH := D(20);
  GtPRows := Max((Z.H - D(12)) div LH, 1);
  if Gt.PCur < Gt.PTop then Gt.PTop := Gt.PCur;
  if Gt.PCur >= Gt.PTop + GtPRows then Gt.PTop := Gt.PCur - GtPRows + 1;
  Gt.PTop := Max(Min(Gt.PTop, Length(Gt.Pane) - GtPRows), 0);
  if Gt.Pane = nil then Exit;
  Diff := False; Who := Gt.Pane[0].Kind = glWho;
  for I := 0 to Min(High(Gt.Pane), 5) do if Gt.Pane[I].Kind in [glSame, glOld, glNew, glGap] then Diff := True;
  Gut := 0;
  if Diff then Gut := 10 * Cell;
  if Who then Gut := D(168) + 5 * Cell;
  Cols := Max((Z.W - D(24) - Gut) div Cell, 1);
  Blk[0] := False; Blk[1] := False; At_[0] := -1; At_[1] := -1;
  C.Clip(RectOf(Z.X, Z.Y + D(4), Z.W, Z.H - D(8)));
  X := Z.X + D(12);
  for I := Gt.PTop to Min(Gt.PTop + GtPRows, High(Gt.Pane)) do
    with Gt.Pane[I] do
    begin
      Y := Z.Y + D(6) + (I - Gt.PTop) * LH;
      Q := RectOf(Z.X + D(4), Y, Z.W - D(18), LH);
      Fg := T.Text; Sub_ := T.Dim;
      Hit(Q, hkFile, I, 0);
      case Kind of
        glSame, glOld, glNew:
          begin
            Tint := 0;
            if Kind = glOld then Tint := T.Bad else if Kind = glNew then Tint := T.Good;
            if Tint <> 0 then C.Fill(Z.X + D(2), Y, Z.W - D(4), LH, WithAlpha(Tint, 30));
            if Active and (I = Gt.PCur) then C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(4), S, T.Accent);
            if L > 0 then begin Str(L, Num); TxtR(faMono, fs - 1.5, X + 4 * Cell, Y + D(14.5), Num, T.Faint) end;
            if R > 0 then begin Str(R, Num); TxtR(faMono, fs - 1.5, X + 9 * Cell, Y + D(14.5), Num, T.Faint) end;
            if Gt.Cmp = nil then Sp := nil
            else if Kind = glOld then Sp := LineSpans(Gt.Cmp.Doc[0], L - 1, Blk[0], At_[0]) else Sp := LineSpans(Gt.Cmp.Doc[1], R - 1, Blk[1], At_[1]);
            DiffLine(X + Gut, Y, 0, Cols, Text, Sp, Parts, Tint);
          end;
        glGap:
          begin
            C.Fill(Self.PaneX(Q), Y + LH div 2, Q.W - D(16), D(1), T.Line);
            Num := ' ' + Plural(Plus, 'equal line', 'equal lines') + ' ';
            W_ := Round(TW(faSans, fsS, Num));
            C.Fill(X + Gut, Y, W_, LH, T.Panel);
            Txt(faSans, fsS, X + Gut, Y + D(14), Num, T.Faint);
          end;
        glWho:
          begin
            if Active and (I = Gt.PCur) then C.Fill(Q.X, Q.Y, Q.W, Q.H, WithAlpha(T.Accent, 40));
            if (Plus = 1) and (I > Gt.PTop) then C.Fill(Q.X + D(6), Y, Q.W - D(10), D(1), T.Line);
            if Sub <> '' then
            begin
              W_ := Round(TxtR(faSans, fsS, X + D(156), Y + D(14), Sub, T.Dim, True));
              Txt(faSans, fsS, X, Y + D(14), FitText(faSans, fsS * S, Old, D(150) - W_, fitEnd), T.Text);
            end;
            Str(R, Num);
            TxtR(faMono, fs - 1.5, X + Gut - Cell, Y + D(14.5), Num, T.Faint);
            DrawCode(X + Gut, Y + D(14.5), 0, Cols, Text, nil, T.Text);
          end;
        glFile, glCommit:
          begin
            if Active and (I = Gt.PCur) then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(5), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end
            else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(5), WithAlpha(T.Text, 14));
            J := Q.X + Q.W - D(8);
            if Kind = glCommit then
            begin
              Dec(J, Round(TxtR(faSans, fsS, J, Y + D(14), Sub, Sub_, True)) + D(10));
              Txt(faSans, fs, X, Y + D(14.5), FitText(faSans, fs * S, Text, J - X, fitEnd), Fg);
            end
            else begin
              Tint := Fg;
              if not Active or (I <> Gt.PCur) then Tint := T.Bad;
              if Minus > 0 then Dec(J, Round(TxtR(faSemi, fsS, J, Y + D(14), '-' + IntToStr(Minus), Tint, True)) + D(8));
              if not Active or (I <> Gt.PCur) then Tint := T.Good;
              if Plus > 0 then Dec(J, Round(TxtR(faSemi, fsS, J, Y + D(14), '+' + IntToStr(Plus), Tint, True)) + D(8));
              if not Active or (I <> Gt.PCur) then Tint := GitInk(Letter);
              Txt(faMono, fs - 1, X, Y + D(14.5), Letter, Tint);
              W_ := Round(Txt(faSans, fs, X + D(18), Y + D(14.5), FitText(faSans, fs * S, Text, J - X - D(18), fitMiddle), Fg));
              if (Sub <> '') and (J - X - W_ > D(90)) then Txt(faSans, fsS, X + W_ + D(30), Y + D(14), FitText(faSans, fsS * S, Sub, J - X - W_ - D(36), fitMiddle), Sub_);
            end;
          end;
        glTitle: Txt(faSemi, fs + 1.5, X, Y + D(15), FitText(faSemi, (fs + 1.5) * S, Text, Q.W - D(16), fitEnd), T.Text);
        glDim: Txt(faSans, fs, X, Y + D(14.5), FitText(faSans, fs * S, Text, Q.W - D(16), fitEnd), T.Dim);
      else Txt(faSans, fs, X, Y + D(14.5), FitText(faSans, fs * S, Text, Q.W - D(16), fitEnd), T.Text);
      end;
    end;
  C.NoClip;
  DrawTrack(Z.X + Z.W - D(10), Z.Y + D(8), Z.H - D(16), Gt.PTop, GtPRows, Length(Gt.Pane), Active);
end;

function TApp.PaneX(const Q: TRect): Integer;
begin
  Result := Q.X + D(8);
end;

procedure TApp.DrawGit;
var
  Y, H_, W_: Integer;
  Info, Name: AnsiString;
begin
  Info := Gt.Progress;
  if Info = '' then Info := Gt.Summary;
  Name := Gt.Root; if Name = '' then Name := Gt.Folder;
  DrawDocHead(icBranch, NameOf(Name), Info, T.Accent);
  DrawGitTabs(RectOf(D(12), D(42), C.W - D(24), D(30)));
  Y := D(80);
  H_ := C.H - Y - D(52);
  if Msg <> '' then Dec(H_, D(32));
  if C.W < D(860) then
  begin
    if Gt.InPane then DrawGitPane(RectOf(D(12), Y, C.W - D(24), H_), True) else DrawGitList(RectOf(D(12), Y, C.W - D(24), H_), True);
  end
  else begin
    if Gt.Part = gpHistory then W_ := Round((C.W - D(32)) * 0.55) else W_ := Round((C.W - D(32)) * 0.42);
    DrawGitList(RectOf(D(12), Y, W_, H_), not Gt.InPane);
    DrawGitPane(RectOf(D(20) + W_, Y, C.W - D(32) - W_, H_), Gt.InPane);
  end;
  if Msg <> '' then DrawShell(Y + H_ + D(5));
  if C.W < D(760) then
    case Gt.Part of
      gpChanges: BarCells(['Esc', 'Space', 'F2', 'F6', 'F9'], ['Close', 'Stage', 'Commit', 'Push', 'More']);
      gpHistory: BarCells(['Esc', 'Tab', 'Right', 'F7', 'F9'], ['Close', 'Next', 'Look at it', 'Find', 'More']);
    else BarCells(['Esc', 'Tab', 'Enter', 'F8', 'F9'], ['Close', 'Next', 'Switch', 'Delete', 'More']);
    end
  else
    case Gt.Part of
      gpChanges:
        if Gt.InPane then BarCells(['Esc', 'Left', 'Space', 'Enter', 'F8', 'F2', 'F9'], ['Back', 'Files', 'Stage this part', 'Compare', 'Discard it', 'Commit', 'More'])
        else BarCells(['Esc', 'Tab', 'Space', 'Enter', 'F2', 'F4', 'F5', 'F6', 'F8', 'F9'], ['Close', 'History', 'Stage', 'Compare', 'Commit', 'Edit', 'Pull', 'Push', 'Discard', 'More']);
      gpHistory:
        if Gt.InPane then BarCells(['Esc', 'Left', 'Enter', 'Ctrl+H', 'Ctrl+B', 'F9'], ['Back', 'Commits', 'Compare', 'Its history', 'Who wrote it', 'More'])
        else BarCells(['Esc', 'Tab', 'Enter', 'F5', 'F6', 'F7', 'Ctrl+N', 'Ctrl+T', 'F9'], ['Close', 'Branches', 'Look at it', 'Pull', 'Push', 'Find', 'Branch', 'Tag', 'More']);
    else BarCells(['Esc', 'Tab', 'Enter', 'F2', 'F5', 'F6', 'F8', 'Ctrl+N', 'F9'], ['Close', 'Changes', 'Switch', 'Rename', 'Pull', 'Push', 'Delete', 'New', 'More']);
    end;
end;

{ ---- what can be done ---- }

procedure TApp.OpenGitMenu;
var
  A: TGitAct;
begin
  GtMenu := nil;
  for A := Succ(acNone) to High(TGitAct) do
    if Gt.ActTitle(A) <> '' then begin SetLength(GtMenu, Length(GtMenu) + 1); GtMenu[High(GtMenu)] := A end;
  if GtMenu = nil then Exit;
  Ov := ovGitMenu; List := 0; ListTop := 0;
end;

procedure TApp.DrawGitMenu;
var
  I, N, W_, Y, X: Integer;
  R, Q: TRect;
  Fg, Sub_: TColor;
  A: TGitAct;
begin
  W_ := D(300);
  for I := 0 to High(GtMenu) do W_ := Max(W_, Round(TW(faSans, fs, Gt.ActTitle(GtMenu[I]))) + D(150));
  N := Min(Length(GtMenu), Max((C.H - D(110)) div D(28), 3));
  ListRows := N;
  if List < ListTop then ListTop := List;
  if List >= ListTop + N then ListTop := List - N + 1;
  R := Sheet(W_, N * D(28) + D(24), 0.4);
  Y := R.Y + D(12);
  for I := ListTop to ListTop + N - 1 do
  begin
    A := GtMenu[I];
    Q := RectOf(R.X + D(8), Y, R.W - D(16), D(28));
    if Hot(Q) then List := I;
    Fg := T.Text; Sub_ := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end;
    X := Q.X + D(14);
    Txt(faSans, fs, X, Q.Y + D(19), Gt.ActTitle(A), Fg);
    TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(14), Q.Y + D(18.5), KeyText(GitKeys[A].K, GitKeys[A].M), Sub_);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(28));
  end;
end;

function TApp.GitMenuKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if ListKey(K, Length(GtMenu)) then Exit;
  case K of
    kkEsc, kkF10, kkF9: Ov := ovNone;
    kkEnter: begin Ov := ovNone; if (List >= 0) and (List <= High(GtMenu)) then GitDo(GtMenu[List]) end;
  end;
end;

procedure TApp.GitDo(A: TGitAct);
var
  X: AnsiString;
begin
  if not (A in [acFind, acUndo]) and (Gt.ActTitle(A) = '') then Exit;
  case A of
    acStage:
      begin
        X := Gt.FileHere;
        { the marks of a conflict are still in it }
        if Gt.HasMarks then
        begin
          Confirm(cfGitSolved, 'Is the conflict in ' + NameOf(X) + ' solved?', ['The file still has the lines <<<<<<< and >>>>>>> that git has put there.'], ['It is solved', 'Edit it', 'Cancel'], False);
          Btn := 1;
        end
        else Gt.Toggle;
      end;
    acStageAll: Gt.ToggleAll;
    acCommit: OpenCommit;
    acCompare: Gt.Compare;
    acView: begin X := Gt.FileHere; if X <> '' then begin GoHome; OpenFile(X, cmView); Settle end end;
    acEdit: Gt.EditIt;
    acDiscard:
      if Gt.CanDiscard(X) then
        if (Gt.Rows[Gt.Cur].Group = 'n') or Gt.InPane then Gt.Discard
        else Confirm(cfGitDiscard, 'Discard the changes to ' + X + '?', ['The file becomes what it was. ' + KeyName('Ctrl+Z') + ' brings the changes back while this page is open.'], ['Discard', 'Cancel'], False);
    acUndo: Gt.UndoDiscard;
    acOurs: Gt.TakeSide(True);
    acTheirs: Gt.TakeSide(False);
    acSwitch: Gt.Switch(Gt.Rows[Gt.Cur].Title);
    acMerge: Gt.Merge;
    acUnstash: Gt.Unstash;
    acBranch: Ask(prGitBranch, Gt.ActTitle(A), 'Its name. What you have changed comes along', 'Make', '');
    acTag: Ask(prGitTag, 'Tag ' + Copy(Gt.CommitHere, 1, 8), 'Such as v1.0', 'Tag', '');
    acRename: Ask(prGitRename, 'Rename ' + Gt.Rows[Gt.Cur].Title, 'On a server it keeps its old name', 'Rename', Gt.Rows[Gt.Cur].Title);
    acDrop:
      if Gt.Rows[Gt.Cur].Kind = gkStash then
      begin
        Confirm(cfGitDrop, 'Throw away ' + Gt.Rows[Gt.Cur].Title + '?', ['What was put away cannot be brought back then.'], ['Throw away', 'Cancel'], True);
        Btn := 1;
      end
      else Confirm(cfGitDrop, 'Delete ' + Gt.Rows[Gt.Cur].Title + '?', ['Only the name goes, here and not on a server.'], ['Delete', 'Cancel'], False);
    acPick: Gt.Pick;
    acRevert: Gt.Revert;
    acHistory:
      if Gt.Part = gpChanges then Gt.HistoryOf(Gt.FileOfRow(Gt.Cur)) else Gt.HistoryOf(JoinPath(Gt.Root, Gt.Pane[Gt.PCur].Path));
    acBlame: Gt.WhoWrote;
    acFind: Ask(prGitFind, 'Find in the history', 'Words of a commit, a name, or the number of a commit', 'Find', Gt.Find);
    acAll: begin if Gt.Ref = '*' then Gt.Ref := '' else Gt.Ref := '*'; Gt.Refresh_ end;
    acCopyId: begin ClipPut(Gt.CommitHere); Say('Copied ' + Copy(Gt.CommitHere, 1, 12)) end;
    acPull: Gt.Pull;
    acPush: Gt.Push;
    acFetch: Gt.Fetch;
    acStash: Ask(prGitStash, 'Put all changes away', 'What are they? It may stay empty', 'Put away', '');
    acAbort:
      begin
        Confirm(cfGitAbort, Gt.ActTitle(acAbort) + '?', ['The files become what they were before it began. What you have solved is lost.'], ['Give up', 'Go on'], True);
        Btn := 1;
      end;
  end;
end;

{ ---- keys and mouse ---- }

function TApp.GitKey(K: Word; M: Byte): Boolean;
var
  A: TGitAct;
begin
  Result := True;
  if Msg <> '' then
  begin
    Msg := ''; MsgBad := False;
    if (K = kkEsc) and (M = 0) then Exit;
  end;
  case Gt.Key(K, M, GtRows, GtPRows, A) of
    gyNo: Result := False;
    gyAct: GitDo(A);
    gyMenu: OpenGitMenu;
    gyClose: CloseGit;
  end;
end;

procedure TApp.GitTyped(const Str: AnsiString);
begin
  Gt.Typed(Str);
end;

procedure TApp.GitPress(const H: THit; const E: TEvent);
begin
  case H.Kind of
    hkSide: Gt.Go(TGitPart(H.A));
    hkMail:
      begin
        Gt.InPane := False;
        if H.A < 0 then Exit;
        Gt.GoRow(H.A);
        if E.Button = 2 then OpenGitMenu
        else if H.B = 1 then GitDo(acStage) else if E.Clicks = 2 then GitKey(kkEnter, 0);
      end;
    hkFile:
      if Gt.Pane <> nil then
      begin
        Gt.InPane := True;
        if H.A < 0 then Exit;
        Gt.PCur := H.A;
        if E.Button = 2 then OpenGitMenu else if E.Clicks = 2 then GitKey(kkEnter, 0);
      end;
  end;
end;

procedure TApp.GitWheel(N: Integer);
var
  I: Integer;
begin
  { what is under the mouse }
  for I := NHits - 1 downto 0 do
    if (Hits[I].Kind in [hkMail, hkFile]) and (Hits[I].A < 0) and InRect(Hits[I].R, MX, MY) then
    begin
      if Hits[I].Kind = hkFile then
      begin
        Gt.PTop := Max(Min(Gt.PTop + N, Length(Gt.Pane) - GtPRows), 0);
        Gt.PCur := Max(Min(Gt.PCur, Gt.PTop + GtPRows - 1), Gt.PTop);
      end
      else Gt.Step(N);
      Exit;
    end;
end;

procedure TApp.GitPrompt(const X: AnsiString; out Why: AnsiString);
var
  N: AnsiString;
begin
  Why := '';
  N := Trim(X);
  case PrKind of
    prGitAsk: begin Gt.Tell(X); Exit end;
    prGitBranch: if N = '' then Why := 'Type a name first.' else Gt.NewBranch(GitName(N));
    prGitTag: if N = '' then Why := 'Type a name first.' else Gt.NewTag(GitName(N));
    prGitRename: if N = '' then Why := 'Type a name first.' else if N <> Gt.Rows[Gt.Cur].Title then Gt.RenameTo(GitName(N));
    prGitFind: begin if Gt.Part <> gpHistory then begin Gt.Find := ''; Gt.Go(gpHistory) end; Gt.Narrow(N) end;
    prGitStash: Gt.Stash(N);
    prGitRemote: if N = '' then Why := 'Type its address first.' else Gt.SetRemote(N);
    prGitWho:
      if N = '' then Why := 'Type your name first.'
      else begin GtName := N; Ask(prGitWhoMail, 'Your mail address', 'It is written into every commit, where everybody sees it who gets the repository', 'OK', Gt.UserMail) end;
    prGitWhoMail: if Pos('@', N) < 2 then Why := 'This is no mail address.' else Gt.SetWho(GtName, N);
    prGitClone:
      begin
        if N = '' then begin Why := 'Type its address first.'; Exit end;
        CloneTo(N);
      end;
  end;
end;

{ A repository of a server, into a new folder of the panel }
procedure TApp.CloneTo(const Url: AnsiString);
var
  F, Dir: AnsiString;
begin
  F := GitCloneName(Url);
  if (Screen = scGit) and (Gt <> nil) and Gt.NoRepo then Dir := Gt.Folder else Dir := LocalDir(P[Act].Path);
  if Screen = scGit then CloseGit;
  Dir := JoinPath(Dir, F);
  if Exists(Dir) then begin Say(F + ' is there already', True); Exit end;
  GoHome;
  Screen := scGit;
  Gt := TGit.Create(Dir);
  Gt.CloneFrom(Url);
  Settle;
end;

procedure TApp.GitConfirm(K: TConfirm; B: Integer);
var
  F: AnsiString;
begin
  case K of
    cfGitAsk: if B = 0 then Gt.Tell('yes') else Gt.Stop_;
    cfGitDiscard: if B = 0 then Gt.Discard;
    cfGitDrop: if B = 0 then Gt.Drop(False);
    cfGitAnyway: if B = 0 then Gt.Drop(True);
    cfGitAbort: if B = 0 then Gt.Abort_;
    cfGitSolved: if B = 0 then Gt.Toggle else if B = 1 then begin F := Gt.FileHere; GoHome; OpenFile(F, cmEdit); Settle end;
    cfGitInit:
      case B of
        0: Gt.Init;
        1: Ask(prGitClone, 'Copy a repository from a server', 'Its address, https://... or git@... It gets a folder of its own here', 'Copy', '');
      else CloseGit;
      end;
  end;
end;

{ ---- the form for a commit ---- }

procedure TApp.OpenCommit;
begin
  if (Gt.Rows = nil) and (Gt.State = '') then begin Say('Nothing has changed since the last commit'); Exit end;
  if Gt.Count('c') > 0 then begin Say('First solve the conflicts', True); Exit end;
  Ov := ovCommit;
  if CmDoc = nil then begin CmDoc := TDoc.Create; CmDoc.Eol := #10; CmDoc.Restore('') end;
  CmAt := 0; Btn := 0;
  CmErr := '';
  CmAmend := False;
  if (Trim(CmIn.Text) = '') and (Gt.State = 'merge') then CommitText('Merge');
end;

{ The first line, and the rest of it }
procedure TApp.CommitText(const Text: AnsiString);
var
  I: Integer;
  S_: AnsiString;
begin
  S_ := StringReplace(Text, #13, '', [rfReplaceAll]);
  I := Pos(#10, S_);
  if I = 0 then I := Length(S_) + 1;
  InputSet(CmIn, Copy(S_, 1, I - 1));
  CmIn.Anchor := CmIn.Caret;
  System.Delete(S_, 1, I);
  while (S_ <> '') and (S_[1] = #10) do System.Delete(S_, 1, 1);
  CmDoc.Restore(S_);
end;

procedure TApp.DrawCommit;
var
  R, F: TRect;
  Y, I, N, W_, LH: Integer;
  L: AnsiString;
begin
  R := Sheet(D(640), D(372), 0.36);
  C.Icon(icCheck, R.X + D(22), R.Y + D(19), D(22), T.Text);
  N := Gt.Count('s');
  if CmAmend then L := 'Change the last commit'
  else if N > 0 then L := 'Commit ' + Plural(N, 'staged file', 'staged files')
  else if Gt.State <> '' then L := 'Commit and end what has begun'
  else L := 'Commit all ' + Plural(Gt.Count('w'), 'changed file', 'changed files');
  if Gt.Branch <> '' then L := L + ' to ' + Gt.Branch;
  Txt(faSemi, 16, R.X + D(54), R.Y + D(36), FitText(faSemi, 16 * S, L, R.W - D(80), fitMiddle), T.Text);
  F := RectOf(R.X + D(20), R.Y + D(56), R.W - D(40), D(36));
  FieldIn(F, CmIn, 'What was changed, in one line', faSans, CmAt = 0, False);
  { so long is good to read everywhere }
  if ColOf(CmIn.Text, Length(CmIn.Text)) > 72 then TxtR(faSans, fsS, F.X + F.W - D(4), F.Y + F.H + D(13), IntToStr(ColOf(CmIn.Text, Length(CmIn.Text))) + ' letters. 72 are easy to read', T.Mark);
  Hit(F, hkField, 0, 0);
  F := RectOf(R.X + D(20), R.Y + D(110), R.W - D(40), D(150));
  C.Round(F.X, F.Y, F.W, F.H, R_(7), T.Panel);
  if CmAt = 1 then C.Frame(F.X, F.Y, F.W, F.H, R_(7), 1.5 * S, T.Accent) else C.Frame(F.X, F.Y, F.W, F.H, R_(7), S, T.Line);
  Hit(F, hkField, 1, 0);
  LH := D(20);
  CmRows := (F.H - D(14)) div LH;
  if CmDoc.CY < CmTop then CmTop := CmDoc.CY;
  if CmDoc.CY >= CmTop + CmRows then CmTop := CmDoc.CY - CmRows + 1;
  C.Clip(RectOf(F.X + D(8), F.Y + D(4), F.W - D(16), F.H - D(8)));
  if (CmDoc.Count = 1) and (CmDoc.Lines[0] = '') then Txt(faSans, fs + 0.5, F.X + D(11), F.Y + D(22), 'Why, and what else there is to know. It may stay empty', T.Faint);
  for I := CmTop to Min(CmTop + CmRows, CmDoc.Count - 1) do
  begin
    Y := F.Y + D(7) + (I - CmTop) * LH;
    DrawCode(F.X + D(11), Y + D(14.5), 0, 1000, CmDoc.Lines[I], nil, T.Text);
    if (CmAt = 1) and (I = CmDoc.CY) then C.Fill(F.X + D(10) + LineX(CmDoc.Lines[I], CmDoc.CX), Y + D(1), D(2), LH - D(2), T.Accent);
  end;
  C.NoClip;
  { together with the last one }
  if Gt.Head <> '' then
  begin
    F := RectOf(R.X + D(16), R.Y + D(270), D(330), D(30));
    if CmAt = 2 then C.Frame(F.X, F.Y, F.W, F.H, R_(6), 1.5 * S, T.Accent) else if Hot(F) then C.Round(F.X, F.Y, F.W, F.H, R_(6), WithAlpha(T.Text, 14));
    if CmAmend then C.Icon(icTicked, F.X + D(6), F.Y + D(6), D(18), T.Text) else C.Icon(icBox, F.X + D(6), F.Y + D(6), D(18), T.Dim);
    Txt(faSans, fs, F.X + D(32), F.Y + D(20), 'Put it into the last commit', T.Text);
    TxtR(faSans, fsS + 0.5, F.X + F.W - D(12), F.Y + D(20), KeyName('Alt+A'), T.Dim);
    Hit(F, hkField, 2, 0);
  end;
  W_ := R.Y + R.H - D(29);
  if CmErr <> '' then
  begin
    C.Icon(icWarn, R.X + D(20), W_ - D(13), D(16), T.Bad);
    Txt(faSans, fs, R.X + D(44), W_, FitText(faSans, fs * S, CmErr, R.W - D(270), fitEnd), T.Bad);
  end
  else if CmAmend and (Gt.Upstream <> '') and (Gt.Ahead = 0) then Txt(faSans, fs, R.X + D(22), W_, 'It is on the server already, so others may have it', T.Mark);
  I := Btn;
  if CmAt < 3 then I := 0;
  Buttons(RectOf(R.X + D(20), R.Y + R.H - D(50), R.W - D(40), D(32)), Lst(['Commit', 'Cancel']), I, False);
end;

procedure TApp.CommitAmend;
begin
  if Gt.Head = '' then Exit;
  CmAmend := not CmAmend;
  if CmAmend and (Trim(CmIn.Text) = '') then Gt.AskLast;
end;

function TApp.CommitKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;

  procedure Go(N: Integer);
  begin
    CmAt := (N + 5) mod 5;
    Btn := 0;
    if CmAt > 2 then Btn := CmAt - 3;
  end;

  procedure Done;
  var
    I: Integer;
  begin
    if Trim(CmIn.Text) = '' then begin CmErr := 'Say in the first line what was changed.'; CmAt := 0; Exit end;
    X := Trim(CmIn.Text);
    if (CmDoc.Count > 1) or (Trim(CmDoc.Lines[0]) <> '') then begin X := X + #10; for I := 0 to CmDoc.Count - 1 do X := X + #10 + CmDoc.Lines[I] end;
    Ov := ovNone;
    Gt.Commit(X, CmAmend);
    InputSet(CmIn, ''); CmDoc.Restore('');
  end;

begin
  Result := True;
  if (K = kkF2) or (M = kmCtrl) and ((K = kkEnter) or (K = Ord('S'))) then begin Done; Exit end;
  if (M = kmAlt) and (K = Ord('A')) then begin CommitAmend; Exit end;
  { what was typed is still there the next time }
  if K = kkEsc then begin Ov := ovNone; Exit end;
  if K = kkTab then begin if M = kmShift then Go(CmAt - 1) else Go(CmAt + 1); Exit end;
  { a click on a button }
  if (K = kkEnter) and MouseUsed and (CmAt < 3) and (M = 0) and (Btn = 1) then begin Btn := 0; Ov := ovNone; Exit end;
  if (K = kkEnter) and MouseUsed and (M = 0) and (CmAt <> 1) then begin Done; Exit end;
  CmErr := '';
  case CmAt of
    0:
      case K of
        kkEnter: Done;
        kkDown: Go(1);
        kkUp: ;
      else Result := InputKey(CmIn, K, M, @ClipGet, @ClipPut);
      end;
    1:
      if (K = kkUp) and (CmDoc.CY = 0) and (M = 0) then Go(0)
      else if (K = kkDown) and (CmDoc.CY = CmDoc.Count - 1) and (M = 0) then Go(2)
      else Result := CmDoc.Key(K, M, CmRows, @ClipGet, @ClipPut);
    2: case K of kkSpace, kkEnter: CommitAmend; kkUp: Go(1); kkDown: Go(3) end;
  else
    case K of
      kkEnter, kkSpace: if Btn = 1 then Ov := ovNone else Done;
      kkLeft: Go(3);
      kkRight: Go(4);
      kkUp: Go(2);
    end;
  end;
end;
