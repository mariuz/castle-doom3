{ Doom 3 declarations (a small idDeclManager): materials (.mtr), entity
  definitions and model declarations (.def), skins (.skin) and sound shaders
  (.sndshd).

  All declaration files are scanned once and every declaration's body is
  indexed by type and name; bodies are parsed on demand. Like Doom 3, the
  first definition of a name wins. }
unit Doom3Decls;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleLog,
  Doom3Lexer, Doom3Expressions;

const
  { The diffuse image of a lit material without one (TD3Material.DiffuseImage):
    black, drawn without a texture. }
  D3BlackImage = '_black';

type
  TD3DeclType = (dtMaterial, dtEntityDef, dtModel, dtSkin, dtSound, dtTable, dtAF, dtParticle, dtFx,
    dtPda, dtEmail, dtAudio, dtVideo, dtOther);

  { bmAddAlpha: added weighed by its alpha (gl_src_alpha, gl_one; only
    for stages a maskcolor stage's alpha weighs) }
  TD3BlendMode = (bmOpaque, bmBlend, bmAdd, bmFilter, bmInverseFilter, bmAddAlpha);

  { A texture matrix keyword of a stage (idMaterial's MultiplyTextureMatrix). }
  TD3TexOpKind = (toScroll, toScale, toCenterScale, toShear, toRotate);
  TD3TexOp = record
    Kind: TD3TexOpKind;
    A, B: TD3Expr; { B is nil for rotate }
  end;
  TD3TexOps = array of TD3TexOp;

  { A plain stage after the first one: drawn as an overlay. }
  TD3ExtraStage = record
    Image: String;
    Blend: TD3BlendMode;
    ColorExpr: array [0..3] of TD3Expr; { nil means 1; owned by the material }
    TexOps: TD3TexOps;                  { owned by the material }
    AlphaTest: Single;
    { the stage's "if" condition (nil: always drawn); owned }
    Condition: TD3Expr;
    { "vertexColor" / "inverseVertexColor": the stage is modulated by the
      vertex colors (only particles and models with colors have any) }
    VertexColor, InverseVertexColor: Boolean;
    { "zeroClamp": black outside its image (light stages) }
    ZeroClamp: Boolean;
    { "clamp": its edge pixels outside its image (GUIs; else it repeats) }
    Clamp: Boolean;
    { a gl_dst_alpha stage after a maskcolor stage: the mask image (its
      alpha weighs this stage; '' none) }
    MaskImage: String;
    { GUIs: the stage is weighed by the alpha MaskStages[MaskStage - 1]
      wrote (0: it isn't) and added, or blended }
    MaskStage: Integer;
    MaskAdds: Boolean;
  end;
  PD3ExtraStage = ^TD3ExtraStage;

  { A stage with an alpha test that changes ("if parm7 ... alphaTest 0.05 +
    0.3 * (time - parm7)"): one that draws no color (blend gl_zero, gl_one)
    lets its image decide where the surface is, an Edge draws the burning
    edge. Both expressions are owned; Condition nil: always. }
  TD3BurnStage = record
    AlphaTest, Condition: TD3Expr;
    Edge: Boolean;
  end;

  { A parsed material (only what this port renders). Image fields hold image
    programs, e.g. "textures/a_d.tga" or
    "addnormals(textures/a_local.tga,heightmap(textures/a_bmp.tga,4))". }
  TD3Material = class
    Name: String;
    { Found in a .mtr file (otherwise an implicit material named like its
      image, as Doom 3 does). }
    Defined: Boolean;
    DiffuseImage, BumpImage, SpecularImage, EditorImage: String;
    { The first plain blended stage, used when there is no diffuse map
      (glows, decals, windows, skies...). }
    StageImage: String;
    StageBlend: TD3BlendMode;
    { the first stage's mask (TD3ExtraStage.MaskImage) }
    StageMaskImage: String;
    { the first stage's TD3ExtraStage.MaskStage and MaskAdds }
    StageMaskStage: Integer;
    StageMaskAdds: Boolean;
    { the "maskcolor" stages (image, texture matrix, alpha: ColorExpr[3]),
      which only write the alpha that gl_dst_alpha stages after them read
      (the GUIs' heart rate monitors and static) }
    MaskStages: array of TD3ExtraStage;
    { a videomap stage's RoQ file ('' none) and whether it loops }
    VideoMap: String;
    VideoLoop: Boolean;
    StageColor: TVector4;
    AlphaTest: Single;
    Translucent, TwoSided, NonSolid, NoShadows, PlayerClip, MonsterClip: Boolean;
    { "noSelfShadow": the shadows of surfaces with it don't darken surfaces
      with it, only the others (characters, weapons, many models) }
    NoSelfShadow: Boolean;
    { a "renderbump" line: models' own normals are ignored, smooth ones are
      made; "unsmoothedTangents": a vertex has the normal of its largest
      triangle (TD3StaticSurface.ComputeNormals) }
    RenderBump, UnsmoothedTangents: Boolean;
    { Doom 3's surface type (idMaterial::GetSurfaceType, the keywords
      metal, stone, flesh, wood, cardboard, liquid, glass, plastic,
      ricochet, surftype10..15); '' none. It picks a hit's effects:
      smoke_wound_<type>, mtr_wound_<type> (idAnimatedEntity::AddDamageEffect). }
    SurfaceType: String;
    { backSided, forceShadows (idMaterial: the shadow code can't do back
      sided surfaces; forceShadows casts whatever else the material says) }
    BackSided, ForceShadows: Boolean;
    { the stages (the diffusemap / bumpmap / specularmap shorthands are
      stages too), the interaction ones among them, whether the first
      stage blends with what is behind it and whether a stage has an
      alpha test (coverage perforated): CastsShadows' coverage }
    StageCount, InteractionStageCount: Integer;
    FirstStageBlends, HasAlphaTestStage: Boolean;
    { "sort portalSky" (d3xp's textures/smf/portal_sky): the view from the
      info_portalsky entity shows on it }
    PortalSky: Boolean;
    { noOverlays: no decals on it (idMaterial::AllowOverlays) }
    NoOverlays: Boolean;
    { noDamage (SURF_NODAMAGE, textures/common/cushion): no falling damage
      landing on it (idPlayer::CrashLand) }
    NoDamage: Boolean;
    { ladder (SURF_LADDER, textures/common/ladder: a playerclip brush in
      front of a ladder): the player climbs it (idPhysics_Player::CheckLadder) }
    Ladder: Boolean;
    { A surface parameter that clears the solid contents (water, trigger,
      monsterclip, ikclip, aassolid... like Doom 3's clearSolid parms). }
    ClearsSolid: Boolean;
    { A stage needs something we don't render (cube maps, GUIs, mirrors,
      videos, fragment programs). }
    HasSpecialStage: Boolean;
    { Light shaders }
    IsAmbientLight, IsFogLight, IsBlendLight: Boolean;
    LightFalloffImage: String;
    GuiSurf: String;
    { Color registers (red, green, blue, alpha) of the first plain stage
      (for lights: the light's color); nil means 1. Owned. }
    StageColorExpr: array [0..3] of TD3Expr;
    { The first plain stage's "if" condition (nil: always drawn). Owned.
      Weapons' muzzle flashes show with "if ( time + parm4 ) * 8 < 1". }
    StageCondition: TD3Expr;
    { Texture matrix keywords of the diffuse stage and of the first plain
      stage (scroll, translate, scale, centerScale, shear, rotate). Owned. }
    DiffuseTexOps, StageTexOps: TD3TexOps;
    { the first plain stage has "zeroClamp" (or "alphaZeroClamp"): black
      outside its image (light shaders whose image rotates) }
    StageZeroClamp: Boolean;
    { the same stage has "clamp" }
    StageClamp: Boolean;
    { A sky: the image name of a cameraCubeMap (_forward, _back...) or
      cubeMap (_px, _nx...) stage }
    SkyCubeMap: String;
    SkyCameraCubeMap: Boolean;
    { its stage's color (commoutside's is 0.75), and how fast it turns
      around the vertical axis ("texgen wobblesky"'s third number, turns a
      minute) }
    SkyColorExpr: array [0..2] of TD3Expr;
    SkyRotateSpeed: Single;
    { Plain stages after the first one (glows over lit walls, a lamp's red
      and green stages of one image; a light shader's stages each add a
      light: lights/rotate turns its image twice, LightStage) }
    ExtraStages: array of TD3ExtraStage;
    { the burn-away stage (a monster skin's "if parm7 ... alphaTest 0.05 +
      0.3 * (time - parm7)"): its map (the dissolve image) and alpha test
      expression (owned); '' / nil without one }
    BurnImage: String;
    BurnAlphaTest: TD3Expr;
    { the second such stage: the burning edge (its map drawn behind the
      skin where it has just burnt away); '' / nil without one }
    BurnEdgeImage: String;
    BurnEdgeAlphaTest: TD3Expr;
    { all such stages with that map, for the map's entities (erebus3's
      puzzle floor burns away by parm7 and comes back by parm8) }
    BurnStages: array of TD3BurnStage;
    { The first heat haze stage (program heatHaze*.vfp, reading
      _currentRender): the distortion normal map (fragmentMap 1, '' when
      there is no such stage), the mask (fragmentMap 2 of the WithMask
      programs, or ''), the scroll (vertexParm 0, nil means 0; owned)
      and the distortion magnitude (vertexParm 1). }
    HazeNormalMap, HazeMask: String;
    HazeScroll: array [0..1] of TD3Expr;
    HazeMagnitude: Single;
    { The first stage reflecting a cube map ("cubeMap ...", "texgen reflect"):
      the cube map name ('' when there is no such stage), its blend mode
      and color registers (nil means 1; owned). }
    ReflectCubeMap: String;
    { the mask of a reflection stage after a maskcolor one (gl_dst_alpha,
      gl_one: the glass materials), '' none }
    ReflectMaskImage: String;
    ReflectBlend: TD3BlendMode;
    ReflectColorExpr: array [0..3] of TD3Expr;
    { The first "mirrorRenderMap <width> <height>" stage: the size of the
      mirror's render (0 when there is none), its blend mode and color
      registers (nil means 1; owned). Its texture matrix (Doom 3's
      "translate 0.5, 0.5" / "scale 0.5, 0.5" mapping clip coordinates to
      the texture) is not kept: CGE's mirror texture coordinates are
      already 0..1. }
    MirrorWidth, MirrorHeight: Integer;
    MirrorBlend: TD3BlendMode;
    { a remoteRenderMap stage (security monitors: the view of the entity's
      cameraTarget) and its blend; 0: none }
    RemoteWidth, RemoteHeight: Integer;
    RemoteBlend: TD3BlendMode;
    { the image the view renders into (the stage's map, e.g.
      textures/dynamic/camera1: GUIs show it by a material mapping it) }
    RemoteImage: String;
    MirrorColorExpr: array [0..3] of TD3Expr;
    { The first "xrayRenderMap <width> <height>" stage (Resurrection of
      Evil's x-ray windows): the size of the x-ray view's render (0 when
      there is none), its blend mode and color registers (nil means 1;
      owned). The x-ray view is the player's view with only the entities
      that have a "skin_xray", in that skin (R_XrayRender). }
    XrayWidth, XrayHeight: Integer;
    XrayBlend: TD3BlendMode;
    XrayColorExpr: array [0..3] of TD3Expr;
    { "spectrum <n>": a light shader with it lights only the surfaces
      of materials with the same number, and such a surface is lit only
      by those lights (0: none; the x-ray skeletons and their lights). }
    Spectrum: Integer;
    { "deform sprite", "deform tube"...: the deform kind, lowercase, and
      its parameters: a flare's size ("deform flare 24"), expand's and
      move's amount, turbulent's table name, range, time offset and domain
      (expressions; owned) }
    Deform: String;
    DeformTable: String;
    DeformParms: array [0..3] of TD3Expr;
    { "polygonOffset [value]": drawn a little towards the viewer in the
      depth buffer (decals on walls), 0 without }
    PolygonOffset: Single;
    { "decalInfo stay fade ( r g b a ) ( r g b a )": a projected decal
      stays DecalStay seconds, then fades over DecalFade from DecalStart to
      DecalEnd; DecalStay < 0 without }
    DecalStay, DecalFade: Single;
    DecalStart, DecalEnd: TVector4;
    { the diffuse stage's "if" condition (nil: always drawn); owned }
    DiffuseCondition: TD3Expr;
    { the first plain stage's and the diffuse stage's vertexColor /
      inverseVertexColor: the stage is modulated by the model's vertex
      colors (or by 1 - them) }
    StageVertexColor, StageInverseVertexColor: Boolean;
    DiffuseVertexColor, DiffuseInverseVertexColor: Boolean;
    { a second set of interaction stages blended with the first by the
      vertex colors (the first diffuse stage "vertexColor", this one
      "inverseVertexColor": hell's rocks, textures/david/*): its diffuse,
      bump and specular images, the diffuse stage's texture operations
      (owned) and vertex colors; Diffuse2Image '' without }
    Diffuse2Image, Bump2Image, Specular2Image: String;
    Diffuse2TexOps: TD3TexOps;
    Diffuse2VertexColor, Diffuse2InverseVertexColor: Boolean;
    { the colors (rgb, red, colored...) of the diffuse and specular stages
      of both sets, clamped to 0..1 when drawn (RB_SetupInteractionStage:
      the dark trims' "rgb .5"); nil means 1; owned }
    DiffuseColorExpr, SpecularColorExpr, Diffuse2ColorExpr, Specular2ColorExpr: array [0..3] of TD3Expr;
    { Has a mirrorRenderMap stage (MirrorWidth and MirrorHeight set)? }
    function HasMirror: Boolean;
    { Has an xrayRenderMap stage? }
    function HasXray: Boolean;
    { Only stages we can't draw (reflections, heat haze, mirrors, videos):
      drawn as faint glass so windows stay visible }
    function DrawAsGlass: Boolean;
    { Whether its surfaces cast shadows (idMaterial::SurfaceCastsShadow):
      not with noShadows, twoSided (its volume would fight the surface's
      depth), backSided or fogLight, nor when its coverage is translucent:
      "translucent", no stages at all (entityGui, collision), or no
      interaction stage and a first stage that blends with what is behind
      it, unless an alpha test made it perforated; forceShadows wins. }
    function CastsShadows: Boolean;
    { Plain stages drawn over the base appearance: for lit materials the
      first plain stage and the extra ones, otherwise the extra ones. }
    function OverlayCount: Integer;
    { The alpha below which BurnImage hides the surface (Edge: its burning
      edge): the stages whose "if" holds; -1 nothing is hidden, 1000 all. }
    function BurnCutoff(const Ctx: TD3ExprContext; const Edge: Boolean): Single;
    destructor Destroy; override;
    { The stage color for an entity's parameters at a time. }
    function EvalStageColor(const Ctx: TD3ExprContext): TVector4;
    { Does the stage color change with time? }
    function StageColorAnimated: Boolean;
    { A light shader's second stage (an extra stage, or one repeating the
      first one's image), nil without one; LightStageCount counts them all. }
    function SecondLightStage: PD3ExtraStage;
    function LightStageCount: Integer;
    { A light shader's stage K in its order (0 the first stage, whose data
      is StageImage, StageColorExpr...: nil; else an extra or repeat stage) }
    function LightStage(const K: Integer): PD3ExtraStage;
    { stage K's image, condition (nil: always on), texture matrix keywords
      and zeroClamp }
    function LightStageImage(const K: Integer): String;
    function LightStageCondition(const K: Integer): TD3Expr;
    function LightStageTexOps(const K: Integer): TD3TexOps;
    function LightStageZeroClamp(const K: Integer): Boolean;
    function LightStageClamp(const K: Integer): Boolean;
    { stage K's blend mode }
    function LightStageBlend(const K: Integer): TD3BlendMode;
    { the maskcolor stage whose alpha weighs stage K (GUIs; nil: none) and
      whether the stage is added }
    function LightStageMask(const K: Integer; out Adds: Boolean): PD3ExtraStage;
    { does stage K's texture matrix change with time? }
    function LightStageMoves(const K: Integer): Boolean;
    { is stage K on (its condition), its color (nil registers are 1) }
    function LightStageOn(const K: Integer; const Ctx: TD3ExprContext): Boolean;
    function EvalLightStageColor(const K: Integer; const Ctx: TD3ExprContext): TVector4;
    { do stage K's color or condition change with time? }
    function LightStageAnimated(const K: Integer): Boolean;
    { An extra stage's color (nil registers are 1) and whether it changes
      with time. }
    class function EvalExtraStageColor(const Stage: TD3ExtraStage; const Ctx: TD3ExprContext): TVector4; static;
    class function ExtraStageColorAnimated(const Stage: TD3ExtraStage): Boolean; static;
    { Do the texture matrix keywords change with time? }
    class function TexOpsAnimated(const Ops: TD3TexOps): Boolean; static;
    { The texture matrix of some keywords, for CGE's texture coordinates
      (v = 1 - Doom 3's t), as a 4x4 matrix for TextureTransformMatrix3D. }
    class function TexMatrix(const Ops: TD3TexOps; const Ctx: TD3ExprContext): TMatrix4; static;
    { True when the surface has nothing we can draw. }
    function IsInvisible: Boolean;
    { Collides with the player? }
    function IsSolid: Boolean;
    { Blocks the player in a collision model: solid or playerclip. }
    function BlocksPlayer: Boolean;
    { MASK_MONSTERSOLID: solid or monsterclip (not playerclip) }
    function BlocksMonsters: Boolean;
  end;

  { A "model" declaration from a .def file. }
  TD3ModelDecl = class
    Name: String;
    Mesh: String;
    Skin: String;
    Offset: TVector3;
    { Anim name (lowercase) -> md5anim file (the first one listed). An
      anim listing more files (idAnim's synced anims: the player's aim
      down / straight / up) has them as "<name>#1", "<name>#2"... }
    Anims: TStringList;
    { Frame commands: lines "animname=frame command arguments" (frame
      1-based), like "melee_attack1=11 melee melee_zombie_maint_Right". }
    FrameCommands: TStringList;
    { "channel <name> ( joints )": name (lowercase) -> the joint list as
      written (*joint: with its children, -: without) }
    Channels: TStringList;
    constructor Create;
    destructor Destroy; override;
    function AnimFile(const AnimName: String): String;
  end;

  { A skin: material -> material replacements. }
  TD3Skin = class
    Name: String;
    { Lowercase source material (or "*") -> replacement }
    Mapping: TStringList;
    constructor Create;
    destructor Destroy; override;
    function Remap(const Material: String): String;
  end;

  { A sound shader: files and distances. }
  TD3SoundShader = class
    Name: String;
    Files: TStringList;
    MinDistance, MaxDistance, Volume: Single;
    Looping, Omni, Global: Boolean;
    { "leadin": the first file plays once before the loop }
    Leadin: Boolean;
    { "shakes": how much it shakes the view of a player hearing it }
    Shakes: Single;
    { "altSound": the shader a broken light switches to (idLight::BecomeBroken) }
    AltSound: String;
    constructor Create;
    destructor Destroy; override;
  end;

  TD3DeclManager = class
  strict private
    FBodies: array [TD3DeclType] of specialize TDictionary<String, String>;
    FClearHooks: array of TProcedure;
    FMaterials: specialize TObjectDictionary<String, TD3Material>;
    FHighQualityImages: specialize TDictionary<String, Boolean>;
    FModels: specialize TObjectDictionary<String, TD3ModelDecl>;
    FSkins: specialize TObjectDictionary<String, TD3Skin>;
    FSounds: specialize TObjectDictionary<String, TD3SoundShader>;
    FEntityDefs: specialize TObjectDictionary<String, TStringList>;
    FTables: specialize TObjectDictionary<String, TD3Table>;
    FLoaded: Boolean;
    procedure IndexFile(const Path: String; const DefaultType: TD3DeclType);
    procedure ParseEntityDefInto(const Name: String; const Dict: TStringList; const Depth: Integer);
  public
    { A material from its body (without the outer braces); the caller owns it. }
    function ParseMaterial(const Name, Body: String): TD3Material;
    constructor Create;
    destructor Destroy; override;
    { Scan materials/, def/, skins/, sound/ in the virtual file system. }
    procedure LoadAll;
    procedure Clear;
    function DeclCount(const T: TD3DeclType): Integer;
    function HasDecl(const T: TD3DeclType; const Name: String): Boolean;
    { the text between a decl's braces; False if there's no such decl }
    function DeclBody(const T: TD3DeclType; const Name: String; out Body: String): Boolean;
    function DeclNames(const T: TD3DeclType): TStringList;
    { Called by Clear: other units drop their caches of parsed decls. }
    procedure AddClearHook(const Proc: TProcedure);

    { Material by name; never nil (an implicit one when not declared). }
    function Material(const Name: String): TD3Material;
    { An image named by a stage with forceHighQuality, highquality or
      uncompressed (of a material parsed already): its dds/ copy (compressed)
      isn't used. }
    function IsHighQualityImage(const ImageName: String): Boolean;
    { Entity definition with "inherit" resolved: Names=Values, child keys
      override parents. nil when not declared. Owned by the manager. }
    function EntityDef(const Name: String): TStringList;
    function ModelDecl(const Name: String): TD3ModelDecl;
    function Skin(const Name: String): TD3Skin;
    function SoundShader(const Name: String): TD3SoundShader;
    { Table decl by name, nil when missing. }
    function Table(const Name: String): TD3Table;
    property Loaded: Boolean read FLoaded;
  end;

{ Parse an image program at the lexer's position into a normalized string
  without spaces, like "heightmap(textures/a_bmp.tga,4)". }
function ReadImageProgram(const Lexer: TDoom3Lexer): String;

{ "#str_01234" through the string tables (idLangDict: every strings/*.lang
  with "english" in its name), else S as is. Loaded on first use,
  forgotten by Decls.Clear. }
function D3LangString(const S: String): String;

{ The file a sound shader's file name plays, like idWaveFile::Open: the
  .ogg of the same name first (the retail data ships .ogg files under the
  shaders' .wav names), then the name itself; '' when neither exists. }
function D3SoundFile(const Path: String): String;

var
  Decls: TD3DeclManager;
  { .ogg sounds are decoded by Doom3Vorbis (set from env CD3_NATIVE_VORBIS,
    on unless it is 0) }
  NativeVorbis: Boolean = True;
  { env CD3_MASK_STAGES=old: a gl_dst_alpha stage after a maskcolor stage
    is the mask's image at half strength (before 2026-12-10) instead of its
    own image weighed by the mask }
  OldMaskStages: Boolean;

{ Is the named material drawn from both sides ("twoSided")? }
function TwoSidedMaterial(const Name: String): Boolean;

implementation

uses
  Math,
  Doom3Files;

const
  DeclTypeNames: array [TD3DeclType] of String =
    ('material', 'entitydef', 'model', 'skin', 'sound', 'table', 'articulatedfigure', 'particle', 'fx',
     'pda', 'email', 'audio', 'video', '');

function ReadImageProgram(const Lexer: TDoom3Lexer): String;
var
  T: String;
begin
  T := Lexer.NextStr;
  if Lexer.Peek = '(' then
  begin
    Lexer.NextStr;
    Result := LowerCase(T) + '(';
    while not Lexer.AtEnd do
    begin
      Result := Result + ReadImageProgram(Lexer);
      if Lexer.Check(',') then
        Result := Result + ','
      else
      begin
        Lexer.Check(')');
        Break;
      end;
    end;
    Result := Result + ')';
  end else
    Result := StringReplace(T, '\', '/', [rfReplaceAll]);
end;

{ TD3Material }

function TD3Material.IsInvisible: Boolean;
begin
  Result := (DiffuseImage = '') and (StageImage = '');
end;

procedure FreeTexOps(var Ops: TD3TexOps);
var
  I: Integer;
begin
  for I := 0 to High(Ops) do
  begin
    FreeAndNil(Ops[I].A);
    FreeAndNil(Ops[I].B);
  end;
  Ops := nil;
end;

function TD3Material.CastsShadows: Boolean;
var
  Coverage: (cvAuto, cvOpaque, cvTranslucent);
begin
  if ForceShadows then
    Exit(True);
  if NoShadows or TwoSided or BackSided or IsFogLight then
    Exit(False);
  if Translucent then
    Coverage := cvTranslucent
  else
  if HasAlphaTestStage then
    Coverage := cvOpaque
  else
  if StageCount = 0 then
    Coverage := cvTranslucent
  else
  if (InteractionStageCount = 0) and FirstStageBlends then
    Coverage := cvTranslucent
  else
    Coverage := cvOpaque;
  Result := Coverage <> cvTranslucent;
end;

function TD3Material.DrawAsGlass: Boolean;
begin
  Result := IsInvisible and HasSpecialStage and (SkyCubeMap = '') and (GuiSurf = '');
end;

function TD3Material.HasMirror: Boolean;
begin
  Result := (MirrorWidth > 0) and (MirrorHeight > 0);
end;

function TD3Material.HasXray: Boolean;
begin
  Result := (XrayWidth > 0) and (XrayHeight > 0);
end;

function TD3Material.OverlayCount: Integer;
begin
  Result := Length(ExtraStages);
  if (DiffuseImage <> '') and (StageImage <> '') then
    Inc(Result);
end;

function TD3Material.BurnCutoff(const Ctx: TD3ExprContext; const Edge: Boolean): Single;
var
  I: Integer;
begin
  if Edge then
    Result := 1000
  else
    Result := -1;
  for I := 0 to High(BurnStages) do
    if (BurnStages[I].Edge = Edge) and
       ((BurnStages[I].Condition = nil) or (BurnStages[I].Condition.Eval(Ctx) <> 0)) then
    begin
      { shown where any of the stages that are on passes }
      if Result < 0 then
        Result := 1000;
      Result := Min(Result, Max(0, BurnStages[I].AlphaTest.Eval(Ctx)));
    end;
end;

destructor TD3Material.Destroy;
var
  I, J: Integer;
begin
  FreeAndNil(BurnAlphaTest);
  FreeAndNil(BurnEdgeAlphaTest);
  for I := 0 to High(BurnStages) do
  begin
    FreeAndNil(BurnStages[I].AlphaTest);
    FreeAndNil(BurnStages[I].Condition);
  end;
  for I := 0 to High(MaskStages) do
  begin
    FreeAndNil(MaskStages[I].ColorExpr[3]);
    FreeTexOps(MaskStages[I].TexOps);
  end;
  for I := 0 to High(ExtraStages) do
  begin
    FreeAndNil(ExtraStages[I].Condition);
    for J := 0 to 3 do
      FreeAndNil(ExtraStages[I].ColorExpr[J]);
    FreeTexOps(ExtraStages[I].TexOps);
  end;
  for I := 0 to 3 do
  begin
    FreeAndNil(StageColorExpr[I]);
    FreeAndNil(DiffuseColorExpr[I]);
    FreeAndNil(SpecularColorExpr[I]);
    FreeAndNil(Diffuse2ColorExpr[I]);
    FreeAndNil(Specular2ColorExpr[I]);
    FreeAndNil(ReflectColorExpr[I]);
    FreeAndNil(MirrorColorExpr[I]);
    FreeAndNil(XrayColorExpr[I]);
  end;
  for I := 0 to 2 do
    FreeAndNil(SkyColorExpr[I]);
  for I := 0 to 1 do
    FreeAndNil(HazeScroll[I]);
  for I := 0 to 3 do
    FreeAndNil(DeformParms[I]);
  FreeAndNil(StageCondition);
  FreeAndNil(DiffuseCondition);
  FreeTexOps(DiffuseTexOps);
  FreeTexOps(Diffuse2TexOps);
  FreeTexOps(StageTexOps);
  inherited Destroy;
end;

class function TD3Material.TexOpsAnimated(const Ops: TD3TexOps): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(Ops) do
    if ((Ops[I].A <> nil) and Ops[I].A.UsesTime) or ((Ops[I].B <> nil) and Ops[I].B.UsesTime) then
      Exit(True);
  Result := False;
end;

type
  { 2x3 affine texture matrix, rows (s, t) }
  TTexAffine = array [0..1, 0..2] of Single;

function AffineMultiply(const A, B: TTexAffine): TTexAffine;
var
  R, C: Integer;
begin
  { A * B, both as 3x3 with a (0, 0, 1) last row }
  for R := 0 to 1 do
  begin
    for C := 0 to 1 do
      Result[R, C] := A[R, 0] * B[0, C] + A[R, 1] * B[1, C];
    Result[R, 2] := A[R, 0] * B[0, 2] + A[R, 1] * B[1, 2] + A[R, 2];
  end;
end;

var
  OldTexOpsOrder: Boolean = False;

class function TD3Material.TexMatrix(const Ops: TD3TexOps; const Ctx: TD3ExprContext): TMatrix4;
var
  M, K, F: TTexAffine;
  I: Integer;
  A, B, C, S: Single;
begin
  { identity }
  M[0, 0] := 1; M[0, 1] := 0; M[0, 2] := 0;
  M[1, 0] := 0; M[1, 1] := 1; M[1, 2] := 0;
  for I := 0 to High(Ops) do
  begin
    A := 0;
    B := 0;
    if Ops[I].A <> nil then
      A := Ops[I].A.Eval(Ctx);
    if Ops[I].B <> nil then
      B := Ops[I].B.Eval(Ctx);
    case Ops[I].Kind of
      toScroll:
        begin
          K[0, 0] := 1; K[0, 1] := 0; K[0, 2] := A;
          K[1, 0] := 0; K[1, 1] := 1; K[1, 2] := B;
        end;
      toScale:
        begin
          K[0, 0] := A; K[0, 1] := 0; K[0, 2] := 0;
          K[1, 0] := 0; K[1, 1] := B; K[1, 2] := 0;
        end;
      toCenterScale:
        begin
          K[0, 0] := A; K[0, 1] := 0; K[0, 2] := 0.5 - 0.5 * A;
          K[1, 0] := 0; K[1, 1] := B; K[1, 2] := 0.5 - 0.5 * B;
        end;
      toShear:
        begin
          K[0, 0] := 1; K[0, 1] := A; K[0, 2] := -0.5 * A;
          K[1, 0] := B; K[1, 1] := 1; K[1, 2] := -0.5 * B;
        end;
      toRotate:
        begin
          { in cycles, around the texture center (sinTable / cosTable) }
          C := Cos(2 * Pi * A);
          S := Sin(2 * Pi * A);
          K[0, 0] := C; K[0, 1] := -S; K[0, 2] := 0.5 - 0.5 * C + 0.5 * S;
          K[1, 0] := S; K[1, 1] := C;  K[1, 2] := 0.5 - 0.5 * S - 0.5 * C;
        end;
    end;
    { idMaterial::MultiplyTextureMatrix: matrix = old * new, so the new
      keyword applies to the coordinates first and the old ones after it:
      "translate time * -0.02" then "scale .35" scrolls at 0.02, not
      0.35 * 0.02 (le_hell_post's lava, view 2; env CD3_TEXOPS_ORDER=old) }
    if OldTexOpsOrder then
      M := AffineMultiply(K, M)
    else
      M := AffineMultiply(M, K);
  end;
  { CGE's v is 1 - t: F M F with F (s, v) = (s, 1 - v) }
  F[0, 0] := 1; F[0, 1] := 0;  F[0, 2] := 0;
  F[1, 0] := 0; F[1, 1] := -1; F[1, 2] := 1;
  M := AffineMultiply(F, AffineMultiply(M, F));
  Result := TMatrix4.Identity;
  Result.Data[0, 0] := M[0, 0]; Result.Data[1, 0] := M[0, 1]; Result.Data[3, 0] := M[0, 2];
  Result.Data[0, 1] := M[1, 0]; Result.Data[1, 1] := M[1, 1]; Result.Data[3, 1] := M[1, 2];
end;

function TD3Material.EvalStageColor(const Ctx: TD3ExprContext): TVector4;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if StageColorExpr[I] <> nil then
      Result.Data[I] := StageColorExpr[I].Eval(Ctx)
    else
      Result.Data[I] := 1;
end;

function TD3Material.StageColorAnimated: Boolean;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if (StageColorExpr[I] <> nil) and StageColorExpr[I].UsesTime then
      Exit(True);
  Result := False;
end;

function TD3Material.SecondLightStage: PD3ExtraStage;
begin
  Result := LightStage(1);
end;

function TD3Material.LightStageCount: Integer;
begin
  if (StageImage <> '') or (Length(ExtraStages) > 0) then
    Result := 1 + Length(ExtraStages)
  else
    Result := 0;
end;

function TD3Material.LightStage(const K: Integer): PD3ExtraStage;
begin
  if (K < 1) or (K > Length(ExtraStages)) then
    Result := nil
  else
    Result := @ExtraStages[K - 1];
end;

function TD3Material.LightStageImage(const K: Integer): String;
begin
  if K = 0 then
    Result := StageImage
  else
  if LightStage(K) <> nil then
    Result := LightStage(K)^.Image
  else
    Result := '';
end;

function TD3Material.LightStageCondition(const K: Integer): TD3Expr;
begin
  if K = 0 then
    Result := StageCondition
  else
  if LightStage(K) <> nil then
    Result := LightStage(K)^.Condition
  else
    Result := nil;
end;

function TD3Material.LightStageTexOps(const K: Integer): TD3TexOps;
begin
  if K = 0 then
    Result := StageTexOps
  else
  if LightStage(K) <> nil then
    Result := LightStage(K)^.TexOps
  else
    Result := nil;
end;

function TD3Material.LightStageZeroClamp(const K: Integer): Boolean;
begin
  if K = 0 then
    Result := StageZeroClamp
  else
    Result := (LightStage(K) <> nil) and LightStage(K)^.ZeroClamp;
end;

function TD3Material.LightStageClamp(const K: Integer): Boolean;
begin
  if K = 0 then
    Result := StageClamp
  else
    Result := (LightStage(K) <> nil) and LightStage(K)^.Clamp;
end;

function TD3Material.LightStageBlend(const K: Integer): TD3BlendMode;
begin
  if (K = 0) or (LightStage(K) = nil) then
    Result := StageBlend
  else
    Result := LightStage(K)^.Blend;
end;

function TD3Material.LightStageMask(const K: Integer; out Adds: Boolean): PD3ExtraStage;
var
  N: Integer;
begin
  N := 0;
  Adds := False;
  if K = 0 then
  begin
    N := StageMaskStage;
    Adds := StageMaskAdds;
  end else
  if LightStage(K) <> nil then
  begin
    N := LightStage(K)^.MaskStage;
    Adds := LightStage(K)^.MaskAdds;
  end;
  if (N >= 1) and (N <= Length(MaskStages)) then
    Result := @MaskStages[N - 1]
  else
    Result := nil;
end;

function TD3Material.LightStageMoves(const K: Integer): Boolean;
var
  Op: TD3TexOp;
begin
  for Op in LightStageTexOps(K) do
    if ((Op.A <> nil) and Op.A.UsesTime) or ((Op.B <> nil) and Op.B.UsesTime) then
      Exit(True);
  Result := False;
end;

function TD3Material.LightStageOn(const K: Integer; const Ctx: TD3ExprContext): Boolean;
var
  C: TD3Expr;
begin
  C := LightStageCondition(K);
  Result := (C = nil) or (C.Eval(Ctx) <> 0);
end;

function TD3Material.EvalLightStageColor(const K: Integer; const Ctx: TD3ExprContext): TVector4;
begin
  if K = 0 then
    Result := EvalStageColor(Ctx)
  else
  if LightStage(K) <> nil then
    Result := EvalExtraStageColor(LightStage(K)^, Ctx)
  else
    Result := TVector4.Zero;
end;

function TD3Material.LightStageAnimated(const K: Integer): Boolean;
var
  C: TD3Expr;
begin
  C := LightStageCondition(K);
  if (C <> nil) and C.UsesTime then
    Exit(True);
  if K = 0 then
    Result := StageColorAnimated
  else
    Result := (LightStage(K) <> nil) and ExtraStageColorAnimated(LightStage(K)^);
end;

class function TD3Material.EvalExtraStageColor(const Stage: TD3ExtraStage; const Ctx: TD3ExprContext): TVector4;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if Stage.ColorExpr[I] <> nil then
      Result.Data[I] := Stage.ColorExpr[I].Eval(Ctx)
    else
      Result.Data[I] := 1;
end;

class function TD3Material.ExtraStageColorAnimated(const Stage: TD3ExtraStage): Boolean;
var
  I: Integer;
begin
  for I := 0 to 3 do
    if (Stage.ColorExpr[I] <> nil) and Stage.ColorExpr[I].UsesTime then
      Exit(True);
  Result := False;
end;

function TD3Material.IsSolid: Boolean;
begin
  Result := not NonSolid;
end;

function TD3Material.BlocksPlayer: Boolean;
begin
  Result := PlayerClip or not (NonSolid or ClearsSolid);
end;

function TD3Material.BlocksMonsters: Boolean;
begin
  Result := MonsterClip or not (NonSolid or ClearsSolid);
end;

{ TD3ModelDecl }

constructor TD3ModelDecl.Create;
begin
  inherited Create;
  Anims := TStringList.Create;
  FrameCommands := TStringList.Create;
  Channels := TStringList.Create;
end;

destructor TD3ModelDecl.Destroy;
begin
  Anims.Free;
  FrameCommands.Free;
  Channels.Free;
  inherited Destroy;
end;

function TD3ModelDecl.AnimFile(const AnimName: String): String;
begin
  Result := Anims.Values[LowerCase(AnimName)];
end;

{ TD3Skin }

constructor TD3Skin.Create;
begin
  inherited Create;
  Mapping := TStringList.Create;
end;

destructor TD3Skin.Destroy;
begin
  Mapping.Free;
  inherited Destroy;
end;

function SkinDeclName(const S: String): String; forward;

function TD3Skin.Remap(const Material: String): String;
var
  I: Integer;
begin
  I := Mapping.IndexOfName(LowerCase(Material));
  { a surface's material named with an extension is the same material
    (idDeclManager::MakeNameCanonical) }
  if (I < 0) and (GetEnvironmentVariable('CD3_SKIN_EXT') <> '1') then
    I := Mapping.IndexOfName(LowerCase(SkinDeclName(Material)));
  if I < 0 then
    I := Mapping.IndexOfName('*');
  if I >= 0 then
    Result := Mapping.ValueFromIndex[I]
  else
    Result := Material;
end;

{ TD3SoundShader }

constructor TD3SoundShader.Create;
begin
  inherited Create;
  Files := TStringList.Create;
  MinDistance := 1;
  MaxDistance := 10;
  Volume := 0;
end;

destructor TD3SoundShader.Destroy;
begin
  Files.Free;
  inherited Destroy;
end;

{ TD3DeclManager }

constructor TD3DeclManager.Create;
var
  T: TD3DeclType;
begin
  inherited Create;
  for T := Low(T) to High(T) do
    FBodies[T] := specialize TDictionary<String, String>.Create;
  FMaterials := specialize TObjectDictionary<String, TD3Material>.Create([doOwnsValues]);
  FHighQualityImages := specialize TDictionary<String, Boolean>.Create;
  FModels := specialize TObjectDictionary<String, TD3ModelDecl>.Create([doOwnsValues]);
  FSkins := specialize TObjectDictionary<String, TD3Skin>.Create([doOwnsValues]);
  FSounds := specialize TObjectDictionary<String, TD3SoundShader>.Create([doOwnsValues]);
  FEntityDefs := specialize TObjectDictionary<String, TStringList>.Create([doOwnsValues]);
  FTables := specialize TObjectDictionary<String, TD3Table>.Create([doOwnsValues]);
end;

destructor TD3DeclManager.Destroy;
var
  T: TD3DeclType;
begin
  Clear;
  for T := Low(T) to High(T) do
    FBodies[T].Free;
  FMaterials.Free;
  FHighQualityImages.Free;
  FModels.Free;
  FSkins.Free;
  FSounds.Free;
  FEntityDefs.Free;
  FTables.Free;
  inherited Destroy;
end;

procedure TD3DeclManager.AddClearHook(const Proc: TProcedure);
begin
  SetLength(FClearHooks, Length(FClearHooks) + 1);
  FClearHooks[High(FClearHooks)] := Proc;
end;

var
  LangStrings: specialize TDictionary<String, String>;

function D3LangString(const S: String): String;
var
  Files: TStringList;
  F, Key, Value: String;
  L: TDoom3Lexer;
begin
  { (Doom 3 BFG also names its fonts there: "#font_an") }
  if (Length(S) < 5) or not (SameText(Copy(S, 1, 5), '#str_') or SameText(Copy(S, 1, 6), '#font_')) then
    Exit(S);
  if LangStrings = nil then
  begin
    LangStrings := specialize TDictionary<String, String>.Create;
    Files := D3Fs.FindFiles('strings/', '.lang');
    try
      for F in Files do
        if Pos('english', LowerCase(ExtractFileName(F))) > 0 then
        begin
          Value := D3Fs.ReadText(F);
          { Doom 3 BFG's files start with a UTF-8 byte order mark }
          if Copy(Value, 1, 3) = #$EF#$BB#$BF then
            Delete(Value, 1, 3);
          L := TDoom3Lexer.Create(Value);
          try
            if L.Peek = '{' then
              L.Next(Key);
            while L.Next(Key) and (Key <> '}') do
            begin
              Value := L.NextStr;
              { idLangDict: a later file replaces a key }
              LangStrings.AddOrSetValue(LowerCase(Key), Value);
            end;
          finally
            L.Free;
          end;
        end;
      WritelnLog('Doom3Decls', 'Strings: %d from %d files', [LangStrings.Count, Files.Count]);
    finally
      Files.Free;
    end;
  end;
  if not LangStrings.TryGetValue(LowerCase(Trim(S)), Result) then
    Result := S;
end;

function D3SoundFile(const Path: String): String;
begin
  Result := ChangeFileExt(Path, '.ogg');
  if D3Fs.FileExists(Result) then
  begin
    { decoded by the port itself (Doom3Vorbis, as a sound format of the
      engine: Doom3VorbisSound): "<name>.ogg.d3ogg"; env
      CD3_NATIVE_VORBIS=0 leaves the .ogg to the engine's Vorbis library }
    if NativeVorbis then
      Result := Result + '.d3ogg';
    Exit;
  end;
  Result := Path;
  if D3Fs.FileExists(Result) then
    Exit;
  { Doom 3 BFG has every sound as a generated .idwav, read as a .wav }
  Result := ChangeFileExt(Path, '.wav');
  if not (D3Fs.IsBfg and D3Fs.FileExists(Result)) then
    Result := '';
end;

procedure TD3DeclManager.Clear;
var
  T: TD3DeclType;
  Proc: TProcedure;
begin
  FreeAndNil(LangStrings);
  for Proc in FClearHooks do
    Proc();
  for T := Low(T) to High(T) do
    FBodies[T].Clear;
  FMaterials.Clear;
  FHighQualityImages.Clear;
  FModels.Clear;
  FSkins.Clear;
  FSounds.Clear;
  FEntityDefs.Clear;
  FTables.Clear;
  FLoaded := False;
end;

procedure TD3DeclManager.IndexFile(const Path: String; const DefaultType: TD3DeclType);
var
  Lexer: TDoom3Lexer;
  Tok, Name, Body: String;
  T, DeclType: TD3DeclType;
  Start, Dot: Integer;
begin
  Lexer := TDoom3Lexer.Create(D3Fs.ReadText(Path));
  try
    while Lexer.Next(Tok) do
    begin
      if Tok = '{' then
      begin
        { stray block, skip it }
        Lexer.SkipBracedSection;
        Continue;
      end;
      DeclType := DefaultType;
      Name := Tok;
      for T := Low(T) to Pred(dtOther) do
        if SameText(Tok, DeclTypeNames[T]) and (Lexer.Peek <> '{') then
        begin
          DeclType := T;
          Name := Lexer.NextStr;
          Break;
        end;
      if (DeclType = DefaultType) and (DefaultType = dtOther) and (Lexer.Peek <> '{') then
      begin
        { an unknown typed decl: particle, fx, export... followed by its name }
        DeclType := dtOther;
        Name := Lexer.NextStr;
      end;
      if not Lexer.Check('{') then
        Continue;
      Start := Lexer.Position;
      Lexer.SkipBracedSection;
      Body := Copy(Lexer.Text, Start, Lexer.Position - 1 - Start);
      Name := LowerCase(StringReplace(Name, '\', '/', [rfReplaceAll]));
      FBodies[DeclType].TryAdd(Name, Body);
      { Doom 3's decl names lose what follows their last dot
        (idDeclManager::MakeNameCanonical): Resurrection of Evil's
        "textures/base_trim/a_reactorpipe_05_fin.tga" is the maps'
        "textures/base_trim/a_reactorpipe_05_fin" (erebus5's pipes) }
      if DeclType = dtMaterial then
      begin
        Dot := LastDelimiter('./', Name);
        if (Dot > 0) and (Name[Dot] = '.') then
          FBodies[DeclType].TryAdd(Copy(Name, 1, Dot - 1), Body);
      end;
    end;
  finally
    Lexer.Free;
  end;
end;

procedure TD3DeclManager.LoadAll;

  procedure IndexDir(const Dir, Ext: String; const DefaultType: TD3DeclType);
  var
    Files: TStringList;
    F: String;
  begin
    Files := D3Fs.FindFiles(Dir, Ext);
    try
      { only the files right in the folder, like Doom 3's decl folders
        (idFileSystemLocal::GetFileList leaves out subfolders): Doom 3
        BFG's sound/temp/ and sound/44/temp/ have old sound shaders of the
        same names, which came first (the imp's sight sound, the player's
        death and pain sounds were missing) }
      for F in Files do
        if Pos('/', Copy(F, Length(Dir) + 1, MaxInt)) = 0 then
          IndexFile(F, DefaultType);
    finally
      Files.Free;
    end;
  end;

begin
  Clear;
  IndexDir('materials/', '.mtr', dtMaterial);
  IndexDir('def/', '.def', dtOther);
  IndexDir('skins/', '.skin', dtSkin);
  IndexDir('sound/', '.sndshd', dtSound);
  IndexDir('af/', '.af', dtAF);
  IndexDir('particles/', '.prt', dtParticle);
  IndexDir('fx/', '.fx', dtFx);
  { PDAs: pda, email, audio and video decls together (Doom 3's "pdas",
    Resurrection of Evil's and Doom 3 BFG's "newpdas", which come first:
    the first definition wins, and the test PK4's "pdas/test.pda" has its
    own "personal") }
  IndexDir('newpdas/', '.pda', dtOther);
  IndexDir('pdas/', '.pda', dtOther);
  FLoaded := True;
  WritelnLog('Doom3Decls', 'Indexed %d materials, %d entityDefs, %d models, %d skins, %d sound shaders, %d articulated figures, %d particles, %d fx',
    [FBodies[dtMaterial].Count, FBodies[dtEntityDef].Count, FBodies[dtModel].Count,
     FBodies[dtSkin].Count, FBodies[dtSound].Count, FBodies[dtAF].Count,
     FBodies[dtParticle].Count, FBodies[dtFx].Count]);
end;

function TD3DeclManager.DeclCount(const T: TD3DeclType): Integer;
begin
  Result := FBodies[T].Count;
end;

function TD3DeclManager.DeclBody(const T: TD3DeclType; const Name: String; out Body: String): Boolean;
begin
  Result := FBodies[T].TryGetValue(LowerCase(Name), Body);
end;

function TD3DeclManager.HasDecl(const T: TD3DeclType; const Name: String): Boolean;
begin
  Result := FBodies[T].ContainsKey(LowerCase(Name));
end;

function TD3DeclManager.DeclNames(const T: TD3DeclType): TStringList;
var
  K: String;
begin
  Result := TStringList.Create;
  for K in FBodies[T].Keys do
    Result.Add(K);
  Result.Sort;
end;

function ParseBlend(const Lexer: TDoom3Lexer; out Special, Src: String): TD3BlendMode;
var
  Dst: String;
begin
  Special := '';
  Src := LowerCase(Lexer.NextStr);
  Dst := '';
  if Lexer.Check(',') then
    Dst := LowerCase(Lexer.NextStr);
  if (Src = 'diffusemap') or (Src = 'bumpmap') or (Src = 'specularmap') then
  begin
    Special := Src;
    Exit(bmOpaque);
  end;
  if Src = 'add' then Exit(bmAdd);
  if Src = 'blend' then Exit(bmBlend);
  if (Src = 'filter') or (Src = 'modulate') then Exit(bmFilter);
  if Src = 'none' then
  begin
    Special := 'none';
    Exit(bmOpaque);
  end;
  if (Src = 'gl_one') and (Dst = 'gl_zero') then Exit(bmOpaque);
  { what "blend none" stands for: draws no color }
  if (Src = 'gl_zero') and (Dst = 'gl_one') then
  begin
    Special := 'none';
    Exit(bmOpaque);
  end;
  if (Src = 'gl_one') and (Dst = 'gl_one') then Exit(bmAdd);
  if (Src = 'gl_src_alpha') and (Dst = 'gl_one') then Exit(bmAdd);
  if (Src = 'gl_src_alpha') and (Dst = 'gl_one_minus_src_alpha') then Exit(bmBlend);
  if ((Src = 'gl_dst_color') and (Dst = 'gl_zero')) or
     ((Src = 'gl_zero') and (Dst = 'gl_src_color')) then Exit(bmFilter);
  { blood decals: the image darkens what is behind it (dest * (1 - src)) }
  if (Src = 'gl_zero') and (Dst = 'gl_one_minus_src_color') then Exit(bmInverseFilter);
  if Dst = 'gl_one' then Exit(bmAdd);
  Result := bmBlend;
end;

{ Split "a, b, c" at top level commas (not inside brackets / parentheses). }
{ Split a line of whitespace separated Doom 3 expressions (deform
  turbulent's table, range, timeOfs, domain): an expression continues
  through operators and inside parentheses / brackets, like Doom 3's
  idMaterial::ParseExpression stops at a token that can't continue it. }
function SplitExpressions(const S: String): TStringArray;
var
  I, Depth, Start: Integer;
  Prev, Next: Char;

  function NextNonSpace(From: Integer): Char;
  begin
    while (From <= Length(S)) and (S[From] in [' ', #9]) do
      Inc(From);
    if From <= Length(S) then
      Result := S[From]
    else
      Result := #0;
  end;

begin
  Result := nil;
  Depth := 0;
  Start := 1;
  Prev := #0;
  for I := 1 to Length(S) do
  begin
    if S[I] in ['(', '['] then
      Inc(Depth)
    else
    if S[I] in [')', ']'] then
      Dec(Depth)
    else
    if (S[I] in [' ', #9]) and (Depth = 0) then
    begin
      Next := NextNonSpace(I);
      if not (Prev in ['*', '/', '+', '-', '%', #0]) and not (Next in ['*', '/', '+', '%', #0]) and
         (Trim(Copy(S, Start, I - Start)) <> '') then
      begin
        Result := Concat(Result, [Trim(Copy(S, Start, I - Start))]);
        Start := I + 1;
      end;
    end;
    if not (S[I] in [' ', #9]) then
      Prev := S[I];
  end;
  if Trim(Copy(S, Start, MaxInt)) <> '' then
    Result := Concat(Result, [Trim(Copy(S, Start, MaxInt))]);
end;

function SplitTopLevel(const S: String): TStringArray;
var
  I, Depth, Start: Integer;
begin
  Result := nil;
  Depth := 0;
  Start := 1;
  for I := 1 to Length(S) do
  begin
    if S[I] in ['(', '['] then
      Inc(Depth)
    else
    if S[I] in [')', ']'] then
      Dec(Depth)
    else
    if (S[I] = ',') and (Depth = 0) then
    begin
      Result := Concat(Result, [Trim(Copy(S, Start, I - Start))]);
      Start := I + 1;
    end;
  end;
  Result := Concat(Result, [Trim(Copy(S, Start, MaxInt))]);
end;

{ Image options that may precede the image of a stage's fragmentMap. }
function IsFragmentMapOption(const S: String): Boolean;
begin
  Result := (S = 'cubemap') or (S = 'cameracubemap') or (S = 'nearest') or
    (S = 'linear') or (S = 'clamp') or (S = 'noclamp') or (S = 'zeroclamp') or
    (S = 'alphazeroclamp') or (S = 'forcehighquality') or (S = 'highquality') or
    (S = 'uncompressed') or (S = 'nopicmip');
end;

function TD3DeclManager.ParseMaterial(const Name, Body: String): TD3Material;
var
  Lexer: TDoom3Lexer;
  Tok, L, Special, StageMap, Line: String;
  { the last maskcolor stage's image (its alpha is a mask) and this
    stage's blend source factor }
  MaskImage, StageBlendSrc, StageMask: String;
  MaskedBy: Integer;
  MaskedAdds: Boolean;
  { the last bump map stage since the last diffuse stage, and whether
    this stage is the second set's diffuse stage }
  BumpSinceDiffuse: String;
  IsLayer2: Boolean;
  StageBlendMode: TD3BlendMode;
  StageSpecial, HasBlend, HasStageColor, StageSkyTexGen, StageVC, StageInvVC, StageMaskColor: Boolean;
  StageCubeMap: String;
  StageCameraCubeMap, StageReflectTexGen, StageHighQuality, StageZeroClampFlag, StageClampFlag: Boolean;
  StageMirrorW, StageMirrorH, StageRemoteW, StageRemoteH, StageXrayW, StageXrayH: Integer;
  StageProgram: String;
  StageFragmentMaps: array [0..2] of String;
  StageVertexParms: array [0..1] of String;
  StageAlphaTest: Single;
  StageAlphaTestExpr: TD3Expr;
  StageAlphaTestText, StageCondText: String;
  Regs: array [0..3] of TD3Expr;
  StageCond: TD3Expr;
  Parts: TStringArray;
  I: Integer;
  StageOps: TD3TexOps;
  { the first bump map stage's texture transformation }
  BumpOps: TD3TexOps;

  procedure AddOp(const Kind: TD3TexOpKind; const Text: String; const TwoArgs: Boolean);
  var
    Args: TStringArray;
    Op: TD3TexOp;
  begin
    Args := SplitTopLevel(Text);
    Op.Kind := Kind;
    Op.A := nil;
    Op.B := nil;
    if Length(Args) > 0 then
      Op.A := ParseD3ExpressionString(Args[0], @Table);
    if TwoArgs and (Length(Args) > 1) then
      Op.B := ParseD3ExpressionString(Args[1], @Table);
    if (Op.A = nil) or (TwoArgs and (Op.B = nil)) then
    begin
      FreeAndNil(Op.A);
      FreeAndNil(Op.B);
      Exit;
    end;
    StageOps := Concat(StageOps, [Op]);
  end;

  procedure SetReg(const Index: Integer; const Text: String);
  begin
    FreeAndNil(Regs[Index]);
    Regs[Index] := ParseD3ExpressionString(Text, @Table);
  end;

begin
  HasStageColor := False;
  MaskImage := '';
  BumpSinceDiffuse := '';
  StageCond := nil;
  for I := 0 to 3 do
    Regs[I] := nil;
  Result := TD3Material.Create;
  Result.Name := Name;
  Result.Defined := True;
  Result.AlphaTest := -1;
  Result.DecalStay := -1;
  Result.StageColor := Vector4(1, 1, 1, 1);
  Lexer := TDoom3Lexer.Create(Body);
  try
    while Lexer.Next(Tok) do
    begin
      L := LowerCase(Tok);
      if Tok = '{' then
      begin
        { a stage }
        StageMap := '';
        StageBlendMode := bmOpaque;
        Special := '';
        StageBlendSrc := '';
        StageMask := '';
        StageSpecial := False;
        StageCubeMap := '';
        StageCameraCubeMap := False;
        StageSkyTexGen := False;
        StageReflectTexGen := False;
        StageMirrorW := 0;
        StageXrayW := 0;
        StageXrayH := 0;
        StageRemoteW := 0;
        StageRemoteH := 0;
        StageMirrorH := 0;
        StageProgram := '';
        for I := 0 to High(StageFragmentMaps) do
          StageFragmentMaps[I] := '';
        for I := 0 to High(StageVertexParms) do
          StageVertexParms[I] := '';
        HasBlend := False;
        StageAlphaTest := -1;
        StageAlphaTestExpr := nil;
        StageAlphaTestText := '';
        StageCondText := '';
        StageVC := False;
        StageMaskColor := False;
        StageInvVC := False;
        StageHighQuality := False;
        StageZeroClampFlag := False;
        StageClampFlag := False;
        FreeAndNil(StageCond);
        for I := 0 to 3 do
          FreeAndNil(Regs[I]);
        FreeTexOps(StageOps);
        while Lexer.Next(Tok) and (Tok <> '}') do
        begin
          L := LowerCase(Tok);
          if (L = 'scroll') or (L = 'translate') then
            AddOp(toScroll, Lexer.RestOfLine, True)
          else
          if L = 'scale' then
            AddOp(toScale, Lexer.RestOfLine, True)
          else
          if L = 'centerscale' then
            AddOp(toCenterScale, Lexer.RestOfLine, True)
          else
          if L = 'shear' then
            AddOp(toShear, Lexer.RestOfLine, True)
          else
          if L = 'rotate' then
            AddOp(toRotate, Lexer.RestOfLine, False)
          else
          if (L = 'cameracubemap') or (L = 'cubemap') then
          begin
            StageCubeMap := Lexer.NextStr;
            StageCameraCubeMap := L = 'cameracubemap';
            StageSpecial := True;
          end else
          if L = 'texgen' then
          begin
            { skybox / wobblesky: a sky; reflect, screen...: not one }
            L := LowerCase(Lexer.NextStr);
            if (L = 'skybox') or (L = 'wobblesky') then
              StageSkyTexGen := True;
            if L = 'reflect' then
              StageReflectTexGen := True;
            if L = 'wobblesky' then
            begin
              { the wobble's degrees and speed (a twentieth of a degree in
                the retail data: not done), the turning }
              Parts := Trim(StringReplace(Lexer.RestOfLine, #9, ' ', [rfReplaceAll])).Split([' '],
                TStringSplitOptions.ExcludeEmpty);
              if Length(Parts) >= 3 then
                Result.SkyRotateSpeed := StrToFloatDef(Parts[2], 0);
            end else
              Lexer.SkipLine;
            StageSpecial := True;
          end else
          if (L = 'program') or (L = 'fragmentprogram') or (L = 'vertexprogram') then
          begin
            { the vertex and fragment programs have the same name }
            StageProgram := LowerCase(Lexer.NextStr);
            StageSpecial := True;
          end else
          if L = 'vertexparm' then
          begin
            I := Lexer.ReadInt;
            Line := Lexer.RestOfLine;
            if (I >= 0) and (I <= High(StageVertexParms)) then
              StageVertexParms[I] := Line;
          end else
          if L = 'fragmentmap' then
          begin
            I := Lexer.ReadInt;
            { options before the image }
            while IsFragmentMapOption(LowerCase(Lexer.Peek)) do
              Lexer.NextStr;
            Line := ReadImageProgram(Lexer);
            if (I >= 0) and (I <= High(StageFragmentMaps)) then
              StageFragmentMaps[I] := Line;
          end else
          if (L = 'red') or (L = 'green') or (L = 'blue') or (L = 'alpha') then
          begin
            Line := Lexer.RestOfLine;
            if L = 'red' then SetReg(0, Line) else
            if L = 'green' then SetReg(1, Line) else
            if L = 'blue' then SetReg(2, Line) else
              SetReg(3, Line);
          end else
          if (L = 'rgb') or (L = 'rgba') then
          begin
            Line := Lexer.RestOfLine;
            for I := 0 to 2 do
              SetReg(I, Line);
            if L = 'rgba' then
              SetReg(3, Line);
          end else
          if L = 'color' then
          begin
            Parts := SplitTopLevel(Lexer.RestOfLine);
            for I := 0 to Min(3, High(Parts)) do
              SetReg(I, Parts[I]);
          end else
          if L = 'colored' then
          begin
            { the entity's shader parameters: a light's _color }
            for I := 0 to 3 do
              SetReg(I, 'parm' + IntToStr(I));
          end else
          if L = 'blend' then
          begin
            StageBlendMode := ParseBlend(Lexer, Special, StageBlendSrc);
            HasBlend := True;
          end else
          if L = 'maskcolor' then
            { writes no color (only alpha or depth: a mask for the next
              stages' gl_dst_alpha blends, glass2's reflection) }
            StageMaskColor := True
          else
          if L = 'map' then
            StageMap := ReadImageProgram(Lexer)
          else
          if L = 'videomap' then
          begin
            { videomap [loop] <file.roq>: a RoQ video (idCinematic) }
            Line := Lexer.NextStr;
            if LowerCase(Line) = 'loop' then
            begin
              Result.VideoLoop := True;
              Line := Lexer.NextStr;
            end;
            if Result.VideoMap = '' then
              Result.VideoMap := LowerCase(StringReplace(Line, '\', '/', [rfReplaceAll]));
            StageSpecial := True;
          end else
          if L = 'alphatest' then
          begin
            { a number, or an expression of time and parms (burn-away) }
            FreeAndNil(StageAlphaTestExpr);
            StageAlphaTestText := Lexer.RestOfLine;
            StageAlphaTestExpr := ParseD3ExpressionString(StageAlphaTestText, @Table);
            if (StageAlphaTestExpr <> nil) and StageAlphaTestExpr.IsConstant then
            begin
              StageAlphaTest := StageAlphaTestExpr.Eval(Default(TD3ExprContext));
              FreeAndNil(StageAlphaTestExpr);
            end else
              StageAlphaTest := 0;
          end else
          if L = 'if' then
          begin
            FreeAndNil(StageCond);
            StageCondText := Lexer.RestOfLine;
            StageCond := ParseD3ExpressionString(StageCondText, @Table);
          end else
          if L = 'bumpyenvironment' then
          begin
            { a cube map reflection perturbed by the bump map (Doom 3 does
              that for every "texgen reflect" stage of a material with a
              bump map: see ReflectionAppearance) }
            StageCubeMap := Lexer.NextStr;
            StageReflectTexGen := True;
            StageSpecial := True;
          end else
          if L = 'remoterendermap' then
          begin
            { remoteRenderMap <width> <height>: the scene from the entity's
              cameraTarget }
            StageRemoteW := Lexer.ReadInt;
            StageRemoteH := Lexer.ReadInt;
            StageSpecial := True;
          end else
          if L = 'xrayrendermap' then
          begin
            { xrayRenderMap <width> <height>: the x-ray view at the
              fragment's place on the screen }
            StageXrayW := Lexer.ReadInt;
            StageXrayH := Lexer.ReadInt;
            StageSpecial := True;
          end else
          if L = 'mirrorrendermap' then
          begin
            { mirrorRenderMap <width> <height>: the scene rendered from the
              mirrored camera }
            StageMirrorW := Lexer.ReadInt;
            StageMirrorH := Lexer.ReadInt;
            StageSpecial := True;
          end else
          if L = 'vertexcolor' then
            StageVC := True
          else
          if (L = 'forcehighquality') or (L = 'highquality') or (L = 'uncompressed') then
            StageHighQuality := True
          else
          if (L = 'zeroclamp') or (L = 'alphazeroclamp') then
            StageZeroClampFlag := True
          else
          if L = 'clamp' then
            StageClampFlag := True
          else
          if L = 'inversevertexcolor' then
            StageInvVC := True
          else
          if (L = 'cubemap') or (L = 'cameracubemap') or
             (L = 'soundmap') or (L = 'remoterendermap') or (L = 'texgen') then
            StageSpecial := True
          else
          if Tok = '{' then
            Lexer.SkipBracedSection;
        end;
        { the stage counts for CastsShadows' coverage }
        if Result.StageCount = 0 then
          { Doom 3: a destination blend other than zero, or a source
            blend reading the destination (filter); "blend none" is
            gl_zero, gl_one }
          Result.FirstStageBlends := (Special = 'none') or
            (HasBlend and (StageBlendMode <> bmOpaque));
        Inc(Result.StageCount);
        if (Special = 'diffusemap') or (Special = 'bumpmap') or (Special = 'specularmap') then
          Inc(Result.InteractionStageCount);
        if (StageAlphaTest >= 0) or (StageAlphaTestExpr <> nil) then
          Result.HasAlphaTestStage := True;
        if StageHighQuality and (StageMap <> '') then
          FHighQualityImages.AddOrSetValue(LowerCase(StageMap), True);
        { heat haze: the first stage with a heatHaze* program }
        if (Copy(StageProgram, 1, Length('heathaze')) = 'heathaze') and
           (Result.HazeNormalMap = '') and (StageFragmentMaps[1] <> '') then
        begin
          Result.HazeNormalMap := StageFragmentMaps[1];
          if Pos('withmask', StageProgram) > 0 then
            Result.HazeMask := StageFragmentMaps[2];
          Parts := SplitTopLevel(StageVertexParms[0]);
          for I := 0 to Min(1, High(Parts)) do
            Result.HazeScroll[I] := ParseD3ExpressionString(Parts[I], @Table);
          Result.HazeMagnitude := D3StrToFloat(Trim(StageVertexParms[1]), 1);
        end;
        { reflection: the first cube map stage with "texgen reflect" }
        if (StageCubeMap <> '') and StageReflectTexGen and (Result.ReflectCubeMap = '') then
        begin
          Result.ReflectCubeMap := StageCubeMap;
          if StageBlendSrc = 'gl_dst_alpha' then
            Result.ReflectMaskImage := MaskImage;
          if HasBlend then
            Result.ReflectBlend := StageBlendMode
          else
            Result.ReflectBlend := bmOpaque;
          for I := 0 to 3 do
          begin
            Result.ReflectColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
        end;
        { a stage that writes no color draws nothing here (drawn as the
          material's image it made Mars City's windows white) }
        MaskedBy := 0;
        MaskedAdds := StageBlendMode = bmAdd;
        if StageMaskColor and (StageMap <> '') then
        begin
          SetLength(Result.MaskStages, Length(Result.MaskStages) + 1);
          Result.MaskStages[High(Result.MaskStages)] := Default(TD3ExtraStage);
          Result.MaskStages[High(Result.MaskStages)].Image := StageMap;
          Result.MaskStages[High(Result.MaskStages)].ColorExpr[3] := Regs[3];
          Regs[3] := nil;
          Result.MaskStages[High(Result.MaskStages)].TexOps := StageOps;
          StageOps := nil;
          Result.MaskStages[High(Result.MaskStages)].Clamp := StageClampFlag;
          Result.MaskStages[High(Result.MaskStages)].ZeroClamp := StageZeroClampFlag;
        end else
        if StageBlendSrc = 'gl_dst_alpha' then
          MaskedBy := Length(Result.MaskStages);
        if StageMaskColor then
        begin
          { the alpha it writes weighs the next gl_dst_alpha stages: an
            alpha made from an image's brightness (the beams' makealpha) or
            the image's own (hell's lava rocks' lavascroll: the glow only
            in the lava's cracks; on Doom 3 BFG data from its plain
            version, BfgPlainUrl). Env CD3_PLAIN_MASKS=0: only makealpha
            ones, the others' stages drawn as they are }
          if SameText(Copy(StageMap, 1, 10), 'makealpha(') or
             (GetEnvironmentVariable('CD3_PLAIN_MASKS') <> '0') then
            MaskImage := StageMap
          else
            MaskImage := '';
          StageMap := '';
        end else
        { a stage weighed by the alpha a maskcolor stage wrote
          (gl_dst_alpha, gl_one: the flashlight and helmet beams' dust,
          the lost soul's flames): its own image weighed by the mask's
          alpha (drawn over the whole quad, the dust was a white slab
          in front of erebus5's hazmat zombies) }
        if (StageBlendSrc = 'gl_dst_alpha') and (MaskImage <> '') and
           (StageMap <> '') then
        begin
          if OldMaskStages then
          begin
            StageMap := MaskImage;
            FreeTexOps(StageOps);
            StageOps := nil;
            for I := 0 to 2 do
              SetReg(I, '0.5');
          end else
            { its own image (scrolled, colored) weighed by the mask's
              alpha, like the destination alpha the maskcolor stage
              wrote (the lost soul's lostfx flames) }
            StageMask := MaskImage;
          StageBlendMode := bmAddAlpha;
        end;
        { a remote view: the first remoteRenderMap stage }
        if (StageRemoteW > 0) and (StageRemoteH > 0) and (Result.RemoteWidth = 0) then
        begin
          Result.RemoteWidth := StageRemoteW;
          Result.RemoteImage := LowerCase(StageMap);
          Result.RemoteHeight := StageRemoteH;
          if HasBlend then
            Result.RemoteBlend := StageBlendMode
          else
            Result.RemoteBlend := bmOpaque;
        end;
        { a mirror: the first mirrorRenderMap stage }
        if (StageMirrorW > 0) and (StageMirrorH > 0) and not Result.HasMirror then
        begin
          Result.MirrorWidth := StageMirrorW;
          Result.MirrorHeight := StageMirrorH;
          if HasBlend then
            Result.MirrorBlend := StageBlendMode
          else
            Result.MirrorBlend := bmOpaque;
          for I := 0 to 3 do
          begin
            Result.MirrorColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
        end;
        { an x-ray window: the first xrayRenderMap stage }
        if (StageXrayW > 0) and (StageXrayH > 0) and not Result.HasXray then
        begin
          Result.XrayWidth := StageXrayW;
          Result.XrayHeight := StageXrayH;
          if HasBlend then
            Result.XrayBlend := StageBlendMode
          else
            Result.XrayBlend := bmOpaque;
          for I := 0 to 3 do
          begin
            Result.XrayColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
        end;
        { a cube map is a sky only with "texgen skybox" (glass reflects one) }
        if (StageCubeMap <> '') and (StageSkyTexGen or StageCameraCubeMap) and
           (Result.SkyCubeMap = '') then
        begin
          Result.SkyCubeMap := StageCubeMap;
          Result.SkyCameraCubeMap := StageCameraCubeMap;
          for I := 0 to 2 do
          begin
            Result.SkyColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
        end;
        if (Special <> 'diffusemap') and (Special <> 'bumpmap') and
           (Special <> 'specularmap') and (Special <> 'none') and not StageSpecial and
           HasStageColor and (StageMap <> '') and
           { built-in images aren't drawn, but for the x-ray view's (_scratch2) }
           ((Copy(StageMap, 1, 1) <> '_') or SameText(StageMap, '_scratch2') or
            SameText(StageMap, '_quadratic') or SameText(StageMap, '_white')) then
        begin
          SetLength(Result.ExtraStages, Length(Result.ExtraStages) + 1);
          Result.ExtraStages[High(Result.ExtraStages)].Image := StageMap;
          if HasBlend then
            Result.ExtraStages[High(Result.ExtraStages)].Blend := StageBlendMode
          else
            Result.ExtraStages[High(Result.ExtraStages)].Blend := bmOpaque;
          Result.ExtraStages[High(Result.ExtraStages)].AlphaTest := StageAlphaTest;
          for I := 0 to 3 do
          begin
            Result.ExtraStages[High(Result.ExtraStages)].ColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
          Result.ExtraStages[High(Result.ExtraStages)].TexOps := StageOps;
          StageOps := nil;
          Result.ExtraStages[High(Result.ExtraStages)].Condition := StageCond;
          StageCond := nil;
          Result.ExtraStages[High(Result.ExtraStages)].VertexColor := StageVC;
          Result.ExtraStages[High(Result.ExtraStages)].InverseVertexColor := StageInvVC;
          Result.ExtraStages[High(Result.ExtraStages)].ZeroClamp := StageZeroClampFlag;
          Result.ExtraStages[High(Result.ExtraStages)].Clamp := StageClampFlag;
          Result.ExtraStages[High(Result.ExtraStages)].MaskImage := StageMask;
          Result.ExtraStages[High(Result.ExtraStages)].MaskStage := MaskedBy;
          Result.ExtraStages[High(Result.ExtraStages)].MaskAdds := MaskedAdds;
        end;
        { keep the color registers of the first plain stage (not a
          maskcolor stage's: it draws nothing, the stage it weighs is the
          one drawn) }
        if (Special <> 'diffusemap') and (Special <> 'bumpmap') and
           (Special <> 'specularmap') and (Special <> 'none') and not StageSpecial and
           not HasStageColor and not StageMaskColor then
        begin
          HasStageColor := True;
          for I := 0 to 3 do
          begin
            Result.StageColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
          Result.StageTexOps := StageOps;
          Result.StageZeroClamp := StageZeroClampFlag;
          Result.StageClamp := StageClampFlag;
          StageOps := nil;
        end;
        IsLayer2 := (Special = 'diffusemap') and not StageSpecial and
          (Result.DiffuseImage <> '') and (Result.Diffuse2Image = '') and
          (StageMap <> '') and (StageVC or StageInvVC) and
          (Result.DiffuseVertexColor or Result.DiffuseInverseVertexColor);
        { another lit set that isn't drawn: what fades from the first to it
          (death_fade: the player's phantasm) would go black, so the first
          keeps its full color }
        if (Special = 'diffusemap') and not IsLayer2 and (Result.DiffuseImage <> '') then
          for I := 0 to 3 do
            if (Result.DiffuseColorExpr[I] <> nil) and not Result.DiffuseColorExpr[I].IsConstant then
            begin
              FreeAndNil(Result.DiffuseColorExpr[I]);
              FreeAndNil(Result.SpecularColorExpr[I]);
            end;
        if IsLayer2 then
        begin
          for I := 0 to 3 do
          begin
            Result.Diffuse2ColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
          Result.Diffuse2Image := StageMap;
          if BumpSinceDiffuse <> '' then
            Result.Bump2Image := BumpSinceDiffuse
          else
            Result.Bump2Image := Result.BumpImage;
          Result.Diffuse2TexOps := StageOps;
          StageOps := nil;
          Result.Diffuse2VertexColor := StageVC;
          Result.Diffuse2InverseVertexColor := StageInvVC;
        end else
        if (Special = 'specularmap') and (Result.Diffuse2Image <> '') and
           (Result.Specular2Image = '') then
        begin
          for I := 0 to 3 do
          begin
            Result.Specular2ColorExpr[I] := Regs[I];
            Regs[I] := nil;
          end;
          Result.Specular2Image := StageMap;
        end;
        if Special = 'bumpmap' then
          BumpSinceDiffuse := StageMap
        else
        if Special = 'diffusemap' then
          BumpSinceDiffuse := '';
        if (Special = 'diffusemap') and not IsLayer2 and (Result.DiffuseTexOps = nil) then
        begin
          Result.DiffuseTexOps := StageOps;
          StageOps := nil;
          Result.DiffuseCondition := StageCond;
          StageCond := nil;
          Result.DiffuseVertexColor := StageVC;
          Result.DiffuseInverseVertexColor := StageInvVC;
        end;
        { a bump map after a set of lighting stages without a diffuse map
          (a scrolling lava gloss under the rock: le_hell_post's caves):
          the next set is the surface, its own bumps and shine light it }
        if (Special = 'bumpmap') and (Result.BumpImage <> '') and (Result.DiffuseImage = '') and
           (Result.SpecularImage <> '') then
        begin
          Result.BumpImage := '';
          Result.SpecularImage := '';
          for I := 0 to 3 do
            FreeAndNil(Result.SpecularColorExpr[I]);
          FreeTexOps(BumpOps);
          BumpOps := nil;
        end;
        if (Special = 'bumpmap') and (Result.BumpImage = '') and (BumpOps = nil) then
        begin
          BumpOps := StageOps;
          StageOps := nil;
        end;
        FreeTexOps(StageOps);
        if (StageAlphaTestExpr <> nil) and (StageMap <> '') and
           ((Result.BurnImage = '') or (Result.BurnImage = StageMap)) then
        begin
          SetLength(Result.BurnStages, Length(Result.BurnStages) + 1);
          Result.BurnStages[High(Result.BurnStages)].AlphaTest :=
            ParseD3ExpressionString(StageAlphaTestText, @Table);
          if StageCondText <> '' then
            Result.BurnStages[High(Result.BurnStages)].Condition :=
              ParseD3ExpressionString(StageCondText, @Table);
          Result.BurnStages[High(Result.BurnStages)].Edge := Special <> 'none';
        end;
        { the first stage with an alpha test that changes (with time and
          parm7): the burn-away }
        if (StageAlphaTestExpr <> nil) and (Result.BurnAlphaTest = nil) and (StageMap <> '') then
        begin
          Result.BurnImage := StageMap;
          Result.BurnAlphaTest := StageAlphaTestExpr;
          StageAlphaTestExpr := nil;
        end else
        if (StageAlphaTestExpr <> nil) and (Result.BurnEdgeAlphaTest = nil) and (StageMap <> '') then
        begin
          Result.BurnEdgeImage := StageMap;
          Result.BurnEdgeAlphaTest := StageAlphaTestExpr;
          StageAlphaTestExpr := nil;
        end;
        FreeAndNil(StageAlphaTestExpr);
        if StageSpecial then
        begin
          Result.HasSpecialStage := True;
          Continue;
        end;
        if Special = 'diffusemap' then
        begin
          if Result.DiffuseImage = '' then
          begin
            Result.DiffuseImage := StageMap;
            for I := 0 to 3 do
            begin
              FreeAndNil(Result.DiffuseColorExpr[I]);
              Result.DiffuseColorExpr[I] := Regs[I];
              Regs[I] := nil;
            end;
          end;
          if StageAlphaTest >= 0 then
            Result.AlphaTest := StageAlphaTest;
        end else
        if Special = 'bumpmap' then
        begin
          if Result.BumpImage = '' then
            Result.BumpImage := StageMap;
        end else
        if Special = 'specularmap' then
        begin
          if Result.SpecularImage = '' then
          begin
            Result.SpecularImage := StageMap;
            for I := 0 to 3 do
            begin
              FreeAndNil(Result.SpecularColorExpr[I]);
              Result.SpecularColorExpr[I] := Regs[I];
              Regs[I] := nil;
            end;
          end;
        end else
        { "map _white": the stage's color, opaque or blended (drawn
          without a texture: the BFG ammo's green glass, "blend add") and "map _quadratic" (the lamps' flares: the
          flare's shader makes it); other built-in images aren't drawn }
        if (Special <> 'none') and (StageMap <> '') and (Result.StageImage = '') and
           ((Copy(StageMap, 1, 1) <> '_') or SameText(StageMap, '_quadratic') or
            SameText(StageMap, '_white')) then
        begin
          Result.StageImage := StageMap;
          Result.StageBlend := StageBlendMode;
          Result.StageMaskImage := StageMask;
          Result.StageMaskStage := MaskedBy;
          Result.StageMaskAdds := MaskedAdds;
          Result.StageCondition := StageCond;
          StageCond := nil;
          Result.StageVertexColor := StageVC;
          Result.StageInverseVertexColor := StageInvVC;
          if not HasBlend then
            Result.StageBlend := bmOpaque;
          if StageAlphaTest >= 0 then
            Result.AlphaTest := StageAlphaTest;
        end;
      end else
      if L = 'diffusemap' then
      begin
        Result.DiffuseImage := ReadImageProgram(Lexer);
        Inc(Result.StageCount);
        Inc(Result.InteractionStageCount);
      end else
      if L = 'bumpmap' then
      begin
        Result.BumpImage := ReadImageProgram(Lexer);
        Inc(Result.StageCount);
        Inc(Result.InteractionStageCount);
      end else
      if L = 'specularmap' then
      begin
        Result.SpecularImage := ReadImageProgram(Lexer);
        Inc(Result.StageCount);
        Inc(Result.InteractionStageCount);
      end else
      if L = 'qer_editorimage' then
        Result.EditorImage := ReadImageProgram(Lexer)
      else
      if L = 'lightfalloffimage' then
        Result.LightFalloffImage := ReadImageProgram(Lexer)
      else
      if L = 'translucent' then
        Result.Translucent := True
      else
      if (L = 'metal') or (L = 'stone') or (L = 'flesh') or (L = 'wood') or (L = 'cardboard') or
         (L = 'liquid') or (L = 'glass') or (L = 'plastic') or (L = 'ricochet') or
         ((Length(L) = 10) and (Copy(L, 1, 8) = 'surftype') and (L[9] = '1') and (L[10] in ['0'..'5'])) then
        Result.SurfaceType := L
      else
      if L = 'twosided' then
        Result.TwoSided := True
      else
      if L = 'nonsolid' then
        Result.NonSolid := True
      else
      if L = 'noshadows' then
        Result.NoShadows := True
      else
      if L = 'noselfshadow' then
        Result.NoSelfShadow := True
      else
      if L = 'backsided' then
        Result.BackSided := True
      else
      if L = 'forceshadows' then
        Result.ForceShadows := True
      else
      if L = 'nooverlays' then
        Result.NoOverlays := True
      else
      if L = 'nodamage' then
        Result.NoDamage := True
      else
      if L = 'ladder' then
        Result.Ladder := True
      else
      if L = 'playerclip' then
      begin
        Result.PlayerClip := True;
        Result.ClearsSolid := True;
      end else
      if L = 'monsterclip' then
      begin
        Result.MonsterClip := True;
        Result.ClearsSolid := True;
      end else
      if (L = 'water') or (L = 'moveableclip') or (L = 'ikclip') or (L = 'blood') or
         (L = 'trigger') or (L = 'aassolid') or (L = 'aasobstacle') or
         (L = 'flashlight_trigger') or (L = 'corpse') then
        Result.ClearsSolid := True
      else
      if L = 'ambientlight' then
        Result.IsAmbientLight := True
      else
      if L = 'foglight' then
        Result.IsFogLight := True
      else
      if L = 'blendlight' then
        Result.IsBlendLight := True
      else
      if L = 'guisurf' then
        Result.GuiSurf := Lexer.NextStr
      else
      if L = 'deform' then
      begin
        Result.Deform := LowerCase(Lexer.NextStr);
        Line := Lexer.RestOfLine;
        if Result.Deform = 'turbulent' then
        begin
          { deform turbulent <table> <range> <timeOfs> <domain> }
          Parts := SplitExpressions(Line);
          if Length(Parts) > 0 then
            Result.DeformTable := LowerCase(Trim(Parts[0]));
          for I := 1 to Min(3, High(Parts)) do
            Result.DeformParms[I - 1] := ParseD3ExpressionString(Parts[I], @Table);
        end else
        if (Result.Deform = 'flare') or (Result.Deform = 'expand') or (Result.Deform = 'move') then
        begin
          { one expression: the flare's size, the amount }
          if Trim(Line) <> '' then
            Result.DeformParms[0] := ParseD3ExpressionString(Line, @Table);
        end else
        if (Result.Deform = 'sprite') or (Result.Deform = 'tube') or (Result.Deform = 'eyeball') then
          { no parameters (the rest of the line is a comment at most) }
        else
          Result.DeformTable := LowerCase(Trim(Line));
      end else
      if L = 'polygonoffset' then
      begin
        Result.PolygonOffset := 1;
        if (Lexer.Peek <> '') and (Lexer.Peek[1] in ['0'..'9', '-', '.']) then
          Result.PolygonOffset := Lexer.ReadFloat;
      end else
      if L = 'decalinfo' then
      begin
        { decalInfo <stay> <fade> ( r g b a ) ( r g b a ) }
        Result.DecalStay := Lexer.ReadFloat;
        Result.DecalFade := Lexer.ReadFloat;
        if Lexer.Check('(') then
        begin
          Lexer.ReadVector(@Result.DecalStart.X, 4);
          Lexer.Check(')');
        end;
        if Lexer.Check('(') then
        begin
          Lexer.ReadVector(@Result.DecalEnd.X, 4);
          Lexer.Check(')');
        end;
      end else
      if L = 'sort' then
      begin
        Result.PortalSky := SameText(Trim(Lexer.RestOfLine), 'portalSky');
      end else
      if L = 'spectrum' then
        Result.Spectrum := StrToIntDef(Trim(Lexer.RestOfLine), 0)
      else
      if L = 'unsmoothedtangents' then
        Result.UnsmoothedTangents := True
      else
      if L = 'renderbump' then
        Result.RenderBump := Trim(Lexer.RestOfLine) <> ''
      else
      if L = 'description' then
        Lexer.SkipLine;
    end;
    { light interactions without a diffuse map, and stages that aren't lit
      (hell's lava: bump, specular, "blend add"): Doom 3 fills the depth
      buffer with black, what is behind doesn't show through }
    if (Result.DiffuseImage = '') and (Result.StageImage <> '') and
       (Result.InteractionStageCount > 0) and not Result.Translucent then
    begin
      Result.DiffuseImage := D3BlackImage;
      Result.DiffuseTexOps := BumpOps;
      BumpOps := nil;
    end;
  finally
    Lexer.Free;
    for I := 0 to 3 do
      FreeAndNil(Regs[I]);
    FreeAndNil(StageCond);
    FreeTexOps(StageOps);
    FreeTexOps(BumpOps);
  end;
end;

function TD3DeclManager.Table(const Name: String): TD3Table;
var
  Key, Body: String;
begin
  Key := LowerCase(Name);
  if FTables.TryGetValue(Key, Result) then
    Exit;
  Result := nil;
  if FBodies[dtTable].TryGetValue(Key, Body) then
  begin
    Result := TD3Table.Create;
    Result.Name := Key;
    Result.Parse(Body);
  end;
  FTables.Add(Key, Result);
end;

function TD3DeclManager.IsHighQualityImage(const ImageName: String): Boolean;
begin
  Result := FHighQualityImages.ContainsKey(LowerCase(ImageName));
end;

function TD3DeclManager.Material(const Name: String): TD3Material;
var
  Key, Body: String;
  Dot: Integer;
  Found: Boolean;
begin
  Key := LowerCase(StringReplace(Name, '\', '/', [rfReplaceAll]));
  if FMaterials.TryGetValue(Key, Result) then
    Exit;
  Found := FBodies[dtMaterial].TryGetValue(Key, Body);
  { a name with an extension: the decl without it (MakeNameCanonical) }
  if not Found then
  begin
    Dot := LastDelimiter('./', Key);
    if (Dot > 0) and (Key[Dot] = '.') then
      Found := FBodies[dtMaterial].TryGetValue(Copy(Key, 1, Dot - 1), Body);
  end;
  if Found then
    Result := ParseMaterial(Key, Body)
  else
  begin
    { Doom 3 makes an implicit material: the image with the same name. }
    Result := TD3Material.Create;
    Result.Name := Key;
    Result.AlphaTest := -1;
    Result.DecalStay := -1;
    Result.StageColor := Vector4(1, 1, 1, 1);
    { The generic entity GUI screens ("guiSurf entity" .. "entity3" in
      Doom 3's materials/common.mtr), when the data doesn't define them
      (the demo): show the entity's gui / gui2 / gui3 instead of a missing
      image. }
    if Key = 'textures/common/entitygui' then
      Result.GuiSurf := 'entity'
    else
    if (Key = 'textures/common/entitygui2') or (Key = 'textures/common/entitygui3') then
      Result.GuiSurf := 'entity' + Copy(Key, Length(Key), 1)
    else
      Result.DiffuseImage := Key;
  end;
  FMaterials.Add(Key, Result);
end;

procedure TD3DeclManager.ParseEntityDefInto(const Name: String; const Dict: TStringList;
  const Depth: Integer);
var
  Body, Key, Value: String;
  Lexer: TDoom3Lexer;
  Pairs: TStringList;
  I: Integer;
begin
  if (Depth > 16) or not FBodies[dtEntityDef].TryGetValue(LowerCase(Name), Body) then
    Exit;
  Pairs := TStringList.Create;
  Lexer := TDoom3Lexer.Create(Body);
  try
    while Lexer.Next(Key) do
    begin
      if Key = '{' then
      begin
        Lexer.SkipBracedSection;
        Continue;
      end;
      Value := Lexer.NextStr;
      Pairs.Add(LowerCase(Key) + '=' + Value);
    end;
    { parents first, so our keys override theirs }
    if Pairs.IndexOfName('inherit') >= 0 then
      ParseEntityDefInto(Pairs.Values['inherit'], Dict, Depth + 1);
    for I := 0 to Pairs.Count - 1 do
      Dict.Values[Pairs.Names[I]] := Pairs.ValueFromIndex[I];
  finally
    Lexer.Free;
    Pairs.Free;
  end;
end;

function TD3DeclManager.EntityDef(const Name: String): TStringList;
var
  Key: String;
begin
  Key := LowerCase(Name);
  if FEntityDefs.TryGetValue(Key, Result) then
    Exit;
  if not FBodies[dtEntityDef].ContainsKey(Key) then
    Exit(nil);
  Result := TStringList.Create;
  ParseEntityDefInto(Key, Result, 0);
  FEntityDefs.Add(Key, Result);
end;

function TD3DeclManager.ModelDecl(const Name: String): TD3ModelDecl;
var
  Command: String;
  Key, Body, Tok, L, AnimName: String;
  Lexer: TDoom3Lexer;
  Parent: TD3ModelDecl;
  V: TVector3;
  SyncIndex: Integer;
begin
  Key := LowerCase(Name);
  if FModels.TryGetValue(Key, Result) then
    Exit;
  if not FBodies[dtModel].TryGetValue(Key, Body) then
    Exit(nil);
  Result := TD3ModelDecl.Create;
  Result.Name := Key;
  FModels.Add(Key, Result);
  Lexer := TDoom3Lexer.Create(Body);
  try
    while Lexer.Next(Tok) do
    begin
      L := LowerCase(Tok);
      if L = 'inherit' then
      begin
        Parent := ModelDecl(Lexer.NextStr);
        if (Parent <> nil) and (Parent <> Result) then
        begin
          Result.Mesh := Parent.Mesh;
          Result.Skin := Parent.Skin;
          Result.Offset := Parent.Offset;
          Result.Anims.Assign(Parent.Anims);
          Result.FrameCommands.Assign(Parent.FrameCommands);
          Result.Channels.Assign(Parent.Channels);
        end;
      end else
      if L = 'mesh' then
        Result.Mesh := Lexer.NextStr
      else
      if L = 'skin' then
        Result.Skin := Lexer.NextStr
      else
      if L = 'offset' then
      begin
        Lexer.ReadVector(@V.X, 3);
        Result.Offset := V;
      end else
      if L = 'channel' then
      begin
        AnimName := LowerCase(Lexer.NextStr);
        Command := '';
        if Lexer.Check('(') then
          while not Lexer.AtEnd do
          begin
            Tok := Lexer.NextStr;
            if Tok = ')' then
              Break;
            { the lexer splits "-*Waist" into "-", "*", "Waist" }
            if (Tok = '-') or (Tok = '*') then
              Command := Command + Tok
            else
              Command := Command + Tok + ' ';
          end;
        Result.Channels.Values[AnimName] := Trim(Command);
      end else
      if L = 'anim' then
      begin
        AnimName := LowerCase(Lexer.NextStr);
        Result.Anims.Values[AnimName] := Lexer.NextStr;
        SyncIndex := 0;
        while Lexer.Check(',') do
        begin
          Inc(SyncIndex);
          Result.Anims.Values[AnimName + '#' + IntToStr(SyncIndex)] := Lexer.NextStr;
        end;
        if Lexer.Check('{') then
        begin
          { frame <n> <command> <arguments...>, up to the next frame or the closing brace }
          Command := '';
          while not Lexer.AtEnd do
          begin
            Tok := Lexer.NextStr;
            if (Tok = '}') or SameText(Tok, 'frame') then
            begin
              if Command <> '' then
                Result.FrameCommands.Add(AnimName + '=' + Command);
              Command := '';
              if Tok = '}' then
                Break;
              Command := Lexer.NextStr;
            end else
            if SameText(Tok, 'ai_no_turn') or SameText(Tok, 'anim_turn') or
               SameText(Tok, 'prevent_idle_override') or SameText(Tok, 'random_cycle_start') then
            begin
              { an anim flag (idDeclModelDef::ParseAnim), not part of the
                frame command before it (delta2a's "frame 97 sound_body
                snd_footstep" with ai_no_turn on the next line) }
              if Command <> '' then
                Result.FrameCommands.Add(AnimName + '=' + Command);
              Command := '';
            end else
            if Command <> '' then
              Command := Command + ' ' + Tok;
          end;
        end;
      end else
      if Tok = '{' then
        Lexer.SkipBracedSection;
    end;
  finally
    Lexer.Free;
  end;
end;

function SkinDeclName(const S: String): String;
var
  Dot: Integer;
begin
  Result := S;
  if Result = '*' then
    Exit;
  Dot := LastDelimiter('./', Result);
  if (Dot > 0) and (Result[Dot] = '.') then
    SetLength(Result, Dot - 1);
end;

function TD3DeclManager.Skin(const Name: String): TD3Skin;
var
  Key, Body, Tok, Value: String;
  Lexer: TDoom3Lexer;
  Dot: Integer;
begin
  Key := LowerCase(StringReplace(Name, '', '/', [rfReplaceAll]));
  { Doom 3's decl names lose what follows their last dot
    (idDeclManager::MakeNameCanonical): the zombie security helmet's model
    names "skins/monsters/zombies/dsechelmet.skin" }
  Dot := LastDelimiter('./', Key);
  if (Dot > 0) and (Key[Dot] = '.') then
    SetLength(Key, Dot - 1);
  if FSkins.TryGetValue(Key, Result) then
    Exit;
  if not FBodies[dtSkin].TryGetValue(Key, Body) then
    Exit(nil);
  Result := TD3Skin.Create;
  Result.Name := Key;
  FSkins.Add(Key, Result);
  Lexer := TDoom3Lexer.Create(Body);
  try
    while Lexer.Next(Tok) do
    begin
      Value := Lexer.NextStr;
      if SameText(Tok, 'model') then
        Continue;
      { idDeclSkin::Parse finds both as materials, whose names lose what
        follows their last dot: monorail's door skin a_smalldoor_04 maps
        "models/mapobjects/doors/smalldoor.lwo" to "....lwo" (env
        CD3_SKIN_EXT=1 keeps the extensions) }
      if GetEnvironmentVariable('CD3_SKIN_EXT') <> '1' then
      begin
        Tok := SkinDeclName(Tok);
        Value := SkinDeclName(Value);
      end;
      Result.Mapping.Add(LowerCase(Tok) + '=' + Value);
    end;
  finally
    Lexer.Free;
  end;
end;

function TD3DeclManager.SoundShader(const Name: String): TD3SoundShader;
var
  Key, Body, Tok, L: String;
  Lexer: TDoom3Lexer;
begin
  Key := LowerCase(Name);
  if FSounds.TryGetValue(Key, Result) then
    Exit;
  Result := nil;
  if not FBodies[dtSound].TryGetValue(Key, Body) then
  begin
    { a direct file name works as a sound shader too }
    Tok := D3SoundFile(Key);
    if Tok <> '' then
    begin
      Result := TD3SoundShader.Create;
      Result.Name := Key;
      Result.Files.Add(Tok);
      FSounds.Add(Key, Result);
    end;
    Exit;
  end;
  Result := TD3SoundShader.Create;
  Result.Name := Key;
  FSounds.Add(Key, Result);
  Lexer := TDoom3Lexer.Create(Body);
  try
    while Lexer.Next(Tok) do
    begin
      L := LowerCase(Tok);
      if L = 'mindistance' then
        Result.MinDistance := Lexer.ReadFloat
      else
      if L = 'maxdistance' then
        Result.MaxDistance := Lexer.ReadFloat
      else
      if L = 'volume' then
        Result.Volume := Lexer.ReadFloat
      else
      if L = 'shakes' then
        Result.Shakes := Lexer.ReadFloat
      else
      if L = 'looping' then
        Result.Looping := True
      else
      if L = 'leadin' then
        Result.Leadin := True
      else
      if L = 'altsound' then
        Result.AltSound := Lexer.NextStr
      else
      if L = 'omnidirectional' then
        Result.Omni := True
      else
      if L = 'global' then
        Result.Global := True
      else
      if (Pos('/', Tok) > 0) or (Pos('\', Tok) > 0) then
        { Doom 3 normalizes backslashes in paths (a few retail shaders use them) }
        Tok := StringReplace(Tok, '\', '/', [rfReplaceAll]);
      if (Pos('/', Tok) > 0) and
         ((ExtractFileExt(L) = '.wav') or (ExtractFileExt(L) = '.ogg')) then
      begin
        { files that exist only (Doom 3 plays its default sound for the others) }
        Tok := D3SoundFile(Tok);
        if Tok <> '' then
          Result.Files.Add(Tok);
      end
      else
      if Tok = '{' then
        Lexer.SkipBracedSection;
    end;
  finally
    Lexer.Free;
  end;
end;

function TwoSidedMaterial(const Name: String): Boolean;
begin
  Result := (Decls <> nil) and Decls.Material(Name).TwoSided;
end;

initialization
  OldTexOpsOrder := GetEnvironmentVariable('CD3_TEXOPS_ORDER') = 'old';
  NativeVorbis := GetEnvironmentVariable('CD3_NATIVE_VORBIS') <> '0';
  OldMaskStages := GetEnvironmentVariable('CD3_MASK_STAGES') = 'old';
  Decls := TD3DeclManager.Create;
finalization
  FreeAndNil(Decls);
  FreeAndNil(LangStrings);
end.
