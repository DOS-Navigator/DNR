{ The workspace: several things are open at the same time, alone or two side by side.
  Included by dngapp.pas.

  A screen such as the editor or the PDF reader works with the fields of TPage, and TApp
  is a TPage: the one that has the keyboard. The others are parked in Pages. Going to
  another page exchanges the fields, so a screen does not need to know that there are
  others. Pages[PgNow] is empty meanwhile, because TApp has what belongs there.

  Pages[0] is always the panels. A screen that is opened there gets a page of its own,
  and a page that shows the panels again has been closed: see Settle. }

constructor TPage.Create;
begin
  inherited Create;
  HexPer := 16;
  WbAt := -1; WbSel := -1; WbMatch := -1;
  PdLkAt := -1; GdMoved := True;
  LCX := -1; LCY := -1;
end;

destructor TPage.Destroy;
begin
  TermEnd;
  FreeAndNil(WbProc);
  FreeAndNil(Bk); FreeAndNil(Pd); FreeAndNil(Pict);
  FreeAndNil(Cmr); FreeAndNil(Gt);
  FreeAndNil(CdDoc); FreeAndNil(Doc);
  inherited Destroy;
end;

{ What the page is called in the list and in the strip above }
function TPage.Name_: AnsiString;
var
  K: Integer;
