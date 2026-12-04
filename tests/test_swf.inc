{ Doom 3 BFG's Flash movies (Doom3Swf): a small .bswf written here (a red
  square placed by the main sprite's first frame with a stop action, a
  panel sprite whose own frame script hides it, the second frame labeled
  "gone" taking the square away), read, played and recorded as triangles. }

type
  TSwfCommandBytes = record
    Tag: Integer;
    Data: TBytes;
  end;

function SwfBytes(const A: array of Byte): TBytes;
var
  I: Integer;
begin
  SetLength(Result, Length(A));
  for I := 0 to High(A) do
    Result[I] := A[I];
end;

function SwfCmd(const Tag: Integer; const Data: TBytes): TSwfCommandBytes;
begin
  Result.Tag := Tag;
  Result.Data := Data;
end;

{ PlaceObject2 with a character and a name }
function SwfPlace(const Depth, CharId: Integer; const Name: String): TBytes;
var
  I: Integer;
begin
  SetLength(Result, 6 + Length(Name));
  Result[0] := $20 or $02;
  Result[1] := Depth and $FF;
  Result[2] := Depth shr 8;
  Result[3] := CharId and $FF;
  Result[4] := CharId shr 8;
  for I := 1 to Length(Name) do
    Result[4 + I] := Ord(Name[I]);
  Result[5 + Length(Name)] := 0;
end;

