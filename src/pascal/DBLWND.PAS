{/////////////////////////////////////////////////////////////////////////
//
//  Dos Navigator  Version 1.51  Copyright (C) 1991-99 RIT Research Labs
//
//  This programs is free for commercial and non-commercial use as long as
//  the following conditions are aheared to.
//
//  Copyright remains RIT Research Labs, and as such any Copyright notices
//  in the code are not to be removed. If this package is used in a
//  product, RIT Research Labs should be given attribution as the RIT Research
//  Labs of the parts of the library used. This can be in the form of a textual
//  message at program startup or in documentation (online or textual)
//  provided with the package.
//
//  Redistribution and use in source and binary forms, with or without
//  modification, are permitted provided that the following conditions are
//  met:
//
//  1. Redistributions of source code must retain the copyright
//     notice, this list of conditions and the following disclaimer.
//  2. Redistributions in binary form must reproduce the above copyright
//     notice, this list of conditions and the following disclaimer in the
//     documentation and/or other materials provided with the distribution.
//  3. All advertising materials mentioning features or use of this software
//     must display the following acknowledgement:
//     "Based on Dos Navigator by RIT Research Labs."
//
//  THIS SOFTWARE IS PROVIDED BY RIT RESEARCH LABS "AS IS" AND ANY EXPRESS
//  OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
//  WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
//  DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE FOR
//  ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
//  DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE
//  GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
//  INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER
//  IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR
//  OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF
//  ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
//  The licence and distribution terms for any publically available
//  version or derivative of this code cannot be changed. i.e. this code
//  cannot simply be copied and put under another distribution licence
//  (including the GNU Public Licence).
//
//////////////////////////////////////////////////////////////////////////}

unit DblWnd;
{$V-} { relaxed var-string checks: DN 1.51's original build setting, lost with its TURBO.CFG; see TOOLCHAIN.md }

interface
 uses Views, Objects, Drivers, FlPanel, HideView, Tree, FViewer, DngLay, PeekView;

type
    {
    PCloseBox = ^TCloseBox;
    TCloseBox = object(TView)
      constructor Init(var R: TRect; ACommand: Word);
      procedure Draw; vurtual;
      procedure HandleEvent(var Event: TEvent); virtual;
    end;
    }

    PDoubleWindow = ^TDoubleWindow;
    TDoubleWindow = object(TStdWindow)
     isValid: Boolean;
     LeftView, RightView: PHideView;
     RDrive, LDrive: Byte;
     Separator: PSeparator;
     LPanel, RPanel: PFilePanel;
     Info: PHideView;
     LTree: PHTreeView;
     QView: PFileViewer;
     OldBounds: TRect;
     LType, RType: Integer;
     Laid: TArrange;           { side by side, above each other, or only the one that is used }
     Hid: PHideView;           { the other one then }
     Relaid, Two: Boolean;     { do it again; both must be there, also where it is tight }
     Third: PPeekView;         { the chosen file, beside the panels of a very wide window }
     ThirdBar: PSeparator;
     NoThird: Boolean;         { it is not wanted }
     constructor Init(Bounds: TRect; ANumber, ADrive: Integer);
     procedure InitLeftView(R: TRect);
     procedure InitRightView(R: TRect);
     procedure InitInterior;
     constructor Load(var S: TStream);
     procedure Store(var S: TStream);
     function  Valid(C: Word): Boolean; virtual;
     procedure ChangeBounds(var Bounds: TRect); virtual;
     procedure HandleCommand(var Event: TEvent);
     function  Wanted(W, H: Integer): TArrange;
     procedure LayOut;
     procedure SwapOne;
     function  MayThird(W, H: Integer): Boolean;
     function  PanelsW: Integer;
     procedure ShowThird(On_: Boolean);
    end;


const
     CDoubleWindow = #80#81#82 +        { 1-3    Frame (P,A,I)            }
                     #83#84    +        { 4,5    Scroll Bar (Page, Arrow) }
                     #85#86#87#88#89 +  { 6-10   Panel (NT,Sp,ST,NC,SC)   }
                     #90#91    +        { 11,12  Panel Top (A,P)          }
                     #92#93    +        { 13,14  Viewer (NT,ST)           }
                     #94#95#96#97 +
                     #98#99#100 +       { 15-21  Tree (T,NI,SI,Df,DS,SI,DI}
                     #101 +             { 22     Tree info                }
                     #102#103 +         { 23,24  Disk info (NT, HT)       }
                     #119#120#121#122 +
                     #123#124#125 +     { 25-31  File Info                }
                     #165 +             { 32-38  File Panel               }
                     #172#173#174#175#176#177#180#181 +
                     #186#187#188       { Drive Line };

const dtInfo  = 1;
      dtPanel = 2;
      dtTree  = 3;
      dtView  = 4;

implementation
uses DiskInfo, Commands, FileCopy, FilesCol, Advance, Startup, DNApp, RStrings;

{
constructor TCloseBox.Init;
begin
  inherited Init(R);
  Command := ACommand;
end;

procedure TCloseBox.Draw;
 var B: TDrawBuffer;
begin
  if Owner^.GetState(sfSelected+sfActive) then
    if Size.X > 0 then GrowTo(0,1) else Exit
    else if Size.X = 0 then GrowTo(0,3);
  MoveChar(B, ' ', Owner^.GetColor(1), Size.X);
  MoveCStr(B, '[~þ~]', Owner^.GetColor($0302));
  WriteLine(0,0,Size.X,Size.Y,B);
end;

procedure TCloseBox.HandleEvent;
begin
  inherited HnadleEvent(Event);
  if Event.What = evMouseDown then
    Message(Owner, evCommand, cm
end;

}
constructor TDoubleWindow.Init;
 var P: PFilePanel;
     P1: PInfoView;
     P2: PTopView;
     R: TRect;
     PV: PView;
begin
 inherited Init(Bounds, '', ANumber); isValid := On;
 Laid := arSide; Hid := nil; Relaid := False; Two := False;
 Third := nil; ThirdBar := nil; NoThird := False;
 Options := Options or ofTileAble;
 EventMask := $FFFF; Abort := Off;
 if (ADrive <= 0) or not ValidDrive(Char(ADrive+64)) then ADrive := 0;
 LDrive := ADrive; RDrive := ADrive;
 GetExtent(R); R.Grow(-1, 0);
 R.A.X := R.B.X div 2;
 R.B.X := R.A.X+2;
 Separator := New(PSeparator, Init(R, Size.X));
 Insert(Separator); LeftView := nil; RightView := nil;
 InitInterior;
 if Abort then IsValid := False;
 case PanelDefaults.LeftPanel of
   fdoInfoDrive: Message(@Self, evCommand, cmDiskInfo, nil);
   fdoTreeFrive: Message(@Self, evCommand, cmDirTree, nil);
   fdoRightOnly: Message(@Self, evCommand, cmHideLeft, nil);
 end;
end;

procedure TDoubleWindow.InitLeftView;
 var PV: PSpecScroll;
     P: PFilePanel;
     P1: PInfoView;
     P2: PTopView;
     PD: PDriveLine;
     B: TRect;
begin
 if Abort then Exit;
 B := R; B.A.X := B.B.X; Inc(B.B.X); Inc(B.A.Y); Dec(B.B.Y, 3);
 New(PV, Init(B));
 New(P, Init(R, LDrive, PV));
 if Abort then begin Dispose(P, Done); Dispose(PV, Done); Exit end;

 New(P1, Init(R)); P1^.Panel := P; P^.InfoView := P1;

 New(P2, Init(R)); P2^.Panel := P;
 P^.DirView := P2; P2^.EventMask := $FFFF;

 New(PD, Init(R, P));
 P^.DriveLine := PD;

 P^.ChangeBounds(R);


 Insert(PV);
 Insert(P2);
 Insert(P1);
 Insert(P);
 Insert(PD);
 LeftView := P;
end;

procedure TDoubleWindow.InitRightView;
 var
     P: PFilePanel;
     P1: PInfoView;
     P2: PTopView;
     PS: PSpecScroll;
     PD: PDriveLine;
     RR: TRect;
begin
 if Abort then Exit;
 RR.B.X := RR.A.X + 1;
 New(PS, Init(RR));

 New(P, Init(R, RDrive, PS));
 if Abort then begin Dispose(P, Done); Dispose(PS, Done); Exit end;

 New(P1, Init(R)); P1^.Panel := P; P^.InfoView := P1;

 New(P2, Init(R)); P2^.Panel := P;
 P^.DirView := P2; P2^.EventMask := $FFFF;

 New(PD, Init(R, P));
 P^.DriveLine := PD;

 P^.ChangeBounds(R);
 Insert(PS); Insert(P2); Insert(P1); Insert(PD);
 Insert(P); RightView := P;
end;

function TDoubleWindow.Valid;
begin
 Valid := inherited Valid(C) and isValid;
end;

{ What suits this size, in the way the window with the panels decides it: see gui/dnglay.pas.
  A character is twice as high as it is wide }
function TDoubleWindow.Wanted(W, H: Integer): TArrange;
var
  A: TArrange;
begin
  A := Arrange(W - 2, H - 2, 35, 35, 11, 11, 150);
  { a quick view or a tree is there to be seen with the panel }
  if (A = arOne) and (Two or (LType <> dtPanel) or (RType <> dtPanel)) then
    if (H >= 16) and (W < 60) then A := arStack else A := arSide;
  Wanted := A;
end;

const
  ThirdFrom = 210;             { columns that a window needs to have room for it }

{ Is there room for the chosen file, and nothing else in its place? }
function TDoubleWindow.MayThird(W, H: Integer): Boolean;
begin
  MayThird := (W >= ThirdFrom) and (H >= 16) and (Wanted(W, H) = arSide) and (LType = dtPanel) and (RType = dtPanel) and
              (LeftView <> nil) and (RightView <> nil) and LeftView^.GetState(sfVisible) and RightView^.GetState(sfVisible);
end;

{ How much of the window the two panels have }
function TDoubleWindow.PanelsW: Integer;
var
  N: Integer;
begin
  PanelsW := Size.X;
  if (Third = nil) or not Third^.GetState(sfVisible) then Exit;
  { as wide as names and what is said about them need, or where the mouse has put the edge }
  if ThirdBar^.OldW > 0 then N := (Longint(Size.X) * ThirdBar^.OldX) div ThirdBar^.OldW + 1
  else begin
    N := Size.X * 31 div 100;
    if N < 68 then N := 68;
    if N > 100 then N := 100;
    N := 2 * N;
  end;
  if N > Size.X - 40 then N := Size.X - 40;
  if N < 80 then N := 80;
  PanelsW := N;
end;

procedure TDoubleWindow.ShowThird(On_: Boolean);
var
  R: TRect;
begin
  if On_ and (Third = nil) then
  begin
    R.Assign(Size.X - 2, 0, Size.X, Size.Y);
    ThirdBar := New(PSeparator, Init(R, 0));
    R.Assign(Size.X - 2, 1, Size.X - 1, Size.Y - 1);
    Third := New(PPeekView, Init(R));
    ThirdBar^.Hide; Third^.Hide;
    Insert(ThirdBar); Insert(Third);
  end;
  if Third = nil then Exit;
  if On_ then begin ThirdBar^.Show; Third^.Show end
  else begin ThirdBar^.Hide; Third^.Hide end;
end;

procedure TDoubleWindow.LayOut;
var
  R: TRect;
begin
  if (LeftView = nil) or (RightView = nil) then Exit;
  Relaid := True;
  GetBounds(R);
  ChangeBounds(R);
  Relaid := False;
end;

{ In a small window: the other panel }
procedure TDoubleWindow.SwapOne;
var
  P: PHideView;
begin
  if Hid = nil then Exit;
  Lock;
  P := Hid;
  if P = LeftView then Hid := RightView else Hid := LeftView;
  P^.ShowView;
  P^.Select;
  Hid^.HideView;
  LayOut;
  UnLock;
end;

procedure TDoubleWindow.ChangeBounds(var Bounds: TRect);
var
  D: TPoint;
  R: TRect;
  P: PSeparator;
  LVisible, RVisible, SVisible: Boolean;
  A: TArrange;
  M: Integer;
  T: Boolean;
label 1;
begin
  D.X := Bounds.B.X - Bounds.A.X - Size.X;
  D.Y := Bounds.B.Y - Bounds.A.Y - Size.Y;
  P := PSeparator(Separator);
  GetExtent(R); R.Grow(-1, 0);
  R.B.X := PanelsW - 1;
  R.A.X := (R.B.X * P^.OldX) div P^.OldW;
  A := Wanted(Bounds.B.X - Bounds.A.X, Bounds.B.Y - Bounds.A.Y);
  if not Relaid and (A = Laid) and (A = arSide) and (D.X = 0) and (D.Y = 0) and (R.A.X = P^.Origin.X) then
  begin
    SetBounds(Bounds);
    DrawView;
  end else
  begin
    FreeBuffer;
    SetBounds(Bounds);
    GetExtent(Clip);
    GetBuffer;
    Lock;
    GetExtent(R);
    Frame^.ChangeBounds(R);
    P := PSeparator(Separator);
    if (Hid <> nil) and (A <> arOne) then begin Hid^.ShowView; Hid := nil end;
    if (Hid = nil) and (A = arOne) and LeftView^.GetState(sfVisible) and RightView^.GetState(sfVisible) then
    begin
      if LeftView^.GetState(sfSelected) then Hid := RightView else Hid := LeftView;
      Hid^.HideView;
    end;
    Laid := A;
    LVisible := LeftView^.GetState(sfVisible);
    RVisible := RightView^.GetState(sfVisible);
    SVisible := P^.GetState(sfVisible);
    if not LVisible or not RVisible then
        begin
         if SVisible then P^.Hide;
         if Third <> nil then ShowThird(False);
         GetExtent(R); R.Grow(-1,-1);
         if LVisible then LeftView^.ChangeBounds(R)
                     else RightView^.ChangeBounds(R);
         Goto 1;
        end;
    if not SVisible then P^.Show;
    T := not NoThird and MayThird(Size.X, Size.Y);
    if T or (Third <> nil) then ShowThird(T);
    M := PanelsW;
    P^.Whole := 0;
    if T then
    begin
      P^.Whole := M;
      R.Assign(M - 1, 0, M + 1, Size.Y);
      ThirdBar^.ChangeBounds(R);
      R.Assign(M + 1, 1, Size.X - 1, Size.Y - 1);
      Third^.ChangeBounds(R);
    end;
    if Laid = arStack then
    begin
      M := (Size.Y * P^.OldX) div P^.OldW;
      if M > Size.Y - 7 then M := Size.Y - 7;
      if M < 7 then M := 7;
      R.Assign(0, M, Size.X, M + 1);
      Separator^.ChangeBounds(R);
      R.Assign(1, M + 1, Size.X - 1, Size.Y - 1);
      RightView^.ChangeBounds(R);
      R.Assign(1, 1, Size.X - 1, M);
      LeftView^.ChangeBounds(R);
      goto 1;
    end;
    GetExtent(R); R.B.X := M; R.Grow(-1, 0);
    R.A.X := (R.B.X * P^.OldX) div P^.OldW;
    R.B.X := R.A.X + 2;
    Separator^.ChangeBounds(R);
    GetExtent(R); R.B.X := M; R.Grow(-1, -1);
    R.A.X := (R.B.X * P^.OldX) div P^.OldW+2;
    RightView^.ChangeBounds(R);
    GetExtent(R); R.B.X := M; R.Grow(-1, -1);
    R.B.X := (R.B.X * P^.OldX) div P^.OldW;
    LeftView^.ChangeBounds(R);
1:
    Redraw;
    UnLock;
   end;
end;


constructor TDoubleWindow.Load;
 var B: Boolean;
begin
 inherited Load(S);
 S.Read(OldBounds, sizeof(OldBounds)+2*sizeof(Integer));
 { that the chosen file is not wanted in a very wide window goes with the kind of the left side }
 NoThird := LType and $100 <> 0; LType := LType and $FF;
 Third := nil; ThirdBar := nil;
 GetSubViewPtr(S, Separator);
 GetSubViewPtr(S, LeftView);
 GetSubViewPtr(S, RightView);
 GetSubViewPtr(S, LPanel);
 GetSubViewPtr(S, RPanel);
 GetSubViewPtr(S, Info);
 S.Read(B, 1); LTree := nil;
 if B then GetSubViewPtr(S, LTree);
 S.Read(B, 1); QView := nil;
 if B then GetSubViewPtr(S, QView);
 if (LTree <> nil) and (LTree^.Size.X > 0) then LTree^.ReadAfterLoad;
 if (RType = dtInfo) or (LType = dtInfo) then PDiskInfo(Info)^.ReadData(False);
 if (RType = dtView) or (LType = dtView) then
    Message(@Self, evCommand, cmEnableView, nil);
 IsValid := True;
 Laid := arSide; Hid := nil; Relaid := False; Two := False;
end;

procedure TDoubleWindow.Store;
 var B, Again: Boolean;
     R: TRect;
     Had: Boolean;
begin
 { side by side in the file, as it always was: the size of the screen decides anew when it is read }
 Had := (Third <> nil) and Third^.GetState(sfVisible);
 Again := (Laid <> arSide) or Had;
 if Third <> nil then begin Lock; ShowThird(False); Delete(Third); Delete(ThirdBar) end;
 if Again then
  begin
   Lock;
   if Hid <> nil then begin Hid^.ShowView; Hid := nil end;
   if LeftView^.GetState(sfVisible) and RightView^.GetState(sfVisible) then
    begin
     GetExtent(R); R.Grow(-1, -1); R.B.X := R.B.X div 2;
     LeftView^.ChangeBounds(R);
     GetExtent(R); R.Grow(-1, -1); R.A.X := R.B.X div 2 + 2;
     RightView^.ChangeBounds(R);
     GetExtent(R); R.Grow(-1, 0); R.A.X := R.B.X div 2; R.B.X := R.A.X + 2;
     Separator^.ChangeBounds(R);
    end;
  end;
 inherited Store(S);
 if NoThird then LType := LType or $100;
 S.Write(OldBounds, sizeof(OldBounds)+sizeof(LType)+sizeof(RType));
 LType := LType and $FF;
 PutSubViewPtr(S, Separator);
 PutSubViewPtr(S, LeftView);
 PutSubViewPtr(S, RightView);
 PutSubViewPtr(S, LPanel);
 PutSubViewPtr(S, RPanel);
 PutSubViewPtr(S, Info);
 if LTree <> nil then B := True else B := False;
 S.Write(B,1);
 if B then PutSubViewPtr(S, LTree);
 if QView <> nil then B := True else B := False;
 S.Write(B,1);
 if B then PutSubViewPtr(S, QView);
 if Third <> nil then begin Insert(ThirdBar); Insert(Third); ShowThird(Had) end;
 if Again then begin LayOut; UnLock end;
 if Third <> nil then UnLock;
end;

procedure TDoubleWindow.InitInterior;
 var R: TRect;
begin
 GetExtent(R); R.Grow(-1, -1); R.A.X := R.B.X div 2+2;
 InitRightView(R);
 if Abort then Exit;

 GetExtent(R); R.Grow(-1, -1); R.B.X := R.B.X div 2;
 InitLeftView(R);

 if Abort then Exit;
 RightView^.Select;
 RPanel := PFilePanel(RightView); LType := dtPanel; RType := dtPanel; LType := dtPanel;
 LPanel := PFilePanel(LeftView); GetExtent(R);
 R.Grow(-1,-1); R.B.X := Separator^.Origin.X;
 Info := nil;
 LTree := nil;
 QView := nil;
end;


procedure TDoubleWindow.HandleCommand;
 var R, R1, R2: TRect;
     I, K: Integer;
     LVisible, RVisible, LSelected: Boolean;
     Sp: PSeparator;
     EV: TEvent;
     P: PView;
     S: String;

 procedure UnLck; begin Dec(R.A.X); ChangeBounds(R); Inc(R.A.X); ChangeBounds(R); UnLock; end;

 procedure SwitchLeft;
 begin
  if Hid <> nil then begin SwapOne; Exit end;
  if not RVisible then Exit;
  if (Laid = arStack) and LVisible then
   begin Lock; LeftView^.HideView; RightView^.Select; LayOut; Redraw; UnLock end else
  if not LVisible and (Size.X >= Owner^.Size.X) then
   begin Lock; LeftView^.ShowView; LayOut; Redraw; UnLock end else
  if LVisible then
   begin
    GetBounds(R); OldBounds := R;
    R.A.X := RightView^.Origin.X + R.A.X - 1;
    Lock; LeftView^.HideView; RightView^.Select; Locate(R); Redraw; UnLock;
   end else
   begin
    GetBounds(R);
    K := (Sp^.OldW - Sp^.OldX);
    if K > 0 then
       I := ((10 * (Size.X * Sp^.OldX)) div K) div 10
     else I := 0;
    Dec(R.A.X, I);
    Lock; LeftView^.ShowView; Redraw; ChangeBounds(R); UnLock;
    Owner^.Redraw;
   end
 end;

 procedure SwitchRight;
 begin
  if Hid <> nil then begin SwapOne; Exit end;
  if not LVisible then Exit;
  if (Laid = arStack) and RVisible then
   begin Lock; RightView^.HideView; LeftView^.Select; LayOut; Redraw; UnLock end else
  if not RVisible and (Size.X >= Owner^.Size.X) then
   begin Lock; RightView^.ShowView; LayOut; Redraw; UnLock end else
  if RVisible then
   begin
    GetBounds(R); OldBounds := R;
    R.B.X := Separator^.Origin.X + R.A.X + 1;
    Lock; RightView^.HideView; LeftView^.Select; Locate(R); Redraw; UnLock;
   end else
   begin
    GetBounds(R); {R.A.X := OldBounds.A.X; R.B.X := OldBounds.B.X;}
    if Sp^.OldX > 0 then
       I := ((Size.X * 10 * (Sp^.OldW - Sp^.OldX)) div Sp^.OldX) div 10
      else I := 1;
    Inc(R.B.X, I);
    Lock; RightView^.ShowView; Redraw; ChangeBounds(R); UnLock;
    Owner^.Redraw;
   end
 end;

 { Both are there while something is exchanged }
 procedure Both;
 begin
  if Laid = arSide then Exit;
  Two := True;
  if Hid <> nil then
   begin
    LayOut;
    RVisible := RightView^.GetState(sfVisible);
    LVisible := LeftView^.GetState(sfVisible);
   end;
 end;

 procedure GetDirName;
 begin
  if LVisible and (LType = dtPanel) then
     PString(Event.InfoPtr)^ := PFilePanel(LPanel)^.DirectoryName else
  if RVisible and (RType = dtPanel) then
     PString(Event.InfoPtr)^ := PFilePanel(RPanel)^.DirectoryName
 end;

 procedure ChangeDrvLeft;
  var S: String;
      P: TPoint;
 begin
  if LType <> dtPanel then
   begin
    LeftView^.GetBounds(R);
    R.A.Y := 1; R.B.Y := Size.Y;
    LPanel^.Locate(R);
   end;
  GetBounds(R);
  if not LVisible or (LType <> dtPanel) then
  begin
   if LVisible then P.X := Origin.X + (1+LeftView^.Size.X) div 2
      else if Separator^.OldW > 0 then
              P.X := (OldBounds.A.X + ((OldBounds.B.X - OldBounds.A.X) * Separator^.OldX) div Separator^.OldW) div 2
             else P.X := 1;
   P.Y := Origin.Y + 3;
   S := SelectDrive(P.X, P.Y, LPanel^.DirectoryName[1], On);
   if S = '' then Exit; ClrIO;
   Message(LPanel, evCommand, cmChangeDrv, @S);
   if LType <> dtPanel then
    begin
     Lock; if not LVisible then SwitchLeft; LeftView^.GetBounds(R1);
     LeftView^.HideView; R1.A.Y := 1; R1.B.Y := Size.Y - 1; LPanel^.Locate(R1);
     LeftView := LPanel; LType := dtPanel; LPanel^.ShowView; UnLck;
    end else if not LVisible then SwitchLeft; LeftView^.GetBounds(R1);
   end else
    begin
     Message(LPanel, evCommand, cmChangeDrive, nil);
    end;
   if (ShiftState and 3 <> 0) and (not LSelected) then LeftView^.Select;
 end;

 procedure ChangeDrvRight;
  var S: String;
      P: TPoint;
 begin
  if RType <> dtPanel then
   begin
    RightView^.GetBounds(R);
    R.A.Y := 1; R.B.Y := Size.Y;
    RPanel^.Locate(R);
   end;
  GetBounds(R);
  if not RVisible or (RType <> dtPanel) then
  begin
   if RVisible then P.X := Origin.X + RightView^.Origin.X + (1+RightView^.Size.X) div 2
               else if Separator^.OldW > 0 then
                       P.X := (OldBounds.B.X + OldBounds.A.X + ((OldBounds.B.X - OldBounds.A.X) *
                                            Separator^.OldX) div Separator^.OldW) div 2
                     else P.X := OldBounds.B.X + OldBounds.A.X;
   P.Y := Origin.Y + 3;
   S := SelectDrive(P.X, P.Y, RPanel^.DirectoryName[1], On);
   if S = '' then Exit; ClrIO;
   Message(RPanel, evCommand, cmChangeDrv, @S);
   if RType <> dtPanel then
    begin
     Lock; if not RVisible then SwitchRight; RightView^.GetBounds(R1);
     RightView^.HideView; R1.A.Y := 1; R1.B.Y := Size.Y - 1; RPanel^.Locate(R1);
     RightView := RPanel; RType := dtPanel; RPanel^.ShowView; UnLck;
    end else if not RVisible then SwitchRight; RightView^.GetBounds(R1);
  end else Message(RPanel, evCommand, cmChangeDrive, nil);
{$IFDEF FPC}{$IFNDEF CPUI8086}
  if (QueryShiftState and 3 <> 0) and LSelected then RightView^.Select;
{$ELSE}
  if (mem[$40:$17] and 3 <> 0) and LSelected then RightView^.Select;
{$ENDIF}{$ENDIF}
 end;

 procedure ViewInsert;
  var R2: TRect;
      S: PViewScroll;
      P: PView;
 begin
  R2.Assign(1,1,2,5);
  S := New(PViewScroll, Init(R2)); S^.Options := S^.Options or ofPostProcess;
  QView := New(PHFileViewer, Init(R1, nil, '', S, True, (EditorDefaults.ViOpt and 1) <> 0));
  if not QView^.Valid(0) then
    begin Dispose(S, Done); Dispose(QView, Done); QView := nil; Exit end
    else begin
          Lock; Insert(QView); Insert(S); QView^.HideView; UnLock;
         end;
 end;

 procedure InsertTree;
  var R2: TRect;
      S: PScrollBar;
      P: PView;
 begin
  R2.Assign(1,1,2,5);
  S := New(PScrollBar, Init(R2));
  S^.Options := S^.Options or ofPostProcess;
  LTree := New(PHTreeView, Init(R1, 0, False, S));
  if not LTree^.Valid(0) then
    begin Dispose(S, Done); Dispose(LTree, Done); LTree := nil; Exit end
    else begin
          P := New(PTreeInfoView, Init(R1, LTree)); LTree^.Info := P;
          Lock; Insert(LTree); Insert(S); Insert(P); LTree^.HideView; UnLock;
         end;
 end;

 type PPView = ^PView;

 procedure SwitchView(dtType: Byte);
  var V: PHideView;
 begin
  Both;
  GetBounds(R); if LSelected then RightView^.GetBounds(R1)
                             else LeftView^.GetBounds(R1);
  case dtType of
    dtTree: begin
              if LTree = nil then InsertTree; if LTree = nil then Exit;
              V := LTree;
            end;
    dtView: begin
              if QView = nil then ViewInsert; if QView = nil then Exit;
              V := QView;
            end;
    dtInfo: begin if Info = nil then
                  begin Info := New(PDiskInfo, Init(R)); Info^.HideView;
                        Insert(Info);
                  end;
                  V := Info;
            end;
  end;
  V^.GetBounds(R1);
  if (LType = dtType) and LVisible then
   begin LeftView := LPanel; Lock; V^.HideView;
         R1.A.Y := 1; R1.B.Y := Size.Y - 1; LPanel^.Locate(R1);
         LPanel^.ShowView; LType := dtPanel;
         if LSelected then LPanel^.Select; UnLck end else
  if (RType = dtType) and RVisible then
   begin RightView := RPanel; Lock; V^.HideView;
         R1.A.Y := 1; R1.B.Y := Size.Y - 1; RPanel^.Locate(R1);
         RPanel^.ShowView; RType := dtPanel;
         if not LSelected then RPanel^.Select; UnLck end else
  if (RType = dtType) and not RVisible then SwitchRight else
  if (LType = dtType) and not LVisible then SwitchLeft else
  if LSelected then
   begin Lock; RightView^.GetBounds(R1); RightView^.HideView; RightView := V;
         R1.A.Y := 1; R1.B.Y := Size.Y - 1; V^.Locate(R1);
         V^.ShowView; RType := dtType;
         if not RVisible then SwitchRight;
             {begin GetBounds(R); R.A.X := OldBounds.A.X; R.B.X := OldBounds.B.X;end;}
          LeftView^.Select;
          Redraw; UnLock;
         end else
   begin Lock; LeftView^.GetBounds(R1); LeftView^.HideView; LeftView := V;
         R1.A.Y := 1; R1.B.Y := Size.Y - 1; V^.Locate(R1);
         V^.ShowView; LType := dtType;
         if not LVisible then SwitchLeft;
          { begin GetBounds(R); R.A.X := OldBounds.A.X; R.B.X := OldBounds.B.X end;}
         RightView^.Select;
         Redraw; UnLock; end;
   if not V^.GetState(sfVisible) then
    begin
      V^.Free;
      case dtType of
        dtTree: LTree := nil;
        dtView: QView := nil;
        dtInfo: Info := nil;
      end;
    end;
 end;

procedure CE; begin ClearEvent(Event) end;

var AP, PP: PFilePanel;

begin
 RVisible := RightView^.GetState(sfVisible);
 LVisible := LeftView^.GetState(sfVisible);
 LSelected := LeftView^.GetState(sfSelected);
 Sp := Separator;
 case Event.What of
  evKeyDown: case Event.KeyCode of
              kbCtrlLeft,
              kbCtrlRight:
                     if FMSetup.Options and fmoCtrlDifference <> 0 then
                           begin
{$IFDEF FPC}{$IFNDEF CPUI8086}
                             if LVisible and (QueryExtendedShiftState and 1 <> 0) then
{$ELSE}
                             if LVisible and (Mem[$40:$18] and 1 <> 0) then
{$ENDIF}{$ENDIF}
                                LeftView^.HandleEvent(Event) else
                                RightView^.HandleEvent(Event);
                             Exit;
                           end;

              kbAlt1, kbAlt2, kbAlt3, kbAlt4, kbAlt5,  kbAlt0,
              kbAlt6, kbAlt7, kbAlt8, kbAlt9:
                     if FMSetup.Options and fmoAltDifference <> 0 then
                          begin
{$IFDEF FPC}{$IFNDEF CPUI8086}
                             if LVisible and (QueryExtendedShiftState and 2 <> 0) then
{$ELSE}
                             if LVisible and (Mem[$40:$18] and 2 <> 0) then
{$ENDIF}{$ENDIF}
                                LeftView^.HandleEvent(Event) else
                                RightView^.HandleEvent(Event);
                             Exit;
                          end;

              kbAltLeft: if RVisible and LVisible then begin
                          if Sp^.OldX > 0 then Dec(Sp^.OldX);
                          Sp^.OldW := PanelsW;
                          R.A := Origin;
                          R.B.X := Origin.X + Size.X;
                          R.B.Y := Origin.Y + Size.Y;
                          ChangeBounds(R);
                          CE;
                         end;

             kbAltRight: if RVisible and LVisible then begin
                          Sp^.OldW := PanelsW;
                          if Sp^.OldX < Sp^.OldW - 1 then Inc(Sp^.OldX);
                          R.A := Origin;
                          R.B.X := Origin.X + Size.X;
                          R.B.Y := Origin.Y + Size.Y;
                          ChangeBounds(R);
                          CE;
                         end;
                   $1A1B: begin
                            S := '';
                            Message(LeftView, evCommand, cmGetName, @S);
                            if S[Length(S)] <> '\' then AddStr(S, '\');
                            Message(CommandLine, evCommand, cmInsertName, @S);
                            CE;
                          end;
                   $1B1D: begin
                            S := '';
                            Message(RightView, evCommand, cmGetName, @S);
                            if S[Length(S)] <> '\' then AddStr(S, '\');
                            Message(CommandLine, evCommand, cmInsertName, @S);
                            CE;
                          end;
             end;
  evBroadcast: case Event.Command of
                cmLookForPanels: ClearEvent( Event );
                cmGetUserParams: begin
                                   AP := RPanel; PP := LPanel;
                                   if LSelected then begin PP := RPanel; AP := LPanel; end;
                                   with PUserParams(Event.InfoPtr)^ do
                                      begin
                                        AP^.GetUserParams(Active, ActiveList);
                                        PP^.GetUserParams(Passive, PassiveList);
                                      end;
                                   CE;
                                 end;
(*                cmDropped: begin
                            if LeftView^.MouseInView(PCopyRec(Event.InfoPtr)^.Where) then LeftView^.HandleEvent(Event) else
                             if RightView^.MouseInView(PCopyRec(Event.InfoPtr)^.Where) then RightView^.HandleEvent(Event);
{                            CE;}
                           end;
*)
               end;
  evCommand: case Event.Command of

              cmSwitchOther: begin CE; if LSelected then SwitchRight else SwitchLeft end;

              cmGetDirInfo: begin
                              if LSelected then
                                if (LType = dtPanel) then LeftView^.HandleEvent(Event)
                                                     else RightView^.HandleEvent(Event)
                               else
                                if (RType = dtPanel) then RightView^.HandleEvent(Event)
                                                     else LeftView^.HandleEvent(Event);

                              ClearEvent(Event);
                            end;
              cmZoom: begin
                       if LSelected and (LType = dtView) then SwitchRight else
                         if not LSelected and (RType = dtView) then SwitchLeft;
                      end;
              cmGetName: begin PString(Event.InfoPtr)^ := GetString(dlFileManager) + Cut(LPanel^.DirectoryName, 20) +
                                                          ',' + Cut(RPanel^.DirectoryName, 20); CE end;
              cmPostHideRight: begin
                                 if not RVisible then SwitchRight;
                                 RVisible := On;
                                 if LVisible then SwitchLeft;
                               end;
              cmPostHideLeft: begin
                                 if not LVisible then SwitchLeft;
                                 LVisible := On;
                                 if RVisible then SwitchRight;
                               end;
              cmChangeInactive: begin
                                   Event.Command := cmFindGotoFile;
                                   if LSelected then
                                    begin
                                      RPanel^.HandleEvent(Event);
                                      if RType <> dtPanel then SwitchView(RType);
                                    end else
                                    begin
                                      LPanel^.HandleEvent(Event);
                                      if LType <> dtPanel then SwitchView(LType);
                                    end;
                                   CE;
                                end;
              cmGetDirName: GetDirName;
              cmPanelCompare: begin
                               if LSelected then RPanel^.HandleEvent(Event)
                                            else LPanel^.HandleEvent(Event);
                              end;
              cmDiskInfo: begin
                            SwitchView(dtInfo); CE;
                            if LSelected then Message(LeftView, evCommand, cmLViewFile, nil)
                                         else Message(RightView, evCommand, cmLViewFile, nil);
                           end;
              cmLoadViewFile: begin
                               if (QView <> nil) and ((LType = dtView) or (RType = dtView))
                                 then QView^.HandleEvent(Event) else
                                  if (Info <> nil) and Info^.GetState(sfVisible) then
                                     Info^.HandleEvent(Event);
                               CE;
                              end;
              cmGLoadViewFile: CE;
              cmEnableView: begin
                             Message(LPanel, evCommand, cmEnableView, nil);
                             Message(RPanel, evCommand, cmEnableView, nil);
                            end;
              cmDisableView: begin
                              Message(LPanel, evCommand, cmDisableView, nil);
                              Message(RPanel, evCommand, cmDisableView, nil);
                             end;
              cmPushFullName,
              cmPushFirstName:begin LeftView^.HandleEvent(Event);
                                     RightView^.HandleEvent(Event);
                                     CE;
                                     Exit;
                               end;
              cmFindTree,
              cmRereadTree: if LTree <> nil then
                    LTree^.HandleEvent(Event);
              cmHideLeft: begin
                            if LVisible and not RVisible then
                              Message(Application, evCommand, cmShowOutput, nil)
                               else SwitchLeft; CE end;
              cmHideRight: begin
                            if RVisible and not LVisible then
                              Message(Application, evCommand, cmShowOutput, nil)
                               else SwitchRight; CE end;
              cmChangeLeft: begin Both; ChangeDrvLeft; CE end;
              cmChangeRight: begin Both; ChangeDrvRight; CE end;
              cmDirTree: begin SwitchView(dtTree); CE end;
              cmQuickView: if MayThird(Size.X, Size.Y) then
                              begin
                                { there is a place for it that costs no panel }
                                NoThird := not NoThird; LayOut; CE
                              end
                             else begin SwitchView(dtView);
                               if LSelected then Message(LeftView, evCommand, cmLViewFile, nil)
                                            else Message(RightView, evCommand, cmLViewFile, nil);
                               CE end;
              cmSwapPanels: begin
                             Both;
                             Lock;
                             if not RVisible then
                              Message(@Self, evCommand, cmHideRight, nil) else
                             if not LVisible then
                              Message(@Self, evCommand, cmHideLeft, nil);
                             LeftView^.GetBounds(R1);
                             R1.B.Y := Size.Y - 1;
                             RightView^.GetBounds(R2);
                             R2.B.Y := Size.Y - 1;
                             Lock;
                             I := LType; LType := RType; RType := I;
                             if (LType = dtPanel) or (RType = dtPanel) then
                              begin
                               P := LPanel; LPanel := RPanel;
                               RPanel := PFilePanel(P);
                              end;
                             LeftView^.ChangeBounds(R2);
                             RightView^.ChangeBounds(R1);
                             P := LeftView; LeftView := RightView;
                             RightView := PHideView(P);
                             ReDraw;
                             UnLock;
                             if not LVisible then
                              Message(@Self, evCommand, cmHideRight, nil) else
                             if not RVisible then
                              Message(@Self, evCommand, cmHideLeft, nil);
                            UnLock;
                            CE
                           end;
             end;
 end;
 if Two then begin Two := False; LayOut end;
 { something took the place of a panel, or gave it back }
 if (Third <> nil) and (Third^.GetState(sfVisible) <> (not NoThird and MayThird(Size.X, Size.Y))) or
    (Third = nil) and not NoThird and MayThird(Size.X, Size.Y) and (Laid = arSide) and GetState(sfActive) then LayOut;
 inherited HandleEvent(Event);
end;

end.