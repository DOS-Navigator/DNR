{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - comparing two texts
//
//  Which lines differ, which words in them, and the two files side by side.
//  What does not depend on how it is drawn: the window (dngdiffs.inc) and the
//  terminal (DIFFVIEW.PAS) show the same rows. No drawing here.
//
//  Lines are compared with the algorithm of Eugene W. Myers, "An O(ND)
//  difference algorithm and its variations", 1986, in linear space.
//
/////////////////////////////////////////////////////////////////////////}
unit dngdiff;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngtext;

type
  { NA lines from A on became NB lines from B on; counted from 0 }
  TDiffHunk = record A, NA, B, NB: Integer end;
  TDiffHunks = array of TDiffHunk;

  TPart = record P, L: Integer end;      { bytes of a line, 1-based }
  TParts = array of TPart;

  { A row of the two texts side by side. L, R: the lines, -1 where one of them has none.
    Hunk: which difference it belongs to, -1: they are the same. Skip: so many equal lines are left out here }
  TDiffRow = record L, R, Hunk, Skip: Integer end;
  TDiffRows = array of TDiffRow;

  TCompare = class
  private
    Seen: array[0..1] of Integer;        { Rev of the texts that Rows belong to }
    Trail: array of record Side, Line: Integer end;    { what was changed, for Undo }
    MadeOnly, MadeLoose: Boolean;
    procedure Fold;
  public
    Doc: array[0..1] of TDoc;
    Name: array[0..1] of AnsiString;     { said above it }
    Fixed: array[0..1] of Boolean;       { it cannot be changed, such as an older version }
    Hunks: TDiffHunks;
    Rows: TDiffRows;
    Cur, Top: Integer;                   { rows }
    Left: Integer;                       { columns }
    Side: Integer;
    Only: Boolean;                       { equal lines that are far from a difference are left out }
    Loose: Boolean;                      { spaces do not count }
    { one side may be what git has ready for the next commit: }
    PutSide: Integer;                    { -1: none is }
    Root, PutPath: AnsiString;
    constructor Create;
    destructor Destroy; override;
    { '' or why it cannot be done }
    function  Open(const A, B: AnsiString): AnsiString;
    { A text that is not a file }
    procedure SetText(ASide: Integer; const AName: AnsiString; const Text: RawByteString);
    { A file, beside such a text. '' or why it cannot be done }
    function  SetFile(ASide: Integer; const F: AnsiString): AnsiString;
    { '' or why not }
    function  Save(ASide: Integer): AnsiString;
    { Another program has changed one of the files }
    function  Stale: Boolean;
    procedure Reload;
    procedure Make;                      { after a change; does nothing when there was none }
    procedure Step(N: Integer);
    procedure GoRow(I: Integer);
    function  Here: Integer;             { the difference under the cursor, or -1 }
    function  Next_(Dir: Integer): Boolean;     { False: there are no more }
    { The difference under the cursor goes from this side to the other one. '' or why not }
    function  Take(From: Integer): AnsiString;
    procedure TakeAll(From: Integer);
    procedure Undo;
    function  Modified: Boolean;
    function  Line(ASide, Row: Integer): AnsiString;
    { The parts of a row that differ, when the two lines have something in common }
    procedure Parts(Row: Integer; out PL, PR: TParts);
  end;

var
  { Gives a text to git. '' or why it did not work. Set by dnggit }
  DiffPut: function(const Root, Path: AnsiString; const Text: RawByteString): AnsiString = nil;

function  DiffLines(const A, B: TStrings_; NA, NB: Integer; Loose: Boolean = False): TDiffHunks;
{ The bytes that differ. False: they have next to nothing in common }
function  DiffParts(const A, B: AnsiString; out PA, PB: TParts): Boolean;
{ Whether two files have the same bytes. At_: the first that differs, from 0; -1: they are the same.
  False when one cannot be read }
function  SameBytes(const A, B: AnsiString; out At_: Int64): Boolean;
{ '' when all is well }
function  DiffSelfTest: AnsiString;

implementation

uses SysUtils, Classes, Math, dngspot;

type
  TInts = array of Integer;
  TBools = array of Boolean;

function T(const En, Ru: AnsiString): AnsiString;
begin
  if SpotRu then Result := Ru else Result := En;
end;

{ ---- the algorithm ------------------------------------------------------ }

type
  TMyers = object
    A, B: TInts;
    DA, DB: TBools;                      { these are not in the other one }
    F, R: TInts;                         { how far each diagonal has come, from both ends }
    procedure Run(ANA, ANB: Integer);
    procedure Middle(A0, A1, B0, B1: Integer; out X, Y: Integer);
    procedure Part(A0, A1, B0, B1: Integer);
  end;

{ A place on a shortest way from one end to the other. Both pieces differ in their first and their last line }
procedure TMyers.Middle(A0, A1, B0, B1: Integer; out X, Y: Integer);
var
  N, M, Off, D, K, Delta, Most, I, J, Best: Integer;
  Odd_: Boolean;
begin
  N := A1 - A0; M := B1 - B0;
  Delta := N - M;
  Odd_ := Odd(Delta);
  Off := M + 1;                          { the diagonals go from -M to N }
  Most := (N + M + 1) div 2;
  F[Off + 1] := 0; R[Off + 1] := 0;
  if Off - 1 >= 0 then begin F[Off - 1] := 0; R[Off - 1] := 0 end;
  for D := 0 to Most do
  begin
    K := -D;
    while K < -M do Inc(K, 2);
    while K <= Min(D, N) do
    begin
      if (K = -D) or (K <> D) and (K > -M) and (K < N) and (F[Off + K - 1] < F[Off + K + 1]) or (K = -M) then I := F[Off + K + 1] else I := F[Off + K - 1] + 1;
      if D = 0 then I := 0;
      J := I - K;
      while (I < N) and (J < M) and (A[A0 + I] = B[B0 + J]) do begin Inc(I); Inc(J) end;
      F[Off + K] := I;
      if Odd_ and (Delta - K >= -(D - 1)) and (Delta - K <= D - 1) and (Delta - K >= -M) and (Delta - K <= N) then
        if I + R[Off + Delta - K] >= N then begin X := I; Y := J; Exit end;
      Inc(K, 2);
    end;
    K := -D;
    while K < -M do Inc(K, 2);
    while K <= Min(D, N) do
    begin
      if (K = -D) or (K <> D) and (K > -M) and (K < N) and (R[Off + K - 1] < R[Off + K + 1]) or (K = -M) then I := R[Off + K + 1] else I := R[Off + K - 1] + 1;
      if D = 0 then I := 0;
      J := I - K;
      while (I < N) and (J < M) and (A[A1 - 1 - I] = B[B1 - 1 - J]) do begin Inc(I); Inc(J) end;
      R[Off + K] := I;
      if not Odd_ and (Delta - K >= -D) and (Delta - K <= D) and (Delta - K >= -M) and (Delta - K <= N) then
        if I + F[Off + Delta - K] >= N then begin X := N - I; Y := M - J; Exit end;
      Inc(K, 2);
    end;
    { two texts that have little in common: a good way is enough }
    if D >= 1200 then
    begin
      Best := -1; X := N div 2; Y := M div 2;
      K := -D;
      while K < -M do Inc(K, 2);
      while K <= Min(D, N) do
      begin
        I := Min(F[Off + K], N); J := I - K;
        if (J >= 0) and (J <= M) and (I + J > Best) and (I + J < N + M) then begin Best := I + J; X := I; Y := J end;
        Inc(K, 2);
      end;
      if X + Y = 0 then begin X := (N + 1) div 2; Y := M div 2 end;
      Exit;
    end;
  end;
  { not reached }
  X := N; Y := 0;
end;

procedure TMyers.Part(A0, A1, B0, B1: Integer);
var
  X, Y, I: Integer;
begin
  while True do
  begin
    while (A0 < A1) and (B0 < B1) and (A[A0] = B[B0]) do begin Inc(A0); Inc(B0) end;
    while (A0 < A1) and (B0 < B1) and (A[A1 - 1] = B[B1 - 1]) do begin Dec(A1); Dec(B1) end;
    if (A0 = A1) or (B0 = B1) then
    begin
      for I := A0 to A1 - 1 do DA[I] := True;
      for I := B0 to B1 - 1 do DB[I] := True;
      Exit;
    end;
    Middle(A0, A1, B0, B1, X, Y);
    { no way through: all of it differs }
    if (X + Y <= 0) or (X + Y >= A1 - A0 + B1 - B0) then
    begin
      for I := A0 to A1 - 1 do DA[I] := True;
      for I := B0 to B1 - 1 do DB[I] := True;
      Exit;
    end;
    Part(A0, A0 + X, B0, B0 + Y);
    Inc(A0, X); Inc(B0, Y);
  end;
end;

procedure TMyers.Run(ANA, ANB: Integer);
begin
  DA := nil; DB := nil; F := nil; R := nil;
  SetLength(DA, ANA); SetLength(DB, ANB);
  SetLength(F, ANA + ANB + 4); SetLength(R, ANA + ANB + 4);
  Part(0, ANA, 0, ANB);
end;

{ What stands for a line: two that are the same have the same number }
type
  TNumbers = object
    Heads, Links: TInts;
    Keys: TStrings_;
    N: Integer;
    procedure Init(Many: Integer);
    function  Of_(const S: AnsiString): Integer;
  end;

procedure TNumbers.Init(Many: Integer);
var
  I, Size: Integer;
begin
  Size := 64;
  while Size < Many * 2 do Size := Size * 2;
  SetLength(Heads, Size);
  for I := 0 to High(Heads) do Heads[I] := -1;
  SetLength(Keys, Many); SetLength(Links, Many);
  N := 0;
end;

{$PUSH}{$Q-}{$R-}
function TNumbers.Of_(const S: AnsiString): Integer;
var
  H: LongWord;
  I: Integer;
begin
  H := 2166136261;
  for I := 1 to Length(S) do H := (H xor Ord(S[I])) * 16777619;
  H := H xor (H shr 15);
  I := H and LongWord(High(Heads));
  Result := Heads[I];
  while Result >= 0 do
  begin
    if Keys[Result] = S then Exit;
    Result := Links[Result];
  end;
  Result := N; Inc(N);
  Keys[Result] := S;
  Links[Result] := Heads[I];
  Heads[I] := Result;
end;
{$POP}

{ Without the spaces at its ends, and one for many }
function Squeezed(const S: AnsiString): AnsiString;
var
  I, N: Integer;
begin
  SetLength(Result, Length(S));
  N := 0;
  for I := 1 to Length(S) do
    if S[I] > ' ' then begin Inc(N); Result[N] := S[I] end
    else if (N > 0) and (Result[N] <> ' ') then begin Inc(N); Result[N] := ' ' end;
  if (N > 0) and (Result[N] = ' ') then Dec(N);
  SetLength(Result, N);
end;

{ A block that was put in or taken away can often be moved up and down without a difference. People like to see
  it end with an empty line, or as far down as it goes }
procedure Slide(const V: TInts; var D: TBools; const Other: TBools);
var
  I, J, N, S, E: Integer;
begin
  N := Length(V);
  I := 0; J := 0;
  while I < N do
  begin
    { J: the line of the other text that is beside line I }
    if not D[I] then begin Inc(I); while (J < Length(Other)) and Other[J] do Inc(J); Inc(J); Continue end;
    S := I; E := I;
    while (E < N) and D[E] do Inc(E);
    if (J < Length(Other)) and Other[J] then begin I := E; Continue end;
    { only here: down, as long as the line after it is its first one, and does not touch another one }
    while (E < N) and not D[E] and (V[E] = V[S]) and not ((J + 1 < Length(Other)) and Other[J + 1]) do
    begin
      D[S] := False; D[E] := True;
      Inc(S); Inc(E); Inc(J);
      while (E < N) and D[E] do Inc(E);
    end;
    I := E;
  end;
end;

function DiffLines(const A, B: TStrings_; NA, NB: Integer; Loose: Boolean): TDiffHunks;
var
  M: TMyers;
  K: TNumbers;
  I, J, N: Integer;
begin
  Result := nil;
  K.Init(NA + NB + 1);
  SetLength(M.A, NA); SetLength(M.B, NB);
  for I := 0 to NA - 1 do if Loose then M.A[I] := K.Of_(Squeezed(A[I])) else M.A[I] := K.Of_(A[I]);
  for I := 0 to NB - 1 do if Loose then M.B[I] := K.Of_(Squeezed(B[I])) else M.B[I] := K.Of_(B[I]);
  M.Run(NA, NB);
  Slide(M.A, M.DA, M.DB);
  Slide(M.B, M.DB, M.DA);
  I := 0; J := 0; N := 0;
  while (I < NA) or (J < NB) do
  begin
    if (I < NA) and M.DA[I] or (J < NB) and M.DB[J] then
    begin
      if N > High(Result) then SetLength(Result, N * 2 + 16);
      Result[N].A := I; Result[N].B := J;
      while (I < NA) and M.DA[I] do Inc(I);
      while (J < NB) and M.DB[J] do Inc(J);
      Result[N].NA := I - Result[N].A; Result[N].NB := J - Result[N].B;
      Inc(N);
    end
    else begin Inc(I); Inc(J) end;
  end;
  SetLength(Result, N);
end;

{ Words, runs of spaces, and all else letter by letter }
function Pieces(const S: AnsiString; out At_: TInts): Integer;
var
  I, E: Integer;

  function Kind(C: Char): Integer;
  begin
    case C of
      'a'..'z', 'A'..'Z', '0'..'9', '_', #$80..#$FF: Result := 1;
      ' ', #9: Result := 2;
    else Result := 0;
    end;
  end;

begin
  SetLength(At_, Length(S) + 1);
  Result := 0;
  I := 1;
  while I <= Length(S) do
  begin
    At_[Result] := I; Inc(Result);
    E := I + 1;
    if Kind(S[I]) > 0 then while (E <= Length(S)) and (Kind(S[E]) = Kind(S[I])) do Inc(E);
    I := E;
  end;
  At_[Result] := Length(S) + 1;
end;

function DiffParts(const A, B: AnsiString; out PA, PB: TParts): Boolean;
var
  XA, XB: TInts;
  M: TMyers;
  K: TNumbers;
  I, NA, NB, Same: Integer;

  procedure Collect(const S: AnsiString; const X: TInts; N: Integer; const D: TBools; out P: TParts);
  var
    I, C: Integer;
  begin
    P := nil; C := 0;
    for I := 0 to N - 1 do
      if D[I] then
      begin
        { a space between two words that differ belongs to them }
        if (C > 0) and ((P[C - 1].P + P[C - 1].L = X[I]) or (Trim(Copy(S, P[C - 1].P + P[C - 1].L, X[I] - P[C - 1].P - P[C - 1].L)) = '')) then
          P[C - 1].L := X[I + 1] - P[C - 1].P
        else begin
          SetLength(P, C + 1);
          P[C].P := X[I]; P[C].L := X[I + 1] - X[I];
          Inc(C);
        end;
      end;
  end;

begin
  PA := nil; PB := nil;
  if (Length(A) > 4000) or (Length(B) > 4000) then Exit(False);
  NA := Pieces(A, XA); NB := Pieces(B, XB);
  K.Init(NA + NB + 1);
  SetLength(M.A, NA); SetLength(M.B, NB);
  for I := 0 to NA - 1 do M.A[I] := K.Of_(Copy(A, XA[I], XA[I + 1] - XA[I]));
  for I := 0 to NB - 1 do M.B[I] := K.Of_(Copy(B, XB[I], XB[I + 1] - XB[I]));
  M.Run(NA, NB);
  Same := 0;
  for I := 0 to NA - 1 do if not M.DA[I] and (A[XA[I]] > ' ') then Inc(Same, XA[I + 1] - XA[I]);
  Result := Same * 3 >= Min(Length(Trim(A)), Length(Trim(B)));
  if not Result then Exit;
  Collect(A, XA, NA, M.DA, PA);
  Collect(B, XB, NB, M.DB, PB);
end;

function SameBytes(const A, B: AnsiString; out At_: Int64): Boolean;
var
  F, G: TFileStream;
  X, Y: array of Byte;
  N, K, I: Integer;
  P: Int64;
begin
  At_ := -1;
  Result := False;
  F := nil; G := nil;
  try
    try
      F := TFileStream.Create(A, fmOpenRead or fmShareDenyNone);
      G := TFileStream.Create(B, fmOpenRead or fmShareDenyNone);
      SetLength(X, 1 shl 18); SetLength(Y, 1 shl 18);
      P := 0;
      repeat
        N := F.Read(X[0], Length(X));
        K := 0;
        while K < Length(Y) do begin I := G.Read(Y[K], Length(Y) - K); if I <= 0 then Break; Inc(K, I) end;
        while N < Length(X) do begin I := F.Read(X[N], Length(X) - N); if I <= 0 then Break; Inc(N, I) end;
        if (N <> K) or (CompareByte(X[0], Y[0], N) <> 0) then
        begin
          I := 0;
          while (I < Min(N, K)) and (X[I] = Y[I]) do Inc(I);
          At_ := P + I;
          Exit(True);
        end;
        Inc(P, N);
      until N = 0;
      Result := True;
    except
      Result := False;
    end;
  finally
    F.Free; G.Free;
  end;
end;

{ ---- two texts side by side --------------------------------------------- }

const
  Around = 3;                            { equal lines that are shown beside a difference }

constructor TCompare.Create;
begin
  inherited Create;
  Doc[0] := TDoc.Create; Doc[1] := TDoc.Create;
  Seen[0] := -1; Seen[1] := -1;
  PutSide := -1;
end;

destructor TCompare.Destroy;
begin
  Doc[0].Free; Doc[1].Free;
  inherited Destroy;
end;

function TCompare.Open(const A, B: AnsiString): AnsiString;
const
  Most = 32 shl 20;
var
  I: Integer;
  P: Int64;
  F: array[0..1] of AnsiString;
begin
  Result := '';
  F[0] := A; F[1] := B;
  for I := 0 to 1 do
  begin
    if not Doc[I].Load(F[I], Most) then Exit(NameOf(F[I]) + T(' cannot be read.', ' не читается.'));
    Name[I] := F[I];
  end;
  for I := 0 to 1 do
    if Doc[I].IsBinary or (Doc[I].Size > Most) then
    begin
      { no lines to be compared, but whether they are the same can be said }
      if not SameBytes(A, B, P) then Exit(T('They cannot be read.', 'Их нельзя прочитать.'));
      if P < 0 then Exit(T('They are the same, byte by byte.', 'Они совпадают до последнего байта.'));
      if P = Min(Doc[0].Size, Doc[1].Size) then
        Exit(T('One is the beginning of the other one. They have ', 'Один - начало другого. Их размеры: ') + HumanSize(Doc[0].Size) + T(' and ', ' и ') + HumanSize(Doc[1].Size) + '.');
      Exit(T('They are no texts, and differ from byte ', 'Это не тексты; они различаются с байта ') + IntToStr(P) + '.');
    end;
  { what the editor would not change is not changed here }
  for I := 0 to 1 do Fixed[I] := Doc[I].EditBlock <> '';
  Seen[0] := -1;
  Make;
  if Hunks <> nil then begin Cur := -1; Next_(1) end;
end;

procedure TCompare.SetText(ASide: Integer; const AName: AnsiString; const Text: RawByteString);
begin
  Name[ASide] := AName;
  Doc[ASide].Path := AName;
  Doc[ASide].Kind := KindOf(NameOf(AName));
  Doc[ASide].Raw := Text;
  Doc[ASide].Size := Length(Text);
  if ValidUtf8(Text) then Doc[ASide].Decode(enUtf8) else Doc[ASide].Decode(enDos);
  Fixed[ASide] := True;
  Seen[0] := -1;
end;

function TCompare.SetFile(ASide: Integer; const F: AnsiString): AnsiString;
begin
  Result := '';
  if not Doc[ASide].Load(F, 32 shl 20) then Exit(NameOf(F) + T(' cannot be read.', ' не читается.'));
  Name[ASide] := F;
  Fixed[ASide] := Doc[ASide].EditBlock <> '';
  Seen[0] := -1;
end;

function TCompare.Save(ASide: Integer): AnsiString;
begin
  Result := '';
  if not Doc[ASide].Modified then Exit;
  if ASide = PutSide then
  begin
    if DiffPut = nil then Exit('?');
    Result := DiffPut(Root, PutPath, Doc[ASide].Bytes);
    if Result = '' then Doc[ASide].Saved;
  end
  else if not Doc[ASide].Save then Result := NameOf(Name[ASide]) + T(' cannot be saved: ', ' не сохраняется: ') + LastErr;
end;

function TCompare.Stale: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to 1 do if (Doc[I].Time <> 0) and Doc[I].Stale then Result := True;
end;

procedure TCompare.Reload;
var
  I: Integer;
begin
  for I := 0 to 1 do if (Doc[I].Time <> 0) and Doc[I].Stale and not Doc[I].Modified then SetFile(I, Doc[I].Path);
  { what could be undone is not there any more }
  Trail := nil;
  Make;
end;

procedure TCompare.Make;
var
  I, H, K, N, L, R: Integer;
  Row: TDiffRow;

  procedure Put(AL, AR, AH: Integer);
  begin
    if N > High(Rows) then SetLength(Rows, N * 2 + 64);
    Row.L := AL; Row.R := AR; Row.Hunk := AH; Row.Skip := 0;
    Rows[N] := Row;
    Inc(N);
  end;

begin
  if (Seen[0] = Doc[0].Rev) and (Seen[1] = Doc[1].Rev) and (MadeOnly = Only) and (MadeLoose = Loose) then Exit;
  { the line that one is at }
  L := -1; R := -1;
  if (Cur >= 0) and (Cur <= High(Rows)) then begin L := Rows[Cur].L; R := Rows[Cur].R end;
  Seen[0] := Doc[0].Rev; Seen[1] := Doc[1].Rev;
  MadeOnly := Only; MadeLoose := Loose;
  Hunks := DiffLines(Doc[0].Lines, Doc[1].Lines, Doc[0].Count, Doc[1].Count, Loose);
  Rows := nil; N := 0;
  I := 0; K := 0;
  for H := 0 to High(Hunks) do
    with Hunks[H] do
    begin
      while I < A do begin Put(I, K, -1); Inc(I); Inc(K) end;
      while (I < A + NA) or (K < B + NB) do
      begin
        if (I < A + NA) and (K < B + NB) then Put(I, K, H) else if I < A + NA then Put(I, -1, H) else Put(-1, K, H);
        if I < A + NA then Inc(I);
        if K < B + NB then Inc(K);
      end;
    end;
  while I < Doc[0].Count do begin Put(I, K, -1); Inc(I); Inc(K) end;
  SetLength(Rows, N);
  if Only then Fold;
  if (L >= 0) or (R >= 0) then
    for I := 0 to High(Rows) do
      if (Rows[I].Skip = 0) and ((L >= 0) and (Rows[I].L >= L) or (L < 0) and (Rows[I].R >= R)) then begin Cur := I; Break end;
  GoRow(Cur);
end;

procedure TCompare.Fold;
var
  I, N, E: Integer;
  Keep: TBools;
begin
  SetLength(Keep, Length(Rows));
  E := -Around - 1;
  for I := 0 to High(Rows) do begin if Rows[I].Hunk >= 0 then E := I; Keep[I] := I - E <= Around end;
  E := MaxInt - 100;
  for I := High(Rows) downto 0 do begin if Rows[I].Hunk >= 0 then E := I; if E - I <= Around then Keep[I] := True end;
  N := 0; I := 0;
  while I <= High(Rows) do
  begin
    if Keep[I] then begin Rows[N] := Rows[I]; Inc(N); Inc(I); Continue end;
    E := I;
    while (E <= High(Rows)) and not Keep[E] do Inc(E);
    Rows[N].L := -1; Rows[N].R := -1; Rows[N].Hunk := -1; Rows[N].Skip := E - I;
    { one line is not worth it }
    if E - I = 1 then Rows[N] := Rows[I];
    Inc(N);
    I := E;
  end;
  SetLength(Rows, N);
end;

procedure TCompare.GoRow(I: Integer);
begin
  if I > High(Rows) then I := High(Rows);
  if I < 0 then I := 0;
  Cur := I;
end;

procedure TCompare.Step(N: Integer);
begin
  GoRow(Cur + N);
end;

function TCompare.Here: Integer;
begin
  Result := -1;
  if (Cur >= 0) and (Cur <= High(Rows)) then Result := Rows[Cur].Hunk;
end;

function TCompare.Next_(Dir: Integer): Boolean;
var
  I, H: Integer;
begin
  I := Cur; H := -1;
  if (I >= 0) and (I <= High(Rows)) then H := Rows[I].Hunk;
  repeat Inc(I, Dir) until (I < 0) or (I > High(Rows)) or (Rows[I].Hunk >= 0) and (Rows[I].Hunk <> H);
  Result := (I >= 0) and (I <= High(Rows));
  if not Result then Exit;
  { its first row }
  while (I > 0) and (Rows[I - 1].Hunk = Rows[I].Hunk) do Dec(I);
  Cur := I;
end;

function TCompare.Take(From: Integer): AnsiString;
var
  H, I, At_, Old: Integer;
  L: TStrings_;
begin
  H := Here;
  if H < 0 then Exit(T('There is no difference here.', 'Здесь нет различия.'));
  if Fixed[1 - From] then
  begin
    if Doc[1 - From].Raw <> '' then Result := Doc[1 - From].EditBlock else Result := '';
    if Result = '' then Result := T('This side cannot be changed.', 'Эту сторону нельзя изменить.');
    Exit;
  end;
  Result := '';
  L := nil;
  with Hunks[H] do
    if From = 0 then
    begin
      SetLength(L, NA);
      for I := 0 to NA - 1 do L[I] := Doc[0].Lines[A + I];
      At_ := B; Old := NB;
    end
    else begin
      SetLength(L, NB);
      for I := 0 to NB - 1 do L[I] := Doc[1].Lines[B + I];
      At_ := A; Old := NA;
    end;
  Doc[1 - From].Swap(At_, Old, L);
  SetLength(Trail, Length(Trail) + 1);
  Trail[High(Trail)].Side := 1 - From; Trail[High(Trail)].Line := At_;
  I := Cur;
  Make;
  { it is equal now, so the next one is what one wants }
  GoRow(I);
  if Here < 0 then Next_(1);
end;

procedure TCompare.TakeAll(From: Integer);
begin
  if Hunks = nil then Exit;
  Cur := -1; Next_(1);
  while (Hunks <> nil) and (Here >= 0) and (Take(From) = '') do
    if Here < 0 then begin Cur := -1; if not Next_(1) then Break end;
end;

procedure TCompare.Undo;
var
  N, L, I: Integer;
begin
  if Trail = nil then Exit;
  N := Trail[High(Trail)].Side; L := Trail[High(Trail)].Line;
  SetLength(Trail, Length(Trail) - 1);
  Doc[N].Undo;
  Make;
  { that it is there again is what one wants to see }
  for I := 0 to High(Rows) do
    if Rows[I].Hunk >= 0 then
      if (N = 0) and (Hunks[Rows[I].Hunk].A = L) or (N = 1) and (Hunks[Rows[I].Hunk].B = L) then begin Cur := I; Exit end;
  if (Here < 0) and not Next_(1) then Next_(-1);
end;

function TCompare.Modified: Boolean;
begin
  Result := Doc[0].Modified or Doc[1].Modified;
end;

function TCompare.Line(ASide, Row: Integer): AnsiString;
var
  I: Integer;
begin
  Result := '';
  if (Row < 0) or (Row > High(Rows)) then Exit;
  if ASide = 0 then I := Rows[Row].L else I := Rows[Row].R;
  if I >= 0 then Result := Doc[ASide].Lines[I];
end;

procedure TCompare.Parts(Row: Integer; out PL, PR: TParts);
begin
  PL := nil; PR := nil;
  with Rows[Row] do
    if (Hunk >= 0) and (L >= 0) and (R >= 0) then DiffParts(Doc[0].Lines[L], Doc[1].Lines[R], PL, PR);
end;

{ ---- the test ----------------------------------------------------------- }

function DiffSelfTest: AnsiString;
var
  Round_, I, K, N: Integer;
  A, B: TStrings_;
  H: TDiffHunks;
  PA, PB: TParts;
  Seed: LongWord;

  function Dice(Many: Integer): Integer;
  begin
    {$PUSH}{$Q-}{$R-}Seed := Seed * 1103515245 + 12345;{$POP}
    Result := (Seed shr 16) mod LongWord(Many);
  end;

  { A with the differences is B, and what is left is equal }
  function Good: Boolean;
  var
    I, X, Y: Integer;
  begin
    X := 0; Y := 0;
    for I := 0 to High(H) do
    begin
      while X < H[I].A do begin if (Y > High(B)) or (A[X] <> B[Y]) then Exit(False); Inc(X); Inc(Y) end;
      if (Y <> H[I].B) or (H[I].NA + H[I].NB = 0) then Exit(False);
      Inc(X, H[I].NA); Inc(Y, H[I].NB);
    end;
    while X <= High(A) do begin if (Y > High(B)) or (A[X] <> B[Y]) then Exit(False); Inc(X); Inc(Y) end;
    Result := Y = Length(B);
  end;

  function Common: Integer;
  var
    V: array of array of Integer;
    X, Y: Integer;
  begin
    SetLength(V, Length(A) + 1, Length(B) + 1);
    for X := Length(A) - 1 downto 0 do
      for Y := Length(B) - 1 downto 0 do
        if A[X] = B[Y] then V[X, Y] := V[X + 1, Y + 1] + 1 else V[X, Y] := Max(V[X + 1, Y], V[X, Y + 1]);
    Result := V[0, 0];
  end;

begin
  Result := '';
  Seed := 7;
  for Round_ := 1 to 1500 do
  begin
    K := 1 + Dice(6);
    A := nil; B := nil;
    SetLength(A, Dice(14)); SetLength(B, Dice(14));
    for I := 0 to High(A) do A[I] := Chr(97 + Dice(K));
    for I := 0 to High(B) do B[I] := Chr(97 + Dice(K));
    H := DiffLines(A, B, Length(A), Length(B));
    if not Good then Exit('diff: round ' + IntToStr(Round_));
    N := Length(A);
    for I := 0 to High(H) do Dec(N, H[I].NA);
    if N <> Common then Exit('diff: not the shortest, round ' + IntToStr(Round_));
  end;
  { large, with nothing in common, must not take long }
  SetLength(A, 20000); SetLength(B, 20000);
  for I := 0 to High(A) do begin A[I] := IntToStr(I * 2 mod 7777); B[I] := IntToStr(I * 3 mod 9999 + Dice(5)) end;
  H := DiffLines(A, B, Length(A), Length(B));
  if not Good then Exit('diff: large');
  if not DiffParts('The quick brown fox', 'The slow brown dog', PA, PB) or (Length(PA) <> 2) or (PA[0].P <> 5) or (PA[0].L <> 5) or (PB[1].P <> 16) then
    Exit('diff: words');
  if DiffParts('alpha beta', '12345 67890', PA, PB) then Exit('diff: strangers');
end;

end.
