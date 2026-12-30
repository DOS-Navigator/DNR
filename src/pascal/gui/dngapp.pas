{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: the application
//
//  Drawn from scratch every frame from plain state; the only thing a frame
//  leaves behind is the list of clickable areas. Anything the mouse can do
//  goes through the same command or key handler the keyboard uses.
//
//  dngapp.pas    state, panels, commands, main loop
//  dngover.inc   menu, command search, dialogs, progress, help
//  dngview.inc   viewer, editor, command output, preview
//  dngmeta.inc   tags and metadata
//  dngweb.inc    web pages
//  dngpages.inc  PDF documents, and Word and PowerPoint files
//  dngsheets.inc Excel workbooks
//  dngpics.inc   pictures
//  dngmusic.inc  the music player
//  dngcodes.inc  program text: its colours, definitions, pieces, comments
//  dngmbox.inc   mail
//  dngdays.inc   appointments, tasks, contacts and notes
//  dngseeks.inc  one box that finds everything
//  dngdiffs.inc  two texts side by side
//  dnggits.inc   git
//  dnglsps.inc   language servers in the editor
//  dngowns.inc   the user's own commands
//  dngshell.inc  terminals
//  dngwork.inc   several of them open at the same time
//
/////////////////////////////////////////////////////////////////////////}
unit dngapp;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngfs;

const
  GuiVersion = '1.0';

{ What is wrong with the arguments for the GUI; '' when nothing is. Asked before
  the program leaves the console, where the message can still be read. }
function GuiArgsError(const A: TStrings_): AnsiString;

{ A holds the arguments for the GUI. Returns the process exit code. }
function RunGui(const A: TStrings_): Integer;

implementation

uses Math, SysUtils, dnglay, dngdiff, dnggit, dnglsp, dngown, dngfont, dngdraw, dngwin, dngtheme, dngcmd, dngtext, dngjob, dngspot, dngundo, dngnames, dngtool, dngpdf, dngsheet, dngpic, dngmus, dngmail, dngcode, dngterm, dngline, dngsafe, dngday, dngseek;

type
  TSort = (soName, soExt, soSize, soTime);

  TPanel = class
    Path, Quick, Filter: AnsiString;
    E: TEntries;                       { everything in the folder }
    V: array of Integer;               { visible entries, in display order }
    Cur, Top, Rows, Cols: Integer;     { Rows/Cols: set by the last frame }
    NameLen: Integer;                  { nine of ten names are not longer }
    Sort: TSort;
    Desc, Brief: Boolean;
    Avail, Total, MaxSize: Int64;
    Hist: TStrings_;
    HistAt: Integer;
    function  At(I: Integer): PEntry;  { nil when out of range }
    function  Now_: PEntry;
    function  Marked: Integer;
    function  MarkedSize: Int64;
    function  Selection: TStrings_;    { marked entries, else the current one }
    procedure Focus(const Name: AnsiString);
  end;

  TScreen = (scPanels, scView, scEdit, scOutput, scWeb, scMail, scWrite, scPdf, scSheet, scPics, scMusic, scTerm, scDay, scSeek, scDiff, scGit);
  TOverlay = (ovNone, ovMenu, ovPalette, ovPrompt, ovConfirm, ovPlaces, ovHelp, ovJob, ovAsk,
              ovFind, ovErrors, ovTags, ovByTag, ovMeta, ovBoxes, ovAccount, ovHeads, ovPages, ovNaming, ovDay, ovGitMenu, ovCommit, ovLsp, ovLspWords, ovOwn, ovOwnRun);

  TPrompt = (prCopy, prMove, prDuplicate, prRename, prMkDir, prNewFile, prGoto, prMark, prUnmark,
             prFilter, prFindText, prShell, prMeta, prWeb, prWebFind, prMailFind, prMailText,
             prMailPw, prAttach,
             prPdfPw, prPdfGo, prPdfFind, prPdfAdd, prPdfAddPw, prPdfOut, prPdfSave, prPdfMove, prPdfMark, prPdfUnmark,
             prPicSize, prPicSave, prLine, prSpot, prUnpack, prPack, prPackPw, prPackPw2, prConnect, prDayNew, prDayFind, prSeekDir,
             prGitAsk, prGitBranch, prGitTag, prGitRename, prGitFind, prGitStash, prGitRemote, prGitWho, prGitWhoMail, prGitClone,
             prLspRename, prLspFind, prOwnLine, prOwnNew);
  TConfirm = (cfTrash, cfDelete, cfUndo, cfCloseEdit, cfQuitJob, cfOverwrite, cfTagDb, cfStrip,
              cfMailErase, cfMailOff, cfDraft, cfQuitMail, cfPdfClose, cfPdfSigned, cfPdfStale, cfPdfOver,
              cfPicLeave, cfPicOver, cfPicThere, cfTermEnd, cfLost, cfSpot, cfPack, cfDayEdit, cfDayGone, cfDayAdd, cfDayOff,
              cfDiffSave, cfGitAsk, cfGitDiscard, cfGitDrop, cfGitAnyway, cfGitAbort, cfGitSolved, cfGitInit,
              cfLspStart, cfLspPlan, cfOwnAsk, cfOwnBad, cfOwnDrop);

  THitKind = (hkCmd, hkKey, hkRow, hkPanel, hkCrumb, hkSort, hkMenu, hkItem, hkList, hkButton,
              hkPlace, hkOutside, hkText, hkLink, hkSide, hkMail, hkFile, hkField);
  THit = record R: TRect; Kind: THitKind; A, B: Integer end;

  TLspRow = record Title, Note: AnsiString; What, Grade: Integer end;

  TPalItem = record Cmd: TCmd; Path: AnsiString; Score, Own: Integer end;    { Own: from 1, one of PalOwn }

  TTaskKind = (tkPanel, tkInit, tkHave, tkAll, tkChange, tkQuery, tkKeep, tkMeta, tkPeek, tkWrite);
  TTask = record Kind: TTaskKind; Args, Files: TStrings_; Dir: AnsiString end;
  TLane = record Q: array of TTask; Pr: TProc end;
  TBoxLine = (blBox, blAccount, blEdit, blNew);
  TTagRow = record Tag_: AnsiString; N: Integer; New: Boolean end;

  { A page, or the part of it at X, Y, drawn by the engine. Z: pixels per 1000 points }
  TPdfPic = record
    Page, Z, X, Y, W, H, Rev: Integer;
    Dark, All: Boolean;
    Used: LongWord;
    Pix: array of LongWord;
  end;

  { A folder that is on its way to a panel }
  TShow = record
    Side, Step: Integer;               { Step: along its history }
    Path, Focus: AnsiString;
    Record_, Entered: Boolean;         { Entered: with Enter, so it may be a file for another program }
  end;

  TScreens = set of TScreen;

  { One thing that is open, with all that its screen has to remember }
  TPage = class
    PgTop: PtrInt;                     { everything between this and PgEnd changes places, see SwapWith }
    Screen: TScreen;
    Hits: array of THit;
    NHits: Integer;
    PaneR: TRect;                      { its part of the window }
    LastUse: QWord;

    { a text }
    Doc: TDoc;
    Hex, Wrap: Boolean;
    VTop, VSub, VLeft, VRows, VCols: Integer;
    FindStr: AnsiString;
    TxArea: TRect;                     { where document text was last drawn }
    TxLeft, TxPer, TxCW, HexPer, LCX, LCY, LCSize: Integer;

    { web pages }
    Wb: TWebPage;                      { what is on screen }
    WbProc: TProc;                     { what is loading: WbUrl, for place WbNext of the history }
    WbHist: array of record Url: AnsiString; Top, Sel: Integer end;
    WbAt, WbNext, WbTop, WbSel, WbCols, WbMatch: Integer;
    WbNew: Boolean;
    WbUrl, WbErr, WbFind: AnsiString;
    WbBack: TScreen;                   { where Esc leads }

    MlBack: TScreen;
    DrBusy, DrTouched: Boolean;        { a letter is on its way; it was changed }

    { PDF documents }
    Pd: TPdfDoc;                       { nil when none is open }
    PdReady, PdOver, PdLeave: Boolean; { it can be shown; the overview is on; to be closed when it is saved }
    PdView: TRect;                     { where the pages are seen }
    PdFit: Integer;                    { 0 PdZoom, 1 the width, 2 the whole page }
    PdZoom: Double;                    { 1 = life-size }
    PdZ, PdRevAt, PdWide: Integer;     { pixels per 1000 points; for which Rev; the widest page }
    PdPos: array of Int64;             { where each page begins }
    PdTop, PdLeft: Int64;
    PdPics: array of TPdfPic;
    PdSmall: array of TPdfPic;         { for the overview, one for each page }
    PdClock: LongWord;
    PdMiss: TPdfWhat;                  { what was missing when the screen was drawn ... }
    PdWant, PdAsked: TPdfPic;          { ... of which page, and what the engine is working on }
    PdLinks: array of record Page: Integer; L: TPdfLinks end;
    PdLkPage, PdLkAt: Integer;         { the chosen link }
    PdHist: array of Double;           { places, for the way back }
    PdHistAt: Integer;
    PdHeads: TPdfHeads;
    PdFind: AnsiString;
    PdHits: TPdfBoxes;                 { found on page PdHitPage }
    PdHitPage, PdHitAt, PdFindAt, PdFindWay, PdLeftOver: Integer;     { PdLeftOver: pages still to look at }
    PdPick, PdDrag, PdSelAsk: Boolean; { text is chosen; the button is down; ask for it }
    PdSelPage, PdSelPage0, PdSelMode: Integer;
    PdSelX0, PdSelY0, PdSelX1, PdSelY1: Single;
    PdSel: TPdfBoxes;
    PdSelText, PdSaveTo, PdFile: AnsiString;
    PdFileOut, PdAll: Boolean;
    PdMark: array of Boolean;
    PdCur, PdGTop, PdCols, PdRows: Integer;
    PdAdd: TStrings_;                  { files that wait for a password }

    { a workbook, which Pd has opened }
    Bk: TBook;
    GdMoved, GdDrag: Boolean; { the cursor must be seen again; choosing with the mouse }
    GdRows, GdTab: Integer;            { rows on the screen; the first name of a sheet that is shown }
    GdArea, GdCur: TRect;              { the cells; the one under the cursor }
    GdHead: array of TGridCell;        { the heading row ... }
    GdHeadOf, GdHeadTo: Integer;       { ... of this sheet, up to this column, of this book }
    GdHeadBook: TBook;

    Pict: TPicture;                      { the picture on the screen }
    PxFolder, PxTo: AnsiString;        { where the pictures are; the file that would be replaced }
    PxChange, PxBroken, PxQuit: Boolean; { open the list of changes at once; it cannot be read; go on after saving }
    PxThen: Integer;                   { where to go then, see PxLeave }
    PxDragX, PxDragY: Integer;
    PxArea: TRect;
    PxBars: array[0..2] of TRect;

    CdDoc: TCode;                      { what is known of the text of Doc }
    CdAsked, CdPicking: Boolean;       { the list opens, a larger piece is chosen when it is known }
    CdPicks: array of record AX, AY, CX, CY: Integer end;   { the smaller ones }
    CdPickRev: Integer;
    CdRev, CdAX, CdAY, CdCX, CdCY: Integer;    { the text and the choice when it was asked for }
    HdAll: TPdfHeads;                  { PdHeads has those of them that fit what was typed }

    { a terminal }
    Tm: TTerm;
    Pt: TPty;
    TmArgs: TStrings_;                 { what runs in it, and where it began }
    TmDir: AnsiString;
    TmBorn: QWord;
    TmOver: Boolean;                   { the program has ended }
    TmTop: Integer;                    { so many lines above the end are looked at }
    TmArea: TRect;
    TmPick, TmDrag: Boolean;           { text is chosen; the mouse is choosing it }
    TmX0, TmX1, TmMX, TmMY, TmButton: Integer;
    TmY0, TmY1: Int64;

    Cmr: TCompare;                      { two texts side by side }
    CpRows: Integer;
    CpLeave: Boolean;                  { saving over what another program has written was asked for once }
    CpBar: TRect;
    Gt: TGit;
    GtRows, GtPRows, GtAsk: Integer;   { GtAsk: how the answer to its question is typed }
    PgEnd: PtrInt;
    constructor Create;
    procedure TermEnd;
    destructor Destroy; override;
    function  Name_: AnsiString;
    function  StillRuns: AnsiString;
    function  Where_: AnsiString;
    function  Icon_: TIcon;
    function  Unsaved: Boolean;
    function  Loading: Boolean;
    function  CodeWaits: Boolean;
  end;

  TApp = class(TPage)
  private
    Win: TWindow;
    C: TCanvas;
    T: TTheme;
    ThemeNo: Integer;
    S, Zoom: Single;
    Pages: array of TPage;             { all that is open, see dngwork.inc }
    PgNow: Integer;                    { the one with the keyboard }
    Beside, InFront: Boolean;          { two are shown; the one that is drawn has the keyboard }
    Panes: array[0..1] of TPage;       { those two }
    PairAuto, NoPair: Boolean;         { dn put them beside each other, as the window is wide; the user does not want that }
    Third, NoThird, RoomThird: Boolean;{ the chosen file is shown at the right of both panels; it is not wanted; there is room for it }
    Laid: TArrange;                    { how the panels stand }
    PanR: array[0..1] of TRect;        { and where; W = 0: not shown }
    BarL: Integer;                     { the bar begins here, 0: it has the whole width }
    WrapSay: Integer;                  { long lines: 0 as it suits the text, 1 folded, 2 not }
    PaneNow: Integer;
    UseClock: QWord;
    Tabs: array of record R: TRect; Page: Integer end;
    AbsX, AbsY: Integer;               { the mouse in the window; MX and MY are in the page }
    QuitSoon: Boolean;                 { once everything is saved or given up }
    CfgWant, ShellWant: AnsiString;    { another file for the settings; the shell for a terminal }
    Later: TStrings_;                  { what was open the last time }
    LaterFront: Integer;
    PdDark, GdPaper: Boolean;          { light text on dark paper; a sheet with the colours of paper }
    PxGround, ShCode: Integer;         { what is behind a picture: the theme, white, black; how the command ended }
    PvCd: TCode;                       { what is known of the text in the preview }
    P: array[0..1] of TPanel;
    Act: Integer;
    Hidden, Preview, Dirty, Quit, Headless, AltTap, Persist: Boolean;
    Ov: TOverlay;
    MX, MY: Integer;
    Mods: Byte;
    MouseUsed: Boolean;                { hover highlights only while the mouse is in use }
    Msg: AnsiString;                   { status line message }
    MsgBad: Boolean;
    MsgAt: QWord;
    Marks: TStrings_;                  { bookmarks }
    ClipFiles: TStrings_;
    ClipCut: Boolean;
    CfgFile: AnsiString;

    { overlays }
    MenuNo, ItemNo, MenuX, MenuY: Integer;
    Inp: TInput;
    List, ListTop, ListRows: Integer;
    Pal: array of TPalItem;
    PalOwn: TOwnCmds;
    PrTitle, PrHint, PrOk: AnsiString;
    PrKind: TPrompt;
    PrErr: AnsiString;
    CfKind: TConfirm;
    CfTitle: AnsiString;
    CfLines, CfButtons: TStrings_;
    CfDanger: Boolean;
    Btn: Integer;
    Plc: TPlaces;
    PlcSide, HelpTop: Integer;
    Job: TJob;
    JobSay: AnsiString;                { what to say when it is done; '' for the usual }
    JobSrcs: TStrings_;
    Shows: array of TShow;             { the first one is what Job works on, when it is for a panel }
    HistStep: Integer;
    Entering: Boolean;
    FetchFor: TCmd;                    { what to do with the copy when it is there }
    PackTo, PackPw: AnsiString;
    PackLock: Boolean;
    Errs: TStrings_;
    ErrTitle: AnsiString;
    FindStack: TStrings_;                { folders still to read, when there is no fd }
    FindProc: TProc;
    FindWhy: AnsiString;
    Found: TStrings_;
    FindMask, FindRoot, FindNow: AnsiString;
    FindOn: Boolean;

    { viewer, editor, output }
    Sh: TShellRun;
    ShCmd, ShTail: AnsiString;
    ShLines, ShHist: TStrings_;
    ShCount, ShTop, ShHistAt: Integer;
    ShFollow: Boolean;
    PvPath: AnsiString;                { what the preview cache holds }
    PvTime: TDateTime;
    PvDoc: TDoc;
    PvList: TEntries;
    JobShown: QWord;
    JobFocus: AnsiString;
    AskAll: Boolean;

    { tags and metadata }
    Lanes: array[TTool] of TLane;
    TgFiles, TgAll, TgSug: TStrings_;
    TgPer: TTaggedList;                { the tags of each file being edited }
    TgRows: array of TTagRow;
    TgShow: Boolean;                   { results rather than suggestions }
    MtFiles: TStrings_;
    MtRows, PvMeta: TMetaRows;
    MtView: array of Integer;
    MtBusy: Boolean;
    MtErr, MtNote, MtFilter, PvMetaOf: AnsiString;
    MtAt: Integer;
    PvMetaTime: TDateTime;
    PvAsk: QWord;                      { when the preview asked for metadata }

    { mail }
    Ml: TMail;                         { nil until it is opened for the first time }
    MlSide, MlCur, MlTop, MlRows: Integer;           { side 0 = the list, 1 = the message }
    MlPTop, MlPage, MlSel, MlMatch: Integer;         { in the message }
    MlId, MlFind, MlErr, MlWant: AnsiString;         { MlWant: the account that was open last }
    MlStart: Boolean;                  { an account is to be opened once they are known }
    MlAuto: QWord;
    MlSend: TStrings_;                 { files for a new message }
    DrLost: TLost;                     { a letter that was found again, see AskLost }
    Bx: array of record Kind: TBoxLine; N: Integer end;
    BxMove: Boolean;
    NmFiles, NmNew, NmWrong: TStrings_;       { renaming many: the files, their new names, what is wrong with them }
    NmRule: TNaming;
    NmIn: array[0..3] of TInput;
    NmAt, NmBad, NmDiffer: Integer;
    AfIn: array[0..5] of TInput;
    AfAt, AfOf: Integer;
    AfErr, AfHint: AnsiString;
    AfGuess: array[0..1] of AnsiString;
    Dr: TDraft;                        { what is being written; its text is in Doc }
    DrIn: array[0..3] of TInput;
    DrAt, DrFile: Integer;
    DrErr, DrErr2, DrSoon: AnsiString; { DrSoon: the message to answer as soon as it is there }
    DrWant: TDraftKind;

    PvPdf: TPdfDoc;                    { the first page for the preview }
    PvPic: TPdfPic;
    PvPages: Integer;
    PvPdfAt: QWord;

    PvBook: TBook;

    Mu: TMusic;                          { what is played, also when its screen is closed }
    MsCover, MsNew: TPicture;            { the picture of the song, and the one that is being read }
    MsCoverOf, MsSeen, MsTold: AnsiString; { the song it is of; what the small player shows; the problem that was said }
    MsCur, MsTop, MsRows, MsAt, MsDrag, MsLoud: Integer;
    MsOrder: TMusOrder;
    MsBar, MsVol: TRect;
    MsFall: array[0..MusBands - 1] of Integer; { the bars, which fall slowly }
    PvSay: AnsiString;                 { about the picture in the preview }

    PvCdAt: QWord;

    Agd: TDay;                          { appointments and the rest; nil until it is needed }
    DySide, DyRows, DyAt, DyFTop: Integer;   { side 0: the month, 1: its day. DyAt: in the form }
    DyIn: array of TInput;
    DyRing: TRect;                     { the reminder }
    DyFile: AnsiString;                { to be added to the calendar }
    DyLook: QWord;                     { when to look for reminders the first time }
    Sk: TSeek;                         { finds everything; nil until it is needed }
    SkIn: TInput;
    SkRows: Integer;
    AwayTick: Boolean;                 { the page that gets its time now is not in front }
    GtMenu: array of TGitAct;
    GtName: AnsiString;
    CmIn: TInput;                      { the words for a commit }
    CmDoc: TDoc;
    CmAt, CmTop, CmRows: Integer;
    CmAmend: Boolean;
    CmErr: AnsiString;
    { the user's own commands }
    Own: TOwn;                         { the one at work }
    OwRows: TOwnCmds;                  { those in the list }
    OwAsked: Boolean;                  { its question is on the screen }
    OwnAt: TDoc;                       { the text it was started for }
    OwFile: AnsiString;                { where it went wrong }
    OwLine: Integer;
    LsTitle: AnsiString;               { above a list it lets choose from }
    { language servers }
    LsAt, LsSoon: QWord;               { since when nothing is edited; when to complete the word }
    LsPop, LsHard: Boolean;            { the words that fit are shown; the user has asked for them, or moved in them }
    LsDoc: TDoc;                       { ... for this text, at this line, from this letter on }
    LsX, LsY, LsSel, LsTop: Integer;
    LsWords: TStrings_;                { what a name is }
    LsMode, LsAfter: TLspAct;          { what the list shows; what to do when the server may be started }
    LsAll, LsRows: array of TLspRow;
    LsSpots, LsBack: TLspSpots;        { where they lead; where the user came from }
    MlSendTo: AnsiString;              { whom a letter is for }

    { geometry helpers }
    function  D(V: Single): Integer;
    function  R_(V: Single): Single;
    procedure Hit(const R: TRect; K: THitKind; A, B: Integer);
    function  Hot(const R: TRect): Boolean;
    function  Txt(Face: TFace; Size, X, Y: Single; const Str: AnsiString; Col: TColor; Tab: Boolean = False): Single;
    function  TxtR(Face: TFace; Size, X, Y: Single; const Str: AnsiString; Col: TColor; Tab: Boolean = False): Single;
    function  TW(Face: TFace; Size: Single; const Str: AnsiString): Single;
    function  Cap(X, Y: Integer; const Str: AnsiString; Fg: TColor; Right: Boolean): Integer;
    procedure ScaleBar(X, Y, W_, H_: Integer; Used: Double; Col: TColor);
    procedure Say(const M: AnsiString; Bad: Boolean = False);

    { panels }
    function  Load(I: Integer; const Path, Focus: AnsiString; Record_: Boolean = True): Boolean;
    procedure Rebuild(I: Integer; const Want: AnsiString);
    procedure Refresh;
    procedure Reveal(I: Integer);
    procedure GoUp;
    procedure OpenCur;
    procedure QuickTo(Dir: Integer; FromHere: Boolean);
    procedure MarkWhere(const Mask: AnsiString; Set_: Boolean);
    procedure Compare;
    procedure Measure;
    procedure HistGo(Dir: Integer);
    procedure ShowSoon(I: Integer; const Path, Focus: AnsiString; Record_, Entered: Boolean);
    procedure ShowNext;
    procedure ShowDone(J: TSpotJob);
    procedure OpenAway(const F: AnsiString; Cm: TCmd);
    procedure OpenFile(const F: AnsiString; Cm: TCmd);
    procedure SavedTo(const F: AnsiString);
    procedure AskSpot;
    procedure AnswerSpot(B: Integer; const X: AnsiString);
    procedure AskPack(Lock: Boolean);
    procedure AskUnpack(const F: AnsiString);
    procedure PackStep(const X: AnsiString; var Why: AnsiString);
    procedure StartPack;
    function  NotAway(Cm: TCmd): Boolean;
    function  HiddenIn(K: TPrompt): Boolean;

    { drawing }
    procedure Draw;
    procedure DrawTop;
    procedure DrawPanel(I: Integer; const R: TRect);
    procedure DrawRow(I, Idx: Integer; const R: TRect; ShowBar: Boolean; WSize, WTime, WBar: Integer);
    procedure DrawPreview(const R: TRect);
    procedure DrawShell(Y: Integer; Upto: Integer = 0);
    function  PvOn: Boolean;
    function  Wide_: Boolean;
    procedure Pairing;
    function  Share(const R: TRect; MinA, MinB, HighA, HighB, MostA: Integer; Part: Double; out A, B: TRect): TArrange;
    procedure DrawBar;
    procedure BarCells(const Keys, Labels: array of AnsiString);
    procedure DrawPanels;
    procedure DrawDocHead(Ic: TIcon; const Name, Info: AnsiString; Col: TColor);
    procedure DrawCode(X, Y, FirstCol, NCols: Integer; const Line: AnsiString; const Sp: TSpans; Base: TColor);
    function  LineX(const Line: AnsiString; Upto: Integer): Integer;
    function  LineP(const Line: AnsiString; X: Integer): Integer;
    function  Covers(Face: TFace; Size: Single; const Str: AnsiString; A, B: Integer): TParts;
    procedure DrawView;
    procedure DrawEdit;
    procedure DrawOutput;
    procedure DrawTextArea(const R: TRect; DC: TDoc; TopLine, LeftCol: Integer; Nums, Caret: Boolean);
    procedure DrawHex(const R: TRect; const Raw: RawByteString; TopRow: Integer);
    procedure DrawTrack(X, Y, H_: Integer; Pos0, Page, Total_: Int64; Active: Boolean);

    procedure DrawOverlay;
    procedure DrawMenu;
    procedure DrawPalette;
    procedure DrawPrompt;
    procedure DrawConfirm;
    procedure DrawPlaces;
    procedure DrawHelp;
    procedure DrawJob;
    procedure DrawAsk;
    procedure DrawFind;
    procedure DrawErrors;
    function  Sheet(W_, H_: Integer; TopFrac: Single): TRect;
    procedure Field(const R: TRect; const I: TInput; const Ghost: AnsiString; Face: TFace);
    procedure FieldIn(const R: TRect; const I: TInput; const Ghost: AnsiString; Face: TFace; Active, Mask: Boolean);
    procedure Buttons(const R: TRect; const L: TStrings_; Sel: Integer; Danger: Boolean);

    { actions }
    procedure Exec(Cm: TCmd);
    function  Enabled(Cm: TCmd): Boolean;
    function  Checked(Cm: TCmd): Boolean;
    procedure SetTheme(N: Integer);
    procedure Ask(K: TPrompt; const Title, Hint, Ok, Text: AnsiString; SelName: Boolean = False);
    procedure AcceptPrompt;
    procedure Confirm(K: TConfirm; const Title: AnsiString; const Lines, Btns: array of AnsiString; Danger: Boolean);
    procedure AcceptConfirm(B: Integer);
    procedure FillPalette;
    procedure RunPalette;
    procedure OpenPlaces(Side: Integer);
    procedure StartJob(K: TJobKind; const Src: TStrings_; const Dir, NewName: AnsiString);
    procedure StartPairs(K: TJobKind; const Src, Dst: TStrings_; const Focus_, Words: AnsiString);
    procedure RunJob(J: TJob; const Focus_, Words: AnsiString);
    procedure OpenNaming(const Sel: TStrings_);
    procedure FillNaming;
    procedure DrawNaming;
    procedure AcceptNaming;
    function  NamingKey(K: Word; M: Byte): Boolean;
    procedure AskUndo;
    procedure DoUndo;
    procedure JobTick;
    procedure JobDone;
    procedure StartFind;
    procedure FindTick;
    procedure FindStop;
    procedure Shell(const Cmd: AnsiString);
    procedure ShellTick;
    procedure ShowDoc(const Path: AnsiString; Edit: Boolean);
    procedure CloseDoc;
    procedure SaveDoc(Force: Boolean = False);
    procedure FindInDoc(Next_: Boolean);
    procedure ScrollText(N: Integer);
    procedure ClickText(X, Y: Integer; Extend: Boolean);
    { are the long lines of this text folded? }
    function  Folded: Boolean;
    { which row of a folded line byte By_ is in; Fl are the columns where they begin }
    function  FoldRow(L, By_: Integer; out Fl: TFolds): Integer;
    { the first and the last byte of a row of a folded line }
    function  RowFrom(L, Row: Integer; const Fl: TFolds): Integer;
    function  RowTo(L, Row: Integer; const Fl: TFolds): Integer;
    { where byte By_ of the line of the caret is on the screen }
    procedure CaretSpot(By_: Integer; out X, Y: Integer);
    procedure TextCols(const R: TRect; DC: TDoc; Nums, Wr: Boolean; out Gut, NCol, Per, CW: Integer);
    function  FoldKey(K: Word; M: Byte): Boolean;

    procedure Queue(Tl: TTool; K: TTaskKind; const Args, Files: TStrings_; const Dir: AnsiString);
    procedure QueueTags(K: TTaskKind; Mode: Integer; const Tags, Files: TStrings_; const Dir: AnsiString);
    function  Waiting(Tl: TTool; K: TTaskKind): Boolean;
    procedure LaneTick;
    procedure TaskDone(const Tk: TTask; Pr: TProc);
    procedure LoadTags(I: Integer);
    procedure TagsFollow(const Moved: TStrings_);
    procedure Visit(const Path: AnsiString);
    procedure OpenTags(const Sel: TStrings_);
    procedure ReadTags;
    procedure FillTags(const Keep: AnsiString);
    procedure ToggleTag;
    procedure OpenByTag;
    procedure FillSug;
    procedure TakeSug;
    procedure RunQuery;
    procedure OpenMeta(const Sel: TStrings_);
    procedure ReadMeta;
    procedure FillMeta;
    procedure EditMeta;
    procedure BackToMeta;
    procedure WriteMeta(const Args: TStrings_);
    procedure DrawTags(X, Y, W_: Integer; const Tags: AnsiString; Fg: TColor);
    procedure DrawTagEdit;
    procedure DrawByTag;
    procedure DrawMeta;
    procedure DrawPeek(const R: TRect);
    procedure MetaLine(const R: TRect; const Row: TMetaRow; First: Boolean; Fg, Sub: TColor);
    function  TagKey(K: Word; M: Byte): Boolean;
    function  ByTagKey(K: Word; M: Byte): Boolean;
    function  MetaKey(K: Word; M: Byte): Boolean;

    procedure OpenWeb(const F: AnsiString);
    procedure AskAddress(const Text: AnsiString);
    procedure WebGo(const Url: AnsiString; At: Integer);
    procedure WebStop;
    procedure WebTick;
    procedure WebScroll(N: Integer);
    procedure WebBack(Dir: Integer);
    procedure WebLink(Dir: Integer);
    procedure WebFollow;
    procedure WebSearch;
    procedure DrawWeb;
    procedure PageText(const R: TRect; const Pg: TWebPage; Top, Rows_, X0, Sel, Match: Integer; Quotes: Boolean);
    procedure CloseWeb;
    function  WebKey(K: Word; M: Byte): Boolean;

    procedure OpenDay;
    procedure CloseDay;
    procedure OpenSeek;
    procedure CloseSeek;
    procedure SeekTick;
    function  SeekIcon(const R: TSeekRow; out Col: TColor): TIcon;
    procedure DrawSeekTabs(const R: TRect);
    procedure DrawSeekList(const R: TRect);
    function  SeekWords(X, Y, W_: Integer; const Str: AnsiString): Integer;
    procedure DrawSeekCard(const R: TRect);
    procedure DrawSeek;
    procedure SeekOpen(Cm: TCmd);
    function  SeekKey(K: Word; M: Byte): Boolean;
    procedure SeekTyped(const Str: AnsiString);
    procedure SeekPress(const H: THit; const E: TEvent);
    procedure CompareFiles;
    procedure ShowCompare(X: TCompare);
    procedure CloseCompare;
    procedure SaveCompare;
    function  LineSpans(DC: TDoc; L: Integer; var Blk: Boolean; var At_: Integer): TSpans;
    procedure DiffLine(X, Y, LeftCol, NCols: Integer; const Line: AnsiString; const Sp: TSpans; const Pt_: dngdiff.TParts; Tint: TColor);
    procedure DrawCompare;
    function  OnlyWord(On_: Boolean): AnsiString;
    function  CompareKey(K: Word; M: Byte): Boolean;
    procedure ComparePress(const H: THit; const E: TEvent);
    procedure OpenGit(const Folder: AnsiString; What: Integer; const F: AnsiString);
    procedure CloseGit;
    procedure GitTick;
    function  GitLane(N: Integer): TColor;
    function  GitInk(L: Char): TColor;
    procedure GitWay(X0, Y0, X1, Y1: Integer; Col: TColor);
    procedure DrawGitTabs(const R: TRect);
    function  GitRowH(I: Integer): Integer;
    procedure DrawGitList(const R: TRect; Active: Boolean);
    procedure DrawGitPane(const Z: TRect; Active: Boolean);
    function  PaneX(const Q: TRect): Integer;
    procedure DrawGit;
    procedure OpenGitMenu;
    procedure DrawGitMenu;
    function  GitMenuKey(K: Word; M: Byte): Boolean;
    procedure GitDo(A: TGitAct);
    function  GitKey(K: Word; M: Byte): Boolean;
    procedure GitTyped(const Str: AnsiString);
    procedure GitPress(const H: THit; const E: TEvent);
    procedure GitWheel(N: Integer);
    procedure GitPrompt(const X: AnsiString; out Why: AnsiString);
    procedure CloneTo(const Url: AnsiString);
    procedure GitConfirm(K: TConfirm; B: Integer);
    procedure OpenCommit;
    procedure CommitText(const Text: AnsiString);
    procedure DrawCommit;
    procedure CommitAmend;
    function  CommitKey(K: Word; M: Byte): Boolean;
    function  LspText_: TLspText;
    procedure LspTick;
    function  Joined(DC: TDoc): AnsiString;
    function  LspWaits: Boolean;
    procedure LspSync;
    procedure LspComplete(Hard: Boolean);
    procedure LspNone;
    procedure LspDo(A: TLspAct);
    function  LspWord(out A, B: Integer): AnsiString;
    function  UsesTabs: Boolean;
    function  OneIndent: Integer;
    procedure LspCame;
    function  WrapWords(const Text: AnsiString; W: Integer): TStrings_;
    procedure LspEdit_(A: TLspAct);
    procedure LspPlan;
    procedure LspGo(const X: TLspSpot);
    procedure LspTo(const X: TLspSpot);
    procedure LspBack;
    procedure LspList(A: TLspAct);
    procedure LspFill;
    function  LspListTitle: AnsiString;
    function  GradeInk(G: Integer): TColor;
    procedure DrawLspList;
    function  LspListKey(K: Word; M: Byte): Boolean;
    procedure LspLine(X, Y, L, LeftCol, Cell, LH: Integer; const W: TLspWrongs);
    function  LspInfo: AnsiString;
    procedure DrawLspPop;
    procedure DrawLspWords;
    procedure LspPick;
    function  LspKey(K: Word; M: Byte): Boolean;
    procedure LspAfter(const Str: AnsiString);
    procedure LspPrompt(const X: AnsiString; out Why: AnsiString);
    procedure LspConfirm(K: TConfirm; B: Integer);
    function  OwnScene: TOwnHere;
    procedure OpenOwn;
    procedure OwnFill;
    procedure DrawOwn;
    function  OwnListKey(K: Word; M: Byte): Boolean;
    procedure OwnEdit(const F: AnsiString; Line: Integer);
    function  OwnByKey(K: Word; M: Byte): Boolean;
    procedure OwnStart(const X: TOwnCmd);
    procedure OwnTick;
    procedure OwnReply(Yes: Boolean; const X: AnsiString);
    procedure DrawOwnRun;
    procedure OwnDone;
    procedure OwnShow(const Title, Text: AnsiString);
    procedure OwnPrompt(const X: AnsiString; out Why: AnsiString);
    procedure OwnConfirm(K: TConfirm; B: Integer);
    procedure OwnHelp;
    procedure DayTick;
    procedure AskNewDay(const Text: AnsiString);
    function  DayColour(const List_: AnsiString): TColor;
    procedure DayPanel(const R: TRect; Active: Boolean);
    procedure DrawDayTabs(const R: TRect);
    function  DayRowH(I: Integer): Integer;
    procedure DrawDayList(const R: TRect; Active: Boolean);
    procedure DrawDayGrid(const R: TRect; Active, Small: Boolean);
    procedure DrawDayCard(const R: TRect);
    procedure DrawDay;
    procedure DayAskOne(What: TConfirm);
    function  DayKey(K: Word; M: Byte): Boolean;
    procedure DayWrite(I: Integer);
    procedure DayPress(const H: THit; const E: TEvent);
    procedure DayWheel(N: Integer);
    procedure DayTyped(const Str: AnsiString);
    procedure OpenDayForm;
    procedure DrawDayForm;
    procedure DayPick(I, N: Integer);
    function  DayFormKey(K: Word; M: Byte): Boolean;
    procedure DrawRing;
    function  RingPress(X, Y: Integer): Boolean;

    procedure PdReset;
    procedure OpenPdf(const F: AnsiString; Over: Boolean);
    procedure ClosePdf;
    function  PdName: AnsiString;
    procedure PdOpened;
    procedure PdfJoin(const L: TStrings_);
    procedure PdTick;
    procedure PdNext;
    procedure PdWish(What: TPdfWhat; const Pic: TPdfPic);
    procedure PdLayout;
    function  PdW(I: Integer): Integer;
    function  PdH(I: Integer): Integer;
    function  PdAt(DY: Integer): Integer;
    function  PdNow: Integer;
    function  PdRect(I: Integer): TRect;
    function  PdBox(I: Integer; const B: TPdfBox): TRect;
    procedure PdScroll(DY, DX: Int64);
    procedure PdGo(N: Integer; Y: Single; Remember: Boolean);
    procedure PdBack(Dir: Integer);
    procedure PdBigger(F: Double);
    function  PdLinksOf(I: Integer; Wait: Boolean): TPdfLinks;
    procedure PdLink(Dir: Integer);
    function  PdLinkText(Page, N: Integer): AnsiString;
    procedure PdFollow;
    procedure PdSeeHit;
    procedure PdLook(Next_: Boolean);
    procedure PdPaper(I: Integer; const Q: TRect);
    procedure DrawPdf;
    procedure DrawPages(const R: TRect);
    function  PdChosen: TPages;
    function  PdPagesText(const L: TPages): AnsiString;
    procedure PdChanged(const From: TPages; const Note: AnsiString);
    function  PdMayEdit: Boolean;
    procedure PdArrange(const L: TPages; At_: Integer; const Note: AnsiString);
    procedure PdTurn(Degrees: Integer);
    procedure PdAddFiles(const L: TStrings_; const Password: AnsiString);
    procedure PdSaveAs(Copy_: Boolean);
    procedure PdAsPdf(All_: Boolean);
    procedure PdSave(How: Integer);
    function  PdWrite(const F: AnsiString): Boolean;
    procedure PdLeaveNow;
    procedure OpenHeads;
    procedure DrawHeads;
    function  HeadsFind: Boolean;
    { program text }
    function  CodeOf(DC: TDoc): TCode;
    procedure CodeNew;
    procedure CodePreview;
    function  CodeBusy: Boolean;
    procedure CodeTick;
    procedure CodeUnknown;
    procedure CodeHeads;
    procedure FillHeads;
    function  CodeKey(K: Word; M: Byte): Boolean;
    procedure SeeCaret;
    procedure GoLine(Line, Col: Integer);
    procedure LinePrompt(const X: AnsiString; out Why: AnsiString);
    procedure PickMore;
    procedure PickLess;
    procedure Comment;
    function  HeadsKey(K: Word; M: Byte): Boolean;
    function  PdKey(K: Word; M: Byte): Boolean;
    function  PagesKey(K: Word; M: Byte): Boolean;
    procedure PdCopyPage;
    procedure PdPrompt(const X: AnsiString; out Why: AnsiString);
    procedure PdPutFile;
    procedure PdConfirm(K: TConfirm; B: Integer);
    function  PdPoint(X, Y: Integer; out Page: Integer; out PX, PY: Single): Boolean;
    procedure PdPress(X, Y, Clicks: Integer);
    procedure PdDragTo(X, Y: Integer);
    procedure PvPdfTick;
    procedure DrawPvPdf(const R: TRect);

    procedure GdOpened;
    function  GdGone: Boolean;
    function  GdWide(B: TBook; I: Integer): Integer;
    procedure GdSee;
    procedure GdLimit;
    procedure GdCells(B: TBook; const R: TRect; Live: Boolean);
    procedure GdHeading(B: TBook);
    procedure GdPeek(const R: TRect);
    procedure GdTabs(const R: TRect);
    procedure DrawSheet;
    procedure GdCopy;
    procedure GdLook(Back: Boolean);
    procedure GdFollow;
    procedure GdSheets;
    function  GdKey(K: Word; M: Byte): Boolean;
    procedure GdPrompt(const X: AnsiString; out Why: AnsiString);
    procedure GdPress(X, Y: Integer; Extend: Boolean);
    procedure GdWheel(N: Integer; Across: Boolean);
    procedure DrawPvBook(const R: TRect);

    procedure OpenPicture(const F: AnsiString; Change: Boolean);
    procedure ClosePicture;
    procedure PxLeave(Where: Integer);
    procedure PxTick;
    procedure PxList;
    procedure PxDid(Good: Boolean; const Note: AnsiString);
    procedure PxPick(I: Integer);
    procedure PxSaveAs;
    procedure PxSave(How: Integer);
    procedure PxWrite(const F: AnsiString);
    procedure PxConfirm(K: TConfirm; B: Integer);
    procedure PxPrompt(const X: AnsiString; out Why: AnsiString);
    function  PxPaper: TColor;
    procedure PxSquares(G0: TColor; out G1: TColor);
    procedure DrawPicture;
    procedure PxLightBox;
    function  PxKey(K: Word; M: Byte): Boolean;
    procedure PxPress(X, Y, Clicks: Integer);
    procedure PxDragTo(X, Y: Integer);
    procedure PxSlide(I, X: Integer);
    procedure PxWheel(N: Integer; Zoom_: Boolean);

    procedure OpenSongs(const L: TStrings_; First: Integer);
    procedure OpenMusic(const F: AnsiString);
    procedure ShowMusic;
    procedure CloseMusic;
    procedure EndMusic;
    procedure MusicTick;
    procedure MsNow(const R: TRect);
    procedure MsButton(X, Y: Integer; Ic: TIcon; K: Word);
    procedure MsList(const R: TRect);
    procedure DrawMusic;
    function  DrawMini(const R: TRect): Integer;
    procedure MsStep(Dir: Integer);
    function  MsKey(K: Word; M: Byte): Boolean;
    procedure MsLouder(By: Integer);
    procedure MsSlide(Which, X: Integer);
    procedure MsWheel(N: Integer);

    procedure OpenMail;
    procedure MailOpen(I: Integer);
    procedure CloseMail;
    procedure MailTick;
    function  MailChosen: TStrings_;
    procedure MailTo(I: Integer);
    function  MailBoxIcon(R: TBoxRole): TIcon;
    procedure DrawMailList(const R: TRect; Active: Boolean);
    procedure DrawMailPage(const R: TRect; Active: Boolean);
    procedure DrawMailScreen;
    function  Words_(X, Y, W_: Integer; const Str: AnsiString; Col: TColor): Integer;
    procedure MailScroll(N: Integer);
    procedure MailLink(Dir: Integer);
    procedure MailFollow;
    procedure MailFindText;
    procedure MailErase;
    procedure MailGone(const L: TStrings_);
    function  MailKey(K: Word; M: Byte): Boolean;
    procedure OpenBoxes(ForMove: Boolean);
    function  BoxText(I: Integer): AnsiString;
    procedure DrawBoxes;
    function  BoxesKey(K: Word; M: Byte): Boolean;
    procedure OpenAccount(I: Integer);
    procedure AccountGuess;
    procedure DrawAccount;
    procedure AcceptAccount;
    function  AccountKey(K: Word; M: Byte): Boolean;
    procedure OpenWrite(Kind: TDraftKind);
    procedure CloseWrite;
    procedure SendDraft(Keep: Boolean);
    function  DrFileCount: Integer;
    function  DrFileName(I: Integer): AnsiString;

    procedure DrawWrite;
    procedure WriteGo(Dir: Integer);
    function  WriteKey(K: Word; M: Byte): Boolean;
    procedure MailFiles(const L: TStrings_);

    { input }
    procedure Event(const E: TEvent);
    procedure Handle(const E: TEvent);
    function  Key(K: Word; M: Byte): Boolean;
    function  PanelKey(K: Word; M: Byte): Boolean;
    function  ViewKey(K: Word; M: Byte): Boolean;
    function  EditKey(K: Word; M: Byte): Boolean;
    function  OutputKey(K: Word; M: Byte): Boolean;
    function  OverlayKey(K: Word; M: Byte): Boolean;
    function  ListKey(K: Word; N: Integer): Boolean;
    procedure Typed(const Str: AnsiString);
    procedure Click(const E: TEvent);
    procedure Wheel(const E: TEvent);
    procedure Repaint;
    function  ClipGet: AnsiString;
    procedure ClipPut(const Str: AnsiString);

    { life cycle }
    procedure LoadCfg;
    procedure SaveCfg;
    procedure AskQuit;
    procedure MakeIcon;
    function  Busy: Boolean;
    procedure Tick;

    { terminals }
    procedure OpenTerm(const Folder: AnsiString);
    procedure TermStart;
    procedure ToggleTerm;
    procedure CloseTerm;
    procedure TermRoom(out Cols, Rows: Integer);
    procedure TermTick;
    function  TermInk(V: LongWord; Else_: TColor): TColor;
    function  TermShape(Cp: LongWord; X, Y, W_, H_: Integer; Col: TColor): Boolean;
    procedure DrawTerm;
    function  TermPicked(X: Integer; Y: Int64): Boolean;
    function  TermPickText: AnsiString;
    procedure TermCopy;
    procedure TermPaste;
    procedure TermCell(X, Y: Integer; out CX_, CY_: Integer; out Right: Boolean);
    procedure TermPress(const E: TEvent);
    procedure TermMove(const E: TEvent);
    procedure TermUp(const E: TEvent);
    procedure TermWheel(const E: TEvent);
    procedure TermBack(N: Integer);
    function  TermKey(K: Word; M: Byte): Boolean;
    procedure TermTyped(const Str: AnsiString);

    { the workspace }
    procedure SwapWith(X: TPage);
    procedure TakePage(I: Integer);
    function  PageAt(I: Integer): TPage;
    procedure PageBack;
    function  GitPlace: AnsiString;
    function  IndexOf(X: TPage): Integer;
    procedure GoPage(I: Integer);
    procedure GoHome;
    function  GoKind(What: TScreens): Boolean;
    function  KindOpen(What: TScreens): Integer;
    function  GoFile(const F: AnsiString; Edit: Boolean): Boolean;
    procedure DropPage(Next: TPage);
    procedure Settle;
    procedure ClosePage;
    procedure StepPage(Dir: Integer);
    procedure ToggleBeside;
    procedure OpenPages;
    procedure DrawPagesList;
    function  PagesListKey(K: Word; M: Byte): Boolean;
    procedure DrawStrip(const R: TRect);
    procedure DrawPage(const R: TRect; Front: Boolean);
    function  OvOnPage: Boolean;
    procedure StripPress(const E: TEvent);
    function  PaneTop: Integer;
    procedure PageTick;
    function  Sleepy(Wait: Integer): Integer;
    function  PageNote(I: Integer): AnsiString;
    procedure Reopen(const L: TStrings_; Front: Integer);
    procedure GuardTexts;
    procedure AskLost;
    procedure FindLost(B: Integer);
    procedure TakeDraft(DC: TDoc);
    procedure ShowDraft;
    procedure OpenLost;
    procedure Loop;
    function  Script(const L: TStrings_; From: Integer): Integer;
    function  Dump: AnsiString;
  public
    function Run(const A: TStrings_): Integer;
  end;

const
  fs = 13.5;               { body text }
  fsS = 11.5;              { captions and keycaps }
  RowH = 26;

{ ---- TPanel --------------------------------------------------------------- }

function TPanel.At(I: Integer): PEntry;
begin
  if (I < 0) or (I > High(V)) then Result := nil else Result := @E[V[I]];
end;

function TPanel.Now_: PEntry;
begin
  Result := At(Cur);
end;

function TPanel.Marked: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(V) do if E[V[I]].Marked then Inc(Result);
end;

function TPanel.MarkedSize: Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(V) do
    if E[V[I]].Marked and (E[V[I]].Size > 0) then Inc(Result, E[V[I]].Size);
end;

function TPanel.Selection: TStrings_;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to High(V) do
    if E[V[I]].Marked then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := JoinPath(Path, E[V[I]].Name);
    end;
  if (Result = nil) and (Now_ <> nil) and (Now_^.Kind <> kUp) then
  begin
    SetLength(Result, 1);
    Result[0] := JoinPath(Path, Now_^.Name);
  end;
end;

procedure TPanel.Focus(const Name: AnsiString);
var
  I: Integer;
begin
  for I := 0 to High(V) do
    if SameName(E[V[I]].Name, Name) then begin Cur := I; Exit end;
end;

{ ---- helpers --------------------------------------------------------------- }

function TApp.D(V: Single): Integer;
begin
  Result := Round(V * S);
end;

function TApp.R_(V: Single): Single;
begin
  Result := V * S * T.Radius;
end;

procedure TApp.Hit(const R: TRect; K: THitKind; A, B: Integer);
begin
  if NHits > High(Hits) then SetLength(Hits, NHits * 2 + 64);
  Hits[NHits].R := R; Hits[NHits].Kind := K; Hits[NHits].A := A; Hits[NHits].B := B;
  Inc(NHits);
end;

function TApp.Hot(const R: TRect): Boolean;
begin
  Result := MouseUsed and InRect(R, MX, MY);
end;

function TApp.Txt(Face: TFace; Size, X, Y: Single; const Str: AnsiString; Col: TColor; Tab: Boolean): Single;
begin
  Result := C.Text(Face, Size * S, X, Y, Str, Col, Tab);
end;

function TApp.TW(Face: TFace; Size: Single; const Str: AnsiString): Single;
begin
  Result := TextW(Face, Size * S, Str);
end;

function TApp.TxtR(Face: TFace; Size, X, Y: Single; const Str: AnsiString; Col: TColor; Tab: Boolean): Single;
begin
  Result := TextW(Face, Size * S, Str, Tab);
  C.Text(Face, Size * S, X - Result, Y, Str, Col, Tab);
end;

{ A keycap: how every shortcut is written, everywhere. Y is the text baseline.
  Returns the width used. }
function TApp.Cap(X, Y: Integer; const Str: AnsiString; Fg: TColor; Right: Boolean): Integer;
var
  W_: Integer;
begin
  Result := 0;
  if Str = '' then Exit;
  W_ := Round(TW(faSemi, 10.5, Str)) + D(10);
  if W_ < D(20) then W_ := D(20);
  if Right then Dec(X, W_);
  C.Round(X, Y - D(12.5), W_, D(17), R_(4), WithAlpha(Fg, 30));
  C.Frame(X, Y - D(12.5), W_, D(17), R_(4), S, WithAlpha(Fg, 90));
  Txt(faSemi, 10.5, X + (W_ - TW(faSemi, 10.5, Str)) / 2, Y - D(0.3), Str, Fg);
  Result := W_;
end;

{ The graduated bar printed along the edge of a chart. It stands for every
  proportion in the program: disk use, progress, scroll position. }
procedure TApp.ScaleBar(X, Y, W_, H_: Integer; Used: Double; Col: TColor);
var
  I, N, X0, X1, U, Half: Integer;
begin
  if Used < 0 then Used := 0;
  if Used > 1 then Used := 1;
  U := X + Round(W_ * Used);
  N := W_ div D(10);
  if N < 4 then N := 4;
  Half := H_ div 2;
  C.Fill(X, Y, W_, H_, WithAlpha(T.Dim, 45));
  for I := 0 to N - 1 do
  begin
    X0 := X + I * W_ div N; X1 := X + (I + 1) * W_ div N;
    if X0 >= U then Break;
    if X1 > U then X1 := U;
    C.Fill(X0, Y, X1 - X0, H_, WithAlpha(Col, 110));
    C.Fill(X0, Y + Ord(Odd(I)) * Half, X1 - X0, H_ - Half, Col);
  end;
end;

procedure TApp.Say(const M: AnsiString; Bad: Boolean);
begin
  Msg := M; MsgBad := Bad; MsgAt := NowMs;
  Dirty := True;
end;

function TApp.ClipGet: AnsiString;
begin
  Result := Win.GetClip;
end;

procedure TApp.ClipPut(const Str: AnsiString);
begin
  Win.SetClip(Str);
end;

function Lst(const A: array of AnsiString): TStrings_;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A));
  for I := 0 to High(A) do Result[I] := A[I];
