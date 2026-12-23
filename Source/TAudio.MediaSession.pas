unit TAudio.MediaSession;

interface

uses System.Classes, System.SysUtils, Winapi.Media, TAudio.WinRT;

type
  TMediaState = (msClosed, msOpened, msChanging, msStopped, msPlaying, msPaused);
  TMediaRepeat = (mrNone, mrTrack, mrList);
  TMediaCommand = (mcPlay, mcPause, mcStop, mcToggle, mcNext, mcPrevious,
    mcSeek, mcSpeed, mcShuffle, mcRepeat, mcForward, mcRewind, mcRecord, mcChannelUp, mcChannelDown);

  TAudioMediaSession = record
  private
    FSession: Control_IGlobalSystemMediaTransportControlsSession;
    FProperties: Control_IGlobalSystemMediaTransportControlsSessionMediaProperties;
    FPosition, FAnchor, FTimestamp: Int64;
    function GetPosition: Int64;
    procedure Load(const Source: Control_IGlobalSystemMediaTransportControlsSession);
  public
    AppId, Title, Artist, AlbumTitle, AlbumArtist, Subtitle: string;
    TrackNumber, TrackCount: Integer;
    State: TMediaState;
    StartUs, DurationUs, MinSeekUs, MaxSeekUs: Int64;
    Rate: Double;
    Shuffle: Boolean;
    RepeatMode: TMediaRepeat;
    Commands: set of TMediaCommand;
    function Available: Boolean;
    function Artwork: TBytes;
    function Execute(Command: TMediaCommand; Value: Double = 0): Boolean;
    function PlayPause: Boolean;
    function Previous: Boolean;
    function Next: Boolean;
    function SeekUs(Position: Int64): Boolean;
    property PositionUs: Int64 read GetPosition;
  end;

  TAudioMediaSessionManager = class(TAudioWinRT)
  private
    FManager: Control_IGlobalSystemMediaTransportControlsSessionManager;
    FCurrent: TAudioMediaSession;
    FSessions: TArray<TAudioMediaSession>;
  public
    OnSessionsChanged, OnCurrentSessionChanged, OnMediaChanged, OnPlaybackChanged,
      OnTimelineChanged: TNotifyEvent;
    destructor Destroy; override;
    procedure Start;
    procedure Poll;
    property CurrentSession: TAudioMediaSession read FCurrent;
    property Sessions: TArray<TAudioMediaSession> read FSessions;
  end;

implementation

uses Winapi.Windows, Winapi.Foundation, Winapi.CommonTypes, Winapi.Storage.Streams,
  System.Math, System.Win.ComObj, TAudio.Clock;

type
  IBufferBytes = interface(IUnknown)
    ['{905A0FEF-BC53-11DF-8C49-001E4FC686DA}']
    function Buffer(out Data: PByte): HRESULT; stdcall;
  end;

procedure Await(const Operation: IUnknown);
var
  Info: IAsyncInfo;
  Deadline: UInt64;
begin
  Info:=Operation as IAsyncInfo;
  Deadline:=GetTickCount64 + 5000;
  while Info.Status = AsyncStatus.Started do
  begin
    if GetTickCount64 >= Deadline then
    begin
      Info.Cancel;
      raise EAbort.Create('Media operation timed out');
    end;
    Sleep(1);
  end;
  if Info.Status = AsyncStatus.Canceled then raise EAbort.Create('Media operation canceled');
  OleCheck(Info.ErrorCode);
end;

procedure TAudioMediaSession.Load(const Source: Control_IGlobalSystemMediaTransportControlsSession);
var
  Op: IAsyncOperation_1__Control_IGlobalSystemMediaTransportControlsSessionMediaProperties;
  Info: Control_IGlobalSystemMediaTransportControlsSessionPlaybackInfo;
  C: Control_IGlobalSystemMediaTransportControlsSessionPlaybackControls;
  Time: Control_IGlobalSystemMediaTransportControlsSessionTimelineProperties;
  Now: TFileTime;
