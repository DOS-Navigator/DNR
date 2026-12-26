{ Excel workbooks: a grid of cells to read, find in and copy from. What does not depend on how
  it is drawn is in dngsheet.pas. Included by dngapp.pas; the terminal interface has the same
  keys in SHEETVW.PAS. }

const
  GdRow = 25;                              { how high a row is }

{ The document has been read, and turned out to be a workbook }
procedure TApp.GdOpened;
var
  F, Why: AnsiString;
begin
  Bk := TBook.Create(Pd);
  if Bk.Load then begin Screen := scSheet; Dirty := True; Exit end;
  F := Pd.Path; Why := Pd.Err;
  PdReset;
  ShowDoc(F, False);
  Say('Shown as plain bytes: ' + Why, True);
end;

{ The engine has ended, which happens with a damaged file }
function TApp.GdGone: Boolean;
begin
  Result := Pd.Gone;
  if not Result then Exit;
  Say('The reader stopped at ' + PdName + '. The file may be damaged.', True);
  PdReset; Screen := scPanels; Ov := ovNone;
end;

{ Letters that can be read on Paper, in the colour of the file where that is possible }
function GdInk(Want: LongInt; Paper, Else_: TColor): TColor;
begin
  if Want >= 0 then
  begin
    Result := TColor($FF000000 or LongWord(Want));
    if Contrast(Result, Paper) >= 3 then Exit;
  end;
  Result := Else_;
  if Contrast(Result, Paper) >= 4 then Exit;
  Result := $FF101418;
  if Contrast(Result, Paper) < Contrast($FFFFFFFF, Paper) then Result := $FFFFFFFF;
end;

{ Pixels for a column }
function TApp.GdWide(B: TBook; I: Integer): Integer;
begin
  Result := Round(B.Wide(I, 3, 48) * TW(faSans, fs, '0')) + D(18);
end;

procedure TApp.GdSee;
var
  X, I: Integer;
begin
  if Bk.Row >= Bk.Heads then
  begin
    if Bk.Row < Bk.Top then Bk.Top := Bk.Row;
    if Bk.Row >= Bk.Top + GdRows then Bk.Top := Bk.Row - GdRows + 1;
  end;
  if Bk.Col < Bk.Left then Bk.Left := Bk.Col;
  repeat
    X := 0;
    for I := Bk.Left to Bk.Col do Inc(X, GdWide(Bk, I));
    if (X <= GdArea.W) or (Bk.Left >= Bk.Col) then Break;
    Inc(Bk.Left);
  until False;
  GdLimit;
end;

procedure TApp.GdLimit;
begin
  if Bk.Top > Bk.Rows - GdRows then Bk.Top := Bk.Rows - GdRows;
  if Bk.Top < Bk.Heads then Bk.Top := Bk.Heads;
  if Bk.Left > Bk.Cols - 1 then Bk.Left := Bk.Cols - 1;
  if Bk.Left < 0 then Bk.Left := 0;
end;

{ The cells of B in R. Live: it is the screen, with a cursor; otherwise a preview }
procedure TApp.GdCells(B: TBook; const R: TRect; Live: Boolean);
type
  TShown = record N, At_, Size: Integer end;
