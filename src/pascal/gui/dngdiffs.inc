{ Two texts side by side. What does not depend on how it is drawn is in dngdiff.pas.
  Included by dngapp.pas; the terminal interface has the same keys in DIFFVIEW.PAS. }

{ Compares the text of the editor with its file, two marked files, or the files under the two cursors }
procedure TApp.CompareFiles;
var
  A, B, Why: AnsiString;
  L: TStrings_;
  E: PEntry;
  X: TCompare;
  Raw: RawByteString;
  I: Integer;
begin
  if (Screen = scEdit) and (Doc <> nil) then
  begin
    if not Doc.Modified then begin Say('Nothing has changed since it was saved'); Exit end;
    X := TCompare.Create;
    Raw := '';
    LoadBytes(Doc.Path, 32 shl 20, Raw);
    X.SetText(0, 'Saved: ' + Doc.Path, Raw);
    X.SetText(1, 'Now: ' + Doc.Path, Doc.Bytes);
    ShowCompare(X);
    Exit;
  end;
  A := ''; B := '';
  L := nil;
  if P[Act].Marked > 0 then L := P[Act].Selection;
  if Length(L) = 2 then begin A := L[0]; B := L[1] end
  else begin
    E := P[Act].Now_;
    if (E <> nil) and (E^.Kind <> kUp) and not E^.IsDir then A := JoinPath(P[Act].Path, E^.Name);
    { the file with the same name, or that under the other cursor }
    if A <> '' then
      for I := 0 to High(P[1 - Act].E) do
        if SameName(P[1 - Act].E[I].Name, NameOf(A)) and not P[1 - Act].E[I].IsDir then B := JoinPath(P[1 - Act].Path, P[1 - Act].E[I].Name);
    if (B = '') or SameName(A, B) then
    begin
      B := '';
      E := P[1 - Act].Now_;
      if (E <> nil) and (E^.Kind <> kUp) and not E^.IsDir then B := JoinPath(P[1 - Act].Path, E^.Name);
    end;
    { the left panel stays at the left }
    if (Act = 1) and (B <> '') then begin Why := A; A := B; B := Why end;
  end;
  if (A = '') or (B = '') or SameName(A, B) then begin Say('Mark two files, or put the cursor of each panel on a file'); Exit end;
  if InSpot(A) or InSpot(B) then begin Say('This works with files of this computer. Copy them out first.', True); Exit end;
  X := TCompare.Create;
  Why := X.Open(A, B);
  if Why <> '' then begin X.Free; Say(Why); Exit end;
  if X.Hunks = nil then if X.Doc[0].Raw = X.Doc[1].Raw then Say('They are the same') else Say('They have the same text. Only the ends of lines or the encoding differ')
  else begin Msg := ''; MsgBad := False end;
  ShowCompare(X);
end;

{ X belongs to the page from now on }
procedure TApp.ShowCompare(X: TCompare);
var
  Told: AnsiString;
begin
  Told := Msg;
  GoHome;
  Cmr := X;
  CpLeave := False;
  Screen := scDiff;
  Msg := Told;
  Settle;
  Dirty := True;
end;

procedure TApp.CloseCompare;
begin
  if Cmr.Modified then
  begin
    Confirm(cfDiffSave, 'Save the changes?', [], ['Save', 'Discard', 'Cancel'], False);
    Exit;
  end;
  FreeAndNil(Cmr);
  Screen := scPanels;
  Msg := ''; MsgBad := False;
  Refresh;
end;

procedure TApp.SaveCompare;
var
  I: Integer;
  Why: AnsiString;
begin
  if not Cmr.Modified then begin Say('Nothing has changed'); Exit end;
  Why := '';
  for I := 0 to 1 do
    if (Why = '') and Cmr.Doc[I].Modified then
      if (I <> Cmr.PutSide) and (Cmr.Doc[I].Time <> 0) and Cmr.Doc[I].Stale and not CpLeave then
      begin
        CpLeave := True;
        Say('Another program has changed ' + NameOf(Cmr.Name[I]) + '. ' + KeyName('Ctrl+S') + ' once more replaces it', True);
        Exit;
      end
      else Why := Cmr.Save(I);
  CpLeave := False;
  if Why <> '' then Say(Why, True) else Say('Saved');
