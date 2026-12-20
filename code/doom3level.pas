{ TDoom3Map: a Doom 3 level as a regular Castle Game Engine component.

  Set MapName (e.g. "testmap", "game/mars_city1") and it loads
  maps/<name>.proc (render geometry) and maps/<name>.map (entities) from the
  Doom 3 virtual file system and builds:

  - World: one TCastleScene with a shape per area and material, collidable,
    plus WorldNonSolid for "nonsolid" materials;
  - every map light as an X3D point / spot light with a radius (so CGE only
    applies it to shapes it reaches), global, lighting all scenes;
  - one TCastleScene per brush entity (func_static, func_door...), placed at
    the entity origin and rotation;
  - an animated TD3Md5Instance for entities whose entityDef / model decl
    names an md5mesh (monsters, characters, func_animate).

  Registered with RegisterSerializableComponent and listed in editor_units,
  so the CGE editor shows Doom 3 levels in the design. }
unit Doom3Level;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, CastleUtils, Generics.Collections,
  CastleVectors, CastleTransform, CastleScene, CastleClassUtils, CastleBoxes, X3DNodes, X3DFields,
  CastleCameras, CastleFrustum, CastleTriangles, Doom3Scene,
  Doom3Proc, Doom3MapFile, Doom3Md5, Doom3Collision, Doom3Portals, Doom3Decls, Doom3Expressions,
  Doom3Materials, Doom3Gui, Doom3StaticModels,
  Doom3LightEffects;

type
  { A dynamic light whose shader the map evaluates every frame (FX,
    script, projectile lights, the muzzle flash: TDoom3Map.SetDynamicLightImages
    makes it, SetDynamicLightColor gives it its color): the shader's color
    expressions with the light's color as parm0..2 and the time since
    Start (Doom 3's SHADERPARM_TIMEOFFSET), and its texture matrix. }
  TD3DynamicLight = class
    Light: TCastlePointLight;
    Shader: TD3Material;
    Color: TVector3;
    { the light's intensity for a color of 1 (fades, the light scale) }
    Scale: Single;
    Start: Single;
    { its image is a tile (the texture matrix applies) }
    Tiled: Boolean;
    ColorAnimated, TexAnimated: Boolean;
  end;

  { A brush entity (its .proc model) or a static model entity (.lwo / .ase)
    as a scene. Both can be movers (func_door, func_rotating...). }
  TCastleStringArray6 = array [0..5] of String;

  TD3BrushEntity = class;

  TCoordinateNodeArray = array of TCoordinateNode;

  { A func_beam with a target (TDoom3Map.BuildBeams). }
  TD3Beam = record
    Brush: TD3BrushEntity;
    { the target entity's name (lowercase), its brush entity followed;
      its map origin if it has none }
    Target: String;
    TargetOrigin: TVector3;
    Half: Single;
    { the coordinates of the quad's shapes (one per drawn stage) }
    Coords: TCoordinateNodeArray;
  end;

  TD3BrushEntity = class
    Entity: TD3MapEntity;
    Scene: TD3Scene;
    { Model bounds in the entity's local Doom 3 coordinates. }
    LocalMin, LocalMax: TVector3;
    { The bounds of the clip model its "clipmodel" key names (a
      func_clipmodel's, in the entity's local coordinates): a moveable's
      physics box; only with HasClip. }
    ClipMin, ClipMax: TVector3;
    HasClip: Boolean;
    { Areas the entity's bounding box touches (empty: always drawn). }
    Areas: TD3IntArray;
    { where the scene was when Areas was made (UpdateBrushAreas) }
    AreasPos: TVector3;
    AreasRot: TVector4;
    { "hide": not shown (nor colliding) until activated }
    Hidden: Boolean;
    { The entity's shader parameters (_color, shaderParmN), read by its
      materials' stage colors and "if" conditions (setColor, setShaderParm). }
    Parms: TD3EntityParms;
    { a script spawned it (TDoom3Map.SpawnBrushEntity) }
    Spawned: Boolean;
    procedure SetHidden(const Value: Boolean);
    destructor Destroy; override;
  end;

  { An entity drawn with an animated md5 model. }
  TD3ModelEntity = class
    Entity: TD3MapEntity;
    Holder: TCastleTransform;
    Instance: TD3Md5Instance;
    EntityDef: TStringList; { owned by Decls, may be nil }
    { its model decl's "channel torso" joints ('' without) }
    TorsoChannel: String;
    { "hide": built but not shown until triggered (idAI / idAnimated) }
    Hidden: Boolean;
    { its script's becomeNonSolid: it blocks nobody }
    NonSolid: Boolean;
    { TD3Game looked for its "deform particle" meshes (the lost soul's fire) }
    ParticleDeformsChecked: Boolean;
    { "def_head": the head, a separate md5 model following the body's
      "head_joint" (idActor::SetupHead) }
    HeadInstance: TD3Md5Instance;
    HeadHolder: TCastleTransform;
    HeadJoint: String;
    { The body's model decl offset (the scene's translation). }
    Offset: TVector3;
    { out of the player's PVS for a while: its AI doesn't think and its
      animation stands still (idEntity::CheckDormant; TD3Game sets it) }
    Dormant: Boolean;
    { the game time it was last in the player's PVS; never dormant
      ("neverdormant", the script's setNeverDormant) }
    LastInPvs: Single;
    NeverDormant: Boolean;
    { it was in the player's PVS once, or can't be dormant (idEntity's
      fl.hasAwakened): one that never was is asleep and touches nothing,
      neither doors nor hurt volumes (TD3Game sets it) }
    Awakened: Boolean;
    { dead into its "model_death" (the lost soul's particles): the holder
      doesn't exist, but the entity does and can go dormant }
    DiedIntoModel: Boolean;
    { when its area was first seen not connected to the player's through
      open portals (idEntity's dormantStart; ClosedOff False: 0, unset).
      Doom 3 sets it at the spawn to 3 s minus 0.1 before: cut off at a
      map's start, it is dormant 0.1 s later; activation unsets it }
    ClosedOff: Boolean;
    ClosedOffStart: Single;
    ClosedOffSpawned: Boolean;
    { the game time of its first dormancy check: it thinks that frame }
    ClosedOffSpawnTime: Single;
    { CheckDormant's checks since the spawn (it thinks its first frames) }
    SpawnChecks: Integer;
    SpawnCheckTime: Single;
    { the entity's "neverdormant" / "cinematic" keys, looked up once
      (CheckDormant runs for every monster every frame): 0 not yet, 1 it
      can go dormant, 2 never }
    DormantKeys: Byte;
    { Place the head at its joint. }
    procedure UpdateHead;
    destructor Destroy; override;
  end;

  { The copy of a model entity that the x-ray view shows (an entity with
    a "skin_xray": Doom 3 adds a second render entity with that skin,
    drawn only in x-ray subviews, idEntity::UpdateModel): its md5 model in
    the x-ray skin, posed like its owner, in the x-ray view's own world
    (TDoom3Map.XrayRoot). }
  TD3XrayCopy = class
    Owner: TD3ModelEntity;
    Holder, HeadHolder: TCastleTransform;
    Instance, HeadInstance: TD3Md5Instance;
    destructor Destroy; override;
  end;

  TD3LightInfo = record
    Entity: TD3MapEntity;
    Node: TAbstractPunctualLightNode;
    BaseColor: TVector3;
    { Doom 3 light radius (the light box), CGE location }
    Radius: Single;
    Location: TVector3;
    StartOn: Boolean;
    { "levels" (1: on or off) and the one now: each activation dims the
      light by one, the last one switches it off (SetLightLevel) }
    Levels, Level: Integer;
    { Areas the light reaches (empty: always on) }
    Areas: TD3IntArray;
    { The light shader (nil: Doom 3's default, "colored") and the
      entity's shader parameters (parm0..2 = _color, parm3 = 1...) }
    Shader: TD3Material;
    Parms: TD3ExprContext;
    { The shader's color changes with time }
    Animated: Boolean;
    { Current color (after the shader) }
    Color: TVector3;
    { The projection image's hue (ProjectionTint), multiplied into the
      color: the light volumes' analytic shapes are white }
    Tint: TVector3;
    { The light volume (Doom3LightEffects), also when LightVolumes is off }
    Matrix: TMatrix4;
    Projected: Boolean;
    { its projection and falloff images, measured }
    Profile: TD3LightProfile;
    { Area of the light's origin (-1 outside: lights often sit inside
      their fixture; then the first area of Areas) }
    OriginArea: Integer;
    { The area its center is in, -1 outside every one (idRenderLight's
      areaNum), and whether closed doors cut that area off from the view's:
      the light is out then (UpdateClosedLights) }
    CenterArea: Integer;
    ClosedOff: Boolean;
    { Bounding box of the light volume (Doom 3 coordinates) }
    VolumeMin, VolumeMax: TVector3;
    { where the light was when Areas was made (SetLightPose) }
    AreasLocation: TVector3;
    { moved since the load (SetLightPose): its precomputed shadow volume
      is no longer its shadow (Doom 3 BFG's lightHasMoved) }
    HasMoved: Boolean;
    { "noshadows": never the shadow casting light }
    NoShadows: Boolean;
    { "nospecular": no highlights from this light }
    NoSpecular: Boolean;
    { the projection image (the light shader's stage map, '' = none) and
      its tile in the light image atlas (zero: none, the profile) }
    ProjectionImage: String;
    Tile: TVector4;
    { the falloff image and its tile (zero: the falloff profile) }
    FalloffImage: String;
    FalloffTile: TVector4;
    { the shader's light stage has a texture matrix that changes with time
      (scroll, rotate...: fan blades), set every frame }
    TexAnimated: Boolean;
    { Doom 3 adds a light per stage (lights/rotate turns two copies of its
      image at different speeds): the shader draws two, the first two whose
      condition is on (Slot1, Slot2: the shader's stage indexes, Slot2 -1
      none; a third one's color goes to the second's image). StageTiles
      are every stage's tile (0: the projection image's), Tile and Tile2
      the slots' tiles. }
    StageTiles: array of TVector4;
    Slot1, Slot2: Integer;
    Tile2: TVector4;
    { Color scale of idLight::FadeIn / FadeOut (1 = full). }
    Fade: Single;
    { the fog light it is (its index in the map's fog lights, -1: a light).
      Doom 3's fogs are lights too: switched, faded, bound and removed like
      them; their node is in no scene. }
    Fog: Integer;
  end;

  { A fog light's uniforms in one effect (FogEffect) }
  TD3FogUniforms = record
    Fog: Integer;
    { how far the fog's box is grown before the fog is cut at it, below
      zero: not cut }
    Margin: Single;
    Color: TSFVec4f;
    { the plane the fog comes in through, across Up times the height }
    Top, Up: TSFFloat;
    BoxMin, BoxMax: TSFVec3f;
  end;

  { A "deform particle" surface (R_ParticleDeform): its particles are
    emitted from its triangles (the surface is drawn too). Doom 3 coordinates,
    the entity's model space (world for map areas). }
  TD3ParticleDeform = class
    Decl: String;
    { '' for the world }
    EntityName: String;
    { "deform particle2": every triangle emits the whole system }
    PerTriangle: Boolean;
    { the triangles' corners, clockwise front faces }
    Points: array of TVector3;
  end;

  { A remoteRenderMap view (a security monitor): the camera entity it
    looks from (CGE coordinates), the image it renders into and its size }
  TD3RemoteView = class
    Image, CameraName: String;
    { the entity whose cameraTarget it follows (GUIs switch it with
      setkeyval) }
    Owner: TD3MapEntity;
    Position, Direction, Up: TVector3;
    { vertical, radians }
    FieldOfView: Single;
    Width, Height: Integer;
  end;

  TDoom3Map = class(TCastleTransform)
  strict private
    FRemoteViews: specialize TObjectList<TD3RemoteView>;
    FMapName: String;
    FSpawnModels: Boolean;
    FLightScale: Single;
    { the map lights' shared effect (BuildLights), for DynamicLightVolume;
      the light nodes own it (cleared with them) }
    FSharedLightEffects: TD3SharedLightEffects;
    FProc: TD3ProcFile;
    FMapFile: TD3MapFile;
    FLightScene, FWorldCollision: TCastleScene;
    { all the light scene's global lights; the scene's own list keeps only
      the ones that are on (FilterGlobalLights) }
    FAllGlobalLights: TLightInstancesList;
    { off from now on: every light stays in the light scene's list }
    FKeepAllGlobalLights: Boolean;
    FLightsInHiddenAreas: Boolean;
    FLightConnected: TD3BoolArray;
    { r_lightAreas: lights light only the scenes of their areas }
    FMaskLights: Boolean;
    FHeightBroadphase: Boolean;
    { the last area the view was in (-1: none yet) }
    FLastViewArea: Integer;
    { the world's polygons blocking monsters (solid, monsterclip), off for
      the player: monster moves swap it with FWorldCollision }
    FMonsterCollision: TCastleScene;
    FAreaScenes, FAreaNonSolid: array of TCastleScene;
    { the areas' sky surfaces (SkySurfaceShape): one scene, an area's under
      its switch (nil without them), so a sky's cube map is loaded once }
    FSkyScene: TCastleScene;
    FSkyRoot: TX3DRootNode;
    FAreaSkySwitches: array of TSwitchNode;
    { shadow casting brushes (.cm) per area; the last one has brushes
      outside all areas }
    FCasterScenes: array of TCastleScene;
    { the shadow lights' nodes with a precomputed volume now
      (TD3WorldCasterScene.PrelitLights) }
    FPrelitLights: TList;
    FAreaLights: array of TD3IntArray;
    FCasterBrushCount: Integer;
    { Per light: the scene casting its precomputed shadow volume
      (shadowModel "_prelight_<light>"), built when the light first casts;
      FPrelightState 0 = not looked up yet, 1 = built, 2 = none. }
    FPrelightScenes: array of TCastleScene;
    FPrelightState: array of Byte;
    FPortals: TD3PortalVisibility;
    FPortalCulling: Boolean;
    FOutsideAllAreas: Boolean;
    FNoSpecularHonoured, FSkipSpecular: Boolean;
    FTime: Single;
    FTimePaused: Boolean;
    FShadows: Boolean;
    FShadowLight: Integer;
    { All lights casting shadow volumes (FShadowLight first),
      more than one when FShadowLightsMax > 1. }
    FShadowLights: TD3IntArray;
    FShadowLightsMax: Integer;
    FPrelightShadows: Boolean;
    { The shadow lights cast shadow maps instead of shadow volumes. }
    FShadowMaps: Boolean;
    FShadowMapSize: Cardinal;
    FSkyMaterial: String;
    FAreaSkies: array of String;
    FCollision: TD3CollisionFile;
    { brush entities colliding with their .cm clip model (BuildBrushEntities) }
    FClipModelBrushes: Integer;
    FUseCollisionModel: Boolean;
    FBrushes: specialize TObjectList<TD3BrushEntity>;
    FBeams: array of TD3Beam;
    { areas with a portal sky surface (in a map with an info_portalsky) }
    FPortalSkyAreas: array of Boolean;
    FHasPortalSky: Boolean;
    { the main view's visible areas during the portal sky pass }
    FMainAreaVisible: array of Boolean;
    FMainVisibleCount: Integer;
    { Static entities (func_static brush models and static models that
      nothing refers to, in one area) merged into one scene per area and
      kind (MergeStaticEntity): CGE walks every scene every frame, and a map
      had hundreds of them. }
    FStaticGroupRoots: array of TX3DRootNode;
    FStaticGroupScenes: array of TD3Scene;
    FStaticGroupAreas: array of Integer;
    FStaticGroupFlags: array of Integer;
    FMergedParms: specialize TObjectList<TD3EntityParms>;
    FMergedStaticCount: Integer;
    { fog lights (CollectFogLights): their boxes (CGE space) where the map
      has them and now, their entities, each one's light (BuildLights) and
      whether it rides on a mover; each area's fog lights, the fog effects
      made with their uniforms and each fog light's scene of its box (the
      fog of its far faces) }
    FFogHomes, FFogBoxes: array of TBox3D;
    { 1, -1 for a fog light turned upside down (ApplyFog) }
    FFogUp: array of Single;
    FFogEntities: array of TD3MapEntity;
    FFogLights: array of Integer;
    FFogMoves: array of Boolean;
    FAreaFogs: array of TD3IntArray;
    FFogUniforms: array of TD3FogUniforms;
    FFogUniformCount: Integer;
    { holds the fog lights' nodes, which no scene has }
    FFogLightRoot: TX3DRootNode;
    FFogNodes: array of TEffectNode;
    { the fog boxes' d3_fog_frames fields (SetFogVoidFrames) }
    FFogFrames: array of TSFFloat;
    { VoidAddShapes' d3_void_frames fields (SetFogVoidFrames too) }
    FVoidAddFrames: array of TSFFloat;
    FVoidAddCount: Integer;
    { Additive blended shapes under Root (an area's translucent glows and
      dust beams) add the frames Doom 3 BFG drew over the void since the
      void history's copy (it clears no color: comm1's dust beam ends
      white over the kept frame) where the screen's depth is the far
      plane. Env CD3_VOID_ADD=0 off. }
    { FogShapes' state: the fog lights and their effects (made for the
      first shape that needs one, by their fogs) }
    FFogShapeFogs: TD3IntArray;
    FFogShapeEffects: specialize TDictionary<String, TEffectNode>;
    { where the shapes' coordinates are (entities') and the root whose
      shapes can be split (FogShapeNode) }
    FFogShapeOrigin: TVector3;
    FFogShapeRot: TMatrix3;
    FFogShapeRoot: TX3DRootNode;
    { FogShapeNode's new children for the root and the shapes that went into
      one of them }
    FFogNewShapes, FFogOldShapes: TX3DNodeList;
    FFogSplitCount: Integer;
    { SplitCrowdedSurfaces, for the log }
    FCrowdedSurfaces, FCrowdedPieces: Integer;
    { static model surfaces split (CrowdedModelCopy), for the log }
    FCrowdedModelSurfaces, FCrowdedModelPieces: Integer;
    FFogShapeTest, FFogShapeMoved: Boolean;
    FFogShapeCount, FFogEntityCount: Integer;
    FFogScenes: array of TCastleScene;
    { blend lights (CollectBlendLights): Doom 3 draws a blendLight's stage
      on the surfaces in its box, its image times its falloff times its
      color, blended like the stage (RB_BlendLight); the planes give the
      image's s, t and the falloff's coordinate from a world (CGE) point }
    FBlendBoxes: array of TBox3D;
    FBlendS, FBlendT, FBlendF: array of TVector4;
    FBlendColors: array of TVector3;
    FBlendImages, FBlendFalloffs, FBlendNames: array of String;
    FBlendModes: array of TD3BlendMode;
    { BlendShapes' state: each light's effect in each slot for the root
      (made for the first shape that needs it), the entity's box (empty:
      each shape's own box) and the counts }
    FBlendShapeEffects: array of TEffectNode;
    FBlendEntityBox: TBox3D;
    { the entity BlendShapes works on (FogEntity): its shapes' points are
      in its own frame }
    FBlendOrigin: TVector3;
    FBlendRot: TMatrix3;
    FBlendShapeCount, FBlendEffectCount: Integer;
    { the areas each fog light's box touches: its box shows while one of
      them is visible (Doom 3 draws the lights of the visible areas) }
    FFogAreas: array of TD3IntArray;
    FFogLightsOn: Boolean;
    { Doom 3's fog pass after the translucent surfaces: each fog box's far
      faces read the screen's depth late (CGE change AO) and fog the opaque
      surface there; the surfaces get no fog of their own (CollectFogLights) }
    FScreenFog: Boolean;
    { the names other entities' keys or the map's script name: those
      entities stay scenes of their own }
    FReferencedNames: specialize TDictionary<String, Boolean>;
    FMapScriptText: String;
    FModels: specialize TObjectList<TD3ModelEntity>;
    { FindBrush / FindModelEntity: the first of each lowercase name
      (elevators and the player's info look them up every frame) }
    FBrushByName: specialize TDictionary<String, TD3BrushEntity>;
    FModelByName: specialize TDictionary<String, TD3ModelEntity>;
    FLightByName: specialize TDictionary<String, Integer>;
    FHeadCount: Integer;
    FXrayCopies: specialize TObjectList<TD3XrayCopy>;
    FXrayRoot: TCastleTransform;
    FSpectrumLights: Integer;
    FDynamicLightTiles, FDynamicLightMisses: Integer;
    FDynamicLights: specialize TObjectList<TD3DynamicLight>;
    { the skeleton of the model entities with a static model }
    FStubMd5: TD3Md5Model;
    { the lights of a spectrum: where (CGE), how far, their color; and
      the x-ray view's lights made of them }
    FSpectrumLightPlaces: array of TVector3;
    FSpectrumLightRadii: array of Single;
    FSpectrumLightColors: array of TVector3;
    FXrayLights: specialize TObjectList<TCastlePointLight>;
    FGuiTextures: TX3DNodeList;
    { live GUIs (one per scene and GUI texture), updated every frame }
    FGuiSurfaces: specialize TObjectList<TD3GuiSurface>;
    { where UpdateGuis's redraw budget starts next frame }
    FGuiRenderStart: Integer;
    { the view of the last UpdateVisibility (world coordinates), for
      UpdateGuis }
    FGuiViewKnown: Boolean;
    FGuiViewPos: TVector3;
    FGuiFrustum: TFrustum;
    FGuiViewDir, FGuiViewUp: TVector3;
    FGuiRenders: Integer;
    FGuisOnGpu: Boolean;
    FLights: array of TD3LightInfo;
    FSpawnOrigin: TVector3;
    FSpawnAngle: Single;
    FStaticModelCount: Integer;
    procedure CollectGuiTexture(Node: TX3DNode);
    procedure CollectGuiSurfaces(const Scene: TCastleScene; const EntityName: String; const Keys: TStrings);
    { An md5 model's GUI surfaces (guiSurf meshes) shown with the entity's
      gui keys and made live GUIs (env CD3_MD5_GUIS=0: hidden). }
    procedure ShowMd5GuiSurfaces(const Instance: TD3Md5Instance; const E: TD3MapEntity);
    procedure UpdateGuis;
    { the specular scale of FLights[I]: 0 with SkipSpecular or a
      "nospecular" light honoured, else 1 }
    function LightSpecularScale(const I: Integer): Single;
    procedure GuiSurfaceBox(const S: TD3GuiSurface);
    procedure SetShadowLight(const I: Integer);
    procedure SetShadowLights(const NewLights: TD3IntArray);
    { Make the light I cast shadows (shadow volumes or shadow maps) or not. }
    procedure SetLightCasts(const I: Integer; const Value: Boolean);
    procedure SetShadowMaps(const Value: Boolean);
    procedure UpdateShadowLights(const P: TVector3);
    procedure ApplyLightColor(const I: Integer; const C: TVector3);
    { What a light's level and fade leave of its color (0..1) }
    function LightStrength(const I: Integer): Single;
    { The light's own model shows its color too, black when it is off
      (idLight::SetLightLevel): its first three shader parameters are the
      color of the light shader's first stage (renderEntity.referenceShader,
      R_SetupDrawSurfShader), so a lamp and its flare flicker with the
      light. }
    procedure UpdateLightModel(const I: Integer);
    function LightShaderColor(const I: Integer): TVector3;
    { light I's atlas tiles and texture matrix (Exact) or its profiles }
    procedure ApplyLightImages(const I: Integer; const Exact: Boolean);
    procedure UpdateLightTexMatrix(const I: Integer);
    { the atlas images of dynamic lights (FX, script lights, the muzzle
      flash): added at the load, the atlas can't grow later }
    procedure AddDynamicLightImages;
    { a point light shader's images (lights/defaultpointlight's when it has none) }
    procedure PointLightImages(const ShaderName: String; out Shader: TD3Material;
      out ProjectionImage, FalloffImage: String);
    { Animated, TexAnimated and the slots from the light's shader }
    procedure SetLightStages(const I: Integer);
    { every stage's tile in the atlas (StageTiles), then the slots' }
    procedure SetLightStageTiles(const I: Integer);
    { Tile and Tile2 from the slots (and to the light node when it uses
      the atlas) }
    procedure ApplyLightSlots(const I: Integer);
    { the colors of the light shader's two slots (0 for a slot without a
      stage; a third stage that is on adds to the second), before the fade
      and tint; the slots follow the stages' conditions }
    procedure LightStageColors(const I: Integer; out C1, C2: TVector3);
    procedure SetMapName(const Value: String);
    procedure SetSpawnModels(const Value: Boolean);
    function GetAreaCount: Integer;
    function GetEntityCount: Integer;
    function GetTriangleCount: Integer;
    function GetLightCount: Integer;
    procedure ClearMap;
    procedure Rebuild;
    procedure BuildWorld;
    procedure BuildCollision(const Base: String);
    function ShadowLightBox(const LightNode: TObject; out Box: TBox3D): Boolean;
    function ShadowCasterOutside(const LightNode: TObject; const Box: TBox3D;
      const Placement: TMatrix4): Boolean;
    procedure BuildShadowCasters(const WorldModel: TD3CollisionModel);
    procedure BuildLights(const Root: TX3DRootNode);
    procedure BuildBrushEntities;
    procedure BuildBeams(const Only: TD3MapEntity = nil);
    procedure FindPortalSkyAreas;
    procedure ApplyAreaVisibility;
    procedure HideFogsWithoutSurfaces(const Frustum: TFrustum);
    { Lights in areas that closed doors cut off from the view's area
      (ViewArea, -1: outside every area) are out, like Doom 3's. They stay
      in the shaders at intensity 0: opening a door links no program.
      Env CD3_CLOSED_LIGHTS=0: they shine through the walls. }
    procedure UpdateClosedLights(const ViewArea: Integer);
    { func_beam quads to their targets' current places, facing the view }
    procedure UpdateBeams(const ViewPosition: TVector3);
    procedure BuildModelEntities;
    procedure BuildXrayCopies;
    function BuildModelEntity(const E: TD3MapEntity): TD3ModelEntity;
    procedure BuildHead(const ME: TD3ModelEntity; const HeadDefName, JointName: String);
    procedure BuildStaticModelEntities;
    procedure CollectReferencedNames;
    function MergeableStatic(const E: TD3MapEntity; const Materials: array of String): Boolean;
    function MergeStaticEntity(const E: TD3MapEntity; const Root: TX3DRootNode;
      const LocalMinD3, LocalMaxD3: TVector3; const GCollides, GPickable, GCastShadows: Boolean;
      const Parms: TD3EntityParms): Boolean;
    procedure BuildStaticGroups;
    procedure CollectFogLights;
    { A shape is drawn with at most D3MaxLightsPerShape lights; a wall of
      one material around a big room is one surface that more of them reach,
      and the parts of the ones left out were black. Splits such surfaces
      of an area into pieces that at most D3CrowdedLights lights reach. }
    procedure SplitCrowdedSurfaces(const Model: TD3ProcModel; const Area: Integer);
    { A static model entity's copy of Model whose surfaces over
      D3CrowdedLights light boxes touch (in the world, placed by E) are
      split like SplitCrowdedSurfaces' (hell1's rock func_static_9706: 26
      lights, light_3457 past the 24 drawn); nil when none is. Pieces keep
      the whole surface's normals. }
    function CrowdedModelCopy(const E: TD3MapEntity; const Model: TD3StaticModel): TD3StaticModel;
    { the portals, and the areas each light reaches }
    procedure BuildLightAreas;
    { the fog lights whose box touches Box; a fog light on a mover is in
      reach of everything within FogReach }
    function BoxFogs(const Box: TBox3D): TD3IntArray;
    { the box fog light F can fog: its box, bigger when a mover carries it }
    function FogReachBox(const F: Integer): TBox3D;
    { the fog lights' effects on the shapes under Root; with TestBoxes only
      on those that touch their boxes, by triangle (Doom 3 fogs the surfaces'
      triangles a fog light touches) }
    procedure FogShapes(const Root: TX3DNode; const Fogs: TD3IntArray; const TestBoxes: Boolean = True);
    procedure FogShapeNode(Node: TX3DNode);
    procedure VoidAddShapes(const Root: TX3DNode);
    procedure VoidAddShapeNode(Node: TX3DNode);
    function VoidAddAppearance(const App: TAppearanceNode): TSFFloat;
    function ParticleVoidAdd(const App: TAppearanceNode): TSFFloat;
    procedure CollectBlendLights;
    { blend light L's effect, in a shape's slot (0..BlendSlots - 1: each
      slot's uniforms have their own names) }
    function BlendEffect(const L, Slot: Integer): TEffectNode;
    { the blend lights on the shapes under Root: those whose box touches
      the shape's (or EntityBox, when not empty: an entity's shapes are in
      its own space) }
    procedure BlendShapes(const Root: TX3DNode; const EntityBox: TBox3D);
    procedure BlendShapeNode(Node: TX3DNode);
    { the fog of every fog light on a loaded md5 scene, a
      group effect: it moves (monsters, characters), its skins change }
    procedure FogMovingModel(const Scene: TCastleScene);
    { the fog on the entity's shapes (Root not loaded yet; LocalMin..LocalMax
      its box in Doom 3 coordinates) }
    procedure FogEntity(const Root: TX3DNode; const E: TD3MapEntity;
      const LocalMin, LocalMax: TVector3);
    { the fog effect of fog lights: on the fogged surfaces, or (OnBox) the
      color and alpha of a fog's box's far faces. Margin: how far outside
      its box a fog still shows, below zero: everywhere (the shape's
      triangles are the ones it touches). Each fog's color, distance and
      place are uniforms: they change during play (ApplyFog). }
    function FogEffect(const Fogs: TD3IntArray; const OnBox: Boolean; const Margin: Single): TEffectNode;
    { fog light F's light's color, distance and place to its effects }
    procedure ApplyFog(const F: Integer);
    { a scene for each fog light: its box's far faces }
    procedure BuildFogScenes;
    procedure SetFogLightsOn(const Value: Boolean);
  public
    { How many of Doom 3's 60 Hz frames the void (where nothing is drawn)
      went through since the frame under it was copied: the fog's far faces
      blend that many times there (TViewPlay's void history). }
    procedure SetFogVoidFrames(const Frames: Single);
  private
    procedure UpdateShadowMapCasting;
    { Each light lights only the area scenes and brushes of the areas it
      touches (like Doom 3's light references per area), through CGE's
      InternalGlobalLightsMask (doom3-port). }
    procedure ApplyLightMasks;
    { The lights (their indexes) of each area, for MaskOfAreas }
    function MaskOfAreas(const Areas: TD3IntArray): specialize TArray<Boolean>;
    { A mover in other areas than it was (a lift on another floor) shows and
      is lit there (Doom 3 links an entity into the areas again when it
      moves: R_CreateEntityRefs). }
    procedure UpdateBrushAreas;
    procedure SetMaskLights(const Value: Boolean);
    function DynamicLightOf(const ALight: TCastlePointLight): TD3DynamicLight;
    procedure ApplyDynamicLight(const D: TD3DynamicLight);
  protected
    procedure Loaded; override;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    { the light shader's expression registers: the light's parameters and
      the game time (the shader adds shaderParm4, the time offset, itself) }
    function LightExprContext(const I: Integer): TD3ExprContext;
    { The height over the ground under APosition (the camera's gravity, every
      frame): only the children whose boxes are under it, highest first,
      down to the first ground found. CGE asked every colliding child for a
      ray down through the whole map (Delta 3: 875 scenes, 5 ms a frame,
      10% of the frame time). }
    function LocalHeightCollision(const APosition, GravityUp: TVector3;
      const TrianglesToIgnoreFunc: TTriangleIgnoreFunc;
      out AboveHeight: Single; out AboveGround: PTriangle): Boolean; override;
    { LocalHeightCollision's broadphase (env CD3_HEIGHT_BROADPHASE=0, console
      r_heightBroadphase 0: CGE's own, every colliding child) }
    property HeightBroadphase: Boolean read FHeightBroadphase write FHeightBroadphase;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function PropertySections(const PropertyName: String): TPropertySections; override;

    { Make sure the file system, protocols and declarations are ready (also
      in the editor, where GameInitialize didn't run). }
    class procedure EnsureData;

    { (Re)load a map. False if it couldn't be loaded. }
    function LoadMap(const AMapName: String): Boolean;
    { Path without extension ("maps/testmap") of a map name. }
    class function MapBasePath(const AMapName: String): String;
    { Is there maps/<name>.proc in the loaded data? }
    class function MapExists(const AMapName: String): Boolean;

    { Shapes of a .proc model as an X3D group, Doom 3 coordinates converted.
      Solid / non-solid surfaces go to separate groups (either may be nil). }
    class procedure BuildProcModel(const Model: TD3ProcModel;
      const SolidGroup, NonSolidGroup: TAbstractGroupingNode;
      const Entity: TD3MapEntity; const Parms: TD3EntityParms); overload;
    class procedure BuildProcModel(const Model: TD3ProcModel;
      const SolidGroup, NonSolidGroup: TAbstractGroupingNode;
      const Entity: TD3MapEntity = nil);

    procedure Update(const SecondsPassed: Single; var RemoveMe: TRemoveType); override;

    property Proc: TD3ProcFile read FProc;
    property MapFile: TD3MapFile read FMapFile;
    { The scene holding all map lights (global lights). }
    property LightScene: TCastleScene read FLightScene;
    { Number of .cm brushes casting shadows (walls, pillars...). }
    property CasterBrushCount: Integer read FCasterBrushCount;
    { The solid / non-solid render scene of an area (may be nil). }
    function AreaScene(const I: Integer): TCastleScene;
    function AreaNonSolidScene(const I: Integer): TCastleScene;
    { Portal visibility of the loaded map, nil when no map is loaded. }
    property Portals: TD3PortalVisibility read FPortals;
    { Show only the areas, entities and lights visible from the camera
      through the portals (call every frame). Everything is shown when
      PortalCulling is off or the camera is outside the map. }
    procedure UpdateVisibility(const Camera: TCastleCamera);
    { d3xp's portal sky: does the map have one, and is a portal sky surface
      in a visible area (after UpdateVisibility)? }
    property HasPortalSky: Boolean read FHasPortalSky;
    function PortalSkyInView: Boolean;
    { Around the sky viewport's render: the areas seen from its camera (the
      portal sky's place, the player's view direction), then the main
      view's again (no new flow from the eye). }
    procedure BeginPortalSkyPass(const Camera: TCastleCamera);
    procedure EndPortalSkyPass(const MainCamera: TCastleCamera);
    { the light scene's global lights: only the ones that are on (from
      UpdateVisibility) }
    procedure FilterGlobalLights;
    { every light that is on by its entity (start_off, scripts), whatever
      portal visibility hides: to prepare the shapes' shaders for them
      (UpdateVisibility switches the hidden ones off again) }
    procedure AllLightsOn;
    { console r_filterLights 0: every light in the light scene's global
      lights, also the ones that are off (to compare; 1, the default, keeps
      only the ones that are on) }
    property KeepAllLights: Boolean read FKeepAllGlobalLights write FKeepAllGlobalLights;
    { console r_lightsInHiddenAreas: lights stay on when portal visibility
      hides their areas (they light what they reach in the visible ones,
      like Doom 3), so the shapes' light sets, and shaders, don't change }
    property LightsInHiddenAreas: Boolean read FLightsInHiddenAreas write FLightsInHiddenAreas;
    { lights light only the area scenes and brushes of the areas they touch }
    property MaskLights: Boolean read FMaskLights write SetMaskLights;
    { Pick the light casting shadow volumes: the strongest light at a point
      (the player), with some hysteresis. Called by UpdateVisibility. }
    procedure UpdateShadowLight(const P: TVector3);
    { The first sky material (cameraCubeMap / cubeMap stage) of the map's
      areas, '' when none. }
    property SkyMaterial: String read FSkyMaterial;
    { The sky materials of the areas, each once, SkyMaterial first (the Lost
      Mission's maps have two). }
    function SkyMaterials: TStringArray;
    { The sky to show now: the view's area's, else a visible area's
      (Current when one has it), '' when none shows one. }
    function VisibleSky(const Current: String): String;
    { The six skybox image URLs of a sky material, CGE background order:
      +X, -X, +Y (up), -Y, +Z, -Z. False when there's no sky or an image is
      missing. }
    class function SkyboxUrls(const Material: String; out Urls: TCastleStringArray6): Boolean;
    { Turns the sky surfaces' cube maps like the background (wobblesky:
      the angle around the vertical axis, radians). }
    class procedure SetSkySurfaceAngle(const Angle: Single);
    { moves an area's sky surfaces out of its solid root under its switch in FSkyRoot }
    procedure BuildAreaSkyScene(const Area: Integer; const Root: TX3DRootNode);
    procedure BuildSkyScene;
    { Index of the light casting shadows, -1 when none.
      The first of ShadowLights when several lights cast. }
    property ShadowLight: Integer read FShadowLight;
    { Indexes of all lights casting shadows (ShadowLight first). }
    property ShadowLights: TD3IntArray read FShadowLights;
    { The invisible caster scene of light I's precomputed shadow volume
      (the .proc's "_prelight_<light>" model), built on demand; nil when
      the light has none. It Exists while the light is a shadow light and
      PrelightShadows is on (and not ShadowMaps); with several shadow lights
      it casts for its light only (CastShadowVolumesLight). }
    function PrelightScene(const I: Integer): TCastleScene;
    { How many lights cast shadow volumes at once (the lights marked
      ShadowVolumesMain: CGE change A, doom3-port, casts with every one):
      1 (the default) = the strongest light at the player, with its
      precomputed shadow volume; more = the strongest lights that are on,
      without the precomputed volumes (they would cast for every light). }
    property ShadowLightsMax: Integer read FShadowLightsMax write FShadowLightsMax;
    { The light's strength (0..1, times its color) at a CGE point. }
    function LightStrengthAt(const I: Integer; const P: TVector3): Single;
    function VisibleAreaCount: Integer;
    { The .cm collision model, nil when the map has none (or
      UseCollisionModel is off): then the render geometry collides. }
    property Collision: TD3CollisionFile read FCollision;
    property WorldCollision: TCastleScene read FWorldCollision;
    property MonsterCollision: TCastleScene read FMonsterCollision;
    property Brushes: specialize TObjectList<TD3BrushEntity> read FBrushes;
    { The scenes of merged static entities (static world geometry, like
      the areas: decals project onto them). }
    function StaticGroupCount: Integer;
    function StaticGroupScene(const I: Integer): TCastleScene;
    { Logs the map's children by class (console meminfo too). }
    procedure LogChildCounts;
    { The live GUIs of the level's surfaces (brush entities, static models,
      world surfaces), with their entity names. }
    property GuiSurfaces: specialize TObjectList<TD3GuiSurface> read FGuiSurfaces;
    { The live GUIs are redrawn as quads for the GPU (TViewPlay sets it
      when it can draw them, TD3GuiSurface.QuadsPending), not by the
      software painter. }
    property GuisOnGpu: Boolean read FGuisOnGpu write FGuisOnGpu;
    { "deform particle" surfaces of the map loaded last (TD3Game emits
      their particles) }
    function ParticleDeforms: specialize TObjectList<TD3ParticleDeform>;
    { the remoteRenderMap views (rendered by the view into their images) }
    property RemoteViews: specialize TObjectList<TD3RemoteView> read FRemoteViews;
    { GUI textures redrawn so far (for the log and tests). }
    property GuiRenders: Integer read FGuiRenders;
    { The live GUI drawn by a texture URL (nil: none). }
    function GuiSurfaceOf(const Url: String): TD3GuiSurface;
    { idRenderWorld::GuiTrace: the nearest GUI surface the ray (world
      coordinates, Dir normalized) hits within MaxDistance, through the
      surfaces' own triangles (solid brush entities collide and are picked
      with their clip model, so a world ray cast only finds that); its
      texture coordinate (our v) and distance }
    function GuiTrace(const Origin, Dir: TVector3; const MaxDistance: Single;
      out Surface: TD3GuiSurface; out TexCoord: TVector2; out Distance: Single): Boolean;
    property Models: specialize TObjectList<TD3ModelEntity> read FModels;
    { X-ray windows (xrayRenderMap stages; Doom3Materials.XraySurfaceCount
      says whether the map has any): the copies of the entities with an
      x-ray skin live under XrayRoot, which the game puts in a viewport of
      its own and renders from the player's view (the x-ray view: only
      those entities, on black). UpdateXrayCopies places and poses them
      like their owners and returns how many show. }
    property XrayRoot: TCastleTransform read FXrayRoot;
    function XrayCopyCount: Integer;
    function UpdateXrayCopies: Integer;
    { An entity made while the game runs (a script's sys.spawn): its
      entityDef's keys, and its md5 model if it has one (nil otherwise). }
    function SpawnModelEntity(const E: TD3MapEntity): TD3ModelEntity;
    { Player start in CGE coordinates (feet) and Doom 3 yaw. }
    property SpawnOrigin: TVector3 read FSpawnOrigin;
    property SpawnAngle: Single read FSpawnAngle;
    function Light(const I: Integer): TD3LightInfo;
    { Index of the light entity with this name, -1 if none. }
    function FindLight(const AName: String): Integer;
    { Switch a light on or off (like idLight::On / Off); portal visibility
      still turns it off in hidden areas. }
    procedure SetLightOn(const I: Integer; const Value: Boolean);
    { every light but I off for this frame (console r_singleLight) }
    procedure SingleLight(const I: Integer);
    { Show each light's color on its model. }
    procedure UpdateLightModels;
    { Dim a light to one of its Levels (0: off), like idLight's
      currentLevel and SetLightLevel. }
    procedure SetLightLevel(const I, Value: Integer);
    { Set a light's shader parameter (0..2 are its color), like
      idLight::SetShaderParm / SetColor. }
    procedure SetLightParm(const I, Parm: Integer; const Value: Single);
    { Scale a light's color (0..1), for fading lights in and out. }
    procedure SetLightFade(const I: Integer; const Value: Single);
    { The amplitude (0..1) of a light's sound now, its shader's "sound"
      (lights/squareishlight_snd: the color follows its flickering sound) }
    procedure SetLightSound(const I: Integer; const Value: Single);
    { the remoteRenderMap viewpoints at their cameras (after the map loaded) }
    procedure PlaceRemoteViews;
    { a remote view looking from a camera entity (its place, axis, fov) }
    procedure AimRemoteView(const RV: TD3RemoteView; const Cam: TD3MapEntity); overload;
    { the same with the camera's rotation now (a security camera's sweep)
      and its vertical field of view in degrees (FovY <= 0: its "fov" key,
      horizontal) }
    procedure AimRemoteView(const RV: TD3RemoteView; const Cam: TD3MapEntity;
      const Rot: TMatrix3; const FovY: Single); overload;
    { Move a light (bound to a mover): its CGE location and light volume
      matrix (world to the light's texture space) }
    procedure SetLightPose(const I: Integer; const Location: TVector3; const Matrix: TMatrix4);
    { idLight::SetShader: the light's shader by name ('' or undeclared:
      Doom 3's default); its color animates from then on (the projection
      image stays) }
    procedure SetLightShader(const I: Integer; const ShaderName: String);
    { An entity's GUI file replaced (gui_demonic): the live GUIs of the
      entity showing OldPath show NewPath; False if none }
    function ReplaceGui(const EntityName, OldPath, NewPath: String; const Keys: TStrings): Boolean;
    { Set a GUI parameter of an entity (a "gui_parm1"... key, which its
      GUIs show) and redraw its GUI screens (idEntity::Event_SetGuiParm).
      Returns the number of screens redrawn. }
    function SetGuiParm(const E: TD3MapEntity; const Key, Value: String): Integer;
    { The brush entity or static model with this entity name, nil if none. }
    function FindBrush(const AName: String): TD3BrushEntity;
    { A brush entity a script spawned (sys.spawn of a func_mover): an empty
      scene at the entity's origin, that move events move and setModel
      fills (SetBrushModel). Areas are left empty: always drawn. }
    function SpawnBrushEntity(const E: TD3MapEntity): TD3BrushEntity;
    { A script spawned entity with a static model (.lwo / .ase / .ma: a
      func_static's "model"): built like the map's, never merged; nil when
      it has no such model. }
    function SpawnStaticModelEntity(const E: TD3MapEntity): TD3BrushEntity;
    { A script spawned idAI whose model is a static one (hell1's
      monster_boss_guardian_spawner, a .lwo): a model entity like the md5
      ones, so that its AI script runs, with a skeleton of one joint
      ("origin") and no meshes, and the static model under its holder
      (colored by the entity's shader parameters). nil without such a model. }
    function SpawnStaticAiEntity(const E: TD3MapEntity): TD3ModelEntity;
    { A func_beam a script spawns (the guardian's spawner's): built like
      the map's, its end at its "target" (spawned before it). }
    function SpawnBeam(const E: TD3MapEntity): TD3BrushEntity;
    { idEntity::SetModel on a brush entity: the .proc model of that name
      (comm1's pipes: "pipe1"...) replaces its surfaces; like Doom 3 the
      clip model stays (a spawned mover has none). False if the .proc has
      no such model. }
    function SetBrushModel(const B: TD3BrushEntity; const ModelName: String): Boolean;
    { The md5 model entity with this entity name, nil if none. }
    function FindModelEntity(const AName: String): TD3ModelEntity;
    { Seconds since the map was loaded (the "time" of material
      expressions). }
    property Time: Single read FTime;
    { Stop the map's time: light shaders and animated surfaces
      (console g_stopTime). }
    property TimePaused: Boolean read FTimePaused write FTimePaused;
    { Doom 3's skill level (g_skill): 0 easy, 1 medium, 2 hard, 3 nightmare. }
    class var Skill: Integer;
    { the speed of the md5 models' animations (TD3Game: 0.25 during
      d3xp's hell time) }
    AnimTimeScale: Single;
    { Update only what the game needs (the time, md5 animations and their
      frame commands), nothing drawn: a skipped cinematic runs on (TViewPlay). }
    FastForward: Boolean;
    { Not spawned at the current skill (idGameLocal::InhibitEntitySpawn:
      "not_easy", "not_medium", "not_hard"; nightmare counts as hard). }
    class function EntityInhibited(const E: TD3MapEntity): Boolean;
    { Its def has a "spawnfunc": idGameLocal::SpawnEntityDef calls that
      script function instead of making an entity (func_clipmodel, whose
      brushes are only another entity's clip model). }
    class function EntitySpawnFunc(const E: TD3MapEntity): Boolean;
    { Area of a CGE point, -1 outside. }
    function AreaAt(const P: TVector3): Integer;
    { The area a view at P looks from: AreaAt, else (an eye in a wall or a
      ceiling) the area of a point a little below or beside it, -1 when
      none is near. }
    function NearAreaAt(const P: TVector3): Integer;
  published
    { Map name: "testmap" means maps/testmap.proc and maps/testmap.map. }
    property MapName: String read FMapName write SetMapName;
    { Create animated md5 models for monsters, characters and func_animate. }
    property SpawnModels: Boolean read FSpawnModels write SetSpawnModels default True;
    { Collide with the map's .cm collision model (with Doom 3's invisible
      clip brushes) instead of the render geometry, when the map has one. }
    property UseCollisionModel: Boolean read FUseCollisionModel write FUseCollisionModel default True;
    { Shadow volumes from the strongest light at the player (CGE renders
      stencil shadow volumes for one light; the viewport's ShadowVolumes
      must be on too). }
    property Shadows: Boolean read FShadows write FShadows default True;
    { Lights with a precomputed shadow volume in the .proc file
      (shadowModel "_prelight_<light>") also cast it, with the other casters.
      Console r_prelightShadows. }
    property PrelightShadows: Boolean read FPrelightShadows write FPrelightShadows default True;
    { The shadow lights (see Shadows, ShadowLightsMax) cast shadow maps
      instead of shadow volumes: point lights with 6 views (cube faces)
      in CGE's shadow map atlas (CGE changes B and R). Console r_shadowMaps.
      Needs a CGE with them, see ShadowMapsAvailable. }
    property ShadowMaps: Boolean read FShadowMaps write SetShadowMaps default False;
    { Size of each view of the shadow maps (used for the lights of the next
      LoadMap). Console r_shadowMapSize. }
    property ShadowMapSize: Cardinal read FShadowMapSize write FShadowMapSize default 512;
    { The CGE has shadow maps for point lights, cascades and the shared atlas
      (CGE changes B and R): DirectionalLight has the shadowCascades field. }
    class function ShadowMapsAvailable: Boolean;
    { Draw only what is visible through the portals (UpdateVisibility). }
    property PortalCulling: Boolean read FPortalCulling write FPortalCulling default True;
    { With the eye outside every area (in a wall, noclip, a cinematic
      camera outside the world), draw all areas, like Doom 3 ("if outside
      the world, mark everything"). Otherwise draw what the area next to
      the eye or the last area the view was in sees.
      Console r_outsideAllAreas. }
    property OutsideAllAreas: Boolean read FOutsideAllAreas write FOutsideAllAreas default True;
    { Multiplies all light intensities. }
    property LightScale: Single read FLightScale write FLightScale {$ifdef FPC}default 1{$endif};
    { Doom 3's fog lights (console r_skipFogLights): the areas a fog light
      covers mostly get its fog (CGE's LocalFog). }
    property FogLightsOn: Boolean read FFogLightsOn write SetFogLightsOn default True;
    { LightScale times the data's: Doom 3 BFG's renderer multiplies every
      light by 3 (r_lightScale), the 2004 one by 2, so on BFG data lights
      are 1.5 times as strong (env CD3_BFG_LIGHTSCALE=1 for the 2004
      scale). }
    function EffectiveLightScale: Single;
    { The intensity of a map light's CGE light node: Doom 3's interactions
      multiply a light's color by r_lightScale (2 in the 2004 game) times
      the data's part (EffectiveLightScale); env CD3_BASE_LIGHT for another
      base (1.5 before 2026-12-08). }
    function LightIntensity: Single;
    { The data's part of it: 1.5 on BFG data (D3BfgLook), else 1. }
    class function DataLightScale: Single;
    { The profile of a light shader's images, like BuildLights' (the
      default point light's for ''). }
    function PointLightProfile(const ShaderName: String): TD3LightProfile;
    { Make a game light (an FX's, a script's, the muzzle flash) a light
      volume with the code of the map lights' shared effect: a sphere of Radius around
      OriginD3 (Doom 3 coordinates) shaped by the shader's images. Shapes it
      reaches then use the programs of their number of light volumes,
      mostly linked by the load's prepare step already; as a plain
      attenuated light, every shape it reached linked a new program (a
      stall: 446 programs in game/hell1's route, its teleport FX lights).
      False (nothing changed) without shared light effects or map lights. }
    function DynamicLightVolume(const ALight: TCastlePointLight; const OriginD3: TVector3;
      const Radius: Single; const Profile: TD3LightProfile): Boolean;
    { A dynamic light's images from the atlas (a light DynamicLightVolume
      or DynamicLightVolumeMatrix made): a light shader's (point lights:
      lights/defaultpointlight's without one), or images by name. True
      when the projection image is a tile (the light's color then has no
      tint: the image's colors are in the shader); False: the profile. }
    function SetDynamicLightImages(const ALight: TCastlePointLight; const ShaderName: String): Boolean;
    function SetDynamicLightImageNames(const ALight: TCastlePointLight;
      const ProjectionImage, FalloffImage: String): Boolean;
    { dynamic lights given their images, and those left to the profile
      (their images weren't in the atlas: shaders only scripts name) }
    { A dynamic light's color (its shader's parm0..2) and its intensity for
      a color of 1: with a shader SetDynamicLightImages gave it, the
      shader's color (flickers, tables over time); else the color as it is.
      Colors over 1 raise the intensity (X3D colors are 0..1). }
    procedure SetDynamicLightColor(const ALight: TCastlePointLight; const Color: TVector3;
      const AScale: Single);
    { the shader's time starts again (a new muzzle flash) }
    procedure RestartDynamicLight(const ALight: TCastlePointLight);
    { dynamic lights whose shader the map evaluates (for tests, meminfo) }
    function DynamicLightCount: Integer;
    property DynamicLightTiles: Integer read FDynamicLightTiles;
    property DynamicLightMisses: Integer read FDynamicLightMisses;
    { A new place or size for a light DynamicLightVolume made. }
    procedure MoveDynamicLightVolume(const ALight: TCastlePointLight; const OriginD3: TVector3;
      const Radius: Single);
    { DynamicLightVolume with a volume of its own, M (ProjectedLightMatrix:
      the flashlight's pyramid); Radius bounds the shapes it reaches. }
    function DynamicLightVolumeMatrix(const ALight: TCastlePointLight; const M: TMatrix4;
      const Radius: Single; const Profile: TD3LightProfile): Boolean;
    { A new volume for a light DynamicLightVolumeMatrix made. }
    procedure MoveDynamicLightVolumeMatrix(const ALight: TCastlePointLight; const M: TMatrix4;
      const Radius: Single);
    { Read-only information, visible in the editor's inspector. }
    property AreaCount: Integer read GetAreaCount;
    property EntityCount: Integer read GetEntityCount;
    property TriangleCount: Integer read GetTriangleCount;
    property LightCount: Integer read GetLightCount;
    { the light has "nospecular" (no highlights from it) }
    function LightNoSpecular(const AName: String): Boolean;
    { console r_noSpecular: "nospecular" lights honoured (the default) or
      with highlights like the others; returns how many lights changed }
    function SetNoSpecularLights(const Honoured: Boolean): Integer;
    { The menu's specular switch (Doom 3's r_skipSpecular): no light
      makes highlights. Kept for the maps loaded later. Needs the
      per-light specular scale (CGE change AF) and light volumes;
      returns how many lights changed. }
    function SetSkipSpecular(const Skip: Boolean): Integer;
    property SkipSpecular: Boolean read FSkipSpecular;
    { console r_lightImages: the lights' projection images from the atlas
      (the default, when the map has one) or their measured profiles;
      returns how many lights changed }
    function SetLightImages(const Exact: Boolean): Integer;
    property StaticModelCount: Integer read FStaticModelCount;
  end;

const
  DefaultTestPk4 = 'castle-data:/base/castle_doom3_test.pk4';

{ Rotate a CGE-space vector by a Doom 3 entity rotation matrix. }
function D3RotateCge(const M: TMatrix3; const V: TVector3): TVector3;

{ Orient a transform by a Doom 3 rotation matrix (idMat3). Respects the
  transform's Orientation: CGE's default otUpYDirectionZ points
  Direction along local +Z. }
var
  { dormant md5 models' anim clocks go on (TD3Md5Instance.SkipTime) }
  DormantAnimClock: Boolean = True;
  { Billboards built for "deform sprite" materials (scenes holding them
    process events). }
  SpriteCount: Integer;
  { the lamps' flares (deform flare) }
  FlareCount: Integer;
  { Overlay stage shapes and glass stand-ins built (for the log). }
  OverlayShapeCount, GlassCount: Integer;
  { Glass surfaces with heat haze, reflection overlays and glass
    reflections built (for the log). }
  HazeCount, ReflectionCount: Integer;

procedure SetD3Rotation(const T: TCastleTransform; const M: TMatrix3);

var
  { The lights a piece of an area's surface may have (SplitCrowdedSurfaces):
    room for a few more from effects and projectiles below
    D3MaxLightsPerShape. }
  D3CrowdedLights: Integer = 20;
  { Fog drawn over the screen after the translucent surfaces (1), in the
    surfaces' shaders (0), or as env CD3_FOG_SCREEN says (-1); for the next
    map loaded }
  D3ScreenFog: Integer = -1;

{ The data is Doom 3 BFG's and classic mode is off. }
function D3BfgLook: Boolean;

{ Bounding box of a light volume (Doom 3 coordinates), see the implementation. }
procedure LightVolumeBox(const Origin: TVector3; const Rot: TMatrix3; const Projected: Boolean;
  const LightRadius, Target, Up, Right: TVector3; out BoxMin, BoxMax: TVector3);

{ For each triangle (3 indexes) the boxes it touches, a bit for each of the
  first 31: not wholly outside one of the box's planes (R_CreateLightTris'
  test for the surfaces a light or a fog reaches). }
function D3TriangleBoxes(const Points: TVector3List; const Indexes: TInt32List;
  const Boxes: array of TBox3D): TD3IntArray;

implementation

uses
  Math, TypInfo,
  CastleComponentSerialize, CastleLog, CastleStringUtils, CastleUriUtils,
  CastleRenderOptions, CastleTimeUtils, CastleShapes, Doom3Roq,
  Doom3Files, Doom3Images, Doom3Particles;

function LightKeyNoSpecular(const E: TD3MapEntity): Boolean; forward;

var
  { env CD3_LIGHT_TIME_OFFSET=old: light shaders' time minus shaderParm4,
    and no new offset when a light comes on }
  LightTimeOffsetOld: Boolean;
  { the angle fields of the sky surfaces' effects (TSFFloat, SkySurfaceShape) }
  SkySurfaceAngles: TFPList;
  { the sky surfaces' appearances of the area being built, by material
    (one cube map each: CGE doesn't share a ComposedCubeMapTexture's) }
  SkySurfaceApps: TStringList;


function BoxAreas(const Map: TDoom3Map; const Box: TBox3D): TD3IntArray; forward;

var
  { the map being built has an info_portalsky: its portal sky surfaces are
    depth-only holes (PortalSkyAppearance) }
  BuildingPortalSkyMap: Boolean;

type
  { GuiTrace's ray against a shape's triangles (scene coordinates) }
  TGuiTracer = class
    Origin, Dir: TVector3;
    Best: Single;
    BestTexCoord: TVector2;
    Found: Boolean;
    procedure Triangle(Shape: TObject; const Position: TTriangle3;
      const Normal: TTriangle3; const TexCoord: TTriangle4; const Face: TFaceIndex);
  end;

procedure TGuiTracer.Triangle(Shape: TObject; const Position: TTriangle3;
  const Normal: TTriangle3; const TexCoord: TTriangle4; const Face: TFaceIndex);
var
  E1, E2, P, Q, T: TVector3;
  Det, U, V, D: Single;
begin
  { Moller-Trumbore, both faces }
  E1 := Position.Data[1] - Position.Data[0];
  E2 := Position.Data[2] - Position.Data[0];
  P := TVector3.CrossProduct(Dir, E2);
  Det := TVector3.DotProduct(E1, P);
  if Abs(Det) < 1e-8 then
    Exit;
  T := Origin - Position.Data[0];
  U := TVector3.DotProduct(T, P) / Det;
  if (U < 0) or (U > 1) then
    Exit;
  Q := TVector3.CrossProduct(T, E1);
  V := TVector3.DotProduct(Dir, Q) / Det;
  if (V < 0) or (U + V > 1) then
    Exit;
  D := TVector3.DotProduct(E2, Q) / Det;
  if (D < 0) or (D >= Best) then
    Exit;
  Best := D;
  Found := True;
  BestTexCoord := Vector2(
    TexCoord.Data[0].X * (1 - U - V) + TexCoord.Data[1].X * U + TexCoord.Data[2].X * V,
    TexCoord.Data[0].Y * (1 - U - V) + TexCoord.Data[1].Y * U + TexCoord.Data[2].Y * V);
end;

function D3RotateCge(const M: TMatrix3; const V: TVector3): TVector3;
var
  U, W: TVector3;
begin
  U := CgeToD3(V);
  { idMat3 rows are the rotated local axes: world = u.x*row0 + u.y*row1 + u.z*row2 }
  W := Vector3(
    U.X * M.Data[0, 0] + U.Y * M.Data[1, 0] + U.Z * M.Data[2, 0],
    U.X * M.Data[0, 1] + U.Y * M.Data[1, 1] + U.Z * M.Data[2, 1],
    U.X * M.Data[0, 2] + U.Y * M.Data[1, 2] + U.Z * M.Data[2, 2]);
  Result := D3ToCge(W);
end;

procedure SetD3Rotation(const T: TCastleTransform; const M: TMatrix3);
var
  LocalDirection: TVector3;
begin
  if T.Orientation = otUpYDirectionMinusZ then
    LocalDirection := Vector3(0, 0, -1)
  else
    LocalDirection := Vector3(0, 0, 1);
  T.SetView(D3RotateCge(M, LocalDirection), D3RotateCge(M, Vector3(0, 1, 0)));
end;

{ TD3BrushEntity }

procedure TD3BrushEntity.SetHidden(const Value: Boolean);
begin
  Hidden := Value;
  { Exists (not Visible, which portal visibility sets) also stops collisions }
  Scene.Exists := not Value;
end;

destructor TD3BrushEntity.Destroy;
begin
  FreeAndNil(Scene);
  FreeAndNil(Parms);
  inherited Destroy;
end;

{ TD3ModelEntity }

procedure TD3ModelEntity.UpdateHead;
var
  M: TMatrix4;
  T, Scale: TVector3;
  R: TVector4;
begin
  if (HeadInstance = nil) or not Instance.JointTransform(HeadJoint, M) then
    Exit;
  MatrixDecompose(TranslationMatrix(D3ToCge(Offset)) * M, T, R, Scale);
  HeadHolder.Translation := T;
  HeadHolder.Rotation := R;
end;

destructor TD3XrayCopy.Destroy;
begin
  { the instances own their scenes; detach them before the holders go }
  if (HeadInstance <> nil) and (HeadHolder <> nil) then
    HeadHolder.Remove(HeadInstance.Scene);
  FreeAndNil(HeadInstance);
  if (Instance <> nil) and (Holder <> nil) then
    Holder.Remove(Instance.Scene);
  FreeAndNil(Instance);
  FreeAndNil(Holder);
  inherited Destroy;
end;

destructor TD3ModelEntity.Destroy;
begin
  if HeadInstance <> nil then
  begin
    HeadHolder.Remove(HeadInstance.Scene);
    FreeAndNil(HeadInstance);
  end;
  { the instance owns its scene; detach it before the holder goes }
  if (Instance <> nil) and (Holder <> nil) then
    Holder.Remove(Instance.Scene);
  FreeAndNil(Instance);
  FreeAndNil(Holder);
  inherited Destroy;
end;

{ TDoom3Map }

constructor TDoom3Map.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FLastViewArea := -1;
  AnimTimeScale := 1;
  { env CD3_LIGHT_AREAS=0: lights reach every scene (to compare) }
  FMaskLights := GetEnvironmentVariable('CD3_LIGHT_AREAS') <> '0';
  FHeightBroadphase := GetEnvironmentVariable('CD3_HEIGHT_BROADPHASE') <> '0';
  FSpawnModels := True;
  FUseCollisionModel := True;
  FPortalCulling := True;
  FOutsideAllAreas := True;
  FNoSpecularHonoured := True;
  FShadows := True;
  FPrelightShadows := True;
  FPrelitLights := TList.Create;
  D3ShadowLightBox := @ShadowLightBox;
  if GetEnvironmentVariable('CD3_CULL_OUTSIDE_CASTERS') <> '0' then
    D3ShadowCasterOutside := @ShadowCasterOutside;
  FShadowLight := -1;
  { 1 until 2026-12-09 (then a second light cost Mars City 1 34 -> 8 FPS);
    since CGE change AC (lights only reach the shapes their box touches, a
    shadow light's lit pass adds only its light) 4 cost about 3.5 ms more
    a frame at Mars City 1's and caverns1's starts (19 -> 22.5 ms), and
    Doom 3 shadows every light: erebus5's views matched Chocolate
    DOOM-3-BFG only with several }
  FShadowLightsMax := 8;
  FShadowMapSize := 512;
  FLightScale := 1;
  FFogLightsOn := True;
  FBrushes := specialize TObjectList<TD3BrushEntity>.Create(True);
  FMergedParms := specialize TObjectList<TD3EntityParms>.Create(True);
  FReferencedNames := specialize TDictionary<String, Boolean>.Create;
  FGuiSurfaces := specialize TObjectList<TD3GuiSurface>.Create(True);
  FRemoteViews := specialize TObjectList<TD3RemoteView>.Create(True);
  FModels := specialize TObjectList<TD3ModelEntity>.Create(True);
  FXrayCopies := specialize TObjectList<TD3XrayCopy>.Create(True);
  FXrayLights := specialize TObjectList<TCastlePointLight>.Create(True);
  FXrayRoot := TCastleTransform.Create(nil);
  FBrushByName := specialize TDictionary<String, TD3BrushEntity>.Create;
  FModelByName := specialize TDictionary<String, TD3ModelEntity>.Create;
  FLightByName := specialize TDictionary<String, Integer>.Create;
  FDynamicLights := specialize TObjectList<TD3DynamicLight>.Create(True);
end;

destructor TDoom3Map.Destroy;
begin
  ClearMap;
  FreeAndNil(FPrelitLights);
  if TMethod(D3ShadowLightBox).Data = Pointer(Self) then
    D3ShadowLightBox := nil;
  if TMethod(D3ShadowCasterOutside).Data = Pointer(Self) then
    D3ShadowCasterOutside := nil;
  FreeAndNil(FBrushes);
  FreeAndNil(FReferencedNames);
  FreeAndNil(FGuiSurfaces);
  FreeAndNil(FRemoteViews);
  FreeAndNil(FXrayCopies);
  FreeAndNil(FXrayLights);
  FreeAndNil(FStubMd5);
  FreeAndNil(FXrayRoot);
  FreeAndNil(FModels);
  FreeAndNil(FBrushByName);
  FreeAndNil(FModelByName);
  FreeAndNil(FLightByName);
  FreeAndNil(FDynamicLights);
  inherited Destroy;
end;

procedure TDoom3Map.Notification(AComponent: TComponent; Operation: TOperation);
var
  I: Integer;
begin
  inherited Notification(AComponent, Operation);
  if (Operation = opRemove) and (FDynamicLights <> nil) then
    for I := FDynamicLights.Count - 1 downto 0 do
      if FDynamicLights[I].Light = AComponent then
        FDynamicLights.Delete(I);
end;

function TDoom3Map.DynamicLightOf(const ALight: TCastlePointLight): TD3DynamicLight;
begin
  for Result in FDynamicLights do
    if Result.Light = ALight then
      Exit;
  Result := nil;
end;

function TDoom3Map.DynamicLightCount: Integer;
begin
  Result := FDynamicLights.Count;
end;

procedure TDoom3Map.ApplyDynamicLight(const D: TD3DynamicLight);
var
  Ctx: TD3ExprContext;
  C4: TVector4;
  C: TVector3;
  M: Single;
begin
  C := D.Color;
  if D.Shader <> nil then
  begin
    Ctx := DefaultExprContext;
    Ctx.Parms[0] := D.Color.X;
    Ctx.Parms[1] := D.Color.Y;
    Ctx.Parms[2] := D.Color.Z;
    Ctx.Time := FTime - D.Start;
    if (D.Shader.StageCondition <> nil) and (D.Shader.StageCondition.Eval(Ctx) = 0) then
      C := TVector3.Zero
    else
    begin
      C4 := D.Shader.EvalStageColor(Ctx);
      C := Vector3(Max(0, C4.X), Max(0, C4.Y), Max(0, C4.Z));
    end;
    if D.TexAnimated then
      SetLightTexMatrix(D.Light.InternalLightNode,
        TD3Material.TexMatrix(D.Shader.StageTexOps, Ctx), D.Shader.StageZeroClamp);
  end;
  M := Max(1, Max(C.X, Max(C.Y, C.Z)));
  D.Light.Color := C / M;
  D.Light.Intensity := D.Scale * M;
end;

procedure TDoom3Map.SetDynamicLightColor(const ALight: TCastlePointLight; const Color: TVector3;
  const AScale: Single);
var
  D: TD3DynamicLight;
  M: Single;
begin
  D := DynamicLightOf(ALight);
  if D = nil then
  begin
    M := Max(1, Max(Color.X, Max(Color.Y, Color.Z)));
    ALight.Color := Vector3(Max(0, Color.X), Max(0, Color.Y), Max(0, Color.Z)) / M;
    ALight.Intensity := AScale * M;
    Exit;
  end;
  D.Color := Color;
  D.Scale := AScale;
  ApplyDynamicLight(D);
end;

procedure TDoom3Map.RestartDynamicLight(const ALight: TCastlePointLight);
var
  D: TD3DynamicLight;
begin
  D := DynamicLightOf(ALight);
  if D <> nil then
  begin
    D.Start := FTime;
    ApplyDynamicLight(D);
  end;
end;

function TDoom3Map.PropertySections(const PropertyName: String): TPropertySections;
begin
  if ArrayContainsString(PropertyName, ['MapName', 'SpawnModels', 'LightScale',
    'AreaCount', 'EntityCount', 'TriangleCount', 'LightCount', 'StaticModelCount', 'UseCollisionModel',
    'PortalCulling', 'Shadows']) then
    Result := [psBasic]
  else
    Result := inherited PropertySections(PropertyName);
end;

class procedure TDoom3Map.EnsureData;
begin
  D3Fs.RegisterProtocol;
  RegisterImageProtocol;
  if (D3Fs.SourceCount = 0) and UriFileExists(DefaultTestPk4) then
    D3Fs.AddPk4(DefaultTestPk4);
  if not Decls.Loaded then
    Decls.LoadAll;
end;

procedure TDoom3Map.ClearMap;
var
  I: Integer;
begin
  FTime := 0;
  FSkyMaterial := '';
  FAreaSkies := nil;
  if SkySurfaceAngles <> nil then
    SkySurfaceAngles.Clear;
  FAreaLights := nil;
  FFogBoxes := nil;
  FFogHomes := nil;
  FFogUp := nil;
  FFogEntities := nil;
  FFogLights := nil;
  FFogMoves := nil;
  FAreaFogs := nil;
  FFogUniforms := nil;
  FFogUniformCount := 0;
  { kept for their uniforms (FogEffect), also after their scene went }
  for I := 0 to High(FFogNodes) do
  begin
    FFogNodes[I].KeepExistingEnd;
    FFogNodes[I].FreeIfUnused;
  end;
  FFogNodes := nil;
  FFogFrames := nil;
  FVoidAddFrames := nil;
  FVoidAddCount := 0;
  FreeAndNil(FFogLightRoot);
  FFogAreas := nil;
  FFogShapeCount := 0;
  FFogSplitCount := 0;
  FFogShapeOrigin := TVector3.Zero;
  FFogShapeRot := TMatrix3.Identity;
  FFogEntityCount := 0;
  FBlendBoxes := nil;
  FBlendS := nil;
  FBlendT := nil;
  FBlendF := nil;
  FBlendColors := nil;
  FBlendImages := nil;
  FBlendFalloffs := nil;
  FBlendNames := nil;
  FBlendModes := nil;
  FBlendShapeCount := 0;
  FBlendEffectCount := 0;
  for I := 0 to High(FFogScenes) do
    FreeAndNil(FFogScenes[I]);
  FFogScenes := nil;
  ClearAnimatedSurfaces;
  FShadowLight := -1;
  FShadowLights := nil;
  FStaticModelCount := 0;
  FXrayCopies.Clear;
  FXrayLights.Clear;
  FSpectrumLights := 0;
  FSpectrumLightPlaces := nil;
  FSpectrumLightRadii := nil;
  FSpectrumLightColors := nil;
  FModels.Clear;
  FModelByName.Clear;
  FHeadCount := 0;
  FGuiSurfaces.Clear;
  FGuiRenders := 0;
  FBrushes.Clear;
  FBrushByName.Clear;
  { a group's scene owns its root; a root without a scene (the load
    stopped before BuildStaticGroups) is freed by itself }
  for I := 0 to High(FStaticGroupRoots) do
    if (I <= High(FStaticGroupScenes)) and (FStaticGroupScenes[I] <> nil) then
      FreeAndNil(FStaticGroupScenes[I])
    else
      FreeAndNil(FStaticGroupRoots[I]);
  FStaticGroupScenes := nil;
  FStaticGroupRoots := nil;
  FStaticGroupAreas := nil;
  FStaticGroupFlags := nil;
  FMergedParms.Clear;
  FMergedStaticCount := 0;
  FReferencedNames.Clear;
  FMapScriptText := '';
  FLights := nil;
  FillChar(FSharedLightEffects, SizeOf(FSharedLightEffects), 0);
  FLightByName.Clear;
  for I := 0 to High(FAreaScenes) do
  begin
    FreeAndNil(FAreaScenes[I]);
    FreeAndNil(FAreaNonSolid[I]);
  end;
  FreeAndNil(FSkyScene);
  FSkyRoot := nil;
  FAreaSkySwitches := nil;
  FAreaScenes := nil;
  FAreaNonSolid := nil;
  for I := 0 to High(FCasterScenes) do
    FreeAndNil(FCasterScenes[I]);
  FCasterScenes := nil;
  FPrelitLights.Clear;
  for I := 0 to High(FPrelightScenes) do
    FreeAndNil(FPrelightScenes[I]);
  FPrelightScenes := nil;
  FPrelightState := nil;
  FCasterBrushCount := 0;
  FreeAndNil(FLightScene);
  FreeAndNil(FAllGlobalLights);
  FreeAndNil(FPortals);
  FreeAndNil(FWorldCollision);
  FreeAndNil(FMonsterCollision);
  FreeAndNil(FCollision);
  FreeAndNil(FProc);
  FreeAndNil(FMapFile);
end;

{ Shape of an indexed triangle set, Doom 3 winding. }
function ProcShape(const Coords, Normals: array of TVector3; const UVs: array of TVector2;
  const Indexes: array of Int32; const Solid: Boolean; const App: TAppearanceNode): TShapeNode;
var
  CoordNode: TCoordinateNode;
  NormalNode: TNormalNode;
  TexCoordNode: TTextureCoordinateNode;
  Geometry: TIndexedTriangleSetNode;
begin
  CoordNode := TCoordinateNode.Create;
  CoordNode.SetPoint(Coords);
  NormalNode := TNormalNode.Create;
  NormalNode.SetVector(Normals);
  TexCoordNode := TTextureCoordinateNode.Create;
  TexCoordNode.SetPoint(UVs);
  Geometry := TIndexedTriangleSetNode.Create;
  Geometry.Coord := CoordNode;
  Geometry.Normal := NormalNode;
  Geometry.TexCoord := TexCoordNode;
  Geometry.SetIndex(Indexes);
  { Doom 3 triangles are clockwise seen from the front (like Quake) }
  Geometry.Ccw := False;
  Geometry.Solid := Solid;
  Result := TShapeNode.Create;
  Result.Geometry := Geometry;
  Result.Appearance := App;
end;

const
  SkySurfaceNodeName = 'D3SkySurface';

  { a sky surface shows its sky's cube map in the view's direction (Doom 3's
    texgen skybox: the vertex minus the eye), turned like the background
    (d3_sky_angle around the vertical axis) }
  SkySurfaceCode =
    'uniform samplerCube d3_sky_cube;' + LineEnding +
    'uniform float d3_sky_angle;' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    'vec3 direction_eye_to_world_space(vec3 direction_eye);' + LineEnding +
    'void PLUG_fragment_modify(inout vec4 fragment_color)' + LineEnding +
    '{' + LineEnding +
    '  vec3 d = direction_eye_to_world_space(vec3(castle_vertex_eye));' + LineEnding +
    '  float c = cos(d3_sky_angle);' + LineEnding +
    '  float s = sin(d3_sky_angle);' + LineEnding +
    '  d = vec3(c * d.x - s * d.z, d.y, s * d.x + c * d.z);' + LineEnding +
    '  fragment_color = vec4(textureCube(d3_sky_cube, d).rgb, 1.0);' + LineEnding +
    '}';

{ A sky material's surface of an area, drawn with its own sky like Doom 3
  (le_hell's areas have two skies): what is behind it is hidden (le_hell's
  lava river showed through a window). The sky scene takes it
  (FSkyScene: not a shadow volume receiver, or the additive passes
  draw it twice). Env CD3_SKY_SURFACES=0 leaves them out. }
function SkySurfaceShape(const MaterialName: String; const Coords: array of TVector3;
  const Indexes: array of Int32): TShapeNode;
var
  Urls: TCastleStringArray6;
  Cube: TComposedCubeMapTextureNode;
  CoordNode: TCoordinateNode;
  Geometry: TIndexedTriangleSetNode;
  Effect: TEffectNode;
  Part: TEffectPartNode;
  Angle: TSFFloat;
  App: TAppearanceNode;
  K: Integer;

  function Face(const I: Integer): TImageTextureNode;
  begin
    Result := MakeTexture(Urls[I]);
    ClampTexture(Result);
  end;

begin
  Result := nil;
  if GetEnvironmentVariable('CD3_SKY_SURFACES') = '0' then
    Exit;
  if SkySurfaceApps = nil then
    SkySurfaceApps := TStringList.Create;
  K := SkySurfaceApps.IndexOf(MaterialName);
  if K >= 0 then
    App := TAppearanceNode(SkySurfaceApps.Objects[K])
  else
  begin
    if not TDoom3Map.SkyboxUrls(MaterialName, Urls) then
      Exit;
    Cube := TComposedCubeMapTextureNode.Create;
    Cube.Right := Face(0);
    Cube.Left := Face(1);
    Cube.Top := Face(2);
    Cube.Bottom := Face(3);
    Cube.Front := Face(4);
    Cube.Back := Face(5);
    App := TAppearanceNode.Create;
    App.Material := TUnlitMaterialNode.Create;
    App.ShadowCaster := False;
    Effect := TEffectNode.Create;
    Effect.Language := slGLSL;
    Effect.SharedUniforms := True;
    Effect.SetShaderLibraries(['castle-shader:/EyeWorldSpace.glsl']);
    Effect.AddCustomField(TSFNode.Create(Effect, True, 'd3_sky_cube', [TAbstractTextureNode], Cube));
    Angle := TSFFloat.Create(Effect, True, 'd3_sky_angle', 0);
    Effect.AddCustomField(Angle);
    if SkySurfaceAngles = nil then
      SkySurfaceAngles := TFPList.Create;
    SkySurfaceAngles.Add(Angle);
    Part := TEffectPartNode.Create;
    Part.ShaderType := stFragment;
    Part.Contents := SkySurfaceCode;
    Effect.SetParts([Part]);
    App.SetEffects([Effect]);
    SkySurfaceApps.AddObject(MaterialName, App);
  end;
  CoordNode := TCoordinateNode.Create;
  CoordNode.SetPoint(Coords);
  Geometry := TIndexedTriangleSetNode.Create;
  Geometry.Coord := CoordNode;
  Geometry.SetIndex(Indexes);
  Geometry.Ccw := False;
  Result := TShapeNode.Create;
  Result.X3DName := SkySurfaceNodeName;
  Result.Geometry := Geometry;
  Result.Appearance := App;
  Result.Collision := scNone;
end;

procedure TDoom3Map.BuildAreaSkyScene(const Area: Integer; const Root: TX3DRootNode);
var
  Group: TGroupNode;
  I: Integer;
  Node: TX3DNode;
begin
  Group := nil;
  I := 0;
  while I < Root.FdChildren.Count do
  begin
    Node := Root.FdChildren[I];
    if (Node is TShapeNode) and (Node.X3DName = SkySurfaceNodeName) then
    begin
      if Group = nil then
        Group := TGroupNode.Create;
      Group.AddChildren(TShapeNode(Node));
      Root.FdChildren.Delete(I);
    end else
      Inc(I);
  end;
  if Group = nil then
    Exit;
  if FSkyRoot = nil then
    FSkyRoot := TX3DRootNode.Create;
  FAreaSkySwitches[Area] := TSwitchNode.Create;
  FAreaSkySwitches[Area].AddChildren(Group);
  FAreaSkySwitches[Area].WhichChoice := 0;
  FSkyRoot.AddChildren(FAreaSkySwitches[Area]);
end;

procedure TDoom3Map.BuildSkyScene;
begin
  if SkySurfaceApps <> nil then
    SkySurfaceApps.Clear;
  if FSkyRoot = nil then
    Exit;
  FSkyScene := TD3Scene.Create(nil);
  FSkyScene.SetTransient;
  FSkyScene.Name := 'SkySurfaces';
  FSkyScene.Load(FSkyRoot, True);
  FSkyScene.Collides := False;
  FSkyScene.Pickable := False;
  FSkyScene.CastShadows := False;
  { the additive shadow passes drew it twice, twice as bright }
  FSkyScene.ReceiveShadowVolumes := False;
  Add(FSkyScene);
end;

class procedure TDoom3Map.SetSkySurfaceAngle(const Angle: Single);
var
  I: Integer;
begin
  if SkySurfaceAngles <> nil then
    for I := 0 to SkySurfaceAngles.Count - 1 do
      if TSFFloat(SkySurfaceAngles[I]).Value <> Angle then
        TSFFloat(SkySurfaceAngles[I]).Send(Angle);
end;

{ A "forceShadows" surface that isn't drawn, Doom 3 winding. }
function ShadowOnlyShape(const Coords: array of TVector3; const Indexes: array of Int32): TShapeNode;
var
  CoordNode: TCoordinateNode;
  Geometry: TIndexedTriangleSetNode;
begin
  CoordNode := TCoordinateNode.Create;
  CoordNode.SetPoint(Coords);
  Geometry := TIndexedTriangleSetNode.Create;
  Geometry.Coord := CoordNode;
  Geometry.SetIndex(Indexes);
  Geometry.Ccw := False;
  Result := TShapeNode.Create;
  Result.Geometry := Geometry;
  Result.Appearance := TAppearanceNode.Create;
  Result.Visible := False;
  Result.Collision := scNone;
end;

{ Does an entity cast shadows: Doom 3's "noshadows" key
  (idGameEdit::ParseSpawnArgsToRenderEntity), the entity's or its def's, and
  a material that casts. }
function EntityCasts(const E: TD3MapEntity; const Materials: array of String): Boolean;
var
  Def: TStringList;
  S: String;
begin
  Result := False;
  if E <> nil then
  begin
    S := E.Value('noshadows');
    if S = '' then
    begin
      Def := Decls.EntityDef(E.ClassName_);
      if Def <> nil then
        S := Def.Values['noshadows'];
    end;
    if StrToIntDef(S, 0) <> 0 then
      Exit;
  end;
  for S in Materials do
    if Decls.Material(S).CastsShadows then
      Exit(True);
end;

{ "deform sprite": every 4 vertexes are a quad, drawn as a camera facing
  billboard of the same size at its center. }
procedure AddSprites(const Surf: TD3ProcSurface; const Group: TAbstractGroupingNode;
  const Parms: TD3EntityParms);
var
  Q, K: Integer;
  Center: TVector3;
  R: Single;
  Transform: TTransformNode;
  Billboard: TBillboardNode;
  Coord: TCoordinateNode;
  TexCoord: TTextureCoordinateNode;
  Quad: TIndexedFaceSetNode;
  Shape: TShapeNode;
begin
  for Q := 0 to Length(Surf.Vertexes) div 4 - 1 do
  begin
    Center := TVector3.Zero;
    for K := 0 to 3 do
      Center := Center + D3ToCge(Surf.Vertexes[Q * 4 + K].Position);
    Center := Center / 4;
    R := PointsDistance(D3ToCge(Surf.Vertexes[Q * 4].Position), Center) * 0.7071;
    Coord := TCoordinateNode.Create;
    Coord.SetPoint([Vector3(-R, -R, 0), Vector3(R, -R, 0), Vector3(R, R, 0), Vector3(-R, R, 0)]);
    TexCoord := TTextureCoordinateNode.Create;
    TexCoord.SetPoint([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]);
    Quad := TIndexedFaceSetNode.Create;
    Quad.Coord := Coord;
    Quad.TexCoord := TexCoord;
    Quad.SetCoordIndex([0, 1, 2, 3]);
    Quad.Solid := False;
    Shape := TShapeNode.Create;
    Shape.Geometry := Quad;
    Shape.Appearance := MaterialAppearance(Surf.Material, Parms);
    Shape.Appearance.ShadowCaster := False;
    { axis (0, 0, 0): local +Z always points at the viewer }
    Billboard := TBillboardNode.Create;
    Billboard.AxisOfRotation := TVector3.Zero;
    Billboard.AddChildren(ConditionalShapeNode(Shape, BaseStageCondition(Decls.Material(Surf.Material)), Parms));
    Transform := TTransformNode.Create;
    Transform.Translation := Center;
    Transform.AddChildren(Billboard);
    Group.AddChildren(Transform);
    Inc(SpriteCount);
  end;
end;

var
  MapParticleDeforms: specialize TObjectList<TD3ParticleDeform>;

function TDoom3Map.ParticleDeforms: specialize TObjectList<TD3ParticleDeform>;
begin
  Result := MapParticleDeforms;
end;

{ A deform particle surface's triangles. }
procedure AddParticleDeform(const Surf: TD3ProcSurface; const M: TD3Material; const Entity: TD3MapEntity);
var
  D: TD3ParticleDeform;
  I: Integer;
begin
  D := TD3ParticleDeform.Create;
  D.Decl := Trim(M.DeformTable);
  if Pos(' ', D.Decl) > 0 then
    D.Decl := Copy(D.Decl, 1, Pos(' ', D.Decl) - 1);
  D.PerTriangle := M.Deform = 'particle2';
  if Entity <> nil then
    D.EntityName := Entity.Name;
  SetLength(D.Points, Length(Surf.Indexes));
  for I := 0 to High(Surf.Indexes) do
    D.Points[I] := Surf.Vertexes[Surf.Indexes[I]].Position;
  MapParticleDeforms.Add(D);
end;

{ A static model's deform particle surfaces (counter-clockwise triangles),
  the entity's model space. }
procedure AddStaticParticleDeforms(const Model: TD3StaticModel; const SkinName: String; const E: TD3MapEntity);
var
  S: TD3StaticSurface;
  M: TD3Material;
  MaterialName: String;
  SkinDecl: TD3Skin;
  D: TD3ParticleDeform;
  I: Integer;
begin
  SkinDecl := nil;
  if SkinName <> '' then
    SkinDecl := Decls.Skin(SkinName);
  for S in Model.Surfaces do
  begin
    MaterialName := S.Material;
    if SkinDecl <> nil then
      MaterialName := SkinDecl.Remap(MaterialName);
    M := Decls.Material(MaterialName);
    if not ((M.Deform = 'particle') or (M.Deform = 'particle2')) or (M.DeformTable = '') then
      Continue;
    D := TD3ParticleDeform.Create;
    D.Decl := Trim(M.DeformTable);
    if Pos(' ', D.Decl) > 0 then
      D.Decl := Copy(D.Decl, 1, Pos(' ', D.Decl) - 1);
    D.EntityName := E.Name;
    D.PerTriangle := M.Deform = 'particle2';
    SetLength(D.Points, (Length(S.Indexes) div 3) * 3);
    for I := 0 to High(D.Points) do
      { counter-clockwise here: the last two swapped }
      case I mod 3 of
        0: D.Points[I] := S.Positions[S.Indexes[I]];
        1: D.Points[I] := S.Positions[S.Indexes[I + 1]];
        else D.Points[I] := S.Positions[S.Indexes[I - 1]];
      end;
    MapParticleDeforms.Add(D);
  end;
end;

var
  { remoteRenderMap viewpoints waiting for their camera entity's place:
    the camera's name, the viewpoint as its object }
  PendingRemoteViews: TStringList;

procedure TDoom3Map.AimRemoteView(const RV: TD3RemoteView; const Cam: TD3MapEntity);
begin
  AimRemoteView(RV, Cam, Cam.Rotation, -1);
end;

procedure TDoom3Map.AimRemoteView(const RV: TD3RemoteView; const Cam: TD3MapEntity;
  const Rot: TMatrix3; const FovY: Single);
var
  Axis: Integer;
  CamFwd, CamUp, Org: TVector3;
  Fov: Single;
begin
  { the camera looks along its axis 0 (func_securitycamera: its
    modelAxis, flipAxis), axis 2 up; its viewOffset forward; Doom 3's fov
    is horizontal }
  RV.CameraName := Cam.Name;
  Axis := EnsureRange(Cam.IntValue('modelaxis', 0), 0, 2);
  CamFwd := Vector3(Rot.Data[Axis, 0], Rot.Data[Axis, 1], Rot.Data[Axis, 2]);
  if Cam.BoolValue('flipaxis') then
    CamFwd := -CamFwd;
  CamUp := Vector3(Rot.Data[2, 0], Rot.Data[2, 1], Rot.Data[2, 2]);
  if Axis = 2 then
    CamUp := Vector3(Rot.Data[0, 0], Rot.Data[0, 1], Rot.Data[0, 2]);
  Org := Cam.Origin + CamFwd * ParseVector3(Cam.Value('viewoffset'), TVector3.Zero).X;
  Fov := DegToRad(EnsureRange(Cam.FloatValue('fov', 90), 10, 170));
  RV.Position := D3ToCge(Org);
  RV.Direction := D3ToCge(CamFwd);
  RV.Up := D3ToCge(CamUp);
  RV.FieldOfView := 2 * ArcTan(Tan(Fov / 2) * RV.Height / Max(1, RV.Width));
  if FovY > 0 then
    RV.FieldOfView := DegToRad(EnsureRange(FovY, 10, 170));
end;

procedure TDoom3Map.PlaceRemoteViews;
var
  I: Integer;
  Cam: TD3MapEntity;
  VP: TViewpointNode;
  RV: TD3RemoteView;
  Image: String;
begin
  FRemoteViews.Clear;
  for I := 0 to PendingRemoteViews.Count - 1 do
  begin
    { "camera|image|width|height", the viewpoint (visible stages) }
    VP := TViewpointNode(PendingRemoteViews.Objects[I]);
    Cam := FMapFile.FindByName(PendingRemoteViews.Names[I]);
    if Cam = nil then
    begin
      WritelnWarning('Doom3Level', 'Remote view: no camera "%s"', [PendingRemoteViews.Names[I]]);
      Continue;
    end;
    { the camera looks along its axis 0 (func_securitycamera: its
      modelAxis, flipAxis), axis 2 up; its viewOffset forward; Doom 3's fov
      is horizontal }
    Image := PendingRemoteViews.ValueFromIndex[I];
    RV := TD3RemoteView.Create;
    RV.Image := Copy(Image, 1, Pos('|', Image + '|') - 1);
    System.Delete(Image, 1, Pos('|', Image + '|'));
    RV.Width := StrToIntDef(Copy(Image, 1, Pos('|', Image + '|') - 1), 256);
    System.Delete(Image, 1, Pos('|', Image + '|'));
    RV.Height := StrToIntDef(Copy(Image, 1, Pos('|', Image + '|') - 1), 128);
    System.Delete(Image, 1, Pos('|', Image + '|'));
    RV.Owner := FMapFile.FindByName(Image);
    AimRemoteView(RV, Cam);
    FRemoteViews.Add(RV);
    if VP <> nil then
    begin
      VP.Position := RV.Position;
      VP.Orientation := OrientationFromDirectionUp(RV.Direction, RV.Up);
      VP.FieldOfView := RV.FieldOfView;
    end;
  end;
  if FRemoteViews.Count > 0 then
    WritelnLog('Doom3Level', 'Remote views: %d monitors', [FRemoteViews.Count]);
  PendingRemoteViews.Clear;
end;

class procedure TDoom3Map.BuildProcModel(const Model: TD3ProcModel;
  const SolidGroup, NonSolidGroup: TAbstractGroupingNode;
  const Entity: TD3MapEntity);
begin
  BuildProcModel(Model, SolidGroup, NonSolidGroup, Entity, nil);
end;

class procedure TDoom3Map.BuildProcModel(const Model: TD3ProcModel;
  const SolidGroup, NonSolidGroup: TAbstractGroupingNode;
  const Entity: TD3MapEntity; const Parms: TD3EntityParms);
var
  Surf: TD3ProcSurface;
  M: TD3Material;
  Coords, Normals: array of TVector3;
  UVs: array of TVector2;
  Indexes: array of Int32;
  I, J: Integer;
  Group: TAbstractGroupingNode;
  GuiUrl: String;
  App: TAppearanceNode;
  Kind: TD3SpecialShape;
  XrayMerged: Boolean;
  Shape: TShapeNode;
  Corners: TD3Vector3Array;
  FlareNormal: TVector3;
  RemoteView: TViewpointNode;
  Tube: Boolean;
  Islands: TD3EyeIslands;
  EyeIndexes: TInt32List;

  { The surface's shape with an appearance; "deform tube" shapes are
    registered to follow the view. Overlay: the stage drawn (-1 the base,
    the overlay's number, -2 others), for its "vertexColor". }
  function SurfaceShape(const App: TAppearanceNode; const Overlay: Integer): TShapeNode;
  var
    Inverse: Boolean;
  begin
    Result := ProcShape(Coords, Normals, UVs, Indexes, not M.TwoSided and not Tube, App);
    if ((Overlay >= -1) or (Overlay = LayerTwoOverlay)) and
       (Length(Surf.Colors) = Length(Surf.Vertexes)) and
       StageUsesVertexColors(M, Overlay, Inverse) then
    begin
      (Result.Geometry as TIndexedTriangleSetNode).Color := VertexColorNode(Surf.Colors, Inverse);
      AddVertexColorSpecular(App);
    end;
    if Tube then
      RegisterTubeSurface(TCoordinateNode((Result.Geometry as TIndexedTriangleSetNode).Coord),
        Coords, Indexes);
  end;

begin
  for Surf in Model.Surfaces do
  begin
    if (Length(Surf.Indexes) < 3) or (Length(Surf.Vertexes) = 0) then
      Continue;
    M := Decls.Material(Surf.Material);
    if SpectrumUnlit(M) then
    begin
      Inc(SpectrumSurfacesSkipped);
      Continue;
    end;
    GuiUrl := '';
    if M.GuiSurf <> '' then
    begin
      { a GUI screen: the entity's gui key (guisurf entity) or a path }
      if Entity <> nil then
        GuiUrl := GuiSurfaceUrl(M.GuiSurf, Entity.Pairs)
      else
        GuiUrl := GuiSurfaceUrl(M.GuiSurf, nil);
    end;
    { deform particle / particle2: particles from its triangles, and the
      surface drawn too (R_ParticleDeform adds draw surfaces, it keeps the
      surface's own) }
    if ((M.Deform = 'particle') or (M.Deform = 'particle2')) and (M.DeformTable <> '') then
    begin
      AddParticleDeform(Surf, M, Entity);
      if not D3DrawParticleDeformSurfaces then
        Continue;
    end;
    { a remoteRenderMap stage renders its camera (the entity's
      cameraTarget) into its image, which GUIs show (security monitors);
      the stage itself is often invisible (rgba 0) }
    if (M.RemoteWidth > 0) and (Entity <> nil) and (Entity.Value('cameratarget') <> '') and
       M.IsInvisible then
      PendingRemoteViews.AddObject(Entity.Value('cameratarget') + '=' + M.RemoteImage + '|' +
        IntToStr(M.RemoteWidth) + '|' + IntToStr(M.RemoteHeight) + '|' + Entity.Name, nil);
    { only surfaces the sky's material doesn't draw otherwise (hell's door
      has a sky stage over its own) }
    if (M.SkyCubeMap <> '') and M.IsInvisible and (GuiUrl = '') and not M.DrawAsGlass and
       (SolidGroup <> nil) and (Entity = nil) then
    begin
      SetLength(Coords, Length(Surf.Vertexes));
      for I := 0 to High(Surf.Vertexes) do
        Coords[I] := D3ToCge(Surf.Vertexes[I].Position);
      Shape := SkySurfaceShape(Surf.Material, Coords, Surf.Indexes);
      if Shape <> nil then
        SolidGroup.AddChildren(Shape);
      Continue;
    end;
    if M.IsInvisible and (GuiUrl = '') and not M.DrawAsGlass then
    begin
      { textures/common/shadow: nothing to draw, but an entity's casts }
      if M.ForceShadows and (Entity <> nil) and (NonSolidGroup <> nil) then
      begin
        SetLength(Coords, Length(Surf.Vertexes));
        for I := 0 to High(Surf.Vertexes) do
          Coords[I] := D3ToCge(Surf.Vertexes[I].Position);
        NonSolidGroup.AddChildren(ShadowOnlyShape(Coords, Surf.Indexes));
      end;
      Continue;
    end;
    if M.NonSolid or M.Translucent or M.DrawAsGlass or (M.Deform = 'sprite') or
       (M.Deform = 'flare') or (M.StageImage <> '') and (M.DiffuseImage = '') then
      Group := NonSolidGroup
    else
      Group := SolidGroup;
    if Group = nil then
      Continue;
    if M.Deform = 'sprite' then
    begin
      AddSprites(Surf, Group, Parms);
      Continue;
    end;
    { a lamp's flare; Doom 3 draws none when the surface isn't one quad }
    if M.Deform = 'flare' then
    begin
      SetLength(Coords, Length(Surf.Vertexes));
      for I := 0 to High(Surf.Vertexes) do
        Coords[I] := D3ToCge(Surf.Vertexes[I].Position);
      if D3QuadWinding(Coords, Surf.Indexes, Corners, FlareNormal) then
      begin
        Group.AddChildren(ConditionalShapeNode(FlareShapeNode(Corners, FlareNormal, Surf.Material, Parms),
          BaseStageCondition(M), Parms));
        Inc(FlareCount);
      end;
      Continue;
    end;
    SetLength(Coords, Length(Surf.Vertexes));
    SetLength(Normals, Length(Surf.Vertexes));
    SetLength(UVs, Length(Surf.Vertexes));
    for I := 0 to High(Surf.Vertexes) do
    begin
      Coords[I] := D3ToCge(Surf.Vertexes[I].Position);
      Normals[I] := D3ToCge(Surf.Vertexes[I].Normal);
      { CGE images are bottom-to-top, Doom 3 t goes down the image }
      UVs[I] := Vector2(Surf.Vertexes[I].ST.X, 1 - Surf.Vertexes[I].ST.Y);
    end;
    Indexes := Surf.Indexes;
    { "deform tube": the quads turn to face the view (two sided, like
      Doom 3 wants their materials); "deform eyeball": the eye triangles
      with the projected texture coordinates, the origin and focus
      triangles dropped }
    Tube := M.Deform = 'tube';
    if (M.Deform = 'eyeball') and EyeballIslands(Surf.Indexes, Length(Coords), Islands, Surf.Material) then
    begin
      EyeIndexes := EyeballIndexes(Islands, Surf.Indexes);
      try
        SetLength(Indexes, EyeIndexes.Count);
        for I := 0 to EyeIndexes.Count - 1 do
          Indexes[I] := EyeIndexes[I];
      finally
        EyeIndexes.Free;
      end;
      EyeballTexCoords(Islands, Coords, UVs);
      Inc(EyeballSurfaceCount);
    end;
    Kind := ssNone;
    if GuiUrl <> '' then
      App := GuiAppearance(GuiUrl)
    else
    if M.PortalSky and BuildingPortalSkyMap then
      App := PortalSkyAppearance
    else
    if M.DrawAsGlass then
    begin
      App := GlassAppearance(Surf.Material, Kind, Parms);
      Inc(GlassCount);
      if Kind = ssHaze then
        Inc(HazeCount)
      else
      if Kind in [ssReflection, ssBumpyReflection] then
        Inc(ReflectionCount);
    end
    else
    begin
      App := MaterialAppearance(Surf.Material, Parms);
      if (Length(M.BurnStages) > 0) and (Parms <> nil) then
        BurnSurface(App, M, Parms, False);
    end;
    Shape := SurfaceShape(App, -1);
    SetupSpecialShape(Shape, Kind);
    if (GuiUrl = '') and not M.DrawAsGlass then
      Group.AddChildren(ConditionalShapeNode(Shape, BaseStageCondition(M), Parms))
    else
      Group.AddChildren(Shape);
    { the second interaction set, blended by the vertex colors }
    if (GuiUrl = '') and not M.DrawAsGlass and (M.Diffuse2Image <> '') and
       (Length(Surf.Colors) = Length(Surf.Vertexes)) then
    begin
      Shape := SurfaceShape(Layer2Appearance(Surf.Material, Parms), LayerTwoOverlay);
      Group.AddChildren(ConditionalShapeNode(Shape, BaseStageCondition(M), Parms));
    end;

    { more stages: the same triangles, with a "lequal" depth test
      (OverlayAppearance) }
    if (GuiUrl = '') and not M.DrawAsGlass then
      for J := 0 to M.OverlayCount - 1 do
      begin
        { a stage of the x-ray view ("map _scratch2"); the ones after it
          with the same blend are drawn by its shape }
        if XrayOverlayStage(M, J, XrayMerged) then
        begin
          if XrayMerged then
            Continue;
          Shape := SurfaceShape(OverlayAppearance(Surf.Material, J, Parms), J);
          SetupSpecialShape(Shape, ssXray);
          NonSolidGroup.AddChildren(Shape);
          Inc(OverlayShapeCount);
          Continue;
        end;
        App := OverlayAppearance(Surf.Material, J, Parms);
        Shape := SurfaceShape(App, J);
        if (Parms <> nil) and BurnEdgeOverlay(M, J) then
        begin
          { its threshold hides it when its stages are off }
          BurnSurface(App, M, Parms, True);
          Group.AddChildren(Shape);
        end else
          Group.AddChildren(ConditionalShapeNode(Shape, OverlayStageCondition(M, J), Parms));
        Inc(OverlayShapeCount);
      end;

    { a heat haze stage over a lit or plain surface (the glass case is
      above): the screen behind, distorted, on the same triangles }
    if (GuiUrl = '') and not M.DrawAsGlass and (M.HazeNormalMap <> '') then
    begin
      App := HazeOverlayAppearance(Surf.Material);
      if App <> nil then
      begin
        Shape := SurfaceShape(App, -2);
        SetupSpecialShape(Shape, ssHaze);
        NonSolidGroup.AddChildren(Shape);
        Inc(HazeCount);
      end;
    end;

    { a cube map reflection stage over a lit or plain surface (perturbed
      by the bump map when the material has one), also over heat haze glass
      (glass2, the breakable panes) }
    if (GuiUrl = '') and (M.ReflectCubeMap <> '') and
       ((not M.DrawAsGlass) or (M.HazeNormalMap <> '')) then
    begin
      App := ReflectionAppearance(Surf.Material, Parms);
      if App <> nil then
      begin
        Shape := SurfaceShape(App, -2);
        SetupSpecialShape(Shape, ReflectionKind(M));
        Group.AddChildren(Shape);
        Inc(ReflectionCount);
      end;
    end;

    { a security monitor (remoteRenderMap): the view from the entity's
      cameraTarget, placed when the map has loaded (PlaceRemoteViews) }
    if (GuiUrl = '') and (M.RemoteWidth > 0) and (Entity <> nil) and (Entity.Value('cameratarget') <> '') then
    begin
      App := RemoteAppearance(Surf.Material, RemoteView);
      if App <> nil then
      begin
        Shape := SurfaceShape(App, -2);
        Group.AddChildren(Shape);
        PendingRemoteViews.AddObject(Entity.Value('cameratarget') + '=' + M.RemoteImage + '|' +
          IntToStr(M.RemoteWidth) + '|' + IntToStr(M.RemoteHeight) + '|' + Entity.Name, RemoteView);
      end;
    end;

    { a mirror stage over a lit or plain surface }
    if (GuiUrl = '') and not M.DrawAsGlass and M.HasMirror then
    begin
      App := MirrorAppearance(Surf.Material);
      if App <> nil then
      begin
        Shape := SurfaceShape(App, -2);
        SetupSpecialShape(Shape, ssMirror);
        Group.AddChildren(Shape);
      end;
    end;
  end;
end;

{ Rotate a Doom 3 vector by an entity rotation (rows: the rotated axes). }
function RotateD3(const M: TMatrix3; const V: TVector3): TVector3;
begin
  Result := Vector3(
    V.X * M.Data[0, 0] + V.Y * M.Data[1, 0] + V.Z * M.Data[2, 0],
    V.X * M.Data[0, 1] + V.Y * M.Data[1, 1] + V.Z * M.Data[2, 1],
    V.X * M.Data[0, 2] + V.Y * M.Data[1, 2] + V.Z * M.Data[2, 2]);
end;

const
  { how far away a parallel light shines from (Doom 3's 100000) }
  ParallelLightDistance = 100000;

{ Bounding box of a light volume in Doom 3 coordinates: the rotated
  light_radius box around the origin, or the pyramid of a
  projected light (origin, target +- right +- up). }
procedure LightVolumeBox(const Origin: TVector3; const Rot: TMatrix3; const Projected: Boolean;
  const LightRadius, Target, Up, Right: TVector3; out BoxMin, BoxMax: TVector3);
var
  Corners: array [0..4] of TVector3;
  Half, C: TVector3;
  I, J: Integer;
begin
  if Projected then
  begin
    Corners[0] := Origin;
    for I := 0 to 3 do
      Corners[I + 1] := Origin + RotateD3(Rot,
        Target + Right * (2 * (I and 1) - 1) + Up * (2 * ((I shr 1) and 1) - 1));
    BoxMin := Corners[0];
    BoxMax := Corners[0];
    for I := 1 to 4 do
      for J := 0 to 2 do
      begin
        BoxMin.Data[J] := Min(BoxMin.Data[J], Corners[I].Data[J]);
        BoxMax.Data[J] := Max(BoxMax.Data[J], Corners[I].Data[J]);
      end;
  end else
  begin
    { Doom 3's light volume is the box of light_radius around the origin;
      light_center only moves the point the light shines from (the
      shading's direction and the shadows), not the box. With the box
      moved by it, surfaces in the part it left got no light (admin's
      walls by tim_light_3447) and the light's areas were wrong. }
    C := Origin;
    for J := 0 to 2 do
      Half.Data[J] :=
        Abs(Rot.Data[0, J]) * LightRadius.X +
        Abs(Rot.Data[1, J]) * LightRadius.Y +
        Abs(Rot.Data[2, J]) * LightRadius.Z;
    BoxMin := C - Half;
    BoxMax := C + Half;
  end;
end;

procedure TDoom3Map.BuildLights(const Root: TX3DRootNode);
var
  E: TD3MapEntity;
  LightRadius, LightCenter, LightColor, TargetVec, UpVec, RightVec, LightDir, LOrigin: TVector3;
  Rot: TMatrix3;
  R, Reach: Single;
  Parallel: Boolean;
  ParallelLights: Integer;
  Point: TPointLightNode;
  Spot: TSpotLightNode;
  Node: TAbstractPunctualLightNode;
  Shader: TD3Material;
  N, I: Integer;
  Projected: Boolean;
  LightMatrix: TMatrix4;
  ProjectionImage, FalloffImage: String;
  Profile: TD3LightProfile;
  Shape: TD3LightShape;
  SharedCount, NoSpecularCount, TileCount, FalloffCount, TexCount, TexAnimatedCount: Integer;
  Stage2Count, MoreStagesCount, J: Integer;
begin
  N := 0;
  ParallelLights := 0;
  { the lights' shared effects (all lights are in LightScene) }
  FillChar(FSharedLightEffects, SizeOf(FSharedLightEffects), 0);
  { their projection images in one texture, when this CGE can }
  LightAtlasClear;
  for E in FMapFile.Entities do
  begin
    if not SameText(E.ClassName_, 'light') then
      Continue;
    Shader := nil;
    if E.Value('texture') <> '' then
      Shader := Decls.Material(E.Value('texture'));
    if (Shader <> nil) and (Shader.IsFogLight or Shader.IsBlendLight) then
      Continue;
    { a light of a "spectrum" lights only that spectrum's surfaces (the
      x-ray skeletons, which the x-ray view draws unlit): nothing here }
    if (Shader <> nil) and (Shader.Spectrum <> 0) then
    begin
      Inc(FSpectrumLights);
      SetLength(FSpectrumLightPlaces, FSpectrumLights);
      SetLength(FSpectrumLightRadii, FSpectrumLights);
      SetLength(FSpectrumLightColors, FSpectrumLights);
      Rot := E.LightRotation;
      FSpectrumLightPlaces[FSpectrumLights - 1] := D3ToCge(E.LightOrigin) +
        D3RotateCge(Rot, D3ToCge(E.VectorValue('light_center', TVector3.Zero)));
      LightRadius := E.VectorValue('light_radius', Vector3(300, 300, 300));
      FSpectrumLightRadii[FSpectrumLights - 1] := Max(LightRadius.X, Max(LightRadius.Y, LightRadius.Z));
      FSpectrumLightColors[FSpectrumLights - 1] := E.VectorValue('_color', Vector3(1, 1, 1));
      Continue;
    end;
    LightColor := E.VectorValue('_color', Vector3(1, 1, 1));
    LOrigin := E.LightOrigin;
    Rot := E.LightRotation;
    Projected := E.HasKey('light_target');
    { Doom 3's default light shaders, when the game data has them }
    if (Shader = nil) and Projected and Decls.HasDecl(dtMaterial, 'lights/defaultprojectedlight') then
      Shader := Decls.Material('lights/defaultprojectedlight');
    if (Shader = nil) and not Projected and Decls.HasDecl(dtMaterial, 'lights/defaultpointlight') then
      Shader := Decls.Material('lights/defaultpointlight');
    LightCenter := E.VectorValue('light_center', TVector3.Zero);
    Parallel := (not Projected) and E.BoolValue('parallel');
    Reach := 1;
    if Projected then
    begin
      TargetVec := E.VectorValue('light_target', Vector3(0, 0, -256));
      UpVec := E.VectorValue('light_up', Vector3(0, 0, 0));
      RightVec := E.VectorValue('light_right', Vector3(0, 0, 0));
      R := TargetVec.Length + Max(UpVec.Length, RightVec.Length);
      { the frustum goes on to light_end, also past light_target (mars_city1's
        ship lights: 2.6 times as far) }
      if E.HasKey('light_end') and not TargetVec.IsZero then
        Reach := EnsureRange(TVector3.DotProduct(E.VectorValue('light_end', TargetVec), TargetVec) /
          TargetVec.LengthSqr, 1, 100);
    end else
    begin
      LightRadius := E.VectorValue('light_radius', Vector3(0, 0, 0));
      if LightRadius.IsZero then
      begin
        R := E.FloatValue('light', 300);
        LightRadius := Vector3(R, R, R);
      end;
      R := Max(LightRadius.X, Max(LightRadius.Y, LightRadius.Z));
    end;

    if Projected then
      LightMatrix := ProjectedLightMatrix(LOrigin, Rot, TargetVec, UpVec, RightVec,
        E.VectorValue('light_start', TVector3.Zero), E.VectorValue('light_end', TargetVec),
        E.HasKey('light_start') or E.HasKey('light_end'))
    else
      LightMatrix := PointLightMatrix(LOrigin, Rot, LightRadius);
    ProjectionImage := '';
    FalloffImage := '';
    if Shader <> nil then
    begin
      ProjectionImage := Shader.StageImage;
      FalloffImage := Shader.LightFalloffImage;
    end;
    { R_DeriveLightData: without its own, the falloff of the default
      shader of the light's kind }
    if FalloffImage = '' then
      if Projected and Decls.HasDecl(dtMaterial, 'lights/defaultprojectedlight') then
        FalloffImage := Decls.Material('lights/defaultprojectedlight').LightFalloffImage
      else
      if (not Projected) and Decls.HasDecl(dtMaterial, 'lights/defaultpointlight') then
        FalloffImage := Decls.Material('lights/defaultpointlight').LightFalloffImage;
    Profile := LightProfile(ProjectionImage, FalloffImage, Projected);
    LightAtlasAdd(ProjectionImage);
    LightAtlasAdd(FalloffImage);
    if (Shader <> nil) and Shader.Defined then
      for J := 1 to Shader.LightStageCount - 1 do
        LightAtlasAdd(Shader.LightStageImage(J));

    if LightVolumes then
    begin
      { Doom 3's light volume as a shader effect (Doom3LightEffects): a
        point light without attenuation; its radius only bounds which
        shapes CGE gives the light to (the box's corner / the frustum) }
      Point := TPointLightNode.Create;
      Point.Attenuation := Vector3(1, 0, 0);
      if Projected then
      begin
        Point.Location := D3ToCge(LOrigin);
        Point.Radius := R * 1.2 * Reach;
      end else
      if Parallel then
      begin
        { R_DeriveLightData: a parallel light (outdoor light: monorail,
          alphalabs2, the hell maps) shines from very far away in the
          direction of light_center (not turned by the light's rotation),
          straight down without one }
        Inc(ParallelLights);
        LightDir := LightCenter;
        if LightDir.IsZero then
          LightDir := Vector3(0, 0, 1);
        Point.Location := D3ToCge(LOrigin + LightDir.Normalize * ParallelLightDistance);
        Point.Radius := ParallelLightDistance + LightRadius.Length + 1;
      end else
      begin
        Point.Location := D3ToCge(LOrigin) + D3RotateCge(Rot, D3ToCge(LightCenter));
        Point.Radius := LightRadius.Length + LightCenter.Length + 1;
      end;
      SetLightVolume(Point, FSharedLightEffects, N, LightMatrix, Profile,
        LightKeyNoSpecular(E), True);
      Node := Point;
    end else
    if Projected then
    begin
      { a spot light along light_target }
      Spot := TSpotLightNode.Create;
      Spot.Location := D3ToCge(LOrigin);
      LightDir := D3RotateCge(Rot, D3ToCge(TargetVec));
      if LightDir.IsZero then
        LightDir := Vector3(0, -1, 0);
      Spot.Direction := LightDir.Normalize;
      Spot.CutOffAngle := Min(Pi / 2 - 0.01,
        ArcTan2(Max(UpVec.Length, RightVec.Length), Max(1, TargetVec.Length)) * 1.2);
      Spot.BeamWidth := Spot.CutOffAngle * 0.7;
      { fading to zero at the end of the frustum (CGE's radiusFalloff) }
      Spot.Radius := Max(1, TargetVec.Length * 1.2);
      Spot.RadiusFalloff := True;
      Spot.Attenuation := Vector3(1, 0, 2 / Sqr(Spot.Radius));
      Node := Spot;
    end else
    begin
      Point := TPointLightNode.Create;
      Point.Location := D3ToCge(LOrigin) + D3RotateCge(Rot, D3ToCge(LightCenter));
      { spheres fading to zero at the box's size (CGE's radiusFalloff):
        0.59 of the center's light at half of it, like Doom 3's round falloff }
      Point.Radius := Max(1, R);
      Point.RadiusFalloff := True;
      Point.Attenuation := Vector3(1, 0, 2 / Sqr(Point.Radius));
      Node := Point;
    end;
    Node.Global := True;
    Node.Shadows := False;
    if (Shader <> nil) and Shader.IsAmbientLight then
    begin
      Node.Intensity := 0;
      Node.AmbientIntensity := DataLightScale;
    end else
    begin
      Node.Intensity := LightIntensity;
      Node.AmbientIntensity := 0;
    end;
    Node.IsOn := not E.BoolValue('start_off');
    Root.AddChildren(Node);
    SetLength(FLights, N + 1);
    FLights[N].Entity := E;
    FLights[N].Fog := -1;
    FLightByName.TryAdd(LowerCase(E.Name), N);
    FLights[N].Node := Node;
    FLights[N].BaseColor := LightColor;
    FLights[N].Radius := R;
    FLights[N].StartOn := Node.IsOn;
    FLights[N].Levels := Max(1, E.IntValue('levels', 1));
    FLights[N].Level := Ord(Node.IsOn) * FLights[N].Levels;
    if Node is TPointLightNode then
      FLights[N].Location := TPointLightNode(Node).Location
    else
      FLights[N].Location := TSpotLightNode(Node).Location;
    FLights[N].Areas := nil;
    LightVolumeBox(LOrigin, Rot, Projected, LightRadius, TargetVec * Reach, UpVec * Reach, RightVec * Reach,
      FLights[N].VolumeMin, FLights[N].VolumeMax);
    { a light volume lights nothing outside its box: shapes the box misses
      don't get the light (CGE change AC), the radius's sphere reaches far
      past a flat or long box (caverns1: shapes had up to 64 lights) }
    if LightVolumes and (Node is TAbstractPositionalLightNode) then
      TAbstractPositionalLightNode(Node).InternalVolumeBox := D3BoxToCge(FLights[N].VolumeMin, FLights[N].VolumeMax);
    { shader parameters: _color, shaderParm0..11 }
    FLights[N].Parms := DefaultExprContext;
    FLights[N].Fade := 1;
    FLights[N].Parms.Parms[0] := LightColor.X;
    FLights[N].Parms.Parms[1] := LightColor.Y;
    FLights[N].Parms.Parms[2] := LightColor.Z;
    for I := 0 to 11 do
      if E.HasKey('shaderParm' + IntToStr(I)) then
        FLights[N].Parms.Parms[I] := E.FloatValue('shaderParm' + IntToStr(I));
    { an undeclared light shader behaves like the default "colored" one }
    if (Shader <> nil) and not Shader.Defined then
      Shader := nil;
    FLights[N].Shader := Shader;
    FLights[N].Matrix := LightMatrix;
    FLights[N].Projected := Projected;
    FLights[N].Profile := Profile;
    FLights[N].Tint := ProjectionTint(ProjectionImage);
    FLights[N].NoShadows := E.BoolValue('noshadows') or
      ((Shader <> nil) and Shader.NoShadows);
    FLights[N].NoSpecular := LightKeyNoSpecular(E);
    FLights[N].ProjectionImage := ProjectionImage;
    FLights[N].Tile := TVector4.Zero;
    FLights[N].FalloffImage := FalloffImage;
    FLights[N].FalloffTile := TVector4.Zero;
    FLights[N].Tile2 := TVector4.Zero;
    SetLength(FLights[N].StageTiles, 0);
    SetLightStages(N);
    ApplyLightColor(N, LightShaderColor(N));
    Inc(N);
  end;
  { the atlas, then each light's tile: its image's colors instead of the
    profile and the tint }
  { the flashlight's image too (TViewPlay.UpdateFlashlight) }
  if D3Fs.FileExists('lights/flashlight5.tga') then
    LightAtlasAdd('lights/flashlight5');
  AddDynamicLightImages;
  LightAtlasBuild;
  if LightAtlasOn then
  begin
    TileCount := 0;
    FalloffCount := 0;
    TexCount := 0;
    TexAnimatedCount := 0;
    Stage2Count := 0;
    MoreStagesCount := 0;
    for I := 0 to N - 1 do
    begin
      SetLightStageTiles(I);
      FLights[I].FalloffTile := LightAtlasTile(FLights[I].FalloffImage);
      if (FLights[I].Shader <> nil) and (FLights[I].Shader.LightStageCount > 1) then
      begin
        if FLights[I].Shader.LightStageCount = 2 then
        begin
          Inc(Stage2Count);
          if Stage2Count <= 3 then
            WritelnLog('Doom3Level', 'Light with two stages: %s (%s)',
              [FLights[I].Entity.Name, FLights[I].Shader.Name]);
        end else
        begin
          Inc(MoreStagesCount);
          if MoreStagesCount <= 3 then
            WritelnLog('Doom3Level', 'Light with %d stages: %s (%s; the first two that are on drawn, now %d and %d)',
              [FLights[I].Shader.LightStageCount, FLights[I].Entity.Name, FLights[I].Shader.Name,
               FLights[I].Slot1, FLights[I].Slot2]);
        end;
      end;
      if FLights[I].Tile.Z > 0 then
      begin
        Inc(TileCount);
        if (FLights[I].Shader <> nil) and (Length(FLights[I].Shader.StageTexOps) > 0) then
        begin
          Inc(TexCount);
          if FLights[I].TexAnimated then
          begin
            Inc(TexAnimatedCount);
            if TexAnimatedCount <= 5 then
              WritelnLog('Doom3Level', 'Light image animated: %s (%s)',
                [FLights[I].Entity.Name, FLights[I].Shader.Name]);
          end;
        end;
      end;
      if FLights[I].FalloffTile.Z > 0 then
        Inc(FalloffCount);
    end;
    SetLightImages(True);
    WritelnLog('Doom3Level', 'Light images: %d images in a %d x %d atlas (tiles %d), %d of %d lights use them (%d falloff images; %d with a texture matrix, %d animated; %d with two stages, %d with more: the first two that are on drawn), %d images missing',
      [LightAtlasCount, LightAtlasWidth, LightAtlasHeight, LightAtlasTileSize, TileCount, N,
       FalloffCount, TexCount, TexAnimatedCount, Stage2Count, MoreStagesCount, LightAtlasMissing]);
  end else
  if LightVolumes and not LightImagesAvailable then
    WritelnLog('Doom3Level', 'Light images: measured profiles (not supported by this CGE)')
  else
  if LightVolumes then
    WritelnLog('Doom3Level', 'Light images: measured profiles (r_lightImages 0)');
  SharedCount := 0;
  for Shape := Low(Shape) to High(Shape) do
    for Projected := False to True do
      if FSharedLightEffects[Shape, Projected] <> nil then
        Inc(SharedCount);
  NoSpecularCount := 0;
  for I := 0 to N - 1 do
    if FLights[I].NoSpecular then
      Inc(NoSpecularCount);
  { the menu's specular switch, set before this map }
  if FSkipSpecular then
    SetSkipSpecular(True);
  if NoSpecularCount > 0 then
  begin
    if LightVolumes and LightSpecularScaleAvailable then
      WritelnLog('Doom3Level', 'Lights without highlights ("nospecular"): %d', [NoSpecularCount])
    else
      WritelnLog('Doom3Level', 'Lights without highlights ("nospecular"): %d, not supported by this CGE or without light volumes',
        [NoSpecularCount]);
  end;
  if ParallelLights > 0 then
    WritelnLog('Doom3Level', 'Parallel lights (shining from far away): %d', [ParallelLights]);
  if FSpectrumLights > 0 then
    WritelnLog('Doom3Level', 'Lights of a spectrum (only for surfaces of that spectrum; left out): %d', [FSpectrumLights]);
  if SharedCount > 0 then
    WritelnLog('Doom3Level', 'Light volumes: %d lights share %d effects (per-light uniforms)', [N, SharedCount])
  else
  if LightVolumes then
    WritelnLog('Doom3Level', 'Light volumes: %d lights, an effect each', [N]);

  { the fog lights: lights to the game (FindLight, SetLightOn,
    SetLightParm...), drawn by the fog effects }
  for I := 0 to High(FFogEntities) do
  begin
    E := FFogEntities[I];
    if FFogLightRoot = nil then
      FFogLightRoot := TX3DRootNode.Create;
    Point := TPointLightNode.Create;
    Point.Location := D3ToCge(E.LightOrigin);
    Point.Global := False;
    Point.Shadows := False;
    Point.IsOn := not E.BoolValue('start_off');
    FFogLightRoot.AddChildren(Point);
    SetLength(FLights, N + 1);
    FLights[N] := Default(TD3LightInfo);
    FLights[N].Fog := I;
    FLights[N].Entity := E;
    FLightByName.TryAdd(LowerCase(E.Name), N);
    FLights[N].Node := Point;
    FLights[N].Location := Point.Location;
    FLights[N].StartOn := Point.IsOn;
    FLights[N].Levels := Max(1, E.IntValue('levels', 1));
    FLights[N].Level := Ord(Point.IsOn) * FLights[N].Levels;
    FLights[N].Matrix := TMatrix4.Identity;
    FLights[N].NoShadows := True;
    FLights[N].Tint := Vector3(1, 1, 1);
    FLights[N].Slot2 := -1;
    FLights[N].Shader := Decls.Material(E.Value('texture'));
    LightRadius := E.VectorValue('light_radius', Vector3(300, 300, 300));
    FLights[N].Radius := Max(LightRadius.X, Max(LightRadius.Y, LightRadius.Z));
    LightVolumeBox(E.LightOrigin, E.LightRotation, False, LightRadius, TVector3.Zero, TVector3.Zero, TVector3.Zero,
      FLights[N].VolumeMin, FLights[N].VolumeMax);
    FLights[N].Parms := DefaultExprContext;
    FLights[N].Fade := 1;
    LightColor := E.VectorValue('_color', Vector3(1, 1, 1));
    for J := 0 to 2 do
      FLights[N].Parms.Parms[J] := LightColor.Data[J];
    { the fog's distance, 1: the default (idGameEdit::
      ParseSpawnArgsToRenderLight) }
    FLights[N].Parms.Parms[3] := 1;
    for J := 3 to 11 do
      if E.HasKey('shaderParm' + IntToStr(J)) then
        FLights[N].Parms.Parms[J] := E.FloatValue('shaderParm' + IntToStr(J));
    FFogLights[I] := N;
    Inc(N);
  end;
end;

var
  { env CD3_BFG_LIGHTSCALE: the BFG data's light scale, -1 until read }
  BfgLightScale: Single = -1;

{ Fog lights ------------------------------------------------------------------- }

var
  { env CD3_FOG_LIGHTS=0: no fog lights }
  FogLightsState: Integer = -1;

var
  { env CD3_SPLIT_CROWDED (-1: not read yet) }
  SplitCrowded: Integer = -1;

procedure SwapLists(var A, B: TInt32List);
var
  T: TInt32List;
begin
  T := A;
  A := B;
  B := T;
end;

procedure TDoom3Map.SplitCrowdedSurfaces(const Model: TD3ProcModel; const Area: Integer);
type
  TLightBox = record
    MinP, MaxP: TVector3;
  end;
var
  Boxes: array of TLightBox;
  Pieces: array of TInt32List; { triangle numbers }
  Surf: TD3ProcSurface;

  function LightsIn(const MinP, MaxP: TVector3): Integer;
  var
    I: Integer;
  begin
    Result := 0;
    for I := 0 to High(Boxes) do
      if (Boxes[I].MinP.X <= MaxP.X) and (Boxes[I].MaxP.X >= MinP.X) and
         (Boxes[I].MinP.Y <= MaxP.Y) and (Boxes[I].MaxP.Y >= MinP.Y) and
         (Boxes[I].MinP.Z <= MaxP.Z) and (Boxes[I].MaxP.Z >= MinP.Z) then
        Inc(Result);
  end;

  procedure Bounds(const Triangles: TInt32List; out MinP, MaxP: TVector3);
  var
    I, K, A: Integer;
    P: TVector3;
  begin
    MinP := Vector3(MaxSingle, MaxSingle, MaxSingle);
    MaxP := -MinP;
    for I := 0 to Triangles.Count - 1 do
      for K := 0 to 2 do
      begin
        P := Surf.Vertexes[Surf.Indexes[Triangles[I] * 3 + K]].Position;
        for A := 0 to 2 do
        begin
          MinP.Data[A] := Min(MinP.Data[A], P.Data[A]);
          MaxP.Data[A] := Max(MaxP.Data[A], P.Data[A]);
        end;
      end;
  end;

  function TriangleCenter(const T, Axis: Integer): Single;
  begin
    Result := (Surf.Vertexes[Surf.Indexes[T * 3]].Position.Data[Axis] +
      Surf.Vertexes[Surf.Indexes[T * 3 + 1]].Position.Data[Axis] +
      Surf.Vertexes[Surf.Indexes[T * 3 + 2]].Position.Data[Axis]) / 3;
  end;

  { Takes Triangles over }
  procedure Split(const Triangles: TInt32List);
  var
    MinP, MaxP, HMin, HMax: TVector3;
    Axis, Best, Count, Score, BestScore, I, K: Integer;
    Middle: Single;
    Halves, BestHalves: array [0..1] of TInt32List;
  begin
    Bounds(Triangles, MinP, MaxP);
    Count := LightsIn(MinP, MaxP);
    Best := -1;
    BestHalves[0] := nil;
    BestHalves[1] := nil;
    if (Count > D3CrowdedLights) and (Triangles.Count > 1) then
    begin
      BestScore := MaxInt;
      for Axis := 0 to 2 do
      begin
        Middle := (MinP.Data[Axis] + MaxP.Data[Axis]) / 2;
        for K := 0 to 1 do
          Halves[K] := TInt32List.Create;
        for I := 0 to Triangles.Count - 1 do
          Halves[Ord(TriangleCenter(Triangles[I], Axis) > Middle)].Add(Triangles[I]);
        Score := MaxInt;
        if (Halves[0].Count > 0) and (Halves[1].Count > 0) then
        begin
          Score := 0;
          for K := 0 to 1 do
          begin
            Bounds(Halves[K], HMin, HMax);
            Score := Score + LightsIn(HMin, HMax);
          end;
        end;
        if Score < BestScore then
        begin
          BestScore := Score;
          Best := Axis;
          for K := 0 to 1 do
            SwapLists(Halves[K], BestHalves[K]);
        end;
        for K := 0 to 1 do
          FreeAndNil(Halves[K]);
      end;
      { no way to part the lights (a fan of long triangles) }
      if (Best >= 0) and (BestScore >= 2 * Count) and (Triangles.Count < 16) then
      begin
        Best := -1;
        for K := 0 to 1 do
          FreeAndNil(BestHalves[K]);
      end;
    end;
    if Best < 0 then
    begin
      SetLength(Pieces, Length(Pieces) + 1);
      Pieces[High(Pieces)] := Triangles;
      Exit;
    end;
    Triangles.Free;
    for K := 0 to 1 do
      Split(BestHalves[K]);
  end;

  { Halving the boxes cuts more than the lights need: pieces that few enough
    lights reach together are one again (each piece is a draw) }
  procedure JoinPieces;
  var
    I, J, K, Best, BestCount, N: Integer;
    MinP, MaxP, OtherMin, OtherMax: TVector3;
  begin
    I := 0;
    while I < High(Pieces) do
    begin
      Bounds(Pieces[I], MinP, MaxP);
      Best := -1;
      BestCount := MaxInt;
      for J := I + 1 to High(Pieces) do
      begin
        Bounds(Pieces[J], OtherMin, OtherMax);
        for K := 0 to 2 do
        begin
          OtherMin.Data[K] := Min(OtherMin.Data[K], MinP.Data[K]);
          OtherMax.Data[K] := Max(OtherMax.Data[K], MaxP.Data[K]);
        end;
        N := LightsIn(OtherMin, OtherMax);
        if (N <= D3CrowdedLights) and (N < BestCount) then
        begin
          Best := J;
          BestCount := N;
        end;
      end;
      if Best < 0 then
        Inc(I)
      else
      begin
        Pieces[I].AddRange(Pieces[Best]);
        Pieces[Best].Free;
        Pieces[Best] := Pieces[High(Pieces)];
        SetLength(Pieces, Length(Pieces) - 1);
      end;
    end;
  end;

  { The surface of some of Surf's triangles, with the vertexes they use }
  function PieceSurface(const Triangles: TInt32List): TD3ProcSurface;
  var
    NewIndex: array of Int32;
    I, K, V, Count: Integer;
    HasColors: Boolean;
  begin
    Result := TD3ProcSurface.Create;
    Result.Material := Surf.Material;
    HasColors := Length(Surf.Colors) = Length(Surf.Vertexes);
    SetLength(NewIndex, Length(Surf.Vertexes));
    for I := 0 to High(NewIndex) do
      NewIndex[I] := -1;
    SetLength(Result.Indexes, Triangles.Count * 3);
    SetLength(Result.Vertexes, Length(Surf.Vertexes));
    if HasColors then
      SetLength(Result.Colors, Length(Surf.Vertexes));
    Count := 0;
    for I := 0 to Triangles.Count - 1 do
      for K := 0 to 2 do
      begin
        V := Surf.Indexes[Triangles[I] * 3 + K];
        if NewIndex[V] < 0 then
        begin
          NewIndex[V] := Count;
          Result.Vertexes[Count] := Surf.Vertexes[V];
          if HasColors then
            Result.Colors[Count] := Surf.Colors[V];
          Inc(Count);
        end;
        Result.Indexes[I * 3 + K] := NewIndex[V];
      end;
    SetLength(Result.Vertexes, Count);
    if HasColors then
      SetLength(Result.Colors, Count);
  end;

var
  I, J, K, SurfaceCount: Integer;
  M: TD3Material;
  All: TInt32List;
  Reaches: Boolean;
begin
  if SplitCrowded < 0 then
  begin
    SplitCrowded := Ord(GetEnvironmentVariable('CD3_SPLIT_CROWDED') <> '0');
    if StrToIntDef(GetEnvironmentVariable('CD3_SPLIT_CROWDED'), 1) > 1 then
      D3CrowdedLights := StrToInt(GetEnvironmentVariable('CD3_SPLIT_CROWDED'));
  end;
  if SplitCrowded = 0 then
    Exit;
  Boxes := nil;
  for I := 0 to High(FLights) do
  begin
    if FLights[I].Fog >= 0 then
      Continue;
    { a light lights only the areas it flows into (BuildLightAreas), one
      riding with a mover everything (ApplyLightMasks) }
    Reaches := (Length(FLights[I].Areas) = 0) or (FLights[I].Entity.Value('bind') <> '');
    for J := 0 to High(FLights[I].Areas) do
      Reaches := Reaches or (FLights[I].Areas[J] = Area);
    if Reaches then
    begin
      SetLength(Boxes, Length(Boxes) + 1);
      Boxes[High(Boxes)].MinP := FLights[I].VolumeMin;
      Boxes[High(Boxes)].MaxP := FLights[I].VolumeMax;
    end;
  end;
  if Length(Boxes) <= D3CrowdedLights then
    Exit;
  SurfaceCount := Model.Surfaces.Count;
  I := 0;
  while I < SurfaceCount do
  begin
    Surf := Model.Surfaces[I];
    Inc(I);
    M := Decls.Material(Surf.Material);
    if (Length(Surf.Indexes) < 6) or (M.Deform <> '') or (M.GuiSurf <> '') or
       (M.InteractionStageCount = 0) then
      Continue;
    Pieces := nil;
    All := TInt32List.Create;
    for J := 0 to Length(Surf.Indexes) div 3 - 1 do
      All.Add(J);
    Split(All);
    JoinPieces;
    if Length(Pieces) > 1 then
    begin
      Inc(FCrowdedSurfaces);
      Inc(FCrowdedPieces, Length(Pieces));
      for K := 0 to High(Pieces) do
        Model.Surfaces.Add(PieceSurface(Pieces[K]));
      { the list owns (frees) the whole surface }
      Dec(I);
      Dec(SurfaceCount);
      Model.Surfaces.Delete(I);
    end;
    for K := 0 to High(Pieces) do
      Pieces[K].Free;
  end;
end;

function TDoom3Map.CrowdedModelCopy(const E: TD3MapEntity; const Model: TD3StaticModel): TD3StaticModel;
type
  TLightBox = record
    MinP, MaxP: TVector3;
  end;
var
  Boxes: array of TLightBox;
  Pieces: array of TInt32List;
  WorldPos: array of TVector3;
  Surf: TD3StaticSurface;

  function LightsIn(const MinP, MaxP: TVector3): Integer;
  var
    I: Integer;
  begin
    Result := 0;
    for I := 0 to High(Boxes) do
      if (Boxes[I].MinP.X <= MaxP.X) and (Boxes[I].MaxP.X >= MinP.X) and
         (Boxes[I].MinP.Y <= MaxP.Y) and (Boxes[I].MaxP.Y >= MinP.Y) and
         (Boxes[I].MinP.Z <= MaxP.Z) and (Boxes[I].MaxP.Z >= MinP.Z) then
        Inc(Result);
  end;

  procedure Bounds(const Triangles: TInt32List; out MinP, MaxP: TVector3);
  var
    I, K, A: Integer;
    P: TVector3;
  begin
    MinP := Vector3(MaxSingle, MaxSingle, MaxSingle);
    MaxP := -MinP;
    for I := 0 to Triangles.Count - 1 do
      for K := 0 to 2 do
      begin
        P := WorldPos[Surf.Indexes[Triangles[I] * 3 + K]];
        for A := 0 to 2 do
        begin
          MinP.Data[A] := Min(MinP.Data[A], P.Data[A]);
          MaxP.Data[A] := Max(MaxP.Data[A], P.Data[A]);
        end;
      end;
  end;

  function TriangleCenter(const T, Axis: Integer): Single;
  begin
    Result := (WorldPos[Surf.Indexes[T * 3]].Data[Axis] + WorldPos[Surf.Indexes[T * 3 + 1]].Data[Axis] +
      WorldPos[Surf.Indexes[T * 3 + 2]].Data[Axis]) / 3;
  end;

  { Takes Triangles over }
  procedure Split(const Triangles: TInt32List);
  var
    MinP, MaxP, HMin, HMax: TVector3;
    Axis, Best, Count, Score, BestScore, I, K: Integer;
    Middle: Single;
    Halves, BestHalves: array [0..1] of TInt32List;
  begin
    Bounds(Triangles, MinP, MaxP);
    Count := LightsIn(MinP, MaxP);
    Best := -1;
    BestHalves[0] := nil;
    BestHalves[1] := nil;
    if (Count > D3CrowdedLights) and (Triangles.Count > 1) then
    begin
      BestScore := MaxInt;
      for Axis := 0 to 2 do
      begin
        Middle := (MinP.Data[Axis] + MaxP.Data[Axis]) / 2;
        for K := 0 to 1 do
          Halves[K] := TInt32List.Create;
        for I := 0 to Triangles.Count - 1 do
          Halves[Ord(TriangleCenter(Triangles[I], Axis) > Middle)].Add(Triangles[I]);
        Score := MaxInt;
        if (Halves[0].Count > 0) and (Halves[1].Count > 0) then
        begin
          Score := 0;
          for K := 0 to 1 do
          begin
            Bounds(Halves[K], HMin, HMax);
            Score := Score + LightsIn(HMin, HMax);
          end;
        end;
        if Score < BestScore then
        begin
          BestScore := Score;
          Best := Axis;
          for K := 0 to 1 do
            SwapLists(Halves[K], BestHalves[K]);
        end;
        for K := 0 to 1 do
          FreeAndNil(Halves[K]);
      end;
      if (Best >= 0) and (BestScore >= 2 * Count) and (Triangles.Count < 16) then
      begin
        Best := -1;
        for K := 0 to 1 do
          FreeAndNil(BestHalves[K]);
      end;
    end;
    if Best < 0 then
    begin
      SetLength(Pieces, Length(Pieces) + 1);
      Pieces[High(Pieces)] := Triangles;
      Exit;
    end;
    Triangles.Free;
    for K := 0 to 1 do
      Split(BestHalves[K]);
  end;

  procedure JoinPieces;
  var
    I, J, K, Best, BestCount, N: Integer;
    MinP, MaxP, OtherMin, OtherMax: TVector3;
  begin
    I := 0;
    while I < High(Pieces) do
    begin
      Bounds(Pieces[I], MinP, MaxP);
      Best := -1;
      BestCount := MaxInt;
      for J := I + 1 to High(Pieces) do
      begin
        Bounds(Pieces[J], OtherMin, OtherMax);
        for K := 0 to 2 do
        begin
          OtherMin.Data[K] := Min(OtherMin.Data[K], MinP.Data[K]);
          OtherMax.Data[K] := Max(OtherMax.Data[K], MaxP.Data[K]);
        end;
        N := LightsIn(OtherMin, OtherMax);
        if (N <= D3CrowdedLights) and (N < BestCount) then
        begin
          Best := J;
          BestCount := N;
        end;
      end;
      if Best < 0 then
        Inc(I)
      else
      begin
        Pieces[I].AddRange(Pieces[Best]);
        Pieces[Best].Free;
        Pieces[Best] := Pieces[High(Pieces)];
        SetLength(Pieces, Length(Pieces) - 1);
      end;
    end;
  end;

  function PieceSurface(const Triangles: TInt32List; const AllNormals: TVector3List): TD3StaticSurface;
  var
    NewIndex: array of Int32;
    I, K, V, Count: Integer;
    HasColors, HasUV: Boolean;
  begin
    Result := TD3StaticSurface.Create;
    Result.Material := Surf.Material;
    Result.NormalsFinal := True;
    HasColors := Surf.HasColors;
    HasUV := Length(Surf.TexCoords) = Length(Surf.Positions);
    SetLength(NewIndex, Length(Surf.Positions));
    for I := 0 to High(NewIndex) do
      NewIndex[I] := -1;
    SetLength(Result.Indexes, Triangles.Count * 3);
    SetLength(Result.Positions, Length(Surf.Positions));
    SetLength(Result.Normals, Length(Surf.Positions));
    if HasUV then
      SetLength(Result.TexCoords, Length(Surf.Positions));
    if HasColors then
      SetLength(Result.Colors, Length(Surf.Positions));
    Count := 0;
    for I := 0 to Triangles.Count - 1 do
      for K := 0 to 2 do
      begin
        V := Surf.Indexes[Triangles[I] * 3 + K];
        if NewIndex[V] < 0 then
        begin
          NewIndex[V] := Count;
          Result.Positions[Count] := Surf.Positions[V];
          Result.Normals[Count] := AllNormals[V];
          if HasUV then
            Result.TexCoords[Count] := Surf.TexCoords[V];
          if HasColors then
            Result.Colors[Count] := Surf.Colors[V];
          Inc(Count);
        end;
        Result.Indexes[I * 3 + K] := NewIndex[V];
      end;
    SetLength(Result.Positions, Count);
    SetLength(Result.Normals, Count);
    if HasUV then
      SetLength(Result.TexCoords, Count);
    if HasColors then
      SetLength(Result.Colors, Count);
  end;

var
  I, J, K: Integer;
  M: TD3Material;
  All: TInt32List;
  AllNormals: TVector3List;
  Rot: TMatrix3;
  O, MinP, MaxP, P: TVector3;
  Copied: Boolean;
begin
  Result := nil;
  if SplitCrowded < 0 then
  begin
    SplitCrowded := Ord(GetEnvironmentVariable('CD3_SPLIT_CROWDED') <> '0');
    if StrToIntDef(GetEnvironmentVariable('CD3_SPLIT_CROWDED'), 1) > 1 then
      D3CrowdedLights := StrToInt(GetEnvironmentVariable('CD3_SPLIT_CROWDED'));
  end;
  if (SplitCrowded = 0) or (Model.Surfaces.Count = 0) then
    Exit;
  Rot := E.Rotation;
  O := E.Origin;
  { the lights whose box touches the entity's }
  MinP := Vector3(MaxSingle, MaxSingle, MaxSingle);
  MaxP := -MinP;
  for I := 0 to 7 do
  begin
    P := Vector3(
      IfThen(I and 1 <> 0, Model.BoundsMax.X, Model.BoundsMin.X),
      IfThen(I and 2 <> 0, Model.BoundsMax.Y, Model.BoundsMin.Y),
      IfThen(I and 4 <> 0, Model.BoundsMax.Z, Model.BoundsMin.Z));
    P := O + RotateD3(Rot, P);
    for K := 0 to 2 do
    begin
      MinP.Data[K] := Min(MinP.Data[K], P.Data[K]);
      MaxP.Data[K] := Max(MaxP.Data[K], P.Data[K]);
    end;
  end;
  Boxes := nil;
  for I := 0 to High(FLights) do
    if (FLights[I].Fog < 0) and
       (FLights[I].VolumeMin.X <= MaxP.X) and (FLights[I].VolumeMax.X >= MinP.X) and
       (FLights[I].VolumeMin.Y <= MaxP.Y) and (FLights[I].VolumeMax.Y >= MinP.Y) and
       (FLights[I].VolumeMin.Z <= MaxP.Z) and (FLights[I].VolumeMax.Z >= MinP.Z) then
    begin
      SetLength(Boxes, Length(Boxes) + 1);
      Boxes[High(Boxes)].MinP := FLights[I].VolumeMin;
      Boxes[High(Boxes)].MaxP := FLights[I].VolumeMax;
    end;
  if Length(Boxes) <= D3CrowdedLights then
    Exit;
  Copied := False;
  Result := TD3StaticModel.Create;
  { it holds Model's surfaces too: FreeCrowdedCopy frees only the pieces }
  Result.Surfaces.OwnsObjects := False;
  Result.Name := Model.Name;
  for J := 0 to Model.Surfaces.Count - 1 do
  begin
    Surf := Model.Surfaces[J];
    M := Decls.Material(Surf.Material);
    Pieces := nil;
    if (Length(Surf.Indexes) >= 6) and (M.Deform = '') and (M.GuiSurf = '') and
       (M.InteractionStageCount > 0) then
    begin
      SetLength(WorldPos, Length(Surf.Positions));
      for I := 0 to High(WorldPos) do
        WorldPos[I] := O + RotateD3(Rot, Surf.Positions[I]);
      All := TInt32List.Create;
      for I := 0 to Length(Surf.Indexes) div 3 - 1 do
        All.Add(I);
      Split(All);
      JoinPieces;
    end;
    if Length(Pieces) > 1 then
    begin
      Copied := True;
      Inc(FCrowdedModelSurfaces);
      Inc(FCrowdedModelPieces, Length(Pieces));
      AllNormals := Surf.ComputeNormals;
      try
        for K := 0 to High(Pieces) do
          Result.Surfaces.Add(PieceSurface(Pieces[K], AllNormals));
      finally
        AllNormals.Free;
      end;
    end else
      Result.Surfaces.Add(Surf);
    for K := 0 to High(Pieces) do
      Pieces[K].Free;
  end;
  if not Copied then
  begin
    FreeAndNil(Result);
    Exit;
  end;
  Result.UpdateBounds;
end;

procedure FreeCrowdedCopy(var Copy: TD3StaticModel; const Original: TD3StaticModel);
var
  S: TD3StaticSurface;
begin
  if Copy = nil then
    Exit;
  for S in Copy.Surfaces do
    if Original.Surfaces.IndexOf(S) < 0 then
      S.Free;
  FreeAndNil(Copy);
end;

procedure TDoom3Map.CollectFogLights;
var
  E: TD3MapEntity;
  Shader: TD3Material;
  Rot: TMatrix3;
  R, O, Corner: TVector3;
  Box: TBox3D;
  X, Y, Z, N: Integer;
begin
  if FogLightsState < 0 then
    FogLightsState := Ord(GetEnvironmentVariable('CD3_FOG_LIGHTS') <> '0');
  { Doom 3 draws the fog pass after the translucent surfaces (2004's
    RB_STD_DrawView, BFG's RB_DrawViewInternal): a glass filters the lit
    surface behind it, the fog of that surface is added over it. Mixed into
    each opaque surface, the glass drawn later darkened the fog too:
    caverns1's door window, half of Chocolate DOOM-3-BFG's. Env
    CD3_FOG_SCREEN=0: the fog in the surfaces' shaders. }
  {$if declared(ScreenTexturesLate)}
  if D3ScreenFog < 0 then
    FScreenFog := SoftParticlesAvailable and (GetEnvironmentVariable('CD3_FOG_SCREEN') <> '0')
  else
    FScreenFog := SoftParticlesAvailable and (D3ScreenFog = 1);
  {$else}
  FScreenFog := False;
  {$endif}
  if FogLightsState = 0 then
    Exit;
  for E in FMapFile.Entities do
  begin
    if not SameText(E.ClassName_, 'light') or (E.Value('texture') = '') then
      Continue;
    Shader := Decls.Material(E.Value('texture'));
    if (Shader = nil) or not Shader.IsFogLight or E.HasKey('light_target') then
      Continue;
    { the light's box, turned by its rotation }
    R := E.VectorValue('light_radius', Vector3(300, 300, 300));
    O := E.LightOrigin;
    Rot := E.LightRotation;
    Box := TBox3D.Empty;
    for X := -1 to 1 do
      for Y := -1 to 1 do
        for Z := -1 to 1 do
          if (X <> 0) and (Y <> 0) and (Z <> 0) then
          begin
            Corner := RotateD3(Rot, Vector3(X * R.X, Y * R.Y, Z * R.Z));
            Box.Include(D3ToCge(O + Corner));
          end;
    N := Length(FFogBoxes);
    SetLength(FFogBoxes, N + 1);
    SetLength(FFogHomes, N + 1);
    SetLength(FFogUp, N + 1);
    SetLength(FFogEntities, N + 1);
    SetLength(FFogLights, N + 1);
    SetLength(FFogMoves, N + 1);
    FFogBoxes[N] := Box;
    FFogHomes[N] := Box;
    { a fog light turned upside down comes in from its bottom }
    FFogUp[N] := Iff(RotateD3(Rot, Vector3(0, 0, 1)).Z < -0.5, -1, 1);
    FFogEntities[N] := E;
    FFogLights[N] := -1;
    FFogMoves[N] := E.Value('bind') <> '';
  end;
end;

function TDoom3Map.FogReachBox(const F: Integer): TBox3D;
const
  { how far movers carry fogs (erebus3's storage_fog_mover 512 down,
    mars_city1's hanger_fog_mover 320 up) }
  FogReach = 512;
begin
  Result := FFogHomes[F];
  if FFogMoves[F] then
    Result := Result.Grow(FogReach);
end;

function TDoom3Map.BoxFogs(const Box: TBox3D): TD3IntArray;
var
  I: Integer;
begin
  Result := nil;
  if Box.IsEmpty then
    Exit;
  for I := 0 to High(FFogBoxes) do
    if Box.Collides(FogReachBox(I)) then
      Result := Concat(Result, [I]);
end;

function EntityBox(const Origin: TVector3; const Rot: TMatrix3;
  const LocalMin, LocalMax: TVector3): TBox3D;
var
  X, Y, Z: Integer;
begin
  Result := TBox3D.Empty;
  for X := 0 to 1 do
    for Y := 0 to 1 do
      for Z := 0 to 1 do
        Result.Include(D3ToCge(Origin + RotateD3(Rot, Vector3(
          Iff(X = 0, LocalMin.X, LocalMax.X), Iff(Y = 0, LocalMin.Y, LocalMax.Y),
          Iff(Z = 0, LocalMin.Z, LocalMax.Z)))));
end;

procedure TDoom3Map.FogEntity(const Root: TX3DNode; const E: TD3MapEntity;
  const LocalMin, LocalMax: TVector3);
var
  Fogs: TD3IntArray;
  Before: Integer;
  Box: TBox3D;
begin
  if LocalMin.X > LocalMax.X then
    Exit;
  if (Length(FBlendBoxes) = 0) and (Length(FFogBoxes) = 0) then
    Exit;
  Box := EntityBox(E.Origin, E.Rotation, LocalMin, LocalMax);
  FBlendOrigin := E.Origin;
  FBlendRot := E.Rotation;
  if Length(FBlendBoxes) > 0 then
    BlendShapes(Root, Box);
  Fogs := BoxFogs(Box);
  if Length(Fogs) = 0 then
    Exit;
  Before := FFogShapeCount;
  { what doesn't move gets it by triangle like the areas; movers are cut at
    the fog's box, wherever they go }
  if SameText(E.ClassName_, 'func_static') then
  begin
    FFogShapeOrigin := E.Origin;
    FFogShapeRot := E.Rotation;
  end;
  FogShapes(Root, Fogs, SameText(E.ClassName_, 'func_static'));
  FFogShapeOrigin := TVector3.Zero;
  FFogShapeRot := TMatrix3.Identity;
  if FFogShapeCount > Before then
    Inc(FFogEntityCount);
end;

var
  BlackFogBoxKnown: Boolean = False;
  BlackFogBoxValue: Boolean;

function BlackFogBox: Boolean;
begin
  if not BlackFogBoxKnown then
  begin
    BlackFogBoxKnown := True;
    BlackFogBoxValue := GetEnvironmentVariable('CD3_BLACK_FOG_BOX') = '1';
  end;
  Result := BlackFogBoxValue;
end;

procedure TDoom3Map.ApplyFog(const F: Integer);
var
  I, K, L: Integer;
  C: TVector4;
  Box: TBox3D;
  Grow: TVector3;
begin
  { idRenderBackend's RB_FogPass: the stage's color and its alpha
    (shaderParm3, 1 by default) the fog's distance, 500 when it is 1 or
    less. A fog light that is off is black (idLight::Off), not gone; one
    that was removed (SetFogGone) or that closed doors cut off is. }
  C := TVector4.Zero;
  L := FFogLights[F];
  if FFogLightsOn and (L >= 0) and not FLights[L].ClosedOff and (FLights[L].Parms.Parms[3] >= 0) then
  begin
    C := FLights[L].Shader.EvalLightStageColor(0, LightExprContext(L));
    if C.W <= 1 then
      C.W := 500;
    for K := 0 to 2 do
      if FLights[L].StartOn then
        C.Data[K] := Max(0, C.Data[K] * LightStrength(L))
      else
        C.Data[K] := 0;
  end;
  if L >= 0 then
    FLights[L].Color := C.XYZ;
  Box := FFogBoxes[F];
  for I := 0 to FFogUniformCount - 1 do
    if FFogUniforms[I].Fog = F then
    begin
      FFogUniforms[I].Color.Value := C;
      FFogUniforms[I].Up.Value := FFogUp[F];
      if FFogUp[F] > 0 then
        FFogUniforms[I].Top.Value := Box.Data[1].Y
      else
        FFogUniforms[I].Top.Value := -Box.Data[0].Y;
      if FFogUniforms[I].Margin < 0 then
        Grow := Vector3(1e6, 1e6, 1e6)
      else
        Grow := Vector3(FFogUniforms[I].Margin, FFogUniforms[I].Margin, FFogUniforms[I].Margin);
      FFogUniforms[I].BoxMin.Value := Box.Data[0] - Grow;
      FFogUniforms[I].BoxMax.Value := Box.Data[1] + Grow;
    end;
  if (F <= High(FFogScenes)) and (FFogScenes[F] <> nil) then
  begin
    { a fog light that is off (black) darkens the surfaces in its box, but
      its box's far faces, which show only where no surface covers them
      (the void), aren't drawn: erebus3's view 13, inside the off
      office_fog, was darker than Chocolate DOOM-3-BFG's there. Env
      CD3_BLACK_FOG_BOX=1 draws them. }
    FFogScenes[F].Exists := (C.W > 0) and
      (BlackFogBox or FScreenFog or (C.X + C.Y + C.Z > 0.001));
    FFogScenes[F].Translation := Box.Data[0] - FFogHomes[F].Data[0];
  end;
end;

function TDoom3Map.FogEffect(const Fogs: TD3IntArray; const OnBox: Boolean; const Margin: Single): TEffectNode;
var
  N, Code: String;
  Part: TEffectPartNode;
  I, U: Integer;
  Void: Boolean;
  Screen: TScreenTextureNode;
begin
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.SharedUniforms := True;
  Result.Enabled := FFogLightsOn;
  { Doom 3 BFG clears only the depth and stencil buffers: where nothing is
    drawn (an eye looking out of the world) the fog's far faces blend over
    the last frame again and again, which ends at the fog's color (phobos3's
    view 16, light_6779). The box's faces show it where the screen's depth
    is the far plane (env CD3_FOG_VOID=0: the plain fog over the sky). }
  Void := OnBox and SoftParticlesAvailable and (GetEnvironmentVariable('CD3_FOG_VOID') <> '0');
  if OnBox and FScreenFog then
    Void := True;
  if Void then
  begin
    Screen := TScreenTextureNode.Create;
    (Screen.Field('depth') as TSFBool).Value := True;
    Result.AddCustomField(TSFNode.Create(Result, True, 'd3_fog_depth', [TAbstractTextureNode], Screen));
    SetLength(FFogFrames, Length(FFogFrames) + 1);
    FFogFrames[High(FFogFrames)] := TSFFloat.Create(Result, True, 'd3_fog_frames', 1000);
    Result.AddCustomField(FFogFrames[High(FFogFrames)]);
  end;
  { Doom 3's fog pass (RB_FogPass): a fogged surface is mixed with the fog's
    color by the _fog image at its depth, 1 - 0.982 ^ (255 * depth /
    distance) in 63 texels, read between two rows of it (R_FogImage, t 0.5):
    5% of the fog's color right at the eye (recycling1's dark gray), times the _fogEnter image (FogFraction) at the eye's and the
    surface's height under the fog box's top plane (0.001 of the height
    a texture coordinate, 64 texels: a texel is 15.6 units), so the fog
    fades in over 125 units under the top (over its bottom, for a light
    turned upside down: phobos3's light_52651). The box's far faces (drawn with
    depth test less, not written) get the same alpha. CGE's
    castle_vertex_eye and the EyeWorldSpace library give the positions:
    the map is at the world's origin. Separate sources on desktop OpenGL,
    one on OpenGLES: the declarations are guarded like the light volumes'.
    Doom 3 fogs the triangles in the light's box (its interactions), whole
    ones: FogShapeNode. A surface that isn't split is cut at the box, as it
    can go on far outside it (delta2b's white walls, fogged a room away). }
  Code :=
    '#ifndef D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#define D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '#endif' + LineEnding +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + LineEnding +
    '#endif' + LineEnding +
    'float d3_fog_enter(float view, float target)' + LineEnding +
    '{' + LineEnding +
    '  view = clamp(view * 0.064, -32.0, 31.0);' + LineEnding +
    '  target = clamp(target * 0.064, -32.0, 31.0);' + LineEnding +
    '  if (target > 0.0 && view > 0.0) return 0.0;' + LineEnding +
    '  if (target < -8.0 && view < -8.0) return 1.0;' + LineEnding +
    '  float total = abs(target - view);' + LineEnding +
    '  float above = target > 0.0 ? target : (view > 0.0 ? view : 0.0);' + LineEnding +
    '  float rampTop = min(max(view, target), 0.0);' + LineEnding +
    '  float rampBottom = max(min(view, target), -8.0);' + LineEnding +
    '  if (total < 0.001) return clamp(-view * 0.125, 0.0, 1.0);' + LineEnding +
    '  float ramp = (1.0 + (rampTop + rampBottom) * 0.0625) * (rampTop - rampBottom);' + LineEnding +
    '  float frac = (total - above - ramp) / total;' + LineEnding +
    '  float deepFrac = min(view, target) / -30.0;' + LineEnding +
    '  if (deepFrac >= 1.0) return 1.0;' + LineEnding +
    '  return clamp(frac * (1.0 - deepFrac) + deepFrac, 0.0, 1.0);' + LineEnding +
    '}' + LineEnding +
    '// the fog''s share at p; fog: its color and distance (0: no fog)' + LineEnding +
    'float d3_fog_level(float d)' + LineEnding +
    '{' + LineEnding +
    '  return floor(255.0 * (1.0 - pow(0.982, floor(min(d / 63.0, 1.0) * 255.0 + 0.001))));' + LineEnding +
    '}' + LineEnding +
    'float d3_fog_texel(float k)' + LineEnding +
    '{' + LineEnding +
    '  if (k >= 63.0) return 1.0;' + LineEnding +
    '  return (d3_fog_level(abs(k)) + d3_fog_level(sqrt(k * k + 1.0))) / 510.0;' + LineEnding +
    '}' + LineEnding +
    'float d3_fog_image(float depth)' + LineEnding +
    '{' + LineEnding +
    '  float u = min(64.0 * depth, 63.5) - 0.5;' + LineEnding +
    '  return mix(d3_fog_texel(floor(u)), d3_fog_texel(floor(u) + 1.0), fract(u));' + LineEnding +
    '}' + LineEnding +
    'float d3_fog_share(vec4 fog, float top, float up, vec3 box_min, vec3 box_max, vec3 p, float eye_y, float ez)' + LineEnding +
    '{' + LineEnding +
    '  if (fog.w <= 0.0 || any(lessThan(p, box_min)) || any(greaterThan(p, box_max))) return 0.0;' + LineEnding +
    '  float depth = clamp(-ez / fog.w, 0.0, 1.0);' + LineEnding +
    '  return d3_fog_image(depth) * d3_fog_enter(up * eye_y - top, up * p.y - top);' + LineEnding +
    '}' + LineEnding;
  for I := 0 to High(Fogs) do
  begin
    N := IntToStr(I);
    if Length(FFogUniforms) = FFogUniformCount then
      SetLength(FFogUniforms, Max(64, FFogUniformCount * 2));
    U := FFogUniformCount;
    Inc(FFogUniformCount);
    FFogUniforms[U].Fog := Fogs[I];
    FFogUniforms[U].Margin := Margin;
    FFogUniforms[U].Color := TSFVec4f.Create(Result, True, 'd3_fog_color_' + N, TVector4.Zero);
    FFogUniforms[U].Top := TSFFloat.Create(Result, True, 'd3_fog_top_' + N, 0);
    FFogUniforms[U].Up := TSFFloat.Create(Result, True, 'd3_fog_up_' + N, 1);
    FFogUniforms[U].BoxMin := TSFVec3f.Create(Result, True, 'd3_fog_min_' + N, TVector3.Zero);
    FFogUniforms[U].BoxMax := TSFVec3f.Create(Result, True, 'd3_fog_max_' + N, TVector3.Zero);
    Result.AddCustomField(FFogUniforms[U].Color);
    Result.AddCustomField(FFogUniforms[U].Top);
    Result.AddCustomField(FFogUniforms[U].Up);
    Result.AddCustomField(FFogUniforms[U].BoxMin);
    Result.AddCustomField(FFogUniforms[U].BoxMax);
    Code := Code +
      'uniform vec4 d3_fog_color_' + N + ';' + LineEnding +
      'uniform float d3_fog_top_' + N + ';' + LineEnding +
      'uniform float d3_fog_up_' + N + ';' + LineEnding +
      'uniform vec3 d3_fog_min_' + N + ';' + LineEnding +
      'uniform vec3 d3_fog_max_' + N + ';' + LineEnding;
  end;
  if Void then
    Code := Code +
      'uniform sampler2D d3_fog_depth;' + LineEnding +
      'uniform float d3_fog_frames;' + LineEnding +
      '#ifdef GL_ES' + LineEnding +
      'uniform highp mat4 castle_ProjectionMatrix;' + LineEnding +
      '#else' + LineEnding +
      'uniform mat4 castle_ProjectionMatrix;' + LineEnding +
      '#endif' + LineEnding;
  Code := Code +
    'void PLUG_fog_apply(inout vec4 fragment_color, const vec3 normal_eye_fragment)' + LineEnding +
    '{' + LineEnding +
    '  vec4 pe = castle_vertex_eye;' + LineEnding +
    '  float eye_y = position_eye_to_world_space(vec4(0.0, 0.0, 0.0, 1.0)).y;' + LineEnding +
    '  float a;' + LineEnding;
  if Void then
  begin
    Code := Code +
      '  vec4 clip = castle_ProjectionMatrix * castle_vertex_eye;' + LineEnding +
      '  float screen_depth = texture2D(d3_fog_depth, clamp(clip.xy / clip.w * 0.5 + 0.5, 0.0, 1.0)).r;' + LineEnding +
      '  bool void_here = screen_depth >= 0.99999;' + LineEnding;
    { the opaque surface on this face's ray, when it is nearer than the
      face: its eye space depth from the screen's, by the face's own (the
      window depth is 1 - k / z with an infinite far plane: the shadow
      volumes'; castle_ProjectionMatrix's near didn't fit the screen's
      depth, 11% too far), the face's point scaled to it }
    if OnBox and FScreenFog then
      Code := Code +
        '  if (!void_here && screen_depth < gl_FragCoord.z) {' + LineEnding +
        '    pe = vec4(castle_vertex_eye.xyz * ((1.0 - gl_FragCoord.z) / max(1.0 - screen_depth, 1e-7)), 1.0);' + LineEnding +
        '  }' + LineEnding;
  end;
  Code := Code +
    '  vec3 p = position_eye_to_world_space(pe).xyz;' + LineEnding;
  for I := 0 to High(Fogs) do
  begin
    N := IntToStr(I);
    Code := Code +
      '  a = d3_fog_share(d3_fog_color_' + N + ', d3_fog_top_' + N + ', d3_fog_up_' + N + ', d3_fog_min_' + N + ', d3_fog_max_' + N +
      ', p, eye_y, pe.z);' + LineEnding;
    if OnBox then
    begin
      if Void then
        Code := Code + '  if (void_here) a = 1.0 - pow(1.0 - min(a, 1.0), d3_fog_frames);' + LineEnding;
      { an off fog light (black) darkens the surfaces, not the void }
      if FScreenFog then
        Code := Code + '  if (void_here && dot(d3_fog_color_' + N + '.rgb, vec3(1.0)) < 0.001) a = 0.0;' + LineEnding;
      Code := Code +
        '  fragment_color = vec4(d3_fog_color_' + N + '.rgb, a);' + LineEnding;
    end
    else
      { a light's own pass (shadow volumes' additive passes) only loses its
        light to the fog, the fog's color is in the base pass }
      Code := Code +
        '#ifdef CASTLE_LIGHT_CONTRIBUTION_ONLY' + LineEnding +
        '  fragment_color.rgb *= 1.0 - a;' + LineEnding +
        '#else' + LineEnding +
        '  fragment_color.rgb = mix(fragment_color.rgb, d3_fog_color_' + N + '.rgb, a);' + LineEnding +
        '#endif' + LineEnding;
  end;
  Code := Code + '}' + LineEnding;
  { the light volumes' effect has the library already }
  if OnBox or not LightVolumes then
    Result.FdShaderLibraries.Items.Add('castle-shader:/EyeWorldSpace.glsl');
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := Code;
  Result.SetParts([Part]);
  { ApplyFog writes its fields also after its scene went }
  Result.KeepExistingBegin;
  SetLength(FFogNodes, Length(FFogNodes) + 1);
  FFogNodes[High(FFogNodes)] := Result;
  for I := 0 to High(Fogs) do
    ApplyFog(Fogs[I]);
end;

function D3TriangleBoxes(const Points: TVector3List; const Indexes: TInt32List;
  const Boxes: array of TBox3D): TD3IntArray;
var
  T: TBox3D;
  I, J: Integer;
begin
  SetLength(Result, Indexes.Count div 3);
  for I := 0 to High(Result) do
  begin
    T := TBox3D.Empty;
    for J := 0 to 2 do
      T.Include(Points.L[Indexes[I * 3 + J]]);
    Result[I] := 0;
    for J := 0 to Min(High(Boxes), 30) do
      if T.Collides(Boxes[J]) then
        Result[I] := Result[I] or (1 shl J);
  end;
end;

procedure TDoom3Map.FogShapeNode(Node: TX3DNode);

  { the effect of the fog lights Mask picks from Fogs, one node for all the
    shapes of the scene }
  function Effect(const Fogs: TD3IntArray; const Mask: Integer; const Whole: Boolean): TEffectNode;
  var
    Key: String;
    Picked: TD3IntArray;
    I: Integer;
  begin
    { a fog on a mover is cut at its box, wherever it is }
    Picked := nil;
    Key := BoolToStr(Whole, 'w', 'c');
    for I := 0 to High(Fogs) do
      if (I <= 30) and (Mask and (1 shl I) <> 0) then
      begin
        Picked := Concat(Picked, [Fogs[I]]);
        Key := Key + ' ' + IntToStr(Fogs[I]);
      end;
    if not FFogShapeEffects.TryGetValue(Key, Result) then
    begin
      Result := FogEffect(Picked, False, Iff(Whole, -1, 1));
      FFogShapeEffects.Add(Key, Result);
    end;
  end;

  { a group with Piece and its fog (the appearance is the other pieces'
    too: the effect is the group's) }
  procedure AddPiece(const Piece: TShapeNode; const Fog: TEffectNode);
  var
    Group: TGroupNode;
  begin
    Group := TGroupNode.Create;
    Group.AddChildren(Fog);
    Group.AddChildren(Piece);
    FFogNewShapes.Add(Group);
  end;

const
  AllFogs = $7FFFFFFF;
var
  Shape, Piece: TShapeNode;
  Source, Geometry: TIndexedTriangleSetNode;
  CoordField: TSFNode;
  Points: TVector3List;
  Fogs, Masks, Kinds: TD3IntArray;
  Boxes: array of TBox3D;
  Box: TBox3D;
  I, J, K, Known: Integer;
  Moves: Boolean;
begin
  Shape := Node as TShapeNode;
  if (Shape.Geometry = nil) or (Shape.Appearance = nil) then
    Exit;
  { Doom 3's ReceivesFog: translucent surfaces get no fog (what is behind
    them has it) }
  if Shape.Appearance.AlphaMode = amBlend then
    Exit;
  if not FFogShapeTest then
  begin
    Shape.Appearance.FdEffects.Add(Effect(FFogShapeFogs, AllFogs, False));
    Inc(FFogShapeCount);
    Exit;
  end;

  CoordField := Shape.Geometry.CoordField;
  if (CoordField = nil) or not (CoordField.Value is TCoordinateNode) then
    Exit;
  Points := TVector3List.Create;
  try
    Points.Assign(TCoordinateNode(CoordField.Value).FdPoint.Items);
    if FFogShapeMoved then
      for I := 0 to Points.Count - 1 do
        Points.L[I] := D3ToCge(FFogShapeOrigin + FFogShapeRot * CgeToD3(Points.L[I]));
    Box := TBox3D.Empty;
    for I := 0 to Points.Count - 1 do
      Box.Include(Points.L[I]);
    if Box.IsEmpty then
      Exit;
    Fogs := nil;
    Boxes := nil;
    Moves := False;
    for I in FFogShapeFogs do
      if Box.Collides(FogReachBox(I)) then
      begin
        Fogs := Concat(Fogs, [I]);
        SetLength(Boxes, Length(Boxes) + 1);
        Boxes[High(Boxes)] := FogReachBox(I);
        Moves := Moves or FFogMoves[I];
      end;
    if Length(Fogs) = 0 then
      Exit;
    Inc(FFogShapeCount);
    { a fog a mover carries is cut at its box, wherever it is }
    if Moves or (FFogShapeRoot = nil) or not (Shape.Geometry is TIndexedTriangleSetNode) or
       (FFogShapeRoot.FdChildren.IndexOf(Shape) < 0) then
    begin
      Shape.Appearance.FdEffects.Add(Effect(Fogs, AllFogs, False));
      Exit;
    end;

    { the triangles by the fogs that touch them (like R_CreateLightTris: not
      wholly outside one of a box's planes), a shape for each kind }
    Source := TIndexedTriangleSetNode(Shape.Geometry);
    Masks := D3TriangleBoxes(Points, Source.FdIndex.Items, Boxes);
    Kinds := nil;
    for I := 0 to High(Masks) do
    begin
      Known := -1;
      for J := 0 to High(Kinds) do
        if Kinds[J] = Masks[I] then
          Known := J;
      if Known < 0 then
        { the triangles without fog first: they stay the shape's own }
        if Masks[I] = 0 then
          Kinds := Concat([0], Kinds)
        else
          Kinds := Concat(Kinds, [Masks[I]]);
    end;
    if Length(Kinds) = 0 then
      Exit;
    if Length(Kinds) = 1 then
    begin
      if Kinds[0] <> 0 then
        Shape.Appearance.FdEffects.Add(Effect(Fogs, Kinds[0], True));
      Exit;
    end;
    for K := High(Kinds) downto 1 do
    begin
      { the same coordinates, normals, appearance..., other triangles }
      Geometry := TIndexedTriangleSetNode.Create;
      for I := 0 to Source.FieldsCount - 1 do
        if Source.Fields[I] <> Source.FdIndex then
          Geometry.Fields[I].AssignValue(Source.Fields[I]);
      for I := 0 to High(Masks) do
        if Masks[I] = Kinds[K] then
          for J := 0 to 2 do
            Geometry.FdIndex.Items.Add(Source.FdIndex.Items[I * 3 + J]);
      Piece := TShapeNode.Create;
      for I := 0 to Shape.FieldsCount - 1 do
        if Shape.Fields[I] <> Shape.FdGeometry then
          Piece.Fields[I].AssignValue(Shape.Fields[I]);
      Piece.Geometry := Geometry;
      AddPiece(Piece, Effect(Fogs, Kinds[K], True));
      Inc(FFogSplitCount);
    end;
    J := 0;
    for I := 0 to High(Masks) do
      if Masks[I] = Kinds[0] then
      begin
        for K := 0 to 2 do
          Source.FdIndex.Items[J + K] := Source.FdIndex.Items[I * 3 + K];
        Inc(J, 3);
      end;
    Source.FdIndex.Items.Count := J;
    if Kinds[0] <> 0 then
    begin
      AddPiece(Shape, Effect(Fogs, Kinds[0], True));
      FFogOldShapes.Add(Shape);
    end;
  finally
    FreeAndNil(Points);
  end;
end;

procedure TDoom3Map.FogMovingModel(const Scene: TCastleScene);
var
  All: TD3IntArray;
  I: Integer;
begin
  if (Length(FFogBoxes) = 0) or (Scene.RootNode = nil) or FScreenFog then
    Exit;
  SetLength(All, Length(FFogBoxes));
  for I := 0 to High(All) do
    All[I] := I;
  { on the group: skins and wound overlays bring new appearances }
  Scene.RootNode.AddChildren(FogEffect(All, False, 16));
  Inc(FFogEntityCount);
  Scene.ChangedAll;
end;

procedure TDoom3Map.FogShapes(const Root: TX3DNode; const Fogs: TD3IntArray; const TestBoxes: Boolean);
var
  I: Integer;
begin
  if (Length(Fogs) = 0) or FScreenFog then
    Exit;
  FFogShapeFogs := Fogs;
  FFogShapeTest := TestBoxes;
  FFogShapeMoved := not (FFogShapeOrigin.IsPerfectlyZero and
    TMatrix3.PerfectlyEquals(FFogShapeRot, TMatrix3.Identity));
  FFogShapeRoot := nil;
  if Root is TX3DRootNode then
    FFogShapeRoot := TX3DRootNode(Root);
  FFogShapeEffects := specialize TDictionary<String, TEffectNode>.Create;
  FFogNewShapes := TX3DNodeList.Create(False);
  FFogOldShapes := TX3DNodeList.Create(False);
  try
    Root.EnumerateNodes(TShapeNode, @FogShapeNode, False);
    { not while enumerating }
    for I := 0 to FFogNewShapes.Count - 1 do
      FFogShapeRoot.FdChildren.Add(FFogNewShapes[I]);
    for I := 0 to FFogOldShapes.Count - 1 do
      FFogShapeRoot.RemoveChildren(TShapeNode(FFogOldShapes[I]));
  finally
    FreeAndNil(FFogNewShapes);
    FreeAndNil(FFogOldShapes);
    FreeAndNil(FFogShapeEffects);
    FFogShapeRoot := nil;
  end;
end;

const
  { the blend lights a shape gets at most (the first ones whose box
    touches it) }
  BlendSlots = 3;

procedure TDoom3Map.CollectBlendLights;
var
  E: TD3MapEntity;
  Shader, Default: TD3Material;
  Rot: TMatrix3;
  R, O, Corner, Axis, Color: TVector3;
  Box: TBox3D;
  X, Y, Z, N, K: Integer;
  Ctx: TD3ExprContext;
  C: TVector4;
  Falloff: String;

  { a Doom 3 plane (n . p + d) as a plane on CGE points }
  function CgePlane(const Normal: TVector3; const D: Single): TVector4;
  begin
    Result := Vector4(D3ToCge(Normal), D);
  end;

begin
  if GetEnvironmentVariable('CD3_BLEND_LIGHTS') = '0' then
    Exit;
  for E in FMapFile.Entities do
  begin
    if not SameText(E.ClassName_, 'light') or (E.Value('texture') = '') then
      Continue;
    Shader := Decls.Material(E.Value('texture'));
    if (Shader = nil) or not Shader.IsBlendLight or (Shader.StageImage = '') then
      Continue;
    { projected blend lights: not yet }
    if E.HasKey('light_target') then
      Continue;
    R := E.VectorValue('light_radius', Vector3(300, 300, 300));
    if (R.X <= 0) or (R.Y <= 0) or (R.Z <= 0) then
      Continue;
    O := E.LightOrigin;
    Rot := E.LightRotation;
    Box := TBox3D.Empty;
    for X := -1 to 1 do
      for Y := -1 to 1 do
        for Z := -1 to 1 do
          if (X <> 0) and (Y <> 0) and (Z <> 0) then
          begin
            Corner := RotateD3(Rot, Vector3(X * R.X, Y * R.Y, Z * R.Z));
            Box.Include(D3ToCge(O + Corner));
          end;
    Falloff := Shader.LightFalloffImage;
    if Falloff = '' then
    begin
      Default := nil;
      if Decls.HasDecl(dtMaterial, 'lights/defaultpointlight') then
        Default := Decls.Material('lights/defaultpointlight');
      if Default <> nil then
        Falloff := Default.LightFalloffImage;
    end;
    { the stage's color with the light's shader parameters (_color for
      "colored") }
    Ctx := DefaultExprContext;
    Color := E.VectorValue('_color', Vector3(1, 1, 1));
    Ctx.Parms[0] := Color.X;
    Ctx.Parms[1] := Color.Y;
    Ctx.Parms[2] := Color.Z;
    for K := 0 to 11 do
      if E.HasKey('shaderParm' + IntToStr(K)) then
        Ctx.Parms[K] := E.FloatValue('shaderParm' + IntToStr(K));
    C := Shader.EvalLightStageColor(0, Ctx);
    N := Length(FBlendBoxes);
    SetLength(FBlendBoxes, N + 1);
    SetLength(FBlendS, N + 1);
    SetLength(FBlendT, N + 1);
    SetLength(FBlendF, N + 1);
    SetLength(FBlendColors, N + 1);
    SetLength(FBlendImages, N + 1);
    SetLength(FBlendFalloffs, N + 1);
    SetLength(FBlendNames, N + 1);
    SetLength(FBlendModes, N + 1);
    FBlendBoxes[N] := Box;
    { R_DeriveLightData's point light projection: s = 0.5 + x / 2rx,
      t = 0.5 + y / 2ry, the falloff 0.5 + z / 2rz, in the light's axes }
    Axis := RotateD3(Rot, Vector3(1, 0, 0));
    FBlendS[N] := CgePlane(Axis / (2 * R.X), 0.5 - TVector3.DotProduct(Axis, O) / (2 * R.X));
    Axis := RotateD3(Rot, Vector3(0, 1, 0));
    FBlendT[N] := CgePlane(Axis / (2 * R.Y), 0.5 - TVector3.DotProduct(Axis, O) / (2 * R.Y));
    Axis := RotateD3(Rot, Vector3(0, 0, 1));
    FBlendF[N] := CgePlane(Axis / (2 * R.Z), 0.5 - TVector3.DotProduct(Axis, O) / (2 * R.Z));
    FBlendColors[N] := Vector3(Max(0, C.X), Max(0, C.Y), Max(0, C.Z));
    FBlendImages[N] := ImageProgramUrl(Shader.StageImage, ikColor);
    if Falloff <> '' then
      FBlendFalloffs[N] := ImageProgramUrl(Falloff, ikColor)
    else
      FBlendFalloffs[N] := '';
    FBlendNames[N] := E.Name;
    FBlendModes[N] := Shader.StageBlend;
  end;
end;

function TDoom3Map.BlendEffect(const L, Slot: Integer): TEffectNode;

  function Texture(const Url: String): TImageTextureNode;
  begin
    Result := TImageTextureNode.Create;
    Result.SetUrl([Url]);
    Result.RepeatS := False;
    Result.RepeatT := False;
  end;

var
  P, Code, Apply: String;
  Part: TEffectPartNode;
begin
  P := 'd3_blend' + IntToStr(Slot) + '_';
  { zeroclamp: nothing outside the image; "blend add" adds, "blend filter"
    multiplies, "blend blend" mixes by the image's alpha. A light's own
    pass (shadow volumes' additive passes) has it in its base pass. }
  case FBlendModes[L] of
    bmFilter: Apply := '  fragment_color.rgb *= c.rgb;' + LineEnding;
    bmBlend: Apply := '  fragment_color.rgb = mix(fragment_color.rgb, c.rgb, c.a);' + LineEnding;
    else Apply := '  fragment_color.rgb += c.rgb;' + LineEnding;
  end;
  Code :=
    '#ifndef D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#define D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '#endif' + LineEnding +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + LineEnding +
    '#endif' + LineEnding +
    'uniform sampler2D ' + P + 'image;' + LineEnding +
    'uniform sampler2D ' + P + 'falloff;' + LineEnding +
    'uniform vec4 ' + P + 's;' + LineEnding +
    'uniform vec4 ' + P + 't;' + LineEnding +
    'uniform vec4 ' + P + 'f;' + LineEnding +
    'uniform vec3 ' + P + 'color;' + LineEnding +
    'void PLUG_fog_apply(inout vec4 fragment_color, const vec3 normal_eye_fragment)' + LineEnding +
    '{' + LineEnding +
    '#ifndef CASTLE_LIGHT_CONTRIBUTION_ONLY' + LineEnding +
    '  vec4 p = vec4(position_eye_to_world_space(castle_vertex_eye).xyz, 1.0);' + LineEnding +
    '  vec3 st = vec3(dot(p, ' + P + 's), dot(p, ' + P + 't), dot(p, ' + P + 'f));' + LineEnding +
    '  if (any(lessThan(st, vec3(0.0))) || any(greaterThan(st, vec3(1.0)))) return;' + LineEnding +
    { Doom 3's t runs down the image, CGE's up }
    '  vec4 c = texture2D(' + P + 'image, vec2(st.x, 1.0 - st.y));' + LineEnding +
    '  c.rgb *= texture2D(' + P + 'falloff, vec2(st.z, 0.5)).rgb * ' + P + 'color;' + LineEnding +
    Apply +
    '#endif' + LineEnding +
    '}' + LineEnding;
  Result := TEffectNode.Create;
  Result.Language := slGLSL;
  Result.SharedUniforms := True;
  if not LightVolumes then
    Result.FdShaderLibraries.Items.Add('castle-shader:/EyeWorldSpace.glsl');
  Result.AddCustomField(TSFNode.Create(Result, True, P + 'image', [TAbstractTextureNode], Texture(FBlendImages[L])));
  if FBlendFalloffs[L] <> '' then
    Result.AddCustomField(TSFNode.Create(Result, True, P + 'falloff', [TAbstractTextureNode], Texture(FBlendFalloffs[L])))
  else
    Result.AddCustomField(TSFNode.Create(Result, True, P + 'falloff', [TAbstractTextureNode], Texture(FBlendImages[L])));
  Result.AddCustomField(TSFVec4f.Create(Result, True, P + 's', FBlendS[L]));
  Result.AddCustomField(TSFVec4f.Create(Result, True, P + 't', FBlendT[L]));
  Result.AddCustomField(TSFVec4f.Create(Result, True, P + 'f', FBlendF[L]));
  Result.AddCustomField(TSFVec3f.Create(Result, True, P + 'color', FBlendColors[L]));
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := Code;
  Result.SetParts([Part]);
  Inc(FBlendEffectCount);
end;

procedure TDoom3Map.BlendShapes(const Root: TX3DNode; const EntityBox: TBox3D);
begin
  SetLength(FBlendShapeEffects, 0);
  SetLength(FBlendShapeEffects, Length(FBlendBoxes) * BlendSlots);
  FBlendEntityBox := EntityBox;
  Root.EnumerateNodes(TShapeNode, @BlendShapeNode, False);
end;

procedure TDoom3Map.BlendShapeNode(Node: TX3DNode);
var
  Shape: TShapeNode;
  CoordField: TSFNode;
  Points: TVector3List;
  Box: TBox3D;
  I, L, Slot: Integer;
begin
  Shape := Node as TShapeNode;
  if (Shape.Geometry = nil) or (Shape.Appearance = nil) then
    Exit;
  { like the fog: translucent surfaces get none }
  if Shape.Appearance.AlphaMode = amBlend then
    Exit;
  { the shape's own box (an entity's in the world from its frame: with the
    whole entity's box, a large model touching more blend lights than
    slots gave every shape the first ones, le_hell_post's exit room lava
    without the glare light_53914 over it; env CD3_BLEND_SHAPE_BOXES=0) }
  Box := TBox3D.Empty;
  CoordField := Shape.Geometry.CoordField;
  if (CoordField <> nil) and (CoordField.Value is TCoordinateNode) and
     (FBlendEntityBox.IsEmpty or (GetEnvironmentVariable('CD3_BLEND_SHAPE_BOXES') <> '0')) then
  begin
    Points := TCoordinateNode(CoordField.Value).FdPoint.Items;
    for I := 0 to Points.Count - 1 do
      Box.Include(Points.L[I]);
    if not (Box.IsEmpty or FBlendEntityBox.IsEmpty) then
      { CGE (x, y, z) is Doom 3 (x, -z, y) }
      Box := EntityBox(FBlendOrigin, FBlendRot,
        Vector3(Box.Data[0].X, -Box.Data[1].Z, Box.Data[0].Y),
        Vector3(Box.Data[1].X, -Box.Data[0].Z, Box.Data[1].Y));
  end else
  if FBlendEntityBox.IsEmpty then
    Exit
  else
    Box := FBlendEntityBox;
  if Box.IsEmpty then
    Exit;
  Slot := 0;
  for L := 0 to High(FBlendBoxes) do
    if (Slot < BlendSlots) and Box.Collides(FBlendBoxes[L]) then
    begin
      if FBlendShapeEffects[L * BlendSlots + Slot] = nil then
        FBlendShapeEffects[L * BlendSlots + Slot] := BlendEffect(L, Slot);
      Shape.Appearance.FdEffects.Add(FBlendShapeEffects[L * BlendSlots + Slot]);
      Inc(Slot);
    end;
  if Slot > 0 then
    Inc(FBlendShapeCount);
end;

procedure TDoom3Map.BuildFogScenes;
const
  { the box's faces, counterclockwise from outside; corner I has the box's
    max X if I and 1, max Y if I and 2, max Z if I and 4 }
  Faces: array [0..23] of Integer = (
    0, 4, 6, 2,  5, 1, 3, 7,  0, 1, 5, 4,  3, 2, 6, 7,  1, 0, 2, 3,  4, 5, 7, 6);
var
  F, I: Integer;
  Root: TX3DRootNode;
  Shape: TShapeNode;
  Faceset: TIndexedFaceSetNode;
  Coord: TCoordinateNode;
  Material: TUnlitMaterialNode;
  B: TBox3D;
  Indexes: array of Int32;
begin
  SetLength(FFogScenes, Length(FFogBoxes));
  SetLength(Indexes, 30);
  for I := 0 to 5 do
  begin
    for F := 0 to 3 do
      Indexes[I * 5 + F] := Faces[I * 4 + F];
    Indexes[I * 5 + 4] := -1;
  end;
  for F := 0 to High(FFogBoxes) do
  begin
    B := FFogBoxes[F];
    Root := TX3DRootNode.Create;
    { screen fog: the surface behind a face counts only in the box (Doom 3
      fogs the triangles in it), not one in front of the box }
    Root.AddChildren(FogEffect([F], True, Iff(FScreenFog, 8, -1)));
    Coord := TCoordinateNode.Create;
    for I := 0 to 7 do
      Coord.FdPoint.Items.Add(Vector3(
        B.Data[I and 1].X, B.Data[(I shr 1) and 1].Y, B.Data[(I shr 2) and 1].Z));
    Faceset := TIndexedFaceSetNode.Create;
    Faceset.Coord := Coord;
    Faceset.FdCoordIndex.Items.AddRange(Indexes);
    { only the far faces, the ones seen from inside (Doom 3's back sided
      cull) }
    Faceset.Solid := True;
    Faceset.Ccw := False;
    Material := TUnlitMaterialNode.Create;
    { the effect sets the color }
    { blended (the effect sets the alpha) }
    Material.Transparency := 0.5;
    Shape := TShapeNode.Create;
    Shape.Geometry := Faceset;
    Shape.Appearance := TAppearanceNode.Create;
    Shape.Appearance.Material := Material;
    {$if declared(ScreenTexturesLate)}
    if FScreenFog then
    begin
      { after the blended shapes, over every surface: the effect fogs the
        opaque one on the face's ray (the screen's depth) }
      Shape.Appearance.InternalReadsScreenLate := True;
      Shape.Appearance.DepthMode := TDepthModeNode.Create;
      Shape.Appearance.DepthMode.DepthFunc := dmfAlways;
    end;
    {$endif}
    Root.AddChildren(Shape);
    FFogScenes[F] := TCastleScene.Create(nil);
    FFogScenes[F].SetTransient;
    FFogScenes[F].Name := 'Fog' + IntToStr(F);
    FFogScenes[F].Load(Root, True);
    FFogScenes[F].Collides := False;
    FFogScenes[F].Pickable := False;
    FFogScenes[F].CastShadows := False;
    Add(FFogScenes[F]);
    ApplyFog(F);
  end;
end;

procedure TDoom3Map.SetFogVoidFrames(const Frames: Single);
var
  F: TSFFloat;
begin
  for F in FFogFrames do
    if not SameValue(F.Value, Frames, 0.01) then
      F.Send(Frames);
  for F in FVoidAddFrames do
    if not SameValue(F.Value, Frames, 0.01) then
      F.Send(Frames);
  ParticleVoidFrames := Frames;
end;

var
  { env CD3_VOID_ADD (-1: not read yet) }
  VoidAddOn: Integer = -1;

procedure TDoom3Map.VoidAddShapes(const Root: TX3DNode);
begin
  if VoidAddOn < 0 then
    VoidAddOn := Ord(GetEnvironmentVariable('CD3_VOID_ADD') <> '0');
  if (VoidAddOn = 0) or (Root = nil) or not SoftParticlesAvailable then
    Exit;
  Root.EnumerateNodes(TShapeNode, @VoidAddShapeNode, False);
end;

procedure TDoom3Map.VoidAddShapeNode(Node: TX3DNode);
var
  Frames: TSFFloat;
begin
  Frames := VoidAddAppearance(TShapeNode(Node).Appearance);
  if Frames <> nil then
  begin
    FVoidAddFrames := Concat(FVoidAddFrames, [Frames]);
    Inc(FVoidAddCount);
  end;
end;

function TDoom3Map.ParticleVoidAdd(const App: TAppearanceNode): TSFFloat;
begin
  Result := VoidAddAppearance(App);
end;

function TDoom3Map.VoidAddAppearance(const App: TAppearanceNode): TSFFloat;
const
  Code =
    '#ifndef D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#define D3_LIGHT_VOLUME_DECLARATIONS' + LineEnding +
    '#ifndef GL_ES' + LineEnding +
    'varying vec4 castle_vertex_eye;' + LineEnding +
    '#endif' + LineEnding +
    'vec4 position_eye_to_world_space(vec4 position_eye);' + LineEnding +
    '#endif' + LineEnding +
    'uniform sampler2D d3_void_depth;' + LineEnding +
    'uniform float d3_void_frames;' + LineEnding +
    '#ifdef GL_ES' + LineEnding +
    'uniform highp mat4 castle_ProjectionMatrix;' + LineEnding +
    '#else' + LineEnding +
    'uniform mat4 castle_ProjectionMatrix;' + LineEnding +
    '#endif' + LineEnding +
    'void PLUG_fog_apply(inout vec4 fragment_color, const vec3 normal_eye_fragment)' + LineEnding +
    '{' + LineEnding +
    '  vec4 clip = castle_ProjectionMatrix * castle_vertex_eye;' + LineEnding +
    '  if (texture2D(d3_void_depth, clamp(clip.xy / clip.w * 0.5 + 0.5, 0.0, 1.0)).r >= 0.99999)' + LineEnding +
    '    fragment_color.rgb *= d3_void_frames;' + LineEnding +
    '}' + LineEnding;
var
  Effect: TEffectNode;
  Part: TEffectPartNode;
  Screen: TScreenTextureNode;
  Frames: TSFFloat;
begin
  Result := nil;
  if (App = nil) or (App.AlphaMode <> amBlend) or (App.BlendMode = nil) or
     (App.BlendMode.SrcFactor <> bsOne) or (App.BlendMode.DestFactor <> bdOne) then
    Exit;
  Effect := TEffectNode.Create;
  Effect.Language := slGLSL;
  Effect.SharedUniforms := True;
  Screen := TScreenTextureNode.Create;
  (Screen.Field('depth') as TSFBool).Value := True;
  Effect.AddCustomField(TSFNode.Create(Effect, True, 'd3_void_depth', [TAbstractTextureNode], Screen));
  Frames := TSFFloat.Create(Effect, True, 'd3_void_frames', 1);
  Effect.AddCustomField(Frames);
  Part := TEffectPartNode.Create;
  Part.ShaderType := stFragment;
  Part.Contents := Code;
  Effect.SetParts([Part]);
  if not LightVolumes then
    Effect.FdShaderLibraries.Items.Add('castle-shader:/EyeWorldSpace.glsl');
  App.FdEffects.Add(Effect);
  Result := Frames;
end;

procedure TDoom3Map.SetFogLightsOn(const Value: Boolean);
var
  Fog: TEffectNode;
  F: Integer;
begin
  FFogLightsOn := Value;
  for Fog in FFogNodes do
    Fog.Enabled := Value;
  for F := 0 to High(FFogBoxes) do
    ApplyFog(F);
end;

function D3BfgLook: Boolean;
begin
  Result := (D3Fs <> nil) and D3Fs.IsBfg and not D3ClassicMode;
end;

{ A light's "nospecular" key: Doom 3 BFG reads it into renderLight_t but its
  renderer never uses it (its lights all have highlights): only with the
  2004 look (le_exis2's light_54143 lit the inducer's rings without them,
  view 2; env CD3_BFG_NOSPECULAR=1 honours it on BFG data too) }
function LightKeyNoSpecular(const E: TD3MapEntity): Boolean;
begin
  Result := E.BoolValue('nospecular') and
    not (D3BfgLook and (GetEnvironmentVariable('CD3_BFG_NOSPECULAR') <> '1'));
end;

class function TDoom3Map.DataLightScale: Single;
begin
  Result := 1;
  if D3BfgLook then
  begin
    if BfgLightScale < 0 then
      BfgLightScale := StrToFloatDef(GetEnvironmentVariable('CD3_BFG_LIGHTSCALE'), 1.5);
    Result := BfgLightScale;
  end;
end;

function TDoom3Map.EffectiveLightScale: Single;
begin
  Result := FLightScale * DataLightScale;
end;

var
  { env CD3_BASE_LIGHT: the 2004 game's r_lightScale, -1 until read }
  BaseLightIntensity: Single = -1;

function TDoom3Map.LightIntensity: Single;
begin
  if BaseLightIntensity < 0 then
    BaseLightIntensity := StrToFloatDef(GetEnvironmentVariable('CD3_BASE_LIGHT'), 2);
  Result := BaseLightIntensity * EffectiveLightScale;
end;

function TDoom3Map.PointLightProfile(const ShaderName: String): TD3LightProfile;
var
  Shader: TD3Material;
  ProjectionImage, FalloffImage: String;
begin
  PointLightImages(ShaderName, Shader, ProjectionImage, FalloffImage);
  Result := LightProfile(ProjectionImage, FalloffImage, False);
end;

procedure TDoom3Map.PointLightImages(const ShaderName: String; out Shader: TD3Material;
  out ProjectionImage, FalloffImage: String);
begin
  Shader := nil;
  if (ShaderName <> '') and Decls.HasDecl(dtMaterial, ShaderName) then
    Shader := Decls.Material(ShaderName);
  if (Shader <> nil) and not Shader.Defined then
    Shader := nil;
  if (Shader = nil) and Decls.HasDecl(dtMaterial, 'lights/defaultpointlight') then
    Shader := Decls.Material('lights/defaultpointlight');
  ProjectionImage := '';
  FalloffImage := '';
  if Shader <> nil then
  begin
    ProjectionImage := Shader.StageImage;
    FalloffImage := Shader.LightFalloffImage;
  end;
  if (FalloffImage = '') and Decls.HasDecl(dtMaterial, 'lights/defaultpointlight') then
    FalloffImage := Decls.Material('lights/defaultpointlight').LightFalloffImage;
end;

procedure TDoom3Map.AddDynamicLightImages;
var
  Names: TStringList;
  I, J: Integer;
  Fx: TD3FxDecl;
  E: TD3MapEntity;
  Shader: TD3Material;
  P, F: String;
  Def: TStringList;
  Before, FxLights, ProjectileLights: Integer;
  T0: TTimerResult;

  procedure AddShader(const ShaderName: String);
  begin
    PointLightImages(ShaderName, Shader, P, F);
    LightAtlasAdd(P);
    LightAtlasAdd(F);
  end;

begin
  FDynamicLightTiles := 0;
  FDynamicLightMisses := 0;
  if not LightAtlasOn then
    Exit;
  T0 := Timer;
  Before := LightAtlasNames;
  FxLights := 0;
  ProjectileLights := 0;
  { the muzzle flash, FX and script lights without a shader }
  AddShader('');
  { the FX decls' lights (weapons', projectiles', the map's fx entities) }
  Names := Decls.DeclNames(dtFx);
  try
    for I := 0 to Names.Count - 1 do
    begin
      Fx := FxDecl(Names[I]);
      if Fx = nil then
        Continue;
      for J := 0 to Fx.Actions.Count - 1 do
        if (Fx.Actions[J].Kind = fxLight) and (Fx.Actions[J].Data <> '') then
        begin
          AddShader(Fx.Actions[J].Data);
          Inc(FxLights);
        end;
    end;
  finally
    Names.Free;
  end;
  { the weapons' muzzle flash shaders (mtr_flashShader), the projectiles'
    flying and explosion lights (mtr_light_shader with light_radius,
    mtr_explode_light_shader with explode_light_radius) }
  Names := Decls.DeclNames(dtEntityDef);
  try
    for I := 0 to Names.Count - 1 do
      if Copy(Names[I], 1, 7) = 'weapon_' then
      begin
        Def := Decls.EntityDef(Names[I]);
        if (Def <> nil) and (Def.Values['mtr_flashShader'] <> '') then
          AddShader(Def.Values['mtr_flashShader']);
      end else
      if Copy(Names[I], 1, 11) = 'projectile_' then
      begin
        Def := Decls.EntityDef(Names[I]);
        if Def = nil then
          Continue;
        if StrToFloatDef(Def.Values['light_radius'], 0) > 0 then
        begin
          AddShader(Def.Values['mtr_light_shader']);
          Inc(ProjectileLights);
        end;
        if StrToFloatDef(Def.Values['explode_light_radius'], 0) > 0 then
        begin
          AddShader(Def.Values['mtr_explode_light_shader']);
          Inc(ProjectileLights);
        end;
      end;
  finally
    Names.Free;
  end;
  { the envirosuit's light (Resurrection of Evil) }
  Def := Decls.EntityDef('envirosuit_light');
  if (Def <> nil) and (Def.Values['texture'] <> '') then
    LightAtlasAdd(Def.Values['texture']);
  { shaders the map's entities name (lights scripts spawn or change) }
  for E in FMapFile.Entities do
    if (E.Value('texture') <> '') and not SameText(E.ClassName_, 'light') then
      AddShader(E.Value('texture'));
  WritelnLog('Doom3Level', 'Dynamic light images: %d added to the atlas (%d FX lights, %d projectile lights; %.2f s)',
    [LightAtlasNames - Before, FxLights, ProjectileLights, TimerSeconds(Timer, T0)]);
end;

function TDoom3Map.SetDynamicLightImageNames(const ALight: TCastlePointLight;
  const ProjectionImage, FalloffImage: String): Boolean;
var
  Node: TAbstractLightNode;
  Tile, FTile: TVector4;
begin
  Node := ALight.InternalLightNode;
  Tile := TVector4.Zero;
  FTile := TVector4.Zero;
  if LightImages and LightAtlasOn then
  begin
    Tile := LightAtlasTile(ProjectionImage);
    FTile := LightAtlasTile(FalloffImage);
    if (ProjectionImage <> '') and (Copy(ProjectionImage, 1, 1) <> '_') and (Tile.Z <= 0) then
    begin
      Inc(FDynamicLightMisses);
      if FDynamicLightMisses <= 5 then
        WritelnLog('Doom3Level', 'Dynamic light image not in the atlas (the profile instead): "%s"', [ProjectionImage]);
    end else
    if Tile.Z > 0 then
      Inc(FDynamicLightTiles);
  end;
  SetLightTile(Node, Tile);
  SetLightFalloffTile(Node, FTile);
  Result := Tile.Z > 0;
end;

function TDoom3Map.SetDynamicLightImages(const ALight: TCastlePointLight; const ShaderName: String): Boolean;
var
  Shader: TD3Material;
  P, F: String;
  D: TD3DynamicLight;
begin
  PointLightImages(ShaderName, Shader, P, F);
  Result := SetDynamicLightImageNames(ALight, P, F);
  { the stage's texture matrix as it starts }
  if Result and (Shader <> nil) then
    SetLightTexMatrix(ALight.InternalLightNode,
      TD3Material.TexMatrix(Shader.StageTexOps, DefaultExprContext), Shader.StageZeroClamp)
  else
    SetLightTexMatrix(ALight.InternalLightNode, TMatrix4.Identity);
  { its shader's color and texture matrix from now on (the time starts
    now, like Doom 3's lights made with SHADERPARM_TIMEOFFSET -time) }
  D := DynamicLightOf(ALight);
  if D = nil then
  begin
    D := TD3DynamicLight.Create;
    D.Light := ALight;
    D.Color := ALight.Color;
    D.Scale := ALight.Intensity;
    ALight.FreeNotification(Self);
    FDynamicLights.Add(D);
  end;
  D.Shader := Shader;
  D.Start := FTime;
  D.Tiled := Result;
  D.ColorAnimated := (Shader <> nil) and (Shader.StageColorAnimated or
    ((Shader.StageCondition <> nil) and Shader.StageCondition.UsesTime));
  D.TexAnimated := Result and (Shader <> nil) and TD3Material.TexOpsAnimated(Shader.StageTexOps);
end;

function TDoom3Map.DynamicLightVolume(const ALight: TCastlePointLight; const OriginD3: TVector3;
  const Radius: Single; const Profile: TD3LightProfile): Boolean;
var
  R: Single;
  OwnEffect: TD3SharedLightEffects;
begin
  Result := LightVolumes and SharedLightEffects and SharedLightEffectsAvailable and
    (FSharedLightEffects[lsRound, False] <> nil);
  if not Result then
    Exit;
  R := Max(1, Radius);
  { like the map's light volumes: no attenuation, the radius (the box's
    corner) only bounds which shapes get the light }
  ALight.Attenuation := Vector3(1, 0, 0);
  ALight.RadiusFalloff := False;
  ALight.Radius := R * Sqrt(3) + 1;
  { an Effect of its own with the same code (the light's node is in its own
    scene, and an X3D node must not be in two): CGE shares the programs of
    Effects with equal code and no interface declarations }
  FillChar(OwnEffect, SizeOf(OwnEffect), 0);
  SetLightVolume(ALight.InternalLightNode, OwnEffect, 0,
    PointLightMatrix(OriginD3, TMatrix3.Identity, Vector3(R, R, R)), Profile);
end;

function TDoom3Map.DynamicLightVolumeMatrix(const ALight: TCastlePointLight; const M: TMatrix4;
  const Radius: Single; const Profile: TD3LightProfile): Boolean;
var
  OwnEffect: TD3SharedLightEffects;
begin
  Result := LightVolumes and SharedLightEffects and SharedLightEffectsAvailable and
    (FSharedLightEffects[lsRound, False] <> nil);
  if not Result then
    Exit;
  ALight.Attenuation := Vector3(1, 0, 0);
  ALight.RadiusFalloff := False;
  ALight.Radius := Max(1, Radius);
  FillChar(OwnEffect, SizeOf(OwnEffect), 0);
  SetLightVolume(ALight.InternalLightNode, OwnEffect, 0, M, Profile);
end;

procedure TDoom3Map.MoveDynamicLightVolumeMatrix(const ALight: TCastlePointLight; const M: TMatrix4;
  const Radius: Single);
begin
  if ALight.InternalLightNode.Field('d3_light_matrix_') = nil then
    Exit;
  ALight.Radius := Max(1, Radius);
  SetLightVolumeMatrix(ALight.InternalLightNode, M);
end;

procedure TDoom3Map.MoveDynamicLightVolume(const ALight: TCastlePointLight; const OriginD3: TVector3;
  const Radius: Single);
var
  R: Single;
begin
  if ALight.InternalLightNode.Field('d3_light_matrix_') = nil then
    Exit;
  R := Max(1, Radius);
  ALight.Radius := R * Sqrt(3) + 1;
  SetLightVolumeMatrix(ALight.InternalLightNode,
    PointLightMatrix(OriginD3, TMatrix3.Identity, Vector3(R, R, R)));
end;

function TDoom3Map.LightShaderColor(const I: Integer): TVector3;
var
  C1, C2: TVector3;
begin
  if FLights[I].Shader = nil then
    Exit(Vector3(FLights[I].Parms.Parms[0], FLights[I].Parms.Parms[1], FLights[I].Parms.Parms[2]) *
      LightStrength(I) * FLights[I].Tint);
  { each stage adds its light: the color is their sum (the shader shares
    it out between the stages' images, SetLightStageWeights) }
  LightStageColors(I, C1, C2);
  Result := (C1 + C2) * LightStrength(I) * FLights[I].Tint;
end;

procedure TDoom3Map.LightStageColors(const I: Integer; out C1, C2: TVector3);
var
  Ctx: TD3ExprContext;
  C: TVector4;
  Shader: TD3Material;
  K, StageCount, S1, S2: Integer;
  CK: TVector3;
begin
  C1 := TVector3.Zero;
  C2 := TVector3.Zero;
  Shader := FLights[I].Shader;
  if Shader = nil then
    Exit;
  Ctx := LightExprContext(I);
  { a stage whose "if" condition is false adds nothing (breakable lights:
    "if ( parm7 == 0 )" lit, "if ( parm7 != 0 )" broken; d3xp's tw_scan_1
    picks one of 3 stages by parm7): the first two that are on are drawn }
  StageCount := Shader.LightStageCount;
  S1 := -1;
  S2 := -1;
  for K := 0 to StageCount - 1 do
    if Shader.LightStageOn(K, Ctx) then
    begin
      C := Shader.EvalLightStageColor(K, Ctx);
      CK := Vector3(Max(0, C.X), Max(0, C.Y), Max(0, C.Z));
      if S1 < 0 then
      begin
        S1 := K;
        C1 := CK;
      end else
      begin
        if S2 < 0 then
          S2 := K;
        C2 := C2 + CK;
      end;
    end;
  if S1 < 0 then
    S1 := 0;
  if (S1 <> FLights[I].Slot1) or (S2 <> FLights[I].Slot2) then
  begin
    FLights[I].Slot1 := S1;
    FLights[I].Slot2 := S2;
    ApplyLightSlots(I);
  end;
end;

procedure TDoom3Map.ApplyLightSlots(const I: Integer);
begin
  FLights[I].Tile := TVector4.Zero;
  FLights[I].Tile2 := TVector4.Zero;
  if FLights[I].Slot1 < Length(FLights[I].StageTiles) then
    FLights[I].Tile := FLights[I].StageTiles[FLights[I].Slot1];
  if (FLights[I].Slot2 >= 0) and (FLights[I].Slot2 < Length(FLights[I].StageTiles)) then
    FLights[I].Tile2 := FLights[I].StageTiles[FLights[I].Slot2];
  { a light that shows its image: the slots' images and texture matrices }
  if (FLights[I].Node <> nil) and LightImages and LightAtlasOn and
     (Length(FLights[I].StageTiles) > 1) then
  begin
    SetLightTile(FLights[I].Node, FLights[I].Tile);
    UpdateLightTexMatrix(I);
  end;
end;

procedure TDoom3Map.SetLightStageTiles(const I: Integer);
var
  K: Integer;
begin
  if FLights[I].Shader <> nil then
    SetLength(FLights[I].StageTiles, Max(1, FLights[I].Shader.LightStageCount))
  else
    SetLength(FLights[I].StageTiles, 1);
  FLights[I].StageTiles[0] := LightAtlasTile(FLights[I].ProjectionImage);
  for K := 1 to High(FLights[I].StageTiles) do
    FLights[I].StageTiles[K] := LightAtlasTile(FLights[I].Shader.LightStageImage(K));
  FLights[I].Tile := TVector4.Zero;
  FLights[I].Tile2 := TVector4.Zero;
  if FLights[I].Slot1 < Length(FLights[I].StageTiles) then
    FLights[I].Tile := FLights[I].StageTiles[FLights[I].Slot1];
  if (FLights[I].Slot2 >= 0) and (FLights[I].Slot2 < Length(FLights[I].StageTiles)) then
    FLights[I].Tile2 := FLights[I].StageTiles[FLights[I].Slot2];
end;

procedure TDoom3Map.SetLightStages(const I: Integer);
var
  Shader: TD3Material;
  K: Integer;
  C1, C2: TVector3;
begin
  Shader := FLights[I].Shader;
  FLights[I].Animated := False;
  FLights[I].TexAnimated := False;
  FLights[I].Slot1 := 0;
  FLights[I].Slot2 := -1;
  if Shader <> nil then
  begin
    for K := 0 to Shader.LightStageCount - 1 do
    begin
      if Shader.LightStageAnimated(K) then
        FLights[I].Animated := True;
      if TD3Material.TexOpsAnimated(Shader.LightStageTexOps(K)) then
        FLights[I].TexAnimated := True;
    end;
    { the slots of the stages that are on now }
    if Shader.LightStageCount > 1 then
      FLights[I].Slot2 := 1;
    LightStageColors(I, C1, C2);
  end;
end;

function TDoom3Map.LightExprContext(const I: Integer): TD3ExprContext;
begin
  Result := FLights[I].Parms;
  { the game time as it is: Doom 3 passes it to light shaders without the
  time offset (shaderParm4, SHADERPARM_TIMEOFFSET), which the shaders add
  themselves (flashtable[Parm4 + time * .25]); env CD3_LIGHT_TIME_OFFSET=old
  subtracts it as before }
  if LightTimeOffsetOld then
    Result.Time := FTime - FLights[I].Parms.Parms[4]
  else
    Result.Time := FTime;
end;

procedure TDoom3Map.ApplyLightColor(const I: Integer; const C: TVector3);
var
  M, Base: Single;
  Node: TAbstractPunctualLightNode;
  C1, C2, Sum, W1, W2: TVector3;
  K: Integer;
begin
  if FLights[I].Fog >= 0 then
  begin
    ApplyFog(FLights[I].Fog);
    Exit;
  end;
  FLights[I].Color := C;
  Node := FLights[I].Node;
  { X3D colors are 0..1: brighter colors raise the intensity }
  M := Max(1, Max(C.X, Max(C.Y, C.Z)));
  Node.Color := C / M;
  { two stages: each one's share of the color, per channel }
  if (FLights[I].Shader <> nil) and (FLights[I].Shader.LightStageCount > 1) then
  begin
    LightStageColors(I, C1, C2);
    Sum := C1 + C2;
    for K := 0 to 2 do
      if Sum.Data[K] > 0 then
      begin
        W1.Data[K] := C1.Data[K] / Sum.Data[K];
        W2.Data[K] := C2.Data[K] / Sum.Data[K];
      end else
      begin
        W1.Data[K] := 0.5;
        W2.Data[K] := 0.5;
      end;
    SetLightStageWeights(Node, W1, W2);
  end;
  if (FLights[I].Shader <> nil) and FLights[I].Shader.IsAmbientLight then
  begin
    Node.Intensity := 0;
    Node.AmbientIntensity := M * DataLightScale;
  end else
  begin
    Base := LightIntensity;
    Node.Intensity := Base * M;
    Node.AmbientIntensity := 0;
  end;
  if FLights[I].ClosedOff then
  begin
    Node.Intensity := 0;
    Node.AmbientIntensity := 0;
  end;
end;

procedure TDoom3Map.BuildLightAreas;
var
  I, J: Integer;
  BspAreas: TD3AreaList;
  Flowed: TD3IntArray;
  FlowLights, FlowCut: Integer;
  C0, C1: TVector3;

  function InFlow(const A: Integer): Boolean;
  var
    K: Integer;
  begin
    for K := 0 to High(Flowed) do
      if Flowed[K] = A then
        Exit(True);
    Result := False;
  end;

begin
  FPortals := TD3PortalVisibility.Create(FProc);
  WritelnLog('Doom3Level', 'Portals: %d between %d areas, the sides of %d known',
    [FPortals.PortalCount, FPortals.AreaCount, FPortals.KnownSideCount]);
  FlowLights := 0;
  FlowCut := 0;
  for I := 0 to High(FLights) do
  begin
    { like Doom 3, a light belongs to all areas its volume touches (its
      origin is often inside the fixture, outside any area) }
    BspAreas := FProc.BoxAreas(FLights[I].VolumeMin, FLights[I].VolumeMax);
    FLights[I].OriginArea := AreaAt(FLights[I].Location);
    FLights[I].CenterArea := FLights[I].OriginArea;
    FLights[I].AreasLocation := FLights[I].Location;
    { R_CreateLightRefs: a light with a precomputed shadow volume reaches
      only the areas it flows into through portals from its center
      (FlowLightThroughPortals); its shadow darkens the rest in Doom 3,
      and here only one light casts shadows. Env CD3_LIGHT_PORTAL_FLOW=0:
      every light gets all the areas its volume touches. }
    Flowed := nil;
    if (FLights[I].OriginArea >= 0) and (GetEnvironmentVariable('CD3_LIGHT_PORTAL_FLOW') <> '0') and
       (FProc.FindShadowModel('_prelight_' + FLights[I].Entity.Name) <> nil) then
    begin
      C0 := D3ToCge(FLights[I].VolumeMin);
      C1 := D3ToCge(FLights[I].VolumeMax);
      Flowed := FPortals.LightFlowAreas(FLights[I].Location, FLights[I].OriginArea,
        Vector3(Min(C0.X, C1.X), Min(C0.Y, C1.Y), Min(C0.Z, C1.Z)),
        Vector3(Max(C0.X, C1.X), Max(C0.Y, C1.Y), Max(C0.Z, C1.Z)));
      Inc(FlowLights);
    end;
    FLights[I].Areas := nil;
    for J := 0 to High(BspAreas) do
      if (Flowed = nil) or InFlow(BspAreas[J]) then
      begin
        SetLength(FLights[I].Areas, Length(FLights[I].Areas) + 1);
        FLights[I].Areas[High(FLights[I].Areas)] := BspAreas[J];
      end else
        Inc(FlowCut);
    if (FLights[I].OriginArea < 0) and (Length(FLights[I].Areas) > 0) then
      FLights[I].OriginArea := FLights[I].Areas[0];
  end;
  WritelnLog('Doom3Level', 'Light areas: %d lights with a precomputed shadow flow through portals, %d light areas fewer',
    [FlowLights, FlowCut]);
end;

procedure TDoom3Map.BuildWorld;
var
  Root, RootNonSolid, LightRoot: TX3DRootNode;
  I, Area: Integer;
  M: TD3ProcModel;
  Surf: TD3ProcSurface;
  Sprites, J: Integer;
  AreaBox: TBox3D;

begin
  { one solid and one non-solid scene per area, so portal visibility can
    hide areas; shapes stay per material inside them }
  SetLength(FAreaScenes, FProc.NumAreas);
  SetLength(FAreaNonSolid, FProc.NumAreas);
  SetLength(FAreaSkySwitches, FProc.NumAreas);
  CollectFogLights;
  CollectBlendLights;
  { before the areas: their surfaces are split by the lights they reach }
  LightRoot := TX3DRootNode.Create;
  BuildLights(LightRoot);
  BuildLightAreas;
  FCrowdedSurfaces := 0;
  FCrowdedPieces := 0;
  SetLength(FAreaFogs, FProc.NumAreas);
  SetLength(FFogAreas, Length(FFogBoxes));
  { like any light, a fog light belongs to the areas its box reaches in
    the BSP (R_CreateLightRefs); the surfaces' boxes below add more }
  for I := 0 to High(FFogBoxes) do
    FFogAreas[I] := BoxAreas(Self, FFogBoxes[I]);
  for I := 0 to FProc.ModelCount - 1 do
  begin
    M := FProc.Model(I);
    Area := M.AreaIndex;
    if (Area < 0) or (Area >= FProc.NumAreas) then
      Continue;
    Root := TX3DRootNode.Create;
    RootNonSolid := TX3DRootNode.Create;
    Sprites := SpriteCount;
    SplitCrowdedSurfaces(M, Area);
    BuildProcModel(M, Root, RootNonSolid);
    VoidAddShapes(Root);
    VoidAddShapes(RootNonSolid);
    BuildAreaSkyScene(Area, Root);
    for Surf in M.Surfaces do
      if Decls.Material(Surf.Material).SkyCubeMap <> '' then
      begin
        if FSkyMaterial = '' then
          FSkyMaterial := Surf.Material;
        if Length(FAreaSkies) < FProc.NumAreas then
          SetLength(FAreaSkies, FProc.NumAreas);
        FAreaSkies[Area] := Surf.Material;
        Break;
      end;
    AddLightLibrary(Root);
    AddLightLibrary(RootNonSolid);
    { the area's surfaces a fog light touches get its fog, translucent ones
      not (FogShapeNode) }
    if Length(FFogBoxes) > 0 then
    begin
      AreaBox := TBox3D.Empty;
      for Surf in M.Surfaces do
        for J := 0 to High(Surf.Vertexes) do
          AreaBox.Include(D3ToCge(Surf.Vertexes[J].Position));
      for J := 0 to High(FFogBoxes) do
        if AreaBox.Collides(FogReachBox(J)) then
        begin
          SetLength(FFogAreas[J], Length(FFogAreas[J]) + 1);
          FFogAreas[J][High(FFogAreas[J])] := Area;
        end;
      FAreaFogs[Area] := BoxFogs(AreaBox);
      FogShapes(Root, FAreaFogs[Area]);
      FogShapes(RootNonSolid, FAreaFogs[Area]);
    end;
    if Length(FBlendBoxes) > 0 then
    begin
      BlendShapes(Root, TBox3D.Empty);
      BlendShapes(RootNonSolid, TBox3D.Empty);
    end;

    FAreaScenes[Area] := TD3Scene.Create(nil);
    FAreaScenes[Area].SetTransient;
    FAreaScenes[Area].Name := 'Area' + IntToStr(Area);
    FAreaScenes[Area].Load(Root, True);
    FAreaScenes[Area].PreciseCollisions := True;
    { area geometry isn't closed (and is big): it receives shadows only }
    FAreaScenes[Area].CastShadows := False;
    Add(FAreaScenes[Area]);

    FAreaNonSolid[Area] := TD3Scene.Create(nil);
    FAreaNonSolid[Area].SetTransient;
    FAreaNonSolid[Area].Name := 'AreaNonSolid' + IntToStr(Area);
    FAreaNonSolid[Area].Load(RootNonSolid, True);
    FAreaNonSolid[Area].Collides := False;
    FAreaNonSolid[Area].Pickable := False;
    FAreaNonSolid[Area].CastShadows := False;
    { billboards turn to the camera only when the scene processes events }
    FAreaNonSolid[Area].ProcessEvents := SpriteCount <> Sprites;
    Add(FAreaNonSolid[Area]);
  end;

  BuildSkyScene;

  FLightScene := TD3Scene.Create(nil);
  FLightScene.SetTransient;
  FLightScene.Name := 'Lights';
  { the shadow maps' views (when ShadowMaps) }
  FLightScene.ShadowMapsDefaultSize := FShadowMapSize;
  FLightScene.Load(LightRoot, True);
  FLightScene.CastGlobalLights := True;
  FLightScene.Collides := False;
  FLightScene.Pickable := False;
  FLightScene.CastShadows := False;
  Add(FLightScene);
  FreeAndNil(FAllGlobalLights);
  BuildFogScenes;
  if FCrowdedSurfaces > 0 then
    WritelnLog('Doom3Level', 'Surfaces with over %d lights: %d, split into %d (at most %d lights each are drawn)',
      [D3CrowdedLights, FCrowdedSurfaces, FCrowdedPieces, D3MaxLightsPerShape]);
  if FVoidAddCount > 0 then
    WritelnLog('Doom3Level', 'Additive shapes adding the frames over the void: %d', [FVoidAddCount]);
end;

function TDoom3Map.SkyMaterials: TStringArray;
var
  S, Known: String;
  Found: Boolean;
begin
  Result := nil;
  if FSkyMaterial = '' then
    Exit;
  Result := [FSkyMaterial];
  for S in FAreaSkies do
    if S <> '' then
    begin
      Found := False;
      for Known in Result do
        Found := Found or SameText(Known, S);
      if not Found then
        Result := Concat(Result, [S]);
    end;
end;

function TDoom3Map.VisibleSky(const Current: String): String;
var
  I: Integer;
begin
  Result := '';
  if (FPortals = nil) or (FAreaSkies = nil) then
    Exit;
  if Between(FLastViewArea, 0, High(FAreaSkies)) and Between(FLastViewArea, 0, High(FPortals.AreaVisible)) and
     FPortals.AreaVisible[FLastViewArea] then
    Result := FAreaSkies[FLastViewArea];
  if Result <> '' then
    Exit;
  for I := 0 to Min(High(FAreaSkies), High(FPortals.AreaVisible)) do
    if FPortals.AreaVisible[I] and (FAreaSkies[I] <> '') then
    begin
      if SameText(FAreaSkies[I], Current) then
        Exit(Current);
      if Result = '' then
        Result := FAreaSkies[I];
    end;
end;

class function TDoom3Map.SkyboxUrls(const Material: String; out Urls: TCastleStringArray6): Boolean;
const
  { Doom 3 cameraCubeMap suffixes for CGE's +X, -X, +Y, -Y, +Z, -Z:
    Doom 3 +X is CGE +X, Doom 3 +Z (up) is CGE +Y, Doom 3 +Y (left) is
    CGE -Z. CGE's background draws TexturePositiveZ ("front") at -Z. }
  CameraSuffixes: array [0..5] of String = ('_forward', '_back', '_up', '_down', '_left', '_right');
  { CubeFace transforms of the camera images for CGE's faces: the sides
    fit as they are; Doom 3's _up has _forward along its bottom edge and
    _left along its left one, CGE's top face wants the front face (-Z,
    Doom 3's left) along its bottom edge: a quarter turn counter-clockwise
    (transposed, flipped top to bottom); _down a quarter turn clockwise
    (transposed, flipped left to right). Found from the images' matching
    edges (game/commoutside's env/cloudy). }
  SkyFaceTransforms: array [0..5] of Integer = (0, 0, 6, 5, 0, 0);
  CubeSuffixes: array [0..5] of String = ('_px', '_nx', '_pz', '_nz', '_py', '_ny');
var
  M: TD3Material;
  I: Integer;
  F, FaceName: String;
  Transforms: array [0..5] of Integer;
  Parts: TStringArray;
  Tint: TVector3;
  Tinted: Boolean;
begin
  Result := False;
  if Material = '' then
    Exit;
  M := Decls.Material(Material);
  Tint := Vector3(1, 1, 1);
  { Doom 3 BFG's skybox and wobblesky programs don't read the stage's color
    (mars_city1's sky, 0.75 in the 2004 game) }
  for I := 0 to 2 do
    if (M.SkyColorExpr[I] <> nil) and not D3BfgLook then
      Tint.Data[I] := EnsureRange(M.SkyColorExpr[I].Eval(SurfaceContext(0)), 0, 1);
  Tinted := not TVector3.PerfectlyEquals(Tint, Vector3(1, 1, 1));
  { the faces' flips (CubeFace, castlecubeface); env CD3_SKY_FACES
    "a,b,c,d,e,f" to try others }
  for I := 0 to 5 do
    Transforms[I] := SkyFaceTransforms[I];
  if GetEnvironmentVariable('CD3_SKY_FACES') <> '' then
  begin
    Parts := GetEnvironmentVariable('CD3_SKY_FACES').Split([',']);
    for I := 0 to Min(5, High(Parts)) do
      Transforms[I] := StrToIntDef(Trim(Parts[I]), 0);
  end;
  for I := 0 to 5 do
  begin
    if M.SkyCameraCubeMap then
      FaceName := M.SkyCubeMap + CameraSuffixes[I]
    else
      FaceName := M.SkyCubeMap + CubeSuffixes[I];
    F := FindImageFile(FaceName);
    if F = '' then
      Exit;
    if Tinted then
      Urls[I] := ImageProgramUrl(Format('castlecubeface(%d, %s, %s, %s, %s)',
        [Iff(M.SkyCameraCubeMap, Transforms[I], 0), FaceName, FloatToStrDot(Tint.X),
         FloatToStrDot(Tint.Y), FloatToStrDot(Tint.Z)]), ikColor)
    else
    if M.SkyCameraCubeMap and (Transforms[I] <> 0) then
      Urls[I] := ImageProgramUrl(Format('castlecubeface(%d, %s)', [Transforms[I], FaceName]), ikColor)
    else
      Urls[I] := D3FsUrl(F);
  end;
  Result := True;
end;

function TDoom3Map.AreaScene(const I: Integer): TCastleScene;
begin
  if (I >= 0) and (I <= High(FAreaScenes)) then
    Result := FAreaScenes[I]
  else
    Result := nil;
end;

function TDoom3Map.AreaNonSolidScene(const I: Integer): TCastleScene;
begin
  if (I >= 0) and (I <= High(FAreaNonSolid)) then
    Result := FAreaNonSolid[I]
  else
    Result := nil;
end;

function TDoom3Map.VisibleAreaCount: Integer;
begin
  if FPortals <> nil then
    Result := FPortals.VisibleCount
  else
    Result := 0;
end;

{ Areas a world-space box touches: its corners and center. }
function BoxAreas(const Map: TDoom3Map; const Box: TBox3D): TD3IntArray;
var
  I, A, K, P2, Side: Integer;
  D3Min, D3Max, C0, C1: TVector3;
  BspAreas: TD3AreaList;
  Known: Boolean;
begin
  Result := nil;
  if Box.IsEmpty then
    Exit;
  { all areas the box touches (the box pushed down the BSP tree), in Doom 3
    coordinates: a model mostly inside a wall (an elevator in its shaft)
    may have few of its points in an area }
  C0 := CgeToD3(Box.Data[0]);
  C1 := CgeToD3(Box.Data[1]);
  for I := 0 to 2 do
  begin
    D3Min.Data[I] := Min(C0.Data[I], C1.Data[I]);
    D3Max.Data[I] := Max(C0.Data[I], C1.Data[I]);
  end;
  if Map.Proc <> nil then
  begin
    BspAreas := Map.Proc.BoxAreas(D3Min, D3Max);
    SetLength(Result, Length(BspAreas));
    for I := 0 to High(BspAreas) do
      Result[I] := BspAreas[I];
  end;
  { an entity in a portal (a door) belongs to the areas on both sides }
  if Map.Portals <> nil then
    for P2 in Map.Portals.PortalsInBox(Box.Grow(16)) do
      for Side := 0 to 1 do
      begin
        A := Map.Portals.PortalArea(P2, Side);
        if A < 0 then
          Continue;
        Known := False;
        for K := 0 to High(Result) do
          if Result[K] = A then
            Known := True;
        if not Known then
          Result := Concat(Result, [A]);
      end;
end;

function AnyAreaVisible(const Portals: TD3PortalVisibility; const Areas: TD3IntArray): Boolean;
var
  A: Integer;
begin
  if Length(Areas) = 0 then
    Exit(True);
  for A in Areas do
    if (A >= 0) and (A <= High(Portals.AreaVisible)) and Portals.AreaVisible[A] then
      Exit(True);
  Result := False;
end;

procedure TDoom3Map.UpdateVisibility(const Camera: TCastleCamera);
var
  Planes: array [0..3] of TVector4;
  P: TFrustumPlane;
  I: Integer;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Area, ViewArea, L: Integer;
  On, WorldPrelit: Boolean;
  Pos: TVector3;
begin
  ViewArea := -1;
  if Camera <> nil then
  begin
    FGuiViewKnown := True;
    FGuiViewPos := Camera.WorldTranslation;
    FGuiFrustum := Camera.Frustum;
    Camera.GetWorldView(Pos, FGuiViewDir, FGuiViewUp);
  end;
  if FPortals = nil then
    Exit;
  if FPortalCulling and (Camera <> nil) then
  begin
    for P := fpLeft to fpTop do
      Planes[Ord(P)] := Camera.Frustum.Planes[P];
    { Outside every area (in a wall, noclip, a cinematic camera outside
      the world), Doom 3 draws everything (OutsideAllAreas). Without
      OutsideAllAreas: what the area next to the eye (within 96 units)
      or the last area the view was in sees. }
    if FOutsideAllAreas then
      Area := AreaAt(Camera.WorldTranslation)
    else
      Area := NearAreaAt(Camera.WorldTranslation);
    ViewArea := Area;
    if Area >= 0 then
    begin
      FLastViewArea := Area;
      FPortals.Compute(Camera.WorldTranslation, Area, Planes);
    end else
    if FOutsideAllAreas then
      FPortals.AllVisible
    else
      FPortals.Compute(Camera.WorldTranslation, FLastViewArea, Planes);
  end else
    FPortals.AllVisible;

  UpdateBrushAreas;
  ApplyAreaVisibility;
  if (ViewArea < 0) and (Camera <> nil) then
    HideFogsWithoutSurfaces(Camera.Frustum);
  UpdateClosedLights(ViewArea);
  if Camera <> nil then
  begin
    UpdateShadowLight(Camera.WorldTranslation);
    { "deform tube" surfaces turn to face the view }
    UpdateViewDeforms(Camera.WorldTranslation);
    UpdateBeams(Camera.WorldTranslation);
  end;
  { The world's shadow from a light with a precomputed volume is that volume
    only, in Doom 3: the .cm brushes (clip shapes that only approximate
    curved walls, and hulls outside the sky) would add shadows it doesn't
    have, at a cost. With one shadow light it is known here; with several,
    the brushes skip those lights (TD3WorldCasterScene). }
  WorldPrelit := False;
  if (Length(FShadowLights) = 1) and (FShadowLights[0] <= High(FPrelightScenes)) and
     (FPrelightScenes[FShadowLights[0]] <> nil) then
    WorldPrelit := FPrelightScenes[FShadowLights[0]].Exists;
  { shadow casting brushes of visible areas and of areas the shadow light
    reaches }
  for I := 0 to High(FCasterScenes) do
    if FCasterScenes[I] <> nil then
    begin
      On := (I > High(FPortals.AreaVisible)) or FPortals.AreaVisible[I];
      if not On then
        for L in FShadowLights do
          for Area in FLights[L].Areas do
            if Area = I then
              On := True;
      FCasterScenes[I].Exists := On and FShadows and not WorldPrelit;
    end;
end;

{ A fog light without a surface in view draws nothing in Doom 3 BFG, not
  even its box's far faces (a light without interactions is left out of the
  view): with the eye outside every area, every area is visible, and
  caverns1's view 23 (the eye in the void, looking away from the map, inside
  the fog box) was the fog's color where Chocolate DOOM-3-BFG kept its last
  frame. Only tested outside every area: inside one, portals cull. Env
  CD3_FOG_NEEDS_SURFACES=0 off. }
var
  FogNeedsSurfacesKnown: Boolean = False;
  FogNeedsSurfacesValue: Boolean;

function FogNeedsSurfaces: Boolean;
begin
  if not FogNeedsSurfacesKnown then
  begin
    FogNeedsSurfacesKnown := True;
    FogNeedsSurfacesValue := GetEnvironmentVariable('CD3_FOG_NEEDS_SURFACES') <> '0';
  end;
  Result := FogNeedsSurfacesValue;
end;

procedure TDoom3Map.HideFogsWithoutSurfaces(const Frustum: TFrustum);

  function SceneHas(const Scene: TCastleScene; const FogBox: TBox3D): Boolean;
  var
    Sh: TShape;
    B: TBox3D;
  begin
    Result := False;
    if (Scene = nil) or not Scene.Exists or not Scene.Visible then
      Exit;
    for Sh in Scene.Shapes.TraverseList(True) do
    begin
      B := Sh.BoundingBox;
      if B.IsEmpty or not B.Collides(FogBox) then
        Continue;
      if Frustum.Box3DCollisionPossibleSimple(B) then
        Exit(True);
    end;
  end;

var
  I, K, Area: Integer;
  FogBox, EB: TBox3D;
  Found: Boolean;
  B: TD3BrushEntity;
begin
  if not FogNeedsSurfaces then
    Exit;
  for I := 0 to High(FFogScenes) do
  begin
    if (FFogScenes[I] = nil) or not FFogScenes[I].Visible then
      Continue;
    FogBox := FogReachBox(I);
    Found := False;
    for Area in FFogAreas[I] do
      if (Area <= High(FAreaScenes)) and
         (SceneHas(FAreaScenes[Area], FogBox) or
          ((Area <= High(FAreaNonSolid)) and SceneHas(FAreaNonSolid[Area], FogBox))) then
      begin
        Found := True;
        Break;
      end;
    { entities' surfaces interact with it too (Doom 3 BFG's light
      interactions: brush models, static models; hell1's view 27 lost its
      fog box with only them in view, 3.0 -> 0.4; env
      CD3_FOG_ENTITY_SURFACES=0 only the areas') }
    if not Found and (GetEnvironmentVariable('CD3_FOG_ENTITY_SURFACES') <> '0') then
    begin
      for B in FBrushes do
      begin
        if (B.Scene = nil) or not B.Scene.Exists or not B.Scene.Visible then
          Continue;
        EB := B.Scene.WorldBoundingBox;
        if not EB.IsEmpty and EB.Collides(FogBox) and Frustum.Box3DCollisionPossibleSimple(EB) then
        begin
          Found := True;
          Break;
        end;
      end;
      if not Found then
        for K := 0 to High(FStaticGroupScenes) do
          if SceneHas(FStaticGroupScenes[K], FogBox) then
          begin
            Found := True;
            Break;
          end;
    end;
    FFogScenes[I].Visible := Found;
  end;
end;

procedure TDoom3Map.ApplyAreaVisibility;
var
  I, Area: Integer;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  On: Boolean;
begin
  for I := 0 to High(FAreaScenes) do
  begin
    if FAreaScenes[I] <> nil then
      FAreaScenes[I].Visible := FPortals.AreaVisible[I];
    if FAreaNonSolid[I] <> nil then
      FAreaNonSolid[I].Visible := FPortals.AreaVisible[I];
    if (I <= High(FAreaSkySwitches)) and (FAreaSkySwitches[I] <> nil) and
       (FAreaSkySwitches[I].WhichChoice <> -1 + Ord(FPortals.AreaVisible[I])) then
      FAreaSkySwitches[I].WhichChoice := -1 + Ord(FPortals.AreaVisible[I]);
  end;
  for B in FBrushes do
    B.Scene.Visible := AnyAreaVisible(FPortals, B.Areas);
  for I := 0 to High(FStaticGroupScenes) do
    if FStaticGroupScenes[I] <> nil then
      FStaticGroupScenes[I].Visible := (FStaticGroupAreas[I] > High(FPortals.AreaVisible)) or
        FPortals.AreaVisible[FStaticGroupAreas[I]];
  for I := 0 to High(FFogScenes) do
    { a fog light in no area is never drawn (Doom 3 never adds it to a
      view): hell1's red light_528, out in the void, showed as a red slab
      through the map's gaps }
    FFogScenes[I].Visible := (Length(FFogAreas[I]) > 0) and AnyAreaVisible(FPortals, FFogAreas[I]);
  for ME in FModels do
  begin
    Area := AreaAt(ME.Holder.Translation + Vector3(0, 32, 0));
    ME.Holder.Visible := (Area < 0) or (Area > High(FPortals.AreaVisible)) or FPortals.AreaVisible[Area];
  end;
  for I := 0 to High(FLights) do
  begin
    On := FLights[I].StartOn and (FLightsInHiddenAreas or AnyAreaVisible(FPortals, FLights[I].Areas));
    if FLights[I].Node.IsOn <> On then
      FLights[I].Node.IsOn := On;
  end;
  FilterGlobalLights;
end;

var
  { env CD3_CLOSED_LIGHTS (-1: not read yet) }
  ClosedLights: Integer = -1;

procedure TDoom3Map.UpdateClosedLights(const ViewArea: Integer);
var
  I: Integer;
  Closed: Boolean;
begin
  if ClosedLights < 0 then
    ClosedLights := Ord(GetEnvironmentVariable('CD3_CLOSED_LIGHTS') <> '0');
  if (ViewArea >= 0) and (ClosedLights <> 0) then
    FPortals.ConnectedAreas(ViewArea, FLightConnected);
  for I := 0 to High(FLights) do
  begin
    { the 2004 game: the lights that cast shadows (AddAreaLightRefs' view
      lights); Doom 3 BFG: every light (R_AddSingleLight,
      r_useAreasConnectedForShadowCulling 2) }
    Closed := (ViewArea >= 0) and (ClosedLights <> 0) and
      (FLights[I].CenterArea >= 0) and (FLights[I].CenterArea <= High(FLightConnected)) and
      (not FLightConnected[FLights[I].CenterArea]) and
      (D3BfgLook or not (FLights[I].NoShadows or
        ((FLights[I].Shader <> nil) and FLights[I].Shader.IsAmbientLight)));
    if Closed <> FLights[I].ClosedOff then
    begin
      FLights[I].ClosedOff := Closed;
      ApplyLightColor(I, FLights[I].Color);
    end;
  end;
end;

procedure TDoom3Map.FindPortalSkyAreas;
var
  I, A: Integer;
  Model: TD3ProcModel;
  Surf: TD3ProcSurface;
  SkyAreas: Integer;
begin
  SetLength(FPortalSkyAreas, 0);
  FHasPortalSky := False;
  if not BuildingPortalSkyMap then
    Exit;
  SetLength(FPortalSkyAreas, FProc.NumAreas);
  SkyAreas := 0;
  for I := 0 to FProc.ModelCount - 1 do
  begin
    Model := FProc.Model(I);
    A := Model.AreaIndex;
    if (A < 0) or (A > High(FPortalSkyAreas)) then
      Continue;
    for Surf in Model.Surfaces do
      if Decls.Material(Surf.Material).PortalSky then
      begin
        if not FPortalSkyAreas[A] then
          Inc(SkyAreas);
        FPortalSkyAreas[A] := True;
      end;
  end;
  FHasPortalSky := SkyAreas > 0;
  if FHasPortalSky then
    WritelnLog('Doom3Level', 'Portal sky: surfaces in %d areas', [SkyAreas]);
end;

function TDoom3Map.PortalSkyInView: Boolean;
var
  I: Integer;
begin
  if (not FHasPortalSky) or (FPortals = nil) then
    Exit(False);
  for I := 0 to Min(High(FPortalSkyAreas), High(FPortals.AreaVisible)) do
    if FPortalSkyAreas[I] and FPortals.AreaVisible[I] then
      Exit(True);
  Result := False;
end;

procedure TDoom3Map.BeginPortalSkyPass(const Camera: TCastleCamera);
var
  Planes: array [0..3] of TVector4;
  P: TFrustumPlane;
  Area: Integer;
begin
  if FPortals = nil then
    Exit;
  FMainAreaVisible := Copy(FPortals.AreaVisible);
  FMainVisibleCount := FPortals.VisibleCount;
  for P := fpLeft to fpTop do
    Planes[Ord(P)] := Camera.Frustum.Planes[P];
  Area := NearAreaAt(Camera.WorldTranslation);
  if Area >= 0 then
    FPortals.Compute(Camera.WorldTranslation, Area, Planes)
  else
    FPortals.AllVisible;
  ApplyAreaVisibility;
  UpdateViewDeforms(Camera.WorldTranslation);
  UpdateBeams(Camera.WorldTranslation);
end;

procedure TDoom3Map.EndPortalSkyPass(const MainCamera: TCastleCamera);
begin
  if (FPortals = nil) or (Length(FMainAreaVisible) = 0) then
    Exit;
  FPortals.AreaVisible := FMainAreaVisible;
  FPortals.VisibleCount := FMainVisibleCount;
  FMainAreaVisible := nil;
  ApplyAreaVisibility;
  if MainCamera <> nil then
  begin
    UpdateViewDeforms(MainCamera.WorldTranslation);
    UpdateBeams(MainCamera.WorldTranslation);
  end;
end;

procedure TDoom3Map.AllLightsOn;
var
  I: Integer;
begin
  for I := 0 to High(FLights) do
    if FLights[I].Node.IsOn <> FLights[I].StartOn then
      FLights[I].Node.IsOn := FLights[I].StartOn;
  FilterGlobalLights;
end;

{ The lights in an order by their kind (node class and effects: what the
  shaders depend on), stable: CGE builds a shape's shader from the sequence
  of its lights' kinds, so with the kinds always in the same order shapes
  share far more programs (fewer compiles, the driver's stalls of seconds
  when a new place comes into view). }
procedure SortLightsByKind(const Lights: TLightInstancesList);
var
  Keys: TStringList;
  Sorted: TLightInstancesList;
  I, J: Integer;
  Key: String;
  Node: TAbstractLightNode;
begin
  Keys := TStringList.Create;
  Sorted := TLightInstancesList.Create;
  try
    for I := 0 to Lights.Count - 1 do
    begin
      Node := Lights.L[I].Node;
      Key := Node.ClassName;
      for J := 0 to Node.FdEffects.Count - 1 do
        Key := Key + '/' + IntToHex(PtrUInt(Node.FdEffects[J]), 16);
      { the index keeps the sort stable }
      Keys.AddObject(Key + '#' + IntToHex(I, 8), TObject(PtrUInt(I)));
    end;
    Keys.Sort;
    for I := 0 to Keys.Count - 1 do
      Sorted.Add(Lights.L[PtrUInt(Keys.Objects[I])]);
    Lights.Clear;
    Lights.AddRange(Sorted);
  finally
    Sorted.Free;
    Keys.Free;
  end;
end;

procedure TDoom3Map.FilterGlobalLights;
var
  Lights: TLightInstancesList;
  I: Integer;
begin
  { CGE gives every shape every global light, each pass: it walks all of
    them per shape (light radius, probes, shadow volume casting checks),
    though most are off (hidden areas; Mars City 1 has 463). The light
    scene's own list keeps only the lights that are on. }
  if FLightScene = nil then
    Exit;
  Lights := FLightScene.InternalGlobalLights;
  if FAllGlobalLights = nil then
  begin
    FAllGlobalLights := TLightInstancesList.Create;
    FAllGlobalLights.AddRange(Lights);
    SortLightsByKind(FAllGlobalLights);
  end else
  if Lights.Count > FAllGlobalLights.Count then
  begin
    { the scene collected its lights again (it changed): all of them }
    FAllGlobalLights.Clear;
    FAllGlobalLights.AddRange(Lights);
    SortLightsByKind(FAllGlobalLights);
  end;
  Lights.Clear;
  for I := 0 to FAllGlobalLights.Count - 1 do
    if FKeepAllGlobalLights or FAllGlobalLights.L[I].Node.IsOn then
      Lights.Add(FAllGlobalLights.L[I]);
end;

function TDoom3Map.LightStrengthAt(const I: Integer; const P: TVector3): Single;
var
  C: TVector3;
begin
  if FLights[I].ClosedOff or (FLights[I].Fog >= 0) then
    Exit(0);
  C := FLights[I].Color;
  Result := Max(C.X, Max(C.Y, C.Z)) *
    LightVolumeStrength(FLights[I].Matrix, FLights[I].Profile, P);
end;

procedure TDoom3Map.SetShadowLight(const I: Integer);
var
  Prelight: TCastleScene;
  OneLight: TD3IntArray;
begin
  { from several shadow lights back to one }
  if Length(FShadowLights) > 1 then
  begin
    OneLight := nil;
    if I >= 0 then
      OneLight := [I];
    SetShadowLights(OneLight);
  end;
  if I = FShadowLight then
    Exit;
  if (FShadowLight >= 0) and (FShadowLight <= High(FLights)) then
  begin
    SetLightCasts(FShadowLight, False);
    if (FShadowLight <= High(FPrelightScenes)) and (FPrelightScenes[FShadowLight] <> nil) then
      FPrelightScenes[FShadowLight].Exists := False;
  end;
  FShadowLight := I;
  FShadowLights := nil;
  if I >= 0 then
  begin
    FShadowLights := [I];
    SetLightCasts(I, True);
    { its precomputed shadow volume casts only for it }
    if FPrelightShadows and not FShadowMaps then
    begin
      Prelight := PrelightScene(I);
      if Prelight <> nil then
        Prelight.Exists := True;
    end;
  end;
end;

procedure TDoom3Map.SetLightCasts(const I: Integer; const Value: Boolean);
begin
  if FShadowMaps then
  begin
    FLights[I].Node.ShadowVolumes := False;
    FLights[I].Node.ShadowVolumesMain := False;
    { a global light with shadows casts shadow maps on all scenes (CGE change B) }
    if FLights[I].Node.Shadows <> Value then
      FLights[I].Node.Shadows := Value;
  end else
  begin
    FLights[I].Node.ShadowVolumes := Value;
    FLights[I].Node.ShadowVolumesMain := Value;
  end;
end;

procedure TDoom3Map.SetShadowMaps(const Value: Boolean);
var
  L: Integer;
begin
  if FShadowMaps = Value then
    Exit;
  { stop the current shadow lights, the next UpdateShadowLight picks them again }
  for L in FShadowLights do
    if (L >= 0) and (L <= High(FLights)) then
    begin
      SetLightCasts(L, False);
      if (L <= High(FPrelightScenes)) and (FPrelightScenes[L] <> nil) then
        FPrelightScenes[L].Exists := False;
    end;
  FShadowLights := nil;
  FShadowLight := -1;
  FShadowMaps := Value;
  UpdateShadowMapCasting;
end;

function TDoom3Map.MaskOfAreas(const Areas: TD3IntArray): specialize TArray<Boolean>;
var
  J, AA: Integer;
begin
  { the mask of the lights touching any of Areas }
  Result := nil;
  SetLength(Result, Length(FLights));
  for AA in Areas do
    if (AA >= 0) and (AA <= High(FAreaLights)) then
      for J in FAreaLights[AA] do
        Result[J] := True;
end;

procedure TDoom3Map.UpdateBrushAreas;

  function SameAreas(const X, Y: TD3IntArray): Boolean;
  var
    I: Integer;
  begin
    if Length(X) <> Length(Y) then
      Exit(False);
    for I := 0 to High(X) do
      if X[I] <> Y[I] then
        Exit(False);
    Result := True;
  end;

const
  { recomputed after this many units, the box this much larger }
  Step = 8;
var
  B: TD3BrushEntity;
  Box: TBox3D;
  Areas: TD3IntArray;
begin
  for B in FBrushes do
    if (Length(B.Areas) <> 0) and (B.LocalMin.X <= B.LocalMax.X) and
       ((PointsDistanceSqr(B.Scene.Translation, B.AreasPos) > Step * Step) or
        not TVector4.Equals(B.Scene.Rotation, B.AreasRot, 0.05)) then
    begin
      B.AreasPos := B.Scene.Translation;
      B.AreasRot := B.Scene.Rotation;
      Box := TBox3D.Empty;
      Box.Include(D3ToCge(B.LocalMin));
      Box.Include(D3ToCge(B.LocalMax));
      Areas := BoxAreas(Self, Box.Transform(B.Scene.WorldTransform).Grow(Step));
      { outside every area (inside a wall): as before }
      if (Length(Areas) = 0) or SameAreas(Areas, B.Areas) then
        Continue;
      B.Areas := Areas;
      if FMaskLights then
        B.Scene.InternalGlobalLightsMask := MaskOfAreas(Areas);
    end;
end;

procedure TDoom3Map.ApplyLightMasks;
var
  I, A, L, Masked: Integer;
  B: TD3BrushEntity;
begin
  if not FMaskLights then
  begin
    { every light reaches every scene }
    for L := 0 to High(FLights) do
      FLights[L].Node.InternalGlobalLightsMaskIndex := 0;
    for I := 0 to High(FAreaScenes) do
    begin
      if FAreaScenes[I] <> nil then
        FAreaScenes[I].InternalGlobalLightsMask := nil;
      if FAreaNonSolid[I] <> nil then
        FAreaNonSolid[I].InternalGlobalLightsMask := nil;
    end;
    for B in FBrushes do
      B.Scene.InternalGlobalLightsMask := nil;
    for I := 0 to High(FStaticGroupScenes) do
      if FStaticGroupScenes[I] <> nil then
        FStaticGroupScenes[I].InternalGlobalLightsMask := nil;
    Exit;
  end;
  { a light touching no area, or riding with a mover (its areas change),
    lights everything }
  FAreaLights := nil;
  SetLength(FAreaLights, Length(FAreaScenes));
  Masked := 0;
  for L := 0 to High(FLights) do
  begin
    if (Length(FLights[L].Areas) = 0) or (FLights[L].Entity.Value('bind') <> '') then
    begin
      FLights[L].Node.InternalGlobalLightsMaskIndex := 0;
      Continue;
    end;
    FLights[L].Node.InternalGlobalLightsMaskIndex := L + 1;
    Inc(Masked);
    for A in FLights[L].Areas do
      if (A >= 0) and (A <= High(FAreaLights)) then
        FAreaLights[A] := Concat(FAreaLights[A], [L]);
  end;
  for I := 0 to High(FAreaScenes) do
  begin
    if FAreaScenes[I] <> nil then
      FAreaScenes[I].InternalGlobalLightsMask := MaskOfAreas([I]);
    if FAreaNonSolid[I] <> nil then
      FAreaNonSolid[I].InternalGlobalLightsMask := MaskOfAreas([I]);
  end;
  for B in FBrushes do
    if Length(B.Areas) <> 0 then
      B.Scene.InternalGlobalLightsMask := MaskOfAreas(B.Areas);
  for I := 0 to High(FStaticGroupScenes) do
    if FStaticGroupScenes[I] <> nil then
      FStaticGroupScenes[I].InternalGlobalLightsMask := MaskOfAreas([FStaticGroupAreas[I]]);
  WritelnLog('Doom3Level', 'Light masks: %d of %d lights light only their areas'' scenes', [Masked, Length(FLights)]);
end;

procedure TDoom3Map.SetMaskLights(const Value: Boolean);
begin
  if FMaskLights = Value then
    Exit;
  FMaskLights := Value;
  if FProc <> nil then
    ApplyLightMasks;
end;

procedure TDoom3Map.UpdateShadowMapCasting;

  { CGE's TCastleTransform.CastShadowsWhenHidden (in doom3-port):
    render into the shadow maps while portal culling hides it. }
  procedure SetCastWhenHidden(const T: TCastleTransform);
  begin
    if (T <> nil) and IsPublishedProp(T, 'CastShadowsWhenHidden') then
      SetOrdProp(T, 'CastShadowsWhenHidden', Ord(FShadowMaps));
  end;

var
  I: Integer;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
begin
  for I := 0 to High(FAreaScenes) do
    if FAreaScenes[I] <> nil then
    begin
      { The area geometry isn't closed: no shadow volumes,
        but it casts shadow maps. }
      FAreaScenes[I].CastShadows := FShadowMaps;
      SetCastWhenHidden(FAreaScenes[I]);
    end;
  for B in FBrushes do
    SetCastWhenHidden(B.Scene);
  for I := 0 to High(FStaticGroupScenes) do
    SetCastWhenHidden(FStaticGroupScenes[I]);
  for ME in FModels do
    SetCastWhenHidden(ME.Holder);
end;

class function TDoom3Map.ShadowMapsAvailable: Boolean;
var
  Sun: TDirectionalLightNode;
begin
  Sun := TDirectionalLightNode.Create;
  try
    Result := Sun.Field('shadowCascades') <> nil;
  finally FreeAndNil(Sun) end;
end;

{ Whether a caster's box (its local one, placed by Placement: a tilted
  bulb's world box reaches past its light) is wholly outside a shadow light's volume: its 8
  corners in the light's coordinates (LightTexCoord's matrix: s w, t w, the
  falloff, w) all out by one plane, like Doom 3 BFG's TriangleCulled. The
  apex plane keeps half a unit: a box touching the apex (a bulb with the
  light on its face) is behind it. }
function TDoom3Map.ShadowCasterOutside(const LightNode: TObject; const Box: TBox3D;
  const Placement: TMatrix4): Boolean;
var
  I, C, Plane: Integer;
  M: TMatrix4;
  P: TVector4;
  WGrad: Single;
  Inside: array [0..6] of Boolean;
  Corner: TVector3;
begin
  Result := False;
  for I in FShadowLights do
    if (I <= High(FLights)) and (FLights[I].Node = LightNode) then
    begin
      if FLights[I].Fog >= 0 then
        Exit;
      M := FLights[I].Matrix;
      WGrad := Vector3(M.Data[0, 3], M.Data[1, 3], M.Data[2, 3]).Length;
      for Plane := 0 to 6 do
        Inside[Plane] := False;
      for C := 0 to 7 do
      begin
        Corner := Vector3(Box.Data[C and 1].X, Box.Data[(C shr 1) and 1].Y, Box.Data[(C shr 2) and 1].Z);
        P := M * Vector4(Placement.MultPoint(Corner), 1);
        if P.X > 0 then Inside[0] := True;
        if P.X < P.W then Inside[1] := True;
        if P.Y > 0 then Inside[2] := True;
        if P.Y < P.W then Inside[3] := True;
        if P.Z > 0 then Inside[4] := True;
        if P.Z < 1 then Inside[5] := True;
        if (WGrad < 1e-9) or (P.W > 0.5 * WGrad) then Inside[6] := True;
      end;
      for Plane := 0 to 6 do
        if not Inside[Plane] then
          Exit(True);
      Exit;
    end;
end;

function TDoom3Map.ShadowLightBox(const LightNode: TObject; out Box: TBox3D): Boolean;
var
  I: Integer;
begin
  for I in FShadowLights do
    if (I <= High(FLights)) and (FLights[I].Node = LightNode) then
    begin
      { empty once the light moved (its box is the map's) }
      if not (FLights[I].Node is TAbstractPositionalLightNode) then
        Exit(False);
      Box := TAbstractPositionalLightNode(FLights[I].Node).InternalVolumeBox;
      Exit(not Box.IsEmpty);
    end;
  Result := False;
end;

function TDoom3Map.PrelightScene(const I: Integer): TCastleScene;

  { Signed volume of a closed mesh (positive when its triangles are
    counter-clockwise seen from outside). }
  function SignedVolume(const Positions: array of TVector3; const Indexes: array of Int32): Single;
  var
    T: Integer;
  begin
    Result := 0;
    T := 0;
    while T + 2 <= High(Indexes) do
    begin
      Result := Result + TVector3.DotProduct(Positions[Indexes[T]],
        TVector3.CrossProduct(Positions[Indexes[T + 1]], Positions[Indexes[T + 2]]));
      Inc(T, 3);
    end;
    Result := Result / 6;
  end;

var
  Model: TD3ShadowModel;
  Positions: array of TVector3;
  J: Integer;
  Coord: TCoordinateNode;
  Geometry: TIndexedTriangleSetNode;
  Shape: TShapeNode;
  Root: TX3DRootNode;
  Scene: TD3Scene;
begin
  Result := nil;
  if (FProc = nil) or (I < 0) or (I > High(FLights)) or (FLights[I].Entity = nil) or
     FLights[I].HasMoved then
    Exit;
  if Length(FPrelightScenes) <> Length(FLights) then
  begin
    SetLength(FPrelightScenes, Length(FLights));
    SetLength(FPrelightState, Length(FLights));
  end;
  if FPrelightState[I] = 0 then
  begin
    FPrelightState[I] := 2;
    Model := FProc.FindShadowModel('_prelight_' + FLights[I].Entity.Name);
    if (Model = nil) or (Length(Model.Indexes) < 3) then
      Exit;
    SetLength(Positions, Length(Model.Positions));
    for J := 0 to High(Positions) do
      Positions[J] := D3ToCge(Model.Positions[J]);
    Coord := TCoordinateNode.Create;
    Coord.SetPoint(Positions);
    Geometry := TIndexedTriangleSetNode.Create;
    Geometry.Coord := Coord;
    Geometry.SetIndex(Model.Indexes);
    { the light cap must face the light: outward triangles }
    Geometry.Ccw := SignedVolume(Positions, Model.Indexes) > 0;
    Geometry.Solid := True;
    Shape := TShapeNode.Create;
    Shape.Geometry := Geometry;
    { a shadow-only caster (CGE renders the shadow volumes of invisible
      shapes with caps). The precomputed volume, extruded again from its
      light, covers the same space within the light's bounds. }
    Shape.Visible := False;
    Root := TX3DRootNode.Create;
    Root.AddChildren(Shape);
    Scene := TD3Scene.Create(nil);
    Scene.SetTransient;
    Scene.Name := 'Prelight' + IntToStr(I);
    Scene.Load(Root, True);
    { Most precomputed volumes have T-junctions (edges split on one side
      only, from clipping), so CGE wouldn't find them closed and would skip
      them. They are closed in space: WholeSceneManifold renders the quads
      of the unpaired edges too, and at a T-junction the quads of both sides
      cover the same strip in opposite directions. }
    Scene.RenderOptions.WholeSceneManifold := True;
    Scene.IsShadowVolume := D3PrelightAsIs;
    Scene.Collides := False;
    Scene.Pickable := False;
    Scene.CastShadows := True;
    Scene.Exists := False;
    { With several shadow lights (ShadowLightsMax > 1) CGE renders each
      light's shadow volumes in turn: this volume is for its light only
      (CGE change S, CastShadowVolumesLight), the other casters cast for
      every light. With one shadow light the light isn't known and only
      the current light's volume exists (SetShadowLight). }
    Scene.CastShadowVolumesLight := FLights[I].Node;
    Add(Scene);
    FPrelightScenes[I] := Scene;
    FPrelightState[I] := 1;
    WritelnLog('Doom3Level', 'Prelight shadow volume "%s": %d triangles',
      [Model.Name, Length(Model.Indexes) div 3]);
  end;
  Result := FPrelightScenes[I];
end;

procedure TDoom3Map.SetShadowLights(const NewLights: TD3IntArray);

  function Contains(const A: TD3IntArray; const V: Integer): Boolean;
  var
    X: Integer;
  begin
    for X in A do
      if X = V then
        Exit(True);
    Result := False;
  end;

var
  L, Volumes: Integer;
  Prelight: TCastleScene;
  Names: String;
begin
  for L in FShadowLights do
    if not Contains(NewLights, L) then
    begin
      SetLightCasts(L, False);
      if (L <= High(FPrelightScenes)) and (FPrelightScenes[L] <> nil) then
        FPrelightScenes[L].Exists := False;
    end;
  Names := '';
  Volumes := 0;
  FPrelitLights.Clear;
  for L in NewLights do
  begin
    SetLightCasts(L, True);
    { each light's precomputed shadow volume casts for that light only
      (CGE change S, see PrelightScene) }
    if FPrelightShadows and not FShadowMaps then
    begin
      Prelight := PrelightScene(L);
      if Prelight <> nil then
      begin
        Prelight.Exists := True;
        { the world's shadow from this light is its volume only, like with
          one shadow light (UpdateShadowLight's WorldPrelit): the .cm's
          brushes don't cast for it (the sun shines from outside the sky,
          recycling1's canyon light from above its clip hull) }
        FPrelitLights.Add(FLights[L].Node);
        Inc(Volumes);
      end;
    end;
    if Names <> '' then
      Names := Names + ' ';
    if FLights[L].Entity <> nil then
      Names := Names + FLights[L].Entity.Name
    else
      Names := Names + IntToStr(L);
  end;
  if Length(NewLights) > 0 then
    WritelnLog('Doom3Level', 'Shadow lights: %s (%d precomputed volumes, each for its light)',
      [Names, Volumes]);
  FShadowLights := Copy(NewLights);
  if Length(FShadowLights) > 0 then
    FShadowLight := FShadowLights[0]
  else
    FShadowLight := -1;
end;

procedure TDoom3Map.UpdateShadowLights(const P: TVector3);
const
  ShadowLightsAlways = 4;
  ShadowLightMinimum = 0.1;
var
  Candidates: TD3IntArray;
  Scores: array of Single;
  I, J, N, CandidateCount: Integer;
  T: Single;
  TI: Integer;
  NewLights: TD3IntArray;
  Same: Boolean;
  Samples: array [0..24] of TVector3;
  SampleCount: Integer;

  { How much light I matters in the view: its greatest strength at the eye
    and at places ahead of it }
  function ViewStrength(const L: Integer): Single;
  var
    Q: Integer;
  begin
    Result := LightStrengthAt(L, P);
    for Q := 0 to SampleCount - 1 do
      Result := Max(Result, LightStrengthAt(L, Samples[Q]));
  end;

  procedure MakeSamples;
  const
    Sides: array [0..4] of array [0..1] of Single =
      ((0, 0), (-0.6, -0.35), (0.6, -0.35), (-0.6, 0.35), (0.6, 0.35));
    Distances: array [0..4] of Single = (64, 160, 320, 600, 1000);
  var
    Side: TVector3;
    Q, D, DistanceCount: Integer;
  begin
    SampleCount := 0;
    if not FGuiViewKnown then
      Exit;
    { env CD3_FAR_SHADOW_SAMPLES=0: up to 320 ahead (phobos3's view 9: its
      walls 900 away are lit by lights that cast nothing then) }
    DistanceCount := Length(Distances);
    if GetEnvironmentVariable('CD3_FAR_SHADOW_SAMPLES') = '0' then
      DistanceCount := 3;
    Side := TVector3.CrossProduct(FGuiViewDir, FGuiViewUp);
    for Q := 0 to High(Sides) do
      for D := 0 to DistanceCount - 1 do
      begin
        Samples[SampleCount] := P + (FGuiViewDir + Side * Sides[Q][0] + FGuiViewUp * Sides[Q][1]) * Distances[D];
        Inc(SampleCount);
      end;
  end;

  { Nothing the light reaches can be seen }
  function OutOfView(const L: Integer): Boolean;
  var
    Box: TBox3D;
  begin
    { one that moves with something may have turned out of its box }
    if (FLights[L].Node is TAbstractPositionalLightNode) and
       TAbstractPositionalLightNode(FLights[L].Node).InternalVolumeBox.IsEmpty then
      Exit(False);
    Box := TBox3D.Empty;
    Box.Include(D3ToCge(FLights[L].VolumeMin));
    Box.Include(D3ToCge(FLights[L].VolumeMax));
    Result := FGuiViewKnown and not FGuiFrustum.Box3DCollisionPossibleSimple(Box);
  end;

begin
  { Lights that are on (their areas are visible) and reach something in
    view, the strongest there first, then the nearest: each casts its own
    shadow volumes. }
  MakeSamples;
  SetLength(Candidates, Length(FLights));
  SetLength(Scores, Length(FLights));
  CandidateCount := 0;
  for I := 0 to High(FLights) do
  begin
    if (not FLights[I].Node.IsOn) or FLights[I].ClosedOff then
      Continue;
    if (FLights[I].Shader <> nil) and FLights[I].Shader.IsAmbientLight then
      Continue;
    if FLights[I].NoShadows or OutOfView(I) then
      Continue;
    Candidates[CandidateCount] := I;
    { strength dominates, distance (Doom 3 units) breaks ties }
    Scores[CandidateCount] := ViewStrength(I) * 1e6 - Min(PointsDistance(P, FLights[I].Location), 10000);
    Inc(CandidateCount);
  end;
  { partial selection sort: the best FShadowLightsMax }
  N := Min(CandidateCount, FShadowLightsMax);
  for I := 0 to N - 1 do
    for J := I + 1 to CandidateCount - 1 do
      if Scores[J] > Scores[I] then
      begin
        T := Scores[I]; Scores[I] := Scores[J]; Scores[J] := T;
        TI := Candidates[I]; Candidates[I] := Candidates[J]; Candidates[J] := TI;
      end;
  { past the first ones only those that light something there: each costs a
    pass (monorail's yard: 50 ms a frame with 4, 98 with 8) }
  while (N > ShadowLightsAlways) and (Scores[N - 1] < ShadowLightMinimum * 1e6) do
    Dec(N);
  NewLights := Copy(Candidates, 0, N);
  Same := Length(NewLights) = Length(FShadowLights);
  if Same then
    for I := 0 to High(NewLights) do
      if NewLights[I] <> FShadowLights[I] then
        Same := False;
  if not Same then
    SetShadowLights(NewLights);
end;

procedure TDoom3Map.UpdateShadowLight(const P: TVector3);
var
  I, Best, Pass, PlayerArea: Integer;
  S, BestScore, CurrentScore: Single;
begin
  if not FShadows then
  begin
    SetShadowLight(-1);
    Exit;
  end;
  if FShadowLightsMax > 1 then
  begin
    UpdateShadowLights(P);
    Exit;
  end;
  PlayerArea := AreaAt(P);
  Best := -1;
  BestScore := 0.05;
  { lights in the player's area first: area walls don't cast shadows, so a
    light behind a wall must not be the one casting them }
  for Pass := 0 to 1 do
  begin
    for I := 0 to High(FLights) do
    begin
      if not FLights[I].Node.IsOn then
        Continue;
      if (FLights[I].Shader <> nil) and FLights[I].Shader.IsAmbientLight then
        Continue;
      if FLights[I].NoShadows then
        Continue;
      if (Pass = 0) and (FLights[I].OriginArea <> PlayerArea) then
        Continue;
      S := LightStrengthAt(I, P);
      if S > BestScore then
      begin
        BestScore := S;
        Best := I;
      end;
    end;
    if Best >= 0 then
      Break;
  end;
  { hysteresis: keep the current light unless another is clearly stronger }
  if (FShadowLight >= 0) and (Best <> FShadowLight) and FLights[FShadowLight].Node.IsOn and
     ((FLights[FShadowLight].OriginArea = PlayerArea) or (Best < 0) or
      (FLights[Best].OriginArea <> PlayerArea)) then
  begin
    CurrentScore := LightStrengthAt(FShadowLight, P);
    if (CurrentScore > 0.05) and (BestScore < CurrentScore * 1.2) then
      Exit;
  end;
  SetShadowLight(Best);
end;

procedure TDoom3Map.BuildCollision(const Base: String);
var
  WorldModel: TD3CollisionModel;
  I: Integer;
begin
  if not (FUseCollisionModel and D3Fs.FileExists(Base + '.cm')) then
    Exit;
  FCollision := TD3CollisionFile.Create;
  if not FCollision.LoadFromVfs(Base + '.cm') then
  begin
    FreeAndNil(FCollision);
    Exit;
  end;
  WorldModel := FCollision.World;
  LoadProfileStep('cm file');
  FWorldCollision := TD3Scene.Create(nil);
  FWorldCollision.SetTransient;
  FWorldCollision.Name := 'WorldCollision';
  FWorldCollision.Load(WorldModel.BuildCollisionNode, True);
  FWorldCollision.PreciseCollisions := True;
  { invisible, collides (player, monsters' sight), not pickable: shots and
    floor ray casts hit the visible world }
  FWorldCollision.Visible := False;
  FWorldCollision.Pickable := False;
  FWorldCollision.CastShadows := False;
  Add(FWorldCollision);
  LoadProfileStep('world collision');
  FMonsterCollision := TD3Scene.Create(nil);
  FMonsterCollision.SetTransient;
  FMonsterCollision.Name := 'MonsterCollision';
  FMonsterCollision.Load(WorldModel.BuildCollisionNode(True), True);
  FMonsterCollision.PreciseCollisions := True;
  FMonsterCollision.Collides := False;
  FMonsterCollision.Visible := False;
  FMonsterCollision.Pickable := False;
  FMonsterCollision.CastShadows := False;
  Add(FMonsterCollision);
  for I := 0 to High(FAreaScenes) do
    if FAreaScenes[I] <> nil then
      FAreaScenes[I].Collides := False;
  LoadProfileStep('monster collision');
  BuildShadowCasters(WorldModel);
end;

procedure TDoom3Map.BuildShadowCasters(const WorldModel: TD3CollisionModel);
var
  Groups: array of array of TD3CmBrush;
  I, G: Integer;
  Box: TBox3D;
  Areas: TD3IntArray;
  Scene: TCastleScene;
begin
  { The render geometry of areas is open, it can't cast shadow volumes.
    The .cm brushes are closed convex solids: rebuild them as shadow
    casters, 1 unit inside the walls so they are never seen, grouped by
    the first area they touch (the last group: no area). }
  SetLength(Groups, Length(FAreaScenes) + 1);
  for I := 0 to High(WorldModel.Brushes) do
  begin
    if not WorldModel.BrushCastsShadows(I) then
      Continue;
    Box := TBox3D.Empty;
    Box.Include(D3ToCge(WorldModel.Brushes[I].Mins));
    Box.Include(D3ToCge(WorldModel.Brushes[I].Maxs));
    Areas := BoxAreas(Self, Box.Grow(24));
    if Length(Areas) > 0 then
      G := Areas[0]
    else
      G := High(Groups);
    Groups[G] := Concat(Groups[G], [WorldModel.Brushes[I]]);
    Inc(FCasterBrushCount);
  end;
  SetLength(FCasterScenes, Length(Groups));
  for G := 0 to High(Groups) do
  begin
    if Length(Groups[G]) = 0 then
      Continue;
    Scene := TD3WorldCasterScene.Create(nil);
    TD3WorldCasterScene(Scene).PrelitLights := FPrelitLights;
    Scene.SetTransient;
    Scene.Name := 'ShadowCasters' + IntToStr(G);
    Scene.Load(BuildShadowCasterNode(Groups[G], 1), True);
    Scene.Collides := False;
    Scene.Pickable := False;
    Scene.CastShadows := True;
    Add(Scene);
    FCasterScenes[G] := Scene;
  end;
  WritelnLog('Doom3Level', 'Shadow casters: %d brushes', [FCasterBrushCount]);
end;

procedure TDoom3Map.BuildBrushEntities;
var
  E: TD3MapEntity;
  Model: TD3ProcModel;
  B: TD3BrushEntity;
  Root: TX3DRootNode;
  Surf: TD3ProcSurface;
  I, Sprites: Integer;
  Rot: TMatrix3;
  ModelName: String;
  Solid: Boolean;
  Cm: TD3CollisionModel;
  CmRoot: TX3DRootNode;
  CollisionNode: TCollisionNode;
  ClipOnly, ClipBuilt, Differs: Boolean;
  ClipCoords: TVector3List;
  ClipIndexes: TInt32List;
  Materials: array of String;
  EmptyModels, ClipBrushes: Integer;
begin
  FClipModelBrushes := 0;
  ClipBrushes := 0;
  EmptyModels := 0;
  CollectReferencedNames;
  for E in FMapFile.Entities do
  begin
    if EntityInhibited(E) or EntitySpawnFunc(E) then
      Continue;
    if SameText(E.ClassName_, 'worldspawn') then
      Continue;
    { brush entities: the .proc model is named like the entity (or its
      "model" key names it) }
    Model := nil;
    ModelName := E.Value('model');
    if (ModelName <> '') and (ExtractFileExt(ModelName) = '') then
      Model := FProc.FindModel(ModelName);
    if (Model = nil) and (E.Name <> '') then
      Model := FProc.FindModel(E.Name);
    { Doom 3 BFG's binary .bproc leaves out the models without surfaces
      (only nodraw or trigger faces): such an entity still exists in Doom 3
      (mc_underground's canismover_anchor, a func_mover the visible parts
      are bound to, moved by the map's script) }
    if (Model = nil) and D3Fs.IsBfg and (E.PrimitiveCount > 0) and (E.Name <> '') and
       ((ModelName = '') or SameText(ModelName, E.Name)) then
    begin
      Model := FProc.AddEmptyModel(E.Name);
      Inc(EmptyModels);
    end;
    if (Model = nil) or (Model.AreaIndex >= 0) then
      Continue;

    B := TD3BrushEntity.Create;
    B.Entity := E;
    B.LocalMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
    B.LocalMax := Vector3(-MaxSingle, -MaxSingle, -MaxSingle);
    for Surf in Model.Surfaces do
      for I := 0 to High(Surf.Vertexes) do
      begin
        B.LocalMin := Vector3(Min(B.LocalMin.X, Surf.Vertexes[I].Position.X),
          Min(B.LocalMin.Y, Surf.Vertexes[I].Position.Y), Min(B.LocalMin.Z, Surf.Vertexes[I].Position.Z));
        B.LocalMax := Vector3(Max(B.LocalMax.X, Surf.Vertexes[I].Position.X),
          Max(B.LocalMax.Y, Surf.Vertexes[I].Position.Y), Max(B.LocalMax.Z, Surf.Vertexes[I].Position.Z));
      end;
    Root := TX3DRootNode.Create;
    Sprites := SpriteCount;
    B.Parms := TD3EntityParms.Create;
    B.Parms.FromKeys(E.Pairs);
    BuildProcModel(Model, Root, Root, E, B.Parms);
    { a model of only nonsolid surfaces (heat haze sprites, decals...)
      neither collides nor blocks sight and shots by itself }
    Solid := False;
    for Surf in Model.Surfaces do
      if not (Decls.Material(Surf.Material).NonSolid or Decls.Material(Surf.Material).ClearsSolid) then
        Solid := True;
    { but its clip model in the .cm may (Doom 3 collides with idClipModel:
      clip brushes of grates, glass, invisible blockers): an X3D Collision
      node shows the model and collides with that proxy, moving with it.
      Solid models too (Doom 3's traces use the clip models): shots hit
      the proxy, the GUI focus finds the GUI's triangles with GuiTrace. }
    Cm := nil;
    ClipBuilt := False;
    ClipOnly := False;
    if (FCollision <> nil) and E.BoolValue('solid', True) and not E.BoolValue('noclipmodel') then
    begin
      { idEntity::InitDefaultPhysics: "clipmodel" names the model to
        collide with (a func_clipmodel's brushes: moveables' simpler hulls) }
      if E.Value('clipmodel') <> '' then
      begin
        Cm := FCollision.FindModel(E.Value('clipmodel'));
        if (Cm <> nil) and (Length(Cm.Vertices) > 0) then
        begin
          B.HasClip := True;
          B.ClipMin := Cm.Vertices[0];
          B.ClipMax := Cm.Vertices[0];
          for I := 1 to High(Cm.Vertices) do
          begin
            B.ClipMin := Vector3(Min(B.ClipMin.X, Cm.Vertices[I].X), Min(B.ClipMin.Y, Cm.Vertices[I].Y),
              Min(B.ClipMin.Z, Cm.Vertices[I].Z));
            B.ClipMax := Vector3(Max(B.ClipMax.X, Cm.Vertices[I].X), Max(B.ClipMax.Y, Cm.Vertices[I].Y),
              Max(B.ClipMax.Z, Cm.Vertices[I].Z));
          end;
        end;
      end;
      if Cm = nil then
        Cm := FCollision.FindModel(E.Value('model', E.Name));
      if (Cm = nil) and (E.Name <> '') then
        Cm := FCollision.FindModel(E.Name);
    end;
    if Cm <> nil then
    begin
      CmRoot := Cm.BuildCollisionNode;
      if CmRoot.FdChildren.Count > 0 then
      begin
        CollisionNode := TCollisionNode.Create;
        for I := 0 to Root.FdChildren.Count - 1 do
          CollisionNode.AddChildren(Root.FdChildren[I] as TAbstractChildNode);
        Root.FdChildren.Clear;
        CollisionNode.Proxy := CmRoot;
        Root.AddChildren(CollisionNode);
        Inc(FClipModelBrushes);
        ClipBuilt := True;
        { a model of only nonsolid surfaces: its clip model blocks the
          player and monsters, not shots (playerclip, grates) }
        ClipOnly := not Solid;
        Solid := True;
      end else
        FreeAndNil(CmRoot);
    end;
    AddLightLibrary(Root);
    SetLength(Materials, Model.Surfaces.Count);
    for I := 0 to Model.Surfaces.Count - 1 do
      Materials[I] := Model.Surfaces[I].Material;
    FogEntity(Root, E, B.LocalMin, B.LocalMax);
    Differs := (Cm <> nil) and ClipBuilt and Cm.MonstersDiffer;
    if (SpriteCount = Sprites) and not Differs and MergeableStatic(E, Materials) and
       MergeStaticEntity(E, Root, B.LocalMin, B.LocalMax, E.BoolValue('solid', True) and Solid,
         E.BoolValue('solid', True) and Solid and not ClipOnly, EntityCasts(E, Materials), B.Parms) then
    begin
      B.Parms := nil;
      FreeAndNil(B);
      Continue;
    end;
    B.Scene := TD3Scene.Create(nil);
    B.Scene.SetTransient;
    B.Scene.Name := 'Brush_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
    B.Scene.Load(Root, True);
    B.Scene.ProcessEvents := SpriteCount <> Sprites;
    B.Scene.PreciseCollisions := E.BoolValue('solid', True) and Solid;
    B.Scene.CastShadows := EntityCasts(E, Materials);
    B.Scene.OpenMeshesCast := True;
    B.Scene.Collides := B.Scene.PreciseCollisions;
    if Differs then
    begin
      Cm.PlayerTriangles(ClipCoords, ClipIndexes, True);
      B.Scene.SetMonsterClip(ClipCoords, ClipIndexes);
      FreeAndNil(ClipCoords);
      FreeAndNil(ClipIndexes);
      Inc(ClipBrushes);
    end;
    { clip brushes don't stop shots (player clip) }
    B.Scene.Pickable := B.Scene.PreciseCollisions and not ClipOnly;
    B.Scene.Translation := D3ToCge(E.Origin);
    Rot := E.Rotation;
    SetD3Rotation(B.Scene, Rot);
    Add(B.Scene);
    B.SetHidden(E.IntValue('hide', 0) <> 0);
    FBrushes.Add(B);
    FBrushByName.TryAdd(LowerCase(E.Name), B);
  end;
  if FClipModelBrushes > 0 then
    WritelnLog('Doom3Level', 'Brush entities: %d collide with their clip models', [FClipModelBrushes]);
  if ClipBrushes > 0 then
    WritelnLog('Doom3Level', 'Brush entities: %d block monsters otherwise than the player (player and monster clip)',
      [ClipBrushes]);
  if EmptyModels > 0 then
    WritelnLog('Doom3Level', 'Brush entities: %d without surfaces (not in the .bproc), built empty', [EmptyModels]);
end;

{ func_beam (idBeam, idRenderModelBeam): a quad from the entity to its
  "target" entity, "width" wide (2 without it), turned about its length to
  face the view, drawn with its skin's "_default" material and its shader
  parameters (_color). Every func_beam is a brush entity (the ends too, with
  no surfaces), so scripts move both ends (setOrigin, bind) and the quad
  follows (UpdateBeams). "start_off": hidden until activated (TD3Game
  toggles it). }
function TDoom3Map.SpawnBeam(const E: TD3MapEntity): TD3BrushEntity;
begin
  BuildBeams(E);
  Result := FindBrush(E.Name);
  if Result <> nil then
    Result.Spawned := True;
end;

procedure TDoom3Map.BuildBeams(const Only: TD3MapEntity);

  procedure CollectCoords(const Node: TX3DNode; var Coords: TCoordinateNodeArray);
  var
    I: Integer;
    G: TAbstractGroupingNode;
    Tri: TIndexedTriangleSetNode;
  begin
    if Node is TShapeNode then
    begin
      if TShapeNode(Node).Geometry is TIndexedTriangleSetNode then
      begin
        Tri := TIndexedTriangleSetNode(TShapeNode(Node).Geometry);
        Tri.Solid := False;
        if (Tri.Coord is TCoordinateNode) and (TCoordinateNode(Tri.Coord).FdPoint.Count = 4) then
          Coords := Concat(Coords, [TCoordinateNode(Tri.Coord)]);
      end;
    end else
    if Node is TAbstractGroupingNode then
    begin
      G := TAbstractGroupingNode(Node);
      for I := 0 to G.FdChildren.Count - 1 do
        CollectCoords(G.FdChildren[I], Coords);
    end;
  end;

var
  E, T: TD3MapEntity;
  Model: TD3ProcModel;
  Surf: TD3ProcSurface;
  B: TD3BrushEntity;
  Root: TX3DRootNode;
  L, Minor: TVector3;
  Half: Single;
  Skin: TD3Skin;
  Beam: TD3Beam;
  I, Beams: Integer;
  Rot: TMatrix3;
begin
  Beams := 0;
  { Only: one more beam (a script spawned it) }
  if Only = nil then
    SetLength(FBeams, 0);
  for E in FMapFile.Entities do
  begin
    if (Only <> nil) and (E <> Only) then
      Continue;
    if not (SameText(E.ClassName_, 'func_beam') or (E.Value('spawnclass') = 'idBeam')) or (E.Name = '') or
       (FindBrush(E.Name) <> nil) then
      Continue;
    T := nil;
    if E.Value('target') <> '' then
      for I := 0 to FMapFile.Entities.Count - 1 do
        if SameText(FMapFile.Entities[I].Name, E.Value('target')) then
        begin
          T := FMapFile.Entities[I];
          Break;
        end;
    B := TD3BrushEntity.Create;
    B.Entity := E;
    B.Parms := TD3EntityParms.Create;
    B.Parms.FromKeys(E.Pairs);
    B.Scene := TD3Scene.Create(nil);
    B.Scene.SetTransient;
    B.Scene.Name := 'Beam_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
    Half := E.FloatValue('width', 0) / 2;
    if Half <= 0 then
      Half := 1;
    L := Vector3(0, 0, 0);
    if T <> nil then
      L := T.Origin - E.Origin;
    B.LocalMin := Vector3(Min(0, L.X) - Half, Min(0, L.Y) - Half, Min(0, L.Z) - Half);
    B.LocalMax := Vector3(Max(0, L.X) + Half, Max(0, L.Y) + Half, Max(0, L.Z) + Half);
    if T <> nil then
    begin
      Minor := TVector3.CrossProduct(L, Vector3(0, 0, 1));
      if Minor.Length < 0.001 then
        Minor := Vector3(0, Half, 0)
      else
        Minor := Minor.Normalize * Half;
      Model := TD3ProcModel.Create;
      try
        Surf := TD3ProcSurface.Create;
        Surf.Material := '_default';
        Skin := nil;
        if E.Value('skin') <> '' then
          Skin := Decls.Skin(E.Value('skin'));
        if Skin <> nil then
          Surf.Material := Skin.Remap('_default');
        { idRenderModelBeam's vertexes and texture coordinates }
        SetLength(Surf.Vertexes, 4);
        Surf.Vertexes[0].Position := Minor;
        Surf.Vertexes[0].ST := Vector2(0, 0);
        Surf.Vertexes[1].Position := -Minor;
        Surf.Vertexes[1].ST := Vector2(0, 1);
        Surf.Vertexes[2].Position := L + Minor;
        Surf.Vertexes[2].ST := Vector2(1, 0);
        Surf.Vertexes[3].Position := L - Minor;
        Surf.Vertexes[3].ST := Vector2(1, 1);
        for I := 0 to 3 do
          Surf.Vertexes[I].Normal := Vector3(0, 0, 1);
        Surf.Indexes := [0, 2, 1, 2, 3, 1];
        { idRenderModelBeam's vertex colors: the shader parameters' color }
        SetLength(Surf.Colors, 4);
        for I := 0 to 3 do
          Surf.Colors[I] := Vector4(B.Parms.Parms[0], B.Parms.Parms[1], B.Parms.Parms[2], B.Parms.Parms[3]);
        Model.Surfaces.Add(Surf);
        Root := TX3DRootNode.Create;
        BuildProcModel(Model, Root, Root, E, B.Parms);
        AddLightLibrary(Root);
        Beam.Brush := B;
        Beam.Target := LowerCase(T.Name);
        Beam.TargetOrigin := T.Origin;
        Beam.Half := Half;
        Beam.Coords := nil;
        CollectCoords(Root, Beam.Coords);
        B.Scene.Load(Root, True);
        FBeams := Concat(FBeams, [Beam]);
      finally
        FreeAndNil(Model);
      end;
      Inc(Beams);
    end;
    B.Scene.Collides := False;
    B.Scene.Pickable := False;
    B.Scene.CastShadows := False;
    B.Scene.Translation := D3ToCge(E.Origin);
    Rot := E.Rotation;
    SetD3Rotation(B.Scene, Rot);
    Add(B.Scene);
    B.SetHidden(E.BoolValue('start_off') or (E.IntValue('hide', 0) <> 0));
    FBrushes.Add(B);
    FBrushByName.TryAdd(LowerCase(E.Name), B);
  end;
  if (Beams > 0) and (Only = nil) then
    WritelnLog('Doom3Level', 'Beams: %d func_beam', [Beams]);
end;

procedure TDoom3Map.UpdateBeams(const ViewPosition: TVector3);
var
  I, J: Integer;
  TargetBrush: TD3BrushEntity;
  TargetWorld, LocalTarget, LocalView, Minor: TVector3;
  Inv: TMatrix4;
  Points: TVector3List;
begin
  for I := 0 to High(FBeams) do
  begin
    if not FBeams[I].Brush.Scene.Exists then
      Continue;
    TargetBrush := FindBrush(FBeams[I].Target);
    if TargetBrush <> nil then
      TargetWorld := TargetBrush.Scene.WorldTranslation
    else
      TargetWorld := D3ToCge(FBeams[I].TargetOrigin);
    Inv := FBeams[I].Brush.Scene.WorldInverseTransform;
    LocalTarget := Inv.MultPoint(TargetWorld);
    LocalView := Inv.MultPoint(ViewPosition);
    { idRenderModelBeam::InstantiateDynamicModel: the minor axis across
      the beam and the view }
    Minor := TVector3.CrossProduct(LocalTarget, LocalTarget * 0.5 - LocalView);
    if Minor.Length < 0.0001 then
      Continue;
    Minor := Minor.Normalize * FBeams[I].Half;
    for J := 0 to High(FBeams[I].Coords) do
    begin
      Points := FBeams[I].Coords[J].FdPoint.Items;
      Points[0] := Minor;
      Points[1] := -Minor;
      Points[2] := LocalTarget + Minor;
      Points[3] := LocalTarget - Minor;
      FBeams[I].Coords[J].FdPoint.Changed;
    end;
  end;
end;

{ Model of an entity (its "model" key or its entityDef's), resolved through
  a model decl; '' when there is none. }
function EntityModelPath(const E: TD3MapEntity; const Def: TStringList;
  out Decl: TD3ModelDecl): String;
begin
  Decl := nil;
  Result := E.Value('model');
  if (Result = '') and (Def <> nil) then
    Result := Def.Values['model'];
  if (Result <> '') and (ExtractFileExt(Result) = '') then
  begin
    Decl := Decls.ModelDecl(Result);
    if Decl <> nil then
      Result := Decl.Mesh;
  end;
end;

{ Merged static entities ------------------------------------------------------- }

var
  { env CD3_MERGE_STATIC=0: every static entity a scene of its own }
  MergeStaticState: Integer = -1;
  { names the scripts may refer to: every "$name" and quoted string of
    every script file (the retail maps' scripts are script/map_*.script,
    named unlike their maps), for the file system ScriptNamesFs }
  ScriptNames: specialize TDictionary<String, Boolean>;
  ScriptNamesFs: TObject;
  ScriptNamesFiles: Integer = -1;

procedure CollectScriptNames;
var
  Files: TStringList;
  F, Text: String;
  I, J, Count: Integer;
begin
  Files := D3Fs.FindFiles('script/', '.script');
  try
    Count := Files.Count;
    if (ScriptNames <> nil) and (ScriptNamesFs = D3Fs) and (ScriptNamesFiles = Count) then
      Exit;
    if ScriptNames = nil then
      ScriptNames := specialize TDictionary<String, Boolean>.Create
    else
      ScriptNames.Clear;
    ScriptNamesFs := D3Fs;
    ScriptNamesFiles := Count;
    for F in Files do
    begin
      Text := LowerCase(D3Fs.ReadText(F));
      I := 1;
      while I <= Length(Text) do
      begin
        if Text[I] = '$' then
        begin
          J := I + 1;
          while (J <= Length(Text)) and (Text[J] in ['a'..'z', '0'..'9', '_']) do
            Inc(J);
          if J > I + 1 then
            ScriptNames.AddOrSetValue(Copy(Text, I + 1, J - I - 1), True);
          I := J;
        end else
        if Text[I] = '"' then
        begin
          J := I + 1;
          while (J <= Length(Text)) and (Text[J] <> '"') and (Text[J] <> #10) do
            Inc(J);
          if (J > I + 1) and (J - I < 64) then
            ScriptNames.AddOrSetValue(Copy(Text, I + 1, J - I - 1), True);
          I := J + 1;
        end else
        if (Text[I] = '/') and (I < Length(Text)) and (Text[I + 1] = '/') then
        begin
          { a line comment: names in it are not used }
          while (I <= Length(Text)) and (Text[I] <> #10) do
            Inc(I);
        end else
          Inc(I);
      end;
    end;
  finally
    FreeAndNil(Files);
  end;
end;

procedure TDoom3Map.CollectReferencedNames;
var
  E: TD3MapEntity;
  I: Integer;
  K, V, Own, ScriptPath: String;
begin
  FReferencedNames.Clear;
  for E in FMapFile.Entities do
  begin
    Own := LowerCase(E.Name);
    for I := 0 to E.Pairs.Count - 1 do
    begin
      K := LowerCase(E.Pairs.Names[I]);
      if (K = 'name') or (K = 'classname') or (K = 'origin') or (K = 'rotation') or (K = 'angle') then
        Continue;
      V := LowerCase(Trim(E.Pairs.ValueFromIndex[I]));
      if (V <> '') and (V <> Own) then
        FReferencedNames.AddOrSetValue(V, True);
    end;
  end;
  FMapScriptText := '';
  ScriptPath := MapBasePath(FMapName) + '.script';
  if D3Fs.FileExists(ScriptPath) then
    FMapScriptText := LowerCase(D3Fs.ReadText(ScriptPath));
  CollectScriptNames;
end;

function TDoom3Map.MergeableStatic(const E: TD3MapEntity; const Materials: array of String): Boolean;
var
  EName, M: String;
  Mat: TD3Material;
  I: Integer;
begin
  Result := False;
  if MergeStaticState < 0 then
    MergeStaticState := Ord(GetEnvironmentVariable('CD3_MERGE_STATIC') <> '0');
  if MergeStaticState = 0 then
    Exit;
  { never moved, hidden, shown, reskinned or given shader parameters:
    nothing names it }
  if not SameText(E.ClassName_, 'func_static') then
    Exit;
  if (E.IntValue('hide', 0) <> 0) or (E.Value('bind') <> '') or (E.Value('skin') <> '') then
    Exit;
  for I := 0 to E.Pairs.Count - 1 do
    if SameText(Copy(E.Pairs.Names[I], 1, 3), 'gui') then
      Exit;
  EName := LowerCase(E.Name);
  if EName <> '' then
  begin
    if FReferencedNames.ContainsKey(EName) then
      Exit;
    if (Pos('$' + EName, FMapScriptText) > 0) or (Pos('"' + EName + '"', FMapScriptText) > 0) then
      Exit;
    if (ScriptNames <> nil) and ScriptNames.ContainsKey(EName) then
      Exit;
  end;
  { surfaces that need their own scene's place or events: GUIs, deforms
    (sprites, tubes, eyeballs, particles), heat haze, reflections,
    mirrors, remote views, videos, skies }
  for M in Materials do
  begin
    Mat := Decls.Material(M);
    if (Mat.GuiSurf <> '') or (Mat.Deform <> '') or (Mat.HazeNormalMap <> '') or
       (Mat.ReflectCubeMap <> '') or (Mat.MirrorWidth > 0) or (Mat.RemoteWidth > 0) or
       (Mat.VideoMap <> '') or (Mat.SkyCubeMap <> '') then
      Exit;
  end;
  Result := True;
end;

function TDoom3Map.MergeStaticEntity(const E: TD3MapEntity; const Root: TX3DRootNode;
  const LocalMinD3, LocalMaxD3: TVector3; const GCollides, GPickable, GCastShadows: Boolean;
  const Parms: TD3EntityParms): Boolean;
var
  Rot: TMatrix3;
  GDir, GUp, Side: TVector3;
  M: TMatrix4;
  LocalBox: TBox3D;
  Areas: TD3IntArray;
  Flags, G, I: Integer;
  MT: TMatrixTransformNode;
  Child: TX3DNode;
begin
  Result := False;
  if (Root = nil) or (LocalMinD3.X > LocalMaxD3.X) then
    Exit;
  { the transform SetD3Rotation and Translation give an entity's scene }
  Rot := E.Rotation;
  GDir := D3RotateCge(Rot, Vector3(0, 0, 1));
  GUp := D3RotateCge(Rot, Vector3(0, 1, 0));
  Side := TVector3.CrossProduct(GUp, GDir);
  M := TMatrix4.Identity;
  M.Columns[0] := Vector4(Side, 0);
  M.Columns[1] := Vector4(GUp, 0);
  M.Columns[2] := Vector4(GDir, 0);
  M.Columns[3] := Vector4(D3ToCge(E.Origin), 1);
  LocalBox := TBox3D.Empty;
  LocalBox.Include(D3ToCge(LocalMinD3));
  LocalBox.Include(D3ToCge(LocalMaxD3));
  { in one area: the group shows with it }
  Areas := BoxAreas(Self, LocalBox.Transform(M));
  if Length(Areas) <> 1 then
    Exit;
  Flags := Ord(GCollides) + 2 * Ord(GPickable) + 4 * Ord(GCastShadows);
  G := -1;
  for I := 0 to High(FStaticGroupRoots) do
    if (FStaticGroupAreas[I] = Areas[0]) and (FStaticGroupFlags[I] = Flags) then
    begin
      G := I;
      Break;
    end;
  if G < 0 then
  begin
    G := Length(FStaticGroupRoots);
    SetLength(FStaticGroupRoots, G + 1);
    SetLength(FStaticGroupAreas, G + 1);
    SetLength(FStaticGroupFlags, G + 1);
    FStaticGroupRoots[G] := TX3DRootNode.Create;
    AddLightLibrary(FStaticGroupRoots[G]);
    FStaticGroupAreas[G] := Areas[0];
    FStaticGroupFlags[G] := Flags;
  end;
  MT := TMatrixTransformNode.Create;
  MT.Matrix := M;
  for I := 0 to Root.FdChildren.Count - 1 do
  begin
    Child := Root.FdChildren[I];
    { the light library is the group's (once) }
    if Child is TEffectNode then
      Continue;
    MT.AddChildren(Child as TAbstractChildNode);
  end;
  Root.FdChildren.Clear;
  Root.Free;
  FStaticGroupRoots[G].AddChildren(MT);
  FMergedParms.Add(Parms);
  Inc(FMergedStaticCount);
  Result := True;
end;

{ The map's children by class: CGE walks each of them every frame
  (update, camera changes, rendering). }
procedure TDoom3Map.LogChildCounts;
var
  Counts: specialize TDictionary<String, Integer>;
  I, N: Integer;
  K, S: String;
begin
  Counts := specialize TDictionary<String, Integer>.Create;
  try
    for I := 0 to Count - 1 do
    begin
      { the kind of child: its class and its name's start (Brush_, Static_,
        Area...) }
      K := Items[I].Name;
      N := 1;
      while (N <= Length(K)) and not (K[N] in ['_', '0'..'9']) do
        Inc(N);
      K := Items[I].ClassName + ':' + Copy(K, 1, N - 1);
      if not Items[I].Exists then
        K := K + '(off)';
      if not Counts.TryGetValue(K, N) then
        N := 0;
      Counts.AddOrSetValue(K, N + 1);
    end;
    S := '';
    for K in Counts.Keys do
      S := S + Format(' %s %d', [K, Counts[K]]);
    WritelnLog('Doom3Level', 'Scenes: %d children of the map:%s', [Count, S]);
  finally
    Counts.Free;
  end;
end;

procedure TDoom3Map.BuildStaticGroups;
var
  G: Integer;
  S: TD3Scene;
begin
  SetLength(FStaticGroupScenes, Length(FStaticGroupRoots));
  for G := 0 to High(FStaticGroupRoots) do
  begin
    S := TD3Scene.Create(nil);
    S.SetTransient;
    S.Name := Format('StaticGroup%d_%d', [FStaticGroupAreas[G], FStaticGroupFlags[G]]);
    S.Load(FStaticGroupRoots[G], True);
    S.PreciseCollisions := (FStaticGroupFlags[G] and 1) <> 0;
    S.Collides := S.PreciseCollisions;
    S.Pickable := (FStaticGroupFlags[G] and 2) <> 0;
    S.CastShadows := (FStaticGroupFlags[G] and 4) <> 0;
    S.OpenMeshesCast := True;
    Add(S);
    FStaticGroupScenes[G] := S;
  end;
end;

function TDoom3Map.StaticGroupCount: Integer;
begin
  Result := Length(FStaticGroupScenes);
end;

function TDoom3Map.StaticGroupScene(const I: Integer): TCastleScene;
begin
  Result := FStaticGroupScenes[I];
end;

{ Static model entities with "noDynamicInteractions" light their back
  faces (D3NoLightFacing); env CD3_NODYN_FACING=1 tests them like others. }
function NoFacingFor(const E: TD3MapEntity): Boolean;
begin
  Result := E.BoolValue('noDynamicInteractions') and
    (GetEnvironmentVariable('CD3_NODYN_FACING') <> '1');
end;

procedure TDoom3Map.BuildStaticModelEntities;
var
  E: TD3MapEntity;
  Def: TStringList;
  Decl: TD3ModelDecl;
  Path, SkinName, Cls: String;
  Model: TD3StaticModel;
  B: TD3BrushEntity;
  Rot: TMatrix3;
  Materials: array of String;
  I: Integer;
  StaticRoot: TX3DRootNode;
  SkinDecl: TD3Skin;

  { Model's shapes for E, its crowded surfaces split (CrowdedModelCopy) }
  function BuildEntityNode: TX3DRootNode;
  var
    Crowded: TD3StaticModel;
  begin
    Crowded := CrowdedModelCopy(E, Model);
    try
      if Crowded <> nil then
        Result := Crowded.BuildNode(SkinName, E.Pairs, B.Parms)
      else
        Result := Model.BuildNode(SkinName, E.Pairs, B.Parms);
    finally
      FreeCrowdedCopy(Crowded, Model);
    end;
  end;

begin
  FCrowdedModelSurfaces := 0;
  FCrowdedModelPieces := 0;
  for E in FMapFile.Entities do
  begin
    if EntityInhibited(E) then
      Continue;
    if SameText(E.ClassName_, 'worldspawn') then
      Continue;
    Def := Decls.EntityDef(E.ClassName_);
    Path := EntityModelPath(E, Def, Decl);
    if not IsStaticModelPath(Path) then
      Continue;
    Model := StaticModels.Model(Path);
    if Model = nil then
      Continue;
    SkinName := E.Value('skin');
    if (SkinName = '') and (Def <> nil) then
      SkinName := Def.Values['skin'];
    if (SkinName = '') and (Decl <> nil) then
      SkinName := Decl.Skin;
    SkinDecl := nil;
    if SkinName <> '' then
      SkinDecl := Decls.Skin(SkinName);

    B := TD3BrushEntity.Create;
    B.Entity := E;
    B.LocalMin := Model.BoundsMin;
    B.LocalMax := Model.BoundsMax;
    B.Parms := TD3EntityParms.Create;
    B.Parms.FromKeys(E.Pairs);
    Cls := LowerCase(E.ClassName_);
    SetLength(Materials, Model.Surfaces.Count);
    for I := 0 to Model.Surfaces.Count - 1 do
      Materials[I] := Model.Surfaces[I].Material;
    if (SkinName = '') and MergeableStatic(E, Materials) then
    begin
      D3NoLightFacing := NoFacingFor(E);
      StaticRoot := BuildEntityNode;
      D3NoLightFacing := False;
      FogEntity(StaticRoot, E, Model.BoundsMin, Model.BoundsMax);
      if MergeStaticEntity(E, StaticRoot, Model.BoundsMin, Model.BoundsMax,
        not E.BoolValue('noclipmodel') and E.BoolValue('solid', True),
        not E.BoolValue('noclipmodel') and E.BoolValue('solid', True),
        EntityCasts(E, Materials), B.Parms) then
      begin
        AddStaticParticleDeforms(Model, SkinName, E);
        B.Parms := nil;
        FreeAndNil(B);
        Inc(FStaticModelCount);
        Continue;
      end;
      B.Scene := TD3Scene.Create(nil);
      B.Scene.Load(StaticRoot, True);
    end else
    begin
      B.Scene := TD3Scene.Create(nil);
      D3NoLightFacing := NoFacingFor(E);
      StaticRoot := BuildEntityNode;
      D3NoLightFacing := False;
      FogEntity(StaticRoot, E, Model.BoundsMin, Model.BoundsMax);
      B.Scene.Load(StaticRoot, True);
    end;
    B.Scene.SetTransient;
    B.Scene.Name := 'Static_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
    AddStaticParticleDeforms(Model, SkinName, E);
    { map geometry (func_static, doors...) collides, unless "noclipmodel";
      lights' fixtures, items and other props don't }
    B.Scene.PreciseCollisions := (Copy(Cls, 1, 5) = 'func_') and
      not E.BoolValue('noclipmodel') and E.BoolValue('solid', True);
    if SkinDecl <> nil then
      for I := 0 to High(Materials) do
        Materials[I] := SkinDecl.Remap(Materials[I]);
    B.Scene.CastShadows := EntityCasts(E, Materials);
    B.Scene.OpenMeshesCast := True;
    B.Scene.Collides := B.Scene.PreciseCollisions;
    { moveables (barrels, crates, items lying around) are hit by shots:
      by their box }
    B.Scene.Pickable := B.Scene.PreciseCollisions or
      (E.Value('spawnclass') = 'idMoveable') or (E.Value('spawnclass') = 'idBarrel') or
      (E.Value('spawnclass') = 'idExplodingBarrel') or (E.Value('spawnclass') = 'idMoveableItem');
    B.Scene.Translation := D3ToCge(E.Origin);
    Rot := E.Rotation;
    SetD3Rotation(B.Scene, Rot);
    Add(B.Scene);
    B.SetHidden(E.IntValue('hide', 0) <> 0);
    FBrushes.Add(B);
    FBrushByName.TryAdd(LowerCase(E.Name), B);
    Inc(FStaticModelCount);
  end;
  if FCrowdedModelSurfaces > 0 then
    WritelnLog('Doom3Level', 'Static model surfaces with over %d lights: %d, split into %d',
      [D3CrowdedLights, FCrowdedModelSurfaces, FCrowdedModelPieces]);
end;

procedure MergeEntityDef(const E: TD3MapEntity); forward;

function TDoom3Map.BuildModelEntity(const E: TD3MapEntity): TD3ModelEntity;
var
  Def: TStringList;
  ModelName, MeshPath, SkinName: String;
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  ME: TD3ModelEntity;
  Anims: TStringList;
  Rot: TMatrix3;
  Offset: TVector3;
begin
  Result := nil;
  if EntityInhibited(E) then
    Exit;
  Def := Decls.EntityDef(E.ClassName_);
  ModelName := E.Value('model');
  if (ModelName = '') and (Def <> nil) then
    ModelName := Def.Values['model'];
  if ModelName = '' then
    Exit;
  MeshPath := '';
  Decl := nil;
  if SameText(ExtractFileExt(ModelName), '.md5mesh') then
    MeshPath := ModelName
  else
  begin
    Decl := Decls.ModelDecl(ModelName);
    if Decl <> nil then
      MeshPath := Decl.Mesh;
  end;
  if not SameText(ExtractFileExt(MeshPath), '.md5mesh') then
    Exit; { .lwo / .ase: BuildStaticModelEntities }
  Md5 := Md5Cache.Model(MeshPath);
  if Md5 = nil then
    Exit;
  SkinName := E.Value('skin');
  if (SkinName = '') and (Def <> nil) then
    SkinName := Def.Values['skin'];
  if (SkinName = '') and (Decl <> nil) then
    SkinName := Decl.Skin;
  Anims := nil;
  if Decl <> nil then
    Anims := Decl.Anims;
  Offset := TVector3.Zero;
  if Decl <> nil then
    Offset := Decl.Offset;

  ME := TD3ModelEntity.Create;
  ME.Entity := E;
  ME.EntityDef := Def;
  ME.Instance := TD3Md5Instance.Create(Md5, Anims, SkinName);
  ME.Instance.Parms.FromKeys(E.Pairs);
  ShowMd5GuiSurfaces(ME.Instance, E);
  if Decl <> nil then
  begin
    ME.Instance.FrameCommands := Decl.FrameCommands;
    ME.TorsoChannel := Decl.Channels.Values['torso'];
  end;
  ME.Instance.Scene.Collides := False;
  ME.Instance.Scene.Pickable := False;
  ME.Instance.Scene.Translation := D3ToCge(Offset);
  ME.Holder := TCastleTransform.Create(nil);
  ME.Holder.SetTransient;
  ME.Holder.Name := 'Model_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
  ME.Holder.Translation := D3ToCge(E.Origin);
  Rot := E.Rotation;
  SetD3Rotation(ME.Holder, Rot);
  ME.Holder.Add(ME.Instance.Scene);
  FogMovingModel(ME.Instance.Scene);
  ME.Offset := Offset;
  if Def <> nil then
    BuildHead(ME, Def.Values['def_head'], Def.Values['head_joint']);
  { "hide" "1" (or "2"): hidden until a trigger shows it (TD3Game.Activate) }
  ME.Hidden := E.IntValue('hide', 0) <> 0;
  ME.Holder.Exists := not ME.Hidden;
  Add(ME.Holder);
  FModels.Add(ME);
  FModelByName.TryAdd(LowerCase(E.Name), ME);
  Result := ME;
end;

{ The x-ray copies of the model entities with a "skin_xray" (the body)
  and "skin_head_xray" (the head): only in maps with an x-ray window. }
procedure TDoom3Map.BuildXrayCopies;
var
  ME: TD3ModelEntity;
  XC: TD3XrayCopy;
  Skin, HeadSkin: String;
  XLight: TCastlePointLight;
  I: Integer;
begin
  if XraySurfaceCount = 0 then
    Exit;
  { the x-ray view's lights: the map's lights of a spectrum (the copies'
    surfaces of a spectrum are lit by them, all by all: the maps have one
    spectrum), spheres fading to zero at the light's size }
  for I := 0 to FSpectrumLights - 1 do
  begin
    XLight := TCastlePointLight.Create(nil);
    XLight.Translation := FSpectrumLightPlaces[I];
    XLight.Color := FSpectrumLightColors[I];
    XLight.Radius := Max(1, FSpectrumLightRadii[I]);
    XLight.RadiusFalloff := True;
    XLight.Attenuation := Vector3(1, 0, 2 / Sqr(XLight.Radius));
    XLight.Intensity := LightIntensity;
    XLight.Shadows := False;
    FXrayRoot.Add(XLight);
    FXrayLights.Add(XLight);
  end;
  for ME in FModels do
  begin
    Skin := ME.Entity.Value('skin_xray');
    HeadSkin := ME.Entity.Value('skin_head_xray');
    if ME.EntityDef <> nil then
    begin
      if Skin = '' then
        Skin := ME.EntityDef.Values['skin_xray'];
      if HeadSkin = '' then
        HeadSkin := ME.EntityDef.Values['skin_head_xray'];
    end;
    if (Skin = '') and ((HeadSkin = '') or (ME.HeadInstance = nil)) then
      Continue;
    XC := TD3XrayCopy.Create;
    XC.Owner := ME;
    XC.Holder := TCastleTransform.Create(nil);
    XC.Holder.Exists := False;
    if Skin <> '' then
    begin
      XC.Instance := TD3Md5Instance.Create(ME.Instance.Model, nil, Skin, True);
      XC.Instance.Scene.Collides := False;
      XC.Instance.Scene.Pickable := False;
      XC.Holder.Add(XC.Instance.Scene);
    end;
    if (HeadSkin <> '') and (ME.HeadInstance <> nil) then
    begin
      XC.HeadInstance := TD3Md5Instance.Create(ME.HeadInstance.Model, nil, HeadSkin, True);
      XC.HeadInstance.Scene.Collides := False;
      XC.HeadInstance.Scene.Pickable := False;
      XC.HeadHolder := TCastleTransform.Create(XC.Holder);
      XC.HeadHolder.Add(XC.HeadInstance.Scene);
      XC.Holder.Add(XC.HeadHolder);
    end;
    FXrayRoot.Add(XC.Holder);
    FXrayCopies.Add(XC);
  end;
  WritelnLog('Doom3Level', 'X-ray: %d stages (xrayRenderMap windows and _scratch2 panes), %d entities with an x-ray skin',
    [XraySurfaceCount, FXrayCopies.Count]);
end;

function TDoom3Map.XrayCopyCount: Integer;
begin
  Result := FXrayCopies.Count;
end;

function TDoom3Map.UpdateXrayCopies: Integer;
var
  C: TD3XrayCopy;
  ME: TD3ModelEntity;
begin
  Result := 0;
  for C in FXrayCopies do
  begin
    ME := C.Owner;
    { a hidden owner's copy shows all the same (Doom 3's Hide frees the
      entity's render entity, not its x-ray one: erebus3's zombies that
      wait hidden for their trigger show as skeletons); not one that is
      gone (removed, burnt away) }
    C.Holder.Exists := (ME.Holder.Exists or ME.Hidden) and ME.Holder.Visible;
    if not C.Holder.Exists then
      Continue;
    Inc(Result);
    C.Holder.Translation := ME.Holder.Translation;
    C.Holder.Rotation := ME.Holder.Rotation;
    C.Holder.Scale := ME.Holder.Scale;
    if C.Instance <> nil then
    begin
      C.Instance.Scene.Translation := ME.Instance.Scene.Translation;
      C.Instance.SetPose(ME.Instance.Pose);
    end;
    if (C.HeadInstance <> nil) and (ME.HeadInstance <> nil) and (ME.HeadHolder <> nil) then
    begin
      C.HeadHolder.Translation := ME.HeadHolder.Translation;
      C.HeadHolder.Rotation := ME.HeadHolder.Rotation;
      C.HeadInstance.Scene.Translation := ME.HeadInstance.Scene.Translation;
      C.HeadInstance.SetPose(ME.HeadInstance.Pose);
    end;
  end;
end;

procedure TDoom3Map.BuildModelEntities;
var
  E: TD3MapEntity;
begin
  for E in FMapFile.Entities do
    BuildModelEntity(E);
end;

function TDoom3Map.SpawnModelEntity(const E: TD3MapEntity): TD3ModelEntity;
begin
  MergeEntityDef(E);
  Result := BuildModelEntity(E);
end;

procedure TDoom3Map.BuildHead(const ME: TD3ModelEntity; const HeadDefName, JointName: String);
var
  HeadDef: TStringList;
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  SkinName, ModelName: String;
  I: Integer;
begin
  if (HeadDefName = '') or (JointName = '') then
    Exit;
  { a model decl (idAFAttachment::SetBody), or an entityDef naming one }
  ModelName := HeadDefName;
  SkinName := '';
  HeadDef := Decls.EntityDef(HeadDefName);
  if HeadDef <> nil then
  begin
    ModelName := HeadDef.Values['model'];
    SkinName := HeadDef.Values['skin'];
  end;
  Decl := Decls.ModelDecl(ModelName);
  if Decl <> nil then
    Md5 := Md5Cache.Model(Decl.Mesh)
  else
    Md5 := Md5Cache.Model(ModelName);
  if Md5 = nil then
    Exit;
  if (SkinName = '') and (Decl <> nil) then
    SkinName := Decl.Skin;
  if Decl <> nil then
  begin
    ME.HeadInstance := TD3Md5Instance.Create(Md5, Decl.Anims, SkinName);
    { lip sync anims say their lines: sound_voice frame commands }
    ME.HeadInstance.FrameCommands := Decl.FrameCommands;
  end else
    ME.HeadInstance := TD3Md5Instance.Create(Md5, nil, SkinName);
  { copy_joint <body joint> = <head joint>: the head's neck follows the
    body's (its animation and head looks); copy_joint_world (the eyes)
    isn't done }
  for I := 0 to ME.Entity.Pairs.Count - 1 do
    if SameText(Copy(ME.Entity.Pairs.Names[I], 1, 11), 'copy_joint ') then
      ME.HeadInstance.AddCopyJoint(ME.Instance, Trim(Copy(ME.Entity.Pairs.Names[I], 12, MaxInt)),
        Trim(ME.Entity.Pairs.ValueFromIndex[I]));
  ME.HeadInstance.Scene.Collides := False;
  ME.HeadInstance.Scene.Pickable := False;
  FogMovingModel(ME.HeadInstance.Scene);
  if Decl <> nil then
    ME.HeadInstance.Scene.Translation := D3ToCge(Decl.Offset);
  ME.HeadJoint := JointName;
  ME.HeadHolder := TCastleTransform.Create(ME.Holder);
  ME.HeadHolder.SetTransient;
  ME.HeadHolder.Add(ME.HeadInstance.Scene);
  ME.Holder.Add(ME.HeadHolder);
  ME.UpdateHead;
  Inc(FHeadCount);
end;

class function TDoom3Map.EntityInhibited(const E: TD3MapEntity): Boolean;
begin
  case Skill of
    0: Result := E.BoolValue('not_easy');
    1: Result := E.BoolValue('not_medium');
    else Result := E.BoolValue('not_hard');
  end;
end;

class function TDoom3Map.EntitySpawnFunc(const E: TD3MapEntity): Boolean;
var
  Def: TStringList;
begin
  Def := Decls.EntityDef(E.ClassName_);
  Result := (Def <> nil) and (Def.Values['spawnfunc'] <> '');
end;

class function TDoom3Map.MapBasePath(const AMapName: String): String;
begin
  Result := NormalizeD3Path(AMapName);
  if Copy(Result, 1, 5) <> 'maps/' then
    Result := 'maps/' + Result;
  if (ExtractFileExt(Result) = '.map') or (ExtractFileExt(Result) = '.proc') then
    Result := ChangeFileExt(Result, '');
end;

class function TDoom3Map.MapExists(const AMapName: String): Boolean;
begin
  EnsureData;
  Result := (AMapName <> '') and D3Fs.FileExists(MapBasePath(AMapName) + '.proc');
end;

procedure MergeEntityDef(const E: TD3MapEntity);
var
  Def: TStringList;
  I: Integer;
  Key: String;
begin
  Def := Decls.EntityDef(E.ClassName_);
  if Def = nil then
    Exit;
  for I := 0 to Def.Count - 1 do
  begin
    Key := Def.Names[I];
    if (Key <> '') and (Copy(LowerCase(Key), 1, 7) <> 'editor_') and not E.HasKey(Key) then
      E.SetValue(Key, Def.ValueFromIndex[I]);
  end;
end;

procedure TDoom3Map.Rebuild;
var
  GuiArea: Integer;
  Base: String;
  E: TD3MapEntity;
  B: TD3BrushEntity;
  Overlays, Conditionals, Sprites, Flares, Glass, Haze, Reflections, MirrorsBefore, Tubes, Eyeballs: Integer;
  FogI, FogAreas: Integer;
  FogOutside, FogNames: String;
begin
  ClearMap;
  if FMapName = '' then
    Exit;
  EnsureData;
  Base := MapBasePath(FMapName);

  LoadProfileStep('clear');
  FProc := TD3ProcFile.Create;
  if not FProc.LoadFromVfs(Base + '.proc') then
  begin
    WritelnWarning('Doom3Level', 'Cannot load "%s.proc"', [Base]);
    FreeAndNil(FProc);
    Exit;
  end;
  FMapFile := TD3MapFile.Create;
  if not FMapFile.LoadFromVfs(Base + '.map') then
    WritelnWarning('Doom3Level', 'No entities: cannot load "%s.map"', [Base]);
  LoadProfileStep('proc+map');
  { like idGameLocal's spawnArgs: the entityDef's keys (with "inherit"
    resolved) are defaults for the map's keys (func_door: speed, lip,
    triggersize, sounds; func_rotating: start_on...) }
  for E in FMapFile.Entities do
    MergeEntityDef(E);

  { d3xp's portal sky: its surfaces are built as depth-only holes }
  BuildingPortalSkyMap := False;
  for E in FMapFile.Entities do
    if SameText(E.ClassName_, 'info_portalsky') then
      BuildingPortalSkyMap := True;

  FSpawnOrigin := TVector3.Zero;
  FSpawnAngle := 0;
  for E in FMapFile.Entities do
    if SameText(E.ClassName_, 'info_player_start') then
    begin
      FSpawnOrigin := D3ToCge(E.Origin);
      FSpawnAngle := E.Angle;
      Break;
    end;

  Overlays := OverlayShapeCount;
  Conditionals := ConditionalShapeCount;
  Sprites := SpriteCount;
  Glass := GlassCount;
  Flares := FlareCount;
  Haze := HazeCount;
  Reflections := ReflectionCount;
  MirrorsBefore := MirrorCount;
  Tubes := TubeSurfaceCount;
  Eyeballs := EyeballSurfaceCount;
  MapParticleDeforms.Clear;
  SoftParticlesLook := (not D3BfgLook) or (GetEnvironmentVariable('CD3_BFG_SOFT_PARTICLES') = '1');
  { additive particles over the void, like the map's additive surfaces
    (VoidAddShapes; env CD3_VOID_ADD_PARTICLES=0 none) }
  ParticleVoidFrames := 1;
  if VoidAddOn < 0 then
    VoidAddOn := Ord(GetEnvironmentVariable('CD3_VOID_ADD') <> '0');
  if (VoidAddOn = 1) and SoftParticlesAvailable and
     (GetEnvironmentVariable('CD3_VOID_ADD_PARTICLES') <> '0') then
    ParticleVoidEffect := @ParticleVoidAdd
  else
    ParticleVoidEffect := nil;
  BuildWorld;
  LoadProfileStep('world');
  BuildCollision(Base);
  LoadProfileStep('shadow casters');
  BuildBrushEntities;
  BuildBeams;
  FindPortalSkyAreas;
  LoadProfileStep('brushes');
  WritelnLog('Doom3Level', 'Material stages: %d overlays, %d sprites, %d glass surfaces, %d flares',
    [OverlayShapeCount - Overlays, SpriteCount - Sprites, GlassCount - Glass, FlareCount - Flares]);
  WritelnLog('Doom3Level', 'Special stages: %d heat haze glass surfaces, %d reflections, %d mirrors',
    [HazeCount - Haze, ReflectionCount - Reflections, MirrorCount - MirrorsBefore]);
  PlaceRemoteViews;
  BuildStaticModelEntities;
  LoadProfileStep('static models');
  WritelnLog('Doom3Level', 'Conditional stages: %d shapes with an "if" condition',
    [ConditionalShapeCount - Conditionals]);
  WritelnLog('Doom3Level', 'Deforms: %d tube shapes, %d eyeball surfaces',
    [TubeSurfaceCount - Tubes, EyeballSurfaceCount - Eyeballs]);
  BuildStaticGroups;
  for B in FBrushes do
  begin
    B.Areas := BoxAreas(Self, B.Scene.BoundingBox);
    B.AreasPos := B.Scene.Translation;
    B.AreasRot := B.Scene.Rotation;
  end;
  ApplyLightMasks;
  { the GUIs on the surfaces become live (events, transitions, the cursor) }
  for GuiArea := 0 to High(FAreaScenes) do
  begin
    CollectGuiSurfaces(FAreaScenes[GuiArea], '', nil);
    CollectGuiSurfaces(FAreaNonSolid[GuiArea], '', nil);
  end;
  for B in FBrushes do
    CollectGuiSurfaces(B.Scene, B.Entity.Name, B.Entity.Pairs);
  if FGuiSurfaces.Count > 0 then
    WritelnLog('Doom3Level', 'GUIs: %d live GUI surfaces', [FGuiSurfaces.Count]);
  if FSpawnModels then
    BuildModelEntities;
  BuildXrayCopies;
  LoadProfileStep('md5 models');
  UpdateShadowMapCasting;
  WritelnLog('Doom3Level', 'Map "%s": %d areas, %d triangles, %d lights, %d brush entities, %d static models, %d md5 models (%d with heads)',
    [Base, FProc.NumAreas, TriangleCount, Length(FLights), FBrushes.Count - FStaticModelCount,
     FStaticModelCount, FModels.Count, FHeadCount]);
  if Length(FBlendBoxes) > 0 then
    WritelnLog('Doom3Level', 'Blend lights: %d (%s), on %d surfaces (%d effects)',
      [Length(FBlendBoxes), String.Join(' ', FBlendNames), FBlendShapeCount, FBlendEffectCount]);
  if Length(FFogBoxes) > 0 then
  begin
    FogAreas := 0;
    FogNames := '';
    for FogI := 0 to High(FFogEntities) do
      FogNames := FogNames + Iff(FogI = 0, '', ' ') + FFogEntities[FogI].Name;
    for FogI := 0 to High(FAreaFogs) do
      if Length(FAreaFogs[FogI]) > 0 then
        Inc(FogAreas);
    WritelnLog('Doom3Level', 'Fog lights: %d (%s), %d areas fogged, %d surfaces (%d of %d entities; %d fog effects; %d surfaces split at the fog''s box)',
      [Length(FFogBoxes), FogNames, FogAreas, FFogShapeCount,
       FFogEntityCount, FMapFile.Entities.Count, Length(FFogNodes), FFogSplitCount]);
    FogOutside := '';
    for FogI := 0 to High(FFogAreas) do
      if Length(FFogAreas[FogI]) = 0 then
        FogOutside := FogOutside + ' ' + FFogEntities[FogI].Name;
    if FogOutside <> '' then
      WritelnLog('Doom3Level', 'Fog lights in no area (never drawn, like Doom 3):%s', [FogOutside]);
  end;
  if FMergedStaticCount > 0 then
    WritelnLog('Doom3Level', 'Static entities: %d merged into %d scenes (env CD3_MERGE_STATIC=0: a scene each)',
      [FMergedStaticCount, Length(FStaticGroupScenes)]);
  LogChildCounts;
end;

function TDoom3Map.LoadMap(const AMapName: String): Boolean;
begin
  FMapName := AMapName;
  FLastViewArea := -1;
  Rebuild;
  Result := FProc <> nil;
end;

procedure TDoom3Map.Loaded;
begin
  inherited Loaded;
  { In the editor, show the map right away. The game calls LoadMap with
    the level it wants. }
  if CastleDesignMode then
    Rebuild;
end;

procedure TDoom3Map.SetMapName(const Value: String);
begin
  if FMapName = Value then
    Exit;
  FMapName := Value;
  if not (csLoading in ComponentState) then
    Rebuild;
end;

procedure TDoom3Map.SetSpawnModels(const Value: Boolean);
begin
  if FSpawnModels = Value then
    Exit;
  FSpawnModels := Value;
  if not (csLoading in ComponentState) then
    Rebuild;
end;

function TDoom3Map.GetAreaCount: Integer;
begin
  if FProc <> nil then
    Result := FProc.NumAreas
  else
    Result := 0;
end;

function TDoom3Map.GetEntityCount: Integer;
begin
  if FMapFile <> nil then
    Result := FMapFile.Entities.Count
  else
    Result := 0;
end;

function TDoom3Map.GetTriangleCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  if FProc <> nil then
    for I := 0 to FProc.ModelCount - 1 do
      Inc(Result, FProc.Model(I).TriangleCount);
end;

function TDoom3Map.LightNoSpecular(const AName: String): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FLights) do
    if (FLights[I].Entity <> nil) and SameText(FLights[I].Entity.Name, AName) then
      Exit(FLights[I].NoSpecular);
  Result := False;
end;

function TDoom3Map.LightSpecularScale(const I: Integer): Single;
begin
  if FSkipSpecular or (FLights[I].NoSpecular and FNoSpecularHonoured) then
    Result := 0
  else
    Result := 1;
end;

function TDoom3Map.SetNoSpecularLights(const Honoured: Boolean): Integer;
var
  I: Integer;
begin
  FNoSpecularHonoured := Honoured;
  Result := 0;
  for I := 0 to High(FLights) do
    if FLights[I].NoSpecular and (FLights[I].Node <> nil) and
       SetLightSpecularScale(FLights[I].Node, LightSpecularScale(I)) then
      Inc(Result);
end;

function TDoom3Map.SetSkipSpecular(const Skip: Boolean): Integer;
var
  I: Integer;
begin
  FSkipSpecular := Skip;
  Result := 0;
  for I := 0 to High(FLights) do
    if (FLights[I].Node <> nil) and
       SetLightSpecularScale(FLights[I].Node, LightSpecularScale(I)) then
      Inc(Result);
end;

function TDoom3Map.SetLightImages(const Exact: Boolean): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FLights) do
  begin
    if (FLights[I].Node = nil) or ((FLights[I].Tile.Z <= 0) and (FLights[I].FalloffTile.Z <= 0)) then
      Continue;
    ApplyLightImages(I, Exact);
    Inc(Result);
  end;
end;

procedure TDoom3Map.ApplyLightImages(const I: Integer; const Exact: Boolean);
var
  Use: Boolean;
begin
  if FLights[I].Node = nil then
    Exit;
  Use := Exact and LightAtlasOn;
  if Use then
  begin
    SetLightTile(FLights[I].Node, FLights[I].Tile);
    SetLightFalloffTile(FLights[I].Node, FLights[I].FalloffTile);
  end else
  begin
    SetLightTile(FLights[I].Node, TVector4.Zero);
    SetLightFalloffTile(FLights[I].Node, TVector4.Zero);
    SetLightStage2(FLights[I].Node, TVector4.Zero, TMatrix4.Identity, False);
  end;
  UpdateLightTexMatrix(I);
  { the image's colors are the tint (in the shader) }
  if Use and (FLights[I].Tile.Z > 0) then
    FLights[I].Tint := Vector3(1, 1, 1)
  else
    FLights[I].Tint := ProjectionTint(FLights[I].ProjectionImage);
  ApplyLightColor(I, LightShaderColor(I));
end;

procedure TDoom3Map.UpdateLightTexMatrix(const I: Integer);
var
  Shader: TD3Material;
  S1, S2: Integer;
begin
  Shader := FLights[I].Shader;
  S1 := FLights[I].Slot1;
  S2 := FLights[I].Slot2;
  if (Shader <> nil) and (Length(Shader.LightStageTexOps(S1)) > 0) then
    SetLightTexMatrix(FLights[I].Node, TD3Material.TexMatrix(Shader.LightStageTexOps(S1), LightExprContext(I)),
      Shader.LightStageZeroClamp(S1))
  else
    SetLightTexMatrix(FLights[I].Node, TMatrix4.Identity);
  { the second slot's image, its own texture matrix }
  if (Shader <> nil) and (S2 >= 0) and (FLights[I].Tile2.Z > 0) and (FLights[I].Tile.Z > 0) and
     LightImages and LightAtlasOn then
    SetLightStage2(FLights[I].Node, FLights[I].Tile2,
      TD3Material.TexMatrix(Shader.LightStageTexOps(S2), LightExprContext(I)), Shader.LightStageZeroClamp(S2))
  else
    SetLightStage2(FLights[I].Node, TVector4.Zero, TMatrix4.Identity, False);
end;

function TDoom3Map.GetLightCount: Integer;
begin
  Result := Length(FLights);
end;

function TDoom3Map.Light(const I: Integer): TD3LightInfo;
begin
  Result := FLights[I];
end;

function TDoom3Map.FindLight(const AName: String): Integer;
begin
  if not FLightByName.TryGetValue(LowerCase(AName), Result) then
    Result := -1;
end;

function TDoom3Map.LightStrength(const I: Integer): Single;
begin
  Result := FLights[I].Fade;
  { off is the node's IsOn }
  if (FLights[I].Level > 0) and (FLights[I].Level < FLights[I].Levels) then
    Result := Result * FLights[I].Level / FLights[I].Levels;
end;

procedure TDoom3Map.UpdateLightModel(const I: Integer);
var
  B: TD3BrushEntity;
  K: Integer;
  Strength: Single;
  C: TVector4;
begin
  if FLights[I].Entity = nil then
    Exit;
  B := FindBrush(FLights[I].Entity.Name);
  if (B = nil) or (B.Parms = nil) then
    Exit;
  Strength := 0;
  if FLights[I].StartOn then
    Strength := LightStrength(I);
  if FLights[I].Shader <> nil then
    C := FLights[I].Shader.EvalLightStageColor(0, LightExprContext(I))
  else
    C := Vector4(FLights[I].Parms.Parms[0], FLights[I].Parms.Parms[1], FLights[I].Parms.Parms[2], 1);
  for K := 0 to 2 do
    B.Parms.Parms[K] := Max(0, C.Data[K]) * Strength;
  B.Parms.Sound := FLights[I].Parms.Sound;
end;

procedure TDoom3Map.UpdateLightModels;
var
  I: Integer;
begin
  for I := 0 to High(FLights) do
    UpdateLightModel(I);
end;

procedure TDoom3Map.SetLightLevel(const I, Value: Integer);
begin
  SetLightOn(I, Value > 0);
  if (Value <= 0) or (Value >= FLights[I].Levels) then
    Exit;
  FLights[I].Level := Value;
  ApplyLightColor(I, LightShaderColor(I));
  UpdateLightModel(I);
end;

procedure TDoom3Map.SetLightOn(const I: Integer; const Value: Boolean);
begin
  FLights[I].StartOn := Value;
  { idLight::On: the shader's time starts again (SHADERPARM_TIMEOFFSET
    -time: a flicker table from its start) }
  if Value and not LightTimeOffsetOld then
    FLights[I].Parms.Parms[4] := -FTime;
  { idLight::On: the full level again }
  FLights[I].Level := Ord(Value) * FLights[I].Levels;
  if Value and (FLights[I].Levels > 1) then
    ApplyLightColor(I, LightShaderColor(I));
  UpdateLightModel(I);
  { applied by UpdateVisibility, also when the light's areas are visible }
  FLights[I].Node.IsOn := Value and
    ((FPortals = nil) or (not FPortalCulling) or AnyAreaVisible(FPortals, FLights[I].Areas));
  if FLights[I].Fog >= 0 then
    ApplyFog(FLights[I].Fog);
end;

procedure TDoom3Map.SingleLight(const I: Integer);
var
  K: Integer;
begin
  for K := 0 to High(FLights) do
    if K <> I then
      FLights[K].Node.IsOn := False;
end;

procedure TDoom3Map.SetLightParm(const I, Parm: Integer; const Value: Single);
begin
  if (Parm < 0) or (Parm > High(FLights[I].Parms.Parms)) then
    Exit;
  FLights[I].Parms.Parms[Parm] := Value;
  ApplyLightColor(I, LightShaderColor(I));
  UpdateLightModel(I);
end;

procedure TDoom3Map.CollectGuiTexture(Node: TX3DNode);
begin
  if (TImageTextureNode(Node).FdUrl.Count > 0) and
     (Copy(TImageTextureNode(Node).FdUrl.Items[0], 1, 6) = 'd3gui:') then
    FGuiTextures.Add(Node);
end;

procedure TDoom3Map.ShowMd5GuiSurfaces(const Instance: TD3Md5Instance; const E: TD3MapEntity);
var
  I, Shown: Integer;
  M: TD3Material;
  Url: String;
begin
  if GetEnvironmentVariable('CD3_MD5_GUIS') = '0' then
    Exit;
  Shown := 0;
  for I := 0 to High(Instance.MeshShapes) do
  begin
    M := Decls.Material(Instance.MeshMaterials[I]);
    if M.GuiSurf = '' then
      Continue;
    Url := GuiSurfaceUrl(M.GuiSurf, E.Pairs);
    if Url = '' then
      Continue;
    Instance.SetGuiAppearance(I, GuiAppearance(Url));
    Inc(Shown);
  end;
  if Shown > 0 then
  begin
    CollectGuiSurfaces(Instance.Scene, E.Name, E.Pairs);
    WritelnLog('Doom3Level', 'GUI surfaces of the md5 model %s: %d', [E.Name, Shown]);
  end;
end;

procedure TDoom3Map.CollectGuiSurfaces(const Scene: TCastleScene; const EntityName: String;
  const Keys: TStrings);
var
  I, J: Integer;
  Tex: TImageTextureNode;
  Url, Path: String;
  Gui: TD3Gui;
  Surface: TD3GuiSurface;
begin
  if (Scene = nil) or (Scene.RootNode = nil) then
    Exit;
  FGuiTextures := TX3DNodeList.Create(False);
  try
    Scene.RootNode.EnumerateNodes(TImageTextureNode, @CollectGuiTexture, False);
    for I := 0 to FGuiTextures.Count - 1 do
    begin
      Tex := TImageTextureNode(FGuiTextures[I]);
      Url := Tex.FdUrl.Items[0];
      { the same GUI on several surfaces of the scene: one live GUI }
      Surface := nil;
      for J := 0 to FGuiSurfaces.Count - 1 do
        if (FGuiSurfaces[J].Scene = Scene) and (FGuiSurfaces[J].Nodes.Count > 0) and
           (TImageTextureNode(FGuiSurfaces[J].Nodes[0]).FdUrl.Items[0] = Url) then
        begin
          Surface := FGuiSurfaces[J];
          Break;
        end;
      if Surface = nil then
      begin
        Path := GuiUrlPath(Url);
        if Path = '' then
          Continue;
        Gui := TD3Gui.Create;
        if not Gui.LoadFromVfs(Path) then
        begin
          Gui.Free;
          Continue;
        end;
        Gui.StateFromKeys(Keys);
        Gui.Activate(Round(FTime * 1000));
        Surface := TD3GuiSurface.Create(Gui);
        Surface.Scene := Scene;
        Surface.EntityName := EntityName;
        FGuiSurfaces.Add(Surface);
      end;
      Surface.Nodes.Add(Tex);
    end;
  finally
    FreeAndNil(FGuiTextures);
  end;
end;

function TDoom3Map.GuiTrace(const Origin, Dir: TVector3; const MaxDistance: Single;
  out Surface: TD3GuiSurface; out TexCoord: TVector2; out Distance: Single): Boolean;
var
  S: TD3GuiSurface;
  Scene: TCastleScene;
  Sh: TShape;
  Tex: TAbstractTextureNode;
  Tracer: TGuiTracer;
begin
  Result := False;
  Surface := nil;
  TexCoord := TVector2.Zero;
  Distance := MaxDistance;
  Tracer := TGuiTracer.Create;
  try
    for S in FGuiSurfaces do
    begin
      if not (S.Scene is TCastleScene) or not S.Scene.Exists then
        Continue;
      Scene := TCastleScene(S.Scene);
      Tracer.Origin := Scene.WorldToLocal(Origin);
      Tracer.Dir := Scene.WorldToLocalDirection(Dir);
      Tracer.Best := Distance;
      Tracer.Found := False;
      for Sh in Scene.Shapes.TraverseList(True) do
      begin
        if (Sh.Node = nil) or (Sh.Node.Appearance = nil) then
          Continue;
        Tex := Sh.Node.Appearance.Texture;
        if (Tex = nil) and (Sh.Node.Appearance.Material is TUnlitMaterialNode) then
          Tex := TUnlitMaterialNode(Sh.Node.Appearance.Material).EmissiveTexture;
        if (Tex = nil) or (S.Nodes.IndexOf(Tex) < 0) then
          Continue;
        Sh.Triangulate(@Tracer.Triangle);
      end;
      if Tracer.Found then
      begin
        Distance := Tracer.Best;
        Surface := S;
        TexCoord := Tracer.BestTexCoord;
        Result := True;
      end;
    end;
  finally
    Tracer.Free;
  end;
end;

function TDoom3Map.GuiSurfaceOf(const Url: String): TD3GuiSurface;
begin
  Result := GuiSurfaceByUrl(Url);
  if (Result <> nil) and (FGuiSurfaces.IndexOf(Result) < 0) then
    Result := nil;
end;

procedure TDoom3Map.GuiSurfaceBox(const S: TD3GuiSurface);
var
  Sh: TShape;
  Tex: TAbstractTextureNode;
begin
  S.HasLocalBox := True;
  S.LocalBox := TBox3D.Empty;
  if not (S.Scene is TCastleScene) then
    Exit;
  for Sh in TCastleScene(S.Scene).Shapes.TraverseList(False) do
  begin
    if (Sh.Node = nil) or (Sh.Node.Appearance = nil) then
      Continue;
    Tex := Sh.Node.Appearance.Texture;
    if (Tex = nil) and (Sh.Node.Appearance.Material is TUnlitMaterialNode) then
      Tex := TUnlitMaterialNode(Sh.Node.Appearance.Material).EmissiveTexture;
    if (Tex <> nil) and (S.Nodes.IndexOf(Tex) >= 0) then
      S.LocalBox := S.LocalBox + Sh.BoundingBox;
  end;
end;

procedure TDoom3Map.UpdateGuis;
const
  { redraws per frame, and how often one GUI redraws while it keeps
    changing (transitions, the cursor moving): near GUIs at 25 Hz, further
    ones less often (MinInterval more every NearDistance units, up to
    MaxInterval), within RenderBudget seconds a frame }
  MaxRenders = 8;
  MinInterval = 0.04;
  MaxInterval = 0.5;
  NearDistance = 192;
  RenderBudget = 0.006;
  { a GUI waits CostFactor times its last redraw's time before the next
    (software rendering: a 60 window GUI with full screen layers takes
    ~14 ms, which every frame halved the frame rate), unless the player
    is using it: an animated panel in view takes at most an eighth of
    the time }
  CostFactor = 8;
  { the GUI texture's size follows the GUI's size on screen: the pixels
    across a screen of radius r at distance d are about
    FocalPixels * 2 * r / d (a 900 pixels high view with a 90 degree fov) }
  FocalPixels = 640;
var
  S: TD3GuiSurface;
  Renders, N, K: Integer;
  TimeMs: Integer;
  Box: TBox3D;
  Interval, Dist, Pixels, Radius: Single;
  Start, RenderStart: TTimerResult;
  Size: Integer;
begin
  TimeMs := Round(FTime * 1000);
  Renders := 0;
  Start := Timer;
  { the redraw budget goes round: GUIs that change every frame (videos)
    don't starve the others }
  N := FGuiSurfaces.Count;
  if N = 0 then
    Exit;
  FGuiRenderStart := FGuiRenderStart mod N;
  for K := 0 to N - 1 do
  begin
    S := FGuiSurfaces[(FGuiRenderStart + K) mod N];
    { GUIs out of sight (portal visibility) sleep, like Doom 3's that
      only run when drawn; the one the player looks at always runs }
    if not (S.Gui.CursorShown or (S.Scene = nil) or (S.Scene.Visible and S.Scene.Exists)) then
      Continue;
    S.Gui.Update(TimeMs);
    { a video on it changes every frame }
    if S.Gui.HasVideo then
      S.Gui.Dirty := True;
    { unchanged: only one drawn small may need a sharper redraw }
    if (not S.Gui.Dirty and (S.RenderedSize >= GuiImageWidth)) or
       (Renders >= MaxRenders) then
      Continue;
    if (Renders > 0) and (TimerSeconds(Timer, Start) > RenderBudget) then
      Continue;
    { out of the view: it redraws when seen (the time lines still run;
      before its first redraw it shows the small static picture); far
      away: less often and smaller }
    Interval := MinInterval;
    Size := GuiImageWidth;
    if FGuiViewKnown and (S.Scene <> nil) and not S.Gui.CursorShown then
    begin
      if not S.HasLocalBox then
        GuiSurfaceBox(S);
      if not S.LocalBox.IsEmpty then
      begin
        Box := S.LocalBox.Transform(S.Scene.WorldTransform);
        if not FGuiFrustum.Box3DCollisionPossibleSimple(Box) then
          Continue;
        { TBox3D.Radius is from (0, 0, 0): the box's own radius is half its
          diagonal }
        Radius := Box.Diagonal / 2;
        Dist := Max(0, PointsDistance(Box.Center, FGuiViewPos) - Radius);
        Interval := Min(MaxInterval, MinInterval * Max(1, Dist / NearDistance));
        Pixels := FocalPixels * 2 * Radius / Max(1, PointsDistance(Box.Center, FGuiViewPos));
        S.ScreenPixels := Pixels;
        S.BoxRadius := Radius;
        if Pixels < 160 then
          Size := GuiImageWidth div 4
        else
        if Pixels < 320 then
          Size := GuiImageWidth div 2;
      end;
    end;
    { coming closer: redraw sharper now }
    if Size > S.RenderedSize then
      S.Gui.Dirty := True;
    if not S.Gui.Dirty then
      Continue;
    S.RenderSize := Size;
    { on the GPU (TViewPlay draws the recorded quads into the full size
      texture): cheap enough for materials that scroll and
      turn every frame, less often far away }
    if GuisOnGpu then
      Interval := Interval - MinInterval
    else
      Interval := Max(Interval, S.RenderSeconds * CostFactor);
    if (S.Renders = 0) or (FTime - S.LastRender >= Interval) or S.Gui.CursorShown then
    begin
      RenderStart := Timer;
      if GuisOnGpu then
      begin
        if S.RenderedSize <> GuiImageWidth then
        begin
          { the texture for it, with a small picture stretched over it }
          S.RenderSize := GuiStaticSize;
          S.StretchTo := GuiImageWidth;
          S.Render(False);
        end;
        S.RecordQuads;
      end else
      begin
        S.StretchTo := 0;
        S.Render(False);
      end;
      S.RenderSeconds := TimerSeconds(Timer, RenderStart);
      S.LastRender := FTime;
      Inc(Renders);
      Inc(FGuiRenders);
      { the next frame starts after the last one drawn }
      if Renders = MaxRenders then
        FGuiRenderStart := (FGuiRenderStart + K + 1) mod N;
    end;
  end;
end;

function TDoom3Map.SetGuiParm(const E: TD3MapEntity; const Key, Value: String): Integer;
var
  B: TD3BrushEntity;
  I: Integer;
  Tex: TImageTextureNode;
  Path, NewUrl: String;
  S: TD3GuiSurface;
  Live: Boolean;
begin
  Result := 0;
  E.SetValue(Key, Value);
  { live GUIs: their gui:: state (redrawn by UpdateGuis) }
  Live := False;
  for S in FGuiSurfaces do
    if SameText(S.EntityName, E.Name) then
    begin
      Live := True;
      if S.Gui.StateValue(Key) <> Value then
      begin
        S.Gui.SetState(Key, Value);
        Inc(Result);
      end;
    end;
  if Live then
    Exit;
  B := FindBrush(E.Name);
  if (B = nil) or (B.Scene.RootNode = nil) then
    Exit;
  FGuiTextures := TX3DNodeList.Create(False);
  try
    B.Scene.RootNode.EnumerateNodes(TImageTextureNode, @CollectGuiTexture, False);
    for I := 0 to FGuiTextures.Count - 1 do
    begin
      Tex := TImageTextureNode(FGuiTextures[I]);
      Path := GuiUrlPath(Tex.FdUrl.Items[0]);
      if Path = '' then
        Continue;
      { drawn once per state, then cached }
      NewUrl := GuiImageUrl(Path, E.Pairs);
      if (NewUrl <> '') and (NewUrl <> Tex.FdUrl.Items[0]) then
      begin
        Tex.SetUrl([NewUrl]);
        Inc(Result);
      end;
    end;
  finally
    FreeAndNil(FGuiTextures);
  end;
end;

procedure TDoom3Map.SetLightShader(const I: Integer; const ShaderName: String);
var
  Shader: TD3Material;
begin
  if (I < 0) or (I > High(FLights)) then
    Exit;
  Shader := nil;
  if ShaderName <> '' then
    Shader := Decls.Material(ShaderName);
  if (Shader <> nil) and not Shader.Defined then
    Shader := nil;
  FLights[I].Shader := Shader;
  SetLightStages(I);
  { the new shader's image when the atlas has it (else the old profile) }
  if Shader <> nil then
    FLights[I].ProjectionImage := Shader.StageImage
  else
    FLights[I].ProjectionImage := '';
  SetLightStageTiles(I);
  ApplyLightImages(I, LightImages);
end;

function TDoom3Map.ReplaceGui(const EntityName, OldPath, NewPath: String; const Keys: TStrings): Boolean;
var
  S: TD3GuiSurface;
  Gui: TD3Gui;
begin
  Result := False;
  for S in FGuiSurfaces do
    if SameText(S.EntityName, EntityName) and SameText(S.Gui.Name, OldPath) then
    begin
      Gui := TD3Gui.Create;
      if not Gui.LoadFromVfs(NewPath) then
      begin
        Gui.Free;
        Continue;
      end;
      if Keys <> nil then
        Gui.StateFromKeys(Keys);
      Gui.Activate(Round(FTime * 1000));
      S.Gui.Free;
      S.Gui := Gui;
      S.Gui.Dirty := True;
      Result := True;
    end;
end;

procedure TDoom3Map.SetLightPose(const I: Integer; const Location: TVector3; const Matrix: TMatrix4);
const
  Step = 8;
var
  D, Margin: TVector3;
  BspAreas: TD3AreaList;
  J: Integer;
begin
  if (I < 0) or (I > High(FLights)) or (FLights[I].Node = nil) then
    Exit;
  { a light that moves loses its precomputed shadow volume: the world's
    brushes cast for it again, like Doom 3 BFG (lightHasMoved: the prelight
    model only while the light hasn't moved). mc_underground's swinging
    lamp mre_light_16 kept its volume of the place it was built at.
    Env CD3_MOVED_PRELIGHT=1 keeps it. }
  if (not FLights[I].HasMoved) and (FLights[I].Fog < 0) and
     ((PointsDistanceSqr(Location, FLights[I].Location) > 0.0001) or
      not TMatrix4.Equals(Matrix, FLights[I].Matrix, 0.00001)) and
     (GetEnvironmentVariable('CD3_MOVED_PRELIGHT') <> '1') then
  begin
    FLights[I].HasMoved := True;
    if (I <= High(FPrelightScenes)) and (FPrelightScenes[I] <> nil) then
    begin
      FPrelightScenes[I].Exists := False;
      FPrelitLights.Remove(FLights[I].Node);
    end;
  end;
  FLights[I].Location := Location;
  FLights[I].Matrix := Matrix;
  if FLights[I].Fog >= 0 then
  begin
    FFogBoxes[FLights[I].Fog] := FFogHomes[FLights[I].Fog].Translate(
      Location - D3ToCge(FLights[I].Entity.LightOrigin));
    ApplyFog(FLights[I].Fog);
    Exit;
  end;
  { in other areas than it was (a lift's lamp on another floor): it is on
    while one of those is visible }
  if (FProc <> nil) and (Length(FLights[I].Areas) <> 0) and
     (PointsDistanceSqr(Location, FLights[I].AreasLocation) > Step * Step) then
  begin
    D := CgeToD3(Location - FLights[I].AreasLocation);
    FLights[I].AreasLocation := Location;
    FLights[I].CenterArea := AreaAt(Location);
    FLights[I].VolumeMin := FLights[I].VolumeMin + D;
    FLights[I].VolumeMax := FLights[I].VolumeMax + D;
    Margin := Vector3(Step, Step, Step);
    BspAreas := FProc.BoxAreas(FLights[I].VolumeMin - Margin, FLights[I].VolumeMax + Margin);
    if Length(BspAreas) <> 0 then
    begin
      SetLength(FLights[I].Areas, Length(BspAreas));
      for J := 0 to High(BspAreas) do
        FLights[I].Areas[J] := BspAreas[J];
      { its areas' masks are the map's: it lights everything in its volume }
      FLights[I].Node.InternalGlobalLightsMaskIndex := 0;
    end;
    J := AreaAt(Location);
    if J >= 0 then
      FLights[I].OriginArea := J;
  end;
  { moved: only its radius bounds which shapes it reaches }
  if FLights[I].Node is TAbstractPositionalLightNode then
    TAbstractPositionalLightNode(FLights[I].Node).InternalVolumeBox := TBox3D.Empty;
  if FLights[I].Node is TPointLightNode then
    TPointLightNode(FLights[I].Node).Location := Location
  else
  if FLights[I].Node is TSpotLightNode then
    TSpotLightNode(FLights[I].Node).Location := Location;
  SetLightVolumeMatrix(FLights[I].Node, Matrix);
end;

procedure TDoom3Map.SetLightSound(const I: Integer; const Value: Single);
begin
  if (I >= 0) and (I <= High(FLights)) then
    FLights[I].Parms.Sound := Value;
end;

procedure TDoom3Map.SetLightFade(const I: Integer; const Value: Single);
begin
  if FLights[I].Fade = Value then
    Exit;
  FLights[I].Fade := Value;
  ApplyLightColor(I, LightShaderColor(I));
  UpdateLightModel(I);
end;

function TDoom3Map.FindBrush(const AName: String): TD3BrushEntity;
begin
  if not FBrushByName.TryGetValue(LowerCase(AName), Result) then
    Result := nil;
end;

function TDoom3Map.FindModelEntity(const AName: String): TD3ModelEntity;
begin
  if not FModelByName.TryGetValue(LowerCase(AName), Result) then
    Result := nil;
end;

function TDoom3Map.SpawnBrushEntity(const E: TD3MapEntity): TD3BrushEntity;
var
  Rot: TMatrix3;
begin
  Result := TD3BrushEntity.Create;
  Result.Entity := E;
  Result.Spawned := True;
  Result.Parms := TD3EntityParms.Create;
  Result.Parms.FromKeys(E.Pairs);
  Result.Scene := TD3Scene.Create(nil);
  Result.Scene.SetTransient;
  Result.Scene.Name := 'Brush_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
  Result.Scene.Collides := False;
  Result.Scene.Pickable := False;
  Result.Scene.Translation := D3ToCge(E.Origin);
  Rot := E.Rotation;
  SetD3Rotation(Result.Scene, Rot);
  Add(Result.Scene);
  FBrushes.Add(Result);
  FBrushByName.AddOrSetValue(LowerCase(E.Name), Result);
  { a "model" key naming a .proc model }
  if (E.Value('model') <> '') and (ExtractFileExt(E.Value('model')) = '') then
    SetBrushModel(Result, E.Value('model'));
end;

function TDoom3Map.SpawnStaticModelEntity(const E: TD3MapEntity): TD3BrushEntity;
var
  Def: TStringList;
  Decl: TD3ModelDecl;
  Path, SkinName: String;
  Model: TD3StaticModel;
  Root: TX3DRootNode;
  Rot: TMatrix3;
begin
  Result := nil;
  Def := Decls.EntityDef(E.ClassName_);
  Path := EntityModelPath(E, Def, Decl);
  if not IsStaticModelPath(Path) then
    Exit;
  Model := StaticModels.Model(Path);
  if Model = nil then
    Exit;
  SkinName := E.Value('skin');
  if (SkinName = '') and (Def <> nil) then
    SkinName := Def.Values['skin'];
  if (SkinName = '') and (Decl <> nil) then
    SkinName := Decl.Skin;
  Result := TD3BrushEntity.Create;
  Result.Entity := E;
  Result.Spawned := True;
  Result.LocalMin := Model.BoundsMin;
  Result.LocalMax := Model.BoundsMax;
  Result.Parms := TD3EntityParms.Create;
  Result.Parms.FromKeys(E.Pairs);
  Root := Model.BuildNode(SkinName, E.Pairs, Result.Parms);
  Result.Scene := TD3Scene.Create(nil);
  Result.Scene.Load(Root, True);
  Result.Scene.SetTransient;
  Result.Scene.Name := 'Static_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
  { the script moves it: no collisions (the ones it spawns are effects) }
  Result.Scene.Collides := False;
  Result.Scene.Pickable := False;
  Result.Scene.CastShadows := False;
  Result.Scene.Translation := D3ToCge(E.Origin);
  Rot := E.Rotation;
  SetD3Rotation(Result.Scene, Rot);
  Add(Result.Scene);
  FBrushes.Add(Result);
  FBrushByName.AddOrSetValue(LowerCase(E.Name), Result);
end;

function TDoom3Map.SpawnStaticAiEntity(const E: TD3MapEntity): TD3ModelEntity;
const
  StubText =
    'MD5Version 10' + LineEnding +
    'commandline ""' + LineEnding +
    'numJoints 1' + LineEnding +
    'numMeshes 0' + LineEnding +
    'joints {' + LineEnding +
    '  "origin" -1 ( 0 0 0 ) ( 0 0 0 )' + LineEnding +
    '}' + LineEnding;
var
  Def: TStringList;
  Decl: TD3ModelDecl;
  Path, SkinName: String;
  Model: TD3StaticModel;
  Scene: TD3Scene;
  Rot: TMatrix3;
begin
  Result := nil;
  Def := Decls.EntityDef(E.ClassName_);
  Path := EntityModelPath(E, Def, Decl);
  if not IsStaticModelPath(Path) then
    Exit;
  Model := StaticModels.Model(Path);
  if Model = nil then
    Exit;
  if FStubMd5 = nil then
  begin
    FStubMd5 := TD3Md5Model.Create;
    FStubMd5.Name := 'static model skeleton';
    { (it says False: no meshes; the joint is what counts) }
    FStubMd5.LoadFromText(StubText);
    if Length(FStubMd5.Joints) <> 1 then
    begin
      FreeAndNil(FStubMd5);
      Exit;
    end;
  end;
  SkinName := E.Value('skin');
  if (SkinName = '') and (Def <> nil) then
    SkinName := Def.Values['skin'];
  Result := TD3ModelEntity.Create;
  Result.Entity := E;
  Result.EntityDef := Def;
  Result.Instance := TD3Md5Instance.Create(FStubMd5, nil, '');
  Result.Instance.Parms.FromKeys(E.Pairs);
  Result.Instance.Scene.Collides := False;
  Result.Instance.Scene.Pickable := False;
  Result.Holder := TCastleTransform.Create(nil);
  Result.Holder.SetTransient;
  Result.Holder.Name := 'Model_' + SReplaceChars(E.Name, AllChars - ['a'..'z', 'A'..'Z', '0'..'9'], '_');
  Result.Holder.Translation := D3ToCge(E.Origin);
  Rot := E.Rotation;
  SetD3Rotation(Result.Holder, Rot);
  Result.Holder.Add(Result.Instance.Scene);
  { the static model, the holder's (freed with it) }
  Scene := TD3Scene.Create(Result.Holder);
  Scene.Load(Model.BuildNode(SkinName, E.Pairs, Result.Instance.Parms), True);
  Scene.Collides := False;
  Scene.Pickable := False;
  Scene.CastShadows := False;
  Result.Holder.Add(Scene);
  Result.Hidden := E.IntValue('hide', 0) <> 0;
  Result.Holder.Exists := not Result.Hidden;
  Add(Result.Holder);
  FModels.Add(Result);
  FModelByName.TryAdd(LowerCase(E.Name), Result);
end;

function TDoom3Map.SetBrushModel(const B: TD3BrushEntity; const ModelName: String): Boolean;
var
  Model: TD3ProcModel;
  Root: TX3DRootNode;
  Surf: TD3ProcSurface;
  I, Sprites: Integer;
  Materials: array of String;
begin
  Model := FProc.FindModel(ModelName);
  if (Model = nil) or (Model.AreaIndex >= 0) then
    Exit(False);
  B.LocalMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
  B.LocalMax := Vector3(-MaxSingle, -MaxSingle, -MaxSingle);
  Materials := nil;
  for Surf in Model.Surfaces do
  begin
    Materials := Concat(Materials, [Surf.Material]);
    for I := 0 to High(Surf.Vertexes) do
    begin
      B.LocalMin := Vector3(Min(B.LocalMin.X, Surf.Vertexes[I].Position.X),
        Min(B.LocalMin.Y, Surf.Vertexes[I].Position.Y), Min(B.LocalMin.Z, Surf.Vertexes[I].Position.Z));
      B.LocalMax := Vector3(Max(B.LocalMax.X, Surf.Vertexes[I].Position.X),
        Max(B.LocalMax.Y, Surf.Vertexes[I].Position.Y), Max(B.LocalMax.Z, Surf.Vertexes[I].Position.Z));
    end;
  end;
  Root := TX3DRootNode.Create;
  Sprites := SpriteCount;
  BuildProcModel(Model, Root, Root, B.Entity, B.Parms);
  AddLightLibrary(Root);
  { no fog lights: they are picked by the place at load, and this one moves }
  B.Scene.Load(Root, True);
  B.Scene.ProcessEvents := SpriteCount <> Sprites;
  B.Scene.CastShadows := EntityCasts(B.Entity, Materials);
  B.Scene.OpenMeshesCast := True;
  Result := True;
end;

type
  { to call TCastleTransform's protected HeightCollision on the children }
  TTransformHeightAccess = class(TCastleTransform)
  end;

function TDoom3Map.LocalHeightCollision(const APosition, GravityUp: TVector3;
  const TrianglesToIgnoreFunc: TTriangleIgnoreFunc;
  out AboveHeight: Single; out AboveGround: PTriangle): Boolean;
var
  I, J, N: Integer;
  C: TCastleTransform;
  Box: TBox3D;
  Tops: array of Single;
  Kids: array of TCastleTransform;
  T: Single;
  K: TCastleTransform;
  NewAbove: Boolean;
  NewHeight: Single;
  NewGround: PTriangle;
begin
  if (not FHeightBroadphase) or not TVector3.PerfectlyEquals(GravityUp, Vector3(0, 1, 0)) then
    Exit(inherited LocalHeightCollision(APosition, GravityUp, TrianglesToIgnoreFunc,
      AboveHeight, AboveGround));
  Result := False;
  AboveHeight := MaxSingle;
  AboveGround := nil;
  if not CheckCollides then
    Exit;
  SetLength(Tops, Count);
  SetLength(Kids, Count);
  N := 0;
  for I := 0 to Count - 1 do
  begin
    C := Items[I];
    if not (C.Exists and C.Collides) then
      Continue;
    Box := C.BoundingBox;
    if Box.IsEmpty or (Box.Min.Y > APosition.Y) or
       (APosition.X < Box.Min.X - 1) or (APosition.X > Box.Max.X + 1) or
       (APosition.Z < Box.Min.Z - 1) or (APosition.Z > Box.Max.Z + 1) then
      Continue;
    { highest top first (insertion) }
    T := Min(Box.Max.Y, APosition.Y);
    J := N;
    while (J > 0) and (Tops[J - 1] < T) do
    begin
      Tops[J] := Tops[J - 1];
      Kids[J] := Kids[J - 1];
      Dec(J);
    end;
    Tops[J] := T;
    Kids[J] := C;
    Inc(N);
  end;
  for I := 0 to N - 1 do
  begin
    { everything left is lower than the ground found }
    if Result and (APosition.Y - Tops[I] > AboveHeight) then
      Break;
    K := Kids[I];
    NewAbove := TTransformHeightAccess(K).HeightCollision(APosition, GravityUp, TrianglesToIgnoreFunc, NewHeight, NewGround);
    if NewHeight < AboveHeight then
    begin
      Result := NewAbove;
      AboveHeight := NewHeight;
      AboveGround := NewGround;
    end;
  end;
end;

function TDoom3Map.AreaAt(const P: TVector3): Integer;
begin
  if FProc = nil then
    Exit(-1);
  Result := FProc.PointInArea(CgeToD3(P));
end;

function TDoom3Map.NearAreaAt(const P: TVector3): Integer;
const
  { CGE directions: down first (an eye in a ceiling over its floor), then
    the sides, then up }
  Dirs: array [0..5] of TVector3 = (
    (X: 0; Y: -1; Z: 0), (X: 1; Y: 0; Z: 0), (X: -1; Y: 0; Z: 0),
    (X: 0; Y: 0; Z: 1), (X: 0; Y: 0; Z: -1), (X: 0; Y: 1; Z: 0));
  Steps: array [0..4] of Single = (8, 16, 32, 64, 96);
var
  S, D: Integer;
begin
  Result := AreaAt(P);
  if (Result >= 0) or (FProc = nil) then
    Exit;
  for S := 0 to High(Steps) do
    for D := 0 to High(Dirs) do
    begin
      Result := AreaAt(P + Dirs[D] * Steps[S]);
      if Result >= 0 then
        Exit;
    end;
end;

procedure TDoom3Map.Update(const SecondsPassed: Single; var RemoveMe: TRemoveType);
var
  ME: TD3ModelEntity;
  I: Integer;
  C: TVector3;
begin
  inherited Update(SecondsPassed, RemoveMe);
  if not FTimePaused then
    FTime := FTime + SecondsPassed;
  { the clock of videos (videomap) }
  RoqClock := FTime;
  if not FastForward then
  begin
    { scrolling / rotating textures, pulsing glows }
    if FProc <> nil then
      UpdateAnimatedSurfaces(FTime);
    { GUI time lines, transitions and redraws }
    UpdateGuis;
    { light shaders: strobes, flickers, pulses }
    for I := 0 to High(FLights) do
      if FLights[I].Animated and FLights[I].Node.IsOn then
      begin
        C := LightShaderColor(I);
        if not TVector3.Equals(C, FLights[I].Color, 0.002) then
        begin
          ApplyLightColor(I, C);
          UpdateLightModel(I);
        end;
      end;
    { light shaders whose image scrolls or rotates (fan blades) }
    for I := 0 to High(FLights) do
      if FLights[I].TexAnimated and FLights[I].Node.IsOn and (FLights[I].Tile.Z > 0) then
        UpdateLightTexMatrix(I);
    { the dynamic lights' shaders (the imp's flickering, turning flash) }
    for I := 0 to FDynamicLights.Count - 1 do
      if (FDynamicLights[I].ColorAnimated or FDynamicLights[I].TexAnimated) and
         FDynamicLights[I].Light.Exists then
        ApplyDynamicLight(FDynamicLights[I]);
  end;
  { animate md5 models (also in the editor, it's nice to see them move) }
  for ME in FModels do
  begin
    { skinning is the slow part: only for models that can be seen (portal
      visibility hides the others) }
    ME.Instance.Shown := ME.Holder.Visible and ME.Holder.Exists and not FastForward;
    if ME.Dormant then
    begin
      { its pose stays, its anims' clocks don't (env CD3_DORMANT_ANIM_CLOCK=0
        stops them) }
      if DormantAnimClock then
      begin
        ME.Instance.SkipTime(SecondsPassed * AnimTimeScale);
        if ME.HeadInstance <> nil then
          ME.HeadInstance.SkipTime(SecondsPassed);
      end;
      Continue;
    end;
    ME.Instance.Update(SecondsPassed * AnimTimeScale);
    if ME.HeadInstance <> nil then
    begin
      ME.HeadInstance.Shown := ME.Instance.Shown;
      ME.HeadInstance.Update(SecondsPassed);
      ME.UpdateHead;
    end;
  end;
end;

initialization
  DormantAnimClock := GetEnvironmentVariable('CD3_DORMANT_ANIM_CLOCK') <> '0';
  LightTimeOffsetOld := GetEnvironmentVariable('CD3_LIGHT_TIME_OFFSET') = 'old';
  PendingRemoteViews := TStringList.Create;
  MapParticleDeforms := specialize TObjectList<TD3ParticleDeform>.Create(True);
  RegisterSerializableComponent(TDoom3Map, 'Doom 3 Map');
  TDoom3Map.Skill := 1; // Doom 3's default g_skill: medium
finalization
  FreeAndNil(PendingRemoteViews);
  FreeAndNil(ScriptNames);
  FreeAndNil(MapParticleDeforms);
  FreeAndNil(SkySurfaceAngles);
  FreeAndNil(SkySurfaceApps);
end.