var
  Co, Ro: array of TShown;
  A, Q, Q1: TRect;
  I, J, K, X, Y, HW, HH, RH: Integer;
  Paper, Lines, Ink, Heading: TColor;
  Ch: TCells;
  Cur_: Boolean;

  function ColAt(N: Integer): Integer;       { where a column begins, also left of the screen }
  var
    K: Integer;
  begin
    if N >= B.Left then
    begin
      Result := A.X + A.W;
      if N - B.Left <= High(Co) then Exit(Co[N - B.Left].At_);
      Result := Co[High(Co)].At_;
      for K := Co[High(Co)].N to N - 1 do Inc(Result, GdWide(B, K));
      Exit;
    end;
    Result := A.X;
    for K := N to B.Left - 1 do Dec(Result, GdWide(B, K));
  end;

  procedure Letters(P: PGridCell; const Z: TRect; W_: Integer; On_: TColor);
  var
    Face: TFace;
    Fg: TColor;
    L: AnsiString;
    Wt, X0: Double;
    Base: Integer;
  begin
    if P^.Bold then Face := faSemi else Face := faSans;
    Fg := GdInk(P^.Fore, On_, Ink);
    if P^.Link and (P^.Fore < 0) then Fg := GdInk(LongInt(T.Accent and $FFFFFF), On_, Ink);
    L := P^.Text;
    { digits that are equally wide stand below each other }
    Wt := TextW(Face, fs * S, L, P^.Align = 'r');
    if Wt > W_ - D(14) then begin L := FitText(Face, fs * S, L, W_ - D(14), fitEnd); Wt := TextW(Face, fs * S, L, P^.Align = 'r') end;
    X0 := Z.X + D(8);
    if P^.Align = 'r' then X0 := Z.X + W_ - D(8) - Wt
    else if P^.Align = 'c' then X0 := Z.X + (W_ - Wt) / 2;
    Base := Z.Y + Z.H div 2 + D(4.5);
    Txt(Face, fs, X0, Base, L, Fg, P^.Align = 'r');
    if P^.Link then C.Fill(Round(X0), Base + D(2), Round(Wt), D(1), Fg);
  end;

  procedure Corner(P: PGridCell; const Z: TRect);
  var
    K: Integer;
  begin
    if (P = nil) or not P^.Note then Exit;
    for K := 0 to D(6) do C.Fill(Z.X + Z.W - D(6) + K - 1, Z.Y + K, D(6) - K + 1, 1, T.Mark);
  end;

  procedure OneCell(I, J: Integer);
  var
    P, P0: PGridCell;
    M: TCells;
    Z: TRect;
    K, W_, X0: Integer;
    On_: TColor;
    Wt: Double;
  begin
    Z := RectOf(Co[J].At_, Ro[I].At_, Co[J].Size, Ro[I].Size);
    P := B.Cell(Ro[I].N, Co[J].N);
    if B.Merge(Ro[I].N, Co[J].N, M) then
    begin
      { drawn once, from the first part of it that can be seen }
      if (J > 0) and (Co[J].N > M.C0) then Exit;
      if (I > 0) and (Ro[I].N > M.R0) and (Ro[I - 1].N >= M.R0) then Exit;
      P := B.Cell(M.R0, M.C0);
      Z.X := ColAt(M.C0);
      Z.W := ColAt(M.C1 + 1) - Z.X;
      K := I;
      while (K < High(Ro)) and (Ro[K + 1].N <= M.R1) do Inc(K);
      Z.H := Ro[K].At_ + Ro[K].Size - Z.Y;
      On_ := Paper;
      if (P <> nil) and (P^.Back >= 0) then On_ := TColor($FF000000 or LongWord(P^.Back));
      C.Fill(Z.X, Z.Y, Z.W - 1, Z.H - 1, On_);
      if P <> nil then begin Letters(P, Z, Z.W, On_); Corner(P, Z) end;
      Exit;
    end;
    if (P <> nil) and (P^.Text <> '') then
    begin
      On_ := Paper;
      if P^.Back >= 0 then On_ := TColor($FF000000 or LongWord(P^.Back));
      W_ := Z.W;
      if P^.Align = 'l' then
      begin
        { a long text goes on over empty cells }
        if P^.Bold then Wt := TW(faSemi, fs, P^.Text) else Wt := TW(faSans, fs, P^.Text);
        K := J + 1;
        while (W_ < Wt + D(16)) and (K <= High(Co)) and B.Free_(Ro[I].N, Co[K].N) do
        begin
          P0 := B.Cell(Ro[I].N, Co[K].N);
          if P0 = nil then C.Fill(Co[K].At_ - 1, Z.Y, 1, Z.H - 1, On_);
          Inc(W_, Co[K].Size);
          Inc(K);
        end;
      end;
      Letters(P, Z, W_, On_);
    end
    else if J = 0 then
    begin
      { a text that begins left of the screen }
      P0 := B.Before(Ro[I].N, Co[0].N);
      if P0 <> nil then
      begin
        X0 := ColAt(P0^.Col);
        Wt := TW(faSans, fs, P0^.Text) + D(16);
        W_ := Z.X + Z.W - X0;
        K := 1;
        while (W_ < Wt) and (K <= High(Co)) and B.Free_(Ro[I].N, Co[K].N) do begin Inc(W_, Co[K].Size); Inc(K) end;
        if X0 + Wt > A.X then begin Z.X := X0; Letters(P0, Z, W_, Paper) end;
      end;
    end;
    if (P <> nil) and P^.Note then Corner(P, RectOf(Co[J].At_, Ro[I].At_, Co[J].Size, Ro[I].Size));
  end;

