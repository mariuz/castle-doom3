// Doom 3 light volumes as Castle Game Engine light shader effects.
//
// Doom 3 doesn't attenuate lights by distance. A light is a volume: a box
// (point lights, light_radius) or a frustum (projected lights, light_target
// / light_up / light_right / light_start / light_end). Every lit point is
// mapped into the light's texture space (s, t, q): Doom 3 samples the
// projection image (the light shader's stage map, e.g. lights/round.tga) at
// (s, t) and the falloff image (lightFalloffImage) at (q, 0.5); nothing
// outside 0..1 is lit (R_DeriveLightData's lightProject).
//
// Each X3D light gets an Effect plugging PLUG_light_scale. It needs the
// fragment's world position: castle_vertex_eye (the Phong shader's varying)
// through position_eye_to_world_space (CGE's EyeWorldSpace shader library).
// Shader libraries are enabled by appearance / group effects only, so every
// scene the map builds adds LightLibraryEffect to its root (AddLightLibrary).
//
// The light matrix maps CGE world coordinates to (s * w, t * w, q, w);
// point lights have w = 1, projected lights divide by depth.
//
// The images are measured at load (LightProfile): the projection image's
// brightness from its center to its edge (9 samples, averaged over the 4
// axes) and how square it is (the norm measuring the distance from the
// center), the falloff image's brightness along q (9 samples). The shader
// interpolates them (per-light mat3 uniforms).
//
// Exact light images (LightImagesAvailable, CGE change AI): the projection
// images of a map's lights are tiles of one atlas texture, a field of the
// effect all lights share (SharedUniforms: the texture is bound for every
// shape, the programs are shared by code across map loads); each light's
// tile is a per-light uniform (d3_light_tile_<N>, zero: the profile). The
// image's colors scale the light's color (the light_color_scale plug), so
// grates, fan blades and colored patterns show; the falloff stays measured.
unit Doom3LightEffects;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  CastleVectors, X3DNodes, X3DFields, CastleRenderOptions;

{ Texture space of a point light: a box of half sizes Radius around Origin
  rotated by Rot (Doom 3 coordinates). }
function PointLightMatrix(const Origin: TVector3; const Rot: TMatrix3;
  const Radius: TVector3): TMatrix4;

{ Texture space of a projected light: a pyramid from Origin towards Target,
  Right and Up being half its width and height at Target (local Doom 3
  vectors, rotated by Rot); falloff from Start to End along the target. }
function ProjectedLightMatrix(const Origin: TVector3; const Rot: TMatrix3;
  const Target, Up, Right, Start, End_: TVector3; const HasStartEnd: Boolean): TMatrix4;

{ Doom 3 texture space (s, t, q) of a CGE world point, -1 values when the
  projective w is not positive. }
function LightTexCoord(const M: TMatrix4; const WorldCge: TVector3): TVector3;

