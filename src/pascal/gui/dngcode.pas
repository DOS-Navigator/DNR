{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - program text
//
//  The colours of the two editors and viewers, what is defined in a file, and
//  what encloses a place. The document engine reads the text with
//  Tree-sitter, see dngpdf.pas and tools/bundle/office/src/code.rs. Nothing
//  here waits for it: until an answer comes, a line keeps the colours it had.
//
//  Lines count from 0 and places in them in bytes, in UTF-8.
//
/////////////////////////////////////////////////////////////////////////}
unit dngcode;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngpdf, dngtext;

type
  { What is defined in a file: Depth 0 is what is in nothing else }
  TCodeDef = record Line, Depth: Integer; Kind, Name: AnsiString end;
  TCodeDefs = array of TCodeDef;

  TCode = class
  private
    Doc: TPdfDoc;
    Now: (cwNone, cwOpen, cwEdit, cwLines, cwList, cwAround);
    Name: AnsiString;
    Had: TStrings_;                      { the text as the engine has it }
    HadN, Rev_: Integer;
    Lines: array of TSpans;              { what is known of its colours }
    Fresh: array of Boolean;             { and whether that is still right }
    AskFrom: Integer;
    ListRev, AroundRev: Integer;
    WantAround, WantL, Drop: Boolean;
    Place: array[0..3] of Integer;
    Runs: Boolean;
    function  Missing(First, Visible: Integer; out A, B: Integer): Boolean;
    procedure Answer(const R: RawByteString);
    procedure Change(First, Old, New_: Integer);
    procedure Post(What: Integer; const A: array of AnsiString);
  public
    Known: Boolean;                      { the engine knows this language }
    Asked: Boolean;                      { it has said whether it does }
    Off: Boolean;                        { there is no engine, or the text is too long }
    Language, Mark, MarkEnd: AnsiString; { what begins a comment, and ends it when a line does not }
    List: TCodeDefs;
    ListOk: Boolean;                     { List is of this text }
    Around: Boolean;                     { Place is an answer to AskAround, the same when nothing is larger }
    constructor Create(const AName: AnsiString);
    destructor Destroy; override;
    { Another text, for the same engine }
    procedure Reset(const AName: AnsiString);
    { No text for now }
    procedure Rest;
    { The engine runs: an answer takes a few milliseconds }
    function  Warm: Boolean;
    { The text, with a number that is another one after each change, and the lines that are on the screen.
      True: there is something new to be seen. }
    function  Tick(const L: TStrings_; Count, Rev, First, Visible: Integer): Boolean;
    { Is there something to ask, or an answer to come? With the same as for Tick }
    function  Busy(Count, Rev, First, Visible: Integer): Boolean;
    { The colours of a line. False: nothing is known, and Highlight of dngtext.pas may do it }
    function  Colours(Line: Integer; out S: TSpans): Boolean;
    procedure WantList;
    { The next larger piece around this one. It is in Got when Around is True }
    procedure AskAround(Y0, X0, Y1, X1: Integer);
    procedure Got(out Y0, X0, Y1, X1: Integer);
    { Nobody waits for it any more }
    procedure Forget;
  end;

{ Puts Mark before every line of L, or takes it away when all of them have it }
function  Indent(const S: AnsiString): Integer;      { how many bytes of white space it begins with }
procedure ToggleComment(var L: TStrings_; const Mark, MarkEnd: AnsiString);

implementation

uses SysUtils, Math;

const
  { a program that is longer was not written by hand }
  LongestText = 6 * 1024 * 1024;

constructor TCode.Create(const AName: AnsiString);
begin
  inherited Create;
  Doc := TPdfDoc.Create;
  Reset(AName);
end;

destructor TCode.Destroy;
begin
  Doc.Free;
  inherited Destroy;
end;

procedure TCode.Reset(const AName: AnsiString);
begin
  Drop := Now <> cwNone;
  { a text on which the engine ended says nothing about the next one }
  if Doc.Gone then begin Doc.Free; Doc := TPdfDoc.Create; Drop := False; Now := cwNone end;
  Name := AName; Had := nil; HadN := -1; Rev_ := -1; ListRev := -1; AroundRev := -1;
  Lines := nil; Fresh := nil; List := nil;
  WantAround := False; WantL := False; Known := False; Asked := False; ListOk := False; Around := False;
  Language := ''; Mark := ''; MarkEnd := '';
  Off := not PdfHere;
end;

procedure TCode.Rest;
begin
  Reset('');
  Off := True;
end;

function TCode.Warm: Boolean;
begin
  Result := Runs and not Doc.Gone;
end;

{ Lines A to B - 1 of the ones on the screen are not known }
function TCode.Missing(First, Visible: Integer; out A, B: Integer): Boolean;
begin
  A := Max(First, 0); B := Min(First + Visible, HadN);
  while (A < B) and Fresh[A] do Inc(A);
  while (A < B) and Fresh[B - 1] do Dec(B);
  Result := A < B;
end;

function TCode.Busy(Count, Rev, First, Visible: Integer): Boolean;
var
  A, B: Integer;
begin
  if Now <> cwNone then Exit(True);
  if Off or (Count < 1) then Exit(False);
  if (Rev <> Rev_) or (HadN < 0) then Exit(True);
  Result := Known and (WantAround or WantL or Missing(First, Visible, A, B));
end;

procedure TCode.Post(What: Integer; const A: array of AnsiString);
begin
  case What of
    1: Now := cwOpen;
    2: Now := cwEdit;
    3: Now := cwLines;
    4: Now := cwList;
  else Now := cwAround;
  end;
  Doc.Post(pwPicture, A);
  Runs := True;
end;

{ Reads a number and goes past the blank after it }
function Number(const S: AnsiString; var P: Integer): Integer;
begin
  Result := 0;
  while (P <= Length(S)) and (S[P] in ['0'..'9']) do begin Result := Result * 10 + Ord(S[P]) - 48; Inc(P) end;
  Inc(P);
end;

procedure TCode.Answer(const R: RawByteString);
var
  P, Q, I, N: Integer;
  L: AnsiString;
  D: TCodeDef;
begin
  P := 1;
  case Now of
    cwOpen:
      begin
        Asked := True;
        while P <= Length(R) do
        begin
          L := NextLine(R, P);
          if Copy(L, 1, 9) = 'language ' then begin Language := Copy(L, 10, 99); Known := True end
          else if Copy(L, 1, 5) = 'mark ' then Mark := Copy(L, 6, 9)
          else if Copy(L, 1, 4) = 'end ' then MarkEnd := Copy(L, 5, 9);
        end;
      end;
    cwLines:
      begin
        I := AskFrom;
        while (P <= Length(R)) and (I < HadN) do
        begin
          L := NextLine(R, P);
          SetLength(Lines[I], Length(L) div 6 + 1);
          Q := 1; N := 0;
          while Q < Length(L) do
          begin
            if N > High(Lines[I]) then SetLength(Lines[I], N * 2);
            Lines[I][N].P := Number(L, Q) + 1;
            Lines[I][N].L := Number(L, Q);
            Lines[I][N].T := TTok(EnsureRange(Number(L, Q), 0, Ord(High(TTok))));
            Inc(N);
          end;
          SetLength(Lines[I], N);
          Fresh[I] := True;
          Inc(I);
        end;
      end;
    cwList:
      begin
        List := nil; N := 0;
        while P <= Length(R) do
        begin
          L := NextLine(R, P);
          Q := 1;
          D.Line := Number(L, Q); D.Depth := Number(L, Q);
          I := Pos(' ', L, Q);
          D.Kind := Copy(L, Q, I - Q); D.Name := Copy(L, I + 1, 999);
          if N > High(List) then SetLength(List, N * 2 + 32);
          List[N] := D;
          Inc(N);
        end;
        SetLength(List, N);
        ListOk := ListRev = Rev_;
      end;
    cwAround:
      begin
        Q := 1; L := NextLine(R, P);
        for I := 0 to 3 do Place[I] := Number(L, Q);
        Around := AroundRev = Rev_;
      end;
  end;
end;

{ Old lines from First became New_ ones. The rest keeps its colours, and so do these until it is known better }
procedure TCode.Change(First, Old, New_: Integer);
var
  I, N, D: Integer;
begin
  N := Length(Lines); D := New_ - Old;
  if D > 0 then
  begin
    SetLength(Lines, N + D);
    for I := N - 1 downto First + Old do Lines[I + D] := Lines[I];
    for I := First + Old to First + New_ - 1 do Lines[I] := nil;
  end
  else if D < 0 then
  begin
    for I := First + Old to N - 1 do Lines[I + D] := Lines[I];
    SetLength(Lines, N + D);
  end;
  Fresh := nil;
  SetLength(Fresh, N + D);
end;

function TCode.Tick(const L: TStrings_; Count, Rev, First, Visible: Integer): Boolean;
var
  W: TPdfWhat;
  Good: Boolean;
  R: RawByteString;
  T: AnsiString;
  A, B, I, N: Integer;

  function Same(I, J: Integer): Boolean;
  begin
    Result := (Pointer(L[I]) = Pointer(Had[J])) or (L[I] = Had[J]);
  end;

  function Join_(P, Q: Integer): AnsiString;
  var
    I, N: Integer;
  begin
    N := 0;
    for I := P to Q - 1 do Inc(N, Length(L[I]) + 1);
    SetLength(Result, N);
    N := 1;
    for I := P to Q - 1 do
    begin
      if L[I] <> '' then Move(L[I][1], Result[N], Length(L[I]));
      Inc(N, Length(L[I]));
      Result[N] := #10;
      Inc(N);
    end;
  end;

begin
  Result := False;
  while (Now <> cwNone) and Doc.Poll(W, Good, R) do
  begin
    if Drop and not Doc.Gone then begin Drop := False; Now := cwNone; Continue end;
    if Doc.Gone or not Good and (Now = cwOpen) then begin Off := True; Now := cwNone; Exit(True) end;
    if Good then
    begin
      Answer(R);
      if Now <> cwEdit then Result := True;
    end
    else
      case Now of
        cwEdit: HadN := -1;                      { it gets the whole text again }
        cwAround: Around := AroundRev = Rev_;    { nothing is around it: Place is what was asked }
        cwList: begin List := nil; ListOk := ListRev = Rev_ end;
      end;
    Now := cwNone;
  end;
  if (Now <> cwNone) or Off or (Count < 1) then Exit;
  if (Rev <> Rev_) or (HadN < 0) then
  begin
    if (HadN >= 0) and not Known then
    else if HadN < 0 then
    begin
      N := 0;
      for I := 0 to Count - 1 do begin Inc(N, Length(L[I]) + 1); if N > LongestText then begin Off := True; Exit end end;
      { the last line has no end, and the engine would see one more }
      T := Join_(0, Count); SetLength(T, Length(T) - 1);
      Post(1, ['code-open', Name, T]);
      Lines := nil; SetLength(Lines, Count);
      Fresh := nil; SetLength(Fresh, Count);
    end
    else begin
      A := 0;
      while (A < Count) and (A < HadN) and Same(A, A) do Inc(A);
      B := 0;
      while (B < Count - A) and (B < HadN - A) and Same(Count - 1 - B, HadN - 1 - B) do Inc(B);
      if (A < Count) or (A < HadN) then
      begin
        { with the line before it, when lines come or go at the end of the text }
        if (B = 0) and (A > 0) and (Count <> HadN) then Dec(A);
        T := Join_(A, Count - B);
        if B = 0 then SetLength(T, Length(T) - 1);
        Post(2, ['code-edit', IntToStr(A), IntToStr(HadN - A - B), T]);
        Change(A, HadN - A - B, Count - A - B);
      end;
    end;
    Had := Copy(L, 0, Count);
    HadN := Count; Rev_ := Rev;
    ListOk := False; Around := False;
    if Now <> cwNone then Exit;
  end;
  if not Known then Exit;
  if Missing(First, Visible, A, B) then
  begin
    AskFrom := A;
    Post(3, ['code-lines', IntToStr(A), IntToStr(B - A)]);
  end
  else if WantAround then
  begin
    WantAround := False; AroundRev := Rev_;
    Post(5, ['code-around', IntToStr(Place[0]), IntToStr(Place[1]), IntToStr(Place[2]), IntToStr(Place[3])]);
  end
  else if WantL then
  begin
    WantL := False; ListRev := Rev_;
    Post(4, ['code-list']);
  end;
end;

function TCode.Colours(Line: Integer; out S: TSpans): Boolean;
begin
  S := nil;
  Result := not Off and Known and (Line < Length(Lines));
  if Result then S := Lines[Line];
end;

procedure TCode.WantList;
begin
  WantL := not ListOk;
end;

procedure TCode.AskAround(Y0, X0, Y1, X1: Integer);
begin
  Place[0] := Y0; Place[1] := X0; Place[2] := Y1; Place[3] := X1;
  WantAround := True; Around := False;
end;

procedure TCode.Got(out Y0, X0, Y1, X1: Integer);
begin
  Y0 := Place[0]; X0 := Place[1]; Y1 := Place[2]; X1 := Place[3];
  Around := False;
end;

procedure TCode.Forget;
begin
  WantAround := False; Around := False; AroundRev := -1;
end;

function Indent(const S: AnsiString): Integer;
begin
  Result := 0;
  while (Result < Length(S)) and (S[Result + 1] in [' ', #9]) do Inc(Result);
end;

procedure ToggleComment(var L: TStrings_; const Mark, MarkEnd: AnsiString);
var
  I, N, Least: Integer;
  All: Boolean;
  S: AnsiString;
begin
  if Mark = '' then Exit;
  All := True; Least := MaxInt; N := 0;
  for I := 0 to High(L) do
    if Indent(L[I]) < Length(L[I]) then
    begin
      Inc(N);
      Least := Min(Least, Indent(L[I]));
      if not SameText(Copy(L[I], Indent(L[I]) + 1, Length(Mark)), Mark) then All := False;
    end;
  if N = 0 then Exit;
  for I := 0 to High(L) do
  begin
    S := L[I];
    if Indent(S) = Length(S) then Continue;
    if All then
    begin
      N := Indent(S) + 1;
      Delete(S, N, Length(Mark));
      if (N <= Length(S)) and (S[N] = ' ') then Delete(S, N, 1);
      if MarkEnd <> '' then
      begin
        S := TrimRight(S);
        if Copy(S, Length(S) - Length(MarkEnd) + 1, Length(MarkEnd)) = MarkEnd then SetLength(S, Length(S) - Length(MarkEnd));
        S := TrimRight(S);
      end;
    end
    else begin
      Insert(Mark + ' ', S, Least + 1);
      if MarkEnd <> '' then S := S + ' ' + MarkEnd;
    end;
    L[I] := S;
  end;
end;

end.