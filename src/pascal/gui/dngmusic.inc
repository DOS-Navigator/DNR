{ Music: the player, and the small one below the panels. What does not depend on how it is drawn is
  in dngmus.pas. Included by dngapp.pas; the terminal interface has the same keys in MUSVIEW.PAS. }

const
  MsRowH = 42;

{ These songs, or only the player when the one that is chosen is heard already }
procedure TApp.OpenSongs(const L: TStrings_; First: Integer);
begin
  if Mu = nil then begin Mu := TMusic.Create; Mu.Volume := MsLoud; Mu.Order := MsOrder end;
  Mu.Open(L, First);
  ShowMusic;
end;

{ F3 on a song, or the command: what is marked, or all of the folder }
procedure TApp.OpenMusic(const F: AnsiString);
var
  I, First: Integer;
  L, Q: TStrings_;
  E: PEntry;
begin
  L := nil; First := 0;
  if (F <> '') and IsPlaylist(F) then
  begin
    L := ReadPlaylist(F);
    if L = nil then Say('No song of this list is there', True) else OpenSongs(L, 0);
    Exit;
  end;
  { a mark on this very song says that the marked ones are meant }
  E := P[Act].Now_;
  if (P[Act].Marked > 1) and ((F = '') or (E <> nil) and E^.Marked) then
  begin
    Q := P[Act].Selection;
    for I := 0 to High(Q) do
      if IsSong(Q[I]) then begin if Q[I] = F then First := Length(L); Push(L, Q[I]) end;
  end;
  if L = nil then
    for I := 0 to High(P[Act].V) do
    begin
      E := P[Act].At(I);
      if E^.IsDir or not IsSong(E^.Name) then Continue;
      if (E^.Name = NameOf(F)) or (F = '') and (I = P[Act].Cur) then First := Length(L);
      Push(L, JoinPath(P[Act].Path, E^.Name));
    end;
  if L = nil then begin Say('There is no music in this folder'); Exit end;
  OpenSongs(L, First);
end;

procedure TApp.ShowMusic;
begin
  if not GoKind([scMusic]) then Screen := scMusic;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
  MsCur := Mu.At_; MsTop := MsCur - 3;
  Mu.Watched := True;
  Dirty := True;
end;

{ It goes on below the panels. One that stands still is put away }
procedure TApp.CloseMusic;
var
  N: AnsiString;
begin
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  MsLoud := Mu.Volume; MsOrder := Mu.Order;
  N := Mu.Songs[Mu.At_].Path;
  if SameName(ParentOf(N), P[Act].Path) then P[Act].Focus(NameOf(N));
  Mu.Watched := False;
  if not Mu.Playing then EndMusic;
end;

procedure TApp.EndMusic;
begin
  if Mu <> nil then begin MsLoud := Mu.Volume; MsOrder := Mu.Order end;
  FreeAndNil(Mu); FreeAndNil(MsCover); FreeAndNil(MsNew);
  MsCoverOf := ''; MsSeen := '';
  Dirty := True;
end;

procedure TApp.MusicTick;
var
  K, F: AnsiString;
begin
  if Mu.Tick then
  begin
    K := IntToStr(Mu.At_) + ' ' + IntToStr(Trunc(Mu.Pos)) + ' ' + IntToStr(Ord(Mu.Playing)) + ' ' + Mu.Shown(Mu.At_) + Mu.Problem;
    if (Screen = scMusic) or (K <> MsSeen) then Dirty := True;
    { the choice goes along when it was on the song that ended }
    if (Mu.At_ <> MsAt) and (MsCur = MsAt) then MsCur := Mu.At_;
    MsAt := Mu.At_;
    if (Mu.Problem <> '') and (Mu.Problem <> MsTold) then Say(Mu.Problem, True);
    MsTold := Mu.Problem;
    MsSeen := K;
    { the last song is over, and nobody looks }
    if Mu.Ended and (KindOpen([scMusic]) < 0) and (Screen = scPanels) then begin EndMusic; Exit end;
  end;
  if (Screen = scMusic) and Mu.Songs[Mu.At_].Known then
  begin
    F := Mu.Songs[Mu.At_].Path;
    if F <> MsCoverOf then
    begin
      MsCoverOf := F;
      FreeAndNil(MsNew);
      if Mu.Songs[Mu.At_].Cover then
      begin
        MsNew := TPicture.Create;
        MsNew.Open(F, 'music-cover');
      end
      else FreeAndNil(MsCover);
      Dirty := True;
    end;
  end;
  { the old one stays until the new one is there }
  if (MsNew <> nil) and MsNew.Tick then
  begin
    FreeAndNil(MsCover);
    if MsNew.Ready then begin MsCover := MsNew; MsNew := nil end else FreeAndNil(MsNew);
    Dirty := True;
  end;
