{ X11 backend: speaks the core protocol directly over a socket.
  Included by dngwin.pas on every Unix except macOS. }

type
  TBytes_ = array of Byte;

  TX11Window = class(TWindow)
  private
    Fd: LongInt;
    Seq: Word;
    IdBase, IdMask, IdNext: LongWord;
    Root, Visual, Win, Gc, Cmap: LongWord;
    Depth: Byte;
    MaxReq: LongInt;                       { bytes }
    SwapPix: Boolean;
    KeyMin, KeyMax, SymsPer: Integer;
    Syms: array of LongWord;
    AProtocols, ADelete, AClip, AUtf8, ATargets, AProp, ANetName, ANetIcon: LongWord;
    Out_: TBytes_;
    Pend: array of TBytes_;                { events read while awaiting a reply }
    Prev: array of LongWord;
    PW, PH: Integer;
    Mapped: Boolean;
    ClipText: AnsiString;
    function  Conn(const Disp: AnsiString; out Num: AnsiString): Boolean;
    function  Handshake(const Num: AnsiString): Boolean;
    procedure Auth(const Num: AnsiString; out Name, Data: RawByteString);
    function  ReadN(P: PByte; N: LongInt): Boolean;
    function  Ready(Ms: LongInt): Boolean;
    function  ReadPacket(out B: TBytes_): Boolean;
    function  Reply(out B: TBytes_): Boolean;
    procedure Req(Op, Data: Byte);
    procedure P8(V: Byte);
    procedure P16(V: Word);
    procedure P32(V: LongWord);
    procedure PStr(const S: RawByteString);
    procedure Send;
    function  NewId: LongWord;
    function  Atom(const Name: AnsiString): LongWord;
    procedure Prop(Prop_, Typ: LongWord; Fmt: Byte; Count: LongInt; const S: RawByteString);
    function  GetProp(W_, Prop_: LongWord; Del: Boolean): RawByteString;
    procedure LoadKeys;
    procedure OnEvent(const B: TBytes_);
    procedure OnKey(const B: TBytes_; Down: Boolean);
    function  Sym(Code, Col: Integer): LongWord;
    procedure Lost;
  protected
    procedure Pump(TimeoutMs: Integer); override;
  public
    function  Open(const Title: AnsiString; AW, AH: Integer): Boolean; override;
    procedure Present(C: TCanvas); override;
    procedure SetTitle(const S: AnsiString); override;
    procedure SetIcon(OnBlack, OnWhite: TCanvas); override;
    procedure SetClip(const S: AnsiString); override;
    function  GetClip: AnsiString; override;
    destructor Destroy; override;
  end;

function G16(const B: TBytes_; O: LongInt): Word;
begin
  if O + 1 > High(B) then Result := 0 else Result := PWord(@B[O])^;
end;

function G32(const B: TBytes_; O: LongInt): LongWord;
begin
  if O + 3 > High(B) then Result := 0 else Result := PLongWord(@B[O])^;
end;

procedure TX11Window.Lost;
begin
  if Fd >= 0 then begin fpClose(Fd); Fd := -1; PushKind(evClose) end;
end;

function TX11Window.ReadN(P: PByte; N: LongInt): Boolean;
var
  G: LongInt;
begin
  while N > 0 do
  begin
    if Fd < 0 then Exit(False);
    G := fpRead(Fd, PChar(P), N);
    if (G < 0) and (fpGetErrno = ESysEINTR) then Continue;
    if G <= 0 then begin Lost; Exit(False) end;
    Inc(P, G); Dec(N, G);
  end;
  Result := True;
end;

function TX11Window.Ready(Ms: LongInt): Boolean;
var
  S: TFDSet;
begin
  if Fd < 0 then Exit(False);
  fpFD_ZERO(S);
  fpFD_SET(Fd, S);
  Result := fpSelect(Fd + 1, @S, nil, nil, Ms) > 0;
end;

{ ---- request building ---- }

procedure TX11Window.P8(V: Byte);
begin
  SetLength(Out_, Length(Out_) + 1);
  Out_[High(Out_)] := V;
end;

procedure TX11Window.P16(V: Word);
begin
  SetLength(Out_, Length(Out_) + 2);
  PWord(@Out_[Length(Out_) - 2])^ := V;
end;

procedure TX11Window.P32(V: LongWord);
begin
  SetLength(Out_, Length(Out_) + 4);
  PLongWord(@Out_[Length(Out_) - 4])^ := V;