begin
  Result := '';
  case Screen of
    scPanels: Result := 'Files';
    scView, scEdit: if Doc <> nil then Result := NameOf(Doc.Path);
    scOutput: Result := 'Output';
    scWeb: begin Result := Trim(Wb.Title); if Result = '' then Result := WbUrl end;
    scMail: Result := 'Mail';
    scWrite: Result := 'Message';
    scPdf, scSheet: if (Pd <> nil) and (Pd.Path <> '') then Result := NameOf(Pd.Path) else Result := 'New document';
    scPics: if Pict <> nil then Result := Pict.Name;
    scMusic: Result := 'Music';
    scDay: Result := 'Your day';
    scSeek: Result := 'Search';
    scDiff: if Cmr <> nil then begin Result := NameOf(Cmr.Name[1]); if not SameName(Result, NameOf(Cmr.Name[0])) then Result := NameOf(Cmr.Name[0]) + ' and ' + Result end;
    scGit: if Gt <> nil then begin if Gt.Root <> '' then Result := NameOf(Gt.Root) else Result := NameOf(Gt.Folder); Result := Result + ' (git)' end;
    scTerm:
      begin
        if Tm <> nil then Result := Trim(Tm.Title);
        { Windows names it after the file of the shell, and adds what runs in it }
        K := Pos(' - ', Result);
        if K = 0 then K := Length(Result) + 1;
        if (Pos('\', Copy(Result, 1, K - 1)) > 0) and SameText(NameOf(Copy(Result, 1, K - 1)), ShellName(TmArgs) + '.exe') then
          System.Delete(Result, 1, K + 2);
        if Result = '' then Result := ShellName(TmArgs);
      end;
  end;
end;

{ The file or address it shows; '' when there is none }
function TPage.Where_: AnsiString;
begin
  Result := '';
  case Screen of
    scView, scEdit: if Doc <> nil then Result := Doc.Path;
    scWeb: Result := WbUrl;
    scPdf, scSheet: if Pd <> nil then Result := Pd.Path;
    scPics: if Pict <> nil then Result := Pict.Doc.Path;
    scGit: if Gt <> nil then if Gt.Root <> '' then Result := Gt.Root else Result := Gt.Folder;
    scTerm: begin if Tm <> nil then Result := Tm.Folder; if Result = '' then Result := TmDir end;
  end;
end;

function TPage.Icon_: TIcon;
begin
  case Screen of
    scView, scEdit: if Doc <> nil then Result := KindIcon(Doc.Kind) else Result := icDoc;
    scOutput, scTerm: Result := icTerminal;
    scWeb: Result := icCompass;
    scMail: Result := icMail;
    scWrite: Result := icPencil;
    scPics: Result := KindIcon(kImage);
    scMusic: Result := KindIcon(kAudio);
    scPanels: Result := icFolder;
    scDay: Result := icCalendar;
    scSeek: Result := icSearch;
    scDiff: Result := icCompare;
    scGit: Result := icBranch;
  else Result := icDoc;
  end;
end;

{ Something would be lost if it were closed }
function TPage.Unsaved: Boolean;
begin
  case Screen of
    scEdit: Result := (Doc <> nil) and Doc.Modified;
    scPdf: Result := (Pd <> nil) and Pd.Modified;
    scDiff: Result := (Cmr <> nil) and Cmr.Modified;
    scPics: Result := (Pict <> nil) and Pict.Dirty;
    scTerm: Result := (Pt <> nil) and Pt.Working;
    scWrite: Result := (DrTouched or (Doc <> nil) and Doc.Modified) and not DrBusy;
  else Result := False;
  end;
end;

{ It waits for something, also while nobody looks at it }
function TPage.Loading: Boolean;
begin
  Result := (WbProc <> nil) or ((Gt <> nil) and Gt.Working) or
            ((Pd <> nil) and (not Pd.Idle or PdReady and ((PdMiss <> pwNone) or (PdLeftOver > 0) or PdSelAsk))) or
            ((Pict <> nil) and Pict.Busy);
end;

function TPage.CodeWaits: Boolean;
begin
  Result := (CdDoc <> nil) and (Doc <> nil) and (Screen in [scView, scEdit]) and not Hex and
            (CdAsked and not CdDoc.Off or CdPicking or CdDoc.Busy(Doc.Count, Doc.Rev, VTop, VRows + 1));
end;

{ ---- going from one to another ---- }

procedure TApp.SwapWith(X: TPage);
var
  A, B: PByte;
  T_: array[0..511] of Byte;
  N, L: SizeInt;
begin
  { strings and arrays are only moved, so nobody has to count them again }
  A := @PgTop; B := @X.PgTop;
  N := PByte(@PgEnd) - A;
  while N > 0 do
  begin
    L := N;
    if L > SizeOf(T_) then L := SizeOf(T_);
    Move(A^, T_, L); Move(B^, A^, L); Move(T_, B^, L);
    Inc(A, L); Inc(B, L); Dec(N, L);
  end;
end;

{ Page I works with the fields of TApp from now on }
procedure TApp.TakePage(I: Integer);
begin
  if I <> PgNow then
  begin
    SwapWith(Pages[PgNow]);
    PgNow := I;
    SwapWith(Pages[PgNow]);
  end;
  C.View(PaneR);
end;

function TApp.PageAt(I: Integer): TPage;
begin
  if I = PgNow then Result := Self else Result := Pages[I];
end;

function TApp.IndexOf(X: TPage): Integer;
begin
  for Result := 0 to High(Pages) do if Pages[Result] = X then Exit;
  Result := -1;
end;

{ The user goes to page I }
procedure TApp.GoPage(I: Integer);
begin
  if (I < 0) or (I > High(Pages)) then Exit;
  if Beside and PairAuto then begin PaneNow := Ord(I > 0); Panes[PaneNow] := Pages[I] end
  else if Beside then
    if Panes[1 - PaneNow] = Pages[I] then PaneNow := 1 - PaneNow else Panes[PaneNow] := Pages[I];
  TakePage(I);
  Inc(UseClock);
  LastUse := UseClock;
  if I = 0 then Refresh;
  if Ov = ovNone then PageBack;
  { a note may have been written meanwhile }
  if (Screen = scDay) and (Agd <> nil) then Agd.Reload;
  AltTap := False;
  Dirty := True;
end;

{ One comes back to this page: what it shows may have changed meanwhile }
procedure TApp.PageBack;
begin
  if (Screen = scGit) and (Gt <> nil) and Gt.Known then Gt.Arrive;
  if (Screen = scDiff) and (Cmr <> nil) and not Cmr.Modified and Cmr.Stale then begin Cmr.Reload; Say('Read again, it has changed') end;
end;

{ The folder whose repository is meant }
function TApp.GitPlace: AnsiString;
begin
  Result := P[Act].Path;
  case Screen of
    scView, scEdit: if Doc <> nil then Result := ParentOf(Doc.Path);
    scTerm: Result := Where_;
    scDiff: if (Cmr <> nil) and (Cmr.Doc[1].Time <> 0) then Result := ParentOf(Cmr.Doc[1].Path) else if (Cmr <> nil) and (Cmr.Root <> '') then Result := Cmr.Root;
  end;
end;

{ To the panels, only to open something there: closing it leads back to where one was }
procedure TApp.GoHome;
var
  U: QWord;
begin
  if PgNow = 0 then Exit;
  U := Pages[0].LastUse;
  GoPage(0);
  LastUse := U;
end;

{ True: there was such a page, and now it is in front }
function TApp.GoKind(What: TScreens): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Pages) do
    if PageAt(I).Screen in What then begin if I <> PgNow then GoPage(I); Exit(True) end;
  Result := False;
end;

function TApp.KindOpen(What: TScreens): Integer;
begin
  for Result := 0 to High(Pages) do if PageAt(Result).Screen in What then Exit;
  Result := -1;
end;

{ A file that is open already is shown again as it was left }
function TApp.GoFile(const F: AnsiString; Edit: Boolean): Boolean;
var
  I: Integer;
  X: TPage;
begin
  Result := False;
  if F = '' then Exit;
  for I := 1 to High(Pages) do
  begin
    X := PageAt(I);
    if (X.Screen in [scWeb, scTerm]) or not SameName(X.Where_, F) then Continue;
    { one that is only looked at is read again, it may have changed }
    if (X.Screen = scView) or (X.Screen = scPdf) and Edit and not X.PdOver then
    begin
      GoPage(I);
      if Screen = scView then ShowDoc(F, Edit) else if PdReady then PdKey(kkF4, 0);
    end
    else GoPage(I);
    Exit(True);
  end;
end;

{ Page PgNow shows nothing any more. The page after it is Next, or the last one that was used }
procedure TApp.DropPage(Next: TPage);
var
  Gone: TPage;
  I, J, Best: Integer;
begin
  Gone := Pages[PgNow];
  SwapWith(Gone);
  { the next text is wrapped like the last one }
  if PgNow > 0 then Pages[0].Wrap := Gone.Wrap;
  Delete(Pages, PgNow, 1);
  if PairAuto then Beside := False;
  if Beside and ((Panes[0] = Gone) or (Panes[1] = Gone)) and (Length(Pages) > 1) then
  begin
    { the other one keeps its place }
    if Panes[0] = Gone then I := 0 else I := 1;
    Best := -1;
    for J := 0 to High(Pages) do
      if (Pages[J] <> Panes[1 - I]) and ((Best < 0) or (Pages[J].LastUse > Pages[Best].LastUse)) then Best := J;
    Panes[I] := Pages[Best];
    if (Next = nil) and (I = PaneNow) then Next := Panes[I];
  end;
  if Length(Pages) < 2 then Beside := False;
  J := IndexOf(Next);
  if J < 0 then
  begin
    J := 0;
    for I := 1 to High(Pages) do if Pages[I].LastUse > Pages[J].LastUse then J := I;
  end;
  PgNow := J;
  SwapWith(Pages[PgNow]);
  C.View(PaneR);
  Gone.Free;
  if Ov = ovNone then PageBack;
  Dirty := True;
end;

{ After everything that was done: a screen that was opened on the page of the panels gets
  a page of its own, and one that shows the panels again goes away }
procedure TApp.Settle;
var
  Home, Mine: TPage;
begin
  if (PgNow = 0) and (Screen <> scPanels) then
  begin
    Mine := Pages[0];
    Home := TPage.Create;
    { the letters that found the file are used up }
    P[Act].Quick := '';
    Home.Wrap := Wrap; Home.PaneR := PaneR; Home.LastUse := LastUse;
    Pages[0] := Home;
    SetLength(Pages, Length(Pages) + 1);
    PgNow := High(Pages);
    Pages[PgNow] := Mine;
    if Beside then
    begin
      { what is opened from the panels appears beside them }
      Panes[PaneNow] := Home;
      PaneNow := 1 - PaneNow;
      Panes[PaneNow] := Mine;
    end;
    Inc(UseClock);
    LastUse := UseClock;
    Dirty := True;
  end
  else if (PgNow > 0) and (Screen = scPanels) then DropPage(nil);
  if QuitSoon and (Ov = ovNone) and not Quit then
    { still there and still not saved: the user wants to stay }
    if Unsaved then QuitSoon := False else AskQuit;
end;

{ Closes the page in front, after a question where one is needed }
procedure TApp.ClosePage;
begin
  case Screen of
    scPanels: AskQuit;
    scView: CloseDoc;
    scEdit: if Doc.Modified then Confirm(cfCloseEdit, 'Save changes to ' + NameOf(Doc.Path) + '?', [], ['Save', 'Discard', 'Cancel'], False)
            else CloseDoc;
    scOutput: Screen := scPanels;
    scWeb: CloseWeb;
    scMail: CloseMail;
    scWrite: WriteKey(kkEsc, 0);
    scPdf, scSheet: PdLeaveNow;
    scPics: PxLeave(0);
    scMusic: CloseMusic;
    scDay: CloseDay;
    scSeek: CloseSeek;
    scDiff: CloseCompare;
    scGit: CloseGit;
    scTerm:
      if Pt.Working then Confirm(cfTermEnd, 'End what runs in this terminal?', [StillRuns], ['End it', 'Keep it'], True)
      else CloseTerm;
  end;
end;

function TPage.StillRuns: AnsiString;
begin
  if Pt.Other <> '' then Result := Pt.Other + ' is still running.' else Result := Name_ + ' has not finished.';
end;

procedure TApp.AskQuit;
var
  I: Integer;
begin
  { what is not saved is asked about, one page after the other }
  for I := High(Pages) downto 0 do
    if PageAt(I).Unsaved then
    begin
      GoPage(I);
      QuitSoon := True;
      ClosePage;
      Exit;
    end;
  QuitSoon := False;
  if Job <> nil then
    Confirm(cfQuitJob, 'Stop and quit?', ['Files already finished stay where they are.'], ['Stop and quit', 'Keep going'], False)
  else if (Ml <> nil) and Ml.Writing then
  begin
    Confirm(cfQuitMail, 'Mail is still on its way', ['What has not reached the server yet would be lost.'], ['Quit now', 'Wait'], False);
    Btn := 1;
  end
  else Quit := True;
end;

{ ---- commands ---- }

procedure TApp.StepPage(Dir: Integer);
begin
  if Length(Pages) < 2 then begin Say('Nothing else is open'); Exit end;
  GoPage((PgNow + Dir + Length(Pages)) mod Length(Pages));
end;

{ Two pages side by side, or this one alone again }
procedure TApp.ToggleBeside;
var
  I, J: Integer;
begin
  Dirty := True;
  if Beside then begin Beside := False; if PairAuto and Wide_ then NoPair := True; PairAuto := False; Exit end;
  if Length(Pages) < 2 then begin Say('Open something first. Then ' + CmdKey(cmBeside) + ' shows it beside the panels.'); Exit end;
  J := -1;
  for I := 0 to High(Pages) do
    if (I <> PgNow) and ((J < 0) or (Pages[I].LastUse > Pages[J].LastUse)) then J := I;
  Beside := True; PairAuto := False; NoPair := False;
  { the panels are on the left, and what was opened later is on the right }
  PaneNow := Ord(PgNow > J);
  Panes[PaneNow] := Pages[PgNow];
  Panes[1 - PaneNow] := Pages[J];
end;

{ In a very wide window the files stay beside what was opened from them }
procedure TApp.Pairing;
const
  Reads = [scView, scEdit, scPdf, scSheet, scPics, scWeb, scOutput];
begin
  if Beside and PairAuto and (not Wide_ or (PgNow > 0) and not (Screen in Reads)) then Beside := False;
  if Beside then Exit;
  PairAuto := False;
  if NoPair or not Wide_ or (PgNow = 0) or not (Screen in Reads) then Exit;
  Beside := True; PairAuto := True;
  PaneNow := 1;
  Panes[0] := Pages[0];
  Panes[1] := Pages[PgNow];
end;

procedure TApp.OpenPages;
begin
  Ov := ovPages;
  List := PgNow; ListTop := 0;
  Dirty := True;
end;

procedure TApp.DrawPagesList;
var
  I, N, X, Y, Rows_: Integer;
  R, Q: TRect;
  Fg, Sub: TColor;
  A: TPage;
  St: AnsiString;
begin
  Rows_ := (C.H - D(180)) div D(34);
  if Rows_ < 1 then Rows_ := 1;
  if Length(Pages) < Rows_ then Rows_ := Length(Pages);
  ListRows := Rows_;
  if List < ListTop then ListTop := List;
  if List >= ListTop + Rows_ then ListTop := List - Rows_ + 1;
  R := Sheet(D(620), D(100) + Rows_ * D(34), 0.3);
  Txt(faSemi, 16, R.X + D(24), R.Y + D(36), 'Open now', T.Text);
  Y := R.Y + D(52);
  for N := 0 to Rows_ - 1 do
  begin
    I := ListTop + N;
    if I > High(Pages) then Break;
    A := PageAt(I);
    Q := RectOf(R.X + D(12), Y, R.W - D(24), D(34));
    Fg := T.Text; Sub := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(7), T.Accent); Fg := T.OnAccent; Sub := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(7), WithAlpha(T.Text, 16));
    C.Icon(A.Icon_, Q.X + D(10), Q.Y + D(8), D(18), Sub);
    X := Q.X + D(40);
    St := A.Name_;
    if I = 0 then St := St + ' in ' + NameOf(P[Act].Path);
    X := X + Round(Txt(faSans, fs, X, Q.Y + D(22), FitText(faSans, fs * S, St, D(300), fitMiddle), Fg)) + D(12);
    if A.Unsaved then begin C.Round(X - D(4), Q.Y + D(14), D(7), D(7), D(3.5), Sub); X := X + D(12) end;
    if I = 0 then St := P[Act].Path else St := A.Where_;
    if Q.X + Q.W - D(12) - X > D(60) then
      TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Q.Y + D(22),
           FitText(faSans, (fsS + 0.5) * S, St, Q.X + Q.W - D(12) - X, fitMiddle), Sub);
    Hit(Q, hkList, I, 0);
    Inc(Y, D(34));
  end;
  Y := R.Y + R.H - D(18);
  X := R.X + D(24);
  X := X + Cap(X, Y, 'Enter', T.Dim, False) + D(8);
  X := X + Round(Txt(faSans, fsS + 0.5, X, Y, 'Go there', T.Dim)) + D(20);
  X := X + Cap(X, Y, 'F8', T.Dim, False) + D(8);
  X := X + Round(Txt(faSans, fsS + 0.5, X, Y, 'Close it', T.Dim)) + D(20);
  X := X + Cap(X, Y, CmdKey(cmBeside), T.Dim, False) + D(8);
  Txt(faSans, fsS + 0.5, X, Y, 'Side by side', T.Dim);
