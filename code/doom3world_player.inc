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
  I, J, X, Y, Index, Players: Integer;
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
  { the collision model's polygons that block the player or monsters, by
    128 wide cells of the map }
  Players := 0;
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
    if Length(Model.Polygons[I].Verts) < 3 then
      Continue;
    FClipPolys[Index].Player := Decls.Material(Model.Polygons[I].Material).BlocksPlayer;
    FClipPolys[Index].Monsters := Decls.Material(Model.Polygons[I].Material).BlocksMonsters;
    if not (FClipPolys[Index].Player or FClipPolys[Index].Monsters) then
      Continue;
    if FClipPolys[Index].Player then
      Inc(Players);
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
    [Players, FClipGridW, FClipGridH]);
end;

procedure TD3Game.GatherPlayerClip(const Soup: TD3ClipSoup; const Region: TBox3D);
begin
  GatherClip(Soup, Region, False);
end;

procedure TD3Game.GatherClip(const Soup: TD3ClipSoup; const Region: TBox3D; const ForMonster: Boolean);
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
          if (ForMonster and not P^.Monsters) or (not ForMonster and not P^.Player) then
            Continue;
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
    I, K, J, N: Integer;
    Data: TD3SceneTriangles;
    Own: Boolean;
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
      { a clip model with player_clip or monster_clip: mars_city2's
        func_static_53015 blocks only the player }
      Own := ForMonster and TD3Scene(T).OwnMonsterClip;
      if Own then
        N := Length(TD3Scene(T).MonsterClip)
      else
        N := Data.Count;
      for I := 0 to N - 1 do
      begin
        if Own then
          Tri := TD3Scene(T).MonsterClip[I]
        else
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

  { CONTENTS_BODY: living monsters and characters }
  procedure AddBody(const ME: TD3ModelEntity; const Mon: TD3Monster);
  var
    Lo, Hi, P, H: TVector3;
    K: Integer;
  begin
    if not BodyBlocks(ME, Mon) then
      Exit;
    P := CgeToD3(ME.Holder.Translation);
    { far ones without reading their keys (the widest is 200, 300 high) }
    if (P.X > Region.Max.X + 400) or (P.X < Region.Min.X - 400) or
       (P.Y > Region.Max.Y + 400) or (P.Y < Region.Min.Y - 400) or
       not BodyBox(ME, Mon, Lo, Hi) then
      Exit;
    Lo := Lo + P;
    Hi := Hi + P;
    for K := 0 to 2 do
      if (Lo.Data[K] > Region.Max.Data[K]) or (Hi.Data[K] < Region.Min.Data[K]) then
        Exit;
    H := (Hi - Lo) * 0.5;
    { no item: it carries nobody }
    Soup.AddBox((Lo + Hi) * 0.5, Vector3(H.X, 0, 0), Vector3(0, H.Y, 0), Vector3(0, 0, H.Z), nil);
  end;

