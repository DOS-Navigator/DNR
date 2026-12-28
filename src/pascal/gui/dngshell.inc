{ Terminals. The program runs in a pseudo terminal, and TTerm knows what is on its screen: see
  dngterm.pas. This draws it and hands keys and the mouse on. Included by dngapp.pas; the
  terminal interface has the same keys in TERMVIEW.PAS.

  Almost every key belongs to the program. dn keeps Ctrl+Tab, Alt+0, Alt+Z and Alt+J, with which
  one leaves, and Shift with Page Up and Page Down, which show what has scrolled away. }

const
  TmLine = 19;                             { how high a line is }
  { what programs mean by 0 to 15, on dark and on light paper }
  TmInk: array[Boolean, 0..15] of LongWord = (
    ($2B3440, $B3261E, $2E7D32, $8A5A00, $1F5FA8, $8E3B9E, $00707A, $5B6673,
     $4A5663, $C6362D, $2F8F3A, $9A6700, $2B6FC2, $A147B3, $00808A, $1B232C),
    ($33414F, $F2777A, $9BCB7A, $E9B95F, $6FB3E0, $C99AE8, $7FD1C7, $C5D0DB,
     $75879A, $FF9A97, $B7E39B, $FFD587, $9ACEF5, $DDB8F5, $A5E8DF, $F2F6FA));

procedure TPage.TermEnd;
begin
  FreeAndNil(Pt); FreeAndNil(Tm);
  TmPick := False;
end;

{ Folder '' = the one of the panel }
procedure TApp.OpenTerm(const Folder: AnsiString);
begin
  GoHome;
  TmDir := Folder;
  if (TmDir = '') or not DirExists_(TmDir) then TmDir := LocalDir(P[Act].Path);
  TmArgs := ShellArgs(ShellWant);
  TermStart;
end;

procedure TApp.TermStart;
var
  W_, H_: Integer;
begin
  TermEnd;
  TermRoom(W_, H_);
  Tm := TTerm.Create(W_, H_);
  Pt := TPty.Create;
  TmTop := 0; TmBorn := NowMs;
  if not Pt.Start(TmArgs, TmDir, W_, H_) then
  begin
    Say('No terminal: ' + Pt.Err, True);
    TermEnd;
    Screen := scPanels;
    Exit;
  end;
  Screen := scTerm; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Dirty := True;
end;

{ Alt+J: there and back }
procedure TApp.ToggleTerm;
begin
  if Screen = scTerm then GoPage(0)
  else if not GoKind([scTerm]) then OpenTerm('');
end;

procedure TApp.CloseTerm;
begin
  TermEnd;
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Refresh;
end;

{ Characters that fit in the page }
procedure TApp.TermRoom(out Cols, Rows: Integer);
begin
  Cols := (C.W - D(24) - D(20)) div MonoCell(fs * S);
  Rows := (C.H - D(44) - D(52) - D(14)) div D(TmLine);
  if Cols < 10 then Cols := 10;
  if Rows < 3 then Rows := 3;
end;

{ What a shell or program wrote meanwhile }
procedure TApp.TermTick;
var
  B: RawByteString;
  Was, N: Integer;
begin
  Was := Tm.BackCount + Tm.Gone;
  for N := 1 to 8 do
  begin
    B := Pt.Read_;
    if B = '' then Break;
    Tm.Feed(B);
    if Tm.Reply <> '' then begin Pt.Write_(Tm.Reply); Tm.Reply := '' end;
    Dirty := True;
  end;
  { what is looked at stays where it is }
  if TmTop > 0 then
  begin
    Inc(TmTop, Tm.BackCount + Tm.Gone - Was);
    if TmTop > Tm.BackCount then TmTop := Tm.BackCount;
  end;
  if Pt.Running or TmOver then Exit;
  Dirty := True;
  { a shell that was left goes away; one that could not start says why }
  if (Pt.ExitCode = 0) or (NowMs - TmBorn > 3000) then CloseTerm else TmOver := True;
