{ Tags (TMSU) and metadata (ExifTool). Included by dngapp.pas.

  Each tool has a lane: a queue whose head runs in the background, polled from
  Tick. A result is matched by path, never by position on screen, because the
  panels may have moved on while the tool was working. }

{ ---- background work ---- }

procedure TApp.Queue(Tl: TTool; K: TTaskKind; const Args, Files: TStrings_; const Dir: AnsiString);
var
  N: Integer;
begin
  { one refresh of a folder is enough, however often it was asked for }
  if K = tkPanel then
    for N := 1 to High(Lanes[Tl].Q) do
      if (Lanes[Tl].Q[N].Kind = K) and (Lanes[Tl].Q[N].Dir = Dir) and (Files <> nil) and
         (Lanes[Tl].Q[N].Files <> nil) and (Lanes[Tl].Q[N].Files[0] = Files[0]) then Exit;
  N := Length(Lanes[Tl].Q);
  SetLength(Lanes[Tl].Q, N + 1);
  Lanes[Tl].Q[N].Kind := K;
  Lanes[Tl].Q[N].Args := Args;
  Lanes[Tl].Q[N].Files := Files;
  Lanes[Tl].Q[N].Dir := Dir;
end;

function TApp.Waiting(Tl: TTool; K: TTaskKind): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(Lanes[Tl].Q) do if Lanes[Tl].Q[I].Kind = K then Exit(True);
end;

procedure TApp.LaneTick;
var
  Tl: TTool;
  Tk: TTask;
  Fin: TProc;
begin
  { moving quickly through files should not start a tool for each of them }
  if (PvAsk <> 0) and (NowMs - PvAsk > 160) then
  begin
    PvAsk := 0;
    if (Lanes[tlExif].Q <> nil) and (Lanes[tlExif].Q[0].Kind = tkPeek) and (Lanes[tlExif].Pr <> nil) then
      Lanes[tlExif].Pr.Kill_;
    Queue(tlExif, tkPeek, MetaReadArgs(Lst([PvPath])), Lst([PvPath]), ParentOf(PvPath));
  end;
  for Tl := tlTmsu to tlExif do
    with Lanes[Tl] do
    begin
      if Q = nil then Continue;
      if Pr = nil then
      begin
        Pr := TProc.Create;
        if not ToolStart(Pr, Tl, Q[0].Args, Q[0].Dir) then
        begin
          Pr.ExitCode := 127;
          Pr.Err_ := ToolName[Tl] + ' could not be started';
        end;
      end;
      if not Pr.Done then Continue;
      Tk := Q[0]; Fin := Pr;
      Delete(Q, 0, 1);
      Pr := nil;
      TaskDone(Tk, Fin);
      Fin.Free;
      Dirty := True;
    end;
end;

{ Splits a long file list so that no command line gets too long for Windows }
procedure TApp.QueueTags(K: TTaskKind; Mode: Integer; const Tags, Files: TStrings_; const Dir: AnsiString);
const
  Most = 24000;
var
  I, N: Integer;
  L, A: TStrings_;
begin
  L := nil; N := 0;
  for I := 0 to High(Files) do
  begin
    Push(L, Files[I]);
    Inc(N, Length(Files[I]) + 3);
    if (N < Most) and (I < High(Files)) then Continue;
    case Mode of
      0: A := TagListArgs(L, K = tkHave);
      1: A := TagArgs(True, Tags, L);
    else A := TagArgs(False, Tags, L);
    end;
    Queue(tlTmsu, K, A, L, Dir);
    L := nil; N := 0;
  end;
end;

{ Labels for a panel. Costs nothing where no tag database applies. }
procedure TApp.LoadTags(I: Integer);
var
  K: Integer;
  L: TStrings_;
begin
  if SpotDir(P[I].Path) or (TagRoot(P[I].Path) = '') or (ToolPath(tlTmsu) = '') then Exit;
  L := nil;
  for K := 0 to High(P[I].E) do
    if (P[I].E[K].Kind <> kUp) and (Length(L) < 3000) then Push(L, JoinPath(P[I].Path, P[I].E[K].Name));
  if L <> nil then QueueTags(tkPanel, 0, nil, L, P[I].Path);
end;

procedure TApp.TaskDone(const Tk: TTask; Pr: TProc);
var
  L: TTaggedList;
  M: TMetaFiles;
  I, J, K, At_: Integer;
  Why, S_: AnsiString;