end;

procedure Push(var L: TStrings_; const Str: AnsiString);
begin
  SetLength(L, Length(L) + 1);
  L[High(L)] := Str;
end;

function Plural(N: Int64; const One, Many: AnsiString): AnsiString;
begin
  if N = 1 then Result := '1 ' + One else Result := Grouped(N) + ' ' + Many;
end;

{ The keys in it the way this system calls them }
function KeyWords(const L: AnsiString): AnsiString;
begin
  Result := StringReplace(L, 'Ctrl+N', KeyName('Ctrl+N'), []);
end;

function When(X: TDateTime): AnsiString;
begin
  if X = 0 then Exit('');
  if Trunc(X) = Trunc(Now) then Result := FormatDateTime('hh:nn', X)
  else if FormatDateTime('yyyy', X) = FormatDateTime('yyyy', Now) then
    Result := FormatDateTime('d mmm hh:nn', X)
  else Result := FormatDateTime('d mmm yyyy', X);
end;

{ "Report.docx" or "3 items" }
function Describe(const L: TStrings_): AnsiString;
begin
  if Length(L) = 1 then Result := NameOf(L[0]) else Result := IntToStr(Length(L)) + ' items';
end;

{ ---- panels ---------------------------------------------------------------- }

var
  SortBy: TSort;
  SortDesc: Boolean;
  SortE: TEntries;

