// The scene class of the map's geometry and models.
unit Doom3Scene;

{$mode objfpc}{$H+}

interface

uses
  { Generics.Collections after CastleUtils: on macOS x86_64 CastleUtils has
    a naive TDictionary (CASTLE_WORKAROUND_DICTIONARY_FIND) that can't take
    the TVector3 key of D3ShadowEdges }
  Classes,
  CastleUtils, Generics.Collections, CastleVectors, CastleBoxes, CastleScene, CastleTransform,
  CastleShapes, CastleTriangles, CastleRenderPrimitives, X3DNodes;

var
  { The most lights a shape of the map's scenes is drawn with (env
    CD3_MAX_LIGHTS). Each light adds about 30 uniform registers to the
    shared light effect's program (its images' tiles and texture matrices):
    with 28 or more, the GTX 950's 1024 constant registers ran out, the
    program didn't link and the shape was drawn magenta (phobos1's terrain,
    reached by 30 lights; 15 of the 47 Doom 3 BFG maps had such shapes).
    CGE takes a shape's lights in the order of the scene's lights, not
    the strongest, when there are more. }
  D3MaxLightsPerShape: Cardinal = 24;

  { Open meshes cast shadows like in Doom 3 (console r_openShadows, env
    CD3_OPEN_SHADOWS=0: only closed ones, all CGE does). }
  D3OpenShadows: Boolean = True;
  { Precomputed shadow volumes are drawn as they are (env
    CD3_PRELIGHT_AS_IS=0: extruded again from their light). }
  D3PrelightAsIs: Boolean = True;
  { Volumes built and drawn since the start (the "perf" line and tests). }
  D3OpenVolumesBuilt: Int64 = 0;
  D3OpenVolumeTriangles: Int64 = 0;

type
  { The box of a light's volume (world) for a light node; False when not
    known. }
  TD3LightBoxEvent = function (const LightNode: TObject; out Box: TBox3D): Boolean of object;

var
  { Set by the map: a caster (and each of its triangles) outside the light's
    box casts nothing, like Doom 3's light culling. }
  D3ShadowLightBox: TD3LightBoxEvent;
  { Set by the map: True when a caster's box (world) is wholly outside the
    light's volume (a projected light's frustum: behind its apex too), so
    it casts nothing for it. Doom 3 BFG makes a light's triangles outside
    its frustum facing, out of the shadow volume (r_cullDynamicShadowTriangles):
    erebus4's klaxon spot sits on its bulb's face and the bulb shadowed the
    whole beam. Env CD3_CULL_OUTSIDE_CASTERS=0 off. }
  D3ShadowCasterOutside: function (const LightNode: TObject; const LocalBox: TBox3D;
    const Transform: TMatrix4): Boolean of object;