end;

procedure TX11Window.PStr(const S: RawByteString);
var
  N, O: LongInt;
begin
  N := Length(S);
  O := Length(Out_);
  SetLength(Out_, O + (N + 3) and not 3);
  if N > 0 then Move(S[1], Out_[O], N);
end;

procedure TX11Window.Req(Op, Data: Byte);
begin
  SetLength(Out_, 0);
  P8(Op); P8(Data); P16(0);
end;

procedure TX11Window.Send;
begin
  if Fd < 0 then Exit;
  PWord(@Out_[2])^ := Length(Out_) div 4;
  if not WriteF(Fd, @Out_[0], Length(Out_)) then begin Lost; Exit end;
  Inc(Seq);
end;

function TX11Window.NewId: LongWord;
begin
  Result := IdBase or (IdNext and IdMask);
  Inc(IdNext);
end;

function TX11Window.ReadPacket(out B: TBytes_): Boolean;
var
  L: LongInt;
begin
  SetLength(B, 32);
  Result := ReadN(@B[0], 32);
  if Result and ((B[0] = 1) or (B[0] and $7F = 35)) then
  begin
    L := G32(B, 4);
    if (L < 0) or (L > 16 * 1024 * 1024) then begin Lost; Exit(False) end;
    if L > 0 then
    begin
      SetLength(B, 32 + L * 4);
      Result := ReadN(@B[32], L * 4);
    end;
  end;
end;

{ Waits for the answer to the request just sent; events that arrive first are
  kept in order for Pump. }
function TX11Window.Reply(out B: TBytes_): Boolean;
begin
  while ReadPacket(B) do
  begin
    if (B[0] <= 1) and (G16(B, 2) = Seq) then Exit(B[0] = 1);
    if B[0] > 1 then begin SetLength(Pend, Length(Pend) + 1); Pend[High(Pend)] := B end;
  end;
  Result := False;
end;

{ ---- connection ---- }

function TX11Window.Conn(const Disp: AnsiString; out Num: AnsiString): Boolean;
var
  Host: AnsiString;
  P, N, C: LongInt;
  UA: record Fam: Word; Path: array[0..107] of Char end;
  S: AnsiString;

  procedure TryUnix(Abstract_: Boolean);
  var
    L: LongInt;
  begin
    Fd := fpSocket(AF_UNIX, SOCK_STREAM, 0);
    if Fd < 0 then Exit;
    FillChar(UA, SizeOf(UA), 0);
{$IFDEF BSD}
    { BSD socket addresses begin with a length byte }
    PByte(@UA)[0] := SizeOf(UA); PByte(@UA)[1] := AF_UNIX;
{$ELSE}
    UA.Fam := AF_UNIX;
{$ENDIF}
    Move(S[1], UA.Path[Ord(Abstract_)], Length(S));
    L := 2 + Length(S) + 1;
    if fpConnect(Fd, psockaddr(@UA), L) <> 0 then begin fpClose(Fd); Fd := -1 end;
  end;

var
  IA: TInetSockAddr;
begin
  Result := False;
  Fd := -1;
  P := Length(Disp);
  while (P > 0) and (Disp[P] <> ':') do Dec(P);
  if P = 0 then begin Error := 'DISPLAY is not set'; Exit end;
  Host := Copy(Disp, 1, P - 1);
  Num := Copy(Disp, P + 1, MaxInt);
  if Pos('.', Num) > 0 then Num := Copy(Num, 1, Pos('.', Num) - 1);
  Val(Num, N, C);
  if C <> 0 then begin Error := 'DISPLAY is malformed'; Exit end;
  if (Host = '') or (Host = 'unix') then
  begin
    S := '/tmp/.X11-unix/X' + Num;
    TryUnix(False);
{$IFDEF LINUX}
    if Fd < 0 then TryUnix(True);
{$ENDIF}
  end
  else begin
    { ssh -X style forwarding }
    if Host = 'localhost' then Host := '127.0.0.1';
    FillChar(IA, SizeOf(IA), 0);
    IA.sin_family := AF_INET;
    IA.sin_port := htons(6000 + N);
    IA.sin_addr := StrToNetAddr(Host);
    if IA.sin_addr.s_addr <> 0 then
    begin
      Fd := fpSocket(AF_INET, SOCK_STREAM, 0);
      if (Fd >= 0) and (fpConnect(Fd, psockaddr(@IA), SizeOf(IA)) <> 0) then
      begin fpClose(Fd); Fd := -1 end;
    end;
  end;
  Result := Fd >= 0;
  if not Result then Error := 'cannot reach the display ' + Disp;