{ a sprite: Frames[i] its commands' count in frame i + 1 }
procedure WriteSwfSprite(const W: TBfgWriter; const Frames: array of Integer;
  const Commands: array of TSwfCommandBytes; const LabelFrame: Integer; const LabelName: String);
var
  I, Total, Size: Integer;
begin
  W.BigWord(Length(Frames));
  W.BigInt(Length(Frames) + 1);
  Total := 0;
  W.BigInt(0);
  for I := 0 to High(Frames) do
  begin
    Inc(Total, Frames[I]);
    W.BigInt(Total);
  end;
  if LabelName <> '' then
  begin
    W.BigInt(1);
    W.BigInt(LabelFrame);
    W.Str(LabelName);
  end else
    W.BigInt(0);
  Size := 0;
  for I := 0 to High(Commands) do
    Inc(Size, Length(Commands[I].Data));
  W.BigInt(Size);
  for I := 0 to High(Commands) do
    if Length(Commands[I].Data) > 0 then
      W.WriteBuffer(Commands[I].Data[0], Length(Commands[I].Data));
  W.BigInt(Length(Commands));
  for I := 0 to High(Commands) do
  begin
    W.BigInt(Commands[I].Tag);
    W.BigInt(Length(Commands[I].Data));
  end;
  W.BigInt(0);
end;

procedure TestSwf;
const
  TagDoAction = 12;
  TagPlaceObject2 = 26;
  TagRemoveObject2 = 28;
  Square: array [0..3] of array [0..1] of Single = ((10, 20), (30, 20), (30, 40), (10, 40));
  Corners: array [0..5] of Word = (0, 1, 2, 0, 2, 3);
var
  W: TBfgWriter;
  Movie: TD3Swf;
  List: TSwfDrawList;
  I: Integer;
  Panel: TSwfSpriteInstance;
  MinX, MaxX: Single;
begin
  W := TBfgWriter.Create;
  Movie := TD3Swf.Create;
  List := TSwfDrawList.Create;
  try
    W.BigInt(Integer($42535710));
    W.Zeros(8);
    W.BigFloat(100);
    W.BigFloat(100);
    W.BigWord(60 * 256);
    { the main sprite: the square, the panel and stop; then the square goes }
    WriteSwfSprite(W, [3, 1], [
      SwfCmd(TagPlaceObject2, SwfPlace(1, 1, 'box')),
      SwfCmd(TagPlaceObject2, SwfPlace(2, 2, 'panel')),
      SwfCmd(TagDoAction, SwfBytes([$07, $00])),
      SwfCmd(TagRemoveObject2, SwfBytes([1, 0]))], 2, 'gone');
    W.BigInt(3);
    { 0: nothing }
    W.BigInt(0);
    { 1: a red square, two triangles }
    W.BigInt(2);
    W.BigFloat(10); W.BigFloat(20); W.BigFloat(30); W.BigFloat(40);
    W.Zeros(16);
    W.BigInt(1);
    W.U8(0);
    W.U8(0);
    W.U8(255); W.U8(0); W.U8(0); W.U8(255);
    W.Zeros(4);
    W.BigFloat(1); W.BigFloat(1); W.Zeros(16);
    W.Zeros(24);
    W.U8(0);
    W.BigFloat(0);
    W.BigWord(65535);
    W.BigInt(4);
    for I := 0 to 3 do
    begin
      W.BigFloat(Square[I][0]);
      W.BigFloat(Square[I][1]);
    end;
    W.BigInt(0);
    W.BigInt(6);
    for I := 0 to 5 do
      W.BigWord(Corners[I]);
    W.BigInt(0);
    { 2: a sprite whose frame hides it: this._visible = false }
    W.BigInt(4);
    WriteSwfSprite(W, [1], [
      SwfCmd(TagDoAction, SwfBytes([$96, $06, $00, $00, Ord('t'), Ord('h'), Ord('i'), Ord('s'), $00, $1C,
        $96, $0C, $00, $00, Ord('_'), Ord('v'), Ord('i'), Ord('s'), Ord('i'), Ord('b'), Ord('l'), Ord('e'), $00,
        $05, $00, $4F, $00]))], 0, '');
    W.Position := 0;

    Check(Movie.LoadFromStream(W), 'Flash: the movie loads');
    CheckEquals(3, Movie.DictCount, 'Flash: dictionary entries');
    CheckNear(100, Movie.FrameWidth, 'Flash: the frame width');
    CheckNear(60, Movie.FrameRate, 'Flash: the frame rate');
    Movie.Update(0);
    Check(Movie.Root <> nil, 'Flash: the main sprite runs');
    CheckEquals(1, Movie.Root.CurrentFrame, 'Flash: stop keeps the first frame');
    Check(not Movie.Root.Playing, 'Flash: stop stops it');
    CheckEquals(2, Movie.Root.Display.Count, 'Flash: the first frame placed the square and the panel');
    Panel := Movie.Nested(['panel']);
    Check(Panel <> nil, 'Flash: a sprite by its name');
    Check(not Panel.Visible, 'Flash: its own frame script hid it (this._visible = false)');
    Movie.Update(1);
    CheckEquals(1, Movie.Root.CurrentFrame, 'Flash: a stopped sprite stays');

    Movie.RecordDraws(100, 100, List);
    CheckEquals(6, List.VertexCount, 'Flash: the square is two triangles');
    MinX := 1000;
    MaxX := -1000;
    for I := 0 to List.VertexCount - 1 do
    begin
      MinX := Min(MinX, List.Vertices[I].Position.X);
      MaxX := Max(MaxX, List.Vertices[I].Position.X);
    end;
    CheckNear(10, MinX, 'Flash: the square''s left edge in screen pixels');
    CheckNear(30, MaxX, 'Flash: its right edge');
    CheckNear(1, List.Vertices[0].Mul.X, 'Flash: red');
    CheckNear(0, List.Vertices[0].Mul.Y, 'Flash: no green');
    { on a screen twice as high: twice as big, centered across }
    Movie.RecordDraws(400, 200, List);
    MinX := 1000;
    for I := 0 to List.VertexCount - 1 do
      MinX := Min(MinX, List.Vertices[I].Position.X);
    CheckNear(100 + 20, MinX, 'Flash: scaled by the height, centered');
    { idSWF::HitTest: a mouse target's shapes under the point }
    Check(Movie.HitTest(20, 30, 100, 100) = nil, 'Flash: no mouse target, no hit');
    Movie.Root.MouseTarget := True;
    Check(Movie.HitTest(25, 28, 100, 100) = Movie.Root, 'Flash: the square hits its mouse target');
    Check(Movie.HitTest(50, 50, 100, 100) = nil, 'Flash: beside the square, no hit');
    Check(Movie.HitTest(150, 56, 400, 200) = Movie.Root, 'Flash: hit on a bigger screen, scaled and centered');
    Check(Movie.HitTest(20, 30, 400, 200) = nil, 'Flash: the bars beside the movie hit nothing');
    CheckNear(20, Movie.ScreenToMovie(140, 60, 400, 200).X, 'Flash: the screen point in the movie, x');
    CheckNear(30, Movie.ScreenToMovie(140, 60, 400, 200).Y, 'Flash: the screen point in the movie, y');
    Movie.Root.MouseTarget := False;

    { idSWFSpriteInstance::SetScale's x part (the menu bar's highlights) }
    Panel.SetXScale(0.5);
    CheckNear(0.5, Panel.Entry.Matrix.XX, 'Flash: SetXScale scales across');
    CheckNear(0, Panel.Entry.Matrix.YX, 'Flash: SetXScale keeps no rotation');
    Panel.SetXScale(1);
    Panel.SetVisible(True);
    Movie.Root.StopFrame('gone');
    CheckEquals(2, Movie.Root.CurrentFrame, 'Flash: a frame by its label');
    CheckEquals(1, Movie.Root.Display.Count, 'Flash: RemoveObject2 took the square away');
    Movie.RecordDraws(100, 100, List);
    CheckEquals(0, List.VertexCount, 'Flash: nothing drawn (the panel is empty)');
    Movie.Root.StopFrame(1);
    CheckEquals(2, Movie.Root.Display.Count, 'Flash: back on the first frame, the square is there again');
  finally
    List.Free;
    Movie.Free;
    W.Free;
  end;
end;

{ a native that answers like idSWF's getPlatform (PC = 2) }
type
  TSwfTestNatives = class
    Calls: Integer;
    procedure Platform(const Movie: TD3Swf; const Args: TSwfValueArray);
  end;

procedure TSwfTestNatives.Platform(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  Inc(Calls);
  Movie.NativeResult := SwfValNum(2);
end;

{ gotoAndStop(getPlatform()): a native's result on the stack, GotoFrame2 }
procedure TestSwfNatives;
const
  TagDoAction = 12;
var
  W: TBfgWriter;
  Movie: TD3Swf;
  Natives: TSwfTestNatives;
begin
  W := TBfgWriter.Create;
  Movie := TD3Swf.Create;
  Natives := TSwfTestNatives.Create;
  try
    W.BigInt(Integer($42535710));
    W.Zeros(8);
    W.BigFloat(100);
    W.BigFloat(100);
    W.BigWord(60 * 256);
    WriteSwfSprite(W, [1, 0], [
      SwfCmd(TagDoAction, SwfBytes([$96, $05, $00, $07, 0, 0, 0, 0,
        $96, $0D, $00, $00, Ord('g'), Ord('e'), Ord('t'), Ord('P'), Ord('l'), Ord('a'), Ord('t'),
        Ord('f'), Ord('o'), Ord('r'), Ord('m'), $00,
        $3D, $9F, $01, $00, $00, $00]))], 2, 'two');
    W.BigInt(1);
    W.BigInt(0);
    W.Position := 0;
    Movie.SetNative('getPlatform', @Natives.Platform);
    Check(Movie.LoadFromStream(W), 'Flash natives: the movie loads');
    Movie.Update(0);
    CheckEquals(1, Natives.Calls, 'Flash natives: the first frame called getPlatform');
    CheckEquals(2, Movie.Root.CurrentFrame, 'Flash natives: gotoAndStop went to the frame it returned');
    Check(not Movie.Root.Playing, 'Flash natives: and stopped there');
  finally
    Natives.Free;
    Movie.Free;
    W.Free;
  end;
end;

procedure TestSwfMenuSettings;
var
  Menu: TD3SwfMenu;
  Keys: String;

  procedure Near(const Expected, Actual, Tolerance: Single; const What: String);
  begin
    Check(Abs(Expected - Actual) <= Tolerance, Format('%s (%g, expected %g)', [What, Actual, Expected]));
  end;

begin
  { the settings pages' bars: Doom 3 BFG's defaults sit where its own
    menu puts them, a step there and back returns the setting }
  Near(100, SwfVolumePercent(0), 0.01, 'Flash settings: 0 dB is the full volume bar');
  Near(0, SwfVolumePercent(-40), 0.01, 'Flash settings: -40 dB is the empty bar');
  Near(0, SwfVolumePercent(-60), 0.01, 'Flash settings: quieter stays empty');
  Near(25, SwfVolumePercent(-20), 0.01, 'Flash settings: half the dB, a quarter of the bar');
  Near(-20, SwfVolumeDb(25), 0.01, 'Flash settings: a quarter of the bar, -20 dB');
  Near(-2, SwfVolumeDb(SwfVolumePercent(-2)), 0.05, 'Flash settings: the volume round trip');
  Near(20, SwfSensitivityPercent(5), 0.01, 'Flash settings: sensitivity 5 (in_mouseSpeed 1) at 20%');
  Near(5, SwfSensitivity(20), 0.01, 'Flash settings: 20% is sensitivity 5');
  Near(20, SwfSensitivity(100), 0.01, 'Flash settings: the full bar is in_mouseSpeed 4');
  Near(0, SwfSensitivityPercent(0.5), 0.01, 'Flash settings: slower stays at 0');
  { (other tests change the cvars) }
  Settings.DefaultCvars;
  CheckEquals('0', GuiCvar('g_fov', ''), 'Flash settings: g_fov 0 (the look''s default) by default');
  CheckEquals('1', GuiCvar('g_checkpoints', ''), 'Flash settings: checkpoints on by default');
  { without a movie: no screens, and no key is bound while nothing waits }
  Menu := TD3SwfMenu.Create;
  try
    Check(not Menu.SelectScreen('credits'), 'Flash settings: no credits screen without the movie');
    Check(not Menu.BindWaiting, 'Flash settings: no binding waits');
    Keys := Settings.KeysText('_forward');
    Menu.BindKey('F11');
    CheckEquals(Keys, Settings.KeysText('_forward'), 'Flash settings: a key without a wait binds nothing');
    CheckEquals('', Settings.CommandOf('F11'), 'Flash settings: F11 stays unbound');
  finally
    Menu.Free;
  end;
end;
