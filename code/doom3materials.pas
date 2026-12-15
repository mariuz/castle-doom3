{ Doom 3 materials as X3D appearances.

  Doom 3 lights every surface per light with a diffuse map, a tangent-space
  normal map and a specular map (Blinn-Phong). That maps onto X3D's Phong
  TMaterialNode with DiffuseTexture, NormalTexture and SpecularTexture, and
  the map's lights become X3D point / spot lights (see Doom3Level).
  Materials without a diffuse map but with a blended stage (glows, screens,
  windows, decals) are drawn unlit with the stage's blending.

  Stage texture matrices (scroll, scale, rotate...) become a
  TextureTransformMatrix3D; a stage's color registers become the unlit
  material's emissive color / transparency. Appearances whose matrix or
  color change with time are registered and updated by
  UpdateAnimatedSurfaces (TDoom3Map calls it every frame). }
unit Doom3Materials;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, CastleVectors, CastleUtils, CastleImages, X3DNodes, Doom3Decls, Doom3Expressions, X3DFields;

type
  { An entity's shader parameters (its _color, shaderParm0..11): the stage
    colors and "if" conditions of its materials read them (parm0..11).
    Owned by the entity; the registered surfaces read it every frame, so
    changing it (setShaderParm, setColor) shows at once. }
  TD3EntityParms = class
    Parms: array [0..11] of Single;
    { the amplitude of the entity's sound (a lamp's: its light's) }
    Sound: Single;
    constructor Create;
    { _color (parms 0..2) and shaderParmN keys. }
    procedure FromKeys(const Keys: TStrings);
  end;

{ Marks an appearance of a material with "noSelfShadow" (CGE change AM;
  without it nothing changes; env CD3_NO_SELF_SHADOW=0 neither). }
procedure SetNoSelfShadow(const App: TAppearanceNode; const Value: Boolean);

{ A new appearance for a material (nodes must not be shared between scenes;
  textures are still shared through CGE's URL cache). Parms: the entity's
  shader parameters (nil: Doom 3's world defaults, 1 1 1 1). }
function MaterialAppearance(const MaterialName: String; const Parms: TD3EntityParms = nil): TAppearanceNode;
{ The material's second interaction set (TD3Material.Diffuse2Image <> ''),
  drawn over the base shape and added to it. }
function Layer2Appearance(const MaterialName: String; const Parms: TD3EntityParms = nil): TAppearanceNode;

const
  { StageUsesVertexColors' Overlay for the second interaction set }
  LayerTwoOverlay = -3;

var
  { second interaction sets drawn since the map's load started (its log) }
  Layer2Shapes: Integer;
  { surfaces left out by SpectrumUnlit since the map's load started }
  SpectrumSurfacesSkipped: Integer;

{ A translucent material of a spectrum whose stages are all lit (bump,
  diffuse, specular): only lights of its spectrum light it (Doom 3 BFG's
  R_AddSingleModel), and those are left out of the map's world, so it
  draws nothing there (an opaque one still hides what is behind it: cpu's
  view 10) (commoutside's pentastic1_spectrum decals, lit by the
  room's lights before; env CD3_SPECTRUM_SURFACES=1 draws them). }
function SpectrumUnlit(const M: TD3Material): Boolean;

{ The node to add to the scene for a shape whose stage has an "if"
  condition: a Switch holding it, shown while the condition holds
  (evaluated every frame by UpdateAnimatedSurfaces with the entity's
  parameters; a Switch, because CGE doesn't apply a shape's "visible"
  field changing at runtime). Without a condition the shape itself. }
function ConditionalShapeNode(const Shape: TShapeNode; const Condition: TD3Expr;
  const Parms: TD3EntityParms): TAbstractChildNode;
type
  TD3Vector3Array = array of TVector3;

{ The corners of a quad surface in the order of its outline (Doom 3's
  R_WindingFromTriangles); False when the triangles aren't a single quad. }
function D3QuadWinding(const Points: array of TVector3; const Indexes: array of Int32;
  out Corners: TD3Vector3Array; out Normal: TVector3): Boolean;

{ A "deform flare <size>" surface (R_FlareDeform): the glow around a lamp.
  The quad itself at full strength, and a border that fades out, size units
  past its outline as the eye sees it, on the quad's plane; weaker at a
  grazing angle, nothing from behind. The vertex shader places it. }
function FlareShapeNode(const Corners: TD3Vector3Array; const Normal: TVector3;
  const MaterialName: String; const Parms: TD3EntityParms): TShapeNode;
{ The "if" condition of a material's base shape (nil: none), and of its
  overlay stage Index (see OverlayAppearance). }
function BaseStageCondition(const M: TD3Material): TD3Expr;
function OverlayStageCondition(const M: TD3Material; const Index: Integer): TD3Expr;
{ Conditional shapes registered (for the log). }
function ConditionalShapeCount: Integer;

{ A texture node for a texture URL (repeated; with D3Anisotropy over 1
  it has a TextureProperties node: CGE then takes the boundary modes from
  it, so turn the repeat off with ClampTexture). }
function MakeTexture(const Url: String): TImageTextureNode;
{ Another image for a lit surface's diffuse texture (its effect, which
  decodes Doom 3 BFG's YCoCg, goes). }
procedure SetDiffuseImage(const Texture: TImageTextureNode; const Url: String);
{ A texture clamped at its edges (RepeatS / RepeatT off, and the
  TextureProperties' boundary modes when it has them). }
procedure ClampTexture(const Texture: TImageTextureNode);

{ The expression context of a world surface at a time (shader parameters
  1, like Doom 3's defaults). }
function SurfaceContext(const Time: Single): TD3ExprContext;

{ The appearance of an overlay stage (0..TD3Material.OverlayCount - 1),
  drawn over the base surface (Doom3Level offsets its geometry a little). }
function OverlayAppearance(const MaterialName: String; const Index: Integer;
  const Parms: TD3EntityParms = nil): TAppearanceNode;

{ The heat haze stage of a lit or plain material (HazeNormalMap set, not
  DrawAsGlass) as an overlay on the same triangles (DepthMode "lequal");
  set up its shape with SetupSpecialShape(ssHaze). }
function HazeOverlayAppearance(const MaterialName: String): TAppearanceNode;

type
  { How a special shape (glass, reflection) must be set up: see SetupSpecialShape. }
  TD3SpecialShape = (
    { nothing special }
    ssNone,
    { heat haze: the effect needs Phong shading (castle_vertex_eye) }
    ssHaze,
    { an x-ray window: Phong shading too (its effect reads the x-ray view
      at the fragment's place in the view) }
    ssXray,
    { cube map reflection: texture coordinates from the reflection vector }
    ssReflection,
    { cube map reflection perturbed by the bump map: Phong shading, the
      surface's own texture coordinates (the normal map's) }
    ssBumpyReflection,
    { a mirror: texture coordinates from the mirror plane (CGE's
      RenderedTexture with a ViewpointMirror) }
    ssMirror
  );

{ The appearance of a glass-like material (TD3Material.DrawAsGlass):
  - a heat haze stage: the screen behind it (ScreenTexture), distorted
    by the stage's normal map, like Doom 3's heatHaze programs;
  - otherwise a cube map reflection stage: the reflection, added;
  - otherwise a faint additive tint.
  Kind says how to set up the shape (SetupSpecialShape). }
function GlassAppearance(const MaterialName: String; out Kind: TD3SpecialShape;
  const Parms: TD3EntityParms = nil): TAppearanceNode;

{ The reflection stage of a material ("cubeMap ...", "texgen reflect")
  as an additive overlay on the same triangles (DepthMode "lequal"),
  or nil if the material has none (or its cube map images are missing).
  Set up its shape with SetupSpecialShape(ReflectionKind(M)). }
function ReflectionAppearance(const MaterialName: String;
  const Parms: TD3EntityParms = nil): TAppearanceNode;
{ How a material's reflection stage is drawn: perturbed by its bump map
  (ssBumpyReflection, like Doom 3's bumpyEnvironment program, used for every
  "texgen reflect" stage of a material with a bump map) or plain
  (ssReflection). }
function ReflectionKind(const M: TD3Material): TD3SpecialShape;

{ The mirror stage of a material ("mirrorRenderMap w h") as an overlay on
  the same triangles (DepthMode "lequal"): the scene rendered from the
  mirrored camera every frame (a RenderedTexture with a ViewpointMirror,
  w x h). nil if the material has none. Set up its shape with
  SetupSpecialShape(ssMirror). }
function MirrorAppearance(const MaterialName: String): TAppearanceNode;
{ Mirror appearances made so far (for the log). }
{ A remoteRenderMap stage: the scene rendered from Viewpoint (placed by the
  caller at the entity's cameraTarget) every frame on the surface's own
  texture coordinates; nil without such a stage. }
function RemoteAppearance(const MaterialName: String; out Viewpoint: TViewpointNode): TAppearanceNode;
function RemoteViewCount: Integer;

{ The x-ray view (Resurrection of Evil's x-ray windows): the player's view
  of the entities with an x-ray skin, on black, rendered by the game into
  one texture that every x-ray stage shows at the fragment's place in the
  view (Doom 3's "screen" texgen), with the stage's color and blend:
  - an "xrayRenderMap w h" stage (GlassAppearance makes it, kind ssXray):
    in Doom 3 it renders the view into the image _scratch2 and draws it;
  - stages with "map _scratch2" (OverlayAppearance; several one after
    another with the same blend are one shape, their colors added): the
    window_scratch panes that lie over the windows. A map with such
    stages doesn't draw the xrayRenderMap stages themselves (Doom 3 draws
    the panes over them; here blended shapes are sorted by distance).
  The textures are XrayTextureSize square whatever the stage says, and
  share one GL texture (the same URL), which the game renders into
  (XrayTexture); the frustum is square around the view's direction,
  SetXrayScale passes 1 / tan(half its angle). }
const
  XrayTextureSize = 512;

function XraySurfaceCount: Integer;
function XrayTexture(const Index: Integer): TImageTextureNode;
{ Changes when the stages are made again (a map load): their GL texture
  is another one then, maybe with the old one's name. }
function XrayGeneration: Integer;
procedure SetXrayScale(const Scale: Single);
{ Is the overlay stage Index of a material (see OverlayAppearance) a
  "map _scratch2" stage? Merged: it is drawn by the one before it (no
  shape of its own). Set up its shape with SetupSpecialShape(ssXray). }
function XrayOverlayStage(const M: TD3Material; const Index: Integer; out Merged: Boolean): Boolean;
{ The appearance of a mesh in the x-ray view: a material with a "spectrum"
  as it is (lit by the x-ray view's lights: the map's lights of a
  spectrum, TDoom3Map.BuildXrayCopies), any other black (Doom 3 gives
  light interactions only to surfaces of the light's spectrum, and draws no
  unlit stages of other entities in the x-ray view): it still hides what
  is behind it. }
function XrayModelAppearance(const MaterialName: String): TAppearanceNode;
function MirrorCount: Integer;

{ Set up a shape for a special appearance: Phong shading for heat haze,
  texture coordinates from the reflection vector for reflections, from the
  mirror plane for mirrors (the geometry must be an X3DComposedGeometryNode). }
procedure SetupSpecialShape(const Shape: TShapeNode; const Kind: TD3SpecialShape);

{ The vertex colors of a material's stage: does the base stage (Overlay
  -1) or the overlay stage Overlay (see OverlayAppearance) use the
  model's vertex colors ("vertexColor"), and inverted ("inverseVertexColor")? }
function StageUsesVertexColors(const M: TD3Material; const Overlay: Integer;
  out Inverse: Boolean): Boolean;
{ A Color node modulating a stage's shape by vertex colors (1 - them when
  Inverse), for TAbstractComposedGeometryNode.Color. }
function VertexColorNode(const Colors: array of TVector4; const Inverse: Boolean): TColorRGBANode;

{ Doom 3 weighs the whole interaction by a stage's vertexColor /
  inverseVertexColor, its highlights too; CGE's colors per vertex weigh
  only the diffuse color: this effect weighs the specular color of a lit
  appearance by them too (hell's rocks: their lava set's highlights at
  full strength over the rock made it a third too bright). Without colors
  per vertex it does nothing. Once per appearance. }
procedure AddVertexColorSpecular(const App: TAppearanceNode);

{ "deform tube": the quads of a surface (4 vertexes, 6 indexes each) are
  turned around their long axis to face the viewer every frame
  (R_TubeDeform). Register the shape's coordinate node with the original
  positions (the scene's coordinates) and indexes; UpdateViewDeforms
  (every frame, with the camera position in world space) rewrites the
  coordinates (the node's scene transform is taken into account once it
  is in a scene). }
procedure RegisterTubeSurface(const Coord: TCoordinateNode;
  const Positions: array of TVector3; const Indexes: array of Int32);
procedure UpdateViewDeforms(const ViewPosition: TVector3);
{ Compute the tube positions for a view position (the scene's
  coordinates): what UpdateViewDeforms writes. }
procedure TubePositions(const Positions: array of TVector3; const Indexes: array of Int32;
  const LocalView: TVector3; var Result: array of TVector3);
function TubeSurfaceCount: Integer;

type
  { A connected island of a "deform eyeball" surface (R_EyeballDeform):
    the triangles (their index into the index list / 3) and vertexes. }
  TD3EyeIsland = record
    Tris: array of Int32;
    Verts: array of Int32;
  end;
  TD3EyeIslands = array of TD3EyeIsland;

{ "deform eyeball": the surface must be exactly three islands of connected
  triangles: the eye (more than one triangle), an origin triangle behind it
  and a focus triangle in front. False (and a warning) otherwise. }
function EyeballIslands(const Indexes: array of Int32; const VertexCount: Integer;
  out Islands: TD3EyeIslands; const SurfaceName: String): Boolean;
{ The indexes of the drawn (eye) triangles: Doom 3 drops the origin and
  focus triangles. }
function EyeballIndexes(const Islands: TD3EyeIslands; const Indexes: array of Int32): TInt32List;
{ The eyes' texture coordinates for the current positions (any
  coordinates, the result is the same): the texture is projected from the
  origin island through the focus island, (0.5, 0.5) on the line between
  them, one texture unit per world unit (R_EyeballDeform; Doom 3's eye
  materials are small). UVs gets CGE's v = 1 - t for the eye vertexes,
  the others are left alone. }
procedure EyeballTexCoords(const Islands: TD3EyeIslands; const Positions: array of TVector3;
  var UVs: array of TVector2);
{ Eyeball surfaces registered (for the log): the builders count them. }
var
  EyeballSurfaceCount: Integer;

{ The URLs of a Doom 3 cube map's images, for CGE's +X, -X, +Y, -Y, -Z, +Z
  (the order of TCastleBackground's textures and of X3D's right, left,
  top, bottom, front, back); False if an image is missing. }
function CubeMapUrls(const Name: String; const CameraCubeMap: Boolean;
  out Urls: array of String): Boolean;

{ An unlit, opaque appearance showing a rendered GUI (Doom3Gui). }
{ A portal sky surface (sort portalSky) in a map with an info_portalsky:
  it writes only the depth, so the sky viewport drawn before the main one
  (from the portal sky's place) shows through it (CGE change AE,
  DepthMode.colorWrite). }
function PortalSkyAppearance: TAppearanceNode;

function GuiAppearance(const Url: String): TAppearanceNode;

{ Re-evaluate the registered animated appearances at a time (seconds). }
procedure UpdateAnimatedSurfaces(const Time: Single);
{ The burn-away stages' alpha test with its threshold a uniform
  (d3_burn_cutoff): the code is the same for every burning shape, and
  SharedUniforms lets them share their programs (each shape sends its own
  value). The appearance's own alpha test stays at a fixed 0.01. }
function BurnEffect(const App: TAppearanceNode; out Cutoff: TSFFloat): TEffectNode;
{ A map entity's surface that burns away (TD3Material.BurnStages): the
  base shape's appearance gets the dissolve image's alpha and a threshold
  that follows the entity's parameters, the Edge one (the burning edge's
  stage) only the threshold. Call it after MaterialAppearance /
  OverlayAppearance. }
procedure BurnSurface(const App: TAppearanceNode; const M: TD3Material;
  const Parms: TD3EntityParms; const Edge: Boolean);
{ Is overlay Index (OverlayAppearance) the burning edge of such a material? }
function BurnEdgeOverlay(const M: TD3Material; const Index: Integer): Boolean;
{ Forget the registered appearances (when their scenes are freed). }
procedure ClearAnimatedSurfaces;
function AnimatedSurfaceCount: Integer;

var
  { Specular intensity of surfaces without a specular map (Doom 3: black). }
  DefaultSpecular: Single = 0;
  { Brightness of the glass stand-in. }
  GlassTint: Single = 0.06;
  { The menu's bump map switch (Doom 3's r_skipBump): lit surfaces built
    from now on (the next map) get no normal map, so they light flat. }
  D3SkipBump: Boolean;
  { Doom 3's light direction for the diffuse light: per vertex, in the
    vertex's tangent space, interpolated (VertexLightDirEffect; env
    CD3_VERTEX_LIGHT_DIR=0: per pixel) }
  D3VertexLightDir: Boolean = True;
  { Lit surfaces made meanwhile light their back faces too (no facing test
    in VertexLightDirEffect): set while a static model entity with
    "noDynamicInteractions" is built (phobos1's terrain, lit by the far
    lights/xray02 light; Chocolate DOOM-3-BFG lights it whole). }
  D3NoLightFacing: Boolean;
  { Anisotropic filtering of the map's textures (Doom 3's
    image_anisotropy; Doom 3 BFG's default is 8): textures made from now
    on (the next map). 1 is plain mipmapping, like before 2026-12-08. }
  D3Anisotropy: Single = 8;
  { "deform particle" surfaces are drawn as well as their particles, like
    Doom 3 (R_ParticleDeform keeps the surface: caverns1's lava vents, the
    torches' flames); env CD3_PARTICLE_DEFORM_SURFACES=0 only the
    particles, like before 2026-12-10. }
  D3DrawParticleDeformSurfaces: Boolean = True;

implementation

uses
  Math, Generics.Collections, CastleLog, CastleRenderOptions, CastleTransform,
  Doom3Images, Doom3Files, CastleBoxes;

var
  { env CD3_SHADOW_RULE=old: surfaces cast unless noShadows (before
    2026-12-08), not Doom 3's whole rule }
  OldShadowRule: Boolean;
  IgnoreNoSelfShadow: Boolean;
  { env CD3_TRANSLUCENT_ADD=0: translucent lit materials alpha blended
    (before 2026-12-08), not added like Doom 3's interactions }
  OldTranslucentBlend: Boolean;
  { env CD3_SPECULAR_SCALE: the specular maps' factor, 2 like Doom 3's
    interaction program (1 before 2026-12-08) }
  SpecularMapScale: Single;


type
  TColorExprs = array [0..3] of TD3Expr;

  TAnimatedSurface = record
    ColorExpr: TColorExprs;
    Transform: TTextureTransformMatrix3DNode; { nil when the matrix is constant }
    Ops: TD3TexOps;
    Unlit: TUnlitMaterialNode; { nil when the color is constant }
    Blend: TD3BlendMode;
    Parms: TD3EntityParms; { nil: the world's }
  end;

  { A lit material whose diffuse or specular stage has a color that
    changes (hell's symbols: "red (fireballTable[ time * .2 ]) * parm0"). }
  TLitSurface = record
    Material: TMaterialNode;
    Diffuse, Specular: TColorExprs;
    DiffuseScale, SpecularScale: TVector3;
    Parms: TD3EntityParms;
  end;

  { A shape drawn while a stage condition holds. }
  TConditionalShape = record
    Shape: TShapeNode;
    Switch: TSwitchNode;
    Condition: TD3Expr;
    Parms: TD3EntityParms;
  end;

  { A "deform turbulent" effect whose range / time offset / domain change. }
  TTurbulentSurface = record
    Fields: array [0..2] of TSFFloat;
    Exprs: array [0..2] of TD3Expr; { owned by the material }
    Parms: TD3EntityParms;
  end;

  { An x-ray stage: its texture (the x-ray view), the frustum's scale and
    the stage colors (not owned) added up into its color. }
  TXrayColor = array [0..3] of TD3Expr;
  TXraySurface = record
    Texture: TImageTextureNode;
    Scale: TSFFloat;
    Color: TSFVec4f;
    Colors: array of TXrayColor;
    { an xrayRenderMap stage (not drawn when the map has _scratch2 stages) }
    Window: Boolean;
  end;

  { A heat haze appearance whose scroll changes with time. }
  THazeScroll = record
    Field: TSFVec2f;
    Scroll: array [0..1] of TD3Expr; { owned by the material }
  end;

  { A surface that burns away: its alpha test's threshold (BurnEffect). }
  TBurnSurface = record
    Field: TSFFloat;
    Material: TD3Material; { not owned }
    Parms: TD3EntityParms;
    Edge: Boolean;
  end;

  { A "deform expand" / "deform move" effect whose amount changes. }
  TVertexDeformSurface = record
    Field: TSFFloat;
    Expr: TD3Expr; { owned by the material }
    Parms: TD3EntityParms;
  end;

  { A bumpy reflection whose stage color changes. }
  TReflectColor = record
    Field: TSFVec4f;
    ColorExpr: TColorExprs;
    Parms: TD3EntityParms;
  end;

  { A "deform tube" surface: its coordinate node and the original quads. }
  TTubeSurface = record
    Coord: TCoordinateNode;
    Positions: array of TVector3;
    Indexes: array of Int32;
  end;

  { Forgets registered animated surfaces whose nodes are freed (a
    scene with an animated material freed before the map: debris). }
  TNodeWatcher = class
    procedure NodeDestroyed(const Node: TX3DNode);
  end;

var
  AnimatedSurfaces: specialize TList<TAnimatedSurface>;
  LitSurfaces: specialize TList<TLitSurface>;
  HazeScrolls: specialize TList<THazeScroll>;
  XraySurfaces: specialize TList<TXraySurface>;
  XrayScale: Single = 1;
  XrayGenerationNow: Integer;
  ConditionalShapes: specialize TList<TConditionalShape>;
  TurbulentSurfaces: specialize TList<TTurbulentSurface>;
  VertexDeformSurfaces: specialize TList<TVertexDeformSurface>;
  BurnSurfaces: specialize TList<TBurnSurface>;
  ReflectColors: specialize TList<TReflectColor>;
  TubeSurfaces: specialize TList<TTubeSurface>;
  Mirrors: Integer;
  NodeWatcher: TNodeWatcher;

{ TD3EntityParms }

constructor TD3EntityParms.Create;
var
  I: Integer;
begin
  inherited Create;
  { Doom 3's defaults: white, alpha 1, the rest 0 }
  for I := 0 to 3 do
    Parms[I] := 1;
  for I := 4 to 11 do
    Parms[I] := 0;
end;

procedure TD3EntityParms.FromKeys(const Keys: TStrings);
var
  I: Integer;
  V: String;
  Parts: TStringArray;
begin
  if Keys = nil then
    Exit;
  V := Keys.Values['_color'];
  if V <> '' then
  begin
    Parts := Trim(V).Split([' '], TStringSplitOptions.ExcludeEmpty);
    for I := 0 to Min(2, High(Parts)) do
      Parms[I] := StrToFloatDef(Parts[I], 1, DefaultFormatSettings);
  end;
  for I := 0 to 11 do
  begin
    V := Keys.Values['shaderParm' + IntToStr(I)];
    if V <> '' then
      Parms[I] := StrToFloatDef(Trim(V), Parms[I], DefaultFormatSettings);
  end;
end;

function ContextFor(const Parms: TD3EntityParms; const Time: Single): TD3ExprContext;
var
  I: Integer;
begin
  Result := DefaultExprContext;
  Result.Time := Time;
  if Parms <> nil then
    for I := 0 to 11 do
      Result.Parms[I] := Parms.Parms[I];
  if Parms <> nil then
    Result.Sound := Parms.Sound;
end;

procedure TNodeWatcher.NodeDestroyed(const Node: TX3DNode);
var
  I: Integer;
begin
  for I := AnimatedSurfaces.Count - 1 downto 0 do
    if (AnimatedSurfaces[I].Transform = Node) or (AnimatedSurfaces[I].Unlit = Node) then
      AnimatedSurfaces.Delete(I);
  for I := LitSurfaces.Count - 1 downto 0 do
    if LitSurfaces[I].Material = Node then
      LitSurfaces.Delete(I);
  for I := HazeScrolls.Count - 1 downto 0 do
    if HazeScrolls[I].Field.ParentNode = Node then
      HazeScrolls.Delete(I);
  for I := XraySurfaces.Count - 1 downto 0 do
    if XraySurfaces[I].Texture = Node then
      XraySurfaces.Delete(I);
  for I := ConditionalShapes.Count - 1 downto 0 do
    if (ConditionalShapes[I].Shape = Node) or (ConditionalShapes[I].Switch = Node) then
      ConditionalShapes.Delete(I);
  for I := TurbulentSurfaces.Count - 1 downto 0 do
    if TurbulentSurfaces[I].Fields[0].ParentNode = Node then
      TurbulentSurfaces.Delete(I);
  for I := VertexDeformSurfaces.Count - 1 downto 0 do
    if VertexDeformSurfaces[I].Field.ParentNode = Node then
      VertexDeformSurfaces.Delete(I);
  for I := BurnSurfaces.Count - 1 downto 0 do
    if BurnSurfaces[I].Field.ParentNode = Node then
      BurnSurfaces.Delete(I);
  for I := ReflectColors.Count - 1 downto 0 do
    if ReflectColors[I].Field.ParentNode = Node then
      ReflectColors.Delete(I);
  for I := TubeSurfaces.Count - 1 downto 0 do
    if TubeSurfaces[I].Coord = Node then
      TubeSurfaces.Delete(I);
end;

function SurfaceContext(const Time: Single): TD3ExprContext;
begin
  { world surfaces: shader parameters 1, like Doom 3's defaults }
  Result := DefaultExprContext;
  Result.Time := Time;
end;

function EvalColor(const ColorExpr: TColorExprs; const Ctx: TD3ExprContext): TVector4;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if ColorExpr[I] <> nil then
      Result.Data[I] := ColorExpr[I].Eval(Ctx)
    else
      Result.Data[I] := 1;
end;

{ Changes with time, or with an entity's parameters. }
function ColorAnimated(const ColorExpr: TColorExprs; const Parms: TD3EntityParms): Boolean;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if (ColorExpr[I] <> nil) and
       (ColorExpr[I].UsesTime or ((Parms <> nil) and not ColorExpr[I].IsConstant)) then
      Exit(True);
  Result := False;
end;

procedure ApplyStageColor(const ColorExpr: TColorExprs; const Unlit: TUnlitMaterialNode;
  const Blend: TD3BlendMode; const Ctx: TD3ExprContext);
var
  C: TVector4;
  E: TVector3;
  T: Single;
begin
  C := EvalColor(ColorExpr, Ctx);
  E := Vector3(Max(0, C.X), Max(0, C.Y), Max(0, C.Z));
  if not TVector3.PerfectlyEquals(E, Unlit.EmissiveColor) then
    Unlit.EmissiveColor := E;
  if Blend = bmBlend then
  begin
    T := 1 - Min(1, Max(0, C.W));
    if T <> Unlit.Transparency then
      Unlit.Transparency := T;
  end;
end;

{ Whether the scene of Node is drawn (portal visibility hides area scenes
  with Visible; a node of no scene counts as shown). }
function SceneShown(const Node: TX3DNode): Boolean;
var
  S: TCastleTransform;
begin
  S := Node.Scene;
  Result := (S = nil) or (S.Visible and S.Exists);
end;

function FieldShown(const Field: TX3DField): Boolean;
begin
  Result := not (Field.ParentNode is TX3DNode) or SceneShown(TX3DNode(Field.ParentNode));
end;

function EvalScroll(const Scroll: array of TD3Expr; const Ctx: TD3ExprContext): TVector2;
var
  I: Integer;
begin
  Result := TVector2.Zero;
  for I := 0 to 1 do
    if Scroll[I] <> nil then
      Result.Data[I] := Scroll[I].Eval(Ctx);
end;

function XrayStageColor(const Surface: TXraySurface; const Time: Single; const Hidden: Boolean): TVector4;
var
  Ctx: TD3ExprContext;
  I, K: Integer;
  V: Single;
begin
  Result := TVector4.Zero;
  if Hidden then
    Exit;
  Ctx := SurfaceContext(Time);
  for I := 0 to High(Surface.Colors) do
    for K := 0 to 3 do
    begin
      if Surface.Colors[I][K] <> nil then
        V := Surface.Colors[I][K].Eval(Ctx)
      else
        V := 1;
      { the alpha of several stages isn't added: the first one's }
      if (K < 3) or (I = 0) then
        Result.Data[K] := Result.Data[K] + V;
    end;
end;

procedure UpdateXrayColors(const Time: Single);
var
  I: Integer;
  Panes: Boolean;
begin
  if XraySurfaces.Count = 0 then
    Exit;
  Panes := False;
  for I := 0 to XraySurfaces.Count - 1 do
    if not XraySurfaces[I].Window then
      Panes := True;
  for I := 0 to XraySurfaces.Count - 1 do
    XraySurfaces[I].Color.Send(XrayStageColor(XraySurfaces[I], Time, Panes and XraySurfaces[I].Window));
end;

{ A lit stage's color: each register clamped to 0..1, the material's field
  set only when it changes. }
procedure ApplyLitColor(const S: TLitSurface; const Time: Single);
var
  Ctx: TD3ExprContext;

  function Color(const Exprs: TColorExprs; const Scale: TVector3): TVector3;
  var
    I: Integer;
  begin
    Result := Scale;
    for I := 0 to 2 do
      if Exprs[I] <> nil then
        Result.Data[I] := Scale.Data[I] * Clamped(Exprs[I].Eval(Ctx), 0, 1);
  end;

var
  C: TVector3;
begin
  Ctx := ContextFor(S.Parms, Time);
  C := Color(S.Diffuse, S.DiffuseScale);
  if not TVector3.Equals(C, S.Material.DiffuseColor, 0.002) then
    S.Material.DiffuseColor := C;
  C := Color(S.Specular, S.SpecularScale);
  if not TVector3.Equals(C, S.Material.SpecularColor, 0.002) then
    S.Material.SpecularColor := C;
end;

procedure UpdateAnimatedSurfaces(const Time: Single);
var
  I, K: Integer;
  S: TAnimatedSurface;
  H: THazeScroll;
  C: TConditionalShape;
  T: TTurbulentSurface;
  Ctx, ECtx: TD3ExprContext;
  Visible: Boolean;
  M: TMatrix4;
  Cutoff: Single;
begin
  UpdateXrayColors(Time);
  Ctx := SurfaceContext(Time);
  for I := 0 to AnimatedSurfaces.Count - 1 do
  begin
    S := AnimatedSurfaces[I];
    if S.Parms <> nil then
      ECtx := ContextFor(S.Parms, Time)
    else
      ECtx := Ctx;
    { only what is drawn, and only changes: a field sent makes CGE look
      through every shape of the node's scene for its users (alphalabs1:
      37% of the frame, most of it areas hidden by portal visibility); a
      hidden one takes its value when it shows again }
    if S.Transform <> nil then
    begin
      if SceneShown(S.Transform) then
      begin
        M := TD3Material.TexMatrix(S.Ops, ECtx);
        if not TMatrix4.PerfectlyEquals(M, S.Transform.Matrix) then
          S.Transform.Matrix := M;
      end;
    end;
    if (S.Unlit <> nil) and SceneShown(S.Unlit) then
      ApplyStageColor(S.ColorExpr, S.Unlit, S.Blend, ECtx);
  end;
  for I := 0 to LitSurfaces.Count - 1 do
    if SceneShown(LitSurfaces[I].Material) then
      ApplyLitColor(LitSurfaces[I], Time);
  for I := 0 to HazeScrolls.Count - 1 do
  begin
    H := HazeScrolls[I];
    if FieldShown(H.Field) then
      H.Field.Send(EvalScroll(H.Scroll, Ctx));
  end;
  { stage "if" conditions: shown while they hold }
  for I := 0 to ConditionalShapes.Count - 1 do
  begin
    C := ConditionalShapes[I];
    Visible := C.Condition.Eval(ContextFor(C.Parms, Time)) <> 0;
    if (C.Switch.WhichChoice >= 0) <> Visible then
    begin
      if Visible then
        C.Switch.WhichChoice := 0
      else
        C.Switch.WhichChoice := -1;
      WritelnLog('Doom3Materials', 'Conditional shape %s (unlit %s): %s', [C.Shape.X3DName,
        BoolToStr(C.Shape.Appearance.Material is TUnlitMaterialNode, '1', '0'), BoolToStr(Visible, 'shown', 'hidden')]);
    end;
  end;
  { deform turbulent: its range, time offset and domain }
  for I := 0 to TurbulentSurfaces.Count - 1 do
  begin
    T := TurbulentSurfaces[I];
    if not FieldShown(T.Fields[0]) then
      Continue;
    ECtx := ContextFor(T.Parms, Time);
    for K := 0 to 2 do
      if (T.Exprs[K] <> nil) and not T.Exprs[K].IsConstant then
        T.Fields[K].Send(T.Exprs[K].Eval(ECtx));
  end;
  { deform expand / move: the amount }
  for I := 0 to VertexDeformSurfaces.Count - 1 do
    if FieldShown(VertexDeformSurfaces[I].Field) then
      VertexDeformSurfaces[I].Field.Send(VertexDeformSurfaces[I].Expr.Eval(
        ContextFor(VertexDeformSurfaces[I].Parms, Time)));
  for I := 0 to BurnSurfaces.Count - 1 do
    if FieldShown(BurnSurfaces[I].Field) then
    begin
      Cutoff := BurnSurfaces[I].Material.BurnCutoff(ContextFor(BurnSurfaces[I].Parms, Time),
        BurnSurfaces[I].Edge);
      if Cutoff <> BurnSurfaces[I].Field.Value then
        BurnSurfaces[I].Field.Send(Cutoff);
    end;
  { bumpy reflections: the stage color }
  for I := 0 to ReflectColors.Count - 1 do
    if FieldShown(ReflectColors[I].Field) then
      ReflectColors[I].Field.Send(EvalColor(ReflectColors[I].ColorExpr,
        ContextFor(ReflectColors[I].Parms, Time)));
end;

function D3QuadWinding(const Points: array of TVector3; const Indexes: array of Int32;
  out Corners: TD3Vector3Array; out Normal: TVector3): Boolean;

  function Same(const A, B: TVector3): Boolean;
  begin
    Result := TVector3.Equals(A, B, 0.01);
  end;

var
  I, J, Fourth, Edge: Integer;
  T: array [0..5] of TVector3;
  Shared: array [0..2] of Boolean;
begin
  Result := False;
  Corners := nil;
  Normal := TVector3.Zero;
  if Length(Indexes) <> 6 then
    Exit;
  for I := 0 to 5 do
    T[I] := Points[Indexes[I]];
  { the second triangle's corner that the first doesn't have }
  Fourth := -1;
  for I := 3 to 5 do
    if not (Same(T[I], T[0]) or Same(T[I], T[1]) or Same(T[I], T[2])) then
    begin
      if Fourth >= 0 then
        Exit;
      Fourth := I;
    end;
  if Fourth < 0 then
    Exit;
  { it goes between the two corners both triangles have }
  Edge := -1;
  for I := 0 to 2 do
  begin
    Shared[I] := False;
    for J := 3 to 5 do
      if Same(T[I], T[J]) then
        Shared[I] := True;
  end;
  for I := 0 to 2 do
    if Shared[I] and Shared[(I + 1) mod 3] then
      Edge := I;
  if Edge < 0 then
    Exit;
  SetLength(Corners, 4);
  Corners[0] := T[Edge];
  Corners[1] := T[Fourth];
  Corners[2] := T[(Edge + 1) mod 3];
  Corners[3] := T[(Edge + 2) mod 3];
  { Doom 3's triangles are clockwise seen from the front }
  Normal := TVector3.CrossProduct(T[2] - T[0], T[1] - T[0]).Normalize;
  Result := not Normal.IsZero(0.001);
end;

const
  { R_FlareDeform in eye space (the eye is at 0, 0, 0). Every vertex knows
    its corner (its position), the corners before and after it and which of
    the border's three directions it goes (-1: the corner itself) }
  FlareVertexCode =
    'attribute vec4 d3_flare_prev;' + LineEnding +
    'attribute vec4 d3_flare_next;' + LineEnding +
    'attribute vec4 d3_flare_normal;' + LineEnding +
    'attribute vec4 d3_flare_center;' + LineEnding +
    'uniform mat4 castle_ModelViewMatrix;' + LineEnding +
    'varying vec2 d3_flare_color;' + LineEnding +
    'void PLUG_vertex_eye_space(inout vec4 vertex_eye, inout vec3 normal_eye)' + LineEnding +
    '{' + LineEnding +
    '  vec3 p = vertex_eye.xyz;' + LineEnding +
    '  vec3 n = normalize((castle_ModelViewMatrix * vec4(d3_flare_normal.xyz, 0.0)).xyz);' + LineEnding +
    '  vec3 center = (castle_ModelViewMatrix * vec4(d3_flare_center.xyz, 1.0)).xyz;' + LineEnding +
    '  float kind = d3_flare_prev.w;' + LineEnding +
    '  float dist = -dot(p, n);' + LineEnding +
    '  d3_flare_color = vec2(kind < -0.5 ? 1.0 : 0.0, clamp(dot(normalize(-center), n) * 8.0, 0.0, 1.0));' + LineEnding +
    '  if (dist <= 0.0)' + LineEnding +
    '  {' + LineEnding +
    '    vertex_eye = vec4(center, 1.0);' + LineEnding +
    '    d3_flare_color = vec2(0.0);' + LineEnding +
    '    return;' + LineEnding +
    '  }' + LineEnding +
    '  if (kind < -0.5) return;' + LineEnding +
    '  vec3 to_eye = normalize(p);' + LineEnding +
    '  vec3 d_next = -normalize(cross(to_eye, normalize((castle_ModelViewMatrix * vec4(d3_flare_next.xyz, 1.0)).xyz)));' + LineEnding +
    '  vec3 d_prev = normalize(cross(to_eye, normalize((castle_ModelViewMatrix * vec4(d3_flare_prev.xyz, 1.0)).xyz)));' + LineEnding +
    '  vec3 dir = d_prev;' + LineEnding +
    '  if (kind > 1.5) dir = d_next; else' + LineEnding +
    '  if (kind > 0.5) dir = normalize(d_prev + d_next);' + LineEnding +
    '  vec3 v = p + d3_flare_next.w * dir;' + LineEnding +
    '  float len = length(v);' + LineEnding +
    '  float new_len = -dist / dot(v / len, n);' + LineEnding +
    '  if (new_len > 0.0 && new_len < len) v = v / len * new_len;' + LineEnding +
    '  vertex_eye = vec4(v, 1.0);' + LineEnding +
    '}';
  { the _quadratic image (R_QuadraticImage) across the border }
  FlareQuadraticCode =
    'varying vec2 d3_flare_color;' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  float q = min(d3_flare_color.x + 0.03, 1.0);' + LineEnding +
    '  fragment_color.rgb *= q * q * d3_flare_color.y;' + LineEnding +
    '}';
  FlareFadeCode =
    'varying vec2 d3_flare_color;' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  fragment_color.rgb *= d3_flare_color.y;' + LineEnding +
    '}';

function FlareShapeNode(const Corners: TD3Vector3Array; const Normal: TVector3;
  const MaterialName: String; const Parms: TD3EntityParms): TShapeNode;
const
  { R_FlareDeform's triangles: 0..3 the corners, 4 + 3 * corner + direction
    the border }
  Triangles: array [0..53] of Int32 = (
    0, 4, 5, 0, 5, 6, 0, 6, 7, 0, 7, 1, 1, 7, 8, 1, 8, 9,
    15, 4, 0, 15, 0, 3, 3, 0, 1, 3, 1, 2, 2, 1, 9, 2, 9, 10,
    14, 15, 3, 14, 3, 13, 13, 3, 2, 13, 2, 12, 12, 2, 11, 11, 2, 10);

  function Attribute(const Name: String; const Values: array of TVector4): TFloatVertexAttributeNode;
  var
    I, J: Integer;
  begin
    Result := TFloatVertexAttributeNode.Create;
    Result.NameField := Name;
    Result.NumComponents := 4;
    for I := 0 to High(Values) do
      for J := 0 to 3 do
        Result.FdValue.Items.Add(Values[I].Data[J]);
  end;

var
  M: TD3Material;
  Size, Kind: Single;
  I, C: Integer;
  Center: TVector3;
  Points: array [0..15] of TVector3;
  UVs: array [0..15] of TVector2;
  Prev, Next, Normals, Centers: array [0..15] of TVector4;
  Coord: TCoordinateNode;
  TexCoord: TTextureCoordinateNode;
  Geometry: TIndexedTriangleSetNode;
  Effect: TEffectNode;
  Vert, Frag: TEffectPartNode;
  Box: TBox3D;
begin
  M := Decls.Material(MaterialName);
  Size := 0;
  if M.DeformParms[0] <> nil then
    Size := M.DeformParms[0].Eval(ContextFor(Parms, 0));
  Center := (Corners[0] + Corners[1] + Corners[2] + Corners[3]) / 4;
  Box := TBox3D.Empty;
  for I := 0 to 15 do
  begin
    if I < 4 then
    begin
      C := I;
      Kind := -1;
      UVs[I] := Vector2(0.5, 0.5);
    end else
    begin
      C := (I - 4) div 3;
      Kind := (I - 4) mod 3;
      UVs[I] := Vector2(0, 0.5);
    end;
    Points[I] := Corners[C];
    Prev[I] := Vector4(Corners[(C + 3) mod 4], Kind);
    Next[I] := Vector4(Corners[(C + 1) mod 4], Size);
    Normals[I] := Vector4(Normal, 0);
    Centers[I] := Vector4(Center, 0);
    Box.Include(Corners[C]);
  end;
  Coord := TCoordinateNode.Create;
  Coord.SetPoint(Points);
  TexCoord := TTextureCoordinateNode.Create;
  TexCoord.SetPoint(UVs);
  Geometry := TIndexedTriangleSetNode.Create;
  Geometry.Coord := Coord;
  Geometry.TexCoord := TexCoord;
  Geometry.SetIndex(Triangles);
  Geometry.Solid := False;
  Geometry.SetAttrib([
    Attribute('d3_flare_prev', Prev), Attribute('d3_flare_next', Next),
    Attribute('d3_flare_normal', Normals), Attribute('d3_flare_center', Centers)]);
  Result := TShapeNode.Create;
  Result.Geometry := Geometry;
  Result.Appearance := MaterialAppearance(MaterialName, Parms);
  Result.Appearance.ShadowCaster := False;
  Result.Collision := scNone;
  { what the shader can reach, for the culling }
  Result.BBox := Box.Grow(Max(Size, 0) + 1);
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Effect.SharedUniforms := True;
  Vert := TEffectPartNode.Create;
  Vert.ShaderType := stVertex;
  Vert.Contents := FlareVertexCode;
  Frag := TEffectPartNode.Create;
  Frag.ShaderType := stFragment;
  if SameText(M.StageImage, '_quadratic') then
    Frag.Contents := FlareQuadraticCode
  else
    Frag.Contents := FlareFadeCode;
  Effect.SetParts([Vert, Frag]);
  Result.Appearance.FdEffects.Add(Effect);
end;

function BurnEffect(const App: TAppearanceNode; out Cutoff: TSFFloat): TEffectNode;
var
  Frag: TEffectPartNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.SharedUniforms := True;
  Cutoff := TSFFloat.Create(Result, True, 'd3_burn_cutoff', 0.01);
  Result.AddCustomField(Cutoff);
  Frag := TEffectPartNode.Create;
  Frag.ShaderType := stFragment;
  Frag.Contents :=
    'uniform float d3_burn_cutoff;' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  if (fragment_color.a < d3_burn_cutoff)' + LineEnding +
    '    discard;' + LineEnding +
    '}' + LineEnding;
  Result.SetParts([Frag]);
  { added to the effects the appearance has (e.g. CompressedNormalEffect):
    sending them again with SetEffects would first clear the field, and that
    frees the nodes it was their last parent of (an access violation when
    an imp burned with a compressed normal map) }
  App.FdEffects.Add(Result);
  App.FdEffects.Changed;
end;

function BurnEdgeOverlay(const M: TD3Material; const Index: Integer): Boolean;
begin
  Result := (Length(M.BurnStages) > 0) and (Index = 0) and (M.DiffuseImage <> '') and
    (M.StageImage = M.BurnImage);
end;

procedure BurnSurface(const App: TAppearanceNode; const M: TD3Material;
  const Parms: TD3EntityParms; const Edge: Boolean);
var
  S: TBurnSurface;
  Effect: TEffectNode;
begin
  if not Edge then
  begin
    if not (App.Material is TMaterialNode) or
       not (TMaterialNode(App.Material).DiffuseTexture is TImageTextureNode) then
      Exit;
    SetDiffuseImage(TImageTextureNode(TMaterialNode(App.Material).DiffuseTexture),
      ImageProgramUrl('castlealphafrom(' + M.DiffuseImage + ',' + M.BurnImage + ')', ikColor));
  end;
  { the appearance's own test stays low, the threshold is the uniform }
  App.AlphaMode := amMask;
  App.AlphaCutoff := 0.001;
  Effect := BurnEffect(App, S.Field);
  S.Material := M;
  S.Parms := Parms;
  S.Edge := Edge;
  S.Field.Value := M.BurnCutoff(ContextFor(Parms, 0), Edge);
  Effect.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
  BurnSurfaces.Add(S);
end;

function ConditionalShapeNode(const Shape: TShapeNode; const Condition: TD3Expr;
  const Parms: TD3EntityParms): TAbstractChildNode;
var
  C: TConditionalShape;
begin
  Result := Shape;
  if (Shape = nil) or (Condition = nil) then
    Exit;
  C.Shape := Shape;
  C.Switch := TSwitchNode.Create;
  C.Switch.AddChildren(Shape);
  if Condition.Eval(ContextFor(Parms, 0)) <> 0 then
    C.Switch.WhichChoice := 0
  else
    C.Switch.WhichChoice := -1;
  C.Condition := Condition;
  C.Parms := Parms;
  C.Switch.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
  ConditionalShapes.Add(C);
  Result := C.Switch;
end;

function BaseStageCondition(const M: TD3Material): TD3Expr;
begin
  if M.DiffuseImage <> '' then
    Result := M.DiffuseCondition
  else
    Result := M.StageCondition;
end;

function OverlayStageCondition(const M: TD3Material; const Index: Integer): TD3Expr;
var
  I: Integer;
begin
  I := Index;
  if (M.DiffuseImage <> '') and (M.StageImage <> '') then
  begin
    if I = 0 then
      Exit(M.StageCondition);
    Dec(I);
  end;
  if (I >= 0) and (I <= High(M.ExtraStages)) then
    Result := M.ExtraStages[I].Condition
  else
    Result := nil;
end;

function ConditionalShapeCount: Integer;
begin
  Result := ConditionalShapes.Count;
end;

procedure ClearAnimatedSurfaces;
begin
  AnimatedSurfaces.Clear;
  LitSurfaces.Clear;
  HazeScrolls.Clear;
  XraySurfaces.Clear;
  Inc(XrayGenerationNow);
  ConditionalShapes.Clear;
  TurbulentSurfaces.Clear;
  VertexDeformSurfaces.Clear;
  BurnSurfaces.Clear;
  ReflectColors.Clear;
  TubeSurfaces.Clear;
end;

function AnimatedSurfaceCount: Integer;
begin
  Result := AnimatedSurfaces.Count;
end;

{ Texture matrix and animated colors of an appearance. }
procedure SetupStage(const App: TAppearanceNode; const ColorExpr: TColorExprs;
  const Blend: TD3BlendMode; const Ops: TD3TexOps; const Unlit: TUnlitMaterialNode;
  const Parms: TD3EntityParms = nil);
var
  Ctx: TD3ExprContext;
  Anim: TAnimatedSurface;
  Transform: TTextureTransformMatrix3DNode;
begin
  Ctx := ContextFor(Parms, 0);
  Transform := nil;
  if Length(Ops) > 0 then
  begin
    Transform := TTextureTransformMatrix3DNode.Create;
    Transform.Matrix := TD3Material.TexMatrix(Ops, Ctx);
    App.TextureTransform := Transform;
  end;
  if Unlit <> nil then
    ApplyStageColor(ColorExpr, Unlit, Blend, Ctx);
  Anim.ColorExpr := ColorExpr;
  Anim.Ops := Ops;
  Anim.Blend := Blend;
  Anim.Transform := nil;
  Anim.Unlit := nil;
  Anim.Parms := Parms;
  if (Transform <> nil) and TD3Material.TexOpsAnimated(Ops) then
    Anim.Transform := Transform;
  if (Unlit <> nil) and ColorAnimated(ColorExpr, Parms) then
    Anim.Unlit := Unlit;
  if (Anim.Transform <> nil) or (Anim.Unlit <> nil) then
  begin
    if Anim.Transform <> nil then
      Anim.Transform.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    if Anim.Unlit <> nil then
      Anim.Unlit.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    AnimatedSurfaces.Add(Anim);
  end;
end;

{ The effect of an appearance whose normal map is a compressed copy
  (CompressedNormalUrl): no uniforms, so all of them share their shader
  programs (a node each: an Effect node must not be in two scenes). }
function CompressedNormalEffect: TEffectNode;
var
  Part: TEffectPartNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := CompressedNormalDecodeCode;
  Result.SetParts([Part]);
end;

{ Doom 3 computes the vector to the light per vertex, in the vertex's
  tangent space (interaction.vertex: dot(tangent, toLight)...), and the
  rasterizer interpolates it: on a large triangle with smoothed normals
  near a light, that differs from the per pixel direction (erebus5's door,
  26 units from its lamp: up to 1.5 times as bright per pixel). The
  interpolated vector is interp(TBN)^T * light - interp(TBN^T * vertex)
  (the light is the same for every vertex), so this effect passes the
  vertex's TBN and TBN^T * vertex (eye space) on, and each light's code
  (Doom3LightEffects, d3_tl_on) scales its light by Doom 3's cosine over
  CGE's. No uniforms: every appearance shares the programs. }
function VertexLightDirEffect(const Shininess: String): TEffectNode;
const
  VertexCode =
    '#ifndef GL_ES' + LineEnding +
    'attribute vec4 castle_Tangent;' + LineEnding +
    'uniform mat3 castle_NormalMatrix;' + LineEnding +
    '#endif' + LineEnding +
    'varying vec3 d3_tl_q;' + LineEnding +
    'varying vec3 d3_tl_t;' + LineEnding +
    'varying vec3 d3_tl_b;' + LineEnding +
    'varying vec3 d3_tl_n;' + LineEnding +
    'varying vec3 d3_tl_v;' + LineEnding +
    'void PLUG_vertex_eye_space_extended(const in vec4 vertex_eye, const in vec3 normal_eye, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  vec3 t = castle_NormalMatrix * castle_Tangent.xyz;' + LineEnding +
    '  vec3 b = castle_NormalMatrix * (cross(normal_object, castle_Tangent.xyz) * castle_Tangent.w);' + LineEnding +
    '  vec3 n = castle_NormalMatrix * normal_object;' + LineEnding +
    '  t = dot(t, t) > 1e-8 ? normalize(t) : vec3(0.0);' + LineEnding +
    '  b = dot(b, b) > 1e-8 ? normalize(b) : vec3(0.0);' + LineEnding +
    '  n = dot(n, n) > 1e-8 ? normalize(n) : vec3(0.0);' + LineEnding +
    '  d3_tl_t = t;' + LineEnding +
    '  d3_tl_b = b;' + LineEnding +
    '  d3_tl_n = n;' + LineEnding +
    '  d3_tl_q = vec3(dot(t, vertex_eye.xyz), dot(b, vertex_eye.xyz), dot(n, vertex_eye.xyz));' + LineEnding +
    { the vertex's direction to the eye in its tangent space (the view's
      half of Doom 3's half angle vector, made at the vertexes) }
    '  vec3 v = dot(vertex_eye.xyz, vertex_eye.xyz) > 1e-8 ? -normalize(vertex_eye.xyz) : vec3(0.0);' + LineEnding +
    '  d3_tl_v = vec3(dot(t, v), dot(b, v), dot(n, v));' + LineEnding +
    '}' + LineEnding;
  FragmentCode =
    'varying vec3 d3_tl_v;' + LineEnding +
    'vec3 d3_tl_vf;' + LineEnding +
    'float d3_tl_shin;' + LineEnding +
    'varying vec3 d3_tl_q;' + LineEnding +
    'varying vec3 d3_tl_t;' + LineEnding +
    'varying vec3 d3_tl_b;' + LineEnding +
    'varying vec3 d3_tl_n;' + LineEnding +
    'float d3_tl_on;' + LineEnding +
    'vec3 d3_tl_qf;' + LineEnding +
    'mat3 d3_tl_tbn;' + LineEnding +
    'vec3 d3_tl_fn;' + LineEnding +
    'void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye_fragment)' + LineEnding +
    '{' + LineEnding +
    '  d3_tl_qf = d3_tl_q;' + LineEnding +
    { the triangle's plane (the lights' facing test, Doom3LightEffects),
      here in the main code: derivatives need the whole quad. Env
      CD3_LIGHT_FACING=0 leaves it 0 (no test). }
    'D3_TL_FACING' + LineEnding +

    '  d3_tl_vf = d3_tl_v;' + LineEnding +
    '  d3_tl_shin = D3_TL_SHININESS;' + LineEnding +
    '  d3_tl_tbn = mat3(d3_tl_t, d3_tl_b, d3_tl_n);' + LineEnding +
    '  d3_tl_on = (dot(d3_tl_t, d3_tl_t) > 0.25 && dot(d3_tl_n, d3_tl_n) > 0.25) ? 1.0 : 0.0;' + LineEnding +
    '}' + LineEnding;
var
  V, F: TEffectPartNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  V := TEffectPartNode.Create;
  V.ShaderType := stVertex;
  V.Contents := VertexCode;
  F := TEffectPartNode.Create;
  F.ShaderType := stFragment;
  F.Contents := StringReplace(FragmentCode, 'D3_TL_SHININESS', Shininess, []);
  if (GetEnvironmentVariable('CD3_LIGHT_FACING') <> '0') and not D3NoLightFacing then
    F.Contents := StringReplace(F.Contents, 'D3_TL_FACING',
      '#ifndef GL_ES' + LineEnding +
      '  d3_tl_fn = cross(dFdx(vertex_eye.xyz), dFdy(vertex_eye.xyz));' + LineEnding +
      '#else' + LineEnding +
      '  d3_tl_fn = vec3(0.0);' + LineEnding +
      '#endif' + LineEnding, [])
  else
    F.Contents := StringReplace(F.Contents, 'D3_TL_FACING', '  d3_tl_fn = vec3(0.0);' + LineEnding, []);
  Result.SetParts([V, F]);
end;

function MakeTexture(const Url: String): TImageTextureNode;
var
  Props: TTexturePropertiesNode;
begin
  Result := TImageTextureNode.Create;
  Result.SetUrl([Url]);
  Result.RepeatS := True;
  Result.RepeatT := True;
  if D3Anisotropy > 1 then
  begin
    { the default filters (mipmaps), sharper at a slant; CGE's default
      without a TextureProperties node is an anisotropy of 1 }
    Props := TTexturePropertiesNode.Create;
    Props.AnisotropicDegree := D3Anisotropy;
    Result.TextureProperties := Props;
  end;
end;

{ A lit surface's diffuse map: Doom 3 BFG's own YCoCg texels, decoded by
  an effect of the texture, when it has them (BfgYCoCgUrl). }
function MakeDiffuseTexture(const Url: String): TImageTextureNode;
var
  YCoCg: String;
  Effect: TEffectNode;
  Part: TEffectPartNode;
begin
  YCoCg := BfgYCoCgUrl(Url);
  if YCoCg = '' then
    Exit(MakeTexture(Url));
  Result := MakeTexture(YCoCg);
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := BfgYCoCgDecodeCode;
  Effect.SetParts([Part]);
  Result.FdEffects.Add(Effect);
end;

procedure SetDiffuseImage(const Texture: TImageTextureNode; const Url: String);
begin
  Texture.FdEffects.Clear;
  Texture.SetUrl([Url]);
end;

procedure ClampTexture(const Texture: TImageTextureNode);
begin
  Texture.RepeatS := False;
  Texture.RepeatT := False;
  if Texture.TextureProperties <> nil then
  begin
    Texture.TextureProperties.BoundaryModeS := bmClampToEdge;
    Texture.TextureProperties.BoundaryModeT := bmClampToEdge;
  end;
end;


function PortalSkyAppearance: TAppearanceNode;
var
  Unlit: TUnlitMaterialNode;
  DepthMode: TDepthModeNode;
begin
  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(0, 0, 0);
  Result.Material := Unlit;
  DepthMode := TDepthModeNode.Create;
  DepthMode.ColorWrite := False;
  Result.DepthMode := DepthMode;
  Result.ShadowCaster := False;
end;

function GuiAppearance(const Url: String): TAppearanceNode;
var
  Unlit: TUnlitMaterialNode;
  Texture: TImageTextureNode;
begin
  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(1, 1, 1);
  Texture := MakeTexture(Url);
  ClampTexture(Texture);
  Unlit.EmissiveTexture := Texture;
  Result.Material := Unlit;
  Result.AlphaMode := amOpaque;
  Result.ShadowCaster := False;
end;

{ The appearance's alpha mode and blend function for a stage blend mode
  (opaque stages with an alpha test are masked). }
procedure ApplyBlendMode(const App: TAppearanceNode; const BlendMode: TD3BlendMode;
  const AlphaTest: Single); forward;

{ An unlit stage: emissive texture, blend mode, texture matrix and color. }
const
  { a stage weighed by a maskcolor stage's alpha (gl_dst_alpha, gl_one):
    the mask read at the untransformed texture coordinates (the stage's
    own image may scroll), its alpha the stage's weight }
  MaskVertexCode =
    'attribute vec4 castle_MultiTexCoord0;' + LineEnding +
    'varying vec2 d3_mask_uv;' + LineEnding +
    'void PLUG_vertex_object_space(const in vec4 vertex_object, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  d3_mask_uv = castle_MultiTexCoord0.st;' + LineEnding +
    '}';
  MaskFragmentCode =
    'uniform sampler2D d3_mask;' + LineEnding +
    'varying vec2 d3_mask_uv;' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  fragment_color.a = texture2D(d3_mask, d3_mask_uv).a;' + LineEnding +
    '}';

procedure AddMaskEffect(const App: TAppearanceNode; const MaskImage: String);
var
  Effect: TEffectNode;
  Vert, Frag: TEffectPartNode;
  Url: String;
begin
  Url := BfgPlainUrl(ImageProgramUrl(MaskImage, ikColor));
  if Url = '' then
    Exit;
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  { one program for every masked stage (CGE change AD) }
  Effect.SharedUniforms := True;
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'd3_mask', [TAbstractTextureNode], MakeTexture(Url)));
  Vert := TEffectPartNode.Create;
  Vert.ShaderType := stVertex;
  Vert.Contents := MaskVertexCode;
  Frag := TEffectPartNode.Create;
  Frag.ShaderType := stFragment;
  Frag.Contents := MaskFragmentCode;
  Effect.SetParts([Vert, Frag]);
  App.FdEffects.Add(Effect);
end;

procedure StageInto(const App: TAppearanceNode; const Image: String; const BlendMode: TD3BlendMode;
  const ColorExpr: TColorExprs; const Ops: TD3TexOps; const AlphaTest: Single;
  const Parms: TD3EntityParms = nil; const MaskImage: String = '');
var
  Unlit: TUnlitMaterialNode;
  Url: String;
begin
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(1, 1, 1);
  Url := ImageProgramUrl(Image, ikColor);
  if Url <> '' then
    Unlit.EmissiveTexture := MakeTexture(Url);
  App.Material := Unlit;
  SetupStage(App, ColorExpr, BlendMode, Ops, Unlit, Parms);
  ApplyBlendMode(App, BlendMode, AlphaTest);
  if MaskImage <> '' then
    AddMaskEffect(App, MaskImage);
end;

procedure ApplyBlendMode(const App: TAppearanceNode; const BlendMode: TD3BlendMode;
  const AlphaTest: Single);
var
  Blend: TBlendModeNode;
begin
  case BlendMode of
    bmOpaque:
      if AlphaTest >= 0 then
      begin
        App.AlphaMode := amMask;
        App.AlphaCutoff := Max(0.01, AlphaTest);
      end else
        App.AlphaMode := amOpaque;
    bmBlend:
      App.AlphaMode := amBlend;
    bmAdd:
      begin
        App.AlphaMode := amBlend;
        Blend := TBlendModeNode.Create;
        Blend.SrcFactor := bsOne;
        Blend.DestFactor := bdOne;
        App.BlendMode := Blend;
      end;
    bmFilter:
      begin
        App.AlphaMode := amBlend;
        Blend := TBlendModeNode.Create;
        Blend.SrcFactor := bsDstColor;
        Blend.DestFactor := bdZero;
        App.BlendMode := Blend;
      end;
    bmInverseFilter:
      begin
        App.AlphaMode := amBlend;
        Blend := TBlendModeNode.Create;
        Blend.SrcFactor := bsZero;
        Blend.DestFactor := bdOneMinusSrcColor;
        App.BlendMode := Blend;
      end;
    bmAddAlpha:
      begin
        App.AlphaMode := amBlend;
        Blend := TBlendModeNode.Create;
        Blend.SrcFactor := bsSrcAlpha;
        Blend.DestFactor := bdOne;
        App.BlendMode := Blend;
      end;
  end;
end;

{ Doom 3 draws the next stages of a material on the same triangles
  with the depth test "less or equal". Blended stages are rendered after
  all opaque shapes, so "lequal" is enough; opaque (alpha-tested) stages
  may be rendered before their surface, so they are also moved towards
  the camera in the depth buffer (polygon offset), one step per stage. }
procedure StageDepthMode(const App: TAppearanceNode; const Index: Integer; const M: TD3Material);
var
  DepthMode: TDepthModeNode;
begin
  DepthMode := TDepthModeNode.Create;
  DepthMode.DepthFunc := dmfLessEqual;
  if App.AlphaMode <> amBlend then
    DepthMode.PolygonOffset := Vector2(-1, -(Index + 1))
  else
  if M.PolygonOffset <> 0 then
    DepthMode.PolygonOffset := Vector2(-1, -2 * M.PolygonOffset - Index);
  App.DepthMode := DepthMode;
end;

{ "polygonOffset": the whole surface is moved a little towards the viewer
  in the depth buffer (decals over walls), like Doom 3's
  glPolygonOffset( -1, -2 * value ). }
procedure ApplyPolygonOffset(const App: TAppearanceNode; const M: TD3Material);
var
  DepthMode: TDepthModeNode;
begin
  if M.PolygonOffset = 0 then
    Exit;
  DepthMode := TDepthModeNode.Create;
  DepthMode.DepthFunc := dmfLessEqual;
  DepthMode.PolygonOffset := Vector2(-1, -2 * M.PolygonOffset);
  App.DepthMode := DepthMode;
end;

const
  { "deform turbulent": Doom 3's R_TurbulentDeform moves every vertex's
    texture coordinates by the table of a value made from its position,
    the time offset and the domain; here per fragment (the table is a
    texture, read with wrapping like TableLookup) }
  TurbulentVertexCode =
    'varying float d3_turb_f;' + LineEnding +
    'void PLUG_vertex_object_space(const in vec4 vertex_object, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  /* Doom 3 x, y, z are CGE x, -z, y */' + LineEnding +
    '  d3_turb_f = vertex_object.x * 0.003 - vertex_object.z * 0.007 + vertex_object.y * 0.011;' + LineEnding +
    '}';
  TurbulentFragmentCode =
    'uniform sampler2D d3_turb_table;' + LineEnding +
    'uniform float d3_turb_range;' + LineEnding +
    'uniform float d3_turb_timeofs;' + LineEnding +
    'uniform float d3_turb_domain;' + LineEnding +
    'uniform float d3_turb_scale;' + LineEnding +
    'uniform float d3_turb_min;' + LineEnding +
    'uniform float d3_turb_half;' + LineEnding +
    'varying float d3_turb_f;' + LineEnding +
    'float d3_turb_lookup(float f)' + LineEnding +
    '{' + LineEnding +
    '  return texture2D(d3_turb_table, vec2(f + d3_turb_half, 0.5)).r * d3_turb_scale + d3_turb_min;' + LineEnding +
    '}' + LineEnding +
    'void PLUG_texture_coord_shift(inout vec2 tex_coord)' + LineEnding +
    '{' + LineEnding +
    '  float f = d3_turb_timeofs + d3_turb_domain * d3_turb_f + d3_turb_timeofs;' + LineEnding +
    '  tex_coord.x += d3_turb_range * d3_turb_lookup(f);' + LineEnding +
    '  /* CGE''s v is 1 - t */' + LineEnding +
    '  tex_coord.y -= d3_turb_range * d3_turb_lookup(f + 0.5);' + LineEnding +
    '}';

procedure ApplyTurbulentDeform(const App: TAppearanceNode; const M: TD3Material;
  const Parms: TD3EntityParms);
var
  Table: TD3Table;
  Effect: TEffectNode;
  Vert, Frag: TEffectPartNode;
  Image: TGrayscaleImage;
  Texture: TPixelTextureNode;
  Props: TTexturePropertiesNode;
  I, N: Integer;
  MinV, MaxV: Single;
  T: TTurbulentSurface;
  Ctx: TD3ExprContext;
  Values: array [0..2] of Single;
begin
  if M.Deform <> 'turbulent' then
    Exit;
  Table := Decls.Table(M.DeformTable);
  if (Table = nil) or (Length(Table.Values) < 2) then
    Exit;
  N := Length(Table.Values) - 1;
  MinV := Table.Values[0];
  MaxV := Table.Values[0];
  for I := 0 to N - 1 do
  begin
    MinV := Min(MinV, Table.Values[I]);
    MaxV := Max(MaxV, Table.Values[I]);
  end;
  if MaxV - MinV < 0.0001 then
    MaxV := MinV + 1;
  Image := TGrayscaleImage.Create(N, 1);
  for I := 0 to N - 1 do
    Image.Pixels[I] := Round(EnsureRange((Table.Values[I] - MinV) / (MaxV - MinV), 0, 1) * 255);
  Texture := TPixelTextureNode.Create;
  Texture.FdImage.Value := Image;
  Texture.RepeatS := True;
  Texture.RepeatT := True;
  Props := TTexturePropertiesNode.Create;
  if Table.Snap then
  begin
    Props.MagnificationFilter := magNearest;
    Props.MinificationFilter := minNearest;
  end else
  begin
    Props.MagnificationFilter := magLinear;
    Props.MinificationFilter := minLinear;
  end;
  Props.GuiTexture := True;
  Texture.TextureProperties := Props;

  Ctx := ContextFor(Parms, 0);
  for I := 0 to 2 do
    if M.DeformParms[I] <> nil then
      Values[I] := M.DeformParms[I].Eval(Ctx)
    else
      Values[I] := 0;
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Effect.SharedUniforms := True;
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'd3_turb_table', [TAbstractTextureNode], Texture));
  T.Fields[0] := TSFFloat.Create(Effect, True, 'd3_turb_range', Values[0]);
  T.Fields[1] := TSFFloat.Create(Effect, True, 'd3_turb_timeofs', Values[1]);
  T.Fields[2] := TSFFloat.Create(Effect, True, 'd3_turb_domain', Values[2]);
  for I := 0 to 2 do
    Effect.AddCustomField(T.Fields[I]);
  Effect.AddCustomField(TSFFloat.Create(Effect, True, 'd3_turb_scale', MaxV - MinV));
  Effect.AddCustomField(TSFFloat.Create(Effect, True, 'd3_turb_min', MinV));
  Effect.AddCustomField(TSFFloat.Create(Effect, True, 'd3_turb_half', 0.5 / N));
  Vert := TEffectPartNode.Create;
  Vert.ShaderType := stVertex;
  Vert.Contents := TurbulentVertexCode;
  Frag := TEffectPartNode.Create;
  Frag.ShaderType := stFragment;
  Frag.Contents := TurbulentFragmentCode;
  Effect.SetParts([Vert, Frag]);
  App.SetEffects([Effect]);

  for I := 0 to 2 do
    T.Exprs[I] := M.DeformParms[I];
  T.Parms := Parms;
  if ((T.Exprs[0] <> nil) and not T.Exprs[0].IsConstant) or
     ((T.Exprs[1] <> nil) and not T.Exprs[1].IsConstant) or
     ((T.Exprs[2] <> nil) and not T.Exprs[2].IsConstant) then
  begin
    Effect.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    TurbulentSurfaces.Add(T);
  end;
end;

const
  { "deform expand <amount>": every vertex moves along its normal by the
    amount (R_ExpandDeform); "deform move <amount>": along Doom 3's x axis,
    which is CGE's x (R_MoveDeform). In the vertex shader, so shadow
    volumes and collisions keep the plain surface. }
  ExpandVertexCode =
    'uniform float d3_deform_amount;' + LineEnding +
    'void PLUG_vertex_object_space(inout vec4 vertex_object, inout vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  vertex_object.xyz += normal_object * d3_deform_amount;' + LineEnding +
    '}';
  MoveVertexCode =
    'uniform float d3_deform_amount;' + LineEnding +
    'void PLUG_vertex_object_space(inout vec4 vertex_object, inout vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  vertex_object.x += d3_deform_amount;' + LineEnding +
    '}';

procedure ApplyVertexDeform(const App: TAppearanceNode; const M: TD3Material;
  const Parms: TD3EntityParms);
var
  Effect: TEffectNode;
  Vert: TEffectPartNode;
  D: TVertexDeformSurface;
  Amount: Single;
begin
  if (M.Deform <> 'expand') and (M.Deform <> 'move') then
    Exit;
  if M.DeformParms[0] <> nil then
    Amount := M.DeformParms[0].Eval(ContextFor(Parms, 0))
  else
    Amount := 0;
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Effect.SharedUniforms := True;
  D.Field := TSFFloat.Create(Effect, True, 'd3_deform_amount', Amount);
  Effect.AddCustomField(D.Field);
  Vert := TEffectPartNode.Create;
  Vert.ShaderType := stVertex;
  if M.Deform = 'expand' then
    Vert.Contents := ExpandVertexCode
  else
    Vert.Contents := MoveVertexCode;
  Effect.SetParts([Vert]);
  App.SetEffects([Effect]);
  if (M.DeformParms[0] <> nil) and not M.DeformParms[0].IsConstant then
  begin
    D.Expr := M.DeformParms[0];
    D.Parms := Parms;
    Effect.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    VertexDeformSurfaces.Add(D);
  end;
end;

{ The shader deforms of a material's stages (turbulent, expand, move). }
procedure ApplyDeformEffects(const App: TAppearanceNode; const M: TD3Material;
  const Parms: TD3EntityParms);
begin
  ApplyTurbulentDeform(App, M, Parms);
  ApplyVertexDeform(App, M, Parms);
end;

{ "deform tube" ------------------------------------------------------------ }

procedure TubePositions(const Positions: array of TVector3; const Indexes: array of Int32;
  const LocalView: TVector3; var Result: array of TVector3);
const
  { the edges of a quad's two triangles (R_TubeDeform's edgeVerts) }
  EdgeVerts: array [0..5, 0..1] of Integer = ((0, 1), (1, 2), (2, 0), (3, 4), (4, 5), (5, 3));
var
  I, J, I1, I2: Integer;
  Lengths: array [0..1] of Single;
  Nums: array [0..1] of Integer;
  Mid: array [0..1] of TVector3;
  Major, Minor, Dir: TVector3;
  L: Single;
begin
  for I := 0 to High(Positions) do
    Result[I] := Positions[I];
  I := 0;
  while I + 5 < Length(Indexes) do
  begin
    { the two shortest of the six edges }
    Nums[0] := 0;
    Nums[1] := 0;
    Lengths[0] := 999999;
    Lengths[1] := 999999;
    for J := 0 to 5 do
    begin
      I1 := Indexes[I + EdgeVerts[J, 0]];
      I2 := Indexes[I + EdgeVerts[J, 1]];
      if (I1 > High(Positions)) or (I2 > High(Positions)) then
        Continue;
      L := PointsDistance(Positions[I1], Positions[I2]);
      if L < Lengths[0] then
      begin
        Nums[1] := Nums[0];
        Lengths[1] := Lengths[0];
        Nums[0] := J;
        Lengths[0] := L;
      end else
      if L < Lengths[1] then
      begin
        Nums[1] := J;
        Lengths[1] := L;
      end;
    end;
    { their midpoints give the major axis }
    for J := 0 to 1 do
    begin
      I1 := Indexes[I + EdgeVerts[Nums[J], 0]];
      I2 := Indexes[I + EdgeVerts[Nums[J], 1]];
      if (I1 > High(Positions)) or (I2 > High(Positions)) then
        Exit;
      Mid[J] := (Positions[I1] + Positions[I2]) * 0.5;
    end;
    Major := Mid[1] - Mid[0];
    { re-project the short edges' points across the view direction }
    for J := 0 to 1 do
    begin
      I1 := Indexes[I + EdgeVerts[Nums[J], 0]];
      I2 := Indexes[I + EdgeVerts[Nums[J], 1]];
      L := 0.5 * Lengths[J];
      Dir := Mid[J] - LocalView;
      Minor := TVector3.CrossProduct(Major, Dir);
      if Minor.IsZero then
        Continue;
      Minor := Minor.Normalize;
      if J = 1 then
      begin
        Result[I1] := Mid[J] - Minor * L;
        Result[I2] := Mid[J] + Minor * L;
      end else
      begin
        Result[I1] := Mid[J] + Minor * L;
        Result[I2] := Mid[J] - Minor * L;
      end;
    end;
    Inc(I, 6);
  end;
end;

procedure RegisterTubeSurface(const Coord: TCoordinateNode;
  const Positions: array of TVector3; const Indexes: array of Int32);
var
  T: TTubeSurface;
  I: Integer;
begin
  T.Coord := Coord;
  SetLength(T.Positions, Length(Positions));
  for I := 0 to High(Positions) do
    T.Positions[I] := Positions[I];
  SetLength(T.Indexes, Length(Indexes));
  for I := 0 to High(Indexes) do
    T.Indexes[I] := Indexes[I];
  Coord.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
  TubeSurfaces.Add(T);
end;

procedure UpdateViewDeforms(const ViewPosition: TVector3);
var
  I: Integer;
  T: TTubeSurface;
  LocalView: TVector3;
  Points: TVector3List;
begin
  for I := 0 to TubeSurfaces.Count - 1 do
  begin
    T := TubeSurfaces[I];
    { the node's scene may be transformed (a brush entity) }
    if (T.Coord.Scene <> nil) and (T.Coord.Scene is TCastleTransform) then
      LocalView := TCastleTransform(T.Coord.Scene).WorldInverseTransform.MultPoint(ViewPosition)
    else
      LocalView := ViewPosition;
    Points := T.Coord.FdPoint.Items;
    Points.Count := Length(T.Positions);
    if Points.Count > 0 then
      TubePositions(T.Positions, T.Indexes, LocalView,
        Slice(PVector3Array(Points.L)^, Points.Count));
    T.Coord.FdPoint.Changed;
  end;
end;

function TubeSurfaceCount: Integer;
begin
  Result := TubeSurfaces.Count;
end;

{ "deform eyeball" --------------------------------------------------------- }

function EyeballIslands(const Indexes: array of Int32; const VertexCount: Integer;
  out Islands: TD3EyeIslands; const SurfaceName: String): Boolean;
const
  MaxIslands = 3;
var
  NumTris, T, I, J, N: Integer;
  Used: array of Boolean;
  VertIsland: array of Integer;
  Stack: array of Integer;
  Island: Integer;

  function Shares(const A, B: Integer): Boolean;
  var
    K, L: Integer;
  begin
    for K := 0 to 2 do
      for L := 0 to 2 do
        if Indexes[A * 3 + K] = Indexes[B * 3 + L] then
          Exit(True);
    Result := False;
  end;

begin
  Result := False;
  Islands := nil;
  NumTris := Length(Indexes) div 3;
  if NumTris < 3 then
    Exit;
  SetLength(Used, NumTris);
  SetLength(VertIsland, VertexCount);
  for I := 0 to High(VertIsland) do
    VertIsland[I] := -1;
  Island := 0;
  for T := 0 to NumTris - 1 do
  begin
    if Used[T] then
      Continue;
    if Island >= MaxIslands then
    begin
      WritelnWarning('Doom3Materials', 'deform eyeball: "%s" has more than %d triangle islands',
        [SurfaceName, MaxIslands]);
      Islands := nil;
      Exit;
    end;
    SetLength(Islands, Island + 1);
    { flood the triangles connected by shared vertexes
      (AddTriangleToIsland_r) }
    Stack := [T];
    Used[T] := True;
    while Length(Stack) > 0 do
    begin
      I := Stack[High(Stack)];
      SetLength(Stack, Length(Stack) - 1);
      Islands[Island].Tris := Concat(Islands[Island].Tris, [I]);
      for J := 0 to NumTris - 1 do
        if not Used[J] and Shares(I, J) then
        begin
          Used[J] := True;
          Stack := Concat(Stack, [J]);
        end;
    end;
    for I := 0 to High(Islands[Island].Tris) do
      for J := 0 to 2 do
      begin
        N := Indexes[Islands[Island].Tris[I] * 3 + J];
        if (N >= 0) and (N < VertexCount) and (VertIsland[N] <> Island) then
        begin
          VertIsland[N] := Island;
          Islands[Island].Verts := Concat(Islands[Island].Verts, [N]);
        end;
      end;
    Inc(Island);
  end;
  if Island <> MaxIslands then
  begin
    WritelnWarning('Doom3Materials', 'deform eyeball: "%s" has %d triangle islands, needs 3',
      [SurfaceName, Island]);
    Islands := nil;
    Exit;
  end;
  Result := True;
end;

function EyeballIndexes(const Islands: TD3EyeIslands; const Indexes: array of Int32): TInt32List;
var
  I, J, K: Integer;
begin
  Result := TInt32List.Create;
  for I := 0 to High(Islands) do
    if Length(Islands[I].Tris) > 1 then
      for J := 0 to High(Islands[I].Tris) do
        for K := 0 to 2 do
          Result.Add(Indexes[Islands[I].Tris[J] * 3 + K]);
end;

procedure EyeballTexCoords(const Islands: TD3EyeIslands; const Positions: array of TVector3;
  var UVs: array of TVector2);
var
  Mids: array of TVector3;
  I, J, K, OriginIsland, FocusIsland: Integer;
  BoxMin, BoxMax, Origin, Focus, Dir, V1, V2, Local: TVector3;
  TexVec: array [0..1] of TVector3;
  Dist: array of Single;
  Order: array of Integer;
  Tmp: Integer;
  FTmp: Single;
begin
  if Length(Islands) < 3 then
    Exit;
  { the islands' centers (the centers of their bounds) }
  SetLength(Mids, Length(Islands));
  for I := 0 to High(Islands) do
  begin
    BoxMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
    BoxMax := -BoxMin;
    for J := 0 to High(Islands[I].Verts) do
    begin
      K := Islands[I].Verts[J];
      if K > High(Positions) then
        Continue;
      BoxMin := Vector3(Min(BoxMin.X, Positions[K].X), Min(BoxMin.Y, Positions[K].Y), Min(BoxMin.Z, Positions[K].Z));
      BoxMax := Vector3(Max(BoxMax.X, Positions[K].X), Max(BoxMax.Y, Positions[K].Y), Max(BoxMax.Z, Positions[K].Z));
    end;
    Mids[I] := (BoxMin + BoxMax) * 0.5;
  end;
  SetLength(Dist, Length(Islands));
  SetLength(Order, Length(Islands));
  for I := 0 to High(Islands) do
  begin
    if Length(Islands[I].Tris) <= 1 then
      Continue;
    { the closest other island is the eye's origin, the next one its focus }
    for J := 0 to High(Islands) do
    begin
      Dist[J] := PointsDistance(Mids[J], Mids[I]);
      Order[J] := J;
      K := J - 1;
      while (K >= 0) and (Dist[K] > Dist[K + 1]) do
      begin
        Tmp := Order[K];
        Order[K] := Order[K + 1];
        Order[K + 1] := Tmp;
        FTmp := Dist[K];
        Dist[K] := Dist[K + 1];
        Dist[K + 1] := FTmp;
        Dec(K);
      end;
    end;
    OriginIsland := Order[1];
    FocusIsland := Order[2];
    Origin := Mids[OriginIsland];
    Focus := Mids[FocusIsland];
    Dir := Focus - Origin;
    if Dir.IsZero then
      Continue;
    Dir := Dir.Normalize;
    { the projection axes from the origin triangle: its normal, and the
      cross of that with the direction, both made perpendicular to it }
    if (Length(Islands[OriginIsland].Verts) < 3) or
       (Islands[OriginIsland].Verts[0] > High(Positions)) or
       (Islands[OriginIsland].Verts[1] > High(Positions)) or
       (Islands[OriginIsland].Verts[2] > High(Positions)) then
      Continue;
    V1 := Positions[Islands[OriginIsland].Verts[1]] - Positions[Islands[OriginIsland].Verts[0]];
    V2 := Positions[Islands[OriginIsland].Verts[2]] - Positions[Islands[OriginIsland].Verts[0]];
    if V1.IsZero or V2.IsZero then
      Continue;
    TexVec[0] := TVector3.CrossProduct(V1.Normalize, V2.Normalize);
    TexVec[1] := TVector3.CrossProduct(TexVec[0], Dir);
    for J := 0 to 1 do
    begin
      TexVec[J] := TexVec[J] - Dir * TVector3.DotProduct(TexVec[J], Dir);
      if not TexVec[J].IsZero then
        TexVec[J] := TexVec[J].Normalize;
    end;
    for J := 0 to High(Islands[I].Verts) do
    begin
      K := Islands[I].Verts[J];
      if (K > High(Positions)) or (K > High(UVs)) then
        Continue;
      Local := Positions[K] - Origin;
      { Doom 3's t goes down the image: CGE's v = 1 - t }
      UVs[K] := Vector2(0.5 + TVector3.DotProduct(Local, TexVec[0]),
        1 - (0.5 + TVector3.DotProduct(Local, TexVec[1])));
    end;
  end;
end;

function XrayOverlayAppearance(const M: TD3Material; const Index: Integer): TAppearanceNode; forward;

function OverlayAppearance(const MaterialName: String; const Index: Integer;
  const Parms: TD3EntityParms): TAppearanceNode;
var
  M: TD3Material;
  I: Integer;
  Merged: Boolean;
begin
  M := Decls.Material(MaterialName);
  { a stage of the x-ray view }
  if XrayOverlayStage(M, Index, Merged) then
  begin
    Result := XrayOverlayAppearance(M, Index);
    StageDepthMode(Result, Index, M);
    Exit;
  end;
  Result := TAppearanceNode.Create;
  Result.ShadowCaster := False;
  I := Index;
  if (M.DiffuseImage <> '') and (M.StageImage <> '') then
  begin
    if I = 0 then
    begin
      StageInto(Result, M.StageImage, M.StageBlend, M.StageColorExpr, M.StageTexOps, M.AlphaTest, Parms,
        M.StageMaskImage);
      StageDepthMode(Result, Index, M);
      ApplyDeformEffects(Result, M, Parms);
      Exit;
    end;
    Dec(I);
  end;
  if (I >= 0) and (I <= High(M.ExtraStages)) then
    StageInto(Result, M.ExtraStages[I].Image, M.ExtraStages[I].Blend, M.ExtraStages[I].ColorExpr,
      M.ExtraStages[I].TexOps, M.ExtraStages[I].AlphaTest, Parms, M.ExtraStages[I].MaskImage);
  StageDepthMode(Result, Index, M);
  ApplyDeformEffects(Result, M, Parms);
end;

function StageUsesVertexColors(const M: TD3Material; const Overlay: Integer;
  out Inverse: Boolean): Boolean;
var
  I: Integer;
begin
  Inverse := False;
  if Overlay = LayerTwoOverlay then
  begin
    Inverse := M.Diffuse2InverseVertexColor;
    Exit(M.Diffuse2VertexColor or M.Diffuse2InverseVertexColor);
  end;
  if Overlay < 0 then
  begin
    if M.DiffuseImage <> '' then
    begin
      Inverse := M.DiffuseInverseVertexColor;
      Exit(M.DiffuseVertexColor or M.DiffuseInverseVertexColor);
    end;
    Inverse := M.StageInverseVertexColor;
    Exit(M.StageVertexColor or M.StageInverseVertexColor);
  end;
  I := Overlay;
  if (M.DiffuseImage <> '') and (M.StageImage <> '') then
  begin
    if I = 0 then
    begin
      Inverse := M.StageInverseVertexColor;
      Exit(M.StageVertexColor or M.StageInverseVertexColor);
    end;
    Dec(I);
  end;
  Result := False;
  if (I >= 0) and (I <= High(M.ExtraStages)) then
  begin
    Inverse := M.ExtraStages[I].InverseVertexColor;
    Result := M.ExtraStages[I].VertexColor or M.ExtraStages[I].InverseVertexColor;
  end;
end;

function VertexColorNode(const Colors: array of TVector4; const Inverse: Boolean): TColorRGBANode;
var
  List: TVector4List;
  I: Integer;
begin
  Result := TColorRGBANode.Create;
  Result.Mode := cmModulate;
  List := TVector4List.Create;
  try
    List.Count := Length(Colors);
    for I := 0 to High(Colors) do
      if Inverse then
        { Doom 3's inverseVertexColor: 1 - the color, alpha too }
        List[I] := Vector4(1, 1, 1, 1) - Colors[I]
      else
        List[I] := Colors[I];
    Result.SetColor(List);
  finally
    List.Free;
  end;
end;

procedure AddVertexColorSpecular(const App: TAppearanceNode);
const
  Code =
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_ColorPerVertexFragment;' + LineEnding +
    '#endif' + LineEnding +
    'void PLUG_material_specular(inout vec3 specular)' + LineEnding +
    '{' + LineEnding +
    '  specular *= castle_ColorPerVertexFragment.rgb;' + LineEnding +
    '}' + LineEnding;
var
  Effect: TEffectNode;
  Part: TEffectPartNode;
  I: Integer;
begin
  if (App = nil) or not (App.Material is TMaterialNode) then
    Exit;
  for I := 0 to App.FdEffects.Count - 1 do
    if App.FdEffects[I].X3DName = 'D3VertexColorSpecular' then
      Exit;
  Effect := TEffectNode.Create('D3VertexColorSpecular');
  Effect.Language := slGLSL;
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := Code;
  Effect.SetParts([Part]);
  App.FdEffects.Add(Effect);
end;

function HazeAppearance(const M: TD3Material): TAppearanceNode; forward;

function HazeOverlayAppearance(const MaterialName: String): TAppearanceNode;
var
  M: TD3Material;
  DepthMode: TDepthModeNode;
begin
  M := Decls.Material(MaterialName);
  if M.HazeNormalMap = '' then
    Exit(nil);
  Result := HazeAppearance(M);
  DepthMode := TDepthModeNode.Create;
  DepthMode.DepthFunc := dmfLessEqual;
  Result.DepthMode := DepthMode;
end;

const
  { Doom 3's heatHaze*.vfp programs: the screen behind the surface
    (_currentRender, our ScreenTexture) at the fragment's screen position,
    moved by the normal map (scrolled) times a magnitude that decreases
    with the distance (at most 0.02 of the screen), optionally masked. }
  HazeEffectCode =
    'uniform sampler2D screen_texture;' + LineEnding +
    'uniform sampler2D haze_normal_map;' + LineEnding +
    '#ifdef HAZE_MASK' + LineEnding +
    'uniform sampler2D haze_mask;' + LineEnding +
    '#endif' + LineEnding +
    'uniform vec2 haze_scroll;' + LineEnding +
    'uniform float haze_magnitude;' + LineEnding +
    { On OpenGLES the fragment shader parts are glued into one source (that
      declares castle_vertex_eye and castle_TexCoord0), and a uniform of
      both stages needs the vertex shader's precision (highp). }
    '#ifdef GL_ES' + LineEnding +
    'uniform highp mat4 castle_ProjectionMatrix;' + LineEnding +
    '#else' + LineEnding +
    'uniform mat4 castle_ProjectionMatrix;' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    'varying vec4 castle_TexCoord0;' + LineEnding +
    '#endif' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  vec2 tex_coord = castle_TexCoord0.st;' + LineEnding +
    '  vec2 offset = texture2D(haze_normal_map, tex_coord + haze_scroll).xy * 2.0 - 1.0;' + LineEnding +
    '#ifdef HAZE_MASK' + LineEnding +
    '  vec4 mask = texture2D(haze_mask, tex_coord);' + LineEnding +
    '  if (mask.x < 0.01 || mask.y < 0.01) discard;' + LineEnding +
    '  offset *= mask.xy;' + LineEnding +
    '#endif' + LineEnding +
    '  float deform = min(castle_ProjectionMatrix[0][0] / max(-castle_vertex_eye.z, 1.0), 0.02) * haze_magnitude;' + LineEnding +
    '  vec4 clip = castle_ProjectionMatrix * castle_vertex_eye;' + LineEnding +
    '  vec2 screen = clamp(clip.xy / clip.w * 0.5 + 0.5 + offset * deform, 0.0, 1.0);' + LineEnding +
    '  fragment_color = vec4(texture2D(screen_texture, screen).rgb, 1.0);' + LineEnding +
    '}';

function HazeAppearance(const M: TD3Material): TAppearanceNode;
var
  Unlit: TUnlitMaterialNode;
  Effect: TEffectNode;
  Part: TEffectPartNode;
  NormalUrl, MaskUrl, Code: String;
  ScrollField: TSFVec2f;
  Haze: THazeScroll;
begin
  NormalUrl := ImageProgramUrl(M.HazeNormalMap, ikNormal);
  if M.HazeMask <> '' then
    MaskUrl := ImageProgramUrl(M.HazeMask, ikColor)
  else
    MaskUrl := '';

  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  { the texture gives the effect castle_TexCoord0, its color is replaced }
  Unlit.EmissiveTexture := MakeTexture(NormalUrl);
  Result.Material := Unlit;
  { rendered after the opaque shapes, which the screen texture shows }
  Result.AlphaMode := amBlend;
  Result.ShadowCaster := False;
  { Doom 3 sorts a material reading _currentRender after every other
    translucent surface (SS_POST_PROCESS) and copies the screen then: the
    decals and reflections behind the glass show through its haze
    (delta2a's door window, its nameplate). Env CD3_HAZE_LATE=0: the screen
    as the opaque shapes left it, drawn in the blended shapes' order. }
  {$if declared(ScreenTexturesLate)}
  Result.InternalReadsScreenLate := GetEnvironmentVariable('CD3_HAZE_LATE') <> '0';
  {$endif}

  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  { one shader program for every haze surface with this code (its values
    are set per shape; CGE change AD): an effect with uniforms otherwise
    links a program of its own, again at every load (delta1: 18) }
  Effect.SharedUniforms := True;
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'screen_texture',
    [TAbstractTextureNode], TScreenTextureNode.Create));
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'haze_normal_map',
    [TAbstractTextureNode], MakeTexture(NormalUrl)));
  Code := HazeEffectCode;
  if MaskUrl <> '' then
  begin
    Effect.AddCustomField(TSFNode.Create(Effect, True, 'haze_mask',
      [TAbstractTextureNode], MakeTexture(MaskUrl)));
    Code := '#define HAZE_MASK' + LineEnding + Code;
  end;
  ScrollField := TSFVec2f.Create(Effect, True, 'haze_scroll',
    EvalScroll(M.HazeScroll, SurfaceContext(0)));
  Effect.AddCustomField(ScrollField);
  Effect.AddCustomField(TSFFloat.Create(Effect, True, 'haze_magnitude', M.HazeMagnitude));
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := Code;
  Effect.SetParts([Part]);
  Result.SetEffects([Effect]);

  if ((M.HazeScroll[0] <> nil) and M.HazeScroll[0].UsesTime) or
     ((M.HazeScroll[1] <> nil) and M.HazeScroll[1].UsesTime) then
  begin
    Haze.Field := ScrollField;
    Haze.Scroll[0] := M.HazeScroll[0];
    Haze.Scroll[1] := M.HazeScroll[1];
    if ScrollField.ParentNode is TX3DNode then
      TX3DNode(ScrollField.ParentNode).AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    HazeScrolls.Add(Haze);
  end;
end;

function CubeMapUrls(const Name: String; const CameraCubeMap: Boolean;
  out Urls: array of String): Boolean;
const
  { Doom 3 suffixes for CGE's +X, -X, +Y, -Y, -Z, +Z: Doom 3 +X is CGE +X,
    Doom 3 +Z (up) is CGE +Y, Doom 3 +Y (left) is CGE -Z. }
  CameraSuffixes: array [0..5] of String = ('_forward', '_back', '_up', '_down', '_left', '_right');
  CubeSuffixes: array [0..5] of String = ('_px', '_nx', '_pz', '_nz', '_py', '_ny');
var
  I: Integer;
  F: String;
begin
  Result := False;
  for I := 0 to 5 do
  begin
    if CameraCubeMap then
      F := FindImageFile(Name + CameraSuffixes[I])
    else
      F := FindImageFile(Name + CubeSuffixes[I]);
    if F = '' then
      Exit;
    Urls[I] := D3FsUrl(F);
  end;
  Result := True;
end;

const
  { Doom 3's bumpyEnvironment program: the reflection vector from the
    bump-mapped normal (CGE's bump mapping plug runs before this one and
    leaves the perturbed normal in normal_eye), per fragment, looking up
    the cube map in world space like the plain reflection's texgen
    (-reflect(-V, N) = reflect(V, N)); the stage color scales it. The
    lit material's own color is replaced. }
  BumpyReflectionCode =
    'uniform samplerCube d3_refl_cube;' + LineEnding +
    'uniform vec4 d3_refl_color;' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '/* from the EyeWorldSpace shader library, linked after this code */' + LineEnding +
    'vec3 direction_eye_to_world_space(vec3 direction_eye);' + LineEnding +
    'vec3 d3_refl_normal_eye = vec3(0.0, 0.0, 1.0);' + LineEnding +
    'void PLUG_fragment_eye_space(const vec4 vertex_eye, inout vec3 normal_eye)' + LineEnding +
    '{' + LineEnding +
    '  d3_refl_normal_eye = normal_eye;' + LineEnding +
    '}' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  vec3 refl_eye = reflect(normalize(vec3(castle_vertex_eye)), normalize(d3_refl_normal_eye));' + LineEnding +
    '  vec3 refl_world = direction_eye_to_world_space(refl_eye);' + LineEnding +
    '  fragment_color = vec4(textureCube(d3_refl_cube, refl_world).rgb * d3_refl_color.rgb, 1.0);' + LineEnding +
    '}';

  { the same for a surface without a bump map, with an unlit material: the
    normal is passed by this code }
  PlainReflectionVertexCode =
    'uniform mat3 castle_NormalMatrix;' + LineEnding +
    'varying vec3 d3_refl_normal_eye;' + LineEnding +
    'void PLUG_vertex_object_space(const in vec4 vertex_object, const in vec3 normal_object)' + LineEnding +
    '{' + LineEnding +
    '  d3_refl_normal_eye = castle_NormalMatrix * normal_object;' + LineEnding +
    '}';
  PlainReflectionCode =
    'uniform samplerCube d3_refl_cube;' + LineEnding +
    'uniform vec4 d3_refl_color;' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    'varying vec3 d3_refl_normal_eye;' + LineEnding +
    'vec3 direction_eye_to_world_space(vec3 direction_eye);' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  vec3 refl_eye = reflect(normalize(vec3(castle_vertex_eye)), normalize(d3_refl_normal_eye));' + LineEnding +
    '  vec3 refl_world = direction_eye_to_world_space(refl_eye);' + LineEnding +
    '  fragment_color = vec4(textureCube(d3_refl_cube, refl_world).rgb * d3_refl_color.rgb, 1.0);' + LineEnding +
    '}';

{ The surfaces are lit like Doom 3 BFG's programs do it (its data, not in
  classic mode), not like the 2004 game's. }
function BfgPrograms: Boolean;
begin
  Result := (D3Fs <> nil) and D3Fs.IsBfg and not D3ClassicMode;
end;

{ The normal map a reflection stage is perturbed by ('': none). }
function ReflectionBumpUrl(const M: TD3Material): String;
begin
  Result := '';
  if M.BumpImage <> '' then
    Result := ImageProgramUrl(M.BumpImage, ikNormal);
end;

function ReflectionKind(const M: TD3Material): TD3SpecialShape;
begin
  { a masked one needs the surface's own texture coordinates for the mask,
    so its reflection vector is made in the shader too }
  if (ReflectionBumpUrl(M) <> '') or
     ((M.ReflectMaskImage <> '') and (ImageProgramUrl(M.ReflectMaskImage, ikColor) <> '')) then
    Result := ssBumpyReflection
  else
    Result := ssReflection;
end;

{ An additive appearance reflecting the material's cube map,
  nil if the cube map images are missing. With a bump map the reflection
  is perturbed by it per fragment (ReflectionKind). Its color can be the
  entity's (Parms: the glass materials' Parm0..2), a maskcolor stage's
  alpha weighs it (glass showed the whole bright cube map without). }
function ReflectionAppearanceCore(const M: TD3Material; const Parms: TD3EntityParms): TAppearanceNode;
var
  Urls: array [0..5] of String;
  Cube: TComposedCubeMapTextureNode;
  Unlit: TUnlitMaterialNode;
  Mat: TMaterialNode;
  Blend: TBlendModeNode;
  Effect: TEffectNode;
  Part, VertexPart: TEffectPartNode;
  R: TReflectColor;
  Masked: Boolean;

  function Face(const I: Integer): TImageTextureNode;
  begin
    Result := MakeTexture(Urls[I]);
    ClampTexture(Result);
  end;

begin
  Result := nil;
  if (M.ReflectCubeMap = '') or not CubeMapUrls(M.ReflectCubeMap, False, Urls) then
    Exit;
  Cube := TComposedCubeMapTextureNode.Create;
  Cube.Right := Face(0);
  Cube.Left := Face(1);
  Cube.Top := Face(2);
  Cube.Bottom := Face(3);
  Cube.Front := Face(4);
  Cube.Back := Face(5);

  Masked := (M.ReflectMaskImage <> '') and (ImageProgramUrl(M.ReflectMaskImage, ikColor) <> '');
  Result := TAppearanceNode.Create;
  if ReflectionKind(M) = ssBumpyReflection then
  begin
    VertexPart := nil;
    if ReflectionBumpUrl(M) = '' then
    begin
      { the texture gives the shape its texture coordinates (for the mask),
        the effect replaces the color }
      Unlit := TUnlitMaterialNode.Create;
      Unlit.EmissiveColor := TVector3.Zero;
      Unlit.EmissiveTexture := MakeTexture(ImageProgramUrl(M.ReflectMaskImage, ikColor));
      Result.Material := Unlit;
      VertexPart := TEffectPartNode.Create;
      VertexPart.ShaderType := stVertex;
      VertexPart.Contents := PlainReflectionVertexCode;
    end else
    begin
      { a lit material only for CGE's bump mapping (its normal map, the
        tangents from the surface's texture coordinates); the effect
        replaces the lit color }
      Mat := TMaterialNode.Create;
      Mat.DiffuseColor := TVector3.Zero;
      Mat.AmbientIntensity := 0;
      Mat.SpecularColor := TVector3.Zero;
      Mat.EmissiveColor := TVector3.Zero;
      Mat.NormalTexture := MakeTexture(ReflectionBumpUrl(M));
      Result.Material := Mat;
    end;
    Effect := TEffectNode.Create;
    Effect.Language := slGLSL;
    Effect.SharedUniforms := True;
    Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
    Effect.AddCustomField(TSFNode.Create(Effect, True, 'd3_refl_cube', [TAbstractTextureNode], Cube));
    R.Field := TSFVec4f.Create(Effect, True, 'd3_refl_color',
      EvalColor(M.ReflectColorExpr, ContextFor(Parms, 0)));
    Effect.AddCustomField(R.Field);
    Part := TEffectPartNode.Create;
    Part.ShaderType := stFragment;
    if VertexPart <> nil then
    begin
      Part.Contents := PlainReflectionCode;
      Effect.SetParts([VertexPart, Part]);
    end else
    begin
      Part.Contents := BumpyReflectionCode;
      Effect.SetParts([Part]);
    end;
    Result.SetEffects([Effect]);
    if Masked then
      AddMaskEffect(Result, M.ReflectMaskImage);
    if ColorAnimated(M.ReflectColorExpr, Parms) then
    begin
      R.ColorExpr := M.ReflectColorExpr;
      R.Parms := Parms;
      Effect.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
      ReflectColors.Add(R);
    end;
  end else
  begin
    Unlit := TUnlitMaterialNode.Create;
    Result.Material := Unlit;
    Result.Texture := Cube;
    { reflections are added (Doom 3 blends them with gl_one destination) }
    SetupStage(Result, M.ReflectColorExpr, bmAdd, nil, Unlit, Parms);
  end;
  Result.AlphaMode := amBlend;
  Blend := TBlendModeNode.Create;
  if Masked then
    Blend.SrcFactor := bsSrcAlpha
  else
    Blend.SrcFactor := bsOne;
  Blend.DestFactor := bdOne;
  Result.BlendMode := Blend;
  Result.ShadowCaster := False;
end;

function ReflectionAppearance(const MaterialName: String;
  const Parms: TD3EntityParms = nil): TAppearanceNode;
var
  DepthMode: TDepthModeNode;
begin
  Result := ReflectionAppearanceCore(Decls.Material(MaterialName), Parms);
  if Result = nil then
    Exit;
  { on the same triangles as the surface, see StageDepthMode }
  DepthMode := TDepthModeNode.Create;
  DepthMode.DepthFunc := dmfLessEqual;
  Result.DepthMode := DepthMode;
end;

{ The scene seen in the mirror, as the stage's texture: CGE renders it
  from the camera mirrored in the shape's plane every frame (the near plane
  at the mirror), and the MIRROR-PLANE texture coordinates (SetupSpecialShape)
  read it at the fragment's place. }
function MirrorAppearanceCore(const M: TD3Material): TAppearanceNode;
var
  Tex: TRenderedTextureNode;
  Mirror: TViewpointMirrorNode;
  Unlit: TUnlitMaterialNode;
begin
  Result := nil;
  if not M.HasMirror then
    Exit;
  Tex := TRenderedTextureNode.Create;
  Tex.SetDimensions([Max(16, M.MirrorWidth), Max(16, M.MirrorHeight), 4, 1, 1]);
  Tex.Update := upAlways;
  Tex.RepeatS := False;
  Tex.RepeatT := False;
  Mirror := TViewpointMirrorNode.Create;
  Tex.Viewpoint := Mirror;
  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(1, 1, 1);
  Unlit.EmissiveTexture := Tex;
  Result.Material := Unlit;
  { the stage's color and blend; its texture matrix is Doom 3's clip space
    mapping, not applied }
  SetupStage(Result, M.MirrorColorExpr, M.MirrorBlend, nil, Unlit);
  ApplyBlendMode(Result, M.MirrorBlend, -1);
  Result.ShadowCaster := False;
  Inc(Mirrors);
end;

function MirrorAppearance(const MaterialName: String): TAppearanceNode;
var
  DepthMode: TDepthModeNode;
begin
  Result := MirrorAppearanceCore(Decls.Material(MaterialName));
  if Result = nil then
    Exit;
  DepthMode := TDepthModeNode.Create;
  DepthMode.DepthFunc := dmfLessEqual;
  Result.DepthMode := DepthMode;
end;

function MirrorCount: Integer;
begin
  Result := Mirrors;
end;

var
  RemoteViews: Integer;

function RemoteAppearance(const MaterialName: String; out Viewpoint: TViewpointNode): TAppearanceNode;
var
  M: TD3Material;
  Tex: TRenderedTextureNode;
  Unlit: TUnlitMaterialNode;
begin
  Result := nil;
  Viewpoint := nil;
  M := Decls.Material(MaterialName);
  if (M.RemoteWidth <= 0) or (M.RemoteHeight <= 0) then
    Exit;
  Tex := TRenderedTextureNode.Create;
  Tex.SetDimensions([Max(16, M.RemoteWidth), Max(16, M.RemoteHeight), 4, 1, 1]);
  Tex.Update := upAlways;
  Tex.RepeatS := False;
  Tex.RepeatT := False;
  Viewpoint := TViewpointNode.Create;
  Tex.Viewpoint := Viewpoint;
  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(1, 1, 1);
  Unlit.EmissiveTexture := Tex;
  Result.Material := Unlit;
  ApplyBlendMode(Result, M.RemoteBlend, -1);
  Result.ShadowCaster := False;
  Inc(RemoteViews);
end;

const
  { An x-ray stage: the x-ray view (rendered by the game with a square
    frustum around the view's direction, xray_scale = 1 / tan(half its
    angle)) at the fragment's place in the view, times the stage's color. }
  XrayEffectCode =
    'uniform sampler2D xray_texture;' + LineEnding +
    'uniform vec4 xray_color;' + LineEnding +
    'uniform float xray_scale;' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '#endif' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  vec2 at = castle_vertex_eye.xy / max(-castle_vertex_eye.z, 0.001) * xray_scale * 0.5 + 0.5;' + LineEnding +
    '  fragment_color = vec4(texture2D(xray_texture, clamp(at, 0.0, 1.0)).rgb * xray_color.rgb, xray_color.a);' + LineEnding +
    '}';
  { every x-ray texture has this URL: CGE gives them one GL texture, which
    the game renders the x-ray view into }
  XrayTextureUrl = 'd3xray:/view.png';

{ An x-ray stage's appearance; Colors: the stages' color registers. }
function XrayStageAppearance(const Colors: array of TXrayColor; const Blend: TD3BlendMode;
  const Window: Boolean): TAppearanceNode;
var
  Unlit: TUnlitMaterialNode;
  Effect: TEffectNode;
  Part: TEffectPartNode;
  Surface: TXraySurface;
  Props: TTexturePropertiesNode;
  Black: TRGBImage;
  I: Integer;
begin
  { black until the game renders the view into it }
  Surface.Texture := TImageTextureNode.Create;
  Surface.Texture.RepeatS := False;
  Surface.Texture.RepeatT := False;
  Props := TTexturePropertiesNode.Create;
  Props.MinificationFilter := minLinear;
  Props.MagnificationFilter := magLinear;
  Props.GuiTexture := True;
  Surface.Texture.TextureProperties := Props;
  Black := TRGBImage.Create(XrayTextureSize, XrayTextureSize);
  try
    Black.Clear(Vector4Byte(0, 0, 0, 255));
    Surface.Texture.LoadFromImage(Black, False, XrayTextureUrl);
  finally
    Black.Free;
  end;
  Surface.Window := Window;
  SetLength(Surface.Colors, Length(Colors));
  for I := 0 to High(Colors) do
    Surface.Colors[I] := Colors[I];

  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(0, 0, 0);
  Result.Material := Unlit;
  ApplyBlendMode(Result, Blend, -1);
  Result.ShadowCaster := False;

  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Effect.SharedUniforms := True;
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'xray_texture',
    [TAbstractTextureNode], Surface.Texture));
  Surface.Color := TSFVec4f.Create(Effect, True, 'xray_color', XrayStageColor(Surface, 0, False));
  Effect.AddCustomField(Surface.Color);
  Surface.Scale := TSFFloat.Create(Effect, True, 'xray_scale', XrayScale);
  Effect.AddCustomField(Surface.Scale);
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := XrayEffectCode;
  Effect.SetParts([Part]);
  Result.SetEffects([Effect]);

  Surface.Texture.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
  XraySurfaces.Add(Surface);
end;

function XrayAppearance(const M: TD3Material): TAppearanceNode;
var
  Colors: array [0..0] of TXrayColor;
  I: Integer;
begin
  Result := nil;
  if not M.HasXray then
    Exit;
  for I := 0 to 3 do
    Colors[0][I] := M.XrayColorExpr[I];
  Result := XrayStageAppearance(Colors, M.XrayBlend, True);
end;

function IsXrayImage(const Image: String): Boolean;
begin
  Result := SameText(Image, '_scratch2');
end;

{ The ExtraStages index of an overlay stage (OverlayAppearance), -1: the
  material's base stage or none. }
function OverlayExtraIndex(const M: TD3Material; const Index: Integer): Integer;
begin
  Result := Index;
  if (M.DiffuseImage <> '') and (M.StageImage <> '') then
    Dec(Result);
  if Result > High(M.ExtraStages) then
    Result := -1;
end;

function XrayOverlayStage(const M: TD3Material; const Index: Integer; out Merged: Boolean): Boolean;
var
  I: Integer;
begin
  Merged := False;
  I := OverlayExtraIndex(M, Index);
  Result := (I >= 0) and IsXrayImage(M.ExtraStages[I].Image);
  if Result then
    Merged := (I > 0) and IsXrayImage(M.ExtraStages[I - 1].Image) and
      (M.ExtraStages[I - 1].Blend = M.ExtraStages[I].Blend);
end;

{ The "map _scratch2" overlay stage Index and the ones merged into it. }
function XrayOverlayAppearance(const M: TD3Material; const Index: Integer): TAppearanceNode;
var
  Colors: array of TXrayColor;
  I, J, K: Integer;
begin
  I := OverlayExtraIndex(M, Index);
  J := I;
  Colors := nil;
  repeat
    SetLength(Colors, Length(Colors) + 1);
    for K := 0 to 3 do
      Colors[High(Colors)][K] := M.ExtraStages[J].ColorExpr[K];
    Inc(J);
  until (J > High(M.ExtraStages)) or not IsXrayImage(M.ExtraStages[J].Image) or
    (M.ExtraStages[J].Blend <> M.ExtraStages[I].Blend);
  Result := XrayStageAppearance(Colors, M.ExtraStages[I].Blend, False);
end;

function XraySurfaceCount: Integer;
begin
  Result := XraySurfaces.Count;
end;

function XrayGeneration: Integer;
begin
  Result := XrayGenerationNow;
end;

function XrayTexture(const Index: Integer): TImageTextureNode;
begin
  Result := XraySurfaces[Index].Texture;
end;

procedure SetXrayScale(const Scale: Single);
var
  I: Integer;
begin
  if Scale = XrayScale then
    Exit;
  XrayScale := Scale;
  for I := 0 to XraySurfaces.Count - 1 do
    XraySurfaces[I].Scale.Send(Scale);
end;

function SpectrumUnlit(const M: TD3Material): Boolean;
begin
  Result := (M.Spectrum <> 0) and M.Translucent and (M.StageCount > 0) and
    (M.StageCount = M.InteractionStageCount) and
    (GetEnvironmentVariable('CD3_SPECTRUM_SURFACES') <> '1');
end;

function XrayModelAppearance(const MaterialName: String): TAppearanceNode;
var
  M: TD3Material;
  Unlit: TUnlitMaterialNode;
begin
  M := Decls.Material(MaterialName);
  if M.Spectrum <> 0 then
    Result := MaterialAppearance(MaterialName, nil)
  else
  begin
    Result := TAppearanceNode.Create;
    Unlit := TUnlitMaterialNode.Create;
    Unlit.EmissiveColor := Vector3(0, 0, 0);
    Result.Material := Unlit;
  end;
  Result.ShadowCaster := False;
end;

function RemoteViewCount: Integer;
begin
  Result := RemoteViews;
end;

procedure SetupSpecialShape(const Shape: TShapeNode; const Kind: TD3SpecialShape);
var
  Generator: TTextureCoordinateGeneratorNode;
begin
  case Kind of
    ssHaze, ssBumpyReflection, ssXray:
      Shape.Shading := shPhong;
    ssReflection:
      begin
        Generator := TTextureCoordinateGeneratorNode.Create;
        Generator.Mode := 'WORLDSPACEREFLECTIONVECTOR';
        (Shape.Geometry as TAbstractComposedGeometryNode).TexCoord := Generator;
      end;
    ssMirror:
      begin
        Generator := TTextureCoordinateGeneratorNode.Create;
        Generator.Mode := 'MIRROR-PLANE';
        (Shape.Geometry as TAbstractComposedGeometryNode).TexCoord := Generator;
      end;
    else ;
  end;
end;

function GlassAppearance(const MaterialName: String; out Kind: TD3SpecialShape;
  const Parms: TD3EntityParms = nil): TAppearanceNode;
var
  M: TD3Material;
  Unlit: TUnlitMaterialNode;
  Blend: TBlendModeNode;
begin
  M := Decls.Material(MaterialName);
  if M.HazeNormalMap <> '' then
  begin
    Kind := ssHaze;
    Exit(HazeAppearance(M));
  end;
  Result := ReflectionAppearanceCore(M, Parms);
  if Result <> nil then
  begin
    Kind := ReflectionKind(M);
    Exit;
  end;
  Result := XrayAppearance(M);
  if Result <> nil then
  begin
    Kind := ssXray;
    Exit;
  end;
  Result := MirrorAppearanceCore(M);
  if Result <> nil then
  begin
    Kind := ssMirror;
    Exit;
  end;

  { videos, remote renders... we can't draw: a faint additive tint }
  Kind := ssNone;
  Result := TAppearanceNode.Create;
  Unlit := TUnlitMaterialNode.Create;
  Unlit.EmissiveColor := Vector3(GlassTint, GlassTint, GlassTint * 1.15);
  Result.Material := Unlit;
  Result.AlphaMode := amBlend;
  Blend := TBlendModeNode.Create;
  Blend.SrcFactor := bsOne;
  Blend.DestFactor := bdOne;
  Result.BlendMode := Blend;
  Result.ShadowCaster := False;
end;

{ The lit material of an interaction: its diffuse, bump and specular
  images (image programs; the compressed normal map's effect is added to
  App). }
function LitMaterialNode(const App: TAppearanceNode;
  const DiffuseImage, BumpImage, SpecularImage: String;
  const DiffuseColor, SpecularColor: TColorExprs; const Parms: TD3EntityParms): TMaterialNode;
var
  Url: String;
  Lit: TLitSurface;
  Mat: TMaterialNode;
begin
  Mat := TMaterialNode.Create;
  Mat.DiffuseColor := Vector3(1, 1, 1);
  { Doom 3's specular exponent is 16 (R_SpecularTableImage), Doom 3 BFG's
    10 (interaction.pixel) }
  if BfgPrograms then
    Mat.Shininess := 10 / 128
  else
    Mat.Shininess := 16 / 128;
  Url := ImageProgramUrl(DiffuseImage, ikColor);
  if DiffuseImage = D3BlackImage then
    Mat.DiffuseColor := TVector3.Zero
  else
  if Url = '' then
    { a missing texture: Doom 3 shows _default, a grey surface is calmer }
    Mat.DiffuseColor := Vector3(0.5, 0.5, 0.5)
  else
    Mat.DiffuseTexture := MakeDiffuseTexture(Url);
  { Doom 3's compressed copy of the normal map (x in the alpha channel,
    no z: an effect decodes it), else the image itself }
  if D3SkipBump then
    Url := ''
  else
    Url := CompressedNormalUrl(BumpImage);
  if Url <> '' then
  begin
    Mat.NormalTexture := MakeTexture(Url);
    App.FdEffects.Add(CompressedNormalEffect);
    Inc(NormalMapsCompressed);
  end else
  begin
    if D3SkipBump then
      Url := ''
    else
      Url := ImageProgramUrl(BumpImage, ikNormal);
    if Url <> '' then
    begin
      Mat.NormalTexture := MakeTexture(Url);
      Inc(NormalMapsPlain);
    end;
  end;
  if (Mat.NormalTexture <> nil) and D3VertexLightDir then
    { the exponent of Mat.Shininess (below), as a GLSL float }
    if BfgPrograms then
      App.FdEffects.Add(VertexLightDirEffect('10.0'))
    else
      App.FdEffects.Add(VertexLightDirEffect('16.0'));
  Url := ImageProgramUrl(SpecularImage, ikColor);
  if Url <> '' then
  begin
    { Doom 3's interaction program doubles the specular map }
    Mat.SpecularColor := Vector3(SpecularMapScale, SpecularMapScale, SpecularMapScale);
    Mat.SpecularTexture := MakeTexture(Url);
  end else
    Mat.SpecularColor := Vector3(DefaultSpecular, DefaultSpecular, DefaultSpecular);
  Lit.Material := Mat;
  Lit.Diffuse := DiffuseColor;
  Lit.Specular := SpecularColor;
  Lit.DiffuseScale := Mat.DiffuseColor;
  Lit.SpecularScale := Mat.SpecularColor;
  Lit.Parms := Parms;
  ApplyLitColor(Lit, 0);
  if ColorAnimated(DiffuseColor, Parms) or ColorAnimated(SpecularColor, Parms) then
  begin
    Mat.AddDestructionNotification({$ifdef FPC}@{$endif} NodeWatcher.NodeDestroyed);
    LitSurfaces.Add(Lit);
  end;
  Result := Mat;
end;

procedure SetNoSelfShadow(const App: TAppearanceNode; const Value: Boolean);
begin
  {$if declared(ShadowVolumesNoSelfShadow)}
  App.InternalNoSelfShadow := Value and not IgnoreNoSelfShadow;
  {$endif}
end;

{ The second interaction set of a material (TD3Material.Diffuse2Image):
  lit like the first and added to it (Doom 3 sums the interactions), with
  its own vertex colors on the shape (StageUsesVertexColors, Overlay
  LayerTwoOverlay). }
function Layer2Appearance(const MaterialName: String; const Parms: TD3EntityParms): TAppearanceNode;
var
  M: TD3Material;
  Mat: TMaterialNode;
begin
  M := Decls.Material(MaterialName);
  Result := TAppearanceNode.Create;
  Inc(Layer2Shapes);
  Result.ShadowCaster := False;
  SetNoSelfShadow(Result, M.NoSelfShadow);
  Mat := LitMaterialNode(Result, M.Diffuse2Image, M.Bump2Image, M.Specular2Image,
    M.Diffuse2ColorExpr, M.Specular2ColorExpr, Parms);
  { the global ambient once, with the first set }
  Mat.AmbientIntensity := 0;
  Result.Material := Mat;
  SetupStage(Result, M.StageColorExpr, bmAdd, M.Diffuse2TexOps, nil, Parms);
  ApplyBlendMode(Result, bmAdd, -1);
  { shadowed light by light like the first set (CGE change AN: added in
    each shadow light's pass, where that light isn't in shadow, not drawn
    with every light after the shadows); env CD3_LAYER2_SHADOWS=0 off }
  {$if declared(ShadowVolumesAdditiveReceivers)}
  Result.InternalAdditiveReceiver := GetEnvironmentVariable('CD3_LAYER2_SHADOWS') <> '0';
  {$endif}
  StageDepthMode(Result, 0, M);
  ApplyDeformEffects(Result, M, Parms);
end;

function MaterialAppearance(const MaterialName: String; const Parms: TD3EntityParms): TAppearanceNode;
var
  M: TD3Material;
  Url: String;
  Mat: TMaterialNode;
  Unlit: TUnlitMaterialNode;
begin
  M := Decls.Material(MaterialName);
  Result := TAppearanceNode.Create;
  { decals skip it (TD3DecalSystem.ProjectOnto) }
  if M.NoOverlays then
    Result.MetadataBoolean['d3_nooverlays'] := True;
  { noShadows, twoSided, translucent...: the surface doesn't cast shadow
    volumes (Doom 3's rule, TD3Material.CastsShadows; env
    CD3_SHADOW_RULE=old: only noShadows) }
  if OldShadowRule then
    Result.ShadowCaster := not M.NoShadows
  else
    Result.ShadowCaster := M.CastsShadows;
  SetNoSelfShadow(Result, M.NoSelfShadow);

  if M.DiffuseImage <> '' then
  begin
    Result.Material := LitMaterialNode(Result, M.DiffuseImage, M.BumpImage, M.SpecularImage,
      M.DiffuseColorExpr, M.SpecularColorExpr, Parms);
    SetupStage(Result, M.StageColorExpr, M.StageBlend, M.DiffuseTexOps, nil, Parms);
    if M.AlphaTest >= 0 then
    begin
      Result.AlphaMode := amMask;
      Result.AlphaCutoff := Max(0.01, M.AlphaTest);
    end else
    if M.Translucent and not OldTranslucentBlend then
      { Doom 3 adds a translucent surface's light interactions to what is
        behind it (gl_one, gl_one): mars_city2's infirmary glass shows
        the room through its lit texture }
      ApplyBlendMode(Result, bmAdd, -1)
    else
    if M.Translucent then
      Result.AlphaMode := amBlend
    else
      Result.AlphaMode := amOpaque;
    ApplyPolygonOffset(Result, M);
    ApplyDeformEffects(Result, M, Parms);
  end else
  if M.StageImage <> '' then
  begin
    StageInto(Result, M.StageImage, M.StageBlend, M.StageColorExpr, M.StageTexOps, M.AlphaTest, Parms,
      M.StageMaskImage);
    ApplyPolygonOffset(Result, M);
    ApplyDeformEffects(Result, M, Parms);
  end else
  begin
    { not drawn; callers normally skip invisible materials }
    Unlit := TUnlitMaterialNode.Create;
    Unlit.Transparency := 1;
    Result.Material := Unlit;
    Result.AlphaMode := amBlend;
  end;
end;

initialization
  OldShadowRule := GetEnvironmentVariable('CD3_SHADOW_RULE') = 'old';
  IgnoreNoSelfShadow := GetEnvironmentVariable('CD3_NO_SELF_SHADOW') = '0';
  OldTranslucentBlend := GetEnvironmentVariable('CD3_TRANSLUCENT_ADD') = '0';
  SpecularMapScale := StrToFloatDef(GetEnvironmentVariable('CD3_SPECULAR_SCALE'), 2);
  D3DrawParticleDeformSurfaces := GetEnvironmentVariable('CD3_PARTICLE_DEFORM_SURFACES') <> '0';
  D3VertexLightDir := GetEnvironmentVariable('CD3_VERTEX_LIGHT_DIR') <> '0';
  AnimatedSurfaces := specialize TList<TAnimatedSurface>.Create;
  LitSurfaces := specialize TList<TLitSurface>.Create;
  HazeScrolls := specialize TList<THazeScroll>.Create;
  XraySurfaces := specialize TList<TXraySurface>.Create;
  ConditionalShapes := specialize TList<TConditionalShape>.Create;
  TurbulentSurfaces := specialize TList<TTurbulentSurface>.Create;
  VertexDeformSurfaces := specialize TList<TVertexDeformSurface>.Create;
  BurnSurfaces := specialize TList<TBurnSurface>.Create;
  ReflectColors := specialize TList<TReflectColor>.Create;
  TubeSurfaces := specialize TList<TTubeSurface>.Create;
  NodeWatcher := TNodeWatcher.Create;
finalization
  FreeAndNil(AnimatedSurfaces);
  FreeAndNil(LitSurfaces);
  FreeAndNil(HazeScrolls);
  FreeAndNil(XraySurfaces);
  FreeAndNil(ConditionalShapes);
  FreeAndNil(TurbulentSurfaces);
  FreeAndNil(VertexDeformSurfaces);
  FreeAndNil(BurnSurfaces);
  FreeAndNil(ReflectColors);
  FreeAndNil(TubeSurfaces);
  FreeAndNil(NodeWatcher);
end.
