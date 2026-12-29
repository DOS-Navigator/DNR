{ Language servers in the editor: words are completed, what is wrong is underlined, and one goes from a
  name to where it is defined. What does not depend on how it is drawn is in dnglsp.pas. Included by
  dngapp.pas; the terminal interface has the same keys in LSPVIEW.PAS. }

{ The text on the screen, when a server may know something of it }
function TApp.LspText_: TLspText;
begin
  Result := nil;
  if (Lsp <> nil) and (Doc <> nil) and (Screen = scEdit) then Result := Lsp.Find(Doc.Path);
end;

{ ---- time ---- }

procedure TApp.LspTick;
var
  I, J: Integer;
  X: TPage;
  Ok: Boolean;
begin
  if Lsp = nil then
  begin
    { a text that is on the screen for a moment may have a server }
    if (Screen <> scEdit) or (Doc = nil) or (CdDoc = nil) or not MayBeCode(Doc) then begin LsAt := NowMs; Exit end;
    if (NowMs - LsAt < 400) or not LspHere or SpotDir(ParentOf(Doc.Path)) then Exit;
    LspOf;
  end;
  { what is open in the editors, and what is not any more }
  for I := 1 to High(Pages) do
  begin
    X := PageAt(I);
    if (X.Screen = scEdit) and (X.Doc <> nil) and (Lsp.Find(X.Doc.Path) = nil) and MayBeCode(X.Doc) and not SpotDir(ParentOf(X.Doc.Path)) then Lsp.Open_(X.Doc.Path);
  end;
  for J := High(Lsp.Texts) downto 0 do
  begin
    Ok := False;
    for I := 1 to High(Pages) do
    begin
      X := PageAt(I);
      if (X.Screen = scEdit) and (X.Doc <> nil) and SameName(X.Doc.Path, Lsp.Texts[J].Path) then
      begin
        Ok := True;
        if Lsp.Wants(X.Doc.Path, X.Doc.Rev) then Lsp.Give(X.Doc.Path, X.Doc.Rev, Joined(X.Doc));
      end;
    end;
    if not Ok then Lsp.Close_(Lsp.Texts[J].Path);
  end;
  if Lsp.Tick then Dirty := True;
  if Lsp.Error <> '' then begin Say(Lsp.Error, True); Lsp.Error := ''; Lsp.Say_ := '' end
  else if (Lsp.Say_ <> '') and (Ov = ovNone) then begin if not MsgBad then Say(Lsp.Say_); Lsp.Say_ := '' end;
  if Ov <> ovNone then Exit;
  if (Lsp.Plan <> nil) and (Screen = scEdit) then begin LspPlan; Exit end;
  if Lsp.Done <> laNone then LspCame;
  if (LspText_ = nil) or (Doc <> LsDoc) then LsPop := False;
  if LspText_ = nil then Exit;
  { a word that is typed is completed after a moment }
  if (LsSoon > 0) and (NowMs > LsSoon) then
  begin
    LsSoon := 0;
    if Lsp.Asking = laNone then LspComplete(LsHard);
  end;
  { it belongs to one place }
  if LsPop and ((Doc.CY <> LsY) or (LetterOf(Doc.Lines[Doc.CY], Doc.CX) < LsX) or Doc.HasSel) then LsPop := False;
end;

function TApp.Joined(DC: TDoc): AnsiString;
var
  I, N: Integer;
begin
  N := DC.Count - 1;
  for I := 0 to DC.Count - 1 do Inc(N, Length(DC.Lines[I]));
  Result := '';
  SetLength(Result, N);
  N := 1;
  for I := 0 to DC.Count - 1 do
  begin
    if DC.Lines[I] <> '' then Move(DC.Lines[I][1], Result[N], Length(DC.Lines[I]));
    Inc(N, Length(DC.Lines[I]));
    if I < DC.Count - 1 then begin Result[N] := #10; Inc(N) end;
  end;
end;

function TApp.LspWaits: Boolean;
begin
  if Lsp = nil then Exit((Screen = scEdit) and (Doc <> nil) and (CdDoc <> nil) and MayBeCode(Doc) and not SpotDir(ParentOf(Doc.Path)) and LspHere);
  Result := (LsSoon > 0) or Lsp.Owes;
  if LspText_ <> nil then Result := Result or (LspText_.State = lsNew) or (LspText_.State = lsOn) and (LspText_.Rev <> Doc.Rev);
