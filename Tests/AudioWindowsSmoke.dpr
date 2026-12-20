program AudioWindowsSmoke;

{$APPTYPE CONSOLE}

uses
  Winapi.Windows, System.SysUtils, TAudio.Input.Process, TAudio.Input.WASAPI, TAudio.Recovery,
  TAudio.Mixer, TAudio.Midi, TAudio.Clock, TAudio.Monitor, TAudio.MediaSession, TAudio.MediaPublisher, TAudio.Policy,
  TAudio.DeviceInfo, TAudio.DeviceMonitor, TAudio.Session, TAudio.Endpoint, TAudio.Output.WASAPI;

procedure Check(Ok: Boolean; const Msg: string);
begin
  if not Ok then raise Exception.Create(Msg);
  Writeln('PASS ', Msg);
end;

type
  TFailingSource = class(TAudioInputWASAPI)
    Attempts: Integer;
    procedure Open; override;
    procedure Start; override;
    procedure Disconnect;
  end;

procedure TFailingSource.Open;
begin
  Inc(Attempts);
  if Attempts = 1 then raise Exception.Create('offline');
end;

procedure TFailingSource.Start;
begin
end;

procedure TFailingSource.Disconnect;
begin
  DeliverError('unplugged');
end;

procedure TestRecovery;
var
  Source: TFailingSource;
  Control: TAudioRecovery;
begin
  Source:=TFailingSource.Create;
  Control:=TAudioRecovery.Create(Source);
  try
    Control.FollowDefaultDevice:=False;
    Control.ReconnectIntervalMs:=0;
    Control.Start;
    Check(not Control.Connected and (Control.LastError = 'offline'), 'wait for device');
    Control.Poll;
    Check(Control.Connected and (Source.Attempts = 2), 'initial connection');
    Source.Disconnect;
    Control.Poll;
    Check(Control.Connected and (Source.Attempts = 3), 'reopen after failure');
    Control.Stop;
    Control.Poll;
    Check(not Control.Connected and (Source.Attempts = 3), 'stop cancels retries');
  finally
    Control.Free;
    Source.Free;
  end;
end;

procedure TestMidi;
var
  Midi: TAudioMidi;
  Mixer: TAudioMixer;
  Input: TAudioMixerInput;
begin
  Midi:=TAudioMidi.Create;
  Mixer:=TAudioMixer.Create;
  try
    Writeln('INFO MIDI inputs ', Length(TAudioMidi.Names));
    Input:=Mixer.AddInput('fader');
    Midi.BindGain(1, 7, Input);
    Midi.DispatchShort($4007B0);
    Check(Input.Gain = 1, 'MIDI ignores other channels');
    Midi.DispatchShort($4007B1);
    Check(Abs(Input.Gain-64/127) < 0.00001, 'MIDI fader gain');
  finally
    Midi.Free;
    Mixer.Free;
  end;
end;

procedure TestMedia;
var
  Media: TAudioMediaSessionManager;
  Policy: TAudioPolicy;
begin
  Media:=TAudioMediaSessionManager.Create;
  try
    Media.Start;
    Media.Poll;
    Writeln('PASS media manager');
  finally
    Media.Free;
  end;
  Policy:=TAudioPolicy.Create;
  try
    Policy.GetRoute(GetCurrentProcessId, aefRender, arMultimedia);
    Writeln('PASS read application routing');
  finally
    Policy.Free;
  end;
end;

procedure TestDevices;
var
  Monitor: TAudioDeviceMonitor;
  Device: TAudioDevice;
begin
  Monitor:=TAudioDeviceMonitor.Create;
  try
    Monitor.Start;
    Monitor.WaitForChange(5);
    Monitor.Poll;
    Check(Length(Monitor.Items) > 0, 'device monitor');
    Device:=TAudioDevice.Create(TAudioDevice.DefaultId(aefRender));
    try
      Device.ReadFormat;
      Check(Device.SampleRate > 0, 'default mix format');
      Device.SupportsPCM(48000, 2, 32, True);
      Check(Device.Levels.Available, 'volume capabilities');
    finally
      Device.Free;
    end;
  finally
    Monitor.Free;
  end;
end;

procedure TestTargetExit;
var
  Startup: TStartupInfo;
  Child: TProcessInformation;
  Source: TAudioInputProcess;
  Control: TAudioRecovery;
  Command, EventName: string;
  Done: THandle;
  Deadline: UInt64;
