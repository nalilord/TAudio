unit TAudio.Gate;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}
{$POINTERMATH ON}

interface

uses TAudio.Dynamics;

type
  TAudioGate = class(TAudioFilter)
  private
    FOpen: Boolean;
    FHold: Int64;
    FGain: Double;
  protected
    procedure DoProcess(AData: PSingle; AFrames: Integer; ASidechain: PSingle); override;
  public
    // Ratio = 0 for a gate, >= 1 for downward expansion.
    ThresholdDb, HysteresisDb, RangeDb, Ratio, AttackMs, HoldMs, ReleaseMs: Double;
    constructor Create(const AName: string = '');
    procedure Reset; override;
  end;

implementation

uses Math, SysUtils;

constructor TAudioGate.Create(const AName: string);
begin
  inherited Create(AName);
  ThresholdDb:=-45;
  HysteresisDb:=4;
  RangeDb:=80;
  AttackMs:=2;
  HoldMs:=80;
  ReleaseMs:=120;
end;

procedure TAudioGate.Reset;
begin
  FOpen:=False;
  FHold:=0;
  FGain:=Power(10, -RangeDb / 20);
end;

procedure TAudioGate.DoProcess(AData: PSingle; AFrames: Integer; ASidechain: PSingle);
var
  Frame, C: Integer;
  Peak, Target, OpenLevel, CloseLevel, FloorGain, Attack, Release, R: Double;
  HoldFrames: Int64;

  function Coeff(Ms: Double): Double;
  begin
    if Ms <= 0 then Exit(0);
    Result:=Exp(-1000 / (Ms * FSampleRate));
  end;

begin
  R:=Ratio;
  if (FSampleRate <= 0) or ((R <> 0) and (R < 1)) or (RangeDb < 0) then
    raise EArgumentException.Create('Gate format or ratio');
  if ASidechain = nil then ASidechain:=AData;
  OpenLevel:=Power(10, ThresholdDb / 20);
  CloseLevel:=OpenLevel * Power(10, -Max(0.0, HysteresisDb) / 20);
  FloorGain:=Power(10, -RangeDb / 20);
  Attack:=Coeff(AttackMs);
  Release:=Coeff(ReleaseMs);
  HoldFrames:=Round(HoldMs * FSampleRate / 1000);
  for Frame:=1 to AFrames do
  begin
    Peak:=0;
    for C:=0 to FChannels-1 do
      if Abs(ASidechain[C]) > Peak then Peak:=Abs(ASidechain[C]);
    Inc(ASidechain, FChannels);
    if Peak >= OpenLevel then FOpen:=True;
    if FOpen and (Peak >= CloseLevel) then FHold:=HoldFrames
    else if FHold > 0 then Dec(FHold)
    else FOpen:=False;
    if FOpen or (R = 1) then Target:=1
    else if (R = 0) or (Peak = 0) then Target:=FloorGain
    else Target:=Max(FloorGain, Power(Peak / OpenLevel, R-1));
    if Target > FGain then FGain:=Target + Attack * (FGain-Target)
    else FGain:=Target + Release * (FGain-Target);
    for C:=1 to FChannels do
    begin
      AData^:=AData^ * FGain;
      Inc(AData);
    end;
  end;
end;

end.