end;

{ The colour of a cell }
function TApp.TermInk(V: LongWord; Else_: TColor): TColor;
begin
  if V = 0 then Result := Else_
  else if V <= 16 then Result := $FF000000 or TmInk[T.Dark][V - 1]
  else if V <= 256 then Result := $FF000000 or TermColour(V - 1)
  else Result := $FF000000 or V and $FFFFFF;
end;

{ Lines and blocks fill their cell, so that they meet; no font does that at every size.
  False: Cp is not one of them }
function TApp.TermShape(Cp: LongWord; X, Y, W_, H_: Integer; Col: TColor): Boolean;
var
  MX_, MY_, Th: Integer;

  procedure Arms(L, R, U, Dn: Integer);                { 0 none, 1 thin, 2 thick }
  begin
    if L > 0 then C.Fill(X, MY_ - Th * L div 2, MX_ - X + Th * L - Th * L div 2, Th * L, Col);
    if R > 0 then C.Fill(MX_ - Th * R div 2, MY_ - Th * R div 2, X + W_ - MX_ + Th * R div 2, Th * R, Col);
    if U > 0 then C.Fill(MX_ - Th * U div 2, Y, Th * U, MY_ - Y + Th * U - Th * U div 2, Col);
    if Dn > 0 then C.Fill(MX_ - Th * Dn div 2, MY_ - Th * Dn div 2, Th * Dn, Y + H_ - MY_ + Th * Dn div 2, Col);
  end;

  procedure Quarter(N: Integer);
  var
    W2, H2: Integer;
  begin
    W2 := W_ div 2; H2 := H_ div 2;
    case N of
      0: C.Fill(X, Y, W2, H2, Col);
      1: C.Fill(X + W2, Y, W_ - W2, H2, Col);
      2: C.Fill(X, Y + H2, W2, H_ - H2, Col);
      3: C.Fill(X + W2, Y + H2, W_ - W2, H_ - H2, Col);
    end;
  end;

const
  Quad: array[$2596..$259F] of Byte = (4, 8, 1, 13, 9, 7, 11, 2, 6, 14);
var
  I, N: Integer;
begin
  Result := True;
  Th := Round(S); if Th < 1 then Th := 1;
  MX_ := X + W_ div 2; MY_ := Y + H_ div 2;
  case Cp of
    $2500: Arms(1, 1, 0, 0);   $2501: Arms(2, 2, 0, 0);   $2502: Arms(0, 0, 1, 1);   $2503: Arms(0, 0, 2, 2);
    $250C, $256D: Arms(0, 1, 0, 1);   $2510, $256E: Arms(1, 0, 0, 1);
    $2514, $2570: Arms(0, 1, 1, 0);   $2518, $256F: Arms(1, 0, 1, 0);
    $250F: Arms(0, 2, 0, 2);   $2513: Arms(2, 0, 0, 2);   $2517: Arms(0, 2, 2, 0);   $251B: Arms(2, 0, 2, 0);
    $251C: Arms(0, 1, 1, 1);   $2524: Arms(1, 0, 1, 1);   $252C: Arms(1, 1, 0, 1);   $2534: Arms(1, 1, 1, 0);   $253C: Arms(1, 1, 1, 1);
    $2523: Arms(0, 2, 2, 2);   $252B: Arms(2, 0, 2, 2);   $2533: Arms(2, 2, 0, 2);   $253B: Arms(2, 2, 2, 0);   $254B: Arms(2, 2, 2, 2);
    $2574: Arms(1, 0, 0, 0);   $2575: Arms(0, 0, 1, 0);   $2576: Arms(0, 1, 0, 0);   $2577: Arms(0, 0, 0, 1);
    $2550..$256C:
      begin
        { double lines: two thin ones with a gap }
        I := Cp - $2550; N := Th * 2;
        case I of
          0: begin C.Fill(X, MY_ - N, W_, Th, Col); C.Fill(X, MY_ + N - Th, W_, Th, Col) end;
          1: begin C.Fill(MX_ - N, Y, Th, H_, Col); C.Fill(MX_ + N - Th, Y, Th, H_, Col) end;
        else Result := False;
        end;
      end;
    $2580: C.Fill(X, Y, W_, H_ div 2, Col);
    $2581..$2588: begin N := H_ * Integer(Cp - $2580) div 8; C.Fill(X, Y + H_ - N, W_, N, Col) end;
    $2589..$258F: C.Fill(X, Y, W_ * Integer($2590 - Cp) div 8, H_, Col);
    $2590: C.Fill(X + W_ div 2, Y, W_ - W_ div 2, H_, Col);
    $2591..$2593: C.Fill(X, Y, W_, H_, WithAlpha(Col, 64 * Integer(Cp - $2590)));
    $2594: C.Fill(X, Y, W_, Max(1, H_ div 8), Col);
    $2595: C.Fill(X + W_ - Max(1, W_ div 8), Y, Max(1, W_ div 8), H_, Col);
    $2596..$259F: for I := 0 to 3 do if Quad[Cp] and (1 shl I) <> 0 then Quarter(I);
  else Result := False;
  end;