begin
  if not TAudioInputProcess.Supported then Exit;
  EventName:='TAudioSmokeExit'+UIntToStr(GetCurrentProcessId);
  Done:=CreateEvent(nil, True, False, PChar(EventName));
  if Done = 0 then RaiseLastOSError;
  try
    Startup:=Default(TStartupInfo);
    Startup.cb:=SizeOf(Startup);
    Command:='"'+ParamStr(0)+'" --wait '+EventName;
    if not CreateProcess(nil, PChar(Command), nil, nil, False, CREATE_NO_WINDOW, nil, nil,
      Startup, Child) then RaiseLastOSError;
    try
      Source:=TAudioInputProcess.Create;
      Control:=TAudioRecovery.Create(Source);
      try
        Source.ProcessId:=Child.dwProcessId;
        Control.Start;
        Check(Control.Connected, 'child process capture');
        SetEvent(Done);
        Check(WaitForSingleObject(Child.hProcess, 5000) = WAIT_OBJECT_0, 'target finished');
        Deadline:=GetTickCount64 + 3000;
        repeat
          Sleep(10);
          Control.Poll;
        until not Control.Connected or (GetTickCount64 > Deadline);
        Control.Poll;
        Check(not Control.Connected and (Control.LastError = 'Target process exited'),
          'PID capture stops after target exit');
      finally
        Control.Free;
        Source.Free;
      end;
    finally
      SetEvent(Done);
      CloseHandle(Child.hThread);
      CloseHandle(Child.hProcess);
    end;
  finally
    CloseHandle(Done);
  end;
end;

procedure WaitForParent;
var
  Done: THandle;
begin
  Done:=OpenEvent(SYNCHRONIZE, False, PChar(ParamStr(2)));
  if Done = 0 then RaiseLastOSError;
  try
    WaitForSingleObject(Done, 15000);
  finally
    CloseHandle(Done);
  end;
end;

procedure TestProcess;
var
  Source: TAudioInputProcess;
  Mixer: TAudioMixer;
  Bridge: TAudioMonitor;
  Origin: Int64;
  Output: TAudioOutputWASAPI;
  Zeros: TBytes;
  I: Integer;
  S: TAudioSessionInfo;
  Found: Boolean;
begin
  if not TAudioInputProcess.Supported then begin Writeln('SKIP process capture on ', TOSVersion.ToString); Exit; end;
  Source:=TAudioInputProcess.Create;
  Output:=TAudioOutputWASAPI.Create;
  Mixer:=TAudioMixer.Create(48000, 2, 1, 2000);
  Bridge:=nil;
  try
    Check(TAudioInputProcess.FindProcess(ExtractFileName(ParamStr(0))) = GetCurrentProcessId,
      'executable lookup');
    Source.ProcessId:=GetCurrentProcessId;
    Source.Open;
    Check((Source.SampleRate = 48000) and (Source.BytesPerFrame = 8), 'process format');
    Output.ApplyVolumeOnOpen:=False;
    Output.Open(48000, 2, 16);
    SetLength(Zeros, Output.SampleRate div 20 * Output.BytesPerFrame);
    Found:=False;
    for S in TAudioSession.Enumerate do
      if (S.ProcessId = GetCurrentProcessId) and S.CanControl then Found:=True;
    Check(Found, 'self session controls');
    TestMedia;
    Origin:=AudioMonotonicUs;
    Bridge:=TAudioMonitor.Create(Mixer.AddInput('self'), 48000, Origin);
    Bridge.Prepare(Source);
    Source.OnData:=Bridge.Receive;
    Source.Start;
    Output.Start;
    for I:=1 to 12 do Output.Write(@Zeros[0], Length(Zeros));
    Output.WaitUntilDrained(2000);
    Source.Stop;
    Check((Source.Frames > 0) and (Source.LastError = ''), 'self loopback packets ' + Source.LastError);
    Check((Mixer.Inputs[0].WrittenUntil > 0) and
      (Mixer.Inputs[0].WrittenUntil < (AudioMonotonicUs-Origin)*48 div 1000+4800),
      'live process timestamp maps to mixer timeline');
  finally
    Source.Free;
    Bridge.Free;
    Mixer.Free;
    Output.Free;
  end;
end;

begin
  try
    if ParamStr(1) = '--wait' then
    begin
      WaitForParent;
      Exit;
    end;
    TestRecovery;
    TestMidi;
    TestDevices;
    TestProcess;
    TestTargetExit;
  except
    on E: Exception do
    begin
      Writeln('FAIL ', E.Message);
      ExitCode:=1;
    end;
  end;
end.