end;

{ Picks the MIT cookie for this display out of the Xauthority file. }
procedure TX11Window.Auth(const Num: AnsiString; out Name, Data: RawByteString);
var
  F: RawByteString;
  P, I, Fam: LongInt;
  X: array[0..3] of RawByteString;
  S: AnsiString;
begin
  Name := ''; Data := '';
  S := EnvStr('XAUTHORITY');
  if S = '' then S := JoinPath(HomeDir, '.Xauthority');
  if not LoadBytes(S, 1024 * 1024, F) then Exit;
  P := 1;
  while P + 1 <= Length(F) do
  begin
    Fam := Ord(F[P]) shl 8 or Ord(F[P + 1]);
    Inc(P, 2);
    for I := 0 to 3 do
    begin
      if P + 1 > Length(F) then Exit;
      X[I] := Copy(F, P + 2, Ord(F[P]) shl 8 or Ord(F[P + 1]));
      Inc(P, 2 + (Ord(F[P]) shl 8 or Ord(F[P + 1])));
    end;
    if (X[2] = 'MIT-MAGIC-COOKIE-1') and ((X[1] = Num) or (X[1] = '')) then
    begin
      Name := X[2]; Data := X[3];
      if (Fam = 256) or (Fam = 65535) then Exit;    { local or wildcard entry }
    end;
  end;
end;

function TX11Window.Handshake(const Num: AnsiString): Boolean;
var
  AN, AD: RawByteString;
  Hd, B: TBytes_;
  N, O, I, J, NF, NS, ND, NV: LongInt;
  D: Byte;
  V: LongWord;
  Found: Boolean;
