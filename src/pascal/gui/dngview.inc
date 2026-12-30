{ Viewer, editor, command output and preview. Included by dngapp.pas. }

const
  MaxView = 32 * 1024 * 1024;
  EncName: array[TEnc] of AnsiString = ('UTF-8', 'DOS (CP866)', 'Latin-1');

{ ---- shared text drawing ---- }

procedure TApp.DrawDocHead(Ic: TIcon; const Name, Info: AnsiString; Col: TColor);
var
  R: TRect;
  X, W_: Integer;
begin
  R := RectOf(D(10), D(8), D(34), D(28));
  if Hot(R) then C.Round(R.X, R.Y, R.W, R.H, R_(6), T.Raised);
  C.Icon(icFolderUp, R.X + D(8), R.Y + D(5), D(18), T.Dim);
  Hit(R, hkKey, kkEsc, 0);
  C.Icon(Ic, D(50), D(12), D(19), Col);
  W_ := Round(TW(faSans, fsS + 0.5, Info));
  X := Round(Txt(faSemi, 15, D(76), D(28),
        FitText(faSemi, 15 * S, Name, C.W - D(110) - W_, fitMiddle), T.Text));
  if (Doc <> nil) and (Screen = scEdit) and Doc.Modified then
    C.Round(D(84) + X, D(20), D(7), D(7), D(3.5), T.Mark);
  TxtR(faSans, fsS + 0.5, C.W - D(16), D(27), Info, T.Dim, True);
end;

{ What the bytes from A to B of a line cover }
function TApp.Covers(Face: TFace; Size: Single; const Str: AnsiString; A, B: Integer): TParts;
var
  L: PLine;
begin
  L := LineOf(Face, Size * S, Str);
  if L <> nil then Exit(LineParts(L^, A, B));
  SetLength(Result, 1);
  Result[0].X0 := TW(Face, Size, Copy(Str, 1, A)); Result[0].X1 := TW(Face, Size, Copy(Str, 1, B));
end;

{ Where the caret is before byte P of a line of the editor }
function TApp.LineX(const Line: AnsiString; Upto: Integer): Integer;
begin
  if Special(Line) then Result := Round(CaretX(faMono, fs * S, Printable(Line), Length(Printable(Copy(Line, 1, Upto)))))
  else Result := ColOf(Line, Upto) * MonoCell(fs * S);
end;

{ And the byte that is there }
function TApp.LineP(const Line: AnsiString; X: Integer): Integer;
var
  L: PLine;
  Q, Cell: Integer;
begin
  L := nil;
  if Special(Line) then L := LineOf(faMono, fs * S, Printable(Line));
  if L = nil then
  begin
    Cell := MonoCell(fs * S);
    Exit(AtCol(Line, Max(0, (X + Cell div 2) div Cell)));
  end;
  Q := LineHit(L^, X);
  Result := 0;
  while (Result < Length(Line)) and (Length(Printable(Copy(Line, 1, Result))) < Q) do Result := NextCh(Line, Result);
end;

procedure TApp.DrawCode(X, Y, FirstCol, NCols: Integer; const Line: AnsiString; const Sp: TSpans; Base: TColor);
var
  I, J, Col, C0, Cell, K, L: Integer;
  F: TColor;
  Ink: array of TColor;
  Now, Old: TRect;
  All: AnsiString;

  function InkOf(Tok: TTok): TColor;
  begin
    Result := Base;
    case Tok of
      tkWord: Result := T.Folder;
      tkString: Result := T.Exe;
      tkNumber: Result := T.Archive;
      tkComment: Result := T.Dim;
      tkType: Result := T.Code;
      tkFunc: Result := T.Media;
      tkProp: Result := T.Image;
      tkTitle: Result := T.Folder;
    end;
  end;

  function TokAt(B: Integer): Integer;    { index into Sp, or -1 }
  begin
    while (K <= High(Sp)) and (Sp[K].P + Sp[K].L <= B + 1) do Inc(K);
    if (K <= High(Sp)) and (Sp[K].P <= B + 1) then Result := K else Result := -1;
  end;