begin
  Self:=Default(TAudioMediaSession);
  FSession:=Source;
  if Source = nil then Exit;
  AppId:=TakeHString(Source.SourceAppUserModelId);
  Op:=Source.TryGetMediaPropertiesAsync;
  Await(Op);
  FProperties:=Op.GetResults;
  if FProperties <> nil then
  begin
    Title:=TakeHString(FProperties.Title);
    Artist:=TakeHString(FProperties.Artist);
    AlbumTitle:=TakeHString(FProperties.AlbumTitle);
    AlbumArtist:=TakeHString(FProperties.AlbumArtist);
    Subtitle:=TakeHString(FProperties.Subtitle);
    TrackNumber:=FProperties.TrackNumber;
    TrackCount:=FProperties.AlbumTrackCount;
  end;
  Rate:=1;
  Info:=Source.GetPlaybackInfo;
  if Info = nil then Exit;
  State:=TMediaState(Info.PlaybackStatus);
  if Info.PlaybackRate <> nil then Rate:=Info.PlaybackRate.Value;
  if Info.IsShuffleActive <> nil then Shuffle:=Info.IsShuffleActive.Value;
  if Info.AutoRepeatMode <> nil then RepeatMode:=TMediaRepeat(Info.AutoRepeatMode.Value);
  C:=Info.Controls;
  if C <> nil then
  begin
    if C.IsPlayEnabled then Include(Commands, mcPlay);
    if C.IsPauseEnabled then Include(Commands, mcPause);
    if C.IsStopEnabled then Include(Commands, mcStop);
    if C.IsPlayPauseToggleEnabled then Include(Commands, mcToggle);
    if C.IsNextEnabled then Include(Commands, mcNext);
    if C.IsPreviousEnabled then Include(Commands, mcPrevious);
    if C.IsPlaybackPositionEnabled then Include(Commands, mcSeek);
    if C.IsPlaybackRateEnabled then Include(Commands, mcSpeed);
    if C.IsShuffleEnabled then Include(Commands, mcShuffle);
    if C.IsRepeatEnabled then Include(Commands, mcRepeat);
    if C.IsFastForwardEnabled then Include(Commands, mcForward);
    if C.IsRewindEnabled then Include(Commands, mcRewind);
    if C.IsRecordEnabled then Include(Commands, mcRecord);
    if C.IsChannelUpEnabled then Include(Commands, mcChannelUp);
    if C.IsChannelDownEnabled then Include(Commands, mcChannelDown);
  end;
  Time:=Source.GetTimelineProperties;
  if Time = nil then Exit;
  StartUs:=Time.StartTime.Duration div 10;
  DurationUs:=Max(Int64(0), Time.EndTime.Duration div 10 - StartUs);
  MinSeekUs:=Time.MinSeekTime.Duration div 10;
  MaxSeekUs:=Time.MaxSeekTime.Duration div 10;
  FPosition:=Time.Position.Duration div 10;
  FTimestamp:=Time.LastUpdatedTime.UniversalTime;
  // Some playing sessions publish an empty timeline. Anchoring it on each
  // poll would invent an elapsed time that repeatedly resets to zero.
  if (FTimestamp=0) and (DurationUs=0) and (FPosition=StartUs) then Exit;
  FAnchor:=AudioMonotonicUs;
  GetSystemTimeAsFileTime(Now);
  if (FTimestamp > 0) and (Int64(Now) > FTimestamp) then
    Dec(FAnchor, (Int64(Now) - FTimestamp) div 10);
end;

function TAudioMediaSession.GetPosition: Int64;
begin
  Result:=FPosition;
  if (State = msPlaying) and (FAnchor <> 0) then
    Inc(Result, Round((AudioMonotonicUs - FAnchor) * Rate));
  Result:=Max(StartUs, Result);
  if DurationUs > 0 then Result:=Min(Result, StartUs + DurationUs);
end;

function TAudioMediaSession.Available: Boolean;
begin
  Result:=FSession <> nil;
end;

function TAudioMediaSession.Artwork: TBytes;
var
  Ref: IRandomAccessStreamReference;
  OpenOp: IAsyncOperation_1__IRandomAccessStreamWithContentType;
  Stream: IRandomAccessStream;
  ReadOp: IAsyncOperationWithProgress_2__IBuffer__Cardinal;
  B: IBuffer;
  Data: PByte;
  Size: UInt64;
begin
  Result:=nil;
  if FProperties = nil then Exit;
  Ref:=FProperties.Thumbnail;
  if Ref = nil then Exit;
  OpenOp:=Ref.OpenReadAsync;
  Await(OpenOp);
  Stream:=OpenOp.GetResults as IRandomAccessStream;
  Size:=Stream.Size;
  if Size = 0 then Exit;
  if Size > 32*1024*1024 then raise ERangeError.Create('Media artwork exceeds 32 MiB');
  B:=TBuffer.Create(Size);
  ReadOp:=Stream.GetInputStreamAt(0).ReadAsync(B, Size, InputStreamOptions.None);
  Await(ReadOp);
  B:=ReadOp.GetResults;
  OleCheck((B as IBufferBytes).Buffer(Data));
  SetLength(Result, B.Length);
  if Length(Result) > 0 then Move(Data^, Result[0], Length(Result));
end;

function TAudioMediaSession.Execute(Command: TMediaCommand; Value: Double): Boolean;
var
  Op: IAsyncOperation_1__Boolean;