type
  TD3ShadowEdge = record
    { the edge's vertexes in the order of triangle T1; T2 is the triangle on
      the other side, -1 for an open edge }
    V1, V2, T1, T2: Integer;
  end;
  TD3ShadowEdges = array of TD3ShadowEdge;

  { A light's shadow volume of a mesh, a mesh on the GPU }
  TD3ShadowVolume = class
    Light: TObject;
    LightPosition: TVector4;
    Transform: TMatrix4;
    LightBox: TBox3D;
    Mesh: TCastleRenderUnlitMesh;
    Triangles: Integer;
    LastUse: Int64;
    destructor Destroy; override;
  end;

  { A mesh that casts like Doom 3's surfaces do, closed or not
    (R_CreateInteractionShadowVolume): the triangles that face away from
    the light cast, an open edge is an edge of the silhouette. The volume is
    kept for each light and made again when the light or the mesh moves. }
  TD3OpenCaster = class
  strict private
    FVolumes: specialize TObjectList<TD3ShadowVolume>;
  public
    Geometry: TIndexedTriangleSetNode;
    { the mesh has an open edge: CGE doesn't draw its volume }
    Open: Boolean;
    { the mesh is a shadow volume already: drawn as it is }
    IsVolume: Boolean;
    Positions: array of TVector3;
    { counter-clockwise triangles }
    Indexes: array of Int32;
    Edges: TD3ShadowEdges;
    { the scene's PoseStamp the positions are from }
    Stamp: Cardinal;
    constructor Create(const AGeometry: TIndexedTriangleSetNode; const AIsVolume: Boolean;
      const KeepClosed: Boolean = False);
    destructor Destroy; override;
    { the geometry's points again (an animated mesh: the triangles and
      edges stay), the volumes made again }
    procedure Refresh(const AStamp: Cardinal);
    function Volume(const Light: TObject; const LightPosition: TVector4;
      const Transform: TMatrix4; const LightBox: TBox3D): TD3ShadowVolume;
  end;

  { A scene that prepares shadow volume data (the manifold and border edges
    of every shape) only when it casts shadows. CGE's TCastleSceneCore
    prepares it for every scene when the viewport uses shadow volumes,
    which takes long (quadratic in a shape's open edges) for the map's big
    open area geometry, which never casts. }
  TD3Scene = class(TCastleScene)
  strict private
    FOpenCasters, FInsideCasters: specialize TObjectDictionary<TX3DNode, TD3OpenCaster>;
    procedure GeometryDestroyed(const ANode: TX3DNode);
    function OpenCaster(const Geometry: TIndexedTriangleSetNode): TD3OpenCaster;
    function InsideCaster(const Geometry: TIndexedTriangleSetNode): TD3OpenCaster;
    procedure ClearOpenCasters;
  protected
    procedure LocalRenderShadowVolume(const Params: TRenderParams;
      const ShadowVolumeRenderer: TBaseShadowVolumeRenderer); override;
  public
    { Shapes with open edges cast too (TD3OpenCaster), not only the closed
      ones CGE draws. For models that don't change their shape. }
    OpenMeshesCast: Boolean;
    { Bumped by the owner whenever the geometry's points move (md5 poses):
      the open casters copy them again }
    PoseStamp: Cardinal;
    { The shapes are a light's precomputed shadow volume ("_prelight_..."):
      their triangles are drawn into the stencil buffer as they are, like
      Doom 3 does. Extruded again from the light (as a caster) most of a
      volume could be lost: its sides lie in planes through the light, so
      which of them face it is a matter of rounding. }
    IsShadowVolume: Boolean;
    { The player physics' copy of the collidable triangles (Doom3World);
      freed with the scene. }
    ClipData: TObject;
    { A brush entity whose clip model blocks monsters otherwise than the
      player (player_clip, monster_clip): the triangles monsters collide
      with (none: they walk through it), in the scene's coordinates }
    OwnMonsterClip: Boolean;
    MonsterClip: array of TTriangle3;
    procedure SetMonsterClip(const Coords: TVector3List; const Indexes: TInt32List);
    destructor Destroy; override;
    constructor Create(AOwner: TComponent); override;
    procedure PrepareResources(const Options: TPrepareResourcesOptions;
      const Params: TPrepareParams); override;
  end;

  { The .cm's brushes as shadow casters. A light with a precomputed shadow
    volume gets the world's shadow from that volume only, in Doom 3: these
    don't cast for the lights in PrelitLights (the light nodes; owned by the
    map). They would add shadows it doesn't have: the solid hull outside the
    sky hid the sun of monorail's yards. }
  TD3WorldCasterScene = class(TD3Scene)
  protected
    procedure LocalRenderShadowVolume(const Params: TRenderParams;
      const ShadowVolumeRenderer: TBaseShadowVolumeRenderer); override;
  public
    PrelitLights: TList;
  end;

{ The edges of a mesh's triangles, vertexes at the same place being one
  (R_IdentifySilEdges). Open is set when one has no triangle on its other
  side. }
function D3ShadowEdges(const Positions: array of TVector3; const Indexes: array of Int32;
  out Open: Boolean): TD3ShadowEdges;

{ The shadow volume of a mesh from a light, triangles counter-clockwise seen
  from outside: the triangles facing away from the light that touch
  LightBox (an empty box: all), the same at infinity (w = 0) and the
  silhouette's quads. }
procedure D3ShadowVolume(const Positions: array of TVector3; const Indexes: array of Int32;
  const Edges: TD3ShadowEdges; const Transform: TMatrix4; const LightPosition: TVector3;
  const LightBox: TBox3D; const Vertexes: TVector4List);

implementation

uses
  SysUtils, Math,
  CastleInternalGLShadowVolumes, CastleRenderContext, CastleRenderOptions, CastleGLUtils,
  Doom3MapFile;

const
  { lights a mesh keeps its volumes for }
  MaxVolumes = 12;

{ TD3ShadowVolume ------------------------------------------------------------ }

destructor TD3ShadowVolume.Destroy;
begin
  FreeAndNil(Mesh);
  inherited;
end;

{ shadow volumes ------------------------------------------------------------- }

function D3ShadowEdges(const Positions: array of TVector3; const Indexes: array of Int32;
  out Open: Boolean): TD3ShadowEdges;
var
  Places: specialize TDictionary<TVector3, Integer>;
  OpenEdges: specialize TDictionary<Int64, Integer>;
  Weld: array of Integer;
  I, T, K, A, B, E, Count: Integer;
begin
  Result := nil;
  Open := False;
  Places := specialize TDictionary<TVector3, Integer>.Create;
  OpenEdges := specialize TDictionary<Int64, Integer>.Create;
  try
    SetLength(Weld, Length(Positions));
    for I := 0 to High(Positions) do
      if not Places.TryGetValue(Positions[I], Weld[I]) then
      begin
        Weld[I] := I;
        Places.Add(Positions[I], I);
      end;
    SetLength(Result, Length(Indexes));
    Count := 0;
    for T := 0 to Length(Indexes) div 3 - 1 do
      for K := 0 to 2 do
      begin
        A := Weld[Indexes[T * 3 + K]];
        B := Weld[Indexes[T * 3 + (K + 1) mod 3]];
        if A = B then
          Continue;
        if OpenEdges.TryGetValue((Int64(B) shl 32) or A, E) then
        begin
          Result[E].T2 := T;
          OpenEdges.Remove((Int64(B) shl 32) or A);
        end else
        begin
          Result[Count].V1 := A;
          Result[Count].V2 := B;
          Result[Count].T1 := T;
          Result[Count].T2 := -1;
          OpenEdges.AddOrSetValue((Int64(A) shl 32) or B, Count);
          Inc(Count);
        end;
      end;
    SetLength(Result, Count);
    for I := 0 to Count - 1 do
      if Result[I].T2 < 0 then
      begin
        Open := True;
        Break;
      end;
  finally
    Places.Free;
    OpenEdges.Free;
  end;
end;

procedure D3ShadowVolume(const Positions: array of TVector3; const Indexes: array of Int32;
  const Edges: TD3ShadowEdges; const Transform: TMatrix4; const LightPosition: TVector3;
  const LightBox: TBox3D; const Vertexes: TVector4List);

var
  World: array of TVector3;

  function Far(const P: TVector3): TVector4;
  begin
    Result := Vector4(P - LightPosition, 0);
  end;

  { the silhouette's edge of a casting triangle, in that triangle's order }
  procedure Quad(const A, B: TVector3);
  begin
    Vertexes.Add(Vector4(A, 1));
    Vertexes.Add(Vector4(B, 1));
    Vertexes.Add(Far(B));
    Vertexes.Add(Vector4(A, 1));
    Vertexes.Add(Far(B));
    Vertexes.Add(Far(A));
  end;

var
  Casts: array of Boolean;
  I, T: Integer;
  A, B, C, N: TVector3;
  C1, C2: Boolean;
begin
  SetLength(World, Length(Positions));
  for I := 0 to High(Positions) do
    World[I] := Transform.MultPoint(Positions[I]);
  SetLength(Casts, Length(Indexes) div 3);
  for T := 0 to High(Casts) do
  begin
    A := World[Indexes[T * 3]];
    B := World[Indexes[T * 3 + 1]];
    C := World[Indexes[T * 3 + 2]];
    N := TVector3.CrossProduct(B - A, C - A);
    Casts[T] := TVector3.DotProduct(N, LightPosition - A) < 0;
    { wholly outside the light's box }
    if Casts[T] and not LightBox.IsEmpty then
      for I := 0 to 2 do
        if ((A[I] < LightBox.Data[0][I]) and (B[I] < LightBox.Data[0][I]) and (C[I] < LightBox.Data[0][I])) or
           ((A[I] > LightBox.Data[1][I]) and (B[I] > LightBox.Data[1][I]) and (C[I] > LightBox.Data[1][I])) then
        begin
          Casts[T] := False;
          Break;
        end;
    if not Casts[T] then
      Continue;
    { the cap facing the light is the triangle's back }
    Vertexes.Add(Vector4(C, 1));
    Vertexes.Add(Vector4(B, 1));
    Vertexes.Add(Vector4(A, 1));
    Vertexes.Add(Far(A));
    Vertexes.Add(Far(B));
    Vertexes.Add(Far(C));
  end;
  for I := 0 to High(Edges) do
  begin
    C1 := Casts[Edges[I].T1];
    C2 := (Edges[I].T2 >= 0) and Casts[Edges[I].T2];
    if C1 = C2 then
      Continue;
    if C1 then
      Quad(World[Edges[I].V1], World[Edges[I].V2])
    else
      Quad(World[Edges[I].V2], World[Edges[I].V1]);
  end;
end;

{ TD3OpenCaster -------------------------------------------------------------- }

constructor TD3OpenCaster.Create(const AGeometry: TIndexedTriangleSetNode; const AIsVolume: Boolean;
  const KeepClosed: Boolean);
var
  Coord: TCoordinateNode;
  I, Swap: Integer;
begin
  inherited Create;
  FVolumes := specialize TObjectList<TD3ShadowVolume>.Create(True);
  Geometry := AGeometry;
  IsVolume := AIsVolume;
  if not (Geometry.Coord is TCoordinateNode) then
    Exit;
  Coord := TCoordinateNode(Geometry.Coord);
  SetLength(Positions, Coord.FdPoint.Count);
  for I := 0 to High(Positions) do
    Positions[I] := Coord.FdPoint.Items.L[I];
  SetLength(Indexes, Geometry.FdIndex.Count div 3 * 3);
  for I := 0 to High(Indexes) do
  begin
    Indexes[I] := Geometry.FdIndex.Items.L[I];
    if not Between(Indexes[I], 0, High(Positions)) then
    begin
      Indexes := nil;
      Exit;
    end;
  end;
  if not Geometry.Ccw then
    for I := 0 to Length(Indexes) div 3 - 1 do
    begin
      Swap := Indexes[I * 3 + 1];
      Indexes[I * 3 + 1] := Indexes[I * 3 + 2];
      Indexes[I * 3 + 2] := Swap;
    end;
  if IsVolume then
    Exit;
  Edges := D3ShadowEdges(Positions, Indexes, Open);
  if not Open and not KeepClosed then
  begin
    { CGE draws it }
    Positions := nil;
    Indexes := nil;
    Edges := nil;
  end;
end;

destructor TD3OpenCaster.Destroy;
begin
  FreeAndNil(FVolumes);
  inherited;
end;

var
  ScratchVertexes: TVector4List;
  UseCounter: Int64;

procedure TD3OpenCaster.Refresh(const AStamp: Cardinal);
var
  Coord: TCoordinateNode;
  I: Integer;
begin
  Stamp := AStamp;
  if (Positions = nil) or not (Geometry.Coord is TCoordinateNode) then
    Exit;
  Coord := TCoordinateNode(Geometry.Coord);
  if Coord.FdPoint.Count <> Length(Positions) then
    Exit;
  for I := 0 to High(Positions) do
    Positions[I] := Coord.FdPoint.Items.L[I];
  FVolumes.Clear;
end;

function TD3OpenCaster.Volume(const Light: TObject; const LightPosition: TVector4;
  const Transform: TMatrix4; const LightBox: TBox3D): TD3ShadowVolume;
var
  V, Oldest: TD3ShadowVolume;
  I: Integer;
begin
  Inc(UseCounter);
  Result := nil;
  for V in FVolumes do
    if V.Light = Light then
    begin
      Result := V;
      Break;
    end;
  if (Result <> nil) and TVector4.PerfectlyEquals(Result.LightPosition, LightPosition) and
     TMatrix4.PerfectlyEquals(Result.Transform, Transform) and
     TVector3.PerfectlyEquals(Result.LightBox.Data[0], LightBox.Data[0]) and
     TVector3.PerfectlyEquals(Result.LightBox.Data[1], LightBox.Data[1]) then
  begin
    Result.LastUse := UseCounter;
    Exit;
  end;
  if (Result = nil) and (FVolumes.Count >= MaxVolumes) then
  begin
    Oldest := FVolumes[0];
    for V in FVolumes do
      if V.LastUse < Oldest.LastUse then
        Oldest := V;
    Result := Oldest;
  end;
  if Result = nil then
  begin
    Result := TD3ShadowVolume.Create;
    FVolumes.Add(Result);
  end;
  Result.Light := Light;
  Result.LightPosition := LightPosition;
  Result.Transform := Transform;
  Result.LightBox := LightBox;
  Result.LastUse := UseCounter;
  ScratchVertexes.Clear;
  if IsVolume then
  begin
    for I := 0 to High(Indexes) do
      ScratchVertexes.Add(Vector4(Transform.MultPoint(Positions[Indexes[I]]), 1));
  end else
    D3ShadowVolume(Positions, Indexes, Edges, Transform, LightPosition.XYZ, LightBox, ScratchVertexes);
  Result.Triangles := ScratchVertexes.Count div 3;
  Inc(D3OpenVolumesBuilt);
  if Result.Triangles > 0 then
  begin
    if Result.Mesh = nil then
      Result.Mesh := TCastleRenderUnlitMesh.Create(False);
    Result.Mesh.SetVertexes(ScratchVertexes, False);
  end;
end;

constructor TD3Scene.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  RenderOptions.MaxLightsPerShape := D3MaxLightsPerShape;
end;

destructor TD3Scene.Destroy;
begin
  ClearOpenCasters;
  FreeAndNil(ClipData);
  inherited;
end;

procedure TD3Scene.SetMonsterClip(const Coords: TVector3List; const Indexes: TInt32List);
var
  I, K: Integer;
begin
  OwnMonsterClip := True;
  SetLength(MonsterClip, Indexes.Count div 3);
  for I := 0 to High(MonsterClip) do
    for K := 0 to 2 do
      MonsterClip[I].Data[K] := D3ToCge(Coords[Indexes[I * 3 + K]]);
end;

procedure TD3Scene.ClearOpenCasters;
var
  N: TX3DNode;
begin
  if FInsideCasters <> nil then
    for N in FInsideCasters.Keys do
      if (FOpenCasters = nil) or not FOpenCasters.ContainsKey(N) then
        N.RemoveDestructionNotification({$ifdef FPC}@{$endif} GeometryDestroyed);
  FreeAndNil(FInsideCasters);
  if FOpenCasters = nil then
    Exit;
  for N in FOpenCasters.Keys do
    N.RemoveDestructionNotification({$ifdef FPC}@{$endif} GeometryDestroyed);
  FreeAndNil(FOpenCasters);
end;

procedure TD3Scene.GeometryDestroyed(const ANode: TX3DNode);
begin
  if FOpenCasters <> nil then
    FOpenCasters.Remove(ANode);
  if FInsideCasters <> nil then
    FInsideCasters.Remove(ANode);
end;

function TD3Scene.OpenCaster(const Geometry: TIndexedTriangleSetNode): TD3OpenCaster;
begin
  if FOpenCasters = nil then
    FOpenCasters := specialize TObjectDictionary<TX3DNode, TD3OpenCaster>.Create([doOwnsValues]);
  if not FOpenCasters.TryGetValue(Geometry, Result) then
  begin
    Result := TD3OpenCaster.Create(Geometry, IsShadowVolume);
    Result.Stamp := PoseStamp;
    FOpenCasters.Add(Geometry, Result);
    Geometry.AddDestructionNotification({$ifdef FPC}@{$endif} GeometryDestroyed);
  end;
end;

function TD3Scene.InsideCaster(const Geometry: TIndexedTriangleSetNode): TD3OpenCaster;
begin
  if FInsideCasters = nil then
    FInsideCasters := specialize TObjectDictionary<TX3DNode, TD3OpenCaster>.Create([doOwnsValues]);
  if not FInsideCasters.TryGetValue(Geometry, Result) then
  begin
    Result := TD3OpenCaster.Create(Geometry, False, True);
    Result.Stamp := PoseStamp;
    FInsideCasters.Add(Geometry, Result);
    if (FOpenCasters = nil) or not FOpenCasters.ContainsKey(Geometry) then
      Geometry.AddDestructionNotification({$ifdef FPC}@{$endif} GeometryDestroyed);
  end;
end;

{ Doom 3's volumes of a small entity whose box holds the eye (commoutside's
  ammo_cells_large_4 at view 26's eye): CGE's depth fail volume of such a
  closed mesh darkened every pixel of the light's rectangle, ours (each
  casting triangle closed by both caps) is right. Env CD3_EYE_INSIDE_OWN=0
  off. }
function EyeInsideOwn: Boolean;
begin
  Result := GetEnvironmentVariable('CD3_EYE_INSIDE_OWN') <> '0';
end;

procedure TD3Scene.LocalRenderShadowVolume(const Params: TRenderParams;
  const ShadowVolumeRenderer: TBaseShadowVolumeRenderer);
const
  { the eye this near to a scene's box, the box at most this big }
  InsideMargin = 8;
var
  InsideMaxSize: Single;
  EyeInside: Boolean;
  Renderer: TGLShadowVolumeRenderer;
  Shape: TShape;
  ShapeNode: TAbstractShapeNode;
  App: TX3DNode;
  Caster: TD3OpenCaster;
  Volume: TD3ShadowVolume;
  LightBox, Box: TBox3D;
begin
  if (not IsShadowVolume) and Assigned(D3ShadowCasterOutside) and
     ((ShadowVolumeRenderer as TGLShadowVolumeRenderer).CurrentLight <> nil) then
  begin
    Box := LocalBoundingBox;
    if (not Box.IsEmpty) and
       D3ShadowCasterOutside((ShadowVolumeRenderer as TGLShadowVolumeRenderer).CurrentLight, Box,
         Params.Transformation^.Transform) then
      Exit;
  end;
  EyeInside := False;
  { delta1's reactor ring, 900 across, with view 18's eye in its box: the
    depth fail volume blackened half the view; not monorail's 1216 long
    column trim xian_func_static_32 at view 4, whose own volumes left the
    corridor lit where Chocolate's is black; env CD3_EYE_INSIDE_MAX=256 as
    before) }
  InsideMaxSize := StrToFloatDef(GetEnvironmentVariable('CD3_EYE_INSIDE_MAX'), 1024);
  if (not IsShadowVolume) and OpenMeshesCast and EyeInsideOwn then
  begin
    Box := LocalBoundingBox.Transform(Params.Transformation^.Transform);
    EyeInside := (not Box.IsEmpty) and (Box.MaxSize <= InsideMaxSize) and
      Box.Grow(InsideMargin).Contains(Params.RenderingCamera.View.Translation);
  end;
  if not (IsShadowVolume or EyeInside) then
    inherited LocalRenderShadowVolume(Params, ShadowVolumeRenderer);
  if not ((IsShadowVolume or (OpenMeshesCast and (D3OpenShadows or EyeInside))) and CastShadows and Visible and Exists) then
    Exit;
  Renderer := ShadowVolumeRenderer as TGLShadowVolumeRenderer;
  if Renderer.LightPosition.W = 0 then
    Exit;
  LightBox := TBox3D.Empty;
  if (Renderer.CurrentLight <> nil) and Assigned(D3ShadowLightBox) and
     not D3ShadowLightBox(Renderer.CurrentLight, LightBox) then
    LightBox := TBox3D.Empty;
  Box := LocalBoundingBox.Transform(Params.Transformation^.Transform);
  if Box.IsEmpty or ((not LightBox.IsEmpty) and not Box.Collides(LightBox)) or
     not Renderer.GetCasterShadowPossiblyVisible(Box) then
    Exit;
  for Shape in Shapes.TraverseList({ OnlyActive } True, { OnlyVisible } not IsShadowVolume) do
  begin
    ShapeNode := Shape.Node;
    if (ShapeNode = nil) or not (Shape.OriginalGeometry is TIndexedTriangleSetNode) then
      Continue;
    App := ShapeNode.FdAppearance.Value;
    if (App is TAppearanceNode) and not TAppearanceNode(App).ShadowCaster then
      Continue;
    Box := Shape.BoundingBox.Transform(Params.Transformation^.Transform);
    if Box.IsEmpty or ((not LightBox.IsEmpty) and not Box.Collides(LightBox)) then
      Continue;
    Caster := OpenCaster(TIndexedTriangleSetNode(Shape.OriginalGeometry));
    if (Caster.Stamp <> PoseStamp) and (Caster.Open or Caster.IsVolume) then
      Caster.Refresh(PoseStamp);
    if EyeInside and not (Caster.Open or Caster.IsVolume) then
      Caster := InsideCaster(TIndexedTriangleSetNode(Shape.OriginalGeometry))
    else
    if not (Caster.Open or Caster.IsVolume) or (EyeInside and Caster.Open and not D3OpenShadows) then
      Continue;
    Renderer.InitCaster(Box);
    if not Renderer.CasterShadowPossiblyVisible then
      Continue;
    {$if declared(ShadowVolumesNoSelfShadow)}
    if not Renderer.CasterWanted((App is TAppearanceNode) and TAppearanceNode(App).InternalNoSelfShadow) then
      Continue;
    {$endif}
    Volume := Caster.Volume(Renderer.CurrentLight, Renderer.LightPosition,
      Params.Transformation^.Transform * Shape.OriginalState.Transformation.Transform, LightBox);
    if Volume.Triangles = 0 then
      Continue;
    Inc(D3OpenVolumeTriangles, Volume.Triangles);
    Volume.Mesh.ModelViewProjection := RenderContext.ProjectionMatrix *
      Params.RenderingCamera.CurrentMatrix;
    Volume.Mesh.Render(pmTriangles);
  end;
end;

procedure TD3Scene.PrepareResources(const Options: TPrepareResourcesOptions;
  const Params: TPrepareParams);
begin
  if CastShadows then
    inherited PrepareResources(Options, Params)
  else
    inherited PrepareResources(Options - [prShadowVolume], Params);
end;

procedure TD3WorldCasterScene.LocalRenderShadowVolume(const Params: TRenderParams;
  const ShadowVolumeRenderer: TBaseShadowVolumeRenderer);
begin
  if (PrelitLights <> nil) and (ShadowVolumeRenderer.CurrentLight <> nil) and
     (PrelitLights.IndexOf(ShadowVolumeRenderer.CurrentLight) >= 0) then
    Exit;
  inherited LocalRenderShadowVolume(Params, ShadowVolumeRenderer);
end;

initialization
  D3MaxLightsPerShape := StrToIntDef(GetEnvironmentVariable('CD3_MAX_LIGHTS'), D3MaxLightsPerShape);
  ScratchVertexes := TVector4List.Create;
  D3OpenShadows := GetEnvironmentVariable('CD3_OPEN_SHADOWS') <> '0';
  D3PrelightAsIs := GetEnvironmentVariable('CD3_PRELIGHT_AS_IS') <> '0';
finalization
  FreeAndNil(ScratchVertexes);
end.
