{ The user's own commands: the list of them, their questions, and what they want dn to do. What does not
  depend on how it is drawn is in dngown.pas. Included by dngapp.pas; the terminal has the same in
  OWNVIEW.PAS. }

{ What is on the screen now }
function TApp.OwnScene: TOwnHere;
var
  I, A, B, U, V: Integer;
begin
  Result := Default(TOwnHere);
  Result.InText := (Screen = scEdit) and (Doc <> nil);
  Result.Folder := P[Act].Path; Result.Other := P[1 - Act].Path;
  if Result.InText then
  begin
    Result.Edited := Doc.Path;
    if Doc.Path <> '' then Result.Folder := ParentOf(Doc.Path);
    Result.Current := Doc.Path;
    if Doc.Path <> '' then Result.Files := Lst([Doc.Path]);
    Result.Text := Joined(Doc);
    if Doc.HasSel then
    begin
      Doc.SelRange(A, B, U, V);
      if B = V then Result.Part := Copy(Doc.Lines[B], A + 1, U - A)
      else begin
        Result.Part := Copy(Doc.Lines[B], A + 1, MaxInt);
        for I := B + 1 to V - 1 do Result.Part := Result.Part + #10 + Doc.Lines[I];
        Result.Part := Result.Part + #10 + Copy(Doc.Lines[V], 1, U);
      end;
    end;
  end
  else if Screen = scPanels then
  begin
    Result.Files := P[Act].Selection;
    if (P[Act].Now_ <> nil) and (P[Act].Now_^.Kind <> kUp) then Result.Current := JoinPath(P[Act].Path, P[Act].Now_^.Name);
  end;
  { a program cannot read what is in an archive or on another computer }
  if InSpot(Result.Folder) then begin Result.Folder := LocalDir(Result.Folder); Result.Files := nil; Result.Current := '' end;
  if InSpot(Result.Other) then Result.Other := '';
end;

procedure TApp.OpenOwn;
begin
  if not OwnHere then begin Say(ToolMissing(tlScript), True); Exit end;
  OwnForget;
  InputSet(Inp, '');
  OwnFill;
  Ov := ovOwn;
end;

procedure TApp.OwnFill;
var
  A: TOwnCmds;
  I, N: Integer;
  X: AnsiString;
begin
  A := OwnFor(OwnScene);
  OwRows := nil; N := 0;
  SetLength(OwRows, Length(A));
  X := LowerU(Trim(Inp.Text));
  for I := 0 to High(A) do
    if (X = '') or (Pos(X, LowerU(A[I].Name + ' ' + A[I].About)) > 0) then begin OwRows[N] := A[I]; Inc(N) end;
  SetLength(OwRows, N);
  if List > N - 1 then List := Max(N - 1, 0);
end;

procedure TApp.DrawOwn;
var
  R, Q: TRect;
  I, Y, N, Top: Integer;
  Fg, Sub_: TColor;
  W_, K_: Single;
  X: AnsiString;
