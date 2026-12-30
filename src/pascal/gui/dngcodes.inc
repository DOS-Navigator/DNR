{ Program text in the viewer, the editor and the preview: its colours, what is defined in it, pieces
  and comments. Included by dngapp.pas. What is known of it comes from dngcode.pas. }

{ Is it worth asking what language this is? }
function MayBeCode(DC: TDoc): Boolean;
var
  X: AnsiString;
begin
  X := ExtOf(NameOf(DC.Path));
  Result := PdfHere and (DC.Path <> '') and (DC.Raw <> '') and
            (Pos(' ' + X + ' ', ' txt log csv tsv ') = 0) and not DC.IsBinary;
end;

function TApp.CodeOf(DC: TDoc): TCode;
begin
  Result := nil;
  if DC = nil then Exit;
  if (DC = Doc) and (Screen in [scView, scEdit]) then Result := CdDoc
  else if DC = PvDoc then Result := PvCd;
end;

{ The text on the screen is another one }
procedure TApp.CodeNew;
begin
  CdPicks := nil; CdAsked := False; CdPicking := False;
  { a server that knows it gets it anew }
  if (Lsp <> nil) and (Doc <> nil) then if Lsp.Find(Doc.Path) <> nil then Lsp.Find(Doc.Path).Rev := -1;
  if (Doc = nil) or not MayBeCode(Doc) then begin FreeAndNil(CdDoc); Exit end;
  if CdDoc = nil then CdDoc := TCode.Create(NameOf(Doc.Path)) else CdDoc.Reset(NameOf(Doc.Path));
end;

procedure TApp.CodePreview;
begin
  if (PvDoc = nil) or not MayBeCode(PvDoc) then
  begin
    if PvCd <> nil then PvCd.Rest;
    Exit;
  end;
  { the cursor may be on its way through the folder: no program is started for that }
  if (PvCd = nil) or PvCd.Off then PvCdAt := NowMs;
  if PvCd = nil then PvCd := TCode.Create(NameOf(PvDoc.Path)) else PvCd.Reset(NameOf(PvDoc.Path));
end;

function TApp.CodeBusy: Boolean;
begin
  Result := (CdDoc <> nil) and (Doc <> nil) and (Screen in [scView, scEdit]) and not Hex and
            (CdAsked and not CdDoc.Off or CdPicking or CdDoc.Busy(Doc.Count, Doc.Rev, VTop, VRows + 1));
  if not Result and PvOn and (Screen = scPanels) and (PvCd <> nil) and (PvDoc <> nil) then
    Result := PvCd.Busy(PvDoc.Count, PvDoc.Rev, 0, VRows + 1);
end;

procedure TApp.CodeTick;
var
  X0, Y0, X1, Y1, A, B, U, V: Integer;
begin
  if (CdDoc <> nil) and (Doc <> nil) and (Screen in [scView, scEdit]) and not Hex then
  begin
    { who types on or goes elsewhere does not want it any more }
    if CdAsked and (CdRev <> Doc.Rev) then CdAsked := False;
    if CdPicking and ((CdRev <> Doc.Rev) or (CdAX <> Doc.AX) or (CdAY <> Doc.AY) or (CdCX <> Doc.CX) or (CdCY <> Doc.CY)) then
    begin
      CdPicking := False;
      CdDoc.Forget;
    end;
    if CdDoc.Tick(Doc.Lines, Doc.Count, Doc.Rev, VTop, VRows + 1) then Dirty := True;
    if CdDoc.Off or CdDoc.Asked and not CdDoc.Known then
    begin
      if CdAsked or CdPicking then CodeUnknown;
      CdAsked := False; CdPicking := False;
    end;
    if CdAsked and CdDoc.ListOk then begin CdAsked := False; if Ov = ovNone then CodeHeads end;
    if CdPicking and CdDoc.Around then
    begin
      CdPicking := False;
      CdDoc.Got(Y0, X0, Y1, X1);
      Doc.SelRange(A, B, U, V);
      if (Y0 < Doc.Count) and (Y1 < Doc.Count) and ((A <> X0) or (B <> Y0) or (U <> X1) or (V <> Y1)) then
      begin
        SetLength(CdPicks, Length(CdPicks) + 1);
        with CdPicks[High(CdPicks)] do begin AX := Doc.AX; AY := Doc.AY; CX := Doc.CX; CY := Doc.CY end;
        Doc.Move_(X0, Y0, False);
        Doc.Move_(X1, Y1, True);
        { the beginning stays in sight: the end is where the next key goes from }
        LCX := Doc.CX; LCY := Doc.CY;
        if Folded or (Y1 < VTop) or (Y0 >= VTop + VRows) then SeeCaret;
        CdPickRev := Doc.Rev;
        Dirty := True;
      end;
    end;
  end;
  if PvOn and (Screen = scPanels) and (PvCd <> nil) and (PvDoc <> nil) and (PvCd.Warm or (NowMs - PvCdAt > 120)) then
    if PvCd.Tick(PvDoc.Lines, PvDoc.Count, PvDoc.Rev, 0, VRows + 1) then Dirty := True;