end;

procedure TApp.DrawTerm;
var
  R: TRect;
  W_, H_, I, J, K, X, Y, Cell, LH: Integer;
  L: PTermRow;
  A, B: TTermCell;
  Fg, Bg, Bg0: TColor;
  Info, Run_: AnsiString;
  Nth: Int64;
  CurX, CurW: Integer;

  procedure Look(const Z: TTermCell; Col: Integer; out Fg_, Bg_: TColor);
  var
    V: LongWord;
    M: TColor;
  begin
    V := Z.Fg;
    { bold has always been bright as well }
    if (Z.At and taBold <> 0) and (V >= 1) and (V <= 8) then Inc(V, 8);
    Fg_ := TermInk(V, T.Text);
    Bg_ := TermInk(Z.Bg, Bg0);
    { on the paper of dn its own sixteen can always be read }
    if (Z.Bg = 0) and (V >= 1) and (V <= 16) and (Contrast(Fg_, Bg0) < 3) then Fg_ := Mix(Fg_, T.Text, 120);
    if Z.At and taDim <> 0 then Fg_ := Mix(Fg_, Bg_, 100);
    if Z.At and taInverse <> 0 then begin M := Fg_; Fg_ := Bg_; Bg_ := M end;
    if Z.At and taHidden <> 0 then Fg_ := Bg_;
    if TermPicked(Col, Nth) then Bg_ := Mix(Bg_, T.Folder, 110);
  end;

  function Same(const P1, P2: TTermCell): Boolean;
  begin
    Result := (P1.Fg = P2.Fg) and (P1.Bg = P2.Bg) and ((P1.At xor P2.At) and not taTail = 0);
  end;

  { Letters that depend on each other, from cell I to E - 1: Arabic runs from right to left, and in Hindi
    several letters are one sign. False: this cell is not the beginning of such a piece }
  function Piece(out E: Integer): Boolean;
  var
    N, P, Q: Integer;
    Cp: LongWord;
    At_: array of Integer;             { the byte where a cell begins }
    Ink: array of TColor;
    Pl: PLine;
    Z: TParts;
    F1, B1: TColor;
    G: Single;
    All: AnsiString;
  begin
    Result := False;
    E := I;
    N := I;
    while (N < W_) and (N <= High(L^.C)) do
    begin
      Cp := L^.C[N].Ch;
      if SpecialCp(Cp) or (L^.C[N].Mark <> 0) and SpecialCp(L^.C[N].Mark and $1FFFFF) then E := N + 1
      else if (E = I) or (Cp >= $C0) and (Cp < $2000) or (Cp >= $2500) or (Cp < $80) and (Chr(Cp) in ['A'..'Z', 'a'..'z']) then Break;
      Inc(N);
    end;
    if E = I then Exit;
    All := '';
    SetLength(At_, E - I + 1);
    for N := I to E - 1 do
    begin
      At_[N - I] := Length(All);
      if L^.C[N].At and taTail <> 0 then Continue;
      if L^.C[N].Ch = 0 then All := All + ' ' else All := All + CpText(L^.C[N].Ch);
      if L^.C[N].Mark <> 0 then All := All + MarkText(L^.C[N]);
    end;
    At_[E - I] := Length(All);
    Pl := LineOf(faMono, fs * S, All);
    if Pl = nil then Exit;
    SetLength(Ink, Length(All) + 1);
    X := TmArea.X + I * Cell;
    for N := I to E - 1 do
    begin
      Look(L^.C[N], N, F1, B1);
      for P := At_[N - I] to At_[N - I + 1] - 1 do Ink[P] := F1;
      Z := LineParts(Pl^, At_[N - I], At_[N - I + 1]);
      for Q := 0 to High(Z) do
      begin
        G := Z[Q].X1 - Z[Q].X0;
        if B1 <> Bg0 then C.Fill(X + Round(Z[Q].X0), Y, Round(Z[Q].X1) - Round(Z[Q].X0), LH, B1);
        if L^.C[N].At and taUnder <> 0 then C.Fill(X + Round(Z[Q].X0), Y + D(16), Round(G), Max(1, D(1)), F1);
        if L^.C[N].At and taStrike <> 0 then C.Fill(X + Round(Z[Q].X0), Y + D(9.5), Round(G), Max(1, D(1)), F1);
        if (N = Tm.CX) and (J - TmTop = Tm.CY) then begin CurX := X + Round(Z[Q].X0); CurW := Max(D(2), Round(G)) end;
      end;
    end;
    C.Inks(faMono, fs * S, X, Y + D(14), All, Ink);
    Result := True;
  end;