end;

{ ---- drawing ---- }

const
  OrderIcon: array[TMusOrder] of TIcon = (icList, icRepeat, icRepeat, icMixed);

{ The song and what it does, at the left }
procedure TApp.MsNow(const R: TRect);
var
  X, Y, W_, H_, I, N, V: Integer;
  Q: TRect;
  L: AnsiString;
begin
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  X := R.X + D(20); W_ := R.W - D(40);
  { the picture gets what the rest leaves }
  N := R.H - D(262);
  if N > W_ then N := W_;
  Y := R.Y + D(20);
  if N >= D(60) then
  begin
    { small ones stand beside the middle line of the window better than in the corner }
    Q := RectOf(R.X + (R.W - N) div 2, Y + (R.H - D(262) - N) div 2, N, N);
    if MsCover <> nil then
    begin
      MsCover.SetView(N, N);
      if MsCover.Paint(T.Raised, T.Raised, T.Raised, 8) then C.Picture(MsCover.Pix, N, N, Q.X, Q.Y, N, N);
      C.Frame(Q.X, Q.Y, N, N, 0, S, T.Line);
    end
    else begin
      C.Round(Q.X, Q.Y, N, N, R_(10), Mix(T.Panel, T.Media, 34));
      C.Icon(icAudio, Q.X + N * 3 div 10, Q.Y + N * 3 div 10, N * 4 div 10, Mix(T.Panel, T.Media, 190));
    end;
  end;
  Y := R.Y + R.H - D(238) + D(16);
  I := Mu.At_;
  Txt(faSemi, 17, X, Y, FitText(faSemi, 17 * S, Mu.Shown(I), W_, fitEnd), T.Text);
  L := Mu.By(I);
  if L = '' then L := NameOf(ParentOf(Mu.Songs[I].Path));
  Txt(faSans, fs, X, Y + D(22), FitText(faSans, fs * S, L, W_, fitEnd), T.Dim);
  L := Mu.Facts(I);
  if Mu.Songs[I].Year <> '' then if L <> '' then L := Mu.Songs[I].Year + ', ' + L else L := Mu.Songs[I].Year;
  Txt(faSans, fsS, X, Y + D(40), FitText(faSans, fsS * S, L, W_, fitEnd), T.Faint, True);

  { how loud every pitch is }
  Inc(Y, D(52)); H_ := D(44);
  for N := 0 to MusBands - 1 do
  begin
    V := MsFall[N];
    if Mu.Bands[N] >= V then V := Mu.Bands[N] else V := Max(V - 7, Mu.Bands[N]);
    MsFall[N] := V;
    Q := RectOf(X + N * (W_ + D(3)) div MusBands, 0, 0, 0);
    Q.W := X + (N + 1) * (W_ + D(3)) div MusBands - D(3) - Q.X;
    V := D(2) + (H_ - D(2)) * V div 99;
    C.Fill(Q.X, Y + H_ - V, Q.W, V, Mix(T.Media, T.Accent, N * 255 div MusBands));
  end;

  { where in the song }
  Inc(Y, H_ + D(14));
  MsBar := RectOf(X, Y - D(7), W_, D(22));
  if Mu.Long > 0 then ScaleBar(X, Y, W_, D(8), Mu.Pos / Mu.Long, T.Accent) else ScaleBar(X, Y, W_, D(8), 0, T.Accent);
  Hit(MsBar, hkSide, 0, 0);
  if Mu.Long > 0 then
  begin
    N := X + Round(W_ * EnsureRange(Mu.Pos / Mu.Long, 0, 1));
    C.Round(N - D(3), Y - D(4), D(6), D(16), R_(3), T.Text);
    TxtR(faSans, fsS + 0.5, X + W_, Y + D(26), TimeText(Mu.Long), T.Dim, True);
  end;
  Txt(faSans, fsS + 0.5, X, Y + D(26), TimeText(Mu.Pos), T.Dim, True);

  { the buttons }
  Inc(Y, D(22));
  N := R.X + R.W div 2;
  Q := RectOf(N - D(21), Y, D(42), D(42));
  C.Round(Q.X, Q.Y, Q.W, Q.H, R_(21), T.Accent);
  if Hot(Q) then C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(21), 2 * S, T.Text);
  if Mu.Playing then C.Icon(icPause, Q.X + D(10), Q.Y + D(10), D(22), T.OnAccent) else C.Icon(icPlay, Q.X + D(11), Q.Y + D(10), D(22), T.OnAccent);
  Hit(Q, hkKey, kkSpace, 0);
  MsButton(N - D(66), Y + D(4), icPrev, kkLeft);
  MsButton(N + D(32), Y + D(4), icNext, kkRight);

  { the order, and how loud }
  Inc(Y, D(52));
  L := MusOrders[Mu.Order];
  Q := RectOf(X - D(6), Y, D(34) + Round(TW(faSans, fsS + 0.5, L)), D(26));
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Raised);
  C.Icon(OrderIcon[Mu.Order], Q.X + D(6), Q.Y + D(5), D(16), T.Dim);
  if Mu.Order = moOne then Txt(faSemi, 8, Q.X + D(12), Q.Y + D(16), '1', T.Text);
  Txt(faSans, fsS + 0.5, Q.X + D(28), Q.Y + D(18), L, T.Dim);
  Hit(Q, hkKey, kkF8, 0);
  N := Q.X + Q.W + D(16);
  V := X + W_ - N - D(24);
  if V > D(110) then V := D(110);
  if V >= D(40) then
  begin
    MsVol := RectOf(X + W_ - V, Y + D(2), V, D(22));
    C.Icon(icLoud, MsVol.X - D(24), Y + D(5), D(16), T.Dim);
    ScaleBar(MsVol.X, Y + D(9), V, D(8), Mu.Volume / 100, T.Dim);
    Hit(MsVol, hkSide, 1, 0);
  end
  else MsVol.W := 0;