end;

procedure TApp.CodeUnknown;
begin
  Say('dn does not know the language of ' + NameOf(Doc.Path));
end;

{ ---- going somewhere ---- }

{ Scrolls until the caret is on the screen, with some lines above it }
procedure TApp.SeeCaret;
var
  A, B: Integer;
  F: TFolds;
begin
  if Folded then
  begin
    { is the place among the rows that are shown? }
    B := -VSub; A := VTop;
    while (A < Doc.CY) and (B < VRows) do begin Inc(B, Length(Folds(Doc.Lines[A], VCols))); Inc(A) end;
    if Screen = scEdit then A := FoldRow(Doc.CY, Doc.CX, F) else A := FoldRow(Doc.CY, Doc.AX, F);
    if (Doc.CY >= VTop) and (B + A >= 0) and (B + A < VRows - 1) then Exit;
    VTop := Doc.CY; VSub := A;
    ScrollText(-(VRows div 4));
    Exit;
  end;
  if (Doc.CY < VTop) or (Doc.CY >= VTop + VRows) then VTop := Doc.CY - VRows div 3;
  if VTop > Doc.Count - VRows then VTop := Doc.Count - VRows;
  if VTop < 0 then VTop := 0;
  VSub := 0;
  A := ColOf(Doc.Lines[Doc.CY], Doc.AX); B := ColOf(Doc.Lines[Doc.CY], Doc.CX);
  if B > VLeft + VCols then VLeft := B - VCols + 8;
  if A < VLeft then VLeft := A;
end;

procedure TApp.GoLine(Line, Col: Integer);
begin
  if Line > Doc.Count then Line := Doc.Count;
  if Line < 1 then Line := 1;
  Doc.Move_(AtCol(Doc.Lines[Line - 1], Col - 1), Line - 1, False);
  if Screen = scView then
  begin
    { there is no caret here, so the line comes to the top }
    VTop := Line - 1; VSub := 0; VLeft := 0;
    if not Wrap and (VTop > Doc.Count - VRows) then VTop := Doc.Count - VRows;
    if VTop < 0 then VTop := 0;
  end
  else SeeCaret;
end;

{ "120", or "120:5" with a column as compilers write it }
procedure TApp.LinePrompt(const X: AnsiString; out Why: AnsiString);
var
  I, L, Cl: Integer;
begin
  Why := '';
  I := Pos(':', X);
  if I = 0 then I := Pos(',', X);
  if I = 0 then I := Length(X) + 1;
  L := StrToIntDef(Trim(Copy(X, 1, I - 1)), 0);
  Cl := StrToIntDef(Trim(Copy(X, I + 1, 9)), 1);
  if (L < 1) or (Cl < 1) then Why := 'Type the number of a line, 1 to ' + IntToStr(Doc.Count) + '.'
  else GoLine(L, Cl);
end;

{ ---- what is defined ---- }

procedure TApp.CodeHeads;
var
  I: Integer;
begin
  if CdDoc.List = nil then begin Say('Nothing is defined in this file'); Exit end;
  HdAll := nil;
  SetLength(HdAll, Length(CdDoc.List));
  for I := 0 to High(HdAll) do
    with CdDoc.List[I] do
    begin
      HdAll[I].Level := Depth; HdAll[I].Page := Line + 1; HdAll[I].Title := Name; HdAll[I].Note := Kind;
    end;
  InputSet(Inp, '');
  FillHeads;
  List := 0; ListTop := 0;
  { where one is now, or was looking }
  if Screen = scEdit then I := Doc.CY + 1 else I := VTop + 1;
  while (List < High(PdHeads)) and (PdHeads[List + 1].Page <= I) do Inc(List);
  Ov := ovHeads;