begin
  CurX := -1; CurW := 0;
  TermRoom(W_, H_);
  if (W_ <> Tm.Cols) or (H_ <> Tm.Rows) then
  begin
    Tm.Resize(W_, H_);
    Pt.Resize(W_, H_);
  end;
  if TmOver then Info := 'Ended with code ' + IntToStr(Pt.ExitCode)
  else if TmTop > 0 then Info := Plural(TmTop, 'line', 'lines') + ' back'
  else if Tm.Folder <> '' then Info := Tm.Folder
  else Info := TmDir;
  DrawDocHead(icTerminal, Name_, FitText(faSans, (fsS + 0.5) * S, Info, C.W * 0.45, fitMiddle), T.Text);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  Bg0 := T.Panel;
  C.Round(R.X, R.Y, R.W, R.H, R_(10), Bg0);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Cell := MonoCell(fs * S); LH := D(TmLine);
  TmArea := RectOf(R.X + D(10), R.Y + D(7), W_ * Cell, H_ * LH);
  Hit(R, hkText, 0, 0);
  C.Clip(RectOf(R.X + D(1), R.Y + D(2), R.W - D(2), R.H - D(4)));
  for J := 0 to H_ - 1 do
  begin
    if J - TmTop < -Tm.BackCount then Continue;
    L := Tm.Row(J - TmTop);
    Nth := Tm.Gone + Tm.BackCount + J - TmTop;
    Y := TmArea.Y + J * LH;
    I := 0;
    while (I < W_) and (I <= High(L^.C)) do
    begin
      A := L^.C[I];
      if (A.Ch >= $590) and Piece(K) then begin I := K; Continue end;
      Look(A, I, Fg, Bg);
      { one run: the same look, and letters that are one cell wide }
      Run_ := ''; K := I;
      X := TmArea.X + I * Cell;
      while (K < W_) and (K <= High(L^.C)) do
      begin
        B := L^.C[K];
        if not Same(A, B) or (TermPicked(K, Nth) <> TermPicked(I, Nth)) then Break;
        if (B.Ch >= 127) or (B.Mark <> 0) or (B.At and taTail <> 0) then if K > I then Break else begin Inc(K); Break end;
        if B.Ch = 0 then Run_ := Run_ + ' ' else Run_ := Run_ + Chr(B.Ch);
        Inc(K);
      end;
      if (K = I + 1) and (K <= High(L^.C)) and (L^.C[K].At and taTail <> 0) and (K < W_) then Inc(K);
      if Bg <> Bg0 then C.Fill(X, Y, (K - I) * Cell, LH, Bg);
      if A.At and taTail <> 0 then Run_ := ''
      else if (A.Ch >= 127) or (A.Mark <> 0) then
      begin
        Run_ := '';
        if not TermShape(A.Ch, X, Y, Cell, LH, Fg) then
        begin
          Run_ := CpText(A.Ch);
          if A.Mark <> 0 then Run_ := Run_ + MarkText(A);
        end;
      end;
      if Trim(Run_) <> '' then
      begin
        Txt(faMono, fs, X, Y + D(14), Run_, Fg);
        if A.At and taBold <> 0 then Txt(faMono, fs, X + S * 0.5, Y + D(14), Run_, Fg);
      end;
      if A.At and taUnder <> 0 then C.Fill(X, Y + D(16), (K - I) * Cell, Max(1, D(1)), Fg);
      if A.At and taStrike <> 0 then C.Fill(X, Y + D(9.5), (K - I) * Cell, Max(1, D(1)), Fg);
      I := K;
    end;
  end;
  { the cursor }
  if Tm.CursorOn and (Tm.CY + TmTop < H_) and not TmOver then
  begin
    X := TmArea.X + Tm.CX * Cell; Y := TmArea.Y + (Tm.CY + TmTop) * LH;
    { among letters that run the other way the cursor is a frame, so that they stay joined }
    if CurX >= 0 then C.Frame(CurX, Y, CurW, LH, 0, Max(1, D(1.5)), T.Accent) else
    if not InFront or (Ov <> ovNone) then C.Frame(X, Y, Cell, LH, 0, S, T.Accent)
    else
      case Tm.CursorShape of
        1: C.Fill(X, Y + LH - D(3), Cell, D(2), T.Accent);
        2: C.Fill(X, Y, D(2), LH, T.Accent);
      else
        C.Fill(X, Y, Cell, LH, T.Accent);
        A := Tm.Row(Tm.CY)^.C[Tm.CX];
        if A.Ch > 32 then
          if not TermShape(A.Ch, X, Y, Cell, LH, T.OnAccent) then Txt(faMono, fs, X, Y + D(14), CpText(A.Ch), T.OnAccent);
      end;
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(8), R.Y + D(8), R.H - D(16), Tm.BackCount - TmTop, H_, Tm.BackCount + H_, True);
  if TmOver then BarCells(['Enter', 'Esc', 'Alt+J'], ['Start again', 'Close', 'Panels'])
  else if C.W < D(900) then BarCells(['Alt+J', 'Ctrl+Tab', 'Alt+Z', 'Shift+Page Up'], ['Panels', 'Next', 'Beside', 'Look back'])
  else BarCells(['Alt+J', 'Ctrl+Tab', 'Alt+Z', 'Shift+Page Up', 'Ctrl+Shift+C', 'Ctrl+Shift+V'],
                ['Panels', 'Next', 'Beside', 'Look back', 'Copy', 'Paste']);
