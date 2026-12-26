{ Web pages. ELinks fetches a page and lays it out as text; this shows it, follows
  its links and remembers the way back. Included by dngapp.pas. }

const
  WebCols = 100;                           { longer lines are hard to read }

{ An address prompt, or the page that is chosen in the panel }
procedure TApp.OpenWeb(const F: AnsiString);
begin
  if ToolPath(tlWeb) = '' then begin Say(ToolMissing(tlWeb), True); Exit end;
  if (F <> '') and IsWebPage(F) then begin WebGo(FileUrl(F), -1); Exit end;
  AskAddress('');
end;

procedure TApp.AskAddress(const Text: AnsiString);
begin
  Ask(prWeb, 'Open a web page', 'Address, for example en.wikipedia.org', 'Open', Text);
end;

procedure TApp.WebStop;
begin
  if WbProc <> nil then FreeAndNil(WbProc);
end;

{ Loads Url into place At of the history, -1 = a new place after the present one.
  The page before it stays on screen until the new one is there. }
procedure TApp.WebGo(const Url: AnsiString; At: Integer);
var
  Cols: Integer;
begin
  WebStop;
  if Screen <> scWeb then
  begin
    WbBack := Screen;
    Wb := Default(TWebPage); WbHist := nil; WbAt := -1; WbTop := 0; WbSel := -1; WbErr := ''; WbFind := ''; WbMatch := -1;
  end;
  { where the reader was, for the way back }
  if (WbAt >= 0) and (WbAt <= High(WbHist)) then begin WbHist[WbAt].Top := WbTop; WbHist[WbAt].Sel := WbSel end;
  WbUrl := Url;
  WbNew := At < 0;
  if WbNew then WbNext := WbAt + 1 else WbNext := At;
  Screen := scWeb;
  Msg := ''; MsgBad := False;
  Cols := (C.W - D(24) - D(48)) div MonoCell(fs * S);
  if Cols > WebCols then Cols := WebCols;
  if Cols < 20 then Cols := 20;
  WbCols := Cols;
  WbProc := TProc.Create;
  if not ToolStart(WbProc, tlWeb, WebReadArgs(Url, Cols), HomeDir) then
  begin WebStop; WbErr := 'ELinks could not be started'; Wb := Default(TWebPage) end;
  Dirty := True;
end;

{ '' when there is no such place in the page }
function WebPlace(const Pg: TWebPage; const Url: AnsiString; out Line: Integer): Boolean;
var
  I: Integer;
  N: AnsiString;
begin
  Result := False;
  I := Pos('#', Url);
  if I = 0 then Exit;
  N := Copy(Url, I + 1, MaxInt);
  for I := 0 to High(Pg.Anchors) do
    if Pg.Anchors[I].Name = N then begin Line := Pg.Anchors[I].Line; Exit(True) end;
end;

function NoPlace(const Url: AnsiString): AnsiString;
begin
  Result := Url;
  if Pos('#', Url) > 0 then SetLength(Result, Pos('#', Url) - 1);
end;

procedure TApp.WebTick;
var
  I: Integer;
  E: AnsiString;