end;

function TApp.PagesListKey(K: Word; M: Byte): Boolean;
var
  Was: TPage;
begin
  Result := True;
  if ListKey(K, Length(Pages)) then Exit;
  case K of
    kkEsc, kkF10: Ov := ovNone;
    kkEnter: begin Ov := ovNone; GoPage(List) end;
    kkTab: if M and kmShift <> 0 then List := (List + High(Pages)) mod Length(Pages) else List := (List + 1) mod Length(Pages);
    kkF8, kkDel:
      if List > 0 then
      begin
        Was := Pages[PgNow];
        if List = PgNow then Was := nil;
        Ov := ovNone;
        if PageAt(List).Unsaved then begin GoPage(List); ClosePage end
        else begin
          TakePage(List);
          ClosePage;
          { a letter that was closed leaves the mail behind }
          if Screen = scPanels then DropPage(Was) else if Was <> nil then TakePage(IndexOf(Was));
          if (Length(Pages) > 1) and (Ov = ovNone) then begin Ov := ovPages; if List > High(Pages) then List := High(Pages) end;
        end;
      end;
  else
    if FindCmd(K, M) = cmPages then Ov := ovNone
    else if FindCmd(K, M) = cmBeside then
    begin
      { the chosen one beside the present one }
      Ov := ovNone;
      if List = PgNow then ToggleBeside
      else begin
        Beside := True;
        PaneNow := Ord(PgNow > List);
        Panes[PaneNow] := Pages[PgNow]; Panes[1 - PaneNow] := Pages[List];
      end;
    end
    else Result := False;
  end;
