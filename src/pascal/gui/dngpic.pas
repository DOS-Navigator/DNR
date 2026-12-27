{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - pictures
//
//  What is the same in both interfaces: which part of a picture is shown and
//  how large, moving pictures, changing one, and saving it. The document
//  engine reads the files and makes the pixels, see dngpdf.pas and
//  tools/bundle/office/src/pictures.rs.
//
/////////////////////////////////////////////////////////////////////////}
unit dngpic;
{$MODE OBJFPC}{$H+}

interface

uses dngpdf, dngfs;

type
  TPixels = array of LongWord;           { AARRGGBB }
  TPicWork = (paLook, paCrop, paLight);
  TPicBox = record X, Y, W, H: Integer end;

  TPicture = class
  private
    ViewKey: AnsiString;                 { what Pix shows }
    NextAt: QWord;
    Lit: Boolean;                        { the light that is tried out is a step of the engine }
    function  Do_(const A: array of AnsiString): Boolean;
    procedure Limit;
  public
    Doc: TPdfDoc;
    Ready: Boolean;                      { it has been read; Doc.Err tells why not }
    W, H, Bits: Integer;
    Kind, Loses: AnsiString;
    Clear, Drawing, CanUndo, CanRedo, Dirty: Boolean;
    Waits: array of Integer;
    Frame: Integer;
    Still: Boolean;                      { a moving picture stands still }

    Files: TStrings_;                    { the pictures of the folder }
    At_: Integer;

    Fit: Boolean;
    Zoom: Double;                        { pixels on the screen for one of the picture }
    MidX, MidY: Double;                  { what is in the middle of the view }
    VW, VH: Integer;                     { of the view, in pixels }
    Pix: TPixels;                        { VW x VH }

    Work: TPicWork;
    Box: TPicBox;
    Light: array[0..2] of Integer;       { brightness, contrast, colour: -100 to 100 }
    LightAt: Integer;

    constructor Create;
    destructor Destroy; override;
    { Verb 'music-cover': the picture that belongs to a song }
    procedure Open(const Path: AnsiString; const Verb: AnsiString = 'picture');
    { True: something is different now }
    function  Tick: Boolean;
    function  Busy: Boolean;
    { Milliseconds until a moving picture needs a Tick; -1: none }
    function  Wait: Integer;
    function  Name: AnsiString;
    function  Moves: Boolean;
    { What the engine said about it }
    procedure Facts(const R: RawByteString);
    { "1200 x 800, JPEG" }
    function  About: AnsiString;

    { The view }
    procedure SetView(AW, AH: Integer);
    function  Scale: Double;             { also when it fits }
    procedure Whole(out AW, AH: Integer);
    procedure Corner(out X, Y: Integer); { of the view, in pixels of the whole; less than 0 when there is room around it }
    procedure Bigger(F: Double);
    { The same with the point X, Y of the view staying where it is }
    procedure BiggerAt(F: Double; X, Y: Integer);
    procedure Actual;
    procedure Pan(DX, DY: Integer);
    function  CanPan: Boolean;
    { Fills Pix. Ground: two colours behind what is transparent, in squares of Square pixels;
      Around: the colour around the picture }
    function  Paint(Ground0, Ground1, Around: LongWord; Square: Integer): Boolean;
    { The pixel of the picture at X, Y of the view }
    procedure Under(X, Y: Integer; out PX, PY: Integer);
    { The box, in pixels of the view }
    function  BoxSeen: TPicBox;

    { Changes. False: see Doc.Err }
    function  Turn(Degrees: Integer): Boolean;
    function  Flip(UpDown: Boolean): Boolean;
    function  Size(AW, AH: Integer): Boolean;
    function  Grey: Boolean;
    function  Undo(Again: Boolean): Boolean;

    procedure CropStart;
    procedure CropMove(DX, DY: Integer);
    procedure CropSize(DX, DY: Integer);
    procedure CropTo(X0, Y0, X1, Y1: Integer);   { two corners, in pixels of the picture }
    function  CropDone: Boolean;

    procedure LightStart;
    function  LightBy(N: Integer): Boolean;
    procedure LightDone;
    procedure LightOff;                          { as if nothing had been tried }

    { Which file the name says, by its ending; '' = it can be written }
    function  Cannot(const F: AnsiString): AnsiString;
    { What is lost when the file is replaced, a sentence, or '' }
    function  Warning(const F: AnsiString): AnsiString;
    function  Save(const F: AnsiString): Boolean;
  end;

const
  { What can be done to one: what it says, and its own key }
  PicChanges: array[0..9, 0..1] of AnsiString = (
    ('Cut out a part', ''), ('Size', ''), ('Brightness, contrast and colour', ''), ('Shades of grey', ''),
    ('Turn left', 'Ctrl+Left'), ('Turn right', 'Ctrl+Right'), ('Mirror, left and right', ''), ('Mirror, top and bottom', ''),
    ('Undo', 'Ctrl+Z'), ('Do again', 'Ctrl+Y'));
  PicLights: array[0..2] of AnsiString = ('Brightness', 'Contrast', 'Colour');

function IsPicture(const Path: AnsiString): Boolean;
{ "800", "800 600", "50%": the new size, or why not }
function ReadSize(const S: AnsiString; W, H: Integer; out NW, NH: Integer): AnsiString;

implementation

uses SysUtils, Math;

const
  Largest = 64;
  Quality = 92;

function IsPicture(const Path: AnsiString): Boolean;
begin
  case ExtOf(NameOf(Path)) of
    'png', 'jpg', 'jpeg', 'jpe', 'jfif', 'gif', 'bmp', 'webp', 'tif', 'tiff', 'ico', 'svg', 'svgz', 'tga', 'pnm', 'pbm', 'pgm', 'ppm',
    'pam', 'qoi', 'hdr', 'ff', 'dds', 'apng': Result := True;
  else Result := False;
  end;
end;

function ReadSize(const S: AnsiString; W, H: Integer; out NW, NH: Integer): AnsiString;
var
  I, N: Integer;
  V: array[0..1] of Int64;
  Part_: Boolean;
begin
  N := 0; V[0] := 0; V[1] := 0; Part_ := False;
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] in ['0'..'9'] then
    begin
      if N = 2 then Exit('Two numbers are enough: width and height.');
      while (I <= Length(S)) and (S[I] in ['0'..'9']) do
      begin
        if V[N] < 1000000 then V[N] := V[N] * 10 + Ord(S[I]) - 48;
        Inc(I);
      end;
      Inc(N);
      Continue;
    end;
    if S[I] = '%' then Part_ := True
    else if not (S[I] in [' ', 'x', 'X', '*', ',']) then Exit('Write a width, like 800, or 800 x 600, or 50%.');
    Inc(I);
  end;
  if (N = 0) or (V[0] = 0) or ((N = 2) and (V[1] = 0)) then Exit('Write a width, like 800, or 800 x 600, or 50%.');
  if Part_ then
  begin
    if N = 2 then Exit('One number is enough for a part, like 50%.');
    NW := Max(1, Round(W * V[0] / 100)); NH := Max(1, Round(H * V[0] / 100));
  end
  else begin
    NW := V[0];
    if N = 2 then NH := V[1] else NH := Max(1, Round(H * V[0] / W));
  end;
  Result := '';
