{ PDF documents, and the pages that the engine makes of Word and PowerPoint files. Reading: the pages in one long column, drawn by the engine in dngpdf as
  they come into view. Editing: an overview of small pages that are marked, moved, turned
  and deleted like files in a panel. Included by dngapp.pas; the terminal interface has
  the same keys in PDFVIEW.PAS. }

const
  PdGap = 14;                              { between two pages }
  PdMost = 24 * 1024 * 1024;               { pixels that are kept }
  PdWhole = 6 * 1024 * 1024;               { a page up to this size is drawn as a whole }

function Dec1(V: Single): AnsiString;
begin
  Str(V:0:1, Result);
end;

{ F, or something like it that is not taken }
function FreeName_(const F: AnsiString): AnsiString;
begin
  if Exists(F) then Result := FreeName(F) else Result := F;
end;

{ ---- opening and closing ---- }

procedure TApp.PdReset;
begin
  FreeAndNil(Bk); FreeAndNil(Pd);
  GdHeadBook := nil; GdTab := 0; GdMoved := True; GdDrag := False; GdCur.W := 0;
  PdPics := nil; PdSmall := nil; PdLinks := nil; PdPos := nil; PdMark := nil; PdHist := nil; PdHeads := nil;
  PdHits := nil; PdSel := nil; PdSelText := '';
  PdZ := 0; PdRevAt := -1; PdTop := 0; PdLeft := 0; PdHistAt := 0; PdCur := 0; PdGTop := 0;
  PdFit := 1; PdZoom := 1; PdFind := ''; PdHitPage := 0; PdHitAt := 0; PdLeftOver := 0;
  PdLkPage := 0; PdLkAt := -1; PdOver := False; PdReady := False; PdLeave := False; PdDrag := False; PdPick := False;
  PdAdd := nil;
end;

{ Over: the overview, where pages are edited }
procedure TApp.OpenPdf(const F: AnsiString; Over: Boolean);
begin
  PdReset;
  Pd := TPdfDoc.Create;
  Pd.Open(F);
  PdOver := Over;
  Screen := scPdf; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Dirty := True;
end;

procedure TApp.ClosePdf;
var
  N: AnsiString;
begin
  N := '';
  if (Pd <> nil) and SameName(ParentOf(Pd.Path), P[Act].Path) then N := NameOf(Pd.Path);
  if (N = '') and (P[Act].Now_ <> nil) then N := P[Act].Now_^.Name;
  PdReset;
  Screen := scPanels; Ov := ovNone;
  Msg := ''; MsgBad := False;
  Load(Act, P[Act].Path, N);
  Load(1 - Act, P[1 - Act].Path, '');
  PvPath := '';
end;

function TApp.PdName: AnsiString;
begin
  if Pd.Path = '' then Result := 'New document' else Result := NameOf(Pd.Path);
end;

{ The document has been read, or has got its password }
procedure TApp.PdOpened;
begin
  PdReady := True;
  { their pages cannot be changed, only copied: that is asked for with F4 here }
  if Pd.Office and PdOver then begin PdOver := False; Say('Office files can be read here, but not changed') end;
  SetLength(PdMark, Pd.Pages);
  PdHeads := Pd.Outline;
  Dirty := True;
end;

{ Several files become one new document }
procedure TApp.PdfJoin(const L: TStrings_);
var
  I, N, Was: Integer;
begin
  PdReset;
  Pd := TPdfDoc.Create;
  if not Pd.OpenNew_ then begin Say('No document could be made: ' + Pd.Err, True); PdReset; Exit end;
  Errs := nil; N := 0;
  for I := 0 to High(L) do
  begin
    if not IsPdfPart(L[I]) then begin Push(Errs, NameOf(L[I]) + ': only PDF, JPEG and PNG files can be joined'); Continue end;
    Was := Pd.Pages;
    if Pd.Insert(Was + 1, L[I], '') then Inc(N) else Push(Errs, NameOf(L[I]) + ': ' + Pd.Err);
    if Pd.Gone then Break;
  end;
  if (N = 0) or Pd.Gone then
  begin
    if Errs <> nil then Say(Errs[0], True);
    Errs := nil;
    PdReset;
    Exit;
  end;
  Screen := scPdf; Ov := ovNone; Msg := ''; MsgBad := False;
  PdOver := True;
  PdSaveTo := JoinPath(ParentOf(L[0]), 'Joined.pdf');
  PdOpened;
  if Errs <> nil then
  begin
    ErrTitle := Plural(Length(Errs), 'file is', 'files are') + ' not in the new document';
    Ov := ovErrors; List := 0; ListTop := 0;
  end
  else Say('Joined ' + Plural(N, 'file', 'files') + '. F2 saves the new document.');
end;

{ ---- what the engine sends ---- }

procedure TApp.PdTick;
var
  W_: TPdfWhat;
  Good: Boolean;
  R: RawByteString;
  Path_: AnsiString;

  { "width height" and the pixels }
  procedure Take(out Pic: TPdfPic);
  var
    At_, I: Integer;
    L: AnsiString;
  begin
    At_ := 1;
    L := NextLine(R, At_);
    Pic := PdAsked;
    I := Pos(' ', L);
    Pic.W := StrToIntDef(Copy(L, 1, I - 1), 0); Pic.H := StrToIntDef(Copy(L, I + 1, 9), 0);
    if Int64(Pic.W) * Pic.H * 4 <> Length(R) - At_ + 1 then begin Pic.W := 0; Pic.H := 0 end;
    SetLength(Pic.Pix, Pic.W * Pic.H);
    if Pic.Pix <> nil then Move(R[At_], Pic.Pix[0], Length(Pic.Pix) * 4);
    Inc(PdClock); Pic.Used := PdClock;
  end;

  procedure Keep;
  var
    Pic: TPdfPic;
    I, Old: Integer;
    Sum: Int64;
  begin
    Take(Pic);
    { one picture of a page is enough }
    for I := High(PdPics) downto 0 do if PdPics[I].Page = Pic.Page then Delete(PdPics, I, 1);
    SetLength(PdPics, Length(PdPics) + 1);
    PdPics[High(PdPics)] := Pic;
    repeat
      Sum := 0; Old := 0;
      for I := 0 to High(PdPics) do
      begin
        Inc(Sum, Length(PdPics[I].Pix));
        if PdPics[I].Used < PdPics[Old].Used then Old := I;
      end;
      if (Sum <= PdMost) or (Length(PdPics) < 3) then Break;
      Delete(PdPics, Old, 1);
    until False;
  end;

  procedure Found_;
  var
    At_, N: Integer;
    L: AnsiString;
  begin
    At_ := 1;
    L := NextLine(R, At_);
    N := StrToIntDef(Copy(L, 6, 9), 0);
    if Pos('page ', L) = 1 then
    begin
      PdHits := ParseBoxes(R, At_, MaxInt);
      PdHitPage := N;
      if PdFindWay < 0 then PdHitAt := High(PdHits) else PdHitAt := 0;
      PdLeftOver := 0;
      PdSeeHit;
      Msg := '';
    end
    else if Pos('more ', L) = 1 then
    begin
      Dec(PdLeftOver, ((N - PdFindAt) * PdFindWay + Pd.Pages) mod Pd.Pages);
      PdFindAt := N;
    end
    else begin
      PdLeftOver := 0;
      PdHits := nil; PdHitPage := 0;
      Say('"' + PdFind + '" was not found');
    end;
  end;

  procedure Selected;
  var
    At_, N: Integer;
  begin
    At_ := 1;
    N := StrToIntDef(NextLine(R, At_), 0);
    PdSel := ParseBoxes(R, At_, N);
    PdSelPage := PdAsked.Page;
    PdSelText := Copy(R, At_, MaxInt);
  end;

  procedure Links_;
  var
    I: Integer;
  begin
    if Length(PdLinks) > 60 then PdLinks := Copy(PdLinks, 30, 60);
    I := Length(PdLinks);
    SetLength(PdLinks, I + 1);
    PdLinks[I].Page := PdAsked.Page;
    PdLinks[I].L := ParseLinks(R);
  end;

begin
  if Pd = nil then Exit;
  if Pd.Poll(W_, Good, R) then
  begin
    Dirty := True;
    if W_ = pwOpen then
    begin
      if Good then
        if Pd.Sheets > 0 then GdOpened
        else if Pd.NeedPass then Ask(prPdfPw, NameOf(Pd.Path) + ' is protected', 'Password', 'Open', '')
        else PdOpened
      else begin
        { its bytes can still be looked at }
        Path_ := Pd.Path;
        PdReset;
        ShowDoc(Path_, False);
        Say('Shown as plain bytes: ' + R, True);
      end;
      Exit;
    end;
    if Pd.Gone then
    begin
      if Pd.Modified then Say('The PDF reader stopped, and your changes are lost: ' + PdName, True)
      else Say('The PDF reader stopped at ' + PdName + '. The file may be damaged.', True);
      PdReset; Screen := scPanels; Ov := ovNone;
      Exit;
    end;
    if PdAsked.Rev = Pd.Rev then
      case W_ of
        pwRender: if Good then Keep else begin PdAsked.W := 0; SetLength(PdPics, Length(PdPics) + 1); PdPics[High(PdPics)] := PdAsked end;
        pwThumb: begin if Good then Take(PdSmall[PdAsked.Page - 1]) else PdSmall[PdAsked.Page - 1] := PdAsked end;
        pwLinks: Links_;
        pwFind: Found_;
        pwSelect: if Good and PdPick then Selected;
      end;
  end;
  { what is on screen and still missing was noted when it was drawn }
  if (Pd <> nil) and Pd.Idle and PdReady then PdNext;