begin
  Top := D(98);
  N := Max(Min(Max(Length(OwRows), 4), (C.H - D(230)) div D(32)), 1);
  ListRows := N;
  if List >= ListTop + N then ListTop := List - N + 1;
  if List < ListTop then ListTop := List;
  R := Sheet(Min(D(640), C.W - D(30)), Top + N * D(32) + D(54), 0.3);
  Txt(faSemi, 15, R.X + D(22), R.Y + D(33), 'My commands', T.Text);
  FieldIn(RectOf(R.X + D(16), R.Y + D(48), R.W - D(32), D(38)), Inp, 'Type to narrow the list', faSans, True, False);
  if OwRows = nil then
  begin
    if Inp.Text <> '' then X := 'None of them has this in it' else X := 'A command of your own is a few lines of Lua. ' + KeyName('Ins') + ' makes the first one.';
    Txt(faSans, fs, R.X + D(24), R.Y + Top + D(22), FitText(faSans, fs * S, X, R.W - D(48), fitEnd), T.Dim);
  end;
  for I := ListTop to Min(ListTop + N - 1, High(OwRows)) do
  begin
    Y := R.Y + Top + (I - ListTop) * D(32);
    Q := RectOf(R.X + D(10), Y, R.W - D(24), D(32));
    Fg := T.Text; Sub_ := T.Dim;
    if I = List then begin C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), T.Accent); Fg := T.OnAccent; Sub_ := T.OnAccent end
    else if Hot(Q) then C.Round(Q.X, Q.Y, Q.W, Q.H, R_(6), WithAlpha(T.Text, 14));
    C.Icon(icScript, Q.X + D(11), Q.Y + D(8), D(16), Sub_);
    X := '';
    if OwRows[I].K <> 0 then X := KeyText(OwRows[I].K, OwRows[I].M);
    { a key that dn uses stays with it }
    if (X <> '') and (FindCmd(OwRows[I].K, OwRows[I].M) <> cmNone) then X := X + ' is taken';
    K_ := 0;
    if X <> '' then K_ := TxtR(faSans, fsS + 0.5, Q.X + Q.W - D(12), Y + D(21), X, Sub_) + D(14);
    W_ := Txt(faSans, fs, Q.X + D(36), Y + D(21), FitText(faSans, fs * S, OwRows[I].Name, Q.W - D(60) - K_, fitEnd), Fg);
    W_ := Max(W_, D(150));
    if (OwRows[I].About <> '') and (Q.W - D(66) - K_ - W_ > D(40)) then
      Txt(faSans, fsS + 0.5, Q.X + D(50) + W_, Y + D(21), FitText(faSans, (fsS + 0.5) * S, OwRows[I].About, Q.W - D(66) - K_ - W_, fitEnd), Sub_);
    Hit(Q, hkList, I, 0);
  end;
  DrawTrack(R.X + R.W - D(11), R.Y + Top, N * D(32), ListTop, N, Length(OwRows), True);
  X := KeyName('Enter') + ' runs it, F4 changes it, ' + KeyName('Ins') + ' makes a new one, F8 deletes it, F1 explains';
  Txt(faSans, fsS + 0.5, R.X + D(22), R.Y + R.H - D(24), FitText(faSans, (fsS + 0.5) * S, X, R.W - D(44), fitEnd), T.Dim);
end;

function TApp.OwnListKey(K: Word; M: Byte): Boolean;
var
  X: AnsiString;
begin
  Result := True;
  if ListKey(K, Length(OwRows)) then Exit;
  if (K = Ord('N')) and (M = kmCtrl) then begin K := kkIns; M := 0 end;
  if (K = kkEnter) or (K = kkF4) or (K = kkF8) then if OwRows = nil then Exit;
  case K of
    kkEsc, kkF10: Ov := ovNone;
    kkF1: begin Ov := ovNone; OwnHelp end;
    kkEnter: begin Ov := ovNone; OwnStart(OwRows[List]) end;
    kkF4: begin Ov := ovNone; OwnEdit(OwRows[List].Path, 0) end;
    kkIns: Ask(prOwnNew, 'New command', 'What is it called?', 'Make', '');
    kkF8: Confirm(cfOwnDrop, 'Delete ' + OwRows[List].Name + '?', ['Its file goes to the trash.'], ['Delete', 'Cancel'], True);
  else
    X := Inp.Text;
    Result := InputKey(Inp, K, M, @ClipGet, @ClipPut);
    if X <> Inp.Text then OwnFill;
  end;
end;

procedure TApp.OwnEdit(const F: AnsiString; Line: Integer);
begin
  GoHome;
  OpenFile(F, cmEdit);
  if (Line > 0) and (Screen = scEdit) then GoLine(Line, 1);
end;

{ A key that dn itself does not use }
function TApp.OwnByKey(K: Word; M: Byte): Boolean;
var
  X: TOwnCmd;
begin
  Result := False;
  if (Own <> nil) or not (Screen in [scPanels, scEdit]) or not OwnKey(K, M) then Exit;
  if not OwnWith(K, M, OwnScene, X) then Exit;
  Result := True;
  OwnStart(X);
end;

procedure TApp.OwnStart(const X: TOwnCmd);
begin
  if Own <> nil then Exit;
  Msg := ''; MsgBad := False;
  OwnAt := Doc; if not (Screen = scEdit) then OwnAt := nil;
  Own := TOwn.Create(X, OwnScene);
  OwAsked := False;
  Ov := ovOwnRun;
end;

{ It works, or asks something. What is behind it waits }
procedure TApp.OwnTick;
var
  Kind, Title: AnsiString;
  More: TStrings_;
  I: Integer;