end;

constructor TPicture.Create;
begin
  Doc := TPdfDoc.Create;
  Fit := True;
end;

destructor TPicture.Destroy;
begin
  Doc.Free;
  inherited;
end;

procedure TPicture.Open(const Path: AnsiString; const Verb: AnsiString);
var
  E: TEntry;
begin
  { an engine that is still reading another one is of no use }
  if Doc.Gone or not Doc.Idle then begin Doc.Free; Doc := TPdfDoc.Create end;
  Doc.Path := Path;
  if Stat(Path, E, True) then begin Doc.Time := E.Time; Doc.Size := E.Size end;
  Ready := False; W := 0; H := 0; Waits := nil; Frame := 0; Still := False;
  Fit := True; Work := paLook; Lit := False; ViewKey := ''; Dirty := False;
  Doc.Post(pwPicture, [Verb, Plain_(Path)]);
end;

procedure TPicture.Facts(const R: RawByteString);
var
  P, I, N: Integer;
  S, K: AnsiString;
begin
  P := 1;
  while P <= Length(R) do
  begin
    S := NextLine(R, P);
    I := Pos(' ', S);
    if I = 0 then I := Length(S) + 1;
    K := Copy(S, 1, I - 1);
    Delete(S, 1, I);
    N := StrToIntDef(S, 0);
    case K of
      'size':
        begin
          I := Pos(' ', S);
          W := StrToIntDef(Copy(S, 1, I - 1), 1); H := StrToIntDef(Copy(S, I + 1, 9), 1);
        end;
      'kind': Kind := S;
      'bits': Bits := N;
      'loses': Loses := S;
      'clear': Clear := N <> 0;
      'drawing': Drawing := N <> 0;
      'undo': CanUndo := N > 0;
      'redo': CanRedo := N > 0;
      'dirty': Dirty := N <> 0;
      'waits':
        begin
          Waits := nil;
          while S <> '' do
          begin
            I := Pos(',', S);
            if I = 0 then I := Length(S) + 1;
            SetLength(Waits, Length(Waits) + 1);
            Waits[High(Waits)] := StrToIntDef(Copy(S, 1, I - 1), 100);
            Delete(S, 1, I);
          end;
        end;
    end;
  end;
