{
  Debug views of lights and physics, like Doom 3's r_showLights,
  g_showTriggers, g_showCollisionWorld and g_showCollisionModels (Unreal's
  "Show > Collision" and light volume views): colored lines over the view,
  rebuilt every frame while one is on.

  - r_showLights 1: the volumes of the lights that are on (in visible
    areas), in the light's color; the shadow lights thick and white with
    a line to their origin. 2: also the lights that are off (gray).
  - g_showTriggers 1: trigger volumes (their brushes): green when the
    player can fire it, blue waiting for an activation or noTouch, red
    off, orange trigger_hurt.
  - g_showCollisionWorld 1: the .cm world polygons near the eye (Range):
    by the material's contents: gray solid, cyan player clip only,
    orange monster clip only, yellow clip for both (textures/common/clip),
    dark gray blocking neither.
  - g_showCollisionModels 1: what moves and collides: the player's box
    (white), monsters' boxes (red awake, gray dormant, dark red dead),
    their ragdolls' links, moveables (yellow moving, olive at rest),
    the boxes of colliding brush entities near the eye (blue: doors,
    movers).
  - r_debugLinesFront 1: drawn over everything (through walls).

  The builders (DebugLightVolumes...) only fill a TD3DebugLines, so tests
  can count what they draw without a GL context.
}
unit Doom3DebugDraw;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes,
  CastleVectors, CastleBoxes, CastleTransform, CastleScene, X3DNodes,
  Doom3Level, Doom3World;