end;

{ Asks for the next thing that is wanted, the most urgent first }
procedure TApp.PdNext;

  procedure Post_(What: TPdfWhat; const A: array of AnsiString);
  begin
    PdAsked.Rev := Pd.Rev;
    Pd.Post(What, A);
  end;

begin
  if PdPick and PdSelAsk then
  begin
    PdSelAsk := False;
    PdAsked := Default(TPdfPic);
    PdAsked.Page := PdSelPage0;
    Post_(pwSelect, ['select', IntToStr(PdSelPage0), Dec1(PdSelX0), Dec1(PdSelY0), Dec1(PdSelX1), Dec1(PdSelY1), IntToStr(PdSelMode)]);
  end
  else if PdLeftOver > 0 then
  begin
    PdAsked := Default(TPdfPic);
    Post_(pwFind, ['find', IntToStr(PdFindAt), IntToStr(PdFindWay), IntToStr(PdLeftOver), PdFind]);
  end
  else if PdMiss <> pwNone then
  begin
    PdAsked := PdWant;
    with PdWant do
      case PdMiss of
        pwRender: Post_(pwRender, ['render', IntToStr(Page), IntToStr(Z), IntToStr(Ord(Dark)), IntToStr(X), IntToStr(Y), IntToStr(W), IntToStr(H)]);
        pwThumb: Post_(pwThumb, ['render', IntToStr(Page), IntToStr(Z), IntToStr(Ord(Dark)), '0', '0', '0', '0']);
        pwLinks: Post_(pwLinks, ['links', IntToStr(Page)]);
      end;
    PdMiss := pwNone;
  end;
end;

procedure TApp.PdWish(What: TPdfWhat; const Pic: TPdfPic);
begin
  if PdMiss = pwNone then begin PdMiss := What; PdWant := Pic end;
end;

{ ---- where things are ---- }

{ Finds out how big the pages are and where each of them begins }
procedure TApp.PdLayout;
var
  I, Z, At_, H0: Integer;
  Wide, Tall, One, Sc, Part, Mid: Double;
  Y: Int64;
begin
  if Pd.Pages = 0 then begin PdPos := nil; PdRevAt := Pd.Rev; Exit end;
  Wide := 1; Tall := 1;
  for I := 0 to Pd.Pages - 1 do
  begin
    if Pd.Sizes[I].W > Wide then Wide := Pd.Sizes[I].W;
    if Pd.Sizes[I].H > Tall then Tall := Pd.Sizes[I].H;
  end;
  One := S * 96 / 72;                      { life-size on an ordinary screen }
  Sc := One * PdZoom;
  if PdFit > 0 then
  begin
    Sc := (PdView.W - D(40)) / Wide;
    { a wide window does not need letters as big as a thumb }
    if Sc > One * 1.4 then Sc := One * 1.4;
    if (PdFit = 2) and (Sc > (PdView.H - D(20)) / Tall) then Sc := (PdView.H - D(20)) / Tall;
  end;
  Z := Round(Sc * 1000);
  if Z < 30 then Z := 30;
  if Z * Wide / 1000 > 30000 then Z := Trunc(30000 * 1000 / Wide);
  if Z * Tall / 1000 > 30000 then Z := Trunc(30000 * 1000 / Tall);
  if (Z = PdZ) and (PdRevAt = Pd.Rev) then Exit;
  { what is at the top stays there }
  At_ := 0; Part := 0;
  if (PdPos <> nil) and (PdZ > 0) then
  begin
    At_ := PdAt(0);
    H0 := PdH(At_);
    Part := (PdTop - PdPos[At_]) / H0;
    if At_ > Pd.Pages - 1 then begin At_ := Pd.Pages - 1; Part := 0 end;
  end;
  PdZ := Z; PdRevAt := Pd.Rev;
  SetLength(PdPos, Pd.Pages + 1);
  Y := 0;
  for I := 0 to Pd.Pages - 1 do begin PdPos[I] := Y; Inc(Y, PdH(I) + D(PdGap)) end;
  PdPos[Pd.Pages] := Y;
  PdTop := PdPos[At_] + Round(Part * PdH(At_));
  { and what is in the middle stays in the middle }
  Mid := 0.5;
  if PdWide > PdView.W - D(20) then Mid := (PdLeft + (PdView.W - D(20)) / 2) / PdWide;
  PdWide := Round(Wide * Z / 1000);
  PdLeft := Round(PdWide * Mid - (PdView.W - D(20)) / 2);
end;

function TApp.PdW(I: Integer): Integer;
begin
  if I > High(Pd.Sizes) then I := High(Pd.Sizes);
  Result := Round(Pd.Sizes[I].W * PdZ / 1000);
  if Result < 1 then Result := 1;
end;

function TApp.PdH(I: Integer): Integer;
begin
  if I > High(Pd.Sizes) then I := High(Pd.Sizes);
  Result := Round(Pd.Sizes[I].H * PdZ / 1000);
  if Result < 1 then Result := 1;
end;

{ The page, from 0, that is DY pixels below the top of the view }
function TApp.PdAt(DY: Integer): Integer;
var
  A, B, M: Integer;
begin
  A := 0; B := High(PdPos) - 1;
  while A < B do
  begin
    M := (A + B + 1) div 2;
    if PdPos[M] <= PdTop + DY then A := M else B := M - 1;
  end;
  Result := A;
end;

{ The page someone would say they are reading }
function TApp.PdNow: Integer;
begin
  if PdPos = nil then Exit(0);
  Result := PdAt(PdView.H div 3);
end;

function TApp.PdRect(I: Integer): TRect;
begin
  Result.W := PdW(I); Result.H := PdH(I);
  if PdWide <= PdView.W - D(20) then Result.X := PdView.X + (PdView.W - Result.W) div 2
  else Result.X := PdView.X + D(10) - PdLeft + (PdWide - Result.W) div 2;
  Result.Y := PdView.Y + D(10) + Integer(PdPos[I] - PdTop);
end;

function TApp.PdBox(I: Integer; const B: TPdfBox): TRect;
var
  R: TRect;
begin
  R := PdRect(I);
  Result.X := R.X + Trunc(B.X0 * PdZ / 1000); Result.Y := R.Y + Trunc(B.Y0 * PdZ / 1000);
  Result.W := Trunc((B.X1 - B.X0) * PdZ / 1000) + 1; Result.H := Trunc((B.Y1 - B.Y0) * PdZ / 1000) + 1;
end;

procedure TApp.PdScroll(DY, DX: Int64);
var
  Most: Int64;
begin
  if PdPos = nil then Exit;
  Most := PdPos[High(PdPos)] - D(PdGap) + D(20) - PdView.H;
  if Most < 0 then Most := 0;
  PdTop := PdTop + DY;
  if PdTop > Most then PdTop := Most;
  if PdTop < 0 then PdTop := 0;
  Most := PdWide - (PdView.W - D(20));
  if Most < 0 then Most := 0;
  PdLeft := PdLeft + DX;
  if PdLeft > Most then PdLeft := Most;
  if PdLeft < 0 then PdLeft := 0;
  Dirty := True;
end;

{ N from 1, Y in points }
procedure TApp.PdGo(N: Integer; Y: Single; Remember: Boolean);
begin
  if (N < 1) or (N > Pd.Pages) or (PdPos = nil) then Exit;
  if Remember then
  begin
    SetLength(PdHist, PdHistAt + 2);
    PdHist[PdHistAt] := PdTop / PdZ;
    Inc(PdHistAt);
  end;
  PdTop := PdPos[N - 1];
  if Y > 0 then PdTop := PdTop + Round(Y * PdZ / 1000) - D(24);
  PdScroll(0, 0);
  if Remember then PdHist[PdHistAt] := PdTop / PdZ;
end;

procedure TApp.PdBack(Dir: Integer);
begin
  if (PdHistAt + Dir < 0) or (PdHistAt + Dir > High(PdHist)) then
  begin
    if Dir < 0 then Say('This is where you began. Esc closes the document.') else Say('There is no next place');
    Exit;
  end;
  PdHist[PdHistAt] := PdTop / PdZ;
  Inc(PdHistAt, Dir);
  PdTop := Round(PdHist[PdHistAt] * PdZ);
  PdScroll(0, 0);
end;

procedure TApp.PdBigger(F: Double);
var
  One: Double;
begin
  One := S * 96 / 72;
  if PdFit > 0 then PdZoom := PdZ / 1000 / One;
  PdZoom := Round(PdZoom * F * 20) / 20;
  if PdZoom < 0.1 then PdZoom := 0.1;
  if PdZoom > 8 then PdZoom := 8;
  PdFit := 0;
  Dirty := True;
end;

{ ---- links ---- }

{ nil when they are not known yet, which is then asked for }
function TApp.PdLinksOf(I: Integer; Wait: Boolean): TPdfLinks;
var
  K: Integer;
  R: RawByteString;
  W_: TPdfPic;