end;

{ ---- asking ---- }

{ The server has the text as it is now }
procedure TApp.LspSync;
begin
  if Lsp.Wants(Doc.Path, Doc.Rev, True) then Lsp.Give(Doc.Path, Doc.Rev, Joined(Doc));
end;

procedure TApp.LspComplete(Hard: Boolean);
begin
  if (LspText_ = nil) or (LspText_.State <> lsOn) then Exit;
  LsHard := Hard;
  LspSync;
  Lsp.Do_(laComplete, Doc.Path, Doc.CY, LetterOf(Doc.Lines[Doc.CY], Doc.CX));
end;

{ This text has none, or it was opened a moment ago }
procedure TApp.LspNone;
begin
  if (CdDoc <> nil) and MayBeCode(Doc) and LspHere and not SpotDir(ParentOf(Doc.Path)) then begin LspOf.Open_(Doc.Path); Say('Still looking for a language server. Try again') end
  else Say('dn knows no language server for ' + NameOf(Doc.Path));
end;

procedure TApp.LspDo(A: TLspAct);
var
  X: TLspText;
  Y, L, W0, W1: Integer;
  S_: AnsiString;
  W: TLspWrongs;
begin
  LsPop := False;
  if A = laBack then begin LspBack; Exit end;
  X := LspText_;
  if X = nil then begin LspNone; Exit end;
  if A = laList then begin LspList(laList); Exit end;
  case X.State of
    lsNew: begin Say('Still looking for a language server. Try again'); Exit end;
    lsNone: begin Say(X.Why, True); Exit end;
    lsOff: if A <> laStart then begin Say(X.Name + ' is not used for ' + NameOf(X.Root) + '. F9 can start it'); Exit end;
  end;
  if (X.State = lsAsk) or (A = laStart) then
  begin
    LsAfter := A;
    Confirm(cfLspStart, 'Start ' + X.Name + ' for ' + NameOf(X.Root) + '?',
            ['It reads the project, and may run programs that belong to it,', 'such as its build scripts. ' + X.Prog], ['Start', 'Never for this project', 'Cancel'], False);
    Exit;
  end;
  if A = laStop then begin Lsp.Allow(Doc.Path, False); Say(X.Name + ' is not used for ' + NameOf(X.Root) + ' any more'); Exit end;
  LspSync;
  Y := Doc.CY; L := LetterOf(Doc.Lines[Y], Doc.CX);
  S_ := LspWord(W0, W1);
  case A of
    laComplete: LspComplete(True);
    laNext:
      begin
        W := Lsp.WrongIn(Doc.Path);
        Y := Lsp.NextWrong(Doc.Path, Y, L);
        if Y < 0 then Say('dn knows of no problem in this file')
        else begin
          Doc.Move_(ByteOf_(Doc.Lines[Min(W[Y].Y, Doc.Count - 1)], W[Y].X), Min(W[Y].Y, Doc.Count - 1), False);
          SeeCaret;
        end;
      end;
    laRename:
      if S_ = '' then Say('Put the caret on a name first') else Ask(prLspRename, 'Rename ' + S_, 'Everywhere in ' + NameOf(X.Root) + '. You are told how many places there are before anything is changed', 'Next', S_);
    laFind: Ask(prLspFind, 'Find a name in ' + NameOf(X.Root), 'A part of it is enough', 'Find', S_);
    laFix:
      begin
        Doc.SelRange(W0, Y, W1, L);
        Lsp.Do_(laFix, Doc.Path, Y, LetterOf(Doc.Lines[Y], W0), IntToStr(L) + ' ' + IntToStr(LetterOf(Doc.Lines[L], W1)));
      end;
    laFormat: if UsesTabs then Lsp.Do_(A, Doc.Path, 0, 4, 'no') else Lsp.Do_(A, Doc.Path, 0, OneIndent, 'yes');
  else Lsp.Do_(A, Doc.Path, Y, L);
  end;
end;