begin
  Cell := MonoCell(fs * S);
  if Special(Line) then
  begin
    { letters that depend on each other: the whole line is drawn, and seen where it belongs }
    All := Printable(Line);
    SetLength(Ink, Length(All) + 1);
    for I := 0 to High(Ink) do Ink[I] := Base;
    for K := 0 to High(Sp) do
      for I := Length(Printable(Copy(Line, 1, Sp[K].P - 1))) to Length(Printable(Copy(Line, 1, Sp[K].P + Sp[K].L - 1))) - 1 do
        Ink[I] := InkOf(Sp[K].T);
    Old := C.Clipped;
    Now := RectOf(X - 1, Old.Y, NCols * Cell + 2, Old.H);
    if Now.X < Old.X then Now.X := Old.X;
    C.Clip(Now);
    C.Inks(faMono, fs * S, X - FirstCol * Cell, Y, All, Ink);
    C.Clip(Old);
    Exit;
  end;
  I := AtCol(Line, FirstCol);
  Col := ColOf(Line, I);
  K := 0;
  L := Length(Line);
  while (I < L) and (Col < FirstCol + NCols) do
  begin
    if Line[I + 1] = #9 then begin Col := (Col div TabW + 1) * TabW; Inc(I); Continue end;
    J := TokAt(I);
    F := Base;
    if J >= 0 then F := InkOf(Sp[J].T);
    C0 := Col; J := I;
    { one run: same colour, no tab }
    if K <= High(Sp) then
    begin
      if Sp[K].P <= I + 1 then L := Sp[K].P + Sp[K].L - 1 else L := Sp[K].P - 1;
      if L > Length(Line) then L := Length(Line);
    end
    else L := Length(Line);
    while (J < L) and (Col < FirstCol + NCols) and (Line[J + 1] <> #9) do
    begin
      Inc(Col, ColOf(Copy(Line, J + 1, 4), NextCh(Line, J) - J));
      J := NextCh(Line, J);
    end;
    C.Text(faMono, fs * S, X + (C0 - FirstCol) * Cell, Y, Printable(Copy(Line, I + 1, J - I)), F);
    if J = I then J := NextCh(Line, I);
    I := J;
    L := Length(Line);
  end;
end;

{ The rows and columns there are for a text. A long text in a wide window goes on in the next column, as
  in a newspaper }
procedure TApp.TextCols(const R: TRect; DC: TDoc; Nums, Wr: Boolean; out Gut, NCol, Per, CW: Integer);
var
  Cell, K, L, Most: Integer;
  Num: AnsiString;
begin
  Cell := MonoCell(fs * S);
  Gut := 0;
  if Nums then
  begin
    Str(DC.Count, Num);
    if Length(Num) < 3 then Num := '000';
    Gut := (Length(Num) + 2) * Cell;
  end;
  VRows := (R.H - D(12)) div D(20);
  VCols := (R.W - D(28) - Gut) div Cell;
  if VCols < 1 then VCols := 1;
  if VRows < 1 then VRows := 1;
  NCol := 1; Per := VRows; CW := R.W;
  if not Wr or not Prose(DC) then Exit;
  Most := EnsureRange((R.W - D(28)) div (Gut + 74 * Cell), 1, 4);
  if Most = 1 then Exit;
  { no more columns than the text fills, and no line is longer than one can read }
  NCol := 0;
  repeat
    Inc(NCol);
    CW := Min((R.W - D(20)) div NCol, Gut + 110 * Cell);
    VCols := (CW - Gut - D(20)) div Cell;
    K := 0; L := 0;
    while (L < DC.Count) and (K <= VRows * NCol) do begin Inc(K, Length(Folds(DC.Lines[L], VCols))); Inc(L) end;
  until (NCol = Most) or (K <= VRows * NCol);
  VRows := Per * NCol;
end;

procedure TApp.DrawTextArea(const R: TRect; DC: TDoc; TopLine, LeftCol: Integer; Nums, Caret: Boolean);
var
  LH, Cell, Gut, X, Y, L, K, X0, Y0, X1, Y1, A, B, Sub, Rows_, Row: Integer;
  Sp, None_: TSpans;
  Blk, Wr: Boolean;
  Ext, Num: AnsiString;
  Known: TCode;
  Pc: TParts;
  Bad_: TLspWrongs;
  Fl: TFolds;
  Wid, NCol, Per, CW, X00, CarP: Integer;
begin
  Bad_ := nil;
  if Caret and (Screen = scEdit) and (DC = Doc) and (Lsp <> nil) then Bad_ := Lsp.WrongIn(DC.Path);
  LH := D(20);
  CarP := 0;
  if Caret then CarP := DC.CX;
  Known := CodeOf(DC);
  if (Known <> nil) and not Known.Known then Known := nil;
  Cell := MonoCell(fs * S);
  Wr := (DC = Doc) and Folded or (Screen = scPanels) and Prose(DC);
  TextCols(R, DC, Nums, Wr, Gut, NCol, Per, CW);
  X := R.X + D(12) + Gut;
  X00 := X;
  for K := 1 to NCol - 1 do C.Fill(R.X + K * CW + D(2), R.Y + D(12), D(1), Per * LH - D(8), T.Line);
  if Screen <> scPanels then
  begin TxArea := RectOf(X, R.Y + D(8), VCols * Cell, Per * LH); TxLeft := LeftCol; TxPer := Per; TxCW := CW end;
  Ext := ExtOf(NameOf(DC.Path));
  if Ext = '' then Ext := LowerU(NameOf(DC.Path));
  None_ := nil;
  { a block comment may have opened above the first visible line }
  Blk := False;
  K := TopLine - 400;
  if K < 0 then K := 0;
  if (DC.Kind = kCode) and (Known = nil) then
    for L := K to TopLine - 1 do if (L < DC.Count) and (Length(DC.Lines[L]) < 2000) then
      Highlight(DC.Lines[L], DC.Kind, Ext, Blk);
  DC.SelRange(X0, Y0, X1, Y1);
  C.Clip(RectOf(R.X, R.Y + D(4), R.W, R.H - D(8)));
  Row := 0;
  L := TopLine;
  Sub := 0;
  if Wr and (Screen <> scPanels) then Sub := VSub;
  while (Row < VRows + Ord(NCol = 1)) and (L < DC.Count) do
  begin
    Sp := None_;
    if (Known <> nil) and Known.Colours(L, Sp) then
    else if (DC.Kind = kCode) and (Length(DC.Lines[L]) < 2000) then Sp := Highlight(DC.Lines[L], DC.Kind, Ext, Blk);
    Rows_ := 1; Wid := VCols;
    if Wr then
    begin
      Fl := Folds(DC.Lines[L], VCols);
      Rows_ := Length(Fl);
      { the window became wider }
      if Sub >= Rows_ then Sub := Rows_ - 1;
    end;
    while (Sub < Rows_) and (Row < VRows + Ord(NCol = 1)) do
    begin
      Y := R.Y + D(8) + Row * LH;
      if NCol > 1 then begin Y := R.Y + D(8) + Row mod Per * LH; X := X00 + Row div Per * CW end;
      if Wr then
      begin
        LeftCol := Fl[Sub];
        if Sub + 1 < Rows_ then Wid := Min(VCols, Fl[Sub + 1] - LeftCol) else Wid := VCols;
      end;
      if Caret and (L = DC.CY) and not DC.HasSel then
        if NCol = 1 then C.Fill(R.X + D(2), Y, R.W - D(4), LH, WithAlpha(T.Text, 10))
        else C.Fill(X - Gut - D(4), Y, CW - D(10), LH, WithAlpha(T.Text, 10));
      if DC.HasSel and (L >= Y0) and (L <= Y1) then
      begin
        if Special(DC.Lines[L]) then
        begin
          A := 0; if L = Y0 then A := X0;
          if L = Y1 then B := X1 else B := Length(DC.Lines[L]);
          Num := Printable(DC.Lines[L]);
          Pc := Covers(faMono, fs, Num, Length(Printable(Copy(DC.Lines[L], 1, A))), Length(Printable(Copy(DC.Lines[L], 1, B))));
          for K := 0 to High(Pc) do
          begin
            A := Max(0, Round(Pc[K].X0) - LeftCol * Cell); B := Min(Wid * Cell, Round(Pc[K].X1) - LeftCol * Cell);
            if B > A then C.Fill(X + A, Y, B - A, LH, Mix(T.Panel, T.Folder, 95));
          end;
        end
        else begin
        A := 0; if L = Y0 then A := ColOf(DC.Lines[L], X0);
        if L = Y1 then B := ColOf(DC.Lines[L], X1) else B := ColOf(DC.Lines[L], Length(DC.Lines[L])) + 1;
        if A < LeftCol then A := LeftCol;
        if B > LeftCol + Wid then B := LeftCol + Wid;
        if B > A then
          C.Fill(X + (A - LeftCol) * Cell, Y, (B - A) * Cell, LH, Mix(T.Panel, T.Folder, 95));
        end;
      end;
      if Nums and (Sub = 0) then
      begin
        Str(L + 1, Num);
        if Caret and (L = DC.CY) then K := Integer(T.Text) else K := Integer(T.Faint);
        TxtR(faMono, fs - 1.5, X - Cell * 1.5, Y + D(14.5), Num, TColor(K));
      end;
      if Wr and (Rows_ > 1) and Special(DC.Lines[L]) then
      begin
        { each part of a folded line runs its own way }
        A := AtCol(DC.Lines[L], LeftCol);
        DrawCode(X, Y + D(14.5), 0, Wid, Copy(DC.Lines[L], A + 1, AtCol(DC.Lines[L], LeftCol + Wid) - A), None_, T.Text);
      end
      else DrawCode(X, Y + D(14.5), LeftCol, Wid, DC.Lines[L], Sp, T.Text);
      if Bad_ <> nil then LspLine(X, Y, L, LeftCol, Cell, LH, Bad_);
      if Caret and (L = DC.CY) and (Ov = ovNone) and InFront and (not Wr or (FoldRow(L, CarP, Fl) = Sub)) then
      begin
        if Wr and (Rows_ > 1) then begin B := RowFrom(L, Sub, Fl); A := LineX(Copy(DC.Lines[L], B + 1, RowTo(L, Sub, Fl) - B), CarP - B) end
        else A := LineX(DC.Lines[L], CarP) - LeftCol * Cell;
        if (A >= 0) and (A <= VCols * Cell) then C.Fill(X + A - D(1), Y + D(1), D(2), LH - D(2), T.Accent);
      end;
      Inc(Row); Inc(Sub);
    end;
    Sub := 0;
    Inc(L);
  end;
  C.NoClip;
end;

procedure TApp.DrawHex(const R: TRect; const Raw: RawByteString; TopRow: Integer);
const
  HD: array[0..15] of Char = '0123456789ABCDEF';
var
  LH, Cell, Per, Row, I, O, X, Y: Integer;
  B: Byte;
  Col: TColor;
  Ch: AnsiString;
begin
  LH := D(20);
  Cell := MonoCell(fs * S);
  Per := 16;
  while (Per > 4) and ((10 + Per * 4 + 3) * Cell > R.W - D(24)) do Per := Per div 2;
  VRows := (R.H - D(12)) div LH;
  C.Clip(R);
  for Row := 0 to VRows - 1 do
  begin
    O := (TopRow + Row) * Per;
    if O >= Length(Raw) then Break;
    X := R.X + D(14); Y := R.Y + D(22) + Row * LH;
    C.Text(faMono, fs * S, X, Y, HexStr(O, 8), T.Faint);
    for I := 0 to Per - 1 do
    begin
      if O + I >= Length(Raw) then Break;
      B := Ord(Raw[O + I + 1]);
      { zero, printable and other bytes separate at a glance }
      if B = 0 then Col := T.Faint
      else if (B >= 32) and (B < 127) then Col := T.Text
      else Col := T.Code;
      C.Text(faMono, fs * S, X + (10 + I * 3 + I div 8) * Cell, Y, HD[B shr 4] + HD[B and 15], Col);
      if (B >= 32) and (B < 127) then Ch := Chr(B) else Ch := #$C2#$B7;
      C.Text(faMono, fs * S, X + (12 + Per * 3 + I) * Cell, Y, Ch, Col);
    end;
  end;
  HexPer := Per;
  C.NoClip;
end;

{ ---- viewer ---- }

procedure TApp.ShowDoc(const Path: AnsiString; Edit: Boolean);
var
  Why: AnsiString;
begin
  FreeAndNil(Doc);
  Doc := TDoc.Create;
  if not Doc.Load(Path, MaxView) then
  begin
    Say('Cannot read ' + NameOf(Path) + ': ' + LastErr, True);
    FreeAndNil(Doc);
    Screen := scPanels;
    Exit;
  end;
  VTop := 0; VSub := 0; VLeft := 0; LCX := -1; LCY := -1;
  FindStr := '';
  Hex := Doc.IsBinary;
  if WrapSay = 0 then Wrap := Prose(Doc) else Wrap := WrapSay = 1;
  CodeNew;
  Screen := scView;
  if Edit then
  begin
    Why := Doc.EditBlock;
    if Why = '' then Screen := scEdit
    else Say('Opened read-only. ' + Why);
  end
  else Msg := '';
end;

procedure TApp.CloseDoc;
var
  N: AnsiString;
begin
  N := '';
  if Doc <> nil then begin N := NameOf(Doc.Path); Doc.Unguard end;
  FreeAndNil(Doc); FreeAndNil(CdDoc);
  Screen := scPanels;
  Ov := ovNone;
  Load(Act, P[Act].Path, N);
  Load(1 - Act, P[1 - Act].Path, '');
  PvPath := '';
end;

procedure TApp.DrawView;
var
  R: TRect;
  Info: AnsiString;
  Tot: Int64;
begin
  if Hex then Info := 'Hex' else begin Info := EncName[Doc.Enc] + ', ' + Plural(Doc.Count, 'line', 'lines') end;
  Info := HumanSize(Doc.Size) + ', ' + Info;
  if Doc.Size > Length(Doc.Raw) then Info := 'First ' + HumanSize(Length(Doc.Raw)) + ' of ' + Info;
  DrawDocHead(KindIcon(Doc.Kind), NameOf(Doc.Path), Info, KindColor(T, Doc.Kind));
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  if Msg <> '' then Dec(R.H, D(30));
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  if Hex then
  begin
    DrawHex(R, Doc.Raw, VTop);
    Tot := (Length(Doc.Raw) + HexPer - 1) div HexPer;
  end
  else begin
    DrawTextArea(R, Doc, VTop, VLeft, True, False);
    Tot := Doc.Count;
  end;
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), VTop, VRows, Tot, True);
  if Msg <> '' then DrawShell(R.Y + R.H + D(1));
  if Hex then
    BarCells(['Esc', 'F2', 'F4', 'F6', 'F7', 'Shift+F7', 'F8'], ['Close', '', 'Text', '', 'Find', 'Find next', ''])
  else if (CdDoc <> nil) and CdDoc.Known then
    BarCells(['Esc', 'F2', 'F4', 'F6', 'F7', 'Alt+F1', 'F8'],
             ['Close', 'Wrap lines', 'Hex', 'Edit', 'Find', 'Definitions', 'Encoding'])
  else
    BarCells(['Esc', 'F2', 'F4', 'F6', 'F7', 'Shift+F7', 'F8'],
             ['Close', 'Wrap lines', 'Hex', 'Edit', 'Find', 'Find next', 'Encoding']);