begin
  Why := ToolError(Pr);
  case Tk.Kind of
    tkPanel:
      begin
        L := ParseTagged(Pr.Out_, Tk.Dir);
        for I := 0 to 1 do
        begin
          if P[I].Path <> Tk.Dir then Continue;
          At_ := 0;
          for J := 0 to High(L) do
          begin
            S_ := '';
            for K := 0 to High(L[J].Tags) do begin if K > 0 then S_ := S_ + #9; S_ := S_ + L[J].Tags[K] end;
            { both lists are in the same order, so the search continues where it stopped }
            for K := 0 to High(P[I].E) do
            begin
              if JoinPath(P[I].Path, P[I].E[At_].Name) = L[J].Path then begin P[I].E[At_].Tags := S_; Break end;
              At_ := (At_ + 1) mod Length(P[I].E);
            end;
          end;
        end;
      end;
    tkInit:
      if Why <> '' then Say('Cannot start a tag database: ' + Why, True)
      else begin
        Say('Tags now work in ' + Tk.Dir + ' and below');
        if (Ov = ovNone) and (P[Act].Path = Tk.Dir) then Exec(cmTags);
      end;
    tkHave:
      if Ov = ovTags then
      begin
        if Why <> '' then PrErr := Why;
        L := ParseTagged(Pr.Out_, Tk.Dir);
        for J := 0 to High(L) do
          for I := 0 to High(TgPer) do if TgPer[I].Path = L[J].Path then TgPer[I].Tags := L[J].Tags;
        FillTags('');
      end;
    tkAll:
      if Ov in [ovTags, ovByTag] then
      begin
        TgAll := ParseTagNames(Pr.Out_);
        if Ov = ovTags then FillTags('') else FillSug;
      end;
    tkChange:
      begin
        if Why <> '' then
        begin
          PrErr := Why;
          { what is on screen may be wrong now: ask again }
          if Ov = ovTags then ReadTags else Say(Why, True);
        end;
        if not Waiting(tlTmsu, tkChange) then
          for I := 0 to 1 do if (I = 0) or (P[1].Path <> P[0].Path) then LoadTags(I);
      end;
    tkQuery:
      if Ov = ovByTag then
      begin
        FindOn := False;
        PrErr := Why;
        Found := ParseFiles(Pr.Out_, Tk.Dir);
        TgShow := Why = '';
        List := 0; ListTop := 0;
        if not TgShow then FillSug;
      end;
    tkKeep:
      begin
        if Why <> '' then Say('The tags did not follow: ' + Why, True);
        if not Waiting(tlTmsu, tkKeep) then begin LoadTags(0); LoadTags(1) end;
      end;
    tkMeta:
      if (Ov in [ovMeta, ovPrompt, ovConfirm]) and (Tk.Files[0] = MtFiles[0]) and
         (Length(Tk.Files) = Length(MtFiles)) then
      begin
        MtBusy := False;
        if (Why <> '') and (MtErr = '') then MtErr := Why;
        MtRows := MergeMeta(ParseMeta(Pr.Out_));
        FillMeta;
      end;
    tkPeek:
      if Tk.Files[0] = PvPath then
      begin
        M := ParseMeta(Pr.Out_);
        PvMeta := nil;
        if M <> nil then PvMeta := M[0].Rows;
        { an unknown kind of file is better shown as bytes }
        for I := 0 to High(PvMeta) do
          if (PvMeta[I].Group = 'ExifTool') and (PvMeta[I].Name = 'Error') then begin PvMeta := nil; Break end;
        PvMetaOf := PvPath; PvMetaTime := PvTime;
      end;
    tkWrite:
      begin
        MtErr := Why;
        MtNote := '';
        if Why = '' then
        begin
          MtNote := ToolWarning(Pr);
          if MtNote = '' then
            if Tk.Args[0] = '-restore_original' then MtNote := 'Went back to the previous version'
            else MtNote := 'Saved. The previous version is kept as ' + NameOf(Tk.Files[0]) + '_original';
        end;
        PvMetaOf := '';
        Refresh;
        if Ov = ovMeta then ReadMeta
        else if Why <> '' then Say(Why, True) else Say(MtNote);
      end;
  end;
end;

{ Called with "from, to, from, to..." after anything was renamed or moved }
procedure TApp.TagsFollow(const Moved: TStrings_);
var
  I: Integer;
  L: TStrings_;
  Dir: AnsiString;