begin
  for K := 0 to High(PdLinks) do if PdLinks[K].Page = I + 1 then Exit(PdLinks[K].L);
  Result := nil;
  if Wait then
  begin
    if not Pd.Ask(['links', IntToStr(I + 1)], R) then Exit;
    Result := ParseLinks(R);
    K := Length(PdLinks);
    SetLength(PdLinks, K + 1);
    PdLinks[K].Page := I + 1; PdLinks[K].L := Result;
    Exit;
  end;
  W_ := Default(TPdfPic);
  W_.Page := I + 1;
  PdWish(pwLinks, W_);
end;

procedure TApp.PdLink(Dir: Integer);
var
  I, K, Last: Integer;
  L: TPdfLinks;
  B: TRect;
  T0: QWord;

  function Seen: Boolean;
  begin
    B := PdBox(I, L[K].R);
    Seen := (B.Y >= PdView.Y) and (B.Y + B.H <= PdView.Y + PdView.H);
  end;

  { on the side of the window where one comes from }
  function Passed: Boolean;
  begin
    B := PdBox(I, L[K].R);
    if Dir > 0 then Passed := B.Y < PdView.Y else Passed := B.Y + B.H > PdView.Y + PdView.H;
  end;

begin
  if PdPos = nil then Exit;
  { from the chosen one, or from what is on screen }
  I := PdLkPage - 1; K := PdLkAt;
  if I >= 0 then begin L := PdLinksOf(I, True); if (K > High(L)) or not Seen then I := -1 end;
  if I < 0 then
  begin
    if Dir > 0 then begin I := PdAt(0); K := -1 end
    else begin I := PdAt(PdView.H); K := MaxInt end;
    L := PdLinksOf(I, True);
    if K = MaxInt then K := Length(L);
    repeat Inc(K, Dir) until (K < 0) or (K > High(L)) or not Passed;
    Dec(K, Dir);
  end;
  T0 := NowMs; Last := I;
  repeat
    Inc(K, Dir);
    if (K >= 0) and (K <= High(L)) then Break;
    Inc(I, Dir);
    if (I < 0) or (I >= Pd.Pages) or (NowMs - T0 > 700) then begin Say('There are no more links near here'); Exit end;
    L := PdLinksOf(I, True);
    if Dir > 0 then K := -1 else K := Length(L);
  until False;
  if I <> Last then PdMiss := pwNone;
  PdLkPage := I + 1; PdLkAt := K;
  B := PdBox(I, L[K].R);
  if (B.Y < PdView.Y + D(10)) or (B.Y + B.H > PdView.Y + PdView.H - D(10)) then PdScroll(B.Y - PdView.Y - PdView.H div 3, 0);
  Dirty := True;
end;

function TApp.PdLinkText(Page, N: Integer): AnsiString;
var
  L: TPdfLinks;
begin
  Result := '';
  if Page < 1 then Exit;
  L := PdLinksOf(Page - 1, False);
  if (N < 0) or (N > High(L)) then Exit;
  if L[N].Page > 0 then Result := 'Page ' + IntToStr(L[N].Page) else Result := L[N].Url;
end;

procedure TApp.PdFollow;
var
  L: TPdfLinks;
begin
  L := nil;
  if PdLkPage > 0 then L := PdLinksOf(PdLkPage - 1, True);
  if (PdLkAt < 0) or (PdLkAt > High(L)) then begin Say('Choose a link first with Tab'); Exit end;
  if L[PdLkAt].Page > 0 then PdGo(L[PdLkAt].Page, L[PdLkAt].Y, True)
  else if Pos('mailto:', LowerCase(L[PdLkAt].Url)) = 1 then
  begin
    ClipPut(Copy(L[PdLkAt].Url, 8, MaxInt));
    Say('Copied the address ' + Copy(L[PdLkAt].Url, 8, MaxInt));
  end
  else if PdfMayGo(L[PdLkAt].Url) then
    if ToolPath(tlWeb) = '' then Say(ToolMissing(tlWeb), True) else WebGo(L[PdLkAt].Url, -1)
  else Say('Links of this kind do not work here: ' + L[PdLkAt].Url, True);
end;

{ ---- finding ---- }

procedure TApp.PdSeeHit;
var
  B: TRect;
begin
  if (PdHitPage < 1) or (PdHitAt < 0) or (PdHitAt > High(PdHits)) or (PdPos = nil) then Exit;
  B := PdBox(PdHitPage - 1, PdHits[PdHitAt]);
  if (B.Y < PdView.Y + D(10)) or (B.Y + B.H > PdView.Y + PdView.H - D(10)) then PdScroll(B.Y - PdView.Y - PdView.H div 3, 0);
  if (B.X < PdView.X) or (B.X + B.W > PdView.X + PdView.W) then PdScroll(0, B.X - PdView.X - PdView.W div 3);
end;

procedure TApp.PdLook(Next_: Boolean);
begin
  if PdFind = '' then Exit;
  if Next_ and (PdHitPage > 0) and (PdHitAt < High(PdHits)) then begin Inc(PdHitAt); PdSeeHit; Exit end;
  PdFindWay := 1;
  if Next_ and (PdHitPage > 0) then PdFindAt := PdHitPage mod Pd.Pages + 1 else PdFindAt := PdAt(0) + 1;
  PdLeftOver := Pd.Pages;
  if not Next_ then begin PdHits := nil; PdHitPage := 0 end;
end;

{ ---- the pages one below the other ---- }

procedure TApp.PdPaper(I: Integer; const Q: TRect);
var
  K, Best, X0, Y0, X1, Y1: Integer;
  W_: TPdfPic;
begin
  { the part that can be seen, in pixels of the page }
  X0 := PdView.X - Q.X; Y0 := PdView.Y - Q.Y; X1 := X0 + PdView.W; Y1 := Y0 + PdView.H;
  if X0 < 0 then X0 := 0;
  if Y0 < 0 then Y0 := 0;
  if X1 > Q.W then X1 := Q.W;
  if Y1 > Q.H then Y1 := Q.H;
  if PdDark then K := Integer($FF000000) else K := Integer($FFFFFFFF);
  C.Fill(Q.X, Q.Y, Q.W, Q.H, TColor(K));
  Best := -1;
  for K := 0 to High(PdPics) do
    if (PdPics[K].Page = I + 1) and (PdPics[K].Rev = Pd.Rev) and (PdPics[K].Dark = PdDark) then Best := K;
  if Best >= 0 then
    with PdPics[Best] do
    begin
      Inc(PdClock); Used := PdClock;
      if (Z = PdZ) and (W = 0) then Exit;    { it cannot be drawn }
      if Z = PdZ then C.Picture(Pix, W, H, Q.X + X, Q.Y + Y, W, H)
      else if W > 0 then
        { until the right one is there }
        C.Picture(Pix, W, H, Q.X + Round(X * PdZ / Z), Q.Y + Round(Y * PdZ / Z), Round(W * PdZ / Z), Round(H * PdZ / Z));
      if (Z = PdZ) and (X <= X0) and (Y <= Y0) and (X + W >= X1) and (Y + H >= Y1) then Exit;
      { a whole page that turned out a pixel smaller }
      if (Z = PdZ) and All then Exit;
    end;
  W_ := Default(TPdfPic);
  W_.Page := I + 1; W_.Z := PdZ; W_.Dark := PdDark;
  if Int64(Q.W) * Q.H <= PdWhole then W_.All := True
  else begin
    { and half a view more on each side, for scrolling }
    W_.X := X0 - PdView.W div 4; W_.Y := Y0 - PdView.H div 2;
    if W_.X < 0 then W_.X := 0;
    if W_.Y < 0 then W_.Y := 0;
    W_.W := X1 + PdView.W div 4 - W_.X; W_.H := Y1 + PdView.H div 2 - W_.Y;
    if W_.X + W_.W > Q.W then W_.W := Q.W - W_.X;
    if W_.Y + W_.H > Q.H then W_.H := Q.H - W_.Y;
  end;
  PdWish(pwRender, W_);
end;

procedure TApp.DrawPdf;
var
  R, Q, B: TRect;
  I, K, First, Last, W_: Integer;
  Info, Tip: AnsiString;
  L: TPdfLinks;
  Q0: TPdfPic;