end;

{ ---- drawing ---- }

{ The strip above, once there is more than the panels }
procedure TApp.DrawStrip(const R: TRect);
var
  I, W_, X, First, Fits: Integer;
  Q: TRect;
  A: TPage;
  Fg: TColor;
  Seen: Boolean;
begin
  C.Fill(R.X, R.Y, R.W, R.H, Mix(T.Bg, T.Panel, 90));
  Fits := (R.W - D(12)) div D(110);
  if Fits < 1 then Fits := 1;
  First := 0;
  if PgNow >= Fits then First := PgNow - Fits + 1;
  if Length(Pages) < Fits then Fits := Length(Pages);
  W_ := (R.W - D(12)) div Fits;
  if W_ > D(210) then W_ := D(210);
  SetLength(Tabs, Fits);
  X := R.X + D(8);
  for I := First to First + Fits - 1 do
  begin
    A := PageAt(I);
    Q := RectOf(X, R.Y + D(4), W_ - D(4), R.H - D(4));
    Tabs[I - First].R := Q; Tabs[I - First].Page := I;
    Seen := (I = PgNow) or Beside and (Pages[I] = Panes[1 - PaneNow]);
    Fg := T.Dim;
    if Seen then
    begin
      Fg := T.Text;
      C.Clip(RectOf(Q.X, Q.Y, Q.W, Q.H));
      C.Round(Q.X, Q.Y, Q.W, Q.H + D(10), R_(8), T.Bg);
      C.NoClip;
    end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H - D(2), R_(8), WithAlpha(T.Text, 14));
    if I = PgNow then C.Fill(Q.X + D(8), Q.Y, Q.W - D(16), D(2), T.Accent);
    C.Icon(A.Icon_, Q.X + D(9), Q.Y + D(6), D(16), Fg);
    Txt(faSans, fsS + 0.5, Q.X + D(31), Q.Y + D(19),
        FitText(faSans, (fsS + 0.5) * S, A.Name_, Q.W - D(31) - D(26), fitMiddle), Fg);
    if A.Unsaved then C.Round(Q.X + Q.W - D(18), Q.Y + D(11), D(7), D(7), D(3.5), T.Mark)
    else if (I > 0) and (Seen or Hot(Q)) then C.Icon(icClose, Q.X + Q.W - D(21), Q.Y + D(7), D(13), T.Dim);
    Inc(X, W_);
  end;
