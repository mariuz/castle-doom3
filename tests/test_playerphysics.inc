{ The player's physics (Doom3PlayerPhysics: idPhysics_Player) among made up
  triangles. }

procedure TestPlayerPhysics;
var
  P: TD3PlayerPhysics;
  Tr: TD3BoxTrace;
  V: TVector3;
  Top: Single;
  Straight: Boolean;
  I: Integer;

  { a solid box between two corners }
  procedure Block(const Lo, Hi: TVector3);
  var
    H: TVector3;
  begin
    H := (Hi - Lo) * 0.5;
    P.Soup.AddBox((Lo + Hi) * 0.5, Vector3(H.X, 0, 0), Vector3(0, H.Y, 0), Vector3(0, 0, H.Z), nil);
  end;

  procedure NewWorld;
  begin
    P.Soup.Clear;
    Block(Vector3(-1000, -1000, -32), Vector3(1000, 1000, 0));
    P.Command := Default(TD3PlayerCommand);
    P.Command.ViewForward := Vector3(1, 0, 0);
    P.Command.Speed := 140;
    P.Ducked := False;
    P.Height := 74;
    P.Reset(Vector3(0, 0, 0.25));
    P.StepUp := 0;
    P.LandDrop := 0;
  end;

  procedure Run(const Seconds: Single; const Rate: Integer = 60);
  var
    I: Integer;
  begin
    for I := 1 to Round(Seconds * Rate) do
      P.Tic(1 / Rate);
  end;