end;

function TApp.Folded: Boolean;
begin
  Result := Wrap and not Hex and (Doc <> nil) and (Screen in [scView, scEdit]);
end;

function TApp.FoldRow(L, By_: Integer; out Fl: TFolds): Integer;
var
  At_: Integer;
begin
  Fl := Folds(Doc.Lines[L], VCols);
  At_ := ColOf(Doc.Lines[L], By_);
  Result := 0;
  while (Result < High(Fl)) and (Fl[Result + 1] <= At_) do Inc(Result);
end;

function TApp.RowFrom(L, Row: Integer; const Fl: TFolds): Integer;
begin
  if Row <= 0 then Result := 0 else Result := AtCol(Doc.Lines[L], Fl[Row]);
end;

{ The place behind the last letter belongs to the next row already }
function TApp.RowTo(L, Row: Integer; const Fl: TFolds): Integer;
begin
  if Row >= High(Fl) then Result := Length(Doc.Lines[L])
  else Result := PrevLetter(Doc.Lines[L], AtCol(Doc.Lines[L], Fl[Row + 1]));
end;

procedure TApp.CaretSpot(By_: Integer; out X, Y: Integer);
var
  F: TFolds;
  I, N, Row: Integer;
begin
  if not Folded then
  begin
    X := TxArea.X + LineX(Doc.Lines[Doc.CY], By_) - TxLeft * MonoCell(fs * S);
    Y := TxArea.Y + (Doc.CY - VTop) * D(20);
    Exit;
  end;
  Row := FoldRow(Doc.CY, By_, F);
  N := Row - VSub;
  for I := VTop to Min(Doc.CY, VTop + VRows) - 1 do Inc(N, Length(Folds(Doc.Lines[I], VCols)));
  N := EnsureRange(N, 0, VRows - 1);
  I := RowFrom(Doc.CY, Row, F);
  X := TxArea.X + N div TxPer * TxCW + LineX(Copy(Doc.Lines[Doc.CY], I + 1, MaxInt), By_ - I);
  Y := TxArea.Y + N mod TxPer * D(20);
