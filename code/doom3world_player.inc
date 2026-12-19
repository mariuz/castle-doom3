{ Doom 3's player physics (TD3PlayerPhysics) in this game: the triangles
  around the player, and what the game has for it (pushes, the room over a
  crouching player). Included in doom3world.pas. }

type
  { The collidable triangles of a scene, in its own space (CGE axes), kept
    with the scene (TD3Scene.ClipData). }
  TD3SceneTriangles = class
  strict private
    procedure Triangle(Shape: TObject; const Position: TTriangle3; const Normal: TTriangle3;
      const TexCoord: TTriangle4; const Face: TFaceIndex);
  public
    Root: TX3DRootNode;
    List: array of TTriangle3;
    Count: Integer;
    procedure Take(const Scene: TCastleScene);
  end;

procedure TD3SceneTriangles.Triangle(Shape: TObject; const Position: TTriangle3; const Normal: TTriangle3;
  const TexCoord: TTriangle4; const Face: TFaceIndex);
begin
  if Count = Length(List) then
    SetLength(List, Max(64, Count * 2));
  List[Count] := Position;
  Inc(Count);
end;

procedure TD3SceneTriangles.Take(const Scene: TCastleScene);
var
  Shape: TShape;
begin
  Root := Scene.RootNode;
  Count := 0;
  for Shape in Scene.Shapes.TraverseList(True, False, True) do
    Shape.Triangulate(@Triangle, True);
  SetLength(List, Count);
end;

procedure TD3Game.BuildPlayerWorld;
const
  Cell = 128;
var
  Model: TD3CollisionModel;
  I, J, X, Y, Index: Integer;
  V: array [0..2] of TVector3;
  Lo, Hi: TVector3;

  function VertexOf(const P: TD3CmPolygon; const K: Integer): TVector3;
  var
    N: Integer;
  begin
    N := P.Verts[K];
    if (N < 0) or (N > High(Model.Vertices)) then
      N := 0;
    Result := Model.Vertices[N];
  end;

  procedure CellsOf(const ALo, AHi: TVector3; out X0, X1, Y0, Y1: Integer);
  begin
    X0 := EnsureRange(Floor((ALo.X - FClipGridMin.X) / Cell), 0, FClipGridW - 1);
    X1 := EnsureRange(Floor((AHi.X - FClipGridMin.X) / Cell), 0, FClipGridW - 1);
    Y0 := EnsureRange(Floor((ALo.Y - FClipGridMin.Y) / Cell), 0, FClipGridH - 1);
    Y1 := EnsureRange(Floor((AHi.Y - FClipGridMin.Y) / Cell), 0, FClipGridH - 1);
  end;

var
  X0, X1, Y0, Y1: Integer;