function Order(A, B: Integer): Integer;
var
  X, Y: PEntry;
begin
  X := @SortE[A]; Y := @SortE[B];
  if (X^.Kind = kUp) <> (Y^.Kind = kUp) then
    if X^.Kind = kUp then Exit(-1) else Exit(1);
  if X^.IsDir <> Y^.IsDir then
    if X^.IsDir then Exit(-1) else Exit(1);
  Result := 0;
  case SortBy of
    soExt: if not X^.IsDir then Result := CompareStr(ExtOf(X^.Name), ExtOf(Y^.Name));
    { biggest and newest first: that is what one looks for }
    soSize: if X^.Size > Y^.Size then Result := -1 else if X^.Size < Y^.Size then Result := 1;
    soTime: if X^.Time > Y^.Time then Result := -1 else if X^.Time < Y^.Time then Result := 1;
  end;
  if Result = 0 then Result := NatCompare(X^.Name, Y^.Name);
  if SortDesc then Result := -Result;
end;

procedure MergeSort(var A: array of Integer; L, R: Integer; var Tmp: array of Integer);
var
  M, I, J, K: Integer;
begin
  if L >= R then Exit;
  M := (L + R) div 2;
  MergeSort(A, L, M, Tmp);
  MergeSort(A, M + 1, R, Tmp);
  if Order(A[M], A[M + 1]) <= 0 then Exit;
  for I := L to R do Tmp[I] := A[I];
  I := L; J := M + 1;
  for K := L to R do
    if (J > R) or ((I <= M) and (Order(Tmp[I], Tmp[J]) <= 0)) then begin A[K] := Tmp[I]; Inc(I) end
    else begin A[K] := Tmp[J]; Inc(J) end;
end;

procedure TApp.Rebuild(I: Integer; const Want: AnsiString);
var
  K, N, Old: Integer;
  Tmp: array of Integer;
  Long: array[0..80] of Integer;

  function Letters(const S: AnsiString): Integer;
  var
    J: Integer;
  begin
    Result := 0;
    for J := 1 to Length(S) do if Ord(S[J]) and $C0 <> $80 then Inc(Result);
  end;

begin
  with P[I] do
  begin
    Old := Cur;
    SetLength(V, Length(E));
    N := 0; MaxSize := 0;
    FillChar(Long, SizeOf(Long), 0);
    for K := 0 to High(E) do
    begin
      if E[K].Hidden and not Hidden and (E[K].Kind <> kUp) then begin E[K].Marked := False; Continue end;
      if (Filter <> '') and not E[K].IsDir and not MaskMatch(Filter, E[K].Name) then
      begin E[K].Marked := False; Continue end;
      if E[K].Size > MaxSize then MaxSize := E[K].Size;
      V[N] := K; Inc(N);
      Inc(Long[Min(Letters(E[K].Name), High(Long))]);
    end;
    SetLength(V, N);
    K := N - N div 10; NameLen := 0;
    while (NameLen < High(Long)) and (K > Long[NameLen]) do begin Dec(K, Long[NameLen]); Inc(NameLen) end;
    SetLength(Tmp, N);
    SortBy := Sort; SortDesc := Desc; SortE := E;
    if N > 1 then MergeSort(V, 0, N - 1, Tmp);
    SortE := nil;
    Cur := Old;
    if Want <> '' then Focus(Want);
    if Cur > High(V) then Cur := High(V);
    if Cur < 0 then Cur := 0;
  end;
  Reveal(I);
end;

function TApp.Load(I: Integer; const Path, Focus: AnsiString; Record_: Boolean): Boolean;
var
  L: TEntries;
  K, J: Integer;
  Same: Boolean;
  Old: TEntries;
begin
  if SpotDir(Path) then
  begin
    { what is not at hand comes later }
    Result := SpotList(Path, L);
    if not Result then begin ShowSoon(I, Path, Focus, Record_, Entering); Exit end;
  end
  else Result := ListDir(Path, L);
  if not Result then begin Say('Cannot open ' + Path + ': ' + LastErr, True); Exit end;
  Same := SameName(P[I].Path, Path);
  Old := nil;
  if Same then Old := P[I].E;
  if ParentOf(Path) <> '' then
  begin
    SetLength(L, Length(L) + 1);
    L[High(L)] := Default(TEntry);
    with L[High(L)] do begin Name := '..'; Kind := kUp; IsDir := True; Size := -1 end;
  end;
  { a refresh keeps marks and measured folder sizes }
  for K := 0 to High(Old) do
    if Old[K].Marked or (Old[K].Tags <> '') or (Old[K].IsDir and (Old[K].Size >= 0)) then
      for J := 0 to High(L) do
        if L[J].Name = Old[K].Name then
        begin
          L[J].Marked := Old[K].Marked;
          L[J].Tags := Old[K].Tags;
          if L[J].IsDir then L[J].Size := Old[K].Size;
          Break;
        end;
  P[I].E := L;
  P[I].Path := Path;
  if not Same then
  begin
    P[I].Cur := 0; P[I].Top := 0; P[I].Quick := ''; P[I].Filter := '';
    if Record_ then
      with P[I] do
      begin
        SetLength(Hist, HistAt + 1);
        if (Hist = nil) or not SameName(Hist[High(Hist)], Path) then Push(Hist, Path);
        if Length(Hist) > 60 then Hist := Copy(Hist, Length(Hist) - 60, 60);
        HistAt := High(Hist);
      end;
  end;
  if IsRemote(Path) then begin P[I].Avail := 0; P[I].Total := 0 end
  else Space(LocalDir(Path), P[I].Avail, P[I].Total);
  Rebuild(I, Focus);
  LoadTags(I);
  Dirty := True;
end;

procedure TApp.Refresh;
var
  I: Integer;
  N, Up: AnsiString;
begin
  for I := 0 to 1 do
  begin
    N := '';
    if P[I].Now_ <> nil then N := P[I].Now_^.Name;
    { the folder may have been deleted: climb to the nearest survivor }
    Up := P[I].Path;
    while not HereNow(Up) and (UpOf(Up) <> '') do Up := UpOf(Up);
    if not HereNow(Up) then Up := HomeDir;
    Load(I, Up, N);
  end;
  PvPath := '';
end;

procedure TApp.Reveal(I: Integer);
var
  Page: Integer;
begin
  with P[I] do
  begin
    if Rows < 1 then Exit;
    if Brief then
    begin
      Page := Rows * Cols;
      Top := Top div Rows * Rows;
      while Cur < Top do Dec(Top, Rows);
      while Cur >= Top + Page do Inc(Top, Rows);
    end
    else begin
      { keep two rows of context around the cursor }
      Page := 2;
      if Rows < 8 then Page := 0;
      if Cur - Page < Top then Top := Cur - Page;
      if Cur + Page >= Top + Rows then Top := Cur + Page - Rows + 1;
      if Top > Length(V) - Rows then Top := Length(V) - Rows;
    end;
    if Top < 0 then Top := 0;
  end;
end;

procedure TApp.GoUp;
var
  U: AnsiString;
begin
  U := UpOf(P[Act].Path);
  if U <> '' then Load(Act, U, NameOf(P[Act].Path)) else OpenPlaces(Act);
end;

procedure TApp.HistGo(Dir: Integer);
begin
  with P[Act] do
  begin
    if (HistAt + Dir < 0) or (HistAt + Dir > High(Hist)) then Exit;
    HistStep := Dir;
    if Load(Act, Hist[HistAt + Dir], NameOf(Path), False) then Inc(HistAt, Dir);
    HistStep := 0;
  end;
end;

procedure TApp.OpenCur;
var
  E: PEntry;
  F: AnsiString;
begin
  E := P[Act].Now_;
  if E = nil then Exit;
  if E^.Kind = kUp then begin GoUp; Exit end;
  F := JoinPath(P[Act].Path, E^.Name);
  if E^.IsDir then begin Load(Act, F, ''); Exit end;
  P[Act].Quick := '';
  Entering := True;
  OpenFile(F, cmOpen);
  Entering := False;
end;

{ Moves to the next entry containing the typed text; names starting with it win. }
procedure TApp.QuickTo(Dir: Integer; FromHere: Boolean);
var
  I, K, N, Pass: Integer;
  Q, Nm: AnsiString;
begin
  N := Length(P[Act].V);
  Q := LowerU(P[Act].Quick);
  if (N = 0) or (Q = '') then Exit;
  for Pass := Ord(not FromHere) to 1 do
    for I := Ord(not FromHere) to N do
    begin
      K := ((P[Act].Cur + I * Dir) mod N + N) mod N;
      Nm := LowerU(P[Act].At(K)^.Name);
      if (Pos(Q, Nm) = 1) or ((Pass = 1) and (Pos(Q, Nm) > 0)) then
      begin
        P[Act].Cur := K;
        Reveal(Act);
        Exit;
      end;
    end;
end;

procedure TApp.MarkWhere(const Mask: AnsiString; Set_: Boolean);
var
  I, N: Integer;
begin
  N := 0;
  for I := 0 to High(P[Act].V) do
    with P[Act].At(I)^ do
      if (Kind <> kUp) and (Marked <> Set_) and MaskMatch(Mask, Name) then
      begin Marked := Set_; Inc(N) end;
  if Set_ then Say('Marked ' + Plural(N, 'item', 'items'))
  else Say('Unmarked ' + Plural(N, 'item', 'items'));
end;

{ Marks files that are missing, differ in size, or are newer than on the other side. }
procedure TApp.Compare;
var
  Side, I, J, N: Integer;
  A, B: PEntry;
  Diff: Boolean;
