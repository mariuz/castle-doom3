{ Differences from Chocolate DOOM-3-BFG found by the 2026-12 sweep: open
  meshes' shadows, light boxes, parallel lights, masked reflections, two
  skies in a map, the player's def, doors in noclip. }

{ Is a shadow volume closed: each directed edge is met by its opposite }
function VolumeClosed(const V: TVector4List): Boolean;
var
  I, J, K, L, Balance: Integer;
  A, B: TVector4;

  function Same(const P, Q: TVector4): Boolean;
  begin
    Result := TVector4.Equals(P, Q, 0.001);
  end;

begin
  Result := True;
  for I := 0 to V.Count div 3 - 1 do
    for K := 0 to 2 do
    begin
      A := V.L[I * 3 + K];
      B := V.L[I * 3 + (K + 1) mod 3];
      Balance := 0;
      for J := 0 to V.Count div 3 - 1 do
        for L := 0 to 2 do
        begin
          if Same(V.L[J * 3 + L], A) and Same(V.L[J * 3 + (L + 1) mod 3], B) then
            Inc(Balance);
          if Same(V.L[J * 3 + L], B) and Same(V.L[J * 3 + (L + 1) mod 3], A) then
            Dec(Balance);
        end;
      if Balance <> 0 then
        Exit(False);
    end;
end;

procedure TestOpenMeshShadows;
const
  { a 2 x 2 quad in the y = 0 plane, counter-clockwise seen from above }
  QuadPoints: array [0..3] of TVector3 = (
    (X: -1; Y: 0; Z: 1), (X: 1; Y: 0; Z: 1), (X: 1; Y: 0; Z: -1), (X: -1; Y: 0; Z: -1));
  QuadIndexes: array [0..5] of Int32 = (0, 1, 2, 0, 2, 3);
  { a tetrahedron, faces outwards }
  TetraPoints: array [0..3] of TVector3 = (
    (X: 0; Y: 0; Z: 0), (X: 1; Y: 0; Z: 0), (X: 0; Y: 1; Z: 0), (X: 0; Y: 0; Z: 1));
  TetraIndexes: array [0..11] of Int32 = (0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3);
var
  Edges: TD3ShadowEdges;
  Open: Boolean;
  V: TVector4List;

  procedure Volume(const Light: TVector3; const Box: TBox3D);
  begin
    V.Clear;
    D3ShadowVolume(QuadPoints, QuadIndexes, Edges, TMatrix4.Identity, Light, Box, V);
  end;

begin
  V := TVector4List.Create;
  try
    Edges := D3ShadowEdges(QuadPoints, QuadIndexes, Open);
    Check(Open, 'a quad is open');
    CheckEquals(5, Length(Edges), 'a quad has 5 edges');
    { Doom 3's triangles facing away from the light cast: lit from its
      front a single quad casts nothing }
    Volume(Vector3(0, 10, 0), TBox3D.Empty);
    CheckEquals(0, V.Count, 'a quad lit from its front casts nothing');
    Volume(Vector3(0, -10, 0), TBox3D.Empty);
    { 2 triangles near, 2 at infinity, 4 sides of 2 }
    CheckEquals(36, V.Count, 'lit from behind it casts');
    Check(VolumeClosed(V), 'the open quad''s volume is closed');
    Volume(Vector3(0, -10, 0), Box3D(Vector3(-5, -20, -5), Vector3(5, 5, 5)));
    CheckEquals(36, V.Count, 'in the light''s box it casts');
    Volume(Vector3(0, -10, 0), Box3D(Vector3(2, -20, -5), Vector3(5, 5, 5)));
    CheckEquals(0, V.Count, 'outside the light''s box it doesn''t');

    Edges := D3ShadowEdges(TetraPoints, TetraIndexes, Open);
    Check(not Open, 'a tetrahedron is closed');
    CheckEquals(6, Length(Edges), 'a tetrahedron has 6 edges');
    V.Clear;
    D3ShadowVolume(TetraPoints, TetraIndexes, Edges, TMatrix4.Identity, Vector3(0.1, 0.1, 10), TBox3D.Empty, V);
    Check((V.Count > 0) and VolumeClosed(V), 'the tetrahedron''s volume is closed');
  finally
    FreeAndNil(V);
  end;
end;

procedure TestLightBoxes;
var
  Lo, Hi: TVector3;
begin
  { light_radius around the origin, whatever light_center is }
  LightVolumeBox(Vector3(10, 20, 30), TMatrix3.Identity, False, Vector3(100, 200, 300),
    TVector3.Zero, TVector3.Zero, TVector3.Zero, Lo, Hi);
  CheckVec(Vector3(-90, -180, -270), Lo, 'light box min');
  CheckVec(Vector3(110, 220, 330), Hi, 'light box max');
  { a projected one: from the origin to the target's plane }
  LightVolumeBox(Vector3(0, 0, 100), TMatrix3.Identity, True, Vector3(1, 1, 1),
    Vector3(0, 0, -50), Vector3(0, 20, 0), Vector3(10, 0, 0), Lo, Hi);
  CheckVec(Vector3(-10, -20, 50), Lo, 'projected light box min');
  CheckVec(Vector3(10, 20, 100), Hi, 'projected light box max');
end;

procedure TestReflectionMaskAndSky;
var
  M: TD3Material;
  Img: TCastleImage;
  Plain, Tinted: TVector3;
begin
  M := Decls.ParseMaterial('test/masked_glass',
    '{ maskcolor' + LineEnding + 'map makealpha(textures/test/metal_d.tga)' + LineEnding + '}' + LineEnding +
    '{ blend gl_dst_alpha, gl_one' + LineEnding + 'cubeMap env/testenv' + LineEnding +
    'texgen reflect' + LineEnding + 'red 0.5' + LineEnding + '}');
  try
    CheckEquals('env/testenv', M.ReflectCubeMap, 'masked glass reflects');
    CheckEquals('makealpha(textures/test/metal_d.tga)', M.ReflectMaskImage, 'its mask');
  finally
    FreeAndNil(M);
  end;
  M := Decls.ParseMaterial('test/plain_glass',
    '{ blend add' + LineEnding + 'cubeMap env/testenv' + LineEnding + 'texgen reflect' + LineEnding + '}');
  try
    CheckEquals('', M.ReflectMaskImage, 'plain glass has no mask');
  finally
    FreeAndNil(M);
  end;
  M := Decls.ParseMaterial('test/hellsky',
    '{ cameraCubeMap env/testsky' + LineEnding + 'texgen wobblesky .05 .05 .25' + LineEnding +
    'red .75' + LineEnding + '}');
  try
    CheckEquals('env/testsky', M.SkyCubeMap, 'wobblesky is a sky');
    CheckNear(0.25, M.SkyRotateSpeed, 'the sky turns', 0.0001);
    Check(M.SkyColorExpr[0] <> nil, 'the sky has a color');
    if M.SkyColorExpr[0] <> nil then
      CheckNear(0.75, M.SkyColorExpr[0].Eval(SurfaceContext(0)), 'its red', 0.0001);
  finally
    FreeAndNil(M);
  end;
  { castlecubeface's color }
  Img := EvaluateImageProgram('castlecubeface(0, env/testsky_forward)', ikColor);
  try
    Plain := Img.Colors[1, 1, 0].XYZ;
  finally
    FreeAndNil(Img);
  end;
  Img := EvaluateImageProgram('castlecubeface(0, env/testsky_forward, 0.5, 0.5, 0.5)', ikColor);
  try
    Tinted := Img.Colors[1, 1, 0].XYZ;
  finally
    FreeAndNil(Img);
  end;
  CheckVec(Plain * 0.5, Tinted, 'a sky face times its color');
end;

procedure TestNoclipDoorsAndPlayerDef;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Door1: TD3Mover;
  Eye: TVector3;
  I: Integer;
  Urls: TCastleStringArray6;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for noclip doors');
    CheckEquals(1, Length(Map.SkyMaterials), 'one sky in the test map');
    Check(Map.SkyboxUrls(Map.SkyMaterial, Urls), 'the sky has its six images');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Check(Game.PlayerDef = Decls.EntityDef('player_test'), 'no def_player: the usual player');
    Door1 := nil;
    for I := 0 to Game.Movers.Count - 1 do
      if Game.Movers[I].Brush.Entity.Name = 'door_1' then
        Door1 := Game.Movers[I];
    if Door1 = nil then
    begin
      Check(False, 'door_1 for noclip');
      Exit;
    end;
    Eye := D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerFlying := True;
    Game.NoclipTouchesTriggers := False;
    for I := 1 to 20 do
      Game.Update(0.05, Eye);
    Check(Door1.State = dsClosed, 'a door stays shut for a noclip player');
    Game.PlayerFlying := False;
    for I := 1 to 20 do
      Game.Update(0.05, Eye);
    Check(Door1.State <> dsClosed, 'and opens for a walking one');
    { nor does noclip pick items up }
    Eye := D3ToCge(Vector3(0, -210, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Armor := 0;
    Game.PlayerFlying := True;
    Game.Update(0.05, Eye);
    Game.Update(0.05, Eye);
    CheckEquals(0, Game.Armor, 'noclip leaves item_armor_1');
    Game.PlayerFlying := False;
    Game.Update(0.05, Eye);
    Game.Update(0.05, Eye);
    Check(Game.Armor > 0, 'a walking player takes it');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;

  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Map.LoadMap('testmap');
    Map.MapFile.Entities[0].SetValue('def_player', 'weapon_test_pistol');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Check(Game.PlayerDef = Decls.EntityDef('weapon_test_pistol'), 'worldspawn''s def_player');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ A lift shows and is lit where it is, not where the map put it, and a lamp
  a script bound to it rides with it (recycling2's elev1, elev2_light). }
procedure TestMoversAreasAndLights;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Lift: TD3BrushEntity;
  Eye, Start: TVector3;
  L, I: Integer;
  LampY, LiftY, Moved: Single;
  StartAreas: TD3IntArray;

  procedure Step(const Seconds: Single);
  var
    J: Integer;
  begin
    for J := 1 to Round(Seconds / 0.05) do
      Game.Update(0.05, Eye);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for movers'' areas');
    { a brush entity carried to the other room }
    Lift := Map.FindBrush('crate_1');
    Check(Lift <> nil, 'find crate_1');
    if Lift = nil then
      Exit;
    StartAreas := Copy(Lift.Areas);
    Start := Lift.Scene.Translation;
    Check(Length(StartAreas) > 0, 'crate_1 is in an area');
    Map.UpdateVisibility(nil);
    CheckEquals(StartAreas[0], Lift.Areas[0], 'not moved: the same areas');
    Lift.Scene.Translation := D3ToCge(Vector3(420, -250, 40));
    Map.UpdateVisibility(nil);
    CheckEquals(1, Length(Lift.Areas), 'room B is one area');
    CheckEquals(Map.AreaAt(Lift.Scene.Translation), Lift.Areas[0], 'a moved entity is in the area it moved to');
    Lift.Scene.Translation := Start;
    Map.UpdateVisibility(nil);
    CheckEquals(StartAreas[0], Lift.Areas[0], 'and back');

    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    L := Map.FindLight('light_2');
    Lift := Map.FindBrush('lift_1');
    Check((L >= 0) and (Lift <> nil), 'find light_2 and lift_1');
    if (L < 0) or (Lift = nil) then
      Exit;
    Game.RunScriptFunction('test_bind_light');
    Game.Update(0.05, Eye);
    LampY := Map.Light(L).Location.Y - Lift.Scene.Translation.Y;
    LiftY := Lift.Scene.Translation.Y;
    Moved := 0;
    for I := 1 to 60 do
    begin
      Step(0.05);
      Moved := Max(Moved, Abs(Lift.Scene.Translation.Y - LiftY));
      if Abs(Map.Light(L).Location.Y - Lift.Scene.Translation.Y - LampY) > 0.05 then
      begin
        Check(False, 'the bound lamp rides with the lift');
        Break;
      end;
    end;
    Check(Moved > 16, 'the lift moved with the lamp');
    Game.RunScriptFunction('test_unbind_light');
    Game.Update(0.05, Eye);
    LampY := Map.Light(L).Location.Y;
    Step(3);
    CheckNear(LampY, Map.Light(L).Location.Y, 'the unbound lamp stays');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Fog goes over whole triangles: the ones that touch its box. }
procedure TestFogSplit;
var
  Points: TVector3List;
  Indexes, InIndexes, OutIndexes: TInt32List;
begin
  Points := TVector3List.Create;
  Indexes := TInt32List.Create;
  InIndexes := TInt32List.Create;
  OutIndexes := TInt32List.Create;
  try
    { one inside, one that reaches out of the box, one outside }
    Points.AddRange([Vector3(1, 1, 1), Vector3(2, 1, 1), Vector3(1, 2, 1),
      Vector3(5, 5, 5), Vector3(50, 5, 5), Vector3(5, 50, 5),
      Vector3(20, 0, 0), Vector3(30, 0, 0), Vector3(20, 9, 0)]);
    Indexes.AddRange([0, 1, 2, 6, 7, 8, 3, 4, 5]);
    D3SplitAtBox(Points, Indexes, Box3D(Vector3(0, 0, 0), Vector3(10, 10, 10)), InIndexes, OutIndexes);
    CheckEquals(6, InIndexes.Count, 'the triangles that touch the fog''s box');
    CheckEquals(3, OutIndexes.Count, 'the triangle outside it');
    CheckEquals(3, InIndexes[3], 'the one that reaches out is whole');
    CheckEquals(6, OutIndexes[0], 'the one outside');
  finally
    FreeAndNil(Points);
    FreeAndNil(Indexes);
    FreeAndNil(InIndexes);
    FreeAndNil(OutIndexes);
  end;
end;
