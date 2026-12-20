unit TAudio.MediaPublisher;

interface

uses Winapi.Windows, Winapi.Media, Winapi.CommonTypes, TAudio.WinRT;

type
  TAudioMediaButton = (mbPlay, mbPause, mbStop, mbRecord, mbForward, mbRewind,
    mbNext, mbPrevious, mbChannelUp, mbChannelDown);

  TAudioMediaPublisher = class(TAudioWinRT)
  private
    FControls: ISystemMediaTransportControls;
    FHandler: IUnknown;
    FToken: EventRegistrationToken;
    FRegistered: Boolean;
  public
    constructor Create(Window: HWND);
    destructor Destroy; override;
    procedure Publish(const Title, Artist, AlbumArtist: string; Playing: Boolean);
    procedure SetPlaying(Playing: Boolean);
    function ReadButton(out Button: TAudioMediaButton): Boolean;
  end;

implementation

uses Winapi.WinRT, System.Win.ComObj, System.SysUtils, System.SyncObjs;

type
  ITransportInterop = interface(IInspectable)
    ['{DDB0472D-C911-4A1F-86D9-DC3D71A95F5A}']
    function GetForWindow(Window: HWND; const Id: TGUID; out Controls: ISystemMediaTransportControls): HRESULT; stdcall;
  end;
  IButtonHandler = TypedEventHandler_2__ISystemMediaTransportControls__ISystemMediaTransportControlsButtonPressedEventArgs;
  IButtons = interface
    ['{E20ACFC4-4B29-4FBC-A32A-597AB932A532}']
    function Pop(out Button: TAudioMediaButton): Boolean;
  end;

  // No pointer back to the publisher. A late WinRT callback owns its queue.
  TButtonQueue = class(TInterfacedObject, IButtonHandler, IButtons)
  private
    FLock: TCriticalSection;
    FItems: array[0..31] of TAudioMediaButton;
    FHead, FCount: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Invoke(Sender: ISystemMediaTransportControls; Args: ISystemMediaTransportControlsButtonPressedEventArgs); safecall;
    function Pop(out Button: TAudioMediaButton): Boolean;
  end;

constructor TButtonQueue.Create;
begin
  inherited;
  FLock:=TCriticalSection.Create;
end;

destructor TButtonQueue.Destroy;
begin
  FLock.Free;
  inherited;
end;

procedure TButtonQueue.Invoke(Sender: ISystemMediaTransportControls; Args: ISystemMediaTransportControlsButtonPressedEventArgs);
var
  Button: TAudioMediaButton;
begin
  Button:=TAudioMediaButton(Args.Button);
  FLock.Enter;
  try
    if FCount = Length(FItems) then Exit;
    FItems[(FHead + FCount) mod Length(FItems)]:=Button;
    Inc(FCount);
  finally
    FLock.Leave;
  end;
end;

function TButtonQueue.Pop(out Button: TAudioMediaButton): Boolean;
begin
  FLock.Enter;
  try
    Result:=FCount > 0;
    if not Result then Exit;
    Button:=FItems[FHead];
    FHead:=(FHead+1) mod Length(FItems);
    Dec(FCount);
  finally
    FLock.Leave;
  end;
end;

constructor TAudioMediaPublisher.Create(Window: HWND);
var
  Factory: ITransportInterop;
begin
  inherited Create;
  if not IsWindow(Window) then raise EArgumentException.Create('A player window is required');
  Factory:=AudioFactory('Windows.Media.SystemMediaTransportControls', ITransportInterop) as ITransportInterop;
  OleCheck(Factory.GetForWindow(Window, ISystemMediaTransportControls, FControls));
  FHandler:=TButtonQueue.Create;
  FToken:=FControls.add_ButtonPressed(FHandler as IButtonHandler);
  FRegistered:=True;
  FControls.IsPlayEnabled:=True;
  FControls.IsPauseEnabled:=True;
  FControls.IsStopEnabled:=True;
  FControls.IsNextEnabled:=True;
  FControls.IsPreviousEnabled:=True;
  FControls.IsEnabled:=True;
end;

destructor TAudioMediaPublisher.Destroy;
begin
  try
    if FRegistered then
    try
      FControls.remove_ButtonPressed(FToken);
      FControls.IsEnabled:=False;
    except
      on E: EOleSysError do ; // window destroyed
    end;
  finally
    FHandler:=nil;
    FControls:=nil;
    inherited;
  end;
end;

function TAudioMediaPublisher.ReadButton(out Button: TAudioMediaButton): Boolean;
begin
  Result:=(FHandler as IButtons).Pop(Button);
end;

procedure TAudioMediaPublisher.SetPlaying(Playing: Boolean);
begin
  if Playing then FControls.PlaybackStatus:=MediaPlaybackStatus.Playing
  else FControls.PlaybackStatus:=MediaPlaybackStatus.Paused;
end;

procedure TAudioMediaPublisher.Publish(const Title, Artist, AlbumArtist: string; Playing: Boolean);
var
  D: ISystemMediaTransportControlsDisplayUpdater;
  H: HSTRING;
begin
  D:=FControls.DisplayUpdater;
  D.&Type:=MediaPlaybackType.Music;
  H:=NewHString(Title);
  try D.MusicProperties.Title:=H; finally WindowsDeleteString(H); end;
  H:=NewHString(Artist);
  try D.MusicProperties.Artist:=H; finally WindowsDeleteString(H); end;
  H:=NewHString(AlbumArtist);
  try D.MusicProperties.AlbumArtist:=H; finally WindowsDeleteString(H); end;
  D.Update;
  SetPlaying(Playing);
end;

end.
