{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - text that was not saved when dn ended
//
//  While a text in the editor is changed and not saved, a copy of it lies in
//  the folder dn-unsaved beside the settings, see dngsafe.pas. It goes when
//  the text is saved or closed. When it is still there at the next start, dn
//  ended without being asked to: it is offered again then.
//
/////////////////////////////////////////////////////////////////////////}
unit SafeText;
{$MODE OBJFPC}{$H+}

interface

{ An editor appears and goes away }
procedure SafeAdd(Editor: Pointer);
procedure SafeGone(Editor: Pointer);
{ Its text is saved, or not wanted }
procedure SafeDrop(Editor: Pointer);
procedure SafeIdle;
{ Whether SafeIdle has something to do now }
function  SafeDue: Boolean;

var
  SafeReady: Boolean = False;            { the desktop stands, and questions may be asked }

implementation

uses
  Objects, Drivers, Views, Dialogs, SysUtils, dngfs, dngtool, dngsafe, Advance, Commands, DnApp, DnUtil, DnMessages, Startup, MicroEd, KeepText,
  SBlocks, TagMeta, MailView;

type
  TKept = record
    Ed: PFileEditor;
    Safe: TSafe;
    Settled: QWord;                      { when somebody said that it need not be saved }
  end;

var
  All: array of TKept;
  Asked: Boolean = False;

const
  NoName = 'Untitled.TXT';

function IndexOf(Editor: Pointer): Integer;
begin
  Result := High(All);
  while (Result >= 0) and (Pointer(All[Result].Ed) <> Editor) do Dec(Result);
end;

procedure SafeAdd(Editor: Pointer);
begin
  if IndexOf(Editor) >= 0 then Exit;
  SetLength(All, Length(All) + 1);
  All[High(All)].Ed := Editor;
  All[High(All)].Safe := TSafe.Create;
  All[High(All)].Settled := 0;
end;

procedure SafeDrop(Editor: Pointer);
var
  I: Integer;
begin
  I := IndexOf(Editor);
  if I < 0 then Exit;
  All[I].Settled := NowMs;
  if not All[I].Safe.Kept then Exit;
  U8On;
  All[I].Safe.Drop;
  U8Off;
end;

procedure SafeGone(Editor: Pointer);
var
  I: Integer;
begin
  I := IndexOf(Editor);
  if I < 0 then Exit;
  { a change that nobody was asked about stays. After the question other windows may ask theirs }
  if not All[I].Ed^.Modified or (All[I].Settled > 0) then SafeDrop(Editor);
  All[I].Safe.Free;
  Delete(All, I, 1);
end;

function PathOf(E: PFileEditor): AnsiString;
begin
  if E^.EditName = NoName then Result := '' else Result := FullPath(FromPanel(E^.EditName), '');
end;

procedure Keep(I: Integer);
var
  At: LongInt;
begin
  with All[I].Ed^ do
  begin
    At := -1;
    if WorkModified then At := LastLine;
    All[I].Safe.Keep('text', PathOf(All[I].Ed), KeepBytes(All[I].Ed^.Keep, FileLines, At, WorkString, ForcedCRLF <> cfNone, LineEndOf(All[I].Ed), OptimalFill));
  end;
end;

function SafeDue: Boolean;
var
  I: Integer;
begin
  Result := False;
  if SafeReady and not Asked then Exit(True);
  if SafeDir <> '' then
    for I := 0 to High(All) do
      if All[I].Ed^.Modified and (All[I].Safe.Rest = 0) then Exit(True);
end;

{ ---- at the start ---- }

type
  PLostDlg = ^TLostDlg;
  TLostDlg = object(TDialog)
    procedure HandleEvent(var Event: TEvent); virtual;
  end;

procedure TLostDlg.HandleEvent(var Event: TEvent);
begin
  inherited HandleEvent(Event);
  if (Event.What = evCommand) and ((Event.Command = cmYes) or (Event.Command = cmNo)) then
  begin
    EndModal(Event.Command);
    ClearEvent(Event);
  end;
end;

function Says(const L: TLost): ShortString;
begin
  if L.What = 'letter' then Result := Tr('A letter', 'Письмо')
  else if L.Path = '' then Result := Tr('A new text', 'Новый текст')
  else Result := CutCells(ToDos(NameOf(L.Path)), 40);
  Result := Result + ', ' + FormatDateTime('dd.mm.yyyy hh:nn', L.Time);
end;

function Ask(const L: TLosts): Word;
const
  Most = 8;
var
  D: PLostDlg;
  R: TRect;
  I, N: Integer;
  S: ShortString;
  Newer: Boolean;
begin
  N := Length(L);
  if N > Most then N := Most;
  Newer := False;
  for I := 0 to High(L) do if L[I].Newer then Newer := True;
  R.Assign(0, 0, 64, 7 + N + 2 * Ord(Newer));
  D := New(PLostDlg, Init(R, Tr('Not saved', 'Не сохранено')));
  D^.Options := D^.Options or ofCentered;
  R.Assign(3, 2, 61, 3);
  D^.Insert(New(PStaticText, Init(R, Tr('dn ended before this was saved:', 'dn закончил работу, не сохранив:'))));
  for I := 0 to N - 1 do
  begin
    S := Says(L[I]);
    if L[I].Newer then S := S + ' *';
    if (I = Most - 1) and (Length(L) > Most) then
    begin
      Str(Length(L) - Most + 1, S);
      S := Tr('and ' + S + ' more', 'и ещё ' + S);
    end;
    R.Assign(5, 3 + I, 61, 4 + I);
    D^.Insert(New(PStaticText, Init(R, S)));
  end;
  if Newer then
  begin
    R.Assign(3, 4 + N, 61, 5 + N);
    D^.Insert(New(PStaticText, Init(R, Tr('* The file was changed after that.', '* Файл изменён позже.'))));
  end;
  R.Assign(3, D^.Size.Y - 3, 17, D^.Size.Y - 1);
  D^.Insert(New(PButton, Init(R, Tr('~O~pen', '~О~ткрыть'), cmYes, bfDefault)));
  R.Assign(18, D^.Size.Y - 3, 38, D^.Size.Y - 1);
  D^.Insert(New(PButton, Init(R, Tr('~M~ove to trash', 'В ~к~орзину'), cmNo, bfNormal)));
  R.Assign(39, D^.Size.Y - 3, 61, D^.Size.Y - 1);
  D^.Insert(New(PButton, Init(R, Tr('~A~sk me later', '~С~просить потом'), cmCancel, bfNormal)));
  D^.SelectNext(False);
  Ask := Desktop^.ExecView(D);
  Dispose(D, Done);
end;

procedure Open(const L: TLost);
var
  I: Integer;
  E: PFileEditor;
  F, Real: ShortString;
begin
  U8On;
  F := ToPanel(LostFile(L));
  if L.Path = '' then Real := NoName else Real := ToPanel(L.Path);
  { the desktop may have opened the file already }
  E := nil;
  for I := 0 to High(All) do
    if (E = nil) and (L.Path <> '') and not All[I].Ed^.Modified and not All[I].Ed^.SmartPad and (All[I].Ed^.Owner <> nil) then
      if SameName(PathOf(All[I].Ed), L.Path) then E := All[I].Ed;
  U8Off;
  if (F = '') or (Real = '') then Exit;
  if E <> nil then
  begin
    E^.UnLockFile;
    E^.LoadFile(F);
    PView(E^.Owner)^.Select;
  end
  else begin
    I := Length(All);
    PDnApplication(Application)^.EditText(F);
    if Length(All) = I then Exit;
    E := All[High(All)].Ed;
  end;
  if not E^.IsValid then Exit;
  E^.Adopt(Real);
  I := IndexOf(E);
  U8On;
  Keep(I);
  if All[I].Safe.Kept then ForgetLost(L, False);
  U8Off;
end;

procedure AskNow;
var
  L: TLosts;
  I: Integer;
  Letter: Boolean;
begin
  U8On;
  SafeDir := JoinPath(FullPath(FromPanel(SourceDir), ''), 'dn-unsaved');
  L := LostTexts;
  U8Off;
  if L = nil then Exit;
  case Ask(L) of
    cmYes:
      begin
        Letter := False;
        for I := 0 to High(L) do
          if L[I].What = 'letter' then
          begin
            { one letter is written at a time; the others are asked about the next time }
            if not Letter then MailLost(L[I]);
            Letter := True;
          end
          else Open(L[I]);
      end;
    cmNo:
      begin
        U8On;
        for I := 0 to High(L) do ForgetLost(L[I], True);
        U8Off;
      end;
  end;
end;

procedure SafeIdle;
var
  I: Integer;
begin
  if not Asked then
  begin
    { not while something else asks }
    if not SafeReady or (TheTopView <> nil) then Exit;
    Asked := True;
    AskNow;
  end;
  if SafeDir = '' then Exit;
  for I := 0 to High(All) do
    if not All[I].Ed^.Modified then SafeDrop(All[I].Ed)
    else if (All[I].Safe.Rest = 0) and ((All[I].Settled = 0) or (NowMs - All[I].Settled > 5000)) then
    begin
      All[I].Settled := 0;             { dn goes on after all, or it was changed again }
      U8On;
      Keep(I);
      U8Off;
    end;
end;

end.