end;

{ One page in its part of the window }
procedure TApp.DrawPage(const R: TRect; Front: Boolean);
var
  Told: AnsiString;
begin
  { a message belongs to where the keyboard is }
  Told := Msg;
  if not Front then Msg := '';
  PaneR := R;
  InFront := Front;
  C.View(R);
  MX := AbsX - R.X; MY := AbsY - R.Y;
  NHits := 0;
  C.Fill(0, 0, C.W, C.H, T.Bg);
  case Screen of
    scPanels: DrawPanels;
    scView: DrawView;
    scEdit: DrawEdit;
    scOutput: DrawOutput;
    scWeb: DrawWeb;
    scMail: DrawMailScreen;
    scWrite: DrawWrite;
    scPdf: DrawPdf;
    scSheet: DrawSheet;
    scPics: DrawPicture;
    scMusic: DrawMusic;
    scDay: DrawDay;
    scSeek: DrawSeek;
    scDiff: DrawCompare;
    scGit: DrawGit;
    scTerm: DrawTerm;
  end;
  InFront := True;
  Msg := Told;
end;

{ These belong to the page they are opened on; the others to the whole window }
function TApp.OvOnPage: Boolean;
begin
  Result := Ov in [ovNone, ovMenu, ovPlaces, ovBoxes, ovHeads];
end;

procedure TApp.Draw;
var
  All, R0, R1: TRect;
  Front, Back, Mine, I: Integer;
  Upright: Boolean;
begin
  S := Win.Scale * Zoom;
  Pairing;
  if (C.FW <> Win.W) or (C.FH <> Win.H) then C.Resize(Win.W, Win.H);
  C.Full;
  All := RectOf(0, 0, C.W, C.H);
  Tabs := nil;
  if Length(Pages) > 1 then
  begin
    R0 := RectOf(0, 0, C.W, D(34));
    MX := AbsX; MY := AbsY;
    DrawStrip(R0);
    Inc(All.Y, R0.H); Dec(All.H, R0.H);
  end;
  if Beside then
  begin
    { beside each other, or one above the other in a narrow window }
    Upright := All.W < All.H;
    R0 := All; R1 := All;
    if Upright then
    begin
      R0.H := (All.H - D(1)) div 2;
      R1.Y := R0.Y + R0.H + D(1); R1.H := All.Y + All.H - R1.Y;
    end
    else begin
      R0.W := (All.W - D(1)) div 2;
      if PairAuto then R0.W := EnsureRange(All.W div 3, D(560), D(820));
      R1.X := R0.X + R0.W + D(1); R1.W := All.X + All.W - R1.X;
    end;
    Mine := PgNow;
    Back := IndexOf(Panes[1 - PaneNow]);
    Front := PaneNow;
    TakePage(Back);
    if Front = 0 then DrawPage(R1, False) else DrawPage(R0, False);
    { it is there, but it does not have the keyboard }
    C.Fill(0, 0, C.W, C.H, WithAlpha(T.Bg, 70));
    TakePage(Mine);
    if Front = 0 then DrawPage(R0, True) else DrawPage(R1, True);
    C.Full;
    if Upright then C.Fill(All.X, R0.Y + R0.H, All.W, D(1), T.Line)
    else C.Fill(R0.X + R0.W, All.Y, D(1), All.H, T.Line);
  end
  else begin
    for I := 0 to High(Pages) do if I <> PgNow then Pages[I].PaneR := All;
    DrawPage(All, True);
  end;
  C.Full;
  DrawRing;
  if Ov <> ovNone then
  begin
    if not OvOnPage then begin C.Full; MX := AbsX; MY := AbsY end else C.View(PaneR);
    DrawOverlay;
  end;
  C.View(PaneR);