begin
  RH := D(GdRow);
  HH := D(24);
  HW := Round(TW(faSans, fsS, IntToStr(B.Rows + 1))) + D(18);
  if HW < D(38) then HW := D(38);
  Paper := T.Panel; Lines := Mix(T.Panel, T.Line, 170); Ink := T.Text;
  if GdPaper then begin Paper := $FFFFFFFF; Lines := $FFD5DBE0; Ink := $FF101418 end;
  Heading := Mix(T.PanelOff, T.Line, 90);
  A := RectOf(R.X + HW, R.Y + HH, R.W - HW, R.H - HH);
  if Live then
  begin
    GdArea := A;
    GdRows := A.H div RH - B.Heads;
    if GdRows < 1 then GdRows := 1;
    if GdMoved then begin GdMoved := False; GdSee end else GdLimit;
  end;
  C.Clip(R);
  C.Fill(A.X, A.Y, A.W, A.H, T.PanelOff);
  { which columns and rows can be seen }
  Co := nil; Ro := nil;
  X := A.X; I := B.Left;
  while (X < A.X + A.W) and (I < B.Cols) do
  begin
    SetLength(Co, Length(Co) + 1);
    Co[High(Co)].N := I; Co[High(Co)].At_ := X; Co[High(Co)].Size := GdWide(B, I);
    Inc(X, Co[High(Co)].Size); Inc(I);
  end;
  Y := A.Y; I := 0;
  if B.Heads = 0 then I := B.Top;
  while (Y < A.Y + A.H) and (I < B.Rows) do
  begin
    SetLength(Ro, Length(Ro) + 1);
    Ro[High(Ro)].N := I; Ro[High(Ro)].At_ := Y; Ro[High(Ro)].Size := RH;
    Inc(Y, RH); Inc(I);
    if I = B.Heads then I := B.Top;
  end;
  { the heading row lies outside the block when one has scrolled far: it is fetched once and kept }
  if (B.Heads > 0) and (B.Top > 1) then GdHeading(B);
  B.Need(B.Top, B.Left, Length(Ro), Length(Co) + 1);
  if (Pd <> nil) and Live and Pd.Gone then begin C.NoClip; Exit end;
  Ch := B.Chosen;

  { paper and lines }
  C.Fill(A.X, A.Y, X - A.X, Y - A.Y, Paper);
  for I := 0 to High(Ro) do C.Fill(A.X, Ro[I].At_ + RH - 1, X - A.X, 1, Lines);
  for J := 0 to High(Co) do C.Fill(Co[J].At_ + Co[J].Size - 1, A.Y, 1, Y - A.Y, Lines);
  C.Clip(A);
  for I := 0 to High(Ro) do
    if (I >= B.Heads) or (B.Top = B.Heads) then
    begin
      for J := 0 to High(Co) do
      begin
        K := -1;
        if B.Cell(Ro[I].N, Co[J].N) <> nil then K := B.Cell(Ro[I].N, Co[J].N)^.Back;
        if K >= 0 then C.Fill(Co[J].At_, Ro[I].At_, Co[J].Size - 1, RH - 1, TColor($FF000000 or LongWord(K)));
      end;
      for J := 0 to High(Co) do OneCell(I, J);
    end;
  { the heading that stays in sight }
  if (B.Heads > 0) and (B.Top > B.Heads) and (Ro <> nil) then
    for J := 0 to High(Co) do
      if Co[J].N <= High(GdHead) then
        with GdHead[Co[J].N] do
        begin
          Q := RectOf(Co[J].At_, Ro[0].At_, Co[J].Size, RH);
          Ink := T.Text;
          if GdPaper then Ink := $FF101418;
          I := LongInt(Paper and $FFFFFF);
          if Back >= 0 then I := Back;
          C.Fill(Q.X, Q.Y, Q.W - 1, Q.H - 1, TColor($FF000000 or LongWord(I)));
          if Text <> '' then Letters(@GdHead[Co[J].N], Q, Q.W, TColor($FF000000 or LongWord(I)));
        end;
  if (B.Heads > 0) and (Ro <> nil) then C.Fill(A.X, Ro[0].At_ + RH - D(1), X - A.X, D(1.5), T.Dim);

  { what is chosen, and the cursor }
  if Live then
  begin
    Q1 := RectOf(0, 0, 0, 0);
    for I := 0 to High(Ro) do
      for J := 0 to High(Co) do
      begin
        Cur_ := (Ro[I].N >= Ch.R0) and (Ro[I].N <= Ch.R1) and (Co[J].N >= Ch.C0) and (Co[J].N <= Ch.C1);
        if Cur_ and B.Several then C.Fill(Co[J].At_, Ro[I].At_, Co[J].Size, RH, WithAlpha(T.Accent, 46));
        if (Ro[I].N = B.Row) and (Co[J].N = B.Col) then Q1 := RectOf(Co[J].At_, Ro[I].At_, Co[J].Size, RH);
      end;
    if B.Merge(B.Row, B.Col, Ch) then
      for I := 0 to High(Ro) do
        if (Ro[I].N >= Ch.R0) and (Ro[I].N <= Ch.R1) then
        begin
          Q.X := ColAt(Ch.C0); Q.W := ColAt(Ch.C1 + 1) - Q.X;
          if Q1.W = 0 then Q1 := RectOf(Q.X, Ro[I].At_, Q.W, 0)
          else if Q1.Y > Ro[I].At_ then Q1.Y := Ro[I].At_;
          Q1.X := Q.X; Q1.W := Q.W; Q1.H := Ro[I].At_ + RH - Q1.Y;
        end;
    GdCur := Q1;
    if Q1.W > 0 then
    begin
      C.Frame(Q1.X - D(1), Q1.Y - D(1), Q1.W + D(1), Q1.H + D(1), 0, 2 * S, Paper);
      C.Frame(Q1.X - D(1), Q1.Y - D(1), Q1.W + D(1), Q1.H + D(1), 0, 2 * S, T.Accent);
    end;
    Ch := B.Chosen;
  end;

  { the letters above and the numbers beside }
  C.Clip(R);
  C.Fill(R.X, R.Y, R.W, HH, Heading);
  C.Fill(R.X, R.Y, HW, R.H, Heading);
  C.Clip(RectOf(A.X, R.Y, A.W, HH));
  for J := 0 to High(Co) do
  begin
    Cur_ := Live and (Co[J].N >= Ch.C0) and (Co[J].N <= Ch.C1);
    if Cur_ then C.Fill(Co[J].At_, R.Y, Co[J].Size - 1, HH, T.Accent);
    Ink := T.Dim;
    if Cur_ then Ink := T.OnAccent;
    Txt(faSans, fsS + 0.5, Co[J].At_ + (Co[J].Size - TW(faSans, fsS + 0.5, ColName(Co[J].N))) / 2, R.Y + D(16.5), ColName(Co[J].N), Ink);
    C.Fill(Co[J].At_ + Co[J].Size - 1, R.Y + D(5), 1, HH - D(10), T.Line);
  end;
  C.Clip(RectOf(R.X, A.Y, HW, A.H));
  for I := 0 to High(Ro) do
  begin
    Cur_ := Live and (Ro[I].N >= Ch.R0) and (Ro[I].N <= Ch.R1);
    if Cur_ then C.Fill(R.X, Ro[I].At_, HW, RH - 1, T.Accent);
    Ink := T.Dim;
    if Cur_ then Ink := T.OnAccent;
    TxtR(faSans, fsS + 0.5, A.X - D(8), Ro[I].At_ + D(17), IntToStr(Ro[I].N + 1), Ink, True);
  end;
  C.NoClip;