var
  K: Integer;
  Mon: TD3Monster;
  A: TD3Actor;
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
  { monsters and moveables in a monster's way: AvoidObstacles }
  if ForMonster then
    Exit;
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
  Soup.Bodies := True;
  for Mon in FMonsters do
    AddBody(Mon.Model, Mon);
  for A in FActors do
    if A.Monster = nil then
      AddBody(A.Model, nil);
  Soup.Bodies := False;
end;

var
  BodiesBlock: Integer = -1;

function TD3Game.BodyBlocks(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
begin
  if BodiesBlock < 0 then
    BodiesBlock := Ord(GetEnvironmentVariable('CD3_BODIES_BLOCK') <> '0');
  { hidden and dead ones have no contents }
  Result := (BodiesBlock <> 0) and ME.Holder.Exists and not ME.Hidden and not ME.NonSolid and
    ((Mon = nil) or ((Mon.State <> msDead) and (Mon <> FGrabbedMonster)));
end;

function TD3Game.BodyBox(const ME: TD3ModelEntity; const Mon: TD3Monster; out Lo, Hi: TVector3;
  const ForMoves: Boolean): Boolean;

  function Key(const N: String): String;
  begin
    Result := ME.Entity.Value(N);
    if (Result = '') and not ME.Entity.HasKey(N) and (ME.EntityDef <> nil) then
      Result := ME.EntityDef.Values[N];
  end;

var
  S: TVector3;
begin
  { idEntity::InitDefaultPhysics: "mins" and "maxs", else "size" around the
    origin; it doesn't turn with the monster. A "big_monster" (the
    cyberdemon) blocks nobody (idAI::Spawn) }
  Lo := TVector3.Zero;
  Hi := TVector3.Zero;
  if (not ForMoves and (StrToIntDef(Key('big_monster'), 0) <> 0)) or (StrToIntDef(Key('noclipmodel'), 0) <> 0) then
    Exit(False);
  if (Key('mins') <> '') and (Key('maxs') <> '') then
  begin
    Lo := ParseVector3(Key('mins'), TVector3.Zero);
    Hi := ParseVector3(Key('maxs'), TVector3.Zero);
  end else
  begin
    if Mon <> nil then
      S := Vector3(Mon.Radius * 2, Mon.Radius * 2, Mon.Height)
    else
      S := Vector3(32, 32, 72);
    S := ParseVector3(Key('size'), S);
    Lo := Vector3(-S.X / 2, -S.Y / 2, 0);
    Hi := Vector3(S.X / 2, S.Y / 2, S.Z);
  end;
  Result := (Hi.X > Lo.X) and (Hi.Y > Lo.Y) and (Hi.Z > Lo.Z);
end;

var
  MonsterBox: Integer = -1;

{ Monsters move as boxes of their own size, by the AAS for it (env
  CD3_MONSTER_BOX=0: rays, 40 wide, by aas48). }
function MonsterBoxOn: Boolean;
begin
  if MonsterBox < 0 then
    MonsterBox := Ord(GetEnvironmentVariable('CD3_MONSTER_BOX') <> '0');
  Result := MonsterBox <> 0;
end;

function TD3Game.MonsterStep(const ME: TD3ModelEntity; const Mon: TD3Monster; const From, Delta: TVector3;
  const Fly: Boolean; out NewPos: TVector3; out Blocked: Boolean): Boolean;
const
  { idPhysics_Monster's maxStepHeight }
  MaxStep = 18;
  { a long frame's steps one by one, so each stair is climbed }
  MaxPiece = 8;
  MaxDrop = 400;
var
  Lo, Hi: TVector3;

  procedure Gather(const P, Reach: TVector3; const Down: Single);
  var
    R: TBox3D;
    Margin: TVector3;
  begin
    Margin := Vector3(Abs(Reach.X) + 2, Abs(Reach.Y) + 2, Abs(Reach.Z) + MaxStep * 2 + 2);
    R := Box3D(P + Lo - Margin, P + Hi + Margin);
    R.Data[0].Z := R.Data[0].Z - Down;
    FMonsterSoup.Clear;
    GatherClip(FMonsterSoup, R, True);
  end;

var
  Pieces, I: Integer;
  OnFloor: Boolean;
  T: TD3BoxTrace;
begin
  Blocked := False;
  NewPos := From;
  Result := MonsterBoxOn and BodyBox(ME, Mon, Lo, Hi, True);
  if not Result or Delta.IsPerfectlyZero then
    Exit;
  Pieces := Max(1, Ceil(Delta.Length / MaxPiece));
  { (stairs take it up or down with every piece) }
  if Fly then
    Gather(From, Delta, 0)
  else
    Gather(From, Delta + Vector3(0, 0, (Pieces - 1) * MaxStep), 0);
  if Fly then
  begin
    for I := 1 to Pieces do
      if D3SlideBox(FMonsterSoup, NewPos, Delta / Pieces, Lo, Hi) <> srFree then
        Blocked := True;
    Exit;
  end;
  { a floor that rose into it (a lift), or it was put a little into one }
  T := FMonsterSoup.Trace(From + Vector3(0, 0, MaxStep), Vector3(0, 0, -MaxStep), Lo, Hi);
  if (T.Fraction < 1) and (T.Fraction > 0) then
    NewPos := T.EndPos;
  { in the air it only falls, straight down: its anim moves it on the
    ground (idPhysics_Monster::Evaluate). mars_city2's admin_imp2_2, which
    drops out of a shaft, was moved over a pipe and hung there }
  T := FMonsterSoup.Trace(NewPos, Vector3(0, 0, -MaxStep), Lo, Hi);
  OnFloor := T.Fraction < 1;
  if OnFloor then
    NewPos := T.EndPos;
  for I := 1 to Pieces do
  begin
    if not OnFloor then
      Break;
    Blocked := D3StepBox(FMonsterSoup, NewPos, Delta / Pieces, Lo, Hi, MaxStep, OnFloor) = srBlocked;
  end;
  if not OnFloor then
  begin
    { off a ledge: down to what is below }
    Gather(NewPos, TVector3.Zero, MaxDrop);
    T := FMonsterSoup.Trace(NewPos, Vector3(0, 0, -MaxDrop), Lo, Hi);
    if T.Fraction < 1 then
      NewPos := T.EndPos;
  end;
  { never out of the map's areas (StepTowards) }
  if (NewPos.Z < From.Z - 32) and (FMap.AreaAt(D3ToCge(NewPos + Vector3(0, 0, 32))) < 0) and
     (FMap.AreaAt(D3ToCge(From + Vector3(0, 0, 32))) >= 0) then
    NewPos := From;
end;

var
  DoorAreas: Integer = -1;

{ env CD3_DOOR_AREAS=0: routes lead through locked doors }
function LockedDoorsCloseAreas: Boolean;
begin
  if DoorAreas < 0 then
    DoorAreas := Ord(GetEnvironmentVariable('CD3_DOOR_AREAS') <> '0');
  Result := DoorAreas <> 0;
end;

function TD3Game.AasFor(const ME: TD3ModelEntity): TD3AasFile;
var
  Ext: String;
  I: Integer;
  F: TD3AasFile;
  M: TD3Mover;
begin
  Result := FAas;
  if (ME = nil) or (FMap.MapName = '') or not MonsterBoxOn then
    Exit;
  Ext := ME.Entity.Value('use_aas');
  if (Ext = '') and (ME.EntityDef <> nil) then
    Ext := ME.EntityDef.Values['use_aas'];
  Ext := LowerCase(Ext);
  if (Ext = '') or (Ext = 'aas48') then
    Exit;
  if FAasFiles = nil then
  begin
    FAasFiles := TStringList.Create;
    FAasFiles.OwnsObjects := True;
  end;
  I := FAasFiles.IndexOf(Ext);
  if I < 0 then
  begin
    F := TD3AasFile.Create;
    if not F.LoadFromVfs(TDoom3Map.MapBasePath(FMap.MapName) + '.' + Ext) then
      FreeAndNil(F);
    I := FAasFiles.AddObject(Ext, F);
    if F <> nil then
      for M in FMovers do
        if M.AreasClosed then
          F.SetAreaState(M.AreasLo, M.AreasHi, AREACONTENTS_CLUSTERPORTAL or AREACONTENTS_OBSTACLE, True);
    if F <> nil then
      WritelnLog('Doom3World', 'AAS "%s" for %s: %d areas', [Ext, ME.Entity.Name, Length(F.Areas)])
    else
      WritelnLog('Doom3World', 'No AAS "%s" for %s: the one for small monsters', [Ext, ME.Entity.Name]);
  end;
  if FAasFiles.Objects[I] <> nil then
    Result := TD3AasFile(FAasFiles.Objects[I]);
end;

procedure TD3Game.UpdateDoorAreas(const Door: TD3Mover);
var
  Closed: Boolean;
  Box: TBox3D;
  A, B: TVector3;
  I: Integer;
begin
  { Event_ClosePortal, Event_OpenPortal, Lock }
  Closed := (Door.Locked or Door.NoTouch) and (Door.State = dsClosed) and not Door.StartOpen and
    not Door.Brush.Hidden and LockedDoorsCloseAreas;
  if (Closed = Door.AreasClosed) or (Door.Brush.Scene = nil) then
    Exit;
  if Closed then
  begin
    Box := Door.Brush.Scene.WorldBoundingBox;
    if Box.IsEmpty then
      Exit;
    A := CgeToD3(Box.Data[0]);
    B := CgeToD3(Box.Data[1]);
    for I := 0 to 2 do
    begin
      Door.AreasLo.Data[I] := Min(A.Data[I], B.Data[I]);
      Door.AreasHi.Data[I] := Max(A.Data[I], B.Data[I]);
    end;
  end;
  Door.AreasClosed := Closed;
  if FAas <> nil then
    FAas.SetAreaState(Door.AreasLo, Door.AreasHi, AREACONTENTS_CLUSTERPORTAL or AREACONTENTS_OBSTACLE, Closed);
  if FAasFiles <> nil then
    for I := 0 to FAasFiles.Count - 1 do
      if FAasFiles.Objects[I] <> nil then
        TD3AasFile(FAasFiles.Objects[I]).SetAreaState(Door.AreasLo, Door.AreasHi,
          AREACONTENTS_CLUSTERPORTAL or AREACONTENTS_OBSTACLE, Closed);
end;

function TD3Game.ReachableArea(const Nav: TD3AasFile; const P: TVector3; const Size: Single): Integer;
  function Fits(const Area: Integer): Boolean;
  begin
    Result := (Area <> 0) and not Nav.Areas[Area].Closed and
      ((Nav.Areas[Area].Flags and AREA_REACHABLE_WALK) <> 0);
  end;

var
  Ring, K, Inside: Integer;
  R: Single;
begin
  { idAI::PointReachableAreaNum: the area it is in, else a near one, up to
    twice the monster's size (the player by a wall, where a big one can't
    stand) }
  Result := Nav.OriginAreaNum(P);
  if Size <= 0 then
    Exit;
  { the one at its feet first: 4 units up, where OriginAreaNum looks, can be
    the air over a thin one (249 of mars_city2's 3835 route points) }
  K := Nav.PointAreaNum(P + Vector3(0, 0, 1));
  if Fits(K) then
    Exit(K);
  if Fits(Result) then
    Exit;
  { a closed one (at a locked door): the near one on its side; one it
    can't walk to (the air over mars_city2's area 1326, with no way out:
    monsters there went straight at the player): the near one it can }
  Inside := Result;
  for Ring := 1 to 4 do
  begin
    R := Size * Ring / 4;
    for K := 0 to 7 do
    begin
      Result := Nav.OriginAreaNum(P + Vector3(Cos(K * Pi / 4) * R, Sin(K * Pi / 4) * R, 0));
      if Fits(Result) then
        Exit;
    end;
  end;
  Result := Inside;
end;

function TD3Game.BodyDetour(const Feet, Goal: TVector3; out Way: TD3PointArray; out Who: String): Boolean;
var
  Lo, Hi: TVector3;
  Corners: array [0..3] of TVector3;

  { between two points through the body's box, grown by the player's }
  function Through(const A, B: TVector3): Boolean;
  var
    K: Integer;
    D, T0, T1, Enter, Leave: Single;
  begin
    Enter := 0;
    Leave := 1;
    for K := 0 to 1 do
    begin
      D := B.Data[K] - A.Data[K];
      if Abs(D) < 1e-4 then
      begin
        if (A.Data[K] <= Lo.Data[K]) or (A.Data[K] >= Hi.Data[K]) then
          Exit(False);
        Continue;
      end;
      T0 := (Lo.Data[K] - A.Data[K]) / D;
      T1 := (Hi.Data[K] - A.Data[K]) / D;
      Enter := Max(Enter, Min(T0, T1));
      Leave := Min(Leave, Max(T0, T1));
    end;
    Result := Enter < Leave;
  end;

  { past the body, and nothing solid across the player's width }
  function WayClear(const A, B: TVector3): Boolean;
  var
    Side: TVector3;
    K: Integer;
  begin
    Result := not Through(A, B);
    if not Result then
      Exit;
    Side := Vector3(A.Y - B.Y, B.X - A.X, 0);
    if Side.Length < 0.01 then
      Exit;
    Side := Side.Normalize * (PlayerRadius - 1);
    for K := -1 to 1 do
      if FMap.World.WorldSegmentCollision(D3ToCge(Vector3(A.X, A.Y, Feet.Z + 30) + Side * K),
           D3ToCge(Vector3(B.X, B.Y, Feet.Z + 30) + Side * K)) then
        Exit(False);
  end;

  function InWay(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
  const
    Beside = 4;
  var
    P: TVector3;
    Best, Len: Single;
    I, J: Integer;
  begin
    Result := False;
    if not BodyBlocks(ME, Mon) or not BodyBox(ME, Mon, Lo, Hi) then
      Exit;
    P := CgeToD3(ME.Holder.Translation);
    Lo := Lo + P - Vector3(PlayerRadius, PlayerRadius, PlayerBodyHeight);
    Hi := Hi + P + Vector3(PlayerRadius, PlayerRadius, 0);
    if (Feet.Z <= Lo.Z) or (Feet.Z >= Hi.Z) or not Through(Feet, Goal) then
      Exit;
    Corners[0] := Vector3(Lo.X - Beside, Lo.Y - Beside, Feet.Z);
    Corners[1] := Vector3(Hi.X + Beside, Lo.Y - Beside, Feet.Z);
    Corners[2] := Vector3(Hi.X + Beside, Hi.Y + Beside, Feet.Z);
    Corners[3] := Vector3(Lo.X - Beside, Hi.Y + Beside, Feet.Z);
    { past one corner or two next to each other, the shortest clear way }
    Best := MaxSingle;
    for I := 0 to 3 do
      if WayClear(Feet, Corners[I]) then
        for J := 0 to 3 do
        begin
          if ((I + J) mod 2 = 0) and (I <> J) then
            Continue;
          Len := (Corners[I] - Feet).Length + (Corners[J] - Corners[I]).Length + (Goal - Corners[J]).Length;
          if (Len < Best) and WayClear(Corners[J], Goal) and ((I = J) or WayClear(Corners[I], Corners[J])) then
          begin
            Best := Len;
            if I = J then
              Way := [Feet, Corners[I], Goal]
            else
              Way := [Feet, Corners[I], Corners[J], Goal];
            Who := ME.Entity.Name;
            Result := True;
          end;
        end;
  end;

var
  Mon: TD3Monster;
  A: TD3Actor;
begin
  Way := nil;
  Who := '';
  for Mon in FMonsters do
    if InWay(Mon.Model, Mon) then
      Exit(True);
  for A in FActors do
    if (A.Monster = nil) and InWay(A.Model, nil) then
      Exit(True);
  Result := False;
end;

function TD3Game.BodyAt(const P: TVector3; const Margin: Single): Boolean;

  function Contains(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
  var
    Lo, Hi, D: TVector3;
    R: Single;
  begin
    Result := False;
    if not BodyBlocks(ME, Mon) or not BodyBox(ME, Mon, Lo, Hi) then
      Exit;
    D := P - CgeToD3(ME.Holder.Translation);
    R := PlayerRadius + Margin;
    Result := (D.X + R > Lo.X) and (D.X - R < Hi.X) and (D.Y + R > Lo.Y) and (D.Y - R < Hi.Y) and
      (D.Z + PlayerBodyHeight > Lo.Z) and (D.Z < Hi.Z);
  end;

var
  Mon: TD3Monster;
  A: TD3Actor;
begin
  for Mon in FMonsters do
    if Contains(Mon.Model, Mon) then
      Exit(True);
  for A in FActors do
    if (A.Monster = nil) and Contains(A.Model, nil) then
      Exit(True);
  Result := False;
end;

function TD3Game.BodyInPlayer(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
var
  Lo, Hi, P: TVector3;
begin
  Result := False;
  if not PlayerByPhysics or PlayerDead or not BodyBox(ME, Mon, Lo, Hi) then
    Exit;
  P := CgeToD3(PlayerFeet) - CgeToD3(ME.Holder.Translation);
  Result := (P.X + PlayerRadius > Lo.X) and (P.X - PlayerRadius < Hi.X) and
    (P.Y + PlayerRadius > Lo.Y) and (P.Y - PlayerRadius < Hi.Y) and
    (P.Z + PlayerBodyHeight > Lo.Z) and (P.Z < Hi.Z);
end;

function TD3Game.KeepOffPlayer(const ME: TD3ModelEntity; const Mon: TD3Monster;
  const From, NewPos: TVector3; const Around: Boolean; const Goal: TVector3): TVector3;
const
  Gap = 0.25;
var
  Lo, Hi, BodyLo, P, Delta, Kept: TVector3;
  Enter, Leave, T0, T1, Lost, Way, Side: Single;
  K, Axis, Other: Integer;

  function Inside(const V: TVector3): Boolean;
  var
    I: Integer;
  begin
    Result := True;
    for I := 0 to 2 do
      if (V.Data[I] <= Lo.Data[I] + 0.01) or (V.Data[I] >= Hi.Data[I] - 0.01) then
        Exit(False);
  end;

  { along the player's side, when no wall is there }
  function SideStep(const ASide: Single): Boolean;
  var
    Center, Reach: TVector3;
  begin
    Center := D3ToCge(Vector3(From.X, From.Y, From.Z + 36));
    Reach := TVector3.Zero;
    Reach.Data[Other] := ASide * (Way + PlayerRadius);
    Result := not MonsterSegmentCollision(Center, Center + D3ToCge(Reach));
    if Result then
      Kept.Data[Other] := From.Data[Other] + ASide * Way;
  end;

begin
  Result := NewPos;
  if not PlayerByPhysics or PlayerDead or not BodyBlocks(ME, Mon) then
    Exit;
  P := CgeToD3(PlayerFeet);
  Delta := NewPos - From;
  if (Abs(P.X - From.X) > Abs(Delta.X) + 200) or (Abs(P.Y - From.Y) > Abs(Delta.Y) + 200) or
     not BodyBox(ME, Mon, Lo, Hi) then
    Exit;
  { where its origin can't be: the player's box grown by its own }
  BodyLo := Lo;
  Lo := P - Vector3(PlayerRadius, PlayerRadius, 0) - Hi;
  Hi := P + Vector3(PlayerRadius, PlayerRadius, PlayerBodyHeight) - BodyLo;
  if Inside(From) then
  begin
    { out of the player, not further in }
    if Sqr(NewPos.X - P.X) + Sqr(NewPos.Y - P.Y) < Sqr(From.X - P.X) + Sqr(From.Y - P.Y) then
      Result := Vector3(From.X, From.Y, NewPos.Z);
    Exit;
  end;
  Enter := -1;
  Leave := 2;
  Axis := -1;
  for K := 0 to 2 do
    if Abs(Delta.Data[K]) < 1e-6 then
    begin
      if (From.Data[K] <= Lo.Data[K]) or (From.Data[K] >= Hi.Data[K]) then
        Exit;
    end else
    begin
      T0 := (Lo.Data[K] - From.Data[K]) / Delta.Data[K];
      T1 := (Hi.Data[K] - From.Data[K]) / Delta.Data[K];
      if T0 > T1 then
      begin
        Lost := T0;
        T0 := T1;
        T1 := Lost;
      end;
      if T0 > Enter then
      begin
        Enter := T0;
        Axis := K;
      end;
      Leave := Min(Leave, T1);
    end;
  { (a hair into it already counts as at its side) }
  if (Axis < 0) or (Enter >= Leave) or (Enter > 1) or (Leave <= 0) then
    Exit;
  { up to the player, the rest of the move along his side }
  if Delta.Data[Axis] > 0 then
    Result.Data[Axis] := Max(From.Data[Axis], Lo.Data[Axis] - Gap)
  else
    Result.Data[Axis] := Min(From.Data[Axis], Hi.Data[Axis] + Gap);
  if not Around or (Axis = 2) or Inside(Vector3(Goal.X, Goal.Y, From.Z)) then
    Exit;
  { a character walking somewhere goes around him }
  Other := 1 - Axis;
  Lost := Abs(NewPos.Data[Axis] - Result.Data[Axis]);
  if Abs(Delta.Data[Other]) > Lost then
    Exit;
  Way := Sqrt(Sqr(Delta.X) + Sqr(Delta.Y));
  if From.Data[Other] < P.Data[Other] then
    Side := -1
  else
    Side := 1;
  Kept := Result;
  if not SideStep(Side) then
    SideStep(-Side);
  Result := Kept;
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
