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
  Geometry: TIndexedTriangleSetNode;
  Coord: TCoordinateNode;
  Caster: TD3OpenCaster;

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

    { a precomputed volume ("_prelight_...") is drawn as it is }
    Geometry := TIndexedTriangleSetNode.Create;
    Coord := TCoordinateNode.Create;
    Coord.SetPoint(TetraPoints);
    Geometry.Coord := Coord;
    Geometry.SetIndex(TetraIndexes);
    Caster := TD3OpenCaster.Create(Geometry, True);
    try
      Check(Caster.IsVolume and (Length(Caster.Indexes) = Length(TetraIndexes)) and (Length(Caster.Edges) = 0),
        'a shadow volume keeps its triangles, no silhouette');
    finally
      FreeAndNil(Caster);
      FreeAndNil(Geometry);
    end;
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
  RemoveMe: TRemoveType;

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
    { idLight::On starts the light shader's time again (shaderParm4
      -time), and the shader adds that offset itself: the time it gets is
      the game's }
    Map.SetLightOn(L, False);
    RemoveMe := rtNone;
    Map.Update(1.5, RemoveMe);
    Map.SetLightOn(L, True);
    Check(Map.Time > 1, 'the map''s time runs');
    CheckNear(-Map.Time, Map.Light(L).Parms.Parms[4], 'a light that comes on gets the time offset -time');
    CheckNear(Map.Time, Map.LightExprContext(L).Time, 'light shaders get the game time as it is');
    { looping light sounds start at a point of their own, the same every run }
    CheckEquals(D3SoundStartPoint('light_2265', 600), D3SoundStartPoint('light_2265', 600), 'a light''s sound starts at the same point every run');
    Check((D3SoundStartPoint('light_1', 600) <> D3SoundStartPoint('light_2', 600)) or
      (D3SoundStartPoint('light_2', 600) <> D3SoundStartPoint('light_3', 600)), 'lights with one sound start it at different points');
    Check((D3SoundStartPoint('light_7', 600) >= 0) and (D3SoundStartPoint('light_7', 600) < 600), 'within the sound');
    CheckEquals(0, D3SoundStartPoint('light_7', 0), 'an empty sound starts at 0');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Fog goes over whole triangles: the ones that touch its box. The fog
  lights are lights to the game: off they are black, they fade and move. }
procedure TestFogLights;
var
  Points: TVector3List;
  Indexes: TInt32List;
  Masks: TD3IntArray;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Fog, Off, I, Both, Turned: Integer;

  { the uniforms the effects under Map have for the fog at Top }
  function Uniform(const Node: TX3DNode; const Name: String): TX3DField;
  begin
    Result := Node.Field(Name);
  end;

  procedure CountEffects(const Scene: TCastleScene);
  var
    Shapes: TShapeList;
    S: TShape;
    K: Integer;
    Effect: TX3DNode;
  begin
    if Scene = nil then
      Exit;
    Shapes := Scene.Shapes.TraverseList(False);
    for S in Shapes do
    begin
      if S.State.Effects <> nil then
        for K := 0 to S.State.Effects.Count - 1 do
        begin
          Effect := S.State.Effects[K];
          if Uniform(Effect, 'd3_fog_color_1') <> nil then
          begin
            Inc(Both);
            if ((Uniform(Effect, 'd3_fog_up_0') as TSFFloat).Value > 0) and
               ((Uniform(Effect, 'd3_fog_up_1') as TSFFloat).Value < 0) then
              Inc(Turned);
          end;
        end;
      if (S.Node <> nil) and (S.Node.Appearance <> nil) then
        for K := 0 to S.Node.Appearance.FdEffects.Count - 1 do
          if Uniform(S.Node.Appearance.FdEffects[K], 'd3_fog_color_1') <> nil then
            Inc(Both);
    end;
  end;

