{ Doom 3 .proc files (dmap output, "mapProcFile003"): the render geometry
  of every area ("_area0", "_area1"...) and of brush entities (models named
  like the entity), the inter-area portals and the area BSP tree.
  Shadow models are skipped (Castle Game Engine computes its own). }
unit Doom3Proc;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors,
  Doom3Lexer;

type
  TD3ProcVertex = record
    Position: TVector3; { Doom 3 coordinates (Z up) }
    ST: TVector2;
    Normal: TVector3;
  end;

  TD3ProcSurface = class
    Material: String;
    Vertexes: array of TD3ProcVertex;
    Indexes: array of Int32;
    { vertex colors (one per vertex) or none: the .proc has none, Doom 3
      BFG's .bproc whatever its tools left there (its vertexColor stages are
      drawn with them), a func_beam's quad its shader parameters' color }
    Colors: array of TVector4;
  end;

  TD3ProcSurfaceList = specialize TObjectList<TD3ProcSurface>;

  TD3ProcModel = class
    Name: String;
    Surfaces: TD3ProcSurfaceList;
    constructor Create;
    destructor Destroy; override;
    { "_areaN" models: N, otherwise -1. }
    function AreaIndex: Integer;
    function TriangleCount: Integer;
  end;

  { A "shadowModel" of the .proc file: the shadow volume that dmap
    precomputed for a static light ("_prelight_<light name>"), from the
    surfaces the light reaches, clipped to the light's bounds. Closed:
    the sides, then the far caps (from NoCaps), then the near caps
    (from NoFrontCaps). }
  TD3ShadowModel = class
    Name: String;
    Positions: array of TVector3; { Doom 3 coordinates (Z up) }
    Indexes: array of Int32;
    NoCaps, NoFrontCaps: Integer;
  end;

  TD3Portal = record
    Points: array of TVector3;
    PositiveArea, NegativeArea: Integer;
  end;

  TD3ProcNode = record
    Plane: TVector4;
    { > 0 node index, 0 solid, < 0 area -1-child }
    Children: array [0..1] of Int32;
  end;

  TD3AreaList = array of Integer;

  TD3ProcFile = class
  strict private
    FModels: specialize TObjectList<TD3ProcModel>;
    FModelIndex: specialize TDictionary<String, TD3ProcModel>;
    FShadowModels: specialize TObjectList<TD3ShadowModel>;
    FShadowModelIndex: specialize TDictionary<String, TD3ShadowModel>;
    procedure ParseModel(const Lexer: TDoom3Lexer);
    procedure ParseShadowModel(const Lexer: TDoom3Lexer);
    procedure ParsePortals(const Lexer: TDoom3Lexer);
    procedure ParseNodes(const Lexer: TDoom3Lexer);
  public
    NumAreas: Integer;
    Portals: array of TD3Portal;
    Nodes: array of TD3ProcNode;
    constructor Create;
    destructor Destroy; override;
    function LoadFromText(const Text: String): Boolean;
    { Doom 3 BFG's binary version (generated/maps/<name>.bproc). }
    function LoadFromBinary(const Stream: TStream): Boolean;
    { Load maps/<name>.proc from the virtual file system. }
    function LoadFromVfs(const Path: String): Boolean;
    function ModelCount: Integer;
    function Model(const I: Integer): TD3ProcModel;
    function FindModel(const Name: String): TD3ProcModel;
    { A model without surfaces, added (Doom 3 BFG's binary .bproc leaves
      them out, the text .proc has them). }
    function AddEmptyModel(const Name: String): TD3ProcModel;
    function ShadowModelCount: Integer;
    { A shadow model by name (case-insensitive, like
      "_prelight_light_5625"), nil if none. }
    function FindShadowModel(const Name: String): TD3ShadowModel;
    { Area containing a point (Doom 3 coordinates), -1 in the void. }
    function PointInArea(const P: TVector3): Integer;
    { Areas touched by a box (Doom 3 coordinates), sorted: the box pushed
      down the BSP tree, like idRenderWorld links a light or an entity to
      the areas its bounds touch. }
    function BoxAreas(const BoxMin, BoxMax: TVector3): TD3AreaList;
  end;

implementation

uses
  CastleLog,
  Doom3Files, Doom3Bfg, Doom3Decls;

{ TD3ProcModel }

constructor TD3ProcModel.Create;
begin
  inherited Create;
  Surfaces := TD3ProcSurfaceList.Create(True);
end;

destructor TD3ProcModel.Destroy;
begin
  Surfaces.Free;
  inherited Destroy;
end;

function TD3ProcModel.AreaIndex: Integer;
begin
  if SameText(Copy(Name, 1, 5), '_area') then
    Result := StrToIntDef(Copy(Name, 6, MaxInt), -1)
  else
    Result := -1;
end;

function TD3ProcModel.TriangleCount: Integer;
var
  S: TD3ProcSurface;
begin
  Result := 0;
  for S in Surfaces do
    Inc(Result, Length(S.Indexes) div 3);
end;

{ TD3ProcFile }

constructor TD3ProcFile.Create;
begin
  inherited Create;
  FModels := specialize TObjectList<TD3ProcModel>.Create(True);
  FModelIndex := specialize TDictionary<String, TD3ProcModel>.Create;
  FShadowModels := specialize TObjectList<TD3ShadowModel>.Create(True);
  FShadowModelIndex := specialize TDictionary<String, TD3ShadowModel>.Create;
end;

destructor TD3ProcFile.Destroy;
begin
  FShadowModelIndex.Free;
  FShadowModels.Free;
  FModelIndex.Free;
  FModels.Free;
  inherited Destroy;
end;

procedure TD3ProcFile.ParseModel(const Lexer: TDoom3Lexer);
var
  M: TD3ProcModel;
  S: TD3ProcSurface;
  NumSurfaces, NumVerts, NumIndexes, I, J: Integer;
  F: array [0..7] of Single;
begin
  Lexer.Expect('{');
  M := TD3ProcModel.Create;
  M.Name := Lexer.NextStr;
  FModels.Add(M);
  FModelIndex.AddOrSetValue(LowerCase(M.Name), M);
  NumSurfaces := Lexer.ReadInt;
  for I := 0 to NumSurfaces - 1 do
  begin
    if not Lexer.Expect('{') then
      Break;
    S := TD3ProcSurface.Create;
    M.Surfaces.Add(S);
    S.Material := Lexer.NextStr;
    NumVerts := Lexer.ReadInt;
    NumIndexes := Lexer.ReadInt;
    SetLength(S.Vertexes, NumVerts);
    for J := 0 to NumVerts - 1 do
    begin
      Lexer.ReadVector(@F[0], 8);
      S.Vertexes[J].Position := Vector3(F[0], F[1], F[2]);
      S.Vertexes[J].ST := Vector2(F[3], F[4]);
      S.Vertexes[J].Normal := Vector3(F[5], F[6], F[7]);
    end;
    SetLength(S.Indexes, NumIndexes);
    for J := 0 to NumIndexes - 1 do
      S.Indexes[J] := Lexer.ReadInt;
    Lexer.Expect('}');
  end;
  Lexer.Expect('}');
end;

procedure TD3ProcFile.ParseShadowModel(const Lexer: TDoom3Lexer);
var
  M: TD3ShadowModel;
  NumVerts, NumIndexes, I: Integer;
begin
  Lexer.Expect('{');
  M := TD3ShadowModel.Create;
  M.Name := Lexer.NextStr;
  FShadowModels.Add(M);
  FShadowModelIndex.AddOrSetValue(LowerCase(M.Name), M);
  NumVerts := Lexer.ReadInt;
  M.NoCaps := Lexer.ReadInt;
  M.NoFrontCaps := Lexer.ReadInt;
  NumIndexes := Lexer.ReadInt;
  Lexer.ReadInt; { planeBits }
  SetLength(M.Positions, NumVerts);
  for I := 0 to NumVerts - 1 do
    Lexer.ReadVector(@M.Positions[I].X, 3);
  SetLength(M.Indexes, NumIndexes);
  for I := 0 to NumIndexes - 1 do
    M.Indexes[I] := Lexer.ReadInt;
  Lexer.Expect('}');
end;

function TD3ProcFile.ShadowModelCount: Integer;
begin
  Result := FShadowModels.Count;
end;

function TD3ProcFile.FindShadowModel(const Name: String): TD3ShadowModel;
begin
  if not FShadowModelIndex.TryGetValue(LowerCase(Name), Result) then
    Result := nil;
end;

procedure TD3ProcFile.ParsePortals(const Lexer: TDoom3Lexer);
var
  NumPortals, I, J, NumPoints: Integer;
begin
  Lexer.Expect('{');
  NumAreas := Lexer.ReadInt;
  NumPortals := Lexer.ReadInt;
  SetLength(Portals, NumPortals);
  for I := 0 to NumPortals - 1 do
  begin
    NumPoints := Lexer.ReadInt;
    Portals[I].PositiveArea := Lexer.ReadInt;
    Portals[I].NegativeArea := Lexer.ReadInt;
    SetLength(Portals[I].Points, NumPoints);
    for J := 0 to NumPoints - 1 do
      Lexer.ReadVector(@Portals[I].Points[J].X, 3);
  end;
  Lexer.Expect('}');
end;

procedure TD3ProcFile.ParseNodes(const Lexer: TDoom3Lexer);
var
  NumNodes, I: Integer;
begin
  Lexer.Expect('{');
  NumNodes := Lexer.ReadInt;
  SetLength(Nodes, NumNodes);
  for I := 0 to NumNodes - 1 do
  begin
    Lexer.ReadVector(@Nodes[I].Plane.X, 4);
    Nodes[I].Children[0] := Lexer.ReadInt;
    Nodes[I].Children[1] := Lexer.ReadInt;
  end;
  Lexer.Expect('}');
end;

function TD3ProcFile.LoadFromText(const Text: String): Boolean;
var
  Lexer: TDoom3Lexer;
  Tok: String;
begin
  Lexer := TDoom3Lexer.Create(Text);
  try
    Tok := Lexer.NextStr;
    if not SameText(Tok, 'mapProcFile003') then
    begin
      WritelnWarning('Doom3Proc', 'Not a Doom 3 .proc file (header "%s")', [Tok]);
      Exit(False);
    end;
    while Lexer.Next(Tok) do
    begin
      if SameText(Tok, 'model') then
        ParseModel(Lexer)
      else
      if SameText(Tok, 'interAreaPortals') then
        ParsePortals(Lexer)
      else
      if SameText(Tok, 'nodes') then
        ParseNodes(Lexer)
      else
      if SameText(Tok, 'shadowModel') then
        ParseShadowModel(Lexer)
      else
      if Lexer.Check('{') then
        Lexer.SkipBracedSection { anything else }
      else
      if Tok = '{' then
        Lexer.SkipBracedSection;
    end;
    { maps without portals have one area }
    if NumAreas = 0 then
      for Tok in FModelIndex.Keys do
        if Copy(Tok, 1, 5) = '_area' then
          Inc(NumAreas);
    Result := True;
  finally
    Lexer.Free;
  end;
end;

{ A .bproc: the magic, the number of entries, the map's name and time,
  then entries of a type name and their data: render models ("model" and
  "shadowModel" alike; the shadow volumes are the ones with shadow
  vertexes), "interAreaPortals", "nodes". }
function TD3ProcFile.LoadFromBinary(const Stream: TStream): Boolean;
var
  R: TBfgReader;
  Brm: TBfgModel;
  M: TD3ProcModel;
  S: TD3ProcSurface;
  SM: TD3ShadowModel;
  Kind, ModelName, Key: String;
  NumEntries, E, I, J, K, N: Integer;
begin
  Result := False;
  R := TBfgReader.Create(Stream, False);
  try
    try
      if R.BigUInt <> BfgProcMagic then
      begin
        WritelnWarning('Doom3Proc', 'Not a Doom 3 BFG .bproc file');
        Exit;
      end;
      NumEntries := R.BigInt;
      R.Str; { the map's name }
      R.BigInt64; { its time }
      for E := 0 to NumEntries - 1 do
      begin
        Kind := LowerCase(R.Str);
        if (Kind = 'model') or (Kind = 'shadowmodel') then
        begin
          ModelName := R.Str;
          if not BfgReadModel(R, Brm) then
          begin
            WritelnWarning('Doom3Proc', 'Bad model "%s" in a .bproc file', [ModelName]);
            Exit;
          end;
          if (Length(Brm.Surfaces) > 0) and (Length(Brm.Surfaces[0].ShadowVerts) > 0) then
          begin
            SM := TD3ShadowModel.Create;
            SM.Name := ModelName;
            FShadowModels.Add(SM);
            FShadowModelIndex.AddOrSetValue(LowerCase(SM.Name), SM);
            SM.NoCaps := Brm.Surfaces[0].NoCaps;
            SM.NoFrontCaps := Brm.Surfaces[0].NoFrontCaps;
            N := Length(Brm.Surfaces[0].ShadowVerts);
            SetLength(SM.Positions, N);
            for J := 0 to N - 1 do
              SM.Positions[J] := Brm.Surfaces[0].ShadowVerts[J];
            N := Length(Brm.Surfaces[0].Indexes);
            SetLength(SM.Indexes, N);
            for J := 0 to N - 1 do
              SM.Indexes[J] := Brm.Surfaces[0].Indexes[J];
            Continue;
          end;
          M := nil;
          for I := 0 to High(Brm.Surfaces) do
          begin
            if TwoSidedMaterial(Brm.Surfaces[I].Material) then
              DropBackSides(Brm.Surfaces[I]);
            N := Length(Brm.Surfaces[I].Verts);
            if (N = 0) or (Length(Brm.Surfaces[I].Indexes) = 0) then
              Continue;
            if M = nil then
            begin
              M := TD3ProcModel.Create;
              M.Name := ModelName;
              FModels.Add(M);
              FModelIndex.AddOrSetValue(LowerCase(M.Name), M);
            end;
            S := TD3ProcSurface.Create;
            M.Surfaces.Add(S);
            S.Material := Brm.Surfaces[I].Material;
            SetLength(S.Vertexes, N);
            for J := 0 to N - 1 do
            begin
              S.Vertexes[J].Position := Brm.Surfaces[I].Verts[J].Position;
              S.Vertexes[J].ST := Brm.Surfaces[I].Verts[J].ST;
              S.Vertexes[J].Normal := Brm.Surfaces[I].Verts[J].Normal;
            end;
            { the vertex colors of the file: what was in the map compiler's
              memory, but Doom 3 BFG draws "vertexColor" stages with them }
            SetLength(S.Colors, Length(S.Vertexes));
            for J := 0 to High(S.Vertexes) do
              S.Colors[J] := Vector4(Brm.Surfaces[I].Verts[J].Color[0] / 255, Brm.Surfaces[I].Verts[J].Color[1] / 255,
                Brm.Surfaces[I].Verts[J].Color[2] / 255, Brm.Surfaces[I].Verts[J].Color[3] / 255);
            N := Length(Brm.Surfaces[I].Indexes);
            SetLength(S.Indexes, N);
            for J := 0 to N - 1 do
              S.Indexes[J] := Brm.Surfaces[I].Indexes[J];
          end;
          { an area without surfaces is still an area }
          if (M = nil) and (LowerCase(Copy(ModelName, 1, 5)) = '_area') then
          begin
            M := TD3ProcModel.Create;
            M.Name := ModelName;
            FModels.Add(M);
            FModelIndex.AddOrSetValue(LowerCase(M.Name), M);
          end;
        end else
        if Kind = 'interareaportals' then
        begin
          NumAreas := R.BigInt;
          N := R.BigInt;
          SetLength(Portals, N);
          for I := 0 to N - 1 do
          begin
            K := R.BigInt;
            Portals[I].PositiveArea := R.BigInt;
            Portals[I].NegativeArea := R.BigInt;
            SetLength(Portals[I].Points, K);
            for J := 0 to K - 1 do
              Portals[I].Points[J] := R.BigVec3;
          end;
        end else
        if Kind = 'nodes' then
        begin
          N := R.BigInt;
          SetLength(Nodes, N);
          for I := 0 to N - 1 do
          begin
            Nodes[I].Plane.X := R.BigFloat;
            Nodes[I].Plane.Y := R.BigFloat;
            Nodes[I].Plane.Z := R.BigFloat;
            Nodes[I].Plane.W := R.BigFloat;
            Nodes[I].Children[0] := R.BigInt;
            Nodes[I].Children[1] := R.BigInt;
          end;
        end else
        begin
          WritelnWarning('Doom3Proc', 'Unknown entry "%s" in a .bproc file', [Kind]);
          Exit;
        end;
      end;
      if NumAreas = 0 then
        for Key in FModelIndex.Keys do
          if Copy(Key, 1, 5) = '_area' then
            Inc(NumAreas);
      Result := True;
    except
      on Err: Exception do
        WritelnWarning('Doom3Proc', 'Cannot read the .bproc file: %s', [Err.Message]);
    end;
  finally
    R.Free;
  end;
end;

function TD3ProcFile.LoadFromVfs(const Path: String): Boolean;
var
  Text: String;
  Stream: TStream;
begin
  Text := D3Fs.ReadText(Path);
  if Text = '' then
  begin
    { Doom 3 BFG: only the binary version }
    Stream := D3Fs.OpenGenerated(Path);
    if Stream = nil then
      Exit(False);
    try
      Result := LoadFromBinary(Stream);
    finally
      Stream.Free;
    end;
    if Result then
      WritelnLog('Doom3Proc', '"%s" (binary): %d models, %d shadow models, %d areas, %d portals, %d nodes',
        [Path, FModels.Count, FShadowModels.Count, NumAreas, Length(Portals), Length(Nodes)]);
    Exit;
  end;
  Result := LoadFromText(Text);
  if Result then
    WritelnLog('Doom3Proc', '"%s": %d models, %d areas, %d portals, %d nodes',
      [Path, FModels.Count, NumAreas, Length(Portals), Length(Nodes)]);
end;

function TD3ProcFile.ModelCount: Integer;
begin
  Result := FModels.Count;
end;

function TD3ProcFile.Model(const I: Integer): TD3ProcModel;
begin
  Result := FModels[I];
end;

function TD3ProcFile.AddEmptyModel(const Name: String): TD3ProcModel;
begin
  Result := TD3ProcModel.Create;
  Result.Name := Name;
  FModels.Add(Result);
  FModelIndex.AddOrSetValue(LowerCase(Name), Result);
end;

function TD3ProcFile.FindModel(const Name: String): TD3ProcModel;
begin
  if not FModelIndex.TryGetValue(LowerCase(Name), Result) then
    Result := nil;
end;

function TD3ProcFile.BoxAreas(const BoxMin, BoxMax: TVector3): TD3AreaList;
var
  Found: array of Boolean;
  Stack: array of Integer;
  Center, Half: TVector3;
  N, Child, Side, I, Steps: Integer;
  D, R: Single;
  Plane: TVector4;
begin
  Result := nil;
  if NumAreas <= 0 then
    Exit;
  if Length(Nodes) = 0 then
  begin
    { no BSP: a single area }
    SetLength(Result, 1);
    Result[0] := 0;
    Exit;
  end;
  SetLength(Found, NumAreas);
  Center := (BoxMin + BoxMax) * 0.5;
  Half := (BoxMax - BoxMin) * 0.5;
  Stack := [0];
  Steps := 0;
  while (Length(Stack) > 0) and (Steps < 1000000) do
  begin
    Inc(Steps);
    N := Stack[High(Stack)];
    SetLength(Stack, Length(Stack) - 1);
    Plane := Nodes[N].Plane;
    D := Plane.X * Center.X + Plane.Y * Center.Y + Plane.Z * Center.Z + Plane.W;
    R := Abs(Plane.X) * Half.X + Abs(Plane.Y) * Half.Y + Abs(Plane.Z) * Half.Z;
    for Side := 0 to 1 do
    begin
      { child 0 is in front (D > 0, see PointInArea) }
      if (Side = 0) and (D <= -R) then
        Continue;
      if (Side = 1) and (D > R) then
        Continue;
      Child := Nodes[N].Children[Side];
      if Child = 0 then
        Continue; // solid
      if Child < 0 then
      begin
        if -1 - Child < NumAreas then
          Found[-1 - Child] := True;
      end else
      if Child < Length(Nodes) then
        Stack := Concat(Stack, [Child]);
    end;
  end;
  for I := 0 to NumAreas - 1 do
    if Found[I] then
      Result := Concat(Result, [I]);
end;

function TD3ProcFile.PointInArea(const P: TVector3): Integer;
var
  N, Child, Guard: Integer;
  D: Single;
begin
  if Length(Nodes) = 0 then
    Exit(0);
  N := 0;
  Guard := 0;
  while Guard < 100000 do
  begin
    Inc(Guard);
    D := Nodes[N].Plane.X * P.X + Nodes[N].Plane.Y * P.Y + Nodes[N].Plane.Z * P.Z + Nodes[N].Plane.W;
    if D > 0 then
      Child := Nodes[N].Children[0]
    else
      Child := Nodes[N].Children[1];
    if Child = 0 then
      Exit(-1);
    if Child < 0 then
      Exit(-1 - Child);
    if Child >= Length(Nodes) then
      Exit(-1);
    N := Child;
  end;
  Result := -1;
end;

end.
