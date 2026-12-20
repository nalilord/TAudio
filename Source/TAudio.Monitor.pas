unit TAudio.Monitor;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$MINFPCONSTPREC 64}{$ENDIF}
{$POINTERMATH ON}

interface

uses SysUtils, TAudio.Input, TAudio.Mixer, TAudio.ClockSync, TAudio.Resample;

type
  // One bridge per source. Rebind on each Open before Start. All sources
  // feeding the same mixer share OriginUs. The mixer fills unattended ranges.
  TAudioMonitor = class
  private
    FSync: TAudioClockSync;
    FConvert: TAudioVariableResampler;
    FInput: TAudioMixerInput;
    FOrigin, FNext: Int64;
    FRate: Integer;
    FFirst: Boolean;
    FFloats, FAligned, FConverted: TArray<Single>;
  public
    constructor Create(Input: TAudioMixerInput; MixerRate: Integer; OriginUs: Int64);
    destructor Destroy; override;
    procedure Prepare(Source: TAudioInput);
    procedure Receive(Sender: TObject; const Packet: TAudioInputPacket);
  end;

implementation

uses TAudio.Types;

constructor TAudioMonitor.Create(Input: TAudioMixerInput; MixerRate: Integer; OriginUs: Int64);
begin
  inherited Create;
  if (Input = nil) or (MixerRate <= 0) then raise EArgumentException.Create('Monitor destination');
  FInput:=Input;
  FRate:=MixerRate;
  FOrigin:=OriginUs;
end;

destructor TAudioMonitor.Destroy;
begin
  FSync.Free;
  FConvert.Free;
  inherited;
end;

procedure TAudioMonitor.Prepare(Source: TAudioInput);
begin
  FreeAndNil(FSync);
  FreeAndNil(FConvert);
  FFirst:=True;
  FSync:=TAudioClockSync.Create(Source.Channels, Source.SampleRate);
  if Source.SampleRate <> FRate then
  begin
    FConvert:=TAudioVariableResampler.Create(Source.Channels);
    FConvert.Step:=Source.SampleRate / FRate;
  end;
end;

procedure TAudioMonitor.Receive(Sender: TObject; const Packet: TAudioInputPacket);
var
  Source: TAudioInput;
  P: PSingle;
  N, I: Integer;
begin
  if Packet.Frames <= 0 then Exit;
  Source:=Sender as TAudioInput;
  if FSync = nil then raise EInvalidOpException.Create('Prepare the monitor before Start');
  N:=Packet.Frames * Source.Channels;
  if Source.SampleType = astFloat32 then P:=PSingle(Packet.Data)
  else
  begin
    if Length(FFloats) < N then SetLength(FFloats, N);
    P:=@FFloats[0];
    case Source.SampleType of
      astInt16: for I:=0 to N-1 do P[I]:=PSmallInt(Packet.Data)[I] / 32768;
      astInt32: for I:=0 to N-1 do P[I]:=PInteger(Packet.Data)[I] / 2147483648.0;
      astUInt8: for I:=0 to N-1 do P[I]:=(Packet.Data[I]-128) / 128;
    end;
  end;
  N:=FSync.Push(P, Packet.Frames, Packet.CaptureTimeUs, FAligned, 0,
    not Packet.TimestampError, Packet.Discontinuity);
  if N <= 0 then Exit;
  if FFirst then
  begin
    FNext:=Round((FSync.OriginUs-FOrigin) * (FRate / 1000000.0));
    FFirst:=False;
  end;
  P:=@FAligned[0];
  if FConvert <> nil then
  begin
    N:=FConvert.Process(P, N, FConverted);
    if N <= 0 then Exit;
    P:=@FConverted[0];
  end;
  FInput.Write(P, N, Source.Channels, FNext);
  Inc(FNext, N);
end;

end.