begin
  N := 0;
  for Side := 0 to 1 do
    for I := 0 to High(P[Side].V) do
    begin
      A := P[Side].At(I);
      if A^.IsDir then Continue;
      Diff := True;
      for J := 0 to High(P[1 - Side].V) do
      begin
        B := P[1 - Side].At(J);
        if B^.IsDir or not SameName(A^.Name, B^.Name) then Continue;
        { two seconds of slack: FAT stores times that coarsely }
        Diff := (A^.Size <> B^.Size) or (A^.Time > B^.Time + 2.5 / 86400);
        Break;
      end;
      A^.Marked := Diff;
      if Diff then Inc(N);
    end;
  if N = 0 then Say('Both panels hold the same files')
  else Say('Marked ' + Plural(N, 'file that differs', 'files that differ'));
end;

procedure TApp.Measure;
var
  I, J: Integer;
  Stack: TStrings_;
  L: TEntries;
  Sum: Int64;
  T0: QWord;
  Cut: Boolean;
  Dir: AnsiString;
  E: PEntry;
begin
  T0 := NowMs;
  Cut := False;
  for I := 0 to High(P[Act].V) do
  begin
    E := P[Act].At(I);
    if not E^.IsDir or (E^.Kind = kUp) then Continue;
    if not (E^.Marked or (I = P[Act].Cur)) then Continue;
    Sum := 0;
    Stack := Lst([JoinPath(P[Act].Path, E^.Name)]);
    while Stack <> nil do
    begin
      if NowMs - T0 > 8000 then begin Cut := True; Break end;
      Dir := Stack[High(Stack)];
      SetLength(Stack, High(Stack));
      if not ListDir(Dir, L) then Continue;
      for J := 0 to High(L) do
        if L[J].IsLink then Continue
        else if L[J].IsDir then Push(Stack, JoinPath(Dir, L[J].Name))
        else Inc(Sum, L[J].Size);
    end;
    if Cut then Break;
    E^.Size := Sum;
  end;
  if Cut then Say('This folder is too large to measure quickly', True)
  else Say('Measured');
  if P[Act].Now_ <> nil then Rebuild(Act, P[Act].Now_^.Name);
end;

{$I dngaway.inc}
{$I dngview.inc}
{$I dngcodes.inc}
{$I dngmeta.inc}
{$I dngweb.inc}
{$I dngpages.inc}
{$I dngsheets.inc}
{$I dngpics.inc}
{$I dngmusic.inc}
{$I dngmbox.inc}
{$I dngdays.inc}
{$I dngseeks.inc}
{$I dngdiffs.inc}
{$I dnggits.inc}
{$I dnglsps.inc}
{$I dngowns.inc}
{$I dngover.inc}
{$I dngnaming.inc}
{$I dngshell.inc}
{$I dngwork.inc}

{ ---- drawing: main screen -------------------------------------------------- }

procedure TApp.DrawTop;
var
  I, X, W_, Y: Integer;
  R: TRect;
  K: AnsiString;
begin
  Y := D(28);
  C.Icon(icCompass, D(14), D(11), D(22), T.Text);
  X := D(46);
  for I := 0 to High(Menus) do
  begin
    W_ := Round(TW(faSans, fs, Menus[I].Title)) + D(20);
    R := RectOf(X, D(8), W_, D(28));
    if (Ov = ovMenu) and (MenuNo = I) and (MenuX < 0) then C.Round(R.X, R.Y, R.W, R.H, R_(6), T.Raised)
    else if Hot(R) then C.Round(R.X, R.Y, R.W, R.H, R_(6), WithAlpha(T.Text, 18));
    Txt(faSans, fs, X + D(10), Y - D(1), Menus[I].Title, T.Text);
    if (Mods and kmAlt <> 0) or (Ov = ovMenu) then
      C.Fill(X + D(10), Y + D(1.5), Round(TW(faSans, fs, Menus[I].Title[1])), D(1), T.Text);
    Hit(R, hkMenu, I, 0);
    Inc(X, W_);
  end;
  { the one place that leads everywhere }
  W_ := D(280);
  if C.W - X < D(420) then W_ := D(150);
  if C.W - X < D(180) then W_ := D(34);
  R := RectOf(C.W - D(12) - W_, D(8), W_, D(28));
  C.Round(R.X, R.Y, R.W, R.H, R_(7), Mix(T.Bg, T.Raised, 170));
  if Hot(R) then C.Frame(R.X, R.Y, R.W, R.H, R_(7), S, T.Dim)
  else C.Frame(R.X, R.Y, R.W, R.H, R_(7), S, T.Line);
  C.Icon(icSearch, R.X + D(9), R.Y + D(6), D(16), T.Dim);
  K := CmdKey(cmPalette);
  if W_ > D(40) then Cap(R.X + R.W - D(7), Y - D(1), K, T.Dim, True);
  if W_ > D(200) then Txt(faSans, fs, R.X + D(32), Y - D(1), 'Search commands', T.Dim);
  Hit(R, hkCmd, Ord(cmPalette), 0);
end;

procedure TApp.DrawTrack(X, Y, H_: Integer; Pos0, Page, Total_: Int64; Active: Boolean);
var
  I, N, Y0, Y1, W_: Integer;
begin
  if (Total_ <= Page) or (Total_ <= 0) then Exit;
  W_ := D(4);
  { chart-edge graduation, with the visible part marked on it }
  N := 20;
  for I := 0 to N - 1 do
    if Odd(I) then
      C.Fill(X + W_ div 2 - D(0.5), Y + I * H_ div N, D(1), (I + 1) * H_ div N - I * H_ div N, T.Line);
  Y0 := Y + Round(H_ * (Pos0 / Total_));
  Y1 := Round(H_ * (Page / Total_));
  if Y1 < D(18) then Y1 := D(18);
  if Y0 + Y1 > Y + H_ then Y0 := Y + H_ - Y1;
  if Active then C.Round(X, Y0, W_, Y1, R_(2), T.Dim) else C.Round(X, Y0, W_, Y1, R_(2), T.Line);
end;

procedure TApp.DrawRow(I, Idx: Integer; const R: TRect; ShowBar: Boolean; WSize, WTime, WBar: Integer);
var
  Pc: TParts;
  E: PEntry;
  Fg, Sub, Ico: TColor;
  Face: TFace;
  Base, X, NameW, A, B, Q: Integer;
  Nm, Low: AnsiString;
  IsCur: Boolean;
begin
  E := P[I].At(Idx);
  IsCur := Idx = P[I].Cur;
  Fg := T.Text; Sub := T.Dim; Ico := KindColor(T, E^.Kind);
  if E^.Hidden or (E^.Kind = kUp) then Fg := T.Dim;
  if E^.Marked then begin Fg := T.Mark; Ico := T.Mark end;
  if (P[I].Quick <> '') and (Pos(LowerU(P[I].Quick), LowerU(E^.Name)) = 0) then
  begin Fg := T.Faint; Ico := T.Faint; Sub := T.Faint end;
  if IsCur and (I = Act) then
  begin
    C.Round(R.X, R.Y, R.W, R.H, R_(6), T.Accent);
    Fg := T.OnAccent; Sub := T.OnAccent; Ico := T.OnAccent;
  end
  else if IsCur then C.Frame(R.X, R.Y, R.W, R.H, R_(6), S, T.Faint)
  else if Hot(R) then C.Round(R.X, R.Y, R.W, R.H, R_(6), WithAlpha(T.Text, 14));
  Hit(R, hkRow, I, Idx);
  Base := R.Y + R.H div 2 + D(4.8);
  if E^.Marked then C.Icon(icCheck, R.X + D(8), R.Y + (R.H - D(17)) div 2, D(17), Ico)
  else C.Icon(KindIcon(E^.Kind), R.X + D(8), R.Y + (R.H - D(17)) div 2, D(17), Ico);
  X := R.X + D(33);
  Face := faSans;
  if T.Radius = 0 then Face := faMono
  else if E^.IsDir and (E^.Kind <> kUp) then Face := faSemi;
  NameW := R.X + R.W - D(10) - X;
  if WSize > 0 then Dec(NameW, WSize + WTime + WBar + D(8));
  if E^.IsLink then Dec(NameW, D(20));
  Nm := E^.Name;
  if E^.Kind = kUp then Nm := 'Parent folder';
  Nm := FitText(Face, fs * S, Nm, NameW, fitMiddle);
  if (P[I].Quick <> '') and (I = Act) then
  begin
    { show which part of the name matched }
    Low := LowerU(Nm);
    Q := Pos(LowerU(P[I].Quick), Low);
    if (Q > 0) and (E^.Kind <> kUp) then
    begin
      Pc := Covers(Face, fs, Nm, Q - 1, Q - 1 + Length(P[I].Quick));
      for Q := 0 to High(Pc) do
      begin
        A := Round(Pc[Q].X0); B := Round(Pc[Q].X1);
        if IsCur then C.Fill(X + A, Base + D(2.5), B - A, D(1.6), T.OnAccent)
        else C.Round(X + A - D(1), R.Y + D(4), B - A + D(2), R.H - D(8), R_(3), WithAlpha(T.Text, 40));
      end;
    end;
  end;
  A := Round(Txt(Face, fs, X, Base, Nm, Fg));
  if E^.IsLink then C.Icon(icLink, X + A + D(5), R.Y + (R.H - D(13)) div 2, D(13), Sub);
  if (E^.Tags <> '') and not P[I].Brief then
    DrawTags(X + A + D(10) + Ord(E^.IsLink) * D(16), R.Y + (R.H - D(17)) div 2,
             NameW - A - D(10), E^.Tags, Sub);
  if WSize = 0 then Exit;
  X := R.X + R.W - D(10);
  if WTime > 0 then TxtR(faSans, fs - 0.5, X, Base, When(E^.Time), Sub, True);
  Dec(X, WTime);
  if WBar > 0 then
  begin
    if (E^.Size > 0) and (P[I].MaxSize > 0) then
    begin
      A := Round((WBar - D(16)) * (E^.Size / P[I].MaxSize));
      if A < 1 then A := 1;
      C.Fill(X - WBar + D(10), R.Y + R.H div 2 - D(1.5), A, D(3), WithAlpha(Sub, 170));
    end;
    Dec(X, WBar);
  end;
  if E^.Size >= 0 then TxtR(faSans, fs - 0.5, X, Base, HumanSize(E^.Size), Sub, True);
end;

procedure TApp.DrawPanel(I: Integer; const R: TRect);
type
  TCrumb = record S: AnsiString; Path: AnsiString; W: Integer end;
const
  SortName: array[TSort] of AnsiString = ('Name', 'Type', 'Size', 'Modified');
var
  X, Y, K, J, W_, Base, WSize, WTime, WBar, RowsY, FootY, CW, NameW: Integer;
  More: Boolean;
  Cr: array of TCrumb;
  Pth, St: AnsiString;
  RR: TRect;
  Active: Boolean;
  E: PEntry;
  Mk: Integer;
  Col: TColor;

  procedure Head(So: TSort; const Lab: AnsiString; XR: Integer; Right: Boolean);
  var
    W0, X0: Integer;
    F: TColor;
  begin
    F := T.Dim;
    if P[I].Sort = So then F := T.Text;
    W0 := Round(TW(faSans, fsS, Lab));
    if Right then X0 := XR - W0 else X0 := XR;
    Txt(faSans, fsS, X0, Y + D(16), Lab, F);
    if P[I].Sort = So then
    begin
      if Right then J := X0 - D(14) else J := X0 + W0 + D(3);
      { an arrow pointing the way values grow }
      if P[I].Desc xor (So in [soSize, soTime]) then C.Icon(icDown, J, Y + D(6), D(12), F)
      else C.Icon(icUp, J, Y + D(6), D(12), F);
    end;
    Hit(RectOf(X0 - D(16), Y, W0 + D(32), D(22)), hkSort, I, Ord(So));
  end;