begin
  if not WbProc.Done then Exit;
  Dirty := True;
  WbErr := '';
  if WbProc.ExitCode = 0 then
  begin
    Wb := ParseWeb(WbProc.Out_);
    if (Wb.Lines = nil) and (Pos('text/', Wb.Kind) <> 1) and (Wb.Kind <> '') then
    begin
      WbErr := 'This is a file (' + Wb.Kind + '), not a page.';
      if Pos('file:', WbUrl) <> 1 then WbErr := WbErr + ' F4 opens it in your web browser.';
    end
    else if Wb.Lines = nil then WbErr := 'This page has no text. F4 opens it in your web browser.';
  end
  else begin
    { "ELinks: Host not found", perhaps in two lines }
    E := Trim(StringReplace(StringReplace(WbProc.Err_, #13, '', [rfReplaceAll]), #10, ' ', [rfReplaceAll]));
    if Pos('ELinks: ', E) = 1 then System.Delete(E, 1, 8);
    if E = '' then E := 'The page could not be loaded';
    Wb := Default(TWebPage);
    WbErr := E;
  end;
  if Wb.Url = '' then Wb.Url := WbUrl;
  FreeAndNil(WbProc);
  WbAt := WbNext;
  if WbNew then
  begin
    { a new way starts here: what was ahead is gone }
    SetLength(WbHist, WbAt + 1);
    WbHist[WbAt].Top := 0; WbHist[WbAt].Sel := -1;
  end;
  WbHist[WbAt].Url := WbUrl;
  WbTop := WbHist[WbAt].Top; WbSel := WbHist[WbAt].Sel;
  if WbSel > High(Wb.Links) then WbSel := -1;
  WbMatch := -1;
  if WbNew and WebPlace(Wb, WbUrl, I) then WbTop := I;
  WebScroll(0);
end;

procedure TApp.WebScroll(N: Integer);
var
  Most: Integer;
begin
  Most := Length(Wb.Lines) - VRows;
  if Most < 0 then Most := 0;
  if N > Most - WbTop then WbTop := Most else WbTop := WbTop + N;
  if WbTop < 0 then WbTop := 0;
  Dirty := True;
end;

procedure TApp.WebBack(Dir: Integer);
begin
  if (WbAt + Dir < 0) or (WbAt + Dir > High(WbHist)) then
  begin
    if Dir < 0 then Say('This is the first page. Esc closes it.') else Say('There is no next page');
    Exit;
  end;
  { a place in the same page needs no loading }
  if (NoPlace(WbHist[WbAt].Url) = NoPlace(WbHist[WbAt + Dir].Url)) and (WbProc = nil) and (WbErr = '') then
  begin
    WbHist[WbAt].Top := WbTop; WbHist[WbAt].Sel := WbSel;
    Inc(WbAt, Dir);
    WbUrl := WbHist[WbAt].Url;
    WbTop := WbHist[WbAt].Top; WbSel := WbHist[WbAt].Sel;
    WebScroll(0);
    Exit;
  end;
  WebGo(WbHist[WbAt + Dir].Url, WbAt + Dir);
end;

{ The next link in this direction, starting with what is on screen }
procedure TApp.WebLink(Dir: Integer);
var
  I: Integer;
begin
  if Wb.Links = nil then begin Say('There are no links on this page'); Exit end;
  I := WbSel;
  if (I < 0) or (Wb.Links[I].Line < WbTop) or (Wb.Links[I].Line >= WbTop + VRows) then
  begin
    if Dir > 0 then
    begin
      I := 0;
      while (I < High(Wb.Links)) and (Wb.Links[I].Line < WbTop) do Inc(I);
    end
    else begin
      I := High(Wb.Links);
      while (I > 0) and (Wb.Links[I].Line >= WbTop + VRows) do Dec(I);
    end;
  end
  else I := (I + Dir + Length(Wb.Links)) mod Length(Wb.Links);
  WbSel := I;
  if (Wb.Links[I].Line < WbTop) or (Wb.Links[I].Line >= WbTop + VRows) then
  begin WbTop := Wb.Links[I].Line - VRows div 3; WebScroll(0) end;
end;

procedure TApp.WebFollow;
var
  U: AnsiString;
  I: Integer;
begin
  if (WbSel < 0) or (WbSel > High(Wb.Links)) then begin Say('Choose a link first with Tab'); Exit end;
  U := Wb.Links[WbSel].Url;
  if not WebMayGo(Wb.Url, U) then
  begin
    if Pos('file:', LowerCase(U)) = 1 then Say('A page from the web may not open files of this computer', True)
    else Say('Links of this kind do not work here: ' + U, True);
    Exit;
  end;
  if (Pos('#', U) > 0) and (NoPlace(U) = NoPlace(Wb.Url)) and WebPlace(Wb, U, I) and (WbAt >= 0) then
  begin
    WbHist[WbAt].Top := WbTop; WbHist[WbAt].Sel := WbSel;
    SetLength(WbHist, WbAt + 2);
    Inc(WbAt);
    WbHist[WbAt].Url := U; WbHist[WbAt].Sel := -1;
    WbUrl := U; WbSel := -1; WbTop := I;
    WebScroll(0);
    Exit;
  end;
  WebGo(U, -1);
end;

{ Looks for WbFind from the line after the last match, and starts over at the end }
procedure TApp.WebSearch;
var
  I, L, From: Integer;
begin
  if WbFind = '' then Exit;
  From := WbMatch + 1;
  if (WbMatch < WbTop) or (WbMatch >= WbTop + VRows) then From := WbTop;
  for I := 0 to High(Wb.Lines) do
  begin
    L := (From + I) mod Length(Wb.Lines);
    if Pos(LowerU(WbFind), LowerU(Wb.Lines[L].Text)) > 0 then
    begin
      WbMatch := L;
      if (L < WbTop) or (L >= WbTop + VRows) then begin WbTop := L - VRows div 3; WebScroll(0) end;
      Msg := '';
      Exit;
    end;
  end;
  Say('"' + WbFind + '" was not found');
end;

{ The lines of a page from Top on. X0 is where their first column stands. Quotes:
  lines that repeat an earlier message step back. }
procedure TApp.PageText(const R: TRect; const Pg: TWebPage; Top, Rows_, X0, Sel, Match: Integer; Quotes: Boolean);
var
  Q: TRect;
  I, J, Y, Cell, LH, A, B, P0: Integer;
  Part: AnsiString;
  Fg0: TColor;

  { bytes P0 + 1 .. E of the line }
  procedure Piece(const L: TWebLine; E: Integer; Fg: TColor; Bold: Boolean);
  var
    X: Single;
  begin
    if E <= P0 then Exit;
    X := X0 + ColOf(L.Text, P0) * Cell;
    Part := Printable(Copy(L.Text, P0 + 1, E - P0));
    C.Text(faMono, fs * S, X, Y + D(15), Part, Fg);
    { there is no bold monospaced face: a second stroke makes one }
    if Bold then C.Text(faMono, fs * S, X + 0.6 * S, Y + D(15), Part, Fg);
    P0 := E;
  end;

begin
  LH := D(21);
  Cell := MonoCell(fs * S);
  C.Clip(RectOf(R.X + D(2), R.Y + D(4), R.W - D(4), R.H - D(8)));
  for I := Top to Top + Rows_ - 1 do
  begin
    if I > High(Pg.Lines) then Break;
    Y := R.Y + D(10) + (I - Top) * LH;
    if I = Match then C.Fill(R.X + D(2), Y, R.W - D(4), LH, WithAlpha(T.Accent, 45));
    P0 := 0;
    Fg0 := T.Text;
    if Quotes and (Pos('>', Pg.Lines[I].Text) = 1) then Fg0 := T.Dim;
    for J := 0 to High(Pg.Lines[I].Spans) do
      with Pg.Lines[I].Spans[J] do
      begin
        Piece(Pg.Lines[I], P - 1, Fg0, False);
        if Link = 0 then begin Piece(Pg.Lines[I], P + L - 1, Fg0, Bold); Continue end;
        A := X0 + ColOf(Pg.Lines[I].Text, P - 1) * Cell;
        B := X0 + ColOf(Pg.Lines[I].Text, P + L - 1) * Cell;
        Q := RectOf(A, Y, B - A, LH);
        if Link - 1 = Sel then
        begin
          C.Round(Q.X - D(3), Q.Y + D(1), Q.W + D(6), Q.H - D(2), R_(4), T.Accent);
          Piece(Pg.Lines[I], P + L - 1, T.OnAccent, Bold);
        end
        else begin
          if Hot(Q) then C.Round(Q.X - D(3), Q.Y + D(1), Q.W + D(6), Q.H - D(2), R_(4), WithAlpha(T.Text, 20));
          C.Fill(Q.X, Y + D(18), Q.W, D(1), WithAlpha(T.Folder, 120));
          Piece(Pg.Lines[I], P + L - 1, T.Folder, Bold);
        end;
        Hit(Q, hkLink, Link - 1, 0);
      end;
    Piece(Pg.Lines[I], Length(Pg.Lines[I].Text), Fg0, False);
  end;
  C.NoClip;
end;

procedure TApp.DrawWeb;
var
  R: TRect;
  K, X0, Y, Cell, LH: Integer;
  Info, Name, Part: AnsiString;
  Col: TColor;

begin
  Name := Wb.Title;
  if (WbProc <> nil) and (Wb.Lines = nil) then Name := WbUrl
  else if Name = '' then Name := Wb.Url;
  if Name = '' then Name := WbUrl;
  Info := WebHost(Wb.Url);
  Col := T.Folder;
  if WbProc <> nil then Info := 'Loading ' + WebHost(WbUrl)
  else if WbErr <> '' then Col := T.Bad
  else if Wb.Form then Info := Info + ', has a form';
  DrawDocHead(icCompass, Name, FitText(faSans, (fsS + 0.5) * S, Info, C.W * 0.4, fitMiddle), Col);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(82));
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  LH := D(21);
  Cell := MonoCell(fs * S);
  VRows := (R.H - D(20)) div LH;
  if VRows < 1 then VRows := 1;
  { the column stands in the middle }
  X0 := R.X + (R.W - WbCols * Cell) div 2;
  if X0 < R.X + D(20) then X0 := R.X + D(20);
  if WbErr <> '' then
  begin
    C.Icon(icWarn, R.X + D(24), R.Y + D(22), D(20), T.Bad);
    Txt(faSemi, 15, R.X + D(54), R.Y + D(38), FitText(faSemi, 15 * S, WbUrl, R.W - D(80), fitMiddle), T.Text);
    { the reason can be two sentences }
    Part := WbErr; Y := R.Y + D(66);
    while Part <> '' do
    begin
      K := Length(Part);
      while (K > 1) and (TW(faSans, fs, Copy(Part, 1, K)) > R.W - D(80)) do
      begin
        Dec(K);
        while (K > 1) and (Part[K] <> ' ') do Dec(K);
      end;
      Txt(faSans, fs, R.X + D(54), Y, Trim(Copy(Part, 1, K)), T.Text);
      Part := Trim(Copy(Part, K + 1, MaxInt));
      Inc(Y, D(22));
      if K <= 1 then Break;
    end;
  end
  else if Wb.Lines = nil then
    Txt(faSans, fs, R.X + D(24), R.Y + D(36), 'Loading the page', T.Dim);
  if WbFind = '' then K := -1 else K := WbMatch;
  PageText(R, Wb, WbTop, VRows, X0, WbSel, K, False);
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), WbTop, VRows, Length(Wb.Lines), True);
  if Msg <> '' then DrawShell(R.Y + R.H + D(1))
  else begin
    Part := Wb.Url;
    if (WbSel >= 0) and (WbSel <= High(Wb.Links)) then Part := Wb.Links[WbSel].Url
    else if WbCols * Cell > R.W - D(30) then Part := 'The page is wider than this window. Ctrl+R fits it again.';
    Txt(faSans, fsS + 0.5, D(20), R.Y + R.H + D(20), FitText(faSans, (fsS + 0.5) * S, Part, C.W - D(40), fitMiddle), T.Dim);
  end;
  BarCells(['Esc', 'Tab', 'Enter', 'Backspace', 'Ctrl+L', 'F4', 'Ctrl+R', 'F7'],
           ['Close', 'Next', 'Open', 'Back', 'Address', 'Browser', 'Refresh', 'Find']);
