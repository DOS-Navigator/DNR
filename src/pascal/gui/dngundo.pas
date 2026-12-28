{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - taking back what was done to files
//
//  Every copy, move and renaming leaves a deed here. Taking one back is a
//  job like any other: copies go to the trash, and what was moved goes back.
//  What was replaced is gone, and that is said.
//
/////////////////////////////////////////////////////////////////////////}
unit dngundo;
{$MODE OBJFPC}{$H+}

interface

uses dngfs, dngjob;

{ To be called with every job that is done, whatever became of it }
procedure Remember(J: TJob);
{ One file or folder has a new name }
procedure RememberName(const A, B: AnsiString);
{ What would be taken back, as "copying 3 items"; '' when there is nothing }
function  UndoWhat: AnsiString;
{ The same in parts, for an interface that speaks other languages }
type TUndoKind = (ukCopy, ukMove, ukName);
function  UndoLast(out K: TUndoKind; out Items, Replaced: Integer; out Name: AnsiString): Boolean;
{ What the user should know before: '' or a sentence }
function  UndoNote: AnsiString;
{ A copy is taken back by putting it into the trash, which should be asked }
function  UndoTrashes: Boolean;
{ The job that takes it back; nil when nothing is left of it. Remember it when it is done }
function  UndoJob: TJob;

implementation

uses SysUtils;

type
  TDeed = record
    Kind: TJobKind;
    Items, Replaced: Integer;
    Name: AnsiString;
    Moved, Made, Gone: TStrings_;
  end;

const
  Most = 50;

var
  Deeds: array of TDeed;
  Back: TJob = nil;                  { the job that takes the last deed back }
  Doing: TDeed;

procedure Push(const D: TDeed);
begin
  if Length(Deeds) >= Most then System.Delete(Deeds, 0, 1);
  SetLength(Deeds, Length(Deeds) + 1);
  Deeds[High(Deeds)] := D;
end;

{ Folders that were made are removed when nothing is in them, the inner ones first }
procedure Tidy(const D: TDeed);
var
  I: Integer;
begin
  for I := High(D.Made) downto 0 do
    if DirExists_(D.Made[I]) and not IsLinkPath(D.Made[I]) then RemoveDir_(D.Made[I]);
  for I := 0 to High(D.Gone) do MakeDirs(D.Gone[I]);
end;

procedure Remember(J: TJob);
var
  D: TDeed;
  I: Integer;
begin
  if J = Back then
  begin
    Back := nil;
    if Doing.Kind = jkMove then
    begin
      Tidy(Doing);
      { what did not go back can be tried again }
      if J.Cancelled or (J.Errors <> nil) then
      begin
        D := Doing;
        D.Moved := nil;
        for I := 0 to Length(Doing.Moved) div 2 - 1 do
          if (Exists(Doing.Moved[I * 2 + 1]) or IsLinkPath(Doing.Moved[I * 2 + 1])) and not Exists(Doing.Moved[I * 2]) then
          begin
            SetLength(D.Moved, Length(D.Moved) + 2);
            D.Moved[High(D.Moved) - 1] := Doing.Moved[I * 2];
            D.Moved[High(D.Moved)] := Doing.Moved[I * 2 + 1];
          end;
        D.Items := Length(D.Moved) div 2;
        if D.Moved <> nil then begin D.Name := NameOf(D.Moved[1]); Push(D) end;
      end;
    end;
    Doing := Default(TDeed);
    Exit;
  end;
  if not (J.Kind in [jkCopy, jkMove]) or (J.Moved = nil) and (J.Made = nil) then Exit;
  D := Default(TDeed);
  D.Kind := J.Kind;
  D.Items := Length(J.Sources);
  D.Replaced := J.Replaced;
  D.Moved := J.Moved; D.Made := J.Made; D.Gone := J.Gone;
  if (J.Kind = jkMove) and (J.Moved = nil) then Exit;
  D.Name := NameOf(J.Sources[0]);
  Push(D);
end;

procedure RememberName(const A, B: AnsiString);
var
  D: TDeed;
begin
  D := Default(TDeed);
  D.Kind := jkMove;
  D.Items := 1;
  SetLength(D.Moved, 2);
  D.Moved[0] := A; D.Moved[1] := B;
  D.Name := NameOf(B);
  Push(D);
end;

function Renames(const D: TDeed): Boolean;
var
  I: Integer;
begin
  I := 0;
  while I < High(D.Moved) do
  begin
    if ParentOf(D.Moved[I]) <> ParentOf(D.Moved[I + 1]) then Exit(False);
    Inc(I, 2);
  end;
  Result := True;
end;

function UndoLast(out K: TUndoKind; out Items, Replaced: Integer; out Name: AnsiString): Boolean;
var
  D: TDeed;
begin
  Result := Deeds <> nil;
  if not Result then Exit;
  D := Deeds[High(Deeds)];
  if D.Kind = jkCopy then K := ukCopy else if Renames(D) then K := ukName else K := ukMove;
  Items := D.Items; Replaced := D.Replaced; Name := D.Name;
end;

function UndoWhat: AnsiString;
const
  Verb: array[TUndoKind] of AnsiString = ('copying ', 'moving ', 'renaming ');
var
  K: TUndoKind;
  N, R: Integer;
begin
  if not UndoLast(K, N, R, Result) then Exit('');
  if N <> 1 then Result := IntToStr(N) + ' items';
  Result := Verb[K] + Result;
end;

function UndoNote: AnsiString;
begin
  Result := '';
  if Deeds = nil then Exit;
  case Deeds[High(Deeds)].Replaced of
    0: ;
    1: Result := 'One file was replaced then and does not come back.';
  else Result := IntToStr(Deeds[High(Deeds)].Replaced) + ' files were replaced then and do not come back.';
  end;
end;

function UndoTrashes: Boolean;
begin
  Result := (Deeds <> nil) and (Deeds[High(Deeds)].Kind = jkCopy);
end;

function UndoJob: TJob;
var
  D: TDeed;
  A, B: TStrings_;
  I, N: Integer;
  Top: AnsiString;
begin
  Result := nil;
  if (Deeds = nil) or (Back <> nil) then Exit;
  D := Deeds[High(Deeds)];
  SetLength(Deeds, High(Deeds));
  N := 0;
  if D.Kind = jkCopy then
  begin
    SetLength(A, Length(D.Made));
    Top := '';
    for I := 0 to High(D.Made) do
    begin
      if (Top <> '') and IsInside(D.Made[I], Top) then Continue;
      if not Exists(D.Made[I]) and not IsLinkPath(D.Made[I]) then Continue;
      Top := '';
      if DirExists_(D.Made[I]) and not IsLinkPath(D.Made[I]) then Top := D.Made[I];
      A[N] := D.Made[I];
      Inc(N);
    end;
    SetLength(A, N);
    if N > 0 then Result := TJob.Create(jkTrash, A, '', '');
  end
  else begin
    { the last one first: a name may have been free only because of an earlier one }
    SetLength(A, Length(D.Moved) div 2);
    SetLength(B, Length(A));
    for I := High(A) downto 0 do
    begin
      A[N] := D.Moved[I * 2 + 1];
      B[N] := D.Moved[I * 2];
      Inc(N);
    end;
    if N > 0 then Result := TJob.CreateTo(jkMove, A, B);
  end;
  Back := Result;
  Doing := D;
end;

end.