end;

{ ---- input ---- }

procedure TApp.StripPress(const E: TEvent);
var
  I, J: Integer;
begin
  for I := 0 to High(Tabs) do
    if InRect(Tabs[I].R, E.X, E.Y) then
    begin
      J := Tabs[I].Page;
      if (J > 0) and ((E.Button = 3) or (E.Button = 1) and (E.X >= Tabs[I].R.X + Tabs[I].R.W - D(24))) then
      begin GoPage(J); ClosePage end
      else GoPage(J);
      Exit;
    end;
end;

procedure TApp.Event(const E: TEvent);
var
  Q: TEvent;
  Other, Mine: Integer;
begin
  Q := E;
  C.View(PaneR);
  if E.Kind in [evDown, evMove, evWheel] then
  begin
    if (E.Kind = evMove) and (E.X = AbsX) and (E.Y = AbsY) then Exit;
    AbsX := E.X; AbsY := E.Y;
    Other := -1;
    if Beside then Other := IndexOf(Panes[1 - PaneNow]);
    if (Ov = ovNone) and (E.Kind = evDown) and RingPress(E.X, E.Y) then begin Settle; Exit end;
    if (Ov = ovNone) and (E.Kind = evDown) and (Tabs <> nil) and (E.Y < PaneTop) then
    begin
      MouseUsed := True;
      StripPress(E);
      Settle;
      Exit;
    end;
    if (Ov = ovNone) and (Other >= 0) and InRect(Pages[Other].PaneR, E.X, E.Y) then
      case E.Kind of
        evDown: GoPage(Other);
        evWheel:
          begin
            { it moves without getting the keyboard }
            Mine := PgNow;
            TakePage(Other);
            Dec(Q.X, PaneR.X); Dec(Q.Y, PaneR.Y);
            Handle(Q);
            TakePage(Mine);
            Exit;
          end;
      end;
    if OvOnPage then begin Dec(Q.X, PaneR.X); Dec(Q.Y, PaneR.Y) end;
  end;
  Handle(Q);
  Settle;
end;

function TApp.PaneTop: Integer;
begin
  if Beside then Result := Min(PaneR.Y, Pages[IndexOf(Panes[1 - PaneNow])].PaneR.Y) else Result := PaneR.Y;
end;

{ ---- time ---- }

function TApp.Busy: Boolean;
var
  I: Integer;
begin
  Result := ((Job <> nil) and (Job.State <> jsAsk)) or FindOn or (Sh <> nil) or
            (Lanes[tlTmsu].Q <> nil) or (Lanes[tlExif].Q <> nil) or (PvAsk <> 0) or
            CodeBusy or LspWaits or ((Own <> nil) and not OwAsked) or (PvPdfAt <> 0) or ((PvPdf <> nil) and (PvBook = nil)) or ((Mu <> nil) and not Mu.Settled) or (MsNew <> nil) or
            ((Agd <> nil) and Agd.Working) or ((Sk <> nil) and (KindOpen([scSeek]) >= 0) and Sk.Working) or
            ((Ml <> nil) and (Ml.Busy or (MlStart and (Ov = ovNone) and (KindOpen([scMail]) >= 0))));
  if not Result then for I := 0 to High(Pages) do if PageAt(I).Loading then Exit(True);
  if not Result and Beside then Result := Pages[IndexOf(Panes[1 - PaneNow])].CodeWaits;
end;

{ What the page in the fields of TApp waits for }
procedure TApp.PageTick;
begin
  if WbProc <> nil then WebTick;
  if Pd <> nil then PdTick;
  if Pict <> nil then PxTick;
  if (Gt <> nil) and (Screen = scGit) then GitTick;
  if (Pt <> nil) and (Screen = scTerm) then TermTick;
  CodeTick;
end;

procedure TApp.Tick;
var
  I: Integer;
  F: AnsiString;
  Here: TPage;

  { Runs what belongs to page J. False: it asks the user something, and is in front now }
  function Visit_(J, What: Integer): Boolean;
  begin
    TakePage(J);
    AwayTick := True;
    case What of
      0: PageTick;
      1: MailTick;
      2: MusicTick;
      3: DayTick;
      4: SeekTick;
    end;
    AwayTick := False;
    Result := (Ov = ovNone) or (Pages[PgNow] = Here);
    if not Result then begin GoPage(PgNow); Exit end;
    if (PgNow > 0) and (Screen = scPanels) and (Pages[PgNow] <> Here) then DropPage(Here)
    else TakePage(IndexOf(Here));
  end;

