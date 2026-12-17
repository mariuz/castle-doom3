{ Doom 3 skeletal models: .md5mesh (joints, meshes with weighted vertexes)
  and .md5anim (per frame joint transforms), MD5Version 10.

  TD3Md5Instance builds an X3D scene (one shape per mesh, Doom 3 materials
  through Doom3Materials) and skins it on the CPU every frame: positions are
  written to the TCoordinateNode and normals are recomputed by CGE. }
unit Doom3Md5;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleQuaternions, CastleTransform, CastleScene, X3DNodes,
  Doom3Lexer, Doom3Scene, Doom3Materials;

type
  TD3Joint = record
    Name: String;
    Parent: Integer;
    Position: TVector3;
    Orientation: TQuaternion;
  end;
  TD3JointArray = array of TD3Joint;
  { a joint's parent-relative place, without its name: the poses an anim
    switch blends from }
  TD3JointPlace = record
    Position: TVector3;
    Orientation: TQuaternion;
  end;
  TD3JointPlaceArray = array of TD3JointPlace;

  { A joint's transformation as rows of a 3 x 4 matrix (rotation and
    position), for skinning many vertexes. }
  TD3JointMatrix = record
    Rows: array [0..2] of TVector4;
  end;
  TD3JointMatrixArray = array of TD3JointMatrix;

  TD3Md5Vert = record
    ST: TVector2;
    StartWeight, WeightCount: Integer;
  end;

  TD3Md5Weight = record
    Joint: Integer;
    Bias: Single;
    Position: TVector3;
  end;

  TD3Md5Mesh = class
    Shader: String;
    Verts: array of TD3Md5Vert;
    Tris: array of Int32;
    Weights: array of TD3Md5Weight;
    { per vertex, the first one at the same place in the bind pose (Doom 3's
      dupVerts: vertexes the texture's seams made): they share one normal }
    FirstAt: array of Int32;
  end;

  TD3Md5Model = class
  strict private
    { per mesh: 0 not checked yet, 1 closed, 2 open }
    FMeshClosed: array of Byte;
    { After loading: the vertexes' FirstAt, and a second vertex where
      triangles with mirrored and plain texture coordinates meet, which
      need opposite bitangents (R_DuplicateMirroredVertexes). }
    procedure PrepareMesh(const MeshIndex: Integer);
    procedure SplitMirrored(const Mesh: TD3Md5Mesh);
  public
    Name: String;
    Joints: TD3JointArray;
    Meshes: specialize TObjectList<TD3Md5Mesh>;
    constructor Create;
    destructor Destroy; override;
    function LoadFromText(const Text: String): Boolean;
    { Doom 3 BFG's binary version (generated/rendermodels/*.bmd5mesh). }
    function LoadFromBinary(const Stream: TStream): Boolean;
    function JointIndex(const AName: String): Integer;
    { Skin a mesh with absolute joints into Doom 3 coordinates. }
    { The joints of a pose as matrices (for SkinMeshTo). }
    class procedure PoseMatrices(const Pose: TD3JointArray; var Matrices: TD3JointMatrixArray); static;
    { Skin a mesh with PoseMatrices into Dest (CGE coordinates, one per
      vertex). }
    { Scale shrinks the vertices towards their joints (Doom 3's
      SHADERPARM_MD5_SKINSCALE: gibbed bodies shrivel to nothing). }
    procedure SkinMeshTo(const MeshIndex: Integer; const Matrices: TD3JointMatrixArray; const Dest: PVector3;
      const Scale: Single = 1);
    procedure SkinMesh(const MeshIndex: Integer; const Pose: TD3JointArray;
      var Positions: array of TVector3);
    { Is the mesh closed (2-manifold) in the bind pose: every edge between
      two triangles going opposite ways? Only closed meshes cast shadow
      volumes in CGE. Cached. }
    function MeshClosed(const MeshIndex: Integer): Boolean;
  end;

  TD3Md5Anim = class
    Name: String;
    NumFrames, FrameRate, NumAnimatedComponents: Integer;
    { the second frame of PoseAt / LocalPoseAt, kept between calls (an
      array of joints made and freed for every model every frame costs
      a string reference per joint) }
    ScratchPose: TD3JointArray;
    Hierarchy: array of record
      Name: String;
      Parent, Flags, StartIndex: Integer;
    end;
    BaseFrame: array of record
      Position: TVector3;
      Orientation: TVector3; { quaternion x y z }
    end;
    Frames: array of array of Single;
    constructor Create;
    function LoadFromText(const Text: String): Boolean;
    { Doom 3 BFG's binary version (generated/anim/*.bmd5anim). }
    function LoadFromBinary(const Stream: TStream): Boolean;
    function Duration: Single;
    { Absolute (model space) joints of a frame. }
    procedure FramePose(const Frame: Integer; var Pose: TD3JointArray);
    { The first joint's position in a frame (what FramePose gives for it). }
    function RootPosition(const Frame: Integer): TVector3;
    { The root joint's position at a time, interpolated like PoseAt (the
      root has no parent). }
    function RootAt(const Time: Single; const Loop: Boolean): TVector3;
    { Interpolated pose at a time (seconds), looping or clamped. }
    procedure PoseAt(const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
    { The joints relative to their parents (not composed), interpolated. }
    procedure LocalPoseAt(const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
    procedure LocalFramePose(const Frame: Integer; var Pose: TD3JointArray);
  end;

  { Caches parsed models and animations by path. }
  TD3Md5Cache = class
  strict private
    FModels: specialize TObjectDictionary<String, TD3Md5Model>;
    FAnims: specialize TObjectDictionary<String, TD3Md5Anim>;
  public
    constructor Create;
    destructor Destroy; override;
    function Model(const Path: String): TD3Md5Model;
    function Anim(const Path: String): TD3Md5Anim;
    procedure Clear;
  end;

  { An animated instance: a TCastleScene skinned from a model and anims. }
  TD3Md5Instance = class;
  TD3FrameCommandEvent = procedure (const Sender: TD3Md5Instance; const Command: String) of object;

  { A joint of another instance (the body) whose local rotation a joint of
    this one (the head) takes (idActor's copy_joint, JOINTMOD_LOCAL_OVERRIDE). }
  TD3CopyJoint = record
    Source: TD3Md5Instance;
    FromJoint, ToJoint: Integer;
  end;

  { A "deform eyeball" mesh of an instance: its texture coordinates are
    projected again from the skinned positions every pose (the eye follows
    the focus triangle's joint). }
  TD3Md5Eyeball = record
    MeshIndex: Integer;
    Islands: TD3EyeIslands;
    TexCoord: TTextureCoordinateNode;
  end;

  TD3Md5Instance = class
  strict private
    FModel: TD3Md5Model;
    FScene: TCastleScene;
    FCoords: array of TCoordinateNode;
    { each mesh's normals and tangents, computed with the skinning (CGE
      would smooth the normals and find the tangents of every changed mesh
      again in its own, slower way), and its texture coordinates }
    FNormals: array of TNormalNode;
    FTangents: array of TTangentNode;
    FTexCoords: array of TTextureCoordinateNode;
    { the pose and skin scale the meshes were last skinned with: the same
      again (a frozen game, a still prop) skips the skinning }
    FSkinnedPose: TD3JointArray;
    FSkinnedScale: Single;
    { decal overlays (idRenderModelOverlay): shapes sharing a mesh's
      coordinates, the oldest first }
    FOverlays: array of TShapeNode;
    FEyeballs: array of TD3Md5Eyeball;
    FMatrices: TD3JointMatrixArray;
    { UpdateNormalsAndTangents: per mesh, each face's tangent factors (from
      its texture coordinates), and the tangents' sums (scratch) }
    FTanFactors: array of array of TVector2;
    { per mesh and vertex, the tangents' W: -1 on mirrored texture
      coordinates }
    FTanSigns: array of array of Single;
    FTanSums: array of TVector3;
    { the pose changed since the meshes were last skinned }
    FSkinPending, FShown: Boolean;
    { the animation's pose, and the one shown (FPose with the joint mods
      and copied joints) }
    FPose, FFinalPose: TD3JointArray;
    { out of sight, Update moves only the root (the origin's motion): the
      joints are sampled when something asks for them (EnsurePose), like
      Doom 3's idAnimator that builds a frame only when needed }
    FPoseStale: Boolean;
    { JOINTMOD_WORLD rotations (model space) by joint, FHasMod when set }
    FJointMods: array of TQuaternion;
    FHasMod: array of Boolean;
    { appearances a skin change replaced, kept (KeepExistingBegin) for a
      few updates: the scene and its renderer still use them until they
      have processed the change (freed at once, they crashed it later) }
    FReplacedAppearances: array of TAppearanceNode;
    { texture coordinates a glass mesh's reflection replaced by a generator
      (SetupSpecialShape): the tangents still read them (FTexCoords) }
    FKeptTexCoords: array of TTextureCoordinateNode;
    FReplacedAge: Integer;
    { JOINTMOD_LOCAL: the rotation is in the joint's own frame }
    FModLocal: array of Boolean;
    FModCount: Integer;
    { mods were cleared: show the plain pose again }
    FModsCleared: Boolean;
    FCopyJoints: array of TD3CopyJoint;
    FAnim: TD3Md5Anim;
    FAnimTime: Single;
    { the torso channel: its joints, anim, time }
    FTorsoMask: array of Boolean;
    FTorsoAnimData: TD3Md5Anim;
    FTorsoTime: Single;
    FTorsoLoop: Boolean;
    FTorsoName: String;
    FTorsoPose: TD3JointArray;
    { idAnimBlend's cross-fade: the last sampled parent-relative pose
      (FHasLastLocal: up to date), and per channel the pose a switch blends
      from, for how long (seconds left of total) }
    FLastLocal: TD3JointPlaceArray;
    FHasLastLocal: Boolean;
    FBlendFrom, FTorsoBlendFrom: TD3JointPlaceArray;
    FBlendLeft, FBlendTotal, FTorsoBlendLeft, FTorsoBlendTotal: Single;
    FLoop: Boolean;
    { the playing anims' synced files ("<anim>#1", "#2": nil none) and
      their weights (idAnimBlend::SetSyncedAnimWeight; X the first file) }
    FAnimSync, FTorsoSync: array [1..2] of TD3Md5Anim;
    FSyncWeights: TVector3;
    FSyncPose, FSyncAccum: TD3JointArray;
    { the origin joint's position after the last Update (before
      LockOrigin), for LastOriginDelta }
    FPrevOrigin: TVector3;
    FHasPrevOrigin: Boolean;
    FAnims: TStringList;
    { shadow casting boxes, one per joint, for meshes too big to cast }
    FHullJoints: array of Integer;
    FHullTransforms: array of TMatrixTransformNode;
    FUseHulls: Boolean;
    { the skin set, and each MeshShapes' material before the skin }
    FSkinName: String;
    FMeshShaders: array of String;
    { the material each MeshShapes' appearance shows (a skin to an invisible
      material only hides the shape, keeping its appearance) }
    FAppearanceMaterials: array of String;
    { a mesh's other stages (overlays sharing its geometry, each under its
      stage's "if" condition) and the material they are of: hidden while a
      skin draws the mesh with another material }
    FMeshExtras: array of array of TShapeNode;
    FLastHitJoint: Integer;
    FMeshExtrasMaterial: array of String;
    procedure SetMeshExtrasShown(const Shape: Integer; const Value: Boolean);
  public
    { Shows MeshShapes[Shape] with App (a GUI surface's live GUI). }
    procedure SetGuiAppearance(const Shape: Integer; const App: TAppearanceNode);
  private
    procedure StartBlend(var From: TD3JointPlaceArray; var Left, Total: Single; const Seconds: Single);
    procedure ApplyBlend(const From: TD3JointPlaceArray; const Left, Total: Single; const Torso: Boolean);
    procedure SetShown(const Value: Boolean);
    procedure SetSyncWeights(const Value: TVector3);
    procedure LoadSynced(const Resolved: String; var Sync: array of TD3Md5Anim);
    procedure LocalSyncedPose(const A: TD3Md5Anim; const Sync: array of TD3Md5Anim;
      const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
    function SyncActive(const Sync: array of TD3Md5Anim): Boolean;
    { the animation's joints at the current times into FPose (with
      LockOrigin) }
    procedure SamplePose;
    { a stale pose sampled, finished (FFinalPose) }
    procedure EnsurePose;
    procedure ApplyPose;
    function PoseUnchanged: Boolean;
    procedure UpdateNormalsAndTangents(const I: Integer);
    procedure FinishPose;
    procedure LockPoseOrigin;
    procedure FireFrameCommands(const FromTime, ToTime: Single);
    procedure FireTorsoFrameCommands(const FromTime, ToTime: Single);
  private
    { the playing anim's lines of FrameCommands (their frames and
      commands), found once per anim: the list has every anim's }
    FCmdAnim: String;
    FCmdList: Pointer;
    FCmdListCount: Integer;
    FCmdFrames: array of Integer;
    FCmdTexts: array of String;
  public
    procedure BuildShadowHulls(const Root: TX3DRootNode);
    procedure FreeReplacedAppearances;
  public
    { The animation stands still (SetFrame). }
    Paused: Boolean;
    { The model decl's frame commands (not owned; "animname=frame command"). }
    FrameCommands: TStrings;
    { Called for each frame command the playing animation passes. }
    OnFrameCommand: TD3FrameCommandEvent;
    { While OnFrameCommand runs: how long ago (in the anim's time) the
      command's frame came, so a long frame's commands can count from
      their own moment (a fade one starts, Doom 3 fires them each tic). }
    FrameCommandLate: Single;
    { The anim playing (its name in the decl, e.g. "idle2"). }
    PlayingAnim: String;
    { The entity's shader parameters (_color, shaderParmN; scripts'
      setShaderParm), which the meshes' stage expressions read: parm4 is
      the time offset of fades and transformations (the zombie head's
      1-death_fade[(time + parm4) * .5]). Owned. }
    Parms: TD3EntityParms;
    { The meshes shrink towards their joints (1: as modelled, 0: nothing),
      Doom 3's SHADERPARM_MD5_SKINSCALE for gibbed bodies. }
    SkinScale: Single;
    { A ragdoll owns the pose: animations still run (their time, frame
      commands, AnimFinished) but don't change it, nor do joint mods. }
    PoseLocked: Boolean;
    { The meshes' shapes and their materials (after the skin) }
    MeshShapes: array of TShapeNode;
    MeshMaterials: array of String;
    { The mesh (FModel.Meshes index) of each MeshShapes' shape: meshes of
      invisible materials have no shape }
    MeshShapeMesh: array of Integer;
    { Keep the skeleton's origin joint where the animation starts in X / Y
      (Doom 3 coordinates): the game moves the entity instead, like idAI
      moving by the animation's delta. }
    LockOrigin: Boolean;
    { How far the origin joint moved in X / Y (Doom 3 model space) during
      the last Update: what an entity moved by its animation moves
      (idAnimator::GetDelta). }
    LastOriginDelta: TVector3;
    { The decl's anim for a name: itself, or one of name1, name2... at
      random (idDeclModelDef::GetAnim). '' if none. }
    function ResolveAnim(const AName: String): String;
    { Seconds of an anim (0 if there's no such anim). }
    function AnimDurationOf(const AName: String): Single;
    { The corners of a mesh's triangles as the pose has them (the scene's
      coordinates; False: the mesh has no shape). }
    function MeshCorners(const MeshIndex: Integer; var Corners: TD3Vector3Array): Boolean;
    { How far an anim's origin joint moves from its first to its last frame
      (Doom 3 model space; zero if there's no such anim):
      idAnimator::TotalMovementDelta. }
    function AnimMovementDelta(const AName: String): TVector3;
    { Anims: anim name -> md5anim path (from a model decl). }
    { Xray: a copy for the x-ray view (TDoom3Map.BuildXrayCopies): unlit
      appearances (XrayModelAppearance), no shadows. }
    constructor Create(const AModel: TD3Md5Model; const AAnims: TStrings;
      const SkinName: String = ''; const Xray: Boolean = False);
    destructor Destroy; override;
    { Start an animation by name (from the model decl) or path. False when
      it doesn't exist. }
    { BlendSeconds: cross-fade from the pose it had over that long (Doom 3's
      blend frames, 24 a second; idAnimBlend::PlayAnim). }
    function PlayAnim(const AnimName: String; const Loop: Boolean = True;
      const BlendSeconds: Single = 0; const StartTime: Single = 0): Boolean;
    { idRenderModelOverlay::CreateOverlay: a decal material over the mesh
      triangles in a Size wide box around Center facing Normal (the scene's
      coordinates, the current pose); it moves with the mesh. The number of
      triangles it covers (0: none). }
    function AddOverlay(const MaterialName: String; const Center, Normal: TVector3; const Size: Single): Integer;
    { The material (after the skin) of the shown mesh triangle a ray from
      Origin along Dir (the scene's coordinates, the current pose) hits
      first, within MaxDist: Doom 3's combat model is the rendered mesh,
      and a hit's material picks its effects. False when it hits none. }
    function MaterialHit(const Origin, Dir: TVector3; const MaxDist: Single;
      out MaterialName: String; out HitPoint: TVector3): Boolean;
    { The joint of the triangle MaterialHit found last (-1 none): the one
      weighing most on its first vertex, idMD5Mesh::NearestJoint (Doom 3's
      trace of the combat model gives it as the hit's location) }
    function LastHitJoint: Integer;
    function OverlayCount: Integer;
    procedure ClearOverlays;
    { idAnimator's torso channel: the joints of Spec (a model decl's
      "channel torso" list: names, *name with its children, - to leave
      out) play their own anim over the body's; '' clears the channel. }
    procedure SetTorsoChannel(const Spec: String);
    { An anim on the torso channel ('' stops it: the body's anim plays
      there again, cross-faded over BlendSeconds), from StartTime into it.
      False if there's no such anim or channel. Its frame commands fire
      like the body's (idAnimator plays each channel's). }
    function PlayTorsoAnim(const AnimName: String; const Loop: Boolean = True;
      const BlendSeconds: Single = 0; const StartTime: Single = 0): Boolean;
    property TorsoTime: Single read FTorsoTime;
    { seconds of a cross-fade left on the body's channel (tests) }
    function BlendLeft: Single;
    function TorsoAnimFinished: Boolean;
    property TorsoAnim: String read FTorsoName;
    { The weights of an anim's synced files (the decl lists several:
      "<name>#1", "#2"): X the first, Y the second, Z the third. Default
      (1, 0, 0), only the first, like Doom 3; the player sets (down,
      forward, up) from the view's pitch (idPlayer::AdjustBodyAngles). }
    property SyncWeights: TVector3 read FSyncWeights write SetSyncWeights;
    function HasTorsoChannel: Boolean;
    function HasAnim(const AnimName: String): Boolean;
    function TriangleCount: Integer;
    { Change the skin (idEntity::SetSkin, renderEntity.customSkin): the
      meshes' materials remapped by it ('' or an unknown skin: none).
      Meshes the first skin made invisible stay away. }
    procedure SetSkin(const SkinName: String);
    property SkinName: String read FSkinName;
    { Joints casting shadows with a box (0 when the mesh itself casts). }
    function ShadowHullCount: Integer;
    function AnimFinished: Boolean;
    { Seconds into the playing animation. }
    property AnimTime: Single read FAnimTime;
    procedure Update(const SecondsPassed: Single);
    { The anims' clocks go on without a new pose or frame commands: a
      dormant model (idAnimator's anims are played from their start time,
      so a monster woken later is where its cycle would have been) }
    procedure SkipTime(const SecondsPassed: Single);
    { Show a pose of the model's joints (model space), holding it (a
      ragdoll's): the animation stops. }
    procedure SetPose(const APose: TD3JointArray);
    { The model's bind pose (the md5mesh's joints, model space). }
    function BindPose: TD3JointArray;
    { Show one frame (1 = the first) of an animation, holding it
      (idAnimator::SetFrame). False if there's no such animation. }
    function SetFrame(const AnimName: String; const Frame: Integer): Boolean;
    { Seconds of the playing animation (0 if none). }
    function AnimLength: Single;
    { Horizontal speed (units per second) of the playing animation's origin
      joint, from its first to its last frame (walk / run cycles). }
    function AnimSpeed: Single;
    { Where to attach a model (a head) to a joint, in the scene's
      coordinates (CGE): at the joint, turned by the joint's rotation since
      the bind pose (an attachment is upright when the body is in its bind
      pose). False if there's no such joint. }
    function JointTransform(const JointName: String; out M: TMatrix4): Boolean;
    { Where a joint is now, in the scene's coordinates (CGE). }
    function JointPosition(const JointName: String; out P: TVector3): Boolean;
    { Turn a joint and everything under it by Q (Doom 3 model space, about
      the joint) after the animation, like idAnimator::SetJointAxis with
      JOINTMOD_WORLD (heads looking at something). Shown at the next
      Update. }
    procedure SetJointMod(const Joint: Integer; const Q: TQuaternion; const Local: Boolean = False);
    procedure ClearJointMods;
    { Each Update, joint ToName (of this model) takes the local rotation of
      Source's joint FromName (copy_joint: a head following the body's
      neck). False if a joint is missing. }
    function AddCopyJoint(const Source: TD3Md5Instance; const FromName, ToName: String): Boolean;
    { The shown pose (with joint mods and copied joints). }
    function Pose: TD3JointArray;
    { Whether it can be seen (the map's portal visibility): only then are
      its meshes skinned (the slow part); its animation, frame commands and
      joints go on anyway. True at first. }
    property Shown: Boolean read FShown write SetShown;
    property Scene: TCastleScene read FScene;
    property Model: TD3Md5Model read FModel;
  end;

type
  TD3IndexArray = array of Int32;

{ Rotate a Doom 3 vector by an md5 joint orientation. }
function QuatRotate(const Q: TQuaternion; const V: TVector3): TVector3;
{ Doom 3 quaternion from its stored x y z (md5 files). }
function QuatFromXYZ(const V: TVector3): TQuaternion;
{ Normalized linear interpolation along the shortest arc. }
function QuatNlerp(const A, B: TQuaternion; const T: Single): TQuaternion;
{ The rotation of Doom 3 angles (degrees; pitch down, yaw left, roll) like
  idAngles::ToMat3: roll, then pitch about Y, then yaw about Z. }
function QuatFromAngles(const Pitch, Yaw, Roll: Single): TQuaternion;
function QuatMultiply(const A, B: TQuaternion): TQuaternion;
function QuatConjugate(const Q: TQuaternion): TQuaternion;
function QuatNormalize(const Q: TQuaternion): TQuaternion;

{ The transformation of a joint's space, in CGE coordinates. }
function JointMatrix(const Joint: TD3Joint): TMatrix4;
{ The 12 triangles of a box from its 8 corners (index bits: x, y, z),
  counter-clockwise seen from outside. }
function BoxTriangles(const Corners: array of TVector3): TD3IndexArray;

var
  Md5Cache: TD3Md5Cache;
  { md5 models with more triangles cast shadow volumes from a box per joint
    instead of their mesh, unless their meshes are closed and
    ClosedMeshesCastShadows (console r_md5ShadowTris) }
  MaxShadowCastingTriangles: Integer = 1500;
  { Closed md5 meshes cast shadow volumes with their own triangles,
    whatever their size (console r_md5ShadowClosed). Animated casters are
    cheap since CGE moves the same triangles when only the coordinates
    change (mariuz/castle-engine#4); meshes that aren't closed don't cast
    at all in CGE, so the joint boxes stay for them. }
  ClosedMeshesCastShadows: Boolean = True;
  { Size of the joint boxes relative to the box of the joint's vertexes:
    smaller than the mesh, so they stay inside it. }
  ShadowHullScale: Single = 0.6;
  { Meshes that aren't closed cast Doom 3's way from each pose's triangles
    (TD3Scene.OpenMeshesCast, PoseStamp) instead of joint boxes: 1, 0 the
    joint boxes, -1 as env CD3_MD5_OPEN_CASTERS says }
  D3Md5OpenCasters: Integer = -1;
  { a mesh's material is drawn with all its stages, each under its "if"
    condition, like static models (env CD3_MD5_STAGES=0: only the first,
    always) }
  Md5Stages: Boolean = True;

implementation

uses
  Math,
  CastleLog, CastleUtils,
  Doom3Files, Doom3Bfg, Doom3Decls, Doom3MapFile, Doom3LightEffects,
  Doom3Collision;

function Md5OpenCasters: Boolean;
begin
  if D3Md5OpenCasters < 0 then
    D3Md5OpenCasters := Ord(GetEnvironmentVariable('CD3_MD5_OPEN_CASTERS') <> '0');
  Result := D3Md5OpenCasters = 1;
end;

{ Doom 3 stores unit quaternions as x y z, w = -sqrt(1 - x2 - y2 - z2). }
function QuatFromXYZ(const V: TVector3): TQuaternion;
var
  T: Single;
begin
  Result.Data.Vector := V;
  T := 1 - V.X * V.X - V.Y * V.Y - V.Z * V.Z;
  if T < 0 then
    Result.Data.Real := 0
  else
    Result.Data.Real := -Sqrt(T);
end;

{ q * v * q^-1 for a unit quaternion }
function QuatRotate(const Q: TQuaternion; const V: TVector3): TVector3;
var
  U, T: TVector3;
begin
  U := Q.Data.Vector;
  T := TVector3.CrossProduct(U, V) * 2;
  Result := V + T * Q.Data.Real + TVector3.CrossProduct(U, T);
end;

function QuatMultiply(const A, B: TQuaternion): TQuaternion;
begin
  Result.Data.Real := A.Data.Real * B.Data.Real - TVector3.DotProduct(A.Data.Vector, B.Data.Vector);
  Result.Data.Vector := B.Data.Vector * A.Data.Real + A.Data.Vector * B.Data.Real +
    TVector3.CrossProduct(A.Data.Vector, B.Data.Vector);
end;

function QuatConjugate(const Q: TQuaternion): TQuaternion;
begin
  Result.Data.Real := Q.Data.Real;
  Result.Data.Vector := -Q.Data.Vector;
end;

function QuatFromAngles(const Pitch, Yaw, Roll: Single): TQuaternion;

  function AxisQuat(const Axis: TVector3; const Degrees: Single): TQuaternion;
  begin
    Result.Data.Real := Cos(DegToRad(Degrees) / 2);
    Result.Data.Vector := Axis * Sin(DegToRad(Degrees) / 2);
  end;

begin
  Result := QuatMultiply(AxisQuat(Vector3(0, 0, 1), Yaw),
    QuatMultiply(AxisQuat(Vector3(0, 1, 0), Pitch), AxisQuat(Vector3(1, 0, 0), Roll)));
end;

function QuatNormalize(const Q: TQuaternion): TQuaternion;
var
  L: Single;
begin
  L := Sqrt(Sqr(Q.Data.Real) + Q.Data.Vector.LengthSqr);
  if L < 1e-8 then
    Exit(Q);
  Result.Data.Real := Q.Data.Real / L;
  Result.Data.Vector := Q.Data.Vector / L;
end;

function QuatNlerp(const A, B: TQuaternion; const T: Single): TQuaternion;
var
  BB: TQuaternion;
begin
  BB := B;
  if A.Data.Real * B.Data.Real + TVector3.DotProduct(A.Data.Vector, B.Data.Vector) < 0 then
  begin
    BB.Data.Real := -B.Data.Real;
    BB.Data.Vector := -B.Data.Vector;
  end;
  Result.Data.Real := A.Data.Real + (BB.Data.Real - A.Data.Real) * T;
  Result.Data.Vector := A.Data.Vector + (BB.Data.Vector - A.Data.Vector) * T;
  Result := QuatNormalize(Result);
end;

{ TD3Md5Model }

constructor TD3Md5Model.Create;
begin
  inherited Create;
  Meshes := specialize TObjectList<TD3Md5Mesh>.Create(True);
end;

destructor TD3Md5Model.Destroy;
begin
  Meshes.Free;
  inherited Destroy;
end;

function TD3Md5Model.LoadFromText(const Text: String): Boolean;
var
  Lexer: TDoom3Lexer;
  Tok: String;
  NumJoints, I, N: Integer;
  V: TVector3;
  Mesh: TD3Md5Mesh;
begin
  Result := False;
  Lexer := TDoom3Lexer.Create(Text);
  try
    NumJoints := 0;
    while Lexer.Next(Tok) do
    begin
      if SameText(Tok, 'MD5Version') then
      begin
        if Lexer.ReadInt <> 10 then
        begin
          WritelnWarning('Doom3Md5', 'Unsupported MD5 version in "%s"', [Name]);
          Exit;
        end;
      end else
      if SameText(Tok, 'commandline') then
        Lexer.NextStr
      else
      if SameText(Tok, 'numJoints') then
      begin
        NumJoints := Lexer.ReadInt;
        SetLength(Joints, NumJoints);
      end else
      if SameText(Tok, 'numMeshes') then
        Lexer.ReadInt
      else
      if SameText(Tok, 'joints') then
      begin
        Lexer.Expect('{');
        for I := 0 to NumJoints - 1 do
        begin
          Joints[I].Name := Lexer.NextStr;
          Joints[I].Parent := Lexer.ReadInt;
          Lexer.ReadVector(@Joints[I].Position.X, 3);
          Lexer.ReadVector(@V.X, 3);
          Joints[I].Orientation := QuatFromXYZ(V);
        end;
        Lexer.Expect('}');
      end else
      if SameText(Tok, 'mesh') then
      begin
        Lexer.Expect('{');
        Mesh := TD3Md5Mesh.Create;
        Meshes.Add(Mesh);
        while Lexer.Next(Tok) and (Tok <> '}') do
        begin
          if SameText(Tok, 'shader') then
            Mesh.Shader := Lexer.NextStr
          else
          if SameText(Tok, 'numverts') then
            SetLength(Mesh.Verts, Lexer.ReadInt)
          else
          if SameText(Tok, 'vert') then
          begin
            N := Lexer.ReadInt;
            Lexer.ReadVector(@Mesh.Verts[N].ST.X, 2);
            Mesh.Verts[N].StartWeight := Lexer.ReadInt;
            Mesh.Verts[N].WeightCount := Lexer.ReadInt;
          end else
          if SameText(Tok, 'numtris') then
            SetLength(Mesh.Tris, Lexer.ReadInt * 3)
          else
          if SameText(Tok, 'tri') then
          begin
            N := Lexer.ReadInt;
            Mesh.Tris[N * 3] := Lexer.ReadInt;
            Mesh.Tris[N * 3 + 1] := Lexer.ReadInt;
            Mesh.Tris[N * 3 + 2] := Lexer.ReadInt;
          end else
          if SameText(Tok, 'numweights') then
            SetLength(Mesh.Weights, Lexer.ReadInt)
          else
          if SameText(Tok, 'weight') then
          begin
            N := Lexer.ReadInt;
            Mesh.Weights[N].Joint := Lexer.ReadInt;
            Mesh.Weights[N].Bias := Lexer.ReadFloat;
            Lexer.ReadVector(@Mesh.Weights[N].Position.X, 3);
          end;
        end;
      end;
    end;
    Result := (Length(Joints) > 0) and (Meshes.Count > 0);
    for I := 0 to Meshes.Count - 1 do
      PrepareMesh(I);
  finally
    Lexer.Free;
  end;
end;

function TD3Md5Model.JointIndex(const AName: String): Integer;
var
  I: Integer;
begin
  for I := 0 to High(Joints) do
    if SameText(Joints[I].Name, AName) then
      Exit(I);
  Result := -1;
end;

{ Is the texture of the triangle mirrored? (Doom 3's triangles are
  clockwise, its texture coordinates go down.) }
function MirroredTriangle(const A, B, C: TVector2): Boolean;
begin
  Result := (B.X - A.X) * (C.Y - A.Y) - (C.X - A.X) * (B.Y - A.Y) < 0;
end;

procedure TD3Md5Model.SplitMirrored(const Mesh: TD3Md5Mesh);
var
  Used: array of Byte;
  Remap: array of Int32;
  I, K, Count: Integer;
  Mirrored: Boolean;

  function IsMirrored(const T: Integer): Boolean;
  begin
    Result := MirroredTriangle(Mesh.Verts[Mesh.Tris[T]].ST, Mesh.Verts[Mesh.Tris[T + 1]].ST,
      Mesh.Verts[Mesh.Tris[T + 2]].ST);
  end;

begin
  SetLength(Used, Length(Mesh.Verts));
  I := 0;
  while I + 2 <= High(Mesh.Tris) do
  begin
    Mirrored := IsMirrored(I);
    for K := 0 to 2 do
      Used[Mesh.Tris[I + K]] := Used[Mesh.Tris[I + K]] or (1 + Ord(Mirrored));
    Inc(I, 3);
  end;
  SetLength(Remap, Length(Mesh.Verts));
  Count := Length(Mesh.Verts);
  for I := 0 to High(Used) do
    if Used[I] = 3 then
    begin
      Remap[I] := Count;
      Inc(Count);
    end;
  if Count = Length(Mesh.Verts) then
    Exit;
  SetLength(Mesh.Verts, Count);
  for I := 0 to High(Used) do
    if Used[I] = 3 then
      Mesh.Verts[Remap[I]] := Mesh.Verts[I];
  I := 0;
  while I + 2 <= High(Mesh.Tris) do
  begin
    if IsMirrored(I) then
      for K := 0 to 2 do
        if Used[Mesh.Tris[I + K]] = 3 then
          Mesh.Tris[I + K] := Remap[Mesh.Tris[I + K]];
    Inc(I, 3);
  end;
end;

procedure TD3Md5Model.PrepareMesh(const MeshIndex: Integer);
const
  { the places' precision: the same weights give the same place }
  Grid = 1000;
var
  Mesh: TD3Md5Mesh;
  Positions: array of TVector3;
  Heads, Next: array of Int32;
  I, J, Size: Integer;
  H: QWord;

  function SamePlace(const A, B: TVector3): Boolean;
  begin
    Result := (Round(A.X * Grid) = Round(B.X * Grid)) and
      (Round(A.Y * Grid) = Round(B.Y * Grid)) and (Round(A.Z * Grid) = Round(B.Z * Grid));
  end;

begin
  Mesh := Meshes[MeshIndex];
  if Length(Mesh.Verts) = 0 then
    Exit;
  for I := 0 to High(Mesh.Tris) do
    if (Mesh.Tris[I] < 0) or (Mesh.Tris[I] > High(Mesh.Verts)) then
      Exit;
  { an eyeball's three islands are found by the vertexes they share }
  if (Decls = nil) or (Decls.Material(Mesh.Shader).Deform <> 'eyeball') then
    SplitMirrored(Mesh);
  SetLength(Positions, Length(Mesh.Verts));
  SkinMesh(MeshIndex, Joints, Positions);
  SetLength(Mesh.FirstAt, Length(Mesh.Verts));
  Size := 1;
  while Size < Length(Mesh.Verts) do
    Size := Size * 2;
  SetLength(Heads, Size);
  SetLength(Next, Length(Mesh.Verts));
  for I := 0 to High(Heads) do
    Heads[I] := -1;
  for I := 0 to High(Mesh.Verts) do
  begin
    {$push}{$Q-}{$R-}
    H := QWord(Round(Positions[I].X * Grid)) * 73856093 xor
      QWord(Round(Positions[I].Y * Grid)) * 19349663 xor
      QWord(Round(Positions[I].Z * Grid)) * 83492791;
    {$pop}
    H := H and QWord(Size - 1);
    J := Heads[H];
    while (J >= 0) and not SamePlace(Positions[J], Positions[I]) do
      J := Next[J];
    if J >= 0 then
      Mesh.FirstAt[I] := J
    else
    begin
      Mesh.FirstAt[I] := I;
      Next[I] := Heads[H];
      Heads[H] := I;
    end;
  end;
end;

function TD3Md5Model.MeshClosed(const MeshIndex: Integer): Boolean;
var
  Positions: array of TVector3;
begin
  if Length(FMeshClosed) <> Meshes.Count then
    SetLength(FMeshClosed, Meshes.Count);
  if FMeshClosed[MeshIndex] = 0 then
  begin
    SetLength(Positions, Length(Meshes[MeshIndex].Verts));
    SkinMesh(MeshIndex, Joints, Positions);
    if TrianglesClosed(Positions, Meshes[MeshIndex].Tris) then
      FMeshClosed[MeshIndex] := 1
    else
      FMeshClosed[MeshIndex] := 2;
  end;
  Result := FMeshClosed[MeshIndex] = 1;
end;

procedure TD3Md5Model.SkinMesh(const MeshIndex: Integer; const Pose: TD3JointArray;
  var Positions: array of TVector3);
var
  Mesh: TD3Md5Mesh;
  I, W: Integer;
  P: TVector3;
  Weight: TD3Md5Weight;
begin
  Mesh := Meshes[MeshIndex];
  for I := 0 to High(Mesh.Verts) do
  begin
    P := TVector3.Zero;
    for W := Mesh.Verts[I].StartWeight to Mesh.Verts[I].StartWeight + Mesh.Verts[I].WeightCount - 1 do
      if W <= High(Mesh.Weights) then
      begin
        Weight := Mesh.Weights[W];
        if Weight.Joint <= High(Pose) then
          P := P + (Pose[Weight.Joint].Position +
            QuatRotate(Pose[Weight.Joint].Orientation, Weight.Position)) * Weight.Bias;
      end;
    Positions[I] := D3ToCge(P);
  end;
end;

class procedure TD3Md5Model.PoseMatrices(const Pose: TD3JointArray; var Matrices: TD3JointMatrixArray);
var
  I: Integer;
  X, Y, Z, W: Single;
begin
  if Length(Matrices) <> Length(Pose) then
    SetLength(Matrices, Length(Pose));
  for I := 0 to High(Pose) do
  begin
    { the rotation matrix of a unit quaternion (QuatRotate's) }
    X := Pose[I].Orientation.Data.Vector.X;
    Y := Pose[I].Orientation.Data.Vector.Y;
    Z := Pose[I].Orientation.Data.Vector.Z;
    W := Pose[I].Orientation.Data.Real;
    Matrices[I].Rows[0] := Vector4(1 - 2 * (Y * Y + Z * Z), 2 * (X * Y - Z * W), 2 * (X * Z + Y * W), Pose[I].Position.X);
    Matrices[I].Rows[1] := Vector4(2 * (X * Y + Z * W), 1 - 2 * (X * X + Z * Z), 2 * (Y * Z - X * W), Pose[I].Position.Y);
    Matrices[I].Rows[2] := Vector4(2 * (X * Z - Y * W), 2 * (Y * Z + X * W), 1 - 2 * (X * X + Y * Y), Pose[I].Position.Z);
  end;
end;

procedure TD3Md5Model.SkinMeshTo(const MeshIndex: Integer; const Matrices: TD3JointMatrixArray; const Dest: PVector3;
  const Scale: Single);
var
  Mesh: TD3Md5Mesh;
  I, W, WEnd: Integer;
  PX, PY, PZ, B, WX, WY, WZ: Single;
  Weight: ^TD3Md5Weight;
  M: ^TD3JointMatrix;
  D: PVector3;
begin
  Mesh := Meshes[MeshIndex];
  D := Dest;
  for I := 0 to High(Mesh.Verts) do
  begin
    PX := 0;
    PY := 0;
    PZ := 0;
    WEnd := Min(Mesh.Verts[I].StartWeight + Mesh.Verts[I].WeightCount, Length(Mesh.Weights)) - 1;
    for W := Mesh.Verts[I].StartWeight to WEnd do
    begin
      Weight := @Mesh.Weights[W];
      if Weight^.Joint > High(Matrices) then
        Continue;
      M := @Matrices[Weight^.Joint];
      B := Weight^.Bias;
      WX := Weight^.Position.X * Scale;
      WY := Weight^.Position.Y * Scale;
      WZ := Weight^.Position.Z * Scale;
      PX := PX + (M^.Rows[0].X * WX + M^.Rows[0].Y * WY + M^.Rows[0].Z * WZ + M^.Rows[0].W) * B;
      PY := PY + (M^.Rows[1].X * WX + M^.Rows[1].Y * WY + M^.Rows[1].Z * WZ + M^.Rows[1].W) * B;
      PZ := PZ + (M^.Rows[2].X * WX + M^.Rows[2].Y * WY + M^.Rows[2].Z * WZ + M^.Rows[2].W) * B;
    end;
    { D3ToCge }
    D^ := Vector3(PX, PZ, -PY);
    Inc(D);
  end;
end;

{ TD3Md5Anim }

constructor TD3Md5Anim.Create;
begin
  inherited Create;
  FrameRate := 24;
end;

function TD3Md5Anim.LoadFromText(const Text: String): Boolean;
var
  Lexer: TDoom3Lexer;
  Tok: String;
  NumJoints, I, J: Integer;
  Bounds: array [0..5] of Single;
begin
  Lexer := TDoom3Lexer.Create(Text);
  try
    NumJoints := 0;
    while Lexer.Next(Tok) do
    begin
      if SameText(Tok, 'MD5Version') then
        Lexer.ReadInt
      else
      if SameText(Tok, 'commandline') then
        Lexer.NextStr
      else
      if SameText(Tok, 'numFrames') then
      begin
        NumFrames := Lexer.ReadInt;
        SetLength(Frames, NumFrames);
      end else
      if SameText(Tok, 'numJoints') then
      begin
        NumJoints := Lexer.ReadInt;
        SetLength(Hierarchy, NumJoints);
        SetLength(BaseFrame, NumJoints);
      end else
      if SameText(Tok, 'frameRate') then
        FrameRate := Max(1, Lexer.ReadInt)
      else
      if SameText(Tok, 'numAnimatedComponents') then
        NumAnimatedComponents := Lexer.ReadInt
      else
      if SameText(Tok, 'hierarchy') then
      begin
        Lexer.Expect('{');
        for I := 0 to NumJoints - 1 do
        begin
          Hierarchy[I].Name := Lexer.NextStr;
          Hierarchy[I].Parent := Lexer.ReadInt;
          Hierarchy[I].Flags := Lexer.ReadInt;
          Hierarchy[I].StartIndex := Lexer.ReadInt;
        end;
        Lexer.Expect('}');
      end else
      if SameText(Tok, 'bounds') then
      begin
        Lexer.Expect('{');
        for I := 0 to NumFrames - 1 do
        begin
          Lexer.ReadVector(@Bounds[0], 3);
          Lexer.ReadVector(@Bounds[3], 3);
        end;
        Lexer.Expect('}');
      end else
      if SameText(Tok, 'baseframe') then
      begin
        Lexer.Expect('{');
        for I := 0 to NumJoints - 1 do
        begin
          Lexer.ReadVector(@BaseFrame[I].Position.X, 3);
          Lexer.ReadVector(@BaseFrame[I].Orientation.X, 3);
        end;
        Lexer.Expect('}');
      end else
      if SameText(Tok, 'frame') then
      begin
        I := Lexer.ReadInt;
        Lexer.Expect('{');
        if (I >= 0) and (I < NumFrames) then
        begin
          SetLength(Frames[I], NumAnimatedComponents);
          for J := 0 to NumAnimatedComponents - 1 do
            Frames[I][J] := Lexer.ReadFloat;
        end;
        Lexer.Expect('}');
      end;
    end;
    Result := (NumFrames > 0) and (NumJoints > 0);
  finally
    Lexer.Free;
  end;
end;

function TD3Md5Anim.Duration: Single;
begin
  Result := NumFrames / FrameRate;
end;

procedure TD3Md5Anim.FramePose(const Frame: Integer; var Pose: TD3JointArray);
var
  I, K, F: Integer;
  P, O: TVector3;
  Comp: array of Single;
begin
  if Length(Pose) <> Length(Hierarchy) then
    SetLength(Pose, Length(Hierarchy));
  F := Frame;
  if F >= NumFrames then
    F := NumFrames - 1;
  if F < 0 then
    F := 0;
  Comp := Frames[F];
  for I := 0 to High(Hierarchy) do
  begin
    P := BaseFrame[I].Position;
    O := BaseFrame[I].Orientation;
    K := Hierarchy[I].StartIndex;
    if (Hierarchy[I].Flags and 1) <> 0 then begin P.X := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 2) <> 0 then begin P.Y := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 4) <> 0 then begin P.Z := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 8) <> 0 then begin O.X := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 16) <> 0 then begin O.Y := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 32) <> 0 then begin O.Z := Comp[K]; end;
    { the same string already (a pose kept between frames): no reference
      counting for every joint of every frame }
    if Pointer(Pose[I].Name) <> Pointer(Hierarchy[I].Name) then
      Pose[I].Name := Hierarchy[I].Name;
    Pose[I].Parent := Hierarchy[I].Parent;
    Pose[I].Orientation := QuatFromXYZ(O);
    if Hierarchy[I].Parent >= 0 then
    begin
      { parents come first in the hierarchy }
      Pose[I].Position := Pose[Hierarchy[I].Parent].Position +
        QuatRotate(Pose[Hierarchy[I].Parent].Orientation, P);
      Pose[I].Orientation := QuatNormalize(
        QuatMultiply(Pose[Hierarchy[I].Parent].Orientation, Pose[I].Orientation));
    end else
      Pose[I].Position := P;
  end;
end;

function TD3Md5Anim.RootPosition(const Frame: Integer): TVector3;
var
  K, F: Integer;
begin
  if Length(Hierarchy) = 0 then
    Exit(TVector3.Zero);
  F := EnsureRange(Frame, 0, NumFrames - 1);
  Result := BaseFrame[0].Position;
  K := Hierarchy[0].StartIndex;
  if (Hierarchy[0].Flags and 1) <> 0 then begin Result.X := Frames[F][K]; Inc(K); end;
  if (Hierarchy[0].Flags and 2) <> 0 then begin Result.Y := Frames[F][K]; Inc(K); end;
  if (Hierarchy[0].Flags and 4) <> 0 then Result.Z := Frames[F][K];
end;

function TD3Md5Anim.RootAt(const Time: Single; const Loop: Boolean): TVector3;
var
  FrameF, T: Single;
  F0, F1: Integer;
begin
  if NumFrames <= 0 then
    Exit(RootPosition(0));
  FrameF := Time * FrameRate;
  if Loop and (NumFrames > 1) then
    FrameF := FrameF - Floor(FrameF / NumFrames) * NumFrames
  else
    FrameF := Min(FrameF, NumFrames - 1);
  F0 := Trunc(FrameF);
  T := FrameF - F0;
  F1 := F0 + 1;
  if F1 >= NumFrames then
  begin
    if Loop then
      F1 := 0
    else
      F1 := NumFrames - 1;
  end;
  Result := RootPosition(F0);
  if (T >= 0.001) and (F1 <> F0) then
    Result := Lerp(T, Result, RootPosition(F1));
end;

procedure TD3Md5Anim.LocalFramePose(const Frame: Integer; var Pose: TD3JointArray);
var
  I, K, F: Integer;
  P, O: TVector3;
  Comp: array of Single;
begin
  if Length(Pose) <> Length(Hierarchy) then
    SetLength(Pose, Length(Hierarchy));
  F := EnsureRange(Frame, 0, NumFrames - 1);
  Comp := Frames[F];
  for I := 0 to High(Hierarchy) do
  begin
    P := BaseFrame[I].Position;
    O := BaseFrame[I].Orientation;
    K := Hierarchy[I].StartIndex;
    if (Hierarchy[I].Flags and 1) <> 0 then begin P.X := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 2) <> 0 then begin P.Y := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 4) <> 0 then begin P.Z := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 8) <> 0 then begin O.X := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 16) <> 0 then begin O.Y := Comp[K]; Inc(K); end;
    if (Hierarchy[I].Flags and 32) <> 0 then begin O.Z := Comp[K]; end;
    { the same string already (a pose kept between frames): no reference
      counting for every joint of every frame }
    if Pointer(Pose[I].Name) <> Pointer(Hierarchy[I].Name) then
      Pose[I].Name := Hierarchy[I].Name;
    Pose[I].Parent := Hierarchy[I].Parent;
    Pose[I].Position := P;
    Pose[I].Orientation := QuatFromXYZ(O);
  end;
end;

procedure TD3Md5Anim.LocalPoseAt(const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
var
  FrameF, T: Single;
  F0, F1, I: Integer;
begin
  FrameF := Time * FrameRate;
  if Loop and (NumFrames > 1) then
    FrameF := FrameF - Floor(FrameF / NumFrames) * NumFrames
  else
    FrameF := Min(FrameF, NumFrames - 1);
  F0 := Trunc(FrameF);
  T := FrameF - F0;
  F1 := F0 + 1;
  if F1 >= NumFrames then
  begin
    if Loop then
      F1 := 0
    else
      F1 := NumFrames - 1;
  end;
  LocalFramePose(F0, Pose);
  if (T < 0.001) or (F1 = F0) then
    Exit;
  LocalFramePose(F1, ScratchPose);
  for I := 0 to High(Pose) do
  begin
    Pose[I].Position := Lerp(T, Pose[I].Position, ScratchPose[I].Position);
    Pose[I].Orientation := QuatNlerp(Pose[I].Orientation, ScratchPose[I].Orientation, T);
  end;
end;

{ Parent-relative joints to model space (parents come first). }
procedure ComposePose(var Pose: TD3JointArray);
var
  I, P: Integer;
begin
  for I := 0 to High(Pose) do
  begin
    P := Pose[I].Parent;
    if (P >= 0) and (P < I) then
    begin
      Pose[I].Position := Pose[P].Position + QuatRotate(Pose[P].Orientation, Pose[I].Position);
      Pose[I].Orientation := QuatNormalize(QuatMultiply(Pose[P].Orientation, Pose[I].Orientation));
    end;
  end;
end;

var
  { env CD3_MD5_COMPOSED_LERP=1: PoseAt interpolates the composed joints
    of the two frames (before 2026-11-19); -1 until read }
  ComposedLerp: Integer = -1;
  { env CD3_LAZY_POSES=0: hidden models sample all their joints every
    frame (before 2026-11-19); -1 until read }
  LazyPoses: Integer = -1;
  { env CD3_ANIM_BLEND=0: no cross-fades; -1 until read }
  AnimBlendOn: Integer = -1;

procedure TD3Md5Anim.PoseAt(const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
var
  FrameF, T: Single;
  F0, F1, I: Integer;
begin
  { like idAnimBlend: the parent-relative joints interpolated, then
    composed once (composing both frames first was a third more work,
    5% of the CPU in delta2b) }
  if ComposedLerp < 0 then
    ComposedLerp := Ord(GetEnvironmentVariable('CD3_MD5_COMPOSED_LERP') = '1');
  if ComposedLerp = 0 then
  begin
    LocalPoseAt(Time, Loop, Pose);
    ComposePose(Pose);
    Exit;
  end;
  FrameF := Time * FrameRate;
  if Loop and (NumFrames > 1) then
    FrameF := FrameF - Floor(FrameF / NumFrames) * NumFrames
  else
    FrameF := Min(FrameF, NumFrames - 1);
  F0 := Trunc(FrameF);
  T := FrameF - F0;
  F1 := F0 + 1;
  if F1 >= NumFrames then
  begin
    if Loop then
      F1 := 0
    else
      F1 := NumFrames - 1;
  end;
  FramePose(F0, Pose);
  if (T < 0.001) or (F1 = F0) then
    Exit;
  FramePose(F1, ScratchPose);
  for I := 0 to High(Pose) do
  begin
    Pose[I].Position := Lerp(T, Pose[I].Position, ScratchPose[I].Position);
    Pose[I].Orientation := QuatNlerp(Pose[I].Orientation, ScratchPose[I].Orientation, T);
  end;
end;

{ TD3Md5Cache }

constructor TD3Md5Cache.Create;
begin
  inherited Create;
  FModels := specialize TObjectDictionary<String, TD3Md5Model>.Create([doOwnsValues]);
  FAnims := specialize TObjectDictionary<String, TD3Md5Anim>.Create([doOwnsValues]);
end;

destructor TD3Md5Cache.Destroy;
begin
  FModels.Free;
  FAnims.Free;
  inherited Destroy;
end;

procedure TD3Md5Cache.Clear;
begin
  FModels.Clear;
  FAnims.Clear;
end;

{ A .bmd5mesh: a render model (the bind pose's surfaces; not used), then
  the joints (name, parent), their bind pose relative to the parent
  (quaternion x y z w in Doom 3's convention, the opposite rotation sense
  of ours, and position), the inverse bind matrices and the meshes: the
  vertexes in the bind pose with up to four joints (color) and weights
  (color2), which become md5 weights: positions relative to their joint. }
function TD3Md5Model.LoadFromBinary(const Stream: TStream): Boolean;
var
  R: TBfgReader;
  Brm: TBfgModel;
  Mesh: TD3Md5Mesh;
  V: TBfgVertex;
  Local: TQuaternion;
  T: TVector3;
  N, I, J, K, NumOutputVerts, NumIndexes, NumMirrored, NumDup, NumSil, Sum, Joint, NumWeights: Integer;
begin
  Result := False;
  R := TBfgReader.Create(Stream, False);
  try
    try
      if not BfgReadModel(R, Brm) then
        Exit;
      if R.BigUInt <> BfgMd5MeshMagic then
        Exit;
      N := R.BigInt;
      SetLength(Joints, N);
      for I := 0 to N - 1 do
      begin
        Joints[I].Name := R.Str;
        Joints[I].Parent := R.BigInt;
      end;
      N := R.BigInt;
      for I := 0 to N - 1 do
      begin
        Local.Data.Vector.X := R.BigFloat;
        Local.Data.Vector.Y := R.BigFloat;
        Local.Data.Vector.Z := R.BigFloat;
        Local.Data.Real := -R.BigFloat;
        T := R.LittleVec3;
        if I > High(Joints) then
          Continue;
        if (Joints[I].Parent >= 0) and (Joints[I].Parent < I) then
        begin
          Joints[I].Position := Joints[Joints[I].Parent].Position +
            QuatRotate(Joints[Joints[I].Parent].Orientation, T);
          Joints[I].Orientation := QuatNormalize(QuatMultiply(Joints[Joints[I].Parent].Orientation, Local));
        end else
        begin
          Joints[I].Position := T;
          Joints[I].Orientation := QuatNormalize(Local);
        end;
      end;
      N := R.BigInt;
      R.Skip(48 * PtrInt(N)); { the inverse bind matrices }
      N := R.BigInt;
      for I := 0 to N - 1 do
      begin
        Mesh := TD3Md5Mesh.Create;
        Meshes.Add(Mesh);
        Mesh.Shader := R.Str;
        R.BigInt; { numVerts }
        R.BigInt; { numTris }
        R.Skip(R.BigInt); { the joints the mesh uses }
        R.BigFloat; { maxJointVertDist }
        R.BigInt; { numSourceVerts }
        NumOutputVerts := R.BigInt;
        NumIndexes := R.BigInt;
        NumMirrored := R.BigInt;
        NumDup := R.BigInt;
        NumSil := R.BigInt;
        SetLength(Mesh.Verts, NumOutputVerts);
        SetLength(Mesh.Weights, NumOutputVerts * 4);
        NumWeights := 0;
        for J := 0 to NumOutputVerts - 1 do
        begin
          BfgReadDrawVertBig(R, V);
          Mesh.Verts[J].ST := V.ST;
          Mesh.Verts[J].StartWeight := NumWeights;
          Sum := 0;
          for K := 0 to 3 do
            Inc(Sum, V.Color2[K]);
          if Sum = 0 then
          begin
            V.Color2[0] := 255;
            Sum := 255;
          end;
          for K := 0 to 3 do
            if V.Color2[K] > 0 then
            begin
              Joint := V.Color[K];
              if Joint > High(Joints) then
                Joint := 0;
              Mesh.Weights[NumWeights].Joint := Joint;
              Mesh.Weights[NumWeights].Bias := V.Color2[K] / Sum;
              Mesh.Weights[NumWeights].Position :=
                QuatRotate(QuatConjugate(Joints[Joint].Orientation), V.Position - Joints[Joint].Position);
              Inc(NumWeights);
            end;
          Mesh.Verts[J].WeightCount := NumWeights - Mesh.Verts[J].StartWeight;
        end;
        SetLength(Mesh.Weights, NumWeights);
        SetLength(Mesh.Tris, NumIndexes);
        for J := 0 to NumIndexes - 1 do
          Mesh.Tris[J] := R.BigWord;
        if NumIndexes > 0 then
          R.Skip(2 * PtrInt(NumIndexes)); { silIndexes }
        R.Skip(4 * PtrInt(NumMirrored) + 8 * PtrInt(NumDup) + 8 * PtrInt(NumSil));
        R.BigInt; { surfaceNum }
      end;
      Result := (Length(Joints) > 0) and (Meshes.Count > 0);
      for I := 0 to Meshes.Count - 1 do
        PrepareMesh(I);
    except
      on E: Exception do
        WritelnWarning('Doom3Md5', 'Cannot read the .bmd5mesh of "%s": %s', [Name, E.Message]);
    end;
  finally
    R.Free;
  end;
end;

{ A .bmd5anim: like the text file's sections, the frames' components in
  one array. }
function TD3Md5Anim.LoadFromBinary(const Stream: TStream): Boolean;
var
  R: TBfgReader;
  N, I, J, NumJoints: Integer;
  W: Single;
begin
  Result := False;
  R := TBfgReader.Create(Stream, False);
  try
    try
      if R.BigUInt <> BfgMd5AnimMagic then
        Exit;
      R.BigInt64; { time }
      NumFrames := R.BigInt;
      FrameRate := R.BigInt;
      R.BigInt; { animLength }
      NumJoints := R.BigInt;
      NumAnimatedComponents := R.BigInt;
      N := R.BigInt;
      R.Skip(24 * PtrInt(N)); { bounds }
      N := R.BigInt;
      SetLength(Hierarchy, N);
      for I := 0 to N - 1 do
      begin
        Hierarchy[I].Name := R.Str;
        Hierarchy[I].Parent := R.BigInt;
        Hierarchy[I].Flags := R.BigInt;
        Hierarchy[I].StartIndex := R.BigInt;
      end;
      N := R.BigInt;
      SetLength(BaseFrame, N);
      for I := 0 to N - 1 do
      begin
        BaseFrame[I].Orientation.X := R.BigFloat;
        BaseFrame[I].Orientation.Y := R.BigFloat;
        BaseFrame[I].Orientation.Z := R.BigFloat;
        W := R.BigFloat;
        { stored with w >= 0 like the text file's implied w }
        if W < 0 then
          BaseFrame[I].Orientation := -BaseFrame[I].Orientation;
        BaseFrame[I].Position := R.LittleVec3;
      end;
      N := R.BigInt;
      SetLength(Frames, NumFrames);
      for I := 0 to NumFrames - 1 do
      begin
        SetLength(Frames[I], NumAnimatedComponents);
        for J := 0 to NumAnimatedComponents - 1 do
          if I * NumAnimatedComponents + J < N then
            Frames[I][J] := R.LittleFloat;
      end;
      Result := (NumFrames > 0) and (NumJoints > 0) and (Length(Hierarchy) = NumJoints) and
        (Length(BaseFrame) = NumJoints);
    except
      on E: Exception do
        WritelnWarning('Doom3Md5', 'Cannot read the .bmd5anim of "%s": %s', [Name, E.Message]);
    end;
  finally
    R.Free;
  end;
end;

function TD3Md5Cache.Model(const Path: String): TD3Md5Model;
var
  Key, Text: String;
  Stream: TStream;
begin
  Key := NormalizeD3Path(Path);
  if FModels.TryGetValue(Key, Result) then
    Exit;
  Result := nil;
  Text := D3Fs.ReadText(Key);
  Stream := nil;
  if Text = '' then
    Stream := D3Fs.OpenGenerated(Key);
  if Stream <> nil then
  begin
    { Doom 3 BFG: only the binary version }
    try
      Result := TD3Md5Model.Create;
      Result.Name := Key;
      if not Result.LoadFromBinary(Stream) then
      begin
        WritelnWarning('Doom3Md5', 'Invalid binary md5mesh "%s"', [Key]);
        FreeAndNil(Result);
      end;
    finally
      Stream.Free;
    end;
  end else
  if Text <> '' then
  begin
    Result := TD3Md5Model.Create;
    Result.Name := Key;
    if not Result.LoadFromText(Text) then
    begin
      WritelnWarning('Doom3Md5', 'Invalid md5mesh "%s"', [Key]);
      FreeAndNil(Result);
    end;
  end else
    WritelnWarning('Doom3Md5', 'Missing md5mesh "%s"', [Key]);
  FModels.Add(Key, Result);
end;

function TD3Md5Cache.Anim(const Path: String): TD3Md5Anim;
var
  Key, Text: String;
  Stream: TStream;
begin
  Key := NormalizeD3Path(Path);
  if FAnims.TryGetValue(Key, Result) then
    Exit;
  Result := nil;
  Text := D3Fs.ReadText(Key);
  Stream := nil;
  if Text = '' then
    Stream := D3Fs.OpenGenerated(Key);
  if Stream <> nil then
  begin
    { Doom 3 BFG: only the binary version }
    try
      Result := TD3Md5Anim.Create;
      Result.Name := Key;
      if not Result.LoadFromBinary(Stream) then
      begin
        WritelnWarning('Doom3Md5', 'Invalid binary md5anim "%s"', [Key]);
        FreeAndNil(Result);
      end;
    finally
      Stream.Free;
    end;
  end else
  if Text <> '' then
  begin
    Result := TD3Md5Anim.Create;
    Result.Name := Key;
    if not Result.LoadFromText(Text) then
    begin
      WritelnWarning('Doom3Md5', 'Invalid md5anim "%s"', [Key]);
      FreeAndNil(Result);
    end;
  end;
  FAnims.Add(Key, Result);
end;

{ The transformation of a joint's space, in CGE coordinates: D3ToCge of
  position + rotation of a Doom 3 vector. }
function JointMatrix(const Joint: TD3Joint): TMatrix4;
var
  K: Integer;
  Axis: TVector3;
begin
  Result := TMatrix4.Identity;
  for K := 0 to 2 do
  begin
    Axis := TVector3.Zero;
    Axis.Data[K] := 1;
    Result.Columns[K] := Vector4(D3ToCge(QuatRotate(Joint.Orientation, CgeToD3(Axis))), 0);
  end;
  Result.Columns[3] := Vector4(D3ToCge(Joint.Position), 1);
end;

{ The 12 triangles of a box from its corners (index bits: x, y, z), counter-
  clockwise seen from outside. }
function BoxTriangles(const Corners: array of TVector3): TD3IndexArray;
const
  Faces: array [0..5, 0..3] of Integer = (
    (0, 2, 6, 4), (1, 3, 7, 5), (0, 1, 5, 4), (2, 3, 7, 6), (0, 1, 3, 2), (4, 5, 7, 6));
var
  F: Integer;
  Center, Normal, FaceCenter: TVector3;
  Q: array [0..3] of Integer;
begin
  SetLength(Result, 36);
  Center := (Corners[0] + Corners[7]) / 2;
  for F := 0 to 5 do
  begin
    Q[0] := Faces[F, 0];
    Q[1] := Faces[F, 1];
    Q[2] := Faces[F, 2];
    Q[3] := Faces[F, 3];
    FaceCenter := (Corners[Q[0]] + Corners[Q[2]]) / 2;
    Normal := TVector3.CrossProduct(Corners[Q[1]] - Corners[Q[0]], Corners[Q[2]] - Corners[Q[0]]);
    if TVector3.DotProduct(Normal, FaceCenter - Center) < 0 then
    begin
      Q[1] := Faces[F, 3];
      Q[3] := Faces[F, 1];
    end;
    Result[F * 6] := Q[0];
    Result[F * 6 + 1] := Q[1];
    Result[F * 6 + 2] := Q[2];
    Result[F * 6 + 3] := Q[0];
    Result[F * 6 + 4] := Q[2];
    Result[F * 6 + 5] := Q[3];
  end;
end;

{ TD3Md5Instance }

constructor TD3Md5Instance.Create(const AModel: TD3Md5Model; const AAnims: TStrings;
  const SkinName: String; const Xray: Boolean);
var
  Root: TX3DRootNode;
  I, J: Integer;
  Mesh: TD3Md5Mesh;
  Geometry: TIndexedTriangleSetNode;
  TexCoord: TTextureCoordinateNode;
  UVs: array of TVector2;
  Shape: TShapeNode;
  SkinDecl: TD3Skin;
  MaterialName: String;
  AllClosed, UseHulls: Boolean;
  Eye: TD3Md5Eyeball;
  EyeIndexes: TInt32List;
  M: TD3Material;
  GlassKind: TD3SpecialShape;
  Extra: TShapeNode;
  Extras: array of TShapeNode;
begin
  FSyncWeights := Vector3(1, 0, 0);
  Parms := TD3EntityParms.Create;
  inherited Create;
  FShown := True;
  SkinScale := 1;
  FModel := AModel;
  AllClosed := True;
  MeshShapes := nil;
  MeshShapeMesh := nil;
  FMeshShaders := nil;
  FMeshExtras := nil;
  FMeshExtrasMaterial := nil;
  FSkinName := SkinName;
  FAnims := TStringList.Create;
  if AAnims <> nil then
    FAnims.Assign(AAnims);
  SkinDecl := nil;
  if SkinName <> '' then
    SkinDecl := Decls.Skin(SkinName);

  FPose := Copy(FModel.Joints);
  Root := TX3DRootNode.Create;
  SetLength(FCoords, FModel.Meshes.Count);
  SetLength(FNormals, FModel.Meshes.Count);
  SetLength(FTangents, FModel.Meshes.Count);
  SetLength(FTexCoords, FModel.Meshes.Count);
  { a new mesh set: skin it whatever the pose }
  FSkinnedPose := nil;
  for I := 0 to FModel.Meshes.Count - 1 do
  begin
    Mesh := FModel.Meshes[I];
    MaterialName := Mesh.Shader;
    if SkinDecl <> nil then
      MaterialName := SkinDecl.Remap(MaterialName);
    { a GUI surface (guiSurf: the admin elevator's screen) is kept, hidden
      until SetGuiAppearance gives it the entity's GUI }
    if (Decls.Material(MaterialName).IsInvisible and (Decls.Material(MaterialName).GuiSurf = '') and
        not (Decls.Material(MaterialName).DrawAsGlass and (GetEnvironmentVariable('CD3_MD5_GLASS') <> '0'))) or
       (Length(Mesh.Tris) = 0) then
      Continue;
    FCoords[I] := TCoordinateNode.Create;
    FNormals[I] := TNormalNode.Create;
    FTangents[I] := TTangentNode.Create;
    SetLength(UVs, Length(Mesh.Verts));
    for J := 0 to High(Mesh.Verts) do
      UVs[J] := Vector2(Mesh.Verts[J].ST.X, 1 - Mesh.Verts[J].ST.Y);
    TexCoord := TTextureCoordinateNode.Create;
    TexCoord.SetPoint(UVs);
    FTexCoords[I] := TexCoord;
    Geometry := TIndexedTriangleSetNode.Create;
    Geometry.Coord := FCoords[I];
    Geometry.TexCoord := TexCoord;
    Geometry.Normal := FNormals[I];
    Geometry.Tangent := FTangents[I];
    Geometry.SetIndex(Mesh.Tris);
    { "deform eyeball": only the eye triangles are drawn, their texture
      coordinates projected from the origin through the focus triangle
      every pose (ApplyPose) }
    Eye.MeshIndex := -1;
    if (Decls.Material(MaterialName).Deform = 'eyeball') and
       EyeballIslands(Mesh.Tris, Length(Mesh.Verts), Eye.Islands, FModel.Name + ' ' + Mesh.Shader) then
    begin
      EyeIndexes := EyeballIndexes(Eye.Islands, Mesh.Tris);
      try
        Geometry.SetIndex(EyeIndexes);
      finally
        EyeIndexes.Free;
      end;
      Eye.MeshIndex := I;
      Eye.TexCoord := TexCoord;
      FEyeballs := Concat(FEyeballs, [Eye]);
      Inc(EyeballSurfaceCount);
    end;
    { Doom 3 triangles are clockwise from the front }
    Geometry.Ccw := False;
    Geometry.NormalPerVertex := True;
    Shape := TShapeNode.Create;
    Shape.Geometry := Geometry;
    if Xray then
      Shape.Appearance := XrayModelAppearance(MaterialName)
    else
    { a glass-like material (a reflection, a heat haze) like a static
      model's: commoutside's rover windshield, rover_env's cube map, was a
      plain tint (view 22); env CD3_MD5_GLASS=0 }
    if Decls.Material(MaterialName).DrawAsGlass and (GetEnvironmentVariable('CD3_MD5_GLASS') <> '0') then
    begin
      Shape.Appearance := GlassAppearance(MaterialName, GlassKind, Parms);
      TexCoord.KeepExistingBegin;
      FKeptTexCoords := Concat(FKeptTexCoords, [TexCoord]);
      SetupSpecialShape(Shape, GlassKind);
    end else
      Shape.Appearance := MaterialAppearance(MaterialName, Parms);
    if Decls.Material(MaterialName).GuiSurf <> '' then
      Shape.Visible := False;
    MeshShapes := Concat(MeshShapes, [Shape]);
    MeshMaterials := Concat(MeshMaterials, [MaterialName]);
    MeshShapeMesh := Concat(MeshShapeMesh, [I]);
    FAppearanceMaterials := Concat(FAppearanceMaterials, [MaterialName]);
    FMeshShaders := Concat(FMeshShaders, [Mesh.Shader]);
    { meshes that don't cast (noshadows: eyes, glows) needn't be closed }
    if not FModel.MeshClosed(I) and Decls.Material(MaterialName).CastsShadows then
      AllClosed := False;
    { the material's stages like a static model's: the first under its "if"
      condition, the others as overlays of the same triangles under theirs
      (the admin elevator's lock lamp: red with parm7 0, green with 1) }
    Extras := nil;
    M := Decls.Material(MaterialName);
    if Md5Stages and not Xray and (Eye.MeshIndex <> I) and not M.DrawAsGlass then
    begin
      Root.AddChildren(ConditionalShapeNode(Shape, BaseStageCondition(M), Parms));
      for J := 0 to M.OverlayCount - 1 do
      begin
        Extra := TShapeNode.Create;
        Extra.Geometry := Geometry;
        Extra.Appearance := OverlayAppearance(MaterialName, J, Parms);
        Root.AddChildren(ConditionalShapeNode(Extra, OverlayStageCondition(M, J), Parms));
        Extras := Concat(Extras, [Extra]);
      end;
    end else
      Root.AddChildren(Shape);
    FMeshExtras := Concat(FMeshExtras, [Extras]);
    FMeshExtrasMaterial := Concat(FMeshExtrasMaterial, [MaterialName]);
  end;
  { big meshes that aren't closed cast with joint boxes: the open shapes
    wouldn't cast at all (CGE skips them) }
  { Doom 3's own rule casts open meshes too (TD3OpenCaster, from each
    pose's triangles: PoseStamp): joint boxes shadowed a model's own hood
    and cabin (commoutside's rover, view 22); env CD3_MD5_OPEN_CASTERS=0
    the joint boxes }
  UseHulls := (not Xray) and (TriangleCount > MaxShadowCastingTriangles) and
    not (ClosedMeshesCastShadows and AllClosed) and not Md5OpenCasters;
  FUseHulls := UseHulls;
  if UseHulls then
  begin
    for Shape in MeshShapes do
      Shape.Appearance.ShadowCaster := False;
    BuildShadowHulls(Root);
  end else
  if (not Xray) and (TriangleCount > MaxShadowCastingTriangles) then
    WritelnLog('Doom3Md5', 'Shadows: "%s" has %d triangles, closed: casts with its triangles',
      [FModel.Name, TriangleCount]);

  AddLightLibrary(Root);
  FScene := TD3Scene.Create(nil);
  FScene.Load(Root, True);
  FScene.CastShadows := (not Xray) and ((not UseHulls) or (ShadowHullCount > 0));
  TD3Scene(FScene).OpenMeshesCast := (not Xray) and Md5OpenCasters;
  ApplyPose;
  { prefer an idle animation, as the game does }
  if not PlayAnim('idle') then
    if not PlayAnim('stand') then
      if FAnims.Count > 0 then
        PlayAnim(FAnims.Names[0]);
end;

procedure TD3Md5Instance.SetMeshExtrasShown(const Shape: Integer; const Value: Boolean);
var
  Extra: TShapeNode;
begin
  if Shape > High(FMeshExtras) then
    Exit;
  for Extra in FMeshExtras[Shape] do
    Extra.Visible := Value;
end;

procedure TD3Md5Instance.SetGuiAppearance(const Shape: Integer; const App: TAppearanceNode);
begin
  MeshShapes[Shape].Appearance := App;
  MeshShapes[Shape].Visible := True;
end;

procedure TD3Md5Instance.SetSkin(const SkinName: String);
var
  SkinDecl: TD3Skin;
  I: Integer;
  MaterialName: String;
  Old: array of TAppearanceNode;
begin
  if SameText(SkinName, FSkinName) then
    Exit;
  FSkinName := SkinName;
  SkinDecl := nil;
  if SkinName <> '' then
    SkinDecl := Decls.Skin(SkinName);
  { the old appearances live until the scene let go of them (freed while
    the scene still enumerates their textures, they crash it): kept for a
    few updates (FreeReplacedAppearances) }
  Old := nil;
  try
    for I := 0 to High(MeshShapes) do
    begin
      MaterialName := FMeshShaders[I];
      if SkinDecl <> nil then
        MaterialName := SkinDecl.Remap(MaterialName);
      if MaterialName = MeshMaterials[I] then
        Continue;
      MeshMaterials[I] := MaterialName;
      SetMeshExtrasShown(I, SameText(MaterialName, FMeshExtrasMaterial[I]));
      { an invisible material (nodraw: the grenade's "nonade" skin) only
        hides the shape; back to the material it shows, only shows it (a
        real swap to nodraw works too since the replaced appearances are
        freed late, but builds an appearance nothing draws) }
      if Decls.Material(MaterialName).IsInvisible then
      begin
        MeshShapes[I].Visible := False;
        Continue;
      end;
      if SameText(MaterialName, FAppearanceMaterials[I]) then
      begin
        MeshShapes[I].Visible := True;
        Continue;
      end;
      FAppearanceMaterials[I] := MaterialName;
      if MeshShapes[I].Appearance <> nil then
      begin
        MeshShapes[I].Appearance.KeepExistingBegin;
        Old := Concat(Old, [MeshShapes[I].Appearance]);
      end;
      MeshShapes[I].Visible := not Decls.Material(MaterialName).IsInvisible;
      MeshShapes[I].Appearance := MaterialAppearance(MaterialName, Parms);
      if FUseHulls then
        MeshShapes[I].Appearance.ShadowCaster := False;
    end;
  finally
    FReplacedAppearances := Concat(FReplacedAppearances, Old);
    FReplacedAge := 0;
  end;
end;

procedure TD3Md5Instance.FreeReplacedAppearances;
var
  I: Integer;
begin
  for I := 0 to High(FReplacedAppearances) do
  begin
    { kept nodes stay attached to the scene (CGE's KeepExistingBegin
      note): detached first, freeing them doesn't touch the scene (freed
      maybe) }
    FReplacedAppearances[I].UnregisterScene;
    FReplacedAppearances[I].KeepExistingEnd;
    FReplacedAppearances[I].FreeIfUnused;
  end;
  FReplacedAppearances := nil;
end;

destructor TD3Md5Instance.Destroy;
var
  I: Integer;
begin
  FreeAndNil(FScene);
  { no scene uses them now }
  FreeReplacedAppearances;
  for I := 0 to High(FKeptTexCoords) do
  begin
    FKeptTexCoords[I].KeepExistingEnd;
    FKeptTexCoords[I].FreeIfUnused;
  end;
  FKeptTexCoords := nil;
  FAnims.Free;
  { after the nodes whose expressions read them }
  FreeAndNil(Parms);
  inherited Destroy;
end;

procedure TD3Md5Instance.ApplyPose;
var
  I: Integer;
  Points: TVector3List;
  UVs: TVector2List;
begin
  if FPoseStale then
  begin
    FPoseStale := False;
    if FAnim <> nil then
    begin
      SamplePose;
      if LockOrigin then
        LockPoseOrigin;
    end;
  end;
  FinishPose;
  { out of sight: skin it when it shows again }
  if not FShown then
  begin
    FSkinPending := True;
    Exit;
  end;
  FSkinPending := False;
  { the same pose as last time: the meshes are right already }
  if PoseUnchanged then
    Exit;
  FSkinnedPose := Copy(FFinalPose);
  FSkinnedScale := SkinScale;
  TD3Md5Model.PoseMatrices(FFinalPose, FMatrices);
  for I := 0 to High(FCoords) do
    if FCoords[I] <> nil then
    begin
      { straight into the coordinate node's list: no copies }
      FCoords[I].FdPoint.Items.Count := Length(FModel.Meshes[I].Verts);
      if FCoords[I].FdPoint.Items.Count > 0 then
        FModel.SkinMeshTo(I, FMatrices, PVector3(FCoords[I].FdPoint.Items.L), SkinScale);
      FCoords[I].FdPoint.Changed;
    end;
  if FScene is TD3Scene then
    Inc(TD3Scene(FScene).PoseStamp);
  { the eyes' texture coordinates follow the skinned origin and focus }
  for I := 0 to High(FEyeballs) do
    if FCoords[FEyeballs[I].MeshIndex] <> nil then
    begin
      Points := FCoords[FEyeballs[I].MeshIndex].FdPoint.Items;
      UVs := FEyeballs[I].TexCoord.FdPoint.Items;
      if (Points.Count > 0) and (UVs.Count = Points.Count) then
      begin
        EyeballTexCoords(FEyeballs[I].Islands,
          Slice(PVector3Array(Points.L)^, Points.Count),
          Slice(PVector2Array(UVs.L)^, UVs.Count));
        FEyeballs[I].TexCoord.FdPoint.Changed;
      end;
    end;
  for I := 0 to High(FCoords) do
    if FCoords[I] <> nil then
      UpdateNormalsAndTangents(I);
  for I := 0 to High(FHullTransforms) do
    FHullTransforms[I].Matrix := JointMatrix(FFinalPose[FHullJoints[I]]);
end;

function TD3Md5Instance.PoseUnchanged: Boolean;
var
  I: Integer;
begin
  Result := (Length(FSkinnedPose) = Length(FFinalPose)) and (Length(FFinalPose) > 0) and
    (FSkinnedScale = SkinScale);
  if Result then
    for I := 0 to High(FFinalPose) do
      if not (TVector3.PerfectlyEquals(FSkinnedPose[I].Position, FFinalPose[I].Position) and
        TVector4.PerfectlyEquals(FSkinnedPose[I].Orientation.Data.Vector4,
          FFinalPose[I].Orientation.Data.Vector4)) then
        Exit(False);
end;

function TD3Md5Instance.MeshCorners(const MeshIndex: Integer; var Corners: TD3Vector3Array): Boolean;
var
  Points: TVector3List;
  Mesh: TD3Md5Mesh;
  I: Integer;
begin
  Mesh := FModel.Meshes[MeshIndex];
  Result := FCoords[MeshIndex] <> nil;
  if not Result then
    Exit;
  Points := FCoords[MeshIndex].FdPoint.Items;
  Result := Points.Count >= Length(Mesh.Verts);
  if not Result then
    Exit;
  SetLength(Corners, Length(Mesh.Tris));
  for I := 0 to High(Mesh.Tris) do
    Corners[I] := Points.L[Mesh.Tris[I]];
end;

procedure TD3Md5Instance.UpdateNormalsAndTangents(const I: Integer);
var
  Points: TVector3List;
  UVs: TVector2List;
  Normals: TVector3List;
  Tangents: TVector4List;
  Tris: array of Int32;
  T, V, A, B, C, K, Count, NumTris: Integer;
  PP, PN, PS: PVector3;
  Factors: PVector2;
  IsEye, HasTan: Boolean;
  E1X, E1Y, E1Z, E2X, E2Y, E2Z, NX, NY, NZ, TX, TY, TZ, D: Single;
  DU1, DV1, DU2, DV2, Det: Single;
  Tan: TVector3;
const
  { Math.IsZero's for Single (SZeroResolution) }
  ZeroTol = 1E-4;
begin
  { like CGE's smooth normals: the sum of the unit face normals at each
    vertex (Doom 3's triangles are clockwise from the front); tangents:
    the direction of increasing s on each face, summed and made
    orthogonal to the normal, w -1 on mirrored texture coordinates.
    Vertexes at the same place share their normal (Doom 3's dupVerts), or
    a texture's seam shows in the light. Plain arithmetic:
    with vector operators, IsZero and an array made per call this was
    8% of the CPU with Mars City 1's characters. A vector is zero like
    TVector3.IsZero: every component within FPC's IsZero tolerance. }
  Points := FCoords[I].FdPoint.Items;
  if (Points.Count = 0) or (FNormals[I] = nil) then
    Exit;
  Count := Points.Count;
  UVs := FTexCoords[I].FdPoint.Items;
  Tris := FModel.Meshes[I].Tris;
  NumTris := Length(Tris) div 3;
  Normals := FNormals[I].FdVector.Items;
  Tangents := FTangents[I].FdVector.Items;
  Normals.Count := Count;
  Tangents.Count := Count;

  { each face's tangent is E1 * F.X - E2 * F.Y, F from its texture
    coordinates: computed once (an eyeball's change with every pose) }
  IsEye := False;
  for K := 0 to High(FEyeballs) do
    if FEyeballs[K].MeshIndex = I then
      IsEye := True;
  if Length(FTanFactors) <> Length(FCoords) then
    SetLength(FTanFactors, Length(FCoords));
  if Length(FTanSigns) <> Length(FCoords) then
    SetLength(FTanSigns, Length(FCoords));
  HasTan := UVs.Count = Count;
  if HasTan and (IsEye or (Length(FTanFactors[I]) <> NumTris)) then
  begin
    SetLength(FTanFactors[I], NumTris);
    SetLength(FTanSigns[I], Count);
    for V := 0 to Count - 1 do
      FTanSigns[I][V] := 1;
    for T := 0 to NumTris - 1 do
    begin
      A := Tris[T * 3];
      B := Tris[T * 3 + 1];
      C := Tris[T * 3 + 2];
      FTanFactors[I][T] := TVector2.Zero;
      if (A >= Count) or (B >= Count) or (C >= Count) then
        Continue;
      DU1 := UVs.L[B].X - UVs.L[A].X;
      DV1 := UVs.L[B].Y - UVs.L[A].Y;
      DU2 := UVs.L[C].X - UVs.L[A].X;
      DV2 := UVs.L[C].Y - UVs.L[A].Y;
      Det := DU1 * DV2 - DU2 * DV1;
      if Abs(Det) > 1e-12 then
      begin
        FTanFactors[I][T] := Vector2(DV2 / Det, DV1 / Det);
        { the normal is E2 x E1, (normal x tangent) . bitangent has the
          sign of -Det }
        if Det > 0 then
        begin
          FTanSigns[I][A] := -1;
          FTanSigns[I][B] := -1;
          FTanSigns[I][C] := -1;
        end;
      end;
    end;
  end;
  HasTan := HasTan and (Length(FTanFactors[I]) = NumTris) and (NumTris > 0);

  if Length(FTanSums) < Count then
    SetLength(FTanSums, Count);
  PP := PVector3(Points.L);
  PN := PVector3(Normals.L);
  PS := PVector3(@FTanSums[0]);
  FillChar(PN^, Count * SizeOf(TVector3), 0);
  FillChar(PS^, Count * SizeOf(TVector3), 0);
  Factors := nil;
  if HasTan then
    Factors := PVector2(@FTanFactors[I][0]);
  for T := 0 to NumTris - 1 do
  begin
    A := Tris[T * 3];
    B := Tris[T * 3 + 1];
    C := Tris[T * 3 + 2];
    if (A >= Count) or (B >= Count) or (C >= Count) then
      Continue;
    E1X := PP[B].X - PP[A].X;
    E1Y := PP[B].Y - PP[A].Y;
    E1Z := PP[B].Z - PP[A].Z;
    E2X := PP[C].X - PP[A].X;
    E2Y := PP[C].Y - PP[A].Y;
    E2Z := PP[C].Z - PP[A].Z;
    { E2 x E1 }
    NX := E2Y * E1Z - E2Z * E1Y;
    NY := E2Z * E1X - E2X * E1Z;
    NZ := E2X * E1Y - E2Y * E1X;
    if not ((Abs(NX) <= ZeroTol) and (Abs(NY) <= ZeroTol) and (Abs(NZ) <= ZeroTol)) then
    begin
      D := 1 / Sqrt(NX * NX + NY * NY + NZ * NZ);
      NX := NX * D;
      NY := NY * D;
      NZ := NZ * D;
      PN[A].X := PN[A].X + NX; PN[A].Y := PN[A].Y + NY; PN[A].Z := PN[A].Z + NZ;
      PN[B].X := PN[B].X + NX; PN[B].Y := PN[B].Y + NY; PN[B].Z := PN[B].Z + NZ;
      PN[C].X := PN[C].X + NX; PN[C].Y := PN[C].Y + NY; PN[C].Z := PN[C].Z + NZ;
    end;
    if Factors <> nil then
    begin
      TX := E1X * Factors[T].X - E2X * Factors[T].Y;
      TY := E1Y * Factors[T].X - E2Y * Factors[T].Y;
      TZ := E1Z * Factors[T].X - E2Z * Factors[T].Y;
      if not ((Abs(TX) <= ZeroTol) and (Abs(TY) <= ZeroTol) and (Abs(TZ) <= ZeroTol)) then
      begin
        D := 1 / Sqrt(TX * TX + TY * TY + TZ * TZ);
        TX := TX * D;
        TY := TY * D;
        TZ := TZ * D;
        PS[A].X := PS[A].X + TX; PS[A].Y := PS[A].Y + TY; PS[A].Z := PS[A].Z + TZ;
        PS[B].X := PS[B].X + TX; PS[B].Y := PS[B].Y + TY; PS[B].Z := PS[B].Z + TZ;
        PS[C].X := PS[C].X + TX; PS[C].Y := PS[C].Y + TY; PS[C].Z := PS[C].Z + TZ;
      end;
    end;
  end;
  if Length(FModel.Meshes[I].FirstAt) = Count then
  begin
    for V := 0 to Count - 1 do
    begin
      A := FModel.Meshes[I].FirstAt[V];
      if A <> V then
      begin
        PN[A].X := PN[A].X + PN[V].X;
        PN[A].Y := PN[A].Y + PN[V].Y;
        PN[A].Z := PN[A].Z + PN[V].Z;
      end;
    end;
    for V := 0 to Count - 1 do
      PN[V] := PN[FModel.Meshes[I].FirstAt[V]];
  end;
  for V := 0 to Count - 1 do
  begin
    if not ((Abs(PN[V].X) <= ZeroTol) and (Abs(PN[V].Y) <= ZeroTol) and (Abs(PN[V].Z) <= ZeroTol)) then
    begin
      D := 1 / Sqrt(Sqr(PN[V].X) + Sqr(PN[V].Y) + Sqr(PN[V].Z));
      PN[V].X := PN[V].X * D;
      PN[V].Y := PN[V].Y * D;
      PN[V].Z := PN[V].Z * D;
    end else
      PN[V] := Vector3(0, 1, 0);
    TX := PS[V].X;
    TY := PS[V].Y;
    TZ := PS[V].Z;
    if (Abs(TX) <= ZeroTol) and (Abs(TY) <= ZeroTol) and (Abs(TZ) <= ZeroTol) then
    begin
      TX := 1;
      TY := 0;
      TZ := 0;
    end;
    { orthogonal to the normal }
    D := TX * PN[V].X + TY * PN[V].Y + TZ * PN[V].Z;
    TX := TX - PN[V].X * D;
    TY := TY - PN[V].Y * D;
    TZ := TZ - PN[V].Z * D;
    if not ((Abs(TX) <= ZeroTol) and (Abs(TY) <= ZeroTol) and (Abs(TZ) <= ZeroTol)) then
    begin
      D := 1 / Sqrt(TX * TX + TY * TY + TZ * TZ);
      Tangents.L[V] := Vector4(TX * D, TY * D, TZ * D, 1);
      if HasTan then
        Tangents.L[V].W := FTanSigns[I][V];
    end else
    begin
      Tan := AnyOrthogonalVector(PN[V]).Normalize;
      Tangents.L[V] := Vector4(Tan, 1);
    end;
  end;
  FNormals[I].FdVector.Changed;
  FTangents[I].FdVector.Changed;
end;

procedure TD3Md5Instance.FinishPose;
var
  Under: array of Boolean;

  { turn joint J and the joints under it by R about J }
  procedure TurnSubtree(const J: Integer; const R: TQuaternion);
  var
    I: Integer;
    Pivot: TVector3;
  begin
    if Length(Under) <> Length(FFinalPose) then
      SetLength(Under, Length(FFinalPose));
    Pivot := FFinalPose[J].Position;
    for I := 0 to High(FFinalPose) do
    begin
      { parents come first }
      Under[I] := (I = J) or ((I > J) and (FFinalPose[I].Parent >= 0) and Under[FFinalPose[I].Parent]);
      if not Under[I] then
        Continue;
      FFinalPose[I].Position := Pivot + QuatRotate(R, FFinalPose[I].Position - Pivot);
      FFinalPose[I].Orientation := QuatNormalize(QuatMultiply(R, FFinalPose[I].Orientation));
    end;
  end;

var
  I, J, P: Integer;
  Local, ParentO: TQuaternion;
  Src: TD3JointArray;
begin
  FModsCleared := False;
  FFinalPose := Copy(FPose);
  { a ragdoll's pose: no head looks or copied joints }
  if PoseLocked then
    Exit;
  if FModCount > 0 then
    for J := 0 to High(FFinalPose) do
      if FHasMod[J] then
      begin
        if FModLocal[J] then
          { a rotation in the joint's frame, to model space }
          TurnSubtree(J, QuatNormalize(QuatMultiply(QuatMultiply(FFinalPose[J].Orientation, FJointMods[J]),
            QuatConjugate(FFinalPose[J].Orientation))))
        else
          TurnSubtree(J, FJointMods[J]);
      end;
  for I := 0 to High(FCopyJoints) do
  begin
    { the source's local rotation (relative to its parent), set as this
      joint's local rotation }
    FCopyJoints[I].Source.EnsurePose;
    Src := FCopyJoints[I].Source.FFinalPose;
    if Length(Src) = 0 then
      Src := FCopyJoints[I].Source.FPose;
    J := FCopyJoints[I].FromJoint;
    if J > High(Src) then
      Continue;
    P := Src[J].Parent;
    if P >= 0 then
      Local := QuatMultiply(QuatConjugate(Src[P].Orientation), Src[J].Orientation)
    else
      Local := Src[J].Orientation;
    J := FCopyJoints[I].ToJoint;
    P := FFinalPose[J].Parent;
    if P >= 0 then
      ParentO := FFinalPose[P].Orientation
    else
      ParentO := Quaternion(Vector4(0, 0, 0, 1));
    TurnSubtree(J, QuatNormalize(QuatMultiply(QuatMultiply(ParentO, Local),
      QuatConjugate(FFinalPose[J].Orientation))));
  end;
end;

procedure TD3Md5Instance.SetShown(const Value: Boolean);
begin
  if FShown = Value then
    Exit;
  FShown := Value;
  if FShown and FSkinPending then
    ApplyPose;
end;

procedure TD3Md5Instance.SetPose(const APose: TD3JointArray);
begin
  if Length(APose) <> Length(FPose) then
    Exit;
  Paused := True;
  FPose := Copy(APose);
  FPoseStale := False;
  ApplyPose;
end;

function TD3Md5Instance.BindPose: TD3JointArray;
begin
  Result := Copy(FModel.Joints);
end;

function TD3Md5Instance.Pose: TD3JointArray;
begin
  EnsurePose;
  if Length(FFinalPose) = Length(FPose) then
    Result := FFinalPose
  else
    Result := FPose;
end;

procedure TD3Md5Instance.SetJointMod(const Joint: Integer; const Q: TQuaternion; const Local: Boolean);
begin
  if (Joint < 0) or (Joint > High(FModel.Joints)) then
    Exit;
  if Length(FHasMod) <> Length(FModel.Joints) then
  begin
    SetLength(FHasMod, Length(FModel.Joints));
    SetLength(FJointMods, Length(FModel.Joints));
    SetLength(FModLocal, Length(FModel.Joints));
  end;
  if not FHasMod[Joint] then
    Inc(FModCount);
  FHasMod[Joint] := True;
  FJointMods[Joint] := Q;
  FModLocal[Joint] := Local;
end;

procedure TD3Md5Instance.ClearJointMods;
var
  I: Integer;
begin
  if FModCount > 0 then
    FModsCleared := True;
  for I := 0 to High(FHasMod) do
    FHasMod[I] := False;
  FModCount := 0;
end;

function TD3Md5Instance.AddCopyJoint(const Source: TD3Md5Instance; const FromName, ToName: String): Boolean;
var
  C: TD3CopyJoint;
begin
  C.Source := Source;
  C.FromJoint := Source.Model.JointIndex(FromName);
  C.ToJoint := FModel.JointIndex(ToName);
  Result := (C.FromJoint >= 0) and (C.ToJoint >= 0);
  if not Result then
    Exit;
  SetLength(FCopyJoints, Length(FCopyJoints) + 1);
  FCopyJoints[High(FCopyJoints)] := C;
end;

function TD3Md5Instance.ShadowHullCount: Integer;
begin
  Result := Length(FHullJoints);
end;

procedure TD3Md5Instance.BuildShadowHulls(const Root: TX3DRootNode);
var
  J, W, I, K, Count: Integer;
  Mesh: TD3Md5Mesh;
  BoxMin, BoxMax, Center, Half: TVector3;
  Corners: array [0..7] of TVector3;
  Shape: TShapeNode;
  Geometry: TIndexedTriangleSetNode;
  Coord: TCoordinateNode;
  Unlit: TUnlitMaterialNode;
  Transform: TMatrixTransformNode;
  MaterialName: String;
  NoSelfShadow: Boolean;
begin
  { the boxes stand for the body: without self-shadows when its materials
    have none (the boxes are fatter than the body, so they darken it) }
  NoSelfShadow := False;
  for MaterialName in MeshMaterials do
    if Decls.Material(MaterialName).CastsShadows and Decls.Material(MaterialName).NoSelfShadow then
      NoSelfShadow := True;
  for J := 0 to High(FModel.Joints) do
  begin
    { the joint-space positions of the weights the joint dominates }
    Count := 0;
    BoxMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
    BoxMax := -BoxMin;
    for Mesh in FModel.Meshes do
      for W := 0 to High(Mesh.Weights) do
        if (Mesh.Weights[W].Joint = J) and (Mesh.Weights[W].Bias >= 0.5) then
        begin
          for K := 0 to 2 do
          begin
            BoxMin.Data[K] := Min(BoxMin.Data[K], Mesh.Weights[W].Position.Data[K]);
            BoxMax.Data[K] := Max(BoxMax.Data[K], Mesh.Weights[W].Position.Data[K]);
          end;
          Inc(Count);
        end;
    if Count < 4 then
      Continue;
    Center := (BoxMin + BoxMax) / 2;
    Half := (BoxMax - BoxMin) * (ShadowHullScale / 2);
    { a flat box would be degenerate (CGE skips such casters) }
    for K := 0 to 2 do
      Half.Data[K] := Max(Half.Data[K], 1);
    for I := 0 to 7 do
      Corners[I] := D3ToCge(Center + Vector3(
        Half.X * (2 * (I and 1) - 1),
        Half.Y * (2 * ((I shr 1) and 1) - 1),
        Half.Z * (2 * ((I shr 2) and 1) - 1)));
    Coord := TCoordinateNode.Create;
    Coord.SetPoint(Corners);
    Geometry := TIndexedTriangleSetNode.Create;
    Geometry.Coord := Coord;
    Geometry.SetIndex(BoxTriangles(Corners));
    Geometry.Ccw := True;
    Geometry.Solid := True;
    Unlit := TUnlitMaterialNode.Create;
    Unlit.EmissiveColor := TVector3.Zero;
    Shape := TShapeNode.Create;
    Shape.Geometry := Geometry;
    Shape.Material := Unlit;
    SetNoSelfShadow(Shape.Appearance, NoSelfShadow);
    { a shadow-only caster: not rendered (it would show where the body is
      thinner than the box), CGE still casts its shadow volumes }
    Shape.Visible := False;
    Transform := TMatrixTransformNode.Create;
    Transform.AddChildren(Shape);
    Root.AddChildren(Transform);
    SetLength(FHullJoints, Length(FHullJoints) + 1);
    FHullJoints[High(FHullJoints)] := J;
    SetLength(FHullTransforms, Length(FHullTransforms) + 1);
    FHullTransforms[High(FHullTransforms)] := Transform;
  end;
  WritelnLog('Doom3Md5', 'Shadow hulls: "%s" has %d triangles, casts with %d joint boxes',
    [FModel.Name, TriangleCount, Length(FHullJoints)]);
end;

function TD3Md5Instance.TriangleCount: Integer;
var
  M: TD3Md5Mesh;
begin
  Result := 0;
  for M in FModel.Meshes do
    Inc(Result, Length(M.Tris) div 3);
end;

function TD3Md5Instance.HasAnim(const AnimName: String): Boolean;
begin
  Result := ResolveAnim(AnimName) <> '';
end;

function TD3Md5Instance.ResolveAnim(const AName: String): String;
var
  Base, Key: String;
  I, Count: Integer;
begin
  Base := LowerCase(AName);
  if FAnims.IndexOfName(Base) >= 0 then
    Exit(Base);
  if ExtractFileExt(Base) = '.md5anim' then
    Exit(AName);
  { name1, name2...: one of them at random }
  Result := '';
  Count := 0;
  for I := 0 to FAnims.Count - 1 do
  begin
    Key := FAnims.Names[I];
    if (Length(Key) > Length(Base)) and (Copy(Key, 1, Length(Base)) = Base) and
       (StrToIntDef(Copy(Key, Length(Base) + 1, MaxInt), -1) >= 0) then
    begin
      Inc(Count);
      if Random(Count) = 0 then
        Result := Key;
    end;
  end;
end;

function TD3Md5Instance.AnimDurationOf(const AName: String): Single;
var
  Path: String;
  A: TD3Md5Anim;
begin
  Result := 0;
  Path := FAnims.Values[LowerCase(AName)];
  if (Path = '') and (ExtractFileExt(LowerCase(AName)) = '.md5anim') then
    Path := AName;
  if Path = '' then
    Exit;
  A := Md5Cache.Anim(Path);
  if A <> nil then
    Result := A.Duration;
end;

function TD3Md5Instance.AnimMovementDelta(const AName: String): TVector3;
var
  Path: String;
  A: TD3Md5Anim;
  First, Last: TD3JointArray;
begin
  Result := TVector3.Zero;
  Path := FAnims.Values[LowerCase(AName)];
  if (Path = '') and (ExtractFileExt(LowerCase(AName)) = '.md5anim') then
    Path := AName;
  if Path = '' then
    Exit;
  A := Md5Cache.Anim(Path);
  if (A = nil) or (A.NumFrames < 2) then
    Exit;
  First := nil;
  Last := nil;
  A.FramePose(0, First);
  A.FramePose(A.NumFrames - 1, Last);
  Result := Last[0].Position - First[0].Position;
end;

procedure TD3Md5Instance.SetTorsoChannel(const Spec: String);
var
  Words: TStringArray;
  W, Name: String;
  I, J: Integer;
  Exclude, Subtree: Boolean;

  function Below(const Joint, Ancestor: Integer): Boolean;
  var
    K: Integer;
  begin
    K := Joint;
    while K >= 0 do
    begin
      if K = Ancestor then
        Exit(True);
      K := FModel.Joints[K].Parent;
    end;
    Result := False;
  end;

begin
  FTorsoMask := nil;
  if Trim(Spec) = '' then
    Exit;
  SetLength(FTorsoMask, Length(FModel.Joints));
  Words := Spec.Split([' '], TStringSplitOptions.ExcludeEmpty);
  for W in Words do
  begin
    Name := W;
    Exclude := Copy(Name, 1, 1) = '-';
    if Exclude then
      Delete(Name, 1, 1);
    Subtree := Copy(Name, 1, 1) = '*';
    if Subtree then
      Delete(Name, 1, 1);
    for I := 0 to High(FModel.Joints) do
      if SameText(FModel.Joints[I].Name, Name) then
        for J := 0 to High(FModel.Joints) do
          if (J = I) or (Subtree and Below(J, I)) then
            FTorsoMask[J] := not Exclude;
  end;
end;

function TD3Md5Instance.HasTorsoChannel: Boolean;
begin
  Result := Length(FTorsoMask) > 0;
end;

function TD3Md5Instance.PlayTorsoAnim(const AnimName: String; const Loop: Boolean;
  const BlendSeconds: Single; const StartTime: Single): Boolean;
var
  Path, Resolved: String;
  A: TD3Md5Anim;
begin
  Result := False;
  if AnimName = '' then
  begin
    if (FTorsoAnimData <> nil) and (BlendSeconds > 0) then
      StartBlend(FTorsoBlendFrom, FTorsoBlendLeft, FTorsoBlendTotal, BlendSeconds);
    FTorsoAnimData := nil;
    FTorsoName := '';
    Exit(True);
  end;
  if not HasTorsoChannel then
    Exit;
  Resolved := ResolveAnim(AnimName);
  Path := FAnims.Values[Resolved];
  if Path = '' then
    Exit;
  A := Md5Cache.Anim(Path);
  if (A = nil) or (Length(A.Hierarchy) <> Length(FModel.Joints)) then
    Exit;
  StartBlend(FTorsoBlendFrom, FTorsoBlendLeft, FTorsoBlendTotal, BlendSeconds);
  FTorsoAnimData := A;
  FTorsoTime := StartTime;
  FTorsoLoop := Loop;
  FTorsoName := Resolved;
  LoadSynced(Resolved, FTorsoSync);
  Result := True;
end;

function TD3Md5Instance.TorsoAnimFinished: Boolean;
begin
  Result := (FTorsoAnimData = nil) or (not FTorsoLoop and (FTorsoTime >= FTorsoAnimData.Duration));
end;

procedure TD3Md5Instance.ClearOverlays;
var
  O: TShapeNode;
begin
  if (FScene <> nil) and (FScene.RootNode <> nil) then
    for O in FOverlays do
      FScene.RootNode.RemoveChildren(O);
  FOverlays := nil;
end;

function TD3Md5Instance.OverlayCount: Integer;
begin
  Result := Length(FOverlays);
end;

function TD3Md5Instance.AddOverlay(const MaterialName: String; const Center, Normal: TVector3;
  const Size: Single): Integer;
const
  { idRenderModelOverlay's MAX_OVERLAYS }
  MaxOverlays = 6;
var
  I, S, T, K, V: Integer;
  N, Axis0, Axis1, P, A, B, C: TVector3;
  Half, Depth: Single;
  Points: TVector3List;
  UVs: array of TVector2;
  Used: array of Boolean;
  Indexes: TInt32List;
  Geometry: TIndexedTriangleSetNode;
  TexCoord: TTextureCoordinateNode;
  Shape: TShapeNode;
  App: TAppearanceNode;
  DepthMode: TDepthModeNode;
  Bits, VBits: Integer;
begin
  Result := 0;
  if (FScene = nil) or (FScene.RootNode = nil) or Normal.IsZero then
    Exit;
  N := Normal.Normalize;
  { the decal's axes across the surface }
  if Abs(N.Y) < 0.9 then
    Axis0 := TVector3.CrossProduct(N, Vector3(0, 1, 0)).Normalize
  else
    Axis0 := TVector3.CrossProduct(N, Vector3(1, 0, 0)).Normalize;
  Axis1 := TVector3.CrossProduct(N, Axis0);
  Half := Size / 2;
  Depth := Size;
  for S := 0 to High(MeshShapes) do
  begin
    { the shapes skip meshes of invisible materials: the shape's mesh }
    I := MeshShapeMesh[S];
    if (FCoords[I] = nil) or (MeshShapes[S] = nil) or not MeshShapes[S].Visible then
      Continue;
    Points := FCoords[I].FdPoint.Items;
    if Points.Count = 0 then
      Continue;
    SetLength(UVs, Points.Count);
    SetLength(Used, Points.Count);
    for V := 0 to Points.Count - 1 do
    begin
      P := Points.L[V] - Center;
      UVs[V] := Vector2(TVector3.DotProduct(P, Axis0) / Size + 0.5, TVector3.DotProduct(P, Axis1) / Size + 0.5);
      Used[V] := False;
    end;
    Indexes := TInt32List.Create;
    try
      for T := 0 to Length(FModel.Meshes[I].Tris) div 3 - 1 do
      begin
        A := Points.L[FModel.Meshes[I].Tris[T * 3]];
        B := Points.L[FModel.Meshes[I].Tris[T * 3 + 1]];
        C := Points.L[FModel.Meshes[I].Tris[T * 3 + 2]];
        { facing the hit (either winding: Doom 3's are clockwise), a
          corner in the box }
        if Abs(TVector3.DotProduct(TVector3.CrossProduct(B - A, C - A), N)) < 1e-6 then
          Continue;
        { idRenderModelOverlay::CreateOverlay: out when its three corners are
          past the same side of the box (bits of the six sides) }
        Bits := 63;
        for K := 0 to 2 do
        begin
          P := Points.L[FModel.Meshes[I].Tris[T * 3 + K]] - Center;
          VBits := 0;
          if TVector3.DotProduct(P, Axis0) < -Half then VBits := VBits or 1;
          if TVector3.DotProduct(P, Axis0) > Half then VBits := VBits or 2;
          if TVector3.DotProduct(P, Axis1) < -Half then VBits := VBits or 4;
          if TVector3.DotProduct(P, Axis1) > Half then VBits := VBits or 8;
          if TVector3.DotProduct(P, N) < -Depth then VBits := VBits or 16;
          if TVector3.DotProduct(P, N) > Depth then VBits := VBits or 32;
          Bits := Bits and VBits;
        end;
        if Bits <> 0 then
          Continue;
        if TVector3.DotProduct(TVector3.CrossProduct(B - A, C - A), N) > 0 then
          Continue;
        for K := 0 to 2 do
        begin
          Indexes.Add(FModel.Meshes[I].Tris[T * 3 + K]);
          Used[FModel.Meshes[I].Tris[T * 3 + K]] := True;
        end;
      end;
      if Indexes.Count = 0 then
        Continue;
      Inc(Result, Indexes.Count div 3);
      Geometry := TIndexedTriangleSetNode.Create;
      Geometry.Coord := FCoords[I];
      Geometry.Normal := FNormals[I];
      TexCoord := TTextureCoordinateNode.Create;
      TexCoord.SetPoint(UVs);
      Geometry.TexCoord := TexCoord;
      Geometry.SetIndex(Indexes);
      { the mesh's winding (Doom 3's clockwise front faces) }
      Geometry.Ccw := False;
      App := MaterialAppearance(MaterialName, Parms);
      App.ShadowCaster := False;
      { over the skin (polygonOffset), clamped at its edges }
      DepthMode := TDepthModeNode.Create;
      DepthMode.PolygonOffset := Vector2(-1, -2);
      DepthMode.DepthFunc := dmfLessEqual;
      App.DepthMode := DepthMode;
      if App.Texture is TImageTextureNode then
        ClampTexture(TImageTextureNode(App.Texture));
      Shape := TShapeNode.Create;
      Shape.Geometry := Geometry;
      Shape.Appearance := App;
      FScene.RootNode.AddChildren(Shape);
      FOverlays := Concat(FOverlays, [Shape]);
      { the oldest goes }
      while Length(FOverlays) > MaxOverlays do
      begin
        FScene.RootNode.RemoveChildren(FOverlays[0]);
        Delete(FOverlays, 0, 1);
      end;
    finally
      Indexes.Free;
    end;
  end;
end;

function TD3Md5Instance.LastHitJoint: Integer;
begin
  Result := FLastHitJoint;
end;

function TD3Md5Instance.MaterialHit(const Origin, Dir: TVector3; const MaxDist: Single;
  out MaterialName: String; out HitPoint: TVector3): Boolean;
var
  S, I, T, W, Vert: Integer;
  BestBias: Single;
  Points: TVector3List;
  D, A, B, C, E1, E2, P, Q, TV: TVector3;
  Det, U, V, Dist, Best: Single;
begin
  Result := False;
  MaterialName := '';
  HitPoint := Origin;
  FLastHitJoint := -1;
  if (FScene = nil) or Dir.IsZero then
    Exit;
  D := Dir.Normalize;
  Best := MaxDist;
  for S := 0 to High(MeshShapes) do
  begin
    I := MeshShapeMesh[S];
    if (FCoords[I] = nil) or (MeshShapes[S] = nil) or not MeshShapes[S].Visible then
      Continue;
    Points := FCoords[I].FdPoint.Items;
    if Points.Count = 0 then
      Continue;
    { Moeller-Trumbore, either side (Doom 3's traces hit back faces of the
      combat model too) }
    for T := 0 to Length(FModel.Meshes[I].Tris) div 3 - 1 do
    begin
      A := Points.L[FModel.Meshes[I].Tris[T * 3]];
      B := Points.L[FModel.Meshes[I].Tris[T * 3 + 1]];
      C := Points.L[FModel.Meshes[I].Tris[T * 3 + 2]];
      E1 := B - A;
      E2 := C - A;
      P := TVector3.CrossProduct(D, E2);
      Det := TVector3.DotProduct(E1, P);
      if Abs(Det) < 1e-8 then
        Continue;
      TV := Origin - A;
      U := TVector3.DotProduct(TV, P) / Det;
      if (U < 0) or (U > 1) then
        Continue;
      Q := TVector3.CrossProduct(TV, E1);
      V := TVector3.DotProduct(D, Q) / Det;
      if (V < 0) or (U + V > 1) then
        Continue;
      Dist := TVector3.DotProduct(E2, Q) / Det;
      if (Dist < 0) or (Dist >= Best) then
        Continue;
      Best := Dist;
      MaterialName := MeshMaterials[S];
      HitPoint := Origin + D * Dist;
      Result := True;
      FLastHitJoint := -1;
      Vert := FModel.Meshes[I].Tris[T * 3];
      if Vert <= High(FModel.Meshes[I].Verts) then
      begin
        BestBias := 0;
        for W := FModel.Meshes[I].Verts[Vert].StartWeight to
          Min(FModel.Meshes[I].Verts[Vert].StartWeight + FModel.Meshes[I].Verts[Vert].WeightCount,
            Length(FModel.Meshes[I].Weights)) - 1 do
          if FModel.Meshes[I].Weights[W].Bias > BestBias then
          begin
            BestBias := FModel.Meshes[I].Weights[W].Bias;
            FLastHitJoint := FModel.Meshes[I].Weights[W].Joint;
          end;
      end;
    end;
  end;
end;

function TD3Md5Instance.PlayAnim(const AnimName: String; const Loop: Boolean;
  const BlendSeconds: Single; const StartTime: Single): Boolean;
var
  Path, Resolved: String;
  A: TD3Md5Anim;
  First: TD3JointArray;
begin
  Resolved := ResolveAnim(AnimName);
  Path := FAnims.Values[Resolved];
  if (Path = '') and (ExtractFileExt(LowerCase(Resolved)) = '.md5anim') then
    Path := Resolved;
  if Path = '' then
    Exit(False);
  A := Md5Cache.Anim(Path);
  if (A = nil) or (Length(A.Hierarchy) <> Length(FModel.Joints)) then
    Exit(False);
  StartBlend(FBlendFrom, FBlendLeft, FBlendTotal, BlendSeconds);
  FAnim := A;
  FAnimTime := StartTime;
  FLoop := Loop;
  Paused := False;
  LoadSynced(Resolved, FAnimSync);
  { its origin moves from the first frame (from StartTime's place) }
  First := nil;
  FAnim.FramePose(0, First);
  FHasPrevOrigin := Length(First) > 0;
  if FHasPrevOrigin then
    FPrevOrigin := First[0].Position;
  if FHasPrevOrigin and (StartTime > 0) then
    FPrevOrigin := FAnim.RootAt(StartTime, Loop);
  LastOriginDelta := TVector3.Zero;
  PlayingAnim := Resolved;
  Result := True;
end;


function TD3Md5Instance.AnimFinished: Boolean;
begin
  Result := (FAnim = nil) or (not FLoop and (FAnimTime >= FAnim.Duration));
end;

procedure TD3Md5Instance.LockPoseOrigin;
var
  First, D: TVector3;
  I: Integer;
begin
  First := FAnim.RootPosition(0);
  D := Vector3(FPose[0].Position.X - First.X, FPose[0].Position.Y - First.Y, 0);
  for I := 0 to High(FPose) do
    FPose[I].Position := FPose[I].Position - D;
end;

function TD3Md5Instance.SetFrame(const AnimName: String; const Frame: Integer): Boolean;
begin
  Result := PlayAnim(AnimName, False);
  if (not Result) or PoseLocked then
    Exit;
  FAnim.FramePose(Max(0, Frame - 1), FPose);
  FPoseStale := False;
  ApplyPose;
  Paused := True;
end;

function TD3Md5Instance.AnimSpeed: Single;
var
  A, B: TD3JointArray;
begin
  Result := 0;
  if (FAnim = nil) or (FAnim.Duration <= 0) or (FAnim.NumFrames < 2) then
    Exit;
  A := nil;
  B := nil;
  FAnim.FramePose(0, A);
  FAnim.FramePose(FAnim.NumFrames - 1, B);
  Result := Sqrt(Sqr(B[0].Position.X - A[0].Position.X) + Sqr(B[0].Position.Y - A[0].Position.Y)) /
    FAnim.Duration;
end;

function TD3Md5Instance.AnimLength: Single;
begin
  if FAnim <> nil then
    Result := FAnim.Duration
  else
    Result := 0;
end;

function TD3Md5Instance.JointPosition(const JointName: String; out P: TVector3): Boolean;
var
  I: Integer;
begin
  I := FModel.JointIndex(JointName);
  Result := I >= 0;
  if Result then
    P := D3ToCge(Pose[I].Position)
  else
    P := TVector3.Zero;
end;

function TD3Md5Instance.JointTransform(const JointName: String; out M: TMatrix4): Boolean;
var
  I: Integer;
  Bind: TMatrix4;
begin
  I := FModel.JointIndex(JointName);
  Result := I >= 0;
  if not Result then
  begin
    M := TMatrix4.Identity;
    Exit;
  end;
  { current joint * inverse of the bind pose rotation (a transpose) }
  Bind := JointMatrix(FModel.Joints[I]);
  Bind.Columns[3] := Vector4(0, 0, 0, 1);
  M := JointMatrix(Pose[I]) * Bind.Transpose;
end;

procedure TD3Md5Instance.FireTorsoFrameCommands(const FromTime, ToTime: Single);
var
  I, K, KF, F0, F1, N: Integer;
  Line, Anim: String;
  Data: TD3Md5Anim;
begin
  { the torso anim's frames entered in (FromTime, ToTime]: like
    FireFrameCommands, the lines looked up each time (a torso action is
    short and rare) }
  Data := FTorsoAnimData;
  N := Data.NumFrames;
  if N <= 0 then
    Exit;
  Anim := FTorsoName;
  F0 := Trunc(FromTime * Data.FrameRate);
  F1 := Trunc(ToTime * Data.FrameRate);
  if FromTime <= 0 then
    F0 := -1;
  for K := F0 + 1 to Min(F1, F0 + N) do
  begin
    if FTorsoLoop then
      KF := K mod N
    else
    begin
      if K > N - 1 then
        Break;
      KF := K;
    end;
    for I := 0 to FrameCommands.Count - 1 do
    begin
      if FrameCommands.Names[I] <> Anim then
        Continue;
      Line := FrameCommands.ValueFromIndex[I];
      if StrToIntDef(Copy(Line, 1, Pos(' ', Line) - 1), 1) - 1 <> KF then
        Continue;
      FrameCommandLate := Max(0, ToTime - K / Data.FrameRate);
      OnFrameCommand(Self, Copy(Line, Pos(' ', Line) + 1, MaxInt));
      FrameCommandLate := 0;
      { the command changed the torso's anim: stop }
      if (FTorsoAnimData <> Data) or (FTorsoName <> Anim) or (FrameCommands = nil) then
        Exit;
    end;
  end;
end;

procedure TD3Md5Instance.FireFrameCommands(const FromTime, ToTime: Single);
var
  I, K, KF, Frame, F0, F1, N, Count: Integer;
  Line, Anim: String;
begin
  { the frames (0-based) entered in (FromTime, ToTime], looping like PoseAt }
  N := FAnim.NumFrames;
  if N <= 0 then
    Exit;
  F0 := Trunc(FromTime * FAnim.FrameRate);
  F1 := Trunc(ToTime * FAnim.FrameRate);
  if FromTime <= 0 then
    F0 := -1;
  for K := F0 + 1 to Min(F1, F0 + N) do
  begin
    if FLoop then
      KF := K mod N
    else
    begin
      if K > N - 1 then
        Break;
      KF := K;
    end;
    { a command may change the anim (and so the lines) }
    if (FCmdAnim <> PlayingAnim) or (FCmdList <> Pointer(FrameCommands)) or
       (FCmdListCount <> FrameCommands.Count) then
    begin
      FCmdAnim := PlayingAnim;
      FCmdList := Pointer(FrameCommands);
      FCmdListCount := FrameCommands.Count;
      Count := 0;
      SetLength(FCmdFrames, 0);
      SetLength(FCmdTexts, 0);
      for I := 0 to FrameCommands.Count - 1 do
      begin
        if FrameCommands.Names[I] <> PlayingAnim then
          Continue;
        Line := FrameCommands.ValueFromIndex[I];
        SetLength(FCmdFrames, Count + 1);
        SetLength(FCmdTexts, Count + 1);
        FCmdFrames[Count] := StrToIntDef(Copy(Line, 1, Pos(' ', Line) - 1), 1) - 1;
        FCmdTexts[Count] := Copy(Line, Pos(' ', Line) + 1, MaxInt);
        Inc(Count);
      end;
    end;
    I := 0;
    while I <= High(FCmdFrames) do
    begin
      Frame := FCmdFrames[I];
      if Frame = KF then
      begin
        Line := FCmdTexts[I];
        Anim := PlayingAnim;
        FrameCommandLate := Max(0, ToTime - K / FAnim.FrameRate);
        OnFrameCommand(Self, Line);
        FrameCommandLate := 0;
        { the command started another anim: the old loop went on with the
          list's next lines, which are not this anim's any more }
        if (Anim <> PlayingAnim) or (FCmdAnim <> Anim) then
          Break;
      end;
      Inc(I);
    end;
  end;
end;


procedure TD3Md5Instance.SkipTime(const SecondsPassed: Single);
begin
  if (FAnim = nil) or Paused then
    Exit;
  FAnimTime := FAnimTime + SecondsPassed;
  FBlendLeft := Max(0, FBlendLeft - SecondsPassed);
  FTorsoBlendLeft := Max(0, FTorsoBlendLeft - SecondsPassed);
  if FTorsoAnimData <> nil then
    FTorsoTime := FTorsoTime + SecondsPassed;
end;

procedure TD3Md5Instance.Update(const SecondsPassed: Single);
var
  OldTime: Single;
  Root: TVector3;
begin
  if LazyPoses < 0 then
    LazyPoses := Ord(GetEnvironmentVariable('CD3_LAZY_POSES') <> '0');
  if Length(FReplacedAppearances) > 0 then
  begin
    Inc(FReplacedAge);
    if FReplacedAge > 3 then
      FreeReplacedAppearances;
  end;
  if (FAnim = nil) or Paused then
  begin
    LastOriginDelta := TVector3.Zero;
    if PoseLocked then
      Exit;
    { a held pose still turns with its joint mods and copied joints }
    if (FModCount > 0) or FModsCleared or (Length(FCopyJoints) > 0) or (Length(FFinalPose) <> Length(FPose)) then
      ApplyPose;
    Exit;
  end;
  OldTime := FAnimTime;
  FAnimTime := FAnimTime + SecondsPassed;
  if FBlendLeft > 0 then
    FBlendLeft := Max(0, FBlendLeft - SecondsPassed);
  if FTorsoBlendLeft > 0 then
    FTorsoBlendLeft := Max(0, FTorsoBlendLeft - SecondsPassed);
  if Assigned(OnFrameCommand) and (FrameCommands <> nil) then
    FireFrameCommands(OldTime, FAnimTime);
  if PoseLocked then
  begin
    LastOriginDelta := TVector3.Zero;
    Exit;
  end;
  if FTorsoAnimData <> nil then
  begin
    OldTime := FTorsoTime;
    FTorsoTime := FTorsoTime + SecondsPassed;
    if Assigned(OnFrameCommand) and (FrameCommands <> nil) then
      FireTorsoFrameCommands(OldTime, FTorsoTime);
  end;
  if FShown or (LazyPoses = 0) then
  begin
    SamplePose;
    if Length(FPose) > 0 then
      Root := FPose[0].Position
    else
      Root := TVector3.Zero;
    FPoseStale := False;
  end else
  begin
    { out of sight: only the root, the joints when asked (EnsurePose) }
    Root := FAnim.RootAt(FAnimTime, FLoop);
    FPoseStale := True;
    { its last pose is old by now: switches meanwhile don't blend }
    FHasLastLocal := False;
  end;
  { the origin's move since the last update (across a cycle's wrap: to
    the last frame, then from the first) }
  LastOriginDelta := TVector3.Zero;
  if FHasPrevOrigin and (Length(FModel.Joints) > 0) then
  begin
    if FLoop and (FAnim.Duration > 0) and
       (Floor(FAnimTime / FAnim.Duration) <> Floor(OldTime / FAnim.Duration)) then
    begin
      LastOriginDelta := (FAnim.RootPosition(FAnim.NumFrames - 1) - FPrevOrigin) +
        (Root - FAnim.RootPosition(0));
    end else
      LastOriginDelta := Root - FPrevOrigin;
    LastOriginDelta.Z := 0;
  end;
  if Length(FModel.Joints) > 0 then
  begin
    FPrevOrigin := Root;
    FHasPrevOrigin := True;
  end;
  if FPoseStale then
  begin
    { skinned when it shows (SetShown -> ApplyPose) }
    FSkinPending := True;
    Exit;
  end;
  if LockOrigin then
    LockPoseOrigin;
  ApplyPose;
end;

procedure TD3Md5Instance.SetSyncWeights(const Value: TVector3);
begin
  if TVector3.Equals(Value, FSyncWeights, 0.001) then
    Exit;
  FSyncWeights := Value;
  FPoseStale := True;
end;

procedure TD3Md5Instance.LoadSynced(const Resolved: String; var Sync: array of TD3Md5Anim);
var
  I: Integer;
  Path: String;
  A: TD3Md5Anim;
begin
  for I := 0 to High(Sync) do
  begin
    Sync[I] := nil;
    Path := FAnims.Values[Resolved + '#' + IntToStr(I + 1)];
    if Path = '' then
      Continue;
    A := Md5Cache.Anim(Path);
    if (A <> nil) and (Length(A.Hierarchy) = Length(FModel.Joints)) then
      Sync[I] := A;
  end;
end;

function TD3Md5Instance.SyncActive(const Sync: array of TD3Md5Anim): Boolean;
begin
  Result := (FSyncWeights.X < 0.999) and ((Sync[0] <> nil) or (Sync[1] <> nil));
end;

{ idAnimBlend's synced anims: the parent-relative joints of the anim's
  files at the same time, weighted (orientations by a normalized weighted
  sum, signs aligned with the first). }
procedure TD3Md5Instance.LocalSyncedPose(const A: TD3Md5Anim; const Sync: array of TD3Md5Anim;
  const Time: Single; const Loop: Boolean; var Pose: TD3JointArray);
var
  K, I: Integer;
  W, Total: Single;
  S: TD3Md5Anim;
  Q: TVector4;
begin
  A.LocalPoseAt(Time, Loop, Pose);
  if not SyncActive(Sync) then
    Exit;
  SetLength(FSyncAccum, Length(Pose));
  Total := FSyncWeights.X;
  for I := 0 to High(Pose) do
  begin
    FSyncAccum[I].Position := Pose[I].Position * FSyncWeights.X;
    FSyncAccum[I].Orientation.Data.Vector4 := Pose[I].Orientation.Data.Vector4 * FSyncWeights.X;
  end;
  for K := 0 to 1 do
  begin
    S := Sync[K];
    W := FSyncWeights.Data[K + 1];
    if (S = nil) or (W <= 0.001) then
      Continue;
    Total := Total + W;
    if Length(FSyncPose) <> Length(Pose) then
      FSyncPose := Copy(Pose);
    S.LocalPoseAt(Time, Loop, FSyncPose);
    for I := 0 to High(Pose) do
    begin
      FSyncAccum[I].Position := FSyncAccum[I].Position + FSyncPose[I].Position * W;
      Q := FSyncPose[I].Orientation.Data.Vector4;
      if TVector4.DotProduct(Q, Pose[I].Orientation.Data.Vector4) < 0 then
        Q := -Q;
      FSyncAccum[I].Orientation.Data.Vector4 := FSyncAccum[I].Orientation.Data.Vector4 + Q * W;
    end;
  end;
  if Total <= 0.001 then
    Exit;
  for I := 0 to High(Pose) do
  begin
    Pose[I].Position := FSyncAccum[I].Position / Total;
    Pose[I].Orientation := QuatNormalize(FSyncAccum[I].Orientation);
  end;
end;

function TD3Md5Instance.BlendLeft: Single;
begin
  Result := FBlendLeft;
end;

procedure TD3Md5Instance.StartBlend(var From: TD3JointPlaceArray; var Left, Total: Single;
  const Seconds: Single);
begin
  { from the pose last sampled (with a blend going on, the blended one);
    none known (never sampled, or out of sight since): no blend; env
    CD3_ANIM_BLEND=0: never (anims switch at once, before 2026-12-11) }
  if AnimBlendOn < 0 then
    AnimBlendOn := Ord(GetEnvironmentVariable('CD3_ANIM_BLEND') <> '0');
  if (Seconds <= 0) or (AnimBlendOn = 0) or not FHasLastLocal or (Length(FLastLocal) <> Length(FModel.Joints)) then
  begin
    Left := 0;
    Exit;
  end;
  From := Copy(FLastLocal);
  Left := Seconds;
  Total := Seconds;
end;

procedure TD3Md5Instance.ApplyBlend(const From: TD3JointPlaceArray; const Left, Total: Single;
  const Torso: Boolean);
var
  I: Integer;
  W: Single;
  TorsoOn: Boolean;
begin
  if (Left <= 0) or (Total <= 0) or (Length(From) <> Length(FPose)) then
    Exit;
  { the old pose's weight falls from 1 to 0 }
  W := EnsureRange(Left / Total, 0, 1);
  TorsoOn := (FTorsoAnimData <> nil) and (Length(FTorsoMask) = Length(FPose));
  { the torso's blend (also after its anim stopped: back to the body's)
    on the torso's joints; the body's on the others, or on all of them
    while the torso plays nothing }
  if Torso and (Length(FTorsoMask) <> Length(FPose)) then
    Exit;
  for I := 0 to High(FPose) do
  begin
    if Torso and not FTorsoMask[I] then
      Continue;
    if not Torso and TorsoOn and FTorsoMask[I] then
      Continue;
    { the root's place is the anim's move (its origin delta): not blended }
    if I > 0 then
      FPose[I].Position := FPose[I].Position + (From[I].Position - FPose[I].Position) * W;
    FPose[I].Orientation := QuatNlerp(FPose[I].Orientation, From[I].Orientation, W);
  end;
end;

procedure TD3Md5Instance.SamplePose;
var
  I: Integer;
begin
  { parent-relative joints (like idAnimBlend), blended, then composed }
  if (FTorsoAnimData <> nil) and (Length(FTorsoMask) = Length(FModel.Joints)) then
  begin
    { the torso channel's joints from its own anim, the rest from the
      body's, joined relative to their parents }
    LocalSyncedPose(FAnim, FAnimSync, FAnimTime, FLoop, FPose);
    if Length(FTorsoPose) <> Length(FPose) then
      FTorsoPose := Copy(FPose);
    LocalSyncedPose(FTorsoAnimData, FTorsoSync, FTorsoTime, FTorsoLoop, FTorsoPose);
    for I := 0 to Min(High(FPose), High(FTorsoPose)) do
      if FTorsoMask[I] then
      begin
        FPose[I].Position := FTorsoPose[I].Position;
        FPose[I].Orientation := FTorsoPose[I].Orientation;
      end;
  end else
    LocalSyncedPose(FAnim, FAnimSync, FAnimTime, FLoop, FPose);
  ApplyBlend(FBlendFrom, FBlendLeft, FBlendTotal, False);
  ApplyBlend(FTorsoBlendFrom, FTorsoBlendLeft, FTorsoBlendTotal, True);
  SetLength(FLastLocal, Length(FPose));
  for I := 0 to High(FPose) do
  begin
    FLastLocal[I].Position := FPose[I].Position;
    FLastLocal[I].Orientation := FPose[I].Orientation;
  end;
  FHasLastLocal := True;
  ComposePose(FPose);
end;

procedure TD3Md5Instance.EnsurePose;
begin
  if not FPoseStale then
    Exit;
  FPoseStale := False;
  if FAnim = nil then
    Exit;
  SamplePose;
  if LockOrigin then
    LockPoseOrigin;
  FinishPose;
end;

initialization
  Md5Cache := TD3Md5Cache.Create;
  Md5Stages := GetEnvironmentVariable('CD3_MD5_STAGES') <> '0';
finalization
  FreeAndNil(Md5Cache);
end.