begin
  if Length(Moved) > 400 then
  begin
    if KeepTagsArgs(Moved[0], Moved[1], L, Dir) then
      Say('Too many files moved at once: their tags did not follow.', True);
    Exit;
  end;
  I := 0;
  while I < High(Moved) do
  begin
    if KeepTagsArgs(Moved[I], Moved[I + 1], L, Dir) then Queue(tlTmsu, tkKeep, L, nil, Dir);
    Inc(I, 2);
  end;
end;

{ ---- labels beside file names ---- }

{ Draws as many as fit in W_, then how many are left out }
procedure TApp.DrawTags(X, Y, W_: Integer; const Tags: AnsiString; Fg: TColor);
var
  L: TStrings_;
  I, A, WT, More: Integer;
  S_: AnsiString;
begin
  L := nil;
  S_ := Tags + #9;
  while S_ <> '' do
  begin
    I := Pos(#9, S_);
    Push(L, Copy(S_, 1, I - 1));
    System.Delete(S_, 1, I);
  end;
  WT := X + W_;
  for I := 0 to High(L) do
  begin
    A := Round(TW(faSans, fsS, L[I])) + D(12);
    More := 0;
    if I < High(L) then More := Round(TW(faSans, fsS, '+' + IntToStr(High(L) - I))) + D(6);
    if X + A + More > WT then
    begin
      S_ := '+' + IntToStr(Length(L) - I);
      if X + TW(faSans, fsS, S_) <= WT then Txt(faSans, fsS, X, Y + D(12.5), S_, Fg);
      Exit;
    end;
    C.Round(X, Y, A, D(17), R_(8), WithAlpha(Fg, 38));
    Txt(faSans, fsS, X + D(6), Y + D(12.5), L[I], Fg);
    Inc(X, A + D(4));
  end;
end;

{ ---- the tag editor ---- }

procedure TApp.ReadTags;
begin
  QueueTags(tkHave, 0, nil, TgFiles, P[Act].Path);
  Queue(tlTmsu, tkAll, Lst(['tags', '-1']), nil, P[Act].Path);
end;

procedure TApp.OpenTags(const Sel: TStrings_);
var
  I: Integer;
begin
  if ToolPath(tlTmsu) = '' then begin Say(ToolMissing(tlTmsu), True); Exit end;
  if TagRoot(P[Act].Path) = '' then
  begin
    Confirm(cfTagDb, 'Start using tags here?',
            ['They are kept in a hidden .tmsu folder inside ' + NameOf(P[Act].Path) + '.',
             'They work in this folder and everything below it.'], ['Start', 'Cancel'], False);
    Exit;
  end;
  Ov := ovTags;
  InputSet(Inp, '');
  PrErr := '';
  TgFiles := Sel; TgAll := nil; TgRows := nil;
  SetLength(TgPer, Length(Sel));
  for I := 0 to High(Sel) do begin TgPer[I].Path := Sel[I]; TgPer[I].Tags := nil end;
  List := 0; ListTop := 0;
  ReadTags;
end;

function HasTag(const L: TStrings_; const Tag: AnsiString): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(L) do if L[I] = Tag then Exit(True);
end;

{ Rows: tags already there, other known tags, then the typed text as a new one.
  Keep: the tag the cursor should stay on. }
procedure TApp.FillTags(const Keep: AnsiString);
var
  I, J, K, N: Integer;
  F, Nm, Vl: AnsiString;
  Exact: Boolean;

  procedure Add(const Tag: AnsiString; Count: Integer; Fresh: Boolean);
  begin
    SetLength(TgRows, Length(TgRows) + 1);
    with TgRows[High(TgRows)] do begin Tag_ := Tag; N := Count; New := Fresh end;
    if (Keep <> '') and (Tag = Keep) then List := High(TgRows);
  end;

begin
  F := Trim(Inp.Text);
  TgRows := nil;
  Exact := F = '';
  if Keep = '' then List := 0;
  for I := 0 to High(TgPer) do
    for J := 0 to High(TgPer[I].Tags) do
    begin
      Nm := TgPer[I].Tags[J];
      if (F <> '') and (Pos(LowerU(F), LowerU(Nm)) = 0) then Continue;
      N := 0;
      for K := 0 to High(TgRows) do if TgRows[K].Tag_ = Nm then begin N := 1; Break end;
      if N > 0 then Continue;
      for K := 0 to High(TgPer) do if HasTag(TgPer[K].Tags, Nm) then Inc(N);
      Add(Nm, N, False);
      if Nm = F then Exact := True;
    end;
  N := High(TgRows);
  for I := 0 to High(TgAll) do
  begin
    if (F <> '') and (Pos(LowerU(F), LowerU(TgAll[I])) = 0) then Continue;
    K := 0;
    for J := 0 to N do
    begin
      TagSplit(TgRows[J].Tag_, Nm, Vl);
      if (Nm = TgAll[I]) or (TgRows[J].Tag_ = TgAll[I]) then K := 1;
    end;
    if K = 0 then Add(TgAll[I], 0, False);
    if TgAll[I] = F then Exact := True;
  end;
  if not Exact then Add(F, 0, True);
  if List > High(TgRows) then List := High(TgRows);
  if List < 0 then List := 0;
  if List < ListTop then ListTop := List;
  if (ListRows > 0) and (List >= ListTop + ListRows) then ListTop := List - ListRows + 1;
end;

procedure TApp.ToggleTag;
var
  Tag: AnsiString;
  L, T_: TStrings_;
  I, J: Integer;
  Add: Boolean;
begin
  if List > High(TgRows) then Exit;
  Tag := TgRows[List].Tag_;
  if TgRows[List].New then
  begin
    PrErr := TagProblem(Tag);
    if PrErr <> '' then Exit;
  end;
  PrErr := '';
  { a tag that only some of the files have is given to the rest first }
  Add := TgRows[List].N < Length(TgPer);
  L := nil;
  for I := 0 to High(TgPer) do
    if HasTag(TgPer[I].Tags, Tag) <> Add then
    begin
      Push(L, TgPer[I].Path);
      if Add then Push(TgPer[I].Tags, Tag)
      else begin
        T_ := nil;
        for J := 0 to High(TgPer[I].Tags) do if TgPer[I].Tags[J] <> Tag then Push(T_, TgPer[I].Tags[J]);
        TgPer[I].Tags := T_;
      end;
    end;
  QueueTags(tkChange, 2 - Ord(Add), Lst([Tag]), L, P[Act].Path);
  { a removed tag stays listed, so the same key brings it back }
  if not Add and not HasTag(TgAll, Tag) then Push(TgAll, Tag);
  InputSet(Inp, '');
  FillTags(Tag);
end;

procedure TApp.DrawTagEdit;
var
  R, Q: TRect;
  I, N, Y: Integer;
  Fg, Sub: TColor;
  L: AnsiString;
begin
  ListRows := (C.H - D(230)) div D(30);
  if ListRows > 12 then ListRows := 12;
  R := Sheet(D(520), D(136) + ListRows * D(30), 0.35);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(35),
      FitText(faSemi, 16 * S, 'Tags of ' + Describe(TgFiles), R.W - D(44), fitMiddle), T.Text);
  Field(RectOf(R.X + D(20), R.Y + D(50), R.W - D(40), D(36)), Inp, 'Find or create, such as boat or year=2026', faSans);
  Y := R.Y + D(96);
  if TgRows = nil then
  begin
    if Waiting(tlTmsu, tkHave) or Waiting(tlTmsu, tkAll) then L := 'Reading tags'
    else L := 'No tags yet. Type a name and press Enter.';
    Txt(faSans, fs, R.X + D(24), Y + D(21), L, T.Dim);
  end;
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(TgRows) then Break;
    Q := RectOf(R.X + D(14), Y, R.W - D(28), D(30));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    L := TgRows[I].Tag_;
    if TgRows[I].New then
    begin
      C.Icon(icPlus, Q.X + D(9), Q.Y + D(7), D(16), Fg);
      L := 'Create ' + L;
    end
    else begin
      C.Frame(Q.X + D(9), Q.Y + D(7), D(16), D(16), R_(4), S, Sub);
      if TgRows[I].N = Length(TgPer) then C.Icon(icCheck, Q.X + D(10), Q.Y + D(8), D(14), Fg)
      else if TgRows[I].N > 0 then
      begin
        C.Fill(Q.X + D(13), Q.Y + D(14), D(8), D(2), Fg);
        TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Q.Y + D(20),
             IntToStr(TgRows[I].N) + ' of ' + IntToStr(Length(TgPer)), Sub);
      end;
    end;
    Txt(faSans, fs, Q.X + D(35), Q.Y + D(20), FitText(faSans, fs * S, L, Q.W - D(110), fitMiddle), Fg);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(30));
  end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(98), ListRows * D(30), ListTop, ListRows, Length(TgRows), True);
  Fg := T.Dim;
  L := 'Enter adds or removes a tag. Esc closes.';
  if PrErr <> '' then begin L := PrErr; Fg := T.Bad end;
  Txt(faSans, fsS + 0.5, R.X + D(24), R.Y + R.H - D(15),
      FitText(faSans, (fsS + 0.5) * S, L, R.W - D(48), fitEnd), Fg);