end;

function TPicture.Tick: Boolean;
var
  A: TPdfWhat;
  Good: Boolean;
  R: RawByteString;
begin
  Result := False;
  if not Ready then
  begin
    if not Doc.Poll(A, Good, R) then Exit;
    Result := True;
    if not Good or (A <> pwPicture) then Exit;
    Facts(R);
    Ready := True;
    MidX := W / 2; MidY := H / 2;
    if Moves then NextAt := NowMs + LongWord(Waits[0]);
    Exit;
  end;
  if Moves and not Still and (Work = paLook) and (NowMs >= NextAt) then
  begin
    Frame := (Frame + 1) mod Length(Waits);
    NextAt := NowMs + LongWord(Waits[Frame]);
    Result := True;
  end;
end;

function TPicture.Busy: Boolean;
begin
  Result := not Doc.Idle;
end;

function TPicture.Wait: Integer;
begin
  if not (Ready and Moves and not Still and (Work = paLook)) then Exit(-1);
  if NextAt > NowMs then Result := NextAt - NowMs else Result := 0;
end;

function TPicture.Name: AnsiString;
begin
  Result := NameOf(Doc.Path);
end;

function TPicture.Moves: Boolean;
begin
  Result := Length(Waits) > 1;
end;

function TPicture.About: AnsiString;
begin
  if not Ready then Exit('');
  if Drawing and not CanUndo then Exit('SVG, sharp at any size');
  Result := IntToStr(W) + ' x ' + IntToStr(H) + ', ' + Kind;
  if Bits > 8 then Result := Result + ', ' + IntToStr(Bits) + ' bits';
  if Moves then Result := Result + ', ' + IntToStr(Length(Waits)) + ' frames';
end;

{ ---- the view ---- }

procedure TPicture.SetView(AW, AH: Integer);
begin
  VW := Max(1, AW); VH := Max(1, AH);
  Limit;
end;

function TPicture.Scale: Double;
begin
  if not Fit then Exit(Zoom);
  if (W = 0) or (H = 0) then Exit(1);
  Result := Min(VW / W, VH / H);
  { a small one is not blown up }
  if (Result > 1) and not Drawing then Result := 1;
end;

procedure TPicture.Whole(out AW, AH: Integer);
var
  S: Double;
begin
  S := Scale;
  AW := Max(1, Round(W * S)); AH := Max(1, Round(H * S));
end;

procedure TPicture.Corner(out X, Y: Integer);
var
  AW, AH: Integer;
begin
  Whole(AW, AH);
  if AW <= VW then X := -((VW - AW) div 2) else X := EnsureRange(Round(MidX * AW / W) - VW div 2, 0, AW - VW);
  if AH <= VH then Y := -((VH - AH) div 2) else Y := EnsureRange(Round(MidY * AH / H) - VH div 2, 0, AH - VH);
end;

{ The middle never goes further than the view can }
procedure TPicture.Limit;
var
  X, Y, AW, AH: Integer;
begin
  if not Ready then Exit;
  Corner(X, Y); Whole(AW, AH);
  if AW <= VW then MidX := W / 2 else if (X = 0) or (X = AW - VW) then MidX := (X + VW / 2) * W / AW;
  if AH <= VH then MidY := H / 2 else if (Y = 0) or (Y = AH - VH) then MidY := (Y + VH / 2) * H / AH;
end;

procedure TPicture.Bigger(F: Double);
begin
  BiggerAt(F, VW div 2, VH div 2);
end;

procedure TPicture.BiggerAt(F: Double; X, Y: Integer);
var
  Was, Now_, Least: Double;
  CX, CY, AW, AH: Integer;
  PX, PY: Double;
begin
  if not Ready then Exit;
  Was := Scale;
  Corner(CX, CY); Whole(AW, AH);
  PX := (CX + X) * W / AW; PY := (CY + Y) * H / AH;
  Least := Min(1, Min(VW / W, VH / H)) / 4;
  Now_ := Was * F;
  { not past the true size without stopping there }
  if ((Was < 0.999) and (Now_ > 1)) or ((Was > 1.001) and (Now_ < 1)) then Now_ := 1;
  Now_ := EnsureRange(Now_, Min(Least, Was), Max(Largest, Was));
  { the engine counts in whole pixels }
  while (Now_ > Was) and (Max(W, H) * Now_ > 2000000) do Now_ := Now_ / 2;
  Zoom := Now_; Fit := False;
  MidX := EnsureRange(PX - (X - VW / 2) / Now_, 0, W); MidY := EnsureRange(PY - (Y - VH / 2) / Now_, 0, H);
  Limit;