begin
  Points := TVector3List.Create;
  Indexes := TInt32List.Create;
  try
    { one inside, one that reaches out of the box, one outside }
    Points.AddRange([Vector3(1, 1, 1), Vector3(2, 1, 1), Vector3(1, 2, 1),
      Vector3(5, 5, 5), Vector3(50, 5, 5), Vector3(5, 50, 5),
      Vector3(20, 0, 0), Vector3(30, 0, 0), Vector3(20, 9, 0)]);
    Indexes.AddRange([0, 1, 2, 6, 7, 8, 3, 4, 5]);
    Masks := D3TriangleBoxes(Points, Indexes, [Box3D(Vector3(0, 0, 0), Vector3(10, 10, 10)),
      Box3D(Vector3(4, 0, 0), Vector3(25, 20, 20))]);
    CheckEquals(3, Length(Masks), 'a mask a triangle');
    CheckEquals(1, Masks[0], 'the triangle inside touches the first fog');
    CheckEquals(2, Masks[1], 'the one outside only the second');
    CheckEquals(3, Masks[2], 'the one that reaches out both');
  finally
    FreeAndNil(Points);
    FreeAndNil(Indexes);
  end;

  World := TCastleRootTransform.Create(nil);
  Game := nil;
  try
    Map := TDoom3Map.Create(World);
    World.Add(Map);
    { the fog of the screen leaves the surfaces without one }
    D3ScreenFog := 1;
    Check(Map.LoadMap('testmap'), 'load testmap for its screen fog');
    Both := 0;
    for I := 0 to Map.AreaCount - 1 do
      CountEffects(Map.AreaScene(I));
    {$if declared(ScreenTexturesLate)}
    CheckEquals(0, Both, 'screen fog: no surface has a fog effect');
    {$endif}
    { the surfaces' own fog }
    D3ScreenFog := 0;
    Check(Map.LoadMap('testmap'), 'load testmap for its fog lights');
    D3ScreenFog := -1;
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Fog := Map.FindLight('fog_1');
    Off := Map.FindLight('fog_2');
    Check((Fog >= 0) and (Off >= 0), 'the fog lights are lights');
    if (Fog < 0) or (Off < 0) then
      Exit;
    Check((Map.Light(Fog).Fog >= 0) and (Map.Light(Map.FindLight('light_1')).Fog < 0), 'known as fog');
    Both := 0;
    Turned := 0;
    for I := 0 to Map.AreaCount - 1 do
      CountEffects(Map.AreaScene(I));
    Check(Both > 0, 'the floor is in both fogs');
    CheckEquals(Both, Turned, 'the fog light turned upside down comes in from below');
    CheckNear(0.6, Map.Light(Fog).Color.Y, 'a fog''s color');
    CheckNear(0, Map.Light(Off).Color.Y, 'a fog that is off is black');
    CheckNear(0, Map.LightStrengthAt(Fog, Map.Light(Fog).Location), 'it lights nothing');
    Check(not Map.Light(Off).StartOn, 'start_off');
    Game.Activate(Game.FindEntity('fog_2'));
    Game.Update(0.05, D3ToCge(Vector3(420, -250, 68)));
    CheckNear(0.3, Map.Light(Off).Color.Y, 'switched on it has its color');

    { target_fadeentity fades color and distance }
    Game.Activate(Game.FindEntity('target_fadefog_1'));
    for I := 1 to 10 do
      Game.Update(0.05, D3ToCge(Vector3(420, -250, 68)));
    Check((Map.Light(Fog).Parms.Parms[3] > 500) and (Map.Light(Fog).Parms.Parms[3] < 4900),
      'half a second into the fade the fog is thinner');
    for I := 1 to 15 do
      Game.Update(0.05, D3ToCge(Vector3(420, -250, 68)));
    CheckNear(5000, Map.Light(Fog).Parms.Parms[3], 'then at the target''s distance');
    CheckNear(0.2, Map.Light(Fog).Color.Y, 'and color');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Surfaces that burn away, stages that draw nothing, two lighting sets. }
procedure TestBurnStages;
var
  M: TD3Material;
  Ctx: TD3ExprContext;
begin
  M := Decls.ParseMaterial('test/inline_burn',
    '{ blend diffusemap' + LineEnding + 'map d.tga' + LineEnding + '}' + LineEnding +
    '{' + LineEnding + 'if ( parm7 == 0 )' + LineEnding + 'blend gl_zero, gl_one' + LineEnding +
    'map noise.tga' + LineEnding + '}' + LineEnding +
    '{' + LineEnding + 'if ( parm7 )' + LineEnding + 'blend gl_zero, gl_one' + LineEnding +
    'map noise.tga' + LineEnding + 'alphaTest 0.05 + 0.3 * ( time - parm7 )' + LineEnding + '}' + LineEnding +
    '{' + LineEnding + 'if ( parm7 )' + LineEnding + 'blend add' + LineEnding +
    'map noise.tga' + LineEnding + 'alphaTest 0.3 * ( time - parm7 )' + LineEnding + '}');
  try
    Check(Length(M.BurnStages) > 0, 'a surface that burns away');
    CheckEquals('d.tga', M.DiffuseImage, 'is drawn by its diffuse map');
    Ctx := DefaultExprContext;
    Ctx.Time := 12;
    Ctx.Parms[7] := 10;
    CheckNear(0.65, M.BurnCutoff(Ctx, False), 'two seconds later up to 0.65 is gone');
    CheckNear(0.6, M.BurnCutoff(Ctx, True), 'and the edge glows from 0.6');
  finally M.Free end;

  M := Decls.ParseMaterial('test/inline_lavarock',
    '{ blend bumpmap map gloss_local.tga }' + LineEnding +
    '{ blend specularmap map gloss_s.tga }' + LineEnding +
    '{ blend bumpmap map rock_local.tga }' + LineEnding +
    '{ blend diffusemap map rock_d.tga }' + LineEnding +
    '{ blend specularmap map rock_s.tga }');
  try
    CheckEquals('rock_local.tga', M.BumpImage, 'the set with the diffuse map is the surface');
    CheckEquals('rock_s.tga', M.SpecularImage, 'its highlights too');
  finally M.Free end;
end;

{ deform particle: over the whole surface by its area, deform particle2:
  the system at every triangle. }
procedure TestSurfaceParticles;
var
  Decl: TD3ParticleDecl;
  Emitter: TD3ParticleEmitter;
  { a 128 x 128 floor: 4 units of 4096 }
  Floor: array [0..5] of TVector3;
  Count, Each: Integer;