end;

{ ---- choosing text ---- }

{ Whether column X of line Y, counted from the first one there ever was, is chosen }
function TApp.TermPicked(X: Integer; Y: Int64): Boolean;
var
  X0, X1: Integer;
  Y0, Y1: Int64;
begin
  if not TmPick then Exit(False);
  X0 := TmX0; Y0 := TmY0; X1 := TmX1; Y1 := TmY1;
  if (Y1 < Y0) or (Y1 = Y0) and (X1 < X0) then begin X0 := TmX1; Y0 := TmY1; X1 := TmX0; Y1 := TmY0 end;
  Result := (Y >= Y0) and (Y <= Y1) and ((Y > Y0) or (X >= X0)) and ((Y < Y1) or (X < X1));
end;

function TApp.TermPickText: AnsiString;
var
  X0, X1: Integer;
  Y0, Y1, Top: Int64;
begin
  Result := '';
  if not TmPick then Exit;
  X0 := TmX0; Y0 := TmY0; X1 := TmX1; Y1 := TmY1;
  if (Y1 < Y0) or (Y1 = Y0) and (X1 < X0) then begin X0 := TmX1; Y0 := TmY1; X1 := TmX0; Y1 := TmY0 end;
  Top := Tm.Gone + Tm.BackCount;
  if Y1 - Top < -Tm.BackCount then Exit;
  if Y0 - Top < -Tm.BackCount then begin Y0 := Tm.Gone; X0 := 0 end;
  Result := Tm.Text(X0, Y0 - Top, X1, Y1 - Top);
