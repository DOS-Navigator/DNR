{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - PDF and Office documents, and the engine
//
//  PDFium is linked into dn (tools/bundle/pdf.py, tools/bundle/pdfium). To show
//  a document dn starts itself with PdfArg, and that second process answers
//  requests over its standard input and output. A damaged or hostile file can
//  only end that process. The requests are described in
//  tools/bundle/pdfium/dnrpdf.cc.
//
//  fd, ExifTool, ELinks, Himalaya and the tags are in the same library. With
//  ToolArg and a name dn becomes that program, so that none has to be written
//  to a disk, see tools/bundle/office/src/tools.rs.
//
//  The same engine makes pages of Word and PowerPoint files, which are read
//  like a PDF then but cannot be changed. An Excel file has no pages: Sheets
//  is not 0, and dngsheet.pas does the rest.
//
//  TPdfDoc is the side that asks. Both interfaces use it. Pages count from 1,
//  distances are points (1/72 inch) from the top left corner of a page.
//
/////////////////////////////////////////////////////////////////////////}
unit dngpdf;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs, dngtool;

const
  PdfArg = '--pdf-engine';               { dn starts itself with this }
  ToolArg = '--tool';                    { or with this, the name of a tool and its arguments }

type
  TPdfBox = record X0, Y0, X1, Y1: Single end;
  TPdfBoxes = array of TPdfBox;
  TPdfLink = record R: TPdfBox; Page: Integer; Y: Single; Url: AnsiString end;   { Page 0: to Url }
  TPdfLinks = array of TPdfLink;
  TPdfHead = record Level, Page: Integer; Title, Note: AnsiString end;
  TPdfHeads = array of TPdfHead;
  TPdfSize = record W, H: Single end;
  TPages = array of Integer;
  TDocKind = (dkOther, dkPdf, dkText, dkSheets, dkSlides);

  { What a request is about, given back with its answer }
  TPdfWhat = (pwNone, pwOpen, pwRender, pwThumb, pwText, pwLinks, pwFind, pwSelect, pwPicture);

  TPdfDoc = class
  private
    Pr: TProc;
    Sent: Boolean;                       { an answer is on its way }
    What: TPdfWhat;
    Came: Integer;                       { it is here already: Ask had to wait for it }
    CameOk: Boolean;
    CameText: RawByteString;
    Slow: QWord;
    function  Send(const A: array of AnsiString): Boolean;
    procedure State(const R: RawByteString);
    function  Changed(const A: array of AnsiString): Boolean;
  public
    Path, Title: AnsiString;             { Path '' = it was never saved }
    Time: TDateTime; Size: Int64;        { of the file, when it was read or written }
    Pages: Integer;
    Sizes: array of TPdfSize;            { from 0 }
    Sheets: Integer;                     { of a workbook, which has no pages }
    Office: Boolean;                     { the pages were made of an Office file }
    NeedPass, Signed, MayEdit, CanUndo, CanRedo, Modified: Boolean;
    Rev: Integer;                        { counts the changes: pictures of an older one are wrong }
    Err: AnsiString;                     { why something failed, one sentence without its full stop }
    Gone: Boolean;                       { the engine has ended }
    destructor Destroy; override;

    { Asks for something that may take a while. Only one at a time: see Idle. }
    procedure Post(AWhat: TPdfWhat; const A: array of AnsiString);
    function  Idle: Boolean;
    { True when an answer is there. pwOpen has been dealt with, look at NeedPass. }
    function  Poll(out AWhat: TPdfWhat; out Good: Boolean; out R: RawByteString; Ms: LongInt = 0): Boolean;
    { Asks and waits }
    function  Ask(const A: array of AnsiString; out R: RawByteString): Boolean;

    procedure Open(const APath: AnsiString);
    function  OpenNew_: Boolean;
    function  Pass(const S: AnsiString): Boolean;
    function  Outline: TPdfHeads;

    function  Order(const L: TPages): Boolean;          { keeps these, in this order }
    function  Rotate(const L: TPages; Degrees: Integer): Boolean;
    function  Insert(At_: Integer; const F, Password: AnsiString): Boolean;
    function  Undo(Again: Boolean): Boolean;
    function  Save(const F: AnsiString): Boolean;       { the old file stays until the new one is complete }
    function  Extract(const L: TPages; const F: AnsiString): Boolean;
    function  Stale: Boolean;                           { another program changed the file }
  end;

{ Is the engine in this binary? }
function  PdfHere: Boolean;
{ What the second process does. Returns only when there is no engine. }
procedure PdfEngine;
procedure ToolEngine(const A: TStrings_);
{ Of everything in the engine }
function  PdfLicence: RawByteString;

{ A name as the C library of the engine can open it }
function  Plain_(const F: AnsiString): AnsiString;
function  IsPdf(const Path: AnsiString): Boolean;
{ What the name of a file says about it }
function  DocKind(const Path: AnsiString): TDocKind;
{ Everything that the engine can show: PDF, Word, Excel and PowerPoint }
function  IsPaper(const Path: AnsiString): Boolean;
function  IsOffice(const Path: AnsiString): Boolean;
{ A PDF, or a picture that can become a page of one }
function  IsPdfPart(const Path: AnsiString): Boolean;

{ "1,4,7-9" }
function  PageList(const L: TPages): AnsiString;
{ The same as people type it, with spaces and "-3" and "7-" allowed; '' or what is wrong with it }
function  ReadPages(const S: AnsiString; Count: Integer; out L: TPages): AnsiString;
function  ParseLinks(const R: RawByteString): TPdfLinks;
{ "x0 y0 x1 y1" in each line, from the byte P on, Most at most }
function  ParseBoxes(const R: RawByteString; var P: Integer; Most: Integer): TPdfBoxes;
{ One line from the byte P on }
function  NextLine(const R: RawByteString; var P: Integer): AnsiString;
{ Is this link one that leads to the web? Everything else a PDF may name is not followed. }
function  PdfMayGo(const Url: AnsiString): Boolean;

var
  { Words in what the engine makes of an Office file: for a picture in text, and above the notes of a slide }
  WordPicture: AnsiString = 'Picture';
  WordNotes: AnsiString = 'Notes';

implementation

uses
  SysUtils, Math{$IFDEF DN_PDF}, dngfont{$ENDIF};

const
  NoAnswer = 'the PDF reader stopped. The file may be damaged';

{ ===== the engine ======================================================= }

{$IFDEF DN_PDF}
{$LINKLIB dnrpdf, static}
{$IFDEF FREEBSD}
  { the library was made without the C library of the system, which has one to link }
  {$LINKLIB pthread, static}
  {$LINKLIB m, static}
  {$LINKLIB c, static}
{$ENDIF}

procedure dnr_tool_set(Name: PChar; Count: PtrUInt; Values: PPChar); cdecl; external name 'dnr_tool_set';
function dnr_pdf_licence: PChar; cdecl; external name 'dnr_pdf_licence';
procedure dnr_office_font(Which: PtrUInt; Data: Pointer; Size: PtrUInt); cdecl; external name 'dnr_office_font';

{$IFDEF MSWINDOWS}
function dnr_pdf_start(Load, Find: Pointer): PChar; cdecl; external name 'dnr_pdf_start';
function LoadLibraryA(P: PChar): Pointer; stdcall; external 'kernel32.dll';
function GetProcAddress(H: Pointer; P: PChar): Pointer; stdcall; external 'kernel32.dll';
{$ELSE}
procedure dnr_pdf_start(Count: LongInt; Values: PPChar); cdecl; external name 'dnr_pdf_start';
{$ENDIF}

procedure StartEngine;
begin
  { Pascal stops at a division by zero, C goes on }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
{$IFDEF MSWINDOWS}
  WriteLn(StdErr, 'This Windows has no ', dnr_pdf_start(@LoadLibraryA, @GetProcAddress));
{$ELSE}
  dnr_pdf_start(argc, argv);
{$ENDIF}
end;

procedure PdfEngine;
var
  I, N: LongInt;
  P: Pointer;
begin
  { the pages of Office files are set in the letters of dn when the computer lacks others }
  for I := 0 to 3 do begin FontBytes(I, P, N); dnr_office_font(I, P, N) end;
  StartEngine;
end;

var
  Given: TStrings_;                      { it reads them as long as it runs }
  Places: array of PChar;

procedure ToolEngine(const A: TStrings_);
var
  I: Integer;
begin
  if A = nil then Exit;
  Given := A;
  SetLength(Places, Length(A) + 1);
  for I := 0 to High(A) do Places[I] := PChar(Given[I]);
  Places[High(Places)] := nil;
  dnr_tool_set(Places[0], High(A), @Places[1]);
  StartEngine;
end;

function PdfHere: Boolean;
begin
  Result := True;
end;

function PdfLicence: RawByteString;
begin
  Result := dnr_pdf_licence;
  Result := StringReplace(Result, #10, LineEnding, [rfReplaceAll]);
end;
{$ELSE}
procedure PdfEngine;
begin
end;

procedure ToolEngine(const A: TStrings_);
begin
  if A = nil then ;
end;

function PdfHere: Boolean;
begin
  Result := False;
end;

function PdfLicence: RawByteString;
begin
  Result := '';
end;
{$ENDIF}

{ ===== small things ===================================================== }

function IsPdf(const Path: AnsiString): Boolean;
begin
  Result := ExtOf(NameOf(Path)) = 'pdf';
end;

{ .pot is also a list of texts to translate, .dot a drawing for Graphviz, and .doc and .xls
  are often plain text. Office files are zip files or, the old ones, compound files. }
function OfficeInside(const Path: AnsiString): Boolean;
var
  F: THandle;
  B: LongWord;
begin
  F := FileOpen(Path, fmOpenRead or fmShareDenyNone);
  if F = THandle(-1) then Exit(True);  { the engine can say why }
  B := 0;
  FileRead(F, B, 4);
  FileClose(F);
  Result := (LEtoN(B) = $04034B50) or (LEtoN(B) = $E011CFD0);
end;

function DocKind(const Path: AnsiString): TDocKind;
begin
  case ExtOf(NameOf(Path)) of
    'pdf': Result := dkPdf;
    'doc', 'docx', 'docm', 'dot', 'dotx', 'dotm': Result := dkText;
    'xls', 'xlsx', 'xlsm', 'xlsb', 'xlt', 'xltx', 'xltm': Result := dkSheets;
    'ppt', 'pptx', 'pptm', 'pps', 'ppsx', 'ppsm', 'pot', 'potx', 'potm': Result := dkSlides;
  else Result := dkOther;
  end;
  if (Result in [dkText, dkSheets, dkSlides]) and not OfficeInside(Path) then Result := dkOther;
end;

function IsPaper(const Path: AnsiString): Boolean;
begin
  Result := DocKind(Path) <> dkOther;
end;

function IsOffice(const Path: AnsiString): Boolean;
begin
  Result := DocKind(Path) in [dkText, dkSheets, dkSlides];
end;

function IsPdfPart(const Path: AnsiString): Boolean;
begin
  case ExtOf(NameOf(Path)) of
    'pdf', 'jpg', 'jpeg', 'png': Result := True;
  else Result := False;
  end;
end;

function PdfMayGo(const Url: AnsiString): Boolean;
var
  L: AnsiString;
begin
  L := LowerCase(Url);
  Result := (Pos('http://', L) = 1) or (Pos('https://', L) = 1);
end;

function PageList(const L: TPages): AnsiString;
var
  I, J: Integer;
begin
  Result := '';
  I := 0;
  while I <= High(L) do
  begin
    J := I;
    while (J < High(L)) and (L[J + 1] = L[J] + 1) do Inc(J);
    if Result <> '' then Result := Result + ',';
    Result := Result + IntToStr(L[I]);
    if J > I then Result := Result + '-' + IntToStr(L[J]);
    I := J + 1;
  end;
end;

function ReadPages(const S: AnsiString; Count: Integer; out L: TPages): AnsiString;
var
  X, A, B: AnsiString;
  I, J, K, N, F, T: Integer;
  Seen: array of Boolean;
begin
  L := nil; Seen := nil;
  Result := '';
  SetLength(Seen, Count + 1);
  X := StringReplace(S, ' ', '', [rfReplaceAll]) + ',';
  N := 0;
  while X <> '' do
  begin
    I := Pos(',', X);
    A := Copy(X, 1, I - 1);
    System.Delete(X, 1, I);
    if A = '' then Continue;
    J := Pos('-', A);
    if J = 0 then B := A else begin B := Copy(A, J + 1, MaxInt); SetLength(A, J - 1) end;
    if (J > 0) and (A = '') then A := '1';
    if (J > 0) and (B = '') then B := IntToStr(Count);
    F := StrToIntDef(A, 0); T := StrToIntDef(B, 0);
    if (F = 0) or (T = 0) then Exit('Type pages like 1-3, 7, 12-');
    if (F < 1) or (T < 1) or (F > Count) or (T > Count) then Exit('There are pages 1 to ' + IntToStr(Count) + '.');
    if F <= T then K := 1 else K := -1;
    repeat
      if not Seen[F] then
      begin
        Seen[F] := True;
        if N = Length(L) then SetLength(L, N * 2 + 16);
        L[N] := F;
        Inc(N);
      end;
      if F = T then Break;
      Inc(F, K);
    until False;
  end;
  SetLength(L, N);
  if N = 0 then Result := 'Type pages like 1-3, 7, 12-';
end;

function NextLine(const R: RawByteString; var P: Integer): AnsiString;
var
  I: Integer;
begin
  I := P;
  while (I <= Length(R)) and (R[I] <> #10) do Inc(I);
  Result := Copy(R, P, I - P);
  P := I + 1;
end;

function Num(var S: AnsiString): Single;
var
  I, C: Integer;
begin
  I := Pos(' ', S);
  if I = 0 then I := Length(S) + 1;
  Val(Copy(S, 1, I - 1), Result, C);
  if C <> 0 then Result := 0;
  System.Delete(S, 1, I);
end;

function Box(var S: AnsiString): TPdfBox;
begin
  Result.X0 := Num(S); Result.Y0 := Num(S); Result.X1 := Num(S); Result.Y1 := Num(S);
end;

function ParseBoxes(const R: RawByteString; var P: Integer; Most: Integer): TPdfBoxes;
var
  N: Integer;
  S: AnsiString;
begin
  Result := nil; N := 0;
  while (P <= Length(R)) and (N < Most) do
  begin
    S := NextLine(R, P);
    if N = Length(Result) then SetLength(Result, N * 2 + 8);
    Result[N] := Box(S);
    Inc(N);
  end;
  SetLength(Result, N);
end;

function ParseLinks(const R: RawByteString): TPdfLinks;
var
  P, N: Integer;
  S: AnsiString;
begin
  Result := nil; P := 1; N := 0;
  while P <= Length(R) do
  begin
    S := NextLine(R, P);
    if N = Length(Result) then SetLength(Result, N * 2 + 16);
    Result[N].R := Box(S);
    Result[N].Page := 0; Result[N].Y := 0; Result[N].Url := '';
    if (S <> '') and (S[1] = '#') then
    begin
      System.Delete(S, 1, 1);
      Result[N].Page := System.Round(Num(S));
      Result[N].Y := Num(S);
    end
    else Result[N].Url := S;
    Inc(N);
  end;
  SetLength(Result, N);
end;

{ ===== the conversation ================================================= }

function Escaped(const S: AnsiString): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in [#9, #10, #13, '%'] then Result := Result + '%' + IntToHex(Ord(S[I]), 2) else Result := Result + S[I];
end;

{ A name as the C library of the engine can open it }
function Plain_(const F: AnsiString): AnsiString;
begin
  Result := F;
{$IFDEF MSWINDOWS}
  if (Length(F) > 240) and (Copy(F, 1, 4) <> '\\?\') then
    if Copy(F, 1, 2) = '\\' then Result := '\\?\UNC\' + Copy(F, 3, MaxInt) else Result := '\\?\' + F;
{$ENDIF}
end;

destructor TPdfDoc.Destroy;
begin
  { it has nothing to lose: whatever was saved is complete }
  Pr.Free;
  inherited Destroy;
end;

function TPdfDoc.Send(const A: array of AnsiString): Boolean;
var
  I: Integer;
  S: RawByteString;
begin
  Err := '';
  if Pr = nil then
  begin
    Pr := TProc.Create;
    Pr.Talk := True;
    if not PdfHere then Err := 'this dn was built without its PDF reader'
    else if not Pr.Start(ExePath, Lst_([PdfArg]), HomeDir, '') then Err := 'the PDF reader could not be started: ' + LastErr;
    Gone := Err <> '';
  end;
  if Gone then
  begin
    if Err = '' then Err := NoAnswer;
    Exit(False);
  end;
  S := '';
  for I := 0 to High(A) do
  begin
    if I > 0 then S := S + #9;
    S := S + Escaped(A[I]);
  end;
  Result := Pr.Send(S + #10);
  if not Result then begin Gone := True; Err := NoAnswer end;
end;

function TPdfDoc.Idle: Boolean;
begin
  Result := not Sent and (Came = 0);
end;

procedure TPdfDoc.Post(AWhat: TPdfWhat; const A: array of AnsiString);
begin
  What := AWhat;
  Slow := NowMs;
  if Send(A) then begin Sent := True; Exit end;
  { the failure arrives like any other answer }
  Came := 1; CameOk := False; CameText := Err;
end;

function TPdfDoc.Poll(out AWhat: TPdfWhat; out Good: Boolean; out R: RawByteString; Ms: LongInt): Boolean;
var
  N: Integer;
begin
  AWhat := pwNone; Good := False; R := '';
  if Came = 1 then
  begin
    Good := CameOk; R := CameText;
    Came := 0; CameText := '';
  end
  else begin
    if not Sent then Exit(False);
    N := Pr.Answer(Good, R, Ms);
    if N = 0 then Exit(False);
    Sent := False;
    if N < 0 then begin Gone := True; Good := False; R := NoAnswer end;
  end;
  AWhat := What;
  if Good then
  begin
    if AWhat = pwOpen then
    begin
      State(R);
      if not NeedPass and (Sheets = 0) then Good := Changed([]);
      if not Good then R := Err;
    end;
  end
  else Err := R;
  Result := True;
end;

function TPdfDoc.Ask(const A: array of AnsiString; out R: RawByteString): Boolean;
var
  N: Integer;
  T0: QWord;
begin
  R := '';
  if Sent then
  begin
    { what was asked before is answered before }
    repeat N := Pr.Answer(CameOk, CameText, 50) until N <> 0;
    Sent := False;
    if N < 0 then begin Gone := True; CameOk := False; CameText := NoAnswer end;
    Came := 1;
  end;
  if not Send(A) then Exit(False);
  T0 := NowMs;
  repeat
    N := Pr.Answer(Result, R, 50);
    if (N = 0) and (NowMs - T0 > 120000) then begin Pr.Kill_; N := -1 end;
  until N <> 0;
  if N < 0 then begin Gone := True; Result := False; R := NoAnswer end;
  if not Result then begin Err := R; R := '' end;
end;

procedure TPdfDoc.State(const R: RawByteString);
var
  P, I, N: Integer;
  S, K: AnsiString;
begin
  P := 1;
  Office := False;
  while P <= Length(R) do
  begin
    S := NextLine(R, P);
    I := Pos(' ', S);
    if I = 0 then I := Length(S) + 1;
    K := Copy(S, 1, I - 1);
    System.Delete(S, 1, I);
    N := StrToIntDef(S, 0);
    case K of
      'pass': NeedPass := N <> 0;
      'pages': Pages := N;
      'sheets': Sheets := N;
      'office': Office := N <> 0;
      'signed': Signed := N > 0;
      'edit': MayEdit := N <> 0;
      'undo': CanUndo := N > 0;
      'redo': CanRedo := N > 0;
      'dirty': Modified := N <> 0;
      'title': Title := Trim(S);
    end;
  end;
end;

{ Does something that changes the pages, and reads what they are like then }
function TPdfDoc.Changed(const A: array of AnsiString): Boolean;
var
  R: RawByteString;
  I, P: Integer;
  S: AnsiString;
begin
  if Length(A) > 0 then
  begin
    if not Ask(A, R) then Exit(False);
    State(R);
  end;
  Inc(Rev);
  Result := Ask(['sizes', '1', IntToStr(Pages)], R);
  if not Result then Exit;
  SetLength(Sizes, Pages);
  P := 1;
  for I := 0 to Pages - 1 do
  begin
    S := NextLine(R, P);
    Sizes[I].W := Num(S); Sizes[I].H := Num(S);
    if not (Sizes[I].W >= 1) or not (Sizes[I].H >= 1) then begin Sizes[I].W := 595; Sizes[I].H := 842 end;
  end;
end;

procedure TPdfDoc.Open(const APath: AnsiString);
var
  E: TEntry;
begin
  Path := APath;
  if Stat(Path, E, True) then begin Time := E.Time; Size := E.Size end;
  if IsOffice(Path) then Post(pwOpen, ['office', Plain_(Path), WordPicture, WordNotes])
  else Post(pwOpen, ['open', Plain_(Path)]);
end;

function TPdfDoc.OpenNew_: Boolean;
begin
  Path := '';
  Result := Changed(['new']);
end;

function TPdfDoc.Pass(const S: AnsiString): Boolean;
begin
  Result := Changed(['pass', S]);
end;

function TPdfDoc.Stale: Boolean;
var
  E: TEntry;
begin
  Result := (Path <> '') and Stat(Path, E, True) and ((E.Time <> Time) or (E.Size <> Size));
end;

function TPdfDoc.Outline: TPdfHeads;
var
  R: RawByteString;
  P, N: Integer;
  S: AnsiString;
begin
  Result := nil;
  if not Ask(['outline'], R) then Exit;
  P := 1; N := 0;
  while P <= Length(R) do
  begin
    S := NextLine(R, P);
    if N = Length(Result) then SetLength(Result, N * 2 + 16);
    Result[N].Level := System.Round(Num(S));
    Result[N].Page := System.Round(Num(S));
    Result[N].Title := Trim(S);
    Inc(N);
  end;
  SetLength(Result, N);
end;

function TPdfDoc.Order(const L: TPages): Boolean;
begin
  Result := Changed(['order', PageList(L)]);
end;

function TPdfDoc.Rotate(const L: TPages; Degrees: Integer): Boolean;
begin
  Result := Changed(['rotate', PageList(L), IntToStr(Degrees)]);
end;

function TPdfDoc.Insert(At_: Integer; const F, Password: AnsiString): Boolean;
begin
  Result := Changed(['insert', IntToStr(At_), Plain_(F), Password]);
end;

function TPdfDoc.Undo(Again: Boolean): Boolean;
begin
  if Again then Result := Changed(['redo']) else Result := Changed(['undo']);
end;

function TPdfDoc.Save(const F: AnsiString): Boolean;
var
  T, Dst: AnsiString;
  R: RawByteString;
  E: TEntry;
begin
  T := NewVersion(F, Dst);
  Result := Ask(['save', Plain_(T)], R);
  if not Result then begin RemoveFile(T); Exit end;
  if not PutInPlace(T, Dst) then
  begin
    Err := 'the file could not be replaced: ' + LastErr;
    { nothing was saved after all }
    Modified := True;
    Exit(False);
  end;
  State(R);
  Path := F;
  if Stat(Path, E, True) then begin Time := E.Time; Size := E.Size end;
end;

function TPdfDoc.Extract(const L: TPages; const F: AnsiString): Boolean;
var
  T, Dst: AnsiString;
  R: RawByteString;
begin
  T := NewVersion(F, Dst);
  Result := Ask(['extract', PageList(L), Plain_(T)], R);
  if not Result then begin RemoveFile(T); Exit end;
  Result := PutInPlace(T, Dst);
  if not Result then Err := 'the file could not be written: ' + LastErr;
end;

end.