begin
  { the collision model's polygons that block the player, by 128 wide
    cells of the map }
  Model := FMap.Collision.World;
  FClipModel := Model;
  FClipPolys := nil;
  FClipGrid := nil;
  Lo := Vector3(MaxSingle, MaxSingle, MaxSingle);
  Hi := -Lo;
  SetLength(FClipPolys, Length(Model.Polygons));
  Index := 0;
  for I := 0 to High(Model.Polygons) do
  begin
    if (Length(Model.Polygons[I].Verts) < 3) or
       not Decls.Material(Model.Polygons[I].Material).BlocksPlayer then
      Continue;
    FClipPolys[Index].Poly := I;
    V[0] := VertexOf(Model.Polygons[I], 0);
    FClipPolys[Index].Lo := V[0];
    FClipPolys[Index].Hi := V[0];
    for J := 1 to High(Model.Polygons[I].Verts) do
    begin
      V[0] := VertexOf(Model.Polygons[I], J);
      for X := 0 to 2 do
      begin
        FClipPolys[Index].Lo.Data[X] := Min(FClipPolys[Index].Lo.Data[X], V[0].Data[X]);
        FClipPolys[Index].Hi.Data[X] := Max(FClipPolys[Index].Hi.Data[X], V[0].Data[X]);
      end;
    end;
    for X := 0 to 2 do
    begin
      Lo.Data[X] := Min(Lo.Data[X], FClipPolys[Index].Lo.Data[X]);
      Hi.Data[X] := Max(Hi.Data[X], FClipPolys[Index].Hi.Data[X]);
    end;
    Inc(Index);
  end;
  SetLength(FClipPolys, Index);
  if Index = 0 then
    Exit;
  FClipGridMin := Lo;
  FClipGridW := Floor((Hi.X - Lo.X) / Cell) + 1;
  FClipGridH := Floor((Hi.Y - Lo.Y) / Cell) + 1;
  SetLength(FClipGrid, FClipGridW * FClipGridH);
  for I := 0 to High(FClipPolys) do
  begin
    CellsOf(FClipPolys[I].Lo, FClipPolys[I].Hi, X0, X1, Y0, Y1);
    for Y := Y0 to Y1 do
      for X := X0 to X1 do
      begin
        J := Y * FClipGridW + X;
        SetLength(FClipGrid[J], Length(FClipGrid[J]) + 1);
        FClipGrid[J][High(FClipGrid[J])] := I;
      end;
  end;
  WritelnLog('Doom3World', 'Player physics: %d polygons of the collision model, %d x %d cells',
    [Length(FClipPolys), FClipGridW, FClipGridH]);
end;

procedure TD3Game.GatherPlayerClip(const Soup: TD3ClipSoup; const Region: TBox3D);
const
  Cell = 128;

  procedure AddWorld;
  var
    Model: TD3CollisionModel;
    X, Y, X0, X1, Y0, Y1, K, I: Integer;
    P: ^TD3ClipPoly;
    Verts: array of Int32;

    function At(const N: Integer): TVector3;
    begin
      if (N < 0) or (N > High(Model.Vertices)) then
        Result := Model.Vertices[0]
      else
        Result := Model.Vertices[N];
    end;

  begin
    if FClipModel <> FMap.Collision.World then
      BuildPlayerWorld;
    if FClipGrid = nil then
      Exit;
    Model := FMap.Collision.World;
    Inc(FClipStamp);
    X0 := Max(0, Floor((Region.Min.X - FClipGridMin.X) / Cell));
    X1 := Min(FClipGridW - 1, Floor((Region.Max.X - FClipGridMin.X) / Cell));
    Y0 := Max(0, Floor((Region.Min.Y - FClipGridMin.Y) / Cell));
    Y1 := Min(FClipGridH - 1, Floor((Region.Max.Y - FClipGridMin.Y) / Cell));
    for Y := Y0 to Y1 do
      for X := X0 to X1 do
        for K in FClipGrid[Y * FClipGridW + X] do
        begin
          P := @FClipPolys[K];
          if P^.Stamp = FClipStamp then
            Continue;
          P^.Stamp := FClipStamp;
          if (P^.Lo.X > Region.Max.X) or (P^.Hi.X < Region.Min.X) or
             (P^.Lo.Y > Region.Max.Y) or (P^.Hi.Y < Region.Min.Y) or
             (P^.Lo.Z > Region.Max.Z) or (P^.Hi.Z < Region.Min.Z) then
            Continue;
          Verts := Model.Polygons[P^.Poly].Verts;
          for I := 1 to High(Verts) - 1 do
            Soup.AddTriangle(At(Verts[0]), At(Verts[I]), At(Verts[I + 1]),
              Model.Polygons[P^.Poly].Normal, False, nil);
        end;
  end;

  procedure AddTransform(const T: TCastleTransform; const CgeRegion: TBox3D);
  var
    I, K, J: Integer;
    Data: TD3SceneTriangles;
    M: TMatrix4;
    Local: TBox3D;
    Tri: TTriangle3;
    Apart: Boolean;
  begin
    if not (T.Exists and T.Collides) then
      Exit;
    if (T is TD3Scene) and TD3Scene(T).PreciseCollisions and (TD3Scene(T).RootNode <> nil) then
    begin
      if not (TD3Scene(T).ClipData is TD3SceneTriangles) then
      begin
        TD3Scene(T).ClipData.Free;
        TD3Scene(T).ClipData := TD3SceneTriangles.Create;
      end;
      Data := TD3SceneTriangles(TD3Scene(T).ClipData);
      if Data.Root <> TD3Scene(T).RootNode then
        Data.Take(TD3Scene(T));
      Local := CgeRegion.Transform(T.WorldInverseTransform);
      M := T.WorldTransform;
      for I := 0 to Data.Count - 1 do
      begin
        Tri := Data.List[I];
        Apart := False;
        for K := 0 to 2 do
          if (Min(Tri.Data[0].Data[K], Min(Tri.Data[1].Data[K], Tri.Data[2].Data[K])) > Local.Max.Data[K]) or
             (Max(Tri.Data[0].Data[K], Max(Tri.Data[1].Data[K], Tri.Data[2].Data[K])) < Local.Min.Data[K]) then
          begin
            Apart := True;
            Break;
          end;
        if Apart then
          Continue;
        for J := 0 to 2 do
          Tri.Data[J] := CgeToD3(M.MultPoint(Tri.Data[J]));
        Soup.AddTriangle(Tri.Data[0], Tri.Data[1], Tri.Data[2], True, Pointer(T));
      end;
    end;
    for I := 0 to T.Count - 1 do
      AddTransform(T[I], CgeRegion);
  end;

