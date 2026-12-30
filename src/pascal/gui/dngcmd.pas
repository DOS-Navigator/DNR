{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: the command table
//  Shortcuts, menus, the command search, the key bar and the help screen are
//  all generated from this one table, so they cannot disagree.
//
/////////////////////////////////////////////////////////////////////////}
unit dngcmd;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngwin;

type
  TCmd = (cmNone,
    cmHelp, cmRename, cmView, cmEdit, cmCopy, cmMove, cmMkDir, cmDelete, cmPreview, cmMenu,
    cmOpen, cmNewFile, cmDuplicate, cmRenameAll, cmUndo, cmPack, cmPackLock, cmUnpack, cmTestArc, cmPdfJoin, cmTrashNow, cmClipCopy, cmClipCut, cmClipPaste, cmCopyPath, cmQuit,
    cmMark, cmMarkAll, cmMarkNone, cmMarkInvert, cmMarkMask, cmUnmarkMask, cmCompare, cmDirSize,
    cmSwitch, cmUp, cmBack, cmForward, cmRoot, cmHome, cmPlacesL, cmPlacesR, cmGoto, cmConnect, cmBookmark,
    cmSwap, cmMirror,
    cmPalette, cmOwn, cmFind, cmSeek, cmDiff, cmGit, cmGitFile, cmClone, cmByTag, cmTags, cmMeta, cmWeb, cmMail, cmMailTo, cmDay, cmMusic, cmMusPlay, cmMusNext, cmShell, cmOutput, cmRefresh,
    cmBrief, cmHidden, cmFilter, cmSortName, cmSortExt, cmSortSize, cmSortTime,
    cmTheme, cmBigger, cmSmaller, cmNormalSize,
    cmPages, cmNextPage, cmPrevPage, cmBeside, cmTerm, cmNewTerm);

  TCmdInfo = record
    Title: AnsiString;           { imperative, sentence case }
    Bar: AnsiString;             { short label for the key bar }
    Key: Word; Mods: Byte;
    Key2: Word; Mods2: Byte;
    Words: AnsiString;           { extra terms the command search matches }
  end;

  TMenu = record
    Title: AnsiString;           { first letter is the mnemonic }
    Items: array[0..21] of TCmd; { cmNone after the first gap = separator / end }
    Count: Integer;
  end;

const
  Cmds: array[TCmd] of TCmdInfo = (
    (Title: ''; Bar: ''; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: ''),
    (Title: 'Show all shortcuts'; Bar: 'Help'; Key: kkF1; Mods: 0; Key2: 0; Mods2: 0; Words: 'help keys keyboard'),
    (Title: 'Rename'; Bar: 'Rename'; Key: kkF2; Mods: 0; Key2: kkF6; Mods2: kmShift; Words: 'name'),
    (Title: 'View file'; Bar: 'View'; Key: kkF3; Mods: 0; Key2: 0; Mods2: 0; Words: 'read hex show pdf'),
    (Title: 'Edit file'; Bar: 'Edit'; Key: kkF4; Mods: 0; Key2: 0; Mods2: 0; Words: 'change text pdf pages'),
    (Title: 'Copy to other panel'; Bar: 'Copy'; Key: kkF5; Mods: 0; Key2: 0; Mods2: 0; Words: 'duplicate'),
    (Title: 'Move to other panel'; Bar: 'Move'; Key: kkF6; Mods: 0; Key2: 0; Mods2: 0; Words: 'cut'),
    (Title: 'New folder'; Bar: 'Folder'; Key: kkF7; Mods: 0; Key2: Ord('N'); Mods2: kmCtrl + kmShift; Words: 'mkdir directory create'),
    (Title: 'Delete to trash'; Bar: 'Delete'; Key: kkF8; Mods: 0; Key2: kkDel; Mods2: 0; Words: 'remove recycle erase'),
    (Title: 'Preview of the chosen file'; Bar: 'Preview'; Key: kkF9; Mods: 0; Key2: Ord('Q'); Mods2: kmCtrl; Words: 'quick look view'),
    (Title: 'Open the menu'; Bar: 'Menu'; Key: kkF10; Mods: 0; Key2: 0; Mods2: 0; Words: ''),

    (Title: 'Open'; Bar: 'Open'; Key: kkEnter; Mods: 0; Key2: 0; Mods2: 0; Words: 'launch enter run'),
    (Title: 'New file'; Bar: 'New file'; Key: kkF4; Mods: kmShift; Key2: Ord('N'); Mods2: kmCtrl; Words: 'create touch'),
    (Title: 'Duplicate here'; Bar: 'Duplicate'; Key: kkF5; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'copy clone'),
    (Title: 'Rename many files'; Bar: 'Rename all'; Key: kkF2; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'names batch bulk pattern counter number replace letters'),
    (Title: 'Undo copying, moving or renaming'; Bar: 'Undo'; Key: Ord('Z'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'take back revert restore'),
    (Title: 'Pack into an archive'; Bar: 'Pack'; Key: kkF1; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'compress zip 7z tar gz xz archive'),
    (Title: 'Pack with a password'; Bar: 'Pack'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'compress zip encrypt lock secret archive'),
    (Title: 'Unpack an archive'; Bar: 'Unpack'; Key: kkF2; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'extract decompress zip 7z tar gz archive'),
    (Title: 'Test an archive'; Bar: 'Test'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'check damaged broken zip 7z tar verify'),
    (Title: 'Join into one PDF'; Bar: 'Join'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'merge combine document pages pictures'),
    (Title: 'Delete permanently'; Bar: 'Erase'; Key: kkF8; Mods: kmShift; Key2: kkDel; Mods2: kmShift; Words: 'erase remove'),
    (Title: 'Copy files to clipboard'; Bar: 'Copy'; Key: Ord('C'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: ''),
    (Title: 'Cut files to clipboard'; Bar: 'Cut'; Key: Ord('X'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'move'),
    (Title: 'Paste files here'; Bar: 'Paste'; Key: Ord('V'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'insert'),
    (Title: 'Copy full path as text'; Bar: 'Copy path'; Key: Ord('C'); Mods: kmCtrl + kmShift; Key2: 0; Mods2: 0; Words: 'clipboard name'),
    (Title: 'Quit'; Bar: 'Quit'; Key: Ord('X'); Mods: kmAlt; Key2: Ord('W'); Mods2: kmCtrl; Words: 'exit close'),

    (Title: 'Mark or unmark'; Bar: 'Mark'; Key: kkSpace; Mods: 0; Key2: kkIns; Mods2: 0; Words: 'select'),
    (Title: 'Mark all'; Bar: 'Mark all'; Key: Ord('A'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'select everything'),
    (Title: 'Clear marks'; Bar: 'Clear'; Key: Ord('A'); Mods: kmCtrl + kmShift; Key2: 0; Mods2: 0; Words: 'unselect none deselect'),
    (Title: 'Invert marks'; Bar: 'Invert'; Key: kkStar; Mods: 0; Key2: Ord('I'); Mods2: kmCtrl; Words: 'select reverse'),
    (Title: 'Mark by pattern'; Bar: 'Mark *.x'; Key: kkPlus; Mods: 0; Key2: Ord('='); Mods2: kmAlt; Words: 'select mask wildcard group'),
    (Title: 'Unmark by pattern'; Bar: 'Unmark *.x'; Key: kkMinus; Mods: 0; Key2: Ord('-'); Mods2: kmAlt; Words: 'deselect mask wildcard'),
    (Title: 'Mark what differs from other panel'; Bar: 'Compare'; Key: kkF9; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'compare folders diff'),
    (Title: 'Measure folder size'; Bar: 'Size'; Key: kkF3; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'count bytes directory'),

    (Title: 'Switch panel'; Bar: 'Switch'; Key: kkTab; Mods: 0; Key2: 0; Mods2: 0; Words: 'other'),
    (Title: 'Go to parent folder'; Bar: 'Up'; Key: kkBack; Mods: 0; Key2: kkUp; Mods2: kmAlt; Words: 'up ..'),
    (Title: 'Go back'; Bar: 'Back'; Key: kkLeft; Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'history previous'),
    (Title: 'Go forward'; Bar: 'Forward'; Key: kkRight; Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'history next'),
    (Title: 'Go to top of drive'; Bar: 'Root'; Key: Ord('\'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'root'),
    (Title: 'Go to home folder'; Bar: 'Home'; Key: kkHome; Mods: kmAlt; Key2: Ord('`'); Mods2: kmCtrl; Words: 'user profile'),
    (Title: 'Choose place for left panel'; Bar: 'Left'; Key: kkF1; Mods: kmAlt; Key2: Ord('1'); Mods2: kmAlt; Words: 'drive disk volume bookmarks'),
    (Title: 'Choose place for right panel'; Bar: 'Right'; Key: kkF2; Mods: kmAlt; Key2: Ord('2'); Mods2: kmAlt; Words: 'drive disk volume bookmarks'),
    (Title: 'Type a path'; Bar: 'Go to'; Key: Ord('L'); Mods: kmCtrl; Key2: Ord('G'); Mods2: kmCtrl; Words: 'address location cd'),
    (Title: 'Connect to another computer'; Bar: 'Connect'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'sftp ssh server remote host network ftp scp'),
    (Title: 'Add or remove bookmark'; Bar: 'Bookmark'; Key: Ord('D'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'favourite pin'),
    (Title: 'Swap panels'; Bar: 'Swap'; Key: Ord('U'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'exchange'),
    (Title: 'Show this folder in other panel'; Bar: 'Mirror'; Key: Ord('M'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'same equal sync'),

    (Title: 'Search commands'; Bar: 'Commands'; Key: Ord('P'); Mods: kmCtrl; Key2: Ord('K'); Mods2: kmCtrl; Words: 'palette actions'),
    (Title: 'My commands'; Bar: 'Mine'; Key: kkF10; Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'script lua macro own user extend automate plugin program new'),
    (Title: 'Find files'; Bar: 'Find files'; Key: kkF7; Mods: kmAlt; Key2: Ord('F'); Mods2: kmCtrl; Words: 'search locate'),
    (Title: 'Search everything'; Bar: 'Search'; Key: kkF7; Mods: kmShift; Key2: Ord('F'); Mods2: kmCtrl + kmShift; Words: 'find words contents text full index documents pdf word excel mail notes everything'),
    (Title: 'Compare files'; Bar: 'Compare'; Key: kkF7; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'diff difference merge side by side text changes'),
    (Title: 'Git'; Bar: 'Git'; Key: kkF8; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'commit changes history branches repository version control push pull stage'),
    (Title: 'History of this file'; Bar: 'History'; Key: kkF8; Mods: kmCtrl + kmShift; Key2: 0; Mods2: 0; Words: 'git log blame versions who'),
    (Title: 'Copy a repository from a server'; Bar: 'Clone'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'git clone github gitlab download'),
    (Title: 'Find by tag'; Bar: 'By tag'; Key: kkF12; Mods: kmAlt; Key2: kkF6; Mods2: kmAlt; Words: 'tmsu search label query'),
    (Title: 'Edit tags'; Bar: 'Tags'; Key: kkF12; Mods: 0; Key2: kkF5; Mods2: kmAlt; Words: 'tmsu label add remove'),
    (Title: 'Show or change metadata'; Bar: 'Metadata'; Key: kkF12; Mods: kmShift; Key2: kkF3; Mods2: kmAlt; Words: 'exiftool exif iptc xmp info photo keywords author gps'),
    (Title: 'Open web page'; Bar: 'Web page'; Key: kkF12; Mods: kmCtrl; Key2: Ord('E'); Mods2: kmCtrl; Words: 'elinks browser internet html address url site www'),
    (Title: 'Read and write mail'; Bar: 'Mail'; Key: kkF11; Mods: 0; Key2: 0; Mods2: 0; Words: 'himalaya email e-mail imap inbox message letter post'),
    (Title: 'Send files by mail'; Bar: 'Send'; Key: 0; Mods: 0; Key2: 0; Mods2: 0; Words: 'himalaya email e-mail attach message'),
    (Title: 'Your day'; Bar: 'Day'; Key: kkF11; Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'calendar appointments agenda today tasks todo contacts people address book notes reminder birthday ics vcf'),
    (Title: 'Music'; Bar: 'Music'; Key: kkF11; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'player song audio sound play mp3 flac playlist album listen'),
    (Title: 'Play or pause music'; Bar: 'Play'; Key: kkF11; Mods: kmShift; Key2: 0; Mods2: 0; Words: 'song audio sound stop'),
    (Title: 'Next song'; Bar: 'Next song'; Key: kkF11; Mods: kmCtrl + kmShift; Key2: 0; Mods2: 0; Words: 'music audio skip'),
    (Title: 'Run a command here'; Bar: 'Run'; Key: Ord('T'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'shell terminal command line prompt'),
    (Title: 'Show last command output'; Bar: 'Output'; Key: Ord('O'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'shell terminal result'),
    (Title: 'Refresh'; Bar: 'Refresh'; Key: Ord('R'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'reload reread'),

    (Title: 'Switch between list and details'; Bar: 'List'; Key: Ord('B'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'brief columns full'),
    (Title: 'Show or hide hidden files'; Bar: 'Hidden'; Key: Ord('H'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'dotfiles system'),
    (Title: 'Show only matching files'; Bar: 'Filter'; Key: kkF8; Mods: kmAlt; Key2: Ord('J'); Mods2: kmCtrl; Words: 'mask wildcard'),
    (Title: 'Sort by name'; Bar: 'By name'; Key: kkF3; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'order'),
    (Title: 'Sort by type'; Bar: 'By type'; Key: kkF4; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'order extension'),
    (Title: 'Sort by size'; Bar: 'By size'; Key: kkF5; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'order largest'),
    (Title: 'Sort by date'; Bar: 'By date'; Key: kkF6; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'order modified time newest'),
    (Title: 'Next colour theme'; Bar: 'Theme'; Key: kkF9; Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'color dark light appearance contrast'),
    (Title: 'Larger text'; Bar: 'Larger'; Key: Ord('='); Mods: kmCtrl; Key2: kkPlus; Mods2: kmCtrl; Words: 'zoom in bigger scale'),
    (Title: 'Smaller text'; Bar: 'Smaller'; Key: Ord('-'); Mods: kmCtrl; Key2: kkMinus; Mods2: kmCtrl; Words: 'zoom out scale'),
    (Title: 'Normal text size'; Bar: 'Normal'; Key: Ord('0'); Mods: kmCtrl; Key2: 0; Mods2: 0; Words: 'zoom reset scale'),
    (Title: 'Show what is open'; Bar: 'Open now'; Key: Ord('0'); Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'windows pages tabs list switch workspace'),
    (Title: 'Next open page'; Bar: 'Next'; Key: kkTab; Mods: kmCtrl; Key2: kkPgDn; Mods2: kmCtrl; Words: 'window tab switch workspace'),
    (Title: 'Previous open page'; Bar: 'Previous'; Key: kkTab; Mods: kmCtrl + kmShift; Key2: kkPgUp; Mods2: kmCtrl; Words: 'window tab switch workspace'),
    (Title: 'Two pages side by side'; Bar: 'Beside'; Key: Ord('Z'); Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'split tile window beside zoom workspace'),
    (Title: 'Terminal'; Bar: 'Terminal'; Key: Ord('J'); Mods: kmAlt; Key2: 0; Mods2: 0; Words: 'shell console prompt command line bash powershell cmd ssh'),
    (Title: 'New terminal here'; Bar: 'New term.'; Key: Ord('J'); Mods: kmAlt + kmShift; Key2: 0; Mods2: 0; Words: 'shell console prompt command line bash powershell cmd ssh another')
  );

  Menus: array[0..4] of TMenu = (
    (Title: 'File'; Items: (cmOpen, cmView, cmEdit, cmNone, cmCopy, cmMove, cmRename, cmRenameAll, cmDuplicate, cmPack, cmPackLock, cmUnpack, cmTestArc, cmPdfJoin,
                            cmDelete, cmTrashNow, cmUndo, cmNone, cmMkDir, cmNewFile, cmQuit, cmNone); Count: 21),
    (Title: 'Mark'; Items: (cmMark, cmMarkAll, cmMarkNone, cmMarkInvert, cmNone, cmMarkMask, cmUnmarkMask,
                            cmCompare, cmNone, cmClipCopy, cmClipCut, cmClipPaste, cmCopyPath, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone); Count: 13),
    (Title: 'Go'; Items: (cmPlacesL, cmPlacesR, cmConnect, cmGoto, cmBookmark, cmNone, cmUp, cmBack, cmForward,
                          cmRoot, cmHome, cmNone, cmSwitch, cmSwap, cmMirror, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone, cmNone); Count: 15),
    (Title: 'View'; Items: (cmPreview, cmBrief, cmHidden, cmFilter, cmNone, cmSortName, cmSortExt, cmSortSize,
                            cmSortTime, cmNone, cmTheme, cmBigger, cmSmaller, cmNormalSize, cmNone, cmPages, cmBeside, cmNone, cmNone, cmNone, cmNone, cmNone); Count: 17),
    (Title: 'Tools'; Items: (cmPalette, cmSeek, cmFind, cmNone, cmMail, cmMailTo, cmDay, cmWeb, cmMusic, cmTags, cmByTag, cmMeta, cmNone, cmDiff, cmGit, cmTerm,
                             cmShell, cmOutput, cmOwn, cmDirSize, cmRefresh, cmHelp); Count: 22)
  );

function FindCmd(Key: Word; Mods: Byte): TCmd;
{ "Ctrl+Shift+N"; '' when the command has no key }
function KeyText(Key: Word; Mods: Byte): AnsiString;
function CmdKey(C: TCmd): AnsiString;
{ A key written as "Ctrl+L", the way this system calls it }
function KeyName(const S: AnsiString): AnsiString;
{ Parses "ctrl+f5" / "down" for scripts; 0 when unknown. }
function ParseKey(const S: AnsiString; out Mods: Byte): Word;
{ Subsequence match, higher is better, 0 = no match. }
function Fuzzy(const Needle, Hay: AnsiString): Integer;
{ Reports two commands sharing a key, or an untitled command. }
function CheckCmds: Integer;

implementation

uses SysUtils, dngfs;

const
{$IFDEF DARWIN}
  CtrlName = 'Cmd'; AltName = 'Opt';
{$ELSE}
  CtrlName = 'Ctrl'; AltName = 'Alt';
{$ENDIF}

function FindCmd(Key: Word; Mods: Byte): TCmd;
begin
  if Key <> 0 then
    for Result := Succ(cmNone) to High(TCmd) do
      if ((Cmds[Result].Key = Key) and (Cmds[Result].Mods = Mods)) or
         ((Cmds[Result].Key2 = Key) and (Cmds[Result].Mods2 = Mods)) then Exit;
  Result := cmNone;
end;

function KeyText(Key: Word; Mods: Byte): AnsiString;
begin
  Result := '';
  if Key = 0 then Exit;
  if Mods and kmCtrl <> 0 then Result := Result + CtrlName + '+';
  if Mods and kmAlt <> 0 then Result := Result + AltName + '+';
  if Mods and kmShift <> 0 then Result := Result + 'Shift+';
  case Key of
    kkF1..kkF12: Result := Result + 'F' + IntToStr(Key - kkF1 + 1);
    kkEnter: Result := Result + 'Enter';     kkTab: Result := Result + 'Tab';
    kkEsc: Result := Result + 'Esc';         kkBack: Result := Result + 'Backspace';
    kkSpace: Result := Result + 'Space';     kkIns: Result := Result + 'Insert';
    kkDel: Result := Result + 'Delete';      kkHome: Result := Result + 'Home';
    kkEnd: Result := Result + 'End';         kkPgUp: Result := Result + 'Page Up';
    kkPgDn: Result := Result + 'Page Down';  kkUp: Result := Result + 'Up';
    kkDown: Result := Result + 'Down';       kkLeft: Result := Result + 'Left';
    kkRight: Result := Result + 'Right';     kkPlus: Result := Result + 'Num +';
    kkMinus: Result := Result + 'Num -';     kkStar: Result := Result + 'Num *';
  else Result := Result + Chr(Key);
  end;
end;

function CmdKey(C: TCmd): AnsiString;
begin
  Result := KeyText(Cmds[C].Key, Cmds[C].Mods);
end;

function KeyName(const S: AnsiString): AnsiString;
begin
  Result := StringReplace(StringReplace(S, 'Ctrl+', CtrlName + '+', []), 'Alt+', AltName + '+', []);
end;

function ParseKey(const S: AnsiString; out Mods: Byte): Word;
var
  T, P: AnsiString;
  I, C: Integer;
begin
  Mods := 0; Result := 0;
  T := LowerCase(S);
  repeat
    I := Pos('+', T);
    if (I <= 1) or (I = Length(T)) then Break;
    P := Copy(T, 1, I - 1);
    if P = 'ctrl' then Mods := Mods or kmCtrl
    else if P = 'alt' then Mods := Mods or kmAlt
    else if P = 'shift' then Mods := Mods or kmShift
    else Exit(0);
    Delete(T, 1, I);
  until False;
  if (Length(T) >= 2) and (T[1] = 'f') then
  begin
    Val(Copy(T, 2, 2), I, C);
    if (C = 0) and (I in [1..12]) then Exit(kkF1 + I - 1);
  end;
  case T of
    'enter': Result := kkEnter;  'tab': Result := kkTab;    'esc': Result := kkEsc;
    'back': Result := kkBack;    'space': Result := kkSpace; 'ins': Result := kkIns;
    'del': Result := kkDel;      'home': Result := kkHome;  'end': Result := kkEnd;
    'pgup': Result := kkPgUp;    'pgdn': Result := kkPgDn;  'up': Result := kkUp;
    'down': Result := kkDown;    'left': Result := kkLeft;  'right': Result := kkRight;
    'num+': Result := kkPlus;    'num-': Result := kkMinus; 'num*': Result := kkStar;
  else if Length(T) = 1 then Result := Ord(UpCase(T[1]));
  end;
end;

function Fuzzy(const Needle, Hay: AnsiString): Integer;
var
  N, H: AnsiString;
  I, J, Run: Integer;
begin
  if Needle = '' then Exit(1);
  N := LowerU(Needle); H := LowerU(Hay);
  I := Pos(N, H);
  if I = 1 then Exit(1000 - Length(H));
  if (I > 1) and (H[I - 1] = ' ') then Exit(800 - Length(H));
  if I > 1 then Exit(600 - Length(H));
  Result := 100; J := 1; Run := 0;
  for I := 1 to Length(H) do
  begin
    if J > Length(N) then Break;
    if H[I] = N[J] then
    begin
      Inc(J); Inc(Run);
      Inc(Result, Run * 4);
      if (I = 1) or (H[I - 1] = ' ') then Inc(Result, 12);
    end
    else begin Run := 0; Dec(Result) end;
  end;
  if (J <= Length(N)) or (Result < 1) then Result := 0;
end;

function CheckCmds: Integer;
var
  A, B: TCmd;

  procedure Test(K: Word; M: Byte);
  begin
    if K = 0 then Exit;
    if ((Cmds[B].Key = K) and (Cmds[B].Mods = M)) or ((Cmds[B].Key2 = K) and (Cmds[B].Mods2 = M)) then
    begin
      Inc(Result);
      WriteLn('key clash ', KeyText(K, M), ': "', Cmds[A].Title, '" and "', Cmds[B].Title, '"');
    end;
  end;

begin
  Result := 0;
  for A := Succ(cmNone) to High(TCmd) do
  begin
    { few keys are free in both interfaces, so these are only in the menu and the palette }
    if (Cmds[A].Title = '') or (Cmds[A].Bar = '') or ((Cmds[A].Key = 0) and not (A in [cmMailTo, cmPdfJoin, cmPackLock, cmTestArc, cmConnect, cmClone])) then
    begin Inc(Result); WriteLn('incomplete command #', Ord(A)) end;
    if A < High(TCmd) then
      for B := Succ(A) to High(TCmd) do
      begin Test(Cmds[A].Key, Cmds[A].Mods); Test(Cmds[A].Key2, Cmds[A].Mods2) end;
  end;
end;

end.