begin
  Result := False;
  Auth(Num, AN, AD);
  SetLength(Out_, 0);
  P8({$IFDEF ENDIAN_LITTLE}$6C{$ELSE}$42{$ENDIF}); P8(0);
  P16(11); P16(0); P16(Length(AN)); P16(Length(AD)); P16(0);
  PStr(AN); PStr(AD);
  if not WriteF(Fd, @Out_[0], Length(Out_)) then Exit;
  SetLength(Hd, 8);
  if not ReadN(@Hd[0], 8) then Exit;
  N := G16(Hd, 6) * 4;
  SetLength(B, N);
  if (N > 0) and not ReadN(@B[0], N) then Exit;
  if Hd[0] <> 1 then
  begin
    SetString(Error, PChar(@B[0]), Hd[1]);
    Error := 'the display refused the connection: ' + Trim(Error);
    Exit;
  end;
  IdBase := G32(B, 4); IdMask := G32(B, 8);
  MaxReq := LongInt(G16(B, 18)) * 4;
  NS := B[20]; NF := B[21];
  SwapPix := (B[22] = 0) <> {$IFDEF ENDIAN_LITTLE}True{$ELSE}False{$ENDIF};
  KeyMin := B[26]; KeyMax := B[27];
  O := 32 + (G16(B, 16) + 3) and not 3 + NF * 8;
  if NS = 0 then Exit;
  Root := G32(B, O);
  Visual := G32(B, O + 32);
  Depth := B[O + 38];
  ND := B[O + 39];
  { take a 24-bit TrueColor visual, preferring the root's own }
  Found := False;
  Inc(O, 40);
  V := Visual;
  for I := 1 to ND do
  begin
    D := B[O]; NV := G16(B, O + 2);
    Inc(O, 8);
    for J := 1 to NV do
    begin
      if (D = 24) and (B[O + 4] = 4) and (G32(B, O + 8) = $FF0000) and
         (not Found or (G32(B, O) = V)) then
      begin Visual := G32(B, O); Depth := 24; Found := True end;
      Inc(O, 24);
    end;
  end;
  if not Found then begin Error := 'the display has no 24-bit colour mode'; Exit end;
  Result := True;
end;

function TX11Window.Atom(const Name: AnsiString): LongWord;
var
  B: TBytes_;
begin
  Req(16, 0); P16(Length(Name)); P16(0); PStr(Name); Send;
  if Reply(B) then Result := G32(B, 8) else Result := 0;
end;

procedure TX11Window.Prop(Prop_, Typ: LongWord; Fmt: Byte; Count: LongInt; const S: RawByteString);
begin
  Req(18, 0); P32(Win); P32(Prop_); P32(Typ); P8(Fmt); P8(0); P16(0); P32(Count); PStr(S);
  Send;
end;

function TX11Window.GetProp(W_, Prop_: LongWord; Del: Boolean): RawByteString;
var
  B: TBytes_;
  N: LongInt;
begin
  Result := '';
  Req(20, Ord(Del)); P32(W_); P32(Prop_); P32(0); P32(0); P32(1024 * 1024); Send;
  if not Reply(B) then Exit;
  N := G32(B, 16) * (B[1] div 8);
  if (N > 0) and (32 + N <= Length(B)) then SetString(Result, PChar(@B[32]), N);
end;

procedure TX11Window.LoadKeys;
var
  B: TBytes_;
  I, N: LongInt;
begin
  Req(101, 0); P8(KeyMin); P8(KeyMax - KeyMin + 1); P16(0); Send;
  if not Reply(B) then Exit;
  SymsPer := B[1];
  N := G32(B, 4);
  SetLength(Syms, N);
  for I := 0 to N - 1 do Syms[I] := G32(B, 32 + I * 4);
end;

function TX11Window.Open(const Title: AnsiString; AW, AH: Integer): Boolean;
var
  Num, S, Disp: AnsiString;
  P, V, C: LongInt;
begin
  Disp := EnvStr('DISPLAY');
  Result := Conn(Disp, Num) and Handshake(Num);
  if not Result then Exit;
  Scale := 1;
  S := GetProp(Root, 23, False);              { RESOURCE_MANAGER carries Xft.dpi }
  P := Pos('Xft.dpi:', S);
  if P > 0 then
  begin
    S := Trim(Copy(S, P + 8, 12));
    P := 1;
    while (P <= Length(S)) and (S[P] in ['0'..'9']) do Inc(P);
    Val(Copy(S, 1, P - 1), V, C);
    if (C = 0) and (V >= 72) and (V <= 480) then Scale := V / 96;
  end;
  Val(EnvStr('GDK_SCALE'), V, C);
  if (C = 0) and (V >= 2) and (V <= 4) and (Scale < V) then Scale := V;
  W := Round(AW * Scale); H := Round(AH * Scale);
  Win := NewId; Gc := NewId; Cmap := NewId;
  Req(78, 0); P32(Cmap); P32(Root); P32(Visual); Send;
  Req(1, Depth); P32(Win); P32(Root); P16(0); P16(0); P16(W); P16(H); P16(0); P16(1); P32(Visual);
  P32($0002 or $0008 or $0800 or $2000);      { back pixel, border, events, colormap }
  P32(0); P32(0);
  P32($1 or $2 or $4 or $8 or $40 or $8000 or $20000 or $200000);
  P32(Cmap); Send;
  Req(55, 0); P32(Gc); P32(Win); P32(0); Send;
  AProtocols := Atom('WM_PROTOCOLS'); ADelete := Atom('WM_DELETE_WINDOW');
  AClip := Atom('CLIPBOARD'); AUtf8 := Atom('UTF8_STRING'); ATargets := Atom('TARGETS');
  AProp := Atom('DNR_SELECTION'); ANetName := Atom('_NET_WM_NAME'); ANetIcon := Atom('_NET_WM_ICON');
  SetString(S, PChar(@ADelete), 4);
  Prop(AProtocols, 4, 32, 1, S);
  Prop(67, 31, 8, 8, 'dnr'#0'DNR'#0);         { WM_CLASS }
  SetTitle(Title);
  LoadKeys;
  Result := Fd >= 0;
end;

destructor TX11Window.Destroy;
begin
  if Fd >= 0 then fpClose(Fd);
  inherited Destroy;
end;

procedure TX11Window.SetTitle(const S: AnsiString);
begin
  Prop(39, 31, 8, Length(S), S);
  Prop(ANetName, AUtf8, 8, Length(S), S);
end;

procedure TX11Window.SetIcon(OnBlack, OnWhite: TCanvas);
var
  S: RawByteString;
  P: PLongWord;
  I: Integer;
begin
  SetLength(S, (Length(OnBlack.Pix) + 2) * 4);
  P := PLongWord(@S[1]);
  P[0] := OnBlack.W; P[1] := OnBlack.H;
  for I := 0 to High(OnBlack.Pix) do P[I + 2] := IconPixel(OnBlack.Pix[I], OnWhite.Pix[I]);
  Prop(ANetIcon, 6, 32, Length(OnBlack.Pix) + 2, S);
end;

{ Sends only the rows that changed, narrowed to the changed columns. Moving the
  cursor costs a few kilobytes, which keeps ssh -X usable. }
procedure TX11Window.Present(C: TCanvas);
var
  Y, Y0, X0, X1, L, R, Rows, N, J, O, I: LongInt;
  Full: Boolean;
  A, B: PLongWord;
begin
  if Fd < 0 then Exit;
  Full := (PW <> C.FW) or (PH <> C.FH) or not Mapped;
  if not Mapped then
  begin
    Req(8, 0); P32(Win); Send;
    Mapped := True;
  end;
  if Length(Prev) <> Length(C.Pix) then SetLength(Prev, Length(C.Pix));
  PW := C.FW; PH := C.FH;
  Y := 0;
  while Y < C.FH do
  begin
    A := @C.Pix[Y * C.FW]; B := @Prev[Y * C.FW];
    if not Full and (CompareDWord(A^, B^, C.FW) = 0) then begin Inc(Y); Continue end;
    Y0 := Y; X0 := C.FW; X1 := 0;
    repeat
      if Full then begin X0 := 0; X1 := C.FW end
      else begin
        L := 0; while (L < C.FW) and (A[L] = B[L]) do Inc(L);
        if L = C.FW then Break;
        R := C.FW; while A[R - 1] = B[R - 1] do Dec(R);
        if L < X0 then X0 := L;
        if R > X1 then X1 := R;
      end;
      Inc(Y);
      Rows := Y - Y0;
      if Y < C.FH then begin A := @C.Pix[Y * C.FW]; B := @Prev[Y * C.FW] end;
    until (Y >= C.FH) or ((Rows + 1) * C.FW * 4 + 24 > MaxReq);
    Rows := Y - Y0;
    N := X1 - X0;
    Req(72, 2); P32(Win); P32(Gc); P16(N); P16(Rows); P16(X0); P16(Y0); P8(0); P8(Depth); P16(0);
    O := Length(Out_);
    SetLength(Out_, O + Rows * N * 4);
    for J := 0 to Rows - 1 do
      Move(C.Pix[(Y0 + J) * C.FW + X0], Out_[O + J * N * 4], N * 4);
    if SwapPix then
      for I := 0 to Rows * N - 1 do
        PLongWord(@Out_[O + I * 4])^ := SwapEndian(PLongWord(@Out_[O + I * 4])^);
    Send;
  end;
  Move(C.Pix[0], Prev[0], Length(Prev) * 4);
end;

{ ---- input ---- }

function TX11Window.Sym(Code, Col: Integer): LongWord;
var
  I: Integer;
begin
  Result := 0;
  if (Col >= SymsPer) or (Code < KeyMin) then Exit;
  I := (Code - KeyMin) * SymsPer + Col;
  if I <= High(Syms) then Result := Syms[I];
end;

function SymToUni(S: LongWord): LongWord;
const
  Koi: array[0..31] of Word = ($44E, $430, $431, $446, $434, $435, $444, $433, $445, $438, $439,
    $43A, $43B, $43C, $43D, $43E, $43F, $44F, $440, $441, $442, $443, $436, $432, $44C, $44B,
    $437, $448, $44D, $449, $447, $44A);
begin
  Result := 0;
  case S of
    $20..$7E, $A0..$FF: Result := S;
    $6C0..$6DF: Result := Koi[S - $6C0];
    $6E0..$6FF: Result := Koi[S - $6E0] - 32;
    $6A3: Result := $451;  $6B3: Result := $401;
    $6A4: Result := $454;  $6B4: Result := $404;
    $6A6: Result := $456;  $6B6: Result := $406;
    $6A7: Result := $457;  $6B7: Result := $407;
    $6AD: Result := $491;  $6BD: Result := $490;
    $6B0: Result := $2116;
    $7C1..$7D1: Result := $391 + S - $7C1;
    $7D2: Result := $3A3;
    $7D4..$7D9: Result := $3A4 + S - $7D4;
    $7E1..$7F1: Result := $3B1 + S - $7E1;
    $7F2: Result := $3C3;  $7F3: Result := $3C2;
    $7F4..$7F9: Result := $3C4 + S - $7F4;
    $20AC: Result := $20AC;
    $FFAA: Result := Ord('*'); $FFAB: Result := Ord('+'); $FFAD: Result := Ord('-');
    $FFAE: Result := Ord('.'); $FFAF: Result := Ord('/'); $FFB0..$FFB9: Result := S - $FFB0 + 48;
  else
    if S and $FF000000 = $01000000 then Result := S and $FFFFFF;
  end;
end;

function SymToKey(S: LongWord): Word;
begin
  case S of
    $FF08: Result := kkBack;            $FF09, $FE20: Result := kkTab;
    $FF0D, $FF8D: Result := kkEnter;    $FF1B: Result := kkEsc;
    $FFBE..$FFC9: Result := kkF1 + S - $FFBE;
    $FF50, $FF95: Result := kkHome;     $FF51, $FF96: Result := kkLeft;
    $FF52, $FF97: Result := kkUp;       $FF53, $FF98: Result := kkRight;
    $FF54, $FF99: Result := kkDown;     $FF55, $FF9A: Result := kkPgUp;
    $FF56, $FF9B: Result := kkPgDn;     $FF57, $FF9C: Result := kkEnd;
    $FF63, $FF9E: Result := kkIns;      $FFFF, $FF9F: Result := kkDel;
    $FFAA: Result := kkStar;            $FFAB: Result := kkPlus;
    $FFAD: Result := kkMinus;
    $FFB0..$FFB9: Result := 48 + S - $FFB0;
    $61..$7A: Result := S - 32;
    $20..$60, $7B..$7E: Result := S;
  else Result := 0;
  end;
end;

procedure TX11Window.OnKey(const B: TBytes_; Down: Boolean);
var
  Code, St, Grp, Sh, K, C: Integer;
  S, U: LongWord;
  M, MK: Byte;
  E: TEvent;
begin
  Code := B[1]; St := G16(B, 28);
  Grp := (St shr 13) and 3;
  if Grp > 1 then Grp := 0;
  Sh := St and 1;
  M := 0;
  if St and 1 <> 0 then M := M or kmShift;
  if St and 4 <> 0 then M := M or kmCtrl;
  if St and 8 <> 0 then M := M or kmAlt;
  S := Sym(Code, 0);
  MK := 0;
  case S of
    $FFE1, $FFE2: MK := kmShift;
    $FFE3, $FFE4: MK := kmCtrl;
    $FFE9, $FFEA: MK := kmAlt;
  end;
  if MK <> 0 then
  begin
    if Down then M := M or MK else M := M and not MK;
    E := Default(TEvent);
    E.Kind := evMods; E.Mods := M;
    Push(E);
    Exit;
  end;
  if not Down then Exit;
  { keypad digits depend on NumLock }
  if (Sym(Code, 1) >= $FFB0) and (Sym(Code, 1) <= $FFB9) and (St and 16 <> 0) and (Sh = 0) then
    S := Sym(Code, 1);
  { shortcuts follow the Latin letter on the key even in a Cyrillic layout }
  K := SymToKey(S);
  for C := 1 to SymsPer - 1 do if K = 0 then K := SymToKey(Sym(Code, C));
  if K <> 0 then PushKey(K, M);
  if M and (kmCtrl or kmAlt) <> 0 then Exit;
  if (S < $FFAA) or (S > $FFB9) then
  begin
    C := Grp * 2;
    if St and 128 <> 0 then Inc(C, 4);
    S := Sym(Code, C + Sh);
    if S = 0 then S := Sym(Code, C);
    if (S = 0) and (Grp > 0) then S := Sym(Code, Sh);
  end;
  U := SymToUni(S);
  if U = 0 then Exit;
  if (St and 2 <> 0) then           { CapsLock inverts Shift for letters }
  begin
    if (U >= 97) and (U <= 122) or (U >= $430) and (U <= $44F) then Dec(U, 32)
    else if (U >= 65) and (U <= 90) or (U >= $410) and (U <= $42F) then Inc(U, 32);
  end;
  PushText(Utf8Of(U), M);
end;

procedure TX11Window.OnEvent(const B: TBytes_);
var
  M: Byte;
  E: TEvent;
  Tgt, Prp: LongWord;
  S: RawByteString;

  function MouseMods: Byte;
  var
    St: Word;
  begin
    St := G16(B, 28);
    Result := (St and 1) or ((St and 4) shr 1) or ((St and 8) shr 1);
  end;

begin
  case B[0] and $7F of
    2: OnKey(B, True);
    3: OnKey(B, False);
    4: begin
         M := MouseMods;
         case B[1] of
           1: PushMouse(evDown, G16(B, 24), G16(B, 26), 1, 0, M);
           2: PushMouse(evDown, G16(B, 24), G16(B, 26), 3, 0, M);
           3: PushMouse(evDown, G16(B, 24), G16(B, 26), 2, 0, M);
           4: PushMouse(evWheel, G16(B, 24), G16(B, 26), 0, 3, M);
           5: PushMouse(evWheel, G16(B, 24), G16(B, 26), 0, -3, M);
         end;
       end;
    5: if B[1] <= 3 then PushMouse(evUp, G16(B, 24), G16(B, 26), 1, 0, MouseMods);
    6: PushMouse(evMove, SmallInt(G16(B, 24)), SmallInt(G16(B, 26)),
                 Ord(G16(B, 28) and $100 <> 0), 0, MouseMods);
    9, 10:
       begin
         E := Default(TEvent);
         E.Kind := evFocus; E.Key := Ord(B[0] and $7F = 9);
         Push(E);
       end;
    12: begin PW := 0; PushKind(evPaint) end;
    22: if (G16(B, 20) <> W) or (G16(B, 22) <> H) then
        begin
          W := G16(B, 20); H := G16(B, 22);
          PushKind(evSize);
        end;
    29: ClipText := '';
    30: begin
          { another program asks for our clipboard }
          Tgt := G32(B, 20); Prp := G32(B, 24);
          if Prp = 0 then Prp := Tgt;
          Req(18, 0); P32(G32(B, 12)); P32(Prp);
          if Tgt = ATargets then
          begin
            SetLength(S, 8);
            PLongWord(@S[1])^ := ATargets; PLongWord(@S[5])^ := AUtf8;
            P32(4); P8(32); P8(0); P16(0); P32(2); PStr(S); Send;
          end
          else if (Tgt = AUtf8) and (Length(ClipText) + 24 < MaxReq) then
          begin
            P32(AUtf8); P8(8); P8(0); P16(0); P32(Length(ClipText)); PStr(ClipText); Send;
          end
          else Prp := 0;
          Req(25, 0); P32(G32(B, 12)); P32(0);
          P8(31); P8(0); P16(0); P32(G32(B, 4)); P32(G32(B, 12)); P32(G32(B, 16)); P32(Tgt); P32(Prp);
          P32(0); P32(0); Send;
        end;
    33: if (G32(B, 8) = AProtocols) and (G32(B, 12) = ADelete) then PushKind(evClose);
    34: LoadKeys;
  end;
end;

procedure TX11Window.Pump(TimeoutMs: Integer);
var
  B: TBytes_;
  I: Integer;
  L: array of TBytes_;
begin
  L := Pend;
  Pend := nil;
  for I := 0 to High(L) do OnEvent(L[I]);
  if QN > 0 then TimeoutMs := 0;
  while Ready(TimeoutMs) do
  begin
    if not ReadPacket(B) then Exit;
    if B[0] > 1 then OnEvent(B);
    TimeoutMs := 0;
    if QN > 200 then Exit;
  end;
end;

procedure TX11Window.SetClip(const S: AnsiString);
begin
  ClipText := S;
  Req(22, 0); P32(Win); P32(AClip); P32(0); Send;
end;

function TX11Window.GetClip: AnsiString;
var
  B: TBytes_;
  T: QWord;
begin
  Result := ClipText;
  if Result <> '' then Exit;       { we own the selection }
  Req(24, 0); P32(Win); P32(AClip); P32(AUtf8); P32(AProp); P32(0); Send;
  T := NowMs;
  while (NowMs - T < 600) and Ready(100) do
  begin
    if not ReadPacket(B) then Exit;
    if B[0] and $7F = 31 then
    begin
      if G32(B, 20) <> 0 then Result := GetProp(Win, AProp, True);
      Exit;
    end;
    if B[0] > 1 then begin SetLength(Pend, Length(Pend) + 1); Pend[High(Pend)] := B end;
  end;
end;

function CreateNativeWindow: TWindow;
begin
  Result := TX11Window.Create;
end;
