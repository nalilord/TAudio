program AudioEndpointSmoke;

{$APPTYPE CONSOLE}

{
  TAudio.Endpoint on the machine's real devices: lists them, resolves names
  (exact, a unique part, unknown), and mutes and sets the volume of the first
  playback device, reading each change back; the device's mute and volume are
  restored at the end. Recording devices too when the machine has one.
}

uses
  System.SysUtils,
  System.Math,
  TAudio.Endpoint;

var
  PassCount: Integer = 0;
  FailCount: Integer = 0;

procedure Check(ACondition: Boolean; const AMessage: string);
begin
  if ACondition then
  begin
    Inc(PassCount);
    Writeln('PASS ', AMessage);
  end
  else
  begin
    Inc(FailCount);
    Writeln('FAIL ', AMessage);
  end;
end;

procedure TestFlow(AFlow: TAudioEndpointFlow; const AText: string);
var
  Names: TArray<string>;
  Err, Name, Friendly, Part: string;
  Muted, WasMuted: Boolean;
  Volume, WasVolume: Single;
begin
  if NOT TAudioEndpoint.Names(AFlow, Names, Err) then
  begin
    Check(False, AText + ': list: ' + Err);
    Exit;
  end;
  Writeln('INFO ', AText, ' devices: ', string.Join(', ', Names));
  if Length(Names) = 0 then
  begin
    Writeln('SKIP ', AText, ': no active device');
    Exit;
  end;
  Name:=Names[0];
  Check(TAudioEndpoint.Resolve(UpperCase(Name), AFlow, Friendly, Err) AND (Friendly = Name),
    AText + ': the exact name, any case');
  // The first 8 characters: resolves to this device, or fails as ambiguous.
  Part:=Copy(Name, 1, Min(Length(Name), 8));
  if TAudioEndpoint.Resolve(Part, AFlow, Friendly, Err) then
    Check(Friendly = Name, AText + ': a part of the name (' + Part + ')')
  else
    Check(Pos('more than one', Err) > 0, AText + ': an ambiguous part fails: ' + Err);
  Check(NOT TAudioEndpoint.Resolve('No Such Device 42', AFlow, Friendly, Err) AND (Pos('there are:', Err) > 0) AND
    (Pos(Name, Err) > 0), AText + ': an unknown name fails and lists the devices: ' + Err);

  if NOT TAudioEndpoint.GetMute(Name, AFlow, WasMuted, Err) OR NOT TAudioEndpoint.GetVolume(Name, AFlow, WasVolume, Err) then
  begin
    Check(False, AText + ': read mute and volume: ' + Err);
    Exit;
  end;
  try
    Check(TAudioEndpoint.SetMute(Name, AFlow, NOT WasMuted, Err) AND TAudioEndpoint.GetMute(Name, AFlow, Muted, Err) AND
      (Muted = NOT WasMuted), AText + ': mute changed and read back ' + Err);
    Check(TAudioEndpoint.SetMute(Name, AFlow, WasMuted, Err) AND TAudioEndpoint.GetMute(Name, AFlow, Muted, Err) AND
      (Muted = WasMuted), AText + ': and back ' + Err);
    Check(TAudioEndpoint.SetVolume(Name, AFlow, 0.37, Err) AND TAudioEndpoint.GetVolume(Name, AFlow, Volume, Err) AND
      (Abs(Volume - 0.37) < 0.02), Format('%s: volume 0.37 set and read back (%.3f) %s', [AText, Volume, Err]));
    Check(TAudioEndpoint.SetVolume(Name, AFlow, 1.5, Err) AND TAudioEndpoint.GetVolume(Name, AFlow, Volume, Err) AND
      (Abs(Volume - 1) < 0.001), Format('%s: above 1 is clamped (%.3f)', [AText, Volume]));
  finally
    TAudioEndpoint.SetVolume(Name, AFlow, WasVolume, Err);
    TAudioEndpoint.SetMute(Name, AFlow, WasMuted, Err);
  end;
  Check(TAudioEndpoint.GetVolume(Name, AFlow, Volume, Err) AND (Abs(Volume - WasVolume) < 0.001) AND
    TAudioEndpoint.GetMute(Name, AFlow, Muted, Err) AND (Muted = WasMuted), AText + ': restored');
end;

begin
  ReportMemoryLeaksOnShutdown:=True;
  TestFlow(aefRender, 'playback');
  TestFlow(aefCapture, 'recording');
  Writeln(Format('AudioEndpointSmoke: %d passed, %d failed', [PassCount, FailCount]));
  if FailCount > 0 then
    ExitCode:=1;
end.
