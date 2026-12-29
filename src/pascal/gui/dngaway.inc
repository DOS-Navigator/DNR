{/////////////////////////////////////////////////////////////////////////
//
//  DOS Navigator Revived (DNR) - archives and other computers in the panels
//  What they are is in dngspot. Reading them takes time, so a folder that is
//  not at hand is asked for here, and the panel shows it when it has come.
//
/////////////////////////////////////////////////////////////////////////}

procedure TApp.ShowSoon(I: Integer; const Path, Focus: AnsiString; Record_, Entered: Boolean);
var
  K: Integer;
begin
  { only the last wish of a panel counts, but not while it is being fulfilled }
  K := Ord((Job is TSpotJob) and (TSpotJob(Job).Path <> ''));
  while (K <= High(Shows)) and (Shows[K].Side <> I) do Inc(K);
  if K > High(Shows) then SetLength(Shows, Length(Shows) + 1);
  Shows[K].Side := I;
  Shows[K].Path := Path; Shows[K].Focus := Focus;
  Shows[K].Record_ := Record_; Shows[K].Entered := Entered;
  Shows[K].Step := HistStep;
  ShowNext;
end;

procedure TApp.ShowNext;
begin
  if (Job <> nil) or (Shows = nil) then Exit;
  RunJob(TSpotJob.Show(Shows[0].Path), '', '');
end;

procedure TApp.ShowDone(J: TSpotJob);
var
  X: TShow;
  L: TEntries;
  Why: AnsiString;
begin
  X := Shows[0];
  Delete(Shows, 0, 1);
  if SpotList(J.Path, L) and not J.Cancelled then
  begin
    if Load(X.Side, J.Path, X.Focus, X.Record_) then
    begin
      Inc(P[X.Side].HistAt, X.Step);
      if J.Errors <> nil then Say(J.Errors[0], True);
    end;
    ShowNext;
    Exit;
  end;
  Why := '';
  if J.Errors <> nil then Why := J.Errors[0];
  { not one of those that dn knows }
  if X.Entered and (J.Code = 'format') then
  begin
    if Headless then Say('Opened ' + NameOf(X.Path))
    else if OpenWithSystem(X.Path) then Say('Opened ' + NameOf(X.Path)) else Say('Cannot open ' + NameOf(X.Path) + ': ' + LastErr, True);
  end
  else if J.Cancelled then Say('Stopped')
  else Say('Cannot open ' + Why, True);
  { a panel cannot go on showing what is not there }
  if (P[X.Side].Path = '') or SameName(P[X.Side].Path, X.Path) then
  begin
    Why := Msg;
    if DirExists_(ParentOf(X.Path)) then Load(X.Side, ParentOf(X.Path), NameOf(X.Path)) else Load(X.Side, LocalDir(X.Path), '');
    if Why <> '' then Say(Why, not J.Cancelled);
  end;
  ShowNext;
end;

{ Opens a file of an archive or of another computer: a copy of it }
procedure TApp.OpenAway(const F: AnsiString; Cm: TCmd);
var
  C_: AnsiString;
begin
  { it is open already }
  C_ := CopyOf(F);
  if (Cm <> cmOpen) and (C_ <> '') and GoFile(C_, Cm = cmEdit) then Exit;
  if Job <> nil then begin Say('Wait until the current operation finishes', True); Exit end;
  FetchFor := Cm;
  RunJob(TSpotJob.Fetch(Lst([F])), '', '');
end;

{ What a command does with a file, wherever that is }
procedure TApp.OpenFile(const F: AnsiString; Cm: TCmd);
begin
  if InSpot(F) then begin OpenAway(F, Cm); Exit end;
  case Cm of
    cmView:
      if GoFile(F, False) then else if IsPaper(F) and PdfHere then OpenPdf(F, False) else if IsPicture(F) and PdfHere then OpenPicture(F, False)
      else if (IsSong(F) or IsPlaylist(F)) and PdfHere then OpenMusic(F) else ShowDoc(F, False);
    cmEdit:
      if GoFile(F, True) then else if IsPaper(F) and PdfHere then OpenPdf(F, True) else if IsPicture(F) and PdfHere then OpenPicture(F, True)
      else ShowDoc(F, True);
  else
    if IsArchive(F) and SpotsHere then Load(Act, F, '')
    else if IsDayFile(F) and (ToolPath(tlDay) <> '') then
    begin
      DyFile := F;
      Confirm(cfDayAdd, 'Add ' + NameOf(F) + ' to your day?', ['Its appointments, tasks and people become yours.'], ['Add', 'View', 'Cancel'], False);
    end
    else if Headless then Say('Opened ' + NameOf(F))
    else if OpenWithSystem(F) then Say('Opened ' + NameOf(F))
    else Say('Cannot open ' + NameOf(F) + ': ' + LastErr, True);
  end;
end;

{ A copy that was changed and saved goes back to where it is from }
procedure TApp.SavedTo(const F: AnsiString);
begin
  if Lsp <> nil then Lsp.Saved(F);
  if AwayOf(F) = '' then Exit;
  { later, when it is noticed that the copy has changed }
  if Job <> nil then Exit;
  RunJob(TSpotJob.GiveBack(F), '', '');
end;

{ A question of a job: a password, or whether to go on }
procedure TApp.AskSpot;
var
  I: Integer;
  X: AnsiString;
begin
  if Job.AskInput = 0 then
  begin
    if (Ov = ovConfirm) and (CfKind = cfSpot) then Exit;
    Confirm(cfSpot, Job.AskTitle, Job.AskLines, Job.AskButtons, False);
    { the last one is the harmless one, and nothing is replaced by accident }
    Btn := High(CfButtons) - Ord(not ((Job is TSpotJob) and TSpotJob(Job).Careful));
    Exit;
  end;
  if (Ov = ovPrompt) and (PrKind = prSpot) then Exit;
  X := '';
  for I := 0 to High(Job.AskLines) do begin if I > 0 then X := X + ' '; X := X + Job.AskLines[I] end;
  Ask(prSpot, Job.AskTitle, X, 'OK', '');
end;

procedure TApp.AnswerSpot(B: Integer; const X: AnsiString);
begin
  Ov := ovNone;
  InputSet(Inp, '');
  if Job = nil then Exit;
  Job.Reply(B, X);
  JobTick;
end;

{ ---- packing ---- }

procedure TApp.AskPack(Lock: Boolean);
var
  Sel: TStrings_;
  N, E: AnsiString;
begin
  Sel := P[Act].Selection;
  if Length(Sel) = 1 then
  begin
    N := NameOf(Sel[0]);
    E := ExtOf(N);
    if (E <> '') and not DirExists_(Sel[0]) then SetLength(N, Length(N) - Length(E) - 1);
  end
  else N := NameOf(P[Act].Path);
  if (N = '') or (ParentOf(P[Act].Path) = '') and (Length(Sel) > 1) then N := 'files';
  PackLock := Lock; PackPw := '';
  JobSrcs := Sel;
  N := ZipName(P[Act].Path, N);
  if Lock then Ask(prPack, 'Pack ' + Describe(Sel) + ' with a password', 'Name of the archive, which has to be a .zip or .7z', 'Next', N, True)
  else Ask(prPack, 'Pack ' + Describe(Sel), 'Name of the archive. It may end with .zip, .7z, .tar, .tar.gz, .tar.xz, .tar.bz2 or .tar.zst', 'Pack', N, True);
end;

{ All of an archive, into a new folder with its name if nothing else is said }
procedure TApp.AskUnpack(const F: AnsiString);
var
  K, To_, X: AnsiString;
begin
  K := F;
  if SpotDir(P[Act].Path) then SpotSplit(P[Act].Path, K, X);
  JobSrcs := Lst([K]);
  To_ := P[1 - Act].Path;
  if SpotDir(To_) then To_ := ParentOf(K);
  if AwayOf(K) <> '' then To_ := LocalDir(P[1 - Act].Path);
  X := NameOf(K);
  while IsArchive(X) and (ExtOf(X) <> '') do SetLength(X, Length(X) - Length(ExtOf(X)) - 1);
  Ask(prUnpack, 'Unpack ' + NameOf(K), 'Folder, which is made when it is not there', 'Unpack', JoinPath(To_, X));
end;

{ Step by step: a name, a password twice, and whether to replace one }
procedure TApp.PackStep(const X: AnsiString; var Why: AnsiString);
begin
  case PrKind of
    prPack:
      begin
        if Trim(X) = '' then begin Why := 'Type a name first.'; Exit end;
        PackTo := FullPath(X, P[Act].Path);
        if not IsArchive(PackTo) then begin Why := 'It has to end with .zip, .7z or .tar.gz, for example.'; Exit end;
        if PackLock and (ExtOf(PackTo) <> 'zip') and (ExtOf(PackTo) <> '7z') then begin Why := 'Only .zip and .7z can have a password.'; Exit end;
        if SpotDir(ParentOf(PackTo)) then begin Why := 'Choose a folder of this computer.'; Exit end;
        if DirExists_(PackTo) then begin Why := 'There is a folder with this name.'; Exit end;
        if not DirExists_(ParentOf(PackTo)) then begin Why := 'There is no such folder.'; Exit end;
        if PackLock then begin Ask(prPackPw, 'Password for ' + NameOf(PackTo), 'Without it nobody can read the files, but their names are still seen.', 'Next', ''); Exit end;
      end;
    prPackPw:
      begin
        if X = '' then begin Why := 'Type the password first.'; Exit end;
        PackPw := X;
        Ask(prPackPw2, 'The same password again', 'It cannot be found out later.', 'Pack', '');
        Exit;
      end;
    prPackPw2: if X <> PackPw then begin Why := 'This is not the same password.'; Exit end;
  end;
  if Exists(PackTo) then
  begin
    Confirm(cfPack, NameOf(PackTo) + ' already exists', ['The new archive takes its place. To add files to it, open it in the other panel and copy them there.'],
            ['Replace', 'Cancel'], False);
    Btn := 1;
  end
  else StartPack;
end;

procedure TApp.StartPack;
begin
  InputSet(Inp, '');
  if Job <> nil then begin Say('Wait until the current operation finishes', True); Exit end;
  SpotForget(PackTo);
  RunJob(TSpotJob.Pack(JobSrcs, PackTo, PackPw), NameOf(PackTo), '');
  PackPw := '';
end;

{ What cannot be done with something in an archive or on another computer }
function TApp.NotAway(Cm: TCmd): Boolean;
begin
  Result := (Cm in [cmTags, cmMeta, cmMailTo, cmPdfJoin, cmFind, cmByTag, cmPack, cmPackLock, cmDirSize]) and SpotDir(P[Act].Path);
  if Result then Say('This works with files of this computer. Copy them out first.', True);
end;