end;

{ The first row, for when it is no longer near the others }
procedure TApp.GdHeading(B: TBook);
var
  I: Integer;
  Cl: PGridCell;
begin
  if (GdHeadOf = B.Cur) and (GdHeadBook = B) and (B.Left + 200 < GdHeadTo) then Exit;
  GdHeadOf := B.Cur; GdHeadBook := B;
  GdHeadTo := B.Left + 400;
  if GdHeadTo >= B.Cols then GdHeadTo := MaxInt;
  GdHead := nil;
  I := B.Left + 400;
  if I > B.Cols then I := B.Cols;
  SetLength(GdHead, I);
  B.Need(0, 0, 1, I);
  for I := 0 to High(GdHead) do
  begin
    Cl := B.Cell(0, I);
    if Cl <> nil then GdHead[I] := Cl^ else begin GdHead[I] := Default(TGridCell); GdHead[I].Align := 'l'; GdHead[I].Fore := -1; GdHead[I].Back := -1 end;
  end;
end;

{ What does not fit into the cell under the cursor: its whole text, a note, a link }
procedure TApp.GdPeek(const R: TRect);
var
  I_: TCellInfo;
  L: TStrings_;
  X, Y, W_, H_, K, Most: Integer;
  Cl: PGridCell;

  { S in lines that are at most Most pixels wide }
  procedure Wrap_(S: AnsiString);
  var
    N, Cut, Last: Integer;
  begin
    while (S <> '') and (Length(L) < 14) do
    begin
      N := 1; Last := 0;
      if TW(faSans, fs, S) <= Most then N := Length(S) + 1
      else begin
        Cut := 1;
        while Cut <= Length(S) do
        begin
          Inc(Cut);
          while (Cut <= Length(S)) and (Ord(S[Cut]) and $C0 = $80) do Inc(Cut);
          if TW(faSans, fs, Copy(S, 1, Cut - 1)) > Most then Break;
          N := Cut;
          if (Cut <= Length(S)) and (S[Cut] = ' ') then Last := Cut;
        end;
        if Last > 0 then N := Last;
        if N = 1 then N := 2;
      end;
      Push(L, Trim(Copy(S, 1, N - 1)));
      S := TrimLeft(Copy(S, N, MaxInt));
    end;
    if S <> '' then L[High(L)] := L[High(L)] + '...';
  end;