end;

{ ---- drawing ---- }

{ The colours of line L of a text, when lines are asked for one after the other. Blk, At_: what is known from the last one }
function TApp.LineSpans(DC: TDoc; L: Integer; var Blk: Boolean; var At_: Integer): TSpans;
var
  Ext: AnsiString;
begin
  Result := nil;
  if (DC.Kind <> kCode) or (L < 0) then Exit;
  Ext := ExtOf(NameOf(DC.Path));
  if Ext = '' then Ext := LowerU(NameOf(DC.Path));
  if (At_ < 0) or (At_ > L) or (L - At_ > 400) then begin At_ := Max(L - 400, 0); Blk := False end;
  while At_ <= L do
  begin
    if Length(DC.Lines[At_]) < 2000 then Result := Highlight(DC.Lines[At_], DC.Kind, Ext, Blk) else Result := nil;
    Inc(At_);
  end;
end;

{ One line, with the parts of it that differ on a stronger ground }
procedure TApp.DiffLine(X, Y, LeftCol, NCols: Integer; const Line: AnsiString; const Sp: TSpans; const Pt_: dngdiff.TParts; Tint: TColor);
var
  I, A, B, Cell: Integer;
begin
  Cell := MonoCell(fs * S);
  for I := 0 to High(Pt_) do
  begin
    A := LineX(Line, Pt_[I].P - 1) - LeftCol * Cell;
    B := LineX(Line, Pt_[I].P + Pt_[I].L - 1) - LeftCol * Cell;
    if A > B then begin Inc(A, B); B := A - B; Dec(A, B) end;
    A := Max(A, 0); B := Min(B, NCols * Cell);
    if B > A then C.Round(X + A - D(1), Y + D(1), B - A + D(2), D(18), R_(3), WithAlpha(Tint, 90));
  end;
  DrawCode(X, Y + D(14.5), LeftCol, NCols, Line, Sp, T.Text);
end;

procedure TApp.DrawCompare;
var
  R, H1: TRect;
  I, K, X, Y, LH, Cell, Gut, Mid, W_, Cols, Hunk, L, N, Y0, Y1: Integer;
  Num, Info: AnsiString;
  PL: array[0..1] of dngdiff.TParts;
  Blk: array[0..1] of Boolean;
  At_: array[0..1] of Integer;
  Tint: TColor;
  Sp: TSpans;