end;

{ Up, down, and the ends of a row, as they are seen }
function TApp.FoldKey(K: Word; M: Byte): Boolean;
var
  F: TFolds;
  Row, L, N, Off, By_: Integer;
  Keep: Boolean;
begin
  Result := False;
  if not Folded or (M and kmAlt <> 0) then Exit;
  Keep := M and kmShift <> 0;
  L := Doc.CY;
  Row := FoldRow(L, Doc.CX, F);
  case K of
    kkHome:
      if (M and kmCtrl = 0) and (Row > 0) and (Doc.CX > RowFrom(L, Row, F)) then
      begin Doc.Move_(RowFrom(L, Row, F), L, Keep); Exit(True) end;
    kkEnd:
      if (M and kmCtrl = 0) and (Doc.CX < RowTo(L, Row, F)) then
      begin Doc.Move_(RowTo(L, Row, F), L, Keep); Exit(True) end;
    kkUp, kkDown, kkPgUp, kkPgDn:
      begin
        N := 1;
        if (K = kkPgUp) or (K = kkPgDn) then N := Max(VRows - 1, 1);
        Off := ColOf(Doc.Lines[L], Doc.CX) - F[Row];
        Result := True;
        while N > 0 do
        begin
          if (K = kkUp) or (K = kkPgUp) then
          begin
            if Row > 0 then Dec(Row)
            else begin
              if L = 0 then begin Doc.Move_(0, 0, Keep); Exit end;
              Dec(L); F := Folds(Doc.Lines[L], VCols); Row := High(F);
            end;
          end
          else begin
            if Row < High(F) then Inc(Row)
            else begin
              if L = Doc.Count - 1 then begin Doc.Move_(MaxInt, L, Keep); Exit end;
              Inc(L); F := Folds(Doc.Lines[L], VCols); Row := 0;
            end;
          end;
          Dec(N);
        end;
        By_ := AtCol(Doc.Lines[L], F[Row] + Off);
        Doc.Move_(Min(By_, RowTo(L, Row, F)), L, Keep);
      end;
  end;
end;