type
  { Analytic stand-ins for Doom 3's light projection images: textures
    referenced only by light effects are not bound by CGE's renderer, so
    the shape is chosen from the image's name. }
  TD3LightShape = (lsRound, lsSquare, lsFull);

{ The shape for a projection image name ('' = Doom 3's default). }
function ProjectionShape(const ImageName: String): TD3LightShape;

type
  TD3LightProfileSamples = array [0..8] of Single;

  { A light's projection and falloff images as the shader uses them. }
  TD3LightProfile = record
    { the projection image's brightness at distance i / 8 from its center
      (1 = the edge), the average of the 4 axes }
    Projection: TD3LightProfileSamples;
    { the distance from the center is (|x|^Norm + |y|^Norm)^(1 / Norm):
      2 for round images, more for square ones (over 15: max(|x|, |y|)) }
    Norm: Single;
    { the falloff image's brightness at q = i / 8 }
    Falloff: TD3LightProfileSamples;
  end;

{ The profile of a light's projection image and falloff image (image
  programs, '' = none; Doom 3's _noFalloff is 1 everywhere). Images that
  don't load get the analytic stand-ins of ProjectionShape and Doom 3's
  default falloff curves. Cached. }
function LightProfile(const ProjectionImage, FalloffImage: String;
  const Projected: Boolean): TD3LightProfile;

{ The profile's value at X (0..1), linear between the samples. }
function ProfileAt(const Samples: TD3LightProfileSamples; const X: Single): Single;

{ The hue of a light's projection image, which the analytic shapes lose
  (lights/hellgate1 is red, lights/vivlight cyan): the image's colors summed
  over the sum of each pixel's brightest channel, so a white or gray image
  gives (1, 1, 1) and the brightest channel stays near 1. (1, 1, 1) when the
  image is missing. Cached by name. }
function ProjectionTint(const ImageName: String): TVector3;

{ The Effect for light number Index (names its uniform uniquely). The
  falloff along the light's depth follows Doom 3's default falloff images
  for point lights (a box fading at both ends) and projected lights
  (fading towards light_end). }
function CreateLightEffect(const Index: Integer; const M: TMatrix4;
  const Profile: TD3LightProfile; const NoSpecular: Boolean = False): TEffectNode;

type
  { One shared Effect per light shape and kind (point / projected), for a
    map's lights (all in one scene). }
  TD3SharedLightEffects = array [TD3LightShape, Boolean] of TEffectNode;

{ Give Light its light volume: with SharedLightEffectsAvailable, the
  shared Effect for its shape and kind (created in Shared on first use)
  and its matrix as the light's own custom field (a per-light uniform,
  CGE change K): lights of the same kind then share shader programs.
  Otherwise its own Effect (CreateLightEffect, Index names the uniform). }
procedure SetLightVolume(const Light: TAbstractLightNode; var Shared: TD3SharedLightEffects;
  const Index: Integer; const M: TMatrix4; const Profile: TD3LightProfile;
  const NoSpecular: Boolean = False; const Origin: Boolean = False);
{ Lights can be without highlights (Doom 3's "nospecular" key): this CGE
  has the light_specular_scale plug (CGE change AF, doom3-port). }
function LightSpecularScaleAvailable: Boolean;

{ The specular scale of a light of the shared effect (False: it has none). }
function SetLightSpecularScale(const Light: TAbstractLightNode; const Scale: Single): Boolean;

{ Move a light's volume (SetLightVolume's matrix) when the light moves. }
procedure SetLightVolumeMatrix(const Light: TAbstractLightNode; const M: TMatrix4);

{ CGE passes light nodes' custom fields to their effects as per-light
  uniforms (light nodes have interface declarations). }
function SharedLightEffectsAvailable: Boolean;

{ The light's strength (0..1) at a CGE world point: the same volume, shape
  and falloff as the shader (for picking the shadow casting light). }
function LightVolumeStrength(const M: TMatrix4; const Profile: TD3LightProfile;
  const WorldCge: TVector3): Single;

{ This CGE sets the uniforms and textures of lights' effects with
  SharedUniforms per shape (CGE change AI, doom3-port): the lights'
  projection images can be one atlas texture of the shared light effect. }
function LightImagesAvailable: Boolean;

{ The light image atlas of the map being built: LightAtlasClear before its
  lights (decides whether the atlas is used: LightImages, the CGE, shared
  light effects), LightAtlasAdd for each light's projection image, then
  LightAtlasBuild once (loads them, makes the texture of the effects).
  LightAtlasTile is an image's tile (x, y, width, height in the atlas;
  zero when it has none), for the light's d3_light_tile_ (SetLightTile). }
procedure LightAtlasClear;
procedure LightAtlasAdd(const ImageName: String);
{ the images added so far (before LightAtlasBuild) }
function LightAtlasNames: Integer;
procedure LightAtlasBuild;
function LightAtlasTile(const ImageName: String): TVector4;
{ the atlas is used for this map (LightAtlasClear decided) }
function LightAtlasOn: Boolean;
{ Set a light's tile (False: it has no such uniform). }
function SetLightTile(const Light: TAbstractLightNode; const Tile: TVector4): Boolean;
{ The light's falloff image tile (zero: the measured falloff profile). }
function SetLightFalloffTile(const Light: TAbstractLightNode; const Tile: TVector4): Boolean;
{ The texture matrix of the light's projection image (the light stage's
  scroll, scale, rotate...: TD3Material.TexMatrix, for CGE's texture
  coordinates); ZeroClamp: black outside the image (the stage's
  zeroClamp), else its edge. }
function SetLightTexMatrix(const Light: TAbstractLightNode; const M: TMatrix4;
  const ZeroClamp: Boolean = False): Boolean;
{ The light shader's second stage: its tile (zero: none), texture matrix,
  and how much of the light each stage is (W1 + W2 = 1 where the light's
  color isn't 0: the light's color is the sum of the stages' colors). }
function SetLightStage2(const Light: TAbstractLightNode; const Tile: TVector4;
  const M: TMatrix4; const ZeroClamp: Boolean): Boolean;
function SetLightStageWeights(const Light: TAbstractLightNode; const W1, W2: TVector3): Boolean;

{ An Effect enabling CGE's EyeWorldSpace shader library for a group. }
function LightLibraryEffect: TEffectNode;

{ Add LightLibraryEffect to a root node (every scene lit by map lights). }
procedure AddLightLibrary(const Root: TAbstractGroupingNode);

var
  { Set False to use plain spherical lights (no effects). }
  LightVolumes: Boolean = True;
  { Set False to give every light its own Effect even when CGE could share
    them (r_sharedLightEffects 0). }
  SharedLightEffects: Boolean = True;
  { The lights' projection images as they are (the atlas) when CGE can;
    False: their measured profiles (r_lightImages 0, env CD3_LIGHT_IMAGES=0
    for the next map). }
  LightImages: Boolean = True;
  { The atlas of the last LightAtlasBuild: images in it, its size, the
    tiles' size, the images that didn't load }
  LightAtlasCount, LightAtlasWidth, LightAtlasHeight, LightAtlasTileSize,
    LightAtlasMissing: Integer;

implementation

uses
  Math, Generics.Collections, Classes,
  CastleImages, CastleLog,
  Doom3MapFile, Doom3Images;

var
  TintCache: specialize TDictionary<String, TVector3>;
  ProfileCache: specialize TDictionary<String, TD3LightProfile>;

function SmoothStep(const E0, E1, X: Single): Single; forward;

function ProfileAt(const Samples: TD3LightProfileSamples; const X: Single): Single;
var
  T: Single;
  I: Integer;
begin
  T := EnsureRange(X, 0, 1) * 8;
  I := Min(7, Trunc(T));
  Result := Samples[I] + (Samples[I + 1] - Samples[I]) * (T - I);
end;

{ The brightest channel of the pixel nearest to (S, T), clamped to the image. }
function ImageValue(const Img: TCastleImage; const S, T: Single): Single;
var
  C: TVector4;
begin
  C := Img.Colors[
    EnsureRange(Round(S * (Img.Width - 1)), 0, Img.Width - 1),
    EnsureRange(Round(T * (Img.Height - 1)), 0, Img.Height - 1), 0];
  Result := Max(C.X, Max(C.Y, C.Z));
end;

function LoadProfileImage(const Name: String): TCastleImage;
begin
  try
    Result := EvaluateImageProgram(Name, ikColor);
  except
    Result := nil;
  end;
end;

function LightProfile(const ProjectionImage, FalloffImage: String;
  const Projected: Boolean): TD3LightProfile;
const
  Norms: array [0..7] of Single = (1, 1.5, 2, 3, 4, 6, 8, 100);
var
  Key, Fall: String;
  Img: TCastleImage;
  I, J, Best: Integer;
  D, H, Err, BestErr, Predicted, Diag: Single;
begin
  Key := LowerCase(Trim(ProjectionImage)) + '|' + LowerCase(Trim(FalloffImage)) + '|' +
    BoolToStr(Projected, '1', '0');
  if ProfileCache = nil then
    ProfileCache := specialize TDictionary<String, TD3LightProfile>.Create;
  if ProfileCache.TryGetValue(Key, Result) then
    Exit;

  { the projection }
  Img := nil;
  if Trim(ProjectionImage) <> '' then
    Img := LoadProfileImage(LowerCase(Trim(ProjectionImage)));
  if Img <> nil then
  try
    for I := 0 to 8 do
    begin
      H := I / 16;
      Result.Projection[I] := (ImageValue(Img, 0.5 - H, 0.5) + ImageValue(Img, 0.5 + H, 0.5) +
        ImageValue(Img, 0.5, 0.5 - H) + ImageValue(Img, 0.5, 0.5 + H)) / 4;
    end;
    { the norm whose distances predict the diagonals best }
    Best := 2;
    BestErr := MaxSingle;
    for J := 0 to High(Norms) do
    begin
      Err := 0;
      for I := 1 to 6 do
      begin
        D := I / 8; // along each axis
        H := D / 2;
        Diag := (ImageValue(Img, 0.5 - H, 0.5 - H) + ImageValue(Img, 0.5 + H, 0.5 - H) +
          ImageValue(Img, 0.5 - H, 0.5 + H) + ImageValue(Img, 0.5 + H, 0.5 + H)) / 4;
        if Norms[J] > 15 then
          Predicted := ProfileAt(Result.Projection, D)
        else
          Predicted := ProfileAt(Result.Projection, D * Power(2, 1 / Norms[J]));
        Err := Err + Sqr(Predicted - Diag);
      end;
      if Err < BestErr then
      begin
        BestErr := Err;
        Best := J;
      end;
    end;
    Result.Norm := Norms[Best];
  finally
    Img.Free;
  end else
  begin
    { no image: the analytic stand-ins }
    for I := 0 to 8 do
      if ProjectionShape(ProjectionImage) = lsFull then
        Result.Projection[I] := 1
      else
        Result.Projection[I] := 1 - SmoothStep(0, 1, I / 8);
    if ProjectionShape(ProjectionImage) = lsSquare then
      Result.Norm := 100
    else
      Result.Norm := 2;
  end;

  { the falloff }
  Fall := LowerCase(Trim(FalloffImage));
  Img := nil;
  if (Fall <> '') and (Fall <> '_nofalloff') then
    Img := LoadProfileImage(Fall);
  if Img <> nil then
  try
    for I := 0 to 8 do
      Result.Falloff[I] := ImageValue(Img, I / 8, 0.5);
  finally
    Img.Free;
  end else
  if Fall = '_nofalloff' then
  begin
    for I := 0 to 8 do
      Result.Falloff[I] := 1;
  end else
    for I := 0 to 8 do
      if Projected then
        Result.Falloff[I] := (1 - SmoothStep(0.85, 1, I / 8)) * SmoothStep(0, 0.05, I / 8)
      else
        Result.Falloff[I] := 1 - SmoothStep(0.3, 1, Abs(I / 8 * 2 - 1));

  ProfileCache.AddOrSetValue(Key, Result);
end;

function ProjectionTint(const ImageName: String): TVector3;
var
  Key: String;
  Img: TCastleImage;
  X, Y, StepX, StepY: Integer;
  C: TVector4;
  SumR, SumG, SumB, SumMax, M: Double;
begin
  Result := Vector3(1, 1, 1);
  Key := LowerCase(Trim(ImageName));
  if Key = '' then
    Exit;
  if TintCache = nil then
    TintCache := specialize TDictionary<String, TVector3>.Create;
  if TintCache.TryGetValue(Key, Result) then
    Exit;
  Result := Vector3(1, 1, 1);
  try
    Img := EvaluateImageProgram(Key, ikColor);
  except
    Img := nil;
  end;
  if Img <> nil then
  try
    SumR := 0;
    SumG := 0;
    SumB := 0;
    SumMax := 0;
    { 64 x 64 samples are plenty for a hue }
    StepX := Max(1, Img.Width div 64);
    StepY := Max(1, Img.Height div 64);
    Y := 0;
    while Y < Img.Height do
    begin
      X := 0;
      while X < Img.Width do
      begin
        C := Img.Colors[X, Y, 0];
        M := Max(C.X, Max(C.Y, C.Z));
        SumR := SumR + C.X;
        SumG := SumG + C.Y;
        SumB := SumB + C.Z;
        SumMax := SumMax + M;
        Inc(X, StepX);
      end;
      Inc(Y, StepY);
    end;
    if SumMax > 0 then
      Result := Vector3(SumR / SumMax, SumG / SumMax, SumB / SumMax);
  finally
    Img.Free;
  end;
  TintCache.AddOrSetValue(Key, Result);
end;

{ Set row R of M to (A, B, C, D): M * v = sum over rows. CGE's TMatrix4 is
  column-major, Data[Column, Row]. }
procedure SetRow(var M: TMatrix4; const R: Integer; const A, B, C, D: Single);
begin
  M.Data[0, R] := A;
  M.Data[1, R] := B;
  M.Data[2, R] := C;
  M.Data[3, R] := D;
end;

{ Row computing dot(P - Origin, V) * Scale + Add for a CGE world point,
  where P = CgeToD3(world) = (x, -z, y), so dot(P, V) = x V.x + y V.z - z V.y. }
procedure SetDotRow(var M: TMatrix4; const R: Integer; const V, Origin: TVector3;
  const Scale, Add: Single);
begin
  SetRow(M, R, V.X * Scale, V.Z * Scale, -V.Y * Scale,
    -TVector3.DotProduct(Origin, V) * Scale + Add);
end;

function Axis(const Rot: TMatrix3; const I: Integer): TVector3;
begin
  Result := Vector3(Rot.Data[I, 0], Rot.Data[I, 1], Rot.Data[I, 2]);
end;

function RotateLocal(const Rot: TMatrix3; const V: TVector3): TVector3;
begin
  { idMat3 rows are the rotated axes: local (x, y, z) -> x row0 + y row1 + z row2 }
  Result := Axis(Rot, 0) * V.X + Axis(Rot, 1) * V.Y + Axis(Rot, 2) * V.Z;
end;

function PointLightMatrix(const Origin: TVector3; const Rot: TMatrix3;
  const Radius: TVector3): TMatrix4;
begin
  Result := TMatrix4.Zero;
  SetDotRow(Result, 0, Axis(Rot, 0), Origin, 0.5 / Max(1, Radius.X), 0.5);
  SetDotRow(Result, 1, Axis(Rot, 1), Origin, 0.5 / Max(1, Radius.Y), 0.5);
  SetDotRow(Result, 2, Axis(Rot, 2), Origin, 0.5 / Max(1, Radius.Z), 0.5);
  SetRow(Result, 3, 0, 0, 0, 1);
end;

function LightCenterTarget: Boolean;
begin
  Result := GetEnvironmentVariable('CD3_LIGHT_CENTER_TARGET') <> '0';
end;

function ProjectedLightMatrix(const Origin: TVector3; const Rot: TMatrix3;
  const Target, Up, Right, Start, End_: TVector3; const HasStartEnd: Boolean): TMatrix4;
var
  T, U, R, TN: TVector3;
  TT, UU, RR, S0, E0, OfsS, OfsT: Single;
begin
  T := RotateLocal(Rot, Target);
  U := RotateLocal(Rot, Up);
  R := RotateLocal(Rot, Right);
  TT := Max(1e-6, T.LengthSqr);
  UU := Max(1e-6, U.LengthSqr);
  RR := Max(1e-6, R.LengthSqr);
  Result := TMatrix4.Zero;
  { w = q = depth along the target, 1 at the target }
  SetDotRow(Result, 3, T, Origin, 1 / TT, 0);
  { s * w = 0.5 w + 0.5 (p . R) / |R|^2, t likewise with Up; then, like
    Doom 3's R_SetLightProject and Doom 3 BFG's
    R_ComputeSpotLightProjectionMatrix, shifted so the target is at the
    image's center: a right or up vector leaning along the target moved
    the image (commoutside's fan light_3966, up 140 -4 0 against target
    0 -332 0: 3.4% of its width; env CD3_LIGHT_CENTER_TARGET=0) }
  OfsS := 0;
  OfsT := 0;
  if LightCenterTarget then
  begin
    OfsS := 0.5 * TVector3.DotProduct(T, R) / RR;
    OfsT := 0.5 * TVector3.DotProduct(T, U) / UU;
  end;
  SetDotRow(Result, 0, T / TT * (0.5 - OfsS) + R / RR * 0.5, Origin, 1, 0);
  SetDotRow(Result, 1, T / TT * (0.5 - OfsT) + U / UU * 0.5, Origin, 1, 0);
  { falloff from start to end along the target }
  if HasStartEnd then
  begin
    TN := T / Sqrt(TT);
    S0 := TVector3.DotProduct(RotateLocal(Rot, Start), TN);
    E0 := TVector3.DotProduct(RotateLocal(Rot, End_), TN);
    if Abs(E0 - S0) < 1 then
      E0 := S0 + 1;
    SetDotRow(Result, 2, TN, Origin, 1 / (E0 - S0), -S0 / (E0 - S0));
  end else
    SetDotRow(Result, 2, T, Origin, 1 / TT, 0);
end;

function LightTexCoord(const M: TMatrix4; const WorldCge: TVector3): TVector3;
var
  P: TVector4;
begin
  P := M * Vector4(WorldCge, 1);
  if P.W <= 0 then
    Exit(Vector3(-1, -1, -1));
  Result := Vector3(P.X / P.W, P.Y / P.W, P.Z);
end;

function ProjectionShape(const ImageName: String): TD3LightShape;
var
  L: String;
begin
  L := LowerCase(ImageName);
  if L = '' then
    Result := lsRound
  else
  if Pos('square', L) > 0 then
    Result := lsSquare
  else
  if (Pos('bright', L) > 0) or (Pos('white', L) > 0) or (Pos('nofalloff', L) > 0) then
    Result := lsFull
  else
    Result := lsRound;
end;

function GlslFloat(const F: Single): String;
begin
  Result := FormatFloat('0.0#####', F, DefaultFormatSettings);
end;

{ The samples as a GLSL mat3 constructor (column i holds samples 3i..3i+2). }
function GlslMat3(const Samples: TD3LightProfileSamples): String;
var
  I: Integer;
begin
  Result := 'mat3(';
  for I := 0 to 8 do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + GlslFloat(Samples[I]);
  end;
  Result := Result + ')';
end;

function ProfileMatrix(const Samples: TD3LightProfileSamples): TMatrix3;
var
  I: Integer;
begin
  for I := 0 to 8 do
    Result.Data[I div 3, I mod 3] := Samples[I];
end;

{ The light volume's code. N is the light's uniform name suffix: its index,
  or "<Light>" (CGE puts the light number there) for the shared effect,
  whose profile comes from the per-light uniforms d3_light_proj_<N>,
  d3_light_fall_<N> (mat3: 9 samples) and d3_light_norm_<N>; so all lights
  share one code and a shape's shader program depends on how many lights
  reach it, not on their kinds in each slot (in game/caverns1 that was 600
  programs for the first view and 200 to 500 more after most loads of a
  save, when other lights were on). Without Uniforms the profile is in the
  code (an effect per light). }
function SetLightSpecularScale(const Light: TAbstractLightNode; const Scale: Single): Boolean;
var
  F: TX3DField;
begin
  F := Light.Field('d3_light_spec_');
  Result := F is TSFFloat;
  if Result then
    TSFFloat(F).Send(Scale);
end;

function LightSpecularScaleAvailable: Boolean;
begin
  Result := {$if declared(LightSpecularScalePlug)} True {$else} False {$endif};
end;

function LightImagesAvailable: Boolean;
begin
  Result := {$if declared(LightEffectsSharedUniforms)} True {$else} False {$endif};
end;

var
  { the atlas: decided by LightAtlasClear, built by LightAtlasBuild }
  FAtlasOn: Boolean;
  FAtlasNames: TStringList;
  FAtlasTiles: array of TVector4;
  FAtlasImage: TCastleImage;
  FAtlasGeneration: Integer;
  { the effects made before LightAtlasBuild (the map's shared effect): their
    texture and inset are set by it }
  FAtlasPending: TX3DNodeList;
  { the previous map's atlas, freed at the next clear (its texture nodes
    may live a little longer than the map) }
  FAtlasOld: TCastleImage;

function LightAtlasOn: Boolean;
begin
  Result := FAtlasOn;
end;

function AtlasUrl: String;
begin
  Result := 'd3img:/lightatlas/' + IntToStr(FAtlasGeneration) + '.png';
end;

procedure LightAtlasClear;
begin
  FAtlasOn := LightVolumes and SharedLightEffects and SharedLightEffectsAvailable and
    LightImagesAvailable and LightImages and
    (GetEnvironmentVariable('CD3_LIGHT_IMAGES') <> '0');
  if FAtlasNames = nil then
  begin
    FAtlasNames := TStringList.Create;
    FAtlasNames.Sorted := True;
    FAtlasNames.Duplicates := dupIgnore;
    FAtlasNames.CaseSensitive := True;
  end;
  FAtlasNames.Clear;
  FAtlasTiles := nil;
  FreeAndNil(FAtlasOld);
  FAtlasOld := FAtlasImage;
  FAtlasImage := nil;
  if FAtlasPending = nil then
    FAtlasPending := TX3DNodeList.Create(False);
  FAtlasPending.Clear;
  Inc(FAtlasGeneration);
  LightAtlasCount := 0;
  LightAtlasWidth := 0;
  LightAtlasHeight := 0;
  LightAtlasTileSize := 0;
  LightAtlasMissing := 0;
end;

procedure LightAtlasAdd(const ImageName: String);
var
  Key: String;
begin
  Key := LowerCase(Trim(ImageName));
  { built-in images (_noFalloff...) aren't files: their profile }
  if FAtlasOn and (Key <> '') and (Key[1] <> '_') and (FAtlasImage = nil) then
    FAtlasNames.Add(Key);
end;

function LightAtlasNames: Integer;
begin
  if FAtlasNames = nil then
    Result := 0
  else
    Result := FAtlasNames.Count;
end;

{ The texture node of a light effect's atlas field: the atlas image (one
  GPU texture by its URL), or waiting for LightAtlasBuild. }
function AtlasTextureNode: TImageTextureNode;
var
  Props: TTexturePropertiesNode;
begin
  Result := TImageTextureNode.Create;
  Props := TTexturePropertiesNode.Create;
  { no mipmaps (they would mix the tiles); the light images are mostly
    magnified anyway }
  Props.MinificationFilter := minLinear;
  Props.MagnificationFilter := magLinear;
  Props.BoundaryModeS := bmClampToEdge;
  Props.BoundaryModeT := bmClampToEdge;
  Result.TextureProperties := Props;
  Result.RepeatS := False;
  Result.RepeatT := False;
  if FAtlasImage <> nil then
    Result.LoadFromImage(FAtlasImage, False, AtlasUrl);
end;

function AtlasInset: Single;
begin
  Result := 0.5 / Max(1, LightAtlasTileSize);
end;

procedure LightAtlasBuild;
const
  MaxAtlas = 4096;
var
  Images: array of TCastleImage;
  I, J, X, Y, Cols, Rows, T, Biggest, Col, Row: Integer;
  Src: TCastleImage;
  C: TVector4;
  P: PVector3Byte;
  F: TX3DField;
begin
  if not FAtlasOn then
    Exit;
  SetLength(Images, FAtlasNames.Count);
  SetLength(FAtlasTiles, FAtlasNames.Count);
  try
    Biggest := 0;
    for I := 0 to FAtlasNames.Count - 1 do
    begin
      Images[I] := LoadProfileImage(FAtlasNames[I]);
      if Images[I] = nil then
      begin
        Inc(LightAtlasMissing);
        WritelnLog('Doom3LightEffects', 'Light image not loaded (the profile instead): "%s"', [FAtlasNames[I]]);
      end
      else
        Biggest := Max(Biggest, Max(Integer(Images[I].Width), Integer(Images[I].Height)));
    end;
    { tiles of one size: the biggest image's, 32 to 256, all in 4096 }
    T := 32;
    while (T < Biggest) and (T < 256) do
      T := T * 2;
    Cols := Max(1, Ceil(Sqrt(FAtlasNames.Count)));
    Rows := Max(1, (FAtlasNames.Count + Cols - 1) div Cols);
    while (T > 16) and ((Cols * T > MaxAtlas) or (Rows * T > MaxAtlas)) do
      T := T div 2;
    FAtlasImage := TRGBImage.Create(Cols * T, Rows * T);
    FAtlasImage.Clear(Vector4Byte(0, 0, 0, 255));
    for I := 0 to FAtlasNames.Count - 1 do
    begin
      FAtlasTiles[I] := TVector4.Zero;
      if Images[I] = nil then
        Continue;
      Col := I mod Cols;
      Row := I div Cols;
      if (Integer(Images[I].Width) <> T) or (Integer(Images[I].Height) <> T) then
        Src := Images[I].MakeResized(T, T, riBilinear)
      else
        Src := Images[I];
      try
        { rows as they are: CGE's images (and textures) start at the
          bottom; the shader flips Doom 3's t (0 is the image's top) }
        for Y := 0 to T - 1 do
        begin
          P := FAtlasImage.PixelPtr(Col * T, Row * T + Y);
          for X := 0 to T - 1 do
          begin
            C := Src.Colors[X, Y, 0];
            if Src is TGrayscaleImage then
              C := Vector4(C.X, C.X, C.X, 1);
            P^.X := EnsureRange(Round(C.X * 255), 0, 255);
            P^.Y := EnsureRange(Round(C.Y * 255), 0, 255);
            P^.Z := EnsureRange(Round(C.Z * 255), 0, 255);
            Inc(P);
          end;
        end;
      finally
        if Src <> Images[I] then
          Src.Free;
      end;
      FAtlasTiles[I] := Vector4(Col * T / FAtlasImage.Width, Row * T / FAtlasImage.Height,
        T / FAtlasImage.Width, T / FAtlasImage.Height);
      Inc(LightAtlasCount);
    end;
  finally
    for J := 0 to High(Images) do
      Images[J].Free;
  end;
  LightAtlasWidth := FAtlasImage.Width;
  LightAtlasHeight := FAtlasImage.Height;
  LightAtlasTileSize := T;
  { env CD3_LIGHT_ATLAS_DUMP=<file.png>: the atlas, and its tiles in the log }
  if GetEnvironmentVariable('CD3_LIGHT_ATLAS_DUMP') <> '' then
  begin
    SaveImage(FAtlasImage, GetEnvironmentVariable('CD3_LIGHT_ATLAS_DUMP'));
    for I := 0 to FAtlasNames.Count - 1 do
      WritelnLog('Doom3LightEffects', 'Light atlas tile %d (column %d, row %d): "%s"',
        [I, I mod Cols, I div Cols, FAtlasNames[I]]);
  end;
  for I := 0 to FAtlasPending.Count - 1 do
  begin
    F := FAtlasPending[I].Field('d3_light_atlas');
    if (F is TSFNode) and (TSFNode(F).Value is TImageTextureNode) then
      TImageTextureNode(TSFNode(F).Value).LoadFromImage(FAtlasImage, False, AtlasUrl);
    F := FAtlasPending[I].Field('d3_light_atlas_inset');
    if F is TSFFloat then
      TSFFloat(F).Send(AtlasInset);
  end;
  FAtlasPending.Clear;
end;

function LightAtlasTile(const ImageName: String): TVector4;
var
  I: Integer;
begin
  Result := TVector4.Zero;
  if FAtlasOn and (FAtlasNames <> nil) and FAtlasNames.Find(LowerCase(Trim(ImageName)), I) and
     (I < Length(FAtlasTiles)) then
    Result := FAtlasTiles[I];
end;

function SetLightTile(const Light: TAbstractLightNode; const Tile: TVector4): Boolean;
var
  F: TX3DField;
begin
  F := Light.Field('d3_light_tile_');
  Result := F is TSFVec4f;
  if Result then
    TSFVec4f(F).Send(Tile);
end;

function SetLightFalloffTile(const Light: TAbstractLightNode; const Tile: TVector4): Boolean;
var
  F: TX3DField;
begin
  F := Light.Field('d3_light_ftile_');
  Result := F is TSFVec4f;
  if Result then
    TSFVec4f(F).Send(Tile);
end;

function SendTexMatrix(const Light: TAbstractLightNode; const FieldName: String;
  const M: TMatrix4; const ZeroClamp: Boolean): Boolean;
var
  F: TX3DField;
  T: TMatrix3;
begin
  F := Light.Field(FieldName);
  Result := F is TSFMatrix3f;
  if not Result then
    Exit;
  { the 2D affine part: columns s, v and the translation }
  T := TMatrix3.Identity;
  T.Data[0, 0] := M.Data[0, 0];
  T.Data[0, 1] := M.Data[0, 1];
  T.Data[1, 0] := M.Data[1, 0];
  T.Data[1, 1] := M.Data[1, 1];
  T.Data[2, 0] := M.Data[3, 0];
  T.Data[2, 1] := M.Data[3, 1];
  { the third row is free (only s and v are used): 2 there means zeroClamp }
  if ZeroClamp then
    T.Data[2, 2] := 2;
  if not TMatrix3.PerfectlyEquals(TSFMatrix3f(F).Value, T) then
    TSFMatrix3f(F).Send(T);
end;

function SetLightTexMatrix(const Light: TAbstractLightNode; const M: TMatrix4;
  const ZeroClamp: Boolean): Boolean;
begin
  Result := SendTexMatrix(Light, 'd3_light_texm_', M, ZeroClamp);
end;

function SetLightStage2(const Light: TAbstractLightNode; const Tile: TVector4;
  const M: TMatrix4; const ZeroClamp: Boolean): Boolean;
var
  F: TX3DField;
begin
  F := Light.Field('d3_light_tile2_');
  Result := F is TSFVec4f;
  if not Result then
    Exit;
  if not TVector4.PerfectlyEquals(TSFVec4f(F).Value, Tile) then
    TSFVec4f(F).Send(Tile);
  SendTexMatrix(Light, 'd3_light_texm2_', M, ZeroClamp);
end;

function SetLightStageWeights(const Light: TAbstractLightNode; const W1, W2: TVector3): Boolean;
var
  F1, F2: TX3DField;
begin
  F1 := Light.Field('d3_light_w1_');
  F2 := Light.Field('d3_light_w2_');
  Result := (F1 is TSFVec3f) and (F2 is TSFVec3f);
  if not Result then
    Exit;
  if not TVector3.Equals(TSFVec3f(F1).Value, W1, 0.001) then
    TSFVec3f(F1).Send(W1);
  if not TVector3.Equals(TSFVec3f(F2).Value, W2, 0.001) then
    TSFVec3f(F2).Send(W2);
end;

{ GLSL: the color of an atlas tile at the light's (s, t) through a texture
  matrix (zeroClamp: black outside the image), into Res }
function TileImageCode(const Res, Tile, TexM, StVar: String): String;
begin
  Result :=
    '    vec3 ' + Res + '_r = ' + TexM + ' * vec3(' + StVar + '.x, 1.0 - ' + StVar + '.y, 1.0);' + LineEnding +
    '    vec3 ' + Res + ' = texture2D(d3_light_atlas, ' + Tile + '.xy + clamp(' + Res + '_r.xy,' +
      ' vec2(d3_light_atlas_inset), vec2(1.0 - d3_light_atlas_inset)) * ' + Tile + '.zw).rgb;' + LineEnding +
    { zeroClamp (r.z 2): nothing outside the image }
    '    if (' + Res + '_r.z > 1.5 && (' + Res + '_r.x < 0.0 || ' + Res + '_r.x > 1.0 || ' +
      Res + '_r.y < 0.0 || ' + Res + '_r.y > 1.0))' + LineEnding +
    '      ' + Res + ' = vec3(0.0);' + LineEnding;
end;

const
  { Doom 3's interaction programs multiply the highlight by the light's
    angle to the surface too, like the diffuse part }
  SpecularCosine = ' * max(dot(normal_eye, light_dir), 0.0)';

function VertexHalfAngle: Boolean; forward;

function LightEffectCodeProfile(const N: String; const Profile: TD3LightProfile;
  const Uniforms: Boolean; const NoSpecular: Boolean = False;
  const Atlas: Boolean = False): String;
var
  Decl, ProjM, FallM, NormV, Spec, AtlasDecl, Projection, Falloff, ColorPlug, KeepSt,
    VertexDirDecl, VertexDirCode, SpecDirCode, LightHalfCode: String;
begin
  { renderLight_t::noSpecular: the light adds no highlights (the specular
    scale of the shared code is a per-light uniform, d3_light_spec_<N>) }
  Spec := '';
  if LightSpecularScaleAvailable then
  begin
    if Uniforms then
      Spec :=
        'uniform float d3_light_spec_' + N + ';' + LineEnding +
        'void PLUG_light_specular_scale(inout float specular_scale, const in vec3 normal_eye, const in vec3 light_dir)' + LineEnding +
        '{' + LineEnding +
        '  specular_scale *= d3_light_spec_' + N + SpecularCosine + ';' + LineEnding +
        'D3_TL_SPEC' +
        '}' + LineEnding
    else
    if NoSpecular then
      Spec :=
        'void PLUG_light_specular_scale(inout float specular_scale, const in vec3 normal_eye, const in vec3 light_dir)' + LineEnding +
        '{' + LineEnding +
        '  specular_scale = 0.0;' + LineEnding +
        '}' + LineEnding
    else
      Spec :=
        'void PLUG_light_specular_scale(inout float specular_scale, const in vec3 normal_eye, const in vec3 light_dir)' + LineEnding +
        '{' + LineEnding +
        '  specular_scale *= 1.0' + SpecularCosine + ';' + LineEnding +
        '}' + LineEnding;
  end;
  if Uniforms then
  begin
    Decl :=
      'uniform mat3 d3_light_proj_' + N + ';' + LineEnding +
      'uniform mat3 d3_light_fall_' + N + ';' + LineEnding +
      'uniform float d3_light_norm_' + N + ';' + LineEnding;
    ProjM := 'd3_light_proj_' + N;
    FallM := 'd3_light_fall_' + N;
    NormV := 'd3_light_norm_' + N;
  end else
  begin
    Decl := '';
    ProjM := GlslMat3(Profile.Projection);
    FallM := GlslMat3(Profile.Falloff);
    NormV := GlslFloat(Profile.Norm);
  end;

  { the atlas: the projection tile's image (at the light stage's texture
    matrix of (s, 1 - t): Doom 3's t is flipped; a half texel in from the
    tile's edges) and the falloff tile's (at (q, 0.5), like Doom 3's
    falloff texture coordinates) scale the color; the profiles are then 1 }
  AtlasDecl := '';
  ColorPlug := '';
  KeepSt := '';
  Projection := 'D3_PROFILE(' + ProjM + ', dist)';
  Falloff := 'D3_PROFILE(' + FallM + ', p.z)';
  if Atlas then
  begin
    AtlasDecl :=
      'uniform sampler2D d3_light_atlas;' + LineEnding +
      'uniform float d3_light_atlas_inset;' + LineEnding;
    Decl := Decl +
      'uniform vec4 d3_light_tile_' + N + ';' + LineEnding +
      'uniform vec4 d3_light_ftile_' + N + ';' + LineEnding +
      'uniform mat3 d3_light_texm_' + N + ';' + LineEnding +
      'uniform vec4 d3_light_tile2_' + N + ';' + LineEnding +
      'uniform mat3 d3_light_texm2_' + N + ';' + LineEnding +
      'uniform vec3 d3_light_w1_' + N + ';' + LineEnding +
      'uniform vec3 d3_light_w2_' + N + ';' + LineEnding +
      'vec3 d3_light_st_' + N + ';' + LineEnding;
    Projection := '(d3_light_tile_' + N + '.z > 0.0 ? 1.0 : ' + Projection + ')';
    Falloff := '(d3_light_ftile_' + N + '.z > 0.0 ? 1.0 : ' + Falloff + ')';
    KeepSt := '  d3_light_st_' + N + ' = vec3(st, p.z);' + LineEnding;
    ColorPlug :=
      'void PLUG_light_color_scale(inout vec3 color_scale, const in vec3 normal_eye, const in vec3 light_dir)' + LineEnding +
      '{' + LineEnding +
      '  if (d3_light_tile_' + N + '.z > 0.0)' + LineEnding +
      '  {' + LineEnding +
      TileImageCode('c1', 'd3_light_tile_' + N, 'd3_light_texm_' + N, 'd3_light_st_' + N) +
      { a second stage adds its image: each stage's share of the color }
      '    if (d3_light_tile2_' + N + '.z > 0.0)' + LineEnding +
      '    {' + LineEnding +
      TileImageCode('c2', 'd3_light_tile2_' + N, 'd3_light_texm2_' + N, 'd3_light_st_' + N) +
      '      c1 = d3_light_w1_' + N + ' * c1 + d3_light_w2_' + N + ' * c2;' + LineEnding +
      '    }' + LineEnding +
      '    color_scale *= c1;' + LineEnding +
      '  }' + LineEnding +
      '  if (d3_light_ftile_' + N + '.z > 0.0)' + LineEnding +
      '  {' + LineEnding +
      '    vec2 st = clamp(vec2(d3_light_st_' + N + '.z, 0.5),' + LineEnding +
      '      vec2(d3_light_atlas_inset), vec2(1.0 - d3_light_atlas_inset));' + LineEnding +
      '    color_scale *= texture2D(d3_light_atlas, d3_light_ftile_' + N + '.xy + st * d3_light_ftile_' + N + '.zw).rgb;' + LineEnding +
      '  }' + LineEnding +
      '}' + LineEnding;
  end;

  { On OpenGLES all fragment shader parts are glued into one source: the
    Phong shader declares castle_vertex_eye, the EyeWorldSpace library
    castle_CameraInverseMatrix, and every light's effect is in it, so the
    shared declarations are guarded (separate sources on desktop OpenGL,
    so the profile lookup is a macro: a function in each would be defined
    twice in the program). D3_PROFILE(m, x): the 9 samples of m at x (0..1),
    linear between them (a tent of width 1/8 around each). }
  { Doom 3's light direction per vertex (Doom3Materials'
    VertexLightDirEffect sets d3_tl_on and the interpolated tangent space):
    the light scaled by Doom 3's cosine over CGE's per pixel one. The
    light's place in eye space from its world place (d3_light_org_, w 1 for
    the map's lights: SetLightVolume's Origin; others leave it 0, off) and
    the direction CGE computed }
  VertexDirDecl := '';
  VertexDirCode := '';
  SpecDirCode := '';
  if Uniforms and (N = '<Light>') then
  begin
    VertexDirDecl :=
      'uniform vec4 d3_light_org_' + N + ';' + LineEnding +
      'float d3_tl_on = 0.0;' + LineEnding +
      'vec3 d3_tl_qf;' + LineEnding +
      'mat3 d3_tl_tbn;' + LineEnding +
      'vec3 d3_tl_vf;' + LineEnding +
      'vec3 d3_tl_fn;' + LineEnding +
      'float d3_tl_shin;' + LineEnding +
      'vec3 d3_tl_lt_' + N + ';' + LineEnding +
      'float d3_tl_ok_' + N + ' = 0.0;' + LineEnding;
    if VertexHalfAngle then
      VertexDirDecl := VertexDirDecl +
        '#if ' + N + ' < 12' + LineEnding +
        'varying vec3 d3_tl_lv_' + N + ';' + LineEnding +
        '#endif' + LineEnding;
    { Doom 3 lights only the triangles facing the light (R_CreateLightTris,
      unless two sided): a bump map doesn't catch a light behind its
      triangle (cpu: a wall panel lit by the lamp behind it). d3_tl_fn is
      the triangle's plane (VertexLightDirEffect); the light is out where
      it and the eye are on opposite sides (a two sided surface's back is
      lit from its back). }
    VertexDirCode :=
      '  if (d3_tl_on > 0.5 && dot(d3_tl_fn, light_dir) * dot(d3_tl_fn, -castle_vertex_eye.xyz) < 0.0)' + LineEnding +
      '  { scale = 0.0; return; }' + LineEnding +
      '  if (d3_tl_on > 0.5 && d3_light_org_' + N + '.w > 0.5)' + LineEnding +
      '  {' + LineEnding +
      '    vec3 wv = position_eye_to_world_space(castle_vertex_eye).xyz;' + LineEnding +
      '    float ldist = length(d3_light_org_' + N + '.xyz - wv);' + LineEnding +
      '    vec3 lp = castle_vertex_eye.xyz + light_dir * ldist;' + LineEnding +
      '    vec3 lt = vec3(dot(d3_tl_tbn[0], lp), dot(d3_tl_tbn[1], lp), dot(d3_tl_tbn[2], lp)) - d3_tl_qf;' + LineEnding +
      '    vec3 ld = d3_tl_tbn * lt;' + LineEnding +
      '    d3_tl_lt_' + N + ' = vec3(dot(d3_tl_tbn[0], light_dir), dot(d3_tl_tbn[1], light_dir), dot(d3_tl_tbn[2], light_dir));' + LineEnding +
      '    d3_tl_ok_' + N + ' = 1.0;' + LineEnding +
      '    float c = dot(normal_eye, light_dir);' + LineEnding +
      '    if (c > 0.0 && dot(ld, ld) > 1e-8)' + LineEnding +
      '      scale *= clamp(max(dot(normal_eye, normalize(ld)), 0.0) / c, 0.0, 4.0);' + LineEnding +
      '  }' + LineEnding;
    { the highlight: Doom 3's half angle vector is the vertexes' (light and
      eye directions, each normalized, in tangent space) interpolated; the
      eye's half is d3_tl_vf (exact), the light's the pixel's direction in
      the interpolated tangent space (exact for far lights; a light a few
      dozen units away differs at the vertexes too). CGE's highlight (the
      same exponent) is scaled to it. }
    if VertexHalfAngle then
      { the light's half made at the vertexes, interpolated (Doom 3 BFG's
        normalize( toLight ) in interaction.vertex) }
      LightHalfCode :=
        '#if ' + N + ' < 12' + LineEnding +
        '    vec3 ht = d3_tl_lv_' + N + ' + d3_tl_vf;' + LineEnding +
        '#else' + LineEnding +
        '    vec3 ht = (dot(d3_tl_lt_' + N + ', d3_tl_lt_' + N + ') > 1e-8 ? normalize(d3_tl_lt_' + N + ') : vec3(0.0)) + d3_tl_vf;' + LineEnding +
        '#endif' + LineEnding
    else
      LightHalfCode := '    vec3 ht = (dot(d3_tl_lt_' + N + ', d3_tl_lt_' + N + ') > 1e-8 ? normalize(d3_tl_lt_' + N + ') : vec3(0.0)) + d3_tl_vf;' + LineEnding;
    SpecDirCode :=
      '  if (d3_tl_ok_' + N + ' > 0.5)' + LineEnding +
      '  {' + LineEnding +
      '    vec3 nt = vec3(dot(d3_tl_tbn[0], normal_eye), dot(d3_tl_tbn[1], normal_eye), dot(d3_tl_tbn[2], normal_eye));' + LineEnding +
      LightHalfCode +
      '    float sd = (dot(ht, ht) > 1e-8 && dot(nt, nt) > 1e-8) ?' + LineEnding +
      '      pow(max(dot(normalize(ht), normalize(nt)), 0.0), d3_tl_shin) : 0.0;' + LineEnding +
      '    vec3 hc = normalize(light_dir - normalize(castle_vertex_eye.xyz));' + LineEnding +
      '    float sc = pow(max(dot(hc, normal_eye), 0.0), d3_tl_shin);' + LineEnding +
      '    specular_scale *= sc > 1e-20 ? min(sd / sc, 1e6) : 0.0;' + LineEnding +
      '  }' + LineEnding;
  end;
  Spec := StringReplace(Spec, 'D3_TL_SPEC', SpecDirCode, []);
  Result :=
    '#ifndef D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#define D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '#endif' + LineEnding +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + LineEnding +
    AtlasDecl +
    '#endif' + LineEnding +
    '#ifndef D3_PROFILE' + LineEnding +
    '#define D3_PROFILE(m, x) (' +
      'dot((m)[0], max(vec3(0.0), 1.0 - abs((x) * 8.0 - vec3(0.0, 1.0, 2.0)))) + ' +
      'dot((m)[1], max(vec3(0.0), 1.0 - abs((x) * 8.0 - vec3(3.0, 4.0, 5.0)))) + ' +
      'dot((m)[2], max(vec3(0.0), 1.0 - abs((x) * 8.0 - vec3(6.0, 7.0, 8.0)))))' + LineEnding +
    '#endif' + LineEnding +
    'uniform mat4 d3_light_matrix_' + N + ';' + LineEnding +
    Decl +
    VertexDirDecl +
    'void PLUG_light_scale(inout float scale, const in vec3 normal_eye, const in vec3 light_dir)' + LineEnding +
    '{' + LineEnding +
    '  vec4 p = d3_light_matrix_' + N + ' * position_eye_to_world_space(castle_vertex_eye);' + LineEnding +
    '  if (p.w <= 0.0) { scale = 0.0; return; }' + LineEnding +
    '  vec2 st = p.xy / p.w;' + LineEnding +
    '  if (st.x < 0.0 || st.x > 1.0 || st.y < 0.0 || st.y > 1.0 || p.z < 0.0 || p.z > 1.0)' + LineEnding +
    '  { scale = 0.0; return; }' + LineEnding +
    KeepSt +
    '  vec2 d2 = max(abs(st * 2.0 - 1.0), vec2(1e-6));' + LineEnding +
    '  float norm = ' + NormV + ';' + LineEnding +
    { round and square images without pow (most lights; the branch is
      on a uniform, the same for the whole draw) }
    '  float dist = min(1.0, (norm > 15.0) ? max(d2.x, d2.y) :' + LineEnding +
    '    (abs(norm - 2.0) < 0.01) ? length(d2) :' + LineEnding +
    '    pow(pow(d2.x, norm) + pow(d2.y, norm), 1.0 / norm));' + LineEnding +
    '  float projection = ' + Projection + ';' + LineEnding +
    '  float falloff = ' + Falloff + ';' + LineEnding +
    '  scale *= projection * falloff;' + LineEnding +
    VertexDirCode +
    '}' + LineEnding +
    ColorPlug +
    Spec;
end;

{ The effect all lights share (SetLightVolume): the code, and with the
  atlas the atlas's fields (SharedUniforms, so equal effects of other
  scenes and later map loads share its programs). }
var
  { env CD3_VERTEX_HALF_ANGLE (-1: not read yet) }
  FVertexHalfAngle: Integer = -1;

{ The highlight's light direction made at the vertexes, like Doom 3 BFG's
  interaction.vertex (normalize( toLight ), in tangent space, interpolated):
  a lamp a few units from a large wall or door lit a broad highlight there
  (erebus5's cave door, delta3's and commoutside's walls). }
function VertexHalfAngle: Boolean;
begin
  if FVertexHalfAngle < 0 then
    FVertexHalfAngle := Ord(GetEnvironmentVariable('CD3_VERTEX_HALF_ANGLE') <> '0');
  Result := FVertexHalfAngle = 1;
end;

const
  { The shared light effect's vertex part: each light's direction from the
    vertex, normalized, in the vertex's tangent space (Doom3Materials'
    VertexLightDirEffect makes the same tangent space). }
  LightVertexCode =
    '#ifndef D3_TL_LV_DECLARATIONS' + LineEnding +
    '#define D3_TL_LV_DECLARATIONS' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'attribute vec4 castle_Tangent;' + LineEnding +
    'uniform mat3 castle_NormalMatrix;' + LineEnding +
    '#endif' + LineEnding +
    'uniform mat4 castle_CameraInverseMatrix;' + LineEnding +
    '#endif' + LineEnding +
    { a shape's first lights only: each is a varying (3 components), and
      a shape with 24 lights ran out of them (erebus5, "cannot locate
      suitable resource to bind variable") }
    '#if <Light> < 12' + LineEnding +
    'uniform vec4 d3_light_org_<Light>;' + LineEnding +
    'varying vec3 d3_tl_lv_<Light>;' + LineEnding +
    '#endif' + LineEnding +
    'void PLUG_vertex_eye_space_extended(const in vec4 vertex_eye, const in vec3 normal_eye, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '#if <Light> < 12' + LineEnding +
    '  vec3 t = castle_NormalMatrix * castle_Tangent.xyz;' + LineEnding +
    '  vec3 b = castle_NormalMatrix * (cross(normal_object, castle_Tangent.xyz) * castle_Tangent.w);' + LineEnding +
    '  vec3 n = castle_NormalMatrix * normal_object;' + LineEnding +
    '  t = dot(t, t) > 1e-8 ? normalize(t) : vec3(0.0);' + LineEnding +
    '  b = dot(b, b) > 1e-8 ? normalize(b) : vec3(0.0);' + LineEnding +
    '  n = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0);' + LineEnding +
    '  vec3 dw = d3_light_org_<Light>.xyz - (castle_CameraInverseMatrix * vertex_eye).xyz;' + LineEnding +
    '  mat3 r = mat3(castle_CameraInverseMatrix);' + LineEnding +
    { world to eye: the transpose of the camera's rotation }
    '  vec3 de = vec3(dot(r[0], dw), dot(r[1], dw), dot(r[2], dw));' + LineEnding +
    '  de = dot(de, de) > 1e-8 ? normalize(de) : vec3(0.0);' + LineEnding +
    '  d3_tl_lv_<Light> = vec3(dot(t, de), dot(b, de), dot(n, de));' + LineEnding +
    '#endif' + LineEnding +
    '}' + LineEnding;

function NewSharedLightEffect(const Profile: TD3LightProfile): TEffectNode;
var
  Part, VPart: TEffectPartNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.UniformMissing := umIgnore;
  if FAtlasOn then
  begin
    Result.SharedUniforms := True;
    Result.AddCustomField(TSFNode.Create(Result, True, 'd3_light_atlas',
      [TAbstractTextureNode], AtlasTextureNode));
    Result.AddCustomField(TSFFloat.Create(Result, True, 'd3_light_atlas_inset', AtlasInset));
    if FAtlasImage = nil then
      FAtlasPending.Add(Result);
  end;
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := LightEffectCodeProfile('<Light>', Profile, True, False, FAtlasOn);
  if VertexHalfAngle then
  begin
    VPart := TEffectPartNode.Create;
    VPart.ShaderType := stVertex;
    VPart.Contents := LightVertexCode;
    Result.SetParts([Part, VPart]);
  end else
    Result.SetParts([Part]);
end;

function CreateLightEffect(const Index: Integer; const M: TMatrix4;
  const Profile: TD3LightProfile; const NoSpecular: Boolean = False): TEffectNode;
var
  N: String;
  Part: TEffectPartNode;
begin
  N := IntToStr(Index);
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.UniformMissing := umIgnore;
  Result.AddCustomField(TSFMatrix4f.Create(Result, True, 'd3_light_matrix_' + N, M));
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := LightEffectCodeProfile(N, Profile, False, NoSpecular);
  Result.SetParts([Part]);
end;

var
  FSharedAvailable: Integer = -1;

function SharedLightEffectsAvailable: Boolean;
var
  Probe: TPointLightNode;
begin
  if FSharedAvailable < 0 then
  begin
    Probe := TPointLightNode.Create;
    try
      FSharedAvailable := Ord(Probe.HasInterfaceDeclarations <> []);
    finally
      FreeAndNil(Probe);
    end;
  end;
  Result := FSharedAvailable = 1;
end;

{ A new light volume matrix for a light SetLightVolume made (a light
  moving with its master): its per-light uniform, or its own effect's. }
procedure SetLightVolumeMatrix(const Light: TAbstractLightNode; const M: TMatrix4);
var
  I, J: Integer;
  F: TX3DField;
  E: TX3DNode;
begin
  F := Light.Field('d3_light_org_');
  if (F is TSFVec4f) and (Light is TPointLightNode) then
    TSFVec4f(F).Send(Vector4(TPointLightNode(Light).Location, 1));
  F := Light.Field('d3_light_matrix_');
  if F is TSFMatrix4f then
  begin
    TSFMatrix4f(F).Send(M);
    Exit;
  end;
  for I := 0 to Light.FdEffects.Count - 1 do
  begin
    E := Light.FdEffects[I];
    for J := 0 to E.FieldsCount - 1 do
      if (Copy(E.Fields[J].X3DName, 1, 16) = 'd3_light_matrix_') and (E.Fields[J] is TSFMatrix4f) then
        TSFMatrix4f(E.Fields[J]).Send(M);
  end;
end;

procedure SetLightVolume(const Light: TAbstractLightNode; var Shared: TD3SharedLightEffects;
  const Index: Integer; const M: TMatrix4; const Profile: TD3LightProfile;
  const NoSpecular: Boolean; const Origin: Boolean);
begin
  if not (SharedLightEffects and SharedLightEffectsAvailable) then
  begin
    Light.SetEffects([CreateLightEffect(Index, M, Profile, NoSpecular)]);
    Exit;
  end;
  { one effect for all lights (kept in the first slot) }
  if Shared[lsRound, False] = nil then
    Shared[lsRound, False] := NewSharedLightEffect(Profile);
  { the per-light uniforms of the shared code }
  Light.AddCustomField(TSFMatrix4f.Create(Light, True, 'd3_light_matrix_', M));
  Light.AddCustomField(TSFMatrix3f.Create(Light, True, 'd3_light_proj_',
    ProfileMatrix(Profile.Projection)));
  Light.AddCustomField(TSFMatrix3f.Create(Light, True, 'd3_light_fall_',
    ProfileMatrix(Profile.Falloff)));
  Light.AddCustomField(TSFFloat.Create(Light, True, 'd3_light_norm_', Profile.Norm));
  if LightSpecularScaleAvailable then
    Light.AddCustomField(TSFFloat.Create(Light, True, 'd3_light_spec_', 1 - Ord(NoSpecular)));
  if FAtlasOn then
  begin
    Light.AddCustomField(TSFVec4f.Create(Light, True, 'd3_light_tile_', TVector4.Zero));
    Light.AddCustomField(TSFVec4f.Create(Light, True, 'd3_light_ftile_', TVector4.Zero));
    Light.AddCustomField(TSFMatrix3f.Create(Light, True, 'd3_light_texm_', TMatrix3.Identity));
    Light.AddCustomField(TSFVec4f.Create(Light, True, 'd3_light_tile2_', TVector4.Zero));
    Light.AddCustomField(TSFMatrix3f.Create(Light, True, 'd3_light_texm2_', TMatrix3.Identity));
    Light.AddCustomField(TSFVec3f.Create(Light, True, 'd3_light_w1_', Vector3(1, 1, 1)));
    Light.AddCustomField(TSFVec3f.Create(Light, True, 'd3_light_w2_', TVector3.Zero));
  end;
  if Origin and (Light is TPointLightNode) then
    Light.AddCustomField(TSFVec4f.Create(Light, True, 'd3_light_org_',
      Vector4(TPointLightNode(Light).Location, 1)));
  Light.SetEffects([Shared[lsRound, False]]);
end;

function SmoothStep(const E0, E1, X: Single): Single;
var
  T: Single;
begin
  T := Min(1, Max(0, (X - E0) / (E1 - E0)));
  Result := T * T * (3 - 2 * T);
end;

function LightVolumeStrength(const M: TMatrix4; const Profile: TD3LightProfile;
  const WorldCge: TVector3): Single;
var
  TC: TVector3;
  DX, DY, Dist: Single;
begin
  TC := LightTexCoord(M, WorldCge);
  if (TC.X < 0) or (TC.X > 1) or (TC.Y < 0) or (TC.Y > 1) or (TC.Z < 0) or (TC.Z > 1) then
    Exit(0);
  DX := Max(1e-6, Abs(TC.X * 2 - 1));
  DY := Max(1e-6, Abs(TC.Y * 2 - 1));
  if Profile.Norm > 15 then
    Dist := Max(DX, DY)
  else
    Dist := Power(Power(DX, Profile.Norm) + Power(DY, Profile.Norm), 1 / Profile.Norm);
  Result := ProfileAt(Profile.Projection, Min(1, Dist)) * ProfileAt(Profile.Falloff, TC.Z);
end;

function LightLibraryEffect: TEffectNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.UniformMissing := umIgnore;
  Result.FdShaderLibraries.Items.Add('castle-shader:/EyeWorldSpace.glsl');
end;

procedure AddLightLibrary(const Root: TAbstractGroupingNode);
begin
  if LightVolumes then
    Root.AddChildren(LightLibraryEffect);
end;

finalization
  FreeAndNil(TintCache);
  FreeAndNil(ProfileCache);
  FreeAndNil(FAtlasNames);
  FreeAndNil(FAtlasImage);
  FreeAndNil(FAtlasOld);
  FreeAndNil(FAtlasPending);
end.