begin
  Floor[0] := Vector3(0, 0, 0);
  Floor[1] := Vector3(0, 128, 0);
  Floor[2] := Vector3(128, 128, 0);
  Floor[3] := Floor[0];
  Floor[4] := Floor[2];
  Floor[5] := Vector3(128, 0, 0);
  Decl := ParticleDecl('test_steam');
  Check(Decl <> nil, 'test_steam');
  if Decl = nil then
    Exit;
  Each := Decl.Stages[0].Count + Decl.Stages[1].Count;
  Emitter := TD3ParticleEmitter.Create(Decl, 0);
  try
    Count := Emitter.SetSurface(Floor, False);
    CheckEquals(4 * Each, Count, 'the count for every 4096 square units');
  finally FreeAndNil(Emitter) end;
  Emitter := TD3ParticleEmitter.Create(Decl, 0);
  try
    Count := Emitter.SetSurface(Floor, True);
    CheckEquals(2 * Each, Count, 'the count for every triangle');
  finally FreeAndNil(Emitter) end;
  Floor[2] := Vector3(8, 8, 0);
  Floor[1] := Vector3(0, 8, 0);
  Floor[4] := Floor[2];
  Floor[5] := Vector3(8, 0, 0);
  Emitter := TD3ParticleEmitter.Create(Decl, 0);
  try
    CheckEquals(0, Emitter.SetSurface(Floor, False), 'a surface too small for one');
  finally FreeAndNil(Emitter) end;
end;