begin
  C.View(PaneR);
  if Job <> nil then JobTick;
  if SpotLent and (Job = nil) and (Ov = ovNone) then
  begin
    { a program that opened such a copy has saved it }
    F := SpotChanged;
    if F <> '' then SavedTo(F);
  end;
  if FindOn then FindTick;
  if Sh <> nil then ShellTick;
  PageTick;
  Settle;
  if (PvPdfAt <> 0) or (PvPdf <> nil) then PvPdfTick;
  Here := Pages[PgNow];
  if Mu <> nil then
  begin
    I := KindOpen([scMusic]);
    if (I < 0) or (I = PgNow) then MusicTick else if not Visit_(I, 2) then Exit;
  end;
  if Ml <> nil then
  begin
    I := KindOpen([scMail, scWrite]);
    { a question is not disturbed by another one }
    if (I < 0) or (I = PgNow) then MailTick
    else if (Ov = ovNone) and not Visit_(I, 1) then Exit;
  end;
  if Agd <> nil then
  begin
    I := KindOpen([scDay]);
    if (I < 0) or (I = PgNow) or (Ov <> ovNone) then DayTick else if not Visit_(I, 3) then Exit;
  end
  else if (DyLook > 0) and (NowMs > DyLook) then
  begin
    { reminders come also when nobody has opened the calendar }
    DyLook := 0;
    if DayHere and (ToolPath(tlDay) <> '') then Agd := TDay.Create;
  end;
  if Sk <> nil then
  begin
    I := KindOpen([scSeek]);
    if (I < 0) or (I = PgNow) or (Ov <> ovNone) then SeekTick else if not Visit_(I, 4) then Exit;
  end;
  LaneTick;
  LspTick;
  OwnTick;
  GuardTexts;
  if Ov = ovNone then
    for I := High(Pages) downto 1 do
      if (I <= High(Pages)) and (I <> PgNow) and
         (Pages[I].Loading or (Pages[I].Pt <> nil) or Beside and (Pages[I] = Panes[1 - PaneNow]) and (Pages[I].Screen in [scView, scEdit, scPics])) then
        if not Visit_(I, 0) then Exit;
  Settle;
end;

{ How long the loop may sleep, at most Wait }
function TApp.Sleepy(Wait: Integer): Integer;
var
  I, J: Integer;
  N: Int64;
  A: TPage;
begin
  Result := Wait;
  if ((Agd <> nil) or (DyLook > 0)) and ((Result < 0) or (Result > 5000)) then Result := 5000;
  if SpotLent and ((Result < 0) or (Result > 800)) then Result := 800;
  { servers tell on their own what is wrong }
  if ((Lsp <> nil) and (Lsp.Texts <> nil) or (Lsp = nil) and (Screen = scEdit) and (CdDoc <> nil) and LspHere) and ((Result < 0) or (Result > 250)) then Result := 250;
  for I := 0 to High(Pages) do
  begin
    A := PageAt(I);
    { what other programs do to a repository is seen soon }
    if (A.Gt <> nil) and ((I = PgNow) or Beside and (Pages[I] = Panes[1 - PaneNow])) and ((Result < 0) or (Result > 700)) then Result := 700;
    if A.Cmr <> nil then for J := 0 to 1 do begin N := A.Cmr.Doc[J].GuardIn; if (J <> A.Cmr.PutSide) and (N >= 0) and ((Result < 0) or (Result > N)) then Result := N end;
    if (A.Doc <> nil) and (A.Screen in [scEdit, scWrite]) then
    begin
      J := A.Doc.GuardIn;
      if (J >= 0) and ((Result < 0) or (Result > J)) then Result := J;
    end;
    if (A.Pt <> nil) and A.Pt.Running then
    begin
      { quick while something happens, and hardly any work while nothing does }
      N := NowMs - A.Pt.LastAt;
      if N < 500 then N := 4 else if N < 10000 then N := 25 else N := 100;
      if (Result < 0) or (Result > N) then Result := N;
    end;
    if not ((I = PgNow) or Beside and (Pages[I] = Panes[1 - PaneNow])) or (A.Pict = nil) then Continue;
    if (A.Pict.Wait >= 0) and ((Result < 0) or (Result > A.Pict.Wait)) then Result := A.Pict.Wait;
  end;
end;

{ ---- what is not saved ---- }

procedure TApp.GuardTexts;
var
  I, J: Integer;
  A: TPage;
begin
  for I := 0 to High(Pages) do
  begin
    A := PageAt(I);
    if A.Cmr <> nil then for J := 0 to 1 do if (J <> A.Cmr.PutSide) and not A.Cmr.Fixed[J] then A.Cmr.Doc[J].Guard;
    if A.Doc = nil then Continue;
    if A.Screen = scEdit then A.Doc.Guard
    else if (A.Screen = scWrite) and (A.Doc.GuardIn = 0) then
    begin
      TakeDraft(A.Doc);
      A.Doc.GuardAs('letter', DraftText(Dr, Ml.Accounts[Ml.Acc].Id));
    end;
  end;
end;

procedure TApp.AskLost;
var
  L: TLosts;
  Rows: TStrings_;
  I: Integer;