end;

procedure TPicture.Actual;
begin
  BiggerAt(1 / Scale, VW div 2, VH div 2);
end;

procedure TPicture.Pan(DX, DY: Integer);
begin
  if not Ready then Exit;
  MidX := EnsureRange(MidX + DX / Scale, 0, W); MidY := EnsureRange(MidY + DY / Scale, 0, H);
  Limit;
end;

function TPicture.CanPan: Boolean;
var
  AW, AH: Integer;
begin
  Whole(AW, AH);
  Result := Ready and ((AW > VW) or (AH > VH));
end;

function TPicture.Paint(Ground0, Ground1, Around: LongWord; Square: Integer): Boolean;
var
  AW, AH, X, Y, P: Integer;
  K: AnsiString;
  R: RawByteString;
begin
  if not Ready then Exit(False);
  Whole(AW, AH); Corner(X, Y);
  K := Format('%d'#9'%d'#9'%d'#9'%d'#9'%d'#9'%d'#9'%d'#9'%.6x'#9'%.6x'#9'%d'#9'%.6x', [Frame, AW, AH, X, Y, VW, VH, Ground0 and $FFFFFF, Ground1 and $FFFFFF, Square, Around and $FFFFFF]);
  if K = ViewKey then Exit(True);
  Result := Doc.Ask(['view', IntToStr(Frame), IntToStr(AW), IntToStr(AH), IntToStr(X), IntToStr(Y), IntToStr(VW), IntToStr(VH),
                     IntToHex(Ground0 and $FFFFFF, 6), IntToHex(Ground1 and $FFFFFF, 6), IntToStr(Square),
                     IntToHex(Around and $FFFFFF, 6)], R);
  if not Result then Exit;
  P := 1;
  NextLine(R, P);
  if Length(R) - P + 1 <> VW * VH * 4 then Exit(False);
  SetLength(Pix, VW * VH);
  Move(R[P], Pix[0], VW * VH * 4);
  ViewKey := K;
end;

procedure TPicture.Under(X, Y: Integer; out PX, PY: Integer);
var
  CX, CY, AW, AH: Integer;
begin
  Corner(CX, CY); Whole(AW, AH);
  PX := EnsureRange(Floor((CX + X) * W / AW), 0, W); PY := EnsureRange(Floor((CY + Y) * H / AH), 0, H);
end;

function TPicture.BoxSeen: TPicBox;
var
  CX, CY, AW, AH: Integer;
begin
  Corner(CX, CY); Whole(AW, AH);
  Result.X := Round(Box.X * AW / W) - CX; Result.Y := Round(Box.Y * AH / H) - CY;
  Result.W := Round((Box.X + Box.W) * AW / W) - CX - Result.X; Result.H := Round((Box.Y + Box.H) * AH / H) - CY - Result.Y;
end;

{ ---- changes ---- }

function TPicture.Do_(const A: array of AnsiString): Boolean;
var
  R: RawByteString;
  OW, OH: Integer;
begin
  OW := W; OH := H;
  Result := Ready and Doc.Ask(A, R);
  if not Result then Exit;
  Facts(R);
  ViewKey := '';
  if (OW <> W) or (OH <> H) then begin MidX := MidX * W / OW; MidY := MidY * H / OH; Fit := True end;
  Limit;
end;

function TPicture.Turn(Degrees: Integer): Boolean;
begin
  Result := Do_(['change', 'turn', IntToStr(Degrees)]);
end;

function TPicture.Flip(UpDown: Boolean): Boolean;
begin
  if UpDown then Result := Do_(['change', 'flip', 'v']) else Result := Do_(['change', 'flip', 'h']);
end;

function TPicture.Size(AW, AH: Integer): Boolean;
begin
  Result := Do_(['change', 'size', IntToStr(AW), IntToStr(AH)]);
end;

function TPicture.Grey: Boolean;
begin
  Result := Do_(['change', 'grey']);
end;

function TPicture.Undo(Again: Boolean): Boolean;
begin
  if Again then Result := Do_(['again']) else Result := Do_(['back']);
end;

procedure TPicture.CropStart;
begin
  if not Ready then Exit;
  Work := paCrop;
  Box.W := Max(1, W * 4 div 5); Box.H := Max(1, H * 4 div 5);
  Box.X := (W - Box.W) div 2; Box.Y := (H - Box.H) div 2;
end;

procedure TPicture.CropMove(DX, DY: Integer);
begin
  Box.X := EnsureRange(Box.X + DX, 0, W - Box.W); Box.Y := EnsureRange(Box.Y + DY, 0, H - Box.H);
end;

procedure TPicture.CropSize(DX, DY: Integer);
begin
  Box.W := EnsureRange(Box.W + DX, 1, W - Box.X); Box.H := EnsureRange(Box.H + DY, 1, H - Box.Y);
end;

procedure TPicture.CropTo(X0, Y0, X1, Y1: Integer);
begin
  Box.X := EnsureRange(Min(X0, X1), 0, W - 1); Box.Y := EnsureRange(Min(Y0, Y1), 0, H - 1);
  Box.W := EnsureRange(Abs(X1 - X0), 1, W - Box.X); Box.H := EnsureRange(Abs(Y1 - Y0), 1, H - Box.Y);
end;

function TPicture.CropDone: Boolean;
begin
  Work := paLook;
  if (Box.W = W) and (Box.H = H) then Exit(True);
  Result := Do_(['change', 'crop', IntToStr(Box.X), IntToStr(Box.Y), IntToStr(Box.W), IntToStr(Box.H)]);
  Fit := True;
  Limit;
end;

procedure TPicture.LightStart;
begin
  if not Ready then Exit;
  Work := paLight;
  Light[0] := 0; Light[1] := 0; Light[2] := 0;
  LightAt := 0; Lit := False;
end;

function TPicture.LightBy(N: Integer): Boolean;
begin
  Light[LightAt] := EnsureRange(Light[LightAt] + N, -100, 100);
  if Lit then begin Lit := False; if not Do_(['back']) then Exit(False) end;
  Result := True;
  if (Light[0] = 0) and (Light[1] = 0) and (Light[2] = 0) then Exit;
  Result := Do_(['change', 'light', IntToStr(Light[0]), IntToStr(Light[1]), IntToStr(Light[2])]);
  Lit := Result;
end;

procedure TPicture.LightDone;
begin
  Work := paLook; Lit := False;
end;

procedure TPicture.LightOff;
begin
  if Lit then Do_(['back']);
  LightDone;
end;

{ ---- saving ---- }

function TPicture.Cannot(const F: AnsiString): AnsiString;
begin
  Result := '';
  if (Loses = 'frames') and (LowerCase(Kind) = ExtOf(NameOf(F))) then Exit('dn can save a moving picture only as gif.');
  case ExtOf(NameOf(F)) of
    'png', 'jpg', 'jpeg', 'jpe', 'jfif', 'webp', 'gif', 'tif', 'tiff', 'bmp', 'ico', 'tga', 'pnm', 'pbm', 'pgm', 'ppm', 'pam', 'qoi': ;
    'svg', 'svgz': Result := 'A changed drawing can only be saved as pixels, for example as png.';
  else Result := 'dn cannot write this kind. Use png, jpg, webp, gif, tif, bmp, ico, tga, ppm or qoi.';
  end;
end;

function TPicture.Warning(const F: AnsiString): AnsiString;
begin
  Result := '';
  if not SameName(F, Doc.Path) then Exit;
  case Loses of
    'bits': Result := 'The file has ' + IntToStr(Bits) + ' bits for a colour, and dn writes 8.';
    'pages': Result := 'The file has more pages, and only this one would stay.';
    'sizes': Result := 'The file has the picture in several sizes, and only this one would stay.';
  end;
end;

function TPicture.Save(const F: AnsiString): Boolean;
var
  T, Dst, X: AnsiString;
  R: RawByteString;
  E: TEntry;
begin
  T := NewVersion(F, Dst);
  X := ExtOf(NameOf(F));
  case X of
    'jpe', 'jfif': X := 'jpg';
    'pbm', 'pgm', 'pam': X := 'ppm';
  end;
  Result := Doc.Ask(['write', Plain_(T), X, IntToStr(Quality), IntToStr(Frame)], R);
  if not Result then begin RemoveFile(T); Exit end;
  if not PutInPlace(T, Dst) then
  begin
    Doc.Err := 'the file could not be replaced: ' + LastErr;
    Dirty := True;
    Exit(False);
  end;
  Facts(R);
  Doc.Path := F;
  Loses := '';
  if Stat(F, E, True) then begin Doc.Time := E.Time; Doc.Size := E.Size end;
end;

end.