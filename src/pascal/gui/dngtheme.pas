{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - GUI: colour themes
//
//  The palettes come from the navigator's own table. Night Watch is a bridge
//  at night: ink, sea-glass and one brass lamp showing where you are. Paper
//  Chart uses the printed-chart convention of shallow blue, white, ink and
//  magenta for everything the navigator adds by hand. Classic is DN 1.51.
//
//  Rule: the accent is reserved for "you are here" (cursor, focus, default
//  button). Nothing decorative may use it.
//
/////////////////////////////////////////////////////////////////////////}
unit dngtheme;
{$MODE OBJFPC}{$H+}{$PACKRECORDS C}

interface

uses dngdraw, dngfs;

type
  TTheme = record
    Id, Title: AnsiString;
    Dark: Boolean;
    Radius: Single;              { corner scale: 1 = soft, 0 = square }
    Bg, Panel, PanelOff, Raised, Line: TColor;
    Text, Dim, Faint: TColor;
    Accent, OnAccent: TColor;
    Mark, Good, Bad: TColor;
    Folder, Code, Image, Media, Archive, Exe, Doc: TColor;
  end;

const
  Themes: array[0..3] of TTheme = (
    (Id: 'night'; Title: 'Night Watch'; Dark: True; Radius: 1;
     Bg: $FF0D1722; Panel: $FF142231; PanelOff: $FF111D2A; Raised: $FF1C2F42; Line: $FF27394C;
     Text: $FFE6EDF1; Dim: $FF93A8B8; Faint: $FF7A8FA0;
     Accent: $FFE9B95F; OnAccent: $FF16202B;
     Mark: $FFFF9A7A; Good: $FF7FD1B3; Bad: $FFFF8A80;
     Folder: $FF7DB6D6; Code: $FF8FD0C2; Image: $FFC9B3EA; Media: $FFEBA8C4; Archive: $FFDDBD8A;
     Exe: $FFA9D68B; Doc: $FFB8CBD8),
    (Id: 'chart'; Title: 'Paper Chart'; Dark: False; Radius: 1;
     Bg: $FFD3E3EB; Panel: $FFFCFDFB; PanelOff: $FFF1F6F7; Raised: $FFFFFFFF; Line: $FFBFD1DA;
     Text: $FF12293A; Dim: $FF4A6575; Faint: $FF597483;
     Accent: $FFAD2168; OnAccent: $FFFFFFFF;
     Mark: $FFB34700; Good: $FF1D7A5A; Bad: $FFB3261E;
     Folder: $FF2B7CA6; Code: $FF1E7D74; Image: $FF7650A8; Media: $FFA83F6B; Archive: $FF8A6420;
     Exe: $FF4B7A22; Doc: $FF4F6B7C),
    (Id: 'classic'; Title: 'Classic Blue'; Dark: True; Radius: 0;
     Bg: $FF000A5C; Panel: $FF0A1C94; PanelOff: $FF081778; Raised: $FF14309E; Line: $FF3E63D6;
     Text: $FFF2F6FF; Dim: $FF9FD8F0; Faint: $FF8DB4E6;
     Accent: $FF2FD6D6; OnAccent: $FF00104A;
     Mark: $FFFFE95C; Good: $FF7CF09A; Bad: $FFFFA8A0;
     Folder: $FFFFFFFF; Code: $FF8CF0F0; Image: $FFF0B8FF; Media: $FFF0B8FF; Archive: $FFFFC070;
     Exe: $FF9CF59C; Doc: $FFCFE0FF),
    (Id: 'contrast'; Title: 'High Contrast'; Dark: True; Radius: 0;
     Bg: $FF000000; Panel: $FF000000; PanelOff: $FF000000; Raised: $FF101010; Line: $FF9A9A9A;
     Text: $FFFFFFFF; Dim: $FFE0E0E0; Faint: $FFC4C4C4;
     Accent: $FFFFE500; OnAccent: $FF000000;
     Mark: $FF5FF0FF; Good: $FF7CFF7C; Bad: $FFFFA0A0;
     Folder: $FFFFFFFF; Code: $FFFFFFFF; Image: $FFFFFFFF; Media: $FFFFFFFF; Archive: $FFFFFFFF;
     Exe: $FFFFFFFF; Doc: $FFFFFFFF)
  );

function ThemeIndex(const Id: AnsiString): Integer;     { -1 when unknown }
function KindColor(const T: TTheme; K: TKind): TColor;
function KindIcon(K: TKind): TIcon;
{ Writes every text/background pair below WCAG AA; returns their number. }
function CheckThemes: Integer;

implementation

uses SysUtils;

function ThemeIndex(const Id: AnsiString): Integer;
begin
  for Result := 0 to High(Themes) do if Themes[Result].Id = Id then Exit;
  Result := -1;
end;

function KindColor(const T: TTheme; K: TKind): TColor;
begin
  case K of
    kUp: Result := T.Dim;
    kDir: Result := T.Folder;
    kCode: Result := T.Code;
    kImage: Result := T.Image;
    kAudio, kVideo: Result := T.Media;
    kArchive: Result := T.Archive;
    kExe: Result := T.Exe;
  else Result := T.Doc;
  end;
end;

function KindIcon(K: TKind): TIcon;
const
  M: array[TKind] of TIcon = (icFolderUp, icFolder, icFile, icText, icCode, icImage, icAudio,
                              icVideo, icArchive, icExe, icDoc);
begin
  Result := M[K];
end;

function CheckThemes: Integer;
var
  I: Integer;

  procedure Pair(const What: AnsiString; Fg, Bg: TColor; Min: Double);
  var
    C: Double;
  begin
    C := Contrast(Fg, Bg);
    if C >= Min then Exit;
    Inc(Result);
    WriteLn(Themes[I].Id, ': ', What, ' ', C:0:2, ' < ', Min:0:1);
  end;

begin
  Result := 0;
  for I := 0 to High(Themes) do
    with Themes[I] do
    begin
      Pair('text/panel', Text, Panel, 7);        Pair('text/panel-off', Text, PanelOff, 7);
      Pair('text/raised', Text, Raised, 7);      Pair('text/bg', Text, Bg, 7);
      Pair('dim/panel', Dim, Panel, 4.5);        Pair('dim/panel-off', Dim, PanelOff, 4.5);
      Pair('dim/raised', Dim, Raised, 4.5);      Pair('dim/bg', Dim, Bg, 4.5);
      Pair('faint/panel', Faint, Panel, 4.5);    Pair('on-accent/accent', OnAccent, Accent, 4.5);
      Pair('mark/panel', Mark, Panel, 4.5);      Pair('mark/panel-off', Mark, PanelOff, 4.5);
      Pair('bad/raised', Bad, Raised, 4.5);      Pair('good/raised', Good, Raised, 4.5);
      Pair('accent/panel', Accent, Panel, 3);    Pair('accent/raised', Accent, Raised, 3);
      Pair('folder/panel', Folder, Panel, 3);    Pair('code/panel', Code, Panel, 4.5);
      Pair('image/panel', Image, Panel, 4.5);    Pair('media/panel', Media, Panel, 4.5);
      Pair('archive/panel', Archive, Panel, 4.5); Pair('exe/panel', Exe, Panel, 4.5);
      Pair('doc/panel', Doc, Panel, 4.5);
    end;
end;

end.