begin
  Cmr.Make;
  N := Length(Cmr.Hunks);
  if N = 0 then Info := 'No differences' else Info := Plural(N, 'difference', 'differences');
  Hunk := Cmr.Here;
  if (Hunk >= 0) and (N > 1) then Info := IntToStr(Hunk + 1) + ' of ' + IntToStr(N);
  if Cmr.Loose then Info := Info + ', without spaces';
  DrawDocHead(icCompare, 'Compare', Info, T.Accent);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  if Msg <> '' then Dec(R.H, D(32));
  Mid := D(38);
  Dec(R.W, D(16));
  W_ := (R.W - Mid) div 2;
  { the names }
  for K := 0 to 1 do
  begin
    H1 := RectOf(R.X + K * (W_ + Mid), R.Y, W_, D(30));
    if K = Cmr.Side then begin C.Round(H1.X, H1.Y, H1.W, H1.H, R_(7), T.Raised); C.Frame(H1.X, H1.Y, H1.W, H1.H, R_(7), 1.5 * S, Mix(T.Line, T.Accent, 190)) end;
    X := H1.X + D(12);
    I := H1.W - D(24);
    if Cmr.Doc[K].Modified then begin C.Round(X, H1.Y + D(12), D(7), D(7), D(3.5), T.Mark); Inc(X, D(14)); Dec(I, D(14)) end;
    if Cmr.Fixed[K] then Tint := T.Dim else Tint := T.Text;
    Txt(faSemi, fs, X, H1.Y + D(20), FitText(faSemi, fs * S, Cmr.Name[K], I, fitMiddle), Tint);
    Hit(H1, hkSide, K, 0);
  end;
  Inc(R.Y, D(36)); Dec(R.H, D(36));
  LH := D(20);
  Cell := MonoCell(fs * S);
  Str(Max(Cmr.Doc[0].Count, Cmr.Doc[1].Count), Num);
  Gut := (Max(Length(Num), 3) + 2) * Cell;
  Cols := Max((W_ - Gut - D(14)) div Cell, 1);
  CpRows := Max((R.H - D(12)) div LH, 1);
  if Cmr.Cur < Cmr.Top then Cmr.Top := Cmr.Cur;
  if Cmr.Cur >= Cmr.Top + CpRows then Cmr.Top := Cmr.Cur - CpRows + 1;
  Cmr.Top := Max(Min(Cmr.Top, Length(Cmr.Rows) - CpRows), 0);
  for K := 0 to 1 do
  begin
    H1 := RectOf(R.X + K * (W_ + Mid), R.Y, W_, R.H);
    C.Round(H1.X, H1.Y, H1.W, H1.H, R_(10), T.Panel);
    if K = Cmr.Side then C.Frame(H1.X, H1.Y, H1.W, H1.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190)) else C.Frame(H1.X, H1.Y, H1.W, H1.H, R_(10), S, T.Line);
    Blk[K] := False; At_[K] := -1;
  end;
  C.Clip(RectOf(R.X, R.Y + D(4), R.W, R.H - D(8)));
  Y0 := -1; Y1 := -1;
  for I := Cmr.Top to Min(Cmr.Top + CpRows - 1, High(Cmr.Rows)) do
  begin
    Y := R.Y + D(6) + (I - Cmr.Top) * LH;
    if Cmr.Rows[I].Skip > 0 then
    begin
      for K := 0 to 1 do
      begin
        X := R.X + K * (W_ + Mid);
        C.Fill(X + D(2), Y, W_ - D(4), LH, WithAlpha(T.Text, 9));
        Txt(faSans, fsS + 0.5, X + Gut + D(6), Y + D(14.5), Plural(Cmr.Rows[I].Skip, 'equal line', 'equal lines'), T.Faint);
      end;
      if I = Cmr.Cur then C.Frame(R.X + Cmr.Side * (W_ + Mid) + D(3), Y, W_ - D(6), LH, R_(4), S, T.Accent);
      Hit(RectOf(R.X, Y, R.W, LH), hkMail, I, 2);
      Continue;
    end;
    PL[0] := nil; PL[1] := nil;
    if (Cmr.Rows[I].Hunk >= 0) and (Cmr.Rows[I].L >= 0) and (Cmr.Rows[I].R >= 0) then Cmr.Parts(I, PL[0], PL[1]);
    if (Hunk >= 0) and (Cmr.Rows[I].Hunk = Hunk) then begin if Y0 < 0 then Y0 := Y; Y1 := Y + LH end;
    for K := 0 to 1 do
    begin
      X := R.X + K * (W_ + Mid);
      if K = 0 then begin L := Cmr.Rows[I].L; Tint := T.Bad end else begin L := Cmr.Rows[I].R; Tint := T.Good end;
      if Cmr.Rows[I].Hunk >= 0 then
        if L < 0 then C.Fill(X + D(2), Y, W_ - D(4), LH, WithAlpha(T.Text, 9)) else C.Fill(X + D(2), Y, W_ - D(4), LH, WithAlpha(Tint, 30));
      if (I = Cmr.Cur) and (K = Cmr.Side) then C.Frame(X + D(3), Y, W_ - D(6), LH, R_(4), S, T.Accent);
      if L >= 0 then
      begin
        Str(L + 1, Num);
        if I = Cmr.Cur then TxtR(faMono, fs - 1.5, X + Gut - Cell * 0.5, Y + D(14.5), Num, T.Text) else TxtR(faMono, fs - 1.5, X + Gut - Cell * 0.5, Y + D(14.5), Num, T.Faint);
        Sp := LineSpans(Cmr.Doc[K], L, Blk[K], At_[K]);
        DiffLine(X + Gut + D(6), Y, Cmr.Left, Cols, Cmr.Doc[K].Lines[L], Sp, PL[K], Tint);
      end;
      Hit(RectOf(X, Y, W_, LH), hkMail, I, K);
    end;
  end;
  C.NoClip;
  { between them: what belongs together, and the way to the other side }
  if Y0 >= 0 then
  begin
    X := R.X + W_;
    C.Fill(X, Y0, D(2), Y1 - Y0, T.Accent);
    C.Fill(X + Mid - D(2), Y0, D(2), Y1 - Y0, T.Accent);
    if not Cmr.Fixed[1] then
    begin
      H1 := RectOf(X + D(5), Y0, D(28), LH);
      if Hot(H1) then C.Round(H1.X, H1.Y, H1.W, H1.H, R_(5), T.Raised);
      C.Icon(icChevron, X + D(12), Y0 + D(3), D(14), T.Accent);
      Hit(H1, hkKey, kkRight, kmAlt);
    end;
    if not Cmr.Fixed[0] then
    begin
      Y := Y0 + LH * Ord(not Cmr.Fixed[1]);
      H1 := RectOf(X + D(5), Y, D(28), LH);
      if Hot(H1) then C.Round(H1.X, H1.Y, H1.W, H1.H, R_(5), T.Raised);
      C.Icon(icBefore, X + D(12), Y + D(3), D(14), T.Accent);
      Hit(H1, hkKey, kkLeft, kmAlt);
    end;
  end;
  { all of it at the right, with the differences where they are }
  if Cmr.Rows <> nil then
  begin
    X := R.X + R.W + D(6);
    C.Round(X, R.Y, D(10), R.H, 3 * S, T.PanelOff);
    I := 0;
    while I <= High(Cmr.Rows) do
    begin
      if Cmr.Rows[I].Hunk < 0 then begin Inc(I); Continue end;
      K := I;
      while (K <= High(Cmr.Rows)) and (Cmr.Rows[K].Hunk = Cmr.Rows[I].Hunk) do Inc(K);
      Tint := T.Mark;
      if Cmr.Rows[I].L < 0 then Tint := T.Good else if Cmr.Rows[I].R < 0 then Tint := T.Bad;
      Y := R.Y + Int64(I) * R.H div Length(Cmr.Rows);
      C.Fill(X + D(2), Y, D(6), Max(Int64(K - I) * R.H div Length(Cmr.Rows), D(2)), Tint);
      I := K;
    end;
    if Length(Cmr.Rows) > CpRows then
      C.Frame(X, R.Y + Int64(Cmr.Top) * R.H div Length(Cmr.Rows), D(10), Max(Int64(CpRows) * R.H div Length(Cmr.Rows), D(8)), 3 * S, S, T.Dim);
    Hit(RectOf(X - D(3), R.Y, D(16), R.H), hkRow, 0, 0);
    CpBar := RectOf(X, R.Y, D(10), R.H);
  end;
  if Msg <> '' then DrawShell(R.Y + R.H + D(5));
  if C.W < D(900) then BarCells(['Esc', 'Space', 'Alt+Left', 'Alt+Right', 'F2', 'F9'], ['Close', 'Next', 'Take left', 'Take right', 'Save', 'Differences'])
  else BarCells(['Esc', 'Space', 'Alt+Left', 'Alt+Right', 'Ctrl+Z', 'F2', 'F4', 'F9'],
                ['Close', 'Next', 'To the left', 'To the right', 'Undo', 'Save', 'Edit', OnlyWord(Cmr.Only)]);