end;

procedure TApp.TermCopy;
var
  X: AnsiString;
begin
  X := TermPickText;
  if X = '' then begin Say('Choose text with the mouse first'); Exit end;
  ClipPut(X);
  TmPick := False;
end;

procedure TApp.TermPaste;
begin
  TmTop := 0; TmPick := False;
  Pt.Write_(Tm.PasteBytes(ClipGet));
end;

{ The cell under a point, and which half of it }
procedure TApp.TermCell(X, Y: Integer; out CX_, CY_: Integer; out Right: Boolean);
var
  Cell: Integer;
begin
  Cell := MonoCell(fs * S);
  CX_ := EnsureRange((X - TmArea.X) div Cell, 0, Tm.Cols - 1);
  CY_ := EnsureRange((Y - TmArea.Y) div D(TmLine), 0, Tm.Rows - 1);
  Right := X - TmArea.X - CX_ * Cell > Cell div 2;
end;

procedure TApp.TermPress(const E: TEvent);
var
  X, Y, A, B: Integer;
  Half: Boolean;
  L: Int64;
begin
  TermCell(E.X, E.Y, X, Y, Half);
  if (Tm.Mouse <> tmNone) and (E.Mods and kmShift = 0) and (TmTop = 0) then
  begin
    TmButton := E.Button;
    TmDrag := False; TmPick := False;
    TmMX := X; TmMY := Y;
    Pt.Write_(Tm.MouseBytes(tpDown, E.Button, X, Y, E.Mods));
    Exit;
  end;
  if E.Button = 2 then begin if TmPick then TermCopy else TermPaste; Exit end;
  if E.Button = 3 then Exit;
  L := Tm.Gone + Tm.BackCount + Y - TmTop;
  TmDrag := True;
  if E.Clicks = 2 then
  begin
    Tm.WordAt(X, Y - TmTop, A, B);
    TmX0 := A; TmX1 := B; TmY0 := L; TmY1 := L; TmPick := True;
    Exit;
  end;
  if E.Clicks >= 3 then begin TmX0 := 0; TmX1 := Tm.Cols; TmY0 := L; TmY1 := L; TmPick := True; Exit end;
  if (E.Mods and kmShift <> 0) and TmPick then begin TmX1 := X + Ord(Half); TmY1 := L; Exit end;
  TmPick := False;
  TmX0 := X + Ord(Half); TmY0 := L; TmX1 := TmX0; TmY1 := L;
end;

procedure TApp.TermMove(const E: TEvent);
var
  X, Y: Integer;
  Half: Boolean;