begin
  PdMiss := pwNone;
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  if Msg <> '' then Dec(R.H, D(30));
  PdView := RectOf(R.X + D(2), R.Y + D(2), R.W - D(16), R.H - D(4));
  if PdReady then
  begin
    if PdOver then begin DrawPages(R); Exit end;
    PdLayout;
    PdScroll(0, 0);
    Info := 'Page ' + IntToStr(PdNow + 1) + ' of ' + Grouped(Pd.Pages) + ', ' + IntToStr(Round(PdZ / 1000 / (S * 96 / 72) * 100)) + '%';
    if Pd.Modified then Info := 'Changed. ' + Info;
  end
  else Info := 'Opening';
  Tip := PdName;
  if Pd.Title <> '' then Tip := Pd.Title;
  DrawDocHead(icDoc, Tip, Info, T.Doc);
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.PanelOff);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Tip := '';
  if not PdReady then Txt(faSans, fs, R.X + D(24), R.Y + D(36), 'Opening the document', T.Dim)
  else begin
    Hit(PdView, hkText, 0, 0);
    C.Clip(PdView);
    First := PdAt(0); Last := PdAt(PdView.H);
    for I := First to Last do
    begin
      Q := PdRect(I);
      PdPaper(I, Q);
      if I + 1 = PdHitPage then
        for K := 0 to High(PdHits) do
        begin
          B := PdBox(I, PdHits[K]);
          if K = PdHitAt then begin C.Fill(B.X, B.Y, B.W, B.H, $80FF9000); C.Frame(B.X - D(1), B.Y - D(1), B.W + D(2), B.H + D(2), 0, 1.5 * S, $FFD06000) end
          else C.Fill(B.X, B.Y, B.W, B.H, $60FFD000);
        end;
      if PdPick and (I + 1 = PdSelPage) then
        for K := 0 to High(PdSel) do
        begin B := PdBox(I, PdSel[K]); C.Fill(B.X, B.Y, B.W, B.H, $604090FF) end;
      L := PdLinksOf(I, False);
      for K := 0 to High(L) do
      begin
        B := PdBox(I, L[K].R);
        if (I + 1 = PdLkPage) and (K = PdLkAt) then
        begin
          { on white and on black paper alike }
          C.Round(B.X - D(2), B.Y - D(2), B.W + D(4), B.H + D(4), D(3), $30B06000);
          C.Frame(B.X - D(3), B.Y - D(3), B.W + D(6), B.H + D(6), D(4), 2 * S, $FFC46A00);
          Tip := PdLinkText(I + 1, K);
        end
        else if Hot(B) and InRect(PdView, MX, MY) then
        begin
          C.Round(B.X - D(2), B.Y - D(2), B.W + D(4), B.H + D(4), D(3), $30B06000);
          Tip := PdLinkText(I + 1, K);
        end;
        if (B.Y < PdView.Y + PdView.H) and (B.Y + B.H > PdView.Y) then Hit(B, hkLink, I + 1, K);
      end;
      C.Frame(Q.X - 1, Q.Y - 1, Q.W + 2, Q.H + 2, 0, 1, T.Line);
    end;
    { the next page is drawn before it is needed }
    if (PdMiss = pwNone) and (Last + 1 < Pd.Pages) and (Int64(PdW(Last + 1)) * PdH(Last + 1) <= PdWhole) then
    begin
      W_ := 0;
      for K := 0 to High(PdPics) do
        if (PdPics[K].Page = Last + 2) and (PdPics[K].Z = PdZ) and (PdPics[K].Dark = PdDark) and (PdPics[K].Rev = Pd.Rev) then W_ := 1;
      Q0 := Default(TPdfPic);
      Q0.Page := Last + 2; Q0.Z := PdZ; Q0.Dark := PdDark; Q0.All := True;
      if W_ = 0 then PdWish(pwRender, Q0);
    end;
    if Tip <> '' then
    begin
      { where the link leads }
      Tip := FitText(faSans, (fsS + 0.5) * S, Tip, PdView.W * 0.7, fitMiddle);
      W_ := Round(TW(faSans, fsS + 0.5, Tip)) + D(24);
      B := RectOf(PdView.X + D(8), PdView.Y + PdView.H - D(34), W_, D(26));
      C.Round(B.X, B.Y, B.W, B.H, R_(6), T.Raised);
      C.Frame(B.X, B.Y, B.W, B.H, R_(6), S, T.Line);
      Txt(faSans, fsS + 0.5, B.X + D(12), B.Y + D(17.5), Tip, T.Text);
    end;
    C.NoClip;
    if Pd.Pages = 0 then Txt(faSans, fs, R.X + D(24), R.Y + D(36), 'This document has no pages.', T.Dim)
    else DrawTrack(R.X + R.W - D(8), R.Y + D(8), R.H - D(16), PdTop, PdView.H, PdPos[High(PdPos)], True);
  end;
  if Msg <> '' then DrawShell(R.Y + R.H + D(1));
  if PdDark then Tip := 'White paper' else Tip := 'Dark paper';
  if Pd.Office then BarCells(['Esc', 'Tab', 'Ctrl+L', 'Alt+F1', 'F2', 'F4', 'F7', 'Shift+F7', 'F8'],
                             ['Close', 'Next link', 'Go to', 'Contents', 'Save as PDF', 'Pages', 'Find', 'Find next', Tip])
  else BarCells(['Esc', 'Tab', 'Ctrl+L', 'Alt+F1', 'F4', 'F7', 'Shift+F7', 'F8'],
                ['Close', 'Next link', 'Go to', 'Contents', 'Edit pages', 'Find', 'Find next', Tip]);
end;

{ ---- the overview ---- }

{ The marked pages, or the one under the cursor; from 1 }
function TApp.PdChosen: TPages;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(PdMark) do
    if PdMark[I] then begin SetLength(Result, Length(Result) + 1); Result[High(Result)] := I + 1 end;
  if (Result = nil) and (PdCur < Pd.Pages) then begin SetLength(Result, 1); Result[0] := PdCur + 1 end;
end;

function TApp.PdPagesText(const L: TPages): AnsiString;
begin
  if Length(L) = 1 then Result := 'page ' + IntToStr(L[0]) else Result := Grouped(Length(L)) + ' pages';
end;

procedure TApp.DrawPages(const R: TRect);
var
  I, Row, X, Y, CW, CH, BW, BH, Z, N, Base: Integer;
  Q, F: TRect;
  Info: AnsiString;
  Q0: TPdfPic;
  Fg: TColor;
  W0: Double;
begin
  N := 0;
  for I := 0 to High(PdMark) do if PdMark[I] then Inc(N);
  Info := Plural(Pd.Pages, 'page', 'pages');
  if N > 0 then Info := Grouped(N) + ' of ' + Info + ' marked';
  if Pd.Modified then Info := 'Changed. ' + Info;
  DrawDocHead(icDoc, PdName, Info, T.Doc);
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  BW := D(132); BH := D(170);
  CW := D(160); CH := D(212);
  PdCols := (R.W - D(28)) div CW;
  if PdCols < 1 then PdCols := 1;
  PdRows := (R.H - D(12)) div CH;
  if PdRows < 1 then PdRows := 1;
  if PdCur > Pd.Pages - 1 then PdCur := Pd.Pages - 1;
  if PdCur < 0 then PdCur := 0;
  if PdCur div PdCols < PdGTop then PdGTop := PdCur div PdCols;
  if PdCur div PdCols >= PdGTop + PdRows then PdGTop := PdCur div PdCols - PdRows + 1;
  I := (Pd.Pages + PdCols - 1) div PdCols - PdRows;
  if PdGTop > I then PdGTop := I;
  if PdGTop < 0 then PdGTop := 0;
  if Length(PdSmall) <> Pd.Pages then SetLength(PdSmall, Pd.Pages);
  C.Clip(PdView);
  for Row := 0 to PdRows do
    for I := (PdGTop + Row) * PdCols to (PdGTop + Row + 1) * PdCols - 1 do
    begin
      if I >= Pd.Pages then Break;
      X := R.X + D(14) + (R.W - D(28) - PdCols * CW) div 2 + (I mod PdCols) * CW;
      Y := R.Y + D(8) + Row * CH;
      Q := RectOf(X + D(4), Y, CW - D(8), CH - D(6));
      Fg := T.Text;
      if PdMark[I] then Fg := T.Mark;
      if I = PdCur then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.Accent); Fg := T.OnAccent end
      else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), WithAlpha(T.Text, 16));
      Hit(Q, hkRow, 0, I);
      { as big as fits, in the middle }
      W0 := BW / Pd.Sizes[I].W;
      if W0 > BH / Pd.Sizes[I].H then W0 := BH / Pd.Sizes[I].H;
      Z := Trunc(W0 * 1000);
      if Z < 1 then Z := 1;
      F.W := Round(Pd.Sizes[I].W * Z / 1000); F.H := Round(Pd.Sizes[I].H * Z / 1000);
      F.X := X + (CW - F.W) div 2; F.Y := Y + D(8) + (BH - F.H) div 2;
      C.Fill(F.X, F.Y, F.W, F.H, $FFFFFFFF);
      with PdSmall[I] do
        if (Page = I + 1) and (Z = Trunc(W0 * 1000)) and (Rev = Pd.Rev) then begin if Pix <> nil then C.Picture(Pix, W, H, F.X, F.Y, F.W, F.H) end
        else begin
          { the turned or moved page may be shown meanwhile, if it has the same shape }
          if (Pix <> nil) and (Abs(W - F.W) < 2) and (Abs(H - F.H) < 2) and (Page = -I - 1) then C.Picture(Pix, W, H, F.X, F.Y, F.W, F.H);
          Q0 := Default(TPdfPic);
          Q0.Page := I + 1; Q0.Z := Trunc(W0 * 1000); Q0.All := True;
          if Q0.Z < 1 then Q0.Z := 1;
          PdWish(pwThumb, Q0);
        end;
      if PdMark[I] then
      begin
        C.Frame(F.X - D(2), F.Y - D(2), F.W + D(4), F.H + D(4), R_(2), 2 * S, T.Mark);
        C.Round(F.X + F.W - D(19), F.Y + D(3), D(16), D(16), D(8), T.Mark);
        C.Icon(icCheck, F.X + F.W - D(18), F.Y + D(4), D(14), T.Panel);
      end
      else C.Frame(F.X - 1, F.Y - 1, F.W + 2, F.H + 2, 0, 1, T.Line);
      Base := Y + CH - D(16);
      Info := IntToStr(I + 1);
      Txt(faSans, fsS + 0.5, X + (CW - TW(faSans, fsS + 0.5, Info)) / 2, Base, Info, Fg);
    end;
  C.NoClip;
  if Pd.Pages = 0 then Txt(faSans, fs, R.X + D(24), R.Y + D(36), 'There are no pages yet. Shift+F5 adds some.', T.Dim);
  DrawTrack(R.X + R.W - D(8), R.Y + D(8), R.H - D(16), PdGTop, PdRows, (Pd.Pages + PdCols - 1) div PdCols, True);
  { pictures far from here are made again when they are needed }
  if Pd.Pages > 400 then
    for I := 0 to High(PdSmall) do
      if (PdSmall[I].Pix <> nil) and (Abs(I - PdCur) > 300) then PdSmall[I] := Default(TPdfPic);
  if Msg <> '' then DrawShell(R.Y + R.H + D(1));
  if Pd.Office then BarCells(['Esc', 'Space', 'Num +', 'Ctrl+A', 'F2', 'F5'], ['Read', 'Mark', 'Mark 1-3, 7', 'Mark all', 'Save as PDF', 'Copy out'])
  else BarCells(['Esc', 'Space', 'F2', 'F5', 'Shift+F5', 'F6', 'F8', 'Ctrl+Right', 'Ctrl+Z'],
           ['Read', 'Mark', 'Save', 'Copy out', 'Add', 'Move', 'Delete', 'Turn', 'Undo']);
