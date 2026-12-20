unit TAudio.Silence;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}
{$POINTERMATH ON}

interface

uses Classes;

type
  // Linked peak detector. Edges occur on the triggering frame, even when
  // both transitions happen within a single call to Process.
  TAudioSilence = class
  private
    FChannels, FHold, FRemaining: Integer;
    FOpen, FClose: Double;
    FActive: Boolean;
    FPosition: Int64;
  public
    OnSound, OnSilence: TNotifyEvent;
    constructor Create(Rate, Channels: Integer; ThresholdDb: Double = -50;
      HoldMs: Double = 500; HysteresisDb: Double = 3);
    procedure Reset;
    procedure Process(Data: PSingle; Frames: Integer);
    property Active: Boolean read FActive;
    property Position: Int64 read FPosition;
  end;

implementation

uses Math, SysUtils;

constructor TAudioSilence.Create(Rate, Channels: Integer; ThresholdDb, HoldMs, HysteresisDb: Double);
begin
  inherited Create;
  if (Rate <= 0) or (Channels <= 0) or (HoldMs < 0) or (HysteresisDb < 0) then
    raise ERangeError.Create('Silence detector parameters');
  FChannels:=Channels;
  FHold:=Round(Rate * HoldMs / 1000);
  FOpen:=Power(10, ThresholdDb / 20);
  FClose:=Power(10, (ThresholdDb-HysteresisDb) / 20);
end;

procedure TAudioSilence.Reset;
begin
  FPosition:=0;
  FActive:=False;
  FRemaining:=0;
end;

procedure TAudioSilence.Process(Data: PSingle; Frames: Integer);
var
  I, C: Integer;
  Peak: Double;
begin
  for I:=1 to Frames do
  begin
    Peak:=0;
    for C:=1 to FChannels do
    begin
      if Abs(Data^) > Peak then Peak:=Abs(Data^);
      Inc(Data);
    end;
    if (Peak >= FOpen) or (FActive and (Peak >= FClose)) then
    begin
      FRemaining:=FHold;
      if not FActive then
      begin
        FActive:=True;
        if Assigned(OnSound) then OnSound(Self);
      end;
    end
    else if FActive then
    begin
      Dec(FRemaining);
      if FRemaining <= 0 then
      begin
        FActive:=False;
        if Assigned(OnSilence) then OnSilence(Self);
      end;
    end;
    Inc(FPosition);
  end;
end;

end.
