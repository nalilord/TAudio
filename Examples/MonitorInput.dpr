program MonitorInput;

{$APPTYPE CONSOLE}

// MonitorInput <headphone endpoint ID> <seconds> [app.exe]
// Without an executable this monitors the default microphone. Use headphones.
uses
  System.SysUtils, TAudio.Clock, TAudio.Mixer, TAudio.Monitor, TAudio.Router,
  TAudio.Input.Process, TAudio.Input.WASAPI, TAudio.Output.WASAPI,
  TAudio.Output, TAudio.Recovery;

procedure Monitor;
const
  Rate = 48000;
  Block = 480;
var
  Source: TAudioInputWASAPI;
  Output: TAudioOutputWASAPI;
  Mixer: TAudioMixer;
  Track: TAudioMixerInput;
  Bridge: TAudioMonitor;
  Router: TAudioRouter;
  Control: TAudioRecovery;
  Seconds: Integer;
  Origin, Position: Int64;
begin
  if (ParamCount < 2) or (ParamCount > 3) or (ParamStr(1) = '') then
    raise EArgumentException.Create('MonitorInput <headphone endpoint ID> <seconds> [app.exe]');
  Seconds:=StrToInt(ParamStr(2));
  if (Seconds < 1) or (Seconds > 86400) then raise ERangeError.Create('Duration must be 1..86400 seconds');
  Source:=nil;
  Output:=nil;
  Router:=nil;
  Bridge:=nil;
  Control:=nil;
  Mixer:=TAudioMixer.Create(Rate, 2, 1);
  try
    Output:=TAudioOutputWASAPI.Create;
    Output.DeviceId:=ParamStr(1);
    Output.ApplyVolumeOnOpen:=False;
    Output.BlockingWrites:=False;
    Output.OpenPCM(Rate, 2, astFloat32);
    Router:=TAudioRouter.Create(Mixer);
    Router.Connect(0, Output);
    Track:=Mixer.AddInput('Monitor');
    Track.GainDb:=-12;
    if ParamCount = 3 then
    begin
      Source:=TAudioInputProcess.Create;
      TAudioInputProcess(Source).Executable:=ParamStr(3);
      if SameText(ParamStr(3), ExtractFileName(ParamStr(0))) then
        raise EArgumentException.Create('Cannot monitor this player');
    end
    else Source:=TAudioInputWASAPI.Create;
    Source.BufferMs:=30;
    Origin:=AudioMonotonicUs;
    Bridge:=TAudioMonitor.Create(Track, Rate, Origin);
    Control:=TAudioRecovery.Create(Source, Bridge);
    Control.AutoReconnect:=False;
    Control.Start;
    Control.AutoReconnect:=True;
    Output.Start;
    Position:=0;
    while Position < Int64(Seconds)*Rate do
    begin
      Control.Poll;
      if AudioMonotonicUs < Origin + 40000 + (Position+Block)*1000000 div Rate then
      begin
        Sleep(1);
        Continue;
      end;
      Router.Render(Position, Block);
      Inc(Position, Block);
    end;
    Writeln('Dropped output frames ', Router.DroppedOutputFrames);
  finally
    Control.Free;
    Source.Free;
    Bridge.Free;
    Router.Free;
    Output.Free;
    Mixer.Free;
  end;
end;

begin
  try
    Monitor;
  except
    on E: Exception do
    begin
      Writeln(E.Message);
      ExitCode:=1;
    end;
  end;
end.