begin
  Active := I = Act;
  if Active then Col := T.Panel else Col := T.PanelOff;
  C.Round(R.X, R.Y, R.W, R.H, R_(10), Col);
  if Active then C.Frame(R.X, R.Y, R.W, R.H, R_(10), 1.5 * S, Mix(T.Line, T.Accent, 190))
  else C.Frame(R.X, R.Y, R.W, R.H, R_(10), S, T.Line);
  Hit(R, hkPanel, I, 0);

  { --- where: drive, then the path as steps you can click --- }
  Base := R.Y + D(26);
  Cr := nil;
  Pth := P[I].Path;
  repeat
    SetLength(Cr, Length(Cr) + 1);
    Cr[High(Cr)].Path := Pth;
    Cr[High(Cr)].S := NameOf(Pth);
    Pth := UpOf(Pth);
  until Pth = '';
  St := Cr[High(Cr)].S;
{$IFDEF MSWINDOWS}
  if (Length(St) = 3) and (St[2] = ':') then St := Copy(St, 1, 2);
{$ENDIF}
  W_ := Round(TW(faSemi, fs, St)) + D(46);
  RR := RectOf(R.X + D(10), R.Y + D(8), W_, D(26));
  C.Round(RR.X, RR.Y, RR.W, RR.H, R_(6), Mix(Col, T.Raised, 200));
  if Hot(RR) then C.Frame(RR.X, RR.Y, RR.W, RR.H, R_(6), S, T.Dim);
  C.Icon(icDrive, RR.X + D(8), RR.Y + D(5), D(16), T.Dim);
  Txt(faSemi, fs, RR.X + D(28), Base - D(0.5), St, T.Text);
  C.Icon(icDown, RR.X + RR.W - D(16), RR.Y + D(7), D(12), T.Dim);
  if I = 0 then Hit(RR, hkCmd, Ord(cmPlacesL), 0) else Hit(RR, hkCmd, Ord(cmPlacesR), 0);

  X := R.X + R.W - D(12);
  if P[I].Filter <> '' then
  begin
    W_ := Round(TW(faSemi, fsS, P[I].Filter)) + D(16);
    C.Round(X - W_, R.Y + D(11), W_, D(20), R_(10), WithAlpha(T.Mark, 40));
    Txt(faSemi, fsS, X - W_ + D(8), Base - D(1.5), P[I].Filter, T.Mark);
    Dec(X, W_ + D(8));
  end;
  CW := X;
  X := RR.X + RR.W + D(6);
  { drop leading steps until the rest fits; the current folder always shows }
  W_ := 0;
  for K := High(Cr) - 1 downto 0 do
  begin
    if K = 0 then Cr[K].W := Round(TW(faSemi, fs, Cr[K].S)) else Cr[K].W := Round(TW(faSans, fs, Cr[K].S));
    Inc(W_, Cr[K].W + D(20));
  end;
  J := High(Cr) - 1;
  if W_ > CW - X then
  begin
    while (J > 0) and (W_ + D(28) > CW - X) do begin Dec(W_, Cr[J].W + D(20)); Dec(J) end;
    C.Icon(icChevron, X, R.Y + D(14), D(13), T.Faint);
    Txt(faSans, fs, X + D(15), Base - D(0.5), #$E2#$80#$A6, T.Dim);
    if J < High(Cr) - 1 then Hit(RectOf(X, R.Y + D(8), D(30), D(26)), hkCrumb, I, J + 1);
    Inc(X, D(30));
  end;
  for K := J downto 0 do
  begin
    C.Icon(icChevron, X, R.Y + D(14), D(13), T.Faint);
    Inc(X, D(15));
    RR := RectOf(X - D(3), R.Y + D(9), Cr[K].W + D(6), D(24));
    if (K > 0) and Hot(RR) then C.Round(RR.X, RR.Y, RR.W, RR.H, R_(5), WithAlpha(T.Text, 20));
    if K = 0 then
      Txt(faSemi, fs, X, Base - D(0.5), FitText(faSemi, fs * S, Cr[0].S, CW - X, fitMiddle), T.Text)
    else Txt(faSans, fs, X, Base - D(0.5), Cr[K].S, T.Dim);
    if K > 0 then Hit(RR, hkCrumb, I, K);
    Inc(X, Cr[K].W + D(5));
  end;

  { --- columns --- }
  Y := R.Y + D(41);
  WSize := 0; WTime := 0; WBar := 0;
  RowsY := Y + D(28);
  FootY := R.Y + R.H - D(34);
  P[I].Rows := Max((FootY - RowsY - D(2)) div D(RowH), 1);
  { what a name needs, with its icon }
  NameW := D(52) + Round(P[I].NameLen * 7 * S);
  if P[I].Brief then P[I].Cols := Max((R.W - D(20)) div EnsureRange(NameW, D(150), D(300)), 1)
  else begin
    WSize := D(66); WTime := D(108);
    NameW := EnsureRange(NameW, D(150), D(340));
    { a long list goes on in the next column instead of below the edge }
    P[I].Cols := ListColumns(Length(P[I].V), P[I].Rows, R.W - D(22), NameW + WSize + WTime, NameW + WSize, More);
    if (P[I].Cols = 1) and (R.W < D(430)) or (P[I].Cols > 1) and not More then WTime := 0;
    if (P[I].Cols = 1) and (R.W > D(560)) then WBar := EnsureRange(R.W - NameW - WSize - WTime - D(60), D(74), D(200));
  end;
  Reveal(I);
  CW := (R.W - D(22)) div P[I].Cols;
  C.Fill(R.X + D(12), Y + D(23), R.W - D(24), D(1), T.Line);
  for K := 0 to P[I].Cols - 1 do
  begin
    if (K > 0) and P[I].Brief then Break;
    Head(soName, 'Name', R.X + K * CW + D(41), False);
    if K = 0 then Head(soExt, 'Type', R.X + D(41) + D(66), False);
    X := R.X + D(8) + (K + 1) * CW - D(10) - D(4) * Ord(P[I].Cols > 1);
    if P[I].Brief then X := R.X + R.W - D(24);
    if WTime > 0 then Head(soTime, 'Modified', X, True);
    if WSize > 0 then Head(soSize, 'Size', X - WTime - WBar, True)
    else if P[I].Sort in [soSize, soTime] then Head(P[I].Sort, SortName[P[I].Sort], X, True);
    if K > 0 then C.Fill(R.X + D(6) + K * CW, RowsY, D(1), P[I].Rows * D(RowH), WithAlpha(T.Line, 150));
  end;
  C.Clip(RectOf(R.X, RowsY, R.W, FootY - RowsY));
  for K := 0 to P[I].Rows * P[I].Cols - 1 do
  begin
    J := P[I].Top + K;
    if J > High(P[I].V) then Break;
    DrawRow(I, J, RectOf(R.X + D(8) + K div P[I].Rows * CW, RowsY + (K mod P[I].Rows) * D(RowH),
      CW - D(4) * Ord(P[I].Cols > 1), D(RowH)), WBar > 0, WSize, WTime, WBar);
  end;
  C.NoClip;
  DrawTrack(R.X + R.W - D(10), RowsY, P[I].Rows * D(RowH), P[I].Top, P[I].Rows * P[I].Cols,
            Length(P[I].V), Active);
  if (Length(P[I].V) = 0) or ((Length(P[I].V) = 1) and (P[I].At(0)^.Kind = kUp)) then
  begin
    if P[I].Filter <> '' then St := 'Nothing here matches ' + P[I].Filter
    else St := 'This folder is empty';
    Txt(faSans, fs, R.X + (R.W - TW(faSans, fs, St)) / 2, RowsY + D(70), St, T.Dim);
  end;

  { --- foot: what is chosen, and the room left --- }
  C.Fill(R.X + D(12), FootY, R.W - D(24), D(1), T.Line);
  Base := FootY + D(22);
  X := R.X + R.W - D(14);
  if (P[I].Total > 0) and (R.W > D(330)) then
  begin
    ScaleBar(X - D(90), FootY + D(14), D(90), D(7), 1 - P[I].Avail / P[I].Total, T.Dim);
    Dec(X, D(98));
    Dec(X, Round(TxtR(faSans, fsS + 0.5, X, Base, HumanSize(P[I].Avail) + ' free', T.Dim, True)) + D(14));
  end;
  Mk := P[I].Marked;
  Col := T.Dim;
  E := P[I].Now_;
  if (P[I].Quick <> '') and Active then
  begin
    J := 0;
    for K := 0 to High(P[I].V) do
      if Pos(LowerU(P[I].Quick), LowerU(P[I].At(K)^.Name)) > 0 then Inc(J);
    C.Icon(icSearch, R.X + D(14), FootY + D(10), D(15), T.Text);
    K := Round(Txt(faSemi, fs, R.X + D(34), Base, P[I].Quick, T.Text));
    C.Fill(R.X + D(35) + K, FootY + D(9), D(2), D(17), T.Accent);
    Col := T.Dim;
    St := Plural(J, 'match', 'matches');
    if J = 0 then begin Col := T.Bad; St := 'No match' end;
    Txt(faSans, fsS + 0.5, R.X + D(46) + K, Base, St, Col);
    Exit;
  end;
  if Mk > 0 then
  begin
    St := Plural(Mk, 'item marked', 'items marked');
    if P[I].MarkedSize > 0 then St := St + ', ' + HumanSize(P[I].MarkedSize);
    Col := T.Mark;
  end
  else if (E = nil) or (E^.Kind = kUp) then
    St := Plural(Length(P[I].V) - Ord(E <> nil), 'item', 'items')
  else begin
    St := E^.Name;
    if E^.Size >= 0 then St := Grouped(E^.Size) + ' bytes'
    else St := 'Folder';
    if E^.Time <> 0 then St := St + ', ' + FormatDateTime('d mmm yyyy hh:nn', E^.Time);
    if E^.ReadOnly and not E^.IsDir then St := St + ', read-only';
  end;
  Txt(faSans, fsS + 0.5, R.X + D(14), Base,
      FitText(faSans, (fsS + 0.5) * S, St, X - R.X - D(14), fitEnd), Col, True);
end;

procedure TApp.DrawShell(Y: Integer; Upto: Integer);
var
  R: TRect;
  Base, X: Integer;
  K: AnsiString;
begin
  R := RectOf(D(12), Y, C.W - D(24), D(30));
  if Upto > 0 then R.W := Upto - R.X;
  if (Mu <> nil) and (Screen = scPanels) then R.W := DrawMini(R) - R.X;
  Base := R.Y + D(20);
  if (Msg <> '') and (MsgBad or (NowMs - MsgAt < 5000) or Headless) then
  begin
    if MsgBad then
    begin
      C.Icon(icWarn, R.X + D(4), R.Y + D(7), D(16), T.Bad);
      Txt(faSans, fs, R.X + D(28), Base, FitText(faSans, fs * S, Msg, R.W - D(40), fitEnd), T.Bad);
    end
    else begin
      C.Icon(icCheck, R.X + D(4), R.Y + D(7), D(16), T.Good);
      Txt(faSans, fs, R.X + D(28), Base, FitText(faSans, fs * S, Msg, R.W - D(40), fitEnd), T.Text);
    end;
    Exit;
  end;
  if Hot(R) then C.Round(R.X, R.Y, R.W, R.H, R_(6), WithAlpha(T.Text, 12));
  C.Icon(icTerminal, R.X + D(4), R.Y + D(7), D(16), T.Dim);
  if Sh <> nil then
    X := Round(Txt(faSans, fs, R.X + D(28), Base, 'Running ' + ShCmd, T.Dim))
  else
  begin
    K := 'Type to find a file. Run a command here with';
    if TW(faSans, fs, K) > R.W - D(110) then K := 'Run a command here with';
    X := Round(Txt(faSans, fs, R.X + D(28), Base, K, T.Dim));
  end;
  if Sh = nil then Cap(R.X + D(36) + X, Base, CmdKey(cmShell), T.Dim, False)
  else Cap(R.X + D(36) + X, Base, CmdKey(cmOutput), T.Dim, False);
  if Sh = nil then Hit(R, hkCmd, Ord(cmShell), 0) else Hit(R, hkCmd, Ord(cmOutput), 0);
end;

{ Keys and Labels run in parallel; an empty label leaves a quiet cell. }
procedure TApp.BarCells(const Keys, Labels: array of AnsiString);
var
  I, N, X0, X1, Y, W_, Base, Room, Left: Integer;
  R: TRect;
  L: AnsiString;
  K: Word;
  M: Byte;
  Fg: TColor;
  Need, Wd: TInts_;
  Few: Boolean;
begin
  N := Length(Keys);
  Y := C.H - D(42);
  Base := Y + D(20);
  Left := Max(BarL, D(12));
  Room := C.W - D(12) - Left;
  { what a key and its word need; the bar does not get wider than one can take in }
  Need := nil;
  SetLength(Need, N);
  Few := (Screen = scPanels) and ((Room + D(6)) div N - D(6) < D(100));
  for I := 0 to N - 1 do
    if Few then Need[I] := Round(TW(faSemi, fsS, IntToStr(I + 1)) + TW(faSans, fsS + 0.5, Labels[I])) + D(13)
    else Need[I] := Max(Round(TW(faSemi, 10.5, KeyName(Keys[I]))) + D(10), D(20)) + Round(TW(faSans, fs - 0.5, Labels[I])) + D(17);
  Wd := BarWidths(Need, Room, D(6), D(168));
  X1 := -D(6);
  for I := 0 to N - 1 do if Wd[I] > 0 then Inc(X1, Wd[I] + D(6));
  if BarL > 0 then X0 := C.W - D(12) - X1 else X0 := Left + (Room - X1) div 2;
  for I := 0 to N - 1 do
  begin
    if Wd[I] = 0 then Continue;
    R := RectOf(X0, Y, Wd[I], D(30));
    Inc(X0, Wd[I] + D(6));
    L := Labels[I];
    Fg := T.Text;
    if L = '' then Fg := T.Faint;
    if L = '' then C.Round(R.X, R.Y, R.W, R.H, R_(6), Mix(T.Bg, T.Raised, 60))
    else if Hot(R) then C.Round(R.X, R.Y, R.W, R.H, R_(6), T.Raised)
    else C.Round(R.X, R.Y, R.W, R.H, R_(6), Mix(T.Bg, T.Raised, 150));
    if Few then
    begin
      { too narrow for keycaps: the plain numbers of the original key bar }
      W_ := Round(TW(faSemi, fsS, IntToStr(I + 1))) + D(5);
      X1 := R.X + (R.W - W_ - Round(TW(faSans, fsS + 0.5, L))) div 2;
      if X1 < R.X + D(3) then X1 := R.X + D(3);
      Txt(faSemi, fsS, X1, Base - D(0.5), IntToStr(I + 1), T.Dim);
      Txt(faSans, fsS + 0.5, X1 + W_, Base - D(0.5), FitText(faSans, (fsS + 0.5) * S, L, R.W - W_ - D(5), fitEnd), Fg);
      if L <> '' then Hit(R, hkKey, kkF1 + I, Mods);
      Continue;
    end;
    W_ := Round(TW(faSemi, 10.5, KeyName(Keys[I]))) + D(10);
    if W_ < D(20) then W_ := D(20);
    { cap and label are centred together }
    X1 := Round(TW(faSans, fs - 0.5, L));
    if W_ + D(7) + X1 > R.W - D(8) then
    begin
      L := FitText(faSans, (fs - 0.5) * S, L, R.W - W_ - D(15), fitEnd);
      X1 := Round(TW(faSans, fs - 0.5, L));
    end;
    X1 := R.X + (R.W - W_ - D(7) - X1) div 2;
    if L = '' then X1 := R.X + (R.W - W_) div 2;
    Cap(X1, Base, KeyName(Keys[I]), Mix(Fg, T.Dim, 120), False);
    Txt(faSans, fs - 0.5, X1 + W_ + D(7), Base, L, Fg);
    if Labels[I] <> '' then
    begin
      K := ParseKey(Keys[I], M);
      { with a modifier held the caps show only the F-key }
      if Screen = scPanels then M := Mods;
      Hit(R, hkKey, K, M);
    end;
  end;
end;

procedure TApp.DrawBar;
var
  I: Integer;
  K, L: array[0..9] of AnsiString;
  Cm: TCmd;
begin
  for I := 0 to 9 do
  begin
    K[I] := 'F' + IntToStr(I + 1);
    Cm := FindCmd(kkF1 + I, Mods);
    L[I] := Cmds[Cm].Bar;
  end;
  BarCells(K, L);
end;

{ The window has room for a third part beside two that are as wide as they need }
function TApp.Wide_: Boolean;
begin
  Result := (Win.W >= 1700 * S) and (Win.W * 100 > Win.H * 125);
end;

{ The chosen file is shown, in the other panel or beside both }
function TApp.PvOn: Boolean;
begin
  Result := Preview or Third;
end;

{ Two parts of a screen in R: A is the list and gets Part of the width, at most MostA; B gets the rest.
  Only A is set when there is room for one }
function TApp.Share(const R: TRect; MinA, MinB, HighA, HighB, MostA: Integer; Part: Double; out A, B: TRect): TArrange;
var
  G: Integer;
begin
  A := R; B := R;
  G := D(8);
  Result := Arrange(R.W - G, R.H - G, D(MinA), D(MinB), D(HighA), D(HighB));
  case Result of
    arSide:
      begin
        A.W := EnsureRange(Round((R.W - G) * Part), D(MinA), Min(D(MostA), R.W - G - D(MinB)));
        B.X := A.X + A.W + G; B.W := R.X + R.W - B.X;
      end;
    arStack:
      begin
        A.H := EnsureRange(Round((R.H - G) * Part), D(HighA), R.H - G - D(HighB));
        B.Y := A.Y + A.H + G; B.H := R.Y + R.H - B.Y;
      end;
  end;
end;

{ Small: the panel that is used, and the name of the other. Upright: one above the other. Wide: side by
  side, and in a very wide window the chosen file has the place that the names do not need }
procedure TApp.DrawPanels;
var
  Y, H_, W_, G, I: Integer;
  R, Q: TRect;
begin
  DrawTop;
  Y := D(44);
  G := D(8);
  H_ := C.H - Y - D(82);
  R := RectOf(D(12), Y, C.W - D(24), H_);
  RoomThird := (C.W >= D(1700)) and (C.W * 100 > C.H * 125);
  Third := RoomThird and not NoThird;
  if Third then
  begin
    { the line for commands and the keys share one line }
    R.H := C.H - Y - D(52);
    W_ := EnsureRange(Round(C.W * 0.29), D(540), D(780));
    for I := 0 to 1 do PanR[I] := RectOf(R.X + I * (W_ + G), Y, W_, R.H);
    Laid := arSide;
    DrawPanel(0, PanR[0]);
    DrawPanel(1, PanR[1]);
    I := PanR[1].X + W_ + G;
    DrawPreview(RectOf(I, Y, R.X + R.W - I, R.H));
    BarL := C.W - D(12) - Min(C.W - D(500), D(1320));
    DrawShell(C.H - D(42), BarL - D(12));
    DrawBar;
    BarL := 0;
    Exit;
  end;
  Laid := Share(R, 330, 330, 230, 230, 4000, 0.5, PanR[0], PanR[1]);
  { the list must stay in sight when it says what is shown }
  if (Laid = arOne) and Preview then
  begin
    Laid := arSide;
    PanR[0].W := (R.W - G) div 2;
    PanR[1].X := R.X + PanR[0].W + G; PanR[1].W := R.X + R.W - PanR[1].X;
  end;
  if Laid = arOne then
  begin
    PanR[1 - Act].W := 0;
    DrawPanel(Act, PanR[Act]);
    { its line is that for commands, as long as nothing is said there }
    if (Msg <> '') and (MsgBad or (NowMs - MsgAt < 5000) or Headless) or (Mu <> nil) or (Sh <> nil) then begin DrawShell(Y + H_ + D(5)); DrawBar; Exit end;
    Q := RectOf(R.X, R.Y + R.H + D(5), R.W, D(30));
    C.Round(Q.X, Q.Y, Q.W, Q.H, R_(8), T.PanelOff);
    if Hot(Q) then C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Dim) else C.Frame(Q.X, Q.Y, Q.W, Q.H, R_(8), S, T.Line);
    C.Icon(icFolder, Q.X + D(10), Q.Y + D(7), D(16), T.Dim);
    W_ := Cap(Q.X + Q.W - D(8), Q.Y + D(20), 'Tab', T.Dim, True);
    Txt(faSans, fs, Q.X + D(34), Q.Y + D(20), FitText(faSans, fs * S, P[1 - Act].Path, Q.W - W_ - D(56), fitMiddle), T.Dim);
    Hit(Q, hkPanel, 1 - Act, 0);
    DrawBar;
    Exit;
  end
  else begin
    if Preview and (Act = 1) then DrawPreview(PanR[0]) else DrawPanel(0, PanR[0]);
    if Preview and (Act = 0) then DrawPreview(PanR[1]) else DrawPanel(1, PanR[1]);
  end;
  DrawShell(Y + H_ + D(5));
  DrawBar;
end;

procedure TApp.Repaint;
begin
  Draw;
  C.Full;
  Win.Present(C);
  C.View(PaneR);
  Dirty := False;
end;

{ ---- commands ------------------------------------------------------------- }

function TApp.Checked(Cm: TCmd): Boolean;
begin
  case Cm of
    cmHidden: Result := Hidden;
    cmPreview: Result := PvOn;
    cmFilter: Result := P[Act].Filter <> '';
    cmSortName: Result := P[Act].Sort = soName;
    cmSortExt: Result := P[Act].Sort = soExt;
    cmSortSize: Result := P[Act].Sort = soSize;
    cmSortTime: Result := P[Act].Sort = soTime;
  else Result := False;
  end;
end;

function TApp.Enabled(Cm: TCmd): Boolean;
var
  E: PEntry;
  F: AnsiString;
begin
  E := P[Act].Now_;
  case Cm of
    cmView, cmEdit: Result := (E <> nil) and not E^.IsDir;
    cmTags, cmMeta, cmMailTo: Result := P[Act].Selection <> nil;
    cmUnpack, cmTestArc: Result := (E <> nil) and not E^.IsDir and IsArchive(E^.Name) and not InSpot(P[Act].Path) and SpotsHere or SpotDir(P[Act].Path) and not IsRemote(P[Act].Path);
    cmConnect: Result := SpotsHere;
    cmPack, cmPackLock: Result := (P[Act].Selection <> nil) and SpotsHere;
    cmCopy, cmMove, cmDelete, cmTrashNow, cmRenameAll, cmClipCopy, cmClipCut: Result := P[Act].Selection <> nil;
    cmRename: Result := (E <> nil) and (E^.Kind <> kUp) or (P[Act].Marked > 1);
    cmDuplicate: Result := (E <> nil) and (E^.Kind <> kUp);
    cmClipPaste: Result := ClipFiles <> nil;
    cmBack: Result := P[Act].HistAt > 0;
    cmForward: Result := P[Act].HistAt < High(P[Act].Hist);
    cmOutput: Result := ShCmd <> '';
    cmPdfJoin:
      begin
        Result := False;
        for F in P[Act].Selection do if IsPdfPart(F) then Result := True;
      end;
  else Result := True;
  end;
end;

procedure TApp.SetTheme(N: Integer);
begin
  ThemeNo := (N + Length(Themes)) mod Length(Themes);
  T := Themes[ThemeNo];
  Win.SetChrome(T.Bg, T.Text, T.Dark);
  Dirty := True;
end;

procedure TApp.Exec(Cm: TCmd);
var
  E: PEntry;
  Sel: TStrings_;
  Tp: TPanel;
  I: Integer;
  F: AnsiString;

  procedure SetSort(So: TSort);
  begin
    { asking for the current order again reverses it }
    if P[Act].Sort = So then P[Act].Desc := not P[Act].Desc
    else begin P[Act].Sort := So; P[Act].Desc := False end;
    if E <> nil then Rebuild(Act, E^.Name);
  end;

begin
  Ov := ovNone;
  Dirty := True;
  E := P[Act].Now_;
  if not Enabled(Cm) then
  begin
    case Cm of
      cmView, cmEdit: Say('Choose a file first', True);
      cmClipPaste: Say('Copy or cut files first', True);
      cmOutput: Say('No command has been run yet', True);
      cmBack, cmForward: ;
      cmUnpack, cmTestArc: Say('Choose an archive first', True);
      cmPdfJoin: Say('Mark PDF documents or JPEG and PNG pictures first', True);
    else Say('Choose a file or folder first', True);
    end;
    Exit;
  end;
  if NotAway(Cm) then Exit;
  F := '';
  if (E <> nil) and (E^.Kind <> kUp) then F := JoinPath(P[Act].Path, E^.Name);
  Sel := P[Act].Selection;
  case Cm of
    cmHelp: begin Ov := ovHelp; HelpTop := 0 end;
    cmMenu: begin Ov := ovMenu; MenuNo := 0; ItemNo := 0; MenuX := -1 end;
    cmPalette: begin Ov := ovPalette; InputSet(Inp, ''); FillPalette end;
    cmQuit: AskQuit;
    cmOpen: OpenCur;
    cmView, cmEdit: OpenFile(F, Cm);
    cmPack: AskPack(False);
    cmPackLock: AskPack(True);
    cmUnpack: AskUnpack(F);
    cmTestArc: if SpotDir(P[Act].Path) then RunJob(TSpotJob.Test(P[Act].Path), '', '') else RunJob(TSpotJob.Test(F), '', '');
    cmConnect: Ask(prConnect, 'Connect to another computer', 'user@computer, or a name from the settings of SSH', 'Connect', '');
    cmPdfJoin: PdfJoin(Sel);
    cmPreview: begin if RoomThird then begin NoThird := not NoThird; Preview := False end else Preview := not Preview; PvPath := '' end;

    cmCopy: Ask(prCopy, 'Copy ' + Describe(Sel), 'To folder', 'Copy', P[1 - Act].Path);
    cmMove: Ask(prMove, 'Move ' + Describe(Sel), 'To folder', 'Move', P[1 - Act].Path);
    cmRename: if P[Act].Marked > 1 then OpenNaming(Sel) else Ask(prRename, 'Rename', 'New name', 'Rename', E^.Name, True);
    cmRenameAll: OpenNaming(Sel);
    cmUndo: AskUndo;
    cmDuplicate: Ask(prDuplicate, 'Duplicate ' + E^.Name, 'Name of the copy', 'Duplicate',
                     NameOf(FreeName(F)), True);
    cmMkDir: Ask(prMkDir, 'New folder', 'Name', 'Create', '');
    cmNewFile: Ask(prNewFile, 'New file', 'Name', 'Create', '');
    cmDelete:
      { there is no trash }
      if SpotDir(P[Act].Path) then Exec(cmTrashNow) else
      Confirm(cfTrash, 'Move ' + Describe(Sel) + ' to the trash?', Sel, ['Move to trash', 'Cancel'], False);
    cmTrashNow:
      Confirm(cfDelete, 'Delete ' + Describe(Sel) + ' permanently?', Sel, ['Delete', 'Cancel'], True);

    cmClipCopy, cmClipCut:
      begin
        ClipFiles := Sel; ClipCut := Cm = cmClipCut;
        F := '';
        for I := 0 to High(Sel) do begin if I > 0 then F := F + LineEnding; F := F + Sel[I] end;
        ClipPut(F);
        if ClipCut then Say('Cut ' + Describe(Sel) + '. Paste to move.')
        else Say('Copied ' + Describe(Sel) + '. Paste to place a copy.');
      end;
    cmClipPaste:
      if ClipCut then begin Sel := ClipFiles; ClipFiles := nil; StartJob(jkMove, Sel, P[Act].Path, '') end
      else StartJob(jkCopy, ClipFiles, P[Act].Path, '');
    cmCopyPath:
      begin
        if F = '' then F := P[Act].Path;
        ClipPut(F);
        Say('Copied the path ' + F);
      end;

    cmMark:
      if E <> nil then
      begin
        if E^.Kind <> kUp then E^.Marked := not E^.Marked;
        if P[Act].Cur < High(P[Act].V) then Inc(P[Act].Cur);
        Reveal(Act);
      end;
    cmMarkAll, cmMarkNone, cmMarkInvert:
      for I := 0 to High(P[Act].V) do
        with P[Act].At(I)^ do
          if Kind <> kUp then
            case Cm of
              cmMarkAll: Marked := True;
              cmMarkNone: Marked := False;
            else Marked := not Marked;
            end;
    cmMarkMask: Ask(prMark, 'Mark by pattern', 'Pattern, for example *.txt;*.md', 'Mark', '*');
    cmUnmarkMask: Ask(prUnmark, 'Unmark by pattern', 'Pattern, for example *.txt;*.md', 'Unmark', '*');
    cmCompare: Compare;
    cmDirSize: Measure;

    cmSwitch: Act := 1 - Act;
    cmUp: GoUp;
    cmBack: HistGo(-1);
    cmForward: HistGo(1);
    cmRoot:
      begin
        F := P[Act].Path;
        while ParentOf(F) <> '' do F := ParentOf(F);
        Load(Act, F, '');
      end;
    cmHome: Load(Act, HomeDir, '');
    cmPlacesL: OpenPlaces(0);
    cmPlacesR: OpenPlaces(1);
    cmGoto: Ask(prGoto, 'Go to folder', 'Path', 'Go', P[Act].Path);
    cmBookmark:
      begin
        for I := 0 to High(Marks) do
          if SameName(Marks[I], P[Act].Path) then
          begin
            Delete(Marks, I, 1);
            Say('Removed the bookmark for ' + P[Act].Path);
            Exit;
          end;
        Push(Marks, P[Act].Path);
        Say('Bookmarked ' + P[Act].Path);
      end;
    cmSwap: begin Tp := P[0]; P[0] := P[1]; P[1] := Tp; Act := 1 - Act end;
    cmMirror: Load(1 - Act, P[Act].Path, '');

    cmFind:
      begin
        Ov := ovFind;
        InputSet(Inp, '');
        FindStop; Found := nil; FindMask := '';
        FindRoot := P[Act].Path;
        List := 0; ListTop := 0;
      end;
    cmTags: OpenTags(Sel);
    cmByTag: OpenByTag;
    cmMeta: OpenMeta(Sel);
    cmWeb: if (E <> nil) and E^.IsDir then OpenWeb('') else OpenWeb(F);
    cmMail: OpenMail;
    cmDay: OpenDay;
    cmSeek: OpenSeek;
    cmDiff: CompareFiles;
    cmOwn: OpenOwn;
    cmGit: OpenGit(GitPlace, 0, '');
    cmGitFile:
      if (Screen in [scView, scEdit]) and (Doc <> nil) then OpenGit(ParentOf(Doc.Path), 1, Doc.Path)
      else if (P[Act].Now_ <> nil) and (P[Act].Now_^.Kind <> kUp) then OpenGit(P[Act].Path, 1, JoinPath(P[Act].Path, P[Act].Now_^.Name))
      else OpenGit(P[Act].Path, 1, P[Act].Path);
    cmClone: Ask(prGitClone, 'Copy a repository from a server', 'Its address, https://... or git@... It gets a folder of its own here', 'Copy', '');
    cmMusic: if not GoKind([scMusic]) then begin GoHome; if Mu <> nil then ShowMusic else OpenMusic('') end;
    cmMusPlay: if Mu <> nil then Mu.Toggle else begin GoHome; OpenMusic('') end;
    cmMusNext: if Mu <> nil then MsStep(1) else Say('No music is playing');
    cmMailTo: MailFiles(Sel);
    cmShell: Ask(prShell, 'Run a command', P[Act].Path, 'Run', '');
    cmOutput: if not GoKind([scOutput]) then Screen := scOutput;
    cmRefresh: begin for I := 0 to 1 do SpotForget(P[I].Path); Refresh; Say('Refreshed') end;

    cmBrief: P[Act].Brief := not P[Act].Brief;
    cmHidden:
      begin
        Hidden := not Hidden;
        for I := 0 to 1 do
          if P[I].Now_ <> nil then Rebuild(I, P[I].Now_^.Name) else Rebuild(I, '');
        if Hidden then Say('Showing hidden files') else Say('Hidden files are hidden');
      end;
    cmFilter: Ask(prFilter, 'Show only matching files', 'Pattern. Leave empty to show everything.', 'Show', P[Act].Filter);
    cmSortName: SetSort(soName);
    cmSortExt: SetSort(soExt);
    cmSortSize: SetSort(soSize);
    cmSortTime: SetSort(soTime);
    cmTheme: begin SetTheme(ThemeNo + 1); Say('Theme: ' + T.Title) end;
    cmBigger: if Zoom < 2.4 then Zoom := Zoom + 0.1;
    cmSmaller: if Zoom > 0.75 then Zoom := Zoom - 0.1;
    cmNormalSize: Zoom := 1;
    cmPages: OpenPages;
    cmNextPage: StepPage(1);
    cmPrevPage: StepPage(-1);
    cmBeside: ToggleBeside;
    cmTerm: ToggleTerm;
    cmNewTerm: OpenTerm('');
  end;
  if Cm in [cmMark, cmMarkAll, cmMarkNone, cmMarkInvert, cmSwitch] then Msg := '';