end;

{ After the pages have changed: From[I] = where page I + 1 was before, 0 = it is new }
procedure TApp.PdChanged(const From: TPages; const Note: AnsiString);
var
  I: Integer;
  Sm: array of TPdfPic;
begin
  PdPics := nil; PdLinks := nil; PdHits := nil; PdHitPage := 0; PdLkPage := 0; PdPick := False; PdLeftOver := 0;
  SetLength(Sm, Pd.Pages);
  for I := 0 to High(Sm) do
    if (I <= High(From)) and (From[I] > 0) and (From[I] <= Length(PdSmall)) then
    begin
      { it can be shown until it has been drawn again }
      Sm[I] := PdSmall[From[I] - 1];
      if Sm[I].Page > 0 then Sm[I].Page := -I - 1 else Sm[I].Page := 0;
    end;
  SetLength(PdSmall, Pd.Pages);
  for I := 0 to High(Sm) do PdSmall[I] := Sm[I];
  SetLength(PdMark, 0); SetLength(PdMark, Pd.Pages);
  if PdCur > Pd.Pages - 1 then PdCur := Pd.Pages - 1;
  if PdCur < 0 then PdCur := 0;
  PdHeads := Pd.Outline;
  Say(Note);
end;

function TApp.PdMayEdit: Boolean;
begin
  Result := Pd.MayEdit;
  if Pd.Office then Say('Office files can be read here, but not changed. F5 copies pages to a PDF.', True)
  else if not Result then Say('The author of this document does not allow changes. Opening it with the author''s password would.', True);
end;

{ What is left and in which order, after L has been taken out and put before page At_ of the rest; 0 = nowhere }
procedure TApp.PdArrange(const L: TPages; At_: Integer; const Note: AnsiString);
var
  O: TPages;
  Gone_: array of Boolean;
  I, N, K: Integer;

  procedure All_;
  var
    J: Integer;
  begin
    for J := 0 to High(L) do begin O[N] := L[J]; Inc(N) end;
  end;

begin
  if not PdMayEdit then Exit;
  O := nil; Gone_ := nil;
  SetLength(Gone_, Pd.Pages + 1);
  for I := 0 to High(L) do Gone_[L[I]] := True;
  SetLength(O, Pd.Pages);
  N := 0; K := 0;
  for I := 1 to Pd.Pages do
  begin
    if Gone_[I] then Continue;
    Inc(K);
    if K = At_ then All_;
    O[N] := I; Inc(N);
  end;
  if At_ > K then All_;
  SetLength(O, N);
  if N = 0 then begin Say('A document needs at least one page', True); Exit end;
  if not Pd.Order(O) then begin Say('Not done: ' + Pd.Err, True); Exit end;
  if At_ > 0 then PdCur := At_ - 1
  else if L <> nil then PdCur := L[0] - 1;
  PdChanged(O, Note);
end;

procedure TApp.PdTurn(Degrees: Integer);
var
  L, Same: TPages;
  M: array of Boolean;
  I: Integer;
begin
  L := PdChosen;
  if (L = nil) or not PdMayEdit then Exit;
  if not Pd.Rotate(L, Degrees) then begin Say('Not done: ' + Pd.Err, True); Exit end;
  { the marks stay, so that it can be done again }
  M := Copy(PdMark, 0, Length(PdMark));
  Same := nil;
  SetLength(Same, Pd.Pages);
  for I := 0 to High(Same) do Same[I] := I + 1;
  for I := 0 to High(L) do Same[L[I] - 1] := 0;
  PdChanged(Same, 'Turned ' + PdPagesText(L));
  for I := 0 to High(M) do PdMark[I] := M[I];
end;

{ Files are put after the page under the cursor }
procedure TApp.PdAddFiles(const L: TStrings_; const Password: AnsiString);
var
  I, At_, Was, N, J: Integer;
  From: TPages;
begin
  if not PdMayEdit then Exit;
  At_ := PdCur + 2;
  if Pd.Pages = 0 then At_ := 1;
  N := 0;
  for I := 0 to High(L) do
  begin
    Was := Pd.Pages;
    if not Pd.Insert(At_ + N, L[I], Password) then
    begin
      if N > 0 then Break;
      if (Pd.Err = 'the document needs its password') or (Pd.Err = 'wrong password') then
      begin
        PdAdd := L;
        Ask(prPdfAddPw, NameOf(L[I]) + ' is protected', 'Password', 'Add', Password);
        if Password <> '' then PrErr := 'This password is wrong.';
        Exit;
      end;
      Say(NameOf(L[I]) + ' was not added: ' + Pd.Err, True);
      Exit;
    end;
    Inc(N, Pd.Pages - Was);
  end;
  From := nil;
  SetLength(From, Pd.Pages);
  for J := 0 to High(From) do
    if J < At_ - 1 then From[J] := J + 1 else if J >= At_ - 1 + N then From[J] := J + 1 - N else From[J] := 0;
  PdChanged(From, 'Added ' + Plural(N, 'page', 'pages'));
  { they are marked: turning or moving them comes next }
  for J := At_ - 1 to At_ - 2 + N do PdMark[J] := True;
  PdCur := At_ - 1;
  if Pd.Err <> '' then Say('Not everything was added: ' + Pd.Err, True);
end;

{ ---- saving ---- }

procedure TApp.PdSaveAs(Copy_: Boolean);
begin
  if Copy_ then Ask(prPdfSave, 'Save a copy of ' + PdName, 'File', 'Save', FreeName_(Pd.Path), True)
  else if Pd.Path = '' then Ask(prPdfSave, 'Save the new document', 'File', 'Save', FreeName_(PdSaveTo), True)
  else Ask(prPdfSave, 'Save ' + PdName + ' as', 'File', 'Save', Pd.Path, True);
end;

{ The pages of an Office file, All_ or the marked ones, become a PDF }
procedure TApp.PdAsPdf(All_: Boolean);
var
  F: AnsiString;
begin
  F := JoinPath(ParentOf(Pd.Path), ChangeFileExt(NameOf(Pd.Path), ''));
  PdAll := All_;
  if All_ then Ask(prPdfOut, 'Save ' + PdName + ' as a PDF', 'File', 'Save', FreeName_(F + '.pdf'), True)
  else begin
    if Length(PdChosen) < 9 then F := F + ' ' + PageList(PdChosen) else F := F + ' ' + IntToStr(Length(PdChosen)) + ' pages';
    Ask(prPdfOut, 'Copy ' + PdPagesText(PdChosen) + ' to a new file', 'File', 'Copy', FreeName_(F + '.pdf'), True);
  end;
end;

{ How: 0 asks what has to be asked, 1 has asked }
procedure TApp.PdSave(How: Integer);
var
  F: AnsiString;
begin
  if Pd.Path = '' then begin PdSaveAs(False); Exit end;
  if not Pd.Modified then begin Say('There is nothing to save'); if PdLeave then ClosePdf; Exit end;
  if (How = 0) and Pd.Signed then
  begin
    Confirm(cfPdfSigned, PdName + ' is signed', ['A signature is only valid for the document as it was.',
            'After saving, others will see that it was changed.'], ['Keep the original', 'Save anyway', 'Cancel'], False);
    Exit;
  end;
  if (How = 0) and Pd.Stale then
  begin
    Confirm(cfPdfStale, PdName + ' was changed by another program', ['Saving replaces those changes with your version.'], ['Replace', 'Cancel'], True);
    Exit;
  end;
  F := Pd.Path;
  if not PdWrite(F) then Say('Not saved: ' + Pd.Err + '. The old file is as it was.', True);
end;