procedure TApp.ScrollText(N: Integer);
var
  Mx_, Rw: Integer;

  function RowsOf(L: Integer): Integer;
  begin
    Result := Length(Folds(Doc.Lines[L], VCols));
  end;

begin
  Dirty := True;
  if Screen = scOutput then
  begin
    ShFollow := False;
    Inc(ShTop, N);
    if ShTop >= ShCount - VRows then begin ShTop := ShCount - VRows; ShFollow := True end;
    if ShTop < 0 then ShTop := 0;
    Exit;
  end;
  if Doc = nil then Exit;
  if Folded then
  begin
    { long lines scroll by screen row, not by whole line }
    while N > 0 do
    begin
      if VSub + 1 < RowsOf(VTop) then Inc(VSub)
      else if VTop < Doc.Count - 1 then begin Inc(VTop); VSub := 0 end
      else Break;
      Dec(N);
    end;
    while N < 0 do
    begin
      if VSub > 0 then Dec(VSub)
      else if VTop > 0 then begin Dec(VTop); VSub := RowsOf(VTop) - 1 end
      else Break;
      Inc(N);
    end;
    Exit;
  end;
  if Hex and (Screen = scView) then Rw := (Length(Doc.Raw) + HexPer - 1) div HexPer else Rw := Doc.Count;
  Mx_ := Rw - VRows;
  if Mx_ < 0 then Mx_ := 0;
  if N > Mx_ - VTop then VTop := Mx_ else VTop := VTop + N;
  if VTop < 0 then VTop := 0;
end;

function TApp.ViewKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if (K = Ord('F')) and (M = kmCtrl) then begin K := kkF7; M := 0 end;
  if not Hex and CodeKey(K, M) then Exit;
  case K of
    kkEsc, kkF3, kkF10: CloseDoc;
    kkUp: ScrollText(-1);
    kkDown: ScrollText(1);
    kkPgUp: ScrollText(1 - VRows);
    kkPgDn, kkSpace: ScrollText(VRows - 1);
    kkHome: begin VTop := 0; VSub := 0; VLeft := 0 end;
    kkEnd: begin VSub := 0; if Wrap and not Hex then VTop := 0; if Wrap and not Hex then begin
             VTop := Doc.Count - 1; ScrollText(2 - VRows) end else ScrollText(MaxInt div 2) end;
    kkLeft: if VLeft >= 8 then Dec(VLeft, 8) else VLeft := 0;
    kkRight: if not Wrap and not Hex then Inc(VLeft, 8);
    kkF2: if not Hex then begin Wrap := not Wrap; WrapSay := 1 + Ord(not Wrap); VLeft := 0; VSub := 0 end;
    kkF4: begin Hex := not Hex; VTop := 0; VSub := 0; VLeft := 0 end;
    kkF6: if not Hex then ShowDoc(Doc.Path, True);
    kkF7:
      if M = kmShift then FindInDoc(True)
      else Ask(prFindText, 'Find in ' + NameOf(Doc.Path), 'Text', 'Find', FindStr);
    kkF8:
      if not Hex then
      begin
        Doc.Decode(TEnc((Ord(Doc.Enc) + 1) mod 3));
        if VTop >= Doc.Count then VTop := 0;
        VSub := 0;
      end;
  else Result := False;
  end;
end;

procedure TApp.FindInDoc(Next_: Boolean);
begin
  if FindStr = '' then begin ViewKey(kkF7, 0); Exit end;
  if Doc.Find(FindStr, False, Next_) then
  begin
    Msg := '';
    if Hex then Hex := False;
    SeeCaret;
  end
  else Say('"' + FindStr + '" was not found');
end;

{ ---- editor ---- }

procedure TApp.DrawEdit;
var
  R: TRect;
  Info: AnsiString;
  Col, Row, A, Gut, NCol, Per, CW: Integer;
  F: TFolds;
begin
  Col := LineX(Doc.Lines[Doc.CY], Doc.CX) div MonoCell(fs * S);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  if Msg <> '' then Dec(R.H, D(30));
  TextCols(R, Doc, True, Folded, Gut, NCol, Per, CW);
  { follow the caret, but only when it moved: the wheel may look elsewhere }
  if VTop >= Doc.Count then begin VTop := Doc.Count - 1; VSub := 0 end;
  if Folded and ((LCX <> Doc.CX) or (LCY <> Doc.CY) or (LCSize <> VCols * 10000 + VRows)) then
  begin
    VLeft := 0;
    VSub := Min(VSub, High(Folds(Doc.Lines[VTop], VCols)));
    Row := FoldRow(Doc.CY, Doc.CX, F);
    if (Doc.CY < VTop) or (Doc.CY = VTop) and (Row < VSub) then begin VTop := Doc.CY; VSub := Row end
    else begin
      Gut := -VSub; A := VTop;
      while (A < Doc.CY) and (Gut < VRows) do begin Inc(Gut, Length(Folds(Doc.Lines[A], VCols))); Inc(A) end;
      if (A < Doc.CY) or (Gut + Row >= VRows) then
      begin
        VTop := Doc.CY; VSub := Row;
        { a page of columns goes on with a new column, a single one row by row }
        if NCol > 1 then ScrollText(-(Per * (NCol - 1))) else ScrollText(1 - VRows);
      end;
    end;
    LCX := Doc.CX; LCY := Doc.CY; LCSize := VCols * 10000 + VRows;
  end
  else if (LCX <> Doc.CX) or (LCY <> Doc.CY) then
  begin
    VSub := 0;
    if Doc.CY < VTop then VTop := Doc.CY;
    if Doc.CY >= VTop + VRows then VTop := Doc.CY - VRows + 1;
    if Col < VLeft then VLeft := Col;
    if (VCols > 0) and (Col > VLeft + VCols - 2) then VLeft := Col - VCols + 8;
    if VLeft < 0 then VLeft := 0;
    LCX := Doc.CX; LCY := Doc.CY;
  end;
  if VTop >= Doc.Count then VTop := Doc.Count - 1;
  Info := 'Line ' + IntToStr(Doc.CY + 1) + ' of ' + IntToStr(Doc.Count) + ', column ' + IntToStr(Col + 1);
  if Doc.Eol = #13#10 then Info := Info + ', CRLF' else Info := Info + ', LF';
  Info := LspInfo + Info;
  DrawDocHead(icPencil, NameOf(Doc.Path), Info, T.Text);
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Hit(R, hkText, 0, 0);
  DrawTextArea(R, Doc, VTop, VLeft, True, True);
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), VTop, VRows, Doc.Count, True);
  if Msg <> '' then DrawShell(R.Y + R.H + D(1));
  if (LspText_ <> nil) and (LspText_.State in [lsAsk, lsOn]) then
    BarCells(['Esc', 'F2', 'Ctrl+Z', 'F7', 'F9', 'F12', 'Ctrl+Space', 'Ctrl+/'],
             ['Close', 'Save', 'Undo', 'Find', 'Actions', 'Definition', 'Complete', 'Comment'])
  else if (CdDoc <> nil) and CdDoc.Known then
    BarCells(['Esc', 'F2', 'Ctrl+Z', 'Ctrl+Y', 'F7', 'Ctrl+L', 'Alt+F1', 'Ctrl+/'],
             ['Close', 'Save', 'Undo', 'Redo', 'Find', 'Go to line', 'Definitions', 'Comment'])
  else
    BarCells(['Esc', 'F2', 'Ctrl+Z', 'Ctrl+Y', 'F7', 'Ctrl+F2', 'Ctrl+L'],
             ['Close', 'Save', 'Undo', 'Redo', 'Find', 'Wrap lines', 'Go to line']);
  DrawLspPop;