begin
  if (GdCur.W = 0) or Bk.Several then Exit;
  I_ := Bk.Info;
  L := nil;
  Most := D(400);
  if Most > R.W - D(60) then Most := R.W - D(60);
  Cl := Bk.Cell(Bk.Row, Bk.Col);
  if (Cl <> nil) and (TW(faSans, fs, I_.Text) > GdCur.W - D(12)) then
    if (Cl^.Align <> 'l') or (GdCur.X + TW(faSans, fs, I_.Text) > R.X + R.W - D(16)) or not Bk.Free_(Bk.Row, Bk.Col + 1) or (Length(I_.Text) > 90) then Wrap_(I_.Text);
  if I_.Note <> '' then begin if L <> nil then Push(L, ''); Push(L, #1'Note'); Wrap_(I_.Note) end;
  if I_.Link <> '' then begin if L <> nil then Push(L, ''); Push(L, #1'Enter opens'); Wrap_(I_.Link) end;
  if L = nil then Exit;
  W_ := D(120);
  for K := 0 to High(L) do if Round(TW(faSans, fs, L[K])) + D(28) > W_ then W_ := Round(TW(faSans, fs, L[K])) + D(28);
  H_ := D(16);
  for K := 0 to High(L) do if L[K] = '' then Inc(H_, D(8)) else Inc(H_, D(20));
  X := GdCur.X; Y := GdCur.Y + GdCur.H + D(5);
  if X < R.X + D(6) then X := R.X + D(6);
  if X + W_ > R.X + R.W - D(6) then X := R.X + R.W - D(6) - W_;
  if Y + H_ > R.Y + R.H - D(6) then Y := GdCur.Y - H_ - D(6);
  if Y < R.Y + D(6) then Y := R.Y + D(6);
  C.Shadow(X, Y, W_, H_, R_(8), D(16), D(4), 40 + 50 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(8), T.Raised);
  C.Frame(X, Y, W_, H_, R_(8), S, T.Line);
  Inc(Y, D(8));
  for K := 0 to High(L) do
  begin
    if L[K] = '' then begin Inc(Y, D(8)); Continue end;
    if L[K][1] = #1 then Txt(faSans, fsS + 0.5, X + D(14), Y + D(14), Copy(L[K], 2, MaxInt), T.Dim)
    else Txt(faSans, fs, X + D(14), Y + D(14), L[K], T.Text);
    Inc(Y, D(20));
  end;
end;

{ The names of the sheets below the grid }
procedure TApp.GdTabs(const R: TRect);
var
  I, X, W_, Total: Integer;
  Q: TRect;
  L: AnsiString;
  Fg: TColor;

  function Size(N: Integer): Integer;
  begin
    Size := Round(TW(faSemi, fs, FitText(faSemi, fs * S, Bk.S[N].Name, D(220), fitMiddle))) + D(26);
  end;

begin
  { the one that is shown must be there }
  if GdTab > Bk.Cur then GdTab := Bk.Cur;
  repeat
    Total := 0;
    for I := GdTab to Bk.Cur do if not Bk.S[I].Hidden or (I = Bk.Cur) then Inc(Total, Size(I));
    if (Total <= R.W - D(20)) or (GdTab >= Bk.Cur) then Break;
    Inc(GdTab);
  until False;
  C.Clip(R);
  C.Fill(R.X, R.Y, R.W, D(1), T.Line);
  X := R.X + D(6);
  for I := GdTab to High(Bk.S) do
  begin
    if Bk.S[I].Hidden and (I <> Bk.Cur) then Continue;
    if X > R.X + R.W then Break;
    W_ := Size(I);
    Q := RectOf(X, R.Y + D(4), W_ - D(2), R.H - D(8));
    Fg := T.Dim;
    if I = Bk.Cur then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    L := FitText(faSemi, fs * S, Bk.S[I].Name, D(220), fitMiddle);
    if I = Bk.Cur then Txt(faSemi, fs, Q.X + D(12), Q.Y + Q.H div 2 + D(4.5), L, Fg) else Txt(faSans, fs, Q.X + D(12), Q.Y + Q.H div 2 + D(4.5), L, Fg);
    Hit(Q, hkSide, I, 0);
    Inc(X, W_);
  end;
  C.NoClip;
end;

procedure TApp.DrawSheet;
var
  R, G, B: TRect;
  Info, L: AnsiString;
  I_: TCellInfo;
  X: Double;
begin
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  if Msg <> '' then Dec(R.H, D(30));
  Info := Bk.Sums('cells', 'sum');
  if Info = '' then
  begin
    Info := Plural(Bk.S[Bk.Cur].Rows, 'row', 'rows') + ', ' + Plural(Bk.S[Bk.Cur].Cols, 'column', 'columns');
    if Length(Bk.S) > 1 then Info := 'Sheet ' + IntToStr(Bk.Cur + 1) + ' of ' + IntToStr(Length(Bk.S)) + ', ' + Info;
  end;
  DrawDocHead(icDoc, PdName, Info, T.Doc);
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  { the cell and what is really in it }
  B := RectOf(R.X + D(1), R.Y, R.W - D(2), D(34));
  I_ := Bk.Info;
  X := TW(faSemi, fs, Bk.Where);
  if X < D(56) then X := D(56);
  Txt(faSemi, fs, B.X + D(14), B.Y + D(22), Bk.Where, T.Text);
  C.Fill(B.X + D(26) + Round(X), B.Y + D(8), D(1), B.H - D(16), T.Line);
  L := I_.Formula;
  if L = '' then L := I_.Text;
  if not Bk.Several then
    Txt(faSans, fs, B.X + D(38) + X, B.Y + D(22), FitText(faSans, fs * S, L, B.W - D(56) - X, fitEnd), T.Text);
  G := RectOf(R.X + D(2), B.Y + B.H, R.W - D(16), R.H - B.H - D(36));
  if (Bk.S[Bk.Cur].Rows = 0) or (Bk.S[Bk.Cur].Cols = 0) then
  begin
    GdArea := G; GdRows := 1; GdCur.W := 0;
    if Bk.S[Bk.Cur].Chart then L := 'This sheet is a chart, which cannot be shown here.' else L := 'This sheet is empty.';
    C.Fill(G.X, G.Y, G.W + D(12), D(1), T.Line);
    Txt(faSans, fs, G.X + D(14), G.Y + D(30), L, T.Dim);
  end
  else begin
    GdCells(Bk, G, True);
    if GdGone then Exit;
    Hit(GdArea, hkText, 0, 0);
    if Ov = ovNone then GdPeek(G);
    DrawTrack(R.X + R.W - D(9), GdArea.Y + D(4), GdArea.H - D(8), Bk.Top - Bk.Heads, GdRows, Bk.Rows - Bk.Heads, True);
  end;
  GdTabs(RectOf(R.X + D(2), R.Y + R.H - D(35), R.W - D(4), D(34)));
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  if Msg <> '' then DrawShell(R.Y + R.H + D(1));
  if GdPaper then L := 'Theme colours' else L := 'White paper';
  BarCells(['Esc', 'Tab', 'Ctrl+L', 'Alt+F1', 'Ctrl+C', 'F7', 'Shift+F7', 'F8'],
           ['Close', 'Next sheet', 'Go to', 'Sheets', 'Copy', 'Find', 'Find next', L]);
end;

procedure TApp.GdCopy;
var
  L: AnsiString;
  N: Integer;
begin
  L := Bk.Copied(N);
  if N = 0 then begin Say('Not copied: ' + Pd.Err, True); Exit end;
  ClipPut(L);
  if N = 1 then Say('Copied ' + Bk.Where) else Say('Copied ' + Bk.Where + ', ' + Grouped(N) + ' cells');
end;

procedure TApp.GdLook(Back: Boolean);
var
  Was: Integer;
begin
  Was := Bk.Cur;
  if not Bk.Look(Back) then begin if not Pd.Gone then Say('"' + Bk.Find + '" was not found'); Exit end;
  GdMoved := True;
  Msg := '';
  if Bk.Cur <> Was then Say('Found in ' + Bk.S[Bk.Cur].Name);
end;

procedure TApp.GdFollow;
var
  L: AnsiString;
begin
  L := Bk.Info.Link;
  if L = '' then begin Say('This cell has no link'); Exit end;
  if L[1] = '#' then
  begin
    if Bk.GoRef(Copy(L, 2, MaxInt)) then GdMoved := True else Say('This link leads nowhere: ' + Copy(L, 2, MaxInt), True);
    Exit;
  end;
  if Pos('mailto:', LowerCase(L)) = 1 then
  begin
    ClipPut(Copy(L, 8, MaxInt));
    Say('Copied the address ' + Copy(L, 8, MaxInt));
  end
  else if PdfMayGo(L) then
    if ToolPath(tlWeb) = '' then Say(ToolMissing(tlWeb), True) else WebGo(L, -1)
  else Say('Links of this kind do not work here: ' + L, True);
end;

procedure TApp.GdSheets;
var
  I: Integer;
begin
  PdHeads := nil;
  SetLength(PdHeads, Length(Bk.S));
  for I := 0 to High(PdHeads) do
  begin
    PdHeads[I].Level := 0; PdHeads[I].Page := I + 1; PdHeads[I].Title := Bk.S[I].Name;
    if Bk.S[I].Hidden then PdHeads[I].Title := PdHeads[I].Title + ' (hidden)';
  end;
  Ov := ovHeads;
  List := Bk.Cur; ListTop := 0;
end;

function TApp.GdKey(K: Word; M: Byte): Boolean;
var
  Sh_: Boolean;
begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  Sh_ := M and kmShift <> 0;
  if (K = kkF1) and (M = kmAlt) then begin GdSheets; Exit end;
  if M and kmCtrl <> 0 then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('L'), Ord('G'): begin Ask(prPdfGo, 'Go to', 'For example B12, B2:D9 or the name of a sheet', 'Go', Bk.Where); Exit end;
      Ord('C'), kkIns: begin GdCopy; Exit end;
      Ord('A'): begin Bk.ChooseAll; Exit end;
      kkPgDn: begin Bk.NextSheet(1); GdMoved := True; Exit end;
      kkPgUp: begin Bk.NextSheet(-1); GdMoved := True; Exit end;
      kkUp: begin Bk.Jump(-1, 0, Sh_); GdMoved := True; Exit end;
      kkDown: begin Bk.Jump(1, 0, Sh_); GdMoved := True; Exit end;
      kkLeft: begin Bk.Jump(0, -1, Sh_); GdMoved := True; Exit end;
      kkRight: begin Bk.Jump(0, 1, Sh_); GdMoved := True; Exit end;
      kkHome: begin Bk.GoTo_(Bk.Heads, 0, Sh_); GdMoved := True; Exit end;
      kkEnd: begin Bk.GoTo_(Bk.Rows - 1, Bk.Cols - 1, Sh_); GdMoved := True; Exit end;
    end;
  case K of
    kkEsc, kkF10, kkF3:
      if (K = kkEsc) and MsgBad then begin Msg := ''; MsgBad := False end
      else if (K = kkEsc) and Bk.Several then Bk.GoTo_(Bk.Row, Bk.Col, False)
      else ClosePdf;
    kkUp: Bk.Step(-1, 0, Sh_);
    kkDown: Bk.Step(1, 0, Sh_);
    kkLeft: Bk.Step(0, -1, Sh_);
    kkRight: Bk.Step(0, 1, Sh_);
    kkPgUp: Bk.GoTo_(Bk.Row - GdRows, Bk.Col, Sh_);
    kkPgDn: Bk.GoTo_(Bk.Row + GdRows, Bk.Col, Sh_);
    kkHome: Bk.GoTo_(Bk.Row, 0, Sh_);
    kkEnd: Bk.GoTo_(Bk.Row, Bk.Cols - 1, Sh_);
    kkTab: if Sh_ then Bk.NextSheet(-1) else Bk.NextSheet(1);
    kkEnter: GdFollow;
    kkF2, kkF4: Say('Excel files can be read here, but not changed');
    kkF7: if Sh_ and (Bk.Find <> '') then GdLook(False) else Ask(prPdfFind, 'Find in ' + PdName, 'Text', 'Find', Bk.Find);
    kkF8: GdPaper := not GdPaper;
  else Exit(False);
  end;
  if (K <> kkF8) and (Screen = scSheet) then GdMoved := True;
end;

procedure TApp.GdPrompt(const X: AnsiString; out Why: AnsiString);
begin
  Why := '';
  case PrKind of
    prPdfGo: if Bk.GoRef(X) then GdMoved := True else Why := 'There is no such cell or sheet.';
    prPdfFind: begin Bk.Find := X; GdLook(False) end;
  end;
end;

{ The mouse at X, Y: a cell, or with Extend the other end of what is chosen }
procedure TApp.GdPress(X, Y: Integer; Extend: Boolean);
var
  R, Co, At_: Integer;
begin
  R := (Y - GdArea.Y) div D(GdRow);
  if Y < GdArea.Y then R := -1;
  if (R >= 0) and (R < Bk.Heads) and (Bk.Heads > 0) then R := 0 else R := Bk.Top + R - Bk.Heads;
  if R < 0 then R := 0;
  Co := Bk.Left; At_ := GdArea.X;
  while (Co < Bk.Cols - 1) and (At_ + GdWide(Bk, Co) <= X) do begin Inc(At_, GdWide(Bk, Co)); Inc(Co) end;
  if Extend and (X < GdArea.X) and (Co > 0) then Dec(Co);
  if Extend and (X > GdArea.X + GdArea.W) and (Co < Bk.Cols - 1) then Inc(Co);
  if Extend and (R = Bk.Row) and (Co = Bk.Col) then Exit;
  Bk.GoTo_(R, Co, Extend);
  { a cell that is only partly there stays where it is until one lets go }
  GdMoved := Extend;
end;

procedure TApp.GdWheel(N: Integer; Across: Boolean);
begin
  if Across then Inc(Bk.Left, N) else Inc(Bk.Top, N);
  GdLimit;
end;

{ In the preview panel, once the engine has answered }
procedure TApp.DrawPvBook(const R: TRect);
var
  G: TRect;
begin
  G := RectOf(R.X + D(2), R.Y + D(2), R.W - D(4), R.H - D(10));
  if (PvBook.S[PvBook.Cur].Rows = 0) or (PvBook.S[PvBook.Cur].Cols = 0) then
    Txt(faSans, fs, R.X + D(16), R.Y + D(26), 'The first sheet is empty.', T.Dim)
  else GdCells(PvBook, G, False);
end;