end;

procedure TApp.MsButton(X, Y: Integer; Ic: TIcon; K: Word);
var
  Q: TRect;
begin
  Q := RectOf(X, Y, D(34), D(34));
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(17), T.Raised);
  C.Icon(Ic, Q.X + D(8), Q.Y + D(8), D(18), T.Text);
  Hit(Q, hkKey, K, kmCtrl);
end;

procedure TApp.MsList(const R: TRect);
var
  I, N, X, W_, RowsY, FootY: Integer;
  Q: TRect;
  Fg, Sub: TColor;
  L: AnsiString;
  All: Double;
begin
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190));
  RowsY := R.Y + D(8);
  FootY := R.Y + R.H - D(32);
  MsRows := Max((FootY - RowsY) div D(MsRowH), 1);
  MsCur := EnsureRange(MsCur, 0, High(Mu.Songs));
  if MsCur < MsTop then MsTop := MsCur;
  if MsCur >= MsTop + MsRows then MsTop := MsCur - MsRows + 1;
  MsTop := Max(Min(MsTop, Length(Mu.Songs) - MsRows), 0);
  Mu.LookFrom := MsTop; Mu.LookCount := MsRows;
  C.Clip(RectOf(R.X, RowsY, R.W, FootY - RowsY));
  for N := 0 to MsRows - 1 do
  begin
    I := MsTop + N;
    if I > High(Mu.Songs) then Break;
    Q := RectOf(R.X + D(8), RowsY + N * D(MsRowH), R.W - D(22), D(MsRowH) - D(2));
    Fg := T.Text; Sub := T.Dim;
    if I = MsCur then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else begin
      if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
      if I = Mu.At_ then Fg := T.Accent;
      if Mu.Songs[I].Bad then Fg := T.Dim;
    end;
    Hit(Q, hkMail, I, 0);
    X := Q.X + Q.W - D(10);
    if Mu.Songs[I].Bad then C.Icon(icWarn, X - D(16), Q.Y + D(12), D(16), Sub)
    else if Mu.Songs[I].Long > 0 then TxtR(faSans, fsS + 0.5, X, Q.Y + D(25), TimeText(Mu.Songs[I].Long), Sub, True);
    W_ := X - Q.X - D(96);
    if I = Mu.At_ then
    begin
      { three bars that move with the music }
      X := Q.X + D(14);
      C.Fill(X, Q.Y + D(27) - D(3) - D(12) * MsFall[4] div 99, D(3), D(3) + D(12) * MsFall[4] div 99, Fg);
      C.Fill(X + D(5), Q.Y + D(27) - D(3) - D(12) * MsFall[12] div 99, D(3), D(3) + D(12) * MsFall[12] div 99, Fg);
      C.Fill(X + D(10), Q.Y + D(27) - D(3) - D(12) * MsFall[19] div 99, D(3), D(3) + D(12) * MsFall[19] div 99, Fg);
    end
    else TxtR(faSans, fsS + 0.5, Q.X + D(30), Q.Y + D(25), IntToStr(I + 1), Sub, True);
    X := Q.X + D(42);
    L := Mu.By(I);
    if Mu.Songs[I].Bad then L := Mu.Songs[I].Why;
    if L = '' then Txt(faSans, fs, X, Q.Y + D(25), FitText(faSans, fs * S, Mu.Shown(I), W_, fitEnd), Fg)
    else begin
      Txt(faSans, fs, X, Q.Y + D(17), FitText(faSans, fs * S, Mu.Shown(I), W_, fitEnd), Fg);
      Txt(faSans, fsS + 0.5, X, Q.Y + D(33), FitText(faSans, (fsS + 0.5) * S, L, W_, fitEnd), Sub);
    end;
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(10), RowsY, MsRows * D(MsRowH), MsTop, MsRows, Length(Mu.Songs), True);
  C.Fill(R.X + D(12), FootY, R.W - D(24), D(1), T.Line);
  L := Plural(Length(Mu.Songs), 'song', 'songs');
  All := 0;
  for I := 0 to High(Mu.Songs) do
  begin
    if not Mu.Songs[I].Known then begin All := 0; Break end;
    All := All + Mu.Songs[I].Long;
  end;
  if All > 0 then L := L + ', ' + TimeText(All);
  Txt(faSans, fsS + 0.5, R.X + D(16), FootY + D(21), L, T.Dim, True);
