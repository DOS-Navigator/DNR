{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - the layout for a size and a shape
//  Which parts stand beside each other, which above each other, and which
//  wait their turn. The window and the terminal ask the same questions here,
//  so both change in the same way. Sizes are in any unit, as long as it is
//  the same for all: points in the window, characters in the terminal.
//
/////////////////////////////////////////////////////////////////////////}
unit dnglay;
{$MODE OBJFPC}{$H+}

interface

type
  { one at a time, one above the other, side by side }
  TArrange = (arOne, arStack, arSide);
  TInts_ = array of Integer;

const
  ArrName: array[TArrange] of AnsiString = ('one', 'above', 'beside');

{ Two parts share W x H. MinA and MinB: the width below which a part is of no use; HighA and HighB:
  the same for the height. Tall: W/H that counts as upright, in percent }
function Arrange(W, H, MinA, MinB, HighA, HighB: Integer; Tall: Integer = 85): TArrange;

{ How many columns a list gets. Room: the width; Full: a column with all details, Less: one without the
  least important. More columns come only when the list is longer than Rows, and details go only when
  the whole list can then be seen. Details: False when they had to go }
function ListColumns(Count, Rows, Room, Full, Less: Integer; out Details: Boolean): Integer;

{ The width of the cells of a bar. Need: what each of them needs, with its margins. Cells that do not
  fit get 0, the last ones first. No cell gets wider than Most, unless it needs that }
function BarWidths(const Need: array of Integer; Room, Gap, Most: Integer): TInts_;

implementation

uses Math;

function Arrange(W, H, MinA, MinB, HighA, HighB: Integer; Tall: Integer): TArrange;
var
  Side, Stack: Boolean;
begin
  Side := W >= MinA + MinB;
  Stack := H >= HighA + HighB;
  if Side and Stack then
    if Int64(W) * 100 < Int64(H) * Tall then Result := arStack else Result := arSide
  else if Side then Result := arSide
  else if Stack then Result := arStack
  else Result := arOne;
end;

function ListColumns(Count, Rows, Room, Full, Less: Integer; out Details: Boolean): Integer;
var
  K: Integer;
begin
  Details := True;
  if Rows < 1 then Rows := 1;
  K := (Count + Rows - 1) div Rows;
  if K < 1 then K := 1;
  Result := Min(K, Room div Max(Full, 1));
  if Result < K then
    if Room div Max(Less, 1) >= K then begin Result := K; Details := False end;
  if Result < 1 then begin Result := 1; Details := Room >= Full end;
end;

function BarWidths(const Need: array of Integer; Room, Gap, Most: Integer): TInts_;
var
  I, N, Sum, Big, W: Integer;
begin
  N := Length(Need);
  Result := nil;
  SetLength(Result, N);
  repeat
    Sum := -Gap; Big := 0;
    for I := 0 to N - 1 do begin Inc(Sum, Need[I] + Gap); if Need[I] > Big then Big := Need[I] end;
    if (Sum <= Room) or (N <= 1) then Break;
    Dec(N);
  until False;
  if N = 0 then Exit;
  W := (Room - Gap * (N - 1)) div N;
  if W >= Big then
  begin
    { all alike }
    if W > Most then W := Max(Most, Big);
    for I := 0 to N - 1 do Result[I] := W;
  end
  else begin
    { what is over goes to all }
    W := Max((Room - Sum) div N, 0);
    for I := 0 to N - 1 do Result[I] := Need[I] + W;
    if N = 1 then Result[0] := Min(Result[0], Room);
  end;
end;

end.