end;

procedure TApp.SaveDoc(Force: Boolean);
begin
  if not Force and Doc.Stale then
    Confirm(cfOverwrite, NameOf(Doc.Path) + ' was changed by another program',
            ['Saving replaces those changes with your version.'], ['Replace', 'Cancel'], True)
  else if Doc.Save then begin Say('Saved ' + NameOf(Doc.Path)); SavedTo(Doc.Path) end
  else Say('Not saved: ' + LastErr + '. Your text is still here.', True);
end;

function TApp.EditKey(K: Word; M: Byte): Boolean;
begin
  Result := True;
  if (K = Ord('F')) and (M = kmCtrl) then begin K := kkF7; M := 0 end;
  if (K = Ord('S')) and (M = kmCtrl) then begin K := kkF2; M := 0 end;
  if (K <> kkF2) and not MsgBad then Msg := '';
  if LspKey(K, M) or CodeKey(K, M) then Exit;
  case K of
    kkEsc, kkF10:
      if Doc.Modified then
        Confirm(cfCloseEdit, 'Save changes to ' + NameOf(Doc.Path) + '?', [], ['Save', 'Discard', 'Cancel'], False)
      else CloseDoc;
    kkF2: if M = kmCtrl then begin Wrap := not Wrap; WrapSay := 1 + Ord(not Wrap); VLeft := 0; VSub := 0; LCX := -1 end else SaveDoc;
    kkF7:
      if M = kmShift then FindInDoc(True)
      else Ask(prFindText, 'Find in ' + NameOf(Doc.Path), 'Text', 'Find', FindStr);
  else
    Result := FoldKey(K, M) or Doc.Key(K, M, VRows - 1, @ClipGet, @ClipPut);
    if (K = kkBack) and (M = 0) then LspAfter('') else begin LsPop := False; LsSoon := 0 end;
  end;
end;

procedure TApp.ClickText(X, Y: Integer; Extend: Boolean);
var
  L, Cell, Row, N, By_: Integer;
  F: TFolds;
begin
  if (Doc = nil) or not (Screen in [scEdit, scWrite]) then Exit;
  if Folded then
  begin
    { the row that was meant, counted from the first one that is seen }
    N := Max(X - TxArea.X + D(6), 0) div Max(TxCW, 1);
    N := Min(N, VRows div Max(TxPer, 1) - 1);
    Dec(X, N * TxCW);
    if Y < TxArea.Y then Row := -1 else Row := (Y - TxArea.Y) div D(20);
    if VRows > TxPer then Row := Min(Row, TxPer - 1);
    N := N * TxPer + Row;
    L := VTop; Row := VSub;
    F := Folds(Doc.Lines[L], VCols);
    Row := Min(Row, High(F));
    if N < 0 then
      if Row > 0 then Dec(Row)
      else if L > 0 then begin Dec(L); F := Folds(Doc.Lines[L], VCols); Row := High(F) end;
    while N > 0 do
    begin
      if Row < High(F) then Inc(Row)
      else if L < Doc.Count - 1 then begin Inc(L); F := Folds(Doc.Lines[L], VCols); Row := 0 end
      else Break;
      Dec(N);
    end;
    By_ := RowFrom(L, Row, F);
    N := RowTo(L, Row, F);
    Doc.Move_(Min(By_ + LineP(Copy(Doc.Lines[L], By_ + 1, N - By_), X - TxArea.X), N), L, Extend);
    Dirty := True;
    Exit;
  end;
  Cell := MonoCell(fs * S);
  L := VTop + (Y - TxArea.Y) div D(20);
  if Y < TxArea.Y then L := VTop - 1;
  if L < 0 then L := 0;
  if L >= Doc.Count then L := Doc.Count - 1;
  Doc.Move_(LineP(Doc.Lines[L], TxLeft * Cell + X - TxArea.X), L, Extend);
  Dirty := True;
end;

{ ---- command output ---- }

procedure TApp.Shell(const Cmd: AnsiString);
var
  Tg, X: AnsiString;