end;

{ ---- input ------------------------------------------------------------------ }

function TApp.PanelKey(K: Word; M: Byte): Boolean;
var
  Cm: TCmd;
  N, Step: Integer;

  procedure Go(I: Integer);
  begin
    if I > High(P[Act].V) then I := High(P[Act].V);
    if I < 0 then I := 0;
    P[Act].Cur := I;
    Reveal(Act);
  end;

  { Shift with a movement key marks what the cursor passes over }
  procedure Sweep(ToI: Integer);
  var
    A, B, J: Integer;
  begin
    A := P[Act].Cur;
    Go(ToI);
    B := P[Act].Cur;
    if A > B then begin J := A; A := B; B := J end;
    for J := A to B do
      if P[Act].At(J)^.Kind <> kUp then P[Act].At(J)^.Marked := True;
  end;

begin
  Result := True;
  N := Length(P[Act].V);
  Step := P[Act].Rows * P[Act].Cols;
  if P[Act].Quick <> '' then
    case K of
      kkEsc: begin P[Act].Quick := ''; Exit end;
      kkBack:
        begin
          SetLength(P[Act].Quick, PrevCh(P[Act].Quick, Length(P[Act].Quick)));
          QuickTo(1, True);
          Exit;
        end;
      kkUp: if M = 0 then begin QuickTo(-1, False); Exit end;
      kkDown, kkTab: if M = 0 then begin QuickTo(1, False); Exit end;
      kkSpace: if M = 0 then Exit(False);
    end;
  if (M and not kmShift = 0) and (N > 0) then
  begin
    Step := Step - 1;
    if Step < 1 then Step := 1;
    case K of
      kkUp: N := P[Act].Cur - 1;
      kkDown: N := P[Act].Cur + 1;
      kkPgUp: N := P[Act].Cur - Step;
      kkPgDn: N := P[Act].Cur + Step;
      kkHome: N := 0;
      kkEnd: N := MaxInt;
      kkLeft: if P[Act].Brief then N := P[Act].Cur - P[Act].Rows else begin GoUp; Exit end;
      kkRight:
        if P[Act].Brief then N := P[Act].Cur + P[Act].Rows
        else begin if P[Act].Now_^.IsDir and (P[Act].Now_^.Kind <> kUp) then OpenCur; Exit end;
    else N := -MaxInt;
    end;
    if N <> -MaxInt then
    begin
      P[Act].Quick := '';
      if M = kmShift then Sweep(N) else Go(N);
      Exit;
    end;
  end;
  if K = kkEsc then
  begin
    if Msg <> '' then Msg := ''
    else if P[Act].Filter <> '' then begin P[Act].Filter := ''; Rebuild(Act, '') end;
    Exit;
  end;
  if M = kmAlt then
    for N := 0 to High(Menus) do
      if K = Ord(UpCase(Menus[N].Title[1])) then
      begin
        Exec(cmMenu);
        MenuNo := N;
        Exit;
      end;
  Cm := FindCmd(K, M);
  Result := Cm <> cmNone;
  if Result then Exec(Cm);
end;

function TApp.Key(K: Word; M: Byte): Boolean;
var
  Cm: TCmd;
begin
  Dirty := True;
  if Ov <> ovNone then Exit(OverlayKey(K, M));
  if MsgBad and (Screen = scPanels) and (K <> kkEsc) then begin Msg := ''; MsgBad := False end;
  { going to what else is open, and the letters and songs of F11, work on every page }
  Cm := FindCmd(K, M);
  { a program in a terminal gets everything but these, and what makes the letters larger }
  if Screen = scTerm then
  begin
    if (Cm in [cmPages, cmNextPage, cmPrevPage, cmBeside, cmTerm, cmNewTerm]) and (K <> kkPgUp) and (K <> kkPgDn) or
       (Cm in [cmBigger, cmSmaller, cmNormalSize]) then begin Exec(Cm); Exit(True) end;
    Exit(TermKey(K, M));
  end;
  { a reminder lies over everything }
  if (K = kkEsc) and (Agd <> nil) and (Agd.Rings <> nil) then begin Agd.Rings := nil; Exit(True) end;
  if (Cm in [cmPages, cmNextPage, cmPrevPage, cmBeside, cmTerm, cmNewTerm]) or
     (Screen = scEdit) and (Cm in [cmDiff, cmOwn]) or
     (Screen <> scPanels) and (Cm in [cmMail, cmDay, cmMusic, cmMusPlay, cmMusNext, cmSeek, cmGit, cmGitFile]) and ((Cm <> cmSeek) or not (Screen in [scView, scEdit, scWrite, scWeb, scMail, scPdf, scSheet]) or (K = Ord('F'))) then begin Exec(Cm); Exit(True) end;
  if (Screen <> scPanels) and (K = Ord('W')) and (M = kmCtrl) then begin ClosePage; Exit(True) end;
  { closing one page after the other must not end the program by one key too many }
  if (Cm = cmQuit) and (K = Ord('W')) and (Length(Pages) > 1) then begin Say('More is open: ' + CmdKey(cmPages) + ' shows it. ' + CmdKey(cmQuit) + ' quits.'); Exit(True) end;
  { help, size and theme work on every screen }
  if (Screen <> scPanels) and (K = kkF1) and (M = 0) then begin Exec(cmHelp); Exit(True) end;
  { on a page of a PDF it is the page that gets bigger, and so with a picture }
  if (Screen <> scPanels) and (FindCmd(K, M) in [cmBigger, cmSmaller, cmNormalSize, cmTheme]) and
     (not (Screen in [scPdf, scPics]) or ((Screen = scPdf) and PdOver) or (FindCmd(K, M) = cmTheme)) then
  begin Exec(FindCmd(K, M)); Exit(True) end;
  case Screen of
    scView: Result := ViewKey(K, M);
    scEdit: Result := EditKey(K, M);
    scOutput: Result := OutputKey(K, M);
    scWeb: Result := WebKey(K, M);
    scMail: Result := MailKey(K, M);
    scPdf: Result := PdKey(K, M);
    scSheet: Result := GdKey(K, M);
    scPics: Result := PxKey(K, M);
    scMusic: Result := MsKey(K, M);
    scDay: Result := DayKey(K, M);
    scSeek: Result := SeekKey(K, M);
    scDiff: Result := CompareKey(K, M);
    scGit: Result := GitKey(K, M);
    scWrite: begin Result := WriteKey(K, M); if (Screen = scWrite) and (DrAt = DrText) and (K = kkEnter) then VLeft := 0 end;
  else Result := PanelKey(K, M);
  end;
  if not Result then Result := OwnByKey(K, M);
end;

procedure TApp.Typed(const Str: AnsiString);
begin
  Dirty := True;
  case Ov of
    ovNone: ;
    ovPalette: begin InputInsert(Inp, Str); FillPalette; Exit end;
    ovPrompt: begin InputInsert(Inp, Str); PrErr := ''; Exit end;
    ovFind: begin InputInsert(Inp, Str); Exit end;
    ovTags: begin InputInsert(Inp, Str); PrErr := ''; ListTop := 0; FillTags(''); Exit end;
    ovByTag: begin InputInsert(Inp, Str); PrErr := ''; TgShow := False; FillSug; Exit end;
    ovHeads: if HeadsFind then begin InputInsert(Inp, Str); FillHeads; Exit end;
    ovMeta: begin InputInsert(Inp, Str); List := 0; ListTop := 0; FillMeta; Exit end;
    ovNaming: begin if NmAt <= High(NmIn) then begin InputInsert(NmIn[NmAt], Str); FillNaming end; Exit end;
    ovDay: begin if (DyAt <= High(DyIn)) and (Agd.Form.F[DyAt].Names = nil) and not Agd.FormWait then begin InputInsert(DyIn[DyAt], Str); Agd.FormErr := '' end; Exit end;
    ovCommit: begin CmErr := ''; if CmAt = 1 then CmDoc.Insert_(Str, True) else if CmAt = 0 then InputInsert(CmIn, Str); Exit end;
    ovLsp: begin InputInsert(Inp, Str); LspFill; Exit end;
    ovOwn: begin InputInsert(Inp, Str); OwnFill; Exit end;
    ovAccount:
      begin
        if AfAt <= High(AfIn) then begin InputInsert(AfIn[AfAt], Str); AfErr := ''; AccountGuess end;
        Exit;
      end;
  else
    OverlayKey(Ord(UpCase(Str[1])), 0);
    Exit;
  end;
  if Screen = scPics then
  begin
    { as in a terminal, which has no Ctrl+= }
    if Pict.Ready and (Pict.Work = paLook) then
      case Str of
        '+', '=': Pict.Bigger(1.25);
        '-': Pict.Bigger(0.8);
        '0': Pict.Fit := True;
        '1': Pict.Actual;
      end;
    Exit;
  end;
  if Screen = scMusic then
  begin
    case Str of
      '+', '=': MsLouder(5);
      '-': MsLouder(-5);
    end;
    Exit;
  end;
  if Screen = scDay then DayTyped(Str)
  else if Screen = scSeek then SeekTyped(Str)
  else if Screen = scGit then GitTyped(Str)
  else if Screen = scDiff then
  else if Screen = scTerm then TermTyped(Str)
  else if Screen = scEdit then begin Doc.Insert_(Str, True); LspAfter(Str) end
  else if Screen = scWrite then
  begin
    if DrBusy then Exit;
    { what is typed at the files belongs to the text }
    if DrAt = DrFiles then DrAt := DrText;
    DrErr := '';
    if DrAt = DrText then begin Doc.Insert_(Str, True); Doc.WrapTyped(WriteCols) end
    else begin InputInsert(DrIn[DrAt], Str); DrTouched := True; Doc.Touch end;
  end
  else if (Screen = scPdf) and PdOver and PdReady then
    { a small keyboard has no other + and - }
    case Str of
      '+': PagesKey(kkPlus, 0);
      '-': PagesKey(kkMinus, 0);
      '*': PagesKey(kkStar, 0);
    end
  else if Screen = scPanels then
  begin
    Msg := '';
    P[Act].Quick := P[Act].Quick + Str;
    QuickTo(1, True);
  end;
end;

procedure TApp.Click(const E: TEvent);
var
  I, J: Integer;
  H: THit;
  Pth: AnsiString;
begin
  Dirty := True;
  if (E.Button = 1) and MsgBad then begin Msg := ''; MsgBad := False end;
  for I := NHits - 1 downto 0 do
    if InRect(Hits[I].R, E.X, E.Y) then
    begin
      H := Hits[I];
      if (Screen = scDay) and (Ov = ovNone) and (H.Kind in [hkSide, hkRow, hkMail, hkFile]) then begin DayPress(H, E); Exit end;
      if (Screen = scSeek) and (Ov = ovNone) and (H.Kind in [hkSide, hkMail, hkField]) then begin SeekPress(H, E); Exit end;
      if (Screen = scDiff) and (Ov = ovNone) and (H.Kind in [hkSide, hkMail, hkRow]) then begin ComparePress(H, E); Exit end;
      if (Screen = scGit) and (Ov = ovNone) and (H.Kind in [hkSide, hkMail, hkFile]) then begin GitPress(H, E); Exit end;
      if (Screen = scEdit) and (Ov = ovNone) and (H.Kind = hkMail) then begin LsSel := H.A; LspPick; Exit end;
      if (Ov = ovCommit) and (H.Kind = hkField) then begin CmAt := H.A; Btn := 0; if CmAt = 2 then CommitAmend; Exit end;
      case H.Kind of
        hkCmd: Exec(TCmd(H.A));
        hkKey: Key(H.A, H.B);
        hkMenu: begin Ov := ovMenu; MenuX := -1; MenuNo := H.A; ItemNo := 0 end;
        hkItem: Exec(Menus[MenuNo].Items[H.A]);
        hkButton: begin Btn := H.A; Key(kkEnter, 0) end;
        hkList, hkPlace: begin List := H.A; Key(kkEnter, 0) end;
        hkOutside: Key(kkEsc, 0);
        hkPanel: Act := H.A;
        hkSort: begin Act := H.A; Exec(TCmd(Ord(cmSortName) + H.B)) end;
        hkCrumb:
          begin
            Act := H.A;
            Pth := P[Act].Path;
            for J := 1 to H.B do Pth := UpOf(Pth);
            Load(Act, Pth, '');
          end;
        hkRow:
          if Screen = scPdf then
          begin
            PdCur := H.B;
            if E.Mods and kmCtrl <> 0 then PdMark[PdCur] := not PdMark[PdCur]
            else if E.Clicks = 2 then PdKey(kkEnter, 0);
          end
          else begin
            Act := H.A;
            P[Act].Quick := '';
            P[Act].Cur := H.B;
            if E.Button = 2 then
            begin Ov := ovMenu; MenuNo := 0; ItemNo := 0; MenuX := E.X; MenuY := E.Y end
            else if (E.Mods and kmCtrl <> 0) and (P[Act].Now_^.Kind <> kUp) then
              P[Act].Now_^.Marked := not P[Act].Now_^.Marked
            else if E.Clicks = 2 then OpenCur;
          end;
        hkLink: if Screen = scPdf then begin PdLkPage := H.A; PdLkAt := H.B; PdFollow end else if Screen = scMail then begin MlSide := 1; MlSel := H.A; MailFollow end else begin WbSel := H.A; WebFollow end;
        hkSide: if Screen in [scMusic, scPanels] then MsSlide(H.A, E.X) else if Screen = scPics then PxSlide(H.A, E.X) else if Screen = scSheet then begin Bk.ToSheet(H.A); GdMoved := True end else if (H.A = 0) or Ml.HasMsg then MlSide := H.A;
        hkMail:
          if Screen = scMusic then begin MsCur := H.A; if E.Clicks = 2 then Mu.Play(MsCur) end
          else begin
            MlSide := 0;
            MailTo(H.A);
            if E.Mods and kmCtrl <> 0 then Ml.Rows[H.A].Marked := not Ml.Rows[H.A].Marked else MailKey(kkEnter, 0);
          end;
        hkFile:
          if Screen = scWrite then begin DrAt := DrFiles; DrFile := H.A end
          else Ml.SaveFiles(Ml.Msg.Id, Ml.Msg.Files[H.A].Id, P[Act].Path);
        hkField: if Ov = ovAccount then begin AfAt := H.A; Btn := 0 end else if Ov = ovNaming then begin NmAt := H.A; Btn := 0 end
          else if Ov = ovDay then
          begin
            DyAt := H.A; Btn := 0;
            if H.B = 1 then if (E.X > H.R.X + H.R.W - D(52)) and (E.X < H.R.X + H.R.W - D(29)) then DayPick(H.A, -1) else DayPick(H.A, 1);
          end
          else DrAt := H.A;
        hkText: if Screen = scTerm then begin if Ov = ovNone then TermPress(E) end
          else if Screen = scPics then begin if Ov = ovNone then PxPress(E.X, E.Y, E.Clicks) end
          else if (Screen = scPdf) and (Ov = ovNone) then PdPress(E.X, E.Y, E.Clicks)
          else if Screen = scSheet then begin if Ov = ovNone then begin GdPress(E.X, E.Y, E.Mods and kmShift <> 0); if (E.Clicks = 2) and (Bk.Info.Link <> '') then GdFollow end end
          else begin if (Screen = scWrite) and (Ov = ovNone) then DrAt := DrText; ClickText(E.X, E.Y, E.Mods and kmShift <> 0) end;
      end;
      Exit;
    end;
end;

procedure TApp.Wheel(const E: TEvent);
var
  I, N, Mx_: Integer;
begin
  Dirty := True;
  N := -E.Delta;
  if (Screen = scTerm) and (Ov = ovNone) and (E.Mods and kmCtrl = 0) then begin TermWheel(E); Exit end;
  if (Screen = scPics) and (Ov = ovNone) then begin PxWheel(N, E.Mods and kmCtrl <> 0); Exit end;
  if (Screen = scMusic) and (Ov = ovNone) and (E.Mods and kmCtrl = 0) then begin MsWheel(N); Exit end;
  if E.Mods and kmCtrl <> 0 then
  begin
    if (Screen = scPdf) and (Ov = ovNone) and PdReady and not PdOver then begin if N < 0 then PdBigger(1.15) else PdBigger(1 / 1.15) end
    else if N < 0 then Exec(cmBigger) else Exec(cmSmaller);
    Exit;
  end;
  if Ov <> ovNone then
  begin
    if Ov = ovHelp then begin Inc(HelpTop, N); if HelpTop < 0 then HelpTop := 0 end
    else for I := 1 to Abs(N) div 3 + 1 do if N > 0 then OverlayKey(kkDown, 0) else OverlayKey(kkUp, 0);
    Exit;
  end;
  if Screen = scWeb then begin WebScroll(N); Exit end;
  if Screen = scDay then begin DayWheel(N); Exit end;
  if Screen = scSeek then begin Sk.Step(N); Exit end;
  if Screen = scDiff then begin Cmr.Top := Max(Min(Cmr.Top + N, Length(Cmr.Rows) - CpRows), 0); Cmr.GoRow(Max(Min(Cmr.Cur, Cmr.Top + CpRows - 1), Cmr.Top)); Exit end;
  if Screen = scGit then begin GitWheel(N); Exit end;
  if Screen = scSheet then begin GdWheel(N, E.Mods and kmShift <> 0); Exit end;
  if Screen = scPdf then
  begin
    if not PdReady then Exit;
    if not PdOver then if E.Mods and kmShift <> 0 then PdScroll(0, N * D(24)) else PdScroll(N * D(24), 0)
    else if N > 0 then PagesKey(kkDown, 0) else PagesKey(kkUp, 0);
    Exit;
  end;
  if Screen = scMail then
  begin
    { what is under the mouse }
    for I := NHits - 1 downto 0 do
      if (Hits[I].Kind = hkSide) and InRect(Hits[I].R, E.X, E.Y) then
        if Hits[I].A = 1 then MailScroll(N) else if Ml.Rows <> nil then MailTo(MlCur + N);
    Exit;
  end;
  if Screen <> scPanels then begin ScrollText(N); Exit end;
  for I := NHits - 1 downto 0 do
    if (Hits[I].Kind = hkPanel) and InRect(Hits[I].R, E.X, E.Y) then
      with P[Hits[I].A] do
      begin
        { several columns go by whole ones, so that every name stays in its line }
        if Cols > 1 then N := Sign(N) * Rows;
        Mx_ := Length(V) - Rows * Cols;
        if Mx_ < 0 then Mx_ := 0;
        Top := Top + N;
        if Top > Mx_ then Top := Mx_;
        if Top < 0 then Top := 0;
        { the cursor stays in view, so the keyboard continues from here }
        if Cur < Top + 2 then Cur := Top + 2;
        if Cur > Top + Rows * Cols - 3 then Cur := Top + Rows * Cols - 3;
        if Cur > High(V) then Cur := High(V);
        if (Top = 0) and (Cur < 0) then Cur := 0;
        Exit;
      end;