begin
  L := LostTexts;
  if L = nil then Exit;
  Rows := nil;
  for I := 0 to High(L) do Push(Rows, LostSays(L[I]));
  Confirm(cfLost, 'dn ended before this was saved', Rows, ['Open', 'Move to trash', 'Ask me later'], False);
end;

procedure TApp.FindLost(B: Integer);
var
  L: TLosts;
  I, J: Integer;
  F: AnsiString;
  Raw: RawByteString;
  Letters: Boolean;
begin
  if B = 2 then Exit;
  L := LostTexts;
  if B = 1 then
  begin
    for I := 0 to High(L) do ForgetLost(L[I], True);
    Say('Moved to the trash');
    Exit;
  end;
  Letters := False;
  for I := 0 to High(L) do
  begin
    if L[I].What = 'letter' then
    begin
      { one letter is written at a time; the others are asked about the next time }
      if not Letters then DrLost := L[I];
      Letters := True;
      Continue;
    end;
    if not LostText(L[I], Raw) then Continue;
    F := L[I].Path;
    J := High(Pages);
    while (J > 0) and not ((PageAt(J).Screen = scEdit) and SameName(PageAt(J).Doc.Path, F) and not PageAt(J).Doc.Modified) do Dec(J);
    if (J > 0) and (F <> '') then TakePage(J)
    else begin
      TakePage(0);
      if F = '' then
      begin
        J := 1;
        repeat
          F := JoinPath(P[Act].Path, 'Untitled ' + IntToStr(J) + '.txt');
          Inc(J);
        until not Exists(F);
      end
      else if Exists(F) then ShowDoc(F, True);
      if Screen <> scEdit then
      begin
        FreeAndNil(Doc);
        Doc := TDoc.Create;
        Doc.Path := F;
        Doc.Kind := KindOf(NameOf(F));
        Doc.Eol := LineEnding;
        VTop := 0; VSub := 0; VLeft := 0; LCX := -1; LCY := -1;
        Hex := False;
        CodeNew;
        Screen := scEdit;
      end;
    end;
    Doc.Restore(Raw);
    Doc.GuardAs('text', Doc.Bytes);
    if Doc.Guarded then ForgetLost(L[I], False);
    Ov := ovNone;
    Settle;
  end;
  GoPage(PgNow);
  Msg := ''; MsgBad := False;
  if Letters then OpenMail;
end;

{ ---- the next time dn starts ---- }

{ "view|LINE|FILE" }
function TApp.PageNote(I: Integer): AnsiString;
var
  A: TPage;
  N: Integer;
  K: AnsiString;
begin
  Result := '';
  A := PageAt(I);
  N := 0;
  case A.Screen of
    scView: begin K := 'view'; N := A.VTop end;
    scEdit: begin K := 'edit'; N := A.Doc.CY end;
    scPdf: K := 'pdf';
    scSheet: K := 'sheet';
    scPics: K := 'picture';
    scWeb: K := 'web';
    scMail: K := 'mail';
    scDay: K := 'day';
    scSeek: K := 'search';
    scGit: K := 'git';
    scTerm: K := 'terminal';
  else Exit;
  end;
  if (A.Where_ = '') and not (A.Screen in [scMail, scDay, scSeek]) or (AwayOf(A.Where_) <> '') then Exit;
  Result := K + '|' + IntToStr(N) + '|' + A.Where_;
end;

procedure TApp.Reopen(const L: TStrings_; Front: Integer);
var
  I, J, N, Was: Integer;
  K, F, X: AnsiString;
  At_: array of TPage;
begin
  At_ := nil;
  for I := 0 to High(L) do
  begin
    X := L[I];
    J := Pos('|', X); K := Copy(X, 1, J - 1); System.Delete(X, 1, J);
    J := Pos('|', X); N := StrToIntDef(Copy(X, 1, J - 1), 0); F := Copy(X, J + 1, MaxInt);
    SetLength(At_, Length(At_) + 1);
    At_[High(At_)] := nil;
    if (K <> 'web') and (K <> 'mail') and (K <> 'day') and (K <> 'search') and not Exists(F) then Continue;
    TakePage(0);
    Was := Length(Pages);
    case K of
      'view', 'edit':
        begin
          ShowDoc(F, K = 'edit');
          if Doc <> nil then
            if K = 'edit' then begin if N < Doc.Count then Doc.Move_(0, N, False) end
            else if N < Doc.Count then VTop := N;
        end;
      'pdf', 'sheet': if PdfHere then OpenPdf(F, False);
      'picture': if PdfHere then OpenPicture(F, False);
      'web': if ToolPath(tlWeb) <> '' then WebGo(F, -1);
      'mail': OpenMail;
      'day': OpenDay;
      'search': OpenSeek;
      'git': OpenGit(F, 0, '');
      'terminal': OpenTerm(F);
    end;
    Ov := ovNone;
    Settle;
    if Length(Pages) > Was then At_[High(At_)] := Pages[PgNow];
  end;
  Msg := ''; MsgBad := False;
  Was := 0;
  if (Front > 0) and (Front <= Length(At_)) and (At_[Front - 1] <> nil) then Was := IndexOf(At_[Front - 1]);
  GoPage(Was);
end;