begin
  X := Trim(Cmd);
  if X = '' then Exit;
  if (ShHist = nil) or (ShHist[High(ShHist)] <> X) then Push(ShHist, X);
  ShHistAt := Length(ShHist);
  { a child process cannot change our folder, so cd is ours }
  if (LowerCase(Copy(X, 1, 3)) = 'cd ') or (X = 'cd..') then
  begin
    Tg := Trim(Copy(X, 3, MaxInt));
    if LowerCase(Copy(Tg, 1, 3)) = '/d ' then Tg := Trim(Copy(Tg, 4, MaxInt));
    if (Length(Tg) > 1) and (Tg[1] = '"') then Tg := Copy(Tg, 2, Length(Tg) - 2);
    Load(Act, FullPath(Tg, P[Act].Path), '');
    Exit;
  end;
  if Sh <> nil then begin Say('A command is still running. See its output with ' + CmdKey(cmOutput) + '.', True); Exit end;
  Sh := TShellRun.Create;
  if not Sh.Start(X, LocalDir(P[Act].Path)) then
  begin
    Say('Cannot run it: ' + LastErr, True);
    FreeAndNil(Sh);
    Exit;
  end;
  ShCmd := X; ShTail := ''; ShLines := nil; ShCount := 0; ShTop := 0; ShFollow := True; ShCode := 0;
  if not GoKind([scOutput]) then Screen := scOutput;
  Msg := '';
end;