begin
  P := TD3PlayerPhysics.Create;
  try
    NewWorld;
    { sweeps stop a quarter unit before what they hit }
    Block(Vector3(100, -50, 0), Vector3(120, 50, 100));
    Tr := P.Soup.Trace(Vector3(0, 0, 0.25), Vector3(200, 0, 0), Vector3(-16, -16, 0), Vector3(16, 16, 74));
    CheckVec3(Vector3(83.75, 0, 0.25), Tr.EndPos, 'the box stops at the wall');
    CheckVec3(Vector3(-1, 0, 0), Tr.Normal, 'the wall''s normal');
    Tr := P.Soup.Trace(Vector3(0, 65, 0.25), Vector3(200, 0, 0), Vector3(-16, -16, 0), Vector3(16, 16, 74));
    CheckNear(84.75, Tr.EndPos.X, 'a corner of the box in the way stops it', 1.01);
    Tr := P.Soup.Trace(Vector3(0, 67, 0.25), Vector3(200, 0, 0), Vector3(-16, -16, 0), Vector3(16, 16, 74));
    CheckNear(1, Tr.Fraction, 'past the wall''s end');
    { from inside it goes out, not further in }
    Tr := P.Soup.Trace(Vector3(90, 0, 0.25), Vector3(-50, 0, 0), Vector3(-16, -16, 0), Vector3(16, 16, 74));
    CheckNear(1, Tr.Fraction, 'out of a wall it is in');
    Tr := P.Soup.Trace(Vector3(90, 0, 0.25), Vector3(50, 0, 0), Vector3(-16, -16, 0), Vector3(16, 16, 74));
    CheckNear(0, Tr.Fraction, 'not further into it');

    { walking: 140 a second, stopped by the wall }
    P.Command.Forward := 1;
    Run(0.4);
    CheckNear(140, P.Velocity.X, 'walking speed', 0.5);
    Check(P.Walking, 'on the ground');
    Run(1);
    CheckNear(83.75, P.Origin.X, 'walks up to the wall', 0.01);
    CheckNear(0.25, P.Origin.Z, 'on the floor', 0.01);
    { diagonally it slides along it }
    P.Command.Right := 1;
    Run(0.3);
    Check(P.Origin.Y < -10, 'slides along the wall');
    P.Command.Forward := 0;
    P.Command.Right := 0;
    Run(1);
    CheckNear(0, P.Velocity.Length, 'friction stops it', 0.01);

    { a step of 16 is climbed, its edge 16 before the player's middle }
    NewWorld;
    Block(Vector3(60, -50, 0), Vector3(200, 50, 15.5));
    P.Command.Forward := 1;
    Run(0.8);
    Check(P.Origin.X > 60, 'onto the step');
    CheckNear(15.75, P.Origin.Z, 'on top of the step', 0.02);
    CheckNear(15.5, P.StepUp, 'stepped up', 0.02);
    Check(P.Walking, 'walking on it');
    { and down the other side with its back edge behind }
    P.StepUp := 0;
    Run(1.2);
    Check(P.Origin.X > 216, 'past the step');
    CheckNear(0.25, P.Origin.Z, 'down again', 0.02);
    CheckNear(-15.5, P.StepUp, 'a step down', 0.02);
    CheckNear(0, P.LandDrop, 'no fall');

    { falling onto the edge of a floor of two triangles, walking on: no
      push to the side by the edge between them }
    Straight := True;
    for I := 0 to 40 do
    begin
      P.Soup.Clear;
      P.Soup.AddTriangle(Vector3(720, 160, 96), Vector3(912, 384, 96), Vector3(720, 384, 96), Vector3(0, 0, 1), False, nil);
      P.Soup.AddTriangle(Vector3(720, 160, 96), Vector3(912, 160, 96), Vector3(912, 384, 96), Vector3(0, 0, 1), False, nil);
      P.Reset(Vector3(703 + I * 0.1, 176, 97.5));
      P.Velocity := Vector3(50, 0, 0);
      P.Command.Forward := 1;
      Run(0.5);
      if (Abs(P.Origin.Y - 176) > 0.001) or (Abs(P.Origin.Z - 96.25) > 0.02) then
        Straight := False;
    end;
    Check(Straight, 'a floor''s inner edge pushes nothing aside');

    { one of 17 is not }
    NewWorld;
    Block(Vector3(60, -50, 0), Vector3(200, 50, 17));
    P.Command.Forward := 1;
    Run(1);
    CheckNear(43.75, P.Origin.X, 'stopped by a step of 17', 0.01);
    CheckNear(0.25, P.Origin.Z, 'not on it', 0.01);
    { but jumped onto }
    P.Command.Jump := True;
    Top := 0;
    for I := 1 to 60 do
    begin
      P.Tic(1 / 60);
      Top := Max(Top, P.Origin.Z);
    end;
    CheckNear(48.25, Top, 'the jump''s top', 0.5);
    Check(P.Origin.X > 60, 'jumped over the edge');
    CheckNear(17.25, P.Origin.Z, 'on the high step', 0.02);
    Check(P.Jumps = 1, 'a held jump key jumps once');
    CheckNear(31, P.LandDrop, 'it fell from the top onto it', 0.6);

    { the same step at CI's frame rate (the view cuts frames into tics) and
      at 120 }
    NewWorld;
    Block(Vector3(60, -50, 0), Vector3(200, 50, 15.5));
    P.Command.Forward := 1;
    Run(0.8, 120);
    CheckNear(15.75, P.Origin.Z, 'the step at 120 frames a second', 0.02);

    { standing on a ledge with the middle of the box past it }
    P.Soup.Clear;
    Block(Vector3(-1000, -1000, -232), Vector3(1000, 1000, -200));
    Block(Vector3(-100, -100, -32), Vector3(0, 100, 0));
    P.Reset(Vector3(12, 0, 0.25));
    P.Command := Default(TD3PlayerCommand);
    P.Command.ViewForward := Vector3(1, 0, 0);
    P.Command.Speed := 140;
    P.LandDrop := 0;
    Run(1);
    CheckNear(0.25, P.Origin.Z, 'the box stands on the ledge', 0.02);
    P.Command.Forward := 1;
    Run(0.3);
    P.Command.Forward := 0;
    Check(not P.Walking, 'off the ledge');
    Run(1);
    CheckNear(-199.75, P.Origin.Z, 'fell to the floor', 0.02);
    CheckNear(200, P.LandDrop, 'a fall of 200', 0.1);

    { knocked up: 200 a second up and the gravity }
    NewWorld;
    Run(0.1);
    P.Velocity := Vector3(0, 0, 200);
    Top := 0;
    for I := 1 to 60 do
    begin
      P.Tic(1 / 60);
      Top := Max(Top, P.Origin.Z);
    end;
    CheckNear(18.8, Top - 0.25, 'thrown up 18.8', 0.3);
    Check(P.Walking, 'back on the ground');
    { knocked back: no friction for that long }
    P.Velocity := Vector3(200, 0, 0);
    P.KnockTime := 0.08;
    P.Tic(1 / 60);
    { (the tic's gravity turned along the floor, as Doom 3's WalkMove) }
    CheckNear(200, P.Velocity.X, 'no friction while knocked back', 1);

    { a slope of 30 degrees: walked up at full speed along it }
    NewWorld;
    V := Vector3(-0.5, 0, Sqrt(0.75));
    P.Soup.AddTriangle(Vector3(50, -500, 0), Vector3(50 + 866, -500, 500), Vector3(50 + 866, 500, 500), V, False, nil);
    P.Soup.AddTriangle(Vector3(50, -500, 0), Vector3(50 + 866, 500, 500), Vector3(50, 500, 0), V, False, nil);
    P.Command.Forward := 1;
    Run(1.5);
    CheckNear(140, P.Velocity.Length, 'full speed along the slope', 1);
    Check(P.Walking, 'walking on it');
    CheckNear(0.5, P.Velocity.Z / P.Velocity.Length, 'up the slope', 0.01);
    { 60 degrees: not walked up, slid down }
    NewWorld;
    V := Vector3(-Sqrt(0.75), 0, 0.5);
    P.Soup.AddTriangle(Vector3(50, -500, 0), Vector3(350, -500, 519.6), Vector3(350, 500, 519.6), V, False, nil);
    P.Soup.AddTriangle(Vector3(50, -500, 0), Vector3(350, 500, 519.6), Vector3(50, 500, 0), V, False, nil);
    P.Command.Forward := 1;
    Run(2);
    Check(P.Origin.Z < 20, 'not up a steep slope');
    P.Command.Forward := 0;
    P.Reset(Vector3(150, 0, 210));
    Run(3);
    Check(P.Origin.Z < 1, 'slides down it');
    Check(P.Origin.X < 50, 'to its foot');

    { a floor risen into the feet puts the box on it; a low ceiling leaves
      no room to stand }
    NewWorld;
    Block(Vector3(-50, -50, 0), Vector3(50, 50, 10));
    P.RiseOutOfFloor;
    CheckNear(10.25, P.Origin.Z, 'onto the floor that rose', 0.02);
    Block(Vector3(-50, -50, 60), Vector3(50, 50, 80));
    Check(not P.RoomFor(P.Origin, 38, 74), 'no room to stand up');
    Check(P.RoomFor(Vector3(200, 0, 0.25), 38, 74), 'room beside it');

    { the route walk's step: up a step, the velocity kept }
    NewWorld;
    Block(Vector3(60, -50, 0), Vector3(200, 50, 15.5));
    V := P.StepTo(Vector3(40, 0, 0.25), Vector3(40, 0, 0));
    CheckVec3(Vector3(80, 0, 15.75), V, 'a walker''s step goes up the step');
    CheckVec3(TVector3.Zero, P.Velocity, 'without a velocity');
    CheckNear(15.5, P.StepToHeight, 'it tells the step''s height', 0.02);
    CheckNear(0, P.StepUp, 'not as the player''s own');
    { a slow frame's long step: a whole flight of stairs }
    NewWorld;
    for I := 1 to 6 do
      Block(Vector3(30 + 20 * I, -50, 0), Vector3(400, 50, 15 * I));
    V := P.StepTo(Vector3(0, 0, 0.25), Vector3(200, 0, 0));
    CheckVec3(Vector3(200, 0, 90.25), V, 'a long step goes up all the stairs');
    { a monster's step (idPhysics_Monster's StepMove): its own width }
    NewWorld;
    Block(Vector3(100, -50, 0), Vector3(120, 50, 100));
    V := Vector3(0, 0, 0.25);
    Check(D3StepBox(P.Soup, V, Vector3(80, 0, 0), Vector3(-61, -61, 0), Vector3(61, 61, 96), 18, Straight) = srBlocked,
      'a wide monster is blocked by the wall');
    CheckVec3(Vector3(38.75, 0, 0.25), V, 'half its width before it');
    Check(Straight, 'on the floor');
    V := Vector3(0, 0, 0.25);
    D3StepBox(P.Soup, V, Vector3(80, 0, 0), Vector3(-12, -12, 0), Vector3(12, 12, 24), 18, Straight);
    CheckVec3(Vector3(80, 0, 0.25), V, 'a small one isn''t yet');
    V := Vector3(70, 0, 0.25);
    Check(D3StepBox(P.Soup, V, Vector3(30, 10, 0), Vector3(-16, -16, 0), Vector3(16, 16, 72), 18, Straight) = srSliding,
      'at an angle it slides');
    CheckNear(10, V.Y, 'along the wall', 0.05);
    CheckNear(83.75, V.X, 'not into it', 0.05);
    { between two pillars 80 apart }
    NewWorld;
    Block(Vector3(50, 40, 0), Vector3(90, 80, 100));
    Block(Vector3(50, -80, 0), Vector3(90, -40, 100));
    V := Vector3(0, 0, 0.25);
    D3StepBox(P.Soup, V, Vector3(140, 0, 0), Vector3(-24, -24, 0), Vector3(24, 24, 68), 18, Straight);
    CheckNear(140, V.X, 'a 48 wide one fits through 80', 0.01);
    V := Vector3(0, 0, 0.25);
    D3StepBox(P.Soup, V, Vector3(140, 0, 0), Vector3(-47, -47, 0), Vector3(47, 47, 96), 18, Straight);
    CheckNear(3, V.X, 'a 94 wide one doesn''t', 1.1);
    { placed a little in both of them it comes out between }
    for I := 0 to 1 do
    begin
      V := Vector3(60, 0, 0.25);
      Check(D3StepBox(P.Soup, V, Vector3(-6, 0.5 - I, 0), Vector3(-47, -47, 0), Vector3(47, 47, 96), 18, Straight) <> srBlocked,
        'in two pillars it isn''t stuck');
      CheckNear(54, V.X, 'out along them', 0.01);
    end;
    { steps of 18, no higher }
    NewWorld;
    Block(Vector3(60, -50, 0), Vector3(200, 50, 17.5));
    V := Vector3(20, 0, 0.25);
    D3StepBox(P.Soup, V, Vector3(60, 0, 0), Vector3(-24, -24, 0), Vector3(24, 24, 68), 18, Straight);
    CheckVec3(Vector3(80, 0, 17.75), V, 'it climbs a step of 17.5');
    D3StepBox(P.Soup, V, Vector3(-60, 0, 0), Vector3(-24, -24, 0), Vector3(24, 24, 68), 18, Straight);
    CheckVec3(Vector3(20, 0, 0.25), V, 'and down again');
    Block(Vector3(60, -50, 0), Vector3(200, 50, 20));
    D3StepBox(P.Soup, V, Vector3(60, 0, 0), Vector3(-24, -24, 0), Vector3(24, 24, 68), 18, Straight);
    CheckVec3(Vector3(35.75, 0, 0.25), V, 'not one of 20');
    V := Vector3(120, 0, 60);
    D3StepBox(P.Soup, V, Vector3(5, 0, 0), Vector3(-24, -24, 0), Vector3(24, 24, 68), 18, Straight);
    Check(not Straight, 'no floor near under it');
    { a flier }
    NewWorld;
    Block(Vector3(100, -50, 0), Vector3(120, 50, 100));
    V := Vector3(0, 0, 50);
    D3SlideBox(P.Soup, V, Vector3(120, 0, 0), Vector3(-12, -12, 0), Vector3(12, 12, 24));
    CheckVec3(Vector3(87.75, 0, 50), V, 'a flier stops at the wall, at its height');

    NewWorld;
    { falling, it stays a fall }
    P.Reset(Vector3(0, 0, 300));
    Run(0.2);
    P.StepTo(Vector3(0, 0, 0.25), Vector3(10, 0, 0));
    Check(P.Airborne, 'a step doesn''t end the fall');
    CheckNear(300, P.PeakZ, 'nor forget where it began', 0.1);
  finally
    P.Free;
  end;
end;
