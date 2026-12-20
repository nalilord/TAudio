program CaptureApplication;

{$APPTYPE CONSOLE}

// CaptureApplication <pid|app.exe> <seconds> <output.wav> [--mic] [--exclude]
// --mic adds separate app and microphone stems alongside the stereo mix.
// --exclude records ALL other system playback. Never fall back to endpoint loopback.
uses
  System.SysUtils, System.Math, TAudio.Clock, TAudio.Mixer, TAudio.Monitor,
  TAudio.Input.Process, TAudio.Input.WASAPI, TAudio.Recovery, TAudio.Router,
  TAudio.Recorder;

const
  Rate = 48000;
  Block = 480;
  DelayUs = 100000;

procedure RecordApplication;
var
  Target, Path, AppPath, MicPath: string;
  Duration, I, Count: Integer;
  Pid: Cardinal;
  IncludeMic, Exclude: Boolean;
  StartUs, Position, StopAt: Int64;
  Mixer: TAudioMixer;
  Router: TAudioRouter;
  App: TAudioInputProcess;
  Mic: TAudioInputWASAPI;
  AppBridge, MicBridge: TAudioMonitor;
  AppControl, MicControl: TAudioRecovery;
  MainFile, AppFile, MicFile: TAudioRecorder;
  Track: TAudioMixerInput;

  procedure RequireNew(const Name: string);
  begin
    if FileExists(Name) then raise Exception.Create('File already exists: ' + Name);
  end;

begin
  if ParamCount < 3 then
    raise EArgumentException.Create('CaptureApplication <pid|app.exe> <seconds> <output.wav> [--mic] [--exclude]');
  Target:=ParamStr(1);
  Duration:=StrToInt(ParamStr(2));
  if (Duration < 1) or (Duration > 86400) then raise ERangeError.Create('Duration must be 1..86400 seconds');
  StopAt:=Int64(Duration) * Rate;
  Path:=ParamStr(3);
  AppPath:=ChangeFileExt(Path, '.app.wav');
  MicPath:=ChangeFileExt(Path, '.mic.wav');
  IncludeMic:=False;
  Exclude:=False;
  for I:=4 to ParamCount do
    if ParamStr(I) = '--mic' then IncludeMic:=True
    else if ParamStr(I) = '--exclude' then Exclude:=True
    else raise EArgumentException.Create('Unknown option: ' + ParamStr(I));
  RequireNew(Path);
  if IncludeMic then
  begin
    RequireNew(AppPath);
    RequireNew(MicPath);
  end;
  App:=nil;
  Mic:=nil;
  AppBridge:=nil;
  MicBridge:=nil;
  AppControl:=nil;
  MicControl:=nil;
  Router:=nil;
  MainFile:=nil;
  AppFile:=nil;
  MicFile:=nil;
  Mixer:=TAudioMixer.Create(Rate, 2, 3);
  try
    Router:=TAudioRouter.Create(Mixer);
    App:=TAudioInputProcess.Create;
    if TryStrToUInt(Target, Pid) then App.ProcessId:=Pid else App.Executable:=Target;
    if Exclude then App.Mode:=apmExcludeProcessTree;
    Track:=Mixer.AddInput('Application');
    Track.BusMask:=3;
    StartUs:=AudioMonotonicUs;
    AppBridge:=TAudioMonitor.Create(Track, Rate, StartUs);
    AppControl:=TAudioRecovery.Create(App, AppBridge);
    AppControl.AutoReconnect:=False;
    AppControl.Start;
    AppControl.AutoReconnect:=App.Executable <> '';
    if IncludeMic then
    begin
      Mic:=TAudioInputWASAPI.Create;
      Track:=Mixer.AddInput('Microphone');
      Track.BusMask:=5;
      MicBridge:=TAudioMonitor.Create(Track, Rate, StartUs);
      MicControl:=TAudioRecovery.Create(Mic, MicBridge);
      MicControl.AutoReconnect:=False;
      MicControl.Start;
      MicControl.AutoReconnect:=True;
      AppFile:=TAudioRecorder.Create(AppPath, Rate, 2);
      MicFile:=TAudioRecorder.Create(MicPath, Rate, 2);
      Router.Connect(1, AppFile);
      Router.Connect(2, MicFile);
    end;
    MainFile:=TAudioRecorder.Create(Path, Rate, 2);
    Router.Connect(0, MainFile);
    Position:=0;
    while Position < StopAt do
    begin
      AppControl.Poll;
      if (App.ProcessId <> 0) and not AppControl.Connected then
        raise Exception.Create(AppControl.LastError);
      if IncludeMic then MicControl.Poll;
      Count:=Min(Int64(Block), StopAt-Position);
      if AudioMonotonicUs < StartUs + DelayUs + (Position+Count)*1000000 div Rate then
      begin
        Sleep(2);
        Continue;
      end;
      Router.Render(Position, Count);
      Inc(Position, Count);
    end;
    Writeln(Position, ' frames written to ', Path);
  finally
    AppControl.Free;
    MicControl.Free;
    App.Free;
    Mic.Free;
    AppBridge.Free;
    MicBridge.Free;
    Router.Free;
    Mixer.Free;
    MainFile.Free;
    AppFile.Free;
    MicFile.Free;
  end;
end;

begin
  try
    RecordApplication;
  except
    on E: Exception do
    begin
      Writeln(E.Message);
      ExitCode:=1;
    end;
  end;
end.