{ Drops terminal escape sequences and honours a bare CR as "start over". }
function Plain(const L: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(L) do
  begin
    if L[I] = #27 then
    begin
      Inc(I);
      if (I <= Length(L)) and (L[I] = '[') then
      begin
        Inc(I);
        while (I <= Length(L)) and not (L[I] in ['@'..'~']) do Inc(I);
      end
      else if (I <= Length(L)) and (L[I] = ']') then
        while (I <= Length(L)) and (L[I] <> #7) do Inc(I);
      Inc(I);
      Continue;
    end;
    if L[I] = #13 then begin if I < Length(L) then Result := '' end
    else if L[I] = #8 then SetLength(Result, PrevCh(Result, Length(Result)))
    else Result := Result + L[I];
    Inc(I);
  end;
end;

procedure TApp.ShellTick;
var
  B: RawByteString;
  I: Integer;

  procedure Add(const L: AnsiString);
  begin
    if ShCount >= 20000 then
    begin
      { keep the newest part of very long output }
      ShLines := Copy(ShLines, 5000, ShCount - 5000);
      Dec(ShCount, 5000);
    end;
    if ShCount > High(ShLines) then SetLength(ShLines, ShCount * 2 + 64);
    ShLines[ShCount] := Plain(L);
    Inc(ShCount);
  end;

begin
  B := Sh.Poll;
  if B <> '' then
  begin
    ShTail := ShTail + B;
    repeat
      I := Pos(#10, ShTail);
      if I = 0 then Break;
      Add(Copy(ShTail, 1, I - 1));
      System.Delete(ShTail, 1, I);
    until False;
    Dirty := True;
  end;
  if Sh.Running then Exit;
  if ShTail <> '' then begin Add(ShTail); ShTail := '' end;
  ShCode := Sh.ExitCode;
  FreeAndNil(Sh);
  Refresh;
  Dirty := True;
end;

procedure TApp.DrawOutput;
var
  R: TRect;
  I: Integer;
  Info: AnsiString;
  Col: TColor;
  None_: TSpans;
begin
  if Sh <> nil then begin Info := 'Running'; Col := T.Text end
  else if ShCode = 0 then begin Info := 'Finished'; Col := T.Good end
  else begin Info := 'Failed with code ' + IntToStr(ShCode); Col := T.Bad end;
  DrawDocHead(icTerminal, ShCmd, Info, Col);
  R := RectOf(D(12), D(44), C.W - D(24), C.H - D(44) - D(52));
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.Panel);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  VRows := (R.H - D(12)) div D(20);
  VCols := (R.W - D(36)) div MonoCell(fs * S);
  if ShFollow then ShTop := ShCount - VRows;
  if ShTop < 0 then ShTop := 0;
  None_ := nil;
  C.Clip(RectOf(R.X, R.Y, R.W, R.H - D(4)));
  for I := 0 to VRows - 1 do
    if ShTop + I < ShCount then
      DrawCode(R.X + D(14), R.Y + D(22) + I * D(20), 0, VCols, ShLines[ShTop + I], None_, T.Text);
  C.NoClip;
  if (ShCount = 0) and (Sh = nil) then
    Txt(faSans, fs, R.X + D(16), R.Y + D(26), 'The command printed nothing.', T.Dim);
  DrawTrack(R.X + R.W - D(10), R.Y + D(8), R.H - D(16), ShTop, VRows, ShCount, True);
  if Sh <> nil then Info := 'Stop' else Info := '';
  BarCells(['Esc', 'Ctrl+T', 'F5', 'F8'], ['Back to panels', 'New command', 'Copy output', Info]);
end;

function TApp.OutputKey(K: Word; M: Byte): Boolean;
var
  I: Integer;
  X: AnsiString;
begin
  Result := True;
  if (M = kmCtrl) and (K = Ord('C')) then if Sh <> nil then K := kkF8 else K := kkF5;
  case K of
    kkEsc, kkF10: Screen := scPanels;
    Ord('O'): if M = kmCtrl then Screen := scPanels;
    Ord('T'): if M = kmCtrl then Exec(cmShell);
    kkUp: ScrollText(-1);
    kkDown: ScrollText(1);
    kkPgUp: ScrollText(1 - VRows);
    kkPgDn, kkSpace: ScrollText(VRows - 1);
    kkHome: ScrollText(-MaxInt div 2);
    kkEnd: ScrollText(MaxInt div 2);
    kkF8: if Sh <> nil then Sh.Kill_;
    kkF5:
      begin
        X := '';
        for I := 0 to ShCount - 1 do X := X + ShLines[I] + LineEnding;
        ClipPut(X);
      end;
  else Result := False;
  end;
end;

{ ---- preview ---- }

procedure TApp.DrawPreview(const R: TRect);
var
  E: PEntry;
  F, L: AnsiString;
  I, N, Nd, X, Y, Per, Cw: Integer;
  Sum: Int64;
  Body: TRect;
begin
  C.Round(R.X, R.Y, R.W, R.H, R_(10), T.PanelOff);
  C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  E := P[Act].Now_;
  if E = nil then Exit;
  if E^.Kind = kUp then F := UpOf(P[Act].Path) else F := JoinPath(P[Act].Path, E^.Name);
  if (F <> PvPath) or (E^.Time <> PvTime) then
  begin
    PvPath := F; PvTime := E^.Time;
    FreeAndNil(PvDoc);
    PvList := nil;
    FreeAndNil(PvBook); FreeAndNil(PvPdf); PvPic := Default(TPdfPic); PvPages := 0; PvPdfAt := 0; PvSay := '';
    if not E^.IsDir and (IsPaper(F) or IsPicture(F)) and PdfHere then PvPdfAt := NowMs;
    if InSpot(F) then
    begin
      { only what is known without getting it }
      if E^.IsDir then SpotList(F, PvList);
      PvPdfAt := 0;
    end
    else if E^.IsDir then ListDir(F, PvList)
    else if OnlyAway(F) then PvPdfAt := 0
    else begin
      PvDoc := TDoc.Create;
      if not PvDoc.Load(F, 65536) then FreeAndNil(PvDoc);
      CodePreview;
      PvAsk := 0;
      if (F <> PvMetaOf) or (E^.Time <> PvMetaTime) then
      begin
        PvMeta := nil;
        if (PvDoc <> nil) and PvDoc.IsBinary and (ToolPath(tlExif) <> '') then PvAsk := NowMs;
      end;
    end;
  end;
  C.Icon(KindIcon(E^.Kind), R.X + D(14), R.Y + D(11), D(20), KindColor(T, E^.Kind));
  Txt(faSemi, 15, R.X + D(42), R.Y + D(27), FitText(faSemi, 15 * S, NameOf(F), R.W - D(60), fitMiddle), T.Text);
  L := '';
  if E^.IsDir then
  begin
    N := 0; Nd := 0; Sum := 0;
    for I := 0 to High(PvList) do
      if PvList[I].IsDir then Inc(Nd) else begin Inc(N); Inc(Sum, PvList[I].Size) end;
    L := Plural(Nd, 'folder', 'folders') + ', ' + Plural(N, 'file', 'files');
    if N > 0 then L := L + ', ' + HumanSize(Sum) + ' in files';
  end
  else L := HumanSize(E^.Size);
  if PvPages > 0 then L := L + ', ' + Plural(PvPages, 'page', 'pages');
  if PvSay <> '' then L := L + ', ' + PvSay;
  if PvBook <> nil then L := L + ', ' + Plural(Length(PvBook.S), 'sheet', 'sheets');
  if E^.Time <> 0 then L := L + ', changed ' + FormatDateTime('d mmm yyyy hh:nn', E^.Time);
  Txt(faSans, fsS + 0.5, R.X + D(42), R.Y + D(47), FitText(faSans, (fsS + 0.5) * S, L, R.W - D(56), fitEnd), T.Dim, True);
  C.Fill(R.X + D(12), R.Y + D(60), R.W - D(24), D(1), T.Line);
  Body := RectOf(R.X + D(2), R.Y + D(62), R.W - D(4), R.H - D(66));
  if E^.IsDir then
  begin
    C.Clip(Body);
    { folders first, then files, in the order the folder returns them, and in as many columns as they need }
    Per := Max((Body.H - D(10)) div D(24), 1);
    Cw := Body.W div EnsureRange((Length(PvList) + Per - 1) div Per, 1, Max(Body.W div D(300), 1));
    Cw := Min(Cw, D(560));
    X := Body.X; Y := Body.Y + D(6);
    for N := 0 to 1 do
      for I := 0 to High(PvList) do
        if (Ord(not PvList[I].IsDir) = N) and (Hidden or not PvList[I].Hidden) and (X + D(120) < Body.X + Body.W) then
        begin
          C.Icon(KindIcon(PvList[I].Kind), X + D(14), Y + D(4), D(16), KindColor(T, PvList[I].Kind));
          Txt(faSans, fs, X + D(40), Y + D(17), FitText(faSans, fs * S, PvList[I].Name, Cw - D(136), fitMiddle), T.Text);
          if PvList[I].Size >= 0 then
            TxtR(faSans, fs - 0.5, X + Cw - D(14), Y + D(17), HumanSize(PvList[I].Size), T.Dim, True);
          Inc(Y, D(24));
          if Y + D(24) > Body.Y + D(6) + Per * D(24) then begin Y := Body.Y + D(6); Inc(X, Cw) end;
        end;
    C.NoClip;
    if PvList = nil then
      if InSpot(F) then Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'Enter shows what is in it', T.Dim)
      else Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'This folder is empty', T.Dim);
    Exit;
  end;
  if PvDoc = nil then
  begin
    if InSpot(F) then Txt(faSans, fs, R.X + D(16), Body.Y + D(26), KeyText(kkF3, 0) + ' gets it and shows it', T.Dim)
    else if OnlyAway(F) then Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'Only in the cloud: ' + KeyText(kkF3, 0) + ' gets it and shows it', T.Dim)
    else Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'This file cannot be read', T.Dim);
    Exit;
  end;
  if PvBook <> nil then begin DrawPvBook(Body); Exit end;
  if (PvPic.Pix <> nil) or (PvPdfAt <> 0) or (PvPdf <> nil) then begin DrawPvPdf(Body); Exit end;
  if PvDoc.Raw = '' then Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'This file is empty', T.Dim)
  else if PvDoc.IsBinary then
  begin
    if (PvMeta <> nil) and (PvMetaOf = PvPath) then DrawPeek(Body)
    else if (PvAsk <> 0) or Waiting(tlExif, tkPeek) then
      Txt(faSans, fs, R.X + D(16), Body.Y + D(26), 'Reading metadata', T.Dim)
    else DrawHex(Body, PvDoc.Raw, 0);
  end
  else DrawTextArea(Body, PvDoc, 0, 0, False, False);
end;