function TApp.PdWrite(const F: AnsiString): Boolean;
begin
  Result := Pd.Save(F);
  if not Result then begin PdLeave := False; Exit end;
  if PdLeave then ClosePdf;
  Say('Saved ' + NameOf(F)); SavedTo(F);
end;

{ Leaves the document, or asks what to do with the changes }
procedure TApp.PdLeaveNow;
begin
  if (Pd <> nil) and Pd.Modified then
    Confirm(cfPdfClose, 'Save changes to ' + PdName + '?', [], ['Save', 'Discard', 'Cancel'], False)
  else ClosePdf;
end;

{ ---- contents ---- }

procedure TApp.DrawHeads;
var
  X, Y, W_, H_, I, N, In_: Integer;
  Q: TRect;
  Fg, Sub: TColor;
  L: AnsiString;
begin
  W_ := D(460);
  if W_ > C.W - D(30) then W_ := C.W - D(30);
  ListRows := (C.H - D(150) - D(44) * Ord(HeadsFind)) div D(28);
  if Length(PdHeads) < ListRows then ListRows := Length(PdHeads);
  { it keeps a place to say that nothing was found }
  if ListRows < 1 then ListRows := 1;
  if ListTop + ListRows <= List then ListTop := List - ListRows + 1;
  H_ := ListRows * D(28) + D(12) + D(44) * Ord(HeadsFind);
  X := D(22); Y := D(52);
  C.Shadow(X, Y, W_, H_, R_(10), D(24), D(6), 45 + 60 * Ord(T.Dark));
  C.Round(X, Y, W_, H_, R_(10), T.Raised);
  C.Frame(X, Y, W_, H_, R_(10), S, T.Line);
  Hit(RectOf(X, Y, W_, H_), hkText, 0, 0);
  if HeadsFind then
  begin
    FieldIn(RectOf(X + D(8), Y + D(8), W_ - D(16), D(36)), Inp, 'Find a name', faSans, True, False);
    Inc(Y, D(44));
    if PdHeads = nil then Txt(faSans, fs, X + D(18), Y + D(25), 'No name has this in it', T.Dim);
  end;
  Inc(Y, D(6));
  for N := 0 to ListRows - 1 do
  begin
    I := ListTop + N;
    if I > High(PdHeads) then Break;
    Q := RectOf(X + D(6), Y, W_ - D(12), D(28));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 16));
    In_ := PdHeads[I].Level;
    if In_ > 6 then In_ := 6;
    In_ := D(12) + In_ * D(16);
    L := '';
    if Screen = scPics then L := KeyName(PicChanges[I][1])
    else if PdHeads[I].Page > 0 then L := IntToStr(PdHeads[I].Page);
    if PdHeads[I].Note <> '' then
    begin
      TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(64), Y + D(19), PdHeads[I].Note, Sub);
      Txt(faSans, fs, Q.X + In_, Y + D(19), FitText(faSans, fs * S, PdHeads[I].Title, Q.W - In_ - D(76) - TW(faSans, fsS + 0.5, PdHeads[I].Note), fitEnd), Fg);
    end
    else if PdHeads[I].Level = 0 then
      Txt(faSemi, fs, Q.X + In_, Y + D(19), FitText(faSemi, fs * S, PdHeads[I].Title, Q.W - In_ - D(60), fitEnd), Fg)
    else Txt(faSans, fs, Q.X + In_, Y + D(19), FitText(faSans, fs * S, PdHeads[I].Title, Q.W - In_ - D(60), fitEnd), Fg);
    TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(14), Y + D(19), L, Sub, True);
    Hit(Q, hkPlace, I, 0);
    Inc(Y, D(28));
  end;
  DrawTrack(X + W_ - D(7), Y - ListRows * D(28) + D(2), ListRows * D(28) - D(4), ListTop, ListRows, Length(PdHeads), True);
end;

{ Has the list a line to find a name in it? The names in a program may be thousands }
function TApp.HeadsFind: Boolean;
begin
  Result := Screen in [scView, scEdit];
end;

procedure TApp.OpenHeads;
var
  I: Integer;
begin
  if Screen = scSheet then begin GdSheets; Exit end;
  if PdHeads = nil then begin Say('This document has no table of contents'); Exit end;
  Ov := ovHeads;
  List := 0; ListTop := 0;
  for I := 0 to High(PdHeads) do if (PdHeads[I].Page > 0) and (PdHeads[I].Page <= PdNow + 1) then List := I;
end;

function TApp.HeadsKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
begin
  Result := True;
  if HeadsFind and not (K in [kkEsc, kkEnter]) and (K <> kkF1) and not ListKey(K, Length(PdHeads)) then
  begin
    X := Inp.Text;
    Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
    if X <> Inp.Text then FillHeads;
    Exit;
  end;
  case K of
    kkEsc: Ov := ovNone;
    kkF1: if M = kmAlt then Ov := ovNone;
    kkF4: if Screen = scPics then Ov := ovNone;
    kkHome: begin List := 0; ListTop := 0 end;
    kkEnd: begin List := High(PdHeads) - 1; ListKey(kkDown, Length(PdHeads)) end;
    kkEnter:
      begin
        Ov := ovNone;
        if Screen = scSheet then begin Bk.ToSheet(List); GdMoved := True; Exit end;
        if HeadsFind then begin if PdHeads <> nil then GoLine(PdHeads[List].Page, 1); Exit end;
        if Screen = scPics then begin PxPick(List); Exit end;
        if PdHeads[List].Page < 1 then begin Say('This line leads nowhere'); Exit end;
        if PdOver then PdCur := PdHeads[List].Page - 1 else PdGo(PdHeads[List].Page, 0, True);
      end;
  else if not HeadsFind then ListKey(K, Length(PdHeads));
  end;
end;

{ ---- keys and mouse ---- }

function TApp.PdKey(K: Word; M: Byte): Boolean;
var
  N, Page: Integer;
begin
  Result := True;
  if MsgBad and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  if not PdReady then
  begin
    if (K = kkEsc) or (K = kkF10) then ClosePdf;
    Exit;
  end;
  if (K = kkF1) and (M = kmAlt) then begin OpenHeads; Exit end;
  if M = kmCtrl then
    case K of
      Ord('S'): begin K := kkF2; M := 0 end;
      Ord('Z'), Ord('Y'):
        begin
          N := Pd.Pages;
          if K = Ord('Z') then
          begin
            if not Pd.CanUndo then begin Say('There is nothing to undo'); Exit end;
          end
          else if not Pd.CanRedo then begin Say('There is nothing to do again'); Exit end;
          if not Pd.Undo(K = Ord('Y')) then begin Say('Not done: ' + Pd.Err, True); Exit end;
          if N <> Pd.Pages then PdSmall := nil;
          if K = Ord('Z') then PdChanged(nil, 'Took back the last change') else PdChanged(nil, 'Did it again');
          Exit;
        end;
    end;
  if K = kkF2 then
  begin
    PdLeave := False;
    if Pd.Office then PdAsPdf(True)
    else if M = kmShift then PdSaveAs(False) else PdSave(0);
    Exit;
  end;
  if (K = kkF4) and (M = 0) then
  begin
    if PdOver then PdOver := False
    else begin PdCur := PdNow; PdOver := True end;
    Msg := '';
    if not PdOver then begin PdLayout; PdGo(PdCur + 1, 0, False) end;
    Exit;
  end;
  if PdOver then Exit(PagesKey(K, M));

  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('L'), Ord('G'): begin Ask(prPdfGo, 'Go to page', '1 to ' + IntToStr(Pd.Pages), 'Go', IntToStr(PdNow + 1)); Exit end;
      Ord('='), kkPlus: begin PdBigger(1.15); Exit end;
      Ord('-'), kkMinus: begin PdBigger(1 / 1.15); Exit end;
      Ord('0'):
        begin
          if PdFit = 1 then PdFit := 2 else PdFit := 1;
          if PdFit = 1 then Say('The width of the page fits') else Say('The whole page fits');
          Exit;
        end;
      Ord('C'), kkIns:
        begin
          if PdPick and (PdSelText <> '') then begin ClipPut(PdSelText); Say('Copied the chosen text'); Exit end;
          PdCopyPage;
          Exit;
        end;
    end;
  if M = kmAlt then
    case K of
      kkLeft: begin PdBack(-1); Exit end;
      kkRight: begin PdBack(1); Exit end;
    end;
  Page := PdView.H - D(50);
  case K of
    kkEsc, kkF10, kkF3:
      if (K = kkEsc) and ((Msg <> '') and MsgBad) then begin Msg := ''; MsgBad := False end
      else if (K = kkEsc) and (PdLeftOver > 0) then begin PdLeftOver := 0; Say('Stopped') end
      else PdLeaveNow;
    kkUp: PdScroll(-D(60), 0);
    kkDown: PdScroll(D(60), 0);
    kkPgUp:
      if PdFit = 2 then PdGo(PdNow, 0, False) else PdScroll(-Page, 0);
    kkPgDn, kkSpace:
      if (K = kkSpace) and (M = kmShift) then PdScroll(-Page, 0)
      else if (PdFit = 2) and (PdNow + 2 <= Pd.Pages) then PdGo(PdNow + 2, 0, False) else PdScroll(Page, 0);
    kkHome: begin PdTop := 0; PdLeft := 0 end;
    kkEnd: PdScroll(PdPos[High(PdPos)], 0);
    kkLeft, kkRight:
      if PdWide > PdView.W - D(20) then
      begin if K = kkLeft then PdScroll(0, -D(80)) else PdScroll(0, D(80)) end
      else begin
        N := PdNow + 1;
        if K = kkRight then PdGo(N + 1, 0, False)
        { first to the top of this page }
        else if PdTop > PdPos[N - 1] + D(4) then PdGo(N, 0, False) else PdGo(N - 1, 0, False);
      end;
    kkTab: if M = kmShift then PdLink(-1) else PdLink(1);
    kkEnter: PdFollow;
    kkBack: PdBack(-1);
    kkF7:
      if (M = kmShift) and (PdFind <> '') then PdLook(True)
      else Ask(prPdfFind, 'Find in ' + PdName, 'Text', 'Find', PdFind);
    kkF8: begin PdDark := not PdDark; PdPics := nil end;
  else Result := False;
  end;
