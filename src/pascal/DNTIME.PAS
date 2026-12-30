{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revival (DNR) - the dates and times of files
//
//  Free Pascal turns the time of a file into a local one with the offset
//  of today, so in winter every file of the summer was an hour early. The
//  routines of the unit Dos that deal with such times are here once more,
//  with the offset of the day in question. A unit that uses them names
//  this one after Dos.
//
/////////////////////////////////////////////////////////////////////////}

unit DnTime;
{$MODE OBJFPC}
{$H-}

interface

uses Dos;

procedure FindFirst(const Path: PathStr; Attr: Word; var F: SearchRec);
procedure FindNext(var F: SearchRec);
procedure GetFTime(var F; var Time: LongInt);
procedure SetFTime(var F; Time: LongInt);

{$IFDEF UNIX}
{ Seconds since 1970 as a local time }
function LocalTimeOf(Epoch: Int64): TDateTime;
{ The clock says Epoch. dn may run while summer time begins or ends }
procedure ZoneTick(Epoch: Int64);
{$ENDIF}

implementation

{$IFDEF UNIX}
uses BaseUnix, Unix, UnixUtil, SysUtils;

var
  { when the offset changes, and to which kind; the kinds }
  Starts: array of LongInt;
  Kinds: array of Byte;
  Offs: array of LongInt;
  First: Integer = 0;                    { the kind of what is before all changes }
  NextTick: Int64 = 0;

{ Reads the table of a zone. The first part of the file has 32 bits, up to 2037 }
function ReadZone(const Name: AnsiString): Boolean;
var
  B: array of Byte;
  H: cInt;
  I, N, P, Times, Types: LongInt;

  function Long(At: LongInt): LongInt;
  begin
    Long := LongInt(LongWord(B[At]) shl 24 or LongWord(B[At + 1]) shl 16 or LongWord(B[At + 2]) shl 8 or B[At + 3]);
  end;

begin
  ReadZone := False;
  H := fpOpen(Name, O_RDONLY);
  if H < 0 then Exit;
  SetLength(B, 65536);
  N := 0;
  repeat
    I := fpRead(H, B[N], Length(B) - N);
    if I > 0 then Inc(N, I);
  until (I <= 0) or (N = Length(B));
  fpClose(H);
  if (N < 44) or (B[0] <> Ord('T')) or (B[1] <> Ord('Z')) or (B[2] <> Ord('i')) or (B[3] <> Ord('f')) then Exit;
  Times := Long(32); Types := Long(36);
  if (Times < 0) or (Times > 5000) or (Types < 1) or (Types > 256) or (44 + Times * 5 + Types * 6 > N) then Exit;
  SetLength(Starts, Times); SetLength(Kinds, Times); SetLength(Offs, Types);
  P := 44 + Times * 5;
  First := -1;
  for I := 0 to Types - 1 do
  begin
    Offs[I] := Long(P + I * 6);
    if (First < 0) and (B[P + I * 6 + 4] = 0) then First := I;
  end;
  if First < 0 then First := 0;
  for I := 0 to Times - 1 do
  begin
    Starts[I] := Long(44 + I * 4);
    Kinds[I] := B[44 + Times * 4 + I];
    if Kinds[I] >= Types then Kinds[I] := First;
  end;
  ReadZone := True;
end;

{ Seconds to add at that time }
function OffsetAt(Epoch: Int64): LongInt;
var
  A, B, M: Integer;
begin
  if Offs = nil then Exit(Tzseconds);
  A := 0; B := Length(Starts);
  while A < B do
  begin
    M := (A + B) div 2;
    if Starts[M] <= Epoch then A := M + 1 else B := M;
  end;
  if A = 0 then OffsetAt := Offs[First] else OffsetAt := Offs[Kinds[A - 1]];
end;

{ The zone of the clock. Free Pascal 3.2 follows TZ only behind a colon, and believes /etc/timezone, which can be out
  of date, more than /etc/localtime. The calendar has the same rule: here() in ical.rs }
procedure UnixZone;
var
  S, Dir: AnsiString;
begin
  S := SysUtils.GetEnvironmentVariable('TZ');
  if (S <> '') and (S[1] = ':') then Delete(S, 1, 1);
  if S <> '' then
  begin
    if S[1] <> '/' then
    begin
      Dir := SysUtils.GetEnvironmentVariable('TZDIR');
      if Dir = '' then Dir := '/usr/share/zoneinfo';
      S := Dir + '/' + S;
    end;
    if (Length(S) > 255) or not ReadZone(S) then S := '';
  end;
  if S = '' then
  begin
    S := '/etc/localtime';
    if not ReadZone(S) then Exit;
  end;
  Unix.ReadTimezoneFile(S);
{$IF declared(RefreshTZInfo)}
  { FreeBSD has a newer Free Pascal, 3.2.3, with another way to say it }
  Unix.RefreshTZInfo;
{$ELSE}
  ZoneTick(fpTime);
{$ENDIF}
end;

procedure ZoneTick(Epoch: Int64);
begin
{$IF not declared(RefreshTZInfo)}                { the newer one looks by itself }
  if (Epoch < NextTick) and (Epoch > NextTick - 60) or (Offs = nil) then Exit;
  NextTick := Epoch + 20;
  Tzseconds := OffsetAt(Epoch);
{$ENDIF}
end;

function LocalTimeOf(Epoch: Int64): TDateTime;
var
  D: Int64;
begin
  Inc(Epoch, OffsetAt(Epoch));
  D := Epoch div 86400;
  if Epoch mod 86400 < 0 then Dec(D);
  LocalTimeOf := 25569 + D + (Epoch - D * 86400) / 86400;
end;

{ Free Pascal said T. This turns it back in the way it was made }
function Real_(T: LongInt): LongInt;
var
  D: DateTime;
  E: Int64;
  Off: LongInt;
  X: TDateTime;
  Ms: Word;
begin
  Real_ := T;
  Dos.UnpackTime(T, D);
  if (D.Month = 0) or (D.Month > 12) or (D.Day = 0) then Exit;
  E := Dos.DTToUnixDate(D);
  Off := OffsetAt(E);
  if Off = Tzseconds then Exit;
  X := LocalTimeOf(E);
  DecodeDate(X, D.Year, D.Month, D.Day);
  DecodeTime(X, D.Hour, D.Min, D.Sec, Ms);
  Dos.PackTime(D, Real_);
end;

{ And what it has to be told so that T is what comes of it }
function Unreal(T: LongInt): LongInt;
var
  D: DateTime;
  L, E: Int64;
begin
  Unreal := T;
  Dos.UnpackTime(T, D);
  if (D.Month = 0) or (D.Month > 12) or (D.Day = 0) or (D.Day > 31) then Exit;
  L := Int64(GregorianToJulian(D.Year, D.Month, D.Day) - 2440588) * 86400 + LongInt(D.Hour) * 3600 + LongInt(D.Min) * 60 + D.Sec;
  E := L - OffsetAt(L - Tzseconds);
  E := L - OffsetAt(E);
  Dos.UnixDateToDt(E, D);
  Dos.PackTime(D, Unreal);
end;

{$ELSE}
uses Windows;

function TzSpecificLocalTimeToSystemTime(Zone: Pointer; const Local: TSystemTime; var Utc: TSystemTime): BOOL; stdcall; external 'kernel32.dll';
function SystemTimeToTzSpecificLocalTime(Zone: Pointer; const Utc: TSystemTime; var Local: TSystemTime): BOOL; stdcall; external 'kernel32.dll';

function Real_(T: LongInt): LongInt;
var
  L, U: TFileTime;
  A, B: TSystemTime;
  D, M: Word;
begin
  Real_ := T;
  if DosDateTimeToFileTime(Word(LongWord(T) shr 16), Word(T and $FFFF), L) and LocalFileTimeToFileTime(L, U) and
     FileTimeToSystemTime(U, A) and SystemTimeToTzSpecificLocalTime(nil, A, B) and
     SystemTimeToFileTime(B, L) and FileTimeToDosDateTime(L, D, M) then
    Real_ := LongInt(LongWord(D) shl 16 or M);
end;

function Unreal(T: LongInt): LongInt;
var
  L, U: TFileTime;
  A, B: TSystemTime;
  D, M: Word;
begin
  Unreal := T;
  if DosDateTimeToFileTime(Word(LongWord(T) shr 16), Word(T and $FFFF), L) and FileTimeToSystemTime(L, A) and
     TzSpecificLocalTimeToSystemTime(nil, A, B) and
     SystemTimeToFileTime(B, U) and FileTimeToLocalFileTime(U, L) and FileTimeToDosDateTime(L, D, M) then
    Unreal := LongInt(LongWord(D) shl 16 or M);
end;
{$ENDIF}

procedure FindFirst(const Path: PathStr; Attr: Word; var F: SearchRec);
begin
  Dos.FindFirst(Path, Attr, F);
  if DosError = 0 then F.Time := Real_(F.Time);
end;

procedure FindNext(var F: SearchRec);
begin
  Dos.FindNext(F);
  if DosError = 0 then F.Time := Real_(F.Time);
end;

procedure GetFTime(var F; var Time: LongInt);
begin
  Dos.GetFTime(F, Time);
  if DosError = 0 then Time := Real_(Time);
end;

procedure SetFTime(var F; Time: LongInt);
begin
  Dos.SetFTime(F, Unreal(Time));
end;

{$IFDEF UNIX}
initialization
  UnixZone;
{$ENDIF}
end.
