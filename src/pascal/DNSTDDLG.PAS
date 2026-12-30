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

unit DNStdDlg;
{$V-} { relaxed var-string checks: DN 1.51's original build setting, lost with its TURBO.CFG; see TOOLCHAIN.md }

interface

uses Objects, Drivers, Views, Dialogs, Dos {$IFNDEF CPUI8086}, DnTime {$ENDIF}, Memory, DnMessages, DNApp, ObjType;

const

{ Commands }

  cmFileOpen    = 800;   { Returned from TFileDialog when Open pressed }
  cmFileReplace = 801;   { Returned from TFileDialog when Replace pressed }
  cmFileClear   = 802;   { Returned from TFileDialog when Clear pressed }
  cmFileInit    = 803;   { Used by TFileDialog internally }
  {cmChangeDir   = 804;  { Used by TChDirDialog internally }
  cmRevert      = 805;   { Used by TChDirDialog internally }

{ Messages }

  cmFileFocused = 806;    { A new file was focused in the TFileList }
  cmFileDoubleClicked     { A file was selected in the TFileList }
                = 807;

type

  { TSearchRec }

  {  Record used to store directory information by TFileDialog }

  TSearchRec = record
    Attr: Byte;           { Directory + VolumeID: a drive }
    Time: Longint;
    Size: Longint;
    Name: String;
  end;


type

  { TFileInputLine is a special input line that is used by      }
  { TFileDialog that will update its contents in response to a  }
  { cmFileFocused command from a TFileList.                     }

  PFileInputLine = ^TFileInputLine;
  TFileInputLine = object(TInputLine)
    constructor Init(var Bounds: TRect; AMaxLen: Integer);
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

  { TFileCollection is a collection of TSearchRec's.            }

  PFileCollection = ^TFileCollection;
  TFileCollection = object(TSortedCollection)
    function Compare(Key1, Key2: Pointer): Integer; virtual;
    procedure FreeItem(Item: Pointer); virtual;
    function GetItem(var S: TStream): Pointer; virtual;
    procedure PutItem(var S: TStream; Item: Pointer); virtual;
  end;

  { TSortedListBox is a TListBox that assumes it has a          }
  { TStoredCollection instead of just a TCollection.  It will   }
  { perform an incremental search on the contents.              }

  PSortedListBox = ^TSortedListBox;
  TSortedListBox = object(TListBox)
    SearchPos: Word;
    constructor Init(var Bounds: TRect; ANumCols: Word;
      AScrollBar: PScrollBar);
    procedure HandleEvent(var Event: TEvent); virtual;
    function GetKey(var S: String): Pointer; virtual;
    procedure NewList(AList: PCollection); virtual;
  end;

  { TFileList is a TSortedList box that assumes it contains     }
  { a TFileCollection as its collection.  It also communicates  }
  { through broadcast messages to TFileInput and TInfoPane      }
  { what file is currently selected.                            }

  PFileList = ^TFileList;
  TFileList = object(TSortedListBox)
    constructor Init(var Bounds: TRect; AWildCard: PathStr;
      AScrollBar: PScrollBar);
    destructor Done; virtual;
    function DataSize: Word; virtual;
    procedure FocusItem(Item: Integer); virtual;
    function GetText(Item: Integer; MaxLen: Integer): String; virtual;
    function GetKey(var S: String): Pointer; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure ReadDirectory(AWildCard: PathStr);
    procedure SetData(var Rec); virtual;
    procedure Select; virtual;
   { procedure GetData(var Rec); virtual;}
  end;

  { TDirectoryList }
  PDirectoryList = ^TDirectoryList;
  TDirectoryList = object(TFileList)
    function GetText(Item: Integer; MaxLen: Integer): String; virtual;
    function GetKey(var S: String): Pointer; virtual;
    procedure ReadDirectory(AWildCard: PathStr);
  end;

  { TFileInfoPane is a TView that displays the information      }
  { about the currently selected file in the TFileList          }
  { of a TFileDialog.                                           }

  PFileInfoPane = ^TFileInfoPane;
  TFileInfoPane = object(TView)
    S: TSearchRec;
    constructor Init(var Bounds: TRect);
    procedure Draw; virtual;
    function GetPalette: PPalette; virtual;
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

  { TFileDialog is a standard file name input dialog            }

const
  fdOkButton      = $0001;      { Put an OK button in the dialog }
  fdOpenButton    = $0002;      { Put an Open button in the dialog }
  fdReplaceButton = $0004;      { Put a Replace button in the dialog }
  fdClearButton   = $0008;      { Put a Clear button in the dialog }
  fdHelpButton    = $0010;      { Put a Help button in the dialog }
  fdNoLoadDir     = $0100;      { Do not load the current directory }
                                { contents into the dialog at Init. }
                                { This means you intend to change the }
                                { WildCard by using SetData or store }
                                { the dialog on a stream. }

type

  PFileDialog = ^TFileDialog;
  TFileDialog = object(TDialog)
    FileName: PFileInputLine;
    FileList: PFileList;
    DirList : PDirectoryList;
    WildCard: PathStr;
    Directory: PString;
    constructor Init(AWildCard: PathStr; ATitle: String;
      InputName: String; AOptions: Word; HistoryId: Byte);
    constructor Load(var S: TStream);
    destructor Done; virtual;
    procedure GetData(var Rec); virtual;
    procedure GetFileName(var S: FNameStr);
    procedure HandleEvent(var Event: TEvent); virtual;
    procedure SetData(var Rec); virtual;
    procedure Store(var S: TStream);
    function Valid(Command: Word): Boolean; virtual;
  private
    procedure ReadDirectory;
  end;

  { TDirEntry }

  PDirEntry = ^TDirEntry;
  TDirEntry = record
    DisplayText: PString;
    Directory: PString;
  end;

  { TDirCollection is a collection of TDirEntry's used by       }
  { TDirListBox.                                                }

  PDirCollection = ^TDirCollection;
  TDirCollection = object(TCollection)
    function GetItem(var S: TStream): Pointer; virtual;
    procedure FreeItem(Item: Pointer); virtual;
    procedure PutItem(var S: TStream; Item: Pointer); virtual;
  end;


const

  CInfoPane = #30;

  { TStream registration records }

const
  RFileInputLine: TStreamRec = (
     ObjType: otFileInputLine;
     VmtLink: TypeOf(TFileInputLine);
     Load:    @TFileInputLine.Load;
     Store:   @TFileInputLine.Store
  );

const
  RFileCollection: TStreamRec = (
     ObjType: otFileCollection;
     VmtLink: TypeOf(TFileCollection);
     Load:    @TFileCollection.Load;
     Store:   @TFileCollection.Store
  );

const
  RFileList: TStreamRec = (
     ObjType: otFileList;
     VmtLink: TypeOf(TFileList);
     Load:    @TFileList.Load;
     Store:   @TFileList.Store
  );

const
  RFileInfoPane: TStreamRec = (
     ObjType: otFileInfoPane;
     VmtLink: TypeOf(TFileInfoPane);
     Load:    @TFileInfoPane.Load;
     Store:   @TFileInfoPane.Store
  );

const
  RFileDialog: TStreamRec = (
     ObjType: otFileDialog;
     VmtLink: TypeOf(TFileDialog);
     Load:    @TFileDialog.Load;
     Store:   @TFileDialog.Store
  );

const
  RSortedListBox: TStreamRec = (
     ObjType: otSortedListBox;
     VmtLink: TypeOf(TSortedListBox);
     Load:    @TSortedListBox.Load;
     Store:   @TSortedListBox.Store
  );

{procedure RegisterStdDlg;}
function GetFileNameDialog(Mask, Title, Name: PathStr; Buttons, HistoryID: Word): PathStr;


implementation

uses HistList, Advance, RStrings, Commands, Startup, DNHelp, DNPlat;


type
  PSearchRec = ^TSearchRec;

const
{$IFDEF UNIX}
  DirSep = '/';
{$ELSE}
  DirSep = '\';
{$ENDIF}
  AnyDrive = Directory + VolumeID;

{ Unlike FExpand of Advance it also follows .. on a network share }
function Expand(const Path: String): String;
begin
  Expand := PlatExpandPath(Path);
end;

function AddSep(const Path: String): String;
begin
  if (Path <> '') and (Path[Length(Path)] in ['\', '/']) then AddSep := Path
  else AddSep := Path + DirSep;
end;

{ The folder above Dir; the top gives itself }
function Above(const Dir: String): String;
begin
  Above := AddSep(Expand(AddSep(Dir) + '..'));
end;

{ Asks for the name as it is: * and ? may be part of one on Unix }
function PathAttr(const Path: String; var Attr: Word): Boolean;
var
  F: File;
begin
  Attr := 0;
  Assign(F, Path);
  Dos.GetFAttr(F, Attr);
  PathAttr := DosError = 0;
end;

function PathExists(const Path: String): Boolean;
var
  Attr: Word;
begin
  PathExists := PathAttr(Path, Attr);
end;

function IsDir(const Path: String): Boolean;
var
  Attr: Word;
begin
  IsDir := PathAttr(Path, Attr) and (Attr and Directory <> 0);
end;

function PathValid(const Path: String): Boolean;
begin
{$IFNDEF UNIX}
  if (Length(Path) <= 3) and (Copy(Path, 2, 1) = ':') then PathValid := ValidDrive(Path[1]) else
{$ENDIF}
  PathValid := IsDir(Path);
end;

{ Of a name without its folder }
function ValidFileName(const Name: String): Boolean;
var
  I: Integer;
begin
  ValidFileName := False;
  if Name = '' then Exit;
  for I := 1 to Length(Name) do
{$IFDEF UNIX}
    if Name[I] = #0 then Exit;
{$ELSE}
    if Name[I] in [#0..#31, '<', '>', ':', '"', '|', '?', '*'] then Exit;
{$ENDIF}
  ValidFileName := True;
end;

{ The shape of a name in a column of W characters, cut like in the panels }
function CutName(const S: String; W: Integer): String;
begin
  if StrCells(S) <= W then CutName := S
  else CutName := CutCells(S, W - 1) + '~';
end;

{ Capitals are the same as small letters, on every system }
function Fits(const Name, AMask: String): Boolean;
var
  N, Mask: String;

  function Match(I, J: Integer): Boolean;
  begin
    Match := False;
    while I <= Length(Mask) do
    begin
      if Mask[I] = '*' then
      begin
        while (I <= Length(Mask)) and (Mask[I] = '*') do Inc(I);
        Match := True;
        if I > Length(Mask) then Exit;
        while J <= Length(N) do
        begin
          if Match(I, J) then Exit;
          Inc(J);
        end;
        Match := False;
        Exit;
      end;
      if J > Length(N) then Exit;
      if (Mask[I] <> '?') and (Mask[I] <> N[J]) then Exit;
      Inc(I); Inc(J);
    end;
    Match := J > Length(N);
  end;

begin
  N := UpText(Name);
  Mask := UpText(AMask);
  Fits := True;
  if Match(1, 1) then Exit;
  { *.* is every file, and *. those without a dot }
  Fits := False;
  if (Pos('.', Name) > 0) or (Length(Name) = 255) then Exit;
  N := N + '.';
  Fits := Match(1, 1);
end;

function IsWild(const S: String): Boolean;
begin
  IsWild := (Pos('?',S) > 0) or (Pos('*',S) > 0);
end;

{ TFileInputLine }

constructor TFileInputLine.Init(var Bounds: TRect; AMaxLen: Integer);
begin
  TInputLine.Init(Bounds, AMaxLen);
  EventMask := EventMask or evBroadcast;
end;

procedure TFileInputLine.HandleEvent(var Event: TEvent);
var
  P: PSearchRec;
begin
  TInputLine.HandleEvent(Event);
  if (Event.What = evBroadcast) and (Event.Command = cmFileFocused) and
    (State and sfSelected = 0) then
  begin
     P := PSearchRec(Event.InfoPtr);
     if P^.Attr and AnyDrive = AnyDrive then
        Data^ := P^.Name[3] + ':' + PFileDialog(Owner)^.WildCard
     else if P^.Attr and Directory <> 0 then
        Data^ := P^.Name + DirSep + PFileDialog(Owner)^.WildCard
     else Data^ := P^.Name;
     { what was there may have been longer, and scrolled }
     SelectAll(False);
  end;
end;

{ TFileCollection }

function TFileCollection.Compare(Key1, Key2: Pointer): Integer;
var
  A, B: PSearchRec;
  U1, U2: String;

  function Rank(P: PSearchRec): Integer;
  begin
    if P^.Attr and AnyDrive = AnyDrive then Rank := 3
    else if P^.Attr and Directory = 0 then Rank := 1
    else if P^.Name = '..' then Rank := 0
    else Rank := 2;
  end;

begin
  A := Key1; B := Key2;
  if Rank(A) <> Rank(B) then
  begin
    if Rank(A) > Rank(B) then Compare := 1 else Compare := -1;
    Exit;
  end;
  { Names that differ in capitals only stay apart. Capitals come first then,
    and GetKey relies on that. }
  U1 := UpStrg(A^.Name); U2 := UpStrg(B^.Name);
  if U1 = U2 then begin U1 := A^.Name; U2 := B^.Name end;
  if U1 = U2 then Compare := 0
  else if U1 > U2 then Compare := 1
  else Compare := -1;
end;

procedure TFileCollection.FreeItem(Item: Pointer);
begin
  Dispose(PSearchRec(Item));
end;

function TFileCollection.GetItem(var S: TStream): Pointer;
var
  Item: PSearchRec;
begin
  New(Item);
  S.Read(Item^, SizeOf(TSearchRec));
  GetItem := Item;
end;

procedure TFileCollection.PutItem(var S: TStream; Item: Pointer);
begin
  S.Write(Item^, SizeOf(TSearchRec));
end;



{ TSortedListBox }

constructor TSortedListBox.Init(var Bounds: TRect; ANumCols: Word;
  AScrollBar: PScrollBar);
begin
  TListBox.Init(Bounds, ANumCols, AScrollBar);
  SearchPos := 0;
  ShowCursor;
  SetCursor(1,0);
end;

procedure TSortedListBox.HandleEvent(var Event: TEvent);
var
  CurString: String;
  OldPos, NewPos, OldValue, Value, I: Integer;
  Ch: Char;

function Equal(const S1, S2: String; Count: Word): Boolean;
var
  I: Word;
begin
  Equal := False;
  if (Length(S1) < Count) or (Length(S2) < Count) then Exit;
  for I := 1 to Count do
    if S1[I] <> S2[I] then Exit;
  Equal := True;
end;

{ Value becomes the first item that begins like S }
function Find(S: String): Boolean;
var
  L: Integer;
begin
  Find := False;
  if List = nil then Exit;
  L := Length(S);
  PSortedCollection(List)^.Search(GetKey(S), Value);
  if Value < Range then Find := Equal(UpText(GetText(Value, 255)), UpText(S), L);
end;

begin
  OldValue := Focused;
  { a space can be the next letter of a name }
  if (Event.What <> evKeyDown) or (Event.CharCode <> ' ') or (SearchPos = 0) then
    TListBox.HandleEvent(Event);
  if OldValue <> Focused then SearchPos := 0;
  if (Event.What = evKeyDown) and (Event.CharCode <> #0) then
  begin
    Ch := Event.CharCode;
    Value := Focused;
    if Value < Range then CurString := GetText(Value, 255)
    else CurString := '';
    OldPos := SearchPos;
    if Event.KeyCode = kbBack then
    begin
      if SearchPos = 0 then Exit;
      I := PrevAt(CurString, SearchPos);
      if Find(Copy(CurString, 1, I)) then SearchPos := I;
    end
    else if (TypedText(Event) <> '') and Find(Copy(CurString, 1, SearchPos) + TypedText(Event)) then Inc(SearchPos, Length(TypedText(Event)))
    else if Ch = '.' then
    begin
      { on to the next dot in this name }
      Value := Focused;
      I := SearchPos + 1;
      while (I <= Length(CurString)) and (CurString[I] <> '.') do Inc(I);
      if I <= Length(CurString) then SearchPos := I;
    end;
    if SearchPos <> OldPos then
      if Value <> OldValue then
      begin
        { the scroll bar reports the move, and that counts as leaving the name }
        NewPos := SearchPos;
        FocusItem(Value);
        SearchPos := NewPos;
        { Assumes ListControl will set the cursor to the first character }
        { of the sfFocused item }
        SetCursor(Cursor.X+CellsTo(GetText(Value, 255), SearchPos), Cursor.Y);
      end
      else SetCursor(Cursor.X+CellsTo(CurString, SearchPos)-CellsTo(CurString, OldPos), Cursor.Y);
    if (SearchPos <> OldPos) or (Ch in ['A'..'Z','a'..'z',#128..#255]) then
      ClearEvent(Event)
    else if (Ch = ' ') and (OldPos > 0) then TListBox.HandleEvent(Event);
  end;
end;

function TSortedListBox.GetKey(var S: String): Pointer;
begin
  GetKey := @S;
end;

procedure TSortedListBox.NewList(AList: PCollection);
begin
  TListBox.NewList(AList);
  SearchPos := 0;
end;

{ TFileList }

constructor TFileList.Init(var Bounds: TRect; AWildCard: PathStr;
  AScrollBar: PScrollBar);
begin
  TSortedListBox.Init(Bounds, 1, AScrollBar);
end;

destructor TFileList.Done;
begin
  if List <> nil then Dispose(List, Done);
  TListBox.Done;
end;

procedure TFileList.Select;
var Event: TEvent;
begin
 if (List <> nil) and (List^.Count > 0)
  then
     begin
       Event.What := evBroadcast;
       Event.Command := cmFileFocused;
       Event.InfoPtr := List^.At(Focused);
       Owner^.HandleEvent(Event);
       Inherited Select;
     end
  else {Owner^.SelectNext(False)};
end;

function TFileList.DataSize: Word;
begin
  DataSize := 0;
end;

procedure TFileList.FocusItem(Item: Integer);
begin
  TSortedListBox.FocusItem(Item);
  if (List <> nil) and (Item < List^.Count) then
    Message(Owner, evBroadcast, cmFileFocused, List^.At(Item));
end;

{procedure TFileList.GetData(var Rec);
begin
end;
}


{ In capitals: of the names that differ in capitals only, that is the first }
function TFileList.GetKey(var S: String): Pointer;
const
  SR: TSearchRec = ();
begin
  SR.Attr := 0;
  SR.Name := UpStrg(S);
  GetKey := @SR;
end;

function TFileList.GetText(Item: Integer; MaxLen: Integer): String;
var
  S: String;
begin
  S := PSearchRec(List^.At(Item))^.Name;
  { MaxLen is 255 when the name is needed, and not its place on the screen }
  if MaxLen < 255 then S := CutName(S, Size.X - 2);
  GetText := S;
end;

procedure TFileList.HandleEvent(var Event: TEvent);
begin
  if (Event.What = evMouseDown) and (Event.Double) then
  begin
    Event.What := evCommand;
    Event.Command := cmOK;
    PutEvent(Event);
    ClearEvent(Event);
  end
  else TSortedListBox.HandleEvent(Event);
end;

{ The files or the folders beside AWildCard }
function ReadFolder(const AWildCard: String; Folders: Boolean): PFileCollection;
var
  S: SearchRec;
  C: PFileCollection;
  Dir: DirStr;
  Name: NameStr;
  Ext: ExtStr;
  Full, Up, Hid: Boolean;
{$IFNDEF UNIX}
  D: Char;
{$ENDIF}

  { By name: SearchRec has other fields and longer names than that of Turbo Pascal }
  procedure Add(const AName: String; AAttr: Byte; ATime, ASize: LongInt);
  var
    P: PSearchRec;
  begin
    P := nil;
    if C^.Count < MaxCollectionSize then P := MemAlloc(SizeOf(P^));
    if P = nil then begin Full := True; Exit end;
    P^.Name := AName;
    P^.Attr := AAttr;
    P^.Time := ATime;
    P^.Size := ASize;
    C^.Insert(P);
  end;

begin
  FSplit(Expand(AWildCard), Dir, Name, Ext);
  C := New(PFileCollection, Init(50, 200));
  Full := False;
  Hid := SystemData.Options and ossShowHidden <> 0;
  Up := Folders and (Above(Dir) <> Dir);
{$IFNDEF UNIX}
  if Folders then
    for D := 'A' to 'Z' do
      if ValidDrive(D) then Add('[-' + D + '-]', AnyDrive, $210000, 0);
{$ENDIF}
  FindFirst(Dir + x_x, ReadOnly + Archive + SysFile + Hidden + Directory, S);
  while (DosError = 0) and not Full do
  begin
    if S.Name = '..' then
    begin
      if Up then Add('..', Directory, S.Time, 0);
      Up := False;
    end
    else if (S.Name <> '.') and (Hid or (S.Attr and Hidden = 0)) and
      ((S.Attr and Directory <> 0) = Folders) then
      if Folders then Add(S.Name, Directory, S.Time, 0)
      else if Fits(S.Name, Name + Ext) then
        Add(S.Name, S.Attr and not (Directory + VolumeID), S.Time, S.Size);
    FindNext(S);
  end;
  FindClose(S);
  { a folder that cannot be read can still be left }
  if Up then Add('..', Directory, $210000, 0);
  if Full then Msg(dlStdDlgManyFiles, nil, mfOkButton + mfWarning);
  ReadFolder := C;
end;

procedure TFileList.ReadDirectory(AWildCard: PathStr);
begin
  NewList(ReadFolder(AWildCard, False));
end;

procedure TFileList.SetData(var Rec);
begin
  {with PFileDialog(Owner)^ do}
  ReadDirectory(PFileDialog(Owner)^.Directory^ + PFileDialog(Owner)^.WildCard);
end;

{ TDirectoryList }

function TDirectoryList.GetKey(var S: String): Pointer;
const
  SR: TSearchRec = ();
var
  I: Integer;
begin
  SR.Attr := Directory;
  SR.Name := UpStrg(S);
  { a folder may be called [x], but then it comes before the drives }
  if Copy(S, 1, 1) = '[' then
  begin
    PSortedCollection(List)^.Search(@SR, I);
    if (I >= List^.Count) or
      (UpStrg(Copy(PSearchRec(List^.At(I))^.Name, 1, Length(S))) <> SR.Name) then
      SR.Attr := AnyDrive;
  end;
  GetKey := @SR;
end;

function TDirectoryList.GetText(Item: Integer; MaxLen: Integer): String;
var
  S: String;
begin
  with PSearchRec(List^.At(Item))^ do
    if Attr and AnyDrive = AnyDrive then S := Name
    else S := Name + DirSep;
  if MaxLen < 255 then S := CutName(S, Size.X - 2);
  GetText := S;
end;

procedure TDirectoryList.ReadDirectory(AWildCard: PathStr);
begin
  NewList(ReadFolder(AWildCard, True));
end;

{ TFileInfoPane }

constructor TFileInfoPane.Init(var Bounds: TRect);
begin
  TView.Init(Bounds);
  EventMask := EventMask or evBroadcast;
end;

procedure TFileInfoPane.Draw;
var
  B: TDrawBuffer;
  D: String[20];
  M: String[20];
  Color: Word;
  Time: DateTime;
  Path: String;
  Line: String;
begin
  { Display path; its end says more than its beginning }
  Path := Expand(PFileDialog(Owner)^.Directory^+PFileDialog(Owner)^.WildCard);
  if StrCells(Path) > Size.X - 2 then
  begin
    while (Path <> '') and (StrCells(Path) > Size.X - 5) do Delete(Path, 1, NextAt(Path, 0));
    Path := '...' + Path;
  end;
  Color := GetColor($01);
  MoveChar(B, ' ', Color, Size.X);
  MoveStr(B[1], Path, Color);
  WriteLine(0, 0, Size.X, 1, B);

  { Display file }
  MoveChar(B, ' ', Color, Size.X);
  if S.Name <> '' then
  begin
    UnpackTime(S.Time, Time);
    with Time do
      MakeDate(0, Day, Month, Year mod 100, Hour, Min, M);
    if S.Attr and AnyDrive = AnyDrive then D := GetString(dlDrive)
    else if S.Attr and Directory <> 0 then D := GetString(dlDirectory)
    else System.Str(LongWord(S.Size), D);
    Line := AddSpace(D, 10) + '  ' + M;
    if CountryInfo.TimeFmt <> 1 then Line := Line + 'm';
    Path := CutName(S.Name, Size.X - Length(Line) - 3);
    MoveStr(B[1], FitCells(Path, Size.X - Length(Line) - 3) + ' ' + Line, Color);
  end;
  WriteLine(0, 1, Size.X, 1, B);

  { Fill in rest of rectangle }
  MoveChar(B, ' ', Color, Size.X);
  WriteLine(0, 2, Size.X, Size.Y-2, B);
end;


function TFileInfoPane.GetPalette: PPalette;
const
  P: String[Length(CInfoPane)] = CInfoPane;
begin
  GetPalette := @P;
end;

procedure TFileInfoPane.HandleEvent(var Event: TEvent);
begin
  TView.HandleEvent(Event);
  if (Event.What = evBroadcast) and (Event.Command = cmFileFocused) then
  begin
    S := PSearchRec(Event.InfoPtr)^;
    DrawView;
  end;
end;

{ TFileDialog }

constructor TFileDialog.Init;
var
  Control: PView;
  R: TRect;
  S: String;
  Opt: Word;
  W, F: Integer;          { width; where the list of files ends }
begin
  W := Desktop^.Size.X - 2;
  if W > 76 then W := 76;
  if W < 47 then W := 47;
  F := 17 + (W - 47) * 2 div 3;
  R.Assign(0,1,W,20);
  TDialog.Init(R, ATitle);
  Options := Options or ofCentered;
  if AOptions and fdOpenButton <> 0
    then HelpCtx := hcOpenFileDialog
    else HelpCtx := hcSelectFileDialog;
  WildCard := AWildCard;

  R.Assign(3,3,W-16,4);
  FileName := New(PFileInputLine, Init(R, 255));
  FileName^.Data^ := WildCard;
  Insert(FileName);
  R.Assign(2,2,3+CStrLen(InputName),3);
  Control := New(PLabel, Init(R, InputName, FileName));
  Insert(Control);
  R.Assign(W-16,3,W-13,4);
  Control := New(PHistory, Init(R, FileName, HistoryId));
  Insert(Control);


  R.Assign(F,6,F+1,15);
  Control:=New(PScrollBar, Init(R));
  Insert(Control);
  R.Assign(3,6,F,15);
  FileList := New(PFileList, Init(R, WildCard, PScrollBar(Control)));
  FileList^.HelpCtx := {hcOpen_Files}0;
  Insert(FileList);
  R.Assign(2,5,8,6);
  Control := New(PLabel, Init(R, GetString(dlFiles), FileList));
  Insert(Control);

  R.Assign(W-13,6,W-12,15);
  Control:=New(PScrollBar, Init(R));
  Insert(Control);
  R.Assign(F+3,6,W-13,15);
  DirList := New(PDirectoryList, Init(R, WildCard, PScrollBar(Control)));
  DirList^.HelpCtx := {hcOpen_Director}0;
  Insert(DirList);
  R.Assign(F+2,5,W-13,6);
  Control := New(PLabel, Init(R, GetString(dlDirectoriesLabel), DirList));
  Insert(Control);


  R.Assign(W-12,3,W-2,5);
  Opt := bfDefault;
  if AOptions and fdOpenButton <> 0 then
  begin
    Control:=New(PButton, Init(R, GetString(dlOpen), cmFileOpen, Opt));
    Control^.HelpCtx:={hcOpenButton}0;
    Insert(Control);
    Opt := bfNormal;
    Inc(R.A.Y,3); Inc(R.B.Y,3);
  end;
  if AOptions and fdOkButton <> 0 then
  begin
    Control:=New(PButton, Init(R, GetString(dlOKButton), cmFileOpen, Opt));
    Control^.HelpCtx:={hcOK}0;
    Insert(Control);
    Opt := bfNormal;
    Inc(R.A.Y,3); Inc(R.B.Y,3);
  end;
  if AOptions and fdReplaceButton <> 0 then
  begin
    Insert(New(PButton, Init(R, GetString(dlReplace),cmFileReplace, Opt)));
    Opt := bfNormal;
    Inc(R.A.Y,3); Inc(R.B.Y,3);
  end;
  if AOptions and fdClearButton <> 0 then
  begin
    Insert(New(PButton, Init(R, GetString(dlClear),cmFileClear, Opt)));
    Opt := bfNormal;
    Inc(R.A.Y,3); Inc(R.B.Y,3);
  end;
  Control:=New(PButton, Init(R, GetString(dlCancelButton), cmCancel, bfNormal));
  Control^.HelpCtx:={hcCancelButton}0;
  Insert(Control);
  Inc(R.A.Y,3); Inc(R.B.Y,3);
  if AOptions and fdHelpButton <> 0 then
  begin
    Control:=New(PButton, Init(R, GetString(dlHelpButton), cmHelp, bfNormal));
    Insert(Control);
    Inc(R.A.Y,3); Inc(R.B.Y,3);
  end;

  R.Assign(1,16,W-1,18);
  Control := New(PFileInfoPane, Init(R));
  Insert(Control);

  SelectNext(False);

  if AOptions and fdNoLoadDir = 0 then ReadDirectory;
end;

constructor TFileDialog.Load(var S: TStream);
var
  ACurDir: DirStr;
  ViewId: Word;
begin
  TDialog.Load(S);
  S.Read(WildCard, SizeOf(PathStr));
  GetSubViewPtr(S, FileName);
  GetSubViewPtr(S, FileList);

  ReadDirectory;
end;


destructor TFileDialog.Done;
begin
  DisposeStr(Directory);
  TDialog.Done;
end;

procedure TFileDialog.GetData(var Rec);
begin
  GetFilename(FNameStr(Rec));
end;

procedure TFileDialog.GetFileName(var S: FNameStr);
var
  Path: FNameStr;
  Name: NameStr;
  Ext: ExtStr;
  TPath: FNameStr;
  TName: NameStr;
  TExt: NameStr;

function LTrim(S: String): String;
begin
  while (S <> '') and (S[1] = ' ') do System.Delete(S, 1, 1);
  LTrim := S;
end;

function RTrim(S: String): String;
begin
  while (S <> '') and (S[Length(S)] = ' ') do Dec(S[0]);
  RTrim := S;
end;

{ Puts the folder of the dialog in front of a name that does not have its own }
procedure Complete(var S: FNameStr);
begin
{$IFDEF UNIX}
  if (S = '~') and not PathExists(Directory^ + S) then S := '~/';
  if Copy(S, 1, 2) = '~/' then Exit;
{$ELSE}
  if Copy(S, 2, 1) = ':' then Exit;
{$ENDIF}
  if (S = '') or not (S[1] in ['\', '/']) then S := Directory^ + S
{$IFNDEF UNIX}
  { on the drive that is shown }
  else if (Copy(S, 2, 1) <> S[1]) and (Copy(Directory^, 2, 1) = ':') then
    S := Copy(Directory^, 1, 2) + S
{$ENDIF}
  ;
end;

{$IF DEFINED(FPC) AND NOT DEFINED(CPUI8086)}
function NoWildChars(S: String): String;
var
  I: Integer;
  R: String;
begin
  R := '';
  for I := 1 to Length(S) do
    if (S[I] <> '?') and (S[I] <> '*') then
      R := R + S[I];
  NoWildChars := R;
end;
{$ELSE}
function NoWildChars(S: String): String; assembler;
asm
        PUSH    DS
        LDS     SI,S
        XOR     AX,AX
        LODSB
        XCHG    AX,CX
        LES     DI,@Result
        INC     DI
@@1:    LODSB
        CMP     AL,'?'
        JE      @@2
        CMP     AL,'*'
        JE      @@2
        STOSB
@@2:    LOOP    @@1
        XCHG    AX,DI
        MOV     DI,WORD PTR @Result
        SUB     AX,DI
        DEC     AX
        STOSB
        POP     DS
end;
{$ENDIF}

begin
  S := FileName^.Data^; ClrIO;
  { a name in the list may begin or end with a space on Unix }
{$IFNDEF UNIX}
  S := RTrim(S);
{$ENDIF}
  if (S <> LTrim(RTrim(S))) and not PathExists(Directory^ + S) then S := LTrim(RTrim(S));
  Complete(S);
  S := Expand(S);
  if Abort then Exit;
  FSplit(S, Path, Name, Ext);
  if ((Name = '') or (Ext = '')) and not PathExists(S) then
  begin
    FSplit(WildCard, TPath, TName, TExt);
    if ((Name = '') and (Ext = '')) then S := Path + TName + TExt
    else if Name = '' then
    begin
{$IFNDEF UNIX}              { there it is a name of its own, like .profile }
      S := Path + TName + Ext
{$ENDIF}
    end
    else if IsWild(Name) then S := Path + Name + TExt
    else begin
      TExt := NoWildChars(TExt);
      if TExt <> '.' then S := Path + Name + TExt;
    end;
  end;
end;

procedure TFileDialog.HandleEvent(var Event: TEvent);

 procedure Go;
   procedure SuperFocus(var List: PCollection; curent: Integer);
   begin
    if List^.Count > 0 then
     begin
       Event.What := evBroadcast;
       Event.Command := cmFileFocused;
       Event.InfoPtr := List^.At(curent);
       Owner^.HandleEvent(Event);
     end;
   end;

 begin
  if (FileList^.State and sfSelected >0) then
       SuperFocus(FileList^.List,FileList^.Focused);
  if (DirList^.State and sfSelected >0)  then
       SuperFocus(DirList^.List,DirList^.Focused);
  ClearEvent(Event);
 end;

begin
  if Event.What = evKeyDown then
   begin
    if (FileName^.State  AND sfSelected)=0 then
     Case Event.KeyCode of
      kbRight:
       begin
        if (Current=PView(FileName))
         then
          if (FileList^.List^.Count=0)
           then DirList^.Select
           else SelectNext(False)
         else SelectNext(False);
        Go;
       end;
      kbShiftTab,kbLeft:
       begin
        if (Current=PView(DirList))
         then
          if (FileList^.List^.Count=0)
           then FileName^.Select
           else SelectNext(True)
         else SelectNext(True);
        Go;
       end;
     end;
    Case Event.KeyCode of
      kbTab:
       begin
        if (Current=PView(FileName))
         then
           if (FileList^.List^.Count=0)
           then DirList^.Select
           else SelectNext(False)
         else SelectNext(False);
        Go;
       end;
     end;

   end;
  TDialog.HandleEvent(Event);

  if Event.What = evCommand then
    case Event.Command of
      cmFileOpen, cmFileReplace, cmFileClear:
        begin
          EndModal(Event.Command);
          ClearEvent(Event);
        end;
    end;
end;

procedure TFileDialog.SetData(var Rec);
begin
  TDialog.SetData(Rec);
  if (FNameStr(Rec) <> '') and (IsWild(PathStr(Rec))) then
  begin
    Valid(cmFileInit);
    FileName^.Select;
  end;
end;

procedure TFileDialog.ReadDirectory;
  var D: DirStr;
      N: NameStr;
      X: ExtStr;
      There: Boolean;
begin
  FSplit(Expand(WildCard), D, N, X);
  WildCard := N+X;
  { the folder for palettes or tables need not be there }
  There := IsDir(D);
  while not IsDir(D) and (Above(D) <> D) do D := Above(D);
  DisposeStr(Directory);
  Directory := NewStr(D);
  FileList^.ReadDirectory(D + WildCard);
  DirList^.ReadDirectory(D + WildCard);
  if not There then
  begin
    FileName^.Data^ := WildCard;
    FileName^.SelectAll(FileName^.State and sfSelected <> 0);
  end;
end;

procedure TFileDialog.Store(var S: TStream);
begin
  TDialog.Store(S);
  S.Write(WildCard, SizeOf(PathStr));
  PutSubViewPtr(S, FileName);
  PutSubViewPtr(S, FileList);
end;


function TFileDialog.Valid(Command: Word): Boolean;
var
  FName: FNameStr;
  Dir: DirStr;
  Name: NameStr;
  Ext: ExtStr;

function CheckDirectory(const S: String): Boolean;
begin
  CheckDirectory := True;
  if PathValid(S) then Exit;
  ErrMsg(erInvalidDrive);
  FileName^.Select;
  CheckDirectory := False;
end;

procedure Enter(const ADir: String);
var
  Event: TEvent;
begin
  DisposeStr(Directory);
  Directory := NewStr(AddSep(ADir));
  DirList^.ReadDirectory(Directory^+WildCard);
  FileList^.ReadDirectory(Directory^+WildCard);
  if Command = cmFileInit then Exit;
  if (DirList^.State and sfSelected = 0) and (FileList^.List^.Count > 0) then
    FileList^.Select
  else if DirList^.List^.Count > 0 then
  begin
    Event.What := evBroadcast;
    Event.Command := cmFileFocused;
    Event.InfoPtr := DirList^.List^.At(0);
    Owner^.HandleEvent(Event);
  end;
end;

begin
  Valid := Command = 0;
  if (Command = 0) or not TDialog.Valid(Command) then Exit;
  Valid := True;
  if Command = cmCancel then Exit;
  GetFileName(FName);
  Valid := False;
  if Abort then Exit;
  Valid := True;
  if Command = cmFileClear then Exit;
  Valid := False;
  FSplit(FName, Dir, Name, Ext);
  { a path that was cut would be another file }
  if Length(Directory^) + Length(FileName^.Data^) > 255 then ErrMsg(erInvalidFileName)
  else if IsWild(Name + Ext) and not PathExists(FName) then
  begin
    if CheckDirectory(Dir) then
    begin
      WildCard := Name+Ext;
      Enter(Dir);
    end;
  end
  else if IsDir(FName) then Enter(FName)
  else if CheckDirectory(Dir) then
    if ValidFileName(Name + Ext) then Valid := True
    else ErrMsg(erInvalidFileName);
end;

{ TDirCollection }

procedure TDirCollection.FreeItem(Item: Pointer);
var
  DirItem: PDirEntry absolute Item;
begin
  DisposeStr(DirItem^.DisplayText);
  DisposeStr(DirItem^.Directory);
  Dispose(DirItem);
end;

function TDirCollection.GetItem(var S: TStream): Pointer;
var
  DirItem: PDirEntry;
begin
  New(DirItem);
  DirItem^.DisplayText := S.ReadStr;
  DirItem^.Directory := S.ReadStr;
  GetItem := DirItem;
end;


procedure TDirCollection.PutItem(var S: TStream; Item: Pointer);
var
  DirItem: PDirEntry absolute Item;
begin
  S.WriteStr(DirItem^.DisplayText);
  S.WriteStr(DirItem^.Directory);
end;

{
procedure RegisterStdDlg;
begin
  RegisterType(RFileInputLine);
  RegisterType(RFileCollection);
  RegisterType(RFileList);
  RegisterType(RFileInfoPane);
  RegisterType(RFileDialog);
  RegisterType(RSortedListBox);
end;
}

function GetFileNameDialog(Mask, Title, Name: PathStr; Buttons, HistoryID: Word): PathStr;
 var S: PathStr;
     D: PFileDialog;
     B: Boolean;
begin
  S := ''; B := Off; if Mask = '' then begin Mask := x_x; B := On end;
  D := PFileDialog(Application^.ValidView(New(PFileDialog,
        Init(Mask, Title, Name, Buttons, HistoryID))));
  GetFileNameDialog := '';
  if D = nil then Exit;
  if B then D^.SetData(S);
  if Desktop^.ExecView(D) <> cmCancel then D^.GetFileName(S);
  Dispose(D, Done);
  if S <> '' then
    begin
       S := FExpand(S);
       HistoryAdd(HistoryID, S);
    end;
  GetFileNameDialog := S
end;


end.