end;

{ ---- find by tag ---- }

procedure TApp.OpenByTag;
begin
  if ToolPath(tlTmsu) = '' then begin Say(ToolMissing(tlTmsu), True); Exit end;
  if TagRoot(P[Act].Path) = '' then
  begin Say('There are no tags here yet. Add one with ' + CmdKey(cmTags) + '.', True); Exit end;
  Ov := ovByTag;
  InputSet(Inp, '');
  PrErr := '';
  FindStop; Found := nil; TgSug := nil; TgAll := nil; TgShow := False;
  FindRoot := TagRoot(P[Act].Path);
  List := 0; ListTop := 0;
  Queue(tlTmsu, tkAll, Lst(['tags', '-1']), nil, P[Act].Path);
end;

{ Where the word being typed starts. Free: it stands where a tag may stand,
  not after a comparison. }
function LastWord(const Q: AnsiString; out Free_: Boolean): Integer;
var
  B: AnsiString;
begin
  Result := Length(Q) + 1;
  while (Result > 1) and (not (Q[Result - 1] in [' ', '(', ')', '=', '<', '>', '!']) or
        ((Result > 2) and (Q[Result - 2] = '\'))) do Dec(Result);
  B := LowerCase(TrimRight(Copy(Q, 1, Result - 1)));
  Free_ := (B = '') or not (B[Length(B)] in ['=', '<', '>', '!']);
  if Free_ and (Length(B) > 2) and (B[Length(B) - 2] = ' ') then
    case Copy(B, Length(B) - 1, 2) of
      'eq', 'ne', 'lt', 'gt', 'le', 'ge': Free_ := False;
    end;
end;

procedure TApp.FillSug;
var
  I, A: Integer;
  F: AnsiString;
  Fr: Boolean;
begin
  TgSug := nil;
  List := 0; ListTop := 0;
  A := LastWord(Inp.Text, Fr);
  if not Fr then Exit;
  F := LowerU(StringReplace(Copy(Inp.Text, A, MaxInt), '\', '', [rfReplaceAll]));
  for I := 0 to High(TgAll) do
    if (F = '') or (Pos(F, LowerU(TgAll[I])) > 0) then Push(TgSug, TgAll[I]);
end;

{ Puts the chosen tag in place of the unfinished word }
procedure TApp.TakeSug;
var
  A: Integer;
  Fr: Boolean;
begin
  if List > High(TgSug) then Exit;
  A := LastWord(Inp.Text, Fr);
  if Fr then InputSet(Inp, Copy(Inp.Text, 1, A - 1) + QueryWord(TgSug[List]));
end;

procedure TApp.RunQuery;
var
  A, I: Integer;
  W_: AnsiString;
  Fr, Whole: Boolean;
begin
  A := LastWord(Inp.Text, Fr);
  W_ := Copy(Inp.Text, A, MaxInt);
  Whole := (W_ = '') and (A > 1);
  case LowerCase(W_) of 'and', 'or', 'not': Whole := True end;
  for I := 0 to High(TgAll) do if QueryWord(TgAll[I]) = W_ then Whole := True;
  if not Whole then TakeSug;
  if Trim(Inp.Text) = '' then Exit;
  FindMask := Trim(Inp.Text);
  Found := nil; FindOn := False;
  PrErr := '';
  Queue(tlTmsu, tkQuery, QueryArgs(FindMask), nil, P[Act].Path);
end;

procedure TApp.DrawByTag;
var
  R, Q: TRect;
  I, N, Y, Cnt: Integer;
  Fg, Sub: TColor;
  L: AnsiString;
begin
  ListRows := (C.H - D(230)) div D(28);
  if ListRows > 14 then ListRows := 14;
  R := Sheet(D(700), D(134) + ListRows * D(28), 0.35);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(35), 'Find by tag', T.Text);
  TxtR(faSans, fsS + 0.5, R.X + R.W - D(22), R.Y + D(35),
       FitText(faSans, (fsS + 0.5) * S, 'In ' + FindRoot, R.W - D(180), fitMiddle), T.Dim);
  Field(RectOf(R.X + D(20), R.Y + D(50), R.W - D(40), D(36)), Inp, 'For example: boat and year > 2020', faSans);
  Y := R.Y + D(96);
  if TgShow then Cnt := Length(Found) else Cnt := Length(TgSug);
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I >= Cnt then Break;
    Q := RectOf(R.X + D(14), Y, R.W - D(28), D(28));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    if TgShow then
    begin
      Txt(faSans, fs, Q.X + D(12), Y + D(19), FitText(faSans, fs * S, NameOf(Found[I]), Q.W * 0.5, fitMiddle), Fg);
      L := ParentOf(Found[I]);
      if IsInside(L, FindRoot) then L := Copy(L, Length(FindRoot) + 1, MaxInt);
      if (L <> '') and (L[1] = Sep) and (Copy(L, 1, 2) <> Sep + Sep) then System.Delete(L, 1, 1);
      TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Y + D(19),
           FitText(faSans, (fsS + 0.5) * S, L, Q.W * 0.42, fitMiddle), Sub);
    end
    else Txt(faSans, fs, Q.X + D(12), Y + D(19), FitText(faSans, fs * S, TgSug[I], Q.W - D(24), fitMiddle), Fg);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(28));
  end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(98), ListRows * D(28), ListTop, ListRows, Cnt, True);
  Fg := T.Dim;
  if PrErr <> '' then begin L := PrErr; Fg := T.Bad end
  else if Waiting(tlTmsu, tkQuery) then L := 'Searching'
  else if TgShow and (Found <> nil) then
    L := Plural(Length(Found), 'match', 'matches') + '. Enter goes to the chosen one.'
  else if TgShow then L := 'Nothing has these tags'
  else L := 'Enter searches. Tab completes a tag. Combine with and, or, not, =, <, >.';
  Txt(faSans, fsS + 0.5, R.X + D(24), R.Y + R.H - D(15),
      FitText(faSans, (fsS + 0.5) * S, L, R.W - D(48), fitEnd), Fg);
end;

{ ---- metadata ---- }

procedure TApp.ReadMeta;
begin
  MtBusy := True;
  Queue(tlExif, tkMeta, MetaReadArgs(MtFiles), MtFiles, P[Act].Path);
end;

procedure TApp.OpenMeta(const Sel: TStrings_);
var
  I: Integer;
begin
  if ToolPath(tlExif) = '' then begin Say(ToolMissing(tlExif), True); Exit end;
  MtFiles := nil;
  for I := 0 to High(Sel) do if not DirExists_(Sel[I]) then Push(MtFiles, Sel[I]);
  if MtFiles = nil then begin Say('Choose a file first', True); Exit end;
  Ov := ovMeta;
  InputSet(Inp, '');
  MtRows := nil; MtView := nil; MtErr := ''; MtNote := '';
  List := 0; ListTop := 0;
  ReadMeta;
end;

procedure TApp.FillMeta;
var
  I: Integer;
  F: AnsiString;
begin
  F := LowerU(Trim(Inp.Text));
  if Ov <> ovMeta then F := LowerU(MtFilter);
  MtView := nil;
  for I := 0 to High(MtRows) do
    if (F = '') or (Pos(F, LowerU(MtRows[I].Title)) > 0) or (Pos(F, LowerU(MtRows[I].Value)) > 0) or
       (Pos(F, LowerU(MtRows[I].Name)) > 0) or (Pos(F, LowerU(GroupTitle(MtRows[I].Group))) > 0) then
    begin
      SetLength(MtView, Length(MtView) + 1);
      MtView[High(MtView)] := I;
    end;
  if List > High(MtView) then List := High(MtView);
  if List < 0 then List := 0;
  if ListTop > List then ListTop := List;
end;

procedure TApp.WriteMeta(const Args: TStrings_);
begin
  MtErr := ''; MtNote := 'Saving';
  Queue(tlExif, tkWrite, Args, MtFiles, P[Act].Path);
end;

procedure TApp.EditMeta;
var
  V: AnsiString;
begin
  if List > High(MtView) then Exit;
  with MtRows[MtView[List]] do
  begin
    if not CanEdit then
    begin
      MtErr := 'This is read from the file itself and cannot be changed';
      Exit;
    end;
    MtFilter := Inp.Text;
    MtAt := List;
    V := Value;
    if V = Differ then V := '';
    Ask(prMeta, Title + ' of ' + Describe(MtFiles), 'New value. Leave empty to remove it.', 'Save', V);
    if (Name = 'Keywords') or (Name = 'Subject') then PrHint := 'Separate with commas. Leave empty to remove them.'
    else if Name = 'Rating' then PrHint := 'From 0 to 5. Leave empty to remove it.'
    else if Pos('Date', Name) > 0 then PrHint := 'Such as 2026:12:25 18:30:00. Leave empty to remove it.';
  end;
end;

{ Back to the table, as it was, after a dialog on top of it }
procedure TApp.BackToMeta;
begin
  Ov := ovMeta;
  InputSet(Inp, MtFilter);
  List := MtAt;
  FillMeta;
  Dirty := True;
end;

{ Field, value and, once per group, where it is stored }
procedure TApp.MetaLine(const R: TRect; const Row: TMetaRow; First: Boolean; Fg, Sub: TColor);
var
  X, W1, W3: Integer;
  G, V: AnsiString;
begin
  W1 := D(190);
  if W1 > R.W * 2 div 5 then W1 := R.W * 2 div 5;
  W3 := 0;
  if First and (R.W > D(480)) then
  begin
    if Row.Common then G := 'Summary' else G := GroupTitle(Row.Group);
    W3 := Round(TW(faSans, fsS, G)) + D(20);
    TxtR(faSans, fsS, R.X + R.W - D(12), R.Y + D(17), G, Sub);
  end;
  X := R.X + D(12);
  Txt(faSans, fs - 0.5, X, R.Y + D(17), FitText(faSans, (fs - 0.5) * S, Row.Title, W1 - D(12), fitEnd), Sub);
  V := Row.Value;
  if V = Differ then begin V := 'Different values'; Fg := Sub end;
  Txt(faSans, fs - 0.5, X + W1, R.Y + D(17),
      FitText(faSans, (fs - 0.5) * S, V, R.W - W1 - W3 - D(26), fitEnd), Fg, True);
end;

procedure TApp.DrawMeta;
const
  Keys: array[0..4] of AnsiString = ('Enter', 'Delete', 'Ctrl+C', 'F8', 'F9');
  Labs: array[0..4] of AnsiString = ('Change', 'Clear', 'Copy', 'Remove all', 'Undo');
var
  R, Q: TRect;
  I, N, X, Y, W_: Integer;
  Fg, Sub: TColor;
  L: AnsiString;
  K: Word;
  M: Byte;
begin
  ListRows := (C.H - D(230)) div D(25);
  if ListRows > 22 then ListRows := 22;
  if List >= ListTop + ListRows then ListTop := List - ListRows + 1;
  R := Sheet(D(860), D(166) + ListRows * D(25), 0.35);
  Txt(faSemi, 16, R.X + D(22), R.Y + D(35),
      FitText(faSemi, 16 * S, 'Metadata of ' + Describe(MtFiles), R.W - D(44), fitMiddle), T.Text);
  Field(RectOf(R.X + D(20), R.Y + D(50), R.W - D(40), D(36)), Inp, 'Type to filter', faSans);
  Y := R.Y + D(96);
  if MtView = nil then
  begin
    if MtBusy then L := 'Reading metadata' else L := 'Nothing matches';
    Txt(faSans, fs, R.X + D(24), Y + D(21), L, T.Dim);
  end;
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(MtView) then Break;
    Q := RectOf(R.X + D(14), Y, R.W - D(30), D(25));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    MetaLine(Q, MtRows[MtView[I]], (N = 0) or (MtRows[MtView[I]].Common <> MtRows[MtView[I - 1]].Common) or
             ((MtRows[MtView[I]].Group <> MtRows[MtView[I - 1]].Group) and not MtRows[MtView[I]].Common), Fg, Sub);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(25));
  end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(98), ListRows * D(25), ListTop, ListRows, Length(MtView), True);
  { result of the last change, above the keys }
  Fg := T.Dim; L := MtNote;
  if MtErr <> '' then begin L := MtErr; Fg := T.Bad end;
  Txt(faSans, fsS + 0.5, R.X + D(24), R.Y + R.H - D(46),
      FitText(faSans, (fsS + 0.5) * S, L, R.W - D(48), fitEnd), Fg);
  X := R.X + D(22);
  for I := 0 to 4 do
  begin
    K := ParseKey(StringReplace(Keys[I], 'Delete', 'del', []), M);
    L := KeyText(K, M);
    Fg := T.Text;
    if (I = 4) and not Exists(MtFiles[0] + '_original') then Fg := T.Faint;
    W_ := Cap(X, R.Y + R.H - D(16), L, Mix(Fg, T.Dim, 120), False);
    N := Round(Txt(faSans, fs - 0.5, X + W_ + D(6), R.Y + R.H - D(16), Labs[I], Fg));
    Hit(RectOf(X, R.Y + R.H - D(34), W_ + N + D(12), D(26)), hkKey, K, M);
    Inc(X, W_ + N + D(24));
  end;