begin
  if not Available or not (Command in Commands) then Exit(False);
  case Command of
    mcPlay: Op:=FSession.TryPlayAsync;
    mcPause: Op:=FSession.TryPauseAsync;
    mcStop: Op:=FSession.TryStopAsync;
    mcToggle: Op:=FSession.TryTogglePlayPauseAsync;
    mcNext: Op:=FSession.TrySkipNextAsync;
    mcPrevious: Op:=FSession.TrySkipPreviousAsync;
    mcSeek: Op:=FSession.TryChangePlaybackPositionAsync(Round(Value * 10));
    mcSpeed: Op:=FSession.TryChangePlaybackRateAsync(Value);
    mcShuffle: Op:=FSession.TryChangeShuffleActiveAsync(Value <> 0);
    mcRepeat:
      begin
        if not (Round(Value) in [0..2]) then Exit(False);
        Op:=FSession.TryChangeAutoRepeatModeAsync(MediaPlaybackAutoRepeatMode(Round(Value)));
      end;
    mcForward: Op:=FSession.TryFastForwardAsync;
    mcRewind: Op:=FSession.TryRewindAsync;
    mcRecord: Op:=FSession.TryRecordAsync;
    mcChannelUp: Op:=FSession.TryChangeChannelUpAsync;
    mcChannelDown: Op:=FSession.TryChangeChannelDownAsync;
  end;
  Await(Op);
  Result:=Op.GetResults;
end;

function TAudioMediaSession.PlayPause: Boolean;
begin
  if mcToggle in Commands then Exit(Execute(mcToggle));
  if State = msPlaying then Result:=Execute(mcPause) else Result:=Execute(mcPlay);
end;

function TAudioMediaSession.Previous: Boolean;
begin
  Result:=Execute(mcPrevious);
end;

function TAudioMediaSession.Next: Boolean;
begin
  Result:=Execute(mcNext);
end;

function TAudioMediaSession.SeekUs(Position: Int64): Boolean;
begin
  Result:=Execute(mcSeek, Position);
end;

destructor TAudioMediaSessionManager.Destroy;
begin
  FSessions:=nil;
  FCurrent:=Default(TAudioMediaSession);
  FManager:=nil;
  inherited;
end;

procedure TAudioMediaSessionManager.Start;
var
  Op: IAsyncOperation_1__Control_IGlobalSystemMediaTransportControlsSessionManager;
begin
  Op:=TControl_GlobalSystemMediaTransportControlsSessionManager.RequestAsync;
  Await(Op);
  FManager:=Op.GetResults;
  Poll;
end;

procedure TAudioMediaSessionManager.Poll;
var
  Current: Control_IGlobalSystemMediaTransportControlsSession;
  List: IVectorView_1__Control_IGlobalSystemMediaTransportControlsSession;
  Items: TArray<TAudioMediaSession>;
  Old, Active: TAudioMediaSession;
  I: Integer;
  Changed, Switched: Boolean;
begin
  if FManager = nil then raise EInvalidOpException.Create('Call Start before Poll');
  Old:=FCurrent;
  Current:=FManager.GetCurrentSession;
  List:=FManager.GetSessions;
  SetLength(Items, List.Size);
  Changed:=Length(Items) <> Length(FSessions);
  for I:=0 to High(Items) do
  begin
    Items[I].Load(List.GetAt(I));
    if not Changed then Changed:=Items[I].FSession <> FSessions[I].FSession;
    if Items[I].FSession = Current then Active:=Items[I];
  end;
  if not Active.Available then Active.Load(Current);
  Switched:=Active.FSession <> Old.FSession;
  FSessions:=Items;
  FCurrent:=Active;
  if Changed and Assigned(OnSessionsChanged) then OnSessionsChanged(Self);
  if Switched and Assigned(OnCurrentSessionChanged) then OnCurrentSessionChanged(Self);
  if Assigned(OnMediaChanged) and (Switched or (Old.Title <> Active.Title) or
    (Old.Artist <> Active.Artist) or (Old.AlbumTitle <> Active.AlbumTitle) or
    (Old.TrackNumber <> Active.TrackNumber)) then OnMediaChanged(Self);
  if Assigned(OnPlaybackChanged) and (Switched or (Old.State <> Active.State) or
    (Old.Rate <> Active.Rate) or (Old.Commands <> Active.Commands) or
    (Old.Shuffle <> Active.Shuffle) or (Old.RepeatMode <> Active.RepeatMode)) then OnPlaybackChanged(Self);
  if Assigned(OnTimelineChanged) and (Switched or (Old.FTimestamp <> Active.FTimestamp) or
    (Old.FPosition <> Active.FPosition) or (Old.DurationUs <> Active.DurationUs)) then OnTimelineChanged(Self);
end;

end.