var
  K: Integer;
  C: TCastleTransform;
  CgeRegion, Grown: TBox3D;
  M: TD3Moveable;
  It: TD3Item;
  H, P: TVector3;
  Skip: Boolean;
begin
  if (FMap.Collision <> nil) and (FMap.Collision.World <> nil) and (FMap.WorldCollision <> nil) then
    AddWorld;
  CgeRegion := TBox3D.Empty;
  CgeRegion.Include(D3ToCge(Region.Min));
  CgeRegion.Include(D3ToCge(Region.Max));
  Grown := CgeRegion.Grow(BroadMargin);
  BroadphaseUpdate;
  for K := 0 to FBroadCount - 1 do
  begin
    if not BoxesTouch(FBroadBoxes[K], Grown) then
      Continue;
    C := BroadChild(K);
    if (C = nil) or (C = FMap.WorldCollision) then
      Continue;
    { the moveables by their boxes }
    Skip := False;
    for M in FMoveables do
      if M.Brush.Scene = C then
        Skip := True;
    if not Skip then
      AddTransform(C, CgeRegion);
  end;
  for M in FMoveables do
  begin
    if M.Brush.Hidden or (M.Brush.Scene = nil) or (M = FGrabbed) then
      Continue;
    P := M.Center;
    H := M.WorldHalfSize;
    if (P.X - H.X > Region.Max.X) or (P.X + H.X < Region.Min.X) or
       (P.Y - H.Y > Region.Max.Y) or (P.Y + H.Y < Region.Min.Y) or
       (P.Z - H.Z > Region.Max.Z) or (P.Z + H.Z < Region.Min.Z) then
      Continue;
    Skip := FindBinding(M.Brush.Scene) <> nil;
    for It in FItems do
      if It.Moveable = M then
        Skip := True;
    if not Skip then
      Soup.AddBox(P, M.Turned(Vector3(M.HalfSize.X, 0, 0)), M.Turned(Vector3(0, M.HalfSize.Y, 0)),
        M.Turned(Vector3(0, 0, M.HalfSize.Z)), Pointer(M.Brush.Scene));
  end;
end;

function TD3Game.TakeKnockback(out Velocity: TVector3; out Time: Single; out Replace: Boolean): Boolean;
begin
  Velocity := FKnockVel;
  Time := FKnockTime;
  Replace := FKnockReplace;
  Result := not FKnockVel.IsPerfectlyZero;
  FKnockVel := TVector3.Zero;
  FKnockTime := 0;
  FKnockAir := False;
  FKnockReplace := False;
end;