end;

{ The preview of a photo, song or document: what it says about itself }
procedure TApp.DrawPeek(const R: TRect);
var
  I, Y: Integer;
  First: Boolean;
  Last: AnsiString;
  G: AnsiString;
begin
  Y := R.Y + D(6);
  Last := '';
  C.Clip(R);
  for I := 0 to High(PvMeta) do
    with PvMeta[I] do
    begin
      if (Value = '') or (Y + D(25) > R.Y + R.H) then Continue;
      if Common then G := '' else G := Group;
      First := (G <> Last) or (Y = R.Y + D(6));
      if First and (Y > R.Y + D(6)) then
      begin
        C.Fill(R.X + D(14), Y + D(4), R.W - D(28), D(1), T.Line);
        Inc(Y, D(9));
      end;
      Last := G;
      MetaLine(RectOf(R.X + D(2), Y, R.W - D(4), D(25)), PvMeta[I], First, T.Text, T.Dim);
      Inc(Y, D(24));
    end;
  C.NoClip;
end;

{ ---- keys ---- }

function TApp.TagKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
begin
  Result := True;
  case K of
    kkEsc: Ov := ovNone;
    kkEnter: ToggleTag;
  else
    if ListKey(K, Length(TgRows)) then Exit;
    X := Inp.Text;
    Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
    if X <> Inp.Text then begin PrErr := ''; ListTop := 0; FillTags('') end;
  end;