end;

function TApp.OnlyWord(On_: Boolean): AnsiString;
begin
  if On_ then Result := 'Everything' else Result := 'Differences';
end;

{ ---- keys and mouse ---- }

function TApp.CompareKey(K: Word; M: Byte): Boolean;
var
  Why, F: AnsiString;
  I, L: Integer;

  procedure Next_(Dir: Integer);
  begin
    if Cmr.Next_(Dir) then
    begin
      { with some of what is around it }
      if (Cmr.Cur < Cmr.Top + 3) or (Cmr.Cur > Cmr.Top + CpRows * 2 div 3) then Cmr.Top := Cmr.Cur - CpRows div 3;
      Exit;
    end;
    if Cmr.Hunks = nil then Say('No differences') else if Dir > 0 then Say('This is the last difference') else Say('This is the first difference');
  end;

  procedure Take(From: Integer);
  begin
    Why := Cmr.Take(From);
    if Why <> '' then Say(Why, True) else if Cmr.Hunks = nil then Say('They are the same now. F2 saves');
  end;

begin
  Result := True;
  if (K <> kkF2) and (K <> Ord('S')) then CpLeave := False;
  if MsgBad and (K <> kkEsc) or (Msg <> '') and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  if M = kmAlt then
    case K of
      kkDown: begin Next_(1); Exit end;
      kkUp: begin Next_(-1); Exit end;
      kkLeft: begin Take(1); Exit end;
      kkRight: begin Take(0); Exit end;
    end;
  if M = kmCtrl then
    case K of
      Ord('S'): begin SaveCompare; Exit end;
      Ord('Z'): begin Cmr.Undo; Exit end;
      Ord('R'): begin Cmr.Reload; Say('Read again'); Exit end;
      Ord('C'):
        begin
          I := Cmr.Here; F := '';
          if I < 0 then F := Cmr.Line(Cmr.Side, Cmr.Cur)
          else
            for L := 0 to High(Cmr.Rows) do
              if Cmr.Rows[L].Hunk = I then
                if (Cmr.Side = 0) and (Cmr.Rows[L].L >= 0) or (Cmr.Side = 1) and (Cmr.Rows[L].R >= 0) then F := F + Cmr.Line(Cmr.Side, L) + #10;
          ClipPut(F);
          Say('Copied');
          Exit;
        end;
      kkHome: begin Cmr.GoRow(0); Exit end;
      kkEnd: begin Cmr.GoRow(High(Cmr.Rows)); Exit end;
    end;
  if (M = kmShift) and (K = kkF9) then begin Cmr.Loose := not Cmr.Loose; Cmr.Make; Exit end;
  if M <> 0 then Exit(False);
  case K of
    kkEsc, kkF10: CloseCompare;
    kkUp: Cmr.Step(-1);
    kkDown: Cmr.Step(1);
    kkPgUp: Cmr.Step(1 - Max(CpRows, 2));
    kkPgDn: Cmr.Step(Max(CpRows, 2) - 1);
    kkHome: begin Cmr.Left := 0; Cmr.GoRow(0) end;
    kkEnd: Cmr.GoRow(High(Cmr.Rows));
    kkLeft: Cmr.Left := Max(Cmr.Left - 8, 0);
    kkRight: Inc(Cmr.Left, 8);
    kkTab: Cmr.Side := 1 - Cmr.Side;
    kkSpace, kkEnter: Next_(1);
    kkBack: Next_(-1);
    kkF2: SaveCompare;
    kkF9: begin Cmr.Only := not Cmr.Only; Cmr.Make end;
    kkF5: begin Take(Cmr.Side); Exit end;
    kkF4:
      begin
        F := Cmr.Doc[Cmr.Side].Path;
        if (Cmr.Doc[Cmr.Side].Time = 0) or not Exists(F) then begin Say('This side is not a file', True); Exit end;
        if Cmr.Modified then begin Say('Save it first', True); Exit end;
        L := -1;
        for I := Cmr.Cur downto 0 do
        begin
          if I > High(Cmr.Rows) then Continue;
          if Cmr.Side = 0 then L := Cmr.Rows[I].L else L := Cmr.Rows[I].R;
          if L >= 0 then Break;
        end;
        GoHome;
        if not GoFile(F, True) then ShowDoc(F, True);
        if (Screen = scEdit) and (Doc <> nil) and (L >= 0) and (L < Doc.Count) then begin Doc.Move_(0, L, False); SeeCaret end;
        Settle;
      end;
  else Result := False;
  end;
end;

procedure TApp.ComparePress(const H: THit; const E: TEvent);
begin
  case H.Kind of
    hkSide: Cmr.Side := H.A;
    hkMail:
      if H.B = 2 then begin Cmr.Only := False; Cmr.GoRow(H.A); Cmr.Make end
      else begin Cmr.GoRow(H.A); Cmr.Side := H.B end;
    hkRow: if Cmr.Rows <> nil then begin Cmr.GoRow(Int64(E.Y - CpBar.Y) * Length(Cmr.Rows) div Max(CpBar.H, 1)); Cmr.Top := Cmr.Cur - CpRows div 2 end;
  end;
end;
