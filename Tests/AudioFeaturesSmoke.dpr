program AudioFeaturesSmoke;
{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ELSE}{$APPTYPE CONSOLE}{$ENDIF}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Classes, Math, TAudio.Types, TAudio.Input, TAudio.Mixer, TAudio.Router, TAudio.Monitor,
  TAudio.Scene, TAudio.Recorder, TAudio.ReplayBuffer, TAudio.Gate, TAudio.Silence,
  TAudio.Equalizer, TAudio.Spectrum;

procedure Check(Value: Boolean; const Msg: string);
begin
  if not Value then raise Exception.Create(Msg);
  Writeln('PASS ', Msg);
end;

function ReadFileBytes(const Name: string): TBytes;
var
  F: TFileStream;
begin
  Result:=nil;
  F:=TFileStream.Create(Name, fmOpenRead);
  try
    SetLength(Result, F.Size);
    F.ReadBuffer(Result[0], Length(Result));
  finally
    F.Free;
  end;
end;

procedure TestRecording(const Base: string);
var
  A: array[0..9] of Single;
  B: TArray<Single>;
  Data: TBytes;
  Replay: TAudioReplayBuffer;
  Writer: TAudioRecorder;
  Trigger: TAudioTriggeredRecorder;
  I: Integer;
begin
  for I:=0 to 9 do A[I]:=I / 10;
  Writer:=TAudioRecorder.Create(Base+'.wav', 48000, 2, 3);
  try
    Writer.Write(@A, 5);
    Check((Writer.Part = 2) and (Writer.Frames = 5), 'split at exact frame');
  finally
    Writer.Free;
  end;
  Data:=ReadFileBytes(Base+'.wav');
  Check((Length(Data) = 116) and (Data[0] = 82) and (Data[4] = 108) and
    (Data[80] = 3) and (Data[88] = 24), 'WAV header');
  Data:=ReadFileBytes(Base+'.0002.wav');
  Check((Length(Data) = 108) and (PSingle(@Data[92])^ = A[6]), 'second part samples');
  Writer:=TAudioRecorder.Create(Base+'.rf64', 48000, 2, 0, True);
  try
    Writer.Write(@A, 5);
  finally
    Writer.Free;
  end;
  Data:=ReadFileBytes(Base+'.rf64');
  Check((Data[1] = 70) and (Data[12] = 100) and (Data[20] = 124) and (Data[28] = 40)
    and (Data[36] = 5) and (Data[88] = 255), 'RF64 ds64 sizes and frame count');
  Trigger:=TAudioTriggeredRecorder.Create(Base+'.clip.wav', 1000, 1, -20, 2);
  try
    FillChar(A, SizeOf(A), 0);
    A[1]:=1;
    A[5]:=1;
    Trigger.Write(@A, 2);
    Trigger.Write(@A[2], 8);
    Data:=ReadFileBytes(Base+'.clip.0001.wav');
    Check((Trigger.Clips = 2) and (Length(Data) = 104) and (PSingle(@Data[92])^ = 1),
      'trigger boundaries within and across blocks');
  finally
    Trigger.Free;
  end;
  for I:=0 to 9 do A[I]:=I / 10;
  Replay:=TAudioReplayBuffer.Create(48000, 2, 3);
  try
    Replay.Write(@A, 2);
    Replay.Write(@A[4], 3);
    B:=Replay.Snapshot;
    Check((Length(B) = 6) and (B[0] = A[4]) and (B[5] = A[9]), 'replay wrap');
    Replay.Clear;
    Replay.Write(@A, 5);
    Replay.Save(Base+'.wav');
    Data:=ReadFileBytes(Base+'.wav');
    Check(PSingle(@Data[92])^ = A[4], 'oversized replay packet keeps tail');
  finally
    Replay.Free;
  end;
end;

procedure TestMixer(const Base: string);
var
  M: TAudioMixer;
  A: TAudioMixerInput;
  R: TAudioRouter;
  Left, Right: TAudioReplayBuffer;
  Devices: TStringList;
  Samples: array[0..31] of Single;
  I: Integer;
begin
  M:=TAudioMixer.Create(48000, 1, 2);
  R:=TAudioRouter.Create(M);
  Left:=TAudioReplayBuffer.Create(48000, 1, 32);
  Right:=TAudioReplayBuffer.Create(48000, 1, 32);
  Devices:=TStringList.Create;
  try
    A:=M.AddInput('application');
    A.SetBusSends(3, [0.5, 0.25]);
    A.Gain:=0.5;
    A.ActiveGain:=0.5;
    A.Muted:=True;
    Devices.Add('monitor=example');
    TAudioScene.Save(M, Base, Devices);
    Devices.Clear;
    A.Muted:=False;
    A.Gain:=0;
    A.SetBusSends(0, [0,0]);
    TAudioScene.Load(M, Base, Devices);
    Check(A.Muted and (A.Gain = 0.5) and (A.ActiveGain = 0.5) and
      (A.BusGain(1) = 0.25) and (A.BusMask = 3) and (Devices.Values['monitor'] = 'example'), 'scene round trip');
    A.Muted:=False;
    R.Connect(0, Left);
    R.Connect(1, Right);
    for I:=0 to High(Samples) do Samples[I]:=1;
    A.Write(@Samples, 32, 1, 0);
    R.Render(0, 32);
    Check((Abs(Left.Snapshot[31]-0.125) < 0.001) and (Abs(Right.Snapshot[31]-0.0625) < 0.001),
      'independent bus destinations');
    R.Render(32, 32);
    Check(Left.Snapshot[0] = 0, 'missing source yields silence');
    Devices.Text:='invalid';
    Devices.SaveToFile(Base);
    try
      TAudioScene.Load(M, Base);
      Check(False, 'invalid scene accepted');
    except
      on E: EConvertError do Check(A.Gain = 0.5, 'invalid scene rejected without changes');
    end;
  finally
    Devices.Free;
    Left.Free;
    Right.Free;
    R.Free;
    M.Free;
  end;