begin
  TermCell(E.X, E.Y, X, Y, Half);
  if (Tm.Mouse <> tmNone) and (E.Mods and kmShift = 0) and not TmDrag and (TmTop = 0) then
  begin
    if (X = TmMX) and (Y = TmMY) then Exit;
    TmMX := X; TmMY := Y;
    if E.Button = 0 then TmButton := 0;
    Pt.Write_(Tm.MouseBytes(tpMove, TmButton, X, Y, E.Mods));
    Exit;
  end;
  if (E.Button <> 1) or not TmDrag then Exit;
  { beyond the edge the text comes along }
  if (E.Y < TmArea.Y) and (TmTop < Tm.BackCount) then Inc(TmTop)
  else if (E.Y > TmArea.Y + TmArea.H) and (TmTop > 0) then Dec(TmTop);
  TmX1 := X + Ord(Half); TmY1 := Tm.Gone + Tm.BackCount + Y - TmTop;
  TmPick := (TmX1 <> TmX0) or (TmY1 <> TmY0);
end;

procedure TApp.TermUp(const E: TEvent);
var
  X, Y: Integer;
  Half: Boolean;
begin
  TermCell(E.X, E.Y, X, Y, Half);
  if (Tm.Mouse <> tmNone) and not TmDrag and (TmButton <> 0) then Pt.Write_(Tm.MouseBytes(tpUp, TmButton, X, Y, E.Mods));
  TmDrag := False; TmButton := 0;
end;

procedure TApp.TermWheel(const E: TEvent);
var
  X, Y, I, N: Integer;
  Half: Boolean;
begin
  N := Abs(E.Delta) div 3; if N < 1 then N := 1;
  if (Tm.Mouse <> tmNone) and (E.Mods and kmShift = 0) and (TmTop = 0) then
  begin
    TermCell(E.X, E.Y, X, Y, Half);
    for I := 1 to N do
      if E.Delta > 0 then Pt.Write_(Tm.MouseBytes(tpWheelUp, 0, X, Y, E.Mods)) else Pt.Write_(Tm.MouseBytes(tpWheelDown, 0, X, Y, E.Mods));
  end
  else if Tm.Alt then
    for I := 1 to N * 3 do if E.Delta > 0 then Pt.Write_(Tm.KeyBytes(kkUp, 0)) else Pt.Write_(Tm.KeyBytes(kkDown, 0))
  else TermBack(E.Delta);
end;

{ Shows what has scrolled away: N lines further up }
procedure TApp.TermBack(N: Integer);
begin
  TmTop := EnsureRange(TmTop + N, 0, Tm.BackCount);
  Dirty := True;
end;

{ ---- keys ---- }

function TApp.TermKey(K: Word; M: Byte): Boolean;
var
  B: RawByteString;
begin
  Result := True;
  if TmOver then
  begin
    case K of
      kkEsc, kkF10: CloseTerm;
      kkEnter: begin TmOver := False; TermStart end;
    end;
    Exit;
  end;
  if (M = kmShift) and not Tm.Alt then
    case K of
      kkPgUp: begin TermBack(Tm.Rows - 1); Exit end;
      kkPgDn: begin TermBack(1 - Tm.Rows); Exit end;
      kkHome: begin TermBack(Tm.BackCount); Exit end;
      kkEnd: begin TmTop := 0; Exit end;
    end;
  if (M = kmCtrl + kmShift) and (K = Ord('C')) or (M = kmCtrl) and (K = kkIns) or
     (M = kmCtrl) and (K = Ord('C')) and TmPick then begin TermCopy; Exit end;
  if (M = kmCtrl + kmShift) and (K = Ord('V')) or (M = kmShift) and (K = kkIns){$IFNDEF UNIX} or (M = kmCtrl) and (K = Ord('V')){$ENDIF}
     {$IFDEF DARWIN} or (M = kmCtrl) and (K = Ord('V')){$ENDIF} then begin TermPaste; Exit end;
  { looking back ends with the first key that is meant for the program }
  if (K = kkEsc) and (TmTop > 0) then begin TmTop := 0; Exit end;
  B := Tm.KeyBytes(K, M);
  if B = '' then Exit(False);
  TmTop := 0; TmPick := False;
  Pt.Write_(B);
end;

procedure TApp.TermTyped(const Str: AnsiString);
begin
  if TmOver then Exit;
  TmTop := 0; TmPick := False;
  Pt.Write_(Str);
end;