type
  { Line segments with a color each, thin or thick. }
  TD3DebugLines = class
  public
    Points: array [Boolean] of TVector3List;
    Colors: array [Boolean] of TVector3List;
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure Line(const A, B, Color: TVector3; const Thick: Boolean = False);
    { the 12 edges of an axis aligned box }
    procedure Box(const B: TBox3D; const Color: TVector3; const Thick: Boolean = False);
    { the 12 edges of a hexahedron: C[i], i's bits x (1), y (2), z (4) }
    procedure Hexahedron(const C: array of TVector3; const Color: TVector3; const Thick: Boolean = False);
    function SegmentCount: Integer;
  end;

{ The volumes of the lights (All: also those that are off). Returns how
  many lights were drawn. }
function DebugLightVolumes(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const All: Boolean): Integer;
{ The light volume's 8 corners (CGE), from its texture matrix: s, t
  (divided by q for a projected light) and the falloff 0..1. False when
  the matrix is degenerate. }
function LightVolumeCorners(const Light: TD3LightInfo; out C: array of TVector3): Boolean;
function DebugTriggers(const Lines: TD3DebugLines; const Game: TD3Game): Integer;
{ .cm world polygons with a vertex within Range of Eye (CGE). }
function DebugCollisionWorld(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const Eye: TVector3; const Range: Single): Integer;
{ The player (feet in CGE, height), monsters, ragdolls, moveables, and
  brush entities within Range of Eye. }
function DebugBodies(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const Game: TD3Game; const Eye, PlayerFeet: TVector3; const PlayerHeight, Range: Single): Integer;

type
  TD3DebugDraw = class(TComponent)
  strict private
    FScene: TCastleScene;
    FLines: TD3DebugLines;
    FCoords: array [Boolean] of TCoordinateNode;
    FColors: array [Boolean] of TColorNode;
    FSets: array [Boolean] of TLineSetNode;
    FFront: Boolean;
    FSummary: String;
    { the collision world is rebuilt when the eye moved this far }
    FWorldEye: TVector3;
    FWorldLines: TD3DebugLines;
    FWorldCount: Integer;
    FWorldValid: Boolean;
    procedure SetFront(const Value: Boolean);
  public
    ShowLights: Integer;
    ShowTriggers, ShowCollisionWorld, ShowBodies: Boolean;
    Range: Single;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { the scene to add to the viewport's items }
    property Scene: TCastleScene read FScene;
    function Active: Boolean;
    procedure Update(const Map: TDoom3Map; const Game: TD3Game;
      const Eye, PlayerFeet: TVector3; const PlayerHeight: Single);
    { forget the cached collision world (a new map) }
    procedure MapChanged;
    { what the last Update drew ("lights 12, triggers 3, ...") }
    property Summary: String read FSummary;
    property Front: Boolean read FFront write SetFront;
  end;

implementation

uses
  Math, CastleRenderOptions,
  Doom3Collision, Doom3MapFile, Doom3Ragdoll, Doom3Decls;

{ TD3DebugLines -------------------------------------------------------------- }

constructor TD3DebugLines.Create;
var
  T: Boolean;
begin
  inherited Create;
  for T := False to True do
  begin
    Points[T] := TVector3List.Create;
    Colors[T] := TVector3List.Create;
  end;
end;

destructor TD3DebugLines.Destroy;
var
  T: Boolean;
begin
  for T := False to True do
  begin
    FreeAndNil(Points[T]);
    FreeAndNil(Colors[T]);
  end;
  inherited;
end;

procedure TD3DebugLines.Clear;
var
  T: Boolean;
begin
  for T := False to True do
  begin
    Points[T].Count := 0;
    Colors[T].Count := 0;
  end;
end;

procedure TD3DebugLines.Line(const A, B, Color: TVector3; const Thick: Boolean);
begin
  Points[Thick].Add(A);
  Points[Thick].Add(B);
  Colors[Thick].Add(Color);
  Colors[Thick].Add(Color);
end;

procedure TD3DebugLines.Hexahedron(const C: array of TVector3; const Color: TVector3; const Thick: Boolean);
const
  Edges: array [0..11, 0..1] of Integer = (
    (0, 1), (2, 3), (4, 5), (6, 7),
    (0, 2), (1, 3), (4, 6), (5, 7),
    (0, 4), (1, 5), (2, 6), (3, 7));
var
  I: Integer;
begin
  if Length(C) < 8 then
    Exit;
  for I := 0 to 11 do
    Line(C[Edges[I, 0]], C[Edges[I, 1]], Color, Thick);
end;

procedure TD3DebugLines.Box(const B: TBox3D; const Color: TVector3; const Thick: Boolean);
var
  C: array [0..7] of TVector3;
  I: Integer;
begin
  if B.IsEmpty then
    Exit;
  for I := 0 to 7 do
    C[I] := Vector3(
      B.Data[I and 1].X,
      B.Data[(I shr 1) and 1].Y,
      B.Data[(I shr 2) and 1].Z);
  Hexahedron(C, Color, Thick);
end;

function TD3DebugLines.SegmentCount: Integer;
begin
  Result := (Points[False].Count + Points[True].Count) div 2;
end;

{ builders ------------------------------------------------------------------- }

{ The point P with Row0 . P = 0, Row1 . P = 0, Row2 . P = 0 (rows with the
  translation in W, P = (x, y, z, 1)). }
function SolvePlanes(const R0, R1, R2: TVector4; out P: TVector3): Boolean;
var
  M, Inv: TMatrix3;
  B: TVector3;
  R: array [0..2] of TVector4;
  I: Integer;
  Len: Single;
begin
  { each plane scaled to a unit normal: a light's rows are 0.5 / radius
    long, and their determinant would be under TryInverse's epsilon }
  R[0] := R0;
  R[1] := R1;
  R[2] := R2;
  for I := 0 to 2 do
  begin
    Len := R[I].XYZ.Length;
    if Len < 1e-12 then
      Exit(False);
    R[I] := R[I] / Len;
  end;
  M.Rows[0] := R[0].XYZ;
  M.Rows[1] := R[1].XYZ;
  M.Rows[2] := R[2].XYZ;
  Result := M.TryInverse(Inv);
  if not Result then
    Exit;
  B := Vector3(-R[0].W, -R[1].W, -R[2].W);
  P := Inv * B;
end;

function LightVolumeCorners(const Light: TD3LightInfo; out C: array of TVector3): Boolean;
var
  I: Integer;
  S, T, F: Single;
  Row: array [0..3] of TVector4;
  FRow: TVector4;
begin
  Result := Length(C) >= 8;
  if not Result then
    Exit;
  for I := 0 to 3 do
    Row[I] := Light.Matrix.Rows[I];
  for I := 0 to 7 do
  begin
    S := I and 1;
    T := (I shr 1) and 1;
    F := (I shr 2) and 1;
    { s = row0 . p / row3 . p: (row0 - s row3) . p = 0; likewise t; the
      falloff (not divided): row2 . p - f = 0. A point light's row3 is
      (0, 0, 0, 1), the same equations. }
    FRow := Row[2];
    FRow.W := FRow.W - F;
    if not SolvePlanes(Row[0] - Row[3] * S, Row[1] - Row[3] * T, FRow, C[I]) then
      Exit(False);
  end;
end;

function DebugLightVolumes(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const All: Boolean): Integer;
const
  Gray: TVector3 = (X: 0.35; Y: 0.35; Z: 0.35);
  White: TVector3 = (X: 1; Y: 1; Z: 1);
var
  I, J: Integer;
  L: TD3LightInfo;
  C: array [0..7] of TVector3;
  Color: TVector3;
  Shadow, IsOn: Boolean;
  M: Single;
begin
  Result := 0;
  for I := 0 to Map.LightCount - 1 do
  begin
    L := Map.Light(I);
    IsOn := (L.Node <> nil) and L.Node.IsOn;
    if not (IsOn or All) then
      Continue;
    if not LightVolumeCorners(L, C) then
      Continue;
    Shadow := False;
    for J in Map.ShadowLights do
      if J = I then
        Shadow := True;
    if Shadow then
      Color := White
    else
    if not IsOn then
      Color := Gray
    else
    begin
      { the light's color, brightened so dim lights show }
      Color := L.Color;
      M := Max(Color.X, Max(Color.Y, Color.Z));
      if M > 1e-4 then
        Color := Color / M
      else
        Color := Gray;
    end;
    Lines.Hexahedron(C, Color, Shadow);
    if Shadow then
      Lines.Line(L.Location, (C[0] + C[7]) * 0.5, White, True);
    Inc(Result);
  end;
end;

function DebugTriggers(const Lines: TD3DebugLines; const Game: TD3Game): Integer;
const
  Green: TVector3 = (X: 0.2; Y: 1; Z: 0.2);
  Blue: TVector3 = (X: 0.3; Y: 0.5; Z: 1);
  Red: TVector3 = (X: 1; Y: 0.2; Z: 0.2);
  Orange: TVector3 = (X: 1; Y: 0.55; Z: 0.1);
var
  T: TD3Trigger;
  Color: TVector3;
  I, K: Integer;
  B: TBox3D;
  C: array [0..7] of TVector3;
  Parts: array of TBox3D;
begin
  Result := 0;
  for T in Game.Triggers do
  begin
    if T.Disabled then
      Color := Red
    else
    if T.WaitingForActivation or T.NoTouch then
      Color := Blue
    else
    if T.Damage > 0 then
      Color := Orange
    else
      Color := Green;
    { a placed volume: its boxes at bind time, in the master's frame }
    if T.Placed then
      Parts := T.PartsBase
    else
      Parts := T.Parts;
    if Length(Parts) > 0 then
      B := TBox3D.Empty
    else
    if T.Placed then
      B := T.BoxBase
    else
      B := T.Box;
    for I := -1 to High(Parts) do
    begin
      if I >= 0 then
        B := Parts[I];
      if B.IsEmpty then
        Continue;
      if T.Placed then
      begin
        { tested in the master's frame: the box turns with it }
        for K := 0 to 7 do
          C[K] := T.Placement.MultPoint(Vector3(
            B.Data[K and 1].X, B.Data[(K shr 1) and 1].Y, B.Data[(K shr 2) and 1].Z));
        Lines.Hexahedron(C, Color);
      end else
        Lines.Box(B, Color);
    end;
    Inc(Result);
  end;
end;

function DebugCollisionWorld(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const Eye: TVector3; const Range: Single): Integer;
const
  Solid: TVector3 = (X: 0.75; Y: 0.75; Z: 0.75);
  PlayerClip: TVector3 = (X: 0.2; Y: 1; Z: 1);
  MonsterClip: TVector3 = (X: 1; Y: 0.55; Z: 0.1);
  OtherClip: TVector3 = (X: 1; Y: 1; Z: 0.2);
  Passable: TVector3 = (X: 0.3; Y: 0.3; Z: 0.3);
var
  W: TD3CollisionModel;
  I, J, N: Integer;
  Near: Boolean;
  R2: Single;
  P: array of TVector3;
  Mat: TD3Material;
  BlocksPlayer, BlocksMonsters: Boolean;
  Color, Offset: TVector3;
begin
  Result := 0;
  if (Map.Collision = nil) or (Map.Collision.World = nil) then
    Exit;
  W := Map.Collision.World;
  R2 := Sqr(Range);
  P := nil;
  for I := 0 to High(W.Polygons) do
  begin
    N := Length(W.Polygons[I].Verts);
    if N < 2 then
      Continue;
    if Length(P) < N then
      SetLength(P, N);
    Near := False;
    { half a unit out of the surface, or the lines z-fight with it }
    Offset := D3ToCge(W.Polygons[I].Normal) * 0.5;
    for J := 0 to N - 1 do
    begin
      P[J] := D3ToCge(W.Vertices[W.Polygons[I].Verts[J]]) + Offset;
      if PointsDistanceSqr(P[J], Eye) < R2 then
        Near := True;
    end;
    if not Near then
      Continue;
    { by the material's contents, like the .cm's collisions }
    Mat := Decls.Material(W.Polygons[I].Material);
    BlocksPlayer := Mat.BlocksPlayer;
    BlocksMonsters := Mat.BlocksMonsters;
    if BlocksPlayer and not BlocksMonsters then
      Color := PlayerClip
    else
    if BlocksMonsters and not BlocksPlayer then
      Color := MonsterClip
    else
    if not (BlocksPlayer or BlocksMonsters) then
      Color := Passable
    else
    if Mat.PlayerClip or Mat.MonsterClip then
      Color := OtherClip
    else
      Color := Solid;
    for J := 0 to N - 1 do
      Lines.Line(P[J], P[(J + 1) mod N], Color);
    Inc(Result);
  end;
end;

function DebugBodies(const Lines: TD3DebugLines; const Map: TDoom3Map;
  const Game: TD3Game; const Eye, PlayerFeet: TVector3; const PlayerHeight, Range: Single): Integer;
const
  White: TVector3 = (X: 1; Y: 1; Z: 1);
  Awake: TVector3 = (X: 1; Y: 0.2; Z: 0.2);
  Asleep: TVector3 = (X: 0.5; Y: 0.5; Z: 0.5);
  DeadColor: TVector3 = (X: 0.5; Y: 0.1; Z: 0.1);
  RagdollColor: TVector3 = (X: 1; Y: 0.5; Z: 0.8);
  Moving: TVector3 = (X: 1; Y: 1; Z: 0.2);
  Resting: TVector3 = (X: 0.55; Y: 0.55; Z: 0.15);
  BrushColor: TVector3 = (X: 0.3; Y: 0.5; Z: 1);
  PlayerRadius = 16;
var
  Mon: TD3Monster;
  Mv: TD3Moveable;
  Br: TD3BrushEntity;
  P: TVector3;
  B: TBox3D;
  Color: TVector3;
  I, A, C: Integer;
  R2: Single;
begin
  Result := 0;
  R2 := Sqr(Range);
  Lines.Box(Box3D(
    PlayerFeet - Vector3(PlayerRadius, 0, PlayerRadius),
    PlayerFeet + Vector3(PlayerRadius, PlayerHeight, PlayerRadius)), White);
  Inc(Result);
  for Mon in Game.Monsters do
  begin
    if Mon.Removed or (Mon.Model = nil) or (Mon.Model.Holder = nil) or
       not Mon.Model.Holder.Exists then
      Continue;
    if (Mon.Ragdoll <> nil) and (Mon.State = msDead) then
    begin
      for I := 0 to Mon.Ragdoll.LinkCount - 1 do
      begin
        Mon.Ragdoll.LinkEnds(I, A, C);
        Lines.Line(Mon.Ragdoll.Particle(A), Mon.Ragdoll.Particle(C), RagdollColor);
      end;
      Inc(Result);
      Continue;
    end;
    P := Mon.Position;
    if Mon.State = msDead then
      Color := DeadColor
    else
    if Mon.Model.Dormant then
      Color := Asleep
    else
      Color := Awake;
    Lines.Box(Box3D(
      P - Vector3(Mon.Radius, 0, Mon.Radius),
      P + Vector3(Mon.Radius, Mon.Height, Mon.Radius)), Color, (Mon.State <> msDead) and not Mon.Model.Dormant);
    Inc(Result);
  end;
  for Mv in Game.Moveables do
  begin
    if (Mv.Brush = nil) or (Mv.Brush.Scene = nil) or not Mv.Brush.Scene.Exists then
      Continue;
    B := Mv.Brush.Scene.WorldBoundingBox;
    if B.IsEmpty or (PointsDistanceSqr(B.Center, Eye) > R2) then
      Continue;
    if Mv.AtRest then
      Color := Resting
    else
      Color := Moving;
    Lines.Box(B, Color, not Mv.AtRest);
    Inc(Result);
  end;
  for Br in Map.Brushes do
  begin
    if (Br.Scene = nil) or not Br.Scene.Exists or not Br.Scene.Collides then
      Continue;
    if (Br.Entity <> nil) and (Game.MoveableOf(Br.Entity) <> nil) then
      Continue;
    B := Br.Scene.WorldBoundingBox;
    if B.IsEmpty or (B.PointDistanceSqr(Eye) > R2) then
      Continue;
    Lines.Box(B, BrushColor);
    Inc(Result);
  end;
end;

{ TD3DebugDraw --------------------------------------------------------------- }

constructor TD3DebugDraw.Create(AOwner: TComponent);
var
  Root: TX3DRootNode;
  Shape: TShapeNode;
  App: TAppearanceNode;
  LineProps: TLinePropertiesNode;
  T: Boolean;
begin
  inherited;
  Range := 768;
  FLines := TD3DebugLines.Create;
  FWorldLines := TD3DebugLines.Create;
  Root := TX3DRootNode.Create;
  for T := False to True do
  begin
    FCoords[T] := TCoordinateNode.Create;
    FColors[T] := TColorNode.Create;
    FSets[T] := TLineSetNode.Create;
    FSets[T].Coord := FCoords[T];
    FSets[T].Color := FColors[T];
    App := TAppearanceNode.Create;
    App.Material := TUnlitMaterialNode.Create;
    LineProps := TLinePropertiesNode.Create;
    if T then
      LineProps.LinewidthScaleFactor := 3
    else
      LineProps.LinewidthScaleFactor := 1;
    App.LineProperties := LineProps;
    Shape := TShapeNode.Create;
    Shape.Geometry := FSets[T];
    Shape.Appearance := App;
    Root.AddChildren(Shape);
  end;
  FScene := TCastleScene.Create(Self);
  FScene.SetTransient;
  FScene.Load(Root, True);
  FScene.Collides := False;
  FScene.Pickable := False;
  FScene.CastShadows := False;
  FScene.Exists := False;
end;

destructor TD3DebugDraw.Destroy;
begin
  FreeAndNil(FLines);
  FreeAndNil(FWorldLines);
  inherited;
end;

procedure TD3DebugDraw.SetFront(const Value: Boolean);
begin
  FFront := Value;
  if Value then
    FScene.RenderLayer := rlFront
  else
    FScene.RenderLayer := rlParent;
end;

function TD3DebugDraw.Active: Boolean;
begin
  Result := (ShowLights > 0) or ShowTriggers or ShowCollisionWorld or ShowBodies;
end;

procedure TD3DebugDraw.MapChanged;
begin
  FWorldValid := False;
end;

procedure TD3DebugDraw.Update(const Map: TDoom3Map; const Game: TD3Game;
  const Eye, PlayerFeet: TVector3; const PlayerHeight: Single);

  procedure AddList(const Parts: TStrings; const Name: String; const N: Integer);
  begin
    Parts.Add(Name + ' ' + IntToStr(N));
  end;

var
  Parts: TStringList;
  T: Boolean;
  Counts: array of Int32;
  I: Integer;
begin
  if not Active then
  begin
    FScene.Exists := False;
    FSummary := '';
    Exit;
  end;
  FLines.Clear;
  Parts := TStringList.Create;
  try
    if (ShowLights > 0) and (Map <> nil) then
      AddList(Parts, 'lights', DebugLightVolumes(FLines, Map, ShowLights >= 2));
    if ShowTriggers and (Game <> nil) then
      AddList(Parts, 'triggers', DebugTriggers(FLines, Game));
    if ShowCollisionWorld and (Map <> nil) then
    begin
      { the world doesn't move: built again only after 64 units }
      if (not FWorldValid) or (PointsDistanceSqr(FWorldEye, Eye) > Sqr(64)) then
      begin
        FWorldLines.Clear;
        FWorldCount := DebugCollisionWorld(FWorldLines, Map, Eye, Range);
        FWorldEye := Eye;
        FWorldValid := True;
      end;
      for T := False to True do
      begin
        FLines.Points[T].AddRange(FWorldLines.Points[T]);
        FLines.Colors[T].AddRange(FWorldLines.Colors[T]);
      end;
      AddList(Parts, 'collision polygons', FWorldCount);
    end else
      FWorldValid := False;
    if ShowBodies and (Map <> nil) and (Game <> nil) then
      AddList(Parts, 'bodies', DebugBodies(FLines, Map, Game, Eye, PlayerFeet, PlayerHeight, Range));
    Parts.Add('segments ' + IntToStr(FLines.SegmentCount));
    Parts.Delimiter := ',';
    Parts.StrictDelimiter := True;
    FSummary := StringReplace(Parts.DelimitedText, ',', ', ', [rfReplaceAll]);
  finally
    FreeAndNil(Parts);
  end;
  for T := False to True do
  begin
    FCoords[T].SetPoint(FLines.Points[T]);
    FColors[T].SetColor(FLines.Colors[T]);
    SetLength(Counts, FLines.Points[T].Count div 2);
    for I := 0 to High(Counts) do
      Counts[I] := 2;
    FSets[T].SetVertexCount(Counts);
  end;
  FScene.Exists := FLines.SegmentCount > 0;
end;

end.
