unit TAudio.Equalizer;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}
{$POINTERMATH ON}

interface

uses SysUtils, TAudio.Dynamics;

type
  TAudioBandKind = (eqPeak, eqLowPass, eqHighPass, eqLowShelf, eqHighShelf);
  // One biquad per filter. Chain bands with MixerInput.AddFilter.
  TAudioEqualizer = class(TAudioFilter)
  private
    FKind: TAudioBandKind;
    FFreq, FGain, FQ: Double;
    A1, A2, B0, B1, B2: Double;
    Z1, Z2: TArray<Double>;
  protected
    procedure DoProcess(AData: PSingle; AFrames: Integer; ASidechain: PSingle); override;
  public
    constructor Create(Kind: TAudioBandKind; Hz: Double; GainDb: Double = 0; Q: Double = 0.70710678);
    procedure Prepare(ASampleRate, AChannels: Integer); override;
    procedure Reset; override;
  end;

implementation

uses Math;

constructor TAudioEqualizer.Create(Kind: TAudioBandKind; Hz, GainDb, Q: Double);
begin
  inherited Create('EQ');
  if not ((Hz > 0) and (Q > 0) and (Abs(GainDb) <= 120)) then
    raise EArgumentException.Create('Invalid EQ band');
  FKind:=Kind;
  FFreq:=Hz;
  FGain:=GainDb;
  FQ:=Q;
end;

procedure TAudioEqualizer.Prepare(ASampleRate, AChannels: Integer);
var
  W, A, C, Alpha, Beta, A0, Plus, Minus: Double;
begin
  if (FFreq >= ASampleRate / 2) or (AChannels <= 0) then raise ERangeError.Create('EQ format or Nyquist limit');
  inherited;
  W:=2 * Pi * FFreq / ASampleRate;
  A:=Power(10, FGain / 40);
  C:=Cos(W);
  Alpha:=Sin(W) / (2*FQ);
  Beta:=2*Sqrt(A)*Alpha;
  Plus:=A+1;
  Minus:=A-1;
  A0:=1+Alpha;
  A1:=-2*C;
  A2:=1-Alpha;
  case FKind of
    eqLowPass, eqHighPass:
      begin
        if FKind = eqLowPass then B1:=1-C else B1:=-1-C;
        B0:=Abs(B1)/2;
        B2:=B0;
      end;
    eqPeak:
      begin
        B0:=1+Alpha*A;
        B1:=A1;
        B2:=1-Alpha*A;
        A0:=1+Alpha/A;
        A2:=1-Alpha/A;
      end;
    eqLowShelf:
      begin
        B0:=A*(Plus-Minus*C+Beta);
        B1:=2*A*(Minus-Plus*C);
        B2:=A*(Plus-Minus*C-Beta);
        A0:=Plus+Minus*C+Beta;
        A1:=-2*(Minus+Plus*C);
        A2:=Plus+Minus*C-Beta;
      end;
    eqHighShelf:
      begin
        B0:=A*(Plus+Minus*C+Beta);
        B1:=-2*A*(Minus+Plus*C);
        B2:=A*(Plus+Minus*C-Beta);
        A0:=Plus-Minus*C+Beta;
        A1:=2*(Minus-Plus*C);
        A2:=Plus-Minus*C-Beta;
      end;
  end;
  B0:=B0/A0;
  B1:=B1/A0;
  B2:=B2/A0;
  A1:=A1/A0;
  A2:=A2/A0;
end;

procedure TAudioEqualizer.Reset;
begin
  Z1:=nil;
  Z2:=nil;
  SetLength(Z1, FChannels);
  SetLength(Z2, FChannels);
end;

procedure TAudioEqualizer.DoProcess(AData: PSingle; AFrames: Integer; ASidechain: PSingle);
var
  I, C: Integer;
  X, Y: Double;
begin
  for I:=1 to AFrames do
    for C:=0 to FChannels-1 do
    begin
      X:=AData^;
      Y:=B0*X+Z1[C];
      Z1[C]:=B1*X-A1*Y+Z2[C];
      Z2[C]:=B2*X-A2*Y;
      AData^:=Y;
      Inc(AData);
    end;
end;

end.