end;

{ All the text of the page being read }
procedure TApp.PdCopyPage;
var
  R: RawByteString;
  At_, N: Integer;
begin
  if not Pd.Ask(['select', IntToStr(PdNow + 1), '0', '0', '99999', '99999', '0'], R) then begin Say('Not copied: ' + Pd.Err, True); Exit end;
  At_ := 1;
  N := StrToIntDef(NextLine(R, At_), 0);
  ParseBoxes(R, At_, N);
  R := Copy(R, At_, MaxInt);
  if Trim(R) = '' then begin Say('Page ' + IntToStr(PdNow + 1) + ' has no text. It may be a picture.'); Exit end;
  ClipPut(StringReplace(R, #10, LineEnding, [rfReplaceAll]));
  Say('Copied the text of page ' + IntToStr(PdNow + 1));
end;

function TApp.PagesKey(K: Word; M: Byte): Boolean;
var
  I: Integer;
  L: TPages;
  F: AnsiString;

  procedure Go(N: Integer);
  var
    A, B, I: Integer;
  begin
    A := PdCur;
    if N > Pd.Pages - 1 then N := Pd.Pages - 1;
    if N < 0 then N := 0;
    PdCur := N;
    if M <> kmShift then Exit;
    { Shift marks what the cursor passes over, as in the panels }
    B := N;
    if A > B then begin I := A; A := B; B := I end;
    for I := A to B do PdMark[I] := True;
  end;

begin
  Result := True;
  case M of
    kmCtrl:
      case K of
        kkLeft: begin PdTurn(-90); Exit end;
        kkRight: begin PdTurn(90); Exit end;
        Ord('A'): begin for I := 0 to High(PdMark) do PdMark[I] := True; Exit end;
        Ord('I'): begin for I := 0 to High(PdMark) do PdMark[I] := not PdMark[I]; Exit end;
        Ord('L'), Ord('G'): begin Ask(prPdfGo, 'Go to page', '1 to ' + IntToStr(Pd.Pages), 'Go', IntToStr(PdCur + 1)); Exit end;
        Ord('V'):
          begin
            for I := High(ClipFiles) downto 0 do if IsPdfPart(ClipFiles[I]) then Break;
            if (ClipFiles = nil) or (I < 0) then Say('Copy PDF, JPEG or PNG files in a panel first', True)
            else PdAddFiles(ClipFiles, '');
            Exit;
          end;
      end;
    kmCtrl + kmShift:
      if K = Ord('A') then begin for I := 0 to High(PdMark) do PdMark[I] := False; Exit end;
    kmAlt:
      begin
        if K = Ord('=') then begin K := kkPlus; M := 0 end
        else if K = Ord('-') then begin K := kkMinus; M := 0 end;
      end;
  end;
  if Pd.Pages = 0 then
    if not ((K in [kkEsc, Ord('V')]) or (K = kkF10) or (K = kkF5) and (M = kmShift)) then Exit;
  case K of
    kkEsc, kkF10:
      if MsgBad then begin Msg := ''; MsgBad := False end
      else if (Pd.Pages = 0) or (K = kkF10) then PdLeaveNow
      else begin PdOver := False; PdLayout; PdGo(PdCur + 1, 0, False) end;
    kkF3: PdLeaveNow;
    kkEnter: begin PdOver := False; PdLayout; PdGo(PdCur + 1, 0, False) end;
    kkLeft: Go(PdCur - 1);
    kkRight: Go(PdCur + 1);
    kkUp: if PdCur >= PdCols then Go(PdCur - PdCols);
    kkDown: if (PdCur + PdCols < Pd.Pages) or (PdCur div PdCols < (Pd.Pages - 1) div PdCols) then Go(PdCur + PdCols);
    kkPgUp: Go(PdCur - PdRows * PdCols);
    kkPgDn: Go(PdCur + PdRows * PdCols);
    kkHome: Go(0);
    kkEnd: Go(MaxInt);
    kkSpace, kkIns:
      begin
        PdMark[PdCur] := not PdMark[PdCur];
        if PdCur < Pd.Pages - 1 then Inc(PdCur);
      end;
    kkStar: for I := 0 to High(PdMark) do PdMark[I] := not PdMark[I];
    kkPlus: Ask(prPdfMark, 'Mark pages', 'For example 1-3, 7, 12-', 'Mark', '');
    kkMinus: Ask(prPdfUnmark, 'Unmark pages', 'For example 1-3, 7, 12-', 'Unmark', '');
    kkF5:
      if M = kmShift then
      begin
        if not PdMayEdit then Exit;
        F := '';
        with P[1 - Act] do
          if (Now_ <> nil) and not Now_^.IsDir and IsPdfPart(Now_^.Name) then F := JoinPath(Path, Now_^.Name);
        Ask(prPdfAdd, 'Add pages after page ' + IntToStr(PdCur + 1), 'A PDF document, or a JPEG or PNG picture', 'Add', F);
      end
      else begin
        L := PdChosen;
        if Pd.Office then begin PdAsPdf(False); Exit end;
        if not PdMayEdit then Exit;
        F := PageList(L);
        if Length(F) > 24 then F := IntToStr(Length(L));
        if Length(L) = 1 then F := ' page ' + F else F := ' pages ' + F;
        if Pd.Path = '' then F := 'Pages' + F
        else F := Copy(NameOf(Pd.Path), 1, Length(NameOf(Pd.Path)) - 4 * Ord(IsPdf(Pd.Path))) + F;
        Ask(prPdfOut, 'Copy ' + PdPagesText(L) + ' to a new file', 'File', 'Copy', FreeName_(JoinPath(P[1 - Act].Path, F + '.pdf')), True);
      end;
    kkF6:
      begin
        L := PdChosen;
        if not PdMayEdit then Exit;
        if Length(L) = Pd.Pages then begin Say('There is no other page to move them past', True); Exit end;
        Ask(prPdfMove, 'Move ' + PdPagesText(L), 'New number of the first one, 1 to ' + IntToStr(Pd.Pages - Length(L) + 1), 'Move', '');
      end;
    kkF8, kkDel:
      begin
        L := PdChosen;
        PdArrange(L, 0, 'Deleted ' + PdPagesText(L) + '. ' + KeyName('Ctrl+Z') + ' brings back what was deleted.');
      end;
  else Result := False;
  end;
end;

procedure TApp.PdPrompt(const X: AnsiString; out Why: AnsiString);
var
  N, I: Integer;
  F: AnsiString;
  L: TPages;
begin
  Why := '';
  if Screen = scSheet then begin GdPrompt(X, Why); Exit end;
  case PrKind of
    prPdfGo:
      begin
        N := StrToIntDef(Trim(X), 0);
        if (N < 1) or (N > Pd.Pages) then begin Why := 'There are pages 1 to ' + IntToStr(Pd.Pages) + '.'; Exit end;
        if PdOver then PdCur := N - 1 else PdGo(N, 0, True);
      end;
    prPdfFind: begin PdFind := X; PdLook(False) end;
    prPdfPw:
      if X = '' then Why := 'Type the password first.'
      else if Pd.Pass(X) then begin InputSet(Inp, ''); PdOpened end
      else if Pd.Err = 'wrong password' then begin Why := 'This password is wrong.'; Inp.Anchor := 0 end
      else begin F := Pd.Err; PdReset; Screen := scPanels; Say('Not opened: ' + F, True) end;
    prPdfAddPw: if X = '' then Why := 'Type the password first.' else begin L := nil; PdAddFiles(PdAdd, X); if Ov <> ovPrompt then InputSet(Inp, '') end;
    prPdfAdd:
      begin
        F := FullPath(X, P[Act].Path);
        if Trim(X) = '' then Why := 'Type the name of a file first.'
        else if DirExists_(F) then Why := 'This is a folder. Type the name of a file.'
        else if not Exists(F) then Why := 'There is no such file.'
        else PdAddFiles(Lst([F]), '');
      end;
    prPdfMove:
      begin
        L := PdChosen;
        N := StrToIntDef(Trim(X), 0);
        if (N < 1) or (N > Pd.Pages - Length(L) + 1) then begin Why := 'Type a number from 1 to ' + IntToStr(Pd.Pages - Length(L) + 1) + '.'; Exit end;
        PdArrange(L, N, 'Moved ' + PdPagesText(L));
      end;
    prPdfMark, prPdfUnmark:
      begin
        Why := ReadPages(X, Pd.Pages, L);
        if Why <> '' then Exit;
        for I := 0 to High(L) do PdMark[L[I] - 1] := PrKind = prPdfMark;
        PdCur := L[0] - 1;
      end;
    prPdfOut, prPdfSave:
      begin
        if Trim(X) = '' then begin Why := 'Type a name first.'; Exit end;
        F := FullPath(X, P[Act].Path);
        if DirExists_(F) then begin Why := 'This is a folder. Type the name of a file.'; Exit end;
        if not IsPdf(F) then F := F + '.pdf';
        if not DirExists_(ParentOf(F)) then begin Why := 'There is no such folder.'; Exit end;
        if (PrKind = prPdfOut) and SameName(F, Pd.Path) then begin Why := 'This is the document itself. Choose another name.'; Exit end;
        PdFile := F; PdFileOut := PrKind = prPdfOut;
        if Exists(F) and not ((PrKind = prPdfSave) and SameName(F, Pd.Path)) then
        begin
          Confirm(cfPdfOver, NameOf(F) + ' already exists', ['It would be replaced.'], ['Replace', 'Cancel'], True);
          Exit;
        end;
        PdPutFile;
      end;
  end;
end;

procedure TApp.PdPutFile;
var
  L: TPages;
  I: Integer;
begin
  if PdFileOut then
  begin
    L := PdChosen;
    if Pd.Office and PdAll then
    begin
      SetLength(L, Pd.Pages);
      for I := 0 to High(L) do L[I] := I + 1;
      if Pd.Extract(L, PdFile) then Say('Saved ' + NameOf(PdFile)) else Say('Not saved: ' + Pd.Err, True);
      Exit;
    end;
    if Pd.Extract(L, PdFile) then Say('Copied ' + PdPagesText(L) + ' to ' + NameOf(PdFile))
    else Say('Not written: ' + Pd.Err, True);
  end
  else if not PdWrite(PdFile) then Say('Not saved: ' + Pd.Err, True);
end;

procedure TApp.PdConfirm(K: TConfirm; B: Integer);
begin
  case K of
    cfPdfClose:
      if B = 0 then begin PdLeave := True; PdSave(0) end else if B = 1 then ClosePdf;
    cfPdfSigned: if B = 0 then PdSaveAs(True) else if B = 1 then PdSave(1) else PdLeave := False;
    cfPdfStale: if B = 0 then PdSave(1) else PdLeave := False;
    cfPdfOver: if B = 0 then PdPutFile else PdLeave := False;
  end;
end;

{ The page and the place on it, in points, that a point of the window belongs to }
function TApp.PdPoint(X, Y: Integer; out Page: Integer; out PX, PY: Single): Boolean;
var
  Q: TRect;
begin
  Result := False;
  if (PdPos = nil) or (PdZ = 0) then Exit;
  Page := PdAt(Y - PdView.Y - D(10));
  Q := PdRect(Page);
  PX := (X - Q.X) * 1000 / PdZ; PY := (Y - Q.Y) * 1000 / PdZ;
  Inc(Page);
  Result := (X >= Q.X) and (X < Q.X + Q.W) and (Y >= Q.Y) and (Y < Q.Y + Q.H);
end;

{ Choosing text with the mouse. Clicks: 1 characters, 2 words, 3 lines }
procedure TApp.PdPress(X, Y, Clicks: Integer);
var
  Page: Integer;
  PX, PY: Single;
begin
  PdPick := False; PdSel := nil; PdSelText := ''; PdSelAsk := False;
  PdDrag := PdPoint(X, Y, Page, PX, PY);
  if not PdDrag then Exit;
  PdSelPage0 := Page; PdSelX0 := PX; PdSelY0 := PY; PdSelX1 := PX; PdSelY1 := PY;
  PdSelMode := 0;
  if Clicks < 2 then Exit;
  PdSelMode := 1;
  PdPick := True; PdSelAsk := True;
end;

procedure TApp.PdDragTo(X, Y: Integer);
var
  Q: TRect;
begin
  if not PdDrag or (PdSelPage0 > Pd.Pages) then Exit;
  if Y < PdView.Y + D(6) then PdScroll(-D(24), 0) else if Y > PdView.Y + PdView.H - D(6) then PdScroll(D(24), 0);
  Q := PdRect(PdSelPage0 - 1);
  PdSelX1 := (X - Q.X) * 1000 / PdZ; PdSelY1 := (Y - Q.Y) * 1000 / PdZ;
  { a click that shook a little is still a click }
  if not PdPick and (Abs(PdSelX1 - PdSelX0) < 3) and (Abs(PdSelY1 - PdSelY0) < 3) then Exit;
  PdPick := True; PdSelAsk := True;
end;

{ ---- the preview panel ---- }

procedure TApp.PvPdfTick;
var
  W_: TPdfWhat;
  Good: Boolean;
  R: RawByteString;
  At_, I, Z: Integer;
  L: AnsiString;
  F: TPicture;
  G1: TColor;
begin
  { moving quickly through files should not start an engine for each of them }
  if PvPdfAt <> 0 then
  begin
    if NowMs - PvPdfAt < 160 then Exit;
    PvPdfAt := 0;
    PvPdf := TPdfDoc.Create;
    if IsPicture(PvPath) then PvPdf.Post(pwPicture, ['picture', Plain_(PvPath)]) else PvPdf.Open(PvPath);
    Exit;
  end;
  if PvBook <> nil then Exit;
  if not PvPdf.Poll(W_, Good, R) then Exit;
  Dirty := True;
  if Good and (W_ = pwPicture) then
  begin
    { no larger than it is }
    F := TPicture.Create;
    F.Facts(R);
    F.SetView(C.W div 2, C.H * 4 div 5);
    F.Ready := True;
    F.Whole(I, Z);
    PvSay := F.About;
    F.Free;
    PxSquares(T.PanelOff, G1);
    PvPdf.Post(pwRender, ['view', '0', IntToStr(I), IntToStr(Z), '0', '0', IntToStr(I), IntToStr(Z), IntToHex(T.PanelOff and $FFFFFF, 6),
                          IntToHex(G1 and $FFFFFF, 6), IntToStr(D(10)), '0']);
    Exit;
  end;
  if Good and (W_ = pwOpen) and (PvPdf.Sheets > 0) then
  begin
    { the engine stays for as long as its cells are shown }
    PvBook := TBook.Create(PvPdf);
    if PvBook.Load then Exit;
    FreeAndNil(PvBook);
  end;
  if Good and (W_ = pwOpen) and not PvPdf.NeedPass and (PvPdf.Pages > 0) then
  begin
    PvPages := PvPdf.Pages;
    { as big as it can get in the panel }
    Z := Trunc(1000 * C.W / 2 / PvPdf.Sizes[0].W);
    I := Trunc(1000 * C.H * 0.8 / PvPdf.Sizes[0].H);
    if I < Z then Z := I;
    if Z < 1 then Z := 1;
    PvPdf.Post(pwRender, ['render', '1', IntToStr(Z), '0', '0', '0', '0', '0']);
    Exit;
  end;
  if Good and (W_ = pwRender) then
  begin
    At_ := 1;
    L := NextLine(R, At_);
    I := Pos(' ', L);
    PvPic.W := StrToIntDef(Copy(L, 1, I - 1), 0); PvPic.H := StrToIntDef(Copy(L, I + 1, 9), 0);
    if Int64(PvPic.W) * PvPic.H * 4 = Length(R) - At_ + 1 then
    begin
      SetLength(PvPic.Pix, PvPic.W * PvPic.H);
      Move(R[At_], PvPic.Pix[0], Length(PvPic.Pix) * 4);
    end;
  end;
  { one page is all it was for }
  FreeAndNil(PvPdf);
end;

procedure TApp.DrawPvPdf(const R: TRect);
var
  Q: TRect;
  F: Double;
  Low: Integer;
  L: AnsiString;
begin
  if PvPic.Pix = nil then
  begin
    if IsPicture(PvPath) then L := 'Reading the picture' else L := 'Reading the document';
    Txt(faSans, fs, R.X + D(14), R.Y + D(26), L, T.Dim);
    Exit;
  end;
  { what the metadata say stands below the page }
  Low := 0;
  if (PvMeta <> nil) and (PvMetaOf = PvPath) and (R.H > D(420)) then Low := R.H div 3;
  F := (R.W - D(28)) / PvPic.W;
  if F > (R.H - Low - D(24)) / PvPic.H then F := (R.H - Low - D(24)) / PvPic.H;
  if F > 1 then F := 1;
  Q.W := Round(PvPic.W * F); Q.H := Round(PvPic.H * F);
  Q.X := R.X + (R.W - Q.W) div 2; Q.Y := R.Y + D(12);
  C.Clip(R);
  C.Smooth(PvPic.Pix, PvPic.W, PvPic.H, Q.X, Q.Y, Q.W, Q.H);
  C.Frame(Q.X - 1, Q.Y - 1, Q.W + 2, Q.H + 2, 0, 1, T.Line);
  C.NoClip;
  if Low > 0 then
  begin
    C.Fill(R.X + D(10), R.Y + R.H - Low, R.W - D(20), D(1), T.Line);
    DrawPeek(RectOf(R.X, R.Y + R.H - Low + D(2), R.W, Low - D(2)));
  end;
end;