end;

procedure TApp.DrawMusic;
var
  R, A, B: TRect;
  W_: Integer;
  PlayL: AnsiString;
begin
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  DrawDocHead(icAudio, 'Music', IntToStr(Mu.At_ + 1) + ' of ' + IntToStr(Length(Mu.Songs)), T.Media);
  { the picture of the song is square: it has the height, or the width, that it can use }
  W_ := EnsureRange(R.H - D(220), D(400), D(620));
  if Share(R, 250, 300, 300, 200, Round(W_ / S), 0.4, A, B) = arOne then
  begin
    A.W := D(250); B.X := A.X + A.W + D(8); B.W := R.X + R.W - B.X;
  end;
  MsNow(A);
  MsList(B);
  if Msg <> '' then
  begin
    C.Fill(B.X + D(4), B.Y + B.H - D(31), B.W - D(8), D(29), T.Panel);
    R := B;
    W_ := B.X + D(12);
    if MsgBad then C.Icon(icWarn, W_, R.Y + R.H - D(24), D(16), T.Bad) else C.Icon(icCheck, W_, R.Y + R.H - D(24), D(16), T.Good);
    Txt(faSans, fs, W_ + D(24), R.Y + R.H - D(11), FitText(faSans, fs * S, Msg, R.X + R.W - W_ - D(36), fitEnd), T.Text);
  end;
  if Mu.Playing then PlayL := 'Pause' else PlayL := 'Play';
  if C.W < D(760) then BarCells(['Esc', 'Space', 'Ctrl+Left', 'Ctrl+Right', 'F8'], ['Close', PlayL, 'Back', 'Next', 'Order'])
  else if C.W < D(1100) then BarCells(['Esc', 'Space', 'Enter', 'Ctrl+Left', 'Ctrl+Right', 'F8'], ['Close', PlayL, 'This one', 'Previous', 'Next', 'Order'])
  else BarCells(['Esc', 'Space', 'Enter', 'Ctrl+Left', 'Ctrl+Right', '+', '-', 'F8'],
          ['Close', PlayL, 'This one', 'Previous', 'Next', 'Louder', 'Quieter', 'Order']);
end;

{ In the line below the panels, at its right end. Returns where it begins }
function TApp.DrawMini(const R: TRect): Integer;
var
  X, W_: Integer;
  Q: TRect;
  L: AnsiString;

  procedure One(Ic: TIcon; Cm: TCmd; K: Word);
  begin
    Q := RectOf(X, R.Y + D(1), D(28), D(28));
    if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Raised);
    C.Icon(Ic, Q.X + D(6), Q.Y + D(6), D(16), T.Text);
    if Cm = cmNone then Hit(Q, hkSide, K, 0) else Hit(Q, hkCmd, Ord(Cm), 0);
    Inc(X, D(28));
  end;