end;

var
  Swallow: Boolean = False;    { the key just handled also types a character }

procedure TApp.Handle(const E: TEvent);
begin
  case E.Kind of
    evKey:
      begin
        Swallow := False;
        if E.Key = 0 then Exit;    { no key for a command, but what it types is not the last one's }
        AltTap := False; MouseUsed := False;
        Mods := E.Mods;
        { AltGr arrives as Ctrl+Alt and only composes characters, unless the user gave such a key to a command }
        if E.Mods and (kmCtrl or kmAlt) <> (kmCtrl or kmAlt) then Swallow := Key(E.Key, E.Mods)
        else if Ov = ovNone then Swallow := OwnByKey(E.Key, E.Mods);
      end;
    evText: begin if not Swallow then Typed(E.Text); Swallow := False end;
    evMods:
      begin
        if (E.Mods <> Mods) then Dirty := True;
        if (E.Mods = 0) and AltTap and (Mods = kmAlt) then
          if (Screen = scPanels) and (Ov = ovNone) then Exec(cmMenu)
          else if Ov = ovMenu then Ov := ovNone;
        AltTap := (E.Mods = kmAlt) and (Mods = 0);
        Mods := E.Mods;
      end;
    evDown: begin AltTap := False; MouseUsed := True; MX := E.X; MY := E.Y; MsDrag := -1; GdDrag := InRect(GdArea, E.X, E.Y); Click(E) end;
    evMove:
      begin
        MouseUsed := True; MX := E.X; MY := E.Y; Dirty := True;
        if (Screen = scTerm) and (Ov = ovNone) then TermMove(E);
        if (E.Button = 1) and (Screen in [scEdit, scWrite]) and (Ov = ovNone) then ClickText(E.X, E.Y, True);
        if (Screen = scSheet) and (Ov = ovNone) and (E.Button = 1) and GdDrag then GdPress(E.X, E.Y, True);
        if (Screen = scMusic) and (Ov = ovNone) and (E.Button = 1) and (MsDrag in [0, 1]) then MsSlide(MsDrag, E.X);
        if (Screen = scPics) and (Ov = ovNone) and (E.Button = 1) and Pict.Ready then PxDragTo(E.X, E.Y);
        if (Screen = scPdf) and (Ov = ovNone) and PdReady and not PdOver then if E.Button = 1 then PdDragTo(E.X, E.Y) else PdDrag := False;
      end;
    evUp: if (Screen = scTerm) and (Ov = ovNone) then TermUp(E);
    evWheel: Wheel(E);
    evSize, evPaint: Dirty := True;
    evFocus:
      begin
        AltTap := False; Mods := 0; Dirty := True;
        { other programs may have changed the folders meanwhile }
        if (E.Key = 1) and ((Screen = scPanels) or Beside) and (Ov = ovNone) then Refresh;
        if (E.Key = 1) and (Ov = ovNone) then PageBack;
      end;
    evClose: AskQuit;
  end;
end;

{ ---- settings ---------------------------------------------------------------- }

procedure TApp.LoadCfg;
var
  Raw: RawByteString;
  L, K, V: AnsiString;
  I, J, Cd: Integer;
  F: Double;
begin
  MsLoud := 100;
  { a file next to the program makes the whole installation portable }
  CfgFile := JoinPath(ParentOf(ExePath), 'dn-gui.ini');
  if not Exists(CfgFile) then CfgFile := JoinPath(ConfigDir, 'gui.ini');
  if CfgWant <> '' then CfgFile := CfgWant;
  if Persist then SafeDir := JoinPath(ParentOf(CfgFile), 'dn-unsaved');
  if not Persist or not LoadBytes(CfgFile, 1024 * 1024, Raw) then Exit;
  while Raw <> '' do
  begin
    I := Pos(#10, Raw);
    if I = 0 then I := Length(Raw) + 1;
    L := Trim(Copy(Raw, 1, I - 1));
    System.Delete(Raw, 1, I);
    J := Pos('=', L);
    if J = 0 then Continue;
    K := Copy(L, 1, J - 1); V := Copy(L, J + 1, MaxInt);
    if K = 'theme' then begin if ThemeIndex(V) >= 0 then ThemeNo := ThemeIndex(V) end
    else if K = 'zoom' then
    begin
      Val(V, F, Cd);
      if (Cd = 0) and (F >= 0.7) and (F <= 2.5) then Zoom := F;
    end
    else if K = 'left' then P[0].Path := V
    else if K = 'right' then P[1].Path := V
    else if K = 'active' then Act := Ord(V = '1')
    else if K = 'hidden' then Hidden := V = '1'
    else if K = 'bookmark' then Push(Marks, V)
    else if K = 'mail' then MlWant := V
    else if K = 'darkpaper' then PdDark := V = '1'
    else if K = 'sheetpaper' then GdPaper := V = '1'
    else if K = 'wide' then begin NoThird := Pos('t', V) > 0; NoPair := Pos('p', V) > 0 end
    else if K = 'pictureground' then PxGround := Ord(V = 'white') + 2 * Ord(V = 'black')
    else if K = 'volume' then MsLoud := EnsureRange(StrToIntDef(V, 100), 0, 100)
    else if K = 'musicorder' then MsOrder := TMusOrder(EnsureRange(StrToIntDef(V, 0), 0, Ord(High(TMusOrder))))
    else if K = 'command' then Push(ShHist, V)
    else if K = 'open' then Push(Later, V)
    else if K = 'shell' then ShellWant := V
    else if K = 'front' then LaterFront := StrToIntDef(V, 0)
    else if (Length(K) = 5) and (Copy(K, 1, 4) = 'view') and (K[5] in ['0', '1']) and (Length(V) = 3) and
            (V[1] in ['0'..'3']) then
    begin
      J := Ord(K[5]) - 48;
      P[J].Sort := TSort(Ord(V[1]) - 48); P[J].Desc := V[2] = '1'; P[J].Brief := V[3] = '1';
    end;
  end;
end;

procedure TApp.SaveCfg;
var
  O: RawByteString;
  I, J, N: Integer;
  Z: AnsiString;
  procedure Put(const K, V: AnsiString);
  begin
    O := O + K + '=' + V + LineEnding;
  end;
begin
  if not Persist then Exit;
  O := '';
  Str(Zoom:0:1, Z);
  Put('theme', T.Id); Put('zoom', Z);
  Put('left', ShownPath(P[0].Path)); Put('right', ShownPath(P[1].Path)); Put('active', IntToStr(Act));
  Put('hidden', IntToStr(Ord(Hidden)));
  for I := 0 to 1 do
    Put('view' + IntToStr(I), IntToStr(Ord(P[I].Sort)) + IntToStr(Ord(P[I].Desc)) + IntToStr(Ord(P[I].Brief)));
  if MlWant <> '' then Put('mail', MlWant);
  if PdDark then Put('darkpaper', '1');
  if GdPaper then Put('sheetpaper', '1');
  Z := '';
  if NoThird then Z := Z + 't';
  if NoPair then Z := Z + 'p';
  if Z <> '' then Put('wide', Z);
  if PxGround = 1 then Put('pictureground', 'white') else if PxGround = 2 then Put('pictureground', 'black');
  if Mu <> nil then begin MsLoud := Mu.Volume; MsOrder := Mu.Order end;
  if MsLoud <> 100 then Put('volume', IntToStr(MsLoud));
  if ShellWant <> '' then Put('shell', ShellWant);
  if MsOrder <> moOnce then Put('musicorder', IntToStr(Ord(MsOrder)));
  for I := 0 to High(Marks) do Put('bookmark', Marks[I]);
  for I := 0 to High(ShHist) do if I > High(ShHist) - 50 then Put('command', ShHist[I]);
  N := 0; J := 0;
  for I := 1 to High(Pages) do
  begin
    Z := PageNote(I);
    if Z = '' then Continue;
    Inc(N);
    Put('open', Z);
    if I = PgNow then J := N;
  end;
  if J > 0 then Put('front', IntToStr(J));
  if MakeDirs(ParentOf(CfgFile)) then SaveBytes(CfgFile, O);
end;

procedure TApp.MakeIcon;
var
  A: array[0..1] of TCanvas;
  I: Integer;
begin
  for I := 0 to 1 do
  begin
    A[I] := TCanvas.Create;
    A[I].Resize(64, 64);
    if I = 0 then A[I].Fill(0, 0, 64, 64, $FF000000) else A[I].Fill(0, 0, 64, 64, $FFFFFFFF);
    A[I].Round(2, 2, 60, 60, 15, $FF142231);
    A[I].Icon(icCompass, 6, 6, 52, $FFE9B95F);
  end;
  Win.SetIcon(A[0], A[1]);
  A[0].Free; A[1].Free;
end;

{ ---- running ------------------------------------------------------------------ }

procedure TApp.Loop;
var
  E: TEvent;
  Wait: Integer;
  Fade: Boolean;
begin
  while not Quit do
  begin
    if Dirty then Repaint;
    Fade := (Msg <> '') and not MsgBad;
    if Busy then Wait := 4 else if Fade then Wait := 1000 else if KindOpen([scMail]) >= 0 then Wait := 5000 else Wait := -1;
    Wait := Sleepy(Wait);
    if (Mu <> nil) and (Mu.Wait >= 0) and ((Wait < 0) or (Wait > Mu.Wait)) then Wait := Mu.Wait;
    if (MsNew <> nil) and ((Wait < 0) or (Wait > 20)) then Wait := 20;
    if Win.Next(E, Wait) then
      repeat Event(E) until Quit or not Win.Next(E, 0)
    else if Fade and (NowMs - MsgAt >= 5000) then begin Msg := ''; Dirty := True end;
    Tick;
  end;
end;

{ The colours on the screen, as "code=3 word:begin func:Go" }
function CodeDump(Code: TCode; DC: TDoc; Top, Rows_: Integer): AnsiString;
const
  TN: array[TTok] of AnsiString = ('text', 'comment', 'string', 'number', 'word', 'type', 'func', 'prop', 'title');
var
  L, I: Integer;
  Sp: TSpans;
begin
  Result := '';
  if (Code = nil) or not Code.Known then Exit;
  Result := #10'language=' + Code.Language;
  for L := Top to Top + Rows_ - 1 do
    if (L < DC.Count) and Code.Colours(L, Sp) and (Sp <> nil) then
    begin
      Result := Result + #10'code=' + IntToStr(L + 1);
      for I := 0 to High(Sp) do Result := Result + ' ' + TN[Sp[I].T] + ':' + Copy(DC.Lines[L], Sp[I].P, Sp[I].L);
    end;
end;

function TApp.Dump: AnsiString;
const
  SN: array[TScreen] of AnsiString = ('panels', 'view', 'edit', 'output', 'web', 'mail', 'write', 'pdf', 'sheet', 'picture', 'music', 'terminal', 'day', 'search', 'compare', 'git');
  ON_: array[TOverlay] of AnsiString = ('none', 'menu', 'palette', 'prompt', 'confirm', 'places', 'help',
                                        'job', 'ask', 'find', 'errors', 'tags', 'bytag', 'meta', 'boxes', 'account', 'heads', 'pages', 'naming', 'form', 'actions', 'commit', 'code', 'words', 'commands', 'running');
var
  I: Integer;
begin
  Result := 'screen=' + SN[Screen] + #10'overlay=' + ON_[Ov] + #10'active=' + IntToStr(Act) +
            #10'theme=' + T.Id + #10'message=' + Msg + #10'panes=' + IntToStr(1 + Ord(Beside)) +
            #10'panels=' + ArrName[Laid];
  if Third then Result := Result + ' and file';
  for I := 0 to 1 do Result := Result + #10'columns' + IntToStr(I) + '=' + IntToStr(P[I].Cols);
  for I := 0 to High(Pages) do
  begin
    Result := Result + #10'opened=' + PageAt(I).Name_;
    if PageAt(I).Unsaved then Result := Result + ' [changed]';
    if I = PgNow then Result := Result + ' [here]'
    else if Beside and (Pages[I] = Panes[1 - PaneNow]) then Result := Result + ' [beside]';
    if (Ov = ovPages) and (I = List) then Result := Result + ' [chosen]';
  end;
  for I := 0 to 1 do
  begin
    Result := Result + #10'path' + IntToStr(I) + '=' + P[I].Path + #10'marked' + IntToStr(I) + '=' +
      IntToStr(P[I].Marked) + #10'items' + IntToStr(I) + '=' + IntToStr(Length(P[I].V)) +
      #10'cursor' + IntToStr(I) + '=';
    if P[I].Now_ <> nil then Result := Result + P[I].Now_^.Name;
    if P[I].Now_ <> nil then
      Result := Result + #10'tags' + IntToStr(I) + '=' + StringReplace(P[I].Now_^.Tags, #9, ', ', [rfReplaceAll]);
  end;
  if (Ov in [ovPrompt, ovPalette, ovFind, ovTags, ovByTag, ovMeta]) and not ((Ov = ovPrompt) and HiddenIn(PrKind)) then Result := Result + #10'input=' + Inp.Text;
  if (Ov = ovPrompt) then Result := Result + #10'asks=' + PrTitle;
  if Ov = ovConfirm then
  begin
    Result := Result + #10'asks=' + CfTitle;
    for I := 0 to High(CfLines) do Result := Result + #10'detail=' + CfLines[I];
  end;
  if (Ov = ovPrompt) and not HiddenIn(PrKind) then Result := Result + #10'typed=' + Inp.Text;
  if Ov in [ovPrompt, ovTags, ovByTag] then Result := Result + #10'error=' + PrErr;
  if Ov = ovTags then
    for I := 0 to High(TgRows) do
    begin
      Result := Result + #10'tag=' + TgRows[I].Tag_ + ':' + IntToStr(TgRows[I].N);
      if TgRows[I].New then Result := Result + ':new';
      if I = List then Result := Result + ':here';
    end;
  if Ov = ovByTag then
    if TgShow then for I := 0 to High(Found) do Result := Result + #10'found=' + Found[I]
    else for I := 0 to High(TgSug) do Result := Result + #10'suggest=' + TgSug[I];
  if Ov = ovMeta then
  begin
    Result := Result + #10'error=' + MtErr + #10'note=' + MtNote;
    for I := 0 to High(MtView) do
      Result := Result + #10'field=' + MtRows[MtView[I]].Title + '=' + MtRows[MtView[I]].Value;
  end;
  for I := 0 to High(PvMeta) do
    if PvOn and (PvMetaOf = PvPath) and (PvMeta[I].Value <> '') then
      Result := Result + #10'peek=' + PvMeta[I].Title + '=' + PvMeta[I].Value;
  if (Ov = ovPalette) and (Pal <> nil) then Result := Result + #10'pick=' + Cmds[Pal[List].Cmd].Title;
  if Ov = ovFind then Result := Result + #10'found=' + IntToStr(Length(Found)) + #10'why=' + FindWhy;
  if Ov = ovErrors then for I := 0 to High(Errs) do Result := Result + #10'problem=' + Errs[I];
  if (Screen in [scView, scEdit]) and (Doc <> nil) then
    Result := Result + #10'file=' + Doc.Path + #10'line=' + IntToStr(Doc.CY + 1) + #10'modified=' +
      IntToStr(Ord(Doc.Modified)) + #10'top=' + IntToStr(VTop + 1) + #10'column=' + IntToStr(Doc.CX + 1) + #10'picked=' + StringReplace(Doc.SelText, LineEnding, '|', [rfReplaceAll]) + CodeDump(CdDoc, Doc, VTop, VRows);
  if PvOn and (Screen = scPanels) and (PvDoc <> nil) then Result := Result + CodeDump(PvCd, PvDoc, 0, VRows);
  if Screen = scOutput then
  begin
    Result := Result + #10'running=' + IntToStr(Ord(Sh <> nil));
    for I := 0 to ShCount - 1 do Result := Result + #10'out=' + ShLines[I];
  end;
  if Screen = scTerm then
  begin
    Result := Result + #10'title=' + Name_ + #10'folder=' + TmDir + #10'history=' + IntToStr(Tm.BackCount) + #10'back=' + IntToStr(TmTop) +
      #10'size=' + IntToStr(Tm.Cols) + 'x' + IntToStr(Tm.Rows) + #10'cursor=' + IntToStr(Tm.CX) + ',' + IntToStr(Tm.CY) + #10'alt=' + IntToStr(Ord(Tm.Alt)) +
      #10'over=' + IntToStr(Ord(TmOver)) + #10'picked=' + StringReplace(TermPickText, LineEnding, '|', [rfReplaceAll]);
    for I := 0 to Tm.Rows - 1 do
      if I - TmTop >= -Tm.BackCount then Result := Result + #10'line=' + Tm.Text(0, I - TmTop, Tm.Cols, I - TmTop);
  end;
  if Screen = scWeb then
  begin
    Result := Result + #10'title=' + Wb.Title + #10'url=' + Wb.Url + #10'problem=' + WbErr + #10'form=' +
      IntToStr(Ord(Wb.Form)) + #10'top=' + IntToStr(WbTop + 1) + #10'links=' + IntToStr(Length(Wb.Links)) + #10'link=';
    if (WbSel >= 0) and (WbSel <= High(Wb.Links)) then Result := Result + Wb.Links[WbSel].Text;
    for I := 0 to High(Wb.Lines) do Result := Result + #10'text=' + Trim(Wb.Lines[I].Text);
  end;
  if (Screen = scPdf) and (Pd <> nil) then
  begin
    Result := Result + #10'title=' + Pd.Title + #10'file=' + Pd.Path + #10'pages=' + IntToStr(Pd.Pages) + #10'changed=' + IntToStr(Ord(Pd.Modified));
    if PdOver then
    begin
      Result := Result + #10'overview=1' + #10'at=' + IntToStr(PdCur + 1) + #10'chosen=' + PageList(PdChosen);
      for I := 0 to Pd.Pages - 1 do Result := Result + #10'page=' + IntToStr(Round(Pd.Sizes[I].W)) + 'x' + IntToStr(Round(Pd.Sizes[I].H));
    end
    else if PdReady then
      Result := Result + #10'at=' + IntToStr(PdNow + 1) + #10'zoom=' + IntToStr(PdZ) + #10'hit=' + IntToStr(PdHitPage) + ':' + IntToStr(PdHitAt + 1) + '/' +
        IntToStr(Length(PdHits)) + #10'link=' + PdLinkText(PdLkPage, PdLkAt) + #10'picked=' + PdSelText;
  end;
  if (Screen = scSheet) and (Bk <> nil) then
  begin
    Result := Result + #10'file=' + Pd.Path + #10'sheet=' + Bk.S[Bk.Cur].Name + #10'sheets=' + IntToStr(Length(Bk.S)) + #10'cell=' + Bk.Where +
      #10'top=' + IntToStr(Bk.Top + 1) + #10'left=' + ColName(Bk.Left) + #10'celltext=' + Bk.Info.Text + #10'formula=' + Bk.Info.Formula +
      #10'note=' + Bk.Info.Note + #10'link=' + Bk.Info.Link + #10'sums=' + Bk.Sums('cells', 'sum');
  end;
  if Mu <> nil then
  begin
    Result := Result + #10'song=' + Mu.Songs[Mu.At_].Path + #10'songs=' + IntToStr(Length(Mu.Songs)) + #10'playing=' + IntToStr(Ord(Mu.Playing)) +
      #10'ended=' + IntToStr(Ord(Mu.Ended)) + #10'time=' + IntToStr(Trunc(Mu.Pos)) + #10'long=' + IntToStr(Trunc(Mu.Long)) + #10'volume=' + IntToStr(Mu.Volume) +
      #10'order=' + MusOrders[Mu.Order] + #10'title=' + Mu.Shown(Mu.At_) + #10'by=' + Mu.By(Mu.At_) + #10'facts=' + Mu.Facts(Mu.At_) + #10'trouble=' + Mu.Problem +
      #10'cover=' + IntToStr(Ord(MsCover <> nil)) + #10'choice=' + IntToStr(MsCur + 1);
  end;
  if (Screen = scPics) and (Pict <> nil) then
  begin
    Result := Result + #10'file=' + Pict.Doc.Path + #10'about=' + Pict.About + #10'at=' + IntToStr(Pict.At_ + 1) + '/' + IntToStr(Length(Pict.Files)) +
      #10'zoom=' + IntToStr(Round(Pict.Scale * 100)) + #10'fit=' + IntToStr(Ord(Pict.Fit)) + #10'middle=' + IntToStr(Round(Pict.MidX)) + ',' + IntToStr(Round(Pict.MidY)) +
      #10'modified=' + IntToStr(Ord(Pict.Dirty)) + #10'frame=' + IntToStr(Pict.Frame) + #10'work=' + IntToStr(Ord(Pict.Work)) +
      #10'box=' + IntToStr(Pict.Box.X) + ',' + IntToStr(Pict.Box.Y) + ',' + IntToStr(Pict.Box.W) + ',' + IntToStr(Pict.Box.H) +
      #10'light=' + IntToStr(Pict.Light[0]) + ',' + IntToStr(Pict.Light[1]) + ',' + IntToStr(Pict.Light[2]);
    if PxBroken then Result := Result + #10'problem=' + Pict.Doc.Err;
  end;
  if Ov = ovHeads then
    for I := 0 to High(PdHeads) do
    begin
      Result := Result + #10'choice=' + PdHeads[I].Title + ' ' + IntToStr(PdHeads[I].Page);
      if PdHeads[I].Note <> '' then Result := Result + ' ' + PdHeads[I].Note;
      if I = List then Result := Result + ' [here]';
    end;
  if PvBook <> nil then Result := Result + #10'sheetpreview=' + PvBook.S[PvBook.Cur].Name;
  if PvPic.Pix <> nil then if PvSay <> '' then Result := Result + #10'picturepreview=' + PvSay else Result := Result + #10'pagepreview=' + IntToStr(PvPages);
  if (Ml <> nil) and (Screen in [scMail, scWrite]) then
  begin
    Result := Result + #10'side=' + IntToStr(MlSide) + #10'problem=' + MlErr + #10'found=' + Ml.Query + #10'total=' + IntToStr(Ml.Total);
    if Ml.Acc >= 0 then Result := Result + #10'account=' + Ml.Accounts[Ml.Acc].Id;
    if Ml.Boxes <> nil then Result := Result + #10'mailbox=' + Ml.BoxTitle(Ml.Box) + #10'unread=' + IntToStr(Ml.Boxes[Ml.Box].Unread);
    for I := 0 to High(Ml.Rows) do
    begin
      Result := Result + #10'mail=' + Ml.Rows[I].From + ': ' + Ml.Rows[I].Subject;
      if not Ml.Rows[I].Seen then Result := Result + ' [new]';
      if Ml.Rows[I].Flagged then Result := Result + ' [star]';
      if Ml.Rows[I].Answered then Result := Result + ' [answered]';
      if Ml.Rows[I].Files then Result := Result + ' [files]';
      if Ml.Rows[I].Marked then Result := Result + ' [marked]';
      if I = MlCur then Result := Result + ' [here]';
    end;
    if Ml.HasMsg then
    begin
      Result := Result + #10'subject=' + Ml.Msg.Subject + #10'from=' + Ml.Msg.From + #10'to=' + Ml.Msg.To_ + #10'cc=' + Ml.Msg.Cc + #10'link=';
      if (MlSel >= 0) and (MlSel <= High(Ml.Page.Links)) then Result := Result + Ml.Page.Links[MlSel].Url;
      for I := 0 to High(Ml.Msg.Files) do Result := Result + #10'attached=' + Ml.Msg.Files[I].Name;
      for I := 0 to High(Ml.Page.Lines) do Result := Result + #10'text=' + Trim(Ml.Page.Lines[I].Text);
    end;
  end;
  if Ov = ovBoxes then
    for I := 0 to High(Bx) do
    begin
      Result := Result + #10'choice=' + BoxText(I);
      if I = List then Result := Result + ' [here]';
    end;
  if Ov = ovNaming then
  begin
    Result := Result + #10'field=' + NmNames[NmAt mod Length(NmNames)] + #10'bad=' + IntToStr(NmBad);
    for I := 0 to High(NmFiles) do
    begin
      Result := Result + #10'name=' + NameOf(NmFiles[I]) + ' > ' + NmNew[I];
      if NmWrong[I] <> '' then Result := Result + ' | ' + NmWrong[I];
    end;
  end;
  if Agd <> nil then
    for I := 0 to High(Agd.Rings) do Result := Result + #10'ring=' + Agd.Rings[I].Title;
  if (Sk <> nil) and (Screen = scSeek) then
  begin
    Result := Result + #10'part=' + SeekTitle(Sk.Part) + #10'find=' + Sk.Query + #10'typed=' + SkIn.Text + #10'total=' + IntToStr(Sk.Total);
    for I := 0 to High(Sk.Rows) do
      with Sk.Rows[I] do
      begin
        Result := Result + #10'row=';
        if Kind = skPlace then if Size < 0 then Result := Result + '[ ] ' else Result := Result + '[x] ';
        Result := Result + Title + ' | ' + Where_;
        if I = Sk.Cur then Result := Result + ' [here]';
      end;
    for I := 0 to High(Sk.Said) do Result := Result + #10'said=' + StringReplace(StringReplace(Sk.Said[I].Text, #1, '<', [rfReplaceAll]), #2, '>', [rfReplaceAll]);
  end;
  if (Cmr <> nil) and (Screen = scDiff) then
  begin
    Result := Result + #10'left=' + Cmr.Name[0] + #10'right=' + Cmr.Name[1] + #10'differences=' + IntToStr(Length(Cmr.Hunks)) + #10'side=' + IntToStr(Cmr.Side);
    for I := 0 to High(Cmr.Rows) do
    begin
      Result := Result + #10'row=';
      if Cmr.Rows[I].Skip > 0 then Result := Result + '... ' + IntToStr(Cmr.Rows[I].Skip)
      else begin
        if Cmr.Rows[I].Hunk < 0 then Result := Result + '= ' else if Cmr.Rows[I].L < 0 then Result := Result + '+ ' else if Cmr.Rows[I].R < 0 then Result := Result + '- ' else Result := Result + '* ';
        Result := Result + Cmr.Line(0, I) + ' | ' + Cmr.Line(1, I);
      end;
      if I = Cmr.Cur then Result := Result + ' [here]';
    end;
  end;
  if (Gt <> nil) and (Screen = scGit) then
  begin
    Result := Result + #10'part=' + GitTitle(Gt.Part) + #10'about=' + Gt.Summary + #10'find=' + Gt.Find + #10'only=' + Gt.OnlyPath + #10'inpane=' + IntToStr(Ord(Gt.InPane));
    for I := 0 to High(Gt.Rows) do
      with Gt.Rows[I] do
      begin
        if Kind = gkHead then Result := Result + #10'head=' + Title
        else if Kind = gkFile then Result := Result + #10'row=' + Letter + ' ' + Path
        else Result := Result + #10'row=' + Title;
        if Kind = gkCommit then begin if Names <> '' then Result := Result + ' (' + Names + ')' end else if Here then Result := Result + ' [now]';
        if I = Gt.Cur then Result := Result + ' [here]';
      end;
    for I := 0 to High(Gt.Pane) do
      with Gt.Pane[I] do
      begin
        Result := Result + #10'line=';
        case Kind of
          glSame: Result := Result + '= ';
          glOld: Result := Result + '- ';
          glNew: Result := Result + '+ ';
          glGap: Result := Result + '... ' + IntToStr(Plus);
          glFile: Result := Result + Letter + ' ';
          glWho: Result := Result + Old + '| ';
        end;
        Result := Result + Text;
        if Gt.InPane and (I = Gt.PCur) then Result := Result + ' [here]';
      end;
    if Ov = ovGitMenu then for I := 0 to High(GtMenu) do begin Result := Result + #10'choice=' + Gt.ActTitle(GtMenu[I]); if I = List then Result := Result + ' [here]' end;
    if Ov = ovCommit then Result := Result + #10'subject=' + CmIn.Text + #10'details=' + StringReplace(CmDoc.Bytes, #10, '|', [rfReplaceAll]) + #10'at=' + IntToStr(CmAt) + #10'amend=' + IntToStr(Ord(CmAmend)) + #10'error=' + CmErr;
  end;
  if (Screen = scEdit) and (Lsp <> nil) and (Doc <> nil) then
  begin
    if Lsp.Find(Doc.Path) <> nil then
      with Lsp.Find(Doc.Path) do Result := Result + #10'server=' + IntToStr(Ord(State)) + ' ' + Name + #10'work=' + Lsp.Work + #10'given=' + IntToStr(Ord(Rev = Doc.Rev));
    for I := 0 to High(Lsp.WrongIn(Doc.Path)) do
      with Lsp.WrongIn(Doc.Path)[I] do Result := Result + #10'wrong=' + IntToStr(Grade) + ' ' + IntToStr(Y + 1) + ':' + IntToStr(X + 1) + ' ' + Text;
    if LsPop then for I := 0 to High(Lsp.Items) do begin Result := Result + #10'word=' + Lsp.Items[I].Name; if I = LsSel then Result := Result + ' [here]' end;
  end;
  if Ov = ovLsp then
  begin
    Result := Result + #10'title=' + LspListTitle;
    for I := 0 to High(LsRows) do begin Result := Result + #10'choice=' + LsRows[I].Title + ' | ' + LsRows[I].Note; if I = List then Result := Result + ' [here]' end;
  end;
  if Ov = ovOwn then for I := 0 to High(OwRows) do begin Result := Result + #10'choice=' + OwRows[I].Name + ' | ' + OwRows[I].About + ' | '; if OwRows[I].K <> 0 then Result := Result + KeyText(OwRows[I].K, OwRows[I].M); if I = List then Result := Result + ' [here]' end;
  if Ov = ovLspWords then for I := 0 to High(LsWords) do Result := Result + #10'about=' + LsWords[I];
  if (Agd <> nil) and (Screen = scDay) then
  begin
    Result := Result + #10'part=' + DayTitle(Agd.Part) + #10'date=' + FormatDateTime('yyyy"-"mm"-"dd', Agd.Date) + #10'side=' + IntToStr(DySide) + #10'find=' + Agd.Find;
    for I := 0 to High(Agd.Rows) do
      with Agd.Rows[I] do
      begin
        case Kind of dkHead: Result := Result + #10'head='; dkWords: Result := Result + #10'words=' else Result := Result + #10'row=' end;
        if When_ <> '' then Result := Result + When_ + ' | ';
        Result := Result + Title;
        if Sub <> '' then Result := Result + ' | ' + Sub;
        if Done then Result := Result + ' [done]';
        if Late then Result := Result + ' [late]';
        if Again then Result := Result + ' [again]';
        if Remind >= 0 then Result := Result + ' [bell]';
        if Priority > 0 then Result := Result + ' [!' + IntToStr(Priority) + ']';
        if I = Agd.Cur then Result := Result + ' [here]';
      end;
    for I := 0 to High(Agd.Facts) do Result := Result + #10'fact=' + Agd.Facts[I].Key + ' ' + Agd.Facts[I].Kind + '=' + StringReplace(Agd.Facts[I].Value, #10, '|', [rfReplaceAll]);
    if Ov = ovDay then
    begin
      Result := Result + #10'asks=' + Agd.Form.Title + #10'error=' + Agd.FormErr + #10'note=' + Agd.FormNote;
      for I := 0 to High(DyIn) do
      begin
        Result := Result + #10'field=' + Agd.Form.F[I].Title + ': ';
        if Agd.Form.F[I].Names <> nil then Result := Result + '<' + Agd.Form.F[I].Names[Agd.Form.F[I].Pick] + '>'
        else if Agd.Form.F[I].Key = 'password' then Result := Result + StringOfChar('*', Length(DyIn[I].Text)) else Result := Result + DyIn[I].Text;
        if I = DyAt then Result := Result + ' [here]';
      end;
    end;
  end;
  if Ov = ovAccount then
    Result := Result + #10'field=' + AfNames[AfAt mod Length(AfNames)] + #10'error=' + AfErr + #10'guess=' + AfGuess[0] + ' ' + AfGuess[1] + #10'hint=' + AfHint;
  if Screen = scWrite then
  begin
    Result := Result + #10'error=' + DrErr + #10'at=' + IntToStr(DrAt);
    for I := 0 to 3 do Result := Result + #10 + LowerCase(DrNames[I]) + ':' + DrIn[I].Text;
    for I := 0 to DrFileCount - 1 do Result := Result + #10'attach=' + NameOf(DrFileName(I));
    for I := 0 to Doc.Count - 1 do Result := Result + #10'line=' + Doc.Lines[I];
  end;
  Result := Result + #10;
end;

{ Steps: a key ("ctrl+f5"), text:..., click:X:Y, drag:X:Y, wheel:LINES:X:Y, size:WxH, wait, shot:FILE, dump,
  expect:LINE (a line of the dump) and absent:TEXT. }
function TApp.Script(const L: TStrings_; From: Integer): Integer;
var
  I, J, Cd: Integer;
  V, A: AnsiString;
  K: Word;
  M: Byte;
  E: TEvent;
  T0: QWord;
begin
  Result := 0;
  Repaint;
  for I := From to High(L) do
  begin
    J := Pos(':', L[I]);
    if J > 1 then begin V := Copy(L[I], 1, J - 1); A := Copy(L[I], J + 1, MaxInt) end
    else begin V := L[I]; A := '' end;
    E := Default(TEvent);
    case V of
      'text': begin E.Kind := evText; E.Text := A; Swallow := False; Event(E) end;
      'click', 'dblclick', 'move', 'drag':
        begin
          E.Kind := evDown; E.Button := 1; E.Clicks := 1 + Ord(V = 'dblclick');
          if V = 'move' then begin E.Kind := evMove; E.Button := 0 end;
          if V = 'drag' then E.Kind := evMove;
          J := Pos(':', A);
          Val(Copy(A, 1, J - 1), E.X, Cd); Val(Copy(A, J + 1, 9), E.Y, Cd);
          Event(E);
        end;
      'wheel':
        begin
          { lines up, and where the mouse is }
          E.Kind := evWheel;
          J := Pos(':', A); Val(Copy(A, 1, J - 1), E.Delta, Cd); System.Delete(A, 1, J);
          J := Pos(':', A); Val(Copy(A, 1, J - 1), E.X, Cd); Val(Copy(A, J + 1, 9), E.Y, Cd);
          Event(E);
        end;
      'mods':
        begin E.Kind := evMods; ParseKey(A + '+a', M); if A = '' then M := 0; E.Mods := M; Event(E) end;
      'size':
        begin
          J := Pos('x', A);
          Val(Copy(A, 1, J - 1), Win.W, Cd); Val(Copy(A, J + 1, 9), Win.H, Cd);
        end;
      'wait':
        begin
          T0 := NowMs;
          repeat
            while Busy and (NowMs - T0 < 30000) do begin Tick; Sleep(1) end;
            { what is drawn may ask for more, such as the text of a message }
            Repaint;
          until not Busy or (NowMs - T0 >= 30000);
        end;
      'shot':
        begin
          Repaint;
          C.Full;
          if not C.SavePng(A) then begin WriteLn('cannot write ', A); Exit(1) end;
        end;
      'await':
        begin
          { until a line of the state begins like this }
          T0 := NowMs;
          repeat
            Tick;
            if Dirty then Repaint;
            if Pos(#10 + A, #10 + Dump) > 0 then Break;
            Sleep(5);
          until NowMs - T0 >= 30000;
          if Pos(#10 + A, #10 + Dump) = 0 then begin WriteLn('FAILED at step ', I - From + 1, ': waited for ', A); Write(Dump); Exit(1) end;
        end;
      'pause':
        begin
          Val(A, J, Cd);
          T0 := NowMs;
          repeat Tick; Sleep(1) until NowMs - T0 >= J;
        end;
      'dump': Write(Dump);
      'expect':
        if Pos(#10 + A + #10, #10 + Dump) = 0 then
        begin WriteLn('FAILED at step ', I - From + 1, ': expected ', A); Write(Dump); Exit(1) end;
      'absent':
        if Pos(A, Dump) > 0 then
        begin WriteLn('FAILED at step ', I - From + 1, ': found ', A); Write(Dump); Exit(1) end;
    else
      K := ParseKey(L[I], M);
      if K = 0 then begin WriteLn('unknown step: ', L[I]); Exit(2) end;
      E.Kind := evKey; E.Key := K; E.Mods := M;
      Event(E);
      Swallow := False;
      Mods := 0;
    end;
    if Quit then Exit;
    { lay out again so page sizes and click areas are current }
    if Dirty then Repaint;
  end;
end;

function TApp.Run(const A: TStrings_): Integer;
var
  I, N, J, HW, HH, Cd: Integer;
  Sc: Double;
  Dirs: array[0..1] of AnsiString;
  Th: AnsiString;
  From: Integer;

  function Val_: AnsiString;
  begin
    Inc(I);
    if I > High(A) then Result := '' else Result := A[I];
  end;

begin
  InitFonts;
  SetLength(Pages, 1);
  Pages[0] := TPage.Create;
  InFront := True; AbsX := -1; AbsY := -1;
  P[0] := TPanel.Create; P[1] := TPanel.Create;
  P[0].HistAt := -1; P[1].HistAt := -1;
  Zoom := 1; N := 0; HW := 1280; HH := 800; Sc := 1; From := -1; Th := '';
  Persist := True;
  Dirs[0] := ''; Dirs[1] := '';
  I := 0;
  while I <= High(A) do
  begin
    if A[I] = '--headless' then
    begin
      Headless := True; Persist := False;
      Th := Val_;
      J := Pos('x', Th);
      HW := StrToIntDef(Copy(Th, 1, J - 1), 0); HH := StrToIntDef(Copy(Th, J + 1, 9), 0);
      Th := '';
    end
    else if A[I] = '--scale' then begin Val(Val_, Sc, Cd); if (Cd <> 0) or (Sc < 0.5) or (Sc > 4) then Sc := 1 end
    else if A[I] = '--theme' then Th := Val_
    else if A[I] = '--settings' then begin CfgWant := FullPath(Val_, ''); Persist := True end
    else if A[I] = '--script' then begin From := I + 1; Break end
    else if N < 2 then begin Dirs[N] := FullPath(A[I], ''); Inc(N) end;
    Inc(I);
  end;
  LoadCfg;
  if Th <> '' then ThemeNo := ThemeIndex(Th);
  if Headless then begin Win := THeadless.Create; Win.Scale := Sc end else Win := CreateNativeWindow;
  if not Win.Open('DOS Navigator', HW, HH) then
  begin
    WriteLn(StdErr, 'dn: ', Win.Error, '.');
    WriteLn(StdErr, 'Run "dn" without arguments for the terminal interface.');
    Exit(1);
  end;
  C := TCanvas.Create;
  Win.OnRepaint := @Repaint;
  S := Win.Scale * Zoom;
  SetTheme(ThemeNo);
  MakeIcon;
  for I := 0 to 1 do
  begin
    Th := Dirs[I];
    if Th = '' then Th := P[I].Path;
    if (Th = '') and (I = 0) then Th := FullPath('.', '');
    { without being asked, dn does not call another computer }
    if (Th = '') or not HereNow(Th) or (Dirs[I] = '') and IsRemote(Th) then Th := HomeDir;
    P[I].Path := '';
    { an archive is there in a moment }
    if not Load(I, Th, '') and not SpotDir(Th) then Load(I, HomeDir, '');
  end;
  Msg := '';
  Dirty := True;
  if (Later <> nil) and (N = 0) then Reopen(Later, LaterFront);
  AskLost;
  if not Headless then DyLook := NowMs + 2500
  else if (EnvStr('DNR_DAY') <> '') and DayHere and (ToolPath(tlDay) <> '') then Agd := TDay.Create;
  if Headless then
  begin
    if From < 0 then Exit(0);
    Result := Script(A, From);
    if CfgWant <> '' then SaveCfg;
  end
  else begin
    Loop;
    SaveCfg;
    Result := 0;
  end;
  Ml.Free;
  Agd.Free;
  Sk.Free;
  LspEnd;
  Own.Free;
  CmDoc.Free;
  Bk.Free; Pd.Free; Pict.Free;
  PvBook.Free; PvPdf.Free; PvCd.Free; CdDoc.Free;
  for I := 0 to High(Pages) do Pages[I].Free;
  FreeAndNil(Job);
  SpotsEnd;
  Win.Free;
end;

function GuiArgsError(const A: TStrings_): AnsiString;
var
  I, J, W_, H_, N: Integer;
  V: AnsiString;
begin
  Result := '';
  I := 0; N := 0;
  while I <= High(A) do
  begin
    V := '';
    if I < High(A) then V := A[I + 1];
    if A[I] = '--script' then Exit
    else if A[I] = '--headless' then
    begin
      J := Pos('x', V);
      W_ := StrToIntDef(Copy(V, 1, J - 1), 0); H_ := StrToIntDef(Copy(V, J + 1, 9), 0);
      if (W_ < 200) or (H_ < 200) or (W_ > 10000) or (H_ > 10000) then
        Exit('--headless needs a size such as 1280x800');
      Inc(I);
    end
    else if A[I] = '--theme' then
    begin
      if ThemeIndex(V) < 0 then Exit('unknown theme "' + V + '". Use night, chart, classic or contrast');
      Inc(I);
    end
    else if (A[I] = '--scale') or (A[I] = '--settings') then Inc(I)
    else if Copy(A[I], 1, 2) = '--' then Exit('unknown option ' + A[I])
    else begin
      Inc(N);
      if N > 2 then Exit('at most two folders can be shown');
      if not DirExists_(FullPath(A[I], '')) and not SpotPath(FullPath(A[I], '')) then Exit(A[I] + ' is not a folder');
    end;
    Inc(I);
  end;
end;

function RunGui(const A: TStrings_): Integer;
var
  App: TApp;
begin
  App := TApp.Create;
  Result := App.Run(A);
end;

end.
