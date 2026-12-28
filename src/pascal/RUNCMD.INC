{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revival (DNR) - Cross-Platform Command Execution
//  Replaces the RunError(199) scaffolding in RUNCMD.INC with real
//  cross-platform shell, association, viewer/editor, and desktop save.
//
/////////////////////////////////////////////////////////////////////////}

procedure SaveDsk;
begin
  if StartupData.Unload and osuAutosave <> 0 then
    PDNApplication(Application)^.SaveDesktop(SourceDir + 'DN' + GetEnv('DNDSK') + '.DSK')
  else
    PDNApplication(Application)^.SaveDesktop(SwpDir + 'DN' + ItoS(DNNumber) + '.SWP');
end;

procedure LeaveScreen;
begin
  DoneSysError;
  DoneEvents;
  DoneVideo;
  DoneDOSMem;
  ClrIO;
end;

procedure ReturnToScreen;
begin
  ClrIO;
  InitDOSMem;
  InitVideo;
  InitEvents;
  InitSysError;
  if Application <> nil then
  begin
    Application^.Buffer := ScreenBuffer;
    Application^.Redraw;
    GlobalMessage(evCommand, cmPanelReread, nil);
    GlobalMessage(evCommand, cmRereadInfo, nil);
    FlushScreenBuffer;
  end;
end;

procedure RunShellCommand(const Cmd: String);
begin
  LeaveScreen;
  PlatRunShell(Cmd);
  ReturnToScreen;
end;

procedure ExecString(S: Str128);
begin
  DelLeft(S);
  if S = '' then Exit;
  RunShellCommand(S);
end;

function SearchExt(Name: NameStr; Ext: ExtStr; var HS: String): Boolean;
var
  F: PTextReader;
  S, Mask, Cmd: String;
  I: Integer;
  UserParams: TUserParams;
  AD, ADD, PD, PDD: DirStr;
  AN, PN: NameStr;
  AE, PE: ExtStr;
begin
  SearchExt := False;
  HS := '';
  F := New(PTextReader, Init(SourceDir + 'DN.EXT'));
  if F = nil then F := New(PTextReader, Init(StartupDir + 'DN.EXT'));
  if F = nil then Exit;
  if (Ext <> '') and (Ext[1] = '.') then Delete(Ext, 1, 1);
  UpStr(Ext);
  while not F^.Eof do
  begin
    S := F^.GetStr;
    DelLeft(S);
    if (S = '') or (S[1] = ';') then Continue;
    I := PosChar(':', S);
    if I > 1 then
    begin
      Mask := UpStrg(Copy(S, 1, I - 1));
      Cmd := Copy(S, I + 1, 255);
      if InFilter('DUMMY.' + Ext, '*.' + Mask) then
      begin
        FillChar(UserParams, SizeOf(UserParams), 0);
        if Desktop <> nil then
          Message(Desktop, evBroadcast, cmGetUserParams, @UserParams);
        FSplit(UserParams.Active, AD, AN, AE);
        FSplit(UserParams.Passive, PD, PN, PE);
        if AN = '' then AN := Name;
        if AE = '' then AE := '.' + Ext;
        ADD := AD; if Length(ADD) > 3 then Dec(ADD[0]);
        PDD := PD; if Length(PDD) > 3 then Dec(PDD[0]);
        Replace('!!', #1, Cmd);
        Replace('.!', AE, Cmd);
        Replace('!:', Copy(AD, 1, 2), Cmd);
        Replace('!\', Copy(AD, 3, 255), Cmd);
        Replace('!/', Copy(ADD, 3, 255), Cmd);
        Replace('!', AN, Cmd);
        Replace(#1, '!', Cmd);
        HS := Cmd;
        SearchExt := True;
        Break;
      end;
    end;
  end;
  Dispose(F, Done);
end;

function ExecExtFile(const ExtFName, FName: PathStr; SIdx: TStrIdx): Boolean;
var
  F: PTextReader;
  S, Mask, Cmd: String;
  I: Integer;
  Dr: DirStr;
  Nm: NameStr;
  Xt: ExtStr;
begin
  ExecExtFile := False;
  F := New(PTextReader, Init(SourceDir + ExtFName));
  if F = nil then F := New(PTextReader, Init(StartupDir + ExtFName));
  if F = nil then Exit;
  FSplit(FExpand(FName), Dr, Nm, Xt);
  while not F^.Eof do
  begin
    S := F^.GetStr;
    DelLeft(S);
    if (S = '') or (S[1] = ';') then Continue;
    I := PosChar(':', S);
    if I > 1 then
    begin
      Mask := Copy(S, 1, I - 1);
      Cmd := Copy(S, I + 1, 255);
      if InFilter(Nm + Xt, Mask) then
      begin
        DelLeft(Cmd);
        Replace('!!', #1, Cmd);
        Replace('!.!', FName, Cmd);
        Replace('!', Nm, Cmd);
        Replace(#1, '!', Cmd);
        if Cmd <> '' then
        begin
          RunShellCommand(Cmd);
          ExecExtFile := True;
        end;
        Break;
      end;
    end;
  end;
  Dispose(F, Done);
end;

procedure ExecFile(Name: PathStr);
var
  Dr: DirStr;
  Nm: NameStr;
  Xt: ExtStr;
  HS: String;
begin
  if Name = '' then Exit;
  FSplit(Name, Dr, Nm, Xt);
  if SearchExt(Nm, Xt, HS) and (HS <> '') then
    ExecString(HS)
  else
{$IFNDEF CPUI8086}
    { a calendar or an address book is asked about }
    if Message(Application, evCommand, cmDayFile, @Name) = nil then
{$ENDIF}
    ExecString(Name);
end;