end;

type
  TTestSource = class(TAudioInput)
    procedure Open; override;
    procedure Start; override;
    procedure Stop; override;
    procedure Close; override;
  end;

procedure TTestSource.Open;
begin
  Channels:=1;
  SampleRate:=48000;
  SampleType:=astInt16;
  BitsPerSample:=16;
end;

procedure TTestSource.Start;
begin
end;

procedure TTestSource.Stop;
begin
end;

procedure TTestSource.Close;
begin
end;

procedure TestMonitor;
var
  M: TAudioMixer;
  B: TAudioMonitor;
  S: TTestSource;
  Packet: TAudioInputPacket;
  Data: array[0..479] of SmallInt;
  I: Integer;
begin
  M:=TAudioMixer.Create(48000, 1, 1);
  S:=TTestSource.Create;
  B:=TAudioMonitor.Create(M.AddInput('source'), 48000, 1000000);
  try
    S.Open;
    B.Prepare(S);
    for I:=0 to High(Data) do Data[I]:=16384;
    Packet:=Default(TAudioInputPacket);
    Packet.Data:=@Data[0];
    Packet.Frames:=Length(Data);
    Packet.TimestampError:=True;
    B.Receive(S, Packet);
    Packet.TimestampError:=False;
    Packet.CaptureTimeUs:=1010000;
    B.Receive(S, Packet);
    M.Mix(0, 480);
    Check(M.BusData[0]^ = 0, 'monitor waits for valid timestamp');
    M.Mix(580, 100);
    Check(Abs(M.BusData[0]^-0.5) < 0.0001, 'Int16 capture aligned and converted');
    S.SampleRate:=44100;
    B.Prepare(S);
    Packet.CaptureTimeUs:=1100000;
    B.Receive(S, Packet);
    M.Mix(4900, 100);
    Check(Abs(M.BusData[0]^-0.5) < 0.0001, 'monitor re-anchors after format change');
  finally
    B.Free;
    S.Free;
    M.Free;
  end;
end;

procedure TestDSP;
var
  S: TAudioSpectrum;
  Eq: TAudioEqualizer;
  Gate: TAudioGate;
  Detector: TAudioSilence;
  Samples, Side: array[0..1023] of Single;
  I: Integer;
begin
  S:=TAudioSpectrum.Create(48000, 1024);
  Eq:=TAudioEqualizer.Create(eqPeak, 1500, 6);
  Gate:=TAudioGate.Create;
  Detector:=TAudioSilence.Create(1000, 1, -20, 3);
  try
    for I:=0 to High(Samples) do Samples[I]:=0.25*Sin(2*Pi*32*I/1024);
    S.Analyze(@Samples);
    Check((Abs(S.Bins[32]-0.25) < 0.00001) and (S.BandPeak(2000, 8000) < 0.00001), 'FFT bin level and band');
    Eq.Prepare(48000, 1);
    Eq.Process(@Samples, 1024, nil);
    S.Analyze(@Samples);
    Check(Abs(S.Bins[32]-0.25*Power(10, 0.3)) < 0.001, 'parametric center gain');
    Gate.AttackMs:=0;
    Gate.ReleaseMs:=0;
    Gate.HoldMs:=2;
    Gate.Prepare(1000, 1);
    FillChar(Side, SizeOf(Side), 0);
    Side[1]:=1;
    for I:=0 to 4 do Samples[I]:=1;
    Gate.Process(@Samples, 5, @Side);
    Check((Samples[0] < 0.001) and (Samples[1] = 1) and (Samples[3] = 1) and
      (Samples[4] < 0.001), 'gate sidechain and hold');
    Detector.Process(@Side, 4);
    Check(Detector.Active, 'silence hold crosses blocks');
    Detector.Process(@Side[4], 1);
    Check(not Detector.Active, 'silence threshold');
  finally
    Detector.Free;
    Gate.Free;
    Eq.Free;
    S.Free;
  end;
end;

var
  Base: string;
  Id: TGUID;
begin
  CreateGUID(Id);
  Base:=ExtractFilePath(ParamStr(0))+GUIDToString(Id);
  try
    TestRecording(Base);
    TestMixer(Base);
    TestMonitor;
    TestDSP;
  finally
    DeleteFile(Base);
    DeleteFile(Base+'.clip.0001.wav');
    DeleteFile(Base+'.clip.0002.wav');
    DeleteFile(Base+'.wav');
    DeleteFile(Base+'.0002.wav');
    DeleteFile(Base+'.rf64');
  end;
end.