end;

function TApp.WebKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if M = kmCtrl then
    case K of
      Ord('F'): begin K := kkF7; M := 0 end;
      Ord('R'): begin K := kkF5; M := 0 end;
      Ord('L'), Ord('G'): begin AskAddress(Wb.Url); Exit end;
    end;
  if M = kmAlt then
    case K of
      kkLeft: begin WebBack(-1); Exit end;
      kkRight: begin WebBack(1); Exit end;
    end;
  case K of
    { Esc first stops what is loading, as long as there is something to go back to }
    kkEsc, kkF10:
      if (WbProc <> nil) and (Wb.Lines <> nil) then
      begin
        WebStop;
        WbUrl := Wb.Url;
        Say('Stopped');
      end
      else CloseWeb;
    kkUp: WebScroll(-1);
    kkDown: WebScroll(1);
    kkPgUp: WebScroll(1 - VRows);
    kkPgDn, kkSpace: WebScroll(VRows - 1);
    kkHome: WbTop := 0;
    kkEnd: WebScroll(MaxInt div 2);
    kkTab: if M = kmShift then WebLink(-1) else WebLink(1);
    kkRight: WebLink(1);
    kkLeft: WebLink(-1);
    kkEnter: WebFollow;
    kkBack: WebBack(-1);
    kkF4:
      { a program on this computer would start; that is for the panels }
      if (Pos('file:', Wb.Url) = 1) and (Pos('html', Wb.Kind) = 0) then Say('Open this file from the panels', True)
      else if OpenWithSystem(Wb.Url) then Say('Opened in your web browser')
      else Say('Your web browser could not be started: ' + LastErr, True);
    kkF5: WebGo(WbUrl, WbAt);
    kkF7:
      if (M = kmShift) and (WbFind <> '') then WebSearch
      else Ask(prWebFind, 'Find on this page', 'Text', 'Find', WbFind);
  else Result := False;
  end;
end;

procedure TApp.CloseWeb;
begin
  WebStop;
  Wb := Default(TWebPage);
  WbHist := nil; WbAt := -1; WbSel := -1; WbErr := ''; WbFind := ''; WbMatch := -1;
  Screen := WbBack;
  Ov := ovNone;
  Msg := ''; MsgBad := False;
end;