begin
  W_ := EnsureRange(R.W * 2 div 5, D(240), D(460));
  Result := R.X + R.W - W_;
  X := Result;
  One(icPrev, cmNone, 2);
  if Mu.Playing then One(icPause, cmMusPlay, 0) else One(icPlay, cmMusPlay, 0);
  One(icNext, cmMusNext, 0);
  Q := RectOf(X + D(4), R.Y + D(1), R.X + R.W - X - D(4), D(28));
  if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Raised);
  L := TimeText(Mu.Pos);
  if Mu.Long > 0 then L := L + ' / ' + TimeText(Mu.Long);
  W_ := Round(TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(6), R.Y + D(20), L, T.Dim, True));
  L := Mu.Shown(Mu.At_);
  if Mu.Songs[Mu.At_].Artist <> '' then L := L + ', ' + Mu.Songs[Mu.At_].Artist;
  Txt(faSans, fs, Q.X + D(6), R.Y + D(20), FitText(faSans, fs * S, L, Q.W - W_ - D(22), fitEnd), T.Text);
  if Mu.Long > 0 then
  begin
    C.Fill(Q.X + D(6), R.Y + D(27), Q.W - D(12), D(2), T.Line);
    C.Fill(Q.X + D(6), R.Y + D(27), Round((Q.W - D(12)) * EnsureRange(Mu.Pos / Mu.Long, 0, 1)), D(2), T.Accent);
  end;
  Hit(Q, hkCmd, Ord(cmMusic), 0);
  Dec(Result, D(8));
end;

{ ---- keys and mouse ---- }

procedure TApp.MsStep(Dir: Integer);
begin
  if not Mu.Next(Dir) then if Dir > 0 then Say('This is the last song') else Say('This is the first song');
end;

function TApp.MsKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if MsgBad then begin Msg := ''; MsgBad := False; if K = kkEsc then Exit end;
  if M = kmCtrl then
    case K of
      kkLeft: begin MsStep(-1); MsCur := Mu.At_; Exit end;
      kkRight: begin MsStep(1); MsCur := Mu.At_; Exit end;
    end;
  case K of
    kkEsc, kkF10, kkF3: CloseMusic;
    kkSpace: Mu.Toggle;
    kkEnter: Mu.Play(MsCur);
    kkLeft: Mu.Jump(-10);
    kkRight: Mu.Jump(10);
    kkUp: Dec(MsCur);
    kkDown: Inc(MsCur);
    kkPgUp: Dec(MsCur, MsRows);
    kkPgDn: Inc(MsCur, MsRows);
    kkHome: MsCur := 0;
    kkEnd: MsCur := High(Mu.Songs);
    kkPlus: MsLouder(5);
    kkMinus: MsLouder(-5);
    kkF8: begin Mu.NextOrder; Say(MusOrders[Mu.Order]) end;
  else Result := FindCmd(K, M) in [cmMusic, cmMusPlay, cmMusNext];
    if Result then Exec(FindCmd(K, M));
  end;
  if Screen = scMusic then MsCur := EnsureRange(MsCur, 0, High(Mu.Songs));
end;

procedure TApp.MsLouder(By: Integer);
begin
  Mu.Louder(By);
  Say('Volume ' + IntToStr(Mu.Volume) + '%');
end;

{ A click on one of the two scales, or moving along it. 2: the button below the panels }
procedure TApp.MsSlide(Which, X: Integer);
begin
  MsDrag := Which;
  case Which of
    0: if Mu.Long > 0 then Mu.SeekTo((X - MsBar.X) / MsBar.W * Mu.Long);
    1: if MsVol.W > 0 then Mu.Louder(EnsureRange((X - MsVol.X) * 100 div MsVol.W, 0, 100) - Mu.Volume);
    2: Mu.Next(-1);
  end;
end;

procedure TApp.MsWheel(N: Integer);
begin
  if MX < MsBar.X + MsBar.W then begin if N < 0 then MsLouder(5) else MsLouder(-5) end
  else MsCur := EnsureRange(MsCur + N, 0, High(Mu.Songs));
end;