end;

function TApp.ByTagKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
begin
  Result := True;
  case K of
    kkEsc: Ov := ovNone;
    kkTab: if not TgShow then begin TakeSug; InputInsert(Inp, ' '); FillSug end;
    kkEnter:
      if not TgShow then RunQuery
      else if List <= High(Found) then Visit(Found[List]);
  else
    if TgShow and ListKey(K, Length(Found)) then Exit;
    if not TgShow and ListKey(K, Length(TgSug)) then Exit;
    X := Inp.Text;
    Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
    if X <> Inp.Text then begin PrErr := ''; TgShow := False; FillSug end;
  end;
end;

function TApp.MetaKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
  L: TStrings_;
  I: Integer;
begin
  Result := True;
  if Waiting(tlExif, tkWrite) and (K <> kkEsc) then Exit;
  case K of
    kkEsc: begin Ov := ovNone; Exit end;
    kkEnter: begin MtErr := ''; EditMeta; Exit end;
    kkDel:
      begin
        MtErr := ''; MtNote := '';
        if List > High(MtView) then Exit;
        with MtRows[MtView[List]] do
          if not CanEdit then MtErr := 'This is read from the file itself and cannot be changed'
          else if Value <> '' then WriteMeta(MetaSetArgs(Lst([Group + ':' + Name + '=']), MtFiles, True));
        Exit;
      end;
    kkF8:
      begin
        MtFilter := Inp.Text; MtAt := List;
        Confirm(cfStrip, 'Remove all metadata from ' + Describe(MtFiles) + '?',
                ['Location, camera, author, dates and comments go.',
                 'Orientation and colour stay, so pictures look the same.',
                 'The previous version is kept with _original after its name.'], ['Remove', 'Cancel'], False);
        Exit;
      end;
    kkF9:
      begin
        MtErr := ''; MtNote := '';
        L := nil;
        for I := 0 to High(MtFiles) do if Exists(MtFiles[I] + '_original') then Push(L, MtFiles[I]);
        if L <> nil then WriteMeta(MetaUndoArgs(L))
        else MtErr := 'There is no previous version to go back to';
        Exit;
      end;
  end;
  if (K = Ord('C')) and (M = kmCtrl) and (Inp.Anchor = Inp.Caret) then
  begin
    if (List <= High(MtView)) and (MtRows[MtView[List]].Value <> Differ) then
    begin
      ClipPut(MtRows[MtView[List]].Value);
      MtErr := ''; MtNote := 'Copied ' + MtRows[MtView[List]].Title;
    end;
    Exit;
  end;
  if ListKey(K, Length(MtView)) then Exit;
  X := Inp.Text;
  Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
  if X <> Inp.Text then begin List := 0; ListTop := 0; FillMeta end;
end;