end;

{ Those that have the typed words in their names }
procedure TApp.FillHeads;
var
  I, N: Integer;
  X: AnsiString;
begin
  PdHeads := nil;
  SetLength(PdHeads, Length(HdAll));
  N := 0;
  X := LowerU(Trim(Inp.Text));
  for I := 0 to High(HdAll) do
    if (X = '') or (Pos(X, LowerU(HdAll[I].Title)) > 0) then
    begin
      PdHeads[N] := HdAll[I];
      if X <> '' then PdHeads[N].Level := 0;
      Inc(N);
    end;
  SetLength(PdHeads, N);
  List := 0; ListTop := 0;
end;

{ ---- keys that the viewer and the editor share ---- }

function TApp.CodeKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if (K = kkF1) and (M = kmAlt) then
  begin
    if (CdDoc = nil) or CdDoc.Off or CdDoc.Asked and not CdDoc.Known then CodeUnknown
    else if CdDoc.ListOk then CodeHeads
    else begin CdDoc.WantList; CdAsked := True; CdRev := Doc.Rev end;
  end
  else if (K = Ord('L')) and (M = kmCtrl) then
    Ask(prLine, 'Go to line', '1 to ' + IntToStr(Doc.Count) + '. With a column: 120:5', 'Go', IntToStr(Doc.CY + 1))
  else if Screen <> scEdit then Result := False
  else if (K = kkUp) and (M = kmAlt) then PickMore
  else if (K = kkDown) and (M = kmAlt) then PickLess
  { on some keyboards / is on the 7 }
  else if (K = Ord('/')) and (M and kmCtrl <> 0) and (M and kmAlt = 0) or (K = Ord('7')) and (M = kmCtrl or kmShift) then Comment
  else Result := False;
end;

procedure TApp.PickMore;
var
  X0, Y0, X1, Y1: Integer;
begin
  if (CdDoc = nil) or CdDoc.Off or CdDoc.Asked and not CdDoc.Known then begin CodeUnknown; Exit end;
  if CdPicking then Exit;
  if (CdPickRev <> Doc.Rev) or not Doc.HasSel then CdPicks := nil;
  Doc.SelRange(X0, Y0, X1, Y1);
  CdDoc.AskAround(Y0, X0, Y1, X1);
  CdPicking := True;
  CdRev := Doc.Rev; CdAX := Doc.AX; CdAY := Doc.AY; CdCX := Doc.CX; CdCY := Doc.CY;
end;

procedure TApp.PickLess;
begin
  if (CdPicks = nil) or (CdPickRev <> Doc.Rev) or not Doc.HasSel then begin CdPicks := nil; Exit end;
  with CdPicks[High(CdPicks)] do begin Doc.Move_(AX, AY, False); Doc.Move_(CX, CY, True) end;
  SetLength(CdPicks, Length(CdPicks) - 1);
  LCX := Doc.CX; LCY := Doc.CY;
end;

{ Makes comments of the chosen lines, or of the one with the caret, and back }
procedure TApp.Comment;
var
  X0, Y0, X1, Y1, I: Integer;
  L: TStrings_;
begin
  if (CdDoc = nil) or (CdDoc.Mark = '') then
  begin
    if (CdDoc <> nil) and CdDoc.Known then Say(CdDoc.Language + ' has no comments') else CodeUnknown;
    Exit;
  end;
  Doc.SelRange(X0, Y0, X1, Y1);
  { a choice that ends before the first letter of a line does not mean that line }
  if (Y1 > Y0) and (X1 = 0) then Dec(Y1);
  L := nil;
  SetLength(L, Y1 - Y0 + 1);
  for I := Y0 to Y1 do L[I - Y0] := Doc.Lines[I];
  ToggleComment(L, CdDoc.Mark, CdDoc.MarkEnd);
  Doc.Change(Y0, L);
end;