{ 2026-12-12: the lamps' flares, lit materials without a diffuse or bump
  map, two sided surfaces, a LWO surface's color. }
{ A LWO2 model of one triangle whose surface "textures/test/metal" has the
  color (0.5, 0.25, 1) and no vertex colors. }
function ColoredLwo: TMemoryStream;

  function U2(const V: Integer): AnsiString;
  begin
    Result := Chr(V shr 8) + Chr(V and 255);
  end;

  function U4(const V: Cardinal): AnsiString;
  begin
    Result := U2(V shr 16) + U2(V and $FFFF);
  end;

  function F4(const V: Single): AnsiString;
  begin
    Result := U4(PCardinal(@V)^);
  end;

  function Chunk(const Id, Data: AnsiString): AnsiString;
  begin
    Result := Id + U4(Length(Data)) + Data;
    if Odd(Length(Data)) then
      Result := Result + #0;
  end;

var
  Surface, Body: AnsiString;
begin
  Surface := 'textures/test/metal' + #0; { 20 bytes }
  Body := 'LWO2' + Chunk('TAGS', Surface) +
    Chunk('PNTS', F4(0) + F4(0) + F4(0) + F4(1) + F4(0) + F4(0) + F4(0) + F4(1) + F4(0)) +
    Chunk('POLS', 'FACE' + U2(3) + U2(0) + U2(1) + U2(2)) +
    Chunk('PTAG', 'SURF' + U2(0) + U2(0)) +
    Chunk('SURF', Surface + #0#0 + 'COLR' + U2(14) + F4(0.5) + F4(0.25) + F4(1) + U2(0));
  Body := 'FORM' + U4(Length(Body)) + Body;
  Result := TMemoryStream.Create;
  Result.WriteBuffer(Body[1], Length(Body));
  Result.Position := 0;
end;

procedure TestFlaresAndLitStages;
const
  { a quad in the y = 0 plane, clockwise seen from above (Doom 3's front) }
  Points: array [0..3] of TVector3 = (
    (X: 0; Y: 0; Z: 0), (X: 8; Y: 0; Z: 0), (X: 8; Y: 0; Z: 2), (X: 0; Y: 0; Z: 2));
  Indexes: array [0..5] of Int32 = (0, 2, 1, 0, 3, 2);
  Strip: array [0..5] of Int32 = (0, 2, 1, 0, 2, 1);
var
  Corners: TD3Vector3Array;
  Normal: TVector3;
  Shape: TShapeNode;
  M: TD3Material;
  Geometry: TIndexedTriangleSetNode;
  I: Integer;
  Area: Single;
  Model: TD3StaticModel;
  Stream: TMemoryStream;
begin
  Check(D3QuadWinding(Points, Indexes, Corners, Normal), 'two triangles are one quad');
  CheckEquals(4, Length(Corners), 'the quad has four corners');
  CheckNear(1, Abs(Normal.Y), 'its normal is the y axis');
  { the corners go around: the sum of the cross products is twice the area,
    and turns like the triangles }
  Area := 0;
  if Length(Corners) = 4 then
    for I := 0 to 3 do
      Area := Area + TVector3.CrossProduct(Corners[(I + 1) mod 4], Corners[I]).Y;
  CheckNear(32, Area * Normal.Y, 'the corners are in order, turning like the triangles');
  Check(not D3QuadWinding(Points, Strip, Corners, Normal), 'the same triangle twice is no quad');
  Check(not D3QuadWinding(Points, [0, 2, 1], Corners, Normal), 'one triangle is no quad');

  Check(D3QuadWinding(Points, Indexes, Corners, Normal), 'the quad again');
  Shape := FlareShapeNode(Corners, Normal, 'textures/test/flare2', nil);
  try
    Geometry := Shape.Geometry as TIndexedTriangleSetNode;
    CheckEquals(54, Geometry.FdIndex.Count, 'a flare has 18 triangles');
    CheckEquals(16, (Geometry.Coord as TCoordinateNode).FdPoint.Count, 'of 16 vertexes');
    CheckEquals(4, Geometry.FdAttrib.Count, 'and four vertex attributes');
    Check(Shape.Collision = scNone, 'nothing collides with it');
    Check(not Shape.Appearance.ShadowCaster, 'it casts no shadow');
    { flare2's size is 24 }
    CheckNear(8 + 2 * 25, Shape.BBox.Size.X, 'its box has room for the border');
  finally
    Shape.Free;
  end;

  { the lamps' _quadratic image: the flare's shader makes it }
  M := Decls.ParseMaterial('test/inline_flare', 'deform flare 16' + LineEnding +
    '{ blend add map _quadratic colored vertexColor }');
  CheckEquals('_quadratic', M.StageImage, 'a flare stage with _quadratic is drawn');
  M.Free;

  { hell's lava: lit by its specular map only, over black }
  M := Decls.ParseMaterial('test/inline_lava',
    '{ blend bumpmap map l_local.tga scale 2, 2' + LineEnding + '}' + LineEnding +
    '{ blend specularmap map l_s.tga }' + LineEnding +
    '{ blend add map l_fx.tga }');
  CheckEquals(D3BlackImage, M.DiffuseImage, 'a lit material without a diffuse map is black');
  CheckEquals('l_fx.tga', M.StageImage, 'its glow is an overlay');
  CheckEquals(1, M.OverlayCount, 'one overlay');
  CheckEquals(1, Length(M.DiffuseTexOps), 'with the bump map''s texture matrix');
  M.Free;
  M := Decls.ParseMaterial('test/inline_lava2', 'translucent' + LineEnding +
    '{ blend bumpmap map l_local.tga }' + LineEnding + '{ blend add map l_fx.tga }');
  CheckEquals('', M.DiffuseImage, 'a translucent one shows what is behind it');
  M.Free;

  { the colors of lit stages (xiantex3_dark's rgb .5) }
  M := Decls.ParseMaterial('test/inline_dark', 'bumpmap l_local.tga' + LineEnding +
    '{ blend diffusemap map l_d.tga' + LineEnding + 'rgb .5' + LineEnding + '}' + LineEnding +
    '{ blend specularmap map l_s.tga' + LineEnding + 'red parm0' + LineEnding + '}');
  Check((M.DiffuseColorExpr[0] <> nil) and M.DiffuseColorExpr[2].IsConstant and
    (M.SpecularColorExpr[0] <> nil) and (M.SpecularColorExpr[1] = nil), 'lit stages'' colors');
  if M.DiffuseColorExpr[0] <> nil then
    CheckNear(0.5, M.DiffuseColorExpr[0].Eval(Default(TD3ExprContext)), 'rgb .5');
  M.Free;
  { two lit sets without vertex colors: only the first is drawn, so it
    doesn't fade away }
  M := Decls.ParseMaterial('test/inline_fade', '{ blend diffusemap map l_d.tga' + LineEnding +
    'rgb 1 - time' + LineEnding + '}' + LineEnding +
    '{ blend diffusemap map l_d2.tga' + LineEnding + 'rgb time' + LineEnding + '}');
  Check(M.DiffuseColorExpr[0] = nil, 'a fade to a set that isn''t drawn is left out');
  M.Free;

  { a LWO surface's own color is its vertex color }
  Stream := ColoredLwo;
  Model := TD3StaticModel.Create;
  try
    Check(Model.LoadLwo(Stream), 'the colored model loads');
    CheckEquals(1, Model.Surfaces.Count, 'with one surface');
    if Model.Surfaces.Count = 1 then
    begin
      CheckEquals(3, Length(Model.Surfaces[0].Colors), 'its vertexes have colors');
      if Length(Model.Surfaces[0].Colors) = 3 then
        Check(TVector4.Equals(Model.Surfaces[0].Colors[0], Vector4(0.5, 0.25, 1, 1), 0.01),
          'the surface''s color');
    end;
  finally
    Model.Free;
    Stream.Free;
  end;

  CheckNear(0, DefaultSpecular, 'no highlights without a specular map');
end;

{ Static models' normals: their own, smooth ones without any. }
procedure TestStaticModelNormals;
const
  Ase =
    '*MATERIAL_LIST { *MATERIAL_COUNT 1 *MATERIAL 0 { *MATERIAL_NAME "a" *MAP_DIFFUSE {' +
    ' *BITMAP "//base/textures/test/normals.tga" *UVW_U_TILING 1 *UVW_V_TILING 1 } } }' + LineEnding +
    '*GEOMOBJECT { *NODE_TM { *TM_ROW0 0 1 0 *TM_ROW1 -1 0 0 *TM_ROW2 0 0 1 } *MESH {' + LineEnding +
    ' *MESH_NUMVERTEX 3 *MESH_NUMFACES 1' + LineEnding +
    ' *MESH_VERTEX_LIST { *MESH_VERTEX 0 0 0 0 *MESH_VERTEX 1 1 0 0 *MESH_VERTEX 2 0 1 0 }' + LineEnding +
    ' *MESH_FACE_LIST { *MESH_FACE 0: A: 0 B: 1 C: 2 AB: 1 BC: 1 CA: 1 *MESH_SMOOTHING 1 *MESH_MTLID 0' + LineEnding +
    ' } *MESH_NORMALS { *MESH_FACENORMAL 0 0 0 1' + LineEnding +
    ' *MESH_VERTEXNORMAL 0 1 0 0 *MESH_VERTEXNORMAL 2 0 1 0 *MESH_VERTEXNORMAL 1 0 0 1 } }' + LineEnding +
    ' *MATERIAL_REF 0 }';
var
  S: TD3StaticSurface;
  N: TVector3List;
  Model: TD3StaticModel;
  M: TD3Material;
  I: Integer;
begin
  { a floor and a wall, meeting at two positions: 0 / 3 and 1 / 5 }
  S := TD3StaticSurface.Create;
  try
    S.Material := 'test/no_such_material';
    S.Positions := [Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(0, 10, 0),
      Vector3(0, 0, 0), Vector3(0, 0, 10), Vector3(10, 0, 0)];
    S.Indexes := [0, 1, 2, 3, 4, 5];
    SetLength(S.TexCoords, 6);
    S.TexCoords[3] := Vector2(0.5, 0.5);
    N := S.ComputeNormals;
    CheckVec(Vector3(0, 0.7071, 0.7071), N[0], 'smooth across the edge');
    CheckVec(N[0], N[3], 'over a texture seam too');
    CheckVec(Vector3(0, 0, 1), N[2], 'the floor''s own corner');
    N.Free;
    S.SeamNormals := True;
    N := S.ComputeNormals;
    CheckVec(Vector3(0, 0, 1), N[0], 'a seam kept');
    N.Free;

    SetLength(S.Normals, 6);
    for I := 0 to 5 do
      if I < 3 then
        S.Normals[I] := Vector3(0, 0, 1)
      else
        S.Normals[I] := Vector3(0, 1, 0);
    N := S.ComputeNormals;
    CheckVec(Vector3(0, 0, 1), N[1], 'the model''s own normals: a hard edge (the floor)');
    CheckVec(Vector3(0, 1, 0), N[5], 'and the wall');
    N.Free;
    S.Normals[5] := Vector3(0, 0.1, 0.995);
    N := S.ComputeNormals;
    CheckVec(Vector3(0, 0, 1), N[5], 'nearly the same normal at a vertex: one');
    N.Free;
    S.NormalsFinal := True;
    N := S.ComputeNormals;
    CheckVec(Vector3(0, 0.1, 0.995), N[5], 'Doom 3 BFG''s are as they are');
    N.Free;
  finally
    S.Free;
  end;

  Model := TD3StaticModel.Create;
  try
    Check(Model.LoadAse(Ase), 'an ASE with normals loads');
    if (Model.Surfaces.Count = 1) and (Length(Model.Surfaces[0].Normals) = 3) then
    begin
      CheckVec(Vector3(0, 1, 0), Model.Surfaces[0].Normals[0], 'its normals are turned by the object''s matrix');
      CheckVec(Vector3(0, 0, 1), Model.Surfaces[0].Normals[1], 'by vertex number, not order');
      CheckVec(Vector3(-1, 0, 0), Model.Surfaces[0].Normals[2], 'the third');
    end else
      Check(False, 'an ASE''s normals');
  finally
    Model.Free;
  end;

  M := Decls.ParseMaterial('test/inline_renderbump', 'renderbump -size 256 256 a.tga b.lwo' + LineEnding +
    'unsmoothedTangents' + LineEnding + '{ blend diffusemap map a.tga }');
  Check(M.RenderBump and M.UnsmoothedTangents and (M.DiffuseImage = 'a.tga'), 'renderbump and unsmoothedTangents');
  M.Free;
end;

function AlwaysTwoSided(const MaterialName: String): Boolean;
begin
  Result := MaterialName <> 'one';
end;

procedure TestDropModelBackSides;
var
  M: TBfgModel;

  function Surface(const Material: String; const Indexes: array of Int32): TBfgSurface;
  var
    I: Integer;
  begin
    Result := Default(TBfgSurface);
    Result.Material := Material;
    SetLength(Result.Verts, 4);
    for I := 0 to 3 do
    begin
      Result.Verts[I] := Default(TBfgVertex);
      Result.Verts[I].Position := Vector3(I, I * I, 5);
    end;
    SetLength(Result.Indexes, Length(Indexes));
    for I := 0 to High(Indexes) do
      Result.Indexes[I] := Indexes[I];
  end;

begin
  M := Default(TBfgModel);
  M.Surfaces := [Surface('fence', [0, 1, 2, 0, 2, 3]), Surface('one', [0, 1, 2]),
    Surface('fence', [1, 0, 2, 2, 0, 3]), Surface('one', [1, 0, 2]), Surface('fence', [0, 1, 2, 0, 2, 3])];
  CheckEquals(1, DropModelBackSides(M, @AlwaysTwoSided), 'a back side of its own is taken away');
  CheckEquals(6, Length(M.Surfaces[0].Indexes), 'the front stays');
  CheckEquals(0, Length(M.Surfaces[2].Indexes), 'the back is empty');
  CheckEquals(3, Length(M.Surfaces[3].Indexes), 'one sided materials'' stay');
  CheckEquals(6, Length(M.Surfaces[4].Indexes), 'one facing the same way stays');
end;

{ Doom 3 BFG's two sided surfaces have a turned copy of themselves
  (R_CreateBackSides): taken away when loading. }
procedure TestDropBackSides;
var
  S, Other: TBfgSurface;
  I: Integer;
begin
  S := Default(TBfgSurface);
  SetLength(S.Verts, 8);
  for I := 0 to 7 do
  begin
    S.Verts[I] := Default(TBfgVertex);
    S.Verts[I].Position := Vector3(I mod 4, Sqr(I mod 4), 5);
    S.Verts[I].Normal := Vector3(0, 0, 1 - 2 * (I div 4));
  end;
  { the triangles in another order than the tools made them }
  S.Indexes := [0, 1, 2, 4, 6, 5, 0, 2, 3, 4, 7, 6];
  Other := S;
  Check(DropBackSides(S), 'a turned copy is found');
  CheckEquals(4, Length(S.Verts), 'half of the vertexes stay');
  CheckEquals(6, Length(S.Indexes), 'half of the triangles stay');
  if Length(S.Indexes) = 6 then
    Check((S.Indexes[0] = 0) and (S.Indexes[2] = 2) and (S.Indexes[5] = 3), 'the front ones');
  Check(not DropBackSides(S), 'nothing more to take away');

  { two sheets that aren't copies of each other }
  SetLength(Other.Verts, 8);
  Other.Verts[6].Position := Vector3(9, 9, 9);
  Check(not DropBackSides(Other), 'another shape stays whole');
  CheckEquals(8, Length(Other.Verts), 'with all its vertexes');
end;

{ Surfaces that too many lights reach are split, and lights that closed
  doors cut off from the view are out. }
procedure TestCrowdedSurfacesAndClosedLights;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Camera: TCastleCamera;
  I, Whole, Triangles, SavedLimit, Near, Far: Integer;

  procedure Load(out Shapes, Tris: Integer);
  var
    A: Integer;
  begin
    Check(Map.LoadMap('testmap'), 'load testmap for crowded surfaces');
    Shapes := 0;
    Tris := 0;
    for A := 0 to Map.AreaCount - 1 do
    begin
      Shapes := Shapes + Map.AreaScene(A).Shapes.TraverseList(False).Count;
      Tris := Tris + Map.AreaScene(A).TrianglesCount;
    end;
  end;

var
  WholeTriangles: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  SavedLimit := D3CrowdedLights;
  try
    Map := TDoom3Map.Create(World);
    World.Add(Map);
    Camera := TCastleCamera.Create(World);
    World.Add(Camera);
    Map.SpawnModels := False;
    Load(Whole, WholeTriangles);
    D3CrowdedLights := 2;
    Load(I, Triangles);
    Check(I > Whole, 'surfaces with over 2 lights are split');
    CheckEquals(WholeTriangles, Triangles, 'into the same triangles');
    D3CrowdedLights := SavedLimit;
    Load(I, Triangles);
    CheckEquals(Whole, I, 'nothing to split with the usual limit');

    { room A, its door shut; light_1 is there, light_2 in room B }
    Camera.ProjectionMatrix := PerspectiveProjectionMatrixDeg(60, 1, 1, 10000);
    Camera.SetView(D3ToCge(Vector3(-160, -160, 40)), Vector3(1, 0, 0), Vector3(0, 1, 0));
    Near := -1;
    Far := -1;
    for I := 0 to Map.LightCount - 1 do
      if (Map.Light(I).Node.Intensity > 0) and not Map.Light(I).NoShadows then
      begin
        if (Near < 0) and (Map.Light(I).CenterArea = 0) then
          Near := I;
        if (Far < 0) and (Map.Light(I).CenterArea = 1) then
          Far := I;
      end;
    Check((Near >= 0) and (Far >= 0), 'a light in each room');
    if (Near >= 0) and (Far >= 0) then
    begin
      Map.UpdateVisibility(Camera);
      Check(not Map.Light(Far).ClosedOff, 'the door is open: the far room''s light is on');
      for I := 0 to High(Map.Portals.PortalClosed) do
        Map.Portals.PortalClosed[I] := True;
      Map.UpdateVisibility(Camera);
      Check(Map.Light(Far).ClosedOff, 'the door is shut: it is out');
      CheckNear(0, Map.Light(Far).Node.Intensity, 'at intensity 0');
      Check(Map.Light(Far).Node.IsOn, 'but still in the shaders');
      CheckNear(0, Map.LightStrengthAt(Far, Map.Light(Far).Location), 'it lights nothing');
      Check(Map.Light(Near).Node.Intensity > 0, 'the near light stays');
      for I := 0 to High(Map.Portals.PortalClosed) do
        Map.Portals.PortalClosed[I] := False;
      Map.UpdateVisibility(Camera);
      Check(Map.Light(Far).Node.Intensity > 0, 'the door opens: it shines again');
    end;
  finally
    D3CrowdedLights := SavedLimit;
    FreeAndNil(World);
  end;
end;

{ md5 models: vertexes on a texture's seam share their normal, and mirrored
  triangles get the opposite bitangent. }
procedure TestMd5MirroredMesh;
const
  { a fold of two quads along y, the second one's texture mirrored }
  Model = 'MD5Version 10 commandline "" numJoints 1 numMeshes 1' + LineEnding +
    'joints { "origin" -1 ( 0 0 0 ) ( 0 0 0 ) }' + LineEnding +
    'mesh { shader "textures/test/metal" numverts 4' + LineEnding +
    'vert 0 ( 0 0 ) 0 1' + LineEnding + 'vert 1 ( 1 0 ) 1 1' + LineEnding +
    'vert 2 ( 0 1 ) 2 1' + LineEnding + 'vert 3 ( 0 0.1 ) 3 1' + LineEnding +
    'numtris 2 tri 0 0 1 2 tri 1 1 3 2' + LineEnding +
    'numweights 4' + LineEnding +
    'weight 0 0 1 ( 0 0 0 )' + LineEnding + 'weight 1 0 1 ( 10 0 0 )' + LineEnding +
    'weight 2 0 1 ( 10 10 0 )' + LineEnding + 'weight 3 0 1 ( 10 0 10 )' + LineEnding + '}';
var
  M: TD3Md5Model;
  Mesh: TD3Md5Mesh;
  I, Shared: Integer;
begin
  M := TD3Md5Model.Create;
  try
    Check(M.LoadFromText(Model), 'a mirrored md5 mesh loads');
    Mesh := M.Meshes[0];
    CheckEquals(6, Length(Mesh.Verts), 'the two vertexes both sides use are doubled');
    CheckEquals(Length(Mesh.Verts), Length(Mesh.FirstAt), 'every vertex knows the first at its place');
    Shared := 0;
    for I := 0 to High(Mesh.FirstAt) do
      if Mesh.FirstAt[I] <> I then
        Inc(Shared);
    CheckEquals(2, Shared, 'the doubles share their normals');
    for I := 0 to 2 do
      Check((Mesh.Tris[I] <> Mesh.Tris[3]) and (Mesh.Tris[I] <> Mesh.Tris[4]) and
        (Mesh.Tris[I] <> Mesh.Tris[5]), 'the triangles have no vertex in common');
  finally FreeAndNil(M) end;
end;

{ A GUI window's material: every stage, its own blend, wrap and matrix,
  mirrored rectangles, masks (recorded for the GPU and painted) }
procedure TestGuiMaterialStages;
var
  Gui: TD3Gui;
  Quads: TGuiQuadList;
  Img: TRGBAlphaImage;
  U0: Single;
  Hole: TVector4Byte;
begin
  Gui := TD3Gui.Create;
  Quads := TGuiQuadList.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 0 ' +
      'windowDef Two { rect 100, 100, 200, 100 background "gui/test/two_stages" matcolor 1, 0, 0, 0.5 matscalex 2 } ' +
      'windowDef Mirrored { rect 400, 100, -100, 100 background "textures/test/decal_hole" } ' +
      'windowDef Hidden { rect 0, 300, 100, 100 background "gui/test/two_stages" matcolor 1, 1, 1, 0 } }'),
      'GUI with stage materials');
    Gui.Activate(0);
    Gui.Update(0);
    RecordGuiQuads(Gui, 640, 480, Quads);
    CheckEquals(3, Quads.Count, 'two stages, the mirrored one, nothing without the matcolor''s alpha');
    if Quads.Count = 3 then
    begin
      Check(Quads.Quads[0].Blend = gbAlpha, 'the first stage blends');
      Check(Quads.Quads[0].Wrap = gwRepeat, 'its image repeats');
      Check((Quads.Quads[0].Color.X = 1) and (Quads.Quads[0].Color.Y = 0), 'a "colored" stage has the matcolor');
      Check(Abs(Abs(Quads.Quads[0].UV[1].X - Quads.Quads[0].UV[0].X) - 2) < 0.001, 'matscalex repeats it twice');
      Check(Quads.Quads[1].Blend = gbAdd, 'the second stage is added');
      Check(Quads.Quads[1].Wrap = gwZero, 'zeroClamp: nothing outside its image');
      Check(Abs(Quads.Quads[1].Color.Y - 0.5) < 0.01, 'a stage with its own color ignores the matcolor');
      { Doom 3: the rectangle stays right of its corner, the image is
        mirrored }
      Check((Abs(Quads.Quads[2].P[0].X - 400) < 0.01) and (Abs(Quads.Quads[2].P[1].X - 500) < 0.01),
        Format('a negative width stays right of its corner (%.1f to %.1f)', [Quads.Quads[2].P[0].X, Quads.Quads[2].P[1].X]));
      Check(Quads.Quads[2].UV[0].X > Quads.Quads[2].UV[1].X, 'and mirrors the image');
      Check(Gui.HasAnimated, 'a scrolling stage makes the GUI animated');
      U0 := Quads.Quads[1].UV[0].X;
      Gui.Dirty := False;
      Gui.Update(500);
      Check(Gui.Dirty, 'an animated GUI is drawn again as time goes on');
      RecordGuiQuads(Gui, 640, 480, Quads);
      Check(Abs(Abs(Quads.Quads[1].UV[0].X - U0) - 0.25) < 0.001, 'half a second scrolls it a quarter');
    end;
  finally
    FreeAndNil(Quads);
    FreeAndNil(Gui);
  end;

  Gui := TD3Gui.Create;
  Quads := TGuiQuadList.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef Masked { rect 0, 0, 640, 480 background "gui/test/masked" } }'), 'GUI with a mask');
    RecordGuiQuads(Gui, 640, 480, Quads);
    CheckEquals(2, Quads.Count, 'the backcolor and the masked stage');
    if Quads.Count = 2 then
    begin
      Check(Quads.Quads[1].Blend = gbMaskedAdd, 'gl_dst_alpha, gl_one: added, weighed by the mask');
      Check((Quads.Quads[1].Mask <> nil) and (Quads.Quads[1].Mask <> Quads.Quads[1].Image), 'its mask is the maskcolor stage''s image');
    end;
    Check(not Gui.HasAnimated, 'nothing moves');
    Img := RenderGui(Gui, nil);
    try
      Hole := Img.PixelPtr(0, 0)^;
      Check((Hole.X = 0) and (Hole.Y = 0), 'painted: nothing where the mask has no alpha');
      Hole := Img.PixelPtr(Img.Width div 2, Img.Height div 2)^;
      Check(Hole.X + Hole.Y + Hole.Z > 0, 'painted: the stage where it has');
    finally FreeAndNil(Img) end;
  finally
    FreeAndNil(Quads);
    FreeAndNil(Gui);
  end;
end;

{ A renderDef's model is one quad of the GUI, its picture rendered apart
  (Doom3GuiModel) }
procedure TestGuiModelWindow;
var
  Gui: TD3Gui;
  Quads: TGuiQuadList;
  W: TD3GuiWindow;
begin
  Gui := TD3Gui.Create;
  Quads := TGuiQuadList.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 ' +
      'renderDef Planet { rect 100, 50, 200, 100 model "models/mapobjects/test/barrel.lwo" ' +
      'viewOffset -128, 0, 0, 0 lightOrigin -128, 10, 150, 0 lightColor 1, 0.5, 0.25, 1 modelRotate 0, 30, 0, 0 } ' +
      'renderDef Empty { rect 0, 0, 50, 50 } }'), 'GUI with a model');
    RecordGuiQuads(Gui, 1280, 960, Quads);
    CheckEquals(1, Gui.ModelWindows.Count, 'the window with a model');
    if Gui.ModelWindows.Count = 1 then
    begin
      W := Gui.ModelWindows[0];
      CheckEquals(400, W.ModelWidth, 'its picture''s width in pixels');
      CheckEquals(200, W.ModelHeight, 'its picture''s height');
      Check((Quads.Count > 0) and (Quads.Quads[Quads.Count - 1].Image = W.ModelImage), 'its quad');
      Check(Gui.PropVec4(W, 'lightcolor').Y = 0.5, 'the light''s color');
      Check(Gui.PropVec4(W, 'viewoffset').X = -128, 'the eye');
      Check(Gui.PropVec4(W, 'modelrotate').Y = 30, 'the turn');
    end;
    RecordGuiQuads(Gui, 640, 480, Quads);
    CheckEquals(1, Gui.ModelWindows.Count, 'listed once a record');
  finally
    FreeAndNil(Quads);
    FreeAndNil(Gui);
  end;
end;

{ "noSelfShadow" materials: their appearances say so to the shadow volumes,
  the interaction sets of one material alike }
procedure TestNoSelfShadow;
var
  M: TD3Material;
  App: TAppearanceNode;
  Renderer: TBaseShadowVolumeRenderer;
begin
  M := Decls.Material('models/test/blob');
  Check(M.NoSelfShadow, 'noSelfShadow is read');
  Check(M.CastsShadows, 'it still casts');
  Check(not Decls.Material('textures/test/metal').NoSelfShadow, 'others have self-shadows');
  {$if declared(ShadowVolumesNoSelfShadow)}
  App := MaterialAppearance('models/test/blob');
  Check(App.InternalNoSelfShadow, 'its appearance says so');
  FreeAndNil(App);
  App := MaterialAppearance('textures/test/metal');
  Check(not App.InternalNoSelfShadow, 'the other one doesn''t');
  FreeAndNil(App);
  Renderer := TBaseShadowVolumeRenderer.Create;
  try
    Check(Renderer.CasterWanted(True) and Renderer.CasterWanted(False), 'every caster by default');
    Renderer.FilterNoSelfShadow := [False];
    Check(Renderer.CasterWanted(False) and not Renderer.CastersSkipped, 'the first pass: the casters with self-shadows');
    Check((not Renderer.CasterWanted(True)) and Renderer.CastersSkipped, 'the others ask for a second pass');
  finally FreeAndNil(Renderer) end;
  {$endif}
end;
