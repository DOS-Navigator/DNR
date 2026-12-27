{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - music
//
//  What is the same in both interfaces: the list of songs, which one is next,
//  and where one is in it. A second process of dn plays them, the document
//  engine: see dngpdf.pas and tools/bundle/office/src/music.rs. It has the
//  next song ready before the end of this one, so there is no gap, and it
//  goes on while dn does something else.
//
//  Nothing here waits for that process: requests stand in a line, and Tick
//  looks for the answers.
//
/////////////////////////////////////////////////////////////////////////}
unit dngmus;
{$MODE OBJFPC}{$H+}

interface

uses dngpdf, dngfs;

const
  MusBands = 32;

type
  TSong = record
    Path, Title, Artist, Album, Year, Track, Kind: AnsiString;
    Long: Double;                        { seconds, 0 = nobody knows }
    Rate, Channels, Bits: Integer;
    Known, Bad, Cover: Boolean;          { its tags were read; it cannot be played }
    Why: AnsiString;
  end;

  TMusOrder = (moOnce, moAll, moOne, moMixed);
  TMusAsk = (maState, maPlay, maNext, maSeek, maVolume, maOther, maLook);

  TMusic = class
  private
    Doc: TPdfDoc;
    Line: array of record K: TMusAsk; Song: Integer; V: TStrings_ end;
    Now: TMusAsk; NowSong: Integer;      { what the engine is busy with }
    Busy_, Fresh: Boolean;               { Fresh: a song was asked for, so what it says is of the one before }
    Number: Integer;                     { of the song that is heard, as the engine counts }
    Queued, Before: Integer;             { the songs after and before it, as the engine has them; -1 none, -2 none on purpose }
    Taken: Boolean;                      { the engine reads the next one already }
    Mixed: array of Integer;
    StateAt, LookAt: QWord;
    Way: Integer;                        { where to go on when a song cannot be played; 0 = nowhere }
    NewEngine: Boolean;
    Hush: QWord;                         { shown before the engine said it: do not go back until then }
    procedure Put(K: TMusAsk; Song: Integer; const V: array of AnsiString);
    procedure Drop(K: TMusAsk);
    function  Asked(K: TMusAsk): Boolean;
    procedure Heard(const R: RawByteString);
    procedure Tags(var S: TSong; const R: RawByteString);
    procedure Failed(const Why: AnsiString);
    procedure Broken;
    procedure Queue;
    procedure Mix;
    procedure Start(I: Integer; At: Double; Paused: Boolean);
  public
    Songs: array of TSong;
    At_: Integer;                        { the one that is heard or was last; -1 = none }
    Playing, Ended: Boolean;
    Pos, Long: Double;                   { seconds }
    Volume: Integer;                     { 0 to 100 }
    Order: TMusOrder;
    Problem: AnsiString;                 { one sentence without its full stop }
    Bands: array[0..MusBands - 1] of Integer;    { how loud each pitch is now, 0 to 99 }
    Watched: Boolean;                    { somebody looks: tell more often }
    LookFrom, LookCount: Integer;        { the songs on the screen, whose tags are wanted }

    constructor Create;
    destructor Destroy; override;
    { These songs, beginning with one of them. Does the same go on, when it is heard already? }
    procedure Open(const Files: TStrings_; First: Integer);
    procedure Play(I: Integer);
    procedure Toggle;                    { play and pause }
    { 1 or -1. Back goes to the beginning first. False: there is no other one }
    function  Next(Dir: Integer): Boolean;
    procedure Jump(By: Double);
    procedure SeekTo(T: Double);
    procedure Louder(By: Integer);
    procedure NextOrder;
    { True: something is different on the screen now }
    function  Tick: Boolean;
    function  Settled: Boolean;          { nothing was asked that is not answered yet }
    function  Wait: Integer;             { milliseconds until the next Tick is due }
    function  Shown(I: Integer): AnsiString;     { the title, or the name of the file }
    function  By(I: Integer): AnsiString;        { "Artist, Album" }
    function  Facts(I: Integer): AnsiString;     { "FLAC, 96 kHz, 24 bits" }
    function  HasList: Boolean;
  end;

const
  MusOrders: array[TMusOrder] of AnsiString = ('In order', 'Repeat all', 'Repeat this song', 'Mixed');

function IsSong(const Path: AnsiString): Boolean;
function IsPlaylist(const Path: AnsiString): Boolean;
{ The files that a playlist names and that are there }
function ReadPlaylist(const Path: AnsiString): TStrings_;
{ "3:07", "1:02:03" }
function TimeText(T: Double): AnsiString;

implementation

uses SysUtils, Math;

function IsSong(const Path: AnsiString): Boolean;
begin
  case ExtOf(NameOf(Path)) of
    'mp3', 'mp2', 'mp1', 'flac', 'ogg', 'oga', 'opus', 'm4a', 'm4b', 'm4r', 'aac', 'wav', 'wave', 'aif', 'aiff', 'aifc', 'caf', 'mka': Result := True;
  else Result := False;
  end;
end;

function IsPlaylist(const Path: AnsiString): Boolean;
begin
  case ExtOf(NameOf(Path)) of
    'm3u', 'm3u8', 'pls': Result := True;
  else Result := False;
  end;
end;

function TimeText(T: Double): AnsiString;
var
  N: Int64;
begin
  if T < 0 then T := 0;
  N := Trunc(Min(T, 360000));
  Result := IntToStr(N mod 60);
  if Length(Result) = 1 then Result := '0' + Result;
  Result := IntToStr(N div 60 mod 60) + ':' + Result;
  if N >= 3600 then
  begin
    if N div 60 mod 60 < 10 then Result := '0' + Result;
    Result := IntToStr(N div 3600) + ':' + Result;
  end;
end;

{ Old playlists are in the letters of some Windows; most of those that matter are Latin-1 }
function Readable(const S: AnsiString): AnsiString;
var
  I, N: Integer;
begin
  I := 1;
  while I <= Length(S) do
  begin
    case Ord(S[I]) of
      0..$7F: N := 0;
      $C2..$DF: N := 1;
      $E0..$EF: N := 2;
      $F0..$F4: N := 3;
    else Break;
    end;
    Inc(I);
    while (N > 0) and (I <= Length(S)) and (Ord(S[I]) and $C0 = $80) do begin Inc(I); Dec(N) end;
    if N > 0 then begin I := 0; Break end;
  end;
  if I > Length(S) then Exit(S);
  Result := '';
  for I := 1 to Length(S) do
    if S[I] < #$80 then Result := Result + S[I]
    else Result := Result + AnsiChar($C0 or Ord(S[I]) shr 6) + AnsiChar($80 or Ord(S[I]) and $3F);
end;

function ReadPlaylist(const Path: AnsiString): TStrings_;
var
  Raw: RawByteString;
  L: AnsiString;
  P, I, N: Integer;
begin
  Result := nil;
  if not LoadBytes(Path, 8 * 1024 * 1024, Raw) then Exit;
  if Copy(Raw, 1, 3) = #$EF#$BB#$BF then Delete(Raw, 1, 3);
  P := 1; N := 0;
  while P <= Length(Raw) do
  begin
    L := Trim(NextLine(Raw, P));
    if ExtOf(NameOf(Path)) = 'pls' then
    begin
      I := System.Pos('=', L);
      if (I = 0) or (LowerCase(Copy(L, 1, 4)) <> 'file') then Continue;
      Delete(L, 1, I);
      L := Trim(L);
    end;
    if (L = '') or (L[1] = '#') then Continue;
    L := Readable(L);
    if LowerCase(Copy(L, 1, 8)) = 'file:///' then
    begin
      Delete(L, 1, 7);
      I := 1;
      while I <= Length(L) - 2 do
      begin
        if (L[I] = '%') and (StrToIntDef('$' + Copy(L, I + 1, 2), -1) >= 0) then
        begin
          L[I] := AnsiChar(StrToInt('$' + Copy(L, I + 1, 2)));
          Delete(L, I + 1, 2);
        end;
        Inc(I);
      end;
{$IFDEF MSWINDOWS}
      Delete(L, 1, 1);
{$ENDIF}
    end;
    { from the network it would be another matter }
    if System.Pos('://', L) > 0 then Continue;
{$IFNDEF MSWINDOWS}
    if not Exists(FullPath(L, ParentOf(Path))) then L := StringReplace(L, '\', '/', [rfReplaceAll]);
{$ENDIF}
    L := FullPath(L, ParentOf(Path));
    if not IsSong(L) or not Exists(L) then Continue;
    if N = Length(Result) then SetLength(Result, N * 2 + 16);
    Result[N] := L;
    Inc(N);
    if N >= 20000 then Break;
  end;
  SetLength(Result, N);
end;

{ ===== the player ======================================================= }

constructor TMusic.Create;
begin
  inherited Create;
  Doc := TPdfDoc.Create;
  At_ := -1; Queued := -1; Before := -1;
  Volume := 100;
  NewEngine := True;
  Randomize;
end;

destructor TMusic.Destroy;
begin
  Doc.Free;
  inherited Destroy;
end;

procedure TMusic.Put(K: TMusAsk; Song: Integer; const V: array of AnsiString);
var
  N, I: Integer;
begin
  N := Length(Line);
  SetLength(Line, N + 1);
  Line[N].K := K;
  Line[N].Song := Song;
  SetLength(Line[N].V, Length(V));
  for I := 0 to High(V) do Line[N].V[I] := V[I];
end;

{ Only the last one of a kind counts }
procedure TMusic.Drop(K: TMusAsk);
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(Line) do
    if Line[I].K <> K then begin Line[N] := Line[I]; Inc(N) end;
  SetLength(Line, N);
end;

function Decimal(T: Double): AnsiString;
begin
  Str(T: 0: 2, Result);
end;

procedure TMusic.Start(I: Integer; At: Double; Paused: Boolean);
begin
  if Doc.Gone then begin Doc.Free; Doc := TPdfDoc.Create; Busy_ := False; NewEngine := True end;
  if NewEngine then begin Line := nil; Number := 0; Put(maVolume, 0, ['music-volume', IntToStr(Volume)]); NewEngine := False end;
  Drop(maPlay); Drop(maNext); Drop(maSeek);
  At_ := I;
  Pos := At; Long := Songs[I].Long;
  Playing := not Paused; Ended := False;
  Problem := '';
  Queued := -1; Before := -1; Taken := False; Fresh := True;
  FillChar(Bands, SizeOf(Bands), 0);
  if Paused then Put(maPlay, I, ['music', Plain_(Songs[I].Path), Decimal(At), '1'])
  else Put(maPlay, I, ['music', Plain_(Songs[I].Path), Decimal(At)]);
end;

procedure TMusic.Open(const Files: TStrings_; First: Integer);
var
  Same: Boolean;
  I, J: Integer;
  Was: array of TSong;
begin
  Was := nil;
  if Files = nil then Exit;
  Same := (At_ >= 0) and not Ended and not Songs[At_].Bad and SameName(Songs[At_].Path, Files[First]);
  Was := Songs;
  Songs := nil;
  SetLength(Songs, Length(Files));
  J := 0;
  for I := 0 to High(Files) do
  begin
    { mostly it is the same folder again }
    if (J < Length(Was)) and (Was[J].Path = Files[I]) then begin Songs[I] := Was[J]; Inc(J) end
    else Songs[I].Path := Files[I];
    Songs[I].Bad := False;
  end;
  Mixed := nil;
  Way := 0;
  LookFrom := First;
  if not Same then begin Start(First, 0, False); Exit end;
  { the numbers are others now, and maybe what follows }
  At_ := First; Before := -1;
  if Taken then
  begin
    I := High(Songs);
    while (I >= 0) and (Songs[I].Path <> Was[Queued].Path) do Dec(I);
    Queued := I;
  end
  else begin Queued := -1; Drop(maNext) end;
  if not Playing then Toggle;
end;

procedure TMusic.Play(I: Integer);
begin
  if (I < 0) or (I > High(Songs)) then Exit;
  Songs[I].Bad := False;
  Way := 0;
  Start(I, 0, False);
end;

procedure TMusic.Toggle;
begin
  if At_ < 0 then Exit;
  if Doc.Gone or (Problem <> '') and not Playing then begin Songs[At_].Bad := False; Way := 0; Start(At_, Pos, False); Exit end;
  Playing := not Playing;
  if Playing and Ended then begin Ended := False; Pos := 0 end;
  Put(maOther, 0, ['music-pause', IntToStr(Ord(not Playing))]);
  Hush := NowMs + 1000;
end;

procedure TMusic.Mix;
var
  I, J, K: Integer;
begin
  if Length(Mixed) = Length(Songs) then Exit;
  SetLength(Mixed, Length(Songs));
  for I := 0 to High(Mixed) do Mixed[I] := I;
  for I := High(Mixed) downto 1 do
  begin
    J := Random(I + 1);
    K := Mixed[I]; Mixed[I] := Mixed[J]; Mixed[J] := K;
  end;
  { the one that is heard is the first }
  for I := 0 to High(Mixed) do if Mixed[I] = At_ then begin Mixed[I] := Mixed[0]; Mixed[0] := At_; Break end;
end;

{ The song after or before another one that can be played, or -1. Asked: somebody wants another one now }
function After(M: TMusic; I, Dir: Integer; Asked: Boolean): Integer;
var
  N, K: Integer;
begin
  Result := I;
  if (M.Order = moOne) and not Asked then begin if M.Songs[I].Bad then Result := -1; Exit end;
  K := I;
  if M.Order = moMixed then
  begin
    M.Mix;
    for K := 0 to High(M.Mixed) do if M.Mixed[K] = I then Break;
  end;
  for N := 1 to Length(M.Songs) do
  begin
    Inc(K, Dir);
    if (K < 0) or (K > High(M.Songs)) then
    begin
      if M.Order in [moOnce, moOne] then Exit(-1);
      K := (K + Length(M.Songs)) mod Length(M.Songs);
    end;
    if M.Order = moMixed then Result := M.Mixed[K] else Result := K;
    if not M.Songs[Result].Bad then Exit;
  end;
  Result := -1;
end;

function TMusic.Next(Dir: Integer): Boolean;
var
  I: Integer;
begin
  if At_ < 0 then Exit(False);
  Result := True;
  if (Dir < 0) and (Pos > 3) and not Ended then begin SeekTo(0); Exit end;
  I := After(Self, At_, Dir, True);
  if I < 0 then Exit(False);
  Way := Dir;
  Start(I, 0, not Playing and not Ended);
end;

procedure TMusic.Jump(By: Double);
begin
  SeekTo(Pos + By);
end;

procedure TMusic.SeekTo(T: Double);
begin
  if (At_ < 0) or Songs[At_].Bad then Exit;
  if (Long > 0) and (T > Long - 0.5) then T := Long - 0.5;
  if T < 0 then T := 0;
  Pos := T;
  if Ended then begin Ended := False; Playing := True end;
  Drop(maSeek);
  Put(maSeek, 0, ['music-seek', Decimal(T)]);
  Hush := NowMs + 1000;
end;

procedure TMusic.Louder(By: Integer);
begin
  Volume := EnsureRange(Volume + By, 0, 100);
  Drop(maVolume);
  Put(maVolume, 0, ['music-volume', IntToStr(Volume)]);
  Hush := NowMs + 1000;
end;

procedure TMusic.NextOrder;
begin
  if Order = High(TMusOrder) then Order := Low(TMusOrder) else Inc(Order);
  if Order = moMixed then Mixed := nil;
  if Taken then Exit;
  Drop(maNext);
  if (At_ >= 0) and not Fresh and not Ended then begin Queued := -1; Queue end;
end;

{ Tells the engine what comes after this song }
procedure TMusic.Queue;
begin
  Queued := After(Self, At_, 1, False);
  Drop(maNext);
  if Queued >= 0 then Put(maNext, Queued, ['music-next', Plain_(Songs[Queued].Path)])
  else begin Queued := -2; Put(maOther, 0, ['music-next']) end;
end;

procedure TMusic.Tags(var S: TSong; const R: RawByteString);
var
  P, I: Integer;
  L, K: AnsiString;
begin
  P := 1;
  while P <= Length(R) do
  begin
    L := NextLine(R, P);
    I := System.Pos(' ', L);
    if I = 0 then I := Length(L) + 1;
    K := Copy(L, 1, I - 1);
    Delete(L, 1, I);
    case K of
      'title': S.Title := L;
      'artist': S.Artist := L;
      'album': S.Album := L;
      'year': S.Year := L;
      'track': S.Track := L;
      'kind': S.Kind := L;
      'long': Val(L, S.Long, I);
      'rate': S.Rate := StrToIntDef(L, 0);
      'channels': S.Channels := StrToIntDef(L, 0);
      'bits': S.Bits := StrToIntDef(L, 0);
      'cover': S.Cover := L = '1';
    end;
  end;
end;

{ What the engine says about itself }
procedure TMusic.Heard(const R: RawByteString);
var
  P, I, N, Song, Next_: Integer;
  T: Double;
  L, K: AnsiString;
begin
  P := 1; Song := Number; Next_ := 0;
  while P <= Length(R) do
  begin
    L := NextLine(R, P);
    I := System.Pos(' ', L);
    if I = 0 then I := Length(L) + 1;
    K := Copy(L, 1, I - 1);
    Delete(L, 1, I);
    N := StrToIntDef(L, 0);
    case K of
      'song': Song := N;
      'at': begin Val(L, T, I); if NowMs >= Hush then Pos := T end;
      'long': Val(L, Long, I);
      'playing': if NowMs >= Hush then Playing := N <> 0;
      'ended': if NowMs >= Hush then Ended := N <> 0;
      'next': Next_ := N;
      'problem': if L <> '' then Problem := L;
      'bands':
        for I := 0 to MusBands - 1 do
        begin
          N := System.Pos(' ', L);
          if N = 0 then N := Length(L) + 1;
          Bands[I] := StrToIntDef(Copy(L, 1, N - 1), 0);
          Delete(L, 1, N);
        end;
    end;
  end;
  if Now = maPlay then Number := Song
  else if Song > Number then
  begin
    { the next one is heard }
    Number := Song;
    if Queued >= 0 then begin Before := At_; At_ := Queued end;
    Queued := -1; Taken := False;
  end
  else if Song < Number then
  begin
    { back into the one before }
    Number := Song;
    if Before >= 0 then begin Queued := At_; At_ := Before end;
    Before := -1; Taken := False;
  end;
  if (Now <> maNext) and (Queued >= 0) then Taken := Next_ = 0;
  if (Queued = -1) and not Ended then Queue;
end;

function TMusic.Asked(K: TMusAsk): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Line) do if Line[I].K = K then Exit(True);
  Result := False;
end;

procedure TMusic.Failed(const Why: AnsiString);
var
  I, From: Integer;
begin
  case Now of
    maPlay:
      begin
        From := NowSong;
        if (From <= High(Songs)) and (Copy(Why, 1, 1) <> '!') then begin Songs[From].Bad := True; Songs[From].Why := Why end;
        { somebody chose another one already }
        if Asked(maPlay) then Exit;
        Playing := False;
        Fresh := False;
        Problem := Why;
        { a device that is missing is not the fault of the song }
        if (Why <> '') and (Why[1] = '!') then begin Delete(Problem, 1, 1); Exit end;
        if From > High(Songs) then Exit;
        Problem := Shown(From) + ': ' + Why;
        if Way = 0 then Exit;
        I := After(Self, From, Way, True);
        if I >= 0 then Start(I, 0, False);
      end;
    maNext:
      if NowSong <= High(Songs) then
      begin
        Songs[NowSong].Bad := True; Songs[NowSong].Why := Why;
        Queue;
      end;
    maLook: if NowSong <= High(Songs) then begin Songs[NowSong].Known := True; Songs[NowSong].Bad := True; Songs[NowSong].Why := Why end;
    maSeek: begin Problem := Why; Hush := 0 end;
  end;
end;

{ The engine has ended, and a song must have been the reason }
procedure TMusic.Broken;
const
  Why = 'the player stopped at it. The file may be damaged';
begin
  if (Now in [maNext, maLook]) and (NowSong <= High(Songs)) and (NowSong <> At_) then
  begin
    { not the one that is heard, which goes on in a new one }
    Songs[NowSong].Known := True; Songs[NowSong].Bad := True; Songs[NowSong].Why := Why;
    if Playing or not Ended then Start(At_, Pos, not Playing);
    Exit;
  end;
  Now := maPlay; NowSong := At_; Line := nil;
  if Playing then Way := 1 else Way := 0;
  Failed(Why);
end;

function TMusic.Tick: Boolean;
var
  W: TPdfWhat;
  Good, Was: Boolean;
  R: RawByteString;
  I, N: Integer;
  T: QWord;
begin
  Result := False;
  if At_ < 0 then Exit;
  while Busy_ and Doc.Poll(W, Good, R) do
  begin
    Busy_ := False;
    if Doc.Gone then begin Broken; Exit(True) end;
    Was := Playing;
    if Now = maLook then
    begin
      { a slow disk must not keep the music waiting }
      T := NowMs;
      if T - LookAt > 300 then LookAt := T + 2000 else LookAt := T;
      if Good and (NowSong <= High(Songs)) then begin Tags(Songs[NowSong], R); Songs[NowSong].Known := True; Result := True end;
    end
    else if Good then
    begin
      if (Now = maPlay) and not Asked(maPlay) then begin Fresh := False; Hush := 0 end;
      if not Fresh then Heard(R);
      Result := Result or Watched or (Was <> Playing) or (Now <> maState);
    end;
    if not Good then begin Failed(Doc.Err); Result := True end;
  end;
  if Busy_ or Doc.Gone then Exit;
  if Line <> nil then
  begin
    Now := Line[0].K; NowSong := Line[0].Song;
    Doc.Post(pwPicture, Line[0].V);
    Busy_ := True;
    for I := 1 to High(Line) do Line[I - 1] := Line[I];
    SetLength(Line, Length(Line) - 1);
    Exit;
  end;
  T := NowMs;
  if Watched then N := 45 else N := 450;
  if Playing and (T >= StateAt + LongWord(N)) then
  begin
    StateAt := T;
    Now := maState; NowSong := At_;
    Doc.Post(pwPicture, ['music-state']);
    Busy_ := True;
    Exit;
  end;
  if T < LookAt then Exit;
  if not Songs[At_].Known then I := At_
  else begin
    I := Max(LookFrom, 0);
    while (I <= High(Songs)) and (I < LookFrom + LookCount) and Songs[I].Known do Inc(I);
    if not Watched or (I > High(Songs)) or (I >= LookFrom + LookCount) then Exit;
  end;
  Now := maLook; NowSong := I; LookAt := T;
  Doc.Post(pwPicture, ['music-look', Plain_(Songs[I].Path)]);
  Busy_ := True;
end;

function TMusic.Settled: Boolean;
var
  I: Integer;
begin
  Result := (At_ < 0) or Doc.Gone;
  if Result then Exit;
  if Busy_ or (Line <> nil) or not Songs[At_].Known then Exit;
  if Watched then
    for I := Max(LookFrom, 0) to Min(LookFrom + LookCount - 1, High(Songs)) do if not Songs[I].Known then Exit;
  Result := True;
end;

function TMusic.Wait: Integer;
begin
  if (At_ < 0) or Doc.Gone and not Playing then Exit(-1);
  if Busy_ or (Line <> nil) then Exit(10);
  if Watched then if Playing then Exit(30) else Exit(60);
  if Playing or not Songs[At_].Known then Result := 250 else Result := -1;
end;

function TMusic.Shown(I: Integer): AnsiString;
begin
  Result := Songs[I].Title;
  if Result = '' then Result := ChangeFileExt(NameOf(Songs[I].Path), '');
end;

function TMusic.By(I: Integer): AnsiString;
begin
  Result := Songs[I].Artist;
  if Songs[I].Album <> '' then
  begin
    if Result <> '' then Result := Result + ', ';
    Result := Result + Songs[I].Album;
  end;
end;

function TMusic.Facts(I: Integer): AnsiString;
begin
  with Songs[I] do
  begin
    if not Known or Bad then Exit('');
    if Copy(Kind, 1, 3) = 'pcm' then Result := 'PCM' else if Copy(Kind, 1, 5) = 'adpcm' then Result := 'ADPCM' else Result := UpperCase(Kind);
    if Kind = 'opus' then Result := 'Opus' else if Kind = 'vorbis' then Result := 'Vorbis';
    if Rate mod 1000 = 0 then Result := Result + ', ' + IntToStr(Rate div 1000) + ' kHz'
    else Result := Result + ', ' + FloatToStrF(Rate / 1000, ffFixed, 9, 1) + ' kHz';
    if Bits > 0 then Result := Result + ', ' + IntToStr(Bits) + ' bits';
    if Channels = 1 then Result := Result + ', mono' else if Channels > 2 then Result := Result + ', ' + IntToStr(Channels) + ' channels';
  end;
end;

function TMusic.HasList: Boolean;
begin
  Result := At_ >= 0;
end;

end.