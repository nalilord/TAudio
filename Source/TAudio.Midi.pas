unit TAudio.Midi;

interface

uses Winapi.Windows, Winapi.Messages, Winapi.MMSystem, System.Classes, TAudio.Mixer;

type
  TAudioMidiEvent = procedure(Sender: TObject; Channel, Controller, Value: Byte) of object;

  // WinMM posts short messages to a private window on the opening thread.
  TAudioMidi = class
  private
    FHandle: HMIDIIN;
    FWindow: HWND;
    FBindings: array[0..15, 0..127] of TAudioMixerInput;
    procedure MessageProc(var Msg: TMessage);
  public
    OnControl: TAudioMidiEvent;
    class function Names: TArray<string>; static;
    destructor Destroy; override;
    procedure Open(Index: Cardinal);
    procedure Close;
    procedure BindGain(Channel, Controller: Byte; Input: TAudioMixerInput);
    procedure DispatchShort(Data: Cardinal);
  end;

implementation

uses System.SysUtils;

procedure Check(Code: MMRESULT);
begin
  if Code <> MMSYSERR_NOERROR then raise EOSError.CreateFmt('WinMM MIDI error %d', [Code]);
end;

class function TAudioMidi.Names: TArray<string>;
var
  I: Integer;
  Caps: TMidiInCaps;
begin
  SetLength(Result, midiInGetNumDevs);
  for I:=0 to High(Result) do
  begin
    Check(midiInGetDevCaps(I, @Caps, SizeOf(Caps)));
    Result[I]:=Caps.szPname;
  end;
end;

procedure TAudioMidi.Open(Index: Cardinal);
begin
  Close;
  FWindow:=AllocateHWnd(MessageProc);
  try
    Check(midiInOpen(@FHandle, Index, FWindow, 0, CALLBACK_WINDOW));
    Check(midiInStart(FHandle));
  except
    Close;
    raise;
  end;
end;

procedure TAudioMidi.Close;
begin
  if FHandle <> 0 then
  begin
    midiInStop(FHandle);
    midiInReset(FHandle);
    midiInClose(FHandle);
    FHandle:=0;
  end;
  if FWindow <> 0 then DeallocateHWnd(FWindow);
  FWindow:=0;
end;

destructor TAudioMidi.Destroy;
begin
  Close;
  inherited;
end;

procedure TAudioMidi.BindGain(Channel, Controller: Byte; Input: TAudioMixerInput);
begin
  if (Channel > 15) or (Controller > 127) then raise ERangeError.Create('MIDI channel or controller');
  FBindings[Channel, Controller]:=Input;
end;

procedure TAudioMidi.DispatchShort(Data: Cardinal);
var
  Ch, CC, Value: Byte;
begin
  if (Data and $F0) <> $B0 then Exit;
  Ch:=Data and 15;
  CC:=(Data shr 8) and 127;
  Value:=(Data shr 16) and 127;
  if FBindings[Ch, CC] <> nil then FBindings[Ch, CC].Gain:=Value / 127;
  if Assigned(OnControl) then OnControl(Self, Ch, CC, Value);
end;

procedure TAudioMidi.MessageProc(var Msg: TMessage);
begin
  if (Msg.Msg = MM_MIM_DATA) and (Msg.WParam = NativeUInt(FHandle)) then
    DispatchShort(Cardinal(Msg.LParam))
  else
    Msg.Result:=DefWindowProc(FWindow, Msg.Msg, Msg.WParam, Msg.LParam);
end;

end.