begin
  if Own = nil then Exit;
  { the question was closed }
  if OwAsked and (Ov = ovNone) then begin OwAsked := False; Ov := ovOwnRun; Own.Reply(False) end;
  if Own.Tick then Dirty := True;
  if Own.Ended then begin OwnDone; Exit end;
  if OwAsked or not Own.Asks(Kind, Title, More) then Exit;
  OwAsked := True;
  case Kind of
    'line': begin if More = nil then More := Lst(['']); Ask(prOwnLine, Title, Own.Cmd.Name + ' asks', 'OK', More[0]) end;
    'yes': Confirm(cfOwnAsk, Own.Cmd.Name, [Title], ['Yes', 'No'], False);
    'choose':
      begin
        LsAll := nil;
        SetLength(LsAll, Length(More));
        for I := 0 to High(More) do begin LsAll[I].Title := More[I]; LsAll[I].What := I end;
        LsMode := laFix; LsTitle := Title;
        InputSet(Inp, '');
        LspFill;
        Ov := ovLsp;
      end;
  else begin OwAsked := False; Own.Reply(False) end;
  end;
end;

procedure TApp.OwnReply(Yes: Boolean; const X: AnsiString);
begin
  if (Own = nil) or not OwAsked then Exit;
  OwAsked := False; LsTitle := '';
  Ov := ovOwnRun;
  Own.Reply(Yes, X);
end;

procedure TApp.DrawOwnRun;
var
  R: TRect;
  X: AnsiString;
begin
  { most are done before one could read this }
  if NowMs - Own.Began < 300 then Exit;
  R := Sheet(D(460), D(118), 0.34);
  Txt(faSemi, 15, R.X + D(22), R.Y + D(35), FitText(faSemi, 15 * S, Own.Cmd.Name, R.W - D(44), fitEnd), T.Text);
  X := Own.Said; if X = '' then X := 'Working';
  Txt(faSans, fs, R.X + D(22), R.Y + D(62), FitText(faSans, fs * S, X, R.W - D(44), fitMiddle), T.Dim);
  if Own.BytesTotal > 0 then
  begin
    C.Round(R.X + D(22), R.Y + D(76), R.W - D(44), D(4), D(2), WithAlpha(T.Text, 30));
    C.Round(R.X + D(22), R.Y + D(76), Round((R.W - D(44)) * (Own.BytesDone / Own.BytesTotal)), D(4), D(2), T.Accent);
  end;
  TxtR(faSans, fsS + 0.5, R.X + R.W - D(22), R.Y + D(100), KeyName('Esc') + ' stops it', T.Dim);
end;

{ It has ended: what it wants to be done }
procedure TApp.OwnDone;
var
  X: TOwn;
  I, U, AtX, AtY: Integer;
  L: TStrings_;
  Same: Boolean;
  Y: AnsiString;
