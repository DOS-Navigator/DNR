{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: text model
//  One-line input fields, the document behind the viewer and editor, and a
//  small line-based highlighter. No drawing here, so it can be tested alone.
//
/////////////////////////////////////////////////////////////////////////}
unit dngtext;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs, dngwin, dngsafe;

type
  TInput = record
    Text: AnsiString;
    Caret, Anchor: Integer;        { byte offsets, 0..Length }
  end;

  TClipFn = function: AnsiString of object;
  TClipPr = procedure(const S: AnsiString) of object;

  TEnc = (enUtf8, enDos, enLatin);

  { in the order of the document engine, see dngcode.pas }
  TTok = (tkText, tkComment, tkString, tkNumber, tkWord, tkType, tkFunc, tkProp, tkTitle);
  TSpan = record P, L: Integer; T: TTok end;      { byte range, 1-based }
  TSpans = array of TSpan;
  TFolds = array of Integer;

  TUndo = record
    Line, NOld, NNew: Integer;
    Old, New_: TStrings_;
    CX0, CY0, CX1, CY1: Integer;
    Typing: Boolean;
  end;

  TDoc = class
  private
    U: array of TUndo;
    UPos, SavedAt: Integer;
    Safe: TSafe;
    SafeRev: Integer;
    Touched: Boolean;
    procedure Replace(L, NOld: Integer; const N: TStrings_; X, Y: Integer; Typing: Boolean);
    procedure Apply(L, NOld: Integer; const N: TStrings_);
  public
    Path, Eol: AnsiString;
    Bom: Boolean;
    Enc: TEnc;
    Raw: RawByteString;            { viewer only: file bytes for hex and re-decoding }
    Time: TDateTime;               { of the file when last read or saved }
    Size: Int64;                   { size on disk; Raw may hold only its beginning }
    Lines: TStrings_;
    Count: Integer;
    Rev: Integer;                  { another one after each change }
    CX, CY, AX, AY: Integer;       { caret and selection anchor; X in bytes }
    Kind: TKind;
    { Reads up to Max bytes and picks an encoding. }
    function  Load(const P: AnsiString; Max: Int64): Boolean;
    procedure Decode(E: TEnc);
    function  IsBinary: Boolean;
    { Why this file must not be edited as text; '' when it may. }
    function  EditBlock: AnsiString;
    function  Save: Boolean;
    { It was saved another way }
    procedure Saved;
    { What Save writes }
    function  Bytes: RawByteString;
    function  Modified: Boolean;
    { Another program wrote the file since we read it. }
    function  Stale: Boolean;
    procedure Insert_(const S: AnsiString; Typing: Boolean);
    { Breaks the line that is being typed when it gets longer than this }
    procedure WrapTyped(Cols: Integer);
    { These lines instead of as many from Y on. The caret stays at its letter }
    procedure Change(Y: Integer; const N: TStrings_);
    { These lines instead of NOld from L on }
    procedure Swap(L, NOld: Integer; const N: TStrings_);
    procedure DelSel;
    procedure Undo;
    procedure Redo;
    function  HasSel: Boolean;
    function  SelText: AnsiString;
    procedure SelRange(out X0, Y0, X1, Y1: Integer);
    procedure Move_(X, Y: Integer; Keep: Boolean);
    { Editing keys; True when the key was used. Page is the visible height. }
    function  Key(K: Word; M: Byte; Page: Integer; Get: TClipFn; Put: TClipPr): Boolean;
    function  Find(const S: AnsiString; Back, FromCaret: Boolean): Boolean;

    { Keeps a copy of what is not saved, see dngsafe.pas, when it is time for that. A letter is more than its text }
    procedure Guard;
    procedure GuardAs(const What: AnsiString; const Text: RawByteString);
    { Milliseconds until Guard has something to do; -1: nothing }
    function  GuardIn: Integer;
    function  Guarded: Boolean;
    procedure Unguard;
    { Something that goes with the text was changed: the subject of a letter }
    procedure Touch;
    { The text of such a copy, as a change that is not saved }
    procedure Restore(const S: RawByteString);
    destructor Destroy; override;
  end;

procedure InputSet(var I: TInput; const S: AnsiString; SelectName: Boolean = False);
procedure InputInsert(var I: TInput; const S: AnsiString);
function  InputKey(var I: TInput; K: Word; M: Byte; Get: TClipFn; Put: TClipPr): Boolean;

function  PrevCh(const S: AnsiString; P: Integer): Integer;   { byte offsets, 0-based }
function  NextCh(const S: AnsiString; P: Integer): Integer;
{ The same for what looks like one letter: with the marks that stand on it, or an emoji of several }
function  PrevLetter(const S: AnsiString; P: Integer): Integer;
function  NextLetter(const S: AnsiString; P: Integer): Integer;
function  ColOf(const S: AnsiString; P: Integer): Integer;    { byte offset -> screen column }
function  AtCol(const S: AnsiString; Col: Integer): Integer;  { screen column -> byte offset }
{ Where the parts of a line begin that is folded to Cols columns, between words where that is possible }
function  Folds(const S: AnsiString; Cols: Integer): TFolds;
{ Text with long lines to read, not a program or a table }
function  Prose(D: TDoc): Boolean;
{ Expands tabs and hides control characters. }
function  Printable(const S: AnsiString): AnsiString;
function  ValidUtf8(const S: RawByteString): Boolean;

{ Highlights a line. InBlock carries an open block comment between lines. }
function  Highlight(const S: AnsiString; Kind: TKind; const Ext: AnsiString;
                    var InBlock: Boolean): TSpans;

const
  TabW = 4;

implementation

uses SysUtils, Math, dngfont;

{ ---- characters --------------------------------------------------------- }

function PrevCh(const S: AnsiString; P: Integer): Integer;
begin
  Result := P;
  if Result > 0 then Dec(Result);
  while (Result > 0) and (Ord(S[Result + 1]) and $C0 = $80) do Dec(Result);
end;

function NextCh(const S: AnsiString; P: Integer): Integer;
begin
  Result := P;
  if Result < Length(S) then Inc(Result);
  while (Result < Length(S)) and (Ord(S[Result + 1]) and $C0 = $80) do Inc(Result);
end;

{ The character at byte offset P belongs to the one before it }
function Attached(const S: AnsiString; P: Integer): Boolean;
var
  I: Integer;
  Cp: LongWord;
begin
  if (P <= 0) or (P >= Length(S)) or (S[P + 1] < #$CC) then Exit(False);
  I := P + 1;
  Cp := NextCp(S, I);
  Result := (CpWidth(Cp) = 0) or (Cp >= $1F3FB) and (Cp <= $1F3FF);
  if Result or (Cp < $2190) or (P < 3) then Exit;
  Result := Copy(S, P - 2, 3) = #$E2#$80#$8D;
end;

function PrevLetter(const S: AnsiString; P: Integer): Integer;
begin
  Result := PrevCh(S, P);
  while Attached(S, Result) do Result := PrevCh(S, Result);
end;

function NextLetter(const S: AnsiString; P: Integer): Integer;
begin
  Result := NextCh(S, P);
  while Attached(S, Result) do Result := NextCh(S, Result);
end;

{ Screen cells taken by the character at byte offset P. }
function Cells(const S: AnsiString; P: Integer): Integer;
var
  I: Integer;
begin
  Result := 1;
  if S[P + 1] < #$CC then Exit;
  I := P + 1;
  Result := CpWidth(NextCp(S, I));
end;

function ColOf(const S: AnsiString; P: Integer): Integer;
var
  I: Integer;
begin
  Result := 0; I := 0;
  while I < P do
  begin
    if S[I + 1] = #9 then Result := (Result div TabW + 1) * TabW else Inc(Result, Cells(S, I));
    I := NextCh(S, I);
  end;
end;

function AtCol(const S: AnsiString; Col: Integer): Integer;
var
  C, I, N: Integer;
begin
  Result := 0; C := 0;
  while (Result < Length(S)) and (C < Col) do
  begin
    N := NextLetter(S, Result);
    if S[Result + 1] = #9 then C := (C div TabW + 1) * TabW
    else begin
      I := Result;
      while I < N do begin Inc(C, Cells(S, I)); I := NextCh(S, I) end;
    end;
    if C > Col then Exit;
    Result := N;
  end;
end;

function Folds(const S: AnsiString; Cols: Integer): TFolds;
var
  All, At_, P, Q, From, N: Integer;
begin
  Result := nil;
  if Cols < 1 then Cols := 1;
  All := ColOf(S, Length(S));
  SetLength(Result, All div Cols + 2);
  N := 0; At_ := 0; From := 0;
  repeat
    if N > High(Result) then SetLength(Result, N * 2);
    Result[N] := At_; Inc(N);
    if All - At_ <= Cols then Break;
    { a line of a hundred pages is not looked through for words }
    if Length(S) > 20000 then begin Inc(At_, Cols); Continue end;
    P := AtCol(S, At_ + Cols);
    if (P < Length(S)) and (S[P + 1] = ' ') then Q := P + 1
    else begin
      Q := P;
      while (Q > From) and (S[Q] <> ' ') do Dec(Q);
      if Q <= From then Q := P;
    end;
    P := ColOf(S, Q);
    if P <= At_ then begin P := At_ + Cols; Q := AtCol(S, P) end;
    At_ := P; From := Q;
  until All <= At_;
  SetLength(Result, N);
end;

function Prose(D: TDoc): Boolean;
const
  Not_ = '|.csv|.tsv|.log|.ini|.cfg|.conf|.json|.xml|.html|.htm|.svg|.yml|.yaml|.toml|.sql|.reg|.lst|.dat|.diff|.patch|';
var
  I: Integer;
  L: AnsiString;
begin
  Result := False;
  if (D = nil) or (D.Kind = kCode) or (Pos('|' + LowerCase(ExtractFileExt(D.Path)) + '|', Not_) > 0) and (ExtractFileExt(D.Path) <> '') then Exit;
  for I := 0 to Min(D.Count, 400) - 1 do
  begin
    L := D.Lines[I];
    if (Length(L) > 90) and (Pos(' ', L) > 0) and (Pos(' ', L) < 40) and (Pos('  ', Trim(L)) = 0) and (Pos(#9, L) = 0) then Exit(True);
  end;
end;

function Printable(const S: AnsiString): AnsiString;
var
  I, C: Integer;
  Need: Boolean;
begin
  Need := False;
  for I := 1 to Length(S) do if S[I] < ' ' then begin Need := True; Break end;
  if not Need then Exit(S);
  Result := ''; C := 0;
  for I := 1 to Length(S) do
    if S[I] = #9 then
      repeat Result := Result + ' '; Inc(C) until C mod TabW = 0
    else begin
      if S[I] < ' ' then Result := Result + #$C2#$B7 else Result := Result + S[I];
      if Ord(S[I]) and $C0 <> $80 then Inc(C);
    end;
end;

function ValidUtf8(const S: RawByteString): Boolean;
var
  I, J: Integer;
begin
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] < #$80 then begin Inc(I); Continue end;
    J := I;
    if (NextCp(S, I) = $FFFD) and (Copy(S, J, 3) <> #$EF#$BF#$BD) then
      { a character cut by the read limit is not an error }
      Exit(J > Length(S) - 3);
  end;
  Result := True;
end;

{ ---- one-line input ----------------------------------------------------- }

procedure InputSet(var I: TInput; const S: AnsiString; SelectName: Boolean);
var
  E: Integer;
begin
  I.Text := S;
  I.Caret := Length(S);
  I.Anchor := I.Caret;
  if not SelectName then Exit;
  { preselect the stem, so typing a new name keeps the extension }
  E := Length(ExtOf(S));
  I.Anchor := 0;
  if E > 0 then I.Caret := Length(S) - E - 1;
end;

procedure InputDelSel(var I: TInput);
var
  A, B: Integer;
begin
  A := I.Anchor; B := I.Caret;
  if A > B then begin A := I.Caret; B := I.Anchor end;
  Delete(I.Text, A + 1, B - A);
  I.Caret := A; I.Anchor := A;
end;

procedure InputInsert(var I: TInput; const S: AnsiString);
var
  T: AnsiString;
  K: Integer;
begin
  InputDelSel(I);
  T := '';
  for K := 1 to Length(S) do if S[K] >= ' ' then T := T + S[K];
  Insert(T, I.Text, I.Caret + 1);
  Inc(I.Caret, Length(T));
  I.Anchor := I.Caret;
end;

function WordStep(const S: AnsiString; P, Dir: Integer): Integer;
  function W(Q: Integer): Boolean;
  begin
    W := (Q >= 1) and (Q <= Length(S)) and (S[Q] in ['a'..'z', 'A'..'Z', '0'..'9', '_', #$80..#$FF]);
  end;
begin
  Result := P;
  if Dir < 0 then
  begin
    while (Result > 0) and not W(Result) do Dec(Result);
    while (Result > 0) and W(Result) do Dec(Result);
  end
  else begin
    while (Result < Length(S)) and W(Result + 1) do Inc(Result);
    while (Result < Length(S)) and not W(Result + 1) do Inc(Result);
  end;
end;

function InputKey(var I: TInput; K: Word; M: Byte; Get: TClipFn; Put: TClipPr): Boolean;
var
  P, A, B: Integer;
  C: Boolean;
begin
  Result := True;
  C := M and kmCtrl <> 0;
  P := I.Caret;
  if M and kmAlt <> 0 then Exit(False);
  A := I.Anchor; B := I.Caret;
  if A > B then begin A := I.Caret; B := I.Anchor end;
  case K of
    kkLeft: if (A <> B) and (M = 0) then P := A else if C then P := WordStep(I.Text, P, -1) else P := PrevLetter(I.Text, P);
    kkRight: if (A <> B) and (M = 0) then P := B else if C then P := WordStep(I.Text, P, 1) else P := NextLetter(I.Text, P);
    kkHome: P := 0;
    kkEnd: P := Length(I.Text);
    kkBack, kkDel:
      begin
        if A = B then
          if K = kkDel then
            if C then I.Anchor := WordStep(I.Text, P, 1) else I.Anchor := NextLetter(I.Text, P)
          else
            if C then I.Anchor := WordStep(I.Text, P, -1) else I.Anchor := PrevLetter(I.Text, P);
        InputDelSel(I);
        Exit;
      end;
  else
    if not C then Exit(False);
    case K of
      Ord('A'): begin I.Anchor := 0; I.Caret := Length(I.Text) end;
      Ord('C'), Ord('X'):
        if A <> B then
        begin
          Put(Copy(I.Text, A + 1, B - A));
          if K = Ord('X') then InputDelSel(I);
        end;
      Ord('V'): InputInsert(I, Get());
    else Exit(False);
    end;
    Exit;
  end;
  I.Caret := P;
  if M and kmShift = 0 then I.Anchor := P;
end;

{ ---- document ----------------------------------------------------------- }

const
  Box: array[$B0..$DF] of Word = (
    $2591, $2592, $2593, $2502, $2524, $2561, $2562, $2556, $2555, $2563, $2551, $2557, $255D, $255C, $255B, $2510,
    $2514, $2534, $252C, $251C, $2500, $253C, $255E, $255F, $255A, $2554, $2569, $2566, $2560, $2550, $256C, $2567,
    $2568, $2564, $2565, $2559, $2558, $2552, $2553, $256B, $256A, $2518, $250C, $2588, $2584, $258C, $2590, $2580);

function Enc3(C: Word): AnsiString;
begin
  if C < $800 then Result := Chr($C0 or (C shr 6)) + Chr($80 or (C and $3F))
  else Result := Chr($E0 or (C shr 12)) + Chr($80 or ((C shr 6) and $3F)) + Chr($80 or (C and $3F));
end;

function Recode(const S: RawByteString; E: TEnc): AnsiString;
var
  I, O: Integer;
  B: Byte;
  C: Word;
  T: AnsiString;
  Map: array[$80..$FF] of AnsiString;
begin
  for I := $80 to $FF do
  begin
    C := I;
    if E = enDos then
      case I of
        $80..$AF: C := $410 + I - $80;
        $B0..$DF: C := Box[I];
        $E0..$EF: C := $440 + I - $E0;
        $F0: C := $401; $F1: C := $451;
      else C := $B7;
      end;
    Map[I] := Enc3(C);
  end;
  SetLength(Result, Length(S) * 3);
  O := 0;
  for I := 1 to Length(S) do
  begin
    B := Ord(S[I]);
    if B < $80 then begin Inc(O); Result[O] := S[I]; Continue end;
    T := Map[B];
    Move(T[1], Result[O + 1], Length(T));
    Inc(O, Length(T));
  end;
  SetLength(Result, O);
end;

function FromUtf16(const S: RawByteString; Big: Boolean): AnsiString;
var
  I: Integer;
  C, D: LongWord;
  function U(P: Integer): LongWord;
  begin
    if P + 1 > Length(S) then Exit(0);
    if Big then U := Ord(S[P]) shl 8 or Ord(S[P + 1]) else U := Ord(S[P + 1]) shl 8 or Ord(S[P]);
  end;
begin
  Result := '';
  I := 3;
  while I < Length(S) do
  begin
    C := U(I); Inc(I, 2);
    if (C >= $D800) and (C < $DC00) then
    begin
      D := U(I); Inc(I, 2);
      C := $10000 + ((C - $D800) shl 10) + ((D - $DC00) and $3FF);
      Result := Result + Chr($F0 or (C shr 18)) + Chr($80 or ((C shr 12) and $3F)) +
                Chr($80 or ((C shr 6) and $3F)) + Chr($80 or (C and $3F));
    end
    else if C < $80 then Result := Result + Chr(C)
    else Result := Result + Enc3(C);
  end;
end;

procedure TDoc.Decode(E: TEnc);
var
  S: AnsiString;
  I, P, L: Integer;
begin
  Enc := E;
  if (Copy(Raw, 1, 2) = #$FF#$FE) or (Copy(Raw, 1, 2) = #$FE#$FF) then S := FromUtf16(Raw, Raw[1] = #$FE)
  else if E = enUtf8 then S := Raw
  else S := Recode(Raw, E);
  Bom := Copy(S, 1, 3) = #$EF#$BB#$BF;
  P := 1;
  if Bom then P := 4;
  Eol := #10;
  I := Pos(#10, S);
  if (I > 1) and (S[I - 1] = #13) then Eol := #13#10;
  Count := 0; Lines := nil;
  L := Length(S);
  I := P;
  while I <= L + 1 do
  begin
    if (I > L) or (S[I] = #10) then
    begin
      if Count > High(Lines) then SetLength(Lines, Count * 2 + 256);
      if (I <= L) and (I > P) and (S[I - 1] = #13) then Lines[Count] := Copy(S, P, I - P - 1)
      else Lines[Count] := Copy(S, P, I - P);
      Inc(Count);
      P := I + 1;
    end;
    Inc(I);
  end;
  CX := 0; CY := 0; AX := 0; AY := 0;
  U := nil; UPos := 0; SavedAt := 0;
  Inc(Rev);
end;

function TDoc.Load(const P: AnsiString; Max: Int64): Boolean;
var
  E: TEntry;
begin
  Path := P;
  Kind := KindOf(NameOf(P));
  Result := Stat(P, E, True) and LoadBytes(P, Max, Raw);
  if not Result then Exit;
  Size := E.Size;
  Time := E.Time;
  if ValidUtf8(Raw) then Decode(enUtf8) else Decode(enDos);
end;

function TDoc.IsBinary: Boolean;
var
  I, N: Integer;
begin
  if (Copy(Raw, 1, 2) = #$FF#$FE) or (Copy(Raw, 1, 2) = #$FE#$FF) then Exit(False);
  N := Length(Raw);
  if N > 8192 then N := 8192;
  for I := 1 to N do if Raw[I] = #0 then Exit(True);
  Result := False;
end;

function TDoc.EditBlock: AnsiString;
var
  I: Integer;
begin
  Result := '';
  if Size > Length(Raw) then Exit('It is too large to edit here.');
  if IsBinary then Exit('It is not a text file.');
  if (Enc <> enUtf8) or (Copy(Raw, 1, 2) = #$FF#$FE) or (Copy(Raw, 1, 2) = #$FE#$FF) then
    Exit('It is not UTF-8, and saving would change its encoding.');
  { a lone CR or mixed endings would not survive a round trip }
  for I := 0 to Count - 1 do
    if (Pos(#13, Lines[I]) > 0) then Exit('It mixes different line endings.');
  if Eol = #13#10 then
    for I := 2 to Length(Raw) do
      if (Raw[I] = #10) and (Raw[I - 1] <> #13) then Exit('It mixes different line endings.');
  if (Eol = #10) and (Pos(#13, Raw) > 0) then Exit('It mixes different line endings.');
end;

function TDoc.Stale: Boolean;
var
  E: TEntry;
begin
  Result := Stat(Path, E, True) and ((E.Time <> Time) or (E.Size <> Size));
end;

destructor TDoc.Destroy;
begin
  if (Safe <> nil) and not Modified and not Touched then Safe.Drop;
  Safe.Free;
  inherited;
end;

function TDoc.GuardIn: Integer;
begin
  Result := -1;
  if SafeDir = '' then Exit;
  if not Modified and not Touched then begin if (Safe <> nil) and Safe.Kept then Result := 0; Exit end;
  if SafeRev = Rev then Exit;
  if Safe = nil then Safe := TSafe.Create;
  Result := Safe.Rest;
end;

procedure TDoc.Guard;
begin
  if GuardIn = 0 then
    if Modified then GuardAs('text', Bytes) else Unguard;
end;

procedure TDoc.GuardAs(const What: AnsiString; const Text: RawByteString);
begin
  if Safe = nil then Safe := TSafe.Create;
  SafeRev := Rev;
  Safe.Keep(What, Path, Text);
end;

function TDoc.Guarded: Boolean;
begin
  Result := (Safe <> nil) and Safe.Kept;
end;

procedure TDoc.Touch;
begin
  Touched := True;
  SafeRev := -1;
end;

procedure TDoc.Unguard;
begin
  Touched := False;
  if Safe <> nil then Safe.Drop;
  SafeRev := -1;
end;

procedure TDoc.Restore(const S: RawByteString);
var
  D: TDoc;
  N: TStrings_;
begin
  D := TDoc.Create;
  try
    D.Raw := S;
    if ValidUtf8(S) then D.Decode(enUtf8) else D.Decode(enDos);
    N := Copy(D.Lines, 0, D.Count);
    Eol := D.Eol;
    Bom := D.Bom;
  finally
    D.Free;
  end;
  if Count = 0 then begin SetLength(Lines, 1); Lines[0] := ''; Count := 1 end;
  Replace(0, Count, N, 0, 0, False);
  SafeRev := -1;
end;

function TDoc.Bytes: RawByteString;
var
  I, N, P: Integer;
  S: RawByteString;
begin
  N := 3 * Ord(Bom) + (Count - 1) * Length(Eol);
  for I := 0 to Count - 1 do Inc(N, Length(Lines[I]));
  SetLength(S, N);
  P := 1;
  if Bom then begin S[1] := #$EF; S[2] := #$BB; S[3] := #$BF; P := 4 end;
  for I := 0 to Count - 1 do
  begin
    if Lines[I] <> '' then Move(Lines[I][1], S[P], Length(Lines[I]));
    Inc(P, Length(Lines[I]));
    if I < Count - 1 then begin Move(Eol[1], S[P], Length(Eol)); Inc(P, Length(Eol)) end;
  end;
  Result := S;
end;

function TDoc.Save: Boolean;
var
  E: TEntry;
begin
  Result := SaveBytes(Path, Bytes);
  if not Result then Exit;
  SavedAt := UPos;
  if UPos > 0 then U[UPos - 1].Typing := False;
  if Stat(Path, E, True) then begin Time := E.Time; Size := E.Size end;
  Unguard;
end;

procedure TDoc.Saved;
begin
  SavedAt := UPos;
  if UPos > 0 then U[UPos - 1].Typing := False;
  Unguard;
end;

function TDoc.Modified: Boolean;
begin
  Result := UPos <> SavedAt;
end;

procedure TDoc.Apply(L, NOld: Integer; const N: TStrings_);
var
  D, I: Integer;
begin
  D := Length(N) - NOld;
  if D > 0 then
  begin
    if Count + D > Length(Lines) then SetLength(Lines, (Count + D) * 3 div 2 + 16);
    for I := Count - 1 downto L + NOld do Lines[I + D] := Lines[I];
  end
  else if D < 0 then
    for I := L + NOld to Count - 1 do Lines[I + D] := Lines[I];
  Inc(Count, D);
  Inc(Rev);
  for I := 0 to High(N) do Lines[L + I] := N[I];
end;

{ Every edit is "these lines become those lines", which makes undo exact. }
procedure TDoc.Replace(L, NOld: Integer; const N: TStrings_; X, Y: Integer; Typing: Boolean);
var
  R: TUndo;
  I: Integer;
begin
  if Typing and (UPos > 0) and (UPos = Length(U)) and U[UPos - 1].Typing and (UPos <> SavedAt) and
     (U[UPos - 1].Line = L) and (NOld = 1) and (Length(N) = 1) and
     (U[UPos - 1].CX1 = CX) and (U[UPos - 1].CY1 = CY) then
  begin
    U[UPos - 1].New_ := Copy(N);
    U[UPos - 1].CX1 := X; U[UPos - 1].CY1 := Y;
  end
  else begin
    R.Line := L; R.NOld := NOld; R.NNew := Length(N);
    SetLength(R.Old, NOld);
    for I := 0 to NOld - 1 do R.Old[I] := Lines[L + I];
    R.New_ := Copy(N);
    R.CX0 := CX; R.CY0 := CY; R.CX1 := X; R.CY1 := Y;
    R.Typing := Typing and (Length(N) = 1) and (NOld = 1);
    if SavedAt > UPos then SavedAt := -1;          { the saved state is no longer reachable }
    SetLength(U, UPos + 1);
    U[UPos] := R;
    Inc(UPos);
  end;
  Apply(L, NOld, N);
  CX := X; CY := Y; AX := X; AY := Y;
end;

procedure TDoc.Swap(L, NOld: Integer; const N: TStrings_);
var
  All: TStrings_;
begin
  All := N;
  { a text has at least one line }
  if (N = nil) and (NOld >= Count) then begin All := nil; SetLength(All, 1) end;
  Replace(L, NOld, All, 0, Min(L, Count - NOld + Length(All) - 1), False);
end;

procedure TDoc.Undo;
begin
  if UPos = 0 then Exit;
  Dec(UPos);
  with U[UPos] do
  begin
    Apply(Line, NNew, Old);
    CX := CX0; CY := CY0; AX := CX; AY := CY;
  end;
end;

procedure TDoc.Redo;
begin
  if UPos >= Length(U) then Exit;
  with U[UPos] do
  begin
    Apply(Line, NOld, New_);
    CX := CX1; CY := CY1; AX := CX; AY := CY;
  end;
  Inc(UPos);
end;

function TDoc.HasSel: Boolean;
begin
  Result := (AX <> CX) or (AY <> CY);
end;

procedure TDoc.SelRange(out X0, Y0, X1, Y1: Integer);
begin
  if (AY < CY) or ((AY = CY) and (AX <= CX)) then
  begin X0 := AX; Y0 := AY; X1 := CX; Y1 := CY end
  else begin X0 := CX; Y0 := CY; X1 := AX; Y1 := AY end;
end;

function TDoc.SelText: AnsiString;
var
  X0, Y0, X1, Y1, I: Integer;
begin
  SelRange(X0, Y0, X1, Y1);
  if Y0 = Y1 then Exit(Copy(Lines[Y0], X0 + 1, X1 - X0));
  Result := Copy(Lines[Y0], X0 + 1, MaxInt);
  for I := Y0 + 1 to Y1 - 1 do Result := Result + LineEnding + Lines[I];
  Result := Result + LineEnding + Copy(Lines[Y1], 1, X1);
end;

procedure TDoc.Insert_(const S: AnsiString; Typing: Boolean);
var
  X0, Y0, X1, Y1, P, I, N: Integer;
  L: TStrings_;
  Tail: AnsiString;
begin
  SelRange(X0, Y0, X1, Y1);
  if HasSel then Typing := False;
  Tail := Copy(Lines[Y1], X1 + 1, MaxInt);
  L := nil; N := 0; P := 1;
  for I := 1 to Length(S) + 1 do
    if (I > Length(S)) or (S[I] = #10) then
    begin
      SetLength(L, N + 1);
      L[N] := Copy(S, P, I - P);
      if (L[N] <> '') and (L[N][Length(L[N])] = #13) then SetLength(L[N], Length(L[N]) - 1);
      Inc(N);
      P := I + 1;
    end;
  L[0] := Copy(Lines[Y0], 1, X0) + L[0];
  I := Length(L[N - 1]);
  L[N - 1] := L[N - 1] + Tail;
  Replace(Y0, Y1 - Y0 + 1, L, I, Y0 + N - 1, Typing);
end;

procedure TDoc.WrapTyped(Cols: Integer);
var
  L: AnsiString;
  X, Y, Cut_: Integer;
begin
  Y := CY; X := CX;
  L := Lines[Y];
  if (ColOf(L, Length(L)) <= Cols) or (Pos('>', L) = 1) then Exit;
  Cut_ := AtCol(L, Cols) + 1;
  if Cut_ > Length(L) then Exit;
  while (Cut_ > 1) and (L[Cut_] <> ' ') do Dec(Cut_);
  { a word that is longer than the line stays whole }
  if (Cut_ <= 1) or (Trim(Copy(L, 1, Cut_)) = '') or (Cut_ = Length(L)) then Exit;
  Move_(Cut_ - 1, Y, False);
  Move_(Cut_, Y, True);
  Insert_(#10, False);
  if X < Cut_ then Move_(X, Y, False) else Move_(X - Cut_, Y + 1, False);
end;

procedure TDoc.Change(Y: Integer; const N: TStrings_);
var
  X0, Y0, X1, Y1, I: Integer;
  Same: Boolean;

  { Where a place is after the change. Something was put in or taken away in front of a piece that stayed,
    and perhaps after it too: the place goes with the letter that it was before. }
  function Moved(X, Line: Integer): Integer;
  var
    Old, New_: AnsiString;
    At_, D, K: Integer;
  begin
    Result := X;
    if (Line < Y) or (Line > Y + High(N)) or (X = 0) then Exit;
    Old := Lines[Line]; New_ := N[Line - Y];
    At_ := 0;
    while (At_ < Length(Old)) and (At_ < Length(New_)) and (Old[At_ + 1] = New_[At_ + 1]) do Inc(At_);
    { the shorter one goes on in the longer one, D bytes later }
    K := Min(Length(Old), Length(New_)) - At_;
    D := 0;
    while (D < Abs(Length(Old) - Length(New_))) and
          not ((K = 0) or (Length(New_) > Length(Old)) and CompareMem(@Old[At_ + 1], @New_[At_ + D + 1], K) or
               (Length(New_) < Length(Old)) and CompareMem(@New_[At_ + 1], @Old[At_ + D + 1], K)) do Inc(D);
    if X >= At_ then
      if Length(New_) > Length(Old) then Result := X + D else Result := Max(At_, X - D);
    Result := Min(Result, Length(New_));
  end;

begin
  Same := True;
  for I := 0 to High(N) do if N[I] <> Lines[Y + I] then Same := False;
  if Same then Exit;
  X0 := Moved(AX, AY); Y0 := AY; X1 := Moved(CX, CY); Y1 := CY;
  Replace(Y, Length(N), N, X1, Y1, False);
  AX := X0; AY := Y0;
end;

procedure TDoc.DelSel;
begin
  if HasSel then Insert_('', False);
end;

procedure TDoc.Move_(X, Y: Integer; Keep: Boolean);
begin
  if Y < 0 then begin Y := 0; X := 0 end;
  if Y >= Count then begin Y := Count - 1; X := Length(Lines[Y]) end;
  if X < 0 then X := 0;
  if X > Length(Lines[Y]) then X := Length(Lines[Y]);
  CX := X; CY := Y;
  if not Keep then begin AX := X; AY := Y end;
end;

function TDoc.Key(K: Word; M: Byte; Page: Integer; Get: TClipFn; Put: TClipPr): Boolean;
var
  C, Sh: Boolean;
  X0, Y0, X1, Y1, I, Col: Integer;
  S: AnsiString;
  L: TStrings_;
begin
  Result := True;
  if M and kmAlt <> 0 then Exit(False);
  C := M and kmCtrl <> 0; Sh := M and kmShift <> 0;
  Col := ColOf(Lines[CY], CX);
  case K of
    kkLeft:
      if HasSel and not Sh and not C then begin SelRange(X0, Y0, X1, Y1); Move_(X0, Y0, False) end
      else if (CX = 0) and (CY > 0) then Move_(Length(Lines[CY - 1]), CY - 1, Sh)
      else if C then Move_(WordStep(Lines[CY], CX, -1), CY, Sh)
      else Move_(PrevLetter(Lines[CY], CX), CY, Sh);
    kkRight:
      if HasSel and not Sh and not C then begin SelRange(X0, Y0, X1, Y1); Move_(X1, Y1, False) end
      else if (CX = Length(Lines[CY])) and (CY < Count - 1) then Move_(0, CY + 1, Sh)
      else if C then Move_(WordStep(Lines[CY], CX, 1), CY, Sh)
      else Move_(NextLetter(Lines[CY], CX), CY, Sh);
    kkUp: if CY > 0 then Move_(AtCol(Lines[CY - 1], Col), CY - 1, Sh) else Move_(0, 0, Sh);
    kkDown: if CY < Count - 1 then Move_(AtCol(Lines[CY + 1], Col), CY + 1, Sh)
            else Move_(MaxInt, CY, Sh);
    kkPgUp: if CY > Page then Move_(AtCol(Lines[CY - Page], Col), CY - Page, Sh) else Move_(0, 0, Sh);
    kkPgDn: if CY + Page < Count then Move_(AtCol(Lines[CY + Page], Col), CY + Page, Sh)
            else Move_(MaxInt, Count - 1, Sh);
    kkHome:
      if C then Move_(0, 0, Sh)
      else begin
        { first press: start of text, second: column 0 }
        I := 0;
        while (I < Length(Lines[CY])) and (Lines[CY][I + 1] in [' ', #9]) do Inc(I);
        if CX = I then I := 0;
        Move_(I, CY, Sh);
      end;
    kkEnd: if C then Move_(MaxInt, Count - 1, Sh) else Move_(MaxInt, CY, Sh);
    kkEnter:
      begin
        SelRange(X0, Y0, X1, Y1);
        I := 0;
        while (I < X0) and (Lines[Y0][I + 1] in [' ', #9]) do Inc(I);
        Insert_(#10 + Copy(Lines[Y0], 1, I), False);
      end;
    kkBack:
      begin
        if not HasSel then
          if C then begin AX := WordStep(Lines[CY], CX, -1); if CX = 0 then Exit(True) end
          else if CX > 0 then AX := PrevLetter(Lines[CY], CX)
          else if CY > 0 then begin AY := CY - 1; AX := Length(Lines[AY]) end;
        DelSel;
      end;
    kkDel:
      if Sh then Exit(False)
      else begin
        if not HasSel then
          if CX < Length(Lines[CY]) then
            if C then AX := WordStep(Lines[CY], CX, 1) else AX := NextLetter(Lines[CY], CX)
          else if CY < Count - 1 then begin AY := CY + 1; AX := 0 end;
        DelSel;
      end;
    kkTab:
      begin
        SelRange(X0, Y0, X1, Y1);
        if (Y0 = Y1) and not Sh then begin Insert_(#9, False); Exit end;
        SetLength(L, Y1 - Y0 + 1);
        for I := Y0 to Y1 do
        begin
          S := Lines[I];
          if not Sh then begin if S <> '' then S := #9 + S end
          else if Copy(S, 1, 1) = #9 then Delete(S, 1, 1)
          else while (Copy(S, 1, 1) = ' ') and (Length(Lines[I]) - Length(S) < TabW) do Delete(S, 1, 1);
          L[I - Y0] := S;
        end;
        Replace(Y0, Y1 - Y0 + 1, L, Length(L[High(L)]), Y1, False);
        AY := Y0; AX := 0;
      end;
  else
    if not C then Exit(False);
    case K of
      Ord('A'): begin AX := 0; AY := 0; CY := Count - 1; CX := Length(Lines[CY]) end;
      Ord('C'): if HasSel then Put(SelText);
      Ord('X'): if HasSel then begin Put(SelText); DelSel end;
      Ord('V'): begin S := Get(); if S <> '' then Insert_(S, False) end;
      Ord('Z'): if Sh then Redo else Undo;
      Ord('Y'): Redo;
    else Exit(False);
    end;
  end;
end;

function TDoc.Find(const S: AnsiString; Back, FromCaret: Boolean): Boolean;
var
  N, L: AnsiString;
  I, Y, P, Q: Integer;
begin
  Result := False;
  if (S = '') or (Count = 0) then Exit;
  N := LowerU(S);
  for I := 0 to Count do
  begin
    if Back then Y := (CY - I + Count * 2) mod Count else Y := (CY + I) mod Count;
    L := LowerU(Lines[Y]);
    P := 0;
    if Back then
    begin
      Q := Pos(N, L);
      while Q > 0 do
      begin
        if (I = 0) and (Q - 1 + Length(N) >= CX) then Break;
        P := Q;
        Q := Pos(N, L, Q + 1);
      end;
    end
    else if I = 0 then P := Pos(N, L, CX + 1 - Ord(not FromCaret) * CX)
    else P := Pos(N, L);
    if P > 0 then
    begin
      AY := Y; CY := Y; AX := P - 1; CX := P - 1 + Length(N);
      Exit(True);
    end;
  end;
end;

{ ---- highlighting -------------------------------------------------------- }

const
  Words = ' and array as asm async await begin bool boolean break byte case catch char class const ' +
    'constructor continue def default destructor div do double downto elif else end enum except export ' +
    'extends extern external false file final finally float fn for foreach from func function goto if ' +
    'implementation implements import in include inherited inline int integer interface is lambda let long ' +
    'loop match mod module mut namespace new nil none not null object of operator or override package ' +
    'private procedure program property protected public pub raise record ref repeat return self set shl ' +
    'shr signed sizeof static string struct super switch template then this throw to true try type typedef ' +
    'typename union unit unsigned until use uses using var virtual void volatile where while with xor yield ' +
    'echo exit call rem goto select insert update delete create table join on fi done esac local proc ret ' +
    'mov push pop jmp cmp add sub lea segment ends endp ';

function Highlight(const S: AnsiString; Kind: TKind; const Ext: AnsiString; var InBlock: Boolean): TSpans;
var
  I, J, N, L: Integer;
  Pas, Sharp, Semi, CLike, Markup: Boolean;

  procedure Add(P, Len: Integer; T: TTok);
  begin
    if Len <= 0 then Exit;
    SetLength(Result, N + 1);
    Result[N].P := P; Result[N].L := Len; Result[N].T := T;
    Inc(N);
  end;

  function In_(const List: AnsiString): Boolean;
  begin
    In_ := Pos(' ' + Ext + ' ', List) > 0;
  end;

  { returns the position after the closing mark, or 0 when it is not on this line }
  function BlockEnd(P: Integer): Integer;
  var
    Q: Integer;
  begin
    if Pas then Q := Pos('}', S, P) else Q := Pos('*/', S, P);
    if Q = 0 then Exit(0);
    if Pas then BlockEnd := Q + 1 else BlockEnd := Q + 2;
  end;

begin
  Result := nil; N := 0;
  if Kind <> kCode then Exit;
  Pas := In_(' pas pp inc lpr dpr ');
  Sharp := In_(' py rb sh bash zsh yaml yml toml cmake mk ps1 pl conf cfg ini r jl ');
  Semi := In_(' asm nasm ini scad def ');
  Markup := In_(' html htm xml vue ');
  CLike := not (Sharp or Semi or Markup);
  L := Length(S);
  I := 1;
  if InBlock then
  begin
    J := BlockEnd(1);
    if J = 0 then begin Add(1, L, tkComment); Exit end;
    Add(1, J - 1, tkComment);
    I := J; InBlock := False;
  end;
  while I <= L do
  begin
    if (CLike and (S[I] = '/') and (Copy(S, I, 2) = '//')) or (Sharp and (S[I] = '#')) or
       (Semi and (S[I] = ';')) then
    begin Add(I, L - I + 1, tkComment); Exit end;
    if (Pas and (S[I] = '{')) or (CLike and not Pas and (Copy(S, I, 2) = '/*')) then
    begin
      J := BlockEnd(I + 1);
      if J = 0 then begin Add(I, L - I + 1, tkComment); InBlock := True; Exit end;
      Add(I, J - I, tkComment);
      I := J;
      Continue;
    end;
    if (S[I] = '''') or ((S[I] = '"') and not Pas) then
    begin
      J := I + 1;
      while (J <= L) and (S[J] <> S[I]) do
      begin
        if (S[J] = '\') and not Pas then Inc(J);
        Inc(J);
      end;
      { an apostrophe in prose or a lifetime mark is not a string }
      if J > L then begin Inc(I); Continue end;
      Add(I, J - I + 1, tkString);
      I := J + 1;
      Continue;
    end;
    if S[I] in ['a'..'z', 'A'..'Z', '_'] then
    begin
      J := I;
      while (J <= L) and (S[J] in ['a'..'z', 'A'..'Z', '_', '0'..'9']) do Inc(J);
      if Pos(' ' + LowerCase(Copy(S, I, J - I)) + ' ', Words) > 0 then Add(I, J - I, tkWord);
      I := J;
      Continue;
    end;
    if (S[I] in ['0'..'9']) or (Pas and (S[I] = '$')) then
    begin
      J := I + 1;
      while (J <= L) and (S[J] in ['0'..'9', 'a'..'f', 'A'..'F', 'x', '.', '_', 'h', 'H']) do Inc(J);
      Add(I, J - I, tkNumber);
      I := J;
      Continue;
    end;
    Inc(I);
  end;
end;

end.
