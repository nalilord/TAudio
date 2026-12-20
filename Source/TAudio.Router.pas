unit TAudio.Router;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}

interface

uses SysUtils, TAudio.Mixer, TAudio.Output, TAudio.Recorder, TAudio.ReplayBuffer;

type
  // Borrowed mixer and destinations. Configure and render on one thread.
  TAudioRouter = class
  private type
    TSend = record
      Bus: Integer;
      Output: TAudioOutput;
      Recorder: TAudioRecorder;
      Replay: TAudioReplayBuffer;
    end;
  private
    FMixer: TAudioMixer;
    FSends: array of TSend;
    FDropped: Int64;
    procedure Add(const Send: TSend);
  public
    constructor Create(Mixer: TAudioMixer);
    procedure Connect(Bus: Integer; Output: TAudioOutput); overload;
    procedure Connect(Bus: Integer; Recorder: TAudioRecorder); overload;
    procedure Connect(Bus: Integer; Replay: TAudioReplayBuffer); overload;
    procedure Clear;
    procedure Render(StartFrame: Int64; Frames: Integer);
    property DroppedOutputFrames: Int64 read FDropped;
  end;

implementation

constructor TAudioRouter.Create(Mixer: TAudioMixer);
begin
  inherited Create;
  if Mixer = nil then raise EArgumentException.Create('Missing mixer');
  FMixer:=Mixer;
end;

procedure TAudioRouter.Add(const Send: TSend);
begin
  if (Send.Bus < 0) or (Send.Bus >= FMixer.BusCount) then raise ERangeError.Create('Bus');
  SetLength(FSends, Length(FSends)+1);
  FSends[High(FSends)]:=Send;
end;

procedure TAudioRouter.Connect(Bus: Integer; Output: TAudioOutput);
var
  Send: TSend;
begin
  if (Output = nil) or (Output.SampleType <> astFloat32) or
    (Output.SampleRate <> FMixer.SampleRate) or (Output.Channels <> FMixer.Channels) then
    raise EArgumentException.Create('Open a matching Float32 output first');
  Send:=Default(TSend);
  Send.Bus:=Bus;
  Send.Output:=Output;
  Add(Send);
end;

procedure TAudioRouter.Connect(Bus: Integer; Recorder: TAudioRecorder);
var
  Send: TSend;
begin
  if (Recorder = nil) or (Recorder.SampleRate <> FMixer.SampleRate) or
    (Recorder.Channels <> FMixer.Channels) then raise EArgumentException.Create('Recorder format mismatch');
  Send:=Default(TSend);
  Send.Bus:=Bus;
  Send.Recorder:=Recorder;
  Add(Send);
end;

procedure TAudioRouter.Connect(Bus: Integer; Replay: TAudioReplayBuffer);
var
  Send: TSend;
begin
  if (Replay = nil) or (Replay.SampleRate <> FMixer.SampleRate) or
    (Replay.Channels <> FMixer.Channels) then raise EArgumentException.Create('Replay format mismatch');
  Send:=Default(TSend);
  Send.Bus:=Bus;
  Send.Replay:=Replay;
  Add(Send);
end;

procedure TAudioRouter.Clear;
begin
  FSends:=nil;
end;

procedure TAudioRouter.Render(StartFrame: Int64; Frames: Integer);
var
  Send: TSend;
  Data: PSingle;
  Size, Written: Integer;
begin
  if Frames <= 0 then Exit;
  if Frames > MaxInt div 4 div FMixer.Channels then raise ERangeError.Create('Block size');
  FMixer.Mix(StartFrame, Frames);
  Size:=Frames * FMixer.Channels * 4;
  for Send in FSends do
  begin
    Data:=FMixer.BusData[Send.Bus];
    if Send.Recorder <> nil then Send.Recorder.Write(Data, Frames)
    else if Send.Replay <> nil then Send.Replay.Write(Data, Frames)
    else
    begin
      Written:=Send.Output.Write(PByte(Data), Size);
      Inc(FDropped, (Size-Written) div (4*FMixer.Channels));
    end;
  end;
end;

end.