begin
  X := Own; Own := nil; OwAsked := False;
  if Ov in [ovOwnRun, ovPrompt, ovConfirm, ovLsp] then Ov := ovNone;
  Same := (Screen = scEdit) and (OwnAt <> nil) and (Doc = OwnAt);
  if (X.Error = '') and not X.Good then Say(X.Cmd.Name + ' was stopped')
  else if X.Error <> '' then
  begin
    OwFile := X.Cmd.Path; OwLine := X.ErrLine;
    Confirm(cfOwnBad, X.Cmd.Name + ' has gone wrong', [X.Error], ['Change it', 'Close'], False);
  end;
  for I := 0 to High(X.Steps) do
    with X.Steps[I] do
      case What of
        odText, odPut:
          if not Same then OwnShow(X.Cmd.Name, A)
          else begin
            if What = odText then
              if not Doc.HasSel then
              begin
                L := nil; Y := StringReplace(A, #13#10, #10, [rfReplaceAll]);
                repeat
                  U := Pos(#10, Y); if U = 0 then U := Length(Y) + 1;
                  Push(L, Copy(Y, 1, U - 1));
                  if U > Length(Y) then Break;
                  System.Delete(Y, 1, U);
                until False;
                AtY := Doc.CY; AtX := Doc.CX;
                Doc.Swap(0, Doc.Count, L);
                AtY := Min(AtY, Doc.Count - 1);
                Doc.Move_(Min(AtX, Length(Doc.Lines[AtY])), AtY, False);
                Continue;
              end;
            Doc.Insert_(StringReplace(A, #13#10, #10, [rfReplaceAll]), False);
          end;
        odSay: Say(A);
        odShow: OwnShow(A, B);
        odGo:
          begin
            GoHome;
            if DirExists_(A) then Load(Act, A, '') else Load(Act, ParentOf(A), NameOf(A));
          end;
        odOpen:
          begin
            GoHome;
            if DirExists_(A) then Load(Act, A, '')
            else if Line > 0 then OwnEdit(A, Line)
            else OpenFile(A, cmView);
          end;
      end;
  X.Free;
  Settle;
  { it may have changed files; the panels look anew when one comes back to them }
  if Screen = scPanels then Refresh;
  Dirty := True;
end;

{ Text of a command, on the page for what commands print }
procedure TApp.OwnShow(const Title, Text: AnsiString);
var
  X: AnsiString;
  I: Integer;
begin
  if Sh <> nil then begin Say('Another command is still running', True); Exit end;
  if not GoKind([scOutput]) then begin GoHome; Screen := scOutput end;
  ShCmd := Title; ShTail := ''; ShLines := nil; ShCount := 0; ShTop := 0; ShFollow := False; ShCode := 0;
  X := StringReplace(Text, #13, '', [rfReplaceAll]);
  while X <> '' do
  begin
    I := Pos(#10, X); if I = 0 then I := Length(X) + 1;
    Push(ShLines, Copy(X, 1, I - 1)); Inc(ShCount);
    System.Delete(X, 1, I);
  end;
end;

procedure TApp.OwnPrompt(const X: AnsiString; out Why: AnsiString);
var
  F: AnsiString;
begin
  Why := '';
  if PrKind = prOwnLine then begin OwnReply(True, X); Exit end;
  if OwnNew(X, Screen = scEdit, F, Why) then OwnEdit(F, 0);
end;

procedure TApp.OwnConfirm(K: TConfirm; B: Integer);
begin
  case K of
    cfOwnAsk: OwnReply(B = 0, '');
    cfOwnBad: if B = 0 then OwnEdit(OwFile, OwLine);
    cfOwnDrop:
      begin
        if B = 0 then if not Trash(OwRows[List].Path) then Say('Not deleted: ' + LastErr, True);
        OwnForget; InputSet(Inp, ''); OwnFill; Ov := ovOwn;
      end;
  end;
end;

{ All that a command can do }
procedure TApp.OwnHelp;
const
  Help: AnsiString =
    'A command is a file of Lua in the folder ';
  Rest: AnsiString =
    #10'Its first lines say how it is called and where it makes sense:'#10#10 +
    '  -- name: Number the lines'#10 +
    '  -- about: Puts a number before each line'#10 +
    '  -- key: ctrl+alt+n          a key that dn does not use itself'#10 +
    '  -- for: text                text in the editor; or files, folder, or endings such as jpg png'#10#10 +
    'What is on the screen'#10#10 +
    '  dn.files                    the marked files, or the one under the cursor'#10 +
    '  dn.file                     the one under the cursor'#10 +
    '  dn.folder  dn.other         the folder of this panel, and of the other one'#10 +
    '  dn.text  dn.chosen          in the editor: the whole text, and the marked part or nil'#10 +
    '  dn.edited                   in the editor: the path of the file'#10#10 +
    'Questions. The answer is nil when Esc was pressed'#10#10 +
    '  dn.ask(title, text)         a line of text'#10 +
    '  dn.choose(title, list)      one of a list, and its number'#10 +
    '  dn.confirm(text)            true or false'#10#10 +
    'What dn does when the command has ended'#10#10 +
    '  dn.say(text)                a line below the panels'#10 +
    '  dn.show(text, title)        a page with text. print does the same'#10 +
    '  dn.open(path, line)         opens a file, in the editor when there is a line'#10 +
    '  dn.go(path)                 the panel goes there'#10 +
    '  dn.replace(text)            instead of the marked part, or of the whole text'#10 +
    '  dn.insert(text)             at the cursor'#10#10 +
    'Files and programs'#10#10 +
    '  dn.read(path)  dn.write(path, text)'#10 +
    '  dn.list(folder)             each with name, path, ext, folder, size and time'#10 +
    '  dn.info(path)               the same of one of them, or nil'#10 +
    '  dn.exists(path)  dn.mkdir(path)  dn.join(folder, name)'#10 +
    '  dn.copy(from, to, over)  dn.move(from, to, over)     over: true replaces what is there'#10 +
    '  dn.trash(path)'#10 +
    '  dn.run(program, ...)        its ok, code, out and err'#10 +
    '  dn.progress(text, part, whole)'#10#10 +
    'The rest of Lua 5.5 is there too. A file in the folder lib beside the commands is loaded with require.'#10;
begin
  OwnShow('What a command can do', Help + OwnDir + '.'#10 + Rest);
end;
