unit TAudio.ReplayBuffer;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}
{$POINTERMATH ON}

interface

uses SysUtils, SyncObjs;

type
  TAudioReplayBuffer = class
  private
    FLock: TCriticalSection;
    FRing: TArray<Single>;
    FRate, FChannels, FCapacity, FHead, FCount: Integer;
  public
    constructor Create(Rate, Channels, CapacityFrames: Integer);
    destructor Destroy; override;
    procedure Write(Data: PSingle; Frames: Integer);
    function Snapshot: TArray<Single>;
    procedure Save(const Path: string);
    procedure Clear;
    property SampleRate: Integer read FRate;
    property Channels: Integer read FChannels;
  end;

implementation

uses Math, TAudio.Recorder;

constructor TAudioReplayBuffer.Create(Rate, Channels, CapacityFrames: Integer);
begin
  inherited Create;
  if (Rate <= 0) or (Channels <= 0) or (CapacityFrames <= 0) or
    (Int64(Channels)*CapacityFrames > MaxInt div 4) then raise ERangeError.Create('Replay capacity');
  FLock:=TCriticalSection.Create;
  FRate:=Rate;
  FChannels:=Channels;
  FCapacity:=CapacityFrames;
  SetLength(FRing, FCapacity * Channels);
end;

destructor TAudioReplayBuffer.Destroy;
begin
  FLock.Free;
  inherited;
end;

procedure TAudioReplayBuffer.Clear;
begin
  FLock.Enter;
  try
    FCount:=0;
    FHead:=0;
  finally
    FLock.Leave;
  end;
end;

procedure TAudioReplayBuffer.Write(Data: PSingle; Frames: Integer);
var
  N: Integer;
begin
  if Frames = 0 then Exit;
  if (Frames < 0) or (Data = nil) or (Frames > MaxInt div FChannels) then
    raise ERangeError.Create('Replay input');
  if Frames > FCapacity then
  begin
    Inc(Data, (Frames - FCapacity) * FChannels);
    Frames:=FCapacity;
  end;
  FLock.Enter;
  try
    N:=Min(Frames, FCapacity-FHead);
    Move(Data^, FRing[FHead*FChannels], N*FChannels*4);
    if N < Frames then Move(Data[N*FChannels], FRing[0], (Frames-N)*FChannels*4);
    FHead:=(FHead+Frames) mod FCapacity;
    FCount:=Min(FCapacity, FCount+Frames);
  finally
    FLock.Leave;
  end;
end;

function TAudioReplayBuffer.Snapshot: TArray<Single>;
var
  First, N: Integer;
begin
  Result:=nil;
  FLock.Enter;
  try
    if FCount = 0 then Exit;
    SetLength(Result, FCount*FChannels);
    First:=(FHead+FCapacity-FCount) mod FCapacity;
    N:=Min(FCount, FCapacity-First);
    Move(FRing[First*FChannels], Result[0], N*FChannels*4);
    if N < FCount then Move(FRing[0], Result[N*FChannels], (FCount-N)*FChannels*4);
  finally
    FLock.Leave;
  end;
end;

procedure TAudioReplayBuffer.Save(const Path: string);
var
  Samples: TArray<Single>;
  Recorder: TAudioRecorder;
begin
  Samples:=Snapshot;
  Recorder:=TAudioRecorder.Create(Path, FRate, FChannels);
  try
    if Length(Samples) > 0 then Recorder.Write(@Samples[0], Length(Samples) div FChannels);
  finally
    Recorder.Free;
  end;
end;

end.