{ The name at the caret, and its bytes }
function TApp.LspWord(out A, B: Integer): AnsiString;
var
  L: AnsiString;

  function Good(I: Integer): Boolean;
  begin
    Good := (I >= 1) and (I <= Length(L)) and (L[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_', #128..#255]);
  end;

begin
  L := Doc.Lines[Doc.CY];
  A := Doc.CX; B := A;
  while Good(A) do Dec(A);
  while Good(B + 1) do Inc(B);
  Result := Copy(L, A + 1, B - A);
end;

{ How the lines of this text are indented }
function TApp.UsesTabs: Boolean;
var
  I: Integer;
begin
  for I := 0 to Min(Doc.Count - 1, 2000) do
    if Doc.Lines[I] <> '' then
      if Doc.Lines[I][1] = #9 then Exit(True) else if Copy(Doc.Lines[I], 1, 2) = '  ' then Exit(False);
  Result := False;
end;

function TApp.OneIndent: Integer;
var
  I, N: Integer;
begin
  Result := 8;
  for I := 0 to Min(Doc.Count - 1, 2000) do
  begin
    N := 0;
    while (N < Length(Doc.Lines[I])) and (Doc.Lines[I][N + 1] = ' ') do Inc(N);
    if (N >= 2) and (N < Result) and (N < Length(Doc.Lines[I])) then Result := N;
  end;
  if Result = 8 then Result := 4;
end;

{ ---- what has come ---- }

procedure TApp.LspCame;
var
  A: TLspAct;
begin
  A := Lsp.Done; Lsp.Done := laNone;
  if Lsp.Edits <> nil then begin LspEdit_(A); Exit end;
  if (LspText_ = nil) or not SameName(Lsp.DonePath, Doc.Path) then Exit;
  case A of
    laComplete:
      begin
        LsPop := (Lsp.Items <> nil) and not Doc.HasSel;
        LsDoc := Doc; LsY := Doc.CY; LsX := Lsp.ItemsX; LsSel := 0; LsTop := 0;
        { the whole word stands there already }
        if LsPop and not LsHard and (Length(Lsp.Items) = 1) and (Lsp.Items[0].Name = Copy(Doc.Lines[LsY], ByteOf_(Doc.Lines[LsY], LsX) + 1, Doc.CX - ByteOf_(Doc.Lines[LsY], LsX))) then LsPop := False;
        if not LsPop and LsHard then Say('There is nothing to complete here');
      end;
    laHover: begin LsWords := WrapWords(Lsp.Words, 90); LsTop := 0; Ov := ovLspWords end;
    laFix, laUses, laFind: LspList(A);
    laDef, laType, laImpl: if Length(Lsp.Spots) = 1 then LspGo(Lsp.Spots[0]) else LspList(A);
  end;
end;

{ Lines of at most W letters }
function TApp.WrapWords(const Text: AnsiString; W: Integer): TStrings_;
var
  I, N, K: Integer;
  X, L: AnsiString;
begin
  Result := nil;
  X := Text;
  repeat
    I := Pos(#10, X); if I = 0 then I := Length(X) + 1;
    L := TrimRight(Copy(X, 1, I - 1));
    System.Delete(X, 1, I);
    while ColOf(L, Length(L)) > W do
    begin
      N := AtCol(L, W); K := N;
      while (K > N div 2) and (L[K] <> ' ') do Dec(K);
      if K > N div 2 then N := K;
      Push(Result, TrimRight(Copy(L, 1, N)));
      System.Delete(L, 1, N);
      L := TrimLeft(L);
    end;
    Push(Result, L);
  until X = '';
end;

{ The changes that came, in all texts that are open }
procedure TApp.LspEdit_(A: TLspAct);
var
  I, J, First, Old, Y, X, N: Integer;
  DC: TDoc;
  E: TLspEdits;
  New_: TStrings_;
  Why: AnsiString;
begin
  E := Lsp.Edits; Lsp.Edits := nil;
  N := 0; Why := '';
  for I := 1 to High(Pages) do
  begin
    if PageAt(I).Screen <> scEdit then Continue;
    DC := PageAt(I).Doc;
    J := High(E);
    while (J >= 0) and not SameName(E[J].Path, DC.Path) do Dec(J);
    if J < 0 then Continue;
    Inc(N);
    Y := DC.CY; X := LetterOf(DC.Lines[Y], DC.CX);
    LspMove(E, DC.Path, Y, X);
    LspChange(E, DC.Path, DC.Lines, DC.Count, First, Old, New_);
    if Old > 0 then DC.Swap(First, Old, New_);
    Y := Max(Min(Y, DC.Count - 1), 0);
    DC.Move_(ByteOf_(DC.Lines[Y], X), Y, False);
  end;
  Dirty := True;
  for I := 0 to High(Lsp.Written) do SavedTo(Lsp.Written[I]);
  if A = laRename then
  begin
    Why := 'Renamed in ' + Plural(N + Length(Lsp.Written), 'file', 'files');
    if N = 1 then Why := Why + '. This one is not saved yet' else if N > 1 then Why := Why + '. ' + IntToStr(N) + ' of them are open and not saved yet';
  end
  else if (A = laFix) or (A = laFormat) then Why := 'Done. ' + KeyName('Ctrl+Z') + ' takes it back';
  Lsp.Written := nil;
  if Why <> '' then Say(Why);
  LsPop := False; LsSoon := 0;
end;

procedure TApp.LspPlan;
var
  I, N: Integer;
  L: AnsiString;
begin
  N := 0;
  for I := 0 to High(Lsp.Plan) do Inc(N, Lsp.Plan[I].Count);
  L := '';
  for I := 0 to Min(High(Lsp.Plan), 5) do begin if L <> '' then L := L + ', '; L := L + NameOf(Lsp.Plan[I].Path) end;
  if High(Lsp.Plan) > 5 then L := L + '...';
  Confirm(cfLspPlan, 'Change ' + Plural(N, 'place', 'places') + ' in ' + Plural(Length(Lsp.Plan), 'file', 'files') + '?',
          [L, 'Files that are not open in the editor are changed on the disk.'], ['Change', 'Cancel'], False);
end;

{ ---- going somewhere ---- }

procedure TApp.LspGo(const X: TLspSpot);
begin
  if Screen = scEdit then
  begin
    SetLength(LsBack, Length(LsBack) + 1);
    LsBack[High(LsBack)].Path := Doc.Path; LsBack[High(LsBack)].Y := Doc.CY; LsBack[High(LsBack)].X := LetterOf(Doc.Lines[Doc.CY], Doc.CX);
    if Length(LsBack) > 200 then System.Delete(LsBack, 0, 1);
  end;
  LspTo(X);
end;

procedure TApp.LspTo(const X: TLspSpot);
var
  Y: Integer;
begin
  if (Screen <> scEdit) or not SameName(Doc.Path, X.Path) then
  begin
    if not Exists(X.Path) then begin Say(NameOf(X.Path) + ' is not there any more', True); Exit end;
    GoHome;
    OpenFile(X.Path, cmEdit);
    Settle;
  end;
  if (Doc = nil) or not (Screen in [scEdit, scView]) then Exit;
  Y := Max(Min(X.Y, Doc.Count - 1), 0);
  if Screen = scView then begin GoLine(Y + 1, 1); Exit end;
  Doc.Move_(ByteOf_(Doc.Lines[Y], X.X), Y, False);
  SeeCaret;
end;

procedure TApp.LspBack;
var
  X: TLspSpot;
begin
  if LsBack = nil then begin Say('This is where you came from'); Exit end;
  X := LsBack[High(LsBack)];
  SetLength(LsBack, Length(LsBack) - 1);
  LspTo(X);
end;

{ ---- the list: places, problems, what can be done ---- }

{ laNone: the menu }
procedure TApp.LspList(A: TLspAct);
var
  I, J: Integer;
  B: TLspAct;

  procedure Add(const Title, Note: AnsiString; What, Grade: Integer);
  begin
    SetLength(LsAll, Length(LsAll) + 1);
    LsAll[High(LsAll)].Title := Title; LsAll[High(LsAll)].Note := Note; LsAll[High(LsAll)].What := What; LsAll[High(LsAll)].Grade := Grade;
  end;

begin
  LsMode := A; LsAll := nil; LsTitle := '';
  case A of
    laNone:
      for B := Succ(laNone) to High(TLspAct) do
        if B = laBack then begin if LsBack <> nil then Add('Back to where I was', KeyText(LspKeys[B].K, LspKeys[B].M), Ord(B), 0) end
        else if Lsp.ActTitle(B, Doc.Path) <> '' then Add(Lsp.ActTitle(B, Doc.Path), KeyText(LspKeys[B].K, LspKeys[B].M), Ord(B), 0);
    laFix: for I := 0 to High(Lsp.Fixes) do Add(Lsp.Fixes[I], '', I, 0);
    laList:
      begin
        LsSpots := nil;
        for I := 0 to High(Lsp.Wrong) do
          for J := 0 to High(Lsp.Wrong[I].W) do
            with Lsp.Wrong[I].W[J] do
            begin
              SetLength(LsSpots, Length(LsSpots) + 1);
              LsSpots[High(LsSpots)].Path := Lsp.Wrong[I].Path; LsSpots[High(LsSpots)].Y := Y; LsSpots[High(LsSpots)].X := X;
              Add(StringReplace(WrongText(Lsp.Wrong[I].W[J]), #10, ' ', [rfReplaceAll]), NameOf(Lsp.Wrong[I].Path) + ':' + IntToStr(Y + 1), High(LsSpots), Grade);
            end;
        if LsAll = nil then begin Say('dn knows of no problem'); Exit end;
      end;
  else
    LsSpots := Lsp.Spots;
    for I := 0 to High(LsSpots) do Add(LsSpots[I].Text, NameOf(LsSpots[I].Path) + ':' + IntToStr(LsSpots[I].Y + 1), I, 0);
  end;
  InputSet(Inp, '');
  LspFill;
  Ov := ovLsp;
end;

{ Those that have the typed words in them }
procedure TApp.LspFill;
var
  I, N: Integer;
  X: AnsiString;
begin
  LsRows := nil;
  SetLength(LsRows, Length(LsAll));
  N := 0;
  X := LowerU(Trim(Inp.Text));
  for I := 0 to High(LsAll) do
    if (X = '') or (Pos(X, LowerU(LsAll[I].Title + ' ' + LsAll[I].Note)) > 0) then begin LsRows[N] := LsAll[I]; Inc(N) end;
  SetLength(LsRows, N);
  List := 0; ListTop := 0;
end;

function TApp.LspListTitle: AnsiString;
begin
  if LsTitle <> '' then Exit(LsTitle);
  case LsMode of
    laNone: Result := 'What can be done here';
    laList: Result := Plural(Length(LsAll), 'problem', 'problems');
    laFix: Result := 'Choose what to do';
    laUses: Result := 'Used in ' + Plural(Length(LsAll), 'place', 'places');
  else Result := Plural(Length(LsAll), 'place', 'places');
  end;
end;

function TApp.GradeInk(G: Integer): TColor;
begin
  case G of
    1: Result := T.Bad;
    { the marks of the panels are too near to red }
    2: if T.Dark then Result := $FFF2C14E else Result := $FF8A5A00;
    3: Result := T.Folder;
  else Result := T.Dim;
  end;
end;

procedure TApp.DrawLspList;
var
  R, Q: TRect;
  I, Y, X, N, Top: Integer;
  Fg, Sub_: TColor;
  W_: Single;
begin
  Top := D(98);
  N := Max(Min(Length(LsRows), (C.H - D(190)) div D(30)), 1);
  ListRows := N;
  if List >= ListTop + N then ListTop := List - N + 1;
  if List < ListTop then ListTop := List;
  I := D(760); if LsMode in [laNone, laFix] then I := D(500);
  R := Sheet(Min(I, C.W - D(30)), Top + N * D(30) + D(14), 0.3);
  Txt(faSemi, 15, R.X + D(22), R.Y + D(33), LspListTitle, T.Text);
  FieldIn(RectOf(R.X + D(16), R.Y + D(48), R.W - D(32), D(38)), Inp, 'Type to narrow the list', faSans, True, False);
  if LsRows = nil then Txt(faSans, fs, R.X + D(24), R.Y + Top + D(20), 'Nothing in the list has this in it', T.Dim);
  for I := ListTop to Min(ListTop + N - 1, High(LsRows)) do
  begin
    Y := R.Y + Top + (I - ListTop) * D(30);
    Q := RectOf(R.X + D(10), Y, R.W - D(24), D(30));
    Fg := T.Text; Sub_ := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
    X := Q.X + D(12);
    if LsRows[I].Grade > 0 then
    begin
      if I = List then C.Round(X, Y + D(11), D(8), D(8), D(4), T.OnAccent) else C.Round(X, Y + D(11), D(8), D(8), D(4), GradeInk(LsRows[I].Grade));
      Inc(X, D(18));
    end;
    W_ := TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Y + D(20), LsRows[I].Note, Sub_);
    if LsMode in [laNone, laFix, laList, laFind] then Txt(faSans, fs, X, Y + D(20), FitText(faSans, fs * S, LsRows[I].Title, Q.X + Q.W - X - W_ - D(30), fitEnd), Fg)
    else Txt(faMono, fs - 0.5, X, Y + D(20), FitText(faMono, (fs - 0.5) * S, Printable(LsRows[I].Title), Q.X + Q.W - X - W_ - D(30), fitEnd), Fg);
    Hit(Q, hkList, I, 0);
  end;
  DrawTrack(R.X + R.W - D(11), R.Y + Top, N * D(30), ListTop, N, Length(LsRows), True);
end;

function TApp.LspListKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
  N: Integer;
begin
  Result := True;
  if ListKey(K, Length(LsRows)) then Exit;
  case K of
    kkEsc, kkF10: Ov := ovNone;
    kkF9: if LsMode = laNone then Ov := ovNone;
    kkEnter:
      begin
        if LsRows = nil then Exit;
        Ov := ovNone;
        N := LsRows[List].What;
        if Own <> nil then begin OwnReply(True, IntToStr(N)); Exit end;
        case LsMode of
          laNone: LspDo(TLspAct(N));
          laFix: Lsp.TakeFix(N);
        else LspGo(LsSpots[N]);
        end;
      end;
  else
    X := Inp.Text;
    Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
    if X <> Inp.Text then LspFill;
  end;
end;

{ ---- drawing in the text ---- }

{ What is wrong in this line: a wave below it, and what it is behind the line of the caret }
procedure TApp.LspLine(X, Y, L, LeftCol, Cell, LH: Integer; const W: TLspWrongs);
var
  I, A, B, K, H_: Integer;
  Line, Say_: AnsiString;
  Ink: TColor;
begin
  Line := Doc.Lines[L];
  for I := High(W) downto 0 do
  begin
    if (W[I].Y > L) or (W[I].Y1 < L) then Continue;
    A := Indent(Line); B := Length(Line);
    if W[I].Y = L then A := ByteOf_(Line, W[I].X);
    if W[I].Y1 = L then B := ByteOf_(Line, W[I].X1);
    A := LineX(Line, A) - LeftCol * Cell; B := LineX(Line, B) - LeftCol * Cell;
    if B < A + Cell then B := A + Cell;
    if A < 0 then A := 0;
    if B > VCols * Cell then B := VCols * Cell;
    Ink := GradeInk(W[I].Grade);
    H_ := Max(D(1.5), 1);
    K := A;
    if W[I].Grade < 4 then
      while K < B do
      begin
        { up and down in steps }
        case ((K - A) div H_) mod 4 of
          0: C.Fill(X + K, Y + LH - D(2), Min(H_, B - K), H_, Ink);
          1, 3: C.Fill(X + K, Y + LH - D(2) - H_, Min(H_, B - K), H_, Ink);
        else C.Fill(X + K, Y + LH - D(2) - 2 * H_, Min(H_, B - K), H_, Ink);
        end;
        Inc(K, H_);
      end
    else
      while K < B do begin C.Fill(X + K, Y + LH - D(2), Min(H_, B - K), H_, Ink); Inc(K, 3 * H_) end;
  end;
  if L <> Doc.CY then Exit;
  I := Lsp.WrongAt(W, L);
  if I < 0 then Exit;
  Say_ := WrongText(W[I]);
  K := Pos(#10, Say_); if K > 0 then SetLength(Say_, K - 1);
  A := LineX(Line, Length(Line)) - LeftCol * Cell + 3 * Cell;
  B := VCols * Cell - A;
  if B > D(80) then Txt(faSans, fs - 0.5, X + A, Y + D(14.5), FitText(faSans, (fs - 0.5) * S, Say_, B, fitEnd), WithAlpha(GradeInk(W[I].Grade), 220));
end;

{ For the line above the text }
function TApp.LspInfo: AnsiString;
var
  A, B: Integer;
begin
  Result := '';
  if LspText_ = nil then Exit;
  Lsp.Counts(Doc.Path, A, B);
  if A > 0 then Result := Plural(A, 'error', 'errors') + ', ';
  if B > 0 then Result := Result + Plural(B, 'warning', 'warnings') + ', ';
  if (Result = '') and (Lsp.Work <> '') and (LspText_.State = lsOn) then Result := Lsp.Work + ', ';
end;

{ The words that fit, below the caret }
procedure TApp.DrawLspPop;
var
  I, N, X, Y, W_, Cell, H_: Integer;
  Q: TRect;
  Fg, Sub_: TColor;
  F: Single;
begin
  if not LsPop or (Ov <> ovNone) or (Lsp.Items = nil) then Exit;
  Cell := MonoCell(fs * S);
  N := Min(Length(Lsp.Items), 9);
  if LsSel >= LsTop + N then LsTop := LsSel - N + 1;
  if LsSel < LsTop then LsTop := LsSel;
  W_ := 0;
  for I := LsTop to LsTop + N - 1 do
    W_ := Max(W_, Round(TW(faMono, fs, Lsp.Items[I].Name) + Min(TW(faSans, fsS + 0.5, Lsp.Items[I].Kind + '  ' + Lsp.Items[I].Detail), D(300))) + D(60));
  W_ := Max(Min(W_, D(640)), D(220));
  if W_ > C.W - D(24) then W_ := C.W - D(24);
  H_ := N * D(25) + D(10);
  X := TxArea.X + LineX(Doc.Lines[Doc.CY], ByteOf_(Doc.Lines[Doc.CY], LsX)) - TxLeft * Cell - D(14);
  Y := TxArea.Y + (Doc.CY - VTop + 1) * D(20) + D(3);
  if Y + H_ > C.H - D(56) then Y := Y - H_ - D(26);
  X := Max(Min(X, C.W - W_ - D(12)), D(12));
  C.Shadow(X, Y, W_, H_, R_(8), D(18), D(5), 40 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(8), T.Raised);
  C.Frame(X, Y, W_, H_, R_(8), S, T.Line);
  for I := LsTop to LsTop + N - 1 do
    with Lsp.Items[I] do
    begin
      Q := RectOf(X + D(5), Y + D(5) + (I - LsTop) * D(25), W_ - D(10), D(25));
      Fg := T.Text; Sub_ := T.Dim;
      if I = LsSel then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(5), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(5), WithAlpha(T.Text, 14));
      F := Txt(faMono, fs, Q.X + D(9), Q.Y + D(17), FitText(faMono, fs * S, Name, Q.W - D(100), fitEnd), Fg);
      TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(9), Q.Y + D(17), Kind, Sub_);
      F := Q.W - F - D(44) - TW(faSans, fsS + 0.5, Kind);
      if (Detail <> '') and (F > D(30)) then Txt(faSans, fsS + 0.5, Q.X + D(23) + Round(TW(faMono, fs, Name)), Q.Y + D(17), FitText(faSans, (fsS + 0.5) * S, Detail, F, fitEnd), Sub_);
      Hit(Q, hkMail, I, 0);
    end;
end;

procedure TApp.DrawLspWords;
var
  I, N, X, Y, W_, H_, Cell: Integer;
begin
  Cell := MonoCell(fs * S);
  N := Min(Length(LsWords), Max((C.H - D(160)) div D(20), 3));
  LsTop := Max(Min(LsTop, Length(LsWords) - N), 0);
  W_ := D(120);
  for I := 0 to High(LsWords) do W_ := Max(W_, Round(TW(faMono, fs - 0.5, Printable(LsWords[I]))) + D(36));
  W_ := Min(W_, C.W - D(24));
  H_ := N * D(20) + D(18);
  X := TxArea.X + LineX(Doc.Lines[Doc.CY], Doc.CX) - TxLeft * Cell - D(14);
  Y := TxArea.Y + (Doc.CY - VTop + 1) * D(20) + D(3);
  if Y + H_ > C.H - D(56) then if Y - H_ - D(26) > D(10) then Y := Y - H_ - D(26) else Y := Max(C.H - D(56) - H_, D(10));
  X := Max(Min(X, C.W - W_ - D(12)), D(12));
  Hit(RectOf(0, 0, C.W, C.H), hkOutside, 0, 0);
  C.Shadow(X, Y, W_, H_, R_(8), D(18), D(5), 40 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(8), T.Raised);
  C.Frame(X, Y, W_, H_, R_(8), S, T.Line);
  for I := LsTop to LsTop + N - 1 do
    Txt(faMono, fs - 0.5, X + D(16), Y + D(22) + (I - LsTop) * D(20), FitText(faMono, (fs - 0.5) * S, Printable(LsWords[I]), W_ - D(28), fitEnd), T.Text);
  if Length(LsWords) > N then DrawTrack(X + W_ - D(10), Y + D(6), H_ - D(12), LsTop, N, Length(LsWords), True);
end;

{ ---- keys ---- }

procedure TApp.LspPick;
begin
  LsPop := False;
  LspSync;
  Lsp.Pick(Lsp.Items[LsSel].Num, Doc.Path, Doc.CY, LetterOf(Doc.Lines[Doc.CY], Doc.CX));
end;

function TApp.LspKey(K: Word; M: Byte): Boolean;
var
  A: TLspAct;
begin
  Result := True;
  if LsPop and (Lsp <> nil) and (Lsp.Items <> nil) and (M = 0) then
    case K of
      kkUp: begin LsSel := (LsSel + Length(Lsp.Items) - 1) mod Length(Lsp.Items); LsHard := True; Exit end;
      kkDown: begin LsSel := (LsSel + 1) mod Length(Lsp.Items); LsHard := True; Exit end;
      kkPgUp: begin LsSel := Max(LsSel - 8, 0); Exit end;
      kkPgDn: begin LsSel := Min(LsSel + 8, High(Lsp.Items)); Exit end;
      kkEsc: begin LsPop := False; LsSoon := 0; Exit end;
      kkTab: begin LspPick; Exit end;
      { who only types on wants a new line }
      kkEnter: if LsHard then begin LspPick; Exit end else LsPop := False;
    end;
  if (K = kkF9) and (M = 0) then
  begin
    if (Lsp = nil) or (LspText_ = nil) then LspNone
    else if LspText_.State = lsNone then Say(LspText_.Why, True)
    else LspList(laNone);
    Exit;
  end;
  if (K = Ord('/')) and (M = kmAlt) then begin K := kkSpace; M := kmCtrl end;
  for A := Succ(laNone) to High(TLspAct) do
    if (LspKeys[A].K = K) and (LspKeys[A].M = M) and (K <> 0) then
    begin
      if (Lsp = nil) and (A <> laBack) then LspNone else LspDo(A);
      Exit;
    end;
  Result := False;
end;

{ After a letter, or after one was taken away }
procedure TApp.LspAfter(const Str: AnsiString);
var
  A, B: Integer;
begin
  if (LspText_ = nil) or (LspText_.State <> lsOn) then Exit;
  if Str = '' then begin if LsPop then LsSoon := NowMs + 60 else LsSoon := 0; Exit end;
  if LsPop then begin if Str[1] in ['A'..'Z', 'a'..'z', '0'..'9', '_', #128..#255] then LsSoon := NowMs + 60 else LsPop := False end;
  if LsPop then Exit;
  LsHard := False; LsSoon := 0;
  if Doc.CX < Length(Doc.Lines[Doc.CY]) then if Doc.Lines[Doc.CY][Doc.CX + 1] in ['A'..'Z', 'a'..'z', '0'..'9', '_'] then Exit;
  if (Str = '.') or (Str = ':') and (Copy(Doc.Lines[Doc.CY], Doc.CX - 1, 2) = '::') or (Str = '>') and (Copy(Doc.Lines[Doc.CY], Doc.CX - 1, 2) = '->') then LsSoon := NowMs + 60
  else if (Length(LspWord(A, B)) >= 2) and not (Doc.Lines[Doc.CY][A + 1] in ['0'..'9']) then LsSoon := NowMs + 160;
end;

procedure TApp.LspPrompt(const X: AnsiString; out Why: AnsiString);
var
  A, B: Integer;
begin
  Why := '';
  if Trim(X) = '' then begin Why := 'Type a name first.'; Exit end;
  if LspText_ = nil then Exit;
  LspSync;
  if PrKind = prLspRename then
  begin
    if Trim(X) <> LspWord(A, B) then Lsp.Do_(laRename, Doc.Path, Doc.CY, LetterOf(Doc.Lines[Doc.CY], Doc.CX), Trim(X));
  end
  else Lsp.Do_(laFind, Doc.Path, 0, 0, Trim(X));
end;

procedure TApp.LspConfirm(K: TConfirm; B: Integer);
begin
  if Lsp = nil then Exit;
  if K = cfLspPlan then begin if B = 0 then Lsp.Apply else Lsp.Leave; Exit end;
  if B > 1 then Exit;
  Lsp.Allow(Doc.Path, B = 0);
  if B = 0 then begin Say('Starting'); LspSync; if LsAfter <> laStart then LspDo(LsAfter) end;
end;
