program AudioMediaSmoke;

{$APPTYPE CONSOLE}

// Publishes a temporary, paused test session for an owned window. Only the session
// identified by this test receives a play command. No audio is rendered.
uses
  Winapi.Windows, System.SysUtils, TAudio.MediaSession, TAudio.MediaPublisher;

procedure Run;
var
  Window: HWND;
  Publisher: TAudioMediaPublisher;
  Manager: TAudioMediaSessionManager;
  Session: TAudioMediaSession;
  Msg: TMsg;
  Deadline: UInt64;
  Title: string;
  Button: TAudioMediaButton;
  Sent: Boolean;
begin
  Window:=CreateWindowEx(0, 'STATIC', 'TAudio test player', WS_OVERLAPPEDWINDOW,
    0, 0, 320, 200, 0, 0, HInstance, nil);
  if Window = 0 then RaiseLastOSError;
  Publisher:=nil;
  Manager:=nil;
  try
    Manager:=TAudioMediaSessionManager.Create;
    Manager.Start;
    Publisher:=TAudioMediaPublisher.Create(Window);
    Title:='TAudio test '+UIntToStr(GetCurrentProcessId)+'-'+UIntToStr(GetTickCount64);
    Sent:=False;
    Publisher.Publish(Title, 'Test artist', 'Test album artist', False);
    Writeln('PASS published paused track');
    Deadline:=GetTickCount64 + 3000;
    repeat
      while PeekMessage(Msg, 0, 0, 0, PM_REMOVE) do
      begin
        TranslateMessage(Msg);
        DispatchMessage(Msg);
      end;
      if Sent then
      begin
        if Publisher.ReadButton(Button) and (Button = mbPlay) then
        begin
          Writeln('PASS play command to owned session');
          Exit;
        end;
        Sleep(10);
        Continue;
      end;
      Manager.Poll;
      for Session in Manager.Sessions do
        if (Session.Title = Title) and (Session.Artist = 'Test artist') and (Session.State = msPaused) then
        begin
          Writeln('PASS media metadata round trip');
          Sent:=Session.Execute(mcPlay);
          if not Sent then raise Exception.Create('Test player rejected its play command');
          Break;
        end;
      Sleep(50);
    until GetTickCount64 >= Deadline;
    if Sent then raise Exception.Create('Player did not receive its play command');
    raise Exception.Create('Published session did not appear');
  finally
    Session:=Default(TAudioMediaSession);
    Publisher.Free;
    Manager.Free;
    DestroyWindow(Window);
  end;
end;

begin
  try
    Run;
  except
    on E: Exception do
    begin
      Writeln('FAIL ', E.ClassName, ' ', E.Message);
      ExitCode:=1;
    end;
  end;
end.
